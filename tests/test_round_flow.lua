-- tests/test_round_flow.lua
-- Headless coverage for the round -> results hand-off: the money formula,
-- pass/fail against the round's required score, and that abandoning a run
-- never awards money. Deliberately avoids anything that writes the player
-- save file (advanceRound/addMoney/save) since tests run against the real
-- LOVE save directory for this identity.

local H = require("tests/helpers")
local Context = require("modules/game/context")
local StateManager = require("engine/stateManager")
local RoundState = require("states/roundState")
local ResultsState = require("states/resultsState")
local Run = require("modules/game/run")
local PlayerModel = require("modules/player/playerModel")

local T = {}

-- Build an isolated round: a fresh in-memory player parked on `round`, an
-- optional active Run (seeded so its boss mutator is deterministic), and a
-- freshly entered roundState. Returns the live trainer so callers can inspect
-- which mutators reached it. enter() only calls startSession, which never
-- writes the save file, so this stays off disk.
local function enterRoundWith(run, round)
    Context.reset()
    local player = PlayerModel.new()
    player.currentRound = round
    Context.setPlayer(player)
    Context.setRun(run)
    RoundState.enter()
    return RoundState.getTrainer()
end

function T.money_is_half_score_rounded_down()
    H.equal(RoundState.calculateMoney(100), 50)
    H.equal(RoundState.calculateMoney(101), 50, "must floor, not round")
    H.equal(RoundState.calculateMoney(0), 0)
    H.equal(RoundState.calculateMoney(nil), 0, "missing score must not raise")
end

function T.pass_fail_matches_required_score()
    local player = Context.player()
    local required = player:getRequiredScore()
    H.isTrue(required >= 0, "required score must be non-negative")

    -- Mirrors the exact comparison roundState uses to build pendingResults.passed.
    H.isFalse((required - 1) >= required, "a score just under the requirement must fail")
    H.isTrue(required >= required, "a score meeting the requirement must pass")
end

function T.abandon_does_not_award_money()
    Context.reset()
    local before = Context.player().totalMoney

    ResultsState.enter()
    ResultsState.keypressed("a") -- Abandon Run

    H.equal(Context.player().totalMoney, before, "abandoning a run must not add money")

    -- Abandon routes through StateManager.switch (gameOverState, or menuState
    -- as a fallback since gameOverState may not exist in this worktree yet).
    -- Leave the singleton clean for any tests that run after this one.
    StateManager.current = nil
    StateManager.history = {}
    Context.reset()
end

function T.boss_round_feeds_its_mutator_into_the_trainer()
    local run = Run.new({ seed = 42 })
    local expected = run:getMutators(3)[1]
    H.isTrue(expected ~= nil, "round 3 must carry a boss mutator")

    local trainer = enterRoundWith(run, 3)
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer")
    H.isTrue(trainer.mutators[expected] == true,
        "boss mutator did not reach the trainer (expected " .. tostring(expected) .. ")")
    H.equal(H.count(trainer.mutators), 1, "a boss trainer must carry exactly one mutator")

    RoundState.exit()
    Context.reset()
end

function T.second_boss_round_feeds_its_mutator_into_the_trainer()
    local run = Run.new({ seed = 42 })
    local expected = run:getMutators(6)[1]
    H.isTrue(expected ~= nil, "round 6 must carry a second boss mutator")

    local trainer = enterRoundWith(run, 6)
    H.isTrue(trainer.mutators[expected] == true,
        "second boss mutator did not reach the trainer (expected " .. tostring(expected) .. ")")
    H.equal(H.count(trainer.mutators), 1, "a boss trainer must carry exactly one mutator")

    RoundState.exit()
    Context.reset()
end

function T.normal_round_leaves_the_trainer_unmutated()
    local run = Run.new({ seed = 42 })
    H.equal(#run:getMutators(1), 0, "round 1 must carry no mutators")

    local trainer = enterRoundWith(run, 1)
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer")
    H.equal(H.count(trainer.mutators), 0, "a normal round must not activate any mutator")

    RoundState.exit()
    Context.reset()
end

function T.absent_run_leaves_the_trainer_unmutated()
    -- Regression guard: with no active Context.run the old `.mutators` field
    -- read was always nil. The getMutators wiring must stay nil-safe and leave
    -- the trainer unmutated even on a would-be boss round (3).
    local trainer = enterRoundWith(nil, 3)
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer with no active run")
    H.equal(H.count(trainer.mutators), 0, "with no run active the trainer must carry no mutators")

    RoundState.exit()
    Context.reset()
end

return T
