-- tracerLogger: log calls become events on the current span
-- (specifications/83-spans.md §84.1). Expected values come from v4 4.1.5
-- under Node (%TEMP%/v4scripts/trace.mjs, output in trace.out). The clock
-- starts at 1000 ms, as in trace.mjs.

local leffect = require("leffect")
local Cause = leffect.Cause
local Console = leffect.Console
local Context = leffect.Context
local Effect = leffect.Effect
local Exit = leffect.Exit
local Fiber = leffect.Fiber
local Logger = leffect.Logger
local Option = leffect.Option
local Tracer = leffect.Tracer
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

local function andThen(first, ...)
  local effect = first
  for i = 1, select("#", ...) do
    local nextEffect = select(i, ...)
    effect = effect:flatMap(function()
      return nextEffect
    end)
  end
  return effect
end

describe("Logger.tracerLogger (§84.1)", function()
  local scheduler

  before_each(function()
    scheduler = TestScheduler.new()
    scheduler:advance(1000)
  end)

  --- Runs `body` inside a span `s`, with tracerLogger as the only logger.
  --- Returns the span, the fiber id and the exit.
  local function inSpan(body, options)
    local span, id
    local program = Effect.withSpan(
      andThen(
        body,
        Effect.currentSpan:flatMap(function(current)
          return Effect.sync(function()
            span = current
            id = Fiber.getCurrent().id
          end)
        end)
      ),
      "s",
      options
    )
    local exit = scheduler:run(Effect.provide(program, Logger.layer({ Logger.tracerLogger })))
    return span, id, exit
  end

  it("turns each log call into an event, with v4's names and attributes", function()
    local span, id = inSpan(
      andThen(
        Effect.annotateLogs(andThen(Effect.log("hi"), Effect.sleep(2)), { k = "v" }),
        Effect.logWarning("a", 1),
        Effect.logError("c", Cause.fail("boom")),
        Effect.log({ x = 1 }),
        Effect.log()
      )
    )
    assert.are.same({
      { "hi", 1e9, { k = "v", ["effect.fiberId"] = id, ["effect.logLevel"] = "INFO" } },
      { '[\n  "a",\n  1\n]', 1.002e9, { ["effect.fiberId"] = id, ["effect.logLevel"] = "WARN" } },
      {
        "c",
        1.002e9,
        {
          ["effect.fiberId"] = id,
          ["effect.logLevel"] = "ERROR",
          ["effect.cause"] = "Error: boom",
        },
      },
      { '{\n  "x": 1\n}', 1.002e9, { ["effect.fiberId"] = id, ["effect.logLevel"] = "INFO" } },
      { "[]", 1.002e9, { ["effect.fiberId"] = id, ["effect.logLevel"] = "INFO" } },
    }, span.events)
  end)

  it("prints one value that isn't a string or a table with the formatter", function()
    local span = inSpan(andThen(Effect.log(5), Effect.log(nil), Effect.log(true)))
    assert.are.equal("5", span.events[1][1])
    assert.are.equal("nil", span.events[2][1])
    assert.are.equal("true", span.events[3][1])
  end)

  it("prints a table with __tostring as a JSON string", function()
    local span = inSpan(Effect.log(Option.some(1)))
    assert.are.equal('"some(1)"', span.events[1][1])
  end)

  it("puts the effect attributes after the annotations", function()
    local span, id = inSpan(Effect.annotateLogs(Effect.log("x"), "effect.logLevel", "mine"))
    assert.are.same({ ["effect.fiberId"] = id, ["effect.logLevel"] = "INFO" }, span.events[1][3])
  end)

  it("adds events to an unsampled span", function()
    local span = inSpan(Effect.log("x"), { sampled = false })
    assert.are.equal(1, #span.events)
  end)

  it("makes no event for a message below the minimum", function()
    local span = inSpan(Effect.logDebug("dbg"))
    assert.are.same({}, span.events)
  end)

  it("reads the clock for events when timing is off", function()
    local made
    local exit = scheduler:run(
      Effect.provide(
        Effect.withTracerTiming(
          Effect.withSpan(
            Effect.currentSpan:flatMap(function(current)
              made = current
              return Effect.log("x")
            end),
            "t"
          ),
          false
        ),
        Logger.layer({ Logger.tracerLogger })
      )
    )
    assert.is_nil(h.valueOf(exit))
    assert.are.equal(0, made.status.startTime)
    assert.are.equal(1e9, made.events[1][2])
  end)

  it("makes no event outside a span, under an external span, or on an ended span", function()
    local exit =
      scheduler:run(Effect.provide(Effect.log("x"), Logger.layer({ Logger.tracerLogger })))
    assert.is_nil(h.valueOf(exit))
    local ext = Tracer.externalSpan({ spanId = "s1", traceId = "t1" })
    local underExternal = scheduler:run(
      Effect.provide(
        Effect.withParentSpan(Effect.log("x"), ext),
        Logger.layer({ Logger.tracerLogger })
      )
    )
    assert.is_nil(h.valueOf(underExternal))
    assert.is_nil(rawget(ext, "events"))
    local span = h.valueOf(scheduler:run(Effect.makeSpan("m")))
    span:end_(5, Exit.void)
    local onEnded = scheduler:run(
      Effect.provide(
        Effect.withParentSpan(Effect.log("x"), span),
        Logger.layer({ Logger.tracerLogger })
      )
    )
    assert.is_nil(h.valueOf(onEnded))
    assert.are.same({}, span.events)
  end)

  it("doesn't call event on an ended span of another tracer", function()
    local calls = 0
    local span = setmetatable({
      _tag = "Span",
      status = { _tag = "Ended", startTime = 0, endTime = 0, exit = Exit.void },
      annotations = Context.empty(),
    }, {
      __index = {
        event = function()
          calls = calls + 1
        end,
      },
    })
    local exit = scheduler:run(Effect.provide(
      ---@diagnostic disable-next-line: param-type-mismatch
      Effect.withParentSpan(Effect.log("x"), span),
      Logger.layer({ Logger.tracerLogger })
    ))
    assert.is_nil(h.valueOf(exit))
    assert.are.equal(0, calls)
  end)

  describe("the default loggers (decision 133)", function()
    it("are defaultLogger and tracerLogger", function()
      local loggers = Context.get(Context.empty(), Logger.CurrentLoggers)
      assert.are.equal(2, #loggers)
      assert.are.equal(Logger.defaultLogger, loggers[1])
      assert.are.equal(Logger.tracerLogger, loggers[2])
    end)

    it("print one line and add one event inside a span", function()
      local lines = {}
      local console = {
        log = function(...)
          lines[#lines + 1] = select("#", ...)
        end,
      }
      local held
      local exit = scheduler:run(Effect.withSpan(
        Effect.currentSpan:flatMap(function(span)
          held = span
          return Effect.log("x")
        end),
        "s"
      ):provideService(Console.Console, console))
      assert.is_nil(h.valueOf(exit))
      assert.are.equal(1, #lines)
      assert.are.equal(1, #held.events)
      assert.are.equal("x", held.events[1][1])
    end)
  end)
end)
