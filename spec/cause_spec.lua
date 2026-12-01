-- As in Effect v4, a Cause is a flat list of reasons (Fail, Die and
-- Interrupt) in the order they happened.

local Cause = require("leffect").Cause

local function tags(cause)
  local out = {}
  for i, reason in ipairs(cause.reasons) do
    out[i] = reason._tag
  end
  return out
end

describe("Cause", function()
  describe("constructors", function()
    it("build a cause with a single reason", function()
      assert.are.same({ { _tag = "Fail", error = "e" } }, Cause.fail("e").reasons)
      assert.are.same({ { _tag = "Die", defect = "d", trace = "t" } }, Cause.die("d", "t").reasons)
      assert.are.same({ { _tag = "Die", defect = "d" } }, Cause.die("d").reasons)
      assert.are.same({ { _tag = "Interrupt", fiberId = 7 } }, Cause.interrupt(7).reasons)
      assert.are.same({ { _tag = "Interrupt" } }, Cause.interrupt().reasons)
    end)

    it("empty has no reasons", function()
      assert.are.same({}, Cause.empty.reasons)
      assert.is_true(Cause.isEmpty(Cause.empty))
      assert.is_false(Cause.isEmpty(Cause.fail("e")))
    end)

    it("fromReasons keeps every reason, duplicates included", function()
      local reason = { _tag = "Fail", error = "a" }
      local cause = Cause.fromReasons({ reason, reason })
      assert.is_true(Cause.isCause(cause))
      assert.are.equal(2, #cause.reasons)
      assert.are.equal(reason, cause.reasons[2])
    end)

    it("isCause recognises causes only", function()
      for _, cause in ipairs({ Cause.empty, Cause.fail("e"), Cause.die("d"), Cause.interrupt(1) }) do
        assert.is_true(Cause.isCause(cause))
      end
      assert.is_false(Cause.isCause({ reasons = {} }))
      assert.is_false(Cause.isCause("Fail"))
      assert.is_false(Cause.isCause(nil))
    end)
  end)

  describe("combine", function()
    it("appends the reasons of the second cause, keeping their order", function()
      local cause =
        Cause.combine(Cause.combine(Cause.fail("a"), Cause.die("x")), Cause.interrupt(1))
      assert.are.same({ "Fail", "Die", "Interrupt" }, tags(cause))
    end)

    it("treats the empty cause as the identity", function()
      local fail = Cause.fail("a")
      assert.are.equal(fail, Cause.combine(fail, Cause.empty))
      assert.are.equal(fail, Cause.combine(Cause.empty, fail))
    end)

    it("skips reasons the first cause already has", function()
      assert.are.equal(1, #Cause.combine(Cause.fail("a"), Cause.fail("a")).reasons)
      assert.are.equal(1, #Cause.combine(Cause.die("x", "t1"), Cause.die("x", "t2")).reasons)
      local cause =
        Cause.combine(Cause.interrupt(1), Cause.combine(Cause.interrupt(1), Cause.interrupt(2)))
      assert.are.same({ "Interrupt", "Interrupt" }, tags(cause))
      assert.are.same({ 1, 2 }, Cause.interruptors(cause))
    end)

    it("also drops repeats within the first cause, as 4.1.5 does", function()
      local repeated = Cause.fromReasons({
        { _tag = "Fail", error = "a" },
        { _tag = "Fail", error = "a" },
      })
      local cause = Cause.combine(repeated, Cause.fail("b"))
      assert.are.same({ "a", "b" }, (Cause.failures(cause)))
      assert.are.equal(2, #repeated.reasons)
    end)

    it("returns the first cause when the second adds nothing", function()
      local cause = Cause.combine(Cause.fail("a"), Cause.die("x"))
      assert.are.equal(cause, Cause.combine(cause, Cause.fail("a")))
    end)

    it("returns a new cause when only the first cause had repeats", function()
      local repeated = Cause.fromReasons({
        { _tag = "Fail", error = "a" },
        { _tag = "Fail", error = "a" },
      })
      local cause = Cause.combine(repeated, Cause.fail("a"))
      assert.are_not.equal(repeated, cause)
      assert.are.same({ "a" }, (Cause.failures(cause)))
    end)

    it("keeps reasons of different kinds with equal payloads", function()
      assert.are.same({ "Fail", "Die" }, tags(Cause.combine(Cause.fail("x"), Cause.die("x"))))
    end)

    it("leaves its arguments unchanged", function()
      local a, b = Cause.fail("a"), Cause.fail("b")
      assert.are.same({ "Fail", "Fail" }, tags(Cause.combine(a, b)))
      assert.are.equal(1, #a.reasons)
      assert.are.equal(1, #b.reasons)
    end)
  end)

  describe("addInterrupts", function()
    it("appends only the interrupts whose fiber ID the cause doesn't have", function()
      local cause = Cause.fromReasons({
        { _tag = "Fail", error = "a" },
        { _tag = "Interrupt", fiberId = 1 },
      })
      local interrupts = Cause.fromReasons({
        { _tag = "Interrupt", fiberId = 1 },
        { _tag = "Interrupt", fiberId = 2 },
        { _tag = "Interrupt", fiberId = 2 },
      })
      local added = Cause.addInterrupts(cause, interrupts)
      assert.are.same({ "Fail", "Interrupt", "Interrupt" }, tags(added))
      assert.are.same({ 1, 2 }, Cause.interruptors(added))
    end)

    it("keeps every other reason as it is, duplicates included", function()
      local fail = { _tag = "Fail", error = "a" }
      local cause = Cause.fromReasons({ fail, fail, { _tag = "Die", defect = "x" } })
      local added = Cause.addInterrupts(cause, Cause.interrupt(3))
      assert.are.same({ "Fail", "Fail", "Die", "Interrupt" }, tags(added))
      assert.are.equal(fail, added.reasons[2])
    end)

    it("ignores reasons that are not interrupts", function()
      local cause = Cause.interrupt(1)
      assert.are.equal(cause, Cause.addInterrupts(cause, Cause.fail("a")))
    end)

    it("returns the cause itself when nothing is missing, and never changes it", function()
      local cause = Cause.combine(Cause.fail("a"), Cause.interrupt(1))
      assert.are.equal(cause, Cause.addInterrupts(cause, Cause.interrupt(1)))
      Cause.addInterrupts(cause, Cause.interrupt(2))
      assert.are.equal(2, #cause.reasons)
    end)
  end)

  describe("electDefects", function()
    it("turns every Fail into a Die, in place, when the cause also has a Die", function()
      local cause = Cause.fromReasons({
        { _tag = "Fail", error = "a" },
        { _tag = "Interrupt", fiberId = 1 },
        { _tag = "Die", defect = "x", trace = "t" },
        { _tag = "Fail", error = "b" },
      })
      local elected = Cause.electDefects(cause)
      assert.are.same({ "Die", "Interrupt", "Die", "Die" }, tags(elected))
      assert.are.same({ "a", "x", "b" }, (Cause.defects(elected)))
      assert.is_nil(elected.reasons[1].trace)
      assert.are.equal("t", elected.reasons[3].trace)
      assert.are.same({ "Fail", "Interrupt", "Die", "Fail" }, tags(cause))
    end)

    it("returns a cause with only Fails, only Dies or only interrupts unchanged", function()
      local causes = {
        Cause.combine(Cause.fail("a"), Cause.interrupt(1)),
        Cause.combine(Cause.die("x"), Cause.interrupt(1)),
        Cause.interrupt(1),
        Cause.empty,
      }
      for _, cause in ipairs(causes) do
        assert.are.equal(cause, Cause.electDefects(cause))
      end
    end)
  end)

  describe("findRecoverableError", function()
    it("returns true and the first error when there is no Die", function()
      local cause = Cause.fromReasons({
        { _tag = "Interrupt", fiberId = 1 },
        { _tag = "Fail", error = "a" },
        { _tag = "Fail", error = "b" },
      })
      assert.are.same({ true, "a" }, { Cause.findRecoverableError(cause) })
    end)

    it("returns true for a nil error", function()
      local found, err = Cause.findRecoverableError(Cause.fail(nil))
      assert.is_true(found)
      assert.is_nil(err)
    end)

    it("returns false and the elected cause when there is a Die", function()
      local found, rethrow =
        Cause.findRecoverableError(Cause.combine(Cause.fail("a"), Cause.die("x")))
      assert.is_false(found)
      assert.are.same({ "Die", "Die" }, tags(rethrow))
      assert.are.same({ "a", "x" }, (Cause.defects(rethrow)))
    end)

    it("returns false and the cause itself when there is neither Fail nor Die", function()
      local cause = Cause.interrupt(1)
      assert.are.same({ false, cause }, { Cause.findRecoverableError(cause) })
      assert.are.same({ false, Cause.empty }, { Cause.findRecoverableError(Cause.empty) })
    end)
  end)

  describe("failures and defects", function()
    local cause = Cause.fromReasons({
      { _tag = "Fail", error = "a" },
      { _tag = "Die", defect = "x" },
      { _tag = "Interrupt", fiberId = 1 },
      { _tag = "Fail", error = "b" },
      { _tag = "Die", defect = "y" },
    })

    it("list errors and defects in order", function()
      assert.are.same({ "a", "b" }, (Cause.failures(cause)))
      assert.are.same({ "x", "y" }, (Cause.defects(cause)))
    end)

    it("return empty lists when there are none", function()
      assert.are.same({}, (Cause.failures(Cause.die("x"))))
      assert.are.same({}, (Cause.defects(Cause.fail("a"))))
    end)

    it("also return the count, so nil values are not lost", function()
      local errors, n = Cause.failures(Cause.combine(Cause.fail(nil), Cause.fail("b")))
      assert.are.equal(2, n)
      assert.is_nil(errors[1])
      assert.are.equal("b", errors[2])
    end)
  end)

  describe("interruptors", function()
    it("lists the distinct interrupting fiber IDs in order", function()
      local cause = Cause.fromReasons({
        { _tag = "Interrupt", fiberId = 3 },
        { _tag = "Fail", error = "a" },
        { _tag = "Interrupt" },
        { _tag = "Interrupt", fiberId = 1 },
        { _tag = "Interrupt", fiberId = 3 },
      })
      assert.are.same({ 3, 1 }, Cause.interruptors(cause))
      assert.are.same({}, Cause.interruptors(Cause.fail("a")))
    end)
  end)

  describe("findError and findDefect", function()
    it("return true and the first match", function()
      local cause = Cause.fromReasons({
        { _tag = "Die", defect = "x" },
        { _tag = "Fail", error = "a" },
        { _tag = "Die", defect = "y" },
      })
      assert.are.same({ true, "a" }, { Cause.findError(cause) })
      assert.are.same({ true, "x" }, { Cause.findDefect(cause) })
    end)

    it("return true for a nil value", function()
      local found, err = Cause.findError(Cause.fail(nil))
      assert.is_true(found)
      assert.is_nil(err)
    end)

    it("return false when there is no match", function()
      assert.is_false((Cause.findError(Cause.die("x"))))
      assert.is_false((Cause.findDefect(Cause.interrupt(1))))
      assert.is_false((Cause.findError(Cause.empty)))
    end)
  end)

  describe("predicates", function()
    it("hasFails, hasDies and hasInterrupts look at every reason", function()
      local cause = Cause.fromReasons({
        { _tag = "Interrupt", fiberId = 1 },
        { _tag = "Die", defect = "x" },
        { _tag = "Fail", error = "a" },
      })
      assert.is_true(Cause.hasFails(cause))
      assert.is_true(Cause.hasDies(cause))
      assert.is_true(Cause.hasInterrupts(cause))

      assert.is_false(Cause.hasFails(Cause.die("x")))
      assert.is_false(Cause.hasDies(Cause.fail("a")))
      assert.is_false(Cause.hasInterrupts(Cause.fail("a")))
    end)

    it("hasInterruptsOnly needs at least one reason, and only interrupts", function()
      assert.is_true(Cause.hasInterruptsOnly(Cause.interrupt(1)))
      assert.is_true(Cause.hasInterruptsOnly(Cause.combine(Cause.interrupt(1), Cause.interrupt(2))))
      assert.is_false(Cause.hasInterruptsOnly(Cause.combine(Cause.interrupt(1), Cause.fail("a"))))
      assert.is_false(Cause.hasInterruptsOnly(Cause.die("x")))
      assert.is_false(Cause.hasInterruptsOnly(Cause.empty))
    end)
  end)

  describe("squash", function()
    it("prefers the first failure", function()
      local cause = Cause.fromReasons({
        { _tag = "Die", defect = "x" },
        { _tag = "Fail", error = "a" },
        { _tag = "Fail", error = "b" },
      })
      assert.are.equal("a", Cause.squash(cause))
    end)

    it("falls back to the first defect", function()
      local cause = Cause.fromReasons({
        { _tag = "Interrupt", fiberId = 1 },
        { _tag = "Die", defect = "x" },
        { _tag = "Die", defect = "y" },
      })
      assert.are.equal("x", Cause.squash(cause))
    end)

    it("reports interruption when there is nothing else", function()
      assert.are.equal("All fibers interrupted without error", Cause.squash(Cause.interrupt(1)))
    end)

    it("reports an empty cause", function()
      assert.are.equal("Empty cause", Cause.squash(Cause.empty))
    end)
  end)

  describe("error values", function()
    it("TimeoutError is a tagged table with a message", function()
      local err = Cause.TimeoutError()
      assert.are.equal("TimeoutError", err._tag)
      assert.are.equal("string", type(err.message))
      assert.matches("^TimeoutError: ", tostring(err))
      assert.are.equal("too slow", Cause.TimeoutError("too slow").message)
    end)

    it("AsyncFiberError is a tagged table holding the fiber", function()
      local fiber = {}
      local err = Cause.AsyncFiberError(fiber)
      assert.are.equal("AsyncFiberError", err._tag)
      assert.are.equal(fiber, err.fiber)
      assert.matches("^AsyncFiberError: ", tostring(err))
    end)

    -- Done (specifications/37-queue.md §37.1)
    it("Done without a value is one shared table tagged Done", function()
      local done = Cause.Done()
      assert.are.equal("Done", done._tag)
      assert.is_nil(done.value)
      assert.are.equal(done, Cause.Done())
    end)

    it("Done with a value holds it", function()
      local done = Cause.Done(42)
      assert.are.equal("Done", done._tag)
      assert.are.equal(42, done.value)
      assert.are_not.equal(Cause.Done(), done)
    end)

    it("isDone is true for both Dones, and false for a plain table", function()
      assert.is_true(Cause.isDone(Cause.Done()))
      assert.is_true(Cause.isDone(Cause.Done("x")))
      assert.is_false(Cause.isDone({ _tag = "Done" }))
      assert.is_false(Cause.isDone(nil))
    end)
  end)
end)

-- Equality for causes (specifications/47-runtime-values.md §47.1).
describe("Cause equality", function()
  local leffect = require("leffect")
  local Equal, Hash = leffect.Equal, leffect.Hash

  it("compares causes reason by reason, in order", function()
    local ab = Cause.combine(Cause.fail({ code = 1 }), Cause.die("x"))
    local ab2 = Cause.combine(Cause.fail({ code = 1 }), Cause.die("x"))
    local ba = Cause.combine(Cause.die("x"), Cause.fail({ code = 1 }))
    assert.is_true(Equal.equals(ab, ab2))
    assert.are.equal(Hash.hash(ab), Hash.hash(ab2))
    assert.is_false(Equal.equals(ab, ba))
    assert.is_false(Equal.equals(Cause.fail(1), Cause.fail(2)))
    assert.is_true(Equal.equals(Cause.empty, Cause.fromReasons({})))
  end)

  it("ignores a Die's trace", function()
    assert.is_true(Equal.equals(Cause.die("x", "here"), Cause.die("x", "there")))
    assert.are.equal(Hash.hash(Cause.die("x", "here")), Hash.hash(Cause.die("x", "there")))
  end)

  it("compares Interrupts by fiber ID", function()
    assert.is_true(Equal.equals(Cause.interrupt(1), Cause.interrupt(1)))
    assert.is_false(Equal.equals(Cause.interrupt(1), Cause.interrupt(2)))
    assert.is_false(Equal.equals(Cause.interrupt(1), Cause.fail(1)))
  end)

  it("is never equal to a plain table with the same fields", function()
    local cause = Cause.fail(1)
    assert.is_false(Equal.equals(cause, { reasons = cause.reasons }))
  end)

  describe("combine", function()
    it("drops a Fail whose error is a different but equal table", function()
      local cause =
        Cause.combine(Cause.fail({ _tag = "E", n = 1 }), Cause.fail({ _tag = "E", n = 1 }))
      assert.are.equal(1, #cause.reasons)
    end)

    it("keeps the first of each set of equal reasons, in order", function()
      local first = { _tag = "E" }
      local cause = Cause.combine(
        Cause.fromReasons({ { _tag = "Fail", error = first }, { _tag = "Die", defect = "d" } }),
        Cause.fromReasons({
          { _tag = "Fail", error = { _tag = "E" } },
          { _tag = "Fail", error = "z" },
        })
      )
      assert.are.same({ "Fail", "Die", "Fail" }, tags(cause))
      assert.are.equal(first, cause.reasons[1].error)
      assert.are.equal("z", cause.reasons[3].error)
    end)

    it("returns the left cause when nothing is added", function()
      local left = Cause.fail({ code = 1 })
      assert.are.equal(left, Cause.combine(left, Cause.fail({ code = 1 })))
    end)

    it("neither raises nor drops anything when a user __equals or __hash raises", function()
      local mt = {
        __equals = function()
          error("equals boom")
        end,
        __hash = function()
          return 1
        end,
      }
      local badHash = {
        __equals = function()
          return true
        end,
        __hash = function()
          error("hash boom")
        end,
      }
      local a, b = setmetatable({}, mt), setmetatable({}, mt)
      assert.are.equal(2, #Cause.combine(Cause.fail(a), Cause.fail(b)).reasons)
      assert.are.equal(1, #Cause.combine(Cause.fail(a), Cause.fail(a)).reasons)
      local c, d = setmetatable({}, badHash), setmetatable({}, badHash)
      assert.are.equal(2, #Cause.combine(Cause.fail(c), Cause.fail(d)).reasons)
      assert.are.equal(1, #Cause.combine(Cause.fail(c), Cause.fail(c)).reasons)
    end)
  end)
end)
