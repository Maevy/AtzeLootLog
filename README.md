# AtzeLootLog

A World of Warcraft addon that logs the loot a raid receives, attached to the
players who got it, with mainspec/offspec counters per player.

## Target client

- WoW Forever (custom client), flavor `wowf`
- Client path: `f:\battlenet\hots\WowForever\World of Warcraft\_forever_\`
- TOC `## Interface: 16001` (matches the other working addons on this client)
- Modern Lua API (`C_` namespaces, `Item:CreateFromItemID`, `BackdropTemplate`)

## Features

- `/atze` (or `/atzelootlog`) opens the addon window; ESC closes it.
- **New Loot Log**: name the log (e.g. "Atze guild Log"), then pick which guild
  members belong to it via a checklist (All/None helpers, everyone checked by
  default). Multiple logs are supported; the start screen lists them.
- **Delete log**: a **−** button on each log row on the start screen. Asks for
  confirmation (shows how many players and items will be removed), then deletes
  the log. If the log was being shared, viewers are returned to their scan list.
- **Main table**: one row per player with class-colored name, MS count, OS
  count, and a **+** button.
- **+ dialog**: pick a player from the dropdown, choose Mainspec/Offspec, enter
  an itemID (with icon/name preview), OK. The matching counter increases
  immediately.
- **Click-to-log**: Alt+click any item link in chat to open the add dialog
  pre-filled with that item — no ID typing. If the link matches a recent loot
  message, the looter is pre-selected in the player dropdown. Works with the
  window closed; it opens on the most recent log.
- **Detail view**: click a player name to see every item they received —
  timestamp, item icon/name/quality (resolved from the itemID via the Item
  API, with item tooltip on hover), and MS/OS tag. A **−** button removes an
  entry logged by mistake.
- **Manage Players** (button in the log table): two panels — players in the log
  with a **−** button, and guild members not yet in the log with a **+** button.
  Removing a player who has logged items asks for confirmation first; their
  entries are removed with them. Players who left the guild can still be removed.
- **Shared logs (read-only)**: the keeper presses **Share** in the log table;
  raid/party members with the addon press **Scan** on the start screen, pick the
  shared log, and see the live MS/OS table and item details read-only (no edit
  buttons). Every change the keeper makes is pushed to viewers automatically
  (chunked addon messages, paced under the chat throttle). Sharing stops with
  the toggle or on reload; viewers are returned to the scan list.
- Counters are derived from the entry lists, so removals can never desync them.
- Everything persists in `AtzeLootLogDB` (SavedVariables).

## Dev setup

The repo root *is* the addon folder. A directory junction links it into the
game's AddOns directory, so edits are live after `/reload` — no copying:

```bat
mklink /J "f:\battlenet\hots\WowForever\World of Warcraft\_forever_\Interface\AddOns\AtzeLootLog" "K:\AtzeAddons\AtzeLootLog"
```

To remove the link (does not touch the repo):

```bat
rmdir "f:\battlenet\hots\WowForever\World of Warcraft\_forever_\Interface\AddOns\AtzeLootLog"
```

WoW only reads the `.toc` and the files listed in it; `.git` and `.idea` in the
junction are ignored by the game. Changes to the `.toc` file list (new/removed
files) require a full client restart, not just `/reload`.

## Files

- `AtzeLootLog.toc` — addon metadata and load list
- `Core.lua` — SavedVariables model, log/entry CRUD, guild roster access, item
  resolution, events, slash command
- `UI.lua` — window and views (home, create, roster, log table, player detail,
  manage players) plus the add-item and remove-confirm dialogs; dependency-free,
  scroll lists with row recycling

## Branch workflow

`main` + `develop`, feature branches off `develop`
(e.g. `feature/loot-log-increment-1`). Remote: `github.com/Maevy/AtzeLootLog`.
