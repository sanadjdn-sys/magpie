-- Adds Magpie's value, what you paid and sell speed to item tooltips. It
-- only reads the price file and Magpie's purchase record, and adds text.

local _, ns = ...

local Tooltip = {}
ns.Tooltip = Tooltip

-- What the player paid, from Magpie's record of purchases.
local function paidLine(itemID)
    local paid = ns.Ledger and ns.Ledger.Paid(itemID)
    if not paid then return nil end
    if paid.unsold > 0 then
        return { "You paid", ("%s each (%d unsold)"):format(ns.FormatMoney(paid.each), paid.unsold) }
    end
    return { "Last bought for", ns.FormatMoney(paid.each) .. " each" }
end

-- The lines to add for an item, as { left, right } pairs. Empty when
-- neither the price file nor the purchase record knows the item.
function Tooltip.Lines(itemID)
    local record = itemID and ns.Data.Get(itemID)
    local paid = itemID and paidLine(itemID)
    if not record or record.marketValue <= 0 then return paid and { paid } or {} end
    local lines = { { "Magpie value", ns.FormatMoney(record.marketValue) } }
    if paid then lines[#lines + 1] = paid end
    local lowest, _, source = ns.Data.Lowest(itemID)
    if lowest then
        lines[#lines + 1] = { source == "scan" and "Lowest listed (your scan)" or "Lowest listed",
            ns.FormatMoney(lowest) }
    end
    local sold = ns.Data.SoldPerDay(itemID)
    if sold then
        lines[#lines + 1] = { "Sells", ("%.1f a day"):format(sold) }
    end
    -- Only where the price file found a clear daily pattern.
    local hours = ns.Data.TimeOfDay(itemID)
    if hours then
        lines[#lines + 1] = { "Cheapest around", ("%02d:00 (%+d%%)"):format(hours.cheap, hours.cheapPct) }
        lines[#lines + 1] = { "Dearest around", ("%02d:00 (%+d%%)"):format(hours.dear, hours.dearPct) }
    end
    return lines
end

local function onItem(tooltip, data)
    if not ns.settings then return end
    if type(data) ~= "table" or not tooltip or not tooltip.AddDoubleLine then return end
    if ns.settings.tooltipPrices then
        for _, line in ipairs(Tooltip.Lines(data.id)) do
            tooltip:AddDoubleLine(line[1], line[2], 0.4, 0.8, 1, 1, 1, 1)
        end
    end
    -- The price graph under the game's own item tooltip.
    if ns.Graph and tooltip == rawget(_G, "GameTooltip") then
        local record = ns.settings.tooltipGraph and data.id and ns.Data.Get(data.id)
        if record then
            ns.Graph.Show(tooltip, data.id, { now = record.going, average = record.marketValue })
        else
            ns.Graph.Hide()
        end
    end
end

-- The graph goes when the tooltip does.
local tip = rawget(_G, "GameTooltip")
if tip and tip.HookScript then
    pcall(tip.HookScript, tip, "OnHide", function() if ns.Graph then ns.Graph.Hide() end end)
end

-- The tooltip hook this client is built on. Older clients lack it, and
-- then tooltips are simply left alone.
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
    and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Item, function(tooltip, data)
        pcall(onItem, tooltip, data)
    end)
    Tooltip.hooked = true
end
