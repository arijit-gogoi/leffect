--- Internal: the nodes of a schema, and what is computed from them: the
--- checks, the links of transformations, `flip`, `toType`, the expected
--- text, and the union candidates (specifications/88-schema.md §88.4,
--- §89.3; 90-schemas.md §90.6, §91). Not exported from `leffect`.
---
--- A node is a table with `_tag`, and `annotations`, `checks`, `encoding`
--- (a list of links), `context` (the key context) and, for containers,
--- `encodingChecks` (§89.3), each nil when empty. Nodes are never changed:
--- every function here returns a new node, or the same one.

local Format = require("leffect.format")
local SchemaIssue = require("leffect.schemaissue")

local error, getmetatable, ipairs, next, rawget, setmetatable, tostring, type =
  error, getmetatable, ipairs, next, rawget, setmetatable, tostring, type
local concat, sort = table.concat, table.sort

local keyLess = Format.keyLess
local Composite, Filter, InvalidValue, Pointer =
  SchemaIssue.Composite, SchemaIssue.Filter, SchemaIssue.InvalidValue, SchemaIssue.Pointer
local isIssue = SchemaIssue.isIssue

---@class leffect.SchemaAST
---@field _tag string
---@field annotations table?
---@field checks table[]?
---@field encoding { to: leffect.SchemaAST, transformation: table }[]?
---@field context { isOptional: boolean, constructorDefault: leffect.Effect?, annotations: table? }?
---@field encodingChecks table[]?
---@field literal any
---@field elements leffect.SchemaAST[]
---@field rest leffect.SchemaAST[]
---@field propertySignatures { name: any, type: leffect.SchemaAST }[]
---@field indexSignatures { parameter: leffect.SchemaAST, type: leffect.SchemaAST }[]
---@field types leffect.SchemaAST[]
---@field mode string
---@field typeParameters leffect.SchemaAST[]
---@field run function
---@field thunk fun(): leffect.SchemaAST

local AST = {}

local NodeMT = { __name = "leffect.SchemaAST" }

-- Caches whose entries live while their value is used (decision 150's
-- weak tables). "kv" rather than "k": LuaJIT has no ephemerons, and a value
-- that refers to its key would keep a "k" entry forever.
local WEAK = { __mode = "kv" }

--- Marks a field to remove in `copy`.
local NONE = {}

---@param tag string
---@param fields table
---@return leffect.SchemaAST
local function node(tag, fields)
  fields._tag = tag
  return setmetatable(fields, NodeMT)
end

--- A new node with the fields of `ast`, changed by `changes`.
---@param ast leffect.SchemaAST
---@param changes table
---@return leffect.SchemaAST
local function copy(ast, changes)
  local out = {}
  for key, value in next, ast do
    out[key] = value
  end
  for key, value in next, changes do
    if value == NONE then
      out[key] = nil
    else
      out[key] = value
    end
  end
  return setmetatable(out, NodeMT)
end

---@param value any
---@return boolean
function AST.isAST(value)
  return getmetatable(value) == NodeMT
end

---@param f fun(ast: any): any
---@return fun(ast: any): any
local function memoize(f)
  local cache = setmetatable({}, WEAK)
  return function(ast)
    local out = cache[ast]
    if out == nil then
      out = f(ast)
      cache[ast] = out
    end
    return out
  end
end

--- `memoize` for an `f` with `f(f(x)) == f(x)`: its result maps to itself.
---@param f fun(ast: any): any
---@return fun(ast: any): any
local function memoizeIdempotent(f)
  local cache = setmetatable({}, WEAK)
  return function(ast)
    local out = cache[ast]
    if out == nil then
      out = f(ast)
      cache[ast] = out
      if cache[out] == nil then
        cache[out] = out
      end
    end
    return out
  end
end

---@param a table?
---@param b table?
---@return table
local function merge(a, b)
  local out = {}
  if a ~= nil then
    for key, value in next, a do
      out[key] = value
    end
  end
  if b ~= nil then
    for key, value in next, b do
      out[key] = value
    end
  end
  return out
end

---@param a any[]?
---@param b any[]?
---@return any[]?
local function combine(a, b)
  if a == nil then
    return b
  elseif b == nil then
    return a
  end
  local out = {}
  for i = 1, #a do
    out[i] = a[i]
  end
  for i = 1, #b do
    out[#a + i] = b[i]
  end
  return out
end

-- Lua values (§88.5) ----------------------------------------------------------

--- The length of `t` read as a list: its keys are exactly 1 to n, found by
--- a scan with `next`, never `#` or `__pairs`. Nil when it isn't a list.
---@param t table
---@return integer?
local function listLength(t)
  local count = 0
  for key in next, t do
    if type(key) ~= "number" then
      return nil
    end
    count = count + 1
  end
  for i = 1, count do
    if rawget(t, i) == nil then
      return nil
    end
  end
  return count
end
AST.listLength = listLength

--- The keys of `t`, by a scan with `next`, in `leffect.format`'s order.
---@param t table
---@return any[]
local function sortedKeys(t)
  local keys = {}
  for key in next, t do
    keys[#keys + 1] = key
  end
  sort(keys, keyLess)
  return keys
end
AST.sortedKeys = sortedKeys

-- Nodes (§88.4) ----------------------------------------------------------------

AST.null = node("Null", {})
AST.void = node("Void", {})
AST.never = node("Never", {})
AST.unknown = node("Unknown", {})
AST.any = node("Any", {})
AST.string = node("String", {})
AST.number = node("Number", {})
AST.boolean = node("Boolean", {})

---@param literal string|number|boolean
---@return leffect.SchemaAST
function AST.Literal(literal)
  return node("Literal", { literal = literal })
end

---@param typeParameters leffect.SchemaAST[]
---@param run function
---@param annotations table?
---@return leffect.SchemaAST
function AST.Declaration(typeParameters, run, annotations)
  return node(
    "Declaration",
    { typeParameters = typeParameters, run = run, annotations = annotations }
  )
end

---@param elements leffect.SchemaAST[]
---@param rest leffect.SchemaAST[]
---@param checks table[]?
---@return leffect.SchemaAST
function AST.Arrays(elements, rest, checks)
  return node("Arrays", { elements = elements, rest = rest, checks = checks })
end

---@param propertySignatures { name: any, type: leffect.SchemaAST }[]
---@param indexSignatures { parameter: leffect.SchemaAST, type: leffect.SchemaAST }[]
---@param checks table[]?
---@return leffect.SchemaAST
function AST.Objects(propertySignatures, indexSignatures, checks)
  local sorted = {}
  for i, ps in ipairs(propertySignatures) do
    sorted[i] = ps
  end
  sort(sorted, function(a, b)
    return keyLess(a.name, b.name)
  end)
  return node(
    "Objects",
    { propertySignatures = sorted, indexSignatures = indexSignatures, checks = checks }
  )
end

---@param types leffect.SchemaAST[]
---@param mode string?
---@return leffect.SchemaAST
function AST.Union(types, mode)
  return node("Union", { types = types, mode = mode or "anyOf" })
end

--- A node that is `f()`, called on first use and kept.
---@param f fun(): leffect.SchemaAST
---@return leffect.SchemaAST
function AST.Suspend(f)
  local target
  return node("Suspend", {
    thunk = function()
      if target == nil then
        target = f()
      end
      return target
    end,
  })
end

---@param ast leffect.SchemaAST
---@return boolean
local function isOptional(ast)
  local context = ast.context
  return context ~= nil and context.isOptional == true
end
AST.isOptional = isOptional

--- The node at the end of the links of `ast`: its encoded side's root.
---@param ast leffect.SchemaAST
---@return leffect.SchemaAST
local function lastEncoding(ast)
  local encoding = ast.encoding
  while encoding ~= nil do
    ast = encoding[#encoding].to
    encoding = ast.encoding
  end
  return ast
end
AST.lastEncoding = lastEncoding

-- Checks (§91) -----------------------------------------------------------------

local FilterMethods, GroupMethods = {}, {}
local FilterMT = { __index = FilterMethods, __name = "leffect.Schema.Filter" }
local GroupMT = { __index = GroupMethods, __name = "leffect.Schema.FilterGroup" }

---@param run fun(input: any, ast: leffect.SchemaAST, options: table): leffect.SchemaIssue?
---@param annotations table?
---@param aborted boolean?
---@return table
local function newFilter(run, annotations, aborted)
  return setmetatable(
    { _tag = "Filter", run = run, annotations = annotations, aborted = aborted == true },
    FilterMT
  )
end

---@param checks table[]
---@param annotations table?
---@return table
local function newGroup(checks, annotations)
  return setmetatable({ _tag = "FilterGroup", checks = checks, annotations = annotations }, GroupMT)
end
AST.FilterGroup = newGroup

---@param value any
---@return boolean
local function isCheck(value)
  local mt = getmetatable(value)
  return mt == FilterMT or mt == GroupMT
end
AST.isCheck = isCheck

local function checkCheck(value, name)
  if not isCheck(value) then
    error(name .. ": expected a check, got " .. type(value), 3)
  end
end

local function checkAnnotations(value, name)
  if value ~= nil and type(value) ~= "table" then
    error(name .. ": the annotations must be a table, got " .. type(value), 3)
  end
end

--- The filter with `annotations` merged into its own.
function FilterMethods:annotate(annotations)
  checkAnnotations(annotations, "filter:annotate")
  return newFilter(self.run, merge(self.annotations, annotations), self.aborted)
end

--- The filter, aborting: its failure stops the checks after it.
function FilterMethods:abort()
  return newFilter(self.run, self.annotations, true)
end

--- A group of this check and `other`.
function FilterMethods:and_(other, annotations)
  checkCheck(other, "filter:and_")
  checkAnnotations(annotations, "filter:and_")
  return newGroup({ self, other }, annotations)
end

function GroupMethods:annotate(annotations)
  checkAnnotations(annotations, "group:annotate")
  return newGroup(self.checks, merge(self.annotations, annotations))
end

GroupMethods.and_ = FilterMethods.and_

---@param entry any
---@param input any
---@param options table?
---@return leffect.SchemaIssue
local function filterIssue(entry, input, options)
  if isIssue(entry) then
    return entry
  elseif type(entry) == "string" then
    return InvalidValue({ message = entry }, input, options)
  elseif type(entry) == "table" and type(entry.path) == "table" then
    local inner = entry.issue
    if type(inner) == "string" then
      inner = InvalidValue({ message = inner }, input, options)
    elseif not isIssue(inner) then
      error("a filter's path entry needs an issue or a string, got " .. type(inner), 0)
    end
    return Pointer(entry.path, inner)
  end
  error("a filter returned " .. type(entry) .. ", not an issue, a string or a path entry", 0)
end

--- The issue for what a filter function returned (§91.1).
---@param ast leffect.SchemaAST
---@param out any
---@param input any
---@param options table?
---@return leffect.SchemaIssue?
local function normalizeFilterOutput(ast, out, input, options)
  if out == nil or out == true then
    return nil
  elseif out == false then
    return InvalidValue(nil, input, options)
  elseif type(out) == "table" and not isIssue(out) and type(out.path) ~= "table" then
    local issues, i = {}, 1
    while out[i] ~= nil do
      issues[i] = filterIssue(out[i], input, options)
      i = i + 1
    end
    if issues[1] == nil then
      return nil
    elseif issues[2] == nil then
      return issues[1]
    end
    return Composite(ast, issues, input, options)
  end
  return filterIssue(out, input, options)
end

--- A filter from a function of the value, the node and the options.
---@param f fun(input: any, ast: leffect.SchemaAST, options: table): any
---@param annotations table?
---@param aborted boolean?
---@return table
function AST.makeFilter(f, annotations, aborted)
  return newFilter(function(input, ast, options)
    return normalizeFilterOutput(ast, f(input, ast, options), input, options)
  end, annotations, aborted)
end

--- Runs `checks` on `value`, appending their issues to `issues` (§91.3).
---@param checks table[]
---@param value any
---@param issues leffect.SchemaIssue[]?
---@param ast leffect.SchemaAST
---@param options table
---@return leffect.SchemaIssue[]?
local function collectIssues(checks, value, issues, ast, options)
  local all = options.errors == "all"
  for i = 1, #checks do
    local check = checks[i]
    if check._tag == "FilterGroup" then
      issues = collectIssues(check.checks, value, issues, ast, options)
      if issues ~= nil and (not all or issues[#issues].filter.aborted) then
        return issues
      end
    else
      local issue = check.run(value, ast, options)
      if issue ~= nil then
        local failed = Filter(check, issue, value, options)
        if issues == nil then
          issues = { failed }
        else
          issues[#issues + 1] = failed
        end
        if not all or check.aborted then
          return issues
        end
      end
    end
  end
  return issues
end
AST.collectIssues = collectIssues

---@param check table
---@return boolean
local function isStructural(check)
  local annotations = check.annotations
  if annotations ~= nil and annotations["~structural"] == true then
    return true
  end
  if check._tag ~= "FilterGroup" then
    return false
  end
  for _, inner in ipairs(check.checks) do
    if not isStructural(inner) then
      return false
    end
  end
  return true
end

---@param checks table[]
---@return table[]?
local function extractStructural(checks)
  local out = {}
  local function extract(check)
    if isStructural(check) then
      out[#out + 1] = check
    elseif check._tag == "FilterGroup" then
      for _, inner in ipairs(check.checks) do
        extract(inner)
      end
    end
  end
  for _, check in ipairs(checks) do
    extract(check)
  end
  return out[1] ~= nil and out or nil
end

-- Combinators (§88.3, §90.7, §90.10, §92.3) ----------------------------------

--- `ast` with `annotations` merged, into its last check's when it has
--- checks (§90.10).
---@param ast leffect.SchemaAST
---@param annotations table
---@return leffect.SchemaAST
function AST.annotate(ast, annotations)
  local checks = ast.checks
  if checks ~= nil then
    local n = #checks
    local out = {}
    for i = 1, n - 1 do
      out[i] = checks[i]
    end
    out[n] = checks[n]:annotate(annotations)
    return copy(ast, { checks = out })
  end
  return copy(ast, { annotations = merge(ast.annotations, annotations) })
end

--- `ast` with `checks` after its own.
---@param ast leffect.SchemaAST
---@param checks table[]
---@return leffect.SchemaAST
function AST.appendChecks(ast, checks)
  return copy(ast, { checks = combine(ast.checks, checks) })
end

---@param ast leffect.SchemaAST
---@param context table
---@return leffect.SchemaAST
local function replaceContext(ast, context)
  if ast.context == context then
    return ast
  end
  return copy(ast, { context = context })
end

--- `ast` with `f` applied to the `to` of its last link.
---@param ast leffect.SchemaAST
---@param f fun(ast: leffect.SchemaAST): leffect.SchemaAST
---@return leffect.SchemaAST
local function applyToLastLink(ast, f)
  local encoding = ast.encoding
  if encoding == nil then
    return ast
  end
  local n = #encoding
  local last = encoding[n]
  local to = f(last.to)
  if to == last.to then
    return ast
  end
  local out = {}
  for i = 1, n - 1 do
    out[i] = encoding[i]
  end
  out[n] = { to = to, transformation = last.transformation }
  return copy(ast, { encoding = out })
end

--- `annotations` merged into the key context of `ast` (§90.10).
---@param ast leffect.SchemaAST
---@param annotations table
---@return leffect.SchemaAST
function AST.annotateKey(ast, annotations)
  local context = ast.context
  if context == nil then
    return replaceContext(ast, { isOptional = false, annotations = merge(nil, annotations) })
  end
  return replaceContext(ast, {
    isOptional = context.isOptional,
    constructorDefault = context.constructorDefault,
    annotations = merge(context.annotations, annotations),
  })
end

local optionalKey
--- `ast` marked optional, and the `to` of its last link too (§90.7).
optionalKey = memoizeIdempotent(function(ast)
  local context = ast.context
  local optional
  if context == nil then
    optional = { isOptional = true }
  elseif not context.isOptional then
    optional = {
      isOptional = true,
      constructorDefault = context.constructorDefault,
      annotations = context.annotations,
    }
  else
    optional = context
  end
  return applyToLastLink(replaceContext(ast, optional), optionalKey)
end)
AST.optionalKey = optionalKey

--- `optionalKey(Union({ ast, Null }))` (§90.7).
AST.optional = memoize(function(ast)
  return optionalKey(AST.Union({ ast, AST.null }))
end)

--- `ast` with a constructor default (§94.2).
---@param ast leffect.SchemaAST
---@param default leffect.Effect
---@return leffect.SchemaAST
function AST.withConstructorDefault(ast, default)
  local context = ast.context
  if context == nil then
    return replaceContext(ast, { isOptional = false, constructorDefault = default })
  end
  return replaceContext(ast, {
    isOptional = context.isOptional,
    constructorDefault = default,
    annotations = context.annotations,
  })
end

--- The node of `to` with one more link, from `from` (§92.3).
---@param from leffect.SchemaAST
---@param to leffect.SchemaAST
---@param transformation table
---@return leffect.SchemaAST
function AST.decodeTo(from, to, transformation)
  local link = { to = from, transformation = transformation }
  local encoding = to.encoding
  local out = {}
  if encoding ~= nil then
    for i = 1, #encoding do
      out[i] = encoding[i]
    end
  end
  out[#out + 1] = link
  return copy(to, { encoding = out })
end

--- The literal keys and the other key schemas of a record's key schema
--- (§90.5). Booleans aren't keys, as in v4, so a boolean literal is dropped.
---@param ast leffect.SchemaAST
---@return any[] literals
---@return leffect.SchemaAST[] parameters
function AST.parseParameter(ast)
  local literals, parameters, seen = {}, {}, {}
  local function go(a)
    local tag = a._tag
    if tag == "Literal" then
      local literal = a.literal
      local kind = type(literal)
      if (kind == "string" or kind == "number") and not seen[literal] then
        seen[literal] = true
        literals[#literals + 1] = literal
      end
    elseif tag == "Union" then
      for _, member in ipairs(a.types) do
        go(member)
      end
    elseif tag ~= "Never" then
      parameters[#parameters + 1] = a
    end
  end
  go(ast)
  return literals, parameters
end

---@param ast leffect.SchemaAST
---@return boolean
local function isParameterSide(ast)
  local tag = ast._tag
  if tag == "String" or tag == "Number" then
    return true
  elseif tag == "Union" then
    for _, member in ipairs(ast.types) do
      if not isParameterSide(member) then
        return false
      end
    end
    return true
  end
  return false
end

---@param ast leffect.SchemaAST
---@return boolean
local function isParameterEncodedSide(ast)
  local encoded = lastEncoding(ast)
  local tag = encoded._tag
  if tag == "String" or tag == "Number" then
    return true
  elseif tag == "Union" then
    for _, member in ipairs(encoded.types) do
      if not isParameterEncodedSide(member) then
        return false
      end
    end
    return true
  end
  return false
end

--- True for a key schema an index signature can take: `String`, `Number`,
--- or a union of them, on both sides.
---@param ast leffect.SchemaAST
---@return boolean
function AST.isIndexSignatureParameter(ast)
  return isParameterSide(ast) and isParameterEncodedSide(ast)
end

-- flip, toType and toEncoded (§89.3) ----------------------------------------

---@param list any[]
---@param f fun(a: any): any
---@return any[]
local function mapOrSame(list, f)
  local out
  for i = 1, #list do
    local a = list[i]
    local b = f(a)
    if out ~= nil then
      out[i] = b
    elseif b ~= a then
      out = {}
      for j = 1, i - 1 do
        out[j] = list[j]
      end
      out[i] = b
    end
  end
  return out or list
end

local CONTAINER = { Arrays = true, Objects = true, Union = true, Declaration = true }

--- A container without links, its children mapped by `recur` (index
--- signature keys by `recurParameter`), with `checks` and `encodingChecks`.
--- `ast` itself when nothing changes.
---@param ast leffect.SchemaAST
---@param recur fun(ast: leffect.SchemaAST): leffect.SchemaAST
---@param recurParameter fun(ast: leffect.SchemaAST): leffect.SchemaAST
---@param checks table[]?
---@param encodingChecks table[]?
---@return leffect.SchemaAST
local function rebuild(ast, recur, recurParameter, checks, encodingChecks)
  local tag = ast._tag
  local same = checks == ast.checks and encodingChecks == ast.encodingChecks
  local fields
  if tag == "Arrays" then
    local elements = mapOrSame(ast.elements, recur)
    local rest = mapOrSame(ast.rest, recur)
    if same and elements == ast.elements and rest == ast.rest then
      return ast
    end
    fields = { elements = elements, rest = rest }
  elseif tag == "Objects" then
    local props = mapOrSame(ast.propertySignatures, function(ps)
      local t = recur(ps.type)
      if t == ps.type then
        return ps
      end
      return { name = ps.name, type = t }
    end)
    local indexes = mapOrSame(ast.indexSignatures, function(is)
      local p, t = recurParameter(is.parameter), recur(is.type)
      if p == is.parameter and t == is.type then
        return is
      end
      return { parameter = p, type = t }
    end)
    if same and props == ast.propertySignatures and indexes == ast.indexSignatures then
      return ast
    end
    fields = { propertySignatures = props, indexSignatures = indexes }
  elseif tag == "Union" then
    local types = mapOrSame(ast.types, recur)
    if same and types == ast.types then
      return ast
    end
    fields = { types = types, mode = ast.mode }
  else
    local parameters = mapOrSame(ast.typeParameters, recur)
    if same and parameters == ast.typeParameters then
      return ast
    end
    fields = { typeParameters = parameters, run = ast.run }
  end
  fields.annotations = ast.annotations
  fields.checks = checks
  fields.context = ast.context
  fields.encodingChecks = encodingChecks
  return node(tag, fields)
end

---@param ast leffect.SchemaAST a Suspend
---@param recur fun(ast: leffect.SchemaAST): leffect.SchemaAST
---@return leffect.SchemaAST
local function recurSuspend(ast, recur)
  local out = AST.Suspend(function()
    return recur(ast.thunk())
  end)
  out.annotations = ast.annotations
  out.context = ast.context
  return out
end

--- Calls `f` on each child of `ast`.
---@param ast leffect.SchemaAST
---@param f fun(child: leffect.SchemaAST)
local function eachChild(ast, f)
  local tag = ast._tag
  if tag == "Arrays" then
    for _, child in ipairs(ast.elements) do
      f(child)
    end
    for _, child in ipairs(ast.rest) do
      f(child)
    end
  elseif tag == "Objects" then
    for _, ps in ipairs(ast.propertySignatures) do
      f(ps.type)
    end
    for _, is in ipairs(ast.indexSignatures) do
      f(is.parameter)
      f(is.type)
    end
  elseif tag == "Union" then
    for _, child in ipairs(ast.types) do
      f(child)
    end
  elseif tag == "Declaration" then
    for _, child in ipairs(ast.typeParameters) do
      f(child)
    end
  end
end

--- True when some node below `ast` has a link or is a suspend: then its
--- encoding checks can't all run on the type side (v4's
--- `canPreserveEncodingChecks`).
---@param ast leffect.SchemaAST
---@return boolean
local function hasLinkBelow(ast)
  local found = false
  local function visit(child)
    if found then
      return
    end
    if child.encoding ~= nil or child._tag == "Suspend" then
      found = true
      return
    end
    eachChild(child, visit)
  end
  eachChild(ast, visit)
  return found
end

local toType
--- The type side of `ast`: every link removed, at every depth (§89.3).
toType = memoizeIdempotent(function(ast)
  local base = ast
  if ast.encoding ~= nil then
    base = copy(ast, { encoding = NONE })
  end
  local tag = base._tag
  local out = base
  if CONTAINER[tag] then
    out = rebuild(base, toType, toType, base.checks, base.encodingChecks)
  elseif tag == "Suspend" then
    out = recurSuspend(base, toType)
  end
  local encodingChecks = out.encodingChecks
  if encodingChecks ~= nil then
    local keep
    if not hasLinkBelow(ast) then
      keep = encodingChecks
    elseif
      tag == "Arrays"
      or tag == "Objects"
      or (tag == "Declaration" and out.typeParameters[1] ~= nil)
    then
      keep = extractStructural(encodingChecks)
    end
    out = copy(out, { encodingChecks = NONE, checks = combine(keep, out.checks) or NONE })
  end
  return out
end)
AST.toType = toType

local flip

---@param ast leffect.SchemaAST
---@param encoding table[]
---@return leffect.SchemaAST
local function flipEncoding(ast, encoding)
  local n = #encoding
  local links = {
    {
      to = flip(copy(ast, { encoding = NONE })),
      transformation = encoding[1].transformation:flip(),
    },
  }
  for i = 2, n do
    table.insert(
      links,
      1,
      { to = flip(encoding[i - 1].to), transformation = encoding[i].transformation:flip() }
    )
  end
  local to = flip(encoding[n].to)
  local own = to.encoding
  if own ~= nil then
    local out = {}
    for i = 1, #own do
      out[i] = own[i]
    end
    for i = 1, #links do
      out[#own + i] = links[i]
    end
    links = out
  end
  return copy(to, { encoding = links })
end

--- `ast` with its two sides swapped: decoding it encodes (§89.3).
flip = memoize(function(ast)
  if ast.encoding ~= nil then
    return flipEncoding(ast, ast.encoding)
  end
  local tag = ast._tag
  if CONTAINER[tag] then
    return rebuild(ast, flip, flip, ast.encodingChecks, ast.checks)
  elseif tag == "Suspend" then
    return recurSuspend(ast, flip)
  end
  return ast
end)
AST.flip = flip

--- The encoded side of `ast`: `toType(flip(ast))`.
AST.toEncoded = memoizeIdempotent(function(ast)
  return toType(flip(ast))
end)
local toEncoded = AST.toEncoded

-- The expected text (§93.3) -----------------------------------------------------

local EXPECTED = {
  Null = "nil",
  Void = "void",
  Never = "never",
  Unknown = "unknown",
  Any = "any",
  String = "string",
  Number = "number",
  Boolean = "boolean",
  Arrays = "array",
}

--- The annotations that name a node: its last check's when it has checks.
---@param ast leffect.SchemaAST
---@return table?
local function resolve(ast)
  local checks = ast.checks
  if checks ~= nil then
    return checks[#checks].annotations
  end
  return ast.annotations
end
AST.resolve = resolve

local getExpected

---@param ast leffect.SchemaAST a Union
---@return string
local function unionExpected(ast)
  local annotations = ast.annotations
  local expected = annotations ~= nil and annotations.expected
  if type(expected) == "string" then
    return expected
  end
  local types = ast.types
  if types[1] == nil then
    return "never"
  end
  local seen, parts = {}, {}
  for _, member in ipairs(types) do
    local encoded = toEncoded(member)
    local text
    if encoded._tag == "Arrays" then
      local literals = {}
      for _, element in ipairs(encoded.elements) do
        if element._tag == "Literal" then
          literals[#literals + 1] = getExpected(element) .. (isOptional(element) and "?" or "")
        end
      end
      if literals[1] ~= nil then
        text = "[ " .. concat(literals, ", ") .. ", ... ]"
      end
    elseif encoded._tag == "Objects" then
      local literals = {}
      for _, ps in ipairs(encoded.propertySignatures) do
        local t = ps.type
        if t._tag == "Literal" then
          literals[#literals + 1] = Format.format(ps.name)
            .. (isOptional(t) and "?" or "")
            .. ": "
            .. getExpected(t)
        end
      end
      if literals[1] ~= nil then
        text = "{ " .. concat(literals, ", ") .. ", ... }"
      end
    end
    text = text or getExpected(encoded)
    if not seen[text] then
      seen[text] = true
      parts[#parts + 1] = text
    end
  end
  return concat(parts, " | ")
end

--- The text that names what a node expects, as in `Expected <text>`.
getExpected = memoize(function(ast)
  local resolved = resolve(ast)
  local identifier = resolved ~= nil and resolved.identifier
  if type(identifier) == "string" then
    return identifier
  end
  local tag = ast._tag
  if tag == "Literal" then
    return Format.format(ast.literal)
  elseif tag == "Objects" then
    if ast.propertySignatures[1] == nil and ast.indexSignatures[1] == nil then
      return "object | array"
    end
    return "object"
  elseif tag == "Union" then
    return unionExpected(ast)
  elseif tag == "Suspend" then
    return getExpected(ast.thunk())
  elseif tag == "Declaration" then
    local annotations = ast.annotations
    local expected = annotations ~= nil and annotations.expected
    if type(expected) == "string" then
      return expected
    end
    return "<Declaration>"
  end
  return EXPECTED[tag] or ("<" .. tostring(tag) .. ">")
end)
AST.getExpected = getExpected

-- Union candidates (§90.6) ------------------------------------------------------

local toCandidate
--- The side of a member that a union compares with its input: the encoded
--- side, with suspends as `Unknown` (v4's `toCandidate`).
toCandidate = memoizeIdempotent(function(ast)
  while true do
    if ast._tag == "Suspend" then
      return AST.unknown
    end
    local encoding = ast.encoding
    if encoding == nil then
      if CONTAINER[ast._tag] then
        return rebuild(ast, toCandidate, function(p)
          return p
        end, ast.checks, ast.encodingChecks)
      end
      return ast
    end
    ast = encoding[#encoding].to
  end
end)

local ALL_KINDS =
  { "nil", "string", "number", "boolean", "object", "array", "function", "userdata", "thread" }
local NOT_NIL_KINDS =
  { "string", "number", "boolean", "object", "array", "function", "userdata", "thread" }

--- The kinds of input a member without tags can take.
---@param ast leffect.SchemaAST a candidate
---@return string[]
local function candidateKinds(ast)
  local tag = ast._tag
  if tag == "Null" then
    return { "nil" }
  elseif tag == "String" then
    return { "string" }
  elseif tag == "Number" then
    return { "number" }
  elseif tag == "Boolean" then
    return { "boolean" }
  elseif tag == "Arrays" then
    return { "array" }
  elseif tag == "Objects" then
    if ast.propertySignatures[1] ~= nil or ast.indexSignatures[1] ~= nil then
      return { "object" }
    end
    return NOT_NIL_KINDS
  elseif tag == "Literal" then
    return { type(ast.literal) }
  elseif tag == "Union" then
    local out, seen = {}, {}
    for _, member in ipairs(ast.types) do
      for _, kind in ipairs(candidateKinds(member)) do
        if not seen[kind] then
          seen[kind] = true
          out[#out + 1] = kind
        end
      end
    end
    return out
  end
  return ALL_KINDS
end

local collectSentinels

--- The tags of a candidate: its required fields or elements whose node is
--- a `Literal`.
---@param ast leffect.SchemaAST a candidate
---@return { key: any, literal: any }[]
collectSentinels = function(ast)
  local tag = ast._tag
  local out = {}
  if tag == "Objects" then
    for _, ps in ipairs(ast.propertySignatures) do
      local t = ps.type
      if not isOptional(t) and t._tag == "Literal" then
        out[#out + 1] = { key = ps.name, literal = t.literal }
      end
    end
  elseif tag == "Arrays" then
    for i, element in ipairs(ast.elements) do
      if not isOptional(element) and element._tag == "Literal" then
        out[#out + 1] = { key = i, literal = element.literal }
      end
    end
  elseif tag == "Union" then
    local types = ast.types
    if types[1] == nil then
      return out
    end
    local members = {}
    for i, member in ipairs(types) do
      members[i] = collectSentinels(toCandidate(member))
    end
    for _, s in ipairs(members[1]) do
      local shared = true
      for i = 2, #members do
        local found = false
        for _, o in ipairs(members[i]) do
          if o.key == s.key and o.literal == s.literal then
            found = true
            break
          end
        end
        if not found then
          shared = false
          break
        end
      end
      if shared then
        out[#out + 1] = s
      end
    end
  elseif tag == "Suspend" then
    return collectSentinels(ast.thunk())
  end
  return out
end

local EMPTY = {}

--- The kind of an input: its type, but a table is `array` when it is a
--- non-empty list, `object` when it isn't a list, and `both` when empty.
---@param input any
---@return string
local function inputKind(input)
  local kind = type(input)
  if kind ~= "table" then
    return kind
  end
  local n = listLength(input)
  if n == nil then
    return "object"
  elseif n == 0 then
    return "both"
  end
  return "array"
end

---@param set table<integer, true>
---@return integer[]
local function sortedIndexes(set)
  local out = {}
  for i in next, set do
    out[#out + 1] = i
  end
  sort(out)
  return out
end

local candidateCache = setmetatable({}, { __mode = "k" })

--- A function from an input to the indexes of the members that can accept
--- it, in member order (v4's `getCandidateIndex`). `isConstructor` is true
--- in `make`, where a missing tag selects every member that owns it.
---@param types leffect.SchemaAST[]
---@return fun(input: any, isConstructor: boolean): integer[]
function AST.getCandidateIndex(types)
  local index = candidateCache[types]
  if index ~= nil then
    return index
  end
  local bySentinel, sentinelKeys, sentinelCount = nil, {}, 0
  local otherwise = nil
  local literalCandidates, onlyLiterals, literalOf = nil, true, {}
  for i, member in ipairs(types) do
    local encoded = toCandidate(member)
    if encoded._tag ~= "Never" then
      if encoded._tag == "Literal" then
        literalCandidates = literalCandidates or {}
        local literal = encoded.literal
        literalOf[i] = literal
        local list = literalCandidates[literal]
        if list == nil then
          list = {}
          literalCandidates[literal] = list
        end
        list[#list + 1] = i
      else
        onlyLiterals = false
      end
      local sentinels = collectSentinels(encoded)
      if sentinels[1] ~= nil then
        bySentinel = bySentinel or {}
        sentinelCount = sentinelCount + 1
        for _, s in ipairs(sentinels) do
          local entry = bySentinel[s.key]
          if entry == nil then
            entry = { byValue = {}, all = {}, allCount = 0, distinct = 0 }
            bySentinel[s.key] = entry
            sentinelKeys[#sentinelKeys + 1] = s.key
          end
          if not entry.all[i] then
            entry.all[i] = true
            entry.allCount = entry.allCount + 1
          end
          local set = entry.byValue[s.literal]
          if set == nil then
            set = {}
            entry.byValue[s.literal] = set
            entry.distinct = entry.distinct + 1
          end
          set[i] = true
        end
      else
        otherwise = otherwise or {}
        for _, kind in ipairs(candidateKinds(encoded)) do
          local list = otherwise[kind]
          if list == nil then
            list = {}
            otherwise[kind] = list
          end
          list[#list + 1] = i
        end
      end
    end
  end

  local fallbacks = {}
  --- The members without tags that take an input of `kind`.
  local function fallback(kind)
    local out = fallbacks[kind]
    if out == nil then
      if otherwise == nil then
        out = EMPTY
      elseif kind == "both" then
        local set = {}
        for _, i in ipairs(otherwise.array or EMPTY) do
          set[i] = true
        end
        for _, i in ipairs(otherwise.object or EMPTY) do
          set[i] = true
        end
        out = sortedIndexes(set)
      else
        out = otherwise[kind] or EMPTY
      end
      fallbacks[kind] = out
    end
    return out
  end

  if onlyLiterals and literalCandidates ~= nil then
    index = function(input)
      if input == nil or input ~= input then
        return EMPTY
      end
      return literalCandidates[input] or EMPTY
    end
  elseif bySentinel ~= nil and sentinelKeys[2] == nil and otherwise == nil then
    local key = sentinelKeys[1]
    local candidates = {}
    for literal, set in next, bySentinel[key].byValue do
      candidates[literal] = sortedIndexes(set)
    end
    local all = {}
    for i = 1, #types do
      all[i] = i
    end
    index = function(input, isConstructor)
      if type(input) == "table" then
        local value = input[key]
        if value ~= nil then
          if value ~= value then
            return EMPTY
          end
          return candidates[value] or EMPTY
        end
        if isConstructor then
          return all
        end
      end
      return EMPTY
    end
  elseif bySentinel ~= nil then
    -- A key that every tagged member owns, with the most distinct values.
    local commonKey, common
    for _, key in ipairs(sentinelKeys) do
      local entry = bySentinel[key]
      if
        entry.allCount == sentinelCount and (common == nil or entry.distinct > common.distinct)
      then
        commonKey, common = key, entry
      end
    end
    index = function(input, isConstructor)
      local kind = inputKind(input)
      if type(input) ~= "table" then
        return fallback(kind)
      end
      local selected = {}
      for _, i in ipairs(fallback(kind)) do
        selected[i] = true
      end
      local direct = false
      if common ~= nil then
        local value = input[commonKey]
        if value ~= nil then
          local match = value == value and common.byValue[value] or nil
          if match == nil then
            return fallback(kind)
          end
          for i in next, match do
            selected[i] = true
          end
          direct = true
        end
      end
      if not direct then
        for _, key in ipairs(sentinelKeys) do
          local entry = bySentinel[key]
          local value = input[key]
          if value ~= nil then
            local match = value == value and entry.byValue[value] or nil
            if match ~= nil then
              for i in next, match do
                selected[i] = true
              end
            end
          elseif isConstructor then
            for i in next, entry.all do
              selected[i] = true
            end
          end
        end
      end
      for _, key in ipairs(sentinelKeys) do
        if not (direct and key == commonKey) then
          local value = input[key]
          if value ~= nil then
            local entry = bySentinel[key]
            local match = value == value and entry.byValue[value] or nil
            for _, member in ipairs(sortedIndexes(selected)) do
              if entry.all[member] and not (match ~= nil and match[member]) then
                selected[member] = nil
              end
            end
          end
        end
      end
      return sortedIndexes(selected)
    end
  else
    index = function(input)
      local list = fallback(inputKind(input))
      if literalCandidates == nil then
        return list
      end
      local out = {}
      for _, i in ipairs(list) do
        local literal = literalOf[i]
        if literal == nil or literal == input then
          out[#out + 1] = i
        end
      end
      return out
    end
  end
  candidateCache[types] = index
  return index
end

return AST
