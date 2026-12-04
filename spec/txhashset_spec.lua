-- TxHashSet (specifications/120-more-tx.md §120.6). The expected lines are
-- the ground truth's: the TxHashSet cases of m13-txhash.mjs, with its
-- .out, run under effect@4.1.5 (§122). The cases sort values by their
-- text, as the ground truth does.

local leffect = require("leffect")
local Effect = leffect.Effect
local HashSet = leffect.HashSet
local TxHashSet = require("leffect.txhashset")
local TxRef = require("leffect.txref")
local H = require("spec.stream_helpers")

local show = H.show
local THS = TxHashSet

local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

--- The values sorted by their text, as the ground truth's `srt`.
local function srt(list)
  local n = list.n or #list
  local sorted = { n = n }
  for i = 1, n do
    sorted[i] = list[i]
  end
  table.sort(sorted, function(a, b)
    return tostring(a) < tostring(b)
  end)
  return show(sorted)
end

--- An effect of the set's values, sorted, as the ground truth's `vals`.
local function vals(s)
  return Effect.map(THS.toHashSet(s), function(h)
    return srt(HashSet.toValues(h))
  end)
end

local cases = {
  {
    "TxHashSet: basics",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(THS.make(1, 2, 2, 3))
        local size = run(THS.size(s))
        local has2 = run(THS.has(s, 2))
        local has9 = run(THS.has(s, 9))
        local empty = run(THS.isEmpty(s))
        local nonEmpty = run(THS.isNonEmpty(s))
        run(
          ctx.log(
            "size "
              .. str(size)
              .. " has "
              .. str(has2)
              .. " "
              .. str(has9)
              .. " isEmpty "
              .. str(empty)
              .. " isNonEmpty "
              .. str(nonEmpty)
          )
        )
        run(THS.add(s, 2))
        run(ctx.log("add existing version " .. str(s.ref.version)))
        run(THS.add(s, 4))
        run(ctx.log("add new version " .. str(s.ref.version)))
        local removed1 = run(THS.remove(s, 1))
        local removed9 = run(THS.remove(s, 9))
        run(
          ctx.log(
            "remove 1 "
              .. str(removed1)
              .. " remove 9 "
              .. str(removed9)
              .. " version "
              .. str(s.ref.version)
          )
        )
        local hs = run(THS.toHashSet(s))
        run(
          ctx.log(
            "toHashSet is the ref value "
              .. str(rawequal(hs, s.ref.value))
              .. " values "
              .. srt(HashSet.toValues(hs))
          )
        )
        run(ctx.log("isTxHashSet " .. str(THS.isTxHashSet(s)) .. " " .. str(THS.isTxHashSet(hs))))
        run(THS.clear(s))
        run(THS.clear(s))
        run(
          ctx.log("clear twice version " .. str(s.ref.version) .. " size " .. str(run(THS.size(s))))
        )
      end)
    end,
    {
      "t=0 size 3 has true false isEmpty false isNonEmpty true",
      "t=0 add existing version 0",
      "t=0 add new version 1",
      "t=0 remove 1 true remove 9 false version 2",
      "t=0 toHashSet is the ref value true values [2,3,4]",
      "t=0 isTxHashSet true false",
      "t=0 clear twice version 4 size 0",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashSet: set operations",
    function(ctx)
      return Effect.gen(function(run)
        local a = run(THS.make(1, 2, 3))
        local b = run(THS.fromIterable({ 2, 3, 4 }))
        local u = run(THS.union(a, b))
        local i = run(THS.intersection(a, b))
        local d = run(THS.difference(a, b))
        run(
          ctx.log(
            "union "
              .. run(vals(u))
              .. " intersection "
              .. run(vals(i))
              .. " difference "
              .. run(vals(d))
              .. " a "
              .. run(vals(a))
          )
        )
        run(
          ctx.log(
            "isSubset " .. str(run(THS.isSubset(i, a))) .. " " .. str(run(THS.isSubset(a, b)))
          )
        )
        local m = run(THS.map(a, function(x)
          return x % 2
        end))
        local f = run(THS.filter(a, function(x)
          return x > 1
        end))
        local sum = run(THS.reduce(a, 0, function(acc, x)
          return acc + x
        end))
        run(ctx.log("map " .. run(vals(m)) .. " filter " .. run(vals(f)) .. " reduce " .. str(sum)))
        local some = run(THS.some(a, function(x)
          return x > 2
        end))
        local every = run(THS.every(a, function(x)
          return x > 2
        end))
        run(ctx.log("some " .. str(some) .. " every " .. str(every)))
        local fh = run(THS.fromHashSet(HashSet.make("x")))
        run(ctx.log("fromHashSet " .. run(vals(fh)) .. " empty " .. run(vals(run(THS.empty())))))
      end)
    end,
    {
      "t=0 union [1,2,3,4] intersection [2,3] difference [1] a [1,2,3]",
      "t=0 isSubset true false",
      "t=0 map [0,1] filter [2,3] reduce 6",
      "t=0 some true every false",
      't=0 fromHashSet ["x"] empty []',
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashSet: a waiter woken by adding an existing value",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(THS.make("a"))
        local attempts = 0
        local f = run(Effect.fork(Effect.tx(Effect.gen(function(run2)
          attempts = attempts + 1
          if not run2(THS.has(s, "go")) then
            return run2(Effect.txRetry)
          end
          return "done"
        end))))
        run(Effect.sleep(100))
        run(THS.add(s, "a"))
        run(Effect.sleep(100))
        run(
          ctx.log(
            "after adding an existing value attempts "
              .. str(attempts)
              .. " version "
              .. str(s.ref.version)
          )
        )
        run(THS.remove(s, "zz"))
        run(Effect.sleep(100))
        run(ctx.log("after removing a missing value attempts " .. str(attempts)))
        run(THS.add(s, "go"))
        local joined = run(f:join())
        run(ctx.log("joined " .. joined .. " attempts " .. str(attempts)))
      end)
    end,
    {
      "t=200 after adding an existing value attempts 2 version 0",
      "t=300 after removing a missing value attempts 2",
      "t=300 joined done attempts 3",
      "t=300 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = {
  "add",
  "remove",
  "has",
  "size",
  "isEmpty",
  "isNonEmpty",
  "clear",
  "union",
  "intersection",
  "difference",
  "isSubset",
  "some",
  "every",
  "reduce",
  "map",
  "filter",
  "toHashSet",
}

describe("TxHashSet (§120.6)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, and v4's public field", function()
      local s = Effect.runSync(THS.make("a"))
      for _, name in ipairs(NAMES) do
        assert.are.equal(THS[name], s[name], name)
      end
      assert.is_true(TxRef.isTxRef(s.ref))
      assert.is_true(HashSet.isHashSet(s.ref.value))
    end)

    it("holds nil", function()
      local s = Effect.runSync(THS.make(nil, 1))
      assert.are.equal(2, Effect.runSync(s:size()))
      assert.is_true(Effect.runSync(s:has(nil)))
      assert.is_true(Effect.runSync(s:remove(nil)))
      assert.is_false(Effect.runSync(s:has(nil)))
    end)

    it("reads its arguments as v4 does", function()
      local list = { "a" }
      local fromList = THS.fromIterable(list)
      list[2] = "b"
      assert.are.equal(1, Effect.runSync(Effect.flatMap(fromList, THS.size)))
      local hs = HashSet.make("x")
      local s = Effect.runSync(THS.fromHashSet(hs))
      assert.is_true(rawequal(hs, s.ref.value))
      local made = THS.empty()
      local first = Effect.runSync(made)
      local second = Effect.runSync(made)
      assert.is_false(rawequal(first.ref.value, second.ref.value))
    end)

    it("makes a new empty set at each call of clear", function()
      local s = Effect.runSync(THS.make(1))
      local clear = s:clear()
      Effect.runSync(clear)
      Effect.runSync(clear)
      assert.are.equal(1, s.ref.version)
      Effect.runSync(s:clear())
      assert.are.equal(2, s.ref.version)
    end)

    it("leaves both sets alone in the set operations", function()
      local a = Effect.runSync(THS.make(1, 2))
      local b = Effect.runSync(THS.make(2, 3))
      local av, bv = a.ref.value, b.ref.value
      for _, name in ipairs({ "union", "intersection", "difference" }) do
        local c = Effect.runSync(THS[name](a, b))
        assert.are.equal(true, THS.isTxHashSet(c), name)
        assert.are.equal(false, rawequal(c, a), name)
      end
      assert.is_true(rawequal(av, a.ref.value))
      assert.is_true(rawequal(bv, b.ref.value))
      assert.are.equal(0, a.ref.version)
      assert.are.equal(0, b.ref.version)
    end)

    it("raises at the caller on bad arguments", function()
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txhashset_spec%.lua:%d+: (.*)$")
      end
      local s = Effect.runSync(THS.empty())
      for _, name in ipairs(NAMES) do
        local f = THS[name]
        assert.are.equal(
          "TxHashSet." .. name .. ": expected a TxHashSet, got 1",
          message(function()
            local _ = f(1, s, function() end)
          end),
          name
        )
      end
      for _, case in ipairs({
        { "union", { s, 1 }, "a TxHashSet, got 1" },
        { "intersection", { s, 1 }, "a TxHashSet, got 1" },
        { "difference", { s, 1 }, "a TxHashSet, got 1" },
        { "isSubset", { s, 1 }, "a TxHashSet, got 1" },
        { "some", { s, 1 }, "a function, got 1" },
        { "every", { s, 1 }, "a function, got 1" },
        { "reduce", { s, 0, 1 }, "a function, got 1" },
        { "map", { s, 1 }, "a function, got 1" },
        { "filter", { s, 1 }, "a function, got 1" },
        { "fromIterable", { 1 }, "a list, got 1" },
        { "fromHashSet", { 1 }, "a HashSet, got 1" },
      }) do
        local f = THS[case[1]]
        local args = case[2]
        assert.are.equal(
          "TxHashSet." .. case[1] .. ": expected " .. case[3],
          message(function()
            local _ = f(args[1], args[2], args[3])
          end),
          case[1]
        )
      end
    end)
  end)
end)
