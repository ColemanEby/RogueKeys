-- tests/test_pause_settings.lua
-- Going back from Settings must land on the pause menu, not resume the round
-- underneath it. SettingsState._goBack pops the overlay, and StateManager.pop()
-- calls `under.resume or under.enter` -- PauseState.resume used to BE the menu's
-- Resume action (a second pop), so backing out of settings un-paused the round
-- with no menu. These cases reload all three modules together per case (the
-- states capture the StateManager singleton at require time) and restore the
-- original package.loaded entries afterwards, even on failure.

local H = require("tests/helpers")

local MODULES = { "engine/stateManager", "states/pauseState", "states/settingsState" }

local function fresh()
    local saved = {}
    for _, name in ipairs(MODULES) do
        saved[name] = package.loaded[name]
        package.loaded[name] = nil
    end
    local SM = require("engine/stateManager")
    local PauseState = require("states/pauseState")
    require("states/settingsState")
    return SM, PauseState, saved
end

local function restore(saved)
    for _, name in ipairs(MODULES) do
        package.loaded[name] = saved[name]
    end
end

local function runCase(body)
    local SM, PauseState, saved = fresh()
    local ok, err = pcall(body, SM, PauseState)
    restore(saved)
    if not ok then error(err, 0) end
end

-- round -> pause overlay -> settings overlay, selection left on "Settings".
local function openSettingsFromPause(SM, PauseState, round)
    SM.switchImmediate(round)
    SM.push("pauseState")
    PauseState.keypressed("down")   -- move selection to "Settings"
    PauseState.keypressed("return") -- goToSettings pushes settingsState on top
end

return {

    ["settingsBack from settings lands on the pause menu with the round still parked"] = function()
        runCase(function(SM, PauseState)
            local resumed = 0
            local round = {
                name = "FakeRound",
                resume = function() resumed = resumed + 1 end,
            }

            openSettingsFromPause(SM, PauseState, round)
            H.equal(SM.current.name, "SettingsState")
            H.equal(#SM.overlayStack, 2, "settings must stack on top of round + pause")

            SM.keypressed("escape") -- SettingsState._goBack

            H.equal(SM.current, PauseState, "back from settings must return to the pause menu")
            H.equal(#SM.overlayStack, 1, "the round must stay parked under the pause menu")
            H.equal(resumed, 0, "returning from settings must not resume the round")
        end)
    end,

    ["settingsBack then Resume pops to the round and resumes it exactly once"] = function()
        runCase(function(SM, PauseState)
            local resumed = 0
            local round = {
                name = "FakeRound",
                resume = function() resumed = resumed + 1 end,
            }

            openSettingsFromPause(SM, PauseState, round)

            SM.keypressed("escape") -- back from settings to the pause menu
            H.equal(SM.current, PauseState, "back from settings must return to the pause menu")
            H.equal(#SM.overlayStack, 1)
            H.equal(resumed, 0)

            SM.keypressed("escape") -- the pause menu's own Resume
            H.equal(SM.current, round, "Resume must pop back to the round")
            H.equal(#SM.overlayStack, 0)
            H.equal(resumed, 1, "the round must be resumed exactly once")
        end)
    end,

    ["settingsBack leaves Abandon Run working with the selection where it was"] = function()
        runCase(function(SM, PauseState)
            local resumed = 0
            local round = {
                name = "FakeRound",
                resume = function() resumed = resumed + 1 end,
            }
            SM.stateCache["gameOverState"] = { name = "FakeGameOver" }

            openSettingsFromPause(SM, PauseState, round)

            SM.keypressed("escape") -- back from settings to the pause menu
            H.equal(SM.current, PauseState, "back from settings must return to the pause menu")
            H.equal(#SM.overlayStack, 1)
            H.equal(resumed, 0)

            -- Selection was left on "Settings" (row 2), so one down is "Abandon Run".
            PauseState.keypressed("down")
            PauseState.keypressed("return") -- arm the two-step confirm
            PauseState.keypressed("return") -- confirm: abandonRun switches to gameOver
            SM.updateTransition(SM.transitionDuration)

            H.equal(SM.current.name, "FakeGameOver", "abandon must still reach gameOverState")
            H.equal(#SM.overlayStack, 0)
        end)
    end,

}
