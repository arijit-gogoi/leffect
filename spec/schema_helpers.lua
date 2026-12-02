-- Helpers shared by the Schema specs. Not a spec file itself: busted only
-- runs files whose names contain "_spec".

local assert = require("luassert")
local leffect = require("leffect")
local Format = require("leffect.format")
local Schema = leffect.Schema

local concat = table.concat

local H = {}

--- The SchemaError of a failed exit: its one reason, a Fail.
---@param exit any
---@return leffect.SchemaError
function H.errorOf(exit)
  assert.are.equal("Failure", exit._tag)
  local reasons = exit.cause.reasons
  assert.are.equal(1, #reasons)
  assert.are.equal("Fail", reasons[1]._tag)
  local err = reasons[1].error
  assert.is_true(Schema.isSchemaError(err))
  return err
end

--- The value of a successful exit. A failure fails the spec with its text.
---@param exit leffect.Exit
---@return any
local function valueOf(exit)
  if exit._tag == "Failure" then
    local reason = exit.cause.reasons[1]
    local text = reason and reason._tag == "Fail" and reason.error.message
      or tostring(reason and (reason.defect or reason._tag))
    error("expected a success, got: " .. tostring(text), 2)
  end
  return exit.value
end

--- Decodes `input` with `schema` and returns the value.
function H.ok(schema, input, options)
  return valueOf(Schema.decodeUnknownExit(schema)(input, options))
end

--- Decodes `input` with `schema`, which must fail, and returns the message.
function H.fails(schema, input, options)
  return H.errorOf(Schema.decodeUnknownExit(schema)(input, options)).message
end

--- The issue of a failed decode.
function H.issue(schema, input, options)
  return H.errorOf(Schema.decodeUnknownExit(schema)(input, options)).issue
end

--- Encodes `input` with `schema` and returns the value.
function H.encodes(schema, input, options)
  return valueOf(Schema.encodeUnknownExit(schema)(input, options))
end

--- Encodes `input` with `schema`, which must fail, and returns the message.
function H.encodeFails(schema, input, options)
  return H.errorOf(Schema.encodeUnknownExit(schema)(input, options)).message
end

local function annotationsText(annotations)
  if annotations == nil then
    return "nil"
  end
  return Format.format(annotations)
end

--- The shape of an issue, as the ground-truth scripts print it:
--- `Composite(Objects;Pointer(["a"],InvalidType(String)))`.
---@param issue table
---@return string
function H.tree(issue)
  local tag = issue._tag
  if tag == "Filter" or tag == "Encoding" then
    return tag .. "(" .. H.tree(issue.issue) .. ")"
  elseif tag == "Pointer" then
    return "Pointer(" .. Format.format(issue.path) .. "," .. H.tree(issue.issue) .. ")"
  elseif tag == "Composite" or tag == "AnyOf" then
    local parts = {}
    for i, inner in ipairs(issue.issues) do
      parts[i] = H.tree(inner)
    end
    return tag .. "(" .. issue.ast._tag .. ";" .. concat(parts, ",") .. ")"
  elseif tag == "InvalidType" then
    return "InvalidType(" .. issue.ast._tag .. ")"
  elseif tag == "InvalidValue" or tag == "MissingKey" then
    return tag .. "(" .. annotationsText(issue.annotations) .. ")"
  end
  return tag
end

return H
