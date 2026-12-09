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
local alerted = {}   -- [auction key] = the lowest price already alerted about

-- Every character's auctions are kept in the shared saved variables, so
-- that on any character Magpie can say when another one's were undercut.
-- They are what the game listed the last time that character opened its
-- auctions or posted through Magpie, nothing read from outside the game.
local function characterKey()
    local name = UnitName and UnitName("player") or "you"
    local realm = GetRealmName and GetRealmName() or ""
    return realm ~= "" and (name .. "-" .. realm) or name
end
Auctions.Character = characterKey

local function characters()
    MagpieDB = MagpieDB or {}
    MagpieDB.characters = MagpieDB.characters or {}
    return MagpieDB.characters
end

local function shortName(key)
    return (tostring(key):match("^([^%-]+)")) or tostring(key)
end
Auctions.ShortName = shortName

-- This character's auctions that have not sold, into the shared store.
local function save()
    local mine = {}
    for _, entry in ipairs(list) do
        if not entry.sold and not entry.character then
            mine[#mine + 1] = {
                auctionID = entry.auctionID, itemID = entry.itemID, quantity = entry.quantity,
                unit = entry.unit, expires = entry.timeLeft and time() + entry.timeLeft or nil,
            }
        end
    end
    characters()[characterKey()] = { auctions = mine, at = time() }
end

-- Called when a post made through Magpie went up.
function Auctions.Posted(auctionID, itemID, quantity, unit, duration)
    local store = characters()
    local mine = store[characterKey()] or { auctions = {} }
    store[characterKey()] = mine
    local hours = ({ 2, 8, 24 })[duration or 2] or 8 -- Forever: 2, 8 or 24 hours
    table.insert(mine.auctions, { auctionID = auctionID, itemID = itemID, quantity = quantity,
        unit = unit, expires = time() + hours * 3600 })
    mine.at = time()
end

-- Every stored auction that has not run out, on every character:
-- { character, auctionID, itemID, quantity, unit, expires }.
function Auctions.Stored()
    local out, now = {}, time()
    for key, data in pairs(characters()) do
        local keep = {}
        for _, auction in ipairs(data.auctions or {}) do
            if not auction.expires or auction.expires > now then
                keep[#keep + 1] = auction
                out[#out + 1] = { character = key, auctionID = auction.auctionID, itemID = auction.itemID,
                    quantity = auction.quantity, unit = auction.unit, expires = auction.expires }
            end
        end
        data.auctions = keep
    end
    table.sort(out, function(a, b)
        if a.character ~= b.character then return a.character < b.character end
        return (a.auctionID or 0) < (b.auctionID or 0)
    end)
    return out
end

-- The lowest price listed for an item: from the last scan when it saw the
-- item and is newer than the price file, else the file's. Also says which.
local function lowest(itemID)
    local price, _, source = ns.Data.Lowest(itemID)
    return price, source
end
Auctions.Lowest = lowest

-- Whether any of the player's characters has this item up at this price,
-- in which case a cheaper listing at that price is the player's own.
local function ours(itemID, price, stored)
    for _, auction in ipairs(stored) do
        if auction.itemID == itemID and auction.unit == price then return true end
    end
    return false
end

-- The stored auctions, on any character, that something cheaper undercuts.
function Auctions.Undercut()
    local stored, found = Auctions.Stored(), {}
    for _, auction in ipairs(stored) do
        local price, source = lowest(auction.itemID)
        if price and price < auction.unit and not ours(auction.itemID, price, stored) then
            auction.lowest, auction.source = price, source
            found[#found + 1] = auction
        end
    end
    return found
end

local function alertKey(auction)
    return auction.character .. ":" .. (auction.auctionID or (auction.itemID .. "@" .. auction.unit))
end

-- Says in chat which auctions were undercut since the last alert, with a
-- sound and an on-screen line. Each auction is named again only when
-- someone goes lower still. Nothing is cancelled or posted.
function Auctions.Alert()
    if not (ns.settings and ns.settings.undercutAlerts) then return 0 end
    local new = {}
    for _, auction in ipairs(Auctions.Undercut()) do
        local key = alertKey(auction)
        if not alerted[key] or auction.lowest < alerted[key] then
            alerted[key] = auction.lowest
            new[#new + 1] = auction
        end
    end
    if #new == 0 then return 0 end
    local here = characterKey()
    for index, auction in ipairs(new) do
        if index > 5 then
            ns.Print(("... and %d more. The Auctions tab lists them all."):format(#new - 5))
            break
        end
        local where = auction.character == here and "" or (" on " .. shortName(auction.character))
        ns.Print(("undercut: %s x%d%s, yours %s, lowest now %s%s."):format(
            ns.ItemLabel(auction.itemID), auction.quantity or 1, where, ns.FormatMoney(auction.unit),
            ns.FormatMoney(auction.lowest),
            auction.source == "file" and (" (price file, %s old)"):format(ns.Data.AgeText()) or ""))
    end
    ns.Print("to repost: Cancel it on the Auctions tab of the character that owns it, take it from the mailbox, and post it again from the Sell tab.")
    pcall(function() PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master") end)
    pcall(function()
        UIErrorsFrame:AddMessage(("Magpie: %d of your auctions undercut"):format(#new), 1, 0.38, 0.38)
    end)
    return #new
end

-- A finished scan: its lowest prices replace the price file's for the
-- undercut check. Gear listed in several versions is left to the file,
-- since one lowest price says little about one version.
function Auctions.FromScan(results)
    ns.Data.SetLive(results)
    local stored = Auctions.Stored()
    for _, entry in ipairs(list) do
        local price = not entry.sold and lowest(entry.itemID)
        if price then
            entry.lowest = price
            entry.undercut = price < entry.unit and not ours(entry.itemID, price, stored)
        end
    end
    return Auctions.Alert()
end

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

-- Gold from a sale reaches the mailbox after a delay. The game says how
-- long for a sold auction it still lists (timeLeftSeconds); when it does
-- not, an hour from when Magpie saw the sale is the estimate.
Auctions.MAIL_DELAY = 3600

function Auctions.MailText(entry)
    if not entry.mailAt then return "gold in the mail" end
    local left = entry.mailAt - time()
    if left <= 0 then return "gold in the mail" end
    local when = left >= 3600 and ("%dh %02dm"):format(math.floor(left / 3600), math.floor(left % 3600 / 60))
        or ("%d min"):format(math.max(1, math.ceil(left / 60)))
    return (entry.mailGuess and "gold in about " or "gold in ") .. when
end

local function read()
    local before = {}
    for _, entry in ipairs(list or {}) do before[entry.auctionID] = entry end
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
            local low = lowest(itemID) or 0
            local sold = isSold(info.status)
            list[#list + 1] = {
                auctionID = info.auctionID, itemID = itemID, quantity = quantity, unit = unit,
                sold = sold, timeLeft = info.timeLeftSeconds, lowest = low,
                usual = record and record.marketValue or 0,
                undercut = not sold and low > 0 and low < unit,
                stage = sold and "sold" or "listed",
            }
            if ns.Sell and ns.Sell.debug then
                ns.Print(("owned auction %d: status %s, timeLeftSeconds %s"):format(
                    info.auctionID, tostring(info.status), tostring(info.timeLeftSeconds)))
            end
            if sold then
                local entry, seen = list[#list], before[info.auctionID]
                if info.timeLeftSeconds and info.timeLeftSeconds > 0 then
                    entry.mailAt = time() + info.timeLeftSeconds
                elseif seen and seen.mailAt then
                    entry.mailAt, entry.mailGuess = seen.mailAt, seen.mailGuess
                end
            end
            if sold then ns.Ledger.Sold(info.auctionID, itemID, quantity, unit * quantity) end
        end
    end
    table.sort(list, function(a, b)
        if a.sold ~= b.sold then return a.sold end
        if a.undercut ~= b.undercut then return a.undercut end
        return a.auctionID < b.auctionID
    end)
    save()
    -- The player's own cheaper listing is not an undercut.
    local stored = Auctions.Stored()
    for _, entry in ipairs(list) do
        if entry.undercut and ours(entry.itemID, entry.lowest, stored) then entry.undercut = false end
    end
    refresh()
end

-- This character's auctions, then the other characters' from the shared
-- store. Those can only be looked at here; cancelling happens on the
-- character that owns them.
function Auctions.List()
    local rows, here, stored = {}, characterKey(), Auctions.Stored()
    for _, entry in ipairs(list) do rows[#rows + 1] = entry end
    for _, auction in ipairs(stored) do
        if auction.character ~= here then
            local record = ns.Data.Get(auction.itemID)
            local low = lowest(auction.itemID) or 0
            rows[#rows + 1] = {
                character = auction.character, auctionID = auction.auctionID, itemID = auction.itemID,
                quantity = auction.quantity or 1, unit = auction.unit, sold = false, lowest = low,
                usual = record and record.marketValue or 0, stage = "elsewhere",
                timeLeft = auction.expires and math.max(0, auction.expires - time()) or nil,
                undercut = low > 0 and low < auction.unit and not ours(auction.itemID, low, stored),
            }
        end
    end
    return rows
end
function Auctions.IsLoading() return loading end

function Auctions.Counts()
    local undercut, sold, rows = 0, 0, Auctions.List()
    for _, entry in ipairs(rows) do
        if entry.undercut then undercut = undercut + 1 end
        if entry.sold then sold = sold + 1 end
    end
    return #rows, undercut, sold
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
    local name = ns.ItemName(entry.itemID)
    local text = ("%s x%d  "):format(name or ("item " .. entry.itemID), entry.quantity)
    if entry.character then text = text .. ("(on %s) "):format(shortName(entry.character)) end
    if entry.sold then
        return text .. ("sold for %s each, %s"):format(ns.FormatMoney(entry.unit), Auctions.MailText(entry))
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
    local total, undercut, sold = Auctions.Counts()
    if not loadedAt and total == 0 then
        return "Press the Auctions tab at the auction house to list your auctions."
    end
    if total == 0 then return "You have no auctions up." end
    local scanAge, fileAge = ns.Data.LiveAge(), ns.Data.Age()
    local source = scanAge and (not fileAge or scanAge < fileAge)
        and ("your last scan, %d min ago"):format(math.floor(scanAge / 60))
        or ("the price file, %s old"):format(ns.Data.AgeText())
    return ("%d auctions: %d undercut, %d sold. Lowest prices from %s."):format(total, undercut, sold, source)
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "OWNED_AUCTIONS_UPDATED", "AUCTION_CANCELED", "AUCTION_HOUSE_CLOSED", "PLAYER_LOGIN" }) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, auctionID)
    if event == "OWNED_AUCTIONS_UPDATED" then
        read()
    elseif event == "PLAYER_LOGIN" then
        -- On logging in, any character's auctions the price file shows as
        -- undercut, once the chat window is ready.
        if C_Timer and C_Timer.After then C_Timer.After(8, Auctions.Alert) else Auctions.Alert() end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        loading = false
    else
        -- The game says an auction is gone both when it was cancelled and
        -- when a buyer took it. Only one Magpie was asked to cancel is a
        -- cancel; any other is a sale, recorded for the Profit tab.
        for index, entry in ipairs(list) do
            if entry.auctionID == auctionID or (auctionID == nil and entry.stage == "cancelling") then
                if entry.stage == "cancelling" then
                    table.remove(list, index)
                    ns.Print(("cancelled your auction of %s. It is in your mailbox."):format(ns.ItemLabel(entry.itemID)))
                elseif not entry.sold then
                    entry.sold, entry.undercut, entry.stage = true, false, "sold"
                    entry.mailAt, entry.mailGuess = time() + Auctions.MAIL_DELAY, true
                    ns.Ledger.Sold(entry.auctionID, entry.itemID, entry.quantity, entry.unit * entry.quantity)
                    ns.Print(("sold %s x%d for %s, %s."):format(ns.ItemLabel(entry.itemID), entry.quantity,
                        ns.FormatMoney(entry.unit * entry.quantity), Auctions.MailText(entry)))
                end
                save()
                break
            end
        end
        refresh()
    end
end)
