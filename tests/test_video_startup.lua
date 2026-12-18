-- tests/test_video_startup.lua
-- Screen.applyVideoConfig is what makes a saved Fullscreen/VSync choice win at
-- launch instead of conf.lua's hardcoded windowed/vsync-on defaults. The
-- headless test run has no usable window, so each case swaps love.window for a
-- stub that records every call in order, asserts the exact recorded sequence,
-- and restores love.window even when the assertion fails.

local H = require("tests/helpers")
local Screen = require("modules/ui/screen")

local T = {}

local function recordingWindow(calls)
    return {
        setFullscreen = function(v, mode)
            calls[#calls + 1] = { "setFullscreen", v, mode }
            return true
        end,
        setVSync = function(v)
            calls[#calls + 1] = { "setVSync", v }
        end,
    }
end

-- Runs applyVideoConfig against a fresh recording window and returns the
-- ordered call list. love.window is restored before this returns (also when the
-- body raises), so a failing case never leaks the stub into the next one.
local function applyAndRecord(fullscreen, vsync)
    local savedWindow = love.window
    local calls = {}
    love.window = recordingWindow(calls)

    local ok, err = pcall(function()
        Screen.applyVideoConfig(fullscreen, vsync)
    end)

    love.window = savedWindow
    if not ok then error(err, 0) end
    return calls
end

function T.videoStartup_fullscreen_on_applies_desktop_fullscreen_then_vsync_on()
    local calls = applyAndRecord(true, true)
    H.deepEqual(calls, {
        { "setFullscreen", true, "desktop" },
        { "setVSync", 1 },
    })
end

function T.videoStartup_defaults_stay_windowed_with_vsync_on()
    local calls = applyAndRecord(false, true)
    H.deepEqual(calls, {
        { "setVSync", 1 },
    })
end

function T.videoStartup_vsync_off_disables_vsync_without_touching_fullscreen()
    local calls = applyAndRecord(false, false)
    H.deepEqual(calls, {
        { "setVSync", 0 },
    })
end

function T.videoStartup_fullscreen_on_and_vsync_off()
    local calls = applyAndRecord(true, false)
    H.deepEqual(calls, {
        { "setFullscreen", true, "desktop" },
        { "setVSync", 0 },
    })
end

return T
