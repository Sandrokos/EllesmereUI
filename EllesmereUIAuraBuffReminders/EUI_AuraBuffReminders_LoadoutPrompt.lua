if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_LoadoutPrompt.lua  --  Loadout Manager prompt
--  The window that asks before a swap, on entry anywhere: one row per
--  loadout to choose from, and Not now. A raid whose bosses need different
--  loadouts lists each, every other place lists its one. Both clients.
--  EUI_AuraBuffReminders_Loadouts.lua decides when to ask.
-------------------------------------------------------------------------------
local _, ns = ...
local P = {}
ns.LoadoutPrompt = P

local PICKER_W, PAD, GAP = 360, 16, 8
local picker, pickerOpts, pickerRows = nil, nil, {}

local function Font(parent, size, r, g, b, a)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(EllesmereUI.EXPRESSWAY, size, "")
    fs:SetTextColor(r, g, b, a or 1)
    fs:SetWordWrap(true)
    return fs
end

-- why is "user" for Not now and Escape, "combat", or nil when the engine
-- closes it. Nil runs no callback.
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
    picker = CreateFrame("Frame", "EUILoadoutPrompt", UIParent)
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

    -- Close empties pickerOpts first, so only a hide from outside, such
    -- as Escape, counts as Not now here.
    picker:SetScript("OnHide", function(self)
        -- Alt+Z and cinematics hide UIParent and the picker with it,
        -- but that closes nothing.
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

-- Each choice has label, detail and current. A newer call replaces an open
-- one without a callback. Returns the handle Close takes, or false in combat.
function P.Show(opts)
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
    return opts
end

-- Closes it without a callback. With a handle, only if that one is open.
function P.Close(handle)
    if handle == nil or handle == pickerOpts then Close(nil) end
end

function P.IsOpen(handle)
    return handle ~= nil and handle == pickerOpts and picker ~= nil and picker:IsShown()
end

