-- Chat commands. Everything here only reads and prints.

local _, ns = ...

local function itemLabel(itemID)
    local name
    if C_Item and C_Item.GetItemNameByID then
        name = C_Item.GetItemNameByID(itemID)
    end
    if name then
        return ("|Hitem:%d|h[%s]|h"):format(itemID, name)
    end
    return ("|Hitem:%d|h[item %d]|h"):format(itemID, itemID)
end

-- "18 hours of data" while history is young, "9 days of data" after that.
local function historyText(days, hours)
    if days < 3 then return ("%d hours of data"):format(hours) end
    return ("%d days of data"):format(days)
end

local function showDeals()
    if ns.Data.Count() == 0 then
        ns.Print("no price data loaded.")
        return
    end
    if ns.Data.IsStale() then
        ns.Print(("price data is %s old. Update the price file for current numbers."):format(
            ns.Data.AgeText()))
    end
    local deals = ns.Deals.FromPriceFile()
    if #deals == 0 then
        ns.Print("no deals in the price file with the current settings.")
        return
    end
    local shown = math.min(#deals, ns.settings.dealsShown)
    ns.Print(("%d leads from the price file (%s old), top %d:"):format(
        #deals, ns.Data.AgeText(), shown))
    for index = 1, shown do
        local deal = deals[index]
        print(("  %d. %s  %s, usually %s (%d%% off), profit about %s, %s"):format(
            index, itemLabel(deal.itemID), ns.FormatMoney(deal.unitPrice),
            ns.FormatMoney(deal.reference), math.floor(deal.discount * 100 + 0.5),
            ns.FormatMoney(deal.profit), historyText(deal.days, deal.hours)))
    end
end

local function showPrice(argument)
    local itemID = tonumber(argument and argument:match("item:(%d+)") or argument)
    if not itemID then
        ns.Print("usage: /magpie price <item id or shift-clicked item link>")
        return
    end
    local record = ns.Data.Get(itemID)
    if not record then
        ns.Print("no price history for " .. itemLabel(itemID) .. ".")
        return
    end
    ns.Print(("%s: market value %s from %s, lowest now %s, %d listed."):format(
        itemLabel(itemID), ns.FormatMoney(record.marketValue),
        historyText(record.days, record.hours),
        record.min > 0 and ns.FormatMoney(record.min) or "none", record.quantity))
end

local function showStatus()
    ns.Print(("version %s. %d items from house %s, price data %s old."):format(
        ns.version, ns.Data.Count(), tostring(ns.Data.House()), ns.Data.AgeText()))
    local houses = ns.Data.Houses()
    if #houses > 1 then
        ns.Print("houses in the price file: " .. table.concat(houses, ", ")
            .. ". Choose one with /magpie house <id>.")
    end
    local s = ns.settings
    ns.Print(("flagging at %d%% of market value or less, profit of %s or more, %d+ hours of data."):format(
        math.floor(s.maxPriceRatio * 100 + 0.5), ns.FormatMoney(s.minProfit), s.minHours))
end

local function setHouse(argument)
    local id = tonumber(argument)
    if not id then
        ns.Print("usage: /magpie house <id>")
        return
    end
    local previous = ns.settings.house
    ns.settings.house = id
    local ok = ns.Data.Load()
    if ok and ns.Data.House() == id then
        ns.Print(("now using house %d, %d items."):format(id, ns.Data.Count()))
    else
        ns.settings.house = previous
        ns.Data.Load()
        ns.Print(("house %d is not in the price file. Still using house %s."):format(
            id, tostring(ns.Data.House())))
    end
end

local function help()
    ns.Print("commands:")
    print("  /magpie deals        leads from the cloud price file")
    print("  /magpie price <item> market value for an item id or link")
    print("  /magpie house <id>   choose which auction house's prices to use")
    print("  /magpie status       what is loaded and the current settings")
end

SLASH_MAGPIE1 = "/magpie"
SlashCmdList["MAGPIE"] = function(input)
    local command, argument = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    command = (command or ""):lower()
    if command == "deals" then
        showDeals()
    elseif command == "price" then
        showPrice(argument)
    elseif command == "status" then
        showStatus()
    elseif command == "house" then
        setHouse(argument)
    else
        help()
    end
end
