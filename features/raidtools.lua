local api = require("api")
local Matching = require("AAC-TnT-RaidTools/core/matching")
local settings = require("AAC-TnT-RaidTools/core/settings")
local Authority = require("AAC-TnT-RaidTools/core/authority")
local AfkWatch = require("AAC-TnT-RaidTools/features/afkwatch")
local MarkControl = require("AAC-TnT-RaidTools/features/markcontrol")
local constants = require("AAC-TnT-RaidTools/core/constants")

-- Chat-driven tools: auto invites, lead pass and self marks.
local RaidTools = {}

local live = false

-- Build the config table Matching.check expects from an invite.
local function inviteConfig(invite)
    return {
        channel = invite.Channel,
        match = invite.Match,
        phrase = invite.Phrase,
        -- the name lists are shared; each invite picks public, private or disabled for each
        whitelistEnabled = invite.WhitelistMode ~= "disabled",
        blacklistEnabled = invite.BlacklistMode ~= "disabled",
        whitelist = Matching.lookup(settings.Get(settings.ActiveListKey("Whitelist", invite.WhitelistMode))),
        blacklist = Matching.lookup(settings.Get(settings.ActiveListKey("Blacklist", invite.BlacklistMode))),
    }
end

local function isInTeam(name)
    local index = api.Team:GetMemberIndexByName(name)
    return index ~= nil and index ~= 0
end

-- Returns true when the message was taken by an invite (so the lead pass must not also see it).
local function handleInvites(channelId, speakerName, message)
    if not settings.Get("InvitesEnabled") or AfkWatch.Blocks() then return false end
    for _, invite in ipairs(settings.Get("Invites")) do -- stored list, read only (normalised on load / by the editor)
        -- cheap check first: every chat line in every channel passes through here, so only invites
        -- whose phrase matches get the full check
        if invite.Active ~= false and Matching.matchesPhrase(message, invite.Phrase, invite.Match) then
            local config = inviteConfig(invite)
            local ok = Matching.check({name = speakerName, text = message}, channelId, config, config.blacklist, config.whitelist)
            if ok then
                if not Authority.CanManage() then return true end
                -- already in the raid: not taken, the same words may still be the lead pass keyword
                if isInTeam(speakerName) then return false end
                api.Team:InviteToTeam(speakerName, false)
                if settings.Get("InviteSentMessage") then
                    pcall(function()
                        api.Chat:DispatchChatMessage(constants.inviteMessageFilter,
                            "Invited " .. speakerName .. " on tag " .. tostring(invite.Phrase))
                    end)
                end
                return true -- one invite per message even if several invites match
            end
        end
    end
    return false
end

local function passLead(name)
    local index = api.Team:GetMemberIndexByName(name)
    if not index or index == 0 then return false end
    return api.Team:MakeTeamOwner("team" .. index) ~= false
end

local function handleLeadPass(channelId, speakerName, message)
    if not settings.Get("LeadEnabled") or not Matching.channelAllowed(channelId, settings.Get("LeadChannel")) then return end
    if not Matching.matchesPhrase(message, settings.Get("LeadPhrase"), "equals") then return end
    if settings.Get("LeadWhitelistEnabled") then
        local allowed = Matching.lookup(settings.Get("LeadWhitelist"))
        if not allowed[Matching.normalizeName(speakerName)] then return end
    end
    passLead(speakerName)
end

local function onChat(...)
    local channelId, _, _, speakerName, message = ...
    if not live then return end
    if not speakerName or type(message) ~= "string" then return end
    -- self marks first: not paused by AFK or the INVITES switch, and never takes the message
    pcall(MarkControl.HandleChat, channelId, speakerName, message)
    if handleInvites(channelId, speakerName, message) then return end
    handleLeadPass(channelId, speakerName, message)
end

-- api.On keeps one callback per event across all addons, so another addon using CHAT_MESSAGE can
-- replace ours. When the ChatBus addon is installed, chat comes through it instead and is shared
-- with every other addon registered there; lines then arrive a moment later, from a timer.
local CHAT_BUS_KEY = constants.addonName
local chatBus = nil -- the ChatBus module while chat comes through it
local requested = nil -- channels last asked of the bus: "all", "" (none) or the ids joined with ","

-- Sorted list of the channel ids the enabled tools listen on (empty when none are), or nil for every
-- channel (an active invite on "all").
function RaidTools.WantedChannels()
    local ids, seen = {}, {}
    local function add(selection)
        local id = constants.channels[selection]
        if type(id) == "number" and not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    if settings.Get("InvitesEnabled") then
        for _, invite in ipairs(settings.Get("Invites")) do
            if invite.Active ~= false then
                if constants.channels[invite.Channel] == "*" then return nil end
                add(invite.Channel)
            end
        end
    end
    if settings.Get("LeadEnabled") then add(settings.Get("LeadChannel")) end
    if settings.Get("MarkEnabled") then add(constants.marks.channel) end
    table.sort(ids)
    return ids
end

-- Ask the bus for the channels needed right now; does nothing when they did not change. The bus
-- refuses an empty list, so with every chat tool off we leave it until one is switched on.
-- Returns false when the bus refused the listener.
local function requestChannels(bus)
    local channels = RaidTools.WantedChannels()
    local wanted = channels and table.concat(channels, ",") or "all"
    if wanted == requested then return true end
    if wanted == "" then
        bus.Unregister(CHAT_BUS_KEY)
    elseif not bus.Register(CHAT_BUS_KEY, onChat, channels) then
        return false
    end
    requested = wanted
    return true
end

function RaidTools.OnLoad()
    live = true
    requested = nil
    local ok, bus = pcall(require, "ChatBus/bus")
    if ok and type(bus) == "table" and type(bus.Register) == "function" and requestChannels(bus) then
        chatBus = bus
        settings.OnChange(function() requestChannels(bus) end)
    else
        api.On("CHAT_MESSAGE", onChat)
    end
end

function RaidTools.OnUnload()
    live = false
    settings.OnChange(nil)
    if chatBus then
        pcall(chatBus.Unregister, CHAT_BUS_KEY)
        chatBus = nil
        requested = nil
    else
        api.On("CHAT_MESSAGE", function() return end)
    end
end

return RaidTools
