-- Ensemble / Verify.lua
-- The checks behind /ens report (1.6.5: /ens verify was folded into it): in the live client,
-- everything the addon could not confirm at build time (12.1 API availability, spec IDs, spell
-- IDs, dungeon list, Group Finder data). Read-only: it changes nothing.
--   Verify:Build()   every check as one line (the full list; tests and the report read it)
--   Verify:Report()  the same checks consolidated for the report: every FAIL and WARN as a
--                    problem, a check that only confirms something exists folded into its
--                    section's count, a line kept when it carries a value someone would compare,
--                    a part that doesn't apply right now as one "not checked" line
--   /ens report season (Verify:RunSeason): the season-update dump, unchanged.

local _, ns = ...

local Verify = {}
ns.Verify = Verify

-- A table field that may hold a player's name (search-result member info): verify output is
-- pasted in public, so its value is never printed. Spec and class names are kept.
function Verify.IsNameField(k)
  local l = tostring(k):lower()
  return l:find("name", 1, true) ~= nil and not (l:find("spec", 1, true) or l:find("class", 1, true)
    or l:find("activity", 1, true) or l:find("map", 1, true) or l:find("zone", 1, true))
end

-- A class, spec or role as the game writes it: the only text from another player's data that a
-- report may show.
local function KitWord(s)
  if s == "" or s == "TANK" or s == "HEALER" or s == "DAMAGER" or s == "NONE" then return true end
  for classFile, c in pairs(ns.UD.classes) do
    if s == classFile or s == c.name or s == ns.UD:ClassName(classFile) then return true end
  end
  for id, p in pairs(ns.UD.specs) do
    if s == p.name or s == ns.UD:SpecName(id) then return true end
  end
  return false
end

-- One value of another player's data (an applicant, a listing's member) for a line that's pasted
-- in public. Numbers and yes/no print as they are; text prints only when it's a class, a spec or
-- a role (by its field name `k`, or by the text itself). A name, a listing title, a note or a
-- comment never prints, whatever field a later patch puts it in.
function Verify.SafeValue(v, k)
  if v ~= nil and issecretvalue then
    local ok, secret = pcall(issecretvalue, v)
    if not ok or secret then return "<hidden>" end
  end
  local t = type(v)
  if t == "nil" or t == "number" or t == "boolean" then return tostring(v) end
  if t ~= "string" then return "<" .. t .. ">" end
  if k ~= nil then
    if Verify.IsNameField(k) then return "<name>" end
    local l = tostring(k):lower()
    if l:find("spec", 1, true) or l:find("class", 1, true) or l:find("role", 1, true) then return v end
  end
  return KitWord(v) and v or "<text>"
end

local lines, counts, sections
local function Util_Count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- status: OK, WARN, FAIL, INFO, or SKIP (a part that doesn't apply right now: "not hosting, not
-- checked"; never a problem). fold (OK lines only): true or a number = this line only confirms
-- that something exists, so the report counts it (as that many) instead of printing it; false =
-- always printed; nil = decided by Verify.Folds.
local function Add(status, text, fold)
  -- One value the game hides (a secret) makes the whole line one, and reading that would lose the
  -- report: say so instead.
  if ns.ListingFit.Hidden(text) then text = "(hidden by the game right now)" end
  counts[status] = (counts[status] or 0) + 1
  lines[#lines + 1] = string.format("[%s] %s", status, text)
  local sec = sections[#sections]
  if sec then sec.items[#sec.items + 1] = { status = status, text = text, fold = fold } end
end
-- word: what the folded checks of this section are called in the report ("present", "matched").
local function Section(title, word)
  lines[#lines + 1] = ""
  lines[#lines + 1] = "== " .. title .. " =="
  sections[#sections + 1] = { title = title, word = word or "present", items = {} }
end
local function Note(text)
  if ns.ListingFit.Hidden(text) then text = "(hidden by the game right now)" end
  lines[#lines + 1] = "      " .. text
  local sec = sections[#sections]
  if sec then sec.items[#sec.items + 1] = { status = "NOTE", text = text } end
end

-- An OK line with nothing to compare (no number, no "label: value") only says "it's there".
function Verify.Folds(item)
  if item.status ~= "OK" then return false end
  if item.fold ~= nil then return item.fold and true or false end
  return not (item.text:find("%d") or item.text:find(": ", 1, true))
end

-- Resolve "C_Spell.GetSpellInfo" style paths without erroring.
local function Lookup(path)
  local cur = _G
  for part in path:gmatch("[^%.]+") do
    if type(cur) ~= "table" and type(cur) ~= "userdata" then return nil end
    local ok, v = pcall(function() return cur[part] end)
    if not ok then return nil end
    cur = v
    if cur == nil then return nil end
  end
  return cur
end

-- Run a check; a Lua error inside it becomes a FAIL line instead of breaking the report.
local function Try(label, fn)
  local ok, err = pcall(fn)
  if not ok then Add("FAIL", label .. ": error - " .. tostring(err)) end
end

local function SpellName(id)
  if C_Spell and C_Spell.GetSpellInfo then
    local ok, info = pcall(C_Spell.GetSpellInfo, id)
    if ok and type(info) == "table" then return info.name end
  end
  return nil
end
local function SpellExists(id)
  if C_Spell and C_Spell.DoesSpellExist then
    local ok, v = pcall(C_Spell.DoesSpellExist, id)
    return ok and v and true or false
  end
  return SpellName(id) ~= nil
end

---------------------------------------------------------------------------
-- Checks
---------------------------------------------------------------------------
-- An entry that is a list: the new name first, then the one it replaces; either will do.
local API_FUNCTIONS = {
  -- spec detection
  "C_SpecializationInfo.GetSpecialization", "C_SpecializationInfo.GetSpecializationInfo",
  "GetSpecializationInfoByID", { "C_SpecializationInfo.GetInspectSpecialization", "GetInspectSpecialization" },
  "NotifyInspect", "CanInspect", "ClearInspectPlayer",
  "GetSpecializationInfoForClassID", "GetNumSpecializationsForClassID",
  -- group finder
  "C_LFGList.HasActiveEntryInfo", "C_LFGList.GetActiveEntryInfo", "C_LFGList.GetActivityInfoTable",
  "C_LFGList.GetApplicants", "C_LFGList.GetApplicantInfo", "C_LFGList.GetApplicantMemberInfo", "C_LFGList.InviteApplicant",
  -- keystone / dungeon icons
  "C_MythicPlus.GetOwnedKeystoneChallengeMapID", "C_MythicPlus.GetOwnedKeystoneLevel",
  "C_ChallengeMode.GetMapTable", "C_ChallengeMode.GetMapUIInfo",
  "C_ChallengeMode.GetActiveChallengeMapID", "GetInstanceInfo",
  "C_Timer.NewTicker", "hooksecurefunc",
  "C_MythicPlus.GetCurrentAffixes", "C_ChallengeMode.GetAffixInfo", "C_MythicPlus.RequestCurrentAffixes",
  "C_ChallengeMode.GetActiveKeystoneInfo", "C_ChallengeMode.GetDeathCount",
  -- icons / tooltips / links
  "C_Spell.GetSpellInfo", "C_Spell.GetSpellTexture", "C_Spell.DoesSpellExist", "C_Spell.GetSpellLink",
  "C_Item.GetItemIconByID", "ChatEdit_InsertLink",
  -- misc
  "C_ClassColor.GetClassColor", "C_AddOns.GetAddOnMetadata", "UnitGroupRolesAssigned",
  "ColorPickerFrame.SetupColorPickerAndShow",
}

local function CheckAPIs()
  Section("Client functions")
  local missing = 0
  for _, path in ipairs(API_FUNCTIONS) do
    local names = type(path) == "table" and path or { path }
    local found = false
    for _, name in ipairs(names) do found = found or type(Lookup(name)) == "function" end
    if not found then
      Add("FAIL", "missing: " .. table.concat(names, " / ")); missing = missing + 1
    end
  end
  if missing == 0 then Add("OK", #API_FUNCTIONS .. " functions present", #API_FUNCTIONS)
  elseif missing < #API_FUNCTIONS then Add("OK", (#API_FUNCTIONS - missing) .. " of " .. #API_FUNCTIONS .. " functions present", #API_FUNCTIONS - missing) end

  -- Widget methods the UI relies on.
  local f = CreateFrame("Frame")
  Add(f.SetHyperlinksEnabled and "OK" or "FAIL", "Frame:SetHyperlinksEnabled (hover tooltips on ability links)")
  local t = f:CreateTexture()
  Add(t.SetRotation and "OK" or "WARN", "Texture:SetRotation (dropdown chevron)")
  local okSlider, sl = pcall(CreateFrame, "Slider", nil, f)
  Add(okSlider and sl and sl.SetObeyStepOnDrag and "OK" or "WARN", "Slider:SetObeyStepOnDrag (scale slider)")
  local okCS, cs = pcall(CreateFrame, "ColorSelect", nil, f)
  Add(okCS and cs and cs.SetColorWheelTexture and "OK" or "WARN",
    "ColorSelect widget (embedded color wheel; otherwise the Blizzard picker button is used)")
  Add(GameTooltip and GameTooltip.SetSpellByID and "OK" or "FAIL", "GameTooltip:SetSpellByID")
  Add(type(LFGListApplicantMember_OnEnter) == "function" and "OK" or "WARN",
    "LFGListApplicantMember_OnEnter (fit ratings in Group Finder tooltips) "
    .. (type(LFGListApplicantMember_OnEnter) == "function" and "found" or "not found (it loads with the Group Finder: open it once)"))
  local hasSettings = Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory
  Add(hasSettings and "OK" or "WARN", "Blizzard Options > AddOns entry (Settings.RegisterCanvasLayoutCategory) "
    .. (hasSettings and ((ns.UI and ns.UI.blizzCategory) and "registered" or "available, not registered") or "not available"))
  Add(PVEFrame and "OK" or "WARN", "PVEFrame (Group Finder window) " .. (PVEFrame and "found" or "not loaded yet (open the Group Finder once)"))
  f:Hide()

  -- Events (RegisterEvent errors on unknown names).
  local probe = CreateFrame("Frame")
  local bad = {}
  -- Every game event any module registers (keep in step when adding one).
  local EVENTS = { "GROUP_ROSTER_UPDATE", "PLAYER_SPECIALIZATION_CHANGED", "INSPECT_READY",
                   "LFG_LIST_ACTIVE_ENTRY_UPDATE", "LFG_LIST_APPLICANT_LIST_UPDATED",
                   "LFG_LIST_APPLICANT_UPDATED", "LFG_LIST_SEARCH_RESULTS_RECEIVED", "PLAYER_ENTERING_WORLD",
                   "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "ZONE_CHANGED_NEW_AREA",
                   "CHALLENGE_MODE_START", "CHALLENGE_MODE_COMPLETED",
                   "CHALLENGE_MODE_MAPS_UPDATE", "BAG_UPDATE_DELAYED", "MYTHIC_PLUS_CURRENT_AFFIX_UPDATE",
                   "TRAIT_CONFIG_UPDATED", "ENCOUNTER_START", "ENCOUNTER_END", "SCENARIO_CRITERIA_UPDATE",
                   "LFG_LIST_SEARCH_RESULT_UPDATED", "CHALLENGE_MODE_DEATH_COUNT_UPDATED",
                   "INSTANCE_ABANDON_VOTE_FINISHED", "GROUP_LEFT" }
  for _, ev in ipairs(EVENTS) do
    if not pcall(probe.RegisterEvent, probe, ev) then bad[#bad + 1] = ev end
  end
  probe:UnregisterAllEvents()
  if #bad == 0 then Add("OK", "all " .. #EVENTS .. " game events the addon uses accepted", #EVENTS)
  else Add("FAIL", "unknown events: " .. table.concat(bad, ", ")) end

  -- "Post gaps to party chat"
  local cs = (C_ChatInfo and C_ChatInfo.SendChatMessage and "C_ChatInfo.SendChatMessage")
    or (SendChatMessage and "SendChatMessage") or nil
  Add(cs and "OK" or "FAIL", "chat send for 'Post gaps': " .. (cs or "no SendChatMessage found"))

  -- Functions the addon guards and can do without, and what each one missing costs.
  local OPTIONAL = {
    { { "C_ChallengeMode.GetOverallDungeonScore" }, "the Sign Up line leaves out your Mythic+ rating" },
    { { "IsPlayerSpell", "C_SpellBook.IsSpellKnown" }, "your talents can't be read: \"What you'd add\" counts every talent ability as maybe" },
    { { "C_ChatInfo.InChatMessagingLockdown" }, "the addon can't tell when chat is locked: a blocked post fails instead of opening the copy window" },
    { { "UnitIsGroupLeader" }, "the Invite buttons can't check that you lead the group (the game still refuses an invite you can't make)" },
    { { "UnitIsGroupAssistant" }, "an assistant's Invite buttons stay disabled; only the leader can invite from the addon" },
    { { "C_MythicPlus.RequestMapInfo" }, "the season's dungeon list isn't requested: the season-change check waits until the game loads it" },
  }
  for _, o in ipairs(OPTIONAL) do
    local found
    for _, path in ipairs(o[1]) do if type(Lookup(path)) == "function" then found = path; break end end
    if found then Add("OK", found .. " present")
    else Add("WARN", table.concat(o[1], " / ") .. " missing: " .. o[2]) end
  end

  -- Midnight secret values (only relevant inside instances / combat).
  local isSecret = Lookup("issecretvalue")
  if type(isSecret) == "function" then
    local _, cls = UnitClass("player")
    Add(isSecret(cls) and "WARN" or "OK", "UnitClass('player') " .. (isSecret(cls) and "is a secret value here" or "readable (not secret)"))
    -- #13: the hint is only useful outside an instance (inside a key it's already that run).
    local inInstance = false
    if type(IsInInstance) == "function" then
      local okI, inside = pcall(IsInInstance)
      inInstance = okI and inside and true or false
    end
    if not inInstance then Add("SKIP", "party units inside a key: not in an instance, not checked") end
    if IsInGroup and IsInGroup() and UnitExists("party1") then
      local _, pcls = UnitClass("party1")
      local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned("party1")
      Add((isSecret(pcls) or isSecret(role)) and "WARN" or "OK", "party1 class/role " ..
        ((isSecret(pcls) or isSecret(role)) and "secret in this context" or "readable"))
    end
  else
    Add("OK", "issecretvalue not present (no secret-value checks needed in this context)")
  end
  local R = ns.Report
  if R then
    local BG = rawget(_G, "BugGrabber")
    if R.captureActive then
      Add("OK", "error capture for /ens report active", true)
    elseif type(BG) == "table" and type(BG.GetDB) == "function" then
      Add("OK", "BugGrabber handles Lua errors: /ens report includes its errors from this addon")
    else
      Add("INFO", "error capture not active (another addon owns the error handler, or the client refused): the report has no error list")
    end
  end
end

local function CheckSpecs()
  Section("Specs")
  local UD = ns.UD
  local my = ns.API.GetPlayerSpecID()
  local _, myClass = UnitClass("player")
  Add(my and UD:GetSpec(my) and "OK" or "FAIL", string.format("your spec: %s (%s) %s", tostring(my), tostring(myClass),
    my and UD:GetSpec(my) and UD:GetSpec(my).name or "- not in the addon's spec table"))

  -- Every spec the addon knows, checked against the client.
  local wrong = {}
  local okCount = 0
  for id, p in pairs(UD.specs) do
    local okInfo, cid, name, _, _, role, classFile = pcall(GetSpecializationInfoByID, id)
    if not okInfo or not cid then
      wrong[#wrong + 1] = string.format("%d (%s %s): unknown to the client", id, p.name, p.class)
    elseif classFile ~= p.class or role ~= p.role then
      wrong[#wrong + 1] = string.format("%d: client says %s %s / %s, addon has %s %s / %s", id, tostring(name),
        tostring(classFile), tostring(role), p.name, p.class, p.role)
    else
      okCount = okCount + 1
    end
  end
  table.sort(wrong)
  for _, w in ipairs(wrong) do Add("FAIL", "spec " .. w) end
  Add(#wrong == 0 and "OK" or "WARN", okCount .. " spec IDs match the client")

  -- Specs the client has that the addon doesn't (e.g. the real Devourer ID).
  if GetNumClasses and GetSpecializationInfoForClassID and GetNumSpecializationsForClassID then
    local extra = {}
    for classID = 1, GetNumClasses() do
      local okN, n = pcall(GetNumSpecializationsForClassID, classID)
      for i = 1, (okN and n or 0) do
        local okS, sid, sname = pcall(GetSpecializationInfoForClassID, classID, i)
        if okS and sid and not UD.specs[sid] then
          local _, cf = GetClassInfo(classID)
          extra[#extra + 1] = string.format("%d = %s %s", sid, tostring(sname), tostring(cf))
        end
      end
    end
    if #extra == 0 then Add("OK", "no client specs missing from the addon")
    else for _, e in ipairs(extra) do Add("FAIL", "client spec not in addon: " .. e) end end
  end
end

local function CheckSpellTable(label, tbl, nameCheck)
  local missing, renamed, ok = {}, {}, 0
  local loc = GetLocale and GetLocale() or ""
  local english = (loc == "enUS" or loc == "enGB")
  for name, id in pairs(tbl) do
    if not id or id == 0 then
      missing[#missing + 1] = name .. " (no ID)"
    elseif not SpellExists(id) then
      missing[#missing + 1] = name .. " = " .. id
    else
      local real = SpellName(id)
      -- "Light Bolt (Radiant Spellsower)": the caster is ours, not part of the spell's name.
      local bare = name:gsub("%s*%(.-%)$", "")
      if nameCheck and english and real and real:lower() ~= bare:lower() then
        renamed[#renamed + 1] = string.format("%s = %d is \"%s\" in game", name, id, real)
      else
        ok = ok + 1
      end
    end
  end
  table.sort(missing); table.sort(renamed)
  for _, m in ipairs(missing) do Add("FAIL", label .. " spell not found: " .. m) end
  for _, r in ipairs(renamed) do Add("WARN", label .. " name differs: " .. r) end
  Add(#missing == 0 and "OK" or "WARN", string.format("%s spells: %d OK, %d missing, %d name differences", label, ok, #missing, #renamed))
end

local function CheckSpells()
  Section("Spell IDs (icons and tooltips)")
  CheckSpellTable("class", ns.UD.SPELL_IDS, true)
  for specID, ids in pairs(ns.UD.SPEC_SPELL_IDS) do CheckSpellTable(ns.UD:SpecName(specID), ids, true) end
  local buffs = {}
  for _, b in ipairs(ns.UD.BUFFS) do buffs[b.name] = b.spell end
  CheckSpellTable("raid buff", buffs, false)  -- buff names differ from cast names (e.g. Skyfury)
  CheckSpellTable("dungeon", ns.Dungeons.SPELL_IDS, true)
  for _, key in ipairs(ns.Dungeons.order) do
    local d = ns.Dungeons.list[key]
    if d.spellIds then CheckSpellTable(d.name, d.spellIds, true) end
  end
end

---------------------------------------------------------------------------
-- Your cooldowns (1.8.0): the kick, dispel, purge and soothe cooldowns the plan counts with
-- (UD:Cooldown) against the game's, for the abilities you know. Two numbers from the client:
--   GetSpellBaseCooldown(spellID) -> cooldown, global cooldown (ms), "unmodified" (Warcraft Wiki,
--     listed for 12.1.7 with no secret mark): the spell's own value, which is what the addon's
--     table holds. 0 for a spell on charges.
--   C_TooltipInfo.GetSpellByID(spellID, isPet) -> the tooltip's lines, one of them "15 sec
--     cooldown": what you have now, talents, haste and your spec's own value included. Read
--     through the game's own SPELL_RECAST_TIME_* texts, so in any language.
--   For charges, C_Spell.GetSpellCharges(spellID).cooldownDuration (0 while nothing recharges).
-- C_Spell.GetSpellCooldown isn't used: its duration is 0 unless the spell is on cooldown, and it's
-- hidden in combat, encounters and keys.
-- Neither number alone settles it (a talent shortens the tooltip's, a spec's own value may not be
-- in the base), so one that agrees is enough, and a difference a talent could explain is
-- "couldn't check", never a warning. Not confirmed in game yet.
---------------------------------------------------------------------------
-- A number the game gave, or nil and why not.
local function PlainNumber(v)
  if v ~= nil and issecretvalue then
    local ok, secret = pcall(issecretvalue, v)
    if not ok or secret then return nil, "hidden right now" end
  end
  if type(v) ~= "number" then return nil, "not given" end
  return v
end

-- "%.3g sec cooldown" -> "^([%d%.,]+) sec cooldown$"
local RECAST = {
  { "SPELL_RECAST_TIME_SEC", 1, "%.3g sec cooldown" }, { "SPELL_RECAST_TIME_MIN", 60, "%.3g min cooldown" },
  { "SPELL_RECAST_TIME_CHARGES_SEC", 1, "%.3g sec recharge" }, { "SPELL_RECAST_TIME_CHARGES_MIN", 60, "%.3g min recharge" },
}
local function TooltipCooldown(id, isPet)
  local get = Lookup("C_TooltipInfo.GetSpellByID")
  if not get then return nil end
  local ok, data = pcall(get, id, isPet or nil)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
  for _, line in ipairs(data.lines) do
    for _, field in ipairs({ "rightText", "leftText" }) do
      local text = line[field]
      local secret = false
      if text ~= nil and issecretvalue then
        local okS, is = pcall(issecretvalue, text)
        secret = not okS or is
      end
      if not secret and type(text) == "string" then
        text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        for _, r in ipairs(RECAST) do
          local form = type(_G[r[1]]) == "string" and _G[r[1]] or r[3]
          local a, b = form:find("%%[%d%$%.]*%a")
          if a then
            local function lit(t) return (t:gsub("%p", "%%%0")) end
            local n = text:match("^%s*" .. lit(form:sub(1, a - 1)) .. "([%d%.,]+)" .. lit(form:sub(b + 1)) .. "%s*$")
            n = n and tonumber((n:gsub(",", ".")))
            if n then return n * r[2] end
          end
        end
      end
    end
  end
  return nil
end

-- What the addon's number is worth. ours: UD:Cooldown's; base: the spell's own; now: what you have
-- right now (either may be nil); own: the addon keeps this number for your spec alone.
-- Returns "match", "differs" or "unknown", and why it's unknown.
function Verify.CompareCooldown(ours, base, now, own)
  local function same(a) return a ~= nil and math.abs(a - ours) < 0.5 end
  if same(now) then return "match" end
  -- Longer than the addon counts on: nothing in the table's terms explains it.
  if now and now > ours then return "differs" end
  if same(base) then return "match" end   -- now is unread, or shorter: a talent, haste
  if base == nil then return "unknown", now and string.format("%g s now, which a talent could explain", now) or nil end
  if own and now == nil then return "unknown", string.format("the spell's own is %g s, and your spec's can't be read", base) end
  return "differs"
end

local COOLDOWN_KEYS = { "interrupt", "dispel_magic", "dispel_curse", "dispel_poison", "dispel_disease", "dispel_bleed", "purge", "soothe" }
local function CheckCooldowns()
  Section("Your cooldowns", "match the game")
  local UD = ns.UD
  local specID = ns.API.GetPlayerSpecID()
  local p = UD:GetSpec(specID)
  if not p then Add("SKIP", "Your cooldowns: your spec isn't known, not checked"); return end
  local function known(id, pet)
    if not pet then return ns.ListingFit.KnowsSpell(id) end
    local bank = Lookup("Enum.SpellBookSpellBank.Pet")
    local fn = Lookup("C_SpellBook.IsSpellKnown")
    local ok, yes
    if fn and bank then ok, yes = pcall(fn, id, bank)
    elseif IsSpellKnown then ok, yes = pcall(IsSpellKnown, id, true) end
    if ok then return yes and true or false end
    return nil
  end
  local matched, unknown, missing, seen = 0, {}, {}, {}
  for _, key in ipairs(COOLDOWN_KEYS) do
    for _, e in ipairs(p.caps[key] or {}) do
      -- "Improved Purify" is Purify's cooldown.
      local name = UD.COOLDOWN_GROUP[e.name] or e.name
      local id = UD:SpellID(name, specID)
      if id and not seen[id] then
        seen[id] = true
        local ours = UD:Cooldown(e.name, key, specID)
        local label = string.format("%s (%d)", name, id)
        local okK, has = pcall(known, id, e.pet)
        if okK and has == nil then unknown[#unknown + 1] = label .. ": the game doesn't say if you know it"
        elseif not (okK and has) then missing[#missing + 1] = name
        else
          local base, why
          if type(GetSpellBaseCooldown) == "function" then
            local ok, ms = pcall(GetSpellBaseCooldown, id)
            if ok then base, why = PlainNumber(ms) else why = "refused" end
          else why = "GetSpellBaseCooldown isn't there" end
          base = base and base / 1000
          local okT, now = pcall(TooltipCooldown, id, e.pet)
          if not okT then now = nil end
          local get = Lookup("C_Spell.GetSpellCharges")
          local okC, charges = false, nil
          if get then okC, charges = pcall(get, id) end
          local onCharges = okC and type(charges) == "table" and (PlainNumber(charges.maxCharges) or 0) > 1
          if onCharges then
            now = now or PlainNumber(charges.cooldownDuration)
            if now == 0 then now = nil end
            why = "on charges"
          end
          -- 0 is a real answer only for an ability the addon also has at 0.
          if base == 0 and (ours > 0 or onCharges) then base, why = nil, why or "the game says 0" end
          local verdict, reason = Verify.CompareCooldown(ours, base, now, (UD.SPEC_COOLDOWNS[specID] or {})[e.name] ~= nil)
          if verdict == "match" then matched = matched + 1
          elseif verdict == "unknown" then unknown[#unknown + 1] = label .. ": " .. (reason or why or "not given")
          else
            local theirs = {}
            if now then theirs[#theirs + 1] = string.format("%g s for you now", now) end
            if base then theirs[#theirs + 1] = string.format("%g s without talents", base) end
            Add("WARN", string.format("%s: the addon has %g s, the game %s", label, ours, table.concat(theirs, ", ")))
          end
        end
      end
    end
  end
  if matched > 0 then Add("OK", string.format("%d cooldown%s the plan counts on match the game", matched, matched == 1 and "" or "s"), matched) end
  if #unknown > 0 then Add("INFO", "couldn't check " .. table.concat(unknown, "; ")) end
  if #missing > 0 then Add("INFO", "not checked, you don't know them right now: " .. table.concat(missing, ", ")) end
end

local function CheckDungeons()
  Section("Dungeons", "matched")
  local DD = ns.Dungeons
  if not (C_ChallengeMode and C_ChallengeMode.GetMapTable) then
    Add("FAIL", "C_ChallengeMode.GetMapTable missing: no dungeon icons"); return
  end
  local ok, maps = pcall(C_ChallengeMode.GetMapTable)
  if not ok or type(maps) ~= "table" or #maps == 0 then
    Add("WARN", "season dungeon list empty (Mythic+ data may not be loaded yet: the game sends it once the Group Finder's Mythic+ tab has been opened)")
    return
  end
  local found = {}
  for _, mapID in ipairs(maps) do
    local okInfo, name, _, _, tex, _, instanceMapID = pcall(C_ChallengeMode.GetMapUIInfo, mapID)
    local key = DD:KeyForChallengeMap(mapID)
    if key then
      found[key] = true
      local nameNote = (name and DD:FindKey(name) == key) and "" or (" (name '" .. tostring(name) .. "' differs - matched by ID)")
      Add(tex and "OK" or "WARN", string.format("%s (map %d, instance %s) -> %s by ID, icon %s%s", tostring(name), mapID,
        tostring(instanceMapID), key, tex and "yes" or "MISSING", nameNote), nameNote == "" and true or nil)
    else
      Add("FAIL", string.format("season dungeon not in the addon: %s (map %d)", tostring(okInfo and name), mapID))
    end
  end
  for _, key in ipairs(DD.order) do
    if not found[key] then Add("FAIL", "addon dungeon not in this season's list: " .. DD.list[key].name .. " (map " .. tostring(DD.CHALLENGE_MAP_IDS[key]) .. ")") end
  end
  local okK, kmap = pcall(C_MythicPlus.GetOwnedKeystoneChallengeMapID)
  local okL, klvl = pcall(C_MythicPlus.GetOwnedKeystoneLevel)
  if okK and kmap then
    local okN, kname = pcall(C_ChallengeMode.GetMapUIInfo, kmap)
    if not okN then kname = nil end
    Add("OK", string.format("your keystone: %s +%s (matched to %s)", tostring(kname), tostring(okL and klvl or "?"),
      tostring(ns:DungeonFromMapID(kmap))))
  else
    Add("SKIP", "your keystone: none in your bags, not checked")
  end
  -- Zone detection (Live/Applicants default when there's no listing).
  local okI, iname, itype = pcall(GetInstanceInfo)
  if okI and itype == "party" then
    local zk = ns:CurrentInstanceDungeon()
    Add(zk and "OK" or "WARN", string.format("current dungeon: %s (%s) -> %s", tostring(iname), tostring(itype),
      zk and DD.list[zk].name or "not matched"))
  else
    Add("SKIP", "zone detection: not inside a dungeon, not checked")
  end
  -- The key that is running (1.6.5, B1): its level drives the affixes and ratings shown while
  -- you're inside someone else's key.
  if not (C_ChallengeMode and C_ChallengeMode.GetActiveKeystoneInfo) then
    Add("WARN", "C_ChallengeMode.GetActiveKeystoneInfo missing: inside another player's key the level isn't known (set it on Applicants)")
  else
    local okK, rk, rl, ra = pcall(ns.ActiveKey, ns)
    local away = ns.History:Away()
    if away then
      -- What the game says about a key you're outside of isn't documented: this line settles it.
      local okA, id = pcall(C_ChallengeMode.GetActiveChallengeMapID)
      Add("INFO", string.format("running key: you stepped out of %s %s (not finished); out here the game %s an active key",
        away.key and DD.list[away.key] and DD.list[away.key].name or "an unknown dungeon", "+" .. tostring(away.level or "?"),
        (okA and id) and "still shows" or "doesn't show"))
    elseif okK and rk then
      Add(rl and "OK" or "WARN", string.format("running key: %s %s, affix IDs %s", DD.list[rk].name,
        rl and ("+" .. rl) or "level not readable (hidden by the game?)", (ra and #ra > 0) and table.concat(ra, ", ") or "none read"))
    elseif not okK then
      Add("FAIL", "running key: error - " .. tostring(rk))
    else
      Add("SKIP", "running key: not inside a key, not checked")
    end
  end
  local eff, src = ns:GetEffectiveDungeon(false)
  Add("INFO", "Planner default dungeon: " .. (eff and DD.list[eff].name or "none") .. " (" .. tostring(src or "nothing detected") .. ")")
end

local function CheckAffixes()
  Section("Affixes")
  local AF = ns.Affixes
  if not (C_MythicPlus and C_MythicPlus.GetCurrentAffixes) then
    Add("FAIL", "C_MythicPlus.GetCurrentAffixes missing: affix awareness off"); return
  end
  AF:Refresh()
  local cur = AF:Current()
  if #cur == 0 then
    Add("WARN", "this week's affixes not loaded yet (the game sends them once the Group Finder's Mythic+ tab has been opened)"); return
  end
  for i, a in ipairs(cur) do
    local how = a.def and ((function() for _, id in ipairs(a.def.ids) do if id == a.id then return "by ID" end end return "by name" end)()) or nil
    Add(a.def and "OK" or "WARN", string.format("#%d affix %d \"%s\" -> %s", i, a.id, tostring(a.name),
      a.def and (a.def.key .. " " .. how) or "not in the addon's affix list"))
  end
  local level = AF:KeyLevel(ns:GetEffectiveDungeon(false))
  local active = AF:Active(level)
  local names = {}
  for _, a in ipairs(active) do names[#names + 1] = a.label end
  Add("INFO", string.format("active at +%d%s: %s", level or AF.ASSUMED_LEVEL, level and "" or " (assumed)",
    #names > 0 and table.concat(names, ", ") or "none"))
  Add("INFO", "the first Fortified/Tyrannical listed is assumed to be the +7 one (check your keystone tooltip)")
end

local function CheckHistory()
  Section("Run history")
  local cm = C_ChallengeMode or {}
  local api = (cm.GetChallengeCompletionInfo and "GetChallengeCompletionInfo") or (cm.GetCompletionInfo and "GetCompletionInfo")
  Add(api and "OK" or "FAIL", "key completion info: " .. (api and ("C_ChallengeMode." .. api) or "no completion API found"))
  Add(ns.db.settings.history ~= false and "INFO" or "WARN", string.format("%d key(s) recorded; recording %s%s",
    #(ns.db.history or {}), ns.db.settings.history ~= false and "on" or "OFF",
    ns.db.activeRun and (" - a key is in progress (" .. tostring(ns.db.activeRun.key) .. ")") or ""))
  -- Past keys together (1.5.0): counts only, never a name.
  local H = ns.History
  local runs, named, players = H:PastStats()
  Add("INFO", string.format("past keys together: %d of %d recorded keys have full names (1.5.0 on), %d players you've played with; failed = %s",
    named, runs, players, H.FAILED_LABEL[H:FailedMode()]))
  -- Cross-realm party names (1.5.0 review, R5): counts only, never names. Settles whether the
  -- game gives party members' realms with spaces or hyphens ("Area 52"), which the addon now
  -- strips so they match applicant names.
  do
    local inParty, xr, raw, hidden = 0, 0, 0, 0
    for i = 1, 4 do
      local unit = "party" .. i
      local okE, exists = pcall(UnitExists, unit)
      if okE and exists and not (issecretvalue and select(2, pcall(issecretvalue, exists)) == true) then
        inParty = inParty + 1
        local okN, name, realm = pcall(UnitName, unit)
        local secret = issecretvalue and okN and ((select(2, pcall(issecretvalue, name)) == true) or (select(2, pcall(issecretvalue, realm)) == true))
        if not okN or secret then hidden = hidden + 1
        elseif type(realm) == "string" and realm ~= "" then
          xr = xr + 1
          if realm:find("[%s%-]") then raw = raw + 1 end
        end
      end
    end
    if inParty > 0 then
      Add(hidden > 0 and "WARN" or "INFO", string.format(
        "party names: %d of %d from another realm, %d of those written with spaces or hyphens (matched without them)%s",
        xr, inParty, raw, hidden > 0 and ("; " .. hidden .. " hidden by the game") or ""))
    else
      Add("SKIP", "party names: not in a party, not checked")
    end
  end
  if ns.Tracker and ns.Tracker.hosting then
    local ok, _, evals = pcall(ns.ApplicantFit.ForLiveGroup, ns.ApplicantFit)
    local n, with = 0, 0
    for _, ev in ipairs(ok and evals or {}) do
      for _, m in ipairs(ev.members or {}) do
        n = n + 1
        if H:With(m.full) then with = with + 1 end
      end
    end
    Add("INFO", string.format("applicants you've played with: %d of %d", with, n))
  end
  -- Boss splits (1.5.0).
  local SI = rawget(_G, "C_ScenarioInfo")
  local hasCrit = type(SI) == "table" and type(SI.GetCriteriaInfo) == "function"
  Add(hasCrit and "OK" or "WARN", "C_ScenarioInfo.GetCriteriaInfo " .. (hasCrit and "present (boss splits)"
    or "missing: boss splits come from boss kills (ENCOUNTER_END) only"))
  local hasClock = type(rawget(_G, "GetWorldElapsedTime")) == "function"
  Add(hasClock and "OK" or "WARN", "GetWorldElapsedTime " .. (hasClock and "present (the key's timer for splits)"
    or "missing: no split times"))
  if not ns:InKey() then
    Add("SKIP", "boss splits: not inside a key, not checked")
  else
    local before = H.secretReads or 0
    local list, why = H:BossCriteria()
    if not list then
      Add("WARN", "boss objectives: " .. (why == "api" and "the function is missing" or "none read (empty)") .. " - splits come from boss kills only")
    else
      local done = 0
      for _, c in ipairs(list) do if c.completed then done = done + 1 end end
      Add(#list > 0 and "OK" or "WARN", string.format("boss objectives: %d criteria read, %d bosses found, %d down", why, #list, done)
        .. (#list == 0 and " (no boss criteria: splits come from boss kills only)" or ""))
    end
    local t = H:KeyElapsed()
    Add(t and "OK" or "WARN", "key timer: " .. (t and (H.Clock(t) .. " elapsed") or "not readable (hidden or missing): splits have no times"))
    local d = H:DeathCount()
    Add(d and "OK" or "WARN", "death count: " .. (d and tostring(d) or "not readable (hidden or missing)"))
    local hidden = (H.secretReads or 0) - before
    if hidden > 0 then Add("WARN", hidden .. " value(s) hidden by the game in this check (left out of splits)") end
    local run = ns.db.activeRun
    Add("INFO", "splits recorded this key: " .. (run and run.splits and #run.splits or 0))
  end
  -- Wipes per boss (1.5.1): the last failed pull's bosses' health from ENCOUNTER_END's sixth
  -- argument. The raw value says whether the game sends 0-100 (read as a percent) or 0-1.
  local lw = H.lastWipe
  if lw then
    Add((lw.status and lw.raw) and "OK" or "WARN", "last wipe: " .. (lw.status and (tostring(lw.units or 0) .. " boss unit(s), highest remaining health raw "
      .. tostring(lw.raw) .. " (read as a percent)") or "no boss health with it (encounterUnitStatus missing or hidden): the wipe still counts"))
  else
    Add("SKIP", "wipes per boss: no failed pull since the last reload, not checked")
  end
  -- Boss window kill matching (1.5.1): by encounter ID first, then name, then the card on screen.
  local BC = ns.BossCards
  if BC and BC.matches then
    local m = BC.matches
    local total = (m.id or 0) + (m.name or 0) + (m.screen or 0) + (m.objectives or 0)
    Add(total == 0 and "INFO" or ((m.screen or 0) > 0 and "WARN" or "OK"), string.format(
      "boss window kills this session: %d by encounter ID, %d by name, %d from the key's objectives, %d by the card on screen%s",
      m.id or 0, m.name or 0, m.objectives or 0, m.screen or 0, (m.screen or 0) > 0 and " (neither ID nor name matched)" or ""))
  end
end

local function CheckGroupFinder()
  Section("Group Finder")
  local okHas, has = pcall(C_LFGList.HasActiveEntryInfo)
  if not okHas then Add("FAIL", "HasActiveEntryInfo errored"); return end
  if not has then
    local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
    if n >= 5 then
      Add("SKIP", "Group Finder: not hosting (the game closes a listing once the group is full), not checked")
    else
      Add("SKIP", "Group Finder: not hosting, not checked")
    end
    return
  end
  local okE, entry = pcall(C_LFGList.GetActiveEntryInfo)
  if okE and type(entry) == "table" then
    local ids = entry.activityIDs or (entry.activityID and { entry.activityID }) or {}
    Add(#ids > 0 and "OK" or "FAIL", "listing activity IDs: " .. (#ids > 0 and table.concat(ids, ", ") or "none (field renamed?)"))
    for _, id in ipairs(ids) do
      local okA, info = pcall(C_LFGList.GetActivityInfoTable, id)
      local name = okA and type(info) == "table" and (info.fullName or info.shortName)
      local DDv = ns.Dungeons
      local via = (DDv.ACTIVITY_IDS[id] and "activity ID")
        or (okA and type(info) == "table" and DDv:KeyForInstanceMap(info.mapID) and "instance map")
        or "name"
      local key = DDv:KeyForActivity(id, okA and info or nil)
      local t = okA and type(info) == "table" and info or nil
      Add((key or (t and t.isMythicPlusActivity)) and "OK" or "INFO", string.format(
        "activity %d \"%s\" (instance map %s, category %s, Mythic+ %s) -> %s via %s", id, tostring(name),
        tostring(t and t.mapID), tostring(t and t.categoryID), tostring(t and t.isMythicPlusActivity),
        tostring(key or "no dungeon match"), key and via or "-"))
    end
  else
    Add("FAIL", "GetActiveEntryInfo returned no table")
  end
  -- Only a dungeon listing counts as hosting (1.7.1): the rest of the section doesn't apply.
  local kind, why = ns.Tracker:ListingKind()
  if kind ~= "dungeon" then
    Add("SKIP", "Group Finder: your listing isn't for a dungeon (raid, quest, PvP or custom), applicants not rated, not checked")
    return
  end
  Add(why == "unreadable" and "WARN" or "OK", "listing counts as a dungeon: " .. tostring(why)
    .. (why == "unreadable" and " (the game gave no activity to read, so the host features stay on)" or ""))
  local okA, apps = pcall(C_LFGList.GetApplicants)
  if not okA or type(apps) ~= "table" then Add("FAIL", "GetApplicants failed"); return end
  if #apps == 0 then Add("SKIP", "applicants: none right now, not checked"); return end
  local withSpec, total, leaverRead = 0, 0, 0
  for _, aid in ipairs(apps) do
    local okI, info = pcall(C_LFGList.GetApplicantInfo, aid)
    for m = 1, (okI and type(info) == "table" and info.numMembers or 0) do
      local res = { pcall(C_LFGList.GetApplicantMemberInfo, aid, m) }
      if res[1] then
        total = total + 1
        local spec = res[17]
        if type(spec) == "number" and spec > 0 then withSpec = withSpec + 1 end
        if type(res[18]) == "boolean" then leaverRead = leaverRead + 1 end
        if total == 1 then
          -- The first return is the applicant's name: never in a report people paste in public.
          local shown = { "<name>" }
          for i = 3, #res do shown[#shown + 1] = Verify.SafeValue(res[i]) end
          Note("first applicant returns: " .. table.concat(shown, " | "))
        end
      end
    end
  end
  Add(withSpec > 0 and "OK" or "WARN", string.format("applicants with a spec ID: %d of %d%s", withSpec, total,
    withSpec == 0 and " (spec not exposed: applicants will be rated on class only)" or ""))
  -- Fill group's leaver filter reads the 17th return (isLeaver in Blizzard's LFGList.lua).
  Add(leaverRead > 0 and "OK" or "WARN", string.format("leaver flag (17th applicant return) readable: %d of %d%s", leaverRead, total,
    leaverRead == 0 and " (Fill group's leaver filter can't skip anyone)" or ""))
  -- Per-dungeon experience (best run of the listed dungeon) for the experience weighting.
  local fnScore = C_LFGList.GetApplicantDungeonScoreForListing
  if not fnScore then
    Add("WARN", "C_LFGList.GetApplicantDungeonScoreForListing missing: applicant ratings use utility only (no experience weighting)")
  else
    local ids = okE and type(entry) == "table" and (entry.activityIDs or { entry.activityID }) or {}
    local withRun, checked = 0, 0
    for _, aid in ipairs(apps) do
      local okI, info = pcall(C_LFGList.GetApplicantInfo, aid)
      for m = 1, (okI and type(info) == "table" and info.numMembers or 0) do
        checked = checked + 1
        local best = ns.Tracker.BestHere(aid, m, ids[1])
        if best and best.level > 0 then withRun = withRun + 1 end
        if checked == 1 then Note("first applicant's best run here: " .. (best and string.format("+%d %s (score %d)", best.level,
          best.timed and "timed" or "over time", best.score) or "no data")) end
      end
    end
    Add("OK", string.format("applicants with a run of this dungeon: %d of %d (experience weighting)", withRun, checked))
  end
end

-- Fill group (1.4.0): the APIs its filters and invites use, how invites behave on this game
-- build, the last fill, and the plan while you host.
local function CheckFill()
  Section("Fill group")
  local FG = ns.FillGroup
  if not FG then Add("FAIL", "Fill group module missing"); return end
  -- Reserved slots and Saved players (1.5.0): counts and roles only, never names.
  local P = ns.Players
  if P then
    local res = P:Reservations()
    local roles = {}
    for _, r in ipairs(res) do
      local sp = ns.UD:GetSpec(r.specID)
      roles[#roles + 1] = sp and (sp.role == "TANK" and "tank" or sp.role == "HEALER" and "healer" or "DPS") or "?"
    end
    local named = 0
    for _, r in ipairs(res) do if r.full then named = named + 1 end end
    Add("INFO", string.format("reserved slots: %d%s%s; saved players: %d", #res,
      #roles > 0 and (" (" .. table.concat(roles, ", ") .. ")") or "", named > 0 and (", " .. named .. " named") or "", #P:List()))
    if #res > 0 then
      Add(P:Listed() and "OK" or "INFO", P:Listed() and "reservations are for this listing (they clear when it ends)"
        or "not listed: the reservations wait for your listing")
    end
    -- A named reservation releases when that player is invited and comes back after a time-out
    -- (1.5.0 review, R3). Counts and the game's status names only. Unconfirmed in game: what an
    -- invite nobody answers turns into; these statuses settle it after the first one.
    local log = P.inviteLog or { statuses = {} }
    local st = {}
    for k, v in pairs(log.statuses or {}) do st[#st + 1] = k .. " " .. v end
    table.sort(st)
    local pending = ns.db.reserved and ns.db.reserved.pending or {}
    if (log.released or 0) + #pending + #st == 0 then
      Add("INFO", "reserved friends' invites: none seen this session")
    else
      Add("INFO", string.format("reserved friends' invites: %d out now; this session %d released on invite, %d back after a time-out, %d stayed released%s; statuses seen: %s",
        #pending, log.released or 0, log.restored or 0, log.stayed or 0,
        (log.notRestored or 0) > 0 and (", " .. log.notRestored .. " timed out with no free slot left") or "",
        #st > 0 and table.concat(st, ", ") or "none"))
    end
  end
  -- The friends and guild picker (1.5.1): each source's state and counts, never a name.
  local Fr = ns.Friends
  if Fr then
    local okL = pcall(Fr.List, Fr)
    local parts, warn = {}, false
    local LABEL = { friend = "friends", bnet = "Battle.net friends in WoW", guild = "guild" }
    for _, src in ipairs(Fr.SOURCES) do
      local st = Fr.reads[src] or {}
      if st.ok then parts[#parts + 1] = LABEL[src] .. " " .. (st.online or 0) .. " online (" .. (st.listed or 0) .. " listed)"
      else
        parts[#parts + 1] = LABEL[src] .. ": " .. (st.why == "api" and "API missing" or st.why or "not read")
        if st.why == "api" or st.why == "unreadable" then warn = true end
      end
    end
    Add((okL and not warn) and "OK" or "WARN", "friends picker: " .. table.concat(parts, "; ")
      .. ((Fr.secretReads or 0) > 0 and ("; " .. Fr.secretReads .. " value(s) hidden by the game") or ""))
  end
  local fn = C_MythicPlus and C_MythicPlus.GetRewardLevelForDifficultyLevel
  if type(fn) ~= "function" then
    Add("WARN", "C_MythicPlus.GetRewardLevelForDifficultyLevel missing: the suggested item level uses Ensemble's table")
  else
    -- 0 (or nothing) means no suggested item level: the filter shows "Not in force" (seen in
    -- 12.1.5 build 70575, October 24: end of run 0, weekly 318). Was marked OK before 1.4.1.
    local ok, weekly, eor = pcall(fn, 10)
    local good = ok and tonumber(eor) and tonumber(eor) > 0
    Add(good and "OK" or "WARN", string.format("reward item level for +10: end of run %s, weekly %s%s",
      tostring(ok and eor), tostring(ok and weekly),
      good and " (suggested item level reads this)"
      or " - no end-of-run value from the game, so the suggested item level uses Ensemble's table (issue #18)"))
  end
  -- Which source the suggested item level uses (1.5.1, #18): the game or the season's table.
  local sv, src = FG:SuggestedItemLevel(12)
  Add(sv and "OK" or "WARN", "suggested item level for a +12: " .. tostring(sv or "none")
    .. (src == "game" and " (from the game)" or src == "table" and " (from Ensemble's table for this season)" or ""))
  local okH, has = pcall(C_LFGList.HasActiveEntryInfo)
  if okH and has and not ns.Tracker:HostingDungeon() then
    Add("SKIP", "listing minimums: your listing isn't for a dungeon, not checked")
  elseif okH and has then
    local okE, entry = pcall(C_LFGList.GetActiveEntryInfo)
    if okE and type(entry) == "table" then
      local r, i = Verify.SafeValue(entry.requiredDungeonScore), Verify.SafeValue(entry.requiredItemLevel)
      Add((r ~= "nil" or i ~= "nil") and "OK" or "INFO", string.format("listing minimums: rating %s, item level %s%s", r, i,
        (r == "nil" and i == "nil") and " (none set, or the fields are named differently: \"From my listing\" finds nothing)" or ""))
    end
  else
    Add("SKIP", "listing minimums: not hosting, not checked")
  end
  Add(C_LFGList.InviteApplicant and "OK" or "FAIL", "C_LFGList.InviteApplicant (Fill group and Invite buttons)")
  Add(C_LFGList.GetNumInvitedApplicantMembers and "OK" or "INFO",
    "C_LFGList.GetNumInvitedApplicantMembers" .. (C_LFGList.GetNumInvitedApplicantMembers and "" or " missing: the five-player check counts pending invites itself"))
  Add((PlaySound and SOUNDKIT and SOUNDKIT.READY_CHECK) and "OK" or "WARN", "PlaySound / SOUNDKIT.READY_CHECK (Auto-fill's ready-check sound)")
  Add(PlaySoundFile and "OK" or "WARN", "PlaySoundFile (Auto-fill's Ensemble chime)"
    .. (PlaySoundFile and "" or " missing: the game's ready-check sound plays instead"))
  -- What the last group-ready sound (or Play in Settings) actually did since the last reload.
  local ls = FG.lastSound
  if ls then
    local NAMES = { chime = "Ensemble chime", readycheck = "game ready check" }
    if ls.soundOff then
      -- Neither sound would play: game sound (or the Master channel) is off, not a file problem.
      Add("INFO", "last group-ready sound: nothing played - the game wasn't playing sounds (game sound or the Master channel off?)")
    else
      Add(ls.played == ls.choice and "OK" or "WARN", string.format("last group-ready sound: %s%s", NAMES[ls.played] or "nothing played",
        ls.played == ls.choice and "" or (" (picked: " .. tostring(NAMES[ls.choice] or ls.choice) .. ")")))
    end
  end
  local mode = FG:InviteMode()
  local learned = ns.db and ns.db.fillInvite
  if mode == "one" then
    Add("INFO", "invites: one per click on build " .. tostring(learned and learned.build) .. " (" .. tostring(learned and learned.reason) .. ")")
  elseif learned and learned.build == FG.GameBuild() and learned.oneAtATime == false then
    -- A one-click fill already went through on this build (kept across reloads since 1.4.1).
    Add("OK", "invites: one click sends the whole plan (seen on build " .. tostring(learned.build) .. ": " .. tostring(learned.reason) .. ")")
  else
    Add("INFO", "invites: one click sends the whole plan" .. (learned and learned.build ~= FG.GameBuild() and " (re-testing on this build)" or " (untested on this build until the first fill)"))
  end
  local last = FG:LastFillText()
  Add(last and ((last:find("not taken") or last:find("blocked") or last:find("error")) and "WARN" or "OK") or "INFO",
    last or "no Fill group used since the last reload")
  if FG.planErrors and FG.planErrors > 0 then Add("FAIL", "plan errors: " .. FG.planErrors .. " (last: " .. tostring(FG.lastPlanError) .. ")") end
  -- One player per class in each role (1.5.1): the setting, and how many it skips now (counts only).
  local fs = ns.db and ns.db.settings and ns.db.settings.fill or {}
  local nClass = 0
  local cur = ns.Tracker and ns.Tracker.hosting and FG:Current()
  for _, x in ipairs(cur and cur.skipped or {}) do if x.class then nClass = nClass + 1 end end
  Add("INFO", "one player per class in each role: " .. (fs.oneClassPerRole ~= false and "on" or "off")
    .. (cur and (" (" .. nClass .. " applicant" .. (nClass == 1 and "" or "s") .. " skipped for it now)") or ""))
  if ns.Tracker and ns.Tracker.hosting then
    local plan = FG:Current()
    if plan then
      Add("INFO", string.format("plan now: %s at %s, %d group(s) counted, %d full check(s), %d skipped%s", plan.status,
        tostring(plan.level), plan.leaves or 0, plan.checked or 0, #plan.skipped,
        plan.status == "ready" and (", " .. #plan.picks .. " to invite") or (plan.blocking and (": " .. plan.blocking) or "")))
    end
    -- Does the game give the spec an applicant is in, or the one for the role they signed up as?
    -- Not known: Ensemble plans by the spec, so a difference here would settle it. Counts only.
    local known, off, pairsSeen = 0, 0, {}
    for _, a in ipairs(ns.Tracker.applicants or {}) do
      local sp = a.specID and ns.UD:GetSpec(a.specID)
      local role = ns.Tracker.Readable(a.role)
      if sp and (role == "TANK" or role == "HEALER" or role == "DAMAGER") then
        known = known + 1
        if role ~= sp.role then
          local W = { TANK = "tank", HEALER = "healer", DAMAGER = "DPS" }
          off = off + 1
          pairsSeen[#pairsSeen + 1] = W[role] .. " in a " .. W[sp.role] .. " spec"
        end
      end
    end
    table.sort(pairsSeen)
    Add("INFO", string.format("applied in another role than their spec's: %d of %d%s", off, known, off > 0 and (" (" .. table.concat(pairsSeen, ", ") .. ")") or ""))
    Add("INFO", "Auto-fill " .. (FG.armed and "armed for this listing" or "off for this listing"))
  end
end

-- Groups you could join: search results, member specs and the listing marker / tooltip hooks.
local function CheckSearch()
  Section("Group Finder search (your fit)")
  local FS = ns.FinderSearch
  Add(type(LFGListSearchEntry_Update) == "function" and "OK" or "WARN",
    "LFGListSearchEntry_Update (listing markers) " .. (type(LFGListSearchEntry_Update) == "function" and "found" or "not found (it loads with the Group Finder: open it once)"))
  Add(type(LFGListUtil_SetSearchEntryTooltip) == "function" and "OK" or "WARN",
    "LFGListUtil_SetSearchEntryTooltip (your fit in listing tooltips) " .. (type(LFGListUtil_SetSearchEntryTooltip) == "function" and "found" or "not found"))
  if FS and FS.Hook then FS:Hook() end
  Add(type(LFGListApplicationDialog_Show) == "function" and "OK" or "WARN",
    "LFGListApplicationDialog_Show (the line for your Sign Up note) " .. (type(LFGListApplicationDialog_Show) == "function" and "found" or "not found"))
  Add((C_MythicPlus and C_MythicPlus.GetSeasonBestForMap) and "OK" or "WARN",
    "C_MythicPlus.GetSeasonBestForMap (your best run, in the Sign Up line) " .. ((C_MythicPlus and C_MythicPlus.GetSeasonBestForMap) and "found" or "not found"))
  Note("hooks attached: rows " .. tostring(FS and FS.rowsHooked or false) .. ", tooltips " .. tostring(FS and FS.tipHooked or false)
    .. ", sign up " .. tostring(FS and FS.applyHooked or false) .. ", sign up dialog OnShow " .. tostring(FS and FS.dialogHooked or false))
  -- Another addon that replaces one of these functions after we hook it silences our hook
  -- (issue #4). issecurevariable names the addon that last wrote the global.
  if type(issecurevariable) ~= "function" then
    Add("WARN", "issecurevariable missing: can't tell whether another addon replaced the hooked Group Finder functions")
  elseif FS and FS.HOOKED_GLOBALS then
    for _, h in ipairs(FS.HOOKED_GLOBALS) do
      if type(_G[h.name]) == "function" then
        local okS, secure, by = pcall(issecurevariable, h.name)
        if not okS then
          Add("WARN", h.name .. ": issecurevariable errored")
        elseif secure then
          Add("OK", h.name .. " is Blizzard's own (not replaced by another addon)")
        else
          local who = (type(by) == "string" and by ~= "") and by or "another addon"
          local still = (h.name == "LFGListApplicationDialog_Show" and FS.dialogHooked)
            and " The Sign Up line uses the dialog's OnShow instead, so it still works."
            or (" " .. h.feature:sub(1, 1):upper() .. h.feature:sub(2) .. " may not appear while it's loaded.")
          Add("WARN", h.name .. " was replaced by " .. who .. " (affects " .. h.feature .. ")." .. still)
        end
      end
    end
  end
  local hasPlayer = C_LFGList and C_LFGList.GetSearchResultPlayerInfo
  local hasMember = C_LFGList and C_LFGList.GetSearchResultMemberInfo
  Add((hasPlayer or hasMember) and "OK" or "FAIL", "search result member info: "
    .. (hasPlayer and "GetSearchResultPlayerInfo" or "") .. (hasPlayer and hasMember and " + " or "") .. (hasMember and "GetSearchResultMemberInfo" or "")
    .. ((hasPlayer or hasMember) and "" or "none found"))
  if not (C_LFGList and C_LFGList.GetSearchResults) then Add("FAIL", "C_LFGList.GetSearchResults missing"); return end
  local ok, a, b = pcall(C_LFGList.GetSearchResults)
  local list = (type(b) == "table" and b) or (type(a) == "table" and a) or {}
  if not ok or #list == 0 then
    Add("SKIP", "search results: none (no Mythic+ search in the Group Finder yet), not checked")
    return
  end
  local LFt = ns.ListingFit
  local tested, specKnown, specTotal, dungeonHits, firstShown = 0, 0, 0, 0, false
  local titleLevels, titleBlocked = 0, 0
  local titleNil, titleEmpty, titleText, titleCoded = 0, 0, 0, 0
  local hidden = 0
  for _, id in ipairs(list) do
    if tested >= 10 then break end
    tested = tested + 1
    local key = LFt:DungeonFor(id)
    if key then dungeonHits = dungeonHits + 1 end
    local okI, rinfo = pcall(C_LFGList.GetSearchResultInfo, id)
    local secret = okI and LFt.Hidden(rinfo)
    if secret then rinfo = nil end
    if secret or (okI and rinfo ~= nil and not LFt.ResultInfo(id)) then hidden = hidden + 1 end
    local lvl, why = LFt:LevelFromTitle(okI and rinfo or nil)
    if lvl then titleLevels = titleLevels + 1 elseif why == "encoded" then titleCoded = titleCoded + 1 elseif why then titleBlocked = titleBlocked + 1 end
    if not why then
      local nm = okI and type(rinfo) == "table" and rinfo.name
      if nm == nil or nm == false then titleNil = titleNil + 1
      elseif nm == "" then titleEmpty = titleEmpty + 1
      elseif type(nm) == "string" and nm:find("|K", 1, true) then titleCoded = titleCoded + 1
      else
        titleText = titleText + 1
        -- A listing's title is another player's text: its length only, never the words (it can
        -- hold a name).
        if titleText == 1 then
          Note(string.format("first readable title: %d characters (left out of the report)", #nm))
        end
      end
    end
    local members = LFt:Members(id) or {}
    for _, m in ipairs(members) do
      specTotal = specTotal + 1
      if m.specID then specKnown = specKnown + 1 end
    end
    if not firstShown and hasPlayer then
      local okP, info = pcall(C_LFGList.GetSearchResultPlayerInfo, id, 1)
      if okP and type(info) == "table" then
        local keys = {}
        for k, v in pairs(info) do keys[#keys + 1] = tostring(k) .. "=" .. Verify.SafeValue(v, k) end
        table.sort(keys)
        Note("first member fields: " .. table.concat(keys, ", "))
        firstShown = true
      end
    end
    if key and LFt:PlayerMember() then
      local okR, res = pcall(LFt.ForResult, LFt, id)
      if okR and res and tested <= 3 then
        Note(string.format("result %d %s: %s %d (adds %d, maybe %d, not guaranteed %d, still missing %d)", id,
          ns.Dungeons.list[key].name, res.rating.word, res.score, #res.adds, #res.maybeAdds, #res.maybe, #res.still))
      elseif not okR then
        Add("FAIL", "evaluating result " .. id .. " errored: " .. tostring(res))
      end
    end
  end
  if hidden == tested then
    Add("SKIP", "search results: hidden by the game right now (during a key or a boss fight), not checked")
    return
  end
  Add(dungeonHits > 0 and "OK" or "WARN", string.format("Season dungeons recognized in %d of %d results checked", dungeonHits, tested))
  -- Informational only: listing fit is designed to work without the title (dungeon needs
  -- only); a readable level just adds that key's affixes.
  Add(titleLevels > 0 and "OK" or "INFO", string.format("key level from listing titles: %d of %d (titles: %d protected, %d hidden, %d encoded, %d empty, %d readable)%s",
    titleLevels, tested, titleBlocked, titleNil, titleCoded, titleEmpty, titleText,
    titleLevels == 0 and " - expected; listing fit uses dungeon needs only" or ""))
  Add(specTotal == 0 and "WARN" or (specKnown == specTotal and "OK" or "WARN"),
    string.format("member specs identified: %d of %d%s", specKnown, specTotal,
      (specTotal > specKnown) and " (unidentified members count with their class's shared kit only)" or ""))
end

local function CheckGroup()
  Section("Party")
  local n = GetNumGroupMembers and GetNumGroupMembers() or 0
  -- The always-on spec-change listener (1.6.5, B2).
  Add(ns.Tracker.specWatchOK and "OK" or "WARN", "spec-change listener " .. (ns.Tracker.specWatchOK and "registered"
    or "not registered: a party member's spec change while the window is closed isn't noticed until the next inspect"), ns.Tracker.specWatchOK and true or nil)
  if n <= 1 then Add("SKIP", "Party: not in a group, not checked"); return end
  local T = ns.Tracker
  T:Acquire("verify")
  T:Rescan()
  local known, pending = 0, 0
  for _, m in ipairs(T.members) do if m.pending then pending = pending + 1 else known = known + 1 end end
  T:Release("verify")
  Add(pending == 0 and "OK" or "WARN", string.format("party specs read: %d known, %d pending%s", known, pending,
    pending > 0 and " (inspects finish over a few seconds)" or ""))
  -- In-key checks: roster reads the game hid (secret values) and roster scans that errored.
  local inKey = ns:InKey()
  local hidden, errs = T.secretReads or 0, T.rescanErrors or 0
  if hidden > 0 then
    Add("WARN", string.format("party reads hidden by the game (secret values): %d since login; those members show as spec pending", hidden))
  else
    Add(inKey and "OK" or "INFO", "party reads hidden by the game: none" .. (inKey and " during this key" or " so far (not inside a key)"))
  end
  if errs > 0 then
    Add("FAIL", string.format("roster scans or inspects that errored: %d (last: %s); the next roster change tries again", errs, tostring(T.lastRescanError)))
  end
end

local function ListFlags()
  Section("Still marked unconfirmed in the data")
  local n = 0
  for _, id in ipairs({ 1480 }) do
    if ns.UD.specs[id] and ns.UD.specs[id].verify then Add("INFO", "spec " .. id .. " (" .. ns.UD.specs[id].name .. ") kit unconfirmed"); n = n + 1 end
  end
  -- One line per ability: which specs have it and every need it covers.
  local byName, names = {}, {}
  for _, p in pairs(ns.UD.specs) do
    if not p.verify then
      for key, list in pairs(p.caps) do
        for _, e in ipairs(list) do
          if e.verify then
            local b = byName[e.name]
            if not b then b = { specs = {}, caps = {} }; byName[e.name] = b; names[#names + 1] = e.name end
            b.specs[p.name] = true
            local info = ns.UD.CAP_INFO and ns.UD.CAP_INFO[key]
            b.caps[(info and info.label) or key] = true
          end
        end
      end
    end
  end
  local function Keys(t) local out = {} for k in pairs(t) do out[#out + 1] = k end table.sort(out) return table.concat(out, ", ") end
  table.sort(names)
  for _, name in ipairs(names) do
    Add("INFO", "utility: " .. name .. " (" .. Keys(byName[name].specs) .. ") - " .. Keys(byName[name].caps)); n = n + 1
  end
  for _, key in ipairs(ns.Dungeons.order) do
    for _, req in ipairs(ns.Dungeons.list[key].requirements) do
      if req.confidence ~= "verified" then Add("INFO", "dungeon: " .. req.id .. " - " .. req.source); n = n + 1 end
    end
  end
  local bd = ns.BossData
  if bd then
    for _, key in ipairs(ns.Dungeons.order) do
      for _, b in ipairs(bd.list[key] or {}) do
        for _, l in ipairs(b.lines) do
          if l.nv then Add("INFO", "boss card: " .. b.name .. " (" .. l.role .. ") - " .. l.text); n = n + 1 end
        end
      end
    end
  end
  if n == 0 then Add("OK", "nothing left unconfirmed", false) end
end

-- Boss cards: the events the window follows, the encounter journal, and (inside a dungeon)
-- whether the game's boss names match the cards.
local function CheckBosses()
  Section("Boss cards")
  local BC, BD = ns.BossCards, ns.BossData
  if not (BC and BD) then Add("FAIL", "boss card modules not loaded"); return end
  local missing = {}
  for _, ev in ipairs({ "ENCOUNTER_START", "ENCOUNTER_END", "CHALLENGE_MODE_START" }) do
    if BC.eventsOK[ev] == false then missing[#missing + 1] = ev end
  end
  if #missing > 0 then Add("FAIL", "events not accepted: " .. table.concat(missing, ", ") .. " (the window can't follow bosses; use its arrows)")
  elseif next(BC.eventsOK) == nil then Add("WARN", "boss events not registered yet")
  else Add("OK", "encounter events accepted (window follows boss pulls and kills)") end
  -- 1.7.0: the window shows the trash on the way to a boss; a fight already running when you
  -- arrive (a /reload) is read from ns.API.EncounterInProgress (the new function, else the old one).
  local running = Lookup("C_InstanceEncounter.IsEncounterInProgress") and "C_InstanceEncounter.IsEncounterInProgress"
    or (rawget(_G, "IsEncounterInProgress") and "IsEncounterInProgress")
  if running then Add("OK", running .. " present (a /reload mid-fight opens on the boss card)")
  else Add("WARN", "C_InstanceEncounter.IsEncounterInProgress / IsEncounterInProgress missing: after a /reload mid-fight the boss window shows the trash section until the next pull") end
  do
    local WT = ns.Walkthrough
    local pages, sections = 0, 0
    for _, key in ipairs(ns.Dungeons.order) do
      for _, p in ipairs(BC:Pages(key)) do
        pages = pages + 1
        if p.phase == "trash" then sections = sections + 1 end
      end
    end
    Add(sections > 0 and "OK" or "WARN", string.format("boss window pages: %d (%d trash sections on the way to a boss)", pages, sections))
    if BC.state.dk then
      Add("OK", "here now: " .. (BC:Phase() == "trash" and "the trash on the way to" or "the card of") .. " boss "
        .. tostring(BC:Position(BC.state.dk, BC.state.index or 1)) .. " of " .. #BC:Bosses(BC.state.dk)
        .. (WT and WT:HasTrashEdits(BC.state.dk) and " (this dungeon has trash rows changed by you)" or ""), false)
    end
  end
  local cards, empty = 0, {}
  for _, key in ipairs(ns.Dungeons.order) do
    local n = #(BD.list[key] or {})
    cards = cards + n
    if n == 0 then empty[#empty + 1] = ns.Dungeons.list[key].name end
  end
  Add(#empty == 0 and "OK" or "WARN", string.format("%d boss cards%s", cards, #empty > 0 and (" (none for " .. table.concat(empty, ", ") .. ")") or ""))
  local CEJ = rawget(_G, "C_EncounterJournal")
  local hasEnc = rawget(_G, "EJ_GetEncounterInfoByIndex")
  local hasGame = type(CEJ) == "table" and CEJ.GetInstanceForGameMap
  local hasUI = rawget(_G, "EJ_GetInstanceForMap") and type(rawget(_G, "C_Map")) == "table" and C_Map.GetBestMapForUnit
  if not hasEnc or not (hasGame or hasUI) then
    Add("INFO", "encounter journal functions missing: bosses are matched by name only (English clients), no journal ability links")
  else
    Add(hasGame and "OK" or "WARN", hasGame and "C_EncounterJournal.GetInstanceForGameMap present (journal found for any dungeon, anywhere)"
      or "C_EncounterJournal.GetInstanceForGameMap missing: the journal is only found inside a dungeon (EJ_GetInstanceForMap fallback)")
    local hasSelect = rawget(_G, "EJ_SelectInstance")
    Add(hasSelect and "OK" or "WARN", hasSelect and "EJ_SelectInstance present (each journal read selects the dungeon first)"
      or "EJ_SelectInstance missing: the journal may list no bosses or abilities (no ability links; boss kills matched by name)")
    -- Each Season dungeon's journal instance, and which call found it.
    local found, parts = 0, {}
    for _, key in ipairs(ns.Dungeons.order) do
      local jid, how = BC:JournalInstance(key)
      if jid then found = found + 1 end
      parts[#parts + 1] = ns.Dungeons.list[key].name .. " " .. tostring(ns.Dungeons.INSTANCE_MAP_IDS[key]) .. " -> "
        .. (jid and (jid .. " (" .. how .. ")") or "not found")
    end
    Add(found == #ns.Dungeons.order and "OK" or "WARN", string.format("journal found for %d of %d dungeons%s", found,
      #ns.Dungeons.order, found < #ns.Dungeons.order and " (outside a dungeon, the fallback only works inside it)" or ""))
    for _, p in ipairs(parts) do Note(p) end
  end
  -- Ability links on the cards: how many names the journal (plus the dungeon data) turns
  -- into links, for the dungeon you're in or your keystone's.
  local linkDk = BC:CurrentDungeon()
  if not linkDk and ns.OwnKeystoneDungeon then
    local okK, k = pcall(ns.OwnKeystoneDungeon, ns)
    linkDk = okK and k or nil
  end
  if linkDk and BD.list[linkDk] then
    local fromJournal, linked, lines = Util_Count(BC:JournalSpells(linkDk)), 0, 0
    for _, card in ipairs(BD.list[linkDk]) do
      for _, l in ipairs(card.lines) do
        lines = lines + 1
        local _, n = BC:Decorate(linkDk, l.text):gsub("|Haddon:", "")
        if n > 0 then linked = linked + 1 end
      end
    end
    local linkJid = BC:JournalInstance(linkDk)
    -- #13: a found journal with no abilities is a failed read (WARN); no journal at all stays INFO.
    Add(fromJournal > 0 and "OK" or (linkJid and "WARN" or "INFO"), string.format("%s: %d boss abilities from the journal%s; %d of %d card lines have ability links",
      ns.Dungeons.list[linkDk].name, fromJournal,
      (fromJournal == 0 and linkJid) and (" (journal " .. linkJid .. " found but read empty)") or "", linked, lines))
  end
  local dk = BC:CurrentDungeon()
  if dk then
    local ids = BC:EncounterIDs(dk)
    local hereJid = BC:JournalInstance(dk)
    if ids then
      local unmatched = {}
      for name, n in pairs(ids.byName) do
        local card = BD.list[dk][n]
        if not card then unmatched[#unmatched + 1] = name end
      end
      Add(#unmatched == 0 and "OK" or "WARN", "journal bosses here: " .. Util_Count(ids.byName) .. ", cards: " .. #BD.list[dk]
        .. (#unmatched > 0 and (" (no card for: " .. table.concat(unmatched, ", ") .. ")") or ""))
    elseif hereJid then
      -- #13: the journal was found but listed no bosses (a failed read, not a pass).
      Add("WARN", string.format("journal bosses here: 0, cards: %d (journal %d found but read empty: boss kills are matched by name only)",
        #BD.list[dk], hereJid))
    end
    Add("INFO", string.format("inside %s: showing boss %d, killed %d", ns.Dungeons.list[dk].name, BC.state.index or 0,
      Util_Count(BC.state.killed or {})))
  else
    Add("SKIP", "boss matching: not inside a Season dungeon, not checked")
  end
end

---------------------------------------------------------------------------
-- Report window (copyable)
---------------------------------------------------------------------------
local function ShowReport(text, title)
  local f = Verify.frame
  if not f then
    f = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    f:SetSize(680, 460)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    f:SetBackdropColor(0.055, 0.059, 0.071, 0.97); f:SetBackdropBorderColor(0.165, 0.176, 0.212, 1)
    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.title:SetPoint("TOPLEFT", 12, -10)
    local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 12, -32); sf:SetPoint("BOTTOMRIGHT", -32, 44)
    local eb = CreateFrame("EditBox", nil, sf)
    eb:SetMultiLine(true); eb:SetAutoFocus(false); eb:SetFontObject(ChatFontNormal); eb:SetWidth(620)
    eb:SetScript("OnEscapePressed", function() f:Hide() end)
    eb:SetScript("OnTextChanged", function(self, user) if user then self:SetText(f.report or "") end end)
    sf:SetScrollChild(eb)
    f.edit = eb
    local close = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    close:SetSize(90, 22); close:SetPoint("BOTTOMRIGHT", -12, 12); close:SetText("Close")
    close:SetScript("OnClick", function() f:Hide() end)
    local sel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    sel:SetSize(110, 22); sel:SetPoint("RIGHT", close, "LEFT", -8, 0); sel:SetText("Select all")
    sel:SetScript("OnClick", function() eb:SetFocus(); eb:HighlightText() end)
    Verify.frame = f
  end
  f.title:SetText("Ensemble - " .. (title or "report") .. "   (click in the box, Ctrl+A then Ctrl+C to copy)")
  f.report = text
  f.edit:SetText(text)
  f:Show()
  f.edit:SetFocus(); f.edit:HighlightText()
end

-- Shared copy window (also used by /ens report). Editable only for selecting and copying.
function Verify:ShowText(text, title)
  return pcall(ShowReport, text, title)
end

---------------------------------------------------------------------------
-- Build the report without showing it: returns text, counts, lines.
function Verify:Build()
  lines, counts, sections = {}, {}, {}
  local version, build, date, toc = "?", "?", "?", "?"
  if GetBuildInfo then version, build, date, toc = GetBuildInfo() end
  lines[#lines + 1] = string.format("Ensemble %s - client %s (%s, toc %s) - locale %s",
    tostring(ns.VERSION), tostring(version), tostring(build), tostring(toc), tostring(GetLocale and GetLocale() or "?"))
  lines[#lines + 1] = ns.Dungeons:FreshnessText()
  Try("client functions", CheckAPIs)
  Try("specs", CheckSpecs)
  Try("spell IDs", CheckSpells)
  Try("your cooldowns", CheckCooldowns)
  Try("dungeons", CheckDungeons)
  Try("affixes", CheckAffixes)
  Try("history", CheckHistory)
  Try("group finder", CheckGroupFinder)
  Try("fill group", CheckFill)
  Try("group finder search", CheckSearch)
  Try("party", CheckGroup)
  Try("boss cards", CheckBosses)
  Try("flags", ListFlags)
  table.insert(lines, 2, string.format("Summary: %d OK, %d WARN, %d FAIL, %d INFO, %d not checked",
    counts.OK or 0, counts.WARN or 0, counts.FAIL or 0, counts.INFO or 0, counts.SKIP or 0))
  local text = table.concat(lines, "\n")
  return text, counts, lines, sections
end

-- The checks consolidated for /ens report. Returns { counts, problems = { "Section: [FAIL] text" },
-- checks = { lines } }. Nothing that is a FAIL or a WARN is left out: each is a problem line.
function Verify:Report()
  local _, c, _, secs = self:Build()
  local problems, checks = {}, {}
  for _, tag in ipairs({ "FAIL", "WARN" }) do
    for _, sec in ipairs(secs) do
      for _, it in ipairs(sec.items) do
        if it.status == tag then problems[#problems + 1] = string.format("[%s] %s: %s", tag, sec.title, it.text) end
      end
    end
  end
  for _, sec in ipairs(secs) do
    local folded, bad, kept, onlySkip = 0, 0, {}, true
    for _, it in ipairs(sec.items) do
      if it.status == "FAIL" or it.status == "WARN" then bad = bad + 1; onlySkip = false
      elseif Verify.Folds(it) then folded = folded + (type(it.fold) == "number" and it.fold or 1); onlySkip = false
      else
        kept[#kept + 1] = it
        if it.status ~= "SKIP" then onlySkip = false end
      end
    end
    if onlySkip and #kept > 0 then
      -- A part that doesn't apply right now: its "not checked" line(s), nothing else.
      for _, it in ipairs(kept) do checks[#checks + 1] = it.text end
    else
      local head = {}
      if folded > 0 then head[#head + 1] = folded .. " " .. sec.word end
      if bad > 0 then head[#head + 1] = bad .. " under Problems" end
      checks[#checks + 1] = sec.title .. ":" .. (#head > 0 and (" " .. table.concat(head, ", ")) or "")
      for _, it in ipairs(kept) do checks[#checks + 1] = "  " .. it.text end
    end
  end
  return { counts = c, problems = problems, checks = checks }
end

---------------------------------------------------------------------------
-- /ens report season: the raw facts a season (or patch) update starts from, in one block to
-- paste into an update session: the game's Mythic+ dungeon pool with challenge and
-- instance map IDs and timers, each dungeon's bosses and their journal abilities with
-- spell IDs, and this week's affixes; each marked as known to the addon or NEW.
---------------------------------------------------------------------------
local function JournalBossList(jid, getEnc, getSec)
  local bosses = {}
  for n = 1, 12 do
    local ok2, name, _, _, rootSection, _, _, encounterID = pcall(getEnc, n, jid)
    if not ok2 or not name then break end
    local boss = { name = name, encounterID = encounterID, spells = {} }
    if getSec and rootSection then
      local stack, steps, seen = { rootSection }, 0, {}
      while #stack > 0 and steps < 400 do
        steps = steps + 1
        local id = table.remove(stack)
        local ok3, info = pcall(getSec, id)
        if ok3 and type(info) == "table" then
          if type(info.title) == "string" and type(info.spellID) == "number" and info.spellID > 0 and not seen[info.title] then
            seen[info.title] = true
            boss.spells[#boss.spells + 1] = info.title .. "=" .. info.spellID
          end
          if info.siblingSectionID then stack[#stack + 1] = info.siblingSectionID end
          if info.firstChildSectionID then stack[#stack + 1] = info.firstChildSectionID end
        end
      end
    end
    bosses[#bosses + 1] = boss
  end
  return bosses
end

local function JournalBosses(instanceMapID)
  local getEnc = rawget(_G, "EJ_GetEncounterInfoByIndex")
  local CEJ = rawget(_G, "C_EncounterJournal")
  local getSec = type(CEJ) == "table" and CEJ.GetSectionInfo
  if not (instanceMapID and getEnc and ns.BossCards) then return nil end
  local dk = ns.Dungeons.KeyForInstanceMap and ns.Dungeons:KeyForInstanceMap(instanceMapID) or nil
  local jid = ns.BossCards:JournalInstance(dk, instanceMapID)
  if not jid then return nil end
  -- The journal must have this instance selected to answer (#12).
  return ns.BossCards:WithJournalInstance(jid, function(j) return JournalBossList(j, getEnc, getSec) end), jid
end

function Verify:BuildSeason()
  local out = {}
  local function add(t) out[#out + 1] = t end
  local version, build, _, toc = "?", "?", "?", "?"
  if GetBuildInfo then version, build, _, toc = GetBuildInfo() end
  add(string.format("Ensemble %s - season data - client %s (%s, toc %s) - locale %s", tostring(ns.VERSION),
    tostring(version), tostring(build), tostring(toc), tostring(GetLocale and GetLocale() or "?")))
  local DD, BD = ns.Dungeons, ns.BossData
  add("")
  add("== Mythic+ dungeons in the game ==")
  local okM, maps = false, nil
  if C_ChallengeMode and C_ChallengeMode.GetMapTable then okM, maps = pcall(C_ChallengeMode.GetMapTable) end
  local inGame = {}
  if not okM or type(maps) ~= "table" or #maps == 0 then
    add("(not loaded yet - open the Group Finder's Mythic+ tab and run /ens report season again)")
  else
    table.sort(maps)
    for _, mapID in ipairs(maps) do
      inGame[mapID] = true
      local okI, name, _, timeLimit, _, _, instanceMapID = pcall(C_ChallengeMode.GetMapUIInfo, mapID)
      local key = DD:KeyForChallengeMap(mapID)
      add(string.format("%d | %s | instance %s | timer %s | %s", mapID, tostring(okI and name or "?"), tostring(okI and instanceMapID or "?"),
        (okI and type(timeLimit) == "number") and string.format("%d:%02d", math.floor(timeLimit / 60), timeLimit % 60) or "?",
        key and ("addon: " .. key) or "NEW"))
      local bosses, jid
      if okI then bosses, jid = JournalBosses(instanceMapID) end
      if bosses and #bosses == 0 then
        add(string.format("  (journal %s found but lists no bosses: the journal didn't answer, re-run later)", tostring(jid)))
      elseif bosses then
        local cards = key and BD and BD.list[key] or {}
        for i, b in ipairs(bosses) do
          local card = cards[i]
          local mark = (not key) and "" or (card and card.name == b.name and "" or ("  <- addon card: " .. (card and card.name or "none")))
          add(string.format("  boss %d: %s (encounter %s)%s", i, tostring(b.name), tostring(b.encounterID), mark))
          if #b.spells > 0 then add("    " .. table.concat(b.spells, ", ")) end
        end
      else
        add("  (encounter journal not available for this dungeon)")
      end
    end
    for _, key in ipairs(DD.order) do
      if not inGame[DD.CHALLENGE_MAP_IDS[key]] then add("addon only (not in the game's list): " .. DD.list[key].name .. " (" .. key .. ")") end
    end
  end
  add("")
  add("== This week's affixes ==")
  local AF = ns.Affixes
  if AF then
    pcall(AF.Refresh, AF)
    local cur = AF:Current()
    if #cur == 0 then add("(not loaded yet - open the Group Finder's Mythic+ tab and run it again)") end
    for _, a in ipairs(cur) do
      add(string.format("%d | %s | %s", a.id, tostring(a.name), a.def and ("addon: " .. a.def.key) or "NEW"))
    end
  end
  return table.concat(out, "\n")
end

function Verify:RunSeason()
  local text = self:BuildSeason()
  if ns.db then ns.db.lastSeason = text end
  if not pcall(ShowReport, text, "season data") then
    ns:Print("Could not open the report window; the data is in EnsembleDB.lastSeason after /reload.")
  end
  return text
end

