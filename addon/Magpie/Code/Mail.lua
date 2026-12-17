-- When the gold from a sold auction is taken from the mailbox, prints one
-- chat line: what the item was bought for, what it sold for, and the profit
-- after the auction house's cut.
--
-- This file only watches. It hooks the game's TakeInboxMoney and
-- AutoLootMailItem with hooksecurefunc, which runs after the player's own
-- click and cannot change it, and reads the mail's sale details. It never
-- opens or takes mail by itself.

local _, ns = ...

local Mail = {}
ns.Mail = Mail

local recent = {} -- [mail key] = time printed, so one mail is reported once

local function call(name, ...)
    local fn = _G[name]
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end

local function signed(copper)
    if copper < 0 then return "|cffff6060-" .. ns.FormatMoney(-copper) .. "|r" end
    return "|cff40e040+" .. ns.FormatMoney(copper) .. "|r"
end

-- The item a sale mail names. The mail gives only the name, so it is
-- matched against the items Magpie has records of, sales waiting to be
-- collected first.
function Mail.ItemByName(name)
    if not name or name == "" then return nil end
    local db = MagpieDB or {}
    for index = #(db.sales or {}), 1, -1 do
        local entry = db.sales[index]
        if not entry.collected and ns.ItemName(entry.itemID) == name then return entry.itemID end
    end
    for _, auction in ipairs(ns.Auctions and ns.Auctions.Stored() or {}) do
        if ns.ItemName(auction.itemID) == name then return auction.itemID end
    end
    for index = #(db.ledger or {}), 1, -1 do
        local entry = db.ledger[index]
        if ns.ItemName(entry.itemID) == name then return entry.itemID end
    end
    for index = #(db.sales or {}), 1, -1 do
        if ns.ItemName(db.sales[index].itemID) == name then return db.sales[index].itemID end
    end
    if C_Item and C_Item.GetItemInfoInstant then
        local ok, itemID = pcall(C_Item.GetItemInfoInstant, name)
        if ok and type(itemID) == "number" then return itemID end
    end
    return nil
end

-- The chat line for one collected sale. `gross` is the sale price before
-- the cut, `cut` what the auction house kept.
function Mail.Text(itemID, name, quantity, gross, cut, cost)
    local label = itemID and ns.ItemLabel(itemID) or ("[" .. tostring(name) .. "]")
    local text = ("sold %s x%d: "):format(label, quantity)
    local net = gross - cut
    local each = quantity > 1 and (" (%s each)"):format(ns.FormatMoney(gross / quantity)) or ""
    if not cost then
        return text .. ("bought for: not recorded, sold for %s%s, %s after the %s AH cut."):format(
            ns.FormatMoney(gross), each, ns.FormatMoney(net), ns.FormatMoney(cut))
    end
    return text .. ("bought for %s, sold for %s%s, AH cut %s, profit %s."):format(
        ns.FormatMoney(cost), ns.FormatMoney(gross), each, ns.FormatMoney(cut), signed(net - cost))
end

-- After the player takes a mail's gold: reports it when it is a sale.
function Mail.OnTake(index)
    if type(index) ~= "number" then return end
    local ok, kind, name, _, bid, _, deposit, consignment, _, _, count = call("GetInboxInvoiceInfo", index)
    if not ok or kind ~= "seller" or type(bid) ~= "number" or bid <= 0 then return end
    local okH, _, _, sender, subject, money, _, daysLeft = call("GetInboxHeaderInfo", index)
    local key = table.concat({ tostring(name), bid, tostring(deposit), tostring(consignment),
        tostring(okH and subject), tostring(okH and money), tostring(okH and daysLeft) }, "|")
    if recent[key] and time() - recent[key] < 30 then return end
    recent[key] = time()

    local itemID = Mail.ItemByName(name)
    local quantity = type(count) == "number" and count > 0 and count or nil
    local cut = type(consignment) == "number" and consignment > 0 and consignment
        or math.floor(bid * ns.settings.auctionCut + 0.5)
    local cost
    if itemID then
        local entry = ns.Ledger.Collected(itemID, quantity, bid)
        quantity = quantity or entry.quantity
        cost = entry.cost
    end
    ns.Print(Mail.Text(itemID, name, quantity or 1, bid, cut, cost))
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

if hooksecurefunc then
    for _, name in ipairs({ "TakeInboxMoney", "AutoLootMailItem" }) do
        if type(_G[name]) == "function" then
            pcall(hooksecurefunc, name, function(index) Mail.OnTake(index) end)
        end
    end
end
