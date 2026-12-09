-- The deals window: a Scan button and a list of deals, each with one button
-- that moves it a step forward (Check, then Buy, then Confirm for stackable
-- goods). Every step needs its own click.

local _, ns = ...

local UI = {}
ns.UI = UI

local ROWS = 12      -- rows shown in the floating window
local MAX_ROWS = 20  -- rows built, for when the window sits in the taller auction house
local ROW_HEIGHT = 22
local WIDTH = 800
local SCROLL_WIDTH = 12
local BUTTON_WIDTH = 120

-- The columns of the deals list. `width` is in pixels.
local COLUMNS = {
    { key = "name", title = "Item", width = 154, align = "LEFT" },
    { key = "price", title = "Price", width = 56, align = "RIGHT" },
    { key = "now", title = "Now", width = 56, align = "RIGHT" },
    { key = "offNow", title = "Off", width = 34, align = "RIGHT" },
    { key = "average", title = "5-day", width = 56, align = "RIGHT" },
    { key = "offAvg", title = "Off", width = 34, align = "RIGHT" },
    { key = "quick", title = "Quick", width = 56, align = "RIGHT" },
    { key = "hold", title = "Hold", width = 56, align = "RIGHT" },
    { key = "sold", title = "Sells/day", width = 58, align = "RIGHT" },
}
UI.Columns = COLUMNS

-- The other tabs' columns. Every tab is a table of the same kind, so each
-- row reads the same way: the item first, numbers lined up on the right.
local LAYOUTS = {
    deals = COLUMNS,
    sell = {
        { key = "name", title = "Item", width = 200, align = "LEFT" },
        { key = "price", title = "Post at", width = 64, align = "RIGHT" },
        { key = "lowest", title = "Lowest", width = 64, align = "RIGHT" },
        { key = "average", title = "5-day", width = 64, align = "RIGHT" },
        { key = "total", title = "Total", width = 70, align = "RIGHT" },
        { key = "sold", title = "Sells/day", width = 58, align = "RIGHT" },
    },
    craft = {
        { key = "name", title = "Item", width = 200, align = "LEFT" },
        { key = "cost", title = "Materials", width = 70, align = "RIGHT" },
        { key = "income", title = "Sells for", width = 70, align = "RIGHT" },
        { key = "profit", title = "Profit", width = 64, align = "RIGHT" },
        { key = "sold", title = "Sells/day", width = 58, align = "RIGHT" },
        { key = "profession", title = "Profession", width = 90, align = "LEFT" },
    },
    auctions = {
        { key = "name", title = "Item", width = 200, align = "LEFT" },
        { key = "price", title = "Your price", width = 70, align = "RIGHT" },
        { key = "lowest", title = "Lowest", width = 64, align = "RIGHT" },
        { key = "average", title = "5-day", width = 64, align = "RIGHT" },
        { key = "status", title = "Status", width = 140, align = "LEFT" },
    },
    shop = {
        { key = "name", title = "Item", width = 210, align = "LEFT" },
        { key = "want", title = "Want", width = 40, align = "RIGHT" },
        { key = "target", title = "Your max", width = 64, align = "RIGHT" },
        { key = "price", title = "Lowest", width = 64, align = "RIGHT" },
        { key = "average", title = "5-day", width = 64, align = "RIGHT" },
        { key = "listed", title = "Listed", width = 50, align = "RIGHT" },
    },
    profit = {
        { key = "name", title = "Item", width = 220, align = "LEFT" },
        { key = "cost", title = "Bought", width = 70, align = "RIGHT" },
        { key = "net", title = "Sold for", width = 70, align = "RIGHT" },
        { key = "profit", title = "Profit", width = 70, align = "RIGHT" },
        { key = "when", title = "When", width = 100, align = "LEFT" },
    },
}
UI.Layouts = LAYOUTS
UI.Geometry = { width = WIDTH, button = BUTTON_WIDTH, scroll = SCROLL_WIDTH, rowHeight = ROW_HEIGHT }

-- Item quality colours, as the game uses them.
local QUALITY = {
    [0] = "9d9d9d", [1] = "ffffff", [2] = "1eff00", [3] = "0070dd", [4] = "a335ee", [5] = "ff8000",
}

local window, statusText, scanButton, refreshButton, scrollBar, shopBar, sellModeBar
local modeButtons, headers = {}, {}
local mode = "deals" -- "deals" lists scan results, "sell" the bags, "craft" crafting flips
local rows = {}
local offset = 0
local sortKey, sortDown -- the column the deals are sorted by, if the player picked one
local docked = false    -- sitting inside the auction house window
local ahTab             -- the Magpie tab on the auction house window

-- How many rows fit in the window as it is now.
local function visibleRows()
    local height = docked and window and window.GetHeight and window:GetHeight()
    if type(height) ~= "number" or height <= 0 then return ROWS end
    return math.max(1, math.min(MAX_ROWS, math.floor((height - 110) / ROW_HEIGHT)))
end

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
    local name = ns.ItemName(deal.itemID)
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
    local name = ns.ItemName(itemID)
    return name or ("item " .. itemID)
end

local function soldText(sold)
    if not sold then return "" end
    return sold >= 10 and ("%d"):format(sold) or ("%.1f"):format(sold)
end

-- A profit in green, or a loss in red.
local function money(copper)
    if copper < 0 then return "|cffff6060-" .. ns.ShortMoney(-copper) .. "|r" end
    return "|cff40e040" .. ns.ShortMoney(copper) .. "|r"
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
    if deal.kind == "market" and ns.Risk then name = name .. ns.Risk.Tag(ns.Risk.Flags(deal.itemID, deal)) end
    if deal.stage == "failed" and deal.note then
        name = name .. " |cffff6060" .. deal.note .. "|r"
    end
    -- Now: what the other listings sit at, from the hourly price file and
    -- then from the live listings once checked. Amber when a check found
    -- them under the 5-day average. A dash when nothing else is listed.
    -- Grey when the listings have changed since the price file was made.
    local now = deal.now and ns.ShortMoney(deal.now) or "-"
    if deal.rivals then
        now = "|cffffb040" .. now .. "|r"
    elseif deal.stale and deal.now then
        now = "|cff909090~" .. now .. "|r"
    end
    local average = deal.average or deal.usual or deal.reference
    -- Market deals carry both profits. Other kinds (vendor, watched) have
    -- one profit, shown under Hold, and one price, under 5-day.
    local quick, hold = deal.quick, deal.hold
    if deal.kind ~= "market" then quick, hold = nil, deal.profit end
    local offAvg = deal.offAvg
    if offAvg == nil then offAvg = deal.discount end
    return {
        name = name,
        price = ns.ShortMoney(deal.unitPrice),
        now = now,
        offNow = deal.offNow and ("%d%%"):format(percent(deal.offNow)) or "",
        average = ns.ShortMoney(average),
        offAvg = ("%d%%"):format(percent(offAvg)),
        quick = quick and money(quick) or "-",
        hold = hold and money(hold) or "-",
        sold = deal.kind == "vendor" and "" or soldText(deal.sold),
        -- Kept for chat and older callers.
        discount = ("%d%%"):format(percent(deal.discount)),
        profit = money(deal.profit),
    }
end

-- The name cell: quality colour, how many, and a note in red when the last
-- step failed.
local function nameCell(itemID, quantity, note)
    local name = itemName(itemID)
    local quality
    if C_Item and C_Item.GetItemQualityByID then
        local ok, found = pcall(C_Item.GetItemQualityByID, itemID)
        if ok then quality = found end
    end
    if QUALITY[quality] then name = ("|cff%s%s|r"):format(QUALITY[quality], name) end
    if quantity and quantity > 1 then name = name .. (" x%d"):format(quantity) end
    if note then name = name .. " |cffff6060" .. note .. "|r" end
    return name
end

local function priceOrDash(copper)
    if not copper or copper <= 0 then return "-" end
    return ns.ShortMoney(copper)
end

local function usual(itemID)
    local record = ns.Data.Get(itemID)
    return record and record.marketValue or nil
end

local function whenText(stamp)
    local ago = math.max(0, time() - (stamp or 0))
    if ago < 3600 then return ("%d min ago"):format(math.max(1, math.floor(ago / 60))) end
    if ago < 86400 then return ("%d h ago"):format(math.floor(ago / 3600)) end
    return ("%d days ago"):format(math.floor(ago / 86400))
end

-- The cells of one row on the tabs other than Deals, keyed like LAYOUTS.
UI.TabCells = {
    sell = function(entry)
        local amount = entry.post < entry.quantity and ("%d of %d"):format(entry.post, entry.quantity) or nil
        local name = nameCell(entry.itemID, amount and 1 or entry.quantity,
            entry.stage == "failed" and entry.note or nil)
        if amount then name = name .. " " .. amount end
        return {
            name = name, price = ns.ShortMoney(entry.price), lowest = priceOrDash(entry.lowest),
            average = priceOrDash(entry.value), total = ns.ShortMoney(entry.total),
            sold = soldText(entry.sold),
        }
    end,
    craft = function(craft)
        local name = nameCell(craft.itemID, craft.amount ~= 1 and craft.amount or nil)
        if craft.extras > 0 then name = name .. (" |cff909090+%d not on AH|r"):format(craft.extras) end
        return {
            name = name, cost = ns.ShortMoney(craft.cost), income = ns.ShortMoney(craft.income),
            profit = money(craft.profit), sold = soldText(craft.sold), profession = craft.profession,
        }
    end,
    auctions = function(entry)
        local status
        if entry.sold then
            status = "|cff40e040Sold|r, " .. ns.Auctions.MailText(entry)
        elseif entry.stage == "cancelling" then
            status = "cancelling ..."
        elseif entry.stage == "failed" and entry.note then
            status = "|cffff6060" .. entry.note .. "|r"
        else
            local left = entry.timeLeft and (entry.timeLeft >= 3600
                and ("%d h left"):format(math.floor(entry.timeLeft / 3600))
                or ("%d min left"):format(math.max(1, math.floor(entry.timeLeft / 60)))) or ""
            status = entry.undercut and ("|cffff6060Undercut|r " .. left) or ("Listed " .. left)
        end
        local name = nameCell(entry.itemID, entry.quantity)
        if entry.character then
            name = name .. " |cff909090on " .. ns.Auctions.ShortName(entry.character) .. "|r"
        end
        return {
            name = name, price = ns.ShortMoney(entry.unit),
            lowest = priceOrDash(entry.lowest), average = priceOrDash(entry.usual), status = status,
        }
    end,
    shop = function(row)
        local live = row.stage == "ready" or row.stage == "confirm" or row.stage == "quoting" or row.stage == "sent"
        local note = row.stage == "failed" and row.note or nil
        if live and row.commodity and row.quantity < row.want then
            note = ("only %d of %d at your price"):format(row.quantity, row.want)
        end
        return {
            name = nameCell(row.itemID, nil, note),
            want = live and tostring(row.quantity) or tostring(row.want or 1),
            target = priceOrDash(row.target),
            price = priceOrDash(live and row.unitPrice or row.listed),
            average = priceOrDash(row.reference),
            listed = row.available and tostring(row.available) or "",
        }
    end,
    profit = function(sale)
        return {
            name = nameCell(sale.itemID, sale.quantity),
            cost = sale.cost and ns.ShortMoney(sale.cost) or "|cff909090not seen|r",
            net = ns.ShortMoney(sale.net),
            profit = sale.cost and money(sale.net - sale.cost) or "-",
            when = whenText(sale.t),
        }
    end,
}

-- What a row shows in place of its button on the other tabs.
local function tabStage(entry)
    if mode == "shop" then return UI.StageText(entry) end
    if mode == "sell" then
        if entry.stage == "sent" then return "posting ..." end
        if entry.stage == "posted" then return "|cff40e040posted|r" end
    end
    return ""
end

-- Starts a scan for the auto-scan setting when one is due. Never while a
-- deal is being checked or bought, so the list does not change under a
-- purchase. Returns true when a scan was started.
function UI.AutoScan()
    if mode ~= "deals" or not UI.IsShown() or not ns.Scanner.AutoDue() then return false end
    if ns.Buy.Active() then return false end
    for _, deal in ipairs(ns.Scanner.Deals()) do
        if deal.stage and deal.stage ~= "found" and deal.stage ~= "failed" and deal.stage ~= "sent" then
            return false
        end
    end
    return (ns.Scanner.Start(true))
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
    if key == "average" then return deal.average or deal.usual or deal.reference or -1 end
    return deal[key] or -1
end

-- The chosen sort is kept between scans and sessions.
local function saveSort()
    MagpieDB = MagpieDB or {}
    MagpieDB.dealSort = sortKey and { key = sortKey, down = sortDown } or nil
end

local function applySort()
    local key, down = sortKey, sortDown
    if not key then return end
    table.sort(ns.Scanner.Deals(), function(a, b)
        local left, right = sortValue(a, key), sortValue(b, key)
        if left ~= right then
            if down then return left > right end
            return left < right
        end
        if a.itemID ~= b.itemID then return a.itemID < b.itemID end
        return (a.unitPrice or 0) < (b.unitPrice or 0)
    end)
end

-- Sorts the deals by a column. The first click puts the biggest numbers on
-- top (names run A to Z), the second turns it round, and the third goes
-- back to Magpie's own order, best deal first. The sort stays on through
-- new scans until it is changed.
function UI.SortBy(key)
    local first = key ~= "name"
    if sortKey ~= key then
        sortKey, sortDown = key, first
    elseif sortDown == first then
        sortDown = not sortDown
    else
        sortKey, sortDown = nil, nil
        ns.Deals.Sort(ns.Scanner.Deals())
    end
    saveSort()
    applySort()
    offset = 0
    UI.Refresh()
    return sortKey, sortDown
end

-- Called after a scan: the new deals in the order the player chose.
function UI.Resort()
    if not sortKey and MagpieDB and type(MagpieDB.dealSort) == "table" then
        sortKey, sortDown = MagpieDB.dealSort.key, MagpieDB.dealSort.down
    end
    applySort()
end

function UI.Sorted() return sortKey, sortDown end

-- The arrow drawn after every Deals heading: dim pointing down on columns
-- not sorted by, bright and pointing the sort's way on the one that is.
local ARROW = "Interface\\Buttons\\UI-SortArrow"
function UI.SortMark(key)
    if sortKey == key then
        if sortDown then return (" |T%s:10:10:0:0:16:16:0:16:0:16:46:184:204|t"):format(ARROW) end
        return (" |T%s:10:10:0:0:16:16:0:16:16:0:46:184:204|t"):format(ARROW)
    end
    return (" |T%s:10:10:0:0:16:16:0:16:0:16:110:110:110|t"):format(ARROW)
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
    elseif mode == "craft" then
        return UI.crafts or {}, ns.Crafting.RowText, ns.Crafting.ButtonLabel, function(craft)
            ns.Crafting.Shop(craft)
            UI.SetMode("shop", true)
            return true
        end
    elseif mode == "shop" then
        return ns.Shop.Entries(), ns.Shop.RowText, UI.ButtonLabel, UI.Click
    elseif mode == "auctions" then
        return ns.Auctions.List(), ns.Auctions.RowText, ns.Auctions.ButtonLabel, function(entry)
            local ok, problem = ns.Auctions.Cancel(entry)
            if not ok and problem then ns.Print(problem .. ".") end
            return ok, problem
        end
    elseif mode == "profit" then
        return UI.sales or {}, ns.Ledger.RowText, ns.Ledger.ButtonLabel, function() return false end
    end
    return ns.Scanner.Deals(), UI.RowText, UI.ButtonLabel, UI.Click
end

function UI.Mode() return mode end

-- Switches between the deals list, the bags and the crafting flips. Looking
-- through the bags only reads them; the crafting list is plain arithmetic.
local MODES = { deals = true, sell = true, craft = true, shop = true, auctions = true, profit = true }

-- `keep` leaves the Shop tab showing what it already holds.
function UI.SetMode(wanted, keep)
    mode = MODES[wanted] and wanted or "deals"
    offset = 0
    if mode == "sell" then
        local found, problem = ns.Sell.Refresh()
        if not found then
            ns.Print(problem .. ".")
            mode = "deals"
        end
    elseif mode == "craft" then
        UI.crafts = ns.Crafting.List()
    elseif mode == "shop" then
        if not keep then ns.Shop.ShowList() end
    elseif mode == "auctions" then
        -- Opening the tab is the click that asks for the list.
        if ns.Scanner.IsOpen() then ns.Auctions.Refresh() end
    elseif mode == "profit" then
        UI.sales = ns.Ledger.Sales()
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
    elseif mode == "shop" then
        return ns.Shop.StatusLine()
    elseif mode == "auctions" then
        return ns.Auctions.StatusLine()
    elseif mode == "profit" then
        return ns.Ledger.StatusLine()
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
    local slow = scanner.Slow() > 0
        and (" %d slow sellers left out."):format(scanner.Slow()) or ""
    if scanner.Checked and scanner.Checked() > 0 then
        slow = slow .. (" %d checked, hidden."):format(scanner.Checked())
    end
    local sellMode = ns.settings.sellMode
    if sellMode == "quick" then
        prices = "Quick sell: profit relisting under the others now. " .. prices
    elseif sellMode == "hold" then
        prices = "Hold: profit at the 5-day average. " .. prices
    end
    return ("%s %d deals from %d items scanned %d min ago.%s"):format(prices,
        #scanner.Deals(), scanner.Seen(), math.floor((time() - scanner.ScannedAt()) / 60), slow)
end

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
        if mode ~= "deals" then
            -- The row's full text, in case the window cut it short.
            local _, rowText = current()
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(rowText(row.deal), 1, 1, 1, true)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Left-click to see every listing of it on the Buy tab.", 0.6, 0.6, 0.6)
        if mode == "deals" and row.deal.stale and not row.deal.rivals then
            GameTooltip:AddLine(("Now comes from the price file, %s old, and the listings have changed since. Press Check for the live price."):format(
                ns.Data.AgeText()), 0.6, 0.6, 0.6, true)
        end
        if mode == "deals" and row.deal.rivals then
            GameTooltip:AddLine(("Others are listed at %s. Quick assumes selling just under that; Hold waits for the 5-day average of %s."):format(
                ns.FormatMoney(row.deal.rivals), ns.FormatMoney(row.deal.usual or row.deal.reference)), 1, 0.69, 0.25, true)
        end
        if mode == "deals" and row.deal.kind == "market" and ns.Risk then
            for _, flag in ipairs(ns.Risk.Flags(row.deal.itemID, row.deal)) do
                GameTooltip:AddLine(flag.text, 1, 0.63, 0.25, true)
            end
        end
        if mode == "auctions" and row.deal.character then
            GameTooltip:AddLine(("This auction is on %s. Log in there to cancel it."):format(
                ns.Auctions.ShortName(row.deal.character)), 0.6, 0.6, 0.6, true)
        elseif mode == "auctions" and row.deal.undercut then
            GameTooltip:AddLine("To repost: Cancel sends it to your mailbox. Take it out and post it again from the Sell tab.", 1, 0.38, 0.38, true)
        end
        if mode == "deals" then
            GameTooltip:AddLine("Right-click to never see this item again.", 0.6, 0.6, 0.6)
        elseif mode == "shop" then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(ns.Shop.View() == "search" and "Right-click to add this to your list."
                or "Right-click to take this off your list.", 0.6, 0.6, 0.6)
        elseif mode == "craft" then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Materials: " .. ns.Crafting.MaterialsText(row.deal), 1, 1, 1, true)
        end
        GameTooltip:Show()
        if ns.Graph then ns.Graph.Show(GameTooltip, row.deal.itemID, UI.GraphMarks(row.deal)) end
    end)
end

-- The prices a row's graph draws across, for the tab it is on.
function UI.GraphMarks(entry)
    if mode == "deals" then
        return { price = entry.unitPrice, now = entry.now,
            average = entry.average or entry.usual or entry.reference }
    elseif mode == "sell" then
        return { price = entry.price, average = entry.value }
    elseif mode == "auctions" then
        return { price = entry.unit, average = entry.usual }
    elseif mode == "shop" then
        return { price = entry.unitPrice and entry.unitPrice > 0 and entry.unitPrice or nil,
            average = entry.reference }
    end
    return { average = usual(entry.itemID) }
end

UI.SELL_MODES = {
    { key = "quick", label = "Quick", width = 64,
      help = "Deals you can relist straight away just under the other listings up now." },
    { key = "hold", label = "Hold", width = 58,
      help = "Deals worth it if you wait to sell at the 5-day average." },
    { key = "both", label = "Both", width = 58,
      help = "Deals where either way pays. Profit is from the lower of the two prices." },
}

function UI.SellModeBoxes() return sellModeBar end

-- From the Quick / Hold / Both tick boxes, or /magpie mode.
function UI.SetSellMode(key)
    local valid = false
    for _, choice in ipairs(UI.SELL_MODES) do if choice.key == key then valid = true end end
    if not valid then return false end
    ns.settings.sellMode = key
    ns.Buy.Reset()
    if not ns.Scanner.Reevaluate() then UI.Refresh() end
    return true
end

local function build()
    local Skin = ns.Skin
    window = Skin.Window(WIDTH, 110 + ROWS * ROW_HEIGHT, "Magpie", savePosition)
    restorePosition()
    window:SetFrameStrata("HIGH")
    window:EnableMouseWheel(true)
    window:SetScript("OnMouseWheel", function(_, delta) UI.ScrollTo(offset - delta) end)

    scanButton = Skin.Button(window, 70)
    scanButton:SetPrimary(true)
    scanButton:SetPoint("TOPLEFT", window, "TOPLEFT", 12, -32)
    scanButton:SetText("Scan")
    local function startScan()
        ns.Buy.Reset()
        if mode ~= "deals" then UI.SetMode("deals") end
        local ok, problem = ns.Scanner.Start()
        if not ok then ns.Print(problem .. ".") end
    end
    scanButton:SetScript("OnClick", startScan)

    -- The auto-scan setting: once a second while this window is on screen,
    -- see whether another scan is due. A hidden window runs nothing.
    local pulse, waited = CreateFrame("Frame", nil, window), 0
    pulse.autoScan = true
    pulse:SetScript("OnUpdate", function(_, elapsed)
        waited = waited + (elapsed or 0)
        if waited < 1 then return end
        waited = 0
        UI.AutoScan()
    end)

    -- On the Deals tab: scan again for a fresh list of deals.
    refreshButton = Skin.Button(window, 80)
    refreshButton:SetPoint("TOPRIGHT", window, "TOPRIGHT", -12, -32)
    refreshButton:SetText("Refresh")
    refreshButton:SetScript("OnClick", startScan)
    UI.refreshButton = refreshButton

    -- On the Deals tab: which way the player sells, which decides what
    -- counts as a deal and the profit shown.
    -- Game-style tick boxes, so they read as a choice rather than actions;
    -- only one is ticked at a time.
    sellModeBar = {}
    local right = refreshButton
    for i = #UI.SELL_MODES, 1, -1 do
        local choice = UI.SELL_MODES[i]
        local box = CreateFrame("CheckButton", nil, window)
        box:SetSize(22, 22)
        box:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
        box:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
        box:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
        box:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
        local text = Skin.Text(box, 12)
        text:SetPoint("LEFT", box, "RIGHT", 0, 1)
        text:SetText(choice.label)
        -- The word is part of the box: clicking it ticks the box too.
        if box.SetHitRectInsets then box:SetHitRectInsets(0, -(choice.width - 22), 0, 0) end
        box:SetPoint("RIGHT", right, "LEFT", -(choice.width - 22) - (right == refreshButton and 8 or 2), 0)
        box:SetScript("OnClick", function()
            UI.SetSellMode(choice.key)
            UI.Refresh() -- a click on the ticked one leaves it ticked
        end)
        box:SetScript("OnEnter", function(self)
            if not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:AddLine(choice.label .. " sell")
            GameTooltip:AddLine(choice.help, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        box:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
        box.choice = choice.key
        sellModeBar[choice.key] = box
        right = box
    end

    local previous = scanButton
    for _, tab in ipairs({ { "deals", "Deals" }, { "shop", "Shop" }, { "sell", "Sell" },
        { "auctions", "Auctions" }, { "craft", "Craft" }, { "profit", "Profit" } }) do
        local button = Skin.Button(window, 66)
        button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
        button:SetText(tab[2])
        button:SetScript("OnClick", function() UI.SetMode(tab[1]) end)
        modeButtons[tab[1]] = button
        previous = button
    end

    statusText = Skin.Text(window, 12, "muted")
    statusText:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", 12, 8)
    statusText:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -12, 8)
    statusText:SetJustifyH("LEFT")
    if statusText.SetWordWrap then statusText:SetWordWrap(false) end

    -- The Shop tab's search box, list button and back button sit where
    -- the column headings are on the Deals tab.
    local box = CreateFrame("EditBox", nil, window)
    box:SetSize(200, ROW_HEIGHT - 4)
    box:SetPoint("TOPLEFT", window, "TOPLEFT", 14, -56)
    box:SetAutoFocus(false)
    pcall(box.SetFontObject, box, "GameFontHighlightSmall")
    if box.SetTextInsets then box:SetTextInsets(4, 4, 0, 0) end
    local boxFill = box:CreateTexture(nil, "BACKGROUND")
    boxFill:SetAllPoints()
    boxFill:SetColorTexture(0.04, 0.05, 0.06, 1)
    Skin.Border(box)
    local function search()
        local ok, problem = ns.Shop.Search(box:GetText())
        if not ok then ns.Print(problem .. ".") end
        box:ClearFocus()
    end
    box:SetScript("OnEnterPressed", search)
    box:SetScript("OnEscapePressed", function() box:ClearFocus() end)
    local find = Skin.Button(window, 60, ROW_HEIGHT - 4)
    find:SetPoint("LEFT", box, "RIGHT", 6, 0)
    find:SetText("Search")
    find:SetScript("OnClick", search)
    local listButton = Skin.Button(window, 200, ROW_HEIGHT - 4)
    listButton:SetPoint("LEFT", find, "RIGHT", 6, 0)
    listButton:SetScript("OnClick", function()
        -- From search results it goes back to the list; from the list, on to the next one.
        if ns.Shop.View() == "search" then ns.Shop.ShowList() else ns.Shop.Next() end
    end)
    shopBar = { box = box, find = find, list = listButton }

    -- Column headings, one set per tab. Clicking a Deals heading sorts by it.
    for name, layout in pairs(LAYOUTS) do
        headers[name] = {}
        local x = 12 + ROW_HEIGHT + 2
        for _, column in ipairs(layout) do
            local header = CreateFrame("Button", nil, window)
            header:SetSize(column.width, ROW_HEIGHT - 4)
            header:SetPoint("TOPLEFT", window, "TOPLEFT", x, -54)
            header.label = Skin.Text(header, 11, "muted")
            header.label:SetAllPoints()
            header.label:SetJustifyH(column.align)
            header.label:SetText(column.title)
            if name == "deals" then
                header:SetScript("OnClick", function() UI.SortBy(column.key) end)
                header:SetScript("OnEnter", function()
                    if not GameTooltip then return end
                    pcall(function()
                        GameTooltip:SetOwner(header, "ANCHOR_TOP")
                        GameTooltip:SetText("Sort by " .. column.title)
                        GameTooltip:AddLine("Click: highest first. Again: lowest first. A third time: best deals first.", 0.8, 0.8, 0.8, true)
                        GameTooltip:AddLine("The sort stays on for new scans.", 0.6, 0.6, 0.6, true)
                        GameTooltip:Show()
                    end)
                end)
                header:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
            end
            header:Hide()
            headers[name][column.key] = header
            column.x = x
            x = x + column.width + 6
        end
    end

    -- The scroll bar beside the rows. Dragging it or turning the mouse
    -- wheel moves the list.
    scrollBar = CreateFrame("Slider", nil, window)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetWidth(SCROLL_WIDTH)
    scrollBar:SetPoint("TOPRIGHT", window, "TOPRIGHT", -12, -56 - ROW_HEIGHT)
    scrollBar:SetMinMaxValues(0, 0)
    scrollBar:SetValueStep(1)
    if scrollBar.SetObeyStepOnDrag then scrollBar:SetObeyStepOnDrag(true) end
    local track = scrollBar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(0.12, 0.14, 0.17, 1)
    local thumb = scrollBar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(0.18, 0.72, 0.80, 1)
    thumb:SetSize(SCROLL_WIDTH - 6, 36)
    scrollBar:SetThumbTexture(thumb)
    scrollBar:SetScript("OnValueChanged", function(_, value)
        local wanted = math.floor((tonumber(value) or 0) + 0.5)
        if wanted ~= offset then UI.ScrollTo(wanted) end
    end)

    for index = 1, MAX_ROWS do
        local row = CreateFrame("Frame", nil, window)
        row:SetSize(WIDTH - 24 - SCROLL_WIDTH - 6, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", window, "TOPLEFT", 12, -56 - index * ROW_HEIGHT)
        if index % 2 == 0 then
            local stripe = row:CreateTexture(nil, "BACKGROUND")
            stripe:SetAllPoints()
            stripe:SetColorTexture(1, 1, 1, 0.03)
        end
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)
        row.icon:SetPoint("LEFT", row, "LEFT", 0, 0)
        if row.icon.SetTexCoord then row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
        row.button = Skin.Button(row, BUTTON_WIDTH, ROW_HEIGHT - 4)
        row.button:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        -- On the Sell tab: fewer or more of the stack. Shift moves five at a time.
        row.more = Skin.Button(row, 18, ROW_HEIGHT - 4)
        row.more:SetPoint("RIGHT", row.button, "LEFT", -4, 0)
        row.more:SetText("+")
        row.less = Skin.Button(row, 18, ROW_HEIGHT - 4)
        row.less:SetPoint("RIGHT", row.more, "LEFT", -2, 0)
        row.less:SetText("-")
        local function amount(direction)
            if row.deal and mode == "sell" then
                local many = IsShiftKeyDown and IsShiftKeyDown() and 5 or 1
                ns.Sell.Adjust(row.deal, direction * many)
            end
        end
        row.more:SetScript("OnClick", function() amount(1) end)
        row.less:SetScript("OnClick", function() amount(-1) end)
        row.state = Skin.Text(row, 11, "muted")
        row.state:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        -- One set of cells per tab; only the current tab's are filled in.
        row.tabCells = {}
        for name, layout in pairs(LAYOUTS) do
            row.tabCells[name] = {}
            for _, column in ipairs(layout) do
                local cell = Skin.Text(row, 12)
                cell:SetPoint("LEFT", row, "LEFT", column.x - 12, 0)
                cell:SetWidth(column.width)
                cell:SetJustifyH(column.align)
                if cell.SetWordWrap then cell:SetWordWrap(false) end
                row.tabCells[name][column.key] = cell
            end
        end
        row.cells = row.tabCells.deals
        row.button:SetScript("OnClick", function()
            if row.deal then
                local _, _, _, click = current()
                click(row.deal)
            end
        end)
        row:EnableMouse(true)
        -- Right-click a deal to stop seeing that item.
        row:SetScript("OnMouseUp", function(_, pressed)
            if not row.deal then return end
            if pressed == "LeftButton" then
                local ok, problem = UI.Browse(row.deal)
                if not ok and problem then ns.Print(problem .. ".") end
                return
            end
            if pressed ~= "RightButton" then return end
            if mode == "deals" then
                ns.Scanner.Skip(row.deal)
            elseif mode == "shop" then
                ns.Shop.RightClick(row.deal)
            end
        end)
        row:SetScript("OnEnter", function() showTooltip(row) end)
        row:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
            if ns.Graph then ns.Graph.Hide() end
        end)
        rows[index] = row
    end
end

local function drawHeaders()
    for name, layout in pairs(LAYOUTS) do
        for _, column in ipairs(layout) do
            local header = headers[name] and headers[name][column.key]
            if header then
                if name == mode then
                    local mark = ""
                    if name == "deals" then mark = UI.SortMark(column.key) end
                    header.label:SetText(column.title .. mark)
                    -- The heading sorted by stands out in the accent colour.
                    if header.label.SetTextColor then
                        if name == "deals" and sortKey == column.key then
                            header.label:SetTextColor(0.18, 0.72, 0.8)
                        else
                            header.label:SetTextColor(0.55, 0.6, 0.67)
                        end
                    end
                    header:Show()
                else
                    header:Hide()
                end
            end
        end
    end
    if shopBar then
        for _, part in pairs(shopBar) do
            if mode == "shop" then part:Show() else part:Hide() end
        end
        shopBar.list:SetText(ns.Shop.View() == "search" and ("Back to list: " .. ns.Shop.Active())
            or ("List: " .. ns.Shop.Active() .. " (next)"))
    end
    for name, button in pairs(modeButtons) do
        button:SetActive(name == mode)
    end
    if sellModeBar then
        local current = ns.settings.sellMode or "both"
        for key, button in pairs(sellModeBar) do
            if mode == "deals" then button:Show() else button:Hide() end
            button:SetChecked(key == current)
            button.checked = key == current
        end
    end
    if refreshButton then
        if mode == "deals" and not ns.Scanner.IsScanning() then refreshButton:Show() else refreshButton:Hide() end
    end
end

-- Moves the list so that entry `wanted + 1` is the first row shown.
function UI.ScrollTo(wanted)
    local last = math.max(0, #(current()) - visibleRows())
    offset = math.max(0, math.min(last, math.floor(tonumber(wanted) or 0)))
    UI.Refresh()
    return offset
end

function UI.Offset() return offset end

function UI.Refresh()
    if not window or not window:IsShown() then return end
    local status = UI.StatusLine()
    if mode == "deals" and ns.settings and ns.settings.autoScan then
        status = status .. "  Auto-scan is on."
    end
    statusText:SetText(status)
    drawHeaders()
    local entries, rowText, buttonLabel = current()
    local shown = visibleRows()
    local last = math.max(0, #entries - shown)
    offset = math.max(0, math.min(offset, last))
    if scrollBar then
        scrollBar:SetHeight(shown * ROW_HEIGHT)
        scrollBar:SetMinMaxValues(0, last)
        scrollBar:SetValue(offset)
        if last > 0 then scrollBar:Show() else scrollBar:Hide() end
    end
    for index, row in ipairs(rows) do
        local entry = index <= shown and entries[index + offset] or nil
        row.deal = entry
        if entry then
            local icon
            if C_Item and C_Item.GetItemIconByID then
                local ok, found = pcall(C_Item.GetItemIconByID, entry.itemID)
                if ok then icon = found end
            end
            row.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            local cells = mode == "deals" and UI.Cells(entry) or UI.TabCells[mode](entry)
            for name, set in pairs(row.tabCells) do
                for key, cell in pairs(set) do cell:SetText(name == mode and (cells[key] or "") or "") end
            end
            row.state:SetText(mode == "deals" and UI.StageText(entry) or tabStage(entry))
            local stack = mode == "sell" and entry.quantity > 1
                and (entry.stage == "found" or entry.stage == "failed")
            if stack then
                row.less:Show()
                row.more:Show()
            else
                row.less:Hide()
                row.more:Hide()
            end
            local label = buttonLabel(entry)
            if label then
                row.button:SetText(label)
                row.button:SetPrimary(mode ~= "auctions" and mode ~= "craft"
                    and (entry.stage == "ready" or entry.stage == "confirm"))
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

-- The auction house window, once the game has loaded it.
local function auctionHouse()
    local frame = rawget(_G, "AuctionHouseFrame")
    if frame and frame.IsShown and frame:IsShown() then return frame end
    return nil
end

-- Lays the window over the auction house's panels, below its title bar and
-- above its tabs, like the page of one of its tabs.
local function dock(frame)
    window:SetParent(frame)
    window:ClearAllPoints()
    window:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, -22)
    window:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
    -- Parenting takes on the auction house's layer; lift it back above the
    -- auction house's own panels so none of them show through.
    window:SetFrameStrata("HIGH")
    if window.SetFrameLevel and frame.GetFrameLevel then
        window:SetFrameLevel((frame:GetFrameLevel() or 0) + 100)
    end
    window:SetMovable(false)
    docked = true
end

local function undock()
    if not docked then return end
    docked = false
    window:SetParent(UIParent)
    window:SetFrameStrata("HIGH")
    window:SetMovable(true)
    window:ClearAllPoints()
    window:SetSize(WIDTH, 110 + ROWS * ROW_HEIGHT)
    restorePosition()
end

-- Marks the Magpie tab as the chosen one, or takes the mark off.
local function selectTab(on)
    if not ahTab then return end
    if ahTab.SetActive then
        ahTab:SetActive(on)
    else
        local mark = on and PanelTemplates_SelectTab or PanelTemplates_DeselectTab
        if mark then pcall(mark, ahTab) end
    end
end

-- Hides the window when any other tab of the auction house is clicked.
local function onOtherTab()
    if docked and window and window:IsShown() then
        window:Hide()
        selectTab(false)
    end
end

local tabHolder -- a frame of Magpie's own that its tab is made inside

-- Every tab hanging under the auction house: the game's own, and those other
-- addons add (Auctionator keeps its tabs in a frame of its own, so the
-- game's list alone misses them). Found by where they sit on screen.
local function bottomTabs(frame)
    local found, seen = {}, {}
    local function add(tab)
        if tab and tab ~= ahTab and not seen[tab] then
            seen[tab] = true
            found[#found + 1] = tab
        end
    end
    if type(frame.Tabs) == "table" then
        for _, tab in ipairs(frame.Tabs) do add(tab) end
    end
    local bottom = frame.GetBottom and frame:GetBottom()
    if type(bottom) ~= "number" then return found end
    local function look(parent, depth)
        if not parent.GetChildren then return end
        for _, child in ipairs({ parent:GetChildren() }) do
            if child ~= window and child ~= ahTab and child ~= tabHolder and child.IsShown and child:IsShown() then
                local kind = child.GetObjectType and child:GetObjectType()
                local top = child.GetTop and child:GetTop()
                if kind == "Button" then
                    if type(top) == "number" and top <= bottom + 10 and top >= bottom - 40 then add(child) end
                elseif depth < 2 then
                    look(child, depth + 1)
                end
            end
        end
    end
    pcall(look, frame, 1)
    return found
end

local hooked = {}

-- Puts the Magpie tab after the last tab there is, and listens for clicks
-- on the others. Runs again a moment after the auction house opens, because
-- other addons add their tabs at the same moment.
local function placeTab(frame)
    if not ahTab then return end
    local tabs = bottomTabs(frame)
    local last, edge
    for _, tab in ipairs(tabs) do
        if not hooked[tab] and tab.HookScript then
            hooked[tab] = true
            pcall(tab.HookScript, tab, "OnClick", onOtherTab)
        end
        local right = tab.GetRight and tab:GetRight()
        if type(right) == "number" then
            if not edge or right > edge then last, edge = tab, right end
        elseif not edge then
            last = tab
        end
    end
    -- The same gap the game leaves between its own tabs.
    local gap = 1
    local own = type(frame.Tabs) == "table" and frame.Tabs or {}
    if own[1] and own[2] and own[1].GetRight and own[2].GetLeft then
        local right, left = own[1]:GetRight(), own[2]:GetLeft()
        if type(right) == "number" and type(left) == "number" then gap = left - right end
    end
    -- The tab is fixed to the auction house itself at the spot worked out
    -- above, never to another tab. Other addons fix their tabs to one
    -- another, and joining that chain can make every tab in it vanish.
    local x, y = 20, 2
    local left, bottom = frame.GetLeft and frame:GetLeft(), frame.GetBottom and frame:GetBottom()
    local top = last and last.GetTop and last:GetTop()
    if edge and type(left) == "number" then x = edge - left + gap end
    if type(top) == "number" and type(bottom) == "number" then y = top - bottom end
    ahTab:ClearAllPoints()
    ahTab:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", x, y)
    ahTab.after, ahTab.x, ahTab.y = last, x, y
end

-- The game's tab template adds every tab made from it to the auction
-- house's own list of tabs. Magpie's tab must not be in that list: the game
-- and other addons take its last entry to be one of the game's tabs.
local function leaveGameTabs(frame, tab)
    if type(frame.Tabs) ~= "table" then return end
    for index = #frame.Tabs, 1, -1 do
        if frame.Tabs[index] == tab then table.remove(frame.Tabs, index) end
    end
end

-- A "Magpie" tab under the auction house, made from the game's own tab
-- template so it looks like the others. The game's list of tabs is left alone.
local function addTab(frame)
    if not ahTab then
        local tab
        for _, template in ipairs({ "AuctionHouseFrameTabTemplate", "PanelTabButtonTemplate",
            "CharacterFrameTabTemplate", "CharacterFrameTabButtonTemplate" }) do
            -- Made inside a holder of Magpie's own, so the template adds it to
            -- the holder's list of tabs and not the auction house's.
            tabHolder = tabHolder or CreateFrame("Frame", nil, frame)
            local ok, made = pcall(CreateFrame, "Button", nil, tabHolder, template)
            if ok and made then
                tab = made
                leaveGameTabs(frame, tab)
                break
            end
        end
        if tab then
            tab:SetText("Magpie")
            if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, tab, 0) end
            if PanelTemplates_DeselectTab then pcall(PanelTemplates_DeselectTab, tab) end
        else
            -- No tab template in this client: a flat button in the same place.
            tab = ns.Skin.Button(frame, 90, 28)
            tab:SetText("Magpie")
        end
        tab:SetScript("OnClick", function()
            if docked and UI.IsShown() then return end
            UI.Show()
        end)
        ahTab = tab
    end
    leaveGameTabs(frame, ahTab)
    ahTab:Show()
    placeTab(frame)
    if C_Timer and C_Timer.After then
        C_Timer.After(0.5, function() pcall(placeTab, frame) end)
    end
end

-- Puts the window inside the auction house when that is open and wanted,
-- and back on its own otherwise.
function UI.Place()
    if not window then return false end
    local frame = ns.settings and ns.settings.dockInAuctionHouse and auctionHouse()
    if frame then
        pcall(addTab, frame)
        dock(frame)
    else
        undock()
    end
    return docked
end

-- From a click on a row: shows the game's own Buy page with every listing
-- of exactly that item. It only searches.
function UI.Browse(entry)
    local frame = auctionHouse()
    if not frame then return false, "open the auction house first" end
    -- A scan still asking for pages would have the game drop the search
    -- and leave the scan's rows up, so it is stopped first.
    if ns.Scanner.IsScanning() then ns.Scanner.OnOtherSearch() end
    -- The game's own page for one item, opened by its item key: the exact
    -- item, never others whose names match the words.
    local key = entry.itemKey
    if not key and C_AuctionHouse and C_AuctionHouse.MakeItemKey then
        local ok, made = pcall(C_AuctionHouse.MakeItemKey, entry.itemID)
        if ok and type(made) == "table" then key = made end
    end
    if key and frame.SelectBrowseResult then
        if docked then UI.Hide() end
        if pcall(frame.SelectBrowseResult, frame, { itemKey = key }) then return true end
    end
    local name = ns.ItemName(entry.itemID)
    if not name then return false, "the game has not sent that item's name yet, try again" end
    local bar = frame.SearchBar
    if not (bar and bar.SetSearchText and bar.StartSearch) then
        return false, "this auction house has no search box Magpie can use"
    end
    if docked then UI.Hide() end
    -- Back to the game's Buy page: by its own switch, or its first tab.
    local modes = rawget(_G, "AuctionHouseFrameDisplayMode")
    local switched = modes and modes.Buy and frame.SetDisplayMode
        and pcall(frame.SetDisplayMode, frame, modes.Buy)
    if not switched and type(frame.Tabs) == "table" and frame.Tabs[1] and frame.Tabs[1].Click then
        pcall(frame.Tabs[1].Click, frame.Tabs[1])
    end
    local ok = pcall(function()
        bar:SetSearchText(name)
        bar:StartSearch()
    end)
    if not ok then return false, "the game refused the search" end
    return true
end

function UI.IsDocked() return docked end
function UI.AuctionTab() return ahTab end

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
    UI.Place()
    window:Show()
    if docked then selectTab(true) end
    ns.Scanner.Returned()
    UI.Refresh()
    UI.AutoScan()
    return true
end

function UI.IsShown()
    return window ~= nil and window:IsShown() == true
end

function UI.Hide()
    if window then window:Hide() end
    if docked then selectTab(false) end
end

function UI.Toggle()
    if window and window:IsShown() then UI.Hide() else UI.Show() end
end

ns.Scanner.OnChange(function(what)
    if what == "open" then
        -- Inside the auction house Magpie waits behind its tab, leaving the
        -- game's own Buy page in front until the tab is clicked.
        local frame = ns.settings and ns.settings.dockInAuctionHouse and auctionHouse()
        if frame then
            local ok, problem = pcall(addTab, frame)
            if not ok then ns.Print("could not add the Magpie tab (" .. tostring(problem) .. "). /magpie still opens it.") end
        elseif ns.settings and ns.settings.showWithAuctionHouse then
            UI.Show()
        end
    elseif what == "closed" then
        UI.Hide()
        if window then undock() end
    else
        if what == "scan" then
            offset = 0
            UI.Resort()
            -- Names arrive from the server a moment after they are first asked for.
            if C_Timer and C_Timer.After then C_Timer.After(1.5, UI.Refresh) end
        end
        UI.Refresh()
    end
end)
