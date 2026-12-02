#!/usr/bin/env python3
"""Phase 0 probe of Blizzard's Game Data API for WoW: Forever auctions.

The Forever endpoints are undocumented. This script checks what actually
answers, and writes a short report. It only reads public game data.

Environment:
  BNET_CLIENT_ID, BNET_CLIENT_SECRET  developer client from develop.battle.net
  BNET_REGION                         eu (default), us, kr or tw
  MAGPIE_RULESET                      ruleset name to look for (default: Normal)
  MAGPIE_HOUSE_FILTER                 only download houses whose name contains this
  MAGPIE_SAMPLE_HOUSE                 house id to look at row by row
  MAGPIE_SAMPLE_ITEMS                 comma-separated item ids to print every row of

Uses only the Python standard library.
"""
import base64
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

REGION = os.environ.get("BNET_REGION", "eu").lower()
WANTED_RULESET = os.environ.get("MAGPIE_RULESET", "Normal").lower()
HOUSE_FILTER = os.environ.get("MAGPIE_HOUSE_FILTER", "").lower()
SAMPLE_HOUSE = os.environ.get("MAGPIE_SAMPLE_HOUSE", "")
SAMPLE_ITEMS = {int(i) for i in os.environ.get("MAGPIE_SAMPLE_ITEMS", "").split(",") if i.strip()}
HOST = f"https://{REGION}.api.blizzard.com"
NAMESPACE = f"dynamic-forever-{REGION}"
LOCALE = "en_GB" if REGION == "eu" else "en_US"
TIMEOUT = 120

report = {"region": REGION, "namespace": NAMESPACE, "calls": []}
raw = {}  # small responses printed whole, to learn their real shape
lines = []


def out(text=""):
    print(text)
    lines.append(text)


def get_token(client_id, client_secret):
    basic = base64.b64encode(f"{client_id}:{client_secret}".encode()).decode()
    request = urllib.request.Request(
        "https://oauth.battle.net/token",
        data=b"grant_type=client_credentials",
        headers={"Authorization": f"Basic {basic}"},
    )
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        return json.load(response)["access_token"]


def get(token, path, namespace=NAMESPACE):
    """Returns (status, headers, parsed JSON or None). Never raises on HTTP errors."""
    query = urllib.parse.urlencode({"namespace": namespace, "locale": LOCALE})
    request = urllib.request.Request(
        f"{HOST}{path}?{query}", headers={"Authorization": f"Bearer {token}"}
    )
    record = {"path": path, "namespace": namespace}
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
            raw = response.read()
            record.update(
                status=response.status,
                bytes=len(raw),
                last_modified=response.headers.get("Last-Modified"),
            )
            body = json.loads(raw)
    except urllib.error.HTTPError as error:
        record.update(status=error.code, error=error.read()[:300].decode("utf-8", "replace"))
        body = None
    except Exception as error:  # network trouble, bad JSON
        record.update(status=None, error=repr(error)[:300])
        body = None
    report["calls"].append(record)
    out(f"- `{path}`: {record.get('status')}"
        + (f", {record['bytes']:,} bytes" if "bytes" in record else "")
        + (f", last modified {record['last_modified']}" if record.get("last_modified") else ""))
    return record.get("status"), record, body


def name_of(entry):
    if not isinstance(entry, dict):
        return ""
    name = entry.get("name")
    if isinstance(name, dict):
        return str(name.get(LOCALE) or name.get("name") or next(iter(name.values()), ""))
    return str(name) if name else ""


def first_list(body):
    """Finds the first list of dicts in a response, whatever its key is called."""
    if not isinstance(body, dict):
        return None, []
    for key, value in body.items():
        if isinstance(value, list) and value and isinstance(value[0], dict):
            return key, value
    return None, []


def describe_listing(body):
    key, rows = first_list(body)
    info = {"top_level_keys": sorted(body.keys()), "list_key": key, "rows": len(rows)}
    if rows:
        info["row_keys"] = sorted(rows[0].keys())
        info["sample"] = rows[0]
        item_ids = set()
        for row in rows:
            item = row.get("item")
            if isinstance(item, dict) and "id" in item:
                item_ids.add(item["id"])
        info["distinct_items"] = len(item_ids)
    return info


def variant_of(item):
    """A short label for what distinguishes versions of the same item id."""
    parts = []
    for modifier in item.get("modifiers") or []:
        if isinstance(modifier, dict):
            parts.append(f"m{modifier.get('type')}={modifier.get('value')}")
    if item.get("bonus_lists"):
        parts.append("b" + "/".join(str(b) for b in item["bonus_lists"]))
    return ",".join(parts)


def describe_variants(kind, body):
    """How items split into versions, and every row of the sampled items."""
    _, rows = first_list(body)
    versions, samples = {}, []
    for row in rows:
        item = row.get("item")
        if not isinstance(item, dict) or "id" not in item:
            continue
        versions.setdefault(item["id"], set()).add(variant_of(item))
        if item["id"] in SAMPLE_ITEMS and len(samples) < 120:
            samples.append(row)
    several = [len(v) for v in versions.values() if len(v) > 1]
    out()
    out(f"### Versions in house {SAMPLE_HOUSE} ({kind})")
    out(f"- item ids: {len(versions):,}; with more than one version: {len(several):,}")
    out(f"- id and version pairs: {sum(len(v) for v in versions.values()):,}")
    if several:
        out(f"- most versions for one id: {max(several)}")
    keys = {}
    for row in rows[:50000]:
        for key in (row.get("item") or {}):
            keys[key] = keys.get(key, 0) + 1
    out(f"- item keys in the first 50,000 rows: {json.dumps(keys, sort_keys=True)}")
    out("```json")
    for row in rows[:3] + samples:
        out(json.dumps(row, separators=(",", ":")))
    out("```")


def main():
    client_id = os.environ.get("BNET_CLIENT_ID")
    client_secret = os.environ.get("BNET_CLIENT_SECRET")
    if not client_id or not client_secret:
        out("## Magpie API probe: skipped")
        out("The `BNET_CLIENT_ID` and `BNET_CLIENT_SECRET` secrets are not set.")
        return 0

    out(f"## Magpie API probe: {REGION.upper()}, namespace `{NAMESPACE}`")
    try:
        token = get_token(client_id, client_secret)
    except Exception as error:
        out(f"Could not get an access token: {error!r}")
        return 1
    out("Access token: OK")
    out()
    out("### Calls")

    status, _, index = get(token, "/data/wow/ruleset/index")
    _, rulesets = first_list(index)
    report["rulesets"] = [{"id": r.get("id"), "name": name_of(r)} for r in rulesets]
    raw["ruleset index"] = index

    # The index may only carry ids, so ask each ruleset for its own record
    # and its own list of houses.
    for ruleset in rulesets:
        rid = ruleset.get("id")
        if rid is None:
            continue
        _, _, detail = get(token, f"/data/wow/ruleset/{rid}")
        raw[f"ruleset {rid}"] = detail
        if isinstance(detail, dict) and not name_of(ruleset):
            ruleset["name"] = detail.get("name") or detail.get("type") or detail.get("category")
        _, _, own_houses = get(token, f"/data/wow/ruleset/{rid}/auctions/")
        raw[f"ruleset {rid} houses"] = own_houses
    report["rulesets"] = [{"id": r.get("id"), "name": name_of(r)} for r in rulesets]

    chosen = None
    for ruleset in rulesets:
        if WANTED_RULESET in name_of(ruleset).lower():
            chosen = ruleset
            break
    if chosen is None and rulesets:
        chosen = rulesets[0]
    ruleset_id = chosen.get("id") if chosen else 2
    report["chosen_ruleset"] = {"id": ruleset_id, "name": name_of(chosen) if chosen else None}

    houses = []
    for suffix in ("/auctions/", "/auctions", "/auctions/index"):
        status, _, body = get(token, f"/data/wow/ruleset/{ruleset_id}{suffix}")
        if status == 200:
            _, houses = first_list(body)
            report["house_index_keys"] = sorted(body.keys()) if isinstance(body, dict) else None
            if houses:
                break
    report["houses"] = [{"id": h.get("id"), "name": name_of(h)} for h in houses]

    report["listings"] = []
    deferred = []
    for house in houses:
        house_id = house.get("id")
        if house_id is None:
            continue
        if HOUSE_FILTER and HOUSE_FILTER not in name_of(house).lower():
            continue
        entry = {"house": house_id, "name": name_of(house)}
        for kind, suffix in (("items", ""), ("commodities", "/commodities")):
            status, record, body = get(
                token, f"/data/wow/ruleset/{ruleset_id}/auctions/{house_id}{suffix}"
            )
            if status == 200 and isinstance(body, dict):
                if str(house_id) == SAMPLE_HOUSE:
                    deferred.append((kind, body))
                entry[kind] = describe_listing(body)
                entry[kind]["last_modified"] = record.get("last_modified")
                entry[kind]["bytes"] = record.get("bytes")
            else:
                entry[kind] = {"status": status}
        report["listings"].append(entry)

    # Reference checks that other tools reported as missing on Forever.
    get(token, "/data/wow/connected-realm/index")
    get(token, "/data/wow/realm/index")
    get(token, "/data/wow/item/19019", namespace=f"static-forever-{REGION}")

    # Crafting data, for flagging materials cheaper than what they make.
    static = f"static-forever-{REGION}"
    _, _, professions = get(token, "/data/wow/profession/index", namespace=static)
    raw["profession index"] = professions
    _, entries = first_list(professions)
    for entry in entries[:2]:
        pid = entry.get("id")
        _, _, detail = get(token, f"/data/wow/profession/{pid}", namespace=static)
        raw[f"profession {pid}"] = detail
        _, tiers = first_list(detail)
        for tier in tiers[:1]:
            _, _, tier_body = get(
                token, f"/data/wow/profession/{pid}/skill-tier/{tier.get('id')}", namespace=static)
            raw[f"profession {pid} tier {tier.get('id')}"] = tier_body
            recipe_id = None
            for category in (tier_body or {}).get("categories") or []:
                for recipe in category.get("recipes") or []:
                    recipe_id = recipe.get("id")
                    break
                if recipe_id:
                    break
            if recipe_id:
                _, _, recipe = get(token, f"/data/wow/recipe/{recipe_id}", namespace=static)
                raw[f"recipe {recipe_id}"] = recipe
    _, _, item = get(token, "/data/wow/item/2589", namespace=static)
    raw["item 2589"] = item

    out()
    out("### Rulesets")
    for ruleset in report["rulesets"]:
        marker = " (chosen)" if ruleset["id"] == ruleset_id else ""
        out(f"- {ruleset['id']}: {ruleset['name']}{marker}")
    if not report["rulesets"]:
        out("- none returned")

    out()
    out("### Auction houses")
    out("| House | Name | Item auctions | Distinct items | Commodity rows | Last modified |")
    out("| --- | --- | --- | --- | --- | --- |")
    for entry in report["listings"]:
        items = entry.get("items", {})
        commodities = entry.get("commodities", {})
        out("| {} | {} | {} | {} | {} | {} |".format(
            entry["house"], entry["name"] or "",
            items.get("rows", f"HTTP {items.get('status')}"),
            items.get("distinct_items", ""),
            commodities.get("rows", f"HTTP {commodities.get('status')}"),
            items.get("last_modified") or commodities.get("last_modified") or "",
        ))
    if not report["listings"]:
        out("| none | | | | | |")

    for entry in report["listings"]:
        for kind in ("items", "commodities"):
            info = entry.get(kind, {})
            if info.get("sample"):
                out()
                out(f"### Sample {kind} row (house {entry['house']})")
                out("```json")
                out(json.dumps(info["sample"], indent=2)[:1500])
                out("```")
                break
        else:
            continue
        break

    for kind, body in deferred:
        describe_variants(kind, body)

    for label, body in raw.items():
        out()
        out(f"### Raw: {label}")
        out("```json")
        out(json.dumps(body, indent=1)[:2500])
        out("```")

    with open("api-probe-report.json", "w") as handle:
        json.dump(report, handle, indent=2)

    working = any(e.get("items", {}).get("rows") or e.get("commodities", {}).get("rows")
                  for e in report["listings"])
    out()
    out("**Result: auction data is available.**" if working
        else "**Result: no auction data came back. See the calls above.**")
    return 0


if __name__ == "__main__":
    code = main()
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as handle:
            handle.write("\n".join(lines) + "\n")
    sys.exit(code)
