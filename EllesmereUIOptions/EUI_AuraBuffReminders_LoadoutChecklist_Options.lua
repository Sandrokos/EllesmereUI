if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_LoadoutChecklist_Options.lua  --  The Loadout
--  Manager page's setup checklist (owner 2026-12-09, option C)
--
--  EUI_AuraBuffReminders_Loadouts_Options.lua calls ns._BuildLoadoutChecklist
--  first, on retail and WoW Forever, also while the manager is off. Three
--  steps (R.SetupSteps): a card with a progress bar and one tile each (check,
--  title, what to do, "Show me" starting the tour at the step), with "?"
--  (the whole tour) and Hide at the top right. All done, or hidden with
--  Hide, it is one line: "Setup: N of 3 done  .  Show  .  ?" where
--  Show opens the card again and ? starts the tour. The card follows the
--  page's rebuilds (every loadout write and the Enable switch rebuild it).
-------------------------------------------------------------------------------
local ADDON_NAME = "EllesmereUIAuraBuffReminders"
local ns = EllesmereUI._ModuleNS[ADDON_NAME]
local LM = ns and ns.Loadouts
if not LM then return end

local CreateFrame = EllesmereUI._Pool.CreateFrame
local PP = EllesmereUI.PanelPP
local FOREVER = EllesmereUI.IS_FOREVER == true
local Rules = ns.LoadoutRules

local PAD_Y, HEAD_H, TILE_H, GAP, GAP_BELOW = 14, 24, 92, 10, 10
local LINE_H = 34

-- An all-done card opened with Show, for the session.
local expandedDone = false

-- What each step says (R.SetupSteps keys), and the section it points at when
-- there is no tour to start.
local TEXTS = {
    enable = { "Enable Loadout Manager", "Choose whether it swaps on its own or asks first.", "general" },
    saveLoadout = { "Save a loadout", "Save your current talents, runes and gear as a loadout under Loadouts.", "loadouts" },
    places = { "Pick where each is used", "Dungeons, raids, PvP: places left empty use the default.", "activities" },
    gearSet = { "Make a gear set", "Make a set in the Equipment Manager to link to your talents.", nil },
    addLoadout = { "Add a loadout", "Pick activities, a gear set and a talent loadout, then press Add Loadout.", nil },
}

local function Text(parent, size, r, g, b, a)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:ClearAllPoints()
    fs:SetFont(EllesmereUI.GetFontPath("auraBuff") or EllesmereUI.EXPRESSWAY, size,
        EllesmereUI.GetFontOutlineFlag("auraBuff"))
    fs:SetTextColor(r, g, b, a)
    fs:SetJustifyH("LEFT")
    return fs
end

local function Refresh() EllesmereUI:RefreshPage(true) end

-- The state R.SetupSteps reads.
local function State()
    local SL = LM.Saved
    local s = { enabled = LM.DB().enabled and true or false }
    if FOREVER then
        s.hasSets = #LM.ListEquipmentSets() > 0
        local has = false
        for _, list in pairs(LM.Buckets()) do
            if type(list) == "table" and #list > 0 then has = true break end
        end
        s.hasLoadouts = has
    else
        s.saved = #(SL.List() or {}) > 0
        s.placed = SL.AnyPlace() and true or false
    end
    return s
end

local function Count(steps)
    local n = 0
    for _, st in ipairs(steps) do
        if st.done then n = n + 1 end
    end
    return n
end

local function StartTour(step)
    local tour = ns.LoadoutTour
    if tour and tour.Start then
        tour.Start(true, step and step.tourStep or nil)
        return
    end
    -- No tour: open the section the step points at.
    local t = step and TEXTS[step.key]
    if t and t[3] and ns.LoadoutSections and ns.LoadoutSections.Open then ns.LoadoutSections.Open(t[3]) end
end

-- A grey text link: grey, white on hover. minW: a wider click target for a
-- short label (centred in it).
local function Link(parent, label, onClick, minW)
    local b = CreateFrame("Button", nil, parent)
    b:ClearAllPoints()
    local fs = Text(b, 12, 0.66, 0.66, 0.68, 1)
    if minW then
        PP.Point(fs, "CENTER", b, "CENTER", 0, 0)
    else
        PP.Point(fs, "LEFT", b, "LEFT", 0, 0)
    end
    fs:SetText(label)
    PP.Size(b, math.max(math.ceil(fs:GetStringWidth()) + 2, minW or 0), 20)
    b:SetScript("OnEnter", function() fs:SetTextColor(1, 1, 1, 1) end)
    b:SetScript("OnLeave", function() fs:SetTextColor(0.66, 0.66, 0.68, 1) end)
    b:SetScript("OnClick", onClick)
    return b, fs
end

-- "?": the tour from its start.
local HELP_W = 22
local function ReplayTour()
    local tour = ns.LoadoutTour
    if tour and tour.Start then tour.Start(true) end
end

local function SetHidden(v)
    if EllesmereUIDB then EllesmereUIDB.loadoutChecklistHidden = v or nil end
end

-- One step's tile.
local function BuildTile(card, step, x, w, y)
    local t = TEXTS[step.key] or { step.key, "" }
    local tile = CreateFrame("Frame", nil, card)
    tile:ClearAllPoints()
    PP.Size(tile, w, TILE_H)
    PP.Point(tile, "TOPLEFT", card, "TOPLEFT", x, y)
    local bg = tile:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.25)
    EllesmereUI.MakeBorder(tile, 1, 1, 1, 0.12, PP)
    local dim = step.done and 0.6 or 1

    local box = CreateFrame("Frame", nil, tile)
    box:ClearAllPoints()
    PP.Size(box, 16, 16)
    PP.Point(box, "TOPLEFT", tile, "TOPLEFT", 12, -12)
    EllesmereUI.MakeBorder(box, 1, 1, 1, 0.5 * dim, PP)
    if step.done then
        local eg = EllesmereUI.ELLESMERE_GREEN
        local fill = box:CreateTexture(nil, "ARTWORK")
        fill:ClearAllPoints()
        PP.Point(fill, "TOPLEFT", box, "TOPLEFT", 3, -3)
        PP.Point(fill, "BOTTOMRIGHT", box, "BOTTOMRIGHT", -3, 3)
        fill:SetColorTexture(eg.r, eg.g, eg.b, 0.9)
    end

    local title = Text(tile, 13, 1, 1, 1, dim)
    PP.Point(title, "LEFT", box, "RIGHT", 8, 0)
    title:SetWidth(PP.Scale(w - 48))
    title:SetWordWrap(false)
    title:SetMaxLines(1)
    title:SetText(EllesmereUI.L(t[1]))

    local body = Text(tile, 11, 0.66, 0.66, 0.68, dim)
    PP.Point(body, "TOPLEFT", tile, "TOPLEFT", 12, -36)
    PP.Point(body, "TOPRIGHT", tile, "TOPRIGHT", -12, -36)
    body:SetWordWrap(true)
    body:SetMaxLines(3)
    body:SetJustifyV("TOP")
    body:SetText(EllesmereUI.L(t[2]))

    if step.done then
        local done = Text(tile, 11, 0.66, 0.66, 0.68, 0.7)
        PP.Point(done, "BOTTOMLEFT", tile, "BOTTOMLEFT", 12, 10)
        done:SetText(EllesmereUI.L("Done"))
    else
        local show = Link(tile, EllesmereUI.L("Show me"), function() StartTour(step) end)
        PP.Point(show, "BOTTOMLEFT", tile, "BOTTOMLEFT", 12, 6)
    end
end

function ns._BuildLoadoutChecklist(parent, y)
    local steps = Rules.SetupSteps(FOREVER, State())
    local total, done = #steps, Count(steps)
    local allDone = done == total
    local hidden = EllesmereUIDB and EllesmereUIDB.loadoutChecklistHidden and true or false
    local full
    if allDone then
        full = expandedDone
    else
        full = not hidden
    end
    local pad = EllesmereUI.CONTENT_PAD
    local cardW = parent:GetWidth() - pad * 2

    local card = CreateFrame("Frame", nil, parent)
    card:ClearAllPoints()
    local cardH = full and (PAD_Y * 2 + HEAD_H + GAP + TILE_H) or LINE_H
    PP.Size(card, cardW, cardH)
    PP.Point(card, "TOPLEFT", parent, "TOPLEFT", pad, y)

    if full then
        local bg = card:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0, 0, 0, 0.2)
        local eg = EllesmereUI.ELLESMERE_GREEN
        EllesmereUI.MakeBorder(card, eg.r, eg.g, eg.b, 0.5, PP)

        local title = Text(card, 14, 1, 1, 1, 1)
        PP.Point(title, "TOPLEFT", card, "TOPLEFT", 16, -PAD_Y - 4)
        title:SetText(EllesmereUI.L("Set up the Loadout Manager"))
        local count = Text(card, 12, 0.66, 0.66, 0.68, 1)
        PP.Point(count, "LEFT", title, "RIGHT", 12, 0)
        count:SetText(EllesmereUI.Lf("%1$d of %2$d done", done, total))

        -- The progress bar.
        local track = CreateFrame("Frame", nil, card)
        track:ClearAllPoints()
        PP.Size(track, 180, 6)
        PP.Point(track, "LEFT", count, "RIGHT", 14, 0)
        local tbg = track:CreateTexture(nil, "BACKGROUND")
        tbg:SetAllPoints()
        tbg:SetColorTexture(1, 1, 1, 0.15)
        if done > 0 then
            local fill = track:CreateTexture(nil, "ARTWORK")
            fill:ClearAllPoints()
            PP.Point(fill, "TOPLEFT", track, "TOPLEFT", 0, 0)
            PP.Point(fill, "BOTTOMLEFT", track, "BOTTOMLEFT", 0, 0)
            fill:SetWidth(PP.Scale(math.max(1, math.floor(180 * done / total))))
            fill:SetColorTexture(eg.r, eg.g, eg.b, 0.9)
        end

        local hide = Link(card, EllesmereUI.L("Hide"), function()
            SetHidden(true)
            expandedDone = false
            Refresh()
        end)
        PP.Point(hide, "TOPRIGHT", card, "TOPRIGHT", -16, -PAD_Y - 2)
        local help = Link(card, "?", ReplayTour, HELP_W)
        PP.Point(help, "RIGHT", hide, "LEFT", -8, 0)

        local tileW = math.floor((cardW - 32 - GAP * (total - 1)) / total)
        for i, step in ipairs(steps) do
            BuildTile(card, step, 16 + (i - 1) * (tileW + GAP), tileW, -(PAD_Y + HEAD_H + GAP))
        end
    else
        -- "Setup: N of 3 done  .  Show  .  ?"
        local dot = "  \194\183  "
        local head = Text(card, 12, 0.66, 0.66, 0.68, 1)
        PP.Point(head, "LEFT", card, "LEFT", 4, 0)
        head:SetText(EllesmereUI.Lf("Setup: %1$d of %2$d done", done, total) .. dot)
        local show = Link(card, EllesmereUI.L("Show"), function()
            if allDone then expandedDone = true else SetHidden(false) end
            Refresh()
        end)
        PP.Point(show, "LEFT", head, "RIGHT", 0, 0)
        local sep = Text(card, 12, 0.66, 0.66, 0.68, 1)
        PP.Point(sep, "LEFT", show, "RIGHT", 0, 0)
        sep:SetText(dot)
        local help = Link(card, "?", ReplayTour, HELP_W)
        PP.Point(help, "LEFT", sep, "RIGHT", -(HELP_W - 8) / 2, 0)
    end

    return y - cardH - GAP_BELOW
end
