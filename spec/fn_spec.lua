-- Effect.fn and Effect.fnUntraced (specifications/83-spans.md §84.3).
-- Expected values come from v4 4.1.5 under Node (%TEMP%/v4scripts/trace.mjs,
-- output in trace.out).

local leffect = require("leffect")
local Effect = leffect.Effect
local Option = leffect.Option
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

describe("Effect.fn (§84.3)", function()
  local scheduler

  before_each(function()
    scheduler = TestScheduler.new()
    scheduler:advance(1000)
  end)

  local function run(effect)
    return (scheduler:run(effect))
  end

  local function grabber()
    local got = {}
    local grab = Effect.currentSpan:flatMap(function(span)
      return Effect.sync(function()
        got[#got + 1] = span
      end)
    end)
    return got, grab
  end

  it("runs the body inside a span named after the function", function()
    local got, grab = grabber()
    local add = Effect.fn("myFn")(function(r, a, b)
      r(grab)
      return a + b
    end)
    assert.are.equal(3, h.valueOf(run(add(1, 2))))
    local span = got[1]
    assert.are.equal("myFn", span.name)
    assert.are.equal("Ended", span.status._tag)
    assert.are.equal(3, h.valueOf(span.status.exit))
  end)

  it("passes the options to the span", function()
    local got, grab = grabber()
    local traced = Effect.fn("myFn2", { attributes = { o = 1 } })(function(r)
      r(grab)
    end)
    run(traced())
    assert.are.same({ o = 1 }, got[1].attributes)
  end)

  it("makes no span without a name, nor in fnUntraced", function()
    local unnamed = Effect.fn(function(r)
      return r(Effect.option(Effect.currentSpan))
    end)
    assert.is_true(Option.isNone(h.valueOf(run(unnamed()))))
    local untraced = Effect.fnUntraced(function(r)
      return r(Effect.option(Effect.currentSpan))
    end)
    assert.is_true(Option.isNone(h.valueOf(run(untraced()))))
    assert.are.equal(
      2,
      h.valueOf(run(Effect.fnUntraced(function(_, a)
        return a + 1
      end)(1)))
    )
  end)

  it("passes every argument, nil included", function()
    local f = Effect.fn("args")(function(_, ...)
      return select("#", ...)
    end)
    assert.are.equal(3, h.valueOf(run(f(nil, 2, nil))))
  end)

  it("applies pipeables with the call's arguments, inside the span", function()
    local piped = Effect.fn("p")(function(_, a)
      return a
    end, function(effect, a)
      return effect:map(function(x)
        return x * 10 + a
      end)
    end)
    assert.are.equal(44, h.valueOf(run(piped(4))))
    local spanned = Effect.fn("q")(function()
      return 1
    end, function(effect)
      return effect:flatMap(function()
        return Effect.currentSpan
      end)
    end)
    assert.are.equal("q", h.valueOf(run(spanned())).name)
  end)

  it("returns what a pipeable returns when it isn't an effect", function()
    local f = Effect.fn("n")(function()
      return 1
    end, function()
      return 42
    end)
    assert.are.equal(42, f())
  end)

  it("calls the body when the effect runs, each time", function()
    local calls = 0
    local f = Effect.fn("c")(function()
      calls = calls + 1
      return calls
    end)
    local effect = f()
    assert.are.equal(0, calls)
    assert.are.equal(1, h.valueOf(run(effect)))
    assert.are.equal(2, h.valueOf(run(effect)))
  end)

  it("checks its arguments", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Effect.fn(42)
    end, "Effect.fn: expected a name or a function, got number")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Effect.fn("n", "opts")
    end, "Effect.fn: the options must be a table, got string")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Effect.fn("n")(nil)
    end, "Effect.fn: the body must be a function, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Effect.fn("n")(function() end, "p")
    end, "Effect.fn: each pipeable must be a function, got string")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Effect.fn(function() end, 1)
    end, "Effect.fn: each pipeable must be a function, got number")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Effect.fnUntraced(nil)
    end, "Effect.fnUntraced: the body must be a function, got nil")
  end)
end)
