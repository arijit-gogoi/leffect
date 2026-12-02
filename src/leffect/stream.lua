--- Stream: values that arrive over time, in chunks (specifications/99-stream.md
--- §99, 4.1.5's `Stream` module).
---
--- ```lua
--- local Stream = leffect.Stream
--- local doubled = Stream.make(1, 2, 3):map(function(n) return n * 2 end)
--- Effect.runSync(doubled:runCollect()) --> { 2, 4, 6, n = 3 }
--- ```
---
--- A stream is data: nothing runs until a runner runs it. A runner opens a
--- scope, builds a pull from the stream, and runs the pull until the stream
--- ends or fails, or until the runner has what it needs; then it closes the
--- scope, which releases what the stream acquired. Values travel in chunks:
--- lists of one or more values, with a field `n`.

local Cause = require("leffect.cause")
local Channel = require("leffect.channel")
local Effect = require("leffect.effect")
local EffectExtra = require("leffect.effectextra")
local Option = require("leffect.option")
local PubSub = require("leffect.pubsub")
local Queue = require("leffect.queue")
local Sink = require("leffect.sink")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, select, setmetatable, type =
  error, getmetatable, select, setmetatable, type
local concat = table.concat

local exitSucceed = core.exitSucceed
local flatMap, map, suspend = core.flatMap, core.map, core.suspend
local whileLoop = EffectExtra.whileLoop
local normalize, normalizeNonEmpty = Channel.normalize, Channel.normalizeNonEmpty
local describe = runtime.describe

local Stream = {}

local methods = {}

local StreamMT = { __index = methods, __name = "leffect.Stream" }

---A stream: values that arrive over time, in chunks. Each operator and runner
---is also a method, with the stream first.
---@class leffect.Stream
---@field channel leffect.Channel
---@field run fun(self: leffect.Stream, sink: leffect.Sink): leffect.Effect
---@field runCollect fun(self: leffect.Stream): leffect.Effect
---@field runCount fun(self: leffect.Stream): leffect.Effect
---@field runSum fun(self: leffect.Stream): leffect.Effect
---@field runFold fun(self: leffect.Stream, initial: fun(): any, f: fun(state: any, a: any): any): leffect.Effect
---@field runFoldEffect fun(self: leffect.Stream, initial: fun(): any, f: function): leffect.Effect
---@field runHead fun(self: leffect.Stream): leffect.Effect
---@field runLast fun(self: leffect.Stream): leffect.Effect
---@field runForEach fun(self: leffect.Stream, f: fun(a: any): leffect.Effect): leffect.Effect
---@field runForEachArray fun(self: leffect.Stream, f: fun(chunk: table): leffect.Effect): leffect.Effect
---@field runForEachWhile fun(self: leffect.Stream, f: fun(a: any): leffect.Effect): leffect.Effect
---@field runDrain fun(self: leffect.Stream): leffect.Effect
---@field mkString fun(self: leffect.Stream): leffect.Effect
---@field toPull fun(self: leffect.Stream): leffect.Effect
---@field scoped fun(self: leffect.Stream): leffect.Stream
---@field when fun(self: leffect.Stream, test: leffect.Effect): leffect.Stream
---@field transformPull fun(self: leffect.Stream, f: function): leffect.Stream
---@field transformPullBracket fun(self: leffect.Stream, f: function): leffect.Stream
---@field map fun(self: leffect.Stream, f: fun(a: any, i: integer): any): leffect.Stream
---@field mapArray fun(self: leffect.Stream, f: fun(chunk: table, i: integer): table): leffect.Stream
---@field take fun(self: leffect.Stream, n: number): leffect.Stream
---@field takeUntil fun(self: leffect.Stream, predicate: function, options: table?): leffect.Stream
---@field onExit fun(self: leffect.Stream, f: fun(exit: leffect.Exit): leffect.Effect?): leffect.Stream
---@field onError fun(self: leffect.Stream, f: fun(cause: leffect.Cause): leffect.Effect?): leffect.Stream
---@field ensuring fun(self: leffect.Stream, effect: leffect.Effect): leffect.Stream

--- The default chunk size of `range` and `fromIteratorSucceed` (Channel.ts
--- 473).
Stream.DefaultChunkSize = Channel.DefaultChunkSize

-- Checks ----------------------------------------------------------------------

---@param value any
---@param name string
local function checkStream(value, name)
  if getmetatable(value) ~= StreamMT then
    error(name .. ": expected a stream, got " .. describe(value), 3)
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

---@param value any
---@param name string
local function checkList(value, name)
  if type(value) ~= "table" then
    error(name .. ": expected a list, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkNumber(value, name)
  if type(value) ~= "number" then
    error(name .. ": expected a number, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkOptions(value, name)
  if value ~= nil and type(value) ~= "table" then
    error(name .. ": expected an options table, got " .. describe(value), 3)
  end
end

-- Chunks ----------------------------------------------------------------------

--- The length of a list from the caller: `n`, or `#`.
---@param list table
---@return integer
local function lengthOf(list)
  local n = list.n
  if type(n) == "number" then
    return n
  end
  return #list
end

--- A list from the caller as a chunk: the list itself when it has `n`, as v4
--- shares its array; otherwise a copy with `n`. The caller's list is never
--- changed.
---@param list table
---@return table chunk
---@return integer n
local function asChunk(list)
  local n = list.n
  if type(n) == "number" then
    return list, n
  end
  n = #list
  local chunk = { n = n }
  for i = 1, n do
    chunk[i] = list[i]
  end
  return chunk, n
end

---@param a any
---@return table
local function singleton(a)
  return { a, n = 1 }
end

-- The model -------------------------------------------------------------------

---@param channel leffect.Channel
---@return leffect.Stream
local function fromChannel(channel)
  return setmetatable({ channel = channel }, StreamMT)
end

Stream._fromChannel = fromChannel

--- Whether `value` is a stream.
---@param value any
---@return boolean
function Stream.isStream(value)
  return getmetatable(value) == StreamMT
end

-- Sources: values (§101.1) ----------------------------------------------------

--- Ends at the first pull.
---@type leffect.Stream
Stream.empty = fromChannel(Channel.empty)

--- Never emits and never ends.
---@type leffect.Stream
Stream.never = fromChannel(Channel.never)

---@param list table
---@param name string
---@return leffect.Stream
local function fromArray(list, name)
  checkList(list, name)
  local chunk, n = asChunk(list)
  if n == 0 then
    return Stream.empty
  end
  return fromChannel(Channel.succeed(chunk))
end

--- Emits the arguments, nil ones included, as one chunk, then ends (Stream.ts
--- 784). `make()` is empty.
---@param ... any
---@return leffect.Stream
function Stream.make(...)
  return fromArray({ n = select("#", ...), ... }, "Stream.make")
end

--- Emits `a`, then ends.
---@param a any
---@return leffect.Stream
function Stream.succeed(a)
  return fromChannel(Channel.succeed(singleton(a)))
end

--- Emits `f()`, called at the first pull of each run.
---@param f fun(): any
---@return leffect.Stream
function Stream.sync(f)
  checkFunction(f, "Stream.sync")
  return fromChannel(Channel.fromEffect(core.sync(function()
    return singleton(f())
  end)))
end

--- Fails with `e`.
---@param e any
---@return leffect.Stream
function Stream.fail(e)
  return fromChannel(Channel.failCause(Cause.fail(e)))
end

--- Fails with `f()`.
---@param f fun(): any
---@return leffect.Stream
function Stream.failSync(f)
  checkFunction(f, "Stream.failSync")
  return fromChannel(Channel.fromPull(EffectExtra.failSync(f)))
end

--- Fails with the cause.
---@param cause leffect.Cause
---@return leffect.Stream
function Stream.failCause(cause)
  if not Cause.isCause(cause) then
    error("Stream.failCause: expected a Cause, got " .. describe(cause), 2)
  end
  return fromChannel(Channel.failCause(cause))
end

--- Fails with the cause `f()`.
---@param f fun(): leffect.Cause
---@return leffect.Stream
function Stream.failCauseSync(f)
  checkFunction(f, "Stream.failCauseSync")
  return fromChannel(Channel.fromPull(EffectExtra.failCauseSync(f)))
end

--- Dies with the defect.
---@param defect any
---@return leffect.Stream
function Stream.die(defect)
  return fromChannel(Channel.failCause(Cause.die(defect)))
end

--- Calls `f` when the stream is built, on each run, and runs the stream it
--- returns.
---@param f fun(): leffect.Stream
---@return leffect.Stream
function Stream.suspend(f)
  checkFunction(f, "Stream.suspend")
  return fromChannel(Channel.suspend(function()
    local stream = f()
    if getmetatable(stream) ~= StreamMT then
      error(
        "Stream.suspend: expected a function that returns a stream, got " .. describe(stream),
        0
      )
    end
    return stream.channel
  end))
end

--- Emits the list's elements: the whole list as one chunk, or with
--- `options.chunkSize`, chunks of `normalizeNonEmpty(chunkSize)` (Stream.ts
--- 999). The length is `n`, or `#`.
---@param list table
---@param options { chunkSize: number? }?
---@return leffect.Stream
function Stream.fromIterable(list, options)
  checkList(list, "Stream.fromIterable")
  checkOptions(options, "Stream.fromIterable")
  local chunkSize = options and options.chunkSize
  if chunkSize == nil then
    return fromArray(list, "Stream.fromIterable")
  end
  local size = normalizeNonEmpty(chunkSize)
  return fromChannel(Channel.fromPull(core.sync(function()
    local index, n = 0, lengthOf(list)
    return suspend(function()
      if index >= n then
        return Cause.done()
      end
      local count = n - index
      if count > size then
        count = size
      end
      local chunk = { n = count }
      for i = 1, count do
        chunk[i] = list[index + i]
      end
      index = index + count
      return exitSucceed(chunk)
    end)
  end)))
end

--- One chunk of the whole list; an empty list gives the empty stream
--- (Stream.ts 1100).
---@param list table
---@return leffect.Stream
function Stream.fromArray(list)
  return fromArray(list, "Stream.fromArray")
end

--- Each non-empty list argument is a chunk; empty ones are skipped (Stream.ts
--- 1154).
---@param ... table
---@return leffect.Stream
function Stream.fromArrays(...)
  local lists, count = {}, 0
  for i = 1, select("#", ...) do
    local list = select(i, ...)
    checkList(list, "Stream.fromArrays")
    local chunk, n = asChunk(list)
    if n > 0 then
      count = count + 1
      lists[count] = chunk
    end
  end
  return fromChannel(Channel.fromArray(lists, count))
end

--- Reads the generic-for iterator `f, s, var`: each value is `f(s, var)`'s
--- first result, which becomes the next `var`, until it is nil. Up to
--- `maxChunkSize` values per pull, 4096 by default. All runs share the
--- iterator, as v4's share theirs; once it has ended, it isn't called again
--- (Stream.ts 967).
---@param f function
---@param s any
---@param var any
---@param maxChunkSize number?
---@return leffect.Stream
function Stream.fromIteratorSucceed(f, s, var, maxChunkSize)
  checkFunction(f, "Stream.fromIteratorSucceed")
  local size = Channel.DefaultChunkSize
  if maxChunkSize ~= nil then
    size = normalizeNonEmpty(maxChunkSize)
  end
  local control, finished = var, false
  return fromChannel(Channel.fromPull(core.sync(function()
    local done = false
    return suspend(function()
      if done or finished then
        return Cause.done()
      end
      local chunk, count = {}, 0
      while count < size do
        local value = f(s, control)
        if value == nil then
          finished = true
          if count == 0 then
            return Cause.done()
          end
          done = true
          break
        end
        control = value
        count = count + 1
        chunk[count] = value
      end
      chunk.n = count
      return exitSucceed(chunk)
    end)
  end)))
end

--- v4's `Arr.range(a, b)`: `a`, `a + 1`, ... while `a + i <= b`, with at least
--- `a`.
---@param a number
---@param b number
---@return table
local function rangeChunk(a, b)
  if a > b or a ~= a or b ~= b then
    return { a, n = 1 }
  end
  local count = normalizeNonEmpty(b - a + 1)
  local chunk = { n = count }
  for i = 1, count do
    chunk[i] = a + (i - 1)
  end
  return chunk
end

--- Emits `min`, `min + 1`, ..., up to `max`, inclusive, in chunks of
--- `chunkSize`, 4096 by default. `min > max` is empty (Stream.ts 1647).
---@param min number
---@param max number
---@param chunkSize number?
---@return leffect.Stream
function Stream.range(min, max, chunkSize)
  checkNumber(min, "Stream.range")
  checkNumber(max, "Stream.range")
  if min > max then
    return Stream.empty
  end
  local size = Channel.DefaultChunkSize
  if chunkSize ~= nil then
    size = normalizeNonEmpty(chunkSize)
  end
  return fromChannel(Channel.fromPull(core.sync(function()
    local start, done = min, false
    return suspend(function()
      if done then
        return Cause.done()
      end
      local remaining = max - start + 1
      if remaining > size then
        local chunk = rangeChunk(start, start + size - 1)
        start = start + size
        return exitSucceed(chunk)
      end
      done = true
      return exitSucceed(rangeChunk(start, start + remaining - 1))
    end)
  end)))
end

--- Each pull runs `f(s)`, an effect. A success with a list `{ a, s2 }` emits
--- `a` and goes on from `s2`; a success with nil ends the stream (Stream.ts
--- 1527).
---@param s any
---@param f fun(s: any): leffect.Effect
---@return leffect.Stream
function Stream.unfold(s, f)
  checkFunction(f, "Stream.unfold")
  return fromChannel(Channel.fromPull(core.sync(function()
    local state = s
    return flatMap(
      suspend(function()
        return f(state)
      end),
      function(pair)
        if pair == nil then
          return Cause.done()
        end
        state = pair[2]
        return exitSucceed(singleton(pair[1]))
      end
    )
  end)))
end

--- Emits `a`, `next(a)`, `next(next(a))`, ... forever. `next(a)` runs before
--- `a` is emitted, as in v4 (Stream.ts 1618).
---@param a any
---@param next fun(a: any): any
---@return leffect.Stream
function Stream.iterate(a, next)
  checkFunction(next, "Stream.iterate")
  return Stream.unfold(a, function(value)
    return exitSucceed({ value, next(value) })
  end)
end

--- Each pull runs `f(s)`, an effect that succeeds with `{ values, next }`: a
--- list, and an Option of the next state. A non-empty list is emitted; an
--- empty one is skipped. `none` ends the stream after its page (Stream.ts
--- 1573).
---@param s any
---@param f fun(s: any): leffect.Effect
---@return leffect.Stream
function Stream.paginate(s, f)
  checkFunction(f, "Stream.paginate")
  return fromChannel(Channel.fromPull(core.sync(function()
    local state, done = s, false
    local loop
    loop = suspend(function()
      if done then
        return Cause.done()
      end
      return flatMap(f(state), function(page)
        local values, nextState = page[1], page[2]
        if nextState._tag == "None" then
          done = true
        else
          state = nextState.value
        end
        local chunk, n = asChunk(values)
        if n == 0 then
          return loop
        end
        return exitSucceed(chunk)
      end)
    end)
    return loop
  end)))
end

-- Sources: effects (§101.2) ---------------------------------------------------

--- Emits the effect's value, as a singleton, then ends.
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.fromEffect(effect)
  checkEffect(effect, "Stream.fromEffect")
  return fromChannel(Channel.fromEffect(map(effect, singleton)))
end

local function done()
  return Cause.done()
end

--- Runs the effect and ends without emitting.
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.fromEffectDrain(effect)
  checkEffect(effect, "Stream.fromEffectDrain")
  return fromChannel(Channel.fromPull(exitSucceed(flatMap(effect, done))))
end

--- Runs the effect at each pull and emits its value, as a singleton, forever.
--- An effect that fails with Done ends the stream.
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.fromEffectRepeat(effect)
  checkEffect(effect, "Stream.fromEffectRepeat")
  return fromChannel(Channel.fromPull(exitSucceed(map(effect, singleton))))
end

---@param effect leffect.Effect An effect of a stream.
---@param name string
---@return leffect.Stream
local function unwrap(effect, name)
  return fromChannel(Channel.unwrap(map(effect, function(stream)
    if getmetatable(stream) ~= StreamMT then
      error(name .. ": expected an effect of a stream, got " .. describe(stream), 0)
    end
    return stream.channel
  end)))
end

--- Runs the effect at the first pull, with the run's scope as `Scope`, and
--- goes on with the stream it succeeds with (Stream.ts 1715).
---@param effect leffect.Effect An effect of a stream.
---@return leffect.Stream
function Stream.unwrap(effect)
  checkEffect(effect, "Stream.unwrap")
  return unwrap(effect, "Stream.unwrap")
end

--- Runs the effect and emits the list it succeeds with, as `fromIterable`
--- does.
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.fromIterableEffect(effect)
  checkEffect(effect, "Stream.fromIterableEffect")
  return unwrap(
    map(effect, function(list)
      return Stream.fromIterable(list)
    end),
    "Stream.fromIterableEffect"
  )
end

--- Runs the effect and emits its list as one chunk. An empty list, or a
--- failure with Done, ends the stream.
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.fromArrayEffect(effect)
  checkEffect(effect, "Stream.fromArrayEffect")
  return unwrap(
    map(effect, function(list)
      return fromArray(list, "Stream.fromArrayEffect")
    end),
    "Stream.fromArrayEffect"
  )
end

--- Gives the stream a scope of its own, closed as soon as it ends or fails
--- (Stream.ts 1749).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.scoped(stream)
  checkStream(stream, "Stream.scoped")
  return fromChannel(Channel.scoped(stream.channel))
end

--- Emits the service under `key`. A missing service is a defect.
---@param key leffect.Context.Key
---@return leffect.Stream
function Stream.service(key)
  return Stream.fromEffect(Effect.service(key))
end

--- Emits `some` of the service under `key`, or `none`.
---@param key leffect.Context.Key
---@return leffect.Stream
function Stream.serviceOption(key)
  return Stream.fromEffect(Effect.serviceOption(key))
end

--- Runs `test`, an effect of a boolean, at the first pull, and runs the
--- stream if it is true, else ends (Stream.ts 7177).
---@param stream leffect.Stream
---@param test leffect.Effect
---@return leffect.Stream
function Stream.when(stream, test)
  checkStream(stream, "Stream.when")
  checkEffect(test, "Stream.when")
  return unwrap(
    map(test, function(pass)
      if pass then
        return stream
      end
      return Stream.empty
    end),
    "Stream.when"
  )
end

-- Sources: pulls (§101.3) -----------------------------------------------------

--- The effect runs when the stream is built, on each run, and succeeds with a
--- pull of chunks (Stream.ts 581). The chunks must not be empty.
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.fromPull(effect)
  checkEffect(effect, "Stream.fromPull")
  return fromChannel(Channel.fromPull(effect))
end

--- Builds the stream's pull in the run's scope, then `f(pull, scope)`, an
--- effect, builds the new pull (Stream.ts 604).
---@param stream leffect.Stream
---@param f fun(pull: leffect.Effect, scope: leffect.Scope): leffect.Effect
---@return leffect.Stream
function Stream.transformPull(stream, f)
  checkStream(stream, "Stream.transformPull")
  checkFunction(f, "Stream.transformPull")
  local channel = stream.channel
  return fromChannel(Channel.fromTransform(function(_, scope)
    return flatMap(Channel.toPullScoped(channel, scope), function(pull)
      return f(pull, scope)
    end)
  end))
end

--- `transformPull`, with `f(pull, scope, forkedScope)`. `forkedScope` closes
--- as soon as the new pull ends or fails (Stream.ts 651).
---@param stream leffect.Stream
---@param f fun(pull: leffect.Effect, scope: leffect.Scope, forkedScope: leffect.Scope): leffect.Effect
---@return leffect.Stream
function Stream.transformPullBracket(stream, f)
  checkStream(stream, "Stream.transformPullBracket")
  checkFunction(f, "Stream.transformPullBracket")
  local channel = stream.channel
  return fromChannel(Channel.fromTransformBracket(function(_, scope, forked)
    return flatMap(Channel.toPullScoped(channel, scope), function(pull)
      return f(pull, scope, forked)
    end)
  end))
end

-- Sources: callbacks, queues and pubsubs (§101.4) -----------------------------

--- Connects a callback API (Stream.ts 725). At the first pull it makes a
--- queue with `options.bufferSize` as its capacity, unbounded by default, and
--- `options.strategy`, and forks `f(queue)` in the stream's scope. Each pull
--- takes everything in the queue. `Queue.finish` ends the stream; a failure
--- of `f` or `Queue.fail` fails it. When the stream's scope closes, the queue
--- is shut down and `f`'s fiber is interrupted.
---@param f fun(queue: leffect.Queue): leffect.Effect
---@param options { bufferSize: integer?, strategy: "suspend"|"dropping"|"sliding"? }?
---@return leffect.Stream
function Stream.callback(f, options)
  checkFunction(f, "Stream.callback")
  checkOptions(options, "Stream.callback")
  return fromChannel(Channel.callbackArray(f, options))
end

--- Each pull takes everything in the queue, waiting for at least one. The
--- queue's end ends the stream, and its failure fails it (Stream.ts 1190).
---@param queue leffect.Queue
---@return leffect.Stream
function Stream.fromQueue(queue)
  if not Queue.isQueue(queue) then
    error("Stream.fromQueue: expected a Queue, got " .. describe(queue), 2)
  end
  return fromChannel(Channel.fromPull(exitSucceed(Queue.takeAll(queue))))
end

---@param subscription table
---@return leffect.Channel
local function subscriptionChannel(subscription)
  return Channel.fromPull(exitSucceed(Effect.onInterrupt(PubSub.takeAll(subscription), done)))
end

--- Subscribes at the first pull, in the stream's scope, and emits what is
--- published from then on. When the PubSub shuts down, the stream ends.
---@param pubsub leffect.PubSub
---@return leffect.Stream
function Stream.fromPubSub(pubsub)
  if not PubSub.isPubSub(pubsub) then
    error("Stream.fromPubSub: expected a PubSub, got " .. describe(pubsub), 2)
  end
  return fromChannel(Channel.unwrap(map(PubSub.subscribe(pubsub), subscriptionChannel)))
end

--- `fromPubSub` on a subscription that the caller owns.
---@param subscription table
---@return leffect.Stream
function Stream.fromSubscription(subscription)
  if not PubSub.isSubscription(subscription) then
    error("Stream.fromSubscription: expected a Subscription, got " .. describe(subscription), 2)
  end
  return fromChannel(subscriptionChannel(subscription))
end

-- Running (§100) --------------------------------------------------------------

--- Runs the stream into the sink and succeeds with the sink's value. The
--- stream's failures reach the sink as defects, and are restored after it
--- (Stream.ts 19343, §100.3).
---@param stream leffect.Stream
---@param sink leffect.Sink
---@return leffect.Effect
function Stream.run(stream, sink)
  checkStream(stream, "Stream.run")
  if not Sink.isSink(sink) then
    error("Stream.run: expected a sink, got " .. describe(sink), 2)
  end
  local channel = stream.channel
  return Effect.scopedWith(function(scope)
    return flatMap(Channel.toPullScoped(channel, scope), function(upstream)
      local ended = Channel.restoreUpstreamFailure(
        sink.transform(Channel.upstreamFailureToDefect(upstream), scope)
      )
      return map(ended, function(e)
        return e[1]
      end)
    end)
  end)
end

local function emptyList()
  return { n = 0 }
end

--- A list of every element, in order, with `n`.
---@param stream leffect.Stream
---@return leffect.Effect
function Stream.runCollect(stream)
  checkStream(stream, "Stream.runCollect")
  return Channel.runFold(stream.channel, emptyList, function(acc, chunk)
    local k = acc.n
    for i = 1, chunk.n do
      acc[k + i] = chunk[i]
    end
    acc.n = k + chunk.n
    return acc
  end)
end

local function zero()
  return 0
end

--- The number of elements.
---@param stream leffect.Stream
---@return leffect.Effect
function Stream.runCount(stream)
  checkStream(stream, "Stream.runCount")
  return Channel.runFold(stream.channel, zero, function(acc, chunk)
    return acc + chunk.n
  end)
end

--- The sum of the elements, from 0, with `+`.
---@param stream leffect.Stream
---@return leffect.Effect
function Stream.runSum(stream)
  checkStream(stream, "Stream.runSum")
  return Channel.runFold(stream.channel, zero, function(acc, chunk)
    for i = 1, chunk.n do
      acc = acc + chunk[i]
    end
    return acc
  end)
end

--- Folds the elements with `f(state, element)`, from `initial()`, called once
--- per run.
---@param stream leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, element: any): any
---@return leffect.Effect
function Stream.runFold(stream, initial, f)
  checkStream(stream, "Stream.runFold")
  checkFunction(initial, "Stream.runFold")
  checkFunction(f, "Stream.runFold")
  return Channel.runFold(stream.channel, initial, function(acc, chunk)
    for i = 1, chunk.n do
      acc = f(acc, chunk[i])
    end
    return acc
  end)
end

--- `runFold` with `f` returning an effect. The first failure of `f` fails the
--- run.
---@param stream leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, element: any): leffect.Effect
---@return leffect.Effect
function Stream.runFoldEffect(stream, initial, f)
  checkStream(stream, "Stream.runFoldEffect")
  checkFunction(initial, "Stream.runFoldEffect")
  checkFunction(f, "Stream.runFoldEffect")
  return Channel.runFoldEffect(stream.channel, initial, function(acc, chunk)
    local i, s = 0, acc
    return map(
      whileLoop(function()
        return i < chunk.n
      end, function()
        return f(s, chunk[i + 1])
      end, function(z)
        s = z
        i = i + 1
      end),
      function()
        return s
      end
    )
  end)
end

local function firstOf(chunk)
  return chunk[1]
end

local function lastOf(chunk)
  return chunk[chunk.n]
end

--- `some` of the first element, or `none`. It pulls one chunk.
---@param stream leffect.Stream
---@return leffect.Effect
function Stream.runHead(stream)
  checkStream(stream, "Stream.runHead")
  return map(Channel.runHead(stream.channel), function(option)
    return Option.map(option, firstOf)
  end)
end

--- `some` of the last element, or `none`.
---@param stream leffect.Stream
---@return leffect.Effect
function Stream.runLast(stream)
  checkStream(stream, "Stream.runLast")
  return map(Channel.runLast(stream.channel), function(option)
    return Option.map(option, lastOf)
  end)
end

local function noop() end

--- Runs `f(element)`, an effect, on each element in order.
---@param stream leffect.Stream
---@param f fun(element: any): leffect.Effect
---@return leffect.Effect
function Stream.runForEach(stream, f)
  checkStream(stream, "Stream.runForEach")
  checkFunction(f, "Stream.runForEach")
  return Channel.runForEach(stream.channel, function(chunk)
    local i = 0
    return whileLoop(function()
      return i < chunk.n
    end, function()
      i = i + 1
      return f(chunk[i])
    end, noop)
  end)
end

--- Runs `f(chunk)`, an effect, on each chunk in order.
---@param stream leffect.Stream
---@param f fun(chunk: table): leffect.Effect
---@return leffect.Effect
function Stream.runForEachArray(stream, f)
  checkStream(stream, "Stream.runForEachArray")
  checkFunction(f, "Stream.runForEachArray")
  return Channel.runForEach(stream.channel, f)
end

--- Runs `f(element)` until its effect succeeds with false. Then it stops: the
--- rest of that chunk is skipped, and nothing more is pulled.
---@param stream leffect.Stream
---@param f fun(element: any): leffect.Effect
---@return leffect.Effect
function Stream.runForEachWhile(stream, f)
  checkStream(stream, "Stream.runForEachWhile")
  checkFunction(f, "Stream.runForEachWhile")
  return Channel.runForEachWhile(stream.channel, function(chunk)
    local stopped, i = false, 0
    return map(
      whileLoop(function()
        return not stopped and i < chunk.n
      end, function()
        return f(chunk[i + 1])
      end, function(more)
        i = i + 1
        if not more then
          stopped = true
        end
      end),
      function()
        return not stopped
      end
    )
  end)
end

--- Runs the stream for its effects, and drops the elements.
---@param stream leffect.Stream
---@return leffect.Effect
function Stream.runDrain(stream)
  checkStream(stream, "Stream.runDrain")
  return Channel.runDrain(stream.channel)
end

--- Joins the elements, strings or numbers, with `table.concat`. Anything
--- else is a defect. `""` for an empty stream.
---@param stream leffect.Stream
---@return leffect.Effect
function Stream.mkString(stream)
  checkStream(stream, "Stream.mkString")
  local channel = stream.channel
  return suspend(function()
    local parts, k = {}, 0
    return Channel.runWith(channel, function(pull)
      return whileLoop(function()
        return true
      end, function()
        return pull
      end, function(chunk)
        k = k + 1
        parts[k] = concat(chunk, "", 1, chunk.n)
      end)
    end, function()
      return exitSucceed(concat(parts, "", 1, k))
    end)
  end)
end

--- An effect that builds the stream in the current scope and succeeds with
--- its pull (Stream.ts 20090, §100.4).
---@param stream leffect.Stream
---@return leffect.Effect
function Stream.toPull(stream)
  checkStream(stream, "Stream.toPull")
  return Channel.toPull(stream.channel)
end

-- Mapping (§102.1) ------------------------------------------------------------

--- Emits `f(a, i)`, with `i` counting elements from 1 across chunks, again on
--- each run. A whole chunk is mapped before it is emitted.
---@param stream leffect.Stream
---@param f fun(a: any, i: integer): any
---@return leffect.Stream
function Stream.map(stream, f)
  checkStream(stream, "Stream.map")
  checkFunction(f, "Stream.map")
  return fromChannel(Channel.transformPull(stream.channel, function(pull)
    return core.sync(function()
      local i = 0
      return map(pull, function(chunk)
        local n = chunk.n
        local out = { n = n }
        for j = 1, n do
          i = i + 1
          out[j] = f(chunk[j], i)
        end
        return out
      end)
    end)
  end))
end

--- Emits `f(chunk, i)` for each chunk, `i` counting chunks from 1. A list
--- without `n` is read with `#`; an empty one is skipped, and the stream
--- pulls again (decision 165).
---@param stream leffect.Stream
---@param f fun(chunk: table, i: integer): table
---@return leffect.Stream
function Stream.mapArray(stream, f)
  checkStream(stream, "Stream.mapArray")
  checkFunction(f, "Stream.mapArray")
  return fromChannel(Channel.transformPull(stream.channel, function(pull)
    return core.sync(function()
      local i = 0
      local loop
      loop = flatMap(pull, function(chunk)
        i = i + 1
        local out, n = asChunk(f(chunk, i))
        if n == 0 then
          return loop
        end
        return exitSucceed(out)
      end)
      return loop
    end)
  end))
end

-- Taking (§102.3) -------------------------------------------------------------

---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): boolean
---@param excludeLast boolean?
---@return leffect.Stream
local function takeUntil(stream, predicate, excludeLast)
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local i, ended = 0, false
      return flatMap(
        suspend(function()
          if ended then
            return Cause.done()
          end
          return pull
        end),
        function(chunk)
          local n = chunk.n
          for j = 1, n do
            i = i + 1
            if predicate(chunk[j], i) then
              ended = true
              local count = j
              if excludeLast then
                count = j - 1
              end
              if count == 0 then
                return Cause.done()
              end
              local out = { n = count }
              for k = 1, count do
                out[k] = chunk[k]
              end
              return exitSucceed(out)
            end
          end
          return exitSucceed(chunk)
        end
      )
    end)
  end)
end

--- Emits up to and including the first element for which `predicate(a, i)`
--- is true, then ends. With `options.excludeLast`, without that element.
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): boolean
---@param options { excludeLast: boolean? }?
---@return leffect.Stream
function Stream.takeUntil(stream, predicate, options)
  checkStream(stream, "Stream.takeUntil")
  checkFunction(predicate, "Stream.takeUntil")
  checkOptions(options, "Stream.takeUntil")
  return takeUntil(stream, predicate, options and options.excludeLast)
end

--- Emits the first `normalize(n)` elements, then ends without pulling again.
--- With 0 the stream never starts (Stream.ts 10881).
---@param stream leffect.Stream
---@param n number
---@return leffect.Stream
function Stream.take(stream, n)
  checkStream(stream, "Stream.take")
  local count = normalize(n)
  if count == 0 then
    return Stream.empty
  end
  return takeUntil(stream, function(_, i)
    return i == count
  end)
end

-- Hooks (§103.2) --------------------------------------------------------------

--- Runs `f(exit)` when the stream's own scope closes: at its end, with a
--- success, at its failure, or when the enclosing scope closes, with that
--- scope's exit (§100.2).
---@param stream leffect.Stream
---@param f fun(exit: leffect.Exit): leffect.Effect?
---@return leffect.Stream
function Stream.onExit(stream, f)
  checkStream(stream, "Stream.onExit")
  checkFunction(f, "Stream.onExit")
  return fromChannel(Channel.onExit(stream.channel, f))
end

--- Runs `f(cause)` when the stream fails, interrupts included (Channel.ts
--- 10104).
---@param stream leffect.Stream
---@param f fun(cause: leffect.Cause): leffect.Effect?
---@return leffect.Stream
function Stream.onError(stream, f)
  checkStream(stream, "Stream.onError")
  checkFunction(f, "Stream.onError")
  return fromChannel(Channel.onExit(stream.channel, function(exit)
    if exit._tag == "Failure" then
      return f(exit.cause)
    end
    return nil
  end))
end

--- Runs `effect` when the stream's own scope closes.
---@param stream leffect.Stream
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.ensuring(stream, effect)
  checkStream(stream, "Stream.ensuring")
  checkEffect(effect, "Stream.ensuring")
  return fromChannel(Channel.onExit(stream.channel, function()
    return effect
  end))
end

-- Methods ---------------------------------------------------------------------

for _, name in ipairs({
  "run",
  "runCollect",
  "runCount",
  "runSum",
  "runFold",
  "runFoldEffect",
  "runHead",
  "runLast",
  "runForEach",
  "runForEachArray",
  "runForEachWhile",
  "runDrain",
  "mkString",
  "toPull",
  "scoped",
  "when",
  "transformPull",
  "transformPullBracket",
  "map",
  "mapArray",
  "take",
  "takeUntil",
  "onExit",
  "onError",
  "ensuring",
}) do
  methods[name] = Stream[name]
end

return Stream
