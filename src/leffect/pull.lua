--- Pull: the Done helpers for pulls (specifications/99-stream.md §99.3,
--- 4.1.5's `Pull` module).
---
--- A pull is an effect that, each time it runs, succeeds with the next value,
--- fails with an error, or fails with `Cause.Done(leftover)` once nothing is
--- left. A stream's pull succeeds with chunks.
---
--- ```lua
--- local pull = Cause.done(42)
--- Effect.runSync(Pull.catchDone(pull, function(leftover)
---   return Effect.succeed(leftover)
--- end)) --> 42
--- ```
---
--- The filters return a Result, whose success means that the input passed,
--- as v4's filters do.

local Cause = require("leffect.cause")
local Result = require("leffect.result")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, type = error, type

local exitSucceed, exitFailCause = core.exitSucceed, core.exitFailCause
local OP_SUCCESS = core.OP_SUCCESS
local isDone = Cause.isDone
local describe = runtime.describe

local Pull = {}

---@param cause any
---@param name string The public function, for the message.
local function checkCause(cause, name)
  if not Cause.isCause(cause) then
    error(name .. ": expected a Cause, got " .. describe(cause), 3)
  end
end

---@param f any
---@param name string
local function checkFunction(f, name)
  if type(f) ~= "function" then
    error(name .. ": expected a function, got " .. describe(f), 3)
  end
end

---@param reason table
---@return boolean
local function isDoneFailure(reason)
  return reason._tag == "Fail" and isDone(reason.error)
end

--- Whether `reason` is a Fail whose error is a Done (Pull.ts 265).
---@param reason leffect.Cause.Reason
---@return boolean
function Pull.isDoneFailure(reason)
  if type(reason) ~= "table" then
    error("Pull.isDoneFailure: expected a reason, got " .. describe(reason), 2)
  end
  return isDoneFailure(reason)
end

--- Whether a reason of `cause` is a Fail whose error is a Done (Pull.ts 247).
---@param cause leffect.Cause
---@return boolean
function Pull.isDoneCause(cause)
  checkCause(cause, "Pull.isDoneCause")
  local reasons = cause.reasons
  for i = 1, #reasons do
    if isDoneFailure(reasons[i]) then
      return true
    end
  end
  return false
end

---@param cause leffect.Cause
---@return leffect.Result
local function filterDone(cause)
  local done, hasFailure = nil, false
  local reasons = cause.reasons
  for i = 1, #reasons do
    local reason = reasons[i]
    if isDoneFailure(reason) then
      if done == nil then
        done = reason.error
      end
    elseif reason._tag ~= "Interrupt" then
      hasFailure = true
    end
  end
  if done == nil then
    return Result.fail(cause)
  elseif hasFailure then
    local kept, n = {}, 0
    for i = 1, #reasons do
      local reason = reasons[i]
      if not isDoneFailure(reason) then
        n = n + 1
        kept[n] = reason
      end
    end
    return Result.fail(Cause.fromReasons(kept))
  end
  return Result.succeed(done)
end

--- A Result (Pull.ts 290). It succeeds with the first Done when `cause` has
--- one and no reason other than Done and Interrupt. It fails with `cause`
--- when there is no Done. With a Done and another reason, it fails with
--- `cause` minus its Done reasons.
---@param cause leffect.Cause
---@return leffect.Result
function Pull.filterDone(cause)
  checkCause(cause, "Pull.filterDone")
  return filterDone(cause)
end

--- The same function as `filterDone` (Pull.ts 331).
Pull.filterDoneVoid = Pull.filterDone

--- Succeeds with `cause` when no reason is a Done, else fails with it
--- (Pull.ts 355).
---@param cause leffect.Cause
---@return leffect.Result
function Pull.filterNoDone(cause)
  checkCause(cause, "Pull.filterNoDone")
  local reasons = cause.reasons
  for i = 1, #reasons do
    if isDoneFailure(reasons[i]) then
      return Result.fail(cause)
    end
  end
  return Result.succeed(cause)
end

---@param cause leffect.Cause
---@return leffect.Result
local function filterDoneLeftover(cause)
  local done = filterDone(cause)
  if done._tag == "Failure" then
    return done
  end
  return Result.succeed(done.success.value)
end

--- `filterDone`, but succeeds with the Done's value (Pull.ts 376).
---@param cause leffect.Cause
---@return leffect.Result
function Pull.filterDoneLeftover(cause)
  checkCause(cause, "Pull.filterDoneLeftover")
  return filterDoneLeftover(cause)
end

---@param cause leffect.Cause
---@return leffect.Exit
local function doneExitFromCause(cause)
  local halt = filterDone(cause)
  if halt._tag == "Success" then
    return exitSucceed(halt.success.value)
  end
  return exitFailCause(halt.failure)
end

--- An Exit: a success with the Done's value when `filterDone` succeeds, else
--- a failure with the cause it failed with (Pull.ts 406).
---@param cause leffect.Cause
---@return leffect.Exit
function Pull.doneExitFromCause(cause)
  checkCause(cause, "Pull.doneExitFromCause")
  return doneExitFromCause(cause)
end

--- Internal: `doneExitFromCause` without the check, for the stream modules.
Pull._doneExitFromCause = doneExitFromCause

--- Recovers from a Done with `f(leftover)`. Other failures pass through
--- (Pull.ts 165). Like every recovery handler, it doesn't run while its
--- fiber is interrupted and interruptible.
---@param effect leffect.Effect
---@param f fun(leftover: any): leffect.Effect
---@return leffect.Effect
function Pull.catchDone(effect, f)
  if not core.isEffect(effect) then
    error("Pull.catchDone: expected an effect, got " .. describe(effect), 2)
  end
  checkFunction(f, "Pull.catchDone")
  return core.catchCause(effect, function(cause)
    local leftover = filterDoneLeftover(cause)
    if leftover._tag == "Success" then
      return f(leftover.success)
    end
    return exitFailCause(leftover.failure)
  end)
end

---@class leffect.Pull.MatchOptions
---@field onSuccess fun(value: any): leffect.Effect
---@field onFailure fun(cause: leffect.Cause): leffect.Effect
---@field onDone fun(leftover: any): leffect.Effect

--- Runs `pull`. A success goes to `onSuccess`, a Done to `onDone` with its
--- value, and any other cause to `onFailure` (Pull.ts 438).
---@param pull leffect.Effect
---@param options leffect.Pull.MatchOptions
---@return leffect.Effect
function Pull.matchEffect(pull, options)
  if not core.isEffect(pull) then
    error("Pull.matchEffect: expected an effect, got " .. describe(pull), 2)
  end
  if type(options) ~= "table" then
    error("Pull.matchEffect: expected an options table, got " .. describe(options), 2)
  end
  local onSuccess, onFailure, onDone = options.onSuccess, options.onFailure, options.onDone
  checkFunction(onSuccess, "Pull.matchEffect")
  checkFunction(onFailure, "Pull.matchEffect")
  checkFunction(onDone, "Pull.matchEffect")
  return core.flatMap(core.exit(pull), function(exit)
    if exit._op == OP_SUCCESS then
      return onSuccess(exit.value)
    end
    local halt = filterDone(exit.cause)
    if halt._tag == "Success" then
      return onDone(halt.success.value)
    end
    return onFailure(halt.failure)
  end)
end

return Pull
