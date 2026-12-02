-- Making spans and the Effect functions for tracing
-- (specifications/81-tracing.md §82, 83-spans.md §83). Expected values come
-- from v4 4.1.5 under Node (%TEMP%/v4scripts/trace.mjs, output in
-- trace.out). The clock starts at 1000 ms, as in trace.mjs.

local leffect = require("leffect")
local Clock = leffect.Clock
local Context = leffect.Context
local Effect = leffect.Effect
local Exit = leffect.Exit
local Option = leffect.Option
local References = leffect.References
local Tracer = leffect.Tracer
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

local function isHex(text, digits)
  return type(text) == "string" and #text == digits and text:find("^[0-9a-f]+$") ~= nil
end

--- A list of spans, and an effect that appends the current span to it.
local function grabber()
  local got = {}
  local grab = Effect.currentSpan:flatMap(function(span)
    return Effect.sync(function()
      got[#got + 1] = span
    end)
  end)
  return got, grab
end

local function sleep(ms)
  return Effect.sleep(ms)
end

local function andThen(first, second)
  return first:flatMap(function()
    return second
  end)
end

local function parentOf(span)
  if Option.isSome(span.parent) then
    return span.parent.value
  end
  return nil
end

--- A Clock that counts its nanosecond reads.
local function countingClock()
  local counter = { reads = 0 }
  counter.clock = setmetatable({
    currentTimeNanosUnsafe = function()
      counter.reads = counter.reads + 1
      return 0
    end,
  }, { __index = Context.get(Context.empty(), Clock.Clock) })
  return counter
end

local ext = Tracer.externalSpan({ spanId = "s1", traceId = "t1" })

describe("tracing", function()
  local scheduler

  before_each(function()
    scheduler = TestScheduler.new()
    scheduler:advance(1000)
  end)

  local function run(effect)
    return (scheduler:run(effect))
  end

  describe("withSpan (§83.2)", function()
    it("makes a span that ends with its effect", function()
      local got, grab = grabber()
      local exit = run(Effect.withSpan(andThen(grab, sleep(5)), "a"))
      assert.is_nil(h.valueOf(exit))
      local span = got[1]
      assert.are.equal("Span", span._tag)
      assert.are.equal("a", span.name)
      assert.is_true(isHex(span.spanId, 16))
      assert.is_true(isHex(span.traceId, 32))
      assert.is_true(Option.isNone(span.parent))
      assert.are.equal("internal", span.kind)
      assert.are.equal(true, span.sampled)
      assert.are.equal("Ended", span.status._tag)
      assert.are.equal(1e9, span.status.startTime)
      assert.are.equal(1.005e9, span.status.endTime)
      assert.is_nil(h.valueOf(span.status.exit))
      assert.are.same({}, span.attributes)
      assert.are.same({}, span.links)
      assert.are.same({}, span.events)
    end)

    it("makes a span inside it a child, with the same trace id", function()
      local got, grab = grabber()
      run(Effect.withSpan(andThen(grab, Effect.withSpan(grab, "child")), "parent"))
      local parent, child = got[1], got[2]
      assert.are.equal("parent", parent.name)
      assert.are.equal("child", child.name)
      assert.are.equal(parent, parentOf(child))
      assert.are.equal(parent.traceId, child.traceId)
      assert.are_not.equal(parent.spanId, child.spanId)
    end)

    it("ends the span with a failure, a defect or an interrupt", function()
      local got, grab = grabber()
      local failed = run(Effect.withSpan(andThen(grab, Effect.fail("boom")), "f"))
      assert.are.same({ "Fail" }, h.tags(h.causeOf(failed)))
      assert.are.equal("boom", h.causeOf(got[1].status.exit).reasons[1].error)
      run(Effect.withSpan(andThen(grab, Effect.die("d")), "d"))
      assert.are.same({ "Die" }, h.tags(h.causeOf(got[2].status.exit)))
      run(Effect.withSpan(andThen(grab, Effect.interrupt), "i"))
      h.assertInterrupted(got[3].status.exit)
    end)

    it("never changes the result", function()
      assert.are.equal(7, h.valueOf(run(Effect.withSpan(Effect.succeed(7), "s"))))
      local exit = run(Effect.withSpan(Effect.fail("e"), "s"))
      assert.are.equal("e", h.causeOf(exit).reasons[1].error)
    end)

    it("is a method", function()
      local got, grab = grabber()
      run(grab:withSpan("m"))
      assert.are.equal("m", got[1].name)
    end)

    it("is the parent of a forked child's spans", function()
      local got, grab = grabber()
      run(Effect.withSpan(
        Effect.fork(grab):flatMap(function(fiber)
          return fiber:join()
        end),
        "p"
      ))
      assert.are.equal("p", got[1].name)
    end)

    it("raises for a name that isn't a string, or options that aren't a table", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.withSpan(Effect.void, 42)
      end, "Effect.withSpan: the name must be a string, got number")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.withSpan(Effect.void, "s", "opts")
      end, "Effect.withSpan: the options must be a table, got string")
    end)
  end)

  describe("the parent (§82.2)", function()
    it("is none with root", function()
      local got, grab = grabber()
      run(Effect.withSpan(andThen(grab, Effect.withSpan(grab, "c", { root = true })), "p"))
      assert.is_nil(parentOf(got[2]))
      assert.are_not.equal(got[1].traceId, got[2].traceId)
    end)

    it("is the given parent, even with root", function()
      local got, grab = grabber()
      run(Effect.withSpan(Effect.withSpan(grab, "c", { parent = ext }), "p"))
      run(Effect.withSpan(Effect.withSpan(grab, "c", { parent = ext, root = true }), "p"))
      assert.are.equal(ext, parentOf(got[1]))
      assert.are.equal("t1", got[1].traceId)
      assert.are.equal(ext, parentOf(got[2]))
    end)

    it("can be an external span", function()
      local got, grab = grabber()
      run(Effect.withParentSpan(Effect.withSpan(grab, "c"), ext))
      assert.are.equal(ext, parentOf(got[1]))
      assert.are.equal("t1", got[1].traceId)
    end)

    it("passes the kind", function()
      local got, grab = grabber()
      run(Effect.withSpan(grab, "c", { kind = "server" }))
      assert.are.equal("server", got[1].kind)
    end)
  end)

  describe("disabled propagation (§82.2, §82.4)", function()
    local function assertNoop(span, name)
      assert.are.equal("Span", span._tag)
      assert.are.equal(name, span.name)
      assert.are.equal("noop", span.spanId)
      assert.are.equal("noop", span.traceId)
      assert.are.equal(false, span.sampled)
      assert.are.equal("internal", span.kind)
      assert.are.same({}, span.attributes)
      assert.are.same({}, span.links)
      assert.is_nil(span.events)
      assert.are.equal("Ended", span.status._tag)
      assert.are.equal(0, span.status.startTime)
      assert.are.equal(0, span.status.endTime)
      assert.is_true(Exit.isSuccess(span.status.exit))
      assert.are.equal(true, Context.get(span.annotations, Tracer.DisablePropagation))
    end

    it("gives a noop span when tracing is disabled", function()
      local got, grab = grabber()
      run(Effect.withTracerEnabled(Effect.withSpan(grab, "s"), false))
      assertNoop(got[1], "s")
      assert.is_nil(parentOf(got[1]))
    end)

    it("gives a noop span for a DisablePropagation annotation, with its parent", function()
      local got, grab = grabber()
      local annotations = Context.make(Tracer.DisablePropagation, true)
      run(
        Effect.withSpan(
          andThen(grab, Effect.withSpan(grab, "c", { annotations = annotations })),
          "p"
        )
      )
      assertNoop(got[2], "c")
      assert.are.equal(got[1], parentOf(got[2]))
    end)

    it("skips a noop parent", function()
      local got, grab = grabber()
      local annotations = Context.make(Tracer.DisablePropagation, true)
      run(
        Effect.withSpan(
          andThen(
            grab,
            Effect.withSpan(Effect.withSpan(grab, "gc"), "c", { annotations = annotations })
          ),
          "p"
        )
      )
      assert.are.equal("gc", got[2].name)
      assert.are.equal(got[1], parentOf(got[2]))
    end)

    it("skips a span made while tracing was disabled", function()
      local got, grab = grabber()
      local inner = Effect.withTracerEnabled(Effect.withSpan(grab, "gc"), true)
      run(
        Effect.withSpan(
          andThen(grab, Effect.withTracerEnabled(Effect.withSpan(inner, "c"), false)),
          "p"
        )
      )
      assert.are.equal("gc", got[2].name)
      assert.are.equal("p", parentOf(got[2]).name)
      assert.is_true(isHex(got[2].spanId, 16))
    end)

    it("gives none for an external parent with the annotation", function()
      local got, grab = grabber()
      local hidden = Tracer.externalSpan({
        spanId = "s",
        traceId = "t",
        annotations = Context.make(Tracer.DisablePropagation, true),
      })
      run(Effect.withParentSpan(Effect.withSpan(grab, "c"), hidden))
      assert.is_nil(parentOf(got[1]))
    end)

    it("reads no clock for a noop span", function()
      local counter = countingClock()
      local got, grab = grabber()
      run(
        Effect.withTracerEnabled(Effect.withSpan(grab, "s"), false)
          :provideService(Clock.Clock, counter.clock)
      )
      assert.are.equal("noop", got[1].spanId)
      assert.are.equal(0, counter.reads)
    end)
  end)

  describe("timing (§81.5, §82.5)", function()
    it("gives the times 0 and reads no clock when timing is off", function()
      local counter = countingClock()
      local got, grab = grabber()
      run(
        Effect.withTracerTiming(Effect.withSpan(andThen(grab, sleep(5)), "s"), false)
          :provideService(Clock.Clock, counter.clock)
      )
      assert.are.equal(0, got[1].status.startTime)
      assert.are.equal(0, got[1].status.endTime)
      assert.are.equal(0, counter.reads)
    end)

    it("reads the clock twice with timing on", function()
      local counter = countingClock()
      local _, grab = grabber()
      run(Effect.withSpan(grab, "s"):provideService(Clock.Clock, counter.clock))
      assert.are.equal(2, counter.reads)
    end)
  end)

  describe("sampling (§82.3)", function()
    local function sampled(effect)
      local got, grab = grabber()
      run(effect(grab))
      return got[#got].sampled
    end

    it("samples by default", function()
      assert.are.equal(
        true,
        sampled(function(grab)
          return Effect.withSpan(grab, "s")
        end)
      )
    end)

    it("compares the level with the minimum", function()
      local function under(minimum, options, current)
        return sampled(function(grab)
          local effect = Effect.withSpan(grab, "s", options)
            :provideService(Tracer.MinimumTraceLevel, minimum)
          if current then
            effect = effect:provideService(Tracer.CurrentTraceLevel, current)
          end
          return effect
        end)
      end
      assert.are.equal(false, under("Warn"))
      assert.are.equal(true, under("Warn", { level = "Error" }))
      assert.are.equal(true, under("Warn", { level = "Warn" }))
      assert.are.equal(false, under("Warn", { level = "Info" }))
      assert.are.equal(true, under("Warn", nil, "Error"))
      assert.are.equal(false, under("None", { level = "Fatal" }))
    end)

    it("doesn't sample a child of an unsampled parent", function()
      assert.are.equal(
        false,
        sampled(function(grab)
          return Effect.withSpan(Effect.withSpan(grab, "c", { level = "Fatal" }), "p", {
            sampled = false,
          })
        end)
      )
      assert.are.equal(
        false,
        sampled(function(grab)
          local parent = Tracer.externalSpan({ spanId = "s", traceId = "t", sampled = false })
          return Effect.withParentSpan(Effect.withSpan(grab, "c", { level = "Fatal" }), parent)
        end)
      )
    end)

    it("lets the sampled option win", function()
      assert.are.equal(
        true,
        sampled(function(grab)
          return Effect.withSpan(Effect.withSpan(grab, "c", { sampled = true }), "p", {
            sampled = false,
          })
        end)
      )
      assert.are.equal(
        false,
        sampled(function(grab)
          return Effect.withSpan(grab, "c", { sampled = false })
        end)
      )
    end)

    it("raises for an unknown level option", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: assign-type-mismatch
        Effect.withSpan(Effect.void, "s", { level = "Loud" })
      end, "LogLevel: unknown level Loud")
    end)

    it("dies for an unknown level from a Reference", function()
      local current =
        run(Effect.withSpan(Effect.void, "s"):provideService(Tracer.CurrentTraceLevel, "Loud"))
      assert.are.same({ "Die" }, h.tags(h.causeOf(current)))
      local minimum =
        run(Effect.withSpan(Effect.void, "s"):provideService(Tracer.MinimumTraceLevel, "Loud"))
      assert.are.same({ "Die" }, h.tags(h.causeOf(minimum)))
    end)
  end)

  describe("a custom tracer (§81.2, §83.1)", function()
    it("gets the tracer options", function()
      local calls = {}
      local tracer = Tracer.make({
        span = function(options)
          calls[#calls + 1] = options
          return Tracer.NativeSpan(options)
        end,
      })
      run(
        Effect.withTracer(
          Effect.withSpan(Effect.withSpan(Effect.void, "c"), "p", { root = true }),
          tracer
        )
      )
      assert.are.equal(2, #calls)
      local p, c = calls[1], calls[2]
      assert.are.equal("p", p.name)
      assert.are.equal(true, p.root)
      assert.are.equal(true, p.sampled)
      assert.are.equal(1e9, p.startTime)
      assert.are.same({}, p.links)
      assert.are.equal("internal", p.kind)
      assert.is_true(Option.isNone(p.parent))
      assert.is_true(Context.isContext(p.annotations))
      assert.are.equal("c", c.name)
      assert.are.equal(false, c.root)
      assert.are.equal("p", c.parent.value.name)
    end)

    it("is the fiber's tracer", function()
      local tracer = Tracer.make({ span = Tracer.NativeSpan })
      assert.are.equal(Tracer.nativeTracer, h.valueOf(run(Effect.tracer)))
      assert.are.equal(tracer, h.valueOf(run(Effect.withTracer(Effect.tracer, tracer))))
      assert.are.equal(tracer, h.valueOf(run(Effect.tracer:withTracer(tracer))))
    end)

    it("raises for a bad tracer or flag", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: missing-fields
        Effect.withTracer(Effect.void, {})
      end, "Effect.withTracer: expected a table with a function span, got table")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.withTracerEnabled(Effect.void, "yes")
      end, "Effect.withTracerEnabled: expected a boolean, got string")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.withTracerTiming(Effect.void, nil)
      end, "Effect.withTracerTiming: expected a boolean, got nil")
    end)

    it("has the flags as methods", function()
      local got, grab = grabber()
      run(grab:withSpan("s"):withTracerEnabled(false))
      run(grab:withSpan("t"):withTracerTiming(false))
      assert.are.equal("noop", got[1].spanId)
      assert.are.equal(0, got[2].status.startTime)
    end)
  end)

  describe("useSpan (§83.2)", function()
    it("ends the span with the exit of f's effect", function()
      local held
      local exit = run(Effect.useSpan("u", function(span)
        held = span
        return andThen(sleep(1), Effect.succeed(1))
      end))
      assert.are.equal(1, h.valueOf(exit))
      assert.are.equal("u", held.name)
      assert.are.equal(1e9, held.status.startTime)
      assert.are.equal(1.001e9, held.status.endTime)
      assert.are.equal(1, h.valueOf(held.status.exit))
    end)

    it("doesn't make the span the current span", function()
      local held
      local exit = run(Effect.useSpan("u", function(span)
        held = span
        return Effect.currentSpan
      end))
      local err = h.causeOf(exit).reasons[1].error
      assert.are.equal("NoSuchElementError", err._tag)
      assert.are.equal("NoSuchElementError", h.causeOf(held.status.exit).reasons[1].error._tag)
    end)

    it("takes options", function()
      local held
      run(Effect.useSpan("u", { attributes = { q = 1 } }, function(span)
        held = span
        return Effect.void
      end))
      assert.are.same({ q = 1 }, held.attributes)
    end)

    it("ends the span with a defect when f raises", function()
      local held
      local exit = run(Effect.useSpan("u", function(span)
        held = span
        error("boom", 0)
      end))
      assert.are.same({ "Die" }, h.tags(h.causeOf(exit)))
      assert.are.equal("Ended", held.status._tag)
      assert.are.same({ "Die" }, h.tags(h.causeOf(held.status.exit)))
    end)

    it("raises without f", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: missing-parameter
        Effect.useSpan("u")
      end, "Effect.useSpan: expected a function, got nil")
    end)
  end)

  describe("makeSpan, makeSpanScoped and withSpanScoped (§83.2)", function()
    it("makeSpan never ends its span", function()
      local span = h.valueOf(run(Effect.makeSpan("m")))
      assert.are.equal("m", span.name)
      assert.are.equal("Started", span.status._tag)
      assert.are.equal(1e9, span.status.startTime)
    end)

    it("makeSpan reads the parent when it runs", function()
      local made = Effect.makeSpan("m")
      local span = h.valueOf(run(Effect.withSpan(made, "p")))
      assert.are.equal("p", parentOf(span).name)
    end)

    it("makeSpanScoped ends with the scope", function()
      local held
      local exit = run(Effect.scoped(Effect.makeSpanScoped("m"):flatMap(function(span)
        held = span
        assert.are.equal("Started", span.status._tag)
        return andThen(sleep(3), Effect.fail("e"))
      end)))
      assert.are.equal("e", h.causeOf(exit).reasons[1].error)
      assert.are.equal(1e9, held.status.startTime)
      assert.are.equal(1.003e9, held.status.endTime)
      assert.are.equal("e", h.causeOf(held.status.exit).reasons[1].error)
    end)

    it("makeSpanScoped dies outside a scope", function()
      local exit = run(Effect.makeSpanScoped("m"))
      assert.are.same({ "Die" }, h.tags(h.causeOf(exit)))
    end)

    it("withSpanScoped ends the span when the scope closes", function()
      local got, grab = grabber()
      local afterBody
      run(Effect.scoped(Effect.withSpanScoped(andThen(grab, sleep(2)), "ws"):flatMap(function()
        afterBody = got[1].status._tag
        return sleep(4)
      end)))
      assert.are.equal("Started", afterBody)
      assert.are.equal(1.006e9, got[1].status.endTime)
      assert.is_nil(h.valueOf(got[1].status.exit))
    end)

    it("withSpanScoped is a method", function()
      local got, grab = grabber()
      run(Effect.scoped(grab:withSpanScoped("ws")))
      assert.are.equal("ws", got[1].name)
    end)
  end)

  describe("withParentSpan (§83.2)", function()
    it("makes a native span current", function()
      local span = h.valueOf(run(Effect.makeSpan("m")))
      local got, grab = grabber()
      run(Effect.withParentSpan(grab, span))
      run(grab:withParentSpan(span))
      assert.are.equal(span, got[1])
      assert.are.equal(span, got[2])
    end)

    it("makes an external span the parent", function()
      assert.are.equal(ext, h.valueOf(run(Effect.withParentSpan(Effect.currentParentSpan, ext))))
    end)
  end)

  describe("reading spans (§83.3)", function()
    it("currentSpan fails outside a span, with an empty message", function()
      local err = h.causeOf(run(Effect.currentSpan)).reasons[1].error
      assert.are.equal("NoSuchElementError", err._tag)
      assert.are.equal("", err.message)
    end)

    it("currentSpan fails under an external span", function()
      local err = h.causeOf(run(Effect.withParentSpan(Effect.currentSpan, ext))).reasons[1].error
      assert.are.equal("NoSuchElementError", err._tag)
    end)

    it("currentSpan gives an ended span", function()
      local span = h.valueOf(run(Effect.makeSpan("m")))
      span:end_(1, Exit.void)
      assert.are.equal(span, h.valueOf(run(Effect.withParentSpan(Effect.currentSpan, span))))
    end)

    it("currentParentSpan gives native and external spans, else v4's error", function()
      local span = h.valueOf(run(Effect.withSpan(Effect.currentParentSpan, "p")))
      assert.are.equal("p", span.name)
      local err = h.causeOf(run(Effect.currentParentSpan)).reasons[1].error
      assert.are.equal("NoSuchElementError", err._tag)
      assert.are.equal("Effect.fromOption: Option.none", err.message)
    end)
  end)

  describe("annotations (§83.4)", function()
    it("gives later spans the annotations, under the span's own attributes", function()
      local got, grab = grabber()
      run(
        Effect.annotateSpans(
          Effect.withSpan(grab, "s", { attributes = { b = 2, a = 9 } }),
          { a = 1, c = 3 }
        )
      )
      assert.are.same({ a = 9, b = 2, c = 3 }, got[1].attributes)
    end)

    it("takes a key and a value, and is a method", function()
      local got, grab = grabber()
      run(Effect.annotateSpans(Effect.withSpan(grab, "s"), "k", "v"))
      run(grab:withSpan("t"):annotateSpans("m", 1))
      assert.are.same({ k = "v" }, got[1].attributes)
      assert.are.same({ m = 1 }, got[2].attributes)
    end)

    it("doesn't change a span that already exists", function()
      local got, grab = grabber()
      run(Effect.withSpan(Effect.annotateSpans(grab, "k", "v"), "s"))
      assert.are.same({}, got[1].attributes)
    end)

    it("lets the inner value win, and a nil value remove the key", function()
      local got, grab = grabber()
      run(
        Effect.annotateSpans(
          Effect.annotateSpans(Effect.withSpan(grab, "s"), "k", "inner"),
          "k",
          "outer"
        )
      )
      run(
        Effect.annotateSpans(Effect.annotateSpans(Effect.withSpan(grab, "s"), "k", nil), "k", "v")
      )
      assert.are.same({ k = "inner" }, got[1].attributes)
      assert.are.same({}, got[2].attributes)
    end)

    it("raises for a key that isn't a string", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.annotateSpans(Effect.void, 1, "v")
      end)
      assert.has_error(function()
        Effect.annotateSpans(Effect.void, { [1] = "v" })
      end)
    end)

    it("spanAnnotations gives the record", function()
      local record = h.valueOf(run(Effect.annotateSpans(Effect.spanAnnotations, { a = 1 })))
      assert.are.same({ a = 1 }, record)
      assert.are.same({}, h.valueOf(run(Effect.spanAnnotations)))
    end)

    it("annotateCurrentSpan sets attributes on the current span", function()
      local got, grab = grabber()
      local exit = run(
        Effect.withSpan(
          andThen(
            Effect.annotateCurrentSpan("x", 1),
            andThen(Effect.annotateCurrentSpan({ y = 2 }), grab)
          ),
          "s"
        )
      )
      assert.is_nil(h.valueOf(exit))
      assert.are.same({ x = 1, y = 2 }, got[1].attributes)
    end)

    it("annotateCurrentSpan does nothing outside a span or on an ended one", function()
      assert.is_nil(h.valueOf(run(Effect.annotateCurrentSpan("x", 1))))
      assert.is_nil(h.valueOf(run(Effect.withParentSpan(Effect.annotateCurrentSpan("x", 1), ext))))
      local span = h.valueOf(run(Effect.makeSpan("m")))
      span:end_(1, Exit.void)
      run(Effect.withParentSpan(Effect.annotateCurrentSpan("x", 1), span))
      assert.are.same({}, span.attributes)
      local calls = 0
      local other = setmetatable({
        _tag = "Span",
        status = { _tag = "Ended", startTime = 0, endTime = 0, exit = Exit.void },
        annotations = Context.empty(),
      }, {
        __index = {
          attribute = function()
            calls = calls + 1
          end,
        },
      })
      ---@diagnostic disable-next-line: param-type-mismatch
      run(Effect.withParentSpan(Effect.annotateCurrentSpan("x", 1), other))
      assert.are.equal(0, calls)
    end)
  end)

  describe("links (§83.4)", function()
    it("adds the context's links, the outer first, then the options' links", function()
      local got, grab = grabber()
      run(
        Effect.linkSpans(
          Effect.linkSpans(
            Effect.withSpan(grab, "s", { links = { { span = ext, attributes = { o = 1 } } } }),
            ext,
            { a = 1 }
          ),
          { ext, ext }
        )
      )
      local links = got[1].links
      assert.are.equal(4, #links)
      for i = 1, 4 do
        assert.are.equal(ext, links[i].span)
      end
      assert.are.same({}, links[1].attributes)
      assert.are.same({}, links[2].attributes)
      assert.are.same({ a = 1 }, links[3].attributes)
      assert.are.same({ o = 1 }, links[4].attributes)
    end)

    it("spanLinks gives the list, and linkSpans is a method", function()
      local links = h.valueOf(run(Effect.spanLinks:linkSpans(ext)))
      assert.are.equal(1, #links)
      assert.are.equal(ext, links[1].span)
      assert.are.same({}, links[1].attributes)
      assert.are.same({}, h.valueOf(run(Effect.spanLinks)))
    end)

    it("never changes the result", function()
      assert.are.equal(3, h.valueOf(run(Effect.linkSpans(Effect.succeed(3), ext))))
      assert.are.equal(4, h.valueOf(run(Effect.annotateSpans(Effect.succeed(4), "k", "v"))))
    end)
  end)

  describe("References (§81.1)", function()
    it("are read from the context", function()
      local got, grab = grabber()
      run(Effect.withSpan(grab, "s"):provideService(References.TracerEnabled, false))
      assert.are.equal("noop", got[1].spanId)
    end)
  end)
end)
