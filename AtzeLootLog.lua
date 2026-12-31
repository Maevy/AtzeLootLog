local addonName = ...

-- Cap so SavedVariables cannot grow without bound.
local MAX_ENTRIES = 500

local db

local function Print(msg)
	print("|cff33ff99AtzeLootLog:|r " .. msg)
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_LOOT")
frame:SetScript("OnEvent", function(_, event, text)
	if event == "PLAYER_LOGIN" then
		AtzeLootLogDB = AtzeLootLogDB or {}
		AtzeLootLogDB.entries = AtzeLootLogDB.entries or {}
		if AtzeLootLogDB.enabled == nil then
			AtzeLootLogDB.enabled = true
		end
		db = AtzeLootLogDB
	elseif event == "CHAT_MSG_LOOT" and db.enabled then
		table.insert(db.entries, { time = time(), text = text })
		if #db.entries > MAX_ENTRIES then
			table.remove(db.entries, 1)
		end
	end
end)

SLASH_ATZELOOTLOG1 = "/atzelootlog"
SLASH_ATZELOOTLOG2 = "/atze"
SlashCmdList.ATZELOOTLOG = function(msg)
	msg = strtrim(msg or ""):lower()
	if msg == "on" then
		db.enabled = true
		Print("logging enabled")
	elseif msg == "off" then
		db.enabled = false
		Print("logging disabled")
	else
		Print(("logging %s - %d entries stored (/atze on|off)"):format(
			db.enabled and "on" or "off", #db.entries))
	end
end
