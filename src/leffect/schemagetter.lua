--- SchemaGetter: getters, the one-way steps of a transformation
--- (specifications/92-transformations.md §92.1).
---
--- A getter is a table with a `_tag` and a function `transform`, called with
--- a dot. The parser applies it: `Transform` and `TransformEffect` pass a
--- missing value through without calling `transform`, and the Optional kinds
--- see a missing value as `none()`.

local Effect = require("leffect.effect")
local Format = require("leffect.format")
local Option = require("leffect.option")
local SchemaIssue = require("leffect.schemaissue")
local core = require("leffect.core")

local byte, error, find, lower, setmetatable, sub, tonumber, tostring, type, upper =
  string.byte,
  error,
  string.find,
  string.lower,
  setmetatable,
  string.sub,
  tonumber,
  tostring,
  type,
  string.upper
local huge = math.huge

---@class leffect.SchemaGetter
---@field _tag string
---@field transform function

local SchemaGetter = {}

local GetterMT = { __name = "leffect.SchemaGetter" }

---@param tag string
---@param transform function?
---@return leffect.SchemaGetter
local function getter(tag, transform)
  return setmetatable({ _tag = tag, transform = transform }, GetterMT)
end

---@param f any
---@param name string
local function checkFunction(f, name)
  if type(f) ~= "function" then
    error("SchemaGetter." .. name .. ": expected a function, got " .. type(f), 3)
  end
end

--- True for a getter made by this module.
---@param value any
---@return boolean
function SchemaGetter.isGetter(value)
  return getmetatable(value) == GetterMT
end

local passthrough = getter("Passthrough")

--- Passes the value through unchanged, a missing one included.
---@return leffect.SchemaGetter
function SchemaGetter.passthrough()
  return passthrough
end

--- Applies `f` to a value.
---@param f fun(value: any): any
---@return leffect.SchemaGetter
function SchemaGetter.transform(f)
  checkFunction(f, "transform")
  return getter("Transform", f)
end

--- Applies `f` to an Option: `none()` for a missing value. A result of
--- `none()` leaves the value missing.
---@param f fun(option: leffect.Option): leffect.Option
---@return leffect.SchemaGetter
function SchemaGetter.transformOptional(f)
  checkFunction(f, "transformOptional")
  return getter("TransformOptional", f)
end

--- Applies `f` to a value and the parse options. `f` returns an effect of
--- the new value, failing with an issue.
---@param f fun(value: any, options: table): leffect.Effect
---@return leffect.SchemaGetter
function SchemaGetter.transformEffect(f)
  checkFunction(f, "transformEffect")
  return getter("TransformEffect", f)
end

--- Applies `f` to an Option and the parse options. `f` returns an effect
--- of an Option, failing with an issue.
---@param f fun(option: leffect.Option, options: table): leffect.Effect
---@return leffect.SchemaGetter
function SchemaGetter.transformOptionalEffect(f)
  checkFunction(f, "transformOptionalEffect")
  return getter("TransformOptionalEffect", f)
end

local transformOptional, transformOptionalEffect, transform =
  SchemaGetter.transformOptional, SchemaGetter.transformOptionalEffect, SchemaGetter.transform

--- Gives `value` for any input, a missing one included.
---@param value any
---@return leffect.SchemaGetter
function SchemaGetter.succeed(value)
  return transformOptional(function()
    return Option.some(value)
  end)
end

--- Fails with the issue `f(option, options)`.
---@param f fun(option: leffect.Option, options: table): leffect.SchemaIssue
---@return leffect.SchemaGetter
function SchemaGetter.fail(f)
  checkFunction(f, "fail")
  return transformOptionalEffect(function(option, options)
    return Effect.fail(f(option, options))
  end)
end

--- Fails with `Forbidden`, whose message is `message(option)`.
---@param message fun(option: leffect.Option): string
---@return leffect.SchemaGetter
function SchemaGetter.forbidden(message)
  checkFunction(message, "forbidden")
  return SchemaGetter.fail(function(option, options)
    local annotations = { message = message(option) }
    if option._tag == "Some" then
      return SchemaIssue.Forbidden(annotations, option.value, options)
    end
    return SchemaIssue.Forbidden(annotations)
  end)
end

--- `forbidden` with the message `Encoding is not supported`.
SchemaGetter.forbiddenEncoding = SchemaGetter.forbidden(function()
  return "Encoding is not supported"
end)

--- Gives `none()`: the value becomes missing.
---@return leffect.SchemaGetter
function SchemaGetter.omit()
  return transformOptional(function()
    return Option.none()
  end)
end

--- Gives the value of `effect` for a missing value or nil, and passes any
--- other value. `effect` fails with an issue.
---@param effect leffect.Effect
---@return leffect.SchemaGetter
function SchemaGetter.withDefault(effect)
  if not core.isEffect(effect) then
    error("SchemaGetter.withDefault: expected an effect, got " .. type(effect), 2)
  end
  return transformOptionalEffect(function(option)
    if option._tag == "Some" and option.value ~= nil then
      return Effect.succeed(option)
    end
    if core.isExit(effect) then
      local exit = effect --[[@as leffect.Exit.Success]]
      if exit._tag == "Success" then
        return Effect.succeed(Option.some(exit.value))
      end
      return exit
    end
    return core.map(effect, Option.some)
  end)
end

--- Fails with `MissingKey(annotations)` for a missing value.
---@param annotations table?
---@return leffect.SchemaGetter
function SchemaGetter.required(annotations)
  return transformOptionalEffect(function(option)
    if option._tag == "None" then
      return Effect.fail(SchemaIssue.MissingKey(annotations))
    end
    return Effect.succeed(option)
  end)
end

-- Number() and String() (§92.1) ---------------------------------------------------

local SPACE = { [9] = true, [10] = true, [11] = true, [12] = true, [13] = true, [32] = true }

--- `s` without the whitespace (`%s`) at either end.
---@param s string
---@return string
local function trim(s)
  local i, j = 1, #s
  while i <= j and SPACE[byte(s, i)] do
    i = i + 1
  end
  while j >= i and SPACE[byte(s, j)] do
    j = j - 1
  end
  return sub(s, i, j)
end
SchemaGetter._trim = trim

local NAN = 0 / 0
local NEGATIVE_ZERO = -1 / huge
local TWO_53 = 9007199254740992

local RADIX = { b = 2, B = 2, o = 8, O = 8, x = 16, X = 16 }
local DIGITS = { [2] = "^[01]+$", [8] = "^[0-7]+$", [16] = "^%x+$" }

--- The value of an unsigned `0b`, `0o` or `0x` numeral, in floats so that
--- it never wraps.
---@param base integer
---@param digits string
---@return number
local function radix(base, digits)
  if not find(digits, DIGITS[base]) then
    return NAN
  end
  local n = 0.0
  for i = 1, #digits do
    n = n * base + tonumber(sub(digits, i, i), 16)
  end
  return n
end

---@param s string
---@return boolean
local function isDecimal(s)
  return (
    find(s, "^%d+%.?%d*$")
    or find(s, "^%.%d+$")
    or find(s, "^%d+%.?%d*[eE][+-]?%d+$")
    or find(s, "^%.%d+[eE][+-]?%d+$")
  ) ~= nil
end

--- JavaScript's `Number(s)` for a string, with `%s` for whitespace.
---@param value any
---@return number
local function toNumber(value)
  local kind = type(value)
  if kind == "number" then
    return value
  elseif kind == "boolean" then
    return value and 1 or 0
  elseif kind ~= "string" then
    return NAN
  end
  local s = trim(value)
  if s == "" then
    return 0
  end
  local sign, rest = sub(s, 1, 1), s
  if sign == "+" or sign == "-" then
    rest = sub(s, 2)
  else
    sign = ""
  end
  if rest == "Infinity" then
    return sign == "-" and -huge or huge
  end
  if sign == "" and sub(rest, 1, 1) == "0" then
    local base = RADIX[sub(rest, 2, 2)]
    if base ~= nil then
      return radix(base, sub(rest, 3))
    end
  end
  if not isDecimal(rest) then
    return NAN
  end
  local n = tonumber(s)
  if n == nil then
    return NAN
  end
  if n == 0 then
    return sign == "-" and NEGATIVE_ZERO or n
  end
  -- Lua 5.4 reads a long decimal integer exactly, as an integer; JavaScript
  -- rounds it to a double.
  if n >= TWO_53 or n <= -TWO_53 then
    n = n + 0.0
  end
  return n
end
SchemaGetter._toNumber = toNumber

--- The text of a value: a number's `leffect.format` text, a string as it
--- is, `nil`, or `tostring` for anything else.
---@param value any
---@return string
local function toString(value)
  local kind = type(value)
  if kind == "string" then
    return value
  elseif kind == "number" then
    return Format.number(value)
  elseif kind == "nil" then
    return "nil"
  end
  return tostring(value)
end
SchemaGetter._toString = toString

--- Turns a string into a number by the grammar of JavaScript's `Number(s)`.
---@return leffect.SchemaGetter
function SchemaGetter.Number()
  return transform(toNumber)
end

--- Turns a value into a string; a number gets its `leffect.format` text.
---@return leffect.SchemaGetter
function SchemaGetter.String()
  return transform(toString)
end

--- Removes the whitespace (`%s`) at both ends of a string.
---@return leffect.SchemaGetter
function SchemaGetter.trim()
  return transform(trim)
end

--- `string.lower` (below the cut line, §94.1).
---@return leffect.SchemaGetter
function SchemaGetter.toLowerCase()
  return transform(lower)
end

--- `string.upper` (below the cut line, §94.1).
---@return leffect.SchemaGetter
function SchemaGetter.toUpperCase()
  return transform(upper)
end

return SchemaGetter
