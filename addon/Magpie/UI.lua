-- The deals window: a Scan button and a list of deals, each with one button
-- that moves it a step forward (Check, then Buy, then Confirm for stackable
-- goods). Every step needs its own click.

local _, ns = ...

local UI = {}
ns.UI = UI

local ROWS = 12
local ROW_HEIGHT = 22
local WIDTH = 700
local SCROLL_WIDTH = 14
local BUTTON_WIDTH = 120

-- The columns of the deals list. `width` is in pixels.
local COLUMNS = {
    { key = "name", title = "Item", width = 204, align = "LEFT" },
    { key = "price", title = "Price", width = 66, align = "RIGHT" },
    { key = "reference", title = "Usual", width = 66, align = "RIGHT" },
    { key = "discount", title = "Off", width = 38, align = "RIGHT" },
    { key = "profit", title = "Profit", width = 66, align = "RIGHT" },
    { key = "sold", title = "Sells/day", width = 58, align = "RIGHT" },
}
UI.Columns = COLUMNS

-- Item quality colours, as the game uses them.
local QUALITY = {
    [0] = "9d9d9d", [1] = "ffffff", [2] = "1eff00", [3] = "0070dd", [4] = "a335ee", [5] = "ff8000",
}

local window, statusText, scanButton, scrollBar
local modeButtons, headers = {}, {}
local mode = "deals" -- "deals" lists scan results, "sell" the bags, "craft" crafting flips
local rows = {}
local offset = 0
local sortKey, sortDown -- the column the deals are sorted by, if the player picked one

local function percent(share)
    return math.floor(share * 100 + 0.5)
end

-- What the button on a row says, or nil when there is nothing to click.
function UI.ButtonLabel(deal)
    if deal.stage == "found" or deal.stage == "failed" then return "Check" end
    if deal.stage == "ready" then return "Buy " .. ns.FormatMoney(deal.cost) end
    if deal.stage == "confirm" then return "Confirm " .. ns.FormatMoney(deal.cost) end
    return nil
end

function UI.RowText(deal)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(deal.itemID)
    local text = ("%s  %s, usually %s (%d%% off), profit %s"):format(
        name or ("item " .. deal.itemID),
        ns.FormatMoney(deal.unitPrice), ns.FormatMoney(deal.reference),
        percent(deal.discount), ns.FormatMoney(deal.profit))
    if deal.bulk and (deal.stage == "found" or deal.stage == "checking") then
        text = text .. (" if all %d are this cheap"):format(deal.quantity)
    elseif deal.quantity and deal.quantity > 1 then
        text = text .. (" for %d"):format(deal.quantity)
    end
    if deal.sold and deal.kind ~= "vendor" then
        text = text .. (", sells %s a day"):format(
            deal.sold >= 10 and ("%d"):format(deal.sold) or ("%.1f"):format(deal.sold))
    end
    if deal.kind == "vendor" then
        text = text .. " [sell to a vendor]"
    elseif deal.kind == "watch" then
        text = text .. (" [on your watch list at %s]"):format(ns.FormatMoney(deal.target))
    elseif deal.variants and deal.variants > 1 then
        text = text .. " [comes in several versions, check the stats]"
    end
    if deal.stage == "checking" then
        text = text .. " ... checking"
    elseif deal.stage == "quoting" then
        text = text .. " ... getting the price"
    elseif deal.stage == "sent" then
        text = text .. " ... buying"
    elseif deal.stage == "failed" and deal.note then
        text = text .. " - " .. deal.note
    end
    return text
end

local function itemName(itemID)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
    return name or ("item " .. itemID)
end

local function soldText(sold)
    if not sold then return "" end
    return sold >= 10 and ("%d"):format(sold) or ("%.1f"):format(sold)
end

-- The text for each column of a deal's row, keyed like COLUMNS.
function UI.Cells(deal)
    local name = itemName(deal.itemID)
    local quality
    if C_Item and C_Item.GetItemQualityByID then
        local ok, found = pcall(C_Item.GetItemQualityByID, deal.itemID)
        if ok then quality = found end
    end
    if QUALITY[quality] then name = ("|cff%s%s|r"):format(QUALITY[quality], name) end
    if deal.quantity and deal.quantity > 1 then name = name .. (" x%d"):format(deal.quantity) end
    if deal.kind == "vendor" then
        name = name .. " (vendor it)"
    elseif deal.kind == "watch" then
        name = name .. " (watched)"
    elseif deal.variants and deal.variants > 1 then
        name = name .. " (check stats)"
    end
    if deal.stage == "failed" and deal.note then
        name = name .. " |cffff6060" .. deal.note .. "|r"
    end
    return {
        name = name,
        price = ns.ShortMoney(deal.unitPrice),
        reference = ns.ShortMoney(deal.reference),
        discount = ("%d%%"):format(percent(deal.discount)),
        profit = "|cff40e040" .. ns.ShortMoney(deal.profit) .. "|r",
        sold = deal.kind == "vendor" and "" or soldText(deal.sold),
    }
end

-- What a row shows in place of its button while the game is answering.
function UI.StageText(deal)
    if deal.stage == "checking" then return "checking ..." end
    if deal.stage == "quoting" then return "getting the price ..." end
    if deal.stage == "sent" then return "buying ..." end
    return ""
end

local function sortValue(deal, key)
    if key == "name" then return itemName(deal.itemID):lower() end
    if key == "price" then return deal.unitPrice end
    return deal[key] or -1
end

-- Sorts the deals by a column. The first click puts the biggest numbers on
-- top (names run A to Z); clicking the same column again turns it round.
function UI.SortBy(key)
    if sortKey == key then
        sortDown = not sortDown
    else
        sortKey, sortDown = key, key ~= "name"
    end
    local down = sortDown
    table.sort(ns.Scanner.Deals(), function(a, b)
        local left, right = sortValue(a, key), sortValue(b, key)
        if left ~= right then
            if down then return left > right end
            return left < right
        end
        if a.itemID ~= b.itemID then return a.itemID < b.itemID end
        return (a.unitPrice or 0) < (b.unitPrice or 0)
    end)
    offset = 0
    UI.Refresh()
    return sortKey, sortDown
end

function UI.Sorted() return sortKey, sortDown end

-- One click moves one deal one step. Returns what the step returned.
function UI.Click(deal)
    local ok, problem
    if deal.stage == "found" or deal.stage == "failed" then
        ok, problem = ns.Buy.Check(deal)
    elseif deal.stage == "ready" then
        ok, problem = ns.Buy.Purchase(deal)
    elseif deal.stage == "confirm" then
        ok, problem = ns.Buy.Confirm(deal)
    else
        return false, "busy"
    end
    if ok then return true end
    if problem then ns.Print(problem .. ".") end
    return false, problem
end

-- What the window is listing, and how to draw and click one row of it.
local function current()
    if mode == "sell" then
        return ns.Sell.List(), ns.Sell.RowText, ns.Sell.ButtonLabel, function(entry)
            local ok, problem = ns.Sell.Post(entry)
            if not ok and problem then ns.Print(problem .. ".") end
            return ok, problem
        end
    elseif mode == "craft" then
        return UI.crafts or {}, ns.Crafting.RowText, ns.Crafting.ButtonLabel, function() end
    end
    return ns.Scanner.Deals(), UI.RowText, UI.ButtonLabel, UI.Click
end

function UI.Mode() return mode end

-- Switches between the deals list, the bags and the crafting flips. Looking
-- through the bags only reads them; the crafting list is plain arithmetic.
function UI.SetMode(wanted)
    mode = (wanted == "sell" or wanted == "craft") and wanted or "deals"
    offset = 0
    if mode == "sell" then
        local found, problem = ns.Sell.Refresh()
        if not found then
            ns.Print(problem .. ".")
            mode = "deals"
        end
    elseif mode == "craft" then
        UI.crafts = ns.Crafting.List()
    end
    UI.Refresh()
    return mode
end

function UI.StatusLine()
    local scanner = ns.Scanner
    if mode == "sell" then
        local count = #ns.Sell.List()
        if count == 0 then return "Nothing in your bags has a known price." end
        return ("%d things in your bags you could post. One click posts one stack."):format(count)
    elseif mode == "craft" then
        if #ns.Crafting.Professions() == 0 then return "No recipe list yet. Update the addon." end
        if ns.Crafting.TrackedCount() == 0 then
            return "Pick your professions in the settings menu (minimap button)."
        end
        return ("%d recipes worth crafting from auction house materials. Prices %s old."):format(
            #(UI.crafts or {}), ns.Data.AgeText())
    end
    if scanner.IsScanning() then
        return ("Scanning, page %d ..."):format(scanner.Pages())
    end
    local prices = ("Prices %s old."):format(ns.Data.AgeText())
    if ns.Data.Count() == 0 then
        prices = "No price file loaded."
    elseif ns.Data.IsStale() then
        prices = prices .. " Update the price file."
    end
    if not scanner.ScannedAt() then
        return prices .. " Press Scan to look for deals."
    end
    return ("%s %d deals from %d items scanned %d min ago."):format(prices,
        #scanner.Deals(), scanner.Seen(), math.floor((time() - scanner.ScannedAt()) / 60))
end

local function make(kind, parent, template)
    if template then
        local ok, made = pcall(CreateFrame, kind, nil, parent, template)
        if ok and made then return made, true end
    end
    return CreateFrame(kind, nil, parent), false
end

local function makeButton(parent, width)
    local button, styled = make("Button", parent, "UIPanelButtonTemplate")
    button:SetSize(width, ROW_HEIGHT - 2)
    if not styled then
        local label = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        label:SetAllPoints()
        button.SetText = function(_, value) label:SetText(value) end
        local shade = button:CreateTexture(nil, "BACKGROUND")
        shade:SetAllPoints()
        shade:SetColorTexture(0.2, 0.2, 0.2, 0.9)
    end
    return button
end

UI.MakeFrame, UI.MakeButton = make, makeButton

-- Where the window was last dragged to, kept between sessions.
local function savePosition()
    local point, _, relativePoint, x, y = window:GetPoint()
    if not point then return end
    MagpieDB = MagpieDB or {}
    MagpieDB.window = { point = point, relativePoint = relativePoint, x = x, y = y }
end

local function restorePosition()
    local saved = MagpieDB and MagpieDB.window
    if type(saved) == "table" and saved.point and tonumber(saved.x) and tonumber(saved.y) then
        window:ClearAllPoints()
        window:SetPoint(saved.point, UIParent, saved.relativePoint or saved.point, saved.x, saved.y)
        return true
    end
    window:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
    return false
end
UI.RestorePosition = function() if window then return restorePosition() end end

local function showTooltip(row)
    if not (row.deal and GameTooltip) then return end
    pcall(function()
        GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
        GameTooltip:SetHyperlink("item:" .. row.deal.itemID)
        if mode == "deals" then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Right-click to never see this item again.", 0.6, 0.6, 0.6)
        elseif mode == "craft" then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Materials: " .. ns.Crafting.MaterialsText(row.deal), 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
end

local function build()
    local styled
    window, styled = make("Frame", UIParent, "BasicFrameTemplateWithInset")
    window:SetSize(WIDTH, 92 + ROWS * ROW_HEIGHT)
    restorePosition()
    window:SetFrameStrata("HIGH")
    window:SetMovable(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", function()
        window:StopMovingOrSizing()
        savePosition()
    end)
    window:EnableMouseWheel(true)
    window:SetScript("OnMouseWheel", function(_, delta) UI.ScrollTo(offset - delta) end)
    if not styled then
        local shade = window:CreateTexture(nil, "BACKGROUND")
        shade:SetAllPoints()
        shade:SetColorTexture(0, 0, 0, 0.85)
    end

    local title = window:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", window, "TOP", 0, -6)
    title:SetText("Magpie")

    scanButton = makeButton(window, 70)
    scanButton:SetPoint("TOPLEFT", window, "TOPLEFT", 12, -30)
    scanButton:SetText("Scan")
    scanButton:SetScript("OnClick", function()
        ns.Buy.Reset()
        if mode ~= "deals" then UI.SetMode("deals") end
        sortKey = nil
        local ok, problem = ns.Scanner.Start()
        if not ok then ns.Print(problem .. ".") end
    end)

    local previous = scanButton
    for _, tab in ipairs({ { "deals", "Deals" }, { "sell", "Sell" }, { "craft", "Craft" } }) do
        local button = makeButton(window, 52)
        button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
        button:SetText(tab[2])
        button:SetScript("OnClick", function() UI.SetMode(tab[1]) end)
        modeButtons[tab[1]] = button
        previous = button
    end

    statusText = window:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusText:SetPoint("LEFT", previous, "RIGHT", 10, 0)
    statusText:SetPoint("RIGHT", window, "RIGHT", -12, 0)
    statusText:SetJustifyH("LEFT")
    if statusText.SetWordWrap then statusText:SetWordWrap(false) end

    -- Column headings. Clicking one sorts the deals by it.
    local x = 12 + ROW_HEIGHT + 2
    for _, column in ipairs(COLUMNS) do
        local header = CreateFrame("Button", nil, window)
        header:SetSize(column.width, ROW_HEIGHT - 4)
        header:SetPoint("TOPLEFT", window, "TOPLEFT", x, -54)
        header.label = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        header.label:SetAllPoints()
        header.label:SetJustifyH(column.align)
        header:SetScript("OnClick", function() UI.SortBy(column.key) end)
        headers[column.key] = header
        column.x = x
        x = x + column.width + 6
    end

    -- The scroll bar beside the rows. Dragging it or turning the mouse
    -- wheel moves the list.
    scrollBar = CreateFrame("Slider", nil, window)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetSize(SCROLL_WIDTH, ROWS * ROW_HEIGHT)
    scrollBar:SetPoint("TOPRIGHT", window, "TOPRIGHT", -12, -56 - ROW_HEIGHT)
    scrollBar:SetMinMaxValues(0, 0)
    scrollBar:SetValueStep(1)
    if scrollBar.SetObeyStepOnDrag then scrollBar:SetObeyStepOnDrag(true) end
    local track = scrollBar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(0, 0, 0, 0.5)
    local thumb = scrollBar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(0.85, 0.7, 0.3, 0.9)
    thumb:SetSize(SCROLL_WIDTH, 36)
    scrollBar:SetThumbTexture(thumb)
    scrollBar:SetScript("OnValueChanged", function(_, value)
        local wanted = math.floor((tonumber(value) or 0) + 0.5)
        if wanted ~= offset then UI.ScrollTo(wanted) end
    end)

    for index = 1, ROWS do
        local row = CreateFrame("Frame", nil, window)
        row:SetSize(WIDTH - 24 - SCROLL_WIDTH - 6, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", window, "TOPLEFT", 12, -56 - index * ROW_HEIGHT)
        if index % 2 == 0 then
            local stripe = row:CreateTexture(nil, "BACKGROUND")
            stripe:SetAllPoints()
            stripe:SetColorTexture(1, 1, 1, 0.04)
        end
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)
        row.icon:SetPoint("LEFT", row, "LEFT", 0, 0)
        row.button = makeButton(row, BUTTON_WIDTH)
        row.button:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        row.state = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        row.state:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        row.cells = {}
        for _, column in ipairs(COLUMNS) do
            local cell = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            cell:SetPoint("LEFT", row, "LEFT", column.x - 12, 0)
            cell:SetWidth(column.width)
            cell:SetJustifyH(column.align)
            if cell.SetWordWrap then cell:SetWordWrap(false) end
            row.cells[column.key] = cell
        end
        -- The bags and the crafting list use one line of text instead.
        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
        row.text:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
        row.text:SetJustifyH("LEFT")
        if row.text.SetWordWrap then row.text:SetWordWrap(false) end
        row.button:SetScript("OnClick", function()
            if row.deal then
                local _, _, _, click = current()
                click(row.deal)
            end
        end)
        row:EnableMouse(true)
        -- Right-click a deal to stop seeing that item.
        row:SetScript("OnMouseUp", function(_, pressed)
            if pressed == "RightButton" and row.deal and mode == "deals" then
                ns.Scanner.Skip(row.deal)
            end
        end)
        row:SetScript("OnEnter", function() showTooltip(row) end)
        row:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        rows[index] = row
    end
end

local function drawHeaders()
    for _, column in ipairs(COLUMNS) do
        local header = headers[column.key]
        if header then
            if mode == "deals" then
                local mark = ""
                if sortKey == column.key then mark = sortDown and " v" or " ^" end
                header.label:SetText(column.title .. mark)
                header:Show()
            else
                header:Hide()
            end
        end
    end
    for name, button in pairs(modeButtons) do
        if button.SetEnabled then button:SetEnabled(name ~= mode) end
    end
end

-- Moves the list so that entry `wanted + 1` is the first row shown.
function UI.ScrollTo(wanted)
    local last = math.max(0, #(current()) - ROWS)
    offset = math.max(0, math.min(last, math.floor(tonumber(wanted) or 0)))
    UI.Refresh()
    return offset
end

function UI.Offset() return offset end

function UI.Refresh()
    if not window or not window:IsShown() then return end
    statusText:SetText(UI.StatusLine())
    drawHeaders()
    local entries, rowText, buttonLabel = current()
    local last = math.max(0, #entries - ROWS)
    offset = math.max(0, math.min(offset, last))
    if scrollBar then
        scrollBar:SetMinMaxValues(0, last)
        scrollBar:SetValue(offset)
        if last > 0 then scrollBar:Show() else scrollBar:Hide() end
    end
    for index, row in ipairs(rows) do
        local entry = entries[index + offset]
        row.deal = entry
        if entry then
            local icon
            if C_Item and C_Item.GetItemIconByID then
                local ok, found = pcall(C_Item.GetItemIconByID, entry.itemID)
                if ok then icon = found end
            end
            row.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            if mode == "deals" then
                local cells = UI.Cells(entry)
                for key, cell in pairs(row.cells) do cell:SetText(cells[key]) end
                row.text:SetText("")
                row.state:SetText(UI.StageText(entry))
            else
                for _, cell in pairs(row.cells) do cell:SetText("") end
                row.text:SetText(rowText(entry))
                row.state:SetText("")
            end
            local label = buttonLabel(entry)
            if label then
                row.button:SetText(label)
                row.button:Show()
            else
                row.button:Hide()
            end
            row:Show()
        else
            row:Hide()
        end
    end
end

function UI.Show()
    if not window then
        local ok, problem = pcall(build)
        if not ok then
            if window and window.Hide then pcall(window.Hide, window) end
            window, rows = nil, {}
            ns.Print("could not build the window (" .. tostring(problem)
                .. "). /magpie scan and /magpie deals still work in chat.")
            return false
        end
    end
    window:Show()
    UI.Refresh()
    return true
end

function UI.IsShown()
    return window ~= nil and window:IsShown() == true
end

function UI.Hide()
    if window then window:Hide() end
end

function UI.Toggle()
    if window and window:IsShown() then UI.Hide() else UI.Show() end
end

ns.Scanner.OnChange(function(what)
    if what == "open" then
        if ns.settings and ns.settings.showWithAuctionHouse then UI.Show() end
    elseif what == "closed" then
        UI.Hide()
    else
        if what == "scan" then
            offset = 0
            sortKey = nil
            -- Names arrive from the server a moment after they are first asked for.
            if C_Timer and C_Timer.After then C_Timer.After(1.5, UI.Refresh) end
        end
        UI.Refresh()
    end
end)
