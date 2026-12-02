-- Option (specifications/66-option.md §66–§67). Expected values come from
-- v4 4.1.5 under Node (§71).

local leffect = require("leffect")
local Option, Result, Effect, Exit, Equal, Hash =
  leffect.Option, leffect.Result, leffect.Effect, leffect.Exit, leffect.Equal, leffect.Hash
local some, none = Option.some, Option.none

local function str(v)
  return tostring(v)
end

describe("Option", function()
  describe("data, not effects (invariant 37)", function()
    it("is no effect, and running one dies", function()
      assert.is_false(Effect.isEffect(some(1)))
      assert.is_false(Effect.isEffect(none()))
      assert.is_false(Exit.isExit(some(1)))
      ---@diagnostic disable-next-line: param-type-mismatch
      local exit = Effect.runSyncExit(some(1))
      assert.are.equal("Failure", exit._tag)
      assert.are.equal("Die", exit.cause.reasons[1]._tag)
    end)

    it("dies when run inside Effect.gen", function()
      local exit = Effect.runSyncExit(Effect.gen(function(run)
        ---@diagnostic disable-next-line: param-type-mismatch
        return run(some(1))
      end))
      assert.are.equal("Failure", exit._tag)
      assert.are.equal("Die", exit.cause.reasons[1]._tag)
    end)
  end)

  describe("values", function()
    it("has one none", function()
      assert.are.equal(none(), none())
      assert.are.equal("None", none()._tag)
    end)

    it("allows some(nil)", function()
      local s = some(nil)
      assert.are.equal("Some", s._tag)
      assert.is_true(Option.isSome(s))
      assert.is_true(Option.isSome(Option.void))
      assert.is_nil(Option.void.value)
    end)

    it("tells Options apart", function()
      assert.is_true(Option.isOption(none()))
      assert.is_false(Option.isOption({ _tag = "None" }))
      assert.is_false(Option.isOption(Result.succeed(1)))
    end)
  end)

  describe("text", function()
    it("matches v4", function()
      assert.are.equal("some(1)", str(some(1)))
      assert.are.equal('some("a")', str(some("a")))
      assert.are.equal("some(some(1))", str(some(some(1))))
      assert.are.equal("none()", str(none()))
      assert.are.equal("some(nil)", str(some(nil)))
      assert.are.equal("some([1,2])", str(some({ 1, 2 })))
      assert.are.equal('some({"a":1})', str(some({ a = 1 })))
      assert.are.equal("some(1.5)", str(some(1.5)))
      assert.are.equal("some(true)", str(some(true)))
      assert.are.equal("some(100 millis)", str(some(leffect.Duration.millis(100))))
    end)
  end)

  describe("equality (invariant 38)", function()
    it("compares payloads", function()
      assert.is_true(Equal.equals(some(1), some(1)))
      assert.is_false(Equal.equals(some(1), some(2)))
      assert.is_true(Equal.equals(none(), none()))
      assert.is_false(Equal.equals(some(1), none()))
      assert.is_true(Equal.equals(some({ 1 }), some({ 1 })))
      assert.is_true(Equal.equals(some(nil), some(nil)))
    end)

    it("never equals a Result", function()
      assert.is_false(Equal.equals(some(1), Result.succeed(1)))
    end)

    it("hashes equal values alike", function()
      assert.are.equal(Hash.hash(some(1)), Hash.hash(some(1)))
      assert.are.equal(Hash.hash(none()), Hash.hash(none()))
      assert.are.equal(Hash.hash(some({ 1 })), Hash.hash(some({ 1 })))
    end)
  end)

  describe("nil (§66.3)", function()
    it("treats nil as absent", function()
      assert.are.equal(none(), Option.fromNullishOr(nil))
      assert.are.equal("some(0)", str(Option.fromNullishOr(0)))
      assert.are.equal("some(false)", str(Option.fromNullishOr(false)))
      assert.are.equal(Option.fromNullishOr, Option.fromNullOr)
      assert.are.equal(Option.fromNullishOr, Option.fromUndefinedOr)
      assert.are.equal(Option.getOrNull, Option.getOrUndefined)
      assert.is_nil(Option.getOrNull(none()))
      assert.are.equal(2, Option.getOrNull(some(2)))
    end)
  end)

  describe("getters", function()
    it("getOrThrow raises v4's message", function()
      local ok, err = pcall(Option.getOrThrow, none())
      assert.is_false(ok)
      assert.are.equal("getOrThrow called on a None", err)
      assert.are.equal(1, Option.getOrThrow(some(1)))
    end)

    it("getOrThrowWith raises f() unchanged", function()
      local boom = { _tag = "Boom" }
      local ok, err = pcall(Option.getOrThrowWith, none(), function()
        return boom
      end)
      assert.is_false(ok)
      assert.are.equal(boom, err)
    end)

    it("getOrElse and match", function()
      assert.are.equal(
        "d",
        Option.getOrElse(none(), function()
          return "d"
        end)
      )
      assert.are.equal(
        "n",
        Option.match(none(), {
          onNone = function()
            return "n"
          end,
          onSome = function(a)
            return "s" .. a
          end,
        })
      )
    end)

    it("toArray", function()
      assert.are.same({ 1, n = 1 }, Option.toArray(some(1)))
      assert.are.same({ n = 0 }, Option.toArray(none()))
    end)
  end)

  describe("constructors", function()
    it("fromIterable", function()
      assert.are.equal(none(), Option.fromIterable({}))
      assert.are.equal("some(3)", str(Option.fromIterable({ 3, 4 })))
      assert.are.equal("some(nil)", str(Option.fromIterable({ nil, n = 1 })))
      assert.are.equal(none(), Option.fromIterable({ n = 0 }))
    end)

    it("liftThrowable", function()
      local f = Option.liftThrowable(function(n)
        if n < 0 then
          error("neg")
        end
        return n
      end)
      assert.are.equal(none(), f(-1))
      assert.are.equal("some(1)", str(f(1)))
    end)

    it("liftPredicate in both forms", function()
      local positive = function(n)
        return n > 0
      end
      assert.are.equal("some(1)", str(Option.liftPredicate(positive)(1)))
      assert.are.equal("none()", str(Option.liftPredicate(-1, positive)))
    end)

    it("liftNullishOr, lift2 and composeK", function()
      assert.are.equal(
        none(),
        Option.liftNullishOr(function(n)
          if n > 0 then
            return n
          end
        end)(0)
      )
      local add = Option.lift2(function(a, b)
        return a + b
      end)
      assert.are.equal("some(3)", str(add(some(1), some(2))))
      local f = Option.composeK(function(n)
        return some(n + 1)
      end, function(n)
        if n > 1 then
          return some(n)
        end
        return none()
      end)
      assert.are.equal("some(2)", str(f(1)))
    end)

    it("getSuccess and getFailure", function()
      assert.are.equal("some(1)", str(Option.getSuccess(Result.succeed(1))))
      assert.are.equal(none(), Option.getSuccess(Result.fail(1)))
      assert.are.equal("some(1)", str(Option.getFailure(Result.fail(1))))
    end)
  end)

  describe("transforming", function()
    it("filterMap takes a Result", function()
      local f = function(n)
        if n > 1 then
          return Result.succeed(n * 10)
        end
        return Result.fail(nil)
      end
      assert.are.equal("some(20)", str(Option.filterMap(some(2), f)))
      assert.are.equal(none(), Option.filterMap(some(1), f))
      assert.are.equal(
        none(),
        Option.filterMap(some(2), function(n)
          ---@diagnostic disable-next-line: return-type-mismatch
          return some(n * 10)
        end)
      )
    end)

    it("partitionMap as measured", function()
      local p = Option.partitionMap(some(1), Result.succeed)
      assert.are.same({ "some(1)", "none()" }, { str(p[1]), str(p[2]) })
      p = Option.partitionMap(some(1), Result.fail)
      assert.are.same({ "none()", "some(1)" }, { str(p[1]), str(p[2]) })
      p = Option.partitionMap(none(), Result.fail)
      assert.are.same({ "none()", "none()" }, { str(p[1]), str(p[2]) })
    end)

    it("orElse and its forms", function()
      local two = function()
        return some(2)
      end
      assert.are.equal("some(success(2))", str(Option.orElseResult(none(), two)))
      assert.are.equal("some(failure(1))", str(Option.orElseResult(some(1), two)))
      assert.are.equal(
        "some(2)",
        str(Option.orElseSome(none(), function()
          return 2
        end))
      )
      assert.are.equal(
        "some(7)",
        str(Option.orElse(none(), function()
          return some(7)
        end))
      )
    end)

    it("firstSomeOf", function()
      assert.are.equal("some(2)", str(Option.firstSomeOf({ none(), some(2), some(3) })))
      assert.are.equal(none(), Option.firstSomeOf({}))
    end)

    it("andThen's four forms", function()
      assert.are.equal("some(5)", str(Option.andThen(some(1), 5)))
      assert.are.equal(
        "some(2)",
        str(Option.andThen(some(1), function(n)
          return n + 1
        end))
      )
      assert.are.equal(
        "some(2)",
        str(Option.andThen(some(1), function(n)
          return some(n + 1)
        end))
      )
      assert.are.equal("some(9)", str(Option.andThen(some(1), some(9))))
      assert.are.equal(none(), Option.andThen(none(), 5))
    end)

    it("map, flatMap, flatten, as, asVoid", function()
      local inc = function(n)
        return n + 1
      end
      assert.are.equal("some(2)", str(Option.map(some(1), inc)))
      assert.are.equal(none(), Option.map(none(), inc))
      assert.are.equal("some(2)", str(Option.as(some(1), 2)))
      assert.are.equal("some(nil)", str(Option.asVoid(some(1))))
      assert.are.equal("some(1)", str(Option.flatten(some(some(1)))))
      assert.are.equal(
        none(),
        Option.flatMapNullishOr(some(1), function()
          return nil
        end)
      )
    end)

    it("filter, tap, exists, contains", function()
      local big = function(n)
        return n > 1
      end
      assert.are.equal(none(), Option.filter(some(1), big))
      assert.are.equal(
        none(),
        Option.tap(some(1), function()
          return none()
        end)
      )
      assert.is_false(Option.exists(none(), function()
        return true
      end))
      assert.is_true(Option.contains(some(1), 1))
      assert.is_true(Option.contains(some({ 1 }), { 1 }))
      assert.is_false(Option.contains(none(), 1))
      local eq = Option.containsWith(function(a, b)
        return a % 10 == b % 10
      end)
      assert.is_true(eq(some(11), 1))
    end)
  end)

  describe("combining", function()
    it("all on lists and records", function()
      assert.are.equal("some([1,2])", str(Option.all({ some(1), some(2) })))
      assert.are.equal(none(), Option.all({ a = some(1), b = none() }))
      assert.are.equal('some({"a":1,"b":2})', str(Option.all({ a = some(1), b = some(2) })))
      local empty = Option.all({})
      assert.are.same({ n = 0 }, empty.value)
    end)

    it("product, productMany, zips", function()
      assert.are.equal("some([1,2])", str(Option.product(some(1), some(2))))
      assert.are.equal("some([1,2,3])", str(Option.productMany(some(1), { some(2), some(3) })))
      assert.are.equal("some([1])", str(Option.productMany(some(1), {})))
      assert.are.equal(
        "some(3)",
        str(Option.zipWith(some(1), some(2), function(a, b)
          return a + b
        end))
      )
      assert.are.equal(none(), Option.zipLeft(some(1), none()))
      assert.are.equal("some(2)", str(Option.zipRight(some(1), some(2))))
    end)

    it("reduceCompact", function()
      assert.are.equal(
        4,
        Option.reduceCompact({ some(1), none(), some(3) }, 0, function(a, b)
          return a + b
        end)
      )
    end)
  end)

  describe("methods", function()
    it("work like the functions", function()
      local inc = function(n)
        return n + 1
      end
      assert.is_true(Equal.equals(some(1):map(inc), Option.map(some(1), inc)))
      assert.are.equal(1, some(1):getOrThrow())
      assert.is_true(none():isNone())
    end)

    it("raise on a non-Option", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: missing-fields
        Option.map({ _tag = "Some", value = 1 }, tostring)
      end)
    end)
  end)

  describe("Do notation and gen (below the cut line)", function()
    it("builds a record", function()
      local r = Option.Do
        :bind("a", function()
          return some(1)
        end)
        :let("b", function(rec)
          return rec.a + 1
        end)
      assert.are.equal('some({"a":1,"b":2})', str(r))
      assert.are.equal('some({"x":1})', str(Option.bindTo(some(1), "x")))
    end)

    it("gen stops at none", function()
      local r = Option.gen(function(run)
        local a = run(some(1))
        local b = run(none())
        return a + b
      end)
      assert.are.equal(none(), r)
      assert.are.equal(
        "some(3)",
        str(Option.gen(function(run)
          return run(some(1)) + run(some(2))
        end))
      )
    end)

    it("gen raises a body's error", function()
      assert.has_error(function()
        Option.gen(function()
          error("boom", 0)
        end)
      end, "boom")
    end)
  end)
end)
