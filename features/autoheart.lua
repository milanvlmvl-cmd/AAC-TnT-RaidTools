local api = require("api")
local constants = require("AAC-TnT-RaidTools/core/constants")
local settings = require("AAC-TnT-RaidTools/core/settings")
local Matching = require("AAC-TnT-RaidTools/core/matching")
local Guard = require("AAC-TnT-RaidTools/core/guard")
local Roster = require("AAC-TnT-RaidTools/core/roster")
local Authority = require("AAC-TnT-RaidTools/core/authority")
local Roles = require("AAC-TnT-RaidTools/features/roles")
local Marks = require("AAC-TnT-RaidTools/features/raidmarks")
local MarkControl = require("AAC-TnT-RaidTools/features/markcontrol")
local PlayerStore = require("AAC-TnT-RaidTools/features/playerstore")
local RaidStats = require("AAC-TnT-RaidTools/core/raidstats")
local Peaks = require("AAC-TnT-RaidTools/features/peaks")

-- "Auto heart" (part of mark control): every few seconds look at the healers who have Songcraft
-- within range, read their heal score (healing power raised by heal crits, see Roles.HealScore), and
-- keep the heart on the one with the highest. The heart only moves when someone beats the current
-- holder by more than switchMargin, so small swings (buffs) do not bounce it around. Like the rest of mark control it is not paused by AFK.
-- When the RaidStats addon is installed, candidates are scored by their highest Ode value read in the
-- last 4 hours (features/peaks.lua) instead of the heal score, so the heart goes to whoever's Ode to
-- Recovery heals the most.
local AutoHeart = {}

local cfg = constants.marks.autoHeart
local rangeM = constants.marks.rangeM
local safe = Guard.Silent

local elapsed = 0
local status = "" -- one line for the mark control window
local listener = nil

local function setStatus(text)
    if text == status then return end
    status = text
    if listener then pcall(listener, status) end
end

-- Who should get the heart. candidates: {name, key, score}; holderKey: key of the candidate carrying
-- the heart now (nil when none of them does). Returns the candidate to give it to, or nil to leave
-- it where it is.
function AutoHeart.Pick(candidates, holderKey, margin)
    local best, holder = nil, nil
    for _, c in ipairs(candidates) do
        if best == nil or c.score > best.score then best = c end
        if c.key == holderKey then holder = c end
    end
    if best == nil or best == holder then return nil end
    if holder and best.score <= holder.score * (1 + margin) then return nil end
    return best
end

local function inRange(unit)
    if unit == "player" then return true end
    local distance = safe("UnitDistance", function() return api.Unit:UnitDistance(unit) end)
    return type(distance) == "number" and distance <= rangeM
end

-- Healers with the skillset within range whose score is known. With RaidStats the score is their
-- Ode high (Peaks; saved heal scores are on a different scale, so not used). Without it, the heal score read live,
-- or (with "Save GS+Class") the score saved in their player file when it cannot be read right now.
local function readCandidates(useOde)
    local list = {}
    local useSaved = settings.Get("RaidSortSaveGsClass")
    Roster.Each(function(_, unit, name)
        if not inRange(unit) then return end
        local ids = Roles.ReadSkillsetIds(unit)
        if ids == nil or not Roles.HasSkillset(ids, cfg.skillset) then return end
        local class = Roles.ReadClass(unit)
        if Roles.Decide(class, ids) ~= "healer" then return end
        local healDps, score = Roles.ReadHeal(unit)
        if useSaved then
            if score ~= nil then
                PlayerStore.Observe(name, class, Roles.ReadGearScore(unit), healDps, score)
            elseif not useOde then
                score = PlayerStore.SavedHealScore(name)
            end
        end
        if useOde then score = Peaks.Update(name, RaidStats.Scores(unit), useSaved).ode end
        if score == nil then return end
        list[#list + 1] = {name = name, key = Matching.normalizeName(name), score = score}
    end, safe)
    return list
end

local function scan()
    if not settings.Get("MarkEnabled") or not settings.Get("MarkAutoHeart") then
        setStatus("")
        return
    end
    if not Authority.IsLead() then
        setStatus("Auto heart: waiting for raid lead")
        return
    end
    if MarkControl.Pending(cfg.sign) then return end -- a heart move is still on its way

    local useOde = RaidStats.Installed()
    local candidates = readCandidates(useOde)
    local holder = nil
    for _, c in ipairs(candidates) do
        if Marks.Get(c.name) == cfg.sign then holder = c end
    end
    local pick = AutoHeart.Pick(candidates, holder and holder.key, cfg.switchMargin)
    if pick then MarkControl.Assign(pick.name, cfg.sign) end

    local shown = pick or holder
    if shown then
        setStatus("Heart: " .. shown.name .. "  (" .. (useOde and "Ode " or "heal score ")
            .. math.floor(shown.score) .. ", "
            .. #candidates .. " in range)")
    elseif #candidates == 0 then
        setStatus("Auto heart: no " .. cfg.skillset .. " healer in range")
    end
end

-- Called every frame with the milliseconds since the last one (registered with the Ticker in main.lua).
function AutoHeart.Update(dt)
    if type(dt) ~= "number" then return end
    elapsed = elapsed + dt
    if elapsed < cfg.scanMs then return end
    elapsed = 0
    scan()
end

-- Check box changed: look again on the next frame.
function AutoHeart.SetEnabled(enabled)
    settings.Update("MarkAutoHeart", enabled)
    elapsed = cfg.scanMs
    if not enabled then setStatus("") end
end

function AutoHeart.Status()
    return status
end

-- fn(statusText) runs whenever the status line changes; nil removes it. Only one listener is kept.
function AutoHeart.SetListener(fn)
    listener = fn
end

function AutoHeart.Reset()
    elapsed, status = 0, ""
end

return AutoHeart
