-- FIRST_PURCHASE must unlock on the first item bought, even when a reroll
-- paid money first: rerolls flow through PlayerModel:spendMoney() into
-- stats.moneySpent, so an empty keyboard (no installed items, no legacy
-- upgrades) is the real "never bought anything" signal.

local H = require("tests/helpers")
local Steam = require("modules/steam/steam")
local PlayerModel = require("modules/player/playerModel")
local Context = require("modules/game/context")
local ShopState = require("states/shopState")

local T = {}

-- Fresh rich player standing in the shop. before(player) runs BEFORE
-- ShopState.enter for saves that already carry state. Teardown (exit,
-- context reset, sent-achievement clear) also runs when body assertions
-- fail, so a failing test never leaks a stub into the rest of the suite.
local function withShop(body, before)
    Steam.shutdown()

    local player = PlayerModel.new()
    player.save = function() return true end
    player.totalMoney = 1000
    Context.setPlayer(player)
    if before then before(player) end

    local ok, err = pcall(function()
        ShopState.enter({})
        H.isTrue(#ShopState.getOffers() > 0, "expected the live shop to generate offers")
        body(player)
    end)

    ShopState.exit()
    Context.reset()
    Steam.shutdown()

    if not ok then error(err, 2) end
end

function T.reroll_then_buy_is_still_a_firstPurchase()
    withShop(function(player)
        ShopState.keypressed("r")
        H.equal(player.stats.moneySpent, 5,
            "the first reroll of a visit must cost exactly 5")
        H.isFalse(Steam.isAchievementSent("FIRST_PURCHASE"),
            "paying for a reroll alone must not unlock the first-purchase achievement")

        ShopState.keypressed("return")
        H.equal(#player.keyboard:getInstalled(), 1,
            "the purchase after the reroll must install its item")
        H.isTrue(Steam.isAchievementSent("FIRST_PURCHASE"),
            "the first item bought after a reroll must still unlock the achievement")
    end)
end

function T.buying_without_a_reroll_is_a_firstPurchase()
    withShop(function(player)
        ShopState.keypressed("return")
        H.equal(#player.keyboard:getInstalled(), 1)
        H.isTrue(Steam.isAchievementSent("FIRST_PURCHASE"),
            "buying the first item with no reroll must unlock the achievement")
    end)
end

function T.a_second_purchase_is_not_a_firstPurchase()
    withShop(function(player)
        ShopState.keypressed("return")
        H.isTrue(Steam.isAchievementSent("FIRST_PURCHASE"))

        Steam.shutdown()
        local moneyBefore = player.totalMoney
        ShopState.keypressed("return")
        H.isTrue(player.totalMoney < moneyBefore,
            "the second purchase must still charge for its item")
        H.isFalse(Steam.isAchievementSent("FIRST_PURCHASE"),
            "a second item bought must not re-trigger the first-purchase achievement")
    end)
end

function T.a_save_with_legacy_upgrades_has_no_firstPurchase()
    withShop(function(player)
        local moneyBefore = player.totalMoney
        ShopState.keypressed("return")
        H.isTrue(player.totalMoney < moneyBefore,
            "the purchase must still go through on a legacy save")
        H.isFalse(Steam.isAchievementSent("FIRST_PURCHASE"),
            "a save that already bought key upgrades is past its first purchase")
    end, function(player)
        player.keyboard:upgradeKey("e", 0.1)
        player.stats.moneySpent = 40
    end)
end

return T
