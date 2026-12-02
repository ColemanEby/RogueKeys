-- tests/test_gate_parity.lua
-- The score gate shown to the player (PlayerModel:getRequiredScore, read by
-- roundState, the results screens and the game-over gate) must be the same
-- number the run enforces. Run:getRequiredScore (modules/game/run.lua) adds a
-- per-endless-tier multiplier on top of the shared base curve; the model used
-- to recompute only the legacy curve, so at endless tier 2 every consumer saw
-- a gate 25% lower than the one actually being enforced.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")
local Context = require("modules/game/context")
local ConfigManager = require("engine/configManager")
local Run = require("modules/game/run")

local T = {}

local BASE = 20
local SCALE = 1.2
local TIER2_MULTIPLIER = 1.25

-- floor(base * round^scale), the shared curve; tier 2 multiplies before the
-- floor, exactly like Run:getRequiredScore does.
local function legacyGate(round)
    return math.floor(BASE * (round ^ SCALE))
end

local function tierGate(round, tier)
    return math.floor(BASE * (round ^ SCALE) * (1 + (tier - 1) * 0.25))
end

local savedConfig = {}

function T.setup()
    savedConfig.base = ConfigManager:get("progression.baseRequiredScore", BASE)
    savedConfig.scale = ConfigManager:get("progression.roundDifficultyScale", SCALE)
    ConfigManager:set("progression.baseRequiredScore", BASE)
    ConfigManager:set("progression.roundDifficultyScale", SCALE)
    Context.clearRun()
end

function T.teardown()
    ConfigManager:set("progression.baseRequiredScore", savedConfig.base)
    ConfigManager:set("progression.roundDifficultyScale", savedConfig.scale)
    Context.clearRun()
end

local function scratchPath(name)
    return "save/test_gate_parity_" .. name .. ".lua"
end

local function cleanup(path)
    love.filesystem.remove(path)
    love.filesystem.remove(PlayerModel.backupPathFor(path))
end

local function withScratchPlayer(name, fn)
    local path = scratchPath(name)
    cleanup(path)
    local player = PlayerModel.new()
    player.savePath = path
    local ok, err = pcall(fn, player)
    cleanup(path)
    if not ok then error(err, 0) end
end

function T.no_active_run_falls_back_to_legacy_curve()
    withScratchPlayer("no_run", function(player)
        Context.clearRun()
        player.currentRound = 3
        H.equal(player:getRequiredScore(), legacyGate(3), "no-run gate must be the legacy curve")
        H.equal(player:getRequiredScore(), 74, "legacy curve at round 3 with default config is 74")
    end)
end

function T.tier_one_run_agrees_with_legacy_curve()
    withScratchPlayer("tier1", function(player)
        Context.setRun(Run.new({ rounds = 8, tier = 1 }))
        player.currentRound = 3

        local runGate = Context.run:getRequiredScore(3)
        H.equal(runGate, legacyGate(3), "tier-1 run gate must equal the legacy curve")
        H.equal(player:getRequiredScore(), runGate, "model must defer to the run at tier 1")
    end)
end

function T.tier_two_gate_matches_the_run_multiplier()
    withScratchPlayer("tier2", function(player)
        Context.setRun(Run.new({ rounds = 8, tier = 2 }))
        player.currentRound = 3

        local runGate = Context.run:getRequiredScore(3)
        H.equal(runGate, tierGate(3, 2), "run gate must apply the tier multiplier")
        H.equal(runGate, 93, "tier-2 gate at round 3 with default config is 93")
        H.equal(player:getRequiredScore(), runGate, "model must defer to the run at tier 2")
        H.notEqual(player:getRequiredScore(), legacyGate(3),
            "tier-2 gate must not collapse back to the legacy curve")
    end)
end

function T.bare_table_run_falls_back_to_legacy_curve()
    withScratchPlayer("bare_run", function(player)
        player.currentRound = 3

        Context.run = {}
        H.equal(player:getRequiredScore(), legacyGate(3),
            "a run without getRequiredScore must not break the model")

        Context.run = { getRequiredScore = "not a function" }
        H.equal(player:getRequiredScore(), legacyGate(3),
            "a run with a non-function getRequiredScore must fall back too")
    end)
end

function T.advance_round_uses_the_run_gate_at_tier_two()
    withScratchPlayer("advance", function(player)
        Context.setRun(Run.new({ rounds = 8, tier = 2 }))
        player.currentRound = 3

        H.isFalse(player:advanceRound(92), "92 must not clear the tier-2 gate of 93")
        H.equal(player.currentRound, 3, "failed advance must not move the round")

        H.isTrue(player:advanceRound(93), "93 must clear the tier-2 gate")
        H.equal(player.currentRound, 4, "successful advance must move the round")
    end)
end

return T
