-- tests/test_gameover_retry.lua
-- T3: the Retry button on states/gameOverState.lua must start a fresh Run
-- (Context.setRun(Run.new())) so run-scoped features -- mutators offered on
-- boss rounds, tier-scaled score targets -- activate after a game over
-- instead of leaving Context.run nil until some later state happened to
-- create one.

local H = require("tests/helpers")
local Context = require("modules/game/context")
local StateManager = require("engine/stateManager")
local GameOverState = require("states/gameOverState")

local runOk, Run = pcall(require, "modules/game/run")

local T = {}

-- In-memory stub so Retry's resetProgress() does not touch the real save
-- file (same convention as the other state tests).
local function stubPlayer()
    return {
        currentRound = 7,
        maxRoundReached = 7,
        keyboard = { upgrades = {} },
        resetProgress = function(self)
            self.currentRound = 1
            return self.currentRound
        end,
    }
end

local function cleanup()
    GameOverState.exit()
    StateManager.transitioning = false
    StateManager.transitionTimer = 0
    StateManager.onTransitionComplete = nil
    StateManager.current = nil
    StateManager.history = {}
    Context.reset()
end

function T.retry_creates_fresh_run()
    Context.reset()
    Context.setPlayer(stubPlayer())

    GameOverState.enter({ reason = "failed", round = 7 })
    H.equal(Context.run, nil, "enter clears the run before the player picks a button")

    GameOverState.keypressed("return") -- Retry is the default selection

    local run = Context.run
    H.isTrue(run ~= nil, "Retry must create a fresh Run via Context.setRun(Run.new())")
    H.equal(run.round, 1, "retried run starts at round 1")
    H.equal(run.tier, 1, "retried run starts at tier 1")
    H.isFalse(run.complete, "retried run is not complete")
    H.equal(run.failed, false, "retried run is not failed")
    H.equal(Context.player().currentRound, 1, "resetProgress still runs on Retry")

    cleanup()
end

function T.retry_run_offers_mutators_on_boss_rounds()
    Context.reset()
    Context.setPlayer(stubPlayer())

    GameOverState.enter({ reason = "failed", round = 7 })
    GameOverState.keypressed("return")

    H.isTrue(runOk, "run module must load for the mutator assertions")
    local boss = Context.run:getMutators(3)
    H.equal(#boss, 1, "boss rounds on the retried run must offer a mutator")
    H.equal(#Context.run:getMutators(1), 0, "normal rounds offer no mutators")

    cleanup()
end

function T.main_menu_path_leaves_no_run()
    Context.reset()
    Context.setPlayer(stubPlayer())

    GameOverState.enter({ reason = "failed", round = 7 })
    GameOverState.keypressed("return") -- retry -> creates a run
    H.isTrue(Context.run ~= nil, "precondition: Retry created a run")

    GameOverState.enter({ reason = "failed", round = 2 }) -- new game over clears it
    GameOverState.keypressed("right")                     -- select Main Menu
    GameOverState.keypressed("return")

    H.equal(Context.run, nil, "Main Menu must not create or leave behind a Run")

    cleanup()
end

function T.game_over_enter_clears_existing_run()
    Context.reset()
    Context.setPlayer(stubPlayer())

    H.isTrue(runOk, "run module must load for the neighbor assertions")
    Context.setRun(Run.new())
    H.isTrue(Context.run ~= nil, "precondition: a run is in progress")

    GameOverState.enter({ reason = "failed", round = 5 })
    H.equal(Context.run, nil, "enter must keep clearing the run (headless guard)")

    cleanup()
end

return T
