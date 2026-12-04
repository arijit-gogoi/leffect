-- TxDeferred (specifications/114-txref.md §115.1). The expected lines are
-- the ground truth's: m13-prims.mjs and its .out, run under effect@4.1.5
-- (§122).

local leffect = require("leffect")
local Deferred = leffect.Deferred
local Effect = leffect.Effect
local Result = leffect.Result
local TxDeferred = require("leffect.txdeferred")
local TxRef = require("leffect.txref")
local H = require("spec.stream_helpers")

local show = H.show

local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

local cases = {
  {
    "TxDeferred: done once",
    function(ctx)
      return Effect.gen(function(run)
        local d = run(TxDeferred.make())
        run(ctx.log("poll " .. show(run(TxDeferred.poll(d)))))
        local a = run(TxDeferred.succeed(d, 1))
        local b = run(TxDeferred.succeed(d, 2))
        local c = run(TxDeferred.fail(d, "e"))
        run(ctx.log("succeed " .. str(a) .. " again " .. str(b) .. " fail " .. str(c)))
        local p = run(TxDeferred.poll(d))
        local w = run(TxDeferred.await(d))
        run(ctx.log("poll " .. show(p) .. " await " .. str(w)))
        run(
          ctx.log(
            "is " .. str(TxDeferred.isTxDeferred(d)) .. " " .. str(TxDeferred.isTxDeferred(d.ref))
          )
        )
      end)
    end,
    {
      "t=0 poll none",
      "t=0 succeed true again false fail false",
      "t=0 poll some(succeed(1)) await 1",
      "t=0 is true false",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxDeferred: await waits",
    function(ctx)
      return Effect.gen(function(run)
        local d = run(TxDeferred.make())
        local f = run(Effect.fork(Effect.flatMap(TxDeferred.await(d), function(v)
          return ctx.log("got " .. str(v))
        end)))
        run(Effect.sleep(100))
        run(TxDeferred.succeed(d, "v"))
        run(f:join())
      end)
    end,
    {
      "t=100 got v",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxDeferred: fail",
    function(ctx)
      return Effect.gen(function(run)
        local d = run(TxDeferred.make())
        run(TxDeferred.fail(d, "e"))
        local p = run(TxDeferred.poll(d))
        local e = run(Effect.exit(TxDeferred.await(d)))
        run(ctx.log("poll " .. show(p) .. " await " .. H.exitStr(e)))
      end)
    end,
    {
      't=0 poll some(fail("e")) await Failure[Fail("e")]',
      "t=0 end Success(nil)",
    },
  },
  {
    "TxDeferred: done with a Result",
    function(ctx)
      return Effect.gen(function(run)
        local d = run(TxDeferred.make())
        local done = run(TxDeferred.done(d, Result.succeed(5)))
        run(ctx.log("done " .. str(done) .. " await " .. str(run(TxDeferred.await(d)))))
      end)
    end,
    {
      "t=0 done true await 5",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxDeferred: await in a larger transaction",
    function(ctx)
      return Effect.gen(function(run)
        local d = run(TxDeferred.make())
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          local v = run(TxDeferred.await(d))
          run(TxRef.set(r, v))
        end))))
        run(Effect.sleep(100))
        run(ctx.log("before r=" .. str(run(TxRef.get(r)))))
        run(TxDeferred.succeed(d, 8))
        run(f:join())
        run(ctx.log("after r=" .. str(run(TxRef.get(r)))))
      end)
    end,
    {
      "t=100 before r=0",
      "t=100 after r=8",
      "t=100 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = { "await", "poll", "done", "succeed", "fail" }

describe("TxDeferred (§115.1)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, and a public ref", function()
      local d = Effect.runSync(TxDeferred.make())
      for _, name in ipairs(NAMES) do
        assert.are.equal(TxDeferred[name], d[name], name)
      end
      assert.is_true(TxRef.isTxRef(d.ref))
      assert.is_true(Effect.runSync(d:succeed(nil)))
      assert.is_nil(Effect.runSync(d:await()))
      assert.are.equal("some(succeed(nil))", show(Effect.runSync(d:poll())))
    end)

    it("keeps the version when done again, and each make is new", function()
      local make = TxDeferred.make()
      local d = Effect.runSync(make)
      assert.are_not.equal(d, Effect.runSync(make))
      Effect.runSync(TxDeferred.fail(d, "e"))
      assert.are.equal(1, d.ref.version)
      assert.is_false(Effect.runSync(TxDeferred.succeed(d, 1)))
      assert.are.equal(1, d.ref.version)
    end)

    it("tells a TxDeferred from other values", function()
      assert.is_true(TxDeferred.isTxDeferred(Effect.runSync(TxDeferred.make())))
      assert.is_false(TxDeferred.isTxDeferred(Effect.runSync(Deferred.make())))
      assert.is_false(TxDeferred.isTxDeferred({ ref = TxRef.makeUnsafe(nil) }))
      assert.is_false(TxDeferred.isTxDeferred(nil))
    end)

    it("raises at the caller on a non-TxDeferred or a non-Result", function()
      -- No tail calls below: the raise names the caller's line.
      for _, name in ipairs(NAMES) do
        local f = TxDeferred[name]
        local ok, err = pcall(function()
          local _ = f(1, Result.succeed(1))
        end)
        assert.is_false(ok)
        assert.are.equal(
          "TxDeferred." .. name .. ": expected a TxDeferred, got 1",
          tostring(err):match("txdeferred_spec%.lua:%d+: (.*)$"),
          name
        )
      end
      local d = Effect.runSync(TxDeferred.make())
      local ok, err = pcall(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        local _ = TxDeferred.done(d, 5)
      end)
      assert.is_false(ok)
      assert.are.equal(
        "TxDeferred.done: expected a Result, got 5",
        tostring(err):match("txdeferred_spec%.lua:%d+: (.*)$")
      )
    end)
  end)
end)
