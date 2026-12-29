-- Ensemble / ApplicantFit.lua
-- Applicant fit analysis: for each Group Finder applicant (or premade applying together),
-- what utility they bring, how it complements the classes already in the group, how it
-- answers the selected dungeon's demands, and a color-coded rating.
--
-- Pure logic, no frames. Builds on Analysis (Analyze/Penalty) so the rating uses exactly
-- the same gap model as the rest of the addon.
--
-- How the score works (see DD.HEURISTICS for every number): a PICK rating, "how good a pick
-- is this person for this slot", against every other spec that could fill it.
--   gain  = the gaps the applicant closes, in LADDER points (Analysis:LadderParts, 1.6.5): each
--           gap counts by its severity step (critical 5, high 4, medium 2, low 0.5; a thin
--           need a share of that), not by the steep penalty weights Needs and suggestions use
--   best / worst = the largest / smallest gain any spec of the same role could give
--   position = (gain - worst) / (best - worst), 0 = the weakest pick, 1 = the best
--   stakes s = min(1, (best - worst) / (FIT_STAKES_FULL x players applying)): with little
--           between the picks the rating is pulled toward FIT_STAKES_MID, not stretched:
--   pick score = s x position x 100 + (1 - s) x FIT_STAKES_MID
--   A premade (two or more applying together) is placed between the best and the weakest
--     group that could really fill its roles (Fit:PremadeRange), with stakes for its size.
--   No real difference: under FIT_STAKES_FLAT ladder points of spread per player, the card
--     also says to decide on experience.
--   Critical gaps (a critical dungeon need that is MISSING, or a critical generic gap):
--     full close (through a solid source of theirs): never rates below anyone who doesn't
--       fully close one, experience included;
--     partial close (only through a weak source: talent, pet, long cooldown, conditional,
--       unconfirmed, spec pending): floored at FIT_CRIT_PARTIAL_SHARE of the way from the
--       weakest pick to the best pick that closes nothing, and never lifted further.
--   Order (and the "Why N?" breakdown): position -> stakes -> experience mix -> past keys ->
--     critical-gap floor -> the cross-applicant lift for full closers (EvaluateAll) ->
--     role-conflict cap.
-- An applicant whose role has no open slot is always rated POOR.
-- Look-ahead (the best way to fill the remaining slots) is NOT part of the score: it feeds the
-- headline ("OK if the last slot brings ...") and the notes. "Is the group OK?" is answered
-- separately, in plain words, by ev.groupAfter (Fit:GroupAfter), never as a second score.
--
-- Experience (when the key level is known and the client shares per-dungeon scores):
--   each applicant's best run of the listed dungeon this season, against the key level,
--   gives 0-100 (timed at or above the key = 100). The rating blends it in:
--   score = (1 - w) * utility fit + w * experience, with w from DD.HEURISTICS (10% up to +5,
--   20% to +9, 30% from +10). No key level or no data: utility fit alone, never a penalty.

local _, ns = ...

local Fit = {}
ns.ApplicantFit = Fit

local A, UD, DD -- resolved lazily

local ROLES = { "TANK", "HEALER", "DAMAGER" }
local LOOKAHEAD_POOL = 5      -- classes per role considered when simulating the remaining slots
local ROLE_NAME = { TANK = "Tank", HEALER = "Healer", DAMAGER = "DPS" }
local SLOTS_PER_ROLE = { TANK = 1, HEALER = 1, DAMAGER = 3 }

-- Ratings: color + icon + word, so they never rely on color alone.
-- Green / blue / amber / red is more distinguishable for red-green color blindness than
-- a green-to-red gradient.
Fit.RATINGS = {
  great = { key = "great", rank = 1, label = "GREAT FIT", word = "Great", color = { 0.33, 0.85, 0.47, 1 },
            hex = "|cff54d978", icon = "Interface\\RaidFrame\\ReadyCheck-Ready" },
  good  = { key = "good",  rank = 2, label = "GOOD FIT",  word = "Good",  color = { 0.45, 0.70, 1.00, 1 },
            hex = "|cff73b3ff", icon = "Interface\\RaidFrame\\ReadyCheck-Ready" },
  fair  = { key = "fair",  rank = 3, label = "FAIR FIT",  word = "Fair",  color = { 0.96, 0.72, 0.29, 1 },
            hex = "|cfff5b84a", icon = "Interface\\RaidFrame\\ReadyCheck-Waiting" },
  poor  = { key = "poor",  rank = 4, label = "POOR FIT",  word = "Poor",  color = { 0.93, 0.38, 0.38, 1 },
            hex = "|cffee6161", icon = "Interface\\RaidFrame\\ReadyCheck-NotReady" },
}
Fit.RATING_ORDER = { "great", "good", "fair", "poor" }

-- Capabilities worth calling out when an applicant adds or doubles them, in priority order.
local KEY_CAPS = {
  "interrupt", "battle_rez", "bloodlust", "dispel_magic", "dispel_curse", "dispel_poison",
  "dispel_disease", "aoe_stop", "stop", "purge", "soothe", "external_defensive", "freedom",
  "group_defensive", "dispel_bleed", "movement", "group_stealth",
}
-- Capabilities where a SECOND provider meaningfully removes a single point of failure.
local BACKUP_CAPS = {
  battle_rez = true, dispel_magic = true, dispel_curse = true, dispel_poison = true,
  dispel_disease = true, aoe_stop = true, external_defensive = true,
}
-- Capabilities where a second copy adds nothing (one is enough for the group).
local SINGLETON_CAPS = { bloodlust = true }

local function Init()
  A, UD, DD = ns.Analysis, ns.UD, ns.Dungeons
end

---------------------------------------------------------------------------
-- Critical gaps: confirmed critical dungeon needs that are MISSING, plus critical generic gaps.
-- Returns key -> info (same keys before and after, so closing one is a key that disappears).
---------------------------------------------------------------------------
function Fit.CriticalGaps(r)
  Init()
  local out = {}
  for _, f in ipairs(r.findings or {}) do
    if f.severity == "critical" and f.check ~= "pending" then
      out["g:" .. tostring(f.check) .. ":" .. tostring(f.short)] = { cap = f.cap,
        label = f.cap and UD:CapLabel(f.cap) or tostring(f.short) }
    end
  end
  for _, it in ipairs((r.dungeon and r.dungeon.items) or {}) do
    if it.status == "missing" and it.req.severity == "critical" and not it.unconfirmed then
      local src = it.req.source and ((it.req.source):gsub("%s*%(.-%)", "")) or nil
      out["d:" .. tostring(it.req.id)] = { id = it.req.id, need = it.req.need,
        label = UD:CapLabel(it.req.need) .. (src and src ~= "" and (" for " .. src) or "") }
    end
  end
  return out
end

-- "Mass Dispel, long cooldown": the ability that answers a need and why it's weak, if it is.
local function SourcePhrase(p)
  if not p then return nil end
  local e = p.entry or {}
  local why
  if p.member.pending then why = "spec not known yet"
  elseif e.conditional then why = tostring(e.conditional)
  elseif e.talent and not e.core then why = "talent"
  elseif e.pet then why = "pet"
  elseif e.long then why = "long cooldown"
  elseif e.verify then why = "unconfirmed" end
  return tostring(e.name or "?") .. (why and (", " .. why) or "")
end

-- How the members added to a group close its critical gaps (`baseGaps` from CriticalGaps).
-- A gap that was MISSING had no provider at all, so every provider it has afterwards is one of
-- the added members. Full: at least one of those sources is solid (UD:IsSoft is false and the
-- spec is known). Returns nil when nothing closes, else
-- { kind = "full"|"partial", closes = { { key, label, full, how } } } (full closes first).
function Fit.CriticalClose(baseGaps, after)
  Init()
  local now = Fit.CriticalGaps(after)
  local closes, anyFull = {}, false
  for k, g in pairs(baseGaps) do
    if not now[k] then
      local providers
      if g.id then
        for _, it in ipairs((after.dungeon and after.dungeon.items) or {}) do
          if it.req.id == g.id then providers = it.providers; break end
        end
      elseif g.cap then
        providers = after.caps and after.caps[g.cap]
      end
      local full, pick = false, nil
      for _, p in ipairs(providers or {}) do
        if not (p.member.pending or UD:IsSoft(p.entry)) then full, pick = true, p; break end
        pick = pick or p
      end
      -- No provider to judge (shouldn't happen): keep the long-standing rule and count it as full.
      if not pick then full = true end
      closes[#closes + 1] = { key = k, label = g.label or k, full = full, how = SourcePhrase(pick) }
      if full then anyFull = true end
    end
  end
  if #closes == 0 then return nil end
  table.sort(closes, function(a, b)
    if a.full ~= b.full then return a.full end
    return a.key < b.key
  end)
  return { kind = anyFull and "full" or "partial", closes = closes }
end

function Fit.ClosesCritical(baseGaps, after)
  return Fit.CriticalClose(baseGaps, after) ~= nil
end

-- Critical-gap floors for one role from every spec's { gain, kind } (kind = nil / "partial" /
-- "full"): the 0-1 position a full closer can't fall below (the best pick that doesn't fully
-- close a gap) and the one a partial closer can't fall below (FIT_CRIT_PARTIAL_SHARE of the way
-- to the best pick that closes nothing). nil when no spec of that kind exists or no real spread.
function Fit.CritFloors(entries, best, worst)
  local nonCloser, nonFull, anyFull, anyPartial
  for _, e in ipairs(entries) do
    if e.kind == "full" then anyFull = true
    else
      if not nonFull or e.gain > nonFull then nonFull = e.gain end
      if e.kind == "partial" then anyPartial = true
      elseif not nonCloser or e.gain > nonCloser then nonCloser = e.gain end
    end
  end
  local full = anyFull and nonFull and Fit.Position(nonFull, best, worst) or nil
  local partial
  if anyPartial and nonCloser then
    partial = Fit.Position(nonCloser, best, worst) * (ns.Dungeons.HEURISTICS.FIT_CRIT_PARTIAL_SHARE or 0.5)
  end
  return full, partial
end

-- Rating band for a 0-100 pick score.
function Fit:RatingFor(score, conflict)
  local H = ns.Dungeons.HEURISTICS
  if conflict then return Fit.RATINGS.poor end
  if score >= H.FIT_GREAT then return Fit.RATINGS.great end
  if score >= H.FIT_GOOD then return Fit.RATINGS.good end
  if score >= H.FIT_FAIR then return Fit.RATINGS.fair end
  return Fit.RATINGS.poor
end

-- Where a gain (ladder points) sits between the weakest (0) and the best (1) pick. With
-- nothing between them every pick sits in the middle.
function Fit.Position(gain, best, worst)
  local spread = best - worst
  if spread <= 1e-6 then return 0.5 end
  return math.min(1, math.max(0, (gain - worst) / spread))
end

-- Stakes (0-1): how much of the 0-100 scale the slot deserves. Full from a spread of
-- FIT_STAKES_FULL ladder points per player applying; second return: "no real difference".
function Fit.Stakes(best, worst, players)
  local H = ns.Dungeons.HEURISTICS
  players = math.max(1, players or 1)
  local spread = math.max(0, best - worst)
  local s = math.min(1, spread / ((H.FIT_STAKES_FULL or 6) * players))
  return s, spread < (H.FIT_STAKES_FLAT or 1) * players
end

-- A position (0-1) as a 0-100 score at stakes s: pulled toward FIT_STAKES_MID when little
-- separates the picks. Both are whole percents first, so the sum "Why N?" prints is this one.
function Fit.Staked(pos, s)
  local mid = ns.Dungeons.HEURISTICS.FIT_STAKES_MID or 70
  local p, w = math.floor(pos * 100 + 0.5), math.floor(s * 100 + 0.5)
  return math.floor((w * p + (100 - w) * mid) / 100 + 0.5)
end

---------------------------------------------------------------------------
-- "Group after:" - is the group OK once this person joins? Plain status from the same
-- Needs model (Analysis:Readiness), never a score.
-- Returns { status = "ready"|"thin"|"missing", missing = {labels}, thin = {labels},
--           slots = open slots left, text = full line, brief = thin count only,
--           short = compact form for narrow rows }
-- ready (optional): the Readiness of `r`, when the caller has it already.
---------------------------------------------------------------------------
local function SlotsText(n)
  if not n or n <= 0 then return "" end
  return ", " .. n .. " slot" .. (n == 1 and "" or "s") .. " open"
end

function Fit:GroupAfter(r, settings, slots, ready)
  Init()
  ready = ready or A:Readiness(r, settings)
  local miss, thin = {}, {}
  for _, row in ipairs(ready.risks or {}) do
    local label = row.label .. (row.unconfirmed and " (unconfirmed)" or "")
    if row.status == "missing" then miss[#miss + 1] = label
    elseif row.status == "thin" then thin[#thin + 1] = label end
  end
  local out = { missing = miss, thin = thin, slots = slots or 0 }
  out.status = (#miss > 0 and "missing") or (#thin > 0 and "thin") or "ready"
  local full, brief = {}, {}
  if #miss > 0 then
    local p = #miss .. " missing (" .. table.concat(miss, ", ") .. ")"
    full[#full + 1] = p; brief[#brief + 1] = p
  end
  if #thin > 0 then
    full[#full + 1] = #thin .. " thin (" .. table.concat(thin, ", ") .. ")"
    brief[#brief + 1] = #thin .. " thin"
  end
  if #full == 0 then full[1] = "Ready"; brief[1] = "Ready" end
  out.text = table.concat(full, ", ") .. SlotsText(slots)
  out.brief = table.concat(brief, ", ") .. SlotsText(slots)
  -- The cards: counts first, the names last (a narrow line cuts the end).
  local counts = {}
  if #miss > 0 then counts[1] = #miss .. " missing" end
  if #thin > 0 then counts[#counts + 1] = #thin .. " thin" end
  out.card = (#counts > 0 and table.concat(counts, ", ") or "Ready") .. SlotsText(slots) .. (#miss > 0 and (": " .. table.concat(miss, ", ")) or "")
  out.short = (#miss > 0 and (#miss .. " missing")) or (#thin > 0 and (#thin .. " thin")) or "Ready"
  return out
end
Fit.GROUP_AFTER_COLOR = { ready = "|cff54d978", thin = "|cfff5b84a", missing = "|cffee6161" }
Fit.GROUP_AFTER_ICON = {
  ready = "Interface\\RaidFrame\\ReadyCheck-Ready",
  thin = "Interface\\RaidFrame\\ReadyCheck-Waiting",
  missing = "Interface\\RaidFrame\\ReadyCheck-NotReady",
}

local function ValidRole(r)
  return (r == "TANK" or r == "HEALER" or r == "DAMAGER") and r or nil
end

-- Open slots per role for the current party: the slots Composition shows as empty
-- (Analysis:RosterToSlots), so both always agree and never count more than five players. Second
-- return: the roles with more players than slots ({ HEALER = 1 } with two healers; the second one
-- sits in another role's slot until somebody changes role).
function Fit:OpenRoles(members)
  Init()
  local open, over = { TANK = 0, HEALER = 0, DAMAGER = 0 }, { TANK = 0, HEALER = 0, DAMAGER = 0 }
  local slots = A:RosterToSlots(members)
  for s = 1, ns.NUM_SLOTS do
    local r = ns.SLOT_ROLES[s]
    over[r] = over[r] - 1
    if not slots[s] then open[r] = open[r] + 1 end
  end
  for _, m in ipairs(members) do
    local r = A.MemberRole(m)
    if r then over[r] = over[r] + 1 end
  end
  for _, r in ipairs(ROLES) do over[r] = over[r] > 0 and over[r] or nil end
  return open, over
end

---------------------------------------------------------------------------
-- Keystone level for the key being run, and where it comes from in words (ns:KeyLevel, the one
-- place that decides it): the key that is running (C_ChallengeMode.GetActiveKeystoneInfo, guarded
-- in ns:ActiveKey), then the level set by hand, then the player's OWN keystone when it matches the
-- dungeon.
-- confirmed present in 12.1.0 (build 69933) by /ens verify (keystone matched): C_MythicPlus.GetOwnedKeystoneChallengeMapID,
-- C_MythicPlus.GetOwnedKeystoneLevel, C_ChallengeMode.GetMapUIInfo(mapID) -> name.
---------------------------------------------------------------------------
function Fit:GetKeyLevel(dungeonKey)
  return ns:KeyLevel(dungeonKey)
end

---------------------------------------------------------------------------
-- Context: everything that only depends on the current party, computed once per refresh.
---------------------------------------------------------------------------
local function Concat(a, b)
  local out = {}
  for _, x in ipairs(a) do out[#out + 1] = x end
  for _, x in ipairs(b) do out[#out + 1] = x end
  return out
end

-- The classes these members already fill each role with: { ["DAMAGER:MAGE"] = true }.
function Fit.ClassesInRoles(members)
  local out = {}
  for _, m in ipairs(members) do
    local p = m.specID and UD:GetSpec(m.specID)
    local role, cls = A.MemberRole(m), p and p.class or m.classFile
    if role and cls then out[role .. ":" .. cls] = true end
  end
  return out
end

function Fit:BuildContext(members, dungeonKey, settings, keyLevel)
  Init()
  settings = settings or ns.db.settings
  local ctx = { members = members, dungeonKey = dungeonKey, settings = settings, keyLevel = keyLevel }
  ctx.opts = keyLevel and { keyLevel = keyLevel } or nil   -- for Analyze: the affixes of the same level
  ctx.base = A:Analyze(members, dungeonKey, settings, ctx.opts)
  ctx.basePenalty = A:Penalty(ctx.base, keyLevel)
  ctx.baseLadder = A:LadderTotal(ctx.base, keyLevel)   -- what pick ratings measure (1.6.5)
  ctx.baseCritical = Fit.CriticalGaps(ctx.base)
  ctx.baseReady = A:Readiness(ctx.base, settings)   -- the group's needs as it is
  ctx.open, ctx.over = self:OpenRoles(members)
  -- Reserved slots (1.5.0) count as members; an applicant whose role has no open slot because
  -- of one rates Poor, with that as the reason.
  ctx.reservedRoles = {}
  for _, m in ipairs(members) do
    if m.reserved then
      local p = m.specID and UD:GetSpec(m.specID)
      local r = (p and p.role) or m.role
      if r then ctx.reservedRoles[r] = (ctx.reservedRoles[r] or 0) + 1 end
    end
  end
  ctx.bestGain, ctx.bestSpec, ctx.critFloor, ctx.critPartialFloor = {}, {}, {}, {}
  ctx.worstGain, ctx.specGain = {}, {}
  for _, role in ipairs(ROLES) do
    -- best / worst: the ladder gain of the strongest and the weakest spec of the role for one
    -- open slot (the scale a single applicant is placed on). `gain` (penalty points) only
    -- orders the look-ahead pool, as before.
    local best, bestSpec, worst
    local gains, lgains = {}, {}
    for _, specID in ipairs(UD:SpecsForRole(role)) do
      local r = A:Analyze(Concat(members, { { specID = specID } }), dungeonKey, settings, ctx.opts)
      local g = ctx.basePenalty - A:Penalty(r, keyLevel)
      local lg = ctx.baseLadder - A:LadderTotal(r, keyLevel)
      local cc = Fit.CriticalClose(ctx.baseCritical, r)
      gains[#gains + 1] = { specID = specID, gain = g }
      lgains[#lgains + 1] = { specID = specID, gain = lg, kind = cc and cc.kind or nil }
      ctx.specGain[specID] = lg
      if not best or lg > best then best, bestSpec = lg, specID end
      if not worst or lg < worst then worst = lg end
    end
    best, worst = best or 0, worst or 0
    ctx.bestGain[role], ctx.bestSpec[role] = best, bestSpec
    ctx.worstGain[role] = worst
    -- Critical-gap floors (positions 0-1): a full closer rates at least as high as the best
    -- spec of the role that doesn't fully close one; a partial closer at least the partial share.
    ctx.critFloor[role], ctx.critPartialFloor[role] = Fit.CritFloors(lgains, best, worst)
    -- Candidate pool for "fill the remaining slots" lookahead: the best spec of the most useful
    -- classes only (never one that fills the role already), which keeps the greedy search to a
    -- few analyses per slot.
    table.sort(gains, function(x, y) if x.gain ~= y.gain then return x.gain > y.gain end return x.specID < y.specID end)
    ctx.pool = ctx.pool or {}
    local pool, taken = {}, Fit.ClassesInRoles(members)
    ctx.pool[role] = pool
    for _, x in ipairs(gains) do
      local key = role .. ":" .. UD:GetSpec(x.specID).class
      if #pool < LOOKAHEAD_POOL and not taken[key] then taken[key] = true; pool[#pool + 1] = x.specID end
    end
  end
  -- Class -> existing member label, for overlap notes.
  ctx.classes = {}
  for _, m in ipairs(ctx.base.members) do
    ctx.classes[m.classFile] = ctx.classes[m.classFile] or m.label
  end
  return ctx
end

-- The scale for a premade (1.6.5): the ladder gain of the best and of the weakest group that
-- could fill the premade's roles, each found greedily (the best single pick, then its best
-- partner, and so on; the same for the weakest). Cached with the context per premade shape
-- (its roles), since every premade of that shape shares it, and per group tried, since shapes
-- share their first picks. Returns { best, worst, bestNames, worstNames }. Measured November 11,
-- 2026: the greedy best pair was within a quarter ladder point of the true best pair in 10 of 12
-- groups.
function Fit:PremadeRange(ctx, roles)
  local sorted = {}
  for i, r in ipairs(roles) do sorted[i] = r end
  table.sort(sorted)
  local key = table.concat(sorted, ",")
  ctx.premadeRange, ctx.tried = ctx.premadeRange or {}, ctx.tried or {}
  if ctx.premadeRange[key] then return ctx.premadeRange[key] end
  local function Fill(sign)
    local cur = Concat(ctx.members, {})
    local left = {}
    for _, r in ipairs(sorted) do left[r] = (left[r] or 0) + 1 end
    local names, total, sofar = {}, 0, ""
    for step = 1, #sorted do
      local pickGain, pickSpec, pickRole
      for _, role in ipairs(ROLES) do
        if (left[role] or 0) > 0 then
          for _, specID in ipairs(UD:SpecsForRole(role)) do
            -- The first pick alone: what BuildContext worked out for every spec.
            local try = sofar .. specID
            local g = step == 1 and ctx.specGain[specID] or ctx.tried[try]
            if not g then
              cur[#cur + 1] = { specID = specID }
              g = ctx.baseLadder - A:LadderTotal(A:Analyze(cur, ctx.dungeonKey, ctx.settings, ctx.opts), ctx.keyLevel)
              cur[#cur], ctx.tried[try] = nil, g
            end
            if not pickGain or sign * g > sign * pickGain then pickGain, pickSpec, pickRole = g, specID, role end
          end
        end
      end
      if not pickSpec then break end
      cur[#cur + 1] = { specID = pickSpec }
      left[pickRole] = left[pickRole] - 1
      sofar = sofar .. pickSpec .. ","
      names[#names + 1] = UD:SpecName(pickSpec) .. " " .. UD:ClassName(UD:GetSpec(pickSpec).class)
      total = pickGain
    end
    return total, names
  end
  local best, bestNames = Fill(1)
  local worst, worstNames = Fill(-1)
  if worst > best then worst = best end
  local range = { best = best, worst = worst, bestNames = bestNames, worstNames = worstNames }
  ctx.premadeRange[key] = range
  return range
end

-- Greedily fill `open` role slots with the spec that lowers the penalty most at each step, never
-- a class twice in a role. Returns the list of picked spec IDs and the analysis of the filled
-- group (nil when nothing was open).
function Fit:GreedyFill(ctx, members, open, memoKey)
  local memo = memoKey and ctx.greedyMemo and ctx.greedyMemo[memoKey]
  if memo then return memo[1], memo[2] end
  local cur, taken = Concat(members, {}), Fit.ClassesInRoles(members)
  local left = {}
  for r, n in pairs(open) do left[r] = n end
  local picks, filled = {}, nil
  while true do
    local bestP, bestSpec, bestRole, bestR
    for _, role in ipairs(ROLES) do
      if (left[role] or 0) > 0 then
        for _, specID in ipairs(ctx.pool[role] or {}) do
          if not taken[role .. ":" .. UD:GetSpec(specID).class] then
            cur[#cur + 1] = { specID = specID }
            local r = A:Analyze(cur, ctx.dungeonKey, ctx.settings, ctx.opts)
            local p = A:Penalty(r, ctx.keyLevel)
            cur[#cur] = nil
            if not bestP or p < bestP then bestP, bestSpec, bestRole, bestR = p, specID, role, r end
          end
        end
      end
    end
    if not bestSpec then break end
    cur[#cur + 1] = { specID = bestSpec }
    picks[#picks + 1], filled = bestSpec, bestR
    taken[bestRole .. ":" .. UD:GetSpec(bestSpec).class] = true
    left[bestRole] = left[bestRole] - 1
  end
  if memoKey then
    ctx.greedyMemo = ctx.greedyMemo or {}
    ctx.greedyMemo[memoKey] = { picks, filled }
  end
  return picks, filled
end

-- The best way to fill the slots still open once this application is in: { "Arcane Mage", ... },
-- nil when nothing is left to fill. Worked out when somebody reads it (their details, or the
-- headline with one slot left): it takes dozens of analyses and never changes the rating.
-- Second return: the picked specs and the analysis of the filled group.
function Fit:BestPartners(ctx, ev)
  if ev.roleConflict or not ev.openAfter then return nil end
  -- Memo key: applicants with the same specs (a common case) share the look-ahead.
  local sig, open = {}, ev.openAfter
  for _, a in ipairs(ev.adds) do sig[#sig + 1] = tostring(a.specID or a.classFile) end
  table.sort(sig)
  local memo = table.concat(sig, ",") .. "|" .. (open.TANK or 0) .. (open.HEALER or 0) .. (open.DAMAGER or 0)
  local picks, filled = self:GreedyFill(ctx, Concat(ctx.members, ev.adds), open, memo)
  if not picks[1] then return nil end
  local names = {}
  for _, sid in ipairs(picks) do names[#names + 1] = UD:SpecName(sid) .. " " .. UD:ClassName(UD:GetSpec(sid).class) end
  ev.bestPartners = names
  return names, picks, filled
end

-- With one slot left: what it has to bring for the group to have nothing missing, and the best
-- pick that does ("Battle resurrection and Bloodlust / Heroism (e.g. Feral Druid)"). nil when
-- nothing is missing, or the best pick for the slot leaves something missing.
function Fit:LastSlotNeeds(ctx, ev, ready)
  local slots = 0
  for _, n in pairs(ev.openAfter or {}) do slots = slots + n end
  if slots ~= 1 or ev.groupAfter.status ~= "missing" then return nil end
  -- No pick that could answer every missing need, itself or another way: nothing to look for.
  local able = false
  for role, n in pairs(ev.openAfter) do
    for _, specID in ipairs(n > 0 and ctx.pool[role] or {}) do
      local p, all = UD:GetSpec(specID), true
      for _, row in ipairs(ready.risks) do
        if row.status == "missing" then
          local any = false
          for _, k in ipairs(row.coverKeys) do any = any or UD:Sources(p, k, ctx.settings) ~= nil end
          for _, a in ipairs(row.altKeys or {}) do any = any or UD:Sources(p, a.key, ctx.settings) ~= nil end
          all = all and any
        end
      end
      able = able or all
    end
  end
  if not able then return nil end
  local names, picks, filled = self:BestPartners(ctx, ev)
  if not names or A:Readiness(filled, ctx.settings).counts.missing > 0 then return nil end
  local p, brings, labels = UD:GetSpec(picks[1]), true, {}
  for _, row in ipairs(ready.risks) do
    if row.status == "missing" then
      labels[#labels + 1] = row.label
      if not UD:Sources(p, row.cap, ctx.settings) then brings = false end
    end
  end
  -- They answer it another way: with one need the need alone is still right, without an example.
  if not brings and #labels > 1 then return nil end
  return A.JoinNatural(labels) .. (brings and (" (e.g. " .. names[1] .. ")") or "")
end

---------------------------------------------------------------------------
-- Helpers for the explanation text
---------------------------------------------------------------------------
local function ProfileFor(a)
  local p = a.specID and UD:GetSpec(a.specID)
  if p then return p, false end
  if a.classFile then return UD:ClassCommonProfile(a.classFile, a.role), true end
  return nil, true
end

-- "What they bring": one line per capability, buffs first.
local function BringsLines(profile, settings)
  local lines = {}
  if not profile then return lines end
  for _, bkey in ipairs(profile.buffs) do
    for _, b in ipairs(UD.BUFFS) do
      if b.key == bkey then lines[#lines + 1] = { cap = "buff", text = "Raid buff: " .. ns.Links:Buff(b.key) } end
    end
  end
  for _, key in ipairs(KEY_CAPS) do
    local src = UD:Sources(profile, key, settings)
    if src and #src > 0 then
      local names = {}
      for _, e in ipairs(src) do
        local tag = e.talent and " (talent)" or e.pet and " (pet)" or e.long and " (long CD)"
          or e.conditional and (" (" .. e.conditional .. ")") or e.verify and " (unconfirmed)" or ""
        names[#names + 1] = ns.Links:Ability(e.name, key, profile.id) .. tag
      end
      -- An ability named like its need ("Bloodlust / Heroism") isn't preceded by the same words.
      local label = UD:CapLabel(key)
      local text = (#src == 1 and src[1].name == label) and names[1] or (label .. ": " .. table.concat(names, ", "))
      lines[#lines + 1] = { cap = key, text = text }
    end
  end
  return lines
end

local function ProviderLabels(providers, skipApplicant)
  local out = {}
  for _, p in ipairs(providers or {}) do
    if not (skipApplicant and p.member.applicant) then out[#out + 1] = p.member.label end
  end
  return out
end

local function ApplicantProvides(providers)
  for _, p in ipairs(providers or {}) do if p.member.applicant then return true end end
  return false
end

-- The picked dungeon doesn't ask for this need: a dispel none of its rows takes, or a need nobody
-- in the group brings that no row asks for or takes as another answer.
local function NotAsked(ctx, key)
  if ctx.base.unasked[key] then return true end
  local row = ctx.baseReady.rows[key]
  return ctx.base.dungeon and not ctx.base.dungeon.unknown and row and row.status == "none" and not row.altFor or false
end

local function ShortSource(src)
  if not src then return "" end
  return (src:gsub("%s*%(.-%)", ""))
end

---------------------------------------------------------------------------
-- Experience: how ready an application looks for THIS key, from Blizzard's per-dungeon data
-- (best run of the listed dungeon this season). Returns nil when it can't be judged (no key
-- level, or the client gave no per-dungeon data for anyone), else
-- { points = 0-100, weight = 0-1, text = short phrase, verdict = "proven"|"close"|"stretch"|"new" }.
---------------------------------------------------------------------------
function Fit:ExperienceWeight(level)
  local H = DD.HEURISTICS
  if not level then return 0 end
  if level <= 5 then return H.EXPERIENCE_WEIGHT_LOW or 0.10 end
  if level <= 9 then return H.EXPERIENCE_WEIGHT_MID or 0.20 end
  return H.EXPERIENCE_WEIGHT_HIGH or 0.30
end

-- Never fewer points for a run of this dungeon than for none at all.
local NO_RUN = 30
local function MemberExperience(best, level)
  local lvl = best.level or 0
  if lvl <= 0 then return NO_RUN, "new", "no run of this dungeon yet" end
  if best.timed then
    if lvl >= level then return 100, "proven", string.format("timed +%d here", lvl) end
    if lvl >= level - 2 then return 80, "close", string.format("timed +%d here", lvl) end
    return math.max(NO_RUN, 80 - 15 * (level - 2 - lvl)), "stretch", string.format("best timed here +%d", lvl)
  end
  if lvl >= level then return 60, "close", string.format("+%d here, over time", lvl) end
  return math.max(NO_RUN, 50 - 10 * (level - lvl)), "stretch", string.format("best here +%d, over time", lvl)
end

function Fit:Experience(members, level)
  Init()
  if not level then return nil end
  local sum, n, worst, below = 0, 0, nil, false
  local texts = {}
  for _, m in ipairs(members or {}) do
    if m.bestHere then
      local pts, verdict, text = MemberExperience(m.bestHere, level)
      sum, n = sum + pts, n + 1
      texts[#texts + 1] = (#members > 1 and (tostring(m.name) .. ": ") or "") .. text
      if not worst or pts < worst.points then worst = { points = pts, verdict = verdict } end
      if (m.bestHere.level or 0) < level then below = true end
    end
  end
  if n == 0 then return nil end
  return { points = math.floor(sum / n + 0.5), weight = self:ExperienceWeight(level), verdict = worst.verdict,
           text = table.concat(texts, "; "), below = below }   -- below: someone's best here is under the key
end

---------------------------------------------------------------------------
-- Evaluate one application (one player or a premade group applying together).
-- group = { applicantID, members = { { name, classFile, specID?, role? , score?, itemLevel? } } }
---------------------------------------------------------------------------
function Fit:Evaluate(ctx, group)
  Init()
  local H = DD.HEURISTICS
  local ev = {
    applicantID = group.applicantID, members = group.members,
    brings = {}, complements = {}, overlaps = {}, dungeonFixes = {}, dungeonStill = {}, notes = {},
  }

  -- Build analysis members for the applicant(s) + role fit.
  local adds, open, conflicts, roles, pendingAny = {}, {}, {}, {}, false
  for r, n in pairs(ctx.open) do open[r] = n end
  for _, a in ipairs(group.members) do
    local profile, pending = ProfileFor(a)
    if pending then pendingAny = true end
    local role = (profile and profile.role) or ValidRole(a.role) or "DAMAGER"
    roles[#roles + 1] = role
    if open[role] and open[role] > 0 then open[role] = open[role] - 1
    else conflicts[#conflicts + 1] = role end
    adds[#adds + 1] = { specID = a.specID, classFile = a.classFile, label = a.name, role = role, applicant = true }
    for _, line in ipairs(BringsLines(profile, ctx.settings)) do
      ev.brings[#ev.brings + 1] = (#group.members > 1 and (tostring(a.name) .. " - ") or "") .. line.text
    end
  end
  ev.roles, ev.pending, ev.roleConflict = roles, pendingAny, #conflicts > 0
  -- The friend a slot is reserved for, whatever they apply as: Hide Poor keeps this card (1.5.0
  -- review, R6) and Fill group leaves the invite to you.
  for _, a in ipairs(group.members) do
    for _, m in ipairs(ctx.members) do
      if m.reserved and m.full and a.full and m.full:lower() == a.full:lower() then ev.reservedFriend = tostring(a.name) end
    end
  end

  local after = A:Analyze(Concat(ctx.members, adds), ctx.dungeonKey, ctx.settings, ctx.opts)
  ev.after = after
  -- Gaps closed, in ladder points (1.6.5).
  local gain = ctx.baseLadder - A:LadderTotal(after, ctx.keyLevel)
  local best, worst
  if #roles == 1 then
    best, worst = ctx.bestGain[roles[1]] or 0, ctx.worstGain[roles[1]] or 0
  else
    -- A premade is measured against the best and the weakest group that could really fill its
    -- slots (two players can't close the same gap twice, so the sum of each role's best single
    -- pick was a top no pair could reach: before 1.6.5 no premade rated Great).
    local range = self:PremadeRange(ctx, roles)
    best, worst = range.best, range.worst
    ev.rangeBest, ev.rangeWorst = range.bestNames, range.worstNames
  end
  ev.gain, ev.best, ev.worst = gain, best, worst
  -- Itemized: which gaps this applicant closes or opens, and synergy (same numbers as gain).
  ev.breakdown = A:LadderDelta(ctx.base, after, ctx.keyLevel)

  -- Pick rating: position between the weakest and the strongest pick for the slot(s), then the
  -- stakes: with little between them the rating is pulled toward the middle instead of being
  -- stretched over the whole scale.
  local pos = Fit.Position(gain, best, worst)
  local stakes, flat = Fit.Stakes(best, worst, #roles)
  ev.position = math.floor(pos * 100 + 0.5)          -- 0 = the weakest pick, 100 = the best
  ev.stakes, ev.spread = stakes, math.max(0, best - worst)
  ev.flat = flat and not ev.roleConflict
  ev.rawImmediate = Fit.Staked(pos, stakes)          -- the pick score itself
  -- Critical gaps: full or partial close, and the floor that goes with it (one-player
  -- applications; premades get the cross-applicant step in EvaluateAll).
  ev.critClose = Fit.CriticalClose(ctx.baseCritical, after)
  ev.closesCritical = ev.critClose ~= nil
  ev.closesCriticalFull = ev.critClose ~= nil and ev.critClose.kind == "full"
  if ev.critClose and #roles == 1 and not ev.roleConflict then
    local floorRel = ev.critClose.kind == "full" and ctx.critFloor[roles[1]] or ctx.critPartialFloor[roles[1]]
    if floorRel then ev.critFloor = Fit.Staked(floorRel, stakes) end
  end
  -- Utility pick after the critical-gap floor (no experience): drives the headline and coaching.
  ev.immediate = math.max(ev.rawImmediate, ev.critFloor or 0)

  -- The slots still open once they're in: for the look-ahead (Fit:BestPartners; not part of the
  -- score) and "Group after:", the plain status of the group once they join.
  local slotsLeft = 0
  for _, n in pairs(open) do slotsLeft = slotsLeft + math.max(0, n) end
  if slotsLeft > 0 and not ev.roleConflict then ev.openAfter, ev.adds = open, adds end
  local readyAfter = A:Readiness(after, ctx.settings)
  ev.groupAfter = self:GroupAfter(after, ctx.settings, ev.roleConflict and 0 or slotsLeft, readyAfter)

  local score = ev.rawImmediate
  ev.fitScore = score   -- utility fit alone (the pick score, before the critical-gap rule)
  -- Experience in this dungeon at this key level (Blizzard's per-dungeon data).
  ev.experience = self:Experience(group.members, ctx.keyLevel)
  if ev.experience and not ev.roleConflict then
    local w = ev.experience.weight
    score = math.floor((1 - w) * score + w * ev.experience.points + 0.5)
  end
  ev.blended = score    -- after the experience mix, before the critical-gap rule
  -- Past keys together (1.5.0, opt-in): the same points Fill group uses at this key's
  -- strictness, before the critical-gap floor, so a full closer still never rates below anyone
  -- who doesn't fully close a critical need.
  ev.past = Fit.PastAdjust(group.members, ctx)
  if ev.past and not ev.roleConflict and ev.past.points ~= 0 then
    score = math.max(0, math.min(100, score + ev.past.points))
  end
  ev.pastScore = score
  if ev.critFloor and score < ev.critFloor then
    score = ev.critFloor
    ev.critFloored = ev.critClose.kind   -- "full" or "partial"
  end
  if ev.roleConflict then score = math.min(score, 15) end
  ev.baseScore = score  -- before the cross-applicant lift (EvaluateAll resets to this)
  ev.score = score
  ev.rating = self:RatingFor(score, ev.roleConflict)

  -- Complements: what changes for the group's existing classes.
  local base = ctx.base
  -- Raid buff synergy: buffs they bring that suit your damage profile, and your existing
  -- buffs that suit theirs.
  for _, d in ipairs(A:SynergyDelta(base, after)) do
    ev.complements[#ev.complements + 1] = { weight = d.gain >= 1.5 and 3 or 2, synergy = true, text = d.long }
  end
  for _, b in ipairs(base.buffs.present) do
    if not b.universal then
      local info, who = UD.BUFF_INFO[b.key], {}
      for _, a in ipairs(group.members) do
        local f = UD:BuffBenefit(info, (ProfileFor(a)))
        if f and f >= 1 then who[#who + 1] = tostring(a.name) end
      end
      if #who > 0 then
        ev.complements[#ev.complements + 1] = { weight = 1, synergy = true,
          text = (#group.members == 1 and "Benefits" or A.JoinNatural(who) .. (#who == 1 and " benefits" or " benefit"))
            .. " from your " .. ns.Links:Buff(b.key) .. " (" .. b.from .. ")" }
      end
    end
  end
  for _, b in ipairs(after.buffs.present) do
    local had = false
    for _, x in ipairs(base.buffs.present) do if x.key == b.key then had = true end end
    if not had and b.universal then
      ev.complements[#ev.complements + 1] = { weight = 1, text = "Adds " .. ns.Links:Buff(b.key) .. " (" .. b.effect .. ", everyone)" }
    elseif not had and b.strength == "none" then
      ev.overlaps[#ev.overlaps + 1] = ns.Links:Buff(b.key) .. " does little here: no " .. (b.who or "beneficiaries") .. " in the group"
    end
  end
  for _, key in ipairs(KEY_CAPS) do
    local before, now = base.caps[key] or {}, after.caps[key] or {}
    if ApplicantProvides(now) then
      local label = UD:CapLabel(key)
      if NotAsked(ctx, key) then
        -- Nothing in this dungeon asks for it: listed, never a reason to invite.
        if #before == 0 then
          ev.complements[#ev.complements + 1] = { weight = 0, cap = key, text = "Adds " .. label .. " (nothing here asks for it)" }
        end
      elseif #before == 0 then
        ev.complements[#ev.complements + 1] = { weight = 5, cap = key,
          text = "Adds " .. label .. " - your group has none" }
      elseif #before == 1 and BACKUP_CAPS[key] then
        ev.complements[#ev.complements + 1] = { weight = 2, cap = key,
          text = "Second " .. label .. ", backing up " .. ProviderLabels(before)[1] }
      elseif SINGLETON_CAPS[key] then
        ev.overlaps[#ev.overlaps + 1] = label .. " already covered by " .. table.concat(ProviderLabels(before), ", ")
      end
    end
  end
  -- Interrupt rotation depth and range balance.
  local bi, ai = base.interrupts, after.interrupts
  if ai.short > bi.short then
    local txt = string.format("Rotational interrupts %d -> %d", bi.short, ai.short)
    local addedRanged = (ai.byRange.ranged or 0) > (bi.byRange.ranged or 0)
    local addedMelee = (ai.byRange.melee or 0) > (bi.byRange.melee or 0)
    if bi.count > 0 and addedRanged and (bi.byRange.ranged or 0) == 0 then
      txt = txt .. "; a ranged kick balances your melee-only interrupts"
    elseif bi.count > 0 and addedMelee and (bi.byRange.melee or 0) == 0 then
      txt = txt .. "; adds a melee kick next to your ranged ones"
    end
    ev.complements[#ev.complements + 1] = { weight = bi.short <= 1 and 4 or 1, text = txt }
  end
  -- New crowd-control types.
  local newCC = {}
  for _, t in ipairs(UD.CC_TYPES) do
    if (after.cc.types[t] or 0) > 0 and (base.cc.types[t] or 0) == 0 then newCC[#newCC + 1] = t end
  end
  if #newCC > 0 then
    ev.complements[#ev.complements + 1] = { weight = 1, text = "New CC types: " .. table.concat(newCC, ", ") }
  end
  table.sort(ev.complements, function(x, y)
    if x.weight ~= y.weight then return x.weight > y.weight end
    return x.text < y.text
  end)
  if #ev.complements == 0 and #base.members > 0 then
    ev.complements[#ev.complements + 1] = { weight = 0, text = "Adds nothing your group doesn't already have" }
  end

  -- Overlaps: classes already present (duplicate class = no new raid buff).
  for _, a in ipairs(group.members) do
    local profile = ProfileFor(a)
    local cls = profile and profile.class or a.classFile
    if cls and ctx.classes[cls] then
      local buffNames = {}
      for _, bkey in ipairs(profile and profile.buffs or {}) do
        for _, b in ipairs(UD.BUFFS) do if b.key == bkey then buffNames[#buffNames + 1] = ns.Links:Buff(b.key) end end
      end
      ev.overlaps[#ev.overlaps + 1] = "Same class as " .. ctx.classes[cls] ..
        (#buffNames > 0 and (" - " .. table.concat(buffNames, ", ") .. " already present") or "")
    end
  end

  -- Dungeon / key fit.
  local bd, ad = base.dungeon, after.dungeon
  if ad and not ad.unknown and bd then
    local before = {}
    for _, it in ipairs(bd.items) do before[it.req.id] = it end
    local helps, kicksWere, kicksAre = 0, before.AGG_KICKS, nil
    for _, it in ipairs(ad.items) do
      if it.aggregate then kicksAre = it end
      local was = before[it.req.id]
      local theirs = ApplicantProvides(it.providers)
      if theirs then helps = helps + 1 end
      if was and was.status ~= it.status and theirs then
        local sevRank = DD.SEVERITY_RANK[it.req.severity] or 4
        -- Missing and now thin is only part of the way.
        local partial = was.status == "missing" and it.status == "thin"
        local verb = partial and "Partly covers " or was.status == "missing" and "Covers " or "Shores up "
        local via = A.AnsweredWith(was, it)
        ev.dungeonFixes[#ev.dungeonFixes + 1] = {
          rank = (was.status == "missing" and 0 or 10) + sevRank + (partial and 0.5 or 0), severity = it.req.severity, id = it.req.id,
          unconfirmed = it.unconfirmed, cap = it.req.need, partial = partial, via = via,
          text = verb .. A.FixText(it.req.need, ShortSource(A.Decorate(it.req.source or "", it.req.need, it.req.dungeon)), via)
            .. (it.unconfirmed and " [unconfirmed]" or ""),
        }
      end
    end
    -- The kick count is a row only while it's short: gone means they completed it.
    if kicksWere and not kicksAre then
      ev.dungeonFixes[#ev.dungeonFixes + 1] = { rank = 5, severity = "high",
        text = "Brings the kick rotation up to what " .. ad.name .. " wants" }
    elseif kicksWere and kicksWere.status ~= kicksAre.status then
      ev.dungeonFixes[#ev.dungeonFixes + 1] = { rank = 5.5, severity = "high", partial = true,
        text = (A.KickText(ad.aggregate, after.interrupts.short - base.interrupts.short):gsub("^%l", string.upper)) }
    end
    table.sort(ev.dungeonFixes, function(x, y) return x.rank < y.rank end)
    for _, it in ipairs(ad.gaps) do
      ev.dungeonStillItems = ev.dungeonStillItems or {}
      ev.dungeonStillItems[#ev.dungeonStillItems + 1] = it
      ev.dungeonStill[#ev.dungeonStill + 1] = (it.status == "missing" and "Still missing " or "Still thin ")
        .. UD:CapLabel(it.req.need) .. " (" .. ShortSource(A.Decorate(it.req.source or "", it.req.need, it.req.dungeon)) .. ")"
    end
    ev.dungeonHelps = helps
    ev.dungeonName = ad.name
    if ad.incomplete then ev.notes[#ev.notes + 1] = ad.name .. " data is unconfirmed; treat key fit as an estimate." end
  end

  if pendingAny then
    ev.notes[#ev.notes + 1] = "Spec not shared by the Group Finder: rated on utility every spec of the class has."
  end
  -- Low keys: coach the host toward giving a newer player the run when they fit.
  local lowKey = ctx.keyLevel and ctx.keyLevel <= (H.LOW_KEY_LEVEL or 9)
  local utility = ev.immediate or 0
  if lowKey and not ev.roleConflict and not ev.flat and ev.experience and ev.experience.points < 70 and ev.experience.below
     and utility >= H.FIT_GOOD then
    ev.coaching = string.format("Less experienced here, but a strong fit: +%d is a good key to give them the run.", ctx.keyLevel)
    ev.notes[#ev.notes + 1] = ev.coaching
  end
  if ev.flat then
    ev.notes[#ev.notes + 1] = "No real difference between picks for this slot: decide on experience" ..
      (ev.experience and (" (" .. ev.experience.text .. ")") or "") .. "."
  end
  if ev.experience then
    ev.notes[#ev.notes + 1] = string.format("Experience counts %d%% of the rating at +%d (utility %d, experience %d).",
      math.floor(ev.experience.weight * 100 + 0.5), ctx.keyLevel, ev.fitScore, ev.experience.points)
  end
  if ctx.keyLevel and H.HIGH_KEY_LEVEL and ctx.keyLevel >= H.HIGH_KEY_LEVEL then
    ev.notes[#ev.notes + 1] = string.format("+%d key: thin coverage weighs more than at lower keys.", ctx.keyLevel)
  end
  if ctx.bestSpec[roles[1]] and score < H.FIT_GREAT and not ev.roleConflict and not ev.flat
     and ctx.bestSpec[roles[1]] ~= group.members[1].specID then
    local bs = ctx.bestSpec[roles[1]]
    ev.idealPick = UD:SpecName(bs) .. " " .. UD:ClassName(UD:GetSpec(bs).class)
  end

  -- Headline: the single most useful reason, in priority order.
  if ev.roleConflict then
    local r = conflicts[1]
    local held = ctx.reservedRoles and ctx.reservedRoles[r] or 0
    local free, want = ctx.open[r] or 0, 0
    for _, x in ipairs(roles) do if x == r then want = want + 1 end end
    ev.tooMany = free > 0 or nil   -- a slot is open, just not one for each of them
    if ev.reservedFriend then
      ev.headline = "Your reserved slot is for " .. ev.reservedFriend .. ": invite them yourself"
    elseif free > 0 then
      ev.headline = "Only " .. free .. " " .. ROLE_NAME[r] .. " slot" .. (free == 1 and "" or "s") .. " open, and " .. want .. " of them are " .. ROLE_NAME[r]
    elseif held > 0 then
      ev.headline = "No open " .. ROLE_NAME[r] .. " slot - the last " .. (held > 1 and (held .. " ") or "")
        .. ROLE_NAME[r] .. (held > 1 and " slots are" or " slot is") .. " reserved"
    else
      ev.headline = "No open " .. ROLE_NAME[r] .. " slot - you already have " ..
        (SLOTS_PER_ROLE[r] == 1 and ("a " .. ROLE_NAME[r]:lower()) or (SLOTS_PER_ROLE[r] .. " " .. ROLE_NAME[r]))
    end
  else
    -- Leaves nothing missing, the last dungeon need included: the clearest reason to invite. It
    -- counts every need "Group after:" does (Bloodlust and the dispels too). A thin need is a gap
    -- too, so "all your gaps" is only for a group that ends up with none.
    local dungeonMissing = false
    for _, it in ipairs((base.dungeon and base.dungeon.gaps) or {}) do
      if it.status == "missing" and not it.unconfirmed and not it.aggregate then dungeonMissing = true; break end
    end
    local firstFix = ev.dungeonFixes[1]
    if dungeonMissing and ev.groupAfter.status ~= "missing" and firstFix and firstFix.text:find("^Covers ") then
      local filled, viaOf = {}, {}
      for _, f in ipairs(ev.dungeonFixes) do
        if f.cap and viaOf[f.cap] ~= false then viaOf[f.cap] = f.via or false end
      end
      for _, row in ipairs(ctx.baseReady.risks) do
        local now, via = readyAfter.rows[row.cap], viaOf[row.cap]
        if not now or now.status ~= "thin" then
          filled[#filled + 1] = row.label .. (via and (" with " .. UD:CapWith(via)) or "")
        end
      end
      local cast = firstFix.text:gsub("^Covers ", "")
      ev.onlyGap = true
      if ev.groupAfter.status == "thin" then
        ev.headline = "Leaves nothing missing: covers " .. (#filled > 1 and table.concat(filled, ", ") or cast)
      else
        ev.headline = #filled == 1 and ("Fills your only gap: " .. cast) or ("Fills all your gaps: " .. table.concat(filled, ", "))
      end
    end
    local strongFix
    for _, f in ipairs(ev.dungeonFixes) do
      if not f.unconfirmed and (f.severity == "critical" or f.severity == "high") then strongFix = f; break end
    end
    if ev.headline then
      -- set above (fills the last gap)
    elseif strongFix then
      ev.headline = strongFix.text
    elseif (ev.immediate or 0) < DD.HEURISTICS.FIT_GOOD then
      local need = self:LastSlotNeeds(ctx, ev, readyAfter)
      if need then ev.headline = "OK if the last slot brings " .. need end
    end
  end
  if not ev.headline then
    if ev.complements[1] and ev.complements[1].weight >= 3 then
      ev.headline = ev.complements[1].text
    elseif ev.dungeonFixes[1] then
      ev.headline = ev.dungeonFixes[1].text
    elseif ev.complements[1] and ev.complements[1].weight > 0 then
      ev.headline = ev.complements[1].text
    else
      ev.headline = "Fills the slot but adds little new utility"
    end
  end
  return ev
end

---------------------------------------------------------------------------
-- Past keys together in the pick rating (1.5.0, F2; off unless "Show past keys in pick
-- ratings" is on). Per player: + the level's points for one you've timed with, - for one
-- you've failed with (History:Standing). Returns nil when off or nobody has a shared key.
---------------------------------------------------------------------------
function Fit.PastAdjust(members, ctx)
  local settings = ctx and ctx.settings or ns.db.settings
  local pk = settings.pastKeys or {}
  if not pk.rating or not ns.History then return nil end
  local level = ns.FillGroup and ns.FillGroup:Level(settings, ctx and ctx.keyLevel) or "standard"
  local w = ns.History:PastPoints(level)
  local out = { points = 0, timed = 0, failed = 0, level = level, w = w, parts = {} }
  for _, m in ipairs(members or {}) do
    local st, c = ns.History:Standing(m.full, settings)
    if st == "timed" then out.timed = out.timed + 1; out.points = out.points + w
    elseif st == "failed" then out.failed = out.failed + 1; out.points = out.points - w end
    if c and st then out.parts[#out.parts + 1] = ((#members > 1) and (tostring(m.name) .. ": ") or "") .. ns.History:WithText(c) end
  end
  if out.timed == 0 and out.failed == 0 then return nil end
  out.rank = (out.timed > out.failed) and 1 or ((out.failed > out.timed) and -1 or 0)
  return out
end

-- Part of ForLiveGroup's context signature: past keys change the rating only when it's on.
function Fit.PastSig(settings)
  local pk = settings.pastKeys or {}
  if not pk.rating or not ns.History then return "off" end
  local runs = ns.db.history or {}
  return table.concat({ "on", tostring(pk.failed), tostring((settings.fill or {}).level), tostring(#runs),
    tostring(runs[1] and runs[1].started), tostring(runs[1] and runs[1].result) }, ":")
end

---------------------------------------------------------------------------
-- "Why N?": the score's steps in the order they're applied, each with the value it ends on,
-- so every number on the card adds up. Returns { { text, value = number|nil } }; the last
-- step with a value equals ev.score. (The gap lines and their total come from ev.breakdown.)
---------------------------------------------------------------------------
local function CloseText(cc, onlyFull)
  local parts = {}
  for _, c in ipairs(cc.closes) do
    if not onlyFull or c.full then parts[#parts + 1] = c.label .. (c.how and (": " .. c.how) or "") end
    if #parts == 2 then break end
  end
  return table.concat(parts, "; ")
end

function Fit:ScoreSteps(ctx, ev)
  Init()
  local H = DD.HEURISTICS
  local steps = {}
  local n = #(ev.roles or {})
  local who = n > 1 and ("picks for these " .. n .. " slots") or ((ROLE_NAME[ev.roles and ev.roles[1]] or "player") .. " for this slot")
  -- 1. The position between the weakest and the best pick, in ladder points.
  local function P(x) return (string.format("%.1f", x):gsub("%.0$", "")) end
  local against = ""
  if n > 1 and ev.rangeBest and #ev.rangeBest > 0 then
    against = " (a premade is measured against groups that could really fill its slots; the best found: "
      .. table.concat(ev.rangeBest, " + ") .. ")"
  end
  steps[#steps + 1] = { value = ev.position, text = string.format(
    "The best %s would close %s points and the weakest %s%s; this one closes %s, so %d/100 between them.",
    who, P(ev.best or 0), P(ev.worst or 0), against, P(ev.gain or 0), ev.position or 0) }
  -- 2. Stakes: only when the slot doesn't carry the full scale.
  if (ev.stakes or 1) < 1 then
    local full = (H.FIT_STAKES_FULL or 6) * math.max(1, n)
    local mid = H.FIT_STAKES_MID or 70
    steps[#steps + 1] = { value = ev.fitScore, text = string.format(
      "Little is at stake: the best and the weakest are %s points apart, and the full 0-100 scale takes %s. So the rating is pulled toward %d: %d%% of %d + %d%% of %d = %d.%s",
      P(ev.spread or 0), P(full), mid, math.floor(ev.stakes * 100 + 0.5), ev.position or 0,
      100 - math.floor(ev.stakes * 100 + 0.5), mid, ev.fitScore,
      ev.flat and " No real difference between picks: decide on experience." or "") }
  end
  if ev.experience and not ev.roleConflict then
    local w = ev.experience.weight
    local pw = math.floor(w * 100 + 0.5)
    steps[#steps + 1] = { value = ev.blended, text = string.format(
      "Experience counts %d%%%s: %d%% of utility %d + %d%% of experience %d = %d.",
      pw, ctx and ctx.keyLevel and (" at +" .. ctx.keyLevel) or "", 100 - pw, ev.fitScore, pw, ev.experience.points, ev.blended) }
  end
  local past = ev.past
  if past and not ev.roleConflict then
    local lvl = ns.FillGroup and ns.FillGroup.LEVEL_LABEL[past.level] or past.level
    local text = "Past keys with you (" .. table.concat(past.parts, "; ") .. "): "
    if past.w == 0 then
      text = text .. "at " .. tostring(lvl) .. " past keys only break ties, so no points."
    else
      local bits = {}
      if past.timed > 0 then bits[#bits + 1] = "+" .. past.w .. " per player you've timed with" end
      if past.failed > 0 then bits[#bits + 1] = "-" .. past.w .. " per player you've failed with" end
      -- Say so when the 0-100 clamp changed the result ("+5, capped at 100", not "+5 = 100" from
      -- 98; 1.5.0 review, N6).
      local capped = (ev.blended or 0) + past.points ~= ev.pastScore
      text = text .. table.concat(bits, ", ") .. " at " .. tostring(lvl)
        .. (capped and string.format(": %+d, capped at %d.", past.points, ev.pastScore)
          or string.format(": %+d = %d.", past.points, ev.pastScore))
    end
    steps[#steps + 1] = { value = past.w ~= 0 and ev.pastScore or nil, text = text }
  end
  local cc = ev.critClose
  if cc and not ev.roleConflict then
    local share = math.floor((H.FIT_CRIT_PARTIAL_SHARE or 0.5) * 100 + 0.5)
    if ev.critFloored == "full" then
      steps[#steps + 1] = { value = ev.critFloor, text = string.format(
        "Raised to %d: they close a critical gap (%s), so they rate at least as high as the best %s that doesn't fully close one.",
        ev.critFloor, CloseText(cc, true), who) }
    elseif ev.critFloored == "partial" then
      steps[#steps + 1] = { value = ev.critFloor, text = string.format(
        "Raised to %d: they only partly close a critical gap (%s). A partial close counts for %d%% of the way from the weakest pick to the best one that closes nothing.",
        ev.critFloor, CloseText(cc), share) }
    elseif cc.kind == "full" then
      steps[#steps + 1] = { text = "They close a critical gap (" .. CloseText(cc, true) .. ")" ..
        (ev.critFloor and string.format(", which keeps them at %d or more; they're already there.", ev.critFloor) or ".") }
    else
      steps[#steps + 1] = { text = "They only partly close a critical gap (" .. CloseText(cc) .. "), which counts for less than a full close" ..
        (ev.critFloor and string.format(": at least %d; they're already there.", ev.critFloor) or ".") }
    end
  end
  if ev.critLifted then
    steps[#steps + 1] = { value = ev.score, text = string.format(
      "Raised to %d: they fully close a critical gap, so no applicant who doesn't rates above them.", ev.score) }
  end
  if ev.roleConflict then
    steps[#steps + 1] = { value = ev.score, text = string.format("%s, so the score is capped at 15: %d.",
      ev.tooMany and "There isn't an open slot for each of them" or "Their role has no open slot", ev.score) }
  end
  return steps
end

---------------------------------------------------------------------------
-- Side-by-side comparison of two applications against the same party.
---------------------------------------------------------------------------
local function Avg(members, field)
  local sum, n = 0, 0
  for _, m in ipairs(members) do
    local v = tonumber(m[field])
    if v and v > 0 then sum = sum + v; n = n + 1 end
  end
  return n > 0 and (sum / n) or nil
end
Fit.Avg = Avg

---------------------------------------------------------------------------
-- The tiebreak chain (1.5.1, approved by the author October 26, 2026): between applications
-- with the same rating (and past keys, when on), the higher of each step wins, in order:
--   1. best timed level in this dungeon, 2. this dungeon's score, 3. overall M+ rating,
--   4. item level; then the longest wait, then the applicant ID (a stable order).
-- Missing per-dungeon data counts as "no run here" (0), and a missing rating or item level as 0,
-- so the order is consistent (Lua's table.sort needs one). A premade uses the average of its
-- members that have the value. Used by Fill group (the per-role cut and the group order) and by
-- every Applicants sort, so the cards and the plan agree.
---------------------------------------------------------------------------
Fit.TIE_STEPS = {
  { key = "timed", label = "best timed here", fmt = function(v) return v > 0 and ("+" .. math.floor(v + 0.5)) or "none" end },
  { key = "map", label = "score in this dungeon", fmt = function(v) return tostring(math.floor(v + 0.5)) end },
  { key = "rating", label = "M+ rating", fmt = function(v) return tostring(math.floor(v + 0.5)) end },
  { key = "ilvl", label = "item level", fmt = function(v) return tostring(math.floor(v + 0.5)) end },
}

function Fit.TieKey(ev)
  local sums = { timed = { 0, 0 }, map = { 0, 0 }, rating = { 0, 0 }, ilvl = { 0, 0 } }
  local function add(k, v) sums[k][1] = sums[k][1] + v; sums[k][2] = sums[k][2] + 1 end
  for _, m in ipairs(ev.members or {}) do
    local b = m.bestHere
    if type(b) == "table" then
      add("timed", (b.timed and tonumber(b.level)) or 0)
      add("map", tonumber(b.score) or 0)
    end
    local r, i = tonumber(m.score), tonumber(m.itemLevel)
    if r and r > 0 then add("rating", r) end
    if i and i > 0 then add("ilvl", i) end
  end
  local key = {}
  for k, s in pairs(sums) do key[k] = s[2] > 0 and (s[1] / s[2]) or 0 end
  return key
end

-- -1 when x goes first, 1 when y does, 0 on a full tie; the second return is the step that
-- decided (an index into TIE_STEPS), nil on a tie.
function Fit.TieCompare(x, y)
  local a, b = Fit.TieKey(x), Fit.TieKey(y)
  for i, st in ipairs(Fit.TIE_STEPS) do
    local va, vb = a[st.key] or 0, b[st.key] or 0
    if math.abs(va - vb) > 1e-9 then return va > vb and -1 or 1, i end
  end
  return 0, nil
end

local function Wait(ev) return tonumber(ev.members and ev.members[1] and ev.members[1].firstSeen) or math.huge end
-- The full tail after the step a sort cares about: the chain, the longest wait, the ID.
function Fit.TieBefore(x, y)
  local c = Fit.TieCompare(x, y)
  if c ~= 0 then return c < 0 end
  local wx, wy = Wait(x), Wait(y)
  if wx ~= wy then return wx < wy end
  return tostring(x.applicantID) < tostring(y.applicantID)
end

-- Returns { stats = { {label, a, b, better = "a"|"b"|nil} }, onlyA, onlyB, both (utility lines),
--           fixA, fixB, fixBoth (dungeon fixes), verdict, winner = "a"|"b"|nil }
function Fit:Compare(ctx, a, b)
  Init()
  local out = { stats = {}, onlyA = {}, onlyB = {}, both = {}, fixA = {}, fixB = {}, fixBoth = {} }
  local function stat(label, va, vb, fmt, higherBetter)
    local better
    if va and vb and va ~= vb then better = ((va > vb) == (higherBetter ~= false)) and "a" or "b" end
    out.stats[#out.stats + 1] = { label = label, a = va and string.format(fmt, va) or "-", b = vb and string.format(fmt, vb) or "-", better = better }
  end
  stat("Fit", a.score, b.score, "%d")
  if a.experience or b.experience then
    stat("Utility", a.fitScore, b.fitScore, "%d")
    stat("Experience", a.experience and a.experience.points, b.experience and b.experience.points, "%d")
  end
  stat("M+ rating", Avg(a.members, "score"), Avg(b.members, "score"), "%d")
  stat("Item level", Avg(a.members, "itemLevel"), Avg(b.members, "itemLevel"), "%.0f")

  -- Utility: what each adds that the group lacks (or only has once, for backup-worthy caps).
  -- A dispel nothing in this dungeon asks for comes last, says so, and never decides the
  -- verdict (`list.asked` = the list holds something that counts).
  local extra = {}
  for _, key in ipairs(KEY_CAPS) do
    local before = ctx.base.caps[key] or {}
    local pa, pb = ApplicantProvides(a.after.caps[key]), ApplicantProvides(b.after.caps[key])
    local unasked, label = NotAsked(ctx, key), nil
    if #before == 0 then label = UD:CapLabel(key)
    elseif #before == 1 and BACKUP_CAPS[key] and not unasked then label = "second " .. UD:CapLabel(key) end
    if label and (pa or pb) then
      local list = (pa and pb) and out.both or (pa and out.onlyA) or out.onlyB
      if unasked then extra[#extra + 1] = { list = list, text = label .. " (nothing here asks for it)" }
      else list[#list + 1] = label; list.asked = true end
    end
  end
  for _, x in ipairs(extra) do x.list[#x.list + 1] = x.text end
  -- Dungeon requirements each one closes.
  local fa, fb = {}, {}
  for _, f in ipairs(a.dungeonFixes) do if f.id then fa[f.id] = f end end
  for _, f in ipairs(b.dungeonFixes) do if f.id then fb[f.id] = f end end
  for id, f in pairs(fa) do
    if fb[id] then out.fixBoth[#out.fixBoth + 1] = f else out.fixA[#out.fixA + 1] = f end
  end
  for id, f in pairs(fb) do if not fa[id] then out.fixB[#out.fixB + 1] = f end end
  local function byRank(x, y) if x.rank ~= y.rank then return x.rank < y.rank end return x.text < y.text end
  table.sort(out.fixA, byRank); table.sort(out.fixB, byRank); table.sort(out.fixBoth, byRank)

  -- Verdict.
  local function reason(only, fixes)
    if fixes[1] then return fixes[1].text end
    if only.asked then return "brings " .. only[1] end
    return nil
  end
  if a.roleConflict and b.roleConflict then
    out.verdict = "neither fits an open slot"
  elseif a.roleConflict ~= b.roleConflict then
    out.winner = a.roleConflict and "b" or "a"
    out.verdict = "only one of them fits an open slot"
  elseif math.abs(a.score - b.score) >= (DD.HEURISTICS.COMPARE_CLOSE or 10) then
    out.winner = a.score > b.score and "a" or "b"
    local r = out.winner == "a" and reason(out.onlyA, out.fixA) or reason(out.onlyB, out.fixB)
    out.verdict = string.format("better fit, %d vs %d%s", math.max(a.score, b.score), math.min(a.score, b.score),
      r and (". " .. r) or "")
  else
    local ra, rb = Avg(a.members, "score"), Avg(b.members, "score")
    if ra and rb and math.abs(ra - rb) >= 100 then
      out.winner = ra > rb and "a" or "b"
      out.verdict = string.format("similar fit; higher M+ rating (%d vs %d)", math.max(ra, rb), math.min(ra, rb))
    else
      out.verdict = "close call: similar fit and rating - pick on what you know of the players"
    end
  end
  return out
end

-- Evaluate every application; sorted best first (role conflicts last, then M+ score).
function Fit:EvaluateAll(ctx, groups)
  local out = {}
  for _, g in ipairs(groups or {}) do out[#out + 1] = self:Evaluate(ctx, g) end
  return self:Rank(out)
end

-- The cheap cross-applicant step over evaluations (fresh or cached): the critical-gap lift,
-- then the sort. Safe to run again on the same evaluations: each starts from its baseScore.
function Fit:Rank(out)
  for _, ev in ipairs(out) do
    ev.score, ev.critLifted, ev.liftedTo = ev.baseScore or ev.score, nil, nil
    ev.rating = self:RatingFor(ev.score, ev.roleConflict)
  end
  -- Critical-gap rule across the actual applicants (covers premades, class-only applicants
  -- and experience): nobody who FULLY closes a critical gap rates below somebody who doesn't
  -- (partial closers included). Partial closers keep their own floor and are never lifted.
  local topOther = nil
  for _, ev in ipairs(out) do
    if not ev.roleConflict and not ev.closesCriticalFull and (not topOther or ev.score > topOther) then topOther = ev.score end
  end
  if topOther then
    for _, ev in ipairs(out) do
      if not ev.roleConflict and ev.closesCriticalFull and ev.score < topOther then
        ev.score, ev.critLifted = topOther, true
        ev.rating = self:RatingFor(ev.score)
      end
    end
  end
  local function Past(ev) return ev.past and ev.past.rank or 0 end
  table.sort(out, function(x, y)
    if x.roleConflict ~= y.roleConflict then return not x.roleConflict end
    if x.score ~= y.score then return x.score > y.score end
    if Past(x) ~= Past(y) then return Past(x) > Past(y) end   -- only with past keys in ratings on
    -- The tiebreak chain (1.5.1): best timed here, this dungeon's score, M+ rating, item level,
    -- then the longest wait. Experience points left the sort: they come from the same best run.
    return Fit.TieBefore(x, y)
  end)
  return out
end

-- Convenience for the UI: current party + applicants -> ctx, evals.
-- Two cache levels, so one application arriving or leaving costs about one evaluation:
--   * the context (party, dungeon, key level, affixes, settings), rebuilt only when one changes;
--   * each application's evaluation, keyed on that application's own signature (everything
--     Evaluate reads from it), kept while the context stays the same.
-- The cheap cross-applicant step (critical-gap lift, sort) runs on every change. The whole
-- answer is also kept on a signature that adds what the UI shows straight from the applicant
-- rows (status, rating, item level, wait time), so the Composition tab, the Applicants tab and
-- the Group Finder panel share one computation per change and an invite made through
-- Blizzard's own button still updates the Invite buttons here.
local cache = { evals = {} }
local function ClearCache() cache.sig, cache.list, cache.ctxSig, cache.ctx, cache.evals = nil, nil, nil, nil, {} end
Fit.ClearCache = ClearCache

-- Every setting an evaluation reads is in here (Analysis:SettingsSig, Fit.PastSig), so a setting
-- that changes nothing keeps the ratings instead of working them all out again.
local function ContextSig(dungeonKey, level, levelSource, comp, settings)
  local parts = { tostring(dungeonKey), tostring(level), tostring(levelSource),
    ns.Affixes and ns.Affixes:Signature() or "", A:SettingsSig(settings), Fit.PastSig(settings) }
  for _, m in ipairs(comp) do
    -- The label shows up in the notes ("Second Battle rez, backing up Hal").
    parts[#parts + 1] = tostring(m.specID or m.classFile) .. ":" .. tostring(m.role) .. ":" .. tostring(m.label) .. (m.reserved and ":R" .. tostring(m.full) or "")
  end
  return table.concat(parts, ";")
end

-- What Evaluate reads from one application.
local function AppSig(g)
  local parts = { tostring(g.applicantID) }
  for _, a in ipairs(g.members) do
    parts[#parts + 1] = tostring(a.full or a.name) .. ":" .. tostring(a.specID or a.classFile) .. ":" .. tostring(a.role) .. ":" ..
      (a.bestHere and (tostring(a.bestHere.level) .. (a.bestHere.timed and "T" or "")) or "")
  end
  return table.concat(parts, ",")
end

-- What the UI reads straight from the applicant rows (not part of the evaluation).
local function RowSig(g)
  local parts = {}
  for _, a in ipairs(g.members) do
    parts[#parts + 1] = tostring(a.status) .. ":" .. tostring(a.score) .. ":" .. tostring(a.itemLevel) .. ":" ..
      tostring(a.level) .. ":" .. tostring(a.firstSeen) .. ":" .. tostring(a.isLeaver)
  end
  return table.concat(parts, ",")
end

function Fit:ForLiveGroup()
  Init()
  local T = ns.Tracker
  local settings = ns.db.settings
  local dungeonKey = ns:GetEffectiveDungeon(true)
  local level, levelSource = self:GetKeyLevel(dungeonKey)
  -- The party plus reserved slots (1.5.0): applicants are rated for the slots still open.
  local comp, groups = (ns.Players and ns.Players:LiveComp() or T:GetComp()), T:GetApplicantGroups()
  local ctxSig = ContextSig(dungeonKey, level, levelSource, comp, settings)
  local appSigs, full = {}, { ctxSig }
  for i, g in ipairs(groups) do
    appSigs[i] = AppSig(g)
    full[#full + 1] = appSigs[i] .. "/" .. RowSig(g)
  end
  local sig = table.concat(full, "|")
  if cache.sig == sig then return cache.ctx, cache.list end
  if cache.ctxSig ~= ctxSig then
    cache.ctx = self:BuildContext(comp, dungeonKey, settings, level)
    cache.ctx.keyLevelSource = levelSource
    cache.ctxSig, cache.evals = ctxSig, {}
  end
  local ctx, kept, list = cache.ctx, {}, {}
  for i, g in ipairs(groups) do
    local ev = cache.evals[appSigs[i]] or self:Evaluate(ctx, g)
    ev.members = g.members   -- the live rows: status, rating, item level, wait time
    kept[appSigs[i]] = ev
    list[#list + 1] = ev
  end
  cache.evals = kept         -- applications that left drop out
  self:Rank(list)
  cache.sig, cache.list = sig, list
  return ctx, list
end
