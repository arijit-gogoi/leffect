-- HashMap (specifications/118-hashmap.md §118). The expected lines are the
-- ground truth's: m13-hashmap.mjs, m13-hashmap2.mjs and m13-hashmap3.mjs,
-- with their .out, run under effect@4.1.5 (§122). v4's undefined and null
-- are both nil (§112.6), and v4's JSON of an Option is its text here.
-- Strings of one letter hash to consecutive numbers here, so they visit
-- in alphabetical order, as in the ground truth's lines.

local leffect = require("leffect")
local Effect, Equal, Hash, HashMap, HashSet, Option, Result =
  leffect.Effect,
  leffect.Equal,
  leffect.Hash,
  leffect.HashMap,
  leffect.HashSet,
  leffect.Option,
  leffect.Result
local fmt = require("leffect.format")

local show = fmt.format

local NEG_ZERO = tonumber("-0.0")
assert(1 / NEG_ZERO < 0)

-- A key with a chosen hash, equal to the keys with its id, as the ground
-- truth's `K(id, h)`.
local KeyMT = {}
KeyMT.__hash = function(self)
  return self.h
end
KeyMT.__equals = function(self, that)
  return getmetatable(that) == KeyMT and that.id == self.id
end
KeyMT.__tostring = function(self)
  return "K" .. self.id
end

local function K(id, h)
  return setmetatable({ id = id, h = h or id }, KeyMT)
end

local function ids(m)
  local entries = HashMap.toEntries(m)
  local out = {}
  for i = 1, entries.n do
    out[i] = show(entries[i][1]) .. "=" .. show(entries[i][2])
  end
  return table.concat(out, " ")
end

local function values(m)
  local list = HashMap.toValues(m)
  local out = {}
  for i = 1, list.n do
    out[i] = show(list[i])
  end
  return table.concat(out, " ")
end

local function str(value)
  return tostring(value)
end

local function same(a, b)
  return str(rawequal(a, b))
end

local cases = {
  -- m13-hashmap.out
  {
    "order: hashes by 5-bit fragments, low bits first",
    function(say)
      local hs = { 33, 1, 0, 32, 2, 1024, 31, 1056, 65, 2147483646, 1073741824 }
      local m = HashMap.empty()
      for _, h in ipairs(hs) do
        m = HashMap.set(m, K(h), h)
      end
      say("order " .. ids(m))
      local list, reversed = {}, {}
      for i, h in ipairs(hs) do
        list[i] = { K(h), h }
        reversed[#hs + 1 - i] = { K(h), h }
      end
      say("fromIterable " .. ids(HashMap.fromIterable(list)))
      say("reversed insert " .. ids(HashMap.fromIterable(reversed)))
      local keys = HashMap.keys(m)
      local out = {}
      for i = 1, keys.n do
        out[i] = show(keys[i].id)
      end
      say("keys " .. table.concat(out, " "))
      say("values " .. values(m))
    end,
    {
      "order K0=0 K1073741824=1073741824 K1024=1024 K32=32 K1056=1056 K1=1 K33=33 K65=65 K2=2"
        .. " K2147483646=2147483646 K31=31",
      "fromIterable K0=0 K1073741824=1073741824 K1024=1024 K32=32 K1056=1056 K1=1 K33=33 K65=65 K2=2"
        .. " K2147483646=2147483646 K31=31",
      "reversed insert K0=0 K1073741824=1073741824 K1024=1024 K32=32 K1056=1056 K1=1 K33=33 K65=65 K2=2"
        .. " K2147483646=2147483646 K31=31",
      "keys 0 1073741824 1024 32 1056 1 33 65 2 2147483646 31",
      "values 0 1073741824 1024 32 1056 1 33 65 2 2147483646 31",
    },
  },
  {
    "order: more than 16 children at one level, then removal",
    function(say)
      local m = HashMap.empty()
      for h = 0, 19 do
        m = HashMap.set(m, K(h), h)
      end
      say("20 " .. ids(m))
      for h = 0, 14 do
        m = HashMap.remove(m, K(h))
      end
      say("after removing 0..14 " .. ids(m) .. " size " .. show(HashMap.size(m)))
    end,
    {
      "20 K0=0 K1=1 K2=2 K3=3 K4=4 K5=5 K6=6 K7=7 K8=8 K9=9 K10=10 K11=11 K12=12 K13=13 K14=14 K15=15"
        .. " K16=16 K17=17 K18=18 K19=19",
      "after removing 0..14 K15=15 K16=16 K17=17 K18=18 K19=19 size 5",
    },
  },
  {
    "collisions keep insertion order",
    function(say)
      local m = HashMap.make(
        { K(1, 7), "a" },
        { K(2, 7), "b" },
        { K(3, 7), "c" },
        { K(4, 39), "d" }
      )
      say("order " .. ids(m) .. " size " .. show(HashMap.size(m)))
      m = HashMap.set(m, K(2, 7), "B")
      say("update middle " .. ids(m))
      m = HashMap.remove(m, K(1, 7))
      say("remove first " .. ids(m))
      m = HashMap.set(m, K(1, 7), "a2")
      say("re-add " .. ids(m))
      say("get K2 " .. show(HashMap.get(m, K(2, 7))) .. " get K9 " .. show(HashMap.get(m, K(9, 7))))
    end,
    {
      'order K1="a" K2="b" K3="c" K4="d" size 4',
      'update middle K1="a" K2="B" K3="c" K4="d"',
      'remove first K2="B" K3="c" K4="d"',
      're-add K2="B" K3="c" K1="a2" K4="d"',
      'get K2 some("B") get K9 none()',
    },
  },
  {
    "set with the same value returns the same map",
    function(say)
      local m = HashMap.make({ "a", 1 }, { "n", 0 / 0 }, { "z", 0 })
      say("same 1 " .. same(HashMap.set(m, "a", 1), m))
      say("same NaN " .. same(HashMap.set(m, "n", 0 / 0), m))
      say("same -0 over 0 " .. same(HashMap.set(m, "z", NEG_ZERO), m))
      local o = { x = 1 }
      local m2 = HashMap.make({ "o", o })
      say(
        "same object "
          .. same(HashMap.set(m2, "o", o), m2)
          .. " equal object "
          .. same(HashMap.set(m2, "o", { x = 1 }), m2)
      )
    end,
    {
      "same 1 true",
      "same NaN true",
      "same -0 over 0 false",
      "same object true equal object false",
    },
  },
  {
    "set with an equal key: which key stays",
    function(say)
      local k1, k1b = K(1), K(1)
      local m = HashMap.make({ k1, "a" })
      local m2 = HashMap.set(m, k1b, "b")
      say("new value key is k1b " .. same(HashMap.toEntries(m2)[1][1], k1b))
      local m3 = HashMap.set(m, k1b, "a")
      say(
        "same value same map "
          .. same(m3, m)
          .. " key is k1 "
          .. same(HashMap.toEntries(m3)[1][1], k1)
      )
      local mm = HashMap.mutate(HashMap.empty(), function(x)
        HashMap.set(x, k1, "a")
        HashMap.set(x, k1b, "b")
      end)
      local entry = HashMap.toEntries(mm)[1]
      say("in one mutation the key is k1 " .. same(entry[1], k1) .. " value " .. entry[2])
      local mm2 = HashMap.mutate(m, function(x)
        HashMap.set(x, k1b, "b")
      end)
      say("mutation of an older leaf: key is k1b " .. same(HashMap.toEntries(mm2)[1][1], k1b))
    end,
    {
      "new value key is k1b true",
      "same value same map true key is k1 true",
      "in one mutation the key is k1 true value b",
      "mutation of an older leaf: key is k1b true",
    },
  },
  {
    "remove",
    function(say)
      local m = HashMap.make({ "a", 1 }, { "b", 2 })
      say("missing same " .. same(HashMap.remove(m, "x"), m))
      local e1 = HashMap.remove(HashMap.make({ "a", 1 }), "a")
      say(
        "last gives empty size "
          .. show(HashMap.size(e1))
          .. " isEmpty "
          .. str(HashMap.isEmpty(e1))
          .. " equals empty "
          .. str(Equal.equals(e1, HashMap.empty()))
      )
      say("removeMany " .. show(HashMap.toEntries(HashMap.removeMany(m, { "a", "x" }))))
      say("empty() fresh " .. same(HashMap.empty(), HashMap.empty()))
    end,
    {
      "missing same true",
      "last gives empty size 0 isEmpty true equals empty true",
      'removeMany [["b",2]]',
      "empty() fresh false",
    },
  },
  {
    "modify, modifyAt, modifyHash",
    function(say)
      local m = HashMap.make({ "a", 1 })
      local function inc(v)
        return v + 1
      end
      local function noneOf()
        return Option.none()
      end
      say("modify present " .. show(HashMap.toEntries(HashMap.modify(m, "a", inc))))
      say("modify missing same " .. same(HashMap.modify(m, "x", inc), m))
      say("modifyAt none missing same " .. same(HashMap.modifyAt(m, "x", noneOf), m))
      say("modifyAt none present " .. show(HashMap.toEntries(HashMap.modifyAt(m, "a", noneOf))))
      local added = HashMap.modifyAt(m, "x", function(o)
        return Option.some(Option.isNone(o) and 0 or 9)
      end)
      say("modifyAt some missing " .. show(HashMap.toEntries(added)))
      local seen = HashMap.modifyAt(m, "a", function(o)
        say("  f got " .. show(o))
        return o
      end)
      say("modifyAt sees " .. same(seen, m))
      local k = K(5, 77)
      local mk = HashMap.make({ k, 1 })
      local right = HashMap.toEntries(HashMap.modifyHash(mk, K(5, 77), 77, function(o)
        return Option.map(o, inc)
      end))
      say("modifyHash right [[" .. show(right[1][1].id) .. "," .. show(right[1][2]) .. "]]")
      local wrong = HashMap.modifyHash(mk, K(5, 77), 78, function()
        return Option.some(9)
      end)
      say("modifyHash wrong hash adds " .. show(HashMap.size(wrong)))
    end,
    {
      'modify present [["a",2]]',
      "modify missing same true",
      "modifyAt none missing same true",
      "modifyAt none present []",
      'modifyAt some missing [["a",1],["x",0]]',
      "  f got some(1)",
      "modifyAt sees true",
      "modifyHash right [[5,2]]",
      "modifyHash wrong hash adds 2",
    },
  },
  {
    "get, getHash, has, hasHash, getUnsafe, hasBy",
    function(say)
      local k = K(5, 77)
      local m = HashMap.make({ k, "v" }, { "s", nil })
      say(
        "get "
          .. show(HashMap.get(m, K(5, 77)))
          .. " getHash right "
          .. show(HashMap.getHash(m, K(5, 77), 77))
          .. " wrong "
          .. show(HashMap.getHash(m, K(5, 77), 78))
      )
      say(
        "has "
          .. str(HashMap.has(m, k))
          .. " hasHash wrong "
          .. str(HashMap.hasHash(m, k, 1))
          .. " has nil value "
          .. str(HashMap.has(m, "s"))
          .. " get "
          .. show(HashMap.get(m, "s"))
      )
      say("getUnsafe " .. HashMap.getUnsafe(m, k))
      local found = HashMap.hasBy(m, function(v, key)
        return v == "v" and key == k
      end)
      local missing = HashMap.hasBy(m, function(v)
        return v == "w"
      end)
      say("hasBy " .. str(found) .. " " .. str(missing))
      local _, err = pcall(HashMap.getUnsafe, m, "nope")
      say("getUnsafe missing: " .. str(err))
      _, err = pcall(HashMap.getUnsafe, m, K(9))
      say("getUnsafe missing table: " .. str(err))
    end,
    {
      'get some("v") getHash right some("v") wrong none()',
      "has true hasHash wrong false has nil value true get some(nil)",
      "getUnsafe v",
      "hasBy true false",
      "getUnsafe missing: HashMap.getUnsafe: key not found: nope",
      "getUnsafe missing table: HashMap.getUnsafe: key not found: K9",
    },
  },
  {
    "special keys",
    function(say)
      local m = HashMap.empty()
      m = HashMap.set(m, 0 / 0, "nan")
      m = HashMap.set(m, 0, "zero")
      m = HashMap.set(m, NEG_ZERO, "negzero")
      m = HashMap.set(m, nil, "nil")
      say(
        "size "
          .. show(HashMap.size(m))
          .. " get NaN "
          .. show(HashMap.get(m, 0 / 0))
          .. " get 0 "
          .. show(HashMap.get(m, 0))
          .. " get nil "
          .. show(HashMap.get(m, nil))
      )
      m = HashMap.set(m, { 1, 2 }, "arr")
      say("structural key " .. show(HashMap.get(m, { 1, 2 })))
      m = HashMap.set(m, { a = 1 }, "obj")
      say("structural record key " .. show(HashMap.get(m, { a = 1 })))
    end,
    {
      'size 3 get NaN some("nan") get 0 some("negzero") get nil some("nil")',
      'structural key some("arr")',
      'structural record key some("obj")',
    },
  },
  {
    "union, setMany",
    function(say)
      local a = HashMap.make({ K(1), "a1" }, { K(2), "a2" })
      local b = HashMap.make({ K(2), "b2" }, { K(3), "b3" })
      say("union " .. ids(HashMap.union(a, b)))
      say("union with empty same " .. same(HashMap.union(a, HashMap.empty()), a))
      say("setMany " .. ids(HashMap.setMany(a, { { K(3), "x" }, { K(1), "y" } })))
    end,
    {
      'union K1="a1" K2="b2" K3="b3"',
      "union with empty same true",
      'setMany K1="y" K2="a2" K3="x"',
    },
  },
  {
    "map, flatMap, filter, filterMap, compact, reduce, forEach",
    function(say)
      local m = HashMap.make({ K(3), 30 }, { K(1), 10 }, { K(2), 20 })
      local calls = {}
      local mapped = HashMap.map(m, function(v, k)
        calls[#calls + 1] = show(k.id)
        return v + k.id
      end)
      say("map " .. ids(mapped) .. " calls " .. table.concat(calls, " "))
      local flat = HashMap.flatMap(m, function(v, k)
        return HashMap.make({ K(k.id * 10), v }, { K(1), k.id })
      end)
      say("flatMap " .. ids(flat))
      say("filter " .. ids(HashMap.filter(m, function(_, k)
        return k.id ~= 2
      end)))
      local filtered = HashMap.filterMap(m, function(v, k)
        if k.id == 2 then
          return Result.fail("no")
        end
        return Result.succeed(v * 2)
      end)
      say("filterMap " .. ids(filtered))
      say(
        "compact "
          .. ids(HashMap.compact(HashMap.make({ K(1), Option.some(1) }, { K(2), Option.none() })))
      )
      say("reduce " .. HashMap.reduce(m, "", function(acc, v, k)
        return acc .. show(k.id) .. ":" .. show(v) .. ","
      end))
      local seen = {}
      HashMap.forEach(m, function(v, k)
        seen[#seen + 1] = show(k.id) .. "=" .. show(v)
      end)
      say("forEach " .. table.concat(seen, " "))
      local first = HashMap.findFirst(m, function(v)
        return v >= 20
      end)
      local none = HashMap.findFirst(m, function(v)
        return v > 99
      end)
      say("findFirst " .. show(first) .. " none " .. show(none))
      local function atLeast(n)
        return function(v)
          return v >= n
        end
      end
      say("some " .. str(HashMap.some(m, function(v)
        return v == 20
      end)) .. " every " .. str(HashMap.every(m, atLeast(10))) .. " " .. str(
        HashMap.every(m, atLeast(11))
      ) .. " empty every " .. str(HashMap.every(HashMap.empty(), function()
        return false
      end)))
    end,
    {
      "map K1=11 K2=22 K3=33 calls 1 2 3",
      "flatMap K1=3 K10=10 K20=20 K30=30",
      "filter K1=10 K3=30",
      "filterMap K1=20 K3=60",
      "compact K1=1",
      "reduce 1:10,2:20,3:30,",
      "forEach 1=10 2=20 3=30",
      "findFirst some([K2,20]) none none()",
      "some true every true false empty every true",
    },
  },
  {
    "equality and hash",
    function(say)
      local a = HashMap.make({ "x", 1 }, { "y", { 1, 2 } })
      local b = HashMap.make({ "y", { 1, 2 } }, { "x", 1 })
      say(
        "equal " .. str(Equal.equals(a, b)) .. " hash equal " .. str(Hash.hash(a) == Hash.hash(b))
      )
      say("different value " .. str(Equal.equals(a, HashMap.make({ "x", 1 }, { "y", { 1, 3 } }))))
      say("different size " .. str(Equal.equals(a, HashMap.make({ "x", 1 }))))
      say("empty equal " .. str(Equal.equals(HashMap.empty(), HashMap.empty())))
      say("vs HashSet " .. str(Equal.equals(HashMap.empty(), HashSet.empty())))
      say(
        "isHashMap "
          .. str(HashMap.isHashMap(a))
          .. " "
          .. str(HashMap.isHashMap(HashSet.empty()))
          .. " "
          .. str(HashMap.isHashMap({}))
      )
      say("toString " .. tostring(HashMap.make({ "a", 1 }, { "b", { 2 } })))
      say("toString empty " .. tostring(HashMap.empty()))
      say("as a key " .. show(HashMap.get(HashMap.make({ a, "found" }), b)))
    end,
    {
      "equal true hash equal true",
      "different value false",
      "different size false",
      "empty equal true",
      "vs HashSet false",
      "isHashMap true false false",
      'toString HashMap([["a",1],["b",[2]]])',
      "toString empty HashMap([])",
      'as a key some("found")',
    },
  },
  {
    "mutation",
    function(say)
      local m = HashMap.make({ "a", 1 })
      local mm = HashMap.beginMutation(m)
      say("new map " .. str(not rawequal(mm, m)))
      local r1 = HashMap.set(mm, "b", 2)
      local r2 = HashMap.remove(mm, "a")
      say(
        "set returns it "
          .. same(r1, mm)
          .. " remove returns it "
          .. same(r2, mm)
          .. " contents "
          .. show(HashMap.toEntries(mm))
          .. " size "
          .. show(HashMap.size(mm))
      )
      say("original untouched " .. show(HashMap.toEntries(m)))
      local ended = HashMap.endMutation(mm)
      say("endMutation same map " .. same(ended, mm))
      local r3 = HashMap.set(mm, "c", 3)
      say(
        "after end set gives new "
          .. str(not rawequal(r3, mm))
          .. " old "
          .. show(HashMap.toEntries(mm))
      )
      local mu = HashMap.mutate(m, function(x)
        HashMap.set(x, "z", 26)
        HashMap.modify(x, "a", function(v)
          return v * 100
        end)
        HashMap.union(x, HashMap.make({ "u", 0 }))
      end)
      say("mutate " .. show(HashMap.toEntries(mu)) .. " original " .. show(HashMap.toEntries(m)))
      local mu2 = HashMap.mutate(m, function(x)
        HashMap.removeMany(x, { "a" })
        HashMap.setMany(x, { { "q", 1 } })
      end)
      say("mutate removeMany setMany " .. show(HashMap.toEntries(mu2)))
      local mr = HashMap.beginMutation(HashMap.make({ "a", 1 }))
      HashMap.remove(mr, "a")
      say(
        "mutable remove last size "
          .. show(HashMap.size(mr))
          .. " isEmpty "
          .. str(HashMap.isEmpty(mr))
      )
      HashMap.set(mr, "b", 2)
      say("then set " .. show(HashMap.toEntries(mr)))
      local mapped = HashMap.map(mm, function(v)
        return v
      end)
      say("map of mutable is new " .. str(not rawequal(mapped, mm)))
    end,
    {
      "new map true",
      'set returns it true remove returns it true contents [["b",2]] size 1',
      'original untouched [["a",1]]',
      "endMutation same map true",
      'after end set gives new true old [["b",2]]',
      'mutate [["a",100],["u",0],["z",26]] original [["a",1]]',
      'mutate removeMany setMany [["q",1]]',
      "mutable remove last size 0 isEmpty true",
      'then set [["b",2]]',
      "map of mutable is new true",
    },
  },
  -- m13-hashmap2.out
  {
    "keys in one mutation: leaves and collision buckets",
    function(say)
      local a1, a1b, b = K(1, 7), K(1, 7), K(2, 7)
      local m = HashMap.mutate(HashMap.empty(), function(x)
        HashMap.set(x, a1, "a")
        HashMap.set(x, b, "b")
        HashMap.set(x, a1b, "c")
      end)
      local e = HashMap.toEntries(m)
      say(
        "bucket made in the mutation: key is a1b "
          .. same(e[1][1], a1b)
          .. " value "
          .. e[1][2]
          .. " order "
          .. show(e[1][1].id)
          .. " "
          .. show(e[2][1].id)
      )
      local l1, l1b = K(5), K(5)
      local m2 = HashMap.mutate(HashMap.empty(), function(x)
        HashMap.set(x, l1, "a")
        HashMap.set(x, l1b, "a")
      end)
      say("same value in a mutation keeps the key " .. same(HashMap.toEntries(m2)[1][1], l1))
      local m3 = HashMap.mutate(HashMap.empty(), function(x)
        HashMap.set(x, l1, "a")
        HashMap.modify(x, l1b, function()
          return "z"
        end)
      end)
      local e3 = HashMap.toEntries(m3)[1]
      say("modify in a mutation keeps the key " .. same(e3[1], l1) .. " value " .. e3[2])
    end,
    {
      "bucket made in the mutation: key is a1b true value c order 1 2",
      "same value in a mutation keeps the key true",
      "modify in a mutation keeps the key true value z",
    },
  },
  {
    "one key set, two histories",
    function(say)
      local a = HashMap.empty()
      for i = 0, 19 do
        a = HashMap.set(a, K(i), i)
      end
      for i = 9, 19 do
        a = HashMap.remove(a, K(i))
      end
      local b = HashMap.empty()
      for i = 8, 0, -1 do
        b = HashMap.set(b, K(i), i)
      end
      say(
        "equal "
          .. str(Equal.equals(a, b))
          .. " same hash "
          .. str(Hash.hash(a) == Hash.hash(b))
          .. " order a "
          .. values(a)
          .. " order b "
          .. values(b)
      )
      local c = HashMap.mutate(HashMap.empty(), function(x)
        for i = 0, 8 do
          HashMap.set(x, K(i), i)
        end
      end)
      say(
        "mutated equal "
          .. str(Equal.equals(a, c))
          .. " same hash "
          .. str(Hash.hash(a) == Hash.hash(c))
      )
    end,
    {
      "equal true same hash true order a 0 1 2 3 4 5 6 7 8 order b 0 1 2 3 4 5 6 7 8",
      "mutated equal true same hash true",
    },
  },
  {
    "a map in mutation mode, hashed then changed",
    function(say)
      local x = HashMap.beginMutation(HashMap.make({ "a", 1 }))
      local h1 = Hash.hash(x)
      HashMap.set(x, "b", 2)
      HashMap.endMutation(x)
      local y = HashMap.make({ "a", 1 }, { "b", 2 })
      say(
        "stale hash kept "
          .. str(Hash.hash(x) == h1)
          .. " equals the same entries "
          .. str(Equal.equals(x, y))
      )
    end,
    {
      "stale hash kept true equals the same entries false",
    },
  },
  {
    "beginMutation of a map in mutation mode shares its nodes",
    function(say)
      local a = HashMap.beginMutation(HashMap.empty())
      HashMap.set(a, K(1), "one")
      local c = HashMap.beginMutation(a)
      HashMap.set(a, K(1), "uno")
      say("c sees a's in-place edit " .. HashMap.getUnsafe(c, K(1)))
    end,
    {
      "c sees a's in-place edit uno",
    },
  },
  -- m13-hashmap3.out
  {
    "a branch grows past 16 children in a mutation",
    function(say)
      local a = HashMap.beginMutation(HashMap.empty())
      for i = 0, 15 do
        HashMap.set(a, K(i), i)
      end
      local c = HashMap.beginMutation(a)
      HashMap.set(a, K(16), 16)
      HashMap.set(a, K(17), 17)
      say(
        "c sees 16 "
          .. str(HashMap.has(c, K(16)))
          .. " c sees 17 "
          .. str(HashMap.has(c, K(17)))
          .. " c size "
          .. show(HashMap.size(c))
          .. " c entries "
          .. show(HashMap.toValues(c).n)
      )
      HashMap.set(a, K(3), "three")
      say("c sees a's later edit " .. HashMap.getUnsafe(c, K(3)))
    end,
    {
      "c sees 16 true c sees 17 false c size 16 c entries 17",
      "c sees a's later edit three",
    },
  },
  {
    "a 32-slot branch shrinks below 8 in a mutation",
    function(say)
      local a = HashMap.beginMutation(HashMap.empty())
      for i = 0, 16 do
        HashMap.set(a, K(i), i)
      end
      for i = 0, 8 do
        HashMap.remove(a, K(i))
      end
      local c = HashMap.beginMutation(a)
      HashMap.remove(a, K(9))
      say(
        "a has 9 "
          .. str(HashMap.has(a, K(9)))
          .. " c sees the removal "
          .. str(not HashMap.has(c, K(9)))
      )
      HashMap.remove(a, K(10))
      say("c sees the next removal " .. str(not HashMap.has(c, K(10))))
    end,
    {
      "a has 9 false c sees the removal false",
      "c sees the next removal false",
    },
  },
  {
    "a branch of 8 that stays 32-slot",
    function(say)
      local a = HashMap.beginMutation(HashMap.empty())
      for i = 0, 16 do
        HashMap.set(a, K(i), i)
      end
      for i = 0, 7 do
        HashMap.remove(a, K(i))
      end
      local c = HashMap.beginMutation(a)
      HashMap.set(a, K(9), "nine")
      HashMap.remove(a, K(16))
      say(
        "c sees the edit "
          .. HashMap.getUnsafe(c, K(9))
          .. " c sees the removal "
          .. str(not HashMap.has(c, K(16)))
      )
    end,
    {
      "c sees the edit nine c sees the removal true",
    },
  },
  {
    "a bucket left with one entry becomes a new leaf",
    function(say)
      local a1, a1b, b = K(1, 7), K(1, 7), K(2, 7)
      local m = HashMap.mutate(HashMap.empty(), function(x)
        HashMap.set(x, a1, "a")
        HashMap.set(x, b, "b")
        HashMap.remove(x, b)
        HashMap.set(x, a1b, "c")
      end)
      say("in one mutation the key is a1 " .. same(HashMap.toEntries(m)[1][1], a1))
      local n = HashMap.remove(HashMap.make({ a1, "a" }, { b, "b" }), b)
      local n2 = HashMap.mutate(n, function(x)
        HashMap.set(x, a1b, "c")
      end)
      say("a leaf from before the mutation takes a1b " .. same(HashMap.toEntries(n2)[1][1], a1b))
    end,
    {
      "in one mutation the key is a1 true",
      "a leaf from before the mutation takes a1b true",
    },
  },
  {
    "a branch of two keeps its leaf",
    function(say)
      local k1, k1b = K(1), K(1)
      local m = HashMap.mutate(HashMap.empty(), function(x)
        HashMap.set(x, k1, "a")
        HashMap.set(x, K(2), "b")
        HashMap.remove(x, K(2))
        HashMap.set(x, k1b, "c")
      end)
      say("the leaf made in the mutation keeps k1 " .. same(HashMap.toEntries(m)[1][1], k1))
    end,
    {
      "the leaf made in the mutation keeps k1 true",
    },
  },
  {
    "a removal that leaves one entry replaces the node",
    function(say)
      local a = HashMap.beginMutation(HashMap.empty())
      HashMap.set(a, K(1), "a")
      HashMap.set(a, K(2), "b")
      local c = HashMap.beginMutation(a)
      HashMap.remove(a, K(2))
      say("branch of two: c sees the removal " .. str(not HashMap.has(c, K(2))))
      local b = HashMap.beginMutation(HashMap.empty())
      HashMap.set(b, K(1, 7), "a")
      HashMap.set(b, K(2, 7), "b")
      HashMap.set(b, K(3, 7), "c")
      local d = HashMap.beginMutation(b)
      HashMap.remove(b, K(3, 7))
      say("bucket of three: d sees the removal " .. str(not HashMap.has(d, K(3, 7))))
      HashMap.remove(b, K(2, 7))
      say("bucket of two: d sees the removal " .. str(not HashMap.has(d, K(2, 7))))
    end,
    {
      "branch of two: c sees the removal false",
      "bucket of three: d sees the removal true",
      "bucket of two: d sees the removal false",
    },
  },
  {
    "a branch that grew past 16 children outside a mutation",
    function(say)
      local m = HashMap.empty()
      for i = 0, 16 do
        m = HashMap.set(m, K(i), i)
      end
      local a = HashMap.beginMutation(m)
      for i = 0, 8 do
        HashMap.remove(a, K(i))
      end
      local c = HashMap.beginMutation(a)
      HashMap.remove(a, K(9))
      say(
        "c sees the removal "
          .. str(not HashMap.has(c, K(9)))
          .. " m keeps all "
          .. show(HashMap.size(m))
          .. " "
          .. str(HashMap.has(m, K(0)))
      )
    end,
    {
      "c sees the removal false m keeps all 17 true",
    },
  },
}

-- The functions that take a map first, which are also methods (§118.5).
local METHODS = {
  "size",
  "isEmpty",
  "get",
  "getHash",
  "getUnsafe",
  "has",
  "hasHash",
  "hasBy",
  "set",
  "remove",
  "removeMany",
  "setMany",
  "modify",
  "modifyAt",
  "modifyHash",
  "union",
  "keys",
  "values",
  "entries",
  "toValues",
  "toEntries",
  "forEach",
  "reduce",
  "map",
  "flatMap",
  "filter",
  "filterMap",
  "compact",
  "findFirst",
  "some",
  "every",
  "beginMutation",
  "endMutation",
  "mutate",
}

local function message(f)
  local ok, err = pcall(f)
  assert.is_false(ok)
  return tostring(err):match("hashmap_spec%.lua:%d+: (.*)$")
end

describe("HashMap (§118)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      local lines = {}
      build(function(line)
        lines[#lines + 1] = line
      end)
      assert.are.same(expected, lines)
    end)
  end

  describe("Lua's forms", function()
    it("holds nil as a key and as a value", function()
      local m = HashMap.make({ nil, 1 }, { "a", nil })
      assert.are.equal(2, HashMap.size(m))
      assert.are.equal("some(1)", show(HashMap.get(m, nil)))
      assert.are.equal("some(nil)", show(HashMap.get(m, "a")))
      local keys = HashMap.keys(m)
      assert.are.equal(2, keys.n)
      local entries = m:entries()
      assert.are.equal(2, entries.n)
      local m2 = m:remove(nil)
      assert.are.equal(1, m2:size())
      assert.is_false(m2:has(nil))
      assert.is_true(m:has(nil))
      assert.are.equal('HashMap([[nil,1],["a",nil]])', tostring(m))
    end)

    it(
      "visits keys of strings and numbers in Leffect's order, the same on both runtimes",
      function()
        local fruits = { "apple", "banana", "cherry", "date", "elderberry", "fig", "grape" }
        local m = HashMap.empty()
        for i, s in ipairs(fruits) do
          m = m:set(s, i)
        end
        assert.are.equal(
          '"elderberry" "date" "banana" "grape" "cherry" "apple" "fig"',
          (function()
            local out = {}
            local keys = m:keys()
            for i = 1, keys.n do
              out[i] = show(keys[i])
            end
            return table.concat(out, " ")
          end)()
        )
        local n = HashMap.fromIterable({
          { 100, 1 },
          { 2.5, 2 },
          { -1, 3 },
          { 64, 4 },
          { 1e10, 5 },
          { 7, 6 },
        })
        assert.are.equal("4 5 1 6 2 3", values(n))
      end
    )

    it("hashes alike the maps that are equal, whatever their values' order", function()
      local a = HashMap.make({ "x", { 1, 2 } }, { "y", HashMap.make({ "z", 3 }) })
      local b = HashMap.make({ "y", HashMap.make({ "z", 3 }) }, { "x", { 1, 2 } })
      assert.are.equal(Hash.hash(a), Hash.hash(b))
      assert.is_true(Equal.equals(a, b))
      local c = HashMap.make({ "x", { 1, 2 } }, { "y", HashMap.make({ "z", 4 }) })
      assert.are_not.equal(Hash.hash(a), Hash.hash(c))
      assert.is_false(Equal.equals(a, c))
      assert.is_false(Equal.equals(a, { x = { 1, 2 } }))
      -- Equal compares hashes first, so ask the protocol itself.
      local protocol = getmetatable(a).__equals
      assert.is_true(protocol(a, b))
      assert.is_false(protocol(a, c))
      assert.is_false(
        protocol(a, HashMap.make({ "x", { 1, 2 } }, { "w", HashMap.make({ "z", 3 }) }))
      )
    end)

    it("returns the map itself on a removal of a missing key whose slot is taken", function()
      local m = HashMap.make({ K(1), 1 }, { K(2), 2 }, { K(3, 7), 3 }, { K(4, 7), 4 })
      assert.is_true(rawequal(HashMap.remove(m, K(33)), m))
      assert.is_true(rawequal(HashMap.remove(m, K(5, 7)), m))
      assert.is_true(rawequal(HashMap.removeMany(m, { K(33), K(5, 7) }), m))
      local mm = HashMap.beginMutation(m)
      assert.is_true(rawequal(HashMap.remove(mm, K(33)), mm))
      assert.are.equal(4, mm:size())
    end)

    it("lists every entry it visits, beyond its size, as v4's iterators do", function()
      local a = HashMap.beginMutation(HashMap.empty())
      for i = 0, 15 do
        HashMap.set(a, K(i), i)
      end
      local c = HashMap.beginMutation(a)
      HashMap.set(a, K(16), 16)
      assert.are.equal(16, c:size())
      for _, name in ipairs({ "keys", "values", "entries", "toValues", "toEntries" }) do
        assert.are.equal(17, HashMap[name](c).n, name)
      end
    end)

    it("takes an explicit hash through Hash.number (decision 200)", function()
      local k = K(5, 77)
      local m = HashMap.make({ k, "v" })
      assert.are.equal('some("v")', show(HashMap.getHash(m, k, 77.0)))
      assert.are.equal('some("v")', show(HashMap.getHash(m, k, 77 + 2147483647)))
      assert.is_true(HashMap.hasHash(m, k, 77 + 2147483647))
      assert.are.equal(
        'some("a")',
        show(HashMap.getHash(HashMap.make({ "s", "a" }), "s", Hash.hash("s")))
      )
      local changed = HashMap.modifyHash(m, k, 77 + 2147483647, function()
        return Option.some("w")
      end)
      assert.are.equal(1, changed:size())
      assert.are.equal("w", changed:getUnsafe(k))
    end)

    it("leaves the original map as it was through every change", function()
      local base = HashMap.make({ K(1, 7), "a" }, { K(2, 7), "b" }, { K(3), "c" })
      for i = 4, 40 do
        base = base:set(K(i), i)
      end
      local before = tostring(base)
      local copy = base:set(K(1, 7), "A"):remove(K(2, 7)):set(K(41), 41):remove(K(3))
      base:mutate(function(x)
        x:set(K(1, 7), "z")
        x:remove(K(2, 7))
        for i = 4, 30 do
          x:remove(K(i))
        end
      end)
      assert.are.equal(before, tostring(base))
      assert.is_false(copy:has(K(3)))
      assert.are.equal(40, base:size())
    end)

    it("is data, not an effect", function()
      assert.is_false(Effect.isEffect(HashMap.empty()))
      local exit = Effect.runSyncExit(Effect.succeed(HashMap.make({ "a", 1 })))
      assert.are.equal("Success", exit._tag)
    end)

    it("has every function that takes a map first as a method", function()
      local m = HashMap.empty()
      for _, name in ipairs(METHODS) do
        assert.are.equal(HashMap[name], m[name], name)
      end
      for _, name in ipairs({ "empty", "make", "fromIterable", "isHashMap" }) do
        assert.are.equal(nil, m[name], name)
      end
    end)

    it("raises at the caller on bad arguments", function()
      for _, name in ipairs(METHODS) do
        local f = HashMap[name]
        assert.are.equal(
          "HashMap." .. name .. ": expected a HashMap, got 1",
          message(function()
            local _ = f(1, 1, 1, function() end)
          end),
          name
        )
      end
      local m = HashMap.make({ "a", 1 })
      assert.are.equal(
        "HashMap.union: expected a HashMap, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = HashMap.union(m, 1)
        end)
      )
      for _, name in ipairs({ "fromIterable", "removeMany", "setMany" }) do
        local f = HashMap[name]
        assert.are.equal(
          "HashMap." .. name .. ": expected a list, got 1",
          message(function()
            if name == "fromIterable" then
              local _ = f(1)
            else
              local _ = f(m, 1)
            end
          end),
          name
        )
      end
      assert.are.equal(
        "HashMap.make: expected a pair, got 1",
        message(function()
          local _ = HashMap.make({ "a", 1 }, 1)
        end)
      )
      assert.are.equal(
        "HashMap.fromIterable: expected a pair, got 1",
        message(function()
          ---@diagnostic disable-next-line: assign-type-mismatch
          local _ = HashMap.fromIterable({ 1 })
        end)
      )
      assert.are.equal(
        "HashMap.setMany: expected a pair, got 1",
        message(function()
          ---@diagnostic disable-next-line: assign-type-mismatch
          local _ = HashMap.setMany(m, { 1 })
        end)
      )
      for _, name in ipairs({ "getHash", "hasHash", "modifyHash" }) do
        local f = HashMap[name]
        assert.are.equal(
          "HashMap." .. name .. ': expected a number, got "x"',
          message(function()
            local _ = f(m, "a", "x", function() end)
          end),
          name
        )
      end
      for _, name in ipairs({
        "hasBy",
        "forEach",
        "map",
        "flatMap",
        "filter",
        "filterMap",
        "findFirst",
        "some",
        "every",
        "mutate",
      }) do
        local f = HashMap[name]
        assert.are.equal(
          "HashMap." .. name .. ": expected a function, got 1",
          message(function()
            local _ = f(m, 1)
          end),
          name
        )
      end
      for _, name in ipairs({ "modify", "modifyAt" }) do
        local f = HashMap[name]
        assert.are.equal(
          "HashMap." .. name .. ": expected a function, got 1",
          message(function()
            local _ = f(m, "a", 1)
          end),
          name
        )
      end
      assert.are.equal(
        "HashMap.reduce: expected a function, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = HashMap.reduce(m, 0, 1)
        end)
      )
      assert.are.equal(
        "HashMap.modifyHash: expected a function, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = HashMap.modifyHash(m, "a", 1, 1)
        end)
      )
    end)

    it("raises at the caller when f returns the wrong kind", function()
      local m = HashMap.make({ "a", 1 })
      assert.are.equal(
        "HashMap.modifyAt: f must return an Option, got 5",
        message(function()
          local _ = HashMap.modifyAt(m, "a", function()
            ---@diagnostic disable-next-line: return-type-mismatch
            return 5
          end)
        end)
      )
      assert.are.equal(
        "HashMap.modifyHash: f must return an Option, got nil",
        message(function()
          ---@diagnostic disable-next-line: missing-return
          local _ = HashMap.modifyHash(m, "a", Hash.hash("a"), function() end)
        end)
      )
      assert.are.equal(
        "HashMap.flatMap: f must return a HashMap, got 5",
        message(function()
          local _ = HashMap.flatMap(m, function()
            ---@diagnostic disable-next-line: return-type-mismatch
            return 5
          end)
        end)
      )
      -- filterMap and compact drop anything that isn't a success or a some,
      -- as v4's do.
      assert.are.equal(
        0,
        HashMap.filterMap(m, function()
          ---@diagnostic disable-next-line: return-type-mismatch
          return 5
        end):size()
      )
      assert.are.equal(0, HashMap.compact(m):size())
    end)
  end)
end)
