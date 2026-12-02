-- My auctions: what the player has listed, whether it has been undercut,
-- and what has sold.
--
-- The list is asked for when the player opens the tab or presses its
-- button. Cancelling is one click for one auction. Nothing here cancels or
-- reposts by itself.

local _, ns = ...

local Auctions = {}
ns.Auctions = Auctions

local list = {}
local loading = false
local loadedAt

local function api(name, ...)
    local fn = C_AuctionHouse and C_AuctionHouse[name]
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
end

local function refresh()
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

local function isSold(status)
    local kinds = Enum and Enum.AuctionStatus
    return status == (kinds and kinds.Sold or 1)
end

-- From a click: asks the game for the player's auctions.
function Auctions.Refresh()
    if not ns.Scanner.IsOpen() then return false, "open the auction house first" end
    local ok, err = api("QueryOwnedAuctions", {})
    if not ok then return false, "the game refused (" .. tostring(err) .. ")" end
    loading = true
    refresh()
    return true
end

local function read()
    loading, loadedAt, list = false, time(), {}
    local okN, count = api("GetNumOwnedAuctions")
    for index = 1, (okN and count or 0) do
        local ok, info = api("GetOwnedAuctionInfo", index)
        if ok and type(info) == "table" and info.auctionID and info.itemKey then
            local itemID = info.itemKey.itemID
            local quantity = info.quantity or 1
            -- The game gives the price of one unit for stackable goods and
            -- of the one item otherwise.
            local unit = info.buyoutAmount or info.bidAmount or 0
            local record = ns.Data.Get(itemID)
            local lowest = record and record.min or 0
            local sold = isSold(info.status)
            list[#list + 1] = {
                auctionID = info.auctionID, itemID = itemID, quantity = quantity, unit = unit,
                sold = sold, timeLeft = info.timeLeftSeconds, lowest = lowest,
                usual = record and record.marketValue or 0,
                undercut = not sold and lowest > 0 and lowest < unit,
                stage = sold and "sold" or "listed",
            }
            if sold then ns.Ledger.Sold(info.auctionID, itemID, quantity, unit * quantity) end
        end
    end
    table.sort(list, function(a, b)
        if a.sold ~= b.sold then return a.sold end
        if a.undercut ~= b.undercut then return a.undercut end
        return a.auctionID < b.auctionID
    end)
    refresh()
end

function Auctions.List() return list end
function Auctions.IsLoading() return loading end

function Auctions.Counts()
    local undercut, sold = 0, 0
    for _, entry in ipairs(list) do
        if entry.undercut then undercut = undercut + 1 end
        if entry.sold then sold = sold + 1 end
    end
    return #list, undercut, sold
end

-- From a click: cancels this one auction. The game keeps the deposit.
function Auctions.Cancel(entry)
    if not ns.Scanner.IsOpen() then return false, "open the auction house first" end
    if entry.stage ~= "listed" and entry.stage ~= "failed" then return false, "nothing to cancel" end
    local ok, err = api("CancelAuction", entry.auctionID)
    if not ok then
        entry.stage, entry.note = "failed", "the game refused"
        refresh()
        return false, "the game refused (" .. tostring(err) .. ")"
    end
    entry.stage, entry.note = "cancelling", nil
    refresh()
    return true
end

local function timeText(seconds)
    if not seconds then return nil end
    if seconds >= 3600 then return ("%d h left"):format(math.floor(seconds / 3600)) end
    return ("%d min left"):format(math.max(1, math.floor(seconds / 60)))
end

function Auctions.RowText(entry)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(entry.itemID)
    local text = ("%s x%d  "):format(name or ("item " .. entry.itemID), entry.quantity)
    if entry.sold then
        return text .. ("sold for %s each, the gold is in your mailbox"):format(ns.FormatMoney(entry.unit))
    end
    text = text .. ("yours %s each, lowest listed %s"):format(ns.FormatMoney(entry.unit),
        entry.lowest > 0 and ns.FormatMoney(entry.lowest) or "unknown")
    if entry.undercut then text = text .. " |cffff6060(undercut)|r" end
    local left = timeText(entry.timeLeft)
    if left then text = text .. ", " .. left end
    if entry.stage == "cancelling" then
        text = text .. " ... cancelling"
    elseif entry.stage == "failed" and entry.note then
        text = text .. " - " .. entry.note
    end
    return text
end

function Auctions.ButtonLabel(entry)
    if entry.stage == "listed" or entry.stage == "failed" then return "Cancel" end
    return nil
end

function Auctions.StatusLine()
    if loading then return "Asking the game for your auctions ..." end
    if not loadedAt then return "Press the Auctions tab at the auction house to list your auctions." end
    local total, undercut, sold = Auctions.Counts()
    if total == 0 then return "You have no auctions up." end
    return ("%d auctions: %d undercut, %d sold. Lowest prices are from the price file, %s old."):format(
        total, undercut, sold, ns.Data.AgeText())
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "OWNED_AUCTIONS_UPDATED", "AUCTION_CANCELED", "AUCTION_HOUSE_CLOSED" }) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, auctionID)
    if event == "OWNED_AUCTIONS_UPDATED" then
        read()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        loading = false
    else
        for index, entry in ipairs(list) do
            if entry.auctionID == auctionID or (auctionID == nil and entry.stage == "cancelling") then
                table.remove(list, index)
                ns.Print(("cancelled your auction of %s."):format(ns.ItemLabel(entry.itemID)))
                break
            end
        end
        refresh()
    end
end)
