-- tests/test_shop_draft.lua
-- The shop must keep the draft the player is actually looking at: leaving for
-- the menu and coming back keeps the same cards and the reroll price ladder,
-- until a round is really finished (or another player walks in).

local H = require("tests/helpers")
local ShopState = require("states/shopState")
local PlayerModel = require("modules/player/playerModel")
local Context = require("modules/game/context")

local T = {}

-- Teardown plus per-case pcall cleanup: a failing assertion must never leave a
-- stubbed player or a half-entered shop behind for the rest of the suite.
function T.teardown()
    ShopState.exit()
    Context.reset()
end

local function runCase(body)
    local ok, err = pcall(body)
    ShopState.exit()
    Context.reset()
    if not ok then
        error(err, 0)
    end
end

local function newPlayer()
    local player = PlayerModel.new()
    player.save = function() return true end
    player.totalMoney = 1000
    return player
end

local function ids()
    local out = {}
    local offers = ShopState.getOffers()
    for i = 1, #offers do
        out[i] = offers[i].id
    end
    return out
end

-- Paint every card on the board so a regenerated draft is visibly different.
local function markAll()
    local offers = ShopState.getOffers()
    for i = 1, #offers do
        offers[i].marker = true
    end
end

local function countMarked()
    local n = 0
    local offers = ShopState.getOffers()
    for i = 1, #offers do
        if offers[i].marker then
            n = n + 1
        end
    end
    return n
end

function T.shopDraft_leaving_and_returning_keeps_the_same_cards()
    runCase(function()
        Context.setPlayer(newPlayer())
        ShopState.enter({})

        H.equal(#ShopState.getOffers(), 5, "the shop must offer five cards")
        local before = ids()
        markAll()

        ShopState.exit()
        ShopState.enter({})

        H.deepEqual(ids(), before, "returning to the shop must keep the same cards")
        H.equal(countMarked(), 5, "the kept cards must be the very same cards")
        H.equal(Context.player().totalMoney, 1000, "revisiting the shop must be free")
    end)
end

function T.shopDraft_reroll_price_keeps_rising_across_visits()
    runCase(function()
        local player = newPlayer()
        Context.setPlayer(player)
        ShopState.enter({})

        ShopState.keypressed("r")
        H.equal(player.totalMoney, 995, "the first reroll of a visit costs 5")

        ShopState.exit()
        ShopState.enter({})

        H.equal(ShopState.getRerollIndex(), 1, "the price ladder must survive the visit")
        ShopState.keypressed("r")
        H.equal(player.totalMoney, 987, "the next reroll must still cost 8")
    end)
end

function T.shopDraft_bought_card_stays_gone()
    runCase(function()
        Context.setPlayer(newPlayer())
        ShopState.enter({})

        local before = ids()
        markAll()
        ShopState.keypressed("return")

        ShopState.exit()
        ShopState.enter({})

        local after = ids()
        H.equal(#after, 4, "the bought card must stay removed")
        H.deepEqual(after, { before[2], before[3], before[4], before[5] },
            "the remaining cards must be the same ones in the same order")
        H.equal(countMarked(), 4, "the kept cards must be the very same cards")
    end)
end

function T.shopDraft_finished_round_brings_a_new_draft()
    runCase(function()
        local player = newPlayer()
        Context.setPlayer(player)
        ShopState.enter({})

        ShopState.keypressed("r")
        markAll()
        ShopState.exit()

        player:startSession()
        player:endSession({ keystrokes = 1, mistakes = 0, correct = 1 })

        ShopState.enter({})

        H.equal(#ShopState.getOffers(), 5, "a finished round must roll a full new draft")
        H.equal(countMarked(), 0, "a finished round must not hand back the old cards")
        H.equal(ShopState.getRerollIndex(), 0, "a new draft restarts the reroll price")
    end)
end

function T.shopDraft_another_player_gets_their_own_draft()
    runCase(function()
        Context.setPlayer(newPlayer())
        ShopState.enter({})

        markAll()
        ShopState.keypressed("r")
        markAll()
        ShopState.exit()

        Context.setPlayer(newPlayer())
        ShopState.enter({})

        H.equal(countMarked(), 0, "a different player must not see the first player's cards")
        H.equal(ShopState.getRerollIndex(), 0, "a different player starts the reroll price over")
    end)
end

function T.shopDraft_locks_are_dropped_but_cards_kept()
    runCase(function()
        Context.setPlayer(newPlayer())
        ShopState.enter({})

        markAll()
        ShopState.keypressed("l")
        H.isTrue(ShopState.getOffers()[1].locked, "the lock must be set before leaving")

        ShopState.exit()
        ShopState.enter({})

        H.equal(countMarked(), 5, "leaving and returning must keep the cards")
        for i = 1, #ShopState.getOffers() do
            H.isFalse(ShopState.getOffers()[i].locked, "locks are dropped when leaving")
        end
    end)
end

return T
