-- tests/test_results_victory.lua
-- When the active Run reports isComplete(), a passed round is the end of the
-- run: the results screen must route "Continue" to victoryState (handing the
-- finished round's info back through pendingResults) instead of advancing the
-- player round forever through roundState.

local H = require("tests/helpers")
local Context = require("modules/game/context")
local Run = require("modules/game/run")

local T = {}

local switchCalls = {}
local ResultsState

local function completedRun()
    local run = Run.new({ rounds = 8, tier = 1, seed = 100 })
    for round = 1, 8 do
        run:submitScore(run:getRequiredScore(round))
    end
    return run
end

local function passingStats()
    return { wpm = 90, accuracy = 98, longestStreak = 40, keystrokes = 300, mistakes = 4, score = 1500 }
end

local function stubPlayer(round)
    return {
        currentRound = round,
        advances = 0,
        advanceRound = function(self)
            self.advances = self.advances + 1
            self.currentRound = self.currentRound + 1
            return true
        end,
    }
end

-- Enter the results screen with a fresh results payload for one case.
local function enterResults(run, player, pending)
    Context.setPlayer(player)
    Context.setRun(run)
    Context.setPendingResults(pending)
    ResultsState.enter()
end

local function passedPending()
    return {
        stats = passingStats(),
        moneyEarned = 120,
        requiredScore = 1000,
        passed = true,
        round = 8,
    }
end

local function failedPending()
    return {
        stats = passingStats(),
        moneyEarned = 60,
        requiredScore = 1000,
        passed = false,
        round = 8,
    }
end

-- The results screen builds its button list internally; getButtons() is the
-- file's existing getter-style seam (same shape as getMoneyShown).
local function abandonButtonPresent()
    for _, button in ipairs(ResultsState.getButtons()) do
        if button.key == "a" then return true end
    end
    return false
end

-- test_state_manager.lua drops engine/stateManager from package.loaded, so
-- requiring it here could hand back a different table than the one
-- resultsState captured at load time. Reload both together so the spy below
-- sits on the exact instance resultsState calls.
function T.setup()
    Context.reset()
    switchCalls = {}
    package.loaded["engine/stateManager"] = nil
    package.loaded["states/resultsState"] = nil
    local StateManager = require("engine/stateManager")
    ResultsState = require("states/resultsState")
    StateManager.switch = function(name, params)
        switchCalls[#switchCalls + 1] = { name = name, params = params }
    end
end

function T.teardown()
    package.loaded["engine/stateManager"] = nil
    package.loaded["states/resultsState"] = nil
    Context.reset()
end

function T.passed_round_with_complete_run_routes_to_victory()
    local run = completedRun()
    H.isTrue(run:isComplete())
    enterResults(run, stubPlayer(8), passedPending())

    ResultsState.keypressed("n")

    H.equal(#switchCalls, 1)
    H.equal(switchCalls[1].name, "victoryState")
end

function T.victory_handoff_publishes_round_stats_and_score()
    enterResults(completedRun(), stubPlayer(8), passedPending())
    H.equal(Context.peekPendingResults(), nil, "enter() must consume the slot")

    ResultsState.keypressed("n")

    local handed = Context.peekPendingResults()
    H.notEqual(handed, nil, "victoryState.enter() reads round info from pendingResults")
    H.equal(handed.round, 8)
    H.equal(handed.score, 1500, "score field must mirror stats.score for victoryState")
    H.equal(handed.stats.score, 1500)
    H.equal(handed.stats.wpm, 90)
end

function T.passed_round_with_complete_run_does_not_advance_player_round()
    local player = stubPlayer(8)
    enterResults(completedRun(), player, passedPending())

    ResultsState.keypressed("n")

    H.equal(player.advances, 0, "run-complete routing must not call advanceRound")
    H.equal(player.currentRound, 8, "the finished round number must be preserved")
end

function T.incomplete_run_passed_round_keeps_next_round()
    local run = Run.new({ rounds = 8, tier = 1, seed = 100 })
    run:submitScore(run:getRequiredScore(1))
    H.isFalse(run:isComplete())
    local player = stubPlayer(1)
    enterResults(run, player, {
        stats = passingStats(),
        moneyEarned = 120,
        requiredScore = 1000,
        passed = true,
        round = 1,
    })

    ResultsState.keypressed("n")

    H.equal(#switchCalls, 1)
    H.equal(switchCalls[1].name, "roundState")
    H.equal(player.advances, 1)
    H.equal(player.currentRound, 2)
end

function T.passed_round_without_a_run_keeps_next_round()
    local player = stubPlayer(3)
    enterResults(nil, player, {
        stats = passingStats(),
        moneyEarned = 120,
        requiredScore = 1000,
        passed = true,
        round = 3,
    })

    ResultsState.keypressed("n")

    H.equal(#switchCalls, 1)
    H.equal(switchCalls[1].name, "roundState")
    H.equal(player.advances, 1)
end

-- A legacy plain-table run has no isComplete method; it must fall back to the
-- endless next-round flow rather than erroring or ending the run.
function T.passed_round_with_legacy_table_run_keeps_next_round()
    local player = stubPlayer(2)
    enterResults({ tier = 1, seed = 42 }, player, {
        stats = passingStats(),
        moneyEarned = 120,
        requiredScore = 1000,
        passed = true,
        round = 2,
    })

    ResultsState.keypressed("n")

    H.equal(#switchCalls, 1)
    H.equal(switchCalls[1].name, "roundState")
    H.equal(player.advances, 1)
end

function T.failed_round_continues_to_game_over_even_with_complete_run()
    local player = stubPlayer(8)
    enterResults(completedRun(), player, {
        stats = passingStats(),
        moneyEarned = 60,
        requiredScore = 1000,
        passed = false,
        round = 8,
    })

    ResultsState.keypressed("n")

    H.equal(#switchCalls, 1)
    H.equal(switchCalls[1].name, "gameOverState")
    H.equal(player.advances, 0)
end

function T.shop_button_unchanged_with_complete_run()
    enterResults(completedRun(), stubPlayer(8), passedPending())

    ResultsState.keypressed("s")

    H.equal(#switchCalls, 1)
    H.equal(switchCalls[1].name, "shopState")
    H.deepEqual(switchCalls[1].params, { returnTo = "resultsState" })
end

function T.abandon_button_absent_when_run_complete_passed()
    enterResults(completedRun(), stubPlayer(8), passedPending())

    H.isFalse(abandonButtonPresent(), "a won screen must not offer Abandon Run")
end

function T.abandon_button_present_when_run_incomplete_passed()
    local run = Run.new({ rounds = 8, tier = 1, seed = 100 })
    run:submitScore(run:getRequiredScore(1))
    H.isFalse(run:isComplete())
    enterResults(run, stubPlayer(1), {
        stats = passingStats(),
        moneyEarned = 120,
        requiredScore = 1000,
        passed = true,
        round = 1,
    })

    H.isTrue(abandonButtonPresent(), "an unfinished run must still offer Abandon Run")
end

function T.abandon_button_present_without_run()
    enterResults(nil, stubPlayer(3), {
        stats = passingStats(),
        moneyEarned = 120,
        requiredScore = 1000,
        passed = true,
        round = 3,
    })

    H.isTrue(abandonButtonPresent(), "no Run on Context must keep Abandon Run")
end

function T.abandon_button_present_when_round_failed()
    enterResults(completedRun(), stubPlayer(8), failedPending())

    H.isTrue(abandonButtonPresent(), "a failed round must keep Abandon Run")
end

function T.money_counter_animation_still_completes_at_total()
    enterResults(completedRun(), stubPlayer(8), passedPending())
    H.equal(ResultsState.getMoneyShown(), 0, "enter() restarts the count-up")

    ResultsState.update(0.3)
    local mid = ResultsState.getMoneyShown()
    H.isTrue(mid > 0 and mid < 120, "counter must be mid-animation at half duration")

    ResultsState.update(0.5)
    H.equal(ResultsState.getMoneyShown(), 120)
    ResultsState.update(1.0)
    H.equal(ResultsState.getMoneyShown(), 120, "counter must not overshoot moneyEarned")
end

return T
