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
local Option = require("leffect.option")
local Pull = require("leffect.pull")
local Queue = require("leffect.queue")
local Scope = require("leffect.scope")
local Semaphore = require("leffect.semaphore")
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
