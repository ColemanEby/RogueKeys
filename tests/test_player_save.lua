-- tests/test_player_save.lua
-- Save/load integrity tests for modules/player/playerModel.lua.
--
-- IMPORTANT: love.filesystem's save directory is the real, shared LOVE save
-- dir for the "RogueKeys" identity (see conf.lua) -- the same one the actual
-- game reads and writes. Every test here uses a scratch path distinct from
-- save/player.lua and cleans it (and its backup) up afterward, so running
-- this suite never touches a real player's progress.

local H = require("tests/helpers")
local PlayerModel = require("modules/player/playerModel")
local Serialize = require("modules/util/serialize")

local T = {}

local function scratchPath(name)
    return "save/test_player_save_" .. name .. ".lua"
end

local function cleanup(path)
    love.filesystem.remove(path)
    love.filesystem.remove(PlayerModel.backupPathFor(path))
end

-- Runs fn(path) with a fresh scratch path, guaranteeing cleanup runs even if
-- the test body raises.
local function withScratch(name, fn)
    local path = scratchPath(name)
    cleanup(path)
    local ok, err = pcall(fn, path)
    cleanup(path)
    if not ok then error(err, 0) end
end

function T.save_load_round_trip_preserves_core_fields()
    withScratch("roundtrip", function(path)
        local player = PlayerModel.new()
        player:addMoney(500)
        player.currentRound = 4
        player.maxRoundReached = 4
        player.keyboard:upgradeKey("e", 0.3)
        player.stats.totalKeystrokes = 1234
        player.stats.bestWPM = 87

        H.isTrue(player:save(path), "save should report success")

        local loaded = PlayerModel.load(path)

        H.equal(loaded.totalMoney, player.totalMoney, "money did not round-trip")
        H.equal(loaded.currentRound, 4, "round did not round-trip")
        H.equal(loaded.maxRoundReached, 4, "maxRoundReached did not round-trip")
        H.near(loaded.keyboard:getKeyBonus("e"), 0.3, 1e-6, "keyboard upgrade did not round-trip")
        H.equal(loaded.stats.totalKeystrokes, 1234, "stat did not round-trip")
        H.equal(loaded.stats.bestWPM, 87, "stat did not round-trip")
    end)
end

function T.match_history_preserves_order_newest_first()
    withScratch("order", function(path)
        local player = PlayerModel.new()
        for i = 1, 5 do
            player:addMatchToHistory({ timestamp = 1000 + i, wpm = i * 10 })
        end

        H.isTrue(player:save(path))
        local loaded = PlayerModel.load(path)
        local history = loaded:getMatchHistory()

        H.equal(#history, 5, "history length changed across save/load")
        -- addMatchToHistory inserts at position 1, so the last one added
        -- (timestamp 1005) must be first, and order must be strictly descending.
        for i = 1, 5 do
            H.equal(history[i].timestamp, 1000 + (5 - i + 1), "history order lost at index " .. i)
        end
    end)
end

function T.match_history_capped_and_oldest_dropped()
    withScratch("cap", function(path)
        local player = PlayerModel.new()
        for i = 1, PlayerModel.MAX_MATCH_HISTORY + 5 do
            player:addMatchToHistory({ timestamp = i })
        end

        H.equal(#player.matchHistory, PlayerModel.MAX_MATCH_HISTORY, "history was not capped")
        H.equal(player.matchHistory[1].timestamp, PlayerModel.MAX_MATCH_HISTORY + 5,
            "newest entry should be at the front")

        for _, entry in ipairs(player.matchHistory) do
            H.isTrue(entry.timestamp > 5, "an entry older than the cap survived")
        end

        H.isTrue(player:save(path))
        local loaded = PlayerModel.load(path)
        H.equal(#loaded:getMatchHistory(), PlayerModel.MAX_MATCH_HISTORY,
            "cap was not preserved across save/load")
    end)
end

function T.legacy_format_save_is_migrated_without_losing_data()
    withScratch("legacy", function(path)
        -- Mimics a pre-serpent save. It's plain, valid Lua -- the old
        -- hand-rolled serializer's bug was silent misindexing, not invalid
        -- syntax -- so to deterministically exercise the "decode fails,
        -- legacy load succeeds" fallback we reference real globals
        -- (tostring/tonumber) that resolve under an unsandboxed load() but
        -- not under Serialize.decode's empty sandbox environment. That is
        -- exactly the gap the fallback covers.
        local legacyContent = [[
return {
    totalMoney = tonumber(tostring(275)),
    currentRound = 4,
    maxRoundReached = 4,
    selectedKeyboardLayout = "qwerty",
    matchHistory = {
        { timestamp = 1000, wpm = 42, accuracy = 91, keystrokes = 200, mistakes = 5, apm = 60, moneyEarned = 12 },
    },
    stats = {
        totalKeystrokes = 900,
        totalSessions = 3,
    },
    keyboard = {
        layoutType = "qwerty",
        name = "Legacy Keyboard",
        multiplier = 1.0,
        upgrades = { e = 0.2, t = 0.1 },
    },
}
]]

        H.isTrue(Serialize.decode(legacyContent) == nil,
            "test setup is broken: legacy content must NOT decode under the sandbox")

        love.filesystem.write(path, legacyContent)

        local player = PlayerModel.load(path)

        H.equal(player.totalMoney, 275, "legacy totalMoney lost")
        H.equal(player.currentRound, 4, "legacy currentRound lost")
        H.equal(player.stats.totalKeystrokes, 900, "legacy stat lost")
        H.near(player.keyboard:getKeyBonus("e"), 0.2, 1e-6, "legacy upgrade lost")
        H.equal(#player.matchHistory, 1, "legacy match history lost")
        H.equal(player.matchHistory[1].wpm, 42, "legacy match history content lost")

        -- The migration must have rewritten the file in the new, decodable format.
        local resaved = love.filesystem.read(path)
        local decoded = Serialize.decode(resaved)
        H.isTrue(decoded ~= nil, "migrated save was not rewritten in the new format")
        H.equal(decoded.totalMoney, 275)
    end)
end

function T.corrupt_or_truncated_save_falls_back_to_fresh_player()
    withScratch("corrupt", function(path)
        love.filesystem.write(path, "return { totalMoney = 50, keyboard = { upgrades = ")

        local player = H.succeeds(function() return PlayerModel.load(path) end,
            "a corrupt save file must not throw out of PlayerModel.load")

        H.isTrue(player ~= nil)
        H.equal(player.currentRound, 1, "fresh player should start at round 1")
        H.equal(type(player.totalMoney), "number")
    end)
end

function T.hostile_strings_round_trip()
    withScratch("hostile", function(path)
        local player = PlayerModel.new()
        player.keyboard.name = 'He said "hi"\nwith a\\backslash'
        player.keyboard.description = "line1\r\nline2\\tab? ]]==]"

        H.isTrue(player:save(path))
        local loaded = PlayerModel.load(path)

        H.equal(loaded.keyboard.name, player.keyboard.name, "quotes/newline/backslash string corrupted")
        H.equal(loaded.keyboard.description, player.keyboard.description, "hostile string corrupted")
    end)
end

function T.changeKeyboard_preserves_existing_upgrades()
    withScratch("changekb", function(path)
        -- PlayerModel.load binds savePath to `path` even when the file
        -- doesn't exist yet, so changeKeyboard's internal save() lands on
        -- the scratch file rather than save/player.lua.
        local player = PlayerModel.load(path)
        player.keyboard:upgradeKey("e", 0.25)
        player.keyboard:upgradeKey("t", 0.10)

        local newKeyboard = player:changeKeyboard("dvorak")

        H.equal(player.selectedKeyboardLayout, "dvorak")
        H.near(newKeyboard:getKeyBonus("e"), 0.25, 1e-6, "upgrade wiped by layout change")
        H.near(newKeyboard:getKeyBonus("t"), 0.10, 1e-6, "upgrade wiped by layout change")
    end)
end

-- Contract item shape from modules/items/itemDefs.lua instantiate():
-- { id, name, key, rarity, capVariant, switchType, effect = { kind, value }, cost }
local function makeTestItem(id, key, kind, value, rarity)
    return {
        id = id,
        name = "Test " .. id,
        key = key,
        rarity = rarity or "common",
        capVariant = "plain",
        switchType = "linear",
        effect = { kind = kind, value = value },
        cost = 20,
    }
end

local function findInstalledById(installed, id)
    for _, item in ipairs(installed) do
        if item.id == id then return item end
    end
    return nil
end

function T.changeKeyboard_preserves_installed_items()
    withScratch("changekb_items", function(path)
        local player = PlayerModel.load(path)
        player.keyboard:installItem(makeTestItem("flat_a", "a", "flat", 0.12))
        player.keyboard:installItem(makeTestItem("streak_t", "t", "streak", 0.04, "rare"))

        local newKeyboard = player:changeKeyboard("dvorak")

        local installed = newKeyboard:getInstalled()
        H.equal(#installed, 2, "installed items wiped by layout change")

        local flatA = findInstalledById(installed, "flat_a")
        H.isTrue(flatA ~= nil, "flat_a lost by layout change")
        H.equal(flatA.key, "a", "flat_a moved off its key")
        H.equal(flatA.effect.kind, "flat", "flat_a effect kind changed")
        H.near(flatA.effect.value, 0.12, 1e-6, "flat_a effect value changed")

        local streakT = findInstalledById(installed, "streak_t")
        H.isTrue(streakT ~= nil, "streak_t lost by layout change")
        H.equal(streakT.key, "t", "streak_t moved off its key")
        H.equal(streakT.effect.kind, "streak", "streak_t effect kind changed")
        H.near(streakT.effect.value, 0.04, 1e-6, "streak_t effect value changed")
        H.equal(streakT.rarity, "rare", "streak_t rarity changed")
    end)
end

function T.changeKeyboard_installed_items_survive_a_round_trip()
    withScratch("changekb_roundtrip", function(path)
        local player = PlayerModel.load(path)
        player.keyboard:installItem(makeTestItem("flat_a", "a", "flat", 0.12))

        player:changeKeyboard("dvorak")
        local newKeyboard = player:changeKeyboard("qwerty")

        H.equal(player.selectedKeyboardLayout, "qwerty")
        local installed = newKeyboard:getInstalled()
        H.equal(#installed, 1, "item lost across a dvorak round trip")
        H.equal(installed[1].id, "flat_a", "wrong item survived the round trip")
        H.equal(installed[1].key, "a", "item key changed across the round trip")
        H.near(installed[1].effect.value, 0.12, 1e-6, "item effect value changed across the round trip")
    end)
end

function T.changeKeyboard_preserves_empty_installed_items()
    withScratch("changekb_empty", function(path)
        local player = PlayerModel.load(path)
        H.equal(#player.keyboard:getInstalled(), 0, "test setup: fresh keyboard must be empty")

        local newKeyboard = player:changeKeyboard("dvorak")

        H.equal(type(newKeyboard.installedItems), "table", "new keyboard has no installedItems table")
        H.equal(#newKeyboard:getInstalled(), 0, "empty installedItems did not stay empty")
    end)
end

function T.changeKeyboard_preserves_legacy_upgrades_and_installed_items_together()
    withScratch("changekb_both", function(path)
        local player = PlayerModel.load(path)
        player.keyboard:upgradeKey("e", 0.25)
        player.keyboard:installItem(makeTestItem("coin_s", "s", "coin", 1))

        local newKeyboard = player:changeKeyboard("dvorak")

        H.near(newKeyboard:getKeyBonus("e"), 0.25, 1e-6, "legacy upgrade wiped by layout change")
        H.equal(#newKeyboard:getInstalled(), 1, "installed item wiped by layout change")
        H.equal(newKeyboard:getInstalled()[1].id, "coin_s", "wrong item survived the layout change")
    end)
end

function T.changeKeyboard_nil_layout_returns_current_keyboard_unchanged()
    withScratch("changekb_nil", function(path)
        local player = PlayerModel.load(path)
        player.keyboard:installItem(makeTestItem("flat_a", "a", "flat", 0.12))
        local before = player.keyboard

        local result = player:changeKeyboard(nil)

        H.equal(result, before, "changeKeyboard(nil) must return the very same keyboard")
        H.equal(player.selectedKeyboardLayout, "qwerty", "changeKeyboard(nil) changed the layout")
        H.equal(#player.keyboard:getInstalled(), 1, "changeKeyboard(nil) touched installed items")
    end)
end

function T.changeKeyboard_skips_malformed_installed_item_and_keeps_the_rest()
    withScratch("changekb_malformed", function(path)
        local player = PlayerModel.load(path)
        player.keyboard:installItem(makeTestItem("flat_a", "a", "flat", 0.12))
        player.keyboard:installItem(makeTestItem("crit_e", "e", "crit", 0.08))
        -- A hand-edited/corrupted save row: no key, no effect. It never went
        -- through installItem(), so it can sit in installedItems malformed.
        player.keyboard.installedItems[#player.keyboard.installedItems + 1] = { id = "ghost" }

        local newKeyboard = H.succeeds(function() return player:changeKeyboard("dvorak") end,
            "a malformed installed item must not throw out of changeKeyboard")

        local installed = newKeyboard:getInstalled()
        H.equal(#installed, 2, "malformed row must be skipped, valid items kept")
        H.isTrue(findInstalledById(installed, "flat_a") ~= nil, "flat_a lost next to a malformed row")
        H.isTrue(findInstalledById(installed, "crit_e") ~= nil, "crit_e lost next to a malformed row")
        H.isTrue(findInstalledById(installed, "ghost") == nil, "malformed row survived the layout change")
    end)
end

function T.stat_reads_survive_a_save_missing_fields_entirely()
    withScratch("missingfields", function(path)
        -- A save written by a much older build that predates several stat
        -- fields and has no matchHistory/keyboard block at all.
        local minimal = Serialize.encode({ totalMoney = 10 })
        love.filesystem.write(path, minimal)

        local player = H.succeeds(function() return PlayerModel.load(path) end,
            "a save missing fields must not throw")

        H.equal(player.totalMoney, 10)
        for _, statName in ipairs(PlayerModel.STAT_FIELDS) do
            H.equal(player.stats[statName], 0, "missing stat field did not default to 0: " .. statName)
        end
        H.equal(#player:getMatchHistory(), 0)

        -- Reading through the public accessors and doing arithmetic on the
        -- result must not raise even though the save omitted these fields.
        H.succeeds(function()
            return (player:getStats().moneyEarned or 0) + (player:getStats().moneySpent or 0)
        end)
    end)
end

-- One completed round, exactly as states/roundState.lua's onComplete drives
-- the model: endSession(stats) carries the round's moneyEarned, then
-- addMoney(moneyEarned) credits the wallet. Regression guard for the bug
-- where both bumped lifetime stats.moneyEarned and every round counted twice.
local function simulateRound(player, moneyEarned)
    player:startSession()
    player:endSession({ moneyEarned = moneyEarned })
    player:addMoney(moneyEarned)
end

function T.moneyEarned_not_double_counted_by_endSession_plus_addMoney()
    local player = PlayerModel.new()
    simulateRound(player, 50)

    H.equal(player.stats.moneyEarned, 50,
        "one round of 50 must bump lifetime stats.moneyEarned by exactly 50")
end

function T.moneyEarned_not_double_counted_across_two_rounds()
    local player = PlayerModel.new()
    simulateRound(player, 50)
    simulateRound(player, 50)

    H.equal(player.stats.moneyEarned, 100,
        "two rounds of 50 must total 100 in lifetime stats.moneyEarned")
end

function T.runStats_moneyEarned_matches_the_sum_of_round_earnings()
    local player = PlayerModel.new()
    simulateRound(player, 50)
    simulateRound(player, 75)

    H.equal(player:getRunStats().moneyEarned, 125,
        "runStats.moneyEarned must equal the sum of the round earnings")
    H.equal(player.stats.moneyEarned, 125,
        "lifetime stats.moneyEarned must track the same 50 + 75 total")
end

function T.addMoney_after_endSession_still_credits_the_wallet()
    local player = PlayerModel.new()
    local startingBalance = player.totalMoney

    simulateRound(player, 50)
    simulateRound(player, 75)

    H.equal(player.totalMoney, startingBalance + 125,
        "wallet balance must still receive every round's earnings")
end

function T.spendMoney_guards_reject_zero_and_negative_amounts()
    -- spendMoney's guard must match addMoney's shape: nil, non-numbers and
    -- amounts <= 0 all return false with no side effects. A negative amount
    -- slipping through would silently ADD money (negative spending), and a
    -- zero would mark the model dirty for nothing.
    local player = PlayerModel.new()
    local balance = player.totalMoney
    H.isTrue(balance >= 5, "test setup: fresh player must start with at least 5 money")

    for _, amount in ipairs({ 0, -10, -0 }) do
        player.dirty = false
        local moneySpentBefore = player.stats.moneySpent or 0

        H.isFalse(player:spendMoney(amount),
            "spendMoney must reject amount " .. tostring(amount))
        H.equal(player.totalMoney, balance,
            "rejected amount " .. tostring(amount) .. " changed the balance")
        H.equal(player.dirty, false,
            "rejected amount " .. tostring(amount) .. " marked the model dirty")
        H.equal(player.stats.moneySpent, moneySpentBefore,
            "rejected amount " .. tostring(amount) .. " moved moneySpent")
    end

    player.dirty = false
    H.isFalse(player:spendMoney(nil), "spendMoney(nil) must return false")
    H.equal(player.totalMoney, balance, "spendMoney(nil) changed the balance")
    H.equal(player.dirty, false, "spendMoney(nil) marked the model dirty")

    local moneySpentBefore = player.stats.moneySpent or 0
    player.dirty = false
    H.isTrue(player:spendMoney(5), "spendMoney(5) with sufficient balance must succeed")
    H.equal(player.totalMoney, balance - 5, "spendMoney(5) did not deduct 5")
    H.equal(player.dirty, true, "a successful spend must mark the model dirty")
    H.equal(player.stats.moneySpent, moneySpentBefore + 5, "moneySpent did not track the spend")
end

return T
