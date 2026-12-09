-- tests/test_difficulty_curve.lua
-- Pins the difficulty ladder and its score gates, which every run depends on
-- but which no prior test named: which rounds read as easy/medium/hard
-- (PlayerModel:getCurrentDifficulty), the exact score each round demands
-- (PlayerModel:getRequiredScore and Run:getRequiredScore, the same curve), and
-- the round-advance gate (PlayerModel:advanceRound). Expected values are read
-- straight from the running code, so the literals below are the reference.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")
local ConfigManager = require("engine/configManager")
local Run = require("modules/game/run")

local T = {}

-- Required score for rounds 1..10 = floor(base * round^scale) with the default
-- base 20 / scale 1.2, as produced by the running code.
local SCORES = { 20, 45, 74, 105, 137, 171, 206, 242, 279, 316 }

-- Difficulty band for rounds 1..10: easy while round < 3, medium while < 7,
-- otherwise hard.
local LEVELS = { "easy", "easy", "medium", "medium", "medium", "medium", "hard", "hard", "hard", "hard" }

-- A fresh player whose save() is stubbed, so advanceRound's disk write never
-- touches the shared LOVE save directory during the test.
local function newPlayer()
    local p = PlayerModel.new()
    p.save = function() return true end
    return p
end

function T.difficultyCurve_defaults_the_numbers_depend_on()
    H.equal(ConfigManager:get("progression.baseRequiredScore"), 20, "baseRequiredScore default")
    H.equal(ConfigManager:get("progression.roundDifficultyScale"), 1.2, "roundDifficultyScale default")
    H.equal(ConfigManager:getDifficulty("easy").timeLimit, 60, "easy timeLimit")
    H.equal(ConfigManager:getDifficulty("medium").timeLimit, 45, "medium timeLimit")
    H.equal(ConfigManager:getDifficulty("hard").timeLimit, 30, "hard timeLimit")
end

function T.difficultyCurve_difficulty_for_rounds_1_to_10()
    local p = newPlayer()
    for r = 1, 10 do
        p.currentRound = r
        H.equal(p:getCurrentDifficulty(), LEVELS[r], "difficulty band at round " .. r)
    end
end

function T.difficultyCurve_required_score_for_rounds_1_to_10()
    local p = newPlayer()
    for r = 1, 10 do
        p.currentRound = r
        H.equal(p:getRequiredScore(), SCORES[r], "required score at round " .. r)
    end
end

function T.difficultyCurve_round_advances_exactly_at_the_gate()
    local p = newPlayer()
    p.currentRound = 3

    H.equal(p:advanceRound(73), false, "73 is below the round-3 gate of 74")
    H.equal(p.currentRound, 3, "advanceRound(73) must not advance the round")

    H.equal(p:advanceRound(74), true, "74 meets the round-3 gate")
    H.equal(p.currentRound, 4, "advanceRound(74) must advance to round 4")
    H.equal(p.maxRoundReached, 4, "maxRoundReached must rise to 4")
end

function T.difficultyCurve_bad_scores_never_advance()
    local p = newPlayer()

    H.equal(p:advanceRound(nil), false, "advanceRound(nil) must return false")
    H.equal(p:advanceRound("74"), false, 'advanceRound("74") must return false')
    H.equal(p.currentRound, 1, "a bad score must leave a fresh player on round 1")
end

function T.difficultyCurve_run_uses_the_same_numbers()
    local run = Run.new()
    for r = 1, 10 do
        H.equal(run:getRequiredScore(r), SCORES[r], "Run required score at round " .. r)
    end
end

return T
