if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
if EllesmereUI and EllesmereUI.IS_FOREVER then return end -- WoW Forever: no saved talent loadouts
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_SaveGearButton.lua  --  Save Gear (Loadout Manager)
--  Saves what you wear as the selected talent loadout's linked gear set
--  (Gear Follows Talents): a button under the loadout dropdown on Blizzard's
--  talent panel, /elm save, and the Loadout Manager tab's rows all go through
--  ns.Loadouts.PromptSaveGear. A set another loadout also uses asks first:
--  update the shared set, or save a new one for this loadout.
-------------------------------------------------------------------------------
local _, ns = ...
local LM = ns.Loadouts
if not LM then return end

-- Chat lines go through the Loadout Manager's Chat Messages setting.
local function Print(msg, kind) LM.Say(msg, kind) end

local FAILURES = {
    combat = "Cannot save gear in combat.",
    noloadout = "No talent loadout selected.",
    full = "The Equipment Manager is full.",
}

local UpdateButton -- forward: the talent panel's button (below)

local function Save(configID, asNew)
    local ok, result = LM.SaveGearForLoadout(configID, asNew)
    if UpdateButton then UpdateButton() end
    if ok then
        Print(EllesmereUI.Lf("Gear saved to %s.", result), "info")
    else
        Print(EllesmereUI.L(FAILURES[result] or FAILURES.noloadout), "warning")
    end
end

-- The selected saved talent loadout of your spec, or nil.
local function ActiveConfigID()
    local spec = LM.GetCurrentSpecID()
    return spec and C_ClassTalents.GetLastSelectedSavedConfigID(spec) or nil
end

-- Saves worn gear for a talent loadout; a set used elsewhere too asks first.
function LM.PromptSaveGear(configID)
    configID = tonumber(configID) or ActiveConfigID()
    if not configID then return Print(EllesmereUI.L(FAILURES.noloadout), "warning") end
    if InCombatLockdown() then return Print(EllesmereUI.L(FAILURES.combat), "warning") end
    local set = LM.GetTalentGear(configID)
    -- Other users: every saved loadout naming the set but the one these
    -- talents' gear goes with.
    local own = LM.FollowLoadout("player", configID)
    local others = set and LM.SetUsers(set, own and own.id) or 0
    if others == 0 then return Save(configID, false) end
    EllesmereUI:ShowConfirmPopup({
        title = "Save Gear",
        message = EllesmereUI.Lf("%s is also used by %d other loadouts.", set, others),
        confirmText = "Save",
        cancelText = "Cancel",
        checkbox = "Save as a new set for this loadout",
        onConfirm = function(asNew) Save(configID, asNew and true or false) end,
    })
end

-------------------------------------------------------------------------------
--  The talent panel's button, in the bottom bar between the search box and
--  Apply Changes (owner 2026-12-07). Shown while the Loadout Manager is on;
--  it reads "Update Gear" once the selected loadout has a set linked.
-------------------------------------------------------------------------------
local button, buttonLabel
-- What can change the selected loadout or its link while the panel shows.
local WATCH_EVENTS = { "TRAIT_CONFIG_LIST_UPDATED", "TRAIT_CONFIG_UPDATED", "ACTIVE_COMBAT_CONFIG_CHANGED",
    "SELECTED_LOADOUT_CHANGED", "PLAYER_SPECIALIZATION_CHANGED" }
local watcher = CreateFrame("Frame")

UpdateButton = function()
    if not button then return end
    button:SetShown(LM.DB().enabled and true or false)
    if buttonLabel then
        local configID = ActiveConfigID()
        local linked = configID and LM.GetTalentGear(configID) ~= nil
        buttonLabel:SetText(EllesmereUI.L(linked and "Update Gear" or "Save Gear"))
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
    local _, _, label = EllesmereUI.MakeStyledButton(button, "Save Gear", 12, ACCENT, function()
        LM.PromptSaveGear(ActiveConfigID())
    end)
    if label then label:SetWordWrap(false) end
    buttonLabel = label
    button:HookScript("OnEnter", function(self)
        local configID = ActiveConfigID()
        local set = configID and LM.GetTalentGear(configID)
        local tip = set and EllesmereUI.Lf("Linked gear set: %s", set) or EllesmereUI.L("No gear linked yet.")
        EllesmereUI.ShowWidgetTooltip(self, tip)
    end)
    button:HookScript("OnLeave", function() EllesmereUI.HideWidgetTooltip() end)
    talents:HookScript("OnShow", function()
        for _, event in ipairs(WATCH_EVENTS) do watcher:RegisterEvent(event) end
        UpdateButton()
    end)
    talents:HookScript("OnHide", function() watcher:UnregisterAllEvents() end)
    if talents:IsShown() then
        for _, event in ipairs(WATCH_EVENTS) do watcher:RegisterEvent(event) end
    end
    UpdateButton()
end

local loader = CreateFrame("Frame")
loader:SetScript("OnEvent", function(self, _, addon)
    if addon ~= "Blizzard_PlayerSpells" then return end
    self:UnregisterEvent("ADDON_LOADED")
    CreateButton()
end)
if C_AddOns.IsAddOnLoaded("Blizzard_PlayerSpells") then
    CreateButton()
else
    loader:RegisterEvent("ADDON_LOADED")
end
