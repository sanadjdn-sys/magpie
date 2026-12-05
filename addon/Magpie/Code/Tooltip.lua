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
    if record.min and record.min > 0 then
        lines[#lines + 1] = { "Lowest listed", ns.FormatMoney(record.min) }
    end
    local sold = ns.Data.SoldPerDay(itemID)
    if sold then
        lines[#lines + 1] = { "Sells", ("%.1f a day"):format(sold) }
    end
    return lines
end

local function onItem(tooltip, data)
    if not (ns.settings and ns.settings.tooltipPrices) then return end
    if type(data) ~= "table" or not tooltip or not tooltip.AddDoubleLine then return end
    for _, line in ipairs(Tooltip.Lines(data.id)) do
        tooltip:AddDoubleLine(line[1], line[2], 0.4, 0.8, 1, 1, 1, 1)
    end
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
