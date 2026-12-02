# Magpie

A private auction house addon for World of Warcraft: Forever. It scans the
auction house, learns what items normally cost, and flags listings far below
that so they can be bought with one click each and resold.

Magpie has three parts, built in phases:

| Part | Where it runs | Status |
| --- | --- | --- |
| `addon/` | In game | Probe, plus Magpie's pricing and deal rules with chat commands |
| `tools/` and `.github/workflows/` | GitHub Actions, hourly | API probe and price collector |
| Updater | Your PC | Not started |

## Rules this project keeps

- Every purchase, bid, post or cancel comes from a real click or key press.
- Nothing reads game memory, sends input, or modifies the game client.
- Price data comes from in-game scans and Blizzard's public web API only.
- If Blizzard blocks or throttles a call, the feature is dropped, not worked around.
- Blizzard's EULA and addon policy are re-read before every release.

## Phase 0: the probe

Phase 0 answers the open questions before the real addon is written. Neither
part buys anything or changes anything in game.

### In game

1. Download this repository as a ZIP and copy the `addon/MagpieProbe` folder
   into the game's `Interface/AddOns` folder for WoW: Forever.
2. Log in. The chat window should show a "Magpie Probe" line.
3. Open the auction house and run these, waiting for each to report back:
   - `/mprobe browse`
   - `/mprobe search`
   - `/mprobe replicate`
4. Type `/reload`, then check the chat line says "saved data loaded correctly".
   That confirms saved data survives a reload.
5. Log out fully, log back in, and check for the same line again.
6. Send back `WTF/Account/<account>/SavedVariables/MagpieProbe.lua`.

### Blizzard's price API

1. Create a free client at https://develop.battle.net (API Access, Create Client).
2. In this repository open Settings, Secrets and variables, Actions, and add two
   repository secrets: `BNET_CLIENT_ID` and `BNET_CLIENT_SECRET`.
   Never paste them into chat or commit them.
3. Open the Actions tab, choose "API probe", and press "Run workflow".
4. The run's summary page shows which rulesets and auction houses answered.

## Price collector

`tools/collector.py` runs every hour in the "Price collector" workflow. It
downloads the auction snapshot for each configured house, reduces it to a
lowest price, a low-end price and a quantity per item, and keeps 30 days of
daily values. The result is published on the `data` branch:

- `AppData.lua` is the file the addon loads. Per item it holds a market value
  (the median of the last 14 daily values), the days and hourly snapshots of
  data behind it, and the latest lowest price, low-end price and quantity. Prices are in copper.
- `daily/` and `hours/` hold the history the next run builds on.

The `data` branch is a single commit that each run replaces, so the
repository does not grow.

## The addon

`addon/Magpie` reads the collector's `AppData.lua` and applies the deal rules.
For now it has chat commands only, with no scanning or buying yet:

- `/magpie deals` lists items whose lowest price in the latest cloud snapshot
  is far below their market value. These are leads, up to an hour old.
- `/magpie price <item id or link>` shows an item's market value.
- `/magpie house <id>` picks which auction house's prices to use.
- `/magpie status` shows what is loaded and the current settings.

To use it, copy `addon/Magpie` into `Interface/AddOns`, then replace its
`AppData.lua` with the one from the `data` branch.

### Tests

```
pip install lupa
python3 tests/test_probe.py
python3 tests/test_api_probe.py
python3 tests/test_collector.py
python3 tests/test_addon.py
```
