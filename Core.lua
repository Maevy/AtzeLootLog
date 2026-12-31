local addonName, ns = ...

local db

-- WoW: Forever runs the Midnight-era API: some values returned to addons may be
-- held but not inspected (secret values), and calls can fail. Read defensively.
local issecret = type(issecretvalue) == "function" and issecretvalue or nil

local function Readable(fn, ...)
	if type(fn) ~= "function" then
		return nil
	end
	local results = { pcall(fn, ...) }
	if not results[1] then
		return nil
	end
	if issecret then
		for i = 2, #results do
			if issecret(results[i]) then
				return nil
			end
		end
	end
	table.remove(results, 1)
	return results
end

-- Characters on Forever have a first and a last name, spelled "First Last" or
-- "First-Last" depending on the API path, possibly with a realm after another
-- hyphen. Key by the lowercased first two words; display as "First Last".
function ns.NameKey(name)
	if type(name) ~= "string" then
		return nil
	end
	local words = {}
	for word in string.gmatch(string.lower(name), "[^%s%-]+") do
		words[#words + 1] = word
		if #words == 2 then
			break
		end
	end
	if #words == 0 then
		return nil
	end
	return table.concat(words, " ")
end

local function DisplayName(name)
	local first, last = string.match(name, "^([^%s%-]+)[%s%-]+([^%s%-]+)")
	if first then
		return first .. " " .. last
	end
	return name
end

function ns.IsSecret(value)
	if issecret then
		return issecret(value) and true or false
	end
	return false
end

-- Recent loot chat lines, so an Alt-clicked item link can be matched to its
-- looter. Persisted in SavedVariables so matches survive /reload. Chat
-- arguments can be secret on this client; those lines are skipped.
local recentLoot = {}
local RECENT_LOOT_MAX = 30
local lootStats = { seen = 0, secret = 0, stored = 0 }

local function OnLootMessage(text, who, guid)
	lootStats.seen = lootStats.seen + 1
	-- Only the text must be readable. who/guid can be secret on this client;
	-- the MythicTimer records loot with a nil guid the same way. Rejecting the
	-- whole line on a secret guid left the buffer empty.
	if type(text) ~= "string" or ns.IsSecret(text) then
		lootStats.secret = lootStats.secret + 1
		return
	end
	local link = text:match("|H(item:[^|]+)|h")
	local itemID = link and tonumber(link:match("item:(%d+)"))
	if not itemID then
		return
	end
	local readableWho = type(who) == "string" and not ns.IsSecret(who)
	local readableGuid = type(guid) == "string" and not ns.IsSecret(guid)
	recentLoot[#recentLoot + 1] = {
		time = GetTime(),
		itemID = itemID,
		name = readableWho and DisplayName(who) or nil,
		guid = readableGuid and guid or nil,
	}
	lootStats.stored = lootStats.stored + 1
	if #recentLoot > RECENT_LOOT_MAX then
		table.remove(recentLoot, 1)
	end
end

function ns.FindRecentLoot(itemID)
	local fallback
	for i = #recentLoot, 1, -1 do
		local e = recentLoot[i]
		if e.itemID == itemID then
			if e.name then
				return e
			end
			fallback = fallback or e
		end
	end
	return fallback
end

function ns.DebugInfo()
	local last = {}
	for i = math.max(1, #recentLoot - 2), #recentLoot do
		local e = recentLoot[i]
		last[#last + 1] = string.format("%d=%s", e.itemID, e.name or "?")
	end
	return string.format("loot lines seen=%d secret=%d stored=%d buffer=%d [%s]",
		lootStats.seen, lootStats.secret, lootStats.stored, #recentLoot, table.concat(last, ", "))
end

local function InitDB()
	AtzeLootLogDB = AtzeLootLogDB or {}
	db = AtzeLootLogDB
	db.logs = db.logs or {}
	db.nextLogId = db.nextLogId or 1
	db.recentLoot = db.recentLoot or {}
	recentLoot = db.recentLoot
	-- Fields from the pre-0.2 skeleton, no longer used.
	db.enabled = nil
	db.entries = nil
end

function ns.GetLogs()
	local logs = {}
	for id, log in pairs(db.logs) do
		logs[#logs + 1] = { id = id, log = log }
	end
	table.sort(logs, function(a, b)
		return a.log.createdAt > b.log.createdAt
	end)
	return logs
end

function ns.GetLog(logId)
	return db.logs[logId]
end

function ns.CreateLog(name, members)
	local id = db.nextLogId
	db.nextLogId = id + 1
	local players = {}
	for _, m in ipairs(members) do
		players[#players + 1] = { name = m.name, class = m.class }
	end
	table.sort(players, function(a, b)
		return a.name < b.name
	end)
	db.logs[id] = {
		name = name,
		createdAt = time(),
		players = players,
		items = {},
	}
	return id
end

function ns.GetEntries(log, playerName)
	local entries = log.items[playerName]
	if not entries then
		entries = {}
		log.items[playerName] = entries
	end
	return entries
end

function ns.GetCounts(log, playerName)
	local ms, os = 0, 0
	for _, e in ipairs(log.items[playerName] or {}) do
		if e.spec == "MS" then
			ms = ms + 1
		else
			os = os + 1
		end
	end
	return ms, os
end

function ns.AddEntry(log, playerName, itemID, spec)
	local entries = ns.GetEntries(log, playerName)
	local entry = { time = time(), itemID = itemID, spec = spec }
	entries[#entries + 1] = entry
	ns.ResolveItem(itemID, function(name, quality, icon)
		entry.itemName = name
		entry.quality = quality
		entry.icon = icon
		if ns.OnItemResolved then
			ns.OnItemResolved()
		end
	end)
	return entry
end

function ns.RemoveEntry(log, playerName, index)
	local entries = log.items[playerName]
	if entries then
		table.remove(entries, index)
	end
end

function ns.AddPlayer(log, member)
	local key = ns.NameKey(member.name)
	for _, p in ipairs(log.players) do
		if ns.NameKey(p.name) == key then
			return false
		end
	end
	log.players[#log.players + 1] = { name = member.name, class = member.class }
	table.sort(log.players, function(a, b)
		return a.name < b.name
	end)
	return true
end

-- Removing a player also removes their logged items.
function ns.RemovePlayer(log, playerName)
	for i, p in ipairs(log.players) do
		if p.name == playerName then
			table.remove(log.players, i)
			break
		end
	end
	log.items[playerName] = nil
end

function ns.ResolveItem(itemID, callback)
	local item = Item:CreateFromItemID(itemID)
	item:ContinueOnItemLoad(function()
		callback(item:GetItemName(), item:GetItemQuality(), item:GetItemIcon())
	end)
end

function ns.IsInGuild()
	local answer = Readable(IsInGuild)
	return answer and answer[1] and true or false
end

function ns.AskGuildRoster()
	if C_GuildInfo and type(C_GuildInfo.GuildRoster) == "function" then
		pcall(C_GuildInfo.GuildRoster)
	elseif type(GuildRoster) == "function" then
		pcall(GuildRoster)
	end
end

function ns.GetGuildMembers()
	local members = {}
	if not ns.IsInGuild() then
		return members
	end
	local counts = Readable(GetNumGuildMembers)
	local total = counts and counts[1]
	if type(total) ~= "number" then
		return members
	end
	local getInfo = GetGuildRosterInfo or (C_GuildInfo and C_GuildInfo.GetGuildRosterInfo)
	local seen = {}
	for i = 1, total do
		local info = Readable(getInfo, i)
		local name = info and info[1]
		local key = type(name) == "string" and ns.NameKey(name) or nil
		if key and not seen[key] then
			seen[key] = true
			members[#members + 1] = {
				name = DisplayName(name),
				class = type(info[11]) == "string" and info[11] or nil,
				level = type(info[4]) == "number" and info[4] or 0,
			}
		end
	end
	table.sort(members, function(a, b)
		return a.name < b.name
	end)
	return members
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("GUILD_ROSTER_UPDATE")
frame:RegisterEvent("PLAYER_GUILD_UPDATE")
frame:RegisterEvent("CHAT_MSG_LOOT")
frame:SetScript("OnEvent", function(_, event, ...)
	if event == "PLAYER_LOGIN" then
		InitDB()
		ns.AskGuildRoster()
		if ns.OnLogin then
			ns.OnLogin()
		end
	elseif event == "GUILD_ROSTER_UPDATE" or event == "PLAYER_GUILD_UPDATE" then
		if ns.OnGuildRosterUpdate then
			ns.OnGuildRosterUpdate()
		end
	elseif event == "CHAT_MSG_LOOT" then
		local text, who = ...
		OnLootMessage(text, who, (select(12, ...)))
	end
end)

SLASH_ATZELOOTLOG1 = "/atze"
SLASH_ATZELOOTLOG2 = "/atzelootlog"
SlashCmdList.ATZELOOTLOG = function(msg)
	if strtrim(msg or ""):lower() == "debug" then
		if ns.Debug then
			ns.Debug()
		end
		return
	end
	if ns.ToggleWindow then
		local ok, err = pcall(ns.ToggleWindow)
		if not ok then
			print("|cff33ff99AtzeLootLog:|r error: " .. tostring(err))
		end
	end
end
