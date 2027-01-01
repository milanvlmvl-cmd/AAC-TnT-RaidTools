# TnT Raid Tools

An ArcheAge Classic addon that helps the raid leader run a raid. It adds four tools to the raid manager window:

1. **Auto invites** - invite anyone who types a keyword in chat.
2. **Lead pass** - give raid lead to whoever types a keyword.
3. **Raid sort** - keep the raid sorted into tank / healer / damage groups.
4. **Mark control** - raid members give themselves an overhead sign from raid chat.

Click the addon's settings button to open the panel under the raid window.

## Auto invites

Anyone who types an invite keyword in chat gets invited.

- **+** (top left of the raid window) adds an invite, **X** deletes it, **Zzz** switches it off.
- Each invite has a **phrase**, a **channel** (`all`, `nation`, `faction`, `guild`, `whisper`) and a **match** type (`equals`, `includes`, `starts`).
- Each invite can use a **blacklist** (never invite) and a **whitelist** (only invite these), in a public or private version. Edit the lists with the BLACKLIST / WHITELIST buttons.
- **INVITES Enabled** is the main on/off switch. Turning it off also pauses raid sort.
- Tick **Invite sent message** to get a chat line for each invite.

## Lead pass

When someone in the raid types the lead keyword (default `lead`) on the chosen channel, they become raid leader. Tick **Only listed names** to limit this to certain players. Off by default.

## Raid sort

Tick **Enabled** in the Raid Sort window. The addon moves people one at a time until the raid matches the layout, and re-checks every 10 seconds.

Two layouts (**Sort style** button):

- **Party** (default): each group is 1 tank, 3 damage, 1 healer. The best of each go in group 1.
- **Class**: tanks in groups 1 and 6, healers in groups 5 and 10, damage in the rest.

**Ranking:** players are ranked by gear score. With the [RaidStats](https://github.com/Draygo-aac/aac-raidstats) addon installed they are ranked by RaidStats instead:

| Role | Ranked by |
| --- | --- |
| Tanks | Health (melee + ranged + magic) |
| Healers | Healing power |
| Damage | Attack (melee + ranged + magic) |

The addon uses each player's best value from the last 4 hours, so a debuff or walking out of range does not drop them down the list.

**Roles** come from the player's class, then their skillsets (Defense = tank, Vitalism = healer), then the role colour in the raid window.

**Save GS+Class:** tick it to save each player's gear score, class and RaidStats values in the `players` folder. Players who are out of range, or were seen in an earlier session, are then still sorted correctly.

## Mark control

Raid members type the keyword (default `mark`) in raid chat:

| Message | Sign |
| --- | --- |
| `mark` | First free sign |
| `mark 1` .. `mark 9` | That sign |
| `mark heart` / `mark star` / `mark x` | Sign 10 / 11 / 12 |
| `mark clear` | Removes your sign |

Only players within 100 m count. You can limit it to listed names and/or your guild. Signs need raid lead.

### Auto heart

Tick **Auto heart** to keep the heart on the best Songcraft healer within 100 m. Without RaidStats "best" means highest healing power (crits included); with RaidStats it means the highest Ode to Recovery heal. The heart only moves when someone is clearly better, and nobody can take it from chat while this is on.

## Pauses

- **No raid lead:** auto invites and raid sort pause until you get lead.
- **AFK:** tick **Disable if afk** to pause them when your character has not moved for 2, 5 or 10 minutes. They resume when you move.

Mark control keeps working in both cases.

## Other addons

- **[RaidStats](https://github.com/Draygo-aac/aac-raidstats):** used for raid sort ranking and auto heart when installed.
- **[ChatBus](../ChatBus):** when installed, chat is shared through it so other chat addons keep working. Only the channels your enabled invites, lead pass and mark control use are requested; an active invite on `all` requests every channel.

## Settings and tuning

Settings are saved under `AAC-TnT-RaidTools`. Layouts, ranges, timings and the RaidStats options live in `core/constants.lua`.

## Development

- `main.lua` - entry point.
- `core/` - game-independent logic (matching, settings, raid layout planner, constants, RaidStats link).
- `features/` - invites, lead pass, raid sort, marks, roles, player files, RaidStats highs, AFK.
- `ui/` - windows and widgets.

Tests need only Lua 5.1 / LuaJIT:

```
luajit tests/run.lua
```

## Credits

Author: Wasbeerotb. Game API reference: `API_DOCUMENTATION.md`.
