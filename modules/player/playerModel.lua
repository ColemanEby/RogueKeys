-- modules/player/playerModel.lua
-- Player model with improved file handling for reliable stat tracking

local FileManager = require("modules/util/fileManager")
local ConfigManager = require("engine/configManager")
local KeyboardModel = require("modules/keyboard/keyboardModel")
local Serialize = require("modules/util/serialize")
local Steam = require("modules/steam/steam")

local PlayerModel = {}
PlayerModel.__index = PlayerModel

-- Stats screens and the WPM-over-time graph both want real history depth.
PlayerModel.MAX_MATCH_HISTORY = 100

local SAVE_PATH = "save/player.lua"

-- Exposed publicly so callers (and tests) that need to know which stat keys
-- exist don't have to hand-maintain a second copy of this list.
PlayerModel.STAT_FIELDS = {
    "totalPlayTime", "totalSessions", "totalKeystrokes",
    "totalMistakes", "totalCorrect", "bestAPM",
    "bestWPM", "bestAccuracy", "bestStreak",
    "roundsWithoutError", "perfectRounds",
    "moneyEarned", "moneySpent"
}

function PlayerModel.backupPathFor(path)
    return (path:gsub("%.lua$", "_backup.lua"))
end

-- Bump t[key] to value if value is present and larger than the current max.
-- Returns true when the max was raised, false otherwise, so callers can tell
-- a record beat apart from a mere session.
local function bumpMax(t, key, value)
    if value and value > (t[key] or 0) then
        t[key] = value
        return true
    end
    return false
end

-- Per-run counters, distinct from the lifetime `stats` table. Reset whenever
-- a fresh roguelite run begins (see resetProgress/resetRunStats).
local function freshRunStats()
    return {
        keystrokes = 0,
        mistakes = 0,
        correct = 0,
        score = 0,
        bestStreak = 0,
        moneyEarned = 0,
        roundsPlayed = 0,
        pausedRounds = 0,
    }
end

-- Collapse a possibly-sparse matchHistory table (holes from a corrupted or
-- legacy save) into a dense, order-preserving array. Non-table entries are
-- dropped rather than allowed to throw out of PlayerModel.load.
local function loadMatchHistory(raw)
    local result = {}
    if type(raw) ~= "table" then return result end

    local function appendIfTable(match)
        if type(match) == "table" then
            result[#result + 1] = {
                timestamp = match.timestamp or 0,
                wpm = match.wpm or 0,
                accuracy = match.accuracy or 0,
                keystrokes = match.keystrokes or 0,
                mistakes = match.mistakes or 0,
                apm = match.apm or 0,
                moneyEarned = match.moneyEarned or 0,
                paused = match.paused == true,
            }
        end
    end

    -- Fast path: our own save() always writes a dense array, so a single
    -- ipairs pass covers every history this module itself produces.
    local seen = 0
    for i, match in ipairs(raw) do
        appendIfTable(match)
        seen = i
    end

    -- ipairs stops at the first hole. A corrupted or pre-migration save can
    -- still be sparse, so sweep any remaining numeric keys in order.
    local maxIndex = seen
    for k in pairs(raw) do
        if type(k) == "number" and k > maxIndex then
            maxIndex = k
        end
    end

    for i = seen + 1, maxIndex do
        appendIfTable(raw[i])
    end

    return result
end

-- Create a new player model
function PlayerModel.new()
    local self = setmetatable({}, PlayerModel)

    -- Player economy and progression
    local startingMoney = 50

    -- Try to get from config, default to 50 if not available
    local configSuccess, configMoney = pcall(function()
        return ConfigManager:get("progression.startingMoney", 50)
    end)

    if configSuccess and configMoney then
        startingMoney = configMoney
    end
    self.totalMoney = startingMoney
    self.level = 1
    self.currentRound = 1
    self.maxRoundReached = 1
    self.matchHistory = {}
    self.dirty = false
    self.savePath = SAVE_PATH

    -- Player equipment - with error handling
    local keyboardSuccess, keyboard = pcall(function()
        return KeyboardModel.new("qwerty")
    end)

    if keyboardSuccess and keyboard then
        self.keyboard = keyboard
    else
        print("PlayerModel: Failed to create keyboard model, using minimal fallback")
        -- Create a minimal keyboard model directly
        self.keyboard = {
            layoutType = "qwerty",
            name = "Fallback Keyboard",
            description = "Fallback keyboard for error recovery",
            multiplier = 1.0,
            upgrades = {},

            -- Add minimal required methods
            upgradeKey = function(self, key, bonus)
                key = string.lower(key)
                self.upgrades[key] = (self.upgrades[key] or 0) + bonus
                return self.upgrades[key]
            end,
            isKeyUpgraded = function(self, key)
                key = string.lower(key)
                return self.upgrades[key] ~= nil and self.upgrades[key] > 0
            end,
            getKeyBonus = function(self, key)
                key = string.lower(key)
                return self.upgrades[key] or 0
            end,
            getTotalMultiplier = function(self)
                return self.multiplier
            end,
            serialize = function(self)
                return {
                    layoutType = self.layoutType,
                    name = self.name,
                    description = self.description,
                    multiplier = self.multiplier,
                    upgrades = self.upgrades
                }
            end
        }
        setmetatable(self.keyboard, {__index = self.keyboard})
    end

    self.selectedKeyboardLayout = "qwerty"

    -- Player stats (lifetime totals)
    self.stats = {
        totalPlayTime = 0,
        totalSessions = 0,
        totalKeystrokes = 0,
        totalMistakes = 0,
        totalCorrect = 0,
        bestAPM = 0,
        bestWPM = 0,
        bestAccuracy = 0,
        bestStreak = 0,
        roundsWithoutError = 0,
        perfectRounds = 0,
        moneyEarned = 0,
        moneySpent = 0
    }

    -- Per-run stats, reset at the start of each roguelite run
    self.runStats = freshRunStats()

    -- Session tracking
    self.sessionStartTime = 0
    self.isInSession = false

    return self
end

-- Start tracking a new typing session
function PlayerModel:startSession()
    self.isInSession = true
    self.sessionStartTime = love.timer.getTime()
    self.sessionPausedAt = nil
end

-- Exclude paused wall-clock time from the session timer. A second pause
-- during the same pause does not move the mark; a pause outside a session
-- does nothing.
function PlayerModel:pauseSession()
    if self.isInSession and not self.sessionPausedAt then
        self.sessionPausedAt = love.timer.getTime()
    end
end

-- Credit the paused span back onto the session start so the pause is not
-- counted in totalPlayTime. A resume without a matching pause is a no-op.
function PlayerModel:resumeSession()
    if self.sessionPausedAt then
        self.sessionStartTime = self.sessionStartTime + (love.timer.getTime() - self.sessionPausedAt)
        self.sessionPausedAt = nil
    end
end

-- End the current session and record stats. Does not save to disk itself --
-- callers finish a batch of mutations (endSession + addMoney is the common
-- pair) and then call save() once. Use saveIfDirty() as a safety net.
function PlayerModel:endSession(sessionStats)
    if not self.isInSession then
        print("PlayerModel: Warning - endSession called when not in session")
        return false
    end

    self.isInSession = false
    local sessionTime = (self.sessionPausedAt or love.timer.getTime()) - self.sessionStartTime
    self.sessionPausedAt = nil

    self.stats.totalPlayTime = (self.stats.totalPlayTime or 0) + sessionTime
    self.stats.totalSessions = (self.stats.totalSessions or 0) + 1
    if self.stats.totalSessions == 100 then
        Steam.unlockAchievement("HUNDRED_SESSIONS")
    end

    if sessionStats then
        local matchData = {}

        if type(sessionStats.keystrokes) == "number" then
            self.stats.totalKeystrokes = (self.stats.totalKeystrokes or 0) + sessionStats.keystrokes
            self.runStats.keystrokes = (self.runStats.keystrokes or 0) + sessionStats.keystrokes
            matchData.keystrokes = sessionStats.keystrokes
        end

        if type(sessionStats.mistakes) == "number" then
            self.stats.totalMistakes = (self.stats.totalMistakes or 0) + sessionStats.mistakes
            self.runStats.mistakes = (self.runStats.mistakes or 0) + sessionStats.mistakes
            matchData.mistakes = sessionStats.mistakes
        end

        if type(sessionStats.correct) == "number" then
            self.stats.totalCorrect = (self.stats.totalCorrect or 0) + sessionStats.correct
            self.runStats.correct = (self.runStats.correct or 0) + sessionStats.correct
        end

        if sessionStats.apm then matchData.apm = sessionStats.apm end
        bumpMax(self.stats, "bestAPM", sessionStats.apm)

        if sessionStats.wpm then matchData.wpm = sessionStats.wpm end
        local oldBestWPM = self.stats.bestWPM or 0
        if bumpMax(self.stats, "bestWPM", sessionStats.wpm) then
            self.runStats.newBestWPM = true
        end
        bumpMax(self.runStats, "bestWPM", sessionStats.wpm)
        local newBestWPM = self.stats.bestWPM or 0
        if oldBestWPM < 60 and newBestWPM >= 60 then
            Steam.unlockAchievement("WPM_60")
        end
        if oldBestWPM < 100 and newBestWPM >= 100 then
            Steam.unlockAchievement("WPM_100")
        end
        if oldBestWPM < 150 and newBestWPM >= 150 then
            Steam.unlockAchievement("WPM_150")
        end

        if sessionStats.accuracy then matchData.accuracy = sessionStats.accuracy end
        if bumpMax(self.stats, "bestAccuracy", sessionStats.accuracy) then
            self.runStats.newBestAccuracy = true
        end
        bumpMax(self.runStats, "bestAccuracy", sessionStats.accuracy)

        if bumpMax(self.stats, "bestStreak", sessionStats.longestStreak) then
            self.runStats.newBestStreak = true
        end
        bumpMax(self.runStats, "bestStreak", sessionStats.longestStreak)

        if sessionStats.score and type(sessionStats.score) == "number" then
            self.runStats.score = (self.runStats.score or 0) + sessionStats.score
        end

        -- Accuracy surgeon: 100% accuracy over 100+ keystrokes in one round.
        if sessionStats.accuracy == 100 and (sessionStats.keystrokes or 0) >= 100 then
            Steam.unlockAchievement("ACCURACY_SURGEON")
        end

        -- Perfect round: no mistakes across at least one keystroke, and the
        -- round must actually have been typed to its end -- a round ended by
        -- the clock is not a perfect round. `~= false` keeps hand-built stats
        -- tables without the field behaving as before.
        if sessionStats.mistakes == 0 and (sessionStats.keystrokes or 0) > 0
            and sessionStats.textCompleted ~= false then
            self.stats.roundsWithoutError = (self.stats.roundsWithoutError or 0) + 1
            self.stats.perfectRounds = (self.stats.perfectRounds or 0) + 1
            Steam.unlockAchievement("PERFECT_ROUND")
            if self.stats.perfectRounds >= 5 then
                Steam.unlockAchievement("FIVE_PERFECT_ROUNDS")
            end
        end

        if type(sessionStats.moneyEarned) == "number" then
            matchData.moneyEarned = sessionStats.moneyEarned
            local oldMoneyEarned = self.stats.moneyEarned or 0
            self.stats.moneyEarned = (self.stats.moneyEarned or 0) + sessionStats.moneyEarned
            self.runStats.moneyEarned = (self.runStats.moneyEarned or 0) + sessionStats.moneyEarned
            if oldMoneyEarned < 1000 and self.stats.moneyEarned >= 1000 then
                Steam.unlockAchievement("MONEY_1000")
            end
        end

        self.runStats.roundsPlayed = (self.runStats.roundsPlayed or 0) + 1
        matchData.paused = sessionStats.paused == true
        if matchData.paused then
            self.runStats.pausedRounds = (self.runStats.pausedRounds or 0) + 1
        end

        matchData.timestamp = os.time()
        self:addMatchToHistory(matchData)
    else
        print("PlayerModel: Warning - No session stats provided")
    end

    Steam.store()
    self:markDirty()
    return true
end

-- Insert newest-first and trim from the tail (oldest) once over the cap.
function PlayerModel:addMatchToHistory(matchData)
    table.insert(self.matchHistory, 1, matchData)

    while #self.matchHistory > PlayerModel.MAX_MATCH_HISTORY do
        table.remove(self.matchHistory)
    end
end

-- Mark the model as having unsaved changes. save() clears this; saveIfDirty()
-- checks it so a caller that forgets to save explicitly doesn't lose data.
function PlayerModel:markDirty()
    self.dirty = true
end

-- Credit the wallet (totalMoney) only. The lifetime stats.moneyEarned and the
-- run-scoped runStats.moneyEarned are bumped by endSession() in the same
-- onComplete flow (see states/roundState.lua); bumping them here too
-- double-counted every round's earnings.
function PlayerModel:addMoney(amount)
    if not amount or type(amount) ~= "number" or amount <= 0 then
        return self.totalMoney
    end

    self.totalMoney = self.totalMoney + amount
    self:markDirty()

    return self.totalMoney
end

-- Spend money (returns true if successful)
function PlayerModel:spendMoney(amount)
    if not amount or type(amount) ~= "number" or amount <= 0 then
        return false
    end

    if self.totalMoney >= amount then
        self.totalMoney = self.totalMoney - amount
        self.stats.moneySpent = (self.stats.moneySpent or 0) + amount
        self:markDirty()

        return true
    end
    return false
end

-- Change the player's keyboard, carrying existing upgrades and installed
-- items across the swap. KeyboardModel.new() always starts with empty
-- upgrades and empty installedItems, so without this a layout change
-- silently destroyed every key upgrade and every purchased item the player
-- owned. installedItems are keyed by character value, not physical position,
-- so a QWERTY->Dvorak swap keeps each item on the same letter.
function PlayerModel:changeKeyboard(keyboardLayout)
    if not keyboardLayout then return self.keyboard end

    local previousUpgrades = self.keyboard and self.keyboard.upgrades
    local previousInstalledItems = self.keyboard and self.keyboard.installedItems

    local success, keyboard = pcall(function()
        return KeyboardModel.new(keyboardLayout)
    end)

    if success and keyboard then
        if type(previousUpgrades) == "table" then
            for key, bonus in pairs(previousUpgrades) do
                keyboard.upgrades[key] = bonus
            end
        end

        if type(previousInstalledItems) == "table" then
            for _, item in ipairs(previousInstalledItems) do
                -- One malformed row (hand-edited save) must not cost the
                -- player every other item on the board.
                local ok, err = pcall(function() keyboard:installItem(item) end)
                if not ok then
                    print("PlayerModel: skipped malformed installed item on layout change: " .. tostring(err))
                end
            end
        end

        self.selectedKeyboardLayout = keyboardLayout
        self.keyboard = keyboard
        print("PlayerModel: Changed keyboard to " .. keyboardLayout)

        -- Save after keyboard changes
        self:save()

        return self.keyboard
    else
        print("PlayerModel: Failed to change keyboard, keeping current one")
        return self.keyboard
    end
end

-- Calculate the required score for the current round. The active run owns the
-- score gate (modules/game/run.lua adds a per-endless-tier multiplier on top
-- of the same base curve), so roundState, the results screens and the
-- game-over gate must all read through it. The require is lazy and pcall'd,
-- and the method is duck-typed, so standalone models and bare-table runs keep
-- falling back to the legacy curve.
function PlayerModel:getRequiredScore()
    local contextLoaded, Context = pcall(require, "modules/game/context")
    local run = contextLoaded and type(Context) == "table" and Context.run or nil
    if run and type(run.getRequiredScore) == "function" then
        return run:getRequiredScore(self.currentRound)
    end

    local baseRequirement = 20
    local scaleFactor = 1.2

    -- Try to get from config
    local configSuccess, configBase = pcall(function()
        return ConfigManager:get("progression.baseRequiredScore", 20)
    end)

    if configSuccess and configBase then
        baseRequirement = configBase
    end

    local scaleSuccess, configScale = pcall(function()
        return ConfigManager:get("progression.roundDifficultyScale", 1.2)
    end)

    if scaleSuccess and configScale then
        scaleFactor = configScale
    end

    return math.floor(baseRequirement * (self.currentRound ^ scaleFactor))
end

-- Advance to the next round if score is sufficient
function PlayerModel:advanceRound(score)
    if not score or type(score) ~= "number" then
        return false
    end

    local requiredScore = self:getRequiredScore()

    if score >= requiredScore then
        self.currentRound = self.currentRound + 1

        -- Update max round reached
        if self.currentRound > self.maxRoundReached then
            self.maxRoundReached = self.currentRound
            self.runStats.newMaxRound = true
        end

        -- Save after advancing round
        self:save()
        return true
    end

    return false
end

-- Reset progress (e.g., after game over) and start a fresh run's stats.
function PlayerModel:resetProgress()
    self.currentRound = 1
    self:resetRunStats()
    self:save()
    return self.currentRound
end

-- Get difficulty based on current round
function PlayerModel:getCurrentDifficulty()
    if self.currentRound < 3 then
        return "easy"
    elseif self.currentRound < 7 then
        return "medium"
    else
        return "hard"
    end
end

-- Get complete lifetime stats
function PlayerModel:getStats()
    return self.stats
end

function PlayerModel:getMatchHistory()
    return self.matchHistory
end

-- Per-run stats: reset at the start of a run, consumed by the run summary /
-- game-over screen and the run mutator system.
function PlayerModel:getRunStats()
    return self.runStats
end

function PlayerModel:resetRunStats()
    self.runStats = freshRunStats()
    return self.runStats
end

-- Save method. Callers invoke this explicitly after a batch of mutations;
-- addMoney/spendMoney only mark the model dirty so a completed round does not
-- trigger multiple full serializations + disk writes.
-- `path` is an optional one-off override; normally this writes to whatever
-- path the player was loaded from (self.savePath), so callers never need to
-- thread a path through every mutator that happens to save.
function PlayerModel:save(path)
    path = path or self.savePath or SAVE_PATH

    -- Prepare data structure for serialization
    local data = {
        totalMoney = self.totalMoney,
        level = self.level,
        currentRound = self.currentRound,
        maxRoundReached = self.maxRoundReached,
        selectedKeyboardLayout = self.selectedKeyboardLayout,
        matchHistory = self.matchHistory,
        stats = self.stats
    }

    -- Safely serialize keyboard
    local keyboardSuccess, serializedKeyboard = pcall(function()
        return self.keyboard:serialize()
    end)

    if keyboardSuccess and serializedKeyboard then
        data.keyboard = serializedKeyboard
    else
        print("PlayerModel: Warning - Failed to serialize keyboard")
        -- Create minimal keyboard data
        data.keyboard = {
            layoutType = self.selectedKeyboardLayout or "qwerty",
            name = "Backup Keyboard",
            multiplier = 1.0,
            upgrades = {}
        }
    end

    -- Serialize to string. Unlike the old hand-rolled serializer, a failure
    -- here does NOT get papered over with a partial write -- it fails loudly
    -- and leaves the on-disk save untouched.
    local serialized, encodeErr = Serialize.encode(data)
    if not serialized then
        print("PlayerModel: ERROR - Failed to serialize player data: " .. tostring(encodeErr))
        return false
    end

    -- Ensure save directory exists
    FileManager.ensureDirectoryExists("save")

    -- Roll the last good save into the backup before overwriting the primary,
    -- so a primary cut short by a crash still has a decodable copy behind it.
    -- Only content that still decodes is ever copied, which keeps a damaged
    -- primary from clobbering a good backup, and the first save of a new name
    -- creates no backup at all.
    local previous = FileManager.loadFromFile(path)
    if previous and type(Serialize.decode(previous)) == "table" then
        FileManager.saveToFile(PlayerModel.backupPathFor(path), previous)
    end

    -- Try to save using FileManager
    local success = FileManager.saveToFile(path, serialized)

    if not success then
        print("PlayerModel: ERROR - Failed to save player data")

        -- Try a last resort direct save
        local directSuccess = love.filesystem.write(PlayerModel.backupPathFor(path), serialized)
        if directSuccess then
            print("PlayerModel: Created backup save file instead")
            self.dirty = false
            return true
        end

        return false
    end

    self.dirty = false
    return true
end

-- Safety net for callers that mutate the model (addMoney/spendMoney) without
-- following up with an explicit save() -- no data is lost, but a run of
-- mutations still only costs one disk write.
function PlayerModel:saveIfDirty(path)
    if not self.dirty then return true end
    return self:save(path)
end

-- Shallow copy of a library table. A copy rather than the original, so a chunk
-- run against it can never write through to the real shared table.
local function shallowCopyLibrary(lib)
    local copy = {}
    for k, v in pairs(lib) do copy[k] = v end
    return copy
end

-- The whitelist environment the legacy chunk runs in. A plain load() would
-- hand a save file the whole game (os, io, love, require, every module table),
-- which lets a damaged or hand-edited save reach the operating system and set
-- stray globals in the running game. Anything outside this list raises inside
-- the decoder's pcall. Copy the libraries because legacy saves may modify them.
local function legacySaveEnvironment()
    return {
        tonumber = tonumber,
        tostring = tostring,
        math = shallowCopyLibrary(math),
        string = shallowCopyLibrary(string),
    }
end

-- Return the data and migration flag, or a reason if the save is unreadable.
local function decodeSaveContent(content, readErr)
    if not content then return nil, false, readErr end

    -- Current format: a sandboxed, serpent-produced chunk.
    local data = Serialize.decode(content)
    if type(data) == "table" then
        return data, false
    end

    -- Fall back to the legacy hand-rolled format so an old save is never lost.
    -- The chunk is plain Lua written without a sandbox, so it runs against a
    -- whitelist environment instead of the live global table. Re-saved by the
    -- caller so this only ever has to happen once per file.
    local legacyData, err = Serialize.decodeInEnvironment(content, legacySaveEnvironment())
    return legacyData, legacyData ~= nil, err
end

-- When the primary cannot be loaded, return its diagnostic alongside the
-- player recovered from backup (or the fresh player if both reads failed).
function PlayerModel.load(path)
    path = path or SAVE_PATH

    -- First try the primary save file; fall back to the backup whenever the
    -- primary is missing or unreadable (a crash can leave it truncated into
    -- something that no longer decodes).
    local data, migrated, loadErr = decodeSaveContent(FileManager.loadFromFile(path))
    if type(data) ~= "table" then
        loadErr = path .. ": " .. loadErr
        local backupPath = PlayerModel.backupPathFor(path)
        local backupErr
        data, migrated, backupErr = decodeSaveContent(FileManager.loadFromFile(backupPath))
        if backupErr then loadErr = loadErr .. "; " .. backupPath .. ": " .. backupErr end
        print("PlayerModel: " .. loadErr)
    end

    -- Corrupt, truncated or simply absent save: fall back to a fresh player
    -- rather than throwing out of PlayerModel.load. Still bind savePath so
    -- any future save() from this instance lands at the path it was asked
    -- for.
    if type(data) ~= "table" then
        print("PlayerModel: Save file is unreadable, starting a fresh player")
        local player = PlayerModel.new()
        player.savePath = path
        return player, loadErr
    end

    -- Create a new player model
    local player = PlayerModel.new()
    player.savePath = path

    -- Apply saved data with safety checks
    if type(data.totalMoney) == "number" then
        player.totalMoney = data.totalMoney
    end

    if type(data.level) == "number" then
        player.level = data.level
    end

    if type(data.currentRound) == "number" then
        player.currentRound = data.currentRound
    end

    if type(data.maxRoundReached) == "number" then
        player.maxRoundReached = data.maxRoundReached
    end

    if type(data.selectedKeyboardLayout) == "string" then
        player.selectedKeyboardLayout = data.selectedKeyboardLayout
    end

    -- Load keyboard data with error handling
    if type(data.keyboard) == "table" then
        local keyboardSuccess, keyboard = pcall(function()
            return KeyboardModel.deserialize(data.keyboard)
        end)

        if keyboardSuccess and keyboard then
            player.keyboard = keyboard
        else
            print("PlayerModel: Failed to deserialize keyboard, using default")
            player.keyboard = KeyboardModel.new(player.selectedKeyboardLayout)
        end
    elseif player.selectedKeyboardLayout ~= "qwerty" then
        -- No keyboard block saved, but a non-default layout was selected --
        -- rebuild it rather than silently keep the qwerty default.
        local success, keyboard = pcall(KeyboardModel.new, player.selectedKeyboardLayout)
        if success and keyboard then
            player.keyboard = keyboard
        end
    end

    -- Load stats with safety checks -- fields missing from an older save
    -- keep whatever PlayerModel.new() already initialized them to.
    if type(data.stats) == "table" then
        for _, statName in ipairs(PlayerModel.STAT_FIELDS) do
            if type(data.stats[statName]) == "number" then
                player.stats[statName] = data.stats[statName]
            end
        end
    end

    -- A hand-edited or damaged save can put the player on impossible values:
    -- round 0 (a score gate of 0), half rounds, infinity/NaN, a maxRoundReached
    -- below the round actually being played, or negative money/stats.
    -- getRequiredScore() is math.floor(20 * currentRound ^ 1.2), so only whole
    -- rounds from 1 up make sense. Clamp everything back into a playable range
    -- now that every field above has been copied onto `player`.
    local function isFinite(v)
        return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
    end

    local function cleanRound(v)
        if not isFinite(v) or v < 1 then return 1 end
        return math.floor(v)
    end

    player.currentRound = cleanRound(player.currentRound)
    player.maxRoundReached = math.max(cleanRound(player.maxRoundReached), player.currentRound)

    if not isFinite(player.totalMoney) or player.totalMoney < 0 then
        player.totalMoney = 0
    end

    for _, statName in ipairs(PlayerModel.STAT_FIELDS) do
        if not isFinite(player.stats[statName]) or player.stats[statName] < 0 then
            player.stats[statName] = 0
        end
    end

    player.matchHistory = loadMatchHistory(data.matchHistory)

    if migrated then
        print("PlayerModel: Migrated legacy save format")
        player.dirty = true
        player:save()
    end

    return player, loadErr
end

return PlayerModel
