--- Internal: RcMap, resources by key, shared by reference counting
--- (specifications/107-more-streams.md §107.6, 4.1.5's `RcMap` module). Not
--- exported from `leffect`: RcMap stays private
--- (specifications/109-m12-plan.md, decision 177), and `Stream.groupBy` uses
--- it.
---
--- ```lua
--- local map = run(RcMap.make({ lookup = connect, idleTimeToLive = 1000 }))
--- local conn = run(RcMap.get(map, "db1")) -- in Effect.scoped: held until the scope closes
--- ```
---
--- `make` needs a Scope: closing it closes the map, and every resource in it.
--- The first `get` for a key runs `lookup(key)` on a fiber of its own, in
--- the entry's scope; every `get` for that key shares it, and its result,
--- failures included. Each `get` needs a Scope too, and holds a reference
--- until that scope closes. When the last one goes, the entry is removed and
--- its scope closed, at once by default; with `idleTimeToLive`, only once
--- that time has passed without a `get`; with an infinite one, never. With
--- `capacity`, a new key fails with an ExceededCapacityError while the map
--- is full; idle entries count, and nothing is evicted.
---
--- Keys are compared with `Equal.equals` and hashed with `Hash.hash`, as
--- v4's MutableHashMap does: a table that is structurally equal to a key
--- finds its entry. `keys` lists them in insertion order, each entry under
--- the key it was first looked up with. v4 starts its forks at once, where
--- Leffect's start on the next tick (decision 163).

local Cause = require("leffect.cause")
local Clock = require("leffect.clock")
local Context = require("leffect.context")
local Deferred = require("leffect.deferred")
local Duration = require("leffect.duration")
local Effect = require("leffect.effect")
local Equal = require("leffect.equal")
local Fiber = require("leffect.fiber")
local Hash = require("leffect.hash")
local Scope = require("leffect.scope")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, format, getmetatable, max, rawequal, remove, setmetatable, tostring, type =
  error, string.format, getmetatable, math.max, rawequal, table.remove, setmetatable, tostring, type

local huge = math.huge
local describe = runtime.describe
local equals, hash = Equal.equals, Hash.hash
local exitSucceed, exitFailCause, exitVoid = core.exitSucceed, core.exitFailCause, core.exitVoid
local OP_FAILURE = core.OP_FAILURE
local ClockKey, ScopeKey = Clock.Clock, Scope.Scope
local fromInputUnsafe = Duration.fromInputUnsafe

-- A hash map -----------------------------------------------------------------

---A key and its entry, in the map's insertion-ordered list.
---@class leffect.RcMap.Node
---@field key any
---@field value leffect.RcMap.Entry
---@field prev leffect.RcMap.Node?
---@field next leffect.RcMap.Node?

---The part of v4's MutableHashMap that RcMap uses. Keys are bucketed by
---`Hash.hash` and compared with `Equal.equals`; a node keeps the key it was
---added with, and the list keeps the insertion order.
---@class leffect.RcMap.HashMap
---@field buckets table<integer, leffect.RcMap.Node[]>
---@field head leffect.RcMap.Node?
---@field tail leffect.RcMap.Node?
---@field size integer

---@return leffect.RcMap.HashMap
local function newHashMap()
  return { buckets = {}, head = nil, tail = nil, size = 0 }
end

--- Whether `key` matches a node's key: the same value first, as v4 checks
--- its backing Map, then `Equal.equals`.
---@param key any
---@param nodeKey any
---@return boolean
local function sameKey(key, nodeKey)
  return rawequal(key, nodeKey) or equals(key, nodeKey)
end

--- The entry under `key`, or nil.
---@param map leffect.RcMap.HashMap
---@param key any
---@return leffect.RcMap.Entry?
local function mapGet(map, key)
  local bucket = map.buckets[hash(key)]
  if bucket == nil then
    return nil
  end
  for i = 1, #bucket do
    local node = bucket[i]
    if sameKey(key, node.key) then
      return node.value
    end
  end
  return nil
end

--- Adds `entry` under `key`, which must be absent, at the end of the order.
---@param map leffect.RcMap.HashMap
---@param key any
---@param entry leffect.RcMap.Entry
local function mapAdd(map, key, entry)
  local tail = map.tail
  ---@type leffect.RcMap.Node
  local node = { key = key, value = entry, prev = tail, next = nil }
  local h = hash(key)
  local bucket = map.buckets[h]
  if bucket then
    bucket[#bucket + 1] = node
  else
    map.buckets[h] = { node }
  end
  if tail then
    tail.next = node
  else
    map.head = node
  end
  map.tail = node
  map.size = map.size + 1
end

--- Removes the entry under `key`, if any. The others keep their order.
---@param map leffect.RcMap.HashMap
---@param key any
local function mapRemove(map, key)
  local h = hash(key)
  local bucket = map.buckets[h]
  if bucket == nil then
    return
  end
  for i = 1, #bucket do
    local node = bucket[i]
    if sameKey(key, node.key) then
      remove(bucket, i)
      if bucket[1] == nil then
        map.buckets[h] = nil
      end
      local prev, nextNode = node.prev, node.next
      if prev then
        prev.next = nextNode
      else
        map.head = nextNode
      end
      if nextNode then
        nextNode.prev = prev
      else
        map.tail = prev
      end
      map.size = map.size - 1
      return
    end
  end
end

--- The keys, or the entries, in insertion order, as a list with `n`.
---@param map leffect.RcMap.HashMap
---@param field "key"|"value"
---@return table
local function mapList(map, field)
  local list, n = {}, 0
  local node = map.head
  while node do
    n = n + 1
    list[n] = node[field]
    node = node.next
  end
  list.n = n
  return list
end

---@param map leffect.RcMap.HashMap
local function mapClear(map)
  map.buckets, map.head, map.tail, map.size = {}, nil, nil, 0
end

-- RcMap ------------------------------------------------------------------------

---A key's resource (RcMap.ts 162).
---@class leffect.RcMap.Entry
---@field deferred leffect.Deferred Completed with the lookup's exit.
---@field scope leffect.Scope The scope the lookup runs in: closing it releases the resource.
---@field finalizer leffect.Effect Gives back one reference; added to each borrower's scope.
---@field idleTimeToLive leffect.Duration
---@field fiber leffect.Fiber? The idle timer, while one runs.
---@field expiresAt number When the idle timer ends, in Clock milliseconds.
---@field refCount integer

---@alias leffect.RcMap.State { _tag: "Open", map: leffect.RcMap.HashMap }|{ _tag: "Closed" }

---Resources by key, acquired on first use and shared by reference counting.
---@class leffect.RcMap
---@field lookup fun(key: any): leffect.Effect
---@field context leffect.Context The context `make` ran in.
---@field scope leffect.Scope The scope `make` ran in.
---@field idleTimeToLive fun(key: any): leffect.Duration
---@field capacity number
---@field state leffect.RcMap.State

---@class leffect.RcMap.Options
---@field lookup fun(key: any): leffect.Effect
---@field idleTimeToLive (leffect.Duration.Input|fun(key: any): leffect.Duration.Input)?
---@field capacity number?

local RcMapMT = { __name = "leffect.RcMap" }

local RcMap = {}

local CLOSED = { _tag = "Closed" }

local ErrorMT = {
  __name = "leffect.ExceededCapacityError",
  __tostring = function(err)
    return err._tag .. ": " .. err.message
  end,
}

--- v4's `Cause.ExceededCapacityError`, which Leffect's Cause doesn't have yet.
---@param capacity number Finite.
---@return { _tag: "ExceededCapacityError", message: string }
local function exceededCapacity(capacity)
  local text = tostring(capacity)
  if capacity % 1 == 0 and capacity < 2 ^ 53 then
    text = format("%d", capacity)
  end
  return setmetatable({
    _tag = "ExceededCapacityError",
    message = "RcMap attempted to exceed capacity of " .. text,
  }, ErrorMT)
end

---@param value any
---@param name string
local function checkMap(value, name)
  if getmetatable(value) ~= RcMapMT then
    error(name .. ": expected an RcMap, got " .. describe(value), 3)
  end
end

---@param options any
local function checkOptions(options)
  if type(options) ~= "table" then
    error("RcMap.make: expected an options table, got " .. describe(options), 3)
  elseif type(options.lookup) ~= "function" then
    error("RcMap.make: expected a function for lookup, got " .. describe(options.lookup), 3)
  elseif options.capacity ~= nil and type(options.capacity) ~= "number" then
    error("RcMap.make: expected a number for capacity, got " .. describe(options.capacity), 3)
  end
end

--- The map while it is open; nil once it is closed.
---@param self leffect.RcMap
---@return leffect.RcMap.HashMap?
local function openMap(self)
  local state = self.state
  if state._tag == "Closed" then
    return nil
  end
  ---@cast state { _tag: "Open", map: leffect.RcMap.HashMap }
  return state.map
end

--- v4's `Effect.runForkWith(context)(effect)`, then `Fiber.runIn(scope)`
--- (internal/effect.ts 5788, 5816): a daemon fork of `parent` that runs
--- `effect` with exactly `context`, and is interrupted when `scope` closes.
--- It starts on the next tick (decision 163).
---@param parent leffect.Fiber
---@param effect leffect.Effect
---@param context leffect.Context
---@param scope leffect.Scope
---@return leffect.Fiber
local function forkIn(parent, effect, context, scope)
  local fiber = Fiber.forkUnsafe(parent, effect, true, false)
  -- Not started yet, so this is the context it starts with.
  fiber.context = context
  if scope.state == "closed" then
    fiber:interruptUnsafe(fiber.id)
    return fiber
  end
  -- Keyed by the fiber, as Effect.forkIn's, so that the fiber skips its own
  -- finalizer if it closes the scope itself.
  Scope.addFinalizerUnsafe(scope, fiber, function()
    return core.withFiber(function(current)
      if current == fiber then
        return exitVoid
      end
      return fiber:interrupt()
    end)
  end)
  fiber:addObserver(function()
    Scope.removeFinalizerUnsafe(scope, fiber)
  end)
  return fiber
end

--- v4's `Effect.ignoreCause(effect, { log: "Unhandled", message })`
--- (internal/effect.ts 3598): a failure is logged with `message` at Error,
--- the default of v4's `References.UnhandledLogLevel`, and dropped.
---@param effect leffect.Effect
---@param message string
---@return leffect.Effect
local function ignoreLogged(effect, message)
  return core.catchCause(core.asVoid(effect), function(cause)
    return Effect.logError(message, cause)
  end)
end

--- Stops the entry's idle timer, then closes its scope (RcMap.ts 783).
---@param entry leffect.RcMap.Entry
---@return leffect.Effect
local function closeEntry(entry)
  local timer = entry.fiber
  if timer then
    return core.flatMap(timer:interrupt(), function()
      return Scope.close(entry.scope, exitVoid)
    end)
  end
  return Scope.close(entry.scope, exitVoid)
end

--- Closes every entry of `map`, in order, each isolated, then empties the
--- map and fails with the reasons of those that failed (RcMap.ts 396, and
--- v4's `Exit.asVoidAll`).
---@param map leffect.RcMap.HashMap
---@return leffect.Effect
local function closeAll(map)
  return core.suspend(function()
    local entries = mapList(map, "value")
    local reasons, failed = {}, 0
    local function step(i)
      if i > entries.n then
        mapClear(map)
        if failed == 0 then
          return exitVoid
        end
        return exitFailCause(Cause.fromReasons(reasons))
      end
      return core.flatMap(core.exit(closeEntry(entries[i])), function(exit)
        if exit._op == OP_FAILURE then
          local lost = exit.cause.reasons
          for j = 1, #lost do
            failed = failed + 1
            reasons[failed] = lost[j]
          end
        end
        return step(i + 1)
      end)
    end
    return step(1)
  end)
end

--- The finalizer that gives back one reference to `entry` (RcMap.ts 792).
--- The last one removes the entry and closes it at once if its idle time is
--- 0. Otherwise it sets the expiry, and starts the idle timer unless one
--- runs: a fork tied to the map's scope, in the map's context, that sleeps
--- until the expiry, which a later release may push back, and removes and
--- closes the entry then if no one holds it. An entry no longer in the map
--- is closed at once.
---@param self leffect.RcMap
---@param key any
---@param entry leffect.RcMap.Entry
---@return leffect.Effect
local function release(self, key, entry)
  return core.withFiber(function(parent)
    local refCount = entry.refCount - 1
    entry.refCount = refCount
    if refCount > 0 then
      return exitVoid
    end
    local map = openMap(self)
    if map == nil or mapGet(map, key) ~= entry then
      return closeEntry(entry)
    end
    local idleTimeToLive = entry.idleTimeToLive
    if Duration.isZero(idleTimeToLive) then
      mapRemove(map, key)
      return closeEntry(entry)
    elseif not Duration.isFinite(idleTimeToLive) then
      return exitVoid
    end
    -- The idle timer belongs to the map, not to the last borrower.
    local clock = Context.get(self.context, ClockKey)
    entry.expiresAt = clock:currentTimeMillisUnsafe() + Duration.toMillis(idleTimeToLive)
    if entry.fiber then
      return exitVoid
    end
    local timer = runtime.uninterruptibleMask(function(restore)
      local function loop()
        local remaining = entry.expiresAt - clock:currentTimeMillisUnsafe()
        if remaining <= 0 then
          if entry.refCount > 0 then
            return exitVoid
          end
          local current = openMap(self)
          if current == nil or mapGet(current, key) ~= entry then
            return exitVoid
          end
          mapRemove(current, key)
          return ignoreLogged(
            Scope.close(entry.scope, exitVoid),
            "Unhandled error in RcMap finalizer"
          )
        end
        return core.flatMap(restore(clock:sleep(Duration.millis(remaining))), loop)
      end
      return loop()
    end)
    local fiber = forkIn(parent, timer, self.context, self.scope)
    entry.fiber = fiber
    -- v4 clears the field with `ensuring`. An observer also runs for a fork
    -- interrupted before its first tick: a stale timer would stop `release`
    -- from ever starting another.
    fiber:addObserver(function()
      if entry.fiber == fiber then
        entry.fiber = nil
      end
    end)
    return exitVoid
  end)
end

--- Drops an entry whose lookup was interrupted (RcMap.ts 764), so that the
--- next `get` looks it up afresh. Its borrowers close it as they leave; with
--- none left, a fork closes it. Called from an observer of `lookup`, after
--- its loop has ended, so the closer is a daemon fork of that fiber.
---@param self leffect.RcMap
---@param key any
---@param entry leffect.RcMap.Entry
---@param context leffect.Context The lookup's context.
---@param lookup leffect.Fiber
local function removeInterrupted(self, key, entry, context, lookup)
  local map = openMap(self)
  if map == nil or mapGet(map, key) ~= entry then
    return
  end
  mapRemove(map, key)
  if entry.refCount > 0 then
    return
  end
  local close = ignoreLogged(closeEntry(entry), "Unhandled error in RcMap finalizer")
  forkIn(lookup, close, context, self.scope)
end

--- An effect that makes an RcMap of `options.lookup` (RcMap.ts 372). It
--- needs a Scope: closing it closes the map. `idleTimeToLive` is any
--- duration input, 0 by default, or a function of the key that returns
--- one; it is decoded when the effect runs, or for each new key, and an
--- invalid one dies. A `capacity` below 0 counts as 0.
---@param options leffect.RcMap.Options
---@return leffect.Effect
function RcMap.make(options)
  checkOptions(options)
  local lookup, idleTimeToLive, capacity = options.lookup, options.idleTimeToLive, options.capacity
  return core.flatMap(Effect.scope, function(scope)
    return core.withFiber(function(fiber)
      local ttl
      if type(idleTimeToLive) == "function" then
        ttl = function(key)
          return fromInputUnsafe(idleTimeToLive(key))
        end
      else
        local duration = Duration.zero
        if idleTimeToLive ~= nil then
          ---@cast idleTimeToLive leffect.Duration.Input
          duration = fromInputUnsafe(idleTimeToLive)
        end
        ttl = function()
          return duration
        end
      end
      local self = setmetatable({
        lookup = lookup,
        context = fiber.context,
        scope = scope,
        idleTimeToLive = ttl,
        capacity = max(capacity or huge, 0),
        state = { _tag = "Open", map = newHashMap() },
      }, RcMapMT)
      ---@cast self leffect.RcMap
      local closed = Scope.addFinalizerExit(scope, function()
        local map = openMap(self)
        if map == nil then
          return nil
        end
        self.state = CLOSED
        return closeAll(map)
      end)
      return core.map(closed, function()
        return self
      end)
    end)
  end)
end

--- An effect that succeeds with the resource for `key`, looking it up first
--- if the map has no entry for it (RcMap.ts 553). It needs a Scope: the
--- reference is given back when that scope closes. The lookup runs in the
--- map's context with the caller's over it, and the entry's scope. Waiting
--- for it is as interruptible as the caller; the lookup itself goes on until
--- the entry closes. A closed map interrupts the caller.
---@param self leffect.RcMap
---@param key any
---@return leffect.Effect
function RcMap.get(self, key)
  checkMap(self, "RcMap.get")
  return runtime.uninterruptibleMask(function(restore)
    -- v4 finds the Scope after starting the lookup; finding it first keeps a
    -- caller without one from leaving an entry behind.
    return core.flatMap(Effect.scope, function(scope)
      return core.withFiber(function(parent)
        local map = openMap(self)
        if map == nil then
          return Effect.interrupt
        end
        local entry = mapGet(map, key)
        if entry then
          entry.refCount = entry.refCount + 1
        elseif self.capacity < huge and map.size >= self.capacity then
          return exitFailCause(Cause.fail(exceededCapacity(self.capacity)))
        else
          local entryScope = Scope.makeUnsafe()
          ---@type leffect.RcMap.Entry
          ---@diagnostic disable-next-line: missing-fields
          entry = {
            deferred = Deferred.makeUnsafe(),
            scope = entryScope,
            idleTimeToLive = self.idleTimeToLive(key),
            fiber = nil,
            expiresAt = 0,
            refCount = 1,
          }
          entry.finalizer = release(self, key, entry)
          mapAdd(map, key, entry)
          local context =
            Context.add(Context.merge(self.context, parent.context), ScopeKey, entryScope)
          local lookup = core.suspend(function()
            return self.lookup(key)
          end)
          local fiber = forkIn(parent, lookup, context, entryScope)
          local created = entry
          fiber:addObserver(function(exit)
            -- Interruption is abandonment: the entry is dropped, and the next
            -- get starts a fresh lookup.
            if exit._op == OP_FAILURE and Cause.hasInterrupts(exit.cause) then
              removeInterrupted(self, key, created, context, fiber)
            end
            Deferred.doneUnsafe(created.deferred, exit)
          end)
        end
        return core.flatMap(Scope.addFinalizer(scope, entry.finalizer), function()
          return restore(Deferred.await(entry.deferred))
        end)
      end)
    end)
  end)
end

--- An effect that succeeds with the keys present, in insertion order, as a
--- list with `n` (RcMap.ts 880). A closed map interrupts the caller.
---@param self leffect.RcMap
---@return leffect.Effect
function RcMap.keys(self)
  checkMap(self, "RcMap.keys")
  return core.suspend(function()
    local map = openMap(self)
    if map == nil then
      return Effect.interrupt
    end
    return exitSucceed(mapList(map, "key"))
  end)
end

--- An effect that removes the entry for `key` (RcMap.ts 1027): the next
--- `get` looks it up afresh. The resource is released at once if no one
--- holds it, or else when its last reference goes.
---@param self leffect.RcMap
---@param key any
---@return leffect.Effect
function RcMap.invalidate(self, key)
  checkMap(self, "RcMap.invalidate")
  return runtime.uninterruptible(core.suspend(function()
    local map = openMap(self)
    if map == nil then
      return exitVoid
    end
    local entry = mapGet(map, key)
    if entry == nil then
      return exitVoid
    end
    mapRemove(map, key)
    if entry.refCount > 0 then
      return exitVoid
    end
    return closeEntry(entry)
  end))
end

--- Whether `value` is an RcMap.
---@param value any
---@return boolean
function RcMap.isRcMap(value)
  return getmetatable(value) == RcMapMT
end

return RcMap
