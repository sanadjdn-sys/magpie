-- The deals window: a Scan button and a list of deals, each with one button
-- that moves it a step forward (Check, then Buy, then Confirm for stackable
-- goods). Every step needs its own click.

local _, ns = ...

local UI = {}
ns.UI = UI

local ROWS = 12      -- rows shown in the floating window
local MAX_ROWS = 20  -- rows built, for when the window sits in the taller auction house
local ROW_HEIGHT = 26
local WIDTH = 800
local SCROLL_WIDTH = 6
local BUTTON_WIDTH = 120

-- The window is five bands, top to bottom: title, tabs, the open tab's
-- controls, column headings over the rows, and a status bar.
local TABS, TOOLBAR, HEAD, FOOT = 30, 40, 22, 26
-- How much of the title strip's left end is left empty inside the auction
-- house, for the portrait there (about 62 wide, reaching 22 into the window).
local PORTRAIT_NOTCH = 70
local TOP = ns.Skin.TITLE + 2 + TABS + TOOLBAR + HEAD -- where the first row starts
local CHROME = TOP + FOOT + 4                         -- everything that is not rows
local HEIGHT = CHROME + ROWS * ROW_HEIGHT

-- The columns of the deals list. `width` is in pixels. `money` cells get
-- their g, s and c coloured; `pill` draws a block behind the cell; `bar`
-- leaves room after the number for a short speed bar.
local COLUMNS = {
    { key = "name", title = "Item", width = 162, align = "LEFT" },
    { key = "price", title = "Price", width = 58, align = "RIGHT", money = true },
    { key = "now", title = "Now", width = 58, align = "RIGHT", money = true },
    { key = "average", title = "5-day", width = 58, align = "RIGHT", money = true },
    { key = "off", title = "Off", width = 44, align = "CENTER", pill = true },
    { key = "quick", title = "Quick", width = 58, align = "RIGHT" },
    { key = "hold", title = "Hold", width = 58, align = "RIGHT" },
    { key = "sold", title = "Sells/day", width = 72, align = "RIGHT", bar = true },
}
UI.Columns = COLUMNS

-- The other tabs' columns. Every tab is a table of the same kind, so each
-- row reads the same way: the item first, numbers lined up on the right.
local LAYOUTS = {
    deals = COLUMNS,
    sell = {
        { key = "name", title = "Item", width = 200, align = "LEFT" },
        { key = "price", title = "Post at", width = 64, align = "RIGHT", money = true },
        { key = "lowest", title = "Lowest", width = 64, align = "RIGHT", money = true },
        { key = "average", title = "5-day", width = 64, align = "RIGHT", money = true },
        { key = "total", title = "Total", width = 70, align = "RIGHT", money = true },
        { key = "sold", title = "Sells/day", width = 72, align = "RIGHT", bar = true },
    },
    craft = {
        { key = "name", title = "Item", width = 210, align = "LEFT" },
        { key = "cost", title = "Materials", width = 70, align = "RIGHT", money = true },
        { key = "income", title = "Sells for", width = 70, align = "RIGHT", money = true },
        { key = "profit", title = "Profit", width = 64, align = "RIGHT" },
        { key = "sold", title = "Sells/day", width = 72, align = "RIGHT", bar = true },
        { key = "profession", title = "Profession", width = 90, align = "LEFT" },
    },
    auctions = {
        { key = "name", title = "Item", width = 220, align = "LEFT" },
        { key = "price", title = "Your price", width = 70, align = "RIGHT", money = true },
        { key = "lowest", title = "Lowest", width = 64, align = "RIGHT", money = true },
        { key = "average", title = "5-day", width = 64, align = "RIGHT", money = true },
        { key = "status", title = "Status", width = 160, align = "LEFT" },
    },
    shop = {
        { key = "name", title = "Item", width = 230, align = "LEFT" },
        { key = "want", title = "Want", width = 40, align = "RIGHT" },
        { key = "target", title = "Your max", width = 64, align = "RIGHT", money = true },
        { key = "price", title = "Lowest", width = 64, align = "RIGHT", money = true },
        { key = "average", title = "5-day", width = 64, align = "RIGHT", money = true },
        { key = "listed", title = "Listed", width = 50, align = "RIGHT" },
    },
    profit = {
        { key = "name", title = "Item", width = 240, align = "LEFT" },
        { key = "cost", title = "Bought", width = 70, align = "RIGHT", money = true },
        { key = "net", title = "Sold for", width = 70, align = "RIGHT", money = true },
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

local window, statusText, statusDot, scanLine, scanButton, scrollBar, shopBar, sellModeBar, checkAllButton
local purseText, dealHint, tabHint, autoLabel, autoSwitch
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
    return math.max(1, math.min(MAX_ROWS, math.floor((height - CHROME) / ROW_HEIGHT)))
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

-- How far under the going price a deal is, as a share: against the other
-- listings for Quick, against the 5-day average for Hold, and the smaller
-- of the two for Both. This is the one Off column.
function UI.OffShare(deal)
    local offAvg = deal.offAvg
    if offAvg == nil then offAvg = deal.discount end
    if deal.kind ~= "market" then return offAvg end
    local sellMode = ns.settings and ns.settings.sellMode or "both"
    if sellMode == "quick" then return deal.offNow or offAvg end
    if sellMode == "hold" or not deal.offNow then return offAvg end
    if not offAvg then return deal.offNow end
    return math.min(deal.offNow, offAvg)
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
        name = name .. " |cff8a95a6(vendor it)|r"
    elseif deal.kind == "watch" then
        name = name .. " |cff5cd9e8(watched)|r"
    elseif deal.variants and deal.variants > 1 then
        name = name .. " |cffa7b0ff(check stats)|r"
    end
    if deal.kind == "market" and ns.Risk then name = name .. ns.Risk.Tag(ns.Risk.Flags(deal.itemID, deal)) end
    if deal.stage == "failed" and deal.note then
        name = name .. " |cffff6060" .. deal.note .. "|r"
    elseif deal.passed and deal.stage == "found" then
        name = name .. " |cff40e040checked|r"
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
        off = ("%d%%"):format(percent(UI.OffShare(deal) or 0)),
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
-- The game's own page for buying one item is open. A scan's search would
-- replace the listings it shows, and the game then answers "Item not found"
-- when the player tries to buy one, so the auto-scan waits until it closes.
function UI.GameBuyPageShown()
    local frame = rawget(_G, "AuctionHouseFrame")
    if type(frame) ~= "table" then return false end
    for _, name in ipairs({ "ItemBuyFrame", "CommoditiesBuyFrame" }) do
        local page = frame[name]
        if type(page) == "table" and page.IsVisible and page:IsVisible() then return true end
    end
    return false
end

function UI.AutoScan()
    if mode ~= "deals" or not UI.IsShown() or not ns.Scanner.AutoDue() then return false end
    -- Only a deal the player is in the middle of holds it back, and only
    -- for a short while (Buy.HOLD_SECONDS).
    if ns.Buy.HoldsScan() then return false end
    -- Docked, Magpie lies over that page and nobody can buy on it, so only
    -- the floating window waits for it. (The page stays "visible" under the
    -- docked window after a row click, which held the auto-scan back for good.)
    if not docked and UI.GameBuyPageShown() then return false end
    ns.Buy.Reset(true)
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
    if key == "off" then return UI.OffShare(deal) or -1 end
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
    -- A click on a row takes over from a Check all that is still going.
    if ns.Buy.StopAll then ns.Buy.StopAll() end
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

-- What the auto-scan is doing, for the end of the Deals status line, so a
-- stopped auto-scan says why. Empty while it is off.
function UI.AutoNote()
    if not (ns.settings and ns.settings.autoScan) then return "" end
    local why
    if ns.Buy.CheckingAll() then
        why = "waiting for Check all"
    elseif ns.Buy.HoldsScan() then
        why = "waiting for your Buy click"
    elseif not docked and UI.GameBuyPageShown() then
        why = "waiting: close the game's buy page"
    else
        why = ns.Scanner.AutoWait and ns.Scanner.AutoWait() or "starting"
    end
    return " Auto-scan " .. why .. "."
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
            return "Pick your professions under Settings, on the Crafting page."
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
    local checkingAt, checkingOf = ns.Buy.CheckingAll()
    if checkingAt then
        return ("Checking every deal: %d of %d. Click a row or Stop to end it."):format(checkingAt, checkingOf)
    end
    if scanner.IsScanning() then
        local found = scanner.FoundSoFar and scanner.FoundSoFar() or 0
        if scanner.IsPaused and scanner.IsPaused() then
            return ("Scan paused at page %d for your click. It carries on by itself, or press Scan."):format(scanner.Pages())
        end
        if found > 0 then
            return ("Scanning, page %d ... %d deals so far."):format(scanner.Pages(), found)
        end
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
        and (ns.settings.skipSlow ~= false and " %d slow sellers left out." or " %d slow sellers shown."):format(scanner.Slow()) or ""
    if scanner.Checked and scanner.Checked() > 0 then
        slow = slow .. (" %d checked, hidden."):format(scanner.Checked())
    end
    if scanner.Lossy and scanner.Lossy() > 0 then
        slow = slow .. (" %d hold-only, left out."):format(scanner.Lossy())
    end
    local sellMode = ns.settings.sellMode
    if sellMode == "quick" then
        prices = "Quick sell: profit relisting under the others now. " .. prices
    elseif sellMode == "hold" then
        prices = "Hold: profit at the 5-day average. " .. prices
    end
    return ("%s %d deals from %d items scanned %d min ago.%s%s"):format(prices,
        #scanner.Deals(), scanner.Seen(), math.floor((time() - scanner.ScannedAt()) / 60), slow,
        UI.AutoNote())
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
        if mode == "deals" and row.deal.checkedNow and not row.deal.rivals then
            GameTooltip:AddLine("Now is the live price your last Check found. It is kept until you log out or reload.",
                0.6, 0.6, 0.6, true)
        end
        if mode == "deals" and row.deal.kind == "market" and row.deal.offNow then
            local offAvg = row.deal.offAvg or row.deal.discount
            GameTooltip:AddLine(("%d%% under the other listings, %d%% under the 5-day average."):format(
                percent(row.deal.offNow), percent(offAvg or 0)), 0.6, 0.6, 0.6, true)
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
      help = "Quick flips, and holds that would not lose money sold now. Profit is from the lower of the two prices." },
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

-- The tabs along the top, in order, with the width each starts at.
local TAB_LIST = {
    { "deals", "Deals", 70 }, { "shop", "Shop", 62 }, { "sell", "Sell", 56 },
    { "auctions", "Auctions", 86 }, { "craft", "Craft", 62 }, { "profit", "Profit", 64 },
}

-- One line under the tabs saying what the open tab's button does.
local TAB_HINTS = {
    sell = "Sell hands one stack to the game's Sell page with the price filled in. You press Post there.",
    auctions = "Cancel sends an auction back to your mailbox. Auctions on other characters are listed too.",
    craft = "Shop materials puts a recipe's materials on your Shop list.",
    profit = "Real profit from the flips you bought and sold, after the auction house's cut.",
}

-- The colour of the frame round an item's icon, by quality.
local QUALITY_FRAME = {
    [0] = { 0.42, 0.42, 0.42 }, [1] = { 0.62, 0.65, 0.70 }, [2] = { 0.12, 1.00, 0.00 },
    [3] = { 0.00, 0.44, 0.87 }, [4] = { 0.64, 0.21, 0.93 }, [5] = { 1.00, 0.50, 0.00 },
}

local function itemQuality(itemID)
    if C_Item and C_Item.GetItemQualityByID then
        local ok, found = pcall(C_Item.GetItemQualityByID, itemID)
        if ok then return found end
    end
    return nil
end

-- How full the speed bar beside Sells/day is, from 0 to 1. The scale is
-- stretched at the slow end so 1 a day and 10 a day look different.
function UI.SpeedShare(sold)
    sold = tonumber(sold)
    if not sold or sold <= 0 then return 0 end
    return math.min(1, math.log(1 + sold) / math.log(501))
end

-- The count shown beside each tab's name: { text, tone }. Deals found by
-- the last scan, things in the bags worth posting, and the player's
-- auctions, in red when any is undercut.
function UI.TabCounts()
    local counts = {}
    if ns.Scanner.ScannedAt() and #ns.Scanner.Deals() > 0 then
        counts.deals = { tostring(#ns.Scanner.Deals()) }
    end
    local ok, list = pcall(ns.Sell.List)
    if ok and type(list) == "table" and #list > 0 then counts.sell = { tostring(#list) } end
    local found, total, undercut = pcall(ns.Auctions.Counts)
    if found and type(total) == "number" then
        if (undercut or 0) > 0 then
            counts.auctions = { undercut .. " undercut", "bad" }
        elseif total > 0 then
            counts.auctions = { tostring(total) }
        end
    end
    return counts
end

-- How a row's button is drawn: teal for the step that buys, gold for the
-- one that confirms, red for cancelling an undercut auction.
function UI.ButtonStyle(entry, tab)
    tab = tab or mode
    if tab == "auctions" then return entry.undercut and "danger" or "normal" end
    if tab == "craft" then return "normal" end
    if entry.stage == "confirm" then return "gold" end
    if entry.stage == "ready" then return "primary" end
    return "normal"
end

local function build()
    local Skin = ns.Skin
    window = Skin.Window(WIDTH, HEIGHT, "Magpie", savePosition)
    restorePosition()
    window:SetFrameStrata("HIGH")
    window:EnableMouseWheel(true)
    window:SetScript("OnMouseWheel", function(_, delta) UI.ScrollTo(offset - delta) end)

    -- In the title: the settings menu, and the gold the player has.
    local settingsButton = Skin.Button(window, 64, 20)
    settingsButton:SetPoint("RIGHT", window.close, "LEFT", -4, 0)
    settingsButton:SetText("Settings")
    settingsButton:SetStyle("quiet")
    settingsButton:SetScript("OnClick", function()
        if ns.Settings and ns.Settings.Toggle then ns.Settings.Toggle() end
    end)
    purseText = Skin.Text(window, 12, "muted")
    purseText:SetPoint("RIGHT", settingsButton, "LEFT", -10, 0)

    -- The tab strip.
    local top = -(Skin.TITLE + 2)
    local strip = Skin.Fill(window, "strip", "BORDER")
    strip:SetPoint("TOPLEFT", window, "TOPLEFT", 1, top)
    strip:SetPoint("TOPRIGHT", window, "TOPRIGHT", -1, top)
    strip:SetHeight(TABS)
    Skin.Rule(window, top - TABS)
    local previous
    for _, tab in ipairs(TAB_LIST) do
        local button = Skin.Tab(window, tab[2], tab[3], TABS)
        if previous then
            button:SetPoint("LEFT", previous, "RIGHT", 2, 0)
        else
            button:SetPoint("TOPLEFT", window, "TOPLEFT", 8, top)
        end
        button:SetScript("OnClick", function() UI.SetMode(tab[1]) end)
        modeButtons[tab[1]] = button
        previous = button
    end

    -- The open tab's controls sit in one band under the tabs.
    local band = top - TABS
    local middle = band - TOOLBAR / 2

    scanButton = Skin.Button(window, 80, 26)
    scanButton:SetPrimary(true)
    scanButton:SetPoint("LEFT", window, "TOPLEFT", 12, middle)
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

    -- On the Deals tab: which way the player sells, which decides what
    -- counts as a deal and the profit shown.
    -- Game-style tick boxes, so they read as a choice rather than actions;
    -- only one is ticked at a time.
    sellModeBar = {}
    local left, gap = scanButton, 14
    for _, choice in ipairs(UI.SELL_MODES) do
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
        box:SetPoint("LEFT", left, "RIGHT", gap, 0)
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
        left, gap = box, choice.width - 22 + 2
    end

    -- On the Deals tab, at the right: the auto-scan setting as a switch.
    autoSwitch = Skin.Switch(window, function()
        if ns.Settings and ns.Settings.Flip then
            ns.Settings.Flip("autoScan")
        else
            ns.settings.autoScan = not ns.settings.autoScan
        end
        UI.Refresh()
    end)
    autoSwitch:SetPoint("RIGHT", window, "TOPRIGHT", -14, middle)
    autoLabel = Skin.Text(window, 12, "muted")
    autoLabel:SetPoint("RIGHT", autoSwitch, "LEFT", -7, 0)
    autoLabel:SetText("Auto-scan")

    -- Check all: looks up every deal on the list in turn (reads only).
    checkAllButton = Skin.Button(window, 84, 26)
    checkAllButton:SetPoint("RIGHT", autoLabel, "LEFT", -14, 0)
    checkAllButton:SetText("Check all")
    checkAllButton:SetScript("OnClick", function()
        if not ns.Buy.StopAll() then
            local ok, problem = ns.Buy.CheckAll()
            if not ok then ns.Print(problem .. ".") end
        end
        UI.Refresh()
    end)
    checkAllButton:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Check all")
        GameTooltip:AddLine("Looks up the live price of every deal on the list, one after the other. Deals that no longer pay are removed; the rest show their live price, marked checked. It never buys: press Check then Buy on the one you want. Click again to stop.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    checkAllButton:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    -- What the ticked sell mode means, between the tick boxes and the switch.
    dealHint = Skin.Text(window, 11, "muted")
    dealHint:SetPoint("LEFT", left, "RIGHT", gap + 10, 0)
    dealHint:SetPoint("RIGHT", checkAllButton, "LEFT", -12, 0)
    dealHint:SetJustifyH("LEFT")
    if dealHint.SetWordWrap then dealHint:SetWordWrap(false) end

    -- On the other tabs: one line on what the tab's button does.
    tabHint = Skin.Text(window, 11, "muted")
    tabHint:SetPoint("LEFT", window, "TOPLEFT", 14, middle)
    tabHint:SetPoint("RIGHT", window, "TOPRIGHT", -14, middle)
    tabHint:SetJustifyH("LEFT")
    if tabHint.SetWordWrap then tabHint:SetWordWrap(false) end

    -- The Shop tab's search box, search button and list button.
    local box = CreateFrame("EditBox", nil, window)
    box:SetSize(220, 24)
    box:SetPoint("LEFT", window, "TOPLEFT", 14, middle)
    box:SetAutoFocus(false)
    pcall(box.SetFontObject, box, "GameFontHighlightSmall")
    if box.SetTextInsets then box:SetTextInsets(6, 6, 0, 0) end
    Skin.Box(box)
    local function search()
        local ok, problem = ns.Shop.Search(box:GetText())
        if not ok then ns.Print(problem .. ".") end
        box:ClearFocus()
    end
    box:SetScript("OnEnterPressed", search)
    box:SetScript("OnEscapePressed", function() box:ClearFocus() end)
    local find = Skin.Button(window, 70, 24)
    find:SetPoint("LEFT", box, "RIGHT", 6, 0)
    find:SetText("Search")
    find:SetScript("OnClick", search)
    local listButton = Skin.Button(window, 220, 24)
    listButton:SetPoint("LEFT", find, "RIGHT", 6, 0)
    listButton:SetScript("OnClick", function()
        -- From search results it goes back to the list; from the list, on to the next one.
        if ns.Shop.View() == "search" then ns.Shop.ShowList() else ns.Shop.Next() end
    end)
    shopBar = { box = box, find = find, list = listButton }

    -- Column headings, one set per tab, on a darker band. Clicking a Deals
    -- heading sorts by it.
    local heads = band - TOOLBAR
    local headBand = Skin.Fill(window, "sunk", "BORDER")
    headBand:SetPoint("TOPLEFT", window, "TOPLEFT", 1, heads)
    headBand:SetPoint("TOPRIGHT", window, "TOPRIGHT", -1, heads)
    headBand:SetHeight(HEAD)
    Skin.Rule(window, heads)
    Skin.Rule(window, heads - HEAD)
    for name, layout in pairs(LAYOUTS) do
        headers[name] = {}
        local x = 12 + ROW_HEIGHT + 2
        for _, column in ipairs(layout) do
            local header = CreateFrame("Button", nil, window)
            header:SetSize(column.width, HEAD)
            header:SetPoint("TOPLEFT", window, "TOPLEFT", x, heads)
            header.label = Skin.Text(header, 10, "faint")
            header.label:SetAllPoints()
            -- A heading over a speed bar lines up with the number, not the bar.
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

    -- The status bar along the bottom: a dot, and one line on what is going on.
    local footBand = Skin.Fill(window, "sunk", "BORDER")
    footBand:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", 1, 1)
    footBand:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -1, 1)
    footBand:SetHeight(FOOT)
    local footLine = Skin.Fill(window, "line", "ARTWORK")
    footLine:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", 1, FOOT + 1)
    footLine:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -1, FOOT + 1)
    footLine:SetHeight(1)
    -- Teal along the top of the status bar for as long as a scan runs.
    scanLine = Skin.Fill(window, "accent", "OVERLAY")
    scanLine:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", 1, FOOT + 1)
    scanLine:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -1, FOOT + 1)
    scanLine:SetHeight(2)
    scanLine:Hide()
    statusDot = Skin.Fill(window, "good", "ARTWORK")
    statusDot:SetSize(7, 7)
    statusDot:SetPoint("LEFT", window, "BOTTOMLEFT", 13, 1 + FOOT / 2)
    statusText = Skin.Text(window, 12, "muted")
    statusText:SetPoint("LEFT", window, "BOTTOMLEFT", 28, 1 + FOOT / 2)
    statusText:SetPoint("RIGHT", window, "BOTTOMRIGHT", -12, 1 + FOOT / 2)
    statusText:SetJustifyH("LEFT")
    if statusText.SetWordWrap then statusText:SetWordWrap(false) end

    -- The scroll bar beside the rows. Dragging it or turning the mouse
    -- wheel moves the list.
    scrollBar = CreateFrame("Slider", nil, window)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetWidth(SCROLL_WIDTH)
    scrollBar:SetPoint("TOPRIGHT", window, "TOPRIGHT", -8, -TOP - 2)
    scrollBar:SetMinMaxValues(0, 0)
    scrollBar:SetValueStep(1)
    if scrollBar.SetObeyStepOnDrag then scrollBar:SetObeyStepOnDrag(true) end
    local track = scrollBar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(0.10, 0.125, 0.16, 1)
    local thumb = scrollBar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(0.26, 0.31, 0.38, 1)
    thumb:SetSize(SCROLL_WIDTH, 40)
    scrollBar:SetThumbTexture(thumb)
    scrollBar:SetScript("OnValueChanged", function(_, value)
        local wanted = math.floor((tonumber(value) or 0) + 0.5)
        if wanted ~= offset then UI.ScrollTo(wanted) end
    end)

    for index = 1, MAX_ROWS do
        local row = CreateFrame("Frame", nil, window)
        local y = -TOP - (index - 1) * ROW_HEIGHT
        row:SetSize(WIDTH - 24 - SCROLL_WIDTH - 6, ROW_HEIGHT)
        -- Fixed to both sides, so the button stays at the right edge when
        -- the window sits in a wider auction house.
        row:SetPoint("TOPLEFT", window, "TOPLEFT", 12, y)
        row:SetPoint("TOPRIGHT", window, "TOPRIGHT", -(12 + SCROLL_WIDTH + 6), y)
        if index % 2 == 0 then
            local stripe = row:CreateTexture(nil, "BACKGROUND")
            stripe:SetAllPoints()
            stripe:SetColorTexture(1, 1, 1, 0.025)
        end
        -- The row under the mouse: a faint teal wash and a teal bar at its left.
        row.glow = Skin.Fill(row, "accent", "BACKGROUND", 0.09)
        row.glow:SetAllPoints()
        row.glow:Hide()
        row.edge = Skin.Fill(row, "accent", "BORDER")
        row.edge:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
        row.edge:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
        row.edge:SetWidth(2)
        row.edge:Hide()
        -- The item's icon, in a frame of its quality colour.
        row.frame = row:CreateTexture(nil, "BORDER")
        row.frame:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)
        row.frame:SetPoint("LEFT", row, "LEFT", 4, 0)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(ROW_HEIGHT - 6, ROW_HEIGHT - 6)
        row.icon:SetPoint("CENTER", row.frame, "CENTER", 0, 0)
        if row.icon.SetTexCoord then row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
        row.button = Skin.Button(row, BUTTON_WIDTH, ROW_HEIGHT - 6)
        row.button:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        -- On the Sell tab: fewer or more of the stack. Shift moves five at a time.
        row.more = Skin.Button(row, 18, ROW_HEIGHT - 6)
        row.more:SetPoint("RIGHT", row.button, "LEFT", -4, 0)
        row.more:SetText("+")
        row.less = Skin.Button(row, 18, ROW_HEIGHT - 6)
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
        row.tabCells, row.pills, row.bars = {}, {}, {}
        for name, layout in pairs(LAYOUTS) do
            row.tabCells[name] = {}
            for _, column in ipairs(layout) do
                local cell = Skin.Text(row, 12)
                cell:SetPoint("LEFT", row, "LEFT", column.x - 12, 0)
                -- A cell with a speed bar keeps the last 32 pixels for the bar.
                cell:SetWidth(column.bar and column.width - 32 or column.width)
                cell:SetJustifyH(column.align)
                if cell.SetWordWrap then cell:SetWordWrap(false) end
                row.tabCells[name][column.key] = cell
                if column.pill then
                    local pill = row:CreateTexture(nil, "BORDER")
                    pill:SetSize(column.width - 4, ROW_HEIGHT - 10)
                    pill:SetPoint("LEFT", row, "LEFT", column.x - 12 + 2, 0)
                    pill:Hide()
                    row.pills[name] = pill
                end
                if column.bar then
                    local track = row:CreateTexture(nil, "BORDER")
                    track:SetColorTexture(0.133, 0.165, 0.208, 1)
                    track:SetSize(26, 4)
                    track:SetPoint("LEFT", row, "LEFT", column.x - 12 + column.width - 26, 0)
                    local fill = row:CreateTexture(nil, "ARTWORK")
                    Skin.Paint(fill, Skin.colors.accent)
                    fill:SetHeight(4)
                    fill:SetPoint("LEFT", track, "LEFT", 0, 0)
                    track:Hide()
                    fill:Hide()
                    row.bars[name] = { track = track, fill = fill }
                end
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
        row:SetScript("OnEnter", function()
            row.glow:Show()
            row.edge:Show()
            showTooltip(row)
        end)
        row:SetScript("OnLeave", function()
            row.glow:Hide()
            row.edge:Hide()
            if GameTooltip then GameTooltip:Hide() end
            if ns.Graph then ns.Graph.Hide() end
        end)
        rows[index] = row
    end
end

local function showIf(part, on)
    if not part then return end
    if on then part:Show() else part:Hide() end
end

local function drawHeaders()
    for name, layout in pairs(LAYOUTS) do
        for _, column in ipairs(layout) do
            local header = headers[name] and headers[name][column.key]
            if header then
                if name == mode then
                    local mark = ""
                    if name == "deals" then mark = UI.SortMark(column.key) end
                    header.label:SetText(column.title:upper() .. mark)
                    -- The heading sorted by stands out in the accent colour.
                    if header.label.SetTextColor then
                        if name == "deals" and sortKey == column.key then
                            header.label:SetTextColor(0.36, 0.85, 0.91)
                        else
                            header.label:SetTextColor(0.42, 0.47, 0.54)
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
        for _, part in pairs(shopBar) do showIf(part, mode == "shop") end
        shopBar.list:SetText(ns.Shop.View() == "search" and ("Back to list: " .. ns.Shop.Active())
            or ("List: " .. ns.Shop.Active() .. " (next)"))
    end
    local counts = UI.TabCounts()
    for name, button in pairs(modeButtons) do
        button:SetActive(name == mode)
        local count = counts[name]
        button:SetCount(count and count[1] or nil, count and count[2] or nil)
    end
    local sellMode = ns.settings.sellMode or "both"
    if sellModeBar then
        for key, button in pairs(sellModeBar) do
            showIf(button, mode == "deals")
            button:SetChecked(key == sellMode)
            button.checked = key == sellMode
        end
    end
    showIf(scanButton, mode == "deals")
    showIf(checkAllButton, mode == "deals")
    if checkAllButton then
        local at, total = ns.Buy.CheckingAll()
        checkAllButton:SetText(at and ("Stop %d/%d"):format(at, total) or "Check all")
    end
    showIf(autoLabel, mode == "deals")
    showIf(autoSwitch, mode == "deals")
    if autoSwitch then autoSwitch:SetOn(ns.settings.autoScan) end
    if dealHint then
        for _, choice in ipairs(UI.SELL_MODES) do
            if choice.key == sellMode then dealHint:SetText(choice.help) end
        end
        showIf(dealHint, mode == "deals")
    end
    if tabHint then
        tabHint:SetText(TAB_HINTS[mode] or "")
        showIf(tabHint, TAB_HINTS[mode] ~= nil)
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

-- The status bar's dot: teal while a scan runs, amber when the price file
-- needs updating or an auction is undercut, green otherwise.
function UI.StatusTone()
    if mode == "deals" then
        if ns.Scanner.IsScanning() then return "accent" end
        if ns.Data.Count() == 0 or ns.Data.IsStale() then return "warn" end
    elseif mode == "auctions" then
        local ok, _, undercut = pcall(ns.Auctions.Counts)
        if ok and (undercut or 0) > 0 then return "warn" end
    end
    return "good"
end

function UI.Refresh()
    if not window or not window:IsShown() then return end
    local Skin = ns.Skin
    statusText:SetText(UI.StatusLine())
    Skin.Paint(statusDot, Skin.colors[UI.StatusTone()])
    showIf(scanLine, ns.Scanner.IsScanning())
    if purseText and GetMoney then
        local ok, copper = pcall(GetMoney)
        purseText:SetText(ok and type(copper) == "number" and Skin.Coins(ns.ShortMoney(copper)) or "")
    end
    drawHeaders()
    local entries, rowText, buttonLabel = current()
    local shown = visibleRows()
    local last = math.max(0, #entries - shown)
    offset = math.max(0, math.min(offset, last))
    if scrollBar then
        scrollBar:SetHeight(shown * ROW_HEIGHT - 4)
        scrollBar:SetMinMaxValues(0, last)
        scrollBar:SetValue(offset)
        if last > 0 then scrollBar:Show() else scrollBar:Hide() end
    end
    local layout = LAYOUTS[mode]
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
            local tint = QUALITY_FRAME[itemQuality(entry.itemID)] or QUALITY_FRAME[1]
            row.frame:SetColorTexture(tint[1], tint[2], tint[3], 1)
            local cells = mode == "deals" and UI.Cells(entry) or UI.TabCells[mode](entry)
            for name, set in pairs(row.tabCells) do
                for key, cell in pairs(set) do cell:SetText("") end
            end
            for _, column in ipairs(layout) do
                local text = cells[column.key] or ""
                if column.money then text = Skin.Coins(text) end
                row.tabCells[mode][column.key]:SetText(text)
            end
            -- The block behind Off: brighter green for a deeper discount.
            for name, pill in pairs(row.pills) do
                if name == mode and mode == "deals" then
                    local share = UI.OffShare(entry) or 0
                    if share >= 0.4 then
                        Skin.Paint(pill, Skin.colors.good, 0.28)
                    elseif share >= 0.25 then
                        Skin.Paint(pill, Skin.colors.good, 0.15)
                    else
                        Skin.Paint(pill, Skin.colors.muted, 0.15)
                    end
                    pill:Show()
                else
                    pill:Hide()
                end
            end
            -- The speed bar beside Sells/day.
            for name, bar in pairs(row.bars) do
                local share = name == mode and UI.SpeedShare(entry.kind ~= "vendor" and entry.sold) or 0
                if name == mode and entry.sold and entry.kind ~= "vendor" then
                    bar.track:Show()
                    if share > 0 then
                        bar.fill:SetWidth(math.max(1, math.floor(26 * share + 0.5)))
                        bar.fill:Show()
                    else
                        bar.fill:Hide()
                    end
                else
                    bar.track:Hide()
                    bar.fill:Hide()
                end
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
                row.button:SetStyle(UI.ButtonStyle(entry))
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
    -- The auction house's round portrait hangs over its top left corner.
    -- Magpie leaves that corner of its title strip empty, so the portrait
    -- is not cut through.
    if window.SetNotch then window:SetNotch(PORTRAIT_NOTCH) end
    docked = true
end

local function undock()
    if not docked then return end
    docked = false
    window:SetParent(UIParent)
    window:SetFrameStrata("HIGH")
    window:SetMovable(true)
    if window.SetNotch then window:SetNotch(0) end
    window:ClearAllPoints()
    window:SetSize(WIDTH, HEIGHT)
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

-- The game's page for one item does not always ask for that item's
-- listings: it stayed empty until the player pressed its Refresh. So after
-- opening it Magpie presses that same Refresh button, or, without one, asks
-- for the listings the way a Check does. Only a search, from the player's
-- click; it never buys. A short wait lets a stopped scan's last page land
-- first, so the game does not drop the search as too fast.
UI.REFRESH_DELAY = 0.3
function UI.RefreshGameBuyPage(frame, key)
    local function press()
        for _, name in ipairs({ "ItemBuyFrame", "CommoditiesBuyFrame" }) do
            local page = frame[name]
            local list = type(page) == "table" and page.ItemList
            local holder = type(list) == "table" and list.RefreshFrame
            local button = type(holder) == "table" and holder.RefreshButton
            if type(button) == "table" and button.Click and page.IsShown and page:IsShown()
                and (not button.IsEnabled or button:IsEnabled()) then
                if pcall(button.Click, button) then return "button" end
            end
        end
        local api = C_AuctionHouse
        if api and api.SendSearchQuery and pcall(api.SendSearchQuery, key, {}, false) then
            return "query"
        end
        return nil
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(UI.REFRESH_DELAY, function() pcall(press) end)
        return "later"
    end
    return press()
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
        if pcall(frame.SelectBrowseResult, frame, { itemKey = key }) then
            UI.RefreshGameBuyPage(frame, key)
            return true
        end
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
        elseif what == "partial" then
            -- Deals found so far by a running scan: kept in the player's
            -- chosen order, and the list stays where it was scrolled to.
            UI.Resort()
        end
        UI.Refresh()
    end
end)
