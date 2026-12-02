-- The functions that waited for Option and Result
-- (specifications/69-runtime-options.md §69). Expected values come from v4
-- 4.1.5 under Node (§71).

local leffect = require("leffect")
local Cause = leffect.Cause
local Context = leffect.Context
local Deferred = leffect.Deferred
local Effect = leffect.Effect
local Exit = leffect.Exit
local Option = leffect.Option
local PubSub = leffect.PubSub
local Queue = leffect.Queue
local Ref = leffect.Ref
local Result = leffect.Result
local Semaphore = leffect.Semaphore
local SynchronizedRef = leffect.SynchronizedRef
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

local some, none = Option.some, Option.none
local run = Effect.runSync

local function str(v)
  return tostring(v)
end

describe("Option and Result in the runtime", function()
  describe("Effect", function()
    it("option", function()
      assert.are.equal("some(1)", str(run(Effect.option(Effect.succeed(1)))))
      assert.are.equal(none(), run(Effect.option(Effect.fail("e"))))
      local died = Effect.runSyncExit(Effect.option(Effect.die("d")))
      assert.are.same({ "Die" }, h.tags(h.causeOf(died)))
      local interrupted = Effect.runSyncExit(Effect.option(Effect.interrupt))
      h.assertInterrupted(interrupted)
    end)

    it("result", function()
      assert.are.equal("success(1)", str(run(Effect.result(Effect.succeed(1)))))
      assert.are.equal('failure("e")', str(run(Effect.result(Effect.fail("e")))))
      local died = Effect.runSyncExit(Effect.result(Effect.die("d")))
      assert.are.same({ "Die" }, h.tags(h.causeOf(died)))
      assert.are.equal("success(2)", str(run(Effect.succeed(2):result())))
    end)

    it("fromOption", function()
      assert.are.equal(1, run(Effect.fromOption(some(1))))
      local exit = Effect.runSyncExit(Effect.fromOption(none()))
      local found, err = Cause.findError(h.causeOf(exit))
      assert.is_true(found)
      assert.are.equal("NoSuchElementError", err._tag)
      assert.are.equal("Effect.fromOption: Option.none", err.message)
      exit = Effect.runSyncExit(Effect.fromOption(none(), function()
        return "custom"
      end))
      assert.are.equal("custom", select(2, Cause.findError(h.causeOf(exit))))
      assert.has_error(function()
        ---@diagnostic disable-next-line: missing-fields
        Effect.fromOption({ _tag = "None" })
      end)
    end)

    it("fromResult, asSome, succeedSome, succeedNone", function()
      assert.are.equal(1, run(Effect.fromResult(Result.succeed(1))))
      local exit = Effect.runSyncExit(Effect.fromResult(Result.fail("e")))
      assert.are.equal("e", select(2, Cause.findError(h.causeOf(exit))))
      assert.are.equal("some(1)", str(run(Effect.asSome(Effect.succeed(1)))))
      assert.are.equal("some(1)", str(run(Effect.succeedSome(1))))
      assert.are.equal(none(), run(Effect.succeedNone))
    end)

    it("when runs self only on true", function()
      local ran = 0
      local eff = Effect.sync(function()
        ran = ran + 1
        return ran
      end)
      assert.are.equal(none(), run(Effect.when(eff, Effect.succeed(false))))
      assert.are.equal(0, ran)
      assert.are.equal("some(1)", str(run(eff:when(Effect.succeed(true)))))
    end)

    it("transposeOption and catchNoSuchElement", function()
      assert.are.equal("some(1)", str(run(Effect.transposeOption(some(Effect.succeed(1))))))
      assert.are.equal(none(), run(Effect.transposeOption(none())))
      assert.are.equal(none(), run(Effect.catchNoSuchElement(Effect.fromOption(none()))))
      assert.are.equal("some(1)", str(run(Effect.catchNoSuchElement(Effect.succeed(1)))))
      local exit = Effect.runSyncExit(Effect.catchNoSuchElement(Effect.fail("x")))
      assert.are.equal("x", select(2, Cause.findError(h.causeOf(exit))))
    end)

    it("findFirst stops at the first true, counting from 1", function()
      local calls = {}
      local found = run(Effect.findFirst({ 1, 2, 3 }, function(n, i)
        calls[#calls + 1] = i
        return Effect.succeed(n > 1)
      end))
      assert.are.equal("some(2)", str(found))
      assert.are.same({ 1, 2 }, calls)
      assert.are.equal(
        none(),
        run(Effect.findFirst({ 1, 2, 3 }, function(n)
          return Effect.succeed(n > 5)
        end))
      )
    end)

    it("timeoutOption", function()
      local scheduler = TestScheduler.new()
      local fast = scheduler:fork(Effect.timeoutOption(Effect.succeed(1), 10))
      scheduler:runAll()
      assert.are.equal("some(1)", str(h.valueOf(fast.exit)))

      local finalized = false
      local slow = scheduler:fork(Effect.timeoutOption(
        Effect.never:ensuring(Effect.sync(function()
          finalized = true
        end)),
        10
      ))
      scheduler:advance(9)
      assert.is_nil(slow.exit)
      scheduler:advance(1)
      assert.are.equal(none(), h.valueOf(slow.exit))
      assert.is_true(finalized)

      local failed = scheduler:run(Effect.timeoutOption(Effect.fail("e"), 10))
      assert.are.equal("e", select(2, Cause.findError(h.causeOf(failed))))
    end)

    it("serviceOption", function()
      local K = Context.Service("K")
      local R = Context.Reference("R", {
        defaultValue = function()
          return 7
        end,
      })
      assert.are.equal(none(), run(Effect.serviceOption(K)))
      assert.are.equal("some(5)", str(run(Effect.provideService(Effect.serviceOption(K), K, 5))))
      assert.are.equal("some(7)", str(run(Effect.serviceOption(R))))
    end)

    it("all with mode = result", function()
      local results = run(Effect.all({ Effect.fail(1), Effect.succeed(2) }, { mode = "result" }))
      assert.are.equal(2, results.n)
      assert.are.equal("failure(1)", str(results[1]))
      assert.are.equal("success(2)", str(results[2]))

      local concurrent =
        run(Effect.all({ Effect.fail(1), Effect.succeed(2) }, { mode = "result", concurrency = 2 }))
      assert.are.same({ "failure(1)", "success(2)" }, { str(concurrent[1]), str(concurrent[2]) })

      local record =
        run(Effect.all({ a = Effect.succeed(1), b = Effect.fail("e") }, { mode = "result" }))
      assert.are.same({ "success(1)", 'failure("e")' }, { str(record.a), str(record.b) })

      local died =
        Effect.runSyncExit(Effect.all({ Effect.succeed(1), Effect.die("d") }, { mode = "result" }))
      assert.are.same({ "Die" }, h.tags(h.causeOf(died)))

      ---@diagnostic disable-next-line: assign-type-mismatch
      local bad = Effect.runSyncExit(Effect.all({}, { mode = "nope" }))
      assert.are.same({ "Die" }, h.tags(h.causeOf(bad)))
      assert.are.equal(1, run(Effect.all({ Effect.succeed(1) }, { mode = "default" }))[1])
    end)
  end)

  describe("Context, Exit and Cause", function()
    it("Context.getOption and addOrOmit", function()
      local K = Context.Service("K")
      local R = Context.Reference("R", {
        defaultValue = function()
          return 7
        end,
      })
      assert.are.equal(none(), Context.getOption(Context.empty(), K))
      assert.are.equal("some(1)", str(Context.getOption(Context.make(K, 1), K)))
      assert.are.equal("some(7)", str(Context.getOption(Context.empty(), R)))
      local omitted = Context.addOrOmit(Context.make(K, 1), K, none())
      assert.are.equal(none(), Context.getOption(omitted, K))
      local added = Context.addOrOmit(Context.empty(), K, some(2))
      assert.are.equal("some(2)", str(Context.getOption(added, K)))
    end)

    it("Exit's Option functions", function()
      assert.are.equal("some(1)", str(Exit.getSuccess(Exit.succeed(1))))
      assert.are.equal(none(), Exit.getSuccess(Exit.fail(1)))
      assert.are.equal(none(), Exit.getCause(Exit.succeed(1)))
      assert.is_true(Cause.isCause(Exit.getCause(Exit.fail(1)).value))
      assert.are.equal('some("e")', str(Exit.findErrorOption(Exit.fail("e"))))
      assert.are.equal(none(), Exit.findErrorOption(Exit.succeed(1)))
    end)

    it("Cause.findErrorOption", function()
      assert.are.equal(none(), Cause.findErrorOption(Cause.die("d")))
      assert.are.equal('some("e")', str(Cause.findErrorOption(Cause.fail("e"))))
    end)
  end)

  describe("the primitives", function()
    it("Queue.poll never waits", function()
      local polled = run(Effect.gen(function(go)
        local q = go(Queue.unbounded())
        go(Queue.offer(q, 1))
        return { go(Queue.poll(q)), go(q:poll()) }
      end))
      assert.are.same({ "some(1)", "none()" }, { str(polled[1]), str(polled[2]) })

      local finished = run(Effect.gen(function(go)
        local q = go(Queue.unbounded())
        go(Queue.offer(q, 1))
        go(Queue.finish(q))
        return { go(Queue.poll(q)), go(Queue.poll(q)) }
      end))
      assert.are.same({ "some(1)", "none()" }, { str(finished[1]), str(finished[2]) })

      local failed = run(Effect.gen(function(go)
        local q = go(Queue.unbounded())
        go(Queue.fail(q, "boom"))
        return go(Queue.poll(q))
      end))
      assert.are.equal(none(), failed)
    end)

    it("Deferred.poll", function()
      local result = run(Effect.gen(function(go)
        local d = go(Deferred.make())
        local before = go(Deferred.poll(d))
        go(Deferred.succeed(d, 1))
        local after = go(d:poll())
        return { before, after }
      end))
      assert.are.equal(none(), result[1])
      assert.is_true(Exit.isExit(result[2].value))
      assert.are.equal(1, result[2].value.value)

      local runs = 0
      local values = run(Effect.gen(function(go)
        local d = go(Deferred.make())
        go(Deferred.completeWith(
          d,
          Effect.sync(function()
            runs = runs + 1
            return runs
          end)
        ))
        local held = go(Deferred.poll(d)).value
        return { go(held), go(held) }
      end))
      assert.are.same({ 1, 2 }, values)
      assert.are.equal(2, runs)
    end)

    it("Ref's Some functions", function()
      local result = run(Effect.gen(function(go)
        local r = go(Ref.make(1))
        go(Ref.updateSome(r, function()
          return none()
        end))
        local a = go(Ref.get(r))
        go(r:updateSome(function(n)
          return some(n + 1)
        end))
        local b = go(Ref.get(r))
        local c = go(Ref.modifySome(r, function()
          return "c", none()
        end))
        local d = go(Ref.modifySome(r, function()
          return "d", some(5)
        end))
        local old = go(Ref.getAndUpdateSome(r, function(n)
          return some(n + 1)
        end))
        local kept = go(Ref.updateSomeAndGet(r, function()
          return none()
        end))
        return { a, b, c, d, old, kept }
      end))
      assert.are.same({ 1, 2, "c", "d", 5, 6 }, result)

      local exit = Effect.runSyncExit(Effect.gen(function(go)
        local r = go(Ref.make(1))
        return go(Ref.modifySome(r, function()
          ---@diagnostic disable-next-line: missing-return-value
          return "only"
        end))
      end))
      assert.are.same({ "Die" }, h.tags(h.causeOf(exit)))
    end)

    it("SynchronizedRef's Some functions", function()
      local result = run(Effect.gen(function(go)
        local r = go(SynchronizedRef.make(1))
        go(SynchronizedRef.updateSome(r, function()
          return none()
        end))
        local a = go(SynchronizedRef.get(r))
        local old = go(r:getAndUpdateSome(function(n)
          return some(n + 1)
        end))
        local kept = go(SynchronizedRef.updateSomeAndGet(r, function()
          return none()
        end))
        local m = go(SynchronizedRef.modifySome(r, function()
          return "m", some(9)
        end))
        return { a, old, kept, m, go(SynchronizedRef.get(r)) }
      end))
      assert.are.same({ 1, 1, 2, "m", 9 }, result)
    end)

    it("SynchronizedRef's SomeEffect functions (below the cut line)", function()
      local result = run(Effect.gen(function(go)
        local r = go(SynchronizedRef.make(1))
        go(SynchronizedRef.updateSomeEffect(r, function(n)
          return Effect.succeed(some(n + 1))
        end))
        local a = go(SynchronizedRef.get(r))
        local old = go(SynchronizedRef.getAndUpdateSomeEffect(r, function()
          return Effect.succeed(none())
        end))
        local new = go(SynchronizedRef.updateSomeAndGetEffect(r, function(n)
          return Effect.succeed(some(n * 10))
        end))
        local m = go(SynchronizedRef.modifySomeEffect(r, function()
          return Effect.succeed({ "m", none() })
        end))
        return { a, old, new, m, go(SynchronizedRef.get(r)) }
      end))
      assert.are.same({ 2, 2, 20, "m", 20 }, result)

      local unchanged = run(Effect.gen(function(go)
        local r = go(SynchronizedRef.make(1))
        go(Effect.exit(SynchronizedRef.updateSomeEffect(r, function()
          return Effect.fail("no")
        end)))
        return go(SynchronizedRef.get(r))
      end))
      assert.are.equal(1, unchanged)
    end)

    it("Semaphore.withPermitsIfAvailable", function()
      local ran = 0
      local eff = Effect.sync(function()
        ran = ran + 1
        return "ran"
      end)
      local result = run(Effect.gen(function(go)
        local s = go(Semaphore.make(1))
        local a = go(Semaphore.withPermitsIfAvailable(s, 1, eff))
        local b = go(s:withPermitsIfAvailable(2, eff))
        go(Effect.exit(Semaphore.withPermitsIfAvailable(s, 1, Effect.fail("x"))))
        local c = go(Semaphore.withPermitsIfAvailable(s, 1, eff))
        return { a, b, c }
      end))
      assert.are.same(
        { 'some("ran")', "none()", 'some("ran")' },
        { str(result[1]), str(result[2]), str(result[3]) }
      )
      assert.are.equal(2, ran)
    end)

    it("withPermitsIfAvailable gives the permits back after an interrupt", function()
      local scheduler = TestScheduler.new()
      local sem = run(Semaphore.make(1))
      local fiber = scheduler:fork(Semaphore.withPermitsIfAvailable(sem, 1, Effect.never))
      scheduler:flush()
      assert.are.equal(none(), run(Semaphore.withPermitsIfAvailable(sem, 1, Effect.void)))
      scheduler:fork(fiber:interrupt())
      scheduler:runAll()
      assert.are.equal("some(nil)", str(run(Semaphore.withPermitsIfAvailable(sem, 1, Effect.void))))
    end)

    it("PubSub.remainingUnsafe", function()
      local result = run(Effect.scoped(Effect.gen(function(go)
        local p = go(PubSub.unbounded())
        local s = go(PubSub.subscribe(p))
        go(PubSub.publish(p, 1))
        local a = s:remainingUnsafe()
        go(PubSub.shutdown(p))
        return { a, PubSub.remainingUnsafe(s) }
      end)))
      assert.are.same({ "some(1)", "none()" }, { str(result[1]), str(result[2]) })
    end)
  end)
end)
