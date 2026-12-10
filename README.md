# TnT Raid Tools

An ArcheAge Classic addon that helps the raid leader run a raid from the raid manager window. It has four tools:

1. **Auto invites** - invite anyone who types a keyword in chat.
2. **Lead pass** - hand raid lead to whoever types a keyword.
3. **Raid sort** - keep the raid ordered into tank / healer / other groups by gear score.
4. **Mark control** - raid members give themselves an overhead sign from raid chat.

Everything is built into the raid manager: a settings panel under the raid window, an invite list on its left, and the raid sort and mark control windows on its right. The raid window itself is never resized or changed. Opening the addon's settings button shows the panel.

## Auto invites

Anyone who says an invite keyword in chat is invited to the raid.

- Press **+** in the top left of the raid window to add an invite. **X** deletes it, the arrow icon collapses or expands its card, and **Zzz** switches that one invite off without deleting it. Switched-off invites sink below the active ones (switching one back on moves it up), so active invites are always at the top of the list.
- Each invite has:
  - **Phrase** - the keyword.
  - **Channel** - `all`, `nation`, `faction`, `guild` or `whisper`.
  - **Match** - `equals` (whole message), `includes` (anywhere in the message) or `starts` (message begins with it).
  - **Blacklist mode** and **Whitelist mode** - `public`, `private` or `disabled`.
- There is no limit on the number of invites. If a message matches more than one, only one invite is sent.
- The **INVITES Enabled** checkbox in the main panel is the global switch of the addon. Turning it off stops every invite (the list is kept) and also pauses the raid sort.
- Players already in the raid are skipped.
- Tick **Invite sent message** in the box below the invite list to get a chat line (`Invited <name> on tag <keyword>`) each time an invite is sent.

### Name lists

There are two shared lists, each in a **public** and a **private** version (four in total): the **blacklist** (these players are never invited) and the **whitelist** (only these players are invited). Each invite picks which version of each list it uses, or `disabled` to ignore that list. Use the BLACKLIST / WHITELIST buttons in the main panel to add or remove names.

## Lead pass

When someone types the lead keyword (default `lead`, exact match) on the chosen channel (`whisper`, `guild` or `raid`), they must be in the raid and they are made raid leader. Tick **Only listed names** and use **EDIT LIST** to limit this to specific players. Off by default.

## Raid sort

Turn it on with the **Enabled** checkbox in the Raid Sort window (off by default). The window collapses to a header bar while it is off.

The addon reads everyone in the raid, plans the ideal layout and moves one member at a time, confirming each move in the roster before planning the next. The raid is re-checked every 10 seconds (gear scores and classes can only be read while a member is in range) and a few seconds after anyone joins or leaves. Within a role, players are sorted by gear score, highest first.

### Save GS+Class

Tick **Save GS+Class** in the Raid Sort window (off by default) to keep each player's real gear score and class on disk. Once a member has been read live with both a gear score and a class, their values are written to `AAC-TnT-RaidTools/players/<name>.dat`, once per raid (the file is not touched again until you leave or disband and start a new raid, and is skipped if the values are unchanged). Cached and disk values are never written back. Before sorting, a player whose class or gear score cannot be read and is not cached in memory is looked up in that folder, so people out of range (or after a reload) are still sorted by their last known values instead of last.

### Role detection

A player's role is decided in this order:

1. Their class, from the tank and healer class lists in `core/constants.lua`.
2. Their three skillsets: a Defense skillset makes a tank, a Vitalism skillset makes a healer (unless they also have Battlerage, Archery or Sorcery). Everyone else is an "other".
3. As a last resort, the role colour set in the raid window.

### Sort styles

The **Sort style** button switches between two layouts:

- **Party** (default): every group is 1 tank, 3 others and 1 healer, top to bottom. Group 1 gets the highest gear score of each role. A group with no tank gets an extra other instead. A short group keeps its healer in the bottom slot.
- **Class**: each role is sorted by gear score. Healers go in groups 5 and 10 (extra healers join the bottom of the tank list), tanks in groups 1 and 6 (extra tanks go first among the others). A tank group with free slots is filled with the best others: group 1 always, group 6 only when it has at least one tank. The remaining others go in groups 2, 3, 4, then group 6 if it has no tank, then 7, 8 and 9, then group 10.

Slot layout and timings (settle time, retries, move limits) are all in `core/constants.lua` under `raidSort`.

## Mark control

The window below the raid sort window lets raid members mark themselves by typing the keyword (default `mark`) in raid chat:

| Message | Sign |
| --- | --- |
| `mark` | First free sign (1 to 12); nothing happens if they already carry one |
| `mark 1` .. `mark 9` | That sign |
| `mark heart` / `mark star` / `mark x` | Sign 10 / 11 / 12 |
| `mark clear`, or asking again for the sign you carry | Removes your sign (the game toggles a sign off when it is applied again) |

Only players within 100 m count; a player too far away to be read is ignored. Tick **Only listed names** and use **EDIT LIST** to allow only some players, and/or **Same guild only** to allow only your guild (you always may). With both ticked, a player who is listed *or* in your guild may mark. Signs need raid lead, but mark control is not paused by the INVITES switch or by AFK, so it keeps working while the lead is away. Requests are sent one at a time; range, sign names and timings are in `core/constants.lua` under `marks`.

### Auto heart

Tick **Auto heart** to keep the heart (sign 10) on the healer with Songcraft who has the highest heal score within 100 m. Every 5 seconds the raid is checked: a healer (same role detection as the raid sort) with the Songcraft skillset whose heal score can be read is a candidate. Heal score is healing power raised by the average gain from heal crits: `heal_dps * (1 + heal_critical_rate% * heal_critical_bonus%)`, all from `UnitInfo`. The heart only moves to someone with a more than 0.5% higher heal score than the current holder, so tiny swings do not bounce it around. While it is on, the heart cannot be asked for, cleared or given out as a free sign from chat. The window shows who has it and how many candidates are in range. With **Save GS+Class** ticked, a healer's healing power and heal score are also saved to their player file (`healDps`, `healScore`), and the saved score is used while a candidate's heal score cannot be read live. Settings are under `marks.autoHeart` in `core/constants.lua`.

## Raid lead requirement

Auto invites and raid sort both need raid lead, so they pause (your settings are untouched) while you are in a raid of 2 or more without lead, and resume when you get it. Alone you are always allowed, since inviting someone is what makes you leader. The raid sort window shows a notice when it is paused, and a chat message is written when the state changes.

## AFK pause

The game exposes no AFK flag, so AFK is guessed from movement: if your character stays in the same spot for the chosen time (2, 5 or 10 minutes) you count as AFK. Tick **Disable if afk** in the main panel to pause the auto invites and the raid sort while you are AFK; they resume as soon as you move. The panel shows the current "afk ticks" count, and the invite and raid sort windows show a notice while paused.

## Settings

Saved under the addon folder name (`AAC-TnT-RaidTools`) using flat keys.

| Key | Meaning |
| --- | --- |
| `Invites` | List of `{Phrase, Channel, Match, BlacklistMode, WhitelistMode, Collapsed, Active}` |
| `InvitesEnabled` | Global on/off for all invites |
| `InviteSentMessage` | Chat line `Invited <name> on tag <keyword>` after each invite |
| `BlacklistPublic`, `BlacklistPrivate`, `WhitelistPublic`, `WhitelistPrivate` | The shared name lists |
| `LeadEnabled`, `LeadPhrase`, `LeadChannel` | Lead pass switch, keyword and channel |
| `LeadWhitelistEnabled`, `LeadWhitelist` | Restrict lead pass to a list of names |
| `MarkEnabled`, `MarkPhrase` | Mark control switch and keyword |
| `MarkWhitelistEnabled`, `MarkWhitelist` | Restrict self marking to a list of names |
| `MarkGuildOnly` | Only your guild may self mark (or listed names, when that is ticked too) |
| `MarkAutoHeart` | Keep the heart on the Songcraft healer with the highest heal score in range |
| `RaidSortEnabled` | Raid sort on/off |
| `RaidSortStyle` | `2` = Party (default), `1` = Class |
| `RaidSortSaveGsClass` | Save scanned gear score, class, healing power and heal score to the `players` folder |
| `DisableInvitesWhenAfk`, `AfkMinutes` | Pause invites and raid sort while AFK, and the minutes (2, 5 or 10) before that counts |

Settings saved by versions before the `Invites` list (`Invite1*` / `Invite2*` keys) are no longer migrated: re-create those invites with the **+** button.

## Sharing chat with other addons

The game gives chat to one addon at a time. When the [ChatBus](../ChatBus) addon is installed, TnT Raid Tools reads chat through it, so other addons registered with ChatBus keep working alongside it. Without ChatBus it hooks chat directly, as before.

## Development

Code layout:

- `main.lua` - addon entry point; wires the modules together and owns the single `UPDATE` callback (`core/ticker.lua`).
- `core/` - game-independent logic: `matching` (names and phrases), `settings`, `sortplan` (raid layout planner), `constants`, plus small helpers (`notify`, `guard`, `roster`, `authority`, `ticker`).
- `features/` - `raidtools` (invites, lead pass), `raidsort` (the sorter), `roles` and `playerstore` (what is known about a player) and `afkwatch`.
- `ui/` - the panel, invite list, list editors, raid sort window and shared `widgets`.

The tests cover matching, settings, the AFK counter and the raid sort planner (it plays the planner against a model of how the game places members). They need only a Lua 5.1 / LuaJIT interpreter and run in CI:

```
luajit tests/run.lua
```

## Credits

Author: Wasbeerotb. The game API reference is in `API_DOCUMENTATION.md`.
