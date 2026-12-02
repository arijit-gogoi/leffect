-- Log calls, levels, annotations, log spans and loggers for a region
-- (specifications/74-logging.md §74–§75). Expected values come from v4 4.1.5
-- under Node (%TEMP%/v4scripts/log.mjs, lg2.mjs).

local leffect = require("leffect")
local Cause = leffect.Cause
local Clock = leffect.Clock
local Context = leffect.Context
local Effect = leffect.Effect
local Exit = leffect.Exit
local Fiber = leffect.Fiber
local LogLevel = leffect.LogLevel
local Logger = leffect.Logger
local References = leffect.References
local Scope = leffect.Scope
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

--- A list of the options each call passed, and a logger that records them.
local function capture()
  local seen = {}
  return seen, Logger.make(function(options)
    seen[#seen + 1] = options
  end)
end

local function messages(options)
  local out = {}
  for i = 1, options.message.n do
    out[i] = options.message[i]
  end
  return out
end

describe("logging", function()
  local scheduler
  before_each(function()
    scheduler = TestScheduler.new()
  end)

  --- Runs `effect` with `logger` as the only logger; returns the exit.
  local function runWith(effect, logger)
    return scheduler:run(Effect.provide(effect, Logger.layer({ logger })))
  end

  describe("a log call (§74.3)", function()
    it("reaches each logger once with v4's five fields", function()
      local seen, cap = capture()
      local id
      local exit = runWith(
        Effect.log("hello"):flatMap(function()
          return Effect.sync(function()
            id = Fiber.getCurrent().id
          end)
        end),
        cap
      )
      assert.is_true(exit._tag == "Success")
      assert.are.equal(1, #seen)
      local o = seen[1]
      assert.are.same({ "hello", n = 1 }, o.message)
      assert.are.equal("Info", o.logLevel)
      assert.is_true(Cause.isEmpty(o.cause))
      assert.are.equal(id, o.fiber.id)
      assert.are.equal(0, o.date)
    end)

    it("succeeds with nil", function()
      local _, cap = capture()
      assert.is_nil(h.valueOf(runWith(Effect.log("x"), cap)))
    end)

    it("reads the date from the Clock", function()
      local seen, cap = capture()
      scheduler:advance(1700000000123)
      runWith(Effect.log("x"), cap)
      assert.are.equal(1700000000123, seen[1].date)
    end)

    it("counts nil messages", function()
      local seen, cap = capture()
      runWith(Effect.log("a", nil), cap)
      assert.are.equal(2, seen[1].message.n)
      assert.are.equal("a", seen[1].message[1])
    end)

    it("gives an empty list for no messages", function()
      local seen, cap = capture()
      runWith(Effect.log(), cap)
      assert.are.equal(0, seen[1].message.n)
    end)

    it("takes causes out of the messages and combines them in order", function()
      local seen, cap = capture()
      runWith(Effect.log("msg", Cause.fail("a"), "mid", Cause.die("d")), cap)
      assert.are.same({ "msg", "mid" }, messages(seen[1]))
      assert.are.equal(2, seen[1].message.n)
      assert.are.same({ "Fail", "Die" }, h.tags(seen[1].cause))
      assert.are.equal("a", seen[1].cause.reasons[1].error)
      assert.are.equal("d", seen[1].cause.reasons[2].defect)
    end)

    it("passes a new options table to each logger", function()
      local tables = {}
      local function rec()
        return Logger.make(function(o)
          tables[#tables + 1] = o
          o.message = nil
        end)
      end
      scheduler:run(Effect.provide(Effect.log("x"), Logger.layer({ rec(), rec() })))
      assert.are.equal(2, #tables)
      assert.are_not.equal(tables[1], tables[2])
    end)

    it("dies when a logger raises, and skips the loggers after it", function()
      local seen, cap = capture()
      local bad = Logger.make(function()
        error({ _tag = "Broke" })
      end)
      local exit = scheduler:run(Effect.provide(Effect.log("x"), Logger.layer({ bad, cap })))
      assert.are.same({ "Die" }, h.tags(h.causeOf(exit)))
      assert.are.same({ _tag = "Broke" }, h.causeOf(exit).reasons[1].defect)
      assert.are.equal(0, #seen)
    end)

    it("calls no logger and reads no clock below the minimum", function()
      local seen, cap = capture()
      local reads = 0
      local clock = setmetatable({
        currentTimeMillisUnsafe = function()
          reads = reads + 1
          return 0
        end,
      }, { __index = Context.get(Context.empty(), Clock.Clock) })
      runWith(Effect.logDebug("d"):provideService(Clock.Clock, clock), cap)
      assert.are.equal(0, #seen)
      assert.are.equal(0, reads)
      runWith(Effect.logInfo("i"):provideService(Clock.Clock, clock), cap)
      assert.are.equal(1, #seen)
      assert.are.equal(1, reads)
    end)
  end)

  describe("levels (§74.2, §75.1)", function()
    local function levelsOf(effect)
      local seen, cap = capture()
      runWith(effect, cap)
      local out = {}
      for i, o in ipairs(seen) do
        out[i] = o.logLevel .. ":" .. tostring(o.message[1])
      end
      return out
    end

    local all = Effect.all({
      Effect.logTrace("t"),
      Effect.logDebug("d"),
      Effect.logInfo("i"),
      Effect.logWarning("w"),
      Effect.logError("e"),
      Effect.logFatal("f"),
    })

    it("logs Info and above under the default minimum", function()
      assert.are.same({ "Info:i", "Warn:w", "Error:e", "Fatal:f" }, levelsOf(all))
    end)

    it("follows MinimumLogLevel", function()
      local debug = Effect.all({ Effect.logTrace("t"), Effect.logDebug("d") })
      assert.are.same(
        { "Debug:d" },
        levelsOf(debug:provideService(References.MinimumLogLevel, "Debug"))
      )
      assert.are.same(
        { "Trace:t" },
        levelsOf(Effect.logTrace("t"):provideService(References.MinimumLogLevel, "All"))
      )
      assert.are.same(
        {},
        levelsOf(Effect.logFatal("f"):provideService(References.MinimumLogLevel, "None"))
      )
    end)

    it("logs log at CurrentLogLevel", function()
      assert.are.same(
        { "Warn:x" },
        levelsOf(Effect.log("x"):provideService(References.CurrentLogLevel, "Warn"))
      )
      assert.are.same(
        {},
        levelsOf(Effect.log("x"):provideService(References.CurrentLogLevel, "Debug"))
      )
    end)

    it("logWithLevel takes a level, or the current one", function()
      assert.are.same({ "Warn:w" }, levelsOf(Effect.logWithLevel("Warn")("w")))
      assert.are.same({ "Info:x" }, levelsOf(Effect.logWithLevel()("x")))
    end)

    it("raises on an unknown level", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.logWithLevel("Loud")
      end, "LogLevel: unknown level Loud")
    end)

    it("dies on an unknown level provided as the minimum", function()
      local _, cap = capture()
      local exit = runWith(Effect.log("x"):provideService(References.MinimumLogLevel, "Loud"), cap)
      assert.are.same({ "Die" }, h.tags(h.causeOf(exit)))
    end)
  end)

  describe("annotations (§75.2)", function()
    local function annotationsOf(effect)
      local got
      runWith(
        effect,
        Logger.make(function(o)
          got = o.fiber:getRef(References.CurrentLogAnnotations)
        end)
      )
      return got
    end

    it("adds a key, or each pair of a record", function()
      local got = annotationsOf(
        Effect.log("x"):annotateLogs("k", "v"):annotateLogs({ n = 1, o = { p = { 1 } } })
      )
      assert.are.same({ k = "v", n = 1, o = { p = { 1 } } }, got)
    end)

    it("is a module function too", function()
      local seen = {}
      runWith(
        Effect.annotateLogs(Effect.log("x"), "k", "v"),
        Logger.make(function(o)
          seen[1] = o.fiber:getRef(References.CurrentLogAnnotations)
        end)
      )
      assert.are.same({ k = "v" }, seen[1])
    end)

    it("lets the inner value win", function()
      local seen = {}
      runWith(
        Effect.log("x"):annotateLogs("k", "inner"):annotateLogs("k", "outer"),
        Logger.make(function(o)
          seen[1] = o.fiber:getRef(References.CurrentLogAnnotations)
        end)
      )
      assert.are.same({ k = "inner" }, seen[1])
    end)

    it("removes a key set to nil", function()
      local seen = {}
      runWith(
        Effect.log("x"):annotateLogs("k", nil):annotateLogs({ k = 1, j = 2 }),
        Logger.make(function(o)
          seen[1] = o.fiber:getRef(References.CurrentLogAnnotations)
        end)
      )
      assert.are.same({ j = 2 }, seen[1])
    end)

    it("ends with its region", function()
      local seen = {}
      runWith(
        Effect.all({ Effect.log("in"):annotateLogs("k", "v"), Effect.log("out") }),
        Logger.make(function(o)
          seen[#seen + 1] = o.fiber:getRef(References.CurrentLogAnnotations)
        end)
      )
      assert.are.same({ { k = "v" }, {} }, seen)
    end)

    it("raises on a bad key or record", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.annotateLogs(Effect.void, 1, "v")
      end)
      assert.has_error(function()
        Effect.annotateLogs(Effect.void, { [1] = "v" })
      end)
    end)

    it("annotateLogsScoped sets keys for the rest of the scope", function()
      local seen = {}
      local logger = Logger.make(function(o)
        seen[#seen + 1] = o.fiber:getRef(References.CurrentLogAnnotations)
      end)
      runWith(
        Effect.scoped(Effect.gen(function(run)
          run(Effect.annotateLogsScoped({ a = 1, b = 2 }))
          run(Effect.annotateLogsScoped("a", 3))
          run(Effect.log("in"))
        end)):annotateLogs("b", 0),
        logger
      )
      assert.are.same({ { a = 3, b = 2 } }, seen)
    end)

    it("annotateLogsScoped restores the earlier values when the scope closes", function()
      local seen = {}
      local logger = Logger.make(function(o)
        seen[#seen + 1] = o.fiber:getRef(References.CurrentLogAnnotations)
      end)
      runWith(
        Effect.gen(function(run)
          run(Effect.scoped(Effect.annotateLogsScoped({ a = 1, c = 2 })))
          run(Effect.log("after scope"))
        end):annotateLogs("a", 0),
        logger
      )
      assert.are.same({ { a = 0 } }, seen)
    end)

    it("annotateLogsScoped keeps a key changed since", function()
      -- The scope is closed by hand, inside the region that provides it, and
      -- something with no frame (as another scope's annotateLogsScoped
      -- would) has set a to 2 since.
      local scope = Scope.makeUnsafe()
      local got = annotationsOf(Effect.gen(function(run)
        run(Effect.annotateLogsScoped({ a = 1, b = 1 }))
        run(Effect.withFiber(function(fiber)
          local current = fiber:getRef(References.CurrentLogAnnotations)
          fiber.context =
            Context.add(fiber.context, References.CurrentLogAnnotations, { a = 2, b = current.b })
          return Effect.void
        end))
        run(Scope.close(scope, Exit.void))
        run(Effect.log("after"))
      end):provideService(Scope.Scope, scope))
      -- a changed since it was set, so it stays; b goes away.
      assert.are.same({ a = 2 }, got)
    end)

    it("annotateLogsScoped restores in reverse order within a scope", function()
      local got = annotationsOf(Effect.gen(function(run)
        run(Effect.scoped(Effect.gen(function(run2)
          run2(Effect.annotateLogsScoped({ a = 1, b = 1 }))
          run2(Effect.annotateLogsScoped("b", 2))
        end)))
        run(Effect.log("after"))
      end))
      assert.are.same({}, got)
    end)

    it("annotateLogsScoped dies outside a scope", function()
      local _, cap = capture()
      local exit = runWith(Effect.annotateLogsScoped("a", 1), cap)
      assert.are.same({ "Die" }, h.tags(h.causeOf(exit)))
    end)

    it("is inherited by a forked child, with the spans", function()
      local seen, cap = capture()
      runWith(
        Effect.fork(Effect.log("child"))
          :flatMap(function(f)
            return f:join()
          end)
          :annotateLogs("k", "v")
          :withLogSpan("sp"),
        cap
      )
      assert.are.same({ k = "v" }, seen[1].fiber:getRef(References.CurrentLogAnnotations))
      assert.are.equal("sp", seen[1].fiber:getRef(References.CurrentLogSpans)[1][1])
    end)
  end)

  describe("log spans (§75.3)", function()
    it("pushes the newest span first, with its start time", function()
      local spans
      runWith(
        Effect.log("x"):delay(5):withLogSpan("inner"):delay(3):withLogSpan("outer label"),
        Logger.make(function(o)
          spans = { date = o.date, list = o.fiber:getRef(References.CurrentLogSpans) }
        end)
      )
      assert.are.equal(8, spans.date)
      assert.are.same({ { "inner", 3 }, { "outer label", 0 } }, spans.list)
    end)

    it("raises on a label that isn't a string", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.withLogSpan(Effect.void, 1)
      end)
    end)
  end)

  describe("loggers for a region (§75.4)", function()
    it("withLogger adds after the current loggers, once", function()
      local order = {}
      local function named(name)
        return Logger.make(function()
          order[#order + 1] = name
        end)
      end
      local a, b = named("a"), named("b")
      scheduler:run(
        Effect.provide(
          Effect.log("y"):withLogger(b):withLogger(b):withLogger(a),
          Logger.layer({ a })
        )
      )
      assert.are.same({ "a", "b" }, order)
    end)

    it("withLogger is a module function too", function()
      local seen, cap = capture()
      scheduler:run(Effect.provide(Effect.withLogger(Effect.log("x"), cap), Logger.layer({})))
      assert.are.equal(1, #seen)
    end)
  end)

  describe("fiber:getRef (§74.4)", function()
    it("gives a provided value, or a Reference's default", function()
      local got = {}
      scheduler:run(Effect.withFiber(function(fiber)
        got[1] = fiber:getRef(References.MinimumLogLevel)
        return Effect.void
      end))
      scheduler:run(Effect.withFiber(function(fiber)
        got[2] = fiber:getRef(References.MinimumLogLevel)
        return Effect.void
      end):provideService(References.MinimumLogLevel, "Warn"))
      assert.are.same({ "Info", "Warn" }, got)
    end)
  end)

  describe("LogLevel (§75.5)", function()
    it("lists the levels in v4's order", function()
      assert.are.same(
        { "All", "Fatal", "Error", "Warn", "Info", "Debug", "Trace", "None" },
        LogLevel.values
      )
    end)

    it("gives v4's ordinals", function()
      local got = {}
      for i, level in ipairs(LogLevel.values) do
        got[i] = LogLevel.getOrdinal(level)
      end
      assert.are.same(
        { -9007199254740991, 50000, 40000, 30000, 20000, 10000, 0, 9007199254740991 },
        got
      )
    end)

    it("compares by ordinal", function()
      assert.is_true(LogLevel.isGreaterThan("Info", "Debug"))
      assert.is_false(LogLevel.isGreaterThan("Debug", "Info"))
      assert.is_false(LogLevel.isGreaterThan("Info", "Info"))
      assert.is_true(LogLevel.isGreaterThanOrEqualTo("Info", "Info"))
      assert.is_false(LogLevel.isGreaterThanOrEqualTo("Debug", "Info"))
      assert.is_true(LogLevel.isLessThan("All", "Trace"))
      assert.is_false(LogLevel.isLessThan("Trace", "Trace"))
      assert.is_true(LogLevel.isLessThanOrEqualTo("Trace", "Trace"))
      assert.is_false(LogLevel.isLessThanOrEqualTo("None", "Fatal"))
    end)

    it("raises on an unknown level", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        LogLevel.getOrdinal("Loud")
      end, "LogLevel: unknown level Loud")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        LogLevel.isGreaterThan("Info", nil)
      end, "LogLevel: unknown level nil")
    end)

    it("isEnabled follows the minimum", function()
      local exit = scheduler:run(Effect.all({
        LogLevel.isEnabled("Debug"),
        LogLevel.isEnabled("Info"),
        LogLevel.isEnabled("Fatal"),
      }))
      assert.are.same({ false, true, true, n = 3 }, h.valueOf(exit))
      local debug = scheduler:run(
        LogLevel.isEnabled("Debug"):provideService(References.MinimumLogLevel, "Debug")
      )
      assert.is_true(h.valueOf(debug))
    end)
  end)

  describe("the log effect (invariant 40)", function()
    it("doesn't change the effect it is chained with", function()
      local _, cap = capture()
      local exit = runWith(
        Effect.succeed(7):flatMap(function(n)
          return Effect.log(n):as(n)
        end),
        cap
      )
      assert.are.equal(7, h.valueOf(exit))
    end)
  end)
end)
