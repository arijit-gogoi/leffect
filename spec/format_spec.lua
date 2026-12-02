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

describe("format.json (specifications/76-loggers.md §77.3)", function()
  local json = fmt.json

  it("prints scalars as JSON.stringify does", function()
    assert.are.equal("null", json(nil))
    assert.are.equal("true", json(true))
    assert.are.equal("false", json(false))
    assert.are.equal("1.5", json(1.5))
    assert.are.equal("null", json(0 / 0))
    assert.are.equal("null", json(math.huge))
    assert.are.equal("null", json(-math.huge))
    assert.are.equal('"a\\"b\\\\\\n"', json('a"b\\\n'))
  end)

  it("prints a value with __tostring as its text", function()
    assert.are.equal('"1000 millis"', json(Duration.seconds(1)))
  end)

  it("prints lists, with null for holes and values JSON lacks", function()
    assert.are.equal('[1,"a",[2]]', json({ 1, "a", { 2 } }))
    assert.are.equal("[1,null,3]", json({ 1, nil, 3, n = 3 }))
    assert.are.equal("[null,null]", json({ print, 0 / 0, n = 2 }))
    assert.are.equal("[]", json({}))
    assert.are.equal("[]", json({ n = 0 }))
  end)

  it("prints records in sorted key order, dropping values JSON lacks", function()
    assert.are.equal('{"a":1,"b":{"c":null}}', json({ b = { c = 0 / 0 }, a = 1 }))
    assert.are.equal('{"a":1}', json({ a = 1, f = print }))
    assert.are.equal('{"k":"v","1.5":true}', json({ k = "v", [1.5] = true }))
  end)

  it("drops a table already being printed", function()
    local t = { a = 1 }
    t.self = t
    assert.are.equal('{"a":1}', json(t))
    local list = { 1 }
    list[2] = list
    assert.are.equal("[1,null]", json(list))
  end)
end)

-- Expected texts come from Node's JSON.stringify(value, null, space).
describe("format.json with an indent (specifications/83-spans.md §84.5)", function()
  local json = fmt.json

  it("puts each list item on its own line", function()
    assert.are.equal('[\n  1,\n  "a"\n]', json({ 1, "a" }, 2))
    assert.are.equal("[\n  1,\n  null\n]", json({ 1, nil, n = 2 }, 2))
  end)

  it("writes pairs as key, colon, space, value", function()
    assert.are.equal('{\n  "a": 1,\n  "b": "x"\n}', json({ a = 1, b = "x" }, 2))
  end)

  it("indents nested containers one step more", function()
    assert.are.equal(
      '{\n  "a": [\n    1,\n    {\n      "b": 2\n    }\n  ],\n  "c": "d"\n}',
      json({ a = { 1, { b = 2 } }, c = "d" }, 2)
    )
    assert.are.equal(
      '{\n  "a": {\n    "b": {\n      "c": [\n        1\n      ]\n    }\n  }\n}',
      json({ a = { b = { c = { 1 } } } }, 2)
    )
    assert.are.equal("[\n  []\n]", json({ {} }, 2))
  end)

  it("keeps empty containers on one line", function()
    assert.are.equal("[]", json({}, 2))
    assert.are.equal("[]", json({ n = 0 }, 2))
    assert.are.equal("{}", json({ f = print }, 2))
  end)

  it("leaves values that aren't containers as they are", function()
    assert.are.equal('"s"', json("s", 2))
    assert.are.equal("5", json(5, 2))
    assert.are.equal("null", json(nil, 2))
  end)

  it("lays out like JSON.stringify for other spaces", function()
    assert.are.equal('{"a":1}', json({ a = 1 }, 0))
    assert.are.equal('{\n  "a": [\n    1\n  ]\n}', json({ a = { 1 } }, 2.7))
    assert.are.equal(
      '{\n          "a": [\n                    1\n          ]\n}',
      json({ a = { 1 } }, 12)
    )
  end)

  it("gives M9's text without a space", function()
    assert.are.equal('{"a":[1,{"b":2}]}', json({ a = { 1, { b = 2 } } }))
  end)
end)
