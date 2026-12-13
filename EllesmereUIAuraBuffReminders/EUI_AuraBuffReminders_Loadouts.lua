if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_Loadouts.lua  --  Loadout Manager
--  Equips an Equipment Manager gear set and loads a talent loadout as you
--  enter an activity. A loadout is a gear set, a talent loadout or both, and
--  the activities it applies to; each activity holds one loadout per spec.
--  Engine only: its tab on the AuraBuff Reminders page
--  (EUI_AuraBuffReminders_Loadouts_Options.lua) drives it through
--  ns.Loadouts. It runs on its own switch and shares nothing with the
--  reminders but the addon (it was a module of its own until 2026-11-17).
-------------------------------------------------------------------------------

local _, ns = ...
-- The addon whose page holds the tab, and the tab.
local ADDON_NAME = "EllesmereUIAuraBuffReminders"
local PAGE_NAME = "Loadout Manager"
local API = {}
ns.Loadouts = API
-- Decisions kept free of the game's API (EUI_AuraBuffReminders_LoadoutRules.lua).
local Rules = ns.LoadoutRules
-- Saved loadouts and places (EUI_AuraBuffReminders_SavedLoadouts.lua); the tab reaches it as LM.Saved.
API.Saved = ns.SavedLoadouts

-- Both frames are born here, and both stay inert while the Loadout Manager is
-- off: the event frame registers events only for live automation, a pending
-- swap or the open tab, and the combat queue only while it holds a swap.
local CombatQueue = EllesmereUI.NewCombatQueue(CreateFrame("Frame"))
local eventFrame = CreateFrame("Frame")
-- WoW Forever runs the talent channel on its dual spec (see "WoW Forever: dual spec").
local IS_FOREVER = EllesmereUI.IS_FOREVER and true or false

-- Chat colors follow the live EllesmereUI accent.
local function AC() return EllesmereUI.HexColor(EllesmereUI.GetAccentColor()) end
local ERR = EllesmereUI.COLOR_CODES.BAD
local function Hi(text) return AC() .. tostring(text) .. "|r" end
local function Bad(text) return ERR .. tostring(text) .. "|r" end
local NO_ENTRIES = {} -- read-only stand-in for a missing table in a loop

-- The GENERAL section's settings are account-wide (owner 2026-11-17), in
-- EllesmereUIDB.loadoutManager: read through Gen, written through SetGen.
local GENERAL_DEFAULTS = {
    -- Off until the user opts in; switching it on is what registers events.
    enabled = false,
    gearEnabled = true,
    talentEnabled = true,
    announce = true,
    queueInCombat = true,
    specSwap = true,     -- re-run swaps when your specialization changes inside an instance
    specWarning = true,  -- the DON'T MOVE panel while a talent loadout loads
    askBeforeSwap = false, -- a Yes / No prompt before every automatic swap (the Auto-Swap dropdown)
    gearFollowsTalents = false, -- a talent loadout becoming active equips its linked gear set (retail)
    runesFollowTalents = false, -- ...and puts its saved Omnium Folio runes back (retail)
}

-- The Auto-Swap dropdown is a view over three of them: { gearEnabled,
-- talentEnabled, askBeforeSwap }. Ask Before Swap swaps both, after a Yes.
local SWAP_MODES = {
    ask    = { true, true, true },
    gear   = { true, false, false },
    talent = { false, true, false },
    both   = { true, true, false },
}

-- The activities a loadout applies to (owner 2026-11-17). Every place is one
-- activity at most (ActivityFor); a place that is none swaps nothing.
-- Retail: each of the season's Mythic+ dungeons on Mythic and in keys
-- ("d:<instanceID>"), this season's raids on every difficulty ("raid"; each
-- of their bosses is "rb:<instanceID>:<encounterID>", owner 2026-12-03), every
-- other raid, each arena ("a:<instanceID>") and battleground ("b:<instanceID>") of
-- the Talent Reminders zone list, Timewalking, Delves and the open world. A
-- Normal or Heroic run of a season dungeon, the other dungeons and the
-- scenarios are none. WoW Forever: dungeons, raids, battlegrounds, the open
-- world and Riding (gear only: worn while mounted in the open world).
-- Labels are the tab's English text; L() translates them.
local ACTIVITY_LABELS = {
    raidold = "Old Raids",
    tw = "Timewalking", delve = "Delves", pvp = "Battlegrounds",
    world = "Open World", dungeon = "Dungeons", riding = "Riding",
    -- Retail: the season's raids; WoW Forever: every raid.
    raid = IS_FOREVER and "Raids" or "All Raids",
    -- Retail category defaults (owner 2026-12-07).
    ["def:d"] = "Mythic+ Dungeons Default", ["def:a"] = "Arenas Default",
    ["def:b"] = "Battlegrounds Default",
}
-- WoW Forever's activities in the tab's order (retail's tab lists its own
-- groups: the season's dungeons, the raids, the arenas and battlegrounds, then
-- the rest).
local ACTIVITY_ORDER = { "dungeon", "raid", "pvp", "world", "riding" }

local UpdateRequestEvents -- forward: the event gating near the end
local TryEquipSet, TryLoadTalentLoadout, VerifyEquippedSet, CheckTalentCompletion
local RetryRequest, FinishRequest, CancelRequests, RequestIsCurrent
local HideSpecChangeWarning

-- One request per channel. Deferred event work keeps the request identity,
-- so an older operation cannot apply after another selection, reset, or
-- context.
local requests = {}
local REQUEST_KINDS = { "gear", "talent" }
local lastTalentRequest
local MAX_SWAP_RETRIES = 10
local autoCheckSerial = 0
-- The place (an instance on a difficulty, or the open world) and the spec
-- automation last saw: a new place is an entry, a new spec a spec change.
local lastPlaceKey, lastSpecID
-- Gear Follows Talents (retail): the saved talent loadout last seen active
-- per spec ({ [specID] = configID }) and the spec at that sighting; the
-- place where the player last picked a loadout of their own (a place check
-- there asks before undoing it). Forward: defined by the swap logic.
local lastActiveBySpec, settleSpecID, playerPickedPlace = {}, nil, nil
-- The talent load this module started last ({ specID, configID, placeGear,
-- placeRunes }),
-- so a load that lands after its request ended still reads as ours.
local managerLoad
local OnLoadoutActive, NoteActiveLoadout, QueueLoadoutSettle
-- Per-boss raid loadouts (retail, owner 2026-12-03): the season raids' bosses,
-- kills and picker (EUI_AuraBuffReminders_RaidBosses.lua); the loadout the raid
-- stands for after a pick ({ instanceID, lo }) and Not now, both held until
-- the next kill, a new place, a spec change or an edit.
local RB = ns.RaidBosses
local raidPick, raidDismissed
-- The open Ask Before Swap prompt's handle (ShowConfirmPopup), if any.
local swapPrompt
local function CloseSwapPrompt()
    if not swapPrompt then return end
    local handle = swapPrompt
    swapPrompt = nil
    EllesmereUI:CloseConfirmPopup(handle)
end
-- True while the tab is on screen (API.SetPageShown).
local pageShown = false

-- The loadouts are this character's own, in the character roster's
-- "loadouts" field (EllesmereUI.CharData; never exported): { [bucket] = {
-- { gear = set name, talent = stored loadout, acts = { [activity] = true } },
-- ... } }. A bucket is a retail spec ID, or on WoW Forever a spec group
-- (-1, -2), with bucket 0 shared by both groups. Reading never creates the
-- field.
local function Store(create) return EllesmereUI.CharData("loadouts", create) end

-- The account-wide GENERAL settings. Reading never creates the table; a
-- setting never changed reads its default.
local function Gen(key)
    local g = EllesmereUIDB and EllesmereUIDB.loadoutManager
    local v = g and g[key]
    if v == nil then return GENERAL_DEFAULTS[key] end
    return v
end
local function SetGen(key, value)
    local g = EllesmereUIDB.loadoutManager
    if type(g) ~= "table" then
        g = {}
        EllesmereUIDB.loadoutManager = g
    end
    g[key] = value
end

-- Automation can act: the Loadout Manager is on with at least one Auto-Swap channel.
local function AutomationLive()
    return (Gen("enabled") and (Gen("gearEnabled") or Gen("talentEnabled"))) and true or false
end

-- EllesmereUI's taint-safe print (it drops lines in raid and PvP combat and
-- during a running key). The Chat Messages setting decides what prints:
-- Announce is a swap's progress ("info"), Print a problem ("warning").
local function ChatLevel() return Rules.ChatLevel(Gen("chatLevel"), Gen("announce")) end
-- EllesmereUI's chat tag first (owner 2026-12-07), then the module's name.
local function Say(msg) EllesmereUI.Print("|cff0cd29fEllesmereUI|r", AC() .. EllesmereUI.L("Loadout Manager") .. ":|r", msg) end
local function Print(msg)
    if Rules.ChatAllowed(ChatLevel(), "warning") then Say(msg) end
end

local function Announce(msg)
    if Rules.ChatAllowed(ChatLevel(), "info") then Say(msg) end
end

-- Coalesce a burst of events into one refresh of the tab, and only while it
-- is on screen.
local refreshScheduled = false
local function FlushRefresh()
    refreshScheduled = false
    -- A value refresh repaints the page's live widgets; a forced rebuild
    -- would orphan any menu open on it.
    if API.OnStateChanged then API.OnStateChanged() end
end
local function RequestRefresh()
    if refreshScheduled or not pageShown then return end
    refreshScheduled = true
    C_Timer.After(0, FlushRefresh)
end

-- -----------------------------------------------------------------------------
-- WoW Forever: dual spec
-- Forever has one specialization per class and no saved loadouts. Its dual
-- spec is two spec groups (the talent window's Primary and Secondary tabs),
-- switched with a cast by C_SpecializationInfo.SetActiveSpecGroup. There the
-- talent channel picks a spec group: each unlocked group is listed as a
-- "loadout" whose configID is the negative group index (stable, never a real
-- config), named after its tab and the tree holding the most points.
-- Each spec group keeps a bucket of its own (-1, -2) and both read the shared
-- bucket 0 (Specializations and buckets, below); a loadout's talents are a
-- spec group. The negative active group still stands for the spec where a
-- place's context is compared, so a group switch re-runs the swaps like a
-- spec change does on retail.
-- -----------------------------------------------------------------------------


local function SpecGroupCount()
    local ok, n = pcall(GetNumSpecGroups)
    return (ok and type(n) == "number" and n > 0) and n or 1
end

local function ActiveSpecGroup()
    local ok, group = pcall(C_SpecializationInfo.GetActiveSpecGroup)
    if ok and type(group) == "number" then return group end
end

-- The tree with the most points in a group's build ("Holy"), or nil, from the
-- shared WoW Forever reader.
local function SpecGroupTopTree(group)
    local build = EllesmereUI.ForeverSpecGroupTalents(group)
    return build and build.lead and build.trees[build.lead].name or nil
end

local function SpecGroupName(group)
    local tab = group == 1 and (DUAL_SPEC_PRIMARY or EllesmereUI.L("Primary")) or (DUAL_SPEC_SECONDARY or EllesmereUI.L("Secondary"))
    local tree = SpecGroupTopTree(group)
    return tree and (tab .. " (" .. tree .. ")") or tab
end

local function SpecGroupOf(loadout)
    local id = loadout and tonumber(loadout.configID)
    if id and id < 0 then return -id end
end

-- The spec info call reports 0, not nil, for a slot with no specialization.
-- WoW Forever: the group switch the module last started ({ group, confirmed }),
-- until it lands or you change places. Its landing ends its own request (the
-- spec is part of a request's context), so the landing is matched here.
local ownSwitch = nil
-- Retail: Switch.pending, the spec change the tab's Switch started to reach a talent loadout
-- of another spec ({ specID, configID, fromSpecID, castGUID, placeGear,
-- placeRunes }), until that
-- spec lands, another spec lands, its cast fails, combat starts before its
-- cast does, or the place changes (owner 2026-12-07).
local Switch = { pending = nil }
-- /elm trace: a chat line per step of a Switch (owner 2026-12-07, to find
-- where a spec change's talent load stops). request: a talent request (only a
-- Switch pick's lines show) or true. /elm trace copy: the last of them, and
-- the game events heard between them, in a window to copy (this session's).
Switch.tracing = false
Switch.traceLog, Switch.TRACE_LINES = {}, 500
function Switch.Trace(request, msg)
    if not Switch.tracing then return end
    if type(request) == "table" and not request.manual then return end
    print("|cff0cd29fELM trace|r " .. tostring(msg))
    Rules.TraceAdd(Switch.traceLog, GetTime(), msg, Switch.TRACE_LINES)
end
-- A game event, to the copy only: chat would drown in them.
function Switch.TraceEvent(event, ...)
    local parts = { "    " .. event }
    for i = 1, math.min(select("#", ...), 4) do
        local v = select(i, ...)
        if issecretvalue(v) then v = "(secret)" elseif type(v) == "table" then v = "(table)" end
        parts[#parts + 1] = tostring(v)
    end
    Rules.TraceAdd(Switch.traceLog, GetTime(), table.concat(parts, "  "), Switch.TRACE_LINES)
end
function Switch.CopyTrace()
    if InCombatLockdown() then
        EllesmereUI.PrintError(EllesmereUI.L("Cannot open this during combat."))
        return
    end
    local text = Rules.TraceText(Switch.traceLog)
    if not text then
        EllesmereUI.PrintError(EllesmereUI.L("Nothing traced yet. Type /elm trace, switch loadouts, then /elm trace copy."))
        return
    end
    local version, build = GetBuildInfo()
    local addon = C_AddOns.GetAddOnMetadata("EllesmereUI", "Version")
    EllesmereUI:ShowCopyPopup(EllesmereUI.L("Loadout Manager Trace"), EllesmereUI.L("Press Ctrl+C to copy"),
        ("Loadout Manager trace, EllesmereUI %s, WoW %s (%s)\n%s"):format(tostring(addon), tostring(version),
            tostring(build), text), { keep = "loadoutTrace" })
end
local function GetCurrentSpecID()
    if IS_FOREVER then
        local group = ActiveSpecGroup()
        return group and -group or nil
    end
    local index = C_SpecializationInfo.GetSpecialization()
    if not index then return nil end
    local specID = C_SpecializationInfo.GetSpecializationInfo(index)
    if specID and specID ~= 0 then return specID end
    return nil
end


-- -----------------------------------------------------------------------------
-- Specializations and buckets
-- A loadout belongs to the spec it was added on: its bucket is the spec ID on
-- retail (nil before the character has a spec). On WoW Forever it is the spec
-- group of its talents, or with gear alone the group it was added on. Bucket
-- 0 there is shared: it holds Riding and the loadouts saved before spec
-- groups had their own (9.8.9), and applies in either group wherever that
-- group holds nothing of its own.
-- -----------------------------------------------------------------------------

local SHARED_BUCKET = 0
local RIDING_ONLY = { riding = true }
local function BucketKey() return GetCurrentSpecID() end
-- WoW Forever: the bucket of a stored talent pick (its spec group), or nil.
local function TalentBucket(talent)
    local id = IS_FOREVER and type(talent) == "table" and tonumber(talent.configID)
    return (id and id < 0) and id or nil
end

-- A bucket's loadouts, read only (an empty stand-in for none).
local function BucketList(key)
    local store = key ~= nil and Store(false)
    local list = store and store[key]
    return type(list) == "table" and list or NO_ENTRIES
end

-- The spec list is fixed for the session: cache the first non-empty result
-- (it is empty until spec info loads).
local specListCache = nil
local function GetSpecList()
    if IS_FOREVER then
        -- Live: the second group unlocks mid-session and the names follow the build.
        local list = {}
        for group = 1, SpecGroupCount() do list[group] = { id = -group, name = SpecGroupName(group) } end
        return list
    end
    if specListCache then return specListCache end
    local list = {}
    local _, _, classID = UnitClass("player")
    for i = 1, C_SpecializationInfo.GetNumSpecializationsForClassID(classID) or 0 do
        local id, name, _, icon = C_SpecializationInfo.GetSpecializationInfo(i)
        if id and id ~= 0 then list[#list + 1] = { id = id, name = name, icon = icon } end
    end
    if #list > 0 then specListCache = list end
    return list
end

local function SpecName(specID)
    if not specID then return nil end
    local list = GetSpecList()
    for i = 1, #list do
        if list[i].id == specID then return list[i].name end
    end
    return EllesmereUI.Lf("Spec %s", tostring(specID))
end

-- The switching panel: shown while a talent loadout loads ("talents") and
-- while the tab's Switch changes spec ("spec"). An EllesmereUI popup's look
-- (owner 2026-12-07): the popup body and rounded border, a white title, the
-- accent's "don't move" line and a bar that fills with the cast. f.kind is
-- what it shows for, so one kind's end never hides the other's.
local warningFrame = nil
HideSpecChangeWarning = function(kind)
    local f = warningFrame
    if f and (kind == nil or f.kind == kind) then f:Hide() end
end

local function ShowSpecChangeWarning(kind, detail)
    if not Gen("specWarning") then return end
    kind = kind or "talents"
    local f = warningFrame
    if not f then
        local W, H = 380, 96
        f = CreateFrame("Frame", nil, UIParent)
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        f:SetSize(W, H)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 170)
        f:EnableMouse(false)
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.077, 0.068, 0.058, 0.96)
        local bc = EllesmereUI.BORDER_COLOR or { r = 1, g = 1, b = 1 }
        EllesmereUI.MakeRoundedBorder(f, bc.r, bc.g, bc.b, 0.15, bg)

        f.title = f:CreateFontString(nil, "OVERLAY")
        f.title:SetPoint("TOP", f, "TOP", 0, -18)
        f.title:SetWidth(W - 40)
        f.title:SetWordWrap(false)
        f.detail = f:CreateFontString(nil, "OVERLAY")
        f.detail:SetPoint("TOP", f.title, "BOTTOM", 0, -6)
        f.detail:SetWidth(W - 40)
        f.detail:SetWordWrap(false)
        f.subtitle = f:CreateFontString(nil, "OVERLAY")
        f.subtitle:SetPoint("BOTTOM", f, "BOTTOM", 0, 20)
        f.subtitle:SetWidth(W - 40)
        f.subtitle:SetWordWrap(false)

        -- The cast's progress: a thin track along the bottom edge.
        local track = f:CreateTexture(nil, "ARTWORK")
        track:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 10)
        track:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 10)
        track:SetHeight(3)
        track:SetColorTexture(1, 1, 1, 0.08)
        local fill = f:CreateTexture(nil, "OVERLAY")
        fill:SetPoint("TOPLEFT", track, "TOPLEFT", 0, 0)
        fill:SetPoint("BOTTOMLEFT", track, "BOTTOMLEFT", 0, 0)
        fill:SetWidth(0.01)
        f.track, f.fill = track, fill
        f:SetScript("OnUpdate", function(self)
            local ok, _, _, _, startMS, endMS = pcall(UnitCastingInfo, "player")
            local frac = 0
            if ok and type(startMS) == "number" and type(endMS) == "number" and not issecretvalue(startMS)
                and not issecretvalue(endMS) and endMS > startMS then
                frac = math.min(1, math.max(0, (GetTime() * 1000 - startMS) / (endMS - startMS)))
            end
            self.fill:SetWidth(math.max(0.01, (self.track:GetWidth() or 0) * frac))
        end)

        f:Hide()
        warningFrame = f
    end

    -- Font and accent are read per show, so a change since the last one lands.
    f.kind = kind
    EllesmereUI.ApplyModuleFont(f.title, nil, 18)
    EllesmereUI.ApplyModuleFont(f.detail, nil, 13)
    EllesmereUI.ApplyModuleFont(f.subtitle, nil, 12)
    local ar, ag, ab = EllesmereUI.GetAccentColor()
    local dim = EllesmereUI.TEXT_DIM or { r = 0.6, g = 0.6, b = 0.6, a = 1 }
    f.title:SetTextColor(1, 1, 1, 1)
    f.detail:SetTextColor(dim.r, dim.g, dim.b, dim.a or 1)
    f.subtitle:SetTextColor(ar, ag, ab, 1)
    f.fill:SetColorTexture(ar, ag, ab, 0.95)
    f.title:SetText(EllesmereUI.L(kind == "spec" and "Changing Specialization" or "Changing Talents"))
    f.detail:SetText(detail or "")
    f.subtitle:SetText(EllesmereUI.L("Don't move until it finishes."))
    f:Show()
end

-- A started key reports Mythic Keystone (8), but entries are at Mythic (23)
-- and swaps are locked mid-run. Read 8 as 23: a slot saved mid-run applies on
-- the next entry, and starting the key is not a change of context.
local function AssignmentDifficulty(difficultyID)
    if difficultyID == 8 then return 23 end
    return difficultyID
end

local function InstanceName(instanceID)
    local name = instanceID and GetRealZoneText(instanceID)
    if name and name ~= "" then return name end
    return EllesmereUI.Lf("Instance %s", tostring(instanceID))
end

-- An activity as the tab and the chat lines name it: a dungeon, arena or
-- battleground by its name (the game's, translated), the others by their label.
local function ActivityLabel(key)
    local id = type(key) == "string" and key:match("^[dab]:(%d+)$")
    if id then return InstanceName(tonumber(id)) end
    local raidID, encounterID = Rules.ParseBossAct(key)
    if raidID then
        return (not IS_FOREVER and RB.BossName(raidID, encounterID)) or EllesmereUI.Lf("Boss %d", encounterID)
    end
    return EllesmereUI.L(ACTIVITY_LABELS[key] or tostring(key))
end

-- Fills ctx with where you are. GetCurrentInstanceContext reuses one table:
-- callers consume the result at once and never keep it.
local function ReadContext(ctx)
    local inInstance, instanceType = IsInInstance()
    local name, instanceType2, difficultyID, _, _, _, _, instanceID = GetInstanceInfo()
    ctx.inInstance = inInstance
    ctx.instanceType = instanceType2 or instanceType or "none"
    ctx.name = name or EllesmereUI.L("Unknown")
    ctx.difficultyID = difficultyID
    ctx.instanceID = instanceID
    -- Retail: the game's own word that a delve runs here (its data can
    -- arrive after you zone in: WALK_IN_DATA_UPDATE looks again).
    local okDelve, inDelve = false, false
    if not IS_FOREVER and inInstance and C_PartyInfo and C_PartyInfo.IsDelveInProgress then
        okDelve, inDelve = pcall(C_PartyInfo.IsDelveInProgress)
    end
    ctx.delve = (okDelve and inDelve == true) or false
    return ctx
end

local contextCache = {}
local function GetCurrentInstanceContext() return ReadContext(contextCache) end

-- "world", or instance type, ID and assignment difficulty (nil inside an
-- instance that reports no ID).
local function BuildPlaceKey(ctx)
    if not ctx.inInstance then return "world" end
    if not ctx.instanceID then return nil end
    -- A delve that starts after you zone in is a new place: it gets its check.
    return tostring(ctx.instanceType or "none") .. ":" .. tostring(ctx.instanceID) .. ":" ..
        tostring(AssignmentDifficulty(ctx.difficultyID) or 0) .. (ctx.delve and ":delve" or "")
end

-- A request's context: the place plus the spec. Either changing ends it.
local function BuildAutoInstanceKey(ctx)
    local place = BuildPlaceKey(ctx)
    if not place then return nil end
    return place .. ":" .. tostring(GetCurrentSpecID() or 0)
end

local function NoteCurrentPlace()
    lastPlaceKey = BuildPlaceKey(GetCurrentInstanceContext())
    lastSpecID = GetCurrentSpecID()
end

-- -----------------------------------------------------------------------------
-- Gear sets
-- -----------------------------------------------------------------------------

local function GetEquipmentSetIDs()
    local ok, ids = pcall(C_EquipmentSet.GetEquipmentSetIDs)
    if ok and type(ids) == "table" then return ids end
end

-- A populated catalog can prove that a name is missing. An empty catalog is
-- not evidence of readiness; pending lookups wait for equipment/bag events.
local function EquipmentCacheReady(allowEmpty)
    local ids = GetEquipmentSetIDs()
    if not ids then return false end
    if #ids == 0 then return allowEmpty == true end
    -- IDs present but names not yet populated is also "warming up"
    local name = C_EquipmentSet.GetEquipmentSetInfo(ids[1])
    return name ~= nil
end

local function GetEquipmentSetIDByName(setName)
    if not setName or setName == "" then return nil end

    local wanted = tostring(setName):lower()
    for _, setID in ipairs(GetEquipmentSetIDs() or NO_ENTRIES) do
        local name = C_EquipmentSet.GetEquipmentSetInfo(setID)
        if name and name:lower() == wanted then
            return setID, name
        end
    end
    return nil
end

-- setID, name, isEquipped, numItems, numEquipped, numLost for a set name.
local function GetSetInfoByName(setName)
    local setID, canonicalName = GetEquipmentSetIDByName(setName)
    if not setID then return nil end
    local _, _, _, isEquipped, numItems, numEquipped, _, numLost = C_EquipmentSet.GetEquipmentSetInfo(setID)
    return setID, canonicalName, isEquipped, numItems, numEquipped, numLost
end

local function ByNameAsc(a, b) return a.name < b.name end
local function ByNameLowerAsc(a, b) return tostring(a.name):lower() < tostring(b.name):lower() end

-- Read live: only the settings page lists sets, and only while it is open.
local function ListEquipmentSetsDetailed()
    local sets = {}
    for _, setID in ipairs(GetEquipmentSetIDs() or NO_ENTRIES) do
        local name, icon = C_EquipmentSet.GetEquipmentSetInfo(setID)
        if name then table.insert(sets, { name = name, icon = icon }) end
    end
    table.sort(sets, ByNameAsc)
    return sets
end

local function SetExists(setName)
    return GetEquipmentSetIDByName(setName) ~= nil
end

local function RestrictionActive(kind)
    local restriction = Enum.AddOnRestrictionType[kind]
    return restriction ~= nil and C_RestrictedActions.IsAddOnRestrictionActive(restriction)
end

-- A running key locks gear and talents for the whole run: nothing at all
-- happens then, and nothing is said.
local function KeystoneRunning()
    local ok, active = pcall(C_ChallengeMode.IsChallengeModeActive)
    return (ok and active == true) or RestrictionActive("ChallengeMode")
end

-- SwitchToLoadoutByName is restricted, so a talent load waits out these
-- add-on restrictions. Map is not one of them: raids, dungeons and arenas
-- keep it up and the load works there. Combat is last because it only lags
-- the end of lockdown.
local SWAP_RESTRICTIONS = { "PvPMatch", "Encounter", "Combat" }

local function RestrictionText(kind)
    if kind == "Encounter" then return EllesmereUI.L("Talent changes are blocked during this encounter.") end
    if kind == "PvPMatch" then return EllesmereUI.L("Talent changes are blocked while a PvP match clears.") end
    return EllesmereUI.L("Talent changes are blocked right after combat.")
end

-- An arena or battleground keeps the PvP match restriction up in the
-- preparation area too, where the load works; once the match is under way
-- talents stay locked until it is over.
local function PvPMatchBlock()
    local instanceType = GetCurrentInstanceContext().instanceType
    if instanceType ~= "arena" and instanceType ~= "pvp" then return "PvPMatch" end
    if C_PvP.GetActiveMatchState() >= Enum.PvPMatchState.Engaged then return "match" end
end

-- The first reason a talent load cannot start now. Cheap checks only: the
-- talent tree is never read while one of them holds.
local function TalentLoadBlocker()
    if KeystoneRunning() then return "keystone" end
    if InCombatLockdown() then return "combat" end
    if UnitIsDeadOrGhost("player") then return "dead" end
    for i = 1, #SWAP_RESTRICTIONS do
        local kind = SWAP_RESTRICTIONS[i]
        if RestrictionActive(kind) then
            local block = kind
            if kind == "PvPMatch" then block = PvPMatchBlock() end
            if block then return block end
        end
    end
    if IS_FOREVER then return nil end -- a spec group switch is not a trait edit
    local ok, canEdit = pcall(C_ClassTalents.CanEditTalents)
    if not ok or canEdit == false then return "edit" end
end

-- Request lifecycle shared by gear and talents: a request is tied to its
-- context and to its Auto-Swap channel staying on.
RequestIsCurrent = function(request)
    if not request or requests[request.kind] ~= request then return false end
    -- A Gear Follows Talents swap runs on its own switch, and a Switch pick
    -- (manual) is the player's own: both whatever Auto-Swap does.
    if not Rules.RequestChannelOn({ enabled = Gen("enabled"), manual = request.manual,
        follow = request.follow, followOn = Gen("gearFollowsTalents"),
        channelOn = Gen(request.kind == "gear" and "gearEnabled" or "talentEnabled") }) then
        Switch.Trace(request, "ended: Loadout Manager or its Auto-Swap channel is off")
        FinishRequest(request)
        return false
    end
    if request.contextKey ~= BuildAutoInstanceKey(GetCurrentInstanceContext()) then
        Switch.Trace(request, "ended: place or spec changed since the request began")
        FinishRequest(request)
        return false
    end
    return true
end

FinishRequest = function(request)
    if not request or requests[request.kind] ~= request then return end
    Switch.Trace(request, "request finished at " .. (tostring(debugstack and debugstack(2, 1, 0) or "?"):match("([%w_]+%.lua:%d+)") or "?"))
    requests[request.kind] = nil
    if request.kind == "talent" then HideSpecChangeWarning("talents") else Switch.GearDone() end
    UpdateRequestEvents()
end

CancelRequests = function()
    autoCheckSerial = autoCheckSerial + 1
    CloseSwapPrompt()
    if not IS_FOREVER then RB.ClosePicker() end
    for _, kind in ipairs(REQUEST_KINDS) do
        local request = requests[kind]
        if request then FinishRequest(request) end
    end
end

local function BeginRequest(kind, value, reason)
    FinishRequest(requests[kind])
    local request = {
        kind = kind, value = value, reason = reason,
        contextKey = BuildAutoInstanceKey(GetCurrentInstanceContext()),
        tries = 0,
    }
    requests[kind] = request
    UpdateRequestEvents()
    return request
end

-- One flush per frame serves every queued request, after the handlers of a
-- burst of native events have unwound. No elapsed duration decides whether
-- data is ready or a swap succeeded.
local flushQueued = false
local function FlushRequests()
    flushQueued = false
    for i = 1, #REQUEST_KINDS do
        local request = requests[REQUEST_KINDS[i]]
        if request and request.resumeQueued then
            local verify = request.resumeCheckOnly
            request.resumeQueued, request.resumeCheckOnly = nil, nil
            if RequestIsCurrent(request) then RetryRequest(request, verify) end
        end
    end
end

-- checkOnly re-checks a swap in progress without spending a try.
local function ScheduleRequest(request, checkOnly)
    if not request then return end
    if request.resumeQueued then
        if not checkOnly then request.resumeCheckOnly = false end
        return
    end
    if not RequestIsCurrent(request) then return end
    request.resumeQueued, request.resumeCheckOnly = true, checkOnly
    if not flushQueued then
        flushQueued = true
        C_Timer.After(0, FlushRequests)
    end
end

-- A gear swap ended, however it did: talents held for it load now, and a load
-- the game refused meanwhile tries again.
function Switch.GearDone()
    local request = requests.talent
    if request and (request.waitReason == "gear" or request.waitReason == "availability") then ScheduleRequest(request) end
end

-- Run once combat ends. The queue has no cancel, so each re-reads its
-- channel's live request and skips one that ended or stopped waiting on combat.
local RESUME_AFTER_COMBAT = {
    gear = function()
        local request = requests.gear
        if request and request.waitReason == "combat" then ScheduleRequest(request) end
    end,
    talent = function()
        local request = requests.talent
        if request and request.waitReason == "combat" then ScheduleRequest(request) end
    end,
}

-- The second sentence of a wait's chat line: when the swap runs.
local function WaitSuffix(request)
    local reason = request.waitReason
    if reason == "combat" then return EllesmereUI.L("Queued for after combat.") end
    if reason == "alive" then
        if request.kind == "gear" then return EllesmereUI.L("The gear swap waits until you are alive.") end
        return EllesmereUI.L("The talent swap waits until you are alive.")
    end
    if reason == "restricted" then return EllesmereUI.L("The swap runs once they are allowed again.") end
    return EllesmereUI.L("It retries on its own.")
end

-- quiet: announce no wait (automatic swaps held while you are dead, short
-- restrictions, a talent loadout most likely in place). A request that
-- announced an earlier wait still says when it gives up.
local function DeferRequest(request, message, combat, waitReason, quiet)
    if not RequestIsCurrent(request) then return end
    Switch.Trace(request, ("held: %s (wait %s, try %d)"):format(tostring(message),
        tostring(combat and "combat" or waitReason or "availability"), request.tries or 0))
    local silent = quiet and not (request.announcedWait or request.announcedCombat)
    -- Queue In Combat off drops a swap that comes due in combat, but not one
    -- waiting out a restriction: an encounter usually ends in combat.
    -- The swap back out of the Riding set always waits: a dismount in combat
    -- would otherwise leave it on.
    if combat and not Gen("queueInCombat") and request.waitReason ~= "restricted" and not request.fromRiding then
        if not silent then
            if request.kind == "gear" then
                Announce(EllesmereUI.L("Gear swap skipped: you are in combat."))
            else
                Announce(EllesmereUI.L("Talent swap skipped: you are in combat."))
            end
        end
        FinishRequest(request)
        return
    end
    -- Every wake-up spends one try (RetryRequest), so a wait cannot retry forever.
    if request.tries >= MAX_SWAP_RETRIES then
        if not silent or request.reportGiveUp then Print(message .. " " .. EllesmereUI.L("Retry limit reached; try again when ready.")) end
        FinishRequest(request)
        return
    end
    request.waitReason = combat and "combat" or waitReason or "availability"
    if combat then CombatQueue.Defer(request.kind, RESUME_AFTER_COMBAT[request.kind]) end
    -- Only events wake the swap: the panel does not stay up for them.
    if request.kind == "talent" and request.waitReason == "availability" then HideSpecChangeWarning("talents") end
    -- One line per kind of wait. Combat lines can be muted (EllesmereUI.Print
    -- in raid combat) and quiet waits print nothing; neither may swallow a
    -- later wait's line.
    local flag = combat and "announcedCombat" or "announcedWait"
    if not request[flag] and not quiet then
        request[flag] = true
        Announce(message .. " " .. WaitSuffix(request))
    end
    UpdateRequestEvents()
end

TryEquipSet = function(request)
    if not RequestIsCurrent(request) or request.verifying then return end
    if KeystoneRunning() then FinishRequest(request) return end -- gear is locked mid-key

    local setName = strtrim(tostring(request.value or ""))
    if setName == "" then FinishRequest(request) return end
    local setID, name, isEquipped, _, _, numLost = GetSetInfoByName(setName)
    if not setID then
        if not EquipmentCacheReady() then
            DeferRequest(request, EllesmereUI.L("Equipment sets are not available yet."), false, "catalog")
        else
            Print(EllesmereUI.Lf("Gear set %s not found; it may have been renamed or deleted.", Bad(setName)))
            FinishRequest(request)
        end
        return
    end
    -- Already worn: nothing to do, nothing to wait for, nothing to say (most
    -- entries need no change).
    if isEquipped then
        FinishRequest(request)
        return
    end
    if InCombatLockdown() then
        DeferRequest(request, EllesmereUI.L("You are in combat."), true)
        return
    end
    if UnitIsDeadOrGhost("player") then
        DeferRequest(request, EllesmereUI.L("You are dead."), false, "alive", true)
        return
    end
    -- Blizzard's own Equip button refuses while the set holds a locked item
    -- or you are casting; wait that out like any other availability hold.
    -- The cast name can read secret: only its type is tested.
    local castName = UnitCastingInfo("player")
    if C_EquipmentSet.EquipmentSetContainsLockedItems(setID) or type(castName) ~= "nil" then
        DeferRequest(request, EllesmereUI.L("Gear swap held: an item is locked or you are casting."), false, "availability")
        return
    end
    request.waitReason = nil

    if numLost and numLost > 0 then
        Announce(EllesmereUI.Lf("Gear set %1$s has %2$d missing item(s), maybe in your bank. Equipping the rest.", Hi(name), numLost))
    end
    request.setID, request.setName = setID, name
    request.verifying, request.swapFinished, request.swapResult = true, nil, nil
    UpdateRequestEvents()
    local okCall, result = pcall(C_EquipmentSet.UseEquipmentSet, setID)
    if not RequestIsCurrent(request) then return end
    if not okCall or result == false then
        request.verifying = nil
        -- Often only a moment early (items still moving, a spec change
        -- landing): retried quietly, and said only if every retry fails.
        request.reportGiveUp = true
        DeferRequest(request, EllesmereUI.Lf("Could not equip gear set %s.", Bad(name)), false, nil, true)
        return
    end
    if request.reason then
        Announce(EllesmereUI.Lf("Equipping gear set %1$s (%2$s).", Hi(name), request.reason))
    else
        Announce(EllesmereUI.Lf("Equipping gear set %s.", Hi(name)))
    end
    ScheduleRequest(request, true)
end

-- -----------------------------------------------------------------------------
-- Talent loadouts
-- -----------------------------------------------------------------------------

local function NormalizeTalentStored(stored)
    if not stored then return nil end
    if type(stored) == "table" then return stored end
    if type(stored) == "number" then return { configID = stored } end
    if type(stored) == "string" then return { name = stored } end
    return nil
end

local function ListTalentLoadouts()
    local specID = GetCurrentSpecID()
    local loadouts = {}
    if not specID then return loadouts end

    if IS_FOREVER then
        -- Spec groups in tab order, not by name.
        for group = 1, SpecGroupCount() do
            loadouts[#loadouts + 1] = { configID = -group, name = SpecGroupName(group), specID = specID }
        end
        return loadouts
    end

    local ok, configIDs = pcall(C_ClassTalents.GetConfigIDsBySpecID, specID)
    if not ok or type(configIDs) ~= "table" then return loadouts end

    for _, configID in ipairs(configIDs) do
        local okInfo, info = pcall(C_Traits.GetConfigInfo, configID)
        local name = okInfo and info and info.name
        if configID and name then
            table.insert(loadouts, { configID = configID, name = name, specID = specID })
        end
    end

    table.sort(loadouts, ByNameLowerAsc)
    return loadouts
end

local function GetTalentLoadoutInfoByID(configID)
    configID = tonumber(configID)
    if not configID then return nil end
    local specID = GetCurrentSpecID()
    if not specID then return nil end
    if IS_FOREVER then
        local group = -configID
        if group < 1 or group > SpecGroupCount() then return nil end
        return { configID = configID, name = SpecGroupName(group), specID = specID }
    end
    local okIDs, configIDs = pcall(C_ClassTalents.GetConfigIDsBySpecID, specID)
    if not okIDs or type(configIDs) ~= "table" then return nil end
    local belongsToSpec = false
    for _, id in ipairs(configIDs) do
        if id == configID then belongsToSpec = true; break end
    end
    if not belongsToSpec then return nil end
    local okInfo, info = pcall(C_Traits.GetConfigInfo, configID)
    if not okInfo or not info then return nil end
    return { configID = configID, name = info.name or EllesmereUI.Lf("Loadout %s", tostring(configID)), specID = specID }
end

local function FindTalentLoadoutByName(name)
    if not name or name == "" then return nil end
    local wanted = tostring(name):lower()
    for _, loadout in ipairs(ListTalentLoadouts()) do
        if loadout.name and loadout.name:lower() == wanted then
            return loadout
        end
    end
    return nil
end

local function GetTalentLoadoutFromStored(stored)
    stored = NormalizeTalentStored(stored)
    if not stored then return nil end
    local currentSpec = GetCurrentSpecID()
    if not IS_FOREVER and stored.specID and currentSpec and tonumber(stored.specID) ~= tonumber(currentSpec) then return nil end

    if stored.configID then
        local info = GetTalentLoadoutInfoByID(stored.configID)
        if info then return info end
    end

    if stored.name then
        return FindTalentLoadoutByName(stored.name)
    end

    return nil
end

local function StoreTalentLoadout(loadout)
    if not loadout then return nil end
    return {
        configID = tonumber(loadout.configID),
        name = loadout.name,
        -- A WoW Forever spec group belongs to no spec scope: any group's scope may assign it.
        specID = not IS_FOREVER and (loadout.specID or GetCurrentSpecID()) or nil,
    }
end

local function TalentDisplayName(stored)
    local info = GetTalentLoadoutFromStored(stored)
    if info and info.name then return info.name end
    stored = NormalizeTalentStored(stored)
    if stored and stored.name then return stored.name end
    if stored and stored.configID then return EllesmereUI.Lf("Loadout %s", tostring(stored.configID)) end
    return nil
end

-- A stored talent loadout is only usable by the spec it belongs to.
local function TalentMatchesSpec(stored, specID)
    if IS_FOREVER then return true end -- any spec group, from any group
    local sid = type(stored) == "table" and stored.specID or nil
    if not sid or not specID then return true end
    return tonumber(sid) == tonumber(specID)
end

-- -----------------------------------------------------------------------------
-- Talent loadout gear (retail): a saved talent loadout can link an Equipment
-- Manager set, worn when that loadout becomes active (Gear Follows Talents).
-- The links are this character's own, in the roster's "talentGear" field:
-- { [configID] = set name }. Several loadouts (and place loadouts) naming one
-- set share it. The decisions are ns.LoadoutRules'.
-- -----------------------------------------------------------------------------

-- The Equipment Manager's longest set name (its edit box's limit).
local MAX_SET_NAME = 16
API.MAX_SET_NAME = MAX_SET_NAME

local function TalentGearStore(create)
    if IS_FOREVER then return nil end
    return EllesmereUI.CharData("talentGear", create)
end

-- Gear Follows Talents can act: on, with at least one saved loadout holding
-- talents and gear (the old "talentGear" links are no longer read).
local function GearFollowLive()
    if IS_FOREVER or not (Gen("enabled") and Gen("gearFollowsTalents")) then return false end
    return API.AnyOnConfig("gear")
end

-- Omnium Folio runes (retail, owner 2026-12-03): each saved talent loadout's
-- runes, in the roster's "talentRunes" field: { [configID] = { [nodeID] =
-- entryID } }. Recorded when the player changes runes, put back when the
-- loadout becomes active (Runes Follow Talents). The game side is ns.Folio.
-- One table for it all: the main chunk is at Lua's 200-local limit.
local Runes = {}

function Runes.Store(create)
    if IS_FOREVER then return nil end
    return EllesmereUI.CharData("talentRunes", create)
end

-- Runes Follow Talents is on. Whether the Folio is unlocked is asked where
-- runes are read or set (it can read locked early at login), so the watch
-- is in place once it unlocks.
function Runes.Live()
    return not IS_FOREVER and Gen("enabled") and Gen("runesFollowTalents") and true or false
end

-- Either follower can act: the settle watch runs for both. Runes follow only
-- from a saved loadout holding talents and runes.
function Runes.FollowLive()
    return GearFollowLive() or (Runes.Live() and API.AnyOnConfig("runes"))
end

-- Whether a saved loadout with talents holds field ("gear" or "runes").
function API.AnyOnConfig(field)
    local SL = API.Saved
    return SL ~= nil and SL.AnyWithTalents(field)
end

-- The saved loadout talent loadout configID's gear and runes follow (Gear /
-- Runes Follow Talents) when by ("player" or "spec") made it active: the one
-- loadout using it, else nil (none or several). Also returns how many use it.
function API.FollowLoadout(by, configID)
    local SL = API.Saved
    if IS_FOREVER or not SL or not configID then return nil, 0 end
    local ids = SL.OnConfig(configID) or NO_ENTRIES
    local id = Rules.FollowLoadoutID(by, ids)
    return id and SL.Get(id) or nil, #ids
end

-- The spec a saved talent loadout belongs to, false when no spec of the class
-- has it, or nil while a spec's list cannot be read.
local function ConfigSpec(configID)
    local unknown = false
    for _, spec in ipairs(GetSpecList()) do
        local ok, ids = pcall(C_ClassTalents.GetConfigIDsBySpecID, spec.id)
        if not ok or type(ids) ~= "table" then
            unknown = true
        else
            for i = 1, #ids do
                if ids[i] == configID then return spec.id end
            end
        end
    end
    if unknown or #GetSpecList() == 0 then return nil end
    return false
end

local function ConfigName(configID)
    local ok, info = pcall(C_Traits.GetConfigInfo, configID)
    return ok and info and info.name or nil
end

-- Drops the links of deleted talent loadouts.
-- A loadout counts as gone only once every spec's list has loaded (an empty
-- list is a catalog still loading, as at login): see Rules.ConfigLiveness.
-- Saved runes go the same way.
local function PruneTalentGear()
    local gear, runes = TalentGearStore(false), Runes.Store(false)
    if not (gear and next(gear)) and not (runes and next(runes)) then return end
    local lists = {}
    for _, spec in ipairs(GetSpecList()) do
        local ok, ids = pcall(C_ClassTalents.GetConfigIDsBySpecID, spec.id)
        lists[#lists + 1] = { ok = ok, ids = ids }
    end
    local function isLive(configID) return Rules.ConfigLiveness(configID, lists) end
    if gear then Rules.PruneLinks(gear, isLive) end
    if runes then Rules.PruneLinks(runes, isLive) end
end

-- Difficulty IDs that place a run in an activity. Timewalking keeps its
-- parent instance type and Delves report as scenarios, so both are told by
-- difficulty. A started key reports Mythic Keystone (8): the same activity as
-- the Mythic (23) you enter at, and swaps are locked mid-run anyway.
local MPLUS_DIFFICULTIES = { [8] = true, [23] = true }         -- Keystone, Mythic
local TIMEWALKING_DIFFICULTIES = { [24] = true, [33] = true } -- TW dungeon, TW raid
local DELVE_DIFFICULTIES = { [208] = true }                    -- Delves

-- This season's raids, by instance ID: the Talent Reminders zone list, the
-- one place the season's raids are named (its SEASON UPDATE tag, and the
-- Encounter Journal's Current Season tier, read once one is asked for). Read on
-- every call: the journal's raids can join after the first one.
local function SeasonRaid(instanceID)
    return RB.IsSeasonRaid(instanceID)
end

-- The arenas ("arena") and battlegrounds ("pvp") of the same list: each one's
-- instance ID, and the IDs another queue plays it under (alsoIDs), to its own.
-- A map the list does not hold keeps its own ID (no loadout can name it).
local pvpMapOf
local function PvpMap(kind, instanceID)
    if not pvpMapOf then
        pvpMapOf = { arena = {}, pvp = {} }
        for _, z in ipairs(_G._EABR_TALENT_REMINDER_ZONES or NO_ENTRIES) do
            local byID = pvpMapOf[z.type]
            if byID and z.instanceID then
                byID[z.instanceID] = z.instanceID
                for _, id in ipairs(z.alsoIDs or NO_ENTRIES) do byID[id] = z.instanceID end
            end
        end
    end
    return pvpMapOf[kind][instanceID] or instanceID
end

-- The activity a place is, or nil for none.
local function ActivityFor(ctx)
    if not ctx.inInstance then return "world" end
    local diff, kind = ctx.difficultyID, ctx.instanceType
    if IS_FOREVER then
        if kind == "party" then return "dungeon" end
        if kind == "raid" then return "raid" end
        if kind == "pvp" or kind == "arena" then return "pvp" end
        return nil
    end
    if diff and TIMEWALKING_DIFFICULTIES[diff] then return "tw" end
    if Rules.IsDelve(kind, diff and DELVE_DIFFICULTIES[diff], ctx.delve) then return "delve" end
    if kind == "party" then
        if diff and MPLUS_DIFFICULTIES[diff] and ctx.instanceID then return "d:" .. ctx.instanceID end
        return nil
    end
    if kind == "raid" then
        if not ctx.instanceID then return nil end
        if SeasonRaid(ctx.instanceID) then return "raid" end
        return "raidold"
    end
    if (kind == "arena" or kind == "pvp") and ctx.instanceID then
        return (kind == "arena" and "a:" or "b:") .. PvpMap(kind, ctx.instanceID)
    end
    return nil
end

-- The loadout a bucket holds for an activity, or nil.
local function HeldIn(key, act)
    local list = BucketList(key)
    for i = 1, #list do
        local lo = list[i]
        if type(lo.acts) == "table" and lo.acts[act] then return lo end
    end
end
-- Retail: a saved loadout (ns.SavedLoadouts) in the shape the place checks
-- read: { id, name, gear, runes, talent = { configID, name, specID } or nil }.
-- One table per saved loadout, refreshed on each call, so the raid picker can
-- group bosses by it.
Switch.shaped = setmetatable({}, { __mode = "k" })
function Switch.Shape(saved)
    if type(saved) ~= "table" then return nil end
    local lo = Switch.shaped[saved]
    if not lo then
        lo = {}
        Switch.shaped[saved] = lo
    end
    lo.id, lo.name, lo.gear, lo.runes = saved.id, saved.name, saved.gear, saved.runes
    local configID = tonumber(saved.configID)
    lo.talent = configID and { configID = configID, name = saved.talentName, specID = tonumber(saved.specID) } or nil
    return lo
end
-- Retail: the saved loadout a place key picks, shaped, or nil.
function Switch.PlaceOf(key)
    local SL = API.Saved
    return Switch.Shape(SL.Get(SL.Place(key)))
end
-- The loadout that applies to an activity: the current bucket's, or on WoW
-- Forever the shared bucket's where the spec group holds none. Retail: the
-- place's saved loadout, in any spec, else its category's default (the
-- Mythic+ default: this season's dungeons only); bucket is not read.
local function LoadoutFor(act, bucket)
    if not act then return nil end
    if not IS_FOREVER then
        return (Rules.PlaceLookup(act, Rules.FallbackKey(act, function(id)
            for _, d in ipairs(API.SeasonDungeons()) do
                if d.id == id then return true end
            end
            return false
        end), Switch.PlaceOf))
    end
    bucket = bucket or BucketKey()
    return HeldIn(bucket, act) or HeldIn(SHARED_BUCKET, act)
end
-- WoW Forever: the other spec group's loadout that brings its talents to an
-- activity (entering switches to that group). Asked only where LoadoutFor
-- found nothing: neither this group nor the shared bucket holds it.
local function SwitchingLoadoutFor(act)
    if not (IS_FOREVER and act) or act == "riding" then return nil end
    local own = BucketKey()
    for group = 1, SpecGroupCount() do
        local lo = -group ~= own and HeldIn(-group, act)
        if lo and lo.talent then return lo end
    end
end

-- What applies at a place: the value, "activity" and the activity's key, or
-- nil and why.
-- The loadout an activity stands for at a place: in a season raid after a
-- boss pick, the picked one (so a re-check or Gear Follows Talents keeps it).
local function PlaceLoadoutFor(ctx, act)
    if act == "raid" and raidPick and raidPick.instanceID == ctx.instanceID then return raidPick.lo end
    return LoadoutFor(act)
end

local function GetAssignedSetForContext(ctx)
    if ctx.inInstance and not ctx.instanceID then return nil, "missing-instance-id" end
    local act = ActivityFor(ctx)
    local lo = PlaceLoadoutFor(ctx, act)
    if lo and lo.gear then return lo.gear, "activity", act end
    return nil, "unassigned"
end

local function GetAssignedTalentForContext(ctx)
    if ctx.inInstance and not ctx.instanceID then return nil, "missing-instance-id" end
    local act = ActivityFor(ctx)
    local lo = PlaceLoadoutFor(ctx, act) or SwitchingLoadoutFor(act)
    -- Any spec's (WoW Forever: any group's): the place check asks for a spec
    -- change first, and drops talents that cannot apply (Switch.Enter).
    if lo and lo.talent then return lo.talent, "activity", act end
    return nil, "unassigned"
end

local function HasStagedTalentChanges(activeID)
    if not activeID then return nil end
    local ok, staged = pcall(C_Traits.ConfigHasStagedChanges, activeID)
    if ok and type(staged) == "boolean" then return staged end
    return nil
end

-- A talent commit casting now (the talent UI's Apply, or an earlier load)
-- refuses another load until it ends. The cast's spell can read secret.
local function CommitCastRunning()
    local spellID = select(9, UnitCastingInfo("player"))
    if type(spellID) == "nil" or issecretvalue(spellID) then return false end
    return spellID == Constants.TraitConsts.COMMIT_COMBAT_TRAIT_CONFIG_CHANGES_SPELL_ID
end

local function GetTalentSelection(configID)
    if not configID then return nil end
    -- Compare purchased ranks and choices, not serialized export strings or
    -- automatic grants that can differ between a saved and an active config.
    local ok, value = pcall(function()
        local info = C_Traits.GetConfigInfo(configID)
        if not info or type(info.treeIDs) ~= "table" or #info.treeIDs == 0 then return nil end
        local entries, purchased = {}, 0
        for _, treeID in ipairs(info.treeIDs) do
            local nodes = C_Traits.GetTreeNodes(treeID)
            if type(nodes) ~= "table" or #nodes == 0 then return nil end
            entries[#entries + 1] = "tree:" .. tostring(treeID)
            for _, nodeID in ipairs(nodes) do
                local node = C_Traits.GetNodeInfo(configID, nodeID)
                if not node or type(node.ranksPurchased) ~= "number" then return nil end
                local subTreeChoice = node.type == Enum.TraitNodeType.SubTreeSelection
                if node.ranksPurchased > 0 or (subTreeChoice and (node.activeRank or 0) > 0) then
                    local entryID = node.activeEntry and node.activeEntry.entryID
                    if not entryID then return nil end
                    entries[#entries + 1] = nodeID .. ":" .. node.ranksPurchased .. ":" .. entryID
                    purchased = purchased + 1
                end
            end
        end
        if purchased == 0 then return nil end -- empty/unpopulated data is not proof
        table.sort(entries)
        return table.concat(entries, ";")
    end)
    return ok and value or nil
end

local function ActiveTalentsMatch(request)
    local activeID = C_ClassTalents.GetActiveConfigID()
    if GetCurrentSpecID() ~= request.specID or HasStagedTalentChanges(activeID) ~= false then return nil end
    local target = request.talentSelection or GetTalentSelection(request.configID)
    local active = GetTalentSelection(activeID)
    if not target or not active then return nil end
    return target == active
end

local function HasUniqueLoadoutName(loadout)
    -- The native command chooses the first case-insensitive name match.
    -- Validate before the load, while its target still belongs to this spec.
    local ok, unique = pcall(function()
        local matches = 0
        for _, configID in ipairs(C_ClassTalents.GetConfigIDsBySpecID(loadout.specID)) do
            local info = C_Traits.GetConfigInfo(configID)
            if not info or not info.name then return false end
            if strcmputf8i(info.name, loadout.name) == 0 then matches = matches + 1 end
        end
        return matches == 1
    end)
    return ok and unique
end

local function CompleteTalentRequest(request)
    if not RequestIsCurrent(request) then return end
    FinishRequest(request)
    Switch.Select(request)
    RequestRefresh()
    -- The loadout is active: its linked gear follows when the place named
    -- none (Gear Follows Talents). The gear channel is free again by now.
    if not IS_FOREVER and request.specID and request.configID then
        OnLoadoutActive("manager", request.specID, request.configID, request.placeGear, request.placeRunes)
        managerLoad = nil
    end
end

-- final: combat started, so the load ends here whatever the evidence says.
CheckTalentCompletion = function(request, final)
    if not RequestIsCurrent(request) or not request.inFlight or request.callingLoad or request.commitFailed then return end
    if IS_FOREVER then
        if ActiveSpecGroup() == request.group then
            CompleteTalentRequest(request)
        elseif final then
            FinishRequest(request)
        end
        return
    end
    if not final and Switch.Resend(request) then return end
    local activeID = C_ClassTalents.GetActiveConfigID()
    if not activeID or HasStagedTalentChanges(activeID) == true then
        if final then FinishRequest(request) end
        return
    end
    local matches = ActiveTalentsMatch(request)
    -- An unrelated active-config update alone cannot prove the load landed
    -- when node data is missing.
    if matches == true then
        CompleteTalentRequest(request)
    elseif matches == nil and request.commitCastSucceeded and request.commitSignal
        and (request.direct or C_ClassTalents.GetLastSelectedSavedConfigID(request.specID) == request.configID) then
        CompleteTalentRequest(request)
    elseif matches == false and request.commitCastSucceeded and request.updatedAfterCast then
        -- The commit went through and the active build updated since, yet it
        -- still differs: part of the loadout could not be applied.
        if Switch.AfterPassing(request) then return end
        Announce(EllesmereUI.Lf("Talent loadout %s did not fully apply.", Bad(request.loadoutName)))
        FinishRequest(request)
        Switch.Select(request)
    elseif final then
        FinishRequest(request)
    end
end

local function TalentCommitUpdated(request, configID)
    if issecretvalue(configID) then return end
    if not RequestIsCurrent(request) or not request.inFlight then return end
    local activeID = C_ClassTalents.GetActiveConfigID()
    if not activeID or configID ~= activeID then return end
    request.commitSignal = true
    if request.commitCastSucceeded then request.updatedAfterCast = true end
    ScheduleRequest(request, true)
end

local function TalentCommitFailed(request, configID)
    if issecretvalue(configID) then return end
    if not RequestIsCurrent(request) or not request.inFlight then return end
    local activeID = C_ClassTalents.GetActiveConfigID()
    if configID and configID ~= activeID and configID ~= request.activeConfigID and configID ~= request.configID then return end
    request.commitFailed = true
    if request.callingLoad then return end
    request.inFlight = nil
    HideSpecChangeWarning("talents")
    DeferRequest(request, EllesmereUI.L("The talent change was interrupted."), InCombatLockdown())
end

local function TalentCastEvent(event, unit, castGUID, spellID)
    if issecretvalue(unit) or issecretvalue(castGUID) or issecretvalue(spellID) then return end
    local request = requests.talent
    if unit ~= "player" then return end
    if not IS_FOREVER and spellID ~= Constants.TraitConsts.COMMIT_COMBAT_TRAIT_CONFIG_CHANGES_SPELL_ID then return end
    if not RequestIsCurrent(request) or not request.inFlight then return end
    if IS_FOREVER then
        -- The spec switch cast has no known spell ID here: it is the first
        -- player cast to start once the switch was called (nothing else was
        -- casting then), and the rest of its events carry its GUID.
        if event == "UNIT_SPELLCAST_START" then
            if request.commitCastGUID then return end
        elseif not castGUID or castGUID ~= request.commitCastGUID then
            return
        end
    end
    if castGUID and castGUID == request.supersededCastGUID then return end
    if event == "UNIT_SPELLCAST_START" then
        if request.commitCastGUID and request.commitCastGUID ~= castGUID then
            FinishRequest(request)
            return
        end
        request.commitCastGUID = castGUID
        request.casting = true
        if not request.callingLoad then ShowSpecChangeWarning("talents", TalentDisplayName(request.value)) end
    elseif request.commitCastGUID and request.commitCastGUID == castGUID then
        request.casting = nil
        HideSpecChangeWarning("talents")
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            request.commitCastSucceeded = true
            request.commitSignal = true
            ScheduleRequest(request, true)
        elseif event == "UNIT_SPELLCAST_STOP" then
            ScheduleRequest(request, true)
        else
            TalentCommitFailed(request)
        end
    end
end

-- Holds (or drops) a talent request that TalentLoadBlocker stopped.
-- quiet: the loadout is most likely in place already, so say nothing.
local function HoldTalentRequest(request, blocker, quiet)
    if blocker == "match" then
        -- Locked until the match is over: a load on the scoreboard helps no one.
        if not quiet then Announce(EllesmereUI.L("Talent changes are locked once a PvP match starts. Talent swap skipped.")) end
        FinishRequest(request)
    elseif blocker == "combat" then
        DeferRequest(request, EllesmereUI.L("You are in combat."), true, nil, quiet)
    elseif blocker == "dead" then
        DeferRequest(request, EllesmereUI.L("You are dead."), false, "alive", true)
    elseif blocker == "edit" then
        -- A spec change fires many events before talents open up: looking
        -- again sends nothing, so it spends no try.
        request.tries = request.tries - 1
        DeferRequest(request, EllesmereUI.L("Talents cannot be changed here yet."), false, nil, quiet)
    else
        -- A restriction: resume when it lifts. An automatic swap waits out the
        -- Combat one (it outlasts lockdown by moments) and a PvP match
        -- clearing outside its arena or battleground without a word.
        request.restriction = blocker
        DeferRequest(request, RestrictionText(blocker), false, "restricted",
            quiet or blocker == "Combat" or blocker == "PvPMatch")
    end
end

-- WoW Forever: switch to the assigned spec group (see "WoW Forever: dual spec").
local function TryActivateSpecGroup(request)
    local blocker = TalentLoadBlocker()
    if blocker == "keystone" then FinishRequest(request) return end
    local stored = NormalizeTalentStored(request.value)
    local loadout = stored and GetTalentLoadoutFromStored(stored)
    local group = SpecGroupOf(loadout)
    if not group then
        Print(EllesmereUI.L("The assigned talent loadout was not found for your current specialization."))
        FinishRequest(request)
        return
    end
    request.configID, request.specID, request.loadoutName, request.group = loadout.configID, loadout.specID, loadout.name, group
    -- Already active: like a worn gear set, nothing to do or say.
    if ActiveSpecGroup() == group then
        FinishRequest(request)
        return
    end
    if blocker then
        HoldTalentRequest(request, blocker, false)
        return
    end
    -- The switch is a cast: it waits while you move (one that cannot start is
    -- never retried, and the next cast would be taken for it) and for any cast
    -- in progress to end. A restricted speed counts as standing still; the
    -- cast name can read secret: only its type is tested. The parentheses keep
    -- one value: with no cast, WoW Forever returns none at all and type() errors.
    local speed = GetUnitSpeed("player")
    if (not issecretvalue(speed) and (speed or 0) > 0)
        or type((UnitCastingInfo("player"))) ~= "nil" or type((UnitChannelInfo("player"))) ~= "nil" then
        DeferRequest(request, EllesmereUI.L("Talent swap held: you are moving or casting."), false, "availability")
        return
    end
    request.waitReason, request.restriction = nil, nil

    request.callingLoad, request.inFlight = true, true
    request.commitCastGUID, request.commitFailed, request.casting = nil, nil, nil
    request.commitCastSucceeded, request.commitSignal = nil, nil
    UpdateRequestEvents()
    ownSwitch = { group = group, confirmed = request.confirmed }
    local okCall = pcall(C_SpecializationInfo.SetActiveSpecGroup, group)
    request.callingLoad = nil
    if not RequestIsCurrent(request) then return end
    if not okCall or request.commitFailed then
        request.inFlight = nil
        HideSpecChangeWarning("talents")
        DeferRequest(request, EllesmereUI.Lf("Could not load talent loadout %s.", Bad(loadout.name)))
        return
    end
    if request.casting then ShowSpecChangeWarning("talents", TalentDisplayName(request.value)) end
    if request.reason then
        Announce(EllesmereUI.Lf("Loading talent loadout %1$s (%2$s).", Hi(loadout.name), request.reason))
    else
        Announce(EllesmereUI.Lf("Loading talent loadout %s.", Hi(loadout.name)))
    end
    ScheduleRequest(request, true)
end

-- Whether a gear swap is moving items: the game refuses a talent load then
-- (LoadConfig Error, trace 2026-12-13).
function Switch.GearMoving() return requests.gear ~= nil and requests.gear.verifying == true end

-- A talent load that failed says so, with the game's reason if it gave one,
-- and waits for the next event to retry.
function Switch.LoadFailed(request, loadout)
    request.inFlight = nil
    request.reportGiveUp = true
    local message = EllesmereUI.Lf("Could not load talent loadout %s.", Bad(loadout.name))
    if request.loadError then message = message .. " (" .. request.loadError .. ")" end
    DeferRequest(request, message)
end

-- Sends the load and reads the game's answer: Rules.LoadOutcome's. By the
-- config itself: the by-name command goes through Blizzard's talent panel,
-- which can refuse without a word or an event. Only leaving the Starter Build
-- goes by name, as the panel also has to clear the Starter Build flag.
function Switch.SendLoad(request)
    request.sends = (request.sends or 0) + 1
    request.talentEvent = nil
    request.callingLoad = true
    local okStarter, starter = pcall(C_ClassTalents.GetStarterBuildActive)
    request.direct = not (okStarter and starter)
    local ok, result, reason
    if request.direct then
        ok, result, reason = pcall(C_ClassTalents.LoadConfig, request.configID, true)
    else
        ok = pcall(C_ClassTalents.SwitchToLoadoutByName, request.loadoutName)
    end
    request.callingLoad = nil
    request.loadError = ok and type(reason) == "string" and not issecretvalue(reason) and reason ~= "" and reason or nil
    local results = Enum.LoadConfigResult
    local outcome = Rules.LoadOutcome({ ok = ok, result = result, commitFailed = request.commitFailed,
        error = results and results.Error or 0, noChange = results and results.NoChangesNecessary or 1 })
    Switch.Trace(request, ("load %s (config %s, send %d, direct %s) -> %s, result %s, reason %s, casting %s"):format(
        tostring(request.loadoutName), tostring(request.configID), request.sends, tostring(request.direct),
        outcome, tostring(result), tostring(request.loadError), tostring(request.casting)))
    return outcome
end
-- A direct load leaves the selected loadout alone: moved once its talents
-- are on, as the talent panel does (the game then tells the panel).
function Switch.Select(request)
    if not request.direct then return end
    local ok, selected = pcall(C_ClassTalents.GetLastSelectedSavedConfigID, request.specID)
    if ok and selected == request.configID then return end
    pcall(C_ClassTalents.UpdateLastSelectedSavedConfigID, request.specID, request.configID)
end
-- A talent event while a load is out: if its cast never started, the next
-- check may send it again. The load's own events inside the call do not count.
function Switch.NoteTalentEvent()
    local request = requests.talent
    if IS_FOREVER or not (request and request.inFlight) or request.callingLoad or request.commitCastGUID then return end
    request.talentEvent = true
    ScheduleRequest(request, true)
end
-- Right after a spec change the cast that ended can be the spec's own last
-- loadout landing, not the pick: the pick is sent once more. True when sent.
function Switch.AfterPassing(request)
    if not request.afterSpec then return false end
    request.afterSpec = nil
    request.supersededCastGUID = request.commitCastGUID
    request.commitCastGUID, request.commitCastSucceeded, request.updatedAfterCast, request.commitSignal = nil, nil, nil, nil
    local outcome = Switch.SendLoad(request)
    if outcome == "failed" then Switch.LoadFailed(request, { name = request.loadoutName }) end
    return outcome ~= "done"
end
-- Rules.LoadResend for a load in flight; true when it ended the request or
-- sent the load again.
function Switch.Resend(request)
    if not request.talentEvent then return false end
    local step = Rules.LoadResend({ event = true, cast = request.commitCastGUID or request.commitCastSucceeded,
        busy = CommitCastRunning() or Switch.GearMoving(), matches = ActiveTalentsMatch(request) == true,
        sends = request.sends or 0, max = MAX_SWAP_RETRIES })
    if step == "wait" then return false end
    if step == "send" then
        -- Refused here is not a failure: the first one may still be starting.
        local outcome = Switch.SendLoad(request)
        request.commitFailed = nil
        if outcome == "done" then CompleteTalentRequest(request) end
    else
        Announce(EllesmereUI.Lf("Talent loadout %s did not load.", Bad(request.loadoutName)))
        FinishRequest(request)
    end
    return true
end

TryLoadTalentLoadout = function(request)
    if not RequestIsCurrent(request) or request.inFlight then return end
    if IS_FOREVER then return TryActivateSpecGroup(request) end
    local blocker = TalentLoadBlocker()
    if blocker == "keystone" then FinishRequest(request) return end -- talents are locked for the whole run
    local stored = NormalizeTalentStored(request.value)
    if not stored then FinishRequest(request) return end
    if not TalentMatchesSpec(stored, GetCurrentSpecID()) then
        Print(EllesmereUI.L("The selected talent loadout belongs to another specialization."))
        FinishRequest(request)
        return
    end

    local loadout = GetTalentLoadoutFromStored(stored)
    if not loadout then
        if #ListTalentLoadouts() == 0 then
            DeferRequest(request, EllesmereUI.L("Talent loadouts are not available yet."), false, "catalog")
        else
            Print(EllesmereUI.L("The assigned talent loadout was not found for your current specialization."))
            FinishRequest(request)
        end
        return
    end
    request.configID, request.specID, request.loadoutName = loadout.configID, loadout.specID, loadout.name
    local selected = C_ClassTalents.GetLastSelectedSavedConfigID(loadout.specID) == loadout.configID
    Switch.Trace(request, ("try: found %s, blocker %s, selected %s, commit running %s, staged %s"):format(
        tostring(loadout.name), tostring(blocker), tostring(selected), tostring(CommitCastRunning()),
        tostring(HasStagedTalentChanges(C_ClassTalents.GetActiveConfigID()))))
    if blocker then
        -- Nothing reads the talent tree while a check blocks the load. A
        -- selected loadout is most likely in place already, so an automatic
        -- swap holds it without a word; the comparison below settles it.
        HoldTalentRequest(request, blocker, selected)
        return
    end
    -- Over in a moment: said in the trace only, and the panel stays up.
    if Switch.GearMoving() then
        request.tries = request.tries - 1
        DeferRequest(request, "the gear swap is moving items", false, "gear", true)
        return
    end
    if CommitCastRunning() then
        request.tries = request.tries - 1 -- nothing was sent: no try spent
        DeferRequest(request, EllesmereUI.L("Talent swap held: a talent change is in progress."), false, "availability")
        return
    end
    -- The load drops changes staged in the talent UI without the confirmation
    -- Blizzard's own loadout menu asks for, so an automatic swap waits, without
    -- a word while its loadout is selected (most likely in place already).
    if HasStagedTalentChanges(C_ClassTalents.GetActiveConfigID()) == true then
        DeferRequest(request, EllesmereUI.L("Talent swap held: you have unsaved talent changes."), false, "availability", selected)
        return
    end
    request.waitReason, request.restriction = nil, nil

    -- Already applied (selected, and its talents match the live build): like
    -- a worn gear set, nothing to load or say.
    request.talentSelection = nil
    if selected then
        request.talentSelection = GetTalentSelection(loadout.configID)
        if ActiveTalentsMatch(request) == true then
            FinishRequest(request)
            -- Switch to the loadout the spec already had: no load comes, so
            -- its gear follows from here.
            if Rules.AppliedPickFollows(request) then
                Switch.Trace(true, ("%s already in place: its gear follows"):format(tostring(loadout.name)))
                OnLoadoutActive("manager", loadout.specID, loadout.configID, request.placeGear, request.placeRunes)
            elseif request.placeRunes then
                -- A place's talents already on: its runes go on now.
                Runes.ApplyPlace(request.placeRunes, loadout.specID)
            end
            return
        end
    end

    if not HasUniqueLoadoutName(loadout) then
        Print(EllesmereUI.L("Talent swap skipped: another loadout has the same name. Rename one of them."))
        FinishRequest(request)
        return
    end

    -- LastSelected alone is not proof of the applied build.
    request.activeConfigID = C_ClassTalents.GetActiveConfigID()
    request.talentSelection = request.talentSelection or GetTalentSelection(loadout.configID)
    request.supersededCastGUID = lastTalentRequest and lastTalentRequest.commitCastGUID
    lastTalentRequest = request
    request.inFlight, request.sends = true, 0
    request.commitSignal, request.commitCastGUID, request.commitFailed = nil, nil, nil
    request.commitCastSucceeded, request.updatedAfterCast, request.casting = nil, nil, nil
    UpdateRequestEvents()
    managerLoad = { specID = loadout.specID, configID = loadout.configID, placeGear = request.placeGear,
        placeRunes = request.placeRunes }
    local outcome = Switch.SendLoad(request)
    if not RequestIsCurrent(request) then return end
    if outcome == "failed" then
        Switch.LoadFailed(request, loadout)
        return
    elseif outcome == "done" then
        CompleteTalentRequest(request)
        return
    end
    -- Confirmed through the game's events and the applied nodes, never merely
    -- because the load was accepted.
    if request.casting then ShowSpecChangeWarning("talents", TalentDisplayName(request.value)) end
    if request.reason then
        Announce(EllesmereUI.Lf("Loading talent loadout %1$s (%2$s).", Hi(loadout.name), request.reason))
    else
        Announce(EllesmereUI.Lf("Loading talent loadout %s.", Hi(loadout.name)))
    end
    ScheduleRequest(request, true)
end

RetryRequest = function(request, checkOnly)
    if not RequestIsCurrent(request) then return end
    if request.kind == "gear" and request.verifying then
        VerifyEquippedSet(request)
    elseif request.kind == "talent" and request.inFlight then
        CheckTalentCompletion(request)
    elseif not checkOnly then
        -- Each wake-up of a waiting swap spends one try (see DeferRequest).
        request.tries = request.tries + 1
        if request.kind == "gear" then TryEquipSet(request) else TryLoadTalentLoadout(request) end
    end
end

-- -----------------------------------------------------------------------------
-- Assignment helpers
-- -----------------------------------------------------------------------------

-- Where a resolved loadout came from, for the swap's chat line: the
-- instance's name inside one, else the activity ("Open World", "Riding").
local function SourceLabel(ctx, source, key)
    if source == "dismount" then return EllesmereUI.L("dismounted") end
    if ctx.inInstance and ctx.name then return ctx.name end
    return ActivityLabel(key)
end

-- Whether equipping this set would change anything (reads the worn flag).
local function GearNeedsSwap(setName)
    if not setName then return false end
    local setID, _, isEquipped = GetSetInfoByName(strtrim(tostring(setName)))
    return not (setID and isEquipped)
end

-- Whether loading this talent loadout would change anything, so Ask Before
-- Swap never asks about talents already in place (logic of PR #2979 by
-- TzahalHPal). WoW Forever: the spec group. Retail: the applied tree against
-- the loadout's while nothing blocks reading it, else the selected loadout.
-- Anything unknown counts as a change: the prompt errs toward asking.
local function TalentNeedsSwap(stored)
    if not stored then return false end
    local loadout = GetTalentLoadoutFromStored(stored)
    if not loadout then return true end
    if IS_FOREVER then
        local group = SpecGroupOf(loadout)
        return group == nil or group ~= ActiveSpecGroup()
    end
    if TalentLoadBlocker() then
        return C_ClassTalents.GetLastSelectedSavedConfigID(loadout.specID) ~= loadout.configID
    end
    local activeID = C_ClassTalents.GetActiveConfigID()
    if HasStagedTalentChanges(activeID) ~= false then return true end
    local target, active = GetTalentSelection(loadout.configID), GetTalentSelection(activeID)
    return not (target and active and target == active)
end

-- Ask Before Swap: a Yes / No prompt naming what would change. Yes runs
-- onYes (which checks you are still where you were asked); No or Escape
-- skips the swap until the next one; a click outside does nothing. A newer
-- prompt, new intent (CancelRequests) or the mode leaving Ask closes an open
-- one without an answer. lo (retail, a saved loadout, shaped): the prompt
-- names only it and its spec (the loadout's, else the current one); without
-- one (the Riding set, WoW Forever) it names the gear, talents and runes.
local function ShowSwapPrompt(where, setName, talentStored, onYes, specName, runes, lo)
    CloseSwapPrompt()
    local lines = {}
    if lo then
        local spec = lo.talent and tonumber(lo.talent.specID) or GetCurrentSpecID()
        lines[1] = EllesmereUI.Lf("Loadout: %s", Hi(lo.name or "?"))
        local name = specName or (spec and SpecName(spec))
        if name then lines[2] = EllesmereUI.Lf("Spec: %s", Hi(name)) end
    else
        if specName then lines[#lines + 1] = EllesmereUI.Lf("Spec: %s", Hi(specName)) end
        if setName then lines[#lines + 1] = EllesmereUI.Lf("Gear: %s", Hi(setName)) end
        if talentStored then
            lines[#lines + 1] = EllesmereUI.Lf("Talents: %s", Hi(TalentDisplayName(talentStored) or "?"))
        end
        if runes then lines[#lines + 1] = EllesmereUI.Lf("Runes: %s", Hi(EllesmereUI.L("Omnium Folio"))) end
    end
    local handle
    handle = EllesmereUI:ShowConfirmPopup({
        title       = "Loadout Manager",
        message     = EllesmereUI.Lf("Swap your loadout for %s?", where) .. "\n\n" .. table.concat(lines, "\n"),
        confirmText = "Yes",
        cancelText  = "No",
        -- A stray click (or a camera drag) outside the prompt must not
        -- answer it; Escape still means No.
        noClickAway = true,
        onConfirm   = function()
            if swapPrompt ~= handle then return end
            swapPrompt = nil
            onYes()
        end,
        onCancel    = function()
            if swapPrompt ~= handle then return end
            swapPrompt = nil
            Announce(EllesmereUI.Lf("Swap skipped for %s.", where))
        end,
    })
    swapPrompt = handle
end

-- Gear / Runes Follow Talents (retail, owner 2026-12-09): talents loaded
-- outside the manager that exactly one saved loadout uses put on its gear
-- and runes (API.FollowLoadout). by: "manager" (this module's own talent
-- swap; placeGear / placeRunes are its loadout's, sent with it), "player"
-- (the talent panel or anything else) or "spec" (the player changed spec).
-- A loadout the player picked marks the place: a place check there asks
-- before undoing it.
-- Runes Follow Talents: saved (a saved loadout's runes) goes on. In combat
-- it waits, and goes on after combat only if that talent loadout is still
-- the active one.
function Runes.ApplyFor(specID, configID, saved, name)
    if type(saved) ~= "table" or not next(saved) or not Runes.Live() or KeystoneRunning() then return end
    if InCombatLockdown() then
        CombatQueue.Defer("folioRunes", function()
            local ok, now = pcall(C_ClassTalents.GetLastSelectedSavedConfigID, specID)
            if ok and now == configID and GetCurrentSpecID() == specID then Runes.ApplyFor(specID, configID, saved, name) end
        end)
        return
    end
    local result = ns.Folio.Apply(saved)
    Switch.Trace(true, ("runes follow: %s"):format(tostring(result)))
    if result == "applied" then
        Announce(EllesmereUI.Lf("Applied Omnium Folio runes for %s.", Hi(name or ConfigName(configID) or EllesmereUI.L("talent loadout"))))
    elseif result == "failed" then
        Print(EllesmereUI.L("Could not apply Omnium Folio runes."))
    end
end

-- A place's saved loadout's runes (retail, owner 2026-12-09): put on with
-- its talents (once they land) or alone, whatever Runes Follow Talents says.
-- In combat it waits, and goes on after combat only in the same spec.
function Runes.ApplyPlace(saved, specID)
    if IS_FOREVER or type(saved) ~= "table" or not next(saved) or not Gen("enabled") or KeystoneRunning() then return end
    if InCombatLockdown() then
        CombatQueue.Defer("folioRunes", function()
            if GetCurrentSpecID() == specID then Runes.ApplyPlace(saved, specID) end
        end)
        return
    end
    local result = ns.Folio.Apply(saved)
    Switch.Trace(true, ("place runes: %s"):format(tostring(result)))
    if result == "applied" then
        Announce(EllesmereUI.L("Applied Omnium Folio runes."))
    elseif result == "failed" then
        Print(EllesmereUI.L("Could not apply Omnium Folio runes."))
    end
end
-- Whether a place's saved runes differ from the runes on now: never with no
-- runes, nor while the Folio is locked.
function Runes.Differ(saved)
    if IS_FOREVER or type(saved) ~= "table" or not next(saved) then return false end
    local configID = ns.Folio.ConfigID()
    if not configID then return false end
    return #Rules.RuneChanges(saved, ns.Folio.ReadNodes(configID)) > 0
end

-- placeRunes (retail): the runes of the saved loadout this module loaded.
-- The manager's own load brings its loadout's gear and runes and nothing
-- else; a loadout with no runes leaves the runes alone.
OnLoadoutActive = function(by, specID, configID, placeGear, placeRunes)
    if specID and configID then lastActiveBySpec[specID] = configID end
    -- Switch on its way to another of this spec's loadouts: the one the spec
    -- change landed on is only passing; the pick's runes and gear follow it.
    if not Rules.SpecLandFollows({ by = by, switching = Switch.landing ~= nil }) then
        Switch.Trace(true, ("passing loadout %s: runes and gear wait for the pick"):format(tostring(ConfigName(configID))))
        return
    end
    -- Marking the place is Gear Follows Talents' (the settle watch also runs
    -- for runes alone, which must not change how places swap).
    if by ~= "manager" and GearFollowLive() then playerPickedPlace = BuildPlaceKey(GetCurrentInstanceContext()) end
    if by == "manager" then
        if placeRunes then Runes.ApplyPlace(placeRunes, specID) end
        -- Auto-Swap leaves gear alone: Gear Follows Talents still wears the
        -- loadout's gear once its talents land (a gear channel that is on
        -- already equipped it, and a pick's own equip may be on its way).
        if placeGear and not Gen("gearEnabled") and GearFollowLive() and not KeystoneRunning()
            and GearNeedsSwap(placeGear) and not (requests.gear and requests.gear.value == placeGear) then
            Switch.Trace(true, ("gear follows: manager load, set %s"):format(tostring(placeGear)))
            local request = BeginRequest("gear", placeGear, ConfigName(configID) or EllesmereUI.L("talent loadout"))
            request.follow = true
            TryEquipSet(request)
        end
        return
    end
    local lo, users = API.FollowLoadout(by, configID)
    if not lo then
        if Switch.tracing then
            Switch.Trace(true, ("talents %s active (%s): %d loadouts use them, nothing follows"):format(
                tostring(ConfigName(configID)), tostring(by), users))
        end
        return
    end
    if KeystoneRunning() then return end
    if lo.runes and Runes.Live() then Runes.ApplyFor(specID, configID, lo.runes, lo.name) end
    if not (lo.gear and GearFollowLive()) then return end
    local needed = GearNeedsSwap(lo.gear)
    Switch.Trace(true, ("gear follows: loadout %s, set %s%s"):format(tostring(lo.name), tostring(lo.gear),
        needed and "" or " (already worn)"))
    if not needed then return end
    local request = BeginRequest("gear", lo.gear, lo.name or ConfigName(configID) or EllesmereUI.L("talent loadout"))
    request.follow = true
    TryEquipSet(request)
end

-- The baseline: the loadout active now is no change.
NoteActiveLoadout = function()
    if IS_FOREVER then return end
    local spec = GetCurrentSpecID()
    if not spec then return end
    local ok, configID = pcall(C_ClassTalents.GetLastSelectedSavedConfigID, spec)
    if ok and configID then lastActiveBySpec[spec] = configID end
    settleSpecID = spec
end

-- Once talents have settled (no load of ours in flight, no commit cast, no
-- unsaved edits), the selected saved loadout is compared with the last one
-- seen: a different one (opening the talent panel re-selects the same one),
-- or any after a spec change, is active now.
local settleQueued = false
local function SettleLoadout()
    settleQueued = false
    if not Runes.FollowLive() then return end
    local spec = GetCurrentSpecID()
    if not spec then return end
    local talent = requests.talent
    if (talent and talent.inFlight) or CommitCastRunning() then return end
    if HasStagedTalentChanges(C_ClassTalents.GetActiveConfigID()) == true then return end
    local okSel, configID = pcall(C_ClassTalents.GetLastSelectedSavedConfigID, spec)
    if not okSel or not configID then return end
    local specChanged = settleSpecID ~= nil and settleSpecID ~= spec
    if not specChanged and not Rules.IsRealChange(lastActiveBySpec, spec, configID) then
        lastActiveBySpec[spec] = configID
        settleSpecID = spec
        return
    end
    -- LastSelected moves before the commit lands, and stays moved when it
    -- fails: the loadout counts as active only once its talents are the
    -- active build (unknown or not yet: the next talent event looks again).
    local landed = Rules.LoadoutLanded(GetTalentSelection(configID), GetTalentSelection(C_ClassTalents.GetActiveConfigID()))
    if landed ~= true then return end
    local own = managerLoad and managerLoad.specID == spec and managerLoad or nil
    local by = Rules.ChangeSource({ specChanged = specChanged, configID = configID,
        managerConfigID = own and own.configID or nil })
    lastActiveBySpec[spec] = configID
    settleSpecID = spec
    if by == "manager" then managerLoad = nil end
    OnLoadoutActive(by, spec, configID, by == "manager" and own.placeGear or nil, by == "manager" and own.placeRunes or nil)
end
QueueLoadoutSettle = function()
    if settleQueued or not Runes.FollowLive() then return end
    settleQueued = true
    C_Timer.After(0, SettleLoadout)
end

-- Riding (WoW Forever only): a gear set worn while mounted in the open world
-- (riding trinkets and the like). It outranks the Open World default for as long as you are
-- mounted; on dismount that default comes back, or with none assigned the set
-- that was worn when the Riding set went on.
local ridingOn, ridingReturn

-- The gear set of the loadout that holds Riding (gear only).
local function RidingSet()
    local list = BucketList(SHARED_BUCKET)
    for i = 1, #list do
        local lo = list[i]
        if type(lo.acts) == "table" and lo.acts.riding and lo.gear then return lo.gear end
    end
end

-- The mount event is heard only while it can do something: the gear channel
-- on, and a loadout holding Riding (or its set worn, so a set deleted while
-- riding still comes off at the dismount).
local function RidingWatchWanted()
    if not IS_FOREVER then return false end
    if not (Gen("enabled") and Gen("gearEnabled")) then return false end
    return (ridingOn or RidingSet() ~= nil) and true or false
end

-- The Riding set, when it applies here and now. Notes the set it replaces.
local function RidingSetNow(ctx)
    if not IS_FOREVER or ctx.inInstance or not IsMounted() then return nil end
    local riding = RidingSet()
    if not riding then return nil end
    if not ridingOn and GearNeedsSwap(riding) then
        ridingReturn = nil
        local wanted = strtrim(tostring(riding)):lower()
        for _, setID in ipairs(GetEquipmentSetIDs() or NO_ENTRIES) do
            local name, _, _, isEquipped = C_EquipmentSet.GetEquipmentSetInfo(setID)
            if name and isEquipped and name:lower() ~= wanted then ridingReturn = name break end
        end
    end
    ridingOn = true
    return riding
end

-- Mounting and dismounting move the gear channel only: a talent request in
-- flight is left alone.
local function OnMountChanged()
    if not (Gen("enabled") and Gen("gearEnabled")) or KeystoneRunning() then return end
    local ctx = GetCurrentInstanceContext()
    if ctx.inInstance then
        ridingOn, ridingReturn = nil, nil
        return
    end
    local setName, source, key = RidingSetNow(ctx), "activity", "riding"
    if not setName then
        if not ridingOn or IsMounted() then return end
        setName, source, key = GetAssignedSetForContext(ctx)
        if not setName then setName, source, key = ridingReturn, "dismount", nil end
        ridingOn, ridingReturn = nil, nil
        -- A Riding set cleared while riding: nothing left to hear.
        UpdateRequestEvents()
    end
    if setName and GearNeedsSwap(setName) then
        local fromRiding = not ridingOn
        local function Equip()
            local request = BeginRequest("gear", setName, SourceLabel(ctx, source, key))
            request.fromRiding = fromRiding
            TryEquipSet(request)
        end
        if not Gen("askBeforeSwap") then return Equip() end
        -- Ask Before Swap: Yes counts only while you are still mounted (or
        -- still not), outside an instance and no key has started.
        local mounted = IsMounted() and true or false
        ShowSwapPrompt(ActivityLabel(mounted and "riding" or "world"), setName, nil, function()
            if (IsMounted() and true or false) ~= mounted or KeystoneRunning() then return end
            if GetCurrentInstanceContext().inInstance then return end
            Equip()
        end)
    end
end

-- gearOnly: a recheck after a WoW Forever spec group switch. It applies the
-- new group's gear and never switches talents again (no ping-pong, and a
-- switch you made yourself is never undone). confirmed: Ask Before Swap's Yes
-- (or the Yes that started this spec group switch).
local CheckAndSwap
local QueueAutoCheck -- forward: the one-per-frame automatic check, below

-- Per-boss raid loadouts (retail): whether any boss of a raid picks a saved
-- loadout (the places of every spec are one).
local function HasBossLoadouts(instanceID)
    local prefix = "rb:" .. instanceID .. ":"
    for act in pairs(EllesmereUI.CharData("places", false) or NO_ENTRIES) do
        if type(act) == "string" and act:sub(1, #prefix) == prefix and API.Saved.Place(act) then return true end
    end
    return false
end

-- A loadout's gear and talents, as the picker names it; another spec's
-- talents carry their spec's name.
local function LoadoutLabel(lo)
    local talent = lo.talent and TalentDisplayName(lo.talent)
    local spec = lo.talent and tonumber(lo.talent.specID)
    if talent and spec and spec ~= GetCurrentSpecID() then talent = talent .. " (" .. SpecName(spec) .. ")" end
    if lo.gear and talent then return lo.gear .. "  +  " .. talent end
    return lo.gear or talent or "?"
end

-- In a season raid whose bosses have loadouts (and no pick holds), the
-- bosses still alive decide: none needing anything does nothing, one loadout
-- for all of them goes the usual way (the pick holds it), several bring up
-- the picker. Returns true when the check is done with (nothing, picker),
-- false to go on with the usual swap.
local function RaidBossCheck(ctx, gearOnly)
    local instanceID = ctx.instanceID
    if IS_FOREVER or not ctx.inInstance or ActivityFor(ctx) ~= "raid" or not RB.IsSeasonRaid(instanceID) then return false end
    if raidPick and raidPick.instanceID == instanceID then return false end
    if not HasBossLoadouts(instanceID) then return false end
    -- Each boss's saved loadout, else the raid's Default, in any spec.
    local raidLo = LoadoutFor("raid")
    local function NeedOf(b)
        return Switch.PlaceOf(Rules.BossAct(instanceID, b.encounterID)) or raidLo
    end
    local killed, inRun = RB.Killed(instanceID, ctx.difficultyID)
    local choices = Rules.GroupChoices(Rules.AliveBosses(RB.Bosses(instanceID), killed, inRun), NeedOf)
    local path = Rules.BossPath(choices)
    if path == "none" then
        -- The journal not read yet: the raid's own loadout, as without bosses.
        return #RB.Bosses(instanceID) > 0
    end
    if path == "single" then
        raidPick = { instanceID = instanceID, lo = choices[1].lo }
        return false
    end
    if raidDismissed then return true end
    local gearOn, talentOn = Gen("gearEnabled"), Gen("talentEnabled")
    local list = {}
    for i, c in ipairs(choices) do
        local lo = c.lo
        local current = not (gearOn and GearNeedsSwap(lo.gear)) and not (talentOn and TalentNeedsSwap(lo.talent))
        list[i] = { label = LoadoutLabel(lo), detail = table.concat(c.names, "\n"), current = current }
    end
    local key, where = BuildAutoInstanceKey(ctx), ctx.name
    -- Combat closed it, or kept it from opening: ask again once combat ends.
    local function AfterCombat()
        CombatQueue.Defer("raidBossPicker", function()
            if AutomationLive() and key == BuildAutoInstanceKey(GetCurrentInstanceContext()) then QueueAutoCheck() end
        end)
    end
    local shown = RB.ShowPicker({
        title = EllesmereUI.L("Raid Loadout"),
        subtitle = where,
        choices = list,
        onPick = function(i)
            -- Still where (and on the spec) you were asked.
            if key ~= BuildAutoInstanceKey(GetCurrentInstanceContext()) then return end
            local lo = choices[i].lo
            raidPick = { instanceID = instanceID, lo = lo }
            -- Another spec's loadout: the click is the confirmation; Switch
            -- changes spec, its talents, runes and gear following.
            -- Any Auto-Swap mode: the whole loadout goes on.
            local talent = lo.talent
            local spec, talentID = talent and tonumber(talent.specID), talent and tonumber(talent.configID)
            if spec and spec ~= GetCurrentSpecID() and not Switch.TalentMissing(talentID) then
                local gear = lo.gear and not Switch.GearMissing(lo.gear) and lo.gear or nil
                local runes = type(lo.runes) == "table" and next(lo.runes) ~= nil and lo.runes or nil
                API.SwitchToTalentLoadout(spec, talentID, gear, runes)
                return
            end
            CheckAndSwap(gearOnly, true)
        end,
        onDismiss = function(why)
            if why == "combat" then AfterCombat() return end
            if why ~= "user" then return end
            raidDismissed = true
            Announce(EllesmereUI.Lf("Swap skipped for %s.", where))
        end,
    })
    if not shown then AfterCombat() end
    return true
end

-- Retail: a saved loadout's piece is missing only once the game's data has
-- loaded (at login or a reload the lists can still be empty): a talent
-- loadout no spec's list holds while some list holds any, a gear set the
-- ready Equipment Manager does not have. Unsure: not missing (the request's
-- own "not available yet" wait handles it).
function Switch.TalentMissing(configID)
    configID = tonumber(configID)
    if not configID or ConfigSpec(configID) ~= false then return false end
    for _, spec in ipairs(GetSpecList()) do
        local ok, ids = pcall(C_ClassTalents.GetConfigIDsBySpecID, spec.id)
        if ok and type(ids) == "table" and #ids > 0 then return true end
    end
    return false
end
function Switch.GearMissing(setName)
    return setName ~= nil and EquipmentCacheReady(true) and not GetSetInfoByName(setName) or false
end

-- Retail, a place check (owner 2026-12-09): the place's saved loadout, in
-- any spec, from the set and talents the channels assigned. A piece that no
-- longer exists is left out, with one warning per place visit. Another
-- spec's loadout brings up the spec prompt whatever the Auto-Swap mode
-- (its spec is the loadout's own, read past the channels): "spec", and Yes
-- switches spec, its talents, runes and gear following. Elsewhere another
-- spec's talents are left out (the open world, a confirmed check, the spec
-- not known yet). Returns Rules.EnterAction's answer (nil for a confirmed
-- check), then the set, talents and runes left, and the loadout (shaped).
function Switch.Enter(ctx, setName, talentStored, confirmed, pickedHere)
    local act = ActivityFor(ctx)
    local lo = act and not (ctx.inInstance and not ctx.instanceID) and PlaceLoadoutFor(ctx, act) or nil
    local loTalent, loGear = lo and lo.talent, lo and lo.gear
    local missing = {}
    if loTalent and Switch.TalentMissing(loTalent.configID) then
        missing[#missing + 1] = EllesmereUI.Lf("talent loadout %s", Bad(loTalent.name or loTalent.configID))
        loTalent, talentStored = nil, nil
    end
    if loGear and Switch.GearMissing(loGear) then
        missing[#missing + 1] = EllesmereUI.Lf("gear set %s", Bad(loGear))
        if setName == loGear then setName = nil end
        loGear = nil
    end
    local place = BuildPlaceKey(ctx)
    if #missing > 0 and Switch.missingWarned ~= place then
        Switch.missingWarned = place
        API.Say(EllesmereUI.Lf("Loadout %s is missing %s; the rest still swaps.", Hi(lo and lo.name or "?"),
            table.concat(missing, ", ")), "warning")
    end
    local loRunes = lo and type(lo.runes) == "table" and next(lo.runes) ~= nil and lo.runes or nil
    local runes = Gen("talentEnabled") and loRunes or nil
    local current = GetCurrentSpecID()
    local pickSpec = loTalent and tonumber(loTalent.specID) or nil
    local specFree = act == "world" or act == "riding"
    if pickSpec and pickSpec ~= current and (confirmed or specFree or not current) then
        talentStored, pickSpec = nil, nil
    end
    if confirmed then return nil, setName, talentStored, runes, lo end
    local differs = (setName and GearNeedsSwap(setName)) or (talentStored and TalentNeedsSwap(talentStored))
        or Runes.Differ(runes)
    local action = Rules.EnterAction({ hasPick = (setName or talentStored or runes or pickSpec) ~= nil,
        pickSpec = pickSpec, currentSpec = current, specFree = specFree, differs = differs and true or false,
        ask = Gen("askBeforeSwap"), pickedHere = pickedHere })
    if Switch.tracing then
        Switch.Trace(true, ("enter: loadout %s, its spec %s (now %s), runes %s, differs %s -> %s"):format(
            tostring(lo and lo.name), tostring(pickSpec), tostring(current), tostring(runes ~= nil),
            tostring(differs and true or false), action))
    end
    if action == "spec" then
        -- The whole loadout, whatever the channels: the prompt names it.
        local key = BuildAutoInstanceKey(ctx)
        local where = ctx.inInstance and ctx.name or ActivityLabel(act)
        local talentID = tonumber(loTalent.configID)
        ShowSwapPrompt(where, loGear, loTalent, function()
            -- Still where (and on the spec) you were asked.
            if key ~= BuildAutoInstanceKey(GetCurrentInstanceContext()) then return end
            API.SwitchToTalentLoadout(pickSpec, talentID, loGear, loRunes)
        end, SpecName(pickSpec), loRunes ~= nil, lo)
    end
    return action, setName, talentStored, runes, lo
end

CheckAndSwap = function(gearOnly, confirmed)
    if not Gen("enabled") then return end
    if KeystoneRunning() then return end -- gear and talents are locked mid-key
    local ctx = GetCurrentInstanceContext()
    -- The player picked a loadout of their own here (Gear Follows Talents):
    -- this check asks before undoing it, and what their pick started (its
    -- linked gear) keeps going until they answer.
    local pickedHere = not confirmed and playerPickedPlace ~= nil and playerPickedPlace == BuildPlaceKey(ctx)
    -- This check expresses new intent, including the absence of an assignment.
    -- Cancel an older request before resolving the new context.
    if pickedHere then CloseSwapPrompt() else CancelRequests() end
    -- A season raid with boss loadouts: the bosses still alive decide.
    if not confirmed and RaidBossCheck(ctx, gearOnly) then return end

    local setName, gearSource, gearKey, talentStored, talentSource, talentKey
    if Gen("gearEnabled") then setName, gearSource, gearKey = GetAssignedSetForContext(ctx) end
    if Gen("talentEnabled") and not gearOnly then talentStored, talentSource, talentKey = GetAssignedTalentForContext(ctx) end
    -- WoW Forever: after a spec group switch, a loadout's gear follows only
    -- while its talents are that group (or it has none): a loadout of the other
    -- group waits for its own switch, so a group you picked yourself keeps its gear.
    if gearOnly and IS_FOREVER and setName then
        local stored = GetAssignedTalentForContext(ctx)
        local group = stored and SpecGroupOf(GetTalentLoadoutFromStored(stored))
        if group and group ~= ActiveSpecGroup() then setName = nil end
    end
    -- WoW Forever: a talent assignment that switches spec groups brings the
    -- target group's gear: no gear is equipped now, and the group change
    -- re-runs the check, gear only, once the switch lands.
    local gearAfterSwitch
    if IS_FOREVER and talentStored then
        local target = SpecGroupOf(GetTalentLoadoutFromStored(talentStored))
        gearAfterSwitch = target ~= nil and target ~= ActiveSpecGroup()
    end
    -- Mounted in the open world, the Riding set stands in for the place's gear.
    if Gen("gearEnabled") and not gearAfterSwitch then
        local riding = RidingSetNow(ctx)
        if riding then setName, gearSource, gearKey = riding, "activity", "riding" end
    end
    if Switch.tracing then
        local act = ActivityFor(ctx)
        local held = act and LoadoutFor(act)
        Switch.Trace(true, ("check: %s, type %s, difficulty %s, id %s -> activity %s; loadout %s (talent %s, gear %s); applies: talent %s, gear %s; ask %s"):format(
            tostring(ctx.name), tostring(ctx.instanceType), tostring(ctx.difficultyID), tostring(ctx.instanceID),
            tostring(act), held and "found" or "none", tostring(held and held.talent and held.talent.name),
            tostring(held and held.gear), tostring(talentStored and TalentDisplayName(talentStored)),
            tostring(setName), tostring(Gen("askBeforeSwap"))))
    end
    -- Retail: the place's saved loadout, in any spec. Another spec's asks
    -- for a spec change whatever the Auto-Swap mode, and that is the check.
    local action, placeRunes, placeLo
    if not IS_FOREVER and not gearOnly then
        action, setName, talentStored, placeRunes, placeLo = Switch.Enter(ctx, setName, talentStored, confirmed, pickedHere)
        if action == "spec" then return end
    end
    -- Nothing assigned here: silent (most places have nothing assigned).
    if not setName and not talentStored and not placeRunes then return end

    -- Ask Before Swap, or a place check after the player's own pick here: a
    -- swap that would change something waits for a Yes, wherever it happens.
    -- After the player's pick, a swap that changes nothing does nothing.
    if not confirmed and (pickedHere or Gen("askBeforeSwap")) then
        local gearAsk = setName and not gearAfterSwitch and GearNeedsSwap(setName) and setName or nil
        local talentAsk = TalentNeedsSwap(talentStored) and talentStored or nil
        local runesAsk = Runes.Differ(placeRunes)
        -- Retail: Switch.Enter's answer (Rules.EnterAction), runes included.
        local mode = action or Rules.RecheckMode({ differs = (gearAsk or talentAsk) ~= nil,
            playerPickedHere = pickedHere, askBeforeSwap = Gen("askBeforeSwap") })
        if mode == "none" and pickedHere then return end
        if mode == "ask" then
            local key = BuildAutoInstanceKey(ctx)
            local where = ctx.inInstance and ctx.name
                or ActivityLabel((setName and gearKey == "riding") and "riding" or "world")
            ShowSwapPrompt(where, gearAsk, talentAsk, function()
                -- Still where (and on the spec) you were asked.
                if key ~= BuildAutoInstanceKey(GetCurrentInstanceContext()) then return end
                CheckAndSwap(gearOnly, true)
            end, nil, runesAsk, gearKey ~= "riding" and placeLo or nil)
            return
        end
    end

    if setName and not gearAfterSwitch then
        TryEquipSet(BeginRequest("gear", setName, SourceLabel(ctx, gearSource, gearKey)))
    end
    if talentStored then
        local request = BeginRequest("talent", StoreTalentLoadout(NormalizeTalentStored(talentStored)),
            SourceLabel(ctx, talentSource, talentKey))
        request.confirmed = confirmed
        -- The place's own set, which outranks the loadout's linked gear once
        -- the talents land (nil: the link's set follows), also while
        -- Auto-Swap leaves gear alone.
        request.placeGear = setName or (not IS_FOREVER and (GetAssignedSetForContext(ctx))) or nil
        -- The place's runes go on once its talents land (already on: now).
        if placeRunes and TalentNeedsSwap(talentStored) then request.placeRunes, placeRunes = placeRunes, nil end
        TryLoadTalentLoadout(request)
    end
    if placeRunes then Runes.ApplyPlace(placeRunes, GetCurrentSpecID()) end
end

-- One automatic check per frame: the latest request wins, and CancelRequests
-- (which bumps the serial) drops one still queued.
-- opts (WoW Forever group switches): gearOnly, confirmed.
local autoCheckQueued, autoCheckQueuedSerial, autoCheckKey, autoCheckOpts = false, nil, nil, nil
local function RunAutoCheck()
    autoCheckQueued = false
    local opts = autoCheckOpts or NO_ENTRIES
    if autoCheckQueuedSerial ~= autoCheckSerial or not AutomationLive() then return end
    if autoCheckKey ~= BuildAutoInstanceKey(GetCurrentInstanceContext()) then return end
    CheckAndSwap(opts.gearOnly, opts.confirmed)
end

QueueAutoCheck = function(opts)
    autoCheckSerial = autoCheckSerial + 1
    autoCheckQueuedSerial = autoCheckSerial
    autoCheckOpts = opts
    autoCheckKey = BuildAutoInstanceKey(GetCurrentInstanceContext())
    if not autoCheckQueued then
        autoCheckQueued = true
        C_Timer.After(0, RunAutoCheck)
    end
end

local function HandlePossibleInstanceEntry()
    local place = BuildPlaceKey(GetCurrentInstanceContext())
    Switch.Trace(true, ("entry: place %s (was %s), automation %s"):format(tostring(place),
        tostring(lastPlaceKey), tostring(AutomationLive())))
    if place == lastPlaceKey then return end
    lastPlaceKey = place
    playerPickedPlace = nil -- a new place: the player's pick no longer holds
    managerLoad = nil
    Switch.Drop("the place changed")
    Switch.missingWarned = nil -- a new visit warns again about a loadout's missing pieces
    lastSpecID = GetCurrentSpecID()
    ownSwitch = nil
    -- A raid boss pick, Not now and the session's kills end with the place
    -- (a new difficulty is a new place; the lock keeps the real kills).
    raidPick, raidDismissed = nil, nil
    if not IS_FOREVER then RB.ResetSession() end
    UpdateRequestEvents() -- the kill event follows the place
    -- Switched off, nothing runs.
    if not AutomationLive() then return end
    CancelRequests()
    if place then QueueAutoCheck() end
end

-- A gear swap ends once its set is worn or the swap's own event is in
-- (Rules.SwapVerdict); one the game says did not go through gets a line
-- naming what did not equip.
VerifyEquippedSet = function(request)
    if not RequestIsCurrent(request) or not request.verifying then return end
    local wanted = request.setName
    local setID, _, isEquipped, numItems, numEquipped, numLost = GetSetInfoByName(wanted)
    local verdict = Rules.SwapVerdict({ equipped = isEquipped, finished = request.swapFinished, result = request.swapResult })
    if verdict == "wait" then return end
    request.verifying = nil
    FinishRequest(request)
    if setID and verdict == "report" then
        local missing = (tonumber(numItems) or 0) - (tonumber(numEquipped) or 0)
        if missing <= 0 then
            Print(EllesmereUI.Lf("Gear set %s did not finish equipping.", Bad(wanted)))
        elseif numLost and numLost > 0 then
            Print(EllesmereUI.Lf("Gear set %1$s did not fully equip: %2$d item(s) missing (check your bank).", Bad(wanted), missing))
        else
            Print(EllesmereUI.Lf("Gear set %1$s did not fully equip: %2$d item(s) missing.", Bad(wanted), missing))
        end
    end
    RequestRefresh()
end

local function ResumeRequests(waitReason)
    for i = 1, #REQUEST_KINDS do
        local request = requests[REQUEST_KINDS[i]]
        if request and (not waitReason or request.waitReason == waitReason) then
            ScheduleRequest(request)
        end
    end
    Switch.WakeLanding()
end

-- -----------------------------------------------------------------------------
-- Loadouts: what the tab adds and deletes, and what it shows as missing
-- -----------------------------------------------------------------------------

local function SameTalent(a, b)
    if a == nil or b == nil then return a == b end
    return tonumber(a.configID) == tonumber(b.configID) and a.name == b.name
end

-- Adds a loadout to the current bucket for the activities in acts (a set).
-- An activity holds one loadout per bucket: one another loadout held moves
-- here, and a loadout left with none goes. A loadout with the same gear and
-- talents takes the activities instead of a second one. Returns true, or
-- false and why: "empty" (no gear and no talents), "noacts", "ridinggear"
-- (Riding needs a gear set), "nospec" or "nochar" (the character's data is
-- not readable yet).
local function AddToBucket(key, gear, talent, acts)
    local store = Store(true)
    local list = store[key]
    if type(list) ~= "table" then
        list = {}
        store[key] = list
    end
    for act in pairs(acts) do Rules.AssignPlace(list, act, gear, talent, SameTalent) end
end
local function AddLoadout(gear, talent, acts)
    if gear == nil and talent == nil then return false, "empty" end
    if type(acts) ~= "table" or not next(acts) then return false, "noacts" end
    if acts.riding and not gear then return false, "ridinggear" end
    local key = TalentBucket(talent) or BucketKey()
    if key == nil then return false, "nospec" end
    if not Store(true) then return false, "nochar" end
    -- WoW Forever: Riding is the gear set alone, in the shared bucket; the
    -- other activities go to the spec group, above anything shared.
    if IS_FOREVER and acts.riding then
        AddToBucket(SHARED_BUCKET, gear, nil, RIDING_ONLY)
        local rest
        for act in pairs(acts) do
            if act ~= "riding" then rest = rest or {}; rest[act] = true end
        end
        if not rest then return true, nil, SHARED_BUCKET end
        acts = rest
    end
    AddToBucket(key, gear, talent, acts)
    return true, nil, key
end
-- Deletes one loadout of a bucket, or the whole bucket (index nil); a bucket
-- left empty goes.
local function DeleteLoadouts(key, index)
    local store = Store(false)
    local list = store and store[key]
    if type(list) ~= "table" then return false end
    if index then
        if not list[index] then return false end
        table.remove(list, index)
        if #list > 0 then return true end
    end
    store[key] = nil
    return true
end

-- A saved gear set the Equipment Manager no longer has; nil while its sets
-- are still loading.
local function GearMissing(name)
    if not name then return false end
    if not EquipmentCacheReady(true) then return nil end
    return not SetExists(name)
end

-- A saved talent loadout its spec no longer has; nil while that is unknown.
local function TalentMissing(stored)
    stored = NormalizeTalentStored(stored)
    if not stored then return false end
    local configID = tonumber(stored.configID)
    if IS_FOREVER then
        local group = configID and -configID
        return not (group and group >= 1 and group <= SpecGroupCount())
    end
    local specID = tonumber(stored.specID)
    if not specID then return nil end
    local ok, ids = pcall(C_ClassTalents.GetConfigIDsBySpecID, specID)
    if not ok or type(ids) ~= "table" or #ids == 0 then return nil end
    for i = 1, #ids do
        if ids[i] == configID then return false end
    end
    -- One renamed or made again under the same name still loads (by name).
    if specID == GetCurrentSpecID() and GetTalentLoadoutFromStored(stored) then return false end
    return true
end

-- -----------------------------------------------------------------------------
-- Events
-- -----------------------------------------------------------------------------

local TALENT_CATALOG_EVENTS = {
    "TRAIT_CONFIG_UPDATED", "TRAIT_CONFIG_CREATED", "TRAIT_CONFIG_DELETED",
    "TRAIT_CONFIG_LIST_UPDATED", "ACTIVE_COMBAT_CONFIG_CHANGED", "SELECTED_LOADOUT_CHANGED",
}
local TALENT_REQUEST_EVENTS = { "PLAYER_TALENT_UPDATE", "TRAIT_NODE_CHANGED", "TRAIT_TREE_CHANGED" }
-- WoW Forever: the events a spec group switch fires, also watched while
-- automation is live (each stays on its own list above).
local FOREVER_GROUP_EVENTS = IS_FOREVER and { PLAYER_TALENT_UPDATE = true, ACTIVE_COMBAT_CONFIG_CHANGED = true } or {}
local TALENT_CAST_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED" }

local EVENT_HANDLERS = {}

EVENT_HANDLERS.PLAYER_ENTERING_WORLD = function(_, initialLogin, reloading)
    if initialLogin or reloading then
        -- Logging in or reloading is no entry: note where you are.
        CancelRequests()
        NoteCurrentPlace()
    else
        HandlePossibleInstanceEntry()
        ResumeRequests()
    end
    -- The old data still waits to become saved loadouts: past the login's own
    -- loading screen the talent lists are in.
    if Switch.migrating then API._MigrateSaved(not initialLogin) end
    RequestRefresh()
end

EVENT_HANDLERS.ZONE_CHANGED_NEW_AREA = function()
    HandlePossibleInstanceEntry()
    ResumeRequests("availability")
    RequestRefresh()
end

-- A delve's data can arrive after the zone events (retail): look again.
EVENT_HANDLERS.WALK_IN_DATA_UPDATE = function()
    HandlePossibleInstanceEntry()
end

EVENT_HANDLERS.CHALLENGE_MODE_START = function()
    CancelRequests()
end

-- Registered while automation is live in a season raid (retail). A kill
-- ends the pick and Not now; once out of combat the bosses still alive are
-- checked again (NoteKill holds the kill until the lock has it). A wipe does
-- nothing.
EVENT_HANDLERS.ENCOUNTER_END = function(_, encounterID, _, _, _, success)
    if issecretvalue(encounterID) or issecretvalue(success) or success ~= 1 then return end
    local ctx = GetCurrentInstanceContext()
    if not (ctx.inInstance and RB.IsSeasonRaid(ctx.instanceID)) then return end
    RB.NoteKill(ctx.instanceID, encounterID)
    raidPick, raidDismissed = nil, nil
    local key = BuildAutoInstanceKey(ctx)
    local function Recheck()
        if not AutomationLive() or key ~= BuildAutoInstanceKey(GetCurrentInstanceContext()) then return end
        QueueAutoCheck()
    end
    if InCombatLockdown() then CombatQueue.Defer("raidBossKill", Recheck) else Recheck() end
end

-- Loads a talent loadout the player picked on the tab (Switch): a pick of
-- the player's, so the place's own swap asks before undoing it.
function Switch.PlaceGear(placeGear)
    -- An offer from a place another spec holds: that place's gear too, in
    -- any Auto-Swap mode (the prompt or the picker named it, owner 2026-12-09).
    if placeGear and GearNeedsSwap(placeGear) then
        local gearRequest = BeginRequest("gear", placeGear, EllesmereUI.L("your pick"))
        gearRequest.manual = true
        TryEquipSet(gearRequest)
    end
    playerPickedPlace = BuildPlaceKey(GetCurrentInstanceContext())
end
-- The spec landed on the pick itself: no talent load, just its gear and runes.
function Switch.Applied(picked)
    Switch.landing = nil
    HideSpecChangeWarning()
    Switch.PlaceGear(picked.placeGear)
    Switch.Trace(true, ("spec landed on %s: no talent load, its gear follows"):format(tostring(ConfigName(picked.configID))))
    OnLoadoutActive("manager", picked.specID, picked.configID, picked.placeGear, picked.placeRunes)
    -- Seen here: the settle watch must not take the same loadout for a new
    -- one once its talents land, and send a second equip over this one.
    settleSpecID = picked.specID
end
function Switch.Load(specID, configID, placeGear, placeRunes, afterSpec)
    Switch.landing = nil
    Switch.PlaceGear(placeGear)
    local stored = StoreTalentLoadout({ configID = configID, name = ConfigName(configID), specID = specID })
    local request = BeginRequest("talent", stored, EllesmereUI.L("your pick"))
    request.manual = true
    request.placeGear, request.placeRunes, request.afterSpec = placeGear, placeRunes, afterSpec
    Switch.Trace(true, ("load %s (config %s, spec %s)"):format(tostring(stored.name), tostring(configID), tostring(specID)))
    TryLoadTalentLoadout(request)
end

-- A Switch pick whose spec has landed (Switch.landing) loads once the new
-- spec lists it and no commit is running: the new spec's talent list can lag
-- its spec event. The spec change can go on applying the spec's own last
-- loadout past that, and nothing reports its end: a load lost to it is sent
-- again on the talent events that follow (Switch.Resend).
function Switch.LandCheck()
    Switch.landQueued = nil
    local picked = Switch.landing
    if not picked then return end
    if InCombatLockdown() then CombatQueue.Defer("talentSwitch", Switch.LandCheck) return end
    local listed = GetTalentLoadoutInfoByID(picked.configID) ~= nil
    local settled = not (CommitCastRunning() or (ns.Folio and ns.Folio.applying))
    local step = Rules.SwitchLoadStep({
        listed = listed, settled = settled, listLoaded = picked.listLoaded,
        specChanged = GetCurrentSpecID() ~= picked.specID,
    })
    Switch.Trace(true, ("wait for the new spec: listed %s, settled %s, list loaded %s -> %s"):format(
        tostring(listed), tostring(settled), tostring(picked.listLoaded), step))
    if step == "load" then
        Switch.Load(picked.specID, picked.configID, picked.placeGear, picked.placeRunes, true)
    elseif step == "drop" then
        Switch.landing = nil
        UpdateRequestEvents()
        HideSpecChangeWarning("talents")
    end
end
-- The spec landing and every event after it (UpdateRequestEvents) look
-- again next frame, once a frame.
function Switch.WakeLanding()
    if Switch.landQueued or not Switch.landing then return end
    Switch.landQueued = true
    C_Timer.After(0, Switch.LandCheck)
end
function Switch.Land(picked)
    Switch.landing = picked
    Switch.WakeLanding()
end
-- Ends a Switch still on its way to another spec: it never loads its pick on
-- a later spec change.
function Switch.Drop(why)
    if not (Switch.pending or Switch.landing) then return end
    Switch.Trace(true, "spec change dropped: " .. why)
    Switch.pending, Switch.landing = nil, nil
    UpdateRequestEvents()
    HideSpecChangeWarning()
end

-- Registered for the player only. It also fires without a spec change
-- (entering an arena, for one): only a new spec ID counts, so a spec event
-- that lands before the zone events of an entry never swallows the entry.
local function OnSpecChanged()
    -- Gear Follows Talents keeps its own spec sighting; queued first, so it
    -- lands before a re-swap's check. A spec change of the player's marks the
    -- place now, so that check asks before undoing it even while the new
    -- spec's loadout is still settling.
    if GearFollowLive() and settleSpecID and GetCurrentSpecID() ~= settleSpecID then
        playerPickedPlace = BuildPlaceKey(GetCurrentInstanceContext())
    end
    QueueLoadoutSettle()
    Switch.WakeLanding()
    local specID = GetCurrentSpecID()
    -- The tab's Switch changed spec to reach a loadout: load it now (after
    -- combat, if it began), and skip the re-swap, which would undo the pick.
    -- Read before the engine's own spec sighting, which may be stale or
    -- unset while nothing is automated. Another spec landing drops it.
    local picked = Switch.pending
    local step = picked and Rules.SwitchOnSpec({ fromSpecID = picked.fromSpecID,
        targetSpecID = picked.specID, currentSpecID = specID })
    if picked then
        Switch.Trace(true, ("spec event: now %s (from %s, want %s) -> %s"):format(tostring(specID),
            tostring(picked.fromSpecID), tostring(picked.specID), tostring(step)))
    end
    if step and step ~= "wait" then
        Switch.pending = nil
        UpdateRequestEvents()
        if Rules.SpecLandPanel(step) ~= "talents" then HideSpecChangeWarning("spec") end
    end
    if step == "load" then
        lastSpecID = specID
        raidPick, raidDismissed = nil, nil
        CancelRequests()
        -- The spec's own selected loadout is the pick: skip the wait and the
        -- load, and equip its gear now.
        local okSel, selNow = pcall(C_ClassTalents.GetLastSelectedSavedConfigID, picked.specID)
        if Rules.PickAlreadySelected({ selectedConfigID = okSel and selNow or nil, targetConfigID = picked.configID }) then
            Switch.Applied(picked)
            UpdateRequestEvents()
            RequestRefresh()
            return
        end
        -- The panel goes on to Changing Talents and stays up until the pick's
        -- load ends: its own cast, or none (the load can land without one).
        ShowSpecChangeWarning("talents", ConfigName(picked.configID))
        Switch.Land(picked)
        UpdateRequestEvents()
        RequestRefresh()
        return
    end
    if specID == lastSpecID then return end
    local known = lastSpecID ~= nil
    lastSpecID = specID
    if not known then return end
    -- A new spec has its own loadouts: a raid boss pick or Not now no longer holds.
    raidPick, raidDismissed = nil, nil
    -- WoW Forever: the module's own group switch just landed.
    local own = IS_FOREVER and ownSwitch and ownSwitch.group == ActiveSpecGroup() and ownSwitch or nil
    ownSwitch = nil
    CancelRequests()
    local ctx = GetCurrentInstanceContext()
    if own then
        -- Its gear follows, without another switch.
        lastPlaceKey = BuildPlaceKey(ctx)
        QueueAutoCheck({ gearOnly = true, confirmed = own.confirmed })
    elseif AutomationLive() and Gen("specSwap") and (ctx.inInstance or IS_FOREVER) then
        -- Re-run the swap for the new spec; it covers this place too. On
        -- WoW Forever a group you switched to yourself is never switched
        -- back, and a loadout's gear follows only while it is that group's.
        lastPlaceKey = BuildPlaceKey(ctx)
        QueueAutoCheck(IS_FOREVER and { gearOnly = true } or nil)
    end
    RequestRefresh()
end
EVENT_HANDLERS.PLAYER_SPECIALIZATION_CHANGED = OnSpecChanged

-- Registered only while a talent load is in flight, or Switch's spec change
-- is. A spec change whose cast has not started by now never will; one casting
-- has its own failure event.
EVENT_HANDLERS.PLAYER_REGEN_DISABLED = function()
    HideSpecChangeWarning()
    if Switch.pending and not Switch.pending.castGUID then Switch.Drop("combat started before its cast") end
    local request = requests.talent
    if not (request and request.inFlight) or request.casting or request.callingLoad then return end
    if not request.commitCastGUID then
        -- Blizzard's queued load can refuse without a word; one that never
        -- started its commit cast by the time combat starts did not happen.
        Announce(EllesmereUI.Lf("Talent loadout %s did not load.", Bad(request.loadoutName)))
        FinishRequest(request)
    else
        CheckTalentCompletion(request, true)
    end
end

EVENT_HANDLERS.PLAYER_MOUNT_DISPLAY_CHANGED = OnMountChanged

EVENT_HANDLERS.PLAYER_STOPPED_MOVING = function()
    ResumeRequests("availability")
    Switch.NoteTalentEvent()
end
EVENT_HANDLERS.PLAYER_UPDATE_RESTING = EVENT_HANDLERS.PLAYER_STOPPED_MOVING
-- A channel's end is its own event (a cast's is UNIT_SPELLCAST_STOP, below).
EVENT_HANDLERS.UNIT_SPELLCAST_CHANNEL_STOP = EVENT_HANDLERS.PLAYER_STOPPED_MOVING

EVENT_HANDLERS.ADDON_RESTRICTION_STATE_CHANGED = function(_, restriction, state)
    -- Only the lift of the restriction the talent swap waits on resumes it.
    -- The probe reads false during this dispatch, so the re-check runs next
    -- frame.
    local request = requests.talent
    if not request or issecretvalue(restriction) or issecretvalue(state) then return end
    if request.waitReason == "restricted" and state == Enum.AddOnRestrictionState.Inactive
        and restriction == Enum.AddOnRestrictionType[request.restriction] then
        ScheduleRequest(request)
    end
end

EVENT_HANDLERS.PLAYER_ALIVE = function()
    -- PLAYER_ALIVE also fires on release, when you are still a ghost.
    if not UnitIsDeadOrGhost("player") then ResumeRequests("alive") end
end
EVENT_HANDLERS.PLAYER_UNGHOST = EVENT_HANDLERS.PLAYER_ALIVE

EVENT_HANDLERS.CONFIG_COMMIT_FAILED = function(_, configID)
    TalentCommitFailed(requests.talent, configID)
    Switch.WakeLanding() -- a rune commit it waited on may be the one
end
-- The spells a talent or spec change brings are in: the last event of one.
EVENT_HANDLERS.SPELLS_CHANGED = function()
    Switch.WakeLanding()
    Switch.NoteTalentEvent()
    local request = requests.talent
    if request and request.waitReason == "availability" then ScheduleRequest(request) end
end
-- The game's own word that a spec change did not happen.
EVENT_HANDLERS.SPECIALIZATION_CHANGE_CAST_FAILED = function()
    if not Switch.pending then return end
    Switch.Drop("the game says its cast failed")
    Print(EllesmereUI.L("Specialization change cancelled."))
end

local function OnTalentTreeEvent()
    local request = requests.talent
    if request and request.inFlight then ScheduleRequest(request, true) end
end
EVENT_HANDLERS.PLAYER_TALENT_UPDATE = function()
    OnTalentTreeEvent()
    Switch.NoteTalentEvent()
end
EVENT_HANDLERS.TRAIT_NODE_CHANGED = OnTalentTreeEvent
EVENT_HANDLERS.TRAIT_TREE_CHANGED = OnTalentTreeEvent
-- WoW Forever: a spec group switch (ours or yours) is a spec change. It also
-- fires ACTIVE_COMBAT_CONFIG_CHANGED, handled with the catalog events.
if IS_FOREVER then
    local function OnForeverTalentEvent()
        OnTalentTreeEvent()
        OnSpecChanged()
    end
    EVENT_HANDLERS.PLAYER_TALENT_UPDATE = OnForeverTalentEvent
end

-- Player casts: the talent commit cast, and the end of any cast an
-- availability wait (gear held by a cast) is waiting on.
-- The tab's spec change: the game says whether a spell is one; where it
-- cannot, it is the first player cast to start once SetSpecialization was
-- called. Its failure drops the pending switch.
function Switch.CastEvent(event, unit, castGUID, spellID)
    if not Switch.pending or issecretvalue(unit) or issecretvalue(castGUID) or unit ~= "player" then return end
    local specCast
    if IsSpecializationActivateSpell and not issecretvalue(spellID) and spellID then
        specCast = IsSpecializationActivateSpell(spellID) and true or false
    end
    local step = Rules.SwitchCastStep({ event = event, castGUID = castGUID, specCast = specCast,
        pendingGUID = Switch.pending.castGUID })
    if step ~= "none" then Switch.Trace(true, ("spec cast %s -> %s"):format(event, step)) end
    if step == "track" then
        Switch.pending.castGUID = castGUID
        ShowSpecChangeWarning("spec", EllesmereUI.Lf("%s, then %s", SpecName(Switch.pending.specID),
            ConfigName(Switch.pending.configID) or "?"))
    elseif step == "drop" then
        Switch.Drop("its cast failed")
        Print(EllesmereUI.L("Specialization change cancelled."))
    end
end

local function OnCastEvent(event, unit, castGUID, spellID)
    Switch.CastEvent(event, unit, castGUID, spellID)
    TalentCastEvent(event, unit, castGUID, spellID)
    if event == "UNIT_SPELLCAST_STOP" then
        ResumeRequests("availability")
        Switch.NoteTalentEvent()
    end
    -- A talent commit cast ended: the loadout it applied may be active now.
    if (event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_SUCCEEDED") and not issecretvalue(spellID)
        and spellID == Constants.TraitConsts.COMMIT_COMBAT_TRAIT_CONFIG_CHANGES_SPELL_ID then
        QueueLoadoutSettle()
    end
end
for i = 1, #TALENT_CAST_EVENTS do EVENT_HANDLERS[TALENT_CAST_EVENTS[i]] = OnCastEvent end

EVENT_HANDLERS.EQUIPMENT_SWAP_FINISHED = function(_, result, setID)
    local request = requests.gear
    if not (request and request.verifying) or issecretvalue(setID) or issecretvalue(result) then return end
    -- Any finished swap settles the verify: ours with the game's result, or
    -- another set's that took over (the check reports what did not equip).
    request.swapFinished = true
    request.swapResult = result and (setID == nil or setID == request.setID) or false
    ScheduleRequest(request, true)
end

-- Combat and resurrection waits have their own wake-up event.
local function OnGearChange()
    local request = requests.gear
    if request and (request.verifying or request.waitReason == "catalog" or request.waitReason == "availability") then
        ScheduleRequest(request)
    end
end
EVENT_HANDLERS.BAG_UPDATE_DELAYED = OnGearChange
EVENT_HANDLERS.PLAYER_EQUIPMENT_CHANGED = OnGearChange
EVENT_HANDLERS.EQUIPMENT_SETS_CHANGED = function()
    OnGearChange()
    RequestRefresh()
end

-- Runes are no longer recorded when the player changes them (owner
-- 2026-12-09): a saved loadout's runes change only through its Save, Update
-- or Edit.
local function OnTalentCatalog(event, configID)
    -- A deleted loadout's gear link and runes go with it; the list's reload
    -- sweeps any the game deleted while the event was not heard.
    if event == "TRAIT_CONFIG_DELETED" and not issecretvalue(configID) then
        local store = TalentGearStore(false)
        if store and configID then store[configID] = nil end
        local runes = Runes.Store(false)
        if runes and configID then runes[configID] = nil end
    elseif event == "TRAIT_CONFIG_LIST_UPDATED" then
        PruneTalentGear()
    end
    QueueLoadoutSettle()
    if Switch.landing and event == "TRAIT_CONFIG_LIST_UPDATED" then Switch.landing.listLoaded = true end
    Switch.WakeLanding()
    Switch.NoteTalentEvent()
    if Switch.migrating and event == "TRAIT_CONFIG_LIST_UPDATED" then API._MigrateSaved(true) end
    local request = requests.talent
    if request then
        if event == "TRAIT_CONFIG_UPDATED" and request.inFlight then
            TalentCommitUpdated(request, configID)
        elseif event == "TRAIT_CONFIG_DELETED" and not issecretvalue(configID) and configID == request.configID then
            FinishRequest(request)
        elseif request.inFlight then
            ScheduleRequest(request, true)
        elseif request.waitReason == "catalog" or request.waitReason == "availability" then
            ScheduleRequest(request)
        end
    end
    RequestRefresh()
    if IS_FOREVER and event == "ACTIVE_COMBAT_CONFIG_CHANGED" then OnSpecChanged() end
end
for i = 1, #TALENT_CATALOG_EVENTS do EVENT_HANDLERS[TALENT_CATALOG_EVENTS[i]] = OnTalentCatalog end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    if Switch.tracing then Switch.TraceEvent(event, ...) end
    local handler = EVENT_HANDLERS[event]
    if handler then handler(event, ...) end
end)

local registeredEvents = {}
local function SetEventState(event, wanted, playerOnly)
    wanted = wanted and true or false
    if (registeredEvents[event] or false) == wanted then return end
    registeredEvents[event] = wanted or nil
    if not wanted then
        eventFrame:UnregisterEvent(event)
    elseif playerOnly then
        eventFrame:RegisterUnitEvent(event, "player")
    else
        eventFrame:RegisterEvent(event)
    end
end

-- Each event is registered only for the phase that uses it.
UpdateRequestEvents = function()
    local gear, talent = requests.gear, requests.talent
    -- Context: live automation or a pending swap. Coming back on, they start
    -- from where you are, so the next zone event compares against a current
    -- place. The open page needs no zone event (it shows no place), only the
    -- spec: its talent list and its first card are your spec's.
    local context = AutomationLive() or gear or talent
    local specWatch = context or pageShown
    if context and not Switch.contextOn then NoteCurrentPlace() end
    Switch.contextOn = context and true or false
    local landing, migrating = Switch.landing, Switch.migrating
    SetEventState("PLAYER_ENTERING_WORLD", context or migrating)
    SetEventState("ZONE_CHANGED_NEW_AREA", context)
    SetEventState("CHALLENGE_MODE_START", context)
    SetEventState("WALK_IN_DATA_UPDATE", not IS_FOREVER and context)
    -- Raid boss kills: live automation in a season raid (retail).
    local here = not IS_FOREVER and AutomationLive() and GetCurrentInstanceContext()
    SetEventState("ENCOUNTER_END", here and here.inInstance and here.instanceType == "raid" and RB.IsSeasonRaid(here.instanceID) or false)
    SetEventState("PLAYER_MOUNT_DISPLAY_CHANGED", RidingWatchWanted())
    -- Gear Follows Talents: the spec, the talent catalog and the commit
    -- cast's end, while it can act (GearFollowLive).
    local follow = Runes.FollowLive()
    -- The watch turning on (a saved loadout edited or migrated, a toggle):
    -- the loadout active now is the baseline, not a change to follow.
    if follow and not Runes.followOn then NoteActiveLoadout() end
    Runes.followOn = follow
    SetEventState("PLAYER_SPECIALIZATION_CHANGED", specWatch or follow or Switch.pending or landing, true)
    -- Catalogs: a request on that channel, or the open page.
    SetEventState("EQUIPMENT_SETS_CHANGED", gear or pageShown)
    for i = 1, #TALENT_CATALOG_EVENTS do
        local event = TALENT_CATALOG_EVENTS[i]
        SetEventState(event, talent or pageShown or follow or landing
            or (migrating and event == "TRAIT_CONFIG_LIST_UPDATED") or (FOREVER_GROUP_EVENTS[event] and specWatch))
    end
    -- Gear: while a swap is verified, or waits on the catalog or availability.
    local gearWait = gear and (gear.verifying or gear.waitReason == "catalog" or gear.waitReason == "availability")
    SetEventState("EQUIPMENT_SWAP_FINISHED", gear and gear.verifying)
    SetEventState("BAG_UPDATE_DELAYED", gearWait)
    SetEventState("PLAYER_EQUIPMENT_CHANGED", gearWait)
    -- Talents: while a load is in flight.
    local inFlight = talent and talent.inFlight
    for i = 1, #TALENT_REQUEST_EVENTS do
        local event = TALENT_REQUEST_EVENTS[i]
        SetEventState(event, inFlight or (FOREVER_GROUP_EVENTS[event] and specWatch))
    end
    SetEventState("PLAYER_REGEN_DISABLED", inFlight or Switch.pending)
    SetEventState("CONFIG_COMMIT_FAILED", inFlight or landing)
    SetEventState("SPECIALIZATION_CHANGE_CAST_FAILED", Switch.pending)
    -- What talents wait on: a load the game has yet to start, a Switch pick
    -- waiting for its new spec, talents that cannot change yet (retail).
    SetEventState("SPELLS_CHANGED", not IS_FOREVER and (inFlight or landing
        or (talent and talent.waitReason == "availability")))
    -- Availability waits, and a Switch pick waiting for its new spec, wake on
    -- movement, resting and the end of a cast or a channel.
    local availability = landing or (gear and gear.waitReason == "availability")
        or (talent and talent.waitReason == "availability")
    for i = 1, #TALENT_CAST_EVENTS do
        local event = TALENT_CAST_EVENTS[i]
        SetEventState(event, inFlight or (availability and event == "UNIT_SPELLCAST_STOP")
            or (follow and (event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_SUCCEEDED"))
            or (Switch.pending and (event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_FAILED"
                or event == "UNIT_SPELLCAST_INTERRUPTED")), true)
    end
    SetEventState("UNIT_SPELLCAST_CHANNEL_STOP", availability, true)
    SetEventState("PLAYER_STOPPED_MOVING", availability or inFlight)
    SetEventState("PLAYER_UPDATE_RESTING", availability)
    SetEventState("ADDON_RESTRICTION_STATE_CHANGED", talent and talent.waitReason == "restricted")
    local alive = (gear and gear.waitReason == "alive") or (talent and talent.waitReason == "alive")
    SetEventState("PLAYER_ALIVE", alive)
    SetEventState("PLAYER_UNGHOST", alive)
end

-- /elm opens the tab, one frame later so the panel build stays out of the
-- chat edit box's execution; the tab is selected once the page is up.
local function OpenSettingsPage()
    if InCombatLockdown() then
        EllesmereUI.PrintError(EllesmereUI.L("Cannot open options during combat."))
        return
    end
    EllesmereUI:ShowModule(ADDON_NAME)
    C_Timer.After(0, function()
        if EllesmereUI:GetActiveModule() == ADDON_NAME and EllesmereUI:GetActivePage() ~= PAGE_NAME then
            EllesmereUI:SelectPage(PAGE_NAME)
        end
    end)
end
SLASH_EUILOADOUTMANAGER1 = "/elm"
-- /elm save: what the talent screen's Save Loadout button does
-- (API.PromptSaveLoadout, EUI_AuraBuffReminders_SaveLoadoutButton.lua).
-- Previews (retail, owner 2026-12-07): the real windows, with what applies
-- here (or sample rows where nothing does); a choice only says what it would
-- have done, nothing swaps.
function Switch.PreviewRaid()
    local ctx = GetCurrentInstanceContext()
    local instanceID = ctx.inInstance and RB.IsSeasonRaid(ctx.instanceID) and ctx.instanceID or nil
    if not instanceID then
        local raids = RB.SeasonRaids()
        instanceID = raids[1] and raids[1].id
    end
    local list = {}
    if instanceID then
        local raidLo = LoadoutFor("raid")
        local choices = Rules.GroupChoices(RB.Bosses(instanceID), function(b)
            return Switch.PlaceOf(Rules.BossAct(instanceID, b.encounterID)) or raidLo
        end)
        local gearOn, talentOn = Gen("gearEnabled"), Gen("talentEnabled")
        for i, c in ipairs(choices) do
            local lo = c.lo
            list[i] = { label = LoadoutLabel(lo), detail = table.concat(c.names, "\n"),
                current = not (gearOn and GearNeedsSwap(lo.gear)) and not (talentOn and TalentNeedsSwap(lo.talent)) }
        end
    end
    -- The picker shows with two or more choices: fewer get sample rows.
    if #list < 2 then
        list = {
            { label = EllesmereUI.L("Sample gear") .. "  +  " .. EllesmereUI.L("Sample talents"),
                detail = EllesmereUI.L("Boss one") .. "\n" .. EllesmereUI.L("Boss two") },
            { label = EllesmereUI.L("Other gear") .. "  +  " .. EllesmereUI.L("Other talents"),
                detail = EllesmereUI.L("Boss three"), current = true },
        }
    end
    local shown = RB.ShowPicker({
        title = EllesmereUI.L("Raid Loadout") .. " (" .. EllesmereUI.L("preview") .. ")",
        subtitle = instanceID and InstanceName(instanceID) or EllesmereUI.L("Raid"),
        choices = list,
        onPick = function(i) Print(EllesmereUI.Lf("Preview: would load %s.", Hi(list[i].label))) end,
        onDismiss = function(why)
            if why == "user" then Print(EllesmereUI.L("Preview: Not now.")) end
        end,
    })
    if not shown then Print(EllesmereUI.L("Cannot preview in combat.")) end
end

function Switch.PreviewSwap()
    if InCombatLockdown() then return Print(EllesmereUI.L("Cannot preview in combat.")) end
    local ctx = GetCurrentInstanceContext()
    local act = ActivityFor(ctx)
    local where = ctx.inInstance and ctx.name or ActivityLabel(act or "world")
    -- The place's saved loadout (any spec), else the first saved one.
    local lo = act and PlaceLoadoutFor(ctx, act) or Switch.Shape((API.Saved.List() or NO_ENTRIES)[1])
    local gear, talent = lo and lo.gear, lo and lo.talent
    local spec = talent and tonumber(talent.specID)
    local specName = spec and spec ~= GetCurrentSpecID() and SpecName(spec) or nil
    if not gear and not talent then
        gear, talent = EllesmereUI.L("Sample gear"), { name = EllesmereUI.L("Sample talents") }
    end
    ShowSwapPrompt(where .. " (" .. EllesmereUI.L("preview") .. ")", gear, talent, function()
        Print(EllesmereUI.L("Preview: would swap now."))
    end, specName, nil, lo)
end

SlashCmdList.EUILOADOUTMANAGER = function(msg)
    local command = Rules.SlashCommand(msg)
    if not IS_FOREVER and command == "trace" then
        Switch.tracing = not Switch.tracing
        print("|cff0cd29fELM trace|r " .. (Switch.tracing and "on" or "off") .. " (/elm trace copy: copy it)")
        return
    end
    if not IS_FOREVER and command == "trace copy" then return Switch.CopyTrace() end
    if not IS_FOREVER and command == "save" and API.PromptSaveLoadout then
        API.PromptSaveLoadout()
        return
    end
    if not IS_FOREVER and command == "preview raid" then return Switch.PreviewRaid() end
    if not IS_FOREVER and command == "preview swap" then return Switch.PreviewSwap() end
    if not IS_FOREVER and command == "preview help" then
        return Print(EllesmereUI.L("Previews: /elm preview raid, /elm preview swap"))
    end
    -- /elm tour: the page, then its guided tour (the options' ns.LoadoutTour,
    -- on this namespace once the options load; it starts once the page is up).
    if command == "tour" then
        C_Timer.After(0, function()
            OpenSettingsPage()
            if ns.LoadoutTour and not InCombatLockdown() then ns.LoadoutTour.Start(true) end
        end)
        return
    end
    C_Timer.After(0, OpenSettingsPage)
end

-- -----------------------------------------------------------------------------
-- ns.Loadouts: everything the tab drives
-- -----------------------------------------------------------------------------

-- The GENERAL settings as the tab reads and writes them (account-wide).
local DB_VIEW = setmetatable({}, {
    __index = function(_, key) return Gen(key) end,
    __newindex = function(_, key, value) SetGen(key, value) end,
})
function API.DB() return DB_VIEW end

-- The tab reports when it is on screen: the catalog and spec events that
-- keep its pickers and cards live are registered only then, or for a pending swap.
function API.SetPageShown(shown)
    shown = shown and true or false
    if pageShown == shown then return end
    pageShown = shown
    if shown and Switch.migrating then API._MigrateSaved(true) end
    UpdateRequestEvents()
end

-- Listings
function API.GetSpecList() return GetSpecList() end
function API.SpecName(specID) return SpecName(specID) end
function API.GetCurrentSpecID() return GetCurrentSpecID() end
function API.BucketKey() return BucketKey() end
function API.ListEquipmentSets() return ListEquipmentSetsDetailed() end
function API.ListTalentLoadouts() return ListTalentLoadouts() end
function API.StoreTalentLoadout(loadout) return StoreTalentLoadout(loadout) end
function API.TalentDisplayName(stored) return TalentDisplayName(stored) end
function API.ActivityLabel(key) return ActivityLabel(key) end
function API.ActivityOrder() return ACTIVITY_ORDER end
-- Every bucket's loadouts, read only: { [bucket] = { loadout, ... } }.
function API.Buckets()
    local store = Store(false)
    return type(store) == "table" and store or NO_ENTRIES
end
-- The current bucket's loadout holding an activity, or nil.
-- The loadout adding would take an activity from: the one holding it in the
-- bucket the new loadout lands in. talentKey: the picked talents' configID
-- (WoW Forever files a loadout under its talents' spec group).
function API.HolderOf(act, talentKey)
    if not act then return nil end
    local key = BucketKey()
    if IS_FOREVER then
        local id = tonumber(talentKey)
        key = act == "riding" and SHARED_BUCKET or (id and id < 0 and id) or key
    end
    return HeldIn(key, act)
end
function API.GearMissing(name) return GearMissing(name) end
function API.TalentMissing(stored) return TalentMissing(stored) end

-- This season's Mythic+ dungeons, { id = instance ID, name } in name order,
-- from the game's own season list, kept once it answers; until then the
-- Talent Reminders zone list's dungeons stand in.
local seasonDungeons
function API.SeasonDungeons()
    if seasonDungeons then return seasonDungeons end
    local list, seen = {}, {}
    local ok, maps = pcall(C_ChallengeMode.GetMapTable)
    local fromGame = ok and type(maps) == "table" and #maps > 0
    if fromGame then
        for _, mapID in ipairs(maps) do
            local okInfo, _, _, _, _, _, instanceID = pcall(C_ChallengeMode.GetMapUIInfo, mapID)
            if okInfo and type(instanceID) == "number" and not seen[instanceID] then
                seen[instanceID] = true
                list[#list + 1] = { id = instanceID, name = InstanceName(instanceID) }
            end
        end
    end
    if #list == 0 then
        fromGame = false
        for _, z in ipairs(_G._EABR_TALENT_REMINDER_ZONES or NO_ENTRIES) do
            if z.type == "dungeon" and z.instanceID and not seen[z.instanceID] then
                seen[z.instanceID] = true
                list[#list + 1] = { id = z.instanceID, name = InstanceName(z.instanceID) }
            end
        end
    end
    table.sort(list, ByNameLowerAsc)
    if fromGame then seasonDungeons = list end
    return list
end

-- The arenas (kind "arena") or battlegrounds ("pvp") of the Talent Reminders
-- zone list, { id = instance ID, name } in name order, by the game's names;
-- kept once every name has loaded.
local pvpMaps = {}
function API.PvpMaps(kind)
    if pvpMaps[kind] then return pvpMaps[kind] end
    local list, named = {}, true
    for _, z in ipairs(_G._EABR_TALENT_REMINDER_ZONES or NO_ENTRIES) do
        if z.type == kind and z.instanceID then
            local name = GetRealZoneText(z.instanceID)
            if not name or name == "" then named = false end
            list[#list + 1] = { id = z.instanceID, name = InstanceName(z.instanceID) }
        end
    end
    table.sort(list, ByNameLowerAsc)
    if named then pvpMaps[kind] = list end
    return list
end

-- This season's raids ({ id, name }) and a raid's bosses ({ encounterID,
-- name } in journal order, empty until the journal answers); retail only.
function API.SeasonRaids() return IS_FOREVER and NO_ENTRIES or RB.SeasonRaids() end
function API.RaidBosses(instanceID) return IS_FOREVER and NO_ENTRIES or RB.Bosses(instanceID) end
function API.BossAct(instanceID, encounterID) return Rules.BossAct(instanceID, encounterID) end
function API.IsBossAct(key) return Rules.ParseBossAct(key) ~= nil end

-- The activity of where you are (nil for none), Talent Reminders' read of a
-- place too: one context read per frame (GetTime() is fixed within a frame).
local pageCtx, pageCtxStamp = {}, nil
function API.Activity()
    local now = GetTime()
    if pageCtxStamp ~= now then
        pageCtxStamp = now
        ReadContext(pageCtx)
    end
    return (not pageCtx.inInstance or pageCtx.instanceID) and ActivityFor(pageCtx) or nil
end

-- An edit is new intent: an automatic swap in flight ends, and a Riding
-- loadout added or deleted turns the mount event on or off.
local function Edited()
    raidPick = nil -- the picked loadout may have changed or gone
    CancelRequests()
    UpdateRequestEvents()
end
-- The saved loadouts' writes end the same way (EUI_AuraBuffReminders_SavedLoadouts.lua).
API._Edited = Edited
function API.AddLoadout(gear, talent, acts)
    local ok, why, key = AddLoadout(gear, talent, acts)
    if ok then Edited() end
    return ok, why, key
end
-- The default a place falls back to (retail; a raid boss: the season
-- raids' "raid").
function API.DefaultKeyOf(act)
    if Rules.ParseBossAct(act) then return "raid" end
    return Rules.DefaultKeyOf(act)
end
function API.DeleteLoadout(key, index)
    local ok = DeleteLoadouts(key, index)
    if ok then Edited() end
    return ok
end
function API.ClearBucket(key)
    local ok = DeleteLoadouts(key, nil)
    if ok then Edited() end
    return ok
end

-- A spec's saved talent loadouts, { configID, name } by name (retail).
function API.ListTalentLoadoutsForSpec(specID)
    local list = {}
    if IS_FOREVER or not specID then return list end
    local ok, ids = pcall(C_ClassTalents.GetConfigIDsBySpecID, specID)
    if not ok or type(ids) ~= "table" then return list end
    for _, configID in ipairs(ids) do
        local name = ConfigName(configID)
        if name then list[#list + 1] = { configID = configID, name = name } end
    end
    table.sort(list, ByNameLowerAsc)
    return list
end
-- A spec's selected saved talent loadout, or nil.
function API.ActiveTalentConfig(specID)
    if IS_FOREVER or not specID then return nil end
    local ok, configID = pcall(C_ClassTalents.GetLastSelectedSavedConfigID, specID)
    return ok and configID or nil
end
-- Whether a spec's talent loadout is the one loaded now (your spec only).
function API.IsLoadoutActive(specID, configID)
    return Rules.LoadoutActive(specID, GetCurrentSpecID(), API.ActiveTalentConfig(specID), configID)
end
-- Whether saved loadout id's talents are the ones loaded: its talent loadout
-- is its spec's selected one, in the spec you are in. A gear-only loadout
-- never is.
function API.LoadoutActive(id)
    local lo = API.Saved and API.Saved.Get(id)
    if IS_FOREVER or not (lo and lo.configID and lo.specID) then return false end
    return API.IsLoadoutActive(lo.specID, lo.configID) and true or false
end
-- A saved loadout's talent loadout (configID) or gear set (name) that no
-- longer exists; false while the game's lists are still loading (retail).
function API.SavedTalentMissing(configID) return not IS_FOREVER and Switch.TalentMissing(configID) or false end
function API.SavedGearMissing(setName) return not IS_FOREVER and Switch.GearMissing(setName) or false end
-- Omnium Folio runes (retail).
function API.FolioUnlocked() return ns.Folio.ConfigID() ~= nil end
-- Switch: makes a talent loadout active, changing spec first when it is
-- another spec's. Returns Rules.SwitchStep's answer, or "failed". placeGear
-- and placeRunes (a place's saved loadout's) go on once the talents land.
function API.SwitchToTalentLoadout(specID, configID, placeGear, placeRunes)
    specID, configID = tonumber(specID), tonumber(configID)
    if IS_FOREVER or not (specID and configID) then return "failed" end
    local current = GetCurrentSpecID()
    local step = Rules.SwitchStep({
        inCombat = InCombatLockdown(), currentSpecID = current, targetSpecID = specID,
        activeConfigID = current and C_ClassTalents.GetLastSelectedSavedConfigID(current) or nil,
        targetConfigID = configID,
    })
    Switch.Trace(true, ("Switch: spec %s -> %s, config %s -> %s"):format(tostring(current), tostring(specID),
        tostring(configID), tostring(step)))
    if step == "load" then
        Switch.Load(specID, configID, placeGear, placeRunes)
    elseif step == "spec" then
        local index
        local _, _, classID = UnitClass("player")
        for i = 1, C_SpecializationInfo.GetNumSpecializationsForClassID(classID) or 0 do
            if C_SpecializationInfo.GetSpecializationInfo(i) == specID then index = i break end
        end
        if not index then return "failed" end
        local pending = { specID = specID, configID = configID, fromSpecID = current, placeGear = placeGear,
            placeRunes = placeRunes }
        Switch.pending = pending
        UpdateRequestEvents()
        -- Refused: it answers false. Accepted: its spec event, its cast's
        -- failure, combat or a change of place ends it.
        local ok, accepted = pcall(C_SpecializationInfo.SetSpecialization, index)
        if not ok or accepted == false then
            if Switch.pending == pending then Switch.Drop("the game refused it") end
            return "failed"
        end
    end
    return step
end
-- Switch to saved loadout id (retail): its spec and talents (changing spec
-- first when they are another spec's), then its gear and runes. A gear-only
-- loadout just equips ("gear"). Returns Rules.SwitchStep's answer, "gear" or
-- "failed".
function API.SwitchToLoadout(id)
    local lo = API.Saved and API.Saved.Get(id)
    if IS_FOREVER or not lo then return "failed" end
    local specID = lo.configID and (lo.specID or ConfigSpec(lo.configID)) or nil
    if not specID then
        if not lo.gear then return "failed" end
        if InCombatLockdown() then return "combat" end
        Switch.Trace(true, ("Switch: gear-only loadout %s, set %s"):format(tostring(lo.name), tostring(lo.gear)))
        Switch.PlaceGear(lo.gear)
        return "gear"
    end
    local step = API.SwitchToTalentLoadout(specID, lo.configID, lo.gear, lo.runes)
    -- Its talents are on already: no load comes, so its gear and runes go on now.
    if step == "active" then
        Switch.PlaceGear(lo.gear)
        if lo.runes then Runes.ApplyPlace(lo.runes, specID) end
    end
    return step
end
function API.SetRunesFollowTalents(value)
    SetGen("runesFollowTalents", value and true or false)
    NoteActiveLoadout()
    UpdateRequestEvents()
    RequestRefresh()
end
function API.SetGearFollowsTalents(value)
    SetGen("gearFollowsTalents", value and true or false)
    NoteActiveLoadout()
    UpdateRequestEvents()
    RequestRefresh()
end

-- The master switch also decides which events are registered: route through here.
function API.SetEnabled(value)
    CancelRequests()
    SetGen("enabled", value and true or false)
    if value then
        Switch.Prepare(true)
    else
        Switch.pending, Switch.landing, Switch.migrating = nil, nil, nil
        HideSpecChangeWarning()
    end
    if API._OnEnabled then API._OnEnabled() end
    NoteCurrentPlace()
    NoteActiveLoadout()
    UpdateRequestEvents()
    RequestRefresh()
end

-- The Auto-Swap dropdown: "ask", "gear", "talent" or "both".
function API.GetSwapMode()
    if Gen("askBeforeSwap") then return "ask" end
    local gear, talent = Gen("gearEnabled"), Gen("talentEnabled")
    if gear and not talent then return "gear" end
    if talent and not gear then return "talent" end
    return "both"
end
function API.SetSwapMode(mode)
    local m = SWAP_MODES[mode]
    if not m then return end
    local wasLive = AutomationLive()
    SetGen("gearEnabled", m[1])
    SetGen("talentEnabled", m[2])
    SetGen("askBeforeSwap", m[3])
    -- A channel switched off ends its automatic request; leaving Ask closes
    -- an open prompt without swapping (the next swap runs on its own).
    for _, kind in ipairs(REQUEST_KINDS) do
        local request = requests[kind]
        if request and not Gen(kind == "gear" and "gearEnabled" or "talentEnabled") then
            FinishRequest(request)
        end
    end
    if not m[3] then CloseSwapPrompt() end
    if not wasLive and AutomationLive() then NoteCurrentPlace() end
    UpdateRequestEvents()
    RequestRefresh()
end

function API.SetQueueInCombat(value)
    SetGen("queueInCombat", value and true or false)
    if not value then
        for _, kind in ipairs(REQUEST_KINDS) do
            local request = requests[kind]
            if request and request.waitReason == "combat" then FinishRequest(request) end
        end
    end
end

-- The Chat Messages dropdown: "all", "warnings" or "off". The old Announce
-- Swaps In Chat toggle follows it, read where no level was stored yet.
function API.GetChatLevel() return ChatLevel() end
function API.SetChatLevel(level)
    level = Rules.ChatLevel(level, true)
    SetGen("chatLevel", level)
    SetGen("announce", level == "all")
end
-- A Loadout Manager chat line from elsewhere in the module (Save Loadout),
-- kind "info" or "warning", under the same setting.
function API.Say(msg, kind)
    if Rules.ChatAllowed(ChatLevel(), kind or "info") then Say(msg) end
end

function API.SetSpecWarning(value)
    SetGen("specWarning", value and true or false)
    if not value then HideSpecChangeWarning() end
end

-- The AuraBuff Reminders module reset: the account-wide GENERAL settings and
-- this character's loadouts go (other characters keep theirs).
function API.ResetAll()
    CancelRequests()
    Switch.pending, Switch.landing, Switch.migrating = nil, nil, nil
    EllesmereUIDB.loadoutManager = nil
    if API._OnEnabled then API._OnEnabled() end
    local guid = EllesmereUI.CharGUID()
    if guid then
        EllesmereUI.ForgetCharField(guid, "loadouts")
        EllesmereUI.ForgetCharField(guid, "talentGear")
        EllesmereUI.ForgetCharField(guid, "savedLoadouts")
        EllesmereUI.ForgetCharField(guid, "places")
    end
    NoteCurrentPlace()
    UpdateRequestEvents()
    RequestRefresh()
end

-- Saved loadouts (owner 2026-12-09, retail): once per character, the old
-- place loadouts, talent gear links and runes become saved loadouts
-- (ns.SavedLoadouts.Migrate), while the Loadout Manager is on. At login a
-- spec's talent list can still be loading: it then waits (Switch.migrating)
-- for the game's list event, the next loading screen or the page opening,
-- which pass loaded, and runs with what it can read; a link to a talent
-- loadout that is gone for sure is left behind.
function API._MigrateSaved(loaded)
    local SL = ns.SavedLoadouts
    if IS_FOREVER or not SL then return end
    local saved = EllesmereUI.CharData("savedLoadouts", false)
    if saved and saved.migrated then Switch.migrating = nil return end
    local specs = GetSpecList()
    local lists = {}
    for _, spec in ipairs(specs) do
        local ok, ids = pcall(C_ClassTalents.GetConfigIDsBySpecID, spec.id)
        lists[#lists + 1] = { ok = ok, ids = ids }
    end
    local configs = {}
    for configID in pairs(TalentGearStore(false) or NO_ENTRIES) do configs[#configs + 1] = configID end
    for _, list in pairs(Store(false) or NO_ENTRIES) do
        for _, lo in ipairs(type(list) == "table" and list or NO_ENTRIES) do
            local id = type(lo) == "table" and type(lo.talent) == "table" and tonumber(lo.talent.configID)
            if id then configs[#configs + 1] = id end
        end
    end
    -- The current spec decides a place two specs held: wait for it too.
    local current = GetCurrentSpecID()
    local unknown, live = false, {}
    for _, configID in ipairs(configs) do
        live[configID] = Rules.ConfigLiveness(configID, lists)
        if live[configID] == nil then unknown = true end
    end
    if not Rules.MigrateReady({ specs = #specs, current = current, unknown = unknown, loaded = loaded }) then
        Switch.migrating = true
        UpdateRequestEvents()
        return
    end
    local late = Switch.migrating
    Switch.migrating = nil
    local gear = {}
    for configID, setName in pairs(TalentGearStore(false) or NO_ENTRIES) do
        if live[configID] ~= false then gear[configID] = setName end
    end
    local order = {}
    for i, spec in ipairs(specs) do order[i] = spec.id end
    SL.Migrate(current, order,
        function(configID) return ConfigName(configID) end,
        function(configID) return ConfigSpec(configID) or nil end,
        gear)
    -- The follow watch depends on the saved loadouts just made: register what
    -- it needs now. A late migration (a login inside an instance) is an edit:
    -- an open page shows them, and the place, checked before there were any,
    -- is checked again.
    if late then API._Edited() else UpdateRequestEvents() end
    if late and AutomationLive() then QueueAutoCheck() end
end

-- The old data this character still has, brought over while the Loadout
-- Manager is on: at login, or as it is switched on (loaded: the talent lists
-- are in by then).
function Switch.Prepare(loaded)
    -- Raid (Mythic) and Raid (Non-Mythic) are one Raid activity now (owner
    -- 2026-12-03): each bucket's loadouts move over (running it again changes
    -- nothing); a Non-Mythic loadout that lost out to a Mythic one is named.
    local store = not IS_FOREVER and Store(false)
    if type(store) == "table" then
        for _, list in pairs(store) do
            if type(list) == "table" then
                for _, lo in ipairs(Rules.MigrateRaidActs(list)) do
                    local name = lo.gear or TalentDisplayName(lo.talent) or "?"
                    Print(EllesmereUI.Lf("Your Raid (Non-Mythic) loadout %s was dropped: your Raid (Mythic) loadout now covers the raid on every difficulty.", Bad(name)))
                end
            end
        end
    end
    API._MigrateSaved(loaded)
end

-- At login, once the roster can be read: both Auto-Swap channels off (the old
-- checkbox dropdown allowed it) swapped nothing, and the dropdown has no such
-- choice, so it becomes the Loadout Manager off with both channels back,
-- which swaps nothing either. Then what live automation needs is registered.
local function Init()
    if Gen("gearEnabled") == false and Gen("talentEnabled") == false then
        SetGen("enabled", false)
        SetGen("gearEnabled", true)
        SetGen("talentEnabled", true)
    end
    -- Switched off, nothing runs: no migration, no events, no button.
    if not Gen("enabled") then return end
    Switch.Prepare()
    if API._OnEnabled then API._OnEnabled() end
    NoteActiveLoadout()
    UpdateRequestEvents()
end
EVENT_HANDLERS.PLAYER_LOGIN = function()
    SetEventState("PLAYER_LOGIN", false)
    Init()
end
if IsLoggedIn() then Init() else SetEventState("PLAYER_LOGIN", true) end
