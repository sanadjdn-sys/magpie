-- Magpie: shared namespace, settings and small helpers.
--
-- Magpie never buys, bids, posts or cancels by itself. Anything that spends
-- gold happens only from a click or typed command made by the player.

local ADDON_NAME, ns = ...

ns.name = ADDON_NAME
ns.version = "0.3.0"

-- All prices are in copper.
ns.defaults = {
    house = 114,             -- auction house id from the price file (114: EU Normal Horde)
    maxPriceRatio = 0.60,    -- flag when price is at or below this share of market value
    minProfit = 10000,       -- per auction, after the cut and deposit (1g)
    minSalesPerDay = 0.3,    -- skip items selling slower than this, once sell speed is known
    minHours = 12,           -- hourly snapshots of history needed before trusting a value
    auctionCut = 0.05,       -- share the auction house keeps on a sale
    depositPerUnit = 0,      -- listing deposit to subtract, per unit
    maxSpendPerItem = 500000, -- never flag a single purchase above this (50g)
    maxDataAgeHours = 6,     -- warn when the price file is older than this
    dealsShown = 15,
    showWithAuctionHouse = true, -- open the deals window with the auction house
}

function ns.InitSettings()
    MagpieDB = MagpieDB or {}
    MagpieDB.settings = MagpieDB.settings or {}
    local settings = MagpieDB.settings
    for key, value in pairs(ns.defaults) do
        if settings[key] == nil then settings[key] = value end
    end
    ns.settings = settings
    return settings
end

function ns.Print(message)
    print("|cff66ccffMagpie|r: " .. tostring(message))
end

-- 123456 -> "12g 34s 56c"
function ns.FormatMoney(copper)
    copper = math.floor(tonumber(copper) or 0)
    local sign = ""
    if copper < 0 then
        sign = "-"
        copper = -copper
    end
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    local rest = copper % 100
    if gold > 0 then
        return ("%s%dg %02ds %02dc"):format(sign, gold, silver, rest)
    elseif silver > 0 then
        return ("%s%ds %02dc"):format(sign, silver, rest)
    end
    return ("%s%dc"):format(sign, rest)
end

-- A clickable chat link, with the name when the client already knows it.
function ns.ItemLabel(itemID)
    local name
    if C_Item and C_Item.GetItemNameByID then
        name = C_Item.GetItemNameByID(itemID)
    end
    if name then
        return ("|Hitem:%d|h[%s]|h"):format(itemID, name)
    end
    return ("|Hitem:%d|h[item %d]|h"):format(itemID, itemID)
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(_, event, name)
    if event ~= "ADDON_LOADED" or name ~= ADDON_NAME then return end
    ns.InitSettings()
    local ok, problem = ns.Data.Load()
    if ok then
        ns.Print(("price data loaded: %d items, %s old. Type /magpie for commands."):format(
            ns.Data.Count(), ns.Data.AgeText()))
    else
        ns.Print("no price data yet (" .. tostring(problem) .. "). Type /magpie for commands.")
    end
end)
