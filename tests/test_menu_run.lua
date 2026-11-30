-- tests/test_menu_run.lua
-- Regression: the menu "Start Run" action switched to roundState without ever
-- creating a Run, so Context.run stayed nil and roundState.enter's
-- `if Context.run then` guard silently skipped all mutator wiring. Every boss
-- round ran unmutated and the tier score-gate scaling never activated.
--
-- These cases fire the real "Start Run" action through the public keypressed
-- path and assert it leaves a well-shaped Run on Context. StateManager.switch
-- is stubbed so the action is observed without a graphics context or a live
-- state transition (safeSwitch wraps it in pcall regardless).

local H = require("tests/helpers")
local StateManager = require("engine/stateManager")
local Context = require("modules/game/context")
local MenuState = require("states/menuState")
local Run = require("modules/game/run")

local T = {}

local LEGAL_MUTATORS = { no_backspace = true, decaying_text = true, timed_burst = true }

local originalSwitch
local switchCalls, switchName

local function resetRecorder()
    switchCalls = 0
    switchName = nil
end

-- In-memory player stub so startRun's resetProgress() does not touch the real
-- save file (same convention as tests/test_gameover_retry.lua).
local function stubPlayer(round)
    return {
        currentRound = round or 1,
        resetProgress = function(self)
            self.currentRound = 1
            return self.currentRound
        end,
    }
end

-- Drive the real action: enter() resets the selection to item 1 ("Start Run"),
-- then confirm fires menuItems[1].action() exactly as a player click would.
local function fireStartRun()
    resetRecorder()
    Context.clearRun()
    MenuState.enter()
    MenuState.keypressed("return")
end

function T.setup()
    originalSwitch = StateManager.switch
    resetRecorder()
    Context.setPlayer(stubPlayer(1))

    StateManager.switch = function(name)
        switchCalls = switchCalls + 1
        switchName = name
    end
end

function T.teardown()
    StateManager.switch = originalSwitch
    Context.clearRun()
    Context.setPlayer(nil)
end

function T.start_run_leaves_a_run_object_on_context()
    fireStartRun()

    H.isType(Context.run, "table", "Context.run must be a Run table after Start Run")
    H.equal(getmetatable(Context.run), Run, "Context.run must be a Run instance")
    H.equal(switchName, "roundState", "Start Run must still switch to roundState")
    H.equal(switchCalls, 1, "Start Run must switch exactly once")
end

function T.a_new_run_is_at_round_one_tier_one()
    fireStartRun()

    local run = Context.run
    H.isType(run.getRound, "function")
    H.isType(run.getTier, "function")
    H.isType(run.getTotalRounds, "function")

    H.equal(run:getRound(), 1, "a fresh run starts on round 1")
    H.equal(run:getTier(), 1, "a fresh run starts at tier 1")
    H.equal(run:getTotalRounds(), 8, "a standard run is 8 rounds")
end

function T.a_new_run_is_neither_complete_nor_failed()
    fireStartRun()

    local run = Context.run
    H.isFalse(run:isComplete(), "a fresh run must not be complete")
    H.isFalse(run:isFailed(), "a fresh run must not be failed")
end

function T.boss_round_three_reaches_the_trainer_with_one_mutator()
    fireStartRun()

    local run = Context.run

    local boss = run:getMutators(3)
    H.isType(boss, "table")
    H.equal(#boss, 1, "boss round 3 must carry exactly one mutator")
    H.isTrue(LEGAL_MUTATORS[boss[1]], "unexpected mutator id: " .. tostring(boss[1]))

    -- Round 1 is a normal round: no mutators. Round 6 is the next boss round.
    H.equal(#run:getMutators(1), 0, "round 1 must have no mutators")
    H.equal(#run:getMutators(6), 1, "boss round 6 must carry exactly one mutator")
    H.isTrue(LEGAL_MUTATORS[run:getMutators(6)[1]],
        "unexpected mutator id on round 6: " .. tostring(run:getMutators(6)[1]))
end

-- Neighbor: a second "Start Run" after a game over must produce a fresh,
-- independent Run rather than reusing the dead one.
function T.starting_again_produces_a_fresh_independent_run()
    fireStartRun()
    local first = Context.run
    first.round = 5
    first.failed = true

    fireStartRun()
    local second = Context.run

    H.notEqual(second, first, "a second Start Run must build a new Run instance")
    H.equal(second:getRound(), 1, "the new run must restart at round 1")
    H.isFalse(second:isFailed(), "the new run must not inherit the failed flag")
    H.equal(first:getRound(), 5, "the old run must be untouched by the new one")
end

-- T5: Start Run must reset the player's round before building a fresh Run,
-- otherwise a run started from the menu (e.g. after an Escape back to
-- menuState) inherits a stale player.currentRound and roundState.enter reads
-- the wrong difficulty/display for "round 1".

-- (1) A player parked at round 5 has its progress cleared before the new run.
function T.start_run_resets_a_stale_player_round()
    Context.setPlayer(stubPlayer(5))
    fireStartRun()

    H.equal(Context.player().currentRound, 1,
        "Start Run must call resetProgress so a fresh run starts at round 1")
end

-- (2) A player that is already fresh (round 1) is a no-op, not an error.
function T.start_run_with_an_already_fresh_player_does_not_break()
    Context.setPlayer(stubPlayer(1))

    H.succeeds(fireStartRun, "Start Run must tolerate an already-fresh player")
    H.equal(Context.player().currentRound, 1,
        "an already-fresh player stays at round 1")
end

-- (3) A missing player (Context.player() returns nil) must not crash: the
-- resetProgress call is wrapped in pcall so the menu still switches.
function T.start_run_with_a_nil_player_does_not_crash()
    local originalPlayer = Context.player
    Context.player = function() return nil end

    local ok, err = pcall(fireStartRun)
    Context.player = originalPlayer

    H.isTrue(ok, "Start Run must not crash when the player is missing: " .. tostring(err))
    H.equal(getmetatable(Context.run), Run, "a Run is still built with no player")
    H.equal(switchName, "roundState", "the menu still switches to roundState")
end

-- (4) The reset addition must not regress the original contract: a well-shaped
-- Run is created and the state switch still happens exactly once.
function T.start_run_still_creates_a_run_and_switches()
    Context.setPlayer(stubPlayer(4))
    fireStartRun()

    H.isType(Context.run, "table", "Start Run must still build a Run table")
    H.equal(getmetatable(Context.run), Run, "Context.run must be a Run instance")
    H.equal(Context.run:getRound(), 1, "the new run starts at round 1")
    H.equal(Context.run:getTier(), 1, "the new run starts at tier 1")
    H.equal(switchName, "roundState", "Start Run must still switch to roundState")
    H.equal(switchCalls, 1, "Start Run must switch exactly once")
end

return T
