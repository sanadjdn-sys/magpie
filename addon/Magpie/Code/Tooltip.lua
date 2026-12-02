-- Adds Magpie's value and sell speed to item tooltips. It only reads the
-- price file and adds lines of text.

local _, ns = ...

local Tooltip = {}
ns.Tooltip = Tooltip

-- The lines to add for an item, as { left, right } pairs. Empty when the
-- price file does not know the item.
function Tooltip.Lines(itemID)
    local record = itemID and ns.Data.Get(itemID)
    if not record or record.marketValue <= 0 then return {} end
    local lines = { { "Magpie value", ns.FormatMoney(record.marketValue) } }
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
