--- Internal: the parser, which decodes an input with a schema's node, and the
--- runners that fail with issues (specifications/88-schema.md §89). Not
--- exported from `leffect`; `leffect.schema` builds on it.
---
--- A parser is a function of an input and the parse options. It returns an
--- Exit when it finished without running an effect, and an effect only when
--- a getter, a declaration or a default returned one that isn't an Exit
--- (§89.2). It is v4's interpreter: a node's links, then its own parser,
--- then its checks.

local Cause = require("leffect.cause")
local Effect = require("leffect.effect")
local Option = require("leffect.option")
local Result = require("leffect.result")
local SchemaAST = require("leffect.schemaast")
local SchemaIssue = require("leffect.schemaissue")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, ipairs, next, setmetatable, tostring, type, xpcall =
  error, ipairs, next, setmetatable, tostring, type, xpcall
local max = math.max

local MISSING = SchemaIssue._MISSING
local AnyOf, Composite, Encoding, InvalidType, InvalidValue, MissingKey, OneOf, Pointer, UnexpectedKey =
  SchemaIssue.AnyOf,
  SchemaIssue.Composite,
  SchemaIssue.Encoding,
  SchemaIssue.InvalidType,
  SchemaIssue.InvalidValue,
  SchemaIssue.MissingKey,
  SchemaIssue.OneOf,
  SchemaIssue.Pointer,
  SchemaIssue.UnexpectedKey
local isIssue = SchemaIssue.isIssue
local isExit, exitSucceed, exitFailCause = core.isExit, core.exitSucceed, core.exitFailCause
local collectIssues, isOptional, listLength, sortedKeys =
  SchemaAST.collectIssues, SchemaAST.isOptional, SchemaAST.listLength, SchemaAST.sortedKeys

local SchemaParser = {}

local DECODE, MAKE = "decode", "make"
local NO_OPTIONS = setmetatable({}, { __newindex = function() end })
local VOID = core.exitVoid
local MISSING_EXIT = exitSucceed(MISSING)

---@param issue leffect.SchemaIssue
---@return leffect.Exit
local function fail(issue)
  return exitFailCause(Cause.fail(issue))
end

--- `f(value)` at once for a successful Exit; a failed Exit as it is; else
--- `core.flatMap`. Keeps a parse that runs no effect an Exit (invariant 47).
---@param effect any
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
local function flatMapEager(effect, f)
  if isExit(effect) then
    if effect._tag == "Success" then
      return f(effect.value)
    end
    return effect
  end
  return core.flatMap(effect, f)
end

---@param value any
---@param name string
---@return leffect.Effect
local function checkEffect(value, name)
  if not core.isEffect(value) then
    error(name .. " must return an effect, got " .. type(value), 0)
  end
  return value
end

--- The issue of a cause whose reasons are all Fails of issues: the first
--- one. Nil for any other cause (v4's `getSchemaIssue`).
---@param cause leffect.Cause
---@return leffect.SchemaIssue?
local function causeIssue(cause)
  local issue
  for _, reason in ipairs(cause.reasons) do
    if reason._tag ~= "Fail" or not isIssue(reason.error) then
      return nil
    end
    issue = issue or reason.error
  end
  return issue
end
SchemaParser.causeIssue = causeIssue

--- `cause` with `f` applied to the error of each Fail.
---@param cause leffect.Cause
---@param f fun(err: any): any
---@return leffect.Cause
local function mapCause(cause, f)
  local reasons = {}
  for i, reason in ipairs(cause.reasons) do
    if reason._tag == "Fail" then
      reasons[i] = { _tag = "Fail", error = f(reason.error) }
    else
      reasons[i] = reason
    end
  end
  return Cause.fromReasons(reasons)
end
SchemaParser.mapCause = mapCause

--- The failures of `effect` wrapped in `Encoding(ast, issue, input)`.
---@return leffect.Effect
local function wrapEncoding(ast, input, options, effect)
  local function wrap(cause)
    return exitFailCause(mapCause(cause, function(issue)
      return Encoding(ast, issue, input, options)
    end))
  end
  if isExit(effect) then
    if effect._tag == "Success" then
      return effect
    end
    return wrap(effect.cause)
  end
  return core.catchCause(effect, wrap)
end

---@param value any
---@return leffect.Option
local function toOption(value)
  if value == MISSING then
    return Option.none()
  end
  return Option.some(value)
end

---@param option any
---@return leffect.Exit
local function fromOptionExit(option)
  if not Option.isOption(option) then
    error("an Optional getter must give an Option, got " .. type(option), 0)
  end
  if option._tag == "None" then
    return MISSING_EXIT
  end
  return exitSucceed(option.value)
end

--- A function that applies a link's decode getter to the result of the
--- link's `to` (§92.1).
---@param transformation leffect.SchemaTransformation
---@return fun(result: leffect.Effect, options: table): leffect.Effect
local function compileTransformation(transformation)
  local getter = transformation.decode
  local tag, f = getter._tag, getter.transform
  if tag == "Passthrough" then
    return function(result)
      return result
    end
  elseif tag == "Transform" then
    local function apply(value)
      if value == MISSING then
        return MISSING_EXIT
      end
      return exitSucceed(f(value))
    end
    return function(result)
      return flatMapEager(result, apply)
    end
  elseif tag == "TransformOptional" then
    local function apply(value)
      return fromOptionExit(f(toOption(value)))
    end
    return function(result)
      return flatMapEager(result, apply)
    end
  elseif tag == "TransformEffect" then
    return function(result, options)
      return flatMapEager(result, function(value)
        if value == MISSING then
          return MISSING_EXIT
        end
        return checkEffect(f(value, options), "a transformEffect getter")
      end)
    end
  end
  return function(result, options)
    return flatMapEager(result, function(value)
      return flatMapEager(
        checkEffect(f(toOption(value), options), "a transformOptionalEffect getter"),
        fromOptionExit
      )
    end)
  end
end

local compile

--- Runs `start(i)` for i from `first` to `last`. `step(i, exit)` takes each
--- result: nil goes on, an Exit stops (a failure fails, a success ends
--- early). Gives nil when the loop ended without waiting, a failed Exit, or
--- an effect when an item waited (v4's `iterateEager`).
---@param first integer
---@param last integer
---@param start fun(i: integer): leffect.Effect
---@param step fun(i: integer, exit: leffect.Exit): leffect.Exit?
---@return leffect.Effect?
local function iterate(first, last, start, step)
  local loop
  loop = function(from)
    for i = from, last do
      local result = start(i)
      if not isExit(result) then
        return core.flatMap(core.exit(result), function(exit)
          local terminal = step(i, exit)
          if terminal ~= nil then
            return terminal
          end
          return loop(i + 1) or VOID
        end)
      end
      local terminal = step(i, result --[[@as leffect.Exit]])
      if terminal ~= nil then
        if terminal._tag == "Failure" then
          return terminal
        end
        return nil
      end
    end
    return nil
  end
  return loop(first)
end

--- `finish()` after `effect`, as `iterate` gives it.
---@param effect leffect.Effect?
---@param finish fun(): leffect.Effect
---@return leffect.Effect
local function andThen(effect, finish)
  if effect == nil then
    return finish()
  elseif isExit(effect) then
    return effect
  end
  return core.flatMap(effect, finish)
end

--- An effect that runs `effect` the first time, and parses again each time
--- after: the first run's state can't be reused (v4's `first` flag).
---@param effect leffect.Effect
---@param again fun(): leffect.Effect
---@return leffect.Effect
local function once(effect, again)
  if isExit(effect) then
    return effect
  end
  local first = true
  return core.suspend(function()
    if first then
      first = false
      return effect
    end
    return again()
  end)
end

--- Records `issue` in `state` with `errors = "all"`, or gives the failure
--- that ends the parse.
---@return leffect.Exit?
local function report(state, issue)
  if state.options.errors == "all" then
    local issues = state.issues
    if issues == nil then
      state.issues = { issue }
    else
      issues[#issues + 1] = issue
    end
    return nil
  end
  return fail(Composite(state.ast, { issue }, state.input, state.options))
end

--- The failure of the child at `key` (v4's `wrapPropertyKeyIssue`).
---@return leffect.Exit?
local function keyFailure(state, key, exit)
  local cause = exit.cause
  if cause.reasons[1] == nil then
    return exit
  end
  local issue = causeIssue(cause)
  if issue == nil then
    return exitFailCause(mapCause(cause, function(inner)
      return Composite(state.ast, { Pointer({ key }, inner) }, state.input, state.options)
    end))
  end
  return report(state, Pointer({ key }, issue))
end

---@param ast leffect.SchemaAST
---@param test fun(input: any): boolean
local function refinement(ast, test)
  return function(input, options)
    if input == MISSING then
      return MISSING_EXIT
    end
    if test(input) then
      return exitSucceed(input)
    end
    return fail(InvalidType(ast, input, options))
  end
end

--- A field's parser: in `make`, a field with a constructor default gets it
--- when missing (§94.2).
---@param ast leffect.SchemaAST
---@param mode string
local function compileField(ast, mode)
  local parser = compile(ast, mode)
  local context = ast.context
  local default = context ~= nil and context.constructorDefault
  if mode ~= MAKE or not default then
    return parser
  end
  return function(input, options)
    if input ~= MISSING and input ~= nil then
      return parser(input, options)
    end
    local exit = default --[[@as leffect.Exit.Success]]
    if isExit(exit) and exit._tag == "Success" then
      return parser(exit.value, options)
    end
    return flatMapEager(wrapEncoding(ast, input, options, default), function(value)
      return parser(value, options)
    end)
  end
end

-- Node parsers (§90) ------------------------------------------------------------

local function arraysParser(ast, mode)
  local elementCount, restCount = #ast.elements, #ast.rest
  local tailCount = max(0, restCount - 1)
  local elements, rest

  local function entry(threshold, j)
    if j <= elementCount then
      return elements[j]
    elseif j > threshold then
      return rest[j - threshold + 1]
    end
    return rest[1]
  end

  local parse
  parse = function(input, len, options)
    local state = { ast = ast, input = input, options = options, output = {} }
    local threshold = max(elementCount, len - tailCount)
    local last = restCount == 0 and elementCount or max(len, elementCount + tailCount)
    local function start(j)
      local value = MISSING
      if j <= len then
        value = input[j]
      end
      return entry(threshold, j).parser(value, options)
    end
    local function step(j, exit)
      if exit._tag == "Failure" then
        return keyFailure(state, j, exit)
      end
      local value = exit.value
      if value ~= MISSING then
        state.output[j] = value
        return nil
      end
      local e = entry(threshold, j)
      if isOptional(e.ast) then
        return nil
      end
      local context = e.ast.context
      return report(state, Pointer({ j }, MissingKey(context and context.annotations)))
    end
    local function finish()
      if restCount == 0 and len > elementCount then
        for j = elementCount + 1, len do
          local terminal = report(state, Pointer({ j }, UnexpectedKey(ast, input[j], options)))
          if terminal ~= nil then
            return terminal
          end
        end
      end
      if state.issues ~= nil then
        return fail(Composite(ast, state.issues, input, options))
      end
      return exitSucceed(state.output)
    end
    return once(andThen(iterate(1, last, start, step), finish), function()
      return parse(input, len, options)
    end)
  end

  return function(input, options)
    if input == MISSING then
      return MISSING_EXIT
    end
    local len = type(input) == "table" and listLength(input) or nil
    if len == nil then
      return fail(InvalidType(ast, input, options))
    end
    if elements == nil then
      elements, rest = {}, {}
      for i, child in ipairs(ast.elements) do
        elements[i] = { ast = child, parser = compileField(child, mode) }
      end
      for i, child in ipairs(ast.rest) do
        rest[i] = { ast = child, parser = compileField(child, mode) }
      end
    end
    return parse(input, len, options)
  end
end

--- The keys of `input` that an index signature's key schema selects, in
--- sorted order (§90.5).
---@param input table
---@param parameter leffect.SchemaAST
---@param options table
---@return any[]
local function selectKeys(input, parameter, options)
  local keys = sortedKeys(input)
  local selected, seen = {}, {}
  local function matches(p, key)
    local checks = p.checks
    return checks == nil
      or options.disableChecks
      or collectIssues(checks, key, nil, p, options) == nil
  end
  local function go(p)
    local tag = p._tag
    local kind = tag == "String" and "string" or tag == "Number" and "number" or nil
    if kind ~= nil then
      for _, key in ipairs(keys) do
        if not seen[key] and type(key) == kind and matches(p, key) then
          seen[key] = true
          selected[#selected + 1] = key
        end
      end
    elseif tag == "Union" then
      for _, member in ipairs(p.types) do
        go(member)
      end
    end
  end
  go(SchemaAST.toEncoded(parameter))
  table.sort(selected, require("leffect.format").keyLess)
  return selected
end

local function objectsParser(ast, mode)
  local props, indexes
  local propertySignatures, indexSignatures = ast.propertySignatures, ast.indexSignatures
  if propertySignatures[1] == nil and indexSignatures[1] == nil then
    return refinement(ast, function(input)
      return input ~= nil
    end)
  end
  local expected = {}
  for _, ps in ipairs(propertySignatures) do
    expected[ps.name] = true
  end
  local hasProperties = propertySignatures[1] ~= nil

  local parse
  parse = function(input, options)
    local state = { ast = ast, input = input, options = options, out = {} }
    local indexKeys
    if options.onExcessProperty == "error" then
      local covered = expected
      if indexes[1] ~= nil then
        covered = {}
        for key in next, expected do
          covered[key] = true
        end
        indexKeys = {}
        for i, index in ipairs(indexes) do
          indexKeys[i] = selectKeys(input, index.parameter, options)
          for _, key in ipairs(indexKeys[i]) do
            covered[key] = true
          end
        end
      end
      for _, key in ipairs(sortedKeys(input)) do
        if not covered[key] then
          local terminal = report(state, Pointer({ key }, UnexpectedKey(ast, input[key], options)))
          if terminal ~= nil then
            return terminal
          end
        end
      end
    end

    local function startProperty(k)
      local p = props[k]
      local value = input[p.name]
      if value == nil then
        value = MISSING
      end
      return p.parser(value, options)
    end
    local function stepProperty(k, exit)
      local p = props[k]
      if exit._tag == "Failure" then
        return keyFailure(state, p.name, exit)
      end
      local value = exit.value
      if value ~= MISSING then
        state.out[p.name] = value
        return nil
      end
      if isOptional(p.type) then
        return nil
      end
      local context = p.type.context
      return report(state, Pointer({ p.name }, MissingKey(context and context.annotations)))
    end

    local function parseKey(index, key)
      local function afterValue(k2, exit)
        if exit._tag == "Failure" then
          return keyFailure(state, key, exit) or VOID
        end
        local value = exit.value
        if k2 ~= MISSING and value ~= MISSING and k2 ~= nil and k2 == k2 then
          if not (hasProperties and (expected[key] or expected[k2])) then
            state.out[k2] = value
          end
        end
        return VOID
      end
      local function afterKey(exit)
        if exit._tag == "Failure" then
          return keyFailure(state, key, exit) or VOID
        end
        local k2 = exit.value
        local result = index.value(input[key], options)
        if isExit(result) then
          return afterValue(k2, result)
        end
        return core.flatMap(core.exit(result), function(valueExit)
          return afterValue(k2, valueExit)
        end)
      end
      local result = index.key(key, options)
      if isExit(result) then
        return afterKey(result)
      end
      return core.flatMap(core.exit(result), afterKey)
    end

    local function finish()
      if state.issues ~= nil then
        return fail(Composite(ast, state.issues, input, options))
      end
      return exitSucceed(state.out)
    end

    local parseIndexes
    parseIndexes = function(i)
      local index = indexes[i]
      if index == nil then
        return finish()
      end
      local keys = indexKeys and indexKeys[i] or selectKeys(input, index.parameter, options)
      local function loop(j)
        for at = j, #keys do
          local result = parseKey(index, keys[at])
          if not isExit(result) then
            return core.flatMap(result, function()
              return loop(at + 1)
            end)
          elseif result._tag == "Failure" then
            return result
          end
        end
        return parseIndexes(i + 1)
      end
      return loop(1)
    end

    local result = andThen(iterate(1, #props, startProperty, stepProperty), function()
      return parseIndexes(1)
    end)
    return once(result, function()
      return parse(input, options)
    end)
  end

  return function(input, options)
    if input == MISSING then
      return MISSING_EXIT
    end
    if type(input) ~= "table" then
      return fail(InvalidType(ast, input, options))
    end
    local len = listLength(input)
    if len ~= nil and len > 0 then
      return fail(InvalidType(ast, input, options))
    end
    if props == nil then
      props, indexes = {}, {}
      for k, ps in ipairs(propertySignatures) do
        props[k] = { name = ps.name, type = ps.type, parser = compileField(ps.type, mode) }
      end
      for i, is in ipairs(indexSignatures) do
        indexes[i] = {
          parameter = is.parameter,
          key = compile(is.parameter, mode),
          value = compileField(is.type, mode),
        }
      end
    end
    return parse(input, options)
  end
end

--- The failure of a union's one candidate (v4's `failSingleUnionCandidate`).
local function failSingle(ast, cause, input, options)
  local issue = causeIssue(cause)
  if issue == nil then
    return exitFailCause(cause)
  end
  return fail(AnyOf(ast, { issue }, input, options))
end

local function unionParser(ast, mode)
  local isConstructor = mode == MAKE
  local types = ast.types
  local parsers = {}
  local index
  local function parser(i)
    local p = parsers[i]
    if p == nil then
      p = compile(types[i], mode)
      parsers[i] = p
    end
    return p
  end
  local oneOf = ast.mode == "oneOf"

  local parse
  parse = function(input, options, candidates)
    local state = { out = nil, successes = oneOf and {} or nil, issues = nil }
    local function start(k)
      return parser(candidates[k])(input, options)
    end
    local function step(k, exit)
      if exit._tag == "Failure" then
        local issue = causeIssue(exit.cause)
        if issue == nil then
          return exit
        end
        local issues = state.issues
        if issues == nil then
          state.issues = { issue }
        else
          issues[#issues + 1] = issue
        end
        return nil
      end
      local successes = state.successes
      if state.out ~= nil and successes ~= nil then
        successes[#successes + 1] = types[candidates[k]]
        return fail(OneOf(ast, successes, input, options))
      end
      state.out = exit
      if successes ~= nil then
        successes[#successes + 1] = types[candidates[k]]
        return nil
      end
      return VOID
    end
    local result = andThen(iterate(1, #candidates, start, step), function()
      if state.out ~= nil then
        return state.out
      end
      return fail(AnyOf(ast, state.issues or {}, input, options))
    end)
    return once(result, function()
      return parse(input, options, candidates)
    end)
  end

  return function(input, options)
    if input == MISSING then
      return MISSING_EXIT
    end
    index = index or SchemaAST.getCandidateIndex(types)
    local candidates = index(input, isConstructor)
    if candidates[1] == nil then
      return fail(AnyOf(ast, {}, input, options))
    end
    if candidates[2] == nil then
      local result = parser(candidates[1])(input, options)
      if isExit(result) then
        if result._tag == "Success" then
          return result
        end
        return failSingle(ast, result.cause, input, options)
      end
      return core.catchCause(result, function(cause)
        return failSingle(ast, cause, input, options)
      end)
    end
    return parse(input, options, candidates)
  end
end

local function declarationParser(ast)
  local run
  return function(input, options)
    if input == MISSING then
      return MISSING_EXIT
    end
    if run == nil then
      run = ast.run(ast.typeParameters)
    end
    return checkEffect(run(input, ast, options), "a declaration")
  end
end

local function suspendParser(ast, mode)
  local parser
  return function(input, options)
    if parser == nil then
      parser = compile(ast.thunk(), mode)
    end
    return parser(input, options)
  end
end

local function literalParser(ast)
  local literal = ast.literal
  return function(input, options)
    if input == MISSING then
      return MISSING_EXIT
    end
    if input == literal then
      -- 0 keeps the input, so -0 stays -0, as in v4.
      return exitSucceed(literal == 0 and input or literal)
    end
    return fail(InvalidType(ast, input, options))
  end
end

local function isString(input)
  return type(input) == "string"
end

local function isNumber(input)
  return type(input) == "number"
end

local function isBoolean(input)
  return type(input) == "boolean"
end

local function isNil(input)
  return input == nil
end

local function always()
  return true
end

local function never()
  return false
end

--- The parser of a node's own kind, without its links and checks.
local function nodeParser(ast, mode)
  local tag = ast._tag
  if tag == "String" then
    return refinement(ast, isString)
  elseif tag == "Number" then
    return refinement(ast, isNumber)
  elseif tag == "Boolean" then
    return refinement(ast, isBoolean)
  elseif tag == "Null" then
    return refinement(ast, isNil)
  elseif tag == "Unknown" or tag == "Any" then
    return refinement(ast, always)
  elseif tag == "Never" then
    return refinement(ast, never)
  elseif tag == "Void" then
    return function(input)
      if input == MISSING then
        return MISSING_EXIT
      end
      return VOID
    end
  elseif tag == "Literal" then
    return literalParser(ast)
  elseif tag == "Arrays" then
    return arraysParser(ast, mode)
  elseif tag == "Objects" then
    return objectsParser(ast, mode)
  elseif tag == "Union" then
    return unionParser(ast, mode)
  elseif tag == "Declaration" then
    return declarationParser(ast)
  elseif tag == "Suspend" then
    return suspendParser(ast, mode)
  end
  error("Schema: unknown node " .. tostring(tag), 0)
end

-- The parser of §89.2 -------------------------------------------------------------

--- The parser of a node with its links and checks.
local function build(ast, mode)
  local base = nodeParser(ast, mode)
  local checks, links, encodingChecks = ast.checks, ast.encoding, ast.encodingChecks
  if links == nil and checks == nil and encodingChecks == nil then
    return base
  end

  local parseChecks = base
  if checks ~= nil or encodingChecks ~= nil then
    parseChecks = function(input, options)
      local result = base(input, options)
      if options.disableChecks then
        return result
      end
      if encodingChecks ~= nil then
        result = flatMapEager(result, function(output)
          if input ~= MISSING and output ~= MISSING then
            local issues = collectIssues(encodingChecks, input, nil, ast, options)
            if issues ~= nil then
              return fail(Composite(ast, issues, input, options))
            end
          end
          return exitSucceed(output)
        end)
      end
      if checks ~= nil then
        result = flatMapEager(result, function(value)
          if value ~= MISSING then
            local issues = collectIssues(checks, value, nil, ast, options)
            if issues ~= nil then
              return fail(Composite(ast, issues, value, options))
            end
          end
          return exitSucceed(value)
        end)
      end
      return result
    end
  end
  if links == nil then
    return parseChecks
  end

  local n = #links
  local transforms = {}
  for i = 1, n do
    transforms[i] = compileTransformation(links[i].transformation)
  end
  local parsers
  return function(input, options)
    if parsers == nil then
      parsers = {}
      for i = 1, n do
        parsers[i] = compile(links[i].to, mode)
      end
    end
    local result = parsers[n](input, options)
    for i = n, 1, -1 do
      result = transforms[i](result, options)
      if i ~= 1 then
        local nextParser = parsers[i - 1]
        result = flatMapEager(result, function(value)
          return nextParser(value, options)
        end)
      end
    end
    if isExit(result) and result._tag == "Success" then
      return parseChecks(result.value, options)
    end
    return flatMapEager(wrapEncoding(ast, input, options, result), function(value)
      return parseChecks(value, options)
    end)
  end
end

local caches =
  { [DECODE] = setmetatable({}, { __mode = "kv" }), [MAKE] = setmetatable({}, { __mode = "kv" }) }

--- The parser of `ast` in `mode`, made on first use and kept while used.
---@param ast leffect.SchemaAST
---@param mode string
---@return fun(input: any, options: table): leffect.Effect
compile = function(ast, mode)
  local cache = caches[mode]
  local parser = cache[ast]
  if parser == nil then
    parser = build(ast, mode)
    cache[ast] = parser
  end
  return parser
end

--- A function that parses an input with `ast` and fails with an issue,
--- also for a missing result. Unprotected: a Lua error in user code
--- escapes it.
---@param ast leffect.SchemaAST
---@param mode string?
---@return fun(input: any, options: table?): leffect.Effect
local function runner(ast, mode)
  local parser
  local function getValue(value)
    if value == MISSING then
      return fail(InvalidValue(nil))
    end
    return exitSucceed(value)
  end
  return function(input, options)
    parser = parser or compile(ast, mode or DECODE)
    return flatMapEager(parser(input, options or NO_OPTIONS), getValue)
  end
end
SchemaParser.runner = runner

local captureDefect, defectCause = runtime.captureDefect, runtime.defectCause

--- `run(input, options)`, with a Lua error turned into a defect with its
--- traceback (§89.2). The one place where the parse is protected.
---@param run fun(input: any, options: table?): leffect.Effect
---@param input any
---@param options table?
---@return leffect.Effect
local function protect(run, input, options)
  local ok, result = xpcall(run, captureDefect, input, options)
  if ok then
    return result
  end
  return exitFailCause(defectCause(result))
end
SchemaParser.protect = protect

--- `options` merged with `override`, whose fields win.
---@param options table?
---@param override table?
---@return table?
local function mergeOptions(options, override)
  if override == nil then
    return options
  elseif options == nil then
    return override
  end
  local out = {}
  for key, value in next, options do
    out[key] = value
  end
  for key, value in next, override do
    out[key] = value
  end
  return out
end
SchemaParser.mergeOptions = mergeOptions

--- The runner for decoding (`flip` false) or encoding with `ast`: a function
--- of an input and options, giving an effect that fails with an issue.
---@param ast leffect.SchemaAST
---@param options table?
---@return fun(input: any, options: table?): leffect.Effect
function SchemaParser.effectRunner(ast, options)
  local run = runner(ast, DECODE)
  return function(input, override)
    return protect(run, input, mergeOptions(options, override))
  end
end

--- Raises as `Effect.runSync` does: `Cause.squash` of the cause.
---@param cause leffect.Cause
local function raise(cause)
  error(Cause.squash(cause), 0)
end
SchemaParser.raise = raise

--- `Effect.runSyncExit` of the runner's effect.
---@param ast leffect.SchemaAST
---@param options table?
---@return fun(input: any, options: table?): leffect.Exit
function SchemaParser.exitRunner(ast, options)
  local run = SchemaParser.effectRunner(ast, options)
  return function(input, override)
    return Effect.runSyncExit(run(input, override))
  end
end

--- The issue of a failed Exit, or raises for any other cause.
---@param exit leffect.Exit
---@return leffect.SchemaIssue
local function issueOrRaise(exit)
  local issue = causeIssue(exit.cause)
  if issue == nil then
    raise(exit.cause)
  end
  return issue --[[@as leffect.SchemaIssue]]
end
SchemaParser.issueOrRaise = issueOrRaise

--- `some(value)` or `none()` for a schema issue.
---@param ast leffect.SchemaAST
---@param options table?
---@return fun(input: any, options: table?): leffect.Option
function SchemaParser.optionRunner(ast, options)
  local run = SchemaParser.exitRunner(ast, options)
  return function(input, override)
    local exit = run(input, override)
    if exit._tag == "Success" then
      return Option.some(exit.value)
    end
    issueOrRaise(exit)
    return Option.none()
  end
end

--- `Result.succeed(value)` or `Result.fail(issue)`.
---@param ast leffect.SchemaAST
---@param options table?
---@return fun(input: any, options: table?): leffect.Result
function SchemaParser.resultRunner(ast, options)
  local run = SchemaParser.exitRunner(ast, options)
  return function(input, override)
    local exit = run(input, override)
    if exit._tag == "Success" then
      return Result.succeed(exit.value)
    end
    return Result.fail(issueOrRaise(exit))
  end
end

--- A function that tells whether a value is of the type side (§89.5).
---@param ast leffect.SchemaAST
---@return fun(input: any): boolean
function SchemaParser.is(ast)
  local run = runner(SchemaAST.toType(ast), DECODE)
  return function(input)
    local exit = Effect.runSyncExit(protect(run, input, NO_OPTIONS))
    if exit._tag == "Success" then
      return true
    end
    issueOrRaise(exit)
    return false
  end
end

--- The effect of `make`: decodes with the type side in make mode, filling
--- constructor defaults (§89.5).
---@param ast leffect.SchemaAST
---@return fun(input: any, options: table?): leffect.Effect
function SchemaParser.makeEffect(ast)
  local run = runner(SchemaAST.toType(ast), MAKE)
  return function(input, options)
    local parseOptions = options and options.parseOptions
    if options ~= nil and options.disableChecks then
      parseOptions = mergeOptions(parseOptions, { disableChecks = true })
    end
    return protect(run, input, parseOptions)
  end
end

return SchemaParser
