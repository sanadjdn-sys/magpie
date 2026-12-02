"""Runs the Magpie addon's logic against a fake WoW client in Lua 5.1.

Needs `pip install lupa`. Run with: python3 tests/test_addon.py
"""
import pathlib

from lupa import lua51

ROOT = pathlib.Path(__file__).resolve().parent.parent
ADDON = ROOT / "addon" / "Magpie"

HARNESS = r"""
local handler
printed = {}
clock = 1796240000
function time() return clock end
function print(msg) printed[#printed + 1] = tostring(msg) end
SlashCmdList = {}
C_Item = { GetItemNameByID = function(id) if id == 2589 then return "Linen Cloth" end end }
function CreateFrame()
    local f = {}
    function f:RegisterEvent() end
    function f:SetScript(_, fn) handler = fn end
    return f
end
function fire(event, ...) handler(nil, event, ...) end
function slash(text) SlashCmdList["MAGPIE"](text) end
function output() local text = table.concat(printed, "\n"); printed = {}; return text end
ns = {}
"""

# id,marketValue,days,min,low,quantity,hours
ITEMS = ";".join([
    "2589,100000,14,40000,45000,50,300",   # 60% off, 14 days: a deal
    "774,100000,1,10000,12000,5,17",       # cheap but only 17 hours of history
    "1210,100000,14,90000,95000,8,300",    # not cheap enough
    "2447,2000,14,500,600,900,300",        # cheap, but profit under 1g
    "4306,10000000,14,1000000,1100000,2,300",  # over the 50g spend cap
    "818,200000,7,60000,70000,3,150",      # deal with half confidence
    "5000,50000,14,0,0,0,300",             # not listed right now
    "6000,100000,2,30000,35000,4,18",      # exactly 18 hours: allowed
])


def load_addon(lua, toc_files):
    loader = lua.eval("function(src, name) return loadstring(src, name) end")
    ns = lua.globals().ns
    for name in toc_files:
        chunk = loader((ADDON / name).read_text(), name)
        assert chunk is not None, f"{name} failed to compile"
        chunk("Magpie", ns)
    return ns


def toc_files():
    lines = (ADDON / "Magpie.toc").read_text().splitlines()
    return [line.strip() for line in lines if line.strip() and not line.startswith("#")]


def main():
    files = toc_files()
    assert files[0] == "AppData.lua" and all((ADDON / f).exists() for f in files)

    # With the placeholder price file the addon loads and says so.
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)
    load_addon(lua, files)
    g = lua.globals()
    g.fire("ADDON_LOADED", "Magpie")
    assert "no price data yet" in g.output()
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
    ns = load_addon(lua, files)
    g.fire("ADDON_LOADED", "Magpie")
    text = g.output()
    assert "price data loaded: 8 items, 30 min old" in text, text
    assert ns.Data.House() == 113, "the larger house is picked by default"
    assert g.MagpieDB.settings.maxPriceRatio == 0.6

    assert ns.FormatMoney(123456) == "12g 34s 56c"
    assert ns.FormatMoney(250) == "2s 50c" and ns.FormatMoney(7) == "7c"

    # Each rule, one at a time.
    deal = ns.Deals.Evaluate(2589, 40000, 1)
    assert deal.kind == "market" and deal.profit == 95000 - 40000 and deal.days == 14
    assert abs(deal.discount - 0.6) < 1e-9 and deal.score == deal.profit
    assert ns.Deals.Evaluate(774, 10000, 1)[1] == "not enough history"
    assert ns.Deals.Evaluate(1210, 90000, 1)[1] == "not cheap enough"
    assert ns.Deals.Evaluate(2447, 500, 1)[1] == "profit too small"
    assert ns.Deals.Evaluate(2447, 500, 20).profit == (1900 - 500) * 20
    assert ns.Deals.Evaluate(4306, 1000000, 1)[1] == "over spend cap"
    assert ns.Deals.Evaluate(99999, 100, 1)[1] == "no price history"
    assert ns.Deals.Evaluate(2589, 0, 1)[1] == "no buyout"
    vendor = ns.Deals.Evaluate(99999, 100, 5, 250)
    assert vendor.kind == "vendor" and vendor.profit == 750

    # Ranking: full-confidence deal ahead of the 7-day one.
    young = ns.Deals.Evaluate(6000, 30000, 1)
    assert young.hours == 18 and young.days == 2

    leads = ns.Deals.FromPriceFile()
    assert [d.itemID for d in leads.values()] == [818, 2589, 6000]
    half = [d for d in leads.values() if d.itemID == 818][0]
    assert half.score == half.profit * 0.5 and half.profit == 190000 - 60000

    g.slash("deals")
    text = g.output()
    assert "3 leads from the price file" in text and "[Linen Cloth]" in text
    assert "18 hours of data" in text and "14 days of data" in text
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
    assert "flagging at 60% of market value" in text and "18+ hours of data" in text
    g.slash("")
    assert "/magpie deals" in g.output()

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
        collector.write_appdata(folder, {113: {
            "snapshot": 1796240000, "days": 14, "count": 2,
            "items": collector.encode_items(market, latest)}})
        lua.execute("MagpieAppData = nil")
        lua.execute(open(os.path.join(folder, "AppData.lua")).read())
    g.MagpieDB.settings.house = None
    assert ns.Data.Load() is True and ns.Data.Count() == 2
    assert ns.Data.Get(2589).min == 40000 and ns.Data.Get(818).quantity == 0
    assert ns.Data.Get(2589).hours == 300

    print("magpie addon: all checks passed")


if __name__ == "__main__":
    main()
