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
            fail(entry, "the game did not answer. Try posting it from the auction house's own Sell tab")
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
    if entry.stage ~= "found" and entry.stage ~= "failed" then return false, "already posted" end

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
    if commodity then
        args = { location, duration, entry.post, entry.price }
        sent, needsConfirm = api("PostCommodity", unpack(args))
    else
        -- Item auctions are priced per auction; no starting bid, buyout only.
        args = { location, duration, entry.post, nil, entry.price }
        sent, needsConfirm = api("PostItem", unpack(args, 1, 5))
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
}) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, code)
    if event == "AUCTION_HOUSE_CLOSED" then
        pending = nil
        return
    elseif event == "BAG_UPDATE_DELAYED" then
        return bagsChanged()
    end
    local entry = sentEntry()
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
