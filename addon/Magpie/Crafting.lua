-- Crafting flips: recipes whose materials cost less on the auction house
-- than the thing they make sells for.
--
-- This file only does arithmetic on the price file and the recipe list. It
-- never crafts, buys or looks anything up in the game.

local _, ns = ...

local Crafting = {}
ns.Crafting = Crafting

local MARGIN = 0.2 -- profit must be at least this share of the materials' cost
local parsed = {}  -- [professionID] = list of recipes, read when first needed

local function tracked()
    MagpieDB = MagpieDB or {}
    MagpieDB.professions = MagpieDB.professions or {}
    return MagpieDB.professions
end

-- The professions in the recipe list: { id, name, count }.
function Crafting.Professions()
    local data = MagpieRecipes
    if type(data) ~= "table" or data.version ~= 1 or type(data.professions) ~= "table" then
        return {}
    end
    return data.professions
end

function Crafting.IsTracked(professionID)
    return tracked()[professionID] == true
end

function Crafting.SetTracked(professionID, on)
    tracked()[professionID] = on and true or nil
end

function Crafting.TrackedCount()
    local count = 0
    for _, profession in ipairs(Crafting.Professions()) do
        if Crafting.IsTracked(profession.id) then count = count + 1 end
    end
    return count
end

-- Finds a profession by id or by the start of its name.
function Crafting.Find(text)
    text = tostring(text or ""):lower()
    if text == "" then return nil end
    for _, profession in ipairs(Crafting.Professions()) do
        if tostring(profession.id) == text or profession.name:lower():sub(1, #text) == text then
            return profession
        end
    end
    return nil
end

local function recipesOf(profession)
    if parsed[profession.id] then return parsed[profession.id] end
    local recipes = {}
    for record in tostring(profession.recipes or ""):gmatch("[^;]+") do
        local id, item, amount, rest = record:match("^(%d+),(%d+),([%d%.]+),(.+)$")
        if id then
            local reagents = {}
            for reagent, count in rest:gmatch("(%d+):(%d+)") do
                reagents[#reagents + 1] = { itemID = tonumber(reagent), count = tonumber(count) }
            end
            recipes[#recipes + 1] = {
                recipe = tonumber(id), itemID = tonumber(item), amount = tonumber(amount),
                reagents = reagents, profession = profession.name,
            }
        end
    end
    parsed[profession.id] = recipes
    return recipes
end

-- Judges one recipe. Materials are priced at what the cheapest stock is
-- listed for right now. A material the auction house has never listed is
-- left out of the cost and counted in `extras`: it usually comes from a
-- vendor. Returns a craft table, or nil and a short reason.
function Crafting.Evaluate(recipe, settings)
    settings = settings or ns.settings
    local made = ns.Data.Get(recipe.itemID)
    if not made or made.marketValue <= 0 then return nil, "no price history" end
    if made.hours < settings.minHours then return nil, "not enough history" end
    local sold = ns.Data.SoldPerDay(recipe.itemID)
    if sold == nil and ns.Data.HasSales() then sold = 0 end
    if sold and sold < settings.minSalesPerDay then return nil, "sells too slowly" end

    local cost, extras, priced = 0, 0, {}
    for _, reagent in ipairs(recipe.reagents) do
        local record = ns.Data.Get(reagent.itemID)
        if not record then
            extras = extras + 1
        else
            local price = record.low and record.low > 0 and record.low or record.min
            if not price or price <= 0 then return nil, "materials not listed" end
            cost = cost + price * reagent.count
            priced[#priced + 1] = { itemID = reagent.itemID, count = reagent.count, price = price }
        end
    end
    if #priced == 0 then return nil, "materials not on the auction house" end

    local income = math.floor(ns.Deals.NetSale(made.marketValue, settings) * recipe.amount)
    local profit = income - cost
    if profit <= 0 or profit < cost * MARGIN then return nil, "not enough profit" end
    return {
        itemID = recipe.itemID, recipe = recipe.recipe, profession = recipe.profession,
        amount = recipe.amount, cost = cost, income = income, profit = profit,
        sold = sold, extras = extras, reagents = priced,
        -- With a sell speed, rank by what a day of sales could earn.
        score = profit * math.max(1, math.min(sold or 1, 50)),
    }
end

-- Every profitable recipe of the professions the player picked, best first.
function Crafting.List(settings)
    local found = {}
    for _, profession in ipairs(Crafting.Professions()) do
        if Crafting.IsTracked(profession.id) then
            for _, recipe in ipairs(recipesOf(profession)) do
                local craft = Crafting.Evaluate(recipe, settings)
                if craft then found[#found + 1] = craft end
            end
        end
    end
    table.sort(found, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.recipe < b.recipe
    end)
    return found
end

function Crafting.RowText(craft)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(craft.itemID)
    local text = ("%s  materials %s, sells for %s, profit %s"):format(
        name or ("item " .. craft.itemID), ns.FormatMoney(craft.cost),
        ns.FormatMoney(craft.income), ns.FormatMoney(craft.profit))
    if craft.amount ~= 1 then text = text .. (" (makes %s)"):format(tostring(craft.amount)) end
    if craft.sold then text = text .. (", sells %.1f a day"):format(craft.sold) end
    if craft.extras > 0 then
        text = text .. (", plus %d material%s not on the auction house"):format(
            craft.extras, craft.extras == 1 and "" or "s")
    end
    return text .. " [" .. craft.profession .. "]"
end

-- "2x [Linen Cloth] at 10s 00c" for each priced material.
function Crafting.MaterialsText(craft)
    local parts = {}
    for _, reagent in ipairs(craft.reagents) do
        parts[#parts + 1] = ("%dx %s at %s"):format(
            reagent.count, ns.ItemLabel(reagent.itemID), ns.FormatMoney(reagent.price))
    end
    return table.concat(parts, ", ")
end

function Crafting.ButtonLabel()
    return "Shop materials"
end

-- From a click: puts this recipe's materials on a shopping list and shows
-- it. Buying them is then one Check and one Buy click per material.
function Crafting.Shop(craft)
    local items = {}
    for _, reagent in ipairs(craft.reagents) do
        items[#items + 1] = { itemID = reagent.itemID, want = reagent.count }
    end
    ns.Shop.Replace("Crafting", items)
    return true
end

-- The settings menu lists one on/off row per profession.
if ns.Settings and ns.Settings.sections then
    ns.Settings.sections[#ns.Settings.sections + 1] = {
        title = "Crafting flips: professions to track",
        count = function() return #Crafting.Professions() end,
        rows = function(toggleRow)
            for _, profession in ipairs(Crafting.Professions()) do
                toggleRow(profession.name,
                    function() return Crafting.IsTracked(profession.id) end,
                    function()
                        Crafting.SetTracked(profession.id, not Crafting.IsTracked(profession.id))
                        if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
                    end)
            end
        end,
    }
end
