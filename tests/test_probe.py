"""Runs the probe addon against a fake WoW client in Lua 5.1.

Needs `pip install lupa`. Run with: python3 tests/test_probe.py
"""
import pathlib
import sys

from lupa import lua51

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = (ROOT / "addon" / "MagpieProbe" / "MagpieProbe.lua").read_text()

HARNESS = r"""
local clock = 0
local handler
local registered = {}
local printed = {}
local KNOWN = {
    ADDON_LOADED = true, AUCTION_HOUSE_SHOW = true, AUCTION_HOUSE_CLOSED = true,
    AUCTION_HOUSE_BROWSE_RESULTS_UPDATED = true, AUCTION_HOUSE_BROWSE_RESULTS_ADDED = true,
    ITEM_SEARCH_RESULTS_UPDATED = true, COMMODITY_SEARCH_RESULTS_UPDATED = true,
    REPLICATE_ITEM_LIST_UPDATE = true, AUCTION_HOUSE_THROTTLED_SYSTEM_READY = true,
}

function GetTime() return clock end
function time() return 1796240000 + clock end
function GetBuildInfo() return "1.60.1", "70399", "Nov 1 2026", 16001 end
function GetLocale() return "enGB" end
function GetRealmName() return "Test" end
function UnitFactionGroup() return "Horde" end
function print(msg) printed[#printed + 1] = tostring(msg) end
SlashCmdList = {}
Enum = { AuctionHouseSortOrder = { Price = 0, Name = 1 } }
C_Item = { GetItemInfo = function() end }

function CreateFrame()
    local f = {}
    function f:RegisterEvent(name)
        if not KNOWN[name] then error("unknown event " .. name) end
        registered[name] = true
    end
    function f:SetScript(_, fn) handler = fn end
    return f
end

local browse = {}
local pagesLeft = 0
local function addPage(n)
    for i = 1, n do
        browse[#browse + 1] = {
            itemKey = { itemID = 1000 + #browse, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
            minPrice = 100 * (#browse + 1), totalQuantity = 3, owners = { "Somebody" },
        }
    end
end

sent = {}
C_AuctionHouse = {
    IsThrottledMessageSystemReady = function() return true end,
    SendBrowseQuery = function(q) sent[#sent + 1] = "browse"; browse = {}; pagesLeft = 2 end,
    GetBrowseResults = function() return browse end,
    HasFullBrowseResults = function() return pagesLeft == 0 end,
    RequestMoreBrowseResults = function() sent[#sent + 1] = "more" end,
    SendSearchQuery = function(key) sent[#sent + 1] = "search" end,
    GetNumItemSearchResults = function() return 4 end,
    GetItemSearchResultInfo = function() return { buyoutAmount = 500, quantity = 1, auctionID = 77, owners = { "Somebody" } } end,
    HasFullItemSearchResults = function() return true end,
    -- ReplicateItems deliberately missing to exercise the "missing" path.
}

function fire(event, ...) clock = clock + 0.5; handler(nil, event, ...) end
function deliverPage(event)
    pagesLeft = pagesLeft - 1
    addPage(500)
    fire(event)
end
function slash(text) SlashCmdList["MAGPIEPROBE"](text) end
function getPrinted() return table.concat(printed, "\n") end
function isRegistered(name) return registered[name] == true end
"""


def main():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    chunk = lua.eval("function(src) return loadstring(src, 'MagpieProbe.lua') end")(SOURCE)
    assert chunk is not None, "addon failed to compile"
    chunk("MagpieProbe")
    g = lua.globals()

    # First load: no saved data.
    g.fire("ADDON_LOADED", "SomeOtherAddon")
    assert g.MagpieProbeDB is None
    g.fire("ADDON_LOADED", "MagpieProbe")
    db = g.MagpieProbeDB
    assert db.loads == 1 and db.savedDataWasLoaded is False
    assert db.environment.toc == 16001
    assert db.environment.auctionApi.SendBrowseQuery == "function"
    assert db.events.AUCTION_HOUSE_SHOW == "registered"
    assert db.events.AUCTION_ITEM_LIST_UPDATE == "unknown"
    assert g.isRegistered("REPLICATE_ITEM_LIST_UPDATE")

    # Commands refuse to run with the auction house closed.
    g.slash("browse")
    assert len(g.sent) == 0

    # Browse: two pages, then complete.
    g.fire("AUCTION_HOUSE_SHOW")
    g.slash("browse")
    assert list(g.sent.values()) == ["browse"]
    g.deliverPage("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert list(g.sent.values()) == ["browse", "more"]
    g.deliverPage("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    entries = list(db.log.values())
    done = [e for e in entries if e.k == "browse_done"]
    assert len(done) == 1 and done[0].total == 1000 and done[0].pages == 2
    assert done[0].reason == "complete"
    assert done[0].sample[1].minPrice == 100
    assert done[0].sample[1].owners is None, "player names must not be saved"

    # Search on the first browse result.
    g.slash("search")
    g.fire("ITEM_SEARCH_RESULTS_UPDATED")
    result = [e for e in db.log.values() if e.k == "search_result"][0]
    assert result.count == 4 and result.first.buyoutAmount == 500
    assert result.first.owners is None

    # Replicate is missing in this fake client: reported, not an error.
    g.slash("replicate")
    failed = [e for e in db.log.values() if e.k == "replicate_send_failed"]
    assert len(failed) == 1 and failed[0].err == "missing"

    g.slash("status")
    g.slash("")
    g.fire("AUCTION_HOUSE_CLOSED")

    # Second load with saved data present.
    g.fire("ADDON_LOADED", "MagpieProbe")
    assert db.loads == 2 and db.savedDataWasLoaded is True
    assert "saved data loaded correctly" in g.getPrinted()

    g.slash("clear")
    assert len(db.log) == 0
    print("probe addon: all checks passed")


if __name__ == "__main__":
    sys.exit(main())
