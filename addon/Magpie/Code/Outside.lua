-- Notices purchases made outside Magpie: in the game's own auction house
-- window or another addon's. The profit tracker then knows what those items
-- cost when they sell.
--
-- This file only watches. It hooks the game's two buying functions with
-- hooksecurefunc, which runs after the original call and cannot change it,
-- and listens to the game's own events. It never asks the auction house for
-- anything and never buys.

local _, ns = ...

local Outside = {}
ns.Outside = Outside

local KEEP_KEYS = 8
local keys = {}     -- the items whose listings were looked up last, newest first
local pending = {}  -- [auctionID] = { itemID, quantity, cost }: buyouts sent, not confirmed yet
local quote         -- the total the game last quoted for a commodity purchase
local commodity     -- { itemID, quantity, cost }: a commodity purchase sent, not confirmed yet

local function api(name, ...)
    local fn = C_AuctionHouse and C_AuctionHouse[name]
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
end

local function record(purchase)
    ns.Ledger.BoughtOutside(purchase.itemID, purchase.quantity, purchase.cost)
    ns.Print(("noted your purchase of %s x%d for %s."):format(
        ns.ItemLabel(purchase.itemID), purchase.quantity, ns.FormatMoney(purchase.cost)))
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

-- The listing with this auction id, among the listings looked up lately.
local function findListing(auctionID)
    for _, key in ipairs(keys) do
        local okN, count = api("GetNumItemSearchResults", key)
        for index = 1, (okN and count or 0) do
            local ok, row = api("GetItemSearchResultInfo", key, index)
            if ok and type(row) == "table" and row.auctionID == auctionID then
                return key.itemID, row
            end
        end
    end
end

-- After the game's PlaceBid: a bid at the buyout price is a purchase.
function Outside.OnPlaceBid(auctionID, amount)
    local own = ns.Buy.Active()
    if own and own.auctionID == auctionID then return end -- Magpie's own, recorded there
    if type(auctionID) ~= "number" or type(amount) ~= "number" then return end
    local itemID, row = findListing(auctionID)
    if not itemID or not row.buyoutAmount or row.buyoutAmount <= 0 or amount < row.buyoutAmount then
        return -- an ordinary bid, or a listing Magpie cannot identify
    end
    -- One purchase buys one item at the row's buyout, however many the row groups.
    pending[auctionID] = { itemID = itemID, quantity = 1, cost = row.buyoutAmount }
end

-- After the game's ConfirmCommoditiesPurchase.
function Outside.OnConfirmCommodity(itemID, quantity)
    local own = ns.Buy.Active()
    if own and own.commodity and own.itemID == itemID then return end
    if type(itemID) ~= "number" or type(quantity) ~= "number" or not quote then return end
    commodity = { itemID = itemID, quantity = quantity, cost = quote }
end

local function remember(itemKey)
    if type(itemKey) ~= "table" or not itemKey.itemID then return end
    table.insert(keys, 1, itemKey)
    keys[KEEP_KEYS + 1] = nil
end

local frame = CreateFrame("Frame")
for _, event in ipairs({
    "ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_PRICE_UPDATED",
    "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
    "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_CLOSED",
}) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, first, second)
    if event == "ITEM_SEARCH_RESULTS_UPDATED" then
        remember(first)
    elseif event == "COMMODITY_PRICE_UPDATED" then
        quote = type(second) == "number" and second or nil
    elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
        if commodity then record(commodity) end
        commodity, quote = nil, nil
    elseif event == "COMMODITY_PURCHASE_FAILED" then
        commodity, quote = nil, nil
    elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
        local purchase = pending[first]
        if purchase then
            pending[first] = nil
            record(purchase)
        end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        keys, pending, quote, commodity = {}, {}, nil, nil
    end
end)

if hooksecurefunc and C_AuctionHouse then
    if C_AuctionHouse.PlaceBid then
        pcall(hooksecurefunc, C_AuctionHouse, "PlaceBid", function(...) Outside.OnPlaceBid(...) end)
    end
    if C_AuctionHouse.ConfirmCommoditiesPurchase then
        pcall(hooksecurefunc, C_AuctionHouse, "ConfirmCommoditiesPurchase",
            function(...) Outside.OnConfirmCommodity(...) end)
    end
end
