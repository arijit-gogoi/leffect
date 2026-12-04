-- TxChunk (specifications/116-txqueue.md §116). The expected lines are the
-- ground truth's: m13-queue.mjs and m13-quirks.mjs, with their .out, run
-- under effect@4.1.5 (§122). Positions count from 1 (decisions 166, 187):
-- v4's slice(s, e) is slice(s + 1, e) here, and map's index is one more.

local leffect = require("leffect")
local Effect = leffect.Effect
local TxChunk = require("leffect.txchunk")
local TxRef = require("leffect.txref")
local H = require("spec.stream_helpers")

local show = H.show

local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

local cases = {
  {
    "TxChunk: operations",
    function(ctx)
      return Effect.gen(function(run)
        local c = run(TxChunk.fromIterable({ 1, 2, 3 }))
        run(TxChunk.append(c, 4))
        run(TxChunk.prepend(c, 0))
        local list = run(TxChunk.get(c))
        local size = run(TxChunk.size(c))
        local empty = run(TxChunk.isEmpty(c))
        local nonEmpty = run(TxChunk.isNonEmpty(c))
        run(
          ctx.log(
            "get "
              .. show(list)
              .. " size "
              .. str(size)
              .. " empty "
              .. str(empty)
              .. " nonEmpty "
              .. str(nonEmpty)
          )
        )
        run(TxChunk.take(c, 4))
        run(ctx.log("take(4) " .. show(run(TxChunk.get(c)))))
        run(TxChunk.drop(c, 1))
        run(ctx.log("drop(1) " .. show(run(TxChunk.get(c)))))
        run(TxChunk.map(c, function(x)
          return x * 10
        end))
        run(TxChunk.filter(c, function(x)
          return x ~= 20
        end))
        run(ctx.log("map, filter " .. show(run(TxChunk.get(c)))))
        run(TxChunk.appendAll(c, { 7, 8, n = 2 }))
        run(TxChunk.prependAll(c, { 5, 6, n = 2 }))
        run(ctx.log("appendAll, prependAll " .. show(run(TxChunk.get(c)))))
        local d = run(TxChunk.make({ 9, n = 1 }))
        run(TxChunk.concat(c, d))
        run(ctx.log("concat " .. show(run(TxChunk.get(c)))))
        local m = run(TxChunk.modify(c, function(cur)
          return cur.n, { cur[1], cur[2], n = 2 }
        end))
        run(ctx.log("modify " .. str(m) .. " " .. show(run(TxChunk.get(c)))))
        run(TxChunk.update(c, function(cur)
          cur.n = cur.n + 1
          cur[cur.n] = 1
          return cur
        end))
        run(TxChunk.set(d, { n = 0 }))
        local updated = run(TxChunk.get(c))
        local set = run(TxChunk.get(d))
        run(
          ctx.log(
            "update "
              .. show(updated)
              .. " set "
              .. show(set)
              .. " empty "
              .. str(run(TxChunk.isEmpty(d)))
          )
        )
        run(ctx.log("is " .. str(TxChunk.isTxChunk(c)) .. " " .. str(TxChunk.isTxChunk(c.ref))))
      end)
    end,
    {
      "t=0 get [0,1,2,3,4] size 5 empty false nonEmpty true",
      "t=0 take(4) [0,1,2,3]",
      "t=0 drop(1) [1,2,3]",
      "t=0 map, filter [10,30]",
      "t=0 appendAll, prependAll [5,6,10,30,7,8]",
      "t=0 concat [5,6,10,30,7,8,9]",
      "t=0 modify 7 [5,6]",
      "t=0 update [5,6,1] set [] empty true",
      "t=0 is true false",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxChunk: slice and counts",
    function(ctx)
      return Effect.gen(function(run)
        local function mk()
          return TxChunk.fromIterable({ 1, 2, 3, 4, 5, 6 })
        end
        local out = {}
        -- v4's slice(s, e) at Leffect's positions: slice(s + 1, e).
        for _, pair in ipairs({ { 1, 4 }, { 0, 2 }, { 4, 2 }, { -1, 2 }, { 2, 100 }, { 0, 0 } }) do
          local s, e = pair[1], pair[2]
          local c = run(mk())
          run(TxChunk.slice(c, s + 1, e))
          out[#out + 1] = "slice("
            .. str(s + 1)
            .. ","
            .. str(e)
            .. ")="
            .. show(run(TxChunk.get(c)))
        end
        for _, n in ipairs({ -1, 0, 2.5, 100 }) do
          local c = run(mk())
          run(TxChunk.take(c, n))
          local d = run(mk())
          run(TxChunk.drop(d, n))
          local taken = run(TxChunk.get(c))
          out[#out + 1] = "take("
            .. str(n)
            .. ")="
            .. show(taken)
            .. " drop("
            .. str(n)
            .. ")="
            .. show(run(TxChunk.get(d)))
        end
        run(ctx.log(table.concat(out, " ")))
        local e = run(TxChunk.empty())
        run(ctx.log("empty " .. show(run(TxChunk.get(e)))))
      end)
    end,
    {
      "t=0 slice(2,4)=[2,3,4] slice(1,2)=[1,2] slice(5,2)=[] slice(0,2)=[1,2,3] slice(3,100)=[3,4,5,6]"
        .. " slice(1,0)=[] take(-1)=[] drop(-1)=[1,2,3,4,5,6] take(0)=[] drop(0)=[1,2,3,4,5,6]"
        .. " take(2.5)=[1,2] drop(2.5)=[3,4,5,6] take(100)=[1,2,3,4,5,6] drop(100)=[]",
      "t=0 empty []",
      "t=0 end Success(nil)",
    },
  },
  -- From m13-quirks.out.
  {
    "TxChunk.size counts as a write",
    function(ctx)
      return Effect.gen(function(run)
        local c = run(TxChunk.fromIterable({ 1 }))
        run(Effect.tx(Effect.gen(function()
          run(TxChunk.size(c))
          run(TxChunk.isEmpty(c))
          local tx = run(Effect.Transaction)
          local e = tx.journal[c.ref]
          run(ctx.log("entry written=" .. str(e.written) .. " version=" .. str(e.version)))
        end)))
        run(ctx.log("version " .. str(c.ref.version)))
      end)
    end,
    {
      "t=0 entry written=true version=0",
      "t=0 version 0",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxChunk.map and filter indexes",
    function(ctx)
      return Effect.gen(function(run)
        local c = run(TxChunk.fromIterable({ "a", "b", "c" }))
        local seen = {}
        run(TxChunk.map(c, function(x, i)
          seen[#seen + 1] = x .. i
          return x
        end))
        run(TxChunk.filter(c, function(x, i)
          seen[#seen + 1] = x .. i
          return true
        end))
        run(ctx.log("seen " .. table.concat(seen, " ")))
      end)
    end,
    {
      "t=0 seen a1 b2 c3 a1 b2 c3",
      "t=0 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = {
  "get",
  "set",
  "modify",
  "update",
  "append",
  "prepend",
  "appendAll",
  "prependAll",
  "concat",
  "take",
  "drop",
  "slice",
  "map",
  "filter",
  "size",
  "isEmpty",
  "isNonEmpty",
}

describe("TxChunk (§116)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("its lists", function()
    it("copies every list that goes in and comes out", function()
      local input = { 1, 2, n = 2 }
      local c = Effect.runSync(TxChunk.make(input))
      input[1] = 99
      local out = Effect.runSync(TxChunk.get(c))
      assert.are.equal("[1,2]", show(out))
      out[1] = 42
      assert.are.equal("[1,2]", show(Effect.runSync(TxChunk.get(c))))
      local seen
      Effect.runSync(TxChunk.update(c, function(list)
        seen = list
        list[1] = 7
        return list
      end))
      seen[2] = 8
      assert.are.equal("[7,2]", show(Effect.runSync(TxChunk.get(c))))
      local list = { 3, n = 1 }
      local appendAll = TxChunk.appendAll(c, list)
      list[1] = 4
      Effect.runSync(appendAll)
      assert.are.equal("[7,2,3]", show(Effect.runSync(c:get())))
    end)

    it("leaves the committed list as it was when a transaction that appended fails", function()
      local c = Effect.runSync(TxChunk.fromIterable({ 1 }))
      local before = c.ref.value
      local exit = Effect.runSyncExit(Effect.tx(Effect.flatMap(TxChunk.append(c, 2), function()
        return Effect.fail("x")
      end)))
      assert.are.equal('Failure[Fail("x")]', H.exitStr(exit))
      assert.are.equal(before, c.ref.value)
      assert.are.equal("[1]", show(c.ref.value))
      assert.are.equal(0, c.ref.version)
    end)

    it("holds nil elements, counted with n", function()
      local c = Effect.runSync(TxChunk.fromIterable({ nil, 2, n = 2 }))
      Effect.runSync(c:append(nil))
      assert.are.equal("[nil,2,nil]", show(Effect.runSync(c:get())))
      assert.are.equal(3, Effect.runSync(c:size()))
      Effect.runSync(c:prepend(nil))
      assert.are.equal("[nil,nil,2,nil]", show(Effect.runSync(c:get())))
      local count = 0
      Effect.runSync(c:filter(function(a)
        count = count + 1
        return a ~= nil
      end))
      assert.are.equal(4, count)
      assert.are.equal("[2]", show(Effect.runSync(c:get())))
    end)

    it("keeps the version when a change keeps every element", function()
      local c = Effect.runSync(TxChunk.fromIterable({ 1, 2 }))
      Effect.runSync(c:take(5))
      Effect.runSync(c:drop(0))
      Effect.runSync(c:slice(1, 2))
      Effect.runSync(c:appendAll({ n = 0 }))
      Effect.runSync(c:prependAll({}))
      Effect.runSync(c:size())
      assert.are.equal(0, c.ref.version)
      Effect.runSync(c:take(1))
      assert.are.equal(1, c.ref.version)
    end)

    it("makes a TxChunk on a TxRef with makeUnsafe", function()
      local ref = TxRef.makeUnsafe({ 5, n = 1 })
      local c = TxChunk.makeUnsafe(ref)
      assert.are.equal(ref, c.ref)
      assert.are.equal("[5]", show(Effect.runSync(c:get())))
    end)

    it("dies when modify's or update's f returns no list", function()
      local c = Effect.runSync(TxChunk.fromIterable({ 1 }))
      local exit = Effect.runSyncExit(TxChunk.modify(c, function()
        ---@diagnostic disable-next-line: missing-return-value
        return 1
      end))
      assert.are.equal(
        'Failure[Die("TxChunk.modify: f must return the result and the new list")]',
        H.exitStr(exit)
      )
      exit = Effect.runSyncExit(TxChunk.update(c, function()
        ---@diagnostic disable-next-line: return-type-mismatch
        return 5
      end))
      assert.are.equal(
        'Failure[Die("TxChunk.update: f must return a list, got 5")]',
        H.exitStr(exit)
      )
      assert.are.equal("[1]", show(c.ref.value))
    end)
  end)

  describe("Lua's forms", function()
    it("has every function as a method", function()
      local c = Effect.runSync(TxChunk.empty())
      for _, name in ipairs(NAMES) do
        assert.are.equal(TxChunk[name], c[name], name)
      end
    end)

    it("raises at the caller on bad arguments", function()
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txchunk_spec%.lua:%d+: (.*)$")
      end
      for _, name in ipairs(NAMES) do
        local f = TxChunk[name]
        assert.are.equal(
          "TxChunk." .. name .. ": expected a TxChunk, got 1",
          message(function()
            local _ = f(1, {}, 1)
          end),
          name
        )
      end
      local c = Effect.runSync(TxChunk.empty())
      for _, name in ipairs({ "set", "appendAll", "prependAll" }) do
        local f = TxChunk[name]
        assert.are.equal(
          "TxChunk." .. name .. ": expected a list, got 1",
          message(function()
            local _ = f(c, 1)
          end),
          name
        )
      end
      for _, name in ipairs({ "make", "fromIterable" }) do
        local f = TxChunk[name]
        assert.are.equal(
          "TxChunk." .. name .. ": expected a list, got 1",
          message(function()
            local _ = f(1)
          end),
          name
        )
      end
      for _, name in ipairs({ "take", "drop", "slice" }) do
        local f = TxChunk[name]
        assert.are.equal(
          "TxChunk." .. name .. ": expected a number, got x",
          message(function()
            local _ = f(c, "x", 1)
          end),
          name
        )
      end
      for _, name in ipairs({ "modify", "update", "map", "filter" }) do
        local f = TxChunk[name]
        assert.are.equal(
          "TxChunk." .. name .. ": expected a function, got 1",
          message(function()
            local _ = f(c, 1)
          end),
          name
        )
      end
      assert.are.equal(
        "TxChunk.concat: expected a TxChunk, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxChunk.concat(c, 1)
        end)
      )
      assert.are.equal(
        "TxChunk.makeUnsafe: expected a TxRef, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxChunk.makeUnsafe(1)
        end)
      )
      assert.is_false(TxChunk.isTxChunk({ ref = TxRef.makeUnsafe({ n = 0 }) }))
    end)
  end)
end)
