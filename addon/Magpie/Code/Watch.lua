-- The watch list: items the player wants flagged below a price they chose,
-- whatever the usual price is. It only stores numbers.

local _, ns = ...

local Watch = {}
ns.Watch = Watch

local function list()
    MagpieDB = MagpieDB or {}
    MagpieDB.watch = MagpieDB.watch or {}
    return MagpieDB.watch
end

-- The player's target price for an item in copper, or nil.
function Watch.Target(itemID)
    return list()[itemID]
end

function Watch.Set(itemID, copper)
    list()[itemID] = copper
end

function Watch.Remove(itemID)
    local had = list()[itemID] ~= nil
    list()[itemID] = nil
    return had
end

function Watch.Clear()
    MagpieDB.watch = {}
end

-- { itemID, target } pairs, lowest item id first.
function Watch.All()
    local all = {}
    for itemID, target in pairs(list()) do all[#all + 1] = { itemID = itemID, target = target } end
    table.sort(all, function(a, b) return a.itemID < b.itemID end)
    return all
end

function Watch.Count()
    return #Watch.All()
end
