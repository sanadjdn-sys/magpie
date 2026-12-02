# Magpie

A private auction house addon for World of Warcraft: Forever. It scans the
auction house, learns what items normally cost, and flags listings far below
that so they can be bought with one click each and resold.

Magpie has three parts, built in phases:

| Part | Where it runs | Status |
| --- | --- | --- |
| `addon/` | In game | Phase 0 probe only |
| `tools/` and `.github/workflows/` | GitHub Actions, hourly | Phase 0 API probe only |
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

### Tests

```
pip install lupa
python3 tests/test_probe.py
python3 tests/test_api_probe.py
```
