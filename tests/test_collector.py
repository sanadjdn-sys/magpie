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


def main():
    collector.urllib.request.urlopen = fake_urlopen

    # Reducing: unit prices, the 15% low price, and bid-only rows skipped.
    reduced = collector.reduce_snapshot([
        {"item": {"id": 1}, "unit_price": 10, "quantity": 10},
        {"item": {"id": 1}, "unit_price": 12, "quantity": 100},
        {"item": {"id": 1}, "unit_price": 50, "quantity": 890},
        {"item": {"id": 2}, "buyout": 400, "quantity": 4},
        {"item": {"id": 3}, "bid": 5, "quantity": 1},
    ])
    assert reduced == {1: [10, 50, 1000], 2: [100, 100, 4]}, reduced
    assert collector.median([5, 1, 9]) == 5 and collector.median([1, 3]) == 2

    with tempfile.TemporaryDirectory() as data:
        # Day 1: three snapshots, one of them a fat-finger low price.
        for hour, price in enumerate([1000, 1000, 10]):
            state.update(stamp=BASE + hour * 3600, price=price)
            assert collector.collect(data, False) == 0
        daily = collector.read_gz(os.path.join(data, "daily", "113.json.gz"), {})
        assert list(daily) == ["2026-12-02"]
        assert daily["2026-12-02"]["2589"] == [1000, 3, 2], daily["2026-12-02"]["2589"]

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
        assert market["2589"] == (2000, 30, 30)

        # One house failing still publishes the other; both failing is an error.
        state.update(stamp=BASE + 40 * DAY, fail_house=114)
        assert collector.collect(data, False) == 0

        # AppData.lua loads in Lua 5.1 and carries the expected numbers.
        lua = lua51.LuaRuntime()
        lua.execute(open(os.path.join(data, "AppData.lua")).read())
        app = lua.globals().MagpieAppData
        assert app.version == 2 and app.region == "eu"
        house = app.houses[113]
        items = dict(part.split(",", 1) for part in house["items"].split(";"))
        assert items["2589"] == "2000,30,2000,2000,2,30"
        assert items["2447"] == "50,30,10,50,1000,30"
        assert house.count == len(items) == 3
        stale = app.houses[114]
        assert stale.snapshot == BASE + 35 * DAY, "failed house keeps its old data"
        assert "2589,2000,30,0,0,0,30" in stale["items"]
        assert "secret" not in "\n".join(collector.summary)

    print("collector: all checks passed")


if __name__ == "__main__":
    main()
