-- The settings menu: one row per setting, each with its own buttons.

local _, ns = ...

local Settings = {}
ns.Settings = Settings

local WIDTH, LINE = 400, 24
local panel
local refreshers = {}

-- Extra sections other files add to the menu: { title, rows = function() ... end }.
Settings.sections = {}

local function label(parent, text, x, y, font)
    local made = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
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

local function build()
    local rows = #ns.Options + #ns.Toggles + 2
    for _, section in ipairs(Settings.sections) do rows = rows + 1 + section.count() end
    local styled
    panel, styled = ns.UI.MakeFrame("Frame", UIParent, "BasicFrameTemplateWithInset")
    panel:SetSize(WIDTH, 70 + rows * LINE)
    panel:SetPoint("CENTER", UIParent, "CENTER", -200, 40)
    panel:SetFrameStrata("DIALOG")
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    if not styled then
        local shade = panel:CreateTexture(nil, "BACKGROUND")
        shade:SetAllPoints()
        shade:SetColorTexture(0, 0, 0, 0.9)
    end
    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", panel, "TOP", 0, -6)
    title:SetText("Magpie settings")

    local y = -34
    for _, item in ipairs(ns.Options) do
        label(panel, item.label, 16, y - 4)
        local value = label(panel, "", 190, y - 4, "GameFontNormalSmall")
        local less = ns.UI.MakeButton(panel, 26)
        less:SetPoint("TOPLEFT", panel, "TOPLEFT", WIDTH - 76, y)
        less:SetText("-")
        less:SetScript("OnClick", function() Settings.Step(item.name, -1) end)
        local more = ns.UI.MakeButton(panel, 26)
        more:SetPoint("TOPLEFT", panel, "TOPLEFT", WIDTH - 44, y)
        more:SetText("+")
        more:SetScript("OnClick", function() Settings.Step(item.name, 1) end)
        refreshers[#refreshers + 1] = function()
            value:SetText(item.show(ns.settings[item.key]))
        end
        y = y - LINE
    end

    local function toggleRow(text, isOn, flip)
        label(panel, text, 16, y - 4)
        local button = ns.UI.MakeButton(panel, 58)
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
        label(panel, section.title, 16, y - 6, "GameFontNormal")
        y = y - LINE
        section.rows(toggleRow)
    end

    y = y - 6
    local skip = ns.UI.MakeButton(panel, 170)
    skip:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, y)
    skip:SetScript("OnClick", function()
        ns.Scanner.ClearSkipped()
        Settings.Refresh()
    end)
    refreshers[#refreshers + 1] = function()
        skip:SetText(("Clear skip list (%d)"):format(ns.Scanner.SkippedCount()))
    end
    local reset = ns.UI.MakeButton(panel, 170)
    reset:SetPoint("TOPLEFT", panel, "TOPLEFT", WIDTH - 186, y)
    reset:SetText("Reset to defaults")
    reset:SetScript("OnClick", function()
        ns.ResetOptions()
        Settings.Refresh()
    end)
    y = y - LINE
    label(panel, "Changes apply to the next scan.", 16, y - 4, "GameFontDisableSmall")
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
