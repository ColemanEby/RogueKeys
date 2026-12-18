-- tests/test_gameover_sfx.lua
-- The game-over buttons must play a sound that actually exists. The screen
-- asked for "confirm", which is not in the audio library's SFX_NAMES, so
-- Audio.playSfx returned silently and activating a button was mute. The fix
-- retargets the two call sites in states/gameOverState.lua to "ui_confirm".
--
-- These cases stub Audio.playSfx and StateManager.switch on their shared
-- module tables (gameOverState binds those tables, not copies, at require
-- time) so a button activation records the sound name and the state it asks
-- to switch to without touching audio or moving the real state stack.

local H = require("tests/helpers")

local Context = require("modules/game/context")
local PlayerModel = require("modules/player/playerModel")
local Audio = require("modules/audio/audio")
local StateManager = require("engine/stateManager")
local GameOverState = require("states/gameOverState")
local Theme = require("modules/ui/theme")

local WIDTH = 140
local GAP = 16

-- Centred "Main Menu" (the second button): Retry resets progress, so only the
-- menu path is exercised.
local MENU_X = (640 - (2 * WIDTH + GAP)) / 2 + (WIDTH + GAP) + WIDTH / 2
local BUTTON_Y = 360 - Theme.spacing.xxl - 28 / 2

-- Runs body with the game-over screen entered and the two collaborators
-- stubbed. Stubs are always restored (even if body raises) and Context reset,
-- so a failed assertion leaves nothing behind for the next case.
local function withGameOver(body)
    local played, switched = {}, {}
    local realPlaySfx = Audio.playSfx
    local realSwitch = StateManager.switch

    Audio.playSfx = function(name) played[#played + 1] = name end
    StateManager.switch = function(name) switched[#switched + 1] = name end

    local ok, err = pcall(function()
        Context.reset()
        local p = PlayerModel.new()
        p.save = function() return true end
        Context.setPlayer(p)
        GameOverState.enter({ reason = "failed", round = 2 })
        body(played, switched)
    end)

    GameOverState.exit()
    Audio.playSfx = realPlaySfx
    StateManager.switch = realSwitch
    Context.reset()

    if not ok then error(err, 0) end
end

return {

    ["confirmSfx keyboard activation of Main Menu plays ui_confirm and switches to menu"] = function()
        withGameOver(function(played, switched)
            GameOverState.keypressed("right") -- move selection onto "Main Menu"
            GameOverState.keypressed("return")

            H.deepEqual(played, { "ui_confirm" }, "keyboard confirm must play ui_confirm")
            H.deepEqual(switched, { "menuState" }, "keyboard confirm must switch to the menu")
        end)
    end,

    ["confirmSfx mouse click on Main Menu plays ui_confirm and switches to menu"] = function()
        withGameOver(function(played, switched)
            GameOverState.mousepressed(MENU_X, BUTTON_Y, 1)

            H.deepEqual(played, { "ui_confirm" }, "mouse confirm must play ui_confirm")
            H.deepEqual(switched, { "menuState" }, "mouse confirm must switch to the menu")
        end)
    end,

    ["confirmSfx moving selection and clicking empty space play nothing"] = function()
        withGameOver(function(played, switched)
            GameOverState.keypressed("right")
            GameOverState.keypressed("left")
            GameOverState.mousepressed(5, 5, 1) -- empty canvas, no button

            H.deepEqual(played, {}, "navigation and empty clicks must play no sound")
            H.deepEqual(switched, {}, "navigation and empty clicks must switch no state")
        end)
    end,

}
