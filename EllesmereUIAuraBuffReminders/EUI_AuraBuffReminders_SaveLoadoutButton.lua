if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
if EllesmereUI and EllesmereUI.IS_FOREVER then return end -- WoW Forever: no saved talent loadouts
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_SaveLoadoutButton.lua  --  Save / Update Loadout
--  The talent screen's button (Loadout Manager, owner 2026-12-09): it saves
--  the selected talents, the runes on now and what you wear as a saved
--  loadout, or updates the loadout(s) on those talents from what you have on.
--    no loadout on the talents  -> "Save Loadout": a name prompt, then a new
--                                  loadout with a new gear set
--    one loadout                -> "Update Loadout": that loadout
--    several                    -> "Update Loadout": a menu of their names
--  /elm save does the same (ns.Loadouts.PromptSaveLoadout). The update path
--  for one loadout is ns.Loadouts.UpdateLoadout(id), also used by the
--  Loadouts section's "Update from what I have on".
-------------------------------------------------------------------------------
local _, ns = ...
local LM = ns.Loadouts
local SL = ns.SavedLoadouts
local R = ns.LoadoutRules
if not (LM and SL and R) then return end

-- Chat lines go through the Loadout Manager's Chat Messages setting.
local function Print(msg, kind) LM.Say(msg, kind) end

local FAILURES = {
    combat = "Cannot save gear in combat.",
    noloadout = "No talent loadout selected.",
    starter = "The Starter Build cannot be saved as a loadout.",
    full = "The Equipment Manager is full.",
}
local function Fail(why)
    Print(EllesmereUI.L(FAILURES[why] or FAILURES.noloadout), "warning")
end

local UpdateButton -- forward: the talent panel's button (below)
local function Changed() if UpdateButton then UpdateButton() end end

-- The Starter Build is on (it has no saved talent loadout to point at).
local function StarterActive(configID)
    local ok, on = pcall(C_ClassTalents.GetStarterBuildActive)
    if ok and on then return true end
    local consts = Constants and Constants.TraitConsts
    return consts ~= nil and configID ~= nil and configID == consts.STARTER_BUILD_TRAIT_CONFIG_ID
end

-- The selected saved talent loadout of your spec and the spec, or nil and
-- why ("noloadout" or "starter").
local function ActiveConfig()
    local spec = LM.GetCurrentSpecID()
    if not spec then return nil, "noloadout" end
    local ok, configID = pcall(C_ClassTalents.GetLastSelectedSavedConfigID, spec)
    configID = ok and configID or nil
    if StarterActive(configID) then return nil, "starter" end
    if not configID then return nil, "noloadout" end
    return configID, spec
end

local function ConfigName(configID)
    local ok, info = pcall(C_Traits.GetConfigInfo, configID)
    return ok and info and info.name or nil
end

-- The spec whose saved talent loadouts hold configID, or nil.
local function ConfigSpec(configID)
    for _, spec in ipairs(LM.GetSpecList()) do
        local ok, ids = pcall(C_ClassTalents.GetConfigIDsBySpecID, spec.id)
        if ok and type(ids) == "table" then
            for i = 1, #ids do
                if ids[i] == configID then return spec.id end
            end
        end
    end
    return nil
end

-- The runes on now, or nil while the Omnium Folio is locked (a locked
-- Folio reads as no runes; that must not wipe saved ones).
local function CaptureRunes()
    if not (ns.Folio and ns.Folio.ConfigID and ns.Folio.ConfigID()) then return nil end
    return ns.Folio.Capture() or {}
end

-- A gear set of that name exists (the Equipment Manager ignores case).
local function SetExists(name)
    if type(name) ~= "string" or name == "" then return false end
    local ok, ids = pcall(C_EquipmentSet.GetEquipmentSetIDs)
    if not ok or type(ids) ~= "table" then return false end
    local wanted = name:lower()
    for _, setID in ipairs(ids) do
        local setName = C_EquipmentSet.GetEquipmentSetInfo(setID)
        if setName and setName:lower() == wanted then return true end
    end
    return false
end

-- -----------------------------------------------------------------------------
-- Update: one saved loadout from what you have on
-- -----------------------------------------------------------------------------

-- A write to the saved loadouts: an undo step while the options page is open
-- (its LM._UndoStep, there once the options have loaded), else just the write.
local function Write(label, undoable, fn)
    if LM._UndoStep then return LM._UndoStep(label, undoable, fn) end
    fn()
end

-- Ends an update: the loadout's runes (when the Folio could be read) and,
-- for a new set, its gear; then one chat line names what was updated.
local function FinishUpdate(lo, setName, isNew)
    local runes = CaptureRunes()
    local fields = {}
    if isNew then fields.gear = setName end
    if runes then fields.runes = next(runes) and runes or false end
    -- What you wear went over a set that exists: the game keeps no copy of it,
    -- so undo cannot take that update back.
    Write("Update Loadout", isNew, function()
        if next(fields) then SL.Edit(lo.id, fields) end
    end)
    Changed()
    local withRunes = runes and next(runes) ~= nil
    local msg
    if isNew then
        msg = withRunes and EllesmereUI.Lf("Updated loadout %s: new gear set %s and runes.", lo.name, setName)
            or EllesmereUI.Lf("Updated loadout %s: new gear set %s.", lo.name, setName)
    else
        msg = withRunes and EllesmereUI.Lf("Updated loadout %s: gear set %s and runes.", lo.name, setName)
            or EllesmereUI.Lf("Updated loadout %s: gear set %s.", lo.name, setName)
    end
    Print(msg, "info")
end

-- A new set from what you wear, named after the loadout; the loadout then
-- uses it (others on the old set keep it).
local function UpdateAsNew(lo)
    local setName, why = SL.SaveWorn(lo.name, lo.specID)
    if not setName then return Fail(why) end
    FinishUpdate(lo, setName, true)
end

-- What you wear into the loadout's own set.
local function UpdateInto(lo)
    local ok, why = SL.SaveWornInto(lo.gear)
    if why == "missing" then return UpdateAsNew(lo) end
    if not ok then return Fail(why) end
    FinishUpdate(lo, lo.gear, false)
end

-- The names of the other loadouts on gear set gear, for the shared-set prompt.
local function OtherUserNames(gear, exceptID)
    local names = {}
    local wanted = gear:lower()
    for _, lo in ipairs(SL.List() or {}) do
        if lo.id ~= exceptID and type(lo.gear) == "string" and lo.gear:lower() == wanted then
            names[#names + 1] = tostring(lo.name)
        end
    end
    return table.concat(names, ", ")
end

-- The shared-set prompt: Cancel / Update Gear Set / Create New Gear Set.
-- Built from the core popup parts (BuildPopupShell, MakePopupButton): the
-- options addon (BuildPopupButton) is load-on-demand and may be absent
-- while Blizzard's talent screen is open.
local shared -- { dimmer, popup, title, body, buttons, onPick }
local SHARED_W, BTN_W, BTN_GAP = 450, 135, 10
local function BuildSharedPrompt()
    if shared then return shared end
    local s = {}
    local function Close() s.dimmer:Hide() end
    s.dimmer, s.popup = EllesmereUI.BuildPopupShell("EUILoadoutSharedSet", {
        w = SHARED_W, h = 160,
        onEscape = Close,
    })
    s.dimmer:Hide()
    local font = EllesmereUI._font or EllesmereUI.EXPRESSWAY or "Fonts\\FRIZQT__.TTF"
    s.title = s.popup:CreateFontString(nil, "OVERLAY")
    s.title:SetFont(font, 16, "")
    s.title:SetTextColor(1, 1, 1, 1)
    s.title:SetPoint("TOP", s.popup, "TOP", 0, -20)
    s.body = s.popup:CreateFontString(nil, "OVERLAY")
    s.body:SetFont(font, 12, "")
    s.body:SetTextColor(1, 1, 1, 0.6)
    s.body:SetWidth(SHARED_W - 60)
    s.body:SetJustifyH("CENTER")
    s.body:SetWordWrap(true)
    s.body:SetSpacing(4)
    s.body:SetPoint("TOP", s.title, "BOTTOM", 0, -10)
    local eg = EllesmereUI.ELLESMERE_GREEN
    local x0 = -(BTN_W + BTN_GAP)
    -- Cancel dim; the two actions in the accent.
    local defs = {
        { key = "cancel", text = "Cancel", dim = true },
        { key = "into", text = "Update Gear Set" },
        { key = "new", text = "Create New Gear Set" },
    }
    s.buttons = {}
    for i, def in ipairs(defs) do
        local r, g, b = 1, 1, 1
        local a, ha = 0.6, 0.9
        if not def.dim then r, g, b, a, ha = eg.r, eg.g, eg.b, 0.9, 1 end
        local btn = EllesmereUI.MakePopupButton(s.popup, "BOTTOM", s.popup, "BOTTOM",
            x0 + (i - 1) * (BTN_W + BTN_GAP), 16,
            r, g, b, a, r, g, b, ha,
            r, g, b, def.dim and 0.25 or 0.9, r, g, b, def.dim and 0.5 or 1)
        btn:SetWidth(BTN_W)
        btn._lbl:SetText(EllesmereUI.L(def.text))
        btn:SetScript("OnClick", function()
            Close()
            local pick = s.onPick
            s.onPick = nil
            if pick then pick(def.key) end
        end)
        s.buttons[def.key] = btn
    end
    shared = s
    return s
end

local function ShowSharedPrompt(lo, onPick)
    local s = BuildSharedPrompt()
    if EllesmereUI.HideWidgetTooltip then EllesmereUI.HideWidgetTooltip() end
    s.title:SetText(EllesmereUI.Lf("Gear set %s is shared", lo.gear))
    s.body:SetText(EllesmereUI.Lf("%s also uses it. Update the shared set, or create a new set for %s only?",
        OtherUserNames(lo.gear, lo.id), lo.name))
    for _, btn in pairs(s.buttons) do btn._resetAnim() end
    s.onPick = onPick
    local textH = math.ceil(s.title:GetStringHeight() or 16) + 10 + math.ceil(s.body:GetStringHeight() or 30)
    s.popup:SetHeight(20 + textH + 20 + 27 + 16)
    s.dimmer:Show()
end

-- Updates saved loadout id from what you have on (owner 2026-12-09): its
-- gear by R.GearUpdateMode -- no set yet ("new"), a set only it uses
-- ("silent"), or one other loadouts share ("ask": Cancel, Update Gear Set or
-- Create New Gear Set) -- and its runes. A chat line names what was updated.
function LM.UpdateLoadout(id)
    local lo = SL.Get(id)
    if not lo then return end
    if InCombatLockdown() then return Fail("combat") end
    local gear = SetExists(lo.gear) and lo.gear or nil
    local mode = R.GearUpdateMode(gear, gear and SL.SetUsers(gear, lo.id) or 0)
    if mode == "new" then return UpdateAsNew(lo) end
    if mode == "silent" then return UpdateInto(lo) end
    ShowSharedPrompt(lo, function(pick)
        -- The loadout may have changed while the prompt was up.
        local now = SL.Get(id)
        if not now then return end
        if pick == "into" then
            UpdateInto(now)
        elseif pick == "new" then
            UpdateAsNew(now)
        end
    end)
end

-- -----------------------------------------------------------------------------
-- Save: a new loadout from the selected talents
-- -----------------------------------------------------------------------------

local function SaveNew(configID, specID, talentName, name)
    name = strtrim(tostring(name or ""))
    if name == "" then name = talentName or EllesmereUI.L("Loadout") end
    if InCombatLockdown() then return Fail("combat") end
    local setName, why = SL.SaveWorn(name, specID)
    if not setName then return Fail(why) end
    local runes = CaptureRunes()
    Write("Add Loadout", true, function()
        SL.Add({
            name = name, specID = specID, configID = configID, talentName = talentName,
            gear = setName, runes = runes and next(runes) and runes or nil,
        })
    end)
    Changed()
    local msg = (runes and next(runes)) and EllesmereUI.Lf("Saved loadout %s: gear set %s and runes.", name, setName)
        or EllesmereUI.Lf("Saved loadout %s: gear set %s.", name, setName)
    Print(msg, "info")
end

-- What the button and /elm save do for the selected talents (configID: a
-- saved talent loadout, the selected one by default): no loadout on them
-- saves one; one updates it; several open a menu to choose (owner; /elm
-- save has none, so the menu opens at the cursor).
function LM.PromptSaveLoadout(configID, owner)
    local specID, why
    configID = tonumber(configID)
    if configID then
        specID = ConfigSpec(configID)
    else
        configID, why = ActiveConfig()
        if not configID then return Fail(why) end
        specID = why
    end
    if InCombatLockdown() then return Fail("combat") end
    local ids = SL.OnConfig(configID) or {}
    if #ids == 1 then return LM.UpdateLoadout(ids[1]) end
    if #ids > 1 then
        if MenuUtil and MenuUtil.CreateContextMenu then
            MenuUtil.CreateContextMenu(owner or UIParent, function(_, root)
                root:CreateTitle(EllesmereUI.L("Update Loadout"))
                for _, id in ipairs(ids) do
                    local lo = SL.Get(id)
                    if lo then root:CreateButton(tostring(lo.name), function() LM.UpdateLoadout(id) end) end
                end
            end)
        end
        return
    end
    local talentName = ConfigName(configID)
    EllesmereUI:ShowInputPopup({
        title = "Save Loadout",
        message = EllesmereUI.L("Saves these talents, the runes you have on and what you wear as a new gear set."),
        placeholder = talentName or EllesmereUI.L("Loadout"),
        initialText = talentName or "",
        confirmText = "Save Loadout",
        cancelText = "Cancel",
        allowEmpty = true,
        onConfirm = function(text) SaveNew(configID, specID, talentName, text) end,
    })
end

-------------------------------------------------------------------------------
--  The talent panel's button, in the bottom bar between the search box and
--  Apply Changes (owner 2026-12-07). Nothing is built, hooked or registered
--  until the Loadout Manager is on (LM._OnEnabled, from the engine); switched
--  off again, the button hides and its events go. It reads "Update Loadout" once a saved loadout uses the selected talents.
-------------------------------------------------------------------------------
local button, buttonLabel
local function Enabled() return LM.DB().enabled and true or false end
-- What can change the selected talents, their loadouts or a set while the
-- panel shows.
local WATCH_EVENTS = { "TRAIT_CONFIG_LIST_UPDATED", "TRAIT_CONFIG_UPDATED", "ACTIVE_COMBAT_CONFIG_CHANGED",
    "SELECTED_LOADOUT_CHANGED", "PLAYER_SPECIALIZATION_CHANGED", "EQUIPMENT_SETS_CHANGED" }
local watcher = CreateFrame("Frame")

-- The saved loadouts on the selected talents (none for the Starter Build).
local function SelectedIDs()
    local configID = ActiveConfig()
    return configID and SL.OnConfig(configID) or {}
end

UpdateButton = function()
    if not (button and Enabled()) then return end
    if buttonLabel then
        buttonLabel:SetText(EllesmereUI.L(#SelectedIDs() > 0 and "Update Loadout" or "Save Loadout"))
    end
end
watcher:SetScript("OnEvent", function() UpdateButton() end)

local function CreateButton()
    local talents = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
    local dropdown = talents and talents.LoadSystem and talents.LoadSystem.Dropdown
    if button or not dropdown then return end
    button = CreateFrame("Button", nil, talents)
    -- Centred in the gap between the search box and Apply Changes, on their
    -- row (owner 2026-12-07); under the dropdown where either is missing. In
    -- the accent style: the plain dark button was hard to see on the bar.
    button:SetSize(120, 22)
    local search, apply = talents.SearchBox, talents.ApplyButton
    if search and apply then
        local gap = CreateFrame("Frame", nil, talents)
        gap:SetHeight(1)
        gap:SetPoint("LEFT", search, "RIGHT", 0, 0)
        gap:SetPoint("RIGHT", apply, "LEFT", 0, 0)
        button:SetPoint("CENTER", gap, "CENTER", 0, 0)
    else
        button:SetPoint("TOP", dropdown, "BOTTOM", 0, -2)
    end
    button:SetFrameLevel(dropdown:GetFrameLevel() + 2)
    local eg = EllesmereUI.ELLESMERE_GREEN
    local ACCENT = {
        eg.r * 0.15, eg.g * 0.15, eg.b * 0.15, 0.9,   eg.r * 0.25, eg.g * 0.25, eg.b * 0.25, 0.95,
        eg.r, eg.g, eg.b, 0.6,                          eg.r, eg.g, eg.b, 0.9,
        eg.r, eg.g, eg.b, 0.95,                         1, 1, 1, 1,
    }
    local _, _, label = EllesmereUI.MakeStyledButton(button, "Save Loadout", 12, ACCENT, function()
        LM.PromptSaveLoadout(nil, button)
    end)
    if label then label:SetWordWrap(false) end
    buttonLabel = label
    button:HookScript("OnEnter", function(self)
        local ids = SelectedIDs()
        local tip
        if #ids == 1 then
            local lo = SL.Get(ids[1])
            tip = EllesmereUI.Lf("Updates loadout %s from what you have on.", lo and tostring(lo.name) or "?")
        elseif #ids > 1 then
            tip = EllesmereUI.Lf("%d loadouts use these talents: choose one to update.", #ids)
        else
            tip = EllesmereUI.L("Saves these talents, the runes you have on and what you wear as a loadout.")
        end
        EllesmereUI.ShowWidgetTooltip(self, tip)
    end)
    button:HookScript("OnLeave", function() EllesmereUI.HideWidgetTooltip() end)
    talents:HookScript("OnShow", function()
        if not Enabled() then return end
        for _, event in ipairs(WATCH_EVENTS) do watcher:RegisterEvent(event) end
        UpdateButton()
    end)
    talents:HookScript("OnHide", function() watcher:UnregisterAllEvents() end)
end

-- The Loadout Manager was switched on or off (or is on at login): the button
-- and its events follow. Blizzard's talent screen loads on demand; its load is
-- waited for only while the manager is on.
local loader = CreateFrame("Frame")
function LM._OnEnabled()
    local on = Enabled()
    local loaded = C_AddOns.IsAddOnLoaded("Blizzard_PlayerSpells")
    if on and not loaded then loader:RegisterEvent("ADDON_LOADED") else loader:UnregisterEvent("ADDON_LOADED") end
    if on and loaded then CreateButton() end
    if not button then return end
    button:SetShown(on)
    watcher:UnregisterAllEvents()
    if on and button:GetParent():IsShown() then
        for _, event in ipairs(WATCH_EVENTS) do watcher:RegisterEvent(event) end
    end
    UpdateButton()
end
loader:SetScript("OnEvent", function(_, _, addon)
    if addon == "Blizzard_PlayerSpells" then LM._OnEnabled() end
end)
-- The engine calls it at login; loaded later than that, it starts here.
if IsLoggedIn() and Enabled() then LM._OnEnabled() end
