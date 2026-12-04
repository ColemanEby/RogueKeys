-- tests/test_play_time.lua
-- Coverage for the session timer surviving a pause: PlayerModel's
-- pauseSession/resumeSession marks, the paused-span exclusion in endSession,
-- and the real roundState wiring so lifetime Play Time leaves out the pause.
-- love.timer.getTime is stubbed with a test-controlled clock in every case
-- and always restored, even on failure.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")

local STATS = { keystrokes = 2, mistakes = 0, correct = 2 }

local function newPlayer()
    local p = PlayerModel.new()
    p.save = function() return true end
    return p
end

-- Runs body(clock) with love.timer.getTime replaced by a stub returning the
-- mutable clock; the real getter is restored even when an assertion throws.
local function withStubbedClock(body)
    local realGetTime = love.timer.getTime
    local clock = { now = 0 }
    love.timer.getTime = function() return clock.now end
    local ok, err = pcall(body, clock)
    love.timer.getTime = realGetTime
    if not ok then error(err, 0) end
end

return {

    ["playTime_pause_is_not_counted"] = function()
        withStubbedClock(function(clock)
            local p = newPlayer()

            clock.now = 100
            p:startSession()

            clock.now = 110
            p:pauseSession()

            clock.now = 710
            p:resumeSession()

            clock.now = 715
            p:endSession(STATS)

            H.equal(p.stats.totalPlayTime, 15,
                "the 600s pause must not count toward Play Time")
        end)
    end,

    ["playTime_double_pause_and_double_resume_count_once"] = function()
        withStubbedClock(function(clock)
            local p = newPlayer()

            clock.now = 100
            p:startSession()

            clock.now = 110
            p:pauseSession()

            clock.now = 120
            p:pauseSession() -- a second pause must not move the mark

            clock.now = 150
            p:resumeSession()

            clock.now = 160
            p:resumeSession() -- a second resume must not shift the start again

            clock.now = 170
            p:endSession(STATS)

            H.equal(p.stats.totalPlayTime, 30,
                "only the first pause (110) and first resume (150) may take effect")
        end)
    end,

    ["playTime_without_a_pause_is_unchanged"] = function()
        withStubbedClock(function(clock)
            local p = newPlayer()

            clock.now = 100
            p:startSession()

            clock.now = 130
            p:endSession(STATS)

            H.equal(p.stats.totalPlayTime, 30,
                "a session that never paused must count its full wall-clock time")
        end)
    end,

    ["playTime_round_ended_while_paused_counts_up_to_the_pause"] = function()
        withStubbedClock(function(clock)
            local p = newPlayer()

            clock.now = 100
            p:startSession()

            clock.now = 110
            p:pauseSession()

            clock.now = 500
            p:endSession(STATS)

            H.equal(p.stats.totalPlayTime, 10,
                "a round ending while paused counts only up to the pause")

            clock.now = 600
            p:startSession()

            clock.now = 620
            p:endSession(STATS)

            H.equal(p.stats.totalPlayTime, 30,
                "the stale pause mark must not leak into the next session")
        end)
    end,

    ["playTime_pause_outside_a_session_does_nothing"] = function()
        withStubbedClock(function(clock)
            local p = newPlayer()

            clock.now = 50
            p:pauseSession() -- no session yet, so this must be dropped

            clock.now = 100
            p:startSession()

            clock.now = 130
            p:resumeSession() -- no pause pending, so this must not shift the start

            clock.now = 140
            p:endSession(STATS)

            H.equal(p.stats.totalPlayTime, 40,
                "pause/resume outside a session must not distort the timer")
        end)
    end,

    ["playTime_real_round_leaves_out_the_pause"] = function()
        package.loaded["engine/stateManager"] = nil
        local SM = require("engine/stateManager")
        package.loaded["states/pauseState"] = nil
        local PauseState = require("states/pauseState")

        local Context = require("modules/game/context")

        local sharedRound = package.loaded["states/roundState"]
        package.loaded["states/roundState"] = nil
        local RoundState = require("states/roundState")
        package.loaded["states/roundState"] = sharedRound

        local realGetTime = love.timer.getTime
        local clock = { now = 0 }
        love.timer.getTime = function() return clock.now end

        local ok, err = pcall(function()
            Context.reset()
            local player = newPlayer()
            Context.setPlayer(player)

            SM.stateCache["resultsState"] = {
                name = "FakeResults",
                enter = function() end,
            }

            clock.now = 90
            SM.switchImmediate(RoundState)

            clock.now = 100
            SM.textinput("~") -- first keystroke starts the round clock

            clock.now = 105
            SM.keypressed("escape")
            H.equal(SM.current, PauseState, "escape must park the round under pauseState")

            clock.now = 3705

            SM.keypressed("escape") -- resume: pop hands control back to the round
            H.equal(SM.current, RoundState, "escape in pauseState must pop back to the round")

            clock.now = 3805
            SM.update(0.016) -- the round time limit has passed, the round ends

            H.equal(#player.matchHistory, 1, "the round must record exactly one match")
            H.equal(player.stats.totalPlayTime, 115,
                "Play Time must be the 15s before the pause plus the 100s after the resume")
        end)

        love.timer.getTime = realGetTime
        Context.reset()
        SM.current = nil
        SM.history = {}
        SM.overlayStack = {}
        SM.transitioning = false
        SM.transitionTimer = 0
        SM.onTransitionComplete = nil
        SM.stateCache = {}
        if not ok then error(err, 0) end
    end,
}
