#!/usr/bin/env python3
"""Hourly price collector for Magpie.

Downloads the current auction snapshot for each configured house from
Blizzard's Game Data API, reduces it to a few numbers per item, keeps a
rolling history, and writes AppData.lua for the addon to load.

It only reads public game data. It never touches the game or its files.

Environment:
  BNET_CLIENT_ID, BNET_CLIENT_SECRET  developer client from develop.battle.net
  BNET_REGION                         eu (default)
  MAGPIE_RULESET_ID                   ruleset id used in the URL (default 2, Normal)
  MAGPIE_HOUSES                       comma-separated house ids (default 114, EU Normal Horde)

Usage:
  python3 tools/collector.py --data DIR [--dry-run]

Layout inside DIR:
  status.json                     last snapshot seen per house
  hours/<house>/<date>.json.gz    per-item numbers for each snapshot that day
  daily/<house>.json.gz           one value per item per day, last 30 days
  AppData.lua                     what the addon loads

Uses only the Python standard library.
"""
import argparse
import base64
import email.utils
import gzip
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter

REGION = os.environ.get("BNET_REGION", "eu").lower()
RULESET_ID = int(os.environ.get("MAGPIE_RULESET_ID", "2"))
HOUSES = [int(h) for h in os.environ.get("MAGPIE_HOUSES", "114").split(",") if h.strip()]
HOST = f"https://{REGION}.api.blizzard.com"
NAMESPACE = f"dynamic-forever-{REGION}"
TIMEOUT = 180

LOW_QUANTILE = 0.15   # price below which the cheapest 15% of stock is listed
MARKET_DAYS = 5       # market value is the median of this many daily values
KEEP_DAYS = 14        # daily values older than this are dropped (Zach: 1-2 weeks at most)
KEEP_HOUR_FILES = 2   # days of per-snapshot detail to keep
SALES_DAYS = 7        # sell speed is measured over this many days
SALES_MIN_HOURS = 12  # hours of comparisons needed before a sell speed is published
RECENT_HOURS = 24     # a value is never above the middle price of this many recent hours
RECENT_MIN_SNAPSHOTS = 3
SOLD_MIN_UNITS = 3    # units seen sold before their prices are trusted over listings
APPDATA_VERSION = 2

summary = []


def note(text=""):
    print(text)
    summary.append(text)


# --------------------------------------------------------------------------
# Blizzard API
# --------------------------------------------------------------------------

def get_token(client_id, client_secret):
    basic = base64.b64encode(f"{client_id}:{client_secret}".encode()).decode()
    request = urllib.request.Request(
        "https://oauth.battle.net/token",
        data=b"grant_type=client_credentials",
        headers={"Authorization": f"Basic {basic}"},
    )
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        return json.load(response)["access_token"]


def fetch(token, path):
    """Returns (rows, snapshot_unix_time). Raises on any failure."""
    query = urllib.parse.urlencode({"namespace": NAMESPACE, "locale": "en_GB"})
    request = urllib.request.Request(
        f"{HOST}{path}?{query}", headers={"Authorization": f"Bearer {token}"}
    )
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        body = json.load(response)
        modified = response.headers.get("Last-Modified")
    stamp = None
    if modified:
        try:
            stamp = int(email.utils.parsedate_to_datetime(modified).timestamp())
        except (TypeError, ValueError):
            stamp = None
    rows = body.get("auctions") if isinstance(body, dict) else None
    return (rows if isinstance(rows, list) else []), stamp


# --------------------------------------------------------------------------
# Reducing one snapshot
# --------------------------------------------------------------------------

def unit_price(row):
    """Buyout price for one unit, in copper, or None for bid-only listings."""
    if "unit_price" in row:
        price = row["unit_price"]
        return price if isinstance(price, int) and price > 0 else None
    buyout = row.get("buyout")
    quantity = row.get("quantity") or 1
    if not isinstance(buyout, int) or buyout <= 0 or quantity <= 0:
        return None
    return buyout // quantity


def version_key(item):
    """"itemID:bonus" for gear that comes in versions, else None.

    Random-stat gear carries one id in `bonus_lists` that names its version
    ("of the Monkey" and so on). Each version is priced on its own as well as
    under the plain item id.
    """
    bonus = item.get("bonus_lists")
    if isinstance(bonus, list) and len(bonus) == 1 and isinstance(bonus[0], int):
        return f"{item['id']}:{bonus[0]}"
    return None


CHEAPEST = 5  # listings the current price is taken from


def cheapest_median(offers):
    """The middle unit price of the CHEAPEST cheapest listings in sorted offers.

    A median, not an average: one silly listing among the few cheapest, far
    under or far over the others, does not move it.
    """
    return median([price for price, _ in offers[:CHEAPEST]])


def reduce_snapshot(rows):
    """Turns raw auction rows into {key: [min, low, quantity]}.

    The key is the item id, plus an "itemID:bonus" entry per gear version.
    """
    listings = {}
    for row in rows:
        item = row.get("item")
        item_id = item.get("id") if isinstance(item, dict) else None
        price = unit_price(row)
        if not isinstance(item_id, int) or price is None:
            continue
        quantity = row.get("quantity") or 1
        listings.setdefault(item_id, []).append((price, quantity))
        version = version_key(item)
        if version:
            listings.setdefault(version, []).append((price, quantity))

    reduced = {}
    for item_id, offers in listings.items():
        offers.sort()
        total = sum(quantity for _, quantity in offers)
        threshold = total * LOW_QUANTILE
        running = 0
        low = offers[0][0]
        for price, quantity in offers:
            running += quantity
            low = price
            if running >= threshold:
                break
        # Dear listings far above the cheapest must not lift the price, so
        # it is never above the middle of the few cheapest listings.
        low = min(low, cheapest_median(offers))
        reduced[item_id] = [offers[0][0], low, total]
    return reduced


DEPTH = 3  # units of stock that make a price the going one


def depth_price(offers):
    """The price of the DEPTH-th cheapest unit of sorted (price, quantity) offers."""
    running = 0
    for price, quantity in offers:
        running += quantity
        if running >= DEPTH:
            return price
    return offers[0][0]  # too little stock for depth: the cheapest one to beat


def going_values(rows):
    """{item id: what the item is going for right now, next to its cheapest listing}.

    The cheapest listing is the one a flipper would buy, so it is set aside.
    The going price is where the stock that is left gets some depth: the
    price of its DEPTH-th cheapest unit. A lone cheap listing does not set
    it and the dear listings above do not lift it. Items with no other
    listing are left out.
    """
    listings = {}
    for row in rows:
        item = row.get("item")
        item_id = item.get("id") if isinstance(item, dict) else None
        price = unit_price(row)
        if not isinstance(item_id, int) or price is None:
            continue
        listings.setdefault(item_id, []).append((price, row.get("quantity") or 1))

    going = {}
    for item_id, offers in listings.items():
        offers.sort()
        rest = offers[1:]
        if not rest:
            continue
        going[item_id] = depth_price(rest)
    return going


HISTORY_DAYS = 14  # days of daily prices sent to the addon for its graph


def encode_history(daily, items):
    """The last HISTORY_DAYS days of each item's daily low, for the graph.

    Returns (days, text): days as "MM-DD,..." and text as "id,v1,v2,...;"
    with an empty field for a day the item was not listed. Only items in
    `items` that were seen on at least two of those days are included.
    """
    days = sorted(daily)[-HISTORY_DAYS:]
    parts = []
    for item_id in sorted((k for k in items if ":" not in str(k)), key=int):
        values = []
        for day in days:
            entry = daily[day].get(str(item_id))
            values.append(str(entry[0]) if entry else "")
        if sum(1 for v in values if v) >= 2:
            parts.append(f"{item_id}," + ",".join(values).rstrip(","))
    return ",".join(day[5:] for day in days), ";".join(parts)


def encode_going(going):
    """"id,price;" per item that has more than one listing right now."""
    return ";".join(f"{item_id},{going[item_id]}" for item_id in sorted(going, key=int))


def census(rows, counter):
    """Counts which fields item objects carry, to learn the real data shape."""
    for row in rows:
        item = row.get("item")
        if not isinstance(item, dict):
            continue
        for key in item:
            counter[f"item.{key}"] += 1
        for modifier in item.get("modifiers") or []:
            if isinstance(modifier, dict):
                counter[f"modifier type {modifier.get('type')}"] += 1
    for row in rows[:20000]:
        for key in row:
            counter[f"row.{key}"] += 1


# --------------------------------------------------------------------------
# History
# --------------------------------------------------------------------------

def read_gz(path, default):
    try:
        with gzip.open(path, "rt") as handle:
            return json.load(handle)
    except FileNotFoundError:
        return default


def write_gz(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    # mtime=0 keeps the file byte-identical when the content is unchanged.
    with open(path, "wb") as raw:
        with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as handle:
            handle.write(json.dumps(value, separators=(",", ":")).encode())


def median(values):
    ordered = sorted(values)
    count = len(ordered)
    if count == 0:
        return 0
    middle = count // 2
    if count % 2:
        return ordered[middle]
    return (ordered[middle - 1] + ordered[middle]) // 2


def day_of(stamp):
    return time.strftime("%Y-%m-%d", time.gmtime(stamp))


def record_snapshot(data_dir, house, stamp, reduced):
    """Adds one snapshot to the day's file and refreshes that day's values."""
    day = day_of(stamp)
    hours_path = os.path.join(data_dir, "hours", str(house), f"{day}.json.gz")
    hours = read_gz(hours_path, {"snapshots": {}})
    hours["snapshots"][str(stamp)] = {str(k): v for k, v in reduced.items()}
    write_gz(hours_path, hours)

    per_item = {}
    for snapshot in hours["snapshots"].values():
        for item_id, (_, low, quantity) in snapshot.items():
            entry = per_item.setdefault(item_id, ([], []))
            entry[0].append(low)
            entry[1].append(quantity)

    daily_path = os.path.join(data_dir, "daily", f"{house}.json.gz")
    daily = read_gz(daily_path, {})
    daily[day] = {
        item_id: [median(lows), len(lows), median(quantities)]
        for item_id, (lows, quantities) in per_item.items()
    }
    for old in sorted(daily)[:-KEEP_DAYS]:
        del daily[old]
    write_gz(daily_path, daily)

    hours_dir = os.path.dirname(hours_path)
    for name in sorted(os.listdir(hours_dir))[:-KEEP_HOUR_FILES]:
        os.remove(os.path.join(hours_dir, name))
    return daily


def market_values(daily):
    """Returns {item_id: (market_value, days_with_data, snapshots_seen)}.

    snapshots_seen counts the hourly snapshots the item appeared in, which
    tells the addon how many hours of history back the value.
    """
    history, seen = {}, {}
    for day in sorted(daily):
        for item_id, (value, snapshots, _) in daily[day].items():
            history.setdefault(item_id, []).append(value)
            seen[item_id] = seen.get(item_id, 0) + snapshots
    return {
        item_id: (median(values[-MARKET_DAYS:]), len(values), seen[item_id])
        for item_id, values in history.items()
    }


# --------------------------------------------------------------------------
# Time of day
# --------------------------------------------------------------------------

TOD_DECAY = 0.9        # each hour's figure is updated once a day; old days fade (~2 weeks)
TOD_MIN_RATE = 1       # only items selling at least this many a day are followed
TOD_MIN_WEIGHT = 4     # an hour needs about this many days behind it to count
TOD_MIN_HOURS = 16     # and an item this many such hours
TOD_MIN_SPREAD = 0.08  # cheapest and dearest hour at least 8% apart
TOD_SIGNIFICANCE = 3   # and apart by this many standard errors
TOD_CLIP = 0.5         # one hour's difference counts as at most 50%


def record_tod(data_dir, house, stamp, reduced, recent, rates):
    """Adds one snapshot to each followed item's hour-of-day figures.

    Each hour of the day keeps a fading sum of how far the item's price sat
    from its own middle price over the last 24 hours. Measuring each item
    against itself means a whole market that is dearer in the evening does
    not hide one item's own pattern, and a slow rise or fall over days
    cancels out. Returns the figures: {item: [[weight, sum, squares] x 24]}.
    """
    path = os.path.join(data_dir, "tod", f"{house}.json.gz")
    tod = read_gz(path, {})
    hour = time.gmtime(stamp).tm_hour
    for item_id, entry in reduced.items():
        key = str(item_id)
        if ":" in key or rates.get(key, rates.get(item_id, 0)) < TOD_MIN_RATE:
            continue
        reference = recent.get(key) or recent.get(item_id)
        low = entry[1]
        if not reference or reference <= 0 or low <= 0:
            continue
        ratio = max(-TOD_CLIP, min(TOD_CLIP, low / reference - 1))
        buckets = tod.setdefault(key, [[0, 0, 0] for _ in range(24)])
        weight, total, squares = buckets[hour]
        buckets[hour] = [round(weight * TOD_DECAY + 1, 4), round(total * TOD_DECAY + ratio, 5),
                         round(squares * TOD_DECAY + ratio * ratio, 6)]
    write_gz(path, tod)
    return tod


def tod_patterns(tod):
    """{item: (cheap hour, % off, dear hour, % over)} where the pattern is real.

    Hours are UTC. Only items with enough hours measured, a big enough gap
    between their cheapest and dearest hour, and a gap well outside the
    day-to-day noise are kept.
    """
    patterns = {}
    for item_id, buckets in tod.items():
        hours = []
        for hour, (weight, total, squares) in enumerate(buckets):
            if weight >= TOD_MIN_WEIGHT:
                mean = total / weight
                spread = max(0.0, squares / weight - mean * mean)
                hours.append((mean, hour, spread, weight))
        if len(hours) < TOD_MIN_HOURS:
            continue
        cheap, dear = min(hours), max(hours)
        gap = dear[0] - cheap[0]
        error = (cheap[2] / cheap[3] + dear[2] / dear[3]) ** 0.5
        if gap < TOD_MIN_SPREAD or gap < TOD_SIGNIFICANCE * error:
            continue
        patterns[item_id] = (cheap[1], int(round(cheap[0] * 100)), dear[1], int(round(dear[0] * 100)))
    return patterns


def encode_tod(patterns):
    """"id,cheapHour,pct,dearHour,pct;" per item with a real pattern. Hours UTC."""
    return ";".join(
        "{},{},{},{},{}".format(item_id, *patterns[item_id]) for item_id in sorted(patterns, key=int))


# --------------------------------------------------------------------------
# Sell speed
# --------------------------------------------------------------------------

TIME_LEFT = {"SHORT": 0, "MEDIUM": 1, "LONG": 2, "VERY_LONG": 3}


def index_rows(rows):
    """{auction id: [item id, quantity, time-left code, unit price]} for one snapshot.

    The unit price is left off for listings with no buyout.
    """
    index = {}
    for row in rows:
        item = row.get("item")
        if isinstance(item, dict) and isinstance(item.get("id"), int) and "id" in row:
            entry = [item["id"], row.get("quantity") or 1, TIME_LEFT.get(row.get("time_left"), 0)]
            price = unit_price(row)
            if price is not None:
                entry.append(price)
            index[str(row["id"])] = entry
    return index


def gone(previous, current, gap_seconds):
    """[(item id, units, unit price or None)] for what left between two snapshots.

    A listing that vanished while it still had more time left than the gap
    cannot have expired, so it was bought (or, less often, cancelled). A
    listing whose quantity dropped was partly bought. Returns None when the
    gap is too long to tell expiry from a sale.
    """
    if gap_seconds <= 2 * 3600:
        needed = TIME_LEFT["LONG"]        # at least 2 hours were left
    elif gap_seconds <= 12 * 3600:
        needed = TIME_LEFT["VERY_LONG"]   # at least 12 hours were left
    else:
        return None
    left_house = []
    for auction_id, entry in previous.items():
        item_id, quantity, left = entry[0], entry[1], entry[2]
        price = entry[3] if len(entry) > 3 else None
        now = current.get(auction_id)
        if now is None:
            if left >= needed:
                left_house.append((item_id, quantity, price))
        elif now[1] < quantity:
            left_house.append((item_id, quantity - now[1], price))
    return left_house


def count_sales(previous, current, gap_seconds):
    """Units per item that left the auction house between two snapshots."""
    left_house = gone(previous, current, gap_seconds)
    if left_house is None:
        return None
    sold = {}
    for item_id, units, _ in left_house:
        sold[item_id] = sold.get(item_id, 0) + units
    return sold


def record_sales(data_dir, house, stamp, rows):
    """Compares this snapshot with the last one and adds to the day's sales."""
    seen_path = os.path.join(data_dir, "seen", f"{house}.json.gz")
    sales_path = os.path.join(data_dir, "sales", f"{house}.json.gz")
    seen = read_gz(seen_path, None)
    sales = read_gz(sales_path, {})
    current = index_rows(rows)
    if seen and seen.get("stamp") and stamp > seen["stamp"]:
        gap = stamp - seen["stamp"]
        left_house = gone(seen["rows"], current, gap)
        if left_house is not None:
            day = sales.setdefault(day_of(stamp), {"hours": 0, "items": {}})
            day["hours"] = round(day["hours"] + gap / 3600, 2)
            # "prices" holds, per item, how many units went at each price.
            prices = day.setdefault("prices", {})
            for item_id, units, price in left_house:
                key = str(item_id)
                day["items"][key] = day["items"].get(key, 0) + units
                if price is not None:
                    at = prices.setdefault(key, {})
                    at[str(price)] = at.get(str(price), 0) + units
    for old in sorted(sales)[:-SALES_DAYS]:
        del sales[old]
    write_gz(seen_path, {"stamp": stamp, "rows": current})
    write_gz(sales_path, sales)
    return sales


def sales_rates(sales):
    """{item id: units sold per day}, or {} until enough hours are covered."""
    hours = sum(day["hours"] for day in sales.values())
    if hours < SALES_MIN_HOURS:
        return {}
    totals = {}
    for day in sales.values():
        for item_id, units in day["items"].items():
            totals[item_id] = totals.get(item_id, 0) + units
    return {item_id: units * 24 / hours for item_id, units in totals.items()}


def sold_values(sales):
    """{item id: the middle price its units actually went for}.

    Blizzard publishes listings, not sales, so a sale is a listing that left
    the house before it could expire. Covers the last MARKET_DAYS days and
    only items with at least SOLD_MIN_UNITS units seen going.
    """
    totals = {}
    for day in sorted(sales)[-MARKET_DAYS:]:
        for item_id, at in sales[day].get("prices", {}).items():
            merged = totals.setdefault(item_id, {})
            for price, units in at.items():
                merged[int(price)] = merged.get(int(price), 0) + units
    values = {}
    for item_id, at in totals.items():
        units = sum(at.values())
        if units < SOLD_MIN_UNITS:
            continue
        running = 0
        for price in sorted(at):
            running += at[price]
            if running * 2 >= units:
                values[item_id] = price
                break
    return values


def recent_values(data_dir, house, stamp):
    """{item id: the middle `low` over the snapshots of the last RECENT_HOURS}.

    A price that has been falling leaves the daily values behind it. Capping
    the market value here stops yesterday's price making today's ordinary
    listing look like a bargain.
    """
    folder = os.path.join(data_dir, "hours", str(house))
    lows = {}
    if not os.path.isdir(folder):
        return {}
    for name in sorted(os.listdir(folder)):
        hours = read_gz(os.path.join(folder, name), {"snapshots": {}})
        for taken, snapshot in hours["snapshots"].items():
            if stamp - RECENT_HOURS * 3600 < int(taken) <= stamp:
                for item_id, (_, low, _) in snapshot.items():
                    lows.setdefault(item_id, []).append(low)
    return {item_id: median(values) for item_id, values in lows.items()
            if len(values) >= RECENT_MIN_SNAPSHOTS}


def apply_sold(market, sold):
    """Lowers a market value to a better-founded lower one, never raising it.

    Used with the prices items really sold for, and with recent prices.

    Listings only show asking prices, and an item nobody buys at its asking
    price would otherwise look worth that much. A sold price never raises a
    value: a cancelled high listing looks the same as a sale.
    """
    adjusted = dict(market)
    for item_id, price in sold.items():
        if item_id in adjusted and 0 < price < adjusted[item_id][0]:
            adjusted[item_id] = (price,) + tuple(adjusted[item_id][1:])
    return adjusted


def encode_sales(rates):
    """"id,tenths;" per item: units sold per day, times ten."""
    return ";".join(
        f"{item_id},{int(round(rates[item_id] * 10))}" for item_id in sorted(rates, key=int))


# --------------------------------------------------------------------------
# AppData.lua
# --------------------------------------------------------------------------

def encode_items(market, latest):
    """One compact string: id,marketValue,days,min,low,quantity,hours; per item.

    min, low and quantity are 0 when the item was not listed in the latest
    snapshot. A single string keeps the addon's load time and memory small.
    """
    parts = []
    for item_id in sorted((k for k in market if ":" not in str(k)), key=int):
        value, days, hours = market[item_id]
        current = latest.get(item_id) or latest.get(int(item_id)) or [0, 0, 0]
        parts.append(
            f"{item_id},{value},{days},{current[0]},{current[1]},{current[2]},{hours}")
    return ";".join(parts)


def encode_versions(market, latest):
    """Like encode_items, for "itemID:bonus" keys: id:bonus,marketValue,...;"""
    parts = []
    keys = [k for k in market if ":" in str(k)]
    for key in sorted(keys, key=lambda k: tuple(int(n) for n in k.split(":"))):
        value, days, hours = market[key]
        current = latest.get(key) or [0, 0, 0]
        parts.append(f"{key},{value},{days},{current[0]},{current[1]},{current[2]},{hours}")
    return ";".join(parts)


def write_appdata(data_dir, houses):
    lines = [
        "-- Generated by tools/collector.py. Do not edit by hand.",
        "-- Price data comes from Blizzard's Game Data API. Magpie is not affiliated with or endorsed by Blizzard.",
        "-- Prices are in copper. Item fields: id,marketValue,days,min,low,quantity,hours",
        "-- versions: the same fields per gear version, keyed id:bonus. sales: id,units sold per day x10.",
        "-- history: id,daily low per day of historyDays (empty when not listed).",
        "-- going: id,price of the 3rd cheapest unit of the other listings (items with more than one listing).",
        "-- timeOfDay: id,cheapest UTC hour,% from its own day's middle price,dearest UTC hour,% (real patterns only).",
        "MagpieAppData = {",
        f"  version = {APPDATA_VERSION},",
        f"  generated = {int(time.time())},",
        f'  region = "{REGION}",',
        "  houses = {",
    ]
    for house in sorted(houses):
        info = houses[house]
        lines += [
            f"    [{house}] = {{",
            f"      snapshot = {info['snapshot']},",
            f"      days = {info['days']},",
            f"      count = {info['count']},",
            f'      items = "{info["items"]}",',
            f'      versions = "{info.get("versions", "")}",',
            f'      sales = "{info.get("sales", "")}",',
            f'      going = "{info.get("going", "")}",',
            f'      historyDays = "{info.get("historyDays", "")}",',
            f'      history = "{info.get("history", "")}",',
            f'      timeOfDay = "{info.get("timeOfDay", "")}",',
            "    },",
        ]
    lines += ["  },", "}", ""]
    with open(os.path.join(data_dir, "AppData.lua"), "w") as handle:
        handle.write("\n".join(lines))


# --------------------------------------------------------------------------
# Main
# --------------------------------------------------------------------------

def collect(data_dir, dry_run):
    client_id = os.environ.get("BNET_CLIENT_ID")
    client_secret = os.environ.get("BNET_CLIENT_SECRET")
    if not client_id or not client_secret:
        note("## Magpie collector: skipped")
        note("The `BNET_CLIENT_ID` and `BNET_CLIENT_SECRET` secrets are not set.")
        return 0

    note(f"## Magpie collector: {REGION.upper()}, houses {', '.join(map(str, HOUSES))}")
    if dry_run:
        note("Dry run: nothing is published.")
    token = get_token(client_id, client_secret)

    status_path = os.path.join(data_dir, "status.json")
    try:
        with open(status_path) as handle:
            status = json.load(handle)
    except FileNotFoundError:
        status = {}

    fields = Counter()
    extras = []
    appdata = {}
    failures = 0
    note()
    note("| House | Snapshot (UTC) | Result | Items now | Items with history | Days |")
    note("| --- | --- | --- | --- | --- | --- |")

    for house in HOUSES:
        base = f"/data/wow/ruleset/{RULESET_ID}/auctions/{house}"
        try:
            item_rows, stamp = fetch(token, base)
            commodity_rows, commodity_stamp = fetch(token, base + "/commodities")
        except Exception as error:  # one house failing must not lose the other
            failures += 1
            note(f"| {house} | | failed: {str(error)[:80]} | | | |")
            # Keep publishing what is already known, marked with the old time.
            daily = read_gz(os.path.join(data_dir, "daily", f"{house}.json.gz"), {})
            previous = status.get(str(house), {}).get("snapshot")
            if daily and previous:
                sales = read_gz(os.path.join(data_dir, "sales", f"{house}.json.gz"), {})
                market = apply_sold(market_values(daily), recent_values(data_dir, house, previous))
                market = apply_sold(market, sold_values(sales))
                appdata[house] = {
                    "snapshot": previous, "days": len(daily),
                    "count": sum(1 for k in market if ":" not in k),
                    "items": encode_items(market, {}),
                    "versions": encode_versions(market, {}),
                    "sales": encode_sales(sales_rates(sales)),
                }
            continue

        stamp = stamp or commodity_stamp or int(time.time())
        census(item_rows, fields)
        census(commodity_rows, fields)
        reduced = reduce_snapshot(item_rows)
        reduced.update(reduce_snapshot(commodity_rows))
        if not reduced:
            failures += 1
            note(f"| {house} | | empty snapshot, ignored | 0 | | |")
            continue

        previous = status.get(str(house), {}).get("snapshot")
        result = "recorded"
        if previous == stamp:
            result = "unchanged since last run"
            daily = read_gz(os.path.join(data_dir, "daily", f"{house}.json.gz"), {})
            sales = read_gz(os.path.join(data_dir, "sales", f"{house}.json.gz"), {})
        else:
            daily = record_snapshot(data_dir, house, stamp, reduced)
            sales = record_sales(data_dir, house, stamp, item_rows + commodity_rows)
            status[str(house)] = {
                "snapshot": stamp,
                "items": sum(1 for k in reduced if ":" not in str(k)),
            }

        sold = sold_values(sales)
        recent = recent_values(data_dir, house, stamp)
        market = apply_sold(market_values(daily), recent)
        market = apply_sold(market, sold)
        latest = {str(k): v for k, v in reduced.items()}
        rates = sales_rates(sales)
        if previous == stamp:
            tod = read_gz(os.path.join(data_dir, "tod", f"{house}.json.gz"), {})
        else:
            tod = record_tod(data_dir, house, stamp, reduced, recent, rates)
        plain = sum(1 for k in market if ":" not in k)
        appdata[house] = {
            "snapshot": stamp,
            "days": len(daily),
            "count": plain,
            "items": encode_items(market, latest),
            "versions": encode_versions(market, latest),
            "sales": encode_sales(rates),
            "going": encode_going(going_values(item_rows + commodity_rows)),
            "timeOfDay": encode_tod(tod_patterns(tod)),
        }
        appdata[house]["historyDays"], appdata[house]["history"] = encode_history(daily, market)
        extras.append(f"House {house}: {len(market) - plain:,} gear versions priced, "
                      f"sell speed known for {len(rates):,} items, sold prices for {len(sold):,}.")
        when = time.strftime("%Y-%m-%d %H:%M", time.gmtime(stamp))
        note(f"| {house} | {when} | {result} | {status[str(house)]['items']:,} | {plain:,} | {len(daily)} |")

    if appdata:
        write_appdata(data_dir, appdata)
        with open(status_path, "w") as handle:
            json.dump(status, handle, indent=1, sort_keys=True)
        size = os.path.getsize(os.path.join(data_dir, "AppData.lua"))
        note()
        note(f"AppData.lua: {size:,} bytes.")
        for line in extras:
            note(f"- {line}")

    if fields:
        note()
        note("### Fields seen in the data")
        for key, count in sorted(fields.items(), key=lambda pair: (-pair[1], pair[0]))[:25]:
            note(f"- `{key}`: {count:,}")

    return 1 if failures == len(HOUSES) else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--data", required=True, help="directory holding the history")
    parser.add_argument("--dry-run", action="store_true", help="label the run as a test")
    args = parser.parse_args()
    os.makedirs(args.data, exist_ok=True)
    try:
        code = collect(args.data, args.dry_run)
    except Exception as error:
        note(f"Collector failed: {error!r}")
        code = 1
    target = os.environ.get("GITHUB_STEP_SUMMARY")
    if target:
        with open(target, "a") as handle:
            handle.write("\n".join(summary) + "\n")
    return code


if __name__ == "__main__":
    sys.exit(main())
