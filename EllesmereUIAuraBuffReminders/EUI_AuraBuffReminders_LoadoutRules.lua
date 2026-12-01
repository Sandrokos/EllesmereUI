if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-------------------------------------------------------------------------------
--  EUI_AuraBuffReminders_LoadoutRules.lua  --  Loadout Manager decision rules
--  The Loadout Manager's choices about gear that follows talents, kept free of
--  the game's API so they can be tested outside it
--  (.tools/tests/loadout_rules_test.lua). The runtime
--  (EUI_AuraBuffReminders_Loadouts.lua) reads the game and acts on the answer.
-------------------------------------------------------------------------------
local _, ns = ...
local R = {}

-- What a talent loadout becoming active does with its linked gear set.
-- o.by: who made it active: "manager" (the Loadout Manager's own swap for a
-- place), "player" (the talent panel or anything else) or "spec" (the player
-- changed spec). o.placeGear: the gear set the place's loadout names, if
-- any. A place that names gear keeps it; anything else wears the link.
function R.TalentGearAction(o)
    if not o.followOn or not o.linkedGear then return "none" end
    if o.by == "manager" and o.placeGear then return "none" end
    return "equip"
end

-- How a place check swaps: "none" when nothing would change, "ask" after the
-- player picked their own loadout here (never undone without a Yes) or in
-- Ask Before Swap, else "auto".
function R.RecheckMode(o)
    if not o.differs then return "none" end
    if o.playerPickedHere or o.askBeforeSwap then return "ask" end
    return "auto"
end

-- Whether a spec's selected loadout is a change from the last one seen.
-- The first sighting only records (opening the talent panel re-selects the
-- current loadout, and logging in is no change).
function R.IsRealChange(lastActive, specID, configID)
    local last = lastActive[specID]
    if last == nil then return false end
    return last ~= configID
end

local function Norm(name)
    return type(name) == "string" and name:match("^%s*(.-)%s*$"):lower() or nil
end

-- How many others use a gear set: the other talent loadouts linked to it and
-- the place loadouts (in any bucket) that name it. Names compare trimmed and
-- case-insensitive, as the Equipment Manager's do.
function R.SetUsers(talentGear, buckets, setName, exceptConfigID)
    local want = Norm(setName)
    if not want then return 0 end
    local n = 0
    for configID, name in pairs(talentGear) do
        if configID ~= exceptConfigID and Norm(name) == want then n = n + 1 end
    end
    for _, list in pairs(buckets) do
        if type(list) == "table" then
            for i = 1, #list do
                if Norm(list[i].gear) == want then n = n + 1 end
            end
        end
    end
    return n
end

-- Drops the links of talent loadouts that no longer exist. isLive(configID)
-- answers true, false, or nil while it cannot tell (the link stays).
-- Returns how many went.
function R.PruneLinks(talentGear, isLive)
    local dead = {}
    for configID in pairs(talentGear) do
        if isLive(configID) == false then dead[#dead + 1] = configID end
    end
    for i = 1, #dead do talentGear[dead[i]] = nil end
    return #dead
end

-- Whether a saved talent loadout still exists, from every spec's list of
-- them: lists = { { ok = read without error, ids = { configID, ... } }, ... }.
-- true when one holds it; false only when every list was read, none is
-- empty (an empty list is a catalog not loaded yet) and none holds it; else
-- nil (cannot tell).
function R.ConfigLiveness(configID, lists)
    local complete = #lists > 0
    for i = 1, #lists do
        local list = lists[i]
        local ids = list.ok and type(list.ids) == "table" and list.ids or nil
        if not ids or #ids == 0 then
            complete = false
        else
            for j = 1, #ids do
                if ids[j] == configID then return true end
            end
        end
    end
    if complete then return false end
    return nil
end

-- Whether a loadout's talents are the active build, from both talent
-- selections (comparable values): nil while either is unknown.
function R.LoadoutLanded(target, active)
    if target == nil or active == nil then return nil end
    return target == active
end

-- Who made a loadout active: "manager" when it is the one this module loaded
-- last (managerConfigID), else "spec" after a spec change, else "player".
function R.ChangeSource(o)
    if o.managerConfigID ~= nil and o.managerConfigID == o.configID then return "manager" end
    if o.specChanged then return "spec" end
    return "player"
end

-- s cut to maxChars UTF-8 characters, never inside one.
function R.TruncateUTF8(s, maxChars)
    local i, chars, len = 1, 0, #s
    while i <= len do
        if chars == maxChars then return s:sub(1, i - 1) end
        local b = s:byte(i)
        local size = (b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1
        i = i + size
        chars = chars + 1
    end
    return s
end

-- The Chat Messages level: "all", "warnings" or "off". Until one is stored,
-- the old Announce Swaps In Chat toggle decides (off there kept warnings).
local CHAT_LEVELS = { all = true, warnings = true, off = true }
function R.ChatLevel(stored, announce)
    if CHAT_LEVELS[stored] then return stored end
    if stored == nil and announce == false then return "warnings" end
    return "all"
end

-- Whether a chat line of a kind ("info" or "warning") prints at a level.
function R.ChatAllowed(level, kind)
    if level == "off" then return false end
    if level == "warnings" then return kind == "warning" end
    return true
end

if ns then ns.LoadoutRules = R end
return R
