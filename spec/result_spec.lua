-- Result (specifications/68-result.md §68). Expected values come from v4
-- 4.1.5 under Node (§71).

local leffect = require("leffect")
local Option, Result, Effect, Exit, Equal, Hash =
  leffect.Option, leffect.Result, leffect.Effect, leffect.Exit, leffect.Equal, leffect.Hash
local succeed, fail = Result.succeed, Result.fail
local some, none = Option.some, Option.none

local function str(v)
  return tostring(v)
end

describe("Result", function()
  describe("data, not effects (invariant 37)", function()
    it("is no Exit and no effect, though its tags are Exit's", function()
      assert.are.equal("Success", succeed(1)._tag)
      assert.is_false(Exit.isExit(succeed(1)))
      assert.is_false(Exit.isExit(fail(1)))
      assert.is_false(Effect.isEffect(succeed(1)))
      ---@diagnostic disable-next-line: param-type-mismatch
      local exit = Effect.runSyncExit(succeed(1))
      assert.are.equal("Die", exit.cause.reasons[1]._tag)
    end)
  end)

  describe("values and text", function()
    it("matches v4", function()
      assert.are.equal("success(1)", str(succeed(1)))
      assert.are.equal('failure("e")', str(fail("e")))
      assert.are.equal("success(none())", str(succeed(none())))
      assert.are.equal("failure(nil)", str(Result.failVoid))
      assert.are.equal("success(nil)", str(Result.void))
      assert.are.equal("success(none())", str(Result.succeedNone))
      assert.are.equal("success(some(1))", str(Result.succeedSome(1)))
    end)

    it("tells Results apart", function()
      assert.is_true(Result.isResult(fail(nil)))
      assert.is_false(Result.isResult(Exit.succeed(1)))
      assert.is_true(Result.isSuccess(succeed(nil)))
      assert.is_true(Result.isFailure(fail(nil)))
    end)
  end)

  describe("equality (invariant 38)", function()
    it("compares tags and payloads", function()
      assert.is_true(Equal.equals(succeed(1), succeed(1)))
      assert.is_false(Equal.equals(succeed(1), fail(1)))
      assert.is_true(Equal.equals(fail({ 1 }), fail({ 1 })))
      assert.is_false(Equal.equals(succeed(1), Exit.succeed(1)))
      assert.is_false(Equal.equals(succeed(1), some(1)))
    end)

    it("hashes equal values alike", function()
      assert.are.equal(Hash.hash(succeed(1)), Hash.hash(succeed(1)))
      assert.are.equal(Hash.hash(fail(false)), Hash.hash(fail(false)))
    end)
  end)

  describe("getters", function()
    it("getOrThrow raises the failure as is", function()
      local ok, err = pcall(Result.getOrThrow, fail("bad"))
      assert.is_false(ok)
      assert.are.equal("bad", err)
      local t = { _tag = "Bad" }
      ok, err = pcall(Result.getOrThrow, fail(t))
      assert.is_false(ok)
      assert.are.equal(t, err)
      assert.are.equal(1, Result.getOrThrow(succeed(1)))
    end)

    it("getOrThrowWith", function()
      local ok, err = pcall(Result.getOrThrowWith, fail("bad"), function(e)
        return "w:" .. e
      end)
      assert.is_false(ok)
      assert.are.equal("w:bad", err)
    end)

    it("getOrElse, getOrNull, merge, match", function()
      assert.are.equal(
        3,
        Result.getOrElse(fail(2), function(e)
          return e + 1
        end)
      )
      assert.is_nil(Result.getOrNull(fail(2)))
      assert.are.equal(Result.getOrNull, Result.getOrUndefined)
      assert.are.equal(2, Result.merge(fail(2)))
      assert.are.equal(
        "f2",
        Result.match(fail(2), {
          onFailure = function(e)
            return "f" .. e
          end,
          onSuccess = function(a)
            return "s" .. a
          end,
        })
      )
      assert.are.equal(none(), Result.getSuccess(fail(1)))
      assert.are.equal("some(1)", str(Result.getFailure(fail(1))))
    end)
  end)

  describe("constructors", function()
    it("fromNullishOr", function()
      local onNil = function()
        return "was nil"
      end
      assert.are.equal('failure("was nil")', str(Result.fromNullishOr(nil, onNil)))
      assert.are.equal("success(0)", str(Result.fromNullishOr(0, onNil)))
      assert.are.equal("success(false)", str(Result.fromNullishOr(false, onNil)))
    end)

    it("fromOption", function()
      local onNone = function()
        return "none"
      end
      assert.are.equal('failure("none")', str(Result.fromOption(none(), onNone)))
      assert.are.equal("success(1)", str(Result.fromOption(some(1), onNone)))
    end)

    it("liftPredicate in both forms", function()
      local positive = function(n)
        return n > 0
      end
      local bad = function(n)
        return "bad " .. n
      end
      assert.are.equal('failure("bad 0")', str(Result.liftPredicate(0, positive, bad)))
      assert.are.equal("success(1)", str(Result.liftPredicate(positive, bad)(1)))
    end)
  end)

  describe("transforming", function()
    it("map, mapError, mapBoth, flatMap", function()
      local inc = function(n)
        return n + 1
      end
      assert.are.equal("success(2)", str(Result.map(succeed(1), inc)))
      assert.are.equal("failure(1)", str(Result.map(fail(1), inc)))
      assert.are.equal("failure(2)", str(Result.mapError(fail(1), inc)))
      assert.are.equal(
        "failure(3)",
        str(Result.mapBoth(fail(2), {
          onFailure = inc,
          onSuccess = function(a)
            return a
          end,
        }))
      )
      assert.are.equal("failure(1)", str(Result.flatMap(succeed(1), fail)))
    end)

    it("andThen's forms", function()
      assert.are.equal(
        "success(2)",
        str(Result.andThen(succeed(1), function(n)
          return n + 1
        end))
      )
      assert.are.equal("failure(1)", str(Result.andThen(succeed(1), fail)))
      assert.are.equal("success(9)", str(Result.andThen(succeed(1), succeed(9))))
      assert.are.equal("success(5)", str(Result.andThen(succeed(1), 5)))
      assert.are.equal("failure(0)", str(Result.andThen(fail(0), 5)))
    end)

    it("flip, orElse, filterOrFail, tap", function()
      assert.are.equal("failure(1)", str(Result.flip(succeed(1))))
      assert.are.equal("success(1)", str(Result.flip(fail(1))))
      assert.are.equal(
        "success(6)",
        str(Result.orElse(fail(2), function(e)
          return succeed(e * 3)
        end))
      )
      assert.are.equal(
        'failure("small 1")',
        str(Result.filterOrFail(succeed(1), function(n)
          return n > 1
        end, function(n)
          return "small " .. n
        end))
      )
      local seen
      local r = succeed(1)
      assert.are.equal(
        r,
        Result.tap(r, function(a)
          seen = a
        end)
      )
      assert.are.equal(1, seen)
    end)

    it("transposeOption and transposeMapOption", function()
      assert.are.equal("success(some(1))", str(Result.transposeOption(some(succeed(1)))))
      assert.are.equal("success(none())", str(Result.transposeOption(none())))
      assert.are.equal("failure(1)", str(Result.transposeMapOption(some(1), fail)))
    end)
  end)

  describe("combining", function()
    it("all stops at the first failure", function()
      assert.are.equal('failure("x")', str(Result.all({ succeed(1), fail("x"), fail("y") })))
      assert.are.equal("success([1,2])", str(Result.all({ succeed(1), succeed(2) })))
      assert.are.equal(
        'success({"a":1,"b":2})',
        str(Result.all({ a = succeed(1), b = succeed(2) }))
      )
      assert.are.equal("success([])", str(Result.all({})))
    end)
  end)

  describe("methods", function()
    it("work like the functions", function()
      assert.are.equal(
        "success(2)",
        str(succeed(1):map(function(n)
          return n + 1
        end))
      )
      assert.is_true(fail(1):isFailure())
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Result.map(Exit.succeed(1), tostring)
      end)
    end)
  end)

  describe("try, Do notation and gen (below the cut line)", function()
    it("try", function()
      assert.are.equal(
        'failure("boom")',
        str(Result.try(function()
          error("boom", 0)
        end))
      )
      assert.are.equal(
        'failure("caught boom")',
        str(Result.try({
          try = function()
            error("boom", 0)
          end,
          catch = function(e)
            return "caught " .. e
          end,
        }))
      )
      assert.are.equal(
        "success(1)",
        str(Result.try(function()
          return 1
        end))
      )
    end)

    it("Do notation", function()
      local r = Result.Do
        :bind("a", function()
          return succeed(1)
        end)
        :let("b", function(rec)
          return rec.a + 1
        end)
      assert.are.equal('success({"a":1,"b":2})', str(r))
      assert.are.equal('success({"x":1})', str(Result.bindTo(succeed(1), "x")))
    end)

    it("gen stops at the first failure", function()
      local r = Result.gen(function(run)
        local a = run(succeed(1))
        run(fail("e"))
        return a
      end)
      assert.are.equal('failure("e")', str(r))
      assert.are.equal(
        "success(3)",
        str(Result.gen(function(run)
          return run(succeed(1)) + run(succeed(2))
        end))
      )
    end)
  end)
end)
