-- Scans the auction house and turns the results into a list of deals.
--
-- A scan is one browse query, paged to the end. It only reads. It starts
-- when the player presses Scan or types /magpie scan (or the auto-scan
-- setting the player turned on), and it uses the game's own paging calls at
-- the pace the game allows. Pages are never asked for any faster: the game
-- sets the speed, and a scan that pushes gets its requests dropped.
--
-- A scan shows its deals as the pages come in, so the first ones are up
-- within seconds. A scan the player started shows only what it has found;
-- an auto-scan adds what it finds to the list already up, so nothing the
-- player is looking at disappears. The finished scan then judges every row
-- again, all together, and that list replaces the one built on the way.
--
-- A Check or Buy click pauses the scan rather than ending it: no page is
-- asked for while the game answers the click, and paging carries on from
-- where it was once the click is done (or Scan is pressed).

local _, ns = ...

local Scanner = {}
ns.Scanner = Scanner

local MAX_PAGES = 400 -- safety stop; a full scan was 63 pages when measured

local state = {
    open = false,     -- is the auction house window open
    run = nil,        -- { started, pages } while a scan is in progress
    deals = {},       -- result of the last finished scan
    scannedAt = nil,  -- time() of the last finished scan
    seen = 0,         -- item rows in the last finished scan
    slow = 0,         -- slow sellers in the last scan: left out, or tagged when shown
    lossy = 0,        -- left out with Both ticked: holding pays, selling now loses money
    partial = nil,    -- deals found so far by a scan the player started, while it runs
}

local listeners = {}
local announce -- defined further down
local coin -- defined further down

-- Other files ask to be told when something changes (progress, new deals).
function Scanner.OnChange(fn)
    listeners[#listeners + 1] = fn
end

local function changed(what)
    for _, fn in ipairs(listeners) do fn(what) end
end

local function api(name, ...)
    local fn = C_AuctionHouse and C_AuctionHouse[name]
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
end

local function now()
    return GetTime and GetTime() or 0
end

local function vendorPrice(itemID)
    if not (C_Item and C_Item.GetItemInfo) then return nil end
    local ok, _, _, _, _, _, _, _, _, _, _, sellPrice = pcall(C_Item.GetItemInfo, itemID)
    if ok and type(sellPrice) == "number" and sellPrice > 0 then return sellPrice end
    return nil
end

-- Stackable goods sell in any amount, so one unit's profit says little.
-- This judges the item as if everything listed sold at the lowest price, up
-- to the spend cap. It is deliberately hopeful: the Check step reads the
-- real listings and keeps only the units that are actually cheap.
local function isStackable(itemID)
    local fn = C_AuctionHouse and C_AuctionHouse.GetItemCommodityStatus
    if type(fn) ~= "function" then return false end
    local ok, status = pcall(fn, itemID)
    local kinds = Enum and Enum.ItemCommodityStatus
    return ok and status ~= nil and status ~= (kinds and kinds.Item or 1)
end

local function bulkDeal(row, vendor, settings, live)
    settings = settings or ns.settings
    local total = row.totalQuantity or 1
    if total <= 1 or not isStackable(row.itemKey.itemID) then return nil end
    local quantity = math.min(total, math.floor(settings.maxSpendPerItem / row.minPrice))
    if quantity <= 1 then return nil end
    local deal, reason = ns.Deals.Evaluate(row.itemKey.itemID, row.minPrice, quantity, vendor, settings,
        nil, live)
    if deal then deal.bulk = true end
    return deal, reason
end

-- Grey items, and white weapons and armour, are bought by almost nobody,
-- so whatever they are listed at says little about what they sell for.
function Scanner.IsJunk(itemID, itemKey)
    if not C_Item then return false end
    local quality
    if C_Item.GetItemQualityByID then
        local ok, found = pcall(C_Item.GetItemQualityByID, itemID)
        if ok then quality = found end
    end
    -- The auction house knows the quality of what it lists even when the
    -- item itself has not loaded yet.
    if type(quality) ~= "number" and itemKey and C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo then
        local ok, info = pcall(C_AuctionHouse.GetItemKeyInfo, itemKey)
        if ok and type(info) == "table" then quality = info.quality end
    end
    if quality == 0 then return true end
    if type(quality) == "number" and quality > 1 then return false end
    if not C_Item.GetItemInfoInstant then return false end
    -- White, or not known yet: weapons and armour are left out either way,
    -- since a green one shows once the game has loaded it.
    local ok, _, _, _, _, _, classID = pcall(C_Item.GetItemInfoInstant, itemID)
    return ok and (classID == 2 or classID == 4)
end

-- The filters a judged deal goes through. Returns the deal, or nil and why
-- it is left out.
local function sift(deal, key, row, settings, variants)
    if deal.slow and settings.skipSlow ~= false then return nil, "slow" end
    -- Junk is only worth flagging when a vendor pays more for it.
    if deal.kind == "market" and settings.skipJunk and Scanner.IsJunk(key.itemID, key) then
        return nil, "junk"
    end
    -- Gear that comes in versions ("of the Monkey" and so on) is worth a
    -- different amount per version, which a price alone cannot show.
    if deal.kind == "market" and settings.skipRandomStats
        and ((key.itemSuffix and key.itemSuffix ~= 0) or variants[key.itemID] > 1) then
        return nil, "versions"
    end
    -- Checked already and turned down, with nothing changed since.
    if deal.kind ~= "watch" and ns.Buy.TurnedDown(key, row.minPrice, row.totalQuantity) then
        return nil, "checked"
    end
    return deal
end

-- Turns browse rows into ranked deals. Each row is one kind of item with its
-- lowest price and the number listed.
-- `partial` marks a batch of pages from a scan still running: it changes
-- nothing outside the list it returns.
function Scanner.Evaluate(results, settings, partial)
    local variants, slow, checked, lossy = {}, 0, 0, 0
    for _, row in ipairs(results) do
        local id = row.itemKey and row.itemKey.itemID
        if id then variants[id] = (variants[id] or 0) + 1 end
    end
    local deals = {}
    for _, row in ipairs(results) do
        local key = row.itemKey
        if key and key.itemID and row.minPrice and row.minPrice > 0
            and (not Scanner.IsSkipped(key.itemID) or ns.Watch.Target(key.itemID)) then
            local vendor = vendorPrice(key.itemID)
            -- Checked since login: judged by the live Now that Check found,
            -- not the price file's (Zach: no-margin items kept coming back).
            local live = ns.Buy.CheckedNow(key, row.minPrice)
            local deal, reason = ns.Deals.Evaluate(key.itemID, row.minPrice, 1, vendor, settings,
                key.itemSuffix, live)
            local bulkReason
            if not deal then deal, bulkReason = bulkDeal(row, vendor, settings, live) end
            local settings = settings or ns.settings
            -- Both ticked, holding pays, selling now would lose money: left
            -- out. It is judged the way Hold would and put through the same
            -- filters, only to count the rows Hold would show, so the
            -- status line can say where they went.
            local holdOnly = false
            if not deal and (reason == ns.Deals.LOSS_NOW or bulkReason == ns.Deals.LOSS_NOW) then
                local asHold = setmetatable({ sellMode = "hold" }, { __index = settings })
                deal = ns.Deals.Evaluate(key.itemID, row.minPrice, 1, vendor, asHold, key.itemSuffix, live)
                    or bulkDeal(row, vendor, asHold, live)
                holdOnly = deal ~= nil
            end
            if deal then
                -- Selling under the fewest-sales setting: left out and
                -- counted, or shown tagged "slow seller" when the player
                -- turned that off.
                if deal.slow and not holdOnly then slow = slow + 1 end
                local why
                deal, why = sift(deal, key, row, settings, variants)
                if why == "checked" and not holdOnly then checked = checked + 1 end
                if deal and holdOnly then deal, lossy = nil, lossy + 1 end
            end
            if deal then
                deal.itemKey = key
                deal.listed = row.totalQuantity
                deal.scanPrice = row.minPrice
                -- Now comes from the hourly price file. When the cheapest
                -- price or the number listed differs from the file's, the
                -- listings have moved since and Now may be out of date.
                local record = deal.now and not live and ns.Data.Get(key.itemID)
                if live then deal.checkedNow = true end
                if record and (row.minPrice ~= record.min
                    or (row.totalQuantity and row.totalQuantity ~= record.quantity)) then
                    deal.stale = true
                end
            end
            -- A deal only a quick flip pays for needs a Now that is up to
            -- date; a stale one is left out until a check or a fresh file.
            -- With Quick ticked the player asked for exactly these, so they
            -- stay, with Now marked as possibly out of date until a Check.
            if deal and deal.quickOnly and deal.stale and (settings or ns.settings).sellMode ~= "quick" then
                deal = nil
            end
            if deal then
                -- Several versions of one item id share an average unless
                -- the price file knew this exact version.
                deal.variants = deal.exact and 1 or variants[key.itemID]
                deal.stage = "found"
                deals[#deals + 1] = deal
            end
        end
    end
    if not partial then
        state.checked = checked
        state.lossy = lossy
        if ns.Buy.Carry then ns.Buy.Carry(deals) end
    end
    return ns.Deals.Sort(deals), slow
end

-- How many of the scanned gear versions the price file knows exactly.
-- A low share means versions are being judged by a shared average.
function Scanner.VersionMatches(results)
    local matched, versioned = 0, 0
    for _, row in ipairs(results) do
        local key = row.itemKey
        if key and key.itemSuffix and key.itemSuffix ~= 0 then
            versioned = versioned + 1
            local record = ns.Data.Get(key.itemID, key.itemSuffix)
            if record and record.exact then matched = matched + 1 end
        end
    end
    return matched, versioned
end

-- Deals that were not in the list before, by item and price.
local function fresh(deals, before)
    local known = {}
    for _, deal in ipairs(before) do known[deal.itemID .. ":" .. deal.unitPrice] = true end
    local count = 0
    for _, deal in ipairs(deals) do
        if not known[deal.itemID .. ":" .. deal.unitPrice] then count = count + 1 end
    end
    return count
end

-- The search every scan sends: everything listed, or everything but grey
-- items when the player ticked that setting. Fewer rows, fewer pages.
local SCAN_QUALITIES = { "CommonQuality", "UncommonQuality", "RareQuality",
    "EpicQuality", "LegendaryQuality", "ArtifactQuality" }
function Scanner.Query()
    local query = { searchString = "", sorts = {}, filters = {}, itemClassFilters = {} }
    local kinds = Enum and Enum.AuctionHouseFilter
    if ns.settings and ns.settings.scanSkipGrey and type(kinds) == "table" and kinds.CommonQuality then
        for _, name in ipairs(SCAN_QUALITIES) do
            if kinds[name] then query.filters[#query.filters + 1] = kinds[name] end
        end
    end
    return query
end

-- Whether greys still came back from a scan that asked the game to leave
-- them out: then the game does not filter that way and the setting saves
-- nothing. Looks at the first rows only; items not loaded yet are passed.
local function greysCameBack(results)
    if not (C_Item and C_Item.GetItemQualityByID) then return false end
    for index = 1, math.min(#results, 200) do
        local key = results[index].itemKey
        local ok, quality = pcall(C_Item.GetItemQualityByID, key and key.itemID)
        if ok and quality == 0 then return true end
    end
    return false
end

-- A scan the player started and that stopped before the end keeps the
-- deals it found so far: they are newer than the last full scan, and the
-- player may be clicking one. Returns how many, or nil when there were none.
local function keepPartial(run)
    local shown = state.partial
    state.partial = nil
    local found = run and run.partial
    if not found or #found == 0 or not shown then return nil end
    state.deals = shown
    if ns.Buy.Carry then ns.Buy.Carry(state.deals) end
    return #found
end

-- An item's identity in a list: the same item at another level or version
-- is another row.
local function rowKey(deal)
    local key = deal.itemKey or {}
    return ("%d:%d:%d"):format(deal.itemID or key.itemID or 0, key.itemLevel or 0, key.itemSuffix or 0)
end

-- An auto-scan's list while it runs: the last scan's deals, with any found
-- again taking their place and new ones added.
local function merged(old, found)
    local byKey, used, out = {}, {}, {}
    for _, deal in ipairs(found) do
        local key = rowKey(deal)
        if not byKey[key] then byKey[key] = deal end
    end
    for _, deal in ipairs(old) do
        local key = rowKey(deal)
        if byKey[key] and not used[key] then
            out[#out + 1], used[key] = byKey[key], true
        elseif not byKey[key] then
            out[#out + 1] = deal
        end
    end
    for _, deal in ipairs(found) do
        local key = rowKey(deal)
        if not used[key] then out[#out + 1], used[key] = deal, true end
    end
    return out
end

-- Deals bought or found gone since the scan's rows were read. The rows
-- still show the old listing, so judging them again would bring the item
-- back (Zach: the same results again after a scan that a Buy paused).
local function dropGone(deals)
    if not state.gone then return deals end
    for index = #deals, 1, -1 do
        if state.gone[rowKey(deals[index])] then table.remove(deals, index) end
    end
    return deals
end

local function finish(reason)
    local run = state.run
    if not run then return end
    state.run = nil
    state.rested = now()
    if reason ~= "complete" then
        local kept = keepPartial(run)
        if kept and not run.auto then
            reason = ("%s. Showing the %d deals found before it stopped"):format(
                (tostring(reason):gsub("%. The last results are kept; press Scan to try again", "")), kept)
        end
    end
    state.partial = nil
    local ok, results = api("GetBrowseResults")
    -- A full scan also says whether any of the player's auctions, on any
    -- character, has been undercut.
    if reason == "complete" and ok and type(results) == "table" and ns.Auctions then
        ns.Auctions.FromScan(results)
    end
    if run.auto then
        -- An automatic scan stays quiet: it only speaks up for new deals.
        if reason == "complete" and ok and type(results) == "table" then
            local before = state.deals
            state.deals, state.slow = Scanner.Evaluate(results)
            dropGone(state.deals)
            state.seen = #results
            state.scannedAt = time()
            local new = fresh(state.deals, before)
            if new > 0 then
                ns.Print(("auto-scan: %d new deals."):format(new))
                announce(new)
            end
        end
    elseif reason == "complete" and ok and type(results) == "table" then
        state.deals, state.slow = Scanner.Evaluate(results)
        dropGone(state.deals)
        state.seen = #results
        state.scannedAt = time()
        ns.Print(("scan finished: %d items in %.0f s, %d deals."):format(
            #results, now() - run.started, #state.deals))
        if state.slow > 0 then
            ns.Print((ns.settings.skipSlow ~= false
                and "%d cheap items left out because they rarely sell (under %s a day)."
                or "%d slow sellers (under %s sold a day) shown, tagged in the list."):format(
                state.slow, tostring(ns.settings.minSalesPerDay)))
        end
        if Scanner.Checked() > 0 then
            ns.Print(("%d deals hidden: you checked them and they did not pay. /magpie recheck shows them again."):format(
                Scanner.Checked()))
        end
        if Scanner.Lossy() > 0 then
            ns.Print(("%d left out: under their 5-day average, but selling now would lose money. Tick Hold to see them."):format(
                Scanner.Lossy()))
        end
        announce(#state.deals)
        if run.skipGrey and greysCameBack(results) then
            ns.Print("grey items still came back, so leaving them out does not work here. Untick it under Settings, Scanning.")
        end
        local matched, versioned = Scanner.VersionMatches(results)
        if versioned > 0 then
            ns.Print(("%d of %d gear versions have their own price."):format(matched, versioned))
        end
    else
        ns.Print("scan stopped: " .. tostring(reason) .. ".")
    end
    changed("scan")
end

-- Judges the rows a page brought in and adds any deals to the list shown
-- while a scan the player started is still running. Rows already seen are
-- passed over, so it does not matter whether the game hands over only the
-- new rows or the whole list so far.
local function grow(run, added)
    local rows = added
    if type(rows) ~= "table" then
        local ok, results = api("GetBrowseResults")
        if not ok or type(results) ~= "table" then return end
        rows = {}
        for index = (run.done or 0) + 1, #results do rows[#rows + 1] = results[index] end
        run.done = #results
    end
    run.seen = run.seen or {}
    local fresh = {}
    for _, row in ipairs(rows) do
        local key = row.itemKey
        if key and key.itemID then
            local id = ("%d:%d:%d"):format(key.itemID, key.itemLevel or 0, key.itemSuffix or 0)
            if not run.seen[id] then
                run.seen[id] = true
                fresh[#fresh + 1] = row
            end
        end
    end
    if #fresh == 0 then return end
    local ok, found = pcall(Scanner.Evaluate, fresh, nil, true)
    if not ok or type(found) ~= "table" then return end
    dropGone(found)
    if #found == 0 then return end
    -- Deals the list did not show before: an auto-scan finds the last
    -- scan's deals again, and those stay quiet.
    local known, new = {}, 0
    if run.auto then
        for _, deal in ipairs(state.deals) do known[rowKey(deal)] = true end
    end
    for _, deal in ipairs(found) do
        if not known[rowKey(deal)] then new = new + 1 end
    end
    if new > 0 then coin() end
    run.partial = run.partial or {}
    for _, deal in ipairs(found) do run.partial[#run.partial + 1] = deal end
    if run.auto then
        state.partial = merged(state.deals, run.partial)
        -- The checked deal waiting for its Buy click keeps its row.
        if ns.Buy.Carry then ns.Buy.Carry(state.partial) end
    else
        state.partial = run.partial
    end
    ns.Deals.Sort(state.partial)
    changed("partial")
end

local function onPage(added)
    local run = state.run
    if not run then return end
    run.pages = run.pages + 1
    run.heard, run.nudged = now(), nil
    local okFull, full = api("HasFullBrowseResults")
    if not okFull then return finish("the game did not answer") end
    if full then return finish("complete") end
    if run.pages >= MAX_PAGES then return finish("page limit reached") end
    if run.paused then
        -- A Check or Buy is waiting on the game: the next page is asked
        -- for when it is done.
        run.owed = true
    else
        local ok = api("RequestMoreBrowseResults")
        if not ok then return finish("the game refused the next page") end
    end
    -- While the next page is on its way, this one is judged.
    grow(run, added)
    changed("progress")
end

-- Another window (the game's Buy page, another addon) started a search of
-- its own while a scan was running. The answers now belong to that search,
-- so the scan is dropped and the results of the last full scan stay up.
local sending = false
local function onOtherSearch()
    local run = state.run
    if not run or sending then return end
    state.run = nil
    state.rested = now()
    state.cut = true -- the auto-scan picks up again as soon as Magpie is back
    local kept = keepPartial(run)
    if not run.auto then
        ns.Print(kept and ("scan stopped: another auction house search took over. Showing the %d deals found so far."):format(kept)
            or "scan stopped: another auction house search took over. The last results are kept.")
    end
    changed("scan")
end
Scanner.OnOtherSearch = onOtherSearch
-- The game's Buy page also fills the browse list with the player's
-- favourites when it opens, which replaces a scan's pages the same way.
for _, name in ipairs({ "SendBrowseQuery", "SearchForFavorites" }) do
    if hooksecurefunc and C_AuctionHouse and C_AuctionHouse[name] then
        pcall(hooksecurefunc, C_AuctionHouse, name, function() onOtherSearch() end)
    end
end

-- A scan waits on the game for every page. A page request can be dropped
-- (the game throttles requests, or another window asked for something at
-- the same moment), and then no answer ever comes. So a quiet scan asks
-- for the next page once more, and one that stays quiet is stopped with a
-- message instead of hanging. The last full results stay up either way.
local NUDGE_SECONDS = 10
local STALL_SECONDS = 30
Scanner.NUDGE_SECONDS, Scanner.STALL_SECONDS = NUDGE_SECONDS, STALL_SECONDS

-- From a Check or Buy click: no more pages until the click is done.
function Scanner.Pause()
    local run = state.run
    if not run or run.paused then return end
    run.paused = true
    changed("progress")
end

-- Carries a paused scan on from the page it had reached.
local function resume(run)
    run.paused = nil
    run.heard, run.nudged = now(), nil
    if run.owed then
        run.owed = nil
        local okFull, full = api("HasFullBrowseResults")
        if okFull and full then return finish("complete") end
        if not api("RequestMoreBrowseResults") then return finish("the game refused the next page") end
    end
    changed("progress")
end

function Scanner.Watch()
    local run = state.run
    if not run then return end
    if run.paused then
        -- The pause lasts while the click is being answered, and while a
        -- checked deal waits for its Buy click (Buy.HOLD_SECONDS).
        if ns.Buy.HoldsScan and ns.Buy.HoldsScan() then
            run.heard = now()
            return
        end
        return resume(run)
    end
    local quiet = now() - run.heard
    if quiet >= STALL_SECONDS then
        state.cut = true -- an auto-scan tries again after the short pause
        return finish("the game stopped sending pages. The last results are kept; press Scan to try again")
    end
    if quiet >= NUDGE_SECONDS and not run.nudged then
        run.nudged = true
        local okFull, full = api("HasFullBrowseResults")
        if okFull and full and run.pages > 0 then return finish("complete") end
        if run.pages == 0 then
            sending = true
            api("SendBrowseQuery", Scanner.Query())
            sending = false
        else
            api("RequestMoreBrowseResults")
        end
    end
end

-- Seconds an automatic scan waits after the last scan ended or was refused.
local AUTO_PAUSE = 10 -- Zach: auto-scan should restart near constantly (was 60)
Scanner.AUTO_PAUSE = AUTO_PAUSE
-- The shorter wait when the player comes back to Magpie, or when another
-- window cut a scan short: long enough that hopping between tabs cannot
-- flood the game with requests.
local RETURN_PAUSE = 10
Scanner.RETURN_PAUSE = RETURN_PAUSE

-- Called when the Magpie window is shown again.
-- A Check or Buy click: the auto-scan waits RETURN_PAUSE from the click,
-- not the longer pause between scans.
function Scanner.Clicked()
    state.rested = now()
    state.cut = true
end

function Scanner.Returned()
    state.back = true
end

-- Whether the auto-scan setting may start another scan now. It only runs
-- with the auction house open and the player at the keyboard, and it leaves
-- a pause between scans so the game is not flooded with requests.
function Scanner.AutoDue()
    if not (ns.settings and ns.settings.autoScan) then return false end
    if not state.open or state.run or ns.Data.Count() == 0 then return false end
    if UnitIsAFK then
        local ok, away = pcall(UnitIsAFK, "player")
        if ok and away then return false end
    end
    local pause = (state.back or state.cut) and RETURN_PAUSE or AUTO_PAUSE
    return not state.rested or now() - state.rested >= pause
end

-- Why the auto-scan is not starting a scan right now, in a few words, or
-- nil when it is about to. Shown on the status line (Zach: not sure
-- auto-scan was still scanning).
function Scanner.AutoWait()
    if not (ns.settings and ns.settings.autoScan) then return nil end
    if not state.open then return "waiting for the auction house" end
    if state.run then return nil end
    if ns.Data.Count() == 0 then return "off: no price file" end
    if UnitIsAFK then
        local ok, away = pcall(UnitIsAFK, "player")
        if ok and away then return "waiting: you are marked away (AFK)" end
    end
    local pause = (state.back or state.cut) and RETURN_PAUSE or AUTO_PAUSE
    local left = state.rested and pause - (now() - state.rested) or 0
    if left > 0 then return ("next in %d s"):format(math.ceil(left)) end
    return nil
end

-- Returns true, or false and a short reason. `auto` marks a scan started
-- by the auto-scan setting instead of a click.
function Scanner.Start(auto)
    if not state.open then return false, "open the auction house first" end
    if state.run and state.run.paused then
        -- Scan on a scan paused by a Check: carry on from where it was.
        resume(state.run)
        return true
    end
    if state.run then
        -- A second click while pages are still coming in changes nothing.
        -- One on a scan that has gone quiet starts it over.
        if now() - state.run.heard < NUDGE_SECONDS / 2 then
            return false, ("a scan is already running (page %d)"):format(state.run.pages)
        end
        state.run = nil
    end
    if ns.Data.Count() == 0 then return false, "no price data loaded" end
    sending = true
    local query = Scanner.Query()
    local ok, err = api("SendBrowseQuery", query)
    sending = false
    if not ok then
        state.rested = now() -- a refused scan waits out the pause as well
        return false, "the game refused the scan (" .. tostring(err) .. ")"
    end
    state.run = { started = now(), heard = now(), pages = 0, auto = auto or nil,
        skipGrey = #query.filters > 0 or nil }
    state.back, state.cut, state.partial, state.gone = nil, nil, nil, nil
    changed("progress")
    return true
end

-- Judges the last scan's rows again, after a setting that decides what a
-- deal is has changed. Reads what the game already holds; sends nothing.
function Scanner.Reevaluate()
    if state.run or not state.scannedAt then return false end
    local ok, results = api("GetBrowseResults")
    if not ok or type(results) ~= "table" or #results == 0 then return false end
    state.deals, state.slow = Scanner.Evaluate(results)
    dropGone(state.deals)
    changed("scan")
    return true
end

function Scanner.IsOpen() return state.open end
function Scanner.IsScanning() return state.run ~= nil end
function Scanner.Pages() return state.run and state.run.pages or 0 end
-- While a scan the player started is running, the deals it has found so
-- far; otherwise the last finished scan's.
function Scanner.Deals() return state.partial or state.deals end
function Scanner.FoundSoFar()
    local run = state.run
    return state.partial and run and run.partial and #run.partial or 0
end
function Scanner.IsPaused() return state.run ~= nil and state.run.paused == true end
function Scanner.Seen() return state.seen end
function Scanner.Slow() return state.slow end
function Scanner.Lossy() return state.lossy or 0 end
function Scanner.Checked() return state.checked or 0 end
function Scanner.ScannedAt() return state.scannedAt end

-- The skip list: items the player never wants flagged again.
local function skipped()
    MagpieDB = MagpieDB or {}
    MagpieDB.skip = MagpieDB.skip or {}
    return MagpieDB.skip
end

function Scanner.IsSkipped(itemID)
    return skipped()[itemID] == true
end

function Scanner.SkippedCount()
    local count = 0
    for _ in pairs(skipped()) do count = count + 1 end
    return count
end

function Scanner.ClearSkipped()
    MagpieDB.skip = {}
end

-- Adds a deal's item to the skip list and removes every row of it.
function Scanner.Skip(deal)
    skipped()[deal.itemID] = true
    for _, list in ipairs({ state.deals, state.partial or {} }) do
        for index = #list, 1, -1 do
            if list[index].itemID == deal.itemID then table.remove(list, index) end
        end
    end
    ns.Print(("%s will not be flagged again. /magpie skip clear undoes all skips."):format(
        ns.ItemLabel(deal.itemID)))
    changed("deals")
end

-- A soft coin sound when a page of a running scan adds deals to the list:
-- the loot-money sound on the effects channel, quieter than the Master
-- sound at the end of a scan. At most once a second.
local lastCoin = 0
function coin()
    if not (ns.settings and ns.settings.dealSound and ns.settings.dealCoinSound ~= false) then return end
    if now() - lastCoin < 1 then return end
    lastCoin = now()
    pcall(function()
        PlaySound(SOUNDKIT and SOUNDKIT.LOOT_WINDOW_COIN_SOUND or 120, "SFX")
    end)
end

-- A sound and an on-screen line when a scan turns up deals.
function announce(count)
    if count == 0 or not ns.settings then return end
    if ns.settings.dealFlash and ns.Skin then ns.Skin.Flash() end
    if not ns.settings.dealSound then return end
    pcall(function()
        PlaySound(SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN or 5274, "Master")
    end)
    pcall(function()
        UIErrorsFrame:AddMessage(("Magpie: %d deals found"):format(count), 1, 0.82, 0)
    end)
end

-- Drops a deal from the list, for example after it was bought or is gone.
function Scanner.Remove(deal)
    -- Until the next scan reads fresh rows, this item stays off the list.
    state.gone = state.gone or {}
    state.gone[rowKey(deal)] = true
    for _, list in ipairs({ state.deals, state.partial or {} }) do
        for index, other in ipairs(list) do
            if other == deal then
                table.remove(list, index)
                break
            end
        end
    end
    changed("deals")
end

local frame = CreateFrame("Frame")
frame.magpieScanner = true
local waited = 0
frame:SetScript("OnUpdate", function(_, elapsed)
    waited = waited + (elapsed or 0)
    if waited < 1 then return end
    waited = 0
    Scanner.Watch()
end)
for _, event in ipairs({
    "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
    "AUCTION_HOUSE_BROWSE_FAILURE",
}) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, ...)
    if event == "AUCTION_HOUSE_SHOW" then
        state.open = true
        changed("open")
    elseif event == "AUCTION_HOUSE_CLOSED" then
        state.open = false
        if state.run then finish("auction house closed") end
        changed("closed")
    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        finish("the game reported a browse failure")
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        onPage((...)) -- the rows this page added, where the game passes them
    else
        onPage()
    end
end)
