-- tests/test_keyboard_load.lua
-- Coverage for KeyboardModel.deserialize input validation (unit S04). A single
-- damaged value in a hand-edited or future-format save must not throw out of a
-- keystroke, poison getInstalledIdSet(), or silently re-score the whole board.
-- These cases drive the real modules only (no stubs) and leave nothing behind:
-- every board is built fresh by deserialize, so there is no shared state to
-- restore, and the trainer case runs inside H.succeeds so a raise is reported
-- as a failure rather than aborting the suite.

local H = require("tests/helpers")
local KeyboardModel = require("modules/keyboard/keyboardModel")
local TypingTrainer = require("modules/typing/trainer")

local T = {}

-- A minimal contract item: exactly the shape installItem()/getInstalledIdSet()
-- expect (string id + string key + effect.kind + numeric-or-nil effect.value).
local function validItem(rarity)
    return {
        id = "worn_key_a",
        name = "Worn A Key",
        key = "a",
        rarity = rarity or "common",
        capVariant = "plain",
        switchType = "tactile",
        effect = { kind = "flat", value = 0.12 },
        cost = 18,
    }
end

-- (a) upgrades: keep only finite numeric bonuses keyed by strings; drop a
-- string / table / NaN / inf bonus and a non-string key.
function T.keyboardLoad_bad_upgrade_values_are_dropped()
    local nan = 0 / 0
    local inf = 1 / 0
    local kb = KeyboardModel.deserialize({
        layoutType = "qwerty",
        upgrades = { e = "x", a = {}, t = 0.2, n = nan, s = inf, [5] = 0.3 },
    })

    H.equal(kb:getKeyBonus("e"), 0, "string bonus must be dropped")
    H.equal(kb:getKeyBonus("a"), 0, "table bonus must be dropped")
    H.equal(kb:getKeyBonus("n"), 0, "NaN bonus must be dropped")
    H.equal(kb:getKeyBonus("s"), 0, "inf bonus must be dropped")
    H.near(kb:getKeyBonus("t"), 0.2, nil, "finite numeric bonus must survive")
    H.equal(kb.upgrades[5], nil, "non-string key must not be copied")

    -- The whole point: scoring the key no longer does arithmetic on "x".
    local points = H.succeeds(function() return kb:computeKeyScore("e", {}) end)
    H.near(points, 1.0, nil, "a dropped bonus scores as a plain base keystroke")
end

-- (b) installedItems: every row that does not match the item contract is
-- skipped, but a valid row still installs and the id-set stays usable.
function T.keyboardLoad_malformed_item_rows_are_skipped()
    local kb = KeyboardModel.deserialize({
        layoutType = "qwerty",
        installedItems = {
            { key = "a", effect = { kind = "flat", value = 0.1 } },
            { id = "numkey", key = 7, effect = { kind = "flat", value = 0.1 } },
            { id = "bigvalue", key = "b", effect = { kind = "flat", value = "big" } },
            { id = "nokind", key = "c", effect = { value = 0.1 } },
            "not a table",
            validItem(),
        },
    })

    local installed = kb:getInstalled()
    H.equal(#installed, 1, "only the one well-formed row should install")
    H.equal(installed[1].id, "worn_key_a", "the valid row must be the one kept")

    -- The real regression: getInstalledIdSet() indexes by item.id, so a row
    -- without one used to poison every later lookup.
    H.succeeds(function() return kb:getInstalledIdSet() end)
    H.isFalse(kb:hasCompleteSet(), "a lone common item is not a complete set")
end

-- (c) multiplier: rebuild it from the items that installed; never trust the
-- copy the save wrote.
function T.keyboardLoad_saved_multiplier_is_recomputed_from_items()
    local stale = KeyboardModel.deserialize({ layoutType = "qwerty", multiplier = 5 })
    H.near(stale:getTotalMultiplier(), 1.0, nil,
        "a stale multiplier with no items must be recomputed to the 1.0 base")

    local withItem = KeyboardModel.deserialize({
        layoutType = "qwerty",
        multiplier = 5,
        installedItems = { validItem("rare") },
    })
    H.near(withItem:getTotalMultiplier(), 1.02, nil,
        "multiplier must reflect the installed rare item, not the saved value")
end

-- (d) layout: a missing, non-string or unknown layoutType falls back to qwerty;
-- a layout config actually knows (dvorak) is preserved.
function T.keyboardLoad_unknown_layout_falls_back_to_qwerty()
    local unknown = KeyboardModel.deserialize({ layoutType = "colemak" })
    H.equal(unknown.layoutType, "qwerty", "unknown layout must fall back to qwerty")

    local wrongType = KeyboardModel.deserialize({ layoutType = 42 })
    H.equal(wrongType.layoutType, "qwerty", "non-string layout must fall back to qwerty")

    local missing = KeyboardModel.deserialize({ name = "Board" })
    H.equal(missing.layoutType, "qwerty", "missing layout must fall back to qwerty")

    local dvorak = KeyboardModel.deserialize({ layoutType = "dvorak" })
    H.equal(dvorak.layoutType, "dvorak", "a known layout must be preserved")
end

-- The headline fix, end to end: a save whose `e` upgrade is a string used to
-- throw on the first `e` keystroke (computeKeyScore did BASE_SCORE + "x").
function T.keyboardLoad_bad_upgrade_no_longer_blocks_the_key()
    local kb = KeyboardModel.deserialize({ layoutType = "qwerty", upgrades = { e = "x" } })
    H.equal(kb:getKeyBonus("e"), 0, "the poisoned upgrade must load as a 0 bonus")

    local trainer = TypingTrainer.new({ text = "ea", keyboardModel = kb, timeLimit = 0 })
    H.succeeds(function() return trainer:handleInput("e") end,
        "the first e keystroke must not raise on a bad upgrade value")
    H.equal(#trainer.typed, 1, "the keystroke must register")
    H.equal(trainer.correctCount, 1, "a correct keystroke must count as correct")
    H.near(trainer.score, 1.0, nil, "the keystroke scores the plain base value")
end

-- GUARD: a healthy board still round-trips through serialize/deserialize with
-- no field drift, and the recomputed multiplier matches the installed items.
function T.keyboardLoad_healthy_board_round_trips_unchanged()
    local kb = KeyboardModel.new("qwerty")
    kb:upgradeKey("a", 0.1)
    kb:installItem(validItem("rare"))

    local before = kb:serialize()
    local after = KeyboardModel.deserialize(before):serialize()

    H.deepEqual(after, before, "a healthy board must round-trip unchanged")
    H.near(after.multiplier, 1.02, nil, "multiplier round-trips to the item-derived value")
end

return T
