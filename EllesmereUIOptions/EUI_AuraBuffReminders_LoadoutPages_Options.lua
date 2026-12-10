if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_LoadoutPages_Options.lua  --  The Loadout Manager's
--  ACTIVITIES section (retail, owner 2026-12-09)
--
--  EUI_AuraBuffReminders_Loadouts_Options.lua calls ns._BuildLoadoutCategory
--  for the section's body: a controls row (Show: All specs or one spec, and
--  the Dungeons | Raids | PvP | Other switcher, each with how many places in
--  it have their own pick), then the category's table: its Default row, then
--  one row per place (a raid's bosses each have their own). Each row has one
--  picker: Default (its Default row's loadout, shown grey) or a saved loadout
--  (LM.Saved). ns._LoadoutPlaceRow builds one row.
-------------------------------------------------------------------------------
local ADDON_NAME = "EllesmereUIAuraBuffReminders"
local ns = EllesmereUI._ModuleNS[ADDON_NAME]
local LM = ns and ns.Loadouts
if not LM or EllesmereUI.IS_FOREVER == true then return end

local CreateFrame = EllesmereUI._Pool.CreateFrame
local PP = EllesmereUI.PanelPP
local DIM = EllesmereUI.COLOR_CODES.DIM

-- The pickers' own keys (a loadout's key is "lo:<id>").
local DEFAULT, NONE, NEW = "__default__", "__none__", "__new__"
local ANY = "any" -- gear-only loadouts' group

-- The Show filter ("all" or a spec ID) and the category shown, kept for the session.
local pageFilter = "all"
local pageCategory = "dungeons"
local CATEGORIES = { "dungeons", "raids", "pvp", "other" }
-- The raids whose bosses could not be read yet: one retry per raid a session.
local bossRetry = {}
-- The season raids folded shut, by instance ID (missing = open), for the session.
local raidFolded = {}
local Rules = ns.LoadoutRules

local function Refresh(force) EllesmereUI:RefreshPage(force and true or nil) end

local ROW_H, HEAD_H, SUB_H, CTRL_H, SIDE_PAD, INDENT = 40, 22, 30, 46, 20, 20
local PICK_W, SHOW_W, SEG_W, SEG_H = 300, 180, 110, 26

local function Text(parent, size, r, g, b, a)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(EllesmereUI.GetFontPath("auraBuff") or EllesmereUI.EXPRESSWAY, size,
        EllesmereUI.GetFontOutlineFlag("auraBuff"))
    fs:SetTextColor(r, g, b, a)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    fs:SetMaxLines(1)
    return fs
end

local function SpecIcon(specID)
    if not specID or not GetSpecializationInfoByID then return nil end
    return (select(4, GetSpecializationInfoByID(specID)))
end

-------------------------------------------------------------------------------
--  The loadouts the pickers offer, read again once per frame: grouped by
--  spec (SL.List's order, your spec first), gear-only loadouts last.
-------------------------------------------------------------------------------
local choices, choicesAt
local function Choices()
    local now = GetTime()
    if choices and choicesAt == now then return choices end
    choicesAt = now
    local groups, byKey = {}, {}
    for _, lo in ipairs(LM.Saved.List() or {}) do
        local key = lo.specID or ANY
        local g = byKey[key]
        if not g then
            g = { key = key, rows = {} }
            byKey[key] = g
            groups[#groups + 1] = g
        end
        g.rows[#g.rows + 1] = lo
    end
    local current = LM.GetCurrentSpecID()
    for i, g in ipairs(groups) do
        if g.key == current and i > 1 then
            table.remove(groups, i)
            table.insert(groups, 1, g)
            break
        end
    end
    local setIcons = {}
    for _, s in ipairs(LM.ListEquipmentSets()) do setIcons[s.name] = s.icon end
    choices = { groups = groups, setIcons = setIcons }
    return choices
end

-- A loadout's icon: its spec's, else (gear-only) its set's.
local function LoadoutIcon(lo, c)
    if not lo then return nil end
    return SpecIcon(lo.specID) or (lo.gear and c.setIcons[lo.gear]) or nil
end

-------------------------------------------------------------------------------
--  One place's row: its name (an "own pick" tag while it picks a loadout of
--  its own), and one picker at the right. opts:
--    isDefault  a category's Default row (green bar; its first choice is None)
--    indent     indented under a sub-header (a raid's bosses)
--    shade      the alternating row shade
--    first      the table's first row (the tour's "table" anchor)
--  A place row's first choice is "Default (<its Default's loadout>)"; a place
--  with no Default (Other, older raids) offers None. Returns y below the row.
-------------------------------------------------------------------------------
function ns._LoadoutPlaceRow(parent, y, act, label, opts)
    opts = opts or {}
    local SL = LM.Saved
    local c = Choices()
    local isDefault = opts.isDefault and true or false
    local defKey = not isDefault and LM.DefaultKeyOf(act) or nil
    local row = ns.CardRow(parent, y, ROW_H, opts.shade)
    local eg = EllesmereUI.ELLESMERE_GREEN

    if isDefault then
        local bar = row:CreateTexture(nil, "ARTWORK")
        bar:SetColorTexture(eg.r, eg.g, eg.b, 0.9)
        bar:SetWidth(3)
        PP.Point(bar, "TOPLEFT", row, "TOPLEFT", 0, 0)
        PP.Point(bar, "BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    end

    -- The name, cut short of the tag and the picker.
    local x = SIDE_PAD + (opts.indent and INDENT or 0)
    local nameFS = Text(row, opts.indent and 13 or 14, 1, 1, 1, 1)
    if isDefault then nameFS:SetTextColor(eg.r, eg.g, eg.b, 1) end
    nameFS:SetPoint("LEFT", row, "LEFT", x, 0)
    nameFS:SetText(label)
    local maxW = row:GetWidth() - x - SIDE_PAD - PICK_W - 90
    if maxW > 0 and nameFS:GetStringWidth() > maxW then nameFS:SetWidth(maxW) end

    -- The "own pick" tag, after the name.
    local tag = CreateFrame("Frame", nil, row)
    local tagFS = Text(tag, 10, 0.8, 0.8, 0.8, 1)
    tagFS:SetPoint("CENTER", tag, "CENTER", 0, 0)
    tagFS:SetText(EllesmereUI.L("own pick"))
    PP.Size(tag, math.ceil(tagFS:GetStringWidth()) + 12, 16)
    PP.Point(tag, "LEFT", nameFS, "RIGHT", 8, 0)
    EllesmereUI.MakeBorder(tag, 1, 1, 1, 0.3, PP)
    tag:Hide()

    -- The picker's choices.
    local values, order, icons = { _noLoc = true }, {}, {}
    if defKey then
        local d = SL.Get(SL.Place(defKey))
        values[DEFAULT] = EllesmereUI.Lf("Default (%s)", d and d.name or EllesmereUI.L("None"))
        order[1] = DEFAULT
    else
        values[NONE] = EllesmereUI.L("None")
        order[1] = NONE
    end
    local divider = 0
    for _, g in ipairs(c.groups) do
        if pageFilter == "all" or g.key == ANY or g.key == pageFilter then
            divider = divider + 1
            order[#order + 1] = "---" .. divider
            for _, lo in ipairs(g.rows) do
                local key = "lo:" .. lo.id
                values[key] = tostring(lo.name)
                icons[key] = LoadoutIcon(lo, c)
                order[#order + 1] = key
            end
        end
    end
    order[#order + 1] = "---new"
    values[NEW] = { text = EllesmereUI.L("+ New loadout..."), action = function()
        if not ns.ShowLoadoutDialog then return end
        ns.ShowLoadoutDialog(nil, function(id)
            if id then LM.Saved.SetPlace(act, id) end
        end)
    end }
    order[#order + 1] = NEW
    values._menuOpts = { icon = function(key)
        local icon = icons[key]
        if icon then return icon, 0.08, 0.92, 0.08, 0.92 end
    end }

    local function Cur()
        local id = SL.Place(act)
        if id then return "lo:" .. id end
        return defKey and DEFAULT or NONE
    end
    -- Every write goes through SL, which builds the page again (LM._Edited).
    local dd, ddLbl = EllesmereUI.BuildDropdownControl(row, PICK_W, row:GetFrameLevel() + 2, values, order,
        Cur, function(v)
            if v == DEFAULT or v == NONE then
                SL.SetPlace(act, nil)
            else
                local id = tonumber(tostring(v):match("^lo:(%d+)$"))
                if id then SL.SetPlace(act, id) end
            end
        end)
    PP.Size(dd, PICK_W, 28)
    PP.Point(dd, "RIGHT", row, "RIGHT", -SIDE_PAD, 0)
    dd._ttText = isDefault and "The loadout for every place here without its own pick."
        or "The loadout that loads here. Default uses the Default row's."
    local ddIcon = dd:CreateTexture(nil, "OVERLAY")
    ddIcon:SetSize(16, 16)
    ddIcon:SetPoint("LEFT", dd, "LEFT", 10, 0)
    ddIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    -- The pick as the button shows it: the loadout with its icon, else
    -- grey "Default: <loadout>" (or None). Read again on every repaint.
    local function Paint()
        local own = SL.Get(SL.Place(act))
        tag:SetShown(own ~= nil and not isDefault)
        local icon = own and LoadoutIcon(own, Choices())
        ddIcon:SetShown(icon ~= nil)
        if icon then ddIcon:SetTexture(icon) end
        ddLbl:SetPoint("LEFT", dd, "LEFT", icon and 32 or 12, 0)
        if own then
            ddLbl:SetText(tostring(own.name))
        elseif defKey then
            local d = SL.Get(SL.Place(defKey))
            ddLbl:SetText(DIM .. EllesmereUI.Lf("Default: %s", d and d.name or EllesmereUI.L("None")) .. "|r")
        else
            ddLbl:SetText(DIM .. EllesmereUI.L("None") .. "|r")
        end
    end
    Paint()
    EllesmereUI.RegisterWidgetRefresh(Paint)

    if opts.first and ns.LoadoutTourAnchors then ns.LoadoutTourAnchors.table = row end
    return y - ROW_H
end

-------------------------------------------------------------------------------
--  The places of a category with a pick of their own count on its button
--  (the Default rows do not).
-------------------------------------------------------------------------------
local function CategoryActs(category)
    local acts = {}
    if category == "dungeons" then
        for _, d in ipairs(LM.SeasonDungeons()) do acts[#acts + 1] = "d:" .. d.id end
    elseif category == "raids" then
        for _, raid in ipairs(LM.SeasonRaids()) do
            for _, b in ipairs(LM.RaidBosses(raid.id)) do acts[#acts + 1] = LM.BossAct(raid.id, b.encounterID) end
        end
        acts[#acts + 1] = "raidold"
    elseif category == "pvp" then
        for _, m in ipairs(LM.PvpMaps("arena")) do acts[#acts + 1] = "a:" .. m.id end
        for _, m in ipairs(LM.PvpMaps("pvp")) do acts[#acts + 1] = "b:" .. m.id end
    else
        acts[1], acts[2], acts[3] = "tw", "delve", "world"
    end
    return acts
end

-- The controls row: Show (All specs, then each spec, yours first) and the
-- category switcher.
local function BuildControls(parent, y)
    local row = CreateFrame("Frame", nil, parent)
    PP.Size(row, parent:GetWidth() - EllesmereUI.CONTENT_PAD * 2, CTRL_H)
    PP.Point(row, "TOPLEFT", parent, "TOPLEFT", EllesmereUI.CONTENT_PAD, y)

    local values, order, icons = { _noLoc = true, all = EllesmereUI.L("All specs") }, { "all" }, {}
    local current = LM.GetCurrentSpecID()
    local function AddSpec(id, name)
        if values[id] then return end
        values[id] = tostring(LM.SpecName(id) or name)
        icons[id] = SpecIcon(id)
        order[#order + 1] = id
    end
    local specs = LM.GetSpecList()
    for _, s in ipairs(specs) do if s.id == current then AddSpec(s.id, s.name) end end
    for _, s in ipairs(specs) do AddSpec(s.id, s.name) end
    if not values[pageFilter] then pageFilter = "all" end
    values._menuOpts = { icon = function(key)
        local icon = icons[key]
        if icon then return icon, 0.08, 0.92, 0.08, 0.92 end
    end }

    local showFS = Text(row, 13, 1, 1, 1, 0.9)
    showFS:SetPoint("LEFT", row, "LEFT", SIDE_PAD, 0)
    showFS:SetText(EllesmereUI.L("Show"))
    local showDD = EllesmereUI.BuildDropdownControl(row, SHOW_W, row:GetFrameLevel() + 2, values, order,
        function() return pageFilter end,
        function(v)
            if v == pageFilter then return end
            pageFilter = v
            Refresh(true)
        end)
    PP.Size(showDD, SHOW_W, 28)
    PP.Point(showDD, "LEFT", showFS, "RIGHT", 10, 0)
    showDD._ttText = "Lists one spec's loadouts in the pickers (gear-only loadouts always show)."
    showDD._undoView = true -- a view switch: no undo step, no barrier
    if ns.LoadoutTourAnchors then ns.LoadoutTourAnchors.filter = showDD end

    local names = {
        dungeons = EllesmereUI.L("Dungeons"), raids = EllesmereUI.L("Raids"),
        pvp = EllesmereUI.L("PvP"), other = EllesmereUI.L("Other"),
    }
    local labels = {}
    for _, key in ipairs(CATEGORIES) do
        local n = LM.Saved.PlaceCount(CategoryActs(key)) or 0
        labels[key] = n > 0 and (names[key] .. "  " .. DIM .. n .. "|r") or names[key]
    end
    local seg = EllesmereUI.BuildSegmentedControl({
        parent = row, keys = CATEGORIES, labels = labels,
        width = SEG_W * #CATEGORIES, square = true, height = SEG_H, undo = false,
        getChecked = function(key) return pageCategory == key end,
        onToggle = function(key)
            if pageCategory == key then return end
            pageCategory = key
            Refresh(true)
        end,
    })
    seg:SetPoint("LEFT", showDD, "RIGHT", 24, 0)
    return y - CTRL_H
end

-------------------------------------------------------------------------------
--  The ACTIVITIES section's body. The search pre-build indexes none of it
--  (the rows are the player's picks, not settings).
-------------------------------------------------------------------------------
function ns._BuildLoadoutCategory(parent, y)
    if EllesmereUI._prebuilding then return y end
    local W = EllesmereUI.Widgets
    local CardRow = ns.CardRow
    local _, h

    y = BuildControls(parent, y)
    local category = pageCategory

    local shade, first = false, true
    local function Section(title)
        _, h = W:SectionHeader(parent, title, y); y = y - h
        local head = CardRow(parent, y, HEAD_H, false)
        local placeFS = Text(head, 11, 0.5, 0.5, 0.5, 1)
        placeFS:SetPoint("LEFT", head, "LEFT", SIDE_PAD, 0)
        placeFS:SetText(EllesmereUI.L("Place"))
        local pickFS = Text(head, 11, 0.5, 0.5, 0.5, 1)
        pickFS:SetPoint("LEFT", head, "RIGHT", -(SIDE_PAD + PICK_W), 0)
        pickFS:SetText(EllesmereUI.L("Loadout"))
        y = y - HEAD_H
        shade = false
    end

    -- A season raid's header: fold arrow, name, a "This season" tag and how
    -- many bosses have their own pick. A click folds it (view state only).
    local function RaidHeader(raid, n, own)
        local row = CardRow(parent, y, SUB_H, false)
        local open = not raidFolded[raid.id]
        local btn = CreateFrame("Button", nil, row)
        btn:SetAllPoints(row)
        local arrow = btn:CreateTexture(nil, "ARTWORK")
        arrow:SetTexture(EllesmereUI.ICONS_PATH .. "eui-arrow.png")
        arrow:SetSize(18, 18)
        arrow:SetPoint("LEFT", btn, "LEFT", SIDE_PAD - 4, 0)
        arrow:SetRotation(open and 0 or math.pi / 2)
        local fs = Text(btn, 13, 0.85, 0.85, 0.85, 1)
        fs:SetPoint("LEFT", arrow, "RIGHT", 4, 0)
        fs:SetText(raid.name)
        local tag = CreateFrame("Frame", nil, btn)
        local tagFS = Text(tag, 10, 0.8, 0.8, 0.8, 1)
        tagFS:SetPoint("CENTER", tag, "CENTER", 0, 0)
        tagFS:SetText(EllesmereUI.L("This season"))
        PP.Size(tag, math.ceil(tagFS:GetStringWidth()) + 12, 16)
        PP.Point(tag, "LEFT", fs, "RIGHT", 8, 0)
        EllesmereUI.MakeBorder(tag, 1, 1, 1, 0.3, PP)
        if n > 0 then
            local sum = Text(btn, 12, 0.5, 0.5, 0.5, 1)
            sum:SetPoint("RIGHT", btn, "RIGHT", -SIDE_PAD, 0)
            sum:SetJustifyH("RIGHT")
            sum:SetText(own > 0 and EllesmereUI.Lf("%1$d bosses \194\183 %2$d with their own pick", n, own)
                or EllesmereUI.Lf("%d bosses \194\183 all follow Default", n))
        end
        local function Hover(on)
            arrow:SetVertexColor(1, 1, 1, on and 1 or 0.7)
            fs:SetTextColor(1, 1, 1, on and 1 or 0.85)
        end
        Hover(false)
        btn:SetScript("OnEnter", function() Hover(true) end)
        btn:SetScript("OnLeave", function() Hover(false) end)
        btn:SetScript("OnClick", function()
            raidFolded[raid.id] = open and true or nil
            Refresh(true)
        end)
        y = y - SUB_H
        shade = false
        return open
    end

    local function Note(text)
        shade = not shade
        local row = CardRow(parent, y, SUB_H, shade)
        local fs = Text(row, 12, 0.5, 0.5, 0.5, 1)
        fs:SetPoint("LEFT", row, "LEFT", SIDE_PAD + INDENT, 0)
        fs:SetText(text)
        y = y - SUB_H
    end

    local function Row(label, act, isDefault, indent)
        shade = not shade
        y = ns._LoadoutPlaceRow(parent, y, act, label,
            { isDefault = isDefault, indent = indent, shade = shade, first = first })
        first = false
    end

    local function Label(act) return EllesmereUI.L(LM.ActivityLabel(act)) end

    if category == "dungeons" then
        Section("MYTHIC+ DUNGEONS")
        Row(EllesmereUI.L("Default"), "def:d", true)
        for _, d in ipairs(LM.SeasonDungeons()) do Row(d.name, "d:" .. d.id) end
    elseif category == "raids" then
        Section("RAIDS")
        Row(EllesmereUI.L("Default") .. " " .. DIM .. "(" .. Label("raid") .. ")|r", "raid", true)
        local raids, counts, bossesOf = LM.SeasonRaids(), {}, {}
        for _, raid in ipairs(raids) do
            bossesOf[raid.id] = LM.RaidBosses(raid.id)
            counts[raid.id] = #bossesOf[raid.id]
        end
        for _, raid in ipairs(Rules.MainRaidFirst(raids, counts)) do
            local bosses = bossesOf[raid.id]
            local own = 0
            for _, b in ipairs(bosses) do
                if LM.Saved.Place(LM.BossAct(raid.id, b.encounterID)) then own = own + 1 end
            end
            local open = RaidHeader(raid, #bosses, own)
            if #bosses == 0 then
                if open then Note(EllesmereUI.L("The bosses have not loaded yet.")) end
                if not bossRetry[raid.id] then
                    bossRetry[raid.id] = true
                    C_Timer.After(1, function()
                        if parent:IsVisible() then Refresh(true) end
                    end)
                end
            end
            if open then
                for _, b in ipairs(bosses) do Row(b.name, LM.BossAct(raid.id, b.encounterID), false, true) end
            end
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

    -- The hint under a table with a Default row.
    if category ~= "other" then
        local holder = CreateFrame("Frame", nil, parent)
        PP.Size(holder, parent:GetWidth() - EllesmereUI.CONTENT_PAD * 2, 30)
        PP.Point(holder, "TOPLEFT", parent, "TOPLEFT", EllesmereUI.CONTENT_PAD, y)
        local hint = Text(holder, 12, 0.5, 0.5, 0.5, 1)
        hint:SetPoint("LEFT", holder, "LEFT", SIDE_PAD, 0)
        hint:SetText(EllesmereUI.L("Grey picks come from Default."))
        y = y - 30
    end

    _, h = W:Spacer(parent, y, 20); y = y - h
    return y
end
