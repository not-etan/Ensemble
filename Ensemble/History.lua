-- Ensemble / History.lua
-- Run history: every Mythic+ key you start is recorded locally (dungeon, level, affixes,
-- the group's specs and the gaps it had) and finished as timed, over time or abandoned.
-- Insights compare how often you time keys with and without each gap.
--
-- In-client APIs (all pcall-guarded; long-standing retail, confirmed by /ens verify):
--   C_ChallengeMode.GetActiveChallengeMapID(), C_ChallengeMode.GetActiveKeystoneInfo()
--     -> level, affixIDs, wasCharged
--   C_ChallengeMode.GetChallengeCompletionInfo() -> { mapChallengeModeID, level, time (ms),
--     onTime, keystoneUpgradeLevels, practiceRun, ... }  (older: GetCompletionInfo() returns)
--   C_ChallengeMode.GetDeathCount() -> deaths, timeLost
--   C_ChallengeMode.GetMapUIInfo(mapID) -> name, id, timeLimit (s), texture
-- Boss splits (1.5.0), every read through issecretvalue and left out when hidden:
--   C_ScenarioInfo.GetCriteriaInfo(i) -> { criteriaType, assetID, completed, description }; a
--     boss is criteriaType 165 with assetID = the DungeonEncounterID (what Blizzard's objective
--     tracker shows; the same reads WarpDeplete uses in Midnight). Count from
--     C_Scenario.GetStepInfo()'s third return, else C_ScenarioInfo.GetScenarioStepInfo().numCriteria.
--   GetWorldElapsedTime(1) -> _, elapsed seconds on the key's timer.
--   ENCOUNTER_END (encounterID, name, difficulty, size, success) is the second path; a failed
--     pull (success 0) is a wipe, with the bosses' remaining health from its sixth argument
--     (encounterUnitStatus, 12.0.7+) (1.5.1).
-- Stepping out of a key (1.7.2), see "The key you're in, and stepping out of it" below:
--   CHALLENGE_MODE_DEATH_COUNT_UPDATED; INSTANCE_ABANDON_VOTE_FINISHED(votePassed) (11.2.0+);
--   GROUP_LEFT.
local _, ns = ...

local H = {}
ns.History = H

H.MAX_RUNS = 500
H.MIN_SAMPLE = 3          -- runs needed on each side before a gap gets an insight row
H.MAX_GAPS_STORED = 8

local function Now() return (time and time()) or 0 end

-- m:ss for a number of seconds (whole seconds).
function H.Clock(sec)
  sec = math.floor((sec or 0) + 0.5)
  local neg = sec < 0
  sec = math.abs(sec)
  return (neg and "-" or "") .. string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

local function Enabled() return ns.db and ns.db.settings.history ~= false end

-- Group snapshot from the live tracker: { specID|0, classFile, role, name }.
function H:Snapshot()
  local run = ns.db and ns.db.activeRun
  if not run or not ns.Tracker.enabled then return end
  local comp = ns.Tracker:GetComp()
  if #comp == 0 then return end
  local known = 0
  for _, m in ipairs(comp) do if m.specID then known = known + 1 end end
  local prevKnown = 0
  for _, m in ipairs(run.comp or {}) do if m.specID and m.specID ~= 0 then prevKnown = prevKnown + 1 end end
  -- A different set of players always replaces the saved one (1.6.5, B3: the previous group's
  -- roster could stay because it had more specs read). "Different" = someone in the group now
  -- matches nobody saved: by full name when both have one, else by class (inside a key the
  -- game may hide names, and a hidden name must not look like a new player).
  local differs = false
  if run.comp and #run.comp > 0 then
    local used = {}
    local function match(m)
      if m.full then
        for i, p in ipairs(run.comp) do
          if not used[i] and p.full == m.full then used[i] = true; return true end
        end
      end
      for i, p in ipairs(run.comp) do
        if not used[i] and (not m.full or not p.full) and p.classFile == m.classFile then used[i] = true; return true end
      end
      return false
    end
    for _, m in ipairs(comp) do if not match(m) then differs = true end end
  end
  if not run.comp or differs or #comp > #run.comp or known >= prevKnown then
    if differs then run.comp = {} end   -- no names carried over from other players
    local out = {}
    for i, m in ipairs(comp) do
      -- full = "Name-Realm" (1.5.0, for past keys together; only runs saved with it count).
      -- Inside a key the game may hide names: keep the one an earlier snapshot read for the same
      -- player (same short name, else the same spot with the same class).
      local full = m.full
      if not full then
        for _, p in ipairs(run.comp or {}) do
          if p.full and m.label and m.label ~= "?" and p.name == m.label then full = p.full end
        end
        local p = (run.comp or {})[i]
        if not full and p and p.full and p.classFile == m.classFile then full = p.full end
      end
      out[#out + 1] = { specID = m.specID or 0, classFile = m.classFile, role = m.role, name = m.label,
        full = full, me = m.isPlayer or nil }
    end
    run.comp = out
  end
end

---------------------------------------------------------------------------
-- Boss splits (1.5.0, F1): when each boss died on the key's timer and how many deaths the
-- group had by then. The scenario criteria come first (a /reload mid-key still sees every
-- boss already down); ENCOUNTER_END is the second path. A hidden value is left out.
---------------------------------------------------------------------------
H.BOSS_CRITERIA_TYPE = 165
H.MAX_CRITERIA = 20
H.secretReads = 0

local function Plain(v)
  if v == nil or not issecretvalue then return v end
  local ok, secret = pcall(issecretvalue, v)
  if ok and not secret then return v end
  H.secretReads = H.secretReads + 1
  return nil
end
H.Plain = Plain

-- The game's active key: its challenge map, then its level and affix IDs. Each nil when hidden.
local function ActiveMap()
  if not (C_ChallengeMode and C_ChallengeMode.GetActiveChallengeMapID) then return nil end
  local ok, id = pcall(C_ChallengeMode.GetActiveChallengeMapID)
  id = ok and Plain(id) or nil
  return type(id) == "number" and id > 0 and id or nil
end

local function ActiveKeystone()
  if not (C_ChallengeMode and C_ChallengeMode.GetActiveKeystoneInfo) then return nil, nil end
  local ok, level, affixes = pcall(C_ChallengeMode.GetActiveKeystoneInfo)
  if not ok then return nil, nil end
  level, affixes = Plain(level), Plain(affixes)
  return type(level) == "number" and level > 0 and level or nil, type(affixes) == "table" and affixes or nil
end

-- Seconds on the key's timer, or nil.
function H:KeyElapsed()
  local fn = rawget(_G, "GetWorldElapsedTime")
  if type(fn) ~= "function" then return nil end
  local ok, _, elapsed = pcall(fn, 1)
  elapsed = ok and Plain(elapsed) or nil
  return type(elapsed) == "number" and elapsed or nil
end

function H:DeathCount()
  local cm = rawget(_G, "C_ChallengeMode")
  if not (type(cm) == "table" and cm.GetDeathCount) then return nil end
  local ok, deaths = pcall(cm.GetDeathCount)
  deaths = ok and Plain(deaths) or nil
  return type(deaths) == "number" and deaths or nil
end

local function NumCriteria()
  local CS = rawget(_G, "C_Scenario")
  if type(CS) == "table" and CS.GetStepInfo then
    local ok, _, _, n = pcall(CS.GetStepInfo)
    n = ok and Plain(n) or nil
    if type(n) == "number" then return n end
  end
  local SI = rawget(_G, "C_ScenarioInfo")
  if type(SI) == "table" and SI.GetScenarioStepInfo then
    local ok, t = pcall(SI.GetScenarioStepInfo)
    local n = ok and type(t) == "table" and Plain(t.numCriteria) or nil
    if type(n) == "number" then return n end
  end
  return nil
end

-- The key's boss objectives: list of { enc, completed, name }, plus how many criteria were read.
-- nil, reason when the game can't be asked ("api") or nothing came back ("empty").
function H:BossCriteria()
  local SI = rawget(_G, "C_ScenarioInfo")
  if not (type(SI) == "table" and SI.GetCriteriaInfo) then return nil, "api" end
  local num = NumCriteria() or H.MAX_CRITERIA
  local out, read = {}, 0
  for i = 1, math.min(num, H.MAX_CRITERIA) do
    local ok, c = pcall(SI.GetCriteriaInfo, i)
    if not ok or type(c) ~= "table" then break end
    read = read + 1
    if Plain(c.criteriaType) == H.BOSS_CRITERIA_TYPE then
      local enc = Plain(c.assetID)
      local done = Plain(c.completed)
      local name = Plain(c.description)
      if type(enc) == "number" then
        out[#out + 1] = { enc = enc, completed = done == true, name = type(name) == "string" and name or nil }
      end
    end
  end
  if read == 0 then return nil, "empty" end
  return out, read
end

local function HasSplit(run, enc)
  for _, sp in ipairs(run.splits or {}) do if sp.enc == enc then return true end end
  return false
end

local function AddSplit(run, enc, via, name, approx)
  if type(enc) ~= "number" or HasSplit(run, enc) then return false end
  run.splits = run.splits or {}
  local boss = run.key and ns.BossCards and ns.BossCards.IndexForEncounter
    and ns.BossCards:IndexForEncounter(run.key, enc, name) or nil
  run.seq = (run.seq or 0) + 1
  run.splits[#run.splits + 1] = { enc = enc, boss = boss, t = H:KeyElapsed(), deaths = H:DeathCount(), via = via,
    approx = approx or nil, n = run.seq }
  -- By kill time when every split has one; otherwise in the order they were seen. The order is
  -- always total (seen-order breaks ties), so splits never reorder and deaths per stretch never
  -- go negative when the timer is hidden or missing (1.5.0 review, R4).
  local allTimed = true
  for _, sp in ipairs(run.splits) do if sp.t == nil then allTimed = false end end
  table.sort(run.splits, function(a, b)
    if allTimed and a.t ~= b.t then return a.t < b.t end
    return (a.n or 0) < (b.n or 0)
  end)
  return true
end

-- Record every boss the criteria say is down. approx: kills seen only now (after a /reload or
-- a loading screen), so their time is when we looked, not when the boss died.
-- list: the objectives already read for this event (false when they couldn't be), else read here.
function H:CheckSplits(approx, list)
  local run = ns.db and ns.db.activeRun
  if not run then return end
  if list == nil then list = self:BossCriteria() end
  local added = false
  for _, c in ipairs(list or {}) do
    if c.completed and AddSplit(run, c.enc, "criteria", c.name, approx) then added = true end
  end
  return added
end

function H:OnEncounterEnd(encounterID, name, success, status)
  local run = ns.db and ns.db.activeRun
  if not run then return end
  if success == 1 or success == true then
    AddSplit(run, encounterID, "encounter", type(name) == "string" and name or nil)
  elseif success == 0 or success == false then
    self:AddWipe(run, encounterID, name, status)
  end
end

-- Wipes per boss (1.5.1, F1 extra): each failed pull of a boss and the lowest health it reached,
-- from ENCOUNTER_END's sixth argument (12.0.7+: a list of { creatureID, creatureName,
-- remainingHealthPercent } for every boss unit engaged; Blizzard's 12.1.5 API docs). An
-- encounter with several bosses counts its highest remaining health (all of them must die).
-- Every value through issecretvalue; a hidden or missing health still counts the wipe.
-- Unconfirmed in game: whether the percent is 0-100 (the field's name) or 0-1; /ens verify shows
-- the last raw value so the first wipe settles it. Read as 0-100.
function H:AddWipe(run, enc, name, status)
  if type(enc) ~= "number" then return false end
  run.wipes = run.wipes or {}
  local w
  for _, x in ipairs(run.wipes) do if x.enc == enc then w = x end end
  if not w then
    w = { enc = enc, n = 0, boss = run.key and ns.BossCards and ns.BossCards.IndexForEncounter
      and ns.BossCards:IndexForEncounter(run.key, enc, type(name) == "string" and name or nil) or nil }
    run.wipes[#run.wipes + 1] = w
  end
  w.n = w.n + 1
  local hp
  status = Plain(status)
  if type(status) == "table" then
    for _, u in ipairs(status) do
      local v = type(u) == "table" and Plain(u.remainingHealthPercent) or nil
      if type(v) == "number" and v >= 0 then hp = math.max(hp or 0, v) end
    end
  end
  self.lastWipe = { raw = hp, units = type(status) == "table" and #status or nil, status = status ~= nil }
  if hp then w.best = math.min(w.best or 100, math.floor(hp + 0.5)) end
  return true
end

-- " - wiped 2x, best 12%" for a boss, or nil.
function H:WipeText(run, enc)
  for _, w in ipairs(run and run.wipes or {}) do
    if w.enc == enc and (w.n or 0) > 0 then
      return "wiped " .. w.n .. "x" .. (w.best and (", best " .. w.best .. "%") or "")
    end
  end
  return nil
end

-- A boss's name from our cards, else "Boss N".
function H:BossName(run, sp)
  local bosses = run.key and ns.BossCards and ns.BossCards:Bosses(run.key) or {}
  local b = sp.boss and bosses[sp.boss]
  return b and b.name or ("Boss " .. tostring(sp.boss or "?"))
end

-- Was the key started this season? A dungeon that comes back in a later season has other levels,
-- timers and mechanics, so its older keys are only compared with each other.
local function ThisSeason(run) return (tonumber(run.started) or 0) >= ns.Dungeons.SEASON_START end

-- The two fastest timed runs with splits per dungeon and key level, in one pass (History draws
-- many runs), this season's apart from the older ones: index[this season][dk][level] =
-- { fastest, second }.
function H:BestIndex(runs)
  local idx = { [true] = {}, [false] = {} }
  for _, r in ipairs(runs or ns.db.history or {}) do
    if r.result == "timed" and r.time and r.splits and #r.splits > 0 and r.key then
      local season = idx[ThisSeason(r)]
      local byLevel = season[r.key] or {}
      season[r.key] = byLevel
      local lvl = tonumber(r.level) or 0
      local e = byLevel[lvl] or {}
      byLevel[lvl] = e
      if not e[1] or r.time < e[1].time then e[2] = e[1]; e[1] = r
      elseif not e[2] or r.time < e[2].time then e[2] = r end
    end
  end
  return idx
end

-- The run to compare `run` with: your fastest timed run of this dungeon with splits at the
-- key's own level, else at the nearest level (the higher one on a tie), never `run` itself
-- (1.5.0 review, N5: a +15 against a +8 mostly measured the level gap), and never a run from
-- another season. Without a level on `run`, the fastest at any level. index: H:BestIndex() over
-- the whole history, optional.
function H:BestTimed(dk, run, index)
  local byLevel = (index or self:BestIndex(ns.db.history))[not run or ThisSeason(run)][dk]
  if not byLevel then return nil end
  local target = run and tonumber(run.level)
  local pick, pickLvl
  for lvl, e in pairs(byLevel) do
    local cand = (e[1] ~= run) and e[1] or e[2]
    if cand then
      if not target then
        if not pick or cand.time < pick.time then pick, pickLvl = cand, lvl end
      else
        local d, pd = math.abs(lvl - target), pickLvl and math.abs(pickLvl - target)
        if not pick or d < pd or (d == pd and lvl > pickLvl) then pick, pickLvl = cand, lvl end
      end
    end
  end
  return pick
end

-- Each split against the best timed run: { name, t, deaths (in that stretch), delta (cumulative,
-- vs the same boss in best), seg, segLoss (this stretch vs best's, only where both runs reached
-- it from the same boss) }, plus the stretch after the last boss when both runs have a time.
function H:SplitRows(run, best)
  local rows = {}
  local byEnc = {}
  if best then
    for i, sp in ipairs(best.splits or {}) do byEnc[sp.enc] = { sp = sp, prev = best.splits[i - 1] } end
  end
  local prev
  for _, sp in ipairs(run.splits or {}) do
    local row = { name = self:BossName(run, sp), t = sp.t, approx = sp.approx, enc = sp.enc }
    if sp.deaths and (not prev or prev.deaths) then row.deaths = sp.deaths - (prev and prev.deaths or 0) end
    local b = byEnc[sp.enc]
    if b and sp.t and b.sp.t then
      row.delta = sp.t - b.sp.t
      local samePrev = (prev == nil and b.prev == nil) or (prev and b.prev and prev.enc == b.prev.enc)
      if samePrev and (not prev or (prev.t and b.prev.t)) and not sp.approx and not (prev and prev.approx) then
        row.segLoss = (sp.t - (prev and prev.t or 0)) - (b.sp.t - (b.prev and b.prev.t or 0))
      end
    end
    rows[#rows + 1] = row
    prev = sp
  end
  local last = run.splits and run.splits[#run.splits]
  local bLast = best and best.splits and best.splits[#best.splits]
  if last and last.t and run.time and run.time >= last.t and not last.approx then
    local row = { name = "after the last boss", t = run.time, final = true }
    if last.deaths and run.deaths then row.deaths = run.deaths - last.deaths end
    if best and bLast and bLast.enc == last.enc and bLast.t and best.time then
      row.delta = run.time - best.time
      row.segLoss = (run.time - last.t) - (best.time - bLast.t)
    end
    rows[#rows + 1] = row
  end
  return rows
end

-- Where an over-time key lost the most time against your best timed run, or nil.
function H:WorstStretch(run, index)
  if not (run.splits and #run.splits > 0) then return nil end
  local best = self:BestTimed(run.key, run, index)
  if not best then return nil end
  local rows = self:SplitRows(run, best)
  local worst, prevName
  for _, row in ipairs(rows) do
    if row.segLoss and row.segLoss > 0 and (not worst or row.segLoss > worst.segLoss) then
      worst = row
      worst.from = prevName
    end
    prevName = row.final and prevName or row.name
  end
  if worst then worst.best = best end
  return worst
end

-- That stretch in words: "the most time went between A and B (+4:00 vs your best timed +12, 4
-- deaths there)".
function H:StretchText(w)
  local where = w.final and ("after " .. (w.from or "the last boss"))
    or (w.from and ("between " .. w.from .. " and " .. w.name) or ("up to " .. w.name))
  return "the most time went " .. where .. " (+" .. H.Clock(w.segLoss) .. " vs your best timed +" .. tostring(w.best.level or "?")
    .. ((w.deaths and w.deaths > 0) and (", " .. w.deaths .. " death" .. (w.deaths == 1 and "" or "s") .. " there") or "") .. ")"
end

-- Gaps the group had for this key, judged by the addon's current rules at record time.
local function Gaps(run)
  local members = {}
  for _, m in ipairs(run.comp or {}) do
    members[#members + 1] = { specID = (m.specID ~= 0) and m.specID or nil, classFile = m.classFile, role = m.role, label = m.name }
  end
  if #members == 0 then return {} end
  local ids = (run.affixes and #run.affixes > 0) and run.affixes or nil
  local r = ns.Analysis:Analyze(members, run.key, ns.db.settings, { keyLevel = run.level, affixIDs = ids })
  local out = {}
  for _, e in ipairs(ns.Analysis:StillNeeded(r)) do
    if #out >= H.MAX_GAPS_STORED then break end
    local src = e.sources and e.sources[1] and e.sources[1].source
    out[#out + 1] = { title = e.title, status = e.status, key = e.keys[1], severity = e.severity,
      source = src and ((src:match("^([^,(]+)") or src):gsub("%s+$", "")) or nil }
  end
  return out
end

---------------------------------------------------------------------------
-- The key you're in, and stepping out of it (1.7.2)
---------------------------------------------------------------------------
-- db.activeRun is the key you're in: splits, wipes, deaths and the roster are only ever read into
-- it. db.awayRuns[GUID] is a key that character stepped out of (released and ran back, hearthed,
-- logged off) and can go back to. One per character, so another character's keys never touch it.
--   Back in the same key: the same record goes on.
--   It's saved as abandoned when the character starts another key, leaves the group or finds the
--   dungeon reset, when the group votes to abandon, or AWAY_MAX after stepping out.
-- What the game reports while you're outside isn't documented (the active key may stay set or not,
-- CHALLENGE_MODE_START may fire again when you're back, CHALLENGE_MODE_RESET may fire when you
-- leave), so:
--   "Are you in the key" comes from the instance you're standing in, not from the active key.
--   "Is it the same key" comes from the dungeon, the level and the key's timer (H:SameKey).
--   CHALLENGE_MODE_RESET isn't used: a run waiting too long is harmless, one closed early is lost.
H.AWAY_MAX = 3600            -- seconds
H.CLOCK_SLACK = 120          -- seconds the key's timer may trail the time since the run was recorded
H.START_CHECK = 20           -- a new key's timer runs after a 10-second countdown: compare it after that
H.LOOKS, H.LOOK_GAP = 4, 5   -- the key's state can arrive late after a loading screen

local function Me() return UnitGUID and Plain(UnitGUID("player")) or "?" end

-- The key this character stepped out of, or nil; and when it stops waiting.
function H:Away() return ns.db and ns.db.awayRuns and ns.db.awayRuns[Me()] or nil end
function H:AwayUntil(run) return (run.left or 0) + H.AWAY_MAX end

-- This character's key that hasn't ended, in it or outside.
local function OnRecord() return ns.db.activeRun or H:Away() end

-- Deaths only go up within a key; once it's over the game may answer 0.
local function ReadDeaths(run)
  local n = H:DeathCount()
  if n and n >= (run.deaths or 0) then run.deaths = n end
end

-- Is the key the game is running the one on record? A key that started later has a timer that is
-- too low for it. true, false, or nil when that can't be told (no active key, or its timer isn't
-- readable or hasn't started).
function H:SameKey(run)
  local mapID = ActiveMap()
  if not mapID then return nil end
  if run.mapID and run.mapID ~= mapID then return false end
  local level = ActiveKeystone()
  if level and type(run.level) == "number" and level ~= run.level then return false end
  local t = self:KeyElapsed()
  if not t or t <= 0 or type(run.started) ~= "number" then return nil end
  return t + H.CLOCK_SLACK >= Now() - run.started
end

-- eventMap: the challenge map that came with the start event, for when the game doesn't show its
-- active key yet.
local function Begin(at, eventMap)
  local mapID = ActiveMap() or (type(eventMap) == "number" and eventMap > 0 and eventMap) or nil
  local key = mapID and ns.Dungeons:KeyForChallengeMap(mapID)
  local level, affixes = ActiveKeystone()
  ns.db.activeRun = {
    mapID = mapID, key = key, level = level, affixes = affixes or {},
    started = at or Now(), comp = {}, splits = {}, who = Me(),
  }
  if ns.Activity then ns.Activity:Log("key", "started: " .. tostring(key or mapID) .. (level and (" +" .. level) or "")) end
  ns.Tracker:Acquire("history")
  H:Snapshot()
  -- Specs come in through inspect over the first seconds of the countdown.
  C_Timer.After(5, function() H:Snapshot() end)
  C_Timer.After(15, function() H:Snapshot() end)
end

-- Save a run as ended. Nothing about the group or the key is read here: a run closed after the
-- fact keeps what it had.
local function Record(run, result, info)
  if ns.db.activeRun == run then
    ns.db.activeRun = nil
    ns.Tracker:Release("history")
  end
  for who, r in pairs(ns.db.awayRuns or {}) do if r == run then ns.db.awayRuns[who] = nil end end
  if ns.Activity then ns.Activity:Log("key", "ended: " .. tostring(result) .. ((info and info.practiceRun) and " (practice)" or "")) end
  if info and info.practiceRun then return end
  if run.splits and #run.splits == 0 then run.splits = nil end
  if run.wipes and #run.wipes == 0 then run.wipes = nil end
  run.result = result
  run.ended = result == "abandoned" and run.left or Now()
  run.left, run.restart, run.who = nil, nil, nil
  if info then
    run.level = info.level or run.level
    run.time = info.time and math.floor(info.time / 1000 + 0.5) or nil
    run.upgrade = info.keystoneUpgradeLevels
    if info.mapID and not run.key then run.mapID = info.mapID; run.key = ns.Dungeons:KeyForChallengeMap(info.mapID) end
  end
  if run.mapID and C_ChallengeMode.GetMapUIInfo then
    local ok, _, _, limit = pcall(C_ChallengeMode.GetMapUIInfo, run.mapID)
    if ok and type(limit) == "number" then run.timeLimit = limit end
  end
  local okG, gaps = pcall(Gaps, run)
  run.gaps = okG and gaps or {}
  -- Newest first, by when the key started: one closed after the fact goes below the keys (another
  -- character's) that started after it.
  local list = ns.db.history or {}
  ns.db.history = list
  local at = 1
  while list[at] and (tonumber(list[at].started) or 0) > (tonumber(run.started) or 0) do at = at + 1 end
  table.insert(list, at, run)
  while #list > H.MAX_RUNS do table.remove(list) end
  ns:Fire("HISTORY_CHANGED")
end

function H:OnStart(eventMap)
  local run = OnRecord()
  local map = ActiveMap() or eventMap
  if run and map and (not run.mapID or run.mapID == map) and self:SameKey(run) ~= false then
    -- The dungeon and level of the key on record: a second key there, or the game announcing the
    -- one you came back to. Its timer tells once it's running.
    run.restart = Now()
    if ns.Activity then ns.Activity:Log("key", "start announced for the key on record: checking its timer") end
    C_Timer.After(H.START_CHECK, function() H:OnEnteringWorld() end)
    return
  end
  if run then Record(run, "abandoned") end
  if Enabled() then Begin(nil, eventMap) end
end

-- The key on record is over: completed, or the group voted to abandon it.
function H:Finish(result, info)
  local run = ns.db and ns.db.activeRun
  if run then
    self:Snapshot()
    -- The last boss's objective can complete in the same moment as the key.
    if result ~= "abandoned" then pcall(self.CheckSplits, self) end
    ReadDeaths(run)
  else
    run = self:Away()
  end
  if run then Record(run, result, info) end
end

-- Look again when a key's time to come back is up.
local function Wait(run)
  C_Timer.After(math.max(H:AwayUntil(run) - Now(), 0) + 1, function() H:OnEnteringWorld() end)
end

-- activeRun isn't the key you're in anymore (you left the dungeon, or it's another character's).
function H:StepOut()
  local run = ns.db.activeRun
  run.left = Now()
  ns.db.awayRuns = ns.db.awayRuns or {}
  ns.db.awayRuns[run.who or Me()] = run
  ns.db.activeRun = nil
  Wait(run)
  ns.Tracker:Release("history")
  if ns.Activity then ns.Activity:Log("key", "stepped out, not finished (the game " .. (ActiveMap() and "still shows" or "doesn't show") .. " an active key)") end
  ns:Fire("HISTORY_CHANGED")
end

-- You're in the key on record: after a /reload or a loading screen, or back from outside.
function H:Resume(run)
  local back = run ~= ns.db.activeRun
  if back then ns.db.activeRun, ns.db.awayRuns[Me()] = run, nil end
  run.left, run.restart = nil, nil
  ns.Tracker:Acquire("history")
  ReadDeaths(run)
  -- Bosses that died while you were away or loading: their time is now, not the kill. The boss
  -- window starts over when a key's start is announced, so it hears about them too.
  local BC = ns.BossCards
  local okL, list = pcall(self.BossCriteria, self)
  list = (okL and list) or false
  pcall(self.CheckSplits, self, true, list)
  if BC and BC.SyncObjectives then pcall(BC.SyncObjectives, BC, list) end
  if back then
    if ns.Activity then ns.Activity:Log("key", "back in the key: the same run goes on") end
    ns:Fire("HISTORY_CHANGED")
  end
end

local function CompletionInfo()
  if C_ChallengeMode.GetChallengeCompletionInfo then
    local ok, t = pcall(C_ChallengeMode.GetChallengeCompletionInfo)
    if ok and type(t) == "table" then
      return { mapID = t.mapChallengeModeID, level = t.level, time = t.time, onTime = t.onTime,
               keystoneUpgradeLevels = t.keystoneUpgradeLevels, practiceRun = t.practiceRun }
    end
  end
  if C_ChallengeMode.GetCompletionInfo then
    local ok, mapID, level, t, onTime, upgrade, practice = pcall(C_ChallengeMode.GetCompletionInfo)
    if ok then
      return { mapID = mapID, level = level, time = t, onTime = onTime, keystoneUpgradeLevels = upgrade, practiceRun = practice }
    end
  end
  return nil
end

function H:OnCompleted()
  if not ns.db then return end
  local info = CompletionInfo()
  if not ns.db.activeRun then
    -- Your group finished it while you were outside (if the game tells you at all).
    local run = self:Away()
    if not (run and info and info.mapID == run.mapID and (not info.level or not run.level or info.level == run.level)) then return end
  end
  self:Finish((info and info.onTime) and "timed" or "overtime", info)
end

-- Where you are, for the key on record:
--   "key"      in a dungeon where a key is running (which one: H:SameKey)
--   "loading"  in a keystone dungeon that hasn't reported its key yet
--   "reset"    in its dungeon, but no key is running there
--   "outside"  anywhere else
local function Where(run)
  local inside, keystone, byMap, byName = ns:InstanceHere()
  if inside == false then return "outside" end
  local its = inside == nil or (byMap or byName) == run.key   -- nil: the game wouldn't say
  if ActiveMap() and (keystone or its) then return "key" end
  if keystone then return "loading" end
  return (inside and its) and "reset" or "outside"
end

-- Close the keys nobody is coming back to: away too long, or you left the group (a solo key has
-- no group to leave).
local function CloseOld()
  local alone = type(IsInGroup) == "function" and not IsInGroup()
  local over = {}
  for who, run in pairs(ns.db.awayRuns or {}) do
    if Now() >= H:AwayUntil(run) or (who == Me() and alone and #(run.comp or {}) > 1) then over[#over + 1] = run end
  end
  for _, run in ipairs(over) do Record(run, "abandoned") end
end

-- Look where you are and what that means for the key on record: after every loading screen, after
-- leaving a group, and when something needs a second look.
function H:OnEnteringWorld(attempt)
  if not ns.db then return end
  attempt = attempt or 1
  local run = OnRecord()
  local place = run and Where(run)
  local function Again(wait) C_Timer.After(wait, function() H:OnEnteringWorld(attempt + 1) end) end
  if place == "outside" then
    if run == ns.db.activeRun then self:StepOut() end
  elseif place == "key" then
    local wait = run.restart and H.START_CHECK - (Now() - run.restart) or 0
    local same = self:SameKey(run)
    if wait > 0 then Again(wait + 1)
    elseif run.restart and not same then
      -- It was a new key: record it from its start.
      local at = run.restart
      Record(run, "abandoned")
      if Enabled() then Begin(at) end
    elseif same == false then Record(run, "abandoned")   -- another key, started without us seeing it
    else self:Resume(run) end
  elseif place then
    -- Not reported yet: look again shortly rather than closing a live run.
    if run == ns.db.activeRun then ns.Tracker:Acquire("history") end
    if attempt < H.LOOKS then Again(H.LOOK_GAP)
    elseif place == "reset" then Record(run, "abandoned") end
  end
  CloseOld()
end

ns:On("LOGIN", function()
  for _, run in pairs(ns.db.awayRuns or {}) do Wait(run) end
  local run = ns.db.activeRun
  if not run then return end
  run.who = run.who or Me()   -- 1.7.1 didn't save whose key it was
  if run.who ~= Me() then H:StepOut() end
end)

local f = CreateFrame("Frame")
for _, ev in ipairs({ "CHALLENGE_MODE_START", "CHALLENGE_MODE_COMPLETED", "PLAYER_ENTERING_WORLD",
  "SCENARIO_CRITERIA_UPDATE", "ENCOUNTER_END", "CHALLENGE_MODE_DEATH_COUNT_UPDATED", "INSTANCE_ABANDON_VOTE_FINISHED", "GROUP_LEFT" }) do
  pcall(f.RegisterEvent, f, ev)
end
f:SetScript("OnEvent", function(_, event, a1, a2, a3, a4, a5, a6)
  if not ns.db or not C_ChallengeMode then return end
  if event == "SCENARIO_CRITERIA_UPDATE" then
    -- Fires on every enemy-forces tick: read the objectives once and hand them to both the
    -- splits and the boss window (1.7.2; each used to read them on its own).
    local BC = ns.BossCards
    local window = BC and BC.state and BC.state.dk and BC.SyncObjectives
    if not (ns.db.activeRun or window) then return end
    local okL, list = pcall(H.BossCriteria, H)
    list = (okL and list) or false
    if ns.db.activeRun then pcall(H.CheckSplits, H, nil, list) end
    if window then pcall(BC.SyncObjectives, BC, list) end
  elseif event == "ENCOUNTER_END" then
    if ns.db.activeRun then pcall(H.OnEncounterEnd, H, Plain(a1), Plain(a2), Plain(a5), a6) end
  elseif event == "CHALLENGE_MODE_START" then H:OnStart(Plain(a1))
  elseif event == "CHALLENGE_MODE_COMPLETED" then H:OnCompleted()
  elseif event == "CHALLENGE_MODE_DEATH_COUNT_UPDATED" then
    if ns.db.activeRun then ReadDeaths(ns.db.activeRun) end
  elseif event == "INSTANCE_ABANDON_VOTE_FINISHED" then
    if Plain(a1) == true then H:Finish("abandoned") end
  elseif event == "GROUP_LEFT" then
    C_Timer.After(2, function() H:OnEnteringWorld() end)
  elseif event == "PLAYER_ENTERING_WORLD" then
    -- Give the client a moment after a loading screen before deciding anything.
    C_Timer.After(3, function() H:OnEnteringWorld() end)
  end
end)

---------------------------------------------------------------------------
-- Queries
---------------------------------------------------------------------------
function H:Runs(dungeonKey)
  local out = {}
  for _, run in ipairs(ns.db.history or {}) do
    if not dungeonKey or run.key == dungeonKey then out[#out + 1] = run end
  end
  return out
end

-- A run's saved gaps, without a dispel nothing in that dungeon asks for: runs saved before
-- 1.7.2 list one as a gap (saved with no cast, since none asked for it). The saved run itself
-- isn't changed.
function H:RunGaps(run)
  local out, unasked = {}, nil
  for _, g in ipairs(run.gaps or {}) do
    if not g.source and g.key and not unasked then
      local ids = (run.affixes and #run.affixes > 0) and run.affixes or nil
      unasked = ns.Analysis:UnaskedDispels(run.key, ns.db.settings, { keyLevel = run.level, affixIDs = ids })
    end
    if g.source or not (g.key and unasked[g.key]) then out[#out + 1] = g end
  end
  return out
end

-- One line on what likely mattered in a run, from its own gaps and your other keys in the
-- same dungeon. Returns text, tone ("good" / "warn" / "muted").
local SEV = { critical = 1, high = 2, medium = 3, low = 4 }
local function RepeatKey(dk, g) return tostring(dk) .. "\0" .. tostring(g.title) .. "\0" .. tostring(g.status) end

-- How many over-time keys in each dungeon had each gap, counted once per run: one pass over
-- the runs, so drawing every lesson costs O(runs) instead of O(runs^2) (1.5.0, C2).
function H:RepeatIndex(runs)
  local idx = { counts = {}, has = {} }
  for _, run in ipairs(runs or {}) do
    if run.result == "overtime" then
      idx.has[run] = true
      local seen = {}
      for _, g in ipairs(self:RunGaps(run)) do
        local k = RepeatKey(run.key, g)
        if not seen[k] then seen[k] = true; idx.counts[k] = (idx.counts[k] or 0) + 1 end
      end
    end
  end
  return idx
end

-- index: H:RepeatIndex(runs), optional; built here when the caller has none. bestIndex:
-- H:BestIndex(), optional, for the over-time lesson that names where the time went.
function H:Lesson(run, runs, index, bestIndex)
  if run.result == "abandoned" then return nil end
  local gaps = self:RunGaps(run)
  table.sort(gaps, function(a, b)
    if (a.status == "missing") ~= (b.status == "missing") then return a.status == "missing" end
    local x, y = SEV[a.severity] or 9, SEV[b.severity] or 9
    if x ~= y then return x < y end
    return tostring(a.title) < tostring(b.title)
  end)
  local function Describe(g)
    return (g.status == "missing" and "no " or "thin ") .. g.title
      .. (g.source and (" (" .. g.source .. (g.severity and (", " .. g.severity) or "") .. ")") or "")
  end
  if run.result == "timed" then
    if #gaps == 0 then return "Timed with nothing missing.", "good" end
    return "Timed despite " .. Describe(gaps[1]) .. ((#gaps > 1) and (" and " .. (#gaps - 1) .. " other gap" .. (#gaps > 2 and "s" or "")) or "") .. ".", "good"
  end
  -- Over time
  if #gaps == 0 then
    local w = self:WorstStretch(run, bestIndex)
    if w then return "Over time with no utility gaps: " .. self:StretchText(w) .. ".", "muted" end
    return "Over time with no utility gaps: the time went elsewhere" .. (run.deaths and run.deaths > 0 and (" (" .. run.deaths .. " death" .. (run.deaths == 1 and "" or "s") .. ")") or "") .. ".", "muted"
  end
  local lead = gaps[1]
  local text = "Over time with " .. Describe(lead)
  if gaps[2] then text = text .. " and " .. Describe(gaps[2]) end
  -- Pattern: the same gap in your other over-time keys in this dungeon.
  -- Other runs only: when the run itself is in the list, it's one of the index's count.
  index = index or self:RepeatIndex(runs)
  local repeats = (index.counts[RepeatKey(run.key, lead)] or 0) - (index.has[run] and 1 or 0)
  if repeats > 0 then
    text = text .. ". Also " .. (lead.status == "missing" and "missing" or "thin") .. " in " .. repeats .. " other over-time key" .. (repeats > 1 and "s" or "") .. " here"
  end
  return text .. ".", "warn"
end

-- "Last time here" (1.8.0): your last key in a dungeon as one line for Your brief, from the same
-- functions as the History tab. Which key counts:
--   The newest one that was timed or went over time, at any level (the line names it).
--   An abandoned key only when a boss wiped you in it; a group that broke up says nothing about
--   the dungeon. When a newer one is passed over, the line says "Last finished key".
--   Not a key you stepped out of (it hasn't ended, so it isn't in the history yet), and not one
--   from before this season.
--   None while recording is off.
-- "Most time lost" only for an over-time key, when a timed run of yours has the splits to compare.
-- Returns { run, lead = "Last time", text, tip } or nil. Never a player's name.
function H:LastTime(dk)
  if not (dk and Enabled()) then return nil end
  local run, passed
  for _, r in ipairs(self:Runs(dk)) do   -- newest first
    if ThisSeason(r) then
      if r.result == "timed" or r.result == "overtime" or (r.wipes and #r.wipes > 0) then run = r; break end
      passed = true
    end
  end
  if not run then return nil end
  local function count(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end
  local result = run.result == "timed" and "timed" or run.result == "overtime" and "over time" or "abandoned"
  local level = run.level and ("+" .. run.level) or nil

  local lost = run.result == "overtime" and self:WorstStretch(run) or nil
  -- A stretch runs from one kill to the next, the fight itself included.
  local part = lost and ("Most time lost " .. (lost.final and ("after " .. (lost.from or "the last boss"))
    or ("before the " .. lost.name:gsub("^The ", "") .. " kill")) .. " (+" .. H.Clock(lost.segLoss) .. ")")
  -- Wipes, on the boss that stretch ends with first, then the most.
  local wipes, others = {}, 0
  for _, w in ipairs(run.wipes or {}) do if (w.n or 0) > 0 then wipes[#wipes + 1] = w end end
  local function there(w) return lost ~= nil and lost.enc ~= nil and w.enc == lost.enc end
  table.sort(wipes, function(a, b)
    if there(a) ~= there(b) then return there(a) end
    if a.n ~= b.n then return a.n > b.n end
    return tostring(a.enc) < tostring(b.enc)
  end)
  local said
  if wipes[1] then
    said = count(wipes[1].n, "wipe") .. (there(wipes[1]) and " there" or (" on " .. self:BossName(run, wipes[1])))
    for i = 2, #wipes do others = others + wipes[i].n end
    if others > 0 then said = said .. ", " .. others .. " on " .. (#wipes == 2 and self:BossName(run, wipes[2]) or "other bosses") end
  end
  local text = (level and (level .. ", ") or "") .. result .. "."
  if part or said then text = text .. " " .. (part or "") .. ((part and said) and "; " or "") .. (said or "") .. "."
  elseif (run.deaths or 0) > 0 then text = text .. " " .. count(run.deaths, "death") .. "." end

  -- The hover text: when it was, its time, then the same words as the History tab.
  local tip = { (date and date("%b %d, %H:%M", run.started or 0) or "Your last key here") .. ": " .. (level and (level .. ", ") or "") .. result
    .. (run.time and (", " .. H.Clock(run.time) .. (run.timeLimit and (" / " .. H.Clock(run.timeLimit)) or "")) or "")
    .. (run.deaths and (", " .. count(run.deaths, "death")) or "") .. "." }
  if lost then tip[#tip + 1] = self:StretchText(lost):gsub("^t", "T") .. "." end
  for _, w in ipairs(wipes) do tip[#tip + 1] = self:BossName(run, w) .. ": " .. self:WipeText(run, w.enc) .. "." end
  if passed then tip[#tip + 1] = "You've abandoned a newer key here." end
  tip[#tip + 1] = "Click to open this dungeon in History."
  return { run = run, lead = (passed and run.result ~= "abandoned") and "Last finished key" or "Last time", text = text, tip = table.concat(tip, "\n") }
end

function H:Clear() ns.db.history = {}; ns:Fire("HISTORY_CHANGED") end

---------------------------------------------------------------------------
-- Past keys together (1.5.0, F2): how your recorded keys with each player went. Only runs saved
-- with realm-qualified names count (1.5.0 on), so two same-named players on different realms
-- never merge. Local data only; names never leave this file's callers' tooltips and cards.
---------------------------------------------------------------------------
H.FAILED_MODES = { "overtime", "abandoned", "abandonedHigh" }
H.FAILED_LABEL = {
  overtime = "Over time only",
  abandoned = "Over time and abandoned",
  abandonedHigh = "Over time, and abandoned at +12 and up",
}

local function NameKey(full) return type(full) == "string" and full:lower() or nil end
H.NameKey = NameKey

local pastCache
function H:PastIndex()
  local runs = ns.db and ns.db.history or {}
  local sig = #runs .. ":" .. tostring(runs[1] and runs[1].started) .. ":" .. tostring(runs[1] and runs[1].result)
  if pastCache and pastCache.runs == runs and pastCache.sig == sig then return pastCache.idx end
  local idx = {}
  local high = ns.Dungeons.HEURISTICS.FILL_STRICT_FROM or 12
  for _, run in ipairs(runs) do
    local seen = {}
    for _, m in ipairs(run.comp or {}) do
      local k = not m.me and NameKey(m.full)
      if k and not seen[k] then
        seen[k] = true
        local c = idx[k] or { timed = 0, overtime = 0, abandoned = 0, abandonedHigh = 0, full = m.full }
        idx[k] = c
        if run.result == "timed" then c.timed = c.timed + 1
        elseif run.result == "overtime" then c.overtime = c.overtime + 1
        elseif run.result == "abandoned" then
          c.abandoned = c.abandoned + 1
          if (run.level or 0) >= high then c.abandonedHigh = c.abandonedHigh + 1 end
        end
      end
    end
  end
  pastCache = { runs = runs, sig = sig, idx = idx }
  return idx
end
function H:ClearPastCache() pastCache = nil end
ns:On("HISTORY_CHANGED", function() pastCache = nil end)

-- Keys with one player ("Name-Realm"), or nil when none.
function H:With(full)
  local k = NameKey(full)
  return k and self:PastIndex()[k] or nil
end

function H:FailedMode(settings)
  local pk = (settings or (ns.db and ns.db.settings) or {}).pastKeys or {}
  local m = pk.failed
  return H.FAILED_LABEL[m] and m or "overtime"
end

-- Failed keys with them under the setting.
function H:FailedCount(c, settings)
  if not c then return 0 end
  local mode = self:FailedMode(settings)
  if mode == "abandoned" then return c.overtime + c.abandoned end
  if mode == "abandonedHigh" then return c.overtime + c.abandonedHigh end
  return c.overtime
end

-- "timed": you've timed keys with them and they aren't "failed"; "failed": more failed keys
-- (per the setting) than timed ones, so one bad key never outweighs good ones; nil otherwise.
function H:Standing(full, settings)
  local c = self:With(full)
  if not c then return nil, nil end
  local failed = self:FailedCount(c, settings)
  if failed > c.timed then return "failed", c end
  if c.timed > 0 then return "timed", c end
  return nil, c
end

-- "With you: 2 timed, 1 over time" for one player, or nil when you share no key.
function H:WithText(c)
  if not c then return nil end
  local parts = {}
  if c.timed > 0 then parts[#parts + 1] = c.timed .. " timed" end
  if c.overtime > 0 then parts[#parts + 1] = c.overtime .. " over time" end
  if c.abandoned > 0 then parts[#parts + 1] = c.abandoned .. " abandoned" end
  if #parts == 0 then return nil end
  return table.concat(parts, ", ")
end

-- Points per player at a strictness level (DD.HEURISTICS.PAST_KEYS_POINTS).
function H:PastPoints(level)
  local t = ns.Dungeons.HEURISTICS.PAST_KEYS_POINTS or {}
  return t[level] or 0
end

-- Runs that can count (saved with full names), for /ens report: counts only, no names.
function H:PastStats()
  local runs, withNames = 0, 0
  for _, run in ipairs(ns.db and ns.db.history or {}) do
    runs = runs + 1
    for _, m in ipairs(run.comp or {}) do if m.full and not m.me then withNames = withNames + 1; break end end
  end
  local players = 0
  for _ in pairs(self:PastIndex()) do players = players + 1 end
  return runs, withNames, players
end

-- { total, finished, timed, abandoned, rate, gaps = { {title, withN, withTimed, withoutN, withoutTimed,
--   rateWith, rateWithout, delta} }, dungeons = { {key, n, timed, rate, avgLevel} } }
function H:Insights(runs)
  local s = { total = #runs, finished = 0, timed = 0, abandoned = 0, gaps = {}, dungeons = {} }
  local finished = {}
  for _, run in ipairs(runs) do
    if run.result == "abandoned" then s.abandoned = s.abandoned + 1
    else
      finished[#finished + 1] = run
      if run.result == "timed" then s.timed = s.timed + 1 end
    end
  end
  s.finished = #finished
  s.rate = #finished > 0 and s.timed / #finished or nil

  -- Gap correlation.
  local titles, seen, has = {}, {}, {}
  for _, run in ipairs(finished) do
    has[run] = {}
    for _, g in ipairs(self:RunGaps(run)) do
      has[run][g.title] = true
      if not seen[g.title] then seen[g.title] = true; titles[#titles + 1] = g.title end
    end
  end
  for _, title in ipairs(titles) do
    local wn, wt, on, ot = 0, 0, 0, 0
    for _, run in ipairs(finished) do
      local timed = run.result == "timed" and 1 or 0
      if has[run][title] then wn, wt = wn + 1, wt + timed else on, ot = on + 1, ot + timed end
    end
    if wn >= H.MIN_SAMPLE and on >= H.MIN_SAMPLE then
      local rw, ro = wt / wn, ot / on
      s.gaps[#s.gaps + 1] = { title = title, withN = wn, withTimed = wt, withoutN = on, withoutTimed = ot,
        rateWith = rw, rateWithout = ro, delta = ro - rw }
    end
  end
  table.sort(s.gaps, function(a, b)
    if math.abs(a.delta - b.delta) > 1e-9 then return a.delta > b.delta end
    return a.title < b.title
  end)

  -- Per dungeon.
  local byKey = {}
  for _, run in ipairs(finished) do
    local k = run.key or "?"
    local d = byKey[k]
    if not d then d = { key = k, n = 0, timed = 0, levels = 0 }; byKey[k] = d; s.dungeons[#s.dungeons + 1] = d end
    d.n = d.n + 1
    if run.result == "timed" then d.timed = d.timed + 1 end
    d.levels = d.levels + (run.level or 0)
  end
  for _, d in ipairs(s.dungeons) do d.rate = d.timed / d.n; d.avgLevel = d.levels / d.n end
  table.sort(s.dungeons, function(a, b) if a.n ~= b.n then return a.n > b.n end return tostring(a.key) < tostring(b.key) end)
  return s
end
