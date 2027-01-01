local api = require("api")
local constants = require("AAC-TnT-RaidTools/core/constants")

-- Optional link to the RaidStats addon (folder "raidstats"). When it loads it publishes its stat
-- reader on the shared api table: api._Addons.AdvStats.GetData(unit) returns a list of effective
-- stats (slot numbers in constants.raidStats). Looked up on every call, so load order does not
-- matter, and unloading RaidStats makes everything here return nil again.
local RaidStats = {}

local cfg = constants.raidStats

local function reader()
    local addons = api._Addons
    local stats = type(addons) == "table" and addons.AdvStats or nil
    if type(stats) == "table" and type(stats.GetData) == "function" then return stats.GetData end
    return nil
end

function RaidStats.Installed()
    return reader() ~= nil
end

-- A positive number rounded to one decimal, or nil.
local function positive(value)
    value = tonumber(value)
    if value == nil or value <= 0 then return nil end
    return math.floor(value * 10 + 0.5) / 10
end

-- One read of the unit through RaidStats: {attack, heal, health, ode}, each nil when unknown or 0.
--   attack: melee + ranged + magic attack added up
--   health: melee + ranged + magic health added up (max health raised by armor, resists, toughness)
--   heal:   effective healing power (crits included)
--   ode:    Ode to Recovery (0 without Songcraft, so nil)
-- Returns nil when RaidStats is missing or cannot read the unit (out of range: its GetData throws,
-- which is caught here).
function RaidStats.Scores(unit)
    local getData = reader()
    if getData == nil then return nil end
    local ok, data = pcall(getData, unit)
    if not ok or type(data) ~= "table" then return nil end
    local function sum(slots)
        local total = 0
        for _, slot in ipairs(slots) do total = total + (positive(data[slot]) or 0) end
        return positive(total)
    end
    return {
        attack = sum(cfg.attackSlots),
        health = sum(cfg.healthSlots),
        heal = positive(data[cfg.healSlot]),
        ode = positive(data[cfg.odeSlot]),
    }
end

return RaidStats
