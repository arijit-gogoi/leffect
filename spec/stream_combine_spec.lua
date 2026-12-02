-- Sequencing, errors and resources (specifications/103-combining.md §103).
-- Ground truth: ctl-hooks.mjs, ctl-catch.mjs and m12-combine.mjs under
-- effect@4.1.5; their logs are the `expected` table at the end, in the format
-- of spec/stream_helpers.lua.

local leffect = require("leffect")
local Context = leffect.Context
local Effect = leffect.Effect
local Exit = leffect.Exit
local Layer = leffect.Layer
local Schedule = leffect.Schedule
local Stream = leffect.Stream
local H = require("spec.stream_helpers")

local expected

local function src(ctx)
  return ctx.chunks({ { 1, 2 }, { 3, 4, 5 } }, "src")
end

local function src3(ctx)
  return ctx.chunks({ { 1, 2, 3 } }, "src")
end

local function failing(ctx)
  return ctx.timed({ { 0, { 1, 2 } }, { 0, "fail", "boom" } }, "src")
end

-- Logs `name start` at the first pull, and `name exit <exit>`.
local function repl(ctx, name, ...)
  return ctx.fin(Stream.make(...):onStart(ctx.log(name .. " start")), name)
end

-- Prints a line without a time, as console.log does in the ground truth.
local function print(ctx, line)
  ctx.lines[#ctx.lines + 1] = line
end

local function inner(ctx)
  return function(a)
    return Stream.make(a, a * 10):onExit(function(e)
      return ctx.log("inner " .. a .. " exit " .. H.exitStr(e))
    end)
  end
end

local function acq(ctx, n)
  return Effect.acquireRelease(Effect.as(ctx.log("acquire " .. n), n), function(_, e)
    return ctx.log("release " .. n .. " " .. H.exitStr(e))
  end)
end

-- A stream that runs a new plan on each attempt, for retry (ctl-catch.mjs).
local function attemptSource(ctx, plan)
  local attempt = 0
  return Stream.suspend(function()
    attempt = attempt + 1
    local k = attempt
    local p = plan(k)
    print(ctx, "attempt " .. k .. " (" .. p .. ")")
    local base
    if p == "emit-fail" then
      base = ctx.timed({ { 0, { k } }, { 0, "fail", "e" .. k } })
    elseif p == "ok" then
      base = ctx.timed({ { 0, { k } } })
    elseif p == "die" then
      base = Stream.die("d" .. k)
    else
      base = Stream.fail("e" .. k)
    end
    return ctx.fin(base, "attempt" .. k)
  end):onStart(ctx.log("onStart (outer)"))
end

local exp3 = Schedule.upTo(Schedule.exponential(100), { times = 3 })

local Svc = Context.Service("Svc")
local readSvc = Stream.fromEffect(Effect.service(Svc))

-- name -> function(ctx) returning the stream to run with `emits`, or, for
-- the cases marked `run`, the effect to run.
local cases = {
  -- ctl-hooks.mjs
  {
    "3c ensuring(A) |> take(2) |> concat(fromEffect(log B))",
    "run",
    function(ctx)
      local s = src3(ctx)
        :ensuring(ctx.log("A"))
        :take(2)
        :concat(Stream.fromEffect(Effect.as(ctx.log("B"), 99)))
      return ctx.returned(Stream.runCollect(s), "runCollect")
    end,
  },
  {
    "4d scoped(fromEffect(acqRel)) |> concat(fromEffect(log next))",
    "run",
    function(ctx)
      local s = Stream.scoped(Stream.fromEffect(acq(ctx, 1)))
        :concat(Stream.fromEffect(Effect.as(ctx.log("next"), 2)))
      return ctx.returned(Stream.runCollect(s), "runCollect")
    end,
  },
  {
    "6a onStart/onFirst/onEnd on [1,2],[3]",
    "run",
    function(ctx)
      local s = ctx
        .chunks({ { 1, 2 }, { 3 } }, "src")
        :onStart(ctx.log("onStart"))
        :onFirst(function(a)
          return ctx.log("onFirst " .. a)
        end)
        :onEnd(ctx.log("onEnd"))
      return ctx.returned(Stream.runCollect(s), "runCollect")
    end,
  },
  {
    "6b onEnd above take(2) on exactly [1,2]",
    "run",
    function(ctx)
      local s = ctx.chunks({ { 1, 2 } }, "src"):onEnd(ctx.log("onEnd")):take(2)
      return ctx.returned(Stream.runCollect(s), "runCollect")
    end,
  },
  {
    "6c onEnd fails",
    "run",
    function(ctx)
      return Stream.runCollect(
        ctx.fin(ctx.chunks({ { 1, 2 } }, "src"):onEnd(Effect.fail("endfail")), "above")
      )
    end,
  },
  {
    "6d onStart fails",
    "run",
    function(ctx)
      return Stream.runCollect(
        ctx.fin(ctx.chunks({ { 1, 2 } }, "src"):onStart(Effect.fail("startfail")), "above")
      )
    end,
  },
  {
    "6e onFirst fails",
    "run",
    function(ctx)
      local s = ctx.chunks({ { 1, 2 }, { 3 } }, "src"):onFirst(function()
        return Effect.fail("firstfail")
      end)
      return Stream.runCollect(ctx.fin(s, "above"))
    end,
  },
  {
    "6f onError on success: not called",
    "run",
    function(ctx)
      local s = ctx.chunks({ { 1 } }):onError(function()
        return ctx.log("onError")
      end)
      return ctx.returned(Stream.runCollect(s), "runCollect")
    end,
  },
  {
    "6g onError on failure",
    "run",
    function(ctx)
      local s = Stream.fail("e1"):onError(function(c)
        return ctx.log("onError " .. H.exitStr(Exit.failCause(c)))
      end)
      return Stream.runCollect(s)
    end,
  },
  {
    "6h onStart on an empty stream; onFirst never",
    "run",
    function(ctx)
      local s = Stream.empty
        :onStart(ctx.log("onStart"))
        :onFirst(function()
          return ctx.log("onFirst")
        end)
        :onEnd(ctx.log("onEnd"))
      return ctx.returned(Stream.runCollect(s), "runCollect")
    end,
  },

  -- ctl-catch.mjs
  {
    "c1 [1,2] then fail; catchCause -> make(9)",
    function(ctx)
      return ctx.fin(failing(ctx), "failing"):catchCause(function(c)
        print(ctx, "handler cause " .. H.exitStr(Exit.failCause(c)))
        return repl(ctx, "repl", 9)
      end)
    end,
  },
  {
    "c2 map throws at 2 in chunk [1,2,3]; catchCause",
    function(ctx)
      return ctx
        .chunks({ { 0 }, { 1, 2, 3 } }, "src")
        :map(function(x)
          if x == 2 then
            error("bad")
          end
          return x
        end)
        :catchCause(function(c)
          print(ctx, "handler cause " .. H.exitStr(Exit.failCause(c)))
          return repl(ctx, "repl", 9)
        end)
    end,
  },
  {
    "c3 mapEffect fails at 2 in chunk [1,2,3]; catchCause",
    function(ctx)
      return ctx
        .chunks({ { 0 }, { 1, 2, 3 } }, "src")
        :mapEffect(function(x)
          if x == 2 then
            return Effect.fail("e2")
          end
          return Effect.succeed(x)
        end)
        :catchCause(function()
          return repl(ctx, "repl", 9)
        end)
    end,
  },
  {
    "c4 replacement fails too: not caught again",
    function(ctx)
      return ctx.fin(failing(ctx), "failing"):catchCause(function()
        return repl(ctx, "repl", 9):concat(Stream.fail("again"))
      end)
    end,
  },
  {
    "c5 Stream.catch on a Die: not caught",
    function(ctx)
      return Stream.die("defect"):catchAll(function()
        return repl(ctx, "repl", 9)
      end)
    end,
  },
  {
    "c6 catchCause on a Die: caught",
    function(ctx)
      return Stream.die("defect"):catchCause(function()
        return repl(ctx, "repl", 9)
      end)
    end,
  },
  {
    "c7 catchCause on fromEffect(Effect.interrupt)",
    function(ctx)
      return Stream.fromEffect(Effect.interrupt):catchCause(function(c)
        print(ctx, "handler cause " .. H.exitStr(Exit.failCause(c)))
        return repl(ctx, "repl", 9)
      end)
    end,
  },
  {
    "c8 Stream.catch on fromEffect(Effect.interrupt): not caught",
    function(ctx)
      return Stream.fromEffect(Effect.interrupt):catchAll(function()
        return repl(ctx, "repl", 9)
      end)
    end,
  },
  {
    "c9 natural end: catchCause handler not called",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1 } }, "src"), "src"):catchCause(function()
        return repl(ctx, "repl", 9)
      end)
    end,
  },
  {
    "c10 catchTag",
    function(ctx)
      return Stream.fail({ _tag = "A", n = 1 }):catchTag("A", function(e)
        return repl(ctx, "repl", e.n)
      end)
    end,
  },
  {
    "c11 catchTag miss",
    function(ctx)
      return ctx.fin(Stream.fail({ _tag = "B" }), "failing"):catchTag("A", function()
        return repl(ctx, "repl", 0)
      end)
    end,
  },
  {
    "c12 tapError then fail",
    function(ctx)
      return ctx.fin(failing(ctx), "failing"):tapError(function(e)
        return ctx.log("tapError " .. H.show(e))
      end)
    end,
  },
  {
    "c13 orElseSucceed",
    function(ctx)
      return ctx.fin(failing(ctx), "failing"):orElseSucceed(function()
        return 7
      end)
    end,
  },
  {
    "c14 catchCause inside, downstream failure in runForEach is not caught by the stream",
    function(ctx)
      return ctx
        .fin(ctx.chunks({ { 1 } }, "src"), "src")
        :catchCause(function()
          return repl(ctx, "repl", 9)
        end)
        :mapEffect(function()
          return Effect.fail("down")
        end)
    end,
  },
  {
    "r1 retry(exponential 100ms, upTo 3): always fails before emitting",
    function(ctx)
      return attemptSource(ctx, function()
        return "fail"
      end):retry(exp3)
    end,
  },
  {
    "r2 retry(exp, upTo 3): emits then fails, every attempt (capped by take 6)",
    function(ctx)
      return attemptSource(ctx, function()
          return "emit-fail"
        end)
        :retry(exp3)
        :take(6)
    end,
  },
  {
    "r3 retry(exp, upTo 3): fail,fail,emit-fail,fail,fail,fail,...",
    function(ctx)
      return attemptSource(ctx, function(k)
        return k == 3 and "emit-fail" or "fail"
      end):retry(exp3)
    end,
  },
  {
    "r4 retry: fail then ok",
    function(ctx)
      return attemptSource(ctx, function(k)
        return k < 3 and "fail" or "ok"
      end):retry(exp3)
    end,
  },
  {
    "r5 retry: Die is not retried",
    function(ctx)
      return attemptSource(ctx, function()
        return "die"
      end):retry(exp3)
    end,
  },
  {
    "r6 retry(Schedule.recurs(2)) no delay",
    function(ctx)
      return attemptSource(ctx, function()
        return "fail"
      end):retry(Schedule.recurs(2))
    end,
  },
  {
    "r7 retry with CurrentMetadata visible to the stream",
    function(ctx)
      return Stream.fromEffect(Effect.gen(function(run)
        local meta = run(Schedule.CurrentMetadata)
        run(ctx.log("meta attempt=" .. meta.attempt .. " elapsed=" .. meta.elapsed))
        return run(Effect.fail("x"))
      end)):retry(Schedule.recurs(2))
    end,
  },
  {
    "o1 orElseIfEmpty on empty",
    function(ctx)
      return ctx.fin(ctx.chunks({}, "src"), "src"):orElseIfEmpty(function()
        return repl(ctx, "alt", 5)
      end)
    end,
  },
  {
    "o2 orElseIfEmpty on non-empty",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1 } }, "src"), "src"):orElseIfEmpty(function()
        return repl(ctx, "alt", 5)
      end)
    end,
  },
  {
    "o3 orElseIfEmpty on failing (no elements)",
    function(ctx)
      return ctx.fin(Stream.fail("x"), "src"):orElseIfEmpty(function()
        return repl(ctx, "alt", 5)
      end)
    end,
  },
  {
    "c15 unwrap(acquireRelease) failing inside catchCause: handler vs release vs replacement",
    function(ctx)
      local s =
        Stream.unwrap(Effect.as(acq(ctx, 1), ctx.timed({ { 0, { 1 } }, { 0, "fail", "boom" } })))
      return s:catchCause(function()
        print(ctx, "handler called (builds replacement)")
        return repl(ctx, "repl", 9)
      end)
    end,
  },
  {
    "c16 orElseIfEmpty: unwrap(acquireRelease) empty source released before alt starts",
    function(ctx)
      return Stream.unwrap(Effect.as(acq(ctx, 1), Stream.empty)):orElseIfEmpty(function()
        print(ctx, "orElse called")
        return repl(ctx, "alt", 5)
      end)
    end,
  },
  {
    "c17 catchCause, consuming fiber interrupted at 500 while the source waits for t=1000",
    function(ctx)
      local s = ctx.fin(ctx.timed({ { 0, { 1 } }, { 1000, { 2 } } }, "src"), "src")
      return s:catchCause(function(c)
        print(ctx, "handler called with " .. H.exitStr(Exit.failCause(c)))
        return repl(ctx, "repl", 9)
      end),
        { adjust = 500 }
    end,
  },
  {
    "r8 retry(exp 100ms upTo 3), interrupted at 50 during the first retry sleep",
    function(ctx)
      return attemptSource(ctx, function()
        return "fail"
      end):retry(exp3),
        { adjust = 50 }
    end,
  },

  -- m12-combine.mjs: sequencing
  {
    "flatMap sequential",
    function(ctx)
      return src(ctx):flatMap(inner(ctx))
    end,
  },
  {
    "flatMap stopped by take(3)",
    function(ctx)
      return src(ctx):flatMap(inner(ctx)):take(3)
    end,
  },
  {
    "flatMap inner fails",
    function(ctx)
      local f = inner(ctx)
      return src(ctx):flatMap(function(a)
        if a == 2 then
          return Stream.fail("in2")
        end
        return f(a)
      end)
    end,
  },
  {
    "flatten",
    function()
      return Stream.make(Stream.make(1, 2), Stream.empty, Stream.make(3)):flatten()
    end,
  },
  {
    "flattenArray",
    function()
      return Stream.make({ 1, 2 }, { 3 }, { 4, 5, 6 }):flattenArray()
    end,
  },
  {
    "flattenIterable",
    function()
      return Stream.make({ 1, 2 }, { 3 }):flattenIterable()
    end,
  },
  {
    "prepend",
    function(ctx)
      return src(ctx):prepend({ 7, 8 })
    end,
  },
  {
    "concat finalizers",
    function(ctx)
      return ctx.fin(src(ctx), "first"):concat(ctx.fin(Stream.make(9), "second"))
    end,
  },
  {
    "concat failing first",
    function(ctx)
      return ctx.fin(failing(ctx), "first"):concat(ctx.fin(Stream.make(9), "second"))
    end,
  },
  {
    "concat nested",
    function()
      return Stream.make(1):concat(Stream.make(2)):concat(Stream.make(3):concat(Stream.make(4)))
    end,
  },
  {
    "concat recursive suspend",
    function()
      local ones
      ones = Stream.make(1):concat(Stream.suspend(function()
        return ones
      end))
      return ones:take(5)
    end,
  },

  -- errors
  {
    "catchIf hit",
    function(ctx)
      return failing(ctx):catchIf(function(e)
        return e == "boom"
      end, function(e)
        return Stream.make("caught " .. e)
      end)
    end,
  },
  {
    "catchIf miss",
    function(ctx)
      return ctx.fin(failing(ctx), "failing"):catchIf(function(e)
        return e == "x"
      end, function()
        return Stream.make("no")
      end)
    end,
  },
  {
    "catchIf orElse",
    function(ctx)
      return failing(ctx):catchIf(function(e)
        return e == "x"
      end, function()
        return Stream.make("no")
      end, function(e)
        return Stream.make("else " .. e)
      end)
    end,
  },
  {
    "catchTags",
    function()
      return Stream.fail({ _tag = "B", n = 2 }):catchTags({
        A = function()
          return Stream.make("a")
        end,
        B = function(e)
          return Stream.make("b" .. e.n)
        end,
      })
    end,
  },
  {
    "catchTags miss",
    function()
      return Stream.fail({ _tag = "C" }):catchTags({
        A = function()
          return Stream.make("a")
        end,
      })
    end,
  },
  {
    "catchTag list",
    function()
      return Stream.fail({ _tag = "B" }):catchTag({ "A", "B" }, function(e)
        return Stream.make(e._tag)
      end)
    end,
  },
  {
    "catchDefect",
    function()
      return Stream.die("dd"):catchDefect(function(d)
        return Stream.make("defect " .. d)
      end)
    end,
  },
  {
    "catchDefect on a failure",
    function()
      return Stream.fail("f"):catchDefect(function(d)
        return Stream.make("defect " .. d)
      end)
    end,
  },
  {
    "orElseSucceed defect",
    function()
      return Stream.die("dd"):orElseSucceed(function()
        return 7
      end)
    end,
  },
  {
    "ignore",
    function(ctx)
      return failing(ctx):ignore()
    end,
  },
  {
    "ignore defect",
    function()
      return Stream.die("dd"):ignore()
    end,
  },
  {
    "ignoreCause defect",
    function(ctx)
      return ctx.timed({ { 0, { 1 } }, { 0, "die", "dd" } }, "src"):ignoreCause()
    end,
  },
  {
    "orDie",
    function(ctx)
      return failing(ctx):orDie()
    end,
  },
  {
    "tapCause",
    function(ctx)
      return ctx.fin(failing(ctx), "failing"):tapCause(function(c)
        return ctx.log("tapCause " .. H.exitStr(Exit.failCause(c)))
      end)
    end,
  },
  {
    "tapCause fails",
    function(ctx)
      return failing(ctx):tapCause(function()
        return Effect.fail("tc")
      end)
    end,
  },
  {
    "mapError",
    function(ctx)
      return failing(ctx):mapError(function(e)
        return e .. "!"
      end)
    end,
  },
  {
    "mapError keeps a defect",
    function()
      return Stream.die("dd"):mapError(function(e)
        return e .. "!"
      end)
    end,
  },
  {
    "tapError",
    function(ctx)
      return ctx.fin(failing(ctx), "failing"):tapError(function(e)
        return ctx.log("tapError " .. e)
      end)
    end,
  },
  {
    "tapError on a defect",
    function(ctx)
      return Stream.die("dd"):tapError(function(e)
        return ctx.log("tapError " .. e)
      end)
    end,
  },
  {
    "catchAll keeps output",
    function(ctx)
      return failing(ctx):catchAll(function(e)
        return Stream.make("after " .. e)
      end)
    end,
  },

  -- services and spans
  {
    "provideService build and pulls",
    function()
      local built = Stream.unwrap(Effect.map(Effect.service(Svc), function(s)
        return Stream.make("build " .. s):concat(readSvc)
      end))
      return built:provideService(Svc, "v")
    end,
  },
  {
    "provideServiceEffect once per run",
    function(ctx)
      return readSvc:concat(readSvc):provideServiceEffect(Svc, Effect.as(ctx.log("make svc"), "w"))
    end,
  },
  {
    "provideContext",
    function()
      return readSvc:provideContext(Context.make(Svc, "c"))
    end,
  },
  {
    "updateService",
    function()
      return readSvc
        :updateService(Svc, function(s)
          return s .. "+"
        end)
        :provideService(Svc, "u")
    end,
  },
  {
    "updateContext",
    function()
      return readSvc:updateContext(function(context)
        return Context.add(context, Svc, "uc")
      end)
    end,
  },
  {
    "provide layer",
    function(ctx)
      return readSvc:provide(Layer.effect(Svc, Effect.as(ctx.log("build layer"), "layer")))
    end,
  },
  {
    "provide layer released with the run",
    function(ctx)
      local resource = Effect.acquireRelease(Effect.as(ctx.log("acquire"), "L"), function()
        return ctx.log("release")
      end)
      return readSvc:provide(Layer.effect(Svc, resource))
    end,
  },
  {
    "provide context",
    function()
      return readSvc:provide(Context.make(Svc, "ctx"))
    end,
  },
  {
    "withSpan",
    function()
      local name = Stream.fromEffect(Effect.map(Effect.currentSpan, function(span)
        return span.name
      end))
      return name:withSpan("s1")
    end,
  },
}

describe("Sequencing, errors and resources (§103)", function()
  for _, case in ipairs(cases) do
    local name = case[1]
    local kind = case[3] and case[2] or "emits"
    local make = case[3] or case[2]
    it(name, function()
      local ctx = H.case()
      local value, opts = make(ctx)
      local lines
      if kind == "run" then
        lines = ctx.run(value, opts)
      else
        lines = ctx.emits(value, opts)
      end
      assert.are.same(expected[name], lines)
    end)
  end

  it("a span made by withSpan ends with the stream's exit", function()
    local spans = {}
    local tracer = leffect.Tracer.make({
      span = function(options)
        local span = leffect.Tracer.NativeSpan(options)
        spans[#spans + 1] = span
        return span
      end,
    })
    local s = Stream.make(1, 2):withSpan("outer")
    local exit = H.exit(Effect.withTracer(Stream.runDrain(s), tracer))
    assert.are.equal("Success(nil)", H.exitStr(exit))
    assert.are.equal(1, #spans)
    assert.are.equal("outer", spans[1].name)
    assert.are.equal("Ended", spans[1].status._tag)
    assert.are.equal("Success(nil)", H.exitStr(spans[1].status.exit))
  end)

  it("retry takes a function that returns the schedule", function()
    local attempts = 0
    local s = Stream.suspend(function()
      attempts = attempts + 1
      return Stream.fail("e" .. attempts)
    end):retry(function(identity)
      return identity(Schedule.recurs(2))
    end)
    assert.are.equal('Failure[Fail("e3")]', H.exitStr(H.exit(Stream.runDrain(s))))
    assert.are.equal(3, attempts)
  end)

  it("concat of many streams doesn't overflow either stack", function()
    local s = Stream.empty
    for i = 1, 5000 do
      s = s:concat(Stream.make(i))
    end
    assert.are.equal(5000, Effect.runSync(Stream.runCount(s)))
    local ones
    ones = Stream.make(1):concat(Stream.suspend(function()
      return ones
    end))
    assert.are.equal(20000, Effect.runSync(Stream.runCount(ones:take(20000))))
  end)

  it("operators check their arguments", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.retry(Stream.empty, 1)
    end, "Stream.retry: expected a Schedule, got 1")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.provideService(Stream.empty, "k", 1)
    end, "Stream.provideService: expected a Context key, got k")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.provide(Stream.empty, 1)
    end, "Stream.provide: expected a Layer or a Context, got 1")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.withSpan(Stream.empty, 1)
    end, "Stream.withSpan: the name must be a string, got number")
  end)
end)

expected = {
  ["3c ensuring(A) |> take(2) |> concat(fromEffect(log B))"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 A",
    "t=0 B",
    "t=0 runCollect returned [1,2,99]",
    "t=0 end Success([1,2,99])",
  },
  ["4d scoped(fromEffect(acqRel)) |> concat(fromEffect(log next))"] = {
    "t=0 acquire 1",
    "t=0 release 1 Success(nil)",
    "t=0 next",
    "t=0 runCollect returned [1,2]",
    "t=0 end Success([1,2])",
  },
  ["6a onStart/onFirst/onEnd on [1,2],[3]"] = {
    "t=0 onStart",
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 onFirst 1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 onEnd",
    "t=0 runCollect returned [1,2,3]",
    "t=0 end Success([1,2,3])",
  },
  ["6b onEnd above take(2) on exactly [1,2]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 runCollect returned [1,2]",
    "t=0 end Success([1,2])",
  },
  ["6c onEnd fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 above exit Failure[Fail("endfail")]',
    't=0 end Failure[Fail("endfail")]',
  },
  ["6d onStart fails"] = {
    't=0 above exit Failure[Fail("startfail")]',
    't=0 end Failure[Fail("startfail")]',
  },
  ["6e onFirst fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 above exit Failure[Fail("firstfail")]',
    't=0 end Failure[Fail("firstfail")]',
  },
  ["6f onError on success: not called"] = {
    "t=0 runCollect returned [1]",
    "t=0 end Success([1])",
  },
  ["6g onError on failure"] = {
    't=0 onError Failure[Fail("e1")]',
    't=0 end Failure[Fail("e1")]',
  },
  ["6h onStart on an empty stream; onFirst never"] = {
    "t=0 onStart",
    "t=0 onEnd",
    "t=0 runCollect returned []",
    "t=0 end Success([])",
  },
  ["c1 [1,2] then fail; catchCause -> make(9)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 failing exit Failure[Fail("boom")]',
    'handler cause Failure[Fail("boom")]',
    "t=0 repl start",
    "t=0 emit [9]",
    "t=0 repl exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c2 map throws at 2 in chunk [1,2,3]; catchCause"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [0]",
    "t=0 src pull#2",
    'handler cause Failure[Die("bad")]',
    "t=0 repl start",
    "t=0 emit [9]",
    "t=0 repl exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c3 mapEffect fails at 2 in chunk [1,2,3]; catchCause"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [0]",
    "t=0 src pull#2",
    "t=0 emit [1]",
    "t=0 repl start",
    "t=0 emit [9]",
    "t=0 repl exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c4 replacement fails too: not caught again"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 failing exit Failure[Fail("boom")]',
    "t=0 repl start",
    "t=0 emit [9]",
    "t=0 repl exit Success(nil)",
    't=0 end Failure[Fail("again")]',
  },
  ["c5 Stream.catch on a Die: not caught"] = {
    't=0 end Failure[Die("defect")]',
  },
  ["c6 catchCause on a Die: caught"] = {
    "t=0 repl start",
    "t=0 emit [9]",
    "t=0 repl exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c7 catchCause on fromEffect(Effect.interrupt)"] = {
    "handler cause Failure[Interrupt]",
    "t=0 repl start",
    "t=0 emit [9]",
    "t=0 repl exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c8 Stream.catch on fromEffect(Effect.interrupt): not caught"] = {
    "t=0 end Failure[Interrupt]",
  },
  ["c9 natural end: catchCause handler not called"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c10 catchTag"] = {
    "t=0 repl start",
    "t=0 emit [1]",
    "t=0 repl exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c11 catchTag miss"] = {
    't=0 failing exit Failure[Fail({"_tag":"B"})]',
    't=0 end Failure[Fail({"_tag":"B"})]',
  },
  ["c12 tapError then fail"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 failing exit Failure[Fail("boom")]',
    't=0 tapError "boom"',
    't=0 end Failure[Fail("boom")]',
  },
  ["c13 orElseSucceed"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 failing exit Failure[Fail("boom")]',
    "t=0 emit [7]",
    "t=0 end Success(nil)",
  },
  ["c14 catchCause inside, downstream failure in runForEach is not caught by the stream"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 src exit Failure[Fail("down")]',
    't=0 end Failure[Fail("down")]',
  },
  ["r1 retry(exponential 100ms, upTo 3): always fails before emitting"] = {
    "t=0 onStart (outer)",
    "attempt 1 (fail)",
    't=0 attempt1 exit Failure[Fail("e1")]',
    "t=100 onStart (outer)",
    "attempt 2 (fail)",
    't=100 attempt2 exit Failure[Fail("e2")]',
    "t=300 onStart (outer)",
    "attempt 3 (fail)",
    't=300 attempt3 exit Failure[Fail("e3")]',
    "t=700 onStart (outer)",
    "attempt 4 (fail)",
    't=700 attempt4 exit Failure[Fail("e4")]',
    't=700 end Failure[Fail("e4")]',
  },
  ["r2 retry(exp, upTo 3): emits then fails, every attempt (capped by take 6)"] = {
    "t=0 onStart (outer)",
    "attempt 1 (emit-fail)",
    "t=0 emit [1]",
    't=0 attempt1 exit Failure[Fail("e1")]',
    "t=100 onStart (outer)",
    "attempt 2 (emit-fail)",
    "t=100 emit [2]",
    't=100 attempt2 exit Failure[Fail("e2")]',
    "t=200 onStart (outer)",
    "attempt 3 (emit-fail)",
    "t=200 emit [3]",
    't=200 attempt3 exit Failure[Fail("e3")]',
    "t=300 onStart (outer)",
    "attempt 4 (emit-fail)",
    "t=300 emit [4]",
    't=300 attempt4 exit Failure[Fail("e4")]',
    "t=400 onStart (outer)",
    "attempt 5 (emit-fail)",
    "t=400 emit [5]",
    't=400 attempt5 exit Failure[Fail("e5")]',
    "t=500 onStart (outer)",
    "attempt 6 (emit-fail)",
    "t=500 emit [6]",
    "t=500 attempt6 exit Success(nil)",
    "t=500 end Success(nil)",
  },
  ["r3 retry(exp, upTo 3): fail,fail,emit-fail,fail,fail,fail,..."] = {
    "t=0 onStart (outer)",
    "attempt 1 (fail)",
    't=0 attempt1 exit Failure[Fail("e1")]',
    "t=100 onStart (outer)",
    "attempt 2 (fail)",
    't=100 attempt2 exit Failure[Fail("e2")]',
    "t=300 onStart (outer)",
    "attempt 3 (emit-fail)",
    "t=300 emit [3]",
    't=300 attempt3 exit Failure[Fail("e3")]',
    "t=400 onStart (outer)",
    "attempt 4 (fail)",
    't=400 attempt4 exit Failure[Fail("e4")]',
    "t=600 onStart (outer)",
    "attempt 5 (fail)",
    't=600 attempt5 exit Failure[Fail("e5")]',
    "t=1000 onStart (outer)",
    "attempt 6 (fail)",
    't=1000 attempt6 exit Failure[Fail("e6")]',
    't=1000 end Failure[Fail("e6")]',
  },
  ["r4 retry: fail then ok"] = {
    "t=0 onStart (outer)",
    "attempt 1 (fail)",
    't=0 attempt1 exit Failure[Fail("e1")]',
    "t=100 onStart (outer)",
    "attempt 2 (fail)",
    't=100 attempt2 exit Failure[Fail("e2")]',
    "t=300 onStart (outer)",
    "attempt 3 (ok)",
    "t=300 emit [3]",
    "t=300 attempt3 exit Success(nil)",
    "t=300 end Success(nil)",
  },
  ["r5 retry: Die is not retried"] = {
    "t=0 onStart (outer)",
    "attempt 1 (die)",
    't=0 attempt1 exit Failure[Die("d1")]',
    't=0 end Failure[Die("d1")]',
  },
  ["r6 retry(Schedule.recurs(2)) no delay"] = {
    "t=0 onStart (outer)",
    "attempt 1 (fail)",
    't=0 attempt1 exit Failure[Fail("e1")]',
    "t=0 onStart (outer)",
    "attempt 2 (fail)",
    't=0 attempt2 exit Failure[Fail("e2")]',
    "t=0 onStart (outer)",
    "attempt 3 (fail)",
    't=0 attempt3 exit Failure[Fail("e3")]',
    't=0 end Failure[Fail("e3")]',
  },
  ["r7 retry with CurrentMetadata visible to the stream"] = {
    "t=0 meta attempt=0 elapsed=0",
    "t=0 meta attempt=1 elapsed=0",
    "t=0 meta attempt=2 elapsed=0",
    't=0 end Failure[Fail("x")]',
  },
  ["o1 orElseIfEmpty on empty"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src exit Success(nil)",
    "t=0 alt start",
    "t=0 emit [5]",
    "t=0 alt exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["o2 orElseIfEmpty on non-empty"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["o3 orElseIfEmpty on failing (no elements)"] = {
    't=0 src exit Failure[Fail("x")]',
    't=0 end Failure[Fail("x")]',
  },
  ["c15 unwrap(acquireRelease) failing inside catchCause: handler vs release vs replacement"] = {
    "t=0 acquire 1",
    "t=0 emit [1]",
    "handler called (builds replacement)",
    't=0 release 1 Failure[Fail("boom")]',
    "t=0 repl start",
    "t=0 emit [9]",
    "t=0 repl exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c16 orElseIfEmpty: unwrap(acquireRelease) empty source released before alt starts"] = {
    "t=0 acquire 1",
    "orElse called",
    "t=0 release 1 Success(nil)",
    "t=0 alt start",
    "t=0 emit [5]",
    "t=0 alt exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["c17 catchCause, consuming fiber interrupted at 500 while the source waits for t=1000"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=500 still running; interrupting",
    "t=500 src exit Failure[Interrupt]",
    "t=500 end Failure[Interrupt]",
    "t=500 exit after interrupt Failure[Interrupt]",
  },
  ["r8 retry(exp 100ms upTo 3), interrupted at 50 during the first retry sleep"] = {
    "t=0 onStart (outer)",
    "attempt 1 (fail)",
    't=0 attempt1 exit Failure[Fail("e1")]',
    "t=50 still running; interrupting",
    "t=50 end Failure[Interrupt]",
    "t=50 exit after interrupt Failure[Interrupt]",
  },
  ["flatMap sequential"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,10]",
    "t=0 inner 1 exit Success(nil)",
    "t=0 emit [2,20]",
    "t=0 inner 2 exit Success(nil)",
    "t=0 src pull#2",
    "t=0 emit [3,30]",
    "t=0 inner 3 exit Success(nil)",
    "t=0 emit [4,40]",
    "t=0 inner 4 exit Success(nil)",
    "t=0 emit [5,50]",
    "t=0 inner 5 exit Success(nil)",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["flatMap stopped by take(3)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,10]",
    "t=0 inner 1 exit Success(nil)",
    "t=0 emit [2]",
    "t=0 inner 2 exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["flatMap inner fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,10]",
    "t=0 inner 1 exit Success(nil)",
    't=0 end Failure[Fail("in2")]',
  },
  ["flatten"] = {
    "t=0 emit [1,2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["flattenArray"] = {
    "t=0 emit [1,2]",
    "t=0 emit [3]",
    "t=0 emit [4,5,6]",
    "t=0 end Success(nil)",
  },
  ["flattenIterable"] = {
    "t=0 emit [1,2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["prepend"] = {
    "t=0 emit [7,8]",
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["concat finalizers"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 first exit Success(nil)",
    "t=0 emit [9]",
    "t=0 second exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["concat failing first"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 first exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["concat nested"] = {
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 emit [3]",
    "t=0 emit [4]",
    "t=0 end Success(nil)",
  },
  ["concat recursive suspend"] = {
    "t=0 emit [1]",
    "t=0 emit [1]",
    "t=0 emit [1]",
    "t=0 emit [1]",
    "t=0 emit [1]",
    "t=0 end Success(nil)",
  },
  ["catchIf hit"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 emit ["caught boom"]',
    "t=0 end Success(nil)",
  },
  ["catchIf miss"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 failing exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["catchIf orElse"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 emit ["else boom"]',
    "t=0 end Success(nil)",
  },
  ["catchTags"] = {
    't=0 emit ["b2"]',
    "t=0 end Success(nil)",
  },
  ["catchTags miss"] = {
    't=0 end Failure[Fail({"_tag":"C"})]',
  },
  ["catchTag list"] = {
    't=0 emit ["B"]',
    "t=0 end Success(nil)",
  },
  ["catchDefect"] = {
    't=0 emit ["defect dd"]',
    "t=0 end Success(nil)",
  },
  ["catchDefect on a failure"] = {
    't=0 end Failure[Fail("f")]',
  },
  ["orElseSucceed defect"] = {
    't=0 end Failure[Die("dd")]',
  },
  ["ignore"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 end Success(nil)",
  },
  ["ignore defect"] = {
    't=0 end Failure[Die("dd")]',
  },
  ["ignoreCause defect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 end Success(nil)",
  },
  ["orDie"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 end Failure[Die("boom")]',
  },
  ["tapCause"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 failing exit Failure[Fail("boom")]',
    't=0 tapCause Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["tapCause fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 end Failure[Fail("tc")]',
  },
  ["mapError"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 end Failure[Fail("boom!")]',
  },
  ["mapError keeps a defect"] = {
    't=0 end Failure[Die("dd")]',
  },
  ["tapError"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 failing exit Failure[Fail("boom")]',
    "t=0 tapError boom",
    't=0 end Failure[Fail("boom")]',
  },
  ["tapError on a defect"] = {
    't=0 end Failure[Die("dd")]',
  },
  ["catchAll keeps output"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 emit ["after boom"]',
    "t=0 end Success(nil)",
  },
  ["provideService build and pulls"] = {
    't=0 emit ["build v"]',
    't=0 emit ["v"]',
    "t=0 end Success(nil)",
  },
  ["provideServiceEffect once per run"] = {
    "t=0 make svc",
    't=0 emit ["w"]',
    't=0 emit ["w"]',
    "t=0 end Success(nil)",
  },
  ["provideContext"] = {
    't=0 emit ["c"]',
    "t=0 end Success(nil)",
  },
  ["updateService"] = {
    't=0 emit ["u+"]',
    "t=0 end Success(nil)",
  },
  ["updateContext"] = {
    't=0 emit ["uc"]',
    "t=0 end Success(nil)",
  },
  ["provide layer"] = {
    "t=0 build layer",
    't=0 emit ["layer"]',
    "t=0 end Success(nil)",
  },
  ["provide layer released with the run"] = {
    "t=0 acquire",
    't=0 emit ["L"]',
    "t=0 release",
    "t=0 end Success(nil)",
  },
  ["provide context"] = {
    't=0 emit ["ctx"]',
    "t=0 end Success(nil)",
  },
  ["withSpan"] = {
    't=0 emit ["s1"]',
    "t=0 end Success(nil)",
  },
}
