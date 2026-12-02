--- Schedule: when, and how often, to repeat or retry an effect
--- (specifications/60-schedule.md §60–§62, 4.1.5's `Schedule` module).
---
--- ```lua
--- local policy = Schedule.exponential("10 millis"):jittered():upTo({ times = 5 })
--- local program = fetch:retry(policy)
--- ```
---
--- A schedule is a table with one field, `step`: an effect that succeeds with
--- a function `step(now, input)`. Running the effect gives fresh state, so one
--- schedule can drive many runs. Each step continues with a pair
--- `{ output, delay }` or ends with `Cause.Done(output)`.

local Cause = require("leffect.cause")
local Clock = require("leffect.clock")
local Context = require("leffect.context")
local Duration = require("leffect.duration")
local Effect = require("leffect.effect")
local Option = require("leffect.option")
local Random = require("leffect.random")
local Result = require("leffect.result")
local core = require("leffect.core")

local error, getmetatable, setmetatable, type = error, getmetatable, setmetatable, type
local fmod = math.fmod

local succeed, flatMap, map = core.exitSucceed, core.flatMap, core.map
local failCause, isEffect = core.exitFailCause, core.isEffect
local fromInputUnsafe, millis, toMillis =
  Duration.fromInputUnsafe, Duration.millis, Duration.toMillis
local zero = Duration.zero

---@class leffect.Schedule
---@field step leffect.Effect Succeeds with a function `step(now, input)`.
---@field addDelay fun(self: leffect.Schedule, f: leffect.Schedule.EffectOf): leffect.Schedule
---@field concat fun(self: leffect.Schedule, other: leffect.Schedule): leffect.Schedule
---@field jittered fun(self: leffect.Schedule): leffect.Schedule
---@field map fun(self: leffect.Schedule, f: fun(meta: leffect.Schedule.Metadata): any): leffect.Schedule
---@field modifyDelay fun(self: leffect.Schedule, f: leffect.Schedule.EffectOf): leffect.Schedule
---@field passthrough fun(self: leffect.Schedule): leffect.Schedule
---@field tap fun(self: leffect.Schedule, f: leffect.Schedule.EffectOf): leffect.Schedule
---@field upTo fun(self: leffect.Schedule, options: leffect.Schedule.UpToOptions): leffect.Schedule
---@field while_ fun(self: leffect.Schedule, predicate: leffect.Schedule.Predicate): leffect.Schedule

---A function of the metadata that returns an effect.
---@alias leffect.Schedule.EffectOf fun(meta: leffect.Schedule.Metadata): leffect.Effect

---A function of the metadata that returns a boolean, or an effect of one.
---@alias leffect.Schedule.Predicate fun(meta: leffect.Schedule.Metadata): boolean|leffect.Effect

---The options `repeat_` and `retry` take instead of a schedule (§62.6).
---@class leffect.Schedule.Options
---@field schedule leffect.Schedule? The schedule to start from; `forever` if nil.
---@field while_ (fun(input: any): boolean|leffect.Effect)? Continue while true.
---@field until_ (fun(input: any): boolean|leffect.Effect)? Continue until true.
---@field times integer? At most this many repetitions.

---@class leffect.Schedule.Metadata
---@field input any The input of this step.
---@field attempt integer 1 on the first step, then 2, 3, ...
---@field start number `now` at the first step, in ms.
---@field now number `now` at this step, in ms.
---@field elapsed number `now - start`, in ms.
---@field elapsedSincePrevious number `now` minus the previous step's `now`, or 0.
---@field output any The output of this step.
---@field duration leffect.Duration The delay of this step.

local Schedule = {}

local ScheduleMT = { __name = "leffect.Schedule" }

-- Done, and v4's Pull helpers (§60.5) ----------------------------------------

local isDone = Cause.isDone

--- An effect that ends a schedule with `value`.
local function done(value)
  return failCause(Cause.fail(Cause.Done(value)))
end

--- v4's Pull.filterDone. Returns true and the value of the first Done when
--- the cause has a Done and, besides it, only interruptions. Otherwise
--- returns false and the cause to fail with: the cause itself if it has no
--- Done, or the cause without its Done reasons.
---@param cause leffect.Cause
---@return boolean isDone
---@return any valueOrCause
local function filterDone(cause)
  local first
  local hasFailure = false
  local reasons = cause.reasons
  for i = 1, #reasons do
    local reason = reasons[i]
    if reason._tag == "Fail" and isDone(reason.error) then
      first = first or reason.error
    elseif reason._tag ~= "Interrupt" then
      hasFailure = true
    end
  end
  if first == nil then
    return false, cause
  elseif not hasFailure then
    return true, first.value
  end
  local kept = {}
  for i = 1, #reasons do
    local reason = reasons[i]
    if not (reason._tag == "Fail" and isDone(reason.error)) then
      kept[#kept + 1] = reason
    end
  end
  return false, Cause.fromReasons(kept)
end

--- v4's Pull.matchEffect. The step's own frames are popped before any
--- handler runs, so a loop through it keeps a constant stack (invariant 34).
---@param effect leffect.Effect
---@param onSuccess fun(value: any): leffect.Effect
---@param onFailure fun(cause: leffect.Cause): leffect.Effect
---@param onDone fun(value: any): leffect.Effect
---@return leffect.Effect
local function matchPull(effect, onSuccess, onFailure, onDone)
  return flatMap(core.exit(effect), function(exit)
    if exit._tag == "Success" then
      return onSuccess(exit.value)
    end
    local isDoneCause, value = filterDone(exit.cause)
    if isDoneCause then
      return onDone(value)
    end
    return onFailure(value)
  end)
end

--- v4's Pull.catchDone: on done, continues with `f(value)`.
local function catchDone(effect, f)
  return core.catchCause(effect, function(cause)
    local isDoneCause, value = filterDone(cause)
    if isDoneCause then
      return f(value)
    end
    return failCause(value)
  end)
end

--- Recovers a recoverable error with `f(err)`, as v4's catchCauseFilter with
--- findRecoverableError. Defects and interrupts pass through (invariant 36).
local function catchRecoverable(effect, f)
  return core.catchCause(effect, function(cause)
    local found, errOrCause = Cause.findRecoverableError(cause)
    if found then
      return f(errOrCause)
    end
    return failCause(errOrCause)
  end)
end

Schedule._filterDone = filterDone

-- The model (§60) -------------------------------------------------------------

--- Whether `value` is a schedule.
---@param value any
---@return boolean
function Schedule.isSchedule(value)
  return getmetatable(value) == ScheduleMT
end

local isSchedule = Schedule.isSchedule

local function checkSchedule(value, name)
  if not isSchedule(value) then
    error("Schedule." .. name .. ": expected a schedule, got " .. type(value), 3)
  end
end

--- A schedule with this `step` effect, which succeeds with a function
--- `step(now, input)`.
---@param step leffect.Effect
---@return leffect.Schedule
function Schedule.fromStep(step)
  return setmetatable({ step = step }, ScheduleMT)
end

local fromStep = Schedule.fromStep

--- v4's metadataFn: a counter of attempts and times, one per run.
local function metadataFn()
  local n = 0
  local previous, start
  return function(now, input)
    if start == nil then
      start = now
    end
    local sincePrevious = previous == nil and 0 or now - previous
    previous = now
    n = n + 1
    return {
      input = input,
      attempt = n,
      start = start,
      now = now,
      elapsed = now - start,
      elapsedSincePrevious = sincePrevious,
    }
  end
end

--- A schedule whose `step` succeeds with a function `f(meta)` of the input
--- metadata. The counter belongs to each run.
---@param step leffect.Effect
---@return leffect.Schedule
function Schedule.fromStepWithMetadata(step)
  return fromStep(map(step, function(f)
    local meta = metadataFn()
    return function(now, input)
      return f(meta(now, input))
    end
  end))
end

local fromStepWithMetadata = Schedule.fromStepWithMetadata

--- The `step` effect. A failure of the effect becomes a step function that
--- fails with that cause, as in v4.
---@param schedule leffect.Schedule
---@return leffect.Effect
function Schedule.toStep(schedule)
  checkSchedule(schedule, "toStep")
  return core.catchCause(schedule.step, function(cause)
    return succeed(function()
      return failCause(cause)
    end)
  end)
end

local toStep = Schedule.toStep

-- The metadata, with this step's output and delay.
local function withOutput(meta, pair)
  meta.output = pair[1]
  meta.duration = pair[2]
  return meta
end

--- An effect that succeeds with `next(input)`. Each call reads the Clock,
--- steps, sleeps for the delay, and succeeds with the full metadata. A done
--- schedule fails with `Cause.Done(output)`.
---@param schedule leffect.Schedule
---@return leffect.Effect
function Schedule.toStepWithMetadata(schedule)
  checkSchedule(schedule, "toStepWithMetadata")
  return Clock.clockWith(function(clock)
    return map(toStep(schedule), function(step)
      local metaFn = metadataFn()
      return function(input)
        return core.suspend(function()
          local now = clock:currentTimeMillisUnsafe()
          return flatMap(step(now, input), function(pair)
            local meta = withOutput(metaFn(now, input), pair)
            return map(Effect.sleep(pair[2]), function()
              return meta
            end)
          end)
        end)
      end
    end)
  end)
end

local toStepWithMetadata = Schedule.toStepWithMetadata

--- The same as `toStepWithMetadata`, succeeding with the output.
---@param schedule leffect.Schedule
---@return leffect.Effect
function Schedule.toStepWithSleep(schedule)
  checkSchedule(schedule, "toStepWithSleep")
  return map(toStepWithMetadata(schedule), function(step)
    return function(input)
      return map(step(input), function(meta)
        return meta.output
      end)
    end
  end)
end

--- The metadata of the step that is running (§60.4). Outside a schedule, the
--- default has `attempt = 0`.
Schedule.CurrentMetadata = Context.Reference("effect/Schedule/CurrentMetadata", {
  defaultValue = function()
    return {
      input = nil,
      output = nil,
      duration = zero,
      attempt = 0,
      start = 0,
      now = 0,
      elapsed = 0,
      elapsedSincePrevious = 0,
    }
  end,
})

local CurrentMetadata = Schedule.CurrentMetadata

-- Combinators (§61.2) ----------------------------------------------------------

--- `f(meta)` becomes the output. `f` returns a value or an effect. On done,
--- `f` also maps the last output, with `duration = zero`.
---@param self leffect.Schedule
---@param f fun(meta: leffect.Schedule.Metadata): any
---@return leffect.Schedule
function Schedule.map(self, f)
  return fromStep(map(toStep(self), function(step)
    local meta = metadataFn()
    return function(now, input)
      return matchPull(
        step(now, input),
        function(pair)
          local delay = pair[2]
          local result = f(withOutput(meta(now, input), pair))
          if not isEffect(result) then
            return succeed({ result, delay })
          end
          return map(result, function(output)
            return { output, delay }
          end)
        end,
        failCause,
        function(output)
          local result = f(withOutput(meta(now, input), { output, zero }))
          if not isEffect(result) then
            return done(result)
          end
          return flatMap(result, done)
        end
      )
    end
  end))
end

--- The input becomes the output, also on done. The delays are `self`'s.
---@param self leffect.Schedule
---@return leffect.Schedule
function Schedule.passthrough(self)
  return fromStep(map(toStep(self), function(step)
    return function(now, input)
      return matchPull(
        step(now, input),
        function(pair)
          return succeed({ input, pair[2] })
        end,
        failCause,
        function()
          return done(input)
        end
      )
    end
  end))
end

--- Keeps each step while `predicate(meta)` is true. It returns a boolean or an
--- effect of one. False ends the schedule, with that step's output.
---@param self leffect.Schedule
---@param predicate fun(meta: leffect.Schedule.Metadata): boolean|leffect.Effect
---@return leffect.Schedule
function Schedule.while_(self, predicate)
  return fromStep(map(toStep(self), function(step)
    local meta = metadataFn()
    return function(now, input)
      return flatMap(step(now, input), function(pair)
        local function decide(check)
          if check then
            return succeed(pair)
          end
          return done(pair[1])
        end
        local result = predicate(withOutput(meta(now, input), pair))
        if isEffect(result) then
          ---@cast result leffect.Effect
          return flatMap(result, decide)
        end
        return decide(result)
      end)
    end
  end))
end

local while_ = Schedule.while_

---@class leffect.Schedule.UpToOptions
---@field times integer? At most this many steps.
---@field duration leffect.Duration.Input? At most this long since the first step.

--- Ends the schedule after `times` steps, or once more than `duration` has
--- passed since the first step.
---@param self leffect.Schedule
---@param options leffect.Schedule.UpToOptions
---@return leffect.Schedule
function Schedule.upTo(self, options)
  local times = options.times
  local duration = options.duration ~= nil and fromInputUnsafe(options.duration) or nil
  return while_(self, function(meta)
    return (times == nil or meta.attempt <= times)
      and (duration == nil or Duration.isLessThanOrEqualTo(millis(meta.elapsed), duration))
  end)
end

--- `f(meta)` returns an effect of a duration input, which replaces the delay.
---@param self leffect.Schedule
---@param f fun(meta: leffect.Schedule.Metadata): leffect.Effect
---@return leffect.Schedule
function Schedule.modifyDelay(self, f)
  return fromStep(map(toStep(self), function(step)
    local meta = metadataFn()
    return function(now, input)
      return flatMap(step(now, input), function(pair)
        return map(f(withOutput(meta(now, input), pair)), function(replacement)
          return { pair[1], fromInputUnsafe(replacement) }
        end)
      end)
    end
  end))
end

local modifyDelay = Schedule.modifyDelay

--- `f(meta)` returns an effect of a duration input, which is added to the
--- delay.
---@param self leffect.Schedule
---@param f fun(meta: leffect.Schedule.Metadata): leffect.Effect
---@return leffect.Schedule
function Schedule.addDelay(self, f)
  return modifyDelay(self, function(meta)
    return map(f(meta), function(d)
      return Duration.sum(fromInputUnsafe(d), meta.duration)
    end)
  end)
end

--- Each delay becomes between 80% and 120% of itself, from the fiber's Random.
---@param self leffect.Schedule
---@return leffect.Schedule
function Schedule.jittered(self)
  return modifyDelay(self, function(meta)
    return map(Random.next, function(r)
      local ms = toMillis(meta.duration)
      return millis(ms * 0.8 * (1 - r) + ms * 1.2 * r)
    end)
  end)
end

--- Runs the effect `f(meta)` at each step that continues, and keeps the step.
---@param self leffect.Schedule
---@param f fun(meta: leffect.Schedule.Metadata): leffect.Effect
---@return leffect.Schedule
function Schedule.tap(self, f)
  return fromStep(map(toStep(self), function(step)
    local meta = metadataFn()
    return function(now, input)
      return flatMap(step(now, input), function(pair)
        return map(f(withOutput(meta(now, input), pair)), function()
          return pair
        end)
      end)
    end
  end))
end

-- Constructors (§61.1) ---------------------------------------------------------

--- Continues forever, with output `attempt - 1` and the delay `d`.
---@param d leffect.Duration.Input
---@return leffect.Schedule
function Schedule.spaced(d)
  local decoded = fromInputUnsafe(d)
  return fromStepWithMetadata(succeed(function(meta)
    return succeed({ meta.attempt - 1, decoded })
  end))
end

--- Continues forever with no delay. Outputs 0, 1, 2, ...
Schedule.forever = Schedule.spaced(zero)

--- Continues for `n` steps with no delay. Outputs 0, 1, 2, ...
---@param n integer
---@return leffect.Schedule
function Schedule.recurs(n)
  return while_(Schedule.forever, function(meta)
    return meta.attempt <= n
  end)
end

--- Continues once, with no delay and the output nil.
Schedule.once = Schedule.map(Schedule.recurs(1), function()
  return nil
end)

--- Delays `base * factor ^ (attempt - 1)`, and outputs the delay. `factor`
--- defaults to 2.
---@param base leffect.Duration.Input
---@param factor number?
---@return leffect.Schedule
function Schedule.exponential(base, factor)
  factor = factor or 2
  local baseMillis = toMillis(base)
  return fromStepWithMetadata(succeed(function(meta)
    local d = millis(baseMillis * factor ^ (meta.attempt - 1))
    return succeed({ d, d })
  end))
end

--- Delays `one`, `one`, `2 * one`, `3 * one`, `5 * one`, ..., and outputs the
--- delay.
---@param one leffect.Duration.Input
---@return leffect.Schedule
function Schedule.fibonacci(one)
  local oneMillis = toMillis(one)
  return fromStep(core.sync(function()
    local a, b = 0, oneMillis
    local nextStep = core.sync(function()
      local d = millis(b)
      a, b = b, a + b
      return { d, d }
    end)
    return function()
      return nextStep
    end
  end))
end

--- Runs on a grid of `d` from the first step. A run that falls behind runs
--- again at once. Outputs `attempt - 1`.
---@param d leffect.Duration.Input
---@return leffect.Schedule
function Schedule.fixed(d)
  local window = toMillis(d)
  return fromStepWithMetadata(core.sync(function()
    local start, lastRun = 0, 0
    return function(meta)
      return core.sync(function()
        if window == 0 then
          return { meta.attempt - 1, zero }
        end
        local now = meta.now
        if meta.attempt == 1 then
          start = now
          lastRun = now + window
          return { 0, millis(window) }
        end
        local runningBehind = now > lastRun + window
        -- fmod, as JavaScript's %, takes the sign of the dividend.
        local boundary = window - fmod(now - start, window)
        local delay
        if runningBehind then
          delay = 0
        elseif Duration.isZero(millis(boundary)) then
          delay = window
        else
          delay = boundary
        end
        lastRun = runningBehind and now or now + delay
        return { meta.attempt - 1, millis(delay) }
      end)
    end
  end))
end

--- Delays until the end of the current window of `d`, counted from the first
--- step. Outputs `attempt - 1`.
---@param d leffect.Duration.Input
---@return leffect.Schedule
function Schedule.windowed(d)
  local window = toMillis(d)
  return fromStepWithMetadata(succeed(function(meta)
    return core.sync(function()
      if window == 0 then
        return { meta.attempt - 1, zero }
      end
      local delay = millis(window - fmod(meta.elapsed, window))
      return { meta.attempt - 1, Duration.isZero(delay) and millis(window) or delay }
    end)
  end))
end

--- Continues once, after `d`, with the output `d`. Ends with `zero`.
---@param d leffect.Duration.Input
---@return leffect.Schedule
function Schedule.duration(d)
  local decoded = fromInputUnsafe(d)
  return fromStepWithMetadata(succeed(function(meta)
    if meta.attempt == 1 then
      return succeed({ decoded, decoded })
    end
    return done(zero)
  end))
end

--- Continues with no delay until more than `d` has passed since the first
--- step. Outputs the time since the first step, as a Duration.
---@param d leffect.Duration.Input
---@return leffect.Schedule
function Schedule.during(d)
  local durationMillis = toMillis(d)
  return fromStepWithMetadata(succeed(function(meta)
    local elapsed = millis(meta.elapsed)
    if meta.elapsed > durationMillis then
      return done(elapsed)
    end
    return succeed({ elapsed, zero })
  end))
end

--- Continues forever with no delay, and outputs its input.
Schedule.identity = fromStep(succeed(function(_, input)
  return succeed({ input, zero })
end))

-- Combining schedules, below the cut line (§61.3) --------------------------------

--- Runs `self` until it is done, then `other`, at the same step. Outputs
--- come from whichever side ran.
---@param self leffect.Schedule
---@param other leffect.Schedule
---@return leffect.Schedule
function Schedule.concat(self, other)
  checkSchedule(self, "concat")
  checkSchedule(other, "concat")
  return fromStep(core.sync(function()
    local side = 0
    local current
    local function recur(now, input)
      if current then
        return current(now, input)
      end
      return flatMap(toStep(side == 0 and self or other), function(step)
        side = side + 1
        if side == 1 then
          current = function(now2, input2)
            return catchDone(step(now2, input2), function()
              current = nil
              return recur(now2, input2)
            end)
          end
        else
          current = step
        end
        return current(now, input)
      end)
    end
    return recur
  end))
end

--- `concat`, with each output of `self` as `Result.fail(out)` and each of
--- `other` as `Result.succeed(out)` (specifications/69-runtime-options.md
--- §70.2).
---@param self leffect.Schedule
---@param other leffect.Schedule
---@return leffect.Schedule
function Schedule.concatResult(self, other)
  checkSchedule(self, "concatResult")
  checkSchedule(other, "concatResult")
  return Schedule.concat(
    Schedule.map(self, function(meta)
      return Result.fail(meta.output)
    end),
    Schedule.map(other, function(meta)
      return Result.succeed(meta.output)
    end)
  )
end

local function combine(schedules, name, pick)
  if type(schedules) ~= "table" or schedules[1] == nil then
    error("Schedule." .. name .. ": expected a non-empty list of schedules", 3)
  end
  local n = #schedules
  local stepEffects = {}
  for i = 1, n do
    checkSchedule(schedules[i], name)
    stepEffects[i] = toStep(schedules[i])
  end
  return fromStep(map(Effect.all(stepEffects), function(steps)
    return function(now, input)
      return flatMap(
        Effect.forEach(steps, function(step)
          return matchPull(
            step(now, input),
            function(pair)
              return succeed(pair[2])
            end,
            failCause,
            function()
              return succeed(false)
            end
          )
        end),
        function(delays)
          local d = pick(delays, n)
          if not d then
            return done(zero)
          end
          return succeed({ d, d })
        end
      )
    end
  end))
end

--- Steps every schedule. Ends when any ends. Otherwise the delay is the
--- largest, and the output is that delay.
---@param schedules leffect.Schedule[]
---@return leffect.Schedule
function Schedule.max(schedules)
  return combine(schedules, "max", function(delays, n)
    local m = delays[1]
    for i = 2, n do
      m = delays[i] and m and Duration.max(m, delays[i])
      if not m then
        break
      end
    end
    return m
  end)
end

--- Steps every schedule. Ends when all end. Otherwise the delay is the
--- smallest of those that continue, and the output is that delay.
---@param schedules leffect.Schedule[]
---@return leffect.Schedule
function Schedule.min(schedules)
  return combine(schedules, "min", function(delays, n)
    local m = false
    for i = 1, n do
      local d = delays[i]
      if d then
        m = m and Duration.min(m, d) or d
      end
    end
    return m
  end)
end

-- Repeating and retrying (§62) ---------------------------------------------------

local passthroughForever = Schedule.passthrough(Schedule.forever)

--- v4's buildFromOptions (§62.6).
local function buildFromOptions(options)
  local schedule = options.schedule and Schedule.passthrough(options.schedule) or passthroughForever
  local whileFn, untilFn, times = options.while_, options.until_, options.times
  if whileFn then
    schedule = while_(schedule, function(meta)
      return whileFn(meta.input)
    end)
  end
  if untilFn then
    schedule = while_(schedule, function(meta)
      local applied = untilFn(meta.input)
      if isEffect(applied) then
        return map(applied, function(b)
          return not b
        end)
      end
      return not applied
    end)
  end
  if times ~= nil then
    schedule = while_(schedule, function(meta)
      return meta.attempt <= times
    end)
  end
  return schedule
end

local function toSchedule(scheduleOrOptions, name)
  if isSchedule(scheduleOrOptions) then
    return scheduleOrOptions
  elseif type(scheduleOrOptions) == "table" and getmetatable(scheduleOrOptions) == nil then
    return buildFromOptions(scheduleOrOptions)
  end
  error(
    "Effect."
      .. name
      .. ": expected a schedule or an options table, got "
      .. type(scheduleOrOptions),
    4
  )
end

local function provideMeta(self, meta)
  return Effect.provideService(self, CurrentMetadata, meta)
end

--- Effect.repeatOrElse (§62.3).
function Schedule._repeatOrElse(self, schedule, orElse)
  checkSchedule(schedule, "repeatOrElse")
  return flatMap(toStepWithMetadata(schedule), function(step)
    local meta = CurrentMetadata.defaultValue()
    local loop
    local function onSuccess(next)
      meta = next
      return flatMap(provideMeta(self, meta), loop)
    end
    loop = function(input)
      return matchPull(step(input), onSuccess, failCause, succeed)
    end
    return catchRecoverable(flatMap(provideMeta(self, meta), loop), function(err)
      if meta.attempt ~= 0 then
        return orElse(err, Option.some(meta))
      end
      return orElse(err, Option.none())
    end)
  end)
end

--- Effect.repeat_ (§62.3).
function Schedule._repeat(self, scheduleOrOptions)
  return Schedule._repeatOrElse(self, toSchedule(scheduleOrOptions, "repeat_"), function(err)
    return Effect.fail(err)
  end)
end

--- Effect.retryOrElse (§62.4).
function Schedule._retryOrElse(self, policy, orElse)
  checkSchedule(policy, "retryOrElse")
  return flatMap(toStepWithMetadata(policy), function(step)
    local meta = CurrentMetadata.defaultValue()
    local lastError
    local loop
    loop = catchRecoverable(
      core.suspend(function()
        return provideMeta(self, meta)
      end),
      function(err)
        lastError = err
        return flatMap(step(err), function(next)
          meta = next
          return loop
        end)
      end
    )
    return catchDone(loop, function(output)
      return orElse(lastError, output)
    end)
  end)
end

local function failWith(err)
  return Effect.fail(err)
end

--- Effect.retry (§62.4).
function Schedule._retry(self, scheduleOrOptions)
  return Schedule._retryOrElse(self, toSchedule(scheduleOrOptions, "retry"), failWith)
end

--- Effect.scheduleFrom (§62.5).
function Schedule._scheduleFrom(self, initial, schedule)
  checkSchedule(schedule, "scheduleFrom")
  return flatMap(toStepWithMetadata(schedule), function(step)
    local loop
    local function onSuccess(meta)
      return flatMap(provideMeta(self, meta), loop)
    end
    loop = function(input)
      return matchPull(step(input), onSuccess, failCause, succeed)
    end
    return loop(initial)
  end)
end

-- Methods (§60.6) ------------------------------------------------------------------

ScheduleMT.__index = {
  addDelay = Schedule.addDelay,
  concat = Schedule.concat,
  concatResult = Schedule.concatResult,
  jittered = Schedule.jittered,
  map = Schedule.map,
  modifyDelay = Schedule.modifyDelay,
  passthrough = Schedule.passthrough,
  tap = Schedule.tap,
  upTo = Schedule.upTo,
  while_ = Schedule.while_,
}

return Schedule
