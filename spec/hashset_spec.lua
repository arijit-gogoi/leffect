-- HashSet (specifications/118-hashmap.md §119). The expected lines are the
-- ground truth's: the HashSet cases of m13-hashmap.mjs, with its .out, run
-- under effect@4.1.5 (§122). v4 lists a set by iterating it; Leffect's
-- toValues does (decision 197).

local leffect = require("leffect")
local Effect, Equal, Hash, HashMap, HashSet =
  leffect.Effect, leffect.Equal, leffect.Hash, leffect.HashMap, leffect.HashSet
local fmt = require("leffect.format")

local show = fmt.format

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

local function sids(s)
  local list = HashSet.toValues(s)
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
  {
    "HashSet basics",
    function(say)
      local s = HashSet.make(K(33), K(1), K(0), K(32), K(1))
      say("order " .. sids(s) .. " size " .. show(HashSet.size(s)))
      say(
        "add existing same "
          .. same(HashSet.add(s, K(1)), s)
          .. " remove missing same "
          .. same(HashSet.remove(s, K(9)), s)
      )
      say("add " .. sids(HashSet.add(s, K(2))) .. " remove " .. sids(HashSet.remove(s, K(33))))
      say(
        "has "
          .. str(HashSet.has(s, K(32)))
          .. " "
          .. str(HashSet.has(s, K(31)))
          .. " isEmpty "
          .. str(HashSet.isEmpty(s))
          .. " "
          .. str(HashSet.isEmpty(HashSet.empty()))
      )
      local t = HashSet.make(K(1), K(2), K(3))
      say(
        "union "
          .. sids(HashSet.union(s, t))
          .. " union same? "
          .. same(HashSet.union(s, HashSet.empty()), s)
      )
      say(
        "intersection "
          .. sids(HashSet.intersection(s, t))
          .. " difference "
          .. sids(HashSet.difference(s, t))
      )
      say(
        "isSubset "
          .. str(HashSet.isSubset(HashSet.make(K(1)), s))
          .. " "
          .. str(HashSet.isSubset(t, s))
          .. " empty "
          .. str(HashSet.isSubset(HashSet.empty(), s))
      )
      local parity = HashSet.map(s, function(k)
        return K(k.id % 2)
      end)
      local positive = HashSet.filter(s, function(k)
        return k.id > 0
      end)
      say("map " .. sids(parity) .. " filter " .. sids(positive))
      local some = HashSet.some(s, function(k)
        return k.id == 32
      end)
      local every = HashSet.every(s, function(k)
        return k.id < 40
      end)
      local reduced = HashSet.reduce(s, "", function(acc, k)
        return acc .. show(k.id) .. ","
      end)
      say("some " .. str(some) .. " every " .. str(every) .. " reduce " .. reduced)
      say("fromIterable " .. sids(HashSet.fromIterable({ K(2), K(1), K(2) })))
    end,
    {
      "order K0 K32 K1 K33 size 4",
      "add existing same true remove missing same true",
      "add K0 K32 K1 K33 K2 remove K0 K32 K1",
      "has true false isEmpty false true",
      "union K0 K32 K1 K33 K2 K3 union same? false",
      "intersection K1 difference K0 K32 K33",
      "isSubset true false empty true",
      "map K0 K1 filter K32 K1 K33",
      "some true every true reduce 0,32,1,33,",
      "fromIterable K1 K2",
    },
  },
  {
    "HashSet collisions and equality",
    function(say)
      local s = HashSet.make(K(1, 7), K(2, 7), K(3, 7))
      say("order " .. sids(s))
      say("intersection order " .. sids(HashSet.intersection(HashSet.make(K(3, 7), K(1, 7)), s)))
      local a = HashSet.make(1, "a", { 1 })
      local b = HashSet.make({ 1 }, 1, "a")
      say(
        "equal "
          .. str(Equal.equals(a, b))
          .. " hash "
          .. str(Hash.hash(a) == Hash.hash(b))
          .. " not "
          .. str(Equal.equals(a, HashSet.make(1, "a")))
      )
      say(
        "isHashSet " .. str(HashSet.isHashSet(a)) .. " " .. str(HashSet.isHashSet(HashMap.empty()))
      )
      say("toString " .. tostring(HashSet.make(1, "b")) .. " empty " .. tostring(HashSet.empty()))
      local differ = Hash.hash(HashSet.make("a")) ~= Hash.hash(HashMap.make({ "a", true }))
      say("set of map vs map hash differ " .. str(differ))
    end,
    {
      "order K1 K2 K3",
      "intersection order K3 K1",
      "equal true hash true not false",
      "isHashSet true false",
      'toString HashSet([1,"b"]) empty HashSet([])',
      "set of map vs map hash differ true",
    },
  },
}

-- The functions that take a set first, which are also methods (§119).
local METHODS = {
  "add",
  "remove",
  "has",
  "size",
  "isEmpty",
  "union",
  "intersection",
  "difference",
  "isSubset",
  "map",
  "filter",
  "some",
  "every",
  "reduce",
  "toValues",
}

local function message(f)
  local ok, err = pcall(f)
  assert.is_false(ok)
  return tostring(err):match("hashset_spec%.lua:%d+: (.*)$")
end

describe("HashSet (§119)", function()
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
    it("lists its elements with toValues, nil among them", function()
      local s = HashSet.make(nil, "a", nil)
      assert.are.equal(2, HashSet.size(s))
      local list = s:toValues()
      assert.are.equal(2, list.n)
      assert.is_nil(list[1])
      assert.are.equal("a", list[2])
      assert.is_true(s:has(nil))
      assert.is_false(s:remove(nil):has(nil))
      assert.are.equal('HashSet([nil,"a"])', tostring(s))
      assert.are.equal(0, HashSet.toValues(HashSet.empty()).n)
    end)

    it("is data, not an effect", function()
      assert.is_false(Effect.isEffect(HashSet.empty()))
      assert.is_false(Equal.equals(HashSet.make("a"), HashMap.make({ "a", true })))
    end)

    it("has every function that takes a set first as a method", function()
      local s = HashSet.empty()
      for _, name in ipairs(METHODS) do
        assert.are.equal(HashSet[name], s[name], name)
      end
      for _, name in ipairs({ "empty", "make", "fromIterable", "isHashSet" }) do
        assert.are.equal(nil, s[name], name)
      end
    end)

    it("raises at the caller on bad arguments", function()
      for _, name in ipairs(METHODS) do
        local f = HashSet[name]
        assert.are.equal(
          "HashSet." .. name .. ": expected a HashSet, got 1",
          message(function()
            local _ = f(1, 1, function() end)
          end),
          name
        )
      end
      local s = HashSet.make("a")
      for _, name in ipairs({ "union", "intersection", "difference", "isSubset" }) do
        local f = HashSet[name]
        assert.are.equal(
          "HashSet." .. name .. ": expected a HashSet, got 1",
          message(function()
            local _ = f(s, 1)
          end),
          name
        )
      end
      for _, name in ipairs({ "map", "filter", "some", "every" }) do
        local f = HashSet[name]
        assert.are.equal(
          "HashSet." .. name .. ": expected a function, got 1",
          message(function()
            local _ = f(s, 1)
          end),
          name
        )
      end
      assert.are.equal(
        "HashSet.reduce: expected a function, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = HashSet.reduce(s, 0, 1)
        end)
      )
      assert.are.equal(
        "HashSet.fromIterable: expected a list, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = HashSet.fromIterable(1)
        end)
      )
    end)
  end)
end)
