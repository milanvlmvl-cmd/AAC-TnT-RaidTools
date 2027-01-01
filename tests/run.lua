-- Plain-Lua tests for the parts of the addon that do not need the game: name / phrase matching,
-- invite ordering and the raid sort planner. Run from the addon folder:  luajit tests/run.lua
-- (any Lua 5.1 / LuaJIT works).

-- "AAC-TnT-RaidTools/x/y" resolves to ./x/y.lua whatever the folder is called
table.insert(package.loaders or package.searchers, 2, function(name)
    local rel = name:match("^AAC%-TnT%-RaidTools/(.+)$")
    if rel then
        local chunk = loadfile(rel .. ".lua")
        if chunk then return chunk end
    end
end)

-- stand-in for the game's `api` module: only what the tested modules touch while loading
local saved = {}
package.preload["api"] = function()
    return {
        baseDir = "addons",
        GetSettings = function() return saved end,
        SaveSettings = function() end,
    }
end

local passed, failed = 0, 0
local function check(ok, message)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. message) end
end
local function equal(actual, expected, message)
    check(actual == expected, message .. " (got " .. tostring(actual) .. ", expected " .. tostring(expected) .. ")")
end

local Matching = require("AAC-TnT-RaidTools/core/matching")
local settings = require("AAC-TnT-RaidTools/core/settings")
local constants = require("AAC-TnT-RaidTools/core/constants")
local SortPlan = require("AAC-TnT-RaidTools/core/sortplan")
local AfkWatch = require("AAC-TnT-RaidTools/features/afkwatch")

-- ---------------------------------------------------------------------------------------------
-- Matching
-- ---------------------------------------------------------------------------------------------
equal(Matching.normalizeName("  Ann  "), "ann", "normalizeName trims and lowercases")
equal(Matching.normalizeName(nil), "", "normalizeName of nil")
local names = Matching.splitNames("Ann, bob ,ANN,,Cy")
equal(#names, 3, "splitNames drops blanks and case-insensitive duplicates")
equal(names[1] .. names[2] .. names[3], "AnnbobCy", "splitNames keeps first spelling and order")
check(Matching.lookup({"Ann", "Bob"}).ann == true, "lookup is keyed by lowercase name")

check(Matching.matchesPhrase("X", "x", "equals"), "equals ignores case")
check(not Matching.matchesPhrase("x please", "x", "equals"), "equals needs the whole message")
check(Matching.matchesPhrase("x please", "x", "starts"), "starts matches the beginning")
check(not Matching.matchesPhrase("please x", "x", "starts"), "starts does not match the middle")
check(Matching.matchesPhrase("please x now", "x", "includes"), "includes matches anywhere")
check(not Matching.matchesPhrase("anything", "", "includes"), "an empty phrase never matches")
check(Matching.matchesPhrase("a.b", ".", "includes"), "phrase is plain text, not a pattern")

check(Matching.channelAllowed(7, "guild"), "guild id matches guild")
check(not Matching.channelAllowed(6, "guild"), "nation id does not match guild")
check(Matching.channelAllowed(99, "all"), "all matches any channel id")
check(not Matching.channelAllowed(7, "nonsense"), "unknown channel selection never matches")

local invite = {channel = "all", match = "equals", phrase = "x", blacklistEnabled = true, whitelistEnabled = true}
local black, white = Matching.lookup({"Bad"}), Matching.lookup({"Good", "Bad"})
check(Matching.check({name = "Good", text = "x"}, 1, invite, black, white), "listed name with the phrase passes")
local ok, reason = Matching.check({name = "Bad", text = "x"}, 1, invite, black, white)
check(not ok and reason == "name is blacklisted", "blacklisted name is rejected")
ok, reason = Matching.check({name = "Other", text = "x"}, 1, invite, black, white)
check(not ok and reason == "name is not whitelisted", "unlisted name is rejected when the whitelist is on")
ok = Matching.check({name = "Good", text = "y"}, 1, invite, black, white)
check(not ok, "wrong phrase is rejected")

-- ---------------------------------------------------------------------------------------------
-- Settings: invite ordering and normalising
-- ---------------------------------------------------------------------------------------------
local list = {{Phrase = "a", Active = false}, {Phrase = "b"}, {Phrase = "c", Active = false}, {Phrase = "d"}}
local activeCount, moved = settings.SortInvites(list)
equal(activeCount, 2, "SortInvites counts active invites")
check(moved, "SortInvites reports a move")
equal(list[1].Phrase .. list[2].Phrase .. list[3].Phrase .. list[4].Phrase, "bdac", "active first, order kept inside each group")
check(select(2, settings.SortInvites(list)) == false, "a sorted list does not move again")

saved = {Invites = {{Phrase = 5, Channel = "bogus", Match = "starts"}}, LeadChannel = "all", AfkMinutes = 7, RaidSortStyle = 9}
settings.Reset()
local invites = settings.GetInvites()
equal(invites[1].Phrase, "x", "invalid phrase falls back to the default")
equal(invites[1].Channel, "all", "invalid channel falls back to the default")
equal(invites[1].Match, "starts", "valid match is kept")
equal(settings.Get("LeadChannel"), "whisper", "lead channel 'all' is no longer valid")
equal(settings.Get("AfkMinutes"), 2, "unknown AFK minutes fall back")
equal(settings.Get("RaidSortStyle"), constants.sortStyle.party, "unknown sort style falls back")
equal(settings.ActiveListKey("Blacklist", "private"), "BlacklistPrivate", "ActiveListKey private")
equal(settings.ActiveListKey("Whitelist", "disabled"), nil, "ActiveListKey disabled")
saved = {}
settings.Reset()

-- ---------------------------------------------------------------------------------------------
-- AFK watch
-- ---------------------------------------------------------------------------------------------
do
    local limit = AfkWatch.Limit() -- default 2 minutes
    equal(limit, math.floor(2 * 60000 / constants.afk.intervalMs), "AFK limit from the default minutes")
    local state, event = AfkWatch.Step(nil, 0, 0, 0)
    equal(event, nil, "first reading gives no event")
    for _ = 1, limit - 1 do state, event = AfkWatch.Step(state, 0.5, 0, 0) end
    equal(event, nil, "no event before the limit")
    state, event = AfkWatch.Step(state, 0, 0, 0)
    equal(event, "afk", "event when the limit is reached")
    state, event = AfkWatch.Step(state, 0, 0, 0)
    equal(event, nil, "no second afk event while staying put")
    equal(state.points, limit, "points stay at the limit")
    state, event = AfkWatch.Step(state, 50, 0, 0)
    equal(event, "back", "moving ends AFK")
    equal(state.points, 0, "moving resets the points")
end

-- ---------------------------------------------------------------------------------------------
-- Raid sort planner
-- ---------------------------------------------------------------------------------------------
local cfg = constants.raidSort

local function member(name, role, gs) return {name = name, role = role, gs = gs} end

-- Plays NextMove against the game's placement rules (SortPlan.Apply) until it has nothing to do.
-- Returns the final layout, the number of moves, and an error text when something went wrong.
local function settle(current, desired)
    local moves = 0
    while true do
        local from, to = SortPlan.NextMove(current, desired, cfg.maxMembers, cfg.groupSize)
        if from == nil then return current, moves end
        moves = moves + 1
        if moves > 400 then return current, moves, "did not finish in 400 moves" end
        if current[from] == nil then return current, moves, "moved from empty slot " .. from end
        if SortPlan.Apply(current, from, to, cfg.groupSize) == false then
            return current, moves, "move " .. from .. " -> " .. to .. " has no effect in the game"
        end
    end
end

local function scatter(members, seed)
    math.randomseed(seed)
    local slots = {}
    for slot = 1, cfg.maxMembers do slots[slot] = slot end
    for i = #slots, 2, -1 do
        local j = math.random(i)
        slots[i], slots[j] = slots[j], slots[i]
    end
    local current = {}
    for i, m in ipairs(members) do current[slots[i]] = m.name end
    return current
end

local function randomRaid(size, seed)
    math.randomseed(seed)
    local roles = {"tank", "healer", "other", "other", "other"}
    local members = {}
    for i = 1, size do
        members[i] = member("P" .. i, roles[math.random(#roles)], math.random(1000, 4000))
    end
    return members
end

local function groupOf(slot) return math.ceil(slot / cfg.groupSize) end
local function slotOf(layout, name)
    for slot, who in pairs(layout) do if who == name then return slot end end
end

-- Class style: roles land in their own groups, best gear score first
do
    local members = {
        member("T1", "tank", 3000), member("T2", "tank", 3500), member("H1", "healer", 2000),
        member("H2", "healer", 2500), member("D1", "other", 1000), member("D2", "other", 4000),
    }
    local desired = SortPlan.Build(members, cfg)
    equal(desired[1], "T2", "class style: best tank in the first tank slot")
    equal(desired[2], "T1", "class style: next tank after")
    equal(desired[21], "H2", "class style: best healer first in group 5")
    equal(desired[22], "H1", "class style: next healer")
    equal(desired[3], "D2", "class style: short tank group 1 backfilled with the others")
    equal(desired[4], "D1", "class style: backfilled others keep their order")
    equal(desired[6], nil, "class style: group 2 emptied by the backfill")
end

local function others(count, from)
    local list = {}
    for i = 1, count do list[i] = member("D" .. (from + i - 1), "other", 2000 - (from + i - 1)) end
    return list
end
local function with(list, extra)
    for _, m in ipairs(extra) do list[#list + 1] = m end
    return list
end

-- Class style: group 1 backfilled with the best others; tankless group 6 comes after groups 2-4
do
    local desired = SortPlan.Build(with({member("T1", "tank", 3000)}, others(25, 1)), cfg)
    equal(desired[1], "T1", "class: tank on top of group 1")
    equal(desired[2], "D1", "class: best other backfills group 1")
    equal(desired[5], "D4", "class: group 1 full")
    equal(desired[6], "D5", "class: next other starts group 2")
    equal(desired[20], "D19", "class: groups 2-4 full")
    equal(desired[26], "D20", "class: tankless group 6 filled after group 4")
    equal(desired[30], "D24", "class: group 6 full")
    equal(desired[31], "D25", "class: then group 7")
end

-- Tankless group 6 stays empty while groups 2-4 have room
do
    local desired = SortPlan.Build(with({member("T1", "tank", 3000)}, others(10, 1)), cfg)
    equal(desired[26], nil, "class: group 6 untouched while groups 2-4 have room")
    equal(desired[11], "D10", "class: others still in group 3")
end

-- Group 6 with a tank is backfilled right after group 1
do
    local members = {}
    for i = 1, 6 do members[i] = member("T" .. i, "tank", 3000 - i) end
    local desired = SortPlan.Build(with(members, others(12, 1)), cfg)
    equal(desired[26], "T6", "class: sixth tank in group 6")
    equal(desired[27], "D1", "class: group 6 backfilled with the best others")
    equal(desired[30], "D4", "class: group 6 full")
    equal(desired[6], "D5", "class: rest of the others start in group 2")
end

-- Healer overflow joins the bottom of the tanks
do
    local members = {member("T1", "tank", 100)}
    for i = 1, 11 do members[#members + 1] = member("H" .. i, "healer", 3000 - i) end
    local desired = SortPlan.Build(members, cfg)
    equal(desired[21], "H1", "class: best healer in group 5")
    equal(desired[46], "H6", "class: sixth healer in group 10")
    equal(desired[1], "T1", "class: real tank first")
    equal(desired[2], "H11", "class: overflow healer after the tanks")
end

-- Tank overflow goes to the top of the others
do
    local members = {}
    for i = 1, 11 do members[i] = member("T" .. i, "tank", 3000 - i) end
    local desired = SortPlan.Build(with(members, {member("D1", "other", 9999)}), cfg)
    equal(desired[30], "T10", "class: tank groups full")
    equal(desired[6], "T11", "class: overflow tank before the others")
    equal(desired[7], "D1", "class: others after the overflow tank")
end

-- Others beyond the other groups (and tankless group 6) go to group 10
do
    local desired = SortPlan.Build(with({member("T1", "tank", 3000)}, others(41, 1)), cfg)
    equal(desired[26], "D20", "class: tankless group 6 after group 4")
    equal(desired[45], "D39", "class: other groups full")
    equal(desired[46], "D40", "class: then group 10")
    equal(desired[47], "D41", "class: group 10 packed from the top")
end

-- Party style: each group is tank, others, healer
do
    local members = {}
    for i = 1, 4 do members[#members + 1] = member("T" .. i, "tank", 3000 - i) end
    for i = 1, 4 do members[#members + 1] = member("H" .. i, "healer", 2000 - i) end
    for i = 1, 12 do members[#members + 1] = member("D" .. i, "other", 1000 - i) end
    local desired = SortPlan.BuildStyle2(members, cfg)
    equal(desired[1], "T1", "party style: group 1 starts with the best tank")
    equal(desired[5], "H1", "party style: group 1 ends with the best healer")
    equal(desired[6], "T2", "party style: group 2 starts with the next tank")
    equal(desired[2], "D1", "party style: best other fills group 1")
    local seen = 0
    for _ in pairs(desired) do seen = seen + 1 end
    equal(seen, #members, "party style: everybody is placed exactly once")
end

-- RaidStats scores: others by attack, healers by heal, tanks by health; members without
-- a score come after those with one, in gear score order
do
    local function scored(name, role, gs, attack, heal, health)
        local m = member(name, role, gs)
        m.attack, m.heal, m.health = attack, heal, health
        return m
    end
    local members = {
        scored("T1", "tank", 3000, 9000, nil, 90000), scored("T2", "tank", 3500, 100, nil, 60000),
        scored("H1", "healer", 4000, nil, 1500), scored("H2", "healer", 2000, nil, 2500),
        scored("H3", "healer", 4500, nil, nil),
        scored("D1", "other", 4000, 1000, nil), scored("D2", "other", 2000, 3000, nil),
        scored("D3", "other", 4900, nil, nil), scored("D4", "other", 3000, nil, nil),
    }
    local desired = SortPlan.Build(members, cfg)
    equal(desired[1], "T1", "raidstats: tank with most health first (not gear score)")
    equal(desired[2], "T2", "raidstats: next tank by health")
    equal(desired[21], "H2", "raidstats: healer with most healing power first")
    equal(desired[22], "H1", "raidstats: next healer by healing power")
    equal(desired[23], "H3", "raidstats: healer without a heal score after the scored ones")
    equal(desired[3], "D2", "raidstats: other with most attack first (tank group backfill)")
    equal(desired[4], "D1", "raidstats: next other by attack")
    equal(desired[5], "D3", "raidstats: unscored others after, best gear score first")
    equal(desired[6], "D4", "raidstats: then the next unscored other")
    local party = SortPlan.BuildStyle2(members, cfg)
    equal(party[1], "T1", "raidstats party: most health tanks group 1")
    equal(party[2], "D2", "raidstats party: best attack fills group 1")
    equal(party[5], "H2", "raidstats party: best healing power heals group 1")
end

-- Tanks beyond the tank groups are not lost
do
    local members = {}
    for i = 1, 3 do members[#members + 1] = member("T" .. i, "tank", 3000 - i) end
    local desired = SortPlan.Build(members, {tankGroups = {1}, healerGroups = {2}, otherGroups = {3}, groupSize = 1, maxMembers = 3})
    local placed = {}
    for _, name in pairs(desired) do placed[name] = true end
    check(placed.T1 and placed.T2 and placed.T3, "overflow tanks are placed in other slots")
end

-- NextMove always finishes, never wastes a move on something the game ignores, and every member ends
-- up in the group the plan wants
for seed = 1, 60 do
    local size = 1 + (seed * 7) % cfg.maxMembers
    local members = randomRaid(size, seed)
    for style = 1, 2 do
        local desired = style == 1 and SortPlan.Build(members, cfg) or SortPlan.BuildStyle2(members, cfg)
        local final, moves, problem = settle(scatter(members, seed * 31 + style), desired)
        local label = "seed " .. seed .. " style " .. style .. " (" .. size .. " members)"
        check(problem == nil, label .. ": " .. tostring(problem))
        local misplaced = 0
        for slot, name in pairs(desired) do
            local at = slotOf(final, name)
            if at == nil or groupOf(at) ~= groupOf(slot) then misplaced = misplaced + 1 end
        end
        equal(misplaced, 0, label .. ": members outside their planned group after " .. moves .. " moves")
        if style == 1 then
            -- class style has no anchored groups: the whole layout must match exactly
            local different = 0
            for slot, name in pairs(desired) do if final[slot] ~= name then different = different + 1 end end
            equal(different, 0, label .. ": slots differing from the plan")
        end
    end
end

-- A raid that already matches the plan needs no move
do
    local members = randomRaid(20, 5)
    local desired = SortPlan.Build(members, cfg)
    local from = SortPlan.NextMove(desired, desired, cfg.maxMembers, cfg.groupSize)
    equal(from, nil, "a sorted raid needs no move")
end

-- ---------------------------------------------------------------------------------------------
-- Mark control
-- ---------------------------------------------------------------------------------------------
do
    local parse = Matching.parseMarkRequest
    equal(parse("mark", "mark"), "free", "bare keyword asks for a free sign")
    equal(parse("  MARK  ", "mark"), "free", "keyword ignores case and outer spaces")
    equal(parse("mark 4", "mark"), 4, "keyword + digit picks that sign")
    equal(parse("mark 1", "mark"), 1, "lowest digit sign")
    equal(parse("mark 9", "mark"), 9, "highest digit sign")
    equal(parse("mark   7", "mark"), 7, "several spaces before the argument")
    equal(parse("mark x", "mark"), 12, "x is sign 12")
    equal(parse("Mark STAR", "mark"), 11, "star is sign 11")
    equal(parse("mark heart", "mark"), 10, "heart is sign 10")
    equal(parse("mark 0", "mark"), nil, "0 is not a sign")
    equal(parse("mark 10", "mark"), nil, "two digits are ignored")
    equal(parse("mark foo", "mark"), nil, "unknown word is ignored")
    equal(parse("mark 4 please", "mark"), nil, "extra words are ignored")
    equal(parse("markus", "mark"), nil, "keyword must be a whole word")
    equal(parse("please mark", "mark"), nil, "keyword must start the message")
    equal(parse("sign 3", "Sign"), 3, "custom keyword")
    equal(parse("mark", ""), nil, "empty keyword never matches")
    equal(parse(nil, "mark"), nil, "nil message")

    local MarkControl = require("AAC-TnT-RaidTools/features/markcontrol")
    local order = constants.marks.freeOrder
    local function takenSet(list)
        local set = {}
        for _, sign in ipairs(list) do set[sign] = true end
        return function(sign) return set[sign] == true end
    end
    equal(MarkControl.PickFree(order, takenSet({})), 1, "free pick starts at sign 1")
    equal(MarkControl.PickFree(order, takenSet({1, 2, 4})), 3, "free pick skips taken signs")
    equal(MarkControl.PickFree(order, takenSet({1, 2, 3, 4, 5, 6, 7, 8, 9})), 10, "free pick moves on to heart after 9")
    equal(MarkControl.PickFree(order, takenSet(order)), nil, "no free sign when all 12 are taken")

    equal(parse("mark clear", "mark"), "clear", "clear word")
    equal(parse("MARK Clear", "mark"), "clear", "clear word ignores case")

    -- HandleChat + Update against a stubbed game: who holds which sign, and what was sent
    local api = require("api")
    local Marks = require("AAC-TnT-RaidTools/features/raidmarks")
    local Authority = require("AAC-TnT-RaidTools/core/authority")
    local holders = {} -- lowercase name -> sign
    local sent = {} -- "set Ann 4" / "clear Ann 4"
    api.Unit = {
        UnitName = function(_, unit) if unit == "player" then return "Lead" end end,
        UnitDistance = function() return 10 end,
    }
    Marks.Slot = function() return 2 end
    Marks.Get = function(name) return holders[name:lower()] end
    Marks.IsFree = function(sign)
        for _, s in pairs(holders) do if s == sign then return false end end
        return true
    end
    Marks.Set = function(name, sign) sent[#sent + 1] = "set " .. name .. " " .. sign; holders[name:lower()] = sign; return true end
    Marks.Clear = function(name, sign) sent[#sent + 1] = "clear " .. name .. " " .. sign; holders[name:lower()] = nil; return true end
    Authority.IsLead = function() return true end
    settings.Update("MarkEnabled", true)
    local RAID = constants.channels.raid
    local function run(...)
        MarkControl.Reset()
        sent = {}
        for _, line in ipairs({...}) do MarkControl.HandleChat(RAID, line[1], line[2]) end
        for _ = 1, 20 do MarkControl.Update(constants.marks.queueDelayMs) end
        return table.concat(sent, ", ")
    end

    holders = {}
    equal(run({"Ann", "mark 4"}), "set Ann 4", "numbered request sets the sign")
    holders = {ann = 4}
    equal(run({"Ann", "mark 4"}), "clear Ann 4", "asking for the sign you carry clears it")
    holders = {ann = 11}
    equal(run({"Ann", "mark star"}), "clear Ann 11", "named sign you carry clears it")
    holders = {ann = 4}
    equal(run({"Ann", "mark 5"}), "set Ann 5", "a different sign replaces yours")
    holders = {ann = 4}
    equal(run({"Ann", "mark clear"}), "clear Ann 4", "clear word removes your sign")
    holders = {}
    equal(run({"Ann", "mark clear"}), "", "clear without a sign does nothing")
    holders = {}
    equal(run({"Ann", "mark 4"}, {"Ann", "mark 4"}), "", "same sign twice before it is sent cancels it")
    holders = {}
    equal(run({"Ann", "mark 4"}, {"Ann", "mark clear"}), "", "clear before it is sent cancels it")
    holders = {ann = 4}
    equal(run({"Ann", "mark 4"}, {"Ann", "mark 4"}), "", "clear asked twice before it is sent cancels it")
    holders = {bob = 1}
    equal(run({"Ann", "mark"}, {"Cy", "mark"}), "set Ann 2, set Cy 3", "free requests skip held and just given signs")
    holders = {ann = 4}
    equal(run({"Ann", "mark"}), "", "free request while marked does nothing")
    holders = {}
    equal(run({"Ann", "mark"}, {"Ann", "mark clear"}), "", "free request taken back by clear")
    api.Unit.UnitDistance = function() return 150 end
    holders = {}
    equal(run({"Ann", "mark 4"}), "", "out of range is ignored")
    equal(run({"Lead", "mark 4"}), "set Lead 4", "you are always in range")
    api.Unit.UnitDistance = function() return 10 end
    equal(run({"Ann", "mark 4"}), "set Ann 4", "back in range")
    settings.Update("MarkWhitelistEnabled", true)
    settings.Update("MarkWhitelist", {"Bob"})
    holders = {}
    equal(run({"Ann", "mark 4"}, {"Bob", "mark 5"}), "set Bob 5", "only listed names")
    settings.Update("MarkWhitelistEnabled", false)

    -- same guild only (every stubbed speaker sits in slot 2, so "team2" carries their guild)
    local myGuild, theirGuild = "TnT", "TnT"
    api.Unit.GetUnitId = function(_, unit) return unit end
    api.Unit.GetUnitInfoById = function(_, id)
        if id == "player" then return {expeditionName = myGuild} end
        return {expeditionName = theirGuild}
    end
    settings.Update("MarkGuildOnly", true)
    holders = {}
    equal(run({"Ann", "mark 4"}), "set Ann 4", "guild only: same guild may mark")
    theirGuild = "Other"
    holders = {}
    equal(run({"Ann", "mark 4"}), "", "guild only: other guild is ignored")
    theirGuild = nil
    equal(run({"Ann", "mark 4"}), "", "guild only: no guild is ignored")
    myGuild, theirGuild = nil, nil
    equal(run({"Ann", "mark 4"}), "", "guild only: nobody matches while you have no guild")
    equal(run({"Lead", "mark 4"}), "set Lead 4", "guild only: you always may")
    myGuild, theirGuild = "TnT", "Other"
    settings.Update("MarkWhitelistEnabled", true) -- MarkWhitelist is still {"Bob"}
    holders = {}
    equal(run({"Ann", "mark 4"}, {"Bob", "mark 5"}), "set Bob 5", "guild + list: listed outsider may mark")
    theirGuild = "TnT"
    holders = {}
    equal(run({"Ann", "mark 4"}), "set Ann 4", "guild + list: unlisted guild member may mark")
    settings.Update("MarkGuildOnly", false)
    settings.Update("MarkWhitelistEnabled", false)

    check(MarkControl.Allowed(false, false, function() return false end, function() return false end), "no restriction allows all")
    check(not MarkControl.Allowed(true, false, function() return false end, function() return true end), "list only ignores guild")
    check(not MarkControl.Allowed(false, true, function() return true end, function() return false end), "guild only ignores list")
    holders = {}
    MarkControl.Reset()
    sent = {}
    MarkControl.HandleChat(constants.channels.guild, "Ann", "mark 4")
    MarkControl.Update(1000)
    equal(#sent, 0, "guild chat is ignored")
    -- Auto heart owns the heart: chat cannot take it, clear it, or get it as a free sign
    settings.Update("MarkAutoHeart", true)
    holders = {}
    equal(run({"Ann", "mark heart"}), "", "auto heart: heart cannot be asked for")
    holders = {ann = 10}
    equal(run({"Ann", "mark clear"}), "", "auto heart: heart cannot be cleared")
    holders = {a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8, i = 9}
    equal(run({"Ann", "mark"}), "set Ann 11", "auto heart: free pick skips the heart")
    holders = {}
    equal(run({"Ann", "mark star"}), "set Ann 11", "auto heart: other signs still work")
    settings.Update("MarkAutoHeart", false)

    settings.Update("MarkEnabled", false)
    equal(run({"Ann", "mark 4"}), "", "disabled does nothing")

    local AutoHeart = require("AAC-TnT-RaidTools/features/autoheart")
    local function c(name, score) return {name = name, key = name:lower(), score = score} end
    local function pickName(list, holderKey)
        local pick = AutoHeart.Pick(list, holderKey, 0.10)
        return pick and pick.name or nil
    end
    equal(pickName({}, nil), nil, "auto heart: nobody to pick")
    equal(pickName({c("Ann", 800), c("Bob", 1200)}, nil), "Bob", "auto heart: highest healing power wins")
    equal(pickName({c("Ann", 800), c("Bob", 1200)}, "bob"), nil, "auto heart: best already holds it")
    equal(pickName({c("Ann", 1100), c("Bob", 1050)}, "bob"), nil, "auto heart: within the margin the holder keeps it")
    equal(pickName({c("Ann", 1200), c("Bob", 1050)}, "bob"), "Ann", "auto heart: more than the margin moves it")
    equal(pickName({c("Ann", 900)}, "zed"), "Ann", "auto heart: holder not a candidate loses it")

    -- RaidStats: read from api._Addons.AdvStats.GetData when that addon is loaded
    local api = require("api")
    local RaidStats = require("AAC-TnT-RaidTools/core/raidstats")
    local slots = constants.raidStats
    check(not RaidStats.Installed(), "raidstats: not installed by default")
    equal(RaidStats.Scores("team1"), nil, "raidstats: no scores without RaidStats")
    local fake = {
        team1 = {ode = 1234.56, attack = {100, 0, 50.04}, heal = 2000, health = {30000, 25000, 20000}},
        team2 = {ode = 0, attack = {0, 0, 0}, heal = 0, health = {0, 0, 0}},
    }
    api._Addons = {AdvStats = {GetData = function(unit)
        if unit == "team3" then error("no unit info") end
        local data = {}
        local f = fake[unit]
        if f then
            data[slots.odeSlot], data[slots.healSlot] = f.ode, f.heal
            for i, slot in ipairs(slots.attackSlots) do data[slot] = f.attack[i] end
            for i, slot in ipairs(slots.healthSlots) do data[slot] = f.health[i] end
        end
        return data
    end}}
    check(RaidStats.Installed(), "raidstats: found on api._Addons")
    local scores = RaidStats.Scores("team1")
    equal(scores.ode, 1234.6, "raidstats: Ode read and rounded to one decimal")
    equal(scores.attack, 150, "raidstats: attack is melee + ranged + magic")
    equal(scores.heal, 2000, "raidstats: healing power read")
    equal(scores.health, 75000, "raidstats: health is melee + ranged + magic")
    scores = RaidStats.Scores("team2")
    check(scores.ode == nil and scores.attack == nil and scores.heal == nil and scores.health == nil, "raidstats: zero values are not scores")
    equal(RaidStats.Scores("team3"), nil, "raidstats: a RaidStats error gives no scores")
    equal(RaidStats.Scores("team4").ode, nil, "raidstats: missing slots give no Ode")
    api._Addons = nil

    local Roles = require("AAC-TnT-RaidTools/features/roles")
    equal(Roles.HealScore(1000, 0, 50), 1000, "heal score: no crit chance adds nothing")
    equal(Roles.HealScore(1000, 20, 50), 1100, "heal score: 20% crit for +50% adds 10%")
    equal(Roles.HealScore(1708.2, 10, 50), 1793.6, "heal score: rounded to one decimal")
    equal(Roles.HealScore(1000, nil, nil), 1000, "heal score: missing crit stats count as 0")
end

-- ---------------------------------------------------------------------------------------------
-- RaidStats highs (features/peaks.lua) and their player file fields
-- ---------------------------------------------------------------------------------------------
do
    local api = require("api")
    local files, writes = {}, 0
    local clock = 1000000
    api.File = {
        Read = function(_, path) return files[path] end,
        Write = function(_, path, record) files[path] = record; writes = writes + 1 end,
    }
    api.Time = {GetLocalTime = function() return clock end}
    local PlayerStore = require("AAC-TnT-RaidTools/features/playerstore")
    local Peaks = require("AAC-TnT-RaidTools/features/peaks")
    local hour = 3600
    PlayerStore.Reset(); Peaks.Reset()

    -- in memory only (Save GS+Class off)
    local out = Peaks.Update("Cy", {attack = 1500.9, ode = 800}, false)
    check(out.attack == 1500 and out.ode == 800, "peaks: first read is the high (rounded down)")
    out = Peaks.Update("Cy", {attack = 1200}, false)
    equal(out.attack, 1500, "peaks: a lower read keeps the high")
    out = Peaks.Update("Cy", nil, false)
    equal(out.ode, 800, "peaks: high kept while the player cannot be read")
    equal(writes, 0, "peaks: nothing written without Save GS+Class")
    clock = clock + 4 * hour + 1
    out = Peaks.Update("Cy", nil, false)
    check(out.attack == nil and out.ode == nil, "peaks: a high older than 4 hours is ignored")
    out = Peaks.Update("Cy", {attack = 1200}, false)
    equal(out.attack, 1200, "peaks: after expiry a lower read becomes the high")
    clock = clock + 3 * hour
    out = Peaks.Update("Cy", {attack = 1200}, false)
    clock = clock + 3 * hour
    out = Peaks.Update("Cy", nil, false)
    equal(out.attack, 1200, "peaks: reading the same value again renews its time")

    -- with the player file (Save GS+Class on)
    local path = PlayerStore.Path("Ann")
    files[path] = {name = "Ann", className = "Cleric", gearScore = 3000, healDps = 900, healScore = 990}
    out = Peaks.Update("Ann", {attack = 1500.9, heal = 2500.2, ode = 1700}, true)
    equal(writes, 1, "peaks file: a first read is written")
    equal(files[path].bestAttack, 1500, "peaks file: attack saved rounded down")
    equal(files[path].bestOde, 1700, "peaks file: Ode saved")
    equal(files[path].bestOdeAt, clock, "peaks file: time of the Ode read saved")
    equal(files[path].bestHealth, nil, "peaks file: unread health not saved")
    equal(files[path].className, "Cleric", "peaks file: class kept")
    equal(files[path].healScore, 990, "peaks file: heal score kept")

    clock = clock + 60
    Peaks.Update("Ann", {attack = 1200, heal = 2500.8}, true)
    equal(writes, 1, "peaks file: lower or same reads within the hour do not rewrite")
    Peaks.Update("Ann", {attack = 1400, health = 60000}, true)
    equal(writes, 2, "peaks file: a new high rewrites")
    equal(files[path].bestAttack, 1500, "peaks file: attack keeps its high")
    equal(files[path].bestHealth, 60000, "peaks file: new health high saved")
    clock = clock + hour
    Peaks.Update("Ann", {heal = 2500}, true)
    equal(writes, 3, "peaks file: same value an hour later renews the saved time")
    equal(files[path].bestHealAt, clock, "peaks file: renewed heal time")

    PlayerStore.Observe("Ann", "Cleric", 3100, 950, 1040)
    equal(files[path].gearScore, 3100, "peaks file: a normal save still updates gear score")
    equal(files[path].bestOde, 1700, "peaks file: a normal save keeps the highs")
    equal(files[path].bestHealAt, clock, "peaks file: a normal save keeps the times")

    -- a new session reads the file; old highs are ignored
    PlayerStore.Reset(); Peaks.Reset()
    out = Peaks.Update("Ann", nil, true)
    check(out.heal == 2500 and out.ode == 1700, "peaks file: highs read back in a new session")
    clock = clock + 4 * hour + 1
    PlayerStore.Reset(); Peaks.Reset()
    out = Peaks.Update("Ann", nil, true)
    check(out.heal == nil and out.ode == nil and out.attack == nil, "peaks file: saved highs older than 4 hours ignored")
    local before = writes
    out = Peaks.Update("Ann", {ode = 1000}, true)
    equal(out.ode, 1000, "peaks file: a lower read replaces an expired saved high")
    equal(files[path].bestOde, 1000, "peaks file: and is saved")
    equal(writes, before + 1, "peaks file: one write for it")

    files[PlayerStore.Path("Old")] = {name = "Old", bestAttack = 9999} -- no time saved
    equal(Peaks.Update("Old", nil, true).attack, nil, "peaks file: a high without a time is ignored")

    Peaks.Update("Bob", {health = 70000}, true)
    equal(files[PlayerStore.Path("Bob")].bestHealth, 70000, "peaks file: a player without a file gets one")
    api.File, api.Time = nil, nil
    PlayerStore.Reset(); Peaks.Reset()
end

-- ---- ChatBus channels ----------------------------------------------------------------------------
do
    local api = require("api")
    local calls, last, gone = 0, nil, 0
    package.loaded["ChatBus/bus"] = {
        Register = function(_, _, channels)
            calls = calls + 1
            last = channels and table.concat(channels, ",") or "all"
            return true
        end,
        Unregister = function() gone = gone + 1; last = nil; return true end,
    }
    local hooks = 0
    local oldOn = api.On
    api.On = function() hooks = hooks + 1 end
    saved = {InvitesEnabled = true, LeadEnabled = false, LeadChannel = "whisper", MarkEnabled = false}
    settings.Reset()
    local RaidTools = require("AAC-TnT-RaidTools/features/raidtools")
    local function invites(...)
        local list = {}
        for i, channel in ipairs({...}) do
            list[i] = settings.NewInvite()
            list[i].Channel = channel
        end
        return list
    end

    RaidTools.OnLoad()
    equal(calls, 0, "chat bus: nothing requested while no tool listens")
    settings.SetInvites(invites("guild", "nation", "guild"))
    equal(last, "6,7", "chat bus: the invites' channels are requested once each")
    settings.Update("LeadEnabled", true)
    equal(last, "-3,6,7", "chat bus: lead pass channel added")
    settings.Update("MarkEnabled", true)
    equal(last, "-3,5,6,7", "chat bus: raid chat added for mark control")
    local before = calls
    settings.Update("LeadPhrase", "gimme")
    equal(calls, before, "chat bus: an unrelated change does not register again")
    settings.SetInvites(invites("guild", "all"))
    equal(last, "all", "chat bus: an 'all' invite requests every channel")
    local list = invites("guild", "all")
    list[2].Active = false
    settings.SetInvites(list)
    equal(last, "-3,5,7", "chat bus: a switched-off invite is not counted")
    settings.Update("InvitesEnabled", false)
    equal(last, "-3,5", "chat bus: invites off drops their channels")
    settings.Update("LeadEnabled", false)
    settings.Update("MarkEnabled", false)
    equal(last, nil, "chat bus: every tool off leaves the bus")
    settings.Update("InvitesEnabled", true)
    equal(last, "7", "chat bus: joins again when a tool is switched on")
    gone = 0
    RaidTools.OnUnload()
    equal(gone, 1, "chat bus: unload unregisters")
    before = calls
    settings.Update("MarkEnabled", true)
    equal(calls, before, "chat bus: no requests after unload")
    equal(hooks, 0, "chat bus: CHAT_MESSAGE never hooked directly")

    package.loaded["ChatBus/bus"] = nil
    RaidTools.OnLoad()
    equal(hooks, 1, "no chat bus: CHAT_MESSAGE hooked directly")
    RaidTools.OnUnload()
    api.On = oldOn
    saved = {}
    settings.Reset()
end

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
