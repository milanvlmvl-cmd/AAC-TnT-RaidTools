-- Pure raid layout planning (no game API): decides which slot each member should be in, and
-- the next single move that gets the raid closer to that layout.
local SortPlan = {}

-- Slot numbers of the given groups, in group order. Group g holds slots (g-1)*size+1 .. g*size.
local function slotsOf(groups, size)
    local slots = {}
    for _, group in ipairs(groups) do
        for k = 1, size do slots[#slots + 1] = (group - 1) * size + k end
    end
    return slots
end
SortPlan.SlotsOf = slotsOf

-- Highest gear score first; equal (or unknown) scores fall back to name so the order is stable.
local function byGearScore(a, b)
    local ga, gb = a.gs or 0, b.gs or 0
    if ga ~= gb then return ga > gb end
    return a.name < b.name
end

-- Highest `field` first (a member's attack, heal or health score, set when the RaidStats addon is
-- installed). Members with that score known come before those without it (the two are on different
-- scales), and members without it keep the gear score order among themselves.
local function byScore(field)
    return function(a, b)
        local sa, sb = a[field], b[field]
        if sa ~= nil and sb ~= nil then
            if sa ~= sb then return sa > sb end
            return byGearScore(a, b)
        end
        if sa ~= nil or sb ~= nil then return sa ~= nil end
        return byGearScore(a, b)
    end
end
local byAttack, byHeal, byHealth = byScore("attack"), byScore("heal"), byScore("health")

-- Splits members into tanks, healers and everyone else (each in the order given).
local function partitionByRole(members)
    local tanks, healers, others = {}, {}, {}
    for _, m in ipairs(members) do
        if m.role == "tank" then tanks[#tanks + 1] = m
        elseif m.role == "healer" then healers[#healers + 1] = m
        else others[#others + 1] = m end
    end
    return tanks, healers, others
end

-- Class style. members: list of {name, role = "tank" | "healer" | "other", gs = number or nil,
-- attack, heal, health = number or nil} (RaidStats scores, nil without it)
-- cfg: tankGroups, healerGroups, otherGroups, overflowGroups, backfillNeedsTank, groupSize, maxMembers
-- Returns desired: slot -> member name. In order:
--   1-3. others are sorted by attack, healers by heal, tanks by health, highest first (see byScore;
--        without RaidStats everyone is sorted by gear score);
--   4.   healers fill the healer groups; overflow goes to the bottom of the tank list;
--   5.   tanks fill the tank groups; overflow goes to the top of the others;
--   6-7. a tank group with free slots is filled up with the next others, in tankGroups order. A group
--        listed in backfillNeedsTank (party 6) only counts when at least one tank was placed in it;
--   8.   the remaining others fill the other groups. A backfillNeedsTank group without a tank joins
--        them in group-number order (party 6 after parties 2, 3, 4, before 7, 8, 9);
--   9-10. still more: the overflow groups in order (party 6, then party 10);
--   last: any free slot, so nobody is left unplaced.
-- Every group is filled from its top slot, so no group has a gap above a member.
function SortPlan.Build(members, cfg)
    local size = cfg.groupSize
    local tanks, healers, others = partitionByRole(members)
    table.sort(others, byAttack)
    table.sort(tanks, byHealth)
    table.sort(healers, byHeal)

    local desired = {}
    -- Places `list` in order into the free slots of `groups`; returns whoever did not fit.
    local function place(list, groups)
        local i = 1
        for _, slot in ipairs(slotsOf(groups, size)) do
            if list[i] == nil then break end
            if desired[slot] == nil then
                desired[slot] = list[i].name
                i = i + 1
            end
        end
        local rest = {}
        for j = i, #list do rest[#rest + 1] = list[j] end
        return rest
    end

    for _, m in ipairs(place(healers, cfg.healerGroups)) do tanks[#tanks + 1] = m end
    local queue = place(tanks, cfg.tankGroups)
    for _, m in ipairs(others) do queue[#queue + 1] = m end

    local needsTank = cfg.backfillNeedsTank or {}
    local otherGroups = {}
    for _, group in ipairs(cfg.otherGroups) do otherGroups[#otherGroups + 1] = group end
    for _, group in ipairs(cfg.tankGroups) do
        local hasTank = desired[(group - 1) * size + 1] ~= nil
        if hasTank or not needsTank[group] then
            queue = place(queue, {group})
        else
            -- no tank: filled like an other group, in group-number order (party 6 after 2, 3, 4)
            local at = #otherGroups + 1
            for i, g in ipairs(otherGroups) do
                if g > group then at = i; break end
            end
            table.insert(otherGroups, at, group)
        end
    end
    queue = place(queue, otherGroups)
    queue = place(queue, cfg.overflowGroups or {})

    local slot = 1
    for _, m in ipairs(queue) do
        while desired[slot] ~= nil do slot = slot + 1 end
        desired[slot] = m.name
    end
    return desired
end

-- Style 2: every group is 1 tank, 3 others, 1 healer (in that order, top to bottom). Tanks, healers
-- and others are each sorted (as in Build: health / heal / attack) and handed out group by group, so group 1 gets the
-- highest of each. A group with no tank (or healer) left fills that place with the next other.
-- Tanks / healers beyond the number of groups go back into the others. A group short of people is
-- packed from its top slot, except that its healer stays in the bottom slot of the group (leaving
-- a gap above them); NextMove gets them there by borrowing helper players, see pushAnchor.
function SortPlan.BuildStyle2(members, cfg)
    local size = cfg.groupSize
    local groups = math.ceil(cfg.maxMembers / size)
    local tanks, healers, others = partitionByRole(members)
    table.sort(tanks, byHealth)
    table.sort(healers, byHeal)
    local needed = math.min(groups, math.ceil(#members / size))
    for i = needed + 1, #tanks do others[#others + 1] = tanks[i]; tanks[i] = nil end
    for i = needed + 1, #healers do others[#others + 1] = healers[i]; healers[i] = nil end
    table.sort(others, byAttack)

    local nextOther = 1
    local function popOther()
        local m = others[nextOther]
        if m ~= nil then nextOther = nextOther + 1 end
        return m
    end
    local desired = {}
    for g = 1, groups do
        local picks = {tanks[g] or popOther()}
        for _ = 1, size - 2 do picks[#picks + 1] = popOther() end
        local healer = healers[g]
        if healer == nil then picks[#picks + 1] = popOther() end
        local slot = (g - 1) * size
        for _, m in ipairs(picks) do
            slot = slot + 1
            desired[slot] = m.name
        end
        if healer ~= nil then
            -- a short group keeps its healer in the bottom slot, a full one has them right after the others
            desired[slot + 1 < g * size and g * size or slot + 1] = healer.name
        end
    end
    return desired
end

local function groupOf(slot, size)
    return math.ceil(slot / size)
end

-- Topmost free slot of a group (nil when the group is full).
local function topFreeSlot(current, group, size)
    for slot = (group - 1) * size + 1, group * size do
        if current[slot] == nil then return slot end
    end
    return nil
end

-- How the game applies MoveTeamMember(from, to), as observed:
--   * into a different group that has a free slot: the member lands in that group's TOPMOST free
--     slot (not necessarily `to`);
--   * onto an occupied slot: the two members swap (also within a group);
--   * within a group onto an EMPTY slot: nothing happens. To close a gap a member has to leave the
--     group and come back (they then take the group's topmost free slot).
-- Used by tests/run.lua to simulate a raid; the planner only ever asks for moves where `to` is the topmost free
-- slot of a different group, or an occupied slot.
function SortPlan.Apply(current, from, to, size)
    size = size or 5
    local mover = current[from]
    if mover == nil then return end
    local target = to
    if current[to] == nil then
        if groupOf(from, size) == groupOf(to, size) then return false end -- no effect in the game
        target = topFreeSlot(current, groupOf(to, size), size) or to
    end
    if current[target] == nil then
        current[from] = nil
        current[target] = mover
    else
        current[from], current[target] = current[target], current[from]
    end
end

-- Groups whose desired layout has a member in the bottom slot and a gap above them ("anchored"
-- groups, see BuildStyle2). Returns group -> true.
local function anchoredGroups(desired, groups, size)
    local anchored = {}
    for g = 1, groups do
        local last = g * size
        if desired[last] ~= nil then
            for s = last - size + 1, last - 1 do
                if desired[s] == nil then anchored[g] = true; break end
            end
        end
    end
    return anchored
end

-- Phase 0. A member cannot be moved into an empty slot of its own group, and moving into another
-- group always lands in that group's TOPMOST free slot, so the bottom slot of a group with a gap
-- cannot be asked for directly. But two members of a group CAN swap. So, once everyone who belongs
-- to the anchored group is in it, borrow players from other groups until the group is full (each
-- lands in the topmost free slot), then swap the anchored member into the bottom slot. The helpers
-- go home afterwards through the normal group phase, leaving the gap above the anchored member.
-- Only done when enough helpers exist, otherwise the anchored member is left where compaction puts them.
local function pushAnchor(current, desired, slotOf, wantGroup, anchored, groups, size, maxSlot)
    for g = 1, groups do
        if anchored[g] then
            local last = g * size
            local anchor = desired[last]
            local anchorSlot = slotOf[anchor]
            if anchorSlot ~= nil and groupOf(anchorSlot, size) == g and current[last] ~= anchor then
                local ready = true
                for s = last - size + 1, last - 1 do
                    if desired[s] ~= nil then
                        local at = slotOf[desired[s]]
                        if at == nil or groupOf(at, size) ~= g then ready = false end
                    end
                end
                if ready then
                    local free = topFreeSlot(current, g, size)
                    if free == nil then
                        return anchorSlot, last, "swap " .. anchor .. " into the bottom slot"
                    end
                    local freeCount = 0
                    for s = last - size + 1, last do
                        if current[s] == nil then freeCount = freeCount + 1 end
                    end
                    -- first member (lowest slot) of another settled group that is not itself anchored
                    local candidates, first = 0, nil
                    for slot = 1, maxSlot do
                        local name = current[slot]
                        local group = groupOf(slot, size)
                        if name ~= nil and group ~= g and wantGroup[name] == group and not anchored[group] then
                            candidates = candidates + 1
                            first = first or slot
                        end
                    end
                    if candidates >= freeCount and first ~= nil then
                        return first, free, "borrow " .. current[first] .. " as a helper for " .. anchor
                    end
                end
            end
        end
    end
    return nil
end

-- current: slot -> member name. Returns fromSlot, toSlot of the next single move (and, for the
-- helper moves, a third value describing why), or nil when the raid already matches `desired`.
-- Planned in phases so the game's placement rules cannot trip it:
--   1. get everyone into their desired GROUP: into a group with a free slot (target = its topmost
--      free slot), else swap with someone in that group who does not belong there;
--   2. compact each group upward (a member steps out to another group and phase 1 brings them back
--      into the topmost free slot, since moving to an empty slot of the same group does nothing);
--   3. order each group by swapping occupied slots (exact, no free-slot placement involved).
-- Every move either puts a member in the right group, closes a gap, or fixes one position, and
-- never undoes earlier progress, so the sequence always finishes.
function SortPlan.NextMove(current, desired, maxSlot, size)
    size = size or 5
    local groups = math.ceil(maxSlot / size)
    local slotOf, wantSlot, wantGroup = {}, {}, {}
    for slot, name in pairs(current) do slotOf[name] = slot end
    for slot, name in pairs(desired) do
        wantSlot[name] = slot
        wantGroup[name] = groupOf(slot, size)
    end

    -- members to place, in desired order so the result is deterministic
    local order = {}
    for slot = 1, maxSlot do
        local name = desired[slot]
        if name ~= nil and slotOf[name] ~= nil then order[#order + 1] = name end
    end

    local anchored = anchoredGroups(desired, groups, size)
    -- 0. get anchored (bottom slot, gap above) members into place with helpers
    local pushFrom, pushTo, pushWhy = pushAnchor(current, desired, slotOf, wantGroup, anchored, groups, size, maxSlot)
    if pushFrom ~= nil then return pushFrom, pushTo, pushWhy end

    -- 1a. into a group that has room
    for _, name in ipairs(order) do
        if groupOf(slotOf[name], size) ~= wantGroup[name] then
            local free = topFreeSlot(current, wantGroup[name], size)
            if free ~= nil then return slotOf[name], free end
        end
    end
    -- 1b. target group is full: swap with a member that does not belong there, preferably one that
    -- wants the mover's current group (fixes both at once)
    for _, name in ipairs(order) do
        local fromGroup = groupOf(slotOf[name], size)
        if fromGroup ~= wantGroup[name] then
            local best, fallback
            for slot = (wantGroup[name] - 1) * size + 1, wantGroup[name] * size do
                local other = current[slot]
                if other ~= nil and wantGroup[other] ~= wantGroup[name] then
                    fallback = fallback or slot
                    if wantGroup[other] == fromGroup then best = best or slot end
                end
            end
            local to = best or fallback
            if to ~= nil then return slotOf[name], to end
        end
    end

    -- 2. close gaps. A member cannot move to an empty slot of its own group, so the bottom-most member
    -- that has a free slot above them leaves for another group with room (phase 1 then brings them
    -- back, into the topmost free slot of their own group). If no other group has room they swap out
    -- with someone settled in another group instead. Anchored groups (see BuildStyle2) are left alone
    -- in their bottom slot and compacted within the slots above it; groups that are anchored are never
    -- used as the place to step out to.
    for group = 1, groups do
        local last = group * size
        local top = anchored[group] and last - 1 or last
        local free
        for slot = (group - 1) * size + 1, top do
            if current[slot] == nil then free = slot; break end
        end
        local mover
        if free ~= nil then
            for slot = top, free + 1, -1 do
                if current[slot] ~= nil then mover = slot; break end
            end
        end
        if mover ~= nil then
            for other = 1, groups do
                if other ~= group and not anchored[other] then
                    local room = topFreeSlot(current, other, size)
                    if room ~= nil then return mover, room end
                end
            end
            for slot = 1, maxSlot do
                local name, otherGroup = current[slot], groupOf(slot, size)
                if name ~= nil and otherGroup ~= group and not anchored[otherGroup] and wantGroup[name] == otherGroup then
                    return mover, slot
                end
            end
        end
    end

    -- 3. order within each group: first wrong position gets the member that belongs there
    for slot = 1, maxSlot do
        local want = desired[slot]
        -- an empty bottom slot of an anchored group is filled by phase 0 (or left empty when no helpers exist)
        local group = groupOf(slot, size)
        local leaveEmpty = current[slot] == nil and anchored[group] and slot == group * size
        if want ~= nil and current[slot] ~= nil and current[slot] ~= want and slotOf[want] ~= nil and not leaveEmpty then
            return slotOf[want], slot
        end
    end
    return nil
end

return SortPlan
