-- tests/test_new_best.lua
-- The game-over "new best" callouts must light exactly when the run beat a
-- lifetime record. PlayerModel:endSession raises the lifetime and the run
-- best in the same call, so the callouts read per-run flags captured at the
-- moment of the beat (newBestWPM/newBestAccuracy/newBestStreak/newMaxRound)
-- through GameOverState.newBestFlags instead of re-comparing after the fact.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")
local GameOverState = require("states/gameOverState")

local T = {}

-- One round, with every field pinned except the three the records track.
local function playRound(player, wpm, accuracy, streak)
    player:startSession()
    player:endSession({
        keystrokes = 50,
        mistakes = 1,
        correct = 49,
        wpm = wpm,
        accuracy = accuracy,
        longestStreak = streak,
        score = 40,
        moneyEarned = 20,
    })
end

-- Runs the case on a fresh player whose save is stubbed, then restores the
-- stub even when an assertion fails and re-raises.
local function withPlayer(fn)
    local p = PlayerModel.new()
    p.save = function() return true end
    local ok, err = pcall(fn, p)
    p.save = nil
    if not ok then error(err) end
end

local function setLifetimeRecords(player)
    player.stats.bestWPM, player.stats.bestAccuracy, player.stats.bestStreak = 60, 95, 30
end

T.newBestFlags_beat_flags_only_the_records_actually_beaten = function()
    withPlayer(function(p)
        setLifetimeRecords(p)
        playRound(p, 72, 90, 30)
        H.deepEqual(GameOverState.newBestFlags(p:getRunStats()), {
            wpm = true,
            accuracy = false,
            streak = false,
            round = false,
        })
    end)
end

T.newBestFlags_ties_flag_nothing = function()
    withPlayer(function(p)
        setLifetimeRecords(p)
        playRound(p, 60, 95, 30)
        H.deepEqual(GameOverState.newBestFlags(p:getRunStats()), {
            wpm = false,
            accuracy = false,
            streak = false,
            round = false,
        })
    end)
end

T.newBestFlags_stay_set_through_weaker_rounds_and_clear_on_reset = function()
    withPlayer(function(p)
        setLifetimeRecords(p)
        playRound(p, 72, 97, 41)
        playRound(p, 50, 80, 10)
        local flags = GameOverState.newBestFlags(p:getRunStats())
        H.isTrue(flags.wpm, "a weaker round cleared the WPM flag")
        H.isTrue(flags.accuracy, "a weaker round cleared the accuracy flag")
        H.isTrue(flags.streak, "a weaker round cleared the streak flag")

        p:resetProgress()
        playRound(p, 70, 96, 40)
        H.deepEqual(GameOverState.newBestFlags(p:getRunStats()), {
            wpm = false,
            accuracy = false,
            streak = false,
            round = false,
        })
    end)
end

T.newBestFlags_round_set_only_when_max_round_is_raised = function()
    withPlayer(function(p)
        p.currentRound, p.maxRoundReached = 3, 5
        p:advanceRound(100000)
        p:advanceRound(100000)
        H.equal(p.currentRound, 5, "setup: player not at the old furthest round")
        H.isFalse(GameOverState.newBestFlags(p:getRunStats()).round,
            "catching up to the furthest round flagged a new one")

        p:advanceRound(100000)
        H.equal(p.maxRoundReached, 6, "advanceRound past the record did not raise maxRoundReached")
        H.isTrue(GameOverState.newBestFlags(p:getRunStats()).round,
            "passing the furthest round did not flag it")
    end)
end

T.newBestFlags_missing_flags_read_as_false = function()
    H.deepEqual(GameOverState.newBestFlags({ keystrokes = 3 }), {
        wpm = false,
        accuracy = false,
        streak = false,
        round = false,
    })
end

return T
