-- The settings menu: one row per setting, each with its own buttons.

local _, ns = ...

local Settings = {}
ns.Settings = Settings

local WIDTH, LINE = 420, 20
local panel
local refreshers = {}

-- Extra sections other files add to the menu: { title, rows = function() ... end }.
Settings.sections = {}

local function label(parent, text, x, y, font)
    local made = ns.Skin.Text(parent, 12, font)
    made:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    made:SetText(text)
    return made
end

-- Flips an on/off setting and applies anything that depends on it.
function Settings.Flip(key)
    ns.settings[key] = not ns.settings[key]
    if key == "showMinimap" then ns.MinimapButton.Update() end
    Settings.Refresh()
    return ns.settings[key]
end

-- Moves a number setting one step. Returns the sentence describing it.
function Settings.Step(name, direction)
    local _, message = ns.StepOption(name, direction)
    Settings.Refresh()
    return message
end

-- Sets a number setting from text typed into its box. Returns whether it
-- was taken, and the sentence describing it.
function Settings.Type(name, text)
    local ok, message = ns.TypeOption(name, text)
    Settings.Refresh()
    return ok, message
end

local boxes = {}
Settings.boxes = boxes

-- Money settings get a gold box and a silver box, each with its coin. A
-- plain number in a box is that coin; something like "8g50" typed into
-- either is read as a whole amount.
local COINS = {
    gold = "Interface\\MoneyFrame\\UI-GoldIcon",
    silver = "Interface\\MoneyFrame\\UI-SilverIcon",
}

local function moneyParts(copper)
    copper = math.floor(tonumber(copper) or 0)
    return math.floor(copper / 10000), math.floor(copper % 10000 / 100)
end

-- Copper for what was typed into one part of a money setting.
function Settings.MoneyFromPart(part, text, current)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local gold, silver = moneyParts(current)
    if text == "" then text = "0" end
    if not text:match("^%d+$") then return ns.ParseMoney(text) end
    local number = tonumber(text)
    if part == "gold" then return number * 10000 + silver * 100 end
    return gold * 10000 + number * 100
end

-- A box showing a setting's value. Click it, type a new value and press Enter.
local function valueBox(parent, item, x, y, width, part)
    local box = CreateFrame("EditBox", nil, parent)
    box:SetSize(width or 118, LINE - 2)
    box:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    box:SetAutoFocus(false)
    pcall(box.SetFontObject, box, "GameFontHighlightSmall")
    if box.SetTextInsets then box:SetTextInsets(4, 4, 0, 0) end
    local fill = box:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(0.04, 0.05, 0.06, 1)
    ns.Skin.Border(box)
    local function show()
        if part then
            local gold, silver = moneyParts(ns.settings[item.key])
            box:SetText(tostring(part == "gold" and gold or silver))
        else
            box:SetText(item.show(ns.settings[item.key]))
        end
    end
    -- What was typed is kept when Enter is pressed and also when the box is
    -- simply left: clicking elsewhere or closing the menu must not lose it.
    local shown, dropped = nil, false
    local function keep()
        local text = box:GetText()
        if not dropped and type(text) == "string" and text ~= shown and (part or text ~= "") then
            local ok, message
            if part then
                local copper = Settings.MoneyFromPart(part, text, ns.settings[item.key])
                ok, message = ns.SetOption(item.name, copper and copper / 10000)
            else
                ok, message = ns.TypeOption(item.name, text)
            end
            if not ok and message then ns.Print(message) end
        end
        dropped = false
        Settings.Refresh()
    end
    box.Keep = keep
    box:SetScript("OnEnterPressed", function() box:ClearFocus() end)
    box:SetScript("OnEscapePressed", function()
        dropped = true
        box:ClearFocus()
    end)
    box:SetScript("OnEditFocusLost", keep)
    boxes[#boxes + 1] = box
    box:SetScript("OnEditFocusGained", function()
        shown = box:GetText()
        if box.HighlightText then box:HighlightText() end
    end)
    box:SetScript("OnEnter", function()
        if not GameTooltip then return end
        pcall(function()
            GameTooltip:SetOwner(box, "ANCHOR_RIGHT")
            GameTooltip:AddLine(item.label)
            GameTooltip:AddLine(item.help, 1, 1, 1, true)
            GameTooltip:AddLine("Click, type a value and press Enter.", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end)
    end)
    box:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    if part then
        box:SetJustifyH("RIGHT")
        local coin = parent:CreateTexture(nil, "ARTWORK")
        coin:SetSize(13, 13)
        coin:SetPoint("LEFT", box, "RIGHT", 3, 0)
        coin:SetTexture(COINS[part])
        box.coin = coin
    end
    return show
end

-- A slider for a setting, beside its box. Dragging it sets the value.
Settings.sliders = {}
local function valueSlider(parent, item, x, y, width)
    local slider = CreateFrame("Slider", nil, parent)
    slider:SetOrientation("HORIZONTAL")
    slider:SetSize(width, LINE - 6)
    slider:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 2)
    slider:SetMinMaxValues(item.low, item.high)
    slider:SetValueStep(item.step)
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
    local track = slider:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("LEFT", slider, "LEFT", 0, 0)
    track:SetPoint("RIGHT", slider, "RIGHT", 0, 0)
    track:SetHeight(4)
    track:SetColorTexture(0.12, 0.14, 0.17, 1)
    local thumb = slider:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(0.18, 0.72, 0.80, 1)
    thumb:SetSize(8, LINE - 6)
    slider:SetThumbTexture(thumb)
    local setting = false -- true while the menu itself is moving the slider
    slider:SetScript("OnValueChanged", function(_, value, byPlayer)
        -- Only the player dragging it changes the setting.
        if setting or byPlayer == false then return end
        local typed = math.floor((tonumber(value) or 0) / item.step + 0.5) * item.step
        typed = math.max(item.low, math.min(item.high, typed))
        if item.store(typed) ~= ns.settings[item.key] then
            ns.SetOption(item.name, typed)
            Settings.Refresh()
        end
    end)
    Settings.sliders[item.name] = slider
    return function()
        setting = true
        slider:SetValue(math.max(item.low, math.min(item.high, item.read(ns.settings[item.key]))))
        setting = false
    end
end

local function build()
    local rows = #ns.Options + #ns.Toggles + 2
    for _, section in ipairs(Settings.sections) do rows = rows + 1 + section.count() end
    panel = ns.Skin.Window(WIDTH, 70 + rows * LINE, "Magpie settings")
    panel:SetPoint("CENTER", UIParent, "CENTER", -200, 40)
    panel:SetFrameStrata("DIALOG")
    -- Closing the menu with a value still being typed keeps that value.
    panel:SetScript("OnHide", function()
        for _, box in ipairs(boxes) do
            if box.HasFocus and box:HasFocus() then box:ClearFocus() end
        end
    end)

    local y = -36
    for _, item in ipairs(ns.Options) do
        label(panel, item.label, 16, y - 4)
        if item.slider then
            -- A small box for the number, and a slider where the buttons would be.
            refreshers[#refreshers + 1] = valueBox(panel, item, 204, y - 1, 46)
            refreshers[#refreshers + 1] = valueSlider(panel, item, 258, y - 1, WIDTH - 258 - 18)
        else
            if item.money then
                -- Gold and silver in boxes of their own, each with its coin.
                refreshers[#refreshers + 1] = valueBox(panel, item, 204, y - 1, 58, "gold")
                refreshers[#refreshers + 1] = valueBox(panel, item, 284, y - 1, 30, "silver")
            else
                refreshers[#refreshers + 1] = valueBox(panel, item, 204, y - 1)
            end
            local less = ns.Skin.Button(panel, 26)
            less:SetPoint("TOPLEFT", panel, "TOPLEFT", WIDTH - 76, y)
            less:SetText("-")
            less:SetScript("OnClick", function() Settings.Step(item.name, -1) end)
            local more = ns.Skin.Button(panel, 26)
            more:SetPoint("TOPLEFT", panel, "TOPLEFT", WIDTH - 44, y)
            more:SetText("+")
            more:SetScript("OnClick", function() Settings.Step(item.name, 1) end)
        end
        y = y - LINE
    end

    local function toggleRow(text, isOn, flip)
        label(panel, text, 16, y - 4)
        local button = ns.Skin.Button(panel, 58)
        button:SetPoint("TOPLEFT", panel, "TOPLEFT", WIDTH - 76, y)
        button:SetScript("OnClick", function()
            flip()
            Settings.Refresh()
        end)
        refreshers[#refreshers + 1] = function()
            button:SetText(isOn() and "On" or "Off")
        end
        y = y - LINE
    end

    for _, item in ipairs(ns.Toggles) do
        toggleRow(item.label, function() return ns.settings[item.key] end,
            function() Settings.Flip(item.key) end)
    end

    for _, section in ipairs(Settings.sections) do
        label(panel, section.title, 16, y - 6, "accent")
        y = y - LINE
        section.rows(toggleRow)
    end

    y = y - 6
    local skip = ns.Skin.Button(panel, 170)
    skip:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, y)
    skip:SetScript("OnClick", function()
        ns.Scanner.ClearSkipped()
        Settings.Refresh()
    end)
    refreshers[#refreshers + 1] = function()
        skip:SetText(("Clear skip list (%d)"):format(ns.Scanner.SkippedCount()))
    end
    local reset = ns.Skin.Button(panel, 170)
    reset:SetPoint("TOPLEFT", panel, "TOPLEFT", WIDTH - 186, y)
    reset:SetText("Reset to defaults")
    reset:SetScript("OnClick", function()
        ns.ResetOptions()
        Settings.Refresh()
    end)
    y = y - LINE
    label(panel, "Changes apply to the next scan.", 16, y - 4, "muted")
end

function Settings.Refresh()
    if not panel then return end
    for _, refresh in ipairs(refreshers) do refresh() end
end

function Settings.IsShown()
    return panel ~= nil and panel:IsShown() == true
end

function Settings.Show()
    if not panel then
        local ok, problem = pcall(build)
        if not ok then
            if panel and panel.Hide then pcall(panel.Hide, panel) end
            panel, refreshers = nil, {}
            ns.Print("could not build the settings menu (" .. tostring(problem)
                .. "). /magpie set still works in chat.")
            return false
        end
    end
    panel:Show()
    Settings.Refresh()
    return true
end

function Settings.Toggle()
    if Settings.IsShown() then panel:Hide() else Settings.Show() end
end
