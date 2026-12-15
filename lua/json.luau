--!strict
-- JSON encode/decode, for save files (`storage.set("save", Json.encode(state))`)
-- and data files (`Json.decode(engine.read("levels/1.json"))`).
--
--   Json.encode(value, pretty?) -> string   -- errors on NaN/inf, cycles, functions, mixed keys
--   Json.decode(text) -> value              -- errors with the position of the problem
--
-- Empty tables encode as `[]`. Objects are written with sorted keys, so output
-- is deterministic (diff-able saves).

local Json = {}

local MAX_DEPTH = 200

local ESCAPES: { [string]: string } = {
	['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function escape_string(s: string): string
	return '"' .. string.gsub(s, '[%c"\\]', function(c: string): string
		return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
	end) .. '"'
end

local function encode_number(n: number): string
	if n ~= n or n == math.huge or n == -math.huge then
		error("json: cannot encode NaN or infinity", 0)
	end
	local s = string.format("%.15g", n)
	if tonumber(s) ~= n then
		s = string.format("%.17g", n)
	end
	return s
end

local function is_array(t: { [any]: any }): (boolean, number)
	local n = #t
	local count = 0
	for k in t do
		if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then
			return false, 0
		end
		count += 1
	end
	return count == n, n
end

local encode_value

local function encode_table(t: { [any]: any }, pretty: boolean, indent: string, depth: number, seen: { [any]: boolean }): string
	if seen[t] then
		error("json: cannot encode a table that contains itself", 0)
	end
	if depth > MAX_DEPTH then
		error("json: nesting too deep", 0)
	end
	seen[t] = true
	local inner = indent .. "  "
	local parts = {}
	local array, n = is_array(t)
	local open, close
	if array then
		open, close = "[", "]"
		for i = 1, n do
			parts[i] = encode_value(t[i], pretty, inner, depth + 1, seen)
		end
	else
		open, close = "{", "}"
		local keys = {}
		for k in t do
			if type(k) ~= "string" then
				error("json: object keys must be strings (got " .. type(k) .. ")", 0)
			end
			keys[#keys + 1] = k
		end
		table.sort(keys)
		for i, k in keys do
			local v = encode_value(t[k], pretty, inner, depth + 1, seen)
			parts[i] = escape_string(k) .. (if pretty then ": " else ":") .. v
		end
	end
	seen[t] = nil
	if #parts == 0 then
		return "[]"
	end
	if pretty then
		return open .. "\n" .. inner .. table.concat(parts, ",\n" .. inner) .. "\n" .. indent .. close
	end
	return open .. table.concat(parts, ",") .. close
end

function encode_value(v: any, pretty: boolean, indent: string, depth: number, seen: { [any]: boolean }): string
	local t = type(v)
	if v == nil then
		return "null"
	elseif t == "boolean" then
		return if v then "true" else "false"
	elseif t == "number" then
		return encode_number(v)
	elseif t == "string" then
		return escape_string(v)
	elseif t == "table" then
		return encode_table(v, pretty, indent, depth, seen)
	end
	error("json: cannot encode a " .. t, 0)
end

function Json.encode(value: any, pretty: boolean?): string
	return encode_value(value, pretty == true, "", 0, {})
end

-- ---- decode -------------------------------------------------------------

local function fail(msg: string, pos: number): never
	error(string.format("json: %s at position %d", msg, pos), 0)
end

local function skip_ws(s: string, i: number): number
	local _, e = string.find(s, "^[ \n\r\t]*", i)
	return (e or i - 1) + 1
end

local decode_value

local function decode_string(s: string, i: number): (string, number)
	-- `i` points just after the opening quote.
	local out = {}
	local start = i
	while true do
		local j = string.find(s, '["\\%c]', i)
		if not j then
			fail("unterminated string", start - 1)
		end
		local c = string.sub(s, j, j)
		if j > i then
			out[#out + 1] = string.sub(s, i, j - 1)
		end
		if c == '"' then
			return table.concat(out), j + 1
		elseif c == "\\" then
			local e = string.sub(s, j + 1, j + 1)
			local simple = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
			if simple[e] then
				out[#out + 1] = simple[e]
				i = j + 2
			elseif e == "u" then
				local hex = string.match(s, "^%x%x%x%x", j + 2)
				if not hex then
					fail("bad \\u escape", j)
				end
				local code = tonumber(hex, 16) :: number
				i = j + 6
				if code >= 0xD800 and code <= 0xDBFF then
					local lo = string.match(s, "^\\u(%x%x%x%x)", i)
					local low = if lo then tonumber(lo, 16) else nil
					if not low or low < 0xDC00 or low > 0xDFFF then
						fail("unpaired surrogate", j)
					end
					code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
					i += 6
				elseif code >= 0xDC00 and code <= 0xDFFF then
					fail("unpaired surrogate", j)
				end
				out[#out + 1] = utf8.char(code)
			else
				fail("bad escape", j)
			end
		else
			fail("control character in string", j)
		end
	end
end

local function decode_array(s: string, i: number, depth: number): ({ any }, number)
	local arr = {}
	i = skip_ws(s, i)
	if string.sub(s, i, i) == "]" then
		return arr, i + 1
	end
	while true do
		local v
		v, i = decode_value(s, i, depth + 1)
		arr[#arr + 1] = v
		i = skip_ws(s, i)
		local c = string.sub(s, i, i)
		if c == "]" then
			return arr, i + 1
		elseif c ~= "," then
			fail("expected ',' or ']'", i)
		end
		i += 1
	end
end

local function decode_object(s: string, i: number, depth: number): ({ [string]: any }, number)
	local obj = {}
	i = skip_ws(s, i)
	if string.sub(s, i, i) == "}" then
		return obj, i + 1
	end
	while true do
		i = skip_ws(s, i)
		if string.sub(s, i, i) ~= '"' then
			fail("expected a string key", i)
		end
		local key
		key, i = decode_string(s, i + 1)
		i = skip_ws(s, i)
		if string.sub(s, i, i) ~= ":" then
			fail("expected ':'", i)
		end
		local v
		v, i = decode_value(s, i + 1, depth + 1)
		obj[key] = v
		i = skip_ws(s, i)
		local c = string.sub(s, i, i)
		if c == "}" then
			return obj, i + 1
		elseif c ~= "," then
			fail("expected ',' or '}'", i)
		end
		i += 1
	end
end

function decode_value(s: string, i: number, depth: number): (any, number)
	if depth > MAX_DEPTH then
		fail("nesting too deep", i)
	end
	i = skip_ws(s, i)
	local c = string.sub(s, i, i)
	if c == "{" then
		return decode_object(s, i + 1, depth)
	elseif c == "[" then
		return decode_array(s, i + 1, depth)
	elseif c == '"' then
		return decode_string(s, i + 1)
	elseif c == "t" and string.sub(s, i, i + 3) == "true" then
		return true, i + 4
	elseif c == "f" and string.sub(s, i, i + 4) == "false" then
		return false, i + 5
	elseif c == "n" and string.sub(s, i, i + 3) == "null" then
		return nil, i + 4
	end
	local num = string.match(s, "^-?%d+%.?%d*[eE]?[+-]?%d*", i)
	if num and num ~= "" and string.match(num, "^-?%d") then
		local n = tonumber(num)
		if n == nil then
			fail("malformed number", i)
		end
		return n, i + #num
	end
	fail(if c == "" then "unexpected end of input" else "unexpected character '" .. c .. "'", i)
end

function Json.decode(text: string): any
	assert(type(text) == "string", "json.decode expects a string")
	local v, i = decode_value(text, 1, 0)
	i = skip_ws(text, i)
	if i <= #text then
		fail("trailing characters", i)
	end
	return v
end

return Json
