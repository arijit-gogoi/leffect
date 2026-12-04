--- TxRef: a transactional reference (specifications/114-txref.md §114,
--- 4.1.5's `TxRef` module).
---
--- ```lua
--- local from, to = TxRef.makeUnsafe(10), TxRef.makeUnsafe(0)
--- local move = Effect.tx(Effect.gen(function(run)
---   local n = run(TxRef.get(from))
---   if n < 5 then
---     return run(Effect.txRetry) -- waits until `from` changes
---   end
---   run(TxRef.set(from, n - 5))
---   run(TxRef.update(to, function(m) return m + 5 end))
--- end))
--- ```
---
--- A TxRef has three public fields, as in v4: `value`, the committed value;
--- `version`, the number of commits that changed it; and `pending`, the line
--- of transactions waiting for it to change. Only a commit changes them
--- (§112.3). Each function reads or writes the transaction's journal: inside a
--- boundary it joins the transaction, and outside one it is its own
--- (§113.6). A function passed to `update` or `modify` must not yield. If it
--- raises, the effect dies and the transaction rolls back. A TxRef may hold
--- nil. It isn't an effect, and it never copies its value: a table changed in
--- place bypasses the journal (§112.5).

local Effect = require("leffect.effect")
local Waitlist = require("leffect.waitlist")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, select, setmetatable, type =
  error, getmetatable, select, setmetatable, type

local describe = runtime.describe
local sync = core.sync
local tx = Effect.tx
local Transaction = Effect.Transaction

---A transactional reference.
---@class leffect.TxRef
---@field value any The committed value.
---@field version integer The number of commits that changed the value.
---@field pending leffect.Waitlist The transactions waiting for a change.
---@field get fun(self: leffect.TxRef): leffect.Effect
---@field set fun(self: leffect.TxRef, value: any): leffect.Effect
---@field update fun(self: leffect.TxRef, f: fun(value: any): any): leffect.Effect
---@field modify fun(self: leffect.TxRef, f: fun(value: any): (any, any)): leffect.Effect

local methods = {}

local TxRefMT = { __index = methods, __name = "leffect.TxRef" }

local TxRef = {}

---@param value any
---@param name string
local function checkTxRef(value, name)
  if getmetatable(value) ~= TxRefMT then
    error(name .. ": expected a TxRef, got " .. describe(value), 3)
  end
end

---@param f any
---@param name string
local function checkFunction(f, name)
  if type(f) ~= "function" then
    error(name .. ": expected a function, got " .. describe(f), 3)
  end
end

--- The attempt's entry for `ref`, made on the first touch with the TxRef's
--- version and value (v4's `journalEntry`, TxRef.ts 143).
---@param state table
---@param ref leffect.TxRef
---@return table
local function journalEntry(state, ref)
  local journal = state.journal
  local entry = journal[ref]
  if entry == nil then
    entry = { version = ref.version, value = ref.value, written = false }
    journal[ref] = entry
    local order = state.order
    order[#order + 1] = ref
  end
  return entry
end

--- A new TxRef holding `value`, at version 0, outside an effect.
---@param value any
---@return leffect.TxRef
function TxRef.makeUnsafe(value)
  return setmetatable({ value = value, version = 0, pending = Waitlist.new() }, TxRefMT)
end

--- An effect that succeeds with a new TxRef holding `value`.
---@param value any
---@return leffect.Effect
function TxRef.make(value)
  return sync(function()
    return TxRef.makeUnsafe(value)
  end)
end

--- Whether `value` is a TxRef. Not in v4 (decision 191).
---@param value any
---@return boolean
function TxRef.isTxRef(value)
  return getmetatable(value) == TxRefMT
end

--- Succeeds with the transaction's value for `ref`.
---@param ref leffect.TxRef
---@return leffect.Effect
function TxRef.get(ref)
  checkTxRef(ref, "TxRef.get")
  return tx(core.map(Transaction, function(state)
    return journalEntry(state, ref).value
  end))
end

--- Writes `value`.
---@param ref leffect.TxRef
---@param value any
---@return leffect.Effect
function TxRef.set(ref, value)
  checkTxRef(ref, "TxRef.set")
  return tx(core.map(Transaction, function(state)
    local entry = journalEntry(state, ref)
    entry.value = value
    entry.written = true
  end))
end

--- Writes `f(value)`.
---@param ref leffect.TxRef
---@param f fun(value: any): any
---@return leffect.Effect
function TxRef.update(ref, f)
  checkTxRef(ref, "TxRef.update")
  checkFunction(f, "TxRef.update")
  return tx(core.flatMap(Transaction, function(state)
    return sync(function()
      local entry = journalEntry(state, ref)
      entry.value = f(entry.value)
      entry.written = true
    end)
  end))
end

local MODIFY_ARITY = "TxRef.modify: f must return the result and the new value"

---@return integer count
---@return any result
---@return any new
local function counted(...)
  return select("#", ...), ...
end

--- `f(value)` returns a result and a new value. Writes the new value, and
--- succeeds with the result. If `f` returns fewer than two values, the
--- effect dies.
---@param ref leffect.TxRef
---@param f fun(value: any): (any, any)
---@return leffect.Effect
function TxRef.modify(ref, f)
  checkTxRef(ref, "TxRef.modify")
  checkFunction(f, "TxRef.modify")
  return tx(core.flatMap(Transaction, function(state)
    return sync(function()
      local entry = journalEntry(state, ref)
      local count, result, new = counted(f(entry.value))
      if count < 2 then
        error(MODIFY_ARITY, 0)
      end
      entry.value = new
      entry.written = true
      return result
    end)
  end))
end

methods.get = TxRef.get
methods.set = TxRef.set
methods.update = TxRef.update
methods.modify = TxRef.modify

return TxRef
