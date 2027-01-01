-- TnT Raid Tools constants
local api = require("api")

local Constants = {
    addonName = "AAC-TnT-RaidTools", -- addon folder name, also the GetSettings id
    folderPath = api.baseDir .. "/AAC-TnT-RaidTools/",
    displayName = "TnT Raid Tools",
    version = "1.1.0",

    -- ---- invites / lead pass -------------------------------------------------------------------
    -- Chat channel id each selection matches; "*" matches any channel id.
    channels = {all = "*", nation = 6, faction = 14, guild = 7, whisper = -3, raid = 5},
    channelOrder = {"all", "nation", "faction", "guild", "whisper"}, -- order the button cycles through
    leadChannelOrder = {"whisper", "guild", "raid"}, -- lead pass only listens on these
    listModes = {"public", "private", "disabled"}, -- blacklist / whitelist mode per invite
    matches = {"equals", "includes", "starts"},

    -- ---- sounds --------------------------------------------------------------------------------
    buttonSound = "auction_put_up", -- click sound of the icon / checkbox buttons (a DING in AAC)
    -- Two sounds played together for an action (SetSounds keys).
    actionSounds = {
        expand = {"option", "mail"}, -- opening an invite card
        collapse = {"option", "skill_book"}, -- collapsing an invite card
        addInvite = {"store", "raid_team"}, -- the + button
    },

    -- ---- RaidStats addon (optional) -----------------------------------------------------------
    -- Slots of api._Addons.AdvStats.GetData(unit) used when RaidStats is installed. Slots 8-16 are its
    -- "normalized" values (buffs averaged out, so they do not swing with zeal, rhythm and the like);
    -- slots 1-7 and 15 are the live ones. Ode scores auto heart; melee + ranged + magic attack added up
    -- ranks the damage dealers in the raid sort, healing power the healers, and melee + ranged + magic
    -- health (effective health against each damage type) added up the tanks.
    raidStats = {
        odeSlot = 16, -- normalized Ode to Recovery (15 = live)
        attackSlots = {8, 9, 10}, -- normalized melee, ranged, magic attack (1, 2, 3 = live)
        healSlot = 11, -- normalized healing power (4 = live)
        healthSlots = {12, 13, 14}, -- normalized melee, ranged, magic health (5, 6, 7 = live)
        -- Sorting and auto heart use each player's highest score read (features/peaks.lua), not the
        -- live one. A high read longer ago than this is ignored and the next read replaces it.
        peakMaxAgeSec = 4 * 3600,
        -- Reading the same value again renews its time; the player's file is rewritten for that
        -- (with no new value) at most this often.
        peakRefreshSec = 3600,
    },

    -- ---- raid sort -----------------------------------------------------------------------------
    sortStyle = {class = 1, party = 2}, -- values of the RaidSortStyle setting
    sortStyles = {1, 2}, -- raid sort layouts the Style button cycles through
    sortStyleNames = {[1] = "Class", [2] = "Party"},
    raidSort = {
        -- Class style: tanks / healers / everyone else are placed in these raid groups (5 slots each).
        -- A class in both class lists counts as a tank (tank list is checked first).
        -- Healer overflow joins the bottom of the tanks, tank overflow the top of the others.
        tankGroups = {1, 6},
        healerGroups = {5, 10},
        otherGroups = {2, 3, 4, 7, 8, 9},
        -- A tank group with free slots is filled up with the best others before the other groups are;
        -- a group listed here only when at least one tank was placed in it. Without a tank it is filled
        -- like an other group, in group-number order (party 6 after parties 2, 3, 4, before 7, 8, 9).
        backfillNeedsTank = {[6] = true},
        -- Others left over once the other groups are full go here, in this order.
        overflowGroups = {6, 10},
        groupSize = 5,
        maxMembers = 50,

        -- timings
        recheckMs = 10000, -- re-read the raid this often (picks up gear scores of people now in range)
        settleMs = 3000, -- wait this long after someone joins/leaves before sorting; every further join/leave restarts the wait
        sendDelayMs = 20, -- wait this long between planning a move and sending it
        moveDelayMs = 150, -- wait after sending a move before checking that it took effect
        pollMs = 125, -- how often to check while waiting for a move to show up in the roster
        moveTimeoutMs = 4000, -- a move that has not shown up after this long counts as failed
        maxRetries = 3, -- failed moves in a row (while you are lead) re-planned before giving up and stopping
        maxMovesPerRun = 120, -- safety cap for one sorting run

        -- Role detection. A class in tankClasses / healerClasses decides the role directly.
        tankClasses = {"Skullknight", "Nightcloak", "Dreambreaker", "Abolisher", "Templar", "Hexblade"},
        healerClasses = {"Confessor", "Cleric", "Hierophant", "Templar", "Soothsayer", "Edgewalker"},
        -- A class that is in neither list is matched by its skillsets instead (read from the player's own
        -- three skillset ids): a tank skillset makes a tank; else a healer skillset makes a healer unless
        -- the player also has one of the excluded skillsets (damage specs).
        tankSkillsets = {"Defense"},
        healerSkillsets = {"Vitalism"},
        healerExcludedSkillsets = {"Battlerage", "Archery", "Sorcery"},
        -- The game's GetSkillsetNameById returns internal names. Lookup to the names players know.
        -- Confirmed against dumped players: fight, illusion, adamant, will, magic, romance, vocation.
        -- death, wild, love are assumed (Occultism, Archery, Vitalism); predator and trooper unknown.
        skillsetDisplayNames = {
            fight = "Battlerage", illusion = "Witchcraft", adamant = "Defense", will = "Auramancy",
            death = "Occultism", wild = "Archery", magic = "Sorcery", vocation = "Shadowplay",
            romance = "Songcraft", love = "Vitalism",
        },
        -- Last resort for a player whose class and skillsets cannot be read: the role colour they set in
        -- the raid window. Maps the id Team:GetRole returns to "tank" / "healer" / "other". An id
        -- not listed here is ignored.
        roleColors = {[0] = "other", [1] = "tank", [2] = "healer", [3] = "other"}, -- 0 blue, 1 green, 2 pink, 3 red

        -- "Save GS+Class" writes one small file per player (name, className, gearScore, healDps,
        -- healScore) to this folder (relative to the addons folder) and reads it back for a player whose
        -- class, gear score or heal score (used by auto heart) cannot be read right now.
        playersFolder = "AAC-TnT-RaidTools/players",
    },

    -- ---- mark control (self marking from raid chat) ------------------------------------------
    -- "<keyword>" gives the first free sign in freeOrder, "<keyword> 1".."<keyword> 9" that sign,
    -- and "<keyword> <word>" the sign in `named`. Asking for the sign you already carry, or
    -- "<keyword> <clearWord>", removes your sign. Only raid chat, only speakers within rangeM meters.
    marks = {
        channel = "raid", -- key of `channels`
        rangeM = 100,
        named = {x = 12, star = 11, heart = 10},
        clearWord = "clear",
        signNames = {[10] = "Heart", [11] = "Star", [12] = "X"}, -- for log lines; others print their number
        freeOrder = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12},
        queueDelayMs = 300, -- gap between two sign sets (the Raid Info sign menu route cannot overlap)
        reserveMs = 3000, -- a sign just handed out counts as taken this long (the server applies it late)
        -- "Auto heart": the heart goes to the healer with Songcraft who has the highest heal score within
        -- rangeM. Heal score = healing power * (1 + heal crit rate% * heal crit bonus%), all three read
        -- from the UnitInfo stats table. While it is on, nobody can take or clear the heart from chat.
        autoHeart = {
            sign = 10, -- heart
            skillset = "Songcraft",
            healDpsKey = "heal_dps", -- healing power
            critRateKey = "heal_critical_rate", -- heal crit chance, %
            critBonusKey = "heal_critical_bonus", -- extra healing on a crit, %
            -- With the RaidStats addon installed, candidates are scored by its Ode value instead (see raidStats).
            scanMs = 5000, -- re-check this often
            switchMargin = 0.005, -- move the heart only to someone with more than 0.5% higher heal score
        },
    },

    -- ---- AFK guess -----------------------------------------------------------------------------
    -- The game exposes no AFK flag, so you count as AFK when your world position stays put.
    -- Every intervalMs your position is compared with the previous one; staying within `tolerance` on
    -- x, y and z adds a point, any bigger move resets the points. The AFK limit is the chosen number of
    -- minutes (setting AfkMinutes, one of minuteOptions) converted to points.
    afk = {intervalMs = 5000, tolerance = 1, minuteOptions = {2, 5, 10}},

    -- ---- UI layout -----------------------------------------------------------------------------
    -- Window below the raid window: the main panel (mainHeight) and the list editors that replace
    -- it while open (editorHeight). The raid window itself is never resized.
    panel = {width = 600, mainHeight = 228, editorHeight = 360, gap = 4},
    -- Raid sort window on the right side of the raid window
    sortPanel = {width = 300, height = 252, headerHeight = 36, gap = 4},
    -- Mark control window, below the raid sort window
    markPanel = {width = 300, height = 262, headerHeight = 36, gap = 4},
    -- Invite list window on the left side of the raid window: a header, then a scrolling stack of invite cards.
    -- A card is a header row (collapse checkbox, title, X) plus a body that is hidden when collapsed.
    invitePanel = {
        width = 300, height = 420, headerHeight = 30, gap = 4,
        cardHeaderHeight = 36, cardBodyHeight = 126, cardGap = 4, scrollWidth = 18,
    },
    -- Small box below the invite list window: the "Invite sent message" checkbox.
    inviteMessagePanel = {height = 38, gap = 4},
    inviteMessageFilter = 4, -- chat message filter for the "Invited <name> on tag <keyword>" line
}

return Constants
