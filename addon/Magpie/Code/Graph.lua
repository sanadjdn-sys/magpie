-- A small price history graph: one bar per day from the hourly price
-- file, with lines across for the prices that matter on the row being
-- looked at. It only draws; it reads nothing but the price file.

local _, ns = ...

local Graph = {}
ns.Graph = Graph

local WIDTH, HEIGHT = 250, 130
local PLOT = { left = 10, right = 10, top = 24, bottom = 34 }
local MAX_BARS = 14

local frame

-- Colours of the lines across: green the price on the row, blue-green the
-- going price now, amber the 5-day average.
Graph.colors = {
    price = { 0.25, 0.88, 0.25 },
    now = { 0.18, 0.72, 0.80 },
    average = { 1.00, 0.69, 0.25 },
}

local function build()
    frame = CreateFrame("Frame", nil, UIParent)
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetFrameStrata("TOOLTIP")
    local back = frame:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(0.07, 0.08, 0.10, 0.95)
    ns.Skin.Border(frame)
    frame.title = ns.Skin.Text(frame, 11, "muted")
    frame.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -6)
    frame.top = ns.Skin.Text(frame, 10, "muted")
    frame.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -7)
    frame.first = ns.Skin.Text(frame, 10, "muted")
    frame.first:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PLOT.left, 20)
    frame.last = ns.Skin.Text(frame, 10, "muted")
    frame.last:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PLOT.right, 20)
    frame.legend = ns.Skin.Text(frame, 10)
    frame.legend:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 8, 6)
    frame.bars, frame.lines = {}, {}
    for index = 1, MAX_BARS do
        local bar = frame:CreateTexture(nil, "ARTWORK")
        bar:SetColorTexture(0.30, 0.36, 0.44, 1)
        frame.bars[index] = bar
    end
    for _, key in ipairs({ "average", "now", "price" }) do
        local line = frame:CreateTexture(nil, "OVERLAY")
        local color = Graph.colors[key]
        line:SetColorTexture(color[1], color[2], color[3], 1)
        line:SetHeight(1)
        frame.lines[key] = line
    end
    frame:Hide()
end

-- Works out what to draw, without drawing it: bar heights and line heights
-- in pixels from the bottom of the plot, and the labels. Nil when the item
-- has no history.
function Graph.Layout(itemID, marks)
    local history = ns.Data.History(itemID)
    if not history then return nil end
    marks = marks or {}
    local values = {}
    local first = math.max(1, #history.values - MAX_BARS + 1)
    for index = first, #history.values do values[#values + 1] = history.values[index] end
    -- The plot spans from a little under the lowest price to a little over
    -- the highest, so day-to-day changes show instead of near-equal bars.
    local top, low = 0, math.huge
    local function take(value)
        if value and value > 0 then
            if value > top then top = value end
            if value < low then low = value end
        end
    end
    for index = 1, #values do take(values[index]) end
    for _, value in pairs(marks) do take(value) end
    if top <= 0 then return nil end
    local span = math.max(top - low, top * 0.1)
    local floor = math.max(0, low - span * 0.25)
    top = top + span * 0.1
    local height = HEIGHT - PLOT.top - PLOT.bottom
    local width = WIDTH - PLOT.left - PLOT.right
    local slot = width / #values
    local layout = { bars = {}, lines = {}, slot = slot, top = top, floor = floor,
        first = history.days[first], last = history.days[#history.days], count = #values }
    for index, value in ipairs(values) do
        layout.bars[index] = value and math.max(2, math.floor((value - floor) / (top - floor) * height + 0.5)) or 0
    end
    for key, value in pairs(marks) do
        if value and value > 0 then
            layout.lines[key] = math.floor((value - floor) / (top - floor) * height + 0.5)
        end
    end
    return layout
end

-- Shows the graph under `anchor` (usually the tooltip). `marks` holds the
-- prices to draw across: { price = n, now = n, average = n }.
function Graph.Show(anchor, itemID, marks)
    local layout = Graph.Layout(itemID, marks)
    if not layout then return Graph.Hide() end
    if not frame then build() end
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    frame.title:SetText(("Lowest price, %s to %s"):format(layout.first or "?", layout.last or "?"))
    frame.top:SetText(ns.ShortMoney(math.floor(layout.top)))
    frame.first:SetText("")
    frame.last:SetText(ns.ShortMoney(math.floor(layout.floor)))
    for index, bar in ipairs(frame.bars) do
        local height = layout.bars[index]
        if height and height > 0 then
            bar:ClearAllPoints()
            bar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT",
                PLOT.left + (index - 1) * layout.slot + 1, PLOT.bottom)
            bar:SetSize(math.max(2, layout.slot - 3), height)
            bar:Show()
        else
            bar:Hide()
        end
    end
    local legend = {}
    for _, key in ipairs({ "price", "now", "average" }) do
        local line, y = frame.lines[key], layout.lines[key]
        if y then
            line:ClearAllPoints()
            line:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PLOT.left, PLOT.bottom + y)
            line:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PLOT.right, PLOT.bottom + y)
            line:Show()
            local color = Graph.colors[key]
            legend[#legend + 1] = ("|cff%02x%02x%02x%s|r"):format(color[1] * 255, color[2] * 255,
                color[3] * 255, key == "price" and "Price" or key == "now" and "Now" or "5-day")
        else
            line:Hide()
        end
    end
    frame.legend:SetText(table.concat(legend, "   "))
    frame:Show()
    return true
end

function Graph.Hide()
    if frame then frame:Hide() end
    return false
end

function Graph.IsShown() return frame ~= nil and frame:IsShown() end
