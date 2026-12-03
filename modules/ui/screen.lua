-- modules/ui/screen.lua
-- Virtual pixel canvas: the game is drawn at a fixed logical 640x360 and blitted
-- to the window at an integer scale with letterboxing, so pixel art stays crisp
-- at every resolution.
--
-- Migration note: this is OPT-IN per state. A state that has been converted to
-- logical coordinates sets `logical = true` on its module table; main.lua then
-- wraps its draw in Screen.push()/Screen.pop() and translates mouse coordinates.
-- States that have not been converted keep drawing at window resolution.

local Screen = {}

Screen.WIDTH = 640
Screen.HEIGHT = 360

local canvas = nil
local scale = 1
local offsetX, offsetY = 0, 0

-- True when running headless (no window, no graphics context).
local function graphicsAvailable()
    return love.graphics ~= nil and not _G.HEADLESS
end

function Screen.init()
    if not graphicsAvailable() then return false end

    love.graphics.setDefaultFilter("nearest", "nearest", 0)

    local ok, result = pcall(love.graphics.newCanvas, Screen.WIDTH, Screen.HEIGHT)
    if not ok then
        print("Screen: failed to create canvas: " .. tostring(result))
        return false
    end

    canvas = result
    canvas:setFilter("nearest", "nearest")
    Screen.resize(love.graphics.getWidth(), love.graphics.getHeight())
    return true
end

-- Recompute integer scale and letterbox offsets for a window size.
function Screen.resize(windowWidth, windowHeight)
    if not graphicsAvailable() then return end

    windowWidth = windowWidth or love.graphics.getWidth()
    windowHeight = windowHeight or love.graphics.getHeight()

    local fit = math.min(windowWidth / Screen.WIDTH, windowHeight / Screen.HEIGHT)
    scale = math.max(1, math.floor(fit))

    offsetX = math.floor((windowWidth - Screen.WIDTH * scale) / 2)
    offsetY = math.floor((windowHeight - Screen.HEIGHT * scale) / 2)
end

-- Begin drawing in logical space. Always pair with Screen.pop().
function Screen.push(clearColor)
    if not canvas then return false end

    love.graphics.setCanvas(canvas)
    if clearColor then
        love.graphics.clear(clearColor[1], clearColor[2], clearColor[3], clearColor[4] or 1)
    else
        love.graphics.clear(0, 0, 0, 1)
    end
    return true
end

-- Blit the logical canvas to the window, letterboxed.
function Screen.pop()
    if not canvas then return end

    love.graphics.setCanvas()
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(canvas, offsetX, offsetY, 0, scale, scale)
end

-- Window coordinates -> logical coordinates.
function Screen.toGame(x, y)
    if scale == 0 then return x, y end
    return (x - offsetX) / scale, (y - offsetY) / scale
end

-- Logical coordinates -> window coordinates.
function Screen.toWindow(x, y)
    return x * scale + offsetX, y * scale + offsetY
end

-- Apply saved video settings at startup. The settings screen (setFullscreen /
-- setVsync) and the F11 handler already do exactly this live; running the same
-- sequence once on boot makes a saved Fullscreen/VSync choice win over the
-- defaults in conf.lua. A windowed window needs no setFullscreen call, so only
-- an explicit true turns it fullscreen; vsync maps to the 1/0 the window wants.
function Screen.applyVideoConfig(fullscreen, vsync)
    if fullscreen == true then
        love.window.setFullscreen(true, "desktop")
        Screen.resize(love.graphics.getDimensions())
    end

    if vsync == false then
        love.window.setVSync(0)
    else
        love.window.setVSync(1)
    end
end

-- Toggle windowed/fullscreen (the F11 key). The window is the source of truth,
-- so this flips whatever it currently is. Returns the NEW state so callers can
-- keep the saved video.fullscreen setting in step with the window.
function Screen.toggleFullscreen()
    local full = not love.window.getFullscreen()
    love.window.setFullscreen(full, "desktop")
    Screen.resize(love.graphics.getDimensions())
    return full
end

function Screen.getWidth() return Screen.WIDTH end
function Screen.getHeight() return Screen.HEIGHT end
function Screen.getDimensions() return Screen.WIDTH, Screen.HEIGHT end
function Screen.getScale() return scale end
function Screen.getOffset() return offsetX, offsetY end
function Screen.isReady() return canvas ~= nil end

return Screen
