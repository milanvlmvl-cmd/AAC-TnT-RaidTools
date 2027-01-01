local api = require("api")
local constants = require("AAC-TnT-RaidTools/core/constants")
local Guard = require("AAC-TnT-RaidTools/core/guard")
local PlayerStore = require("AAC-TnT-RaidTools/features/playerstore")

-- Highest RaidStats score per player and kind (attack, heal, health, ode), each with the unix time
-- it was read. The raid sort and auto heart rank players by these highs instead of the live value,
-- so a debuff, a lost buff or leaving range does not drop anyone down the order.
--   * A high read longer ago than constants.raidStats.peakMaxAgeSec is ignored; the next read
--     replaces it even when lower (so someone who changed to weaker gear drops back in time).
--   * Reading the same value again renews its time, so a player whose stats stay put keeps it.
--   * With "Save GS+Class" (persist = true) highs are also loaded from and saved to the player's
--     file: a new value straight away, a renewed time at most every peakRefreshSec.
local Peaks = {}

local cfg = constants.raidStats
local safe = Guard.Silent
local KINDS = {"attack", "heal", "health", "ode"}

local memory = {} -- name -> kind -> {value, at}

-- Unix seconds from the game (it moves in coarse steps, fine for hours), or nil when unavailable.
local function now()
    return tonumber(safe("GetLocalTime", function() return api.Time:GetLocalTime() end))
end

-- Whether a high no longer counts. Without the game's time nothing can be aged, so nothing is
-- stale; with it, a high without a time (or older than peakMaxAgeSec) is.
local function stale(peak, t)
    if peak == nil then return true end
    if t == nil then return false end
    return peak.at == nil or t - peak.at > cfg.peakMaxAgeSec
end

-- Whether a peak `a` should replace `b`: b no longer counts, a is higher, or same value read later.
local function better(a, b, t)
    if stale(a, t) then return false end
    if stale(b, t) then return true end
    if a.value ~= b.value then return a.value > b.value end
    return (a.at or 0) > (b.at or 0)
end

-- Whether the saved peak needs rewriting to hold `peak`.
local function needsSave(peak, saved)
    if saved == nil or saved.value ~= peak.value then return true end
    if peak.at == nil then return false end
    return saved.at == nil or peak.at - saved.at >= cfg.peakRefreshSec
end

-- Records the scores read live for a player now (kind -> number, nil for what was not read; scores
-- itself may be nil) and returns their current highs: kind -> value, only those that still count.
-- persist: also use and update the highs saved in their file ("Save GS+Class").
function Peaks.Update(name, scores, persist)
    local t = now()
    local mine = memory[name]
    if mine == nil then mine = {}; memory[name] = mine end

    local saved = persist and PlayerStore.SavedPeaks(name) or nil
    if saved ~= nil then
        for _, kind in ipairs(KINDS) do
            local peak = saved[kind]
            if peak ~= nil and better(peak, mine[kind], t) then
                mine[kind] = {value = peak.value, at = peak.at}
            end
        end
    end

    if scores ~= nil then
        for _, kind in ipairs(KINDS) do
            local value = tonumber(scores[kind])
            if value ~= nil and value > 0 then
                value = math.floor(value)
                local peak = mine[kind]
                if stale(peak, t) or value > peak.value then
                    mine[kind] = {value = value, at = t}
                elseif value == peak.value and t ~= nil then
                    peak.at = t
                end
            end
        end
    end

    if saved ~= nil then
        local dirty = false
        local merged = {}
        for _, kind in ipairs(KINDS) do
            local peak = mine[kind]
            if peak ~= nil and not stale(peak, t) then
                merged[kind] = peak
                if needsSave(peak, saved[kind]) then dirty = true end
            else
                merged[kind] = saved[kind] -- keep what the file had (it is ignored once stale)
            end
        end
        if dirty then PlayerStore.SavePeaks(name, merged) end
    end

    local out = {}
    for _, kind in ipairs(KINDS) do
        local peak = mine[kind]
        if peak ~= nil and not stale(peak, t) then out[kind] = peak.value end
    end
    return out
end

-- Forget the highs held in memory (addon load).
function Peaks.Reset()
    memory = {}
end

return Peaks
