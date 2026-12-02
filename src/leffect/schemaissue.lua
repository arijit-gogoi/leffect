--- SchemaIssue: what is wrong with a value that a schema rejects, and the
--- default formatter that turns it into a message
--- (specifications/92-transformations.md §93).
---
--- An issue is a table with a `_tag` and a shared metatable. The leaves say
--- what went wrong; `Filter`, `Encoding`, `Pointer`, `Composite` and `AnyOf`
--- wrap other issues.

local Format = require("leffect.format")

local error, getmetatable, ipairs, setmetatable, type =
  error, getmetatable, ipairs, setmetatable, type
local concat = table.concat

---@class leffect.SchemaIssue
---@field _tag string
---@field input any The rejected input, kept with `reportInput`.
---@field hasInput boolean? True when `input` was kept, nil included.
---@field ast table The node, for InvalidType, UnexpectedKey, OneOf, Encoding, Composite and AnyOf.
---@field annotations table? For InvalidValue, MissingKey and Forbidden.
---@field issue leffect.SchemaIssue The wrapped issue, for Filter, Encoding and Pointer.
---@field issues leffect.SchemaIssue[] For Composite and AnyOf.
---@field path any[] For Pointer.
---@field filter table For Filter.
---@field successes table[] For OneOf.

local SchemaIssue = {}

local IssueMT = { __name = "leffect.SchemaIssue" }

--- Private: the value of a missing field or element (§88.6). The parser
--- passes it to a node's parser; no issue ever keeps it as its input.
local MISSING = setmetatable({}, {
  __name = "leffect.Schema.MISSING",
  __tostring = function()
    return "<missing>"
  end,
})
SchemaIssue._MISSING = MISSING

---@param tag string
---@param input any
---@param options table?
---@return leffect.SchemaIssue
local function make(tag, input, options)
  local issue = setmetatable({ _tag = tag }, IssueMT)
  if options ~= nil and options.reportInput == true and input ~= MISSING then
    issue.input = input
    issue.hasInput = true
  end
  return issue
end

---@param value any
---@param name string
local function checkIssue(value, name)
  if getmetatable(value) ~= IssueMT then
    error("SchemaIssue." .. name .. ": expected an issue, got " .. type(value), 3)
  end
end

---@param value any
---@param name string
local function checkList(value, name, what)
  if type(value) ~= "table" then
    error("SchemaIssue." .. name .. ": " .. what .. " must be a table, got " .. type(value), 3)
  end
end

-- Kinds (§93.1) ---------------------------------------------------------------

--- The value has the wrong type for `ast`.
---@param ast table
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.InvalidType(ast, input, options)
  local issue = make("InvalidType", input, options)
  issue.ast = ast
  return issue
end

--- A check or a getter rejected the value.
---@param annotations table?
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.InvalidValue(annotations, input, options)
  local issue = make("InvalidValue", input, options)
  issue.annotations = annotations
  return issue
end

--- A required field or element is missing.
---@param annotations table?
---@return leffect.SchemaIssue
function SchemaIssue.MissingKey(annotations)
  local issue = make("MissingKey")
  issue.annotations = annotations
  return issue
end

--- A key or an item that nothing describes.
---@param ast table
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.UnexpectedKey(ast, input, options)
  local issue = make("UnexpectedKey", input, options)
  issue.ast = ast
  return issue
end

--- A forbidden getter ran.
---@param annotations table?
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.Forbidden(annotations, input, options)
  local issue = make("Forbidden", input, options)
  issue.annotations = annotations
  return issue
end

--- A `"oneOf"` union matched more than once. `successes` holds the nodes of
--- the members that matched.
---@param ast table
---@param successes table[]
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.OneOf(ast, successes, input, options)
  checkList(successes, "OneOf", "successes")
  local issue = make("OneOf", input, options)
  issue.ast = ast
  issue.successes = successes
  return issue
end

--- The check `filter` failed with `issue`.
---@param filter table
---@param issue leffect.SchemaIssue
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.Filter(filter, issue, input, options)
  checkIssue(issue, "Filter")
  local out = make("Filter", input, options)
  out.filter = filter
  out.issue = issue
  return out
end

--- A step of a link of `ast` failed with `issue`.
---@param ast table
---@param issue leffect.SchemaIssue
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.Encoding(ast, issue, input, options)
  checkIssue(issue, "Encoding")
  local out = make("Encoding", input, options)
  out.ast = ast
  out.issue = issue
  return out
end

--- `issue` happened at `path`, a list of keys.
---@param path any[]
---@param issue leffect.SchemaIssue
---@return leffect.SchemaIssue
function SchemaIssue.Pointer(path, issue)
  checkList(path, "Pointer", "path")
  checkIssue(issue, "Pointer")
  local out = make("Pointer")
  out.path = path
  out.issue = issue
  return out
end

--- The issues of a container, or of its checks.
---@param ast table
---@param issues leffect.SchemaIssue[]
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.Composite(ast, issues, input, options)
  checkList(issues, "Composite", "issues")
  local out = make("Composite", input, options)
  out.ast = ast
  out.issues = issues
  return out
end

--- No member of the union `ast` matched. `issues` is empty when no member
--- was a candidate.
---@param ast table
---@param issues leffect.SchemaIssue[]
---@param input any
---@param options table?
---@return leffect.SchemaIssue
function SchemaIssue.AnyOf(ast, issues, input, options)
  checkList(issues, "AnyOf", "issues")
  local out = make("AnyOf", input, options)
  out.ast = ast
  out.issues = issues
  return out
end

--- True for an issue made by this module.
---@param value any
---@return boolean
function SchemaIssue.isIssue(value)
  return getmetatable(value) == IssueMT
end

--- True when the issue kept its input (§93.2). The input may be nil.
---@param issue leffect.SchemaIssue
---@return boolean
function SchemaIssue.hasInput(issue)
  return issue.hasInput == true
end

-- The default formatter (§93.3, §93.4) -----------------------------------------

--- The expected text of a node, from the AST module. Required lazily: that
--- module needs this one first.
---@param ast table
---@return string
local function getExpected(ast)
  return require("leffect.schemaast").getExpected(ast)
end

---@param issue leffect.SchemaIssue
---@return string?
local function formatInput(issue)
  if issue.hasInput == true then
    return Format.format(issue.input)
  end
  return nil
end

---@param expected string
---@param issue leffect.SchemaIssue
---@return string
local function expectedMessage(expected, issue)
  local input = formatInput(issue)
  if input == nil then
    return "Expected " .. expected
  end
  return "Expected " .. expected .. ", got " .. input
end

---@param issue leffect.SchemaIssue an InvalidValue
---@return string?
local function findExpected(issue)
  local annotations = issue.annotations
  local expected = annotations ~= nil and annotations.expected
  if type(expected) == "string" then
    return expected
  end
  return nil
end

local MESSAGE_KEY = { MissingKey = "messageMissingKey", UnexpectedKey = "messageUnexpectedKey" }
local OWN_ANNOTATIONS = { InvalidValue = true, MissingKey = true, Forbidden = true }

--- An issue's own message, from an annotation (§93.4).
---@param issue leffect.SchemaIssue
---@return string?
local function findMessage(issue)
  local tag = issue._tag
  if tag == "Pointer" or tag == "Composite" then
    return nil
  elseif tag == "Encoding" then
    return findMessage(issue.issue)
  end
  local annotations
  if tag == "Filter" then
    annotations = issue.filter.annotations
  elseif OWN_ANNOTATIONS[tag] then
    annotations = issue.annotations
  else
    annotations = issue.ast.annotations
  end
  if annotations == nil then
    return nil
  end
  local message = annotations[MESSAGE_KEY[tag] or "message"]
  if type(message) == "string" then
    return message
  end
  return nil
end

--- The text of a check: its `expected` annotation, `<filter>`, or a group's
--- members joined by ` & `.
---@param check table
---@return string
local function formatCheck(check)
  local annotations = check.annotations
  local expected = annotations ~= nil and annotations.expected
  if type(expected) == "string" then
    return expected
  end
  if check._tag == "Filter" then
    return "<filter>"
  end
  local parts = {}
  for i, inner in ipairs(check.checks) do
    parts[i] = formatCheck(inner)
  end
  return concat(parts, " & ")
end

---@param issue leffect.SchemaIssue a Filter
---@return string?
local function filterMessage(issue)
  local message = findMessage(issue) or findMessage(issue.issue)
  local inner = issue.issue
  if message ~= nil or inner._tag ~= "InvalidValue" then
    return message
  end
  local expected = findExpected(inner)
  if expected == nil then
    return expectedMessage(formatCheck(issue.filter), issue)
  end
  return expectedMessage(expected, inner)
end

---@param issue leffect.SchemaIssue a leaf
---@return string
local function leafMessage(issue)
  local message = findMessage(issue)
  if message ~= nil then
    return message
  end
  local tag = issue._tag
  if tag == "InvalidType" then
    return expectedMessage(getExpected(issue.ast), issue)
  elseif tag == "InvalidValue" then
    local expected = findExpected(issue)
    if expected ~= nil then
      return expectedMessage(expected, issue)
    end
    local input = formatInput(issue)
    if input == nil then
      return "Expected a valid value"
    end
    return "Invalid data " .. input
  elseif tag == "MissingKey" then
    return "Missing key"
  elseif tag == "UnexpectedKey" then
    local input = formatInput(issue)
    if input == nil then
      return "Expected no excess property"
    end
    return "Unexpected key with value " .. input
  elseif tag == "Forbidden" then
    return "Forbidden operation"
  elseif tag == "OneOf" then
    local input = formatInput(issue)
    if input == nil then
      return "Expected exactly one member to match"
    end
    return "Expected exactly one member to match the input " .. input
  end
  return "Unknown issue " .. Format.format(tag)
end

---@param path any[]
---@return string
local function formatPath(path)
  local parts = {}
  for i, key in ipairs(path) do
    parts[i] = "[" .. Format.format(key) .. "]"
  end
  return concat(parts)
end

local formatIssue

---@param issue leffect.SchemaIssue
---@param path string
---@param override string?
---@return string
formatIssue = function(issue, path, override)
  local tag = issue._tag
  local message
  if tag == "Filter" then
    return formatIssue(issue.issue, path, override or filterMessage(issue))
  elseif tag == "Encoding" then
    return formatIssue(issue.issue, path, override)
  elseif tag == "Pointer" then
    return formatIssue(issue.issue, path .. formatPath(issue.path), override)
  elseif tag == "Composite" or tag == "AnyOf" then
    local issues = issue.issues
    if tag == "Composite" or issues[1] ~= nil then
      local parts = {}
      for i, inner in ipairs(issues) do
        parts[i] = formatIssue(inner, path, override)
      end
      return concat(parts, "\n")
    end
    message = override or findMessage(issue) or expectedMessage(getExpected(issue.ast), issue)
  else
    message = override or leafMessage(issue)
  end
  if path ~= "" then
    return message .. "\n  at " .. path
  end
  return message
end

--- A function from an issue to its message (§93.3).
---@return fun(issue: leffect.SchemaIssue): string
function SchemaIssue.makeFormatterDefault()
  return function(issue)
    checkIssue(issue, "defaultFormatter")
    return formatIssue(issue, "")
  end
end

--- The default formatter.
SchemaIssue.defaultFormatter = SchemaIssue.makeFormatterDefault()

return SchemaIssue
