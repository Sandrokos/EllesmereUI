if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_Folio.lua  --  Loadout Manager Omnium Folio runes
--  The Midnight Omnium Folio (Runes of Power) trait tree: read which rune
--  each bought node has, describe saved runes, and put saved runes back.
--  Runes follow talent loadouts (owner 2026-12-03); the engine
--  (EUI_AuraBuffReminders_Loadouts.lua) decides when. Retail only: on WoW
--  Forever ConfigID is nil, so nothing here acts.
-------------------------------------------------------------------------------
local _, ns = ...
local Folio = {}
ns.Folio = Folio

-- Blizzard_MidnightLandingPage.lua: RUNES_OF_POWER_SYSTEM_ID / _TREE_ID
local SYSTEM_ID, TREE_ID = 48, 1186
local FALLBACK_ICON = 134400

-- True from a commit of ours until the game reports it done (a talent load
-- sent meanwhile fails). Its two events are registered only that long.
Folio.applying = false
local commitWatch = CreateFrame("Frame")
local function CommitDone()
    Folio.applying = false
    commitWatch:UnregisterAllEvents()
end
commitWatch:SetScript("OnEvent", function(_, _, configID)
    if issecretvalue(configID) or configID ~= Folio.ConfigID() then return end
    CommitDone()
end)

local function Call(fn, ...)
    if not fn then return nil end
    local ok, a = pcall(fn, ...)
    if ok then return a end
end

-- The Folio's trait config, or nil while it is locked (or on Forever).
function Folio.ConfigID()
    if EllesmereUI.IS_FOREVER or not (C_Traits and C_PlayerInfo and LE_EXPANSION_MIDNIGHT) then return nil end
    if Call(C_PlayerInfo.IsExpansionLandingPageUnlockedForPlayer, LE_EXPANSION_MIDNIGHT) ~= true then return nil end
    local id = Call(C_Traits.GetConfigIDBySystemID, SYSTEM_ID)
    if id and id ~= 0 then return id end
end

-- { [nodeID] = { purchased, active, entries = { [entryID] = true }, posX, posY } }
function Folio.ReadNodes(configID)
    local nodes = {}
    if not configID then return nodes end
    for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, TREE_ID) or {}) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        if type(info) == "table" and info.ID and info.ID ~= 0 then
            local entries = {}
            for _, e in ipairs(info.entryIDs or {}) do entries[e] = true end
            nodes[nodeID] = {
                purchased = (info.ranksPurchased or 0) > 0 or (info.currentRank or 0) > 0,
                active = info.activeEntry and info.activeEntry.entryID or nil,
                entries = entries, posX = info.posX, posY = info.posY,
            }
        end
    end
    return nodes
end

-- The runes on now: { [nodeID] = entryID } for every bought node.
function Folio.Capture()
    local runes = {}
    for nodeID, node in pairs(Folio.ReadNodes(Folio.ConfigID())) do
        if node.purchased and node.active then runes[nodeID] = node.active end
    end
    return runes
end

local function EntryText(configID, entryID)
    local entry = configID and Call(C_Traits.GetEntryInfo, configID, entryID)
    local def = entry and entry.definitionID and Call(C_Traits.GetDefinitionInfo, entry.definitionID)
    local spellID = def and (def.overriddenSpellID or def.spellID)
    local name = def and def.overrideName
    if (not name or name == "") and spellID and C_Spell then name = Call(C_Spell.GetSpellName, spellID) end
    local icon = def and def.overrideIcon
    if (not icon or icon == 0) and spellID and C_Spell then icon = Call(C_Spell.GetSpellTexture, spellID) end
    if not name or name == "" then name = EllesmereUI.Lf("Rune %d", entryID) end
    return name, icon or FALLBACK_ICON
end

-- Saved runes for display, in Folio row order:
-- { { row, nodeID, entryID, name, icon, differs, currentName } }.
function Folio.Describe(saved)
    local list = {}
    if type(saved) ~= "table" then return list end
    local configID = Folio.ConfigID()
    local nodes = Folio.ReadNodes(configID)
    local rows = ns.LoadoutRules.RuneRows(nodes)
    for nodeID, entryID in pairs(saved) do
        local name, icon = EntryText(configID, entryID)
        local node = nodes[nodeID]
        local current = node and node.purchased and node.active or nil
        local differs = current ~= nil and current ~= entryID
        list[#list + 1] = { row = rows[nodeID], nodeID = nodeID, entryID = entryID, name = name, icon = icon,
            differs = differs, currentName = differs and (EntryText(configID, current)) or nil }
    end
    table.sort(list, function(a, b)
        local ra, rb = a.row or math.huge, b.row or math.huge
        if ra ~= rb then return ra < rb end
        return a.nodeID < b.nodeID
    end)
    return list
end

-- Puts saved runes back: "applied", "none" (nothing differs), "locked" or
-- "failed" (rolled back). The caller keeps it out of combat.
function Folio.Apply(saved)
    local configID = Folio.ConfigID()
    if not configID then return "locked" end
    local changes = ns.LoadoutRules.RuneChanges(saved, Folio.ReadNodes(configID))
    if #changes == 0 then return "none" end
    local selected = 0
    for _, c in ipairs(changes) do
        if Call(C_Traits.SetSelection, configID, c.nodeID, c.entryID) then selected = selected + 1 end
    end
    -- Watched from before the commit: its event can come inside the call.
    Folio.applying = true
    commitWatch:RegisterEvent("TRAIT_CONFIG_UPDATED")
    commitWatch:RegisterEvent("CONFIG_COMMIT_FAILED")
    if selected == 0 or not Call(C_Traits.CommitConfig, configID) then
        CommitDone()
        Call(C_Traits.RollbackConfig, configID)
        return "failed"
    end
    return "applied"
end
