-- Shopping: saved lists of items to buy, and a search by name.
--
-- Every lookup and purchase is one click on one row, through the same
-- Check, Buy and Confirm steps as a deal. Nothing here searches or buys by
-- itself.

local _, ns = ...

local Shop = {}
ns.Shop = Shop

local DEFAULT = "Shopping"
local MAX_RESULTS = 60

local entries = {}  -- the rows the Shop tab is showing
local view = "list" -- "list" shows the chosen list, "search" the last search
local searching     -- the text of a search the game has not answered yet

local function api(name, ...)
    local fn = C_AuctionHouse and C_AuctionHouse[name]
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
end

local function store()
    MagpieDB = MagpieDB or {}
    MagpieDB.lists = MagpieDB.lists or {}
    if not MagpieDB.activeList or not MagpieDB.lists[MagpieDB.activeList] then
        MagpieDB.activeList = next(MagpieDB.lists) or DEFAULT
        MagpieDB.lists[MagpieDB.activeList] = MagpieDB.lists[MagpieDB.activeList] or {}
    end
    return MagpieDB.lists
end

local function itemKey(itemID)
    local ok, key = api("MakeItemKey", itemID)
    if ok and type(key) == "table" then return key end
    return { itemID = itemID, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
end

-- One row of the Shop tab. It has the same shape as a deal so that the
-- same Check and Buy steps work on it.
local function entry(itemID, want, target, key)
    local record = ns.Data.Get(itemID)
    local listed = record and (record.min or 0) or 0
    return {
        kind = "shop", itemID = itemID, itemKey = key or itemKey(itemID),
        want = want or 1, quantity = want or 1, target = target,
        reference = record and record.marketValue or 0, unitPrice = listed, listed = listed,
        profit = 0, discount = 0, stage = "found",
    }
end

function Shop.Lists()
    local names = {}
    for name in pairs(store()) do names[#names + 1] = name end
    table.sort(names)
    return names
end

function Shop.Active()
    store()
    return MagpieDB.activeList
end

-- The chosen list's items: { itemID, want, max }, lowest item id first.
function Shop.Items(name)
    local items = {}
    for itemID, item in pairs(store()[name or Shop.Active()] or {}) do
        items[#items + 1] = { itemID = itemID, want = item.want, max = item.max }
    end
    table.sort(items, function(a, b) return a.itemID < b.itemID end)
    return items
end

-- Shows the chosen list in the Shop tab.
function Shop.ShowList()
    view, searching, entries = "list", nil, {}
    for _, item in ipairs(Shop.Items()) do
        entries[#entries + 1] = entry(item.itemID, item.want, item.max)
    end
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    return entries
end

-- Chooses a list, making it when it does not exist yet.
function Shop.Use(name)
    local lists = store()
    lists[name] = lists[name] or {}
    MagpieDB.activeList = name
    Shop.ShowList()
    return name
end

-- Moves to the next list in name order.
function Shop.Next()
    local names = Shop.Lists()
    for index, name in ipairs(names) do
        if name == Shop.Active() then return Shop.Use(names[index % #names + 1]) end
    end
    return Shop.Use(names[1] or DEFAULT)
end

function Shop.Delete(name)
    local lists = store()
    if not lists[name] then return false end
    lists[name] = nil
    if MagpieDB.activeList == name then MagpieDB.activeList = nil end
    Shop.ShowList()
    return true
end

-- Adds an item to the chosen list, or changes how many are wanted and the
-- most to pay for one (nil for any price).
function Shop.Add(itemID, want, max)
    store()[Shop.Active()][itemID] = { want = math.max(1, math.floor(want or 1)), max = max }
    if view == "list" then Shop.ShowList() end
end

function Shop.Remove(itemID)
    local list = store()[Shop.Active()]
    local had = list[itemID] ~= nil
    list[itemID] = nil
    if view == "list" then Shop.ShowList() end
    return had
end

-- Replaces a whole list, for example with one recipe's materials.
function Shop.Replace(name, items)
    local list = {}
    for _, item in ipairs(items) do
        list[item.itemID] = { want = math.max(1, math.floor(item.want or 1)), max = item.max }
    end
    store()[name] = list
    return Shop.Use(name)
end

function Shop.Entries() return entries end
function Shop.View() return view end
function Shop.Searching() return searching end

-- From a click or the Enter key: asks the auction house for items whose
-- name contains the text.
function Shop.Search(text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return false, "type part of an item's name first" end
    if not ns.Scanner.IsOpen() then return false, "open the auction house first" end
    if ns.Scanner.IsScanning() then return false, "wait for the scan to finish" end
    ns.Buy.Reset()
    local ok, err = api("SendBrowseQuery", {
        searchString = text, sorts = {}, filters = {}, itemClassFilters = {},
    })
    if not ok then return false, "the game refused the search (" .. tostring(err) .. ")" end
    view, searching, entries = "search", text, {}
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    return true
end

local function onResults()
    if not searching or ns.Scanner.IsScanning() then return end
    local ok, results = api("GetBrowseResults")
    searching, entries = nil, {}
    if ok and type(results) == "table" then
        for _, row in ipairs(results) do
            local key = row.itemKey
            if key and key.itemID and row.minPrice and row.minPrice > 0 and #entries < MAX_RESULTS then
                local found = entry(key.itemID, 1, nil, key)
                found.unitPrice, found.listed = row.minPrice, row.minPrice
                found.available = row.totalQuantity
                entries[#entries + 1] = found
            end
        end
        table.sort(entries, function(a, b)
            if a.itemID ~= b.itemID then return a.itemID < b.itemID end
            return a.unitPrice < b.unitPrice
        end)
    end
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

-- Called when a purchase made from the Shop tab went through.
function Shop.Bought(deal)
    ns.Print(("that is %d of %s."):format(deal.quantity or 1, ns.ItemLabel(deal.itemID)))
    local list = store()[Shop.Active()]
    local item = view == "list" and list[deal.itemID]
    if item then
        item.want = item.want - (deal.quantity or 1)
        if item.want <= 0 then list[deal.itemID] = nil end
        Shop.ShowList()
        return
    end
    deal.stage, deal.note = "found", nil
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

-- Right-click: a search result goes onto the chosen list, a list row comes off it.
function Shop.RightClick(row)
    if view == "search" then
        store()[Shop.Active()][row.itemID] = { want = 1 }
        ns.Print(("%s added to the list %s."):format(ns.ItemLabel(row.itemID), Shop.Active()))
    else
        Shop.Remove(row.itemID)
    end
end

function Shop.RowText(row)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(row.itemID)
    local text = name or ("item " .. row.itemID)
    if row.stage == "ready" or row.stage == "confirm" or row.stage == "quoting" or row.stage == "sent" then
        text = text .. ("  %d at %s each"):format(row.quantity, ns.FormatMoney(row.unitPrice))
        if row.commodity and row.quantity < row.want then
            text = text .. (" (only %d of %d at your price)"):format(row.quantity, row.want)
        end
    else
        if view == "list" then
            text = text .. ("  want %d"):format(row.want)
            if row.target then text = text .. " at " .. ns.FormatMoney(row.target) .. " or less" end
            text = text .. ","
        end
        text = text .. " lowest listed " .. (row.listed > 0 and ns.FormatMoney(row.listed) or "none")
        if row.available then text = text .. (" (%d listed)"):format(row.available) end
    end
    if row.reference > 0 then text = text .. ", usual " .. ns.FormatMoney(row.reference) end
    if row.stage == "checking" then
        text = text .. " ... checking"
    elseif row.stage == "quoting" then
        text = text .. " ... getting the price"
    elseif row.stage == "sent" then
        text = text .. " ... buying"
    elseif row.stage == "failed" and row.note then
        text = text .. " - " .. row.note
    end
    return text
end

function Shop.StatusLine()
    if searching then return ("Searching for \"%s\" ..."):format(searching) end
    if view == "search" then
        return ("%d results. Check one to see its live price. Right-click adds it to the list %s."):format(
            #entries, Shop.Active())
    end
    if #entries == 0 then
        return ("The list %s is empty. Search for an item and right-click it to add it."):format(Shop.Active())
    end
    return ("List %s: %d items. Check one to see its live price. Right-click removes it."):format(
        Shop.Active(), #entries)
end

local frame = CreateFrame("Frame")
pcall(frame.RegisterEvent, frame, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
pcall(frame.RegisterEvent, frame, "AUCTION_HOUSE_CLOSED")
frame:SetScript("OnEvent", function(_, event)
    if event == "AUCTION_HOUSE_CLOSED" then
        searching = nil
    else
        onResults()
    end
end)
