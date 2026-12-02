--- Internal: the text of a value inside an Option or a Result
--- (specifications/66-option.md §66.4, decision 103). It prints the same text
--- on both runtimes, in the style of v4's `format`: `"a"`, `[1,2]`,
--- `{"a":1}`. Not exported from `leffect`.

local getmetatable, ipairs, pairs, rawget, tonumber, tostring, type =
  getmetatable, ipairs, pairs, rawget, tonumber, tostring, type
local floor, huge = math.floor, math.huge
local format, byte, gsub = string.format, string.byte, string.gsub
local concat, sort = table.concat, table.sort

local TWO_53 = 9007199254740992

local function formatNumber(n)
  if n ~= n then
    return "NaN"
  elseif n == huge then
    return "Infinity"
  elseif n == -huge then
    return "-Infinity"
  elseif n == floor(n) and n < TWO_53 and n > -TWO_53 then
    if n == 0 then
      return "0"
    end
    return format("%.0f", n)
  end
  for _, spec in ipairs({ "%.15g", "%.16g" }) do
    local s = format(spec, n)
    if tonumber(s) == n then
      return s
    end
  end
  return format("%.17g", n)
end

local ESCAPES = {
  ['"'] = '\\"',
  ["\\"] = "\\\\",
  ["\b"] = "\\b",
  ["\f"] = "\\f",
  ["\n"] = "\\n",
  ["\r"] = "\\r",
  ["\t"] = "\\t",
}

local function escape(c)
  return ESCAPES[c] or format("\\u%04x", byte(c))
end

local function formatString(s)
  return '"' .. gsub(s, '[%c"\\]', escape) .. '"'
end

--- The number of keys of `t`, and whether they are exactly `1..count`, with
--- an optional field `n` equal to the count, as `table.pack` makes.
local function listLength(t)
  local count, hasN = 0, false
  for k in pairs(t) do
    if k == "n" then
      hasN = true
    elseif type(k) ~= "number" then
      return nil
    else
      count = count + 1
    end
  end
  for i = 1, count do
    if rawget(t, i) == nil then
      return nil
    end
  end
  if hasN and rawget(t, "n") ~= count then
    return nil
  end
  return count
end

local KEY_RANK = { string = 1, number = 2 }

local function keyLess(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then
    return (KEY_RANK[ta] or 3) < (KEY_RANK[tb] or 3)
  end
  if ta == "string" or ta == "number" then
    return a < b
  end
  return tostring(a) < tostring(b)
end

local formatValue

local function formatTable(t, seen)
  local mt = getmetatable(t)
  if type(mt) == "table" and rawget(mt, "__tostring") ~= nil then
    return tostring(t)
  end
  if seen[t] then
    return "[Circular]"
  end
  seen[t] = true
  local out
  local n = listLength(t)
  if n then
    local parts = {}
    for i = 1, n do
      parts[i] = formatValue(t[i], seen)
    end
    out = "[" .. concat(parts, ",") .. "]"
  else
    local keys = {}
    for k in pairs(t) do
      keys[#keys + 1] = k
    end
    sort(keys, keyLess)
    local parts = {}
    for i, k in ipairs(keys) do
      local key = type(k) == "string" and formatString(k) or "[" .. formatValue(k, seen) .. "]"
      parts[i] = key .. ":" .. formatValue(t[k], seen)
    end
    out = "{" .. concat(parts, ",") .. "}"
  end
  seen[t] = nil
  return out
end

formatValue = function(value, seen)
  local kind = type(value)
  if kind == "nil" then
    return "nil"
  elseif kind == "boolean" then
    return value and "true" or "false"
  elseif kind == "number" then
    return formatNumber(value)
  elseif kind == "string" then
    return formatString(value)
  elseif kind == "table" then
    return formatTable(value, seen)
  end
  return "[" .. kind .. "]"
end

--- The text of `value`, as §66.4 describes.
---@param value any
---@return string
local function formatAny(value)
  return formatValue(value, {})
end

return { format = formatAny, number = formatNumber, string = formatString }
