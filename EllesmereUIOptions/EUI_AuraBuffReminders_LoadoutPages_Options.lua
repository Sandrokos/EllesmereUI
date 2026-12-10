if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_LoadoutPages_Options.lua  --  The Loadout Manager's
--  category pages (retail, owner 2026-12-07)
--
--  Dungeons, Raids, PvP and Other: the ACTIVITIES section of the Loadout
--  Manager page (EUI_AuraBuffReminders_Loadouts_Options.lua calls
--  ns._BuildLoadoutCategory, which draws the switcher). Each page edits one spec's bucket: a Default
--  row, then one row per place (a raid's bosses each have their own), each
--  with a talent loadout and a gear set. A row with both None falls back to
--  its category's default, and its pickers say which.
-------------------------------------------------------------------------------
local ADDON_NAME = "EllesmereUIAuraBuffReminders"
local ns = EllesmereUI._ModuleNS[ADDON_NAME]
local LM = ns and ns.Loadouts
if not LM or EllesmereUI.IS_FOREVER == true then return end

local PP = EllesmereUI.PanelPP
local DIM = EllesmereUI.COLOR_CODES.DIM
local NONE = "__none__"

-- The spec the pages edit, kept for the session (nil: your current spec).
local pageSpec
-- The raids whose bosses could not be read yet: one retry per raid a session.
local bossRetry = {}

local function Refresh(force) EllesmereUI:RefreshPage(force and true or nil) end

local ROW_H, HEAD_H, SUB_H, SIDE_PAD, INDENT = 40, 22, 30, 20, 20
local DD_W, DD_GAP = 210, 12
local GEAR_X = SIDE_PAD + DD_W              -- the gear picker's left, from the row's right
local TALENT_X = GEAR_X + DD_GAP + DD_W     -- the talent picker's left

local function TalentText(lo)
    return lo and lo.talent and (LM.TalentDisplayName(lo.talent) or lo.talent.name) or nil
end

-- The category the ACTIVITIES section shows, kept for the session.
local pageCategory = "dungeons"
local CATEGORIES = { "dungeons", "raids", "pvp", "other" }
local CATEGORY_LABELS = { dungeons = "Dungeons", raids = "Raids", pvp = "PvP", other = "Other" }

-- The ACTIVITIES section's body (the page's foldable sections, owner
-- 2026-12-09): with no category given, the Dungeons | Raids | PvP | Other
-- switcher over the category it picks. The search pre-build indexes none.
function ns._BuildLoadoutCategory(parent, y, category)
    if EllesmereUI._prebuilding then return y end
    local W = EllesmereUI.Widgets
    local CardRow = ns.CardRow
    local fontPath = EllesmereUI.GetFontPath("auraBuff") or EllesmereUI.EXPRESSWAY
    local outline = EllesmereUI.GetFontOutlineFlag("auraBuff")
    local _, h

    if not category then
        local BTN_W, BTN_H = 110, 26
        y = y - 10
        local seg = EllesmereUI.BuildSegmentedControl({
            parent = parent, keys = CATEGORIES, labels = CATEGORY_LABELS,
            width = BTN_W * #CATEGORIES, square = true, height = BTN_H,
            getChecked = function(key) return pageCategory == key end,
            onToggle = function(key)
                if pageCategory == key then return end
                pageCategory = key
                Refresh(true)
            end,
        })
        seg:SetPoint("TOP", parent, "TOP", 0, y)
        y = y - (BTN_H + 12)
        category = pageCategory
    end

    ---------------------------------------------------------------------------
    --  The spec these rows edit: yours first.
    ---------------------------------------------------------------------------
    local current = LM.BucketKey()
    local specs = LM.GetSpecList()
    local specValues, specOrder = { _noLoc = true }, {}
    local function AddSpec(id, name)
        if specValues[id] then return end
        specValues[id] = LM.SpecName(id) or tostring(name)
        specOrder[#specOrder + 1] = id
    end
    for _, s in ipairs(specs) do if s.id == current then AddSpec(s.id, s.name) end end
    for _, s in ipairs(specs) do AddSpec(s.id, s.name) end
    if not (pageSpec and specValues[pageSpec]) then pageSpec = current end
    local spec = pageSpec
    if not spec then return y end

    local specRow
    specRow, h = W:DualRow(parent, y,
        { type = "dropdown", text = "Specialization", values = specValues, order = specOrder,
          getValue = function() return pageSpec end,
          setValue = function(v) pageSpec = v; Refresh(true) end,
          tooltip = "The specialization whose loadouts these rows set." },
        { type = "label", text = "" })
    y = y - h

    ---------------------------------------------------------------------------
    --  The pickers' choices: this spec's talent loadouts, the gear sets.
    ---------------------------------------------------------------------------
    local talents = LM.ListTalentLoadoutsForSpec(spec)
    local talentByKey = {}
    for _, t in ipairs(talents) do talentByKey[tostring(t.configID)] = t end
    local sets = LM.ListEquipmentSets()
    local setIcon = {}
    for _, s in ipairs(sets) do setIcon[s.name] = s.icon end

    local function Caption(row, text, x, fromRight)
        local fs = row:CreateFontString(nil, "OVERLAY")
        fs:SetFont(fontPath, 11, outline)
        fs:SetTextColor(0.5, 0.5, 0.5, 1)
        if fromRight then
            fs:SetPoint("LEFT", row, "RIGHT", -x, 0)
        else
            fs:SetPoint("LEFT", row, "LEFT", x, 0)
        end
        fs:SetText(EllesmereUI.L(text))
        return fs
    end

    local shade = false
    local function NextShade() shade = not shade; return shade end

    local function Section(title)
        _, h = W:SectionHeader(parent, title, y); y = y - h
        local head = CardRow(parent, y, HEAD_H, false)
        Caption(head, "Place", SIDE_PAD)
        Caption(head, "Talent Loadout", TALENT_X, true)
        Caption(head, "Gear Set", GEAR_X, true)
        y = y - HEAD_H
        shade = false
    end

    -- A sub-header inside a table (a raid's name over its bosses).
    local function SubHeader(text)
        local row = CardRow(parent, y, SUB_H, false)
        local fs = row:CreateFontString(nil, "OVERLAY")
        fs:SetFont(fontPath, 13, outline)
        fs:SetTextColor(0.85, 0.85, 0.85, 1)
        fs:SetPoint("LEFT", row, "LEFT", SIDE_PAD, 0)
        fs:SetText(text)
        y = y - SUB_H
        shade = false
    end

    local function Note(text)
        local row = CardRow(parent, y, SUB_H, NextShade())
        local fs = row:CreateFontString(nil, "OVERLAY")
        fs:SetFont(fontPath, 12, outline)
        fs:SetTextColor(0.5, 0.5, 0.5, 1)
        fs:SetPoint("LEFT", row, "LEFT", SIDE_PAD + INDENT, 0)
        fs:SetText(text)
        y = y - SUB_H
    end

    ---------------------------------------------------------------------------
    --  A row: one place (or a default) and its loadout. Both pickers write
    --  the row's whole loadout; both None clears it (back to the default).
    ---------------------------------------------------------------------------
    local function Row(label, act, isDefault, indent)
        local own = LM.PlaceLoadout(spec, act)
        local def = not isDefault and LM.DefaultLoadout(spec, act) or nil
        local row = CardRow(parent, y, ROW_H, NextShade())

        if isDefault then
            local eg = EllesmereUI.ELLESMERE_GREEN
            local bar = row:CreateTexture(nil, "ARTWORK")
            bar:SetColorTexture(eg.r, eg.g, eg.b, 0.9)
            bar:SetWidth(3)
            PP.Point(bar, "TOPLEFT", row, "TOPLEFT", 0, 0)
            PP.Point(bar, "BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
        end
        local nameFS = row:CreateFontString(nil, "OVERLAY")
        nameFS:SetFont(fontPath, 14, outline)
        nameFS:SetPoint("LEFT", row, "LEFT", SIDE_PAD + (indent and INDENT or 0), 0)
        nameFS:SetPoint("RIGHT", row, "RIGHT", -(TALENT_X + 10), 0)
        nameFS:SetJustifyH("LEFT")
        nameFS:SetWordWrap(false)
        if isDefault then
            local eg = EllesmereUI.ELLESMERE_GREEN
            nameFS:SetTextColor(eg.r, eg.g, eg.b, 1)
        else
            nameFS:SetTextColor(1, 1, 1, 1)
        end
        nameFS:SetText(label)

        -- The row's picks as they stand, and the write of a new pair.
        local function CurTalent()
            return own and own.talent and tostring(own.talent.configID) or NONE
        end
        local function CurGear() return own and own.gear or NONE end
        local function Write(talentKey, gear)
            local t = talentKey ~= NONE and talentByKey[talentKey] or nil
            local talent = t and { configID = t.configID, name = t.name, specID = spec } or nil
            if t == nil and talentKey ~= NONE and own and own.talent then
                talent = own.talent -- a pick this spec no longer lists stays as it was
            end
            if gear == NONE then gear = nil end
            if talent == nil and gear == nil then
                LM.ClearPlace(spec, act)
            else
                LM.AssignPlace(spec, act, gear, talent)
            end
            Refresh(true)
        end

        -- What None means on this row: the default's pick, "No swap" beside
        -- an own pick, or plain None.
        local function NoneText(defText)
            if own then return DIM .. EllesmereUI.L("No swap") .. "|r" end
            if def then
                return DIM .. EllesmereUI.Lf("Default: %s", defText or EllesmereUI.L("No swap")) .. "|r"
            end
            return DIM .. EllesmereUI.L("None") .. "|r"
        end

        -- Talent picker.
        local tValues, tOrder = { _noLoc = true }, { NONE }
        tValues[NONE] = NoneText(TalentText(def))
        for _, t in ipairs(talents) do
            local k = tostring(t.configID)
            tValues[k] = t.name
            tOrder[#tOrder + 1] = k
        end
        local curT = CurTalent()
        if curT ~= NONE and not tValues[curT] then
            tValues[curT] = TalentText(own) or curT
            tOrder[#tOrder + 1] = curT
        end
        local tDD = EllesmereUI.BuildDropdownControl(row, DD_W, row:GetFrameLevel() + 2, tValues, tOrder,
            CurTalent, function(v) Write(v, CurGear()) end)
        PP.Size(tDD, DD_W, 28)
        PP.Point(tDD, "LEFT", row, "RIGHT", -TALENT_X, 0)
        tDD._ttText = "The talent loadout to load here."

        -- Gear picker.
        local gValues, gOrder = { _noLoc = true }, { NONE }
        gValues[NONE] = NoneText(def and def.gear)
        for _, s in ipairs(sets) do
            gValues[s.name] = s.name
            gOrder[#gOrder + 1] = s.name
        end
        local curG = CurGear()
        if curG ~= NONE and not gValues[curG] then
            gValues[curG] = curG .. " " .. DIM .. "(" .. EllesmereUI.L("missing") .. ")|r"
            gOrder[#gOrder + 1] = curG
        end
        gValues._menuOpts = { icon = function(key)
            local icon = setIcon[key]
            if icon then return icon, 0.08, 0.92, 0.08, 0.92 end
        end }
        local gDD = EllesmereUI.BuildDropdownControl(row, DD_W, row:GetFrameLevel() + 2, gValues, gOrder,
            CurGear, function(v) Write(CurTalent(), v) end)
        PP.Size(gDD, DD_W, 28)
        PP.Point(gDD, "LEFT", row, "RIGHT", -GEAR_X, 0)
        gDD._ttText = "The gear set to wear here."

        y = y - ROW_H
    end

    local function Label(act) return EllesmereUI.L(LM.ActivityLabel(act)) end

    ---------------------------------------------------------------------------
    --  The pages
    ---------------------------------------------------------------------------
    if category == "dungeons" then
        Section("MYTHIC+ DUNGEONS")
        Row(EllesmereUI.L("Default"), "def:d", true)
        for _, d in ipairs(LM.SeasonDungeons()) do Row(d.name, "d:" .. d.id) end
    elseif category == "raids" then
        Section("RAIDS")
        Row(EllesmereUI.L("Default") .. " " .. DIM .. "(" .. Label("raid") .. ")|r", "raid", true)
        for _, raid in ipairs(LM.SeasonRaids()) do
            SubHeader(raid.name)
            local bosses = LM.RaidBosses(raid.id)
            if #bosses == 0 then
                Note(EllesmereUI.L("The bosses have not loaded yet."))
                if not bossRetry[raid.id] then
                    bossRetry[raid.id] = true
                    C_Timer.After(1, function()
                        if parent:IsVisible() then Refresh(true) end
                    end)
                end
            end
            for _, b in ipairs(bosses) do Row(b.name, LM.BossAct(raid.id, b.encounterID), false, true) end
        end
        Section("OTHER RAIDS")
        Row(Label("raidold"), "raidold")
    elseif category == "pvp" then
        Section("ARENAS")
        Row(EllesmereUI.L("Default"), "def:a", true)
        for _, m in ipairs(LM.PvpMaps("arena")) do Row(m.name, "a:" .. m.id) end
        Section("BATTLEGROUNDS")
        Row(EllesmereUI.L("Default"), "def:b", true)
        for _, m in ipairs(LM.PvpMaps("pvp")) do Row(m.name, "b:" .. m.id) end
    else
        Section("OTHER")
        Row(Label("tw"), "tw")
        Row(Label("delve"), "delve")
        Row(Label("world"), "world")
    end

    _, h = W:Spacer(parent, y, 20); y = y - h
    return y
end
