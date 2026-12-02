-- Chat commands. Each one runs only when the player types it. "buy" is the
-- typed twin of the window's button: one command, one step, one item.

local _, ns = ...

local itemLabel = ns.ItemLabel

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
    ns.Print("price data comes from Blizzard's Game Data API. Magpie is not affiliated with Blizzard.")
    local houses = ns.Data.Houses()
    if #houses > 1 then
        ns.Print("houses in the price file: " .. table.concat(houses, ", ")
            .. ". Choose one with /magpie house <id>.")
    end
    local s = ns.settings
    ns.Print(("flagging at %d%% of market value or less, profit of %s or more, %d+ hours of data."):format(
        math.floor(s.maxPriceRatio * 100 + 0.5), ns.FormatMoney(s.minProfit), s.minHours))
end

-- Settings the player can change: name, what it means, how typed values map
-- to the stored setting, and the allowed range in typed units.
local SETTINGS = {
    { name = "discount", key = "maxPriceRatio", low = 5, high = 95,
      help = "percent below market value needed to flag (40 means 40% off)",
      store = function(v) return 1 - v / 100 end,
      show = function(v) return ("%d%%"):format(math.floor((1 - v) * 100 + 0.5)) end },
    { name = "profit", key = "minProfit", low = 0, high = 100000,
      help = "smallest profit worth flagging, in gold",
      store = function(v) return math.floor(v * 10000 + 0.5) end,
      show = function(v) return ns.FormatMoney(v) end },
    { name = "spend", key = "maxSpendPerItem", low = 1, high = 1000000,
      help = "most to spend on one purchase, in gold",
      store = function(v) return math.floor(v * 10000 + 0.5) end,
      show = function(v) return ns.FormatMoney(v) end },
    { name = "sales", key = "minSalesPerDay", low = 0, high = 1000,
      help = "fewest sales a day worth flagging, once sell speed is known",
      store = function(v) return v end,
      show = function(v) return tostring(v) end },
    { name = "hours", key = "minHours", low = 1, high = 720,
      help = "hourly price snapshots needed before an item is trusted",
      store = function(v) return math.floor(v) end,
      show = function(v) return tostring(v) end },
}

local function showSettings()
    ns.Print("settings (change with /magpie set <name> <number>, /magpie set defaults to undo):")
    for _, item in ipairs(SETTINGS) do
        print(("  %s = %s   %s"):format(item.name, item.show(ns.settings[item.key]), item.help))
    end
end

local function setSetting(argument)
    local name, value = (argument or ""):lower():match("^(%a+)%s*(%S*)$")
    if not name then return showSettings() end
    if name == "defaults" then
        for _, item in ipairs(SETTINGS) do ns.settings[item.key] = ns.defaults[item.key] end
        ns.Print("settings are back to their defaults. Scan again to apply them.")
        return
    end
    for _, item in ipairs(SETTINGS) do
        if item.name == name then
            local number = tonumber(value)
            if not number or number < item.low or number > item.high then
                ns.Print(("%s needs a number from %d to %d."):format(name, item.low, item.high))
                return
            end
            ns.settings[item.key] = item.store(number)
            ns.Print(("%s is now %s. Scan again to apply it."):format(
                name, item.show(ns.settings[item.key])))
            return
        end
    end
    ns.Print("no setting called " .. name .. ".")
    showSettings()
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

local function scan()
    ns.Buy.Reset()
    local ok, problem = ns.Scanner.Start()
    if ok then
        ns.Print("scanning. Keep the auction house open, it takes about a minute.")
    else
        ns.Print(problem .. ".")
    end
end

-- The scan's deals in chat, for when the window is not wanted.
local function showFound()
    local deals = ns.Scanner.Deals()
    if not ns.Scanner.ScannedAt() then
        ns.Print("no scan yet. Open the auction house and type /magpie scan.")
        return
    end
    local shown = math.min(#deals, ns.settings.dealsShown)
    ns.Print(("%d deals from the last scan, top %d:"):format(#deals, shown))
    for index = 1, shown do
        print(("  %d. %s"):format(index, ns.UI.RowText(deals[index])))
    end
    if shown > 0 then
        print("  /magpie check <number> looks one up, then /magpie buy <number> buys it.")
    end
end

local function step(argument, wanted)
    local deal = ns.Scanner.Deals()[tonumber(argument) or 0]
    if not deal then
        ns.Print("no deal with that number. /magpie found lists them.")
        return
    end
    if wanted == "check" then
        local ok, problem = ns.Buy.Check(deal)
        if not ok then ns.Print(problem .. ".") end
        return
    end
    if deal.stage ~= "ready" and deal.stage ~= "confirm" then
        ns.Print("check it first with /magpie check " .. argument .. ".")
        return
    end
    local ok = ns.UI.Click(deal)
    if ok and deal.stage == "sent" then ns.Print("purchase sent.") end
end

-- Tells the chat-only player what a check or a price quote came back with.
local lastStage = {}
function ns.AnnounceStage(deal)
    if lastStage.deal == deal and lastStage.stage == deal.stage then return end
    lastStage.deal, lastStage.stage = deal, deal.stage
    if ns.UI.IsShown() then return end -- the window already shows it
    if deal.stage == "ready" then
        ns.Print(ns.UI.RowText(deal) .. ". " .. ns.UI.ButtonLabel(deal) .. "?")
    elseif deal.stage == "confirm" then
        ns.Print(ns.UI.ButtonLabel(deal) .. "? Type the buy command again to confirm.")
    elseif deal.stage == "failed" then
        ns.Print(ns.UI.RowText(deal))
    end
end

-- The bags in chat: what could be posted and at what price.
local function showSell()
    local found, problem = ns.Sell.Refresh()
    if not found then
        ns.Print(problem .. ".")
        return
    end
    if #found == 0 then
        ns.Print("nothing in your bags has a known price.")
        return
    end
    local shown = math.min(#found, ns.settings.dealsShown)
    ns.Print(("%d things you could post, top %d:"):format(#found, shown))
    for index = 1, shown do
        print(("  %d. %s"):format(index, ns.Sell.RowText(found[index])))
    end
    print("  /magpie post <number> posts one. Add a price in gold to use your own: /magpie post 2 14.5")
end

local function post(argument)
    local index, gold = (argument or ""):match("^(%d+)%s*([%d%.]*)$")
    local entry = ns.Sell.List()[tonumber(index) or 0]
    if not entry then
        ns.Print("no item with that number. /magpie sell lists them.")
        return
    end
    local price = tonumber(gold) and math.floor(tonumber(gold) * 10000 + 0.5) or nil
    local ok, problem = ns.Sell.Post(entry, price)
    if not ok then
        ns.Print(problem .. ".")
    elseif entry.stage == "confirm" then
        ns.Print("the game wants a confirmation. Type the same command again.")
    end
end

local function help()
    ns.Print("commands:")
    print("  /magpie              open or close the deals window")
    print("  /magpie scan         scan the auction house for deals")
    print("  /magpie found        list the deals from the last scan")
    print("  /magpie check <n>    look up deal n's live listings")
    print("  /magpie buy <n>      buy deal n after checking it")
    print("  /magpie deals        leads from the cloud price file")
    print("  /magpie price <item> market value for an item id or link")
    print("  /magpie house <id>   choose which auction house's prices to use")
    print("  /magpie sell         what in your bags could be posted, with prices")
    print("  /magpie post <n>     post item n from that list")
    print("  /magpie set          show or change the deal settings")
    print("  /magpie log          what you bought through Magpie and the expected profit")
    print("  /magpie status       what is loaded and the current settings")
end

SLASH_MAGPIE1 = "/magpie"
SlashCmdList["MAGPIE"] = function(input)
    local command, argument = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    command = (command or ""):lower()
    if command == "" or command == "show" then
        ns.UI.Toggle()
    elseif command == "scan" then
        scan()
    elseif command == "found" then
        showFound()
    elseif command == "check" or command == "buy" then
        step(argument, command)
    elseif command == "deals" then
        showDeals()
    elseif command == "price" then
        showPrice(argument)
    elseif command == "status" then
        showStatus()
    elseif command == "house" then
        setHouse(argument)
    elseif command == "set" then
        setSetting(argument)
    elseif command == "sell" then
        showSell()
    elseif command == "post" then
        post(argument)
    elseif command == "log" then
        if argument == "clear" then
            ns.Ledger.Clear()
            ns.Print("purchase log cleared.")
        else
            ns.Ledger.Print()
        end
    else
        help()
    end
end
