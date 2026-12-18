# Magpie

A private auction house addon for World of Warcraft: Forever. It scans the
auction house, learns what items normally cost, and flags listings far below
that so they can be bought with one click each and resold.

Magpie has three parts, built in phases:

| Part | Where it runs | Status |
| --- | --- | --- |
| `addon/` | In game | Probe, plus Magpie: scanner, deals window and click-to-buy |
| `tools/` and `.github/workflows/` | GitHub Actions, hourly | API probe and price collector |
| Updater | Your PC | `Update prices.bat` in the addon folder |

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
lowest price, a low-end price and a quantity per item, and keeps 14 days of
daily values. The low-end price of an hour is never above the median of the
5 cheapest listings, so one silly listing cannot move it. The result is published on the `data` branch:

- `seen/` and `sales/` hold the last snapshot's auction ids and the units
  that left the house per day, which give the sell speed.
- `AppData.lua` is the file the addon loads. Per item it holds a market value
  (the median of the last 5 daily values, lowered to the middle price that listings actually left the house at once 3 units have been seen going), the days and hourly snapshots of
  data behind it, and the latest lowest price, low-end price and quantity. Prices are in copper.
- `daily/` and `hours/` hold the history the next run builds on.
- `tod/` holds, per item selling at least once a day, how far each hour of
  the day sits from the item's own middle price of the last 24 hours, fading
  over about two weeks. Where the cheapest and dearest hours are at least 8%
  apart and well outside the day-to-day noise, `AppData.lua` carries them
  (`timeOfDay`, UTC hours) and the addon's item tooltip shows "Cheapest
  around" and "Dearest around" in local time.

The `data` branch is a single commit that each run replaces, so the
repository does not grow.

## The addon

`addon/Magpie` reads the collector's `AppData.lua`, scans the auction house
and lists what is priced far below its market value.

Install: copy `addon/Magpie` into `Interface/AddOns`, then run
`Install auto-update.bat` inside it once (Windows). From then on a scheduled
task runs `Update prices.bat` every hour, and a launcher in the Startup
folder runs it at each Windows sign-in. Both start it through
`Code\Run hidden.vbs`, so no command window opens while you play; the
desktop shortcut "Update Magpie" still shows one. That script downloads the addon's
own files from the `release` branch and the newest `AppData.lua` from the
`data` branch, so neither needs installing by hand again. `/reload` picks
up whatever arrived. `Remove auto-update.bat` undoes it, and on macOS
`update-prices.command` does one update when run. An addon cannot download
anything itself, which is why this runs outside the game.

Several PCs, one WoW account: the game keeps add-on data only on the PC
(`WTF\Account\<account>\SavedVariables\Magpie.lua`) and never uploads it, so
profit, lists and settings would differ per PC. Run `Set up sync.bat` once on
each PC (game closed, start with the PC whose history to keep) and pick a
cloud folder such as OneDrive or Dropbox. Each update then runs
`Code\Sync.ps1`, which copies `Magpie.lua` whole to or from
`<cloud>\Magpie sync\<account>`, newest copy wins. It never reads the file,
and skips while the game runs. Quit and double-click "Update Magpie" before
switching PCs. Delete `Sync folder.txt` to stop. Windows only.

An installed Magpie folder holds only the update scripts and `Magpie.toc`
at the top (the game needs that file there). The addon's code is in `Code`,
the price file and recipe list in `Data`, and the icons in `Media`.
`python3 tools/package.py Magpie.zip` builds that folder for a first install.
In the repository, `addon/Magpie` also still carries the old flat files
frozen at 0.6.1, so that an updater older than 0.7.0 keeps a working addon
on its first run and tidies the folder on its second. They can be deleted
once every install has updated.

The `release` branch is what players receive. It is moved forward to `main`
by hand when a build is ready: `git push origin main:release`.

In game, open the auction house and click the **Magpie** tab at the bottom,
after the game's own tabs (and any another addon added, such as
Auctionator's). Magpie then fills the auction house's page; clicking one of
the game's tabs goes back to it.
The setting "Sit inside the auction house window" turns this off.

1. Press **Scan**. One full scan takes under a minute and only reads.
2. Each deal has a **Check** button. It looks up that item's live listings
   and prices the deal again from the real cheapest buyout.
3. The button then reads **Buy** with the exact cost. One click buys that one
   auction. Stackable goods ask the game for a quote first and need a
   **Confirm** click.

The **Sell** button switches the list to your bags: every unbound item with
a known price, a suggested price, and a **Post** button that posts that one
stack. The suggestion is just under the lowest listing when that listing is
near or above the usual price, and the usual price otherwise.
`/magpie sell` and `/magpie post <n> [gold]` do the same from chat.

The list has columns for the item and its price; **Now**, what the other
listings go for (the 3rd cheapest unit after the one you'd buy, from the
hourly price file, grey with a ~ when the listings have changed since, and
live after Check) and how far under it the price is; the **5-day** average
and how far under that; **Quick**, the profit from relisting at Now, and
**Hold**, the profit from waiting for the 5-day average; and how many sell a
day. An item shows when Hold clears your settings, or when Quick does with a Now that is up to date and no more than 1.25 times the 5-day average (one dear listing is not a market).

Every tab is a table with the same layout. Hovering a row, or any item
tooltip, shows a graph of the item's lowest daily price over the last two
weeks, with lines across for the row's price, Now and the 5-day average
(turn it off in the settings). On the Sell tab every post says in chat what
the game answered, and a post the game never answers is reported after a few
seconds. Clicking a column heading
sorts by it. Right-click a row to put that item on the skip list, which
keeps it out of every later scan (`/magpie skip clear` undoes all skips).
Away from the auction house the window floats and remembers where it was
dragged to.

The minimap button opens the settings menu on a left-click and the deals
window on a right-click. The menu changes the same settings as
`/magpie set`, switches the deal sound, tooltip prices and the minimap
button on or off, and picks the professions for crafting flips.

**Watch list.** `/magpie watch <item id or link> <gold>` flags that item at
or under your own price on every scan, whatever its usual price is.
`/magpie watch` lists the items and `/magpie unwatch <item>` removes one.

**Crafting flips.** The **Craft** tab and `/magpie craft` list recipes whose
materials cost less on the auction house than the thing they make sells for,
for the professions switched on in the settings menu. Materials are priced
at what the cheapest stock is listed for; a material the auction house has
never listed (usually a vendor one) is left out of the cost and mentioned.
The recipe list is `Recipes.lua`, written by `tools/recipes.py` from
Blizzard's API. Run the "Recipe list" workflow after a game patch and copy
the file from the `recipes` branch into `addon/Magpie`.

**Shop tab.** Type part of a name and press Search (or `/magpie find
<name>`) to list matching items with their lowest price. **Check** reads one
item's live listings and **Buy** takes the cheapest. Right-click a result to
put it on your shopping list. A list holds items with how many you want and,
optionally, the most to pay for one: `/magpie list add <item> [how many]
[gold each]`, `list remove`, `list use <name>` and `list delete <name>`.
Bought amounts count down on the list. On the Craft tab, **Shop materials**
turns a recipe's materials into the list "Crafting".

**Auctions tab.** Lists your own auctions when you open it: sold ones, then
ones the price file shows as undercut, each with a **Cancel** button for
that one auction. Sold auctions are recorded once, and `/magpie log` then
shows real income and the real profit on things bought through Magpie.

**Undercut alerts, on every character.** Each character's auctions are
remembered in Magpie's saved variables (account-wide) when it opens the
Auctions tab or posts through Magpie. After every full scan, and a few
seconds after logging in (from the price file), Magpie says in chat which
of them, on any character, something cheaper now undercuts, with a sound.
Other characters' auctions show on the Auctions tab marked "on <name>".
To repost, Cancel (the item goes to your mailbox) and post it again from the
Sell tab. Nothing is cancelled or posted by itself. Turn the alerts off in
the settings menu.

**Fresher lowest prices.** Every full scan's lowest prices are kept in the
saved variables and used, until a newer price file arrives, for "Lowest
listed" on tooltips, the Sell tab's suggested price, the Shop tab and the
undercut alerts.

**Risk flags.** Deals can carry amber words after the name: *thin* (under
2 sold a day), *swings* (the daily low moved 2x or more over two weeks) and,
after a Check, *1 seller* (one seller holds 60% or more of what is listed).
The row's tooltip explains each.

**Posting.** On the Sell tab the - and + buttons choose how many of a stack
to post (shift moves five). `/magpie set length 1|2|3` picks 12, 24 or 48
hour auctions and `/magpie set undercut <percent>` how far under the lowest
listing the suggested price sits.

Nothing is bought, looked up or scanned without a click or a typed command,
and each click does one step for one item. A scan never repeats by itself unless you turn on "Keep scanning while the Deals tab is open" in the settings (off by default). That setting only reads listings: it rescans about a minute after the last scan ended, only while the Deals tab is on screen with the auction house open, and stops while you are marked away or are checking or buying something. Buying is always your own clicks.

Commands:

- `/magpie` lists every command. `/magpie show` opens or closes the window. `/magpie scan` starts a scan.
- `/magpie found`, `/magpie check <n>`, `/magpie buy <n>` do the same steps
  from chat.
- `/magpie deals` lists leads from the cloud price file alone, up to an hour old.
- `/magpie price <item id or link>` shows an item's market value.
- `/magpie set` shows the deal settings. `/magpie set profit 2`,
  `set spend 100` and `set sales 0.5` change them, and `/magpie set defaults`
  restores them. A deal is anything that makes at least the smallest profit
  after the 5% cut, within the spend cap; no discount is asked for.
- `/magpie log` lists purchases made through Magpie with the gold spent and
  the profit to expect if each sells at its usual price. `/magpie log clear`
  empties it.
- `/magpie status` shows what is loaded and the current settings.

Gear with random stats is priced per version when the price file knows that
version, and falls back to the item's shared average (marked in the list)
when it does not. After a scan, chat reports how many scanned versions had
their own price.

Once the collector has a day of comparisons it also publishes how many units
of each item leave the auction house per day. Items selling slower than
`/magpie set sales` (default 0.3 a day) are not flagged. A listing that
vanished with time to spare counts as sold, so cancelled auctions inflate
the figure a little.

Stackable goods are flagged as if every unit listed sold at the lowest price;
Check then keeps only the units that really are cheap.

## Data source

Price data comes from Blizzard Entertainment's Game Data API and is provided
as is. Magpie is a free fan project. It is not affiliated with or endorsed by
Blizzard Entertainment. No price history older than 14 days is kept, and the
project collects no personal data.

### Tests

```
pip install lupa
python3 tests/test_probe.py
python3 tests/test_api_probe.py
python3 tests/test_collector.py
python3 tests/test_addon.py
```
