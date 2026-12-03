-- tests/test_pause_clock.lua
-- Coverage for the round clock surviving a pause: TypingTrainer's
-- pauseClock/resumeClock, the paused-round mark (pausedDuringRound /
-- getStats().paused), the playerModel bookkeeping (matchData.paused,
-- runStats.pausedRounds, save/load), and the real roundState wiring for the
-- "clock expired while paused" scene. love.timer.getTime is stubbed with a
-- test-controlled clock in every case and always restored, even on failure.

local H = require("tests/helpers")
local TypingTrainer = require("modules/typing/trainer")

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

local function newTrainer(overrides)
    local options = { text = "abcdef", timeLimit = 0 }
    if overrides then
        for k, v in pairs(overrides) do options[k] = v end
    end
    return TypingTrainer.new(options)
end

return {

    ["pauseClock freezes getTimeTaken while paused and resume shifts the start back"] = function()
        withStubbedClock(function(clock)
            local trainer = newTrainer()
            clock.now = 100
            trainer:handleInput("a")

            clock.now = 110
            trainer:pauseClock()

            clock.now = 150
            H.equal(trainer:getTimeTaken(), 10,
                "elapsed time must stay frozen at the pause instant while paused")

            clock.now = 150
            trainer:resumeClock()

            clock.now = 160
            H.equal(trainer:getTimeTaken(), 20,
                "after resume only the unpaused time (10 before + 10 after) counts")
        end)
    end,

    ["pauseClock before the first keystroke does nothing"] = function()
        withStubbedClock(function(clock)
            local trainer = newTrainer()

            clock.now = 100
            trainer:pauseClock()
            clock.now = 130
            trainer:resumeClock()

            H.equal(trainer:getTimeTaken(), 0,
                "no clock has started, so a pause before the first keystroke must be a no-op")

            clock.now = 140
            trainer:handleInput("a")
            clock.now = 142
            H.equal(trainer:getTimeTaken(), 2,
                "the clock must start cleanly at the first keystroke, pause-free")
        end)
    end,

    ["pauseClock is idempotent and resumeClock subtracts the whole pause"] = function()
        withStubbedClock(function(clock)
            local trainer = newTrainer()
            clock.now = 100
            trainer:handleInput("a")

            clock.now = 110
            trainer:pauseClock()
            clock.now = 120
            trainer:pauseClock() -- re-entry must not move the freeze point

            clock.now = 150
            trainer:resumeClock()

            clock.now = 155
            H.equal(trainer:getTimeTaken(), 15,
                "the pause must count from the first pauseClock call (110), not the second (120)")
        end)
    end,

    ["resumeClock without pauseClock is a no-op"] = function()
        withStubbedClock(function(clock)
            local trainer = newTrainer()
            clock.now = 100
            trainer:handleInput("a")

            clock.now = 110
            trainer:resumeClock()

            H.equal(trainer:getTimeTaken(), 10,
                "resume without a matching pause must not shift startTime")
        end)
    end,

    ["pauseClock keeps the time limit from expiring"] = function()
        withStubbedClock(function(clock)
            local trainer = newTrainer({ timeLimit = 30 })
            clock.now = 100
            trainer:handleInput("a")

            clock.now = 110
            trainer:pauseClock()
            clock.now = 150
            trainer:resumeClock()

            clock.now = 150
            trainer:update(0.016)
            H.isFalse(trainer.finished,
                "40 wall-clock seconds may have passed, but only 10 counted")

            clock.now = 171 -- startTime is 140, so this is 31s of round time
            trainer:update(0.016)
            H.isTrue(trainer.finished,
                "the round must end once the un-paused time exceeds the limit")
        end)
    end,

    ["pauseClock in a real round: expiry waits for the resume, then the round records as paused"] = function()
        package.loaded["engine/stateManager"] = nil
        local SM = require("engine/stateManager")
        package.loaded["states/pauseState"] = nil
        local PauseState = require("states/pauseState")

        local Context = require("modules/game/context")
        local PlayerModel = require("modules/player/playerModel")

        local sharedRound = package.loaded["states/roundState"]
        package.loaded["states/roundState"] = nil
        local RoundState = require("states/roundState")
        package.loaded["states/roundState"] = sharedRound

        local realGetTime = love.timer.getTime
        local clock = { now = 0 }
        love.timer.getTime = function() return clock.now end

        local ok, err = pcall(function()
            Context.reset()
            local player = PlayerModel.new()
            player.save = function() return true end -- keep the case off disk
            Context.setPlayer(player)

            local resultsEntered = 0
            SM.stateCache["resultsState"] = {
                name = "FakeResults",
                enter = function() resultsEntered = resultsEntered + 1 end,
            }

            clock.now = 100
            SM.switchImmediate(RoundState)
            SM.textinput("~") -- first keystroke starts the round clock

            clock.now = 105
            SM.keypressed("escape")
            H.equal(SM.current, PauseState, "escape must park the round under pauseState")

            clock.now = 3705 -- far past any difficulty's time limit

            SM.keypressed("escape") -- resume: pop hands control back to the round
            H.equal(SM.current, RoundState, "escape in pauseState must pop back to the round")
            H.equal(#SM.overlayStack, 0, "the resume must empty the overlay stack")

            SM.update(0.016)
            H.isFalse(SM.transitioning,
                "the clock expired on pause wall-time, but the paused round must not finish yet")
            H.equal(resultsEntered, 0,
                "a round still alive after resume must not land on results")

            clock.now = 3805 -- 105s since the resume-adjusted start: past every limit
            SM.update(0.016)

            H.equal(#player.matchHistory, 1, "the resumed round must record exactly one match")
            H.isTrue(player.matchHistory[1].paused,
                "a round paused even once must record as paused")
            H.equal(player:getRunStats().pausedRounds, 1,
                "the run stats must count the paused round")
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

    ["pauseClock marks the trainer and its stats until a fresh trainer clears the mark"] = function()
        withStubbedClock(function(clock)
            local trainer = newTrainer()
            H.isFalse(trainer:wasPaused(), "a fresh trainer must not be marked")

            clock.now = 100
            trainer:pauseClock()
            clock.now = 100
            trainer:resumeClock()
            H.isFalse(trainer:wasPaused(),
                "a pause before the first keystroke must not mark the round")
            H.isFalse(trainer:getStats().paused)

            clock.now = 110
            trainer:handleInput("a")
            clock.now = 120
            trainer:pauseClock()
            H.isTrue(trainer:wasPaused(), "pausing a live round must mark it")

            clock.now = 130
            trainer:resumeClock()
            H.isTrue(trainer:wasPaused(), "the mark must survive the resume")
            H.isTrue(trainer:getStats().paused, "stats must carry the paused mark")

            local second = newTrainer()
            H.isFalse(second:wasPaused(), "the next round starts with a fresh trainer")
            H.isFalse(second:getStats().paused)
        end)
    end,

    ["pauseClock-marked rounds flow into matchData.paused and runStats.pausedRounds"] = function()
        local PlayerModel = require("modules/player/playerModel")
        local p = PlayerModel.new()
        p.save = function() return true end

        H.equal(p:getRunStats().pausedRounds, 0, "a fresh run must have zero paused rounds")

        p:startSession()
        p:endSession({
            keystrokes = 10, correct = 9, mistakes = 1, accuracy = 90,
            timeTaken = 20, wpm = 30, apm = 30, score = 100,
            moneyEarned = 5, paused = true,
        })
        H.equal(#p.matchHistory, 1)
        H.isTrue(p.matchHistory[1].paused, "the paused round must record paused = true")
        H.equal(p:getRunStats().pausedRounds, 1, "the paused round must be counted")

        p:startSession()
        p:endSession({
            keystrokes = 10, correct = 9, mistakes = 1, accuracy = 90,
            timeTaken = 20, wpm = 30, apm = 30, score = 100,
            moneyEarned = 5, paused = false,
        })
        H.equal(#p.matchHistory, 2)
        H.isFalse(p.matchHistory[1].paused, "the newest (unpaused) round sits at index 1")
        H.isTrue(p.matchHistory[2].paused, "the older paused round keeps its mark")
        H.equal(p:getRunStats().pausedRounds, 1, "an unpaused round must not bump the counter")

        p:resetProgress()
        H.equal(p:getRunStats().pausedRounds, 0, "resetProgress zeroes pausedRounds")
        H.isTrue(p.matchHistory[2].paused, "resetProgress must not rewrite match history")
    end,

    ["pauseClock marks survive a real save/load round trip and default to false"] = function()
        local PlayerModel = require("modules/player/playerModel")
        local path = "save/test_pause_mark.lua"
        love.filesystem.remove(path)
        love.filesystem.remove(PlayerModel.backupPathFor(path))

        local p = PlayerModel.new()

        p:startSession()
        p:endSession({
            keystrokes = 10, correct = 9, mistakes = 1, accuracy = 90,
            timeTaken = 20, wpm = 30, apm = 30, score = 100,
            moneyEarned = 5, paused = true,
        })
        p:startSession()
        p:endSession({
            keystrokes = 10, correct = 9, mistakes = 1, accuracy = 90,
            timeTaken = 20, wpm = 30, apm = 30, score = 100,
            moneyEarned = 5, paused = false,
        })
        p.matchHistory[3] = {
            timestamp = 1, wpm = 30, accuracy = 90,
            keystrokes = 10, mistakes = 1, apm = 100, moneyEarned = 5,
        }

        local ok, err, loaded, loadedOk
        ok, err = pcall(function()
            loadedOk = p:save(path)
            H.isTrue(loadedOk, "saving to the scratch path must succeed")
            loaded = PlayerModel.load(path)
            H.isTrue(loaded ~= nil, "the scratch save must load back")
        end)
        love.filesystem.remove(path)
        love.filesystem.remove(PlayerModel.backupPathFor(path))
        if not ok then error(err, 0) end

        H.isFalse(loaded.matchHistory[1].paused, "the newest round loads back unpaused")
        H.isTrue(loaded.matchHistory[2].paused, "the paused round keeps its mark through disk")
        H.isFalse(loaded.matchHistory[3].paused,
            "legacy entries without a paused field must load as paused = false")
    end,
}
