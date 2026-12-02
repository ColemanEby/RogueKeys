-- tests/test_textgen.lua
-- Regression coverage for the text generator: difficulty word-size bounds,
-- seeded determinism, round scaling and mutator handling.

local H = require("tests/helpers")
local TextGenerator = require("modules/typing/textGenerator")

local T = {}

local function wordLength(text, boundary)
    return boundary.endIndex - boundary.startIndex + 1
end

function T.difficulty_word_sizes_are_respected()
    local bounds = {
        easy = { min = 2, max = 6 },
        medium = { min = 3, max = 8 },
        hard = { min = 4, max = 12 },
    }

    for difficulty, bound in pairs(bounds) do
        for seed = 1, 5 do
            local text, meta = TextGenerator:getRandomText(difficulty, { seed = seed })
            H.isTrue(#meta.wordBoundaries > 0, "no words generated for " .. difficulty)
            for _, boundary in ipairs(meta.wordBoundaries) do
                local len = wordLength(text, boundary)
                H.isTrue(len >= bound.min and len <= bound.max,
                    difficulty .. " word out of bounds: " ..
                    text:sub(boundary.startIndex, boundary.endIndex) .. " (len " .. len .. ")")
            end
        end
    end
end

function T.sentence_length_matches_difficulty()
    local _, easyMeta = TextGenerator:getRandomText("easy", { seed = 1 })
    H.equal(#easyMeta.wordBoundaries, 8)

    local _, mediumMeta = TextGenerator:getRandomText("medium", { seed = 1 })
    H.equal(#mediumMeta.wordBoundaries, 12)

    local _, hardMeta = TextGenerator:getRandomText("hard", { seed = 1 })
    H.equal(#hardMeta.wordBoundaries, 16)
end

function T.same_seed_is_deterministic()
    local textA = TextGenerator:getRandomText("medium", { seed = 12345 })
    local textB = TextGenerator:getRandomText("medium", { seed = 12345 })
    H.equal(textA, textB)
end

function T.different_seeds_generally_differ()
    local textA = TextGenerator:getRandomText("medium", { seed = 1 })
    local textB = TextGenerator:getRandomText("medium", { seed = 2 })
    H.notEqual(textA, textB)
end

function T.seeded_generation_does_not_perturb_global_rng()
    love.math.setRandomSeed(999)
    local before = love.math.random(1, 1000000)

    love.math.setRandomSeed(999)
    TextGenerator:getRandomText("medium", { seed = 42 })
    local after = love.math.random(1, 1000000)

    H.equal(before, after, "seeded call must not touch the global RNG stream")
end

function T.higher_rounds_produce_longer_text()
    local _, round1 = TextGenerator:getRandomText("medium", { seed = 1, round = 1 })
    local _, round10 = TextGenerator:getRandomText("medium", { seed = 1, round = 10 })

    H.isTrue(#round10.wordBoundaries > #round1.wordBoundaries,
        "round 10 should generate more words than round 1")
end

function T.timed_burst_is_shorter_than_default()
    local _, normal = TextGenerator:getRandomText("medium", { seed = 1, round = 5 })
    local _, burst = TextGenerator:getRandomText("medium", { seed = 1, round = 5, mutators = { "timed_burst" } })

    H.isTrue(#burst.wordBoundaries < #normal.wordBoundaries,
        "timed_burst should generate fewer words")
end

function T.decaying_text_boundaries_land_on_words()
    local text, meta = TextGenerator:getRandomText("medium", { seed = 7, mutators = { "decaying_text" } })

    H.isTrue(meta.mutators.decaying_text, "mutator should be recorded in meta")
    H.isTrue(#meta.wordBoundaries > 0)

    for _, boundary in ipairs(meta.wordBoundaries) do
        local word = text:sub(boundary.startIndex, boundary.endIndex)
        H.isTrue(word:match("^[%a']+$") ~= nil, "boundary did not land on a clean word: " .. H.format(word))
    end

    -- No awkward trailing punctuation for the fade effect to trip over.
    local lastChar = text:sub(-1, -1)
    H.isTrue(lastChar:match("[%a']") ~= nil, "decaying_text should not end with punctuation")
end

function T.no_backspace_is_ignored_gracefully()
    H.succeeds(function()
        return TextGenerator:getRandomText("medium", { seed = 1, mutators = { "no_backspace" } })
    end)
end

function T.unknown_mutator_is_ignored_not_raised()
    local text, meta
    H.succeeds(function()
        text, meta = TextGenerator:getRandomText("medium", { seed = 1, mutators = { "totally_made_up_mutator" } })
    end)
    H.isTrue(type(text) == "string" and #text > 0)
    H.isTrue(meta.mutators.totally_made_up_mutator, "unrecognized id should still be recorded, just inert")
end

function T.generation_works_when_word_list_fails_to_load()
    local originalGetInfo = love.filesystem.getInfo
    love.filesystem.getInfo = function(path, ...)
        if path == "data/words.txt" then return nil end
        return originalGetInfo(path, ...)
    end

    TextGenerator:reset()
    local ok = H.succeeds(function() return TextGenerator:loadResources() end)
    H.isTrue(ok, "loadResources should succeed via the fallback word list")

    local text = TextGenerator:getRandomText("medium")
    H.isTrue(type(text) == "string" and #text > 0)

    -- Restore real filesystem access and reload the real corpus so later
    -- tests (in this file or others) don't inherit the tiny fallback list.
    love.filesystem.getInfo = originalGetInfo
    TextGenerator:reset()
    TextGenerator:loadResources()
end

function T.no_double_spaces_or_stray_whitespace()
    for _, difficulty in ipairs({ "easy", "medium", "hard" }) do
        for seed = 1, 5 do
            local text = TextGenerator:getRandomText(difficulty, { seed = seed })
            H.isFalse(text:find("  ", 1, true), "double space in: " .. H.format(text))
            H.equal(text, text:match("^%s*(.-)%s*$"), "leading/trailing whitespace in: " .. H.format(text))
        end
    end
end

-- loadParagraphs reads data/paragraphs.txt via love.filesystem. The repo ships
-- no such file, so each case stages a known one in the isolated save dir and
-- removes it afterwards. createDirectory guarantees the parent exists in the
-- save dir even though a source-side data/ dir makes FileManager skip creating
-- it there (getInfo finds the source copy first).
local PARAGRAPHS_PATH = "data/paragraphs.txt"

local function withParagraphs(content, body)
    love.filesystem.createDirectory("data")
    love.filesystem.remove(PARAGRAPHS_PATH)
    TextGenerator:reset()

    H.isTrue(love.filesystem.write(PARAGRAPHS_PATH, content),
        "could not stage " .. PARAGRAPHS_PATH .. " for the test")

    local ok, err = pcall(function()
        TextGenerator:loadParagraphs()
        body()
    end)

    love.filesystem.remove(PARAGRAPHS_PATH)
    TextGenerator:reset()

    if not ok then error(err, 0) end
end

function T.load_paragraphs_captures_final_paragraph_without_trailing_blank_line()
    withParagraphs("para one\n\npara two\n\npara three", function()
        H.equal(#TextGenerator.paragraphs, 3,
            "final paragraph with no trailing blank line must not be dropped")
        H.equal(TextGenerator.paragraphs[3], "para three")
    end)
end

function T.load_paragraphs_single_paragraph_without_trailing_blank_line()
    withParagraphs("solo paragraph", function()
        H.equal(#TextGenerator.paragraphs, 1)
        H.equal(TextGenerator.paragraphs[1], "solo paragraph")
    end)
end

function T.load_paragraphs_two_paragraphs_last_without_trailing_blank_line()
    withParagraphs("first para\n\nsecond para", function()
        H.equal(#TextGenerator.paragraphs, 2)
        H.equal(TextGenerator.paragraphs[2], "second para")
    end)
end

function T.load_paragraphs_with_trailing_blank_line_not_duplicated()
    withParagraphs("one\n\ntwo\n\n", function()
        H.equal(#TextGenerator.paragraphs, 2,
            "trailing blank line must not add a phantom paragraph")
        H.equal(TextGenerator.paragraphs[2], "two")
    end)
end

function T.load_paragraphs_only_blank_lines_yields_none()
    withParagraphs("\n\n\n\n", function()
        H.equal(#TextGenerator.paragraphs, 0)
    end)
end

-- getLongText must honor opts.seed on the loaded-paragraph selection path, not
-- just the generateParagraph fallback. Stage several distinct paragraphs and
-- force loaded so getLongText does not reload (and duplicate) them.
local MANY_PARAGRAPHS =
    "alpha paragraph\n\nbravo paragraph\n\ncharlie paragraph\n\ndelta paragraph\n\necho paragraph\n\nfoxtrot paragraph"

function T.getLongText_hard_seed_is_deterministic_across_loaded_paragraphs()
    withParagraphs(MANY_PARAGRAPHS, function()
        TextGenerator.loaded = true
        local a = TextGenerator:getLongText("hard", 3, { seed = 42 })
        local b = TextGenerator:getLongText("hard", 3, { seed = 42 })
        H.equal(a, b, "seed=42 must select the same loaded paragraph twice")
    end)
end

function T.getLongText_hard_different_seeds_differ_on_loaded_paragraphs()
    withParagraphs(MANY_PARAGRAPHS, function()
        TextGenerator.loaded = true
        local a = TextGenerator:getLongText("hard", 3, { seed = 99 })
        local b = TextGenerator:getLongText("hard", 3, { seed = 100 })
        H.notEqual(a, b, "seeds 99 and 100 should select different paragraphs")
    end)
end

function T.getLongText_hard_nil_seed_still_works_with_loaded_paragraphs()
    withParagraphs(MANY_PARAGRAPHS, function()
        TextGenerator.loaded = true
        local ok, text = pcall(function()
            return TextGenerator:getLongText("hard", 3, { seed = nil })
        end)
        H.isTrue(ok, "nil-seed getLongText must not error on the loaded path")
        H.isTrue(type(text) == "string" and #text > 0,
            "nil-seed getLongText must still return a paragraph string")
    end)
end

function T.getLongText_hard_seed_is_deterministic_when_generating()
    TextGenerator:reset()
    H.equal(#TextGenerator.paragraphs, 0, "expected no loaded paragraphs")
    local a = TextGenerator:getLongText("hard", 3, { seed = 42 })
    local b = TextGenerator:getLongText("hard", 3, { seed = 42 })
    H.equal(a, b, "empty-paragraph fall-through must be seed-deterministic")
end

function T.getLongText_loaded_paragraph_seed_does_not_perturb_global_rng()
    withParagraphs(MANY_PARAGRAPHS, function()
        TextGenerator.loaded = true

        love.math.setRandomSeed(999)
        local before = love.math.random(1, 1000000)

        love.math.setRandomSeed(999)
        TextGenerator:getLongText("hard", 3, { seed = 42 })
        local after = love.math.random(1, 1000000)

        H.equal(before, after, "seeded loaded-paragraph selection must not touch global RNG")
    end)
end

return T
