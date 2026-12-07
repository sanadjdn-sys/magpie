-- Reads the price file written by the cloud collector (AppData.lua).
--
-- Each house carries one string of "id,marketValue,days,min,low,quantity,hours"
-- records separated by ";". It is parsed once, at load.

local _, ns = ...

local Data = {}
ns.Data = Data

local items = {}   -- [itemID] = { marketValue, days, min, low, quantity, hours }
local versions = {} -- ["itemID:bonus"] = "marketValue,days,min,low,quantity,hours", parsed when asked for
local sales = {}    -- [itemID] = units sold per day
local history, historyDays = {}, {} -- [itemID] = "v1,v2,...", parsed when asked for; day labels
local count = 0
local house, snapshot

-- Version 1 records have six fields. Version 2 adds a seventh, the number
-- of hourly snapshots the item was seen in.
local SUPPORTED = { [1] = true, [2] = true }

local function parse(encoded)
    local parsed, total = {}, 0
    for record in encoded:gmatch("[^;]+") do
        local id, value, days, min, low, quantity, hours =
            record:match("^(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),?(%d*)$")
        if id then
            days = tonumber(days)
            parsed[tonumber(id)] = {
                marketValue = tonumber(value),
                days = days,
                min = tonumber(min),
                low = tonumber(low),
                quantity = tonumber(quantity),
                -- Old files carry no hour count; a day seen is at least one hour.
                hours = tonumber(hours) or days,
            }
            total = total + 1
        end
    end
    return parsed, total
end

-- Gear versions are many, so each is kept as text until it is looked up.
local function parseVersions(encoded)
    local parsed = {}
    for key, rest in encoded:gmatch("(%d+:%d+),([^;]+)") do
        parsed[key] = rest
    end
    return parsed
end

local function parseSales(encoded)
    local parsed = {}
    for id, tenths in encoded:gmatch("(%d+),(%d+)") do
        parsed[tonumber(id)] = tonumber(tenths) / 10
    end
    return parsed
end

-- Picks the house to use: the configured one, or the only one, or the one
-- with the most items when several are present.
local function chooseHouse(houses, wanted)
    if wanted and houses[wanted] then return wanted end
    local best, bestCount
    for id, info in pairs(houses) do
        local size = tonumber(info.count) or 0
        if not best or size > bestCount or (size == bestCount and id < best) then
            best, bestCount = id, size
        end
    end
    return best
end

-- Returns true, or false and a short reason.
function Data.Load(appData)
    appData = appData or MagpieAppData
    items, count, house, snapshot = {}, 0, nil, nil
    versions, sales, history, historyDays = {}, {}, {}, {}
    if type(appData) ~= "table" or type(appData.houses) ~= "table" then
        return false, "price file missing"
    end
    if not SUPPORTED[appData.version] then
        return false, "price file version " .. tostring(appData.version) .. " not supported"
    end
    local chosen = chooseHouse(appData.houses, ns.settings and ns.settings.house)
    if not chosen then return false, "price file is empty" end
    local info = appData.houses[chosen]
    if type(info.items) ~= "string" then return false, "price file is malformed" end
    items, count = parse(info.items)
    if type(info.versions) == "string" then versions = parseVersions(info.versions) end
    if type(info.sales) == "string" then sales = parseSales(info.sales) end
    -- Daily prices for the graph, kept as text until an item is looked up.
    if type(info.history) == "string" and type(info.historyDays) == "string" then
        for day in info.historyDays:gmatch("[^,]+") do historyDays[#historyDays + 1] = day end
        for id, rest in info.history:gmatch("(%d+),([^;]*)") do history[tonumber(id)] = rest end
    end
    -- What the other current listings sit at, for items with several.
    if type(info.going) == "string" then
        for id, price in info.going:gmatch("(%d+),(%d+)") do
            local record = items[tonumber(id)]
            if record then record.going = tonumber(price) end
        end
    end
    house, snapshot = chosen, tonumber(info.snapshot)
    if count == 0 then return false, "price file has no items" end
    return true
end

-- The record for an item. With a version (the suffix of random-stat gear)
-- the price of that exact version is returned when the price file has it,
-- marked with exact = true.
function Data.Get(itemID, version)
    if version and version ~= 0 then
        local text = versions[itemID .. ":" .. version]
        if text then
            local value, days, min, low, quantity, hours =
                text:match("^(%d+),(%d+),(%d+),(%d+),(%d+),(%d+)$")
            if value then
                return {
                    marketValue = tonumber(value), days = tonumber(days), min = tonumber(min),
                    low = tonumber(low), quantity = tonumber(quantity), hours = tonumber(hours),
                    exact = true,
                }
            end
        end
    end
    return items[itemID]
end

-- An item's daily prices: { days = { "12-01", ... }, values = { n or false, ... } },
-- oldest first, or nil when the price file has no history for it.
function Data.History(itemID)
    local text = history[itemID]
    if not text or #historyDays == 0 then return nil end
    local values, index, known = {}, 0, 0
    for field in (text .. ","):gmatch("([^,]*),") do
        index = index + 1
        values[index] = tonumber(field) or false
        if values[index] then known = known + 1 end
    end
    for missing = index + 1, #historyDays do values[missing] = false end
    if known < 2 then return nil end
    return { days = historyDays, values = values }
end

-- Units sold per day, or nil while the collector has not measured it yet.
function Data.SoldPerDay(itemID)
    return sales[itemID]
end

function Data.HasSales()
    return next(sales) ~= nil
end

function Data.Count()
    return count
end

function Data.House()
    return house
end

function Data.Houses(appData)
    appData = appData or MagpieAppData
    local list = {}
    if type(appData) == "table" and type(appData.houses) == "table" then
        for id in pairs(appData.houses) do list[#list + 1] = id end
        table.sort(list)
    end
    return list
end

function Data.All()
    return items
end

-- Seconds since the snapshot the prices came from, or nil when unknown.
function Data.Age()
    if not snapshot or snapshot == 0 then return nil end
    return (time() - snapshot)
end

function Data.AgeText()
    local age = Data.Age()
    if not age then return "unknown age" end
    if age < 3600 then return ("%d min"):format(math.max(0, math.floor(age / 60))) end
    if age < 172800 then return ("%.1f h"):format(age / 3600) end
    return ("%d days"):format(math.floor(age / 86400))
end

function Data.IsStale()
    local age = Data.Age()
    local limit = (ns.settings and ns.settings.maxDataAgeHours or 6) * 3600
    return age == nil or age > limit
end
