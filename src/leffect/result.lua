--- Result: a success or a failure (specifications/68-result.md §68, 4.1.5's
--- `Result` module).
---
--- ```lua
--- local parsed = Result.fromNullishOr(tonumber(s), function()
---   return { _tag = "NotANumber", input = s }
--- end)
--- print(parsed:map(function(n) return n * 2 end)) --> success(84)
--- ```
---
--- A Result is data, not an effect (decision 100). Its tags are Exit's,
--- `Success` and `Failure`, but its metatable is its own, so `Exit.isExit`
--- rejects it (invariant 37).

local Equal = require("leffect.equal")
local Hash = require("leffect.hash")
local Option = require("leffect.option")
local fmt = require("leffect.format")

local error, getmetatable, ipairs, pairs, pcall, select, setmetatable, type =
  error, getmetatable, ipairs, pairs, pcall, select, setmetatable, type

---@class leffect.Result
---@field _tag "Success"|"Failure"
---@field success any Set for "Success" (and may be nil).
---@field failure any Set for "Failure" (and may be nil).
---@field map fun(self: leffect.Result, f: fun(a: any): any): leffect.Result
---@field mapError fun(self: leffect.Result, f: fun(e: any): any): leffect.Result
---@field mapBoth fun(self: leffect.Result, cases: leffect.Result.BothCases): leffect.Result
---@field flatMap fun(self: leffect.Result, f: fun(a: any): leffect.Result): leffect.Result
---@field andThen fun(self: leffect.Result, x: any): leffect.Result
---@field flip fun(self: leffect.Result): leffect.Result
---@field tap fun(self: leffect.Result, f: fun(a: any)): leffect.Result
---@field orElse fun(self: leffect.Result, f: fun(e: any): leffect.Result): leffect.Result
---@field filterOrFail fun(self: leffect.Result, p: fun(a: any): boolean, orFail: fun(a: any): any): leffect.Result
---@field match fun(self: leffect.Result, cases: leffect.Result.Cases): any
---@field merge fun(self: leffect.Result): any
---@field getOrElse fun(self: leffect.Result, f: fun(e: any): any): any
---@field getOrNull fun(self: leffect.Result): any
---@field getOrUndefined fun(self: leffect.Result): any
---@field getOrThrow fun(self: leffect.Result): any
---@field getOrThrowWith fun(self: leffect.Result, f: fun(e: any): any): any
---@field getSuccess fun(self: leffect.Result): leffect.Option
---@field getFailure fun(self: leffect.Result): leffect.Option
---@field isSuccess fun(self: leffect.Result): boolean
---@field isFailure fun(self: leffect.Result): boolean
---@field bind fun(self: leffect.Result, name: string, f: fun(record: table): leffect.Result): leffect.Result
---@field bindTo fun(self: leffect.Result, name: string): leffect.Result
---@field let fun(self: leffect.Result, name: string, f: fun(record: table): any): leffect.Result

---@class leffect.Result.Cases
---@field onFailure fun(e: any): any
---@field onSuccess fun(a: any): any

---@class leffect.Result.BothCases
---@field onFailure fun(e: any): any
---@field onSuccess fun(a: any): any

local Result = {}

local ResultMT = { __name = "leffect.Result" }

local function succeed(value)
  return setmetatable({ _tag = "Success", success = value }, ResultMT)
end

local function fail(err)
  return setmetatable({ _tag = "Failure", failure = err }, ResultMT)
end

local function isResult(value)
  return getmetatable(value) == ResultMT
end

local function check(res, name)
  if getmetatable(res) ~= ResultMT then
    error(name .. ": expected a Result, got " .. fmt.format(res), 3)
  end
end

local function checkFunction(f, name)
  if type(f) ~= "function" then
    error(name .. ": expected a function, got " .. fmt.format(f), 3)
  end
end

-- Constructors and guards ------------------------------------------------------

---@param value any
---@return leffect.Result
function Result.succeed(value)
  return succeed(value)
end

---@param err any
---@return leffect.Result
function Result.fail(err)
  return fail(err)
end

--- `succeed(nil)`.
Result.void = succeed(nil)
--- `fail(nil)`.
Result.failVoid = fail(nil)
--- `succeed(none())`.
Result.succeedNone = succeed(Option.none())

--- `succeed(some(value))`.
---@param value any
---@return leffect.Result
function Result.succeedSome(value)
  return succeed(Option.some(value))
end

--- nil gives `fail(onNullish(value))`, anything else `succeed(value)`.
---@param value any
---@param onNullish fun(value: any): any
---@return leffect.Result
function Result.fromNullishOr(value, onNullish)
  if value == nil then
    return fail(onNullish(value))
  end
  return succeed(value)
end

--- `some(a)` gives `succeed(a)`; `none()` gives `fail(onNone())`.
---@param opt leffect.Option
---@param onNone fun(): any
---@return leffect.Result
function Result.fromOption(opt, onNone)
  if Option.isSome(opt) then
    return succeed(opt.value)
  end
  return fail(onNone())
end

--- `liftPredicate(predicate, orFailWith)` returns a function; with a value
--- first, `liftPredicate(a, predicate, orFailWith)` applies it at once.
---@param ... any
---@return any
function Result.liftPredicate(...)
  if select("#", ...) >= 3 then
    local a, predicate, orFailWith = ...
    if predicate(a) then
      return succeed(a)
    end
    return fail(orFailWith(a))
  end
  local predicate, orFailWith = ...
  checkFunction(predicate, "Result.liftPredicate")
  return function(a)
    if predicate(a) then
      return succeed(a)
    end
    return fail(orFailWith(a))
  end
end

---@param value any
---@return boolean
function Result.isResult(value)
  return isResult(value)
end

---@param self leffect.Result
---@return boolean
function Result.isSuccess(self)
  check(self, "Result.isSuccess")
  return self._tag == "Success"
end

---@param self leffect.Result
---@return boolean
function Result.isFailure(self)
  check(self, "Result.isFailure")
  return self._tag == "Failure"
end

-- Getting the value out --------------------------------------------------------

---@param self leffect.Result
---@param cases leffect.Result.Cases
---@return any
function Result.match(self, cases)
  check(self, "Result.match")
  if self._tag == "Success" then
    return cases.onSuccess(self.success)
  end
  return cases.onFailure(self.failure)
end

--- The value from either side.
---@param self leffect.Result
---@return any
function Result.merge(self)
  check(self, "Result.merge")
  if self._tag == "Success" then
    return self.success
  end
  return self.failure
end

---@param self leffect.Result
---@param f fun(e: any): any
---@return any
function Result.getOrElse(self, f)
  check(self, "Result.getOrElse")
  if self._tag == "Success" then
    return self.success
  end
  return f(self.failure)
end

--- The success, or nil (§66.3).
---@param self leffect.Result
---@return any
function Result.getOrNull(self)
  check(self, "Result.getOrNull")
  return self.success
end
Result.getOrUndefined = Result.getOrNull

---@param self leffect.Result
---@return leffect.Option
function Result.getSuccess(self)
  check(self, "Result.getSuccess")
  return Option.getSuccess(self)
end

---@param self leffect.Result
---@return leffect.Option
function Result.getFailure(self)
  check(self, "Result.getFailure")
  return Option.getFailure(self)
end

--- The success; raises the failure as is.
---@param self leffect.Result
---@return any
function Result.getOrThrow(self)
  check(self, "Result.getOrThrow")
  if self._tag == "Success" then
    return self.success
  end
  error(self.failure, 0)
end

--- The success; raises `f(failure)` as is.
---@param self leffect.Result
---@param f fun(e: any): any
---@return any
function Result.getOrThrowWith(self, f)
  check(self, "Result.getOrThrowWith")
  if self._tag == "Success" then
    return self.success
  end
  error(f(self.failure), 0)
end

-- Transforming -----------------------------------------------------------------

---@param self leffect.Result
---@param f fun(a: any): any
---@return leffect.Result
function Result.map(self, f)
  check(self, "Result.map")
  if self._tag == "Success" then
    return succeed(f(self.success))
  end
  return self
end

---@param self leffect.Result
---@param f fun(e: any): any
---@return leffect.Result
function Result.mapError(self, f)
  check(self, "Result.mapError")
  if self._tag == "Failure" then
    return fail(f(self.failure))
  end
  return self
end

---@param self leffect.Result
---@param cases leffect.Result.BothCases
---@return leffect.Result
function Result.mapBoth(self, cases)
  check(self, "Result.mapBoth")
  if self._tag == "Success" then
    return succeed(cases.onSuccess(self.success))
  end
  return fail(cases.onFailure(self.failure))
end

---@param self leffect.Result
---@param f fun(a: any): leffect.Result
---@return leffect.Result
function Result.flatMap(self, f)
  check(self, "Result.flatMap")
  if self._tag == "Success" then
    return f(self.success)
  end
  return self
end

--- v4's overload (§68): a function's Result result is the answer, and any
--- other result `r` gives `succeed(r)`; a Result `x` is the answer; anything
--- else gives `succeed(x)`.
---@param self leffect.Result
---@param x any
---@return leffect.Result
function Result.andThen(self, x)
  check(self, "Result.andThen")
  if self._tag ~= "Success" then
    return self
  end
  if type(x) == "function" then
    local r = x(self.success)
    if isResult(r) then
      return r
    end
    return succeed(r)
  elseif isResult(x) then
    return x
  end
  return succeed(x)
end

--- Swaps the sides.
---@param self leffect.Result
---@return leffect.Result
function Result.flip(self)
  check(self, "Result.flip")
  if self._tag == "Success" then
    return fail(self.success)
  end
  return succeed(self.failure)
end

--- Calls `f(success)` and keeps `self`.
---@param self leffect.Result
---@param f fun(a: any)
---@return leffect.Result
function Result.tap(self, f)
  check(self, "Result.tap")
  if self._tag == "Success" then
    f(self.success)
  end
  return self
end

---@param self leffect.Result
---@param f fun(e: any): leffect.Result
---@return leffect.Result
function Result.orElse(self, f)
  check(self, "Result.orElse")
  if self._tag == "Failure" then
    return f(self.failure)
  end
  return self
end

---@param self leffect.Result
---@param predicate fun(a: any): boolean
---@param orFailWith fun(a: any): any
---@return leffect.Result
function Result.filterOrFail(self, predicate, orFailWith)
  check(self, "Result.filterOrFail")
  if self._tag == "Success" and not predicate(self.success) then
    return fail(orFailWith(self.success))
  end
  return self
end

--- `none()` gives `succeed(none())`; `some(res)` moves the Option inside.
---@param opt leffect.Option
---@return leffect.Result
function Result.transposeOption(opt)
  if Option.isNone(opt) then
    return succeed(Option.none())
  end
  local res = opt.value
  check(res, "Result.transposeOption")
  if res._tag == "Success" then
    return succeed(Option.some(res.success))
  end
  return res
end

--- `transposeOption(map(opt, f))`.
---@param opt leffect.Option
---@param f fun(a: any): leffect.Result
---@return leffect.Result
function Result.transposeMapOption(opt, f)
  return Result.transposeOption(Option.map(opt, f))
end

-- Combining --------------------------------------------------------------------

--- A list or a record of Results: `succeed` of the values, or the first
--- failure in order (decision 107).
---@param results table
---@return leffect.Result
function Result.all(results)
  local isList, keys, count = Option._entries(results)
  local out = isList and { n = count } or {}
  for i = 1, count do
    local key = keys[i]
    local res = results[key]
    check(res, "Result.all")
    if res._tag ~= "Success" then
      return res
    end
    out[key] = res.success
  end
  return succeed(out)
end

-- try, Do notation and gen, below the cut line ---------------------------------

--- `try(f)` calls `f` under `pcall`: an error `e` gives `fail(e)`.
--- `try({ try = f, catch = g })` gives `fail(g(e))`.
---@param f any A function, or a table `{ try = f, catch = g }`.
---@return leffect.Result
Result["try"] = function(f)
  local body, catch = f, nil
  if type(f) == "table" then
    body, catch = f["try"], f.catch
  end
  checkFunction(body, "Result.try")
  local ok, value = pcall(body)
  if ok then
    return succeed(value)
  end
  if catch then
    return fail(catch(value))
  end
  return fail(value)
end

--- `succeed({})`, the start of Do notation.
Result.Do = succeed({})

---@param self leffect.Result
---@param name string
---@param f fun(record: table): leffect.Result
---@return leffect.Result
function Result.bind(self, name, f)
  return Result.flatMap(self, function(record)
    return Result.map(f(record), function(value)
      local out = {}
      for k, v in pairs(record) do
        out[k] = v
      end
      out[name] = value
      return out
    end)
  end)
end

---@param self leffect.Result
---@param name string
---@return leffect.Result
function Result.bindTo(self, name)
  return Result.map(self, function(value)
    return { [name] = value }
  end)
end

---@param self leffect.Result
---@param name string
---@param f fun(record: table): any
---@return leffect.Result
Result["let"] = function(self, name, f)
  return Result.bind(self, name, function(record)
    return succeed(f(record))
  end)
end

local STOP, DONE = {}, {}

--- Runs `body(run)` on a coroutine. `run(res)` returns the success, or stops
--- the body, which then gives that failure.
---@param body fun(run: fun(res: leffect.Result): any): any
---@return leffect.Result
function Result.gen(body)
  checkFunction(body, "Result.gen")
  local co = coroutine.create(function()
    return DONE,
      body(function(res)
        check(res, "Result.gen")
        if res._tag == "Success" then
          return res.success
        end
        coroutine.yield(STOP, res)
      end)
  end)
  local ok, tag, value = coroutine.resume(co)
  if not ok then
    error(tag, 0)
  end
  if tag == DONE then
    return succeed(value)
  end
  return value
end

-- Text, equality, methods ------------------------------------------------------

ResultMT.__tostring = function(self)
  if self._tag == "Success" then
    return "success(" .. fmt.format(self.success) .. ")"
  end
  return "failure(" .. fmt.format(self.failure) .. ")"
end

ResultMT.__equals = function(self, that)
  if getmetatable(that) ~= ResultMT or self._tag ~= that._tag then
    return false
  end
  if self._tag == "Success" then
    return Equal.equals(self.success, that.success)
  end
  return Equal.equals(self.failure, that.failure)
end

ResultMT.__hash = function(self)
  local payload = self.failure
  if self._tag == "Success" then
    payload = self.success
  end
  return Hash.combine(Hash.string(self._tag), Hash.hash(payload))
end

local methods = {}
for _, name in ipairs({
  "isSuccess",
  "isFailure",
  "match",
  "merge",
  "getOrElse",
  "getOrNull",
  "getOrUndefined",
  "getOrThrow",
  "getOrThrowWith",
  "getSuccess",
  "getFailure",
  "map",
  "mapError",
  "mapBoth",
  "flatMap",
  "andThen",
  "flip",
  "tap",
  "orElse",
  "filterOrFail",
  "bind",
  "bindTo",
  "let",
}) do
  methods[name] = Result[name]
end
ResultMT.__index = methods

return Result
