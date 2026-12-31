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

function ns.DeleteLog(logId)
	if sharingLogId == logId then
		ns.SetSharing(nil)
	end
	db.logs[logId] = nil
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
	ns.NotifyChanged(log)
	return entry
end

function ns.RemoveEntry(log, playerName, index)
	local entries = log.items[playerName]
	if entries then
		table.remove(entries, index)
	end
	ns.NotifyChanged(log)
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
	ns.NotifyChanged(log)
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
	ns.NotifyChanged(log)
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

-- Shared logs: the keeper shares one log read-only with the group; members
-- scan for shared logs and receive chunked snapshots, pushed again on every
-- change so viewers see live counts. Addon messages are capped at 255 bytes.
local PREFIX = "AtzeLootLog"
local sharingLogId = nil
local transferCounter = 0
local incoming = {}
local discovered = {}
local remoteLogs = {}
local sendQueue = {}
local pumping = false

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
	pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
elseif type(RegisterAddonMessagePrefix) == "function" then
	pcall(RegisterAddonMessagePrefix, PREFIX)
end

local function Sanitize(s)
	return (tostring(s or ""):gsub("[\t\n\r]", " "))
end

local function SerializeLog(log)
	local lines = { "ALOG1", "L\t" .. Sanitize(log.name) .. "\t" .. (log.createdAt or 0) }
	for _, p in ipairs(log.players) do
		lines[#lines + 1] = "P\t" .. Sanitize(p.name) .. "\t" .. Sanitize(p.class)
	end
	for _, p in ipairs(log.players) do
		for _, e in ipairs(log.items[p.name] or {}) do
			lines[#lines + 1] = table.concat({
				"I", Sanitize(p.name), e.itemID or 0, Sanitize(e.spec), e.time or 0,
				e.quality or "", e.icon or "", Sanitize(e.itemName),
			}, "\t")
		end
	end
	return table.concat(lines, "\n")
end

local function DeserializeLog(text)
	if type(text) ~= "string" or not text:match("^ALOG1\n") then
		return nil
	end
	local log = { players = {}, items = {} }
	local seen = {}
	for line in text:gmatch("[^\n]+") do
		local kind, a, b, c, d, f, g, h = strsplit("\t", line)
		if kind == "L" then
			log.name = a
			log.createdAt = tonumber(b) or 0
		elseif kind == "P" and a and a ~= "" and not seen[a] then
			seen[a] = true
			log.players[#log.players + 1] = { name = a, class = b ~= "" and b or nil }
		elseif kind == "I" and a and a ~= "" then
			local itemID = tonumber(b)
			if itemID then
				local entries = log.items[a]
				if not entries then
					entries = {}
					log.items[a] = entries
				end
				local entry = {
					itemID = itemID,
					spec = c == "OS" and "OS" or "MS",
					time = tonumber(d) or 0,
					quality = tonumber(f),
					icon = tonumber(g),
					itemName = h ~= "" and h or nil,
				}
				entries[#entries + 1] = entry
				if not entry.itemName then
					ns.ResolveItem(itemID, function(name, quality, icon)
						entry.itemName, entry.quality, entry.icon = name, quality, icon
						if ns.OnItemResolved then
							ns.OnItemResolved()
						end
					end)
				end
			end
		end
	end
	if not log.name or #log.players == 0 then
		return nil
	end
	return log
end

local function GroupChannel()
	if IsInRaid() then
		return "RAID"
	end
	if IsInGroup() then
		return "PARTY"
	end
	return nil
end

-- Paced sends: a tight chunk loop would hit the chat throttle.
local function PumpQueue()
	if pumping then
		return
	end
	local job = table.remove(sendQueue, 1)
	if not job then
		return
	end
	pumping = true
	pcall(C_ChatInfo.SendAddonMessage, PREFIX, job.text, job.channel, job.target)
	C_Timer.After(0.15, function()
		pumping = false
		PumpQueue()
	end)
end

local function QueueSend(text, channel, target)
	if #text > 255 then
		return
	end
	sendQueue[#sendQueue + 1] = { text = text, channel = channel, target = target }
	PumpQueue()
end

local function SendSnapshot(target)
	local log = sharingLogId and ns.GetLog(sharingLogId)
	if not log then
		return
	end
	local channel = target and "WHISPER" or GroupChannel()
	if not channel then
		return
	end
	local payload = SerializeLog(log)
	transferCounter = transferCounter + 1
	local id = transferCounter
	local size = 200
	local total = math.ceil(#payload / size)
	if total > 500 then
		return
	end
	QueueSend("B\t" .. id .. "\t" .. total, channel, target)
	for i = 1, total do
		QueueSend("C\t" .. id .. "\t" .. i .. "\t" .. payload:sub((i - 1) * size + 1, i * size), channel, target)
	end
	QueueSend("E\t" .. id, channel, target)
end

function ns.NotifyChanged(log)
	if sharingLogId and log == ns.GetLog(sharingLogId) then
		SendSnapshot(nil)
	end
end

function ns.SetSharing(logId)
	sharingLogId = logId
	if not logId then
		local channel = GroupChannel()
		if channel then
			QueueSend("OFF", channel, nil)
		end
	end
	if ns.OnSharingChanged then
		ns.OnSharingChanged()
	end
end

function ns.GetSharing()
	return sharingLogId
end

function ns.ScanForLogs()
	discovered = {}
	local channel = GroupChannel()
	if not channel then
		return false
	end
	QueueSend("SCAN", channel, nil)
	return true
end

function ns.GetDiscovered()
	local list = {}
	for _, d in pairs(discovered) do
		list[#list + 1] = d
	end
	table.sort(list, function(a, b)
		return a.keeper < b.keeper
	end)
	return list
end

function ns.RequestLog(keeper)
	QueueSend("GET", "WHISPER", keeper)
end

function ns.GetRemoteLog(key)
	local r = remoteLogs[key]
	return r and r.log or nil
end

function ns.GetRemoteKeeperName(key)
	local r = remoteLogs[key]
	return r and r.keeper or nil
end

local function OnAddonMessage(prefix, text, channel, sender)
	if prefix ~= PREFIX then
		return
	end
	if ns.IsSecret(text) or ns.IsSecret(sender) or ns.IsSecret(channel) then
		return
	end
	if type(text) ~= "string" or type(sender) ~= "string" then
		return
	end
	local key = ns.NameKey(sender)
	if not key then
		return
	end
	local cmd = text:match("^[A-Z]+")
	if not cmd then
		return
	end
	local rest = text:sub(#cmd + 2)
	if cmd == "SCAN" then
		if (channel == "RAID" or channel == "PARTY") and sharingLogId then
			local log = ns.GetLog(sharingLogId)
			if log then
				local items = 0
				for _, p in ipairs(log.players) do
					local ms, os = ns.GetCounts(log, p.name)
					items = items + ms + os
				end
				QueueSend("META\t" .. Sanitize(log.name) .. "\t" .. #log.players .. "\t" .. items, "WHISPER", sender)
			end
		end
	elseif cmd == "META" then
		local name, np, ni = strsplit("\t", rest)
		discovered[key] = {
			keeper = sender,
			name = name or "?",
			players = tonumber(np) or 0,
			items = tonumber(ni) or 0,
		}
		if ns.OnDiscovered then
			ns.OnDiscovered()
		end
	elseif cmd == "GET" then
		if channel == "WHISPER" and sharingLogId then
			SendSnapshot(sender)
		end
	elseif cmd == "B" then
		local id, total = strsplit("\t", rest)
		id, total = tonumber(id), tonumber(total)
		if id and total and total <= 500 then
			incoming[key] = { id = id, total = total, parts = {}, started = GetTime() }
		end
	elseif cmd == "C" then
		local inc = incoming[key]
		if inc and GetTime() - inc.started < 30 then
			local id, seq = rest:match("^(%d+)\t(%d+)\t")
			if id then
				-- Payload may contain newlines; take the remainder literally.
				local payload = rest:sub(#id + #seq + 3)
				id, seq = tonumber(id), tonumber(seq)
				if id == inc.id and seq and seq >= 1 and seq <= inc.total then
					inc.parts[seq] = payload
				end
			end
		end
	elseif cmd == "E" then
		local inc = incoming[key]
		local id = tonumber(rest)
		if inc and id == inc.id then
			local complete = true
			for i = 1, inc.total do
				if not inc.parts[i] then
					complete = false
					break
				end
			end
			incoming[key] = nil
			if complete then
				local log = DeserializeLog(table.concat(inc.parts, "", 1, inc.total))
				if log then
					remoteLogs[key] = { log = log, keeper = DisplayName(sender), receivedAt = GetTime() }
					if ns.OnRemoteLog then
						ns.OnRemoteLog(key)
					end
				end
			end
		end
	elseif cmd == "OFF" then
		remoteLogs[key] = nil
		if ns.OnRemoteLog then
			ns.OnRemoteLog(key)
		end
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_ADDON")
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
	elseif event == "CHAT_MSG_ADDON" then
		OnAddonMessage(...)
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
