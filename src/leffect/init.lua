--- Leffect: an Effect TS-style effect system for Lua.
---
--- ```lua
--- local leffect = require("leffect")
--- local Effect = leffect.Effect
---
--- local answer = Effect.succeed(20)
---   :map(function(n) return n + 1 end)
---   :flatMap(function(n) return Effect.succeed(n * 2) end)
--- print(Effect.runSync(answer)) --> 42
---
--- local program = Effect.gen(function(run)
---   local n = run(answer)
---   return n + 1
--- end)
--- print(Effect.runSync(program)) --> 43
--- ```
---
--- Fibers run on a scheduler; `leffect.scheduler.test` is a virtual-clock
--- scheduler for tests.

return {
  Cause = require("leffect.cause"),
  Clock = require("leffect.clock"),
  Console = require("leffect.console"),
  Context = require("leffect.context"),
  Deferred = require("leffect.deferred"),
  Duration = require("leffect.duration"),
  Effect = require("leffect.effect"),
  Equal = require("leffect.equal"),
  Exit = require("leffect.exit"),
  Fiber = require("leffect.fiber"),
  Hash = require("leffect.hash"),
  HashMap = require("leffect.hashmap"),
  HashSet = require("leffect.hashset"),
  Latch = require("leffect.latch"),
  Layer = require("leffect.layer"),
  LogLevel = require("leffect.loglevel"),
  Logger = require("leffect.logger"),
  Option = require("leffect.option"),
  PubSub = require("leffect.pubsub"),
  Pull = require("leffect.pull"),
  Random = require("leffect.random"),
  Queue = require("leffect.queue"),
  Ref = require("leffect.ref"),
  References = require("leffect.references"),
  Result = require("leffect.result"),
  Schedule = require("leffect.schedule"),
  Schema = require("leffect.schema"),
  SchemaGetter = require("leffect.schemagetter"),
  SchemaIssue = require("leffect.schemaissue"),
  SchemaTransformation = require("leffect.schematransformation"),
  Scope = require("leffect.scope"),
  Semaphore = require("leffect.semaphore"),
  Sink = require("leffect.sink"),
  Stream = require("leffect.stream"),
  SubscriptionRef = require("leffect.subscriptionref"),
  SynchronizedRef = require("leffect.synchronizedref"),
  Take = require("leffect.take"),
  Tracer = require("leffect.tracer"),
  TxChunk = require("leffect.txchunk"),
  TxDeferred = require("leffect.txdeferred"),
  TxHashMap = require("leffect.txhashmap"),
  TxHashSet = require("leffect.txhashset"),
  TxPriorityQueue = require("leffect.txpriorityqueue"),
  TxPubSub = require("leffect.txpubsub"),
  TxQueue = require("leffect.txqueue"),
  TxReentrantLock = require("leffect.txreentrantlock"),
  TxRef = require("leffect.txref"),
  TxSemaphore = require("leffect.txsemaphore"),
  TxSubscriptionRef = require("leffect.txsubscriptionref"),
  --- Runs an effect from an `Effect.gen` body; the same function the body
  --- gets as its argument.
  run = require("leffect.runtime").run,
}
