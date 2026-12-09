-- tests/test_perfect_round.lua
-- A round ended by the clock must stop being recorded as a "Perfect Round":
-- zero mistakes alone is no longer enough, the whole text must have been
-- typed. The trainer reports this via stats.textCompleted and PlayerModel
-- gates roundsWithoutError / perfectRounds / PERFECT_ROUND on it, while best
-- accuracy / streak / WPM keep counting for timed-out rounds.

local H = require("tests/helpers")
local Steam = require("modules/steam/steam")
local PlayerModel = require("modules/player/playerModel")
local TypingTrainer = require("modules/typing/trainer")

local T = {}

local function newPlayer()
    local p = PlayerModel.new()
    p.save = function() return true end
    return p
end

-- Runs body with a pinned love.timer.getTime (body receives a { now = ... }
-- clock) and a freshly reset Steam session, so PERFECT_ROUND's sent flag
-- cannot leak between tests. Both stubs are restored even when body raises.
local function withPinnedSteamAndClock(body)
    Steam.shutdown()
    local realGetTime = love.timer.getTime
    local clock = { now = 100 }
    love.timer.getTime = function() return clock.now end
    local ok, err = pcall(body, clock)
    love.timer.getTime = realGetTime
    Steam.shutdown()
    if not ok then error(err, 2) end
end

function T.perfectRound_timed_out_round_is_not_perfect()
    withPinnedSteamAndClock(function(clock)
        local trainer = TypingTrainer.new({ text = "abcdefghij", timeLimit = 30 })
        clock.now = 100
        trainer:handleInput("a")
        clock.now = 131
        trainer:update(0.016)

        local stats = trainer:getStats()
        H.isTrue(stats.completed, "running past the time limit must end the round")
        H.equal(stats.keystrokes, 1)
        H.equal(stats.mistakes, 0)
        H.isFalse(stats.textCompleted, "a round ended by the clock was not typed to its end")

        local p = newPlayer()
        p:startSession()
        p:endSession(stats)

        H.equal(p.stats.perfectRounds, 0, "a timed-out round must not count as a perfect round")
        H.equal(p.stats.roundsWithoutError, 0)
        H.isFalse(Steam.isAchievementSent("PERFECT_ROUND"))

        H.equal(p.stats.bestStreak, 1, "best streak must still count for a timed-out round")
        H.near(p.stats.bestAccuracy, 100, 0.01, "best accuracy must still count for a timed-out round")
    end)
end

function T.perfectRound_fully_typed_clean_round_is_perfect()
    withPinnedSteamAndClock(function(clock)
        local trainer = TypingTrainer.new({ text = "ab", timeLimit = 0 })
        clock.now = 100
        trainer:handleInput("a")
        clock.now = 101
        trainer:handleInput("b")
        H.isTrue(trainer.finished)

        local stats = trainer:getStats()
        H.isTrue(stats.textCompleted, "a fully typed round must report textCompleted")

        local p = newPlayer()
        p:startSession()
        p:endSession(stats)

        H.equal(p.stats.perfectRounds, 1)
        H.equal(p.stats.roundsWithoutError, 1)
        H.isTrue(Steam.isAchievementSent("PERFECT_ROUND"))
    end)
end

function T.perfectRound_stats_without_the_field_behave_as_before()
    Steam.shutdown()

    local trainer = TypingTrainer.new({ text = "ab", timeLimit = 0 })
    H.equal(trainer:getStats().textCompleted, false, "typing nothing cannot complete the text")

    local p = newPlayer()
    p:startSession()
    p:endSession({ keystrokes = 40, mistakes = 0, correct = 40 })
    H.equal(p.stats.perfectRounds, 1, "stats tables lacking textCompleted must stay perfect-eligible")
    H.equal(p.stats.roundsWithoutError, 1)
    H.isTrue(Steam.isAchievementSent("PERFECT_ROUND"))

    Steam.shutdown()
end

function T.perfectRound_fully_typed_round_with_a_mistake_is_not_perfect()
    withPinnedSteamAndClock(function(clock)
        local trainer = TypingTrainer.new({ text = "ab", timeLimit = 0 })
        clock.now = 100
        trainer:handleInput("a")
        clock.now = 101
        trainer:handleInput("x") -- wrong for "b", but still completes the text

        local stats = trainer:getStats()
        H.isTrue(stats.textCompleted)
        H.equal(stats.mistakes, 1)

        local p = newPlayer()
        p:startSession()
        p:endSession(stats)

        H.equal(p.stats.perfectRounds, 0)
        H.equal(p.stats.roundsWithoutError, 0)
        H.isFalse(Steam.isAchievementSent("PERFECT_ROUND"))
    end)
end

return T
