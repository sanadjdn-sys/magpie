-- Magpie: shared namespace, settings and small helpers.
--
-- Magpie never buys, bids, posts or cancels by itself. Anything that spends
-- gold happens only from a click or typed command made by the player.

local ADDON_NAME, ns = ...

ns.name = ADDON_NAME
ns.version = "0.17.12"

-- All prices are in copper.
ns.defaults = {
    house = 114,             -- auction house id from the price file (114: EU Normal Horde)
    maxPriceRatio = 0.60,    -- flag when price is at or below this share of market value
    minProfit = 10000,       -- per auction, after the cut and deposit (1g)
    minSalesPerDay = 0.3,    -- items selling slower than this are slow sellers, once sell speed is known
    minHours = 6,            -- price snapshots needed before an item is judged at all (fixed)
    auctionCut = 0.05,       -- share the auction house keeps on a sale
    depositPerUnit = 0,      -- listing deposit to subtract, per unit
    maxSpendPerItem = 500000, -- never flag a single purchase above this (50g)
    maxDataAgeHours = 6,     -- warn when the price file is older than this
    dealsShown = 15,
    showWithAuctionHouse = true, -- open the deals window with the auction house
    dockInAuctionHouse = true,   -- sit inside the auction house window instead of floating
    skipJunk = true,         -- leave out grey items and white weapons and armour
    scanSkipGrey = false,    -- scans ask the game to leave grey items out: fewer pages, but no grey vendor flips or grey undercut alerts
    skipSlow = true,         -- leave out items under minSalesPerDay; off: show them tagged "slow seller"
    skipRandomStats = true,  -- leave out gear whose stats differ from one listing to the next
    dealSound = true,        -- play a sound when a scan finds deals
    autoScan = false,        -- keep scanning while the Deals tab is open
    tooltipGraph = true,     -- price history graph under item tooltips
    directPost = false,      -- post from Magpie's own button (the game ignores this on Forever so far)
    undercutAlerts = true,   -- say in chat when any character's auctions are undercut
    dealFlash = true,        -- flash the screen edges when a scan finds deals
    tooltipPrices = true,    -- show Magpie's value on item tooltips
    showMinimap = true,      -- show the minimap button
    minimapAngle = 215,      -- where the button sits around the minimap, in degrees
    postDuration = 2,        -- auction length when posting: 1 = 2 h, 2 = 8 h, 3 = 24 h (Forever)
    sellMode = "both",       -- Deals: "quick" (under the current listings), "hold" (5-day average) or "both"
    undercutPercent = 0,     -- undercut the lowest listing by this share (0 = the smallest step)
}

-- Number settings the player can change. `low`, `high` and `step` are in
-- the units the player types and sees; `store` turns those into the saved
-- value and `read` turns it back.
ns.Options = {
    { name = "discount", key = "maxPriceRatio", low = 5, high = 95, step = 5,
      label = "Discount needed",
      help = "percent below market value needed to flag (40 means 40% off)",
      store = function(v) return 1 - v / 100 end,
      read = function(v) return math.floor((1 - v) * 100 + 0.5) end,
      show = function(v) return ("%d%%"):format(math.floor((1 - v) * 100 + 0.5)) end },
    { name = "profit", key = "minProfit", low = 0, high = 100000, step = 0.5, money = true,
      label = "Smallest profit",
      help = "smallest profit worth flagging: 8 is 8g, and 8,50 or 8.50 or 8g50 or 8g 50s is 8g 50s",
      store = function(v) return math.floor(v * 10000 + 0.5) end,
      read = function(v) return v / 10000 end,
      show = function(v) return ns.GoldText(v) end },
    { name = "spend", key = "maxSpendPerItem", low = 0.01, high = 1000000, step = 10, money = true,
      label = "Most to spend on one buy",
      help = "most to spend on one purchase: 8 is 8g, and 8,50 or 8.50 or 8g50 or 8g 50s is 8g 50s",
      store = function(v) return math.floor(v * 10000 + 0.5) end,
      read = function(v) return v / 10000 end,
      show = function(v) return ns.GoldText(v) end },
    { name = "sales", key = "minSalesPerDay", low = 0, high = 50, step = 0.1, slider = true,
      label = "Fewest sales a day",
      help = "items that sell fewer than this many a day on your auction house count as slow sellers, once sell speed is known",
      store = function(v) return math.floor(v * 10 + 0.5) / 10 end,
      read = function(v) return v end,
      show = function(v) return ("%.1f"):format(v) end },
    { name = "length", key = "postDuration", low = 1, high = 3, step = 1,
      label = "Auction length when posting",
      help = "how long your auctions run: 1 is 2 hours, 2 is 8 hours, 3 is 24 hours",
      store = function(v) return math.floor(v) end,
      read = function(v) return v end,
      show = function(v) return ({ "2 hours", "8 hours", "24 hours" })[v] or tostring(v) end },
    { name = "undercut", key = "undercutPercent", low = 0, high = 50, step = 1,
      label = "Undercut the lowest by",
      help = "percent to undercut the lowest listing by when posting (0 means by the smallest coin)",
      store = function(v) return math.floor(v) end,
      read = function(v) return v end,
      show = function(v) return v == 0 and "smallest coin" or ("%d%%"):format(v) end },
}

-- On/off settings, in the order the settings menu lists them.
ns.Toggles = {
    { key = "showWithAuctionHouse", label = "Open with the auction house (when not inside it)" },
    { key = "dockInAuctionHouse", label = "Sit inside the auction house window" },
    { key = "skipJunk", label = "Leave out grey items and white weapons/armour" },
    { key = "skipRandomStats", label = "Leave out gear with random stats" },
    { key = "skipSlow", label = "Leave out slow sellers (under the fewest sales a day)" },
    { key = "autoScan", label = "Keep scanning while the Deals tab is open" },
    { key = "scanSkipGrey", label = "Faster scans: leave grey items out of the scan" },
    { key = "dealSound", label = "Sound when a scan finds deals" },
    { key = "dealFlash", label = "Screen flash when a scan finds deals" },
    { key = "tooltipPrices", label = "Prices on item tooltips" },
    { key = "tooltipGraph", label = "Price history graph under item tooltips" },
    { key = "undercutAlerts", label = "Undercut alerts for all your characters' auctions" },
    { key = "showMinimap", label = "Minimap button" },
}

-- Sets a number setting from the value the player typed or clicked to.
-- Returns true or false, and a sentence to show either way.
function ns.SetOption(name, typed)
    for _, item in ipairs(ns.Options) do
        if item.name == name then
            if not typed or typed < item.low or typed > item.high then
                return false, ("%s needs a number from %s to %d."):format(name, tostring(item.low), item.high)
            end
            ns.settings[item.key] = item.store(typed)
            return true, ("%s is now %s. Scan again to apply it."):format(
                name, item.show(ns.settings[item.key]))
        end
    end
    return false, "no setting called " .. tostring(name) .. "."
end

-- Gold and silver, without copper: "8g 50s", "8g", "50s".
function ns.GoldText(copper)
    copper = math.floor((tonumber(copper) or 0) + 0.5)
    local gold, silver = math.floor(copper / 100 / 100), math.floor(copper / 100) % 100
    if gold > 0 and silver > 0 then return ("%dg %02ds"):format(gold, silver) end
    if gold > 0 then return ("%dg"):format(gold) end
    if silver > 0 then return ("%ds"):format(silver) end
    return copper > 0 and ("%dc"):format(copper) or "0g"
end

-- Reads an amount of money as typed. A plain number is gold, with a comma
-- or a point before the silver: "8", "8,50", "8.50". Units work too:
-- "8g50", "8g 50s", "50s", "1g 20s 5c". A bare number after the gold is
-- silver, so no copper ever has to be typed. Returns copper, or nil if it
-- makes no sense.
function ns.ParseMoney(text)
    text = tostring(text or ""):lower():gsub(",", "."):gsub("^%s+", ""):gsub("%s+$", "")
    local plain = tonumber((text:gsub("%s", "")))
    if plain then
        if plain < 0 then return nil end
        return math.floor(plain * 10000 + 0.5)
    end
    -- "8g50": the number after the gold is silver.
    local gold, silver = text:match("^([%d%.]+)%s*g%a*%s*(%d+)$")
    if gold and tonumber(gold) then
        return math.floor(tonumber(gold) * 10000 + tonumber(silver) * 100 + 0.5)
    end
    local total, found = 0, false
    local rest = text:gsub("([%d%.]+)%s*([gsc])%a*", function(amount, unit)
        local number = tonumber(amount)
        if number then
            found = true
            total = total + number * (unit == "g" and 10000 or unit == "s" and 100 or 1)
        end
        return ""
    end)
    if not found or rest:find("%S") then return nil end
    return math.floor(total + 0.5)
end

-- Sets a setting from what was typed into its box in the settings menu:
-- money as above, anything else by the first number in the text.
function ns.TypeOption(name, text)
    for _, item in ipairs(ns.Options) do
        if item.name == name then
            local typed
            if item.money then
                local copper = ns.ParseMoney(text)
                typed = copper and copper / 10000
            else
                typed = tonumber((tostring(text or ""):match("%-?[%d%.]+")))
            end
            return ns.SetOption(name, typed)
        end
    end
    return false, "no setting called " .. tostring(name) .. "."
end

-- Moves a number setting one step up or down, staying inside its range.
function ns.StepOption(name, direction)
    for _, item in ipairs(ns.Options) do
        if item.name == name then
            local now = item.read(ns.settings[item.key])
            -- Money moves in 10 silver steps at 1g and under.
            local step = item.step
            if item.money and (now < 1 or (now == 1 and direction < 0)) then step = 0.1 end
            local typed = now + direction * step
            typed = math.max(item.low, math.min(item.high, typed))
            return ns.SetOption(name, typed)
        end
    end
    return false, "no setting called " .. tostring(name) .. "."
end

function ns.ResetOptions()
    for _, item in ipairs(ns.Options) do ns.settings[item.key] = ns.defaults[item.key] end
end

function ns.InitSettings()
    MagpieDB = MagpieDB or {}
    MagpieDB.settings = MagpieDB.settings or {}
    local settings = MagpieDB.settings
    -- How much history an item needs is built in, not a setting: the usual
    -- price is the median of the last 5 days, and an item needs a few
    -- snapshots before it is judged at all. Older builds let it be changed.
    settings.minHours = nil
    MagpieDB.settingsVersion = 3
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

-- A shorter form for narrow columns: "12g 34s", "34s 56c" or "56c".
function ns.ShortMoney(copper)
    copper = math.floor(tonumber(copper) or 0)
    local sign = copper < 0 and "-" or ""
    copper = math.abs(copper)
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    if gold > 0 then return ("%s%dg %02ds"):format(sign, gold, silver) end
    if silver > 0 then return ("%s%ds %02dc"):format(sign, silver, copper % 100) end
    return ("%s%dc"):format(sign, copper)
end

-- A clickable chat link, with the name when the client already knows it.
-- An item's name, or nil while the game has not loaded it yet. The game
-- only knows items it has seen this session, so an unknown one is asked for
-- once and the window redraws when the answer arrives.
local asked, redraw = {}, false
function ns.ItemName(itemID)
    if not (C_Item and C_Item.GetItemNameByID) then return nil end
    local ok, name = pcall(C_Item.GetItemNameByID, itemID)
    if ok and name and name ~= "" then return name end
    if not asked[itemID] and C_Item.RequestLoadItemDataByID then
        asked[itemID] = true
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
    return nil
end

-- Called when the game has loaded an item that was asked for.
function ns.ItemLoaded(itemID)
    if not asked[itemID] then return end
    asked[itemID] = nil
    if redraw then return end
    -- Many names arrive together after a scan: one redraw covers them.
    redraw = true
    local function draw()
        redraw = false
        if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    end
    if C_Timer and C_Timer.After then C_Timer.After(0.2, draw) else draw() end
end

function ns.ItemLabel(itemID)
    local name = ns.ItemName(itemID)
    if name then
        return ("|Hitem:%d|h[%s]|h"):format(itemID, name)
    end
    return ("|Hitem:%d|h[item %d]|h"):format(itemID, itemID)
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
pcall(frame.RegisterEvent, frame, "GET_ITEM_INFO_RECEIVED")
frame:SetScript("OnEvent", function(_, event, name)
    if event == "GET_ITEM_INFO_RECEIVED" then return ns.ItemLoaded(name) end
    if event ~= "ADDON_LOADED" or name ~= ADDON_NAME then return end
    ns.InitSettings()
    if ns.MinimapButton then ns.MinimapButton.Update() end
    local ok, problem = ns.Data.Load()
    if ok then
        ns.Print(("price data loaded: %d items, %s old. Type /magpie for commands."):format(
            ns.Data.Count(), ns.Data.AgeText()))
    else
        ns.Print("no price data yet (" .. tostring(problem) .. "). Type /magpie for commands.")
    end
end)
