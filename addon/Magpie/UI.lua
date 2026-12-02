-- The deals window: a Scan button and a list of deals, each with one button
-- that moves it a step forward (Check, then Buy, then Confirm for stackable
-- goods). Every step needs its own click.

local _, ns = ...

local UI = {}
ns.UI = UI

local ROWS = 12
local ROW_HEIGHT = 22
local WIDTH = 560

local window, statusText, scanButton, modeButton
local mode = "deals" -- "deals" lists scan results, "sell" lists the bags
local rows = {}
local offset = 0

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
    end
    return ns.Scanner.Deals(), UI.RowText, UI.ButtonLabel, UI.Click
end

function UI.Mode() return mode end

-- Switches between the deals list and the bags. Looking through the bags
-- only reads them.
function UI.SetMode(wanted)
    mode = wanted == "sell" and "sell" or "deals"
    offset = 0
    if mode == "sell" then
        local found, problem = ns.Sell.Refresh()
        if not found then
            ns.Print(problem .. ".")
            mode = "deals"
        end
    end
    if modeButton then modeButton:SetText(mode == "sell" and "Deals" or "Sell") end
    UI.Refresh()
    return mode
end

function UI.StatusLine()
    local scanner = ns.Scanner
    if mode == "sell" then
        local count = #ns.Sell.List()
        if count == 0 then return "Nothing in your bags has a known price." end
        return ("%d things in your bags you could post. One click posts one stack."):format(count)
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

local function build()
    local styled
    window, styled = make("Frame", UIParent, "BasicFrameTemplateWithInset")
    window:SetSize(WIDTH, 70 + ROWS * ROW_HEIGHT)
    window:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
    window:SetFrameStrata("HIGH")
    window:SetMovable(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    window:EnableMouseWheel(true)
    window:SetScript("OnMouseWheel", function(_, delta)
        local last = math.max(0, #(current()) - ROWS)
        offset = math.max(0, math.min(last, offset - delta))
        UI.Refresh()
    end)
    if not styled then
        local shade = window:CreateTexture(nil, "BACKGROUND")
        shade:SetAllPoints()
        shade:SetColorTexture(0, 0, 0, 0.85)
    end

    local title = window:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", window, "TOP", 0, -6)
    title:SetText("Magpie")

    scanButton = makeButton(window, 80)
    scanButton:SetPoint("TOPLEFT", window, "TOPLEFT", 12, -30)
    scanButton:SetText("Scan")
    scanButton:SetScript("OnClick", function()
        ns.Buy.Reset()
        if mode ~= "deals" then UI.SetMode("deals") end
        local ok, problem = ns.Scanner.Start()
        if not ok then ns.Print(problem .. ".") end
    end)

    modeButton = makeButton(window, 60)
    modeButton:SetPoint("LEFT", scanButton, "RIGHT", 6, 0)
    modeButton:SetText("Sell")
    modeButton:SetScript("OnClick", function()
        UI.SetMode(mode == "sell" and "deals" or "sell")
    end)

    statusText = window:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusText:SetPoint("LEFT", modeButton, "RIGHT", 10, 0)
    statusText:SetPoint("RIGHT", window, "RIGHT", -12, 0)
    statusText:SetJustifyH("LEFT")

    for index = 1, ROWS do
        local row = CreateFrame("Frame", nil, window)
        row:SetSize(WIDTH - 24, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", window, "TOPLEFT", 12, -34 - index * ROW_HEIGHT)
        row.button = makeButton(row, 130)
        row.button:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.text:SetPoint("LEFT", row, "LEFT", 0, 0)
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
        row:SetScript("OnEnter", function()
            if row.deal and GameTooltip then
                pcall(function()
                    GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
                    GameTooltip:SetHyperlink("item:" .. row.deal.itemID)
                    GameTooltip:Show()
                end)
            end
        end)
        row:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        rows[index] = row
    end
end

function UI.Refresh()
    if not window or not window:IsShown() then return end
    statusText:SetText(UI.StatusLine())
    local entries, rowText, buttonLabel = current()
    offset = math.max(0, math.min(offset, math.max(0, #entries - ROWS)))
    for index, row in ipairs(rows) do
        local entry = entries[index + offset]
        row.deal = entry
        if entry then
            row.text:SetText(rowText(entry))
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
            -- Names arrive from the server a moment after they are first asked for.
            if C_Timer and C_Timer.After then C_Timer.After(1.5, UI.Refresh) end
        end
        UI.Refresh()
    end
end)
