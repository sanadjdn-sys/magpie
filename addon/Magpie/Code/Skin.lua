-- Magpie's own look: flat dark panels, thin borders and one accent colour,
-- drawn with plain colour textures so no Blizzard window art is used.

local _, ns = ...

local Skin = {}
ns.Skin = Skin

Skin.colors = {
    panel = { 0.07, 0.08, 0.10, 0.97 },
    header = { 0.10, 0.12, 0.15, 1 },
    border = { 0.22, 0.25, 0.30, 1 },
    button = { 0.15, 0.17, 0.21, 1 },
    hover = { 0.22, 0.25, 0.31, 1 },
    accent = { 0.18, 0.72, 0.80, 1 },      -- the blue-green of a magpie's wing
    accentHover = { 0.26, 0.82, 0.90, 1 },
    text = { 0.90, 0.92, 0.95 },
    muted = { 0.55, 0.60, 0.67 },
    dark = { 0.04, 0.05, 0.06 },
}
local C = Skin.colors

local FONT = "Fonts\\ARIALN.TTF"

local function paint(texture, color)
    texture:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
end

-- A line of text in Magpie's font. `tone` is a key of Skin.colors.
function Skin.Text(parent, size, tone)
    local text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    -- If the font file is missing the game's own small font stays in place.
    pcall(text.SetFont, text, FONT, size or 12, "")
    local color = C[tone or "text"]
    text:SetTextColor(color[1], color[2], color[3])
    if text.SetShadowOffset then text:SetShadowOffset(1, -1) end
    return text
end

-- A one-pixel outline around a frame.
function Skin.Border(frame, color)
    color = color or C.border
    local function edge(a, b, width, height)
        local line = frame:CreateTexture(nil, "BORDER")
        paint(line, color)
        line:SetPoint(a, frame, a, 0, 0)
        line:SetPoint(b, frame, b, 0, 0)
        if width then line:SetWidth(width) else line:SetHeight(height) end
    end
    edge("TOPLEFT", "TOPRIGHT", nil, 1)
    edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
    edge("TOPLEFT", "BOTTOMLEFT", 1, nil)
    edge("TOPRIGHT", "BOTTOMRIGHT", 1, nil)
end

-- A flat button. SetPrimary(true) fills it with the accent colour, for the
-- one action that matters on a row; SetActive(true) marks the chosen tab.
function Skin.Button(parent, width, height)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, height or 20)
    local fill = button:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    Skin.Border(button)
    local label = Skin.Text(button, 12)
    label:SetPoint("CENTER", button, "CENTER", 0, 0)
    local mark = button:CreateTexture(nil, "ARTWORK")
    mark:SetHeight(2)
    mark:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 1, 1)
    mark:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
    paint(mark, C.accent)
    mark:Hide()

    local state = { primary = false, active = false, over = false }
    local function draw()
        local color = state.primary and (state.over and C.accentHover or C.accent)
            or (state.over and C.hover or C.button)
        paint(fill, color)
        local tone = state.primary and C.dark or C.text
        label:SetTextColor(tone[1], tone[2], tone[3])
        if state.active then mark:Show() else mark:Hide() end
    end
    button.SetText = function(_, value) label:SetText(value) end
    button.SetPrimary = function(_, on) state.primary = on and true or false; draw() end
    button.SetActive = function(_, on) state.active = on and true or false; draw() end
    button.IsPrimary = function() return state.primary end
    button:SetScript("OnEnter", function() state.over = true; draw() end)
    button:SetScript("OnLeave", function() state.over = false; draw() end)
    draw()
    return button
end

-- A movable window with a title strip and a close button. `onMoved` runs
-- after the player drags it.
function Skin.Window(width, height, titleText, onMoved)
    local window = CreateFrame("Frame", nil, UIParent)
    window:SetSize(width, height)
    window:SetMovable(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    if window.SetClampedToScreen then window:SetClampedToScreen(true) end
    -- A window that sits inside another one is not movable and ignores drags.
    window:SetScript("OnDragStart", function()
        if not window.IsMovable or window:IsMovable() then window:StartMoving() end
    end)
    window:SetScript("OnDragStop", function()
        window:StopMovingOrSizing()
        if onMoved and (not window.IsMovable or window:IsMovable()) then onMoved() end
    end)

    local fill = window:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    paint(fill, C.panel)
    local strip = window:CreateTexture(nil, "BORDER")
    strip:SetPoint("TOPLEFT", window, "TOPLEFT", 0, 0)
    strip:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, 0)
    strip:SetHeight(24)
    paint(strip, C.header)
    local line = window:CreateTexture(nil, "ARTWORK")
    line:SetPoint("TOPLEFT", window, "TOPLEFT", 0, -24)
    line:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, -24)
    line:SetHeight(2)
    paint(line, C.accent)
    Skin.Border(window)

    local icon = window:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\AddOns\\Magpie\\Media\\icon")
    icon:SetSize(22, 22)
    icon:SetPoint("TOPLEFT", window, "TOPLEFT", 6, -1)
    local title = Skin.Text(window, 14)
    title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
    title:SetText(titleText)

    local close = Skin.Button(window, 20, 18)
    close:SetPoint("TOPRIGHT", window, "TOPRIGHT", -3, -3)
    close:SetText("x")
    close:SetScript("OnClick", function() window:Hide() end)
    return window
end

-- A short glow along the edges of the screen. It only draws; it takes no
-- clicks and does nothing else.
local flash

local function buildFlash()
    local frame = CreateFrame("Frame", nil, UIParent)
    frame:SetAllPoints(UIParent)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    if frame.EnableMouse then frame:EnableMouse(false) end
    local accent = Skin.colors.accent
    for _, edge in ipairs({
        { "TOPLEFT", "TOPRIGHT", nil, 28 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 28 },
        { "TOPLEFT", "BOTTOMLEFT", 28, nil }, { "TOPRIGHT", "BOTTOMRIGHT", 28, nil },
    }) do
        local bar = frame:CreateTexture(nil, "OVERLAY")
        bar:SetColorTexture(accent[1], accent[2], accent[3], 1)
        bar:SetPoint(edge[1], frame, edge[1], 0, 0)
        bar:SetPoint(edge[2], frame, edge[2], 0, 0)
        if edge[3] then bar:SetWidth(edge[3]) else bar:SetHeight(edge[4]) end
    end
    frame:Hide()
    return frame
end

Skin.FLASH_SECONDS = 1.6

-- How bright the flash is `elapsed` seconds in: two pulses, then nothing.
function Skin.FlashAlpha(elapsed)
    if elapsed < 0 or elapsed >= Skin.FLASH_SECONDS then return 0 end
    local pulse = (elapsed % 0.8) / 0.8
    return 0.55 * (1 - pulse)
end

function Skin.Flash()
    local ok = pcall(function()
        flash = flash or buildFlash()
        local elapsed = 0
        flash:SetAlpha(Skin.FlashAlpha(0))
        flash:SetScript("OnUpdate", function(self, passed)
            elapsed = elapsed + (tonumber(passed) or 0)
            if elapsed >= Skin.FLASH_SECONDS then
                self:SetScript("OnUpdate", nil)
                self:Hide()
                return
            end
            self:SetAlpha(Skin.FlashAlpha(elapsed))
        end)
        flash:Show()
    end)
    return ok
end
