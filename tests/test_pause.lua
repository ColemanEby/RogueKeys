-- tests/test_pause.lua
-- Headless coverage for states/pauseState.lua's overlay-stack cleanup: the
-- abandon path must pop the parked round out of StateManager.overlayStack
-- before switching to gameOverState, instead of orphaning it there. Uses
-- plain fake round/gameOver states so no graphics context is needed.

local H = require("tests/helpers")

-- StateManager is a mutable singleton and pauseState binds it at load time,
-- so reload both together per case; otherwise cases see each other's
-- leftovers (or, worse, a pauseState still bound to a previous manager).
local function fresh()
    package.loaded["engine/stateManager"] = nil
    local SM = require("engine/stateManager")
    package.loaded["states/pauseState"] = nil
    local PauseState = require("states/pauseState")
    return SM, PauseState
end

local function finishTransition(SM)
    SM.updateTransition(SM.transitionDuration)
end

-- Walk the menu down to "Abandon Run" and activate it twice: the first
-- activation arms the two-step confirm, the second runs abandonRun().
local function abandonViaKeys(PauseState)
    PauseState.keypressed("down")
    PauseState.keypressed("down")
    PauseState.keypressed("return")
    PauseState.keypressed("return")
end

local function setupRoundAndPause(SM, PauseState, round)
    SM.switchImmediate(round)
    SM.push("pauseState")
end

local function leaveClean(SM)
    SM.current = nil
    SM.history = {}
    SM.overlayStack = {}
    SM.transitioning = false
    SM.transitionTimer = 0
    SM.onTransitionComplete = nil
    SM.stateCache = {}
end

return {

    ["abandonRun leaves no parked round on the overlay stack"] = function()
        local SM, PauseState = fresh()
        local entered = 0
        SM.stateCache["gameOverState"] = {
            name = "FakeGameOver",
            enter = function() entered = entered + 1 end,
        }

        setupRoundAndPause(SM, PauseState, { name = "FakeRound" })
        H.equal(SM.current, PauseState, "pause must be the active overlay")
        H.equal(#SM.overlayStack, 1, "the round must start out parked on the stack")

        abandonViaKeys(PauseState)
        finishTransition(SM)

        H.equal(#SM.overlayStack, 0, "the parked round must not be orphaned on the overlay stack")
        H.equal(SM.current.name, "FakeGameOver")
        H.equal(entered, 1)
        leaveClean(SM)
    end,

    ["abandonRun pops (resumes + exits) the round before entering gameOver"] = function()
        local SM, PauseState = fresh()
        local order = {}
        local stackDepthAtEnter = -1

        local round = {
            name = "FakeRound",
            enter = function() order[#order + 1] = "round.enter" end,
            resume = function() order[#order + 1] = "round.resume" end,
            exit = function() order[#order + 1] = "round.exit" end,
        }
        SM.stateCache["gameOverState"] = {
            name = "FakeGameOver",
            enter = function()
                order[#order + 1] = "gameOver.enter"
                stackDepthAtEnter = #SM.overlayStack
            end,
        }

        setupRoundAndPause(SM, PauseState, round)
        order = {}

        abandonViaKeys(PauseState)
        finishTransition(SM)

        H.deepEqual(order, { "round.resume", "round.exit", "gameOver.enter" },
            "pop must restore the round (resume) before the switch exits it on the way to gameOver")
        H.equal(stackDepthAtEnter, 0, "the overlay stack must be empty by the time gameOver enters")
        leaveClean(SM)
    end,

    ["abandonRun still reaches gameOverState through the fade"] = function()
        local SM, PauseState = fresh()
        local enterParams = "unset"
        SM.stateCache["gameOverState"] = {
            name = "FakeGameOver",
            enter = function(params) enterParams = params or "none" end,
        }

        setupRoundAndPause(SM, PauseState, { name = "FakeRound" })
        abandonViaKeys(PauseState)
        H.isTrue(SM.transitioning, "the switch to gameOver should have started the fade")

        finishTransition(SM)
        H.equal(SM.current.name, "FakeGameOver")
        H.isFalse(SM.transitioning)
        H.equal(enterParams, "none")
        H.equal(#SM.overlayStack, 0)
        leaveClean(SM)
    end,

    ["repeated push + abandon cycles do not grow the overlay stack"] = function()
        local SM, PauseState = fresh()
        SM.stateCache["gameOverState"] = { name = "FakeGameOver" }

        for cycle = 1, 4 do
            setupRoundAndPause(SM, PauseState, { name = "FakeRound" .. cycle })
            H.equal(#SM.overlayStack, 1, "cycle " .. cycle .. ": push must park exactly the round")

            abandonViaKeys(PauseState)
            finishTransition(SM)
            H.equal(#SM.overlayStack, 0,
                "cycle " .. cycle .. ": abandon must leave the overlay stack empty")
            H.equal(SM.current.name, "FakeGameOver")
        end
        leaveClean(SM)
    end,

    ["abandonRun with no pop API still degrades to a plain switch"] = function()
        local SM, PauseState = fresh()
        local realPop, realPush = SM.pop, SM.push
        SM.pop, SM.push = nil, nil

        local entered = 0
        SM.stateCache["gameOverState"] = {
            name = "FakeGameOver",
            enter = function() entered = entered + 1 end,
        }

        -- Entered directly (the --shot pauseState way): never pushed, stack empty.
        SM.switchImmediate(PauseState)
        H.equal(#SM.overlayStack, 0)

        abandonViaKeys(PauseState)
        finishTransition(SM)

        H.equal(SM.current.name, "FakeGameOver",
            "with pop absent, abandon must still land on gameOverState, not the menu fallback")
        H.equal(entered, 1)

        SM.pop, SM.push = realPop, realPush
        leaveClean(SM)
    end,

    ["resume pops the pause overlay back onto the round"] = function()
        local SM, PauseState = fresh()
        local resumed = 0
        local round = {
            name = "FakeRound",
            resume = function() resumed = resumed + 1 end,
        }

        setupRoundAndPause(SM, PauseState, round)
        PauseState.keypressed("escape")

        H.equal(resumed, 1, "escape must pop back to the round and resume it")
        H.equal(SM.current, round)
        H.equal(#SM.overlayStack, 0)
        H.isFalse(SM.isOverlayActive())
        leaveClean(SM)
    end,

    ["settings from pause pushes on top of the parked round"] = function()
        local SM, PauseState = fresh()
        setupRoundAndPause(SM, PauseState, { name = "FakeRound" })

        PauseState.keypressed("down") -- move to "Settings"
        PauseState.keypressed("return")

        H.equal(SM.current.name, "SettingsState")
        H.equal(#SM.overlayStack, 2, "settings must stack on top of round + pause")
        H.isFalse(SM.transitioning, "settings must push, not switch")
        leaveClean(SM)
    end,

    ["abandon confirm arms, cancels on escape, and needs a second activation"] = function()
        local SM, PauseState = fresh()
        local entered = 0
        SM.stateCache["gameOverState"] = {
            name = "FakeGameOver",
            enter = function() entered = entered + 1 end,
        }

        setupRoundAndPause(SM, PauseState, { name = "FakeRound" })
        PauseState.keypressed("down")
        PauseState.keypressed("down")

        PauseState.keypressed("return") -- arm the confirmation
        H.equal(SM.current, PauseState, "arming the confirm must not leave the pause")

        PauseState.keypressed("escape") -- cancel the confirmation
        H.equal(SM.current, PauseState, "escape while confirming must only cancel, not resume")
        H.equal(#SM.overlayStack, 1, "the round must still be parked after cancelling")

        PauseState.keypressed("return") -- re-arm
        H.equal(entered, 0)

        PauseState.keypressed("return") -- confirm
        finishTransition(SM)
        H.equal(SM.current.name, "FakeGameOver")
        H.equal(entered, 1)
        H.equal(#SM.overlayStack, 0)
        leaveClean(SM)
    end,

}
