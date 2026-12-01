-- Clock, sleep, delay and timed (specifications/51-clock.md §51–§52), with
-- the durations of specifications/58-duration.md §59, and the current fiber
-- (§51.4).

local leffect = require("leffect")
local Cause = leffect.Cause
local Clock = leffect.Clock
local Duration = leffect.Duration
local Effect = leffect.Effect
local Fiber = leffect.Fiber
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

describe("Clock", function()
  local scheduler
  before_each(function()
    scheduler = TestScheduler.new()
  end)

  describe("the default clock on the test scheduler", function()
    it("starts at 0 and moves with the virtual clock", function()
      local times = {}
      local program = Effect.gen(function(run)
        times[1] = run(Clock.currentTimeMillis)
        run(Effect.sleep(250))
        times[2] = run(Clock.currentTimeMillis)
        times[3] = run(Clock.currentTimeNanos)
        times[4] = run(Clock.monotonicTimeNanos)
      end)
      scheduler:run(program)
      assert.are.same({ 0, 250, 250e6, 250e6 }, times)
    end)

    it("gives whole milliseconds when the scheduler's time isn't whole", function()
      local fiber = scheduler:fork(Effect.sleep(0.5):flatMap(function()
        return Clock.currentTimeMillis
      end))
      scheduler:runAll()
      assert.are.equal(0, h.valueOf(fiber.exit))
      local nanos = scheduler:fork(Clock.currentTimeNanos)
      scheduler:runAll()
      assert.are.equal(0.5e6, h.valueOf(nanos.exit))
    end)

    it("reads the same scheduler from the unsafe methods", function()
      scheduler:advance(40)
      local exit = scheduler:run(Effect.service(Clock.Clock):map(function(clock)
        return {
          clock:currentTimeMillisUnsafe(),
          clock:currentTimeNanosUnsafe(),
          clock:monotonicTimeNanosUnsafe(),
        }
      end))
      assert.are.same({ 40, 40e6, 40e6 }, h.valueOf(exit))
    end)

    it("is what Effect.service returns", function()
      local exit = scheduler:run(Effect.service(Clock.Clock):flatMap(function(clock)
        return clock:sleep(10):flatMap(function()
          return clock.currentTimeMillis
        end)
      end))
      assert.are.equal(10, h.valueOf(exit))
    end)

    it("reads each fiber's own scheduler", function()
      local other = TestScheduler.new()
      other:advance(1000)
      scheduler:advance(5)
      local a = scheduler:fork(Clock.currentTimeMillis)
      local b = other:fork(Clock.currentTimeMillis)
      scheduler:runAll()
      other:runAll()
      assert.are.equal(5, h.valueOf(a.exit))
      assert.are.equal(1000, h.valueOf(b.exit))
    end)

    it("falls back to os.time outside a fiber, never going down", function()
      local clock = Effect.runSync(Effect.service(Clock.Clock))
      local before = os.time()
      local wall = clock:currentTimeMillisUnsafe()
      assert.is_true(wall >= before * 1000 and wall <= (os.time() + 1) * 1000)
      local m1 = clock:monotonicTimeNanosUnsafe()
      local m2 = clock:monotonicTimeNanosUnsafe()
      assert.is_true(m2 >= m1)
      assert.is_true(clock:currentTimeNanosUnsafe() >= before * 1e9)
    end)
  end)

  describe("a provided Clock", function()
    -- A clock whose sleep succeeds at once, and whose time is fixed.
    local function instantClock(log)
      local clock = {}
      function clock.currentTimeMillisUnsafe()
        return 7
      end
      function clock.currentTimeNanosUnsafe()
        return 7e6
      end
      function clock.monotonicTimeNanosUnsafe()
        return 0
      end
      clock.currentTimeMillis = Effect.succeed(7)
      clock.currentTimeNanos = Effect.succeed(7e6)
      clock.monotonicTimeNanos = Effect.succeed(0)
      function clock.sleep(_, duration)
        log[#log + 1] = duration
        return Effect.void
      end
      return clock
    end

    it("is used by currentTimeMillis, sleep and timeout", function()
      local log = {}
      local program = Effect.gen(function(run)
        local t = run(Clock.currentTimeMillis)
        run(Effect.sleep(1000))
        local exit = run(Effect.timeout(Effect.never, 500):exit())
        return { t, exit }
      end)
      local fiber = scheduler:fork(program:provideService(Clock.Clock, instantClock(log)))
      scheduler:flush()
      assert.are.equal(0, scheduler:pendingTimers())
      local result = h.valueOf(fiber.exit)
      assert.are.equal(7, result[1])
      local found, err = Cause.findError(h.causeOf(result[2]))
      assert.is_true(found)
      assert.are.equal("TimeoutError", err._tag)
      assert.are.equal(2, #log)
      assert.is_true(Duration.isDuration(log[1]) and Duration.isDuration(log[2]))
      assert.are.equal(1000, Duration.toMillis(log[1]))
      assert.are.equal(500, Duration.toMillis(log[2]))
    end)
  end)

  describe("sleep", function()
    it("only yields for 0, a negative time, or NaN", function()
      for _, ms in ipairs({ 0, -5, 0 / 0 }) do
        local fiber = scheduler:fork(Effect.sleep(ms):as("woke"))
        assert.are.equal(0, scheduler:pendingTimers())
        scheduler:flush()
        assert.are.equal("woke", h.valueOf(fiber.exit))
        assert.are.equal(0, scheduler:pendingTimers())
      end
    end)

    it("never ends for math.huge, sets no timer, and can be interrupted", function()
      local fiber = h.started(scheduler, Effect.sleep(math.huge))
      assert.are.equal(0, scheduler:pendingTimers())
      scheduler:runAll()
      assert.is_nil(fiber.exit)
      scheduler:fork(fiber:interrupt())
      scheduler:runAll()
      h.assertInterrupted(fiber.exit)
    end)

    it("dies with Invalid Input for an input that isn't a duration", function()
      for _, input in ipairs({ "10", "infinity" }) do
        local exit = scheduler:run(Effect.sleep(input))
        local found, defect = Cause.findDefect(h.causeOf(exit))
        assert.is_true(found)
        assert.matches("^Invalid Input: " .. input, tostring(defect))
      end
    end)

    it("ends at the same time for every form of the same duration", function()
      for _, input in ipairs({ 1000, "1 second", { seconds = 1 }, Duration.seconds(1), { 1, 0 } }) do
        local s = TestScheduler.new()
        local fiber = h.started(s, Effect.sleep(input):as("woke"))
        s:advance(999)
        assert.is_nil(fiber.exit)
        s:advance(1)
        assert.are.equal("woke", h.valueOf(fiber.exit))
      end
    end)

    it("never ends for Infinity, and sets no timer", function()
      local fiber = h.started(scheduler, Effect.sleep("Infinity"))
      assert.are.equal(0, scheduler:pendingTimers())
      scheduler:runAll()
      assert.is_nil(fiber.exit)
    end)

    it("only yields for -Infinity", function()
      local fiber = scheduler:fork(Effect.sleep(Duration.negativeInfinity):as("woke"))
      scheduler:flush()
      assert.are.equal("woke", h.valueOf(fiber.exit))
    end)
  end)

  it("delay, timeout and timeoutOrElse take any duration input", function()
    local ran = {}
    local eff = Effect.sync(function()
      ran[#ran + 1] = scheduler:now()
    end)
    h.started(scheduler, eff:delay("100 millis"))
    h.started(scheduler, eff:delay({ milliseconds = 100 }))
    local timedOut = h.started(scheduler, Effect.never:timeout("50 millis"))
    local orElse = h.started(
      scheduler,
      Effect.never:timeoutOrElse(Duration.millis(60), function()
        return Effect.succeed("else")
      end)
    )
    scheduler:advance(50)
    local found, err = Cause.findError(h.causeOf(timedOut.exit))
    assert.is_true(found)
    assert.are.equal("TimeoutError", err._tag)
    assert.is_nil(orElse.exit)
    scheduler:advance(10)
    assert.are.equal("else", h.valueOf(orElse.exit))
    scheduler:advance(40)
    assert.are.same({ 100, 100 }, ran)
  end)

  it("delay runs the effect after the time, and not before", function()
    local ran = {}
    local eff = Effect.sync(function()
      ran[#ran + 1] = scheduler:now()
    end)
    local a = h.started(scheduler, Effect.delay(eff, 100))
    local b = h.started(scheduler, eff:delay(100))
    scheduler:advance(99)
    assert.are.same({}, ran)
    scheduler:advance(1)
    assert.are.same({ 100, 100 }, ran)
    assert.is_not_nil(a.exit)
    assert.is_not_nil(b.exit)
  end)

  describe("timed", function()
    it("succeeds with the elapsed time as a Duration, and the value", function()
      local result = h.valueOf(scheduler:run(Effect.timed(Effect.sleep(40):as("v"))))
      assert.is_true(Duration.isDuration(result[1]))
      assert.is_true(Duration.equals(result[1], Duration.millis(40)))
      assert.are.equal("v", result[2])
      local other = h.valueOf(scheduler:run(Effect.sleep(40):timed()))
      assert.are.equal(40, Duration.toMillis(other[1]))
      assert.is_nil(other[2])
    end)

    it("lets a failure through", function()
      local exit = scheduler:run(Effect.timed(Effect.fail("boom")))
      local found, err = Cause.findError(h.causeOf(exit))
      assert.is_true(found)
      assert.are.equal("boom", err)
    end)
  end)

  it("has clockWith on Effect too", function()
    assert.are.equal(Clock.clockWith, Effect.clockWith)
  end)
end)

describe("Fiber.getCurrent", function()
  local scheduler
  before_each(function()
    scheduler = TestScheduler.new()
  end)

  it("is the running fiber, the one withFiber gives", function()
    local exit = scheduler:run(Effect.withFiber(function(fiber)
      return Effect.sync(function()
        return Fiber.getCurrent() == fiber
      end)
    end))
    assert.is_true(h.valueOf(exit))
  end)

  it("is the child inside a forked fiber", function()
    local parent, child
    local program = Effect.gen(function(run)
      parent = Fiber.getCurrent()
      local fiber = run(Effect.fork(Effect.sync(function()
        child = Fiber.getCurrent()
      end)))
      run(fiber:join())
      return fiber
    end)
    local exit, root = scheduler:run(program)
    assert.are.equal(root, parent)
    assert.are.equal(h.valueOf(exit), child)
    assert.are_not.equal(parent, child)
  end)

  it("is nil outside every loop", function()
    assert.is_nil(Fiber.getCurrent())
    local seen = "unset" ---@type any
    scheduler:schedule(function()
      seen = Fiber.getCurrent()
    end)
    scheduler:run(Effect.succeed(1))
    assert.is_nil(seen)
    assert.is_nil(Fiber.getCurrent())
  end)

  it("restores the outer fiber after a nested runSync", function()
    local exit = scheduler:run(Effect.sync(function()
      local outer = Fiber.getCurrent()
      local inner = Effect.runSync(Effect.sync(function()
        return Fiber.getCurrent()
      end))
      return { outer ~= nil, inner ~= nil and inner ~= outer, Fiber.getCurrent() == outer }
    end))
    assert.are.same({ true, true, true }, h.valueOf(exit))
  end)

  it("is restored after a defect", function()
    scheduler:run(Effect.sync(function()
      error("boom")
    end))
    assert.is_nil(Fiber.getCurrent())
    local exit = scheduler:run(Effect.sync(function()
      local outer = Fiber.getCurrent()
      pcall(Effect.runSync, Effect.die("inner"))
      return Fiber.getCurrent() == outer
    end))
    assert.is_true(h.valueOf(exit))
  end)
end)
