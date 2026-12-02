-- A record of what was bought through Magpie, kept between sessions.
--
-- It only writes to Magpie's own saved data. Each entry holds the time, the
-- item, how many, what was paid, and what the price file said a unit was
-- worth at that moment.

local _, ns = ...

local Ledger = {}
ns.Ledger = Ledger

local MAX_ENTRIES = 500

local function entries()
    MagpieDB = MagpieDB or {}
    MagpieDB.ledger = MagpieDB.ledger or {}
    return MagpieDB.ledger
end

-- Called once a purchase has gone through.
function Ledger.Bought(deal)
    local list = entries()
    list[#list + 1] = {
        t = time(), itemID = deal.itemID, quantity = deal.quantity or 1,
        cost = math.floor(deal.cost + 0.5), value = math.floor(deal.reference + 0.5),
        kind = deal.kind,
    }
    while #list > MAX_ENTRIES do table.remove(list, 1) end
end

-- What an entry should bring in if it sells at the value recorded for it.
local function expected(entry)
    if entry.kind == "vendor" then return entry.value * entry.quantity end
    return ns.Deals.NetSale(entry.value) * entry.quantity
end

-- Totals for purchases made in the last `seconds` (all of them when nil).
function Ledger.Summary(seconds)
    local since = seconds and (time() - seconds) or 0
    local summary = { purchases = 0, units = 0, spent = 0, expected = 0 }
    for _, entry in ipairs(entries()) do
        if entry.t >= since then
            summary.purchases = summary.purchases + 1
            summary.units = summary.units + entry.quantity
            summary.spent = summary.spent + entry.cost
            summary.expected = summary.expected + expected(entry)
        end
    end
    summary.profit = summary.expected - summary.spent
    return summary
end

function Ledger.Recent(count)
    local list, recent = entries(), {}
    for index = #list, math.max(1, #list - count + 1), -1 do
        recent[#recent + 1] = list[index]
    end
    return recent
end

local function sales()
    MagpieDB = MagpieDB or {}
    MagpieDB.sales = MagpieDB.sales or {}
    return MagpieDB.sales
end

-- What the most recent purchase of an item cost per unit, if Magpie bought it.
local function unitCost(itemID)
    local list = entries()
    for index = #list, 1, -1 do
        local entry = list[index]
        if entry.itemID == itemID and entry.quantity > 0 then return entry.cost / entry.quantity end
    end
    return nil
end

-- Called when one of the player's auctions is seen as sold. `gross` is the
-- sale price before the auction house's cut. Each auction is recorded once.
function Ledger.Sold(auctionID, itemID, quantity, gross)
    local list = sales()
    for index = #list, 1, -1 do
        if list[index].id == auctionID then return false end
    end
    local paid = unitCost(itemID)
    list[#list + 1] = {
        t = time(), id = auctionID, itemID = itemID, quantity = quantity or 1,
        net = math.floor(gross * (1 - ns.settings.auctionCut)),
        cost = paid and math.floor(paid * (quantity or 1) + 0.5) or nil,
    }
    while #list > MAX_ENTRIES do table.remove(list, 1) end
    return true
end

-- Totals for sales seen in the last `seconds` (all of them when nil).
-- `profit` counts only the sales of things bought through Magpie.
function Ledger.SalesSummary(seconds)
    local since = seconds and (time() - seconds) or 0
    local summary = { sales = 0, income = 0, flips = 0, profit = 0 }
    for _, entry in ipairs(sales()) do
        if entry.t >= since then
            summary.sales = summary.sales + 1
            summary.income = summary.income + entry.net
            if entry.cost then
                summary.flips = summary.flips + 1
                summary.profit = summary.profit + entry.net - entry.cost
            end
        end
    end
    return summary
end

function Ledger.Clear()
    MagpieDB.ledger = {}
    MagpieDB.sales = {}
end

local function printSales()
    if Ledger.SalesSummary().sales == 0 then
        print("  no sales recorded yet. Sales are noted when you open the Auctions tab.")
        return
    end
    print("  sales seen on the Auctions tab (income is after the auction house's cut):")
    for _, row in ipairs({ { "today", 86400 }, { "7 days", 604800 }, { "all", nil } }) do
        local s = Ledger.SalesSummary(row[2])
        print(("  %s: %d sold, income %s, real profit %s on %d bought through Magpie"):format(
            row[1], s.sales, ns.FormatMoney(s.income), ns.FormatMoney(s.profit), s.flips))
    end
end

function Ledger.Print()
    local all = Ledger.Summary()
    if all.purchases == 0 then
        ns.Print("nothing bought through Magpie yet.")
        printSales()
        return
    end
    ns.Print("purchases made through Magpie (profit is what to expect if each sells at its usual price):")
    for _, row in ipairs({ { "today", 86400 }, { "7 days", 604800 }, { "all", nil } }) do
        local s = Ledger.Summary(row[2])
        print(("  %s: %d purchases, spent %s, expected profit %s"):format(
            row[1], s.purchases, ns.FormatMoney(s.spent), ns.FormatMoney(s.profit)))
    end
    for _, entry in ipairs(Ledger.Recent(8)) do
        print(("  %s x%d for %s, worth about %s each"):format(
            ns.ItemLabel(entry.itemID), entry.quantity, ns.FormatMoney(entry.cost),
            ns.FormatMoney(entry.value)))
    end
    printSales()
end
