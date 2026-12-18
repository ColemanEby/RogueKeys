-- tests/test_config_types.lua
-- Regression tests for the wrong-kind guard in engine/configManager.lua's
-- loadConfig: a saved value whose type differs from the default is ignored
-- (default kept) instead of replacing it, so one bad entry (text where a
-- number belongs) can no longer break whatever reads the config.
--
-- Real love.filesystem, no stubs: each case writes a uniquely-named throwaway
-- config file, loads it over a fresh set of defaults, then always cleans up
-- state and file, following the withTempConfig idea of tests/test_config.lua.

local H = require("tests/helpers")
local ConfigManager = require("engine/configManager")
local Serialize = require("modules/util/serialize")

local T = {}

local counter = 0

-- Writes `saved` to disk as a uniquely-named config, installs defaults
-- { n = 5, s = "a", b = true, t = { x = 1 } } for that name, loads it and
-- returns the merged result. State and file are always removed afterwards,
-- even if loading raises, and the load error is re-raised.
local function loadOverDefault(saved)
    counter = counter + 1
    local name = "_test_cfg_types_" .. counter .. "_" .. tostring(math.random(1, 1e6))
    ConfigManager.defaultConfigs[name] = { n = 5, s = "a", b = true, t = { x = 1 } }

    local ok, loaded = pcall(function()
        local written = love.filesystem.write("config/" .. name .. ".lua", Serialize.encode(saved))
        H.isTrue(written, "test setup: writing the saved config must succeed")
        return ConfigManager:loadConfig(name)
    end)
    local result = ConfigManager.configs[name]

    ConfigManager.configs[name] = nil
    ConfigManager.defaultConfigs[name] = nil
    ConfigManager.dirty[name] = nil
    pcall(function() love.filesystem.remove("config/" .. name .. ".lua") end)

    if not ok then error(loaded, 0) end
    H.equal(loaded, true, "loadConfig should succeed on the file we just wrote")
    return result
end

function T.configTypes_wrong_kind_keeps_the_default()
    local result = loadOverDefault({ n = "lots", s = 3, b = "yes", t = 7, extra = "kept" })

    H.equal(result.n, 5, "a string where a number belongs must not replace the default")
    H.equal(result.s, "a", "a number where a string belongs must not replace the default")
    H.equal(result.b, true, "a string where a boolean belongs must not replace the default")
    H.equal(type(result.t), "table", "a number where a table belongs must not replace the default")
    H.equal(result.t.x, 1)
    H.equal(result.extra, "kept", "a key with no default must pass through unchanged")
end

function T.configTypes_right_kind_still_overrides()
    local result = loadOverDefault({ n = 9, b = false, t = { x = 2 } })

    H.equal(result.n, 9)
    H.equal(result.b, false, "false is a boolean and must still override the default")
    H.equal(result.t.x, 2)
    H.equal(result.s, "a", "a key the save does not mention keeps its default")
end

function T.configTypes_nested_values_are_checked_too()
    local result = loadOverDefault({ t = { x = "bad", y = 4 } })

    H.equal(result.t.x, 1, "a wrong-kind value inside a nested table must keep the default")
    H.equal(result.t.y, 4, "a right-kind value next to a bad sibling must still override")
end

function T.configTypes_table_where_a_number_belongs_keeps_the_default()
    local result = loadOverDefault({ n = { 1, 2 }, s = { "x" } })

    H.equal(result.n, 5, "a table where a number belongs must not replace the default")
    H.equal(result.s, "a", "a table where a string belongs must not replace the default")
end

return T
