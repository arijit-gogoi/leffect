-- Cause.pretty (specifications/76-loggers.md §77.1). Expected text comes from
-- v4 4.1.5 under Node (%TEMP%/v4scripts/log.mjs, tag.mjs, tag2.mjs).

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Option = leffect.Option
local Result = leffect.Result
local h = require("spec.helpers")

local pretty = Cause.pretty

local function both(a, b)
  return Cause.combine(a, b)
end

describe("Cause.pretty", function()
  it("gives the empty text for the empty cause", function()
    assert.are.equal("", pretty(Cause.empty))
  end)

  it("prints strings and numbers as Error", function()
    assert.are.equal("Error: boom", pretty(Cause.fail("boom")))
    assert.are.equal("Error: 42", pretty(Cause.fail(42)))
    assert.are.equal("Error: 1.5", pretty(Cause.fail(1.5)))
    assert.are.equal("Error: true", pretty(Cause.fail(true)))
  end)

  it("calls nil and false unknown errors, but not 0 or the empty string", function()
    assert.are.equal("Error: Unknown error: nil", pretty(Cause.fail(nil)))
    assert.are.equal("Error: Unknown error: false", pretty(Cause.fail(false)))
    assert.are.equal("Error: 0", pretty(Cause.fail(0)))
    assert.are.equal("Error: ", pretty(Cause.fail("")))
  end)

  it("names a tagged table by its tag", function()
    assert.are.equal(
      "NotFound: no user",
      pretty(Cause.fail({ _tag = "NotFound", message = "no user" }))
    )
    assert.are.equal('NotFound: {"_tag":"NotFound"}', pretty(Cause.fail({ _tag = "NotFound" })))
  end)

  it("uses a name field first", function()
    assert.are.equal("MyErr: m", pretty(Cause.fail({ name = "MyErr", message = "m" })))
    assert.are.equal("MyErr: m", pretty(Cause.fail({ name = "MyErr", _tag = "T", message = "m" })))
  end)

  it("prints a plain table through the formatter", function()
    assert.are.equal('Error: {"a":1}', pretty(Cause.fail({ a = 1 })))
    assert.are.equal('Error: [1,"a"]', pretty(Cause.fail({ 1, "a" })))
  end)

  it("uses __tostring when there is no message", function()
    local custom = setmetatable({}, {
      __tostring = function()
        return "custom"
      end,
    })
    assert.are.equal("Error: custom", pretty(Cause.fail(custom)))
  end)

  it("falls back to the formatter when __tostring raises", function()
    local broken = setmetatable({ a = 1 }, {
      __tostring = function()
        error("no")
      end,
    })
    assert.are.equal('Error: {"a":1}', pretty(Cause.fail(broken)))
  end)

  it("keeps the name Error for data values", function()
    assert.are.equal("Error: some(1)", pretty(Cause.fail(Option.some(1))))
    assert.are.equal("Error: none()", pretty(Cause.fail(Option.none())))
    assert.are.equal('Error: failure("e")', pretty(Cause.fail(Result.fail("e"))))
  end)

  it("prints Leffect's own errors by their tag", function()
    assert.are.equal(
      "NoSuchElementError: gone",
      pretty(Cause.fail(Cause.NoSuchElementError("gone")))
    )
  end)

  it("prints a function by its format text", function()
    assert.are.equal("Error: [function]", pretty(Cause.fail(print)))
  end)

  it("prints one block per Fail and Die, skipping interrupts", function()
    assert.are.equal("Error: a\nError: b", pretty(both(Cause.fail("a"), Cause.fail("b"))))
    assert.are.equal("Error: d\nError: f", pretty(both(Cause.die("d"), Cause.fail("f"))))
    assert.are.equal("Error: x", pretty(both(Cause.fail("x"), Cause.interrupt(1))))
  end)

  it("prints v4's block for interrupts alone", function()
    assert.are.equal(
      "InterruptError: All fibers interrupted without error {\n"
        .. "  [cause]: InterruptCause: The fiber was interrupted by:\n"
        .. "      at fiber (#3)\n"
        .. "}",
      pretty(Cause.interrupt(3))
    )
    assert.are.equal(
      "InterruptError: All fibers interrupted without error {\n"
        .. "  [cause]: InterruptCause: The fiber was interrupted by:\n"
        .. "      at fiber (#1)\n"
        .. "      at fiber (unknown)\n"
        .. "}",
      pretty(both(Cause.interrupt(1), Cause.interrupt(nil)))
    )
  end)

  it("nests a cause field", function()
    assert.are.equal(
      "Error: outer {\n  [cause]: Error: inner\n}",
      pretty(Cause.fail({ message = "outer", cause = { message = "inner" } }))
    )
    assert.are.equal(
      "Error: a {\n  [cause]: Error: b {\n    [cause]: Error: c\n  }\n}",
      pretty(Cause.fail({ message = "a", cause = { message = "b", cause = "c" } }))
    )
  end)

  it("doesn't print a table twice in its own cause chain", function()
    local loop = { message = "loop" }
    loop.cause = loop
    assert.are.equal("Error: loop", pretty(Cause.fail(loop)))
  end)

  it("adds a Die's trace after the first line", function()
    assert.are.equal(
      "Error: d\nstack traceback:\n\tx",
      pretty(Cause.die("d", "stack traceback:\n\tx"))
    )
    local exit = Effect.runSyncExit(Effect.sync(function()
      error("thrown", 0)
    end))
    local text = pretty(h.causeOf(exit))
    assert.are.equal("Error: thrown\n", text:sub(1, 14))
    assert.is_truthy(text:find("stack traceback", 1, true))
  end)
end)
