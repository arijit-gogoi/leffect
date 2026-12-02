--- Option: a value or none (specifications/66-option.md §66–§67, 4.1.5's
--- `Option` module).
---
--- ```lua
--- local name = Option.fromNullishOr(user.name):map(string.upper):getOrElse(function()
---   return "anonymous"
--- end)
--- ```
---
--- An Option is data, not an effect (decision 100). `none()` returns one
--- shared value (decision 101), and `some(nil)` is a valid `Some`.

local Equal = require("leffect.equal")
local Hash = require("leffect.hash")
local fmt = require("leffect.format")

local error, getmetatable, pcall, select, setmetatable, sort, type =
  error, getmetatable, pcall, select, setmetatable, table.sort, type

---@class leffect.Option
---@field _tag "Some"|"None"
---@field value any Set for "Some" (and may be nil).
---@field map fun(self: leffect.Option, f: fun(a: any): any): leffect.Option
---@field flatMap fun(self: leffect.Option, f: fun(a: any): leffect.Option): leffect.Option
---@field andThen fun(self: leffect.Option, x: any): leffect.Option
---@field as fun(self: leffect.Option, b: any): leffect.Option
---@field asVoid fun(self: leffect.Option): leffect.Option
---@field flatten fun(self: leffect.Option): leffect.Option
---@field flatMapNullishOr fun(self: leffect.Option, f: fun(a: any): any): leffect.Option
---@field filter fun(self: leffect.Option, predicate: fun(a: any): boolean): leffect.Option
---@field filterMap fun(self: leffect.Option, f: fun(a: any): leffect.Result): leffect.Option
---@field partitionMap fun(self: leffect.Option, f: fun(a: any): leffect.Result): leffect.Option[]
---@field tap fun(self: leffect.Option, f: fun(a: any): leffect.Option): leffect.Option
---@field exists fun(self: leffect.Option, predicate: fun(a: any): boolean): boolean
---@field contains fun(self: leffect.Option, a: any): boolean
---@field match fun(self: leffect.Option, cases: leffect.Option.Cases): any
---@field getOrElse fun(self: leffect.Option, f: fun(): any): any
---@field getOrNull fun(self: leffect.Option): any
---@field getOrUndefined fun(self: leffect.Option): any
---@field getOrThrow fun(self: leffect.Option): any
---@field getOrThrowWith fun(self: leffect.Option, f: fun(): any): any
---@field toArray fun(self: leffect.Option): table
---@field orElse fun(self: leffect.Option, f: fun(): leffect.Option): leffect.Option
---@field orElseSome fun(self: leffect.Option, f: fun(): any): leffect.Option
---@field orElseResult fun(self: leffect.Option, f: fun(): leffect.Option): leffect.Option
---@field zipWith fun(self: leffect.Option, that: leffect.Option, f: fun(a: any, b: any): any): leffect.Option
---@field zipLeft fun(self: leffect.Option, that: leffect.Option): leffect.Option
---@field zipRight fun(self: leffect.Option, that: leffect.Option): leffect.Option
---@field product fun(self: leffect.Option, that: leffect.Option): leffect.Option
---@field productMany fun(self: leffect.Option, list: leffect.Option[]): leffect.Option
---@field isSome fun(self: leffect.Option): boolean
---@field isNone fun(self: leffect.Option): boolean
---@field bind fun(self: leffect.Option, name: string, f: fun(record: table): leffect.Option): leffect.Option
---@field bindTo fun(self: leffect.Option, name: string): leffect.Option
---@field let fun(self: leffect.Option, name: string, f: fun(record: table): any): leffect.Option

---@class leffect.Option.Cases
---@field onNone fun(): any
---@field onSome fun(a: any): any

local Option = {}

local OptionMT = { __name = "leffect.Option" }

local none = setmetatable({ _tag = "None" }, OptionMT)

local function some(value)
  return setmetatable({ _tag = "Some", value = value }, OptionMT)
end

local resultModule
local function Result()
  resultModule = resultModule or require("leffect.result")
  return resultModule
end

local function isOption(value)
  return getmetatable(value) == OptionMT
end

local function check(opt, name)
  if getmetatable(opt) ~= OptionMT then
    error(name .. ": expected an Option, got " .. fmt.format(opt), 3)
  end
end

local function checkFunction(f, name)
  if type(f) ~= "function" then
    error(name .. ": expected a function, got " .. fmt.format(f), 3)
  end
end

--- The entries of a list or a record, told apart as `Effect.all` does
--- (specifications/22-foreach.md §22.3): a number `n`, or keys `1..count`,
--- make a list, and `{}` is an empty list (decision 107). A record's keys come
--- in sorted order, numbers then strings.
---@param t table
---@return boolean isList
---@return any[] keys
---@return integer count
function Option._entries(t)
  if type(t.n) == "number" then
    local keys = {}
    for i = 1, t.n do
      keys[i] = i
    end
    return true, keys, t.n
  end
  local keys, count = {}, 0
  for k in pairs(t) do
    count = count + 1
    keys[count] = k
  end
  local isList = true
  for i = 1, count do
    if t[i] == nil then
      isList = false
      break
    end
  end
  if isList then
    for i = 1, count do
      keys[i] = i
    end
    return true, keys, count
  end
  for i = 1, count do
    local kind = type(keys[i])
    if kind ~= "number" and kind ~= "string" then
      error("a record's keys must be numbers or strings, got " .. fmt.format(keys[i]), 3)
    end
  end
  sort(keys, function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then
      return ta == "number"
    end
    return a < b
  end)
  return false, keys, count
end

-- Constructors and guards ------------------------------------------------------

--- The one `None` value (§66.2).
---@return leffect.Option
function Option.none()
  return none
end

--- `Some` with `value`, which may be nil.
---@param value any
---@return leffect.Option
function Option.some(value)
  return some(value)
end

--- `some(nil)`.
Option.void = some(nil)

--- nil gives `none()`, anything else `some(value)` (§66.3).
---@param value any
---@return leffect.Option
function Option.fromNullishOr(value)
  if value == nil then
    return none
  end
  return some(value)
end
Option.fromNullOr = Option.fromNullishOr
Option.fromUndefinedOr = Option.fromNullishOr

--- The first element of a list, or `none()` when it is empty. The length is
--- `list.n` when present, else `#list`.
---@param list table
---@return leffect.Option
function Option.fromIterable(list)
  local n = list.n or #list
  if n == 0 then
    return none
  end
  return some(list[1])
end

--- The success of a Result, as an Option.
---@param result leffect.Result
---@return leffect.Option
function Option.getSuccess(result)
  if Result().isSuccess(result) then
    return some(result.success)
  end
  return none
end

--- The failure of a Result, as an Option.
---@param result leffect.Result
---@return leffect.Option
function Option.getFailure(result)
  if Result().isFailure(result) then
    return some(result.failure)
  end
  return none
end

--- `liftPredicate(predicate)` returns a function giving `some(a)` when
--- `predicate(a)` holds, else `none()`. `liftPredicate(a, predicate)` applies
--- it at once.
---@param ... any
---@return any
function Option.liftPredicate(...)
  if select("#", ...) >= 2 then
    local a, predicate = ...
    if predicate(a) then
      return some(a)
    end
    return none
  end
  local predicate = ...
  checkFunction(predicate, "Option.liftPredicate")
  return function(a)
    if predicate(a) then
      return some(a)
    end
    return none
  end
end

--- A function that calls `f` under `pcall`: an error gives `none()`.
---@param f fun(...): any
---@return fun(...): leffect.Option
function Option.liftThrowable(f)
  checkFunction(f, "Option.liftThrowable")
  return function(...)
    local ok, value = pcall(f, ...)
    if ok then
      return some(value)
    end
    return none
  end
end

--- A function that gives `none()` when `f` returns nil.
---@param f fun(...): any
---@return fun(...): leffect.Option
function Option.liftNullishOr(f)
  checkFunction(f, "Option.liftNullishOr")
  return function(...)
    return Option.fromNullishOr(f(...))
  end
end

--- Lifts `f(a, b)` to two Options.
---@param f fun(a: any, b: any): any
---@return fun(a: leffect.Option, b: leffect.Option): leffect.Option
function Option.lift2(f)
  checkFunction(f, "Option.lift2")
  return function(a, b)
    return Option.zipWith(a, b, f)
  end
end

--- `f` then `g`, both returning Options.
---@param f fun(a: any): leffect.Option
---@param g fun(b: any): leffect.Option
---@return fun(a: any): leffect.Option
function Option.composeK(f, g)
  checkFunction(f, "Option.composeK")
  checkFunction(g, "Option.composeK")
  return function(a)
    return Option.flatMap(f(a), g)
  end
end

---@param value any
---@return boolean
function Option.isOption(value)
  return isOption(value)
end

---@param self leffect.Option
---@return boolean
function Option.isSome(self)
  check(self, "Option.isSome")
  return self._tag == "Some"
end

---@param self leffect.Option
---@return boolean
function Option.isNone(self)
  check(self, "Option.isNone")
  return self._tag == "None"
end

-- Getting the value out --------------------------------------------------------

---@param self leffect.Option
---@param cases leffect.Option.Cases
---@return any
function Option.match(self, cases)
  check(self, "Option.match")
  if self._tag == "Some" then
    return cases.onSome(self.value)
  end
  return cases.onNone()
end

---@param self leffect.Option
---@param f fun(): any
---@return any
function Option.getOrElse(self, f)
  check(self, "Option.getOrElse")
  if self._tag == "Some" then
    return self.value
  end
  return f()
end

--- `Some`'s value, or nil (§66.3).
---@param self leffect.Option
---@return any
function Option.getOrNull(self)
  check(self, "Option.getOrNull")
  return self.value
end
Option.getOrUndefined = Option.getOrNull

--- `Some`'s value; raises v4's message on `None`.
---@param self leffect.Option
---@return any
function Option.getOrThrow(self)
  check(self, "Option.getOrThrow")
  if self._tag == "Some" then
    return self.value
  end
  error("getOrThrow called on a None", 0)
end

--- `Some`'s value; raises `f()` as is on `None`.
---@param self leffect.Option
---@param f fun(): any
---@return any
function Option.getOrThrowWith(self, f)
  check(self, "Option.getOrThrowWith")
  if self._tag == "Some" then
    return self.value
  end
  error(f(), 0)
end

--- `{ value, n = 1 }`, or `{ n = 0 }`.
---@param self leffect.Option
---@return table
function Option.toArray(self)
  check(self, "Option.toArray")
  if self._tag == "Some" then
    return { self.value, n = 1 }
  end
  return { n = 0 }
end

-- Transforming -----------------------------------------------------------------

---@param self leffect.Option
---@param f fun(a: any): any
---@return leffect.Option
function Option.map(self, f)
  check(self, "Option.map")
  if self._tag == "Some" then
    return some(f(self.value))
  end
  return none
end

---@param self leffect.Option
---@param b any
---@return leffect.Option
function Option.as(self, b)
  check(self, "Option.as")
  if self._tag == "Some" then
    return some(b)
  end
  return none
end

---@param self leffect.Option
---@return leffect.Option
function Option.asVoid(self)
  return Option.as(self, nil)
end

---@param self leffect.Option
---@param f fun(a: any): leffect.Option
---@return leffect.Option
function Option.flatMap(self, f)
  check(self, "Option.flatMap")
  if self._tag == "Some" then
    return f(self.value)
  end
  return none
end

---@param self leffect.Option
---@return leffect.Option
function Option.flatten(self)
  check(self, "Option.flatten")
  if self._tag == "Some" then
    return self.value
  end
  return none
end

--- v4's overload (§67): a function's Option result is the answer, and any
--- other result `r` gives `some(r)`; an Option `x` is the answer; anything
--- else gives `some(x)`.
---@param self leffect.Option
---@param x any
---@return leffect.Option
function Option.andThen(self, x)
  check(self, "Option.andThen")
  if self._tag ~= "Some" then
    return none
  end
  if type(x) == "function" then
    local r = x(self.value)
    if isOption(r) then
      return r
    end
    return some(r)
  elseif isOption(x) then
    return x
  end
  return some(x)
end

---@param self leffect.Option
---@param f fun(a: any): any
---@return leffect.Option
function Option.flatMapNullishOr(self, f)
  check(self, "Option.flatMapNullishOr")
  if self._tag == "Some" then
    return Option.fromNullishOr(f(self.value))
  end
  return none
end

---@param self leffect.Option
---@param predicate fun(a: any): boolean
---@return leffect.Option
function Option.filter(self, predicate)
  check(self, "Option.filter")
  if self._tag == "Some" and predicate(self.value) then
    return self
  end
  return none
end

--- `f` returns a Result: a `Success` gives `some(success)`, anything else
--- `none()` (§67).
---@param self leffect.Option
---@param f fun(a: any): leffect.Result
---@return leffect.Option
function Option.filterMap(self, f)
  check(self, "Option.filterMap")
  if self._tag ~= "Some" then
    return none
  end
  local r = f(self.value)
  if Result().isResult(r) and r._tag == "Success" then
    return some(r.success)
  end
  return none
end

--- `f` returns a Result. As measured under Node: a `Success` gives
--- `{ some(b), none() }`, a `Failure` `{ none(), some(e) }`.
---@param self leffect.Option
---@param f fun(a: any): leffect.Result
---@return leffect.Option[]
function Option.partitionMap(self, f)
  check(self, "Option.partitionMap")
  if self._tag ~= "Some" then
    return { none, none }
  end
  local r = f(self.value)
  if Result().isSuccess(r) then
    return { some(r.success), none }
  end
  return { none, some(r.failure) }
end

--- Runs `f(a)`; its `None` gives `none()`, else the original Option.
---@param self leffect.Option
---@param f fun(a: any): leffect.Option
---@return leffect.Option
function Option.tap(self, f)
  check(self, "Option.tap")
  if self._tag ~= "Some" then
    return none
  end
  if f(self.value)._tag == "None" then
    return none
  end
  return self
end

---@param self leffect.Option
---@param predicate fun(a: any): boolean
---@return boolean
function Option.exists(self, predicate)
  check(self, "Option.exists")
  return self._tag == "Some" and predicate(self.value) and true or false
end

--- Whether `self` is `Some` with a value `Equal.equals` to `a`.
---@param self leffect.Option
---@param a any
---@return boolean
function Option.contains(self, a)
  check(self, "Option.contains")
  return self._tag == "Some" and Equal.equals(self.value, a)
end

--- `contains` with a given equivalence: `containsWith(eq)(self, a)`.
---@param equivalence fun(a: any, b: any): boolean
---@return fun(self: leffect.Option, a: any): boolean
function Option.containsWith(equivalence)
  checkFunction(equivalence, "Option.containsWith")
  return function(self, a)
    check(self, "Option.containsWith")
    return self._tag == "Some" and equivalence(self.value, a) and true or false
  end
end

---@param self leffect.Option
---@param f fun(): leffect.Option
---@return leffect.Option
function Option.orElse(self, f)
  check(self, "Option.orElse")
  if self._tag == "Some" then
    return self
  end
  return f()
end

---@param self leffect.Option
---@param f fun(): any
---@return leffect.Option
function Option.orElseSome(self, f)
  check(self, "Option.orElseSome")
  if self._tag == "Some" then
    return self
  end
  return some(f())
end

--- `some(fail(a))` from `self`, or `some(succeed(b))` from `f()`, as v4's.
---@param self leffect.Option
---@param f fun(): leffect.Option
---@return leffect.Option
function Option.orElseResult(self, f)
  check(self, "Option.orElseResult")
  if self._tag == "Some" then
    return some(Result().fail(self.value))
  end
  return Option.map(f(), Result().succeed)
end

--- The first `Some` of a list, or `none()`.
---@param list table
---@return leffect.Option
function Option.firstSomeOf(list)
  for i = 1, list.n or #list do
    local opt = list[i]
    check(opt, "Option.firstSomeOf")
    if opt._tag == "Some" then
      return opt
    end
  end
  return none
end

-- Combining --------------------------------------------------------------------

---@param self leffect.Option
---@param that leffect.Option
---@param f fun(a: any, b: any): any
---@return leffect.Option
function Option.zipWith(self, that, f)
  check(self, "Option.zipWith")
  check(that, "Option.zipWith")
  if self._tag == "Some" and that._tag == "Some" then
    return some(f(self.value, that.value))
  end
  return none
end

---@param self leffect.Option
---@param that leffect.Option
---@return leffect.Option
function Option.zipLeft(self, that)
  return Option.zipWith(self, that, function(a)
    return a
  end)
end

---@param self leffect.Option
---@param that leffect.Option
---@return leffect.Option
function Option.zipRight(self, that)
  return Option.zipWith(self, that, function(_, b)
    return b
  end)
end

--- A pair `{ a, b, n = 2 }`.
---@param self leffect.Option
---@param that leffect.Option
---@return leffect.Option
function Option.product(self, that)
  return Option.zipWith(self, that, function(a, b)
    return { a, b, n = 2 }
  end)
end

--- `self`'s value, then each value of `list`, or the first `none()`.
---@param self leffect.Option
---@param list table
---@return leffect.Option
function Option.productMany(self, list)
  check(self, "Option.productMany")
  if self._tag ~= "Some" then
    return none
  end
  local n = list.n or #list
  local out = { self.value, n = n + 1 }
  for i = 1, n do
    local opt = list[i]
    check(opt, "Option.productMany")
    if opt._tag ~= "Some" then
      return none
    end
    out[i + 1] = opt.value
  end
  return some(out)
end

--- A list or a record of Options: `some` of the values, or the first
--- `none()` in order (decision 107).
---@param options table
---@return leffect.Option
function Option.all(options)
  local isList, keys, count = Option._entries(options)
  local out = isList and { n = count } or {}
  for i = 1, count do
    local key = keys[i]
    local opt = options[key]
    check(opt, "Option.all")
    if opt._tag ~= "Some" then
      return none
    end
    out[key] = opt.value
  end
  return some(out)
end

--- Folds the `Some` values of a list.
---@param list table
---@param initial any
---@param f fun(acc: any, a: any): any
---@return any
function Option.reduceCompact(list, initial, f)
  local acc = initial
  for i = 1, list.n or #list do
    local opt = list[i]
    check(opt, "Option.reduceCompact")
    if opt._tag == "Some" then
      acc = f(acc, opt.value)
    end
  end
  return acc
end

-- Do notation and gen, below the cut line --------------------------------------

--- `some({})`, the start of Do notation.
Option.Do = some({})

--- Adds `name = value` to the record, where `f(record)` gives `some(value)`.
---@param self leffect.Option
---@param name string
---@param f fun(record: table): leffect.Option
---@return leffect.Option
function Option.bind(self, name, f)
  return Option.flatMap(self, function(record)
    return Option.map(f(record), function(value)
      local out = {}
      for k, v in pairs(record) do
        out[k] = v
      end
      out[name] = value
      return out
    end)
  end)
end

--- `some({ [name] = value })`.
---@param self leffect.Option
---@param name string
---@return leffect.Option
function Option.bindTo(self, name)
  return Option.map(self, function(value)
    return { [name] = value }
  end)
end

--- Adds `name = f(record)` to the record.
---@param self leffect.Option
---@param name string
---@param f fun(record: table): any
---@return leffect.Option
Option["let"] = function(self, name, f)
  return Option.bind(self, name, function(record)
    return some(f(record))
  end)
end

local STOP, DONE = {}, {}

--- Runs `body(run)` on a coroutine. `run(opt)` returns `Some`'s value, or
--- stops the body, which then gives `none()`.
---@param body fun(run: fun(opt: leffect.Option): any): any
---@return leffect.Option
function Option.gen(body)
  checkFunction(body, "Option.gen")
  local co = coroutine.create(function()
    return DONE,
      body(function(opt)
        check(opt, "Option.gen")
        if opt._tag == "Some" then
          return opt.value
        end
        coroutine.yield(STOP)
      end)
  end)
  local ok, tag, value = coroutine.resume(co)
  if not ok then
    error(tag, 0)
  end
  if tag == DONE then
    return some(value)
  end
  return none
end

-- Text, equality, methods ------------------------------------------------------

OptionMT.__tostring = function(self)
  if self._tag == "Some" then
    return "some(" .. fmt.format(self.value) .. ")"
  end
  return "none()"
end

OptionMT.__equals = function(self, that)
  if getmetatable(that) ~= OptionMT or self._tag ~= that._tag then
    return false
  end
  return self._tag == "None" or Equal.equals(self.value, that.value)
end

OptionMT.__hash = function(self)
  if self._tag == "None" then
    return Hash.string("None")
  end
  return Hash.combine(Hash.string("Some"), Hash.hash(self.value))
end

local methods = {}
for _, name in ipairs({
  "isSome",
  "isNone",
  "match",
  "getOrElse",
  "getOrNull",
  "getOrUndefined",
  "getOrThrow",
  "getOrThrowWith",
  "toArray",
  "map",
  "as",
  "asVoid",
  "flatMap",
  "flatten",
  "andThen",
  "flatMapNullishOr",
  "filter",
  "filterMap",
  "partitionMap",
  "tap",
  "exists",
  "contains",
  "orElse",
  "orElseSome",
  "orElseResult",
  "zipWith",
  "zipLeft",
  "zipRight",
  "product",
  "productMany",
  "bind",
  "bindTo",
  "let",
}) do
  methods[name] = Option[name]
end
OptionMT.__index = methods

return Option
