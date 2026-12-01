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

if ns then ns.LoadoutRules = R end
return R
