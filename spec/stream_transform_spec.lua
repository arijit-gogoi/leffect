-- Transforming a stream (specifications/101-sources.md §102). Ground truth:
-- ctl-take.mjs and m12-transform.mjs under effect@4.1.5; their logs are the
-- `expected` table at the end, in the format of spec/stream_helpers.lua.
-- Indexes count from 1 here and from 0 in v4 (§99.7), so the cases that show
-- an index are adapted, and the empty chunks of §102.7 are skipped.

local leffect = require("leffect")
local Effect = leffect.Effect
local Equal = leffect.Equal
local Result = leffect.Result
local Stream = leffect.Stream
local H = require("spec.stream_helpers")

local expected

local function src(ctx)
  return ctx.chunks({ { 1, 2 }, { 3, 4, 5 } }, "src")
end

local function failing(ctx)
  return ctx.timed({ { 0, { 1, 2 } }, { 0, { 3, 4, 5 } }, { 0, "fail", "boom" } }, "src")
end

local function zero()
  return 0
end

-- name -> function(ctx) returning the stream to run with `emits`.
local cases = {
  -- ctl-take.mjs
  {
    "take(2) on [1,2,3]",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1, 2, 3 } }, "src"), "src"):take(2)
    end,
  },
  {
    "take(2) on [1],[2],[3]",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1 }, { 2 }, { 3 } }, "src"), "src"):take(2)
    end,
  },
  {
    "take(3) on [1,2],[3,4]",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1, 2 }, { 3, 4 } }, "src"), "src"):take(3)
    end,
  },
  {
    "take(5) on [1,2],[3] (fewer than n)",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1, 2 }, { 3 } }, "src"), "src"):take(5)
    end,
  },
  {
    "take(0)",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1, 2 } }, "src"), "src"):take(0)
    end,
  },
  {
    "take(-1)",
    function(ctx)
      return ctx.chunks({ { 1, 2 } }, "src"):take(-1)
    end,
  },
  {
    "take(1.7)",
    function(ctx)
      return ctx.chunks({ { 1, 2 } }, "src"):take(1.7)
    end,
  },
  {
    "takeWhile(x<3) on [1,2,3,4]",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1, 2, 3, 4 } }, "src"), "src"):takeWhile(function(x)
        return x < 3
      end)
    end,
  },
  {
    "takeWhile(x<3) on [1,2],[3,4]",
    function(ctx)
      return ctx.chunks({ { 1, 2 }, { 3, 4 } }, "src"):takeWhile(function(x)
        return x < 3
      end)
    end,
  },
  {
    "takeWhile(x<3) on [3,4] (fails on first)",
    function(ctx)
      return ctx.chunks({ { 3, 4 } }, "src"):takeWhile(function(x)
        return x < 3
      end)
    end,
  },
  {
    "takeWhile((x,i)=>i<3) on [5,6],[7,8]: index",
    function(ctx)
      return ctx.chunks({ { 5, 6 }, { 7, 8 } }, "src"):takeWhile(function(_, i)
        return i <= 3
      end)
    end,
  },
  {
    "takeUntil(x===2) on [1,2,3]",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3 } }, "src"):takeUntil(function(x)
        return x == 2
      end)
    end,
  },
  {
    "takeUntil(x===2, excludeLast) on [1,2,3]",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3 } }, "src"):takeUntil(function(x)
        return x == 2
      end, { excludeLast = true })
    end,
  },
  {
    "takeUntil(x===3, excludeLast) on [1,2],[3,4]",
    function(ctx)
      return ctx.chunks({ { 1, 2 }, { 3, 4 } }, "src"):takeUntil(function(x)
        return x == 3
      end, { excludeLast = true })
    end,
  },
  {
    "takeUntil(never) on [1,2],[3]",
    function(ctx)
      return ctx.chunks({ { 1, 2 }, { 3 } }, "src"):takeUntil(function()
        return false
      end)
    end,
  },

  -- m12-transform.mjs: mapping
  {
    "map index across chunks",
    function(ctx)
      return src(ctx):map(function(a, i)
        return a .. "@" .. i
      end)
    end,
  },
  {
    "map throws at 4",
    function(ctx)
      return src(ctx):map(function(a)
        if a == 4 then
          error("m4")
        end
        return a * 10
      end)
    end,
  },
  {
    "as",
    function(ctx)
      return src(ctx):as("x")
    end,
  },
  {
    "mapBoth",
    function(ctx)
      return failing(ctx):mapBoth({
        onElement = function(a)
          return a + 1
        end,
        onError = function(e)
          return e .. "!"
        end,
      })
    end,
  },
  {
    "mapArrayEffect",
    function(ctx)
      return src(ctx):mapArrayEffect(function(c, i)
        local out = { n = c.n }
        for j = 1, c.n do
          out[j] = c[j] * 2
        end
        return Effect.as(ctx.log("chunk " .. i), out)
      end)
    end,
  },
  {
    "mapArrayEffect empty skipped",
    function(ctx)
      return src(ctx):mapArrayEffect(function(c, i)
        if i == 2 then
          return Effect.succeed({})
        end
        return Effect.succeed(c)
      end)
    end,
  },
  {
    "mapArrayEffect fails",
    function(ctx)
      -- v4's chunk index never reaches 2 here; ours would at the second chunk.
      return src(ctx):mapArrayEffect(function(c, i)
        if i == 3 then
          return Effect.fail("mf")
        end
        return Effect.succeed(c)
      end)
    end,
  },
  {
    "mapEffect singletons",
    function(ctx)
      return src(ctx):mapEffect(function(a, i)
        return Effect.as(ctx.log("f " .. a .. "@" .. i), a * 10)
      end)
    end,
  },
  {
    "mapEffect fails at 3",
    function(ctx)
      return src(ctx):mapEffect(function(a)
        if a == 3 then
          return Effect.fail("e3")
        end
        return Effect.succeed(a)
      end)
    end,
  },
  {
    "flattenEffect",
    function(ctx)
      return Stream.make(Effect.succeed(1), Effect.as(ctx.log("two"), 2)):flattenEffect()
    end,
  },
  {
    "tap",
    function(ctx)
      return src(ctx):tap(function(a)
        return ctx.log("tap " .. a)
      end)
    end,
  },
  {
    "tap fails",
    function(ctx)
      return src(ctx):tap(function(a)
        if a == 2 then
          return Effect.fail("t2")
        end
        return Effect.void
      end)
    end,
  },
  {
    "tapBoth",
    function(ctx)
      return failing(ctx):tapBoth({
        onElement = function(a)
          return ctx.log("el " .. a)
        end,
        onError = function(e)
          return ctx.log("err " .. e)
        end,
      })
    end,
  },
  {
    "tapBoth onError fails",
    function(ctx)
      return failing(ctx):tapBoth({
        onElement = function()
          return Effect.void
        end,
        onError = function()
          return Effect.fail("ef")
        end,
      })
    end,
  },
  {
    "drain",
    function(ctx)
      return src(ctx):drain()
    end,
  },
  {
    "drain failing",
    function(ctx)
      return failing(ctx):drain()
    end,
  },
  {
    "result",
    function(ctx)
      return failing(ctx):result()
    end,
  },
  {
    "result defect",
    function(ctx)
      return ctx.timed({ { 0, { 1 } }, { 0, "die", "dd" } }, "src"):result()
    end,
  },

  -- filtering
  {
    "filter even",
    function(ctx)
      return src(ctx):filter(function(a)
        return a % 2 == 0
      end)
    end,
  },
  {
    "filter drops a whole chunk",
    function(ctx)
      return src(ctx):filter(function(a)
        return a > 2
      end)
    end,
  },
  {
    "filterMap",
    function(ctx)
      return src(ctx):filterMap(function(a)
        if a % 2 == 1 then
          return Result.succeed(a * 10)
        end
        return Result.fail(a)
      end)
    end,
  },
  {
    "filterEffect index",
    function(ctx)
      return src(ctx):filterEffect(function(a, i)
        return Effect.as(ctx.log("p " .. a .. "@" .. i), i % 2 == 1)
      end)
    end,
  },
  {
    "filterEffect fails",
    function(ctx)
      return src(ctx):filterEffect(function(a)
        if a == 4 then
          return Effect.fail("pf")
        end
        return Effect.succeed(true)
      end)
    end,
  },
  {
    "filterMapEffect",
    function(ctx)
      return src(ctx):filterMapEffect(function(a)
        if a > 3 then
          return Effect.succeed(Result.succeed(-a))
        end
        return Effect.succeed(Result.fail(a))
      end)
    end,
  },

  -- taking and dropping
  {
    "takeRight 2 then failure",
    function(ctx)
      return failing(ctx):takeRight(2)
    end,
  },
  {
    "takeRight 2",
    function(ctx)
      return src(ctx):takeRight(2)
    end,
  },
  {
    "takeRight 9",
    function(ctx)
      return src(ctx):takeRight(9)
    end,
  },
  {
    "takeRight 0",
    function(ctx)
      return src(ctx):takeRight(0)
    end,
  },
  {
    "takeUntilEffect == 3",
    function(ctx)
      return src(ctx):takeUntilEffect(function(a, i)
        return Effect.as(ctx.log("p " .. a .. "@" .. i), a == 3)
      end)
    end,
  },
  {
    "takeUntilEffect excludeLast == 3",
    function(ctx)
      return src(ctx):takeUntilEffect(function(a)
        return Effect.succeed(a == 3)
      end, { excludeLast = true })
    end,
  },
  {
    "takeUntilEffect excludeLast == 1",
    function(ctx)
      return src(ctx):takeUntilEffect(function(a)
        return Effect.succeed(a == 1)
      end, { excludeLast = true })
    end,
  },
  {
    "takeWhileEffect < 4",
    function(ctx)
      return src(ctx):takeWhileEffect(function(a)
        return Effect.succeed(a < 4)
      end)
    end,
  },
  {
    "drop 3",
    function(ctx)
      return src(ctx):drop(3)
    end,
  },
  {
    "drop 2",
    function(ctx)
      return src(ctx):drop(2)
    end,
  },
  {
    "drop 0",
    function(ctx)
      return src(ctx):drop(0)
    end,
  },
  {
    "drop 9",
    function(ctx)
      return src(ctx):drop(9)
    end,
  },
  {
    "dropRight 2",
    function(ctx)
      return src(ctx):dropRight(2)
    end,
  },
  {
    "dropRight 9",
    function(ctx)
      return src(ctx):dropRight(9)
    end,
  },
  {
    "dropUntil == 3",
    function(ctx)
      return src(ctx):dropUntil(function(a)
        return a == 3
      end)
    end,
  },
  {
    "dropUntil index == 2",
    function(ctx)
      return src(ctx):dropUntil(function(_, i)
        return i == 2
      end)
    end,
  },
  {
    "dropUntilEffect == 4",
    function(ctx)
      return src(ctx):dropUntilEffect(function(a)
        return Effect.succeed(a == 4)
      end)
    end,
  },
  {
    "dropWhile < 3",
    function(ctx)
      return src(ctx):dropWhile(function(a)
        return a < 3
      end)
    end,
  },
  {
    "dropWhile calls",
    function(ctx)
      return src(ctx):dropWhile(function(a, i)
        -- The ground truth prints this line without a time.
        ctx.lines[#ctx.lines + 1] = "p " .. a .. "@" .. i
        return a < 2
      end)
    end,
  },
  {
    "dropWhileEffect < 4",
    function(ctx)
      return src(ctx):dropWhileEffect(function(a, i)
        return Effect.as(ctx.log("p " .. a .. "@" .. i), a < 4)
      end)
    end,
  },

  -- state
  {
    "scan",
    function(ctx)
      return src(ctx):scan(zero, function(s, a)
        return s + a
      end)
    end,
  },
  {
    "scan empty",
    function()
      return Stream.empty:scan(zero, function(s, a)
        return s + a
      end)
    end,
  },
  {
    "scan failing",
    function(ctx)
      return failing(ctx):scan(zero, function(s, a)
        return s + a
      end)
    end,
  },
  {
    "scanEffect",
    function(ctx)
      return src(ctx):scanEffect(zero, function(s, a)
        return Effect.succeed(s + a)
      end)
    end,
  },
  {
    "scanEffect empty",
    function()
      return Stream.empty:scanEffect(zero, function(s, a)
        return Effect.succeed(s + a)
      end)
    end,
  },
  {
    "mapAccum running sums, onHalt",
    function(ctx)
      return src(ctx):mapAccum(zero, function(s, a)
        if a % 2 == 0 then
          return { s + a, { s + a } }
        end
        return { s + a, {} }
      end, {
        onHalt = function(s)
          return { "halt " .. s }
        end,
      })
    end,
  },
  {
    "mapAccum onHalt before failure",
    function(ctx)
      return failing(ctx):mapAccum(zero, function(s, a)
        return { s + a, { a } }
      end, {
        onHalt = function(s)
          return { "halt " .. s }
        end,
      })
    end,
  },
  {
    "mapAccum onHalt empty",
    function(ctx)
      return src(ctx):mapAccum(zero, function(s, a)
        return { s + a, { a } }
      end, {
        onHalt = function()
          return {}
        end,
      })
    end,
  },
  {
    "mapAccum no values",
    function(ctx)
      return src(ctx):mapAccum(zero, function(s, a)
        return { s + a, {} }
      end)
    end,
  },
  {
    "mapAccumEffect",
    function(ctx)
      return src(ctx):mapAccumEffect(zero, function(s, a)
        return Effect.succeed({ s + a, { s + a, -a } })
      end, {
        onHalt = function(s)
          return { s }
        end,
      })
    end,
  },
  {
    "mapAccumEffect onHalt before failure",
    function(ctx)
      return failing(ctx):mapAccumEffect(zero, function(s, a)
        return Effect.succeed({ s + a, {} })
      end, {
        onHalt = function(s)
          return { s }
        end,
      })
    end,
  },
  {
    "changes",
    function(ctx)
      return ctx.chunks({ { 1, 1, 2 }, { 2, 3, 1 }, { 1 } }, "src"):changes()
    end,
  },
  {
    "changes on structs",
    function()
      return Stream.make({ a = 1 }, { a = 1 }, { a = 2 })
        :map(function(o)
          if Equal.equals(o, { a = 1 }) then
            return "a1"
          end
          return "other"
        end)
        :changes()
    end,
  },
  {
    "changesWith",
    function(ctx)
      return src(ctx):changesWith(function(nextValue, last)
        return math.abs(nextValue - last) < 2
      end)
    end,
  },
  {
    "changesWith drops a whole chunk",
    function(ctx)
      return ctx.chunks({ { 1, 2 }, { 2, 2 }, { 3 } }, "src"):changesWith(function(n, l)
        return n == l
      end)
    end,
  },
  {
    "zipWithIndex",
    function(ctx)
      return src(ctx):zipWithIndex()
    end,
  },

  -- chunks
  {
    "chunks",
    function(ctx)
      return src(ctx):chunks()
    end,
  },
  {
    "rechunk 3 then failure",
    function(ctx)
      return failing(ctx):rechunk(3)
    end,
  },
  {
    "rechunk 3",
    function(ctx)
      return src(ctx):rechunk(3)
    end,
  },
  {
    "rechunk 2",
    function(ctx)
      return src(ctx):rechunk(2)
    end,
  },
  {
    "rechunk 1",
    function(ctx)
      return src(ctx):rechunk(1)
    end,
  },
  {
    "rechunk 9",
    function(ctx)
      return src(ctx):rechunk(9)
    end,
  },
  {
    "rechunk 0",
    function(ctx)
      return src(ctx):rechunk(0)
    end,
  },
  {
    "grouped 2",
    function(ctx)
      return src(ctx):grouped(2)
    end,
  },
  {
    "grouped 4",
    function(ctx)
      return src(ctx):grouped(4)
    end,
  },

  -- text
  {
    "splitLines",
    function()
      return Stream.make("ab\ncd", "e\r\nf", "g\r", "\nh", "\n\ni\rj"):splitLines()
    end,
  },
  {
    "splitLines final terminator",
    function()
      return Stream.make("a\n", "b\r\n"):splitLines()
    end,
  },
  {
    "splitLines across chunks",
    function(ctx)
      return ctx.chunks({ { "a", "b" }, { "c\nd" }, { "\r" }, { "\ne" } }, "src"):splitLines()
    end,
  },
  {
    "splitLines empty strings",
    function()
      return Stream.make("", "a", "", "\n", ""):splitLines()
    end,
  },
  {
    "splitLines failure drops partial",
    function(ctx)
      return ctx.timed({ { 0, { "a\nb" } }, { 0, "fail", "sf" } }, "src"):splitLines()
    end,
  },
  {
    "splitLines lone CR at end",
    function()
      return Stream.make("a\r"):splitLines()
    end,
  },

  -- empty chunks (decision 165)
  {
    "mapArray to []",
    function(ctx)
      return src(ctx):mapArray(function(c, i)
        if i == 2 then
          return {}
        end
        return c
      end)
    end,
  },
}

describe("Transforming a stream (§102)", function()
  for _, case in ipairs(cases) do
    local name, make = case[1], case[2]
    it(name, function()
      local ctx = H.case()
      local lines = ctx.emits(make(ctx))
      assert.are.same(expected[name], lines)
    end)
  end

  it("mapArrayEffect fails with f's failure", function()
    local s = Stream.fromArrays({ 1, 2 }, { 3 }):mapArrayEffect(function(c, i)
      if i == 2 then
        return Effect.fail("mf")
      end
      return Effect.succeed(c)
    end)
    assert.are.equal('[1,2] end Failure[Fail("mf")]', H.chunks(s))
  end)

  it("changes compares tables with Equal.equals", function()
    local s = Stream.make({ a = 1 }, { a = 1 }, { a = 2 }, { a = 2 }):changes()
    local list = Effect.runSync(Stream.runCollect(s))
    assert.are.equal(2, list.n)
    assert.are.equal(1, list[1].a)
    assert.are.equal(2, list[2].a)
  end)

  it("take pulls no more once it has n", function()
    local pulls = 0
    local s = Stream.fromPull(Effect.succeed(Effect.sync(function()
      pulls = pulls + 1
      return H.list(pulls, pulls)
    end)))
    assert.are.equal("[1,1]", H.collect(s:take(2)))
    assert.are.equal(1, pulls)
  end)

  it("take(0) never starts the stream", function()
    local built = false
    local s = Stream.fromPull(Effect.sync(function()
      built = true
      return Effect.succeed(H.list(1))
    end))
    assert.are.equal("[]", H.collect(s:take(0)))
    assert.is_false(built)
  end)

  it("mapAccum's pair is a list with the state first", function()
    local s = Stream.make(1, 2, 3):mapAccum(zero, function(s, a)
      return { s + a, { s } }
    end)
    assert.are.equal("[0,1,3]", H.collect(s))
  end)

  it(
    "splitLines keeps an empty line, and joins a carriage return split from its newline",
    function()
      assert.are.equal('["a","","b"]', H.collect(Stream.make("a\n\nb"):splitLines()))
      assert.are.equal('["a","b"]', H.collect(Stream.make("a\r", "\nb"):splitLines()))
      assert.are.equal('["a","","b"]', H.collect(Stream.make("a\r", "\r\nb"):splitLines()))
    end
  )

  it("operators check their arguments", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.filter(Stream.empty, 1)
    end, "Stream.filter: expected a function, got 1")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.mapBoth(Stream.empty, 1)
    end, "Stream.mapBoth: expected an options table, got 1")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch, missing-return
      Stream.takeUntil(Stream.empty, function() end, 1)
    end, "Stream.takeUntil: expected an options table, got 1")
  end)
end)

expected = {
  ["take(2) on [1,2,3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["take(2) on [1],[2],[3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 emit [2]",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["take(3) on [1,2],[3,4]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["take(5) on [1,2],[3] (fewer than n)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 src pull#3",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["take(0)"] = {
    "t=0 end Success(nil)",
  },
  ["take(-1)"] = {
    "t=0 end Success(nil)",
  },
  ["take(1.7)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 end Success(nil)",
  },
  ["takeWhile(x<3) on [1,2,3,4]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["takeWhile(x<3) on [1,2],[3,4]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 end Success(nil)",
  },
  ["takeWhile(x<3) on [3,4] (fails on first)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 end Success(nil)",
  },
  ["takeWhile((x,i)=>i<3) on [5,6],[7,8]: index"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [5,6]",
    "t=0 src pull#2",
    "t=0 emit [7]",
    "t=0 end Success(nil)",
  },
  ["takeUntil(x===2) on [1,2,3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 end Success(nil)",
  },
  ["takeUntil(x===2, excludeLast) on [1,2,3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 end Success(nil)",
  },
  ["takeUntil(x===3, excludeLast) on [1,2],[3,4]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 end Success(nil)",
  },
  ["takeUntil(never) on [1,2],[3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["map index across chunks"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 emit ["1@1","2@2"]',
    "t=0 src pull#2",
    't=0 emit ["3@3","4@4","5@5"]',
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["map throws at 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [10,20]",
    "t=0 src pull#2",
    't=0 end Failure[Die("m4")]',
  },
  ["as"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 emit ["x","x"]',
    "t=0 src pull#2",
    't=0 emit ["x","x","x"]',
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["mapBoth"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [2,3]",
    "t=0 src pull#2",
    "t=0 emit [4,5,6]",
    "t=0 src pull#3",
    't=0 end Failure[Fail("boom!")]',
  },
  ["mapArrayEffect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 chunk 1",
    "t=0 emit [2,4]",
    "t=0 src pull#2",
    "t=0 chunk 2",
    "t=0 emit [6,8,10]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["mapArrayEffect empty skipped"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["mapArrayEffect fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["mapEffect singletons"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 f 1@1",
    "t=0 emit [10]",
    "t=0 f 2@2",
    "t=0 emit [20]",
    "t=0 src pull#2",
    "t=0 f 3@3",
    "t=0 emit [30]",
    "t=0 f 4@4",
    "t=0 emit [40]",
    "t=0 f 5@5",
    "t=0 emit [50]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["mapEffect fails at 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 src pull#2",
    't=0 end Failure[Fail("e3")]',
  },
  ["flattenEffect"] = {
    "t=0 emit [1]",
    "t=0 two",
    "t=0 emit [2]",
    "t=0 end Success(nil)",
  },
  ["tap"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 tap 1",
    "t=0 emit [1]",
    "t=0 tap 2",
    "t=0 emit [2]",
    "t=0 src pull#2",
    "t=0 tap 3",
    "t=0 emit [3]",
    "t=0 tap 4",
    "t=0 emit [4]",
    "t=0 tap 5",
    "t=0 emit [5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["tap fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    't=0 end Failure[Fail("t2")]',
  },
  ["tapBoth"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 el 1",
    "t=0 emit [1]",
    "t=0 el 2",
    "t=0 emit [2]",
    "t=0 src pull#2",
    "t=0 el 3",
    "t=0 emit [3]",
    "t=0 el 4",
    "t=0 emit [4]",
    "t=0 el 5",
    "t=0 emit [5]",
    "t=0 src pull#3",
    "t=0 err boom",
    't=0 end Failure[Fail("boom")]',
  },
  ["tapBoth onError fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 emit [4]",
    "t=0 emit [5]",
    "t=0 src pull#3",
    't=0 end Failure[Fail("ef")]',
  },
  ["drain"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["drain failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    't=0 end Failure[Fail("boom")]',
  },
  ["result"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [succeed(1),succeed(2)]",
    "t=0 src pull#2",
    "t=0 emit [succeed(3),succeed(4),succeed(5)]",
    "t=0 src pull#3",
    't=0 emit [fail("boom")]',
    "t=0 end Success(nil)",
  },
  ["result defect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [succeed(1)]",
    "t=0 src pull#2",
    't=0 end Failure[Die("dd")]',
  },
  ["filter even"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [2]",
    "t=0 src pull#2",
    "t=0 emit [4]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["filter drops a whole chunk"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["filterMap"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [10]",
    "t=0 src pull#2",
    "t=0 emit [30,50]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["filterEffect index"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 p 1@1",
    "t=0 p 2@2",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 p 3@3",
    "t=0 p 4@4",
    "t=0 p 5@5",
    "t=0 emit [3,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["filterEffect fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    't=0 end Failure[Fail("pf")]',
  },
  ["filterMapEffect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [-4,-5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["takeRight 2 then failure"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [4,5]",
    't=0 end Failure[Fail("boom")]',
  },
  ["takeRight 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [4,5]",
    "t=0 end Success(nil)",
  },
  ["takeRight 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [1,2,3,4,5]",
    "t=0 end Success(nil)",
  },
  ["takeRight 0"] = {
    "t=0 end Success(nil)",
  },
  ["takeUntilEffect == 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 p 1@1",
    "t=0 p 2@2",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 p 3@3",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["takeUntilEffect excludeLast == 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 end Success(nil)",
  },
  ["takeUntilEffect excludeLast == 1"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 end Success(nil)",
  },
  ["takeWhileEffect < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["drop 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["drop 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["drop 0"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["drop 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["dropRight 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [1,2,3]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["dropRight 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["dropUntil == 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["dropUntil index == 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["dropUntilEffect == 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["dropWhile < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["dropWhile calls"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "p 1@1",
    "p 2@2",
    "t=0 emit [2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["dropWhileEffect < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 p 1@1",
    "t=0 p 2@2",
    "t=0 src pull#2",
    "t=0 p 3@3",
    "t=0 p 4@4",
    "t=0 emit [4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["scan"] = {
    "t=0 emit [0]",
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,3]",
    "t=0 src pull#2",
    "t=0 emit [6,10,15]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["scan empty"] = {
    "t=0 emit [0]",
    "t=0 end Success(nil)",
  },
  ["scan failing"] = {
    "t=0 emit [0]",
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,3]",
    "t=0 src pull#2",
    "t=0 emit [6,10,15]",
    "t=0 src pull#3",
    't=0 end Failure[Fail("boom")]',
  },
  ["scanEffect"] = {
    "t=0 src start",
    "t=0 emit [0]",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 emit [3]",
    "t=0 src pull#2",
    "t=0 emit [6]",
    "t=0 emit [10]",
    "t=0 emit [15]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["scanEffect empty"] = {
    "t=0 emit [0]",
    "t=0 end Success(nil)",
  },
  ["mapAccum running sums, onHalt"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [3]",
    "t=0 src pull#2",
    "t=0 emit [10]",
    "t=0 src pull#3",
    't=0 emit ["halt 15"]',
    "t=0 end Success(nil)",
  },
  ["mapAccum onHalt before failure"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    't=0 emit ["halt 15"]',
    't=0 end Failure[Fail("boom")]',
  },
  ["mapAccum onHalt empty"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["mapAccum no values"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["mapAccumEffect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,-1]",
    "t=0 emit [3,-2]",
    "t=0 src pull#2",
    "t=0 emit [6,-3]",
    "t=0 emit [10,-4]",
    "t=0 emit [15,-5]",
    "t=0 src pull#3",
    "t=0 emit [15]",
    "t=0 end Success(nil)",
  },
  ["mapAccumEffect onHalt before failure"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [15]",
    't=0 end Failure[Fail("boom")]',
  },
  ["changes"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,1]",
    "t=0 src pull#3",
    "t=0 src pull#4",
    "t=0 end Success(nil)",
  },
  ["changes on structs"] = {
    't=0 emit ["a1","other"]',
    "t=0 end Success(nil)",
  },
  ["changesWith"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 emit [3,5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["changesWith drops a whole chunk"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [3]",
    "t=0 src pull#4",
    "t=0 end Success(nil)",
  },
  ["zipWithIndex"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,1],[2,2]]",
    "t=0 src pull#2",
    "t=0 emit [[3,3],[4,4],[5,5]]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["chunks"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2]]",
    "t=0 src pull#2",
    "t=0 emit [[3,4,5]]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["rechunk 3 then failure"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [1,2,3]",
    "t=0 src pull#3",
    "t=0 emit [4,5]",
    't=0 end Failure[Fail("boom")]',
  },
  ["rechunk 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [1,2,3]",
    "t=0 src pull#3",
    "t=0 emit [4,5]",
    "t=0 end Success(nil)",
  },
  ["rechunk 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3,4]",
    "t=0 src pull#3",
    "t=0 emit [5]",
    "t=0 end Success(nil)",
  },
  ["rechunk 1"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 emit [4]",
    "t=0 emit [5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["rechunk 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 emit [1,2,3,4,5]",
    "t=0 end Success(nil)",
  },
  ["rechunk 0"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 emit [4]",
    "t=0 emit [5]",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
  ["grouped 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [[1,2]]",
    "t=0 src pull#2",
    "t=0 emit [[3,4]]",
    "t=0 src pull#3",
    "t=0 emit [[5]]",
    "t=0 end Success(nil)",
  },
  ["grouped 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 emit [[1,2,3,4]]",
    "t=0 src pull#3",
    "t=0 emit [[5]]",
    "t=0 end Success(nil)",
  },
  ["splitLines"] = {
    't=0 emit ["ab","cde","fg","h","","i"]',
    't=0 emit ["j"]',
    "t=0 end Success(nil)",
  },
  ["splitLines final terminator"] = {
    't=0 emit ["a","b"]',
    "t=0 end Success(nil)",
  },
  ["splitLines across chunks"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 emit ["abc"]',
    "t=0 src pull#3",
    't=0 emit ["d"]',
    "t=0 src pull#4",
    "t=0 src pull#5",
    't=0 emit ["e"]',
    "t=0 end Success(nil)",
  },
  ["splitLines empty strings"] = {
    't=0 emit ["a"]',
    "t=0 end Success(nil)",
  },
  ["splitLines failure drops partial"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 emit ["a"]',
    "t=0 src pull#2",
    't=0 end Failure[Fail("sf")]',
  },
  ["splitLines lone CR at end"] = {
    't=0 emit ["a"]',
    "t=0 end Success(nil)",
  },
  ["mapArray to []"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 end Success(nil)",
  },
}
