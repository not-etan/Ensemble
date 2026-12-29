-- Ensemble / Assignments.lua
-- Kick and dispel assignments for the selected dungeon, built from who is actually in
-- the group and how long each of their abilities takes to come back.
--
-- How it decides (all tunables in Assignments.TUNING):
--   * Must-kick casts are handled most dangerous first. Critical/high casts get a
--     rotation of two kickers where possible (or the requirement's own minProviders);
--     medium/low get one.
--   * Each kicker carries a "load": every cast they take adds severity x (cooldown / 15s),
--     so a 25s Counterspell fills up faster than a 15s Pummel and a 60s Solar Beam is only
--     used when nothing shorter is free. The next cast goes to whoever is cheapest:
--     load + cooldown cost (+ a penalty for long-cooldown, pet or talent kicks, and for
--     healers, who kick only when the others are loaded; their kicks also count for more).
--     A cast never rests on long-cooldown kicks alone while someone has a short one.
--   * Rotation order puts the shortest cooldown first; "every ~Ns" is the combined rate.
--   * Dispels: each must-dispel debuff gets a primary and a backup who can remove that
--     type. Load is tracked per COOLDOWN (one Nature's Cure covering Magic and Poison is
--     one cooldown), so two dangerous debuffs spread across dispellers when possible.
--     Healers are preferred for cleansing allies; non-healers for purge and soothe.
local _, ns = ...

local AS = {}
ns.Assignments = AS

AS.TUNING = {
  KICK_REF_CD = 15,        -- seconds that count as one unit of kick cost
  DISPEL_REF_CD = 8,
  LONG_PENALTY = 1.5,      -- extra cost for long-cooldown / pet / talent sources
  SOFT_PENALTY = 0.75,
  HEALER_DISPEL_BONUS = 0.3,
  HEALER_KICK_PENALTY = 1.0, -- healers are busy healing: they kick only when others are loaded
  HEALER_KICK_LOAD = 1.5,    -- and each kick they do take counts for more
  ROTATION_FOR = { critical = 2, high = 2, medium = 1, low = 1 },
  SEV_WEIGHT = { critical = 3, high = 2, medium = 1, low = 0.5 },
  OVERLOAD = 6,            -- load above which a player is flagged as overloaded
}
local T = AS.TUNING
local SEV_RANK = { critical = 1, high = 2, medium = 3, low = 4 }

local DISPEL_KEYS = {
  dispel_magic = "Magic", dispel_curse = "Curse", dispel_poison = "Poison", dispel_disease = "Disease",
  dispel_bleed = "Bleed", purge = "Purge", soothe = "Soothe",
}
AS.DISPEL_KEYS = DISPEL_KEYS

local DEFENSIVE = { external_defensive = true, group_defensive = true }


-- Short name of a requirement's ability: "Lightning Bolt (Storm Adept)" -> "Lightning Bolt".
function AS.CastName(req)
  local src = req.source or ""
  return ((src:match("^([^,(]+)") or src):gsub("%s+$", ""))
end

-- A row's cast as a list or a post names it. Two mobs can share a cast's name (The Blinding
-- Vale has two Light Bolts): `row.twin` (set in Build) is then the mob to say with it, in
-- every style, so two owners never seem to be sent to one cast.
-- One need can name several casts ("Back to Work! (Overseer), Fel Rage (Felblade)"): every one is
-- named, so the second enrage isn't lost.
function AS.RowCast(row)
  return row.twin and (row.cast .. " [" .. row.twin .. "]") or AS.AllCasts(row.req) or row.cast
end
function AS.AllCasts(req)
  local t = {}
  for part in tostring(req and req.source or ""):gsub("%b()", ""):gmatch("[^,]+") do
    local name = part:gsub("^%s+", ""):gsub("%s+$", "")
    if name ~= "" then t[#t + 1] = name end
  end
  return #t > 1 and table.concat(t, " / ") or nil
end

-- Marks the rows of one kind (kicks, or dispels) that share their cast's name.
local function MarkTwins(rows)
  local first = {}
  for _, row in ipairs(rows) do
    local other = first[row.cast]
    if other then
      other.twin, row.twin = AS.MobName(other.req), AS.MobName(row.req)
    else
      first[row.cast] = row
    end
  end
end

-- Every member's best (shortest-cooldown) source of `key`.
local function Candidates(r, key, settings)
  local UD = ns.UD
  local out = {}
  for i, m in ipairs(r.members) do
    local best
    for _, e in ipairs(UD:Sources(m.profile, key, settings) or {}) do
      local cd, known = UD:SourceCooldown(m.profile, e, key)
      local soft = e.pet or (e.talent and not e.core) or e.conditional or e.verify or m.pending
      local c = { index = i, member = m, label = m.label, entry = e, ability = e.name, cd = cd, cdKnown = known,
                  long = e.long or cd >= UD.LONG_COOLDOWN, soft = soft and true or false,
                  group = UD.COOLDOWN_GROUP[e.name] or e.name }
      if not best or c.cd < best.cd or (c.cd == best.cd and best.soft and not c.soft) then best = c end
    end
    if best then out[#out + 1] = best end
  end
  return out
end

-- Distinct, readable labels (two "Fury Warrior"s in the Builder become "Fury Warrior" and
-- "Fury Warrior (2)").
local function Labels(r)
  local seen, out = {}, {}
  for i, m in ipairs(r.members) do
    local l = m.label or ("Player " .. i)
    seen[l] = (seen[l] or 0) + 1
    out[i] = seen[l] > 1 and (l .. " (" .. seen[l] .. ")") or l
  end
  return out
end

local function Who(c, labels)
  return { index = c.index, label = labels[c.index], ability = c.ability, cd = c.cd, cdKnown = c.cdKnown,
           long = c.long, soft = c.soft, pending = c.member.pending, role = c.member.role, key = c.key,
           class = c.member.classFile, isPlayer = c.member.isPlayer }
end

---------------------------------------------------------------------------
-- Your own changes: who kicks or dispels a cast, picked by hand (Plan tab). Kept for this
-- session only. An edit names each player, not their place in the list, which changes whenever
-- somebody joins, leaves or changes role: by GUID, else by full name ("Name-Realm": a GUID the
-- game hides, a saved player in a planner slot), else by planner slot. It applies while every
-- player it names is in the group with the spec they had, and comes back when they do.
--   AS.overrides[place][reqId] = { kind = "kick", who = { player, ... } }   (kick order)
--                              | { kind = "dispel", who = { player } }      (primary)
--   place  = "party" or "planner": each keeps its own edits
--   player = { guid, full, slot, spec, index }   (index: only when none of the first three is known)
---------------------------------------------------------------------------
AS.overrides = {}
AS.overrideVersion = 0

local function MemberSpec(m) return tostring(m and (m.specID or m.classFile) or "?") end

-- The planner's members carry their slot; the party's don't.
local function PlaceOf(r)
  for _, m in ipairs(r and r.members or {}) do if m.slot then return "planner" end end
  return "party"
end

local function Changed()
  AS.overrideVersion = AS.overrideVersion + 1
  if ns.BossCards and ns.BossCards.ClearPlanCache then ns.BossCards:ClearPlanCache() end
  if ns.Fire then ns:Fire("ASSIGNMENTS_CHANGED") end
end

-- Is member `m` the player `w` an edit names? nil = can't tell (the game hides who they are).
local function SamePlayer(w, m)
  if w.guid and m.guid then return w.guid == m.guid end
  if w.full and m.full then return w.full:lower() == m.full:lower() end
  if w.slot or m.slot then return w.slot == m.slot and not w.full end   -- a slot nobody was named for
  return nil
end

-- Same spec as when the edit was made. A spec that wasn't read yet then is filled in once it is.
local function SameSpec(w, m)
  if w.spec ~= MemberSpec(m) and m.specID and w.spec == m.classFile then w.spec = MemberSpec(m) end
  return w.spec == MemberSpec(m)
end

-- Where the player `w` is in the group now, or nil. Someone whose GUID and name are hidden is
-- taken for them only when nobody else hidden has that spec.
local function FindPlayer(r, w, used)
  local maybe = {}
  for i, m in ipairs(r.members) do
    local same = SamePlayer(w, m)
    if same then return not used[i] and SameSpec(w, m) and i or nil end
    if same == nil and not used[i] and SameSpec(w, m) then maybe[#maybe + 1] = i end
  end
  if #maybe == 1 then return maybe[1] end
  if not (w.guid or w.full) then
    for _, i in ipairs(maybe) do if i == w.index then return i end end
  end
  return nil
end

-- Members (in order) an edit names when all of them are still in the group with that spec, else nil.
local function OverrideWho(r, o)
  local out, used = {}, {}
  for _, w in ipairs(o.who or {}) do
    local i = FindPlayer(r, w, used)
    if not i then return nil end
    used[i] = true
    out[#out + 1] = i
  end
  return #out > 0 and out or nil
end

-- The edit that counts for a cast in this group and who it names: the party's own (or the
-- planner's own) first, then the other one's, which counts when it names people by full name
-- who are here too (saved players planned for, then grouped with).
local function OverrideFor(r, reqId)
  local place = PlaceOf(r)
  for _, p in ipairs({ place, place == "party" and "planner" or "party" }) do
    local o = AS.overrides[p] and AS.overrides[p][reqId]
    local who = o and OverrideWho(r, o)
    if who then return o, who end
  end
  return nil
end

function AS:HasOverride(r, reqId) return OverrideFor(r, reqId) ~= nil end

-- Drop what counts for a cast in this group now, whichever place it was made in, and this
-- place's own edit even while someone it names is away: the newest decision stands.
local function Drop(r, reqId)
  local place = PlaceOf(r)
  for p, edits in pairs(AS.overrides) do
    if edits[reqId] and (p == place or OverrideWho(r, edits[reqId])) then edits[reqId] = nil end
  end
end

function AS:SetOverride(r, reqId, kind, indexes)
  Drop(r, reqId)
  if indexes and #indexes > 0 then
    local who = {}
    for _, i in ipairs(indexes) do
      local m = r.members[i]
      who[#who + 1] = { guid = m.guid, full = m.full, slot = m.slot, spec = MemberSpec(m), index = i }
    end
    local place = PlaceOf(r)
    self.overrides[place] = self.overrides[place] or {}
    self.overrides[place][reqId] = { kind = kind, who = who }
  end
  Changed()
end

function AS:ClearOverride(r, reqId) Drop(r, reqId); Changed() end

-- r: the group whose edits go (the other place keeps its own); left out = all of them.
function AS:ClearOverrides(r)
  if r then
    local ids = {}
    for _, edits in pairs(self.overrides) do for reqId in pairs(edits) do ids[reqId] = true end end
    for reqId in pairs(ids) do Drop(r, reqId) end
  else
    self.overrides = {}
  end
  Changed()
end

-- How many casts are set by hand and count for this group (r left out: every edit kept).
function AS:OverrideCount(r)
  local seen, n = {}, 0
  for _, edits in pairs(self.overrides) do
    for reqId in pairs(edits) do
      if not seen[reqId] and (r == nil or OverrideFor(r, reqId)) then n = n + 1 end
      seen[reqId] = true
    end
  end
  return n
end

-- The party was copied into the planner (slots: slot -> party member): its edits come along,
-- naming the planner's slots now, in place of the ones made for the group that was there.
function AS:CopyToPlanner(slots)
  local party, slotOf = { members = {} }, {}
  for s = 1, ns.NUM_SLOTS do
    if slots[s] then party.members[#party.members + 1] = slots[s]; slotOf[#party.members] = s end
  end
  local out = {}
  for reqId, o in pairs(self.overrides.party or {}) do
    local who = {}
    for _, i in ipairs(OverrideWho(party, o) or {}) do
      local m = party.members[i]
      who[#who + 1] = { slot = slotOf[i], spec = MemberSpec(m), index = i }
    end
    if #who > 0 then out[reqId] = { kind = o.kind, who = who } end
  end
  self.overrides.planner = out
  Changed()
end

-- Everyone in the group who could take this cast: { {index, label, ability, cd} } (shortest cooldown first).
function AS:Choices(r, req, settings)
  settings = settings or (ns.db and ns.db.settings) or ns.DEFAULTS.settings
  local key = req.need == "interrupt" and "interrupt" or (DISPEL_KEYS[req.need] and req.need)
  if not key then return {} end
  local labels = Labels(r)
  local out = {}
  for _, c in ipairs(Candidates(r, key, settings)) do
    out[#out + 1] = { index = c.index, label = labels[c.index], ability = c.ability, cd = c.cd, class = c.member.classFile }
  end
  table.sort(out, function(a, b) if a.cd ~= b.cd then return a.cd < b.cd end return a.index < b.index end)
  return out, key == "interrupt" and "kick" or "dispel"
end

-- Build the plan from an Analysis result (needs r.dungeon).
-- Returns { kicks = {row}, dispels = {row}, byReq = {reqId -> row}, people = {summary}, empty = bool }
function AS:Build(r, settings)
  settings = settings or (ns.db and ns.db.settings) or ns.DEFAULTS.settings
  local plan = { kicks = {}, dispels = {}, byReq = {}, people = {} }
  if not (r and r.dungeon and r.dungeon.items) or r.filled == 0 then plan.empty = true; return plan end
  local labels = Labels(r)
  plan.labels = labels
  local load, kickCount, dispelCount = {}, {}, {}

  -- Requirements, most dangerous first (stable by id). Trash you skip (hidden in every section
  -- on the Dungeon tab or in the boss window) is left out of the plan and counted.
  local skip = {}
  if ns.Walkthrough and ns.Walkthrough.SkippedReqs and r.dungeon.key then skip = ns.Walkthrough:SkippedReqs(r.dungeon.key) end
  plan.skipped = {}
  local items = {}
  for _, it in ipairs(r.dungeon.items) do
    if not it.aggregate and not it.req.invalid then
      if skip[it.req.id] then plan.skipped[#plan.skipped + 1] = it.req else items[#items + 1] = it end
    end
  end
  table.sort(items, function(a, b)
    local x, y = SEV_RANK[a.req.severity] or 9, SEV_RANK[b.req.severity] or 9
    if x ~= y then return x < y end
    return tostring(a.req.id) < tostring(b.req.id)
  end)

  -- Kicks
  local kickers = Candidates(r, "interrupt", settings)
  for _, c in ipairs(kickers) do c.key = "interrupt" end
  for _, it in ipairs(items) do
    local req = it.req
    -- Kick rows only where the cast's main answer is an interrupt (an "or interrupt"
    -- alternative, like Ascendant's orbs, is a stop job, not a kick rotation).
    if req.need == "interrupt" then
      local sev = req.severity or "medium"
      local want = math.max(req.minProviders or 1, T.ROTATION_FOR[sev] or 1)
      local row = { req = req, item = it, cast = AS.CastName(req), severity = sev, want = want, kickers = {}, notes = {} }
      local pool = {}
      for _, c in ipairs(kickers) do
        local cost = (load[c.index] or 0) + c.cd / T.KICK_REF_CD
          + (c.long and T.LONG_PENALTY or 0) + (c.soft and T.SOFT_PENALTY or 0)
          + (c.member.role == "HEALER" and T.HEALER_KICK_PENALTY or 0)
        pool[#pool + 1] = { c = c, cost = cost }
      end
      table.sort(pool, function(a, b)
        if math.abs(a.cost - b.cost) > 1e-6 then return a.cost < b.cost end
        return a.c.index < b.c.index
      end)
      local n = math.min(want, #pool)
      -- A rotation of long-cooldown kicks can't hold a cast (Wind Shear at 30 s for Restoration,
      -- Silence, Solar Beam): while anyone has a short one, the cheapest short one is in it.
      local short
      for i, e in ipairs(pool) do if not e.c.long then short = i; break end end
      if short and short > n then table.insert(pool, n, table.remove(pool, short)) end
      local chosen = {}
      local o, forced = OverrideFor(r, req.id)
      if forced and o.kind == "kick" then
        local byIndex = {}
        for _, e in ipairs(pool) do byIndex[e.c.index] = e end
        for _, idx in ipairs(forced) do if byIndex[idx] then chosen[#chosen + 1] = byIndex[idx].c end end
      end
      if #chosen > 0 then
        -- your order stands; the backup is the best of the rest
        local used = {}
        for _, c in ipairs(chosen) do used[c.index] = true end
        local rest = {}
        for _, e in ipairs(pool) do if not used[e.c.index] then rest[#rest + 1] = e end end
        pool = {}
        for i, c in ipairs(chosen) do pool[i] = { c = c } end
        for _, e in ipairs(rest) do pool[#pool + 1] = e end
        n = #chosen
        row.manual = true
      else
        for i = 1, n do chosen[i] = pool[i].c end
        table.sort(chosen, function(a, b) if a.cd ~= b.cd then return a.cd < b.cd end return a.index < b.index end)
      end
      local rate = 0
      for _, c in ipairs(chosen) do
        row.kickers[#row.kickers + 1] = Who(c, labels)
        load[c.index] = (load[c.index] or 0) + (T.SEV_WEIGHT[sev] or 1) * (c.cd / T.KICK_REF_CD)
          * (c.member.role == "HEALER" and T.HEALER_KICK_LOAD or 1)
        kickCount[c.index] = (kickCount[c.index] or 0) + 1
        if c.cd > 0 then rate = rate + 1 / c.cd end
      end
      if pool[n + 1] then row.backup = Who(pool[n + 1].c, labels) end
      if rate > 0 then row.every = math.floor(1 / rate + 0.5) end
      -- No kicker at all: fall back to whoever can stop it, if the cast allows that.
      if #chosen == 0 then
        local alts = {}
        if req.need ~= "interrupt" then alts[#alts + 1] = req.need end
        for _, a in ipairs(req.alt or {}) do if a ~= "interrupt" then alts[#alts + 1] = a end end
        for _, a in ipairs(alts) do
          for _, p in ipairs(r.caps[a] or {}) do
            row.stoppers = row.stoppers or {}
            if #row.stoppers < 2 then
              row.stoppers[#row.stoppers + 1] = { index = p.index, label = labels[p.index], ability = p.entry.name, key = a,
                class = p.member.classFile, isPlayer = p.member.isPlayer }
            end
          end
        end
        row.notes[#row.notes + 1] = row.stoppers and "Nobody can kick this: stop it instead." or "Nobody in the group can kick or stop this."
        row.severe = true
      else
        local allLong = true
        for _, c in ipairs(chosen) do if not c.long then allLong = false end end
        if allLong then
          row.notes[#row.notes + 1] = string.format("Only long-cooldown kicks (%s %ds): expect to miss casts; plan stops.",
            chosen[1].ability, chosen[1].cd)
          row.severe = true
        elseif #chosen < want and not row.manual then
          row.notes[#row.notes + 1] = string.format("Wants %d kickers in rotation; the group has %d.", want, #chosen)
        end
      end
      plan.kicks[#plan.kicks + 1] = row
      plan.byReq[req.id] = row
    end
  end

  -- Dispels / purge / soothe
  local groupLoad, groupUse = {}, {}
  local cands = {}
  for key in pairs(DISPEL_KEYS) do
    cands[key] = Candidates(r, key, settings)
    for _, c in ipairs(cands[key]) do c.key = key end
  end
  for _, it in ipairs(items) do
    local req = it.req
    local key = DISPEL_KEYS[req.need] and req.need
    if key then
      local sev = req.severity or "medium"
      local row = { req = req, item = it, cast = AS.CastName(req), severity = sev, type = DISPEL_KEYS[key], key = key, notes = {} }
      local friendly = key:find("^dispel_") ~= nil
      local pool = {}
      for _, c in ipairs(cands[key]) do
        local gk = c.index .. ":" .. c.group
        local cost = (groupLoad[gk] or 0) + c.cd / T.DISPEL_REF_CD
          + (c.long and T.LONG_PENALTY or 0) + (c.soft and T.SOFT_PENALTY or 0)
        if c.member.role == "HEALER" then
          cost = cost + (friendly and -T.HEALER_DISPEL_BONUS or T.HEALER_DISPEL_BONUS)
        end
        pool[#pool + 1] = { c = c, cost = cost, gk = gk }
      end
      table.sort(pool, function(a, b)
        if math.abs(a.cost - b.cost) > 1e-6 then return a.cost < b.cost end
        return a.c.index < b.c.index
      end)
      local o, forced = OverrideFor(r, req.id)
      if forced and o.kind == "dispel" then
        for i, e in ipairs(pool) do
          if e.c.index == forced[1] then table.remove(pool, i); table.insert(pool, 1, e); row.manual = true; break end
        end
      end
      if pool[1] then
        local c = pool[1].c
        row.primary = Who(c, labels)
        if pool[2] then row.backup = Who(pool[2].c, labels)
        elseif sev == "critical" then row.notes[#row.notes + 1] = "No backup dispeller." end
        local gk = pool[1].gk
        -- Shared cooldown: this ability already answers another debuff, one of them dangerous.
        local prior = groupUse[gk]
        local dangerous = sev == "critical" or sev == "high"
        if prior and prior.cast ~= row.cast and (dangerous or prior.dangerous) then
          row.notes[#row.notes + 1] = string.format("%s also covers %s on the same cooldown.", c.ability, prior.cast)
        end
        if not prior or (dangerous and not prior.dangerous) then groupUse[gk] = { cast = row.cast, dangerous = dangerous } end
        groupLoad[gk] = (groupLoad[gk] or 0) + (T.SEV_WEIGHT[sev] or 1) * (math.max(c.cd, 1) / T.DISPEL_REF_CD)
        dispelCount[c.index] = (dispelCount[c.index] or 0) + 1
        if c.long and not (pool[2] and not pool[2].c.long) then
          row.notes[#row.notes + 1] = string.format("Only %s (%ds): one cleanse per %ds - plan defensives.", c.ability, c.cd, c.cd)
          row.severe = true
        end
      else
        -- Nobody can dispel it: whoever covers the requirement's alternative (e.g. a stun
        -- instead of a soothe, freedom instead of a Magic dispel) takes it.
        -- A defensive "alternative" (Intervene, Guardian Spirit...) isn't a job for one
        -- player: the group is told to use defensives instead.
        local defs = {}
        for _, a in ipairs(req.alt or {}) do
          for _, p in ipairs(r.caps[a] or {}) do
            if DEFENSIVE[a] then
              -- Each defensive once: two Warriors both bring Intervene (1.7.0 review nit).
              local seen = false
              for _, d in ipairs(defs) do if d == p.entry.name then seen = true end end
              if #defs < 3 and not seen then defs[#defs + 1] = p.entry.name end
            else
              row.stoppers = row.stoppers or {}
              if #row.stoppers < 2 then
                row.stoppers[#row.stoppers + 1] = { index = p.index, label = labels[p.index], ability = p.entry.name, key = a,
                  class = p.member.classFile, isPlayer = p.member.isPlayer }
              end
            end
          end
        end
        local verb = key == "soothe" and "soothe" or key == "purge" and "purge" or "dispel"
        if row.stoppers then
          row.notes[#row.notes + 1] = "Nobody can " .. verb .. " this: handle it as shown instead."
        elseif #defs > 0 then
          row.defensives = defs
          row.notes[#row.notes + 1] = "Nobody can " .. verb .. " this: use defensives (" .. table.concat(defs, ", ") .. ")."
          row.severe = it.status ~= "covered"
        else
          row.notes[#row.notes + 1] = "Nobody in the group can " .. (verb == "dispel" and "remove" or verb) .. " this."
          row.severe = it.status ~= "covered"
        end
      end
      plan.dispels[#plan.dispels + 1] = row
      plan.byReq[req.id] = row
    end
  end

  -- Everything else the dungeon asks for (stops, defensives, freedoms...): no rotation to plan,
  -- but the sheet's "big ones" and the Essentials post name them with who can answer.
  plan.others = {}
  for _, it in ipairs(items) do
    local req = it.req
    if req.need ~= "interrupt" and not DISPEL_KEYS[req.need] then
      local row = { req = req, item = it, cast = AS.CastName(req), severity = req.severity or "medium", need = req.need,
                    status = it.status, who = {}, notes = {} }
      local seen = {}
      for _, p in ipairs(it.providers or {}) do
        if p.index and not seen[p.index] then
          seen[p.index] = true
          row.who[#row.who + 1] = { index = p.index, label = labels[p.index], ability = p.entry and p.entry.name, key = req.need,
            class = p.member and p.member.classFile, isPlayer = p.member and p.member.isPlayer, pending = p.member and p.member.pending }
        end
      end
      plan.others[#plan.others + 1] = row
    end
  end

  MarkTwins(plan.kicks); MarkTwins(plan.dispels)

  -- Per-player summary. "Heavy" = clearly more kick load than the others carry.
  local sum, n = 0, 0
  for i in ipairs(r.members) do if load[i] then sum = sum + load[i]; n = n + 1 end end
  local mean = n > 0 and sum / n or 0
  for i in ipairs(r.members) do
    if (kickCount[i] or 0) + (dispelCount[i] or 0) > 0 then
      local l = load[i] or 0
      plan.people[#plan.people + 1] = { index = i, label = labels[i], kicks = kickCount[i] or 0,
        dispels = dispelCount[i] or 0, load = l, overloaded = n > 1 and l > T.OVERLOAD and l > mean * 1.4 }
    end
  end
  plan.kickCasts, plan.dispelCasts = #plan.kicks, #plan.dispels
  table.sort(plan.people, function(a, b) return a.index < b.index end)
  plan.empty = #plan.kicks == 0 and #plan.dispels == 0
  return plan
end

---------------------------------------------------------------------------
-- Who does what, one entry per player (the chat post and "Your assignments" both read this, so
-- the window and chat always say the same thing). Kicks are owned per cast: "1st" takes
-- the next cast, "2nd" the one after; with several casters at once each owner kicks their
-- own cast first, then helps. Low-severity rows are left out unless `withLow`.
---------------------------------------------------------------------------
local function Ord(n) return n == 1 and "1st" or n == 2 and "2nd" or n == 3 and "3rd" or (n .. "th") end
AS.Ord = Ord

-- The mob that casts it, from the requirement's source: "Lightning Bolt (Storm Adept,
-- Imbued Stormcaller)" -> "Storm Adept". Nil for bosses, "adds" and other descriptions.
function AS.MobName(req)
  local inner = ((req and req.source) or ""):match("%((.-)%)")
  if not inner then return nil end
  local first = (inner:match("^([^,;]+)") or inner):gsub("%s+$", "")
  first = first:gsub(" channel.*$", ""):gsub(" trash.*$", ""):gsub(" shields.*$", "")
  if first == "" or first:match("^%l") then return nil end
  return first
end

local function ShortName(label) return (label or "?"):match("^([^%-]+)") or label end
AS.ShortName = ShortName

function AS:PlayerJobs(plan, withLow)
  local jobs, list = {}, {}
  local function J(i, label)
    local key = i or label or "?"
    if not jobs[key] then
      jobs[key] = { index = i, label = label or (plan.labels and plan.labels[i]) or ("Player " .. tostring(i)),
                    kicks = {}, stops = {}, dispels = {}, backups = {}, n = #list + 1 }
      list[#list + 1] = jobs[key]
    end
    return jobs[key]
  end
  for i, l in ipairs(plan.labels or {}) do J(i, l) end
  local function keep(row) return withLow or row.severity ~= "low" end
  for _, row in ipairs(plan.kicks) do
    if keep(row) then
      local n = #row.kickers
      for pos, k in ipairs(row.kickers) do
        table.insert(J(k.index, k.label).kicks, { row = row, cast = row.cast, mob = AS.MobName(row.req),
          pos = n > 1 and pos or nil, of = n, ability = k.ability, cd = k.cd, isPlayer = k.isPlayer })
      end
      if row.backup then table.insert(J(row.backup.index, row.backup.label).backups, { row = row, cast = row.cast, kick = true }) end
      for _, st in ipairs(row.stoppers or {}) do
        table.insert(J(st.index, st.label).stops, { row = row, cast = row.cast, ability = st.ability })
      end
    end
  end
  for _, row in ipairs(plan.dispels) do
    if keep(row) then
      if row.primary then
        table.insert(J(row.primary.index, row.primary.label).dispels, { row = row, cast = row.cast, type = row.type, ability = row.primary.ability })
      end
      if row.backup then table.insert(J(row.backup.index, row.backup.label).backups, { row = row, cast = row.cast, type = row.type }) end
      for _, st in ipairs(row.stoppers or {}) do
        table.insert(J(st.index, st.label).stops, { row = row, cast = row.cast, ability = st.ability, instead = row.type })
      end
    end
  end
  table.sort(list, function(a, b)
    if a.index and b.index then return a.index < b.index end
    return a.n < b.n
  end)
  return list
end

-- "Kick first if two cast at once": the top two severity tiers among kick casts, equal
-- casts joined with " / ". Nil when every cast is equally dangerous (nothing to rank).
function AS:Priority(plan)
  local tiers, seen = {}, {}
  for _, row in ipairs(plan.kicks) do
    local cast = AS.RowCast(row)
    if row.severity ~= "low" and (#row.kickers > 0 or row.stoppers) and not seen[cast] then
      seen[cast] = true
      local r = SEV_RANK[row.severity] or 9
      tiers[r] = tiers[r] or {}
      table.insert(tiers[r], cast)
    end
  end
  local ranks = {}
  for r in pairs(tiers) do ranks[#ranks + 1] = r end
  table.sort(ranks)
  if #ranks < 2 then return nil end
  return table.concat(tiers[ranks[1]], " / ") .. " > " .. table.concat(tiers[ranks[2]], " / ")
end

-- What nobody in the group can handle: { kicks = {cast}, groups = {{ verb, what, defs, asked }} }.
-- The dispels, purges and soothes are grouped by what to say about them, in first-seen order:
-- the verb ("remove", "purge", "soothe") and the defensives the group has for them (the same
-- list the sheet's note names; {} = none). `asked`: a defensive is worth naming at all. An
-- enrage or an enemy's buff has none unless its row lists one.
-- `only` ({ [requirement id] = true }): just those rows.
function AS:Uncovered(plan, only)
  local out = { kicks = {}, groups = {} }
  for _, row in ipairs(plan.kicks) do
    if row.severity ~= "low" and #row.kickers == 0 and not row.stoppers and (not only or only[row.req.id]) then out.kicks[#out.kicks + 1] = AS.RowCast(row) end
  end
  local byKey = {}
  for _, row in ipairs(plan.dispels) do
    if row.severity ~= "low" and not row.primary and not row.stoppers and (not only or only[row.req.id]) then
      local verb = (row.key == "soothe" or row.key == "purge") and row.key or "remove"
      local asked = verb == "remove"
      for _, a in ipairs(row.req.alt or {}) do asked = asked or DEFENSIVE[a] or false end
      local defs = row.defensives or {}
      local k = table.concat({ verb, tostring(asked), table.concat(defs, ", ") }, "\0")
      local g = byKey[k]
      if not g then g = { verb = verb, asked = asked, defs = defs, what = {} }; byKey[k] = g; out.groups[#out.groups + 1] = g end
      local cast = AS.RowCast(row)
      g.what[#g.what + 1] = verb == "remove" and (row.type .. " (" .. cast .. ")") or cast
    end
  end
  return out
end

local VERB = { Purge = "PURGE", Soothe = "SOOTHE" }

-- One player's line, without the name. style "full": casts with their mob, dispel types,
-- stop abilities and backups; "short": casts and dispel types only (and the mob where two
-- share a cast's name).
function AS:JobText(job, style)
  local full = style ~= "short"
  local parts = {}
  if #job.kicks > 0 then
    local t = {}
    for _, k in ipairs(job.kicks) do
      t[#t + 1] = ((full and k.mob) and (k.cast .. " [" .. k.mob .. "]") or AS.RowCast(k.row)) .. (k.pos and (" " .. Ord(k.pos)) or "")
    end
    parts[#parts + 1] = "KICK " .. table.concat(t, ", ")
  end
  if #job.stops > 0 then
    local t = {}
    for _, st in ipairs(job.stops) do t[#t + 1] = AS.RowCast(st.row) .. (full and (" (" .. st.ability .. ")") or "") end
    parts[#parts + 1] = "STOP " .. table.concat(t, ", ")
  end
  local byVerb, verbs = {}, {}
  for _, d in ipairs(job.dispels) do
    local v = VERB[d.type] or "DISPEL"
    if not byVerb[v] then byVerb[v] = {}; verbs[#verbs + 1] = v end
    local list = byVerb[v]
    if full then
      list[#list + 1] = AS.RowCast(d.row) .. (v == "DISPEL" and (" (" .. d.type .. ")") or "")
    elseif v == "DISPEL" then
      local dup = false
      for _, x in ipairs(list) do if x == d.type then dup = true end end
      if not dup then list[#list + 1] = d.type end
    else
      list[#list + 1] = AS.RowCast(d.row)
    end
  end
  for _, v in ipairs(verbs) do parts[#parts + 1] = v .. " " .. table.concat(byVerb[v], ", ") end
  if full and #job.backups > 0 then
    local t, seen = {}, {}
    for _, b in ipairs(job.backups) do
      local cast = AS.RowCast(b.row)
      if not seen[cast] then seen[cast] = true; t[#t + 1] = cast end
    end
    parts[#parts + 1] = "Backup for " .. table.concat(t, ", ")
  end
  if #parts == 0 then return "no set assignments; help kick when free." end
  local text = table.concat(parts, ". "):gsub("([!?])%. ", "%1 ")   -- a cast can end in "!"
  return text:match("[%.!?]$") and text or (text .. ".")
end

---------------------------------------------------------------------------
-- Owners (1.7.0): who a cast belongs to, without the order. A kick's owners are its rotation
-- ("yours, shared with ..."); a dispel's owner is its dispeller. The exact order ("1st of 2")
-- stays in the Everything view and the full post.
---------------------------------------------------------------------------
function AS.Owners(row)
  if row.kickers and #row.kickers > 0 then return row.kickers end
  if row.primary then return { row.primary } end
  if row.stoppers then return row.stoppers end
  return row.who or {}
end

-- A kick or dispel row nobody can kick or dispel, owned by who can stop it instead (a stun
-- for a kick, freedom for a Magic slow). Its owners stop it: posts and the boss window say
-- STOP, never KICK or DISPEL (1.7.0 review, R1).
function AS.StopsInstead(row)
  return row.stoppers ~= nil and not (row.kickers and #row.kickers > 0) and not row.primary
end

-- What a stop-instead row replaces, in words: "a kick", "a Magic dispel", "a purge", "a soothe".
function AS.InsteadOf(kind, dtype)
  if kind == "kick" or dtype == nil or dtype == "kick" then return "a kick" end
  if dtype == "Purge" then return "a purge" end
  if dtype == "Soothe" then return "a soothe" end
  return "a " .. dtype .. " dispel"
end

local BIG = { critical = true, high = true }
AS.BIG = BIG
local KIND_RANK = { dispel = 1, kick = 2, other = 3 }
local function SortRows(out)
  for _, e in ipairs(out) do e.big = BIG[e.row.severity] or false end
  table.sort(out, function(a, b)
    local x, y = SEV_RANK[a.row.severity] or 9, SEV_RANK[b.row.severity] or 9
    if x ~= y then return x < y end
    if KIND_RANK[a.kind] ~= KIND_RANK[b.kind] then return KIND_RANK[a.kind] < KIND_RANK[b.kind] end
    return tostring(a.row.req.id) < tostring(b.row.req.id)
  end)
  return out
end

-- Every row of the plan with its kind, most dangerous first (dispels, then kicks, then the
-- rest, each by requirement id). `big` = critical or high.
function AS:Rows(plan)
  local out = {}
  if not plan then return out end
  for _, row in ipairs(plan.dispels or {}) do out[#out + 1] = { kind = "dispel", row = row } end
  for _, row in ipairs(plan.kicks or {}) do out[#out + 1] = { kind = "kick", row = row } end
  for _, row in ipairs(plan.others or {}) do out[#out + 1] = { kind = "other", row = row } end
  return SortRows(out)
end

-- Requirements as rows with nobody on them (no group to plan for), in the same order.
function AS:ReqRows(reqs)
  local out = {}
  for _, q in ipairs(reqs or {}) do
    out[#out + 1] = { kind = q.need == "interrupt" and "kick" or (DISPEL_KEYS[q.need] and "dispel" or "other"),
      row = { req = q, cast = AS.CastName(q), severity = q.severity, need = q.need, type = DISPEL_KEYS[q.need], notes = {} } }
  end
  return SortRows(out)
end

-- The big ones (critical and high) and the rest, split.
function AS:BigRows(plan)
  local big, rest = {}, {}
  for _, e in ipairs(self:Rows(plan)) do
    if e.big then big[#big + 1] = e else rest[#rest + 1] = e end
  end
  return big, rest
end

local STOP_NEED = { stop = true, aoe_stop = true }
-- The word a row leads with: KICK, DISPEL, PURGE, SOOTHE, STOP, or the need's short name.
function AS:RowVerb(e)
  if (e.kind == "kick" or e.kind == "dispel") and AS.StopsInstead(e.row) then return "STOP" end
  if e.kind == "kick" then return "KICK" end
  if e.kind == "dispel" then return (e.row.type == "Purge" and "PURGE") or (e.row.type == "Soothe" and "SOOTHE") or "DISPEL" end
  if STOP_NEED[e.row.need] then return "STOP" end
  return (ns.UD and ns.UD:CapShort(e.row.need) or tostring(e.row.need)):upper()
end

-- Who answers a row, as plain names: "Ann, Bob", "anyone with CC" (a single-target stop with
-- at least one stopper), or nil when nobody can.
function AS:OwnerNames(e, shorten)
  local row = e.row
  local owners = AS.Owners(row)
  if e.kind == "other" and row.need == "stop" then return #owners > 0 and "anyone with CC" or nil end
  if #owners == 0 then return nil end
  local t = {}
  for _, w in ipairs(owners) do t[#t + 1] = shorten and shorten(w.label) or ShortName(w.label) end
  return table.concat(t, ", ")
end

-- The same names inside a sentence: "Eli and Cass kick it."
function AS:OwnerWords(e)
  local names = AS:OwnerNames(e)
  return names and (names:gsub(", ([^,]+)$", " and %1")) or nil
end

local LINE_MAX = 250
-- A post line too long for one chat message goes on as "Name (cont.): ..." lines: nothing is
-- dropped or cut (every kick, stop, dispel and backup stays in the post).
local function Add(out, first, text, cont)
  for _, l in ipairs(ns.Util.ChatWrap(first, text, cont, LINE_MAX)) do out[#out + 1] = l end
end

-- Rows as statements for a post: casts with the same owners share one ("KICK Bolt + Blast: Ann,
-- Bob"). `full` adds each cast's mob and the backup. Rows nobody answers are left out.
-- Returns { { verb, text } }.
local function OwnerLines(rows, full)
  local groups, byKey = {}, {}
  for _, e in ipairs(rows) do
    local names = AS:OwnerNames(e)
    if names then
      local verb = AS:RowVerb(e)
      local backup = full and e.row.backup and ShortName(e.row.backup.label) or nil
      local key = verb .. "\0" .. names .. "\0" .. (backup or "")
      local g = byKey[key]
      if not g then g = { verb = verb, names = names, backup = backup, casts = {} }; byKey[key] = g; groups[#groups + 1] = g end
      local mob = full and AS.MobName(e.row.req)
      local cast = mob and (e.row.cast .. " [" .. mob .. "]") or AS.RowCast(e.row)
      if verb == "DISPEL" then cast = cast .. " (" .. e.row.type .. ")"
      elseif verb == "STOP" and e.kind ~= "other" then
        cast = cast .. " (instead of " .. AS.InsteadOf(e.kind, e.kind == "dispel" and e.row.type or nil) .. ")"
      end
      g.casts[#g.casts + 1] = cast
      if e.kind == "dispel" and verb ~= "STOP" and e.row.severity == "critical" and not e.row.backup then g.noBackup = true end
    end
  end
  for _, g in ipairs(groups) do
    g.text = table.concat(g.casts, " + ") .. ": " .. g.names .. (g.backup and (" (backup " .. g.backup .. ")") or "") .. (g.noBackup and " (no backup)" or "")
  end
  return groups
end

-- What nobody covers, as statements for a post: { { first, text } }. `big`: the critical and
-- high rows it's about (their kicks and dispels come from Uncovered). `only`: as in Uncovered.
local function NobodyLines(plan, big, only)
  local out = {}
  local un = AS:Uncovered(plan, only)
  -- Name the defensives the group has (as the sheet's note does), or say there are none.
  for _, g in ipairs(un.groups) do
    local what = table.concat(g.what, ", ")
    local tail = (#g.defs > 0 and (": use defensives (" .. table.concat(g.defs, ", ") .. ")."))
      or (g.asked and (", and nobody has an external defensive for " .. (#g.what > 1 and "them" or "it") .. ": use your own."))
      or (what:match("[%.!?]$") and "" or ".")
    out[#out + 1] = { first = "Nobody can " .. g.verb, text = what .. tail }
  end
  if #un.kicks > 0 then
    out[#out + 1] = { first = "Nobody can kick", text = table.concat(un.kicks, ", ") .. ": CC or defensives." }
  end
  local nobody = {}
  for _, e in ipairs(big) do
    if e.kind == "other" and not AS:OwnerNames(e) then nobody[#nobody + 1] = AS:RowVerb(e) .. " " .. e.row.cast end
  end
  if #nobody > 0 then out[#out + 1] = { first = "Nobody covers", text = table.concat(nobody, ", ") .. ": plan defensives." } end
  return out
end

-- Party-chat post: a header, one line per player (their name first, so everyone finds their
-- own), the critical and high needs that aren't one player's kick or dispel (stops,
-- defensives...: the same statements as the Essentials post), then the kick priority and
-- anything nobody can handle. Plain text only.
function AS:ChatLines(plan, dungeonName, style)
  if not plan or plan.empty then return {} end
  local out = {}
  local where = dungeonName and (" " .. dungeonName) or ""
  if style == "short" then
    out[1] = "[Ensemble]" .. where .. " assignments:"
  else
    out[1] = "[Ensemble]" .. where .. " assignments. Kick your own casts first, help when free. 1st/2nd = who takes the next cast:"
  end
  for _, job in ipairs(self:PlayerJobs(plan)) do
    local name = ShortName(job.label)
    Add(out, name .. ": ", self:JobText(job, style), name .. " (cont.): ")
  end
  local others = self:BigRows({ others = plan.others })
  for _, g in ipairs(OwnerLines(others, style ~= "short")) do Add(out, g.verb .. " ", g.text, g.verb .. " (cont.): ") end
  local pri = self:Priority(plan)
  if pri then Add(out, "Kick first if two cast at once: ", pri, "Kick first (cont.): ") end
  for _, x in ipairs(NobodyLines(plan, others)) do Add(out, x.first .. " ", x.text, x.first .. " (cont.): ") end
  return out
end

-- The Essentials post (1.7.0, the default): the critical and high needs with their owners,
-- the Bloodlust plan, and anything nobody can handle. Casts with the same owners share a
-- line. `lust` is the Bloodlust chat line (Walkthrough:LustChat) or nil.
function AS:EssentialLines(plan, dungeonName, lust)
  if not plan or plan.empty and #(plan.others or {}) == 0 then return {} end
  local out = {}
  local where = dungeonName and (" " .. dungeonName) or ""
  local big = self:BigRows(plan)
  local groups = OwnerLines(big)
  out[1] = "[Ensemble]" .. where .. ", the big ones" .. (#groups > 0 and ":" or ": nothing critical or high to assign.")
  for _, g in ipairs(groups) do Add(out, g.verb .. " ", g.text, g.verb .. " (cont.): ") end
  if lust then Add(out, "", lust, "Lust (cont.): ") end
  for _, x in ipairs(NobodyLines(plan, big)) do Add(out, x.first .. " ", x.text, x.first .. " (cont.): ") end
  return out
end

-- One trash section as a post (1.8.0, the boss window): its critical and high casts with who
-- takes each and what nobody covers, by Post essentials' rules for the section's rows
-- (`reqs`) only, so the two never disagree. `plan` = nil (alone, or no specs read): the casts,
-- with nobody to name. `lust`: what to say about a Bloodlust planned here, a list. Whole
-- statements share a message while they fit; a "full" post that would still take more than
-- SECTION_MAX messages goes out in the short style. {} when there's nothing to say.
AS.SECTION_MAX = 3
function AS:SectionLines(plan, reqs, head, style, lust)
  local full = style ~= "short"
  local said = {}
  for _, l in ipairs(lust or {}) do said[#said + 1] = l end
  local want, planned, big, bare = {}, {}, {}, {}
  for _, q in ipairs(reqs) do want[q.id] = true end
  for _, e in ipairs((self:BigRows(plan))) do
    planned[e.row.req.id] = true
    if want[e.row.req.id] then big[#big + 1] = e end
  end
  for _, g in ipairs(OwnerLines(big, full)) do said[#said + 1] = g.verb .. " " .. g.text .. "." end
  -- Rows without a plan: one statement per verb.
  for _, e in ipairs(self:ReqRows(reqs)) do
    if e.big and not planned[e.row.req.id] then
      local verb, mob = self:RowVerb(e), full and AS.MobName(e.row.req)
      if not bare[verb] then bare[verb] = {}; bare[#bare + 1] = verb end
      table.insert(bare[verb], e.row.cast .. (mob and (" [" .. mob .. "]") or "") .. (verb == "DISPEL" and (" (" .. e.row.type .. ")") or ""))
    end
  end
  for _, verb in ipairs(bare) do said[#said + 1] = verb .. " " .. table.concat(bare[verb], " + ") .. "." end
  if plan then
    for _, x in ipairs(NobodyLines(plan, big, want)) do said[#said + 1] = x.first .. " " .. x.text end
  end
  if #said == 0 then return {} end
  local out, cur = {}, head
  for i, text in ipairs(said) do
    if i > 1 and #cur + 1 + #text > LINE_MAX then out[#out + 1] = cur; cur = "" end
    local lines = ns.Util.ChatWrap((i > 1 and cur ~= "") and (cur .. " ") or cur, text, "(cont.): ", LINE_MAX)
    cur = table.remove(lines)
    for _, l in ipairs(lines) do out[#out + 1] = l end
  end
  out[#out + 1] = cur
  if full and #out > AS.SECTION_MAX then return self:SectionLines(plan, reqs, head, "short", lust) end
  return out
end
