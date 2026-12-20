-- The settings menu: a list of pages down the left, and on each page one
-- row per setting with a line on what it does and its control at the right.

local _, ns = ...

local Settings = {}
ns.Settings = Settings

local WIDTH, HEIGHT, NAV, FOOTER = 660, 450, 150, 42
local ROW, LINE = 44, 20
local panel
local height = HEIGHT -- grows to fit the longest page when built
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

-- The pages of the menu, in the order they are listed down its left side.
-- `options` are names from ns.Options and `toggles` keys from ns.Toggles;
-- any setting no page names lands on a last page called More.
local PAGES = {
    { title = "Finding deals", sub = "What counts as a deal when Magpie scans.",
      options = { "profit", "spend", "sales" }, sellMode = true,
      toggles = { "skipSlow", "skipJunk", "skipRandomStats" } },
    { title = "Selling", sub = "How Magpie prices what you hand to the Sell page.",
      options = { "length", "undercut" } },
    { title = "Scanning & alerts", sub = "How Magpie tells you about deals and undercuts.",
      toggles = { "autoScan", "scanSkipGrey", "dealSound", "dealCoinSound", "dealFlash", "undercutAlerts" } },
    { title = "Window", sub = "Where Magpie shows up.",
      toggles = { "showWithAuctionHouse", "dockInAuctionHouse", "showMinimap" } },
    { title = "Tooltips", sub = "What Magpie adds when you point at an item.",
      toggles = { "tooltipPrices", "tooltipGraph" } },
}
Settings.PAGES = PAGES

-- A shorter name for a setting than the one chat uses, and one line on
-- what it does.
local TITLES = {
    skipSlow = "Leave out slow sellers",
    skipJunk = "Leave out junk", skipRandomStats = "Leave out random-stat gear",
    autoScan = "Keep scanning", undercutAlerts = "Undercut alerts",
    scanSkipGrey = "Faster scans: skip grey items",
    showWithAuctionHouse = "Open with the auction house",
    dockInAuctionHouse = "Sit inside the auction house",
    tooltipGraph = "Price history graph on item tooltips",
    length = "Auction length",
}
local HELP = {
    discount = "How far below the usual price an auction must be.",
    profit = "Leave out deals that would make less than this.",
    spend = "Never flag a purchase bigger than this.",
    sales = "Items that sell slower than this are slow sellers.",
    skipSlow = "Off: slow sellers show, tagged \"slow seller\".",
    length = "How long your auctions run.",
    undercut = "How far under the lowest listing you post. 0 is one coin.",
    skipJunk = "Grey items and white weapons and armour.",
    skipRandomStats = "Gear that comes \"of the Monkey\", \"of the Bear\" and so on.",
    autoScan = "Scan again by itself while the Deals tab is open.",
    scanSkipGrey = "Fewer pages to scan. Loses grey vendor flips and grey undercut alerts.",
    dealSound = "A short sound, once per scan.",
    dealCoinSound = "The soft loot-money clink as deals appear mid-scan.",
    dealFlash = "Two soft pulses around the edge of the screen.",
    undercutAlerts = "A line in chat when any character's auction is undercut.",
    showWithAuctionHouse = "When Magpie is not sitting inside it.",
    dockInAuctionHouse = "As a Magpie tab on the auction house window.",
    showMinimap = "Left-click it for this menu, right-click for the window.",
    tooltipPrices = "Magpie's usual price under an item's tooltip.",
    tooltipGraph = "The last days of prices, drawn under the tooltip.",
}
local LENGTHS = { "2 h", "8 h", "24 h" }

local function find(list, field, value)
    for _, item in ipairs(list) do
        if item[field] == value then return item end
    end
    return nil
end

local pages, navItems, shownPage = {}, {}, 1

-- Shows one page of the menu. Returns the page number now shown.
function Settings.ShowPage(number)
    number = math.floor(tonumber(number) or 1)
    if not pages[number] then number = 1 end
    shownPage = number
    for index, page in ipairs(pages) do
        if index == number then page:Show() else page:Hide() end
        if navItems[index] then navItems[index].SetChosen(index == number) end
    end
    return shownPage
end

function Settings.Page() return shownPage end
-- The window's height, and how far down each page's last row ends.
function Settings.Height() return height end
function Settings.PageBottom(number) return pages[number] and pages[number].y end
function Settings.PageCount() return #pages end
function Settings.PageTitle(number) return pages[number] and pages[number].title end

local function build()
    local Skin = ns.Skin
    local C = Skin.colors
    local PW = WIDTH - NAV -- the width of a page
    panel = Skin.Window(WIDTH, HEIGHT, "Magpie settings")
    panel:SetPoint("CENTER", UIParent, "CENTER", -200, 40)
    panel:SetFrameStrata("DIALOG")
    -- Closing the menu with a value still being typed keeps that value.
    panel:SetScript("OnHide", function()
        for _, box in ipairs(boxes) do
            if box.HasFocus and box:HasFocus() then box:ClearFocus() end
        end
    end)

    -- The list of pages down the left.
    local top = -(Skin.TITLE + 2)
    local navBand = Skin.Fill(panel, "sunk", "BORDER")
    navBand:SetPoint("TOPLEFT", panel, "TOPLEFT", 1, top)
    navBand:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 1, FOOTER)
    navBand:SetWidth(NAV - 1)
    local navLine = Skin.Fill(panel, "line", "ARTWORK")
    navLine:SetPoint("TOPLEFT", panel, "TOPLEFT", NAV, top)
    navLine:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", NAV, FOOTER)
    navLine:SetWidth(1)

    -- Makes a page and its entry in the list. Returns the page, a frame
    -- with a running `y` for the next row.
    local function addPage(title, sub)
        local index = #pages + 1
        local page = CreateFrame("Frame", nil, panel)
        page:SetPoint("TOPLEFT", panel, "TOPLEFT", NAV + 1, top)
        page:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -1, FOOTER)
        page.title = title
        local heading = Skin.Text(page, 14)
        heading:SetPoint("TOPLEFT", page, "TOPLEFT", 18, -12)
        heading:SetText(title)
        local under = Skin.Text(page, 11, "muted")
        under:SetPoint("TOPLEFT", page, "TOPLEFT", 18, -31)
        under:SetText(sub or "")
        page.y = -52
        pages[index] = page

        local item = CreateFrame("Button", nil, panel)
        item:SetSize(NAV - 1, 30)
        item:SetPoint("TOPLEFT", panel, "TOPLEFT", 1, top - 8 - (index - 1) * 30)
        local glow = Skin.Fill(item, "accent", "BACKGROUND", 0.10)
        glow:SetAllPoints()
        local over = Skin.Fill(item, "hover", "BACKGROUND", 0.6)
        over:SetAllPoints()
        over:Hide()
        local edge = Skin.Fill(item, "accent", "ARTWORK")
        edge:SetPoint("TOPLEFT", item, "TOPLEFT", 0, 0)
        edge:SetPoint("BOTTOMLEFT", item, "BOTTOMLEFT", 0, 0)
        edge:SetWidth(2)
        local words = Skin.Text(item, 12, "muted")
        words:SetPoint("LEFT", item, "LEFT", 14, 0)
        words:SetText(title)
        local chosen = false
        item.SetChosen = function(on)
            chosen = on and true or false
            local tone = chosen and C.text or C.muted
            words:SetTextColor(tone[1], tone[2], tone[3])
            if chosen then glow:Show(); edge:Show() else glow:Hide(); edge:Hide() end
        end
        item:SetScript("OnEnter", function() if not chosen then over:Show() end end)
        item:SetScript("OnLeave", function() over:Hide() end)
        item:SetScript("OnClick", function() Settings.ShowPage(index) end)
        navItems[index] = item
        return page
    end

    -- A row on a page: a hairline, the setting's name and one line on what
    -- it does. `room` is the width its control needs at the right.
    local function describe(page, title, help, room)
        local line = Skin.Fill(page, "line", "BORDER")
        line:SetPoint("TOPLEFT", page, "TOPLEFT", 18, page.y)
        line:SetPoint("TOPRIGHT", page, "TOPRIGHT", -18, page.y)
        line:SetHeight(1)
        local name = Skin.Text(page, 12)
        name:SetPoint("TOPLEFT", page, "TOPLEFT", 18, page.y - (help and 8 or 15))
        name:SetText(title)
        if help then
            local words = Skin.Text(page, 11, "muted")
            words:SetPoint("TOPLEFT", page, "TOPLEFT", 18, page.y - 24)
            words:SetWidth(PW - 36 - room - 10)
            words:SetJustifyH("LEFT")
            if words.SetWordWrap then words:SetWordWrap(false) end
            words:SetText(help)
        end
    end

    -- Joined buttons for a pick-one setting. `chosen()` says which is on.
    local function segments(page, labels, width, chosen, pick)
        local buttons = {}
        local x = PW - 18 - #labels * width - (#labels - 1) * 2
        for index, text in ipairs(labels) do
            local button = Skin.Button(page, width, 22)
            button:SetPoint("TOPLEFT", page, "TOPLEFT", x + (index - 1) * (width + 2), page.y - 11)
            button:SetText(text)
            button:SetScript("OnClick", function()
                pick(index)
                Settings.Refresh()
            end)
            buttons[index] = button
        end
        refreshers[#refreshers + 1] = function()
            local on = chosen()
            for index, button in ipairs(buttons) do button:SetActive(index == on) end
        end
        return buttons
    end

    local function optionRow(page, item)
        local y = page.y - 12
        if item.slider then
            -- A small box for the number, and a slider beside it.
            describe(page, item.label, HELP[item.name] or item.help, 180)
            refreshers[#refreshers + 1] = valueSlider(page, item, PW - 18 - 180, y, 124)
            refreshers[#refreshers + 1] = valueBox(page, item, PW - 18 - 46, y, 46)
        elseif item.money then
            -- Gold and silver in boxes of their own, each with its coin.
            describe(page, item.label, HELP[item.name] or item.help, 130)
            refreshers[#refreshers + 1] = valueBox(page, item, PW - 18 - 130, y, 58, "gold")
            refreshers[#refreshers + 1] = valueBox(page, item, PW - 18 - 46, y, 30, "silver")
        elseif item.name == "length" then
            describe(page, TITLES.length, HELP.length, 150)
            Settings.lengthButtons = segments(page, LENGTHS, 48,
                function() return ns.settings[item.key] end,
                function(index) ns.SetOption(item.name, index) end)
        else
            describe(page, TITLES[item.name] or item.label, HELP[item.name] or item.help, 140)
            refreshers[#refreshers + 1] = valueBox(page, item, PW - 18 - 136, y, 76)
            local less = Skin.Button(page, 26, 20)
            less:SetPoint("TOPLEFT", page, "TOPLEFT", PW - 18 - 56, y)
            less:SetText("-")
            less:SetScript("OnClick", function() Settings.Step(item.name, -1) end)
            local more = Skin.Button(page, 26, 20)
            more:SetPoint("TOPLEFT", page, "TOPLEFT", PW - 18 - 26, y)
            more:SetText("+")
            more:SetScript("OnClick", function() Settings.Step(item.name, 1) end)
        end
        page.y = page.y - ROW
    end

    -- An on/off row: the switch is teal with its knob to the right when on.
    Settings.switches = {}
    local function switchRow(page, title, help, isOn, flip, key)
        describe(page, title, help, 40)
        local switch = Skin.Switch(page, function()
            flip()
            Settings.Refresh()
        end)
        switch:SetPoint("TOPRIGHT", page, "TOPRIGHT", -18, page.y - (help and 14 or 12))
        refreshers[#refreshers + 1] = function() switch:SetOn(isOn()) end
        if key then Settings.switches[key] = switch end
        page.y = page.y - (help and ROW or 40)
    end

    local placed = {}
    local function fill(page, spec)
        for _, name in ipairs(spec.options or {}) do
            local item = find(ns.Options, "name", name)
            if item then
                optionRow(page, item)
                placed[name] = true
            end
        end
        if spec.sellMode and ns.UI and ns.UI.SELL_MODES then
            -- The same choice as the tick boxes on the Deals tab.
            local labels = {}
            for index, choice in ipairs(ns.UI.SELL_MODES) do labels[index] = choice.label end
            describe(page, "How you sell", "Quick relists under today's listings. Hold waits for the 5-day average.", 164)
            Settings.sellButtons = segments(page, labels, 52, function()
                for index, choice in ipairs(ns.UI.SELL_MODES) do
                    if choice.key == (ns.settings.sellMode or "both") then return index end
                end
            end, function(index) ns.UI.SetSellMode(ns.UI.SELL_MODES[index].key) end)
            page.y = page.y - ROW
        end
        for _, key in ipairs(spec.toggles or {}) do
            local item = find(ns.Toggles, "key", key)
            if item then
                switchRow(page, TITLES[key] or item.label, HELP[key],
                    function() return ns.settings[key] end, function() Settings.Flip(key) end, key)
                placed[key] = true
            end
        end
    end

    for _, spec in ipairs(PAGES) do fill(addPage(spec.title, spec.sub), spec) end

    -- Settings added since this list of pages was written still get a home.
    local more = { options = {}, toggles = {} }
    for _, item in ipairs(ns.Options) do
        if not placed[item.name] then more.options[#more.options + 1] = item.name end
    end
    for _, item in ipairs(ns.Toggles) do
        if not placed[item.key] then more.toggles[#more.toggles + 1] = item.key end
    end
    if #more.options + #more.toggles > 0 then fill(addPage("More", "Other settings."), more) end

    -- A page for each section another file adds (the crafting professions):
    -- one short on/off row each, in two columns when there are many.
    for _, section in ipairs(Settings.sections) do
        local page = addPage(section.page or "Crafting", section.title)
        local count, index = section.count(), 0
        local perColumn = count > 11 and math.ceil(count / 2) or count
        local startY = page.y
        section.rows(function(text, isOn, flip)
            local column = index >= perColumn and 1 or 0
            local y = startY - (index - column * perColumn) * 26
            local x = 18 + column * math.floor((PW - 36) / 2 + 8)
            local name = Skin.Text(page, 12)
            name:SetPoint("TOPLEFT", page, "TOPLEFT", x, y - 7)
            name:SetText(text)
            local switch = Skin.Switch(page, function()
                flip()
                Settings.Refresh()
            end)
            local right = column == 0 and perColumn < count and (x + math.floor((PW - 36) / 2) - 8) or (PW - 18)
            switch:SetPoint("TOPRIGHT", page, "TOPLEFT", right, y - 5)
            refreshers[#refreshers + 1] = function() switch:SetOn(isOn()) end
            index = index + 1
        end)
        page.y = startY - perColumn * 26
    end

    -- The window grows to fit its longest page, so no row hangs below the
    -- footer (Zach: the menu was a little shorter than its options).
    local lowest = 0
    for _, page in ipairs(pages) do lowest = math.min(lowest, page.y) end
    height = math.max(HEIGHT, -lowest + 12 - top + FOOTER)
    panel:SetHeight(height)

    -- Along the bottom, whatever page is open.
    local footBand = Skin.Fill(panel, "sunk", "BORDER")
    footBand:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 1, 1)
    footBand:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -1, 1)
    footBand:SetHeight(FOOTER - 1)
    local footLine = Skin.Fill(panel, "line", "ARTWORK")
    footLine:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 1, FOOTER)
    footLine:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -1, FOOTER)
    footLine:SetHeight(1)
    local reset = Skin.Button(panel, 130, 24)
    reset:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12, 9)
    reset:SetText("Reset to defaults")
    reset:SetScript("OnClick", function()
        ns.ResetOptions()
        Settings.Refresh()
    end)
    local skip = Skin.Button(panel, 150, 24)
    skip:SetPoint("LEFT", reset, "RIGHT", 8, 0)
    skip:SetScript("OnClick", function()
        ns.Scanner.ClearSkipped()
        Settings.Refresh()
    end)
    refreshers[#refreshers + 1] = function()
        skip:SetText(("Clear skip list (%d)"):format(ns.Scanner.SkippedCount()))
    end
    local note = Skin.Text(panel, 11, "muted")
    note:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -14, 15)
    note:SetText("Changes apply to the next scan.")

    Settings.ShowPage(shownPage)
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
            for index = #pages, 1, -1 do pages[index], navItems[index] = nil, nil end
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
