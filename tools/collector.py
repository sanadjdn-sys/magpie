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
MARKET_DAYS = 14      # market value is the median of this many daily values
KEEP_DAYS = 30        # daily values older than this are dropped
KEEP_HOUR_FILES = 2   # days of per-snapshot detail to keep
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


def reduce_snapshot(rows):
    """Turns raw auction rows into {item_id: [min, low, quantity]}."""
    listings = {}
    for row in rows:
        item = row.get("item")
        item_id = item.get("id") if isinstance(item, dict) else None
        price = unit_price(row)
        if not isinstance(item_id, int) or price is None:
            continue
        quantity = row.get("quantity") or 1
        listings.setdefault(item_id, []).append((price, quantity))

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
        reduced[item_id] = [offers[0][0], low, total]
    return reduced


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
# AppData.lua
# --------------------------------------------------------------------------

def encode_items(market, latest):
    """One compact string: id,marketValue,days,min,low,quantity,hours; per item.

    min, low and quantity are 0 when the item was not listed in the latest
    snapshot. A single string keeps the addon's load time and memory small.
    """
    parts = []
    for item_id in sorted(market, key=int):
        value, days, hours = market[item_id]
        current = latest.get(item_id) or latest.get(int(item_id)) or [0, 0, 0]
        parts.append(
            f"{item_id},{value},{days},{current[0]},{current[1]},{current[2]},{hours}")
    return ";".join(parts)


def write_appdata(data_dir, houses):
    lines = [
        "-- Generated by tools/collector.py. Do not edit by hand.",
        "-- Price data comes from Blizzard's Game Data API. Magpie is not affiliated with or endorsed by Blizzard.",
        "-- Prices are in copper. Item fields: id,marketValue,days,min,low,quantity,hours",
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
                market = market_values(daily)
                appdata[house] = {
                    "snapshot": previous, "days": len(daily),
                    "count": len(market), "items": encode_items(market, {}),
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
        else:
            daily = record_snapshot(data_dir, house, stamp, reduced)
            status[str(house)] = {"snapshot": stamp, "items": len(reduced)}

        market = market_values(daily)
        appdata[house] = {
            "snapshot": stamp,
            "days": len(daily),
            "count": len(market),
            "items": encode_items(market, {str(k): v for k, v in reduced.items()}),
        }
        when = time.strftime("%Y-%m-%d %H:%M", time.gmtime(stamp))
        note(f"| {house} | {when} | {result} | {len(reduced):,} | {len(market):,} | {len(daily)} |")

    if appdata:
        write_appdata(data_dir, appdata)
        with open(status_path, "w") as handle:
            json.dump(status, handle, indent=1, sort_keys=True)
        size = os.path.getsize(os.path.join(data_dir, "AppData.lua"))
        note()
        note(f"AppData.lua: {size:,} bytes.")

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
