if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_RaidBosses.lua  --  Loadout Manager raid bosses
--  Per-boss raid loadouts (owner 2026-12-03): this season's raids (SEASON_RAIDS
--  below), their bosses from the Encounter Journal, which of
--  them are dead (the instance lock, the saved lockout and kills seen this
--  session) and the picker that offers the loadouts the bosses still alive
--  need. The engine (EUI_AuraBuffReminders_Loadouts.lua) decides when to ask;
--  this file only reads the game and draws. Retail only.
-------------------------------------------------------------------------------
local _, ns = ...
local RB = {}
ns.RaidBosses = RB
if EllesmereUI.IS_FOREVER then return end

local NO_ENTRIES = {}
local RAID_MYTHIC, RAID_FINDER = 16, 17

-------------------------------------------------------------------------------
--  Season raids
-------------------------------------------------------------------------------
-- SEASON UPDATE: this season's raids (the journal's order, client 12.1.7
-- JournalTierXInstance). The Loadout Manager's own list: Talent Reminders keeps
-- its own raid. The Encounter Journal's Current Season raids it does not name
-- join it the first time a raid is asked about; these stand in until then.
local SEASON_RAIDS = {
    { name = "The Tidebound Grotto", id = 2987 },
    { name = "The Venomous Abyss", id = 3004 },
    { name = "The Unbinding of Kith'ix", id = 3095 },
}

local function Listed(instanceID)
    for _, raid in ipairs(SEASON_RAIDS) do
        if raid.id == instanceID then return true end
    end
    return false
end

-- The season's raids from the Encounter Journal (owner 2026-12-07): the
-- Current Season tier is the one after the last expansion's (Blizzard_
-- EncounterJournal: a tier past EJ_TIER_DATA is "current season"); its raids
-- the list does not hold yet join it. The journal's selected tier is shared
-- with its window, so it is put back. Returns whether the journal answered.
local function AddJournalRaids()
    if not (EJ_GetNumTiers and EJ_SelectTier and EJ_GetCurrentTier and EJ_GetInstanceByIndex
            and EJ_GetInstanceInfo and LE_EXPANSION_LEVEL_CURRENT) then return false end
    local tier = LE_EXPANSION_LEVEL_CURRENT + 2
    if EJ_GetNumTiers() < tier then return false end
    -- The world bosses' entry carries the expansion's name (its tier's, both
    -- localized): the live client shows it with difficulties, so the name
    -- is what tells it apart (owner 2026-12-07: "remove the Midnight section").
    local worldBosses = EJ_GetTierInfo and EJ_GetTierInfo(tier - 1)
    local saved = EJ_GetCurrentTier()
    EJ_SelectTier(tier)
    local i = 1
    while true do
        local journalID = EJ_GetInstanceByIndex(i, true)
        if not journalID then break end
        local name, _, _, _, _, _, _, _, showsDifficulty, instanceID = EJ_GetInstanceInfo(journalID)
        if name and name ~= worldBosses and showsDifficulty and instanceID and instanceID ~= 0
            and not Listed(instanceID) then
            SEASON_RAIDS[#SEASON_RAIDS + 1] = { name = name, id = instanceID }
        end
        i = i + 1
    end
    if saved and saved ~= EJ_GetCurrentTier() then EJ_SelectTier(saved) end
    return i > 1
end
-- On demand only, asked again until the journal has answered.
local journalJoined
local function JoinJournalRaids()
    if journalJoined then return end
    local ok, answered = pcall(AddJournalRaids)
    journalJoined = ok and answered or nil
end

-- { { id = instance ID, name }, ... } in the list's order.
function RB.SeasonRaids()
    JoinJournalRaids()
    local list = {}
    for i, raid in ipairs(SEASON_RAIDS) do
        local name = GetRealZoneText(raid.id)
        if not name or name == "" then name = raid.name end
        list[i] = { id = raid.id, name = name }
    end
    return list
end

function RB.IsSeasonRaid(instanceID)
    if not instanceID then return false end
    if Listed(instanceID) then return true end
    JoinJournalRaids()
    return Listed(instanceID)
end

-------------------------------------------------------------------------------
--  Bosses, from the Encounter Journal
-------------------------------------------------------------------------------
local journalOf = {} -- map instance ID -> journal instance ID

-- The journal names no boss until Blizzard_EncounterJournal has loaded
-- (owner 2026-12-07: none showed before the journal was opened once). It is
-- loaded the first time a read needs it, out of combat.
local journalLoaded
local function EnsureJournal()
    if journalLoaded or not (C_AddOns and C_AddOns.LoadAddOn and C_AddOns.IsAddOnLoaded) then return end
    if C_AddOns.IsAddOnLoaded("Blizzard_EncounterJournal") then journalLoaded = true return end
    if InCombatLockdown() then return end
    journalLoaded = true
    pcall(C_AddOns.LoadAddOn, "Blizzard_EncounterJournal")
end
local bossesOf = {}  -- map instance ID -> { { encounterID, name }, ... }

-- The journal instance of a map instance, newest tier first. The journal's
-- selected tier is shared with its window, so it is put back.
local function JournalInstance(instanceID)
    if journalOf[instanceID] then return journalOf[instanceID] end
    if not (EJ_GetNumTiers and EJ_SelectTier and EJ_GetCurrentTier and EJ_GetInstanceByIndex and EJ_GetInstanceInfo) then
        return nil
    end
    local saved = EJ_GetCurrentTier()
    local found
    for tier = EJ_GetNumTiers(), 1, -1 do
        EJ_SelectTier(tier)
        local i = 1
        while not found do
            local journalID = EJ_GetInstanceByIndex(i, true)
            if not journalID then break end
            if select(10, EJ_GetInstanceInfo(journalID)) == instanceID then found = journalID end
            i = i + 1
        end
        if found then break end
    end
    if saved and saved ~= EJ_GetCurrentTier() then EJ_SelectTier(saved) end
    journalOf[instanceID] = found
    return found
end

-- A season raid's bosses in journal order, { encounterID, name } with the
-- DungeonEncounterID ENCOUNTER_END reports; empty while the journal cannot
-- answer (kept only once it has).
function RB.Bosses(instanceID)
    if not instanceID then return NO_ENTRIES end
    if bossesOf[instanceID] then return bossesOf[instanceID] end
    EnsureJournal()
    local journalID = JournalInstance(instanceID)
    if not (journalID and EJ_GetEncounterInfoByIndex) then return NO_ENTRIES end
    local function Read()
        local list, i = {}, 1
        while true do
            local name, _, _, _, _, _, encounterID = EJ_GetEncounterInfoByIndex(i, journalID)
            if not name then break end
            if encounterID then list[#list + 1] = { encounterID = encounterID, name = name } end
            i = i + 1
        end
        return list
    end
    local list = Read()
    -- Still nothing: the journal answers for the instance it has selected.
    if #list == 0 and EJ_SelectInstance and not InCombatLockdown() then
        pcall(EJ_SelectInstance, journalID)
        list = Read()
    end
    if #list == 0 then return NO_ENTRIES end
    bossesOf[instanceID] = list
    return list
end

function RB.BossName(instanceID, encounterID)
    for _, b in ipairs(RB.Bosses(instanceID)) do
        if b.encounterID == encounterID then return b.name end
    end
end

-------------------------------------------------------------------------------
--  Kills
-------------------------------------------------------------------------------
local sessionKills = {} -- map instance ID -> { [encounterID] = true }

function RB.NoteKill(instanceID, encounterID)
    if not (instanceID and encounterID) then return end
    local kills = sessionKills[instanceID]
    if not kills then
        kills = {}
        sessionKills[instanceID] = kills
    end
    kills[encounterID] = true
end

-- Leaving the instance ends its session's kills (the lock keeps the rest).
function RB.ResetSession() wipe(sessionKills) end

-- Marks a lock entry (name, or its place in the list when the names of the
-- lock and the journal differ) on the bosses: into = { [encounterID] = true }.
local function MarkByLock(bosses, byName, index, total, name, into)
    local enc = name and byName[name]
    if not enc and total == #bosses and bosses[index] then enc = bosses[index].encounterID end
    if enc then into[enc] = true end
    return enc
end

-- The bosses dead in this run (a set by encounterID) and, in Raid Finder,
-- the bosses of the wing you are in (else nil: every boss is in the run).
function RB.Killed(instanceID, difficultyID)
    local killed, inRun = {}, nil
    for enc in pairs(sessionKills[instanceID] or NO_ENTRIES) do killed[enc] = true end
    local bosses = RB.Bosses(instanceID)
    if #bosses == 0 then return killed, nil end
    local byName = {}
    for _, b in ipairs(bosses) do byName[b.name] = b.encounterID end

    -- Inside: the instance lock lists this run's bosses.
    if select(8, GetInstanceInfo()) == instanceID and GetInstanceLockTimeRemaining and GetInstanceLockTimeRemainingEncounter then
        local _, _, total = GetInstanceLockTimeRemaining()
        if total and total > 0 then
            local wing = (difficultyID == RAID_FINDER) and {} or nil
            for i = 1, total do
                local name, _, isKilled = GetInstanceLockTimeRemainingEncounter(i)
                local enc = MarkByLock(bosses, byName, i, total, name, isKilled and killed or {})
                if enc and wing then wing[enc] = true end
            end
            -- A wing none of whose names matched hides nothing.
            if wing and next(wing) then inRun = wing end
        end
    end

    -- Mythic: the saved lockout, also before the lock reads.
    if difficultyID == RAID_MYTHIC and GetNumSavedInstances and GetSavedInstanceInfo and GetSavedInstanceEncounterInfo then
        for index = 1, GetNumSavedInstances() do
            local _, _, reset, savedDiff, locked, _, _, _, _, _, numEncounters, _, _, savedID = GetSavedInstanceInfo(index)
            -- An expired lockout (still listed, to extend) is last week's kills.
            if savedID == instanceID and savedDiff == difficultyID and locked and (reset or 0) > 0 then
                for j = 1, numEncounters or 0 do
                    local name, _, isKilled = GetSavedInstanceEncounterInfo(index, j)
                    if isKilled then MarkByLock(bosses, byName, j, numEncounters, name, killed) end
                end
            end
        end
    end
    return killed, inRun
end

-------------------------------------------------------------------------------
--  The picker
-------------------------------------------------------------------------------
local PICKER_W, PAD, GAP = 360, 16, 8
local picker, pickerOpts, pickerRows = nil, nil, {}

local function Font(parent, size, r, g, b, a)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(EllesmereUI.EXPRESSWAY, size, "")
    fs:SetTextColor(r, g, b, a or 1)
    fs:SetWordWrap(true)
    return fs
end

-- Hides the picker; why = "user" (Not now, Escape), "combat" or nil (closed
-- by the engine: no callback).
local function Close(why)
    if not picker or not picker:IsShown() then return end
    local opts = pickerOpts
    pickerOpts = nil
    picker:Hide()
    if why and opts and opts.onDismiss then opts.onDismiss(why) end
end

local function Row(i)
    local row = pickerRows[i]
    if row then return row end
    row = CreateFrame("Button", nil, picker)
    row:SetWidth(PICKER_W - PAD * 2)
    row._bg = row:CreateTexture(nil, "BACKGROUND")
    row._bg:SetAllPoints()
    row._bg:SetColorTexture(0, 0, 0, 0.5)
    row._brd = EllesmereUI.MakeRoundedBorder(row, 1, 1, 1, 0.25, row._bg)
    row._label = Font(row, 13, 1, 1, 1)
    row._label:SetPoint("TOPLEFT", 10, -8)
    row._label:SetPoint("TOPRIGHT", -10, -8)
    row._label:SetJustifyH("LEFT")
    row._detail = Font(row, 11, 0.75, 0.75, 0.75)
    row._detail:SetPoint("TOPLEFT", row._label, "BOTTOMLEFT", 0, -4)
    row._detail:SetPoint("TOPRIGHT", row._label, "BOTTOMRIGHT", 0, -4)
    row._detail:SetJustifyH("LEFT")
    row._detail:SetSpacing(2)
    row:SetScript("OnEnter", function(self)
        local r, g, b = EllesmereUI.GetAccentColor()
        self._brd:SetColor(r, g, b, 1)
    end)
    row:SetScript("OnLeave", function(self) self._brd:SetColor(1, 1, 1, 0.25) end)
    row:SetScript("OnClick", function(self)
        local opts, index = pickerOpts, self._index
        Close(nil)
        if opts and opts.onPick then opts.onPick(index) end
    end)
    pickerRows[i] = row
    return row
end

local function EnsurePicker()
    if picker then return picker end
    picker = CreateFrame("Frame", "EUILoadoutRaidPicker", UIParent)
    picker:SetFrameStrata("DIALOG")
    picker:SetWidth(PICKER_W)
    picker:SetPoint("CENTER", UIParent, "CENTER", 0, 180)
    picker:EnableMouse(true)
    picker:SetClampedToScreen(true)
    picker:Hide()
    local bg = picker:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.077, 0.068, 0.058, 0.96)
    EllesmereUI.MakeRoundedBorder(picker, 1, 1, 1, 0.15, bg)

    picker._title = Font(picker, 16, 1, 1, 1)
    picker._title:SetPoint("TOP", 0, -PAD)
    picker._sub = Font(picker, 12, 0.75, 0.75, 0.75)
    picker._sub:SetPoint("TOP", picker._title, "BOTTOM", 0, -6)
    picker._sub:SetWidth(PICKER_W - PAD * 2)

    picker._later = EllesmereUI.MakePopupButton(picker, "BOTTOM", picker, "BOTTOM", 0, 13,
        1, 1, 1, 0.7,  1, 1, 1, 0.9,  1, 1, 1, 0.5,  1, 1, 1, 0.6)
    picker._later._lbl:SetText(EllesmereUI.L("Not now"))
    picker._later:SetScript("OnClick", function() Close("user") end)

    -- Escape closes it as Not now (Close empties pickerOpts first, so only a
    -- hide from outside dismisses here); combat closes it without holding.
    picker:SetScript("OnHide", function(self)
        -- Hiding UIParent (Alt+Z, a cinematic) hides it too but closes nothing.
        if self:IsShown() then return end
        local opts = pickerOpts
        pickerOpts = nil
        if opts and opts.onDismiss then opts.onDismiss("user") end
    end)
    EllesmereUI.RegisterEscapeClose(picker)
    picker:RegisterEvent("PLAYER_REGEN_DISABLED")
    picker:SetScript("OnEvent", function() Close("combat") end)
    return picker
end

-- opts = { title, subtitle, choices = { { label, detail, current }, ... },
-- onPick(index), onDismiss(why) } (why: "user" or "combat"). A newer call
-- replaces an open picker without a callback.
function RB.ShowPicker(opts)
    Close(nil)
    if InCombatLockdown() then return false end
    local f = EnsurePicker()
    f._title:SetText(opts.title or "")
    f._sub:SetText(opts.subtitle or "")
    local y = PAD + f._title:GetStringHeight() + 6 + f._sub:GetStringHeight() + 14
    for i, c in ipairs(opts.choices) do
        local row = Row(i)
        row._index = i
        local label = c.label or "?"
        if c.current then label = label .. "  |cff999999(" .. EllesmereUI.L("current") .. ")|r" end
        row._label:SetText(label)
        row._detail:SetText(c.detail or "")
        local h = 8 + row._label:GetStringHeight() + 4 + row._detail:GetStringHeight() + 8
        row:SetHeight(h)
        row:ClearAllPoints()
        row:SetPoint("TOP", f, "TOP", 0, -y)
        row:Show()
        y = y + h + GAP
    end
    for i = #opts.choices + 1, #pickerRows do pickerRows[i]:Hide() end
    f:SetHeight(y + 6 + 27 + 13)
    pickerOpts = opts
    f:Show()
    return true
end

-- Closes an open picker without a callback.
function RB.ClosePicker() Close(nil) end

