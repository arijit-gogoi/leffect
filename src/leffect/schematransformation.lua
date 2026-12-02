--- SchemaTransformation: transformations, pairs of getters that turn a value
--- of one schema into a value of another and back
--- (specifications/92-transformations.md §92.2).

local Option = require("leffect.option")
local SchemaGetter = require("leffect.schemagetter")

local error, getmetatable, setmetatable, type = error, getmetatable, setmetatable, type

---@class leffect.SchemaTransformation
---@field _tag "Transformation"
---@field decode leffect.SchemaGetter
---@field encode leffect.SchemaGetter
---@field flip fun(self: leffect.SchemaTransformation): leffect.SchemaTransformation

local SchemaTransformation = {}

local Methods = {}
local TransformationMT = { __index = Methods, __name = "leffect.SchemaTransformation" }

---@param value any
---@param name string
---@param what string
local function checkGetter(value, name, what)
  if not SchemaGetter.isGetter(value) then
    error(
      "SchemaTransformation." .. name .. ": " .. what .. " must be a getter, got " .. type(value),
      3
    )
  end
end

---@param decode leffect.SchemaGetter
---@param encode leffect.SchemaGetter
---@return leffect.SchemaTransformation
local function make(decode, encode)
  return setmetatable(
    { _tag = "Transformation", decode = decode, encode = encode },
    TransformationMT
  )
end

--- The transformation that decodes with `decode` and encodes with `encode`.
---@param decode leffect.SchemaGetter
---@param encode leffect.SchemaGetter
---@return leffect.SchemaTransformation
function SchemaTransformation.Transformation(decode, encode)
  checkGetter(decode, "Transformation", "decode")
  checkGetter(encode, "Transformation", "encode")
  return make(decode, encode)
end

--- The transformation with its two getters swapped.
---@return leffect.SchemaTransformation
function Methods:flip()
  return make(self.encode, self.decode)
end

--- True for a transformation made by this module.
---@param value any
---@return boolean
function SchemaTransformation.isTransformation(value)
  return getmetatable(value) == TransformationMT
end

--- A transformation from `{ decode = g1, encode = g2 }`; a transformation is
--- returned as it is.
---@param options { decode: leffect.SchemaGetter, encode: leffect.SchemaGetter }
---@return leffect.SchemaTransformation
function SchemaTransformation.makeTransformation(options)
  if getmetatable(options) == TransformationMT then
    return options --[[@as leffect.SchemaTransformation]]
  end
  if type(options) ~= "table" then
    error(
      "SchemaTransformation.makeTransformation: expected a table of getters, got " .. type(options),
      2
    )
  end
  checkGetter(options.decode, "makeTransformation", "decode")
  checkGetter(options.encode, "makeTransformation", "encode")
  return make(options.decode, options.encode)
end

---@param options any
---@param name string
local function checkFunctions(options, name)
  if
    type(options) ~= "table"
    or type(options.decode) ~= "function"
    or type(options.encode) ~= "function"
  then
    error(
      "SchemaTransformation." .. name .. ": expected a table with functions decode and encode",
      3
    )
  end
end

--- Wraps two functions of a value in `SchemaGetter.transform`.
---@param options { decode: function, encode: function }
---@return leffect.SchemaTransformation
function SchemaTransformation.transform(options)
  checkFunctions(options, "transform")
  return make(SchemaGetter.transform(options.decode), SchemaGetter.transform(options.encode))
end

--- Wraps two functions in `SchemaGetter.transformEffect`.
---@param options { decode: function, encode: function }
---@return leffect.SchemaTransformation
function SchemaTransformation.transformEffect(options)
  checkFunctions(options, "transformEffect")
  return make(
    SchemaGetter.transformEffect(options.decode),
    SchemaGetter.transformEffect(options.encode)
  )
end

--- Wraps two functions of an Option in `SchemaGetter.transformOptional`.
---@param options { decode: function, encode: function }
---@return leffect.SchemaTransformation
function SchemaTransformation.transformOptional(options)
  checkFunctions(options, "transformOptional")
  return make(
    SchemaGetter.transformOptional(options.decode),
    SchemaGetter.transformOptional(options.encode)
  )
end

local passthrough = make(SchemaGetter.passthrough(), SchemaGetter.passthrough())

--- Passes values both ways.
---@return leffect.SchemaTransformation
function SchemaTransformation.passthrough()
  return passthrough
end

local toString = SchemaGetter._toString

--- Decodes a string with `SchemaGetter.Number()`, and encodes a number with
--- `SchemaGetter.String()`, `-0` as `"-0"`.
SchemaTransformation.numberFromString = make(
  SchemaGetter.Number(),
  SchemaGetter.transform(function(n)
    if n == 0 and 1 / n < 0 then
      return "-0"
    end
    return toString(n)
  end)
)

--- Trims when decoding, and passes when encoding.
---@return leffect.SchemaTransformation
function SchemaTransformation.trim()
  return make(SchemaGetter.trim(), passthrough.decode)
end

-- Below the cut line (§94.1, §94.5) -------------------------------------------

--- Lowers case when decoding, and passes when encoding.
---@return leffect.SchemaTransformation
function SchemaTransformation.toLowerCase()
  return make(SchemaGetter.toLowerCase(), passthrough.decode)
end

--- Raises case when decoding, and passes when encoding.
---@return leffect.SchemaTransformation
function SchemaTransformation.toUpperCase()
  return make(SchemaGetter.toUpperCase(), passthrough.decode)
end

--- nil to `none()` and a value to `some` of it; back with `getOrNull`.
---@return leffect.SchemaTransformation
function SchemaTransformation.optionFromNullOr()
  return make(
    SchemaGetter.transform(function(value)
      if value == nil then
        return Option.none()
      end
      return Option.some(value)
    end),
    SchemaGetter.transform(Option.getOrNull)
  )
end

--- A missing value to `none()`, and `none()` back to a missing value.
---@return leffect.SchemaTransformation
function SchemaTransformation.optionFromOptionalKey()
  return make(
    SchemaGetter.transformOptional(Option.some),
    SchemaGetter.transformOptional(Option.flatten)
  )
end

--- As `optionFromOptionalKey`, with nil as missing too.
---@return leffect.SchemaTransformation
function SchemaTransformation.optionFromOptional()
  return make(
    SchemaGetter.transformOptional(function(option)
      if option._tag == "Some" and option.value == nil then
        return Option.some(Option.none())
      end
      return Option.some(option)
    end),
    SchemaGetter.transformOptional(Option.flatten)
  )
end

return SchemaTransformation
