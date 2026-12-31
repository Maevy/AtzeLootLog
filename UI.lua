local addonName, ns = ...

local ROW_H = 24
local DETAIL_ROW_H = 28
local LOG_ROW_H = 32

local currentLogId, currentPlayer, pendingName
local rosterSelection = {}
local rosterMembers = {}
local remoteKeeper, pendingRequest

local ShowView, OpenAddDialog, UpdateShareButton, AskDeleteLog

local function ClassColor(class)
	local c = class and RAID_CLASS_COLORS[class]
	if c then
		return c.r, c.g, c.b
	end
	return 1, 1, 1
end

local function ColorText(text, r, g, b)
	return string.format("|cff%02x%02x%02x%s|r", r * 255, g * 255, b * 255, text)
end

local GetQualityColor = (C_Item and C_Item.GetItemQualityColor) or GetItemQualityColor

local function QualityColor(quality)
	if quality and quality >= 0 and GetQualityColor then
		local ok, r, g, b = pcall(GetQualityColor, quality)
		if ok and r then
			return r, g, b
		end
	end
	return 1, 1, 1
end

local BACKDROP = BackdropTemplateMixin and "BackdropTemplate" or nil

local function FindPlayer(log, name)
	for _, p in ipairs(log.players) do
		if p.name == name then
			return p
		end
	end
end

-- Scroll list with row recycling: initRow builds a row's widgets once,
-- updateRow binds data[index] to a visible slot on every refresh.
-- Row-aligned scrolling: the offset is a whole number of rows and only fully
-- visible rows are rendered. This client does not clip scroll children reliably
-- (SetClipsChildren alone left rows rendering past the viewport), so rows must
-- never be positioned outside it in the first place.
local function CreateScrollList(parent, rowHeight, initRow, updateRow)
	local list = {}
	local data = {}
	local rows = {}
	local offset = 0

	local sf = CreateFrame("ScrollFrame", nil, parent)
	sf:SetClipsChildren(true)
	local content = CreateFrame("Frame", nil, sf)
	sf:SetScrollChild(content)
	content:SetSize(1, 1)

	local slider = CreateFrame("Slider", nil, parent, BACKDROP)
	slider:SetWidth(12)
	slider:SetPoint("TOPLEFT", sf, "TOPRIGHT", 2, 0)
	slider:SetPoint("BOTTOMLEFT", sf, "BOTTOMRIGHT", 2, 0)
	slider:SetOrientation("VERTICAL")
	slider:SetMinMaxValues(0, 0)
	slider:SetValueStep(rowHeight)
	slider:SetObeyStepOnDrag(true)
	local track = slider:CreateTexture(nil, "BACKGROUND")
	track:SetAllPoints()
	track:SetColorTexture(0, 0, 0, 0.4)
	local thumb = slider:CreateTexture(nil, "OVERLAY")
	thumb:SetSize(12, 24)
	thumb:SetColorTexture(0.5, 0.5, 0.5, 0.9)
	slider:SetThumbTexture(thumb)
	slider:Hide()

	local function VisibleRows()
		return math.max(1, math.floor(sf:GetHeight() / rowHeight))
	end

	local function MaxOffset()
		return math.max(0, #data - VisibleRows())
	end

	local function Refresh()
		local height = sf:GetHeight()
		local width = sf:GetWidth()
		if height <= 0 or width <= 0 then
			return
		end
		content:SetWidth(width)
		content:SetHeight(math.max(#data * rowHeight, height))
		offset = math.min(offset, MaxOffset())
		sf:SetVerticalScroll(offset * rowHeight)
		slider:SetMinMaxValues(0, MaxOffset() * rowHeight)
		slider:SetValue(offset * rowHeight)
		slider:SetShown(MaxOffset() > 0)

		local visible = VisibleRows()
		for slot = 1, visible do
			local index = offset + slot
			local row = rows[slot]
			if not row then
				row = initRow(content)
				rows[slot] = row
			end
			row:SetSize(width, rowHeight)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(index - 1) * rowHeight)
			local entry = data[index]
			if entry then
				row.index = index
				row.entry = entry
				updateRow(row, entry, index)
				row:Show()
			else
				row:Hide()
			end
		end
		for slot = visible + 1, #rows do
			rows[slot]:Hide()
		end
	end

	slider:SetScript("OnValueChanged", function(_, value)
		offset = math.floor(value / rowHeight + 0.5)
		Refresh()
	end)

	sf:EnableMouseWheel(true)
	sf:SetScript("OnMouseWheel", function(_, delta)
		offset = math.max(0, math.min(MaxOffset(), offset - delta * 3))
		Refresh()
	end)
	sf:SetScript("OnSizeChanged", Refresh)

	function list.SetData(newData)
		data = newData or {}
		offset = 0
		Refresh()
	end
	function list.Refresh()
		Refresh()
	end
	list.frame = sf
	return list
end

local main = CreateFrame("Frame", "AtzeLootLogFrame", UIParent, BACKDROP)
main:SetSize(600, 460)
main:SetPoint("CENTER")
main:SetFrameStrata("DIALOG")
main:SetMovable(true)
main:EnableMouse(true)
main:RegisterForDrag("LeftButton")
main:SetScript("OnDragStart", main.StartMoving)
main:SetScript("OnDragStop", main.StopMovingOrSizing)
main:SetBackdrop({
	bgFile = "Interface/DialogFrame/UI-DialogBox-Background",
	edgeFile = "Interface/DialogFrame/UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 8, right = 8, top = 8, bottom = 8 },
})
main:Hide()
tinsert(UISpecialFrames, "AtzeLootLogFrame")

local title = main:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
title:SetPoint("TOP", 0, -14)

local close = CreateFrame("Button", nil, main, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -4, -4)

local function NewView()
	local v = CreateFrame("Frame", nil, main)
	v:SetPoint("TOPLEFT", 18, -40)
	v:SetPoint("BOTTOMRIGHT", -18, 16)
	v:Hide()
	return v
end

-- Home: list of existing logs plus the create button.
local home = NewView()
local homeHint = home:CreateFontString(nil, "OVERLAY", "GameFontDisable")
homeHint:SetPoint("CENTER", 0, 20)
homeHint:SetJustifyH("CENTER")
homeHint:SetText("No loot logs yet.\nCreate one to start tracking your raid's loot.")

local homeList = CreateScrollList(home, LOG_ROW_H,
	function(content)
		local row = CreateFrame("Frame", nil, content)
		row.nameBtn = CreateFrame("Button", nil, row)
		row.nameBtn:SetPoint("TOPLEFT", 0, 0)
		row.nameBtn:SetPoint("BOTTOMRIGHT", -34, 0)
		row.nameBtn:SetHighlightTexture("Interface/QuestUI/UI-QuestTitleHighlight")
		row.name = row.nameBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.name:SetPoint("TOPLEFT", 6, -4)
		row.meta = row.nameBtn:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.meta:SetPoint("BOTTOMLEFT", 6, 4)
		row.nameBtn:SetScript("OnClick", function(self)
			currentLogId = self:GetParent().entry.id
			remoteKeeper = nil
			ShowView("log")
		end)
		row.del = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		row.del:SetSize(26, 20)
		row.del:SetPoint("RIGHT", -4, 0)
		row.del:SetText("-")
		row.del:SetScript("OnClick", function(self)
			AskDeleteLog(self:GetParent().entry)
		end)
		return row
	end,
	function(row, entry)
		local log = entry.log
		row.name:SetText(log.name)
		local total = 0
		for _, p in ipairs(log.players) do
			local ms, os = ns.GetCounts(log, p.name)
			total = total + ms + os
		end
		row.meta:SetText(string.format("%s   -   %d players   -   %d items",
			date("%d.%m.%Y", log.createdAt), #log.players, total))
	end)
homeList.frame:SetPoint("TOPLEFT", 0, -6)
homeList.frame:SetPoint("BOTTOMRIGHT", 0, -44)

local newLogBtn = CreateFrame("Button", nil, home, "UIPanelButtonTemplate")
newLogBtn:SetSize(160, 26)
newLogBtn:SetPoint("BOTTOM", -80, 8)
newLogBtn:SetText("New Loot Log")
newLogBtn:SetScript("OnClick", function()
	ShowView("create")
end)
local scanBtn = CreateFrame("Button", nil, home, "UIPanelButtonTemplate")
scanBtn:SetSize(120, 26)
scanBtn:SetPoint("BOTTOM", 80, 8)
scanBtn:SetText("Scan")
scanBtn:SetScript("OnClick", function()
	if not IsInGroup() then
		print("|cff33ff99AtzeLootLog:|r you must be in a party or raid to scan.")
		return
	end
	remoteKeeper = nil
	ShowView("remote")
end)

-- Create: name the new log.
local create = NewView()
local createLabel = create:CreateFontString(nil, "OVERLAY", "GameFontNormal")
createLabel:SetPoint("TOP", 0, -40)
createLabel:SetText("Name your loot log:")
local createEdit = CreateFrame("EditBox", nil, create, "InputBoxTemplate")
createEdit:SetSize(320, 28)
createEdit:SetPoint("TOP", 0, -70)
createEdit:SetAutoFocus(false)
createEdit:SetMaxLetters(48)
local createError = create:CreateFontString(nil, "OVERLAY", "GameFontRed")
createError:SetPoint("TOP", 0, -105)
local createOk = CreateFrame("Button", nil, create, "UIPanelButtonTemplate")
createOk:SetSize(120, 26)
createOk:SetPoint("BOTTOM", -70, 16)
createOk:SetText("OK")
local createCancel = CreateFrame("Button", nil, create, "UIPanelButtonTemplate")
createCancel:SetSize(120, 26)
createCancel:SetPoint("BOTTOM", 70, 16)
createCancel:SetText("Cancel")

local function CreateOk()
	local name = strtrim(createEdit:GetText())
	if name == "" then
		createError:SetText("Please enter a name.")
		return
	end
	pendingName = name
	ShowView("roster")
end
createOk:SetScript("OnClick", CreateOk)
createEdit:SetScript("OnEnterPressed", CreateOk)
createCancel:SetScript("OnClick", function()
	ShowView("home")
end)

-- Roster: pick the guild members for the new log.
local roster = NewView()
local rosterHeader = roster:CreateFontString(nil, "OVERLAY", "GameFontNormal")
rosterHeader:SetPoint("TOPLEFT", 0, -4)
local rosterNone = CreateFrame("Button", nil, roster, "UIPanelButtonTemplate")
rosterNone:SetSize(70, 22)
rosterNone:SetPoint("TOPRIGHT", 0, 0)
rosterNone:SetText("None")
local rosterAll = CreateFrame("Button", nil, roster, "UIPanelButtonTemplate")
rosterAll:SetSize(70, 22)
rosterAll:SetPoint("RIGHT", rosterNone, "LEFT", -6, 0)
rosterAll:SetText("All")
local rosterMsg = roster:CreateFontString(nil, "OVERLAY", "GameFontDisable")
rosterMsg:SetPoint("CENTER", 0, 20)

local rosterList = CreateScrollList(roster, ROW_H,
	function(content)
		local row = CreateFrame("Frame", nil, content)
		row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
		row.check:SetSize(24, 24)
		row.check:SetPoint("LEFT", 0, 0)
		row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.label:SetPoint("LEFT", row.check, "RIGHT", 4, 0)
		row.check:SetScript("OnClick", function(self)
			local member = self:GetParent().entry
			rosterSelection[member.name] = self:GetChecked()
		end)
		return row
	end,
	function(row, entry)
		row.check:SetChecked(rosterSelection[entry.name] and true or false)
		local r, g, b = ClassColor(entry.class)
		row.label:SetText(ColorText(entry.name, r, g, b) .. "  (" .. entry.level .. ")")
	end)
rosterList.frame:SetPoint("TOPLEFT", 0, -30)
rosterList.frame:SetPoint("BOTTOMRIGHT", 0, -44)

local rosterError = roster:CreateFontString(nil, "OVERLAY", "GameFontRed")
rosterError:SetPoint("BOTTOMLEFT", 0, 22)
local rosterOk = CreateFrame("Button", nil, roster, "UIPanelButtonTemplate")
rosterOk:SetSize(100, 26)
rosterOk:SetPoint("BOTTOMRIGHT", 0, 10)
rosterOk:SetText("OK")
local rosterCancel = CreateFrame("Button", nil, roster, "UIPanelButtonTemplate")
rosterCancel:SetSize(100, 26)
rosterCancel:SetPoint("RIGHT", rosterOk, "LEFT", -8, 0)
rosterCancel:SetText("Cancel")

local function RebuildRoster()
	rosterMembers = ns.GetGuildMembers()
	for _, m in ipairs(rosterMembers) do
		if rosterSelection[m.name] == nil then
			rosterSelection[m.name] = true
		end
	end
	if not ns.IsInGuild() then
		rosterMsg:SetText("You are not in a guild.")
		rosterMsg:Show()
		rosterOk:Disable()
	elseif #rosterMembers == 0 then
		rosterMsg:SetText("Loading guild roster...")
		rosterMsg:Show()
		rosterOk:Disable()
		ns.AskGuildRoster()
	else
		rosterMsg:Hide()
		rosterOk:Enable()
	end
	rosterList.SetData(rosterMembers)
end

local function EnterRoster()
	rosterSelection = {}
	rosterHeader:SetText('Who should be in "' .. pendingName .. '"?')
	rosterError:SetText("")
	ns.AskGuildRoster()
	RebuildRoster()
end

rosterAll:SetScript("OnClick", function()
	for _, m in ipairs(rosterMembers) do
		rosterSelection[m.name] = true
	end
	rosterList.Refresh()
end)
rosterNone:SetScript("OnClick", function()
	for _, m in ipairs(rosterMembers) do
		rosterSelection[m.name] = false
	end
	rosterList.Refresh()
end)
rosterOk:SetScript("OnClick", function()
	local chosen = {}
	for _, m in ipairs(rosterMembers) do
		if rosterSelection[m.name] then
			chosen[#chosen + 1] = m
		end
	end
	if #chosen == 0 then
		rosterError:SetText("Select at least one member.")
		return
	end
	currentLogId = ns.CreateLog(pendingName, chosen)
	ShowView("log")
end)
rosterCancel:SetScript("OnClick", function()
	ShowView("home")
end)

-- Log: the main table with MS/OS counters and the + button.
local logView = NewView()
local logTitle = logView:CreateFontString(nil, "OVERLAY", "GameFontNormal")
logTitle:SetPoint("TOPLEFT", 0, -4)
logTitle:SetWidth(310)
logTitle:SetJustifyH("LEFT")
logTitle:SetWordWrap(false)
local logBack = CreateFrame("Button", nil, logView, "UIPanelButtonTemplate")
logBack:SetSize(70, 22)
logBack:SetPoint("TOPRIGHT", 0, 0)
logBack:SetText("Back")
logBack:SetScript("OnClick", function()
	ShowView(remoteKeeper and "remote" or "home")
end)
local colPlayer = logView:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
colPlayer:SetPoint("TOPLEFT", 6, -30)
colPlayer:SetText("Player")
local colMS = logView:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
colMS:SetPoint("TOPLEFT", 336, -30)
colMS:SetText("MS")
local colOS = logView:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
colOS:SetPoint("TOPLEFT", 390, -30)
colOS:SetText("OS")

local logList = CreateScrollList(logView, ROW_H,
	function(content)
		local row = CreateFrame("Frame", nil, content)
		row.nameBtn = CreateFrame("Button", nil, row)
		row.nameBtn:SetPoint("TOPLEFT", 0, 0)
		row.nameBtn:SetPoint("BOTTOMLEFT", 0, 0)
		row.nameBtn:SetWidth(300)
		row.nameBtn:SetHighlightTexture("Interface/QuestUI/UI-QuestTitleHighlight")
		row.name = row.nameBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.name:SetPoint("LEFT", 6, 0)
		row.nameBtn:SetScript("OnClick", function(self)
			currentPlayer = self:GetParent().entry.name
			ShowView("detail")
		end)
		row.ms = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.ms:SetPoint("LEFT", 336, 0)
		row.os = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.os:SetPoint("LEFT", 390, 0)
		row.plus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		row.plus:SetSize(26, 20)
		row.plus:SetPoint("RIGHT", -4, 0)
		row.plus:SetText("+")
		row.plus:SetScript("OnClick", function(self)
			OpenAddDialog(self:GetParent().entry.name)
		end)
		return row
	end,
	function(row, entry)
		local log = remoteKeeper and ns.GetRemoteLog(remoteKeeper) or ns.GetLog(currentLogId)
		local r, g, b = ClassColor(entry.class)
		row.name:SetText(ColorText(entry.name, r, g, b))
		local ms, os = ns.GetCounts(log, entry.name)
		row.ms:SetText(ms)
		row.os:SetText(os)
		row.plus:SetShown(not remoteKeeper)
	end)
logList.frame:SetPoint("TOPLEFT", 0, -46)
logList.frame:SetPoint("BOTTOMRIGHT", 0, -10)

local manageBtn = CreateFrame("Button", nil, logView, "UIPanelButtonTemplate")
manageBtn:SetSize(130, 22)
manageBtn:SetFrameLevel(logView:GetFrameLevel() + 5)
manageBtn:SetPoint("RIGHT", logBack, "LEFT", -8, 0)
manageBtn:SetText("Manage Players")
manageBtn:SetScript("OnClick", function()
	ShowView("manage")
end)
local shareBtn = CreateFrame("Button", nil, logView, "UIPanelButtonTemplate")
shareBtn:SetSize(90, 22)
shareBtn:SetFrameLevel(logView:GetFrameLevel() + 5)
shareBtn:SetPoint("RIGHT", manageBtn, "LEFT", -8, 0)
shareBtn:SetScript("OnClick", function()
	if ns.GetSharing() == currentLogId then
		ns.SetSharing(nil)
	else
		ns.SetSharing(currentLogId)
	end
end)
UpdateShareButton = function()
	shareBtn:SetText(ns.GetSharing() == currentLogId and "Share: ON" or "Share: OFF")
end

local function RefreshLogView()
	local log
	if remoteKeeper then
		log = ns.GetRemoteLog(remoteKeeper)
		if not log then
			remoteKeeper = nil
			ShowView("remote")
			return
		end
		logTitle:SetWidth(380)
		logTitle:SetText(log.name .. "  (read-only - " .. (ns.GetRemoteKeeperName(remoteKeeper) or "?") .. ")")
		shareBtn:Hide()
		manageBtn:Hide()
	else
		log = ns.GetLog(currentLogId)
		if not log then
			ShowView("home")
			return
		end
		logTitle:SetWidth(200)
		logTitle:SetText(log.name)
		shareBtn:Show()
		manageBtn:Show()
		UpdateShareButton()
	end
	logList.SetData(log.players)
end

-- Detail: one player's items with timestamps and the - button.
local detail = NewView()
local detailTitle = detail:CreateFontString(nil, "OVERLAY", "GameFontNormal")
detailTitle:SetPoint("TOPLEFT", 0, -4)
local detailBack = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
detailBack:SetSize(90, 22)
detailBack:SetPoint("TOPRIGHT", 0, 0)
detailBack:SetText("Back")
detailBack:SetScript("OnClick", function()
	ShowView("log")
end)
local detailEmpty = detail:CreateFontString(nil, "OVERLAY", "GameFontDisable")
detailEmpty:SetPoint("CENTER", 0, 20)
detailEmpty:SetText("No items logged for this player yet.")

-- Forward-declared so the row handlers below capture the local as an upvalue;
-- inside its own initializer `detailList` would resolve to a nil global.
local detailList
detailList = CreateScrollList(detail, DETAIL_ROW_H,
	function(content)
		local row = CreateFrame("Frame", nil, content)
		row:EnableMouse(true)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(22, 22)
		row.icon:SetPoint("LEFT", 2, 0)
		row.item = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.item:SetPoint("LEFT", 32, 0)
		row.item:SetWidth(250)
		row.item:SetJustifyH("LEFT")
		row.item:SetWordWrap(false)
		row.spec = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.spec:SetPoint("LEFT", 292, 0)
		row.when = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.when:SetPoint("LEFT", 330, 0)
		row.minus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		row.minus:SetSize(26, 20)
		row.minus:SetPoint("RIGHT", -4, 0)
		row.minus:SetText("-")
		row.minus:SetScript("OnClick", function(self)
			if remoteKeeper then
				return
			end
			local r = self:GetParent()
			local log = ns.GetLog(currentLogId)
			ns.RemoveEntry(log, currentPlayer, r.index)
			local entries = ns.GetEntries(log, currentPlayer)
			detailEmpty:SetShown(#entries == 0)
			local ok, err = pcall(detailList.Refresh)
			if not ok then
				print("|cff33ff99AtzeLootLog:|r refresh error: " .. tostring(err))
			end
		end)
		row:SetScript("OnEnter", function(self)
			if self.entry then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetHyperlink("item:" .. self.entry.itemID)
				GameTooltip:Show()
			end
		end)
		row:SetScript("OnLeave", function()
			GameTooltip:Hide()
		end)
		return row
	end,
	function(row, entry)
		row.icon:SetTexture(entry.icon or "Interface/Icons/INV_Misc_QuestionMark")
		local name = entry.itemName or ("Item #" .. entry.itemID)
		local r, g, b = QualityColor(entry.quality)
		row.item:SetText(ColorText(name, r, g, b))
		if entry.spec == "MS" then
			row.spec:SetText(ColorText("MS", 0.3, 1, 0.3))
		else
			row.spec:SetText(ColorText("OS", 0.7, 0.7, 0.7))
		end
		row.when:SetText(date("%d.%m.%y %H:%M", entry.time))
		row.minus:SetShown(not remoteKeeper)
	end)
detailList.frame:SetPoint("TOPLEFT", 0, -30)
detailList.frame:SetPoint("BOTTOMRIGHT", 0, -10)

local function RefreshDetail()
	local log = remoteKeeper and ns.GetRemoteLog(remoteKeeper) or ns.GetLog(currentLogId)
	if not log then
		ShowView(remoteKeeper and "remote" or "home")
		return
	end
	local p = FindPlayer(log, currentPlayer)
	local r, g, b = ClassColor(p and p.class)
	detailTitle:SetText(ColorText(currentPlayer, r, g, b) .. "  -  " .. log.name)
	local entries = ns.GetEntries(log, currentPlayer)
	detailEmpty:SetShown(#entries == 0)
	detailList.SetData(entries)
end

-- Add-item dialog: player dropdown, MS/OS choice, itemID entry with preview.
-- Alt-clicking an item link in chat opens it pre-filled.
local dialog = CreateFrame("Frame", nil, main, BACKDROP)
dialog:SetSize(340, 280)
dialog:SetPoint("CENTER", main, "CENTER", 0, 30)
dialog:SetFrameLevel(main:GetFrameLevel() + 20)
dialog:SetBackdrop({
	bgFile = "Interface/DialogFrame/UI-DialogBox-Background",
	edgeFile = "Interface/DialogFrame/UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 24,
	insets = { left = 6, right = 6, top = 6, bottom = 6 },
})
dialog:Hide()
local dialogTitle = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormal")
dialogTitle:SetPoint("TOP", 0, -14)
dialogTitle:SetText("Add item")

local dialogPlayer
local dialogPlayers = {}

local playerLabel = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormal")
playerLabel:SetPoint("TOPLEFT", 30, -46)
playerLabel:SetText("Player:")
local playerBtn = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate")
playerBtn:SetSize(220, 24)
playerBtn:SetPoint("TOPLEFT", 100, -42)

local playerPick = CreateFrame("Frame", nil, dialog, BACKDROP)
playerPick:SetPoint("TOPLEFT", playerBtn, "BOTTOMLEFT", 0, -2)
playerPick:SetSize(220, 180)
playerPick:SetFrameLevel(dialog:GetFrameLevel() + 10)
playerPick:SetBackdrop({
	bgFile = "Interface/DialogFrame/UI-DialogBox-Background",
	edgeFile = "Interface/DialogFrame/UI-DialogBox-Border",
	tile = true, tileSize = 16, edgeSize = 16,
	insets = { left = 4, right = 4, top = 4, bottom = 4 },
})
playerPick:Hide()
local playerPickList = CreateScrollList(playerPick, 22,
	function(content)
		local row = CreateFrame("Button", nil, content)
		row:SetHighlightTexture("Interface/QuestUI/UI-QuestTitleHighlight")
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.name:SetPoint("LEFT", 6, 0)
		row:SetScript("OnClick", function(self)
			dialogPlayer = self.entry.name
			playerBtn:SetText(dialogPlayer)
			playerPick:Hide()
		end)
		return row
	end,
	function(row, entry)
		local r, g, b = ClassColor(entry.class)
		row.name:SetText(ColorText(entry.name, r, g, b))
	end)
playerPickList.frame:SetPoint("TOPLEFT", 4, -4)
playerPickList.frame:SetPoint("BOTTOMRIGHT", -4, 4)

playerBtn:SetScript("OnClick", function()
	if playerPick:IsShown() then
		playerPick:Hide()
	else
		playerPickList.SetData(dialogPlayers)
		playerPick:Show()
	end
end)
dialog:SetScript("OnHide", function()
	playerPick:Hide()
end)

local msCheck = CreateFrame("CheckButton", nil, dialog, "UICheckButtonTemplate")
msCheck:SetSize(24, 24)
msCheck:SetPoint("TOPLEFT", 30, -80)
local msLabel = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
msLabel:SetPoint("LEFT", msCheck, "RIGHT", 2, 0)
msLabel:SetText("Mainspec")
local osCheck = CreateFrame("CheckButton", nil, dialog, "UICheckButtonTemplate")
osCheck:SetSize(24, 24)
osCheck:SetPoint("TOPLEFT", 170, -80)
local osLabel = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
osLabel:SetPoint("LEFT", osCheck, "RIGHT", 2, 0)
osLabel:SetText("Offspec")
msCheck:SetScript("OnClick", function(self)
	if self:GetChecked() then
		osCheck:SetChecked(false)
	else
		self:SetChecked(true)
	end
end)
osCheck:SetScript("OnClick", function(self)
	if self:GetChecked() then
		msCheck:SetChecked(false)
	else
		self:SetChecked(true)
	end
end)

local itemLabel = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormal")
itemLabel:SetPoint("TOPLEFT", 30, -118)
itemLabel:SetText("Item ID:")
local itemEdit = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
itemEdit:SetSize(170, 24)
itemEdit:SetPoint("TOPLEFT", 100, -114)
itemEdit:SetAutoFocus(false)
itemEdit:SetNumeric(true)
itemEdit:SetMaxLetters(9)

local previewIcon = dialog:CreateTexture(nil, "ARTWORK")
previewIcon:SetSize(22, 22)
previewIcon:SetPoint("TOPLEFT", 30, -150)
previewIcon:SetTexture("Interface/Icons/INV_Misc_QuestionMark")
local previewName = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
previewName:SetPoint("LEFT", previewIcon, "RIGHT", 6, 0)
previewName:SetWidth(250)
previewName:SetJustifyH("LEFT")
previewName:SetWordWrap(false)

local function UpdateItemPreview(itemID)
	if not itemID or itemID <= 0 then
		previewIcon:SetTexture("Interface/Icons/INV_Misc_QuestionMark")
		previewName:SetText("")
		return
	end
	ns.ResolveItem(itemID, function(name, quality, icon)
		-- The field may hold a different ID by the time the item loads.
		if tonumber(itemEdit:GetText()) ~= itemID then
			return
		end
		previewIcon:SetTexture(icon or "Interface/Icons/INV_Misc_QuestionMark")
		local r, g, b = QualityColor(quality)
		previewName:SetText(ColorText(name or ("Item #" .. itemID), r, g, b))
	end)
end
itemEdit:SetScript("OnEditFocusLost", function()
	UpdateItemPreview(tonumber(itemEdit:GetText()))
end)

local dialogError = dialog:CreateFontString(nil, "OVERLAY", "GameFontRed")
dialogError:SetPoint("TOP", 0, -184)
local dialogOk = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate")
dialogOk:SetSize(100, 24)
dialogOk:SetPoint("BOTTOM", -60, 16)
dialogOk:SetText("OK")
local dialogCancel = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate")
dialogCancel:SetSize(100, 24)
dialogCancel:SetPoint("BOTTOM", 60, 16)
dialogCancel:SetText("Cancel")

OpenAddDialog = function(playerName, itemID)
	local log = ns.GetLog(currentLogId)
	if not log then
		return
	end
	playerPick:Hide()
	dialogPlayers = log.players
	dialogPlayer = playerName
	if not dialogPlayer and itemID then
		local recent = ns.FindRecentLoot(itemID)
		if recent and recent.name then
			local key = ns.NameKey(recent.name)
			for _, p in ipairs(log.players) do
				if ns.NameKey(p.name) == key then
					dialogPlayer = p.name
					break
				end
			end
		end
	end
	if not dialogPlayer and #log.players > 0 then
		dialogPlayer = log.players[1].name
	end
	playerBtn:SetText(dialogPlayer or "pick a player")
	msCheck:SetChecked(true)
	osCheck:SetChecked(false)
	itemEdit:SetText(itemID and tostring(itemID) or "")
	dialogError:SetText("")
	UpdateItemPreview(itemID)
	dialog:Show()
	itemEdit:SetFocus()
end

local function DialogOk()
	local itemID = tonumber(itemEdit:GetText())
	if not itemID or itemID <= 0 then
		dialogError:SetText("Enter a valid item ID.")
		return
	end
	if not dialogPlayer then
		dialogError:SetText("Pick a player first.")
		return
	end
	local log = ns.GetLog(currentLogId)
	local spec = msCheck:GetChecked() and "MS" or "OS"
	ns.AddEntry(log, dialogPlayer, itemID, spec)
	dialog:Hide()
	logList.Refresh()
end
dialogOk:SetScript("OnClick", DialogOk)
itemEdit:SetScript("OnEnterPressed", DialogOk)
dialogCancel:SetScript("OnClick", function()
	dialog:Hide()
end)

-- Manage: add forgotten guild members, remove players who left.
local manage = NewView()
local manageTitle = manage:CreateFontString(nil, "OVERLAY", "GameFontNormal")
manageTitle:SetPoint("TOPLEFT", 0, -4)
local manageBack = CreateFrame("Button", nil, manage, "UIPanelButtonTemplate")
manageBack:SetSize(90, 22)
manageBack:SetPoint("TOPRIGHT", 0, 0)
manageBack:SetText("Back")
manageBack:SetScript("OnClick", function()
	ShowView("log")
end)
local manageInHeader = manage:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
manageInHeader:SetPoint("TOPLEFT", 6, -30)
manageInHeader:SetText("In this log")
local manageAddHeader = manage:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
manageAddHeader:SetPoint("TOPLEFT", 292, -30)
manageAddHeader:SetText("Add from guild")
local manageEmpty = manage:CreateFontString(nil, "OVERLAY", "GameFontDisable")
manageEmpty:SetPoint("CENTER", manage, "CENTER", -145, 0)
manageEmpty:SetText("No players in this log.")
local manageGuildMsg = manage:CreateFontString(nil, "OVERLAY", "GameFontDisable")
manageGuildMsg:SetPoint("CENTER", manage, "CENTER", 146, 0)
manageGuildMsg:SetWidth(250)
manageGuildMsg:SetJustifyH("CENTER")

local manageMembers = {}
local RebuildManage, AskRemovePlayer

local manageInList = CreateScrollList(manage, ROW_H,
	function(content)
		local row = CreateFrame("Frame", nil, content)
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.name:SetPoint("LEFT", 6, 0)
		row.name:SetWidth(160)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.count = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.count:SetPoint("LEFT", 168, 0)
		row.remove = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		row.remove:SetSize(26, 20)
		row.remove:SetPoint("RIGHT", -2, 0)
		row.remove:SetText("-")
		row.remove:SetScript("OnClick", function(self)
			local p = self:GetParent().entry
			local log = ns.GetLog(currentLogId)
			local ms, os = ns.GetCounts(log, p.name)
			if ms + os > 0 then
				AskRemovePlayer(p.name, ms + os)
			else
				ns.RemovePlayer(log, p.name)
				RebuildManage()
			end
		end)
		return row
	end,
	function(row, entry)
		local r, g, b = ClassColor(entry.class)
		row.name:SetText(ColorText(entry.name, r, g, b))
		local log = ns.GetLog(currentLogId)
		local ms, os = ns.GetCounts(log, entry.name)
		local total = ms + os
		row.count:SetText(total > 0 and (total .. " items") or "")
	end)
manageInList.frame:SetPoint("TOPLEFT", 0, -46)
manageInList.frame:SetPoint("BOTTOMLEFT", 0, -10)
manageInList.frame:SetWidth(262)

local manageAddList = CreateScrollList(manage, ROW_H,
	function(content)
		local row = CreateFrame("Frame", nil, content)
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.name:SetPoint("LEFT", 6, 0)
		row.name:SetWidth(200)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.add = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		row.add:SetSize(26, 20)
		row.add:SetPoint("RIGHT", -2, 0)
		row.add:SetText("+")
		row.add:SetScript("OnClick", function(self)
			local log = ns.GetLog(currentLogId)
			ns.AddPlayer(log, self:GetParent().entry)
			RebuildManage()
		end)
		return row
	end,
	function(row, entry)
		local r, g, b = ClassColor(entry.class)
		row.name:SetText(ColorText(entry.name, r, g, b) .. "  (" .. entry.level .. ")")
	end)
manageAddList.frame:SetPoint("TOPLEFT", 292, -46)
manageAddList.frame:SetPoint("BOTTOMRIGHT", 0, -10)

RebuildManage = function()
	local log = ns.GetLog(currentLogId)
	if not log then
		ShowView("home")
		return
	end
	manageTitle:SetText("Manage players - " .. log.name)
	manageEmpty:SetShown(#log.players == 0)
	manageInList.SetData(log.players)
	local inLog = {}
	for _, p in ipairs(log.players) do
		local key = ns.NameKey(p.name)
		if key then
			inLog[key] = true
		end
	end
	local all = ns.GetGuildMembers()
	manageMembers = {}
	for _, m in ipairs(all) do
		if not inLog[ns.NameKey(m.name)] then
			manageMembers[#manageMembers + 1] = m
		end
	end
	manageAddList.SetData(manageMembers)
	if not ns.IsInGuild() then
		manageGuildMsg:SetText("You are not in a guild.")
	elseif #all == 0 then
		manageGuildMsg:SetText("Loading guild roster...")
		ns.AskGuildRoster()
	elseif #manageMembers == 0 then
		manageGuildMsg:SetText("All guild members are in this log.")
	else
		manageGuildMsg:SetText("")
	end
end

-- Removing a player with logged items asks first: their entries go with them.
local confirm = CreateFrame("Frame", nil, main, BACKDROP)
confirm:SetSize(340, 150)
confirm:SetPoint("CENTER", main, "CENTER", 0, 30)
confirm:SetFrameLevel(main:GetFrameLevel() + 20)
confirm:SetBackdrop({
	bgFile = "Interface/DialogFrame/UI-DialogBox-Background",
	edgeFile = "Interface/DialogFrame/UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 24,
	insets = { left = 6, right = 6, top = 6, bottom = 6 },
})
confirm:Hide()
local confirmText = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
confirmText:SetPoint("TOP", 0, -20)
confirmText:SetWidth(300)
confirmText:SetJustifyH("CENTER")
local confirmOk = CreateFrame("Button", nil, confirm, "UIPanelButtonTemplate")
confirmOk:SetSize(100, 24)
confirmOk:SetPoint("BOTTOM", -60, 16)
confirmOk:SetText("Remove")
local confirmCancel = CreateFrame("Button", nil, confirm, "UIPanelButtonTemplate")
confirmCancel:SetSize(100, 24)
confirmCancel:SetPoint("BOTTOM", 60, 16)
confirmCancel:SetText("Cancel")

local confirmAction

AskRemovePlayer = function(playerName, total)
	local items = total == 1 and "1 logged item" or (total .. " logged items")
	confirmText:SetText("Remove " .. playerName .. " from this log?\n" .. items .. " will be removed too.")
	confirmAction = function()
		local log = ns.GetLog(currentLogId)
		if log then
			ns.RemovePlayer(log, playerName)
		end
		RebuildManage()
	end
	confirm:Show()
end

AskDeleteLog = function(entry)
	local log = entry.log
	local total = 0
	for _, p in ipairs(log.players) do
		local ms, os = ns.GetCounts(log, p.name)
		total = total + ms + os
	end
	confirmText:SetText('Delete loot log "' .. log.name .. '"?\n' .. #log.players .. " players and " .. total .. " logged items will be removed.")
	confirmAction = function()
		ns.DeleteLog(entry.id)
		if currentLogId == entry.id then
			currentLogId = nil
		end
		ShowView("home")
	end
	confirm:Show()
end

confirmOk:SetScript("OnClick", function()
	confirm:Hide()
	if confirmAction then
		confirmAction()
	end
end)
confirmCancel:SetScript("OnClick", function()
	confirm:Hide()
end)

-- Remote: shared logs discovered on the group channel, viewed read-only.
local remote = NewView()
local remoteBack = CreateFrame("Button", nil, remote, "UIPanelButtonTemplate")
remoteBack:SetSize(70, 22)
remoteBack:SetPoint("TOPRIGHT", 0, 0)
remoteBack:SetText("Back")
remoteBack:SetScript("OnClick", function()
	ShowView("home")
end)
local remoteRescan = CreateFrame("Button", nil, remote, "UIPanelButtonTemplate")
remoteRescan:SetSize(90, 22)
remoteRescan:SetPoint("RIGHT", remoteBack, "LEFT", -8, 0)
remoteRescan:SetText("Rescan")
local remoteStatus = remote:CreateFontString(nil, "OVERLAY", "GameFontDisable")
remoteStatus:SetPoint("CENTER", 0, 20)
remoteStatus:SetWidth(420)
remoteStatus:SetJustifyH("CENTER")

local remoteList = CreateScrollList(remote, LOG_ROW_H,
	function(content)
		local row = CreateFrame("Button", nil, content)
		row:SetHighlightTexture("Interface/QuestUI/UI-QuestTitleHighlight")
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.name:SetPoint("TOPLEFT", 6, -4)
		row.meta = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.meta:SetPoint("BOTTOMLEFT", 6, 4)
		row:SetScript("OnClick", function(self)
			local d = self.entry
			pendingRequest = ns.NameKey(d.keeper)
			ns.RequestLog(d.keeper)
			remoteStatus:SetText("Loading " .. d.keeper .. "'s log...")
		end)
		return row
	end,
	function(row, entry)
		row.name:SetText(entry.keeper .. "  -  " .. entry.name)
		row.meta:SetText(string.format("%d players   -   %d items", entry.players, entry.items))
	end)
remoteList.frame:SetPoint("TOPLEFT", 0, -30)
remoteList.frame:SetPoint("BOTTOMRIGHT", 0, -10)

local scanStarted = 0

local function RefreshRemote()
	local list = ns.GetDiscovered()
	remoteList.SetData(list)
	if not IsInGroup() then
		remoteStatus:SetText("You must be in a party or raid.")
	elseif #list > 0 then
		remoteStatus:SetText("")
	elseif GetTime() - scanStarted < 2.5 then
		remoteStatus:SetText("Scanning...")
	else
		remoteStatus:SetText("No shared logs found.\nThe log keeper must press Share in their log.")
	end
end

local function DoScan()
	scanStarted = GetTime()
	ns.ScanForLogs()
	RefreshRemote()
	C_Timer.After(2.6, function()
		if remote:IsShown() then
			RefreshRemote()
		end
	end)
end
remoteRescan:SetScript("OnClick", DoScan)

local views = {
	home = home,
	create = create,
	roster = roster,
	log = logView,
	detail = detail,
	manage = manage,
	remote = remote,
}

ShowView = function(name)
	for _, v in pairs(views) do
		v:Hide()
	end
	dialog:Hide()
	confirm:Hide()
	views[name]:Show()
	title:SetText("AtzeLootLog")
	if name == "home" then
		local logs = ns.GetLogs()
		homeHint:SetShown(#logs == 0)
		homeList.SetData(logs)
	elseif name == "create" then
		title:SetText("New Loot Log")
		createEdit:SetText("")
		createError:SetText("")
		createEdit:SetFocus()
	elseif name == "roster" then
		title:SetText("New Loot Log")
		EnterRoster()
	elseif name == "log" then
		RefreshLogView()
	elseif name == "detail" then
		RefreshDetail()
	elseif name == "manage" then
		ns.AskGuildRoster()
		RebuildManage()
	elseif name == "remote" then
		title:SetText("Shared Loot Logs")
		DoScan()
	end
end

ns.ToggleWindow = function()
	if main:IsShown() then
		main:Hide()
	else
		main:Show()
		ShowView("home")
	end
end

ns.OnGuildRosterUpdate = function()
	if roster:IsShown() then
		RebuildRoster()
	elseif manage:IsShown() then
		RebuildManage()
	end
end

ns.OnItemResolved = function()
	if detail:IsShown() then
		detailList.Refresh()
	end
end

ns.OnDiscovered = function()
	if remote:IsShown() then
		RefreshRemote()
	end
end

ns.OnRemoteLog = function(key)
	if pendingRequest == key then
		pendingRequest = nil
		if ns.GetRemoteLog(key) then
			remoteKeeper = key
			ShowView("log")
		elseif remote:IsShown() then
			RefreshRemote()
		end
	elseif remoteKeeper == key then
		if not ns.GetRemoteLog(key) then
			remoteKeeper = nil
			ShowView("remote")
		elseif logView:IsShown() then
			RefreshLogView()
		elseif detail:IsShown() then
			RefreshDetail()
		end
	end
end

ns.OnSharingChanged = function()
	if logView:IsShown() then
		UpdateShareButton()
	end
end

-- Alt-click an item link in chat: open the add dialog pre-filled, with the
-- looter pre-selected when the link matches a recent loot line.
hooksecurefunc("SetItemRef", function(link)
	if not IsAltKeyDown() or type(link) ~= "string" or ns.IsSecret(link) then
		return
	end
	local itemID = tonumber(link:match("^item:(%d+)"))
	if not itemID then
		return
	end
	local logs = ns.GetLogs()
	if #logs == 0 then
		print("|cff33ff99AtzeLootLog:|r create a loot log first (/atze).")
		return
	end
	if not currentLogId or not ns.GetLog(currentLogId) then
		currentLogId = logs[1].id
	end
	remoteKeeper = nil
	main:Show()
	ShowView("log")
	OpenAddDialog(nil, itemID)
end)

ns.Debug = function()
	print("|cff33ff99AtzeLootLog debug:|r " .. ns.DebugInfo())
	local log = currentLogId and ns.GetLog(currentLogId)
	print("  log=" .. tostring(currentLogId) .. " player=" .. tostring(currentPlayer)
		.. " detailShown=" .. tostring(detail:IsShown()))
	if log and currentPlayer then
		print("  entries=" .. #ns.GetEntries(log, currentPlayer))
	end
	if detail:IsShown() then
		local ok, err = pcall(detailList.Refresh)
		print("  detailList.Refresh -> " .. (ok and "OK" or ("ERROR: " .. tostring(err))))
	end
end
