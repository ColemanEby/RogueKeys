-- tests/test_keycap_items.lua
-- View-level coverage for PR #29's getKeyItem wiring: KeyboardView:resolveKeySpec
-- must draw a key with the rarity/capVariant/switchType of the item installed on
-- it, not fall back to a common cap. These drive the real modules only (model,
-- view, and items built through ItemDefs.instantiate) -- no stubs.

local H = require("tests/helpers")

local ItemDefs = require("modules/items/itemDefs")
local KeyboardModel = require("modules/keyboard/keyboardModel")
local KeyboardView = require("modules/keyboard/keyboardView")

local T = {}

local function templateById(id)
    for _, template in ipairs(ItemDefs.templates()) do
        if template.id == id then return template end
    end
    H.fail("no item template with id: " .. tostring(id))
end

-- (1) An empty board draws a common key; installing an item changes that key's
-- spec on the SAME view, and leaves its untouched neighbours alone.
function T.itemKeycap_installed_item_changes_key_spec_but_not_empty_neighbours()
    local kb = KeyboardModel.new("qwerty")
    local view = KeyboardView.new(kb)

    local empty = view:resolveKeySpec("e")
    H.equal(empty.rarity, "common", "empty board: rarity")
    H.equal(empty.capVariant, "plain", "empty board: capVariant")
    H.equal(empty.switchType, "linear", "empty board: switchType")

    kb:installItem(ItemDefs.instantiate(templateById("clicky_spark"), "rare", 1, "e"))

    local installed = view:resolveKeySpec("e")
    H.equal(installed.rarity, "rare", "installed rarity must reach the view")
    H.equal(installed.capVariant, "doubleshot", "installed capVariant must reach the view")
    H.equal(installed.switchType, "clicky", "installed switchType must reach the view")

    local neighbour = view:resolveKeySpec("r")
    H.equal(neighbour.rarity, "common", "untouched key: rarity")
    H.equal(neighbour.capVariant, "plain", "untouched key: capVariant")
    H.equal(neighbour.switchType, "linear", "untouched key: switchType")
end

-- (2) The space key is just another key to the model: an installed item drives
-- its cap spec too.
function T.itemKeycap_installed_item_changes_space_key_spec()
    local kb = KeyboardModel.new("qwerty")
    local view = KeyboardView.new(kb)

    kb:installItem(ItemDefs.instantiate(templateById("tactile_guard"), "uncommon", 1, " "))

    local info = view:resolveKeySpec(" ")
    H.equal(info.rarity, "uncommon", "space: rarity")
    H.equal(info.capVariant, "dyesub", "space: capVariant")
    H.equal(info.switchType, "tactile", "space: switchType")
end

-- (3) A saved and reloaded board still draws the item on the reloaded view.
function T.itemKeycap_saved_and_reloaded_board_keeps_item_key_spec()
    local kb = KeyboardModel.new("qwerty")
    kb:installItem(ItemDefs.instantiate(templateById("clicky_spark"), "epic", 1, "e"))

    local clone = KeyboardModel.deserialize(kb:serialize())
    local view = KeyboardView.new(clone)

    local info = view:resolveKeySpec("e")
    H.equal(info.rarity, "epic", "reloaded rarity")
    H.equal(info.capVariant, "artisan", "reloaded capVariant")
    H.equal(info.switchType, "clicky", "reloaded switchType")
end

-- (4) A live preview wins over the installed item, then reverts when cleared.
function T.itemKeycap_preview_wins_over_installed_item_then_reverts()
    local kb = KeyboardModel.new("qwerty")
    local view = KeyboardView.new(kb)
    kb:installItem(ItemDefs.instantiate(templateById("clicky_spark"), "rare", 1, "e"))

    view:setPreviewItem({ key = "e", rarity = "legendary", capVariant = "resin", switchType = "tactile" })

    local previewed = view:resolveKeySpec("e")
    H.isTrue(previewed.isPreview, "preview must flag isPreview")
    H.equal(previewed.rarity, "legendary", "preview rarity wins")
    H.equal(previewed.capVariant, "resin", "preview capVariant wins")
    H.equal(previewed.switchType, "tactile", "preview switchType wins")

    view:setPreviewItem(nil)

    local reverted = view:resolveKeySpec("e")
    H.isFalse(reverted.isPreview, "cleared preview must unset isPreview")
    H.equal(reverted.rarity, "rare", "after clearing: installed rarity returns")
    H.equal(reverted.capVariant, "doubleshot", "after clearing: installed capVariant returns")
    H.equal(reverted.switchType, "clicky", "after clearing: installed switchType returns")
end

return T
