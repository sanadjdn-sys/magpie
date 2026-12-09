-- Relisting help: finds sellable items in the bags, suggests a price for
-- each, and posts one stack per click.
--
-- Posting is the player's action. Each click or typed command posts one bag
-- slot, once. Nothing here posts, reprices or cancels by itself.

local _, ns = ...

local Sell = {}
ns.Sell = Sell

local KEEP_CLOSE = 0.8 -- undercut the lowest listing only when it is this near the usual price

local list = {}        -- candidates from the last look through the bags
local pending          -- { entry, args, commodity } waiting for a confirming click

local function api(name, ...)
    local fn = C_AuctionHouse and C_AuctionHouse[name]
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
end

-- The game only posts whole silver. A price with copper in it is dropped
-- without a word, so every price is rounded down to silver, 1s at least.
local function step()
    return 100
end
Sell.STEP = 100

-- The version id of random-stat gear, read from the item link when it has
-- exactly one bonus id.
function Sell.VersionFromLink(link)
    if type(link) ~= "string" then return nil end
    local body = link:match("item:([%-%d:]+)")
    if not body then return nil end
    local fields = {}
    for field in (body .. ":"):gmatch("([^:]*):") do fields[#fields + 1] = field end
    if tonumber(fields[13]) == 1 then return tonumber(fields[14]) end
    return nil
end

-- A price to post at. Just under the lowest listing when that listing is
-- near or above the usual price; the usual price when the lowest listing is
-- a dump (which is often the very bargain just bought).
-- `lowest` is the newest lowest listing (from a scan) when known.
function Sell.Suggest(record, lowest)
    local unit = step()
    local price = record.marketValue
    local min = lowest or record.min
    if min and min > 0 and min >= record.marketValue * KEEP_CLOSE then
        -- Undercut by the chosen share of the price, and by at least the
        -- smallest step the game allows.
        local share = (ns.settings and ns.settings.undercutPercent or 0) / 100
        price = min - math.max(unit, math.floor(min * share))
    end
    price = math.floor(price / unit) * unit
    return math.max(unit, price)
end

-- The bag functions: the C_Container ones, or the older global ones, whose
-- item info comes back as separate values instead of a table.
local function bagApi()
    local bags = C_Container
    if bags and bags.GetContainerNumSlots and bags.GetContainerItemInfo then
        return bags.GetContainerNumSlots, bags.GetContainerItemInfo
    end
    local numSlots, itemInfo = rawget(_G, "GetContainerNumSlots"), rawget(_G, "GetContainerItemInfo")
    if not (numSlots and itemInfo) then return nil end
    return numSlots, function(bag, slot)
        local _, count, _, _, _, _, link, _, _, itemID, isBound = itemInfo(bag, slot)
        if not itemID then return nil end
        return { itemID = itemID, stackCount = count, hyperlink = link, isBound = isBound }
    end
end
Sell.BagApi = bagApi

-- Looks through the bags. Returns the list, or nil and a reason.
function Sell.Refresh()
    list, pending = {}, nil
    local numSlots, itemInfo = bagApi()
    if not numSlots then
        return nil, "this game version does not let Magpie read the bags"
    end
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local okSlots, slots = pcall(numSlots, bag)
        for slot = 1, (okSlots and slots or 0) do
            local ok, info = pcall(itemInfo, bag, slot)
            if ok and type(info) == "table" and info.itemID and not info.isBound then
                local record = ns.Data.Get(info.itemID, Sell.VersionFromLink(info.hyperlink))
                if record and record.marketValue > 0 then
                    local quantity = info.stackCount or 1
                    -- Gear versions are priced by the file alone.
                    local lowest = not record.exact and ns.Data.Lowest(info.itemID) or record.min
                    local price = Sell.Suggest(record, lowest)
                    list[#list + 1] = {
                        bag = bag, slot = slot, itemID = info.itemID, quantity = quantity,
                        price = price, value = record.marketValue, lowest = lowest,
                        exact = record.exact, sold = ns.Data.SoldPerDay(info.itemID),
                        post = quantity, total = price * quantity, stage = "found",
                    }
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.total ~= b.total then return a.total > b.total end
        if a.bag ~= b.bag then return a.bag < b.bag end
        return a.slot < b.slot
    end)
    return list
end

function Sell.List() return list end

function Sell.RowText(entry)
    local name = ns.ItemName(entry.itemID)
    local amount = ("x%d"):format(entry.quantity)
    if entry.post < entry.quantity then amount = ("%d of %d"):format(entry.post, entry.quantity) end
    local text = ("%s %s  post at %s each (usual %s, lowest listed %s)"):format(
        name or ("item " .. entry.itemID), amount, ns.FormatMoney(entry.price),
        ns.FormatMoney(entry.value),
        entry.lowest and entry.lowest > 0 and ns.FormatMoney(entry.lowest) or "none")
    if entry.sold then
        text = text .. (", sells %.1f a day"):format(entry.sold)
    end
    if entry.stage == "sent" then
        text = text .. " ... posting"
    elseif entry.stage == "posted" then
        text = text .. " - posted"
    elseif entry.stage == "failed" and entry.note then
        text = text .. " - " .. entry.note
    end
    return text
end

function Sell.ButtonLabel(entry)
    if entry.handed and entry.stage == "sent" then return "Sell tab" end
    if not (ns.settings and ns.settings.directPost) and (entry.stage == "found" or entry.stage == "failed") then
        return "Sell " .. ns.FormatMoney(entry.total)
    end
    if entry.fallback and (entry.stage == "found" or entry.stage == "failed") then return "Sell tab" end
    if entry.stage == "found" or entry.stage == "failed" then
        return "Post " .. ns.FormatMoney(entry.total)
    elseif entry.stage == "confirm" then
        return "Confirm post"
    end
    return nil
end

local function refresh()
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

-- Changes how many of a stack will be posted, between one and all of it.
function Sell.Adjust(entry, change)
    if entry.stage ~= "found" and entry.stage ~= "failed" then return entry.post end
    entry.post = math.max(1, math.min(entry.quantity, entry.post + change))
    entry.total = entry.price * entry.post
    refresh()
    return entry.post
end

function Sell.SetAmount(entry, amount)
    return Sell.Adjust(entry, math.floor(amount) - entry.post)
end

-- /magpie postdebug: says in chat exactly what each post sends and every
-- answer the game gives, so a failure can be reported as one chat line.
Sell.debug = false
local function debug(text, ...)
    if Sell.debug then ns.Print("post debug: " .. text:format(...)) end
end
Sell.Debug = debug

local function show(value)
    if value == nil then return "nil" end
    if type(value) == "table" then return "location" end
    return tostring(value)
end

local function fail(entry, message)
    entry.stage, entry.note = "failed", message
    if pending and pending.entry == entry then pending = nil end
    ns.Print(("could not post %s: %s."):format(ns.ItemLabel(entry.itemID), message))
    refresh()
    return false, message
end

local function posted(entry, auctionID)
    entry.stage = "posted"
    if ns.Auctions and ns.Auctions.Posted then
        ns.Auctions.Posted(auctionID, entry.itemID, entry.post, entry.price, ns.settings.postDuration)
    end
    if pending and pending.entry == entry then pending = nil end
    ns.Print(("posted %s x%d at %s each."):format(
        ns.ItemLabel(entry.itemID), entry.post, ns.FormatMoney(entry.price)))
    refresh()
end

-- Seconds to wait for the game to confirm a post before saying so.
local ANSWER_SECONDS = 6
Sell.ANSWER_SECONDS = ANSWER_SECONDS

-- After a post is sent: if the game has said nothing by then, the player
-- is told instead of the row waiting forever.
local posts = 0
local function awaitAnswer(entry)
    posts = posts + 1
    entry.post_id = posts
    if not (C_Timer and C_Timer.After) then return end
    local id = posts
    C_Timer.After(ANSWER_SECONDS, function()
        if entry.stage ~= "sent" or entry.post_id ~= id then return end
        -- The bag slot tells whether it went up even when no event came.
        local _, itemInfo = bagApi()
        local ok, info = pcall(itemInfo, entry.bag, entry.slot)
        local left = ok and type(info) == "table" and info.itemID == entry.itemID and (info.stackCount or 1) or 0
        if left <= entry.quantity - entry.post then
            posted(entry)
        else
            entry.fallback = true
            fail(entry, "the game did not answer. Press Sell tab to post it from the game's own Sell page")
        end
    end)
end

-- From a click or typed command: post this one bag slot. `price` overrides
-- the suggestion. A second click confirms when the game asks for it.
function Sell.Post(entry, price)
    if not ns.Scanner.IsOpen() then return false, "open the auction house first" end
    if entry.stage == "confirm" and pending and pending.entry == entry then
        local name = pending.commodity and "ConfirmPostCommodity" or "ConfirmPostItem"
        local ok, err = api(name, unpack(pending.args, 1, pending.count))
        pending = nil
        if not ok then return fail(entry, "the game refused (" .. tostring(err) .. ")") end
        entry.stage = "sent"
        awaitAnswer(entry)
        ns.Print(("posting %s x%d at %s each ..."):format(
            ns.ItemLabel(entry.itemID), entry.post, ns.FormatMoney(entry.price)))
        refresh()
        return true
    end
    if entry.handed and entry.stage == "sent" then return Sell.OpenInGame(entry) end
    if entry.stage ~= "found" and entry.stage ~= "failed" then return false, "already posted" end
    -- The game ignores posts sent by an addon on this client, so by default
    -- the click puts the item on the game's own Sell page, priced, for the
    -- player to press the game's Post button. Also after a direct post got
    -- no answer.
    if entry.fallback or not (ns.settings and ns.settings.directPost) then return Sell.OpenInGame(entry) end
    -- The game drops a post sent while it is still answering another
    -- request (a scan's pages, a search), so a busy moment is said plainly.
    local okReady, ready = api("IsThrottledMessageSystemReady")
    debug("auction house ready for a request: %s", okReady and show(ready) or "unknown")
    if okReady and ready == false then
        return fail(entry, "the auction house is busy answering another request; try again in a second")
    end
    if ns.Scanner.IsScanning() then
        return fail(entry, "wait for the scan to finish, then post")
    end

    -- The bags may have changed since the list was made.
    local _, itemInfo = bagApi()
    local ok, info = pcall(itemInfo, entry.bag, entry.slot)
    if not ok or type(info) ~= "table" or info.itemID ~= entry.itemID then
        return fail(entry, "no longer in that bag slot")
    end
    if not (ItemLocation and ItemLocation.CreateFromBagAndSlot) then
        return fail(entry, "this game version does not let Magpie post")
    end
    local location = ItemLocation:CreateFromBagAndSlot(entry.bag, entry.slot)
    local unit = step()
    if price then
        entry.price = math.max(unit, math.floor(price / unit) * unit)
        entry.total = entry.price * entry.post
    end
    local duration = ns.settings.postDuration or 2

    local okKind, kind = api("GetItemCommodityStatus", entry.itemID)
    local kinds = Enum and Enum.ItemCommodityStatus
    local commodity = okKind and kind == (kinds and kinds.Commodity or 2)
    local args, sent, needsConfirm
    debug("bag %d slot %d, item %d, commodity status %s", entry.bag, entry.slot, entry.itemID,
        okKind and show(kind) or "unknown")
    if commodity then
        args = { location, duration, entry.post, entry.price }
        sent, needsConfirm = api("PostCommodity", unpack(args))
        debug("PostCommodity(location, %d, %d, %d) -> %s, %s", duration, entry.post, entry.price,
            show(sent), show(needsConfirm))
    else
        -- Item auctions are priced per auction; no starting bid, buyout only.
        args = { location, duration, entry.post, nil, entry.price }
        sent, needsConfirm = api("PostItem", unpack(args, 1, 5))
        debug("PostItem(location, %d, %d, nil, %d) -> %s, %s", duration, entry.post, entry.price,
            show(sent), show(needsConfirm))
    end
    if not sent then return fail(entry, "the game refused (" .. tostring(needsConfirm) .. ")") end
    pending = { entry = entry, commodity = commodity, args = args, count = commodity and 4 or 5 }
    if needsConfirm == true then
        entry.stage = "confirm"
        ns.Print("the game wants a confirmation for this post. Click Confirm post.")
    else
        entry.stage = "sent"
        awaitAnswer(entry)
        ns.Print(("posting %s x%d at %s each ..."):format(
            ns.ItemLabel(entry.itemID), entry.post, ns.FormatMoney(entry.price)))
    end
    entry.note = nil
    refresh()
    return true
end

-- The fallback: puts the item on the game's own Sell page, where its Post
-- button is pressed by the player. Magpie steps aside while it is up.
function Sell.OpenInGame(entry)
    local frame = rawget(_G, "AuctionHouseFrame")
    if not (frame and frame.SetPostItem and ItemLocation and ItemLocation.CreateFromBagAndSlot) then
        return false, "open the auction house's own Sell tab and post it there"
    end
    -- One hand-over per click: a second click within two seconds does nothing.
    local now = GetTime and GetTime() or 0
    if entry.handedAt and now - entry.handedAt < 2 then return true end
    entry.handedAt = now
    -- The game's Sell page asks the auction house for the item's listings as
    -- soon as the item is put on it. A Magpie scan still asking for pages
    -- at the same moment makes the game say "you are doing that too fast",
    -- so the scan is stopped first. Magpie itself sends nothing.
    if ns.Scanner.IsScanning() then ns.Scanner.OnOtherSearch() end
    local location = ItemLocation:CreateFromBagAndSlot(entry.bag, entry.slot)
    if ns.UI and ns.UI.IsDocked and ns.UI.IsDocked() then ns.UI.Hide() end
    local ok, err = pcall(frame.SetPostItem, frame, location)
    debug("AuctionHouseFrame:SetPostItem(bag %d slot %d) -> %s %s", entry.bag, entry.slot, show(ok), show(err))
    if not ok then return false, "the game's Sell page refused the item" end
    -- Magpie's price and amount go into the page's own boxes where it has
    -- them; the player checks them and presses the game's Post button.
    local filled = false
    for _, name in ipairs({ "CommoditiesSellFrame", "ItemSellFrame" }) do
        local sell = frame[name]
        local shown = sell and (not sell.IsShown or sell:IsShown())
        if shown and sell.PriceInput and sell.PriceInput.SetAmount then
            -- Only the price box is filled; the page's own amount is left as the game sets it.
            filled = pcall(sell.PriceInput.SetAmount, sell.PriceInput, entry.price) or filled
            debug("%s price %d filled: %s", name, entry.price, show(filled))
        end
    end
    entry.stage, entry.handed, entry.note = "sent", true, nil
    if pending and pending.entry == entry then pending = nil end
    if filled then
        ns.Print(("%s is on the game's Sell page at %s each. Check the amount and press the game's Post button."):format(
            ns.ItemLabel(entry.itemID), ns.FormatMoney(entry.price)))
    else
        ns.Print(("%s is on the game's Sell page. Set the price to %s each and press the game's Post button."):format(
            ns.ItemLabel(entry.itemID), ns.FormatMoney(entry.price)))
    end
    refresh()
    return true
end

-- The game's error codes, in words, where its enum names them.
local function errorText(code)
    local names = Enum and Enum.AuctionHouseError
    if type(names) == "table" then
        for name, value in pairs(names) do
            if value == code then return (name:gsub("(%l)(%u)", "%1 %2"):lower()) end
        end
    end
    return code and ("error " .. tostring(code)) or "an error"
end

local function sentEntry()
    for _, entry in ipairs(list) do
        if entry.stage == "sent" then return entry end
    end
end

-- Bags changed: list them again, unless a post is waiting on the game.
local function bagsChanged()
    if not (ns.UI and ns.UI.Mode and ns.UI.Mode() == "sell" and ns.UI.IsShown()) then return end
    for _, entry in ipairs(list) do
        if entry.stage == "sent" or entry.stage == "confirm" then return end
    end
    Sell.Refresh()
    refresh()
end

local frame = CreateFrame("Frame")
for _, event in ipairs({
    "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED",
    "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_POST_ERROR", "BAG_UPDATE_DELAYED",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "UI_ERROR_MESSAGE", "CHAT_MSG_SYSTEM",
    "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
}) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, code, detail)
    local entry = sentEntry()
    if entry and event ~= "BAG_UPDATE_DELAYED" then debug("%s %s %s", event, show(code), show(detail)) end
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        if entry and code == ns.name then
            entry.fallback = true
            fail(entry, "the game blocked Magpie from posting (" .. tostring(detail) .. "). Press Sell tab to post it from the game's own Sell page")
        end
        return
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if entry then fail(entry, "the game dropped the post because the auction house was busy; try again") end
        return
    elseif event == "UI_ERROR_MESSAGE" then
        if entry and type(detail) == "string" then fail(entry, "the game said: " .. detail) end
        return
    elseif event == "CHAT_MSG_SYSTEM" then
        -- The game's own "Auction created." line.
        local created = rawget(_G, "ERR_AUCTION_STARTED")
        if entry and created and code == created then posted(entry) end
        return
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT"
        or event == "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED" then
        return
    end
    if event == "AUCTION_HOUSE_CLOSED" then
        pending = nil
        return
    elseif event == "BAG_UPDATE_DELAYED" then
        return bagsChanged()
    end
    if not entry then return end
    if event == "AUCTION_HOUSE_AUCTION_CREATED" then
        posted(entry, code)
    elseif event == "AUCTION_HOUSE_POST_WARNING" then
        -- The game wants the post confirmed, as its own Sell tab would ask.
        if pending and pending.entry == entry then
            entry.stage = "confirm"
            ns.Print("the game wants a confirmation for this post. Click Confirm post.")
            refresh()
        else
            fail(entry, "the game asked for a confirmation Magpie cannot give")
        end
    else
        fail(entry, "the game said " .. errorText(code))
    end
end)
