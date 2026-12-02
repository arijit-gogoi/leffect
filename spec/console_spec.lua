-- Console (specifications/76-loggers.md §77.2).

local leffect = require("leffect")
local Console = leffect.Console
local Effect = leffect.Effect
local Logger = leffect.Logger
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

--- Replaces io.stdout and io.stderr with recorders while `f` runs.
local function captured(f)
  local out, err = {}, {}
  local function recorder(into)
    return {
      write = function(self, ...)
        for i = 1, select("#", ...) do
          into[#into + 1] = select(i, ...)
        end
        return self
      end,
    }
  end
  local stdout, stderr = io.stdout, io.stderr
  io.stdout, io.stderr = recorder(out), recorder(err) -- luacheck: ignore 122
  local ok, problem = pcall(f)
  io.stdout, io.stderr = stdout, stderr -- luacheck: ignore 122
  assert(ok, problem)
  return table.concat(out), table.concat(err)
end

describe("Console", function()
  local scheduler
  before_each(function()
    scheduler = TestScheduler.new()
  end)

  describe("the default console", function()
    it("joins arguments with spaces, formatting non-strings", function()
      local out = captured(function()
        scheduler:run(Effect.service(Console.Console):map(function(console)
          console.log("a", 1, { b = 2 }, nil, true)
        end))
      end)
      assert.are.equal('a 1 {"b":2} nil true\n', out)
    end)

    it("writes log, info and debug to stdout, and error, warn and trace to stderr", function()
      local out, err = captured(function()
        scheduler:run(Effect.all({
          Console.log("l"),
          Console.info("i"),
          Console.debug("d"),
          Console.error("e"),
          Console.warn("w"),
          Console.trace("t"),
        }))
      end)
      assert.are.equal("l\ni\nd\n", out)
      assert.are.equal("e\nw\nt\n", err)
    end)

    it("prints a line for no arguments", function()
      local out = captured(function()
        scheduler:run(Console.log())
      end)
      assert.are.equal("\n", out)
    end)

    it("carries defaultLogger's line", function()
      local out = captured(function()
        scheduler:run(Effect.log("hi", { 1 }):annotateLogs("k", "v"))
      end)
      assert.are.equal("[" .. os.date("%H:%M:%S", 0) .. ".000] INFO (#", out:sub(1, 22))
      assert.are.equal('): hi [1] {"k":"v"}\n', out:sub(-20))
    end)
  end)

  describe("the effects", function()
    local function fake()
      local calls = {}
      local console = {}
      for _, name in ipairs({ "log", "error", "warn", "info", "debug", "trace" }) do
        console[name] = function(...)
          calls[#calls + 1] = { name, { n = select("#", ...), ... } }
        end
      end
      return calls, console
    end

    it("call the provided console and succeed with nil", function()
      local calls, console = fake()
      local exit = scheduler:run(Effect.all({
        Console.log("l", nil),
        Console.error("e"),
        Console.warn("w"),
        Console.info("i"),
        Console.debug("d"),
        Console.trace("t"),
      }):provideService(Console.Console, console))
      assert.are.same({ nil, nil, nil, nil, nil, nil, n = 6 }, h.valueOf(exit))
      assert.are.same({
        { "log", { "l", n = 2 } },
        { "error", { "e", n = 1 } },
        { "warn", { "w", n = 1 } },
        { "info", { "i", n = 1 } },
        { "debug", { "d", n = 1 } },
        { "trace", { "t", n = 1 } },
      }, calls)
    end)

    it("consoleWith passes the console", function()
      local _, console = fake()
      local exit = scheduler:run(Console.consoleWith(function(c)
        return Effect.succeed(c)
      end):provideService(Console.Console, console))
      assert.are.equal(console, h.valueOf(exit))
    end)

    it("reach loggers through the Reference", function()
      local calls, console = fake()
      scheduler:run(
        Effect.provide(
          Effect.log("x"):provideService(Console.Console, console),
          Logger.layer({ Logger.consoleLogFmt })
        )
      )
      assert.are.equal(1, #calls)
    end)
  end)
end)
