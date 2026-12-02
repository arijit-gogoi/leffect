-- Concurrency (specifications/103-combining.md §104). Ground truth:
-- m12-conc.mjs under effect@4.1.5; its log is the `expected` table at the
-- end, in the format of spec/stream_helpers.lua. Leffect's forks start on
-- the next tick and its wakeups are scheduled (decision 163), so where a case
-- is marked "contract", only its emits, its end and the lines it names are
-- compared: the values, their order within each source, the chunks, the
-- times and the ends, not the interleaving of sources at one instant.

local leffect = require("leffect")
local Effect = leffect.Effect
local PubSub = leffect.PubSub
local Queue = leffect.Queue
local Stream = leffect.Stream
local H = require("spec.stream_helpers")

local expected

local durations = { 300, 100, 200, 50, 100, 10 }

local function timedEffect(a)
  return Effect.as(Effect.sleep(durations[a]), a)
end

-- Emits each of `xs` as a singleton, the k-th at `ms * k`.
local function every(ctx, ms, xs, name)
  local spec = {}
  for i, x in ipairs(xs) do
    spec[i] = { ms * i, { x } }
  end
  return ctx.timed(spec, name)
end

local function inner(ctx)
  return function(a)
    return ctx.fin(every(ctx, 100, { a, a * 10 }), "I" .. a)
  end
end

local function slowConsumer(ctx, s)
  return Stream.runForEachArray(s, function(c)
    return Effect.flatMap(ctx.log("got " .. H.show(c)), function()
      return Effect.sleep(100)
    end)
  end)
end

local function src30(ctx)
  local spec = {}
  for x = 1, 9 do
    spec[x] = { 30 * x, { x } }
  end
  spec[10] = { 300, "end" }
  return ctx.timed(spec)
end

-- The lines of a log that a "contract" case compares: emits, gots, the end,
-- and the lines matching `keep`.
local function contract(lines, keep)
  local out = {}
  for _, line in ipairs(lines) do
    local body = line:match("^t=%d+ (.*)$") or line
    local kept = body:match("^emit ") or body:match("^got ") or body:match("^end ")
    if not kept and keep then
      for _, pattern in ipairs(keep) do
        if body:match(pattern) then
          kept = true
          break
        end
      end
    end
    if kept then
      out[#out + 1] = line
    end
  end
  return out
end

-- name -> { mode, function(ctx) returning the stream to run with `emits`, or
-- for "run" cases the effect }. mode: "exact", "contract" (with patterns), or
-- "run" (an exact effect log).
local cases = {
  -- mapEffect (§104.2)
  {
    "mapEffect c3 ordered",
    "exact",
    function()
      return Stream.make(1, 2, 3, 4, 5, 6):mapEffect(timedEffect, { concurrency = 3 })
    end,
  },
  {
    "mapEffect c3 unordered",
    "exact",
    function()
      return Stream.make(1, 2, 3, 4, 5, 6)
        :mapEffect(timedEffect, { concurrency = 3, unordered = true })
    end,
  },
  {
    "mapEffect c2 ordered",
    "exact",
    function()
      return Stream.make(1, 2, 3, 4):mapEffect(timedEffect, { concurrency = 2 })
    end,
  },
  {
    "mapEffect c3 ordered, 2 fails at 50",
    "exact",
    function()
      return Stream.make(1, 2, 3):mapEffect(function(a)
        if a == 2 then
          return Effect.delay(Effect.fail("e2"), 50)
        end
        return Effect.as(Effect.sleep(a == 1 and 300 or 100), a)
      end, { concurrency = 3 })
    end,
  },
  {
    "mapEffect c3 unordered, 2 fails at 50",
    "exact",
    function()
      return Stream.make(1, 2, 3):mapEffect(function(a)
        if a == 2 then
          return Effect.delay(Effect.fail("e2"), 50)
        end
        return Effect.as(Effect.sleep(a == 1 and 300 or 100), a)
      end, { concurrency = 3, unordered = true })
    end,
  },
  {
    "mapEffect c3 ordered, upstream fails after 3",
    "exact",
    function(ctx)
      return ctx.timed({ { 0, { 1, 2, 3 } }, { 0, "fail", "up" } }):mapEffect(function(a)
        return Effect.as(Effect.sleep(100 * a), a)
      end, { concurrency = 3 })
    end,
  },
  {
    "mapEffect c3 unordered, upstream fails after 3",
    "exact",
    function(ctx)
      return ctx.timed({ { 0, { 1, 2, 3 } }, { 0, "fail", "up" } }):mapEffect(function(a)
        return Effect.as(Effect.sleep(100 * (4 - a)), a)
      end, { concurrency = 3, unordered = true })
    end,
  },
  {
    "mapEffect unbounded index",
    "exact",
    function()
      -- v4 counts from 0: "a0", "b1", "c2".
      return Stream.make("a", "b", "c"):mapEffect(function(a, i)
        return Effect.as(Effect.sleep(10), a .. (i - 1))
      end, { concurrency = "unbounded" })
    end,
  },
  {
    "tap c2",
    "exact",
    function()
      return Stream.make(1, 2, 3):tap(function(a)
        return Effect.sleep(100 * (4 - a))
      end, { concurrency = 2 })
    end,
  },

  -- merge (§104.3)
  {
    "merge 100/150",
    "exact",
    function(ctx)
      return Stream.merge(every(ctx, 100, { 1, 2, 3 }), every(ctx, 150, { 10, 20, 30 }))
    end,
  },
  {
    "merge haltStrategy left",
    "exact",
    function(ctx)
      return Stream.merge(
        ctx.fin(every(ctx, 100, { 1, 2 }), "L"),
        ctx.fin(every(ctx, 150, { 10, 20, 30 }), "R"),
        {
          haltStrategy = "left",
        }
      )
    end,
  },
  {
    "merge haltStrategy right",
    "exact",
    function(ctx)
      return Stream.merge(
        ctx.fin(every(ctx, 100, { 1, 2 }), "L"),
        ctx.fin(every(ctx, 150, { 10, 20, 30 }), "R"),
        {
          haltStrategy = "right",
        }
      )
    end,
  },
  {
    "merge haltStrategy either",
    "exact",
    function(ctx)
      return Stream.merge(
        ctx.fin(every(ctx, 100, { 1, 2 }), "L"),
        ctx.fin(every(ctx, 150, { 10, 20, 30 }), "R"),
        {
          haltStrategy = "either",
        }
      )
    end,
  },
  {
    "merge haltStrategy both",
    "exact",
    function(ctx)
      return Stream.merge(
        ctx.fin(every(ctx, 100, { 1, 2 }), "L"),
        ctx.fin(every(ctx, 150, { 10, 20, 30 }), "R")
      )
    end,
  },
  {
    "merge left fails",
    "exact",
    function(ctx)
      local left = ctx.fin(ctx.timed({ { 100, { 1 } }, { 200, "fail", "lf" } }), "L")
      return Stream.merge(left, ctx.fin(every(ctx, 150, { 10, 20, 30 }), "R"))
    end,
  },
  {
    "merge side finalizer fails",
    "exact",
    function(ctx)
      return Stream.merge(
        every(ctx, 100, { 1 }):ensuring(Effect.die("fin")),
        every(ctx, 150, { 10, 20 })
      )
    end,
  },
  {
    "merge stopped by take(2)",
    "exact",
    function(ctx)
      local merged = Stream.merge(
        ctx.fin(every(ctx, 100, { 1, 2, 3 }), "L"),
        ctx.fin(every(ctx, 150, { 10, 20, 30 }), "R")
      )
      return merged:take(2)
    end,
  },
  {
    "mergeLeft",
    "exact",
    function(ctx)
      return Stream.mergeLeft(
        ctx.fin(every(ctx, 100, { 1, 2 }), "L"),
        ctx.fin(every(ctx, 60, { 10, 20, 30 }), "R")
      )
    end,
  },
  {
    "mergeRight",
    "exact",
    function(ctx)
      return Stream.mergeRight(
        ctx.fin(every(ctx, 100, { 1, 2 }), "L"),
        ctx.fin(every(ctx, 60, { 10, 20, 30 }), "R")
      )
    end,
  },
  {
    "merge keeps chunks",
    "exact",
    function(ctx)
      return Stream.merge(
        ctx.timed({ { 100, { 1, 2 } }, { 200, { 3, 4 } } }),
        ctx.timed({ { 150, { 10, 20, 30 } } })
      )
    end,
  },

  -- flatMap with concurrency, mergeAll, switchMap (§104.4)
  {
    "flatMap c2",
    "contract",
    function(ctx)
      return ctx.chunks({ { 1, 2 }, { 3 } }, "outer"):flatMap(inner(ctx), { concurrency = 2 })
    end,
    { "exit" },
  },
  {
    "flatMap c2, inner fails",
    "exact",
    function(ctx)
      local f = inner(ctx)
      return Stream.make(1, 2, 3):flatMap(function(a)
        if a == 2 then
          return ctx.fin(ctx.timed({ { 50, "fail", "i2" } }), "I2")
        end
        return f(a)
      end, { concurrency = 2 })
    end,
  },
  {
    "flatMap c2, stopped by take(3)",
    "exact",
    function(ctx)
      return Stream.make(1, 2, 3):flatMap(inner(ctx), { concurrency = 2 }):take(3)
    end,
  },
  {
    "flatMap c2, inner finalizer fails",
    "exact",
    function(ctx)
      local f = inner(ctx)
      return Stream.make(1, 2):flatMap(function(a)
        if a == 1 then
          return every(ctx, 100, { 1 }):ensuring(Effect.die("ifin"))
        end
        return f(a)
      end, { concurrency = 2 })
    end,
  },
  {
    "flatMap unbounded keeps inner chunks",
    "exact",
    function(ctx)
      return Stream.make(1, 2):flatMap(function(a)
        return ctx.timed({ { 100 * a, { a, a } }, { 100 * a + 50, { a * 10 } } })
      end, { concurrency = "unbounded" })
    end,
  },
  {
    "mergeAll c2",
    "contract",
    function(ctx)
      return Stream.mergeAll({
        ctx.fin(every(ctx, 100, { 1, 2 }), "A"),
        ctx.fin(every(ctx, 150, { 10, 20 }), "B"),
        ctx.fin(every(ctx, 50, { 100 }), "C"),
      }, { concurrency = 2 })
    end,
    { "exit" },
  },
  {
    "flatten c2",
    "exact",
    function(ctx)
      return Stream.make(every(ctx, 100, { 1, 2 }), every(ctx, 150, { 10, 20 }))
        :flatten({ concurrency = 2 })
    end,
  },
  {
    "switchMap on make(1,2,3)",
    "exact",
    function(ctx)
      return Stream.make(1, 2, 3):switchMap(inner(ctx))
    end,
  },
  {
    "switchMap timed outer",
    "contract",
    function(ctx)
      return every(ctx, 150, { 1, 2, 3 }):switchMap(inner(ctx))
    end,
    { "exit" },
  },
  {
    "switchMap c2 timed outer",
    "contract",
    function(ctx)
      return every(ctx, 150, { 1, 2, 3 }):switchMap(inner(ctx), { concurrency = 2 })
    end,
    { "exit" },
  },

  -- buffer (§104.5)
  {
    "buffer sliding 2",
    "run",
    function(ctx)
      return slowConsumer(ctx, src30(ctx):buffer({ capacity = 2, strategy = "sliding" }))
    end,
  },
  {
    "buffer dropping 2",
    "run",
    function(ctx)
      return slowConsumer(ctx, src30(ctx):buffer({ capacity = 2, strategy = "dropping" }))
    end,
  },
  {
    "buffer suspend 2",
    "run",
    function(ctx)
      return slowConsumer(ctx, src30(ctx):buffer({ capacity = 2 }))
    end,
  },
  {
    "bufferArray suspend 2",
    "run",
    function(ctx)
      local s = ctx.timed({ { 30, { 1, 2 } }, { 60, { 3 } }, { 90, { 4, 5 } }, { 120, "end" } })
      return slowConsumer(ctx, s:bufferArray({ capacity = 2 }))
    end,
  },
  {
    "buffer unbounded",
    "run",
    function(ctx)
      return slowConsumer(ctx, src30(ctx):buffer({ capacity = "unbounded" }))
    end,
  },
  {
    "buffer then failure",
    "exact",
    function(ctx)
      return ctx
        .timed({ { 0, { 1, 2 } }, { 10, { 3 } }, { 20, "fail", "bf" } })
        :buffer({ capacity = 8 })
    end,
  },

  -- zip (§104.6)
  {
    "zip alignment",
    "contract",
    function(ctx)
      local left = ctx.fin(ctx.chunks({ { 1, 2, 3 }, { 4, 5 } }, "L"), "L")
      local right = ctx.fin(ctx.chunks({ { "a" }, { "b", "c", "d" }, { "e" } }, "R"), "R")
      return Stream.zip(left, right)
    end,
    { "exit" },
  },
  {
    "zip timed 100/30",
    "exact",
    function(ctx)
      return Stream.zip(every(ctx, 100, { 1, 2, 3 }), every(ctx, 30, { "a", "b", "c", "d", "e" }))
    end,
  },
  {
    "zipWith sum",
    "exact",
    function()
      return Stream.zipWith(
        Stream.make(1, 2, 3),
        Stream.fromArrays({ 10 }, { 20 }, { 30 }),
        function(a, b)
          return a + b
        end
      )
    end,
  },
  {
    "zip left fails",
    "contract",
    function(ctx)
      local left = ctx.fin(ctx.timed({ { 0, { 1 } }, { 100, "fail", "zl" } }), "L")
      return Stream.zip(left, ctx.fin(every(ctx, 30, { "a", "b", "c", "d", "e" }), "R"))
    end,
    { "L exit" },
  },
  {
    "zip left shorter",
    "exact",
    function()
      return Stream.zip(Stream.make(1, 2), Stream.make("a", "b", "c"))
    end,
  },

  -- queues and pubsubs (§104.7)
  {
    "toQueue then collect",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local q = run(Stream.toQueue(every(ctx, 100, { 1, 2, 3 }), { capacity = 2 }))
        run(ctx.log("collected " .. H.show(run(Queue.collect(q)))))
      end))
    end,
  },
  {
    "toQueue failure",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = ctx.timed({ { 100, { 1 } }, { 200, "fail", "tq" } })
        local q = run(Stream.toQueue(s, { capacity = "unbounded" }))
        run(ctx.log("collect " .. H.exitStr(run(Effect.exit(Queue.collect(q))))))
      end))
    end,
  },
  {
    "runIntoQueue",
    "run",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(Queue.unbounded())
        run(Stream.runIntoQueue(Stream.make(1, 2, 3), q))
        run(ctx.log("collected " .. H.show(run(Queue.collect(q)))))
      end)
    end,
  },
  {
    "runIntoQueue failure",
    "run",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(Queue.unbounded())
        local r = run(Effect.exit(Stream.runIntoQueue(Stream.make(1):concat(Stream.fail("rq")), q)))
        run(ctx.log("runIntoQueue " .. H.exitStr(r)))
        run(ctx.log("collect " .. H.exitStr(run(Effect.exit(Queue.collect(q))))))
      end)
    end,
  },
  {
    "toPubSub",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local ps = run(Stream.toPubSub(every(ctx, 100, { 1, 2, 3 }), { capacity = 16 }))
        local sub = run(PubSub.subscribe(ps))
        local got = run(Stream.runCollect(Stream.fromSubscription(sub)))
        run(ctx.log("got " .. H.show(got) .. " shutdown " .. tostring(run(PubSub.isShutdown(ps)))))
      end))
    end,
  },
  {
    "toPubSub failure reaches no one",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local s = ctx.timed({ { 100, { 1 } }, { 200, "fail", "tp" } })
        local ps = run(Stream.toPubSub(s, { capacity = 16 }))
        local sub = run(PubSub.subscribe(ps))
        local got = run(Effect.exit(Stream.runCollect(Stream.fromSubscription(sub))))
        run(ctx.log("got " .. H.exitStr(got)))
      end))
    end,
  },
  {
    "runIntoPubSub shutdownOnEnd",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local ps = run(PubSub.unbounded())
        local sub = run(PubSub.subscribe(ps))
        run(Stream.runIntoPubSub(Stream.make(1, 2), ps, { shutdownOnEnd = true }))
        run(ctx.log("shutdown " .. tostring(run(PubSub.isShutdown(ps)))))
        run(ctx.log("got " .. H.show(run(Stream.runCollect(Stream.fromSubscription(sub))))))
      end))
    end,
  },
  {
    "runIntoPubSub default keeps it open",
    "run",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local ps = run(PubSub.unbounded())
        run(Stream.runIntoPubSub(Stream.make(1, 2), ps))
        run(ctx.log("shutdown " .. tostring(run(PubSub.isShutdown(ps)))))
      end))
    end,
  },
}

describe("Concurrency (§104)", function()
  for _, case in ipairs(cases) do
    local name, mode, keep = case[1], case[2], case[4]
    local make = case[3] --[[@as fun(ctx: table): any]]
    it(name, function()
      local ctx = H.case()
      local lines
      if mode == "run" then
        lines = ctx.run(make(ctx))
      else
        lines = ctx.emits(make(ctx))
      end
      if mode == "contract" then
        assert.are.same(contract(expected[name], keep), contract(lines, keep))
      else
        assert.are.same(expected[name], lines)
      end
    end)
  end
end)

expected = {
  ["mapEffect c3 ordered"] = {
    "t=300 emit [1]",
    "t=300 emit [2]",
    "t=300 emit [3]",
    "t=350 emit [4]",
    "t=400 emit [5]",
    "t=400 emit [6]",
    "t=400 end Success(nil)",
  },
  ["mapEffect c3 unordered"] = {
    "t=100 emit [2]",
    "t=150 emit [4]",
    "t=200 emit [3]",
    "t=210 emit [6]",
    "t=250 emit [5]",
    "t=300 emit [1]",
    "t=300 end Success(nil)",
  },
  ["mapEffect c2 ordered"] = {
    "t=300 emit [1]",
    "t=300 emit [2]",
    "t=500 emit [3]",
    "t=500 emit [4]",
    "t=500 end Success(nil)",
  },
  ["mapEffect c3 ordered, 2 fails at 50"] = {
    't=50 end Failure[Fail("e2")]',
  },
  ["mapEffect c3 unordered, 2 fails at 50"] = {
    't=50 end Failure[Fail("e2")]',
  },
  ["mapEffect c3 ordered, upstream fails after 3"] = {
    "t=100 emit [1]",
    "t=200 emit [2]",
    "t=300 emit [3]",
    't=300 end Failure[Fail("up")]',
  },
  ["mapEffect c3 unordered, upstream fails after 3"] = {
    "t=100 emit [3]",
    "t=200 emit [2]",
    "t=300 emit [1]",
    't=300 end Failure[Fail("up")]',
  },
  ["mapEffect unbounded index"] = {
    't=10 emit ["a0"]',
    't=10 emit ["b1"]',
    't=10 emit ["c2"]',
    "t=10 end Success(nil)",
  },
  ["tap c2"] = {
    "t=300 emit [1]",
    "t=300 emit [2]",
    "t=400 emit [3]",
    "t=400 end Success(nil)",
  },
  ["merge 100/150"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    "t=200 emit [2]",
    "t=300 emit [20]",
    "t=300 emit [3]",
    "t=450 emit [30]",
    "t=450 end Success(nil)",
  },
  ["merge haltStrategy left"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    "t=200 emit [2]",
    "t=200 L exit Success(nil)",
    "t=200 R exit Failure[Interrupt]",
    "t=200 end Success(nil)",
  },
  ["merge haltStrategy right"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    "t=200 emit [2]",
    "t=200 L exit Success(nil)",
    "t=300 emit [20]",
    "t=450 emit [30]",
    "t=450 R exit Success(nil)",
    "t=450 end Success(nil)",
  },
  ["merge haltStrategy either"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    "t=200 emit [2]",
    "t=200 L exit Success(nil)",
    "t=200 R exit Failure[Interrupt]",
    "t=200 end Success(nil)",
  },
  ["merge haltStrategy both"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    "t=200 emit [2]",
    "t=200 L exit Success(nil)",
    "t=300 emit [20]",
    "t=450 emit [30]",
    "t=450 R exit Success(nil)",
    "t=450 end Success(nil)",
  },
  ["merge left fails"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    't=200 L exit Failure[Fail("lf")]',
    "t=200 R exit Failure[Interrupt]",
    't=200 end Failure[Fail("lf")]',
  },
  ["merge side finalizer fails"] = {
    "t=100 emit [1]",
    't=100 end Failure[Die("fin")]',
  },
  ["merge stopped by take(2)"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    "t=150 R exit Failure[Interrupt]",
    "t=150 L exit Failure[Interrupt]",
    "t=150 end Success(nil)",
  },
  ["mergeLeft"] = {
    "t=100 emit [1]",
    "t=180 R exit Success(nil)",
    "t=200 emit [2]",
    "t=200 L exit Success(nil)",
    "t=200 end Success(nil)",
  },
  ["mergeRight"] = {
    "t=60 emit [10]",
    "t=120 emit [20]",
    "t=180 emit [30]",
    "t=180 R exit Success(nil)",
    "t=180 L exit Failure[Interrupt]",
    "t=180 end Success(nil)",
  },
  ["merge keeps chunks"] = {
    "t=100 emit [1,2]",
    "t=150 emit [10,20,30]",
    "t=200 emit [3,4]",
    "t=200 end Success(nil)",
  },
  ["flatMap c2"] = {
    "t=0 outer start",
    "t=0 outer pull#1",
    "t=0 outer pull#2",
    "t=100 emit [1]",
    "t=100 emit [2]",
    "t=200 I1 exit Success(nil)",
    "t=200 emit [10]",
    "t=200 outer pull#3",
    "t=200 emit [3]",
    "t=200 I3 exit Success(nil)",
    "t=200 emit [30]",
    "t=200 I2 exit Success(nil)",
    "t=200 emit [20]",
    "t=200 end Success(nil)",
  },
  ["flatMap c2, inner fails"] = {
    't=50 I2 exit Failure[Fail("i2")]',
    't=50 I1 exit Failure[Fail("i2")]',
    't=50 end Failure[Fail("i2")]',
  },
  ["flatMap c2, stopped by take(3)"] = {
    "t=100 emit [1]",
    "t=100 emit [2]",
    "t=200 I1 exit Success(nil)",
    "t=200 emit [10]",
    "t=200 I2 exit Success(nil)",
    "t=200 end Success(nil)",
  },
  ["flatMap c2, inner finalizer fails"] = {
    "t=100 emit [1]",
    't=100 I2 exit Failure[Die("ifin")]',
    't=100 end Failure[Die("ifin")]',
  },
  ["flatMap unbounded keeps inner chunks"] = {
    "t=100 emit [1,1]",
    "t=150 emit [10]",
    "t=200 emit [2,2]",
    "t=250 emit [20]",
    "t=250 end Success(nil)",
  },
  ["mergeAll c2"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    "t=200 A exit Success(nil)",
    "t=200 emit [2]",
    "t=200 C exit Success(nil)",
    "t=200 emit [100]",
    "t=300 B exit Success(nil)",
    "t=300 emit [20]",
    "t=300 end Success(nil)",
  },
  ["flatten c2"] = {
    "t=100 emit [1]",
    "t=150 emit [10]",
    "t=200 emit [2]",
    "t=300 emit [20]",
    "t=300 end Success(nil)",
  },
  ["switchMap on make(1,2,3)"] = {
    "t=0 I1 exit Failure[Interrupt]",
    "t=0 I2 exit Failure[Interrupt]",
    "t=100 emit [3]",
    "t=200 I3 exit Success(nil)",
    "t=200 emit [30]",
    "t=200 end Success(nil)",
  },
  ["switchMap timed outer"] = {
    "t=150 emit [1]",
    "t=200 I1 exit Success(nil)",
    "t=200 emit [10]",
    "t=300 emit [2]",
    "t=300 I2 exit Success(nil)",
    "t=300 emit [20]",
    "t=450 emit [3]",
    "t=450 I3 exit Success(nil)",
    "t=450 emit [30]",
    "t=450 end Success(nil)",
  },
  ["switchMap c2 timed outer"] = {
    "t=150 emit [1]",
    "t=200 I1 exit Success(nil)",
    "t=200 emit [10]",
    "t=300 emit [2]",
    "t=300 I2 exit Success(nil)",
    "t=300 emit [20]",
    "t=450 emit [3]",
    "t=450 I3 exit Success(nil)",
    "t=450 emit [30]",
    "t=450 end Success(nil)",
  },
  ["buffer sliding 2"] = {
    "t=30 got [1]",
    "t=130 got [3,4]",
    "t=230 got [6,7]",
    "t=330 got [8,9]",
    "t=430 end Success(nil)",
  },
  ["buffer dropping 2"] = {
    "t=30 got [1]",
    "t=130 got [2,3]",
    "t=230 got [5,6]",
    "t=330 got [8,9]",
    "t=430 end Success(nil)",
  },
  ["buffer suspend 2"] = {
    "t=30 got [1]",
    "t=130 got [2,3]",
    "t=230 got [4,5]",
    "t=330 got [6,7]",
    "t=430 got [8,9]",
    "t=530 end Success(nil)",
  },
  ["bufferArray suspend 2"] = {
    "t=30 got [1,2]",
    "t=130 got [3]",
    "t=230 got [4,5]",
    "t=330 end Success(nil)",
  },
  ["buffer unbounded"] = {
    "t=30 got [1]",
    "t=130 got [2,3,4]",
    "t=230 got [5,6,7]",
    "t=330 got [8,9]",
    "t=430 end Success(nil)",
  },
  ["buffer then failure"] = {
    "t=0 emit [1,2]",
    "t=10 emit [3]",
    't=20 end Failure[Fail("bf")]',
  },
  ["zip alignment"] = {
    "t=0 L start",
    "t=0 R start",
    "t=0 L pull#1",
    "t=0 R pull#1",
    't=0 emit [[1,"a"]]',
    "t=0 R pull#2",
    't=0 emit [[2,"b"],[3,"c"]]',
    "t=0 L pull#2",
    't=0 emit [[4,"d"]]',
    "t=0 R pull#3",
    't=0 emit [[5,"e"]]',
    "t=0 L pull#3",
    "t=0 L exit Success(nil)",
    "t=0 R exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["zip timed 100/30"] = {
    't=100 emit [[1,"a"]]',
    't=200 emit [[2,"b"]]',
    't=300 emit [[3,"c"]]',
    "t=300 end Success(nil)",
  },
  ["zipWith sum"] = {
    "t=0 emit [11]",
    "t=0 emit [22]",
    "t=0 emit [33]",
    "t=0 end Success(nil)",
  },
  ["zip left fails"] = {
    't=30 emit [[1,"a"]]',
    't=100 L exit Failure[Fail("zl")]',
    't=100 R exit Failure[Fail("zl")]',
    't=100 end Failure[Fail("zl")]',
  },
  ["zip left shorter"] = {
    't=0 emit [[1,"a"],[2,"b"]]',
    "t=0 end Success(nil)",
  },
  ["toQueue then collect"] = {
    "t=300 collected [1,2,3]",
    "t=300 end Success(nil)",
  },
  ["toQueue failure"] = {
    't=200 collect Failure[Fail("tq")]',
    "t=200 end Success(nil)",
  },
  ["runIntoQueue"] = {
    "t=0 collected [1,2,3]",
    "t=0 end Success(nil)",
  },
  ["runIntoQueue failure"] = {
    "t=0 runIntoQueue Success(nil)",
    't=0 collect Failure[Fail("rq")]',
    "t=0 end Success(nil)",
  },
  ["toPubSub"] = {
    "t=300 got [1,2,3] shutdown true",
    "t=300 end Success(nil)",
  },
  ["toPubSub failure reaches no one"] = {
    "t=200 got Success([1])",
    "t=200 end Success(nil)",
  },
  ["runIntoPubSub shutdownOnEnd"] = {
    "t=0 shutdown true",
    "t=0 got []",
    "t=0 end Success(nil)",
  },
  ["runIntoPubSub default keeps it open"] = {
    "t=0 shutdown false",
    "t=0 end Success(nil)",
  },
}
