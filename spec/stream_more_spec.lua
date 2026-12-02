-- Below the cut line: groups A to G (specifications/107-more-streams.md
-- §107; §105.5 and §105.6 for group E). Ground truth: m12-more.mjs,
-- time-ops.mjs, time-throttle.mjs, time-group.mjs, m12-aggfix.mjs and
-- m12-groupf.mjs under effect@4.1.5;
-- its log is the `expected` table at the end, in the format of
-- spec/stream_helpers.lua. Indexes count from 1 here (§99.7).

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Exit = leffect.Exit
local Result = leffect.Result
local Schedule = leffect.Schedule
local Sink = leffect.Sink
local Stream = leffect.Stream
local H = require("spec.stream_helpers")

local unpack = table.unpack or unpack -- luacheck: ignore 113 143

local expected

local function src(ctx)
  return ctx.chunks({ { 1, 2 }, { 3, 4, 5 } }, "src")
end

local function failing(ctx)
  return ctx.timed({ { 0, { 1, 2 } }, { 0, { 3 } }, { 0, "fail", "boom" } }, "src")
end

local function every(ctx, ms, xs, name)
  local spec = {}
  for i, x in ipairs(xs) do
    spec[i] = { ms * i, { x } }
  end
  return ctx.timed(spec, name)
end

local function spaced(ms, times)
  return Schedule.upTo(Schedule.spaced(ms), { times = times })
end

local function zero()
  return 0
end

local function tagged(tag, extra)
  local t = { _tag = tag }
  for k, v in pairs(extra or {}) do
    t[k] = v
  end
  return t
end

-- name -> { "emits"|"run", function(ctx) }
local cases = {
  -- A
  {
    "fromIterableEffectRepeat take 5",
    "emits",
    function()
      local n = 0
      return Stream.fromIterableEffectRepeat(Effect.sync(function()
        n = n + 1
        return { n, n * 10 }
      end)):take(5)
    end,
  },
  {
    "fromIterableEffectRepeat Done",
    "emits",
    function()
      local n = 0
      return Stream.fromIterableEffectRepeat(Effect.suspend(function()
        n = n + 1
        if n > 2 then
          return Cause.done()
        end
        return Effect.succeed({ n })
      end))
    end,
  },
  {
    "fromEffectSchedule(counter, spaced 100 upTo 2)",
    "emits",
    function()
      local n = 0
      return Stream.fromEffectSchedule(
        Effect.sync(function()
          n = n + 1
          return n
        end),
        spaced(100, 2)
      )
    end,
  },
  {
    "fromEffectSchedule metadata",
    "emits",
    function()
      return Stream.fromEffectSchedule(
        Effect.map(Schedule.CurrentMetadata, function(m)
          return "attempt=" .. m.attempt
        end),
        spaced(100, 2)
      )
    end,
  },
  {
    "toPubSubTake and fromPubSubTake",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local ps = run(Stream.toPubSubTake(every(ctx, 100, { 1, 2 }), { capacity = 16 }))
        local got = run(Stream.runCollect(Stream.fromPubSubTake(ps)))
        run(ctx.log("got " .. H.show(got)))
      end))
    end,
  },
  {
    "toPubSubTake failure",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = ctx.timed({ { 100, { 1 } }, { 200, "fail", "pt" } })
        local ps = run(Stream.toPubSubTake(s, { capacity = 16 }))
        local got = run(Effect.exit(Stream.runCollect(Stream.fromPubSubTake(ps))))
        run(ctx.log("got " .. H.exitStr(got)))
      end))
    end,
  },
  {
    "flattenTake",
    "emits",
    function()
      return Stream.make(H.list(1, 2), H.list(3), Exit.void, H.list(4)):flattenTake()
    end,
  },
  {
    "flattenTake failure",
    "emits",
    function()
      return Stream.make(H.list(1), Exit.fail("ft")):flattenTake()
    end,
  },
  {
    "peel(Sink.take(2)) on [1,2,3],[4,5]",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = ctx.fin(ctx.chunks({ { 1, 2, 3 }, { 4, 5 } }, "src"), "src")
        local pair = run(Stream.peel(s, Sink.take(2)))
        run(ctx.log("peeled " .. H.show(pair[1])))
        run(ctx.log("rest chunks " .. H.show(run(Stream.runCollect(pair[2]:chunks())))))
      end))
    end,
  },
  {
    "peel(Sink.take(10)) consumes all",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = ctx.fin(ctx.chunks({ { 1, 2, 3 }, { 4, 5 } }, "src"), "src")
        local pair = run(Stream.peel(s, Sink.take(10)))
        run(ctx.log("peeled " .. H.show(pair[1])))
        run(ctx.log("rest " .. H.show(run(Stream.runCollect(pair[2]:chunks())))))
      end))
    end,
  },

  -- B
  {
    "tapSink",
    "emits",
    function(ctx)
      return src(ctx):tapSink(Sink.forEach(function(a)
        return ctx.log("sink " .. a)
      end))
    end,
  },
  {
    "tapSink sink stops early",
    "emits",
    function(ctx)
      return src(ctx):tapSink(Sink.take(1))
    end,
  },
  {
    "tapSink sink fails",
    "emits",
    function(ctx)
      return src(ctx):tapSink(Sink.forEach(function(a)
        if a == 3 then
          return Effect.fail("sf")
        end
        return Effect.void
      end))
    end,
  },
  {
    "drainFork",
    "emits",
    function(ctx)
      return ctx
        .fin(every(ctx, 100, { 1, 2, 3 }), "S")
        :drainFork(ctx.fin(every(ctx, 60, { 10, 20 }), "BG"))
    end,
  },
  {
    "drainFork background fails",
    "emits",
    function(ctx)
      return every(ctx, 100, { 1, 2, 3 }):drainFork(ctx.timed({ { 150, "fail", "bg" } }))
    end,
  },
  {
    "pipeThrough take(3)",
    "emits",
    function(ctx)
      return ctx.fin(src(ctx), "src"):pipeThrough(Sink.take(3))
    end,
  },
  {
    "pipeThrough drain",
    "emits",
    function(ctx)
      return src(ctx):pipeThrough(Sink.drain)
    end,
  },
  {
    "intersperse",
    "emits",
    function(ctx)
      return src(ctx):intersperse(0)
    end,
  },
  {
    "intersperse empty",
    "emits",
    function()
      return Stream.empty:intersperse(0)
    end,
  },
  {
    "intersperseAffixes",
    "emits",
    function(ctx)
      return src(ctx):intersperseAffixes({ start = "[", middle = ",", end_ = "]" })
    end,
  },
  {
    "intersperseAffixes failing",
    "emits",
    function(ctx)
      return failing(ctx):intersperseAffixes({ start = "[", middle = ",", end_ = "]" })
    end,
  },
  {
    "takeWhileFilter",
    "emits",
    function(ctx)
      return src(ctx):takeWhileFilter(function(a)
        if a < 4 then
          return Result.succeed(a * 10)
        end
        return Result.fail(a)
      end)
    end,
  },
  {
    "dropWhileFilter",
    "emits",
    function(ctx)
      return src(ctx):dropWhileFilter(function(a)
        if a < 3 then
          return Result.succeed(a)
        end
        return Result.fail(a)
      end)
    end,
  },
  {
    "mapAccumArray",
    "emits",
    function(ctx)
      return src(ctx):mapAccumArray(zero, function(s, c)
        return { s + c.n, { s, c.n } }
      end, {
        onHalt = function(s)
          return { "halt " .. s }
        end,
      })
    end,
  },
  {
    "mapAccumArrayEffect",
    "emits",
    function(ctx)
      return failing(ctx):mapAccumArrayEffect(zero, function(s, c)
        local out = {}
        for i = 1, c.n do
          out[i] = c[i] + s
        end
        return Effect.succeed({ s + c.n, out })
      end, {
        onHalt = function(s)
          return { s }
        end,
      })
    end,
  },
  {
    "collect",
    "emits",
    function(ctx)
      return src(ctx):collect()
    end,
  },
  {
    "collect empty",
    "emits",
    function()
      return Stream.empty:collect()
    end,
  },
  {
    "accumulate",
    "emits",
    function(ctx)
      return src(ctx):accumulate()
    end,
  },
  {
    "sliding 2",
    "emits",
    function(ctx)
      return src(ctx):sliding(2)
    end,
  },
  {
    "sliding 3 short",
    "emits",
    function()
      return Stream.make(1, 2):sliding(3)
    end,
  },
  {
    "sliding 2 failing",
    "emits",
    function(ctx)
      return failing(ctx):sliding(2)
    end,
  },
  {
    "slidingSize 3 2",
    "emits",
    function()
      return Stream.range(1, 8):slidingSize(3, 2)
    end,
  },
  {
    "slidingSize 2 3",
    "emits",
    function()
      return Stream.range(1, 8):slidingSize(2, 3)
    end,
  },
  {
    "slidingSize 3 2 chunked",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1 }, { 2, 3, 4 }, { 5 }, { 6, 7 } }, "src"):slidingSize(3, 2)
    end,
  },
  {
    "split",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 0, 2 }, { 3, 0 }, { 0, 4 } }, "src"):split(function(a)
        return a == 0
      end)
    end,
  },
  {
    "split failing",
    "emits",
    function(ctx)
      return failing(ctx):split(function(a)
        return a == 2
      end)
    end,
  },
  {
    "groupAdjacentBy",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 3, 2 }, { 4, 5 }, { 7 } }, "src"):groupAdjacentBy(function(a)
        return a % 2
      end)
    end,
  },
  {
    "groupAdjacentBy failing",
    "emits",
    function(ctx)
      return failing(ctx):groupAdjacentBy(function(a)
        return a % 2
      end)
    end,
  },
  {
    "changesWithEffect",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 1, 2 }, { 2, 2 }, { 3 } }, "src"):changesWithEffect(function(n, l)
        return Effect.succeed(n == l)
      end)
    end,
  },
  {
    "repeatElements(spaced 100, upTo 2) of [1,2],[3]",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 2 }, { 3 } }, "src"):repeatElements(spaced(100, 2))
    end,
  },

  -- C
  {
    "catchFilter hit",
    "emits",
    function(ctx)
      return failing(ctx):catchFilter(function(e)
        if e == "boom" then
          return Result.succeed(1)
        end
        return Result.fail(e)
      end, function(v)
        return Stream.make("got " .. v)
      end)
    end,
  },
  {
    "catchFilter miss",
    "emits",
    function(ctx)
      return failing(ctx):catchFilter(function(e)
        return Result.fail("x" .. e)
      end, Stream.make)
    end,
  },
  {
    "catchFilter orElse",
    "emits",
    function(ctx)
      return failing(ctx):catchFilter(
        function(e)
          return Result.fail("x" .. e)
        end,
        Stream.make,
        function(x)
          return Stream.make("else " .. x)
        end
      )
    end,
  },
  {
    "catchCauseIf hit",
    "emits",
    function()
      return Stream.die("d"):catchCauseIf(function(c)
        return c.reasons[1]._tag == "Die"
      end, function()
        return Stream.make("caught")
      end)
    end,
  },
  {
    "catchCauseIf miss",
    "emits",
    function()
      return Stream.fail("f"):catchCauseIf(function(c)
        return c.reasons[1]._tag == "Die"
      end, function()
        return Stream.make("caught")
      end)
    end,
  },
  {
    "catchCauseFilter",
    "emits",
    function()
      return Stream.die("d"):catchCauseFilter(function(c)
        if c.reasons[1]._tag == "Die" then
          return Result.succeed(c.reasons[1].defect)
        end
        return Result.fail(c)
      end, function(d)
        return Stream.make("defect " .. d)
      end)
    end,
  },
  {
    "catchCauseFilter miss",
    "emits",
    function()
      return Stream.fail("f"):catchCauseFilter(function()
        return Result.fail(Cause.fail("other"))
      end, function()
        return Stream.make("caught")
      end)
    end,
  },
  {
    "tapErrorTag",
    "emits",
    function(ctx)
      return Stream.fail(tagged("A")):tapErrorTag("A", function(e)
        return ctx.log("tap " .. e._tag)
      end)
    end,
  },
  {
    "tapErrorTag miss",
    "emits",
    function(ctx)
      return Stream.fail(tagged("B")):tapErrorTag("A", function(e)
        return ctx.log("tap " .. e._tag)
      end)
    end,
  },
  {
    "tapDefect",
    "emits",
    function(ctx)
      return Stream.die("d"):tapDefect(function(d)
        return ctx.log("defect " .. d)
      end)
    end,
  },
  {
    "tapDefect on a failure",
    "emits",
    function(ctx)
      return Stream.fail("f"):tapDefect(function(d)
        return ctx.log("defect " .. d)
      end)
    end,
  },
  {
    "catchReason hit",
    "emits",
    function()
      local err = tagged("E", { reason = tagged("R1", { n = 1 }) })
      return Stream.fail(err):catchReason("E", "R1", function(r, e)
        return Stream.make(e._tag .. "/" .. r._tag .. "/" .. r.n)
      end)
    end,
  },
  {
    "catchReason other reason",
    "emits",
    function()
      return Stream.fail(tagged("E", { reason = tagged("R2") })):catchReason("E", "R1", function()
        return Stream.make("hit")
      end)
    end,
  },
  {
    "catchReason orElse",
    "emits",
    function()
      return Stream.fail(tagged("E", { reason = tagged("R2") })):catchReason("E", "R1", function()
        return Stream.make("hit")
      end, function(r)
        return Stream.make("else " .. r._tag)
      end)
    end,
  },
  {
    "catchReasons",
    "emits",
    function()
      return Stream.fail(tagged("E", { reason = tagged("R2") })):catchReasons("E", {
        R1 = function()
          return Stream.make("r1")
        end,
        R2 = function(r)
          return Stream.make("r2 " .. r._tag)
        end,
      })
    end,
  },
  {
    "catchReasons miss",
    "emits",
    function()
      return Stream.fail(tagged("E", { reason = tagged("R3") })):catchReasons("E", {
        R1 = function()
          return Stream.make("r1")
        end,
      })
    end,
  },
  {
    "unwrapReason",
    "emits",
    function()
      return Stream.fail(tagged("E", { reason = tagged("R1") })):unwrapReason("E")
    end,
  },
  {
    "unwrapReason other",
    "emits",
    function()
      return Stream.fail(tagged("F")):unwrapReason("E")
    end,
  },

  -- D
  {
    "mergeResult",
    "emits",
    function(ctx)
      return every(ctx, 100, { 1, 2 }):mergeResult(every(ctx, 150, { "a", "b" }))
    end,
  },
  {
    "interleave",
    "emits",
    function()
      return Stream.make(1, 2, 3):interleave(Stream.make(10, 20, 30, 40, 50))
    end,
  },
  {
    "interleaveWith",
    "emits",
    function()
      return Stream.make(1, 2, 3)
        :interleaveWith(Stream.make(10, 20), Stream.make(true, false, false, true, true, true))
    end,
  },
  {
    "interleaveWith decider ends",
    "emits",
    function()
      return Stream.make(1, 2, 3):interleaveWith(Stream.make(10, 20), Stream.make(true, false))
    end,
  },
  {
    "combine",
    "emits",
    function()
      return Stream.make(1, 2, 3):combine(Stream.make(10, 20), zero, function(s, pl, pr)
        return Effect.gen(function(run)
          local l = run(pl)
          local r = run(pr)
          return { l + r + s, s + 1 }
        end)
      end)
    end,
  },
  {
    "combineArray",
    "emits",
    function(ctx)
      return src(ctx):combineArray(
        ctx.chunks({ { 10 }, { 20, 30 } }, "R"),
        zero,
        function(s, pl, pr)
          return Effect.gen(function(run)
            local l = run(pl)
            local r = run(pr)
            local out = {}
            for i = 1, l.n do
              out[#out + 1] = l[i]
            end
            for i = 1, r.n do
              out[#out + 1] = r[i]
            end
            out[#out + 1] = s
            out.n = #out
            return { out, s + 1 }
          end)
        end
      )
    end,
  },
  {
    "cross",
    "emits",
    function()
      return Stream.make(1, 2):cross(Stream.make("a", "b"))
    end,
  },
  {
    "crossWith",
    "emits",
    function()
      return Stream.make(1, 2):crossWith(Stream.fromArrays({ 10 }, { 20 }), function(a, b)
        return a + b
      end)
    end,
  },
  {
    "zipWithArray",
    "emits",
    function()
      return Stream.make(1, 2, 3):zipWithArray(Stream.make(10, 20), function(l, r)
        local rest = {}
        for i = 3, l.n do
          rest[#rest + 1] = l[i]
        end
        return { { l.n + r.n }, rest, {} }
      end)
    end,
  },
  {
    "zipLeft",
    "emits",
    function()
      return Stream.make(1, 2, 3):zipLeft(Stream.make("a", "b"))
    end,
  },
  {
    "zipRight",
    "emits",
    function()
      return Stream.make(1, 2, 3):zipRight(Stream.make("a", "b"))
    end,
  },
  {
    "zipFlatten",
    "emits",
    function()
      return Stream.make({ 1, "a" }, { 2, "b" }):zipFlatten(Stream.make(true, false))
    end,
  },
  {
    "zipWithNext",
    "emits",
    function(ctx)
      return src(ctx):zipWithNext()
    end,
  },
  {
    "zipWithNext failing",
    "emits",
    function(ctx)
      return failing(ctx):zipWithNext()
    end,
  },
  {
    "zipWithPrevious",
    "emits",
    function(ctx)
      return src(ctx):zipWithPrevious()
    end,
  },
  {
    "zipWithPreviousAndNext",
    "emits",
    function(ctx)
      return src(ctx):zipWithPreviousAndNext()
    end,
  },
  {
    "zipLatest",
    "emits",
    function(ctx)
      return every(ctx, 100, { 1, 2, 3 }):zipLatest(every(ctx, 150, { "a", "b" }))
    end,
  },
  {
    "zipLatestWith",
    "emits",
    function(ctx)
      return every(ctx, 100, { 1, 2 }):zipLatestWith(every(ctx, 150, { 10 }), function(a, b)
        return a + b
      end)
    end,
  },
  {
    "zipLatestAll three",
    "emits",
    function(ctx)
      return Stream.zipLatestAll(
        every(ctx, 100, { 1, 2 }),
        every(ctx, 150, { "a" }),
        every(ctx, 50, { true })
      )
    end,
  },
  {
    "zipLatest one side empty",
    "emits",
    function(ctx)
      return every(ctx, 100, { 1, 2, 3 }):zipLatest(ctx.timed({ { 150, "end" } }))
    end,
  },
  {
    "raceAll",
    "emits",
    function(ctx)
      return Stream.raceAll(
        ctx.fin(every(ctx, 100, { 1, 2 }), "A"),
        ctx.fin(every(ctx, 50, { 10, 20 }), "B"),
        ctx.fin(every(ctx, 150, { 100 }), "C")
      )
    end,
  },
  {
    "race: failure can't win",
    "emits",
    function(ctx)
      return ctx
        .fin(ctx.timed({ { 50, "fail", "rf" } }), "A")
        :race(ctx.fin(every(ctx, 100, { 1, 2 }), "B"))
    end,
  },

  -- G
  {
    "Do bind bindEffect let",
    "emits",
    function()
      return Stream.Do
        :bind("a", function()
          return Stream.make(1, 2)
        end)
        :bindEffect("b", function(t)
          return Effect.succeed(t.a * 10)
        end)
        :let("c", function(t)
          return t.a + t.b
        end)
    end,
  },
  {
    "bindTo",
    "emits",
    function()
      return Stream.make(1, 2):bindTo("x")
    end,
  },
}

-- Group E: rate limits and aggregation (§105.5, §105.6): time-ops.mjs,
-- time-throttle.mjs, time-group.mjs and m12-aggfix.mjs.
local function singles(ctx, times, name)
  local spec = {}
  for i, t in ipairs(times) do
    spec[i] = { t, { i } }
  end
  return ctx.timed(spec, name)
end

local function len(chunk)
  return chunk.n
end

local function th(options)
  local o = { cost = len, units = 1, duration = 1000 }
  for k, v in pairs(options) do
    o[k] = v
  end
  return o
end

local function sumSink()
  return Sink.reduce(zero, function(a, b)
    return a + b
  end)
end

local quick = { 0, 100, 200, 300, 400 }
local idle = { 0, 5000, 5010, 5020, 5030, 5040 }

local groupE = {
  {
    "debounce(100): bursts",
    "emits",
    function(ctx)
      local s = ctx.timed({
        { 0, { 1 } },
        { 30, { 2 } },
        { 60, { 3 } },
        { 300, { 4 } },
        { 330, { 5 } },
        { 600, "end" },
      }, "src")
      return s:debounce(100)
    end,
  },
  {
    "debounce(100): pending element at upstream end (t=50)",
    "emits",
    function(ctx)
      return ctx.timed({ { 0, { 1 } }, { 30, { 2 } }, { 50, "end" } }, "src"):debounce(100)
    end,
  },
  {
    "debounce(100): pending element then failure at 50",
    "emits",
    function(ctx)
      return ctx.timed({ { 0, { 1 } }, { 50, "fail", "boom" } }, "src"):debounce(100)
    end,
  },
  {
    "debounce(100): multi-element chunk",
    "emits",
    function(ctx)
      return ctx.timed({ { 0, { 1, 2, 3 } }, { 500, "end" } }, "src"):debounce(100)
    end,
  },
  {
    "debounce(100): sync make(1,2,3)",
    "emits",
    function()
      return Stream.make(1, 2, 3):debounce(100)
    end,
  },
  {
    "debounce(100): spaced 150 elements",
    "emits",
    function(ctx)
      return ctx
        .timed({ { 0, { 1 } }, { 150, { 2 } }, { 300, { 3 } }, { 450, "end" } }, "src")
        :debounce(100)
    end,
  },
  {
    "debounce(100): slow consumer (300 ms per element), source every 150 ms",
    "run",
    function(ctx)
      local s = ctx.timed(
        { { 0, { 1 } }, { 150, { 2 } }, { 300, { 3 } }, { 450, { 4 } }, { 600, "end" } },
        "src"
      )
      return Stream.runForEach(s:debounce(100), function(x)
        return Effect.flatMap(ctx.log("got " .. x), function()
          return Effect.sleep(300)
        end)
      end)
    end,
  },
  {
    "shape (default), units 1/1s, burst 0, singles at 0..400",
    "emits",
    function(ctx)
      return singles(ctx, quick):throttle(th({}))
    end,
  },
  {
    "enforce, units 1/1s, burst 0, singles at 0..400",
    "emits",
    function(ctx)
      return singles(ctx, quick):throttle(th({ strategy = "enforce" }))
    end,
  },
  {
    "enforce, burst 0, singles at 0,100,900,1000,1100,2500,2600",
    "emits",
    function(ctx)
      return singles(ctx, { 0, 100, 900, 1000, 1100, 2500, 2600 }):throttle(
        th({ strategy = "enforce" })
      )
    end,
  },
  {
    "shape, burst 2, idle gap: singles at 0,5000,5010..5040",
    "emits",
    function(ctx)
      return singles(ctx, idle):throttle(th({ burst = 2 })), { adjust = 12000 }
    end,
  },
  {
    "enforce, burst 2, idle gap: singles at 0,5000,5010..5040",
    "emits",
    function(ctx)
      return singles(ctx, idle):throttle(th({ strategy = "enforce", burst = 2 })),
        { adjust = 12000 }
    end,
  },
  {
    "shape, burst 0, idle gap: singles at 0,5000,5010..5040",
    "emits",
    function(ctx)
      return singles(ctx, idle):throttle(th({})), { adjust = 12000 }
    end,
  },
  {
    "shape, units 2/1s, cost=len, chunks [1,2]@0 [3,4,5]@100 [6]@200",
    "emits",
    function(ctx)
      return ctx
        .timed({ { 0, { 1, 2 } }, { 100, { 3, 4, 5 } }, { 200, { 6 } } })
        :throttle(th({ units = 2 }))
    end,
  },
  {
    "enforce, units 2/1s, cost=len, chunks [1,2]@0 [3,4,5]@100 [6]@200 [7]@1500",
    "emits",
    function(ctx)
      local s =
        ctx.timed({ { 0, { 1, 2 } }, { 100, { 3, 4, 5 } }, { 200, { 6 } }, { 1500, { 7 } } })
      return s:throttle(th({ units = 2, strategy = "enforce" }))
    end,
  },
  {
    "shape, sync fromArrays([1],[2],[3])",
    "emits",
    function()
      return Stream.fromArrays({ 1 }, { 2 }, { 3 }):throttle(th({}))
    end,
  },
  {
    "shape, cost 0 always passes",
    "emits",
    function()
      return Stream.fromArrays({ 1 }, { 2 }, { 3 }):throttle(th({ cost = zero }))
    end,
  },
  {
    "shape, slow consumer 1500 ms: tokens refill while consumer works",
    "run",
    function(ctx)
      return Stream.runForEach(singles(ctx, { 0, 0, 0, 0 }):throttle(th({})), function(x)
        return Effect.flatMap(ctx.log("got " .. x), function()
          return Effect.sleep(1500)
        end)
      end),
        { adjust = 12000 }
    end,
  },
  {
    "throttleEffect shape, cost effect sleeps 100",
    "emits",
    function(ctx)
      return singles(ctx, { 0, 0, 0 }):throttleEffect({
        cost = function()
          return Effect.as(Effect.sleep(100), 1)
        end,
        units = 1,
        duration = 1000,
      })
    end,
  },
  {
    "groupedWithin(3, 1s): singles at 0..600 step 100, end 700",
    "emits",
    function(ctx)
      local spec = {}
      for i = 1, 7 do
        spec[i] = { (i - 1) * 100, { i } }
      end
      spec[8] = { 700, "end" }
      return ctx.timed(spec):groupedWithin(3, 1000)
    end,
  },
  {
    "groupedWithin(3, 1s): sparse singles at 0,1500,1600,3500, end 3600",
    "emits",
    function(ctx)
      local s = ctx.timed(
        { { 0, { 1 } }, { 1500, { 2 } }, { 1600, { 3 } }, { 3500, { 4 } }, { 3600, "end" } },
        "src"
      )
      return s:groupedWithin(3, 1000)
    end,
  },
  {
    "groupedWithin(3, 1s): one chunk [1..5] then end at 2500",
    "emits",
    function(ctx)
      return ctx.timed({ { 0, { 1, 2, 3, 4, 5 } }, { 2500, "end" } }, "src"):groupedWithin(3, 1000)
    end,
  },
  {
    "groupedWithin(3, 1s): [1..5] sync, ends at once",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3, 4, 5 } }, "src"):groupedWithin(3, 1000)
    end,
  },
  {
    "groupedWithin(3, 1s): exactly [1,2,3] then end",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3 } }, "src"):groupedWithin(3, 1000)
    end,
  },
  {
    "groupedWithin(3, 1s): empty",
    "emits",
    function(ctx)
      return ctx.chunks({}, "src"):groupedWithin(3, 1000)
    end,
  },
  {
    "groupedWithin(3, 1s): fails after [1] at 500",
    "emits",
    function(ctx)
      local s = ctx.fin(ctx.timed({ { 0, { 1 } }, { 500, "fail", "boom" } }, "src"), "src")
      return s:groupedWithin(3, 1000)
    end,
  },
  {
    "groupedWithin(3, 1s): idle gap then element: timer from first element of group",
    "emits",
    function(ctx)
      local s = ctx.timed({ { 0, { 1 } }, { 200, { 2 } }, { 3000, { 3 } }, { 3100, "end" } }, "src")
      return s:groupedWithin(10, 1000)
    end,
  },
  {
    "aggregate(sum): singles at 0,100,200, end 300",
    "emits",
    function(ctx)
      return singles(ctx, { 0, 100, 200 }):aggregate(sumSink())
    end,
  },
  {
    "aggregateWithin(sum, spaced 500): singles every 100 from 0 to 1200",
    "emits",
    function(ctx)
      local times = {}
      for i = 0, 12 do
        times[i + 1] = i * 100
      end
      return singles(ctx, times):aggregateWithin(sumSink(), Schedule.spaced(500))
    end,
  },
  {
    "aggregateWithin(sum, fixed 500): singles at 0,100, 900, 1300, 2600",
    "emits",
    function(ctx)
      return singles(ctx, { 0, 100, 900, 1300, 2600 }):aggregateWithin(
        sumSink(),
        Schedule.fixed(500)
      )
    end,
  },
  {
    "aggregateWithin(sum, fixed 500): third aggregate's timer from open time",
    "emits",
    function(ctx)
      local s = singles(ctx, { 0, 100, 900, 1300, 2600, 2650, 2800, 3000, 3200 })
      return s:aggregateWithin(sumSink(), Schedule.fixed(500))
    end,
  },
  {
    "aggregateWithin(take(2), recurs(1)): schedule ends",
    "emits",
    function(ctx)
      local s = singles(ctx, { 0, 1000, 2000, 3000, 4000, 5000 })
      return s:aggregateWithin(Sink.take(2), Schedule.upTo(Schedule.spaced(500), { times = 1 })),
        { adjust = 8000 }
    end,
  },
  {
    "aggregateWithin(sum, spaced 500) schedule sees last output",
    "emits",
    function(ctx)
      local schedule = Schedule.tap(Schedule.spaced(500), function(m)
        return ctx.log("schedule input=" .. H.show(m.input))
      end)
      return singles(ctx, { 0, 100, 700, 800 }):aggregateWithin(sumSink(), schedule)
    end,
  },
  {
    "transduce(Sink.take(2)) on [1,2,3,4]",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3, 4 } }, "src"):transduce(Sink.take(2))
    end,
  },
  {
    "transduce(Sink.take(2)) on [1,2,3]",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3 } }, "src"):transduce(Sink.take(2))
    end,
  },
  {
    "transduce(Sink.take(2)) on empty",
    "emits",
    function(ctx)
      return ctx.chunks({}, "src"):transduce(Sink.take(2))
    end,
  },
  {
    "transduce(sum) on [1,2],[3] then fail",
    "emits",
    function(ctx)
      return ctx
        .timed({ { 0, { 1, 2 } }, { 0, { 3 } }, { 10, "fail", "boom" } })
        :transduce(sumSink())
    end,
  },
  {
    "grouped(2) on [1,2,3],[4,5]",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3 }, { 4, 5 } }, "src"):grouped(2)
    end,
  },
}
for _, case in ipairs(groupE) do
  cases[#cases + 1] = case
end

-- Group F: broadcasting, grouping and partitioning (§107.6): m12-groupf.mjs.
local function collectLog(ctx, name, s)
  return Effect.flatMap(Stream.runCollect(s), function(v)
    return ctx.log(name .. " " .. H.show(v))
  end)
end

local function evenOdd(a)
  if a % 2 == 0 then
    return Result.succeed(a * 10)
  end
  return Result.fail(-a)
end

local groupF = {
  {
    "broadcastN 2",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local streams = run(every(ctx, 100, { 1, 2, 3 }):broadcastN({ n = 2, capacity = 16 }))
        run(Effect.all({ collectLog(ctx, "a", streams[1]), collectLog(ctx, "b", streams[2]) }, {
          concurrency = "unbounded",
        }))
      end))
    end,
  },
  {
    "broadcastN keeps chunks",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = ctx.timed({ { 100, { 1, 2 } }, { 200, { 3 } } })
        local streams = run(s:broadcastN({ n = 2, capacity = 16 }))
        run(
          Effect.all(
            { collectLog(ctx, "a", streams[1]:chunks()), collectLog(ctx, "b", streams[2]:chunks()) },
            {
              concurrency = "unbounded",
            }
          )
        )
      end))
    end,
  },
  {
    "broadcastN failure",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = ctx.timed({ { 100, { 1 } }, { 200, "fail", "bf" } })
        local streams = run(s:broadcastN({ n = 1, capacity = 16 }))
        run(ctx.log("a " .. H.exitStr(run(Effect.exit(Stream.runCollect(streams[1]))))))
      end))
    end,
  },
  {
    "broadcast late subscriber misses",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = run(every(ctx, 100, { 1, 2, 3 }):broadcast({ capacity = 16 }))
        local f1 = run(Effect.fork(collectLog(ctx, "early", s)))
        run(Effect.sleep(150))
        local f2 = run(Effect.fork(collectLog(ctx, "late", s)))
        run(f1:join())
        run(f2:join())
      end))
    end,
  },
  {
    "broadcast replay 1",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = run(every(ctx, 100, { 1, 2, 3 }):broadcast({ capacity = 16, replay = 1 }))
        run(Effect.sleep(150))
        run(collectLog(ctx, "late", s))
      end))
    end,
  },
  {
    "partition",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local pair = run(Stream.make(1, 2, 3, 4, 5):partition(evenOdd))
        run(Effect.all({ collectLog(ctx, "passes", pair[1]), collectLog(ctx, "fails", pair[2]) }, {
          concurrency = "unbounded",
        }))
      end))
    end,
  },
  {
    "partition failure",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = ctx.timed({ { 0, { 1, 2 } }, { 100, "fail", "pf" } })
        local pair = run(s:partition(function(a)
          if a % 2 == 0 then
            return Result.succeed(a)
          end
          return Result.fail(a)
        end))
        local ep = run(Effect.exit(Stream.runCollect(pair[1])))
        local ef = run(Effect.exit(Stream.runCollect(pair[2])))
        run(ctx.log("passes " .. H.exitStr(ep) .. " fails " .. H.exitStr(ef)))
      end))
    end,
  },
  {
    "partitionEffect",
    -- The two consumers end at one instant, in either order (decision 163).
    "runSet",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local pair = run(Stream.make(1, 2, 3, 4):partitionEffect(function(a)
          if a > 2 then
            return Effect.succeed(Result.succeed(a))
          end
          return Effect.succeed(Result.fail(a))
        end))
        run(Effect.all({ collectLog(ctx, "passes", pair[1]), collectLog(ctx, "fails", pair[2]) }, {
          concurrency = "unbounded",
        }))
      end))
    end,
  },
  {
    "partitionQueue",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local pair = run(Stream.make(1, 2, 3):partitionQueue(function(a)
          if a == 2 then
            return Result.succeed(a)
          end
          return Result.fail(a)
        end))
        run(collectLog(ctx, "passes", Stream.fromQueue(pair[1])))
        run(collectLog(ctx, "fails", Stream.fromQueue(pair[2])))
      end))
    end,
  },
}
for _, case in ipairs(groupF) do
  cases[#cases + 1] = case
end

-- share and groupBy (§107.6): m12-groupf.mjs. groupsOf logs each key as the
-- outer stream emits it, then the groups sorted: under flatMap's concurrency,
-- the order in which they finish is not pinned (decision 163).
local function groupsOf(ctx, s, name)
  local described = s:tap(function(pair)
    return ctx.log("key " .. H.show(pair[1]))
  end):flatMap(function(pair)
    return pair[2]:collect():map(function(vs)
      return pair[1] .. ":" .. H.show(vs)
    end)
  end, { concurrency = "unbounded" })
  return Effect.flatMap(Effect.exit(Stream.runCollect(described)), function(exit)
    if exit._tag == "Success" then
      local sorted = { unpack(exit.value, 1, exit.value.n) }
      table.sort(sorted)
      return ctx.log(name .. " " .. H.show(sorted))
    end
    return ctx.log(name .. " " .. H.exitStr(exit))
  end)
end

local groupF2 = {
  {
    "share starts at first subscriber",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local source = every(ctx, 100, { 1, 2, 3 }):onStart(ctx.log("source starts"))
        local s = run(source:share({ capacity = 16 }))
        run(ctx.log("shared"))
        run(Effect.sleep(50))
        local f1 = run(Effect.fork(collectLog(ctx, "one", s)))
        local f2 = run(Effect.fork(collectLog(ctx, "two", s)))
        run(f1:join())
        run(f2:join())
      end))
    end,
  },
  {
    "share restarts after the last subscriber",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local source = every(ctx, 100, { 1, 2 }):onStart(ctx.log("source starts"))
        local s = run(source:share({ capacity = 16 }))
        run(collectLog(ctx, "first", s:take(1)))
        run(collectLog(ctx, "second", s:take(1)))
      end))
    end,
  },
  {
    "share keeps the source for idleTimeToLive",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local source = every(ctx, 100, { 1, 2, 3, 4 }):onStart(ctx.log("source starts"))
        local s = run(source:share({ capacity = 16, idleTimeToLive = 150 }))
        run(collectLog(ctx, "first", s:take(1)))
        run(Effect.sleep(50))
        run(collectLog(ctx, "second", s:take(1)))
        run(Effect.sleep(300))
        run(collectLog(ctx, "third", s:take(1)))
      end))
    end,
  },
  {
    "share after its source ends, within idleTimeToLive",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local source = Stream.make(1, 2):onStart(ctx.log("source starts"))
        local s = run(source:share({ capacity = 16, idleTimeToLive = 1000 }))
        run(collectLog(ctx, "first", s))
        run(Effect.sleep(100))
        run(collectLog(ctx, "second", s))
      end))
    end,
  },
  {
    "share on a synchronous source",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = run(Stream.make(1, 2, 3):share({ capacity = 16 }))
        run(ctx.log("got " .. H.exitStr(run(Effect.exit(Stream.runCollect(s))))))
      end))
    end,
  },
  {
    "share on a synchronous source, two subscribers",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = run(Stream.make(4, 5):share({ capacity = 16 }))
        local f1 = run(Effect.fork(Stream.runCollect(s)))
        local f2 = run(Effect.fork(Stream.runCollect(s)))
        local a = H.exitStr(run(Effect.exit(f1:join())))
        local b = H.exitStr(run(Effect.exit(f2:join())))
        run(ctx.log("a " .. a .. " b " .. b))
      end))
    end,
  },
  {
    "groupBy",
    "run",
    function(ctx)
      local s = Stream.make(1, 2, 3, 4, 5, 6):groupBy(function(a)
        return Effect.succeed({ a % 3, a * 10 })
      end)
      return groupsOf(ctx, s, "groups")
    end,
  },
  {
    "groupByKey",
    "run",
    function(ctx)
      local s = Stream.make("a", "bb", "c", "dd", "eee"):groupByKey(function(v)
        return #v
      end)
      return groupsOf(ctx, s, "groups")
    end,
  },
  {
    "groupBy failure ends groups",
    "run",
    function(ctx)
      local s = ctx.timed({ { 0, { 1, 2 } }, { 100, "fail", "gf" } }):groupByKey(function(a)
        return a % 2
      end)
      return groupsOf(ctx, s, "result")
    end,
  },
  {
    "groupBy ends the groups when the source ends",
    "run",
    function(ctx)
      return Effect.gen(function(run)
        local fibers = {}
        local s = ctx.timed({ { 0, { 1, 2 } }, { 100, { 3 } } }):groupByKey(function(a)
          return a % 2
        end)
        run(Stream.runForEach(s, function(pair)
          return Effect.gen(function(run2)
            fibers[#fibers + 1] = run2(Effect.fork(collectLog(ctx, "group " .. pair[1], pair[2])))
            run2(Effect.sleep(500))
          end)
        end))
        run(ctx.log("outer done"))
        for _, fiber in ipairs(fibers) do
          run(fiber:join())
        end
      end)
    end,
  },
  {
    "groupByKey closes idle groups",
    "run",
    function(ctx)
      return Effect.gen(function(run)
        local fibers = {}
        local source = ctx.timed({ { 0, { 1 } }, { 100, { 3 } }, { 500, { 5 } }, { 800, { 8 } } })
        local s = source:groupByKey(function(a)
          return a % 2
        end, { idleTimeToLive = 200 })
        run(Stream.runForEach(s, function(pair)
          return Effect.gen(function(run2)
            run2(ctx.log("key " .. pair[1]))
            fibers[#fibers + 1] = run2(Effect.fork(collectLog(ctx, "group " .. pair[1], pair[2])))
          end)
        end))
        for _, fiber in ipairs(fibers) do
          run(fiber:join())
        end
        run(ctx.log("outer done"))
      end)
    end,
  },
}
for _, case in ipairs(groupF2) do
  cases[#cases + 1] = case
end

describe("Below the cut line: groups A to G (§107, §105.5, §105.6)", function()
  for _, case in ipairs(cases) do
    local name, kind = case[1], case[2]
    ---@type fun(ctx: table): any, table?
    local make = case[3]
    it(name, function()
      local ctx = H.case()
      local value, opts = make(ctx)
      local lines
      if kind == "run" or kind == "runSet" then
        lines = ctx.run(value, opts)
      else
        lines = ctx.emits(value, opts)
      end
      if kind == "runSet" then
        local want = { unpack(expected[name]) }
        table.sort(want)
        table.sort(lines)
        assert.are.same(want, lines)
      else
        assert.are.same(expected[name], lines)
      end
    end)
  end

  it("aggregate on a synchronous source batches what is available", function()
    -- v4 gives [3], [3], [9]; here the schedule's wakeup is scheduled, so the
    -- producer offers every chunk first (decision 163, §105.6).
    local s = Stream.fromArrays({ 1, 2 }, { 3 }, { 4, 5 }):aggregate(sumSink())
    local list = Effect.runSync(Stream.runCollect(s))
    local total = 0
    for i = 1, list.n do
      total = total + list[i]
    end
    assert.are.equal(15, total)
  end)
end)

expected = {
  ["fromIterableEffectRepeat take 5"] = {
    "t=0 emit [1,10]",
    "t=0 emit [2,20]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["fromIterableEffectRepeat Done"] = {
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 end Success(nil)",
  },
  ["fromEffectSchedule(counter, spaced 100 upTo 2)"] = {
    "t=0 emit [1]",
    "t=100 emit [2]",
    "t=200 emit [3]",
    "t=200 end Success(2)",
  },
  ["fromEffectSchedule metadata"] = {
    't=0 emit ["attempt=0"]',
    't=100 emit ["attempt=1"]',
    't=200 emit ["attempt=2"]',
    "t=200 end Success(2)",
  },
  ["toPubSubTake and fromPubSubTake"] = {
    "t=200 got [1,2]",
    "t=200 end Success(nil)",
  },
  ["toPubSubTake failure"] = {
    't=200 got Failure[Fail("pt")]',
    "t=200 end Success(nil)",
  },
  ["flattenTake"] = {
    "t=0 emit [1,2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["flattenTake failure"] = {
    "t=0 emit [1]",
    't=0 end Failure[Fail("ft")]',
  },
  ["peel(Sink.take(2)) on [1,2,3],[4,5]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 peeled [1,2]",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 src exit Success(nil)",
    "t=0 rest chunks [[3],[4,5]]",
    "t=0 end Success(nil)",
  },
  ["peel(Sink.take(10)) consumes all"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 src exit Success(nil)",
    "t=0 peeled [1,2,3,4,5]",
    "t=0 rest []",
    "t=0 end Success(nil)",
  },
  ["tapSink"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 sink 1",
    "t=0 sink 2",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 sink 3",
    "t=0 sink 4",
    "t=0 sink 5",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["tapSink sink stops early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["tapSink sink fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    't=0 end Failure[Fail("sf")]',
  },
  ["drainFork"] = {
    "t=100 emit [1]",
    "t=120 BG exit Success(nil)",
    "t=200 emit [2]",
    "t=300 emit [3]",
    "t=300 S exit Success(nil)",
    "t=300 end Success(nil)",
  },
  ["drainFork background fails"] = {
    "t=100 emit [1]",
    't=150 end Failure[Fail("bg")]',
  },
  ["pipeThrough take(3)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src exit Success(nil)",
    "t=0 emit [4,5]",
    "t=0 end Success(nil)",
  },
  ["pipeThrough drain"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["intersperse"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,0,2]",
    "t=0 src pull#2",
    "t=0 emit [0,3,0,4,0,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["intersperse empty"] = {
    "t=0 end Success(nil)",
  },
  ["intersperseAffixes"] = {
    't=0 emit ["["]',
    "t=0 src start",
    "t=0 src pull#1",
    't=0 emit [1,",",2]',
    "t=0 src pull#2",
    't=0 emit [",",3,",",4,",",5]',
    "t=0 src pull#3",
    't=0 emit ["]"]',
    "t=0 end Success(nil)",
  },
  ["intersperseAffixes failing"] = {
    't=0 emit ["["]',
    "t=0 src start",
    "t=0 src pull#1",
    't=0 emit [1,",",2]',
    "t=0 src pull#2",
    't=0 emit [",",3]',
    "t=0 src pull#3",
    't=0 end Failure[Fail("boom")]',
  },
  ["takeWhileFilter"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [10,20]",
    "t=0 src pull#2",
    "t=0 emit [30]",
    "t=0 end Success(nil)",
  },
  ["dropWhileFilter"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["mapAccumArray"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [0,2]",
    "t=0 src pull#2",
    "t=0 emit [2,3]",
    "t=0 src pull#3",
    't=0 emit ["halt 5"]',
    "t=0 end Success(nil)",
  },
  ["mapAccumArrayEffect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [5]",
    "t=0 src pull#3",
    "t=0 emit [3]",
    't=0 end Failure[Fail("boom")]',
  },
  ["collect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [[1,2,3,4,5]]",
    "t=0 end Success(nil)",
  },
  ["collect empty"] = {
    "t=0 emit [[]]",
    "t=0 end Success(nil)",
  },
  ["accumulate"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2]]",
    "t=0 src pull#2",
    "t=0 emit [[1,2,3,4,5]]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["sliding 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2]]",
    "t=0 src pull#2",
    "t=0 emit [[2,3],[3,4],[4,5]]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["sliding 3 short"] = {
    "t=0 emit [[1,2]]",
    "t=0 end Success(nil)",
  },
  ["sliding 2 failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2]]",
    "t=0 src pull#2",
    "t=0 emit [[2,3]]",
    "t=0 src pull#3",
    't=0 end Failure[Fail("boom")]',
  },
  ["slidingSize 3 2"] = {
    "t=0 emit [[1,2,3],[3,4,5],[5,6,7]]",
    "t=0 emit [[7,8]]",
    "t=0 end Success(nil)",
  },
  ["slidingSize 2 3"] = {
    "t=0 emit [[1,2],[4,5],[7,8]]",
    "t=0 end Success(nil)",
  },
  ["slidingSize 3 2 chunked"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [[1,2,3]]",
    "t=0 src pull#3",
    "t=0 emit [[3,4,5]]",
    "t=0 src pull#4",
    "t=0 emit [[5,6,7]]",
    "t=0 src pull#5",
    "t=0 end Success(nil)",
  },
  ["split"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1]]",
    "t=0 src pull#2",
    "t=0 emit [[2,3]]",
    "t=0 src pull#3",
    "t=0 src pull#4",
    "t=0 emit [[4]]",
    "t=0 end Success(nil)",
  },
  ["split failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1]]",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [[3]]",
    't=0 end Failure[Fail("boom")]',
  },
  ["groupAdjacentBy"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,[1,3]]]",
    "t=0 src pull#2",
    "t=0 emit [[0,[2,4]]]",
    "t=0 src pull#3",
    "t=0 src pull#4",
    "t=0 emit [[1,[5,7]]]",
    "t=0 end Success(nil)",
  },
  ["groupAdjacentBy failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,[1]]]",
    "t=0 src pull#2",
    "t=0 emit [[0,[2]]]",
    "t=0 src pull#3",
    "t=0 emit [[1,[3]]]",
    't=0 end Failure[Fail("boom")]',
  },
  ["changesWithEffect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [3]",
    "t=0 src pull#4",
    "t=0 end Success(nil)",
  },
  ["repeatElements(spaced 100, upTo 2) of [1,2],[3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=100 emit [1]",
    "t=200 emit [1]",
    "t=200 emit [2]",
    "t=300 emit [2]",
    "t=400 emit [2]",
    "t=400 src pull#2",
    "t=400 emit [3]",
    "t=500 emit [3]",
    "t=600 emit [3]",
    "t=600 src pull#3",
    "t=600 end Success(nil)",
  },
  ["catchFilter hit"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 src pull#3",
    't=0 emit ["got 1"]',
    "t=0 end Success(nil)",
  },
  ["catchFilter miss"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 src pull#3",
    't=0 end Failure[Fail("xboom")]',
  },
  ["catchFilter orElse"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 src pull#3",
    't=0 emit ["else xboom"]',
    "t=0 end Success(nil)",
  },
  ["catchCauseIf hit"] = {
    't=0 emit ["caught"]',
    "t=0 end Success(nil)",
  },
  ["catchCauseIf miss"] = {
    't=0 end Failure[Fail("f")]',
  },
  ["catchCauseFilter"] = {
    't=0 emit ["defect d"]',
    "t=0 end Success(nil)",
  },
  ["catchCauseFilter miss"] = {
    't=0 end Failure[Fail("other")]',
  },
  ["tapErrorTag"] = {
    "t=0 tap A",
    't=0 end Failure[Fail({"_tag":"A"})]',
  },
  ["tapErrorTag miss"] = {
    't=0 end Failure[Fail({"_tag":"B"})]',
  },
  ["tapDefect"] = {
    "t=0 defect d",
    't=0 end Failure[Die("d")]',
  },
  ["tapDefect on a failure"] = {
    't=0 end Failure[Fail("f")]',
  },
  ["catchReason hit"] = {
    't=0 emit ["E/R1/1"]',
    "t=0 end Success(nil)",
  },
  ["catchReason other reason"] = {
    't=0 end Failure[Fail({"_tag":"E","reason":{"_tag":"R2"}})]',
  },
  ["catchReason orElse"] = {
    't=0 emit ["else R2"]',
    "t=0 end Success(nil)",
  },
  ["catchReasons"] = {
    't=0 emit ["r2 R2"]',
    "t=0 end Success(nil)",
  },
  ["catchReasons miss"] = {
    't=0 end Failure[Fail({"_tag":"E","reason":{"_tag":"R3"}})]',
  },
  ["unwrapReason"] = {
    't=0 end Failure[Fail({"_tag":"R1"})]',
  },
  ["unwrapReason other"] = {
    't=0 end Failure[Fail({"_tag":"F"})]',
  },
  ["mergeResult"] = {
    "t=100 emit [succeed(1)]",
    't=150 emit [fail("a")]',
    "t=200 emit [succeed(2)]",
    't=300 emit [fail("b")]',
    "t=300 end Success(nil)",
  },
  ["interleave"] = {
    "t=0 emit [1]",
    "t=0 emit [10]",
    "t=0 emit [2]",
    "t=0 emit [20]",
    "t=0 emit [3]",
    "t=0 emit [30]",
    "t=0 emit [40]",
    "t=0 emit [50]",
    "t=0 end Success(nil)",
  },
  ["interleaveWith"] = {
    "t=0 emit [1]",
    "t=0 emit [10]",
    "t=0 emit [20]",
    "t=0 emit [2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["interleaveWith decider ends"] = {
    "t=0 emit [1]",
    "t=0 emit [10]",
    "t=0 end Success(nil)",
  },
  ["combine"] = {
    "t=0 emit [11]",
    "t=0 emit [23]",
    "t=0 end Success(nil)",
  },
  ["combineArray"] = {
    "t=0 src start",
    "t=0 R start",
    "t=0 src pull#1",
    "t=0 R pull#1",
    "t=0 emit [1,2,10,0]",
    "t=0 src pull#2",
    "t=0 R pull#2",
    "t=0 emit [3,4,5,20,30,1]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["cross"] = {
    't=0 emit [[1,"a"],[1,"b"]]',
    't=0 emit [[2,"a"],[2,"b"]]',
    "t=0 end Success(nil)",
  },
  ["crossWith"] = {
    "t=0 emit [11]",
    "t=0 emit [21]",
    "t=0 emit [12]",
    "t=0 emit [22]",
    "t=0 end Success(nil)",
  },
  ["zipWithArray"] = {
    "t=0 emit [5]",
    "t=0 end Success(nil)",
  },
  ["zipLeft"] = {
    "t=0 emit [1,2]",
    "t=0 end Success(nil)",
  },
  ["zipRight"] = {
    't=0 emit ["a","b"]',
    "t=0 end Success(nil)",
  },
  ["zipFlatten"] = {
    't=0 emit [[1,"a",true],[2,"b",false]]',
    "t=0 end Success(nil)",
  },
  ["zipWithNext"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,some(2)]]",
    "t=0 src pull#2",
    "t=0 emit [[2,some(3)],[3,some(4)],[4,some(5)]]",
    "t=0 src pull#3",
    "t=0 emit [[5,none]]",
    "t=0 end Success(nil)",
  },
  ["zipWithNext failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,some(2)]]",
    "t=0 src pull#2",
    "t=0 emit [[2,some(3)]]",
    "t=0 src pull#3",
    "t=0 emit [[3,none]]",
    't=0 end Failure[Fail("boom")]',
  },
  ["zipWithPrevious"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[none,1],[some(1),2]]",
    "t=0 src pull#2",
    "t=0 emit [[some(2),3],[some(3),4],[some(4),5]]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["zipWithPreviousAndNext"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[none,1,some(2)]]",
    "t=0 src pull#2",
    "t=0 emit [[some(1),2,some(3)],[some(2),3,some(4)],[some(3),4,some(5)]]",
    "t=0 src pull#3",
    "t=0 emit [[some(4),5,none]]",
    "t=0 end Success(nil)",
  },
  ["zipLatest"] = {
    't=150 emit [[1,"a"]]',
    't=200 emit [[2,"a"]]',
    't=300 emit [[2,"b"]]',
    't=300 emit [[3,"b"]]',
    "t=300 end Success(nil)",
  },
  ["zipLatestWith"] = {
    "t=150 emit [11]",
    "t=200 emit [12]",
    "t=200 end Success(nil)",
  },
  ["zipLatestAll three"] = {
    't=150 emit [[1,"a",true]]',
    't=200 emit [[2,"a",true]]',
    "t=200 end Success(nil)",
  },
  ["zipLatest one side empty"] = {
    "t=150 end Success(nil)",
  },
  ["raceAll"] = {
    "t=50 A exit Failure[Interrupt]",
    "t=50 C exit Failure[Interrupt]",
    "t=50 emit [10]",
    "t=100 emit [20]",
    "t=100 B exit Success(nil)",
    "t=100 end Success(nil)",
  },
  ["race: failure can't win"] = {
    't=50 A exit Failure[Fail("rf")]',
    "t=100 emit [1]",
    "t=200 emit [2]",
    "t=200 B exit Success(nil)",
    "t=200 end Success(nil)",
  },
  ["Do bind bindEffect let"] = {
    't=0 emit [{"a":1,"b":10,"c":11}]',
    't=0 emit [{"a":2,"b":20,"c":22}]',
    "t=0 end Success(nil)",
  },
  ["bindTo"] = {
    't=0 emit [{"x":1},{"x":2}]',
    "t=0 end Success(nil)",
  },

  ["debounce(100): bursts"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=30 src pull#3",
    "t=60 src pull#4",
    "t=160 emit [3]",
    "t=300 src pull#5",
    "t=330 src pull#6",
    "t=430 emit [5]",
    "t=600 end Success(nil)",
  },
  ["debounce(100): pending element at upstream end (t=50)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=30 src pull#3",
    "t=50 emit [2]",
    "t=50 end Success(nil)",
  },
  ["debounce(100): pending element then failure at 50"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=50 emit [1]",
    't=50 end Failure[Fail("boom")]',
  },
  ["debounce(100): multi-element chunk"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=100 emit [3]",
    "t=500 end Success(nil)",
  },
  ["debounce(100): sync make(1,2,3)"] = {
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["debounce(100): spaced 150 elements"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=100 emit [1]",
    "t=150 src pull#3",
    "t=250 emit [2]",
    "t=300 src pull#4",
    "t=400 emit [3]",
    "t=450 end Success(nil)",
  },
  ["debounce(100): slow consumer (300 ms per element), source every 150 ms"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=100 got 1",
    "t=400 src pull#3",
    "t=400 src pull#4",
    "t=450 src pull#5",
    "t=550 got 4",
    "t=850 end Success(nil)",
  },
  ["shape (default), units 1/1s, burst 0, singles at 0..400"] = {
    "t=0 emit [1]",
    "t=1000 emit [2]",
    "t=2000 emit [3]",
    "t=3000 emit [4]",
    "t=4000 emit [5]",
    "t=4000 end Success(nil)",
  },
  ["enforce, units 1/1s, burst 0, singles at 0..400"] = {
    "t=0 emit [1]",
    "t=400 end Success(nil)",
  },
  ["enforce, burst 0, singles at 0,100,900,1000,1100,2500,2600"] = {
    "t=0 emit [1]",
    "t=1000 emit [4]",
    "t=2500 emit [6]",
    "t=2600 end Success(nil)",
  },
  ["shape, burst 2, idle gap: singles at 0,5000,5010..5040"] = {
    "t=0 emit [1]",
    "t=5000 emit [2]",
    "t=5010 emit [3]",
    "t=5020 emit [4]",
    "t=6000 emit [5]",
    "t=7000 emit [6]",
    "t=7000 end Success(nil)",
  },
  ["enforce, burst 2, idle gap: singles at 0,5000,5010..5040"] = {
    "t=0 emit [1]",
    "t=5000 emit [2]",
    "t=5010 emit [3]",
    "t=5020 emit [4]",
    "t=5040 end Success(nil)",
  },
  ["shape, burst 0, idle gap: singles at 0,5000,5010..5040"] = {
    "t=0 emit [1]",
    "t=5000 emit [2]",
    "t=6000 emit [3]",
    "t=7000 emit [4]",
    "t=8000 emit [5]",
    "t=9000 emit [6]",
    "t=9000 end Success(nil)",
  },
  ["shape, units 2/1s, cost=len, chunks [1,2]@0 [3,4,5]@100 [6]@200"] = {
    "t=0 emit [1,2]",
    "t=1500 emit [3,4,5]",
    "t=2000 emit [6]",
    "t=2000 end Success(nil)",
  },
  ["enforce, units 2/1s, cost=len, chunks [1,2]@0 [3,4,5]@100 [6]@200 [7]@1500"] = {
    "t=0 emit [1,2]",
    "t=1500 emit [7]",
    "t=1500 end Success(nil)",
  },
  ["shape, sync fromArrays([1],[2],[3])"] = {
    "t=0 emit [1]",
    "t=1000 emit [2]",
    "t=2000 emit [3]",
    "t=2000 end Success(nil)",
  },
  ["shape, cost 0 always passes"] = {
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["shape, slow consumer 1500 ms: tokens refill while consumer works"] = {
    "t=0 got 1",
    "t=1500 got 2",
    "t=3000 got 3",
    "t=4500 got 4",
    "t=6000 end Success(nil)",
  },
  ["throttleEffect shape, cost effect sleeps 100"] = {
    "t=100 emit [1]",
    "t=1100 emit [2]",
    "t=2100 emit [3]",
    "t=2100 end Success(nil)",
  },
  ["groupedWithin(3, 1s): singles at 0..600 step 100, end 700"] = {
    "t=200 emit [[1,2,3]]",
    "t=500 emit [[4,5,6]]",
    "t=700 emit [[7]]",
    "t=700 end Success(nil)",
  },
  ["groupedWithin(3, 1s): sparse singles at 0,1500,1600,3500, end 3600"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=1000 emit [[1]]",
    "t=1500 src pull#3",
    "t=1600 src pull#4",
    "t=2500 emit [[2,3]]",
    "t=3500 src pull#5",
    "t=3600 emit [[4]]",
    "t=3600 end Success(nil)",
  },
  ["groupedWithin(3, 1s): one chunk [1..5] then end at 2500"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2,3]]",
    "t=0 src pull#2",
    "t=1000 emit [[4,5]]",
    "t=2500 end Success(nil)",
  },
  ["groupedWithin(3, 1s): [1..5] sync, ends at once"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2,3]]",
    "t=0 src pull#2",
    "t=0 emit [[4,5]]",
    "t=0 end Success(nil)",
  },
  ["groupedWithin(3, 1s): exactly [1,2,3] then end"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2,3]]",
    "t=0 src pull#2",
    "t=0 end Success(nil)",
  },
  ["groupedWithin(3, 1s): empty"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 end Success(nil)",
  },
  ["groupedWithin(3, 1s): fails after [1] at 500"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=500 src exit Failure[Fail("boom")]',
    't=500 end Failure[Fail("boom")]',
  },
  ["groupedWithin(3, 1s): idle gap then element: timer from first element of group"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=200 src pull#3",
    "t=1000 emit [[1,2]]",
    "t=3000 src pull#4",
    "t=3100 emit [[3]]",
    "t=3100 end Success(nil)",
  },
  ["aggregate(sum): singles at 0,100,200, end 300"] = {
    "t=0 emit [1]",
    "t=100 emit [2]",
    "t=200 emit [3]",
    "t=200 end Success(nil)",
  },
  ["aggregateWithin(sum, spaced 500): singles every 100 from 0 to 1200"] = {
    "t=500 emit [15]",
    "t=1000 emit [40]",
    "t=1200 emit [36]",
    "t=1200 end Success(nil)",
  },
  ["aggregateWithin(sum, fixed 500): singles at 0,100, 900, 1300, 2600"] = {
    "t=500 emit [3]",
    "t=1400 emit [7]",
    "t=2600 emit [5]",
    "t=2600 end Success(nil)",
  },
  ["aggregateWithin(sum, fixed 500): third aggregate's timer from open time"] = {
    "t=500 emit [3]",
    "t=1400 emit [7]",
    "t=3100 emit [26]",
    "t=3200 emit [9]",
    "t=3200 end Success(nil)",
  },
  ["aggregateWithin(take(2), recurs(1)): schedule ends"] = {
    "t=500 emit [[1]]",
    "t=1000 emit [[2]]",
    "t=1000 end Success(nil)",
  },
  ["aggregateWithin(sum, spaced 500) schedule sees last output"] = {
    "t=0 schedule input=none",
    "t=500 emit [3]",
    "t=700 schedule input=some(3)",
    "t=800 emit [7]",
    "t=800 end Success(nil)",
  },
  ["transduce(Sink.take(2)) on [1,2,3,4]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2]]",
    "t=0 emit [[3,4]]",
    "t=0 src pull#2",
    "t=0 emit [[]]",
    "t=0 end Success(nil)",
  },
  ["transduce(Sink.take(2)) on [1,2,3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2]]",
    "t=0 src pull#2",
    "t=0 emit [[3]]",
    "t=0 end Success(nil)",
  },
  ["transduce(Sink.take(2)) on empty"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[]]",
    "t=0 end Success(nil)",
  },
  ["transduce(sum) on [1,2],[3] then fail"] = {
    "t=10 emit [6]",
    't=10 end Failure[Fail("boom")]',
  },
  ["grouped(2) on [1,2,3],[4,5]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2]]",
    "t=0 src pull#2",
    "t=0 emit [[3,4]]",
    "t=0 src pull#3",
    "t=0 emit [[5]]",
    "t=0 end Success(nil)",
  },
  ["broadcastN 2"] = {
    "t=300 a [1,2,3]",
    "t=300 b [1,2,3]",
    "t=300 end Success(nil)",
  },
  ["broadcastN keeps chunks"] = {
    "t=200 a [[1,2],[3]]",
    "t=200 b [[1,2],[3]]",
    "t=200 end Success(nil)",
  },
  ["broadcastN failure"] = {
    't=200 a Failure[Fail("bf")]',
    "t=200 end Success(nil)",
  },
  ["broadcast late subscriber misses"] = {
    "t=300 early [1,2,3]",
    "t=300 late [2,3]",
    "t=300 end Success(nil)",
  },
  ["broadcast replay 1"] = {
    "t=300 late [1,2,3]",
    "t=300 end Success(nil)",
  },
  ["partition"] = {
    "t=0 passes [20,40]",
    "t=0 fails [-1,-3,-5]",
    "t=0 end Success(nil)",
  },
  ["partition failure"] = {
    't=100 passes Failure[Fail("pf")] fails Failure[Fail("pf")]',
    "t=100 end Success(nil)",
  },
  ["partitionEffect"] = {
    "t=0 fails [1,2]",
    "t=0 passes [3,4]",
    "t=0 end Success(nil)",
  },
  ["partitionQueue"] = {
    "t=0 passes [2]",
    "t=0 fails [1,3]",
    "t=0 end Success(nil)",
  },
  ["share starts at first subscriber"] = {
    "t=0 shared",
    "t=50 source starts",
    "t=300 one [1,2,3]",
    "t=300 two [1,2,3]",
    "t=300 end Success(nil)",
  },
  ["share restarts after the last subscriber"] = {
    "t=0 source starts",
    "t=100 first [1]",
    "t=100 source starts",
    "t=100 second [1]",
    "t=100 end Success(nil)",
  },
  ["share keeps the source for idleTimeToLive"] = {
    "t=0 source starts",
    "t=100 first [1]",
    "t=200 second [2]",
    "t=500 source starts",
    "t=500 third [1]",
    "t=500 end Success(nil)",
  },
  ["share after its source ends, within idleTimeToLive"] = {
    "t=0 source starts",
    "t=0 first [1,2]",
    "t=100 second []",
    "t=100 end Success(nil)",
  },
  ["share on a synchronous source"] = {
    "t=0 got Success([1,2,3])",
    "t=0 end Success(nil)",
  },
  ["share on a synchronous source, two subscribers"] = {
    "t=0 a Success([4,5]) b Success([4,5])",
    "t=0 end Success(nil)",
  },
  ["groupBy"] = {
    "t=0 key 1",
    "t=0 key 2",
    "t=0 key 0",
    't=0 groups ["0:[30,60]","1:[10,40]","2:[20,50]"]',
    "t=0 end Success(nil)",
  },
  ["groupByKey"] = {
    "t=0 key 1",
    "t=0 key 2",
    "t=0 key 3",
    't=0 groups ["1:[\\"a\\",\\"c\\"]","2:[\\"bb\\",\\"dd\\"]","3:[\\"eee\\"]"]',
    "t=0 end Success(nil)",
  },
  ["groupBy failure ends groups"] = {
    "t=0 key 1",
    "t=0 key 0",
    't=100 result Failure[Fail("gf")]',
    "t=100 end Success(nil)",
  },
  ["groupBy ends the groups when the source ends"] = {
    "t=100 group 1 [1,3]",
    "t=500 group 0 [2]",
    "t=1000 outer done",
    "t=1000 end Success(nil)",
  },
  ["groupByKey closes idle groups"] = {
    "t=0 key 1",
    "t=300 group 1 [1,3]",
    "t=500 key 1",
    "t=700 group 1 [5]",
    "t=800 key 0",
    "t=800 group 0 [8]",
    "t=800 outer done",
    "t=800 end Success(nil)",
  },
}
