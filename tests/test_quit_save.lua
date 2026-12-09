-- tests/test_quit_save.lua
-- A finished round's money/stats/match history live only in the Context's
-- PlayerModel until some later screen happens to save. Closing the game on
-- the results screen must flush that dirty player, and the flush must not
-- load a player from disk just to save it.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")
local Context = require("modules/game/context")

local T = {}

-- One completed round, exactly as states/roundState.lua's onComplete drives
-- the model: endSession(stats) then addMoney(moneyEarned).
local ROUND_STATS = {
    keystrokes = 40,
    mistakes = 0,
    correct = 40,
    wpm = 50,
    accuracy = 100,
    longestStreak = 40,
    score = 44,
    moneyEarned = 22,
}

-- A player with one completed round, with save() stubbed to a call counter
-- that clears the dirty flag, so tests never touch the real save file.
local function playedRoundPlayer()
    local p = PlayerModel.new()
    local state = { saves = 0 }
    p.save = function(self)
        state.saves = state.saves + 1
        self.dirty = false
        return true
    end
    p:startSession()
    p:endSession(ROUND_STATS)
    p:addMoney(22)
    return p, state
end

function T.quitSave_dirty_player_is_flushed_once()
    Context.reset()
    local p, state = playedRoundPlayer()
    Context.setPlayer(p)

    local ok, err = pcall(function()
        H.equal(p.dirty, true, "a completed round must leave the player dirty")
        H.equal(state.saves, 0, "nothing should have saved before the flush")

        H.equal(Context.savePlayerIfDirty(), true,
            "savePlayerIfDirty must report true when it saves the dirty player")
        H.equal(state.saves, 1, "exactly one save expected")
        H.equal(p.dirty, false, "player must be clean after the flush")
    end)

    Context.reset()
    if not ok then error(err, 0) end
end

function T.quitSave_clean_player_is_not_saved_again()
    Context.reset()
    local p, state = playedRoundPlayer()
    p:save()
    Context.setPlayer(p)

    local ok, err = pcall(function()
        H.equal(state.saves, 1, "test setup: explicit save must have run once")
        H.equal(p.dirty, false, "test setup: explicit save must clear dirty")

        H.equal(Context.savePlayerIfDirty(), true,
            "a clean player still reports success (nothing lost)")
        H.equal(state.saves, 1, "a clean player must not be saved again")
    end)

    Context.reset()
    if not ok then error(err, 0) end
end

function T.quitSave_no_player_returns_false_without_loading()
    Context.reset()

    local origLoad = PlayerModel.load
    local loads = 0
    PlayerModel.load = function(path)
        loads = loads + 1
        return origLoad(path)
    end

    local ok, err = pcall(function()
        H.equal(Context.savePlayerIfDirty(), false,
            "savePlayerIfDirty with no player in the Context must return false")
        H.equal(loads, 0,
            "savePlayerIfDirty must not load a player from disk just to save it")
    end)

    PlayerModel.load = origLoad
    Context.reset()
    if not ok then error(err, 0) end
end

function T.quitSave_love_quit_flushes_dirty_player()
    Context.reset()
    local p, state = playedRoundPlayer()
    Context.setPlayer(p)

    local ok, err = pcall(function()
        local ret = love.quit()

        H.equal(state.saves, 1, "love.quit() must flush a dirty player exactly once")
        H.equal(p.dirty, false, "love.quit() left the player dirty")
        H.isTrue(ret == false or ret == nil,
            "love.quit() must still let the game close, returned " .. tostring(ret))
    end)

    Context.reset()
    if not ok then error(err, 0) end
end

return T
