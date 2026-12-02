--- Cause: the full story of why an effect failed.
---
--- As in Effect v4, a cause is a flat list of reasons, in the order they
--- happened. A reason is an expected failure (`Fail`), a defect (`Die`) or an
--- interruption (`Interrupt`).

---@class leffect.Cause.Fail
---@field _tag "Fail"
---@field error any The expected error, usually a tagged table.

---@class leffect.Cause.Die
---@field _tag "Die"
---@field defect any The thrown value, unchanged.
---@field trace string? The traceback captured where the runtime caught it.

---@class leffect.Cause.Interrupt
---@field _tag "Interrupt"
---@field fiberId integer? The fiber that requested the interruption, if any.

---@alias leffect.Cause.Reason leffect.Cause.Fail|leffect.Cause.Die|leffect.Cause.Interrupt

---@class leffect.Cause
---@field reasons leffect.Cause.Reason[]

---An error value created by the runtime: a tagged table with a message.
---@class leffect.RuntimeError
---@field _tag string
---@field message string

---@class leffect.AsyncFiberError : leffect.RuntimeError
---@field fiber table The fiber that didn't finish.

local Equal = require("leffect.equal")
local Format = require("leffect.format")
local Hash = require("leffect.hash")
local core = require("leffect.core")

local getmetatable, ipairs, pairs, pcall, rawget, setmetatable, tostring, type =
  getmetatable, ipairs, pairs, pcall, rawget, setmetatable, tostring, type
local concat = table.concat

local equals = Equal.equals

local CauseMT = { __name = "leffect.Cause" }

local Cause = {}

---@param reasons leffect.Cause.Reason[]
---@return leffect.Cause
local function make(reasons)
  return setmetatable({ reasons = reasons }, CauseMT)
end

--- The cause with no reasons. Combining with it changes nothing.
Cause.empty = make({})

---@param err any
---@return leffect.Cause
function Cause.fail(err)
  return make({ { _tag = "Fail", error = err } })
end

---@param defect any
---@param trace string?
---@return leffect.Cause
function Cause.die(defect, trace)
  return make({ { _tag = "Die", defect = defect, trace = trace } })
end

---@param fiberId integer?
---@return leffect.Cause
function Cause.interrupt(fiberId)
  return make({ { _tag = "Interrupt", fiberId = fiberId } })
end

--- A cause holding a copy of `reasons`, duplicates included.
---@param reasons leffect.Cause.Reason[]
---@return leffect.Cause
function Cause.fromReasons(reasons)
  local copy = {}
  for i = 1, #reasons do
    copy[i] = reasons[i]
  end
  return make(copy)
end

---@param value any
---@return boolean
function Cause.isCause(value)
  return getmetatable(value) == CauseMT
end

---@param cause leffect.Cause
---@return boolean
function Cause.isEmpty(cause)
  return cause.reasons[1] == nil
end

--- Today's rule, and the fallback when a user method raises: two reasons
--- are the same if they are one table, or have the same tag and raw-equal
--- payloads.
---@param a table
---@param b table
---@return boolean
local function sameReason(a, b)
  if a == b then
    return true
  end
  local tag = a._tag
  if tag ~= b._tag then
    return false
  elseif tag == "Fail" then
    return a.error == b.error
  elseif tag == "Die" then
    return a.defect == b.defect
  end
  return a.fiberId == b.fiberId
end

--- Two reasons are equal when they have the same tag and equal payloads. A
--- Die's `trace` isn't compared (§47.1, decision 71).
---@param a leffect.Cause.Reason
---@param b leffect.Cause.Reason
---@return boolean
local function reasonEquals(a, b)
  local tag = a._tag
  if tag ~= b._tag then
    return false
  elseif tag == "Fail" then
    return equals(a.error, b.error)
  elseif tag == "Die" then
    return equals(a.defect, b.defect)
  end
  return a.fiberId == b.fiberId
end

---@param reason leffect.Cause.Reason
---@return integer
local function reasonHash(reason)
  local tag = reason._tag
  local payload
  if tag == "Fail" then
    payload = reason.error
  elseif tag == "Die" then
    payload = reason.defect
  else
    payload = reason.fiberId
  end
  return Hash.combine(Hash.string(tag), Hash.hash(payload))
end

--- `reasonEquals`, falling back on `sameReason` if a user `__equals` or
--- `__hash` raises: `combine` runs in the run loop, and must not raise
--- (decision 72).
---@param a leffect.Cause.Reason
---@param b leffect.Cause.Reason
---@return boolean
local function sameReasonSafe(a, b)
  if a == b then
    return true
  end
  local ok, same = pcall(reasonEquals, a, b)
  if ok then
    return same
  end
  return sameReason(a, b)
end

--- The reasons kept so far, grouped by hash (4.1.5's `dedupeReasons`).
--- Reasons whose hash raised go in `unhashed`, and are compared with every
--- kept reason.
---@class leffect.Cause.Kept
---@field list leffect.Cause.Reason[]
---@field n integer
---@field buckets table<integer, leffect.Cause.Reason[]>
---@field unhashed leffect.Cause.Reason[]

---@param candidates leffect.Cause.Reason[]?
---@param reason leffect.Cause.Reason
---@return boolean
local function anySame(candidates, reason)
  if candidates then
    for i = 1, #candidates do
      if sameReasonSafe(candidates[i], reason) then
        return true
      end
    end
  end
  return false
end

--- Appends `reason` to `kept` unless an equal reason is already there.
---@param kept leffect.Cause.Kept
---@param reason leffect.Cause.Reason
local function addDistinct(kept, reason)
  local ok, h = pcall(reasonHash, reason)
  if ok then
    local bucket = kept.buckets[h]
    if anySame(bucket, reason) or anySame(kept.unhashed, reason) then
      return
    end
    if bucket then
      bucket[#bucket + 1] = reason
    else
      kept.buckets[h] = { reason }
    end
  else
    if anySame(kept.list, reason) then
      return
    end
    kept.unhashed[#kept.unhashed + 1] = reason
  end
  kept.n = kept.n + 1
  kept.list[kept.n] = reason
end

--- The reasons of `left` followed by those of `right`, keeping only the first
--- of each set of equal reasons, under Equal (4.1.5's `causeCombine`). If
--- either cause is empty, returns the other; if the result has the same
--- reasons as `left`, returns `left`.
---@param left leffect.Cause
---@param right leffect.Cause
---@return leffect.Cause
function Cause.combine(left, right)
  local a, b = left.reasons, right.reasons
  local na, nb = #a, #b
  if na == 0 then
    return right
  elseif nb == 0 then
    return left
  end
  ---@type leffect.Cause.Kept
  local kept = { list = {}, n = 0, buckets = {}, unhashed = {} }
  for i = 1, na do
    addDistinct(kept, a[i])
  end
  local keptLeft = kept.n == na
  for j = 1, nb do
    addDistinct(kept, b[j])
  end
  local merged, n = kept.list, kept.n
  if keptLeft and n == na then
    return left
  end
  return make(merged)
end

--- Appends the Interrupt reasons of `interrupts` whose fiber ID `cause` doesn't
--- have yet (4.1.5's `causeAddInterrupts`). Every other reason stays as it is,
--- duplicates included. Returns `cause` itself when nothing is missing.
---@param cause leffect.Cause
---@param interrupts leffect.Cause
---@return leffect.Cause
function Cause.addInterrupts(cause, interrupts)
  local reasons, added = cause.reasons, interrupts.reasons
  local out, n = nil, #reasons
  for j = 1, #added do
    local reason = added[j]
    if reason._tag == "Interrupt" then
      local list, present = out or reasons, false
      for i = 1, n do
        local other = list[i]
        if other._tag == "Interrupt" and other.fiberId == reason.fiberId then
          present = true
          break
        end
      end
      if not present then
        if not out then
          out = {}
          for i = 1, n do
            out[i] = reasons[i]
          end
        end
        n = n + 1
        out[n] = reason
      end
    end
  end
  if not out then
    return cause
  end
  return make(out)
end

---@param cause leffect.Cause
---@param tag string
---@param field string
---@return any[] values
---@return integer count
local function collect(cause, tag, field)
  local values, count = {}, 0
  local reasons = cause.reasons
  for i = 1, #reasons do
    local reason = reasons[i]
    if reason._tag == tag then
      count = count + 1
      values[count] = reason[field]
    end
  end
  return values, count
end

---@param cause leffect.Cause
---@param tag string
---@return table?
local function find(cause, tag)
  local reasons = cause.reasons
  for i = 1, #reasons do
    local reason = reasons[i]
    if reason._tag == tag then
      return reason
    end
  end
  return nil
end

--- Returns the errors of all `Fail` reasons, in order, and their count. The
--- count matters when an error is nil.
---@param cause leffect.Cause
---@return any[] errors
---@return integer count
function Cause.failures(cause)
  return collect(cause, "Fail", "error")
end

--- Returns the defects of all `Die` reasons, in order, and their count.
---@param cause leffect.Cause
---@return any[] defects
---@return integer count
function Cause.defects(cause)
  return collect(cause, "Die", "defect")
end

--- Returns the distinct IDs of the fibers that interrupted, in order.
---@param cause leffect.Cause
---@return integer[]
function Cause.interruptors(cause)
  local ids, n, seen = {}, 0, {}
  local reasons = cause.reasons
  for i = 1, #reasons do
    local reason = reasons[i]
    if reason._tag == "Interrupt" then
      local id = reason.fiberId
      if id ~= nil and not seen[id] then
        seen[id] = true
        n = n + 1
        ids[n] = id
      end
    end
  end
  return ids
end

--- Returns `true, error` for the first `Fail` reason, or `false` if there is none.
---@param cause leffect.Cause
---@return boolean found
---@return any error
function Cause.findError(cause)
  local reason = find(cause, "Fail")
  if reason then
    return true, reason.error
  end
  return false, nil
end

--- The first `Fail` reason's error as an Option (specifications/69-runtime-options.md
--- §69.2).
---@param cause leffect.Cause
---@return leffect.Option
function Cause.findErrorOption(cause)
  local Option = require("leffect.option")
  local found, err = Cause.findError(cause)
  if found then
    return Option.some(err)
  end
  return Option.none()
end

--- Returns `true, defect` for the first `Die` reason, or `false` if there is none.
---@param cause leffect.Cause
---@return boolean found
---@return any defect
function Cause.findDefect(cause)
  local reason = find(cause, "Die")
  if reason then
    return true, reason.defect
  end
  return false, nil
end

--- True if the cause has an expected failure.
---@param cause leffect.Cause
---@return boolean
function Cause.hasFails(cause)
  return find(cause, "Fail") ~= nil
end

--- True if the cause has a defect.
---@param cause leffect.Cause
---@return boolean
function Cause.hasDies(cause)
  return find(cause, "Die") ~= nil
end

--- True if the cause has an interruption.
---@param cause leffect.Cause
---@return boolean
function Cause.hasInterrupts(cause)
  return find(cause, "Interrupt") ~= nil
end

--- If the cause has both Fail and Die reasons, returns a cause where each Fail
--- became a Die holding its error, in place (4.1.5's `causeElectDefects`). A
--- Fail whose error is a Done stays as it is, so that pulls still end.
--- Otherwise returns the cause itself.
---@param cause leffect.Cause
---@return leffect.Cause
function Cause.electDefects(cause)
  local reasons = cause.reasons
  local n = #reasons
  local hasFail, hasDie = false, false
  for i = 1, n do
    local tag = reasons[i]._tag
    if tag == "Fail" then
      hasFail = true
    elseif tag == "Die" then
      hasDie = true
    end
  end
  if not (hasFail and hasDie) then
    return cause
  end
  local elected = {}
  for i = 1, n do
    local reason = reasons[i]
    if reason._tag == "Fail" and not Cause.isDone(reason.error) then
      elected[i] = { _tag = "Die", defect = reason.error }
    else
      elected[i] = reason
    end
  end
  return make(elected)
end

--- What a typed recovery handler may recover (4.1.5's `findRecoverableError`).
--- A cause with a defect is not recoverable.
--- - With no Die, returns `true` and the first error, if there is a Fail.
--- - Otherwise returns `false` and the cause to fail with instead: the
---   elected cause if it has a Die, else the cause itself.
---@param cause leffect.Cause
---@return boolean found
---@return any errorOrCause
function Cause.findRecoverableError(cause)
  if find(cause, "Die") then
    return false, Cause.electDefects(cause)
  end
  local reason = find(cause, "Fail")
  if reason then
    return true, reason.error
  end
  return false, cause
end

--- True if the cause has at least one reason, and every reason is an
--- interruption.
---@param cause leffect.Cause
---@return boolean
function Cause.hasInterruptsOnly(cause)
  local reasons = cause.reasons
  local n = #reasons
  if n == 0 then
    return false
  end
  for i = 1, n do
    if reasons[i]._tag ~= "Interrupt" then
      return false
    end
  end
  return true
end

--- Reduces a cause to a single value to throw, as Effect TS does: the first
--- error, else the first defect, else a message about interruption, else a
--- message about the empty cause.
---@param cause leffect.Cause
---@return any
function Cause.squash(cause)
  local reason = find(cause, "Fail")
  if reason then
    return reason.error
  end
  reason = find(cause, "Die")
  if reason then
    return reason.defect
  end
  if find(cause, "Interrupt") then
    return "All fibers interrupted without error"
  end
  return "Empty cause"
end

local ErrorMT = {
  __name = "leffect.RuntimeError",
  __tostring = function(err)
    if err.message == "" then
      return err._tag
    end
    return err._tag .. ": " .. err.message
  end,
}

--- The error `Random.choice` fails with on an empty list. Its message is
--- optional, and empty by default, as in v4.
---@param message string?
---@return leffect.RuntimeError
function Cause.NoSuchElementError(message)
  return setmetatable({ _tag = "NoSuchElementError", message = message or "" }, ErrorMT)
end

--- The error `Effect.timeout` fails with.
---@param message string?
---@return leffect.RuntimeError
function Cause.TimeoutError(message)
  return setmetatable(
    { _tag = "TimeoutError", message = message or "Operation timed out" },
    ErrorMT
  )
end

local DoneMT = {
  __name = "leffect.Cause.Done",
  __tostring = function()
    return "Done"
  end,
}

local DONE = setmetatable({ _tag = "Done" }, DoneMT)

--- The error that marks a normal end, of a queue for instance
--- (specifications/37-queue.md §37.1, 4.1.5's `Cause.Done`). Without a value
--- it returns one shared table.
---@param value any
---@return { _tag: "Done", value: any }
function Cause.Done(value)
  if value == nil then
    return DONE
  end
  return setmetatable({ _tag = "Done", value = value }, DoneMT)
end

--- Whether `value` was made by `Cause.Done`. A plain `{ _tag = "Done" }` isn't.
---@param value any
---@return boolean
function Cause.isDone(value)
  return getmetatable(value) == DoneMT
end

local DONE_EXIT = core.exitFailCause(Cause.fail(DONE))

--- An effect that fails with `Cause.Done(value)`: how a pull says that
--- nothing is left (specifications/99-stream.md §99.1, 4.1.5's `Cause.done`).
--- Without a value it returns one shared effect.
---@param value any
---@return leffect.Effect
function Cause.done(value)
  if value == nil then
    return DONE_EXIT
  end
  return core.exitFailCause(Cause.fail(Cause.Done(value)))
end

--- The defect `Effect.runSync` dies with when the effect doesn't finish
--- synchronously.
---@param fiber table The fiber that didn't finish.
---@return leffect.AsyncFiberError
function Cause.AsyncFiberError(fiber)
  return setmetatable({
    _tag = "AsyncFiberError",
    message = "An asynchronous effect was executed with Effect.runSync",
    fiber = fiber,
  }, ErrorMT)
end

-- Equality (specifications/47-runtime-values.md §47.1, §47.3) --------------

--- Two causes are equal when their reasons are equal, in order.
---@param a leffect.Cause
---@param b any
---@return boolean
CauseMT.__equals = function(a, b)
  if getmetatable(b) ~= CauseMT then
    return false
  end
  local x, y = a.reasons, b.reasons
  local n = #x
  if n ~= #y then
    return false
  end
  for i = 1, n do
    if not reasonEquals(x[i], y[i]) then
      return false
    end
  end
  return true
end

--- `Hash.array` of the reasons' hashes.
---@param cause leffect.Cause
---@return integer
CauseMT.__hash = function(cause)
  local reasons, hashes = cause.reasons, {}
  for i = 1, #reasons do
    hashes[i] = reasonHash(reasons[i])
  end
  return Hash.array(hashes)
end

--- Two Dones are equal when their values are equal.
---@param a { value: any }
---@param b any
---@return boolean
DoneMT.__equals = function(a, b)
  return getmetatable(b) == DoneMT and equals(a.value, b.value)
end

---@param done { value: any }
---@return integer
DoneMT.__hash = function(done)
  return Hash.combine(Hash.string("Done"), Hash.hash(done.value))
end

-- Text (specifications/76-loggers.md §77.1) -----------------------------------

local function hasToString(value)
  local mt = getmetatable(value)
  return type(mt) == "table" and rawget(mt, "__tostring") ~= nil
end

--- The format text of a table, ignoring its `__tostring`.
local function plainText(t)
  local copy = {}
  for k, v in pairs(t) do
    copy[k] = v
  end
  return Format.format(copy)
end

--- Indents `text` as a nested cause: its first line after `[cause]: `, and
--- every line after two spaces.
local function nested(text)
  local out = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    out[#out + 1] = (#out == 0 and "  [cause]: " or "  ") .. line
  end
  return concat(out, "\n")
end

local block

--- The block for one error value, as v4's `causePrettyError`.
---@param value any
---@param trace string?
---@param seen table<table, true>
---@return string
block = function(value, trace, seen)
  local name, message = "Error", nil
  local kind = type(value)
  if value == nil or value == false then
    message = "Unknown error: " .. tostring(value)
  elseif kind == "string" then
    message = value
  elseif kind == "table" then
    seen[value] = true
    local text, tag, own = value.message, value._tag, value.name
    local printable = hasToString(value)
    if type(own) == "string" then
      name = own
    elseif type(tag) == "string" and (type(text) == "string" or not printable) then
      name = tag
    end
    if type(text) == "string" then
      message = text
    else
      if printable then
        local ok, result = pcall(tostring, value)
        if ok and type(result) == "string" then
          message = result
        end
      end
      if message == nil then
        message = plainText(value)
      end
    end
  else
    message = Format.format(value)
  end
  local out = name .. ": " .. message
  if type(trace) == "string" then
    out = out .. "\n" .. trace
  end
  if kind == "table" then
    local inner = value.cause
    if inner ~= nil and not (type(inner) == "table" and seen[inner]) then
      out = out .. " {\n" .. nested(block(inner, nil, seen)) .. "\n}"
    end
  end
  return out
end

--- The text of `cause`, as v4's `Cause.pretty`: one block per Fail and Die,
--- in order, or one block for a cause of interrupts alone; `""` when empty.
---@param cause leffect.Cause
---@return string
function Cause.pretty(cause)
  local blocks, interrupts = {}, {}
  for _, reason in ipairs(cause.reasons) do
    if reason._tag == "Fail" then
      blocks[#blocks + 1] = block(reason.error, nil, {})
    elseif reason._tag == "Die" then
      blocks[#blocks + 1] = block(reason.defect, reason.trace, {})
    else
      interrupts[#interrupts + 1] = reason
    end
  end
  if #blocks == 0 and #interrupts > 0 then
    local lines = { "InterruptCause: The fiber was interrupted by:" }
    for _, reason in ipairs(interrupts) do
      local id = reason.fiberId ~= nil and ("#" .. tostring(reason.fiberId)) or "unknown"
      lines[#lines + 1] = "    at fiber (" .. id .. ")"
    end
    return "InterruptError: All fibers interrupted without error {\n"
      .. nested(concat(lines, "\n"))
      .. "\n}"
  end
  return concat(blocks, "\n")
end

return Cause
