-- tests/test_save_backup.lua
-- Rolling-backup tests for PlayerModel save/load: every save that overwrites
-- a decodable primary parks the previous good save in the `_backup` file, and
-- a damaged (crash-truncated) primary loads from that backup instead of
-- starting the player from zero.
--
-- Uses the real love.filesystem save dir (no stubs). Every case gets its own
-- scratch save name and removes both the save and its backup before and after
-- itself, so a second run of the suite sees exactly the same state as the
-- first one (a leftover backup from run one must never be loadable here).

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")
local Serialize = require("modules/util/serialize")

local T = {}

-- A save cut short by a crash: valid prefix, undecodable whole.
local DAMAGED = "return { totalMoney = 50, keyboard = { upg"

local function scratchPath(name)
    return "save/test_save_backup_" .. name .. ".lua"
end

local function cleanup(path, backup)
    love.filesystem.remove(path)
    love.filesystem.remove(backup)
end

-- Runs fn(path, backup) with a fresh scratch pair, guaranteeing cleanup runs
-- even when the body raises.
local function withScratch(name, fn)
    local path = scratchPath(name)
    local backup = PlayerModel.backupPathFor(path)
    cleanup(path, backup)
    local ok, err = pcall(fn, path, backup)
    cleanup(path, backup)
    if not ok then error(err, 0) end
end

-- A player saved at round n, then returned for further mutation.
local function saveAtRound(path, n)
    local p = PlayerModel.new()
    p.currentRound = n
    H.isTrue(p:save(path), "save at round " .. n .. " must report success")
    return p
end

-- The round recorded inside the save file `name`, read straight off disk.
local function roundIn(name)
    return Serialize.decode(love.filesystem.read(name)).currentRound
end

-- save round 5, then round 6 on top of it.
local function twoSaves(path)
    local p = saveAtRound(path, 5)
    p.currentRound = 6
    H.isTrue(p:save(path), "second save must report success")
end

function T.saveBackup_second_save_keeps_the_previous_good_save()
    withScratch("second_save", function(path, backup)
        twoSaves(path)

        H.isTrue(love.filesystem.getInfo(backup) ~= nil,
            "the second save must leave a backup of the previous save")
        H.equal(roundIn(backup), 5, "backup must hold the previous good save")
        H.equal(roundIn(path), 6, "primary must hold the newest save")
    end)
end

function T.saveBackup_damaged_primary_loads_from_the_backup()
    withScratch("damaged_primary", function(path, backup)
        twoSaves(path)
        H.isTrue(love.filesystem.write(path, DAMAGED), "test setup: primary must be damaged")

        local loaded = H.succeeds(function() return PlayerModel.load(path) end,
            "a damaged primary must not throw out of PlayerModel.load")

        H.equal(loaded.currentRound, 5, "a damaged primary must load the backup, not start from zero")
        H.equal(loaded.savePath, path, "the loaded player must stay bound to the primary path")
    end)
end

function T.saveBackup_both_files_damaged_gives_a_fresh_player()
    withScratch("both_damaged", function(path, backup)
        H.isTrue(love.filesystem.write(path, DAMAGED))
        H.isTrue(love.filesystem.write(backup, DAMAGED))

        local loaded = H.succeeds(function() return PlayerModel.load(path) end,
            "two damaged files must not throw out of PlayerModel.load")

        H.equal(loaded.currentRound, 1, "no readable save anywhere must give a fresh player")
    end)
end

function T.saveBackup_first_save_creates_no_backup()
    withScratch("first_save", function(path, backup)
        saveAtRound(path, 5)

        H.isTrue(love.filesystem.getInfo(backup) == nil,
            "the first save of a new name must create no backup")
    end)
end

function T.saveBackup_damaged_primary_is_never_copied_over_a_good_backup()
    withScratch("damaged_kept_out", function(path, backup)
        twoSaves(path)
        H.isTrue(love.filesystem.write(path, DAMAGED), "test setup: primary must be damaged")

        local loaded = PlayerModel.load(path)
        loaded.currentRound = 7
        H.isTrue(loaded:save(path), "save after a damaged-primary load must report success")

        H.equal(roundIn(backup), 5, "a damaged primary must never overwrite a good backup")
        H.equal(roundIn(path), 7, "primary must hold the newest save")
    end)
end

function T.saveBackup_healthy_primary_still_wins_over_the_backup()
    withScratch("healthy_primary", function(path, backup)
        twoSaves(path)

        H.equal(PlayerModel.load(path).currentRound, 6,
            "a healthy primary must win over the older backup")
    end)
end

return T
