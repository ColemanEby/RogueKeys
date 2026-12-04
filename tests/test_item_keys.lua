-- tests/test_item_keys.lua
-- Which physical keys a template is allowed to land on. "Vowel Choir" carries
-- keyTag "consonant", and the item only ever pays when its own key is pressed,
-- so a choir parked on a punctuation key (a round's text holds at most one) is
-- nearly dead stock. These cases survey real generated offers against real
-- layout key pools.

local H = require("tests/helpers")

local ItemDefs = require("modules/items/itemDefs")
local KeyboardModel = require("modules/keyboard/keyboardModel")

local T = {}

local SURVEY_OFFERS = 5000
local FALLBACK_OFFERS = 400
local SURVEY_SEED = 42
local FALLBACK_SEED = 7
local MIN_CHOIR_OFFERS = 100
local FALLBACK_POOL = { "a", "e", " " }
local VOWELS = { a = true, e = true, i = true, o = true, u = true }

local function keyInPool(key, pool)
    for _, k in ipairs(pool) do
        if k == key then return true end
    end
    return false
end

-- A choir key is bad when it is not a single lower-case letter, or when it is a
-- vowel: only a consonant letter can carry the item's own keystroke payout.
local function isBadChoirKey(key)
    if not key:match("^[a-z]$") then return true end
    return VOWELS[key] == true
end

-- Draws SURVEY_OFFERS common offers off `layout`'s own key pool and counts
-- choirs, choirs sitting on a non-consonant key, and other templates that did
-- land on the comma. Restores the RNG before returning.
local function survey(layout, seed)
    local pool = KeyboardModel.new(layout):getKeyPool()

    local choir, badChoir, otherOnComma = 0, 0, 0
    local ok, err = pcall(function()
        love.math.setRandomSeed(seed)
        for _ = 1, SURVEY_OFFERS do
            local offer = ItemDefs.generateOffer(1, "common", pool)
            if offer.templateId == "vowel_choir" then
                choir = choir + 1
                if isBadChoirKey(offer.key) then
                    badChoir = badChoir + 1
                end
            elseif offer.key == "," then
                otherOnComma = otherOnComma + 1
            end
        end
    end)
    love.math.setRandomSeed(os.time())
    if not ok then error(err, 0) end

    return choir, badChoir, otherOnComma
end

function T.itemKeys_vowel_choir_only_lands_on_consonant_letters_qwerty()
    local choir, badChoir = survey("qwerty", SURVEY_SEED)
    H.isTrue(choir >= MIN_CHOIR_OFFERS, "expected >= " .. MIN_CHOIR_OFFERS .. " choir offers, got " .. choir)
    H.equal(badChoir, 0, "no choir may sit on punctuation, a vowel or the space")
end

function T.itemKeys_vowel_choir_only_lands_on_consonant_letters_dvorak()
    local choir, badChoir = survey("dvorak", SURVEY_SEED)
    H.isTrue(choir >= MIN_CHOIR_OFFERS, "expected >= " .. MIN_CHOIR_OFFERS .. " choir offers, got " .. choir)
    H.equal(badChoir, 0, "no choir may sit on apostrophe, semicolon, punctuation or a vowel")
end

function T.itemKeys_other_items_still_land_on_punctuation()
    local _, _, otherOnComma = survey("qwerty", SURVEY_SEED)
    H.isTrue(otherOnComma >= 1,
        "the \"any\" tag must keep offering non-choir items on the comma, got " .. otherOnComma)
end

function T.itemKeys_pool_without_consonants_falls_back_to_the_whole_pool()
    local ok, err = pcall(function()
        love.math.setRandomSeed(FALLBACK_SEED)
        local choirs = 0
        for _ = 1, FALLBACK_OFFERS do
            local offer = H.succeeds(function()
                return ItemDefs.generateOffer(1, "common", FALLBACK_POOL)
            end, "generateOffer must survive a pool with no consonant")
            if offer.templateId == "vowel_choir" then
                choirs = choirs + 1
                H.isTrue(keyInPool(offer.key, FALLBACK_POOL),
                    "fallback key must come from the given pool, got " .. string.format("%q", offer.key))
            end
        end
        H.isTrue(choirs >= 1, "expected at least one choir offer in " .. FALLBACK_OFFERS .. " draws")
    end)
    love.math.setRandomSeed(os.time())
    if not ok then error(err, 0) end
end

return T
