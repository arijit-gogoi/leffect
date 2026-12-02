--- Internal: channels, the machinery under Stream and Sink
--- (specifications/99-stream.md §99.5, 4.1.5's `Channel` module).
---
--- A channel is a table with one function, `transform(upstream, scope)`. It
--- gets the pull of its input and the scope of the run, and returns an effect
--- that succeeds with the pull of its output. A stream's channel ignores its
--- input: a runner passes `Cause.done()` as the upstream. Channel isn't
--- public in M12 (decision 160), so its functions aren't a stable API.

local Cause = require("leffect.cause")
local Context = require("leffect.context")
local Effect = require("leffect.effect")
local EffectExtra = require("leffect.effectextra")
local Fiber = require("leffect.fiber")
local Latch = require("leffect.latch")
local Option = require("leffect.option")
local Pull = require("leffect.pull")
local Queue = require("leffect.queue")
local Scope = require("leffect.scope")
local Semaphore = require("leffect.semaphore")
local Waitlist = require("leffect.waitlist")
local core = require("leffect.core")

local getmetatable, setmetatable, type = getmetatable, setmetatable, type
local floor = math.floor

local exitSucceed, exitFailCause, exitVoid = core.exitSucceed, core.exitFailCause, core.exitVoid
local flatMap, map, suspend = core.flatMap, core.map, core.suspend
local filterDoneLeftover = Pull.filterDoneLeftover
local doneExitFromCause = Pull._doneExitFromCause
local succeedFailCause = EffectExtra.succeedFailCause
local onError = EffectExtra.onError

local Channel = {}

--- v4's `Channel.DefaultChunkSize` (Channel.ts 473).
Channel.DefaultChunkSize = 4096

--- v4's `Count.normalize`: a number above 0 rounds down; anything else, NaN
--- included, is 0.
---@param n any
---@return number
function Channel.normalize(n)
  if type(n) ~= "number" or n ~= n or n <= 0 then
    return 0
  end
  return floor(n)
end

--- v4's `Count.normalizeNonEmpty`: `normalize`, but at least 1.
---@param n any
---@return number
function Channel.normalizeNonEmpty(n)
  local count = Channel.normalize(n)
  if count < 1 then
    return 1
  end
  return count
end

--- Recovers from a Done with `f(leftover)`, without `Pull.catchDone`'s
--- checks.
---@param effect leffect.Effect
---@param f fun(leftover: any): leffect.Effect
---@return leffect.Effect
local function catchDone(effect, f)
  return core.catchCause(effect, function(cause)
    local leftover = filterDoneLeftover(cause)
    if leftover._tag == "Success" then
      return f(leftover.success)
    end
    return exitFailCause(leftover.failure)
  end)
end

Channel.catchDone = catchDone

-- The model -------------------------------------------------------------------

local ChannelMT = { __name = "leffect.Channel" }

---@class leffect.Channel
---@field transform fun(upstream: leffect.Effect, scope: leffect.Scope): leffect.Effect

---@param value any
---@return boolean
function Channel.isChannel(value)
  return getmetatable(value) == ChannelMT
end

--- A channel whose build can't fail (Channel.ts 294): if `f`'s effect fails,
--- or `f` raises, the build succeeds with a pull that fails with that cause.
--- So a channel fails at its first pull, not when it is built.
---@param f fun(upstream: leffect.Effect, scope: leffect.Scope): leffect.Effect
---@return leffect.Channel
function Channel.fromTransform(f)
  return setmetatable({
    transform = function(upstream, scope)
      return core.catchCause(
        suspend(function()
          return f(upstream, scope)
        end),
        succeedFailCause
      )
    end,
  }, ChannelMT)
end

local fromTransform = Channel.fromTransform

--- The channel's `transform`.
---@param channel leffect.Channel
---@return fun(upstream: leffect.Effect, scope: leffect.Scope): leffect.Effect
function Channel.toTransform(channel)
  return channel.transform
end

--- Builds the channel's pull, then a new pull from it with `f(pull, scope)`
--- (Channel.ts 339).
---@param channel leffect.Channel
---@param f fun(pull: leffect.Effect, scope: leffect.Scope): leffect.Effect
---@return leffect.Channel
function Channel.transformPull(channel, f)
  return fromTransform(function(upstream, scope)
    return flatMap(channel.transform(upstream, scope), function(pull)
      return f(pull, scope)
    end)
  end)
end

--- A channel whose pull `effect` builds, ignoring the upstream (Channel.ts
--- 392).
---@param effect leffect.Effect
---@return leffect.Channel
function Channel.fromPull(effect)
  return fromTransform(function()
    return effect
  end)
end

local fromPull = Channel.fromPull

--- Forks a child scope of the run's scope and passes it to `f` (Channel.ts
--- 413). When the build fails, or a pull fails, Done included, it closes the
--- child scope with `Pull.doneExitFromCause(cause)`.
---@param f fun(upstream: leffect.Effect, scope: leffect.Scope, forkedScope: leffect.Scope): leffect.Effect
---@return leffect.Channel
function Channel.fromTransformBracket(f)
  return fromTransform(function(upstream, scope)
    local forked = Scope.forkUnsafe(scope)
    local function onCause(cause)
      return Scope.close(forked, doneExitFromCause(cause))
    end
    return map(onError(f(upstream, scope, forked), onCause), function(pull)
      return onError(pull, onCause)
    end)
  end)
end

--- Builds `f()`'s channel each time this one is built (Channel.ts 573).
---@param f fun(): leffect.Channel
---@return leffect.Channel
function Channel.suspend(f)
  return fromTransform(function(upstream, scope)
    return f().transform(upstream, scope)
  end)
end

--- A channel built by the effect at its first pull, with the run's scope as
--- `Scope` (Channel.ts 9550). Until a build succeeds, each pull runs the
--- effect again.
---@param effect leffect.Effect An effect of a channel.
---@return leffect.Channel
function Channel.unwrap(effect)
  return fromTransform(function(upstream, scope)
    local pull
    return exitSucceed(suspend(function()
      if pull then
        return pull
      end
      return flatMap(Scope.provide(effect, scope), function(channel)
        return flatMap(channel.transform(upstream, scope), function(built)
          pull = built
          return built
        end)
      end)
    end))
  end)
end

--- The channel with a scope of its own, closed as soon as it ends or fails
--- (Channel.ts 9573).
---@param channel leffect.Channel
---@return leffect.Channel
function Channel.scoped(channel)
  return Channel.fromTransformBracket(function(upstream, scope, forked)
    return map(Scope.provide(channel.transform(upstream, scope), forked), function(pull)
      return Scope.provide(pull, forked)
    end)
  end)
end

-- Constructors ----------------------------------------------------------------

--- Emits nothing and ends.
Channel.empty = fromPull(exitSucceed(Cause.done()))

--- Never emits and never ends.
Channel.never = fromPull(exitSucceed(Effect.never))

--- Runs `effect` at the first pull, emits its value, then ends (Channel.ts
--- 1186).
---@param effect leffect.Effect
---@return leffect.Channel
function Channel.fromEffect(effect)
  return fromPull(core.sync(function()
    local done = false
    return suspend(function()
      if done then
        return Cause.done()
      end
      done = true
      return effect
    end)
  end))
end

--- Emits `value` once, then ends.
---@param value any
---@return leffect.Channel
function Channel.succeed(value)
  return Channel.fromEffect(exitSucceed(value))
end

--- Emits each element of `list[1..n]`, then ends (Channel.ts 766).
---@param list table
---@param n integer
---@return leffect.Channel
function Channel.fromArray(list, n)
  return fromPull(core.sync(function()
    local index = 0
    return suspend(function()
      if index >= n then
        return Cause.done()
      end
      index = index + 1
      return exitSucceed(list[index])
    end)
  end))
end

--- A pull of each failure: fails with `cause` at every pull.
---@param cause leffect.Cause
---@return leffect.Channel
function Channel.failCause(cause)
  return fromPull(exitSucceed(exitFailCause(cause)))
end

-- Operators -------------------------------------------------------------------

--- Runs `pull`: a success goes to `onSuccess`, a Done to `onDone` with its
--- value, and any other cause to `onFailure` (v4's `Pull.matchEffect`).
---@param pull leffect.Effect
---@param onSuccess fun(value: any): leffect.Effect
---@param onFailure fun(cause: leffect.Cause): leffect.Effect
---@param onDone fun(leftover: any): leffect.Effect
---@return leffect.Effect
function Channel.matchPull(pull, onSuccess, onFailure, onDone)
  return flatMap(core.exit(pull), function(exit)
    if exit._op == core.OP_SUCCESS then
      return onSuccess(exit.value)
    end
    local halt = Pull.filterDone(exit.cause)
    if halt._tag == "Success" then
      return onDone(halt.success.value)
    end
    return onFailure(halt.failure)
  end)
end

--- Emits `f(element, i)` for each element, `i` from 1 on each run
--- (Channel.ts 2112).
---@param channel leffect.Channel
---@param f fun(element: any, i: integer): any
---@return leffect.Channel
function Channel.map(channel, f)
  return Channel.transformPull(channel, function(pull)
    return core.sync(function()
      local i = 0
      return map(pull, function(element)
        i = i + 1
        return f(element, i)
      end)
    end)
  end)
end

--- Emits the value of `f(element, i)`, an effect, for each element, one at a
--- time; `i` counts from 1 on each run (Channel.ts 2445).
---@param channel leffect.Channel
---@param f fun(element: any, i: integer): leffect.Effect
---@return leffect.Channel
function Channel.mapEffectSequential(channel, f)
  return fromTransform(function(upstream, scope)
    local i = 0
    return map(channel.transform(upstream, scope), function(pull)
      return flatMap(pull, function(element)
        i = i + 1
        return f(element, i)
      end)
    end)
  end)
end

--- A channel of chunks as a channel of their elements (Channel.ts 3770).
---@param channel leffect.Channel
---@return leffect.Channel
function Channel.flattenArray(channel)
  return Channel.transformPull(channel, function(pull)
    local array, index, count = nil, 0, 0
    local loop
    loop = suspend(function()
      if array == nil then
        return flatMap(pull, function(chunk)
          local n = chunk.n
          if n == 0 then
            return loop
          elseif n > 1 then
            array, index, count = chunk, 1, n
          end
          return exitSucceed(chunk[1])
        end)
      end
      index = index + 1
      local value = array[index]
      if index >= count then
        array, index = nil, 0
      end
      return exitSucceed(value)
    end)
    return exitSucceed(loop)
  end)
end

--- Pulls to the end and emits nothing (Channel.ts 3859).
---@param channel leffect.Channel
---@return leffect.Channel
function Channel.drain(channel)
  return Channel.transformPull(channel, function(pull)
    return exitSucceed(EffectExtra.forever(pull, true))
  end)
end

--- Threads a state through the elements (Channel.ts 4991). `f(state,
--- element)` returns a pair `{ state2, values }`, or an effect of one;
--- `values` is a list, with `n`, of elements to emit. When the upstream fails
--- or ends, `onHalt(state)` may give a last list, emitted before the cause.
---@param channel leffect.Channel
---@param initial fun(): any
---@param f fun(state: any, element: any): table|leffect.Effect
---@param onHalt (fun(state: any): table?)?
---@return leffect.Channel
function Channel.mapAccum(channel, initial, f, onHalt)
  return fromTransform(function(upstream, scope)
    return map(channel.transform(upstream, scope), function(pull)
      local state = initial()
      local current, index, count = nil, 0, 0
      local halted
      local pullNext = EffectExtra.matchCauseEffect(pull, function(element)
        local pair = f(state, element)
        if core.isEffect(pair) then
          return pair
        end
        return exitSucceed(pair)
      end, function(cause)
        halted = cause
        if onHalt then
          local values = onHalt(state)
          if values and values.n > 0 then
            return exitSucceed({ state, values })
          end
        end
        return exitFailCause(cause)
      end)
      local loop
      loop = suspend(function()
        if current == nil then
          if halted then
            return exitFailCause(halted)
          end
          return flatMap(pullNext, function(pair)
            state = pair[1]
            local values = pair[2]
            local n = values.n
            if n == 0 then
              return loop
            elseif n == 1 then
              return exitSucceed(values[1])
            end
            current, count = values, n
            return loop
          end)
        end
        index = index + 1
        local value = current[index]
        if index >= count then
          current, index = nil, 0
        end
        return exitSucceed(value)
      end)
      return loop
    end)
  end)
end

--- Emits `initial`, then the state after each element, `f(state, element)`,
--- an effect (Channel.ts 5344).
---@param channel leffect.Channel
---@param initial any
---@param f fun(state: any, element: any): leffect.Effect
---@return leffect.Channel
function Channel.scanEffect(channel, initial, f)
  return fromTransform(function(upstream, scope)
    return map(channel.transform(upstream, scope), function(pull)
      local state, isFirst = initial, true
      local step = map(
        flatMap(pull, function(element)
          return f(state, element)
        end),
        function(s)
          state = s
          return s
        end
      )
      return suspend(function()
        if isFirst then
          isFirst = false
          return exitSucceed(state)
        end
        return step
      end)
    end)
  end)
end

--- Runs `f(value)`'s channel for each value, one after the other, each in a
--- child scope that closes when it ends (Channel.ts 2989). A child scope
--- without finalizers is kept for the next one.
---@param channel leffect.Channel
---@param f fun(value: any): leffect.Channel
---@return leffect.Channel
function Channel.flatMapSequential(channel, f)
  return fromTransform(function(upstream, scope)
    return map(channel.transform(upstream, scope), function(pull)
      local childPull, childScope
      local makePull
      local function onDone()
        childPull = nil
        if childScope.state == "open" and childScope.live == 0 then
          return makePull
        end
        local closing = childScope
        childScope = nil
        return flatMap(Scope.close(closing, exitVoid), function()
          return makePull
        end)
      end
      makePull = flatMap(pull, function(value)
        if childScope == nil then
          childScope = Scope.forkUnsafe(scope)
        end
        return flatMap(f(value).transform(upstream, childScope), function(built)
          childPull = catchDone(built, onDone)
          return childPull
        end)
      end)
      return suspend(function()
        return childPull or makePull
      end)
    end)
  end)
end

--- On a failure that isn't a Done, calls `f(cause)`, closes the channel's
--- scope with the failure, and goes on with `f(cause)`'s channel, built in a
--- new scope (Channel.ts 5528).
---@param channel leffect.Channel
---@param f fun(cause: leffect.Cause): leffect.Channel
---@return leffect.Channel
function Channel.catchCause(channel, f)
  return fromTransform(function(upstream, scope)
    local forked = Scope.forkUnsafe(scope)
    return map(channel.transform(upstream, forked), function(pull)
      local currentPull
      currentPull = core.catchCause(pull, function(cause)
        if Pull.isDoneCause(cause) then
          return exitFailCause(cause)
        end
        local closing = forked
        forked = Scope.forkUnsafe(scope)
        local build = f(cause).transform(upstream, forked)
        return flatMap(Scope.close(closing, exitFailCause(cause)), function()
          return flatMap(build, function(childPull)
            currentPull = childPull
            return childPull
          end)
        end)
      end)
      return suspend(function()
        return currentPull
      end)
    end)
  end)
end

--- Runs `effect` at the first pull, before the channel is built (Channel.ts
--- 10263).
---@param channel leffect.Channel
---@param effect leffect.Effect
---@return leffect.Channel
function Channel.onStart(channel, effect)
  return Channel.unwrap(map(effect, function()
    return channel
  end))
end

--- Runs `f(element)`, an effect, on the first element, before it is emitted
--- (Channel.ts 10318).
---@param channel leffect.Channel
---@param f fun(element: any): leffect.Effect
---@return leffect.Channel
function Channel.onFirst(channel, f)
  return Channel.transformPull(channel, function(pull)
    return core.sync(function()
      local isFirst = true
      local pullFirst = EffectExtra.tap(pull, function(element)
        isFirst = false
        return f(element)
      end)
      return suspend(function()
        if isFirst then
          return pullFirst
        end
        return pull
      end)
    end)
  end)
end

--- Runs `effect` when the channel ends, before downstream sees the end
--- (Channel.ts 10389).
---@param channel leffect.Channel
---@param effect leffect.Effect
---@return leffect.Channel
function Channel.onEnd(channel, effect)
  return Channel.transformPull(channel, function(pull)
    return exitSucceed(catchDone(pull, function(leftover)
      return flatMap(effect, function()
        return Cause.done(leftover)
      end)
    end))
  end)
end

--- When the channel ends without emitting, closes its scope with the end
--- and goes on with `f(leftover)`'s channel (Channel.ts 3562). `f` is called
--- before the scope closes.
---@param channel leffect.Channel
---@param f fun(leftover: any): leffect.Channel
---@return leffect.Channel
function Channel.orElseIfEmpty(channel, f)
  return fromTransform(function(upstream, scope)
    return core.sync(function()
      local currentPull
      local forked = Scope.forkUnsafe(scope)
      local makePull = flatMap(channel.transform(upstream, forked), function(pull)
        local first = catchDone(
          EffectExtra.tap(pull, function()
            currentPull = pull
            return exitVoid
          end),
          function(leftover)
            local build = f(leftover).transform(upstream, scope)
            return flatMap(Scope.close(forked, exitSucceed(leftover)), function()
              return flatMap(build, function(built)
                currentPull = built
                return built
              end)
            end)
          end
        )
        currentPull = first
        return first
      end)
      return suspend(function()
        return currentPull or makePull
      end)
    end)
  end)
end

--- Runs the channel in a child scope; when it ends or fails, closes that
--- scope with the exit, runs `onExit(exit, scope)`, and runs the channel
--- again (Channel.ts 3944).
---@param channel leffect.Channel
---@param onExit fun(exit: leffect.Exit, scope: leffect.Scope): leffect.Effect
---@return leffect.Channel
function Channel.repeatLoop(channel, onExit)
  return fromTransform(function(upstream, scope)
    return core.sync(function()
      local currentPull
      local makePull
      makePull = function()
        local runScope = Scope.forkUnsafe(scope)
        return flatMap(channel.transform(upstream, runScope), function(pull)
          currentPull = core.catchCause(pull, function(cause)
            local exit = doneExitFromCause(cause)
            return flatMap(Scope.close(runScope, exit), function()
              return flatMap(onExit(exit, scope), makePull)
            end)
          end)
          return currentPull
        end)
      end
      return suspend(function()
        return currentPull or makePull()
      end)
    end)
  end)
end

--- Provides `service` under `key` to the build and to every pull (Channel.ts
--- 10621).
---@param channel leffect.Channel
---@param key leffect.Context.Key
---@param service any
---@return leffect.Channel
function Channel.provideService(channel, key, service)
  return fromTransform(function(upstream, scope)
    return map(
      Effect.provideService(channel.transform(upstream, scope), key, service),
      function(pull)
        return Effect.provideService(pull, key, service)
      end
    )
  end)
end

--- Runs `effect` when the channel is built and provides its value under
--- `key` (Channel.ts 10675).
---@param channel leffect.Channel
---@param key leffect.Context.Key
---@param effect leffect.Effect
---@return leffect.Channel
function Channel.provideServiceEffect(channel, key, effect)
  return fromTransform(function(upstream, scope)
    return flatMap(effect, function(service)
      return Channel.provideService(channel, key, service).transform(upstream, scope)
    end)
  end)
end

--- Merges `context` over the current one, for the build and every pull
--- (Channel.ts 10578).
---@param channel leffect.Channel
---@param context leffect.Context
---@return leffect.Channel
function Channel.provideContext(channel, context)
  return fromTransform(function(upstream, scope)
    return map(Effect.provideContext(channel.transform(upstream, scope), context), function(pull)
      return Effect.provideContext(pull, context)
    end)
  end)
end

--- Provides `f(context)`, computed when the channel is built (Channel.ts
--- 10821).
---@param channel leffect.Channel
---@param f fun(context: leffect.Context): leffect.Context
---@return leffect.Channel
function Channel.updateContext(channel, f)
  return fromTransform(function(upstream, scope)
    return Effect.contextWith(function(context)
      return Channel.provideContext(channel, f(context)).transform(upstream, scope)
    end)
  end)
end

local Layer

--- Builds the layer in the run's scope when the channel is built, and
--- provides its services (Channel.ts 10744). With `options.local`, the build
--- doesn't share the current MemoMap.
---@param channel leffect.Channel
---@param layer leffect.Layer
---@param options { local: boolean? }?
---@return leffect.Channel
function Channel.provideLayer(channel, layer, options)
  Layer = Layer or require("leffect.layer")
  return fromTransform(function(upstream, scope)
    local build
    if options and options["local"] then
      build = Layer.buildWithMemoMap(layer, Layer.makeMemoMapUnsafe(), scope)
    else
      build = Layer.buildWithScope(layer, scope)
    end
    return flatMap(build, function(context)
      return map(Effect.provideContext(channel.transform(upstream, scope), context), function(pull)
        return Effect.provideContext(pull, context)
      end)
    end)
  end)
end

local Schedule

local function identity(value)
  return value
end

--- Runs the channel again after an error, following `schedule`, whose input
--- is the error (Channel.ts 8221). The schedule starts again whenever an
--- attempt emits its first element. Defects and interrupts are never
--- retried. `Schedule.CurrentMetadata` holds the step's metadata.
---@param channel leffect.Channel
---@param schedule leffect.Schedule|fun(identity: function): leffect.Schedule
---@return leffect.Channel
function Channel.retry(channel, schedule)
  Schedule = Schedule or require("leffect.schedule")
  local CurrentMetadata = Schedule.CurrentMetadata
  return Channel.suspend(function()
    local step
    local meta = CurrentMetadata.defaultValue()
    local withMeta = Channel.provideServiceEffect(
      channel,
      CurrentMetadata,
      core.sync(function()
        return meta
      end)
    )
    local withReset = Channel.onFirst(withMeta, function()
      step = nil
      return exitVoid
    end)
    local resolved = schedule
    if type(schedule) == "function" then
      resolved = schedule(identity)
    end
    ---@cast resolved leffect.Schedule
    return Channel.repeatLoop(withReset, function(exit, scope)
      if exit._op == core.OP_SUCCESS then
        return Cause.done(exit.value)
      end
      local found, err = Cause.findRecoverableError(exit.cause)
      if not found then
        return exitFailCause(err)
      end
      local stepping = suspend(function()
        local function run(stepFn)
          return map(stepFn(err), function(m)
            meta = m
          end)
        end
        if step then
          return run(step)
        end
        return flatMap(Schedule.toStepWithMetadata(resolved), function(stepFn)
          step = stepFn
          return run(stepFn)
        end)
      end)
      return Scope.provide(
        catchDone(stepping, function()
          return exitFailCause(Cause.fail(err))
        end),
        scope
      )
    end)
  end)
end

-- Concurrency (specifications/103-combining.md §104) -------------------------

-- The most permits v4 uses for "unbounded": Number.MAX_SAFE_INTEGER.
local MAX_SAFE = 2 ^ 53 - 1

--- Whether `concurrency` means one at a time (Channel.ts 2309).
---@param concurrency any
---@return boolean
function Channel.isSequential(concurrency)
  return concurrency == nil or (concurrency ~= "unbounded" and concurrency <= 1)
end

---@param concurrency number|"unbounded"
---@return number
local function concurrencyN(concurrency)
  if concurrency == "unbounded" then
    return MAX_SAFE
  end
  ---@cast concurrency number
  return concurrency
end

--- The failures of `a` and `b`, combined, or nil (v4's `Exit.asVoidAll`).
---@param a leffect.Exit
---@param b leffect.Exit
---@return leffect.Cause?
local function failures(a, b)
  local cause
  if a._op == core.OP_FAILURE then
    cause = a.cause
  end
  if b._op == core.OP_FAILURE then
    if cause then
      local reasons = {}
      local out = cause.reasons
      for i = 1, #out do
        reasons[#reasons + 1] = out[i]
      end
      out = b.cause.reasons
      for i = 1, #out do
        reasons[#reasons + 1] = out[i]
      end
      cause = Cause.fromReasons(reasons)
    else
      cause = b.cause
    end
  end
  return cause
end

--- Runs `f(element, i)` for each element on fibers of their own, at most
--- `concurrency` at once, and emits the values (Channel.ts 2465). Ordered by
--- default; with `unordered`, as they finish.
---@param channel leffect.Channel
---@param f fun(element: any, i: integer): leffect.Effect
---@param concurrency number|"unbounded"
---@param unordered boolean?
---@return leffect.Channel
function Channel.mapEffectConcurrent(channel, f, concurrency, unordered)
  local n = concurrencyN(concurrency)
  return Channel.fromTransformBracket(function(upstream, scope, forked)
    return flatMap(channel.transform(upstream, scope), function(pull)
      local i = 0
      return flatMap(Queue.bounded(0), function(queue)
        return flatMap(Scope.addFinalizer(forked, Queue.shutdown(queue)), function()
          local function run(effect)
            return Effect.forkIn(effect, forked)
          end
          local producer
          if unordered then
            local semaphore = Semaphore.makeUnsafe(n)
            local release = Semaphore.release(semaphore, 1)
            local function handle(effect)
              return EffectExtra.matchCauseEffect(effect, function(value)
                return flatMap(Queue.offer(queue, value), function()
                  return release
                end)
              end, function(cause)
                return flatMap(Queue.failCause(queue, cause), function()
                  return release
                end)
              end)
            end
            local step = flatMap(Semaphore.take(semaphore, 1), function()
              return flatMap(pull, function(value)
                i = i + 1
                local index = i
                return core.asVoid(run(handle(suspend(function()
                  return f(value, index)
                end))))
              end)
            end)
            producer = core.catchCause(EffectExtra.forever(step, true), function(cause)
              return Semaphore.withPermits(semaphore, n - 1, Queue.failCause(queue, cause))
            end)
          else
            local effects
            local errorCause
            local function onExit(exit)
              if exit._op == core.OP_FAILURE then
                errorCause = exit.cause
                Queue.failCauseUnsafe(queue, exit.cause)
              end
            end
            local function consumer()
              return core.catchCause(
                EffectExtra.forever(
                  flatMap(EffectExtra.flatten(Queue.take(effects)), function(value)
                    return Queue.offer(queue, value)
                  end),
                  true
                ),
                function(cause)
                  return Queue.failCause(queue, cause)
                end
              )
            end
            local step = flatMap(pull, function(value)
              if errorCause then
                return exitFailCause(errorCause)
              end
              i = i + 1
              local index = i
              return flatMap(
                run(suspend(function()
                  return f(value, index)
                end)),
                function(fiber)
                  fiber:addObserver(onExit)
                  return Queue.offer(effects, fiber:join())
                end
              )
            end)
            local loop = core.catchCause(EffectExtra.forever(step, true), function(cause)
              return flatMap(Queue.offer(effects, exitFailCause(cause)), function()
                return Queue.failCause(effects, cause)
              end)
            end)
            producer = flatMap(Queue.bounded(n - 2), function(made)
              effects = made
              return flatMap(Scope.addFinalizer(forked, Queue.shutdown(effects)), function()
                return flatMap(Effect.forkIn(consumer(), forked), function()
                  return loop
                end)
              end)
            end)
          end
          return map(Effect.forkIn(producer, forked), function()
            return Queue.take(queue)
          end)
        end)
      end)
    end)
  end)
end

--- Waits for a permit of `semaphore`, or for `pullFiber` to fail, whichever
--- comes first (v4's `raceFirst` in mergeAll's slot wait). The permit is
--- taken on a child fiber, which is interrupted, without waiting, if the
--- pull fails first.
---@param semaphore leffect.Semaphore
---@param pullFiber leffect.Fiber
---@return leffect.Effect
local function permitOrFailure(semaphore, pullFiber)
  return core.withFiber(function(parent)
    return core.async(function(resume)
      local taker = Fiber.forkUnsafe(parent, Semaphore.take(semaphore, 1), false, false)
      local settled = false
      local removeTaker, removePull
      removeTaker = taker:addObserver(function(exit)
        if settled then
          return
        end
        settled = true
        if removePull then
          removePull()
        end
        resume(exit)
      end)
      removePull = pullFiber:addObserver(function(exit)
        if settled or exit._op == core.OP_SUCCESS then
          return
        end
        settled = true
        removeTaker()
        taker:interruptUnsafe(parent.id)
        resume(exit)
      end)
      return function()
        settled = true
        removeTaker()
        removePull()
        taker:interruptUnsafe(parent.id)
      end
    end)
  end)
end

--- Runs the channels that `channels` emits at once, at most `concurrency`,
--- and emits their elements through a queue of `bufferSize` (Channel.ts
--- 8538). With `switch`, a new channel interrupts the oldest one when all
--- slots are busy.
---@param channels leffect.Channel
---@param options { concurrency: number|"unbounded", bufferSize: integer?, switch: boolean? }
---@return leffect.Channel
function Channel.mergeAll(channels, options)
  local bufferSize = options.bufferSize or 16
  local n = concurrencyN(options.concurrency)
  if n < 1 then
    n = 1
  end
  local switch = options.switch
  return Channel.fromTransformBracket(function(upstream, scope, forked)
    local semaphore
    if not switch then
      semaphore = Semaphore.makeUnsafe(n)
    end
    local doneLatch = Latch.makeUnsafe(true)
    local workers = Waitlist.new()
    return flatMap(Queue.bounded(bufferSize), function(queue)
      return flatMap(Scope.addFinalizer(forked, Queue.shutdown(queue)), function()
        return flatMap(channels.transform(upstream, scope), function(pull)
          -- A worker's node leaves the line once: when it ends, or when a new
          -- channel replaces it.
          local function leave(node)
            if not node.live then
              return false
            end
            node.live = false
            Waitlist.remove(workers, node)
            return true
          end
          local function openIfEmpty()
            if workers.size == 0 then
              return Latch.open(doneLatch)
            end
            return exitVoid
          end

          local function worker(childPull, childScope, node)
            local step = flatMap(childPull, function(value)
              return flatMap(core.yieldNow, function()
                return Queue.offer(queue, value)
              end)
            end)
            return onError(EffectExtra.forever(step, true), function(cause)
              local exit = doneExitFromCause(cause)
              return flatMap(core.exit(Scope.close(childScope, exit)), function(closeExit)
                if not node.live then
                  return exitVoid
                end
                local failure = failures(exit, closeExit)
                ---@type leffect.Effect
                local publish = exitVoid
                if failure then
                  publish = Queue.failCause(queue, failure)
                end
                return flatMap(publish, function()
                  leave(node)
                  ---@type leffect.Effect
                  local release = exitVoid
                  if semaphore then
                    release = Semaphore.release(semaphore, 1)
                  end
                  return flatMap(release, openIfEmpty)
                end)
              end)
            end)
          end

          -- Switch mode: interrupts the oldest workers until a slot is free.
          local function evict()
            return suspend(function()
              if workers.size < n then
                return exitVoid
              end
              local node = workers.head
              ---@cast node -nil
              leave(node)
              return flatMap(openIfEmpty(), function()
                return flatMap(node.fiber:interrupt(), function()
                  local close = Scope.close(node.scope, exitFailCause(Cause.interrupt()))
                  return flatMap(EffectExtra.ignoreCause(close), evict)
                end)
              end)
            end)
          end

          local loop
          loop = core.withFiber(function(mainFiber)
            local nextChannel = pull
            ---@type leffect.Effect
            local slot = exitVoid
            if semaphore then
              if workers.size < n then
                slot = Semaphore.take(semaphore, 1)
              else
                local pullFiber = Fiber.forkUnsafe(mainFiber, pull, false, false)
                slot = permitOrFailure(semaphore, pullFiber)
                nextChannel = pullFiber:join()
              end
            end
            return flatMap(slot, function()
              return flatMap(nextChannel, function(channel)
                local childScope = Scope.forkUnsafe(forked)
                return flatMap(channel.transform(upstream, childScope), function(childPull)
                  ---@type leffect.Effect
                  local afterEvict = exitVoid
                  if switch then
                    afterEvict = evict()
                  end
                  return flatMap(afterEvict, function()
                    local node = { live = true, scope = childScope }
                    node.fiber =
                      Fiber.forkUnsafe(mainFiber, worker(childPull, childScope, node), false, false)
                    Latch.closeUnsafe(doneLatch)
                    Waitlist.push(workers, node)
                    return loop
                  end)
                end)
              end)
            end)
          end)

          local main = core.catchCause(loop, function(cause)
            if Pull.filterDone(cause)._tag == "Success" then
              return Latch.whenOpen(doneLatch, Queue.failCause(queue, cause))
            end
            return Queue.failCause(queue, cause)
          end)
          return map(Effect.forkIn(main, forked), function()
            return Queue.take(queue)
          end)
        end)
      end)
    end)
  end)
end

--- Runs `left` and `right` at once and emits their elements as they arrive
--- (Channel.ts 8816). `haltStrategy`: "both" (default), "left", "right" or
--- "either" decides which end ends the output; a failure fails it at once.
---@param left leffect.Channel
---@param right leffect.Channel
---@param haltStrategy ("both"|"left"|"right"|"either")?
---@return leffect.Channel
function Channel.merge(left, right, haltStrategy)
  local strategy = haltStrategy or "both"
  return Channel.fromTransformBracket(function(upstream, _, forked)
    return flatMap(Queue.bounded(0), function(queue)
      local done = 0
      local function onSideExit(side, cause)
        done = done + 1
        if not Pull.isDoneCause(cause) then
          return Queue.failCause(queue, cause)
        elseif strategy == "both" then
          if done == 2 then
            return Queue.failCause(queue, cause)
          end
          return exitVoid
        elseif strategy == "left" or strategy == "right" then
          if side == strategy then
            return Queue.failCause(queue, cause)
          end
          return exitVoid
        end
        return Queue.failCause(queue, cause)
      end
      local function runSide(side, channel)
        local sideScope = Scope.forkUnsafe(forked)
        local run = flatMap(channel.transform(upstream, sideScope), function(pull)
          return EffectExtra.forever(flatMap(pull, function(value)
            return Queue.offer(queue, value)
          end))
        end)
        local side_ = onError(run, function(cause)
          local closed = core.onExit(doneExitFromCause(cause), function(exit)
            return Scope.close(sideScope, exit)
          end)
          return EffectExtra.matchCauseEffect(closed, function()
            return onSideExit(side, cause)
          end, function(closeCause)
            return onSideExit(side, closeCause)
          end)
        end)
        return Effect.forkIn(side_, forked)
      end
      return flatMap(Scope.addFinalizer(forked, Queue.shutdown(queue)), function()
        return flatMap(runSide("left", left), function()
          return map(runSide("right", right), function()
            return Queue.take(queue)
          end)
        end)
      end)
    end)
  end)
end

---@param capacity number|"unbounded"
---@param strategy string?
---@return leffect.Effect An effect of a queue.
local function bufferQueue(capacity, strategy)
  if capacity == "unbounded" then
    return Queue.unbounded()
  end
  ---@cast capacity number
  return Queue.make({ capacity = capacity, strategy = strategy })
end

--- Runs the channel ahead of its consumer on a fiber, into a queue of its
--- elements (Channel.ts 9738).
---@param channel leffect.Channel
---@param capacity number|"unbounded"
---@param strategy string?
---@return leffect.Channel
function Channel.buffer(channel, capacity, strategy)
  return fromTransform(function(upstream, scope)
    return flatMap(channel.transform(upstream, scope), function(pull)
      return flatMap(bufferQueue(capacity, strategy), function(queue)
        return flatMap(Scope.addFinalizer(scope, Queue.shutdown(queue)), function()
          local producer = onError(
            EffectExtra.forever(
              flatMap(pull, function(value)
                return Queue.offer(queue, value)
              end),
              true
            ),
            function(cause)
              return Queue.failCause(queue, cause)
            end
          )
          return map(Effect.forkIn(producer, scope), function()
            return Queue.take(queue)
          end)
        end)
      end)
    end)
  end)
end

--- `buffer` for a channel of chunks, whose queue counts elements: each pull
--- takes everything queued (Channel.ts 9857).
---@param channel leffect.Channel
---@param capacity number|"unbounded"
---@param strategy string?
---@return leffect.Channel
function Channel.bufferArray(channel, capacity, strategy)
  return fromTransform(function(upstream, scope)
    return flatMap(channel.transform(upstream, scope), function(pull)
      return flatMap(bufferQueue(capacity, strategy), function(queue)
        return flatMap(Scope.addFinalizer(scope, Queue.shutdown(queue)), function()
          local producer = onError(
            EffectExtra.forever(
              flatMap(pull, function(chunk)
                return Queue.offerAll(queue, chunk)
              end),
              true
            ),
            function(cause)
              return Queue.failCause(queue, cause)
            end
          )
          return map(Effect.forkIn(producer, scope), function()
            return Queue.takeAll(queue)
          end)
        end)
      end)
    end)
  end)
end

--- Runs the channel again each time it ends (Channel.ts 3975).
---@param channel leffect.Channel
---@return leffect.Channel
function Channel.forever(channel)
  return Channel.repeatLoop(channel, function(exit)
    if exit._op == core.OP_FAILURE then
      return exit
    end
    return exitVoid
  end)
end

--- Runs the channel, then again after each delay of `schedule`, whose input
--- is the run's end value (Channel.ts 3887).
---@param channel leffect.Channel
---@param schedule leffect.Schedule
---@return leffect.Channel
function Channel.repeat_(channel, schedule)
  Schedule = Schedule or require("leffect.schedule")
  local CurrentMetadata = Schedule.CurrentMetadata
  return Channel.unwrap(map(Schedule.toStepWithMetadata(schedule), function(step)
    local meta = CurrentMetadata.defaultValue()
    local withMeta = Channel.provideServiceEffect(
      channel,
      CurrentMetadata,
      core.sync(function()
        return meta
      end)
    )
    return Channel.repeatLoop(withMeta, function(exit)
      if exit._op == core.OP_FAILURE then
        return exit
      end
      return catchDone(
        map(step(exit.value), function(m)
          meta = m
        end),
        function()
          return Cause.done(exit.value)
        end
      )
    end)
  end))
end

-- Below the cut line (specifications/107-more-streams.md §107) ---------------

--- Runs the channel in a child scope; when it ends, closes that scope with a
--- success and goes on with `f(leftover)`'s channel (Channel.ts 3103).
---@param channel leffect.Channel
---@param f fun(leftover: any): leffect.Channel
---@return leffect.Channel
function Channel.concatWith(channel, f)
  return fromTransform(function(upstream, scope)
    return core.sync(function()
      local currentPull
      local forked = Scope.forkUnsafe(scope)
      local makePull = flatMap(channel.transform(upstream, forked), function(pull)
        currentPull = catchDone(pull, function(leftover)
          return flatMap(Scope.close(forked, exitVoid), function()
            return flatMap(f(leftover).transform(upstream, scope), function(next)
              currentPull = next
              return next
            end)
          end)
        end)
        return currentPull
      end)
      return suspend(function()
        return currentPull or makePull
      end)
    end)
  end)
end

--- Builds `that` on the channel's pull, with the channel's failures hidden
--- from `that` as defects and restored after it (Channel.ts 9402).
---@param channel leffect.Channel
---@param that leffect.Channel
---@return leffect.Channel
function Channel.pipeToOrFail(channel, that)
  return fromTransform(function(upstream, scope)
    return flatMap(channel.transform(upstream, scope), function(pull)
      return map(
        that.transform(Channel.upstreamFailureToDefect(pull), scope),
        Channel.restoreUpstreamFailure
      )
    end)
  end)
end

--- Runs `f(state, leftPull, rightPull)` at each pull, an effect of a pair
--- `{ value, state2 }` (Channel.ts 3503). Ends when `f` fails with a Done.
---@param left leffect.Channel
---@param right leffect.Channel
---@param initial fun(): any
---@param f fun(state: any, pullLeft: leffect.Effect, pullRight: leffect.Effect): leffect.Effect
---@return leffect.Channel
function Channel.combine(left, right, initial, f)
  return fromTransform(function(upstream, scope)
    return flatMap(left.transform(upstream, scope), function(leftPull)
      return map(right.transform(upstream, scope), function(rightPull)
        local state = initial()
        return suspend(function()
          return map(f(state, leftPull, rightPull), function(pair)
            state = pair[2]
            return pair[1]
          end)
        end)
      end)
    end)
  end)
end

--- Keeps the elements for which `predicate(element)` is true (Channel.ts
--- 4083).
---@param channel leffect.Channel
---@param predicate fun(element: any): boolean
---@return leffect.Channel
function Channel.filter(channel, predicate)
  return fromTransform(function(upstream, scope)
    return map(channel.transform(upstream, scope), function(pull)
      local loop
      loop = flatMap(pull, function(element)
        if predicate(element) then
          return exitSucceed(element)
        end
        return loop
      end)
      return loop
    end)
  end)
end

--- Runs `f(leftover)` when the channel ends, and ends with its value
--- (Channel.ts 2264).
---@param channel leffect.Channel
---@param f fun(leftover: any): leffect.Effect
---@return leffect.Channel
function Channel.mapDoneEffect(channel, f)
  return Channel.transformPull(channel, function(pull)
    return exitSucceed(catchDone(pull, function(leftover)
      return flatMap(f(leftover), Cause.done)
    end))
  end)
end

-- Callbacks -------------------------------------------------------------------

--- At the first pull: a queue, closed with the scope, and `f(queue)` forked in
--- the scope (Channel.ts 475). A failure of `f` fails the queue. The pull
--- takes everything in the queue. `f`'s `Scope` is a child of the scope,
--- added before the fiber, so that closing the scope interrupts the fiber
--- before it releases what `f` acquired. v4 gives `f` the scope itself and
--- gets that order by starting the fiber at once (decision 163).
---@param f fun(queue: leffect.Queue): leffect.Effect
---@param options { bufferSize: integer?, strategy: string? }?
---@return leffect.Channel
function Channel.callbackArray(f, options)
  local capacity = options and options.bufferSize
  local strategy = options and options.strategy
  return fromTransform(function(_, scope)
    return flatMap(Queue.make({ capacity = capacity, strategy = strategy }), function(queue)
      return flatMap(Scope.addFinalizer(scope, Queue.shutdown(queue)), function()
        local child = Scope.forkUnsafe(scope)
        local producer = core.catchCause(Scope.provide(f(queue), child), function(cause)
          return Queue.failCause(queue, cause)
        end)
        return map(Effect.forkIn(producer, scope), function()
          return Queue.takeAll(queue)
        end)
      end)
    end)
  end)
end

-- Upstream failures (Channel.ts 9483) ----------------------------------------

-- A stream's failure is hidden from a sink's error handlers by encoding it
-- as a `Die(Cause.Done(cause))` defect, which is unwrapped again once the
-- sink has ended.

---@param reason leffect.Cause.Reason
---@return boolean
local function isUpstreamFailure(reason)
  return reason._tag == "Die" and Cause.isDone(reason.defect) and Cause.isCause(reason.defect.value)
end

--- Whether a reason of `cause` carries a stream's failure.
---@param cause leffect.Cause
---@return boolean
function Channel.hasUpstreamFailure(cause)
  local reasons = cause.reasons
  for i = 1, #reasons do
    if isUpstreamFailure(reasons[i]) then
      return true
    end
  end
  return false
end

--- The pull with its failures, other than a Done, turned into
--- `Die(Cause.Done(cause))`.
---@param pull leffect.Effect
---@return leffect.Effect
function Channel.upstreamFailureToDefect(pull)
  return core.catchCause(pull, function(cause)
    if Pull.isDoneCause(cause) then
      return exitFailCause(cause)
    end
    return exitFailCause(Cause.die(Cause.Done(cause)))
  end)
end

--- `cause` with each encoded failure replaced by the reasons it carries.
---@param cause leffect.Cause
---@return leffect.Cause
function Channel.unwrapUpstreamFailure(cause)
  if not Channel.hasUpstreamFailure(cause) then
    return cause
  end
  local out, n = {}, 0
  local reasons = cause.reasons
  for i = 1, #reasons do
    local reason = reasons[i]
    if isUpstreamFailure(reason) then
      local inner = reason.defect.value.reasons
      for j = 1, #inner do
        n = n + 1
        out[n] = inner[j]
      end
    else
      n = n + 1
      out[n] = reason
    end
  end
  return Cause.fromReasons(out)
end

--- The effect with each encoded failure restored.
---@param effect leffect.Effect
---@return leffect.Effect
function Channel.restoreUpstreamFailure(effect)
  return core.catchCause(effect, function(cause)
    return exitFailCause(Channel.unwrapUpstreamFailure(cause))
  end)
end

-- Hooks -----------------------------------------------------------------------

--- Runs `f(exit)` when the channel's own scope closes: at its end or failure,
--- or when the enclosing scope closes (Channel.ts 10173).
---@param channel leffect.Channel
---@param f fun(exit: leffect.Exit): leffect.Effect?
---@return leffect.Channel
function Channel.onExit(channel, f)
  return Channel.fromTransformBracket(function(upstream, scope, forked)
    return flatMap(Scope.addFinalizerExit(forked, f), function()
      return channel.transform(upstream, scope)
    end)
  end)
end

-- Running ---------------------------------------------------------------------

--- Runs a channel (Channel.ts 10533): makes a scope, builds the pull with the
--- upstream `Cause.done()`, runs `f(pull)`, catches the Done with
--- `onHalt(leftover)` (or succeeds with the leftover), then closes the scope
--- with the exit of the whole run.
---@param channel leffect.Channel
---@param f fun(pull: leffect.Effect): leffect.Effect
---@param onHalt (fun(leftover: any): leffect.Effect)?
---@return leffect.Effect
function Channel.runWith(channel, f, onHalt)
  return suspend(function()
    local scope = Scope.makeUnsafe()
    local makePull = channel.transform(Cause.done(), scope)
    return core.onExit(catchDone(flatMap(makePull, f), onHalt or exitSucceed), function(exit)
      return Scope.closeUnsafe(scope, exit)
    end)
  end)
end

local runWith = Channel.runWith

--- Folds every element with `f(state, element)` from `initial()`, and
--- succeeds with the state (Channel.ts 11683).
---@param channel leffect.Channel
---@param initial fun(): any
---@param f fun(state: any, element: any): any
---@return leffect.Effect
function Channel.runFold(channel, initial, f)
  return suspend(function()
    local state = initial()
    return runWith(channel, function(pull)
      return EffectExtra.whileLoop(function()
        return true
      end, function()
        return pull
      end, function(value)
        state = f(state, value)
      end)
    end, function()
      return exitSucceed(state)
    end)
  end)
end

--- `runFold` with an effectful `f` (Channel.ts 11781).
---@param channel leffect.Channel
---@param initial fun(): any
---@param f fun(state: any, element: any): leffect.Effect
---@return leffect.Effect
function Channel.runFoldEffect(channel, initial, f)
  return suspend(function()
    local state = initial()
    local function store(s)
      state = s
    end
    return runWith(channel, function(pull)
      local body = map(
        flatMap(pull, function(element)
          return f(state, element)
        end),
        store
      )
      return EffectExtra.whileLoop(function()
        return true
      end, function()
        return body
      end, function() end)
    end, function()
      return exitSucceed(state)
    end)
  end)
end

--- Runs `f(element)` on each element (Channel.ts 11367).
---@param channel leffect.Channel
---@param f fun(element: any): leffect.Effect
---@return leffect.Effect
function Channel.runForEach(channel, f)
  return runWith(channel, function(pull)
    return EffectExtra.forever(flatMap(pull, f), true)
  end)
end

--- Runs `f(element)` until its effect succeeds with false (Channel.ts 11457).
---@param channel leffect.Channel
---@param f fun(element: any): leffect.Effect
---@return leffect.Effect
function Channel.runForEachWhile(channel, f)
  return runWith(channel, function(pull)
    local step = flatMap(flatMap(pull, f), function(more)
      if more then
        return exitVoid
      end
      return Cause.done()
    end)
    return EffectExtra.forever(step, true)
  end)
end

--- Runs the channel for its effects (Channel.ts 11333).
---@param channel leffect.Channel
---@return leffect.Effect
function Channel.runDrain(channel)
  return runWith(channel, function(pull)
    return EffectExtra.forever(pull, true)
  end)
end

--- `some` of the first element, or `none` (Channel.ts 11610). It pulls once.
---@param channel leffect.Channel
---@return leffect.Effect
function Channel.runHead(channel)
  return suspend(function()
    local head = Option.none()
    return runWith(channel, function(pull)
      return flatMap(pull, function(element)
        head = Option.some(element)
        return Cause.done()
      end)
    end, function()
      return exitSucceed(head)
    end)
  end)
end

--- `some` of the last element, or `none` (Channel.ts 11638).
---@param channel leffect.Channel
---@return leffect.Effect
function Channel.runLast(channel)
  return suspend(function()
    local found, last = false, nil
    return runWith(channel, function(pull)
      return EffectExtra.forever(
        flatMap(pull, function(element)
          found, last = true, element
          return exitVoid
        end),
        true
      )
    end, function()
      if found then
        return exitSucceed(Option.some(last))
      end
      return exitSucceed(Option.none())
    end)
  end)
end

--- Builds the pull in `scope`, with the upstream `Cause.done()`.
---@param channel leffect.Channel
---@param scope leffect.Scope
---@return leffect.Effect
function Channel.toPullScoped(channel, scope)
  return channel.transform(Cause.done(), scope)
end

--- Builds the pull in the scope of the current context, and succeeds with
--- it, with the caller's context provided and a one-permit semaphore around
--- it (Channel.ts 11882). A failure to build is the first pull's failure.
---@param channel leffect.Channel
---@return leffect.Effect
function Channel.toPull(channel)
  return core.catchCause(
    core.withFiber(function(fiber)
      local context = fiber.context
      local scope = Context.get(context, Scope.Scope)
      local semaphore = Semaphore.makeUnsafe(1)
      return map(channel.transform(Cause.done(), scope), function(pull)
        return Semaphore.withPermits(semaphore, 1, Effect.provideContext(pull, context))
      end)
    end),
    succeedFailCause
  )
end

return Channel
