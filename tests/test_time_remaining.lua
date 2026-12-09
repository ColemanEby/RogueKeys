-- tests/test_time_remaining.lua
-- Coverage for TypingTrainer:getTimeRemaining(): nil when the round has no
-- time limit, the full limit before the first keystroke, counting down while
-- the round runs, frozen while paused or finished, and never below zero. The
-- difficulty-sourced limits (easy 60 / hard 30) are covered too. love.timer
-- .getTime is stubbed with a test-controlled clock in every case and always
-- restored, even on failure.

local H = require("tests/helpers")
local TypingTrainer = require("modules/typing/trainer")

-- Runs body(clock) with love.timer.getTime replaced by a stub returning the
-- mutable clock; the real getter is restored even when an assertion throws.
local function withStubbedClock(body)
    local realGetTime = love.timer.getTime
    local clock = { now = 0 }
    love.timer.getTime = function() return clock.now end
    local ok, err = pcall(body, clock)
    love.timer.getTime = realGetTime
    if not ok then error(err, 0) end
end

return {

    ["timeRemaining_is_nil_without_a_time_limit"] = function()
        withStubbedClock(function()
            local trainer = TypingTrainer.new({ text = "abcdef", timeLimit = 0 })
            H.equal(trainer:getTimeRemaining(), nil,
                "a round with no time limit has no remaining time to report")
        end)
    end,

    ["timeRemaining_is_the_full_limit_before_the_first_key"] = function()
        withStubbedClock(function(clock)
            clock.now = 77
            local trainer = TypingTrainer.new({ text = "abcdef", timeLimit = 30 })
            H.equal(trainer:getTimeRemaining(), 30,
                "the clock starts on the first keystroke, so the whole limit is left")
        end)
    end,

    ["timeRemaining_counts_down_and_freezes_while_paused"] = function()
        withStubbedClock(function(clock)
            local trainer = TypingTrainer.new({ text = "abcdef", timeLimit = 30 })

            clock.now = 100
            trainer:handleInput("a")

            clock.now = 110
            H.equal(trainer:getTimeRemaining(), 20,
                "10s of round time spent leaves 20s of a 30s limit")

            clock.now = 110
            trainer:pauseClock()

            clock.now = 150
            H.equal(trainer:getTimeRemaining(), 20,
                "the countdown must be frozen at the pause instant")

            clock.now = 150
            trainer:resumeClock()

            clock.now = 155
            H.equal(trainer:getTimeRemaining(), 15,
                "after resume only the unpaused time (10 before + 5 after) counts")
        end)
    end,

    ["timeRemaining_never_goes_below_zero"] = function()
        withStubbedClock(function(clock)
            local trainer = TypingTrainer.new({ text = "abcdef", timeLimit = 30 })

            clock.now = 100
            trainer:handleInput("a")

            clock.now = 500 -- 400s of round time, and update() never ran
            H.equal(trainer:getTimeRemaining(), 0,
                "an expired-but-still-live round must report zero, not a negative number")
        end)
    end,

    ["timeRemaining_stays_fixed_after_the_round_is_finished"] = function()
        withStubbedClock(function(clock)
            local trainer = TypingTrainer.new({ text = "ab", timeLimit = 30 })

            clock.now = 100
            trainer:handleInput("a")

            clock.now = 112
            trainer:handleInput("b")
            H.isTrue(trainer.finished, "typing the whole text must finish the round")
            H.equal(trainer:getTimeRemaining(), 18,
                "a finished round must report the remaining time frozen at its end")

            clock.now = 200
            H.equal(trainer:getTimeRemaining(), 18,
                "the finished round's remaining time must not keep draining")
        end)
    end,

    ["timeRemaining_uses_the_difficulty_limit"] = function()
        withStubbedClock(function()
            local hard = TypingTrainer.new({ text = "abcdef", difficulty = "hard" })
            H.equal(hard:getTimeRemaining(), 30,
                "hard difficulty carries a 30s limit")

            local easy = TypingTrainer.new({ text = "abcdef", difficulty = "easy" })
            H.equal(easy:getTimeRemaining(), 60,
                "easy difficulty carries a 60s limit")
        end)
    end,
}
