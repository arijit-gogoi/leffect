-- TxHashMap (specifications/120-more-tx.md §120.5). The expected lines are
-- the ground truth's: the TxHashMap cases of m13-txhash.mjs, with its
-- .out, run under effect@4.1.5 (§122). v4's Options show as some(x) and
-- none, its undefined as nil, and the cases sort entries by their keys'
-- text, as the ground truth does. One line differs: flatMap's "z" gets the
-- value of the last entry visited, which is c in Leffect's order, and b in
-- v4's (decision 196).

local leffect = require("leffect")
local Effect = leffect.Effect
local HashMap = leffect.HashMap
local Option = leffect.Option
local Result = leffect.Result
local TxHashMap = require("leffect.txhashmap")
local TxRef = require("leffect.txref")
local H = require("spec.stream_helpers")

local show = H.show
local THM = TxHashMap

local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

--- The entries sorted by their keys' text, as the ground truth's `ents`.
local function ents(list)
  local sorted = { n = list.n }
  for i = 1, list.n do
    sorted[i] = list[i]
  end
  table.sort(sorted, function(a, b)
    return tostring(a[1]) < tostring(b[1])
  end)
  return show(sorted)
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

local cases = {
  {
    "TxHashMap: basics",
    function(ctx)
      return Effect.gen(function(run)
        local m = run(THM.make({ "a", 1 }, { "b", 2 }))
        local a = run(THM.get(m, "a"))
        local x = run(THM.get(m, "x"))
        local has = run(THM.has(m, "b"))
        run(ctx.log("get " .. show(a) .. " missing " .. show(x) .. " has " .. str(has)))
        local size = run(THM.size(m))
        local empty = run(THM.isEmpty(m))
        local nonEmpty = run(THM.isNonEmpty(m))
        run(
          ctx.log(
            "size " .. str(size) .. " isEmpty " .. str(empty) .. " isNonEmpty " .. str(nonEmpty)
          )
        )
        run(THM.set(m, "c", 3))
        local entries = run(THM.entries(m))
        local keys = run(THM.keys(m))
        local values = run(THM.values(m))
        run(
          ctx.log("entries " .. ents(entries) .. " keys " .. srt(keys) .. " values " .. srt(values))
        )
        local toEntries = run(THM.toEntries(m))
        local toValues = run(THM.toValues(m))
        run(ctx.log("toEntries " .. ents(toEntries) .. " toValues " .. srt(toValues)))
        local removedA = run(THM.remove(m, "a"))
        local removedX = run(THM.remove(m, "x"))
        run(
          ctx.log(
            "remove a "
              .. str(removedA)
              .. " remove x "
              .. str(removedX)
              .. " version "
              .. str(m.ref.version)
          )
        )
        local snap = run(THM.snapshot(m))
        run(
          ctx.log(
            "snapshot is the ref value "
              .. str(rawequal(snap, m.ref.value))
              .. " isHashMap "
              .. str(HashMap.isHashMap(snap))
          )
        )
        run(
          ctx.log(
            "isTxHashMap "
              .. str(THM.isTxHashMap(m))
              .. " "
              .. str(THM.isTxHashMap(snap))
              .. " "
              .. str(THM.isTxHashMap(m.ref))
          )
        )
        run(THM.clear(m))
        run(ctx.log("clear size " .. str(run(THM.size(m))) .. " version " .. str(m.ref.version)))
        run(THM.clear(m))
        run(ctx.log("clear again version " .. str(m.ref.version)))
        local e = run(THM.empty())
        run(ctx.log("empty size " .. str(run(THM.size(e))) .. " version " .. str(e.ref.version)))
      end)
    end,
    {
      "t=0 get some(1) missing none has true",
      "t=0 size 2 isEmpty false isNonEmpty true",
      't=0 entries [["a",1],["b",2],["c",3]] keys ["a","b","c"] values [1,2,3]',
      't=0 toEntries [["a",1],["b",2],["c",3]] toValues [1,2,3]',
      "t=0 remove a true remove x false version 2",
      "t=0 snapshot is the ref value true isHashMap true",
      "t=0 isTxHashMap true false false",
      "t=0 clear size 0 version 3",
      "t=0 clear again version 4",
      "t=0 empty size 0 version 0",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashMap: versions of set",
    function(ctx)
      return Effect.gen(function(run)
        local o = { x = 1 }
        local m = run(THM.make({ "a", 1 }, { "o", o }))
        run(THM.set(m, "a", 1))
        run(ctx.log("same value version " .. str(m.ref.version)))
        run(THM.set(m, "o", o))
        run(ctx.log("same object version " .. str(m.ref.version)))
        run(THM.set(m, "o", { x = 1 }))
        run(ctx.log("equal object version " .. str(m.ref.version)))
        run(THM.set(m, "a", 2))
        run(ctx.log("new value version " .. str(m.ref.version)))
      end)
    end,
    {
      "t=0 same value version 0",
      "t=0 same object version 0",
      "t=0 equal object version 1",
      "t=0 new value version 2",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashMap: modify and modifyAt",
    function(ctx)
      return Effect.gen(function(run)
        local m = run(THM.make({ "a", 1 }))
        local function plus10(v)
          return v + 10
        end
        local present = run(THM.modify(m, "a", plus10))
        run(ctx.log("modify present " .. show(present) .. " now " .. show(run(THM.get(m, "a")))))
        local missing = run(THM.modify(m, "x", plus10))
        run(ctx.log("modify missing " .. show(missing) .. " version " .. str(m.ref.version)))
        local added = run(THM.modifyAt(m, "x", function()
          return Option.some(0)
        end))
        run(ctx.log("modifyAt add " .. show(added) .. " entries " .. ents(run(THM.entries(m)))))
        local removed = run(THM.modifyAt(m, "a", function()
          return Option.none()
        end))
        run(
          ctx.log("modifyAt remove " .. show(removed) .. " entries " .. ents(run(THM.entries(m))))
        )
        local v = m.ref.version
        run(THM.modifyAt(m, "zz", function()
          return Option.none()
        end))
        run(ctx.log("modifyAt none on missing changes version " .. str(m.ref.version ~= v)))
      end)
    end,
    {
      "t=0 modify present some(1) now some(11)",
      "t=0 modify missing none version 1",
      't=0 modifyAt add nil entries [["a",11],["x",0]]',
      't=0 modifyAt remove nil entries [["x",0]]',
      "t=0 modifyAt none on missing changes version false",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashMap: a waiter woken by a same-value set, not by size",
    function(ctx)
      return Effect.gen(function(run)
        local m = run(THM.make({ "a", 1 }))
        local attempts = 0
        local f = run(Effect.fork(Effect.tx(Effect.gen(function(run2)
          attempts = attempts + 1
          local v = run2(THM.get(m, "go"))
          run2(ctx.log("attempt " .. str(attempts) .. " sees " .. show(v)))
          if v._tag == "None" then
            return run2(Effect.txRetry)
          end
          return v.value
        end))))
        run(Effect.sleep(100))
        run(THM.size(m))
        run(THM.get(m, "a"))
        run(THM.has(m, "a"))
        run(Effect.sleep(100))
        run(ctx.log("after reads attempts " .. str(attempts)))
        run(THM.set(m, "a", 1))
        run(Effect.sleep(100))
        run(
          ctx.log(
            "after same-value set attempts " .. str(attempts) .. " version " .. str(m.ref.version)
          )
        )
        run(THM.remove(m, "missing"))
        run(Effect.sleep(100))
        run(ctx.log("after remove of a missing key attempts " .. str(attempts)))
        run(THM.modify(m, "missing", function(x)
          return x
        end))
        run(Effect.sleep(100))
        run(ctx.log("after modify of a missing key attempts " .. str(attempts)))
        run(THM.set(m, "go", "yes"))
        local joined = run(f:join())
        run(ctx.log("joined " .. joined .. " attempts " .. str(attempts)))
      end)
    end,
    {
      "t=0 attempt 1 sees none",
      "t=200 after reads attempts 1",
      "t=200 attempt 2 sees none",
      "t=300 after same-value set attempts 2 version 0",
      "t=400 after remove of a missing key attempts 2",
      "t=500 after modify of a missing key attempts 2",
      't=500 attempt 3 sees some("yes")',
      "t=500 joined yes attempts 3",
      "t=500 end Success(nil)",
    },
  },
  {
    "TxHashMap: derived maps",
    function(ctx)
      return Effect.gen(function(run)
        local m = run(THM.make({ "a", 1 }, { "b", 2 }, { "c", 3 }))
        local mm = run(THM.map(m, function(v, k)
          return k .. v
        end))
        local mapped = ents(run(THM.entries(mm)))
        local source = ents(run(THM.entries(m)))
        run(ctx.log("map " .. mapped .. " new " .. str(mm ~= m) .. " source " .. source))
        local fm = run(THM.filter(m, function(v)
          return v ~= 2
        end))
        run(ctx.log("filter " .. ents(run(THM.entries(fm)))))
        local fmm = run(THM.filterMap(m, function(v)
          if v > 1 then
            return Result.succeed(v * 10)
          end
          return Result.fail("x")
        end))
        run(ctx.log("filterMap " .. ents(run(THM.entries(fmm)))))
        local om = run(THM.make({ "a", Option.some(1) }, { "b", Option.none() }))
        local cm = run(THM.compact(om))
        run(ctx.log("compact " .. ents(run(THM.entries(cm)))))
        local flat = run(THM.flatMap(m, function(v, k)
          return THM.make({ k .. k, v }, { "z", v })
        end))
        run(ctx.log("flatMap " .. ents(run(THM.entries(flat)))))
        run(ctx.log("reduce " .. str(run(THM.reduce(m, 0, function(acc, v)
          return acc + v
        end)))))
        local hasBy = run(THM.hasBy(m, function(v, k)
          return k == "b" and v == 2
        end))
        local some = run(THM.some(m, function(v)
          return v > 2
        end))
        local every = run(THM.every(m, function(v)
          return v > 0
        end))
        run(ctx.log("hasBy " .. str(hasBy) .. " some " .. str(some) .. " every " .. str(every)))
        local found = run(THM.findFirst(m, function(v)
          return v == 3
        end))
        run(ctx.log("findFirst " .. show(found)))
        local seen = {}
        run(THM.forEach(m, function(v, k)
          return Effect.sync(function()
            seen[#seen + 1] = k .. v
          end)
        end))
        run(ctx.log("forEach " .. srt(seen)))
        run(THM.union(m, HashMap.make({ "a", 100 }, { "d", 4 })))
        run(ctx.log("union " .. ents(run(THM.entries(m)))))
        run(THM.setMany(m, { { "e", 5 }, { "a", 1 } }))
        run(THM.removeMany(m, { "b", "c", "x" }))
        run(ctx.log("setMany removeMany " .. ents(run(THM.entries(m)))))
      end)
    end,
    {
      't=0 map [["a","a1"],["b","b2"],["c","c3"]] new true source [["a",1],["b",2],["c",3]]',
      't=0 filter [["a",1],["c",3]]',
      't=0 filterMap [["b",20],["c",30]]',
      't=0 compact [["a",1]]',
      't=0 flatMap [["aa",1],["bb",2],["cc",3],["z",3]]',
      "t=0 reduce 6",
      "t=0 hasBy true some true every true",
      't=0 findFirst some(["c",3])',
      't=0 forEach ["a1","b2","c3"]',
      't=0 union [["a",100],["b",2],["c",3],["d",4]]',
      't=0 setMany removeMany [["a",1],["d",4],["e",5]]',
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashMap: hashes",
    function(ctx)
      return Effect.gen(function(run)
        local m = run(THM.make({ "a", 1 }))
        local got = run(THM.getHash(m, "a", 12345))
        local has = run(THM.hasHash(m, "a", 12345))
        run(ctx.log("getHash wrong " .. show(got) .. " hasHash wrong " .. str(has)))
      end)
    end,
    {
      "t=0 getHash wrong none hasHash wrong false",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashMap: when arguments are read",
    function(ctx)
      return Effect.gen(function(run)
        local arr = { { "a", 1 } }
        local eff = THM.fromIterable(arr)
        arr[2] = { "b", 2 }
        local m = run(eff)
        run(ctx.log("fromIterable reads at the call: size " .. str(run(THM.size(m)))))
        local p = { "k", 1 }
        local eff2 = THM.make(p)
        p[2] = 2
        local m2 = run(eff2)
        run(ctx.log("make reads at the run: " .. show(run(THM.get(m2, "k")))))
        run(THM.set(m, "b", 2))
        local ks = { "a" }
        local eff3 = THM.removeMany(m, ks)
        ks[2] = "b"
        run(eff3)
        run(ctx.log("removeMany reads at the call: " .. ents(run(THM.entries(m)))))
        local es = { { "c", 3 } }
        local eff4 = THM.setMany(m, es)
        es[2] = { "d", 4 }
        run(eff4)
        run(ctx.log("setMany reads at the call: " .. ents(run(THM.entries(m)))))
      end)
    end,
    {
      "t=0 fromIterable reads at the call: size 1",
      "t=0 make reads at the run: some(2)",
      't=0 removeMany reads at the call: [["b",2]]',
      't=0 setMany reads at the call: [["b",2],["c",3]]',
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashMap: forEach outside and inside a transaction",
    function(ctx)
      return Effect.gen(function(run)
        local m = run(THM.make({ "a", 1 }))
        local r = run(TxRef.make(0))
        local ex = run(Effect.exit(Effect.tx(Effect.gen(function(run2)
          run2(THM.forEach(m, function(v)
            return TxRef.set(r, v)
          end))
          return run2(Effect.fail("boom"))
        end))))
        local value = run(TxRef.get(r))
        run(
          ctx.log(
            "failing tx rolls back the forEach writes: r=" .. str(value) .. " " .. H.exitStr(ex)
          )
        )
      end)
    end,
    {
      't=0 failing tx rolls back the forEach writes: r=0 Failure[Fail("boom")]',
      "t=0 end Success(nil)",
    },
  },
  {
    "TxHashMap: atomic transfer",
    function(ctx)
      return Effect.gen(function(run)
        local from = run(THM.make({ "x", 10 }))
        local to = run(THM.empty())
        run(Effect.tx(Effect.gen(function(run2)
          local v = run2(THM.get(from, "x"))
          run2(THM.remove(from, "x"))
          run2(THM.set(
            to,
            "x",
            Option.getOrElse(v, function()
              return 0
            end)
          ))
        end)))
        run(
          ctx.log("from " .. ents(run(THM.entries(from))) .. " to " .. ents(run(THM.entries(to))))
        )
      end)
    end,
    {
      't=0 from [] to [["x",10]]',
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
  "getHash",
  "has",
  "hasHash",
  "set",
  "remove",
  "clear",
  "size",
  "isEmpty",
  "isNonEmpty",
  "modify",
  "modifyAt",
  "keys",
  "values",
  "entries",
  "toValues",
  "toEntries",
  "snapshot",
  "union",
  "removeMany",
  "setMany",
  "map",
  "filter",
  "filterMap",
  "compact",
  "reduce",
  "hasBy",
  "findFirst",
  "some",
  "every",
  "forEach",
  "flatMap",
}

describe("TxHashMap (§120.5)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, and v4's public field", function()
      local m = Effect.runSync(THM.make({ "a", 1 }))
      for _, name in ipairs(NAMES) do
        assert.are.equal(THM[name], m[name], name)
      end
      assert.is_true(TxRef.isTxRef(m.ref))
      assert.is_true(HashMap.isHashMap(m.ref.value))
      assert.are.equal(1, HashMap.getUnsafe(m.ref.value, "a"))
    end)

    it("holds nil keys and values", function()
      local m = Effect.runSync(THM.empty())
      Effect.runSync(m:set(nil, 1))
      Effect.runSync(m:set("k", nil))
      assert.are.equal("some(1)", show(Effect.runSync(m:get(nil))))
      assert.are.equal("some(nil)", show(Effect.runSync(m:get("k"))))
      assert.are.equal(2, Effect.runSync(m:size()))
      assert.is_true(Effect.runSync(m:remove(nil)))
      assert.is_false(Effect.runSync(m:has(nil)))
    end)

    it("finds a key by the caller's hash", function()
      local KeyMT = {}
      KeyMT.__hash = function(self)
        return self.h
      end
      KeyMT.__equals = function(self, that)
        return getmetatable(that) == KeyMT and that.id == self.id
      end
      local key = setmetatable({ id = 5, h = 77 }, KeyMT)
      local m = Effect.runSync(THM.make({ key, "v" }))
      assert.are.equal('some("v")', show(Effect.runSync(m:getHash(key, 77))))
      assert.are.equal("none", show(Effect.runSync(m:getHash(key, 78))))
      assert.is_true(Effect.runSync(m:hasHash(key, 77)))
      assert.is_false(Effect.runSync(m:hasHash(key, 78)))
    end)

    it("makes a new empty map at each call of clear, and reads only in size", function()
      local m = Effect.runSync(THM.make({ "a", 1 }))
      local clear = m:clear()
      Effect.runSync(clear)
      local version = m.ref.version
      Effect.runSync(clear)
      assert.are.equal(version, m.ref.version)
      Effect.runSync(m:clear())
      assert.are.equal(version + 1, m.ref.version)
      Effect.runSync(m:size())
      Effect.runSync(m:isNonEmpty())
      assert.are.equal(version + 1, m.ref.version)
    end)

    it(
      "leaves the map alone when a derived map is made, and makes the new one in the transaction",
      function()
        local m = Effect.runSync(THM.make({ "a", 1 }, { "b", 2 }))
        local before = m.ref.value
        local exit = Effect.runSyncExit(Effect.tx(Effect.flatMap(
          m:map(function(v)
            return v * 2
          end),
          function(mm)
            return Effect.flatMap(mm:set("c", 3), function()
              return Effect.fail(mm)
            end)
          end
        )))
        assert.are.equal("Failure", exit._tag)
        assert.is_true(rawequal(before, m.ref.value))
        assert.are.equal(0, m.ref.version)
        local mm = exit.cause.reasons[1].error
        assert.is_true(THM.isTxHashMap(mm))
        assert.are.equal(2, HashMap.size(mm.ref.value))
      end
    )

    it("dies on a result of the wrong kind", function()
      local m = Effect.runSync(THM.make({ "a", 1 }))
      local function die(effect)
        return H.exitStr(Effect.runSyncExit(effect))
      end
      assert.are.equal(
        'Failure[Die("TxHashMap.modifyAt: f must return an Option, got 5")]',
        die(m:modifyAt("a", function()
          return 5
        end))
      )
      assert.are.equal(
        'Failure[Die("TxHashMap.forEach: f must return an effect, got 5")]',
        die(m:forEach(function()
          return 5
        end))
      )
      assert.are.equal(
        'Failure[Die("TxHashMap.flatMap: f must return an effect, got 5")]',
        die(m:flatMap(function()
          return 5
        end))
      )
      assert.are.equal(
        'Failure[Die("TxHashMap.flatMap: f\'s effect must succeed with a TxHashMap, got 5")]',
        die(m:flatMap(function()
          return Effect.succeed(5)
        end))
      )
      assert.are.equal(1, HashMap.getUnsafe(m.ref.value, "a"))
    end)

    it("raises at the caller on bad arguments", function()
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txhashmap_spec%.lua:%d+: (.*)$")
      end
      for _, name in ipairs(NAMES) do
        local f = THM[name]
        assert.are.equal(
          "TxHashMap." .. name .. ": expected a TxHashMap, got 1",
          message(function()
            local _ = f(1, "k", 1)
          end),
          name
        )
      end
      local m = Effect.runSync(THM.empty())
      for _, case in ipairs({
        { "modify", { m, "k", 1 }, "a function, got 1" },
        { "modifyAt", { m, "k", 1 }, "a function, got 1" },
        { "map", { m, 1 }, "a function, got 1" },
        { "filter", { m, 1 }, "a function, got 1" },
        { "filterMap", { m, 1 }, "a function, got 1" },
        { "reduce", { m, 0, 1 }, "a function, got 1" },
        { "hasBy", { m, 1 }, "a function, got 1" },
        { "findFirst", { m, 1 }, "a function, got 1" },
        { "some", { m, 1 }, "a function, got 1" },
        { "every", { m, 1 }, "a function, got 1" },
        { "forEach", { m, 1 }, "a function, got 1" },
        { "flatMap", { m, 1 }, "a function, got 1" },
        { "getHash", { m, "k", "h" }, "a number, got h" },
        { "hasHash", { m, "k", "h" }, "a number, got h" },
        { "union", { m, 1 }, "a HashMap, got 1" },
        { "removeMany", { m, 1 }, "a list, got 1" },
        { "setMany", { m, 1 }, "a list, got 1" },
        { "setMany", { m, { { "a", 1 }, 2 } }, "a pair, got 2" },
        { "fromIterable", { 1 }, "a list, got 1" },
        { "fromIterable", { { { "a", 1 }, 2 } }, "a pair, got 2" },
        { "make", { { "a", 1 }, 2 }, "a pair, got 2" },
      }) do
        local f = THM[case[1]]
        local args = case[2]
        assert.are.equal(
          "TxHashMap." .. case[1] .. ": expected " .. case[3],
          message(function()
            local _ = f(args[1], args[2], args[3])
          end),
          case[1]
        )
      end
    end)
  end)
end)
