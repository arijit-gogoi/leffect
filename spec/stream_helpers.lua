-- Helpers for the stream specs (specifications/109-m12-plan.md §109). Not a
-- spec file itself: busted only runs files whose names contain "_spec".
--
-- A case gets its own test scheduler and a log of timestamped lines, as the
-- ground truth's ctl-harness.mjs prints them: `t=<ms> <message>`.

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Exit = leffect.Exit
local Option = leffect.Option
local Result = leffect.Result
local Stream = leffect.Stream
local TestScheduler = require("leffect.scheduler.test")

local H = {}

local show

---@param reason table
---@return string
local function reasonStr(reason)
  if reason._tag == "Fail" then
    if Cause.isDone(reason.error) then
      return "Fail(Done(" .. show(reason.error.value) .. "))"
    end
    return "Fail(" .. show(reason.error) .. ")"
  elseif reason._tag == "Die" then
    local defect = reason.defect
    if Cause.isDone(defect) then
      return "Die(Done(...))"
    elseif type(defect) == "string" then
      -- A raise carries its position; the ground truth has none.
      defect = defect:match("^[^\n]-:%d+: (.*)$") or defect
    end
    return "Die(" .. show(defect) .. ")"
  end
  return "Interrupt"
end

--- A cause as `[Fail("e"), Interrupt]`.
---@param cause leffect.Cause
---@return string
function H.causeStr(cause)
  local parts = {}
  for i, reason in ipairs(cause.reasons) do
    parts[i] = reasonStr(reason)
  end
  return "[" .. table.concat(parts, ", ") .. "]"
end

--- An exit as `Success(x)` or `Failure[...]`; nil as `nil`.
---@param exit leffect.Exit?
---@return string
function H.exitStr(exit)
  if exit == nil then
    return "nil"
  elseif exit._tag == "Success" then
    return "Success(" .. show(exit.value) .. ")"
  end
  return "Failure" .. H.causeStr(exit.cause)
end

local function keyOrder(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then
    return ta < tb
  end
  return a < b
end

--- A value as text: lists with `n` as `[1,2]`, records as `{"k":v}`, Options
--- as `some(x)` and `none`, strings quoted, nil as `nil`.
---@param value any
---@return string
show = function(value)
  local kind = type(value)
  if value == nil then
    return "nil"
  elseif kind == "string" then
    return string.format("%q", value)
  elseif kind == "number" then
    if value % 1 == 0 and value > -2 ^ 53 and value < 2 ^ 53 then
      return string.format("%d", value)
    end
    return tostring(value)
  elseif kind ~= "table" then
    return tostring(value)
  elseif Option.isOption(value) then
    if value._tag == "Some" then
      return "some(" .. show(value.value) .. ")"
    end
    return "none"
  elseif Exit.isExit(value) then
    return H.exitStr(value)
  elseif Cause.isCause(value) then
    return H.causeStr(value)
  elseif Result.isResult(value) then
    if value._tag == "Success" then
      return "succeed(" .. show(value.success) .. ")"
    end
    return "fail(" .. show(value.failure) .. ")"
  elseif type(value.n) == "number" then
    local parts = {}
    for i = 1, value.n do
      parts[i] = show(value[i])
    end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys, max, positional = {}, 0, true
  for k in pairs(value) do
    keys[#keys + 1] = k
    if type(k) == "number" and k >= 1 and k % 1 == 0 then
      max = math.max(max, k)
    else
      positional = false
    end
  end
  if positional and max > 0 then
    -- A tuple: a list read by position (§99.7).
    local parts = {}
    for i = 1, max do
      parts[i] = show(value[i])
    end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  table.sort(keys, keyOrder)
  local parts = {}
  for i, k in ipairs(keys) do
    parts[i] = string.format("%q", tostring(k)) .. ":" .. show(value[k])
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

H.show = show

--- A list with `n` of the arguments.
function H.list(...)
  return { n = select("#", ...), ... }
end

---@class StreamCase
---@field scheduler leffect.TestScheduler
---@field lines string[]

--- A new case: a test scheduler and an empty log.
---@return table
function H.case()
  local scheduler = TestScheduler.new()
  local ctx = { scheduler = scheduler, lines = {} }

  local function now()
    local t = scheduler:now()
    if t % 1 == 0 then
      return string.format("%d", t)
    end
    return tostring(t)
  end

  --- Appends `t=<now> <message>` to the log, now.
  function ctx.say(message)
    ctx.lines[#ctx.lines + 1] = "t=" .. now() .. " " .. message
  end

  --- An effect that appends a line when it runs.
  function ctx.log(message)
    return Effect.sync(function()
      ctx.say(message)
    end)
  end

  --- A stream that emits chunks at absolute virtual times, logging
  --- `name start` and `name pull#k` when `name` is given. Each entry is
  --- `{ t, {1, 2} }`, `{ t, "end" }`, `{ t, "fail", e }` or `{ t, "die", d }`.
  function ctx.timed(spec, name)
    return Stream.fromPull(Effect.sync(function()
      local i = 0
      if name then
        ctx.say(name .. " start")
      end
      return Effect.suspend(function()
        if name then
          ctx.say(name .. " pull#" .. (i + 1))
        end
        if i >= #spec then
          return Cause.done()
        end
        i = i + 1
        local entry = spec[i]
        local t, what, extra = entry[1], entry[2], entry[3]
        local wait = Effect.void
        if t > scheduler:now() then
          wait = Effect.sleep(t - scheduler:now())
        end
        return Effect.flatMap(wait, function()
          if what == "end" then
            return Cause.done()
          elseif what == "fail" then
            return Effect.fail(extra)
          elseif what == "die" then
            return Effect.die(extra)
          end
          local chunk = { n = #what }
          for j = 1, #what do
            chunk[j] = what[j]
          end
          return Effect.succeed(chunk)
        end)
      end)
    end))
  end

  --- `timed` with every chunk at time 0.
  function ctx.chunks(list, name)
    local spec = {}
    for i, chunk in ipairs(list) do
      spec[i] = { 0, chunk }
    end
    return ctx.timed(spec, name)
  end

  --- The stream with its own scope's exit logged as `name exit <exit>`.
  function ctx.fin(stream, name)
    return Stream.onExit(stream, function(exit)
      return ctx.log(name .. " exit " .. H.exitStr(exit))
    end)
  end

  --- Runs `effect`, logs `end <exit>`, and moves the clock up to
  --- `opts.adjust` (5000 by default). A fiber still running then is
  --- interrupted. Returns the log and the exit.
  function ctx.run(effect, opts)
    local horizon = (opts and opts.adjust) or 5000
    local fiber = scheduler:fork(Effect.onExit(effect, function(exit)
      return ctx.log("end " .. H.exitStr(exit))
    end))
    scheduler:advance(horizon)
    if not fiber.exit then
      ctx.say("still running; interrupting")
      fiber:interruptUnsafe(nil)
      scheduler:flush()
      ctx.say("exit after interrupt " .. H.exitStr(fiber.exit))
    end
    return ctx.lines, fiber.exit
  end

  --- Runs the stream with `runForEachArray`, logging `emit <chunk>`.
  function ctx.emits(stream, opts)
    return ctx.run(
      Stream.runForEachArray(stream, function(chunk)
        return ctx.log("emit " .. show(chunk))
      end),
      opts
    )
  end

  --- The effect, logging `<name> returned <value>` on success.
  function ctx.returned(effect, name)
    return Effect.flatMap(effect, function(value)
      return Effect.as(ctx.log(name .. " returned " .. show(value)), value)
    end)
  end

  return ctx
end

--- Runs `effect` on a fresh test scheduler to the end, and returns the exit.
---@param effect leffect.Effect
---@return leffect.Exit
function H.exit(effect)
  local scheduler = TestScheduler.new()
  local exit = scheduler:run(effect)
  assert(exit, "the effect didn't finish")
  return exit
end

--- Asserts that `exit` is a Failure, and returns its cause.
H.causeOf = require("spec.helpers").causeOf

--- The chunks a stream emits, as text, then `end <exit>`.
---@param stream leffect.Stream
---@return string
function H.chunks(stream)
  local parts = {}
  local exit = H.exit(Stream.runForEachArray(stream, function(chunk)
    return Effect.sync(function()
      parts[#parts + 1] = show(chunk)
    end)
  end))
  parts[#parts + 1] = "end " .. H.exitStr(exit)
  return table.concat(parts, " ")
end

--- The value `runCollect` gives, as text, or the failure.
---@param stream leffect.Stream
---@return string
function H.collect(stream)
  local exit = H.exit(Stream.runCollect(stream))
  if exit and exit._tag == "Success" then
    return show(exit.value)
  end
  return H.exitStr(exit)
end

return H
