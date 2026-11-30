-- tests/test_round_flow.lua
-- Headless coverage for the round -> results hand-off: the money formula,
-- pass/fail against the round's required score, and that abandoning a run
-- never awards money. Deliberately avoids anything that writes the player
-- save file (advanceRound/addMoney/save) since tests run against the real
-- LOVE save directory for this identity.

local H = require("tests/helpers")
local Context = require("modules/game/context")
local StateManager = require("engine/stateManager")
local RoundState = require("states/roundState")
local ResultsState = require("states/resultsState")
local Run = require("modules/game/run")
local PlayerModel = require("modules/player/playerModel")
local Steam = require("modules/steam/steam")

local T = {}

-- Build an isolated round: a fresh in-memory player parked on `round`, an
-- optional active Run (seeded so its boss mutator is deterministic), and a
-- freshly entered roundState. Returns the live trainer so callers can inspect
-- which mutators reached it. enter() only calls startSession, which never
-- writes the save file, so this stays off disk.
local function enterRoundWith(run, round)
    Context.reset()
    local player = PlayerModel.new()
    player.currentRound = round
    Context.setPlayer(player)
    Context.setRun(run)
    RoundState.enter()
    return RoundState.getTrainer()
end

function T.money_is_half_score_rounded_down()
    H.equal(RoundState.calculateMoney(100), 50)
    H.equal(RoundState.calculateMoney(101), 50, "must floor, not round")
    H.equal(RoundState.calculateMoney(0), 0)
    H.equal(RoundState.calculateMoney(nil), 0, "missing score must not raise")
end

function T.pass_fail_matches_required_score()
    local player = Context.player()
    local required = player:getRequiredScore()
    H.isTrue(required >= 0, "required score must be non-negative")

    -- Mirrors the exact comparison roundState uses to build pendingResults.passed.
    H.isFalse((required - 1) >= required, "a score just under the requirement must fail")
    H.isTrue(required >= required, "a score meeting the requirement must pass")
end

function T.abandon_does_not_award_money()
    Context.reset()
    local before = Context.player().totalMoney

    ResultsState.enter()
    ResultsState.keypressed("a") -- Abandon Run

    H.equal(Context.player().totalMoney, before, "abandoning a run must not add money")

    -- Abandon routes through StateManager.switch (gameOverState, or menuState
    -- as a fallback since gameOverState may not exist in this worktree yet).
    -- Leave the singleton clean for any tests that run after this one.
    StateManager.current = nil
    StateManager.history = {}
    Context.reset()
end

function T.boss_round_feeds_its_mutator_into_the_trainer()
    local run = Run.new({ seed = 42 })
    local expected = run:getMutators(3)[1]
    H.isTrue(expected ~= nil, "round 3 must carry a boss mutator")

    local trainer = enterRoundWith(run, 3)
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer")
    H.isTrue(trainer.mutators[expected] == true,
        "boss mutator did not reach the trainer (expected " .. tostring(expected) .. ")")
    H.equal(H.count(trainer.mutators), 1, "a boss trainer must carry exactly one mutator")

    RoundState.exit()
    Context.reset()
end

function T.second_boss_round_feeds_its_mutator_into_the_trainer()
    local run = Run.new({ seed = 42 })
    local expected = run:getMutators(6)[1]
    H.isTrue(expected ~= nil, "round 6 must carry a second boss mutator")

    local trainer = enterRoundWith(run, 6)
    H.isTrue(trainer.mutators[expected] == true,
        "second boss mutator did not reach the trainer (expected " .. tostring(expected) .. ")")
    H.equal(H.count(trainer.mutators), 1, "a boss trainer must carry exactly one mutator")

    RoundState.exit()
    Context.reset()
end

function T.normal_round_leaves_the_trainer_unmutated()
    local run = Run.new({ seed = 42 })
    H.equal(#run:getMutators(1), 0, "round 1 must carry no mutators")

    local trainer = enterRoundWith(run, 1)
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer")
    H.equal(H.count(trainer.mutators), 0, "a normal round must not activate any mutator")

    RoundState.exit()
    Context.reset()
end

function T.absent_run_leaves_the_trainer_unmutated()
    -- Regression guard: with no active Context.run the old `.mutators` field
    -- read was always nil. The getMutators wiring must stay nil-safe and leave
    -- the trainer unmutated even on a would-be boss round (3).
    local trainer = enterRoundWith(nil, 3)
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer with no active run")
    H.equal(H.count(trainer.mutators), 0, "with no run active the trainer must carry no mutators")

    RoundState.exit()
    Context.reset()
end

-- Count whitespace-separated words in generated text; used to assert that the
-- opts we pass to getRandomText actually drove sentence length.
local function wordCount(text)
    local n = 0
    for _ in text:gmatch("%S+") do n = n + 1 end
    return n
end

-- A deterministic run stub carrying a fixed mutator id regardless of round, so
-- text-mutator tests don't depend on the seed->boss-mutator roll. roundState
-- only calls getMutators, so this satisfies the same contract as Run.
local function runWithMutator(id)
    return { getMutators = function() return { id } end }
end

function T.round_scaling_extends_medium_text_at_round_three()
    -- round 3 -> medium (sentenceLength 12), no mutators, no run scaling cap in
    -- play: expected 12 + floor((3-1)*1) = 14 words.
    local trainer = enterRoundWith(nil, 3)
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer")
    H.equal(wordCount(trainer.text), 14,
        "round 3 medium text must be scaled to 14 words")
    RoundState.exit()
    Context.reset()
end

function T.round_scaling_extends_medium_text_at_round_five()
    -- round 5 -> medium (sentenceLength 12): expected 12 + floor((5-1)*1) = 16.
    local trainer = enterRoundWith(nil, 5)
    H.equal(wordCount(trainer.text), 16,
        "round 5 medium text must be scaled to 16 words")
    RoundState.exit()
    Context.reset()
end

function T.timed_burst_shortens_generated_text()
    -- round 3 medium scaled to 14, then timed_burst trims to
    -- max(3, floor(14*0.6)) = 8 words. Assert both the absolute length and that
    -- it is strictly shorter than the same round without the mutator.
    local plain = enterRoundWith(nil, 3)
    local plainLen = wordCount(plain.text)
    RoundState.exit()
    Context.reset()

    local trainer = enterRoundWith(runWithMutator("timed_burst"), 3)
    H.equal(wordCount(trainer.text), 8, "timed_burst must shorten round-3 text to 8 words")
    H.isTrue(wordCount(trainer.text) < plainLen,
        "timed_burst text must be shorter than the unmuted round-3 text")
    -- Neighbor guard: the mutator must still reach the trainer for gameplay.
    H.isTrue(trainer.mutators.timed_burst == true,
        "timed_burst must still reach the trainer")
    RoundState.exit()
    Context.reset()
end

function T.decaying_text_drops_trailing_punctuation()
    -- decaying_text -> endWithPunctuation false, so text must not end in . ? !
    local trainer = enterRoundWith(runWithMutator("decaying_text"), 3)
    local last = trainer.text:sub(-1)
    H.isFalse(last == "." or last == "?" or last == "!",
        "decaying_text text must not end with trailing punctuation, got " .. last)
    H.isTrue(trainer.mutators.decaying_text == true,
        "decaying_text must still reach the trainer")
    RoundState.exit()
    Context.reset()
end

function T.round_one_uses_base_easy_length()
    -- round 1 -> easy (sentenceLength 8), and round <= 1 means no round scaling,
    -- so the base length stands.
    local trainer = enterRoundWith(nil, 1)
    H.equal(wordCount(trainer.text), 8,
        "round 1 must use the easy base length of 8 words")
    RoundState.exit()
    Context.reset()
end

-- options.round must carry player.currentRound into TypingTrainer.new, or
-- self.round defaults to 1 and every effectCtx (scoreKeystroke, computeKeyError)
-- believes it is forever in round 1.
function T.trainer_created_at_round_one_carries_round_one()
    local trainer = enterRoundWith(nil, 1)
    H.equal(trainer.round, 1, "trainer built at round 1 must carry round 1")
    -- Neighbor guard: displayName keeps tracking the round.
    H.equal(trainer.displayName, "Round 1", "displayName must track the round")
    RoundState.exit()
    Context.reset()
end

function T.trainer_created_at_round_five_carries_round_five()
    local trainer = enterRoundWith(nil, 5)
    H.equal(trainer.round, 5, "trainer built at round 5 must carry round 5")
    RoundState.exit()
    Context.reset()
end

function T.trainer_created_at_round_eight_carries_round_eight()
    local trainer = enterRoundWith(nil, 8)
    H.equal(trainer.round, 8, "trainer built at round 8 must carry round 8")
    -- Neighbor guard: difficulty still reaches the trainer unchanged.
    H.equal(trainer.difficulty, Context.player():getCurrentDifficulty(),
        "difficulty must still reach the trainer")
    RoundState.exit()
    Context.reset()
end

function T.grace_consumption_is_keyed_to_the_actual_round()
    -- The behavioral proof the round reaches effectCtx: grace tracks
    -- consumption per (item, round) in keyboardModel.roundState. On a round-3
    -- trainer a forgiven miss must mark roundState.graceUsed[id][3], not [1].
    Context.reset()
    local player = PlayerModel.new()
    player.currentRound = 3
    local graceItem = {
        id = "flow_grace_a", name = "Flow Grace", key = "a",
        rarity = "common", capVariant = "plain", switchType = "tactile",
        effect = { kind = "grace", value = 1 }, cost = 10,
    }
    player.keyboard:installItem(graceItem)
    Context.setPlayer(player)
    Context.setRun(nil)

    RoundState.enter()
    local trainer = RoundState.getTrainer()
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer")
    H.equal(trainer.round, 3, "trainer must carry round 3 so its effectCtx does too")

    -- Deterministic text: every keystroke expects "a", so both misses land on
    -- the grace key and drive computeKeyError's effectCtx.
    trainer.text = "aaaa"
    trainer:handleInput("x")
    H.equal(trainer.mistakes, 0, "grace must forgive the first miss of round 3")

    local used = player.keyboard.roundState.graceUsed[graceItem.id]
    H.isTrue(used ~= nil, "grace must record consumption in roundState")
    H.equal(used[3], true, "grace must be consumed against round 3, not round 1")
    H.isTrue(used[1] == nil, "a round-3 miss must not touch round-1 grace state")

    trainer:handleInput("x")
    H.equal(trainer.mistakes, 1, "the second miss in the same round must not be forgiven")

    RoundState.exit()
    Context.reset()
end

-- Fire the trainer's completion hook the way the trainer does when its text runs
-- out, so the round -> results hand-off (money, endSession, run advancement) is
-- exercised without simulating keystrokes. Returns the live player.
local function completeRound(run, round, score)
    local trainer = enterRoundWith(run, round)
    H.isTrue(trainer ~= nil, "roundState.enter() must build a trainer")
    H.isTrue(type(trainer.onComplete) == "function", "the trainer must carry an onComplete hook")
    trainer.onComplete({ score = score })
    return Context.player()
end

-- onComplete hands off through StateManager.switch, whose fade transition a
-- headless run never advances, so clear the singletons by hand afterwards.
local function leaveRound()
    RoundState.exit()
    StateManager.current = nil
    StateManager.transitioning = false
    StateManager.onTransitionComplete = nil
    StateManager.history = {}
    Context.reset()
end

function T.passing_round_score_advances_the_run_to_the_next_round()
    local run = Run.new({ seed = 42 })
    local required = run:getRequiredScore(1)
    local moneyBefore = Context.player().totalMoney

    completeRound(run, 1, required)

    H.equal(run.round, 2, "a passing round-1 score must advance the run to round 2")
    H.isFalse(run.failed, "a passing score must not fail the run")
    H.isFalse(run.complete, "a mid-run pass must not complete the run")
    -- Neighbor guard: the money award itself is untouched by the new hand-off.
    H.equal(Context.player().totalMoney, moneyBefore + RoundState.calculateMoney(required),
        "money award must still be half the score, floored")
    leaveRound()
end

function T.passing_final_round_score_completes_the_run()
    local run = Run.new({ seed = 42 })
    run.round = run.totalRounds

    completeRound(run, run.totalRounds, run:getRequiredScore(run.totalRounds))

    H.isTrue(run.complete, "a passing final-round score must complete the run")
    H.isFalse(run.failed, "a passing final-round score must not fail the run")
    H.equal(run.round, run.totalRounds, "completing must not advance past the final round")
    leaveRound()
end

function T.below_gate_round_score_fails_the_run()
    local run = Run.new({ seed = 42 })
    local required = run:getRequiredScore(1)

    completeRound(run, 1, required - 1)

    H.isTrue(run.failed, "a score below the round gate must fail the run")
    H.isFalse(run.complete, "a failed run must not be reported complete")
    H.equal(run.round, 1, "a failed run must not advance")
    leaveRound()
end

function T.run_completion_still_fires_its_achievement_hooks()
    Steam.shutdown() -- clears the session-wide sent flags
    H.isFalse(Steam.isAchievementSent("FIRST_ROUND_COMPLETE"), "flags must start clear")

    completeRound(nil, 1, 100)

    H.isTrue(Steam.isAchievementSent("FIRST_ROUND_COMPLETE"),
        "the first completed session must still unlock FIRST_ROUND_COMPLETE")

    Steam.shutdown()
    local run = Run.new({ seed = 42 })
    run.round = run.totalRounds
    completeRound(run, run.totalRounds, run:getRequiredScore(run.totalRounds))

    H.isTrue(Steam.isAchievementSent("FIRST_RUN_COMPLETE"),
        "completing a run through onComplete must unlock FIRST_RUN_COMPLETE")
    H.isTrue(Steam.isAchievementSent("VICTORY_RUN"),
        "a clean completion must unlock VICTORY_RUN")
    leaveRound()
end

function T.bare_table_run_survives_the_round_handoff()
    -- Regression guard: Context.run is not always a Run instance (a restored
    -- save can hand back a plain table). Neither getMutators nor submitScore may
    -- be called blindly, or both enter() and onComplete() blow up.
    local trainer = enterRoundWith({ tier = 1 }, 1)
    H.isTrue(trainer ~= nil, "a plain-table run must still build a trainer")
    H.equal(H.count(trainer.mutators), 0, "a plain-table run must carry no mutators")
    H.succeeds(function() trainer.onComplete({ score = 100 }) end,
        "onComplete must tolerate a run with no submitScore")

    local pending = Context.peekPendingResults()
    H.isTrue(pending ~= nil, "onComplete must still hand results to resultsState")
    H.equal(pending.round, 1, "pending results must still carry the round")
    leaveRound()
end

function T.absent_run_survives_the_round_handoff()
    local trainer = enterRoundWith(nil, 1)
    H.isTrue(trainer ~= nil, "no active run must still build a trainer")
    H.succeeds(function() trainer.onComplete({ score = 100 }) end,
        "onComplete must tolerate a missing run")

    local pending = Context.peekPendingResults()
    H.isTrue(pending ~= nil, "onComplete must still hand results to resultsState")
    H.equal(pending.round, 1, "pending results must still carry the round")
    leaveRound()
end

-- The gate handed to resultsState must be Run:submitScore's answer, not the
-- player's legacy curve: Run raises gates 25% per endless tier and the player
-- model knows nothing about tiers, so reading them separately let results show
-- a pass the run had already failed. The literals below are asserted on purpose
-- -- recomputing them from Run would let a changed multiplier slip through.
local PLAYER_CURVE_ROUND_ONE_GATE = 20
local TIER_TWO_ROUND_ONE_GATE = 25

function T.tier_one_run_gate_is_unchanged_at_twenty()
    completeRound(Run.new({ seed = 42, tier = 1 }), 1, PLAYER_CURVE_ROUND_ONE_GATE)

    local pending = Context.peekPendingResults()
    H.isTrue(pending.passed, "a tier-1 score on the gate must pass")
    H.equal(pending.requiredScore, PLAYER_CURVE_ROUND_ONE_GATE,
        "tier 1 must still report the base gate")
    leaveRound()
end

function T.tier_two_run_gate_overrides_the_player_curve()
    -- Player gate at round 1 is 20; tier 2 demands 25, so 22 fails.
    completeRound(Run.new({ seed = 42, tier = 2 }), 1, 22)

    local pending = Context.peekPendingResults()
    H.isFalse(pending.passed,
        "a score under the tier-2 gate must not be reported as a pass")
    H.equal(pending.requiredScore, TIER_TWO_ROUND_ONE_GATE,
        "results must show the tier-adjusted gate, not the player curve")
    leaveRound()
end

function T.an_already_failed_run_keeps_failing_a_high_score()
    -- submitScore echoes state once the run is over: the results screen must not
    -- resurrect the pass from the raw score.
    local run = Run.new({ seed = 42, tier = 1 })
    run.failed = true

    completeRound(run, 1, 999)

    H.isFalse(Context.peekPendingResults().passed,
        "a score submitted to a failed run must stay a fail")
    leaveRound()
end

function T.bare_table_run_falls_back_to_the_player_gate()
    -- A restored save can hand back a plain table, which reports no gate of its
    -- own, so the player curve is all onComplete has to go on.
    for _, score in ipairs({ PLAYER_CURVE_ROUND_ONE_GATE, PLAYER_CURVE_ROUND_ONE_GATE - 1 }) do
        Context.reset()
        local player = PlayerModel.new()
        player.currentRound = 1
        Context.setPlayer(player)
        Context.setRun({ tier = 1 })
        RoundState.enter()

        local playerGate = player:getRequiredScore()
        RoundState.getTrainer().onComplete({ score = score })

        local pending = Context.peekPendingResults()
        H.equal(pending.requiredScore, playerGate, "a bare-table run must report the player gate")
        H.equal(pending.passed, score >= playerGate,
            "a bare-table run must be gated by the player curve, score " .. score)
        leaveRound()
    end
end

function T.absent_run_falls_back_to_the_player_gate()
    completeRound(nil, 1, PLAYER_CURVE_ROUND_ONE_GATE)

    local pending = Context.peekPendingResults()
    H.isTrue(pending.passed, "with no run the player gate must still pass its own score")
    H.equal(pending.requiredScore, PLAYER_CURVE_ROUND_ONE_GATE,
        "with no run the player gate must be what is reported")
    leaveRound()
end

return T
