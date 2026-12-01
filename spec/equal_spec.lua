-- Equal (specifications/44-equality.md §44–§45): structural equality.

local leffect = require("leffect")
local Equal = leffect.Equal
local Hash = leffect.Hash

local equals = Equal.equals

describe("Equal", function()
  describe("primitives", function()
    it("compare by value", function()
      assert.is_true(equals("a", "a"))
      assert.is_false(equals("a", "b"))
      assert.is_true(equals(1, 1.0))
      assert.is_true(equals(0, -0.0))
      assert.is_true(equals(0 / 0, 0 / 0))
      assert.is_false(equals(0 / 0, 1))
      assert.is_true(equals(true, true))
      assert.is_false(equals(true, false))
      assert.is_true(equals(nil, nil))
    end)

    it("never equal a value of another type", function()
      assert.is_false(equals("1", 1))
      assert.is_false(equals(false, nil))
      assert.is_false(equals({}, nil))
      assert.is_false(equals(0, false))
    end)

    it("compare functions and coroutines by reference", function()
      local f = function() end
      local g = function() end
      assert.is_true(equals(f, f))
      assert.is_false(equals(f, g))
      local co = coroutine.create(f)
      assert.is_true(equals(co, co))
      assert.is_false(equals(co, coroutine.create(f)))
    end)
  end)

  describe("tables", function()
    it("compare structurally, nested", function()
      assert.is_true(equals({ a = { 1, 2 }, b = "x" }, { b = "x", a = { 1, 2 } }))
      assert.is_false(equals({ a = { 1, 2 } }, { a = { 1, 3 } }))
    end)

    it("equal an array and its equivalent record", function()
      assert.is_true(equals({ 1, 2 }, { [1] = 1, [2] = 2 }))
    end)

    it("differ when the counts differ, or a key is missing", function()
      assert.is_false(equals({ 1, 2 }, { 1, 2, 3 }))
      assert.is_false(equals({ a = 1 }, { b = 1 }))
      assert.is_false(equals({ a = 1, b = 2 }, { a = 1, c = 2 }))
    end)

    it("compare lists with n like any other key", function()
      assert.is_true(equals({ 1, n = 2 }, { 1, n = 2 }))
      assert.is_false(equals({ 1, n = 1 }, { 1, n = 2 }))
    end)

    it("match table keys structurally, one to one", function()
      assert.is_true(equals({ [{ 1 }] = "a" }, { [{ 1 }] = "a" }))
      assert.is_false(equals({ [{ 1 }] = "a" }, { [{ 1 }] = "b" }))
      assert.is_true(equals({ [{ 1 }] = "a", [{ 1 }] = "b" }, { [{ 1 }] = "b", [{ 1 }] = "a" }))
      assert.is_false(equals({ [{ 1 }] = "a", [{ 2 }] = "a" }, { [{ 1 }] = "a", [{ 1 }] = "a" }))
    end)

    it("match keys whose hashes collide", function()
      local mt = {
        __hash = function()
          return 7
        end,
        __equals = function(a, b)
          return a.id == b.id
        end,
      }
      local function key(id)
        return setmetatable({ id = id }, mt)
      end
      assert.is_true(equals({ [key(1)] = 1, [key(2)] = 2 }, { [key(2)] = 2, [key(1)] = 1 }))
      assert.is_false(equals({ [key(1)] = 1, [key(2)] = 2 }, { [key(2)] = 1, [key(1)] = 2 }))
    end)
  end)

  describe("metatables", function()
    it("compare tables sharing a metatable by their raw fields, as v4 does instances", function()
      local mt = { __index = {} }
      assert.is_true(equals(setmetatable({ x = 1 }, mt), setmetatable({ x = 1 }, mt)))
      assert.is_false(equals(setmetatable({ x = 1 }, mt), setmetatable({ x = 2 }, mt)))
    end)

    it("never equal tables with different metatables, or one without", function()
      assert.is_false(equals(setmetatable({ x = 1 }, {}), setmetatable({ x = 1 }, {})))
      assert.is_false(equals(setmetatable({ x = 1 }, {}), { x = 1 }))
    end)

    it("never use __index, __pairs or __eq", function()
      local mt = {}
      local function boom()
        error("metamethod used")
      end
      mt.__index, mt.__pairs, mt.__eq, mt.__len = boom, boom, boom, boom
      local a, b = setmetatable({ x = 1 }, mt), setmetatable({ x = 1 }, mt)
      assert.is_true(equals(a, b))
      assert.is_false(Equal.isEqual(a))
    end)

    it("let __equals decide when both sides have it, after the hashes match", function()
      local calls = 0
      local mt = {
        __equals = function(a, b)
          calls = calls + 1
          return a.id == b.id
        end,
        __hash = function(self)
          return self.bucket
        end,
      }
      local function point(id, bucket)
        return setmetatable({ id = id, bucket = bucket, noise = {} }, mt)
      end
      assert.is_true(equals(point(1, 1), point(1, 1)))
      assert.are.equal(1, calls)
      assert.is_false(equals(point(1, 1), point(1, 2)))
      assert.are.equal(1, calls)
      assert.is_true(Equal.isEqual(point(1, 1)))
    end)

    it("give false when only one side has __equals", function()
      local mt = {
        __equals = function()
          return true
        end,
        __hash = function()
          return 12289
        end,
      }
      assert.is_false(equals(setmetatable({}, mt), {}))
      assert.is_false(equals({}, setmetatable({}, mt)))
    end)
  end)

  it("compares a table passed to byReferenceUnsafe by reference", function()
    local t = Equal.byReferenceUnsafe({ 1 })
    assert.is_true(equals(t, t))
    assert.is_false(equals(t, { 1 }))
    assert.is_false(equals({ 1 }, t))
    assert.is_false(equals({ [t] = 1 }, { [{ 1 }] = 1 }))
    assert.is_true(equals({ [t] = 1 }, { [t] = 1 }))
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Equal.byReferenceUnsafe(1)
    end)
  end)

  describe("cycles", function()
    it("count two tables that hold themselves as equal", function()
      local a, b = {}, {}
      a.self, b.self = a, b
      assert.is_true(equals(a, b))
    end)

    it("tell cycles with different values apart", function()
      local a, b = { v = 1 }, { v = 2 }
      a.self, b.self = a, b
      assert.is_false(equals(a, b))
    end)
  end)

  it("caches an outermost result, as in v4", function()
    local a, b = { 1 }, { 1 }
    assert.is_true(equals(a, b))
    b[1] = 2
    assert.is_true(equals(a, b))
    assert.is_false(equals({ 1 }, { 2 }))
  end)

  it("lets a raising __equals propagate, and the next call works", function()
    local mt = {
      __equals = function()
        error("boom", 0)
      end,
      __hash = function()
        return 1
      end,
    }
    local a, b = { setmetatable({}, mt) }, { setmetatable({}, mt) }
    local ok, err = pcall(equals, a, b)
    assert.is_false(ok)
    assert.are.equal("boom", err)
    -- No stale path: the same pair raises again, instead of counting as a
    -- cycle.
    assert.is_false((pcall(equals, a, b)))
    assert.is_true(equals({ { 1 } }, { { 1 } }))
    assert.is_false(equals({ { 1 } }, { { 2 } }))
  end)

  -- LuaJIT's Lua stack ends the recursion near 2,000 levels, and busted's
  -- own frames take some of it (§48), so the chains are 1,000 deep.
  it("compares a deep chain", function()
    local function chain(leaf)
      local t = { leaf }
      for _ = 1, 1000 do
        t = { t }
      end
      return t
    end
    assert.is_true(equals(chain(1), chain(1)))
    assert.is_false(equals(chain(1), chain(2)))
  end)

  it("has asEquivalence, symbol and isEqual", function()
    assert.are.equal(equals, Equal.asEquivalence())
    assert.are.equal("__equals", Equal.symbol)
    assert.are.equal("__hash", Hash.symbol)
    assert.is_false(Equal.isEqual({}))
    assert.is_false(Equal.isEqual("s"))
  end)

  it("gives equal values equal hashes", function()
    local pairsOfEqual = {
      { 1, 1.0 },
      { { 1, 2 }, { [1] = 1, [2] = 2 } },
      { { [{ 1 }] = "a" }, { [{ 1 }] = "a" } },
    }
    for _, p in ipairs(pairsOfEqual) do
      assert.is_true(equals(p[1], p[2]))
      assert.are.equal(Hash.hash(p[1]), Hash.hash(p[2]))
    end
  end)
end)
