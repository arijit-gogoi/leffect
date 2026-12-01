-- Random (specifications/53-random.md §53) and withSeed (§54).

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Random = leffect.Random
local h = require("spec.helpers")

-- A Random that returns the given doubles in turn.
local function scripted(...)
  local doubles = { ... }
  local i = 0
  return {
    nextDoubleUnsafe = function()
      i = i + 1
      return doubles[i]
    end,
    nextIntUnsafe = function()
      return 0
    end,
  }
end

local function withDoubles(eff, ...)
  return Effect.runSync(eff:provideService(Random.Random, scripted(...)))
end

describe("Random", function()
  describe("the default", function()
    it("draws doubles in [0, 1) and whole numbers in the safe range", function()
      local doubles = Effect.runSync(Effect.forEach({ n = 1000 }, function()
        return Random.next
      end))
      for i = 1, 1000 do
        assert.is_true(doubles[i] >= 0 and doubles[i] < 1)
      end
      for _ = 1, 1000 do
        local n = Effect.runSync(Random.nextInt)
        assert.is_true(n == math.floor(n) and n >= -(2 ^ 53 - 1) and n <= 2 ^ 53 - 1)
      end
      assert.is_boolean(Effect.runSync(Random.nextBoolean))
    end)
  end)

  describe("with a provided Random", function()
    it("gives nextBoolean true only above 0.5", function()
      assert.is_false(withDoubles(Random.nextBoolean, 0.5))
      assert.is_true(withDoubles(Random.nextBoolean, 0.51))
    end)

    it("includes max in nextIntBetween, unless halfOpen", function()
      assert.are.equal(1, withDoubles(Random.nextIntBetween(1, 6), 0))
      assert.are.equal(6, withDoubles(Random.nextIntBetween(1, 6), 0.999))
      assert.are.equal(5, withDoubles(Random.nextIntBetween(1, 6, { halfOpen = true }), 0.999))
      assert.are.equal(2, withDoubles(Random.nextIntBetween(1.5, 6.5), 0))
      assert.are.equal(6, withDoubles(Random.nextIntBetween(1.5, 6.5), 0.999))
    end)

    it("keeps nextBetween below max when rounding reaches it", function()
      assert.are.equal(1.5, withDoubles(Random.nextBetween(1, 2), 0.5))
      assert.are.equal(2 - 2 ^ -52, withDoubles(Random.nextBetween(1, 2), 1 - 2 ^ -53))
    end)

    it("uses the fiber's Random for next and nextInt", function()
      assert.are.equal(0.25, withDoubles(Random.next, 0.25))
      assert.are.equal(0, withDoubles(Random.nextInt, 0.25))
    end)
  end)

  it("finds the double below max", function()
    local below = Random._below
    assert.are.equal(2 - 2 ^ -52, below(2))
    assert.are.equal(1 - 2 ^ -53, below(1))
    assert.are.equal(3 - 2 ^ -51, below(3))
    assert.are.equal(-(2 ^ -1074), below(0))
    assert.are.equal(-1 - 2 ^ -52, below(-1))
    assert.are.equal(2 ^ -1022 - 2 ^ -1074, below(2 ^ -1022))
  end)

  describe("shuffle", function()
    it("gives a new list with n, holding the same items", function()
      local list = { "a", "b", "c", "d" }
      local result = withDoubles(Random.shuffle(list), 0, 0, 0)
      assert.are_not.equal(list, result)
      assert.are.equal(4, result.n)
      table.sort(result)
      assert.are.same({ "a", "b", "c", "d", n = 4 }, result)
    end)

    it("makes v4's swaps", function()
      -- i = 4: j = floor(0 * 4) + 1 = 1; i = 3: j = min(2, floor(0.99 * 3)) + 1 = 3;
      -- i = 2: j = floor(0.5 * 2) + 1 = 2.
      local result = withDoubles(Random.shuffle({ 1, 2, 3, 4 }), 0, 0.99, 0.5)
      assert.are.same({ 4, 2, 3, 1, n = 4 }, result)
    end)

    it("stays in range for a Random that returns 1, as v4's min does", function()
      assert.are.same({ 1, 2, 3, n = 3 }, withDoubles(Random.shuffle({ 1, 2, 3 }), 1, 1))
      assert.are.equal("c", withDoubles(Random.choice({ "a", "b", "c" }), 1))
    end)

    it("keeps nil items of a list with n", function()
      local result = withDoubles(Random.shuffle({ nil, "x", n = 2 }), 0)
      assert.are.equal(2, result.n)
      assert.are.equal("x", result[1])
      assert.is_nil(result[2])
    end)

    it("reads the list when it runs", function()
      local list = { 1 }
      local eff = Random.shuffle(list)
      list[2] = 2
      assert.are.equal(2, withDoubles(eff, 0.9).n)
    end)
  end)

  describe("choice", function()
    it("fails on an empty list with v4's NoSuchElementError", function()
      local exit = Effect.runSyncExit(Random.choice({}))
      local found, err = Cause.findError(h.causeOf(exit))
      assert.is_true(found)
      assert.are.equal("NoSuchElementError", err._tag)
      assert.are.equal("Cannot select a random element from an empty array", err.message)
    end)

    it("picks the first item for 0, and the last just below 1", function()
      assert.are.equal("a", withDoubles(Random.choice({ "a", "b", "c" }), 0))
      assert.are.equal("c", withDoubles(Random.choice({ "a", "b", "c" }), 1 - 2 ^ -53))
    end)

    it("reads the list when it is called", function()
      local list = { "a" }
      local eff = Random.choice(list)
      list[2] = "b"
      assert.are.equal("a", withDoubles(eff, 0.99))
    end)
  end)

  it("has NoSuchElementError, whose tostring is the tag without a message", function()
    local err = Cause.NoSuchElementError()
    assert.are.equal("NoSuchElementError", err._tag)
    assert.are.equal("NoSuchElementError", tostring(err))
    assert.are.equal("NoSuchElementError: gone", tostring(Cause.NoSuchElementError("gone")))
  end)

  describe("withSeed", function()
    -- From v4's ISAAC_CSPRNG under Node: five nextDoubleUnsafe, then one
    -- nextIntUnsafe, for each seed.
    local golden = {
      {
        0,
        {
          0.18761596091856492,
          0.85621771317383744,
          0.49493102975267533,
          0.98934414943221727,
          0.22261777919714898,
        },
        -418340139354633,
      },
      {
        1,
        {
          0.33594753946764122,
          0.98181453762693172,
          0.61658581433879478,
          0.79390633816879230,
          0.18735087193173228,
        },
        7138018500593789,
      },
      {
        42,
        {
          0.22722485509013191,
          0.82072176227020111,
          0.16356462006064776,
          0.30035612566630077,
          0.27592543501897115,
        },
        984488571617799,
      },
      {
        -1,
        {
          0.71263463571294106,
          0.12064502632579710,
          0.96938611703057354,
          0.34720443863801487,
          0.52483642592693813,
        },
        -7836104824683697,
      },
      {
        2 ^ 32 + 5,
        {
          0.28829460215730029,
          0.73328757234222275,
          0.55660290579287686,
          0.90596694972303904,
          0.37168856067514078,
        },
        5585019316527683,
      },
      {
        "hello",
        {
          0.68264269142238754,
          0.92524197750550397,
          0.17935571601270184,
          0.93050929325456588,
          0.31705381248344833,
        },
        6423207429782137,
      },
      {
        "h\195\169llo w\195\182rld \226\156\147", -- "héllo wörld ✓"
        {
          0.25453760620760846,
          0.46940538318786973,
          0.75402586413036732,
          0.025949402820142020,
          0.88082706878942740,
        },
        1287353728304311,
      },
      {
        string.rep("abcdefghij", 110), -- 1,100 bytes: wraps around
        {
          0.0049006015957476778,
          0.047999279529715944,
          0.84490793273996079,
          0.38915612222909202,
          0.16915381806849006,
        },
        -5113569964538099,
      },
    }
    -- These seeds give seed 0's numbers in v4.
    local likeZero = { 0.5, 0 / 0, "" }

    local function draws(seed)
      local program = Effect.gen(function(run)
        local out = {}
        for i = 1, 5 do
          out[i] = run(Random.next)
        end
        return { out, run(Random.nextInt) }
      end)
      return Effect.runSync(Random.withSeed(program, seed))
    end

    for _, case in ipairs(golden) do
      it(
        "draws v4's numbers for the seed " .. string.format("%q", tostring(case[1]):sub(1, 12)),
        function()
          local got = draws(case[1])
          assert.are.same(case[2], got[1])
          assert.are.equal(case[3], got[2])
        end
      )
    end

    it("treats 0.5, NaN and the empty string as v4 does: like 0", function()
      for _, seed in ipairs(likeZero) do
        assert.are.same(golden[1][2], draws(seed)[1])
      end
    end)

    it("matches v4's 600th draw, across two refills", function()
      local r = Random._isaac(42)
      local d
      for _ = 1, 600 do
        d = r:nextDoubleUnsafe()
      end
      assert.are.equal(0.0010965707971513083, d)
    end)

    it("shuffles as v4 does", function()
      local result =
        Effect.runSync(Random.withSeed(Random.shuffle({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }), 7))
      assert.are.same({ 5, 3, 2, 7, 9, 4, 8, 1, 6, 10, n = 10 }, result)
    end)

    it("draws the same numbers on every run", function()
      local eff = Random.withSeed(
        Effect.forEach({ n = 3 }, function()
          return Random.next
        end),
        "again"
      )
      assert.are.same(Effect.runSync(eff), Effect.runSync(eff))
    end)

    it("stays in [0, 1) over 10,000 draws", function()
      local r = Random._isaac("range")
      for _ = 1, 10000 do
        local d = r:nextDoubleUnsafe()
        assert(d >= 0 and d < 1)
      end
    end)

    it("raises for a seed that isn't a string or a number", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Random.withSeed(Random.next, {})
      end)
    end)
  end)
end)
