-- TxQueue (specifications/116-txqueue.md §117). The expected lines are the
-- ground truth's: m13-queue.mjs and m13-quirks.mjs, with their .out, run
-- under effect@4.1.5 (§122). v4's `end` is `finish` here (decision 56), its
-- Infinity is math.huge, and isTxEnqueue and isTxDequeue are left out
-- (§121).

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Queue = leffect.Queue
local TxChunk = require("leffect.txchunk")
local TxQueue = require("leffect.txqueue")
local TxRef = require("leffect.txref")
local H = require("spec.stream_helpers")

local show = H.show

local function str(value)
  if type(value) == "number" then
    if value == math.huge then
      return "Infinity"
    end
    return show(value)
  end
  return tostring(value)
end

local function st(q)
  return q.stateRef.value._tag
end

local function andThen(first, second)
  return Effect.flatMap(first, function()
    return second
  end)
end

local function exitOf(run, effect)
  return H.exitStr(run(Effect.exit(effect)))
end

local cases = {
  {
    "TxQueue: bounded offer waits",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.bounded(2))
        local a = run(TxQueue.offer(q, 1))
        local b = run(TxQueue.offer(q, 2))
        local full = run(TxQueue.isFull(q))
        run(
          ctx.log(
            "offer "
              .. str(a)
              .. " "
              .. str(b)
              .. " full "
              .. str(full)
              .. " size "
              .. str(run(TxQueue.size(q)))
          )
        )
        local f = run(Effect.fork(Effect.flatMap(TxQueue.offer(q, 3), function(ok)
          return ctx.log("offer 3 " .. str(ok))
        end)))
        run(Effect.sleep(100))
        run(ctx.log("take " .. str(run(TxQueue.take(q)))))
        run(f:join())
        local all = run(TxQueue.takeAll(q))
        run(
          ctx.log(
            "all " .. show(all) .. " strategy " .. q.strategy .. " capacity " .. str(q.capacity)
          )
        )
      end)
    end,
    {
      "t=0 offer true true full true size 2",
      "t=100 take 1",
      "t=100 offer 3 true",
      "t=100 all [2,3] strategy bounded capacity 2",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxQueue: offerAll on a bounded queue waits for room for all",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.bounded(3))
        run(TxQueue.offer(q, 1))
        run(TxQueue.offer(q, 2))
        local f = run(Effect.fork(Effect.flatMap(TxQueue.offerAll(q, { 3, 4 }), function(r)
          return ctx.log("offerAll rejected " .. show(r))
        end)))
        run(Effect.sleep(100))
        run(ctx.log("size before " .. str(run(TxQueue.size(q)))))
        run(ctx.log("take " .. str(run(TxQueue.take(q)))))
        run(f:join())
        run(ctx.log("all " .. show(run(TxQueue.takeAll(q)))))
      end)
    end,
    {
      "t=100 size before 2",
      "t=100 take 1",
      "t=100 offerAll rejected []",
      "t=100 all [2,3,4]",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxQueue: offerAll beyond capacity waits forever",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.bounded(2))
        local o = run(Effect.timeoutOption(TxQueue.offerAll(q, { 1, 2, 3 }), 500))
        run(ctx.log("timeout " .. show(o) .. " size " .. str(run(TxQueue.size(q)))))
      end)
    end,
    {
      "t=500 timeout none size 0",
      "t=500 end Success(nil)",
    },
  },
  {
    "TxQueue: dropping and sliding",
    function(ctx)
      return Effect.gen(function(run)
        local d = run(TxQueue.dropping(2))
        local a = run(TxQueue.offer(d, 1))
        local b = run(TxQueue.offer(d, 2))
        local c = run(TxQueue.offer(d, 3))
        run(
          ctx.log(
            "dropping "
              .. str(a)
              .. " "
              .. str(b)
              .. " "
              .. str(c)
              .. " all "
              .. show(run(TxQueue.takeAll(d)))
          )
        )
        local rejected = run(TxQueue.offerAll(d, { 1, 2, 3, 4 }))
        run(
          ctx.log(
            "dropping offerAll rejected "
              .. show(rejected)
              .. " all "
              .. show(run(TxQueue.takeAll(d)))
          )
        )
        local s = run(TxQueue.sliding(2))
        a = run(TxQueue.offer(s, 1))
        b = run(TxQueue.offer(s, 2))
        c = run(TxQueue.offer(s, 3))
        run(
          ctx.log(
            "sliding "
              .. str(a)
              .. " "
              .. str(b)
              .. " "
              .. str(c)
              .. " all "
              .. show(run(TxQueue.takeAll(s)))
          )
        )
        rejected = run(TxQueue.offerAll(s, { 1, 2, 3, 4 }))
        run(
          ctx.log(
            "sliding offerAll rejected "
              .. show(rejected)
              .. " all "
              .. show(run(TxQueue.takeAll(s)))
          )
        )
        local u = run(TxQueue.unbounded())
        local full = run(TxQueue.isFull(u))
        local offered = run(TxQueue.offerAll(u, { 1, 2, 3 }))
        run(
          ctx.log(
            "unbounded capacity "
              .. str(u.capacity)
              .. " full "
              .. str(full)
              .. " offerAll "
              .. show(offered)
              .. " size "
              .. str(run(TxQueue.size(u)))
          )
        )
        local z = run(TxQueue.sliding(0))
        run(
          ctx.log(
            "sliding(0) " .. str(run(TxQueue.offer(z, 1))) .. " size " .. str(run(TxQueue.size(z)))
          )
        )
        local zd = run(TxQueue.dropping(0))
        run(
          ctx.log(
            "dropping(0) "
              .. str(run(TxQueue.offer(zd, 1)))
              .. " size "
              .. str(run(TxQueue.size(zd)))
          )
        )
      end)
    end,
    {
      "t=0 dropping true true false all [1,2]",
      "t=0 dropping offerAll rejected [3,4] all [1,2]",
      "t=0 sliding true true true all [2,3]",
      "t=0 sliding offerAll rejected [] all [3,4]",
      "t=0 unbounded capacity Infinity full false offerAll [] size 3",
      "t=0 sliding(0) true size 1",
      "t=0 dropping(0) false size 0",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxQueue: take, poll, peek",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        run(ctx.log("poll empty " .. show(run(TxQueue.poll(q)))))
        local t = run(Effect.fork(Effect.flatMap(TxQueue.take(q), function(v)
          return ctx.log("take " .. str(v))
        end)))
        local p = run(Effect.fork(Effect.flatMap(TxQueue.peek(q), function(v)
          return ctx.log("peek " .. str(v))
        end)))
        run(Effect.sleep(100))
        run(TxQueue.offerAll(q, { 1, 2 }))
        run(t:join())
        run(p:join())
        local polled = run(TxQueue.poll(q))
        run(ctx.log("poll " .. show(polled) .. " size " .. str(run(TxQueue.size(q)))))
      end)
    end,
    {
      "t=0 poll empty none",
      "t=100 take 1",
      "t=100 peek 2",
      "t=100 poll some(2) size 0",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxQueue: takeAll waits for one",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        local f = run(Effect.fork(Effect.flatMap(TxQueue.takeAll(q), function(v)
          return ctx.log("takeAll " .. show(v))
        end)))
        run(Effect.sleep(100))
        run(TxQueue.offer(q, 1))
        run(f:join())
      end)
    end,
    {
      "t=100 takeAll [1]",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxQueue: takeN",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.bounded(3))
        local f = run(Effect.fork(Effect.flatMap(TxQueue.takeN(q, 2), function(v)
          return ctx.log("takeN(2) " .. show(v))
        end)))
        run(TxQueue.offer(q, 1))
        run(Effect.sleep(100))
        run(TxQueue.offer(q, 2))
        run(f:join())
        run(TxQueue.offerAll(q, { 3, 4, 5 }))
        run(ctx.log("takeN(5) on capacity 3 " .. show(run(TxQueue.takeN(q, 5)))))
        run(TxQueue.offerAll(q, { 6, 7 }))
        local a = run(TxQueue.takeN(q, 0))
        local b = run(TxQueue.takeN(q, 1.7))
        local c = run(TxQueue.takeN(q, -1))
        run(
          ctx.log("takeN(0) " .. show(a) .. " takeN(1.7) " .. show(b) .. " takeN(-1) " .. show(c))
        )
      end)
    end,
    {
      "t=100 takeN(2) [1,2]",
      "t=100 takeN(5) on capacity 3 [3,4,5]",
      "t=100 takeN(0) [] takeN(1.7) [6] takeN(-1) []",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxQueue: takeBetween",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        run(TxQueue.offerAll(q, { 1, 2, 3, 4, 5 }))
        local a = run(TxQueue.takeBetween(q, 2, 3))
        local b = run(TxQueue.takeBetween(q, 0, 3))
        local c = run(TxQueue.takeBetween(q, 3, 1))
        local d = run(TxQueue.takeBetween(q, 1, 10))
        run(
          ctx.log(
            "(2,3) "
              .. show(a)
              .. " (0,3) "
              .. show(b)
              .. " (3,1) "
              .. show(c)
              .. " (1,10) "
              .. show(d)
          )
        )
        local f = run(Effect.fork(Effect.flatMap(TxQueue.takeBetween(q, 2, 5), function(v)
          return ctx.log("(2,5) " .. show(v))
        end)))
        run(TxQueue.offer(q, 6))
        run(Effect.sleep(100))
        run(TxQueue.offer(q, 7))
        run(f:join())
      end)
    end,
    {
      "t=0 (2,3) [1,2,3] (0,3) [] (3,1) [] (1,10) [4,5]",
      "t=100 (2,5) [6,7]",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxQueue: fail drops the items",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        run(TxQueue.offerAll(q, { 1, 2 }))
        local a = run(TxQueue.fail(q, "e"))
        local b = run(TxQueue.fail(q, "e2"))
        run(
          ctx.log(
            "fail "
              .. str(a)
              .. " again "
              .. str(b)
              .. " state "
              .. st(q)
              .. " size "
              .. str(run(TxQueue.size(q)))
          )
        )
        local take = exitOf(run, TxQueue.take(q))
        local poll = show(run(TxQueue.poll(q)))
        run(
          ctx.log("take " .. take .. " poll " .. poll .. " offer " .. str(run(TxQueue.offer(q, 3))))
        )
        local peek = exitOf(run, TxQueue.peek(q))
        local takeAll = exitOf(run, TxQueue.takeAll(q))
        run(
          ctx.log(
            "peek "
              .. peek
              .. " takeAll "
              .. takeAll
              .. " takeN "
              .. exitOf(run, TxQueue.takeN(q, 1))
          )
        )
        local clear = exitOf(run, TxQueue.clear(q))
        run(ctx.log("clear " .. clear .. " await " .. exitOf(run, TxQueue.awaitCompletion(q))))
        local open = run(TxQueue.isOpen(q))
        local closing = run(TxQueue.isClosing(q))
        local done = run(TxQueue.isDone(q))
        run(
          ctx.log(
            "open "
              .. str(open)
              .. " closing "
              .. str(closing)
              .. " done "
              .. str(done)
              .. " shutdown "
              .. str(run(TxQueue.isShutdown(q)))
          )
        )
      end)
    end,
    {
      "t=0 fail true again false state Done size 0",
      't=0 take Failure[Fail("e")] poll none offer false',
      't=0 peek Failure[Fail("e")] takeAll Failure[Fail("e")] takeN Failure[Fail("e")]',
      't=0 clear Failure[Fail("e")] await Success(nil)',
      "t=0 open false closing false done true shutdown true",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxQueue: failCause drains first",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        run(TxQueue.offerAll(q, { 1, 2 }))
        local ok = run(TxQueue.failCause(q, Cause.fail("e")))
        local state = st(q)
        local closing = run(TxQueue.isClosing(q))
        run(
          ctx.log(
            "failCause "
              .. str(ok)
              .. " state "
              .. state
              .. " closing "
              .. str(closing)
              .. " offer "
              .. str(run(TxQueue.offer(q, 3)))
          )
        )
        run(ctx.log("take " .. str(run(TxQueue.take(q))) .. " state " .. st(q)))
        run(ctx.log("take " .. str(run(TxQueue.take(q))) .. " state " .. st(q)))
        run(ctx.log("take " .. exitOf(run, TxQueue.take(q))))
      end)
    end,
    {
      "t=0 failCause true state Closing closing true offer false",
      "t=0 take 1 state Closing",
      "t=0 take 2 state Done",
      't=0 take Failure[Fail("e")]',
      "t=0 end Success(nil)",
    },
  },
  {
    "TxQueue: finish (end)",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        run(TxQueue.offer(q, 1))
        local ok = run(TxQueue.finish(q))
        local state = st(q)
        run(
          ctx.log(
            "end " .. str(ok) .. " state " .. state .. " again " .. str(run(TxQueue.finish(q)))
          )
        )
        local taken = run(TxQueue.take(q))
        local after = st(q)
        run(
          ctx.log(
            "take " .. str(taken) .. " state " .. after .. " take " .. exitOf(run, TxQueue.take(q))
          )
        )
        local clear = exitOf(run, TxQueue.clear(q))
        run(ctx.log("clear " .. clear .. " await " .. exitOf(run, TxQueue.awaitCompletion(q))))
        local e = run(TxQueue.unbounded())
        run(ctx.log("end empty " .. str(run(TxQueue.finish(e))) .. " state " .. st(e)))
      end)
    end,
    {
      "t=0 end true state Closing again false",
      "t=0 take 1 state Done take Failure[Fail(Done(nil))]",
      "t=0 clear Success([]) await Success(nil)",
      "t=0 end empty true state Done",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxQueue: Closing and the bulk takes",
    function(ctx)
      return Effect.gen(function(run)
        local function closed(list)
          return Effect.gen(function()
            local q = run(TxQueue.unbounded())
            run(TxQueue.offerAll(q, list))
            run(TxQueue.finish(q))
            return q
          end)
        end
        local a = run(closed({ 1, 2, 3 }))
        run(ctx.log("takeAll " .. show(run(TxQueue.takeAll(a))) .. " state " .. st(a)))
        local b = run(closed({ 1, 2 }))
        run(ctx.log("takeN(5) " .. show(run(TxQueue.takeN(b, 5))) .. " state " .. st(b)))
        local c = run(closed({ 1, 2, 3 }))
        local two = run(TxQueue.takeN(c, 2))
        local mid = st(c)
        local rest = run(TxQueue.takeBetween(c, 3, 4))
        run(
          ctx.log(
            "takeN(2) "
              .. show(two)
              .. " state "
              .. mid
              .. " takeBetween(3,4) "
              .. show(rest)
              .. " state "
              .. st(c)
          )
        )
        local d = run(closed({ 1, 2 }))
        local p1 = run(TxQueue.poll(d))
        local p2 = run(TxQueue.poll(d))
        local dState = st(d)
        run(
          ctx.log(
            "poll "
              .. show(p1)
              .. " "
              .. show(p2)
              .. " state "
              .. dState
              .. " poll "
              .. show(run(TxQueue.poll(d)))
          )
        )
        local e = run(closed({ 1, 2 }))
        run(ctx.log("clear " .. show(run(TxQueue.clear(e))) .. " state " .. st(e)))
      end)
    end,
    {
      "t=0 takeAll [1,2,3] state Done",
      "t=0 takeN(5) [1,2] state Done",
      "t=0 takeN(2) [1,2] state Closing takeBetween(3,4) [3] state Done",
      "t=0 poll some(1) some(2) state Done poll none",
      "t=0 clear [1,2] state Done",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxQueue: interrupt and shutdown",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        run(TxQueue.offer(q, 1))
        local ok = run(TxQueue.interrupt(q))
        local state = st(q)
        local taken = run(TxQueue.take(q))
        run(
          ctx.log(
            "interrupt "
              .. str(ok)
              .. " state "
              .. state
              .. " take "
              .. str(taken)
              .. " take "
              .. exitOf(run, TxQueue.take(q))
          )
        )
        local s = run(TxQueue.unbounded())
        run(TxQueue.offerAll(s, { 1, 2 }))
        local w = run(TxQueue.unbounded())
        local f = run(Effect.fork(Effect.exit(TxQueue.take(w))))
        local down = run(TxQueue.shutdown(s))
        local sState = st(s)
        local size = run(TxQueue.size(s))
        local take = exitOf(run, TxQueue.take(s))
        run(
          ctx.log(
            "shutdown "
              .. str(down)
              .. " state "
              .. sState
              .. " size "
              .. str(size)
              .. " take "
              .. take
              .. " again "
              .. str(run(TxQueue.shutdown(s)))
          )
        )
        run(Effect.sleep(50))
        run(TxQueue.shutdown(w))
        local waiting = H.exitStr(run(f:join()))
        run(ctx.log("waiting taker " .. waiting .. " clear " .. exitOf(run, TxQueue.clear(w))))
      end)
    end,
    {
      "t=0 interrupt true state Closing take 1 take Failure[Interrupt]",
      "t=0 shutdown true state Done size 0 take Failure[Interrupt] again false",
      "t=50 waiting taker Failure[Interrupt] clear Failure[Interrupt]",
      "t=50 end Success(nil)",
    },
  },
  {
    "TxQueue: awaitCompletion waits",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        run(TxQueue.offer(q, 1))
        local f = run(Effect.fork(andThen(TxQueue.awaitCompletion(q), ctx.log("completed"))))
        run(Effect.sleep(50))
        run(TxQueue.finish(q))
        run(ctx.log("ended"))
        run(Effect.sleep(50))
        run(ctx.log("take " .. str(run(TxQueue.take(q)))))
        run(f:join())
      end)
    end,
    {
      "t=50 ended",
      "t=100 take 1",
      "t=100 completed",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxQueue: a failing transaction leaves the queue",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        run(TxQueue.offer(q, 1))
        local e = run(Effect.exit(Effect.tx(Effect.gen(function()
          run(TxQueue.offer(q, 2))
          run(TxQueue.take(q))
          return run(Effect.fail("x"))
        end))))
        run(ctx.log("exit " .. H.exitStr(e) .. " all " .. show(run(TxQueue.takeAll(q)))))
      end)
    end,
    {
      't=0 exit Failure[Fail("x")] all [1]',
      "t=0 end Success(nil)",
    },
  },
  {
    "TxQueue: two takers in order",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        local a = run(Effect.fork(Effect.flatMap(TxQueue.take(q), function(v)
          return ctx.log("a " .. str(v))
        end)))
        local b = run(Effect.fork(Effect.flatMap(TxQueue.take(q), function(v)
          return ctx.log("b " .. str(v))
        end)))
        run(Effect.sleep(100))
        run(TxQueue.offer(q, 1))
        run(ctx.log("offered 1"))
        run(Effect.sleep(100))
        run(TxQueue.offer(q, 2))
        run(a:join())
        run(b:join())
      end)
    end,
    {
      "t=100 offered 1",
      "t=100 a 1",
      "t=200 b 2",
      "t=200 end Success(nil)",
    },
  },
  {
    "TxQueue: atomic move between queues",
    function(ctx)
      return Effect.gen(function(run)
        local a = run(TxQueue.bounded(1))
        local b = run(TxQueue.bounded(1))
        run(TxQueue.offer(a, "x"))
        run(TxQueue.offer(b, "y"))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          local v = run(TxQueue.take(a))
          run(TxQueue.offer(b, v))
        end))))
        run(Effect.sleep(100))
        local sa = run(TxQueue.size(a))
        local sb = run(TxQueue.size(b))
        run(ctx.log("while b full: a " .. str(sa) .. " b " .. str(sb)))
        run(ctx.log("take b " .. str(run(TxQueue.take(b)))))
        run(f:join())
        local after = run(TxQueue.size(a))
        run(ctx.log("after: a " .. str(after) .. " b " .. show(run(TxQueue.takeAll(b)))))
      end)
    end,
    {
      "t=100 while b full: a 1 b 1",
      "t=100 take b y",
      't=100 after: a 0 b ["x"]',
      "t=100 end Success(nil)",
    },
  },
  {
    "TxQueue: is functions",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.bounded(1))
        local empty = run(TxQueue.isEmpty(q))
        local nonEmpty = run(TxQueue.isNonEmpty(q))
        run(
          ctx.log(
            str(TxQueue.isTxQueue(q))
              .. " "
              .. str(TxQueue.isTxQueue({}))
              .. " empty "
              .. str(empty)
              .. " nonEmpty "
              .. str(nonEmpty)
          )
        )
      end)
    end,
    {
      "t=0 true false empty true nonEmpty false",
      "t=0 end Success(nil)",
    },
  },
  -- From m13-quirks.out.
  {
    "TxQueue.size wakes a waiting taker",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.unbounded())
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          local tx = run(Effect.Transaction)
          run(
            ctx.log(
              "taker attempt="
                .. str(tx.attempt)
                .. " reason="
                .. str(tx.retryReason)
                .. " elapsed="
                .. str(tx.elapsed)
                .. " since="
                .. str(tx.elapsedSincePrevious)
            )
          )
          return run(TxQueue.take(q))
        end))))
        run(Effect.sleep(100))
        run(ctx.log("size " .. str(run(TxQueue.size(q)))))
        run(Effect.sleep(100))
        run(ctx.log("isOpen " .. str(run(TxQueue.isOpen(q)))))
        run(Effect.sleep(100))
        run(TxQueue.offer(q, 1))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 taker attempt=1 reason=nil elapsed=0 since=0",
      "t=100 size 0",
      "t=100 taker attempt=2 reason=retry elapsed=100 since=100",
      "t=200 isOpen true",
      "t=300 taker attempt=3 reason=retry elapsed=300 since=200",
      "t=300 joined 1",
      "t=300 end Success(nil)",
    },
  },
  {
    "offerAll on a closed queue",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(TxQueue.bounded(5))
        run(TxQueue.offer(q, 1))
        run(TxQueue.finish(q))
        run(ctx.log("rejected " .. show(run(TxQueue.offerAll(q, { 2, 3 })))))
      end)
    end,
    {
      "t=0 rejected [2,3]",
      "t=0 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = {
  "offer",
  "offerAll",
  "take",
  "poll",
  "takeAll",
  "takeN",
  "takeBetween",
  "peek",
  "size",
  "isEmpty",
  "isNonEmpty",
  "isFull",
  "fail",
  "failCause",
  "finish",
  "interrupt",
  "clear",
  "shutdown",
  "isOpen",
  "isClosing",
  "isDone",
  "isShutdown",
  "awaitCompletion",
}

describe("TxQueue (§117)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, and v4's public fields", function()
      local q = Effect.runSync(TxQueue.dropping(4))
      for _, name in ipairs(NAMES) do
        assert.are.equal(TxQueue[name], q[name], name)
      end
      assert.are.equal("dropping", q.strategy)
      assert.are.equal(4, q.capacity)
      assert.is_true(TxChunk.isTxChunk(q.items))
      assert.is_true(TxRef.isTxRef(q.stateRef))
      assert.are.equal("Open", q.stateRef.value._tag)
      assert.is_true(Effect.runSync(q:offer(nil)))
      assert.are.equal(1, Effect.runSync(q:size()))
      assert.is_nil(Effect.runSync(q:take()))
      assert.is_false(TxQueue.isTxQueue(Effect.runSync(Queue.unbounded())))
    end)

    it("copies offerAll's list when it is called", function()
      local q = Effect.runSync(TxQueue.unbounded())
      local list = { 1, 2 }
      local offer = TxQueue.offerAll(q, list)
      list[1] = 9
      Effect.runSync(offer)
      assert.are.equal("[1,2]", show(Effect.runSync(q:takeAll())))
    end)

    it("raises at the caller on bad arguments", function()
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txqueue_spec%.lua:%d+: (.*)$")
      end
      for _, name in ipairs(NAMES) do
        local f = TxQueue[name]
        assert.are.equal(
          "TxQueue." .. name .. ": expected a TxQueue, got 1",
          message(function()
            local _ = f(1, {}, 1)
          end),
          name
        )
      end
      for _, name in ipairs({ "bounded", "dropping", "sliding" }) do
        local f = TxQueue[name]
        for _, bad in ipairs({ -1, 1.5, "x" }) do
          assert.are.equal(
            "TxQueue."
              .. name
              .. ": the capacity must be a non-negative integer or math.huge, got "
              .. tostring(bad),
            message(function()
              local _ = f(bad)
            end),
            name
          )
        end
      end
      local q = Effect.runSync(TxQueue.unbounded())
      assert.are.equal(
        "TxQueue.offerAll: expected a list, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxQueue.offerAll(q, 1)
        end)
      )
      assert.are.equal(
        "TxQueue.takeN: expected a number, got x",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxQueue.takeN(q, "x")
        end)
      )
      assert.are.equal(
        "TxQueue.takeBetween: expected a number, got x",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxQueue.takeBetween(q, 1, "x")
        end)
      )
      assert.are.equal(
        "TxQueue.failCause: expected a Cause, got e",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxQueue.failCause(q, "e")
        end)
      )
    end)
  end)
end)
