-- Loggers: the value, defaultLogger, the formats, the console loggers,
-- layers and batching (specifications/76-loggers.md §76). Expected lines come
-- from v4 4.1.5 under Node (%TEMP%/v4scripts/log.mjs, output in log.out), with
-- the annotations in sorted order (decision 119).

local leffect = require("leffect")
local Cause = leffect.Cause
local Console = leffect.Console
local Effect = leffect.Effect
local Logger = leffect.Logger
local References = leffect.References
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

local NODE_MS = 1700000000123
local NODE_ISO = "2023-11-14T22:13:20.123Z"

--- A console that records each call as `{ name, args }`.
local function fakeConsole()
  local calls = {}
  local console = {}
  for _, name in ipairs({ "log", "error", "warn", "info", "debug", "trace" }) do
    console[name] = function(...)
      calls[#calls + 1] = { name, { n = select("#", ...), ... } }
    end
  end
  return calls, console
end

describe("Logger", function()
  local scheduler
  before_each(function()
    scheduler = TestScheduler.new()
  end)

  --- Runs `effect` at Node's time, with `loggers` replacing the defaults and
  --- a fake console; returns the console's calls.
  local function consoleOf(effect, loggers)
    local calls, console = fakeConsole()
    scheduler:advance(NODE_MS - scheduler:now())
    if loggers then
      effect = Effect.provide(effect, Logger.layer(loggers))
    end
    local exit = scheduler:run(effect:provideService(Console.Console, console))
    assert.are.equal("Success", exit._tag)
    return calls
  end

  --- The lines a text logger gives, with the fiber id written as `#ID`.
  local function linesOf(effect, format)
    local lines = {}
    scheduler:advance(NODE_MS - scheduler:now())
    scheduler:run(Effect.provide(
      effect,
      Logger.layer({
        Logger.make(function(o)
          local line = format.log(o)
          lines[#lines + 1] = (line:gsub("#" .. o.fiber.id, "#ID", 1))
        end),
      })
    ))
    return lines
  end

  describe("the value (§76.1)", function()
    it("make gives a logger, called with a dot", function()
      local logger = Logger.make(function(o)
        return o.message[1]
      end)
      assert.is_true(Logger.isLogger(logger))
      ---@diagnostic disable-next-line: missing-fields
      assert.are.equal("x", logger.log({ message = { "x", n = 1 } }))
    end)

    it("isLogger rejects a plain table", function()
      assert.is_false(Logger.isLogger({ log = function() end }))
      assert.is_false(Logger.isLogger(nil))
    end)

    it("make raises without a function", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Logger.make(1)
      end)
    end)

    it("map transforms the output", function()
      local logger = Logger.map(
        Logger.make(function(o)
          return o.message[1]
        end),
        function(s)
          return s .. "!"
        end
      )
      assert.is_true(Logger.isLogger(logger))
      ---@diagnostic disable-next-line: missing-fields
      assert.are.equal("x!", logger.log({ message = { "x", n = 1 } }))
    end)
  end)

  describe("defaultLogger (§76.2)", function()
    local function header(level, id, spans)
      return "["
        .. os.date("%H:%M:%S", math.floor(NODE_MS / 1000))
        .. ".123] "
        .. level
        .. " (#"
        .. id
        .. ")"
        .. (spans or "")
        .. ":"
    end

    local function idOf(effect)
      local id
      return effect:flatMap(function()
        return Effect.withFiber(function(fiber)
          id = fiber.id
          return Effect.void
        end)
      end),
        function()
          return id
        end
    end

    it("is the default logger", function()
      local calls = consoleOf(Effect.log("hello"))
      assert.are.equal(1, #calls)
      assert.are.equal("log", calls[1][1])
      assert.are.equal("hello", calls[1][2][2])
    end)

    it("passes the header, the messages, the cause and the annotations", function()
      local effect, id =
        idOf(Effect.log("a", 1, { b = 2 }, Cause.fail("boom")):annotateLogs("k", "v"))
      local calls = consoleOf(effect)
      local args = calls[1][2]
      assert.are.equal(6, args.n)
      assert.are.equal(header("INFO", id()), args[1])
      assert.are.equal("a", args[2])
      assert.are.equal(1, args[3])
      assert.are.same({ b = 2 }, args[4])
      assert.are.equal("Error: boom", args[5])
      assert.are.same({ k = "v" }, args[6])
    end)

    it("prints the spans in the header", function()
      local effect, id =
        idOf(Effect.log("x"):delay(5):withLogSpan("inner"):delay(3):withLogSpan("outer label"))
      local calls, console = fakeConsole()
      scheduler:advance(NODE_MS - 8)
      scheduler:run(effect:provideService(Console.Console, console))
      assert.are.equal(header("INFO", id(), " inner=5ms outer_label=8ms"), calls[1][2][1])
    end)

    it("prints the header alone for no messages", function()
      local effect, id = idOf(Effect.log())
      local calls = consoleOf(effect)
      assert.are.same({ n = 1, header("INFO", id()) }, calls[1][2])
    end)

    it("prints the level in capitals", function()
      local calls = consoleOf(Effect.logWarning("w"))
      assert.is_truthy(calls[1][2][1]:find("] WARN (#", 1, true))
    end)

    it("uses console.error under LogToStderr", function()
      local calls = consoleOf(Effect.log("x"):provideService(Logger.LogToStderr, true))
      assert.are.equal("error", calls[1][1])
    end)
  end)

  describe("the text formats (§76.3)", function()
    local function rich()
      return Effect.log("hello world", 1, { a = "b c" }, 'q"x', "ok")
        :annotateLogs({ ["user id"] = 7, s = "two words", t = "plain", obj = { x = { 1, "y" } } })
        :withLogSpan("my span")
    end

    local RICH = "timestamp="
      .. NODE_ISO
      .. ' level=INFO fiber=#ID message="hello world" message=1 message="{\\"a\\":\\"b c\\"}"'
      .. ' message="q\\"x" message=ok my_span=0ms obj="{\\"x\\":[1,\\"y\\"]}" s="two words"'
      .. " t=plain user_id=7"

    it("formatSimple prints Node's line, with sorted annotations", function()
      assert.are.same({ RICH }, linesOf(rich(), Logger.formatSimple))
    end)

    it("formatLogFmt prints the same line for plain text", function()
      assert.are.same({ RICH }, linesOf(rich(), Logger.formatLogFmt))
    end)

    it("prints the cause", function()
      local line = "timestamp=" .. NODE_ISO .. ' level=INFO fiber=#ID message=m cause="Error: bad"'
      assert.are.same({ line }, linesOf(Effect.log("m", Cause.fail("bad")), Logger.formatSimple))
      assert.are.same({ line }, linesOf(Effect.log("m", Cause.fail("bad")), Logger.formatLogFmt))
    end)

    local function escapes()
      return Effect.log('a\\b "c" d=e', "x=y", "tab\there", "")
    end

    it("formatSimple escapes only quotes, keeping backslash pairs", function()
      assert.are.same({
        "timestamp="
          .. NODE_ISO
          .. ' level=INFO fiber=#ID message="a\\b \\"c\\" d=e" message="x=y" message="tab\there" message=',
      }, linesOf(escapes(), Logger.formatSimple))
      assert.are.same({
        "timestamp="
          .. NODE_ISO
          .. ' level=INFO fiber=#ID message="say \\"hi\\" ok" message="end \\"',
      }, linesOf(Effect.log('say \\"hi" ok', "end \\"), Logger.formatSimple))
    end)

    it("formatLogFmt quotes with JSON strings", function()
      assert.are.same({
        "timestamp="
          .. NODE_ISO
          .. ' level=INFO fiber=#ID message="a\\\\b \\"c\\" d=e" message="x=y" message="tab\\there" message=',
      }, linesOf(escapes(), Logger.formatLogFmt))
    end)

    it("prints non-strings through the formatter", function()
      assert.are.same(
        { "timestamp=" .. NODE_ISO .. " level=WARN fiber=#ID message=nil message=true" },
        linesOf(Effect.logWarning(nil, true), Logger.formatSimple)
      )
    end)

    it("cleans labels and prints timestamps at the epoch", function()
      local lines = {}
      scheduler:run(Effect.provide(
        Effect.log("x"):annotateLogs('a=b"c\td', "v"),
        Logger.layer({
          Logger.make(function(o)
            lines[1] = (Logger.formatSimple.log(o):gsub("#" .. o.fiber.id, "#ID", 1))
          end),
        })
      ))
      assert.are.equal(
        "timestamp=1970-01-01T00:00:00.000Z level=INFO fiber=#ID message=x a_b_c_d=v",
        lines[1]
      )
    end)
  end)

  describe("structured and JSON (§76.4)", function()
    local function structuredOf(effect)
      local out = {}
      scheduler:advance(NODE_MS - scheduler:now())
      scheduler:run(Effect.provide(
        effect,
        Logger.layer({
          Logger.make(function(o)
            local s = Logger.formatStructured.log(o)
            s.fiberId = s.fiberId == "#" .. o.fiber.id and "#ID" or s.fiberId
            out[#out + 1] = s
          end),
        })
      ))
      return out[1]
    end

    it("formatStructured gives one message as is", function()
      assert.are.same({
        message = "one",
        level = "INFO",
        timestamp = NODE_ISO,
        annotations = { k = 1 },
        spans = { s = 0 },
        fiberId = "#ID",
      }, structuredOf(Effect.log("one"):annotateLogs("k", 1):withLogSpan("s")))
    end)

    it("formatStructured gives several messages as a list", function()
      assert.are.same({ "one", 2, n = 2 }, structuredOf(Effect.log("one", 2)).message)
      assert.are.same({ n = 0 }, structuredOf(Effect.log()).message)
    end)

    it("formatStructured prints a function's text", function()
      local s = structuredOf(Effect.log(function() end):annotateLogs("f", print))
      assert.are.equal("[function]", s.message)
      assert.are.same({ f = "[function]" }, s.annotations)
    end)

    it("formatStructured gives the cause text", function()
      assert.are.equal("Error: bad", structuredOf(Effect.log("m", Cause.fail("bad"))).cause)
    end)

    it("formatJson prints Node's lines", function()
      local rich = Effect.log("hello world", 1, { a = "b c" }, 'q"x', "ok")
        :annotateLogs({ ["user id"] = 7, s = "two words", t = "plain", obj = { x = { 1, "y" } } })
        :withLogSpan("my span")
      assert.are.same({
        '{"message":["hello world",1,{"a":"b c"},"q\\"x","ok"],"level":"INFO","timestamp":"'
          .. NODE_ISO
          .. '","annotations":{"obj":{"x":[1,"y"]},"s":"two words","t":"plain","user id":7},'
          .. '"spans":{"my span":0},"fiberId":"#ID"}',
      }, linesOf(rich, Logger.formatJson))
      assert.are.same({
        '{"message":"m","level":"INFO","timestamp":"'
          .. NODE_ISO
          .. '","cause":"Error: bad","annotations":{},"spans":{},"fiberId":"#ID"}',
      }, linesOf(Effect.log("m", Cause.fail("bad")), Logger.formatJson))
      assert.are.same({
        '{"message":["a\\\\b \\"c\\" d=e","x=y","tab\\there",""],"level":"INFO","timestamp":"'
          .. NODE_ISO
          .. '","annotations":{},"spans":{},"fiberId":"#ID"}',
      }, linesOf(Effect.log('a\\b "c" d=e', "x=y", "tab\there", ""), Logger.formatJson))
    end)

    it("consoleStructured and consoleJson write to console.log", function()
      local calls = consoleOf(Effect.log("x"), { Logger.consoleStructured, Logger.consoleJson })
      assert.are.equal("log", calls[1][1])
      assert.are.equal("x", calls[1][2][1].message)
      assert.are.equal("log", calls[2][1])
      assert.are.equal('{"message":"x",', calls[2][2][1]:sub(1, 15))
    end)
  end)

  describe("console loggers (§76.5)", function()
    it("withConsoleLog and withConsoleError write the output", function()
      local calls = consoleOf(
        Effect.log("x"),
        { Logger.withConsoleLog(Logger.formatSimple), Logger.withConsoleError(Logger.formatSimple) }
      )
      assert.are.equal("log", calls[1][1])
      assert.are.equal("error", calls[2][1])
      assert.are.equal(1, calls[1][2].n)
      assert.is_truthy(calls[1][2][1]:find("message=x", 1, true))
    end)

    it("withLeveledConsole picks the function by level", function()
      local calls = consoleOf(
        Effect.all({
          Effect.logTrace("t"),
          Effect.logDebug("d"),
          Effect.logInfo("i"),
          Effect.logWarning("w"),
          Effect.logError("e"),
          Effect.logFatal("f"),
        }):provideService(References.MinimumLogLevel, "All"),
        { Logger.withLeveledConsole(Logger.formatSimple) }
      )
      local names = {}
      for i, call in ipairs(calls) do
        names[i] = call[1]
      end
      assert.are.same({ "trace", "debug", "info", "warn", "error", "error" }, names)
    end)

    it("consoleLogFmt is withConsoleLog(formatLogFmt)", function()
      local calls = consoleOf(Effect.log("a b"), { Logger.consoleLogFmt })
      assert.are.equal("log", calls[1][1])
      assert.is_truthy(calls[1][2][1]:find('message="a b"', 1, true))
    end)
  end)

  describe("Logger.layer (§76.5)", function()
    it("replaces the current loggers", function()
      local seen = {}
      local calls = consoleOf(Effect.log("x"), {
        Logger.make(function(o)
          seen[#seen + 1] = o.message[1]
        end),
      })
      assert.are.same({ "x" }, seen)
      assert.are.equal(0, #calls)
    end)

    it("merges with the current loggers when asked", function()
      local seen = {}
      local calls, console = fakeConsole()
      scheduler:run(Effect.provide(
        Effect.log("x"),
        Logger.layer({
          Logger.make(function(o)
            seen[#seen + 1] = o.message[1]
          end),
        }, { mergeWithExisting = true })
      ):provideService(Console.Console, console))
      assert.are.same({ "x" }, seen)
      assert.are.equal(1, #calls)
    end)

    it("silences every log with an empty list", function()
      assert.are.equal(0, #consoleOf(Effect.log("x"), {}))
    end)

    it("runs an item that is an effect", function()
      local seen = {}
      local made = Effect.sync(function()
        return Logger.make(function(o)
          seen[#seen + 1] = o.message[1]
        end)
      end)
      consoleOf(Effect.log("x"), { made })
      assert.are.same({ "x" }, seen)
    end)
  end)

  describe("Logger.batched (§76.5)", function()
    it("flushes once per window, skips an empty one, and flushes the rest at the end", function()
      local flushes = {}
      local program = Effect.scoped(Effect.gen(function(run)
        local logger = run(Logger.batched(
          Logger.make(function(o)
            return o.message[1]
          end),
          {
            window = 10,
            flush = function(list)
              return Effect.sync(function()
                local copy = {}
                for i = 1, list.n do
                  copy[i] = list[i]
                end
                flushes[#flushes + 1] = copy
              end)
            end,
          }
        ))
        run(Effect.provide(
          Effect.gen(function(run2)
            run2(Effect.log("a"))
            run2(Effect.log("b"))
            run2(Effect.sleep(15))
            run2(Effect.sleep(10))
            run2(Effect.log("c"))
          end),
          Logger.layer({ logger })
        ))
      end))
      local exit = scheduler:run(program)
      assert.are.equal("Success", exit._tag)
      assert.are.same({ { "a", "b" }, { "c" } }, flushes)
      assert.are.equal(0, scheduler:pendingTimers())
      assert.is_nil(h.valueOf(exit))
    end)
  end)
end)
