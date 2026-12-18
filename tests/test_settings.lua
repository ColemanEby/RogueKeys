-- tests/test_settings.lua
-- Headless coverage for the settings/credits logic that doesn't need a
-- graphics context: volume clamping/persistence, the two-step reset-progress
-- confirmation, returnTo defaulting/routing, and the credits parser's
-- missing/empty-file edge cases.
--
-- love.filesystem.write/remove are monkeypatched during the destructive
-- cases so the suite never touches the real save/config directory.

local H = require("tests/helpers")

local ConfigManager = require("engine/configManager")
local Context = require("modules/game/context")
local PlayerModel = require("modules/player/playerModel")
local SettingsState = require("states/settingsState")
local CreditsState = require("states/creditsState")

local T = {}

function T.volume_clamps_to_0_1_and_persists_through_config()
    -- The save directory is identity-based, not worktree-based, so this is
    -- the *real* config dir shared by every agent's `--test` run. Mocking
    -- write() only protects the writes made inside this test; ConfigManager
    -- keeps the mutated value in memory afterwards and love.quit() flushes
    -- every config unconditionally, so the original value must be restored
    -- before this test returns or it would corrupt a shared file on exit.
    local original = ConfigManager:get("audio.sfxVolume", 1.0)
    local realWrite = love.filesystem.write
    love.filesystem.write = function() return true end

    SettingsState._setVolume("audio.sfxVolume", "sfx", 5)
    H.near(ConfigManager:get("audio.sfxVolume", -1), 1.0)

    SettingsState._setVolume("audio.sfxVolume", "sfx", -5)
    H.near(ConfigManager:get("audio.sfxVolume", -1), 0.0)

    SettingsState._setVolume("audio.sfxVolume", "sfx", 0.42)
    H.near(ConfigManager:get("audio.sfxVolume", -1), 0.42)

    love.filesystem.write = realWrite
    ConfigManager:set("audio.sfxVolume", original)
end

function T.returnTo_defaults_to_menuState_with_no_params()
    H.succeeds(function() SettingsState.enter() end)
    H.equal(SettingsState._getReturnTo(), "menuState")

    SettingsState.enter({})
    H.equal(SettingsState._getReturnTo(), "menuState")

    SettingsState.enter({ returnTo = "pauseState" })
    H.equal(SettingsState._getReturnTo(), "pauseState")

    SettingsState.enter() -- leave the module in its default state
end

function T.back_action_pops_only_when_returning_to_pause()
    H.isTrue(SettingsState._backAction("pauseState").usesPop)
    H.isFalse(SettingsState._backAction("menuState").usesPop)
end

function T.reset_progress_requires_two_explicit_steps()
    local realRemove = love.filesystem.remove
    local removedPaths = {}
    love.filesystem.remove = function(path)
        removedPaths[#removedPaths + 1] = path
        return true
    end

    Context.reset()
    local before = Context.player()
    before.totalMoney = 999999

    SettingsState.enter()
    H.equal(SettingsState._getMode(), "settings")

    -- A single activation only arms the confirmation; nothing is destroyed.
    SettingsState._requestReset()
    H.equal(SettingsState._getMode(), "confirmReset")
    H.equal(Context.player().totalMoney, 999999, "arming the confirmation must not destroy progress")
    H.equal(#removedPaths, 0)

    -- Cancelling must not destroy anything either.
    SettingsState._cancelReset()
    H.equal(SettingsState._getMode(), "settings")
    H.equal(Context.player().totalMoney, 999999)

    -- The explicit second step is the only thing that resets.
    SettingsState._requestReset()
    SettingsState._confirmResetYes()
    H.equal(SettingsState._getMode(), "settings")
    H.notEqual(Context.player().totalMoney, 999999, "confirmed reset should replace the player")
    H.isTrue(#removedPaths >= 1, "confirmed reset should attempt to delete the save file")

    love.filesystem.remove = realRemove
    Context.reset()
end

function T.confirm_reset_yes_is_a_noop_outside_confirm_mode()
    local realRemove = love.filesystem.remove
    love.filesystem.remove = function() return true end

    Context.reset()
    local before = Context.player()
    before.totalMoney = 12345

    SettingsState.enter() -- mode == "settings"
    SettingsState._confirmResetYes() -- not armed; must do nothing
    H.equal(Context.player().totalMoney, 12345)

    love.filesystem.remove = realRemove
    Context.reset()
end

function T.credits_parser_handles_missing_and_empty_file()
    H.succeeds(function() CreditsState._parseText(nil) end)
    H.succeeds(function() CreditsState._parseText("") end)

    local missing = CreditsState._parseText(nil)
    H.isTrue(#missing >= 1, "missing file should still produce a displayable line")

    local empty = CreditsState._parseText("")
    H.isTrue(#empty >= 1, "empty file should still produce a displayable line")
end

function T.credits_parser_splits_lines_and_strips_carriage_returns()
    local lines = CreditsState._parseText("one\r\ntwo\nthree")
    H.equal(#lines, 3)
    H.equal(lines[1], "one")
    H.equal(lines[2], "two")
    H.equal(lines[3], "three")
end

-- ---- keyboard layout row ---------------------------------------------------
-- The layout selector used to only persist gameplay.layout; the live player
-- kept its old keyboard (the shop's layout tab applies through
-- player:changeKeyboard and this row must match). The scratch save path keeps
-- changeKeyboard's internal save() out of the real save/player.lua.

local LAYOUT_SAVE_PATH = "save/test_settings_layout.lua"

local function cleanupLayoutSave()
    love.filesystem.remove(LAYOUT_SAVE_PATH)
    love.filesystem.remove(PlayerModel.backupPathFor(LAYOUT_SAVE_PATH))
end

local function withLayoutScratch(fn)
    local originalConfig = ConfigManager:get("gameplay.layout", "qwerty")
    ConfigManager:set("gameplay.layout", "qwerty")

    cleanupLayoutSave()
    local player = PlayerModel.load(LAYOUT_SAVE_PATH)
    Context.setPlayer(player)
    SettingsState.enter()

    local ok, err = pcall(fn, player)

    cleanupLayoutSave()
    ConfigManager:set("gameplay.layout", originalConfig)
    Context.reset()
    if not ok then error(err, 0) end
end

function T.layout_row_applies_dvorak_to_the_live_player()
    withLayoutScratch(function(player)
        H.equal(player.selectedKeyboardLayout, "qwerty", "scratch player should start on qwerty")

        local stored = SettingsState._setRowValue("layout", "dvorak")

        H.equal(player.selectedKeyboardLayout, "dvorak", "layout change not applied to the player")
        H.equal(player.keyboard.layoutType, "dvorak", "keyboard model still on the old layout")
        H.equal(stored, "dvorak")
        H.equal(ConfigManager:get("gameplay.layout", ""), "dvorak", "config not written")
    end)
end

function T.layout_row_applies_qwerty_to_the_live_player()
    withLayoutScratch(function(player)
        player:changeKeyboard("dvorak")

        SettingsState._setRowValue("layout", "qwerty")

        H.equal(player.selectedKeyboardLayout, "qwerty", "layout change not applied to the player")
        H.equal(player.keyboard.layoutType, "qwerty", "keyboard model still on the old layout")
        H.equal(ConfigManager:get("gameplay.layout", ""), "qwerty", "config not written")
    end)
end

function T.layout_row_change_persists_to_the_save_file()
    withLayoutScratch(function(player)
        SettingsState._setRowValue("layout", "dvorak")

        local reloaded = PlayerModel.load(LAYOUT_SAVE_PATH)
        H.equal(reloaded.selectedKeyboardLayout, "dvorak", "layout change did not survive a save/load")
    end)
end

function T.layout_row_preserves_installed_items_across_the_change()
    withLayoutScratch(function(player)
        player.keyboard:installItem({
            id = "flat_e", name = "Flat E", key = "e", rarity = "common",
            capVariant = "plain", switchType = "linear",
            effect = { kind = "flat", value = 0.12 }, cost = 20,
        })

        SettingsState._setRowValue("layout", "dvorak")

        local installed = player.keyboard:getInstalled()
        H.equal(#installed, 1, "installed item wiped by the settings layout change")
        H.equal(installed[1].id, "flat_e", "wrong item survived the settings layout change")
        H.equal(installed[1].key, "e", "installed item moved off its letter")
    end)
end

-- ---- layout row seeds from the player ------------------------------------
-- The row used to display only the config default, so a layout bought in the
-- shop (which changes the player's keyboard, not the config) showed a stale
-- value on entering Settings and stepped from the wrong place.

function T.layout_row_from_player_shows_current_layout_on_enter()
    withLayoutScratch(function(player)
        player:changeKeyboard("dvorak")
        SettingsState.enter()

        H.equal(SettingsState._getRowValue("layout"), "dvorak",
            "entering Settings must seed the layout row from the player's keyboard")
    end)
end

function T.layout_row_from_player_step_moves_past_the_players_layout()
    withLayoutScratch(function(player)
        player:changeKeyboard("dvorak")
        SettingsState.enter()

        for _ = 1, 6 do SettingsState.keypressed("down") end
        SettingsState.keypressed("right")

        H.equal(SettingsState._getRowValue("layout"), "qwerty",
            "stepping past dvorak in the row's own order wraps to qwerty")
        H.equal(player.selectedKeyboardLayout, "qwerty",
            "the stepped layout was not applied to the player")
    end)
end

function T.layout_row_from_player_falls_back_to_config_without_a_player()
    local originalConfig = ConfigManager:get("gameplay.layout", "qwerty")
    local realPlayer = Context.player
    Context.player = function() return nil end
    ConfigManager:set("gameplay.layout", "dvorak")

    SettingsState.enter()
    H.equal(SettingsState._getRowValue("layout"), "dvorak",
            "with no player on Context the row must show the config value")

    Context.player = realPlayer
    ConfigManager:set("gameplay.layout", originalConfig)
end

function T.layout_row_setter_survives_a_nil_player()
    local originalConfig = ConfigManager:get("gameplay.layout", "qwerty")
    local realPlayer = Context.player
    Context.player = function() return nil end

    SettingsState.enter()
    local stored = H.succeeds(function() return SettingsState._setRowValue("layout", "dvorak") end,
        "the layout setter must not crash when there is no player")
    H.equal(stored, "dvorak", "the config must still be written without a player")

    Context.player = realPlayer
    ConfigManager:set("gameplay.layout", originalConfig)
end

return T
