# AtzeLootLog

A World of Warcraft addon that logs the loot you pick up. Currently a working
skeleton: it captures loot chat messages into SavedVariables and can be toggled
via slash command. Feature scope is still to be decided.

## Target client

- WoW Forever (custom client), flavor `wowf`
- Client path: `f:\battlenet\hots\WowForever\World of Warcraft\_forever_\`
- TOC `## Interface: 16001` (matches the other working addons on this client)
- Modern Lua API (`C_` namespaces, `CreateFrame`, etc.)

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
junction are ignored by the game.

## Current behavior

- On login: initializes `AtzeLootLogDB` (`enabled`, `entries`).
- `CHAT_MSG_LOOT`: appends `{ time, text }` entries, capped at 500.
- `/atze` (or `/atzelootlog`): shows status; `/atze on|off` toggles logging.

## Files

- `AtzeLootLog.toc` — addon metadata and load list
- `AtzeLootLog.lua` — core (event frame, DB init, loot capture, slash command)
