local api = require("api")
local constants = require("AAC-TnT-RaidTools/core/constants")
local Guard = require("AAC-TnT-RaidTools/core/guard")
local Roles = require("AAC-TnT-RaidTools/features/roles")

-- "Save GS+Class": real scanned values are kept on disk (constants.raidSort.playersFolder, one .dat
-- file per player) and used for a player whose class, gear score or heal score cannot be read
-- right now (out of range).
local PlayerStore = {}

local folder = constants.raidSort.playersFolder
local safe = Guard.Silent

local savedOnDisk = {} -- name -> {class, gs, heal} last written or read, so unchanged values are not rewritten
local diskChecked = {} -- name -> true once the folder was checked for them this load
-- name -> value actually read from the game in this raid (never from disk); heal is {dps, score}
local liveClass, liveGs, liveHeal = {}, {}, {}
-- name -> "full" once their file was written with heal values for this raid, "partial" when
-- written without them (written once more when they are read)
local savedThisRaid = {}

function PlayerStore.Path(name)
    return folder .. "/" .. (name:gsub("[^%w_%-]", "_")) .. ".dat"
end

local function positive(value)
    local number = tonumber(value)
    if number == nil or number <= 0 then return nil end
    return number
end

local function sameHeal(a, b)
    if a == nil or b == nil then return a == b end
    return a.dps == b.dps and a.score == b.score
end

-- Class, gear score and heal values ({dps, score}) from the player's file (nil for what it does
-- not hold; a file saved before heal score existed has no heal values).
local function load(name)
    diskChecked[name] = true
    local record = safe("File:Read", function() return api.File:Read(PlayerStore.Path(name)) end)
    if type(record) ~= "table" then return nil, nil, nil end
    local class, gs = Roles.ClassName(record.className), Roles.ToGearScore(record.gearScore)
    local dps, score = positive(record.healDps), positive(record.healScore)
    local heal = (dps ~= nil and score ~= nil) and {dps = dps, score = score} or nil
    savedOnDisk[name] = {class = class, gs = gs, heal = heal}
    return class, gs, heal
end

local function save(name, class, gs, heal)
    local last = savedOnDisk[name]
    if heal == nil and last ~= nil then heal = last.heal end -- keep heal values saved earlier
    if last ~= nil and last.class == class and last.gs == gs and sameHeal(last.heal, heal) then
        return true -- file already has these values
    end
    local record = {name = name, className = class, gearScore = gs}
    if heal ~= nil then record.healDps, record.healScore = heal.dps, heal.score end
    local ok = safe("File:Write", function() api.File:Write(PlayerStore.Path(name), record) return true end)
    if ok then savedOnDisk[name] = {class = class, gs = gs, heal = heal} end
    return ok and true or false
end

-- The player's file (read from disk at most once per load, then from memory): class, gear score
-- (nil for what it does not hold).
function PlayerStore.Lookup(name)
    if not diskChecked[name] then
        local class, gs = load(name)
        return class, gs
    end
    local last = savedOnDisk[name]
    if last == nil then return nil, nil end
    return last.class, last.gs
end

-- Heal score last saved for the player (read from their file the first time it is asked for),
-- or nil when none was saved.
function PlayerStore.SavedHealScore(name)
    if not diskChecked[name] then load(name) end
    local last = savedOnDisk[name]
    return last and last.heal and last.heal.score or nil
end

-- Report what was read live from the game for a player (nil for what could not be read; cached and
-- disk values must never be passed in). healDps and healScore come together (Roles.ReadHeal).
-- Once both class and gear score have been read live in this raid they are written; once more if
-- the heal values are read later; then the file is not touched again until PlayerStore.NewRaid().
function PlayerStore.Observe(name, class, gs, healDps, healScore)
    if class ~= nil then liveClass[name] = class end
    if gs ~= nil then liveGs[name] = gs end
    if healDps ~= nil and healScore ~= nil then liveHeal[name] = {dps = healDps, score = healScore} end
    local state = savedThisRaid[name]
    if state == "full" or liveClass[name] == nil or liveGs[name] == nil then return end
    if state == "partial" and liveHeal[name] == nil then return end
    if save(name, liveClass[name], liveGs[name], liveHeal[name]) then
        savedThisRaid[name] = liveHeal[name] ~= nil and "full" or "partial"
    end
end

-- A new raid starts when the raid is left or disbanded (nobody but you left): everyone may be saved once more.
function PlayerStore.NewRaid()
    liveClass, liveGs, liveHeal, savedThisRaid = {}, {}, {}, {}
end

-- Look in the files again (the setting was switched on).
function PlayerStore.ForgetChecked()
    diskChecked = {}
end

-- Forget everything held in memory (addon load).
function PlayerStore.Reset()
    savedOnDisk, diskChecked = {}, {}
    PlayerStore.NewRaid()
end

return PlayerStore
