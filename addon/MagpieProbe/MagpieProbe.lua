-- Magpie Probe: Phase 0 diagnostics.
--
-- This addon only reads. It never buys, bids, posts or cancels. Every query
-- it sends starts from a slash command you type, and it logs what the client
-- answers so the real addon can be designed on facts instead of guesses.
--
-- Results are written to the MagpieProbeDB saved variable at logout or /reload.

local ADDON_NAME = ...
local MAX_LOG = 3000
local MAX_PAGES = 400 -- safety stop for the browse test

local frame = CreateFrame("Frame")
local db -- set on ADDON_LOADED
local state = {
    browse = nil, -- { started, pages, lastCount }
    replicate = nil, -- { started, updates, lastCount }
    search = nil, -- { started, itemKey }
}

local function say(msg)
    print("|cff66ccffMagpie Probe|r: " .. tostring(msg))
end

local function now()
    return GetTime and GetTime() or 0
end

local function log(kind, data)
    if not db then return end
    local entry = data or {}
    entry.k = kind
    entry.t = now()
    entry.wall = time and time() or nil
    local n = #db.log
    if n >= MAX_LOG then
        db.dropped = (db.dropped or 0) + 1
        return
    end
    db.log[n + 1] = entry
end

-- Copies plain values out of a table so saved data never holds userdata,
-- functions or player names.
local SKIP_KEYS = { owners = true, bidder = true, ownerName = true }
local function snapshot(value, depth)
    depth = depth or 0
    local kind = type(value)
    if kind == "table" then
        if depth >= 3 then return "<table>" end
        local out = {}
        for k, v in pairs(value) do
            if not SKIP_KEYS[k] then
                out[tostring(k)] = snapshot(v, depth + 1)
            end
        end
        return out
    elseif kind == "string" or kind == "number" or kind == "boolean" then
        return value
    elseif value == nil then
        return nil
    end
    return "<" .. kind .. ">"
end

-- Calls a C_AuctionHouse function by name and reports instead of erroring
-- when the function is missing or throws.
local function call(name, ...)
    local api = C_AuctionHouse
    if not api then return false, "C_AuctionHouse missing" end
    local fn = api[name]
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
end

local function throttleReady()
    local ok, ready = call("IsThrottledMessageSystemReady")
    if ok then return ready end
    return nil
end

local function ahOpen()
    return state.ahOpen == true
end

---------------------------------------------------------------------------
-- Environment report
---------------------------------------------------------------------------

local GLOBALS_TO_CHECK = {
    "GetItemInfo", "GetItemInfoInstant", "GetItemIcon", "QueryAuctionItems",
    "GetAuctionItemInfo", "PlaceAuctionBid", "CanSendAuctionQuery",
    "GetNumAuctionItems", "C_AuctionHouse", "C_Item", "C_Timer",
    "C_TooltipInfo", "AuctionHouseFrame", "AuctionFrame", "GetMoney",
    "GetCoinTextureString", "C_CurrencyInfo", "C_AddOns", "hooksecurefunc",
    "issecurevariable", "C_ChatInfo", "Settings",
}

local function reportEnvironment()
    local env = {}
    if GetBuildInfo then
        local version, build, buildDate, toc = GetBuildInfo()
        env.version, env.build, env.buildDate, env.toc = version, build, buildDate, toc
    end
    if GetLocale then env.locale = GetLocale() end
    if GetCurrentRegion then env.region = GetCurrentRegion() end
    if GetRealmName then env.realm = GetRealmName() end
    if UnitFactionGroup then env.faction = UnitFactionGroup("player") end

    env.globals = {}
    for _, name in ipairs(GLOBALS_TO_CHECK) do
        env.globals[name] = type(_G[name])
    end

    env.auctionApi = {}
    if type(C_AuctionHouse) == "table" then
        for key, value in pairs(C_AuctionHouse) do
            env.auctionApi[tostring(key)] = type(value)
        end
    end

    env.itemApi = {}
    if type(C_Item) == "table" then
        for key, value in pairs(C_Item) do
            env.itemApi[tostring(key)] = type(value)
        end
    end

    if type(Enum) == "table" then
        env.enums = {
            AuctionHouseSortOrder = snapshot(Enum.AuctionHouseSortOrder),
            AuctionHouseFilter = snapshot(Enum.AuctionHouseFilter),
            AuctionHouseTimeLeftBand = snapshot(Enum.AuctionHouseTimeLeftBand),
            ItemCommodityStatus = snapshot(Enum.ItemCommodityStatus),
        }
    end

    db.environment = env
    log("environment", { toc = env.toc, version = env.version, build = env.build })
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

-- Not every event exists on every client. Registering an unknown event
-- raises an error, so each one is tried on its own and the outcome is saved.
local EVENTS = {
    "AUCTION_HOUSE_SHOW",
    "AUCTION_HOUSE_CLOSED",
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
    "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
    "AUCTION_HOUSE_BROWSE_FAILURE",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
    "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
    "AUCTION_HOUSE_THROTTLED_SPECIFIC_SEARCH_READY",
    "AUCTION_HOUSE_NEW_RESULTS_RECEIVED",
    "AUCTION_HOUSE_SHOW_ERROR",
    "AUCTION_HOUSE_SHOW_NOTIFICATION",
    "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION",
    "AUCTION_HOUSE_AUCTION_CREATED",
    "AUCTION_HOUSE_PURCHASE_COMPLETED",
    "AUCTION_CANCELED",
    "ITEM_SEARCH_RESULTS_UPDATED",
    "ITEM_SEARCH_RESULTS_ADDED",
    "COMMODITY_SEARCH_RESULTS_UPDATED",
    "COMMODITY_SEARCH_RESULTS_ADDED",
    "COMMODITY_PRICE_UPDATED",
    "COMMODITY_PRICE_UNAVAILABLE",
    "COMMODITY_PURCHASE_SUCCEEDED",
    "COMMODITY_PURCHASE_FAILED",
    "REPLICATE_ITEM_LIST_UPDATE",
    "ITEM_KEY_ITEM_INFO_RECEIVED",
    "ADDON_ACTION_BLOCKED",
    "ADDON_ACTION_FORBIDDEN",
    -- Legacy auction house events, to confirm the old API is really gone.
    "AUCTION_ITEM_LIST_UPDATE",
    "AUCTION_OWNED_LIST_UPDATE",
}

-- Events that can fire very often; only a counter is kept for these.
local COUNT_ONLY = {
    ITEM_KEY_ITEM_INFO_RECEIVED = true,
    AUCTION_HOUSE_THROTTLED_MESSAGE_SENT = false,
}

local function registerEvents()
    db.events = db.events or {}
    for _, name in ipairs(EVENTS) do
        local ok = pcall(frame.RegisterEvent, frame, name)
        db.events[name] = ok and "registered" or "unknown"
    end
end

---------------------------------------------------------------------------
-- Browse test: one unfiltered query, paged to the end
---------------------------------------------------------------------------

local function browseCount()
    local ok, results = call("GetBrowseResults")
    if ok and type(results) == "table" then return #results, results end
    return nil, nil
end

local function finishBrowse(reason)
    local run = state.browse
    if not run then return end
    state.browse = nil
    local count, results = browseCount()
    local sample = {}
    if results then
        for i = 1, math.min(5, #results) do
            sample[i] = snapshot(results[i])
        end
        db.lastBrowseFirstKey = results[1] and snapshot(results[1].itemKey) or nil
    end
    local elapsed = now() - run.started
    log("browse_done", {
        reason = reason, pages = run.pages, total = count,
        seconds = elapsed, sample = sample,
    })
    say(("browse finished (%s): %s items in %d pages, %.1f s"):format(
        reason, tostring(count), run.pages, elapsed))
end

local function onBrowseResults(event, ...)
    local run = state.browse
    if not run then return end
    run.pages = run.pages + 1
    local count = browseCount()
    local okFull, full = call("HasFullBrowseResults")
    log("browse_page", {
        event = event, page = run.pages, total = count,
        added = count and (count - (run.lastCount or 0)) or nil,
        full = okFull and full or "unknown",
        sinceStart = now() - run.started,
        ready = throttleReady(),
    })
    run.lastCount = count or run.lastCount

    if okFull and full then
        finishBrowse("complete")
    elseif run.pages >= MAX_PAGES then
        finishBrowse("page limit")
    elseif not okFull then
        finishBrowse("HasFullBrowseResults unavailable")
    else
        local ok, err = call("RequestMoreBrowseResults")
        if not ok then
            log("browse_more_failed", { err = tostring(err) })
            finishBrowse("RequestMoreBrowseResults failed")
        end
    end
end

local function startBrowse()
    if not ahOpen() then
        say("open the auction house first.")
        return
    end
    state.browse = { started = now(), pages = 0, lastCount = 0 }
    log("browse_start", { ready = throttleReady() })
    local query = {
        searchString = "",
        sorts = {},
        filters = {},
        itemClassFilters = {},
    }
    local ok, err = call("SendBrowseQuery", query)
    if not ok then
        state.browse = nil
        log("browse_send_failed", { err = tostring(err) })
        say("SendBrowseQuery failed: " .. tostring(err))
        return
    end
    say("browse query sent. Leave the auction house open until it reports back.")
end

---------------------------------------------------------------------------
-- Search test: detail for the first item from the last browse
---------------------------------------------------------------------------

local function startSearch()
    if not ahOpen() then
        say("open the auction house first.")
        return
    end
    local ok, results = call("GetBrowseResults")
    local first = ok and type(results) == "table" and results[1] or nil
    if not first or not first.itemKey then
        say("run /mprobe browse first so there is an item to look up.")
        return
    end
    state.search = { started = now(), itemKey = first.itemKey }
    log("search_start", { itemKey = snapshot(first.itemKey), ready = throttleReady() })
    local sent, err = call("SendSearchQuery", first.itemKey, {}, false)
    if not sent then
        state.search = nil
        log("search_send_failed", { err = tostring(err) })
        say("SendSearchQuery failed: " .. tostring(err))
        return
    end
    say("search query sent for the first browse result.")
end

local function onSearchResults(event, ...)
    local run = state.search
    if not run then return end
    local key = run.itemKey
    local data = { event = event, seconds = now() - run.started }

    if event:find("^COMMODITY") then
        local okN, n = call("GetNumCommoditySearchResults", key.itemID)
        data.count = okN and n or tostring(n)
        local okR, row = call("GetCommoditySearchResultInfo", key.itemID, 1)
        data.first = okR and snapshot(row) or tostring(row)
        local okQ, qty = call("GetCommoditySearchResultsQuantity", key.itemID)
        data.totalQuantity = okQ and qty or nil
    else
        local okN, n = call("GetNumItemSearchResults", key)
        data.count = okN and n or tostring(n)
        local okR, row = call("GetItemSearchResultInfo", key, 1)
        data.first = okR and snapshot(row) or tostring(row)
        local okF, full = call("HasFullItemSearchResults", key)
        data.full = okF and full or nil
    end

    log("search_result", data)
    say(("search answered by %s with %s rows."):format(event, tostring(data.count)))
    state.search = nil
end

---------------------------------------------------------------------------
-- Replicate test: does the full dump work at all?
---------------------------------------------------------------------------

local function startReplicate()
    if not ahOpen() then
        say("open the auction house first.")
        return
    end
    state.replicate = { started = now(), updates = 0, lastCount = -1 }
    log("replicate_start", { ready = throttleReady() })
    local ok, err = call("ReplicateItems")
    if not ok then
        state.replicate = nil
        log("replicate_send_failed", { err = tostring(err) })
        say("ReplicateItems failed: " .. tostring(err))
        return
    end
    say("ReplicateItems sent. If nothing is reported within a minute it does nothing here. Check with /mprobe status.")
end

local function onReplicate()
    local run = state.replicate
    if not run then return end
    run.updates = run.updates + 1
    local ok, count = call("GetNumReplicateItems")
    count = ok and count or nil
    if count ~= run.lastCount and run.updates <= 50 then
        local data = { update = run.updates, count = count, seconds = now() - run.started }
        if count and count > 0 and not run.sampled then
            run.sampled = true
            local okInfo, name, _, stack, _, _, _, _, minBid, _, buyout, _, _, _, _, _, _, itemID =
                call("GetReplicateItemInfo", 0)
            data.sample = okInfo and {
                hasName = name ~= nil, stack = stack, minBid = minBid,
                buyout = buyout, itemID = itemID,
            } or tostring(name)
        end
        log("replicate_update", data)
        say(("replicate update %d: %s auctions after %.1f s"):format(
            run.updates, tostring(count), now() - run.started))
    end
    run.lastCount = count
end

---------------------------------------------------------------------------
-- Event dispatch
---------------------------------------------------------------------------

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        local name = ...
        if name ~= ADDON_NAME then return end
        local hadData = type(MagpieProbeDB) == "table"
        MagpieProbeDB = MagpieProbeDB or {}
        db = MagpieProbeDB
        db.log = db.log or {}
        db.eventCounts = db.eventCounts or {}
        local previousLoads = db.loads or 0
        db.loads = previousLoads + 1
        db.savedDataWasLoaded = hadData
        registerEvents()
        reportEnvironment()
        log("loaded", { loads = db.loads, hadData = hadData })
        if hadData then
            say(("saved data loaded correctly (load number %d). Type /mprobe for commands."):format(db.loads))
        else
            say("no saved data found. That is expected on the first login only. Type /mprobe for commands.")
        end
        return
    end

    if not db then return end
    db.eventCounts[event] = (db.eventCounts[event] or 0) + 1

    if event == "AUCTION_HOUSE_SHOW" then
        state.ahOpen = true
    elseif event == "AUCTION_HOUSE_CLOSED" then
        state.ahOpen = false
        if state.browse then finishBrowse("auction house closed") end
        state.search, state.replicate = nil, nil
    end

    if COUNT_ONLY[event] then return end

    if event == "REPLICATE_ITEM_LIST_UPDATE" then
        onReplicate()
        return
    end

    log("event", { name = event, args = snapshot({ ... }), ready = throttleReady() })

    if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"
        or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        onBrowseResults(event, ...)
    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        if state.browse then finishBrowse("browse failure event") end
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED"
        or event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        onSearchResults(event, ...)
    end
end)
frame:RegisterEvent("ADDON_LOADED")

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------

local function status()
    if not db then return end
    say(("load number %d, %d log entries, %d dropped."):format(
        db.loads or 0, #db.log, db.dropped or 0))
    say("throttle ready: " .. tostring(throttleReady())
        .. ", auction house open: " .. tostring(ahOpen()))
    local replicateCount = db.eventCounts["REPLICATE_ITEM_LIST_UPDATE"] or 0
    say("replicate updates seen so far: " .. replicateCount)
end

local function help()
    say("commands, in the order to run them with the auction house open:")
    print("  /mprobe browse     one unfiltered scan, timed page by page")
    print("  /mprobe search     detail lookup for the first item found")
    print("  /mprobe replicate  test the full dump (long cooldown if it works)")
    print("  /mprobe status     show what has been recorded")
    print("  /mprobe clear      wipe the recorded log")
    print("Then /reload or log out so the results are saved.")
end

SLASH_MAGPIEPROBE1 = "/mprobe"
SLASH_MAGPIEPROBE2 = "/magpieprobe"
SlashCmdList["MAGPIEPROBE"] = function(input)
    local command = (input or ""):lower():match("^%s*(%S*)")
    if command == "browse" then
        startBrowse()
    elseif command == "search" then
        startSearch()
    elseif command == "replicate" then
        startReplicate()
    elseif command == "status" then
        status()
    elseif command == "clear" then
        if db then
            db.log, db.dropped, db.eventCounts = {}, 0, {}
            say("log cleared.")
        end
    else
        help()
    end
end
