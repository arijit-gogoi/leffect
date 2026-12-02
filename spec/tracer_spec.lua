-- The Tracer module: keys, external spans, native spans and their ids
-- (specifications/81-tracing.md §81). Expected values come from v4 4.1.5
-- under Node (%TEMP%/v4scripts/trace.mjs, output in trace.out).

local leffect = require("leffect")
local Context = leffect.Context
local Effect = leffect.Effect
local Exit = leffect.Exit
local Option = leffect.Option
local Random = leffect.Random
local References = leffect.References
local Tracer = leffect.Tracer
local h = require("spec.helpers")

local function isHex(text, digits)
  return type(text) == "string" and #text == digits and text:find("^[0-9a-f]+$") ~= nil
end

--- Tracer options as makeSpanUnsafe passes them, with `fields` on top.
local function spanOptions(fields)
  local options = {
    name = "s",
    parent = Option.none(),
    annotations = Context.empty(),
    links = {},
    startTime = 5,
    kind = "internal",
    root = false,
    sampled = true,
  }
  for k, v in pairs(fields or {}) do
    options[k] = v
  end
  return options
end

describe("Tracer (§81)", function()
  describe("make and the keys (§81.1, §81.2)", function()
    it("returns its argument", function()
      local tracer = { span = Tracer.NativeSpan }
      assert.are.equal(tracer, Tracer.make(tracer))
    end)

    it("raises without a function span", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: missing-fields
        Tracer.make({})
      end, "Tracer.make: expected a table with a function span, got table")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Tracer.make(nil)
      end, "Tracer.make: expected a table with a function span, got nil")
    end)

    it("has v4's defaults", function()
      local empty = Context.empty()
      assert.are.equal("Info", Context.get(empty, Tracer.CurrentTraceLevel))
      assert.are.equal("All", Context.get(empty, Tracer.MinimumTraceLevel))
      assert.are.equal(false, Context.get(empty, Tracer.DisablePropagation))
      assert.are.equal(Tracer.nativeTracer, Context.get(empty, Tracer.Tracer))
      assert.are.equal(true, Context.get(empty, References.TracerEnabled))
      assert.are.equal(true, Context.get(empty, References.TracerTimingEnabled))
      assert.are.same({}, Context.get(empty, References.TracerSpanAnnotations))
      assert.are.same({}, Context.get(empty, References.TracerSpanLinks))
    end)

    it("uses v4's key strings", function()
      assert.are.equal("effect/Tracer/ParentSpan", Tracer.ParentSpan.key)
      assert.are.equal("effect/Tracer", Tracer.Tracer.key)
      assert.are.equal("effect/Tracer/DisablePropagation", Tracer.DisablePropagation.key)
      assert.are.equal("effect/Tracer/CurrentTraceLevel", Tracer.CurrentTraceLevel.key)
      assert.are.equal("effect/Tracer/MinimumTraceLevel", Tracer.MinimumTraceLevel.key)
      assert.are.equal("effect/References/TracerEnabled", References.TracerEnabled.key)
      assert.are.equal("effect/References/TracerTimingEnabled", References.TracerTimingEnabled.key)
      assert.are.equal(
        "effect/References/TracerSpanAnnotations",
        References.TracerSpanAnnotations.key
      )
      assert.are.equal("effect/References/TracerSpanLinks", References.TracerSpanLinks.key)
    end)

    it("gives References the same keys as Tracer", function()
      assert.are.equal(Tracer.CurrentTraceLevel, References.CurrentTraceLevel)
      assert.are.equal(Tracer.MinimumTraceLevel, References.MinimumTraceLevel)
      assert.are.equal(Tracer.Tracer, References.Tracer)
    end)

    it("has no ParentSpan by default", function()
      local exit = Effect.runSyncExit(Effect.service(Tracer.ParentSpan))
      assert.are.same({ "Die" }, h.tags(h.causeOf(exit)))
    end)
  end)

  describe("externalSpan (§81.2)", function()
    it("fills in v4's defaults", function()
      local span = Tracer.externalSpan({ spanId = "a", traceId = "b" })
      assert.are.equal("ExternalSpan", span._tag)
      assert.are.equal("a", span.spanId)
      assert.are.equal("b", span.traceId)
      assert.are.equal(true, span.sampled)
      assert.is_true(Context.isContext(span.annotations))
      assert.are.equal(false, Context.get(span.annotations, Tracer.DisablePropagation))
    end)

    it("keeps what it is given", function()
      local annotations = Context.make(Tracer.DisablePropagation, true)
      local span = Tracer.externalSpan({
        spanId = "a",
        traceId = "b",
        sampled = false,
        annotations = annotations,
      })
      assert.are.equal(false, span.sampled)
      assert.are.equal(annotations, span.annotations)
    end)

    it("raises when an id isn't a string", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: assign-type-mismatch
        Tracer.externalSpan({ spanId = 1, traceId = "b" })
      end, "Tracer.externalSpan: spanId must be a string, got number")
      assert.has_error(function()
        ---@diagnostic disable-next-line: missing-fields
        Tracer.externalSpan({ spanId = "a" })
      end, "Tracer.externalSpan: traceId must be a string, got nil")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Tracer.externalSpan(nil)
      end, "Tracer.externalSpan: expected a table, got nil")
    end)
  end)

  describe("NativeSpan (§81.3)", function()
    it("keeps the fields of its options and starts", function()
      local annotations = Context.empty()
      local links = {}
      local span = Tracer.NativeSpan(spanOptions({
        name = "work",
        annotations = annotations,
        links = links,
        kind = "server",
        sampled = false,
      }))
      assert.are.equal("Span", span._tag)
      assert.are.equal("work", span.name)
      assert.is_true(Option.isNone(span.parent))
      assert.are.equal(annotations, span.annotations)
      assert.are.equal(links, span.links)
      assert.are.equal("server", span.kind)
      assert.are.equal(false, span.sampled)
      assert.are.same({ _tag = "Started", startTime = 5 }, span.status)
      assert.are.same({}, span.attributes)
      assert.are.same({}, span.events)
    end)

    it("makes hex ids: 16 digits for the span, 32 for the trace", function()
      local span = Tracer.NativeSpan(spanOptions())
      assert.is_true(isHex(span.spanId, 16))
      assert.is_true(isHex(span.traceId, 32))
    end)

    it("makes new ids for each span", function()
      local seen = {}
      for _ = 1, 50 do
        local span = Tracer.NativeSpan(spanOptions())
        assert.is_nil(seen[span.spanId])
        assert.is_nil(seen[span.traceId])
        seen[span.spanId], seen[span.traceId] = true, true
      end
    end)

    it("takes its trace id from its parent", function()
      local parent = Tracer.NativeSpan(spanOptions())
      local child = Tracer.NativeSpan(spanOptions({ parent = Option.some(parent) }))
      assert.are.equal(parent.traceId, child.traceId)
      assert.are_not.equal(parent.spanId, child.spanId)
      local external = Tracer.externalSpan({ spanId = "s1", traceId = "t1" })
      local under = Tracer.NativeSpan(spanOptions({ parent = Option.some(external) }))
      assert.are.equal("t1", under.traceId)
      assert.are.equal(external, under.parent.value)
    end)

    it("ends once, keeping the first end", function()
      local span = Tracer.NativeSpan(spanOptions())
      local started = span.status
      span:end_(9, Exit.succeed(1))
      assert.are.same({ _tag = "Started", startTime = 5 }, started)
      assert.are.equal("Ended", span.status._tag)
      assert.are.equal(5, span.status.startTime)
      assert.are.equal(9, span.status.endTime)
      assert.are.equal(1, h.valueOf(span.status.exit))
      span:end_(99, Exit.fail("late"))
      assert.are.equal(9, span.status.endTime)
      assert.are.equal(1, h.valueOf(span.status.exit))
    end)

    it("sets attributes, and a nil value removes one", function()
      local span = Tracer.NativeSpan(spanOptions())
      span:attribute("a", 1)
      span:attribute("b", "x")
      assert.are.same({ a = 1, b = "x" }, span.attributes)
      span:attribute("a", nil)
      assert.are.same({ b = "x" }, span.attributes)
    end)

    it("records events as triples", function()
      local span = Tracer.NativeSpan(spanOptions())
      span:event("one", 7, { k = 1 })
      span:event("two", 8)
      assert.are.same({ { "one", 7, { k = 1 } }, { "two", 8, {} } }, span.events)
    end)

    it("appends links", function()
      local external = Tracer.externalSpan({ spanId = "s1", traceId = "t1" })
      local first = { span = external, attributes = { a = 1 } }
      local span = Tracer.NativeSpan(spanOptions({ links = { first } }))
      local second = { span = external, attributes = {} }
      span:addLinks({ second })
      assert.are.equal(2, #span.links)
      assert.are.equal(first, span.links[1])
      assert.are.equal(second, span.links[2])
    end)

    it("ignores every method once ended", function()
      local external = Tracer.externalSpan({ spanId = "s1", traceId = "t1" })
      local span = Tracer.NativeSpan(spanOptions())
      span:end_(6, Exit.void)
      span:attribute("z", 1)
      span:event("ev", 0)
      span:addLinks({ { span = external, attributes = {} } })
      span:end_(99, Exit.fail("late"))
      assert.are.same({}, span.attributes)
      assert.are.same({}, span.events)
      assert.are.same({}, span.links)
      assert.are.equal(6, span.status.endTime)
    end)

    it("is the native tracer's span", function()
      local span = Tracer.nativeTracer.span(spanOptions({ name = "n" }))
      assert.are.equal("n", span.name)
      assert.are.equal("Started", span.status._tag)
    end)
  end)

  describe("ids and Random (§81.4)", function()
    it("doesn't move the numbers of Random.withSeed", function()
      local function draws(withSpans)
        local function step(effect)
          if withSpans then
            return Effect.withSpan(effect, "s")
          end
          return effect
        end
        return Effect.runSync(
          Random.withSeed(Effect.all({ Random.next, step(Random.next), step(Random.next) }), 7)
        )
      end
      assert.are.same(draws(false), draws(true))
    end)
  end)
end)
