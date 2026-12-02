-- The internal formatter (specifications/66-option.md §66.4, decision 103).
-- The text must be the same on Lua 5.4 and LuaJIT.

local fmt = require("leffect.format")
local Duration = require("leffect.duration")

describe("format", function()
  it("prints nil, booleans and strings", function()
    assert.are.equal("nil", fmt.format(nil))
    assert.are.equal("true", fmt.format(true))
    assert.are.equal("false", fmt.format(false))
    assert.are.equal('"a"', fmt.format("a"))
    assert.are.equal('"q\\"b\\\\n\\n\\t\\u0001"', fmt.format('q"b\\n\n\t\1'))
  end)

  it("prints numbers the same on both runtimes", function()
    assert.are.equal("1", fmt.format(1))
    assert.are.equal("1", fmt.format(1.0))
    assert.are.equal("-3", fmt.format(-3))
    assert.are.equal("0", fmt.format(-1 / math.huge))
    assert.are.equal("1.5", fmt.format(1.5))
    assert.are.equal("0.1", fmt.format(0.1))
    assert.are.equal("0.30000000000000004", fmt.format(0.1 + 0.2))
    assert.are.equal("NaN", fmt.format(0 / 0))
    assert.are.equal("Infinity", fmt.format(math.huge))
    assert.are.equal("-Infinity", fmt.format(-math.huge))
    assert.are.equal("9007199254740991", fmt.format(9007199254740991))
    assert.are.equal("1e+300", fmt.format(1e300))
  end)

  it("prints lists and records", function()
    assert.are.equal("[1,2]", fmt.format({ 1, 2 }))
    assert.are.equal("[1,2]", fmt.format({ 1, 2, n = 2 }))
    assert.are.equal("[]", fmt.format({}))
    assert.are.equal("[]", fmt.format({ n = 0 }))
    assert.are.equal('{"a":1}', fmt.format({ a = 1 }))
    assert.are.equal('{"a":1,"b":[true]}', fmt.format({ b = { true }, a = 1 }))
    assert.are.equal('{"a":1,[1]:2}', fmt.format({ [1] = 2, a = 1 }))
    assert.are.equal('{[1]:"x",[3]:"y"}', fmt.format({ [1] = "x", [3] = "y" }))
    assert.are.equal('{"n":5,[1]:1}', fmt.format({ 1, n = 5 }))
  end)

  it("uses __tostring, and marks cycles", function()
    assert.are.equal("[100 millis]", fmt.format({ Duration.millis(100) }))
    local t = { a = 1 }
    t.self = t
    assert.are.equal('{"a":1,"self":[Circular]}', fmt.format(t))
    local shared = { 1 }
    assert.are.equal("[[1],[1]]", fmt.format({ shared, shared }))
  end)

  it("names functions, threads and userdata", function()
    assert.are.equal("[function]", fmt.format(print))
    assert.are.equal("[thread]", fmt.format(coroutine.create(print)))
    assert.are.equal("[userdata]", fmt.format(io.stdout))
  end)
end)
