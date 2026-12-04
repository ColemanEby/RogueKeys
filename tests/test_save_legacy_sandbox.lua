-- tests/test_save_legacy_sandbox.lua
-- A save file that fails Serialize.decode is run as a full Lua chunk, and that
-- chunk used to see the whole game: every global, the operating system, and
-- the real math/string tables it was free to scribble on. These cases pin the
-- whitelist environment the legacy fallback now runs the chunk in.
--
-- love.filesystem's save directory is the real LOVE save dir for the
-- "RogueKeys-test" identity, so everything here works on one scratch file that
-- is removed again on every path through the helper.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")

local T = {}

local SAVE_DIR = "save/"
local SCRATCH_NAME = "test_save_legacy_sandbox"
local PROBE_GLOBAL = "LEGACY_SANDBOX_PROBE"

local FRESH_MONEY = 50
local FRESH_ROUND = 1

-- Runs `content` past PlayerModel.load as if it were the whole contents of the
-- scratch save, and reports the resulting player plus whether the real
-- math.floor survived the chunk. math.floor is always put back and both the
-- scratch file and its backup are always removed, even when the load raises.
local function loadContent(content)
    local realFloor = math.floor
    local path = SAVE_DIR .. SCRATCH_NAME .. ".lua"
    local backupPath = PlayerModel.backupPathFor(path)

    love.filesystem.remove(path)
    love.filesystem.remove(backupPath)
    love.filesystem.write(path, content)

    local ok, result = pcall(PlayerModel.load, path)
    local floorIntact = (math.floor == realFloor)
    math.floor = realFloor

    love.filesystem.remove(path)
    love.filesystem.remove(backupPath)

    if not ok then error(result, 0) end
    return result, floorIntact
end

-- Clears the probe global before the body and again afterward, including when
-- an assertion fails, so a failing case cannot leak it into the rest of the
-- suite.
local function withProbeGlobalCleared(body)
    rawset(_G, PROBE_GLOBAL, nil)
    local ok, err = pcall(body)
    rawset(_G, PROBE_GLOBAL, nil)
    if not ok then error(err, 0) end
end

function T.legacySandbox_old_save_cannot_set_a_game_global()
    withProbeGlobalCleared(function()
        local player = loadContent("LEGACY_SANDBOX_PROBE = true\n" ..
            "return { totalMoney = tonumber(tostring(275)), currentRound = 4 }")

        H.isTrue(rawget(_G, PROBE_GLOBAL) == nil,
            "the legacy chunk assigned a global straight into the running game")
        H.equal(player.totalMoney, 275, "legacy totalMoney lost")
        H.equal(player.currentRound, 4, "legacy currentRound lost")
    end)
end

function T.legacySandbox_old_save_cannot_reach_the_operating_system()
    local player = H.succeeds(function()
        return loadContent("return { totalMoney = os.time(), currentRound = 4 }")
    end, "a legacy chunk that reaches os must not throw out of PlayerModel.load")

    H.equal(player.totalMoney, FRESH_MONEY,
        "os is outside the whitelist, so the save must fall back to a fresh player")
    H.equal(player.currentRound, FRESH_ROUND,
        "os is outside the whitelist, so the save must fall back to a fresh player")
end

-- GUARD: math and string are inside the whitelist, because a real old save may
-- well have used them. This must keep working.
function T.legacySandbox_old_save_may_use_math_and_string()
    local player = loadContent("return { totalMoney = math.floor(275.9), currentRound = string.len('abcd') }")

    H.equal(player.totalMoney, 275, "math.floor must stay available to a legacy save")
    H.equal(player.currentRound, 4, "string.len must stay available to a legacy save")
end

function T.legacySandbox_old_save_cannot_damage_the_real_math_library()
    local player, floorIntact = loadContent("math.floor = nil\nreturn { totalMoney = tonumber('5') }")

    H.isTrue(floorIntact, "the legacy chunk replaced math.floor on the real math table")
    H.equal(player.totalMoney, 5, "a chunk that clears math.floor must still load its money")
end

return T
