-- Decides whether a listing is a deal, and ranks deals.
--
-- This file only does arithmetic. It never talks to the auction house.

local _, ns = ...

local Deals = {}
ns.Deals = Deals

-- What one unit is expected to bring in after the auction house's share.
function Deals.NetSale(marketValue, settings)
    settings = settings or ns.settings
    return math.floor(marketValue * (1 - settings.auctionCut)) - settings.depositPerUnit
end

-- How far over the 5-day average Now may be and still count for a quick flip.
Deals.NOW_CAP = 1.25
-- Why Both leaves an item out when holding pays but selling now would not.
Deals.LOSS_NOW = "selling now loses money"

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
            profit = known and (Deals.NetSale(reference, settings) - unitPrice) * quantity or 0,
            discount = math.max(0, 1 - unitPrice / reference),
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

    -- Two ways to sell it. Quick: list it with the others up now, at the
    -- going price. Hold: wait for the 5-day average. It is a deal when
    -- either way is cheap enough and pays. With nothing else listed only
    -- holding is known.
    local average = record.marketValue
    -- A Check passes the next live listing up as `live`: that is Now then.
    local now = type(live) == "number" and live > 0 and live
        or (not live and not record.exact and record.going and record.going > 0 and record.going) or nil
    local hold = (Deals.NetSale(average, settings) - unitPrice) * quantity
    local quick = now and (Deals.NetSale(now, settings) - unitPrice) * quantity or nil
    -- Now only counts for a quick flip when it is believable: not far over
    -- the 5-day average (one dear listing is not a market), and with the
    -- buy not a loss against that average either.
    local trusted = now and now <= average * Deals.NOW_CAP and hold >= 0
    -- No discount is asked for (Zach: smallest profit already says what is
    -- worth it). A way of selling counts when it makes money after the cut.
    local cheapHold = hold > 0
    local cheapQuick = trusted and quick > 0
    -- The player picks on the Deals window which way they sell: quick,
    -- hold, or both (either way pays).
    local sellMode = settings.sellMode or "both"
    if sellMode == "quick" then cheapHold = false elseif sellMode == "hold" then cheapQuick = false end
    if not cheapHold and not cheapQuick then return nil, "not cheap enough" end
    if not (cheapHold and hold >= settings.minProfit)
        and not (cheapQuick and quick >= settings.minProfit) then
        return nil, "profit too small"
    end
    -- With both ways ticked, an item that would lose money sold now is
    -- left out, even when holding pays (Zach: these should be hidden).
    -- A Check does the same with the live listings, so the scan goes by
    -- the same rule with the Now it has (a Check's, else the price
    -- file's). Until 0.17.19 the scan showed them and every Check turned
    -- them down: 16 of the 39 rows in Zach's list one evening.
    if sellMode == "both" and quick and quick < 0 then
        return nil, Deals.LOSS_NOW
    end

    -- The safer of the two prices is what the rest of Magpie goes by, or
    -- the one way of selling the player chose.
    local reference = now and now < average and now or average
    if sellMode == "quick" then reference = now elseif sellMode == "hold" then reference = average end
    local ratio = unitPrice / reference
    local profit = (Deals.NetSale(reference, settings) - unitPrice) * quantity
    local best = trusted and math.max(quick, hold) or hold
    if sellMode == "quick" then best = quick elseif sellMode == "hold" then best = hold end
    local quickOnly = not (cheapHold and hold >= settings.minProfit)

    -- Cheap, but hardly anyone buys it: still shown, flagged as a slow
    -- seller (Zach: flag them, do not leave them out).
    local slow = sold and sold < settings.minSalesPerDay or nil

    -- Confidence grows with history and tops out at the 5 days the usual
    -- price is measured over.
    local confidence = math.min(1, record.days / 5)
    return {
        kind = "market", itemID = itemID, unitPrice = unitPrice, quantity = quantity,
        cost = cost, reference = reference, average = average, now = now, profit = profit,
        quick = quick, hold = hold, offNow = now and 1 - unitPrice / now, offAvg = 1 - unitPrice / average,
        discount = math.max(0, 1 - ratio), days = record.days, hours = record.hours,
        score = best * confidence, sold = sold, exact = record.exact, quickOnly = quickOnly or nil,
        slow = slow,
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
