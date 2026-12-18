-- states/roundState.lua
-- The typing round itself. On completion it hands off to resultsState rather
-- than deciding navigation here -- that used to live in this file's key
-- handling and made "press S for shop" pay out full round money on Escape.

local StateManager = require("engine/stateManager")
local TypingTrainer = require("modules/typing/trainer")
local TextGenerator = require("modules/typing/textGenerator")
local Context = require("modules/game/context")
local Screen = require("modules/ui/screen")
local Theme = require("modules/ui/theme")
local Steam = require("modules/steam/steam")
local ConfigManager = require("engine/configManager")

local RoundState = {
    name = "RoundState",
    logical = true,
}

local trainer = nil
local player = nil
local sampleText = "The quick brown fox jumps over the lazy dog."

-- Money earned for a round. Pulled out to a named function so it is testable
-- headless without standing up a trainer/graphics context. The progression
-- moneyMultiplier setting scales the payout; unusable values fall back to 1,
-- which keeps the default payout exactly half the score floored.
function RoundState.calculateMoney(score)
    local multiplier = ConfigManager:get("progression.moneyMultiplier", 1)
    if type(multiplier) ~= "number" or multiplier ~= multiplier
        or multiplier < 0 or multiplier == math.huge then
        multiplier = 1
    end
    return math.floor((score or 0) * 0.5 * multiplier)
end

function RoundState.enter()
    -- Context.player() is the one memoized instance; never PlayerModel.load()
    -- here, that was the source of the three-divergent-copies money desync.
    player = Context.player()
    player:startSession()

    local difficulty = player:getCurrentDifficulty()

    -- Feed the active run's mutators for this round in up front: they shape BOTH
    -- the text generator (timed_burst shortens, decaying_text drops trailing
    -- punctuation) and the trainer (gameplay mechanics). Run exposes them through
    -- getMutators(round) (empty on normal rounds, one id on boss rounds), not a
    -- .mutators field, so read them from the round the player is on rather than a
    -- stale table reference. Absent run -> nil, which both consumers handle.
    local runMutators
    if Context.run and type(Context.run.getMutators) == "function" then
        runMutators = Context.run:getMutators(player.currentRound)
    end

    local ok, generated = pcall(function()
        return TextGenerator:getRandomText(difficulty, {
            round = player.currentRound,
            mutators = runMutators,
        })
    end)
    local text = (ok and generated) or sampleText

    local options = {
        text = text,
        difficulty = difficulty,
        displayName = "Round " .. player.currentRound,
        keyboardModel = player.keyboard,
        round = player.currentRound,
        onComplete = function(stats)
            local moneyEarned = RoundState.calculateMoney(stats.score)
            stats.moneyEarned = moneyEarned

            -- endSession and addMoney both persist; do not save a third time.
            if (player.stats.totalSessions or 0) == 0 then
                Steam.unlockAchievement("FIRST_ROUND_COMPLETE")
            end
            player:endSession(stats)
            player:addMoney(moneyEarned)

            -- Hand the score to the run itself: advancing run.round, setting
            -- complete/failed and the run-based achievement hooks all live in
            -- Run:submitScore. A bare-table run (or no run) need not implement it.
            local submission = nil
            if Context.run and type(Context.run.submitScore) == "function" then
                submission = Context.run:submitScore(stats.score)
            end

            -- The Run's answer is the gate, because its score curve carries the
            -- endless tier multiplier and player:getRequiredScore() does not: at
            -- tier 2 round 1 the player still says 20 while the run demands 25.
            -- Reading them separately let results show a pass the run had already
            -- failed. The player curve stays as the fallback for runs that report
            -- nothing (bare tables from a restored save, or no run at all).
            local requiredScore = player:getRequiredScore()
            local passed = stats.score >= requiredScore
            if type(submission) == "table" then
                requiredScore = submission.requiredScore or requiredScore
                passed = submission.passed == true
            end

            Context.setPendingResults({
                stats = stats,
                moneyEarned = moneyEarned,
                requiredScore = requiredScore,
                passed = passed,
                round = player.currentRound,
            })

            StateManager.switch("resultsState")
        end,
    }

    -- Pass the same round mutators the text generator saw on to the trainer so
    -- gameplay mechanics (no_backspace, timed_burst clock, decaying fade) stay in
    -- sync with the text it is showing.
    if runMutators and #runMutators > 0 then
        options.mutators = runMutators
    end

    trainer = TypingTrainer.new(options)
end

-- Exposed for headless tests: the live trainer built by enter(), or nil after
-- exit(). Lets tests assert which mutators reached the trainer without a
-- graphics context.
function RoundState.getTrainer()
    return trainer
end

function RoundState.exit()
    -- Drop everything so re-entering (next round, or after a game over) never
    -- sees a stale trainer or player reference from a previous visit.
    trainer = nil
    player = nil
end

-- Called by StateManager when an overlay pushed on top of us (pauseState)
-- pops back. The trainer holds its own state, so there is nothing to rebuild.
function RoundState.resume()
    if trainer then
        trainer:resumeClock()
    end
    if player then player:resumeSession() end
end

function RoundState.update(dt)
    if trainer then
        trainer:update(dt)
    end
end

function RoundState.draw()
    local base = Theme.color("base")
    love.graphics.clear(base[1], base[2], base[3], base[4] or 1)

    if not trainer then
        Theme.setColor("error")
        love.graphics.printf("Error: No trainer available", 0, Screen.getHeight() / 2,
            Screen.getWidth(), "center")
        return
    end

    local margin = Theme.spacing.xl
    trainer:draw(margin, margin, Screen.getWidth() - margin * 2, Screen.getHeight() - margin * 2)
end

function RoundState.keypressed(key)
    if not trainer or trainer.finished then return end

    if key == "backspace" then
        trainer:backspace()
    elseif key == "escape" then
        -- Pause, don't pay out. StateManager.push/pop are unit 4's addition;
        -- fall back to the menu (without finishing the trainer, so no money
        -- is awarded) if pauseState or the push API isn't available yet.
        local pushed = false
        if StateManager.push then
            local exists = not StateManager.loadState or StateManager.loadState("pauseState")
            if exists then
                trainer:pauseClock()
                player:pauseSession()
                pushed = pcall(StateManager.push, "pauseState")
            end
        end
        if not pushed then
            trainer:resumeClock()
            player:resumeSession()
            StateManager.switch("menuState")
        end
    end
end

function RoundState.textinput(text)
    if not trainer or trainer.finished then return end
    trainer:handleInput(text)
end

return RoundState
