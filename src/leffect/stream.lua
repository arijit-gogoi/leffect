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
local Clock = require("leffect.clock")
local Context = require("leffect.context")
local Duration = require("leffect.duration")
local Effect = require("leffect.effect")
local EffectExtra = require("leffect.effectextra")
local Equal = require("leffect.equal")
local Hash = require("leffect.hash")
local Latch = require("leffect.latch")
local Option = require("leffect.option")
local PubSub = require("leffect.pubsub")
local Queue = require("leffect.queue")
local Result = require("leffect.result")
local Scope = require("leffect.scope")
local Sink = require("leffect.sink")
local Take = require("leffect.take")
local Tracer = require("leffect.tracer")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, select, setmetatable, type =
  error, getmetatable, select, setmetatable, type
local concat = table.concat
local find, sub = string.find, string.sub

local exitSucceed, exitFailCause, exitVoid = core.exitSucceed, core.exitFailCause, core.exitVoid
local flatMap, map, suspend = core.flatMap, core.map, core.suspend
local whileLoop = EffectExtra.whileLoop
local normalize, normalizeNonEmpty = Channel.normalize, Channel.normalizeNonEmpty
local describe = runtime.describe

-- leffect.schedule requires leffect.effect, which the stream modules don't
-- need at load time; it is required on first use.
local Schedule

local function getSchedule()
  Schedule = Schedule or require("leffect.schedule")
  return Schedule
end

local Stream = {}

local methods = {}

local StreamMT = { __index = methods, __name = "leffect.Stream" }

---@class leffect.Stream.MapEffectOptions
---@field concurrency (number|"unbounded")? How many effects may run at once; default 1.
---@field unordered boolean? Emit each value as soon as it is ready (§104.2).

---@class leffect.Stream.ThrottleOptions
---@field cost function The cost of a chunk: a number, or for `throttleEffect` an effect of one.
---@field units number Tokens added per `duration`.
---@field duration leffect.Duration.Input
---@field burst number? Extra capacity; default 0.
---@field strategy ("shape"|"enforce")? Default "shape".

---@class leffect.Stream.MapBothOptions
---@field onElement fun(a: any, i: integer): any
---@field onError fun(err: any): any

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
---@field transformPull fun(self: leffect.Stream, ...: any): leffect.Stream
---@field transformPullBracket fun(self: leffect.Stream, ...: any): leffect.Stream
---@field map fun(self: leffect.Stream, f: fun(a: any, i: integer): any): leffect.Stream
---@field as fun(self: leffect.Stream, value: any): leffect.Stream
---@field mapBoth fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mapArray fun(self: leffect.Stream, f: fun(chunk: table, i: integer): table): leffect.Stream
---@field mapArrayEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mapEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field flattenEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field tap fun(self: leffect.Stream, ...: any): leffect.Stream
---@field tapBoth fun(self: leffect.Stream, ...: any): leffect.Stream
---@field drain fun(self: leffect.Stream): leffect.Stream
---@field result fun(self: leffect.Stream): leffect.Stream
---@field filter fun(self: leffect.Stream, ...: any): leffect.Stream
---@field filterMap fun(self: leffect.Stream, ...: any): leffect.Stream
---@field filterEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field filterMapEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field take fun(self: leffect.Stream, n: number): leffect.Stream
---@field takeRight fun(self: leffect.Stream, n: number): leffect.Stream
---@field takeUntil fun(self: leffect.Stream, ...: any): leffect.Stream
---@field takeUntilEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field takeWhile fun(self: leffect.Stream, ...: any): leffect.Stream
---@field takeWhileEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field drop fun(self: leffect.Stream, n: number): leffect.Stream
---@field dropRight fun(self: leffect.Stream, n: number): leffect.Stream
---@field dropUntil fun(self: leffect.Stream, ...: any): leffect.Stream
---@field dropUntilEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field dropWhile fun(self: leffect.Stream, ...: any): leffect.Stream
---@field dropWhileEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field scan fun(self: leffect.Stream, ...: any): leffect.Stream
---@field scanEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mapAccum fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mapAccumEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field changes fun(self: leffect.Stream): leffect.Stream
---@field changesWith fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipWithIndex fun(self: leffect.Stream): leffect.Stream
---@field chunks fun(self: leffect.Stream): leffect.Stream
---@field rechunk fun(self: leffect.Stream, size: number): leffect.Stream
---@field grouped fun(self: leffect.Stream, n: number): leffect.Stream
---@field splitLines fun(self: leffect.Stream): leffect.Stream
---@field concat fun(self: leffect.Stream, that: leffect.Stream): leffect.Stream
---@field flatMap fun(self: leffect.Stream, ...: any): leffect.Stream
---@field onExit fun(self: leffect.Stream, f: fun(exit: leffect.Exit): leffect.Effect?): leffect.Stream
---@field onError fun(self: leffect.Stream, f: fun(cause: leffect.Cause): leffect.Effect?): leffect.Stream
---@field ensuring fun(self: leffect.Stream, effect: leffect.Effect): leffect.Stream
---@field catchCause fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchAll fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mapError fun(self: leffect.Stream, ...: any): leffect.Stream
---@field tapError fun(self: leffect.Stream, ...: any): leffect.Stream
---@field flatten fun(self: leffect.Stream, ...: any): leffect.Stream
---@field flattenArray fun(self: leffect.Stream, ...: any): leffect.Stream
---@field flattenIterable fun(self: leffect.Stream, ...: any): leffect.Stream
---@field prepend fun(self: leffect.Stream, ...: any): leffect.Stream
---@field onStart fun(self: leffect.Stream, ...: any): leffect.Stream
---@field onFirst fun(self: leffect.Stream, ...: any): leffect.Stream
---@field onEnd fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchIf fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchTag fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchTags fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchDefect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field orElseIfEmpty fun(self: leffect.Stream, ...: any): leffect.Stream
---@field orElseSucceed fun(self: leffect.Stream, ...: any): leffect.Stream
---@field ignore fun(self: leffect.Stream, ...: any): leffect.Stream
---@field ignoreCause fun(self: leffect.Stream, ...: any): leffect.Stream
---@field orDie fun(self: leffect.Stream, ...: any): leffect.Stream
---@field tapCause fun(self: leffect.Stream, ...: any): leffect.Stream
---@field retry fun(self: leffect.Stream, ...: any): leffect.Stream
---@field provide fun(self: leffect.Stream, ...: any): leffect.Stream
---@field provideContext fun(self: leffect.Stream, ...: any): leffect.Stream
---@field provideService fun(self: leffect.Stream, ...: any): leffect.Stream
---@field provideServiceEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field updateContext fun(self: leffect.Stream, ...: any): leffect.Stream
---@field updateService fun(self: leffect.Stream, ...: any): leffect.Stream
---@field withSpan fun(self: leffect.Stream, ...: any): leffect.Stream
---@field switchMap fun(self: leffect.Stream, ...: any): leffect.Stream
---@field merge fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mergeEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mergeLeft fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mergeRight fun(self: leffect.Stream, ...: any): leffect.Stream
---@field buffer fun(self: leffect.Stream, ...: any): leffect.Stream
---@field bufferArray fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipWith fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zip fun(self: leffect.Stream, ...: any): leffect.Stream
---@field runIntoQueue fun(self: leffect.Stream, ...: any): leffect.Effect
---@field toQueue fun(self: leffect.Stream, ...: any): leffect.Effect
---@field runIntoPubSub fun(self: leffect.Stream, ...: any): leffect.Effect
---@field toPubSub fun(self: leffect.Stream, ...: any): leffect.Effect
---@field repeat_ fun(self: leffect.Stream, ...: any): leffect.Stream
---@field forever fun(self: leffect.Stream, ...: any): leffect.Stream
---@field schedule fun(self: leffect.Stream, ...: any): leffect.Stream
---@field timeoutOrElse fun(self: leffect.Stream, ...: any): leffect.Stream
---@field timeout fun(self: leffect.Stream, ...: any): leffect.Stream
---@field interruptWhen fun(self: leffect.Stream, ...: any): leffect.Stream
---@field haltWhen fun(self: leffect.Stream, ...: any): leffect.Stream
---@field toPubSubTake fun(self: leffect.Stream, ...: any): leffect.Effect
---@field flattenTake fun(self: leffect.Stream, ...: any): leffect.Stream
---@field peel fun(self: leffect.Stream, ...: any): leffect.Effect
---@field tapSink fun(self: leffect.Stream, ...: any): leffect.Stream
---@field drainFork fun(self: leffect.Stream, ...: any): leffect.Stream
---@field pipeThrough fun(self: leffect.Stream, ...: any): leffect.Stream
---@field intersperse fun(self: leffect.Stream, ...: any): leffect.Stream
---@field intersperseAffixes fun(self: leffect.Stream, ...: any): leffect.Stream
---@field takeWhileFilter fun(self: leffect.Stream, ...: any): leffect.Stream
---@field dropWhileFilter fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mapAccumArray fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mapAccumArrayEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field collect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field accumulate fun(self: leffect.Stream, ...: any): leffect.Stream
---@field slidingSize fun(self: leffect.Stream, ...: any): leffect.Stream
---@field sliding fun(self: leffect.Stream, ...: any): leffect.Stream
---@field split fun(self: leffect.Stream, ...: any): leffect.Stream
---@field groupAdjacentBy fun(self: leffect.Stream, ...: any): leffect.Stream
---@field changesWithEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field repeatElements fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchFilter fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchCauseIf fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchCauseFilter fun(self: leffect.Stream, ...: any): leffect.Stream
---@field tapErrorTag fun(self: leffect.Stream, ...: any): leffect.Stream
---@field tapDefect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchReason fun(self: leffect.Stream, ...: any): leffect.Stream
---@field catchReasons fun(self: leffect.Stream, ...: any): leffect.Stream
---@field unwrapReason fun(self: leffect.Stream, ...: any): leffect.Stream
---@field mergeResult fun(self: leffect.Stream, ...: any): leffect.Stream
---@field interleaveWith fun(self: leffect.Stream, ...: any): leffect.Stream
---@field interleave fun(self: leffect.Stream, ...: any): leffect.Stream
---@field combine fun(self: leffect.Stream, ...: any): leffect.Stream
---@field combineArray fun(self: leffect.Stream, ...: any): leffect.Stream
---@field crossWith fun(self: leffect.Stream, ...: any): leffect.Stream
---@field cross fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipWithArray fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipLeft fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipRight fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipFlatten fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipWithNext fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipWithPrevious fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipWithPreviousAndNext fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipLatest fun(self: leffect.Stream, ...: any): leffect.Stream
---@field zipLatestWith fun(self: leffect.Stream, ...: any): leffect.Stream
---@field race fun(self: leffect.Stream, ...: any): leffect.Stream
---@field bind fun(self: leffect.Stream, ...: any): leffect.Stream
---@field bindEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field bindTo fun(self: leffect.Stream, ...: any): leffect.Stream
---@field let fun(self: leffect.Stream, ...: any): leffect.Stream
---@field debounce fun(self: leffect.Stream, ...: any): leffect.Stream
---@field throttle fun(self: leffect.Stream, ...: any): leffect.Stream
---@field throttleEffect fun(self: leffect.Stream, ...: any): leffect.Stream
---@field aggregateWithin fun(self: leffect.Stream, ...: any): leffect.Stream
---@field groupedWithin fun(self: leffect.Stream, ...: any): leffect.Stream
---@field aggregate fun(self: leffect.Stream, ...: any): leffect.Stream
---@field transduce fun(self: leffect.Stream, ...: any): leffect.Stream
---@field broadcastN fun(self: leffect.Stream, ...: any): leffect.Effect
---@field broadcast fun(self: leffect.Stream, ...: any): leffect.Effect
---@field partitionQueue fun(self: leffect.Stream, ...: any): leffect.Effect
---@field partition fun(self: leffect.Stream, ...: any): leffect.Effect
---@field partitionEffect fun(self: leffect.Stream, ...: any): leffect.Effect
---@field share fun(self: leffect.Stream, ...: any): leffect.Effect
---@field groupBy fun(self: leffect.Stream, ...: any): leffect.Stream
---@field groupByKey fun(self: leffect.Stream, ...: any): leffect.Stream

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

-- What `concat` and `suspend` were made from, so that `concat` can flatten
-- nested concatenations and evaluate suspended streams without nesting
-- channels (Stream.ts 4003).
local concatParts = setmetatable({}, { __mode = "k" })
local suspended = setmetatable({}, { __mode = "k" })

--- Whether `value` is a stream.
---@param value any
---@return boolean
function Stream.isStream(value)
  return getmetatable(value) == StreamMT
end

---@param concurrency any
---@param name string
local function checkConcurrency(concurrency, name)
  if concurrency ~= nil and concurrency ~= "unbounded" and type(concurrency) ~= "number" then
    error(name .. ': concurrency must be a number or "unbounded", got ' .. describe(concurrency), 3)
  end
end

---@param stream any
---@param name string
---@return leffect.Channel
local function channelOfStream(stream, name)
  if getmetatable(stream) ~= StreamMT then
    error(name .. ": expected a function that returns a stream, got " .. describe(stream), 0)
  end
  return stream.channel
end

--- Runs the inner streams of `channels` through mergeAll.
---@param elements leffect.Channel A channel of elements.
---@param f fun(a: any): leffect.Stream
---@param name string
---@param options table
---@return leffect.Stream
local function mergeInner(elements, f, name, options)
  return fromChannel(Channel.mergeAll(
    Channel.map(elements, function(a)
      return channelOfStream(f(a), name)
    end),
    options
  ))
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
  local stream = fromChannel(Channel.suspend(function()
    local stream = f()
    if getmetatable(stream) ~= StreamMT then
      error(
        "Stream.suspend: expected a function that returns a stream, got " .. describe(stream),
        0
      )
    end
    return stream.channel
  end))
  suspended[stream] = f
  return stream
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

--- Emits `value` for each element.
---@param stream leffect.Stream
---@param value any
---@return leffect.Stream
function Stream.as(stream, value)
  checkStream(stream, "Stream.as")
  return Stream.map(stream, function()
    return value
  end)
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

--- `mapArray` with `f` returning an effect of a list (Stream.ts 2345). An
--- empty list is skipped (decision 165).
---@param stream leffect.Stream
---@param f fun(chunk: table, i: integer): leffect.Effect
---@return leffect.Stream
function Stream.mapArrayEffect(stream, f)
  checkStream(stream, "Stream.mapArrayEffect")
  checkFunction(f, "Stream.mapArrayEffect")
  return fromChannel(Channel.fromTransform(function(upstream, scope)
    local i = 0
    return map(stream.channel.transform(upstream, scope), function(pull)
      local loop
      loop = flatMap(pull, function(chunk)
        i = i + 1
        return flatMap(f(chunk, i), function(list)
          local out, n = asChunk(list)
          if n == 0 then
            return loop
          end
          return exitSucceed(out)
        end)
      end)
      return loop
    end)
  end))
end

--- Emits the value of `f(a, i)`, an effect, as a singleton; `i` counts
--- elements from 1 (Stream.ts 2153). One at a time by default; with
--- `options.concurrency`, see §104.2.
---@param stream leffect.Stream
---@param f fun(a: any, i: integer): leffect.Effect
---@param options leffect.Stream.MapEffectOptions?
---@return leffect.Stream
function Stream.mapEffect(stream, f, options)
  checkStream(stream, "Stream.mapEffect")
  checkFunction(f, "Stream.mapEffect")
  checkOptions(options, "Stream.mapEffect")
  local concurrency = options and options.concurrency
  checkConcurrency(concurrency, "Stream.mapEffect")
  local elements = Channel.flattenArray(stream.channel)
  local mapped
  if Channel.isSequential(concurrency) then
    mapped = Channel.mapEffectSequential(elements, f)
  else
    ---@cast options -nil
    ---@cast concurrency -nil
    mapped = Channel.mapEffectConcurrent(elements, f, concurrency, options.unordered)
  end
  return fromChannel(Channel.map(mapped, singleton))
end

local function identity(value)
  return value
end

--- Runs each element, an effect, and emits its value, with `mapEffect`'s
--- options (Stream.ts 2287).
---@param stream leffect.Stream
---@param options leffect.Stream.MapEffectOptions?
---@return leffect.Stream
function Stream.flattenEffect(stream, options)
  checkStream(stream, "Stream.flattenEffect")
  return Stream.mapEffect(stream, identity, options)
end

--- Runs `f(a)`, an effect, and emits `a`, as a singleton (Stream.ts 2486).
---@param stream leffect.Stream
---@param f fun(a: any): leffect.Effect
---@param options leffect.Stream.MapEffectOptions?
---@return leffect.Stream
function Stream.tap(stream, f, options)
  checkStream(stream, "Stream.tap")
  checkFunction(f, "Stream.tap")
  return Stream.mapEffect(stream, function(a)
    return Effect.as(f(a), a)
  end, options)
end

--- `tap` with `options.onElement`, and on an error, `options.onError(e)`
--- (Stream.ts 2599).
---@param stream leffect.Stream
---@param options { onElement: function, onError: function, concurrency: (number|"unbounded")? }
---@return leffect.Stream
function Stream.tapBoth(stream, options)
  checkStream(stream, "Stream.tapBoth")
  if type(options) ~= "table" then
    error("Stream.tapBoth: expected an options table, got " .. describe(options), 2)
  end
  checkFunction(options.onElement, "Stream.tapBoth")
  checkFunction(options.onError, "Stream.tapBoth")
  return Stream.tap(Stream.tapError(stream, options.onError), options.onElement, {
    concurrency = options.concurrency,
  })
end

--- Emits nothing, and ends or fails when the stream does.
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.drain(stream)
  checkStream(stream, "Stream.drain")
  return fromChannel(Channel.drain(stream.channel))
end

--- Emits `Result.succeed(a)` for each element. An error, where `catchAll`
--- would catch it, becomes a last element `Result.fail(e)` (Stream.ts 2452).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.result(stream)
  checkStream(stream, "Stream.result")
  return Stream.catchAll(Stream.map(stream, Result.succeed), function(e)
    return Stream.succeed(Result.fail(e))
  end)
end

--- `map` with `options.onElement`, and `mapError` with `options.onError`.
---@param stream leffect.Stream
---@param options leffect.Stream.MapBothOptions
---@return leffect.Stream
function Stream.mapBoth(stream, options)
  checkStream(stream, "Stream.mapBoth")
  if type(options) ~= "table" then
    error("Stream.mapBoth: expected an options table, got " .. describe(options), 2)
  end
  checkFunction(options.onElement, "Stream.mapBoth")
  checkFunction(options.onError, "Stream.mapBoth")
  return Stream.mapError(Stream.map(stream, options.onElement), options.onError)
end

-- Filtering (§102.2) ----------------------------------------------------------

--- Keeps the elements for which `predicate(a)` is true. A chunk with none
--- left is dropped (Stream.ts 6346).
---@param stream leffect.Stream
---@param predicate fun(a: any): boolean
---@return leffect.Stream
function Stream.filter(stream, predicate)
  checkStream(stream, "Stream.filter")
  checkFunction(predicate, "Stream.filter")
  return fromChannel(Channel.transformPull(stream.channel, function(pull)
    local loop
    loop = flatMap(pull, function(chunk)
      local out, k = {}, 0
      for i = 1, chunk.n do
        local a = chunk[i]
        if predicate(a) then
          k = k + 1
          out[k] = a
        end
      end
      if k == 0 then
        return loop
      end
      out.n = k
      return exitSucceed(out)
    end)
    return exitSucceed(loop)
  end))
end

--- Emits the success values of `filter(a)`, a Result; failures are dropped
--- (Stream.ts 6471).
---@param stream leffect.Stream
---@param filter fun(a: any): leffect.Result
---@return leffect.Stream
function Stream.filterMap(stream, filter)
  checkStream(stream, "Stream.filterMap")
  checkFunction(filter, "Stream.filterMap")
  return fromChannel(Channel.transformPull(stream.channel, function(pull)
    local loop
    loop = flatMap(pull, function(chunk)
      local out, k = {}, 0
      for i = 1, chunk.n do
        local result = filter(chunk[i])
        if result._tag == "Success" then
          k = k + 1
          out[k] = result.success
        end
      end
      if k == 0 then
        return loop
      end
      out.n = k
      return exitSucceed(out)
    end)
    return exitSucceed(loop)
  end))
end

--- Runs `step(a)`, an effect, on each element of `chunk` in order, and
--- succeeds with a chunk of what `keep(a, value)` returns a non-nil box for:
--- `{ v }` keeps `v`.
---@param chunk table
---@param step fun(a: any): leffect.Effect
---@param keep fun(a: any, value: any): table?
---@return leffect.Effect
local function filterChunkEffect(chunk, step, keep)
  local out, k, i = {}, 0, 0
  return map(
    whileLoop(function()
      return i < chunk.n
    end, function()
      i = i + 1
      return step(chunk[i])
    end, function(value)
      local box = keep(chunk[i], value)
      if box then
        k = k + 1
        out[k] = box[1]
      end
    end),
    function()
      out.n = k
      return out
    end
  )
end

--- Keeps the elements whose `predicate(a, i)`, an effect, succeeds with
--- true; `i` counts elements from 1 (Stream.ts 6544).
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): leffect.Effect
---@return leffect.Stream
function Stream.filterEffect(stream, predicate)
  checkStream(stream, "Stream.filterEffect")
  checkFunction(predicate, "Stream.filterEffect")
  local function keep(a, pass)
    if pass then
      return { a }
    end
    return nil
  end
  return fromChannel(Channel.transformPull(stream.channel, function(pull)
    return core.sync(function()
      local i = 0
      local function step(a)
        i = i + 1
        return predicate(a, i)
      end
      local filtered = flatMap(pull, function(chunk)
        return filterChunkEffect(chunk, step, keep)
      end)
      local loop
      loop = flatMap(filtered, function(out)
        if out.n == 0 then
          return loop
        end
        return exitSucceed(out)
      end)
      return loop
    end)
  end))
end

--- `filterMap` with a filter that returns an effect of a Result (Stream.ts
--- 6627).
---@param stream leffect.Stream
---@param filter fun(a: any): leffect.Effect
---@return leffect.Stream
function Stream.filterMapEffect(stream, filter)
  checkStream(stream, "Stream.filterMapEffect")
  checkFunction(filter, "Stream.filterMapEffect")
  local function keep(_, result)
    if result._tag == "Success" then
      return { result.success }
    end
    return nil
  end
  return fromChannel(Channel.transformPull(stream.channel, function(pull)
    local loop
    loop = flatMap(pull, function(chunk)
      return flatMap(filterChunkEffect(chunk, filter, keep), function(out)
        if out.n == 0 then
          return loop
        end
        return exitSucceed(out)
      end)
    end)
    return exitSucceed(loop)
  end))
end

-- Taking and dropping (§102.3) ------------------------------------------------

--- The elements `chunk[from..to]` as a chunk.
---@param chunk table
---@param from integer
---@param to integer
---@return table
local function slice(chunk, from, to)
  local out, k = { n = to - from + 1 }, 0
  for i = from, to do
    k = k + 1
    out[k] = chunk[i]
  end
  return out
end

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
          for j = 1, chunk.n do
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
              return exitSucceed(slice(chunk, 1, count))
            end
          end
          return exitSucceed(chunk)
        end
      )
    end)
  end)
end

--- Emits up to and including the first element for which `predicate(a, i)`
--- is true, then ends. With `options.excludeLast`, without that element
--- (Stream.ts 11193).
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

---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): leffect.Effect
---@param excludeLast boolean?
---@return leffect.Stream
local function takeUntilEffect(stream, predicate, excludeLast)
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local i, ended = 0, false
      return suspend(function()
        if ended then
          return Cause.done()
        end
        return flatMap(pull, function(chunk)
          local n = chunk.n
          local function step(j)
            if j > n then
              return exitSucceed(chunk)
            end
            i = i + 1
            return flatMap(predicate(chunk[j], i), function(stop)
              if not stop then
                return step(j + 1)
              end
              ended = true
              local count = j
              if excludeLast then
                count = j - 1
              end
              if count == 0 then
                return Cause.done()
              end
              return exitSucceed(slice(chunk, 1, count))
            end)
          end
          return step(1)
        end)
      end)
    end)
  end)
end

--- `takeUntil` with a predicate that returns an effect (Stream.ts 11328).
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): leffect.Effect
---@param options { excludeLast: boolean? }?
---@return leffect.Stream
function Stream.takeUntilEffect(stream, predicate, options)
  checkStream(stream, "Stream.takeUntilEffect")
  checkFunction(predicate, "Stream.takeUntilEffect")
  checkOptions(options, "Stream.takeUntilEffect")
  return takeUntilEffect(stream, predicate, options and options.excludeLast)
end

--- Emits elements while `predicate(a, i)` is true, and ends at the first
--- false (Stream.ts 11447).
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): boolean
---@return leffect.Stream
function Stream.takeWhile(stream, predicate)
  checkStream(stream, "Stream.takeWhile")
  checkFunction(predicate, "Stream.takeWhile")
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local i, ended = 0, false
      local pump
      pump = flatMap(
        suspend(function()
          if ended then
            return Cause.done()
          end
          return pull
        end),
        function(chunk)
          local count = 0
          for j = 1, chunk.n do
            i = i + 1
            if not predicate(chunk[j], i) then
              ended = true
              break
            end
            count = j
          end
          if count > 0 then
            if count == chunk.n then
              return exitSucceed(chunk)
            end
            return exitSucceed(slice(chunk, 1, count))
          elseif ended then
            return Cause.done()
          end
          return pump
        end
      )
      return pump
    end)
  end)
end

local function negateEffect(predicate)
  return function(a, i)
    return map(predicate(a, i), function(b)
      return not b
    end)
  end
end

--- `takeWhile` with a predicate that returns an effect (Stream.ts 11698).
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): leffect.Effect
---@return leffect.Stream
function Stream.takeWhileEffect(stream, predicate)
  checkStream(stream, "Stream.takeWhileEffect")
  checkFunction(predicate, "Stream.takeWhileEffect")
  return takeUntilEffect(stream, negateEffect(predicate), true)
end

local NO_VALUES = { n = 0 }

--- Keeps the last `n` elements and emits them as one chunk at the end, or
--- before a failure (Stream.ts 11081).
---@param stream leffect.Stream
---@param n number
---@return leffect.Stream
function Stream.takeRight(stream, n)
  checkStream(stream, "Stream.takeRight")
  local count = normalize(n)
  if count == 0 then
    return Stream.empty
  end
  local function newList()
    return { first = 1, last = 0 }
  end
  return fromChannel(Channel.mapAccum(stream.channel, newList, function(list, chunk)
    local last = list.last
    for i = 1, chunk.n do
      last = last + 1
      list[last] = chunk[i]
    end
    list.last = last
    local first = list.first
    while last - first + 1 > count do
      list[first] = nil
      first = first + 1
    end
    list.first = first
    return { list, NO_VALUES }
  end, function(list)
    local size = list.last - list.first + 1
    if size == 0 then
      return NO_VALUES
    end
    local out = slice(list, list.first, list.last)
    list.first, list.last = 1, 0
    return { out, n = 1 }
  end))
end

--- Drops the first `normalize(n)` elements (Stream.ts 11798).
---@param stream leffect.Stream
---@param n number
---@return leffect.Stream
function Stream.drop(stream, n)
  checkStream(stream, "Stream.drop")
  local count = normalize(n)
  if count == 0 then
    return stream
  end
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local dropped = 0
      local pump
      pump = flatMap(pull, function(chunk)
        if dropped >= count then
          return exitSucceed(chunk)
        end
        dropped = dropped + chunk.n
        if dropped <= count then
          return pump
        end
        return exitSucceed(slice(chunk, chunk.n - (dropped - count) + 1, chunk.n))
      end)
      return pump
    end)
  end)
end

--- Holds back the last `n` elements, emitting older ones as later ones
--- arrive; the held ones are dropped at the end (Stream.ts 12369).
---@param stream leffect.Stream
---@param n number
---@return leffect.Stream
function Stream.dropRight(stream, n)
  checkStream(stream, "Stream.dropRight")
  local count = normalize(n)
  if count == 0 then
    return stream
  end
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local list, first, last = {}, 1, 0
      local emit
      emit = flatMap(pull, function(chunk)
        for i = 1, chunk.n do
          last = last + 1
          list[last] = chunk[i]
        end
        local toTake = last - first + 1 - count
        if toTake <= 0 then
          return emit
        end
        local out = { n = toTake }
        for i = 1, toTake do
          out[i] = list[first]
          list[first] = nil
          first = first + 1
        end
        return exitSucceed(out)
      end)
      return emit
    end)
  end)
end

---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): boolean
---@return leffect.Stream
local function dropWhile(stream, predicate)
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local dropping, index = true, 0
      local filtered
      filtered = flatMap(pull, function(chunk)
        for j = 1, chunk.n do
          index = index + 1
          if not predicate(chunk[j], index) then
            dropping = false
            if j == 1 then
              return exitSucceed(chunk)
            end
            return exitSucceed(slice(chunk, j, chunk.n))
          end
        end
        return filtered
      end)
      return suspend(function()
        if dropping then
          return filtered
        end
        return pull
      end)
    end)
  end)
end

--- Drops elements while `predicate(a, i)` is true, then emits the rest
--- without calling it again (Stream.ts 12085).
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): boolean
---@return leffect.Stream
function Stream.dropWhile(stream, predicate)
  checkStream(stream, "Stream.dropWhile")
  checkFunction(predicate, "Stream.dropWhile")
  return dropWhile(stream, predicate)
end

--- Drops elements up to and including the first for which `predicate(a,
--- i)` is true (Stream.ts 11900).
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): boolean
---@return leffect.Stream
function Stream.dropUntil(stream, predicate)
  checkStream(stream, "Stream.dropUntil")
  checkFunction(predicate, "Stream.dropUntil")
  return Stream.drop(
    dropWhile(stream, function(a, i)
      return not predicate(a, i)
    end),
    1
  )
end

---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): leffect.Effect
---@return leffect.Stream
local function dropWhileEffect(stream, predicate)
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local dropping, index = true, 0
      local filtered
      filtered = flatMap(pull, function(chunk)
        local n = chunk.n
        local function step(j)
          if j > n then
            return filtered
          end
          index = index + 1
          return flatMap(predicate(chunk[j], index), function(drop)
            if drop then
              return step(j + 1)
            end
            dropping = false
            if j == 1 then
              return exitSucceed(chunk)
            end
            return exitSucceed(slice(chunk, j, n))
          end)
        end
        return step(1)
      end)
      return suspend(function()
        if dropping then
          return filtered
        end
        return pull
      end)
    end)
  end)
end

--- `dropWhile` with a predicate that returns an effect (Stream.ts 12262).
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): leffect.Effect
---@return leffect.Stream
function Stream.dropWhileEffect(stream, predicate)
  checkStream(stream, "Stream.dropWhileEffect")
  checkFunction(predicate, "Stream.dropWhileEffect")
  return dropWhileEffect(stream, predicate)
end

--- `dropUntil` with a predicate that returns an effect (Stream.ts 11984).
---@param stream leffect.Stream
---@param predicate fun(a: any, i: integer): leffect.Effect
---@return leffect.Stream
function Stream.dropUntilEffect(stream, predicate)
  checkStream(stream, "Stream.dropUntilEffect")
  checkFunction(predicate, "Stream.dropUntilEffect")
  return Stream.drop(dropWhileEffect(stream, negateEffect(predicate)), 1)
end

-- State (§102.4) --------------------------------------------------------------

--- Emits `initial()`, then the state after each element, `f(state, a)`
--- (Stream.ts 13939). With an empty stream, only `initial()`.
---@param stream leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, a: any): any
---@return leffect.Stream
function Stream.scan(stream, initial, f)
  checkStream(stream, "Stream.scan")
  checkFunction(initial, "Stream.scan")
  checkFunction(f, "Stream.scan")
  local channel = stream.channel
  return Stream.suspend(function()
    local seed = initial()
    local states = Channel.mapAccum(channel, function()
      return seed
    end, function(state, chunk)
      local out = { n = chunk.n }
      for i = 1, chunk.n do
        state = f(state, chunk[i])
        out[i] = state
      end
      return { state, { out, n = 1 } }
    end)
    return Stream.concat(Stream.succeed(seed), fromChannel(states))
  end)
end

--- `scan` with an effectful `f`. Singleton chunks (Stream.ts 14030).
---@param stream leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, a: any): leffect.Effect
---@return leffect.Stream
function Stream.scanEffect(stream, initial, f)
  checkStream(stream, "Stream.scanEffect")
  checkFunction(initial, "Stream.scanEffect")
  checkFunction(f, "Stream.scanEffect")
  local channel = stream.channel
  return Stream.suspend(function()
    local states = Channel.scanEffect(Channel.flattenArray(channel), initial(), f)
    return fromChannel(Channel.map(states, singleton))
  end)
end

--- `onHalt` for `mapAccum`: its list as one chunk, or nothing.
---@param onHalt (fun(state: any): table)?
---@return (fun(state: any): table)?
local function chunkOnHalt(onHalt)
  if onHalt == nil then
    return nil
  end
  return function(state)
    local chunk, n = asChunk(onHalt(state))
    if n == 0 then
      return NO_VALUES
    end
    return { chunk, n = 1 }
  end
end

--- `f(state, a)` returns `{ state2, values }`, and the values, a list, are
--- emitted. `options.onHalt(state)` returns a list emitted when the stream
--- ends or fails, before the failure (Stream.ts 13348).
---@param stream leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, a: any): table
---@param options { onHalt: (fun(state: any): table)? }?
---@return leffect.Stream
function Stream.mapAccum(stream, initial, f, options)
  checkStream(stream, "Stream.mapAccum")
  checkFunction(initial, "Stream.mapAccum")
  checkFunction(f, "Stream.mapAccum")
  checkOptions(options, "Stream.mapAccum")
  return fromChannel(Channel.mapAccum(stream.channel, initial, function(state, chunk)
    local acc, k = {}, 0
    for i = 1, chunk.n do
      local pair = f(state, chunk[i])
      state = pair[1]
      local values = pair[2]
      for j = 1, lengthOf(values) do
        k = k + 1
        acc[k] = values[j]
      end
    end
    if k == 0 then
      return { state, NO_VALUES }
    end
    acc.n = k
    return { state, { acc, n = 1 } }
  end, chunkOnHalt(options and options.onHalt)))
end

--- `mapAccum` with an effectful `f`; `onHalt` stays plain (Stream.ts 13625).
---@param stream leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, a: any): leffect.Effect
---@param options { onHalt: (fun(state: any): table)? }?
---@return leffect.Stream
function Stream.mapAccumEffect(stream, initial, f, options)
  checkStream(stream, "Stream.mapAccumEffect")
  checkFunction(initial, "Stream.mapAccumEffect")
  checkFunction(f, "Stream.mapAccumEffect")
  checkOptions(options, "Stream.mapAccumEffect")
  local elements = Channel.flattenArray(stream.channel)
  return fromChannel(Channel.mapAccum(elements, initial, function(state, a)
    return map(f(state, a), function(pair)
      local chunk, n = asChunk(pair[2])
      if n == 0 then
        return { pair[1], NO_VALUES }
      end
      return { pair[1], { chunk, n = 1 } }
    end)
  end, chunkOnHalt(options and options.onHalt)))
end

--- Drops each element for which `f(next, last)` is true, `last` being the
--- last element emitted. The first is always emitted (Stream.ts 16695).
---@param stream leffect.Stream
---@param f fun(next: any, last: any): boolean
---@return leffect.Stream
function Stream.changesWith(stream, f)
  checkStream(stream, "Stream.changesWith")
  checkFunction(f, "Stream.changesWith")
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local first, last = true, nil
      local loop
      loop = flatMap(pull, function(chunk)
        local out, k, i = {}, 0, 1
        if first then
          first = false
          last = chunk[1]
          i = 2
          k = 1
          out[1] = last
        end
        for j = i, chunk.n do
          local a = chunk[j]
          if not f(a, last) then
            last = a
            k = k + 1
            out[k] = a
          end
        end
        if k == 0 then
          return loop
        end
        out.n = k
        return exitSucceed(out)
      end)
      return loop
    end)
  end)
end

--- `changesWith` with `Equal.equals` (Stream.ts 16669).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.changes(stream)
  checkStream(stream, "Stream.changes")
  return Stream.changesWith(stream, Equal.equals)
end

--- Emits `{ a, i }`, with `i` from 1 (Stream.ts 5707).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.zipWithIndex(stream)
  checkStream(stream, "Stream.zipWithIndex")
  return Stream.map(stream, function(a, i)
    return { a, i }
  end)
end

-- Chunks (§102.5) -------------------------------------------------------------

--- Emits each chunk as an element (Stream.ts 12473).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.chunks(stream)
  checkStream(stream, "Stream.chunks")
  return fromChannel(Channel.map(stream.channel, singleton))
end

--- Regroups the elements into chunks of `normalizeNonEmpty(size)`. At the
--- end, or before a failure, it emits the partial chunk (Stream.ts 12508).
---@param stream leffect.Stream
---@param size number
---@return leffect.Stream
function Stream.rechunk(stream, size)
  checkStream(stream, "Stream.rechunk")
  local target = normalizeNonEmpty(size)
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local buffer, k = {}, 0
      local current, index = nil, 0
      local halted
      local loop
      loop = suspend(function()
        if halted then
          return exitFailCause(halted)
        elseif current == nil then
          return flatMap(pull, function(chunk)
            if k == 0 and chunk.n == target then
              return exitSucceed(chunk)
            elseif k + chunk.n < target then
              for i = 1, chunk.n do
                k = k + 1
                buffer[k] = chunk[i]
              end
              return loop
            end
            current = chunk
            return loop
          end)
        end
        while index < current.n do
          index = index + 1
          k = k + 1
          buffer[k] = current[index]
          if k == target then
            local out = buffer
            out.n = k
            buffer, k = {}, 0
            return exitSucceed(out)
          end
        end
        current, index = nil, 0
        return loop
      end)
      return core.catchCause(loop, function(cause)
        if k == 0 then
          return exitFailCause(cause)
        end
        local out = buffer
        out.n = k
        buffer, k = {}, 0
        halted = cause
        return exitSucceed(out)
      end)
    end)
  end)
end

--- `chunks(rechunk(stream, n))`: lists of `n` elements; the last may be
--- shorter (Stream.ts 14681).
---@param stream leffect.Stream
---@param n number
---@return leffect.Stream
function Stream.grouped(stream, n)
  checkStream(stream, "Stream.grouped")
  return Stream.chunks(Stream.rechunk(stream, n))
end

-- Text (§102.6) ---------------------------------------------------------------

--- Splits strings into lines, removing `"\n"`, `"\r\n"` and a lone `"\r"`,
--- and carrying a partial line across elements and chunks (Channel.ts 9101).
--- A final terminator adds no empty line; on a failure, the partial line is
--- dropped.
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.splitLines(stream)
  checkStream(stream, "Stream.splitLines")
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local builder = ""
      local midCRLF = false
      local ended, endValue = false, nil

      local function splitChunk(chunk)
        local out, k = {}, 0
        local function pushLine(segment)
          k = k + 1
          if #builder == 0 then
            out[k] = segment
          else
            out[k] = builder .. segment
            builder = ""
          end
        end
        for i = 1, chunk.n do
          local str = chunk[i]
          local len = #str
          if len ~= 0 then
            local from = 1
            local cr = find(str, "\r", 1, true)
            local lf = find(str, "\n", 1, true)
            if midCRLF then
              if lf == 1 then
                from = 2
                lf = find(str, "\n", from, true)
              end
              midCRLF = false
            end
            while cr or lf do
              if not cr or (lf and lf < cr) then
                pushLine(sub(str, from, lf - 1))
                from = lf + 1
                lf = find(str, "\n", from, true)
              else
                pushLine(sub(str, from, cr - 1))
                if len == cr then
                  midCRLF = true
                  from = len + 1
                  cr = nil
                else
                  if lf == cr + 1 then
                    from = cr + 2
                  else
                    from = cr + 1
                  end
                  cr = find(str, "\r", from, true)
                  lf = find(str, "\n", from, true)
                end
              end
            end
            builder = builder .. sub(str, from)
          end
        end
        if k == 0 then
          return nil
        end
        out.n = k
        return out
      end

      local pullOrFlush
      local function onChunk(chunk)
        local lines = splitChunk(chunk)
        if lines then
          return exitSucceed(lines)
        end
        return pullOrFlush
      end
      local function onDone(leftover)
        ended, endValue = true, leftover
        if #builder > 0 then
          local last = builder
          builder = ""
          midCRLF = false
          return exitSucceed({ last, n = 1 })
        end
        return Cause.done(leftover)
      end
      pullOrFlush = suspend(function()
        if ended then
          return Cause.done(endValue)
        end
        return Channel.matchPull(pull, onChunk, exitFailCause, onDone)
      end)
      return pullOrFlush
    end)
  end)
end

-- Sequencing (§103.1) ---------------------------------------------------------

---@param stream leffect.Stream
---@param name string
local function checkResult(stream, name)
  if getmetatable(stream) ~= StreamMT then
    error(name .. ": expected a function that returns a stream, got " .. describe(stream), 0)
  end
end

---@param channel leffect.Channel
---@return leffect.Channel
local function channelOf(channel)
  return channel
end

--- Emits `stream`'s elements, then `that`'s. `stream`'s finalizers run before
--- `that` starts (Stream.ts 3941).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.concat(stream, that)
  checkStream(stream, "Stream.concat")
  checkStream(that, "Stream.concat")
  local channels = Channel.fromPull(core.sync(function()
    local stack, top = { that, stream }, 2
    return suspend(function()
      while top > 0 do
        local s = stack[top]
        stack[top] = nil
        top = top - 1
        local parts = concatParts[s]
        if parts then
          stack[top + 1], stack[top + 2] = parts[2], parts[1]
          top = top + 2
        else
          local evaluate = suspended[s]
          if evaluate == nil then
            return exitSucceed(s.channel)
          end
          local ok, result = xpcall(function()
            local inner = evaluate()
            checkResult(inner, "Stream.suspend")
            return inner
          end, runtime.captureDefect)
          if not ok then
            result = Stream.failCause(runtime.defectCause(result))
          end
          top = top + 1
          stack[top] = result
          return exitSucceed(Channel.empty)
        end
      end
      return Cause.done()
    end)
  end))
  local concatenated = fromChannel(Channel.flatMapSequential(channels, channelOf))
  concatParts[concatenated] = { stream, that }
  return concatenated
end

--- Runs `f(a)`'s stream for each element, one after the other (Stream.ts
--- 593). Each inner stream runs in a scope of its own, closed when it ends.
---@param stream leffect.Stream
---@param f fun(a: any): leffect.Stream
---@param options { concurrency: (number|"unbounded")?, bufferSize: integer? }?
---@return leffect.Stream
function Stream.flatMap(stream, f, options)
  checkStream(stream, "Stream.flatMap")
  checkFunction(f, "Stream.flatMap")
  checkOptions(options, "Stream.flatMap")
  local concurrency = options and options.concurrency
  checkConcurrency(concurrency, "Stream.flatMap")
  local elements = Channel.flattenArray(stream.channel)
  if not Channel.isSequential(concurrency) then
    ---@cast options -nil
    return mergeInner(elements, f, "Stream.flatMap", {
      concurrency = concurrency,
      bufferSize = options.bufferSize,
    })
  end
  return fromChannel(Channel.flatMapSequential(elements, function(a)
    local inner = f(a)
    if getmetatable(inner) ~= StreamMT then
      error("Stream.flatMap: expected a function that returns a stream, got " .. describe(inner), 0)
    end
    return inner.channel
  end))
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

-- Errors (§103.3) -------------------------------------------------------------

--- On a failure, any cause but a Done, goes on with `f(cause)`'s stream. The
--- output so far is kept; the failing part's scope closes first (Stream.ts
--- 7614).
---@param stream leffect.Stream
---@param f fun(cause: leffect.Cause): leffect.Stream
---@return leffect.Stream
function Stream.catchCause(stream, f)
  checkStream(stream, "Stream.catchCause")
  checkFunction(f, "Stream.catchCause")
  return fromChannel(Channel.catchCause(stream.channel, function(cause)
    local next = f(cause)
    if getmetatable(next) ~= StreamMT then
      error(
        "Stream.catchCause: expected a function that returns a stream, got " .. describe(next),
        0
      )
    end
    return next.channel
  end))
end

--- On a failure with an error, where `Effect.catchAll` would catch it, goes
--- on with `f(error)`'s stream. v4 names it `catch` (decision 169).
---@param stream leffect.Stream
---@param f fun(err: any): leffect.Stream
---@return leffect.Stream
function Stream.catchAll(stream, f)
  checkStream(stream, "Stream.catchAll")
  checkFunction(f, "Stream.catchAll")
  return Stream.catchCause(stream, function(cause)
    local found, value = Cause.findRecoverableError(cause)
    if found then
      return f(value)
    end
    return Stream.failCause(value)
  end)
end

--- Maps the stream's errors with `f`; a Done stays as it is (Channel.ts
--- 8012).
---@param stream leffect.Stream
---@param f fun(err: any): any
---@return leffect.Stream
function Stream.mapError(stream, f)
  checkStream(stream, "Stream.mapError")
  checkFunction(f, "Stream.mapError")
  local function mapOne(err)
    if Cause.isDone(err) then
      return err
    end
    return f(err)
  end
  return fromChannel(Channel.transformPull(stream.channel, function(pull)
    return exitSucceed(EffectExtra.mapError(pull, mapOne))
  end))
end

--- On a failure with an error, runs `f(error)`, an effect, then fails with
--- the same cause (Channel.ts 6439).
---@param stream leffect.Stream
---@param f fun(err: any): leffect.Effect
---@return leffect.Stream
function Stream.tapError(stream, f)
  checkStream(stream, "Stream.tapError")
  checkFunction(f, "Stream.tapError")
  local function tapOne(err)
    if Cause.isDone(err) then
      return exitVoid
    end
    return core.asVoid(f(err))
  end
  return fromChannel(Channel.transformPull(stream.channel, function(pull)
    return exitSucceed(EffectExtra.tapError(pull, tapOne))
  end))
end

-- Sequencing, more (§103.1) ---------------------------------------------------

--- `flatMap` with each element as the inner stream (Stream.ts 3104).
---@param stream leffect.Stream
---@param options { concurrency: (number|"unbounded")?, bufferSize: integer? }?
---@return leffect.Stream
function Stream.flatten(stream, options)
  checkStream(stream, "Stream.flatten")
  return Stream.flatMap(stream, identity, options)
end

--- Emits each element, a list, as a chunk; empty lists are skipped
--- (Stream.ts 3152, decision 165). A list without `n` is read with `#`.
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.flattenArray(stream)
  checkStream(stream, "Stream.flattenArray")
  return fromChannel(Channel.transformPull(Channel.flattenArray(stream.channel), function(pull)
    local loop
    loop = flatMap(pull, function(list)
      local chunk, n = asChunk(list)
      if n == 0 then
        return loop
      end
      return exitSucceed(chunk)
    end)
    return exitSucceed(loop)
  end))
end

--- With lists for iterables, `flattenArray` (Stream.ts 3846, decision 170).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.flattenIterable(stream)
  checkStream(stream, "Stream.flattenIterable")
  return Stream.flattenArray(stream)
end

--- Emits the list's values, as one chunk, then the stream (Stream.ts 4052).
---@param stream leffect.Stream
---@param list table
---@return leffect.Stream
function Stream.prepend(stream, list)
  checkStream(stream, "Stream.prepend")
  return Stream.concat(fromArray(list, "Stream.prepend"), stream)
end

--- Runs `effect` at the first pull, before the stream is built (Stream.ts
--- 17901).
---@param stream leffect.Stream
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.onStart(stream, effect)
  checkStream(stream, "Stream.onStart")
  checkEffect(effect, "Stream.onStart")
  return fromChannel(Channel.onStart(stream.channel, effect))
end

--- Runs `f(a)`, an effect, on the first element, after its chunk is pulled
--- and before it is emitted (Stream.ts 17983).
---@param stream leffect.Stream
---@param f fun(a: any): leffect.Effect
---@return leffect.Stream
function Stream.onFirst(stream, f)
  checkStream(stream, "Stream.onFirst")
  checkFunction(f, "Stream.onFirst")
  return fromChannel(Channel.onFirst(stream.channel, function(chunk)
    return f(chunk[1])
  end))
end

--- Runs `effect` when the stream ends without failing, before downstream
--- sees the end (Stream.ts 18063).
---@param stream leffect.Stream
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.onEnd(stream, effect)
  checkStream(stream, "Stream.onEnd")
  checkEffect(effect, "Stream.onEnd")
  return fromChannel(Channel.onEnd(stream.channel, effect))
end

-- Errors, more (§103.3) -------------------------------------------------------

---@param inner any
---@param name string
---@return leffect.Channel
local function channelOfResult(inner, name)
  if getmetatable(inner) ~= StreamMT then
    error(name .. ": expected a function that returns a stream, got " .. describe(inner), 0)
  end
  return inner.channel
end

--- On an error for which `predicate(e)` is true, goes on with `f(e)`'s
--- stream; other errors go to `orElse(e)` when given, or fail again
--- (Stream.ts 8351).
---@param stream leffect.Stream
---@param predicate fun(e: any): boolean
---@param f fun(e: any): leffect.Stream
---@param orElse (fun(e: any): leffect.Stream)?
---@return leffect.Stream
function Stream.catchIf(stream, predicate, f, orElse)
  checkStream(stream, "Stream.catchIf")
  checkFunction(predicate, "Stream.catchIf")
  checkFunction(f, "Stream.catchIf")
  if orElse ~= nil then
    checkFunction(orElse, "Stream.catchIf")
  end
  return Stream.catchAll(stream, function(e)
    if predicate(e) then
      return f(e)
    elseif orElse then
      return orElse(e)
    end
    return Stream.fail(e)
  end)
end

--- `catchIf` on an error whose `_tag` is `tag`, or one of a list of tags
--- (Stream.ts 8731).
---@param stream leffect.Stream
---@param tag string|string[]
---@param f fun(e: table): leffect.Stream
---@param orElse (fun(e: any): leffect.Stream)?
---@return leffect.Stream
function Stream.catchTag(stream, tag, f, orElse)
  checkStream(stream, "Stream.catchTag")
  local predicate
  if type(tag) == "table" then
    predicate = function(e)
      if type(e) ~= "table" or e._tag == nil then
        return false
      end
      for i = 1, #tag do
        if tag[i] == e._tag then
          return true
        end
      end
      return false
    end
  else
    predicate = function(e)
      return type(e) == "table" and e._tag ~= nil and e._tag == tag
    end
  end
  return Stream.catchIf(stream, predicate, f, orElse)
end

--- On an error whose `_tag` is a key of `cases`, goes on with
--- `cases[tag](e)`'s stream, as `catchIf` (Stream.ts 8935).
---@param stream leffect.Stream
---@param cases table<string, fun(e: table): leffect.Stream>
---@param orElse (fun(e: any): leffect.Stream)?
---@return leffect.Stream
function Stream.catchTags(stream, cases, orElse)
  checkStream(stream, "Stream.catchTags")
  if type(cases) ~= "table" then
    error("Stream.catchTags: expected a table of handlers, got " .. describe(cases), 2)
  end
  return Stream.catchIf(stream, function(e)
    return type(e) == "table" and type(e._tag) == "string" and cases[e._tag] ~= nil
  end, function(e)
    return cases[e._tag](e)
  end, orElse)
end

--- On a failure with a defect, goes on with `f(defect)`'s stream, the first
--- defect (Stream.ts 7718).
---@param stream leffect.Stream
---@param f fun(defect: any): leffect.Stream
---@return leffect.Stream
function Stream.catchDefect(stream, f)
  checkStream(stream, "Stream.catchDefect")
  checkFunction(f, "Stream.catchDefect")
  return Stream.catchCause(stream, function(cause)
    local found, defect = Cause.findDefect(cause)
    if found then
      return f(defect)
    end
    return Stream.failCause(cause)
  end)
end

--- When the stream ends without emitting, goes on with `f()`'s stream,
--- after the stream's scope closes with a success (Stream.ts 10097).
---@param stream leffect.Stream
---@param f fun(): leffect.Stream
---@return leffect.Stream
function Stream.orElseIfEmpty(stream, f)
  checkStream(stream, "Stream.orElseIfEmpty")
  checkFunction(f, "Stream.orElseIfEmpty")
  return fromChannel(Channel.orElseIfEmpty(stream.channel, function()
    return channelOfResult(f(), "Stream.orElseIfEmpty")
  end))
end

--- On an error, as `catchAll`, emits `f(e)` as a last element and ends
--- (Stream.ts 10185).
---@param stream leffect.Stream
---@param f fun(e: any): any
---@return leffect.Stream
function Stream.orElseSucceed(stream, f)
  checkStream(stream, "Stream.orElseSucceed")
  checkFunction(f, "Stream.orElseSucceed")
  return Stream.catchAll(stream, function(e)
    return Stream.succeed(f(e))
  end)
end

--- On an error, as `catchAll`, ends (Stream.ts 10340).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.ignore(stream)
  checkStream(stream, "Stream.ignore")
  return Stream.catchAll(stream, function()
    return Stream.empty
  end)
end

--- On any failure, ends (Stream.ts 10396).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.ignoreCause(stream)
  checkStream(stream, "Stream.ignoreCause")
  return Stream.catchCause(stream, function()
    return Stream.empty
  end)
end

--- Turns each error into a defect with the same value (Stream.ts 10277).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.orDie(stream)
  checkStream(stream, "Stream.orDie")
  return Stream.catchAll(stream, Stream.die)
end

--- On a failure, runs `f(cause)`, an effect, then fails with the same cause
--- (Stream.ts 7819).
---@param stream leffect.Stream
---@param f fun(cause: leffect.Cause): leffect.Effect
---@return leffect.Stream
function Stream.tapCause(stream, f)
  checkStream(stream, "Stream.tapCause")
  checkFunction(f, "Stream.tapCause")
  return Stream.catchCause(stream, function(cause)
    return Stream.fromEffectDrain(flatMap(f(cause), function()
      return exitFailCause(cause)
    end))
  end)
end

-- Retry (§103.4) --------------------------------------------------------------

--- Runs the stream again after an error, following `policy`, a schedule or a
--- function that returns one (Stream.ts 10454). The schedule starts again
--- whenever an attempt emits its first element; when it ends, the stream
--- fails with the last error. Defects and interrupts are never retried.
---@param stream leffect.Stream
---@param policy leffect.Schedule|fun(identity: function): leffect.Schedule
---@return leffect.Stream
function Stream.retry(stream, policy)
  checkStream(stream, "Stream.retry")
  if type(policy) ~= "function" and not getSchedule().isSchedule(policy) then
    error("Stream.retry: expected a Schedule, got " .. describe(policy), 2)
  end
  return fromChannel(Channel.retry(stream.channel, policy))
end

-- Services and spans (§103.5) -------------------------------------------------

---@param key any
---@param name string
local function checkKey(key, name)
  if not Context.isKey(key) then
    error(name .. ": expected a Context key, got " .. describe(key), 3)
  end
end

--- Builds the layer in the stream's scope when the stream is built, and
--- provides its services to the build and every pull. A Context is provided
--- as `provideContext` (Stream.ts 18239).
---@param stream leffect.Stream
---@param source leffect.Layer|leffect.Context
---@param options { local: boolean? }?
---@return leffect.Stream
function Stream.provide(stream, source, options)
  checkStream(stream, "Stream.provide")
  checkOptions(options, "Stream.provide")
  if Context.isContext(source) then
    ---@cast source leffect.Context
    return fromChannel(Channel.provideContext(stream.channel, source))
  end
  local Layer = require("leffect.layer")
  if not Layer.isLayer(source) then
    error("Stream.provide: expected a Layer or a Context, got " .. describe(source), 2)
  end
  ---@cast source leffect.Layer
  return fromChannel(Channel.provideLayer(stream.channel, source, options))
end

--- Merges `context` over the current one, for the build and every pull.
---@param stream leffect.Stream
---@param context leffect.Context
---@return leffect.Stream
function Stream.provideContext(stream, context)
  checkStream(stream, "Stream.provideContext")
  if not Context.isContext(context) then
    error("Stream.provideContext: expected a Context, got " .. describe(context), 2)
  end
  return fromChannel(Channel.provideContext(stream.channel, context))
end

--- Provides `service` under `key`, for the build and every pull.
---@param stream leffect.Stream
---@param key leffect.Context.Key
---@param service any
---@return leffect.Stream
function Stream.provideService(stream, key, service)
  checkStream(stream, "Stream.provideService")
  checkKey(key, "Stream.provideService")
  return fromChannel(Channel.provideService(stream.channel, key, service))
end

--- Runs `effect` once per run, when the stream is built, and provides its
--- value under `key`.
---@param stream leffect.Stream
---@param key leffect.Context.Key
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.provideServiceEffect(stream, key, effect)
  checkStream(stream, "Stream.provideServiceEffect")
  checkKey(key, "Stream.provideServiceEffect")
  checkEffect(effect, "Stream.provideServiceEffect")
  return fromChannel(Channel.provideServiceEffect(stream.channel, key, effect))
end

--- Provides `f(context)`, computed once when the stream is built.
---@param stream leffect.Stream
---@param f fun(context: leffect.Context): leffect.Context
---@return leffect.Stream
function Stream.updateContext(stream, f)
  checkStream(stream, "Stream.updateContext")
  checkFunction(f, "Stream.updateContext")
  return fromChannel(Channel.updateContext(stream.channel, f))
end

--- Provides `f(service)` under `key`, computed once when the stream is built
--- (Stream.ts 18840).
---@param stream leffect.Stream
---@param key leffect.Context.Key
---@param f fun(service: any): any
---@return leffect.Stream
function Stream.updateService(stream, key, f)
  checkStream(stream, "Stream.updateService")
  checkKey(key, "Stream.updateService")
  checkFunction(f, "Stream.updateService")
  return fromChannel(Channel.updateContext(stream.channel, function(context)
    return Context.add(context, key, f(Context.get(context, key)))
  end))
end

--- Makes a span when the stream is built. It is the parent span of the build
--- and of every pull, and ends with the exit of the stream's own scope
--- (Stream.ts 18935).
---@param stream leffect.Stream
---@param name string
---@param options leffect.SpanOptions?
---@return leffect.Stream
function Stream.withSpan(stream, name, options)
  checkStream(stream, "Stream.withSpan")
  if type(name) ~= "string" then
    error("Stream.withSpan: the name must be a string, got " .. type(name), 2)
  end
  checkOptions(options, "Stream.withSpan")
  local channel = stream.channel
  local makeSpan = Effect.makeSpanScoped(name, options)
  return fromChannel(Channel.fromTransformBracket(function(upstream, scope, forked)
    return flatMap(Scope.provide(makeSpan, forked), function(span)
      return Channel.provideService(channel, Tracer.ParentSpan, span).transform(upstream, scope)
    end)
  end))
end

-- Concurrency (§104) ----------------------------------------------------------

--- `flatMap` that keeps only the newest `options.concurrency` inner streams,
--- 1 by default: when another one would start, the oldest is interrupted,
--- after the new one is built (Stream.ts 2993).
---@param stream leffect.Stream
---@param f fun(a: any): leffect.Stream
---@param options { concurrency: (number|"unbounded")?, bufferSize: integer? }?
---@return leffect.Stream
function Stream.switchMap(stream, f, options)
  checkStream(stream, "Stream.switchMap")
  checkFunction(f, "Stream.switchMap")
  checkOptions(options, "Stream.switchMap")
  local concurrency = options and options.concurrency
  checkConcurrency(concurrency, "Stream.switchMap")
  return mergeInner(Channel.flattenArray(stream.channel), f, "Stream.switchMap", {
    concurrency = concurrency or 1,
    bufferSize = options and options.bufferSize,
    switch = true,
  })
end

--- The streams of a list, `options.concurrency` at once, which is required
--- (Stream.ts 4744).
---@param streams leffect.Stream[]
---@param options { concurrency: number|"unbounded", bufferSize: integer? }
---@return leffect.Stream
function Stream.mergeAll(streams, options)
  checkList(streams, "Stream.mergeAll")
  if type(options) ~= "table" or options.concurrency == nil then
    error("Stream.mergeAll: options.concurrency is required", 2)
  end
  checkConcurrency(options.concurrency, "Stream.mergeAll")
  return Stream.flatten(fromArray(streams, "Stream.mergeAll"), options)
end

local haltStrategies = { both = true, left = true, right = true, either = true }

--- Runs both streams at once and emits their chunks as they arrive. With
--- `options.haltStrategy`, "both" (the default), "left", "right" or
--- "either", decides which end ends the output (Stream.ts 4136).
---@param stream leffect.Stream
---@param that leffect.Stream
---@param options { haltStrategy: ("both"|"left"|"right"|"either")? }?
---@return leffect.Stream
function Stream.merge(stream, that, options)
  checkStream(stream, "Stream.merge")
  checkStream(that, "Stream.merge")
  checkOptions(options, "Stream.merge")
  local strategy = options and options.haltStrategy
  if strategy ~= nil and not haltStrategies[strategy] then
    error(
      'Stream.merge: haltStrategy must be "both", "left", "right" or "either", got '
        .. describe(strategy),
      2
    )
  end
  return fromChannel(Channel.merge(stream.channel, that.channel, strategy))
end

--- Runs `effect` alongside the stream: its value is dropped, its failure
--- fails the output, and the stream's end interrupts it (Stream.ts 4253).
---@param stream leffect.Stream
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.mergeEffect(stream, effect)
  checkStream(stream, "Stream.mergeEffect")
  checkEffect(effect, "Stream.mergeEffect")
  return fromChannel(Channel.merge(stream.channel, Stream.fromEffectDrain(effect).channel, "left"))
end

--- Emits `left`'s elements while `right` runs; `right`'s are dropped. The
--- output ends with `left` (Stream.ts 4505).
---@param left leffect.Stream
---@param right leffect.Stream
---@return leffect.Stream
function Stream.mergeLeft(left, right)
  checkStream(left, "Stream.mergeLeft")
  checkStream(right, "Stream.mergeLeft")
  return Stream.mergeEffect(left, Stream.runDrain(right))
end

--- Emits `right`'s elements while `left` runs; `left`'s are dropped. The
--- output ends with `right` (Stream.ts 4618).
---@param left leffect.Stream
---@param right leffect.Stream
---@return leffect.Stream
function Stream.mergeRight(left, right)
  checkStream(left, "Stream.mergeRight")
  checkStream(right, "Stream.mergeRight")
  return Stream.mergeEffect(right, Stream.runDrain(left))
end

---@param options any
---@param name string
---@return number|"unbounded" capacity
---@return string? strategy
local function bufferOptions(options, name)
  if type(options) ~= "table" then
    error(name .. ": expected an options table, got " .. describe(options), 3)
  end
  local capacity = options.capacity
  if capacity ~= "unbounded" and type(capacity) ~= "number" then
    error(name .. ': capacity must be a number or "unbounded", got ' .. describe(capacity), 3)
  end
  local strategy = options.strategy
  if
    strategy ~= nil
    and strategy ~= "suspend"
    and strategy ~= "dropping"
    and strategy ~= "sliding"
  then
    error(
      name .. ': strategy must be "suspend", "dropping" or "sliding", got ' .. describe(strategy),
      3
    )
  end
  if capacity == "unbounded" then
    strategy = nil
  end
  return capacity, strategy
end

--- Runs the stream ahead of its consumer on a fiber, into a queue whose
--- capacity counts elements; each pull takes everything queued (Stream.ts
--- 7384).
---@param stream leffect.Stream
---@param options { capacity: number|"unbounded", strategy: ("suspend"|"dropping"|"sliding")? }
---@return leffect.Stream
function Stream.buffer(stream, options)
  checkStream(stream, "Stream.buffer")
  local capacity, strategy = bufferOptions(options, "Stream.buffer")
  return fromChannel(Channel.bufferArray(stream.channel, capacity, strategy))
end

--- `buffer` whose queue counts chunks, which keep their boundaries
--- (Stream.ts 7499).
---@param stream leffect.Stream
---@param options { capacity: number|"unbounded", strategy: ("suspend"|"dropping"|"sliding")? }
---@return leffect.Stream
function Stream.bufferArray(stream, options)
  checkStream(stream, "Stream.bufferArray")
  local capacity, strategy = bufferOptions(options, "Stream.bufferArray")
  return fromChannel(Channel.buffer(stream.channel, capacity, strategy))
end

--- Joins two fibers: fails with the first failure, without interrupting the
--- other, or succeeds with both values (v4's `Fiber.joinAll`).
---@param a leffect.Fiber
---@param b leffect.Fiber
---@return leffect.Effect
local function joinBoth(a, b)
  return core.async(function(resume)
    local values, count, finished = {}, 0, false
    local removers = {}
    local function stop()
      finished = true
      for i = 1, 2 do
        if removers[i] then
          removers[i]()
        end
      end
    end
    local function observe(i, fiber)
      removers[i] = fiber:addObserver(function(exit)
        if finished then
          return
        end
        if exit._tag == "Failure" then
          stop()
          resume(exit)
          return
        end
        values[i] = exit.value
        count = count + 1
        if count == 2 then
          finished = true
          resume(exitSucceed(values))
        end
      end)
    end
    observe(1, a)
    observe(2, b)
    return stop
  end)
end

--- Pairs the chunks of two streams with `f(leftChunk, rightChunk)`, which
--- returns the output chunk and the leftover of each side (Stream.ts 5175).
--- A pull with no leftover on either side pulls both, each on a fiber.
---@param left leffect.Stream
---@param right leffect.Stream
---@param f fun(l: table, r: table): table, table?, table?
---@return leffect.Stream
local function zipWithArray(left, right, f)
  return fromChannel(Channel.fromTransformBracket(function(_, scope)
    return flatMap(Channel.toPullScoped(left.channel, scope), function(pullLeft)
      return map(Channel.toPullScoped(right.channel, scope), function(pullRight)
        local pullBoth = flatMap(Effect.forkIn(pullLeft, scope), function(fiberLeft)
          return flatMap(Effect.forkIn(pullRight, scope), function(fiberRight)
            return joinBoth(fiberLeft, fiberRight)
          end)
        end)
        local leftArray, rightArray
        return suspend(function()
          local both
          if leftArray then
            local l = leftArray
            both = map(pullRight, function(r)
              return { l, r }
            end)
          elseif rightArray then
            local r = rightArray
            both = map(pullLeft, function(l)
              return { l, r }
            end)
          else
            both = pullBoth
          end
          return map(both, function(pair)
            local output, leftoverLeft, leftoverRight = f(pair[1], pair[2])
            leftArray, rightArray = leftoverLeft, leftoverRight
            return output
          end)
        end)
      end)
    end)
  end))
end

--- Pairs the elements of two streams by position and emits `f(a, b)`
--- (Stream.ts 5062). Each output chunk holds as many pairs as both current
--- chunks can give. The output ends when a side it needs ends.
---@param stream leffect.Stream
---@param that leffect.Stream
---@param f fun(a: any, b: any): any
---@return leffect.Stream
function Stream.zipWith(stream, that, f)
  checkStream(stream, "Stream.zipWith")
  checkStream(that, "Stream.zipWith")
  checkFunction(f, "Stream.zipWith")
  return Stream.suspend(function()
    local leftIndex, rightIndex = 0, 0
    return zipWithArray(stream, that, function(leftArr, rightArr)
      local length = leftArr.n - leftIndex
      if rightArr.n - rightIndex < length then
        length = rightArr.n - rightIndex
      end
      local output = { n = length }
      for i = 1, length do
        output[i] = f(leftArr[leftIndex + i], rightArr[rightIndex + i])
      end
      leftIndex = leftIndex + length
      rightIndex = rightIndex + length
      ---@type table?, table?
      local leftover, rightover = leftArr, rightArr
      if leftIndex == leftArr.n then
        leftIndex, leftover = 0, nil
      end
      if rightIndex == rightArr.n then
        rightIndex, rightover = 0, nil
      end
      return output, leftover, rightover
    end)
  end)
end

--- Pairs the elements of two streams as lists `{ a, b }` (Stream.ts 5339).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.zip(stream, that)
  checkStream(stream, "Stream.zip")
  checkStream(that, "Stream.zip")
  return Stream.zipWith(stream, that, function(a, b)
    return { a, b }
  end)
end

-- Queues and pubsubs (§104.7) -------------------------------------------------

--- Offers each chunk to the queue, then finishes it, or fails it with the
--- stream's cause. Never fails (Channel.ts 12021).
---@param stream leffect.Stream
---@param queue leffect.Queue
---@return leffect.Effect
function Stream.runIntoQueue(stream, queue)
  checkStream(stream, "Stream.runIntoQueue")
  if not Queue.isQueue(queue) then
    error("Stream.runIntoQueue: expected a Queue, got " .. describe(queue), 2)
  end
  local channel = stream.channel
  return runtime.uninterruptibleMask(function(restore)
    local run = Channel.runForEach(channel, function(chunk)
      return Queue.offerAll(queue, chunk)
    end)
    return flatMap(core.exit(restore(run)), function(exit)
      if exit._tag == "Success" then
        Queue.finishUnsafe(queue)
      else
        Queue.failCauseUnsafe(queue, exit.cause)
      end
      return exitVoid
    end)
  end)
end

--- An effect that needs a Scope: makes a queue, forks a fiber in the scope
--- that runs the stream into it, and succeeds with the queue. The scope's
--- close shuts the queue down (Stream.ts 21158).
---@param stream leffect.Stream
---@param options { capacity: number|"unbounded", strategy: ("suspend"|"dropping"|"sliding")? }
---@return leffect.Effect
function Stream.toQueue(stream, options)
  checkStream(stream, "Stream.toQueue")
  local capacity, strategy = bufferOptions(options, "Stream.toQueue")
  local make
  if capacity == "unbounded" then
    make = Queue.unbounded()
  else
    ---@cast capacity number
    make = Queue.make({ capacity = capacity, strategy = strategy })
  end
  return flatMap(Effect.scope, function(scope)
    return flatMap(make, function(queue)
      return flatMap(Scope.addFinalizer(scope, Queue.shutdown(queue)), function()
        return map(Effect.forkIn(Stream.runIntoQueue(stream, queue), scope), function()
          return queue
        end)
      end)
    end)
  end)
end

--- Publishes each chunk's elements. With `options.shutdownOnEnd`, shuts the
--- PubSub down at the end (Channel.ts 12585).
---@param stream leffect.Stream
---@param pubsub leffect.PubSub
---@param options { shutdownOnEnd: boolean? }?
---@return leffect.Effect
function Stream.runIntoPubSub(stream, pubsub, options)
  checkStream(stream, "Stream.runIntoPubSub")
  if not PubSub.isPubSub(pubsub) then
    error("Stream.runIntoPubSub: expected a PubSub, got " .. describe(pubsub), 2)
  end
  checkOptions(options, "Stream.runIntoPubSub")
  local run = Channel.runForEach(stream.channel, function(chunk)
    return PubSub.publishAll(pubsub, chunk)
  end)
  if options and options.shutdownOnEnd == true then
    return Effect.ensuring(run, PubSub.shutdown(pubsub))
  end
  return run
end

--- An effect that needs a Scope: makes a PubSub, forks a fiber in the scope
--- that publishes the stream to it, and succeeds with the PubSub. With
--- `shutdownOnEnd`, true by default, the PubSub shuts down when the stream
--- ends, fails or is stopped (Stream.ts 20896).
---@param stream leffect.Stream
---@param options { capacity: number|"unbounded", strategy: string?, replay: integer?, shutdownOnEnd: boolean? }
---@return leffect.Effect
function Stream.toPubSub(stream, options)
  checkStream(stream, "Stream.toPubSub")
  local capacity, strategy = bufferOptions(options, "Stream.toPubSub")
  local make
  if capacity == "unbounded" then
    make = PubSub.unbounded({ replay = options.replay })
  else
    local hubOptions = { capacity = capacity, replay = options.replay }
    if strategy == "dropping" then
      make = PubSub.dropping(hubOptions)
    elseif strategy == "sliding" then
      make = PubSub.sliding(hubOptions)
    else
      make = PubSub.bounded(hubOptions)
    end
  end
  local shutdownOnEnd = options.shutdownOnEnd ~= false
  return flatMap(Effect.acquireRelease(make, PubSub.shutdown), function(pubsub)
    local publish = Stream.runIntoPubSub(stream, pubsub, { shutdownOnEnd = shutdownOnEnd })
    return map(Effect.forkScoped(publish), function()
      return pubsub
    end)
  end)
end

-- Time (§105.1 to §105.4) -----------------------------------------------------

local function resolveSchedule(policy, name)
  local schedule = policy
  if type(policy) == "function" then
    schedule = policy(identity)
  end
  if not getSchedule().isSchedule(schedule) then
    error(name .. ": expected a Schedule, got " .. describe(policy), 3)
  end
  return schedule
end

--- Runs the stream, then again after each delay of the schedule, until the
--- schedule ends; the schedule's input is the run's end value (Stream.ts
--- 3297). `policy` is a schedule, or a function that returns one.
---@param stream leffect.Stream
---@param policy leffect.Schedule|fun(identity: function): leffect.Schedule
---@return leffect.Stream
function Stream.repeat_(stream, policy)
  checkStream(stream, "Stream.repeat_")
  local schedule = resolveSchedule(policy, "Stream.repeat_")
  return fromChannel(Channel.repeat_(stream.channel, schedule))
end

--- Runs the stream again each time it ends (Stream.ts 3823).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.forever(stream)
  checkStream(stream, "Stream.forever")
  return fromChannel(Channel.forever(stream.channel))
end

--- Pulls an element, sleeps the schedule's next delay with the element as
--- input, then emits it. When the schedule ends, the element just pulled is
--- dropped and the stream ends, with the schedule's output (Stream.ts 3394).
---@param stream leffect.Stream
---@param schedule leffect.Schedule
---@return leffect.Stream
function Stream.schedule(stream, schedule)
  checkStream(stream, "Stream.schedule")
  if not getSchedule().isSchedule(schedule) then
    error("Stream.schedule: expected a Schedule, got " .. describe(schedule), 2)
  end
  local elements = Channel.flattenArray(stream.channel)
  local scheduled = Channel.transformPull(elements, function(pull)
    return map(getSchedule().toStepWithSleep(schedule), function(step)
      return EffectExtra.tap(pull, step)
    end)
  end)
  return fromChannel(Channel.map(scheduled, singleton))
end

--- Each pull sleeps the schedule's next delay, then emits its output. When
--- the schedule ends, the stream ends (Stream.ts 1368).
---@param schedule leffect.Schedule
---@return leffect.Stream
function Stream.fromSchedule(schedule)
  if not getSchedule().isSchedule(schedule) then
    error("Stream.fromSchedule: expected a Schedule, got " .. describe(schedule), 2)
  end
  return Stream.fromPull(map(getSchedule().toStepWithSleep(schedule), function(step)
    return Channel.catchDone(map(step(nil), singleton), done)
  end))
end

--- Emits nil at once, then nil again each time a pull has slept `interval`
--- from its own start (Stream.ts 538).
---@param interval leffect.Duration.Input
---@return leffect.Stream
function Stream.tick(interval)
  local element = exitSucceed(singleton(nil))
  local delayed = Effect.delay(element, interval)
  return Stream.fromPull(core.sync(function()
    local first = true
    return suspend(function()
      if first then
        first = false
        return element
      end
      return delayed
    end)
  end))
end

-- Marks the defect that ends a timed-out pull (Stream.ts 3641).
local TIMEOUT = setmetatable({}, {
  __tostring = function()
    return "Stream timeout"
  end,
})

--- Limits each pull: when a pull of the stream takes longer than
--- `options.duration`, the stream is interrupted and the output goes on with
--- `options.orElse()`, a stream (Stream.ts 3565).
---@param stream leffect.Stream
---@param options { duration: leffect.Duration.Input, orElse: fun(): leffect.Stream }
---@return leffect.Stream
function Stream.timeoutOrElse(stream, options)
  checkStream(stream, "Stream.timeoutOrElse")
  if type(options) ~= "table" then
    error("Stream.timeoutOrElse: expected an options table, got " .. describe(options), 2)
  end
  checkFunction(options.orElse, "Stream.timeoutOrElse")
  local duration = Duration.fromInputUnsafe(options.duration)
  local orElse = options.orElse
  if not Duration.isFinite(duration) then
    return stream
  elseif Duration.isZero(duration) then
    return Stream.suspend(orElse)
  end
  local durationMs = Duration.toMillis(duration)
  local timed = fromChannel(Channel.fromTransform(function(upstream, scope)
    return core.withFiber(function(fiber)
      local clock = Context.get(fiber.context, Clock.Clock)
      local deadline
      local latch = Latch.makeUnsafe(false)
      local limited = Stream.transformPull(stream, function(pull)
        local started = suspend(function()
          deadline = clock:currentTimeMillisUnsafe() + durationMs
          Latch.openUnsafe(latch)
          return pull
        end)
        return exitSucceed(map(started, function(chunk)
          Latch.closeUnsafe(latch)
          deadline = nil
          return chunk
        end))
      end)
      local watchdog
      watchdog = flatMap(Latch.await(latch), function()
        if deadline == nil then
          return watchdog
        end
        return flatMap(Effect.sleep(deadline - clock:currentTimeMillisUnsafe()), function()
          if deadline == nil or deadline - clock:currentTimeMillisUnsafe() > 0 then
            return watchdog
          end
          return exitFailCause(Cause.die(TIMEOUT))
        end)
      end)
      local merged =
        Channel.merge(limited.channel, Stream.fromEffectDrain(watchdog).channel, "left")
      return merged.transform(upstream, scope)
    end)
  end))
  return Stream.catchCause(timed, function(cause)
    local found, defect = Cause.findDefect(cause)
    if found and defect == TIMEOUT then
      return orElse()
    end
    return Stream.failCause(cause)
  end)
end

local function emptyStream()
  return Stream.empty
end

--- `timeoutOrElse` with an empty stream: the output ends when a pull times
--- out (Stream.ts 3480).
---@param stream leffect.Stream
---@param duration leffect.Duration.Input
---@return leffect.Stream
function Stream.timeout(stream, duration)
  checkStream(stream, "Stream.timeout")
  return Stream.timeoutOrElse(stream, { duration = duration, orElse = emptyStream })
end

--- Runs `effect` on its own fiber from the first pull. When it succeeds, the
--- output ends at once; when it fails, the output fails (Channel.ts 9970).
---@param stream leffect.Stream
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.interruptWhen(stream, effect)
  checkStream(stream, "Stream.interruptWhen")
  checkEffect(effect, "Stream.interruptWhen")
  local signal = Channel.fromPull(exitSucceed(flatMap(effect, Cause.done)))
  return fromChannel(Channel.merge(stream.channel, signal, "either"))
end

--- Forks `effect` when the stream is built, and looks at its exit when a
--- pull starts: a success ends the output, a failure fails it (Channel.ts
--- 10038).
---@param stream leffect.Stream
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.haltWhen(stream, effect)
  checkStream(stream, "Stream.haltWhen")
  checkEffect(effect, "Stream.haltWhen")
  local channel = stream.channel
  return fromChannel(Channel.fromTransformBracket(function(upstream, scope, forked)
    return flatMap(channel.transform(upstream, scope), function(pull)
      return map(Effect.forkIn(effect, forked), function(fiber)
        return suspend(function()
          local exit = fiber.exit
          if exit == nil then
            return pull
          elseif exit._tag == "Failure" then
            return exit
          end
          return Cause.done(exit.value)
        end)
      end)
    end)
  end))
end

--- Runs a sink on a stream's pull, with the stream's failures hidden from
--- the sink as defects and restored after it (§100.3).
---@param sink leffect.Sink
---@param upstream leffect.Effect
---@param scope leffect.Scope
---@return leffect.Effect
local function runSink(sink, upstream, scope)
  return Channel.restoreUpstreamFailure(
    sink.transform(Channel.upstreamFailureToDefect(upstream), scope)
  )
end

-- Group A: more sources and runners (§107.1) ----------------------------------

--- Runs the effect, emits its list as `fromIterable` does, and runs it again,
--- forever. An effect that fails with Done ends the stream (Stream.ts 1075).
---@param effect leffect.Effect
---@return leffect.Stream
function Stream.fromIterableEffectRepeat(effect)
  checkEffect(effect, "Stream.fromIterableEffectRepeat")
  return Stream.flatMap(Stream.fromEffectRepeat(effect), function(list)
    return Stream.fromIterable(list)
  end)
end

--- Runs `effect` when the stream is built and emits its value at once. Each
--- later pull steps the schedule with the previous value, sleeps, and runs
--- `effect` with the step's metadata as `Schedule.CurrentMetadata`
--- (Stream.ts 498).
---@param effect leffect.Effect
---@param schedule leffect.Schedule
---@return leffect.Stream
function Stream.fromEffectSchedule(effect, schedule)
  checkEffect(effect, "Stream.fromEffectSchedule")
  if not getSchedule().isSchedule(schedule) then
    error("Stream.fromEffectSchedule: expected a Schedule, got " .. describe(schedule), 2)
  end
  local CurrentMetadata = getSchedule().CurrentMetadata
  return Stream.fromPull(flatMap(getSchedule().toStepWithMetadata(schedule), function(step)
    local first = Effect.provideService(effect, CurrentMetadata, CurrentMetadata.defaultValue())
    return map(first, function(value)
      local s, initial = value, true
      local pull = map(
        flatMap(
          suspend(function()
            return step(s)
          end),
          function(meta)
            return Effect.provideService(effect, CurrentMetadata, meta)
          end
        ),
        function(nextValue)
          s = nextValue
          return singleton(nextValue)
        end
      )
      return suspend(function()
        if initial then
          initial = false
          return exitSucceed(singleton(s))
        end
        return pull
      end)
    end)
  end))
end

---@param options any
---@param name string
---@return leffect.Effect An effect of a PubSub, shut down with the scope.
local function makePubSub(options, name)
  local capacity, strategy = bufferOptions(options, name)
  local make
  if capacity == "unbounded" then
    make = PubSub.unbounded({ replay = options.replay })
  else
    local hubOptions = { capacity = capacity, replay = options.replay }
    if strategy == "dropping" then
      make = PubSub.dropping(hubOptions)
    elseif strategy == "sliding" then
      make = PubSub.sliding(hubOptions)
    else
      make = PubSub.bounded(hubOptions)
    end
  end
  return Effect.acquireRelease(make, PubSub.shutdown)
end

--- An effect that needs a Scope: makes a PubSub of takes, and forks a fiber
--- that publishes each chunk as one take, then ends the PubSub with the
--- stream's exit (Stream.ts 21029).
---@param stream leffect.Stream
---@param options { capacity: number|"unbounded", strategy: string?, replay: integer? }
---@return leffect.Effect
function Stream.toPubSubTake(stream, options)
  checkStream(stream, "Stream.toPubSubTake")
  local channel = stream.channel
  return flatMap(makePubSub(options, "Stream.toPubSubTake"), function(pubsub)
    local publish = Channel.runForEach(channel, function(chunk)
      return PubSub.publish(pubsub, chunk)
    end)
    local run = core.onExit(publish, function(exit)
      return PubSub.finish(pubsub, exit)
    end)
    return map(Effect.forkScoped(run), function()
      return pubsub
    end)
  end)
end

---@param effect leffect.Effect An effect of a take.
---@return leffect.Channel
local function fromEffectTake(effect)
  return Channel.fromPull(exitSucceed(flatMap(effect, Take.toPull)))
end

--- Subscribes at the first pull and emits the takes: a chunk is emitted, a
--- success ends the stream, a failure fails it (Stream.ts 1259).
---@param pubsub leffect.PubSub
---@return leffect.Stream
function Stream.fromPubSubTake(pubsub)
  if not PubSub.isPubSub(pubsub) then
    error("Stream.fromPubSubTake: expected a PubSub, got " .. describe(pubsub), 2)
  end
  return fromChannel(Channel.unwrap(map(PubSub.subscribe(pubsub), function(subscription)
    return fromEffectTake(PubSub.take(subscription))
  end)))
end

--- Reads a stream of takes: a chunk is emitted, a success ends the stream, a
--- failure fails it (Stream.ts 3913).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.flattenTake(stream)
  checkStream(stream, "Stream.flattenTake")
  return fromChannel(Channel.mapEffectSequential(Channel.flattenArray(stream.channel), Take.toPull))
end

--- An effect that needs a Scope: runs the sink on the start of the stream
--- and succeeds with `{ value, rest }`: the sink's value, and a stream that
--- goes on from the same pull, after the sink's leftover (Stream.ts 7266).
---@param stream leffect.Stream
---@param sink leffect.Sink
---@return leffect.Effect
function Stream.peel(stream, sink)
  checkStream(stream, "Stream.peel")
  if not Sink.isSink(sink) then
    error("Stream.peel: expected a sink, got " .. describe(sink), 2)
  end
  return flatMap(Channel.toPull(stream.channel), function(originalPull)
    local cause
    local pull = core.catchCause(originalPull, function(c)
      cause = c
      return exitFailCause(c)
    end)
    local ended = Effect.scopedWith(function(scope)
      return runSink(sink, pull, scope)
    end)
    return map(ended, function(e)
      local rest = Stream.empty
      if not cause then
        rest = Stream.fromPull(exitSucceed(originalPull))
      end
      if e[2] then
        rest = Stream.concat(fromArray(e[2], "Stream.peel"), rest)
      end
      return { e[1], rest }
    end)
  end)
end

-- Group B: more operators (§107.2) --------------------------------------------

--- Hands each chunk to the sink, which runs on a fiber, and emits the chunk
--- once the sink took it. At the end, waits for the sink. The sink's failure
--- fails the stream (Stream.ts 2717).
---@param stream leffect.Stream
---@param sink leffect.Sink
---@return leffect.Stream
function Stream.tapSink(stream, sink)
  checkStream(stream, "Stream.tapSink")
  if not Sink.isSink(sink) then
    error("Stream.tapSink: expected a sink, got " .. describe(sink), 2)
  end
  return Stream.transformPullBracket(stream, function(pull, _, scope)
    local upstreamLatch = Latch.makeUnsafe(false)
    local sinkLatch = Latch.makeUnsafe(false)
    local chunk
    local causeSink
    local sinkDone, streamDone = false, false
    local sinkUpstream = Latch.whenOpen(
      upstreamLatch,
      suspend(function()
        if chunk then
          local arr = chunk
          chunk = nil
          if not streamDone then
            Latch.closeUnsafe(upstreamLatch)
          end
          return Effect.as(Latch.open(sinkLatch), arr)
        end
        return Cause.done()
      end)
    )
    local runningSink = core.onExit(
      suspend(function()
        return sink.transform(sinkUpstream, scope)
      end),
      function(exit)
        sinkDone = true
        if exit._tag == "Failure" then
          causeSink = exit.cause
        end
        return Latch.open(sinkLatch)
      end
    )
    local pullAndOffer = Channel.catchDone(
      flatMap(pull, function(next)
        if causeSink then
          return exitFailCause(causeSink)
        elseif sinkDone then
          return exitSucceed(next)
        end
        chunk = next
        Latch.closeUnsafe(sinkLatch)
        Latch.openUnsafe(upstreamLatch)
        return Effect.as(Latch.await(sinkLatch), next)
      end),
      function()
        if causeSink then
          return exitFailCause(causeSink)
        elseif sinkDone then
          return Cause.done()
        end
        streamDone = true
        Latch.closeUnsafe(sinkLatch)
        Latch.openUnsafe(upstreamLatch)
        return flatMap(Latch.await(sinkLatch), function()
          if causeSink then
            return exitFailCause(causeSink)
          end
          return Cause.done()
        end)
      end
    )
    return map(Effect.forkIn(runningSink, scope), function()
      return suspend(function()
        if causeSink then
          return exitFailCause(causeSink)
        elseif sinkDone then
          return pull
        end
        return pullAndOffer
      end)
    end)
  end)
end

--- Emits `stream`, while `that` runs on a fiber and its elements are dropped
--- (Stream.ts 3206).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.drainFork(stream, that)
  checkStream(stream, "Stream.drainFork")
  checkStream(that, "Stream.drainFork")
  return Stream.mergeEffect(stream, Stream.runDrain(that))
end

--- Runs the sink on the stream and emits only its leftover, as one chunk
--- (Stream.ts 16521).
---@param stream leffect.Stream
---@param sink leffect.Sink
---@return leffect.Stream
function Stream.pipeThrough(stream, sink)
  checkStream(stream, "Stream.pipeThrough")
  if not Sink.isSink(sink) then
    error("Stream.pipeThrough: expected a sink, got " .. describe(sink), 2)
  end
  local piped = Channel.pipeToOrFail(stream.channel, Sink._toChannel(sink))
  return fromChannel(Channel.concatWith(piped, function(e)
    if e[2] then
      return Channel.succeed(e[2])
    end
    return Channel.empty
  end))
end

--- Puts `separator` between adjacent elements, across chunks too (Stream.ts
--- 17022).
---@param stream leffect.Stream
---@param separator any
---@return leffect.Stream
function Stream.intersperse(stream, separator)
  checkStream(stream, "Stream.intersperse")
  return Stream.mapArray(stream, function(chunk, i)
    local out, k = {}, 0
    if i > 1 then
      k = 1
      out[1] = separator
    end
    for j = 1, chunk.n do
      k = k + 1
      out[k] = chunk[j]
      if j < chunk.n then
        k = k + 1
        out[k] = separator
      end
    end
    out.n = k
    return out
  end)
end

--- Emits `options.start`, the elements with `options.middle` between them,
--- then `options.end_` (Stream.ts 17109).
---@param stream leffect.Stream
---@param options { start: any, middle: any, end_: any }
---@return leffect.Stream
function Stream.intersperseAffixes(stream, options)
  checkStream(stream, "Stream.intersperseAffixes")
  if type(options) ~= "table" then
    error("Stream.intersperseAffixes: expected an options table, got " .. describe(options), 2)
  end
  return Stream.succeed(options.start)
    :concat(Stream.intersperse(stream, options.middle))
    :concat(Stream.succeed(options.end_))
end

--- Emits the success values of `filter(a)` until the first failure
--- (Stream.ts 11597).
---@param stream leffect.Stream
---@param filter fun(a: any): leffect.Result
---@return leffect.Stream
function Stream.takeWhileFilter(stream, filter)
  checkStream(stream, "Stream.takeWhileFilter")
  checkFunction(filter, "Stream.takeWhileFilter")
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local ended = false
      local pump
      pump = flatMap(
        suspend(function()
          if ended then
            return Cause.done()
          end
          return pull
        end),
        function(chunk)
          local out, k = {}, 0
          for j = 1, chunk.n do
            local result = filter(chunk[j])
            if result._tag == "Failure" then
              ended = true
              break
            end
            k = k + 1
            out[k] = result.success
          end
          if k > 0 then
            out.n = k
            return exitSucceed(out)
          elseif ended then
            return Cause.done()
          end
          return pump
        end
      )
      return pump
    end)
  end)
end

--- Drops elements while `filter(a)` succeeds, then emits the rest unchanged
--- (Stream.ts 12176).
---@param stream leffect.Stream
---@param filter fun(a: any): leffect.Result
---@return leffect.Stream
function Stream.dropWhileFilter(stream, filter)
  checkStream(stream, "Stream.dropWhileFilter")
  checkFunction(filter, "Stream.dropWhileFilter")
  return dropWhile(stream, function(a)
    return filter(a)._tag == "Success"
  end)
end

---@param values table A list from the caller.
---@return table The values of `mapAccum`'s channel: one chunk, or none.
local function oneChunk(values)
  local chunk, n = asChunk(values)
  if n == 0 then
    return NO_VALUES
  end
  return { chunk, n = 1 }
end

--- `mapAccum` on whole chunks: `f(state, chunk)` returns `{ state2, values }`
--- (Stream.ts 13481).
---@param stream leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, chunk: table): table
---@param options { onHalt: (fun(state: any): table)? }?
---@return leffect.Stream
function Stream.mapAccumArray(stream, initial, f, options)
  checkStream(stream, "Stream.mapAccumArray")
  checkFunction(initial, "Stream.mapAccumArray")
  checkFunction(f, "Stream.mapAccumArray")
  checkOptions(options, "Stream.mapAccumArray")
  return fromChannel(Channel.mapAccum(stream.channel, initial, function(state, chunk)
    local pair = f(state, chunk)
    return { pair[1], oneChunk(pair[2]) }
  end, chunkOnHalt(options and options.onHalt)))
end

--- `mapAccumArray` with an effectful `f` (Stream.ts 13789).
---@param stream leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, chunk: table): leffect.Effect
---@param options { onHalt: (fun(state: any): table)? }?
---@return leffect.Stream
function Stream.mapAccumArrayEffect(stream, initial, f, options)
  checkStream(stream, "Stream.mapAccumArrayEffect")
  checkFunction(initial, "Stream.mapAccumArrayEffect")
  checkFunction(f, "Stream.mapAccumArrayEffect")
  checkOptions(options, "Stream.mapAccumArrayEffect")
  return fromChannel(Channel.mapAccum(stream.channel, initial, function(state, chunk)
    return map(f(state, chunk), function(pair)
      return { pair[1], oneChunk(pair[2]) }
    end)
  end, chunkOnHalt(options and options.onHalt)))
end

--- Runs the stream to its end and emits one element, the list of all its
--- elements (Stream.ts 16612).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.collect(stream)
  checkStream(stream, "Stream.collect")
  return Stream.fromEffect(Stream.runCollect(stream))
end

--- For each chunk, emits a new list of every element so far (Stream.ts
--- 16639).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.accumulate(stream)
  checkStream(stream, "Stream.accumulate")
  return Stream.mapAccumArray(stream, emptyList, function(acc, chunk)
    local combined = { n = acc.n + chunk.n }
    for i = 1, acc.n do
      combined[i] = acc[i]
    end
    for i = 1, chunk.n do
      combined[acc.n + i] = chunk[i]
    end
    return { combined, { combined, n = 1 } }
  end)
end

--- Windows of `size` elements whose starts are `step` apart (Stream.ts
--- 12735). A last partial window is emitted only if no window was, or if
--- more than `size - step` elements remain.
---@param stream leffect.Stream
---@param size number
---@param step number
---@return leffect.Stream
function Stream.slidingSize(stream, size, step)
  checkStream(stream, "Stream.slidingSize")
  local windowSize = normalizeNonEmpty(size)
  local stepSize = normalizeNonEmpty(step)
  return Stream.transformPull(stream, function(upstream)
    return core.sync(function()
      local halted
      local list, first, last = {}, 1, 0
      local emitted, skip = false, 0
      local function length()
        return last - first + 1
      end
      local function drop(count)
        for _ = 1, math.min(count, length()) do
          list[first] = nil
          first = first + 1
        end
      end
      local function window(count)
        local out = { n = count }
        for i = 1, count do
          out[i] = list[first + i - 1]
        end
        return out
      end
      local pull
      pull = EffectExtra.matchCauseEffect(upstream, function(chunk)
        for i = 1, chunk.n do
          last = last + 1
          list[last] = chunk[i]
        end
        if skip > 0 then
          local len = length()
          drop(skip)
          skip = math.max(0, skip - len)
        end
        if length() < windowSize then
          return pull
        end
        emitted = true
        local windows, k = {}, 0
        while length() >= windowSize do
          k = k + 1
          windows[k] = window(windowSize)
          local len = length()
          drop(stepSize)
          skip = math.max(0, stepSize - len)
        end
        windows.n = k
        return exitSucceed(windows)
      end, function(cause)
        local len = length()
        if len == 0 or (emitted and len <= windowSize - stepSize) then
          return exitFailCause(cause)
        end
        halted = cause
        local out = window(len)
        drop(len)
        return exitSucceed({ out, n = 1 })
      end)
      return suspend(function()
        if halted then
          return exitFailCause(halted)
        end
        return pull
      end)
    end)
  end)
end

--- Windows of `n` adjacent elements, moving by one (Stream.ts 12644).
---@param stream leffect.Stream
---@param n number
---@return leffect.Stream
function Stream.sliding(stream, n)
  checkStream(stream, "Stream.sliding")
  return Stream.slidingSize(stream, n, 1)
end

--- Splits into non-empty lists at the elements for which `predicate(a)` is
--- true, which are dropped (Stream.ts 12871).
---@param stream leffect.Stream
---@param predicate fun(a: any): boolean
---@return leffect.Stream
function Stream.split(stream, predicate)
  checkStream(stream, "Stream.split")
  checkFunction(predicate, "Stream.split")
  return Stream.mapAccumArray(stream, emptyList, function(acc, chunk)
    local out, k = {}, 0
    for i = 1, chunk.n do
      if predicate(chunk[i]) then
        if acc.n > 0 then
          k = k + 1
          out[k] = acc
          acc = { n = 0 }
        end
      else
        local m = acc.n + 1
        acc[m] = chunk[i]
        acc.n = m
      end
    end
    out.n = k
    return { acc, out }
  end, {
    onHalt = function(acc)
      if acc.n > 0 then
        return { acc, n = 1 }
      end
      return NO_VALUES
    end,
  })
end

--- Emits `{ key, list }` for each run of adjacent elements whose keys `f(a)`
--- are `Equal.equals` (Stream.ts 15210).
---@param stream leffect.Stream
---@param f fun(a: any): any
---@return leffect.Stream
function Stream.groupAdjacentBy(stream, f)
  checkStream(stream, "Stream.groupAdjacentBy")
  checkFunction(f, "Stream.groupAdjacentBy")
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local currentKey, group
      local toEmit, count = {}, 0
      local loop
      loop = flatMap(pull, function(chunk)
        for i = 1, chunk.n do
          local item = chunk[i]
          local key = f(item)
          if group == nil then
            currentKey, group = key, { item, n = 1 }
          elseif Equal.equals(key, currentKey) then
            local m = group.n + 1
            group[m] = item
            group.n = m
          else
            count = count + 1
            toEmit[count] = { currentKey, group }
            currentKey, group = key, { item, n = 1 }
          end
        end
        if count > 0 then
          local out = toEmit
          out.n = count
          toEmit, count = {}, 0
          return exitSucceed(out)
        end
        return loop
      end)
      local halted
      return core.catchCause(
        suspend(function()
          if halted then
            return exitFailCause(halted)
          end
          return loop
        end),
        function(cause)
          halted = cause
          if group == nil then
            return exitFailCause(cause)
          end
          local out = { { currentKey, group }, n = 1 }
          group = nil
          return exitSucceed(out)
        end
      )
    end)
  end)
end

--- `changesWith` with an effectful `f(next, last)` (Stream.ts 16800).
---@param stream leffect.Stream
---@param f fun(next: any, last: any): leffect.Effect
---@return leffect.Stream
function Stream.changesWithEffect(stream, f)
  checkStream(stream, "Stream.changesWithEffect")
  checkFunction(f, "Stream.changesWithEffect")
  return Stream.transformPull(stream, function(pull)
    return core.sync(function()
      local first, last = true, nil
      local function loop(chunk)
        local out, k, start = {}, 0, 1
        if first then
          first = false
          last = chunk[1]
          start, k = 2, 1
          out[1] = last
        end
        local function step(j)
          if j > chunk.n then
            if k == 0 then
              return flatMap(pull, loop)
            end
            out.n = k
            return exitSucceed(out)
          end
          local a = chunk[j]
          return flatMap(f(a, last), function(same)
            if not same then
              last = a
              k = k + 1
              out[k] = a
            end
            return step(j + 1)
          end)
        end
        return step(start)
      end
      return flatMap(pull, loop)
    end)
  end)
end

--- Emits each element at once, then again after each delay of a fresh
--- schedule for that element; then pulls the next element (Stream.ts 3710).
---@param stream leffect.Stream
---@param schedule leffect.Schedule
---@return leffect.Stream
function Stream.repeatElements(stream, schedule)
  checkStream(stream, "Stream.repeatElements")
  if not getSchedule().isSchedule(schedule) then
    error("Stream.repeatElements: expected a Schedule, got " .. describe(schedule), 2)
  end
  local elements = Channel.flattenArray(stream.channel)
  return fromChannel(Channel.fromTransform(function(upstream, scope)
    return map(elements.transform(upstream, scope), function(pullElement)
      local pullRepeat
      local pull
      pull = flatMap(pullElement, function(element)
        local chunk = singleton(element)
        return map(getSchedule().toStepWithSleep(schedule), function(step)
          pullRepeat = Channel.catchDone(Effect.as(step(element), chunk), function()
            pullRepeat = nil
            return pull
          end)
          return chunk
        end)
      end)
      return suspend(function()
        return pullRepeat or pull
      end)
    end)
  end))
end

-- Group C: more error handling (§107.3) ---------------------------------------

---@param value any
---@param tag string
---@return boolean
local function isTagged(value, tag)
  return type(value) == "table" and value._tag == tag
end

--- On an error, when `filter(e)` succeeds, goes on with `f(value)`'s stream;
--- else with `orElse` of the filter's failure value, or fails with it
--- (Channel.ts 6932).
---@param stream leffect.Stream
---@param filter fun(e: any): leffect.Result
---@param f fun(value: any): leffect.Stream
---@param orElse (fun(failure: any): leffect.Stream)?
---@return leffect.Stream
function Stream.catchFilter(stream, filter, f, orElse)
  checkStream(stream, "Stream.catchFilter")
  checkFunction(filter, "Stream.catchFilter")
  checkFunction(f, "Stream.catchFilter")
  if orElse ~= nil then
    checkFunction(orElse, "Stream.catchFilter")
  end
  return Stream.catchAll(stream, function(e)
    local result = filter(e)
    if result._tag == "Failure" then
      if orElse then
        return orElse(result.failure)
      end
      return Stream.fail(result.failure)
    end
    return f(result.success)
  end)
end

--- `catchCause` when `predicate(cause)` is true (Stream.ts 9896).
---@param stream leffect.Stream
---@param predicate fun(cause: leffect.Cause): boolean
---@param f fun(cause: leffect.Cause): leffect.Stream
---@return leffect.Stream
function Stream.catchCauseIf(stream, predicate, f)
  checkStream(stream, "Stream.catchCauseIf")
  checkFunction(predicate, "Stream.catchCauseIf")
  checkFunction(f, "Stream.catchCauseIf")
  return Stream.catchCause(stream, function(cause)
    if predicate(cause) then
      return f(cause)
    end
    return Stream.failCause(cause)
  end)
end

--- `catchCause` when `filter(cause)` succeeds: `f(value, cause)` (Stream.ts
--- 10001).
---@param stream leffect.Stream
---@param filter fun(cause: leffect.Cause): leffect.Result
---@param f fun(value: any, cause: leffect.Cause): leffect.Stream
---@return leffect.Stream
function Stream.catchCauseFilter(stream, filter, f)
  checkStream(stream, "Stream.catchCauseFilter")
  checkFunction(filter, "Stream.catchCauseFilter")
  checkFunction(f, "Stream.catchCauseFilter")
  return Stream.catchCause(stream, function(cause)
    local result = filter(cause)
    if result._tag == "Failure" then
      return Stream.failCause(result.failure)
    end
    return f(result.success, cause)
  end)
end

--- `tapError` for errors whose `_tag` is `tag`, or one of a list (Stream.ts
--- 8076).
---@param stream leffect.Stream
---@param tag string|string[]
---@param f fun(e: table): leffect.Effect
---@return leffect.Stream
function Stream.tapErrorTag(stream, tag, f)
  checkStream(stream, "Stream.tapErrorTag")
  checkFunction(f, "Stream.tapErrorTag")
  return Stream.tapError(stream, function(e)
    if type(e) == "table" and e._tag ~= nil then
      if type(tag) == "table" then
        for i = 1, #tag do
          if tag[i] == e._tag then
            return f(e)
          end
        end
      elseif e._tag == tag then
        return f(e)
      end
    end
    return exitVoid
  end)
end

--- On a cause with a defect, runs `f(defect)`, then fails again (Stream.ts
--- 8235).
---@param stream leffect.Stream
---@param f fun(defect: any): leffect.Effect
---@return leffect.Stream
function Stream.tapDefect(stream, f)
  checkStream(stream, "Stream.tapDefect")
  checkFunction(f, "Stream.tapDefect")
  return Stream.tapCause(stream, function(cause)
    local found, defect = Cause.findDefect(cause)
    if found then
      return f(defect)
    end
    return exitVoid
  end)
end

--- For an error tagged `errorTag` whose field `reason` is tagged
--- `reasonTag`, goes on with `f(reason, error)`'s stream; another reason goes
--- to `orElse(reason, error)` when given (Channel.ts 7377).
---@param stream leffect.Stream
---@param errorTag string
---@param reasonTag string
---@param f fun(reason: table, error: table): leffect.Stream
---@param orElse (fun(reason: any, error: table): leffect.Stream)?
---@return leffect.Stream
function Stream.catchReason(stream, errorTag, reasonTag, f, orElse)
  checkStream(stream, "Stream.catchReason")
  checkFunction(f, "Stream.catchReason")
  return Stream.catchAll(stream, function(err)
    if isTagged(err, errorTag) and err.reason ~= nil then
      local reason = err.reason
      if isTagged(reason, reasonTag) then
        return f(reason, err)
      elseif orElse then
        return orElse(reason, err)
      end
    end
    return Stream.fail(err)
  end)
end

--- `catchReason` with a table from reason tags to handlers (Channel.ts
--- 7647).
---@param stream leffect.Stream
---@param errorTag string
---@param cases table<string, fun(reason: table, error: table): leffect.Stream>
---@param orElse (fun(reason: any, error: table): leffect.Stream)?
---@return leffect.Stream
function Stream.catchReasons(stream, errorTag, cases, orElse)
  checkStream(stream, "Stream.catchReasons")
  if type(cases) ~= "table" then
    error("Stream.catchReasons: expected a table of handlers, got " .. describe(cases), 2)
  end
  return Stream.catchAll(stream, function(err)
    if
      isTagged(err, errorTag)
      and type(err.reason) == "table"
      and type(err.reason._tag) == "string"
    then
      local reason = err.reason
      local handler = cases[reason._tag]
      if handler then
        return handler(reason, err)
      elseif orElse then
        return orElse(reason, err)
      end
    end
    return Stream.fail(err)
  end)
end

--- Replaces an error tagged `errorTag` with its `reason` (Stream.ts 9651).
---@param stream leffect.Stream
---@param errorTag string
---@return leffect.Stream
function Stream.unwrapReason(stream, errorTag)
  checkStream(stream, "Stream.unwrapReason")
  return Stream.catchFilter(stream, function(e)
    if isTagged(e, errorTag) and e.reason ~= nil then
      return Result.succeed(e.reason)
    end
    return Result.fail(e)
  end, Stream.fail)
end

-- Group D: merging, zipping and racing (§107.4) -------------------------------

--- `merge` of `stream`'s elements as `Result.succeed` and `that`'s as
--- `Result.fail` (Stream.ts 4377).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.mergeResult(stream, that)
  checkStream(stream, "Stream.mergeResult")
  checkStream(that, "Stream.mergeResult")
  return Stream.merge(Stream.map(stream, Result.succeed), Stream.map(that, Result.fail))
end

--- Each element of `decider`, a boolean, picks the side of the next element.
--- Ends when both sides end, or when `decider` does (Stream.ts 17306).
---@param stream leffect.Stream
---@param that leffect.Stream
---@param decider leffect.Stream
---@return leffect.Stream
function Stream.interleaveWith(stream, that, decider)
  checkStream(stream, "Stream.interleaveWith")
  checkStream(that, "Stream.interleaveWith")
  checkStream(decider, "Stream.interleaveWith")
  local RETRY = {}
  return fromChannel(Channel.fromTransform(function(upstream, scope)
    return flatMap(
      Channel.flattenArray(decider.channel).transform(upstream, scope),
      function(pullDecider)
        return flatMap(
          Channel.flattenArray(stream.channel).transform(upstream, scope),
          function(left)
            return map(
              Channel.flattenArray(that.channel).transform(upstream, scope),
              function(right)
                local leftDone, rightDone = false, false
                local pullLeft = Channel.catchDone(left, function()
                  leftDone = true
                  return exitSucceed(RETRY)
                end)
                local pullRight = Channel.catchDone(right, function()
                  rightDone = true
                  return exitSucceed(RETRY)
                end)
                local loop
                loop = suspend(function()
                  if leftDone and rightDone then
                    return Cause.done()
                  end
                  return flatMap(pullDecider, function(side)
                    if (side and leftDone) or (not side and rightDone) then
                      return loop
                    end
                    local pull = pullRight
                    if side then
                      pull = pullLeft
                    end
                    return flatMap(pull, function(element)
                      if element == RETRY then
                        return loop
                      end
                      return exitSucceed(singleton(element))
                    end)
                  end)
                end)
                return loop
              end
            )
          end
        )
      end
    )
  end))
end

--- Alternates one element of each, starting with `stream`, then the rest of
--- the longer (Stream.ts 17207).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.interleave(stream, that)
  checkStream(stream, "Stream.interleave")
  checkStream(that, "Stream.interleave")
  local decider = Stream.iterate(true, function(side)
    return not side
  end)
  return Stream.interleaveWith(stream, that, decider)
end

--- Each pull runs `f(state, pullLeft, pullRight)`, an effect of
--- `{ value, state2 }`, with element pulls. It ends when `f` fails with a
--- Done (Stream.ts 13043).
---@param stream leffect.Stream
---@param that leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, pullLeft: leffect.Effect, pullRight: leffect.Effect): leffect.Effect
---@return leffect.Stream
function Stream.combine(stream, that, initial, f)
  checkStream(stream, "Stream.combine")
  checkStream(that, "Stream.combine")
  checkFunction(initial, "Stream.combine")
  checkFunction(f, "Stream.combine")
  local combined = Channel.combine(
    Channel.flattenArray(stream.channel),
    Channel.flattenArray(that.channel),
    initial,
    f
  )
  return fromChannel(Channel.map(combined, singleton))
end

--- `combine` with chunk pulls; `f` succeeds with `{ chunk, state2 }`
--- (Stream.ts 13198).
---@param stream leffect.Stream
---@param that leffect.Stream
---@param initial fun(): any
---@param f fun(state: any, pullLeft: leffect.Effect, pullRight: leffect.Effect): leffect.Effect
---@return leffect.Stream
function Stream.combineArray(stream, that, initial, f)
  checkStream(stream, "Stream.combineArray")
  checkStream(that, "Stream.combineArray")
  checkFunction(initial, "Stream.combineArray")
  checkFunction(f, "Stream.combineArray")
  return fromChannel(Channel.combine(stream.channel, that.channel, initial, f))
end

--- The Cartesian product, `stream`-major, with `f(a, b)`: `that` runs again
--- for each element of `stream` (Stream.ts 4966).
---@param stream leffect.Stream
---@param that leffect.Stream
---@param f fun(a: any, b: any): any
---@return leffect.Stream
function Stream.crossWith(stream, that, f)
  checkStream(stream, "Stream.crossWith")
  checkStream(that, "Stream.crossWith")
  checkFunction(f, "Stream.crossWith")
  return Stream.flatMap(stream, function(a)
    return Stream.map(that, function(b)
      return f(a, b)
    end)
  end)
end

--- The Cartesian product as pairs `{ a, b }` (Stream.ts 4875).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.cross(stream, that)
  checkStream(stream, "Stream.cross")
  checkStream(that, "Stream.cross")
  return Stream.crossWith(stream, that, function(a, b)
    return { a, b }
  end)
end

--- `f(leftChunk, rightChunk)` returns `{ output, leftoverLeft,
--- leftoverRight }`: lists, where an empty or nil leftover means none
--- (Stream.ts 5175).
---@param stream leffect.Stream
---@param that leffect.Stream
---@param f fun(left: table, right: table): table
---@return leffect.Stream
function Stream.zipWithArray(stream, that, f)
  checkStream(stream, "Stream.zipWithArray")
  checkStream(that, "Stream.zipWithArray")
  checkFunction(f, "Stream.zipWithArray")
  local function leftover(list)
    if list == nil then
      return nil
    end
    local chunk, n = asChunk(list)
    if n == 0 then
      return nil
    end
    return chunk
  end
  return zipWithArray(stream, that, function(l, r)
    local result = f(l, r)
    local output = asChunk(result[1])
    return output, leftover(result[2]), leftover(result[3])
  end)
end

--- `zipWith` that keeps the left element (Stream.ts 5430).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.zipLeft(stream, that)
  checkStream(stream, "Stream.zipLeft")
  checkStream(that, "Stream.zipLeft")
  return Stream.zipWith(stream, that, function(a)
    return a
  end)
end

--- `zipWith` that keeps the right element (Stream.ts 5520).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.zipRight(stream, that)
  checkStream(stream, "Stream.zipRight")
  checkStream(that, "Stream.zipRight")
  return Stream.zipWith(stream, that, function(_, b)
    return b
  end)
end

--- `zipWith` that appends the right element to the left list (Stream.ts
--- 5609).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.zipFlatten(stream, that)
  checkStream(stream, "Stream.zipFlatten")
  checkStream(that, "Stream.zipFlatten")
  return Stream.zipWith(stream, that, function(list, b)
    local n = lengthOf(list)
    local out = {}
    for i = 1, n do
      out[i] = list[i]
    end
    out[n + 1] = b
    return out
  end)
end

--- Emits `{ a, next }`, with `next` an Option; the last pair is emitted on
--- any end, before a failure (Stream.ts 5730).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.zipWithNext(stream)
  checkStream(stream, "Stream.zipWithNext")
  local none = Option.none()
  return Stream.mapAccumArray(stream, function()
    return none
  end, function(acc, chunk)
    local i = 1
    if acc._tag == "None" then
      i = 2
      acc = Option.some(chunk[1])
    end
    local pairs_, k = {}, 0
    for j = i, chunk.n do
      local value = acc.value
      acc = Option.some(chunk[j])
      k = k + 1
      pairs_[k] = { value, acc }
    end
    pairs_.n = k
    return { acc, pairs_ }
  end, {
    onHalt = function(state)
      if state._tag == "Some" then
        return { { state.value, none }, n = 1 }
      end
      return NO_VALUES
    end,
  })
end

--- Emits `{ previous, a }`, with `previous` an Option (Stream.ts 5772).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.zipWithPrevious(stream)
  checkStream(stream, "Stream.zipWithPrevious")
  return Stream.mapAccumArray(stream, Option.none, function(acc, chunk)
    local pairs_ = { n = chunk.n }
    for i = 1, chunk.n do
      pairs_[i] = { acc, chunk[i] }
      acc = Option.some(chunk[i])
    end
    return { acc, pairs_ }
  end)
end

--- Emits `{ previous, a, next }`, with Options (Stream.ts 5806).
---@param stream leffect.Stream
---@return leffect.Stream
function Stream.zipWithPreviousAndNext(stream)
  checkStream(stream, "Stream.zipWithPreviousAndNext")
  local none = Option.none()
  return Stream.mapAccumArray(stream, function()
    return { prev = none, current = none }
  end, function(acc, chunk)
    local i, current = 1, acc.current.value
    if acc.current._tag == "None" then
      i = 2
      current = chunk[1]
      acc.current = Option.some(current)
    end
    local out, k = {}, 0
    for j = i, chunk.n do
      local element = chunk[j]
      acc.current = Option.some(element)
      k = k + 1
      out[k] = { acc.prev, current, acc.current }
      acc.prev = Option.some(current)
      current = element
    end
    out.n = k
    return { acc, out }
  end, {
    onHalt = function(acc)
      if acc.current._tag == "Some" then
        return { { acc.prev, acc.current.value, none }, n = 1 }
      end
      return NO_VALUES
    end,
  })
end

--- Runs the streams at once, and once each has a value, emits a list of the
--- latest values each time one emits. A stream that ends empty ends the
--- output at once (Stream.ts 5875).
---@param ... leffect.Stream
---@return leffect.Stream
function Stream.zipLatestAll(...)
  local streams = { n = select("#", ...), ... }
  for i = 1, streams.n do
    checkStream(streams[i], "Stream.zipLatestAll")
  end
  return fromChannel(Channel.suspend(function()
    local count = streams.n
    local latest, emitted, emittedCount = {}, {}, 0
    local readyLatch = Latch.makeUnsafe(false)
    local emptyLatch = Latch.makeUnsafe(false)
    local function snapshot()
      local out = { n = count }
      for j = 1, count do
        out[j] = latest[j]
      end
      return { out, n = 1 }
    end
    local channels = { n = count }
    for i = 1, count do
      local mapped = Channel.mapEffectSequential(
        Channel.flattenArray(streams[i].channel),
        function(a)
          latest[i] = a
          if not emitted[i] then
            emitted[i] = true
            emittedCount = emittedCount + 1
            if emittedCount < count then
              return map(Latch.await(readyLatch), function()
                return nil
              end)
            end
            return Effect.as(Latch.open(readyLatch), snapshot())
          end
          return exitSucceed(snapshot())
        end
      )
      local present = Channel.filter(mapped, function(chunk)
        return chunk ~= nil
      end)
      channels[i] = Channel.mapDoneEffect(present, function()
        if emitted[i] then
          return exitVoid
        end
        return Latch.open(emptyLatch)
      end)
    end
    local merged = Channel.mergeAll(Channel.fromArray(channels, count), {
      concurrency = "unbounded",
      bufferSize = 0,
    })
    local signal = Channel.fromPull(exitSucceed(flatMap(Latch.await(emptyLatch), Cause.done)))
    return Channel.merge(merged, signal, "either")
  end))
end

--- `zipLatestAll` of two streams, as pairs (Stream.ts 5951).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.zipLatest(stream, that)
  checkStream(stream, "Stream.zipLatest")
  checkStream(that, "Stream.zipLatest")
  return Stream.zipLatestAll(stream, that)
end

--- `zipLatest` with `f(a, b)` (Stream.ts 6068).
---@param stream leffect.Stream
---@param that leffect.Stream
---@param f fun(a: any, b: any): any
---@return leffect.Stream
function Stream.zipLatestWith(stream, that, f)
  checkStream(stream, "Stream.zipLatestWith")
  checkStream(that, "Stream.zipLatestWith")
  checkFunction(f, "Stream.zipLatestWith")
  return Stream.map(Stream.zipLatestAll(stream, that), function(pair)
    return f(pair[1], pair[2])
  end)
end

--- Runs the streams at once; the first to emit a chunk wins, and the others
--- are interrupted (Stream.ts 6190).
---@param ... leffect.Stream
---@return leffect.Stream
function Stream.raceAll(...)
  local streams = { n = select("#", ...), ... }
  for i = 1, streams.n do
    checkStream(streams[i], "Stream.raceAll")
  end
  return fromChannel(Channel.fromTransform(function(_, scope)
    return core.sync(function()
      local winner
      local racers = {}
      for i = 1, streams.n do
        local childScope = Scope.forkUnsafe(scope)
        local racer = flatMap(Channel.toPullScoped(streams[i].channel, childScope), function(pull)
          return map(pull, function(chunk)
            return { pull, chunk }
          end)
        end)
        racers[i] = map(
          core.onExit(racer, function(exit)
            if exit._tag == "Success" then
              if winner then
                return Scope.close(childScope, exit)
              end
              winner = exit.value[1]
              return nil
            end
            return Scope.close(childScope, exit)
          end),
          function(pair)
            return pair[2]
          end
        )
      end
      local race = Effect.raceAll(racers)
      return suspend(function()
        return winner or race
      end)
    end)
  end))
end

--- `raceAll` of two streams (Stream.ts 6251).
---@param stream leffect.Stream
---@param that leffect.Stream
---@return leffect.Stream
function Stream.race(stream, that)
  checkStream(stream, "Stream.race")
  checkStream(that, "Stream.race")
  return Stream.raceAll(stream, that)
end

-- Group G: Do notation (§107.7) -----------------------------------------------

---@param t table
---@param name string
---@param value any
---@return table
local function with(t, name, value)
  local copy = {}
  for k, v in pairs(t) do
    copy[k] = v
  end
  copy[name] = value
  return copy
end

--- A stream of one empty table (Stream.ts 19019).
---@type leffect.Stream
Stream.Do = Stream.succeed({})

--- For each table `t`, runs the stream `f(t)` and emits a copy of `t` with
--- `name` set to each of its elements (Stream.ts 19087).
---@param stream leffect.Stream
---@param name string
---@param f fun(t: table): leffect.Stream
---@param options { concurrency: (number|"unbounded")?, bufferSize: integer? }?
---@return leffect.Stream
function Stream.bind(stream, name, f, options)
  checkStream(stream, "Stream.bind")
  checkFunction(f, "Stream.bind")
  return Stream.flatMap(stream, function(t)
    return Stream.map(f(t), function(b)
      return with(t, name, b)
    end)
  end, options)
end

--- `bind` with an effect, with `mapEffect`'s options (Stream.ts 19185).
---@param stream leffect.Stream
---@param name string
---@param f fun(t: table): leffect.Effect
---@param options leffect.Stream.MapEffectOptions?
---@return leffect.Stream
function Stream.bindEffect(stream, name, f, options)
  checkStream(stream, "Stream.bindEffect")
  checkFunction(f, "Stream.bindEffect")
  return Stream.mapEffect(stream, function(t)
    return map(f(t), function(b)
      return with(t, name, b)
    end)
  end, options)
end

--- Emits `{ [name] = a }` (Stream.ts 19284).
---@param stream leffect.Stream
---@param name string
---@return leffect.Stream
function Stream.bindTo(stream, name)
  checkStream(stream, "Stream.bindTo")
  return Stream.map(stream, function(a)
    return { [name] = a }
  end)
end

--- Emits a copy of each table with `name` set to `f(t)` (Stream.ts 19021).
---@param stream leffect.Stream
---@param name string
---@param f fun(t: table): any
---@return leffect.Stream
Stream["let"] = function(stream, name, f)
  checkStream(stream, "Stream.let")
  checkFunction(f, "Stream.let")
  return Stream.map(stream, function(t)
    return with(t, name, f(t))
  end)
end

-- Group E: rate limits and aggregation (§105.5, §105.6) -----------------------

--- Emits the last element of each quiet period of `duration` (Stream.ts
--- 14116). A fiber pulls the stream while the consumer waits.
---@param stream leffect.Stream
---@param duration leffect.Duration.Input
---@return leffect.Stream
function Stream.debounce(stream, duration)
  checkStream(stream, "Stream.debounce")
  local durationMs = Duration.toMillis(Duration.fromInputUnsafe(duration))
  return Stream.transformPull(stream, function(pull, scope)
    return Clock.clockWith(function(clock)
      local lastArr, halted
      local emitAtMs = math.huge
      local pullLatch = Latch.makeUnsafe(false)
      local emitLatch = Latch.makeUnsafe(false)
      local endLatch = Latch.makeUnsafe(false)
      local producer = EffectExtra.onError(
        EffectExtra.forever(
          flatMap(Latch.whenOpen(pullLatch, pull), function(arr)
            Latch.openUnsafe(emitLatch)
            lastArr = arr
            emitAtMs = clock:currentTimeMillisUnsafe() + durationMs
            return exitVoid
          end),
          true
        ),
        function(cause)
          halted = cause
          emitAtMs = clock:currentTimeMillisUnsafe()
          Latch.openUnsafe(emitLatch)
          Latch.openUnsafe(endLatch)
          return exitVoid
        end
      )
      local sleepLoop
      sleepLoop = suspend(function()
        local now = clock:currentTimeMillisUnsafe()
        local timeMs = durationMs
        if emitAtMs >= now and emitAtMs - now < durationMs then
          timeMs = emitAtMs - now
        end
        return flatMap(Effect.raceFirst(Effect.sleep(timeMs), Latch.await(endLatch)), function()
          local later = clock:currentTimeMillisUnsafe()
          if later < emitAtMs then
            return sleepLoop
          elseif lastArr then
            Latch.closeUnsafe(emitLatch)
            Latch.closeUnsafe(pullLatch)
            local out = singleton(lastArr[lastArr.n])
            lastArr = nil
            return exitSucceed(out)
          elseif halted then
            return exitFailCause(halted)
          end
          return sleepLoop
        end)
      end)
      return map(Effect.forkIn(producer, scope), function()
        return suspend(function()
          if halted then
            if lastArr then
              local out = singleton(lastArr[lastArr.n])
              lastArr = nil
              return exitSucceed(out)
            end
            return exitFailCause(halted)
          end
          Latch.openUnsafe(pullLatch)
          return Latch.whenOpen(emitLatch, sleepLoop)
        end)
      end)
    end)
  end)
end

---@param options any
---@param name string
---@return number units
---@return number durationMs
---@return number max
local function throttleOptions(options, name)
  if type(options) ~= "table" then
    error(name .. ": expected an options table, got " .. describe(options), 3)
  end
  checkFunction(options.cost, name)
  checkNumber(options.units, name)
  local burst = options.burst or 0
  local units = options.units
  local durationMs = Duration.toMillis(Duration.fromInputUnsafe(options.duration))
  local max = units + burst
  if max < 0 then
    max = math.huge
  end
  return units, durationMs, max
end

--- A token bucket over chunks, with `cost(chunk)` an effect (Stream.ts
--- 14274): "shape" (the default) delays a chunk until the tokens cover it;
--- "enforce" drops it.
---@param stream leffect.Stream
---@param options leffect.Stream.ThrottleOptions
---@return leffect.Stream
function Stream.throttleEffect(stream, options)
  checkStream(stream, "Stream.throttleEffect")
  local units, durationMs, max = throttleOptions(options, "Stream.throttleEffect")
  local cost = options.cost
  if options.strategy == "enforce" then
    return Stream.transformPull(stream, function(pull)
      return Clock.clockWith(function(clock)
        local tokens = units
        local timestampMs = clock:currentTimeMillisUnsafe()
        local loop
        loop = flatMap(pull, function(arr)
          return flatMap(cost(arr), function(weight)
            local currentMs = clock:currentTimeMillisUnsafe()
            local cycles = (currentMs - timestampMs) / durationMs
            local sum = tokens + cycles * units
            local available = max
            if sum >= 0 then
              available = math.min(sum, max)
            end
            if weight <= available then
              tokens = available - weight
              timestampMs = currentMs
              return exitSucceed(arr)
            end
            return loop
          end)
        end)
        return exitSucceed(loop)
      end)
    end)
  end
  return Stream.transformPull(stream, function(pull)
    return Clock.clockWith(function(clock)
      local tokens = units
      local timestampNanos = clock:monotonicTimeNanosUnsafe()
      return exitSucceed(flatMap(pull, function(arr)
        return flatMap(cost(arr), function(weight)
          local currentNanos = clock:monotonicTimeNanosUnsafe()
          local elapsed = (currentNanos - timestampNanos) / 1e6
          local sum = tokens + (elapsed / durationMs) * units
          local remaining = math.min(sum, max) - weight
          if remaining >= 0 then
            tokens = remaining
            timestampNanos = currentNanos
            return exitSucceed(arr)
          end
          local delayMs = math.max(0, (-remaining / units) * durationMs)
          local function release()
            tokens = remaining
            timestampNanos = currentNanos
            return exitSucceed(arr)
          end
          if delayMs > 0 then
            return flatMap(Effect.sleep(delayMs), release)
          end
          return release()
        end)
      end))
    end)
  end)
end

--- `throttleEffect` with a plain `cost(chunk)` (Stream.ts 14526).
---@param stream leffect.Stream
---@param options leffect.Stream.ThrottleOptions
---@return leffect.Stream
function Stream.throttle(stream, options)
  checkStream(stream, "Stream.throttle")
  throttleOptions(options, "Stream.throttle")
  local cost = options.cost
  return Stream.throttleEffect(stream, {
    cost = function(arr)
      return exitSucceed(cost(arr))
    end,
    units = options.units,
    duration = options.duration,
    burst = options.burst,
    strategy = options.strategy,
  })
end

-- Marks a schedule step in aggregateWithin's buffer (Stream.ts 15652).
local SCHEDULE_STEP = setmetatable({}, {
  __tostring = function()
    return "schedule step"
  end,
})

--- Runs the sink again and again, and emits each result; the schedule's
--- timer, started at the first input of each aggregate, ends the sink early
--- (Stream.ts 15551).
---@param stream leffect.Stream
---@param sink leffect.Sink
---@param schedule leffect.Schedule
---@return leffect.Stream
function Stream.aggregateWithin(stream, sink, schedule)
  checkStream(stream, "Stream.aggregateWithin")
  if not Sink.isSink(sink) then
    error("Stream.aggregateWithin: expected a sink, got " .. describe(sink), 2)
  end
  if not getSchedule().isSchedule(schedule) then
    error("Stream.aggregateWithin: expected a Schedule, got " .. describe(schedule), 2)
  end
  local channel = stream.channel
  return fromChannel(Channel.fromTransformBracket(function(_, runScope, scope)
    return flatMap(Channel.toPullScoped(channel, runScope), function(pull)
      local pullLatch = Latch.makeUnsafe(false)
      return flatMap(Queue.bounded(0), function(buffer)
        local producer = core.catchCause(
          EffectExtra.forever(flatMap(Latch.whenOpen(pullLatch, pull), function(arr)
            Latch.closeUnsafe(pullLatch)
            return Queue.offer(buffer, arr)
          end)),
          function(cause)
            return Queue.failCause(buffer, cause)
          end
        )
        return flatMap(Effect.forkIn(producer, scope), function()
          return Clock.clockWith(function(clock)
            return map(getSchedule().toStep(schedule), function(step)
              local hasInput = Latch.makeUnsafe(false)
              local scheduleTime = clock:currentTimeMillisUnsafe()
              local openedAt = 0
              local lastOutput = Option.none()
              local leftover
              local function onInput(chunk)
                if Latch.openUnsafe(hasInput) then
                  openedAt = clock:currentTimeMillisUnsafe()
                end
                return exitSucceed(chunk)
              end
              local stepToBuffer = flatMap(
                Channel.catchDone(
                  flatMap(Latch.await(hasInput), function()
                    return flatMap(step(scheduleTime, lastOutput), function(pair)
                      return flatMap(Effect.sleep(pair[2]), function()
                        return Queue.offer(buffer, SCHEDULE_STEP)
                      end)
                    end)
                  end),
                  function()
                    return Queue.finish(buffer)
                  end
                ),
                function()
                  return Effect.never
                end
              )
              local sinkUpstream = suspend(function()
                if leftover ~= nil then
                  local chunk = leftover
                  leftover = nil
                  return onInput(chunk)
                end
                if buffer.state == "Open" then
                  Latch.openUnsafe(pullLatch)
                end
                return flatMap(Queue.take(buffer), function(arr)
                  if arr == SCHEDULE_STEP then
                    return Cause.done()
                  end
                  return onInput(arr)
                end)
              end)
              local function emit(effect)
                return flatMap(effect, function(e)
                  if Latch.isOpen(hasInput) then
                    scheduleTime = scheduleTime + clock:currentTimeMillisUnsafe() - openedAt
                  elseif buffer.state == "Done" then
                    return Cause.done()
                  end
                  lastOutput = Option.some(e[1])
                  leftover = e[2]
                  return exitSucceed(singleton(e[1]))
                end)
              end
              return suspend(function()
                if buffer.state == "Done" and leftover == nil then
                  return buffer.exit
                end
                Latch.closeUnsafe(hasInput)
                local aggregate = emit(suspend(function()
                  return runSink(sink, sinkUpstream, scope)
                end))
                if buffer.state == "Open" then
                  return Effect.raceFirst(aggregate, stepToBuffer)
                end
                return aggregate
              end)
            end)
          end)
        end)
      end)
    end)
  end))
end

--- `aggregateWithin` with `Sink.take(n)` and `Schedule.spaced(duration)`
--- (Stream.ts 14777).
---@param stream leffect.Stream
---@param n number
---@param duration leffect.Duration.Input
---@return leffect.Stream
function Stream.groupedWithin(stream, n, duration)
  checkStream(stream, "Stream.groupedWithin")
  return Stream.aggregateWithin(
    stream,
    Sink.take(normalizeNonEmpty(n)),
    getSchedule().spaced(duration)
  )
end

--- `aggregateWithin` with `Schedule.forever` (Stream.ts 15444).
---@param stream leffect.Stream
---@param sink leffect.Sink
---@return leffect.Stream
function Stream.aggregate(stream, sink)
  checkStream(stream, "Stream.aggregate")
  return Stream.aggregateWithin(stream, sink, getSchedule().forever)
end

--- Runs the sink again and again, with no fiber, and emits each result
--- (Stream.ts 15327). Each run first gets the previous run's leftover. At
--- the end, the sink runs once more; on a failure, the partial result is
--- emitted, then the failure.
---@param stream leffect.Stream
---@param sink leffect.Sink
---@return leffect.Stream
function Stream.transduce(stream, sink)
  checkStream(stream, "Stream.transduce")
  if not Sink.isSink(sink) then
    error("Stream.transduce: expected a sink, got " .. describe(sink), 2)
  end
  return Stream.transformPull(stream, function(upstream, scope)
    return core.sync(function()
      local halted, leftover
      local withLeftover = Effect.catchAll(
        suspend(function()
          if leftover ~= nil then
            local chunk = leftover
            leftover = nil
            return exitSucceed(chunk)
          end
          return upstream
        end),
        function(err)
          halted = exitFailCause(Cause.fail(err))
          return Cause.done()
        end
      )
      local pull = map(
        suspend(function()
          return sink.transform(withLeftover, scope)
        end),
        function(e)
          leftover = e[2]
          return singleton(e[1])
        end
      )
      return suspend(function()
        return halted or pull
      end)
    end)
  end)
end

-- Group F: broadcasting, grouping and partitioning (§107.6) -------------------

--- An effect that needs a Scope: starts the stream into a PubSub of takes
--- and succeeds with a list of `options.n` streams, each subscribed from the
--- start, so each sees every chunk (Stream.ts 15763).
---@param stream leffect.Stream
---@param options { n: number, capacity: number|"unbounded", strategy: string?, replay: integer? }
---@return leffect.Effect
function Stream.broadcastN(stream, options)
  checkStream(stream, "Stream.broadcastN")
  if type(options) ~= "table" then
    error("Stream.broadcastN: expected an options table, got " .. describe(options), 2)
  end
  local n = normalize(options.n)
  local channel = stream.channel
  return flatMap(makePubSub(options, "Stream.broadcastN"), function(pubsub)
    return flatMap(Effect.scope, function(parentScope)
      local streams = { n = n }
      local subscribeAll = Effect.forEach(streams, function(_, i)
        local scope = Scope.forkUnsafe(parentScope)
        return map(Scope.provide(PubSub.subscribe(pubsub), scope), function(subscription)
          local taken = fromEffectTake(PubSub.take(subscription))
          streams[i] = fromChannel(Channel.onExit(taken, function(exit)
            return Scope.close(scope, exit)
          end))
        end)
      end, { discard = true })
      return flatMap(subscribeAll, function()
        local publish = Channel.runForEach(channel, function(chunk)
          return PubSub.publish(pubsub, chunk)
        end)
        local run = core.onExit(publish, function(exit)
          return PubSub.finish(pubsub, exit)
        end)
        return map(Effect.forkScoped(run), function()
          return streams
        end)
      end)
    end)
  end)
end

--- An effect that needs a Scope: the stream started into a PubSub of takes,
--- and one stream that subscribes when it runs (Stream.ts 15962).
---@param stream leffect.Stream
---@param options { capacity: number|"unbounded", strategy: string?, replay: integer? }
---@return leffect.Effect
function Stream.broadcast(stream, options)
  checkStream(stream, "Stream.broadcast")
  return map(Stream.toPubSubTake(stream, options), Stream.fromPubSubTake)
end

--- A stream of the queue's elements that shuts the queue down when its scope
--- closes (Stream.ts 6875).
---@param queue leffect.Queue
---@return leffect.Stream
local function fromQueueShutdownOnEnd(queue)
  return fromChannel(Channel.fromTransform(function(_, scope)
    return Effect.as(Scope.addFinalizer(scope, Queue.shutdown(queue)), Queue.takeAll(queue))
  end))
end

---@param options any
---@param name string
---@param default number
---@return number?
local function partitionCapacity(options, name, default)
  checkOptions(options, name)
  local capacity = options and options.capacity
  if capacity == "unbounded" then
    return nil
  elseif capacity == nil then
    return default
  elseif type(capacity) ~= "number" then
    error(name .. ': capacity must be a number or "unbounded", got ' .. describe(capacity), 3)
  end
  return capacity
end

---@param stream leffect.Stream
---@param filter fun(a: any): leffect.Result
---@param capacity number?
---@return leffect.Effect
local function partitionQueue(stream, filter, capacity)
  local channel = stream.channel
  return flatMap(Effect.scope, function(scope)
    return flatMap(Channel.toPullScoped(channel, scope), function(pull)
      return flatMap(Queue.make({ capacity = capacity }), function(passes)
        return flatMap(Queue.make({ capacity = capacity }), function(fails)
          local step = flatMap(pull, function(chunk)
            local excluded, satisfying = { n = 0 }, { n = 0 }
            for i = 1, chunk.n do
              local result = filter(chunk[i])
              if result._tag == "Failure" then
                excluded.n = excluded.n + 1
                excluded[excluded.n] = result.failure
              else
                satisfying.n = satisfying.n + 1
                satisfying[satisfying.n] = result.success
              end
            end
            ---@type leffect.Effect
            local passFiber = exitSucceed(nil)
            if satisfying.n > 0 then
              local leftover = Queue.offerAllUnsafe(passes, satisfying)
              if leftover.n > 0 then
                passFiber = Effect.fork(Queue.offerAll(passes, leftover))
              end
            end
            return flatMap(passFiber, function(fiber)
              ---@type leffect.Effect
              local failOffer = exitVoid
              if excluded.n > 0 then
                local leftover = Queue.offerAllUnsafe(fails, excluded)
                if leftover.n > 0 then
                  failOffer = Queue.offerAll(fails, leftover)
                end
              end
              return flatMap(failOffer, function()
                if fiber then
                  return fiber:join()
                end
                return exitVoid
              end)
            end)
          end)
          local producer = EffectExtra.onError(EffectExtra.forever(step, true), function(cause)
            Queue.failCauseUnsafe(passes, cause)
            Queue.failCauseUnsafe(fails, cause)
            return exitVoid
          end)
          return map(Effect.forkIn(producer, scope), function()
            return { passes, fails }
          end)
        end)
      end)
    end)
  end)
end

--- An effect that needs a Scope, and succeeds with `{ passes, fails }`: two
--- queues of the success and failure values of `filter(a)`, a Result, of
--- `options.capacity`, 4096 by default (Stream.ts 6714).
---@param stream leffect.Stream
---@param filter fun(a: any): leffect.Result
---@param options { capacity: (number|"unbounded")? }?
---@return leffect.Effect
function Stream.partitionQueue(stream, filter, options)
  checkStream(stream, "Stream.partitionQueue")
  checkFunction(filter, "Stream.partitionQueue")
  return partitionQueue(
    stream,
    filter,
    partitionCapacity(options, "Stream.partitionQueue", Channel.DefaultChunkSize)
  )
end

---@param pair table
---@return table
local function partitionStreams(pair)
  return { fromQueueShutdownOnEnd(pair[1]), fromQueueShutdownOnEnd(pair[2]) }
end

--- `partitionQueue` as two streams, through queues of `options.capacity`,
--- 16 by default. Both must be read, or the producer waits (Stream.ts 7043).
---@param stream leffect.Stream
---@param filter fun(a: any): leffect.Result
---@param options { capacity: (number|"unbounded")? }?
---@return leffect.Effect
function Stream.partition(stream, filter, options)
  checkStream(stream, "Stream.partition")
  checkFunction(filter, "Stream.partition")
  return map(
    partitionQueue(stream, filter, partitionCapacity(options, "Stream.partition", 16)),
    partitionStreams
  )
end

--- `partition` with a filter that returns an effect of a Result, with
--- `mapEffect`'s concurrency; `capacity` defaults to 4096 (Stream.ts 6906).
---@param stream leffect.Stream
---@param filter fun(a: any): leffect.Effect
---@param options { capacity: (number|"unbounded")?, concurrency: (number|"unbounded")? }?
---@return leffect.Effect
function Stream.partitionEffect(stream, filter, options)
  checkStream(stream, "Stream.partitionEffect")
  checkFunction(filter, "Stream.partitionEffect")
  local capacity = partitionCapacity(options, "Stream.partitionEffect", Channel.DefaultChunkSize)
  local results =
    Stream.mapEffect(stream, filter, { concurrency = options and options.concurrency })
  return map(partitionQueue(results, identity, capacity), partitionStreams)
end

--- A map whose keys are compared with `Equal.equals` and hashed with
--- `Hash.hash`, as v4's MutableHashMap is (§107.6); it remembers the order in
--- which keys came.
---@return table
local function newKeyMap()
  return { buckets = {}, keys = {}, size = 0 }
end

---@param m table
---@param key any
---@return table? bucket
---@return integer? index
local function findKey(m, key)
  local bucket = m.buckets[Hash.hash(key)]
  if bucket then
    for i = 1, #bucket do
      if Equal.equals(bucket[i][1], key) then
        return bucket, i
      end
    end
  end
  return nil, nil
end

---@param m table
---@param key any
---@return any
local function keyMapGet(m, key)
  local bucket, i = findKey(m, key)
  if bucket then
    return bucket[i][2]
  end
  return nil
end

---@param m table
---@param key any
---@param value any
local function keyMapSet(m, key, value)
  local bucket, i = findKey(m, key)
  if bucket then
    bucket[i][2] = value
    return
  end
  local hash = Hash.hash(key)
  bucket = m.buckets[hash]
  if not bucket then
    bucket = {}
    m.buckets[hash] = bucket
  end
  local entry = { key, value }
  bucket[#bucket + 1] = entry
  m.size = m.size + 1
  m.keys[m.size] = entry
end

---@param m table
---@param key any
local function keyMapRemove(m, key)
  local bucket, i = findKey(m, key)
  if not bucket then
    return
  end
  local entry = table.remove(bucket, i)
  for j = 1, m.size do
    if m.keys[j] == entry then
      table.remove(m.keys, j)
      m.size = m.size - 1
      return
    end
  end
end

--- `broadcast` for `share`: the publisher waits until the stream it returns
--- has a subscriber (§107.6). v4 forks it at once and resumes the first
--- subscriber inline, ahead of it; Leffect's RcRef resumes its callers a tick
--- after the acquisition (decision 163), and the publisher would go first.
---@param stream leffect.Stream
---@param options table
---@return leffect.Effect
local function broadcastOnSubscribe(stream, options)
  local channel = stream.channel
  return flatMap(makePubSub(options, "Stream.share"), function(pubsub)
    local subscribed = Latch.makeUnsafe(false)
    local publish = flatMap(Latch.await(subscribed), function()
      return Channel.runForEach(channel, function(chunk)
        return PubSub.publish(pubsub, chunk)
      end)
    end)
    local run = core.onExit(publish, function(exit)
      return PubSub.finish(pubsub, exit)
    end)
    return map(Effect.forkScoped(run), function()
      return fromChannel(Channel.unwrap(map(PubSub.subscribe(pubsub), function(subscription)
        Latch.openUnsafe(subscribed)
        return fromEffectTake(PubSub.take(subscription))
      end)))
    end)
  end)
end

---@class leffect.Stream.ShareOptions
---@field capacity number|"unbounded"
---@field strategy string?
---@field replay integer?
---@field idleTimeToLive leffect.Duration.Input?

--- An effect that needs a Scope, and succeeds with a stream that starts
--- `stream` once its first subscriber has subscribed, and shares it while
--- any subscriber runs; when the last one ends, the source stops, after
--- `options.idleTimeToLive` (Stream.ts 16114).
---@param stream leffect.Stream
---@param options leffect.Stream.ShareOptions
---@return leffect.Effect
function Stream.share(stream, options)
  checkStream(stream, "Stream.share")
  if type(options) ~= "table" then
    error("Stream.share: expected an options table, got " .. describe(options), 2)
  end
  bufferOptions(options, "Stream.share")
  local RcRef = require("leffect.rcref")
  local made = RcRef.make({
    acquire = broadcastOnSubscribe(stream, options),
    idleTimeToLive = options.idleTimeToLive,
  })
  return map(made, function(ref)
    return Stream.unwrap(RcRef.get(ref))
  end)
end

--- Offers to the queue of a key, looking the key up first if it is new.
---@alias leffect.Stream.UseQueue fun(key: any, offer: fun(queue: leffect.Queue): leffect.Effect): leffect.Effect

---@param stream leffect.Stream
---@param f fun(chunk: table, useQueue: leffect.Stream.UseQueue): leffect.Effect
---@param options { bufferSize: integer?, idleTimeToLive: leffect.Duration.Input? }?
---@return leffect.Stream
local function groupByImpl(stream, f, options)
  local RcMap = require("leffect.rcmap")
  local bufferSize = (options and options.bufferSize) or 4096
  local idleTimeToLive =
    Duration.fromInputUnsafe((options and options.idleTimeToLive) or Duration.infinity)
  local canExpire = Duration.isFinite(idleTimeToLive)
  return Stream.transformPullBracket(stream, function(pull, scope, forked)
    return flatMap(Queue.unbounded(), function(out)
      return flatMap(Scope.addFinalizer(scope, Queue.shutdown(out)), function()
        local queueMap = newKeyMap()
        local made = RcMap.make({
          lookup = function(key)
            local acquire = flatMap(Queue.make({ capacity = bufferSize }), function(queue)
              keyMapSet(queueMap, key, queue)
              return Effect.as(Queue.offer(out, { key, fromQueueShutdownOnEnd(queue) }), queue)
            end)
            return Effect.acquireRelease(acquire, function(queue)
              keyMapRemove(queueMap, key)
              return Queue.finish(queue)
            end)
          end,
          idleTimeToLive = idleTimeToLive,
        })
        return flatMap(Scope.provide(made, forked), function(queues)
          local function useQueue(key, offer)
            if not canExpire then
              local existing = keyMapGet(queueMap, key)
              if existing then
                return offer(existing)
              end
            end
            return Effect.scoped(flatMap(RcMap.get(queues, key), offer))
          end
          local loop = whileLoop(function()
            return true
          end, function()
            return flatMap(pull, function(chunk)
              return f(chunk, useQueue)
            end)
          end, function() end)
          local producer = core.catchCause(loop, function(cause)
            for i = 1, queueMap.size do
              Queue.finishUnsafe(queueMap.keys[i][2])
            end
            return Queue.failCause(out, cause)
          end)
          return map(Effect.forkIn(producer, scope), function()
            return Queue.takeAll(out)
          end)
        end)
      end)
    end)
  end)
end

--- `f(a)` is an effect of `{ key, value }`. Emits `{ key, stream }` for each
--- new key; the values go to that key's stream (Stream.ts 14883).
---@param stream leffect.Stream
---@param f fun(a: any): leffect.Effect
---@param options { bufferSize: integer?, idleTimeToLive: leffect.Duration.Input? }?
---@return leffect.Stream
function Stream.groupBy(stream, f, options)
  checkStream(stream, "Stream.groupBy")
  checkFunction(f, "Stream.groupBy")
  checkOptions(options, "Stream.groupBy")
  return groupByImpl(stream, function(chunk, useQueue)
    local i = 0
    return whileLoop(function()
      return i < chunk.n
    end, function()
      i = i + 1
      return flatMap(f(chunk[i]), function(pair)
        return useQueue(pair[1], function(queue)
          return Queue.offer(queue, pair[2])
        end)
      end)
    end, function() end)
  end, options)
end

--- `groupBy` with a plain key function, per chunk (Stream.ts 15012).
---@param stream leffect.Stream
---@param f fun(a: any): any
---@param options { bufferSize: integer?, idleTimeToLive: leffect.Duration.Input? }?
---@return leffect.Stream
function Stream.groupByKey(stream, f, options)
  checkStream(stream, "Stream.groupByKey")
  checkFunction(f, "Stream.groupByKey")
  checkOptions(options, "Stream.groupByKey")
  return groupByImpl(stream, function(chunk, useQueue)
    local batch = newKeyMap()
    for i = 1, chunk.n do
      local key = f(chunk[i])
      local values = keyMapGet(batch, key)
      if values == nil then
        values = { n = 0 }
        keyMapSet(batch, key, values)
      end
      values.n = values.n + 1
      values[values.n] = chunk[i]
    end
    local j = 0
    return whileLoop(function()
      return j < batch.size
    end, function()
      j = j + 1
      local entry = batch.keys[j]
      return useQueue(entry[1], function(queue)
        return Queue.offerAll(queue, entry[2])
      end)
    end, function() end)
  end, options)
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
  "as",
  "mapBoth",
  "mapArray",
  "mapArrayEffect",
  "mapEffect",
  "flattenEffect",
  "tap",
  "tapBoth",
  "drain",
  "result",
  "filter",
  "filterMap",
  "filterEffect",
  "filterMapEffect",
  "take",
  "takeRight",
  "takeUntil",
  "takeUntilEffect",
  "takeWhile",
  "takeWhileEffect",
  "drop",
  "dropRight",
  "dropUntil",
  "dropUntilEffect",
  "dropWhile",
  "dropWhileEffect",
  "scan",
  "scanEffect",
  "mapAccum",
  "mapAccumEffect",
  "changes",
  "changesWith",
  "zipWithIndex",
  "chunks",
  "rechunk",
  "grouped",
  "splitLines",
  "concat",
  "flatMap",
  "onExit",
  "onError",
  "ensuring",
  "catchCause",
  "catchAll",
  "mapError",
  "tapError",
  "flatten",
  "flattenArray",
  "flattenIterable",
  "prepend",
  "onStart",
  "onFirst",
  "onEnd",
  "catchIf",
  "catchTag",
  "catchTags",
  "catchDefect",
  "orElseIfEmpty",
  "orElseSucceed",
  "ignore",
  "ignoreCause",
  "orDie",
  "tapCause",
  "retry",
  "provide",
  "provideContext",
  "provideService",
  "provideServiceEffect",
  "updateContext",
  "updateService",
  "withSpan",
  "switchMap",
  "merge",
  "mergeEffect",
  "mergeLeft",
  "mergeRight",
  "buffer",
  "bufferArray",
  "zipWith",
  "zip",
  "runIntoQueue",
  "toQueue",
  "runIntoPubSub",
  "toPubSub",
  "repeat_",
  "forever",
  "schedule",
  "timeoutOrElse",
  "timeout",
  "interruptWhen",
  "haltWhen",
  "toPubSubTake",
  "flattenTake",
  "peel",
  "tapSink",
  "drainFork",
  "pipeThrough",
  "intersperse",
  "intersperseAffixes",
  "takeWhileFilter",
  "dropWhileFilter",
  "mapAccumArray",
  "mapAccumArrayEffect",
  "collect",
  "accumulate",
  "slidingSize",
  "sliding",
  "split",
  "groupAdjacentBy",
  "changesWithEffect",
  "repeatElements",
  "catchFilter",
  "catchCauseIf",
  "catchCauseFilter",
  "tapErrorTag",
  "tapDefect",
  "catchReason",
  "catchReasons",
  "unwrapReason",
  "mergeResult",
  "interleaveWith",
  "interleave",
  "combine",
  "combineArray",
  "crossWith",
  "cross",
  "zipWithArray",
  "zipLeft",
  "zipRight",
  "zipFlatten",
  "zipWithNext",
  "zipWithPrevious",
  "zipWithPreviousAndNext",
  "zipLatest",
  "zipLatestWith",
  "race",
  "bind",
  "bindEffect",
  "bindTo",
  "let",
  "debounce",
  "throttle",
  "throttleEffect",
  "aggregateWithin",
  "groupedWithin",
  "aggregate",
  "transduce",
  "broadcastN",
  "broadcast",
  "partitionQueue",
  "partition",
  "partitionEffect",
  "share",
  "groupBy",
  "groupByKey",
}) do
  methods[name] = Stream[name]
end

return Stream
