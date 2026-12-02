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
