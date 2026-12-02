-- tests/test_trainer.lua
-- Headless, pure-logic coverage for modules/typing/trainer.lua. No graphics
-- context is exercised here -- draw() is guarded behind _G.HEADLESS and is
-- proven separately via the --shot recipe.

local H = require("tests/helpers")
local TypingTrainer = require("modules/typing/trainer")
local KeyboardModel = require("modules/keyboard/keyboardModel")

local T = {}

-- A live keyboard carrying one grace item on `key`: the first miss where that
-- key was expected gets forgiven.
local function keyboardWithGrace(key)
    local kb = KeyboardModel.new("qwerty")
    kb:installItem({
        id = "test_grace_" .. key,
        name = "Test Grace",
        key = key,
        rarity = "common",
        capVariant = "plain",
        switchType = "tactile",
        effect = { kind = "grace", value = 1 },
        cost = 30,
    })
    return kb
end

-- A live keyboard carrying one protect item on `key`: a miss where that key
-- was expected keeps the live streak alive but still costs a mistake.
local function keyboardWithProtect(key)
    local kb = KeyboardModel.new("qwerty")
    kb:installItem({
        id = "test_protect_" .. key,
        name = "Test Protect",
        key = key,
        rarity = "common",
        capVariant = "plain",
        switchType = "linear",
        effect = { kind = "protect", value = 1 },
        cost = 30,
    })
    return kb
end

-- Clock start -------------------------------------------------------------

function T.clock_does_not_start_until_first_keystroke()
    local trainer = TypingTrainer.new({ text = "abc" })
    H.equal(trainer.startTime, nil, "startTime must not be set at construction")
    H.equal(trainer:getTimeTaken(), 0)

    trainer:handleInput("a")
    H.isTrue(trainer.startTime ~= nil, "startTime should be set after the first keystroke")
end

-- Accuracy / WPM / APM -----------------------------------------------------

function T.zero_keystrokes_yield_zero_stats()
    local trainer = TypingTrainer.new({ text = "abcdef" })
    H.equal(trainer:getAccuracy(), 0)
    H.equal(trainer:getWPM(), 0)
    H.equal(trainer:getAPM(), 0)
    H.equal(trainer:getTimeTaken(), 0)
end

function T.near_zero_time_yields_zero_rate_stats()
    local trainer = TypingTrainer.new({ text = "abcdef" })
    trainer:handleInput("a")
    -- Effectively no wall-clock time has passed since startTime was just set;
    -- the division guard must protect WPM/APM from blowing up.
    H.equal(trainer:getWPM(), 0)
    H.equal(trainer:getAPM(), 0)
end

function T.accuracy_wpm_apm_formulas_for_known_inputs()
    local trainer = TypingTrainer.new({ text = "abcdefghijklmnopqrst" })
    for _, c in ipairs({ "a", "b", "c", "d", "e", "f", "g", "h", "x", "y" }) do
        trainer:handleInput(c)
    end
    -- 8 correct (a-h), 2 wrong (x,y in place of i,j) = 10 keystrokes.
    H.equal(trainer.correctCount, 8)
    H.equal(#trainer.typed, 10)

    -- Pin the clock to a known elapsed duration instead of racing real time.
    trainer.startTime = love.timer.getTime() - 60

    H.near(trainer:getAccuracy(), 80, 0.01)
    H.near(trainer:getWPM(), (8 / 5) / (60 / 60), 0.05)
    H.near(trainer:getAPM(), (10 / 60) * 60, 0.05)
end

function T.accuracy_is_perfect_with_only_correct_keystrokes()
    local trainer = TypingTrainer.new({ text = "abcde" })
    for _, c in ipairs({ "a", "b", "c", "d", "e" }) do
        trainer:handleInput(c)
    end
    H.equal(trainer.mistakes, 0)
    H.near(trainer:getAccuracy(), 100, 0.01)
end

function T.accuracy_drops_below_perfect_with_a_real_mistake()
    local trainer = TypingTrainer.new({ text = "abcdef" })
    for _, c in ipairs({ "a", "b", "c", "d", "e" }) do
        trainer:handleInput(c)
    end
    trainer:handleInput("x") -- wrong where "f" was expected: a real mistake
    H.equal(trainer.mistakes, 1)
    H.near(trainer:getAccuracy(), (6 - 1) / 6 * 100, 0.01)
    H.isTrue(trainer:getAccuracy() < 100, "a real mistake must drop accuracy below 100")
end

function T.accuracy_stays_perfect_when_a_miss_is_grace_forgiven()
    local trainer = TypingTrainer.new({ text = "abcdef", keyboardModel = keyboardWithGrace("f") })
    for _, c in ipairs({ "a", "b", "c", "d", "e" }) do
        trainer:handleInput(c)
    end
    trainer:handleInput("x") -- wrong where "f" was expected: grace forgives it
    H.equal(trainer.mistakes, 0, "the miss should have been forgiven")
    H.equal(trainer.correctCount, 5, "a forgiven keystroke must not count toward correctCount")
    H.near(trainer:getAccuracy(), 100, 0.01)
end

function T.accuracy_with_correct_error_and_forgiven_entries_matches_expected()
    local trainer = TypingTrainer.new({ text = "abcdefg", keyboardModel = keyboardWithGrace("c") })
    trainer:handleInput("a") -- correct
    trainer:handleInput("b") -- correct
    trainer:handleInput("x") -- expected "c": grace forgives
    trainer:handleInput("d") -- correct
    trainer:handleInput("e") -- correct
    trainer:handleInput("y") -- expected "f": a real mistake
    trainer:handleInput("g") -- correct
    H.equal(trainer.correctCount, 5)
    H.equal(trainer.mistakes, 1)
    H.equal(#trainer.typed, 7)
    H.near(trainer:getAccuracy(), (7 - 1) / 7 * 100, 0.01)
end

-- Backspace / streak bookkeeping -------------------------------------------

function T.backspace_restores_streak_without_inflating_longest()
    local trainer = TypingTrainer.new({ text = "abcdef" })
    trainer:handleInput("a") -- correct, streak 1
    trainer:handleInput("b") -- correct, streak 2 (new longest)
    trainer:handleInput("x") -- wrong (expected c), streak resets

    H.equal(trainer.currentStreak, 0)
    H.equal(trainer.longestStreak, 2)

    trainer:backspace() -- undo the mistake
    H.equal(trainer.currentStreak, 2, "backspacing a mistake should restore the prior streak")
    H.equal(trainer.longestStreak, 2)

    trainer:backspace() -- undo the second correct keystroke
    H.equal(trainer.currentStreak, 1)
    H.equal(trainer.longestStreak, 1, "longestStreak must shrink back down, not stay inflated")
end

function T.no_backspace_mutator_disables_backspace()
    local trainer = TypingTrainer.new({ text = "abc", mutators = { "no_backspace" } })
    trainer:handleInput("a")
    trainer:handleInput("x") -- wrong

    local before = #trainer.typed
    local streakBefore, mistakesBefore = trainer.currentStreak, trainer.mistakes
    trainer:backspace()

    H.equal(#trainer.typed, before, "backspace must be a total no-op under no_backspace")
    H.equal(trainer.currentStreak, streakBefore)
    H.equal(trainer.mistakes, mistakesBefore)
end

-- Backspace vs. grace forgiveness (correctCount bookkeeping) -----------------

function T.forgiven_keystroke_and_its_backspace_both_leave_correct_count_at_zero()
    local trainer = TypingTrainer.new({ text = "abcd", keyboardModel = keyboardWithGrace("a") })

    trainer:handleInput("x") -- wrong where "a" was expected: grace forgives it
    H.equal(trainer.mistakes, 0, "grace should have forgiven the miss")
    H.equal(trainer.correctCount, 0, "a forgiven keystroke must not count as correct")

    trainer:backspace()
    H.equal(trainer.correctCount, 0, "backspacing a forgiven keystroke must not go negative")
end

function T.backing_out_a_forgiven_and_a_correct_keystroke_lands_on_zero()
    local trainer = TypingTrainer.new({ text = "abcd", keyboardModel = keyboardWithGrace("a") })

    trainer:handleInput("x") -- forgiven
    H.equal(trainer.correctCount, 0)

    trainer:handleInput("b") -- genuinely correct
    H.equal(trainer.correctCount, 1)

    trainer:backspace() -- undo the correct keystroke
    H.equal(trainer.correctCount, 0)

    trainer:backspace() -- undo the forgiven keystroke
    H.equal(trainer.correctCount, 0, "backspacing the forgiven keystroke must not go negative")
end

function T.backspace_of_a_correct_keystroke_returns_correct_count_to_zero()
    local trainer = TypingTrainer.new({ text = "abcd" })

    trainer:handleInput("a")
    H.equal(trainer.correctCount, 1)

    trainer:backspace()
    H.equal(trainer.correctCount, 0)
end

function T.backspace_decrements_correct_count_by_exactly_one()
    local trainer = TypingTrainer.new({ text = "abcdef" })

    trainer:handleInput("a")
    trainer:handleInput("b")
    trainer:handleInput("c")
    H.equal(trainer.correctCount, 3)

    trainer:backspace()
    H.equal(trainer.correctCount, 2)
end

function T.only_the_truly_correct_keystroke_decrements_when_a_forgiven_one_is_ahead_of_it()
    local trainer = TypingTrainer.new({ text = "abcd", keyboardModel = keyboardWithGrace("b") })

    trainer:handleInput("a") -- genuinely correct
    H.equal(trainer.correctCount, 1)

    trainer:handleInput("x") -- wrong where "b" was expected: forgiven, so no increment
    H.equal(trainer.mistakes, 0)
    H.equal(trainer.correctCount, 1)

    trainer:backspace() -- undo the forgiven keystroke
    H.equal(trainer.correctCount, 1, "backspacing a forgiven keystroke changed a count it never earned")

    trainer:backspace() -- undo the genuinely correct keystroke
    H.equal(trainer.correctCount, 0)
end

-- Backspace vs. protected misses (streak bookkeeping) ------------------------
-- A protected miss is stored with correct = false (it still costs a mistake)
-- but never reset the live streak, so recalculateStreaks must not break on it.
-- Nor may it count it as a hit: live, a protected miss leaves the streak
-- exactly where it was, and the recalculated value has to equal the value
-- pure live play showed at that point.

function T.backspace_after_a_protected_miss_keeps_the_recalculated_streak()
    local trainer = TypingTrainer.new({ text = "abcd", keyboardModel = keyboardWithProtect("b") })

    trainer:handleInput("a") -- correct, streak 1
    trainer:handleInput("q") -- protected miss (expected "b"): streak survives
    H.equal(trainer.currentStreak, 1, "protect should hold the live streak")
    H.equal(trainer.mistakes, 1, "a protected miss still costs a mistake")

    trainer:handleInput("c") -- correct, streak 2

    trainer:backspace() -- undo the correct keystroke; the protected miss stays in history
    H.equal(trainer.currentStreak, 1,
        "backspace recalculation must give the live value: not broken, not inflated")
    H.equal(trainer.longestStreak, 1)
    H.equal(trainer.mistakes, 1, "backspacing a correct keystroke must not touch the mistake count")
end

function T.backspace_still_breaks_the_recalculated_streak_at_a_regular_miss()
    local trainer = TypingTrainer.new({ text = "abcd" })

    trainer:handleInput("a") -- correct, streak 1
    trainer:handleInput("x") -- regular miss (expected "b"), streak resets
    H.equal(trainer.currentStreak, 0)

    trainer:handleInput("c") -- correct, streak 1

    trainer:backspace() -- undo the correct keystroke; the regular miss remains the tail
    H.equal(trainer.currentStreak, 0, "a regular miss must still break the recalculated streak")
    H.equal(trainer.longestStreak, 1)
end

function T.backspacing_all_the_way_out_of_a_protected_miss_shrinks_the_streak_stepwise()
    local trainer = TypingTrainer.new({ text = "abcdefgh", keyboardModel = keyboardWithProtect("b") })

    trainer:handleInput("a") -- streak 1
    trainer:handleInput("q") -- protected miss at "b", streak survives
    trainer:handleInput("c") -- streak 2
    trainer:handleInput("d") -- streak 3
    H.equal(trainer.longestStreak, 3)

    trainer:backspace() -- undo "d"
    H.equal(trainer.currentStreak, 2, "same as the live streak before \"d\" was typed")
    H.equal(trainer.longestStreak, 2)

    trainer:backspace() -- undo "c"; history is now "a" + the protected miss
    H.equal(trainer.currentStreak, 1, "the protected miss neither breaks nor extends the streak")
    H.equal(trainer.longestStreak, 1)

    trainer:backspace() -- undo the protected miss itself
    H.equal(trainer.currentStreak, 1)
    H.equal(trainer.longestStreak, 1)
    H.equal(trainer.mistakes, 0, "backspacing the protected miss must roll back the mistake it cost")

    trainer:backspace() -- undo "a"
    H.equal(trainer.currentStreak, 0)
    H.equal(trainer.longestStreak, 0)
end

function T.mixed_protected_and_regular_misses_only_reset_the_streak_at_regular_positions()
    local trainer = TypingTrainer.new({ text = "abcdef", keyboardModel = keyboardWithProtect("b") })

    trainer:handleInput("a") -- correct, streak 1
    trainer:handleInput("q") -- protected miss at "b", streak survives
    trainer:handleInput("x") -- regular miss at "c", streak resets
    H.equal(trainer.currentStreak, 0)

    trainer:handleInput("d") -- correct, streak 1
    H.equal(trainer.longestStreak, 1)

    trainer:backspace() -- undo "d"; the regular miss is now the last entry
    H.equal(trainer.currentStreak, 0, "the regular miss must still cap the recalculated streak at zero")

    trainer:backspace() -- undo the regular miss; history is now "a" + the protected miss
    H.equal(trainer.currentStreak, 1,
        "removing the regular miss must leave the streak at its live value before that miss")
    H.equal(trainer.longestStreak, 1)
end

function T.backspace_recalculation_matches_live_streak_across_a_grace_forgiven_miss()
    local trainer = TypingTrainer.new({ text = "abcdef", keyboardModel = keyboardWithGrace("b") })

    trainer:handleInput("a") -- correct, streak 1
    trainer:handleInput("q") -- forgiven miss (expected "b"): streak unchanged
    local liveAfterForgiven = trainer.currentStreak
    trainer:handleInput("c") -- correct
    local liveAfterC = trainer.currentStreak
    H.equal(liveAfterC, liveAfterForgiven + 1)

    trainer:handleInput("d")
    trainer:backspace() -- undo "d": must land on the live value seen after "c"
    H.equal(trainer.currentStreak, liveAfterC,
        "a forgiven miss must not be counted as a hit by the recalculation")

    trainer:backspace() -- undo "c"
    H.equal(trainer.currentStreak, liveAfterForgiven)
end

-- Scoring: fallback vs. computeKeyScore contract ----------------------------

function T.scoring_uses_legacy_fallback_without_computeKeyScore()
    local stubModel = {
        getTotalMultiplier = function(self) return 2.0 end,
        getKeyBonus = function(self, key) return 0.5 end,
    }
    local trainer = TypingTrainer.new({ text = "a", keyboardModel = stubModel, baseScorePerChar = 1 })
    trainer:handleInput("a")

    -- (baseScorePerChar * multiplier) + bonus = (1 * 2.0) + 0.5
    H.near(trainer.score, 2.5)
end

function T.scoring_uses_computeKeyScore_when_present()
    local seenChar, seenCtx
    local stubModel = {
        computeKeyScore = function(self, char, ctx)
            seenChar, seenCtx = char, ctx
            return 42, { crit = true, coins = 3 }
        end,
    }
    local trainer = TypingTrainer.new({ text = "a", keyboardModel = stubModel })
    trainer:handleInput("a")

    H.equal(trainer.score, 42, "score must come from computeKeyScore, not the legacy path")
    H.equal(seenChar, "a")
    H.equal(seenCtx.streak, 1)
    H.isTrue(seenCtx.isVowel, "'a' should be flagged as a vowel")
end

function T.compute_key_score_receives_full_context()
    local seenCtx
    local stubModel = {
        computeKeyScore = function(self, char, ctx) seenCtx = ctx; return 1, {} end,
    }
    local trainer = TypingTrainer.new({ text = "ab", keyboardModel = stubModel, round = 3 })

    trainer:handleInput("a")
    H.equal(seenCtx.round, 3)
    H.equal(seenCtx.prevChar, nil, "no keystroke precedes the first character")

    trainer:handleInput("b")
    H.equal(seenCtx.prevChar, "a")
    H.equal(seenCtx.streak, 2)
end

-- Completion ----------------------------------------------------------------

function T.finishes_exactly_at_text_length_and_cannot_be_overtyped()
    local trainer = TypingTrainer.new({ text = "ab" })

    trainer:handleInput("a")
    H.isFalse(trainer.finished)

    trainer:handleInput("b")
    H.isTrue(trainer.finished)
    H.equal(#trainer.typed, 2)

    trainer:handleInput("c") -- must be ignored once finished
    H.equal(#trainer.typed, 2, "typed entries must not grow past the text length")
end

-- Events ----------------------------------------------------------------

function T.events_fire_with_correct_arguments()
    local pressedLog = {}
    local missedArgs, critArgs

    local critModel = {
        computeKeyScore = function(self, char, ctx)
            if char == "a" then return 10, { crit = true } end
            return 1, {}
        end,
    }

    local trainer = TypingTrainer.new({
        text = "ab",
        keyboardModel = critModel,
        onKeyPressed = function(char, correct) table.insert(pressedLog, { char = char, correct = correct }) end,
        onKeyMissed = function(char, expected) missedArgs = { char = char, expected = expected } end,
        onCrit = function(char, points) critArgs = { char = char, points = points } end,
    })

    trainer:handleInput("a") -- correct, and crits
    H.equal(#pressedLog, 1)
    H.equal(pressedLog[1].char, "a")
    H.isTrue(pressedLog[1].correct)
    H.isTrue(critArgs ~= nil, "onCrit should have fired")
    H.equal(critArgs.char, "a")
    H.equal(critArgs.points, 10)
    H.isTrue(missedArgs == nil, "onKeyMissed must not fire on a correct keystroke")

    trainer:handleInput("x") -- wrong (expected 'b')
    H.equal(#pressedLog, 2)
    H.equal(pressedLog[2].char, "x")
    H.isFalse(pressedLog[2].correct)
    H.isTrue(missedArgs ~= nil, "onKeyMissed should have fired")
    H.equal(missedArgs.char, "x")
    H.equal(missedArgs.expected, "b")
end

-- Streak milestones -----------------------------------------------------

function T.streak_milestone_retriggers_after_a_reset()
    local trainer = TypingTrainer.new({ text = string.rep("a", 30) })
    for i = 1, 10 do trainer:handleInput("a") end
    H.equal(trainer.lastMilestoneStreak, 10)

    trainer:handleInput("z") -- wrong, breaks the streak
    H.equal(trainer.lastMilestoneStreak, 0, "a broken streak should reset the milestone watermark")

    for i = 1, 10 do trainer:handleInput("a") end
    H.equal(trainer.currentStreak, 10)
    H.equal(trainer.lastMilestoneStreak, 10, "climbing back to the same milestone should re-trigger it")
end

-- decaying_text mutator ------------------------------------------------------

function T.decaying_text_only_fades_when_mutator_is_active()
    local plain = TypingTrainer.new({ text = "abc" })
    plain.idleTime = 10
    H.equal(plain:getDecayAlpha(0), 1, "without the mutator, characters never fade")
end

function T.decaying_text_fades_pending_characters_the_longer_the_player_hesitates()
    local trainer = TypingTrainer.new({ text = "abc", mutators = { "decaying_text" } })
    H.equal(trainer:getDecayAlpha(0), 1, "freshly started: no decay yet")

    trainer.idleTime = 5
    local nearAlpha = trainer:getDecayAlpha(0)
    local farAlpha = trainer:getDecayAlpha(5)
    H.isTrue(nearAlpha < 1, "idle time should fade the immediate next character")
    H.isTrue(farAlpha <= nearAlpha, "characters further ahead of the caret fade at least as much")
end

-- Backspace vs. the idle timer ----------------------------------------------
-- Backspace is an active player interaction, so it must restart idleTime the
-- same way handleInput does. Otherwise the decaying_text mutator keeps
-- characters near the new caret position faded after the player just moved.

function T.backspace_resets_idle_time_and_restores_decay_alpha()
    local trainer = TypingTrainer.new({ text = "abcdef", mutators = { "decaying_text" } })
    trainer:handleInput("a")
    trainer:handleInput("b")
    trainer:handleInput("c")

    trainer.idleTime = 2.0 -- past the default threshold for distanceAhead = 0
    H.isTrue(trainer:getDecayAlpha(0) < 1,
        "the caret char should already be fading before the backspace")

    trainer:backspace()
    H.equal(trainer.idleTime, 0, "backspace must reset idleTime")
    H.equal(trainer:getDecayAlpha(0), 1,
        "after backspace the caret char must be fully visible again")
end

function T.backspace_resets_idle_time_without_the_decaying_text_mutator()
    local trainer = TypingTrainer.new({ text = "abcdef" })
    trainer:handleInput("a")
    trainer.idleTime = 7.5

    trainer:backspace()
    H.equal(trainer.idleTime, 0,
        "the reset is unconditional; it is not gated on decaying_text")
end

function T.consecutive_backspaces_each_reset_idle_time()
    local trainer = TypingTrainer.new({ text = "abcdef" })
    trainer:handleInput("a")
    trainer:handleInput("b")

    trainer:backspace()
    H.equal(trainer.idleTime, 0, "first backspace should reset idleTime")

    trainer.idleTime = 0.4
    trainer:backspace()
    H.equal(trainer.idleTime, 0,
        "second backspace should reset the idleTime that accumulated after the first")
end

function T.backspace_then_handle_input_leaves_idle_time_at_zero()
    local trainer = TypingTrainer.new({ text = "abcdef" })
    trainer:handleInput("a")
    trainer.idleTime = 3.0

    trainer:backspace()
    H.equal(trainer.idleTime, 0, "backspace resets the timer")

    trainer:handleInput("a")
    H.equal(trainer.idleTime, 0,
        "handleInput also resets idleTime; both paths must agree at zero")
end

function T.no_backspace_mutator_leaves_idle_time_untouched()
    local trainer = TypingTrainer.new({ text = "abcdef", mutators = { "no_backspace" } })
    trainer:handleInput("a")
    trainer.idleTime = 4.0

    trainer:backspace()
    H.equal(trainer.idleTime, 4.0,
        "the no_backspace guard must short-circuit before the idleTime reset")
    H.equal(#trainer.typed, 1, "and the typed history must not shrink")
end

-- Word-boundary line wrapping -------------------------------------------------

function T.wrapWords_breaks_on_word_boundaries_not_mid_word()
    local text = "abc def ghi"
    local lines = TypingTrainer.wrapWords(text, 7)

    H.equal(#lines, 2)
    H.equal(text:sub(lines[1].startIndex, lines[1].endIndex), "abc def")
    -- The second line must not have split "ghi".
    H.isTrue(text:sub(lines[2].startIndex, lines[2].endIndex):find("ghi") ~= nil)
end

function T.wrapWords_hard_breaks_a_word_longer_than_the_line()
    local text = "supercalifragilistic"
    local lines = TypingTrainer.wrapWords(text, 6)

    for _, ln in ipairs(lines) do
        H.isTrue(ln.endIndex - ln.startIndex + 1 <= 6, "no line should exceed charsPerLine")
    end

    local rebuilt = {}
    for _, ln in ipairs(lines) do
        table.insert(rebuilt, text:sub(ln.startIndex, ln.endIndex))
    end
    H.equal(table.concat(rebuilt), text, "no characters may be lost or duplicated by wrapping")
end

function T.wrapWords_handles_empty_text()
    local lines = TypingTrainer.wrapWords("", 10)
    H.equal(#lines, 1)
    H.equal(lines[1].startIndex, 1)
    H.equal(lines[1].endIndex, 0)
end

return T
