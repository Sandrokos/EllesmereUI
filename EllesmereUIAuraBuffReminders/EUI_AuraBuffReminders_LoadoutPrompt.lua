if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_LoadoutPrompt.lua  --  Loadout Manager prompt
--  The window that asks before a swap, on entry anywhere. A raid whose
--  bosses need different loadouts lists each as a row to click. Every other
--  place has one loadout, shown as a line per part (spec, loadout, gear set, runes)
--  above Not now and a Swap button. Both clients.
--  EUI_AuraBuffReminders_Loadouts.lua decides when to ask.
-------------------------------------------------------------------------------
local _, ns = ...
local P = {}
ns.LoadoutPrompt = P

local PICKER_W, PAD, GAP = 360, 16, 8
local FACT_W = 90 -- the labels' column
local CHIP, CHIP_GAP = 20, 4
local CHIPS_PER_LINE = math.floor((PICKER_W - PAD * 2 - FACT_W + CHIP_GAP) / (CHIP + CHIP_GAP))
local picker, pickerOpts, pickerRows, factRows, runeChips = nil, nil, {}, {}, {}

local function Font(parent, size, r, g, b, a)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(EllesmereUI.EXPRESSWAY, size, "")
    fs:SetTextColor(r, g, b, a or 1)
    fs:SetWordWrap(true)
    return fs
end

-- why is "user" for Not now, "escape", "combat", or nil when the engine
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

local function Fact(i)
    local fact = factRows[i]
    if fact then return fact end
    fact = { label = Font(picker, 11, 0.66, 0.66, 0.68), value = Font(picker, 13, 1, 1, 1) }
    fact.label:SetJustifyH("LEFT")
    fact.label:SetWidth(FACT_W - 8)
    fact.value:SetJustifyH("LEFT")
    fact.value:SetWidth(PICKER_W - PAD * 2 - FACT_W)
    factRows[i] = fact
    return fact
end

-- A rune's icon, with a red border when another rune is on in its place.
local function RuneChip(i)
    local chip = runeChips[i]
    if chip then return chip end
    chip = CreateFrame("Frame", nil, picker)
    chip._runeChip = true
    chip:SetSize(CHIP, CHIP)
    chip.border = chip:CreateTexture(nil, "BACKGROUND")
    chip.border:SetPoint("TOPLEFT", -1, 1)
    chip.border:SetPoint("BOTTOMRIGHT", 1, -1)
    chip.icon = chip:CreateTexture(nil, "ARTWORK")
    chip.icon:SetAllPoints()
    chip.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    chip:EnableMouse(true)
    chip:SetScript("OnEnter", function(self) EllesmereUI.ShowWidgetTooltip(self, self.tip) end)
    chip:SetScript("OnLeave", function() EllesmereUI.HideWidgetTooltip() end)
    runeChips[i] = chip
    return chip
end

-- Lays out Folio.Describe's list from x, y. Returns the height it took.
local function LayoutRunes(runes, x, y)
    for i, rune in ipairs(runes) do
        local chip = RuneChip(i)
        local column, line = (i - 1) % CHIPS_PER_LINE, math.floor((i - 1) / CHIPS_PER_LINE)
        chip:SetPoint("TOPLEFT", x + column * (CHIP + CHIP_GAP), -(y + line * (CHIP + CHIP_GAP)))
        chip.icon:SetTexture(rune.icon)
        chip.tip = rune.name
        if rune.differs then
            chip.border:SetColorTexture(1, 0.3, 0.3, 1)
            chip.tip = rune.name .. "\n|cffff4d4d" .. EllesmereUI.Lf("Now: %s", rune.currentName or "?") .. "|r"
        else
            chip.border:SetColorTexture(0, 0, 0, 0.6)
        end
        chip:Show()
    end
    return math.ceil(#runes / CHIPS_PER_LINE) * (CHIP + CHIP_GAP) - CHIP_GAP
end

local function Rule()
    local t = picker:CreateTexture(nil, "ARTWORK")
    t:SetColorTexture(1, 1, 1, 0.12)
    t:SetHeight(1)
    return t
end

local function EnsurePicker()
    if picker then return picker end
    picker = CreateFrame("Frame", "EUILoadoutPrompt", UIParent)
    picker:SetFrameStrata("FULLSCREEN_DIALOG") -- above the options window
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
    local eg = EllesmereUI.ELLESMERE_GREEN
    picker._go = EllesmereUI.MakePopupButton(picker, "BOTTOMRIGHT", picker, "BOTTOMRIGHT", -PAD, 13,
        eg.r, eg.g, eg.b, 0.9,  eg.r, eg.g, eg.b, 1,  eg.r, eg.g, eg.b, 0.9,  eg.r, eg.g, eg.b, 1)
    picker._go:SetScript("OnClick", function()
        local opts = pickerOpts
        Close(nil)
        if opts and opts.onPick then opts.onPick(1) end
    end)
    picker._rules = { Rule(), Rule() }

    -- Close empties pickerOpts first, so only a hide from outside, such
    -- as Escape, counts here.
    picker:SetScript("OnHide", function(self)
        -- Alt+Z and cinematics hide UIParent and the picker with it,
        -- but that closes nothing.
        if self:IsShown() then return end
        local opts = pickerOpts
        pickerOpts = nil
        if opts and opts.onDismiss then opts.onDismiss("escape") end
    end)
    EllesmereUI.RegisterEscapeClose(picker)
    picker:RegisterEvent("PLAYER_REGEN_DISABLED")
    picker:SetScript("OnEvent", function() Close("combat") end)
    return picker
end

-- One loadout: the title with the place beside it, a line per fact
-- ({ label, value } or { label, icons }), Not now and the button that swaps. Returns the window's height.
local function LayoutFacts(f, opts)
    f._title:ClearAllPoints()
    f._title:SetPoint("TOPLEFT", PAD, -PAD)
    f._title:SetJustifyH("LEFT")
    f._sub:ClearAllPoints()
    f._sub:SetPoint("BOTTOMRIGHT", f._title, "BOTTOMLEFT", PICKER_W - PAD * 2, 0)
    f._sub:SetWidth(PICKER_W - PAD * 2 - f._title:GetStringWidth() - 12)
    f._sub:SetJustifyH("RIGHT")
    local y = PAD + f._title:GetStringHeight() + 10
    f._rules[1]:SetPoint("TOPLEFT", PAD, -y)
    f._rules[1]:SetPoint("TOPRIGHT", -PAD, -y)
    y = y + 10
    for i, fact in ipairs(opts.facts) do
        local row = Fact(i)
        row.label:SetText(fact.label)
        row.value:SetText(fact.value or "")
        row.label:SetPoint("TOPLEFT", PAD, -(y + (fact.icons and 4 or 2)))
        row.value:SetPoint("TOPLEFT", PAD + FACT_W, -y)
        row.label:Show()
        row.value:Show()
        local h = fact.icons and LayoutRunes(fact.icons, PAD + FACT_W, y) or math.max(row.value:GetStringHeight(), 14)
        y = y + h + 8
    end
    for i = #opts.facts + 1, #factRows do
        factRows[i].label:Hide()
        factRows[i].value:Hide()
    end
    f._rules[2]:SetPoint("TOPLEFT", PAD, -y)
    f._rules[2]:SetPoint("TOPRIGHT", -PAD, -y)
    f._go._lbl:SetText(opts.confirmText or "")
    f._later:ClearAllPoints()
    f._later:SetPoint("RIGHT", f._go, "LEFT", -8, 0)
    return y + 14 + 27 + 13
end

-- Each choice has label, detail and current. Returns the window's height.
local function LayoutChoices(f, opts)
    f._title:ClearAllPoints()
    f._title:SetPoint("TOP", 0, -PAD)
    f._title:SetJustifyH("CENTER")
    f._sub:ClearAllPoints()
    f._sub:SetPoint("TOP", f._title, "BOTTOM", 0, -6)
    f._sub:SetWidth(PICKER_W - PAD * 2)
    f._sub:SetJustifyH("CENTER")
    for i = 1, #factRows do
        factRows[i].label:Hide()
        factRows[i].value:Hide()
    end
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
    f._later:ClearAllPoints()
    f._later:SetPoint("BOTTOM", f, "BOTTOM", 0, 13)
    return y + 6 + 27 + 13
end

-- opts has title, subtitle, onPick(i), onDismiss(why), and either facts and
-- confirmText (one loadout) or choices (a row each). A newer call replaces
-- an open one without a callback. Returns the handle Close takes, or false
-- in combat.
function P.Show(opts)
    Close(nil)
    if InCombatLockdown() then return false end
    local f = EnsurePicker()
    f._title:SetText(opts.title or "")
    f._sub:SetText(opts.subtitle or "")
    for i = 1, #runeChips do runeChips[i]:Hide() end
    local lines = opts.facts ~= nil
    f._go:SetShown(lines)
    f._rules[1]:SetShown(lines)
    f._rules[2]:SetShown(lines)
    if lines then
        for i = 1, #pickerRows do pickerRows[i]:Hide() end
        f:SetHeight(LayoutFacts(f, opts))
    else
        f:SetHeight(LayoutChoices(f, opts))
    end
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

