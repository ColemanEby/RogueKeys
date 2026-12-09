-- modules/util/serialize.lua
-- Canonical table <-> save-file encoding, backed by serpent (MIT).
--
-- This replaces the two hand-rolled serializers that used to live in
-- playerModel and configManager. Both of them dropped numeric keys (emitting
-- array values positionally), which silently re-indexed sparse arrays and
-- destroyed match-history ordering, and neither escaped backslashes or
-- newlines in strings.
--
-- Use Serialize.encode/decode for anything written to disk so the two callers
-- can never drift apart again.

local serpent = require("lib/serpent")

local Serialize = {}

-- sparse=true keeps explicit [n]= keys for arrays with holes instead of
-- collapsing them; sortkeys=true makes saves diffable and deterministic.
local ENCODE_OPTS = {
    comment = false,
    sortkeys = true,
    sparse = true,
    indent = "  ",
    nocode = true,
}

-- Serialize a table to a complete, loadable Lua chunk ("return {...}").
function Serialize.encode(value)
    local ok, body = pcall(serpent.block, value, ENCODE_OPTS)
    if not ok then
        return nil, "serialization failed: " .. tostring(body)
    end
    return "return " .. body
end

-- Both current and legacy saves are text. Lua 5.1 ignores the mode argument
-- to loadstring, so reject the binary signature before invoking the loader.
function Serialize.decodeInEnvironment(chunk, env)
    if type(chunk) ~= "string" or chunk == "" then
        return nil, "empty chunk"
    end
    if chunk:byte(1) == 27 then
        return nil, "binary save chunks are not supported"
    end

    local fn, err
    if setfenv then
        fn, err = loadstring(chunk, "=save", "t")
        if fn then setfenv(fn, env) end
    else
        fn, err = load(chunk, "=save", "t", env)
    end
    if not fn then
        return nil, "parse error: " .. tostring(err)
    end

    local ok, value = pcall(fn)
    if not ok then
        return nil, "execution error: " .. tostring(value)
    end
    if type(value) ~= "table" then
        return nil, "chunk did not return a table"
    end

    return value
end

-- Decode current saves in an empty environment.
function Serialize.decode(chunk)
    return Serialize.decodeInEnvironment(chunk, {})
end

return Serialize
