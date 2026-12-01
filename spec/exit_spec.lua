-- Exit = Success | Failure(Cause). As in Effect TS, an Exit is itself an
-- effect: it can be run, chained and returned from flatMap.

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Exit = leffect.Exit

describe("Exit", function()
  it("succeed builds a Success holding the value", function()
    local exit = Exit.succeed(1)
    assert.are.equal("Success", exit._tag)
    assert.are.equal(1, exit.value)
  end)

  it("void is a Success holding nil", function()
    assert.are.equal("Success", Exit.void._tag)
    assert.is_nil(Exit.void.value)
  end)

  it("fail builds a Failure whose cause is a single Fail", function()
    local err = { _tag = "NotFound" }
    local exit = Exit.fail(err)
    assert.are.equal("Failure", exit._tag)
    assert.are.same({ { _tag = "Fail", error = err } }, exit.cause.reasons)
  end)

  it("die builds a Failure whose cause is a single Die, with an optional trace", function()
    local exit = Exit.die("bug")
    assert.are.equal("Failure", exit._tag)
    assert.are.same({ { _tag = "Die", defect = "bug" } }, exit.cause.reasons)
    assert.are.equal("the trace", Exit.die("bug", "the trace").cause.reasons[1].trace)
  end)

  it("interrupt builds a Failure whose cause is a single Interrupt", function()
    local exit = Exit.interrupt(3)
    assert.are.equal("Failure", exit._tag)
    assert.are.same({ { _tag = "Interrupt", fiberId = 3 } }, exit.cause.reasons)
  end)

  it("failCause builds a Failure holding the cause", function()
    local cause = Cause.interrupt(3)
    local exit = Exit.failCause(cause)
    assert.are.equal("Failure", exit._tag)
    assert.are.equal(cause, exit.cause)
  end)

  it("isSuccess and isFailure tell the two apart", function()
    assert.is_true(Exit.isSuccess(Exit.succeed(nil)))
    assert.is_false(Exit.isFailure(Exit.succeed(nil)))
    assert.is_true(Exit.isFailure(Exit.fail("e")))
    assert.is_false(Exit.isSuccess(Exit.fail("e")))
  end)

  it("isExit recognises exits only", function()
    assert.is_true(Exit.isExit(Exit.succeed(1)))
    assert.is_true(Exit.isExit(Exit.die("d")))
    assert.is_false(Exit.isExit(Effect.sync(function() end)))
    assert.is_false(Exit.isExit(Effect.succeed(1):map(tostring)))
    assert.is_false(Exit.isExit({ _tag = "Success", value = 1 }))
    assert.is_false(Exit.isExit(nil))
    assert.is_false(Exit.isSuccess({ _tag = "Success" }))
  end)

  describe("is an effect", function()
    it("that can be run", function()
      assert.is_true(Effect.isEffect(Exit.succeed(1)))
      assert.are.equal(1, Effect.runSync(Exit.succeed(1)))
      local exit = Effect.runSyncExit(Exit.fail("e"))
      assert.are.equal("e", exit.cause.reasons[1].error)
    end)

    it("that has the effect methods", function()
      local effect = Exit.succeed(1):map(function(n)
        return n + 1
      end)
      assert.are.equal(2, Effect.runSync(effect))
      assert.are.equal("e", Effect.runSync(Exit.fail("e"):catchAll(Effect.succeed)))
    end)

    it("that can be returned from flatMap", function()
      local exit = Effect.runSyncExit(Effect.succeed(1):flatMap(function()
        return Exit.fail("late")
      end))
      assert.are.equal("Failure", exit._tag)
      assert.are.equal("late", exit.cause.reasons[1].error)
    end)
  end)
end)

-- Equality for exits (specifications/47-runtime-values.md §47.2).
describe("Exit equality", function()
  local Equal, Hash = leffect.Equal, leffect.Hash

  it("compares Successes by value, and Failures by cause", function()
    assert.is_true(Equal.equals(Exit.succeed({ 1 }), Exit.succeed({ 1 })))
    assert.are.equal(Hash.hash(Exit.succeed({ 1 })), Hash.hash(Exit.succeed({ 1 })))
    assert.is_false(Equal.equals(Exit.succeed(1), Exit.succeed(2)))
    assert.is_true(Equal.equals(Exit.fail("e"), Exit.fail("e")))
    assert.is_true(Equal.equals(Exit.die("x", "here"), Exit.die("x", "there")))
    assert.is_false(Equal.equals(Exit.fail("e"), Exit.die("e")))
  end)

  it("never equals a Success to a Failure", function()
    assert.is_false(Equal.equals(Exit.succeed(nil), Exit.failCause(Cause.empty)))
  end)

  it("never equals an exit to an effect that isn't one, or to a cause", function()
    assert.is_false(Equal.equals(
      Exit.succeed(1),
      Effect.sync(function()
        return 1
      end)
    ))
    assert.is_false(Equal.equals(Exit.failCause(Cause.fail(1)), Cause.fail(1)))
    assert.is_false(Equal.equals(Cause.fail(1), Exit.failCause(Cause.fail(1))))
  end)

  it("compares effects that aren't exits by their fields, as v4 does", function()
    local f = function()
      return 1
    end
    assert.is_true(Equal.equals(Effect.sync(f), Effect.sync(f)))
    assert.are.equal(Hash.hash(Effect.sync(f)), Hash.hash(Effect.sync(f)))
    assert.is_false(Equal.equals(
      Effect.sync(f),
      Effect.sync(function()
        return 1
      end)
    ))
  end)
end)
