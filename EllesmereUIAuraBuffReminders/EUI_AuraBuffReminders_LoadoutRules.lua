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

-------------------------------------------------------------------------------
--  Raid bosses (owner 2026-12-03): a boss of this season's raid is an
--  activity of its own, "rb:<instanceID>:<encounterID>" (the map instance ID
--  and the DungeonEncounterID ENCOUNTER_END reports).
-------------------------------------------------------------------------------
function R.BossAct(instanceID, encounterID)
    return ("rb:%d:%d"):format(instanceID, encounterID)
end

-- A boss activity's instance and encounter IDs, or nil for any other key.
function R.ParseBossAct(key)
    if type(key) ~= "string" then return nil end
    local i, e = key:match("^rb:(%d+):(%d+)$")
    if not i then return nil end
    return tonumber(i), tonumber(e)
end

-- The bosses ({ encounterID, name }, in journal order) not killed (a set by
-- encounterID) and in this run (inRun: a set by encounterID, or nil when
-- every boss is: Raid Finder plays one wing at a time).
function R.AliveBosses(bosses, killed, inRun)
    local alive = {}
    for i = 1, #bosses do
        local b = bosses[i]
        if not killed[b.encounterID] and (inRun == nil or inRun[b.encounterID]) then
            alive[#alive + 1] = b
        end
    end
    return alive
end

-- The picker's choices: needOf(boss) is the loadout a boss needs (a table, or
-- nil for none). One choice per loadout, in first-seen order, with the names
-- of the bosses that need it: { { lo = loadout, names = { ... } }, ... }.
function R.GroupChoices(bosses, needOf)
    local choices, byLo = {}, {}
    for i = 1, #bosses do
        local b = bosses[i]
        local lo = needOf(b)
        if lo then
            local c = byLo[lo]
            if not c then
                c = { lo = lo, names = {} }
                byLo[lo] = c
                choices[#choices + 1] = c
            end
            c.names[#c.names + 1] = b.name
        end
    end
    return choices
end

-- What a raid check does with its choices: "none", "single" (the usual
-- swap, or Ask Before Swap's Yes / No) or "picker".
function R.BossPath(choices)
    if #choices == 0 then return "none" end
    if #choices == 1 then return "single" end
    return "picker"
end

-- Omnium Folio runes. saved: { [nodeID] = entryID }. nodes: { [nodeID] =
-- { purchased, active = entryID, entries = { [entryID] = true }, posX, posY } }.
-- The selections that put saved runes back: a node still bought, still
-- offering the entry, with another entry active. Sorted by node ID.
function R.RuneChanges(saved, nodes)
    local changes = {}
    if type(saved) ~= "table" or type(nodes) ~= "table" then return changes end
    for nodeID, entryID in pairs(saved) do
        local node = nodes[nodeID]
        if node and node.purchased and node.entries and node.entries[entryID] and node.active ~= entryID then
            changes[#changes + 1] = { nodeID = nodeID, entryID = entryID }
        end
    end
    table.sort(changes, function(a, b) return a.nodeID < b.nodeID end)
    return changes
end

-- The Folio's row numbers: top to bottom, then left to right.
function R.RuneRows(nodes)
    local list = {}
    for nodeID, node in pairs(nodes or {}) do
        list[#list + 1] = { id = nodeID, y = node.posY or 0, x = node.posX or 0 }
    end
    table.sort(list, function(a, b)
        if a.y ~= b.y then return a.y < b.y end
        if a.x ~= b.x then return a.x < b.x end
        return a.id < b.id
    end)
    local rows = {}
    for i = 1, #list do rows[list[i].id] = i end
    return rows
end

-- What Switch does: "combat" (nothing, in combat), "active" (nothing, it is
-- on), "spec" (change spec first) or "load" (load the loadout).
function R.SwitchStep(o)
    if o.inCombat then return "combat" end
    if o.currentSpecID ~= o.targetSpecID then return "spec" end
    if o.activeConfigID ~= nil and o.activeConfigID == o.targetConfigID then return "active" end
    return "load"
end

-- A player cast event while Switch waits on its spec change: "track" (the
-- spec change's cast started), "drop" (it failed, or failed before starting)
-- or "none". specCast: whether the game calls the spell a spec change; nil
-- where it cannot be told, and the first cast to start is taken for it.
function R.SwitchCastStep(o)
    if o.specCast == false then return "none" end
    if o.event == "UNIT_SPELLCAST_START" then
        return o.pendingGUID == nil and "track" or "none"
    end
    if o.event == "UNIT_SPELLCAST_FAILED" or o.event == "UNIT_SPELLCAST_INTERRUPTED" then
        if o.pendingGUID == nil or o.castGUID == o.pendingGUID then return "drop" end
    end
    return "none"
end

-- Whether a swap request may run: never with the Loadout Manager off; a
-- Switch pick (manual) always, being the player's own; Gear Follows Talents
-- on its own switch (followOn); any other on its Auto-Swap channel.
function R.RequestChannelOn(o)
    if not o.enabled then return false end
    if o.manual then return true end
    if o.follow and o.followOn then return true end
    return o.channelOn and true or false
end

-- What the game answered to a talent load: "sent" (its events end it),
-- "done" (nothing to change: it is on, and no event comes) or "failed".
function R.LoadOutcome(o)
    if not o.ok or o.commitFailed or o.result == o.error then return "failed" end
    if o.result ~= nil and o.result == o.noChange then return "done" end
    return "sent"
end

-- A talent load that was accepted, with no cast of its own seen: after a spec
-- change the game can take it and never do it (trace 2026-12-07). Each later
-- talent event sends it again: "send", "wait", or "fail" once sent max times.
function R.LoadResend(o)
    if o.cast or o.busy or o.matches then return "wait" end
    return o.sends < o.max and "send" or "fail"
end

-- A gear swap being verified: "done" (worn, or the game says it worked and
-- its last items are landing), "report" (the game says it did not) or "wait".
function R.SwapVerdict(o)
    if o.equipped then return "done" end
    if not o.finished then return "wait" end
    return o.result and "done" or "report"
end

-- Switch's load once the spec has changed: "load" when the new spec lists
-- the loadout and no commit is running, or when the list is in without it
-- (the load then says what is wrong); "wait" until then; "drop" once the
-- spec moved on.
function R.SwitchLoadStep(o)
    if o.specChanged then return "drop" end
    if o.settled and (o.listed or o.listLoaded) then return "load" end
    return "wait"
end

-- A loadout landing with a spec change while Switch heads for another of
-- that spec's loadouts is only on the way: its runes and gear wait for the
-- pick (its rune commit blocked the pick's load, trace 2026-12-07).
function R.SpecLandFollows(o)
    return not (o.by == "spec" and o.switching)
end

-- Switch across specs: the spec landed with the picked loadout already
-- selected (the spec's own last loadout), so there is no load to wait for;
-- only its gear (and runes) follow.
function R.PickAlreadySelected(o)
    return o.targetConfigID ~= nil and o.selectedConfigID == o.targetConfigID
end

-- The old data can become saved loadouts: the specs (a count) and your spec
-- are known, and every talent loadout's spec is (unknown: one is not), or
-- the game said its lists are loaded (what is still unknown stays so).
function R.MigrateReady(o)
    if (o.specs or 0) == 0 or o.current == nil then return false end
    return not o.unknown or o.loaded == true
end

-- A delve: a scenario at the Delves difficulty, or one the game reports in
-- progress (C_PartyInfo.IsDelveInProgress, as LoadoutLocker reads it): the
-- difficulty can be missing when you zone in.
function R.IsDelve(kind, delveDifficulty, inProgress)
    if inProgress then return true end
    return kind == "scenario" and delveDifficulty and true or false
end

-- What /elm was asked: "trace", "trace copy", "save", "tour", "preview raid", "preview swap",
-- "preview help" (preview with no known target) or "open" (the tab).
function R.SlashCommand(msg)
    local words = {}
    for w in tostring(msg or ""):lower():gmatch("%S+") do words[#words + 1] = w end
    local first = words[1]
    if first == "trace" and words[2] == "copy" then return "trace copy" end
    if first == "trace" or first == "save" or first == "tour" then return first end
    if first == "preview" then
        if words[2] == "raid" or words[2] == "swap" then return "preview " .. words[2] end
        return "preview help"
    end
    return "open"
end

-- The trace kept for /elm trace copy: adds a line heard at now (seconds),
-- colour codes dropped. The same line again only counts up; past max lines
-- the oldest goes.
function R.TraceAdd(log, now, line, max)
    line = tostring(line):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local last = log[#log]
    if last and last.line == line then
        last.count, last.upTo = last.count + 1, now
        return
    end
    if #log >= max then table.remove(log, 1) end
    log[#log + 1] = { at = now, line = line, count = 1 }
end
-- The trace as text, timed from its first line; nil when it is empty.
function R.TraceText(log)
    if #log == 0 then return nil end
    local start, out = log[1].at, {}
    for i, e in ipairs(log) do
        out[i] = ("+%.3f  %s"):format(e.at - start, e.line)
            .. (e.count > 1 and ("  (x%d, last +%.3f)"):format(e.count, e.upTo - start) or "")
    end
    return table.concat(out, "\n")
end

-------------------------------------------------------------------------------
--  Saved loadouts (owner 2026-12-09): a loadout is a saved object
--  { id, name, specID, configID, talentName, gear, runes }; a place maps to
--  one by id.
-------------------------------------------------------------------------------
-- The saved loadouts the old data holds. o = { buckets (per-spec lists of
-- { gear, talent, acts }), talentGear, talentRunes, current (the spec now
-- active), specOrder, nameOf(configID), specOf(configID) }. One loadout per
-- distinct (talents, gear) pair, however many buckets hold it. A place's pick
-- is for every spec where its talents name the spec that held it: the current
-- spec's, else the first in spec order. Every other pick stays its own spec's
-- (R.SpecKey), so no spec gains or loses one: another spec's, a gear-only one
-- and the open world's (nothing asks there before its gear would go on). Raid
-- (Mythic) and Raid (Non-Mythic) stay apart unless one loadout holds both: All
-- Raids ("raid"). A talent link no loadout uses becomes a loadout of its own. Returns
-- { list = { [id] = lo }, places = { [act] = id }, nextID }.
function R.MigrateToSaved(o)
    local list, places, byKey, taken = {}, {}, {}, {}
    local nextID = 1
    local buckets = o.buckets or {}
    local talentGear = o.talentGear or {}
    local talentRunes = o.talentRunes or {}

    local function uniqueName(base)
        local name, i = base, 1
        while taken[name] do
            i = i + 1
            name = base .. " " .. i
        end
        taken[name] = true
        return name
    end

    local function add(gear, configID, talentName, specID)
        local lo = { id = nextID, specID = specID, configID = configID, talentName = talentName, gear = gear }
        lo.name = uniqueName(talentName or gear or "Loadout")
        local runes = configID and talentRunes[configID]
        if type(runes) == "table" then
            lo.runes = {}
            for k, v in pairs(runes) do lo.runes[k] = v end
        end
        list[nextID] = lo
        nextID = nextID + 1
        return lo
    end

    -- Buckets: spec order first, then any other, ascending.
    local keys, seen = {}, {}
    for _, key in ipairs(o.specOrder or {}) do
        if buckets[key] ~= nil and not seen[key] then seen[key] = true; keys[#keys + 1] = key end
    end
    local rest = {}
    for key in pairs(buckets) do
        if not seen[key] then rest[#rest + 1] = key end
    end
    table.sort(rest, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        if na and nb then return na < nb end
        if na or nb then return na ~= nil end
        return tostring(a) < tostring(b)
    end)
    for i = 1, #rest do keys[#keys + 1] = rest[i] end

    local picks = {} -- per bucket, in order: { key, spec, acts = { [act] = lo } }
    local onConfig = {}
    for _, key in ipairs(keys) do
        local bucket = buckets[key]
        if type(bucket) == "table" then
            local held = {}
            picks[#picks + 1] = { key = key, spec = tonumber(key), acts = held }
            for i = 1, #bucket do
                local item = bucket[i]
                local talent = type(item) == "table" and type(item.talent) == "table" and item.talent or nil
                local configID = talent and tonumber(talent.configID) or nil
                -- A talents-only pick wore its talents' gear link:
                -- the link is its gear. A pick that names gear keeps its own.
                local gear = item and item.gear
                if gear == nil and configID then gear = talentGear[configID] end
                if item and (gear or configID) then
                    local pairKey = tostring(configID or "-") .. "|" .. tostring(gear or "")
                    local lo = byKey[pairKey]
                    if not lo then
                        local talentName, specID
                        if configID then
                            talentName = (o.nameOf and o.nameOf(configID)) or talent.name
                            specID = (o.specOf and o.specOf(configID)) or tonumber(talent.specID) or tonumber(key)
                            onConfig[configID] = true
                        end
                        lo = add(gear, configID, talentName, specID)
                        byKey[pairKey] = lo
                    end
                    if type(item.acts) == "table" then
                        for act in pairs(item.acts) do held[act] = lo end
                    end
                end
            end
            if held.raidm and held.raidm == held.raidn then
                held.raid, held.raidm, held.raidn = held.raidm, nil, nil
            end
        end
    end

    -- The bucket whose picks are every spec's, by place; a raid's keys go together.
    local function Family(act) return (act == "raidm" or act == "raidn") and "raid" or act end
    local function ForAll(p, act, lo) return not p.spec or (act ~= "world" and lo.specID == p.spec) end
    local winner = {}
    for _, p in ipairs(picks) do
        for act, lo in pairs(p.acts) do
            local family = Family(act)
            if ForAll(p, act, lo) and (winner[family] == nil or p.key == o.current) then winner[family] = p end
        end
    end
    for _, p in ipairs(picks) do
        for act, lo in pairs(p.acts) do
            if winner[Family(act)] == p and ForAll(p, act, lo) then
                places[act] = lo.id
            elseif p.spec then
                places[R.SpecKey(act, p.spec)] = lo.id
            end
        end
    end

    -- Links no loadout uses, ascending configID.
    local links = {}
    for configID in pairs(talentGear) do
        local id = tonumber(configID)
        if id and not onConfig[id] then links[#links + 1] = id end
    end
    table.sort(links)
    for _, configID in ipairs(links) do
        add(talentGear[configID], configID, o.nameOf and o.nameOf(configID) or nil,
            o.specOf and o.specOf(configID) or nil)
    end

    return { list = list, places = places, nextID = nextID }
end

-- A name for a new Equipment Manager set: base cut to max characters; a name
-- in taken (a set of names) gets " 2", " 3", the base cut so the result
-- stays within max.
function R.NewSetName(base, taken, max)
    local name = R.TruncateUTF8(base, max)
    if not taken[name] then return name end
    local i = 1
    while true do
        i = i + 1
        local suffix = " " .. i
        local cut = R.TruncateUTF8(base, max - #suffix):gsub("%s+$", "")
        name = cut .. suffix
        if not taken[name] then return name end
    end
end

-- How Update treats a loadout's gear set: "new" (no set yet), "silent" (no
-- one else uses it) or "ask" (shared: Cancel / Update / Create New).
function R.GearUpdateMode(gear, otherUsers)
    if gear == nil then return "new" end
    if (otherUsers or 0) == 0 then return "silent" end
    return "ask"
end

-- The ids of the loadouts on a talent loadout, ascending.
function R.LoadoutsOnConfig(list, configID)
    local ids = {}
    for id, lo in pairs(list) do
        if lo.configID == configID then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end

-- Gear / Runes Follow Talents (owner 2026-12-09): the saved loadout whose
-- gear and runes follow talents that became active, or nil. Only talents
-- loaded outside the manager (by "player" or "spec") follow, and only when
-- exactly one loadout uses them (ids: LoadoutsOnConfig's); several: nothing.
function R.FollowLoadoutID(by, ids)
    if by ~= "player" and by ~= "spec" then return nil end
    if type(ids) ~= "table" or #ids ~= 1 then return nil end
    return ids[1]
end

-- A spec's own pick for a place: the old per-spec loadouts' picks that another
-- spec's pick (or no pick for every spec) stands beside. Its key is
-- "<act>@<specID>"; SpecPlace reads it back (nil for a plain place).
function R.SpecKey(act, specID) return act .. "@" .. specID end
function R.SpecPlace(key)
    local act, specID = tostring(key):match("^(.+)@(%d+)$")
    return act, tonumber(specID)
end

-- The keys that can hold a place's pick for specID (nil: not known yet), the
-- first that does wins: the spec's own, the place's, its category Default. A
-- season raid ("raid") asks its Mythic or Non-Mythic pick before All Raids.
function R.PlaceKeys(act, specID, mythic, defaultKey)
    local base = act == "raid" and { mythic and "raidm" or "raidn", "raid" } or { act }
    local keys = {}
    if specID then
        for _, key in ipairs(base) do keys[#keys + 1] = R.SpecKey(key, specID) end
    end
    for _, key in ipairs(base) do keys[#keys + 1] = key end
    keys[#keys + 1] = defaultKey
    return keys
end

-- What entering a place does with its loadout: "none", "spec" (another
-- spec's loadout: the spec prompt, unless the place is spec-free), or the
-- usual recheck ("none", "ask" or "auto").
-- o = { hasPick, pickSpec, currentSpec, specFree, differs, ask, pickedHere }
function R.EnterAction(o)
    if not o.hasPick then return "none" end
    if o.pickSpec ~= nil and o.pickSpec ~= o.currentSpec and not o.specFree then return "spec" end
    return R.RecheckMode({ differs = o.differs, playerPickedHere = o.pickedHere, askBeforeSwap = o.ask })
end

-------------------------------------------------------------------------------
--  Page rules (owner 2026-12-09): raid order, the setup checklist and the
--  in-page tour. Texts are English literals; the options layer localizes them.
-------------------------------------------------------------------------------
-- A new list of raids, most bosses first; ties keep the input order.
function R.MainRaidFirst(raids, bossCount)
    local out = {}
    for i, raid in ipairs(raids or {}) do out[i] = { raid = raid, idx = i, n = (bossCount and bossCount[raid.id]) or 0 } end
    table.sort(out, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.idx < b.idx
    end)
    for i, e in ipairs(out) do out[i] = e.raid end
    return out
end

-- The setup checklist: { key, done, tourStep } per step. s = { enabled, saved,
-- placed, hasSets, hasLoadouts }.
function R.SetupSteps(forever, s)
    s = s or {}
    if forever then
        return {
            { key = "enable", done = s.enabled and true or false, tourStep = 1 },
            { key = "gearSet", done = s.hasSets and true or false, tourStep = 2 },
            { key = "addLoadout", done = s.hasLoadouts and true or false, tourStep = 2 },
        }
    end
    return {
        { key = "enable", done = s.enabled and true or false, tourStep = 1 },
        { key = "saveLoadout", done = s.saved and true or false, tourStep = 4 },
        { key = "places", done = s.placed and true or false, tourStep = 9 },
    }
end

-- The in-page tour: { section, anchor, text } per step.
function R.PageTourSteps(forever)
    if forever then
        return {
            { section = "general", anchor = "enable",
              text = "Turn Loadout Manager on here. Auto-Swap decides whether it swaps on its own or asks you first." },
            { section = "loadouts", anchor = "addRow",
              text = "Pick a gear set and a spec, tick the content it is for, then press Add Loadout." },
            { section = "loadouts", anchor = "cards",
              text = "Edit and delete your loadouts on these cards.\nThat is it. It swaps, or asks, as you enter content.\n/elm opens this page again." },
        }
    end
    return {
        { section = "general", anchor = "enable",
          text = "Turn Loadout Manager on here. Auto-Swap decides whether it swaps on its own or asks you first." },
        { section = "general", anchor = "gearFollows",
          text = "Gear Follows Talents is off until you turn it on. With it on, changing talents or spec yourself also equips the gear set saved with those talents." },
        { section = "general", anchor = "runesFollow",
          text = "Runes Follow Talents does the same for the Omnium Folio runes saved with those talents.\nSwitch always brings a loadout's gear and runes, even with both off." },
        { section = "loadouts", anchor = "add",
          text = "Add a loadout here. A loadout is a name, talents, runes and a gear set. The Save Loadout Button setting puts a button for this on the talent screen." },
        { section = "loadouts", anchor = "gearColumn",
          text = "Gear sets are made in Blizzard's Equipment Manager (character screen). This column shows the gear set each loadout uses." },
        { section = "loadouts", anchor = "switch",
          text = "Switch changes to this loadout: its spec, talents, runes and gear." },
        { section = "loadouts", anchor = "menu",
          text = "The ... menu has Edit, Update from what I have on, Rename and Delete." },
        { section = "activities", anchor = "filter",
          text = "Show limits the list to one spec's loadouts, or all of them." },
        { section = "activities", anchor = "table",
          text = "Pick which loadout each place uses. A place left empty uses its category default.\nThat is it. It swaps, or asks, as you enter content.\n/elm opens this page again." },
    }
end

-- A spec event while Switch waits: "load" (its spec landed), "drop" (another
-- spec did) or "wait" (no change yet, or the spec is unknown).
function R.SwitchOnSpec(o)
    local cur = o.currentSpecID
    if cur == nil or cur == o.fromSpecID then return "wait" end
    if cur == o.targetSpecID then return "load" end
    return "drop"
end

-------------------------------------------------------------------------------
--  Category pages (owner 2026-12-07): a category's default covers each of its
--  places with no loadout of its own; a page row edits one place.
-------------------------------------------------------------------------------
-- The default key a place falls back to: "def:d" (Mythic+ dungeons), "def:a"
-- (arenas), "def:b" (battlegrounds), else nil. Raid bosses fall back to
-- "raid" through the raid check, not here.
function R.DefaultKeyOf(act)
    local kind = type(act) == "string" and act:match("^([dab]):%d+$")
    return kind and ("def:" .. kind) or nil
end

-- Whether a talent loadout row is the one loaded now: only in the spec you
-- are in (another spec's last-selected loadout is not loaded).
function R.LoadoutActive(rowSpecID, currentSpecID, activeConfigID, configID)
    return rowSpecID ~= nil and rowSpecID == currentSpecID and activeConfigID ~= nil
        and activeConfigID == configID
end

-- The default key the engine falls back to on entering a place: DefaultKeyOf,
-- except that the Mythic+ default covers this season's dungeons only
-- (isSeasonDungeon(instanceID)); another dungeon on Mythic swaps nothing.
function R.FallbackKey(act, isSeasonDungeon)
    local def = R.DefaultKeyOf(act)
    if def == "def:d" then
        local id = tonumber(act:match("^d:(%d+)$"))
        if not (id and isSeasonDungeon and isSeasonDungeon(id)) then return nil end
    end
    return def
end

-- Takes act out of every loadout of a bucket's list, dropping loadouts left
-- holding nothing. True when one held it.
function R.ClearPlace(list, act)
    local held = false
    for i = #list, 1, -1 do
        local acts = list[i].acts
        if type(acts) == "table" and acts[act] then
            acts[act] = nil
            held = true
        end
        if type(acts) ~= "table" or not next(acts) then table.remove(list, i) end
    end
    return held
end

-- Gives act its own picks: out of whichever loadout held it, into the
-- loadout with the same gear and talents (sameTalent(a, b)), else a new one.
function R.AssignPlace(list, act, gear, talent, sameTalent)
    R.ClearPlace(list, act)
    for i = 1, #list do
        local lo = list[i]
        if lo.gear == gear and sameTalent(lo.talent, talent) then
            lo.acts[act] = true
            return list
        end
    end
    list[#list + 1] = { gear = gear, talent = talent, acts = { [act] = true } }
    return list
end

if ns then ns.LoadoutRules = R end
return R
