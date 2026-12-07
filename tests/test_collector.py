"""Tests tools/collector.py with canned snapshots. No network needed.

Needs `pip install lupa` to check the generated Lua loads in Lua 5.1.
Run with: python3 tests/test_collector.py
"""
import importlib.util
import io
import json
import os
import pathlib
import tempfile

from lupa import lua51

ROOT = pathlib.Path(__file__).resolve().parent.parent
os.environ.update(BNET_CLIENT_ID="id", BNET_CLIENT_SECRET="secret",
                  MAGPIE_HOUSES="113,114", MAGPIE_RULESET_ID="2")
spec = importlib.util.spec_from_file_location("collector", ROOT / "tools" / "collector.py")
collector = importlib.util.module_from_spec(spec)
spec.loader.exec_module(collector)

DAY = 86400
BASE = 1796169600  # 2026-12-02 00:00 UTC
state = {"stamp": BASE, "price": 1000, "fail_house": None}


class FakeResponse(io.BytesIO):
    def __init__(self, body, stamp):
        super().__init__(json.dumps(body).encode())
        self.headers = {"Last-Modified": collector.email.utils.formatdate(stamp, usegmt=True)}

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


def fake_urlopen(request, timeout=None):
    url = request.full_url
    if "oauth.battle.net" in url:
        return FakeResponse({"access_token": "t"}, 0)
    path = url.split("api.blizzard.com", 1)[1].split("?", 1)[0]
    house = int(path.split("/auctions/")[1].split("/")[0])
    if house == state["fail_house"]:
        raise collector.urllib.error.HTTPError(url, 503, "Unavailable", {}, io.BytesIO(b""))
    price = state["price"]
    if path.endswith("/commodities"):
        rows = [
            {"id": 1, "item": {"id": 2447}, "unit_price": 10, "quantity": 10},
            {"id": 2, "item": {"id": 2447}, "unit_price": 12, "quantity": 100},
            {"id": 3, "item": {"id": 2447}, "unit_price": 50, "quantity": 890},
        ]
    else:
        rows = [
            {"id": 4, "item": {"id": 2589}, "buyout": price, "quantity": 1, "time_left": "LONG"},
            {"id": 5, "item": {"id": 2589}, "buyout": price * 3, "quantity": 1, "time_left": "LONG"},
            {"id": 6, "item": {"id": 774, "modifiers": [{"type": 28, "value": 1}]},
             "buyout": 400, "quantity": 4, "time_left": "SHORT"},
            {"id": 7, "item": {"id": 999}, "bid": 5, "quantity": 1, "time_left": "SHORT"},
        ]
    return FakeResponse({"auctions": rows}, state["stamp"])


def test_time_of_day():
    """Each item's price by hour against its own middle price; only real patterns kept."""
    import tempfile
    folder = tempfile.mkdtemp()
    day = 86400
    rates = {"1": 5, "2": 5, "3": 0.2}
    for d in range(10):
        for hour in range(24):
            stamp = 1796000000 - (1796000000 % day) + d * day + hour * 3600
            # Item 1 is 15% cheaper at 04:00 and 10% dearer at 20:00, every day.
            one = 1000 * (0.85 if hour == 4 else 1.10 if hour == 20 else 1.0)
            # Item 2 wobbles at random-looking hours with no daily pattern.
            two = 1000 * (1.2 if (d * 7 + hour * 5) % 11 == 0 else 0.9 if (d * 3 + hour) % 13 == 0 else 1.0)
            reduced = {1: [one, int(one), 50], 2: [two, int(two), 50], 3: [500, 400, 5], "1:7": [1, 1, 1]}
            tod = collector.record_tod(folder, 114, stamp, reduced, {"1": 1000, "2": 1000, "3": 500}, rates)
    assert set(tod) == {"1", "2"}, "slow sellers and gear versions are not followed"
    patterns = collector.tod_patterns(tod)
    assert patterns == {"1": (4, -15, 20, 10)}, patterns
    assert collector.encode_tod(patterns) == "1,4,-15,20,10"
    assert collector.tod_patterns({"9": [[10, 0, 0]] * 10}) == {}, "too few hours measured"


def main():
    collector.urllib.request.urlopen = fake_urlopen

    # Reducing: unit prices, the low price (the 15% point of the stock, and
    # never above the middle of the 5 cheapest listings), bid-only rows skipped.
    reduced = collector.reduce_snapshot([
        {"item": {"id": 1}, "unit_price": 10, "quantity": 10},
        {"item": {"id": 1}, "unit_price": 12, "quantity": 100},
        {"item": {"id": 1}, "unit_price": 50, "quantity": 890},
        {"item": {"id": 2}, "buyout": 400, "quantity": 4},
        {"item": {"id": 3}, "bid": 5, "quantity": 1},
    ])
    assert reduced == {1: [10, 12, 1000], 2: [100, 100, 4]}, reduced
    # One silly listing among the cheapest does not move it.
    silly = [{"item": {"id": 6}, "buyout": p, "quantity": 1} for p in (100, 101, 102, 103)]
    silly.append({"item": {"id": 6}, "buyout": 900000, "quantity": 100})
    assert collector.reduce_snapshot(silly)[6] == [100, 102, 104], "an average would say 1801"
    # Loads of dear listings do not lift it: only the 5 cheapest count.
    many = [{"item": {"id": 5}, "buyout": p, "quantity": 1} for p in (70, 72, 74, 76, 78)]
    many += [{"item": {"id": 5}, "buyout": 190, "quantity": 1}] * 60
    assert collector.reduce_snapshot(many)[5] == [70, 74, 65]
    assert collector.going_values(many)[5] == 76, "the 3rd cheapest unit after the one bought"
    assert collector.median([5, 1, 9]) == 5 and collector.median([1, 3]) == 2
    test_time_of_day()

    # Gear versions get their own entry next to the plain item id.
    reduced = collector.reduce_snapshot([
        {"item": {"id": 9, "bonus_lists": [501]}, "buyout": 100, "quantity": 1},
        {"item": {"id": 9, "bonus_lists": [502]}, "buyout": 900, "quantity": 1},
        {"item": {"id": 9, "bonus_lists": [1, 2]}, "buyout": 300, "quantity": 1},
        {"item": {"id": 9, "modifiers": [{"type": 28, "value": 7}]}, "buyout": 500, "quantity": 1},
    ])
    assert reduced == {9: [100, 100, 4], "9:501": [100, 100, 1], "9:502": [900, 900, 1]}, reduced
    market = {"9": (400, 3, 30), "9:501": (120, 3, 30), "9:502": (900, 2, 20), "10:7": (5, 1, 1)}
    assert collector.encode_items(market, {}) == "9,400,3,0,0,0,30"
    assert collector.encode_versions(market, {"9:501": [100, 100, 1]}) == (
        "9:501,120,3,100,100,1,30;9:502,900,2,0,0,0,20;10:7,5,1,0,0,0,1")

    # The going price: the cheapest listing set aside, then the price of the
    # 3rd cheapest unit left, or the cheapest left when there are fewer. An item with one listing has none.
    going = collector.going_values([
        {"item": {"id": 1}, "unit_price": 50, "quantity": 1},
        {"item": {"id": 1}, "unit_price": 113, "quantity": 29},
        {"item": {"id": 1}, "unit_price": 169, "quantity": 5},
        {"item": {"id": 2}, "buyout": 400, "quantity": 1},
        {"item": {"id": 3}, "buyout": 100, "quantity": 1},
        {"item": {"id": 3}, "buyout": 700, "quantity": 1},
        {"item": {"id": 3}, "buyout": 900, "quantity": 1},
    ])
    assert going == {1: 113, 3: 700}, going
    assert collector.encode_going(going) == "1,113;3,700"

    # Price history for the graph: the last days of daily lows, gaps left empty.
    daily = {"2026-12-01": {"5": [100, 3, 1], "6": [7, 1, 1]},
             "2026-12-02": {"5": [120, 3, 1]},
             "2026-12-03": {"6": [9, 1, 1], "5": [110, 2, 1]}}
    days, text = collector.encode_history(daily, {"5": (1,), "6": (1,), "7": (1,), "5:1": (1,)})
    assert days == "12-01,12-02,12-03" and text == "5,100,120,110;6,7,,9", (days, text)
    days, text = collector.encode_history({"2026-12-01": {"5": [1, 1, 1]}}, {"5": (1,)})
    assert text == "", "one day is not a history"

    # Sell speed: what left the auction house between two snapshots.
    before = collector.index_rows([
        {"id": 1, "item": {"id": 50}, "quantity": 1, "time_left": "VERY_LONG"},   # bought
        {"id": 2, "item": {"id": 50}, "quantity": 1, "time_left": "SHORT"},       # may have expired
        {"id": 3, "item": {"id": 50}, "quantity": 1, "time_left": "LONG"},        # still there
        {"id": 4, "item": {"id": 60}, "quantity": 200, "time_left": "MEDIUM"},    # partly bought
        {"id": 5, "item": {"id": 70}, "quantity": 5, "time_left": "LONG"},        # bought
    ])
    after = collector.index_rows([
        {"id": 3, "item": {"id": 50}, "quantity": 1, "time_left": "LONG"},
        {"id": 4, "item": {"id": 60}, "quantity": 150, "time_left": "SHORT"},
        {"id": 6, "item": {"id": 50}, "quantity": 1, "time_left": "VERY_LONG"},   # new listing
    ])
    assert collector.count_sales(before, after, 3600) == {50: 1, 60: 50, 70: 5}
    assert collector.count_sales(before, after, 5 * 3600) == {50: 1, 60: 50}, "LONG may have expired"
    assert collector.count_sales(before, after, 13 * 3600) is None
    sales = {"2026-12-02": {"hours": 8, "items": {"50": 2}}}
    assert collector.sales_rates(sales) == {}, "too few hours to publish a rate"
    sales["2026-12-02"]["hours"] = 16
    sales["2026-12-03"] = {"hours": 8, "items": {"50": 4, "60": 1}}
    rates = collector.sales_rates(sales)
    assert rates == {"50": 6.0, "60": 1.0}, rates
    assert collector.encode_sales(rates) == "50,60;60,10"

    # Sold prices: what listings that left the house were asking.
    priced = collector.index_rows([
        {"id": 1, "item": {"id": 50}, "quantity": 1, "buyout": 8000, "time_left": "VERY_LONG"},
        {"id": 2, "item": {"id": 50}, "quantity": 1, "buyout": 7000, "time_left": "VERY_LONG"},
        {"id": 3, "item": {"id": 50}, "quantity": 1, "buyout": 13000, "time_left": "VERY_LONG"},
        {"id": 4, "item": {"id": 60}, "quantity": 200, "unit_price": 40, "time_left": "LONG"},
        {"id": 5, "item": {"id": 70}, "quantity": 1, "bid": 5, "time_left": "LONG"},   # no buyout
    ])
    assert priced["1"] == [50, 1, 3, 8000] and priced["5"] == [70, 1, 2]
    later = collector.index_rows([
        {"id": 3, "item": {"id": 50}, "quantity": 1, "buyout": 13000, "time_left": "VERY_LONG"},
        {"id": 4, "item": {"id": 60}, "quantity": 150, "unit_price": 40, "time_left": "LONG"},
    ])
    assert sorted(collector.gone(priced, later, 3600), key=str) == sorted(
        [(50, 1, 8000), (50, 1, 7000), (60, 50, 40), (70, 1, None)], key=str)
    assert collector.gone({"9": [50, 1, 3]}, {}, 3600) == [(50, 1, None)], "rows saved before prices were kept"
    day = {"hours": 30, "items": {}, "prices": {"50": {"8000": 1, "7000": 2}, "60": {"40": 2}, "80": {"900": 5}}}
    sold = collector.sold_values({"2026-12-03": day, "2026-12-02": {"hours": 1, "items": {}}})
    assert sold == {"50": 7000, "80": 900}, "60 has too few units to trust"
    market = {"50": (13000, 2, 11), "80": (500, 2, 11), "90": (100, 1, 1)}
    assert collector.apply_sold(market, sold) == {"50": (7000, 2, 11), "80": (500, 2, 11), "90": (100, 1, 1)}, \
        "a sold price lowers a value and never raises one"

    # Recent prices: the middle low of the last 24 hours caps a falling item.
    with tempfile.TemporaryDirectory() as data:
        now = BASE + 30 * 3600
        for hours_ago, low in ((29, 30000), (20, 20000), (10, 10000), (2, 9000), (0, 7500)):
            stamp = now - hours_ago * 3600
            path = os.path.join(data, "hours", "114", collector.day_of(stamp) + ".json.gz")
            hours = collector.read_gz(path, {"snapshots": {}})
            hours["snapshots"][str(stamp)] = {"50": [low, low, 5], "60": [1, 1, 1]} if hours_ago < 5 else {"50": [low, low, 5]}
            collector.write_gz(path, hours)
        recent = collector.recent_values(data, 114, now)
        assert recent == {"50": 9500}, recent   # 30000 is over a day old; 60 has only two snapshots
        assert collector.recent_values(data, 999, now) == {}
        assert collector.apply_sold({"50": (19148, 2, 11)}, recent) == {"50": (9500, 2, 11)}

    with tempfile.TemporaryDirectory() as data:
        # Day 1: three snapshots, one of them a fat-finger low price.
        for hour, price in enumerate([1000, 1000, 10]):
            state.update(stamp=BASE + hour * 3600, price=price)
            assert collector.collect(data, False) == 0
        daily = collector.read_gz(os.path.join(data, "daily", "113.json.gz"), {})
        assert list(daily) == ["2026-12-02"]
        assert daily["2026-12-02"]["2589"] == [1000, 3, 2], daily["2026-12-02"]["2589"]

        # Sales were compared across the two gaps; identical listings sell nothing.
        sold = collector.read_gz(os.path.join(data, "sales", "113.json.gz"), {})
        assert sold == {"2026-12-02": {"hours": 2.0, "items": {}, "prices": {}}}, sold
        seen = collector.read_gz(os.path.join(data, "seen", "113.json.gz"), {})
        assert seen["stamp"] == BASE + 7200 and seen["rows"]["4"][:3] == [2589, 1, 2]

        # Same snapshot again: nothing new is recorded.
        assert collector.collect(data, False) == 0
        hours = collector.read_gz(os.path.join(data, "hours", "113", "2026-12-02.json.gz"), {})
        assert len(hours["snapshots"]) == 3

        # 35 more days: old days are pruned, hour files are trimmed.
        for day in range(1, 36):
            state.update(stamp=BASE + day * DAY, price=2000)
            assert collector.collect(data, False) == 0
        daily = collector.read_gz(os.path.join(data, "daily", "113.json.gz"), {})
        assert len(daily) == collector.KEEP_DAYS
        assert len(os.listdir(os.path.join(data, "hours", "113"))) == collector.KEEP_HOUR_FILES
        market = collector.market_values(daily)
        assert market["2589"] == (2000, collector.KEEP_DAYS, collector.KEEP_DAYS)

        # One house failing still publishes the other; both failing is an error.
        state.update(stamp=BASE + 40 * DAY, fail_house=114)
        assert collector.collect(data, False) == 0

        # AppData.lua loads in Lua 5.1 and carries the expected numbers.
        lua = lua51.LuaRuntime()
        lua.execute(open(os.path.join(data, "AppData.lua")).read())
        app = lua.globals().MagpieAppData
        assert app.version == 2 and app.region == "eu"
        assert app.houses[113].history.startswith("774,100,") and ";2447," in app.houses[113].history and len(app.houses[113].historyDays.split(",")) == 14, (app.houses[113].history[:80], app.houses[113].historyDays)
        house = app.houses[113]
        items = dict(part.split(",", 1) for part in house["items"].split(";"))
        assert items["2589"] == "2000,14,2000,2000,2,14"
        assert items["2447"] == "12,14,10,12,1000,14", items["2447"]
        assert house.count == len(items) == 3
        assert house.versions == "" and house.sales == "", "nothing sold in the canned data"
        stale = app.houses[114]
        assert stale.snapshot == BASE + 35 * DAY, "failed house keeps its old data"
        assert "2589,2000,14,0,0,0,14" in stale["items"]
        assert "secret" not in "\n".join(collector.summary)

    print("collector: all checks passed")


if __name__ == "__main__":
    main()
