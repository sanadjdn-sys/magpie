-- A record of what was bought at the auction house, through Magpie or any
-- other auction house window, kept between sessions.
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

-- Called when a purchase made in another auction house window (the game's
-- own, or another addon's) has gone through. It counts as stock for the
-- profit tracker, at what the price file says a unit is worth.
function Ledger.BoughtOutside(itemID, quantity, cost)
    local record = ns.Data.Get(itemID)
    local list = entries()
    list[#list + 1] = {
        t = time(), itemID = itemID, quantity = quantity or 1,
        cost = math.floor(cost + 0.5), value = record and record.marketValue or 0,
        kind = "outside",
    }
    while #list > MAX_ENTRIES do table.remove(list, 1) end
end

-- Drops every purchase record of one item, for records that came out
-- wrong. Returns how many were dropped.
function Ledger.Forget(itemID)
    local list, dropped = entries(), 0
    for index = #list, 1, -1 do
        if list[index].itemID == itemID then
            table.remove(list, index)
            dropped = dropped + 1
        end
    end
    return dropped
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
        -- Purchases made elsewhere were not picked as deals, so they have
        -- no expected profit to add up.
        if entry.t >= since and entry.kind ~= "outside" then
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

-- Units of a purchase that have not been matched to a sale yet.
local function unsold(entry)
    return entry.left or entry.quantity
end

-- Matches a sale to the oldest unsold purchases of the item and returns what
-- those units cost. Returns nil, leaving the purchases alone, unless every
-- unit sold was seen being bought.
local function takeCost(itemID, quantity)
    local list, have = entries(), 0
    for _, entry in ipairs(list) do
        if entry.itemID == itemID and entry.kind ~= "vendor" then have = have + unsold(entry) end
    end
    if have < quantity then return nil end
    local need, cost = quantity, 0
    for _, entry in ipairs(list) do
        if need == 0 then break end
        if entry.itemID == itemID and entry.kind ~= "vendor" and unsold(entry) > 0 then
            local take = math.min(need, unsold(entry))
            cost = cost + entry.cost / entry.quantity * take
            entry.left = unsold(entry) - take
            need = need - take
        end
    end
    return math.floor(cost + 0.5)
end

-- What the player paid for an item: units still unsold and their average
-- cost each, or, when all have sold, the cost each of the latest purchase.
-- Returns nil when no purchase of it was seen.
function Ledger.Paid(itemID)
    local units, cost, last = 0, 0, nil
    for _, entry in ipairs(entries()) do
        if entry.itemID == itemID and entry.quantity > 0 then
            local each = entry.cost / entry.quantity
            last = each
            if entry.kind ~= "vendor" and unsold(entry) > 0 then
                units = units + unsold(entry)
                cost = cost + each * unsold(entry)
            end
        end
    end
    if units > 0 then return { unsold = units, each = math.floor(cost / units + 0.5) } end
    if last then return { unsold = 0, each = math.floor(last + 0.5) } end
    return nil
end

-- What is still waiting to be sold: units and what they cost.
function Ledger.Holding()
    local units, cost = 0, 0
    for _, entry in ipairs(entries()) do
        if entry.kind ~= "vendor" and entry.quantity > 0 then
            units = units + unsold(entry)
            cost = cost + entry.cost / entry.quantity * unsold(entry)
        end
    end
    return units, math.floor(cost + 0.5)
end

-- Called when one of the player's auctions is seen as sold. `gross` is the
-- sale price before the auction house's cut. Each auction is recorded once.
function Ledger.Sold(auctionID, itemID, quantity, gross)
    local list = sales()
    for index = #list, 1, -1 do
        if list[index].id == auctionID then return false end
    end
    -- A sale first met as gold in the mailbox (see Ledger.Collected) is the
    -- same sale, not a second one.
    for index = #list, 1, -1 do
        local entry = list[index]
        if entry.fromMail and not entry.id and entry.itemID == itemID
            and entry.quantity == (quantity or 1) and time() - entry.t < 3 * 86400 then
            entry.id = auctionID
            return false
        end
    end
    list[#list + 1] = {
        t = time(), id = auctionID, itemID = itemID, quantity = quantity or 1,
        net = math.floor(gross * (1 - ns.settings.auctionCut)),
        cost = takeCost(itemID, quantity or 1),
    }
    while #list > MAX_ENTRIES do table.remove(list, 1) end
    return true
end

-- Called when the gold from a sale is taken from the mailbox. Returns the
-- sale's record, marked as collected: the one noted when the auction was
-- seen sold, or, when Magpie never saw it sold, a new one made now.
function Ledger.Collected(itemID, quantity, gross)
    local list = sales()
    local found
    for _, entry in ipairs(list) do
        if entry.itemID == itemID and not entry.collected
            and (not quantity or entry.quantity == quantity) then
            found = entry
            break
        end
    end
    if not found then
        quantity = quantity or 1
        found = {
            t = time(), itemID = itemID, quantity = quantity, fromMail = true,
            net = math.floor(gross * (1 - ns.settings.auctionCut)),
            cost = takeCost(itemID, quantity),
        }
        list[#list + 1] = found
        while #list > MAX_ENTRIES do table.remove(list, 1) end
    end
    found.collected = true
    return found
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

-- The Profit tab: every sale seen, newest first.
function Ledger.Sales()
    local list, newest = sales(), {}
    for index = #list, 1, -1 do newest[#newest + 1] = list[index] end
    return newest
end

local function signed(copper)
    if copper < 0 then return "|cffff6060-" .. ns.FormatMoney(-copper) .. "|r" end
    return "|cff40e040+" .. ns.FormatMoney(copper) .. "|r"
end

function Ledger.RowText(entry)
    local name = ns.ItemName(entry.itemID)
    local text = ("%s x%d  "):format(name or ("item " .. entry.itemID), entry.quantity)
    if not entry.cost then
        return text .. ("sold for %s after the cut (purchase not seen)"):format(
            ns.FormatMoney(entry.net))
    end
    return text .. ("bought %s, sold %s after the cut, profit %s"):format(
        ns.FormatMoney(entry.cost), ns.FormatMoney(entry.net), signed(entry.net - entry.cost))
end

function Ledger.ButtonLabel() return nil end

function Ledger.StatusLine()
    local all = Ledger.SalesSummary()
    local units, cost = Ledger.Holding()
    local holding = units > 0 and (" Holding %d unsold, bought for %s."):format(
        units, ns.FormatMoney(cost)) or ""
    if all.sales == 0 then
        return "No sales seen yet. Sales are noted whenever your auctions are listed, in any auction house window." .. holding
    end
    local today, week = Ledger.SalesSummary(86400), Ledger.SalesSummary(604800)
    return ("Flip profit: today %s (%d), 7 days %s (%d), all %s (%d).%s"):format(
        signed(today.profit), today.flips, signed(week.profit), week.flips,
        signed(all.profit), all.flips, holding)
end

function Ledger.Clear()
    MagpieDB.ledger = {}
    MagpieDB.sales = {}
end

local function printSales()
    if Ledger.SalesSummary().sales == 0 then
        print("  no sales recorded yet. Sales are noted whenever your auctions are listed, in any auction house window.")
        return
    end
    print("  sales seen (income is after the auction house's cut):")
    for _, row in ipairs({ { "today", 86400 }, { "7 days", 604800 }, { "all", nil } }) do
        local s = Ledger.SalesSummary(row[2])
        print(("  %s: %d sold, income %s, real profit %s on %d whose purchase was seen"):format(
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
