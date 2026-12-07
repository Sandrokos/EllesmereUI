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

local function Save(configID, asNew)
    local ok, result = LM.SaveGearForLoadout(configID, asNew)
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
    local others = set and LM.SetUsers(set, configID) or 0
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
--  The talent panel's button, under its loadout dropdown. Shown while the
--  Loadout Manager is on.
-------------------------------------------------------------------------------
local button

local function UpdateButton()
    if not button then return end
    button:SetShown(LM.DB().enabled and true or false)
end

local function CreateButton()
    local talents = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
    local dropdown = talents and talents.LoadSystem and talents.LoadSystem.Dropdown
    if button or not dropdown then return end
    button = CreateFrame("Button", nil, talents)
    -- Under the dropdown (owner 2026-12-07): the bottom bar is 82 high with
    -- the 30-high dropdown centred in it, leaving ~26 below; to its right the
    -- search box starts 20 after the load system, so a button there covers it.
    -- Centred under it, in the accent style (owner 2026-12-07: the plain dark
    -- button was hard to see on the talent panel's dark bar).
    button:SetSize(120, 22)
    button:SetPoint("TOP", dropdown, "BOTTOM", 0, -2)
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
    button:HookScript("OnEnter", function(self)
        local configID = ActiveConfigID()
        local set = configID and LM.GetTalentGear(configID)
        local tip = set and EllesmereUI.Lf("Linked gear set: %s", set) or EllesmereUI.L("No gear linked yet.")
        EllesmereUI.ShowWidgetTooltip(self, tip)
    end)
    button:HookScript("OnLeave", function() EllesmereUI.HideWidgetTooltip() end)
    talents:HookScript("OnShow", UpdateButton)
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
