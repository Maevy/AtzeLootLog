local addonName, ns = ...

local db

local function InitDB()
	AtzeLootLogDB = AtzeLootLogDB or {}
	db = AtzeLootLogDB
	db.logs = db.logs or {}
	db.nextLogId = db.nextLogId or 1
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

function ns.ResolveItem(itemID, callback)
	local item = Item:CreateFromItemID(itemID)
	item:ContinueOnItemLoad(function()
		callback(item:GetItemName(), item:GetItemQuality(), item:GetItemIcon())
	end)
end

function ns.GetGuildMembers()
	local members = {}
	if not IsInGuild() then
		return members
	end
	for i = 1, GetNumGuildMembers() do
		local name, _, _, level, _, _, _, _, online, _, class = C_GuildInfo.GetGuildRosterInfo(i)
		if name then
			members[#members + 1] = {
				name = Ambiguate(name, "none"),
				class = class,
				level = level,
				online = online,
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
frame:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		InitDB()
		if ns.OnLogin then
			ns.OnLogin()
		end
	elseif event == "GUILD_ROSTER_UPDATE" then
		if ns.OnGuildRosterUpdate then
			ns.OnGuildRosterUpdate()
		end
	end
end)

SLASH_ATZELOOTLOG1 = "/atze"
SLASH_ATZELOOTLOG2 = "/atzelootlog"
SlashCmdList.ATZELOOTLOG = function()
	if ns.ToggleWindow then
		ns.ToggleWindow()
	end
end
