-- tests/test_money_multiplier.lua
-- The documented progression.moneyMultiplier setting must actually change
-- what a round pays (states/roundState.lua calculateMoney). Cases set the
-- multiplier through ConfigManager:set and always restore the previous value
-- and dirty flag, so nothing leaks into other suites or reaches the disk
-- (no flush()/saveAllConfigs() here).

local H = require("tests/helpers")
local RoundState = require("states/roundState")
local ConfigManager = require("engine/configManager")

local T = {}

-- Runs body with progression.moneyMultiplier forced to `value`, then restores
-- both the value and the dirty flag even if body raises, and re-raises.
local function withMultiplier(value, body)
    local old = ConfigManager:get("progression.moneyMultiplier")
    local oldDirty = ConfigManager.dirty.progression
    ConfigManager:set("progression.moneyMultiplier", value)
    local ok, err = pcall(body)
    ConfigManager:set("progression.moneyMultiplier", old)
    ConfigManager.dirty.progression = oldDirty
    if not ok then error(err, 0) end
end

function T.moneyMultiplier_default_pays_half_the_score()
    H.equal(ConfigManager:get("progression.moneyMultiplier"), 1)
    H.equal(RoundState.calculateMoney(100), 50)
    H.equal(RoundState.calculateMoney(101), 50, "must floor, not round")
    H.equal(RoundState.calculateMoney(nil), 0, "missing score must not raise")
end

function T.moneyMultiplier_two_doubles_the_payout()
    withMultiplier(2, function()
        H.equal(RoundState.calculateMoney(100), 100)
        H.equal(RoundState.calculateMoney(101), 101)
    end)
end

function T.moneyMultiplier_half_halves_the_payout()
    withMultiplier(0.5, function()
        H.equal(RoundState.calculateMoney(100), 25)
        H.equal(RoundState.calculateMoney(101), 25)
    end)
end

function T.moneyMultiplier_zero_pays_nothing()
    withMultiplier(0, function()
        H.equal(RoundState.calculateMoney(100), 0)
    end)
end

function T.moneyMultiplier_unusable_values_count_as_one()
    withMultiplier("x", function()
        H.equal(RoundState.calculateMoney(100), 50, "a string multiplier must count as 1")
    end)
    withMultiplier(-1, function()
        H.equal(RoundState.calculateMoney(100), 50, "a negative multiplier must count as 1")
    end)
    withMultiplier(0 / 0, function()
        H.equal(RoundState.calculateMoney(100), 50, "nan multiplier must count as 1")
    end)
    withMultiplier(1 / 0, function()
        H.equal(RoundState.calculateMoney(100), 50, "infinite multiplier must count as 1")
    end)
    H.equal(ConfigManager:get("progression.moneyMultiplier"), 1, "value must be restored")
end

return T
