-- Hash (specifications/46-hash.md §46): a number for any value, such that
-- equal values get equal numbers.

local leffect = require("leffect")
local Equal = leffect.Equal
local Hash = leffect.Hash

local P = 2147483647

describe("Hash", function()
  describe("golden values", function()
    -- Fixed numbers: busted runs this on Lua 5.4 and LuaJIT, so both
    -- runtimes must agree.
    local corpus = {
      { "", 5381 },
      { "a", 177670 },
      { "hello", 261239035 },
      { "a\0b", 193482728 },
      { "\200\255", 5866764 },
      { 0, 0 },
      { 1, 1 },
      { -1, 2147483646 },
      { 2 ^ 31 - 1, 0 },
      { 2 ^ 53 - 1, 4194303 },
      { 2 ^ 53, 1343453529 },
      { 0.5, 193430840 },
      { -0.1, 1191974088 },
      { true, 1526697211 },
      { false, 503424183 },
    }
    for _, case in ipairs(corpus) do
      it("hashes " .. string.format("%q", tostring(case[1])), function()
        assert.are.equal(case[2], Hash.hash(case[1]))
      end)
    end

    it("hashes nil, tables and combinations", function()
      assert.are.equal(273606692, Hash.hash(nil))
      assert.are.equal(12289, Hash.hash({}))
      assert.are.equal(1584903396, Hash.hash({ 1, 2, 3 }))
      assert.are.equal(1938274755, Hash.hash({ a = 1 }))
      assert.are.equal(607807077, Hash.combine(1, 2))
      assert.are.equal(749200346, Hash.combine(2, 1))
    end)
  end)

  it("gives integers from 0 to 2^31 - 2", function()
    for _, v in ipairs({ "x", 3.25, -7, 1e300, -1e300, true, {}, { 1 }, print }) do
      local h = Hash.hash(v)
      ---@diagnostic disable-next-line: redundant-parameter
      assert.is_true(h >= 0 and h < P and h == math.floor(h), tostring(v))
    end
  end)

  describe("numbers", function()
    it("hash 1 and 1.0 alike, and -0.0 and 0", function()
      assert.are.equal(Hash.hash(1), Hash.hash(1.0))
      assert.are.equal(Hash.hash(0), Hash.hash(-0.0))
      assert.are.equal(0, Hash.hash(-0.0))
    end)

    it("give NaN and the infinities one hash each", function()
      assert.are.equal(Hash.hash(0 / 0), Hash.hash(-(0 / 0)))
      assert.are.equal(Hash.string("NaN"), Hash.hash(0 / 0))
      assert.are.equal(Hash.string("Infinity"), Hash.hash(math.huge))
      assert.are.equal(Hash.string("-Infinity"), Hash.hash(-math.huge))
    end)

    it("hash a negative whole number into range", function()
      assert.are.equal(P - 5, Hash.number(-5))
      assert.are.equal(P - 1, Hash.number(-1))
      local h = Hash.number(-(2 ^ 53) + 1)
      assert.is_true(h >= 0 and h < P)
    end)

    it("hash a 5.4 integer above 2^53 like the float it equals", function()
      local tointeger = rawget(math, "tointeger")
      local big = tointeger and tointeger(2 ^ 60)
      if not big then
        return -- LuaJIT has no integers
      end
      assert.are.equal(Hash.hash(2 ^ 60), Hash.hash(big))
    end)
  end)

  it("gives a value the same random number every time, and two tables different ones", function()
    local a, b = {}, {}
    assert.are.equal(Hash.random(a), Hash.random(a))
    assert.are_not.equal(Hash.random(a), Hash.random(b))
    assert.are.equal(Hash.hash(print), Hash.hash(print))
    assert.are_not.equal(Hash.hash(print), Hash.hash(tostring))
  end)

  it("hashes a table's entries in any order, and an array in order", function()
    local ordered = { 1, 2 }
    local shuffled = {}
    shuffled[2] = 2
    shuffled[1] = 1
    assert.are.equal(Hash.hash(ordered), Hash.hash(shuffled))
    assert.are_not.equal(Hash.array({ 1, 2 }), Hash.array({ 2, 1 }))
    assert.are.equal(
      Hash.structure({ x = 1, y = 2 }),
      Hash.structureKeys({ x = 1, y = 2 }, { "x", "y" })
    )
  end)

  it("honours a list's n, nil items included", function()
    assert.are_not.equal(Hash.array({ n = 1 }), Hash.array({ n = 2 }))
    assert.are.equal(Hash.array({ 1, n = 1 }), Hash.array({ 1, 2, n = 1 }))
  end)

  describe("metatables", function()
    it("hash a table without __hash from its fields and its metatable", function()
      local mtA, mtB = {}, {}
      local a1 = setmetatable({ x = 1 }, mtA)
      local a2 = setmetatable({ x = 1 }, mtA)
      local b = setmetatable({ x = 1 }, mtB)
      assert.are.equal(Hash.hash(a1), Hash.hash(a2))
      assert.are_not.equal(Hash.hash(a1), Hash.hash(b))
      assert.are_not.equal(Hash.hash(a1), Hash.hash({ x = 1 }))
    end)

    it("use __hash, read raw, never through __index", function()
      local mt = {
        __hash = function()
          return 42
        end,
      }
      assert.are.equal(42, Hash.hash(setmetatable({}, mt)))
      assert.is_true(Hash.isHash(setmetatable({}, mt)))
      local indexed = setmetatable({}, {
        __index = function()
          error("__index was used")
        end,
      })
      assert.is_false(Hash.isHash(indexed))
      Hash.hash(indexed)
    end)

    it("raise when __hash returns something other than a number", function()
      local mt = {
        __name = "Point",
        __hash = function()
          return "no"
        end,
      }
      local outer = { setmetatable({}, mt) }
      local ok, err = pcall(Hash.hash, outer)
      assert.is_false(ok)
      ---@diagnostic disable-next-line: param-type-mismatch
      assert.matches("Point's __hash returned a string", err)
      -- The next call starts clean: `outer` isn't left marked as being hashed.
      assert.is_false((pcall(Hash.hash, outer)))
      assert.are.equal(Hash.hash({ 1 }), Hash.hash({ 1 }))
    end)

    it("hash a table passed to byReferenceUnsafe by identity", function()
      local t = Equal.byReferenceUnsafe({ 1 })
      assert.are.equal(Hash.random(t), Hash.hash(t))
    end)
  end)

  it("hashes cycles", function()
    local a = {}
    a.self = a
    local b, c = {}, {}
    b.other, c.other = c, b
    assert.is_number(Hash.hash(a))
    assert.is_number(Hash.hash(b))
    local d = {}
    d.self = d
    assert.are.equal(Hash.hash(a), Hash.hash(d))
  end)

  it("caches a table's hash, as in v4", function()
    local t = { 1 }
    local before = Hash.hash(t)
    t[2] = 2
    assert.are.equal(before, Hash.hash(t))
    assert.are_not.equal(before, Hash.hash({ 1, 2 }))
  end)

  it("doesn't cache a hash that went through a back edge", function()
    local a, b = {}, {}
    a.b, b.a = b, a
    -- Entered at a, b's hash depends on the entry point, so it isn't kept.
    Hash.hash(a)
    b.extra = true
    local fresh, freshA = { extra = true }, {}
    fresh.a, freshA.b = freshA, fresh
    assert.are.equal(Hash.hash(fresh), Hash.hash(b))
  end)

  -- LuaJIT's Lua stack ends the recursion near 3,000 levels, and busted's
  -- own frames take some of it (§48), so the chain is 1,000 deep.
  it("hashes a deep chain", function()
    local chain = {}
    for _ = 1, 1000 do
      chain = { chain }
    end
    assert.is_number(Hash.hash(chain))
  end)
end)
