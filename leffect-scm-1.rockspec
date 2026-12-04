rockspec_format = "3.0"
package = "leffect"
version = "scm-1"

source = {
  url = "git+https://github.com/arijit-gogoi/leffect.git",
  branch = "main",
}

description = {
  summary = "An Effect TS-style effect system for Lua",
  detailed = [[
Lazy effects as data, typed errors (Exit and Cause) and a stack-safe run loop,
modelled on Effect TS (v4). Fibers with structured concurrency and cooperative
interruption, finalizers, Scope and acquireRelease, generators on coroutines,
and bounded concurrency with forEach and all. Services with Context keys and
references, layers with shared builds, runCallback, and a scheduler on luv
(an optional dependency). Concurrency primitives: Ref, SynchronizedRef,
Deferred, Latch, Semaphore, Queue and PubSub. Structural equality and hashing
with Equal and Hash. Clock and Random services, with seeded random numbers.
Duration and Schedule, with repeat and retry. Option and Result as data.
Logging with levels, annotations, spans, loggers and formats. Tracing with
spans, a native tracer, and log events on the current span. Schema: decoding,
encoding and checks of Lua values, with transformations and issue messages.
Stream: streams of chunks on pulls, with sinks, operators, resources,
concurrency and time. Transactions with Effect.tx over TxRef and the Tx
modules, and the immutable HashMap and HashSet.
Targets LuaJIT 2.1 and Lua 5.4.
]],
  homepage = "https://github.com/arijit-gogoi/leffect",
  -- No license chosen yet. Add `license = "..."` here, then restore the
  -- `luarocks lint` step in .github/workflows/ci.yml.
  labels = { "effect", "functional", "concurrency" },
}

-- LuaJIT reports itself as 5.1. Plain Lua 5.1 is not supported: it cannot
-- yield across pcall.
dependencies = {
  "lua >= 5.1",
}

test_dependencies = {
  "busted",
}

test = {
  type = "busted",
}

build = {
  type = "builtin",
  modules = {
    ["leffect"] = "src/leffect/init.lua",
    ["leffect.cause"] = "src/leffect/cause.lua",
    ["leffect.channel"] = "src/leffect/channel.lua",
    ["leffect.clock"] = "src/leffect/clock.lua",
    ["leffect.console"] = "src/leffect/console.lua",
    ["leffect.context"] = "src/leffect/context.lua",
    ["leffect.core"] = "src/leffect/core.lua",
    ["leffect.deferred"] = "src/leffect/deferred.lua",
    ["leffect.duration"] = "src/leffect/duration.lua",
    ["leffect.effect"] = "src/leffect/effect.lua",
    ["leffect.effectextra"] = "src/leffect/effectextra.lua",
    ["leffect.equal"] = "src/leffect/equal.lua",
    ["leffect.exit"] = "src/leffect/exit.lua",
    ["leffect.fiber"] = "src/leffect/fiber.lua",
    ["leffect.format"] = "src/leffect/format.lua",
    ["leffect.hash"] = "src/leffect/hash.lua",
    ["leffect.hashmap"] = "src/leffect/hashmap.lua",
    ["leffect.hashset"] = "src/leffect/hashset.lua",
    ["leffect.latch"] = "src/leffect/latch.lua",
    ["leffect.layer"] = "src/leffect/layer.lua",
    ["leffect.logger"] = "src/leffect/logger.lua",
    ["leffect.loglevel"] = "src/leffect/loglevel.lua",
    ["leffect.option"] = "src/leffect/option.lua",
    ["leffect.pubsub"] = "src/leffect/pubsub.lua",
    ["leffect.pull"] = "src/leffect/pull.lua",
    ["leffect.queue"] = "src/leffect/queue.lua",
    ["leffect.random"] = "src/leffect/random.lua",
    ["leffect.rcmap"] = "src/leffect/rcmap.lua",
    ["leffect.rcref"] = "src/leffect/rcref.lua",
    ["leffect.ref"] = "src/leffect/ref.lua",
    ["leffect.references"] = "src/leffect/references.lua",
    ["leffect.result"] = "src/leffect/result.lua",
    ["leffect.runtime"] = "src/leffect/runtime.lua",
    ["leffect.schedule"] = "src/leffect/schedule.lua",
    ["leffect.scheduler.luv"] = "src/leffect/scheduler/luv.lua",
    ["leffect.scheduler.test"] = "src/leffect/scheduler/test.lua",
    ["leffect.schema"] = "src/leffect/schema.lua",
    ["leffect.schemaast"] = "src/leffect/schemaast.lua",
    ["leffect.schemagetter"] = "src/leffect/schemagetter.lua",
    ["leffect.schemaissue"] = "src/leffect/schemaissue.lua",
    ["leffect.schemaparser"] = "src/leffect/schemaparser.lua",
    ["leffect.schematransformation"] = "src/leffect/schematransformation.lua",
    ["leffect.scope"] = "src/leffect/scope.lua",
    ["leffect.semaphore"] = "src/leffect/semaphore.lua",
    ["leffect.sink"] = "src/leffect/sink.lua",
    ["leffect.stream"] = "src/leffect/stream.lua",
    ["leffect.subscriptionref"] = "src/leffect/subscriptionref.lua",
    ["leffect.synchronizedref"] = "src/leffect/synchronizedref.lua",
    ["leffect.take"] = "src/leffect/take.lua",
    ["leffect.tracer"] = "src/leffect/tracer.lua",
    ["leffect.txchunk"] = "src/leffect/txchunk.lua",
    ["leffect.txdeferred"] = "src/leffect/txdeferred.lua",
    ["leffect.txhashmap"] = "src/leffect/txhashmap.lua",
    ["leffect.txhashset"] = "src/leffect/txhashset.lua",
    ["leffect.txpriorityqueue"] = "src/leffect/txpriorityqueue.lua",
    ["leffect.txpubsub"] = "src/leffect/txpubsub.lua",
    ["leffect.txqueue"] = "src/leffect/txqueue.lua",
    ["leffect.txreentrantlock"] = "src/leffect/txreentrantlock.lua",
    ["leffect.txref"] = "src/leffect/txref.lua",
    ["leffect.txsemaphore"] = "src/leffect/txsemaphore.lua",
    ["leffect.txsubscriptionref"] = "src/leffect/txsubscriptionref.lua",
    ["leffect.waitlist"] = "src/leffect/waitlist.lua",
  },
}
