-- Checks a deal against the live listings and buys it when the player clicks.
--
-- Nothing in this file spends gold by itself. Every function that looks up
-- or buys is called straight from a button click, one click per step:
--   Check    looks up the live listings for one item (reads only)
--   Buy      buys one item auction, or asks the game for a commodity quote
--   Confirm  accepts that commodity quote
--   Check all  looks up every deal on the list, one after the other
--              (reads only, like Check: it never buys anything)
-- Buying has no queue and no loop: one deal is bought at a time, each
-- from its own clicks.

local _, ns = ...

local Buy = {}
ns.Buy = Buy

local active -- the deal being checked or bought, if any

local function api(name, ...)
    local fn = C_AuctionHouse and C_AuctionHouse[name]
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
end

local batch -- the Check all run, if one is going: { list, at, current, passed, down }
local batchStep -- set further down

local function refresh()
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    if active and ns.AnnounceStage then ns.AnnounceStage(active) end
    -- Check all: the deal it was waiting on has its answer, so the next one
    -- is looked up after a short gap.
    local run = batch
    if run and run.current and run.current.stage ~= "checking" then
        local done = run.current
        run.current = nil
        if done.stage == "ready" then run.passed = run.passed + 1 else run.down = run.down + 1 end
        batchStep(run, Buy.BATCH_GAP)
    end
end

local function fail(deal, message)
    deal.stage = "failed"
    deal.note = message
    refresh()
    if active == deal then active = nil end
end

-- A deal a check turned down is remembered for a while, with the cheapest
-- price and the number listed the scan saw, so the next scans leave it out.
-- It shows again once those change (a cheaper listing, or rivals sold) or
-- the memory runs out.
Buy.REMEMBER_SECONDS = 3 * 3600
Buy.RESHOW_CHEAPER = 0.05 -- the cheapest now at least this share under the checked price
Buy.RESHOW_FEWER = 0.25   -- at least this share fewer listed (one, for a handful)

local function keyText(key)
    return ("%d:%d:%d"):format(key.itemID or 0, key.itemLevel or 0, key.itemSuffix or 0)
end

local function checkedStore()
    MagpieDB = MagpieDB or {}
    MagpieDB.checked = MagpieDB.checked or {}
    return MagpieDB.checked
end

local function remember(deal)
    if deal.kind == "shop" or deal.kind == "watch" or type(deal.itemKey) ~= "table" then return end
    local price = deal.scanPrice or deal.unitPrice
    if not price then return end
    checkedStore()[keyText(deal.itemKey)] = { at = time(), price = price, listed = deal.listed }
end

-- True when a scan row is one a check already turned down and nothing about
-- its listings has changed since.
function Buy.TurnedDown(key, minPrice, listed)
    local store = checkedStore()
    local entry = key and store[keyText(key)]
    if not entry then return false end
    if time() - entry.at > Buy.REMEMBER_SECONDS then
        store[keyText(key)] = nil
        return false
    end
    -- Worth a look again when it is clearly cheaper now, or clearly fewer
    -- are listed (rivals sold). A copper off, or a few units of a big stack
    -- sold, happens between every two scans and brought the same turned-down
    -- deals back each time (Zach: Check did not hide them).
    local cheaper = minPrice <= entry.price * (1 - Buy.RESHOW_CHEAPER)
    local fewer = entry.listed and listed
        and listed <= entry.listed - math.max(1, math.ceil(entry.listed * Buy.RESHOW_FEWER))
    if cheaper or fewer then
        store[keyText(key)] = nil
        return false
    end
    return true
end

-- The live Now each Check found, kept until the player logs out or
-- reloads (Zach: checked prices should hold until relog). The next scans
-- judge the item against it instead of the hourly price file's, so an item
-- a Check showed has no margin stays out of the Deals list.
--   now   the next listing up after the cheapest (nil: nothing else listed)
--   best  the cheapest listing the Check saw
local liveNow = {}

local function rememberNow(deal, best, now)
    if deal.kind == "shop" or type(deal.itemKey) ~= "table" or not best then return end
    liveNow[keyText(deal.itemKey)] = { now = now, best = best, at = time() }
    -- The row shows the live Now too, also when the Check turns it down.
    if deal.kind == "market" then deal.now, deal.stale = now, nil end
end

-- The Now a Check found for this item this session, for a scan row whose
-- cheapest listing is `minPrice`. A listing cheaper than the checked one
-- pushes the checked one into second place, so that becomes Now. Returns
-- a price, true when a Check found nothing else listed, or nil when the
-- item has not been checked since login.
function Buy.CheckedNow(key, minPrice)
    local entry = key and liveNow[keyText(key)]
    if not entry then return nil end
    local now = entry.now
    if minPrice and minPrice < entry.best then
        now = now and math.min(now, entry.best) or entry.best
    end
    return now or true
end

function Buy.ForgetChecks()
    local count = 0
    for key in pairs(liveNow) do liveNow[key] = nil end
    for key in pairs(checkedStore()) do
        checkedStore()[key] = nil
        count = count + 1
    end
    return count
end

-- A check that found the deal does not pay.
local function dud(deal, message)
    remember(deal)
    deal.turnedDown = true
    return fail(deal, message)
end

local function sameKey(a, b, idOnly)
    if idOnly then return type(a) == "table" and type(b) == "table" and a.itemID == b.itemID end
    return type(a) == "table" and type(b) == "table" and a.itemID == b.itemID
        and (a.itemLevel or 0) == (b.itemLevel or 0)
        and (a.itemSuffix or 0) == (b.itemSuffix or 0)
end

local function canAfford(cost)
    return not GetMoney or GetMoney() >= cost
end

Buy.CHECK_SECONDS = 8
local checks = 0

-- Step 1, from a click: look up the live listings for this deal.
function Buy.Check(deal)
    if not ns.Scanner.IsOpen() then return false, "open the auction house first" end
    -- A scan still asking for pages and a lookup at the same moment make
    -- the game drop one of them ("you are doing that too fast"), so the
    -- scan pauses for the click and carries on once it is done (Zach).
    if ns.Scanner.IsScanning() then ns.Scanner.Pause() end
    -- Same call the Phase 0 probe verified on the live client.
    local ok, err = api("SendSearchQuery", deal.itemKey, {}, false)
    if not ok then return false, "the game refused the lookup (" .. tostring(err) .. ")" end
    -- Moving to another item drops whatever was half done on the last one.
    if active and active ~= deal then
        if active.stage == "quoting" or active.stage == "confirm" then
            api("CancelCommoditiesPurchase")
        end
        -- A deal a Check passed keeps its live numbers and a mark, but needs
        -- one more Check before it can be bought: the game only buys from the
        -- item whose listings it is showing.
        if active.stage == "ready" then active.passed = true end
        if active.stage ~= "sent" then active.stage = "found" end
    end
    deal.passed, deal.turnedDown = nil, nil
    active = deal
    deal.since = time()
    ns.Scanner.Clicked()
    deal.stage, deal.note = "checking", nil
    -- A check starts again from the usual price, not from what the last
    -- check found others listing at.
    deal.usual = deal.usual or deal.average or deal.reference
    deal.reference, deal.rivals = deal.usual, nil
    -- A lookup the game never answers must not leave the row checking
    -- forever, which would also hold the auto-scan back.
    checks = checks + 1
    local id = checks
    deal.checkID = id
    if C_Timer and C_Timer.After then
        C_Timer.After(Buy.CHECK_SECONDS, function()
            if deal.stage == "checking" and deal.checkID == id then
                fail(deal, "the game did not answer, press Check again")
            end
        end)
    end
    refresh()
    return true
end

-- What a flip can realistically be sold for, from the live listings.
-- `rivalPrice` is the price the player would have to beat, from the
-- listings left after buying. Quick: sold just under that. Hold: sold at
-- the 5-day average. Returns the safer profit of the two, or nil when
-- neither pays enough.
-- The row's Now, Off, Quick and Hold from what a Check found, so the row
-- shows the live numbers whether the Check passes it or turns it down
-- (Zach: a turned-down row showed the live Now beside the scan's Quick).
local function measure(deal, rivalPrice, unit, quantity, settings)
    local average = deal.usual or deal.reference
    deal.now, deal.stale = rivalPrice, nil -- the live price replaces the price file's
    deal.hold = (ns.Deals.NetSale(average, settings) - unit) * quantity
    deal.quick = rivalPrice and (ns.Deals.NetSale(rivalPrice - 1, settings) - unit) * quantity or nil
    deal.offAvg = 1 - unit / average
    deal.offNow = rivalPrice and 1 - unit / rivalPrice or nil
    return average
end

local function resale(deal, rivalPrice, unit, quantity, settings)
    local average = measure(deal, rivalPrice, unit, quantity, settings)
    local sellMode = settings.sellMode or "both"
    -- Both ticked: a quick sale at a loss turns the deal down, even when
    -- holding would pay (Zach: Checked deals with a negative quick sale
    -- kept coming back).
    if sellMode == "both" and deal.quick and deal.quick < 0 then return nil end
    local holdPays = sellMode ~= "quick" and deal.hold >= settings.minProfit
    local quickPays = sellMode ~= "hold" and deal.quick and deal.quick >= settings.minProfit
    if not holdPays and not quickPays then return nil end
    if sellMode == "hold" then return deal.hold end
    local price = average
    if sellMode == "quick" and rivalPrice then
        price = rivalPrice - 1
        deal.rivals, deal.reference = rivalPrice, price
    elseif rivalPrice and rivalPrice - 1 < price then
        price = rivalPrice - 1
        deal.rivals = rivalPrice
        deal.reference = price
    end
    return (ns.Deals.NetSale(price, settings) - unit) * quantity
end

-- Every live search row of an item, for the one-seller risk flag.
local function rows(getter, key, count)
    local out = {}
    for index = 1, count do
        local ok, row = api(getter, key, index)
        if ok and type(row) == "table" then out[#out + 1] = row end
    end
    return out
end

-- An item's listings arrived: find the cheapest buyout and judge it again
-- with the real price.
local function onItemResults(itemKey)
    local deal = active
    if not deal or deal.stage ~= "checking"
        or not sameKey(deal.itemKey, itemKey, deal.kind == "shop") then return end
    local okN, count = api("GetNumItemSearchResults", deal.itemKey)
    deal.topShare = ns.Risk.TopShare(rows("GetItemSearchResultInfo", deal.itemKey, okN and count or 0))
    local best, second -- the cheapest listing, and the price of the next one
    for index = 1, (okN and count or 0) do
        local ok, row = api("GetItemSearchResultInfo", deal.itemKey, index)
        if ok and type(row) == "table" and row.auctionID and not row.containsOwnerItem
            and row.buyoutAmount and row.buyoutAmount > 0 then
            -- On this client an item row groups identical auctions: its
            -- quantity is how many are up, its buyout the price of one, and
            -- one purchase buys one of them.
            local unit, many = row.buyoutAmount, (row.quantity or 1) > 1
            if not best or unit < best.unit then
                if best then second = best.unit end
                best = { unit = unit, quantity = 1, auctionID = row.auctionID, total = unit }
                if many then second = unit end
            elseif not second or unit < second then
                second = unit
            end
        end
    end
    if not best then return dud(deal, "no buyout listed any more") end
    rememberNow(deal, best.unit, second)
    -- Shopping: the cheapest listing is taken as long as it is within the
    -- player's own price, whatever the usual price is.
    if deal.kind == "shop" then
        if deal.target and best.unit > deal.target then
            return fail(deal, "cheapest is " .. ns.FormatMoney(best.unit) .. ", over your price")
        end
        deal.unitPrice, deal.quantity, deal.cost = best.unit, best.quantity, best.total
        deal.profit = deal.reference > 0 and (ns.Deals.NetSale(deal.reference) - best.unit) * best.quantity or 0
        deal.discount = deal.reference > 0 and math.max(0, 1 - best.unit / deal.reference) or 0
        deal.auctionID, deal.commodity = best.auctionID, false
        deal.stage = "ready"
        return refresh()
    end
    local fresh, reason = ns.Deals.Evaluate(deal.itemID, best.unit, best.quantity,
        deal.kind == "vendor" and deal.reference or nil, nil, deal.itemKey.itemSuffix, second or true)
    if not fresh then
        if deal.kind == "market" and (deal.usual or deal.reference) then
            measure(deal, second, best.unit, best.quantity, ns.settings)
        end
        return dud(deal, "not a deal now (" .. tostring(reason) .. ")")
    end
    if fresh.kind == "market" then
        -- The next listing up is what this one would have to be sold under.
        local profit = resale(deal, second, best.unit, best.quantity, ns.settings)
        if not profit then
            if not second then return dud(deal, "nothing else listed to sell under") end
            if deal.quick and deal.quick < 0 then
                return dud(deal, "others are listed at " .. ns.FormatMoney(second) .. ", selling now loses money")
            end
            return dud(deal, "others are listed at " .. ns.FormatMoney(second) .. ", too little profit")
        end
        fresh.profit = profit
        fresh.discount = math.max(0, 1 - best.unit / deal.reference)
        deal.score = math.max(deal.quick or deal.hold, deal.hold)
    end
    deal.unitPrice, deal.quantity, deal.cost = best.unit, best.quantity, best.total
    deal.profit, deal.discount = fresh.profit, fresh.discount
    deal.auctionID, deal.commodity = best.auctionID, false
    deal.stage = "ready"
    refresh()
end

-- The price to beat after buying `quantity` units: where the listings left
-- add up to as many units as were bought. A stray unit does not set it.
local function rivalFor(left, quantity)
    local rival, units = nil, 0
    for _, row in ipairs(left) do
        units = units + row[2]
        rival = row[1]
        if units >= quantity then break end
    end
    return rival
end

-- What `quantity` units bought for `total` make once resold, the way the
-- player sells (Quick, Hold or Both), as the Check's resale step judges it.
-- nil when that way of selling cannot be judged or loses on the quick sale.
local function flipProfit(quantity, total, rival, average, settings)
    local NetSale = ns.Deals.NetSale
    local sellMode = settings.sellMode or "both"
    local hold = NetSale(average, settings) * quantity - total
    local quick = rival and NetSale(rival - 1, settings) * quantity - total or nil
    if sellMode == "hold" then return hold end
    if sellMode == "quick" then return quick end
    if quick and quick < 0 then return nil end
    local price = rival and math.min(average, rival - 1) or average
    return NetSale(price, settings) * quantity - total
end

-- How many of each listing a flip should take: the number of the cheapest
-- units that makes the most money once resold, within `budget`. Taking
-- more cheap units can raise the price to beat as well as the cost, so
-- each stopping point is tried. Returns units per listing, by position.
function Buy.BestTake(listings, budget, average, settings)
    local best, bestAt, bestPart = nil, 0, 0
    local quantity, total = 0, 0
    for stop = 1, #listings do
        local row = listings[stop]
        local units = row.quantity or 0
        local room = math.floor((budget - total) / row.unitPrice)
        local part = math.min(units, room)
        if part <= 0 then break end
        quantity, total = quantity + part, total + part * row.unitPrice
        local left = {}
        if units > part then left[1] = { row.unitPrice, units - part } end
        for index = stop + 1, #listings do
            left[#left + 1] = { listings[index].unitPrice, listings[index].quantity or 0 }
        end
        local profit = flipProfit(quantity, total, rivalFor(left, quantity), average, settings)
        if profit and (not best or profit > best) then best, bestAt, bestPart = profit, stop, part end
        if part < units then break end -- the spend cap is reached
    end
    local plan = {}
    for index = 1, bestAt do
        plan[index] = index == bestAt and bestPart or (listings[index].quantity or 0)
    end
    return plan
end

-- A commodity's listings arrived: take the cheapest units that are still
-- priced as a deal, up to the spend cap.
local function onCommodityResults(itemID)
    local deal = active
    if not deal or deal.stage ~= "checking" or deal.itemID ~= itemID then return end
    local settings = ns.settings
    local limit
    local shopping = deal.kind == "shop"
    local budget = shopping and math.huge or settings.maxSpendPerItem
    if shopping then
        limit = deal.target or math.huge
    elseif deal.kind == "vendor" then
        limit = deal.reference - 1
    elseif deal.kind == "watch" then
        limit = deal.target
    end
    local okN, count = api("GetNumCommoditySearchResults", itemID)
    deal.topShare = ns.Risk.TopShare(rows("GetCommoditySearchResultInfo", itemID, okN and count or 0))
    -- The listings, cheapest first, without the player's own.
    local listings = {}
    for index = 1, (okN and count or 0) do
        local ok, row = api("GetCommoditySearchResultInfo", itemID, index)
        if not ok or type(row) ~= "table" or not row.unitPrice then break end
        if not row.containsOwnerItem then listings[#listings + 1] = row end
    end
    -- A flip takes however many of the cheapest units make the most money
    -- once resold, up to the spend cap. No discount is asked for (Zach:
    -- smallest profit says what is worth it); the total still has to clear
    -- the smallest profit below.
    local market = not shopping and deal.kind ~= "vendor" and deal.kind ~= "watch"
    local plan = market and Buy.BestTake(listings, budget, deal.usual or deal.reference, settings)
    local quantity, total, cheapest = 0, 0, nil
    local left, leftUnits = {}, 0 -- what stays listed after the purchase: { price, units }
    local taking = true
    for index, row in ipairs(listings) do
        if limit and row.unitPrice > limit then taking = false end
        local take = 0
        if plan then
            take = plan[index] or 0
            if take < (row.quantity or 0) then taking = false end
        elseif taking then
            local room = math.floor((budget - total) / row.unitPrice)
            take = math.min(row.quantity or 0, room)
            if shopping then take = math.min(take, deal.want - quantity) end
            if take <= 0 then take, taking = 0, false end
        end
        if take > 0 then
            quantity = quantity + take
            total = total + take * row.unitPrice
            cheapest = cheapest or row.unitPrice
        end
        local stays = (row.quantity or 0) - take
        if stays > 0 then
            left[#left + 1] = { row.unitPrice, stays }
            leftUnits = leftUnits + stays
        end
        -- Enough is known once the rivals outnumber what would be bought.
        if not taking and leftUnits >= math.max(quantity, 1) then break end
    end
    if quantity == 0 then
        return (shopping and fail or dud)(deal, shopping and "none at your price" or "gone (not cheap enough now)")
    end
    local profit
    if shopping then
        profit = deal.reference > 0 and ns.Deals.NetSale(deal.reference, settings) * quantity - total or 0
    elseif deal.kind == "vendor" then
        profit = deal.reference * quantity - total
        if profit < settings.minProfit then return dud(deal, "gone (profit too small)") end
    elseif deal.kind == "watch" then
        profit = ns.Deals.NetSale(deal.reference, settings) * quantity - total
    else
        -- The price to beat: where the stock still listed adds up to as many
        -- units as would be bought. A stray unit or two does not set it.
        local rival, units = nil, 0
        for _, row in ipairs(left) do
            units = units + row[2]
            rival = row[1]
            if units >= quantity then break end
        end
        rememberNow(deal, cheapest, rival)
        profit = resale(deal, rival, total / quantity, quantity, settings)
        if not profit then
            if rival and deal.quick and deal.quick < 0 then
                return dud(deal, "others are listed at " .. ns.FormatMoney(rival) .. ", selling now loses money")
            end
            if rival and rival - 1 < deal.reference then
                return dud(deal, "others are listed at " .. ns.FormatMoney(rival) .. ", too little profit")
            end
            return dud(deal, "gone (profit too small)")
        end
    end
    deal.unitPrice, deal.quantity, deal.cost = total / quantity, quantity, total
    deal.profit = profit
    deal.discount = deal.reference > 0 and math.max(0, 1 - deal.unitPrice / deal.reference) or 0
    deal.auctionID, deal.commodity = nil, true
    deal.stage = "ready"
    refresh()
end

-- Step 2, from a click: buy the item auction, or ask for a commodity quote.
function Buy.Purchase(deal)
    deal.since = time()
    ns.Scanner.Clicked()
    if ns.Scanner.IsScanning() then ns.Scanner.Pause() end
    if deal ~= active or deal.stage ~= "ready" then return false, "check the item first" end
    if not ns.Scanner.IsOpen() then return false, "open the auction house first" end
    if not canAfford(deal.cost) then return false, "not enough gold" end
    if deal.commodity then
        local ok, err = api("StartCommoditiesPurchase", deal.itemID, deal.quantity)
        if not ok then return false, "the game refused (" .. tostring(err) .. ")" end
        deal.stage = "quoting"
    else
        local ok, err = api("PlaceBid", deal.auctionID, deal.cost)
        if not ok then return false, "the game refused (" .. tostring(err) .. ")" end
        deal.stage = "sent"
    end
    refresh()
    return true
end

-- The game quoted a total for the commodity purchase. A higher total than
-- the one shown means cheaper units sold in the meantime, so it is dropped.
local function onQuote(_, totalPrice)
    local deal = active
    if not deal or deal.stage ~= "quoting" then return end
    if type(totalPrice) ~= "number" or totalPrice > deal.cost then
        api("CancelCommoditiesPurchase")
        return fail(deal, "price went up, not bought")
    end
    deal.cost = totalPrice
    deal.stage = "confirm"
    refresh()
end

-- Step 3, from a click, commodities only: accept the quote.
function Buy.Confirm(deal)
    deal.since = time()
    ns.Scanner.Clicked()
    if ns.Scanner.IsScanning() then ns.Scanner.Pause() end
    if deal ~= active or deal.stage ~= "confirm" then return false, "nothing to confirm" end
    if not canAfford(deal.cost) then return false, "not enough gold" end
    local ok, err = api("ConfirmCommoditiesPurchase", deal.itemID, deal.quantity)
    if not ok then return false, "the game refused (" .. tostring(err) .. ")" end
    deal.stage = "sent"
    refresh()
    return true
end

local function bought(deal)
    ns.Print(("bought %s for %s."):format(ns.ItemLabel(deal.itemID), ns.FormatMoney(deal.cost)))
    active = nil
    if deal.kind == "shop" then
        -- Shopping is for use, not resale, so it stays out of the profit log.
        ns.Shop.Bought(deal)
    else
        ns.Ledger.Bought(deal)
        ns.Scanner.Remove(deal)
    end
end

-- Check all, from one click: looks up every deal on the list in turn, the
-- same way a Check click does, so the ones that no longer pay are turned
-- down (and hidden from later scans) and the rest show their live price.
-- It only reads listings. Each purchase still takes its own clicks.
Buy.BATCH_GAP = 1   -- seconds between two lookups, so the game is not rushed
Buy.BATCH_WAIT = 0.5 -- seconds to wait again when the game is not ready yet
Buy.BATCH_READY_MAX = 3 -- seconds to wait for "ready" before asking anyway
-- A Check all that has not moved on for this long has lost its way (a
-- lookup that never came back, a timer that never fired) and is ended, so
-- it can never hold the auto-scan back for good.
Buy.BATCH_STALE = 20

local function stillListed(deal)
    for _, other in ipairs(ns.Scanner.Deals() or {}) do
        if other == deal then return true end
    end
    return false
end

local function finishBatch(run, message)
    if batch ~= run then return end
    batch = nil
    -- What it turned down leaves the list, as later scans leave it out.
    for _, deal in ipairs(run.list) do
        if deal.turnedDown and deal.stage == "failed" and stillListed(deal) then ns.Scanner.Remove(deal) end
    end
    ns.Scanner.Clicked()
    if message then ns.Print(message) end
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

batchStep = function(run, delay)
    if batch ~= run then return end
    run.touched = time()
    local function go()
        if batch ~= run or run.current then return end
        if not ns.Scanner.IsOpen() then return finishBatch(run) end
        -- The game says when it can take another request; wait a little
        -- for it, but not for ever (it may never say so on this client).
        local okReady, ready = api("IsThrottledMessageSystemReady")
        if okReady and ready == false and C_Timer and C_Timer.After then
            run.waiting = run.waiting or time()
            if time() - run.waiting < Buy.BATCH_READY_MAX then
                C_Timer.After(Buy.BATCH_WAIT, go)
                return
            end
        end
        run.waiting = nil
        run.touched = time()
        while run.at < #run.list do
            run.at = run.at + 1
            local deal = run.list[run.at]
            if deal.stage == "found" and stillListed(deal) then
                local ok, problem = Buy.Check(deal)
                if not ok then
                    return finishBatch(run, "Check all stopped: " .. tostring(problem) .. ".")
                end
                run.current = deal
                if deal.stage ~= "checking" then refresh() end
                return
            end
        end
        finishBatch(run, ("Check all done: %d still deals, %d turned down."):format(run.passed, run.down))
    end
    if delay and delay > 0 and C_Timer and C_Timer.After then
        C_Timer.After(delay, go)
    else
        go()
    end
end

function Buy.CheckAll()
    if batch then return false, "already checking" end
    if not ns.Scanner.IsOpen() then return false, "open the auction house first" end
    local list = {}
    for _, deal in ipairs(ns.Scanner.Deals() or {}) do
        if deal.stage == "found" and deal.kind ~= "shop" and not deal.passed then list[#list + 1] = deal end
    end
    if #list == 0 then return false, "nothing left to check" end
    batch = { list = list, at = 0, passed = 0, down = 0 }
    batchStep(batch)
    return true
end

-- Stops a Check all part way. The lookup already sent still gets its answer.
function Buy.StopAll()
    if not batch then return false end
    local run = batch
    finishBatch(run, ("Check all stopped: %d still deals, %d turned down."):format(run.passed, run.down))
    return true
end

function Buy.CheckingAll()
    if batch and time() - (batch.touched or 0) >= Buy.BATCH_STALE then
        finishBatch(batch, "Check all stopped: the game stopped answering.")
    end
    if not batch then return nil end
    return batch.at, #batch.list
end

-- Called when the auction house closes or a new scan replaces the list.
-- `keepReady`: an auto-scan leaves a checked deal waiting for its Buy
-- click alone, so its Buy button stays (Zach: Check must end at Buy).
function Buy.Reset(keepReady)
    if batch and not keepReady then batch = nil end
    if keepReady and active and active.stage == "ready" then return end
    if active and (active.stage == "quoting" or active.stage == "confirm") then
        api("CancelCommoditiesPurchase")
    end
    active = nil
end

function Buy.Active() return active end

-- A new scan's list keeps the checked deal waiting for its Buy click in
-- place of the fresh row for the same item, so the Buy button survives.
function Buy.Carry(deals)
    if not active or active.stage ~= "ready" or active.kind == "shop" then return deals end
    for index, deal in ipairs(deals) do
        if deal ~= active and deal.itemID == active.itemID and sameKey(deal.itemKey, active.itemKey) then
            deals[index] = active
            return deals
        end
    end
    return deals
end

-- Whether the auto-scan should wait: a deal is being looked up, has been
-- looked up and waits for its Buy click, or is being bought. A fresh scan
-- would replace the row under the player's mouse. The wait is short (Zach:
-- 10 seconds after a Check or Buy), then the auto-scan carries on.
Buy.HOLD_SECONDS = 10
function Buy.HoldsScan()
    if batch then
        if time() - (batch.touched or 0) < Buy.BATCH_STALE then return true end
        finishBatch(batch, "Check all stopped: the game stopped answering.")
    end
    if not active then return false end
    local stage = active.stage
    if stage ~= "checking" and stage ~= "ready" and stage ~= "quoting"
        and stage ~= "confirm" and stage ~= "sent" then
        return false
    end
    return time() - (active.since or 0) < Buy.HOLD_SECONDS
end

local frame = CreateFrame("Frame")
for _, event in ipairs({
    "ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_UPDATED",
    "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
    "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
    "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR",
    "AUCTION_HOUSE_CLOSED",
}) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, ...)
    local deal = active
    if event == "ITEM_SEARCH_RESULTS_UPDATED" then
        onItemResults(...)
    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        onCommodityResults(...)
    elseif event == "COMMODITY_PRICE_UPDATED" then
        onQuote(...)
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Buy.Reset()
    elseif not deal then
        return
    elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
        if deal.stage == "quoting" then fail(deal, "no longer available") end
    elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
        if deal.stage == "sent" and deal.commodity then bought(deal) end
    elseif event == "COMMODITY_PURCHASE_FAILED" then
        if deal.commodity then fail(deal, "purchase failed") end
    elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
        local auctionID = ...
        if deal.stage == "sent" and not deal.commodity
            and (auctionID == nil or auctionID == deal.auctionID) then
            bought(deal)
        end
    elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
        if deal.stage == "sent" or deal.stage == "quoting" or deal.stage == "confirm" then
            fail(deal, "the game reported an error")
        end
    end
end)
