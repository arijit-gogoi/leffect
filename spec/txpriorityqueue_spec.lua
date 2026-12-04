-- TxPriorityQueue (specifications/120-more-tx.md §120.4). The expected
-- lines are the ground truth's: the TxPriorityQueue cases of
-- m13-more.mjs and the cases of m13-pq.mjs and m13-pq2.mjs, with their
-- .out, run under effect@4.1.5 (§122). v4's Order is an order function
-- (decision 192), its Options show as some(x) and none, and its Infinity
-- is math.huge.

local leffect = require("leffect")
local Effect = leffect.Effect
local TxPriorityQueue = require("leffect.txpriorityqueue")
local TxRef = require("leffect.txref")
local H = require("spec.stream_helpers")

local show = H.show
local PQ = TxPriorityQueue

--- v4's `Order.Number`.
local function byNumber(a, b)
  if a < b then
    return -1
  elseif a > b then
    return 1
  end
  return 0
end

--- v4's `Order.mapInput(Order.Number, (x) => x.p)`.
local function byP(a, b)
  return byNumber(a.p, b.p)
end

local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

--- The `t` of each element, joined.
local function ts(list)
  local parts = {}
  for i = 1, list.n do
    parts[i] = list[i].t
  end
  return table.concat(parts)
end

--- Each element as `<p><t>`, joined by spaces.
local function pts(list)
  local parts = {}
  for i = 1, list.n do
    parts[i] = str(list[i].p) .. list[i].t
  end
  return table.concat(parts, " ")
end

local function even(n)
  return n % 2 == 0
end

local cases = {
  {
    "TxPriorityQueue: order",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(PQ.fromIterable(byNumber, { 3, 1, 2 }))
        local all = run(PQ.toArray(q))
        local size = run(PQ.size(q))
        local peek = run(PQ.peek(q))
        local peekOption = run(PQ.peekOption(q))
        run(
          ctx.log(
            "toArray "
              .. show(all)
              .. " size "
              .. str(size)
              .. " peek "
              .. str(peek)
              .. " peekOption "
              .. show(peekOption)
          )
        )
        run(PQ.offer(q, 0))
        run(PQ.offerAll(q, { 5, 4 }))
        run(ctx.log("after offers " .. show(run(PQ.toArray(q)))))
        local take = run(PQ.take(q))
        local takeOption = run(PQ.takeOption(q))
        local upTo = run(PQ.takeUpTo(q, 2))
        run(
          ctx.log(
            "take "
              .. str(take)
              .. " takeOption "
              .. show(takeOption)
              .. " takeUpTo(2) "
              .. show(upTo)
          )
        )
        run(PQ.offerAll(q, { 6, 7, 8, 9 }))
        run(PQ.removeIf(q, even))
        run(ctx.log("removeIf even " .. show(run(PQ.toArray(q)))))
        run(PQ.retainIf(q, function(n)
          return n > 5
        end))
        run(ctx.log("retainIf >5 " .. show(run(PQ.toArray(q)))))
        local takeAll = run(PQ.takeAll(q))
        local empty = run(PQ.isEmpty(q))
        local nonEmpty = run(PQ.isNonEmpty(q))
        local none = run(PQ.takeOption(q))
        local nothing = run(PQ.takeUpTo(q, 3))
        run(
          ctx.log(
            "takeAll "
              .. show(takeAll)
              .. " empty "
              .. str(empty)
              .. " nonEmpty "
              .. str(nonEmpty)
              .. " takeOption "
              .. show(none)
              .. " takeUpTo "
              .. show(nothing)
          )
        )
        local m = run(PQ.make(byNumber, 2, 1))
        local e = run(PQ.empty(byNumber))
        local made = run(PQ.toArray(m))
        local fromEmpty = run(PQ.toArray(e))
        run(
          ctx.log(
            "make "
              .. show(made)
              .. " empty "
              .. show(fromEmpty)
              .. " is "
              .. str(PQ.isTxPriorityQueue(m))
          )
        )
      end)
    end,
    {
      "t=0 toArray [1,2,3] size 3 peek 1 peekOption some(1)",
      "t=0 after offers [0,1,2,3,4,5]",
      "t=0 take 0 takeOption some(1) takeUpTo(2) [2,3]",
      "t=0 removeIf even [5,7,9]",
      "t=0 retainIf >5 [7,9]",
      "t=0 takeAll [7,9] empty true nonEmpty false takeOption none takeUpTo []",
      "t=0 make [1,2] empty [] is true",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxPriorityQueue: equal priorities keep their order",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(PQ.fromIterable(byP, {
          { p = 1, t = "a" },
          { p = 0, t = "b" },
          { p = 1, t = "c" },
          { p = 0, t = "d" },
        }))
        run(PQ.offer(q, { p = 1, t = "e" }))
        run(PQ.offerAll(q, { { p = 0, t = "f" }, { p = 1, t = "g" }, { p = 0, t = "h" } }))
        run(ctx.log("order " .. ts(run(PQ.toArray(q)))))
      end)
    end,
    {
      "t=0 order bdfhaceg",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxPriorityQueue: take waits",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(PQ.empty(byNumber))
        local f = run(Effect.fork(Effect.flatMap(PQ.take(q), function(v)
          return ctx.log("take " .. str(v))
        end)))
        local p = run(Effect.fork(Effect.flatMap(PQ.peek(q), function(v)
          return ctx.log("peek " .. str(v))
        end)))
        run(Effect.sleep(100))
        run(PQ.offerAll(q, { 9, 3 }))
        run(f:join())
        run(p:join())
        run(ctx.log("left " .. show(run(PQ.toArray(q)))))
      end)
    end,
    {
      "t=100 take 3",
      "t=100 peek 9",
      "t=100 left [9]",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxPriorityQueue: versions",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(PQ.fromIterable(byNumber, {}))
        local function say(what)
          return ctx.log(what .. " " .. str(q.ref.version))
        end
        local function always()
          return true
        end
        local function never()
          return false
        end
        run(say("new"))
        run(PQ.takeAll(q))
        run(say("takeAll on empty"))
        run(PQ.takeOption(q))
        run(say("takeOption on empty"))
        run(PQ.takeUpTo(q, 3))
        run(say("takeUpTo on empty"))
        run(PQ.offerAll(q, {}))
        run(say("offerAll of nothing on empty"))
        run(PQ.removeIf(q, always))
        run(say("removeIf on empty"))
        run(PQ.retainIf(q, always))
        run(say("retainIf on empty"))
        run(PQ.size(q))
        run(PQ.isEmpty(q))
        run(PQ.peekOption(q))
        run(PQ.toArray(q))
        run(say("reads"))
        run(PQ.offerAll(q, { 2, 1, 3 }))
        run(say("offerAll"))
        run(PQ.offerAll(q, {}))
        run(say("offerAll of nothing"))
        run(PQ.takeUpTo(q, 0))
        run(say("takeUpTo 0"))
        run(PQ.takeUpTo(q, -1))
        run(say("takeUpTo -1"))
        run(PQ.removeIf(q, never))
        run(say("removeIf of nothing"))
        run(PQ.retainIf(q, always))
        run(say("retainIf of everything"))
        run(PQ.takeOption(q))
        run(ctx.log("takeOption " .. str(q.ref.version) .. " " .. show(run(PQ.toArray(q)))))
        run(PQ.peek(q))
        run(say("peek"))
        run(PQ.takeUpTo(q, 5))
        run(say("takeUpTo past the end"))
        run(PQ.takeAll(q))
        run(say("takeAll on emptied"))
        run(PQ.offer(q, 4))
        run(PQ.retainIf(q, never))
        run(say("offer, retainIf of nothing"))
        run(PQ.takeAll(q))
        run(say("takeAll after"))
        run(PQ.offer(q, 4))
        run(PQ.take(q))
        run(say("offer, take"))
        run(PQ.takeAll(q))
        run(say("takeAll after take"))
        run(PQ.offerAll(q, { 1, 2 }))
        run(PQ.takeAll(q))
        run(say("offerAll, takeAll"))
        run(PQ.takeAll(q))
        run(say("takeAll again"))
      end)
    end,
    {
      "t=0 new 0",
      "t=0 takeAll on empty 0",
      "t=0 takeOption on empty 0",
      "t=0 takeUpTo on empty 0",
      "t=0 offerAll of nothing on empty 0",
      "t=0 removeIf on empty 0",
      "t=0 retainIf on empty 0",
      "t=0 reads 0",
      "t=0 offerAll 1",
      "t=0 offerAll of nothing 2",
      "t=0 takeUpTo 0 2",
      "t=0 takeUpTo -1 2",
      "t=0 removeIf of nothing 3",
      "t=0 retainIf of everything 4",
      "t=0 takeOption 5 [2,3]",
      "t=0 peek 5",
      "t=0 takeUpTo past the end 6",
      "t=0 takeAll on emptied 6",
      "t=0 offer, retainIf of nothing 8",
      "t=0 takeAll after 8",
      "t=0 offer, take 10",
      "t=0 takeAll after take 10",
      "t=0 offerAll, takeAll 12",
      "t=0 takeAll again 12",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxPriorityQueue: counts",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(PQ.fromIterable(byNumber, { 1, 2, 3, 4, 5, 6, 7 }))
        for _, n in ipairs({
          { 2.5, "2.5" },
          { -1, "-1" },
          { 0 / 0, "NaN" },
          { 0.5, "0.5" },
          { math.huge, "Infinity" },
        }) do
          local taken = run(PQ.takeUpTo(q, n[1]))
          run(
            ctx.log(
              "takeUpTo " .. n[2] .. " " .. show(taken) .. " left " .. show(run(PQ.toArray(q)))
            )
          )
        end
      end)
    end,
    {
      "t=0 takeUpTo 2.5 [1,2] left [3,4,5,6,7]",
      "t=0 takeUpTo -1 [] left [3,4,5,6,7]",
      "t=0 takeUpTo NaN [] left [3,4,5,6,7]",
      "t=0 takeUpTo 0.5 [] left [3,4,5,6,7]",
      "t=0 takeUpTo Infinity [3,4,5,6,7] left []",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxPriorityQueue: a long stable sort",
    function(ctx)
      return Effect.gen(function(run)
        local items = { n = 30 }
        for i = 0, 29 do
          items[i + 1] = { p = (i * 7) % 4, t = string.char(65 + i) }
        end
        local q = run(PQ.fromIterable(byP, items))
        run(ctx.log("fromIterable " .. pts(run(PQ.toArray(q)))))
        local more = { n = 12 }
        for i = 0, 11 do
          more[i + 1] = { p = (i * 5) % 4, t = string.char(97 + i) }
        end
        run(PQ.offerAll(q, more))
        run(ctx.log("offerAll " .. pts(run(PQ.toArray(q)))))
      end)
    end,
    {
      "t=0 fromIterable 0A 0E 0I 0M 0Q 0U 0Y 0] 1D 1H 1L 1P 1T 1X 1\\ 2C 2G 2K 2O 2S 2W 2[ 3B 3F 3J 3N 3R 3V 3Z 3^",
      "t=0 offerAll 0A 0E 0I 0M 0Q 0U 0Y 0] 0a 0e 0i 1D 1H 1L 1P 1T 1X 1\\ 1b 1f 1j 2C 2G 2K 2O 2S 2W 2[ 2c 2g 2k "
        .. "3B 3F 3J 3N 3R 3V 3Z 3^ 3d 3h 3l",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxPriorityQueue: when arguments are read",
    function(ctx)
      return Effect.gen(function(run)
        local list = { 3, 1 }
        local make = PQ.fromIterable(byNumber, list)
        list[3] = 0
        local q = run(make)
        local more = { 5 }
        local offer = PQ.offerAll(q, more)
        more[2] = 4
        run(offer)
        run(ctx.log("toArray " .. show(run(PQ.toArray(q)))))
        local a = run(PQ.toArray(q))
        a[a.n + 1] = 99
        a.n = a.n + 1
        local b = run(PQ.takeAll(q))
        b[b.n + 1] = 98
        b.n = b.n + 1
        run(ctx.log("copies " .. show(run(PQ.toArray(q))) .. " " .. show(a) .. " " .. show(b)))
      end)
    end,
    {
      "t=0 toArray [1,3,5]",
      "t=0 copies [] [1,3,5,99] [1,3,5,98]",
      "t=0 end Success(nil)",
    },
  },
  {
    -- m13-pq2: v4's retainIf passes the index from 0, which is 1 here.
    "TxPriorityQueue: predicate arguments",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(PQ.fromIterable(byNumber, { 10, 20, 30 }))
        local kept = { n = 0 }
        run(PQ.retainIf(q, function(...)
          kept.n = kept.n + 1
          kept[kept.n] = { n = select("#", ...), ... }
          return select(2, ...) ~= 2
        end))
        local removed = { n = 0 }
        run(PQ.removeIf(q, function(...)
          removed.n = removed.n + 1
          removed[removed.n] = { n = select("#", ...), ... }
          return false
        end))
        local left = run(PQ.toArray(q))
        run(
          ctx.log(
            "retainIf " .. show(kept) .. " removeIf " .. show(removed) .. " left " .. show(left)
          )
        )
      end)
    end,
    {
      "t=0 retainIf [[10,1],[20,2],[30,3]] removeIf [[10],[30]] left [10,30]",
      "t=0 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = {
  "size",
  "isEmpty",
  "isNonEmpty",
  "peek",
  "peekOption",
  "offer",
  "offerAll",
  "take",
  "takeAll",
  "takeOption",
  "takeUpTo",
  "removeIf",
  "retainIf",
  "toArray",
}

describe("TxPriorityQueue (§120.4)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, and v4's public fields", function()
      local q = Effect.runSync(PQ.make(byNumber, 2, 1))
      for _, name in ipairs(NAMES) do
        assert.are.equal(PQ[name], q[name], name)
      end
      assert.are.equal(byNumber, q.ord)
      assert.is_true(TxRef.isTxRef(q.ref))
      assert.are.equal("[1,2]", show(q.ref.value))
      assert.are.equal("some(1)", show(Effect.runSync(q:peekOption())))
    end)

    it("keeps nil out of the way of n", function()
      local q = Effect.runSync(PQ.make(function(a, b)
        return byNumber(a or 0, b or 0)
      end, 2, nil, 1))
      assert.are.equal("[nil,1,2]", show(Effect.runSync(q:toArray())))
      assert.are.equal(3, Effect.runSync(q:size()))
      assert.are.equal("some(nil)", show(Effect.runSync(q:takeOption())))
      assert.are.equal("[1,2]", show(Effect.runSync(q:toArray())))
    end)

    it("shares one empty list, which a write never changes", function()
      local a = Effect.runSync(PQ.empty(byNumber))
      local b = Effect.runSync(PQ.fromIterable(byNumber, {}))
      assert.are.equal(a.ref.value, b.ref.value)
      Effect.runSync(a:offer(1))
      Effect.runSync(a:takeAll())
      assert.are.equal(a.ref.value, b.ref.value)
      assert.are.equal(0, b.ref.value.n)
      assert.is_nil(b.ref.value[1])
    end)

    it("dies when the order function raises, and leaves the queue as it was", function()
      local q = Effect.runSync(PQ.make(function(a, b)
        if a == "x" or b == "x" then
          error("bad order", 0)
        end
        return byNumber(a, b)
      end, 1, 2))
      local exit = Effect.runSyncExit(q:offer("x"))
      assert.are.equal('Failure[Die("bad order")]', H.exitStr(exit))
      assert.are.equal("[1,2]", show(Effect.runSync(q:toArray())))
      assert.are.equal(0, q.ref.version)
    end)

    it("raises at the caller on bad arguments", function()
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txpriorityqueue_spec%.lua:%d+: (.*)$")
      end
      for _, name in ipairs(NAMES) do
        local f = PQ[name]
        assert.are.equal(
          "TxPriorityQueue." .. name .. ": expected a TxPriorityQueue, got 1",
          message(function()
            local _ = f(1, {})
          end),
          name
        )
      end
      for _, name in ipairs({ "empty", "fromIterable", "make" }) do
        local f = PQ[name]
        assert.are.equal(
          "TxPriorityQueue." .. name .. ": expected a function, got 1",
          message(function()
            local _ = f(1, {})
          end),
          name
        )
      end
      local q = Effect.runSync(PQ.empty(byNumber))
      for _, case in ipairs({
        { "fromIterable", PQ.fromIterable, byNumber, "a list" },
        { "offerAll", PQ.offerAll, q, "a list" },
        { "takeUpTo", PQ.takeUpTo, q, "a number" },
        { "removeIf", PQ.removeIf, q, "a function" },
        { "retainIf", PQ.retainIf, q, "a function" },
      }) do
        assert.are.equal(
          "TxPriorityQueue." .. case[1] .. ": expected " .. case[4] .. ", got true",
          message(function()
            ---@diagnostic disable-next-line: param-type-mismatch
            local _ = case[2](case[3], true)
          end),
          case[1]
        )
      end
    end)
  end)
end)
