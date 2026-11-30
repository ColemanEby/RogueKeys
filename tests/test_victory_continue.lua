-- tests/test_victory_continue.lua
-- VictoryState's "Continue (Endless)" button must install the fresh Run that
-- Run:nextTier() returns into Context, not discard it: a stale completed run
-- left in Context.run kept roundState reading the finished tier's score gates
-- and mutator seed.

local H = require("tests/helpers")
local Context = require("modules/game/context")
local Run = require("modules/game/run")

local T = {}

local switchCalls = {}
local events = {}
local VictoryState

local function completedRun(tier, seed)
    local run = Run.new({ rounds = 8, tier = tier, seed = seed })
    for round = 1, 8 do
        run:submitScore(run:getRequiredScore(round))
    end
    return run
end

-- Enter the victory screen and confirm the first button. Buttons are built in
-- enter() with selected = 1, which is "Continue (Endless)".
local function clickContinueEndless()
    VictoryState.enter({ round = 8 })
    VictoryState.keypressed("return")
end

-- nextTier reseeds with seed + 1, but a single reseed can still land on the
-- same boss mutator for both boss rounds; scan for the first seed where the
-- boss sequence actually changes so the mutation assertion is meaningful.
local function seedWithChangedBossSequence()
    for seed = 1, 50 do
        local run = Run.new({ rounds = 8, tier = 1, seed = seed })
        local advanced = run:nextTier()
        if advanced:getMutators(3)[1] ~= run:getMutators(3)[1]
            or advanced:getMutators(6)[1] ~= run:getMutators(6)[1] then
            return seed
        end
    end
    H.fail("no seed under 50 changes the boss mutator sequence")
end

-- test_state_manager.lua drops engine/stateManager from package.loaded and
-- keeps a fresh instance, so requiring it here could hand back a different
-- table than the one victoryState captured at load time. Reload both together
-- so the spy below sits on the exact instance victoryState calls.
function T.setup()
    Context.reset()
    switchCalls = {}
    events = {}
    package.loaded["engine/stateManager"] = nil
    package.loaded["states/victoryState"] = nil
    local StateManager = require("engine/stateManager")
    VictoryState = require("states/victoryState")
    StateManager.switch = function(name)
        switchCalls[#switchCalls + 1] = name
        events[#events + 1] = name
    end
end

function T.teardown()
    package.loaded["engine/stateManager"] = nil
    package.loaded["states/victoryState"] = nil
    Context.reset()
end

function T.continue_endless_installs_new_run_from_completed_tier_one()
    local oldRun = completedRun(1, 100)
    H.isTrue(oldRun:isComplete())
    H.equal(oldRun:getRound(), 8)
    Context.setRun(oldRun)

    clickContinueEndless()

    H.deepEqual(switchCalls, { "roundState" })
    local newRun = Context.run
    H.notEqual(newRun, oldRun, "Context.run must be replaced with the nextTier run")
    H.equal(newRun:getTier(), 2)
    H.equal(newRun:getRound(), 1)
    H.isFalse(newRun:isComplete())
    H.isFalse(newRun:isFailed())
end

function T.continue_endless_advances_tier_two_to_three()
    Context.setRun(completedRun(2, 200))

    clickContinueEndless()

    H.equal(Context.run:getTier(), 3)
    H.equal(Context.run:getRound(), 1)
    H.isFalse(Context.run:isComplete())
end

function T.continue_endless_advances_tier_three_to_four()
    Context.setRun(completedRun(3, 300))

    clickContinueEndless()

    H.equal(Context.run:getTier(), 4)
    H.equal(Context.run:getRound(), 1)
    H.isFalse(Context.run:isComplete())
end

function T.continue_endless_escalates_score_gates()
    for tier = 1, 3 do
        Context.reset()
        local oldRun = completedRun(tier, 400)
        Context.setRun(oldRun)

        clickContinueEndless()

        local newRun = Context.run
        H.equal(newRun:getTier(), tier + 1)
        H.isTrue(newRun:getRequiredScore(1) > oldRun:getRequiredScore(1),
            "tier " .. (tier + 1) .. " round 1 gate must exceed tier " .. tier .. "'s")
    end
end

function T.continue_endless_new_run_has_new_seed_and_mutators()
    local seed = seedWithChangedBossSequence()
    local oldRun = completedRun(1, seed)
    Context.setRun(oldRun)

    clickContinueEndless()

    local newRun = Context.run
    H.equal(newRun.seed, seed + 1, "nextTier must reseed so the sequence does not repeat")
    local differs = newRun:getMutators(3)[1] ~= oldRun:getMutators(3)[1]
        or newRun:getMutators(6)[1] ~= oldRun:getMutators(6)[1]
    H.isTrue(differs, "the reseeded run's boss mutator sequence must differ")
end

function T.continue_endless_leaves_the_completed_run_untouched()
    local oldRun = completedRun(2, 500)
    Context.setRun(oldRun)

    clickContinueEndless()

    H.isTrue(oldRun:isComplete(), "the finished run stays marked complete")
    H.isFalse(oldRun:isFailed())
    H.equal(oldRun:getTier(), 2, "the old run's tier must not be mutated")
end

-- The fallback path (no run, or a legacy plain-table run without Run methods)
-- must install a real Run, because roundState.enter calls
-- Context.run:getMutators(player.currentRound) and a plain table has no such
-- method. Legacy runs carry a .seed field; when absent the seed comes from
-- os.time(), which still differs from the completed run's seed.
local function clickFallback(legacyRun)
    Context.setRun(legacyRun)

    clickContinueEndless()

    local newRun = Context.run
    H.notEqual(newRun, legacyRun, "fallback must replace the plain table with a real Run")
    H.equal(type(newRun.getMutators), "function",
        "fallback run must expose the Run method roundState calls")
    H.equal(newRun:getTier(), 2, "fallback must escalate the tier by +1")
    H.equal(newRun:getRound(), 1, "fallback run must start fresh at round 1")
    H.notEqual(newRun.seed, 700, "fallback run must not reuse the completed run's seed")
    H.deepEqual(switchCalls, { "roundState" })
end

function T.continue_endless_fallback_with_legacy_table_creates_real_run()
    clickFallback({ tier = 1, seed = 700 })
end

function T.continue_endless_fallback_with_no_run_creates_real_run()
    clickFallback(nil)
end

-- In-memory stub so continueEndless's resetProgress() targets a known player
-- instead of the real save file, and records its call into `events` so the
-- reset-vs-switch ordering is observable (same convention as the other state
-- tests). roundState.enter reads player.currentRound, so the reset must land
-- before the switch or the next tier opens on the finished tier's last round.
local function stubPlayer()
    return {
        currentRound = 8,
        maxRoundReached = 8,
        keyboard = { upgrades = {} },
        resetProgress = function(self)
            events[#events + 1] = "resetProgress"
            self.currentRound = 1
            return self.currentRound
        end,
    }
end

-- The nextTier path must reset the player BEFORE switching to roundState, so
-- difficulty scaling and mutator selection read the rewound round 1.
function T.continue_endless_resets_player_before_switching()
    Context.setPlayer(stubPlayer())
    Context.setRun(completedRun(1, 100))

    clickContinueEndless()

    H.deepEqual(events, { "resetProgress", "roundState" },
        "resetProgress must run before switching to roundState")
end

-- (b) with a mock player, currentRound must be back at 1 after continueEndless.
function T.continue_endless_resets_current_round_to_one()
    Context.setPlayer(stubPlayer())
    Context.setRun(completedRun(1, 100))

    clickContinueEndless()

    H.equal(Context.player().currentRound, 1,
        "continueEndless must reset the player to round 1 for the next tier")
end

-- (c) the fresh Run is still created at the incremented tier.
function T.continue_endless_still_increments_the_tier_with_reset()
    Context.setPlayer(stubPlayer())
    Context.setRun(completedRun(2, 600))

    clickContinueEndless()

    H.equal(Context.run:getTier(), 3, "next tier must be the finished tier + 1")
end

-- (d) the new Run is installed on Context via setRun, not just created.
function T.continue_endless_installs_new_run_with_reset()
    Context.setPlayer(stubPlayer())
    local oldRun = completedRun(1, 100)
    Context.setRun(oldRun)

    clickContinueEndless()

    local newRun = Context.run
    H.notEqual(newRun, oldRun, "Context.run must be the freshly installed run")
    H.equal(newRun:getTier(), 2)
    H.equal(newRun:getRound(), 1)
    H.isFalse(newRun:isComplete())
end

-- (e) the state switch to roundState is unchanged by the reset.
function T.continue_endless_still_switches_to_round_state_with_reset()
    Context.setPlayer(stubPlayer())
    Context.setRun(completedRun(1, 100))

    clickContinueEndless()

    H.deepEqual(switchCalls, { "roundState" })
end

return T
