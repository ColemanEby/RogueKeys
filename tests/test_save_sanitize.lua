-- tests/test_save_sanitize.lua
-- PlayerModel.load must reject impossible numbers a hand-edited or damaged
-- save can carry: round 0, half rounds, infinity/NaN, a maxRoundReached below
-- the current round, and negative money/stats. Real love.filesystem only, no
-- stubs, so the scratch file is genuinely written, decoded and cleaned up.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")

local T = {}

-- Writes a scratch save holding exactly `fields`, loads it, and cleans both the
-- primary and backup names up again regardless of whether the assertions pass.
-- The scratch name is a save/ path, never a repository file.
local function loadFields(fields)
    local path = "save/test_save_sanitize" .. ".lua"
    local backup = PlayerModel.backupPathFor(path)

    love.filesystem.remove(path)
    love.filesystem.remove(backup)

    local writeOk, writeErr = love.filesystem.write(path, "return { " .. fields .. " }")
    H.isTrue(writeOk, "failed to write scratch save: " .. tostring(writeErr))

    local ok, result = pcall(PlayerModel.load, path)

    love.filesystem.remove(path)
    love.filesystem.remove(backup)

    if not ok then error(result, 0) end
    return result
end

function T.saveSanitize_round_zero_becomes_round_one()
    local player = loadFields("currentRound = 0")
    H.equal(player.currentRound, 1, "round 0 must be lifted to round 1")
    H.equal(player:getRequiredScore(), 20, "round 1 gate must be 20")
end

function T.saveSanitize_negative_round_becomes_round_one()
    local player = loadFields("currentRound = -1")
    H.equal(player.currentRound, 1, "negative round must be lifted to round 1")
end

function T.saveSanitize_half_round_is_rounded_down()
    local player = loadFields("currentRound = 2.5")
    H.equal(player.currentRound, 2, "half round must floor down to a whole round")
    H.equal(player.maxRoundReached, 2, "maxRoundReached must follow the floored round")
end

function T.saveSanitize_infinite_and_nan_round_become_round_one()
    local inf = loadFields("currentRound = 1/0")
    H.equal(inf.currentRound, 1, "infinite round must be lifted to round 1")

    local nan = loadFields("currentRound = 0/0")
    H.equal(nan.currentRound, 1, "NaN round must be lifted to round 1")

    local nanMax = loadFields("currentRound = 3, maxRoundReached = 0/0")
    H.equal(nanMax.maxRoundReached, 3, "NaN maxRoundReached must fall back to currentRound")
end

function T.saveSanitize_max_round_is_never_below_current_round()
    local player = loadFields("currentRound = 9, maxRoundReached = 2")
    H.equal(player.currentRound, 9, "valid currentRound must be kept")
    H.equal(player.maxRoundReached, 9, "maxRoundReached must never sit below currentRound")
end

function T.saveSanitize_bad_money_becomes_zero()
    H.equal(loadFields("totalMoney = -5").totalMoney, 0, "negative money must become 0")
    H.equal(loadFields("totalMoney = 0/0").totalMoney, 0, "NaN money must become 0")
    H.equal(loadFields("totalMoney = 1/0").totalMoney, 0, "infinite money must become 0")
end

function T.saveSanitize_bad_stats_become_zero()
    local player = loadFields("stats = { bestWPM = -3, totalKeystrokes = 1/0, totalPlayTime = 0/0, totalSessions = 900 }")
    H.equal(player.stats.bestWPM, 0, "negative stat must become 0")
    H.equal(player.stats.totalKeystrokes, 0, "infinite stat must become 0")
    H.equal(player.stats.totalPlayTime, 0, "NaN stat must become 0")
    H.equal(player.stats.totalSessions, 900, "valid stat must come through unchanged")
end

function T.saveSanitize_healthy_values_load_unchanged()
    local player = loadFields("totalMoney = 275, currentRound = 4, maxRoundReached = 6, stats = { bestWPM = 61.5, totalSessions = 12 }")
    H.equal(player.totalMoney, 275, "healthy totalMoney must be untouched")
    H.equal(player.currentRound, 4, "healthy currentRound must be untouched")
    H.equal(player.maxRoundReached, 6, "healthy maxRoundReached must be untouched")
    H.equal(player.stats.bestWPM, 61.5, "healthy stat must be untouched")
    H.equal(player.stats.totalSessions, 12, "healthy stat must be untouched")
end

return T
