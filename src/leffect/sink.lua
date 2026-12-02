--- Sink: the consumers that a stream runs into (specifications/105-time.md
--- §106, 4.1.5's `Sink` module).
---
--- A sink pulls chunks from its upstream and ends with a value and, maybe, a
--- leftover: the elements it pulled and didn't use.
---
--- ```lua
--- local Stream, Sink = leffect.Stream, leffect.Sink
--- Effect.runSync(Stream.make(1, 2, 3, 4):run(Sink.take(2))) --> { 1, 2, n = 2 }
--- ```
---
--- A sink is a table with one function, `transform(upstream, scope)`, that
--- returns an effect of an end `{ value, leftover }`. Under `Stream.run`, a
--- failure of the stream reaches the sink as a defect, so the sink's own
--- error handlers don't see it (§100.3).

local Cause = require("leffect.cause")
local Channel = require("leffect.channel")
local Clock = require("leffect.clock")
local Context = require("leffect.context")
local Duration = require("leffect.duration")
local Effect = require("leffect.effect")
local EffectExtra = require("leffect.effectextra")
local Option = require("leffect.option")
local PubSub = require("leffect.pubsub")
local Queue = require("leffect.queue")
local Scope = require("leffect.scope")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, setmetatable, type = error, getmetatable, setmetatable, type

local exitSucceed, exitFailCause, exitVoid = core.exitSucceed, core.exitFailCause, core.exitVoid
local flatMap, map, suspend = core.flatMap, core.map, core.suspend
local OP_FAILURE = core.OP_FAILURE
local catchDone = Channel.catchDone
local forever = EffectExtra.forever
local describe = runtime.describe

local Sink = {}

local methods = {}

local SinkMT = { __index = methods, __name = "leffect.Sink" }

---A sink: a consumer that a stream runs into. Its operators are also
---methods, with the sink first.
---@class leffect.Sink
---@field transform fun(upstream: leffect.Effect, scope: leffect.Scope): leffect.Effect
---@field map fun(self: leffect.Sink, f: fun(value: any): any): leffect.Sink
---@field as fun(self: leffect.Sink, value: any): leffect.Sink
---@field mapEffect fun(self: leffect.Sink, f: fun(value: any): leffect.Effect): leffect.Sink
---@field mapError fun(self: leffect.Sink, f: fun(err: any): any): leffect.Sink
---@field mapInput fun(self: leffect.Sink, f: fun(a: any): any): leffect.Sink
---@field mapInputEffect fun(self: leffect.Sink, f: fun(a: any): leffect.Effect): leffect.Sink
---@field ignoreLeftover fun(self: leffect.Sink): leffect.Sink
---@field flatMap fun(self: leffect.Sink, f: fun(value: any): leffect.Sink): leffect.Sink
---@field orElse fun(self: leffect.Sink, f: fun(err: any): leffect.Sink): leffect.Sink
---@field catchAll fun(self: leffect.Sink, f: fun(err: any): leffect.Effect): leffect.Sink
---@field catchCause fun(self: leffect.Sink, f: fun(cause: leffect.Cause): leffect.Effect): leffect.Sink
---@field onExit fun(self: leffect.Sink, f: fun(exit: leffect.Exit): leffect.Effect?): leffect.Sink
---@field ensuring fun(self: leffect.Sink, effect: leffect.Effect): leffect.Sink
---@field mapInputArray fun(self: leffect.Sink, f: fun(chunk: table): table): leffect.Sink
---@field mapInputArrayEffect fun(self: leffect.Sink, f: fun(chunk: table): leffect.Effect): leffect.Sink
---@field mapEnd fun(self: leffect.Sink, f: fun(e: table): table): leffect.Sink
---@field mapEffectEnd fun(self: leffect.Sink, f: fun(e: table): leffect.Effect): leffect.Sink
---@field mapLeftover fun(self: leffect.Sink, f: fun(a: any): any): leffect.Sink
---@field summarized fun(self: leffect.Sink, summary: leffect.Effect, f: function): leffect.Sink
---@field withDuration fun(self: leffect.Sink): leffect.Sink
---@field provideContext fun(self: leffect.Sink, context: leffect.Context): leffect.Sink
---@field provideService fun(self: leffect.Sink, key: leffect.Context.Key, service: any): leffect.Sink

-- Checks ----------------------------------------------------------------------

---@param value any
---@param name string
local function checkSink(value, name)
  if getmetatable(value) ~= SinkMT then
    error(name .. ": expected a sink, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkFunction(value, name)
  if type(value) ~= "function" then
    error(name .. ": expected a function, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkEffect(value, name)
  if not core.isEffect(value) then
    error(name .. ": expected an effect, got " .. describe(value), 3)
  end
end

-- Chunks ----------------------------------------------------------------------

--- The elements of `chunk` from `from` on, as a chunk, or nil if none.
---@param chunk table
---@param from integer
---@return table?
local function rest(chunk, from)
  local n = chunk.n
  if from > n then
    return nil
  end
  local out, k = { n = n - from + 1 }, 0
  for i = from, n do
    k = k + 1
    out[k] = chunk[i]
  end
  return out
end

Sink._rest = rest

-- The model -------------------------------------------------------------------

--- Whether `value` was made by this module.
---@param value any
---@return boolean
function Sink.isSink(value)
  return getmetatable(value) == SinkMT
end

---@param transform fun(upstream: leffect.Effect, scope: leffect.Scope): leffect.Effect
---@return leffect.Sink
local function make(transform)
  return setmetatable({ transform = transform }, SinkMT)
end

--- The sink whose transform is `f` (Sink.ts 313). A failure of `f`'s effect
--- fails the sink at once.
---@param f fun(upstream: leffect.Effect, scope: leffect.Scope): leffect.Effect
---@return leffect.Sink
function Sink.fromTransform(f)
  checkFunction(f, "Sink.fromTransform")
  return make(f)
end

--- Internal: a sink from a channel whose end value is the sink's end
--- (Sink.ts 244).
---@param channel leffect.Channel
---@return leffect.Sink
local function fromChannel(channel)
  return make(function(upstream, scope)
    return catchDone(
      flatMap(channel.transform(upstream, scope), function(pull)
        return forever(pull, true)
      end),
      exitSucceed
    )
  end)
end

--- Internal: a channel that runs the sink and ends with its end (Sink.ts
--- 343).
---@param sink leffect.Sink
---@return leffect.Channel
local function toChannel(sink)
  return Channel.fromTransform(function(upstream, scope)
    return exitSucceed(flatMap(sink.transform(upstream, scope), Cause.done))
  end)
end

Sink._fromChannel = fromChannel
Sink._toChannel = toChannel

--- Calls `f` at the start of each run, and runs the sink it returns.
---@param f fun(): leffect.Sink
---@return leffect.Sink
function Sink.suspend(f)
  checkFunction(f, "Sink.suspend")
  return make(function(upstream, scope)
    return suspend(function()
      return f().transform(upstream, scope)
    end)
  end)
end

--- Runs `effect` at the start of each run, with the run's scope as `Scope`,
--- and runs the sink it succeeds with (Sink.ts 2380).
---@param effect leffect.Effect An effect of a sink.
---@return leffect.Sink
function Sink.unwrap(effect)
  checkEffect(effect, "Sink.unwrap")
  return fromChannel(Channel.unwrap(map(effect, function(sink)
    if getmetatable(sink) ~= SinkMT then
      error("Sink.unwrap: expected an effect of a sink, got " .. describe(sink), 0)
    end
    return toChannel(sink)
  end)))
end

-- Sinks that consume nothing (§106.2) -----------------------------------------

---@param effect leffect.Effect An effect of an end.
---@return leffect.Sink
local function fromEffectEnd(effect)
  return make(function()
    return effect
  end)
end

--- Ends with `a`, and the given leftover chunk, or nil.
---@param a any
---@param leftover table?
---@return leffect.Sink
function Sink.succeed(a, leftover)
  return fromEffectEnd(exitSucceed({ a, leftover }))
end

--- Ends with `f()`, called on each run.
---@param f fun(): any
---@return leffect.Sink
function Sink.sync(f)
  checkFunction(f, "Sink.sync")
  return fromEffectEnd(core.sync(function()
    return { f() }
  end))
end

--- Ends with the effect's value, or fails with its error.
---@param effect leffect.Effect
---@return leffect.Sink
function Sink.fromEffect(effect)
  checkEffect(effect, "Sink.fromEffect")
  return fromEffectEnd(map(effect, function(a)
    return { a }
  end))
end

--- Fails with `e`.
---@param e any
---@return leffect.Sink
function Sink.fail(e)
  return fromEffectEnd(Effect.fail(e))
end

--- Fails with `f()`.
---@param f fun(): any
---@return leffect.Sink
function Sink.failSync(f)
  checkFunction(f, "Sink.failSync")
  return fromEffectEnd(EffectExtra.failSync(f))
end

--- Fails with the cause.
---@param cause leffect.Cause
---@return leffect.Sink
function Sink.failCause(cause)
  if not Cause.isCause(cause) then
    error("Sink.failCause: expected a Cause, got " .. describe(cause), 2)
  end
  return fromEffectEnd(exitFailCause(cause))
end

--- Fails with the cause `f()`.
---@param f fun(): leffect.Cause
---@return leffect.Sink
function Sink.failCauseSync(f)
  checkFunction(f, "Sink.failCauseSync")
  return fromEffectEnd(EffectExtra.failCauseSync(f))
end

--- Dies with the defect.
---@param defect any
---@return leffect.Sink
function Sink.die(defect)
  return fromEffectEnd(Effect.die(defect))
end

--- Never ends. Only an interrupt stops the run.
Sink.never = fromEffectEnd(Effect.never)

-- Consuming sinks (§106.3) ----------------------------------------------------

local endVoid = exitSucceed({})

--- Pulls to the end, and ends with nil.
Sink.drain = make(function(upstream)
  return catchDone(forever(upstream, true), function()
    return endVoid
  end)
end)

--- Folds whole chunks with `f(state, chunk)` (v4's `reduceArray`).
---@param initial fun(): any
---@param f fun(state: any, chunk: table): any
---@return leffect.Sink
local function reduceArray(initial, f)
  return make(function(upstream)
    local state = initial()
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          state = f(state, chunk)
          return exitVoid
        end),
        true
      ),
      function()
        return exitSucceed({ state })
      end
    )
  end)
end

--- Runs `f(chunk)`, an effect, on each chunk (v4's `forEachArray`).
---@param f fun(chunk: table): leffect.Effect
---@return leffect.Sink
local function forEachArray(f)
  return make(function(upstream)
    return catchDone(forever(flatMap(upstream, f), true), function()
      return endVoid
    end)
  end)
end

--- Runs `f(element)`, an effect, on each element in order, and ends with nil
--- at the end. The first failure of `f` fails the sink.
---@param f fun(element: any): leffect.Effect
---@return leffect.Sink
function Sink.forEach(f)
  checkFunction(f, "Sink.forEach")
  local function each(a)
    return f(a)
  end
  return forEachArray(function(chunk)
    return Effect.forEach(chunk, each, { discard = true })
  end)
end

--- Runs `f(element)` until its effect succeeds with false. The rest of that
--- chunk is dropped.
---@param f fun(element: any): leffect.Effect
---@return leffect.Sink
function Sink.forEachWhile(f)
  checkFunction(f, "Sink.forEachWhile")
  return make(function(upstream)
    local step = flatMap(upstream, function(chunk)
      local i, more = 0, true
      return flatMap(
        EffectExtra.whileLoop(function()
          return more and i < chunk.n
        end, function()
          i = i + 1
          return f(chunk[i])
        end, function(ok)
          if not ok then
            more = false
          end
        end),
        function()
          if more then
            return exitVoid
          end
          return Cause.done()
        end
      )
    end)
    return catchDone(forever(step, true), function()
      return endVoid
    end)
  end)
end

--- Folds the elements with `f(state, element)`, an effect, from `initial()`,
--- and stops after the element that makes `contFn(state)` false; the rest of
--- the chunk is the leftover. `contFn` isn't checked on the initial state
--- (Sink.ts 785).
---@param initial fun(): any
---@param contFn fun(state: any): boolean
---@param f fun(state: any, element: any): leffect.Effect
---@return leffect.Sink
function Sink.fold(initial, contFn, f)
  checkFunction(initial, "Sink.fold")
  checkFunction(contFn, "Sink.fold")
  checkFunction(f, "Sink.fold")
  return make(function(upstream)
    local state = initial()
    local loop
    loop = flatMap(upstream, function(chunk)
      local n = chunk.n
      local function step(i)
        if i > n then
          return loop
        end
        return flatMap(f(state, chunk[i]), function(s)
          state = s
          if contFn(state) then
            return step(i + 1)
          end
          return exitSucceed({ state, rest(chunk, i + 1) })
        end)
      end
      return step(1)
    end)
    return catchDone(loop, function()
      return exitSucceed({ state })
    end)
  end)
end

--- Folds at most `max` elements; `max` of 0 ends at once with `initial()`.
---@param initial fun(): any
---@param max number
---@param f fun(state: any, element: any): leffect.Effect
---@return leffect.Sink
function Sink.foldUntil(initial, max, f)
  checkFunction(initial, "Sink.foldUntil")
  checkFunction(f, "Sink.foldUntil")
  local count = Channel.normalize(max)
  if count == 0 then
    return fromEffectEnd(core.sync(function()
      return { initial() }
    end))
  end
  local folded = Sink.fold(function()
    return { initial(), 0 }
  end, function(pair)
    return pair[2] < count
  end, function(pair, element)
    return map(f(pair[1], element), function(s)
      return { s, pair[2] + 1 }
    end)
  end)
  return Sink.map(folded, function(pair)
    return pair[1]
  end)
end

--- Folds with a plain `f(state, element)`, while `predicate(state)` is true.
--- It is checked on the initial state first. The rest of the chunk is the
--- leftover (Sink.ts 1586).
---@param initial fun(): any
---@param predicate fun(state: any): boolean
---@param f fun(state: any, element: any): any
---@return leffect.Sink
local function reduceWhile(initial, predicate, f)
  return make(function(upstream)
    local state = initial()
    local leftover
    if not predicate(state) then
      return exitSucceed({ state })
    end
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          for i = 1, chunk.n do
            state = f(state, chunk[i])
            if not predicate(state) then
              leftover = rest(chunk, i + 1)
              return Cause.done()
            end
          end
          return exitVoid
        end),
        true
      ),
      function()
        return exitSucceed({ state, leftover })
      end
    )
  end)
end

--- Folds with a plain `f(state, element)` to the end.
---@param initial fun(): any
---@param f fun(state: any, element: any): any
---@return leffect.Sink
function Sink.reduce(initial, f)
  checkFunction(initial, "Sink.reduce")
  checkFunction(f, "Sink.reduce")
  return reduceArray(initial, function(s, chunk)
    for i = 1, chunk.n do
      s = f(s, chunk[i])
    end
    return s
  end)
end

--- `reduce` while `predicate(state)` is true.
---@param initial fun(): any
---@param predicate fun(state: any): boolean
---@param f fun(state: any, element: any): any
---@return leffect.Sink
function Sink.reduceWhile(initial, predicate, f)
  checkFunction(initial, "Sink.reduceWhile")
  checkFunction(predicate, "Sink.reduceWhile")
  checkFunction(f, "Sink.reduceWhile")
  return reduceWhile(initial, predicate, f)
end

--- `reduceWhile` with an effectful `f` (Sink.ts 1623).
---@param initial fun(): any
---@param predicate fun(state: any): boolean
---@param f fun(state: any, element: any): leffect.Effect
---@return leffect.Sink
local function reduceWhileEffect(initial, predicate, f)
  return make(function(upstream)
    local state = initial()
    local leftover
    if not predicate(state) then
      return exitSucceed({ state })
    end
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          local i, n = 0, chunk.n
          return EffectExtra.whileLoop(function()
            return i < n
          end, function()
            i = i + 1
            return flatMap(f(state, chunk[i]), function(s)
              state = s
              if not predicate(state) then
                leftover = rest(chunk, i + 1)
                return Cause.done()
              end
              return exitVoid
            end)
          end, function() end)
        end),
        true
      ),
      function()
        return exitSucceed({ state, leftover })
      end
    )
  end)
end

--- `reduceWhile` with an effectful `f`.
---@param initial fun(): any
---@param predicate fun(state: any): boolean
---@param f fun(state: any, element: any): leffect.Effect
---@return leffect.Sink
function Sink.reduceWhileEffect(initial, predicate, f)
  checkFunction(initial, "Sink.reduceWhileEffect")
  checkFunction(predicate, "Sink.reduceWhileEffect")
  checkFunction(f, "Sink.reduceWhileEffect")
  return reduceWhileEffect(initial, predicate, f)
end

local function always()
  return true
end

--- `reduce` with an effectful `f`.
---@param initial fun(): any
---@param f fun(state: any, element: any): leffect.Effect
---@return leffect.Sink
function Sink.reduceEffect(initial, f)
  checkFunction(initial, "Sink.reduceEffect")
  checkFunction(f, "Sink.reduceEffect")
  return reduceWhileEffect(initial, always, f)
end

local function zero()
  return 0
end

--- The sum of the elements, from 0, with `+`.
Sink.sum = reduceArray(zero, function(s, chunk)
  for i = 1, chunk.n do
    s = s + chunk[i]
  end
  return s
end)

--- The number of elements.
Sink.count = reduceArray(zero, function(s, chunk)
  return s + chunk.n
end)

local function emptyList()
  return { n = 0 }
end

--- A list of the elements, with `n`.
---@return leffect.Sink
function Sink.collect()
  return reduceArray(emptyList, function(s, chunk)
    local k = s.n
    for i = 1, chunk.n do
      s[k + i] = chunk[i]
    end
    s.n = k + chunk.n
    return s
  end)
end

local none = Option.none()

local function isNone(option)
  return option._tag == "None"
end

local function noneThunk()
  return none
end

local head = reduceWhile(noneThunk, isNone, function(_, element)
  return Option.some(element)
end)

--- `some` of the first element, or `none`. The rest of the first chunk is
--- the leftover.
---@return leffect.Sink
function Sink.head()
  return head
end

local last = reduceArray(noneThunk, function(_, chunk)
  return Option.some(chunk[chunk.n])
end)

--- `some` of the last element, or `none`.
---@return leffect.Sink
function Sink.last()
  return last
end

--- `some` of the first element for which `predicate` is true, or `none`.
---@param predicate fun(element: any): boolean
---@return leffect.Sink
function Sink.find(predicate)
  checkFunction(predicate, "Sink.find")
  return reduceWhile(noneThunk, isNone, function(acc, element)
    if predicate(element) then
      return Option.some(element)
    end
    return acc
  end)
end

--- A list of the first `n` elements; the rest of the chunk that reaches `n`
--- is the leftover (Sink.ts 1439).
---@param n number
---@return leffect.Sink
function Sink.take(n)
  local count = Channel.normalize(n)
  return make(function(upstream)
    local taken = { n = 0 }
    if count == 0 then
      return exitSucceed({ taken })
    end
    local leftover
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          local k, size = taken.n, chunk.n
          if k + size <= count then
            for i = 1, size do
              taken[k + i] = chunk[i]
            end
            taken.n = k + size
            if taken.n == count then
              return Cause.done()
            end
            return exitVoid
          end
          for i = 1, size do
            k = k + 1
            taken[k] = chunk[i]
            taken.n = k
            if k == count then
              leftover = rest(chunk, i + 1)
              return Cause.done()
            end
          end
          return exitVoid
        end),
        true
      ),
      function()
        return exitSucceed({ taken, leftover })
      end
    )
  end)
end

--- A list of the elements before the first for which `predicate` is false.
--- That element is dropped; the rest of its chunk is the leftover (Sink.ts
--- 1981).
---@param predicate fun(element: any): boolean
---@return leffect.Sink
function Sink.takeWhile(predicate)
  checkFunction(predicate, "Sink.takeWhile")
  return make(function(upstream)
    local out = { n = 0 }
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          for i = 1, chunk.n do
            if not predicate(chunk[i]) then
              return Cause.done({ out, rest(chunk, i + 1) })
            end
            local k = out.n + 1
            out[k] = chunk[i]
            out.n = k
          end
          return exitVoid
        end),
        true
      ),
      function(e)
        return exitSucceed(e or { out })
      end
    )
  end)
end

--- A list of the elements up to and including the first for which
--- `predicate` is true; the rest of the chunk is the leftover.
---@param predicate fun(element: any): boolean
---@return leffect.Sink
function Sink.takeUntil(predicate)
  checkFunction(predicate, "Sink.takeUntil")
  return make(function(upstream)
    local out = { n = 0 }
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          for i = 1, chunk.n do
            local k = out.n + 1
            out[k] = chunk[i]
            out.n = k
            if predicate(chunk[i]) then
              return Cause.done({ out, rest(chunk, i + 1) })
            end
          end
          return exitVoid
        end),
        true
      ),
      function(e)
        return exitSucceed(e or { out })
      end
    )
  end)
end

local function constTrue()
  return true
end

local function constFalse()
  return false
end

local function identity(value)
  return value
end

local function negate(value)
  return not value
end

--- `false` at the first element for which `predicate` is false, else
--- `true`; the rest of the chunk is the leftover.
---@param predicate fun(element: any): boolean
---@return leffect.Sink
function Sink.every(predicate)
  checkFunction(predicate, "Sink.every")
  return Sink.fold(constTrue, identity, function(_, a)
    return exitSucceed(predicate(a))
  end)
end

--- `true` at the first element for which `predicate` is true, else `false`.
---@param predicate fun(element: any): boolean
---@return leffect.Sink
function Sink.some(predicate)
  checkFunction(predicate, "Sink.some")
  return Sink.fold(constFalse, negate, function(_, a)
    return exitSucceed(predicate(a))
  end)
end

-- Transforming sinks (§106.4) -------------------------------------------------

--- The sink with `f` applied to its end's effect.
---@param sink leffect.Sink
---@param f fun(effect: leffect.Effect): leffect.Effect
---@return leffect.Sink
local function transformEffect(sink, f)
  return make(function(upstream, scope)
    return f(sink.transform(upstream, scope))
  end)
end

--- The sink with its end mapped by `f(end)` (v4's `mapEnd`).
---@param sink leffect.Sink
---@param f fun(e: table): table
---@return leffect.Sink
local function mapEnd(sink, f)
  return transformEffect(sink, function(effect)
    return map(effect, f)
  end)
end

Sink._mapEnd = mapEnd

--- Maps the value with `f`. The leftover stays.
---@param sink leffect.Sink
---@param f fun(value: any): any
---@return leffect.Sink
function Sink.map(sink, f)
  checkSink(sink, "Sink.map")
  checkFunction(f, "Sink.map")
  return mapEnd(sink, function(e)
    return { f(e[1]), e[2] }
  end)
end

--- Replaces the value with `value`.
---@param sink leffect.Sink
---@param value any
---@return leffect.Sink
function Sink.as(sink, value)
  checkSink(sink, "Sink.as")
  return mapEnd(sink, function(e)
    return { value, e[2] }
  end)
end

--- Maps the value with `f`, an effect. Its failure fails the sink.
---@param sink leffect.Sink
---@param f fun(value: any): leffect.Effect
---@return leffect.Sink
function Sink.mapEffect(sink, f)
  checkSink(sink, "Sink.mapEffect")
  checkFunction(f, "Sink.mapEffect")
  return transformEffect(sink, function(effect)
    return flatMap(effect, function(e)
      return map(f(e[1]), function(a2)
        return { a2, e[2] }
      end)
    end)
  end)
end

--- Maps the sink's own errors with `f`. A stream error isn't one (§100.3).
---@param sink leffect.Sink
---@param f fun(err: any): any
---@return leffect.Sink
function Sink.mapError(sink, f)
  checkSink(sink, "Sink.mapError")
  checkFunction(f, "Sink.mapError")
  return transformEffect(sink, function(effect)
    return EffectExtra.mapError(effect, f)
  end)
end

--- Maps each element of each chunk with `f` before the sink sees it.
---@param sink leffect.Sink
---@param f fun(element: any): any
---@return leffect.Sink
function Sink.mapInput(sink, f)
  checkSink(sink, "Sink.mapInput")
  checkFunction(f, "Sink.mapInput")
  return make(function(upstream, scope)
    return sink.transform(
      map(upstream, function(chunk)
        local out = { n = chunk.n }
        for i = 1, chunk.n do
          out[i] = f(chunk[i])
        end
        return out
      end),
      scope
    )
  end)
end

--- Maps each element with `f`, an effect, in order. The first failure fails
--- the sink.
---@param sink leffect.Sink
---@param f fun(element: any): leffect.Effect
---@return leffect.Sink
function Sink.mapInputEffect(sink, f)
  checkSink(sink, "Sink.mapInputEffect")
  checkFunction(f, "Sink.mapInputEffect")
  local function each(a)
    return f(a)
  end
  return make(function(upstream, scope)
    return sink.transform(
      flatMap(upstream, function(chunk)
        return Effect.forEach(chunk, each)
      end),
      scope
    )
  end)
end

--- The same sink, with no leftover.
---@param sink leffect.Sink
---@return leffect.Sink
function Sink.ignoreLeftover(sink)
  checkSink(sink, "Sink.ignoreLeftover")
  return mapEnd(sink, function(e)
    return { e[1] }
  end)
end

--- The upstream, noting in `state.done` when it fails, Done included.
---@param upstream leffect.Effect
---@param state table
---@return leffect.Effect
local function watched(upstream, state)
  return core.catchCause(upstream, function(cause)
    state.done = true
    return exitFailCause(cause)
  end)
end

--- Runs `sink`, then `f(value)` on the same upstream. The second sink first
--- gets the first one's leftover as one chunk (Sink.ts 1497).
---@param sink leffect.Sink
---@param f fun(value: any): leffect.Sink
---@return leffect.Sink
function Sink.flatMap(sink, f)
  checkSink(sink, "Sink.flatMap")
  checkFunction(f, "Sink.flatMap")
  return make(function(upstream, scope)
    local state = { done = false }
    return flatMap(sink.transform(watched(upstream, state), scope), function(e)
      local leftover = e[2]
      local next = f(e[1])
      return map(
        next.transform(
          suspend(function()
            if leftover then
              local chunk = leftover
              leftover = nil
              return exitSucceed(chunk)
            elseif state.done then
              return Cause.done()
            end
            return upstream
          end),
          scope
        ),
        function(e2)
          if not leftover then
            return e2
          end
          local l2 = e2[2]
          if not l2 then
            return { e2[1], leftover }
          end
          local out, k = { n = l2.n + leftover.n }, 0
          for i = 1, l2.n do
            k = k + 1
            out[k] = l2[i]
          end
          for i = 1, leftover.n do
            k = k + 1
            out[k] = leftover[i]
          end
          return { e2[1], out }
        end
      )
    end)
  end)
end

--- When the sink fails with an error, runs `f(error)` on the rest of the
--- upstream. Elements already pulled aren't replayed (Sink.ts 2561).
---@param sink leffect.Sink
---@param f fun(err: any): leffect.Sink
---@return leffect.Sink
function Sink.orElse(sink, f)
  checkSink(sink, "Sink.orElse")
  checkFunction(f, "Sink.orElse")
  return make(function(upstream, scope)
    local state = { done = false }
    return Effect.catchAll(sink.transform(watched(upstream, state), scope), function(err)
      return f(err).transform(
        suspend(function()
          if state.done then
            return Cause.done()
          end
          return upstream
        end),
        scope
      )
    end)
  end)
end

--- When the sink fails with an error, ends with `f(error)`'s value. v4 names
--- it `catch` (decision 169).
---@param sink leffect.Sink
---@param f fun(err: any): leffect.Effect
---@return leffect.Sink
function Sink.catchAll(sink, f)
  checkSink(sink, "Sink.catchAll")
  checkFunction(f, "Sink.catchAll")
  return transformEffect(sink, function(effect)
    return Effect.catchAll(effect, function(err)
      return map(f(err), function(a2)
        return { a2 }
      end)
    end)
  end)
end

--- When the sink fails with any cause, ends with `f(cause)`'s value. A cause
--- that holds a stream error passes through (Sink.ts 2636).
---@param sink leffect.Sink
---@param f fun(cause: leffect.Cause): leffect.Effect
---@return leffect.Sink
function Sink.catchCause(sink, f)
  checkSink(sink, "Sink.catchCause")
  checkFunction(f, "Sink.catchCause")
  return transformEffect(sink, function(effect)
    return core.catchCause(effect, function(cause)
      if Channel.hasUpstreamFailure(cause) then
        return exitFailCause(cause)
      end
      return map(f(cause), function(a2)
        return { a2 }
      end)
    end)
  end)
end

--- Runs `f(exit)` when the sink ends, with its exit: the value without the
--- leftover. For a stream error, `f` gets an interrupt exit, as in v4
--- (Sink.ts 2746).
---@param sink leffect.Sink
---@param f fun(exit: leffect.Exit): leffect.Effect?
---@return leffect.Sink
function Sink.onExit(sink, f)
  checkSink(sink, "Sink.onExit")
  checkFunction(f, "Sink.onExit")
  return transformEffect(sink, function(effect)
    return core.onExit(effect, function(exit)
      if exit._op == OP_FAILURE then
        if Channel.hasUpstreamFailure(exit.cause) then
          return f(exitFailCause(Cause.interrupt()))
        end
        return f(exit)
      end
      return f(exitSucceed(exit.value[1]))
    end)
  end)
end

--- Runs `effect` when the sink ends.
---@param sink leffect.Sink
---@param effect leffect.Effect
---@return leffect.Sink
function Sink.ensuring(sink, effect)
  checkSink(sink, "Sink.ensuring")
  checkEffect(effect, "Sink.ensuring")
  return Sink.onExit(sink, function()
    return effect
  end)
end

-- Sink extras: folding whole chunks (§107.8) ----------------------------------

--- Folds whole chunks with `f(state, chunk)`, an effect, from `initial()`,
--- and stops after the chunk that makes `contFn(state)` false. That chunk is
--- used whole: there is no leftover. `contFn` isn't checked on the initial
--- state (Sink.ts 830).
---@param initial fun(): any
---@param contFn fun(state: any): boolean
---@param f fun(state: any, chunk: table): leffect.Effect
---@return leffect.Sink
function Sink.foldArray(initial, contFn, f)
  checkFunction(initial, "Sink.foldArray")
  checkFunction(contFn, "Sink.foldArray")
  checkFunction(f, "Sink.foldArray")
  return make(function(upstream)
    local state = initial()
    local loop
    loop = flatMap(upstream, function(chunk)
      return flatMap(f(state, chunk), function(s)
        state = s
        if contFn(state) then
          return loop
        end
        return exitSucceed({ state })
      end)
    end)
    return catchDone(loop, function()
      return exitSucceed({ state })
    end)
  end)
end

--- Folds whole chunks with a plain `f(state, chunk)` to the end (Sink.ts
--- 1744).
---@param initial fun(): any
---@param f fun(state: any, chunk: table): any
---@return leffect.Sink
function Sink.reduceArray(initial, f)
  checkFunction(initial, "Sink.reduceArray")
  checkFunction(f, "Sink.reduceArray")
  return reduceArray(initial, f)
end

--- Folds whole chunks with a plain `f(state, chunk)` while
--- `predicate(state)` is true. It is checked on the initial state first. The
--- chunk that stops it is used whole: there is no leftover (Sink.ts 1665).
---@param initial fun(): any
---@param predicate fun(state: any): boolean
---@param f fun(state: any, chunk: table): any
---@return leffect.Sink
function Sink.reduceWhileArray(initial, predicate, f)
  checkFunction(initial, "Sink.reduceWhileArray")
  checkFunction(predicate, "Sink.reduceWhileArray")
  checkFunction(f, "Sink.reduceWhileArray")
  return make(function(upstream)
    local state = initial()
    if not predicate(state) then
      return exitSucceed({ state })
    end
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          state = f(state, chunk)
          if not predicate(state) then
            return Cause.done()
          end
          return exitVoid
        end),
        true
      ),
      function()
        return exitSucceed({ state })
      end
    )
  end)
end

--- `reduceWhileArray` with an effectful `f` (Sink.ts 1696).
---@param initial fun(): any
---@param predicate fun(state: any): boolean
---@param f fun(state: any, chunk: table): leffect.Effect
---@return leffect.Sink
function Sink.reduceWhileArrayEffect(initial, predicate, f)
  checkFunction(initial, "Sink.reduceWhileArrayEffect")
  checkFunction(predicate, "Sink.reduceWhileArrayEffect")
  checkFunction(f, "Sink.reduceWhileArrayEffect")
  return make(function(upstream)
    local state = initial()
    if not predicate(state) then
      return exitSucceed({ state })
    end
    local function step(s)
      state = s
      if not predicate(state) then
        return Cause.done()
      end
      return exitVoid
    end
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          return flatMap(f(state, chunk), step)
        end),
        true
      ),
      function()
        return exitSucceed({ state })
      end
    )
  end)
end

-- Sink extras: finding and taking (§107.8) ------------------------------------

--- `some` of the first element whose `predicate(element)`, an effect,
--- succeeds with true, or `none`. The predicates run in order; the rest of
--- the chunk is the leftover (Sink.ts 1911).
---@param predicate fun(element: any): leffect.Effect
---@return leffect.Sink
function Sink.findEffect(predicate)
  checkFunction(predicate, "Sink.findEffect")
  return reduceWhileEffect(noneThunk, isNone, function(acc, element)
    return map(predicate(element), function(found)
      if found then
        return Option.some(element)
      end
      return acc
    end)
  end)
end

---@param out table
---@param value any
local function append(out, value)
  local k = out.n + 1
  out[k] = value
  out.n = k
end

--- A list of the success values of `filter(element)`, a Result, up to its
--- first failure. That element is dropped; the rest of its chunk is the
--- leftover (Sink.ts 2045).
---@param filter fun(element: any): leffect.Result
---@return leffect.Sink
function Sink.takeWhileFilter(filter)
  checkFunction(filter, "Sink.takeWhileFilter")
  return make(function(upstream)
    local out = { n = 0 }
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          for i = 1, chunk.n do
            local result = filter(chunk[i])
            if result._tag == "Failure" then
              return Cause.done({ out, rest(chunk, i + 1) })
            end
            append(out, result.success)
          end
          return exitVoid
        end),
        true
      ),
      function(e)
        return exitSucceed(e or { out })
      end
    )
  end)
end

local function noop() end

--- Internal: runs `test(element)`, an effect, on each element in order, then
--- `keep(out, element, value)` with its value, which appends to the list
--- `out` and returns true to stop. Ends with `out` and the rest of the chunk
--- that stopped it (Sink.ts 2082).
---@param test fun(element: any): leffect.Effect
---@param keep fun(out: table, element: any, value: any): boolean
---@return leffect.Sink
local function takeEffect(test, keep)
  return make(function(upstream)
    local out, leftover = { n = 0 }, nil
    return catchDone(
      forever(
        flatMap(upstream, function(chunk)
          local i, n = 0, chunk.n
          return EffectExtra.whileLoop(function()
            return i < n
          end, function()
            i = i + 1
            local element = chunk[i]
            return flatMap(test(element), function(value)
              if keep(out, element, value) then
                leftover = rest(chunk, i + 1)
                return Cause.done()
              end
              return exitVoid
            end)
          end, noop)
        end),
        true
      ),
      function()
        return exitSucceed({ out, leftover })
      end
    )
  end)
end

--- `takeWhileFilter` with a filter that returns an effect of a Result
--- (Sink.ts 2146).
---@param filter fun(element: any): leffect.Effect
---@return leffect.Sink
function Sink.takeWhileFilterEffect(filter)
  checkFunction(filter, "Sink.takeWhileFilterEffect")
  return takeEffect(filter, function(out, _, result)
    if result._tag == "Failure" then
      return true
    end
    append(out, result.success)
    return false
  end)
end

--- `takeWhile` with `predicate(element)` an effect of a boolean. The element
--- that fails it is dropped; the rest of its chunk is the leftover (Sink.ts
--- 2082).
---@param predicate fun(element: any): leffect.Effect
---@return leffect.Sink
function Sink.takeWhileEffect(predicate)
  checkFunction(predicate, "Sink.takeWhileEffect")
  return takeEffect(predicate, function(out, element, pass)
    if not pass then
      return true
    end
    append(out, element)
    return false
  end)
end

--- `takeUntil` with `predicate(element)` an effect of a boolean: a list of
--- the elements up to and including the first match; the rest of the chunk
--- is the leftover (Sink.ts 2216).
---@param predicate fun(element: any): leffect.Effect
---@return leffect.Sink
function Sink.takeUntilEffect(predicate)
  checkFunction(predicate, "Sink.takeUntilEffect")
  return takeEffect(predicate, function(out, element, match)
    append(out, element)
    return match and true or false
  end)
end

-- Sink extras: whole chunks (§107.8) ------------------------------------------

--- Runs `f(chunk)`, an effect, on each chunk in order, and ends with nil at
--- the end. The first failure of `f` fails the sink (Sink.ts 2296).
---@param f fun(chunk: table): leffect.Effect
---@return leffect.Sink
function Sink.forEachArray(f)
  checkFunction(f, "Sink.forEachArray")
  return forEachArray(f)
end

---@param more any
---@return leffect.Effect
local function voidOrDone(more)
  if more then
    return exitVoid
  end
  return Cause.done()
end

--- Runs `f(chunk)`, an effect, on each chunk until it succeeds with false.
--- That chunk is used whole: there is no leftover (Sink.ts 2343).
---@param f fun(chunk: table): leffect.Effect
---@return leffect.Sink
function Sink.forEachWhileArray(f)
  checkFunction(f, "Sink.forEachWhileArray")
  return make(function(upstream)
    return catchDone(forever(flatMap(flatMap(upstream, f), voidOrDone), true), function()
      return endVoid
    end)
  end)
end

--- Maps each chunk with `f` before the sink sees it. `f` returns a chunk;
--- the leftover holds its values (Sink.ts 1116).
---@param sink leffect.Sink
---@param f fun(chunk: table): table
---@return leffect.Sink
function Sink.mapInputArray(sink, f)
  checkSink(sink, "Sink.mapInputArray")
  checkFunction(f, "Sink.mapInputArray")
  return make(function(upstream, scope)
    return sink.transform(map(upstream, f), scope)
  end)
end

--- Maps each chunk with `f`, an effect of a chunk, before the sink sees it.
--- Its failure fails the sink (Sink.ts 1156).
---@param sink leffect.Sink
---@param f fun(chunk: table): leffect.Effect
---@return leffect.Sink
function Sink.mapInputArrayEffect(sink, f)
  checkSink(sink, "Sink.mapInputArrayEffect")
  checkFunction(f, "Sink.mapInputArrayEffect")
  return make(function(upstream, scope)
    return sink.transform(flatMap(upstream, f), scope)
  end)
end

-- Sink extras: ends (§107.8) --------------------------------------------------

--- Maps the whole end `{ value, leftover }` with `f`, which returns an end
--- (Sink.ts 1205).
---@param sink leffect.Sink
---@param f fun(e: table): table
---@return leffect.Sink
function Sink.mapEnd(sink, f)
  checkSink(sink, "Sink.mapEnd")
  checkFunction(f, "Sink.mapEnd")
  return mapEnd(sink, f)
end

--- Maps the whole end with `f`, an effect of an end. Its failure fails the
--- sink (Sink.ts 1261).
---@param sink leffect.Sink
---@param f fun(e: table): leffect.Effect
---@return leffect.Sink
function Sink.mapEffectEnd(sink, f)
  checkSink(sink, "Sink.mapEffectEnd")
  checkFunction(f, "Sink.mapEffectEnd")
  return transformEffect(sink, function(effect)
    return flatMap(effect, f)
  end)
end

--- Maps each element of the leftover with `f`. No leftover stays none
--- (Sink.ts 1403).
---@param sink leffect.Sink
---@param f fun(a: any): any
---@return leffect.Sink
function Sink.mapLeftover(sink, f)
  checkSink(sink, "Sink.mapLeftover")
  checkFunction(f, "Sink.mapLeftover")
  return mapEnd(sink, function(e)
    local leftover = e[2]
    if not leftover then
      return { e[1] }
    end
    local n = leftover.n or #leftover
    local out = { n = n }
    for i = 1, n do
      out[i] = f(leftover[i])
    end
    return { e[1], out }
  end)
end

---@param sink leffect.Sink
---@param summary leffect.Effect
---@param f fun(start: any, finish: any): any
---@return leffect.Sink
local function summarized(sink, summary, f)
  return make(function(upstream, scope)
    return flatMap(summary, function(start)
      return flatMap(sink.transform(upstream, scope), function(e)
        return map(summary, function(finish)
          return { { e[1], f(start, finish) }, e[2] }
        end)
      end)
    end)
  end)
end

--- Runs `summary`, an effect, before the sink and again after it, and ends
--- with `{ value, f(before, after) }`. The leftover stays. A failure of
--- either run of `summary` fails the sink (Sink.ts 2391).
---@param sink leffect.Sink
---@param summary leffect.Effect
---@param f fun(start: any, finish: any): any
---@return leffect.Sink
function Sink.summarized(sink, summary, f)
  checkSink(sink, "Sink.summarized")
  checkEffect(summary, "Sink.summarized")
  checkFunction(f, "Sink.summarized")
  return summarized(sink, summary, f)
end

local function elapsed(start, finish)
  return Duration.nanos(finish - start)
end

---@param sink leffect.Sink
---@return leffect.Sink
local function withDuration(sink)
  return summarized(sink, Clock.monotonicTimeNanos, elapsed)
end

--- Ends with `{ value, duration }`: the time from before the first pull to
--- the end, on the Clock's monotonic clock, as a Duration. The leftover
--- stays (Sink.ts 2431).
---@param sink leffect.Sink
---@return leffect.Sink
function Sink.withDuration(sink)
  checkSink(sink, "Sink.withDuration")
  return withDuration(sink)
end

--- Drains, and ends with the time it took, as a Duration (Sink.ts 2443).
Sink.timed = mapEnd(withDuration(Sink.drain), function(e)
  return { e[1][2], e[2] }
end)

-- Sink extras: queues, effects and services (§107.8) --------------------------

--- Offers each chunk to the queue, and ends the queue with Done at the end
--- (v4's `endUnsafe`). A failure of the stream leaves it open (Sink.ts 531).
---@param queue leffect.Queue
---@return leffect.Sink
function Sink.fromQueue(queue)
  if not Queue.isQueue(queue) then
    error("Sink.fromQueue: expected a Queue, got " .. describe(queue), 2)
  end
  local function offerAll(chunk)
    return Queue.offerAll(queue, chunk)
  end
  return make(function(upstream)
    return catchDone(forever(flatMap(upstream, offerAll), true), function()
      Queue.finishUnsafe(queue)
      return endVoid
    end)
  end)
end

--- Publishes each chunk's elements to the PubSub, which stays open at the
--- end (Sink.ts 556).
---@param pubsub leffect.PubSub
---@return leffect.Sink
function Sink.fromPubSub(pubsub)
  if not PubSub.isPubSub(pubsub) then
    error("Sink.fromPubSub: expected a PubSub, got " .. describe(pubsub), 2)
  end
  return forEachArray(function(chunk)
    return PubSub.publishAll(pubsub, chunk)
  end)
end

--- Ends with the end `{ value, leftover }` that the effect succeeds with,
--- without pulling (Sink.ts 499).
---@param effect leffect.Effect An effect of an end.
---@return leffect.Sink
function Sink.fromEffectEnd(effect)
  checkEffect(effect, "Sink.fromEffectEnd")
  return fromEffectEnd(effect)
end

-- leffect.stream requires this module, so it is required on first use.
local Stream

local function wrap(a)
  return { a }
end

--- `f(stream)` returns an effect: the sink runs it on its upstream as a
--- stream, with the run's scope as `Scope`, and ends with its value. The
--- unused rest of a chunk is lost, as in v4 (Sink.ts 366).
---@param f fun(stream: leffect.Stream): leffect.Effect
---@return leffect.Sink
function Sink.make(f)
  checkFunction(f, "Sink.make")
  return make(function(upstream, scope)
    Stream = Stream or require("leffect.stream")
    local effect = f(Stream.fromPull(exitSucceed(upstream)))
    if not core.isEffect(effect) then
      error("Sink.make: f must return an effect, got " .. describe(effect), 0)
    end
    return Scope.provide(map(effect, wrap), scope)
  end)
end

--- Provides the context to the sink's effect, and so to the stream's pulls
--- under `Stream.run`, as in v4 (Sink.ts 2457).
---@param sink leffect.Sink
---@param context leffect.Context
---@return leffect.Sink
function Sink.provideContext(sink, context)
  checkSink(sink, "Sink.provideContext")
  if not Context.isContext(context) then
    error("Sink.provideContext: expected a Context, got " .. describe(context), 2)
  end
  return transformEffect(sink, function(effect)
    return Effect.provideContext(effect, context)
  end)
end

--- Provides `service` under `key` to the sink's effect, and so to the
--- stream's pulls under `Stream.run`, as in v4 (Sink.ts 2506).
---@param sink leffect.Sink
---@param key leffect.Context.Key
---@param service any
---@return leffect.Sink
function Sink.provideService(sink, key, service)
  checkSink(sink, "Sink.provideService")
  if not Context.isKey(key) then
    error("Sink.provideService: expected a key, got " .. describe(key), 2)
  end
  return transformEffect(sink, function(effect)
    return Effect.provideService(effect, key, service)
  end)
end

-- Methods ---------------------------------------------------------------------

for _, name in ipairs({
  "map",
  "as",
  "mapEffect",
  "mapError",
  "mapInput",
  "mapInputEffect",
  "ignoreLeftover",
  "flatMap",
  "orElse",
  "catchAll",
  "catchCause",
  "onExit",
  "ensuring",
  "mapInputArray",
  "mapInputArrayEffect",
  "mapEnd",
  "mapEffectEnd",
  "mapLeftover",
  "summarized",
  "withDuration",
  "provideContext",
  "provideService",
}) do
  methods[name] = Sink[name]
end

return Sink
