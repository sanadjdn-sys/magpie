#!/usr/bin/env python3
"""Downloads every profession recipe for Magpie's crafting flips.

Asks Blizzard's Game Data API for each profession, its recipes, what each
recipe makes and what it uses, and writes Recipes.lua for the addon.
Recipes only change with a game patch, so this runs by hand, not hourly.

It only reads public game data. It never touches the game or its files.

Environment:
  BNET_CLIENT_ID, BNET_CLIENT_SECRET  developer client from develop.battle.net
  BNET_REGION                         eu (default)

Usage:
  python3 tools/recipes.py --out FILE

Uses only the Python standard library.
"""
import argparse
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

REGION = os.environ.get("BNET_REGION", "eu").lower()
HOST = f"https://{REGION}.api.blizzard.com"
NAMESPACE = f"static-forever-{REGION}"
TIMEOUT = 60
WORKERS = 6
RECIPES_VERSION = 1


def get_token(client_id, client_secret):
    basic = base64.b64encode(f"{client_id}:{client_secret}".encode()).decode()
    request = urllib.request.Request(
        "https://oauth.battle.net/token",
        data=b"grant_type=client_credentials",
        headers={"Authorization": f"Basic {basic}"},
    )
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        return json.load(response)["access_token"]


def fetch(token, path, tries=4):
    """Returns the decoded body, or None when the API has no such thing."""
    query = urllib.parse.urlencode({"namespace": NAMESPACE, "locale": "en_GB"})
    request = urllib.request.Request(
        f"{HOST}{path}?{query}", headers={"Authorization": f"Bearer {token}"})
    for attempt in range(tries):
        try:
            with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            if error.code == 404:
                return None
            if error.code not in (429, 500, 502, 503, 504) or attempt == tries - 1:
                raise
        except (urllib.error.URLError, TimeoutError):
            if attempt == tries - 1:
                raise
        time.sleep(2 ** attempt)
    return None


def crafted(recipe):
    """The item a recipe makes, preferring the Horde one where they differ."""
    for key in ("crafted_item", "horde_crafted_item", "alliance_crafted_item"):
        item = recipe.get(key)
        if isinstance(item, dict) and item.get("id"):
            return int(item["id"])
    return None


def crafted_quantity(recipe):
    amount = recipe.get("crafted_quantity") or {}
    if amount.get("value"):
        return float(amount["value"])
    if amount.get("minimum") and amount.get("maximum"):
        return (float(amount["minimum"]) + float(amount["maximum"])) / 2
    return 1.0


def reduce_recipe(recipe):
    """Returns (recipe id, item made, amount made, [(reagent id, amount)]),
    or None when the recipe makes no item or uses nothing."""
    if not isinstance(recipe, dict):
        return None
    made = crafted(recipe)
    reagents = []
    for entry in recipe.get("reagents") or []:
        reagent = (entry.get("reagent") or {}).get("id")
        amount = entry.get("quantity")
        if reagent and amount:
            reagents.append((int(reagent), int(amount)))
    if not made or not reagents or not recipe.get("id"):
        return None
    return int(recipe["id"]), made, crafted_quantity(recipe), reagents


def number(value):
    return str(int(value)) if float(value).is_integer() else f"{value:.2f}".rstrip("0")


def encode(recipes):
    """recipeId,itemMade,amountMade,reagent:amount,... joined with ';'."""
    parts = []
    for recipe_id, made, amount, reagents in sorted(recipes):
        fields = [str(recipe_id), str(made), number(amount)]
        fields += [f"{reagent}:{count}" for reagent, count in reagents]
        parts.append(",".join(fields))
    return ";".join(parts)


def recipe_ids(tier):
    found = []
    for category in (tier or {}).get("categories") or []:
        for recipe in category.get("recipes") or []:
            if recipe.get("id"):
                found.append(int(recipe["id"]))
    return found


def collect(token):
    """Returns [{id, name, recipes}] for professions that make something."""
    index = fetch(token, "/data/wow/profession/index") or {}
    professions = []
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        for entry in index.get("professions") or []:
            pid, name = entry.get("id"), entry.get("name") or ""
            if not pid or "[DNT]" in name or "Test" in name:
                continue
            detail = fetch(token, f"/data/wow/profession/{pid}") or {}
            ids = []
            for tier in detail.get("skill_tiers") or []:
                ids += recipe_ids(fetch(token, f"/data/wow/profession/{pid}/skill-tier/{tier.get('id')}"))
            ids = sorted(set(ids))
            bodies = pool.map(lambda rid: fetch(token, f"/data/wow/recipe/{rid}"), ids)
            recipes = [r for r in map(reduce_recipe, bodies) if r]
            print(f"{name}: {len(ids)} recipes, {len(recipes)} make an item from materials")
            if recipes:
                professions.append({"id": int(pid), "name": name, "recipes": recipes})
    return sorted(professions, key=lambda p: p["name"])


def write_lua(path, professions):
    lines = [
        "-- Generated by tools/recipes.py. Do not edit by hand.",
        "-- Recipe data comes from Blizzard's Game Data API. Magpie is not affiliated with or endorsed by Blizzard.",
        "-- Each recipe: recipeId,itemMade,amountMade,reagent:amount,...",
        "MagpieRecipes = {",
        f"  version = {RECIPES_VERSION},",
        f"  generated = {int(time.time())},",
        "  professions = {",
    ]
    for profession in professions:
        name = profession["name"].replace("\\", "").replace('"', "")
        lines += [
            f'    {{ id = {profession["id"]}, name = "{name}", count = {len(profession["recipes"])},',
            f'      recipes = "{encode(profession["recipes"])}" }},',
        ]
    lines += ["  },", "}", ""]
    with open(path, "w") as handle:
        handle.write("\n".join(lines))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    client_id = os.environ.get("BNET_CLIENT_ID")
    client_secret = os.environ.get("BNET_CLIENT_SECRET")
    if not client_id or not client_secret:
        print("BNET_CLIENT_ID and BNET_CLIENT_SECRET must be set.")
        return 1
    professions = collect(get_token(client_id, client_secret))
    if not professions:
        print("No recipes came back. Nothing written.")
        return 1
    write_lua(args.out, professions)
    print(f"Wrote {sum(len(p['recipes']) for p in professions)} recipes for {len(professions)} professions.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
