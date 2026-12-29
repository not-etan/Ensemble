-- Ensemble / Core.lua
-- Init, private namespace, SavedVariables defaults + schema migration, callbacks,
-- slash commands and Addon Compartment hooks.
--
-- Everything lives on the private addon table `ns` (passed by the client as the
-- second vararg of every file). The only intentional globals are the ones the client
-- itself requires by name:
--   EnsembleDB                          (SavedVariables, declared in the .toc)
--   SLASH_ENSEMBLE1                     (slash command registration: /ens)
--   Ensemble_OnAddonCompartmentClick/Enter/Leave (referenced from the .toc)
--   EnsembleCore                        (this namespace, for an optional companion folder such as
--                                        a raid module that declares Ensemble as a dependency;
--                                        it reads the addon's code from here instead of copying it)

local ADDON_NAME, ns = ...
EnsembleCore = ns

ns.ADDON_NAME = "Ensemble"
ns.SCHEMA_VERSION = 5

-- GetAddOnMetadata moved to C_AddOns in 10.1; the global was removed in 11.x.
local function GetMeta(field)
  if C_AddOns and C_AddOns.GetAddOnMetadata then
    return C_AddOns.GetAddOnMetadata(ADDON_NAME, field)
  end
  return nil
end
ns.VERSION = GetMeta("Version") or "dev"

---------------------------------------------------------------------------
-- Small utilities (shared by every module)
---------------------------------------------------------------------------
local Util = {}
ns.Util = Util

function Util.DeepCopy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, val in pairs(v) do out[k] = Util.DeepCopy(val) end
  return out
end

-- Fill keys missing from `dst` with copies from `src`. Never overwrites user values,
-- and never replaces a user value of a different type unless it is nil.
function Util.MergeDefaults(dst, src)
  for k, v in pairs(src) do
    if dst[k] == nil then
      dst[k] = Util.DeepCopy(v)
    elseif type(v) == "table" and type(dst[k]) == "table" then
      Util.MergeDefaults(dst[k], v)
    end
  end
  return dst
end

function Util.Count(t)
  local n = 0
  if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
  return n
end

function Util.Trim(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Chat lines that never lose text: `text` goes after `first` on the first line and after `cont`
-- on each continuation line, every line at most `max` bytes (chat allows 255). Breaks after
-- ", ", "; ", ". " or around " > " first, then at a space, and only as a last resort inside a
-- word (never inside a UTF-8 character). Nothing is cut off and no "..." is added.
local function ChatChunks(text)
  local out, pos = {}, 1
  while pos <= #text do
    local s, e = text:find("[,;%.]%s+", pos)
    local s2, e2 = text:find("%s>%s+", pos)
    if s2 and (not s or s2 < s) then s, e = s2, e2 end
    if not s then out[#out + 1] = text:sub(pos); break end
    out[#out + 1] = text:sub(pos, e)
    pos = e + 1
  end
  return out
end

function Util.ChatWrap(first, text, cont, max)
  max = max or 250
  first, cont, text = first or "", cont or "", tostring(text or "")
  local lines, cur = {}, first
  local function push() lines[#lines + 1] = (cur:gsub("%s+$", "")) end
  local function fresh() return cur == first or cur == cont end
  for _, piece in ipairs(ChatChunks(text)) do
    if #cur + #piece > max and not fresh() then
      push(); cur = cont
      piece = (piece:gsub("^%s+", ""))
    end
    while #cur + #piece > max do
      -- A piece too long for a line on its own: break at its last space that fits.
      local room = max - #cur
      local cut = piece:sub(1, room + 1):match("^.*()%s")
      if not cut or cut <= 1 then
        cut = room + 1
        while cut > 2 and piece:byte(cut) and piece:byte(cut) >= 128 and piece:byte(cut) < 192 do cut = cut - 1 end
      end
      cur = cur .. piece:sub(1, cut - 1)
      push(); cur = cont
      piece = (piece:sub(cut):gsub("^%s+", ""))
    end
    cur = cur .. piece
  end
  if not (cur == cont and #lines > 0) then push() end
  return lines
end

-- Shorten `text` to at most `max` bytes with the same rules as ChatWrap: at the last space that
-- fits, else inside a word but never inside a UTF-8 character. For boxes with a hard limit
-- (the Sign Up note, a Bloodlust note), where the rest can't go on another line.
function Util.Clip(text, max)
  text = tostring(text or "")
  if #text <= max then return text end
  local cut = text:sub(1, max + 1):match("^.*()%s")
  if cut and cut > 1 then return (text:sub(1, cut - 1):gsub("[%s,;]+$", "")) end
  cut = max + 1
  while cut > 2 and text:byte(cut) and text:byte(cut) >= 128 and text:byte(cut) < 192 do cut = cut - 1 end
  return text:sub(1, cut - 1)
end

function Util.Contains(list, value)
  if type(list) ~= "table" then return false end
  for i = 1, #list do if list[i] == value then return true end end
  return false
end

-- Returns r, g, b and a "|cffRRGGBB" prefix for a class file token.
function Util.ClassColor(classFile)
  local c
  if classFile and C_ClassColor and C_ClassColor.GetClassColor then
    c = C_ClassColor.GetClassColor(classFile)
  end
  if not c and classFile and RAID_CLASS_COLORS then
    c = RAID_CLASS_COLORS[classFile]
  end
  if not c then return 0.8, 0.8, 0.8, "|cffcccccc" end
  return c.r, c.g, c.b, string.format("|cff%02x%02x%02x", math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5), math.floor(c.b * 255 + 0.5))
end

---------------------------------------------------------------------------
-- Thin wrappers around client APIs so that a renamed/missing function degrades
-- to nil instead of a Lua error. Every one of these is flagged where 12.1 status
-- is not certain.
---------------------------------------------------------------------------
local API = {}
ns.API = API

-- GetSpecializationInfoByID(specID) -> id, name, description, icon, role, classFile, className
-- Long-standing global; confirmed present in 12.1.0 (build 69933) by /ens verify (all 40 spec IDs match).
function API.GetSpecInfoByID(specID)
  if not specID or specID == 0 then return nil end
  if GetSpecializationInfoByID then
    local id, name, _, icon, role, classFile = GetSpecializationInfoByID(specID)
    if id then return name, icon, role, classFile end
  end
  return nil
end

-- The player's own current spec ID.
-- 11.x added C_SpecializationInfo.GetSpecialization / GetSpecializationInfo and
-- deprecated the globals; the C_SpecializationInfo path is confirmed present in 12.1.0 (build 69933) by /ens verify.
function API.GetPlayerSpecID()
  local index
  if C_SpecializationInfo and C_SpecializationInfo.GetSpecialization then
    index = C_SpecializationInfo.GetSpecialization()
  elseif GetSpecialization then
    index = GetSpecialization()
  end
  if not index or index == 0 then return nil end
  local id
  if C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo then
    id = C_SpecializationInfo.GetSpecializationInfo(index)
  elseif GetSpecializationInfo then
    id = GetSpecializationInfo(index)
  end
  if type(id) == "number" and id > 0 then return id end
  return nil
end

-- An inspected player's spec ID, and whether a boss fight is running. 12.1.0 and 12.0.0 moved both
-- into C_ tables; the old globals are deprecated and used only where the new function is missing.
-- The answer can be a secret value: callers check it. nil when neither function is there.
function API.GetInspectSpec(unit)
  local fn = C_SpecializationInfo and C_SpecializationInfo.GetInspectSpecialization or GetInspectSpecialization
  if not fn then return nil end
  local ok, id = pcall(fn, unit)
  if ok then return id end
  return nil
end

function API.EncounterInProgress()
  local fn = C_InstanceEncounter and C_InstanceEncounter.IsEncounterInProgress or IsEncounterInProgress
  if not fn then return nil end
  local ok, on = pcall(fn)
  if ok then return on end
  return nil
end

function API.InCombat()
  return InCombatLockdown and InCombatLockdown() or false
end

---------------------------------------------------------------------------
-- Callbacks (tiny pub/sub so modules never reach into each other's frames)
---------------------------------------------------------------------------
local listeners = {}
function ns:On(event, fn)
  listeners[event] = listeners[event] or {}
  table.insert(listeners[event], fn)
end
function ns:Fire(event, ...)
  local list = listeners[event]
  if not list then return end
  for i = 1, #list do
    local ok, err = pcall(list[i], ...)
    if not ok and geterrorhandler then geterrorhandler()(err) end
  end
end

-- The addon's emblem (Media/LogoMark), also used inline in chat as a text-height icon.
ns.LOGO_MARK = "Interface\\AddOns\\Ensemble\\Media\\LogoMark"
-- Auto-fill's "group ready" chime: our own, synthesized for Ensemble (1.4.1), not game audio.
ns.READY_SOUND = "Interface\\AddOns\\Ensemble\\Media\\GroupReady.ogg"
-- Prefix on lines printed to your own chat: the emblem, then "Ensemble:" in white. Party-chat
-- posts never use it (they're plain text; the game strips colors and icons from player chat).
ns.CHAT_PREFIX = "|T" .. ns.LOGO_MARK .. ":0|t |cffffffffEnsemble:|r "

function ns:Print(msg)
  local out = ns.CHAT_PREFIX .. tostring(msg)
  if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(out) else print(out) end
end

---------------------------------------------------------------------------
-- SavedVariables
---------------------------------------------------------------------------
ns.NUM_SLOTS = 5
-- Role-based slot layout (assumption: the spec allows either free 5-slot or role-based;
-- role-based is used because it matches how M+ groups are actually formed).
ns.SLOT_ROLES = { "TANK", "HEALER", "DAMAGER", "DAMAGER", "DAMAGER" }

ns.DEFAULTS = {
  schema = ns.SCHEMA_VERSION,
  settings = {
    -- Essentials or Everything, per tab (1.7.0). "essentials": the critical and high rows in
    -- plain words, the rest counted and named on a "+ N more" line; "everything": every row.
    view = { composition = "essentials", dungeons = "essentials", plan = "essentials" },
    -- Raid buffs and synergy in the checks (What to check > Also). The six per-topic switches
    -- that sat here up to 1.6.0 had no control in the window (each need has its own check box,
    -- `ignoredNeeds`); they were removed in 1.6.5 and SanitizeDB drops any saved value.
    checks = { buffs = true },
    -- Dungeon (Feature 5) requirement categories the user can switch off.
    dungeonCategories = { interrupts = true, dispels = true, stops = true, tank = true, other = true, affixes = true },
    -- Count talent-dependent sources (e.g. Cauterizing Flame) as providers.
    countTalentSources = true,
    liveAutoDungeon = true,
    -- Applicant-fit panel docked beside the Group Finder while you host a listing.
    applicantPanel = true,
    -- Where that panel sits: docked beside the Group Finder, or wherever the user dragged it.
    -- side: "below" (under the Group Finder's bottom tabs; clear of add-ons that attach a
    -- panel to its right edge, e.g. Raider.IO's profile) or "right".
    finderPanel = { docked = true, side = "below", point = "TOPLEFT", relPoint = "BOTTOMLEFT", x = 0, y = 0 },
    -- Open the window on the Applicants tab when you list a Mythic+ group.
    autoOpenOnListing = true,
    -- Applicants tab: sort order ("fit", "rating", "ilvl") and whether to hide Poor fits.
    applicantView = { sort = "fit", hidePoor = false },
    -- Learning mode: plain-language explanations of needs and mechanic notes.
    explain = true,
    -- Add fit ratings to the Group Finder's own applicant tooltips.
    finderTooltip = true,
    -- Groups you could apply to (Group Finder search results): a marker on each listing and
    -- a "your fit" breakdown in its tooltip. listingMarker: "stripe" (colored edge) or "off".
    listingMarker = "stripe",
    listingHidePoor = false,    -- no marker on groups rated Poor for you
    listingTooltip = true,      -- "your fit" lines in the listing tooltip
    applyLine = true,           -- a line about you to paste into the Sign Up note
    -- Needs you don't care about (capability key -> true): left out of every check, rating
    -- and plan. hideLowSeverity drops "low" dungeon requirements altogether.
    ignoredNeeds = {},
    hideLowSeverity = false,
    -- Party-chat posts: "full" (every row) or "short" (the essentials, one line).
    chatStyle = "full",
    -- Record every Mythic+ key you run (History tab).
    history = true,
    -- First-time tips (1.6.0): a short callout the first time something comes up.
    tips = true,
    minimap = { hide = false, angle = 215 },
    window = { point = "CENTER", relPoint = "CENTER", x = 0, y = 0, width = 952, height = 630, locked = false },
    -- Text size in percent (80-125), independent of the window size.
    textSize = 100,
    -- Boss-card window: opens in Season dungeons, follows the current boss. combatAlpha: how
    -- visible it stays in combat, in percent, while fadeInCombat is on (up to 1.7.2 a fixed 35).
    bossWindow = { autoOpen = true, showAll = false, fadeInCombat = true, combatAlpha = 80, locked = false, fontSize = 12 },
    -- Composition and Plan: "auto" (your party when grouped or listed, else the planner),
    -- "planner" or "party".
    compMode = "auto",
    -- While you host: "panel" shows your best-fit applicants under the Composition slots,
    -- "list" keeps the usual left column.
    compApplicants = "panel",
    -- Dungeon tab: whose notes to show, "YOU" (your spec's role) | "ALL" | "TANK" | "HEAL" | "DPS".
    walkRole = "YOU",
    -- Accent color of the window. `classColor` follows the player's class color.
    theme = { hex = "7EB7FF", classColor = false },
    -- Fill group (Applicants tab): how complete the group must be ("auto" = match the key
    -- level, or "relaxed" / "standard" / "strict"), who can be invited (each filter's source:
    -- "suggested" for the key, "listing" = your listing's minimum, "custom" = `value`), and
    -- Auto-fill (armed per listing; it only finds a group and tells you).
    fill = {
      level = "auto",
      rating = { on = true, source = "suggested", value = 2500 },
      ilvl = { on = true, source = "suggested", value = 300 },
      skipLeavers = true,
      skipNoData = true,
      autoArm = false,
      sound = true,
      soundChoice = "chime",   -- "chime" (Ensemble's) or "readycheck" (the game's)
      popup = true,
      wait = 15,
      preferTimed = false,     -- past keys (1.5.0): prefer players you've timed with
      failedWith = "off",      -- players you've failed with: "off", "lower" (priority) or "skip"
      oneClassPerRole = true,  -- 1.5.1: never plan two players of one class in the same role
    },
    -- `fillView` ("simple" / "advanced", 1.8.0) has no default on purpose: UI:FillView() decides
    -- it the first time it's read, by whether an advanced setting was changed already.
    -- Past keys together (1.5.0): what counts as a failed key with someone, and whether pick
    -- ratings show it. failed: "overtime", "abandoned" (over time and abandoned) or "abandonedHigh"
    -- (over time, and abandoned keys from the Strict threshold, +12, up).
    pastKeys = { failed = "overtime", rating = false },
  },
  -- Builder tab dungeon pick: "AUTO" follows your own keystone, "NONE" = generic only,
  -- or a dungeon key. Resets to "AUTO" when you get a keystone for a different dungeon.
  selectedDungeon = "AUTO",
  currentComp = { 0, 0, 0, 0, 0 }, -- spec IDs per slot, 0 = empty
  -- Who's in each planner slot (1.5.0): false, or { full = "Name-Realm", spec = specID } from
  -- Saved players. Shown only while the slot still holds that spec. Never in share strings.
  currentPeople = { false, false, false, false, false },
  savedComps = {},              -- array of { name, slots = {5 specIDs}, people = {5 people}|nil, dungeon, created }
  lastTab = "composition",
  -- Bloodlust timing per dungeon key: { { at = "b1"|"t2", note }, ... } (boss N, or the trash
  -- before boss N). Missing = the default from DungeonData.LUST.
  lust = {},
  -- Boss order per dungeon key, where the dungeon data allows a choice (DungeonData.BOSS_ORDER):
  -- boss indexes first to last. Missing = the guides' order.
  bossOrder = {},
  -- Your changes to the trash sections per dungeon key (1.7.0): [requirement id][section] =
  -- 0 (hidden: "we skip this") or another section's boss index (moved there). A section is
  -- named by the boss it leads to. Missing = the guides' sections (DungeonData.AREAS).
  trashEdits = {},
  -- Fill group musts per dungeon key, only what differs from the boss-card defaults:
  -- { lust = false|nil, on = { [requirement id] = true|false } }.
  fillMusts = {},
  history = {},                 -- recorded runs, newest first (History.lua)
  -- Saved players and reserved slots (SavedPlayers.lua, 1.5.0).
  savedPlayers = {},            -- { { full = "Name-Realm", specs = { specID, ... }, default = specID } }
  -- list: { { specID, full = "Name-Realm"|nil } }; pending: released while that player's invite is
  -- out { { specID, full, applicantID, status, listing } } (1.5.0 review, R3).
  reserved = { seenListed = false, list = {}, pending = {} },
}

-- Migrations: index N upgrades a DB at schema N-1 to schema N. Schema 4 is the first released
-- layout; add entries here when the saved structure changes, and
-- never edit old ones.
local MIGRATIONS = {}
-- 5 (1.7.0): the Dungeon tab's role filter gained "You" as its default. A saved "ALL" was the
-- old default (nobody could tell it from a choice), so it moves to "You" once; a role picked
-- by hand (Tank, Healer, DPS) stays.
MIGRATIONS[5] = function(db)
  if type(db.settings) == "table" and db.settings.walkRole == "ALL" then db.settings.walkRole = "YOU" end
end

-- Settings whose saved type differs from the default's are replaced by the default (1.6.5, S1:
-- a hand-edited or damaged SavedVariables file could put a string where a table is read and
-- error on every refresh). Settings subtree only; keys the defaults don't have are left alone.
local function FixSettingTypes(cur, def)
  for k, d in pairs(def) do
    if type(cur[k]) ~= type(d) then
      cur[k] = Util.DeepCopy(d)
    elseif type(d) == "table" then
      FixSettingTypes(cur[k], d)
    end
  end
end

-- Where a window was left. The game errors on a point it doesn't know, and a window that errors
-- while it's built never opens again: a place with anything wrong in it goes back to the default.
local POINTS = { TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
  BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true }
local function CleanPlace(cur, def)
  local good = true
  for _, k in ipairs({ "point", "relPoint" }) do good = good and (cur[k] == nil or POINTS[cur[k]] ~= nil) end
  for _, k in ipairs({ "x", "y", "left", "top" }) do good = good and (cur[k] == nil or type(cur[k]) == "number") end
  if not good then
    for _, k in ipairs({ "point", "relPoint", "x", "y", "left", "top" }) do cur[k] = def[k] end
  end
  for _, k in ipairs({ "width", "height" }) do if type(cur[k]) ~= "number" then cur[k] = def[k] end end
  return good
end

local function Within(v, low, high) return math.max(low, math.min(high, v)) end

-- A list without the entries that aren't `good`; nil when it isn't a list at all.
local function KeepGood(list, good)
  if type(list) ~= "table" then return nil end
  for i = #list, 1, -1 do if not good(list[i]) then table.remove(list, i) end end
  return list
end
local function ClearUnless(t, kind, keys)
  for _, k in ipairs(keys) do if type(t[k]) ~= kind then t[k] = nil end end
end

local function SanitizeDB(db)
  if type(db.settings) ~= "table" then db.settings = Util.DeepCopy(ns.DEFAULTS.settings) end
  FixSettingTypes(db.settings, ns.DEFAULTS.settings)
  local set, def = db.settings, ns.DEFAULTS.settings
  set.textSize = Within(set.textSize, ns.UI.TEXT_MIN, ns.UI.TEXT_MAX)
  set.bossWindow.fontSize = Within(set.bossWindow.fontSize, ns.BossWindow.FONT_MIN, ns.BossWindow.FONT_MAX)
  CleanPlace(set.window, def.window)
  CleanPlace(set.bossWindow, def.bossWindow)
  if not CleanPlace(set.finderPanel, def.finderPanel) then set.finderPanel.docked = true end
  -- The control-less check switches (1.6.5, S10): only `buffs` is left.
  for k in pairs(db.settings.checks) do if k ~= "buffs" then db.settings.checks[k] = nil end end
  -- 1.7.0: Composition's "Summary view" switch became the Essentials / Everything switch.
  db.settings.compact = nil
  for _, tab in ipairs({ "composition", "dungeons", "plan" }) do
    if db.settings.view[tab] ~= "everything" then db.settings.view[tab] = "essentials" end
  end
  if not ({ YOU = true, ALL = true, TANK = true, HEAL = true, DPS = true })[db.settings.walkRole] then db.settings.walkRole = "YOU" end
  if type(db.currentComp) ~= "table" then db.currentComp = { 0, 0, 0, 0, 0 } end
  for i = 1, ns.NUM_SLOTS do
    if type(db.currentComp[i]) ~= "number" then db.currentComp[i] = 0 end
  end
  -- Planner slot people (1.5.0): false or { full = string, spec = number }.
  local function CleanPeople(t)
    if type(t) ~= "table" then t = {} end
    for i = 1, ns.NUM_SLOTS do
      local x = t[i]
      if not (type(x) == "table" and type(x.full) == "string" and x.full ~= "" and type(x.spec) == "number") then t[i] = false end
    end
    for k in pairs(t) do if type(k) ~= "number" or k < 1 or k > ns.NUM_SLOTS then t[k] = nil end end
    return t
  end
  db.currentPeople = CleanPeople(db.currentPeople)
  if type(db.savedComps) ~= "table" then db.savedComps = {} end
  for i = #db.savedComps, 1, -1 do
    local c = db.savedComps[i]
    if type(c) ~= "table" or type(c.slots) ~= "table" then
      table.remove(db.savedComps, i)
    else
      c.name = tostring(c.name or ("Comp " .. i))
      -- A comp imported before 1.7.2 could carry escape codes in its name: clean it once.
      if c.name:find("[|%c]") or #c.name > 64 then
        c.name = ns.Share and ns.Share.CleanName(c.name) or c.name
        if c.name == "" then c.name = "Comp " .. i end
      end
      for s = 1, ns.NUM_SLOTS do
        if type(c.slots[s]) ~= "number" then c.slots[s] = 0 end
      end
      if c.people ~= nil then c.people = CleanPeople(c.people) end
      ClearUnless(c, "number", { "created" })
      ClearUnless(c, "string", { "dungeon" })
    end
  end
  -- A dungeon picked in a season that is over isn't in the data anymore: follow your key again.
  local pick = db.selectedDungeon
  if type(pick) ~= "string" or (pick ~= "AUTO" and pick ~= "NONE" and ns.Dungeons and not ns.Dungeons.list[pick]) then
    db.selectedDungeon = "AUTO"
  end
  if type(db.lust) ~= "table" then db.lust = {} end
  for dk, uses in pairs(db.lust) do
    if type(uses) ~= "table" then db.lust[dk] = nil
    else
      -- Uses saved at a Mythic Dungeon Tools route pull ("p<N>", up to 1.2.1) are dropped: route
      -- tracking was removed in 1.3.0. A plan left empty only by that falls back to the
      -- dungeon's default; a plan the player emptied on purpose stays empty.
      local droppedPull = false
      for i = #uses, 1, -1 do
        local u = uses[i]
        if type(u) == "table" and type(u.at) == "string" and u.at:match("^p%d+$") then
          table.remove(uses, i); droppedPull = true
        elseif type(u) ~= "table" or type(u.at) ~= "string" or not u.at:match("^[tb]%d+$") then table.remove(uses, i)
        elseif u.note ~= nil and type(u.note) ~= "string" then u.note = nil end
      end
      if droppedPull and #uses == 0 then db.lust[dk] = nil end
    end
  end
  -- Boss orders that no longer fit the data (a season change, a data fix) are dropped.
  if type(db.bossOrder) ~= "table" then db.bossOrder = {} end
  for dk, order in pairs(db.bossOrder) do
    if not (ns.Dungeons and ns.Dungeons.ValidBossOrder and ns.Dungeons:ValidBossOrder(dk, order)) then db.bossOrder[dk] = nil end
  end
  -- Trash edits (1.7.0): only rows the data still has, in a section the guides put them in,
  -- hidden (0) or moved to another boss's section.
  if type(db.trashEdits) ~= "table" then db.trashEdits = {} end
  for dk, edits in pairs(db.trashEdits) do
    local d = ns.Dungeons and ns.Dungeons.list[dk]
    local areas = ns.Dungeons and ns.Dungeons.AREAS and ns.Dungeons.AREAS[dk]
    if type(edits) ~= "table" or not d or not areas then db.trashEdits[dk] = nil
    else
      local nBoss = #(d.bosses or {})
      for id, bySection in pairs(edits) do
        if type(id) ~= "string" or type(bySection) ~= "table" or not areas[id] then edits[id] = nil
        else
          for from, to in pairs(bySection) do
            local known = false
            for _, b in ipairs(areas[id]) do if b == from then known = true end end
            if not known or type(to) ~= "number" or to ~= math.floor(to) or to < 0 or to > nBoss or to == from then bySection[from] = nil end
          end
          if next(bySection) == nil then edits[id] = nil end
        end
      end
      if next(edits) == nil then db.trashEdits[dk] = nil end
    end
  end
  -- Fill group musts: requirement IDs as keys, booleans as values; dungeons that left the data go.
  if type(db.fillMusts) ~= "table" then db.fillMusts = {} end
  for dk, m in pairs(db.fillMusts) do
    if type(m) ~= "table" or not (ns.Dungeons and ns.Dungeons.list[dk]) then db.fillMusts[dk] = nil
    else
      if m.lust ~= nil and type(m.lust) ~= "boolean" then m.lust = nil end
      if type(m.on) ~= "table" then m.on = {} end
      for id, v in pairs(m.on) do if type(id) ~= "string" or type(v) ~= "boolean" then m.on[id] = nil end end
    end
  end
  -- How the last fills went on this game build ("one invite per click" once it's seen that the
  -- game takes only one per click).
  if db.fillInvite ~= nil and (type(db.fillInvite) ~= "table" or type(db.fillInvite.build) ~= "string") then db.fillInvite = nil end
  if type(db.settings) == "table" and type(db.settings.fill) == "table" then
    local f, d = db.settings.fill, ns.DEFAULTS.settings.fill
    if f.level ~= "auto" and f.level ~= "relaxed" and f.level ~= "standard" and f.level ~= "strict" then f.level = d.level end
    for _, k in ipairs({ "rating", "ilvl" }) do
      if type(f[k]) ~= "table" then f[k] = Util.DeepCopy(d[k]) end
      local c = f[k]
      if c.source ~= "suggested" and c.source ~= "listing" and c.source ~= "custom" then c.source = d[k].source end
      c.value = tonumber(c.value) or d[k].value
      if c.on ~= false then c.on = true end
    end
    f.wait = math.max(0, math.min(120, tonumber(f.wait) or d.wait))
    if f.soundChoice ~= "chime" and f.soundChoice ~= "readycheck" then f.soundChoice = d.soundChoice end
    f.preferTimed = f.preferTimed == true
    if f.oneClassPerRole ~= false then f.oneClassPerRole = true end
    if f.failedWith ~= "off" and f.failedWith ~= "lower" and f.failedWith ~= "skip" then f.failedWith = d.failedWith end
  end
  -- Past keys together (1.5.0).
  if type(db.settings) == "table" then
    local st = db.settings
    if type(st.pastKeys) ~= "table" then st.pastKeys = Util.DeepCopy(ns.DEFAULTS.settings.pastKeys) end
    local pk = st.pastKeys
    if pk.failed ~= "overtime" and pk.failed ~= "abandoned" and pk.failed ~= "abandonedHigh" then pk.failed = "overtime" end
    pk.rating = pk.rating == true
    if type(st.applicantView) == "table" then
      local so = st.applicantView.sort
      if so ~= "fit" and so ~= "rating" and so ~= "ilvl" and so ~= "past" then st.applicantView.sort = "fit" end
    end
  end
  -- Saved players (1.5.0): a name and at least one known spec; the default one of them.
  local UD = ns.UD
  local function SpecOK(id) return type(id) == "number" and UD and UD:GetSpec(id) ~= nil end
  if type(db.savedPlayers) ~= "table" then db.savedPlayers = {} end
  local seenP, keptP = {}, {}
  for _, p in ipairs(db.savedPlayers) do
    local keep = type(p) == "table" and type(p.full) == "string" and p.full ~= "" and type(p.specs) == "table"
    if keep then
      for j = #p.specs, 1, -1 do if not SpecOK(p.specs[j]) then table.remove(p.specs, j) end end
      keep = #p.specs > 0 and not seenP[p.full:lower()]   -- the first of two same names stays
    end
    if keep then
      seenP[p.full:lower()] = true
      local okDefault = false
      for _, id in ipairs(p.specs) do if id == p.default then okDefault = true end end
      if not okDefault then p.default = p.specs[1] end
      keptP[#keptP + 1] = p
    end
  end
  db.savedPlayers = keptP
  -- Reserved slots (1.5.0): a known spec, an optional name.
  if type(db.reserved) ~= "table" then db.reserved = { seenListed = false, list = {}, pending = {} } end
  if type(db.reserved.list) ~= "table" then db.reserved.list = {} end
  db.reserved.seenListed = db.reserved.seenListed == true
  for i = #db.reserved.list, 1, -1 do
    local r = db.reserved.list[i]
    if type(r) ~= "table" or not SpecOK(r.specID) then table.remove(db.reserved.list, i)
    elseif r.full ~= nil and type(r.full) ~= "string" then r.full = nil end
  end
  while #db.reserved.list > ns.NUM_SLOTS do table.remove(db.reserved.list) end
  if type(db.reserved.pending) ~= "table" then db.reserved.pending = {} end
  for i = #db.reserved.pending, 1, -1 do
    local r = db.reserved.pending[i]
    if type(r) ~= "table" or not SpecOK(r.specID) or type(r.full) ~= "string" or type(r.applicantID) ~= "number" then
      table.remove(db.reserved.pending, i)
    else
      if type(r.status) ~= "string" then r.status = nil end
      if type(r.listing) ~= "number" then r.listing = nil end
    end
  end
  while #db.reserved.pending > ns.NUM_SLOTS do table.remove(db.reserved.pending) end
  -- Run history: boss splits (1.5.0) need a numeric encounter; a full name is a string.
  if type(db.history) ~= "table" then db.history = {} end
  local function CleanRun(run)
    if type(run.splits) == "table" then
      for i = #run.splits, 1, -1 do
        local sp = run.splits[i]
        if type(sp) ~= "table" or type(sp.enc) ~= "number" then table.remove(run.splits, i)
        else
          if sp.t ~= nil and type(sp.t) ~= "number" then sp.t = nil end
          if sp.deaths ~= nil and type(sp.deaths) ~= "number" then sp.deaths = nil end
          if sp.n ~= nil and type(sp.n) ~= "number" then sp.n = nil end
        end
      end
    elseif run.splits ~= nil then run.splits = nil end
    -- Wipes per boss (1.5.1): { enc, n, best?, boss? }.
    if type(run.wipes) == "table" then
      for i = #run.wipes, 1, -1 do
        local w = run.wipes[i]
        if type(w) ~= "table" or type(w.enc) ~= "number" or type(w.n) ~= "number" then table.remove(run.wipes, i)
        elseif w.best ~= nil and type(w.best) ~= "number" then w.best = nil end
      end
    elseif run.wipes ~= nil then run.wipes = nil end
    -- The rest of a run: only the part that's damaged goes (one bad value used to keep the
    -- whole History tab from drawing).
    run.comp = KeepGood(run.comp, function(m) return type(m) == "table" end)
    for _, m in ipairs(run.comp or {}) do ClearUnless(m, "string", { "full", "classFile" }); ClearUnless(m, "number", { "specID" }) end
    run.gaps = KeepGood(run.gaps, function(g) return type(g) == "table" and type(g.title) == "string" end)
    for _, g in ipairs(run.gaps or {}) do ClearUnless(g, "string", { "key", "source", "severity" }) end
    run.affixes = KeepGood(run.affixes, function(id) return type(id) == "number" end)
    ClearUnless(run, "string", { "key" })
    ClearUnless(run, "number", { "mapID", "level", "time", "timeLimit", "upgrade", "deaths", "started", "ended", "left", "restart", "seq" })
  end
  for i = #db.history, 1, -1 do
    if type(db.history[i]) ~= "table" then table.remove(db.history, i) else CleanRun(db.history[i]) end
  end
  if type(db.activeRun) == "table" then CleanRun(db.activeRun) elseif db.activeRun ~= nil then db.activeRun = nil end
  -- Keys a character stepped out of before they ended, by GUID (1.7.2).
  if type(db.awayRuns) ~= "table" then db.awayRuns = nil end
  for who, run in pairs(db.awayRuns or {}) do
    if type(run) ~= "table" or type(run.left) ~= "number" then db.awayRuns[who] = nil else CleanRun(run) end
  end
  -- Your boss-card edits ({ text, base } by boss) and the errors kept for /ens report.
  if type(db.bossNotes) ~= "table" then db.bossNotes = nil end
  for dk, byBoss in pairs(db.bossNotes or {}) do
    if type(byBoss) ~= "table" then db.bossNotes[dk] = nil
    else
      for boss, e in pairs(byBoss) do
        if type(e) ~= "table" or type(e.text) ~= "string" then byBoss[boss] = nil else ClearUnless(e, "string", { "base" }) end
      end
    end
  end
  db.errors = KeepGood(db.errors, function(e) return type(e) == "table" and type(e.msg) == "string" end)
  for _, e in ipairs(db.errors or {}) do ClearUnless(e, "number", { "count", "time" }); ClearUnless(e, "string", { "version", "stack", "tab" }) end
  -- Tour, tips and What's new (1.6.0): tips seen (id -> true), the last version whose
  -- highlights were shown.
  if type(db.tipsSeen) ~= "table" then db.tipsSeen = {} end
  for id, v in pairs(db.tipsSeen) do if type(id) ~= "string" or v ~= true then db.tipsSeen[id] = nil end end
  if db.lastSeenVersion ~= nil and type(db.lastSeenVersion) ~= "string" then db.lastSeenVersion = nil end
  if db.tourSeen ~= nil and db.tourSeen ~= true then db.tourSeen = nil end
  if db.levelAsked ~= nil and db.levelAsked ~= true then db.levelAsked = nil end   -- Learning or Expert, asked before the tour (1.8.0)
  if db.tipsBaseline ~= nil and db.tipsBaseline ~= true then db.tipsBaseline = nil end
  if type(db.settings) == "table" and type(db.settings.tips) ~= "boolean" then db.settings.tips = true end
  -- Settings that no longer exist (1.3.0: the Mythic Dungeon Tools route switch).
  if type(db.settings) == "table" then db.settings.routePlan = nil end
  -- One report since 1.6.5: the separate verify log is gone (db.lastReport holds the report).
  db.lastVerify = nil
end

function ns:InitDB()
  if type(EnsembleDB) ~= "table" then EnsembleDB = {} end
  local db = EnsembleDB
  local from = tonumber(db.schema) or 0
  if from > ns.SCHEMA_VERSION then
    -- Saved data from a NEWER addon version (user downgraded). Don't migrate backwards;
    -- just fill defaults so this version can run.
    self:Print("Saved data is from a newer Ensemble version; some settings may be ignored.")
  else
    for v = from + 1, ns.SCHEMA_VERSION do
      if MIGRATIONS[v] then
        local ok, err = pcall(MIGRATIONS[v], db)
        if not ok then self:Print("Migration to schema " .. v .. " failed: " .. tostring(err)) end
      end
    end
    db.schema = ns.SCHEMA_VERSION
  end
  Util.MergeDefaults(db, ns.DEFAULTS)
  SanitizeDB(db)
  self.db = db
end

-- What a full reset wipes, in plain words (the /ens reset prompt and Settings > Data say it).
ns.RESET_WIPES = "saved comps, the planner comp, every setting, run history, saved players and reserved slots, boss-card edits, Bloodlust timing, boss order, your trash changes, Fill group musts, the tips you've seen and the error log"

function ns:ResetDB()
  EnsembleDB = Util.DeepCopy(ns.DEFAULTS)
  self.db = EnsembleDB
  -- What's new stays seen (a reset isn't an update); the tour and tips start over.
  if ns.WhatsNew and ns.WhatsNew.Parse(ns.VERSION) then EnsembleDB.lastSeenVersion = ns.VERSION end
  EnsembleDB.tipsBaseline = true   -- History is empty now, so the first-key tip stays for the next key
  -- Session state that would otherwise outlive the reset: assignments, key levels and the party's
  -- dungeon set by hand, a deleted comp, and the boss window's progress through the current key.
  if ns.Assignments and ns.Assignments.ClearOverrides then ns.Assignments:ClearOverrides() end
  self:ClearKeyLevels()
  self.state.liveDungeon, self.state.deletedComp = "AUTO", nil
  -- The key being recorded is gone with the old data, so History will never finish it:
  -- let go of the roster tracker it held (1.7.2; it kept its events and inspects until /reload).
  if ns.Tracker and ns.Tracker.IsHeldBy and ns.Tracker:IsHeldBy("history") then ns.Tracker:Release("history") end
  local BC = ns.BossCards
  if BC and BC.state then
    BC.state.killed = {}
    if BC.state.dk then BC:Show(BC:Order(BC.state.dk)[1] or 1, "trash") end   -- back to the first boss (saved to the fresh data)
  end
  self:Fire("SETTINGS_CHANGED")
  self:Fire("COMP_CHANGED", "reset")
  self:Fire("DUNGEON_CHANGED")
end

---------------------------------------------------------------------------
-- Runtime state (not saved)
---------------------------------------------------------------------------
ns.state = {
  mode = "builder",     -- "builder" | "live"
  autoDungeon = nil,    -- key detected from the Group Finder listing or the dungeon you're in (live only)
  autoSource = nil,     -- "listing" | "zone" | "listed" (your group was listed for it)
  liveDungeon = "AUTO", -- Live/Applicants pick for this session: "AUTO", "NONE" or a key
  livePickDetected = nil, -- the dungeon that was detected when it was picked (the pick holds until another one is)
  keySig = nil,         -- your keystone and the running key as last seen (ns:CheckKeystoneChange)
  handLevels = {},      -- key levels set by hand: dungeon key or "NONE" -> { level, places } (ns:SetKeyLevel)
}

---------------------------------------------------------------------------
-- Dungeon detection
-- C_MythicPlus.GetOwnedKeystoneChallengeMapID / C_ChallengeMode.GetMapUIInfo confirmed in
-- 12.1.0 (build 69933) by /ens report. C_ChallengeMode.GetActiveChallengeMapID and
-- GetInstanceInfo are long-standing retail APIs; all calls are pcall-guarded.
---------------------------------------------------------------------------
local mapKeyCache = {}
function ns:DungeonFromMapID(mapID)
  if not mapID or mapID == 0 then return nil end
  if mapKeyCache[mapID] ~= nil then return mapKeyCache[mapID] or nil end
  local key = ns.Dungeons:KeyForChallengeMap(mapID)
  if key then return key end
  if C_ChallengeMode and C_ChallengeMode.GetMapUIInfo then
    local ok, name = pcall(C_ChallengeMode.GetMapUIInfo, mapID)
    if ok and name then key = ns.Dungeons:FindKey(name) end
  end
  if key then mapKeyCache[mapID] = key end   -- don't cache misses: map data may not be loaded yet
  return key
end

-- The dungeon of the keystone in your bags, and its level.
function ns:OwnKeystoneDungeon()
  if not (C_MythicPlus and C_MythicPlus.GetOwnedKeystoneChallengeMapID) then return nil end
  local ok, mapID = pcall(C_MythicPlus.GetOwnedKeystoneChallengeMapID)
  if not ok then return nil end
  local key = self:DungeonFromMapID(mapID)
  if not key then return nil end
  local level
  if C_MythicPlus.GetOwnedKeystoneLevel then
    local okL, l = pcall(C_MythicPlus.GetOwnedKeystoneLevel)
    if okL and type(l) == "number" and l > 0 then level = l end
  end
  return key, level
end

-- The instance you're standing in (1.7.2): whether it's a dungeon (nil when the game won't say),
-- whether it's a Mythic Keystone one (difficulty 8), and its Season dungeon by the instance's map
-- and by its name. A key keeps running after you step out of it, and what the game answers for the
-- active key out there isn't documented: ask this first.
function ns:InstanceHere()
  if not GetInstanceInfo then return nil, false end
  local ok, name, instanceType, difficultyID, _, _, _, _, instanceMapID = pcall(GetInstanceInfo)  -- 8th return = instanceID
  if not ok or type(instanceType) ~= "string" then return nil, false end
  if issecretvalue then
    local okS, secret = pcall(issecretvalue, instanceType)
    if not okS or secret then return nil, false end
  end
  if instanceType ~= "party" then return false, false end
  return true, difficultyID == 8, ns.Dungeons:KeyForInstanceMap(instanceMapID), name and ns.Dungeons:FindKey(name) or nil
end

-- The Season dungeon you're standing in: the active key in a keystone instance, else the
-- instance's map or name. nil outside a dungeon, whatever the game still says about a key you
-- stepped out of.
function ns:CurrentInstanceDungeon()
  local inside, keystone, byMap, byName = self:InstanceHere()
  if (keystone or inside == nil) and C_ChallengeMode and C_ChallengeMode.GetActiveChallengeMapID then
    local ok, mapID = pcall(C_ChallengeMode.GetActiveChallengeMapID)
    local key = ok and self:DungeonFromMapID(mapID)
    if key then return key end
  end
  return byMap or byName
end

-- The key that is running right now: dungeon key, level, affix IDs (1.6.5, B1). Inside
-- another player's key the keystone in your bags says nothing about this run, so the level
-- comes from the game's own "active keystone". nil outside a key, when the map isn't a Season
-- dungeon, or when the game hides the values (secret values inside an instance).
-- Outside a dungeon there's none, whatever the game still says about one you stepped out of: a new
-- group you build out there isn't for that key.
function ns:ActiveKey()
  if (self:InstanceHere()) == false then return nil end
  local CM = C_ChallengeMode
  if not (CM and CM.GetActiveChallengeMapID and CM.GetActiveKeystoneInfo) then return nil end
  local function plain(v)
    if v == nil then return nil end
    if issecretvalue then
      local ok, secret = pcall(issecretvalue, v)
      if not ok or secret then return nil end
    end
    return v
  end
  local okM, mapID = pcall(CM.GetActiveChallengeMapID)
  mapID = okM and plain(mapID) or nil
  if type(mapID) ~= "number" or mapID <= 0 then return nil end
  local key = self:DungeonFromMapID(mapID)
  if not key then return nil end
  local okK, level, affixes = pcall(CM.GetActiveKeystoneInfo)
  level = okK and plain(level) or nil
  if type(level) ~= "number" or level <= 0 then return key, nil, nil end
  local ids
  affixes = okK and plain(affixes) or nil
  if type(affixes) == "table" then
    ids = {}
    for _, id in ipairs(affixes) do
      id = plain(id)
      if type(id) == "number" then ids[#ids + 1] = id end
    end
  end
  return key, level, ids
end

-- The level of the key running in `dungeonKey`, or nil.
function ns:ActiveKeyLevel(dungeonKey)
  if not dungeonKey then return nil end
  local key, level = self:ActiveKey()
  if key == dungeonKey then return level end
  return nil
end

---------------------------------------------------------------------------
-- Key level: what the affixes, pick ratings, Fill group and the plan go by. Every reader asks
-- ns:KeyLevel; the only way to change it is ns:SetKeyLevel / ns:ClearKeyLevel.
--
-- A level set by hand belongs to one dungeon and to the place it was set in: "live" (Applicants,
-- and Composition and Plan on your party), "planner" or "dungeons" (the Dungeon tab). It is
-- forgotten when that place moves to another dungeon, picked or detected; when a listing is
-- made or changed, or ends without a group; and when a key starts. So it never reaches a dungeon it wasn't set for,
-- and going back to a dungeon starts from the automatic level again. Session only.
---------------------------------------------------------------------------
ns.KEY_LEVEL_MIN, ns.KEY_LEVEL_MAX = 2, 30
-- What the note beside the level says, by where the level comes from.
ns.KEY_LEVEL_SOURCE = { running = "the running key", hand = "set by hand", keystone = "your keystone" }

-- The level for a dungeon, best answer first: the key running in it (yours or someone else's),
-- the level you set by hand for it, your own keystone when it's for it. nil when none of them
-- knows (the affix list then assumes +10). dungeonKey nil = no dungeon picked.
-- Returns level, the source in words, and its kind ("running" | "hand" | "keystone").
function ns:KeyLevel(dungeonKey)
  local running = self:ActiveKeyLevel(dungeonKey)
  if running then return running, self.KEY_LEVEL_SOURCE.running, "running" end
  local hand = self.state.handLevels[dungeonKey or "NONE"]
  if hand then return hand.level, self.KEY_LEVEL_SOURCE.hand, "hand" end
  if not dungeonKey then return nil end
  local key, level = self:OwnKeystoneDungeon()
  if key == dungeonKey and level then return level, self.KEY_LEVEL_SOURCE.keystone, "keystone" end
  return nil
end

-- The dungeon each place is on right now (nil = none). Read from the game, not from the roster
-- tracker's last answer: that one is empty while nothing holds the tracker. UI.lua adds "dungeons".
ns.keyLevelPlaces = {
  live = function()
    local pick = ns.state.liveDungeon or "AUTO"
    if pick == "NONE" then return nil elseif pick ~= "AUTO" then return pick end
    return (ns.Tracker:DetectDungeon())
  end,
  planner = function() return (ns:GetEffectiveDungeon(false)) end,
}

-- Set the level by hand for a dungeon (nil = no dungeon picked). `place`: where it was set (see
-- above; left out = the window's current mode). Returns false when it changes nothing: not a
-- number, or a key is running in that dungeon and the game gives its level, which always wins.
function ns:SetKeyLevel(dungeonKey, level, place)
  level = tonumber(level)
  if not level or self:ActiveKeyLevel(dungeonKey) then return false end
  if not self.keyLevelPlaces[place] then place = self.state.mode == "live" and "live" or "planner" end
  local at = dungeonKey or "NONE"
  local hand = self.state.handLevels[at] or { places = {} }
  hand.level = math.max(self.KEY_LEVEL_MIN, math.min(self.KEY_LEVEL_MAX, math.floor(level)))
  hand.places[place] = true
  self.state.handLevels[at] = hand
  self:Fire("DUNGEON_CHANGED")
  return true
end

-- Back to the automatic level for a dungeon (nil = no dungeon picked).
function ns:ClearKeyLevel(dungeonKey)
  local at = dungeonKey or "NONE"
  if not self.state.handLevels[at] then return false end
  self.state.handLevels[at] = nil
  self:Fire("DUNGEON_CHANGED")
  return true
end

-- Every level set by hand goes: the listing or the key changed.
function ns:ClearKeyLevels()
  if next(self.state.handLevels) == nil then return false end
  self.state.handLevels = {}
  self:Fire("DUNGEON_CHANGED")
  return true
end

-- Forget the levels whose place is on another dungeon now.
function ns:DropStaleKeyLevels()
  if not self.db then return end
  for at, hand in pairs(self.state.handLevels) do
    for place in pairs(hand.places) do
      local ok, now = pcall(self.keyLevelPlaces[place])
      if ok and (now or "NONE") ~= at then hand.places[place] = nil end
    end
    if next(hand.places) == nil then self.state.handLevels[at] = nil end
  end
end
-- Core's listeners run first, so nothing redraws with a level that no longer counts.
for _, ev in ipairs({ "DUNGEON_CHANGED", "SETTINGS_CHANGED", "BOSS_DUNGEON_ENTERED", "BOSS_DUNGEON_LEFT" }) do
  ns:On(ev, function() ns:DropStaleKeyLevels() end)
end
-- (A listing that ended because your group is full leaves its dungeon, and so its level.)
ns:On("LISTING_CHANGED", function()
  local ok, _, from = pcall(ns.Tracker.DetectDungeon, ns.Tracker)
  if ok and from == "listed" then ns:DropStaleKeyLevels() else ns:ClearKeyLevels() end
end)

-- live: true = Live/Applicants context, false = Builder context, nil = the window's current mode.
local function IsLive(self, live)
  if live == nil then return self.state.mode == "live" end
  return live and true or false
end

-- The dungeon the analysis should use right now, and why:
--   "manual"   - picked in the dropdown (or a loaded saved comp)
--   "auto"     - Live/Applicants: your Group Finder listing, else the dungeon you're in
--                (ns.state.autoSource says which)
--   "keystone" - Builder: the keystone in your bags
-- `live` = true forces live semantics (used by the Group Finder applicant panel, which
-- is live regardless of which tab the main window is on).
function ns:GetEffectiveDungeon(live)
  if not self.db then return nil, nil end
  local auto = self.db.settings.liveAutoDungeon ~= false
  if IsLive(self, live) then
    local pick = self.state.liveDungeon or "AUTO"
    if pick == "NONE" then return nil, "manual" end
    if pick ~= "AUTO" then return pick, "manual" end
    if auto and self.state.autoDungeon then return self.state.autoDungeon, "auto" end
    return nil, nil
  end
  local pick = self.db.selectedDungeon or "AUTO"
  if pick == "NONE" then return nil, "manual" end
  if pick ~= "AUTO" then return pick, "manual" end
  if auto then
    local key = self:OwnKeystoneDungeon()
    if key then return key, "keystone" end
  end
  return nil, nil
end

-- What "AUTO" would resolve to in a context (for the dropdown's Auto entry).
function ns:AutoDungeon(live)
  if self.db.settings.liveAutoDungeon == false then return nil end
  if IsLive(self, live) then return self.state.autoDungeon, self.state.autoSource end
  local key, level = self:OwnKeystoneDungeon()
  return key, key and "keystone", level
end

-- The pick for the current context. `key` = "AUTO", "NONE" or a dungeon key.
-- `live` nil = whichever context the window is in.
function ns:SetManualDungeon(key, live)
  if key ~= "NONE" and key ~= "AUTO" and not (ns.Dungeons and ns.Dungeons.list[key]) then key = "NONE" end
  live = IsLive(self, live)
  if live then
    self.state.liveDungeon = key
    self.state.livePickDetected = key ~= "AUTO" and (self.Tracker:DetectDungeon()) or nil
  else self.db.selectedDungeon = key end
  self:Fire("DUNGEON_CHANGED")
end

function ns:GetDungeonPick(live)
  if IsLive(self, live) then return self.state.liveDungeon or "AUTO" end
  return self.db.selectedDungeon or "AUTO"
end

-- Keystone watcher. When the key in your bags changes dungeon (new key after a run, a reroll),
-- the Builder goes back to following it. Any other change to it (up or down a level, gone), and
-- a key starting or ending, redraws what shows the level (1.7.2; only the dungeon used to count).
local keyWatcher = CreateFrame("Frame")
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "BAG_UPDATE_DELAYED", "CHALLENGE_MODE_START", "CHALLENGE_MODE_COMPLETED",
  "CHALLENGE_MODE_RESET", "CHALLENGE_MODE_MAPS_UPDATE" }) do
  pcall(keyWatcher.RegisterEvent, keyWatcher, ev)
end
function ns:CheckKeystoneChange()
  if not self.db then return end
  local key, level = self:OwnKeystoneDungeon()
  local running, runningLevel = self:ActiveKey()
  local sig = tostring(key) .. "+" .. tostring(level) .. "|" .. tostring(running) .. "+" .. tostring(runningLevel)
  local changed = sig ~= self.state.keySig
  self.state.keySig = sig
  if key and key ~= self.db.lastKeystoneDungeon then
    if self.db.lastKeystoneDungeon then self.db.selectedDungeon = "AUTO" end   -- a NEW key: follow it again
    self.db.lastKeystoneDungeon = key
    changed = true
  end
  if changed then self:Fire("DUNGEON_CHANGED") end
end
keyWatcher:SetScript("OnEvent", function(_, event)
  if event == "CHALLENGE_MODE_START" then ns:ClearKeyLevels() end   -- the running key's own level counts from here
  ns:CheckKeystoneChange()
  if event == "PLAYER_ENTERING_WORLD" or event == "CHALLENGE_MODE_MAPS_UPDATE" then ns:CheckSeason() end
end)

---------------------------------------------------------------------------
-- Season-change warning: the game's current Mythic+ dungeon list (challenge map IDs)
-- against the addon's data. Warns in chat once per distinct change and shows a banner in
-- Dungeon readiness until the data matches again.
---------------------------------------------------------------------------
function ns:CheckSeason()
  if not self.db or not (C_ChallengeMode and C_ChallengeMode.GetMapTable) then return end
  local ok, maps = pcall(C_ChallengeMode.GetMapTable)
  if not ok or type(maps) ~= "table" or #maps == 0 then
    -- Not loaded yet: ask for it; CHALLENGE_MODE_MAPS_UPDATE calls back here.
    -- Throttled so an empty answer can't loop through CHALLENGE_MODE_MAPS_UPDATE.
    local now = GetTime and GetTime() or 0
    if C_MythicPlus and C_MythicPlus.RequestMapInfo and (not self.state.mapRequestAt or now - self.state.mapRequestAt > 30) then
      self.state.mapRequestAt = now
      pcall(C_MythicPlus.RequestMapInfo)
    end
    return
  end
  local DD = ns.Dungeons
  local inGame, newMaps, gone = {}, {}, {}
  for _, id in ipairs(maps) do
    inGame[id] = true
    if not DD:KeyForChallengeMap(id) then
      local okN, name = pcall(C_ChallengeMode.GetMapUIInfo, id)
      newMaps[#newMaps + 1] = (okN and name) or ("map " .. id)
    end
  end
  for _, key in ipairs(DD.order) do
    if not inGame[DD.CHALLENGE_MAP_IDS[key]] then gone[#gone + 1] = DD.list[key].name end
  end
  if #newMaps == 0 and #gone == 0 then
    local was = self.state.seasonMismatch ~= nil
    self.state.seasonMismatch = nil
    self.state.seasonSig = nil
    self.db.seasonWarnedSig = nil
    if was then self:Fire("DUNGEON_CHANGED") end   -- the banner goes
    return
  end
  local sorted = {}
  for i, id in ipairs(maps) do sorted[i] = id end
  table.sort(sorted)
  local sig = table.concat(sorted, ",")
  self.state.seasonMismatch = { newMaps = newMaps, gone = gone }
  if self.db.seasonWarnedSig ~= sig then
    self.db.seasonWarnedSig = sig
    self:Print(self:SeasonWarningText())
  end
  -- Refresh only when the mismatch is new this session or changed: this runs on every
  -- loading screen (1.7.2; it used to redraw the open tab and the finder panel each time).
  if self.state.seasonSig ~= sig then
    self.state.seasonSig = sig
    self:Fire("DUNGEON_CHANGED")
  end
end

function ns:SeasonWarningText()
  local m = self.state.seasonMismatch
  if not m then return nil end
  local parts = {}
  if #m.newMaps > 0 then parts[#parts + 1] = "new in the game: " .. table.concat(m.newMaps, ", ") end
  if #m.gone > 0 then parts[#parts + 1] = "no longer in rotation: " .. table.concat(m.gone, ", ") end
  return "The Mythic+ dungeon list has changed (" .. table.concat(parts, "; ")
    .. "). Dungeon checks may be out of date until the addon's data is updated."
end

---------------------------------------------------------------------------
-- Share strings (export/import a comp). Plain-text and versioned, in the spirit of a
-- WeakAuras import string but human-readable:  ENS1:<name>:<dungeonKey>:<5 specIDs>:<checksum>
---------------------------------------------------------------------------
local Share = {}
ns.Share = Share

local function Checksum(s)
  local sum = 0
  for i = 1, #s do sum = (sum * 31 + s:byte(i)) % 999983 end
  return sum
end

-- A comp name as it may be shown or saved: no UI escape codes ("|" starts textures, links and
-- colors), no field separator, no line breaks, at most NAME_MAX characters. A pasted string
-- comes from anywhere (Discord, a website), so Decode cleans its name the same way (1.7.2).
Share.NAME_MAX = 40
function Share.CleanName(name)
  name = Util.Trim((tostring(name or ""):gsub("[:|%c]", " ")))
  if #name > Share.NAME_MAX then
    -- Cut at NAME_MAX characters, never inside one (names can hold accented letters).
    local out, n = {}, 0
    for ch in name:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
      n = n + 1
      if n > Share.NAME_MAX then break end
      out[n] = ch
    end
    name = Util.Trim(table.concat(out))
  end
  return name
end

function Share.Encode(name, slots, dungeonKey)
  name = Share.CleanName(name)
  if name == "" then name = "Comp" end
  local ids = {}
  for i = 1, ns.NUM_SLOTS do ids[i] = tostring(tonumber(slots and slots[i]) or 0) end
  local body = string.format("ENS1:%s:%s:%s", name, dungeonKey or "NONE", table.concat(ids, ","))
  return body .. ":" .. Checksum(body)
end

-- Returns { name, slots, dungeon } or nil, errorMessage
function Share.Decode(str)
  str = Util.Trim(str or "")
  local body, sum = str:match("^(ENS1:.*):(%d+)$")
  if not body then return nil, "Not an Ensemble share string." end
  if Checksum(body) ~= tonumber(sum) then return nil, "String is damaged (checksum mismatch)." end
  local name, dungeon, idList = body:match("^ENS1:(.-):([%w_]+):([%d,]+)$")
  if not name then return nil, "Malformed string." end
  local slots, i = {}, 0
  for id in idList:gmatch("%d+") do
    i = i + 1
    local n = tonumber(id)
    if i <= ns.NUM_SLOTS then slots[i] = (ns.UD and ns.UD:GetSpec(n)) and n or 0 end
  end
  for s = i + 1, ns.NUM_SLOTS do slots[s] = 0 end
  if dungeon ~= "NONE" and not (ns.Dungeons and ns.Dungeons.list[dungeon]) then dungeon = "NONE" end
  name = Share.CleanName(name)
  return { name = name ~= "" and name or "Imported", slots = slots, dungeon = dungeon }
end

---------------------------------------------------------------------------
-- Boot
---------------------------------------------------------------------------
local boot = CreateFrame("Frame")
boot:RegisterEvent("ADDON_LOADED")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self, event, arg1)
  if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
    ns:InitDB()
    self:UnregisterEvent("ADDON_LOADED")
    ns:Fire("DB_READY")
  elseif event == "PLAYER_LOGIN" then
    self:UnregisterEvent("PLAYER_LOGIN")
    ns:Fire("LOGIN")
  end
end)

---------------------------------------------------------------------------
-- Recent activity (1.6.5): the addon's last few events, for /ens report
---------------------------------------------------------------------------
-- A session-only ring buffer (never saved) of what the addon did just before a report was
-- built: tab changes, a listing made or ended, group and applicant counts, key start and end,
-- boss kills and wipes, Fill plan changes, invites sent, planner / party switches. Counts,
-- specs and dungeon names only: callers never pass a player's name.
local Activity = { list = {}, MAX = 25 }
ns.Activity = Activity
function Activity:Log(kind, text)
  kind, text = tostring(kind or "?"), tostring(text or "")
  local now = GetTime and GetTime() or 0
  local last = self.list[#self.list]
  if last and last.kind == kind and last.text == text then
    last.t, last.n = now, (last.n or 1) + 1   -- the same thing again: count it, don't fill the list
    return
  end
  self.list[#self.list + 1] = { t = now, kind = kind, text = text }
  while #self.list > self.MAX do table.remove(self.list, 1) end
end
-- Newest first: "  12s ago  tab: plan".
function Activity:Lines()
  local out = {}
  local now = GetTime and GetTime() or 0
  for i = #self.list, 1, -1 do
    local e = self.list[i]
    local ago = math.max(0, math.floor(now - e.t + 0.5))
    local when = ago >= 3600 and string.format("%dh %02dm ago", math.floor(ago / 3600), math.floor(ago % 3600 / 60))
      or ago >= 60 and string.format("%dm %02ds ago", math.floor(ago / 60), ago % 60) or (ago .. "s ago")
    out[#out + 1] = string.format("  %s  %s%s%s", when, e.kind, e.text ~= "" and (": " .. e.text) or "", e.n and (" (x" .. e.n .. ")") or "")
  end
  return out
end
function Activity:Clear() self.list = {} end
-- Group and applicant counts, whenever the roster the windows see changes.
ns:On("LIVE_ROSTER_CHANGED", function()
  local T = ns.Tracker
  if not T then return end
  local apps = 0
  local ok, groups = pcall(T.GetApplicantGroups, T)
  if ok and type(groups) == "table" then apps = #groups end
  local sig = #(T.members or {}) .. "/" .. apps .. "/" .. (T.hosting and "h" or "-")
  if sig == Activity.rosterSig then return end
  Activity.rosterSig = sig
  Activity:Log("group", string.format("%d in the group, %d application%s%s", #(T.members or {}), apps, apps == 1 and "" or "s",
    T.hosting and ", hosting" or ""))
end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
-- Only what has no button in the window, or must work when the window can't help: everything
-- else (tabs, planner or party, dungeon, lock, text size, panel, glossary, sources, tour, best key,
-- boss window) is done in the interface.
local HELP = {
  "/ens - open or close the window",
  "/ens minimap - show or hide the minimap button",
  "/ens report - check the addon against your game and build a report to copy (what you were doing, problems found, recent errors)",
  "/ens report season - the game's dungeon pool, bosses, ability IDs and affixes (for updates)",
  "/ens reset confirm - wipe all Ensemble data: " .. ns.RESET_WIPES,
  "/ens help - this list",
}
ns.SLASH_HELP = HELP

SLASH_ENSEMBLE1 = "/ens"
SlashCmdList["ENSEMBLE"] = function(msg)
  if not ns.db then return end
  local cmd, rest = Util.Trim(msg or ""):match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()
  if cmd == "" then
    if ns.UI then ns.UI:Toggle() end
  elseif cmd == "minimap" then
    ns.db.settings.minimap.hide = not ns.db.settings.minimap.hide
    ns:Fire("SETTINGS_CHANGED")
  elseif cmd == "report" then
    -- One command (1.6.5): the checks that used to be /ens report are part of the report.
    if rest:lower() == "season" then
      if ns.Verify then ns.Verify:RunSeason() end
    elseif ns.Report then ns.Report:Run() end
  elseif cmd == "reset" then
    if rest:lower() == "confirm" then
      ns:ResetDB(); ns:Print("All Ensemble data reset.")
    else
      ns:Print("This wipes " .. ns.RESET_WIPES .. ". It can't be undone. Type |cffffff00/ens reset confirm|r to proceed.")
    end
  else
    for i = 1, #HELP do ns:Print(HELP[i]) end
  end
end

---------------------------------------------------------------------------
-- Addon Compartment (the addon drop-down on the minimap cluster, 10.1+).
-- These names are referenced from the .toc, so they must be globals.
---------------------------------------------------------------------------
function Ensemble_OnAddonCompartmentClick(_, button)
  if not ns.UI then return end
  if button == "RightButton" then ns.UI:Show("settings") else ns.UI:Toggle() end
end

function Ensemble_OnAddonCompartmentEnter(_, menuButtonFrame)
  if not GameTooltip then return end
  GameTooltip:SetOwner(menuButtonFrame or UIParent, "ANCHOR_LEFT")
  -- Same header as the minimap tooltip: name in white, subtitle in the accent color.
  local UI = ns.UI
  GameTooltip:AddLine((UI and UI.NAME) or "Ensemble", 1, 1, 1)
  local acc = UI and UI.Kit and UI.Kit.C and UI.Kit.C.accent
  if UI and UI.SUBTITLE then
    if acc then GameTooltip:AddLine(UI.SUBTITLE, acc[1], acc[2], acc[3])
    else GameTooltip:AddLine(UI.SUBTITLE, 0.49, 0.72, 1) end
  end
  GameTooltip:AddLine("Left-click: toggle window", 1, 1, 1)
  GameTooltip:AddLine("Right-click: settings", 1, 1, 1)
  GameTooltip:Show()
end

function Ensemble_OnAddonCompartmentLeave()
  if GameTooltip then GameTooltip:Hide() end
end
