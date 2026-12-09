-- Magpie's own look: flat dark panels, thin borders and one accent colour,
-- drawn with plain colour textures so no Blizzard window art is used.

local _, ns = ...

local Skin = {}
ns.Skin = Skin

Skin.colors = {
    panel = { 0.071, 0.086, 0.110, 1 },
    header = { 0.086, 0.106, 0.137, 1 },    -- the title strip
    strip = { 0.078, 0.098, 0.125, 1 },     -- the tab strip
    sunk = { 0.059, 0.075, 0.094, 1 },      -- column headings, status bar, text boxes
    border = { 0.184, 0.224, 0.278, 1 },
    line = { 0.141, 0.173, 0.220, 1 },      -- hairlines between parts of a window
    button = { 0.090, 0.110, 0.141, 1 },
    hover = { 0.133, 0.161, 0.204, 1 },
    accent = { 0.18, 0.72, 0.80, 1 },       -- the blue-green of a magpie's wing
    accentHover = { 0.36, 0.85, 0.91, 1 },
    violet = { 0.435, 0.490, 1.0, 1 },      -- where the wing's sheen turns
    gold = { 0.949, 0.757, 0.306, 1 },
    goldHover = { 1.0, 0.84, 0.45, 1 },
    good = { 0.290, 0.871, 0.502, 1 },
    warn = { 1.0, 0.690, 0.251, 1 },
    bad = { 1.0, 0.420, 0.420, 1 },
    text = { 0.906, 0.922, 0.945 },
    muted = { 0.541, 0.584, 0.651 },
    faint = { 0.353, 0.396, 0.459 },
    dark = { 0.04, 0.05, 0.06 },
}
local C = Skin.colors

-- Heights every Magpie window shares.
Skin.TITLE = 30

local FONT = "Fonts\\ARIALN.TTF"

local function paint(texture, color, alpha)
    texture:SetColorTexture(color[1], color[2], color[3], alpha or color[4] or 1)
end
Skin.Paint = paint

-- A flat block of one colour. `tone` is a key of Skin.colors.
function Skin.Fill(frame, tone, layer, alpha)
    local texture = frame:CreateTexture(nil, layer or "BACKGROUND")
    paint(texture, C[tone] or tone, alpha)
    return texture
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

local COIN_INK = { g = "|cfff2c14e", s = "|cffc5ccd6", c = "|cffcf8f5f" }

-- Colours the g, s and c of a plain money text gold, silver and copper.
-- Text that already carries a colour is left as it is.
function Skin.Coins(text)
    if type(text) ~= "string" or text:find("|c", 1, true) then return text end
    -- One pass, so the colour codes put in are never read as coins.
    local coloured = text:gsub("(%d)([gsc])", function(digit, coin)
        return digit .. COIN_INK[coin] .. coin .. "|r"
    end)
    return coloured
end

-- A one-pixel outline around a frame. Returns its four lines, so they can
-- be painted another colour later.
function Skin.Border(frame, color)
    color = color or C.border
    local lines = {}
    local function edge(a, b, width, height)
        local line = frame:CreateTexture(nil, "BORDER")
        paint(line, color)
        line:SetPoint(a, frame, a, 0, 0)
        line:SetPoint(b, frame, b, 0, 0)
        if width then line:SetWidth(width) else line:SetHeight(height) end
        lines[#lines + 1] = line
    end
    edge("TOPLEFT", "TOPRIGHT", nil, 1)
    edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
    edge("TOPLEFT", "BOTTOMLEFT", 1, nil)
    edge("TOPRIGHT", "BOTTOMRIGHT", 1, nil)
    return lines
end

-- A hairline across a frame, `y` pixels below its top edge.
function Skin.Rule(frame, y, tone)
    local line = Skin.Fill(frame, tone or "line", "BORDER")
    line:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, y)
    line:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, y)
    line:SetHeight(1)
    return line
end

-- How a button is drawn in each style: fill, fill under the mouse, text
-- and outline.
local STYLES = {
    normal = { "button", "hover", "text", "border" },
    primary = { "accent", "accentHover", "dark", "accent" },   -- the step that buys
    gold = { "gold", "goldHover", "dark", "gold" },            -- the step that spends for good
    danger = { "button", "hover", "bad", "bad" },              -- cancel an undercut auction
    quiet = { "panel", "hover", "muted", "line" },
}
Skin.Styles = STYLES

-- A flat button. SetStyle picks one of the styles above; SetPrimary(true)
-- is the accent one, for the action that matters on a row; SetActive(true)
-- marks a chosen option with a line along the bottom.
function Skin.Button(parent, width, height)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, height or 20)
    local fill = button:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    local outline = Skin.Border(button)
    local label = Skin.Text(button, 12)
    label:SetPoint("CENTER", button, "CENTER", 0, 0)
    local mark = button:CreateTexture(nil, "ARTWORK")
    mark:SetHeight(2)
    mark:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 1, 1)
    mark:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
    paint(mark, C.accent)
    mark:Hide()

    local state = { style = "normal", active = false, over = false }
    local function draw()
        local style = STYLES[state.style] or STYLES.normal
        paint(fill, C[state.over and style[2] or style[1]])
        local tone = C[style[3]]
        if state.active and state.style == "normal" then tone = C.accentHover end
        label:SetTextColor(tone[1], tone[2], tone[3])
        for _, line in ipairs(outline) do paint(line, C[style[4]]) end
        if state.active then mark:Show() else mark:Hide() end
    end
    button.SetText = function(_, value) label:SetText(value) end
    button.SetStyle = function(_, style)
        state.style = STYLES[style] and style or "normal"
        draw()
    end
    button.Style = function() return state.style end
    button.SetPrimary = function(_, on) state.style = on and "primary" or "normal"; draw() end
    button.SetActive = function(_, on) state.active = on and true or false; draw() end
    button.IsPrimary = function() return state.style == "primary" end
    button.IsActive = function() return state.active end
    button:SetScript("OnEnter", function() state.over = true; draw() end)
    button:SetScript("OnLeave", function() state.over = false; draw() end)
    draw()
    return button
end

-- A tab along the top of a window: its name, a count beside it, and a line
-- under the one that is open. SetCount("3") shows a count, SetCount(nil)
-- hides it; `tone` colours it ("bad" for something that needs a look).
function Skin.Tab(parent, text, width, height)
    local tab = CreateFrame("Button", nil, parent)
    tab:SetSize(width, height or 30)
    local glow = Skin.Fill(tab, "accent", "BACKGROUND", 0.10)
    glow:SetAllPoints()
    local over = Skin.Fill(tab, "hover", "BACKGROUND", 0.6)
    over:SetAllPoints()
    over:Hide()
    local mark = Skin.Fill(tab, "accent", "ARTWORK")
    mark:SetHeight(2)
    mark:SetPoint("BOTTOMLEFT", tab, "BOTTOMLEFT", 0, 0)
    mark:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", 0, 0)
    local label = Skin.Text(tab, 13, "muted")
    label:SetPoint("LEFT", tab, "LEFT", 12, 0)
    label:SetText(text)
    local count = Skin.Text(tab, 11, "muted")
    count:SetPoint("LEFT", label, "RIGHT", 10, 0)
    -- The pill behind the count hugs whatever the count says.
    local pill = tab:CreateTexture(nil, "BORDER")
    pill:SetPoint("TOPLEFT", count, "TOPLEFT", -5, 3)
    pill:SetPoint("BOTTOMRIGHT", count, "BOTTOMRIGHT", 5, -3)

    local state = { active = false, count = nil, tone = nil }
    local function draw()
        local tone = state.active and C.text or C.muted
        label:SetTextColor(tone[1], tone[2], tone[3])
        if state.active then glow:Show(); mark:Show() else glow:Hide(); mark:Hide() end
        if state.count then
            local ink = C[state.tone] or (state.active and C.accentHover or C.muted)
            count:SetText(state.count)
            count:SetTextColor(ink[1], ink[2], ink[3])
            paint(pill, C[state.tone] or (state.active and C.accent or C.muted), 0.18)
            count:Show()
            pill:Show()
        else
            count:SetText("")
            count:Hide()
            pill:Hide()
        end
        -- As wide as its words, where the game can measure them.
        local words = label.GetStringWidth and label:GetStringWidth()
        if type(words) == "number" and words > 0 then
            local extra = 0
            if state.count then
                local digits = count.GetStringWidth and count:GetStringWidth()
                extra = 20 + (type(digits) == "number" and digits or 10)
            end
            tab:SetWidth(24 + words + extra)
        end
    end
    tab.SetActive = function(_, on) state.active = on and true or false; draw() end
    tab.IsActive = function() return state.active end
    tab.SetCount = function(_, value, tone)
        state.count = value and tostring(value) or nil
        state.tone = tone
        draw()
    end
    tab.Count = function() return state.count, state.tone end
    tab:SetScript("OnEnter", function() if not state.active then over:Show() end end)
    tab:SetScript("OnLeave", function() over:Hide() end)
    draw()
    return tab
end

-- An on/off switch: a short track with a knob that sits right and turns
-- teal when on. `onClick` runs after a click; SetOn(bool) draws its state.
function Skin.Switch(parent, onClick)
    local switch = CreateFrame("Button", nil, parent)
    switch:SetSize(30, 16)
    local track = switch:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    local knob = switch:CreateTexture(nil, "ARTWORK")
    knob:SetSize(12, 12)
    local on = false
    local function draw()
        knob:ClearAllPoints()
        if on then
            paint(track, C.accent, 0.35)
            paint(knob, C.accentHover)
            knob:SetPoint("RIGHT", switch, "RIGHT", -2, 0)
        else
            paint(track, C.border)
            paint(knob, C.muted)
            knob:SetPoint("LEFT", switch, "LEFT", 2, 0)
        end
    end
    switch.SetOn = function(_, value) on = value and true or false; draw() end
    switch.IsOn = function() return on end
    switch:SetScript("OnClick", function() if onClick then onClick() end end)
    draw()
    return switch
end

-- Gives a text box Magpie's look: a sunk fill and a thin outline.
function Skin.Box(box)
    local fill = box:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    paint(fill, C.dark)
    Skin.Border(box)
    return box
end

-- A movable window with a title strip, a line of the wing's two colours
-- under it and a close button. `onMoved` runs after the player drags it.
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

    -- The body and the title strip are filled apart, so the strip can stop
    -- short of the window's top left corner (see SetNotch below).
    local fill = window:CreateTexture(nil, "BACKGROUND")
    fill:SetPoint("TOPLEFT", window, "TOPLEFT", 0, -Skin.TITLE)
    fill:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", 0, 0)
    paint(fill, C.panel)
    local strip = window:CreateTexture(nil, "BORDER")
    strip:SetPoint("TOPLEFT", window, "TOPLEFT", 0, 0)
    strip:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, 0)
    strip:SetHeight(Skin.TITLE)
    paint(strip, C.header)
    local line = window:CreateTexture(nil, "ARTWORK")
    line:SetPoint("TOPLEFT", window, "TOPLEFT", 0, -Skin.TITLE)
    line:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, -Skin.TITLE)
    line:SetHeight(2)
    paint(line, C.accent)
    -- Teal running into violet, where this client can shade a texture. If
    -- it cannot, the line stays teal.
    if CreateColor and line.SetGradient then
        local ok = pcall(function()
            line:SetColorTexture(1, 1, 1, 1)
            line:SetGradient("HORIZONTAL", CreateColor(C.accent[1], C.accent[2], C.accent[3], 1),
                CreateColor(C.violet[1], C.violet[2], C.violet[3], 1))
        end)
        if not ok then paint(line, C.accent) end
    end
    local outline = Skin.Border(window) -- top, bottom, left, right
    local step = window:CreateTexture(nil, "BORDER")
    paint(step, C.border)
    step:SetWidth(1)
    step:Hide()

    local icon = window:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\AddOns\\Magpie\\Media\\icon")
    icon:SetSize(22, 22)
    icon:SetPoint("TOPLEFT", window, "TOPLEFT", 8, -4)
    local title = Skin.Text(window, 14)
    title:SetPoint("LEFT", icon, "RIGHT", 7, 0)
    title:SetText(titleText)
    window.title = title

    local close = Skin.Button(window, 22, 20)
    close:SetPoint("TOPRIGHT", window, "TOPRIGHT", -5, -5)
    close:SetText("x")
    close:SetScript("OnClick", function() window:Hide() end)
    window.close = close

    -- Leaves the top left corner of the window empty, `width` pixels wide
    -- and as tall as the title strip, with nothing drawn there. Inside the
    -- auction house this keeps Magpie clear of the round portrait that
    -- hangs over that corner. SetNotch(0) fills the corner in again.
    local notch = 0
    window.SetNotch = function(_, width)
        notch = math.max(0, math.floor(tonumber(width) or 0))
        strip:ClearAllPoints()
        strip:SetPoint("TOPLEFT", window, "TOPLEFT", notch, 0)
        strip:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, 0)
        strip:SetHeight(Skin.TITLE)
        outline[1]:ClearAllPoints()
        outline[1]:SetPoint("TOPLEFT", window, "TOPLEFT", notch, 0)
        outline[1]:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, 0)
        outline[1]:SetHeight(1)
        outline[3]:ClearAllPoints()
        outline[3]:SetPoint("TOPLEFT", window, "TOPLEFT", 0, notch > 0 and -Skin.TITLE or 0)
        outline[3]:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", 0, 0)
        outline[3]:SetWidth(1)
        step:ClearAllPoints()
        step:SetPoint("TOPLEFT", window, "TOPLEFT", notch, 0)
        step:SetHeight(Skin.TITLE)
        if notch > 0 then step:Show() else step:Hide() end
        icon:ClearAllPoints()
        icon:SetPoint("TOPLEFT", window, "TOPLEFT", 8 + notch, -4)
        return notch
    end
    window.Notch = function() return notch end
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
