-- Market risk flags: reasons a cheap price may not turn into a profit.
--
-- Thin: few sell a day, so a flip can sit for days.
-- Swings: the daily low has moved a lot over the last two weeks.
-- One seller: one player holds most of what is listed, and can move the
-- price at will. Only known once a row is checked, from the live listings.
--
-- This file only reads the price file and what a check already fetched.

local _, ns = ...

local Risk = {}
ns.Risk = Risk

Risk.THIN_SALES = 2       -- under this many sold a day is a thin market
Risk.SWING_RATIO = 2      -- highest daily low at least this many times the lowest
Risk.SWING_SPREAD = 0.35  -- or daily lows this spread out (standard deviation / mean)
Risk.ONE_SELLER = 0.6     -- one seller holding at least this share of the stock

-- How much the item's daily lows moved: highest / lowest and the spread.
function Risk.Swing(itemID)
    local history = ns.Data.History(itemID)
    if not history then return nil end
    local values, sum = {}, 0
    for _, value in ipairs(history.values) do
        if value and value > 0 then
            values[#values + 1] = value
            sum = sum + value
        end
    end
    if #values < 4 then return nil end
    local mean, low, high, squares = sum / #values, math.huge, 0, 0
    for _, value in ipairs(values) do
        low, high = math.min(low, value), math.max(high, value)
        squares = squares + (value - mean) ^ 2
    end
    return high / low, math.sqrt(squares / #values) / mean, low, high
end

-- The flags for one item: a list of { key, word, text }. `deal` may carry
-- `sold` and the `topShare` a check measured.
function Risk.Flags(itemID, deal)
    local flags = {}
    local sold = deal and deal.sold
    if sold == nil then sold = ns.Data.SoldPerDay(itemID) end
    local least = ns.settings and ns.settings.minSalesPerDay
    if sold and least and sold < least then
        flags[#flags + 1] = { key = "slow", word = "slow seller",
            text = ("Slow seller: about %.1f sell a day, under your %s a day setting. It may sit for days."):format(
                sold, tostring(least)) }
    elseif sold and sold < Risk.THIN_SALES then
        flags[#flags + 1] = { key = "thin", word = "thin",
            text = ("Thin market: about %.1f sell a day, so it may take a while to sell."):format(sold) }
    end
    local ratio, spread, low, high = Risk.Swing(itemID)
    if ratio and (ratio >= Risk.SWING_RATIO or spread >= Risk.SWING_SPREAD) then
        flags[#flags + 1] = { key = "swings", word = "swings",
            text = ("Price swings: the daily low ran from %s to %s over the last two weeks."):format(
                ns.FormatMoney(low), ns.FormatMoney(high)) }
    end
    local share = deal and deal.topShare
    if share and share >= Risk.ONE_SELLER then
        flags[#flags + 1] = { key = "seller", word = "1 seller",
            text = ("One seller has %d%% of what is listed and can set the price."):format(
                math.floor(share * 100 + 0.5)) }
    end
    return flags
end

-- A short amber tag for a name cell, such as " thin, swings", or "".
function Risk.Tag(flags)
    if #flags == 0 then return "" end
    local words = {}
    for _, flag in ipairs(flags) do words[#words + 1] = flag.word end
    return " |cffffa040" .. table.concat(words, ", ") .. "|r"
end

-- The largest share of the listed units held by one seller, from live
-- search rows. Rows with several owners, or the player's own, are counted
-- in the total but for nobody.
function Risk.TopShare(rows)
    local held, total = {}, 0
    for _, row in ipairs(rows) do
        local units = row.quantity or 1
        total = total + units
        local owners = row.owners
        if not row.containsOwnerItem and type(owners) == "table" and #owners == 1
            and (row.totalNumberOfOwners or 1) == 1 then
            held[owners[1]] = (held[owners[1]] or 0) + units
        end
    end
    if total < 2 then return nil end
    local top = 0
    for _, units in pairs(held) do top = math.max(top, units) end
    return top / total
end
