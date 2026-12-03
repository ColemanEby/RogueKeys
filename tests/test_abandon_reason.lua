-- tests/test_abandon_reason.lua
-- Abandoning from the pause menu must tell the game-over screen the run was
-- abandoned (reason = "abandoned") so its "RUN ABANDONED" title can show.
-- Drives the real pauseState against a fake gameOver state that records the
-- params it is entered with; no graphics needed.

local H = require("tests/helpers")
local Theme = require("modules/ui/theme")

-- StateManager is a mutable singleton and pauseState binds it at load time, so
-- reload both together per case; otherwise cases see each other's leftovers (or,
-- worse, a pauseState still bound to a previous manager). Each case restores the
-- saved package.loaded entries when it is done, even on a failed assertion.
local function withFreshManager(run)
    local savedSM = package.loaded["engine/stateManager"]
    local savedPause = package.loaded["states/pauseState"]
    package.loaded["engine/stateManager"] = nil
    package.loaded["states/pauseState"] = nil

    local SM = require("engine/stateManager")
    local PauseState = require("states/pauseState")

    local ok, err = pcall(run, SM, PauseState)

    package.loaded["engine/stateManager"] = savedSM
    package.loaded["states/pauseState"] = savedPause
    if not ok then error(err, 0) end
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

-- Register a fake gameOver that records the params it is entered with.
local function recordGameOver(SM)
    local got = "unset"
    SM.stateCache["gameOverState"] = {
        name = "FakeGameOver",
        enter = function(p) got = p end,
    }
    return function() return got end
end

-- The y of the third menu row in logical space; x = 320 is its horizontal
-- centre. Clicking it twice arms then confirms the two-step abandon.
local ABANDON_X = 320
local ABANDON_Y = 115 + Theme.spacing.xxl + 57

return {

    ["abandonReason keyboard abandon hands reason=abandoned to gameOver"] = function()
        withFreshManager(function(SM, PauseState)
            local readGot = recordGameOver(SM)

            SM.switchImmediate({ name = "FakeRound" })
            SM.push("pauseState")
            H.equal(SM.current, PauseState, "pause must be the active overlay")

            abandonViaKeys(PauseState)
            finishTransition(SM)

            H.equal(SM.current.name, "FakeGameOver")
            local got = readGot()
            H.isTrue(type(got) == "table", "gameOver must be entered with a params table")
            H.equal(got.reason, "abandoned")
        end)
    end,

    ["abandonReason mouse abandon hands reason=abandoned to gameOver"] = function()
        withFreshManager(function(SM, PauseState)
            local readGot = recordGameOver(SM)

            SM.switchImmediate({ name = "FakeRound" })
            SM.push("pauseState")

            PauseState.mousepressed(ABANDON_X, ABANDON_Y, 1)
            H.equal(SM.current, PauseState, "first click must only arm the confirm")

            PauseState.mousepressed(ABANDON_X, ABANDON_Y, 1)
            finishTransition(SM)

            H.equal(SM.current.name, "FakeGameOver")
            local got = readGot()
            H.isTrue(type(got) == "table", "gameOver must be entered with a params table")
            H.equal(got.reason, "abandoned")
        end)
    end,

    ["abandonReason with no parked round still hands reason=abandoned and empties the stack"] = function()
        withFreshManager(function(SM, PauseState)
            local readGot = recordGameOver(SM)

            -- Entered directly (the --shot pauseState way): never pushed.
            SM.switchImmediate(PauseState)
            H.equal(#SM.overlayStack, 0)

            abandonViaKeys(PauseState)
            finishTransition(SM)

            H.equal(SM.current.name, "FakeGameOver")
            local got = readGot()
            H.isTrue(type(got) == "table", "gameOver must be entered with a params table")
            H.equal(got.reason, "abandoned")
            H.equal(#SM.overlayStack, 0)
        end)
    end,

}
