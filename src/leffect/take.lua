--- Take: one step of a stream, kept as a value (specifications/99-stream.md
--- §99.4, 4.1.5's `Take` module).
---
--- A take is a chunk, or an Exit that ends the stream: a success holds the
--- end value, and a failure the cause. A chunk and an Exit are told apart
--- with `Exit.isExit`.

local Cause = require("leffect.cause")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, type = error, type

local Take = {}

--- Turns a take back into a pull step (Take.ts 46): a chunk succeeds with the
--- chunk, a success fails with `Cause.Done(value)`, and a failure is returned
--- as it is.
---@param take table A chunk or an Exit.
---@return leffect.Effect
function Take.toPull(take)
  if core.isExit(take) then
    if take._op == core.OP_SUCCESS then
      return Cause.done(take.value)
    end
    return take
  elseif type(take) ~= "table" then
    error("Take.toPull: expected a chunk or an Exit, got " .. runtime.describe(take), 2)
  end
  return core.exitSucceed(take)
end

return Take
