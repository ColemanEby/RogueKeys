-- tests/test_shop_duplicates.lua
-- Buying a shop card must remove exactly that card, even when another card in
-- the same draft shares its id (offer ids carry no rarity, so the same
-- template + key can roll twice at different rarities/prices).

local H = require("tests/helpers")
local ShopState = require("states/shopState")
local PlayerModel = require("modules/player/playerModel")
local Context = require("modules/game/context")

local T = {}

local function makeOffer(id, key, kind, cost)
    return {
        id = id,
        name = id,
        key = key,
        rarity = "common",
        capVariant = "plain",
        switchType = "linear",
        effect = { kind = kind, value = 0.1 },
        cost = cost,
    }
end

local function enterShopWithMoney(amount)
    local player = PlayerModel.new()
    player.save = function() return true end
    player.totalMoney = amount
    Context.setPlayer(player)
    ShopState.enter({})
    return player
end

-- Put a known draft on the board by editing the live offers table in place.
local function setBoard(draft)
    local live = ShopState.getOffers()
    for i = 1, #live do
        live[i] = nil
    end
    for i, offer in ipairs(draft) do
        live[i] = offer
    end
end

-- Runner teardown hook plus per-case pcall cleanup: a failing assertion must
-- not leave the stubbed player or shop state behind for later cases.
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

function T.duplicateOffer_buying_the_first_twin_removes_only_that_card()
    runCase(function()
        local player = enterShopWithMoney(1000)
        setBoard({
            makeOffer("a_x", "x", "flat", 10),
            makeOffer("vowel_choir_h", "h", "echo", 30),
            makeOffer("b_y", "y", "flat", 10),
            makeOffer("vowel_choir_h", "h", "echo", 41),
            makeOffer("c_z", "z", "flat", 10),
        })

        ShopState.keypressed("right")
        ShopState.keypressed("return")

        local offers = ShopState.getOffers()
        H.equal(#offers, 4, "buying one twin must leave the other on the board")
        H.equal(player.totalMoney, 970)
        H.equal(offers[3].id, "vowel_choir_h")
        H.equal(offers[3].cost, 41)
    end)
end

function T.duplicateOffer_buying_the_second_twin_removes_only_that_card()
    runCase(function()
        local player = enterShopWithMoney(1000)
        setBoard({
            makeOffer("a_x", "x", "flat", 10),
            makeOffer("vowel_choir_h", "h", "echo", 30),
            makeOffer("b_y", "y", "flat", 10),
            makeOffer("vowel_choir_h", "h", "echo", 41),
            makeOffer("c_z", "z", "flat", 10),
        })

        ShopState.keypressed("right")
        ShopState.keypressed("right")
        ShopState.keypressed("right")
        ShopState.keypressed("return")

        local offers = ShopState.getOffers()
        H.equal(#offers, 4, "buying one twin must leave the other on the board")
        H.equal(player.totalMoney, 959)
        H.equal(offers[2].cost, 30)
        H.equal(offers[4].id, "c_z")
    end)
end

function T.duplicateOffer_locked_twin_survives_purchase_of_its_match()
    runCase(function()
        local player = enterShopWithMoney(1000)
        setBoard({
            makeOffer("twin_a", "a", "set", 50),
            makeOffer("b_y", "y", "flat", 10),
            makeOffer("twin_a", "a", "set", 50),
        })

        ShopState.keypressed("l")
        ShopState.keypressed("right")
        ShopState.keypressed("right")
        ShopState.keypressed("return")

        local offers = ShopState.getOffers()
        H.equal(#offers, 2, "the locked twin (and b_y) must survive")
        H.equal(offers[1].id, "twin_a")
        H.isTrue(offers[1].locked, "the locked twin must keep its lock")
        H.equal(player.totalMoney, 950)
    end)
end

function T.duplicateOffer_unique_ids_still_remove_only_the_bought_card()
    runCase(function()
        enterShopWithMoney(1000)
        setBoard({
            makeOffer("a_x", "x", "flat", 10),
            makeOffer("b_y", "y", "flat", 10),
            makeOffer("c_z", "z", "flat", 10),
        })

        ShopState.keypressed("return")

        local offers = ShopState.getOffers()
        H.equal(#offers, 2)
        H.equal(offers[1].id, "b_y")
    end)
end

return T
