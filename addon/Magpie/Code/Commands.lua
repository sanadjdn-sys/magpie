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
    ns.Print(("flagging a profit of %s or more after the cut, up to %s a buy, usual price from the last 5 days (%d+ snapshots)."):format(
        ns.FormatMoney(s.minProfit), ns.FormatMoney(s.maxSpendPerItem), s.minHours))
end

local function showSettings()
    ns.Print("settings (change with /magpie set <name> <number>, /magpie set defaults to undo):")
    for _, item in ipairs(ns.Options) do
        print(("  %s = %s   %s"):format(item.name, item.show(ns.settings[item.key]), item.help))
    end
end

local function setSetting(argument)
    local name, value = (argument or ""):lower():match("^(%a+)%s*(.-)%s*$")
    if not name then return showSettings() end
    if name == "defaults" then
        ns.ResetOptions()
        ns.Print("settings are back to their defaults. Scan again to apply them.")
        return
    end
    local ok, message = ns.TypeOption(name, value)
    ns.Print(message)
    if not ok and message:find("^no setting") then showSettings() end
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
    local index, gold, amount = (argument or ""):match("^(%d+)%s*([%d%.]*)%s*(%d*)$")
    local entry = ns.Sell.List()[tonumber(index) or 0]
    if not entry then
        ns.Print("no item with that number. /magpie sell lists them.")
        return
    end
    if tonumber(amount) then ns.Sell.SetAmount(entry, tonumber(amount)) end
    local price = tonumber(gold) and math.floor(tonumber(gold) * 10000 + 0.5) or nil
    local ok, problem = ns.Sell.Post(entry, price)
    if not ok then
        ns.Print(problem .. ".")
    elseif entry.stage == "confirm" then
        ns.Print("the game wants a confirmation. Type the same command again.")
    end
end

-- The watch list: /magpie watch <item> <gold> flags that item at or under
-- that price on every scan.
local function watch(argument)
    argument = argument or ""
    if argument == "" then
        local all = ns.Watch.All()
        if #all == 0 then
            ns.Print("your watch list is empty. /magpie watch <item id or link> <gold> adds an item.")
            return
        end
        ns.Print(("%d watched items:"):format(#all))
        for _, entry in ipairs(all) do
            print(("  %s at %s or less"):format(itemLabel(entry.itemID), ns.FormatMoney(entry.target)))
        end
        print("  /magpie unwatch <item id or link> removes one.")
        return
    end
    if argument == "clear" then
        ns.Watch.Clear()
        ns.Print("watch list cleared.")
        return
    end
    local itemID = tonumber(argument:match("item:(%d+)") or argument:match("^(%d+)"))
    local gold = tonumber(argument:match("([%d%.]+)%s*g?$"))
    if not itemID or not gold or gold <= 0 or not argument:find("%s") then
        ns.Print("usage: /magpie watch <item id or shift-clicked link> <price in gold>, for example /magpie watch 2589 0.5")
        return
    end
    local copper = math.floor(gold * 10000 + 0.5)
    ns.Watch.Set(itemID, copper)
    ns.Print(("watching %s: flagged at %s or less on every scan."):format(
        itemLabel(itemID), ns.FormatMoney(copper)))
end

local function unwatch(argument)
    local itemID = tonumber(argument and argument:match("item:(%d+)") or argument)
    if itemID and ns.Watch.Remove(itemID) then
        ns.Print("no longer watching " .. itemLabel(itemID) .. ".")
    else
        ns.Print("that item is not on your watch list. /magpie watch lists it.")
    end
end

-- Crafting flips in chat, and choosing professions without the menu.
local function craft(argument)
    local professions = ns.Crafting.Professions()
    if #professions == 0 then
        ns.Print("no recipe list yet. Update the addon to get it.")
        return
    end
    local name, switch = (argument or ""):lower():match("^(.-)%s*(o[nf]f?)$")
    if name and name ~= "" then
        local profession = ns.Crafting.Find(name)
        if not profession then
            ns.Print("no profession called " .. name .. ".")
            return
        end
        ns.Crafting.SetTracked(profession.id, switch == "on")
        ns.Print(("%s is now %s for crafting flips."):format(
            profession.name, switch == "on" and "tracked" or "not tracked"))
        return
    end
    if ns.Crafting.TrackedCount() == 0 then
        local names = {}
        for _, profession in ipairs(professions) do names[#names + 1] = profession.name end
        ns.Print("pick your professions in /magpie settings, or type /magpie craft <profession> on. Known: "
            .. table.concat(names, ", ") .. ".")
        return
    end
    local found = ns.Crafting.List()
    if #found == 0 then
        ns.Print("no recipe is worth crafting from auction house materials right now.")
        return
    end
    local shown = math.min(#found, ns.settings.dealsShown)
    ns.Print(("%d recipes worth crafting (prices %s old), top %d:"):format(
        #found, ns.Data.AgeText(), shown))
    for index = 1, shown do
        print(("  %d. %s"):format(index, ns.Crafting.RowText(found[index])))
        print("     " .. ns.Crafting.MaterialsText(found[index]))
    end
end

-- Shopping lists from chat.
local function parseItem(text)
    return tonumber(text and (text:match("item:(%d+)") or text:match("^(%d+)")))
end

local function shoppingList(argument)
    local verb, rest = (argument or ""):match("^(%S*)%s*(.-)$")
    verb = verb:lower()
    if verb == "use" and rest ~= "" then
        ns.Print("now using the list " .. ns.Shop.Use(rest) .. ".")
    elseif verb == "delete" and rest ~= "" then
        ns.Print(ns.Shop.Delete(rest) and ("deleted the list " .. rest .. ".") or ("no list called " .. rest .. "."))
    elseif verb == "add" then
        local itemID = parseItem(rest)
        -- After the item: how many, then the most to pay for one in gold.
        local tail
        if rest:find("|h") then
            tail = rest:match("|h|?r?%s*([^|]*)$") or ""
        else
            tail = rest:match("^%d+%s*(.*)$") or ""
        end
        local want, gold = tail:match("^(%d*)%s*([%d%.]*)")
        if not itemID then
            ns.Print("usage: /magpie list add <item id or link> [how many] [most gold each]")
            return
        end
        local max = tonumber(gold) and math.floor(tonumber(gold) * 10000 + 0.5) or nil
        ns.Shop.Add(itemID, tonumber(want) or 1, max)
        ns.Print(("%s added to the list %s: %d wanted%s."):format(itemLabel(itemID), ns.Shop.Active(),
            tonumber(want) or 1, max and (" at " .. ns.FormatMoney(max) .. " or less") or ""))
    elseif verb == "remove" then
        local itemID = parseItem(rest)
        ns.Print(itemID and ns.Shop.Remove(itemID) and ("removed " .. itemLabel(itemID) .. ".")
            or "that item is not on the list.")
    else
        ns.Print(("lists: %s. Using %s:"):format(table.concat(ns.Shop.Lists(), ", "), ns.Shop.Active()))
        for _, item in ipairs(ns.Shop.Items()) do
            print(("  %s x%d%s"):format(itemLabel(item.itemID), item.want,
                item.max and (" at " .. ns.FormatMoney(item.max) .. " or less") or ""))
        end
        print("  /magpie list add <item> [how many] [most gold each], list remove <item>, list use <name>, list delete <name>")
    end
end

local function find(argument)
    ns.UI.Show()
    ns.UI.SetMode("shop", true)
    local ok, problem = ns.Shop.Search(argument)
    if not ok then ns.Print(problem .. ".") end
end

local function help()
    ns.Print("commands:")
    print("  /magpie show         open or close the Magpie window")
    print("  /magpie scan         scan the auction house for deals")
    print("  /magpie found        list the deals from the last scan")
    print("  /magpie check <n>    look up deal n's live listings")
    print("  /magpie buy <n>      buy deal n after checking it")
    print("  /magpie deals        leads from the cloud price file")
    print("  /magpie price <item> market value for an item id or link")
    print("  /magpie house <id>   choose which auction house's prices to use")
    print("  /magpie sell         what in your bags could be posted, with prices")
    print("  /magpie post <n>     post item n from that list")
    print("  /magpie postdebug    say in chat exactly what each post sends and the answer")
    print("  /magpie settings     open the settings menu")
    print("  /magpie watch <item> <gold>  flag an item at or under your own price")
    print("  /magpie craft        recipes worth crafting from auction house materials")
    print("  /magpie find <name>  search the auction house by name in the Shop tab")
    print("  /magpie list         your shopping lists (add, remove, use, delete)")
    print("  /magpie auctions     your own auctions: undercut ones, sold ones, cancel")
    print("  /magpie skip <n>     never flag deal n's item again")
    print("  /magpie set          show or change the deal settings")
    print("  /magpie profit       what your flips really made, sale by sale")
    print("  /magpie log          what you bought through Magpie and the expected profit")
    print("  /magpie forget <item> drop what Magpie recorded you paid for an item")
    print("  /magpie checkall  look up the live price of every deal on the list (again to stop)")
    print("  /magpie recheck   show deals again that a check turned down")
    print("  /magpie mode quick|hold|both   which way you sell, for the Deals list")
    print("  /magpie status       what is loaded and the current settings")
end

SLASH_MAGPIE1 = "/magpie"
SlashCmdList["MAGPIE"] = function(input)
    local command, argument = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    command = (command or ""):lower()
    if command == "" then
        help() -- typing /magpie on its own lists the commands
    elseif command == "show" then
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
    elseif command == "skip" then
        if argument == "clear" then
            ns.Scanner.ClearSkipped()
            ns.Print("skip list cleared.")
        else
            local deal = ns.Scanner.Deals()[tonumber(argument) or 0]
            if deal then
                ns.Scanner.Skip(deal)
            else
                ns.Print(("%d items are skipped. /magpie skip <number> skips a deal, /magpie skip clear undoes all."):format(
                    ns.Scanner.SkippedCount()))
            end
        end
    elseif command == "find" or command == "search" then
        find(argument)
    elseif command == "list" or command == "lists" then
        shoppingList(argument)
    elseif command == "shop" or command == "auctions" or command == "profit" then
        ns.UI.Show()
        ns.UI.SetMode(command)
    elseif command == "watch" then
        watch(argument)
    elseif command == "unwatch" then
        unwatch(argument)
    elseif command == "craft" or command == "crafts" then
        craft(argument)
    elseif command == "settings" or command == "options" then
        ns.Settings.Toggle()
    elseif command == "sell" then
        showSell()
    elseif command == "postdebug" then
        ns.Sell.debug = not ns.Sell.debug
        ns.Print(ns.Sell.debug and "post debug on: each post now says in chat what it sent and what the game answered. /magpie postdebug again turns it off."
            or "post debug off.")
    elseif command == "post" then
        post(argument)
    elseif command == "mode" then
        if ns.UI.SetSellMode(argument) then
            ns.Print("deals now judged for a " .. argument .. " sell.")
        else
            ns.Print("/magpie mode quick|hold|both: judge deals on a quick sell, on holding for the 5-day average, or either.")
        end
    elseif command == "checkall" then
        if not ns.Buy.StopAll() then
            local ok, problem = ns.Buy.CheckAll()
            if ok then ns.Print("checking every deal on the list.") else ns.Print(problem .. ".") end
        end
    elseif command == "recheck" then
        ns.Print(("%d checked deals will show again from the next scan."):format(ns.Buy.ForgetChecks()))
    elseif command == "forget" then
        local itemID = parseItem(argument)
        if not itemID then
            ns.Print("/magpie forget <item link or id> drops what Magpie recorded you paid for that item.")
        else
            ns.Print(("forgot %d purchase records of %s."):format(ns.Ledger.Forget(itemID), ns.ItemLabel(itemID)))
        end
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
