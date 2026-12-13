if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_LoadoutDialog_Options.lua  --  The loadout dialog
--  (retail, Loadout Manager, owner 2026-12-09)
--
--  Add Loadout / Edit Loadout: one saved loadout (LM.Saved) from four rows.
--    Name      empty, the picked talents' name its placeholder (and, saved
--              empty, the loadout's name)
--    Talents   your saved talent loadouts grouped by spec, their spec icons,
--              your selected one first, then None
--    Runes     "Use the runes I have on" (Add's default), "No runes", and in
--              Edit "Keep saved runes" (its default). Hidden while the
--              Omnium Folio is locked: Edit keeps the saved runes, Add saves
--              none.
--    Gear Set  "Save what I'm wearing as a new set" (Add's default; the set
--              takes the loadout's name), each set, None. Edit defaults to
--              the loadout's set.
--  Save Loadout writes it (a refusal shows in the dialog, which stays open);
--  Cancel, Escape or a click outside close it.
--  ns.ShowLoadoutDialog(id or nil, onSaved(id)): nil adds, an id edits.
-------------------------------------------------------------------------------
local ADDON_NAME = "EllesmereUIAuraBuffReminders"
local ns = EllesmereUI._ModuleNS[ADDON_NAME]
local LM = ns and ns.Loadouts
if not LM or not LM.Saved or EllesmereUI.IS_FOREVER == true then return end

local SL = LM.Saved
local PP = EllesmereUI.PanelPP
local DIM = EllesmereUI.COLOR_CODES.DIM

local POPUP_W, LABEL_X, CTRL_X, SIDE = 640, 28, 144, 28
local CTRL_W = POPUP_W - CTRL_X - SIDE
local ROW_GAP, BTN_W, BTN_H = 18, 140, 30
local CTRL_H = 34
local CHIP, CHIP_GAP, CHIP_MAX = 20, 4, 8
local NONE, NEW = "__none__", "__new__"

-- Why Save Loadout refused, shown in the dialog.
local REFUSALS = {
    combat = "Cannot save gear in combat.",
    full = "The Equipment Manager is full.",
    nochar = "Your character's data is not ready yet. Try again in a moment.",
    empty = "Pick talents or a gear set.",
    gone = "That loadout no longer exists.",
}

local d -- the dialog, built on first use
-- This show's picks: editing (a loadout id or nil), talent (a key of
-- d.talentInfo or NONE), runes ("use", "none" or "keep"), gear (NEW, NONE or
-- a set name), onSaved.
local state = {}

local function Font(parent, size, r, g, b, a)
    return EllesmereUI.MakeFont(parent, size, nil, r, g, b, a)
end

-- A shared widget's text (a dropdown's label, a popup button's text) one size up
-- for this dialog, keeping its face and flags.
local function Resize(fs, size)
    if not fs or not fs.GetFont then return end
    local face, _, flags = fs:GetFont()
    if face then fs:SetFont(face, size, flags or "") end
end

-- Refills a dropdown's values and order in place (its menu options stay).
local function Refill(values, order)
    for k in pairs(values) do
        if k ~= "_menuOpts" and k ~= "_noLoc" then values[k] = nil end
    end
    for i = #order, 1, -1 do order[i] = nil end
end

local function FolioUnlocked() return LM.FolioUnlocked() and true or false end

-- The picked talents ({ configID, specID, name }) or nil.
local function TalentPick()
    return state.talent ~= NONE and d.talentInfo[state.talent] or nil
end

-- The name a loadout saved with an empty Name takes.
local function DefaultName()
    local t = TalentPick()
    if t then return t.name end
    if state.gear ~= NEW and state.gear ~= NONE then return state.gear end
    return EllesmereUI.L("Loadout")
end

local function SetError(why)
    d.errorFS:SetText(why and (EllesmereUI.COLOR_CODES.BAD .. EllesmereUI.L(REFUSALS[why] or why) .. "|r") or "")
end

local function Close()
    if d then d.editBox:ClearFocus() d.dimmer:Hide() end
end

-------------------------------------------------------------------------------
--  The pickers' lists, read again on each show
-------------------------------------------------------------------------------
-- Talents: your selected loadout first, then each spec's (yours first), a
-- divider between, then None. A saved pick no list holds stays (red
-- "(missing)" once the lists have loaded).
local function FillTalents(lo)
    local values, order, info, icons = d.talentValues, d.talentOrder, d.talentInfo, d.talentIcons
    Refill(values, order)
    wipe(info)
    wipe(icons)
    local current = LM.GetCurrentSpecID()
    local selected = current and LM.ActiveTalentConfig(current)
    local specs = {}
    for _, s in ipairs(LM.GetSpecList()) do
        if s.id == current then table.insert(specs, 1, s) else specs[#specs + 1] = s end
    end
    local divider = 0
    local function Divider()
        if #order == 0 then return end
        divider = divider + 1
        order[#order + 1] = "---" .. divider
    end
    local function Add(t, specID, note)
        local key = tostring(t.configID)
        info[key] = { configID = t.configID, specID = specID, name = t.name }
        icons[key] = GetSpecializationInfoByID and select(4, GetSpecializationInfoByID(specID)) or nil
        -- The note rides in the text: the menu's icon sits where a note would.
        values[key] = note and (t.name .. "  " .. DIM .. note .. "|r") or t.name
        order[#order + 1] = key
    end
    local lists = {}
    for _, s in ipairs(specs) do lists[s.id] = LM.ListTalentLoadoutsForSpec(s.id) end
    if selected and current then
        for _, t in ipairs(lists[current] or {}) do
            if t.configID == selected then Add(t, current, EllesmereUI.L("(selected)")) end
        end
    end
    for _, s in ipairs(specs) do
        local group = {}
        for _, t in ipairs(lists[s.id]) do
            if not info[tostring(t.configID)] then group[#group + 1] = t end
        end
        if #group > 0 then
            Divider()
            for _, t in ipairs(group) do Add(t, s.id) end
        end
    end
    if lo and lo.configID and not info[tostring(lo.configID)] then
        Divider()
        local key = tostring(lo.configID)
        local name = tostring(lo.talentName or lo.configID)
        info[key] = { configID = lo.configID, specID = lo.specID, name = name }
        -- Red only once the game's lists have loaded (right after login an
        -- empty list is not proof).
        values[key] = LM.SavedTalentMissing(lo.configID)
            and (EllesmereUI.COLOR_CODES.BAD .. name .. " (" .. EllesmereUI.L("missing") .. ")|r") or name
        order[#order + 1] = key
    end
    Divider()
    values[NONE] = DIM .. EllesmereUI.L("None") .. "|r"
    order[#order + 1] = NONE
end

-- Gear Set: a new set from what you wear, each set, None. A saved set the
-- Equipment Manager does not list stays (red "(missing)" once its cache is
-- ready).
local function FillGear(lo)
    local values, order, icons = d.gearValues, d.gearOrder, d.gearIcons
    Refill(values, order)
    wipe(icons)
    values[NEW] = EllesmereUI.L("Save what I'm wearing as a new set")
    order[1] = NEW
    order[2] = "---1"
    for _, set in ipairs(LM.ListEquipmentSets()) do
        values[set.name] = set.name
        icons[set.name] = set.icon
        order[#order + 1] = set.name
    end
    if lo and lo.gear and not values[lo.gear] then
        values[lo.gear] = LM.SavedGearMissing(lo.gear)
            and (EllesmereUI.COLOR_CODES.BAD .. lo.gear .. " (" .. EllesmereUI.L("missing") .. ")|r") or lo.gear
        order[#order + 1] = lo.gear
    end
    order[#order + 1] = "---2"
    values[NONE] = DIM .. EllesmereUI.L("None") .. "|r"
    order[#order + 1] = NONE
end

-------------------------------------------------------------------------------
--  Layout: the rows top down (the Runes row only while the Folio is open)
-------------------------------------------------------------------------------
local function PaintPlaceholder()
    d.placeholder:SetText(DefaultName())
    d.placeholder:SetShown((d.editBox:GetText() or "") == "")
end

local function PaintRadios()
    for key, r in pairs(d.radios) do r.apply(state.runes == key, r.btn:IsMouseOver()) end
end

-- The runes on now, as chips.
local function PaintRunesNow()
    local list = ns.Folio.Describe(ns.Folio.Capture())
    for i = 1, CHIP_MAX do
        local chip = d.chips[i]
        local r = list[i]
        if r then
            chip.icon:SetTexture(r.icon)
            chip.tip = r.name
            chip:Show()
        else
            chip:Hide()
        end
    end
    d.runesNowFS:ClearAllPoints()
    if #list == 0 then
        d.runesNowFS:SetPoint("LEFT", d.runesStrip, "LEFT", 10, 0)
        d.runesNowFS:SetText(EllesmereUI.L("No runes chosen"))
    else
        d.runesNowFS:SetPoint("RIGHT", d.runesStrip, "RIGHT", -10, 0)
        d.runesNowFS:SetText(EllesmereUI.L("Your runes now"))
    end
end

local function Layout()
    local y = -66
    local function Place(row, h)
        row:ClearAllPoints()
        PP.Point(row, "TOPLEFT", d.popup, "TOPLEFT", 0, y)
        row:Show()
        y = y - h - ROW_GAP
    end
    Place(d.nameRow, CTRL_H)
    Place(d.talentRow, CTRL_H)
    if FolioUnlocked() then
        -- "Keep saved runes" only in Edit; the radios sit left to right.
        local x = 0
        for _, key in ipairs({ "keep", "use", "none" }) do
            local r = d.radios[key]
            local shown = key ~= "keep" or state.editing ~= nil
            r.btn:SetShown(shown)
            if shown then
                r.btn:ClearAllPoints()
                r.btn:SetPoint("TOPLEFT", d.runesStrip, "BOTTOMLEFT", x, -10)
                x = x + r.btn:GetWidth() + 18
            end
        end
        Place(d.runesRow, CTRL_H + 34)
    else
        d.runesRow:Hide()
    end
    Place(d.gearRow, CTRL_H + 18)
    d.errorFS:ClearAllPoints()
    d.errorFS:SetPoint("TOPLEFT", d.popup, "TOPLEFT", CTRL_X, y + 4)
    y = y - 16
    PP.Height(d.popup, -y + BTN_H + 20)
end

-------------------------------------------------------------------------------
--  Save Loadout
-------------------------------------------------------------------------------
local function Save()
    SetError(nil)
    local talent = TalentPick()
    local gear = state.gear
    if not talent and gear == NONE then return SetError("empty") end
    local editing = state.editing
    if editing and not SL.Get(editing) then return SetError("gone") end

    local fields = {}
    if talent then
        fields.configID, fields.specID, fields.talentName = talent.configID, talent.specID, talent.name
    else
        fields.configID, fields.specID, fields.talentName = false, false, false
    end

    local text = strtrim(d.editBox:GetText() or "")
    local name = text ~= "" and text or nil
    if not name then
        if talent then
            name = talent.name
        elseif gear ~= NEW and gear ~= NONE then
            name = gear
        end
    end

    -- Runes: hidden while the Folio is locked (Edit keeps, Add saves none).
    local runes = FolioUnlocked() and state.runes or (editing and "keep" or "none")
    if runes == "use" then
        local now = ns.Folio.Capture()
        fields.runes = next(now) and now or false
    elseif runes == "none" then
        fields.runes = false
    end

    if gear == NEW then
        local setName, why = SL.SaveWorn(name or "", talent and talent.specID or nil)
        if not setName then return SetError(why or "combat") end
        fields.gear = setName
        name = name or setName
    elseif gear == NONE then
        fields.gear = false
    else
        fields.gear = gear
    end
    if name then fields.name = name end

    -- One undo step, with the place that takes a new loadout (onSaved).
    local id = editing
    local onSaved = state.onSaved
    ns.Loadouts._UndoStep(editing and "Edit Loadout" or "Add Loadout", true, function()
        if editing then SL.Edit(editing, fields) else id = SL.Add(fields) end
        if id and onSaved then onSaved(id) end
    end)
    if not id then return SetError("nochar") end
    Close()
end

-------------------------------------------------------------------------------
--  Build (once)
-------------------------------------------------------------------------------
local function Label(row, text)
    local fs = Font(row, 15, 1, 1, 1, 0.53)
    fs:SetPoint("LEFT", row, "TOPLEFT", LABEL_X, -CTRL_H / 2)
    fs:SetText(EllesmereUI.L(text))
end

local function Row(h)
    local row = CreateFrame("Frame", nil, d.popup)
    PP.Size(row, POPUP_W, h)
    row:SetFrameLevel(d.popup:GetFrameLevel() + 2)
    return row
end

local function Build()
    if d then return end
    d = { talentValues = { _noLoc = true }, talentOrder = {}, talentInfo = {}, talentIcons = {},
          gearValues = { _noLoc = true }, gearOrder = {}, gearIcons = {}, radios = {}, chips = {} }
    d.dimmer, d.popup = EllesmereUI.BuildPopupShell("EUILoadoutDialog", {
        w = POPUP_W, h = 400, bump = 1, dimAlpha = 0.35, clamp = true,
        onEscape = Close, onDimmerDown = Close,
    })
    d.dimmer:Hide()
    EllesmereUI._popupFrames[#EllesmereUI._popupFrames + 1] = { popup = d.popup, dimmer = d.dimmer }
    local popup = d.popup

    d.title = Font(popup, 20, 1, 1, 1, 1)
    d.title:SetPoint("TOPLEFT", popup, "TOPLEFT", SIDE, -24)

    -- Name.
    d.nameRow = Row(CTRL_H)
    Label(d.nameRow, "Name")
    local box = CreateFrame("Frame", nil, d.nameRow)
    PP.Size(box, CTRL_W, CTRL_H)
    PP.Point(box, "TOPLEFT", d.nameRow, "TOPLEFT", CTRL_X, 0)
    local boxBg = box:CreateTexture(nil, "BACKGROUND")
    boxBg:SetAllPoints()
    boxBg:SetColorTexture(0, 0, 0, 0.5)
    EllesmereUI.MakeRoundedBorder(box, 1, 1, 1, 0.2, boxBg)
    local eb = CreateFrame("EditBox", nil, box)
    eb:SetPoint("TOPLEFT", 12, -1)
    eb:SetPoint("BOTTOMRIGHT", -12, 1)
    eb:SetFont(EllesmereUI.EXPRESSWAY, 15, "")
    eb:SetTextColor(1, 1, 1, 0.9)
    eb:SetAutoFocus(false)
    eb:SetMaxLetters(40)
    d.placeholder = eb:CreateFontString(nil, "ARTWORK")
    d.placeholder:SetFont(EllesmereUI.EXPRESSWAY, 15, "")
    d.placeholder:SetTextColor(1, 1, 1, 0.3)
    d.placeholder:SetPoint("LEFT", eb, "LEFT", 0, 0)
    eb:SetScript("OnTextChanged", function() PaintPlaceholder() end)
    eb:SetScript("OnEnterPressed", function() Save() end)
    eb:SetScript("OnEscapePressed", function() Close() end)
    d.editBox = eb

    local level = popup:GetFrameLevel() + 4
    -- Talents.
    d.talentRow = Row(CTRL_H)
    Label(d.talentRow, "Talents")
    d.talentValues._menuOpts = { parent = popup, icon = function(key)
        local icon = d.talentIcons[key]
        if icon then return icon, 0.08, 0.92, 0.08, 0.92 end
    end }
    d.talentDD, d.talentLbl = EllesmereUI.BuildDropdownControl(d.talentRow, CTRL_W, level, d.talentValues, d.talentOrder,
        function() return state.talent end,
        function(v)
            state.talent = v
            PaintPlaceholder()
        end)
    PP.Size(d.talentDD, CTRL_W, CTRL_H)
    Resize(d.talentLbl, 15)
    PP.Point(d.talentDD, "TOPLEFT", d.talentRow, "TOPLEFT", CTRL_X, 0)
    d.talentDD._ttText = "The saved talent loadout this loadout loads. It sets the loadout's spec."

    -- Runes: the runes on now, then the radios.
    d.runesRow = Row(CTRL_H + 34)
    Label(d.runesRow, "Runes")
    local strip = CreateFrame("Frame", nil, d.runesRow)
    PP.Size(strip, CTRL_W, CTRL_H)
    PP.Point(strip, "TOPLEFT", d.runesRow, "TOPLEFT", CTRL_X, 0)
    local stripBg = strip:CreateTexture(nil, "BACKGROUND")
    stripBg:SetAllPoints()
    stripBg:SetColorTexture(0, 0, 0, 0.3)
    EllesmereUI.MakeRoundedBorder(strip, 1, 1, 1, 0.12, stripBg)
    d.runesStrip = strip
    for i = 1, CHIP_MAX do
        local chip = CreateFrame("Frame", nil, strip)
        chip:SetSize(CHIP, CHIP)
        chip:SetPoint("LEFT", strip, "LEFT", 6 + (i - 1) * (CHIP + CHIP_GAP), 0)
        chip.icon = chip:CreateTexture(nil, "ARTWORK")
        chip.icon:SetAllPoints()
        chip.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        chip:EnableMouse(true)
        chip:SetScript("OnEnter", function(self) if self.tip then EllesmereUI.ShowWidgetTooltip(self, self.tip) end end)
        chip:SetScript("OnLeave", function() EllesmereUI.HideWidgetTooltip() end)
        d.chips[i] = chip
    end
    d.runesNowFS = Font(strip, 13, 1, 1, 1, 0.45)
    local function Radio(key, text)
        local btn = CreateFrame("Button", nil, d.runesRow)
        btn:SetFrameLevel(level)
        local cb, _, _, apply = EllesmereUI.BuildCheckboxControl(btn, level + 1)
        cb:SetPoint("LEFT", btn, "LEFT", 0, 0)
        local fs = Font(btn, 14, 1, 1, 1, 0.85)
        fs:SetPoint("LEFT", cb, "RIGHT", 6, 0)
        fs:SetText(EllesmereUI.L(text))
        btn:SetSize(18 + 6 + math.ceil(fs:GetStringWidth() or 100) + 2, 20)
        btn:SetScript("OnClick", function()
            state.runes = key
            PaintRadios()
        end)
        btn:SetScript("OnEnter", function() apply(state.runes == key, true) end)
        btn:SetScript("OnLeave", function() apply(state.runes == key, false) end)
        d.radios[key] = { btn = btn, apply = apply }
    end
    Radio("keep", "Keep saved runes")
    Radio("use", "Use the runes I have on")
    Radio("none", "No runes")

    -- Gear Set.
    d.gearRow = Row(CTRL_H + 18)
    Label(d.gearRow, "Gear Set")
    d.gearValues._menuOpts = { parent = popup, icon = function(key)
        local icon = d.gearIcons[key]
        if icon then return icon, 0.08, 0.92, 0.08, 0.92 end
    end }
    d.gearDD, d.gearLbl = EllesmereUI.BuildDropdownControl(d.gearRow, CTRL_W, level, d.gearValues, d.gearOrder,
        function() return state.gear end,
        function(v)
            state.gear = v
            d.gearHint:SetShown(v == NEW)
            PaintPlaceholder()
        end)
    PP.Size(d.gearDD, CTRL_W, CTRL_H)
    Resize(d.gearLbl, 15)
    PP.Point(d.gearDD, "TOPLEFT", d.gearRow, "TOPLEFT", CTRL_X, 0)
    d.gearDD._ttText = "The Equipment Manager set this loadout wears."
    d.gearHint = Font(d.gearRow, 13, 1, 1, 1, 0.45)
    d.gearHint:SetPoint("TOPLEFT", d.gearDD, "BOTTOMLEFT", 2, -5)
    d.gearHint:SetText(EllesmereUI.L("The set is named after the loadout."))

    d.errorFS = Font(popup, 13, 1, 1, 1, 1)
    d.errorFS:SetWidth(CTRL_W)
    d.errorFS:SetJustifyH("LEFT")

    -- Cancel, Save Loadout.
    local save = EllesmereUI.BuildPopupButton(popup, BTN_W, BTN_H, "Save Loadout", function() Save() end)
    save:SetPoint("BOTTOMRIGHT", popup, "BOTTOMRIGHT", -SIDE, 18)
    local cancel = EllesmereUI.BuildPopupButton(popup, BTN_W, BTN_H, "Cancel", function() Close() end)
    cancel:SetPoint("RIGHT", save, "LEFT", -10, 0)
    d.save, d.cancel = save, cancel
    for _, btn in ipairs({ save, cancel }) do
        for _, r in ipairs({ btn:GetRegions() }) do
            if r:GetObjectType() == "FontString" then Resize(r, 14) end
        end
    end
    popup.CloseButton = cancel
end

-------------------------------------------------------------------------------
--  Entry point
-------------------------------------------------------------------------------
function ns.ShowLoadoutDialog(id, onSaved)
    local lo = id ~= nil and SL.Get(id) or nil
    if id ~= nil and not lo then return end
    Build()
    if EllesmereUI.HideWidgetTooltip then EllesmereUI.HideWidgetTooltip() end
    wipe(state)
    state.editing = lo and lo.id or nil
    state.onSaved = onSaved
    FillTalents(lo)
    FillGear(lo)
    if lo then
        state.talent = lo.configID and tostring(lo.configID) or NONE
        state.gear = lo.gear or NONE
        state.runes = "keep"
    else
        -- Add: your selected talent loadout, the runes on now, a new set.
        local first = d.talentOrder[1]
        state.talent = (first and d.talentInfo[first]) and first or NONE
        state.gear = NEW
        state.runes = "use"
    end
    d.title:SetText(lo and EllesmereUI.L("Edit Loadout") or EllesmereUI.L("Add Loadout"))
    d.editBox:SetText(lo and tostring(lo.name) or "")
    d.talentDD._invalidateMenu()
    d.gearDD._invalidateMenu()
    d.gearHint:SetShown(state.gear == NEW)
    SetError(nil)
    PaintPlaceholder()
    PaintRunesNow()
    PaintRadios()
    Layout()
    -- The grey covers the EllesmereUI window only (its click area, not the
    -- shadow margin of the art around it) and the dialog centres on it. Without
    -- the window (never expected) the shell's full-screen anchors stay.
    local main = EllesmereUI._clickArea or EllesmereUI._mainFrame
    if main and main:IsVisible() then
        d.dimmer:ClearAllPoints()
        d.dimmer:SetAllPoints(main)
        d.popup:ClearAllPoints()
        d.popup:SetPoint("CENTER", main, "CENTER", 0, 0)
    end
    d.dimmer:Show()
end
