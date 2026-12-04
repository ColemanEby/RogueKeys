-- tests/test_offer_unique.lua
-- A shop draft never shows the same item twice. Offer ids are template + key
-- with no rarity in them, so two cards can share an id at different prices,
-- and installing the second replaces the first copy of that effect kind on that
-- key -- so buying both twins wastes the money.

local H = require("tests/helpers")
local ItemDefs = require("modules/items/itemDefs")
local KeyboardModel = require("modules/keyboard/keyboardModel")

local T = {}

local DRAFT_SIZE = 5
local SEED_COUNT = 300

-- Drive ItemDefs.generateOffer from a script of ids: call n hands back script[n]
-- (or the last entry once the script runs out). The stub is put back even when
-- an assertion fails, and the failure is re-raised for the runner.
local function withScript(script, body)
    local calls = { n = 0 }
    local realGenerateOffer = ItemDefs.generateOffer

    ItemDefs.generateOffer = function()
        calls.n = calls.n + 1
        return {
            id = script[calls.n] or script[#script],
            key = "a",
            rarity = "common",
            effect = { kind = "flat", value = 0.1 },
            cost = 1,
        }
    end

    local ok, err = pcall(body, calls)
    ItemDefs.generateOffer = realGenerateOffer
    if not ok then error(err, 0) end
end

local function idsOf(offers)
    local ids = {}
    for i, offer in ipairs(offers) do
        ids[i] = offer.id
    end
    return ids
end

function T.offerUnique_repeated_draws_are_replaced()
    withScript({ "A", "A", "B", "B", "C", "D", "E" }, function(calls)
        local offers = KeyboardModel.new("qwerty"):generateOffers(DRAFT_SIZE, 1)

        H.deepEqual(idsOf(offers), { "A", "B", "C", "D", "E" },
            "a repeated id must be redrawn out of the draft")
        H.equal(calls.n, 7, "each repeat must cost exactly one extra draw")
    end)
end

function T.offerUnique_gives_up_after_ten_extra_tries_per_card()
    withScript({ "A" }, function(calls)
        local offers = KeyboardModel.new("qwerty"):generateOffers(DRAFT_SIZE, 1)

        H.equal(#offers, DRAFT_SIZE, "the board stays full even when nothing but repeats rolls")
        for _, offer in ipairs(offers) do
            H.equal(offer.id, "A")
        end
        H.equal(calls.n, 45, "1 draw for the first card plus 11 for each card that cannot escape")
    end)
end

function T.offerUnique_real_drafts_have_no_repeat()
    local kb = KeyboardModel.new("qwerty")
    local repeats = 0

    local ok, err = pcall(function()
        for seed = 1, SEED_COUNT do
            love.math.setRandomSeed(seed)
            local seen = {}
            for _, offer in ipairs(kb:generateOffers(DRAFT_SIZE, 1)) do
                if seen[offer.id] then repeats = repeats + 1 end
                seen[offer.id] = true
            end
        end
    end)
    love.math.setRandomSeed(os.time())
    if not ok then error(err, 0) end

    H.equal(repeats, 0, "no real draft may repeat an item id")
end

function T.offerUnique_count_and_round_still_pass_through()
    withScript({ "A", "B", "C" }, function(calls)
        local offers = KeyboardModel.new("qwerty"):generateOffers(3, 4)

        H.deepEqual(idsOf(offers), { "A", "B", "C" })
        H.equal(calls.n, 3, "three distinct cards must be drawn with no extra attempts")
    end)
end

return T
