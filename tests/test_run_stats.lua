-- tests/test_run_stats.lua
-- Per-run stat tracking in modules/player/playerModel.lua. The game-over and
-- victory screens read their "Best WPM"/"Accuracy" rows through
-- getStatsSource(), which prefers getRunStats(), so endSession has to bump the
-- run-scoped bests and not only the lifetime ones.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")
local GameOverState = require("states/gameOverState")

local T = {}

-- One round's worth of session stats with the rest of the fields pinned so a
-- case only varies what it is asserting on.
local function session(overrides)
    local stats = {
        keystrokes = 10,
        mistakes = 0,
        correct = 10,
        wpm = 45,
        accuracy = 92,
    }
    if overrides then
        for k, v in pairs(overrides) do stats[k] = v end
    end
    return stats
end

local function runSession(player, overrides)
    player:startSession()
    H.isTrue(player:endSession(session(overrides)), "endSession must report success in a session")
end

-- ---------------------------------------------------------------------------
-- (a) wpm lands in runStats.bestWPM
-- ---------------------------------------------------------------------------

function T.end_session_tracks_best_wpm_in_run_stats()
    local player = PlayerModel.new()
    H.equal(player:getRunStats().bestWPM, nil, "setup: fresh run must not carry a bestWPM")

    runSession(player, { wpm = 45 })

    H.equal(player:getRunStats().bestWPM, 45, "runStats.bestWPM did not record the session wpm")
end

-- ---------------------------------------------------------------------------
-- (b) the run best is the max across sessions, never the latest
-- ---------------------------------------------------------------------------

function T.end_session_keeps_highest_wpm_across_run_sessions()
    local player = PlayerModel.new()

    runSession(player, { wpm = 30 })
    H.equal(player:getRunStats().bestWPM, 30)

    runSession(player, { wpm = 50 })
    H.equal(player:getRunStats().bestWPM, 50, "a faster later session did not raise the run best")

    runSession(player, { wpm = 40 })
    H.equal(player:getRunStats().bestWPM, 50, "a slower later session lowered the run best")
end

-- ---------------------------------------------------------------------------
-- (c) accuracy lands in runStats.bestAccuracy
-- ---------------------------------------------------------------------------

function T.end_session_tracks_best_accuracy_in_run_stats()
    local player = PlayerModel.new()

    runSession(player, { accuracy = 92 })
    H.equal(player:getRunStats().bestAccuracy, 92, "runStats.bestAccuracy did not record the session accuracy")

    runSession(player, { accuracy = 75 })
    H.equal(player:getRunStats().bestAccuracy, 92, "a worse later session lowered the run best accuracy")
end

-- ---------------------------------------------------------------------------
-- (d) freshRunStats() shape: the bests start absent, bumpMax creates them
-- ---------------------------------------------------------------------------

function T.fresh_run_stats_start_without_bests()
    local player = PlayerModel.new()
    local runStats = player:getRunStats()

    H.isType(runStats, "table")
    H.equal(runStats.bestWPM, nil, "a fresh run must not pre-seed bestWPM")
    H.equal(runStats.bestAccuracy, nil, "a fresh run must not pre-seed bestAccuracy")

    -- bumpMax creates the keys on first write instead of tripping over nil.
    runSession(player)
    H.hasKeys(player:getRunStats(), { "bestWPM", "bestAccuracy" },
        "endSession did not create the run best fields")
end

-- ---------------------------------------------------------------------------
-- (e) resetRunStats() clears them for the next run
-- ---------------------------------------------------------------------------

function T.reset_run_stats_clears_run_bests_and_counters()
    local player = PlayerModel.new()
    runSession(player, { wpm = 61, accuracy = 88 })
    H.equal(player:getRunStats().bestWPM, 61, "setup: run best not recorded")

    local reset = player:resetRunStats()

    H.equal(reset.bestWPM, nil, "resetRunStats left a bestWPM behind")
    H.equal(reset.bestAccuracy, nil, "resetRunStats left a bestAccuracy behind")
    H.equal(reset.keystrokes, 0, "resetRunStats did not reset keystrokes")
    H.equal(reset.mistakes, 0, "resetRunStats did not reset mistakes")
    H.equal(reset.correct, 0, "resetRunStats did not reset correct")
    H.equal(reset.moneyEarned, 0, "resetRunStats did not reset moneyEarned")
    H.equal(reset.roundsPlayed, 0, "resetRunStats did not reset roundsPlayed")
end

function T.reset_progress_clears_run_bests()
    local player = PlayerModel.new()
    -- resetProgress() saves; keep that write off the real save/player.lua.
    local path = "save/test_run_stats_reset.lua"
    player.savePath = path
    runSession(player, { wpm = 70, accuracy = 95 })

    player:resetProgress()

    H.equal(player:getRunStats().bestWPM, nil, "resetProgress left a run bestWPM behind")
    H.equal(player:getRunStats().bestAccuracy, nil, "resetProgress left a run bestAccuracy behind")
    H.equal(player.currentRound, 1, "resetProgress did not reset the round")

    love.filesystem.remove(path)
    love.filesystem.remove(PlayerModel.backupPathFor(path))
end

-- ---------------------------------------------------------------------------
-- Neighbors that must not change
-- ---------------------------------------------------------------------------

function T.lifetime_bests_still_track_alongside_run_bests()
    local player = PlayerModel.new()

    runSession(player, { wpm = 45, accuracy = 92 })

    H.equal(player:getStats().bestWPM, 45, "lifetime bestWPM stopped tracking")
    H.equal(player:getStats().bestAccuracy, 92, "lifetime bestAccuracy stopped tracking")

    runSession(player, { wpm = 30, accuracy = 60 })

    H.equal(player:getStats().bestWPM, 45, "lifetime bestWPM regressed")
    H.equal(player:getStats().bestAccuracy, 92, "lifetime bestAccuracy regressed")
    H.equal(player:getStats().totalSessions, 2, "lifetime totalSessions stopped tracking")
end

function T.run_counters_still_track_alongside_run_bests()
    local player = PlayerModel.new()

    runSession(player, { keystrokes = 120, mistakes = 3, correct = 117, moneyEarned = 8 })
    runSession(player, { keystrokes = 80, mistakes = 2, correct = 78, moneyEarned = 4 })

    local runStats = player:getRunStats()
    H.equal(runStats.keystrokes, 200, "runStats.keystrokes no longer accumulates")
    H.equal(runStats.mistakes, 5, "runStats.mistakes no longer accumulates")
    H.equal(runStats.correct, 195, "runStats.correct no longer accumulates")
    H.equal(runStats.moneyEarned, 12, "runStats.moneyEarned no longer accumulates")
    H.equal(runStats.roundsPlayed, 2, "runStats.roundsPlayed no longer accumulates")
end

-- The display path that motivated the fix: the game-over screen prefers
-- getRunStats(), so its best-WPM/accuracy reads must see the run's numbers.
function T.game_over_screen_reads_run_bests_through_stats_source()
    local player = PlayerModel.new()
    runSession(player, { wpm = 45, accuracy = 92 })

    local source = GameOverState.getStatsSource(player)
    H.equal(source, player:getRunStats(), "getStatsSource must prefer the run stats table")
    H.equal(GameOverState.readStat(source, "bestWPM", "wpm"), 45,
        "the game-over screen still reads a run best WPM of nil")
    H.equal(GameOverState.readStat(source, "accuracy", "bestAccuracy"), 92,
        "the game-over screen still reads a run accuracy of nil")
end

return T
