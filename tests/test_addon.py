"""Runs the Magpie addon's logic against a fake WoW client in Lua 5.1.

Needs `pip install lupa`. Run with: python3 tests/test_addon.py
"""
import pathlib

from lupa import lua51

ROOT = pathlib.Path(__file__).resolve().parent.parent
ADDON = ROOT / "addon" / "Magpie"

HARNESS = r"""
printed = {}
clock = 1796240000
function time() return clock end
function GetTime() return clock end
function print(msg) printed[#printed + 1] = tostring(msg) end
SlashCmdList = {}
money = 100000000
function GetMoney() return money end
Enum = { AuctionHouseSortOrder = { Buyout = 4 } }
C_Timer = { After = function(_, fn) if runTimers then fn() end end }
function hooksecurefunc(owner, name, after)
    if type(owner) == "string" then owner, name, after = _G, owner, name end
    local original = owner[name]
    owner[name] = function(...)
        local a, b, c = original(...)
        after(...)
        return a, b, c
    end
end
C_Item = {
    GetItemNameByID = function(id) if id == 2589 then return "Linen Cloth" end end,
    GetItemInfo = function(id) if id == 7000 then return "x", nil, 1, 1, 1, "", "", 1, "", 1, 900 end end,
}
UIParent = {}

-- Frames accept any method call. Scripts and shown state are remembered.
frames = {}
local frameMeta = { __index = function(self, key)
    return function() end
end }
function CreateFrame(kind, name, parent, template)
    if template == "MissingTemplate" then error("no such template") end
    local f = { events = {}, scripts = {}, shown = true, kind = kind }
    function f:RegisterEvent(event) self.events[event] = true end
    function f:SetScript(what, fn) self.scripts[what] = fn end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetText(text) self.label = text end
    function f:CreateFontString() return CreateFrame("FontString") end
    function f:CreateTexture() return CreateFrame("Texture") end
    frames[#frames + 1] = f
    return setmetatable(f, frameMeta)
end
function fire(event, ...)
    for _, f in ipairs(frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end
function slash(text) SlashCmdList["MAGPIE"](text) end
function output() local text = table.concat(printed, "\n"); printed = {}; return text end

-- A fake auction house. `browse` is the full result list, served 2 per page.
ah = { browse = {}, served = 0, calls = {}, items = {}, commodities = {} }
local function note(name, ...) ah.calls[#ah.calls + 1] = { name = name, args = { ... } } end
C_AuctionHouse = {
    SendBrowseQuery = function(q) note("SendBrowseQuery", q); ah.served = 0 end,
    RequestMoreBrowseResults = function() note("RequestMoreBrowseResults") end,
    HasFullBrowseResults = function() return ah.served >= #ah.browse end,
    GetBrowseResults = function()
        local out = {}
        for i = 1, ah.served do out[i] = ah.browse[i] end
        return out
    end,
    SendSearchQuery = function(key, sorts, separate) note("SendSearchQuery", key, sorts) end,
    GetNumItemSearchResults = function(key) return #(ah.items[key.itemID] or {}) end,
    GetItemSearchResultInfo = function(key, i) return ah.items[key.itemID][i] end,
    GetNumCommoditySearchResults = function(id) return #(ah.commodities[id] or {}) end,
    GetCommoditySearchResultInfo = function(id, i) return ah.commodities[id][i] end,
    GetItemCommodityStatus = function(id) return (not gearOnly and (id == 2447 or id == 7000)) and 2 or 1 end,
    PlaceBid = function(id, amount) note("PlaceBid", id, amount) end,
    StartCommoditiesPurchase = function(id, n) note("StartCommoditiesPurchase", id, n) end,
    ConfirmCommoditiesPurchase = function(id, n) note("ConfirmCommoditiesPurchase", id, n) end,
    CancelCommoditiesPurchase = function() note("CancelCommoditiesPurchase") end,
}
-- Fake bags: bags[bag][slot] = { itemID, stackCount, isBound, hyperlink }.
bags = { [0] = {} }
C_Container = {
    GetContainerNumSlots = function(bag) return bags[bag] and 4 or 0 end,
    GetContainerItemInfo = function(bag, slot) return bags[bag] and bags[bag][slot] end,
}
ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return "bag" .. bag .. "slot" .. slot end }
copperOK = true
C_AuctionHouse.SupportsCopperValues = function() return copperOK end
C_AuctionHouse.PostItem = function(...) note("PostItem", ...) end
C_AuctionHouse.PostCommodity = function(...) note("PostCommodity", ...); return true end
C_AuctionHouse.ConfirmPostCommodity = function(...) note("ConfirmPostCommodity", ...) end
C_AuctionHouse.ConfirmPostItem = function(...) note("ConfirmPostItem", ...) end
ah.owned = {}
C_AuctionHouse.QueryOwnedAuctions = function(sorts) note("QueryOwnedAuctions", sorts) end
C_AuctionHouse.GetNumOwnedAuctions = function() return #ah.owned end
C_AuctionHouse.GetOwnedAuctionInfo = function(i) return ah.owned[i] end
C_AuctionHouse.CancelAuction = function(id) note("CancelAuction", id) end
function page(event)
    ah.served = math.min(#ah.browse, ah.served + 2)
    fire(event or "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
end
function calls(name)
    local out = {}
    for _, c in ipairs(ah.calls) do if c.name == name then out[#out + 1] = c end end
    return out
end
-- A fake mailbox: inbox[i] = { kind, name, bid, deposit, cut, count }.
inbox = {}
function GetInboxInvoiceInfo(i)
    local m = inbox[i]
    if m then return m.kind, m.name, "Buyer", m.bid, m.bid, m.deposit, m.cut, 0, 0, m.count end
end
function GetInboxHeaderInfo(i)
    local m = inbox[i]
    if m then return nil, nil, "Auction House", "Auction successful: " .. m.name, m.bid + m.deposit - m.cut, 0, 30 end
end
function TakeInboxMoney(i) end
function AutoLootMailItem(i) end
ns = {}
"""

# id,marketValue,days,min,low,quantity,hours
ITEMS = ";".join([
    "2589,100000,14,40000,45000,50,300",   # 60% off, 14 days: a deal
    "774,100000,1,10000,12000,5,11",       # cheap but only 11 hours of history
    "1210,100000,14,90000,95000,8,300",    # not cheap enough
    "2447,2000,14,500,600,900,300",        # cheap, but profit under 1g
    "4306,10000000,14,1000000,1100000,2,300",  # over the 50g spend cap
    "818,200000,7,60000,70000,3,150",      # deal with a full 5 days of history
    "5000,50000,14,0,0,0,300",             # not listed right now
    "6000,100000,2,30000,35000,4,12",      # exactly 12 hours: allowed
])


def load_addon(lua, toc_files):
    loader = lua.eval("function(src, name) return loadstring(src, name) end")
    ns = lua.globals().ns
    for name in toc_files:
        chunk = loader((ADDON / name).read_text(), name.rsplit("/", 1)[-1])
        assert chunk is not None, f"{name} failed to compile"
        chunk("Magpie", ns)
        if name.endswith("Core.lua") and not KEEP_DEFAULTS:
            # These tests were written for 12 snapshots of history.
            ns.defaults.minHours = 12
            # ... and for random-stat gear being listed.
            ns.defaults.skipRandomStats = False
    return ns


KEEP_DEFAULTS = False


def test_sync():
    """Cloud-folder sync ships in the zip, is fetched and called by the updater,
    and copies Magpie.lua whole, newest wins, never while the game runs."""
    import os, shutil, subprocess, sys, tempfile, time
    ROOT_DIR = str(ROOT)
    sys.path.insert(0, os.path.join(ROOT_DIR, "tools"))
    import package
    names = [name for name, _ in package.files()]
    assert "Magpie/Code/Sync.ps1" in names and "Magpie/Set up sync.bat" in names
    addon = os.path.join(ROOT_DIR, "addon", "Magpie")
    updater = open(os.path.join(addon, "Update prices.bat"), newline="").read()
    assert "*.lua *.vbs *.ps1" in updater and "Code\\Sync.ps1" in updater
    assert updater.index("Sync.ps1\" -AddonDir") < updater.index("rem --- Price file")
    for name in ("Set up sync.bat", "Update prices.bat"):
        text = open(os.path.join(addon, name), newline="").read()
        assert text.count("\r\n") == text.count("\n"), name + " needs CRLF"
    pwsh = shutil.which("pwsh")
    if not pwsh:
        print("  (pwsh not installed: Sync.ps1 run skipped)")
        return
    script = os.path.join(addon, "Code", "Sync.ps1")
    with tempfile.TemporaryDirectory() as root:
        def pc(name, text, age=0):
            folder = os.path.join(root, name, "game", "Interface", "AddOns", "Magpie")
            saved = os.path.join(root, name, "game", "WTF", "Account", "ACC", "SavedVariables")
            os.makedirs(folder), os.makedirs(saved)
            with open(os.path.join(folder, "Sync folder.txt"), "w") as f:
                f.write(os.path.join(root, "cloud") + "\n")
            path = os.path.join(saved, "Magpie.lua")
            with open(path, "w") as f:
                f.write(text)
            os.utime(path, (time.time() - age, time.time() - age))
            return folder, path
        os.makedirs(os.path.join(root, "cloud"))
        one, one_file = pc("one", "one", age=120)
        two, two_file = pc("two", "two", age=60)
        run = lambda folder, *extra: subprocess.run(
            [pwsh, "-NoProfile", "-File", script, "-AddonDir", folder, *extra],
            check=True, capture_output=True, text=True).stdout
        run(one, "-PreferCloud")
        run(two, "-PreferCloud")  # first setup on a second PC: the cloud copy wins
        assert open(two_file).read() == "one" and open(two_file + ".before-sync").read() == "two"
        with open(two_file, "w") as f:
            f.write("two played")
        run(two)
        run(one)
        assert open(one_file).read() == "two played"
        assert run(one) == ""  # nothing to do once equal


def test_defaults(files):
    """The shipped history setting, and the one-time move of an old saved 12."""
    global KEEP_DEFAULTS
    KEEP_DEFAULTS = True
    try:
        for saved, version, expected in ((None, None, 6), (12, None, 6), (12, 2, 6), (20, None, 6)):
            lua = lua51.LuaRuntime(unpack_returned_tuples=True)
            lua.execute(HARNESS)
            g = lua.globals()
            if saved:
                lua.execute(f"MagpieDB = {{ settings = {{ minHours = {saved} }}, settingsVersion = {version or 'nil'} }}")
            load_addon(lua, files)
            g.fire("ADDON_LOADED", "Magpie")
            assert g.MagpieDB.settings.minHours == expected, (saved, version, g.MagpieDB.settings.minHours)
            assert g.MagpieDB.settingsVersion == 3
            assert g.MagpieDB.settings.skipRandomStats is True and g.MagpieDB.settings.skipJunk is True
    finally:
        KEEP_DEFAULTS = False


def toc_files():
    # The live addon's file list. The game reads it with backslashes.
    lines = (ADDON / "Code" / "Magpie.toc").read_text().splitlines()
    return [line.strip().replace("\\", "/") for line in lines if line.strip() and not line.startswith("#")]


def test_scan_and_buy(files):
    """Scanner, deals window and click-to-buy against the fake auction house."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    g.output()
    count = lambda name: len(list(g.calls(name).values()))

    g.slash("scan")
    assert "open the auction house first" in g.output()
    assert count("SendBrowseQuery") == 0

    g.fire("AUCTION_HOUSE_SHOW")
    assert ns.UI.IsShown(), "the window opens with the auction house"
    assert "Press Scan" in ns.UI.StatusLine()
    assert count("SendBrowseQuery") == 0, "opening the auction house never scans by itself"

    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 40000, totalQuantity = 3 },
        { itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 0 }, minPrice = 60000, totalQuantity = 1 },
        { itemKey = { itemID = 1210, itemLevel = 1, itemSuffix = 0 }, minPrice = 90000, totalQuantity = 9 },
        { itemKey = { itemID = 7000, itemLevel = 1, itemSuffix = 0 }, minPrice = 100, totalQuantity = 18 },
        { itemKey = { itemID = 2589, itemLevel = 5, itemSuffix = 0 }, minPrice = 39000, totalQuantity = 1 },
    }""")
    g.slash("scan")
    assert "scanning" in g.output() and ns.Scanner.IsScanning()
    g.slash("scan")
    assert "already running" in g.output()
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert "Scanning, page 1" in ns.UI.StatusLine()
    g.page()
    g.page()
    assert not ns.Scanner.IsScanning()
    assert count("SendBrowseQuery") == 1 and count("RequestMoreBrowseResults") == 2
    assert "scan finished: 5 items" in g.output()
    deals = ns.Scanner.Deals()
    assert [(d.itemID, d.kind) for d in deals.values()] == [
        (818, "market"), (2589, "market"), (2589, "market"), (7000, "vendor")]
    assert deals[2].unitPrice == 39000 and deals[2].variants == 2 and deals[1].variants == 1
    assert "several versions" in ns.UI.RowText(deals[2])
    assert "sell to a vendor" in ns.UI.RowText(deals[4])
    assert "4 deals from 5 items" in ns.UI.StatusLine()
    assert ns.UI.ButtonLabel(deals[1]) == "Check"
    assert count("SendSearchQuery") == 0 and count("PlaceBid") == 0, "a scan looks nothing up and buys nothing"

    # Buying before checking is refused.
    first, cloth, vendor = deals[1], deals[2], deals[4]
    assert ns.Buy.Purchase(cloth)[0] is False

    # A deal whose cheap listing has gone is dropped at the check.
    lua.execute("ah.items[818] = { { auctionID = 11, buyoutAmount = 250000, quantity = 1 } }")
    assert ns.UI.Click(first) is True and first.stage == "checking"
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", first.itemKey)
    assert first.stage == "failed" and "not cheap enough" in first.note
    assert ns.Buy.Active() is None
    # The next scans leave a turned-down deal out while its listings stay the same.
    ids = lambda: [d.itemID for d in ns.Scanner.Evaluate(g.ah.browse)[0].values()]
    assert 818 not in ids() and ns.Scanner.Checked() == 1
    lua.execute("ah.browse[2].totalQuantity = 4")
    assert 818 not in ids(), "more listed at the same price changes nothing"
    lua.execute("ah.browse[2].minPrice = 59000")
    assert 818 not in ids(), "a copper or two cheaper is not worth showing again (Zach)"
    lua.execute("ah.browse[2].minPrice = 57000")
    assert 818 in ids(), "a clearly cheaper listing shows it again"
    lua.execute("ah.browse[2].minPrice = 60000; ah.browse[2].totalQuantity = 1")
    ns.Buy.Check(first)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", first.itemKey)
    assert 818 not in ids()
    g.clock = g.clock + ns.Buy.REMEMBER_SECONDS + 1
    assert 818 in ids(), "remembered for a few hours only"
    g.clock = g.clock - ns.Buy.REMEMBER_SECONDS - 1
    ns.Buy.Check(first)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", first.itemKey)
    g.output()
    g.slash("recheck")
    assert "1 checked deals will show again" in g.output() and 818 in ids()
    lua.execute("ah.browse[2].minPrice = 60000; ah.browse[2].totalQuantity = 1")

    # Rival listings: the next one up is what a flip must be sold under.
    lua.execute("""ah.items[818] = {
        { auctionID = 12, buyoutAmount = 60000, quantity = 1 },
        { auctionID = 13, buyoutAmount = 90000, quantity = 1 },
    }""")
    ns.UI.Click(first)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", first.itemKey)
    assert first.stage == "ready" and first.rivals == 90000 and first.reference == 89999
    assert first.profit == int(89999 * 0.95) - 60000 and first.usual == 200000 and first.now == 90000
    assert "|cffffb040" in ns.UI.Cells(first).now, "the lowered price is marked"
    lua.execute("ah.items[818][2].buyoutAmount = 62000")
    assert ns.Buy.Check(first) is True
    assert first.reference == 200000 and first.rivals is None, "each check starts from the usual price"
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", first.itemKey)
    # A quick flip loses money now, but holding for the 5-day average pays.
    # With both ways ticked that is turned down (Zach: a Checked deal whose
    # quick sale is negative kept coming back on the next scan) ...
    assert ns.settings.sellMode == "both"
    assert first.stage == "failed" and "selling now loses money" in first.note, first.note
    # The turned-down row shows the live numbers together: Now, Off and
    # Quick all from the Check (Zach: Now 3g beside a scan's Quick of 1g 75s).
    assert first.now == 62000 and first.quick == int(61999 * 0.95) - 60000
    assert first.hold == int(200000 * 0.95) - 60000
    cells = ns.UI.Cells(first)
    assert cells.quick.startswith("|cffff6060-") and cells.offNow == "3%", (cells.quick, cells.offNow)
    # ... and the next scans leave it out.
    assert 818 not in ids(), "hidden after the Check"
    lua.execute("MagpieDB.checked = {}")
    assert 818 not in ids(), "judged by the Check's live price this session too"
    # With Hold ticked the player asked for exactly these: still a deal.
    ns.settings.sellMode = "hold"
    assert 818 in ids()
    assert ns.Buy.Check(first) is True
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", first.itemKey)
    assert first.stage == "ready" and first.hold == int(200000 * 0.95) - 60000 and first.now == 62000
    cells = ns.UI.Cells(first)
    assert cells.quick.startswith("|cffff6060-") and cells.hold.startswith("|cff40e040")
    assert cells.offNow == "3%" and cells.offAvg == "70%"
    ns.Buy.Reset()
    ns.settings.sellMode = "both"
    lua.execute("MagpieDB.checked = {}")

    # A row that groups identical auctions: its buyout is the price of one,
    # and one purchase buys one (Zach's 12x Mithril Shield Spike at 4g each).
    lua.execute("""ah.items[818] = {
        { auctionID = 14, buyoutAmount = 60000, quantity = 12 },
        { auctionID = 15, buyoutAmount = 30000 * 6, quantity = 6 },
    }""")
    ns.settings.sellMode = "hold"  # the rest of the group at the same price: only holding pays
    ns.Buy.Check(first)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", first.itemKey)
    assert first.stage == "ready" and first.unitPrice == 60000 and first.quantity == 1 and first.cost == 60000
    assert first.rivals == 60000 or first.now == 60000, "the rest of the group is the price to beat"
    ns.Buy.Reset()
    ns.settings.sellMode = "both"
    lua.execute("MagpieDB.checked = {}")

    # A real deal: the cheapest buyout that is not the player's own.
    lua.execute("""ah.items[2589] = {
        { auctionID = 21, buyoutAmount = 30000, quantity = 1, containsOwnerItem = true },
        { auctionID = 22, buyoutAmount = 41000, quantity = 1 },
        { auctionID = 23, buyoutAmount = 120000, quantity = 1 },
        { auctionID = 24, quantity = 1 },
    }""")
    ns.UI.Click(cloth)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", deals[3].itemKey)  # another item level: ignored
    assert cloth.stage == "checking"
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", cloth.itemKey)
    assert cloth.stage == "ready" and cloth.auctionID == 22 and cloth.cost == 41000
    assert ns.UI.ButtonLabel(cloth) == "Buy 4g 10s 00c"
    assert count("PlaceBid") == 0, "checking never buys"
    g.money = 100
    assert ns.UI.Click(cloth)[1] == "not enough gold" and count("PlaceBid") == 0
    g.money = 100000000
    g.output()
    assert ns.UI.Click(cloth) is True and cloth.stage == "sent"
    bid = list(g.calls("PlaceBid").values())
    assert len(bid) == 1 and bid[0].args[1] == 22 and bid[0].args[2] == 41000
    assert ns.UI.ButtonLabel(cloth) is None, "no second click while a purchase is in flight"
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 22)
    assert "bought" in g.output() and len(list(ns.Scanner.Deals().values())) == 3

    assert len(list(g.MagpieDB.ledger.values())) == 1
    entry = g.MagpieDB.ledger[1]
    assert entry.itemID == 2589 and entry.cost == 41000 and entry.value == 100000 and entry.quantity == 1

    # Stackable goods: check, quote, confirm. A higher quote is refused.
    lua.execute("""ah.commodities[7000] = {
        { unitPrice = 100, quantity = 5 }, { unitPrice = 200, quantity = 10 },
        { unitPrice = 950, quantity = 3 },
    }""")
    ns.UI.Click(vendor)
    g.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 7000)
    assert vendor.stage == "ready" and vendor.commodity and vendor.quantity == 15
    assert vendor.cost == 2500 and vendor.profit == 900 * 15 - 2500
    ns.UI.Click(vendor)
    assert vendor.stage == "quoting" and count("StartCommoditiesPurchase") == 1
    g.fire("COMMODITY_PRICE_UPDATED", 180, 2700)
    assert vendor.stage == "failed" and "price went up" in vendor.note
    assert count("CancelCommoditiesPurchase") == 1 and count("ConfirmCommoditiesPurchase") == 0
    ns.UI.Click(vendor)
    g.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 7000)
    ns.UI.Click(vendor)
    g.fire("COMMODITY_PRICE_UPDATED", 166, 2500)
    assert vendor.stage == "confirm" and ns.UI.ButtonLabel(vendor) == "Confirm 25s 00c"
    assert count("ConfirmCommoditiesPurchase") == 0, "the quote is never accepted without a click"
    ns.UI.Click(vendor)
    confirm = list(g.calls("ConfirmCommoditiesPurchase").values())
    assert len(confirm) == 1 and confirm[0].args[1] == 7000 and confirm[0].args[2] == 15
    g.fire("COMMODITY_PURCHASE_SUCCEEDED")
    assert len(list(ns.Scanner.Deals().values())) == 2

    # The purchase log adds up what was spent and what it should bring in.
    total = ns.Ledger.Summary()
    assert total.purchases == 2 and total.units == 16 and total.spent == 41000 + 2500
    assert total.expected == 95000 + 900 * 15 and total.profit == total.expected - total.spent
    g.output()
    g.slash("log")
    text = g.output()
    assert "today: 2 purchases, spent 4g 35s 00c" in text and "[Linen Cloth]" in text, text
    g.clock = g.clock + 2 * 86400
    assert ns.Ledger.Summary(86400).purchases == 0 and ns.Ledger.Summary(604800).purchases == 2
    g.clock = g.clock - 2 * 86400

    # Cheap stackable goods are flagged by the whole stack, then cut down to
    # the units that are really cheap when checked.
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2447, itemLevel = 1, itemSuffix = 0 }, minPrice = 500, totalQuantity = 900 },
    }""")
    g.gearOnly = True
    assert len(list(ns.Scanner.Evaluate(g.ah.browse)[0].values())) == 0, "gear is never judged by the stack"
    g.gearOnly = False
    bulk = ns.Scanner.Evaluate(g.ah.browse)[0]
    herb = bulk[1]
    assert herb.itemID == 2447 and herb.bulk and herb.quantity == 900
    assert herb.profit == (1900 - 500) * 900 and "if all 900 are this cheap" in ns.UI.RowText(herb)
    lua.execute("""ah.commodities[2447] = {
        { unitPrice = 500, quantity = 20 }, { unitPrice = 1100, quantity = 30 },
        { unitPrice = 1300, quantity = 500 },
    }""")
    assert ns.Buy.Check(herb) is True
    g.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    assert herb.stage == "ready" and herb.quantity == 50 and herb.cost == 500 * 20 + 1100 * 30
    # 500 more are listed at 13s, so the 50 can only go for just under that.
    assert herb.rivals == 1300 and herb.reference == 1299
    assert herb.profit == int(1299 * 0.95) * 50 - herb.cost and "for 50" in ns.UI.RowText(herb)
    lua.execute("ah.commodities[2447] = { { unitPrice = 500, quantity = 3 }, { unitPrice = 1300, quantity = 500 } }")
    assert ns.Buy.Check(herb) is True
    g.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    assert herb.stage == "failed" and "others are listed at 13s 00c, too little profit" in herb.note
    # A stray unit under the usual price does not set the price to beat.
    lua.execute("""ah.commodities[2447] = {
        { unitPrice = 500, quantity = 40 }, { unitPrice = 1300, quantity = 2 },
        { unitPrice = 2100, quantity = 500 },
    }""")
    assert ns.Buy.Check(herb) is True
    g.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    assert herb.stage == "ready" and herb.rivals is None and herb.reference == 2000
    # The two at 13s still sell at the 20s average after the cut, so taking
    # them makes more (no discount asked for, Zach).
    assert herb.quantity == 42 and herb.profit == 1900 * 42 - (500 * 40 + 1300 * 2), (herb.quantity, herb.profit)
    ns.Buy.Reset()
    lua.execute("for i = 2, 6 do ah.browse[i] = ah.browse[1] end")

    # The same steps by typed command, with the window closed.
    ns.UI.Hide()
    g.output()
    g.slash("found")
    assert "2 deals from the last scan" in g.output()
    g.slash("buy 2")
    assert "check it first" in g.output()
    lua.execute("ah.items[2589] = { { auctionID = 31, buyoutAmount = 40000, quantity = 1 } }")
    g.slash("check 2")
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", ns.Scanner.Deals()[2].itemKey)
    assert "Buy 4g 00s 00c?" in g.output()
    g.slash("buy 2")
    assert "purchase sent" in g.output() and count("PlaceBid") == 2
    g.slash("buy 9")
    assert "no deal with that number" in g.output()

    # Closing the auction house stops a scan and hides the window.
    ns.UI.Show()
    g.slash("scan")
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.fire("AUCTION_HOUSE_CLOSED")
    assert not ns.Scanner.IsScanning() and not ns.UI.IsShown()
    assert "scan stopped: auction house closed" in g.output()
    assert ns.Buy.Active() is None


def test_going(files):
    """With other listings up, a deal is judged against what they sit at now."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute("""MagpieAppData = { version = 2, generated = clock, region = "eu", houses = {
        [114] = { snapshot = clock - 1800, days = 14, count = 4,
            items = "1,169000,14,50000,113000,35,300;2,169000,14,100000,113000,35,300;"
                .. "3,100000,14,30000,30000,2,300;4,100000,14,30000,30000,1,300",
            going = "1,113000;2,113000;3,900000;77,5" } } }""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    assert ns.Data.Get(1).going == 113000 and ns.Data.Get(4).going is None

    # 29 others at 11g 30s: profit is counted against that, not the 16g 90s average.
    deal = ns.Deals.Evaluate(1, 50000)
    assert deal.reference == 113000 and deal.average == 169000 and deal.now == 113000
    assert deal.profit == int(113000 * 0.95) - 50000
    assert abs(deal.discount - (1 - 50000 / 113000)) < 1e-9
    cells = ns.UI.Cells(deal)
    assert cells.now == "11g 30s" and cells.average == "16g 90s"

    # Cheap against the average but not against the others: not a deal.
    # ... but a hold: shown with both profits, so the player can choose.
    held = ns.Deals.Evaluate(2, 100000)
    assert held.quick == int(113000 * 0.95) - 100000 and held.hold == int(169000 * 0.95) - 100000
    assert held.profit == held.quick and held.score == held.hold
    assert abs(held.offNow - (1 - 100000 / 113000)) < 1e-9 and abs(held.offAvg - (1 - 100000 / 169000)) < 1e-9
    # Dearer than the others but still well under the average: holding
    # pays, selling now would lose money. Both leaves it out, the way a
    # Check would turn it down (Zach: the same rows kept coming up and
    # every Check rejected them); Hold is where those show.
    assert ns.Deals.Evaluate(2, 110000)[1] == "selling now loses money"
    ns.settings.sellMode = "hold"
    late = ns.Deals.Evaluate(2, 110000)
    assert late.hold == int(169000 * 0.95) - 110000 and late.quick < 0
    ns.settings.sellMode = "both"
    # A scan counts them, so the status line can say where they went.
    lossRows = lua.eval("""{
        { itemKey = { itemID = 2, itemLevel = 1, itemSuffix = 0 }, minPrice = 110000, totalQuantity = 35 },
        { itemKey = { itemID = 1, itemLevel = 1, itemSuffix = 0 }, minPrice = 50000, totalQuantity = 35 },
        { itemKey = { itemID = 3, itemLevel = 1, itemSuffix = 0 }, minPrice = 99000, totalQuantity = 2 },
    }""")
    shown = [d.itemID for d in ns.Scanner.Evaluate(lossRows)[0].values()]
    assert shown == [1] and ns.Scanner.Lossy() == 1, (shown, ns.Scanner.Lossy())
    assert ns.Scanner.Slow() == 0 and ns.Scanner.Checked() == 0
    ns.settings.sellMode = "hold"
    shown = sorted(d.itemID for d in ns.Scanner.Evaluate(lossRows)[0].values())
    assert shown == [1, 2] and ns.Scanner.Lossy() == 0, shown
    ns.settings.sellMode = "quick"
    assert [d.itemID for d in ns.Scanner.Evaluate(lossRows)[0].values()] == [1] and ns.Scanner.Lossy() == 0
    ns.settings.sellMode = "both"
    # One on the skip list, or one a Check turned down, is not counted:
    # Hold would not show it either.
    lua.execute("MagpieDB.skip = { [2] = true }")
    ns.Scanner.Evaluate(lossRows)
    assert ns.Scanner.Lossy() == 0
    lua.execute("MagpieDB.skip = {}; MagpieDB.checked = { ['2:1:0'] = { at = clock, price = 110000, listed = 35 } }")
    ns.Scanner.Evaluate(lossRows)
    assert ns.Scanner.Lossy() == 0 and ns.Scanner.Checked() == 0
    lua.execute("MagpieDB.checked = {}")
    ns.Scanner.Evaluate(lossRows)
    assert ns.Scanner.Lossy() == 1
    # A loss either way after the cut: not a deal.
    assert ns.Deals.Evaluate(2, 161000)[1] == "not cheap enough"
    # The others are dearer than the average: the average stands.
    dear = ns.Deals.Evaluate(3, 30000)
    assert dear.reference == 100000 and dear.now == 900000 and dear.average == 100000
    # Nothing else listed: the average, and a dash in the Now column.
    alone = ns.Deals.Evaluate(4, 30000)
    assert alone.reference == 100000 and alone.now is None and ns.UI.Cells(alone).now == "-"
    # A live check prices against the live listings instead.
    assert ns.Deals.Evaluate(2, 100000, 1, None, None, None, True).reference == 169000
    # Listings that moved since the price file was made mark Now as stale.
    same = ns.Scanner.Evaluate(lua.eval("""{ { itemKey = { itemID = 1, itemLevel = 1, itemSuffix = 0 },
        minPrice = 50000, totalQuantity = 35 } }"""))[0][1]
    assert same.now == 113000 and not same.stale and ns.UI.Cells(same).now == "11g 30s"
    moved = ns.Scanner.Evaluate(lua.eval("""{ { itemKey = { itemID = 1, itemLevel = 1, itemSuffix = 0 },
        minPrice = 50000, totalQuantity = 40 } }"""))[0][1]
    assert moved.stale and ns.UI.Cells(moved).now == "|cff909090~11g 30s|r"
    # A Now far over the 5-day average is not believed: Bloodpike at 1g with
    # one listing at 200g and a 5-day of 99s is no quick flip.
    assert dear.quick > 0 and dear.score == dear.hold
    lua.execute("""MagpieAppData.houses[114].items = MagpieAppData.houses[114].items .. ";9,9900,14,10000,10000,5,300;10,100000,14,90000,90000,5,300"
        MagpieAppData.houses[114].going = MagpieAppData.houses[114].going .. ";9,2000000;10,120000" """)
    g.fire("ADDON_LOADED", "Magpie")
    assert ns.Deals.Evaluate(9, 10000)[1] == "not cheap enough"
    # Now believable (under 1.25x the average): a quick flip the average alone
    # would not show.
    # A 4g smallest profit: holding (3g) falls short, a quick flip (4g 90s) clears it.
    ns.settings.minProfit = 40000
    quick = ns.Deals.Evaluate(10, 65000)
    assert quick.quickOnly and quick.quick == int(120000 * 0.95) - 65000 and quick.hold >= 0
    # The player's choice on the Deals window: quick sells, holding, or both.
    g.slash("mode quick")
    assert ns.settings.sellMode == "quick" and "quick sell" in g.output()
    assert ns.Deals.Evaluate(2, 100000)[1] == "profit too small", "only a hold pays"
    assert ns.Deals.Evaluate(10, 65000).profit == int(120000 * 0.95) - 65000
    assert ns.Deals.Evaluate(1, 50000).profit == int(113000 * 0.95) - 50000
    assert ns.UI.SetSellMode("hold") is True
    assert ns.Deals.Evaluate(10, 65000)[1] in ("not cheap enough", "profit too small"), "only a quick flip pays"
    hold = ns.Deals.Evaluate(1, 50000)
    assert hold.profit == int(169000 * 0.95) - 50000 and hold.reference == 169000
    assert ns.UI.SetSellMode("sideways") is False and ns.settings.sellMode == "hold"
    g.slash("mode")
    assert "quick|hold|both" in g.output()
    ns.UI.SetSellMode("both")
    assert ns.Deals.Evaluate(2, 100000).profit == held.profit
    # On the window: tick boxes, one ticked at a time.
    ns.UI.Show()
    boxes = ns.UI.SellModeBoxes()
    assert boxes.both.kind == "CheckButton" and boxes.both.checked and not boxes.quick.checked
    boxes.hold.scripts.OnClick(boxes.hold)
    assert ns.settings.sellMode == "hold" and boxes.hold.checked
    assert not boxes.both.checked and not boxes.quick.checked
    boxes.hold.scripts.OnClick(boxes.hold)
    assert boxes.hold.checked, "clicking the ticked one keeps it ticked"
    ns.UI.SetSellMode("both")
    # Quick-only with a stale Now: left out of a scan.
    rows = lua.eval("""{ { itemKey = { itemID = 10, itemLevel = 1, itemSuffix = 0 }, minPrice = 65000, totalQuantity = 5 },
        { itemKey = { itemID = 10, itemLevel = 2, itemSuffix = 0 }, minPrice = 65000, totalQuantity = 9 } }""")
    lua.execute("MagpieAppData.houses[114].items = MagpieAppData.houses[114].items:gsub(';10,100000,14,90000', ';10,100000,14,65000')")
    g.fire("ADDON_LOADED", "Magpie")
    found = [d.listed for d in ns.Scanner.Evaluate(rows)[0].values()]
    assert found == [5], found
    # With Quick ticked those are what the player asked for: kept, Now marked.
    ns.settings.sellMode = "quick"
    quickRows = [(d.listed, bool(d.stale)) for d in ns.Scanner.Evaluate(rows)[0].values()]
    assert sorted(quickRows) == [(5, False), (9, True)], quickRows
    ns.settings.sellMode = "both"
    # ... and a Check on one judges it by the next live listing up, not as gone.
    ns.settings.sellMode = "quick"
    g.fire("AUCTION_HOUSE_SHOW")
    quickDeal = list(ns.Scanner.Evaluate(rows)[0].values())[0]
    lua.execute("ah.items[10] = { { auctionID = 5, buyoutAmount = 65000, quantity = 1 }, { auctionID = 6, buyoutAmount = 120000, quantity = 4 } }")
    assert ns.Buy.Check(quickDeal) is True
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", quickDeal.itemKey)
    assert quickDeal.stage == "ready", quickDeal.note
    assert quickDeal.profit == int(119999 * 0.95) - 65000
    ns.settings.minProfit = 10000
    ns.Buy.Reset()
    ns.settings.sellMode = "both"
    assert [d.itemID for d in ns.Deals.FromPriceFile().values()] == [1, 3, 4, 2, 10], \
        [d.itemID for d in ns.Deals.FromPriceFile().values()]

    # A Check's live Now is kept until relog: later scans judge the item by
    # it, not by the price file's, so an item with no margin stays out.
    ns.settings.sellMode = "quick"
    row1 = lua.eval("""{ { itemKey = { itemID = 1, itemLevel = 1, itemSuffix = 0 }, minPrice = 50000, totalQuantity = 35 } }""")
    one = list(ns.Scanner.Evaluate(row1)[0].values())[0]
    assert one.now == 113000
    lua.execute("ah.items[1] = { { auctionID = 7, buyoutAmount = 50000, quantity = 1 }, { auctionID = 8, buyoutAmount = 52000, quantity = 3 } }")
    ns.Buy.Check(one)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", one.itemKey)
    assert one.stage == "failed" and one.now == 52000, (one.stage, one.note, one.now)
    assert ns.Buy.CheckedNow(one.itemKey, 50000) == 52000
    # A new cheaper listing undoes the 3-hour turn-down, but the checked
    # listing is now the one to sell under, so it still has no margin.
    row1[1].minPrice = 49000
    assert list(ns.Scanner.Evaluate(row1)[0].values()) == [] , "2% cheaper: still turned down"
    ns.settings.sellMode = "both"
    assert list(ns.Scanner.Evaluate(row1)[0].values()) == [], "in any sell mode"
    ns.settings.sellMode = "quick"
    row1[1].minPrice = 47000
    assert ns.Buy.CheckedNow(one.itemKey, 47000) == 50000
    assert list(ns.Scanner.Evaluate(row1)[0].values()) == []
    # Holding still pays at the 5-day average: shown, with the checked Now.
    ns.settings.sellMode = "both"
    kept = list(ns.Scanner.Evaluate(row1)[0].values())[0]
    assert kept.now == 50000 and kept.checkedNow and not kept.stale
    # Checking that row again still ends at its Buy button.
    lua.execute("ah.items[1] = { { auctionID = 9, buyoutAmount = 47000, quantity = 1 }, { auctionID = 7, buyoutAmount = 50000, quantity = 1 } }")
    assert ns.UI.Click(kept) is True
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", kept.itemKey)
    assert kept.stage == "ready" and ns.UI.ButtonLabel(kept).startswith("Buy"), (kept.stage, kept.note)
    assert ns.UI.Click(kept) is True and kept.stage == "sent"
    ns.Buy.Reset()
    # Gone after a reload, like any other Lua state; /magpie recheck clears it too.
    g.slash("recheck")
    assert ns.Buy.CheckedNow(one.itemKey, 49000) is None
    ns.Buy.Reset()

    # A whole scan, Both ticked: the hold-only row is left out, and both the
    # chat line and the status line say so and point at Hold.
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2, itemLevel = 1, itemSuffix = 0 }, minPrice = 110000, totalQuantity = 35 },
        { itemKey = { itemID = 1, itemLevel = 1, itemSuffix = 0 }, minPrice = 50000, totalQuantity = 35 },
    }""")
    g.output()
    g.slash("scan")
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    text = g.output()
    assert "scan finished: 2 items" in text and "1 deals" in text, text
    assert "1 left out: under their 5-day average, but selling now would lose money. Tick Hold" in text, text
    assert [d.itemID for d in ns.Scanner.Deals().values()] == [1]
    assert "1 hold-only, left out." in ns.UI.StatusLine(), ns.UI.StatusLine()
    # Check on the row that is shown still ends at Buy, and buys.
    row = ns.Scanner.Deals()[1]
    lua.execute("ah.items[1] = { { auctionID = 41, buyoutAmount = 50000, quantity = 1 }, { auctionID = 42, buyoutAmount = 113000, quantity = 5 } }")
    assert ns.UI.Click(row) is True
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", row.itemKey)
    assert row.stage == "ready" and row.profit == int(112999 * 0.95) - 50000, (row.stage, row.note)
    assert ns.UI.Click(row) is True and row.stage == "sent"
    ns.Buy.Reset()
    # Hold ticked: the same scan's rows judged again show it, nothing left out.
    assert ns.UI.SetSellMode("hold") is True
    assert sorted(d.itemID for d in ns.Scanner.Deals().values()) == [1, 2]
    assert "hold-only" not in ns.UI.StatusLine()
    ns.UI.SetSellMode("both")
    assert [d.itemID for d in ns.Scanner.Deals().values()] == [1]


def test_auto_scan(files):
    """The auto-scan setting: paced, quiet, and only while the Deals tab is up."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    count = lambda name: len(list(g.calls(name).values()))
    settings = ns.settings
    assert settings.autoScan is False, "off unless the player turns it on"
    settings.dockInAuctionHouse = False
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 40000, totalQuantity = 3 },
    }""")

    def finish():
        for _ in range(3):
            g.page()
        assert not ns.Scanner.IsScanning()

    g.fire("AUCTION_HOUSE_SHOW")
    pulse = lua.eval("function() for _, f in ipairs(frames) do if rawget(f, 'autoScan') == true then return f end end end")()
    pulse.scripts.OnUpdate(pulse, 1.5)
    assert count("SendBrowseQuery") == 0, "nothing scans while the setting is off"
    settings.autoScan = True
    assert ns.UI.AutoScan() is True and count("SendBrowseQuery") == 1
    assert ns.UI.AutoScan() is False, "one scan at a time"
    g.output()
    finish()
    text = g.output()
    assert "auto-scan: 1 new deals" in text and "scan finished" not in text, text

    # A pause between scans, then the next one. The same deals stay quiet.
    assert ns.UI.AutoScan() is False
    lua.execute(f"clock = clock + {int(ns.Scanner.AUTO_PAUSE) - 1}")
    assert ns.UI.AutoScan() is False
    lua.execute("clock = clock + 1")
    pulse.scripts.OnUpdate(pulse, 0.4)
    assert count("SendBrowseQuery") == 1, "the window checks once a second"
    pulse.scripts.OnUpdate(pulse, 0.7)
    assert count("SendBrowseQuery") == 2
    finish()
    assert "auto-scan" not in g.output()

    # Not while a deal is being checked or bought, away from the keyboard,
    # on another tab, with the window hidden or the auction house closed.
    lua.execute("clock = clock + 600")
    deal = ns.Scanner.Deals()[1]
    lua.execute("ah.items[2589] = { { auctionID = 5, buyoutAmount = 40000, quantity = 1 } }")
    assert ns.Buy.Check(deal) is True
    assert ns.UI.AutoScan() is False
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", deal.itemKey)
    assert deal.stage == "ready" and ns.UI.AutoScan() is False
    # A checked deal left unbought holds the auto-scan for 10 seconds.
    assert ns.Buy.HOLD_SECONDS == 10
    lua.execute(f"clock = clock + {int(ns.Buy.HOLD_SECONDS) - 1}")
    assert ns.UI.AutoScan() is False
    lua.execute("clock = clock + 1")
    assert ns.UI.AutoScan() is True, "auto-scan carries on after Check"
    # ... and the checked deal keeps its Buy button through it (Zach).
    same = lua.eval("function(a, b) return rawequal(a, b) end")
    assert same(ns.Buy.Active(), deal) and ns.UI.ButtonLabel(deal).startswith("Buy")
    finish()
    assert same(ns.Scanner.Deals()[1], deal), "the new list keeps the checked row"
    assert ns.UI.ButtonLabel(ns.Scanner.Deals()[1]).startswith("Buy")
    assert ns.UI.Click(deal) is True and deal.stage == "sent" and count("PlaceBid") == 1
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 5)
    assert ns.Buy.Active() is None and not any(same(d, deal) for d in ns.Scanner.Deals().values())
    lua.execute("ah.items[2589] = { { auctionID = 6, buyoutAmount = 40000, quantity = 1 } }")
    lua.execute("clock = clock + 600")
    assert ns.UI.AutoScan() is True
    finish()
    # Right after a scan, a Check makes the next one come 10 s after the
    # click, not after the usual pause between scans.
    deal = ns.Scanner.Deals()[1]
    assert ns.Buy.Check(deal) is True
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", deal.itemKey)
    lua.execute("clock = clock + 9")
    assert ns.UI.AutoScan() is False
    lua.execute("clock = clock + 1")
    assert ns.UI.AutoScan() is True, "10 seconds after the click"
    finish()
    assert ns.Buy.Purchase(deal) is True, "the checked row can still be bought after an auto-scan"
    ns.Buy.Reset()
    # Not while the game's own buy page is open: its listings would be replaced.
    lua.execute(f"clock = clock + 600")
    lua.execute("AuctionHouseFrame = AuctionHouseFrame or {}; AuctionHouseFrame.ItemBuyFrame = { IsVisible = function() return true end }")
    assert ns.UI.AutoScan() is False
    lua.execute("AuctionHouseFrame.ItemBuyFrame = nil")
    # A row left mid-check by a closed auction house does not hold it forever.
    lua.execute("clock = clock + 600")
    deal = ns.Scanner.Deals()[1]
    deal.stage = "ready"
    assert ns.UI.AutoScan() is True
    finish()
    lua.execute("clock = clock + 600")
    deal = ns.Scanner.Deals()[1]
    lua.execute("UnitIsAFK = function() return true end")
    assert ns.UI.AutoScan() is False
    lua.execute("UnitIsAFK = function() return false end")
    ns.UI.SetMode("sell")
    assert ns.UI.AutoScan() is False
    ns.UI.SetMode("deals")
    ns.UI.Toggle()
    assert not ns.UI.IsShown() and ns.UI.AutoScan() is False
    ns.UI.Toggle()
    assert ns.Scanner.IsScanning() and count("SendBrowseQuery") == 7, "showing the window scans when due"
    g.fire("AUCTION_HOUSE_CLOSED")
    lua.execute("clock = clock + 600")
    assert ns.UI.AutoScan() is False and count("SendBrowseQuery") == 7

    # Another window's search during a scan: the scan is dropped and the
    # deals from the last full scan stay up.
    g.fire("AUCTION_HOUSE_SHOW")
    ns.UI.AutoScan()
    assert ns.Scanner.IsScanning(), "opening the auction house with auto-scan on scans"
    before = [d.itemID for d in ns.Scanner.Deals().values()]
    assert before == [2589]
    lua.execute("ah.browse = {}")
    g.C_AuctionHouse.SendBrowseQuery(lua.table())
    assert not ns.Scanner.IsScanning()
    g.page()
    assert [d.itemID for d in ns.Scanner.Deals().values()] == before, "results survive the other search"
    g.output()
    lua.execute("clock = clock + 600")
    g.slash("scan")
    g.C_AuctionHouse.SendBrowseQuery(lua.table())
    assert "another auction house search took over" in g.output()
    assert [d.itemID for d in ns.Scanner.Deals().values()] == before
    lua.execute("clock = clock + 600")
    g.fire("AUCTION_HOUSE_CLOSED")

    # Coming back to Magpie: the auto-scan picks up after the short pause,
    # not the full minute, and right away once that has passed.
    g.fire("AUCTION_HOUSE_SHOW")
    lua.execute("clock = clock + 600")
    ns.UI.AutoScan()
    assert ns.Scanner.IsScanning()
    finish()
    ns.UI.Hide()
    lua.execute(f"clock = clock + {int(ns.Scanner.RETURN_PAUSE) - 1}")
    sent = count("SendBrowseQuery")
    ns.UI.Show()
    assert count("SendBrowseQuery") == sent and not ns.Scanner.IsScanning(), "tab-hopping cannot flood the game"
    lua.execute("clock = clock + 1")
    assert ns.UI.AutoScan() is True
    finish()
    ns.UI.Hide()
    lua.execute(f"clock = clock + {int(ns.Scanner.RETURN_PAUSE)}")
    ns.UI.Show()
    assert ns.Scanner.IsScanning() and count("SendBrowseQuery") == sent + 2, "scans as soon as Magpie is back"
    finish()
    # A scan another window cut short resumes after the short pause too.
    lua.execute(f"clock = clock + {int(ns.Scanner.AUTO_PAUSE)}")
    assert ns.UI.AutoScan() is True
    g.C_AuctionHouse.SendBrowseQuery(lua.table())
    assert not ns.Scanner.IsScanning() and ns.UI.AutoScan() is False
    lua.execute(f"clock = clock + {int(ns.Scanner.RETURN_PAUSE)}")
    assert ns.UI.AutoScan() is True
    finish()
    lua.execute("clock = clock + 600")
    g.fire("AUCTION_HOUSE_CLOSED")

    # A refused scan waits out the pause too.
    lua.execute("local real = C_AuctionHouse.SendBrowseQuery; C_AuctionHouse.SendBrowseQuery = function() error('throttled') end; restore = function() C_AuctionHouse.SendBrowseQuery = real end")
    g.fire("AUCTION_HOUSE_SHOW")
    ns.UI.AutoScan()
    assert not ns.Scanner.IsScanning() and ns.Scanner.AutoDue() is False
    g.restore()
    assert ns.UI.AutoScan() is False
    lua.execute(f"clock = clock + {int(ns.Scanner.RETURN_PAUSE)}")
    assert ns.UI.AutoScan() is True


def test_faster_scans(files):
    """Deals show while a scan the player started runs; the grey-skipping scan setting."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    count = lambda name: len(list(g.calls(name).values()))
    same = lua.eval("function(a, b) return rawequal(a, b) end")
    ids = lambda: [(d.itemID, d.kind) for d in ns.Scanner.Deals().values()]
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 40000, totalQuantity = 3 },
        { itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 0 }, minPrice = 60000, totalQuantity = 1 },
        { itemKey = { itemID = 1210, itemLevel = 1, itemSuffix = 0 }, minPrice = 90000, totalQuantity = 9 },
        { itemKey = { itemID = 7000, itemLevel = 1, itemSuffix = 0 }, minPrice = 100, totalQuantity = 18 },
        { itemKey = { itemID = 2589, itemLevel = 5, itemSuffix = 0 }, minPrice = 39000, totalQuantity = 1 },
    }""")
    g.fire("AUCTION_HOUSE_SHOW")
    assert ns.settings.scanSkipGrey is False, "grey items are scanned unless the player says otherwise"

    # Deals fill in page by page; the finished list is the same as before.
    g.slash("scan")
    g.output()
    assert ns.Scanner.FoundSoFar() == 0 and len(ids()) == 0
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Scanner.IsScanning() and sorted(ids()) == [(818, "market"), (2589, "market")]
    assert "2 deals so far" in ns.UI.StatusLine()
    assert g.output() == "", "deals found on the way stay quiet: no chat, sound or flash"
    g.page()
    assert sorted(ids()) == [(818, "market"), (2589, "market"), (7000, "vendor")]
    g.page()
    assert not ns.Scanner.IsScanning() and ns.Scanner.FoundSoFar() == 0
    assert ids() == [(818, "market"), (2589, "market"), (2589, "market"), (7000, "vendor")]
    assert ns.Scanner.Deals()[2].variants == 2, "the final pass judges all rows together"
    assert "scan finished: 5 items" in g.output()
    assert count("RequestMoreBrowseResults") == 2, "pages are asked for at the same pace as before"
    full = ns.Scanner.Deals()

    # A scan stopped part way keeps the last full results when it found nothing yet.
    lua.execute("ah.browse[1].minPrice = 95000; ah.browse[2].minPrice = 199000")
    g.slash("scan")
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Scanner.FoundSoFar() == 0 and same(ns.Scanner.Deals(), full)
    g.fire("AUCTION_HOUSE_CLOSED")
    assert same(ns.Scanner.Deals(), full) and "scan stopped: auction house closed." in g.output()
    lua.execute("ah.browse[1].minPrice = 40000; ah.browse[2].minPrice = 60000")
    g.fire("AUCTION_HOUSE_SHOW")

    # The game may hand over the page's rows, or the whole list so far:
    # either way no deal shows twice.
    g.slash("scan")
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("ah.served = 4; fire('AUCTION_HOUSE_BROWSE_RESULTS_ADDED', C_AuctionHouse.GetBrowseResults())")
    assert sorted(ids()) == [(818, "market"), (2589, "market"), (7000, "vendor")]
    lua.execute("ah.served = 5; fire('AUCTION_HOUSE_BROWSE_RESULTS_ADDED', { ah.browse[5] })")
    assert not ns.Scanner.IsScanning() and len(ids()) == 4

    # Skip works on a deal found on the way.
    g.slash("scan")
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    ns.Scanner.Skip(ns.Scanner.Deals()[1])
    assert len(ids()) == 1
    lua.execute("MagpieDB.skip = {}")
    g.fire("AUCTION_HOUSE_CLOSED")
    g.fire("AUCTION_HOUSE_SHOW")
    g.output()

    # Check on a deal found on the way: the scan pauses (Zach: Check used to
    # cancel it), the checked deal gets its Buy button, and paging carries
    # on from the same page once the click is done.
    watcher = lua.eval("function() for _, f in ipairs(frames) do if rawget(f, 'magpieScanner') then return f end end end")()
    tick = lambda seconds: (lua.execute(f"clock = clock + {seconds}"), watcher.scripts.OnUpdate(watcher, 1.0))
    g.slash("scan")
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    asked = count("RequestMoreBrowseResults")
    deal = [d for d in ns.Scanner.Deals().values() if d.itemID == 2589][0]
    lua.execute("ah.items[2589] = { { auctionID = 9, buyoutAmount = 40000, quantity = 1 } }")
    assert deal.itemKey.itemLevel == 1
    assert ns.UI.Click(deal) is True and ns.Scanner.IsScanning() and ns.Scanner.IsPaused()
    g.page()  # the page already asked for still arrives
    assert count("RequestMoreBrowseResults") == asked, "no new page while the lookup is out"
    assert any(same(d, deal) for d in ns.Scanner.Deals().values())
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", deal.itemKey)
    assert deal.stage == "ready" and ns.UI.ButtonLabel(deal).startswith("Buy")
    tick(ns.Buy.HOLD_SECONDS - 1)
    assert ns.Scanner.IsPaused(), "still waiting for the Buy click"
    # Buy: the scan stays paused while the purchase is out.
    assert ns.UI.Click(deal) is True and deal.stage == "sent" and ns.Scanner.IsPaused()
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 9)
    assert ns.Buy.Active() is None
    tick(1)
    assert not ns.Scanner.IsPaused() and count("RequestMoreBrowseResults") == asked + 1
    g.page()
    assert not ns.Scanner.IsScanning() and "scan finished: 5 items" in g.output()
    # The bought auction is still in the scan's rows, but not back on the list.
    assert sorted(ids()) == [(818, "market"), (2589, "market"), (7000, "vendor")], ids()
    assert [d.itemKey.itemLevel for d in ns.Scanner.Deals().values() if d.itemID == 2589] == [5]
    ns.Scanner.Reevaluate()
    assert len(ids()) == 3, "nor after a setting change"
    lua.execute("ah.items[2589] = nil")
    g.output()

    # A Check left waiting: the scan carries on by itself after the hold,
    # and the checked deal keeps its Buy button through the finished list.
    g.slash("scan")
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    deal = [d for d in ns.Scanner.Deals().values() if d.itemID == 818][0]
    lua.execute("ah.items[818] = { { auctionID = 12, buyoutAmount = 60000, quantity = 1 } }")
    assert ns.UI.Click(deal) is True
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", deal.itemKey)
    assert deal.stage == "ready"
    tick(ns.Buy.HOLD_SECONDS)
    assert not ns.Scanner.IsPaused()
    g.page()
    g.page()
    assert not ns.Scanner.IsScanning()
    assert any(same(d, deal) for d in ns.Scanner.Deals().values()), "the checked row survives the scan"
    assert ns.UI.ButtonLabel(deal).startswith("Buy")
    ns.Buy.Reset()
    lua.execute("ah.items[818] = nil")

    # A stalled scan keeps what it found and says so.
    g.slash("scan")
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.output()
    lua.execute(f"clock = clock + {int(ns.Scanner.STALL_SECONDS)}")
    watcher.scripts.OnUpdate(watcher, 1.0)
    text = g.output()
    assert "Showing the 2 deals found before it stopped" in text and "last results are kept" not in text, text
    assert len(ids()) == 2

    # An auto-scan adds what it finds to the list already up (Zach): rows
    # it finds again take their old place, none of the old ones go away
    # until it finishes.
    lua.execute("ah.browse[3].minPrice = 30000")  # 1210 is now a deal too
    g.slash("scan")
    for _ in range(3):
        g.page()
    lua.execute("ah.browse[3].minPrice = 90000")
    before = ns.Scanner.Deals()
    assert sorted(ids()) == [(818, "market"), (1210, "market"), (2589, "market"), (2589, "market"), (7000, "vendor")]
    g.output()
    lua.execute("ah.browse[2].minPrice = 199000; ah.browse[4].minPrice = 100")
    assert ns.Scanner.Start(True) is True
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Scanner.FoundSoFar() == 1, "only 2589 found again so far"
    shown = ids()
    assert sorted(shown) == sorted(before_ids := [(d.itemID, d.kind) for d in before.values()]), shown
    assert len(shown) == 5, "nothing disappears while the auto-scan runs"
    assert g.output() == "", "an auto-scan stays quiet on the way"
    g.page()
    g.page()
    assert not ns.Scanner.IsScanning() and sorted(ids()) == [(2589, "market"), (2589, "market"), (7000, "vendor")]
    lua.execute("ah.browse[2].minPrice = 60000")

    # Skipping greys: off sends the same search as always.
    query = lambda: list(g.calls("SendBrowseQuery").values())[-1].args[1]
    assert len(list(query().filters.values())) == 0
    ns.settings.scanSkipGrey = True
    g.slash("scan")
    assert len(list(query().filters.values())) == 0, "no filter list in this client: search everything"
    for _ in range(3):
        g.page()
    lua.execute("""Enum.AuctionHouseFilter = { PoorQuality = 5, CommonQuality = 6, UncommonQuality = 7,
        RareQuality = 8, EpicQuality = 9, LegendaryQuality = 10, ArtifactQuality = 11 }""")
    g.output()
    g.slash("scan")
    assert sorted(query().filters.values()) == [6, 7, 8, 9, 10, 11], "every quality but grey"
    # A nudge after a quiet start sends the same search.
    lua.execute(f"clock = clock + {int(ns.Scanner.NUDGE_SECONDS)}")
    watcher.scripts.OnUpdate(watcher, 1.0)
    assert sorted(query().filters.values()) == [6, 7, 8, 9, 10, 11]
    for _ in range(3):
        g.page()
    text = g.output()
    assert "scan finished" in text and "grey items still came back" not in text, text
    # If greys come back anyway, the filter does nothing here, and it says so.
    lua.execute("C_Item.GetItemQualityByID = function(id) if id == 1210 then return 0 end return 2 end")
    g.slash("scan")
    for _ in range(3):
        g.page()
    assert "grey items still came back" in g.output()
    ns.settings.scanSkipGrey = False
    g.slash("scan")
    assert len(list(query().filters.values())) == 0
    toggles = [t.key for t in ns.Toggles.values()]
    assert "scanSkipGrey" in toggles
    assert any("scanSkipGrey" in list(p.toggles.values()) for p in ns.Settings.PAGES.values() if p.toggles)
    # Every settings page fits inside the window, above its footer.
    ns.Settings.Show()
    room = ns.Settings.Height() - (ns.Skin.TITLE + 2) - 42
    for number in range(1, ns.Settings.PageCount() + 1):
        assert -ns.Settings.PageBottom(number) <= room, (ns.Settings.PageTitle(number), ns.Settings.Height())
    assert ns.Settings.Height() >= 450
    # A turned-down deal stays hidden through the small changes every scan
    # sees, and shows again only for a clear one (Zach: Check did not hide).
    lua.execute("MagpieDB.checked = { ['2589:1:0'] = { at = clock, price = 2000, listed = 900 } }")
    key = lua.eval("{ itemID = 2589, itemLevel = 1, itemSuffix = 0 }")
    down = ns.Buy.TurnedDown
    assert down(key, 1999, 895), "a copper off and a few units sold"
    assert down(key, 1950, 700), "under 5% cheaper, under a quarter fewer"
    assert not down(key, 1900, 900), "5% cheaper"
    lua.execute("MagpieDB.checked = { ['2589:1:0'] = { at = clock, price = 2000, listed = 900 } }")
    assert not down(key, 2000, 675), "a quarter fewer listed"
    lua.execute("MagpieDB.checked = { ['2589:1:0'] = { at = clock, price = 2000, listed = 3 } }")
    assert not down(key, 2000, 2), "one fewer of a handful"
    lua.execute("MagpieDB.checked = {}")
    print("faster scans: ok")


def test_scan_stalls(files):
    """A scan whose pages stop coming asks again once, then stops with a message."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    count = lambda name: len(list(g.calls(name).values()))
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 40000, totalQuantity = 3 },
        { itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 0 }, minPrice = 60000, totalQuantity = 1 },
        { itemKey = { itemID = 1210, itemLevel = 1, itemSuffix = 0 }, minPrice = 90000, totalQuantity = 9 },
    }""")
    g.fire("AUCTION_HOUSE_SHOW")
    watcher = lua.eval("function() for _, f in ipairs(frames) do if rawget(f, 'magpieScanner') then return f end end end")()
    tick = lambda seconds: (lua.execute(f"clock = clock + {seconds}"), watcher.scripts.OnUpdate(watcher, 1.0))

    # The first page never comes: the query is sent once more, then given up.
    assert ns.Scanner.Start() is True
    tick(ns.Scanner.NUDGE_SECONDS - 1)
    assert count("SendBrowseQuery") == 1 and ns.Scanner.IsScanning()
    tick(1)
    assert count("SendBrowseQuery") == 2 and ns.Scanner.IsScanning(), "asked again, once"
    tick(5)
    assert count("SendBrowseQuery") == 2
    g.output()
    tick(ns.Scanner.STALL_SECONDS)
    assert not ns.Scanner.IsScanning() and "stopped sending pages" in g.output()

    # A dropped page request: the next page is asked for again and the scan ends.
    assert ns.Scanner.Start() is True
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert count("RequestMoreBrowseResults") == 1
    tick(ns.Scanner.NUDGE_SECONDS)
    assert count("RequestMoreBrowseResults") == 2
    g.page()
    assert not ns.Scanner.IsScanning() and "scan finished: 3 items" in g.output()

    # Scan pressed again while pages flow is refused; on a quiet scan it restarts.
    assert ns.Scanner.Start() is True
    sent = count("SendBrowseQuery")
    assert ns.Scanner.Start()[1].startswith("a scan is already running")
    lua.execute(f"clock = clock + {ns.Scanner.NUDGE_SECONDS // 2}")
    assert ns.Scanner.Start() is True and count("SendBrowseQuery") == sent + 1
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.page()
    assert not ns.Scanner.IsScanning()

    # Check pressed while a scan is still paging: the scan pauses for it
    # (no page asked for while the lookup is out), and a lookup the game
    # never answers fails instead of blocking auto-scan.
    lua.execute("runTimers = false; timers = {}; C_Timer.After = function(s, fn) timers[#timers + 1] = fn end")
    deal = lua.eval("{ itemID = 818, itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 0 }, usual = 200000, stage = 'found' }")
    assert ns.Scanner.Start() is True
    asked = count("RequestMoreBrowseResults")
    ns.Scanner.Pause()
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert count("RequestMoreBrowseResults") == asked, "a paused scan asks for no page"
    ns.Scanner.Start()  # Scan pressed: carries on from that page
    assert not ns.Scanner.IsPaused() and count("RequestMoreBrowseResults") == asked + 1
    assert ns.Buy.Check(deal) is True
    assert ns.Scanner.IsPaused() and deal.stage == "checking"
    assert "paused" in ns.UI.StatusLine()
    lua.execute("timers[#timers]()")
    assert deal.stage == "failed" and "did not answer" in (deal.note or "") + g.output(), deal.stage
    # An old timer does not fail a newer check.
    assert ns.Buy.Check(deal) is True
    assert ns.Buy.Check(deal) is True
    lua.execute("timers[#timers - 1]()")
    assert deal.stage == "checking"
    lua.execute("runTimers = false; C_Timer.After = function(_, fn) if runTimers then fn() end end")
    deal.stage = "failed"

    # The game's Buy page showing favourites takes the browse list over.
    lua.execute("C_AuctionHouse.SearchForFavorites = function() end")
    assert ns.Scanner.Start() is True
    ns.Scanner.OnOtherSearch()
    assert not ns.Scanner.IsScanning() and "another auction house search" in g.output()
    print("scan stalls: ok")


def test_risk_and_undercuts(files):
    """Risk flags on deals, and undercut alerts for every character's auctions."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}",
            historyDays = "12-01,12-02,12-03,12-04,12-05",
            history = "2589,100000,40000,90000,110000,95000;1210,90000,91000,92000,90000",
            sales = "2589,1;1210,40" }} }} }}""")
    lua.execute('who = "Zach"; UnitName = function() return who end; GetRealmName = function() return "Realm" end')
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    risk = ns.Risk

    # Thin and swinging markets, from the price file.
    # Under the fewest-sales setting it is a slow seller; over it but under
    # 2 a day it is thin.
    flags = [f.key for f in risk.Flags(2589).values()]
    assert flags == ["slow", "swings"], flags
    assert risk.Tag(risk.Flags(2589)) == " |cffffa040slow seller, swings|r"
    ns.settings.minSalesPerDay = 0
    flags = [f.key for f in risk.Flags(2589).values()]
    assert flags == ["thin", "swings"], flags
    assert list(risk.Flags(1210).values()) == [], "steady and busy: no flags"
    assert risk.Tag(risk.Flags(2589)) == " |cffffa040thin, swings|r"
    assert risk.Tag(risk.Flags(1210)) == ""
    # One seller, from live listings a check fetched. The player's own rows count for nobody.
    rows = lua.eval("""{ { quantity = 7, owners = { "Bob" }, totalNumberOfOwners = 1 },
        { quantity = 2, owners = { "Ann" }, totalNumberOfOwners = 1 },
        { quantity = 1, owners = { "Bob", "Ann" }, totalNumberOfOwners = 2 } }""")
    assert risk.TopShare(rows) == 0.7
    deal = lua.eval("{ sold = 40, topShare = 0.7 }")
    assert [f.key for f in risk.Flags(1210, deal).values()] == ["seller"]
    assert "70%" in risk.Flags(1210, deal)[1].text
    assert risk.TopShare(lua.eval("{ { quantity = 1, owners = { 'Bob' } } }")) is None

    # Zach's auctions are stored for every character to see.
    g.fire("AUCTION_HOUSE_SHOW")
    lua.execute("""ah.owned = {
        { auctionID = 71, itemKey = { itemID = 2589 }, quantity = 10, buyoutAmount = 50000, status = 0, timeLeftSeconds = 40000 },
        { auctionID = 72, itemKey = { itemID = 1210 }, quantity = 1, buyoutAmount = 90000, status = 0, timeLeftSeconds = 1800 },
    }""")
    ns.Auctions.Refresh()
    g.fire("OWNED_AUCTIONS_UPDATED")
    assert [(a.character, a.auctionID) for a in ns.Auctions.Stored().values()] == [
        ("Zach-Realm", 71), ("Zach-Realm", 72)]
    g.output()
    assert ns.Auctions.Alert() == 1
    text = g.output()
    assert "undercut: |Hitem:2589|h[Linen Cloth]|h x10, yours 5g 00s 00c, lowest now 4g 00s 00c (price file" in text, text
    assert "Sell tab" in text
    assert ns.Auctions.Alert() == 0, "said once"

    # On another character: Zach's auctions show and alert there too.
    lua.execute('who = "Alt"; ah.owned = {}')
    g.fire("OWNED_AUCTIONS_UPDATED")
    rows = list(ns.Auctions.List().values())
    assert [(r.character, r.auctionID, r.undercut, r.stage) for r in rows] == [
        ("Zach-Realm", 71, True, "elsewhere"), ("Zach-Realm", 72, False, "elsewhere")]
    assert ns.Auctions.ButtonLabel(rows[0]) is None and ns.Auctions.Cancel(rows[0])[1] == "nothing to cancel"
    assert "on Zach" in ns.UI.TabCells.auctions(rows[0]).name
    # A scan that finds it lower still says it again, naming the character.
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 30000, totalQuantity = 3 },
        { itemKey = { itemID = 1210, itemLevel = 1, itemSuffix = 0 }, minPrice = 90000, totalQuantity = 1 },
    }""")
    assert ns.Scanner.Start() is True
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    text = g.output()
    assert "undercut: |Hitem:2589|h[Linen Cloth]|h x10 on Zach, yours 5g 00s 00c, lowest now 3g 00s 00c." in text, text
    assert "price file" not in text.split("undercut:")[1].split("\n")[0]
    assert "Lowest prices from your last scan" in ns.Auctions.StatusLine()

    # The cheapest listing being the player's own is not an undercut.
    lua.execute('ah.browse[1].minPrice = 50000')
    assert ns.Scanner.Start() is True
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert len(list(ns.Auctions.Undercut().values())) == 0

    # A post made through Magpie is stored, and auctions that ran out drop off.
    ns.Auctions.Posted(80, 1210, 2, 95000, 3)
    assert [(a.character, a.auctionID) for a in ns.Auctions.Stored().values()][0] == ("Alt-Realm", 80)
    lua.execute("clock = clock + 11 * 3600")
    assert [a.auctionID for a in ns.Auctions.Stored().values()] == [80, 71], "Zach's 30 min one ran out"
    ns.settings.undercutAlerts = False
    assert ns.Auctions.Alert() == 0
    print("risk and undercuts: ok")


def test_fresh_prices(files):
    """Scans keep lowest prices fresher than the file; daily patterns on tooltips."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}",
            timeOfDay = "2589,4,-12,20,9;1210,23,-3,0,-1" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")

    hours = ns.Data.TimeOfDay(2589)
    assert (hours.cheap, hours.cheapPct, hours.dear, hours.dearPct) == (4, -12, 20, 9)
    assert ns.Data.TimeOfDay(818) is None
    lines = {l[1]: l[2] for l in ns.Tooltip.Lines(2589).values()}
    assert lines["Cheapest around"] == "04:00 (-12%)" and lines["Dearest around"] == "20:00 (+9%)", lines
    assert "Cheapest around" not in {l[1] for l in ns.Tooltip.Lines(818).values()}

    # Before any scan the file's lowest price is used.
    assert tuple(ns.Data.Lowest(2589)) == (40000, 50, "file")
    assert lines["Lowest listed"] == "4g 00s 00c"
    # A full scan replaces it, everywhere it is shown.
    g.fire("AUCTION_HOUSE_SHOW")
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 95000, totalQuantity = 12 },
        { itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 0 }, minPrice = 70000, totalQuantity = 1 },
        { itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 501 }, minPrice = 50000, totalQuantity = 1 },
    }""")
    assert ns.Scanner.Start() is True
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.page()
    assert not ns.Scanner.IsScanning()
    assert tuple(ns.Data.Lowest(2589)) == (95000, 12, "scan")
    assert ns.Data.Lowest(818)[2] == "file", "gear in several versions keeps the file's price"
    lines = {l[1]: l[2] for l in ns.Tooltip.Lines(2589).values()}
    assert lines["Lowest listed (your scan)"] == "9g 50s 00c", lines
    record = ns.Data.Get(2589)
    assert ns.Sell.Suggest(record, ns.Data.Lowest(2589)[0]) == 94900, "undercuts the scan's lowest"

    # Kept between sessions, and the price file wins once it is newer.
    saved = g.MagpieDB.live
    assert saved.house == 114 and "2589,95000,12" in saved.text
    ns2 = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    assert ns2.Data.Lowest(2589)[2] == "scan"
    lua.execute("clock = clock + 600; MagpieAppData.houses[114].snapshot = clock")
    ns2.Data.Load()
    assert ns2.Data.Lowest(2589)[2] == "file"
    print("fresh prices: ok")


def test_outside_purchases(files):
    """Purchases made in another auction house window feed the profit tracker."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    g.fire("AUCTION_HOUSE_SHOW")
    ledger = lambda: list((g.MagpieDB.ledger or lua.table()).values())
    lua.execute("""ah.items[818] = {
        { auctionID = 31, buyoutAmount = 60000, quantity = 1 },
        { auctionID = 32, buyoutAmount = 90000, bidAmount = 1000, quantity = 1 },
    }""")
    key = lua.eval("{ itemID = 818, itemLevel = 1, itemSuffix = 0 }")
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", key)

    # Another window buys an item out: recorded once the game confirms it.
    g.C_AuctionHouse.PlaceBid(31, 60000)
    assert ledger() == [], "nothing is recorded before the game confirms"
    g.output()
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 31)
    assert "noted your purchase" in g.output()
    bought = ledger()
    assert len(bought) == 1 and (bought[0].itemID, bought[0].quantity, bought[0].cost) == (818, 1, 60000)
    assert bought[0].kind == "outside" and bought[0].value == 200000
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 31)
    assert len(ledger()) == 1
    # A grouped row: one purchase is one item at the row's buyout.
    lua.execute("ah.items[818][3] = { auctionID = 33, buyoutAmount = 54000, quantity = 2 }")
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", key)
    g.C_AuctionHouse.PlaceBid(33, 54000)
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 33)
    last = ledger()[-1]
    assert (last.quantity, last.cost) == (1, 54000), (last.quantity, last.cost)
    lua.execute("table.remove(MagpieDB.ledger); ah.items[818][3] = nil")
    assert ns.Ledger.Forget(424242) == 0
    # A bid under the buyout, and a listing never looked up, are left alone.
    g.C_AuctionHouse.PlaceBid(32, 2000)
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 32)
    g.C_AuctionHouse.PlaceBid(99, 5)
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 99)
    assert len(ledger()) == 1

    # Commodities: the quoted total, once the purchase succeeds.
    g.fire("COMMODITY_PRICE_UPDATED", 500, 10000)
    g.C_AuctionHouse.ConfirmCommoditiesPurchase(2447, 20)
    g.fire("COMMODITY_PURCHASE_SUCCEEDED")
    assert [(e.itemID, e.quantity, e.cost) for e in ledger()][1:] == [(2447, 20, 10000)]
    g.C_AuctionHouse.ConfirmCommoditiesPurchase(2447, 20)
    g.fire("COMMODITY_PURCHASE_SUCCEEDED")
    assert len(ledger()) == 2, "no quote, no record"
    g.fire("COMMODITY_PRICE_UPDATED", 500, 10000)
    g.C_AuctionHouse.ConfirmCommoditiesPurchase(2447, 20)
    g.fire("COMMODITY_PURCHASE_FAILED")
    g.fire("COMMODITY_PURCHASE_SUCCEEDED")
    assert len(ledger()) == 2

    # They are stock for the profit tracker, not picked deals.
    assert ns.Ledger.Summary().purchases == 0
    assert tuple(ns.Ledger.Holding()) == (21, 70000)
    assert ns.Ledger.Sold(501, 818, 1, 100000) is True
    sale = list(g.MagpieDB.sales.values())[-1]
    assert sale.cost == 60000 and sale.net == 95000
    assert ns.Ledger.SalesSummary().profit == 35000

    # Magpie's own purchase is recorded once, by Magpie.
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 0 }, minPrice = 60000, totalQuantity = 1 },
    }""")
    g.slash("scan")
    for _ in range(3):
        g.page()
    deal = ns.Scanner.Deals()[1]
    lua.execute("ah.items[818] = { { auctionID = 41, buyoutAmount = 60000, quantity = 1 } }")
    ns.UI.Click(deal)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", deal.itemKey)
    assert deal.stage == "ready"
    ns.UI.Click(deal)
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 41)
    assert [e.kind for e in ledger()] == ["outside", "outside", "market"]


def test_mail_sales(files):
    """Taking a sale's gold from the mailbox prints bought, sold and profit."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    g.output()
    sales = lambda: list((g.MagpieDB.sales or lua.table()).values())

    # Bought 20 Linen Cloth for 1g, saw the auction sell for 2g.
    ns.Ledger.BoughtOutside(2589, 20, 10000)
    assert ns.Ledger.Sold(90, 2589, 20, 20000) is True
    lua.execute('inbox[1] = { kind = "seller", name = "Linen Cloth", bid = 20000, deposit = 300, cut = 1000, count = 20 }')
    g.TakeInboxMoney(1)
    text = g.output()
    assert "sold |Hitem:2589|h[Linen Cloth]|h x20" in text, text
    assert "bought for 1g 00s 00c" in text and "sold for 2g 00s 00c (10s 00c each)" in text
    assert "AH cut 10s 00c" in text and "profit |cff40e040+90s 00c|r" in text, text
    assert len(sales()) == 1 and sales()[0].collected is True
    # The same mail, taken by Open All right after, is not reported twice.
    g.AutoLootMailItem(1)
    assert g.output() == ""

    # A sale Magpie never saw on the Auctions tab: recorded from the mail,
    # cost matched to the purchase, and the later auction list adds nothing.
    ns.Ledger.BoughtOutside(2589, 5, 2000)
    lua.execute('inbox[2] = { kind = "seller", name = "Linen Cloth", bid = 2000, deposit = 0, cut = 0, count = 5 }')
    g.TakeInboxMoney(2)
    text = g.output()
    assert "bought for 20s 00c" in text and "AH cut 1s 00c" in text and "profit |cffff6060-1s 00c|r" in text, text
    assert len(sales()) == 2 and sales()[1].fromMail and sales()[1].cost == 2000
    assert ns.Ledger.Sold(91, 2589, 5, 2000) is False and len(sales()) == 2

    # No purchase on record: says so, with what came in after the cut.
    lua.execute('inbox[3] = { kind = "seller", name = "Mystery Bar", bid = 50000, deposit = 0, cut = 2500 }')
    g.TakeInboxMoney(3)
    text = g.output()
    assert "[Mystery Bar] x1" in text and "bought for: not recorded" in text and "4g 75s 00c after" in text, text

    # Other mail (a pending invoice, a letter, an outbid) prints nothing.
    lua.execute('inbox[4] = { kind = "seller_temp_invoice", name = "Linen Cloth", bid = 2000, deposit = 0, cut = 100 }')
    g.TakeInboxMoney(4)
    g.TakeInboxMoney(5)
    g.TakeInboxMoney(None)
    assert g.output() == ""
    assert ns.Ledger.SalesSummary().flips == 2


def test_item_names(files):
    """An item the game has not loaded yet is asked for, then redrawn with its name."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    lua.execute("""asked, names, runTimers = {}, {}, true
        C_Item.GetItemNameByID = function(id) return names[id] end
        C_Item.RequestLoadItemDataByID = function(id) asked[#asked + 1] = id end""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    deal = ns.Deals.Evaluate(818, 60000)
    assert ns.UI.Cells(deal).name == "item 818" and ns.ItemName(818) is None
    assert list(g.asked.values()) == [818], "asked for once"
    lua.execute("refreshes = 0; local real = ns.UI.Refresh; ns.UI.Refresh = function() refreshes = refreshes + 1 end")
    g.fire("GET_ITEM_INFO_RECEIVED", 4306, True)
    assert g.refreshes == 0, "an item nobody asked about redraws nothing"
    lua.execute("names[818] = 'Tigerseye'")
    g.fire("GET_ITEM_INFO_RECEIVED", 818, True)
    assert g.refreshes == 1 and ns.UI.Cells(deal).name == "Tigerseye"
    assert "[Tigerseye]" in ns.ItemLabel(818)


def test_versions_and_sales(files):
    """Per-version gear prices and sell speed from the price file."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute("""MagpieAppData = { version = 2, generated = clock, region = "eu", houses = {
        [114] = { snapshot = clock - 1800, days = 14, count = 3,
            items = "9000,50000,14,0,0,0,300;2589,100000,14,0,0,0,300;818,200000,14,0,0,0,300",
            versions = "9000:501,100000,14,0,0,0,300;9000:502,10000,14,0,0,0,300;9000:503,90000,1,0,0,0,3",
            sales = "9000,2;2589,500" } } }""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    assert ns.Data.Get(9000).marketValue == 50000 and not ns.Data.Get(9000).exact
    assert ns.Data.Get(9000, 501).marketValue == 100000 and ns.Data.Get(9000, 501).exact
    assert ns.Data.Get(9000, 999).marketValue == 50000, "unknown versions fall back to the item"
    assert ns.Data.Get(9000, 0).marketValue == 50000
    assert ns.Data.SoldPerDay(9000) == 0.2 and ns.Data.SoldPerDay(2589) == 50 and ns.Data.HasSales()

    # 9000 sells once every five days: too slow by default, so shown but
    # flagged as a slow seller (Zach: flag them, do not leave them out).
    slowDeal = ns.Deals.Evaluate(9000, 30000, 1)
    assert slowDeal.slow and "slow seller" in ns.Risk.Tag(ns.Risk.Flags(9000, slowDeal))
    assert "slow seller" in ns.UI.Cells(slowDeal).name
    assert ns.Deals.Evaluate(818, 60000, 1).slow, "measured, and nothing sold"
    g.slash("set sales 0.1")
    assert "sales is now 0.1" in g.output()
    blended = ns.Deals.Evaluate(9000, 30000, 1)
    assert blended.profit == 47500 - 30000 and blended.sold == 0.2 and not blended.exact
    assert not blended.slow and "slow seller" not in ns.Risk.Tag(ns.Risk.Flags(9000, blended))
    assert "sells 0.2 a day" in ns.UI.RowText(blended)

    # The same listing judged as each version: a bargain as 501, overpriced as 502.
    good = ns.Deals.Evaluate(9000, 30000, 1, None, None, 501)
    assert good.exact and good.reference == 100000 and good.profit == 95000 - 30000
    assert ns.Deals.Evaluate(9000, 30000, 1, None, None, 502)[1] == "not cheap enough"
    assert ns.Deals.Evaluate(9000, 30000, 1, None, None, 503)[1] == "not enough history"

    # The scanner uses the version from each row, and only warns about shared
    # averages when the exact version was not in the price file.
    lua.execute("""rows = {
        { itemKey = { itemID = 9000, itemLevel = 20, itemSuffix = 501 }, minPrice = 30000, totalQuantity = 1 },
        { itemKey = { itemID = 9000, itemLevel = 20, itemSuffix = 502 }, minPrice = 30000, totalQuantity = 1 },
        { itemKey = { itemID = 9000, itemLevel = 20, itemSuffix = 777 }, minPrice = 20000, totalQuantity = 1 },
    }""")
    g.MagpieDB.settings.skipRandomStats = True
    assert len(list(ns.Scanner.Evaluate(g.rows)[0].values())) == 0, "random-stat gear is left out"
    g.MagpieDB.settings.skipRandomStats = False
    found = list(ns.Scanner.Evaluate(g.rows)[0].values())
    matched, versioned = ns.Scanner.VersionMatches(g.rows)
    assert (matched, versioned) == (2, 3)
    assert [(d.itemKey.itemSuffix, d.exact, d.variants) for d in found] == [(501, True, 1), (777, None, 3)]
    assert "several versions" in ns.UI.RowText(found[1]) and "several versions" not in ns.UI.RowText(found[0])
    g.slash("set defaults")
    assert g.MagpieDB.settings.minSalesPerDay == 0.3

    # Slow sellers are left out by the scan by default, and counted.
    found, slow = ns.Scanner.Evaluate(g.rows)
    assert len(list(found.values())) == 0 and slow == 2, "502 was not cheap, so it is not counted"
    # With that setting off they stay in, tagged "slow seller".
    g.MagpieDB.settings.skipSlow = False
    found, slow = ns.Scanner.Evaluate(g.rows)
    found = list(found.values())
    assert len(found) == 2 and all(d.slow for d in found) and slow == 2
    # A slow seller shown that way still checks through to Buy.
    g.fire("AUCTION_HOUSE_SHOW")
    lua.execute("ah.items[9000] = { { auctionID = 31, buyoutAmount = 30000, quantity = 1 } }")
    slowRow = found[0]
    assert ns.UI.Click(slowRow) is True
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", slowRow.itemKey)
    assert slowRow.stage == "ready" and ns.UI.ButtonLabel(slowRow).startswith("Buy"), (slowRow.stage, slowRow.note)
    ns.Buy.Reset()
    g.MagpieDB.settings.skipSlow = True


def test_selling(files):
    """Relisting help: price suggestions and one post per click."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}",
            versions = "818:501,900000,14,0,0,0,300" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    g.output()
    count = lambda name: len(list(g.calls(name).values()))
    assert ns.settings.directPost is False, "the game's own Post button does the posting by default"
    ns.settings.directPost = True

    assert ns.Sell.VersionFromLink("|cff1eff00|Hitem:818::::::::20:0::1:1:501:::|h[x]|h|r") == 501
    assert ns.Sell.VersionFromLink("|Hitem:3041::::::::1:1484:::::::::|h[y]|h") is None
    assert ns.Sell.VersionFromLink(None) is None

    suggest = lambda value, low: ns.Sell.Suggest(lua.eval(f"{{ marketValue = {value}, min = {low} }}"))
    assert suggest(100000, 0) == 100000, "nothing listed: the usual price"
    assert suggest(100000, 90000) == 89900, "just under a nearby lowest listing, in whole silver"
    assert suggest(100000, 120000) == 119900, "and under a higher one"
    assert suggest(13, 32) == 100, "never below 1s: the game drops copper prices"
    assert suggest(100000, 40000) == 100000, "a dumped listing is not chased down"
    assert suggest(100000, 90050) == 89900 and suggest(123456, 0) == 123400

    lua.execute("""bags[0] = {
        { itemID = 2589, stackCount = 5, isBound = false },
        { itemID = 2447, stackCount = 20, isBound = false },
        { itemID = 1210, stackCount = 1, isBound = true },
        { itemID = 818, stackCount = 1, isBound = false, hyperlink = "|Hitem:818::::::::20:0::1:1:501:::|h[x]|h" },
    }""")
    g.slash("sell")
    text = g.output()
    assert "3 things you could post" in text and "[Linen" not in text, text
    found = ns.Sell.List()
    assert [(e.itemID, e.quantity, e.price) for e in found.values()] == [
        (818, 1, 900000), (2589, 5, 100000), (2447, 20, 2000)], "bound items are skipped"
    assert found[1].exact and ns.Sell.ButtonLabel(found[2]) == "Post 50g 00s 00c"
    assert "Linen Cloth x5  post at 10g 00s 00c each" in ns.Sell.RowText(found[2])

    assert ns.Sell.Post(found[2])[1] == "open the auction house first"
    g.fire("AUCTION_HOUSE_SHOW")
    assert count("PostItem") == 0 and count("PostCommodity") == 0, "looking at the bags posts nothing"

    # The window's Sell view lists the same things; one click posts one stack.
    assert ns.UI.SetMode("sell") == "sell" and "3 things in your bags" in ns.UI.StatusLine()
    assert ns.Sell.Post(ns.Sell.List()[2]) is True
    sent = list(g.calls("PostItem").values())
    assert len(sent) == 1 and sent[0].args[1] == "bag0slot1" and sent[0].args[2] == 2
    assert sent[0].args[3] == 5 and sent[0].args[4] is None and sent[0].args[5] == 100000
    entry = ns.Sell.List()[2]
    assert entry.stage == "sent" and ns.Sell.ButtonLabel(entry) is None
    g.output()
    g.fire("AUCTION_HOUSE_AUCTION_CREATED", 999)
    assert entry.stage == "posted" and "posted" in g.output()

    # Stackable goods, with the player's own price and the game's confirmation.
    g.slash("post 3 0.5")
    herb = ns.Sell.List()[3]
    assert herb.stage == "confirm" and herb.price == 5000 and "confirmation" in g.output()
    assert count("PostCommodity") == 1 and count("ConfirmPostCommodity") == 0
    g.slash("post 3")
    confirm = list(g.calls("ConfirmPostCommodity").values())
    assert len(confirm) == 1 and confirm[0].args[3] == 20 and confirm[0].args[4] == 5000
    assert herb.stage == "sent"

    # An item that moved since the list was made is not posted.
    lua.execute("bags[0][4] = nil")
    g.slash("post 1")
    assert "no longer in that bag slot" in g.output() and count("PostItem") == 1
    g.slash("post 9")
    assert "no item with that number" in g.output()

    # The game's answers to a post, every one of them said in chat.
    lua.execute("runTimers = false; timers = {}; C_Timer.After = function(s, fn) timers[#timers + 1] = fn end")
    ns.Sell.Refresh()
    cloth = [e for e in ns.Sell.List().values() if e.itemID == 2589][0]
    result = ns.Sell.Post(cloth)
    assert result is True and cloth.stage == "sent" and "posting" in g.output(), (result, cloth.stage, cloth.note)
    assert ns.UI.TabCells.sell(cloth).name.startswith("Linen Cloth")
    g.fire("AUCTION_HOUSE_POST_WARNING")
    assert cloth.stage == "confirm" and "wants a confirmation" in g.output()
    posted = count("PostItem")
    assert ns.Sell.Post(cloth) is True and cloth.stage == "sent" and count("ConfirmPostItem") == 1
    assert count("PostItem") == posted, "the confirmation posts nothing new"
    g.fire("AUCTION_HOUSE_SHOW_ERROR", 7)
    assert cloth.stage == "failed" and "could not post" in g.output() and "error 7" in cloth.note
    # No answer at all: said after a few seconds instead of waiting forever.
    assert ns.Sell.Post(cloth) is True and cloth.stage == "sent"
    g.output()
    lua.execute("timers[#timers]()")
    assert cloth.stage == "failed" and "did not answer" in g.output()
    # Then the button hands the item to the game's own Sell page instead.
    assert ns.Sell.ButtonLabel(cloth) == "Sell tab"
    lua.execute("AuctionHouseFrame = AuctionHouseFrame or {}; postItems = {}; function AuctionHouseFrame:SetPostItem(location) postItems[#postItems + 1] = location end")
    posts = count("PostItem")
    assert ns.Sell.Post(cloth) is True and count("PostItem") == posts and g.postItems[1] == "bag0slot1"
    assert "on the game's Sell page" in g.output()
    cloth.fallback, cloth.handed, cloth.handedAt, cloth.stage = None, None, None, "failed"
    # A busy auction house, an error line and a blocked call are each said plainly.
    lua.execute("C_AuctionHouse.IsThrottledMessageSystemReady = function() return false end")
    assert "busy" in ns.Sell.Post(cloth)[1]
    lua.execute("C_AuctionHouse.IsThrottledMessageSystemReady = function() return true end")
    g.slash("postdebug")
    g.output()
    assert ns.Sell.Post(cloth) is True
    text = g.output()
    assert "post debug: PostItem(location, 2, 5, nil, 100000) -> true, nil" in text, text
    g.fire("UI_ERROR_MESSAGE", 51, "Item is locked")
    assert cloth.stage == "failed" and "the game said: Item is locked" in cloth.note
    assert "post debug: UI_ERROR_MESSAGE 51 Item is locked" in g.output()
    g.slash("postdebug")
    assert ns.Sell.Post(cloth) is True
    g.fire("ADDON_ACTION_BLOCKED", "Magpie", "C_AuctionHouse.PostItem()")
    assert cloth.stage == "failed" and "blocked Magpie" in cloth.note and ns.Sell.ButtonLabel(cloth) == "Sell tab"
    cloth.fallback, cloth.handed, cloth.handedAt, cloth.stage = None, None, None, "failed"
    lua.execute("C_AuctionHouse.IsThrottledMessageSystemReady = nil")

    # By default a click hands the item, priced, to the game's own Sell page.
    ns.settings.directPost = False
    lua.execute("""filled = {}
        AuctionHouseFrame.ItemSellFrame = { PriceInput = {}, QuantityInput = {} }
        function AuctionHouseFrame.ItemSellFrame.PriceInput:SetAmount(v) filled.price = v end
        function AuctionHouseFrame.ItemSellFrame.QuantityInput:SetQuantity(v) filled.quantity = v end""")
    cloth.stage = "found"
    assert ns.Sell.ButtonLabel(cloth) == "Sell " + ns.FormatMoney(cloth.total)
    posts = count("PostItem")
    g.output()
    assert ns.Sell.Post(cloth) is True and count("PostItem") == posts, "Magpie itself posts nothing"
    assert g.filled.price == cloth.price and g.filled.quantity is None, "only the price is filled"
    sends = len(list(g.ah.calls.values()))
    assert ns.Sell.Post(cloth) is True and len(list(g.ah.calls.values())) == sends, "a second click sends nothing"
    assert "press the game's Post button" in g.output() and ns.Sell.ButtonLabel(cloth) == "Sell tab"
    g.fire("AUCTION_HOUSE_AUCTION_CREATED", 1001)
    assert cloth.stage == "posted"
    ns.settings.directPost = True
    cloth.handed, cloth.handedAt, cloth.stage = None, None, "failed"
    # No event, but the stack left the bag: it went up.
    assert ns.Sell.Post(cloth) is True and cloth.stage == "sent"
    lua.execute("saved = bags[0][1]; bags[0][1] = nil; timers[#timers]()")
    assert cloth.stage == "posted" and "posted" in g.output()
    lua.execute("bags[0][1] = saved")
    cloth.stage = "failed"
    # A later answer to an earlier post does not touch a newer one.
    assert ns.Sell.Post(cloth) is True
    lua.execute("timers[1]()")
    assert cloth.stage == "sent"
    g.fire("AUCTION_HOUSE_AUCTION_CREATED", 1000)
    assert cloth.stage == "posted"
    lua.execute("runTimers = false; C_Timer.After = function(_, fn) if runTimers then fn() end end")

    # Bags changing while the Sell tab is up list them again.
    assert ns.UI.Mode() == "sell" and ns.UI.IsShown()
    before = len(list(ns.Sell.List().values()))
    lua.execute("bags[0][1] = nil")
    g.fire("BAG_UPDATE_DELAYED")
    after = [e.itemID for e in ns.Sell.List().values()]
    assert len(after) == before - 1 and 2589 not in after, (before, after)
    assert ns.UI.SetMode("deals") == "deals"


def test_graph(files):
    """Daily prices from the price file, drawn as bars with lines across."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}",
            historyDays = "12-01,12-02,12-03,12-04",
            history = "2589,100000,,90000,110000;818,5000;6000,1,2" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    history = ns.Data.History(2589)
    assert list(history.days.values()) == ["12-01", "12-02", "12-03", "12-04"]
    assert list(history["values"].values()) == [100000, False, 90000, 110000]
    assert ns.Data.History(818) is None, "one day is not a history"
    assert ns.Data.History(424242) is None
    assert list(ns.Data.History(6000)["values"].values()) == [1, 2, False, False]

    layout = ns.Graph.Layout(2589, lua.eval("{ price = 40000, average = 100000 }"))
    bars = list(layout.bars.values())
    assert layout.count == 4 and bars[1] == 0 and bars[3] == max(bars), bars
    assert layout.lines.price < layout.lines.average and layout.first == "12-01" and layout.last == "12-04"
    assert ns.Graph.Layout(424242) is None
    assert ns.Graph.Show(g.UIParent, 2589, lua.eval("{ now = 95000 }")) is True and ns.Graph.IsShown()
    assert ns.Graph.Show(g.UIParent, 424242) is False and not ns.Graph.IsShown()

    # Every tab's row cells come out for a typical row.
    cells = ns.UI.TabCells
    assert "Sold" in cells.auctions(lua.eval("{ itemID = 2589, quantity = 2, unit = 5000, lowest = 0, usual = 0, sold = true }")).status
    undercut = cells.auctions(lua.eval("{ itemID = 2589, quantity = 1, unit = 5000, lowest = 4000, usual = 6000, undercut = true, timeLeft = 7200 }"))
    assert "Undercut" in undercut.status and "2 h left" in undercut.status and undercut.lowest == "40s 00c"
    craft = cells.craft(lua.eval("{ itemID = 2589, amount = 1, cost = 100, income = 300, profit = 200, extras = 1, profession = 'Tailoring' }"))
    assert craft.profit == "|cff40e0402s 00c|r" and "+1 not on AH" in craft.name
    sale = cells.profit(lua.eval("{ itemID = 2589, quantity = 1, net = 9000, t = clock - 7200 }"))
    assert sale.profit == "-" and "not seen" in sale.cost and sale.when == "2 h ago"
    shop = cells.shop(lua.eval("{ itemID = 2589, want = 3, quantity = 3, listed = 0, reference = 100000, stage = 'found' }"))
    assert shop.want == "3" and shop.price == "-" and shop.average == "10g 00s"


def test_layout(files):
    """Every tab's columns end before the row's buttons start."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    geometry = ns.UI.Geometry
    button_start = 12 + (geometry.width - 24 - geometry.scroll - 6) - geometry.button
    for name, layout in ns.UI.Layouts.items():
        widths = [column.width for column in layout.values()]
        columns_end = 12 + geometry.rowHeight + 2 + sum(widths) + 6 * (len(widths) - 1)
        # The Sell tab also has - and + buttons left of its button.
        limit = button_start - (42 if name == "sell" else 0)
        assert columns_end + 6 <= limit, (name, columns_end, limit)
        assert list(layout.values())[0].key == "name", name
    assert len(list(ns.UI.Layouts.deals.values())) == 8, "one Off column"
    assert sorted(ns.UI.Layouts.keys()) == ["auctions", "craft", "deals", "profit", "sell", "shop"]

def test_polish(files):
    """Minimap button, settings menu, skip list, deal sound, tooltips,
    columns and sorting, the remembered position, the watch list and crafting."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute("""
        Minimap = CreateFrame("Frame")
        sounds, flashes, hooks = 0, {}, {}
        coins = 0
        function PlaySound(id, channel)
            if channel == "SFX" then coins = coins + 1 else sounds = sounds + 1 end
        end
        UIErrorsFrame = { AddMessage = function(_, text) flashes[#flashes + 1] = text end }
        Enum.TooltipDataType = { Item = 0 }
        TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) hooks[#hooks + 1] = fn end }
        C_Item.GetItemQualityByID = function(id) if id == 2589 then return 2 end end
        tip = { lines = {} }
        function tip:AddDoubleLine(left, right) self.lines[#self.lines + 1] = left .. "=" .. right end
    """)
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}",
            sales = "2589,500;818,10;6000,20;2996,300;2570,40" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    g.output()
    settings = g.MagpieDB.settings

    # The minimap button: left-click opens settings, right-click the window.
    assert ns.MinimapButton.Update() is True
    x, y = ns.MinimapButton.Offset(0)
    assert round(x) == 82 and round(y) == 0, "a minimap of unknown size counts as 140 wide"
    lua.execute("function Minimap:GetWidth() return 200 end")
    x, y = ns.MinimapButton.Offset(90)
    assert round(x) == 0 and round(y) == 112, "the button sits outside the minimap's edge"
    assert not ns.Settings.IsShown() and not ns.UI.IsShown()
    ns.MinimapButton.Click("LeftButton")
    assert ns.Settings.IsShown() and not ns.UI.IsShown()
    ns.MinimapButton.Click("RightButton")
    assert ns.UI.IsShown()
    ns.MinimapButton.Click("LeftButton")
    assert not ns.Settings.IsShown()
    g.slash("settings")
    assert ns.Settings.IsShown()

    # The menu's buttons change the same settings as the chat command.
    assert "no setting called discount" in str(ns.Settings.Step("discount", 1)), "no Discount needed setting"
    assert not any(o.name == "discount" for o in ns.Options.values())
    assert "profit is now 90s" in ns.Settings.Step("profit", -1), "10 silver steps under 1g"
    for _ in range(12):
        ns.Settings.Step("profit", -1)
    assert settings.minProfit == 0, "steps stop at the lowest allowed value"
    # Typing a value: money in any of the usual spellings, and under 1g.
    assert ns.ParseMoney("50s") == 5000 and ns.ParseMoney("1g 20s 5c") == 12005
    assert ns.ParseMoney("0.5") == 5000 and ns.ParseMoney("2") == 20000 and ns.ParseMoney("75 copper") == 75
    assert ns.ParseMoney("1g20s") == 12000 and ns.ParseMoney("lots") is None and ns.ParseMoney("5s x") is None
    assert ns.Settings.Type("profit", "35s")[0] is True and settings.minProfit == 3500
    assert ns.Settings.Type("spend", "80s")[0] is True and settings.maxSpendPerItem == 8000
    assert ns.Settings.Type("spend", "0")[0] is False and settings.maxSpendPerItem == 8000
    assert ns.Settings.Type("spend", "banana")[0] is False
    assert ns.Settings.Type("discount", "55%")[0] is False
    assert ns.Settings.Type("spend", "50")[0] is True and settings.maxSpendPerItem == 500000
    assert ns.Settings.Type("profit", "0")[0] is True
    # A typed value is kept when the box is left without pressing Enter,
    # and dropped when Escape is pressed.
    box = ns.Settings.boxes[1]
    lua.execute("""
        local box = ns.Settings.boxes[1]
        function box:GetText() return self.label end
        function box:ClearFocus() self.scripts.OnEditFocusLost(self) end
    """)
    box.scripts.OnEditFocusGained(box)
    box.label = "65s"
    box.scripts.OnEditFocusLost(box)
    assert settings.minProfit == 6500 and box.label == "0" and ns.Settings.boxes[2].label == "65"
    assert box.coin is not None and ns.Settings.boxes[2].coin is not None, "each box has its coin"
    # Gold and silver in boxes of their own: a plain number is that coin.
    lua.execute("""
        local silver = ns.Settings.boxes[2]
        function silver:GetText() return self.label end
    """)
    silverBox = ns.Settings.boxes[2]
    box.scripts.OnEditFocusGained(box)
    box.label = "8"
    box.scripts.OnEditFocusLost(box)
    assert settings.minProfit == 86500 and box.label == "8" and silverBox.label == "65"
    silverBox.scripts.OnEditFocusGained(silverBox)
    silverBox.label = "50"
    silverBox.scripts.OnEditFocusLost(silverBox)
    assert settings.minProfit == 85000
    silverBox.scripts.OnEditFocusGained(silverBox)
    silverBox.label = ""
    silverBox.scripts.OnEditFocusLost(silverBox)
    assert settings.minProfit == 80000, "an emptied silver box is no silver"
    assert ns.Settings.MoneyFromPart("silver", "8g50", 0) == 85000
    ns.Settings.Type("profit", "65s")
    box.scripts.OnEditFocusGained(box)
    box.scripts.OnEditFocusLost(box)
    assert settings.minProfit == 6500, "leaving the box untouched changes nothing"
    box.scripts.OnEditFocusGained(box)
    box.label = "9"
    box.scripts.OnEscapePressed(box)
    assert settings.minProfit == 6500 and box.label == "0", "Escape drops what was typed"
    lua.execute("local b = ns.Settings.boxes[2]; function b:ClearFocus() self.scripts.OnEditFocusLost(self) end")
    silverBox.scripts.OnEditFocusGained(silverBox)
    silverBox.label = "0"
    silverBox.scripts.OnEnterPressed(silverBox)
    assert settings.minProfit == 0
    slider = ns.Settings.sliders.sales
    before = settings.minSalesPerDay
    slider.scripts.OnValueChanged(slider, 33, False)
    assert settings.minSalesPerDay == before, "only the player dragging the slider changes the setting"

    # Fewest sales a day: a slider from 0 to 50 in tenths, and a box.
    slider = ns.Settings.sliders.sales
    slider.scripts.OnValueChanged(slider, 2.34)
    assert abs(settings.minSalesPerDay - 2.3) < 1e-9
    slider.scripts.OnValueChanged(slider, 80)
    assert settings.minSalesPerDay == 50
    assert ns.Settings.Type("sales", "50.1")[0] is False and ns.Settings.Type("sales", "0.3")[0] is True
    assert settings.minSalesPerDay == 0.3
    assert ns.Settings.sliders.profit is None, "only the sales setting has a slider"
    assert ns.Settings.Flip("showMinimap") is False and ns.MinimapButton.Update() is False
    assert ns.Settings.Flip("showMinimap") is True
    ns.ResetOptions()
    assert settings.maxPriceRatio is None and settings.minProfit == 10000

    # Tooltips get Magpie's numbers, unless switched off.
    assert ns.Tooltip.hooked and len(list(g.hooks.values())) == 1
    lines = [tuple(line.values()) for line in ns.Tooltip.Lines(2589).values()]
    assert lines == [("Magpie value", "10g 00s 00c"), ("Lowest listed", "4g 00s 00c"),
                     ("Sells", "50.0 a day")], lines
    assert len(list(ns.Tooltip.Lines(424242).values())) == 0
    # What was paid: the average of the units still unsold, else the latest price.
    lua.execute("""MagpieDB.ledger = {
        { t = clock, itemID = 2589, quantity = 2, cost = 80000, value = 100000, kind = "market" },
        { t = clock, itemID = 2589, quantity = 1, cost = 50000, value = 100000, kind = "outside" },
        { t = clock, itemID = 424242, quantity = 4, cost = 2000, value = 0, kind = "outside", left = 0 },
    }""")
    lines = [tuple(line.values()) for line in ns.Tooltip.Lines(2589).values()]
    assert lines[1] == ("You paid", "4g 33s 33c each (3 unsold)"), lines
    assert [tuple(l.values()) for l in ns.Tooltip.Lines(424242).values()] == [("Last bought for", "5s 00c each")]
    g.MagpieDB.ledger = lua.table()
    g.hooks[1](g.tip, lua.eval("{ id = 2589 }"))
    assert list(g.tip.lines.values())[0] == "Magpie value=10g 00s 00c"
    settings.tooltipPrices = False
    g.hooks[1](g.tip, lua.eval("{ id = 2589 }"))
    assert len(list(g.tip.lines.values())) == 3, "no lines are added when the setting is off"

    # A scan that finds deals plays a sound and flashes a line, once.
    g.fire("AUCTION_HOUSE_SHOW")
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 40000, totalQuantity = 3 },
        { itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 0 }, minPrice = 60000, totalQuantity = 1 },
        { itemKey = { itemID = 6000, itemLevel = 1, itemSuffix = 0 }, minPrice = 30000, totalQuantity = 1 },
        { itemKey = { itemID = 1210, itemLevel = 1, itemSuffix = 0 }, minPrice = 90000, totalQuantity = 9 },
    }""")

    def scan():
        g.slash("scan")
        g.page(), g.page()
        return [d.itemID for d in ns.Scanner.Deals().values()]

    assert scan() == [818, 2589, 6000]
    assert g.sounds == 1 and list(g.flashes.values()) == ["Magpie: 3 deals found"]
    assert g.coins == 1, "a soft coin sound when a page adds deals mid-scan"
    lua.execute("local t = GetTime; GetTime = function() return t() + 5 end")
    settings.dealCoinSound = False
    scan()
    assert g.coins == 1 and g.sounds == 2, "coin off: only the end-of-scan sound"
    settings.dealCoinSound = True
    lua.execute("local t = GetTime; GetTime = function() return t() + 5 end")
    settings.dealSound = False
    scan()
    assert g.sounds == 2 and g.coins == 1, "no sound at all when the deal sound is off"
    settings.dealSound = True

    # Junk: grey items and white weapons and armour are left out, unless
    # the setting is off. Other white goods and better gear stay.
    lua.execute("""
        local quality = { [818] = 0, [6000] = 1, [2589] = 1 }
        local class = { [6000] = 2, [2589] = 7 }
        C_Item.GetItemQualityByID = function(id) return quality[id] end
        C_Item.GetItemInfoInstant = function(id) return id, "", "", "", 1, class[id], 0 end
    """)
    assert ns.Scanner.IsJunk(818) and ns.Scanner.IsJunk(6000) and not ns.Scanner.IsJunk(2589)
    assert not ns.Scanner.IsJunk(424242), "an item the game has not described yet is kept"
    # Weapons and armour of unknown quality: the auction house's own item
    # info decides, and without it they are left out.
    lua.execute("""C_Item.GetItemInfoInstant = function(id)
        local class = { [6000] = 2, [2589] = 7, [7777] = 4, [7778] = 2 }
        return id, "", "", "", 1, class[id], 0 end
        C_AuctionHouse.GetItemKeyInfo = function(key) if key.itemID == 7778 then return { quality = 2 } end end""")
    assert ns.Scanner.IsJunk(7777, lua.eval("{ itemID = 7777 }"))
    assert not ns.Scanner.IsJunk(7778, lua.eval("{ itemID = 7778 }"))
    lua.execute("C_AuctionHouse.GetItemKeyInfo = nil")
    assert scan() == [2589]
    settings.skipJunk = False
    assert scan() == [818, 2589, 6000]
    settings.skipJunk = True
    lua.execute("C_Item.GetItemQualityByID = function(id) if id == 2589 then return 2 end end; C_Item.GetItemInfoInstant = nil")

    # The screen flash: two fading pulses, then it hides itself.
    flashing = lua.eval("""function()
        local found = {}
        for _, f in ipairs(frames) do if f.scripts.OnUpdate and rawget(f, 'autoScan') ~= true and not rawget(f, 'magpieScanner') then found[#found + 1] = f end end
        return found
    end""")
    glow = list(flashing().values())
    assert len(glow) == 1 and glow[0].shown, "the scan that found deals flashed"
    assert ns.Skin.FlashAlpha(0) == 0.55 and 0 < ns.Skin.FlashAlpha(1.2) < 0.55
    assert ns.Skin.FlashAlpha(1.6) == 0 and ns.Skin.FlashAlpha(-1) == 0
    glow[0].scripts.OnUpdate(glow[0], 1.0)
    assert glow[0].shown
    glow[0].scripts.OnUpdate(glow[0], 1.0)
    assert not glow[0].shown and len(list(flashing().values())) == 0
    settings.dealFlash = False
    scan()
    assert len(list(flashing().values())) == 0, "no flash when the setting is off"
    settings.dealFlash = True

    # Columns, quality colour and click-to-sort.
    cells = ns.UI.Cells(ns.Scanner.Deals()[2])
    assert cells.name == "|cff1eff00Linen Cloth|r" and cells.price == "4g 00s"
    assert cells.average == "10g 00s" and cells.now == "-" and cells.discount == "60%" and cells.sold == "50"
    assert cells.profit == "|cff40e040" + "5g 50s" + "|r"
    assert ns.ShortMoney(123456) == "12g 34s" and ns.ShortMoney(250) == "2s 50c" and ns.ShortMoney(7) == "7c"
    order = lambda: [d.itemID for d in ns.Scanner.Deals().values()]
    assert tuple(ns.UI.SortBy("price")) == ("price", True) and order() == [818, 2589, 6000]
    assert tuple(ns.UI.SortBy("price")) == ("price", False) and order() == [6000, 2589, 818]
    ns.UI.SortBy("sold")
    assert order() == [2589, 6000, 818]
    ns.UI.SortBy("name")
    assert order() == [6000, 818, 2589], "A to Z: item 6000, item 818, Linen Cloth"
    assert scan() == [6000, 818, 2589] and ns.UI.Sorted()[0] == "name", "the sort stays on for a new scan"
    assert g.MagpieDB.dealSort.key == "name", "and is kept between sessions"
    assert "UI-SortArrow" in ns.UI.SortMark("name") and ":46:184:204|t" in ns.UI.SortMark("name")
    assert ":110:110:110|t" in ns.UI.SortMark("price"), "every other heading shows a dim arrow"
    ns.UI.SortBy("name")
    assert tuple(ns.UI.SortBy("name")) == (None, None) and order() == [818, 2589, 6000], "third click: best first"
    assert g.MagpieDB.dealSort is None and scan() == [818, 2589, 6000]

    # Scrolling: the wheel and the scroll bar both move the list, within its ends.
    assert ns.UI.ScrollTo(5) == 0, "three deals fit, so there is nothing to scroll"
    lua.execute("""for i = 1, 20 do
        ah.browse[#ah.browse + 1] = { itemKey = { itemID = 2589, itemLevel = 100 + i, itemSuffix = 0 },
            minPrice = 40000 + i, totalQuantity = 1 }
    end""")
    g.slash("scan")
    for _ in range(12):
        g.page()
    assert len(order()) == 23
    assert ns.UI.ScrollTo(4) == 4 and ns.UI.ScrollTo(99) == 11 and ns.UI.ScrollTo(-3) == 0
    lua.execute("for i = 1, 20 do table.remove(ah.browse) end")
    assert scan() == [818, 2589, 6000] and ns.UI.Offset() == 0

    # Magpie draws its own flat buttons; the action button can be highlighted.
    button = ns.Skin.Button(g.UIParent, 50)
    assert button.IsPrimary() is False
    button.SetPrimary(button, True)
    assert button.IsPrimary() is True

    # The window remembers where it was dragged to.
    assert ns.UI.RestorePosition() is False
    lua.execute('MagpieDB.window = { point = "TOPLEFT", relativePoint = "TOPLEFT", x = 40, y = -60 }')
    assert ns.UI.RestorePosition() is True

    # The skip list: right-click or /magpie skip hides an item for good.
    g.output()
    g.slash("skip 2")
    assert "will not be flagged again" in g.output()
    assert order() == [818, 6000] and ns.Scanner.SkippedCount() == 1
    assert scan() == [818, 6000], "skipped items stay away on later scans"
    g.slash("skip")
    assert "1 items are skipped" in g.output()

    # The watch list flags an item at the player's own price, skipped or not.
    g.slash("watch 1210 9.5")
    assert "watching" in g.output() and g.MagpieDB.watch[1210] == 95000
    g.slash("watch 2589 4")
    g.slash("watch nonsense")
    assert "usage: /magpie watch" in g.output()
    assert scan() == [1210, 2589, 818, 6000], "watched items come first, nearest their target last"
    watched = ns.Scanner.Deals()[1]
    assert watched.kind == "watch" and watched.target == 95000 and watched.profit == 95000 - 90000
    assert "on your watch list at 9g 50s 00c" in ns.UI.RowText(watched)
    assert "(watched)" in ns.UI.Cells(watched).name
    # Checking it uses the target, not the usual discount rule.
    lua.execute("ah.items[1210] = { { auctionID = 5, buyoutAmount = 94000, quantity = 1 } }")
    assert ns.Buy.Check(watched) is True
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", watched.itemKey)
    assert watched.stage == "ready" and watched.cost == 94000
    lua.execute("ah.items[1210] = { { auctionID = 6, buyoutAmount = 96000, quantity = 1 } }")
    watched.stage = "found"
    ns.Buy.Check(watched)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", watched.itemKey)
    assert watched.stage == "failed", "over the target and not a normal deal either"
    g.slash("watch")
    assert "2 watched items" in g.output()
    g.slash("unwatch 1210")
    assert "no longer watching" in g.output()
    g.slash("skip clear")
    g.slash("watch clear")
    assert scan() == [818, 2589, 6000]

    # Crafting flips. 2996 and 2570 are not in the price file yet.
    g.output()
    assert len(list(ns.Crafting.Professions().values())) >= 8, "the shipped recipe list loads"
    lua.execute("MagpieRecipes = nil")
    g.slash("craft")
    assert "no recipe list yet" in g.output()
    assert ns.UI.SetMode("craft") == "craft" and "No recipe list yet" in ns.UI.StatusLine()
    lua.execute("""MagpieRecipes = { version = 1, generated = clock, professions = {
        { id = 197, name = "Tailoring", count = 3,
          recipes = "2359,6000,1,2589:2;2360,818,2,6000:1,2320:1;2361,1210,1,5000:3" },
        { id = 185, name = "Cooking", count = 1, recipes = "1535,2589,1,2447:10" },
    } }""")
    g.slash("craft")
    assert "pick your professions" in g.output()
    g.slash("craft tail on")
    assert "Tailoring is now tracked" in g.output() and g.MagpieDB.professions[197] is True
    crafts = list(ns.Crafting.List().values())
    # 2360: one item 6000 at 3g 50s makes two of 818 (19g each after the cut).
    # 2359: two cloth at 4g 50s make one 6000 (9g 50s): too thin. 2361: its material is not listed.
    assert [c.recipe for c in crafts] == [2360], [c.recipe for c in crafts]
    best = crafts[0]
    assert best.cost == 35000 and best.income == 380000 and best.profit == 345000 and best.extras == 1
    text = ns.Crafting.RowText(best)
    assert "materials 3g 50s 00c, sells for 38g 00s 00c, profit 34g 50s 00c (makes 2)" in text
    assert "plus 1 material not on the auction house [Tailoring]" in text, text
    assert "1x" in ns.Crafting.MaterialsText(best) and "3g 50s 00c" in ns.Crafting.MaterialsText(best)
    recipe = lambda text: lua.eval(text)
    assert ns.Crafting.Evaluate(recipe(
        "{ itemID = 818, amount = 1, reagents = { { itemID = 5000, count = 3 } } }"))[1] == "materials not listed"
    assert ns.Crafting.Evaluate(recipe(
        "{ itemID = 6000, amount = 1, reagents = { { itemID = 2589, count = 2 } } }"))[1] == "not enough profit"
    assert ns.Crafting.Evaluate(recipe(
        "{ itemID = 818, amount = 1, reagents = { { itemID = 2320, count = 2 } } }"))[1] == "materials not on the auction house"
    assert ns.Crafting.Evaluate(recipe("{ itemID = 424242, amount = 1, reagents = {} }"))[1] == "no price history"
    g.slash("craft")
    text = g.output()
    assert "1 recipes worth crafting" in text and "[item 818]" not in text and "item 818" in text, text
    assert ns.UI.SetMode("craft") == "craft" and "1 recipes worth crafting" in ns.UI.StatusLine()
    g.slash("craft cooking on")
    assert ns.Crafting.TrackedCount() == 2
    g.slash("craft tailoring off")
    assert len(list(ns.Crafting.List().values())) == 1, "ten herbs at 6s make cloth worth 9g 50s"
    g.slash("craft fishing on")
    assert "no profession called fishing" in g.output()
    assert ns.UI.SetMode("deals") == "deals"


def test_shop_and_auctions(files):
    """Shopping lists and search, crafting shopping, my auctions, sales
    tracking and the posting options."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    g.output()
    count = lambda name: len(list(g.calls(name).values()))
    rows = lambda: list(ns.Shop.Entries().values())

    # Building a list from chat.
    g.slash("list add 2447 20 0.06")
    assert "20 wanted at 6s 00c or less" in g.output()
    g.slash("list add |cffffffff|Hitem:1210::::|h[Some Thing]|h|r")
    g.slash("list add 4306 2")
    g.slash("list")
    text = g.output()
    assert "Using Shopping" in text and "x20 at 6s 00c or less" in text and "x2" in text, text
    assert [(i.itemID, i.want, i.max) for i in ns.Shop.Items().values()] == [
        (1210, 1, None), (2447, 20, 600), (4306, 2, None)]
    g.slash("list remove 4306")
    assert "removed" in g.output()

    ns.UI.Show()
    assert ns.UI.SetMode("shop") == "shop" and "List Shopping: 2 items" in ns.UI.StatusLine()
    gear, herb = rows()
    assert gear.itemID == 1210 and herb.kind == "shop" and herb.want == 20 and herb.target == 600
    assert "want 20 at 6s 00c or less, lowest listed 5s 00c, usual 20s 00c" in ns.Shop.RowText(herb)
    assert ns.UI.ButtonLabel(herb) == "Check"
    assert ns.UI.Click(herb)[1] == "open the auction house first"
    g.fire("AUCTION_HOUSE_SHOW")

    # Stackable goods: only units at or under the player's price, up to the amount wanted.
    lua.execute("""ah.commodities[2447] = {
        { unitPrice = 500, quantity = 8 }, { unitPrice = 600, quantity = 5 },
        { unitPrice = 700, quantity = 100 } }""")
    assert ns.UI.Click(herb) is True and herb.stage == "checking"
    g.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    assert herb.stage == "ready" and herb.quantity == 13 and herb.cost == 8 * 500 + 5 * 600
    assert "only 13 of 20 at your price" in ns.Shop.RowText(herb)
    assert ns.UI.ButtonLabel(herb) == "Buy 70s 00c"
    ns.UI.Click(herb)
    g.fire("COMMODITY_PRICE_UPDATED", 538, 7000)
    assert herb.stage == "confirm" and count("ConfirmCommoditiesPurchase") == 0
    ns.UI.Click(herb)
    g.fire("COMMODITY_PURCHASE_SUCCEEDED")
    assert g.MagpieDB.lists.Shopping[2447].want == 7, "the list counts down what is still wanted"
    assert g.MagpieDB.ledger is None or len(list(g.MagpieDB.ledger.values())) == 0, "shopping stays out of the profit log"

    # A single item: the cheapest listing, with no price limit set.
    gear = rows()[0]
    lua.execute("""ah.items[1210] = { { auctionID = 9, buyoutAmount = 93000, quantity = 1 },
        { auctionID = 8, buyoutAmount = 91000, quantity = 1 } }""")
    ns.UI.Click(gear)
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", lua.eval("{ itemID = 1210, itemLevel = 37, itemSuffix = 4 }"))
    assert gear.stage == "ready" and gear.cost == 91000 and gear.auctionID == 8
    ns.UI.Click(gear)
    assert list(g.calls("PlaceBid").values())[0].args[1] == 8
    g.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 8)
    assert [r.itemID for r in rows()] == [2447], "a bought item comes off the list"

    # Over the player's price: nothing to buy.
    lua.execute("ah.commodities[2447] = { { unitPrice = 900, quantity = 50 } }")
    herb = rows()[0]
    ns.UI.Click(herb)
    g.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    assert herb.stage == "failed" and herb.note == "none at your price"

    # Search by name, then right-click a result onto the list.
    g.output()
    assert ns.Shop.Search("  ")[1] == "type part of an item's name first"
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 818, itemLevel = 20, itemSuffix = 0 }, minPrice = 150000, totalQuantity = 2 },
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 44000, totalQuantity = 70 },
    }""")
    g.slash("find linen")
    sent = list(g.calls("SendBrowseQuery").values())[-1].args[1]
    assert sent.searchString == "linen" and ns.Shop.Searching() == "linen"
    assert 'Searching for "linen"' in ns.UI.StatusLine()
    g.page("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Shop.View() == "search" and [r.itemID for r in rows()] == [818, 2589]
    assert not ns.Scanner.IsScanning() and len(list(ns.Scanner.Deals().values())) == 0, "a search is not a scan"
    assert "lowest listed 4g 40s 00c (70 listed), usual 10g 00s 00c" in ns.Shop.RowText(rows()[1])
    ns.Shop.RightClick(rows()[1])
    assert "added to the list Shopping" in g.output()
    ns.Shop.ShowList()
    assert [r.itemID for r in rows()] == [2447, 2589]
    ns.Shop.RightClick(rows()[0])
    assert [r.itemID for r in rows()] == [2589]

    # More than one list.
    g.slash("list use Raid night")
    assert ns.Shop.Active() == "Raid night" and len(rows()) == 0
    assert ns.Shop.Next() == "Shopping" and ns.Shop.Next() == "Raid night"
    g.slash("list delete Raid night")
    assert ns.Shop.Active() == "Shopping" and list(ns.Shop.Lists().values()) == ["Shopping"]

    # Crafting shopping: a recipe's materials become a shopping list.
    lua.execute("""MagpieRecipes = { version = 1, generated = clock, professions = {
        { id = 197, name = "Tailoring", count = 1, recipes = "2360,818,2,6000:3,2320:1" } } }""")
    g.slash("craft tailoring on")
    assert ns.UI.SetMode("craft") == "craft"
    craft = ns.UI.crafts[1]
    assert ns.Crafting.ButtonLabel(craft) == "Shop materials" and ns.Crafting.Shop(craft) is True
    assert ns.Shop.Active() == "Crafting"
    assert [(r.itemID, r.want) for r in rows()] == [(6000, 3)], "the vendor material has no auction price"
    g.slash("list delete Crafting")

    # My auctions: undercut ones first, sold ones recorded once, one cancel per click.
    lua.execute("""ah.owned = {
        { auctionID = 71, itemKey = { itemID = 2589 }, quantity = 10, buyoutAmount = 50000, status = 0, timeLeftSeconds = 40000 },
        { auctionID = 72, itemKey = { itemID = 1210 }, quantity = 1, buyoutAmount = 90000, status = 0, timeLeftSeconds = 1800 },
        { auctionID = 73, itemKey = { itemID = 818 }, quantity = 1, buyoutAmount = 200000, status = 1 },
    }""")
    lua.execute("MagpieDB.ledger = { { t = clock, itemID = 818, quantity = 1, cost = 60000, value = 200000, kind = 'market' } }")
    assert ns.UI.SetMode("auctions") == "auctions" and count("QueryOwnedAuctions") == 1
    assert "Asking the game" in ns.UI.StatusLine()
    g.fire("OWNED_AUCTIONS_UPDATED")
    mine = list(ns.Auctions.List().values())
    assert [(m.auctionID, m.sold, m.undercut) for m in mine] == [(73, True, False), (71, False, True), (72, False, False)]
    assert tuple(ns.Auctions.Counts()) == (3, 1, 1)
    assert "3 auctions: 1 undercut, 1 sold" in ns.UI.StatusLine()
    assert "sold for 20g 00s 00c each, gold in the mail" in ns.Auctions.RowText(mine[0])
    text = ns.Auctions.RowText(mine[1])
    assert "x10  yours 5g 00s 00c each, lowest listed 4g 00s 00c" in text and "(undercut)" in text and "11 h left" in text
    assert "30 min left" in ns.Auctions.RowText(mine[2]) and "undercut" not in ns.Auctions.RowText(mine[2])
    assert ns.Auctions.ButtonLabel(mine[0]) is None and ns.Auctions.ButtonLabel(mine[1]) == "Cancel"
    assert count("CancelAuction") == 0, "listing the auctions cancels nothing"
    assert ns.Auctions.Cancel(mine[0])[1] == "nothing to cancel"
    assert ns.Auctions.Cancel(mine[1]) is True and count("CancelAuction") == 1
    assert list(g.calls("CancelAuction").values())[0].args[1] == 71 and mine[1].stage == "cancelling"
    g.output()
    g.fire("AUCTION_CANCELED", 71)
    assert "cancelled your auction" in g.output() and tuple(ns.Auctions.Counts()) == (2, 0, 1)
    # The game says the same when a buyer takes one: that is a sale, not a cancel.
    g.fire("AUCTION_CANCELED", 72)
    text = g.output()
    assert "cancelled" not in text and "sold [" in text or "sold |H" in text, text
    # Seen selling: the gold is about an hour away, counted down.
    assert "gold in about 1h 00m" in text, text
    g.clock = g.clock + 1500
    assert "|cff40e040Sold|r, gold in about 35 min" == ns.UI.TabCells.auctions(mine[2]).status
    g.clock = g.clock + 2200
    assert "gold in the mail" in ns.Auctions.RowText(mine[2])
    g.clock = g.clock - 3700
    # When the game gives the time left on a sold auction, that is used as is.
    sold73 = lua.eval("{ auctionID = 99, itemID = 818, quantity = 1, unit = 1, sold = true, mailAt = clock + 600 }")
    assert ns.Auctions.MailText(sold73) == "gold in 10 min"
    assert tuple(ns.Auctions.Counts()) == (2, 0, 2)
    assert any(s.id == 72 for s in g.MagpieDB.sales.values())
    lua.execute("table.remove(MagpieDB.sales)")  # the checks below count from the owned list alone

    # Sales tracking: real income and profit, each sale counted once.
    lua.execute("ah.owned[3].timeLeftSeconds = 1200")
    g.fire("OWNED_AUCTIONS_UPDATED")
    assert ns.Auctions.MailText(list(ns.Auctions.List().values())[0]) == "gold in 20 min"
    sold = list(g.MagpieDB.sales.values())
    assert len(sold) == 1 and sold[0].id == 73 and sold[0].net == 190000 and sold[0].cost == 60000
    summary = ns.Ledger.SalesSummary()
    assert (summary.sales, summary.income, summary.flips, summary.profit) == (1, 190000, 1, 130000)
    assert ns.Ledger.Sold(74, 2589, 5, 50000) is True and ns.Ledger.SalesSummary().flips == 1
    g.slash("log")
    text = g.output()
    assert "all: 2 sold, income 23g 75s 00c, real profit 13g 00s 00c on 1 whose purchase was seen" in text, text

    # Profit tracker: a sale is matched to the oldest purchases still unsold.
    assert tuple(ns.Ledger.Holding()) == (0, 0)
    lua.execute("""
        MagpieDB.ledger[#MagpieDB.ledger + 1] = { t = clock, itemID = 2589, quantity = 10, cost = 20000, value = 5000, kind = 'market' }
        MagpieDB.ledger[#MagpieDB.ledger + 1] = { t = clock, itemID = 2589, quantity = 10, cost = 40000, value = 5000, kind = 'market' }
        MagpieDB.ledger[#MagpieDB.ledger + 1] = { t = clock, itemID = 7000, quantity = 4, cost = 400, value = 900, kind = 'vendor' }""")
    assert tuple(ns.Ledger.Holding()) == (20, 60000), "things bought to vendor are not waiting on a sale"
    assert ns.Ledger.Sold(75, 2589, 15, 150000) is True
    flip = list(g.MagpieDB.sales.values())[-1]
    assert flip.cost == 20000 + 5 * 4000 and flip.net == 142500
    assert tuple(ns.Ledger.Holding()) == (5, 20000)
    assert ns.Ledger.Sold(76, 2589, 6, 60000) is True
    assert list(g.MagpieDB.sales.values())[-1].cost is None, "only 5 of the 6 were bought through Magpie"
    assert tuple(ns.Ledger.Holding()) == (5, 20000)
    assert ns.UI.SetMode("profit") == "profit"
    shown = list(ns.UI.sales.values())
    assert [e.id for e in shown] == [76, 75, 74, 73], "newest first"
    assert "Linen Cloth x15  bought 4g 00s 00c, sold 14g 25s 00c after the cut, profit |cff40e040+10g 25s 00c|r" \
        == ns.Ledger.RowText(shown[1]), ns.Ledger.RowText(shown[1])
    assert "purchase not seen" in ns.Ledger.RowText(shown[0])
    status = ns.UI.StatusLine()
    assert "all |cff40e040+23g 25s 00c|r (2)" in status and "Holding 5 unsold, bought for 2g 00s 00c." in status, status
    assert ns.Ledger.ButtonLabel(shown[0]) is None
    g.slash("profit")
    assert ns.UI.Mode() == "profit"

    # Posting options: how many, how long, and the undercut.
    lua.execute("bags[0] = { { itemID = 2447, stackCount = 20, isBound = false }, { itemID = 1210, stackCount = 1, isBound = false } }")
    g.slash("set length 3")
    assert "length is now 24 hours" in g.output()
    g.slash("set undercut 10")
    assert "undercut is now 10%" in g.output()
    assert ns.Sell.Suggest(lua.eval("{ marketValue = 100000, min = 90000 }")) == 81000
    assert ns.UI.SetMode("sell") == "sell"
    herb = [e for e in ns.Sell.List().values() if e.itemID == 2447][0]
    assert herb.post == 20 and ns.Sell.Adjust(herb, -5) == 15 and ns.Sell.Adjust(herb, -99) == 1
    assert ns.Sell.Adjust(herb, 99) == 20 and ns.Sell.SetAmount(herb, 12) == 12
    assert "12 of 20  post at" in ns.Sell.RowText(herb) and herb.total == herb.price * 12
    ns.settings.directPost = True
    assert ns.Sell.Post(herb) is True
    ns.settings.directPost = False
    posted = list(g.calls("PostCommodity").values())[-1].args
    assert posted[2] == 3 and posted[3] == 12, "24 hours, twelve of the stack"
    expiry = lua.eval("""function(duration)
        ns.Auctions.Posted(990 + duration, 2589, 1, 100, duration)
        for _, mine in pairs(MagpieDB.characters) do
            for _, a in ipairs(mine.auctions) do
                if a.auctionID == 990 + duration then return a.expires - time() end
            end
        end
    end""")
    assert [expiry(d) for d in (1, 2, 3)] == [2 * 3600, 8 * 3600, 24 * 3600], "Forever lengths"
    g.slash("set defaults")
    assert g.MagpieDB.settings.postDuration == 2 and g.MagpieDB.settings.undercutPercent == 0
    assert ns.UI.SetMode("deals") == "deals"

    # Inside the auction house: a Magpie tab beside the game's tabs, the
    # window laid over the game's panels, and back on its own afterwards.
    g.fire("AUCTION_HOUSE_CLOSED")
    assert not ns.UI.IsShown() and not ns.UI.IsDocked()
    lua.execute("""
        AuctionHouseFrame = CreateFrame("Frame")
        AuctionHouseFrame.Tabs = { CreateFrame("Button"), CreateFrame("Button") }
        for _, tab in ipairs(AuctionHouseFrame.Tabs) do
            function tab:HookScript(what, fn) self.scripts[what] = fn end
        end
        parents = {}
    """)
    g.fire("AUCTION_HOUSE_SHOW")
    assert not ns.UI.IsShown(), "the game's Buy page stays in front until the Magpie tab is clicked"
    lua.execute("firstTab = ns.UI.AuctionTab()")
    tab = ns.UI.AuctionTab()
    tabs = list(g.AuctionHouseFrame.Tabs.values())
    assert tab and len(tabs) == 2, "the game's own list of tabs is left alone"
    assert lua.eval("ns.UI.AuctionTab().after == AuctionHouseFrame.Tabs[2]"), "after the last tab"
    tab.scripts.OnClick(tab)
    assert ns.UI.IsShown() and ns.UI.IsDocked(), "the Magpie tab opens it inside the auction house"
    browse = tabs[0]
    browse.scripts.OnClick(browse)
    assert not ns.UI.IsShown(), "a click on one of the game's tabs shows the game's page"
    tab.scripts.OnClick(tab)
    assert ns.UI.IsShown() and ns.UI.IsDocked(), "the Magpie tab brings it back"
    g.fire("AUCTION_HOUSE_CLOSED")
    assert not ns.UI.IsShown() and not ns.UI.IsDocked()
    g.fire("AUCTION_HOUSE_SHOW")
    assert not ns.UI.IsShown() and lua.eval("ns.UI.AuctionTab() == firstTab"), "one tab only"

    # Another addon's tabs sit in a frame of its own, further right. Magpie
    # goes after the rightmost one and hides when one of them is clicked.
    lua.execute("""
        function AuctionHouseFrame:GetBottom() return 100 end
        local function at(tab, left, right)
            function tab:GetTop() return 102 end
            function tab:GetLeft() return left end
            function tab:GetRight() return right end
            function tab:GetObjectType() return "Button" end
            function tab:HookScript(what, fn) self.scripts[what] = fn end
        end
        at(AuctionHouseFrame.Tabs[1], 20, 80)
        at(AuctionHouseFrame.Tabs[2], 85, 150)
        otherRoot = CreateFrame("Frame")
        function otherRoot:GetObjectType() return "Frame" end
        otherTab = CreateFrame("Button")
        at(otherTab, 155, 260)
        tallButton = CreateFrame("Button")
        at(tallButton, 600, 700)
        function tallButton:GetTop() return 400 end
        function otherRoot:GetChildren() return otherTab end
        function AuctionHouseFrame:GetChildren() return AuctionHouseFrame.Tabs[1], AuctionHouseFrame.Tabs[2], otherRoot, tallButton end
        function AuctionHouseFrame:GetLeft() return 10 end
        anchors = {}
        local magpieTab = ns.UI.AuctionTab()
        function magpieTab:SetPoint(point, to, toPoint, x, y) anchors[#anchors + 1] = { to = to, x = x, y = y } end
        -- The game's template puts a new tab in the auction house's list.
        AuctionHouseFrame.Tabs[3] = magpieTab
    """)
    g.fire("AUCTION_HOUSE_CLOSED")
    g.fire("AUCTION_HOUSE_SHOW")
    assert lua.eval("ns.UI.AuctionTab().after == otherTab"), "after the other addon's tab, not on top of it"
    last = lua.eval("anchors[#anchors]")
    assert lua.eval("anchors[#anchors].to == AuctionHouseFrame"), "fixed to the auction house, never to another tab"
    assert (last.x, last.y) == (260 - 10 + 5, 2), "just right of the last tab, with the game's own gap"
    assert len(list(g.AuctionHouseFrame.Tabs.values())) == 2, "taken back out of the game's list of tabs"
    tab.scripts.OnClick(tab)
    assert ns.UI.IsShown()
    g.otherTab.scripts.OnClick(g.otherTab)
    assert not ns.UI.IsShown(), "the other addon's tab takes the page back"
    # A left-click on a row searches the game's own Buy page for that item.
    lua.execute("""
        searches, modes = {}, {}
        AuctionHouseFrameDisplayMode = { Buy = "buy" }
        function AuctionHouseFrame:SetDisplayMode(mode) modes[#modes + 1] = mode end
        AuctionHouseFrame.SearchBar = { text = "" }
        function AuctionHouseFrame.SearchBar:SetSearchText(text) self.text = text end
        function AuctionHouseFrame.SearchBar:StartSearch() searches[#searches + 1] = self.text end
    """)
    tab.scripts.OnClick(tab)
    assert ns.UI.IsShown()
    bought = count("StartCommoditiesPurchase") + count("PlaceBid")
    assert ns.UI.Browse(lua.eval("{ itemID = 2589 }")) is True
    assert list(g.searches.values()) == ["Linen Cloth"] and list(g.modes.values()) == ["buy"]
    assert not ns.UI.IsShown(), "Magpie steps aside for the Buy page"
    assert count("StartCommoditiesPurchase") + count("PlaceBid") == bought, "it only searches"
    assert ns.UI.Browse(lua.eval("{ itemID = 424242 }"))[1].startswith("the game has not sent")
    # Where the game can open one item's own page, that is used: the exact item.
    lua.execute("""
        opened, refreshed = {}, 0
        AuctionHouseFrame.ItemBuyFrame = { shown = false, ItemList = { RefreshFrame = { RefreshButton = {
            Click = function() refreshed = refreshed + 1 end, IsEnabled = function() return true end } } } }
        function AuctionHouseFrame.ItemBuyFrame:IsShown() return self.shown end
        function AuctionHouseFrame.ItemBuyFrame:IsVisible() return self.shown end
        function AuctionHouseFrame:SelectBrowseResult(result)
            opened[#opened + 1] = result.itemKey
            self.ItemBuyFrame.shown = true
        end
        runTimers = true
    """)
    tab.scripts.OnClick(tab)
    lookups = count("SendSearchQuery")
    assert ns.UI.Browse(lua.eval("{ itemID = 2589, itemKey = { itemID = 2589, itemLevel = 5 } }")) is True
    assert g.opened[1].itemID == 2589 and g.opened[1].itemLevel == 5 and len(list(g.searches.values())) == 1
    assert g.refreshed == 1, "the game's own Refresh is pressed, so the prices show at once"
    assert count("SendSearchQuery") == lookups
    assert count("StartCommoditiesPurchase") + count("PlaceBid") == bought, "still only searches"
    # Back on the Magpie tab the game's buy page is still there under it:
    # the docked window covers it, so the auto-scan carries on.
    tab.scripts.OnClick(tab)
    assert ns.UI.IsShown() and ns.UI.IsDocked() and ns.UI.GameBuyPageShown()
    ns.settings.autoScan = True
    lua.execute("clock = clock + 600")
    assert ns.UI.AutoScan() is True, "auto-scan is not held back for good by a deal click"
    ns.Scanner.OnOtherSearch()
    ns.settings.autoScan = False
    # Without a Refresh button it asks for the listings itself.
    lua.execute("AuctionHouseFrame.ItemBuyFrame.ItemList = nil")
    assert ns.UI.Browse(lua.eval("{ itemID = 2589, itemKey = { itemID = 2589, itemLevel = 5 } }")) is True
    assert count("SendSearchQuery") == lookups + 1
    lua.execute("AuctionHouseFrame.ItemBuyFrame = nil; runTimers = false")
    lua.execute("AuctionHouseFrame.SelectBrowseResult = nil")
    g.fire("AUCTION_HOUSE_CLOSED")
    assert not ns.UI.IsShown() and not ns.UI.IsDocked()
    lua.execute("AuctionHouseFrame.shown = false")
    ns.UI.Show()
    assert ns.UI.IsShown() and not ns.UI.IsDocked(), "away from the auction house it floats"
    ns.UI.Hide()
    settings = g.MagpieDB.settings
    settings.dockInAuctionHouse = False
    lua.execute("AuctionHouseFrame.shown = true")
    g.fire("AUCTION_HOUSE_SHOW")
    assert ns.UI.IsShown() and not ns.UI.IsDocked(), "the setting keeps it floating"
    settings.dockInAuctionHouse = True
    g.fire("AUCTION_HOUSE_CLOSED")


def test_redesign(files):
    """The new look: one Off column, counts on the tabs, a colour per button
    step, coloured coin letters, and a settings menu in pages."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    # Text that can be measured, as in the game, so tabs size themselves.
    lua.execute("""
        local make = CreateFrame
        function CreateFrame(...)
            local f = make(...)
            function f:GetStringWidth() return 40 end
            function f:SetWidth(width) self.width = width end
            return f
        end
    """)
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g = lua.globals()
    g.fire("ADDON_LOADED", "Magpie")
    g.output()
    settings, skin, ui = ns.settings, ns.Skin, ns.UI

    # Coin letters are coloured in plain money text only.
    assert skin.Coins("12g 34s") == "12|cfff2c14eg|r 34|cffc5ccd6s|r"
    assert skin.Coins("2s 50c").endswith("50|cffcf8f5fc|r")
    assert skin.Coins("|cff40e0402s 00c|r") == "|cff40e0402s 00c|r" and skin.Coins("-") == "-"

    # One Off column: against the listings for Quick, the average for Hold,
    # the smaller of the two for Both.
    deal = lua.eval("{ kind = 'market', itemID = 2589, unitPrice = 100, offNow = 0.5, offAvg = 0.3, discount = 0.3, profit = 5 }")
    settings.sellMode = "both"
    assert ui.OffShare(deal) == 0.3 and ui.Cells(deal).off == "30%"
    settings.sellMode = "quick"
    assert ui.OffShare(deal) == 0.5 and ui.Cells(deal).off == "50%"
    settings.sellMode = "hold"
    assert ui.OffShare(deal) == 0.3
    settings.sellMode = "both"
    assert ui.OffShare(lua.eval("{ kind = 'vendor', discount = 0.6, offNow = 0.1 }")) == 0.6
    assert ui.OffShare(lua.eval("{ kind = 'market', discount = 0.45 }")) == 0.45

    # The row button's colour says which step it is.
    assert ui.ButtonStyle(lua.eval("{ stage = 'found' }"), "deals") == "normal"
    assert ui.ButtonStyle(lua.eval("{ stage = 'ready' }"), "deals") == "primary"
    assert ui.ButtonStyle(lua.eval("{ stage = 'confirm' }"), "shop") == "gold"
    assert ui.ButtonStyle(lua.eval("{ stage = 'listed', undercut = true }"), "auctions") == "danger"
    assert ui.ButtonStyle(lua.eval("{ stage = 'listed' }"), "auctions") == "normal"
    assert ui.ButtonStyle(lua.eval("{ stage = 'ready' }"), "craft") == "normal"
    button = skin.Button(g.UIParent, 50)
    button.SetStyle(button, "gold")
    assert button.Style() == "gold" and button.IsPrimary() is False
    button.SetStyle(button, "sparkly")
    assert button.Style() == "normal"

    # The speed bar beside Sells/day.
    assert ui.SpeedShare(0) == 0 and ui.SpeedShare(None) == 0 and ui.SpeedShare(5000) == 1
    assert 0 < ui.SpeedShare(1) < ui.SpeedShare(10) < ui.SpeedShare(100) < 1

    # A tab is as wide as its words and its count.
    tab = skin.Tab(g.UIParent, "Deals", 70)
    assert tab.width == 24 + 40 and tab.Count()[0] is None
    tab.SetCount(tab, 3)
    assert tab.width == 24 + 40 + 20 + 40 and tab.Count()[0] == "3"
    tab.SetCount(tab, "1 undercut", "bad")
    assert tuple(tab.Count()) == ("1 undercut", "bad")
    switch = skin.Switch(g.UIParent)
    switch.SetOn(switch, True)
    assert switch.IsOn() is True

    # Inside the auction house the title strip stops short of the top left
    # corner, where the game's portrait hangs; on its own it is whole again.
    panel = skin.Window(400, 300, "Test")
    assert panel.Notch() == 0 and panel.SetNotch(panel, 70) == 70 and panel.SetNotch(panel, 0) == 0

    # The window builds, and nothing is counted on the tabs before a scan.
    assert ui.Show() is True and ui.IsShown()
    assert list(ui.TabCounts().keys()) == [] and ui.StatusTone() == "good"
    for name in ("sell", "craft", "auctions", "profit", "shop", "deals"):
        assert ui.SetMode(name) == name

    # The settings menu: five pages, one for a setting nobody placed, and
    # one for the crafting professions.
    lua.execute("ns.Toggles[#ns.Toggles + 1] = { key = 'futureThing', label = 'Something new' }")
    menu = ns.Settings
    assert menu.Show() is True and menu.PageCount() == 7
    titles = [menu.PageTitle(n) for n in range(1, 8)]
    assert titles == ["Finding deals", "Selling", "Scanning & alerts", "Window", "Tooltips", "More", "Crafting"]
    assert menu.Page() == 1 and menu.ShowPage(3) == 3 and menu.ShowPage(99) == 1
    auto = menu.switches.autoScan
    before = settings.autoScan
    auto.scripts.OnClick(auto)
    assert settings.autoScan is (not before) and auto.IsOn() is settings.autoScan
    auto.scripts.OnClick(auto)
    long = menu.lengthButtons[3]
    long.scripts.OnClick(long)
    assert settings.postDuration == 3 and long.IsActive() and not menu.lengthButtons[1].IsActive()
    quick = menu.sellButtons[1]
    quick.scripts.OnClick(quick)
    assert settings.sellMode == "quick" and quick.IsActive()
    assert ui.SellModeBoxes().quick.checked, "the Deals tab's tick boxes follow"
    print("redesign: ok")


def test_check_all(files):
    """Check all looks up every deal in turn, reads only, and can be stopped."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 2, generated = clock, region = "eu", houses = {{
        [114] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }} }} }}""")
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    count = lambda name: len(list(g.calls(name).values()))
    assert ns.Buy.CheckAll()[0] is False, "nothing to do with the auction house shut"
    g.fire("AUCTION_HOUSE_SHOW")
    lua.execute("""ah.browse = {
        { itemKey = { itemID = 2589, itemLevel = 1, itemSuffix = 0 }, minPrice = 40000, totalQuantity = 3 },
        { itemKey = { itemID = 818, itemLevel = 1, itemSuffix = 0 }, minPrice = 60000, totalQuantity = 1 },
        { itemKey = { itemID = 2589, itemLevel = 5, itemSuffix = 0 }, minPrice = 39000, totalQuantity = 1 },
    }""")
    g.slash("scan")
    for _ in range(3):
        g.page()
    deals = ns.Scanner.Deals()
    assert [d.itemID for d in deals.values()] == [818, 2589, 2589]
    good, gone, quiet = deals[1], deals[2], deals[3]
    lua.execute("""ah.items[818] = { { auctionID = 12, buyoutAmount = 60000, quantity = 1 },
                                     { auctionID = 13, buyoutAmount = 90000, quantity = 1 } }
                   ah.items[2589] = { { auctionID = 21, buyoutAmount = 250000, quantity = 1 } }""")
    lua.execute("runTimers = false; timers = {}; C_Timer.After = function(s, fn) timers[#timers + 1] = fn end")
    run = lua.eval("function() local now = timers; timers = {}; for _, fn in ipairs(now) do fn() end end")
    g.output()

    # The game is not ready for a request yet: Check all waits for it.
    lua.execute("C_AuctionHouse.IsThrottledMessageSystemReady = function() return false end")
    assert ns.Buy.CheckAll() is True and count("SendSearchQuery") == 0
    assert ns.Buy.CheckAll()[0] is False, "one Check all at a time"
    assert ns.Buy.HoldsScan() is True and ns.UI.AutoScan() is False, "no scan replaces the list meanwhile"
    lua.execute("C_AuctionHouse.IsThrottledMessageSystemReady = function() return true end")
    run()
    assert count("SendSearchQuery") == 1 and good.stage == "checking"
    assert "Checking every deal: 1 of 3" in ns.UI.StatusLine()

    # One lookup at a time: the next goes out only after the answer, and a gap.
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", good.itemKey)
    assert good.stage == "ready" and count("SendSearchQuery") == 1
    run()
    assert count("SendSearchQuery") == 2 and gone.stage == "checking"
    assert good.stage == "found" and good.passed, "a passed deal keeps its live numbers"
    assert good.now == 90000 and "checked" in ns.UI.Cells(good).name
    assert ns.UI.ButtonLabel(good) == "Check", "buying it still starts with its own Check"
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", gone.itemKey)
    assert gone.stage == "failed" and gone.turnedDown
    run()
    assert quiet.stage == "checking" and count("SendSearchQuery") == 3
    # A lookup the game never answers times out, and the run carries on to the end.
    run()
    assert quiet.stage == "failed" and "did not answer" in quiet.note
    run()
    assert ns.Buy.CheckingAll() is None
    assert "Check all done: 1 still deals, 2 turned down" in g.output()
    left = [(d.itemID, d.itemKey.itemLevel) for d in ns.Scanner.Deals().values()]
    assert left == [(818, 1), (2589, quiet.itemKey.itemLevel)], ("only real turn-downs leave the list", left)
    assert count("PlaceBid") == 0 and count("StartCommoditiesPurchase") == 0, "Check all never buys"
    assert ns.Buy.CheckAll()[0] is False, "nothing left unchecked"

    # Buying a passed deal: Check it, then Buy, as before.
    assert ns.UI.Click(good) is True and good.stage == "checking" and not good.passed
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", good.itemKey)
    assert good.stage == "ready" and ns.UI.Click(good) is True and count("PlaceBid") == 1

    # A row click or the Stop button ends a run part way.
    g.slash("scan")
    for _ in range(3):
        g.page()
    run()
    deals = ns.Scanner.Deals()
    assert ns.Buy.CheckAll() is True
    first = ns.Buy.Active()
    sent = count("SendSearchQuery")
    other = [d for d in deals.values() if d.stage == "found"][0]
    assert ns.UI.Click(other) is True and ns.Buy.CheckingAll() is None
    assert "Check all stopped" in g.output()
    g.fire("ITEM_SEARCH_RESULTS_UPDATED", first.itemKey)
    run()
    assert count("SendSearchQuery") == sent + 1, "no more lookups after the click took over"
    g.slash("recheck")
    g.slash("scan")
    for _ in range(3):
        g.page()
    run()
    g.slash("checkall")
    assert ns.Buy.CheckingAll() is not None and "checking every deal" in g.output()
    g.slash("checkall")
    assert ns.Buy.CheckingAll() is None and "Check all stopped" in g.output()
    assert ns.Buy.CheckAll() is True
    g.fire("AUCTION_HOUSE_CLOSED")
    assert ns.Buy.CheckingAll() is None and ns.Buy.HoldsScan() is False

    # It can never hold the auto-scan back for good (Zach: auto-scan stopped).
    g.fire("AUCTION_HOUSE_SHOW")
    g.slash("recheck")
    g.slash("scan")
    for _ in range(3):
        g.page()
    run()
    ns.settings.autoScan = True
    lua.execute("C_AuctionHouse.IsThrottledMessageSystemReady = function() return false end")
    sent = count("SendSearchQuery")
    assert ns.Buy.CheckAll() is True and count("SendSearchQuery") == sent
    assert "Checking every deal" in ns.UI.StatusLine() and ns.UI.AutoNote() == " Auto-scan waiting for Check all."
    lua.execute(f"clock = clock + {int(ns.Buy.BATCH_READY_MAX)}")
    run()
    assert count("SendSearchQuery") == sent + 1, "a game that never says ready is asked anyway"
    g.output()
    lua.execute(f"clock = clock + {int(ns.Buy.BATCH_STALE)}")
    assert ns.Buy.HoldsScan() is False and ns.Buy.CheckingAll() is None
    assert "the game stopped answering" in g.output()
    lua.execute(f"clock = clock + {int(ns.Scanner.AUTO_PAUSE)}")
    assert "Auto-scan starting" in ns.UI.StatusLine(), ns.UI.StatusLine()
    assert ns.UI.AutoScan() is True, "the auto-scan carries on"
    for _ in range(3):
        g.page()
    assert "Auto-scan next in" in ns.UI.StatusLine()
    ns.settings.autoScan = False
    assert "Auto-scan" not in ns.UI.StatusLine()
    lua.execute("runTimers = false; C_Timer.After = function(_, fn) if runTimers then fn() end end")
    lua.execute("C_AuctionHouse.IsThrottledMessageSystemReady = nil")
    print("check all: ok")


def main():
    files = toc_files()
    assert files[0] == "Data/AppData.lua" and all((ADDON / f).exists() for f in files)
    assert all(f.split("/")[0] in ("Code", "Data") for f in files), "nothing loads from the top folder"
    assert (ADDON / "Media" / "icon.tga").exists() and (ADDON / "Media" / "icon.ico").exists()

    # With the placeholder price file the addon loads and says so.
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    load_addon(lua, files)
    g = lua.globals()
    g.fire("ADDON_LOADED", "Magpie")
    assert "no price data yet" in g.output()
    assert g.MagpieDB.settings.house == 114, "new installs start on the EU Normal Horde house"
    g.slash("deals")
    assert "no price data loaded" in g.output()

    # With a real price file.
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    g = lua.globals()
    lua.execute(f"""MagpieAppData = {{ version = 1, generated = clock, region = "eu", houses = {{
        [113] = {{ snapshot = clock - 1800, days = 14, count = 8, items = "{ITEMS}" }},
        [114] = {{ snapshot = clock - 1800, days = 14, count = 1, items = "2589,5,14,5,5,1" }},  -- version 1 record
    }} }}""")
    lua.execute("MagpieDB = { settings = { house = 113, maxPriceRatio = 0.9 } }")  # a saved choice is kept
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    text = g.output()
    assert "price data loaded: 8 items, 30 min old" in text, text
    assert ns.Data.House() == 113, "a saved house choice wins over the default"
    assert g.MagpieDB.settings.maxPriceRatio is None, "the old Discount needed setting is dropped"

    assert ns.FormatMoney(123456) == "12g 34s 56c"
    assert ns.FormatMoney(250) == "2s 50c" and ns.FormatMoney(7) == "7c"

    # Each rule, one at a time.
    deal = ns.Deals.Evaluate(2589, 40000, 1)
    assert deal.kind == "market" and deal.profit == 95000 - 40000 and deal.days == 14
    assert abs(deal.discount - 0.6) < 1e-9 and deal.score == deal.profit
    assert ns.Deals.Evaluate(774, 10000, 1)[1] == "not enough history"
    assert ns.Deals.Evaluate(1210, 90000, 1)[1] == "profit too small", "10% off makes only 50s"
    assert ns.Deals.Evaluate(1210, 96000, 1)[1] == "not cheap enough", "a loss after the 5% cut"
    assert ns.Deals.Evaluate(2447, 500, 1)[1] == "profit too small"
    assert ns.Deals.Evaluate(2447, 500, 20).profit == (1900 - 500) * 20
    assert ns.Deals.Evaluate(4306, 1000000, 1)[1] == "over spend cap"
    assert ns.Deals.Evaluate(99999, 100, 1)[1] == "no price history"
    assert ns.Deals.Evaluate(2589, 0, 1)[1] == "no buyout"
    assert ns.Deals.Evaluate(99999, 100, 5, 250)[1] == "profit too small", "vendor deals need the smallest profit too"
    vendor = ns.Deals.Evaluate(99999, 100, 100, 250)
    assert vendor.kind == "vendor" and vendor.profit == 15000

    # Ranking: full-confidence deal ahead of the 7-day one.
    young = ns.Deals.Evaluate(6000, 30000, 1)
    assert young.hours == 12 and young.days == 2

    leads = ns.Deals.FromPriceFile()
    assert [d.itemID for d in leads.values()] == [818, 2589, 6000]
    half = [d for d in leads.values() if d.itemID == 818][0]
    assert half.score == half.profit and half.profit == 190000 - 60000, "5 days or more is full confidence"

    g.slash("deals")
    text = g.output()
    assert "3 leads from the price file" in text and "[Linen Cloth]" in text
    assert "12 hours of data" in text and "14 days of data" in text
    assert "[item 818]" in text and "60% off" in text and "5g 50s 00c" in text, text

    g.slash("price 2589")
    assert "market value 10g 00s 00c from 14 days of data" in g.output()
    g.slash("price |Hitem:5000|h[x]|h")
    assert "lowest now none" in g.output()

    g.slash("house 114")
    assert "now using house 114, 1 items" in g.output()
    assert ns.Data.Get(2589).hours == 14, "version 1 records fall back to days"
    g.slash("house 999")
    assert "not in the price file. Still using house 114" in g.output()
    assert g.MagpieDB.settings.house == 114

    g.clock = g.clock + 86400
    g.slash("house 113")
    g.output()
    g.slash("deals")
    assert "price data is 24.5 h old" in g.output()
    g.slash("status")
    text = g.output()
    assert "flagging a profit of 1g 00s 00c or more" in text and "usual price from the last 5 days (12+ snapshots)" in text
    g.slash("help")
    assert "/magpie deals" in g.output()
    # /magpie on its own lists the commands and leaves the window alone.
    shown = ns.UI.IsShown()
    g.slash("")
    text = g.output()
    assert "/magpie show" in text and "/magpie scan" in text and ns.UI.IsShown() == shown
    g.slash("show")
    assert ns.UI.IsShown() != shown
    g.slash("show")
    g.output()

    # Settings can be read and changed in game.
    g.slash("set")
    text = g.output()
    assert "discount" not in text and "profit = 1g" in text and "hours =" not in text, text
    assert ns.Deals.Evaluate(774, 10000, 1)[1] == "not enough history"
    g.slash("set hours 5")
    assert "no setting called hours" in g.output(), "how much history is needed is built in"
    g.MagpieDB.settings.minHours = 5
    assert ns.Deals.Evaluate(774, 10000, 1).profit == 85000
    g.slash("set discount 95")
    assert "no setting called discount" in g.output(), "Discount needed is gone (Zach)"
    # Judged by profit alone: 2589 is worth 10g, so 9g 40s after the cut.
    g.slash("set profit 0.5")
    assert ns.Deals.Evaluate(2589, 90000, 1).profit == 5000, "10% off flags with 50s profit"
    assert ns.Deals.Evaluate(2589, 90001, 1)[1] == "profit too small"
    assert ns.Deals.Evaluate(2589, 95000, 1)[1] == "not cheap enough", "a loss after the cut"
    g.slash("set profit 0.5")
    assert "profit is now 50s" in g.output() and g.MagpieDB.settings.minProfit == 5000
    g.slash("set spend 0")
    assert "spend needs a number from 0.01 to 1000000" in g.output()
    g.slash("set spend lots")
    assert "needs a number" in g.output()
    g.slash("set colour 3")
    assert "no setting called colour" in g.output()
    g.slash("set defaults")
    assert "back to their defaults" in g.output()
    assert g.MagpieDB.settings.maxPriceRatio is None
    g.MagpieDB.settings.minHours = 12
    assert g.MagpieDB.settings.minProfit == 10000 and g.MagpieDB.settings.maxSpendPerItem == 500000

    # An unsupported price file version is refused, not misread.
    ok, reason = ns.Data.Load(lua.eval("{ version = 3, houses = {} }"))
    assert ok is False and "not supported" in reason

    # The collector's real output is readable by the addon.
    import importlib.util, os, tempfile
    spec = importlib.util.spec_from_file_location("collector", ROOT / "tools" / "collector.py")
    collector = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(collector)
    market = {"2589": (100000, 14, 300), "818": (200000, 7, 150)}
    latest = {"2589": [40000, 45000, 50]}
    with tempfile.TemporaryDirectory() as folder:
        market["2589:77"] = (300000, 9, 200)
        collector.write_appdata(folder, {113: {
            "snapshot": 1796240000, "days": 14, "count": 2,
            "items": collector.encode_items(market, latest),
            "versions": collector.encode_versions(market, latest),
            "sales": collector.encode_sales({"2589": 3.26})}})
        lua.execute("MagpieAppData = nil")
        lua.execute(open(os.path.join(folder, "AppData.lua")).read())
    g.MagpieDB.settings.house = None
    assert ns.Data.Load() is True and ns.Data.Count() == 2
    assert ns.Data.Get(2589).min == 40000 and ns.Data.Get(818).quantity == 0
    assert ns.Data.Get(2589).hours == 300
    assert ns.Data.Get(2589, 77).marketValue == 300000 and ns.Data.Get(2589, 77).hours == 200
    assert ns.Data.SoldPerDay(2589) == 3.3 and ns.Data.SoldPerDay(818) is None

    test_scan_and_buy(files)
    test_going(files)
    test_graph(files)
    test_auto_scan(files)
    test_scan_stalls(files)
    test_faster_scans(files)
    test_risk_and_undercuts(files)
    test_fresh_prices(files)
    test_outside_purchases(files)
    test_mail_sales(files)
    test_item_names(files)
    test_versions_and_sales(files)
    test_selling(files)
    test_polish(files)
    test_layout(files)
    test_redesign(files)
    test_check_all(files)
    test_shop_and_auctions(files)
    test_defaults(files)
    test_sync()
    print("magpie addon: all checks passed")


if __name__ == "__main__":
    main()
