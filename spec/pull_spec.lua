-- Pull and Take (specifications/99-stream.md §99.3, §99.4), and Cause.done
-- (§99.1). Ground truth: m12-pull.mjs under effect@4.1.5.

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Exit = leffect.Exit
local Pull = leffect.Pull
local Queue = leffect.Queue
local Take = leffect.Take
local h = require("spec.helpers")

local function reasons(...)
  local list = {}
  for i = 1, select("#", ...) do
    local cause = select(i, ...)
    for _, reason in ipairs(cause.reasons) do
      list[#list + 1] = reason
    end
  end
  return Cause.fromReasons(list)
end

local causes = {
  done = Cause.fail(Cause.Done(7)),
  doneVoid = Cause.fail(Cause.Done()),
  doneInterrupt = reasons(Cause.fail(Cause.Done(7)), Cause.interrupt(3)),
  doneFail = reasons(Cause.fail("e"), Cause.fail(Cause.Done(7))),
  doneDie = reasons(Cause.fail(Cause.Done(7)), Cause.die("d")),
  twoDones = reasons(Cause.fail(Cause.Done(1)), Cause.fail(Cause.Done(2))),
  noDone = Cause.fail("e"),
  interruptOnly = Cause.interrupt(3),
  empty = Cause.empty,
}

-- The reasons of a cause as text, as m12-pull.out shows them.
local function show(cause)
  local parts = {}
  for i, reason in ipairs(cause.reasons) do
    if reason._tag == "Fail" then
      if Cause.isDone(reason.error) then
        parts[i] = "Fail(Done:" .. tostring(reason.error.value) .. ")"
      else
        parts[i] = "Fail(" .. tostring(reason.error) .. ")"
      end
    elseif reason._tag == "Die" then
      parts[i] = "Die(" .. tostring(reason.defect) .. ")"
    else
      parts[i] = reason._tag
    end
  end
  return table.concat(parts, ",")
end

local run = Effect.runSyncExit

describe("Cause.done", function()
  it("without a value is one shared effect", function()
    assert.are.equal(Cause.done(), Cause.done())
    assert.are_not.equal(Cause.done(1), Cause.done(1))
  end)

  it("fails with Cause.Done(value)", function()
    local cause = h.causeOf(run(Cause.done(9)))
    assert.are.equal("Fail(Done:9)", show(cause))
    assert.is_true(Cause.isDone(cause.reasons[1].error))
    local void = h.causeOf(run(Cause.done()))
    assert.are.equal(Cause.Done(), void.reasons[1].error)
  end)
end)

describe("Pull", function()
  it("isDoneCause finds a Done among the reasons", function()
    for name, expected in pairs({
      done = true,
      doneVoid = true,
      doneInterrupt = true,
      doneFail = true,
      doneDie = true,
      twoDones = true,
      noDone = false,
      interruptOnly = false,
      empty = false,
    }) do
      assert.are.equal(expected, Pull.isDoneCause(causes[name]), name)
    end
  end)

  it("isDoneFailure checks one reason", function()
    assert.is_true(Pull.isDoneFailure(causes.done.reasons[1]))
    assert.is_false(Pull.isDoneFailure(causes.noDone.reasons[1]))
    assert.is_false(Pull.isDoneFailure(Cause.die(Cause.Done()).reasons[1]))
  end)

  it("filterDone passes a Done with interrupts only", function()
    local r = Pull.filterDone(causes.done)
    assert.are.equal("Success", r._tag)
    assert.are.equal(causes.done.reasons[1].error, r.success)
    assert.are.equal(7, Pull.filterDone(causes.doneInterrupt).success.value)
    assert.are.equal(1, Pull.filterDone(causes.twoDones).success.value)
    assert.are.equal(Cause.Done(), Pull.filterDone(causes.doneVoid).success)
  end)

  it("filterDone drops the Dones when another reason is there", function()
    local r = Pull.filterDone(causes.doneFail)
    assert.are.equal("Failure", r._tag)
    assert.are.equal("Fail(e)", show(r.failure))
    assert.are.equal("Die(d)", show(Pull.filterDone(causes.doneDie).failure))
  end)

  it("filterDone fails with the cause itself when there is no Done", function()
    for _, name in ipairs({ "noDone", "interruptOnly", "empty" }) do
      local r = Pull.filterDone(causes[name])
      assert.are.equal("Failure", r._tag)
      assert.are.equal(causes[name], r.failure)
    end
  end)

  it("filterDoneVoid is filterDone", function()
    assert.are.equal(Pull.filterDone, Pull.filterDoneVoid)
  end)

  it("filterNoDone passes a cause without a Done", function()
    assert.are.equal("Success", Pull.filterNoDone(causes.noDone)._tag)
    assert.are.equal(causes.noDone, Pull.filterNoDone(causes.noDone).success)
    assert.are.equal("Success", Pull.filterNoDone(causes.interruptOnly)._tag)
    assert.are.equal("Success", Pull.filterNoDone(causes.empty)._tag)
    local r = Pull.filterNoDone(causes.doneDie)
    assert.are.equal("Failure", r._tag)
    assert.are.equal(causes.doneDie, r.failure)
  end)

  it("filterDoneLeftover gives the Done's value", function()
    assert.are.equal(7, Pull.filterDoneLeftover(causes.done).success)
    assert.are.equal(7, Pull.filterDoneLeftover(causes.doneInterrupt).success)
    local void = Pull.filterDoneLeftover(causes.doneVoid)
    assert.are.equal("Success", void._tag)
    assert.is_nil(void.success)
    assert.are.equal("Fail(e)", show(Pull.filterDoneLeftover(causes.doneFail).failure))
    assert.are.equal(causes.noDone, Pull.filterDoneLeftover(causes.noDone).failure)
  end)

  it("doneExitFromCause gives an Exit", function()
    assert.are.equal(7, h.valueOf(Pull.doneExitFromCause(causes.done)))
    assert.are.equal(1, h.valueOf(Pull.doneExitFromCause(causes.twoDones)))
    assert.is_nil(h.valueOf(Pull.doneExitFromCause(causes.doneVoid)))
    assert.are.equal("Die(d)", show(h.causeOf(Pull.doneExitFromCause(causes.doneDie))))
    assert.are.equal("Interrupt", show(h.causeOf(Pull.doneExitFromCause(causes.interruptOnly))))
    assert.are.equal("", show(h.causeOf(Pull.doneExitFromCause(causes.empty))))
  end)

  it("catchDone recovers from a Done only", function()
    local function got(leftover)
      return Effect.succeed("got " .. tostring(leftover))
    end
    assert.are.equal("got 5", h.valueOf(run(Pull.catchDone(Cause.done(5), got))))
    assert.are.equal("Fail(e)", show(h.causeOf(run(Pull.catchDone(Effect.fail("e"), got)))))
    assert.are.equal(1, h.valueOf(run(Pull.catchDone(Effect.succeed(1), got))))
    local doneDie = Effect.failCause(causes.doneDie)
    assert.are.equal("Die(d)", show(h.causeOf(run(Pull.catchDone(doneDie, got)))))
  end)

  it("matchEffect sends each outcome to its handler", function()
    local options = {
      onSuccess = function(a)
        return Effect.succeed("s" .. a)
      end,
      onFailure = function(cause)
        return Effect.succeed("f" .. show(cause))
      end,
      onDone = function(leftover)
        return Effect.succeed("d" .. leftover)
      end,
    }
    assert.are.equal("s1", h.valueOf(run(Pull.matchEffect(Effect.succeed(1), options))))
    assert.are.equal("d2", h.valueOf(run(Pull.matchEffect(Cause.done(2), options))))
    assert.are.equal("fFail(e)", h.valueOf(run(Pull.matchEffect(Effect.fail("e"), options))))
    local doneFail = Effect.failCause(causes.doneFail)
    assert.are.equal("fFail(e)", h.valueOf(run(Pull.matchEffect(doneFail, options))))
  end)

  it("matchEffect doesn't send onSuccess's failure to onFailure", function()
    local exit = run(Pull.matchEffect(Effect.succeed(1), {
      onSuccess = function()
        return Effect.fail("x")
      end,
      onFailure = function()
        return Effect.succeed("f")
      end,
      onDone = function()
        return Effect.succeed("d")
      end,
    }))
    assert.are.equal("Fail(x)", show(h.causeOf(exit)))
  end)

  it("checks its arguments", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Pull.filterDone("nope")
    end, "Pull.filterDone: expected a Cause, got nope")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Pull.isDoneCause(nil)
    end, "Pull.isDoneCause: expected a Cause, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Pull.catchDone(Effect.void, nil)
    end, "Pull.catchDone: expected a function, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: missing-fields
      Pull.matchEffect(Effect.void, {})
    end, "Pull.matchEffect: expected a function, got nil")
  end)
end)

describe("Queue on Pull's Done filter", function()
  it("a queue ended with a Done and an interrupt counts as finished", function()
    local q = Effect.runSync(Queue.unbounded())
    assert.is_true(Queue.failCauseUnsafe(q, causes.doneInterrupt))
    assert.are.same({ n = 0 }, h.valueOf(run(Queue.collect(q))))
  end)

  it("a queue ended with a Done and a defect fails with the defect", function()
    local q = Effect.runSync(Queue.unbounded())
    assert.is_true(Queue.failCauseUnsafe(q, causes.doneDie))
    assert.are.equal("Fail(Done:7),Die(d)", show(h.causeOf(run(Queue.collect(q)))))
  end)
end)

describe("Take.toPull", function()
  it("a chunk succeeds with the chunk", function()
    local chunk = { 1, 2, n = 2 }
    assert.are.equal(chunk, h.valueOf(run(Take.toPull(chunk))))
  end)

  it("a success fails with Done of its value", function()
    assert.are.equal("Fail(Done:3)", show(h.causeOf(run(Take.toPull(Exit.succeed(3))))))
    local void = h.causeOf(run(Take.toPull(Exit.void)))
    assert.are.equal(Cause.Done(), void.reasons[1].error)
  end)

  it("a failure is returned as it is", function()
    local failure = Exit.fail("e")
    assert.are.equal(failure, Take.toPull(failure))
  end)

  it("checks its argument", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Take.toPull(1)
    end, "Take.toPull: expected a chunk or an Exit, got 1")
  end)
end)
