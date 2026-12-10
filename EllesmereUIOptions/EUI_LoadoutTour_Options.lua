if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_LoadoutTour_Options.lua  --  The Loadout Manager page's guided tour
--
--  A first-time walk through the page (owner 2026-12-09): a box in the tip
--  callout's look (EllesmereUI.BuildTipCallout) points at each control the
--  page's builders keep in ns.LoadoutTourAnchors, with Back, Next and Skip.
--  A step opens its section (ns.LoadoutSections.Open), waits for the
--  rebuild, scrolls its control into view and points at it; a control the
--  page does not have (no loadouts yet: no first row) falls back to its
--  section's header. It changes nothing but the open sections. Done or Skip
--  sets EllesmereUIDB.loadoutTourSeen; combat, closing the panel or leaving
--  the page end it unseen. The steps are ns.LoadoutRules.PageTourSteps.
--  ns.LoadoutTour = { MaybeStart(), Start(force, fromStep), Stop(markSeen), Running() }
-------------------------------------------------------------------------------
local ADDON_NAME = "EllesmereUIAuraBuffReminders"
local ns = EllesmereUI._ModuleNS[ADDON_NAME]
if not (ns and ns.Loadouts and ns.LoadoutRules and ns.LoadoutSections) then return end

local MODULE = ADDON_NAME
local PAGE_NAME = "Loadout Manager"
local BOX_W, ARROW = 360, 16
local BG_R, BG_G, BG_B = 0.077, 0.068, 0.058 -- the tip callout's background
local BTN_W, BTN_H, PAD = 64, 22, 12
-- Room kept above a control scrolled into view.
local SCROLL_MARGIN = 60
-- Room kept between the box and the content's sides.
local EDGE = 8

-- Tour state: running, the steps, the step shown, the box and its parts.
local T = { token = 0 }
local Tour = {}
local Place -- below: the box shown for the current step
ns.LoadoutTour = Tour

local function Ready()
    return EllesmereUI:IsShown() and not EllesmereUI._panelCollapsed
        and EllesmereUI:GetActiveModule() == MODULE
        and EllesmereUI:GetActivePage() == PAGE_NAME
        and EllesmereUI._panelBody and EllesmereUI._scrollFrame and true or false
end

function Tour.Running() return T.running and true or false end

-- The callout's arrow: a rotated square whose inner half the box edge clips.
local function ArrowTex(holder, layer, sub, size, r, g, b, a)
    local t = holder:CreateTexture(nil, layer, nil, sub)
    t:SetSize(size, size)
    t:SetPoint("CENTER")
    t:SetColorTexture(r, g, b, a)
    t:SetRotation(math.rad(45))
    if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(false); t:SetTexelSnappingBias(0) end
end
local function BuildArrow(box, up)
    local accent = EllesmereUI.ELLESMERE_GREEN
    local clip = CreateFrame("Frame", nil, box)
    clip:SetFrameLevel(box:GetFrameLevel() + 10)
    clip:SetClipsChildren(true)
    clip:SetSize(ARROW * 2, ARROW)
    local holder = CreateFrame("Frame", nil, clip)
    holder:SetFrameLevel(clip:GetFrameLevel() + 1)
    holder:SetSize(ARROW + 4, ARROW + 4)
    if up then
        clip:SetPoint("BOTTOM", box, "TOP", 0, -1)
        holder:SetPoint("CENTER", clip, "BOTTOM", 0, 0)
    else
        clip:SetPoint("TOP", box, "BOTTOM", 0, 1)
        holder:SetPoint("CENTER", clip, "TOP", 0, 0)
    end
    ArrowTex(holder, "ARTWORK", 7, ARROW + 2, accent.r, accent.g, accent.b, 0.18)
    ArrowTex(holder, "OVERLAY", 6, ARROW, BG_R, BG_G, BG_B, 1)
    clip:Hide()
    return clip
end

local function Button(box, text, onClick)
    local b = CreateFrame("Button", nil, box)
    b:SetSize(BTN_W, BTN_H)
    local _, _, lbl = EllesmereUI.MakeStyledButton(b, text, 11, EllesmereUI.RB_COLOURS, onClick)
    b._lbl = lbl
    return b
end

local function BuildBox()
    local accent = EllesmereUI.ELLESMERE_GREEN
    local box = CreateFrame("Frame", nil, EllesmereUI._panelBody)
    -- The panel's own strata, far above its page content (levels ~100-200) and
    -- below the dropdown lists (FULLSCREEN_DIALOG), so an open list covers the box.
    box:SetFrameStrata("DIALOG")
    box:SetFrameLevel(400)
    box:SetWidth(BOX_W)
    box:EnableMouse(true)
    box:Hide()
    local bg = EllesmereUI.SolidTex(box, "BACKGROUND", BG_R, BG_G, BG_B, 1)
    bg:SetAllPoints()
    EllesmereUI.MakeRoundedBorder(box, accent.r, accent.g, accent.b, 0.25, bg)
    box._up = BuildArrow(box, true)
    box._down = BuildArrow(box, false)

    local msg = EllesmereUI.MakeFont(box, 12, nil, 1, 1, 1, 0.85)
    msg:SetPoint("TOP", box, "TOP", 0, -17)
    msg:SetWidth(BOX_W - 30)
    msg:SetJustifyH("CENTER")
    msg:SetSpacing(6)
    box._msg = msg

    box._skip = Button(box, "Skip", function() Tour.Stop(true) end)
    box._skip:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", PAD + 2, PAD)
    box._next = Button(box, "Next", function() Tour.Go(T.index + 1) end)
    box._next:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -(PAD + 2), PAD)
    box._back = Button(box, "Back", function() Tour.Go(T.index - 1) end)
    box._back:SetPoint("RIGHT", box._next, "LEFT", -6, 0)

    local count = EllesmereUI.MakeFont(box, 11, nil, 1, 1, 1, 0.45)
    count:SetPoint("CENTER", box, "BOTTOMLEFT", BOX_W / 2, PAD + BTN_H / 2)
    box._count = count

    -- The panel closing (or folding) hides the box: the tour ends unseen.
    box:SetScript("OnHide", function()
        if T.running and not T.hiding then Tour.Stop(false) end
    end)
    -- A scrolled page: the box follows its control, or centres once it leaves.
    EllesmereUI._scrollFrame:HookScript("OnVerticalScroll", function()
        if T.running then Place() end
    end)
    T.box = box
    return box
end

-- The step's control, else its section's header (the page builder keeps
-- each section card's header as "section:<key>"); nil: the box centres.
local function Anchor(step)
    local anchors = ns.LoadoutTourAnchors
    if not anchors then return nil end
    local a = anchors[step.anchor]
    if a and a.IsVisible and a:IsVisible() then return a end
    a = anchors["section:" .. step.section]
    if a and a.IsVisible and a:IsVisible() then return a end
    return nil
end

-- The anchor's whole height inside the scroll area, shown.
local function OnScreen(a)
    if not (a and a.IsVisible and a:IsVisible()) then return false end
    local sf = EllesmereUI._scrollFrame
    local top, bottom, at, ab = sf:GetTop(), sf:GetBottom(), a:GetTop(), a:GetBottom()
    return (top and bottom and at and ab and ab >= bottom - 1 and at <= top + 1) and true or false
end

-- Scrolls the page so the anchor shows with room for the box under it,
-- unless it already shows with room under or over it.
local function ScrollTo(a)
    local sf = EllesmereUI._scrollFrame
    local child = sf and sf:GetScrollChild()
    if not (a and child and EllesmereUI.SmoothScrollTo) then return end
    local s, cs, as = sf:GetEffectiveScale(), child:GetEffectiveScale(), a:GetEffectiveScale()
    local top, bottom = sf:GetTop(), sf:GetBottom()
    local ct, at, ab = child:GetTop(), a:GetTop(), a:GetBottom()
    if not (top and bottom and ct and at and ab) then return end
    -- In the scroll frame's units.
    top, bottom = top * s, bottom * s
    ct, at, ab = ct * cs, at * as, ab * as
    local need = ((T.box and T.box:GetHeight() or 120) + ARROW) * s
    if at <= top + 1 and ab >= bottom - 1 and (ab - need >= bottom or at + need <= top) then return end
    EllesmereUI.SmoothScrollTo((ct - at) / s - SCROLL_MARGIN)
end

-- Fills the box for the step shown and points it at that step's control;
-- a control out of view centres it on the content.
function Place()
    local box, step = T.box, T.steps and T.steps[T.index]
    if not (T.running and box and step) then return end
    if not Ready() then return end

    local text = EllesmereUI.L(step.text)
    if T.index > 1 and not ns.Loadouts.DB().enabled then
        text = text .. "\n\n" .. EllesmereUI.L("Enable Loadout Manager under GENERAL to use this.")
    end
    box._msg:SetText(text)
    box._count:SetText(EllesmereUI.Lf("%d of %d", T.index, #T.steps))
    local last = T.index == #T.steps
    box._next._lbl:SetText(last and EllesmereUI.L("Done") or EllesmereUI.L("Next"))
    box._back:SetShown(T.index > 1)
    local h = math.ceil(17 + box._msg:GetStringHeight() + 16 + BTN_H + PAD)
    EllesmereUI.PanelPP.Size(box, BOX_W, h)

    box:ClearAllPoints()
    box._up:Hide()
    box._down:Hide()
    local sf = EllesmereUI._scrollFrame
    local a = Anchor(step)
    if a and OnScreen(a) then
        local gap = ARROW - 2
        -- Kept inside the content's width (the Enable switch sits at its
        -- right edge); the arrow stays on the control.
        local dx = 0
        local ax = a:GetCenter()
        local l, r = sf:GetLeft(), sf:GetRight()
        if ax and l and r then
            -- In the scroll frame's units, then the box's.
            local sfs = sf:GetEffectiveScale()
            local half = BOX_W / 2 * box:GetEffectiveScale() / sfs
            ax = ax * a:GetEffectiveScale() / sfs
            if ax - half < l + EDGE then dx = l + EDGE - (ax - half) end
            if ax + half > r - EDGE then dx = r - EDGE - (ax + half) end
            dx = dx * sfs / box:GetEffectiveScale()
            local most = BOX_W / 2 - ARROW - 12
            dx = math.max(-most, math.min(most, dx))
        end
        if a:GetBottom() - gap - h >= sf:GetBottom() then
            box:SetPoint("TOP", a, "BOTTOM", dx, -gap)
            box._up:ClearAllPoints()
            box._up:SetPoint("BOTTOM", box, "TOP", -dx, -1)
            box._up:Show()
        else
            box:SetPoint("BOTTOM", a, "TOP", dx, gap)
            box._down:ClearAllPoints()
            box._down:SetPoint("TOP", box, "BOTTOM", -dx, 1)
            box._down:Show()
        end
    else
        box:SetPoint("CENTER", sf, "CENTER", 0, 0)
    end
    if not box:IsShown() then EllesmereUI.ShowTipCallout(box) end
end

-- After the step's section is open and the page built: its control scrolled
-- into view, the box on it. A page still building (no anchors yet) gets a
-- few more frames.
local function ShowStep(token, tries)
    if T.token ~= token or not T.running then return end
    if not Ready() then return end
    local step = T.steps[T.index]
    local a = Anchor(step)
    if not a and tries > 0 then
        C_Timer.After(0.05, function() ShowStep(token, tries - 1) end)
        return
    end
    Place()
    if a then ScrollTo(a) end
end

-- Shows step i: its section opened first (a rebuild), the box after it.
function Tour.Go(i)
    if not T.running then return end
    if i > #T.steps then return Tour.Stop(true) end
    if i < 1 then i = 1 end
    T.index = i
    T.token = T.token + 1
    ns.LoadoutSections.Open(T.steps[i].section)
    local token = T.token
    C_Timer.After(0, function() ShowStep(token, 3) end)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function() Tour.Stop(false) end)

-- force: the checklist's "Show me" and "?", and /elm tour (also once seen);
-- fromStep: the step it starts at. The panel not on the Loadout Manager yet
-- (/elm tour opening it): the page's build starts it.
function Tour.Start(force, fromStep)
    if InCombatLockdown() or EllesmereUI._prebuilding then return end
    if not force and EllesmereUIDB and EllesmereUIDB.loadoutTourSeen then return end
    if not Ready() then
        if force then T.pending, T.pendingStep = true, fromStep end
        return
    end
    T.pending, T.pendingStep = nil, nil
    T.steps = ns.LoadoutRules.PageTourSteps(EllesmereUI.IS_FOREVER == true)
    if not T.box then BuildBox() end
    local wasRunning = T.running
    T.running = true
    events:RegisterEvent("PLAYER_REGEN_DISABLED")
    -- Off, the page holds only GENERAL: the build keeps the other sections
    -- while the tour runs.
    if not wasRunning and not ns.Loadouts.DB().enabled then EllesmereUI:RefreshPage(true) end
    Tour.Go(math.max(1, math.min(tonumber(fromStep) or 1, #T.steps)))
end

-- markSeen: Done or Skip. quiet: the module or page is being left, so the
-- page is not built again here (it is as it comes back).
function Tour.Stop(markSeen, quiet)
    T.pending, T.pendingStep = nil, nil
    if not T.running then return end
    T.running = nil
    T.token = T.token + 1
    events:UnregisterEvent("PLAYER_REGEN_DISABLED")
    if markSeen and EllesmereUIDB then EllesmereUIDB.loadoutTourSeen = true end
    if T.box then
        T.hiding = true
        T.box:Hide()
        T.hiding = nil
    end
    -- The page drops the other sections again while the Loadout Manager is
    -- off: now (a closed panel builds it at its next show), or as the kept
    -- page comes back.
    if not ns.Loadouts.DB().enabled then
        if not quiet and EllesmereUI:GetActiveModule() == MODULE and EllesmereUI:GetActivePage() == PAGE_NAME then
            EllesmereUI:RefreshPage(true)
        else
            T.stale = true
        end
    end
end

-- After each real build of the page (and each restore of the kept page or
-- panel show on it): the running tour points at the fresh controls;
-- otherwise a pending /elm tour, or the first-time start.
function Tour.MaybeStart()
    if EllesmereUI._prebuilding or not Ready() then return end
    if T.running then return Place() end
    if T.stale then
        T.stale = nil
        if not ns.Loadouts.DB().enabled then return EllesmereUI:RefreshPage(true) end
    end
    if InCombatLockdown() then return end
    if T.pending then return Tour.Start(true, T.pendingStep) end
    if EllesmereUIDB and EllesmereUIDB.loadoutTourSeen then return end
    Tour.Start(false)
end

EllesmereUI:RegisterOnShow(function()
    if EllesmereUI:GetActiveModule() == MODULE then C_Timer.After(0, Tour.MaybeStart) end
end)
EllesmereUI:RegisterOnHide(function() Tour.Stop(false) end)

-- Another page of the module: the tour ends unseen.
hooksecurefunc(EllesmereUI, "SelectPage", function()
    if T.running and EllesmereUI:GetActivePage() ~= PAGE_NAME then Tour.Stop(false, true) end
end)
