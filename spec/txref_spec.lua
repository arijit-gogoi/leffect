-- TxRef (specifications/114-txref.md §114). The cases named as in
-- m13-tx.mjs keep its lines, run under effect@4.1.5 (§122).

local leffect = require("leffect")
local Effect = leffect.Effect
local Ref = leffect.Ref
local TxRef = require("leffect.txref")
local H = require("spec.stream_helpers")

local show = H.show

local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local function plus(k)
  return function(n)
    return n + k
  end
end

describe("TxRef (§114)", function()
  it("TxRef functions outside a transaction", function()
    assert.are.same(
      {
        "t=0 modify 20 value 3 version 2",
        "t=0 unsafe x 0 0",
        "t=0 end Success(nil)",
      },
      lines(function(ctx)
        return Effect.gen(function(run)
          local r = run(TxRef.make(1))
          run(TxRef.update(r, plus(1)))
          local m = run(TxRef.modify(r, function(n)
            return n * 10, n + 1
          end))
          local v = run(TxRef.get(r))
          run(ctx.log("modify " .. str(m) .. " value " .. str(v) .. " version " .. str(r.version)))
          local u = TxRef.makeUnsafe("x")
          run(ctx.log("unsafe " .. u.value .. " " .. str(u.version) .. " " .. str(u.pending.size)))
        end)
      end)
    )
  end)

  it("modify that throws", function()
    assert.are.same(
      {
        't=0 exit Failure[Die("boom")] r=0 version=0',
        "t=0 end Success(nil)",
      },
      lines(function(ctx)
        return Effect.gen(function(run)
          local r = run(TxRef.make(0))
          local e = run(Effect.exit(TxRef.modify(r, function()
            error("boom")
          end)))
          local v = run(TxRef.get(r))
          run(ctx.log("exit " .. H.exitStr(e) .. " r=" .. str(v) .. " version=" .. str(r.version)))
        end)
      end)
    )
  end)

  it("reads and writes the journal inside a boundary, and commits at its end", function()
    assert.are.same(
      {
        "t=0 inside 1 2 12 13 result 20 committed 0",
        "t=0 after 13 version 1",
        "t=0 end Success(nil)",
      },
      lines(function(ctx)
        return Effect.gen(function(run)
          local r = run(TxRef.make(0))
          run(Effect.tx(Effect.gen(function()
            run(TxRef.set(r, 1))
            local a = run(TxRef.get(r))
            run(TxRef.update(r, plus(1)))
            local b = run(TxRef.get(r))
            local result = run(TxRef.modify(r, function(n)
              return n * 10, n + 10
            end))
            local c = run(TxRef.get(r))
            run(r:update(plus(1)))
            local d = run(r:get())
            run(
              ctx.log(
                "inside "
                  .. str(a)
                  .. " "
                  .. str(b)
                  .. " "
                  .. str(c)
                  .. " "
                  .. str(d)
                  .. " result "
                  .. str(result)
                  .. " committed "
                  .. str(r.value)
              )
            )
          end)))
          run(ctx.log("after " .. str(r.value) .. " version " .. str(r.version)))
        end)
      end)
    )
  end)

  it("holds nil", function()
    local r = Effect.runSync(TxRef.make(nil))
    assert.is_nil(r.value)
    Effect.runSync(TxRef.set(r, 5))
    assert.are.equal(5, r.value)
    Effect.runSync(r:set(nil))
    assert.is_nil(r.value)
    assert.are.equal(2, r.version)
    assert.is_nil(Effect.runSync(r:get()))
    local old = Effect.runSync(r:modify(function(v)
      return v, nil
    end))
    assert.is_nil(old)
    assert.are.equal(2, r.version)
  end)

  it("dies when modify's f returns fewer than two values, and keeps the value", function()
    local r = TxRef.makeUnsafe(1)
    local exit = Effect.runSyncExit(TxRef.modify(r, function(n)
      return n
    end))
    assert.are.equal(
      'Failure[Die("TxRef.modify: f must return the result and the new value")]',
      H.exitStr(exit)
    )
    assert.are.equal(1, r.value)
    assert.are.equal(0, r.version)
    exit = Effect.runSyncExit(TxRef.update(r, function()
      error("bad")
    end))
    assert.are.equal('Failure[Die("bad")]', H.exitStr(exit))
    assert.are.equal(1, r.value)
  end)

  it("makes a TxRef outside an effect with makeUnsafe, and each make is new", function()
    local a = TxRef.makeUnsafe(7)
    assert.are.equal(7, a.value)
    assert.are.equal(0, a.version)
    assert.are.equal(0, a.pending.size)
    local make = TxRef.make(7)
    assert.are_not.equal(Effect.runSync(make), Effect.runSync(make))
  end)

  it("tells a TxRef from other values", function()
    assert.is_true(TxRef.isTxRef(TxRef.makeUnsafe(1)))
    assert.is_false(TxRef.isTxRef(Ref.makeUnsafe(1)))
    assert.is_false(TxRef.isTxRef({ value = 1, version = 0, pending = {} }))
    assert.is_false(TxRef.isTxRef(nil))
  end)

  it("has every function as a method", function()
    local r = TxRef.makeUnsafe(1)
    for _, name in ipairs({ "get", "set", "update", "modify" }) do
      assert.are.equal(TxRef[name], r[name], name)
    end
  end)

  it("raises at the caller on a non-TxRef or a non-function", function()
    -- No tail calls below: the raise names the caller's line.
    for _, name in ipairs({ "get", "set", "update", "modify" }) do
      local f = TxRef[name]
      local ok, err = pcall(function()
        local _ = f(1, plus(1))
      end)
      assert.is_false(ok)
      assert.are.equal(
        "TxRef." .. name .. ": expected a TxRef, got 1",
        tostring(err):match("txref_spec%.lua:%d+: (.*)$"),
        name
      )
      assert.has_error(function()
        f(Ref.makeUnsafe(1), plus(1))
      end)
    end
    for _, name in ipairs({ "update", "modify" }) do
      local f = TxRef[name]
      local ok, err = pcall(function()
        local _ = f(TxRef.makeUnsafe(1), 1)
      end)
      assert.is_false(ok)
      assert.are.equal(
        "TxRef." .. name .. ": expected a function, got 1",
        tostring(err):match("txref_spec%.lua:%d+: (.*)$"),
        name
      )
    end
  end)
end)
