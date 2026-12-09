-- tests/test_key_switch_sound.lua
-- A key has to sound like the item installed on it, not like a bare linear
-- switch: Audio has separate key_linear/key_tactile/key_clicky samples, and the
-- keycap is already drawn with the item's switch colour. The trainer reads the
-- type through KeyboardModel:getKeySwitchType, so that method has to exist and
-- has to agree with getKeyItem.

local H = require("tests/helpers")
local Audio = require("modules/audio/audio")
local ItemDefs = require("modules/items/itemDefs")
local KeyboardModel = require("modules/keyboard/keyboardModel")
local TypingTrainer = require("modules/typing/trainer")

local T = {}

local function templateById(id)
    for _, template in ipairs(ItemDefs.templates()) do
        if template.id == id then return template end
    end
    H.fail("no item template with id " .. tostring(id))
end

local function itemFor(templateId, key)
    return ItemDefs.instantiate(templateById(templateId), "common", 1, key)
end

-- The board the sound contract is specified against: a clicky item on "e" and
-- a tactile item on "t", everything else bare.
local function builtBoard()
    local kb = KeyboardModel.new("qwerty")
    kb:installItem(itemFor("clicky_spark", "e"))
    kb:installItem(itemFor("tactile_guard", "t"))
    return kb
end

function T.keySwitchSound_reports_the_switch_type_of_installed_items()
    local kb = builtBoard()

    H.equal(kb:getKeySwitchType("e"), "clicky", "clicky spark must sound clicky")
    H.equal(kb:getKeySwitchType("E"), "clicky", "uppercase lookup must match the lowercase key")
    H.equal(kb:getKeySwitchType("t"), "tactile", "tactile guard must sound tactile")
    H.equal(kb:getKeySwitchType("a"), nil, "a bare key has no switch type of its own")
end

function T.keySwitchSound_trainer_asks_for_each_keys_switch_type()
    local kb = builtBoard()
    local played = {}
    local original = Audio.playKey

    local ok, err = pcall(function()
        Audio.playKey = function(switchType, correct)
            played[#played + 1] = switchType
            return correct
        end

        local trainer = TypingTrainer.new({ text = "eta", keyboardModel = kb })
        trainer:handleInput("e")
        trainer:handleInput("t")
        trainer:handleInput("a")

        H.deepEqual(played, { "clicky", "tactile", "linear" },
            "each keystroke must play the switch sound of its own item")
    end)

    Audio.playKey = original

    if not ok then H.fail(tostring(err)) end
end

function T.keySwitchSound_always_equals_the_drawn_keycaps_switch_type()
    local boards = { builtBoard() }

    local linearBoard = KeyboardModel.new("qwerty")
    linearBoard:installItem(itemFor("linear_brace", "e"))
    boards[#boards + 1] = linearBoard

    H.equal(linearBoard:getKeySwitchType("e"), "linear", "linear brace must sound linear")

    for _, kb in ipairs(boards) do
        for _, key in ipairs({ "e", "t", "a" }) do
            local item = kb:getKeyItem(key)
            local expected = item and item.switchType or nil
            H.equal(kb:getKeySwitchType(key), expected,
                "sound must match the item the keycap is drawn with on " .. key)
        end
    end
end

return T
