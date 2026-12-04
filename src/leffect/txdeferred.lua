--- TxDeferred: a result set once, and awaited in transactions
--- (specifications/114-txref.md §115.1, 4.1.5's `TxDeferred` module).
---
--- ```lua
--- local d = Effect.runSync(TxDeferred.make())
--- local waiter = Effect.fork(TxDeferred.await(d)) -- retries until done
--- local done = TxDeferred.succeed(d, 42)          -- succeeds with true
--- ```
---
--- A TxDeferred holds a TxRef, the public field `ref`, whose value is an
--- Option of a Result: none until the TxDeferred is done, then some of the
--- Result. Each function is a transaction, or joins the one it runs in.

local Effect = require("leffect.effect")
local Option = require("leffect.option")
local Result = require("leffect.result")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, setmetatable = error, getmetatable, setmetatable

local describe = runtime.describe

---A result set once, awaited in transactions.
---@class leffect.TxDeferred
---@field ref leffect.TxRef Holds none, or some of the Result.
---@field await fun(self: leffect.TxDeferred): leffect.Effect
---@field poll fun(self: leffect.TxDeferred): leffect.Effect
---@field done fun(self: leffect.TxDeferred, result: leffect.Result): leffect.Effect
---@field succeed fun(self: leffect.TxDeferred, value: any): leffect.Effect
---@field fail fun(self: leffect.TxDeferred, err: any): leffect.Effect

local methods = {}

local TxDeferredMT = { __index = methods, __name = "leffect.TxDeferred" }

local TxDeferred = {}

---@param value any
---@param name string
local function checkTxDeferred(value, name)
  if getmetatable(value) ~= TxDeferredMT then
    error(name .. ": expected a TxDeferred, got " .. describe(value), 3)
  end
end

--- An effect that succeeds with a new TxDeferred, not done.
---@return leffect.Effect
function TxDeferred.make()
  return core.map(TxRef.make(Option.none()), function(ref)
    return setmetatable({ ref = ref }, TxDeferredMT)
  end)
end

--- Whether `value` is a TxDeferred.
---@param value any
---@return boolean
function TxDeferred.isTxDeferred(value)
  return getmetatable(value) == TxDeferredMT
end

--- Succeeds with the value, or fails with the error, once `d` is done.
--- Until then, it retries.
---@param d leffect.TxDeferred
---@return leffect.Effect
function TxDeferred.await(d)
  checkTxDeferred(d, "TxDeferred.await")
  return Effect.tx(core.flatMap(TxRef.get(d.ref), function(option)
    if option._tag == "None" then
      return Effect.txRetry
    end
    local result = option.value
    if result._tag == "Success" then
      return core.exitSucceed(result.success)
    end
    return Effect.fail(result.failure)
  end))
end

--- Succeeds with none, or with some of the Result.
---@param d leffect.TxDeferred
---@return leffect.Effect
function TxDeferred.poll(d)
  checkTxDeferred(d, "TxDeferred.poll")
  return TxRef.get(d.ref)
end

---@param d leffect.TxDeferred
---@param result leffect.Result
---@return leffect.Effect
local function done(d, result)
  return TxRef.modify(d.ref, function(current)
    if current._tag == "Some" then
      return false, current
    end
    return true, Option.some(result)
  end)
end

--- Makes `d` done with `result`, and succeeds with true. If `d` was already
--- done, changes nothing and succeeds with false.
---@param d leffect.TxDeferred
---@param result leffect.Result
---@return leffect.Effect
function TxDeferred.done(d, result)
  checkTxDeferred(d, "TxDeferred.done")
  if not Result.isResult(result) then
    error("TxDeferred.done: expected a Result, got " .. describe(result), 2)
  end
  return done(d, result)
end

--- `done(d, Result.succeed(value))`.
---@param d leffect.TxDeferred
---@param value any
---@return leffect.Effect
function TxDeferred.succeed(d, value)
  checkTxDeferred(d, "TxDeferred.succeed")
  return done(d, Result.succeed(value))
end

--- `done(d, Result.fail(err))`.
---@param d leffect.TxDeferred
---@param err any
---@return leffect.Effect
function TxDeferred.fail(d, err)
  checkTxDeferred(d, "TxDeferred.fail")
  return done(d, Result.fail(err))
end

methods.await = TxDeferred.await
methods.poll = TxDeferred.poll
methods.done = TxDeferred.done
methods.succeed = TxDeferred.succeed
methods.fail = TxDeferred.fail

return TxDeferred
