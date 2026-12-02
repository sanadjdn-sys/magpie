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

-- Some clients only accept whole silver; the game says which.
local function step()
    local ok, copper = api("SupportsCopperValues")
    if ok and copper == false then return 100 end
    return 1
end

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
function Sell.Suggest(record)
    local unit = step()
    local price = record.marketValue
    if record.min and record.min > 0 and record.min >= record.marketValue * KEEP_CLOSE then
        -- Undercut by the chosen share of the price, and by at least the
        -- smallest step the game allows.
        local share = (ns.settings and ns.settings.undercutPercent or 0) / 100
        price = record.min - math.max(unit, math.floor(record.min * share))
    end
    price = math.floor(price / unit) * unit
    return math.max(unit, price)
end

-- Looks through the bags. Returns the list, or nil and a reason.
function Sell.Refresh()
    list, pending = {}, nil
    local bags = C_Container
    if not (bags and bags.GetContainerNumSlots and bags.GetContainerItemInfo) then
        return nil, "this game version does not let Magpie read the bags"
    end
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local okSlots, slots = pcall(bags.GetContainerNumSlots, bag)
        for slot = 1, (okSlots and slots or 0) do
            local ok, info = pcall(bags.GetContainerItemInfo, bag, slot)
            if ok and type(info) == "table" and info.itemID and not info.isBound then
                local record = ns.Data.Get(info.itemID, Sell.VersionFromLink(info.hyperlink))
                if record and record.marketValue > 0 then
                    local quantity = info.stackCount or 1
                    local price = Sell.Suggest(record)
                    list[#list + 1] = {
                        bag = bag, slot = slot, itemID = info.itemID, quantity = quantity,
                        price = price, value = record.marketValue, lowest = record.min,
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
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(entry.itemID)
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
    refresh()
    return false, message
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
        refresh()
        return true
    end
    if entry.stage ~= "found" and entry.stage ~= "failed" then return false, "already posted" end

    -- The bags may have changed since the list was made.
    local ok, info = pcall(C_Container.GetContainerItemInfo, entry.bag, entry.slot)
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
    if needsConfirm == true then
        pending = { entry = entry, commodity = commodity, args = args, count = commodity and 4 or 5 }
        entry.stage = "confirm"
    else
        entry.stage = "sent"
    end
    entry.note = nil
    refresh()
    return true
end

local frame = CreateFrame("Frame")
for _, event in ipairs({
    "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED",
}) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event)
    if event == "AUCTION_HOUSE_CLOSED" then
        pending = nil
        return
    end
    for _, entry in ipairs(list) do
        if entry.stage == "sent" then
            if event == "AUCTION_HOUSE_AUCTION_CREATED" then
                entry.stage = "posted"
                ns.Print(("posted %s x%d at %s each."):format(
                    ns.ItemLabel(entry.itemID), entry.post, ns.FormatMoney(entry.price)))
            else
                entry.stage, entry.note = "failed", "the game reported an error"
            end
            refresh()
            return
        end
    end
end)
