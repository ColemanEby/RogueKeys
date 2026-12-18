-- tests/test_f11_fullscreen.lua
-- F11 toggles the window, but until now it never touched the saved
-- video.fullscreen setting: the Settings row kept showing the pre-toggle value
-- and quit saved the stale one. These cases drive the real love.keypressed
-- global from main.lua against a stubbed love.window (the headless run has no
-- window) and assert the config lands on the NEW window state.
--
-- love.window and video.fullscreen are both saved on entry and restored before
-- the case returns -- also when an assertion fails -- so no stub leaks into the
-- suites that run after this one.

local H = require("tests/helpers")

local ConfigManager = require("engine/configManager")
local Screen = require("modules/ui/screen")

local T = {}

-- Replaces love.window with a stateful fullscreen stub (starts windowed) and
-- hands the body the call log plus an `isFull` reader. Returns after restoring
-- love.window and the stored video.fullscreen value.
local function withFullscreenStub(body)
    local savedWindow = love.window
    local savedFullscreen = ConfigManager:get("video.fullscreen", false)

    local isFull = false
    local calls = {}

    love.window = {
        getFullscreen = function() return isFull end,
        setFullscreen = function(v, mode)
            calls[#calls + 1] = { v, mode }
            isFull = v
            return true
        end,
    }

    local ok, err = pcall(body, calls, function() return isFull end)

    love.window = savedWindow
    ConfigManager:set("video.fullscreen", savedFullscreen)

    if not ok then error(err, 0) end
end

function T.f11Fullscreen_toggle_returns_new_state_and_records_desktop_calls()
    withFullscreenStub(function(calls)
        H.equal(Screen.toggleFullscreen(), true, "first toggle should enter fullscreen")
        H.deepEqual(calls, { { true, "desktop" } })

        H.equal(Screen.toggleFullscreen(), false, "second toggle should leave fullscreen")
        H.deepEqual(calls, { { true, "desktop" }, { false, "desktop" } })
    end)
end

function T.f11Fullscreen_keypressed_writes_the_new_state_to_config()
    withFullscreenStub(function(calls, isFull)
        ConfigManager:set("video.fullscreen", false)

        love.keypressed("f11")
        H.isTrue(isFull(), "F11 should put the window in fullscreen")
        H.equal(ConfigManager:get("video.fullscreen"), true,
            "the stored setting should follow the window into fullscreen")

        love.keypressed("f11")
        H.isFalse(isFull(), "F11 again should leave fullscreen")
        H.equal(ConfigManager:get("video.fullscreen"), false,
            "the stored setting should follow the window out of fullscreen")

        H.equal(#calls, 2, "exactly one setFullscreen per keypress")
    end)
end

function T.f11Fullscreen_the_window_decides_not_the_stored_value()
    withFullscreenStub(function(_, isFull)
        -- The state a restart leaves today: config says fullscreen, the window
        -- is windowed. F11 must key off the window, so it goes fullscreen (not
        -- "already on, do nothing") and then corrects the stale value on the
        -- second press.
        ConfigManager:set("video.fullscreen", true)

        love.keypressed("f11")
        H.isTrue(isFull(), "F11 from a windowed window must go fullscreen regardless of config")
        H.equal(ConfigManager:get("video.fullscreen"), true)

        love.keypressed("f11")
        H.isFalse(isFull())
        H.equal(ConfigManager:get("video.fullscreen"), false)
    end)
end

return T
