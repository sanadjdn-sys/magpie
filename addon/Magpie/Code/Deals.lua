-- Decides whether a listing is a deal, and ranks deals.
--
-- This file only does arithmetic. It never talks to the auction house.

local _, ns = ...

local Deals = {}
ns.Deals = Deals

-- The deposit for listing `quantity` of an item at the player's auction
-- length. The game works it out when it can; otherwise it is the share of
-- the vendor price the auction house takes for that length. 0 while the
-- game has not loaded the item. The game hands the deposit back when the
-- auction sells, so it is only lost on a listing that expires.
local DEPOSIT_RATE = { [1] = 0.15, [2] = 0.30, [3] = 0.60 } -- 12 h, 24 h, 48 h
function Deals.Deposit(itemID, quantity, settings)
    settings = settings or ns.settings
    quantity = quantity or 1
    if not itemID then return 0 end
    local duration = settings.postDuration or 2
    local fn = C_AuctionHouse and C_AuctionHouse.CalculateCommodityDeposit
    if type(fn) == "function" then
        local ok, cost = pcall(fn, itemID, duration, quantity)
        if ok and type(cost) == "number" and cost >= 0 then return cost end
    end
    if not (C_Item and C_Item.GetItemInfo) then return 0 end
    local ok, _, _, _, _, _, _, _, _, _, _, sellPrice = pcall(C_Item.GetItemInfo, itemID)
    if not ok or type(sellPrice) ~= "number" or sellPrice <= 0 then return 0 end
    return math.floor(sellPrice * quantity * (DEPOSIT_RATE[duration] or DEPOSIT_RATE[2]))
end

-- What one unit is expected to bring in after the auction house's share,
-- and, given the item, after one listing's deposit.
function Deals.NetSale(marketValue, settings, itemID)
    settings = settings or ns.settings
    return math.floor(marketValue * (1 - settings.auctionCut)) - settings.depositPerUnit
        - Deals.Deposit(itemID, 1, settings)
end

-- How far under the reference price a unit is, counting the deposit as
-- part of what it costs to flip.
function Deals.Off(unitPrice, reference, itemID, settings)
    if not reference or reference <= 0 then return 0 end
    return math.max(0, 1 - (unitPrice + Deals.Deposit(itemID, 1, settings)) / reference)
end

-- Judges one listing.
--   itemID      item being sold
--   unitPrice   buyout per unit, in copper
--   quantity    units in the listing (default 1)
--   vendorPrice what a vendor pays per unit, if known
--   version     the suffix id of random-stat gear, when the listing has one
--   live        true when the caller has the live listings and prices the
--               resale against those itself, so the price file's are ignored
-- Returns a deal table, or nil and a short reason.
function Deals.Evaluate(itemID, unitPrice, quantity, vendorPrice, settings, version, live)
    settings = settings or ns.settings
    quantity = quantity or 1
    if not unitPrice or unitPrice <= 0 then return nil, "no buyout" end
    local cost = unitPrice * quantity
    if cost > settings.maxSpendPerItem then return nil, "over spend cap" end

    -- An item on the watch list at or under the player's own price is
    -- flagged whatever its usual price is.
    local target = ns.Watch and ns.Watch.Target(itemID)
    if target and unitPrice <= target then
        local record = ns.Data.Get(itemID, version)
        local known = record and record.marketValue > 0
        local reference = known and record.marketValue or target
        return {
            kind = "watch", itemID = itemID, unitPrice = unitPrice, quantity = quantity,
            cost = cost, reference = reference, target = target,
            profit = known and (Deals.NetSale(reference, settings, itemID) - unitPrice) * quantity or 0,
            discount = Deals.Off(unitPrice, reference, itemID, settings),
            days = known and record.days or 0, hours = known and record.hours or 0,
            score = 1e12 - unitPrice / target, sold = ns.Data.SoldPerDay(itemID),
            exact = known and record.exact or nil,
        }
    end

    -- Selling to a vendor for more than the listing costs needs no history
    -- and carries no resale risk, so it is checked first.
    -- It still has to clear the smallest-profit setting like any other deal.
    if vendorPrice and vendorPrice > unitPrice then
        local profit = (vendorPrice - unitPrice) * quantity
        if profit < settings.minProfit then return nil, "profit too small" end
        return {
            kind = "vendor", itemID = itemID, unitPrice = unitPrice, quantity = quantity,
            cost = cost, reference = vendorPrice, profit = profit,
            discount = 1 - unitPrice / vendorPrice, days = 0, hours = 0, score = profit,
        }
    end

    local record = ns.Data.Get(itemID, version)
    if not record or record.marketValue <= 0 then return nil, "no price history" end
    if record.hours < settings.minHours then return nil, "not enough history" end
    local sold = ns.Data.SoldPerDay(itemID)
    if sold == nil and ns.Data.HasSales() then sold = 0 end -- measured, and none left the house

    -- What it can be sold for. With other listings up, that is what they
    -- sit at now; the 5-day average only when that is lower, so one
    -- overpriced listing cannot invent a profit. With nothing else listed
    -- the 5-day average is all there is to go on.
    local average = record.marketValue
    local now = not live and not record.exact and record.going and record.going > 0 and record.going or nil
    local reference = now and now < average and now or average

    -- The deposit counts as part of the price: it is paid to relist.
    local deposit = Deals.Deposit(itemID, 1, settings)
    local ratio = (unitPrice + deposit) / reference
    if ratio > settings.maxPriceRatio then return nil, "not cheap enough" end

    local profit = (Deals.NetSale(reference, settings, itemID) - unitPrice) * quantity
    if profit < settings.minProfit then return nil, "profit too small" end

    -- Cheap, but hardly anyone buys it: left out, and counted by the scan.
    if sold and sold < settings.minSalesPerDay then return nil, "sells too slowly" end

    -- Confidence grows with history and tops out at the 5 days the usual
    -- price is measured over.
    local confidence = math.min(1, record.days / 5)
    return {
        kind = "market", itemID = itemID, unitPrice = unitPrice, quantity = quantity,
        cost = cost, reference = reference, average = average, now = now, profit = profit,
        discount = 1 - ratio, deposit = deposit * quantity, days = record.days, hours = record.hours,
        score = profit * confidence, sold = sold, exact = record.exact,
    }
end

function Deals.Sort(list)
    table.sort(list, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.itemID < b.itemID
    end)
    return list
end

-- Deals visible in the price file itself: items whose lowest listing in the
-- latest cloud snapshot sits far below their market value. The snapshot can
-- be an hour or more old, so these are leads to check, not live listings.
function Deals.FromPriceFile(settings)
    settings = settings or ns.settings
    local found = {}
    for itemID, record in pairs(ns.Data.All()) do
        if record.min and record.min > 0 then
            local deal = Deals.Evaluate(itemID, record.min, 1, nil, settings)
            if deal then found[#found + 1] = deal end
        end
    end
    return Deals.Sort(found)
end
