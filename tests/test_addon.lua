-- Headless scenario tests. Run with LuaJIT via lupa. ADDON_DIR is set by the runner.
-- Load order comes straight from the TOC, so a file added there is always tested.
local FILES = {}
for line in io.lines(ADDON_DIR .. "/Ensemble.toc") do
  local f = line:match("^%s*([%w_]+%.lua)%s*$")
  if f then FILES[#FILES + 1] = f end
end

local fails, passes = 0, 0
local function ok(cond, msg)
  if cond then passes = passes + 1 else fails = fails + 1; print("FAIL: " .. msg) end
end

local function boot(skipMeta)
  ALLFRAMES = {}
  local ns = {}
  for _, f in ipairs(FILES) do
    if not (skipMeta and f == "MetaData.lua") then
      local chunk = assert(loadfile(ADDON_DIR .. "/" .. f))
      chunk("Ensemble", ns)
    end
  end
  -- fire ADDON_LOADED / PLAYER_LOGIN on the boot frame
  for _, fr in ipairs(ALLFRAMES) do
    if fr._events.ADDON_LOADED then
      fr._scripts.OnEvent(fr, "ADDON_LOADED", "Ensemble")
      fr._scripts.OnEvent(fr, "PLAYER_LOGIN")
    end
  end
  -- The first-run tour would take over the window in every test; test 51 runs it on purpose.
  if ns.db and not KEEP_TOUR then ns.db.tourSeen = true end
  -- First-time tips and What's new (1.6.0) likewise; block 83 runs them on purpose.
  if ns.db and not KEEP_TIPS then
    ns.db.tipsSeen = {}
    for _, t in ipairs(ns.Tour and ns.Tour.TIPS or {}) do ns.db.tipsSeen[t.id] = true end
    ns.db.lastSeenVersion = ns.VERSION
  end
  -- Essentials is the default view since 1.7.0 and the Dungeon tab's role filter starts on
  -- "You"; the older blocks check the Everything layouts with every role, so the baseline is
  -- set here. Blocks 87 and later set KEEP_VIEW to test the defaults.
  if ns.db and not KEEP_VIEW then
    ns.db.settings.view = { composition = "everything", dungeons = "everything", plan = "everything" }
    ns.db.settings.walkRole = "ALL"
  end
  -- Tests only: `ns.state.keyLevelOverride = N` puts every dungeon at +N whatever else is going
  -- on. The addon keeps a level set by hand per dungeon (ns:SetKeyLevel; block 96).
  local keyLevel = ns.KeyLevel
  function ns:KeyLevel(dungeonKey)
    if self.state.keyLevelOverride then return self.state.keyLevelOverride, "forced by the test", "hand" end
    return keyLevel(self, dungeonKey)
  end
  return ns
end

local function hasFinding(r, pattern)
  for _, f in ipairs(r.findings) do if f.text:find(pattern) then return true end end
  return false
end
local function item(r, id)
  for _, it in ipairs(r.dungeon.items) do if it.req.id == id then return it end end
end

EnsembleDB = nil
local ns = boot()
local A, UD, DD = ns.Analysis, ns.UD, ns.Dungeons

-- Data integrity
ok(#DD:Validate() == 0, "DungeonData keys all valid")
ok(#DD.order == 8, "eight dungeons")
for _, key in ipairs(DD.order) do
  for _, req in ipairs(DD.list[key].requirements) do
    ok(UD:IsCap(req.need), key .. " need " .. tostring(req.need))
    for _, a in ipairs(req.alt or {}) do ok(UD:IsCap(a), key .. " alt " .. a) end
  end
end
local specCount = 0 for _ in pairs(UD.specs) do specCount = specCount + 1 end
ok(specCount == 40, "40 specs incl. Devourer (got " .. specCount .. ")")

-- 1. Five identical
local five = {} for i = 1, 5 do five[i] = { specID = 259 } end
local r = A:Analyze(five, nil, ns.db.settings)
ok(r.filled == 5, "five filled")
ok(#r.buffs.present == 0 and r.buffs.missing == nil, "5 rogues: no raid buffs present, none reported missing")
ok(not hasFinding(r, "raid buff"), "no missing-buff finding")
ok(hasFinding(r, "No battle resurrection"), "5x: no brez")
ok(hasFinding(r, "No Bloodlust"), "5x: no lust")
ok(hasFinding(r, "No Poison dispel") and hasFinding(r, "No Curse dispel"), "5x: dispel gaps")
ok(hasFinding(r, "melee%-only"), "5x: melee-only interrupts")
ok(hasFinding(r, "duplicate classes"), "5x: duplicate class")
ok(hasFinding(r, "one role"), "5x: stacked on one role")
print("5x summary: " .. r.summary)

-- 1b. Raid buffs are display-only
r = A:Analyze({ { specID = 73 }, { specID = 256 }, { specID = 62 } }, nil, ns.db.settings)
ok(#r.buffs.present == 3 and r.buffs.present[1].from ~= nil, "present buffs listed with provider")
local p1 = A:Penalty(r)
local r2 = A:Analyze({ { specID = 73 }, { specID = 256 }, { specID = 62 }, { specID = 259 } }, nil, ns.db.settings)
local r3 = A:Analyze({ { specID = 73 }, { specID = 256 }, { specID = 62 }, { specID = 269 } }, nil, ns.db.settings)
for _, f in ipairs(r3.findings) do ok(not f.text:find("Mystic Touch"), "buff never appears as a finding") end
for _, f in ipairs(r2.findings) do ok(f.check ~= "buffs", "no buffs check findings") end
-- 1c. Raid buff synergy
local function buff(r, key) for _, b in ipairs(r.buffs.present) do if b.key == key then return b end end end
r = A:Analyze({ { specID = 581 }, { specID = 256 }, { specID = 63 }, { specID = 258 }, { specID = 102 } }, nil, ns.db.settings)
local cb = buff(r, "CHAOS_BRAND")
ok(cb and cb.strength == "strong" and #cb.full >= 3, "Chaos Brand strong with 3 magic DPS")
ok(r.synergyPoints > 0, "synergy points counted")
r = A:Analyze({ { specID = 270 }, { specID = 63 }, { specID = 258 }, { specID = 102 } }, nil, ns.db.settings)
ok(buff(r, "MYSTIC_TOUCH").strength == "none", "Mystic Touch little value with all-magic group")
ok(buff(r, "ARCANE_INTELLECT").strength == "strong", "Arcane Intellect strong with int users")
local magicCore = { { specID = 63 }, { specID = 258 }, { specID = 102 } }
local withDH = A:Analyze({ magicCore[1], magicCore[2], magicCore[3], { specID = 577 } }, nil, ns.db.settings)
local withWW = A:Analyze({ magicCore[1], magicCore[2], magicCore[3], { specID = 269 } }, nil, ns.db.settings)
ok(withDH.synergyPoints > withWW.synergyPoints, "Havoc (Chaos Brand) out-synergizes Windwalker for casters")
local d = A:SynergyDelta(A:Analyze(magicCore, nil, ns.db.settings), withDH)
ok(d[1] and d[1].key == "CHAOS_BRAND" and d[1].long:find("Fire"), "synergy delta explains Chaos Brand")
r = A:Analyze({ { classFile = "DEMONHUNTER" }, { specID = 63 } }, nil, ns.db.settings)
ok(buff(r, "CHAOS_BRAND") ~= nil, "pending DH still shows Chaos Brand")
-- Suggestions mention synergy when it is a reason
local sug = A:SuggestClasses({ { specID = 66 }, { specID = 256 }, { specID = 63 }, { specID = 258 }, nil }, ns.SLOT_ROLES, nil, ns.db.settings, 40)
local mentions = false
for _, g in ipairs(sug) do for _, c in ipairs(g.classes) do for _, f in ipairs(c.reasons) do
  if f:find("Chaos Brand") or f:find("Arcane Intellect") or f:find("Battle Shout") then mentions = true end
end end end
ok(mentions, "suggestion reasons cite buff synergy")

-- 2. Partial
r = A:Analyze({ { specID = 73 }, { specID = 264 } }, nil, ns.db.settings)
ok(r.filled == 2 and r.summary:find("2/5"), "partial comp summary")
r = A:Analyze({}, "AltarOfFangs", ns.db.settings)
ok(r.filled == 0, "empty comp ok")

-- 3. Altar of Fangs, zero poison dispels
local noPoison = { { specID = 73 }, { specID = 256 }, { specID = 63 }, { specID = 71 }, { specID = 260 } }
r = A:Analyze(noPoison, "AltarOfFangs", ns.db.settings)
ok(#r.caps.dispel_poison == 0, "comp truly has no poison dispel")
local it = item(r, "AOF_ENVENOM_POISON")
ok(it and it.status == "missing", "AoF poison missing")
ok(r.dungeon.gaps[1].req.need == "dispel_poison", "poison is top gap (got " .. r.dungeon.gaps[1].req.id .. ")")
ok(r.summary:find("Poison") and r.summary:find("Envenom"), "summary mentions poison + Envenom: " .. r.summary)
print("AoF summary: " .. r.summary)
-- suggestions for the open slot prefer a poison dispeller
local slots = { { specID = 73 }, { specID = 256 }, { specID = 63 }, { specID = 71 }, nil }
local sugg = A:SuggestClasses(slots, ns.SLOT_ROLES, "AltarOfFangs", ns.db.settings, 5)
ok(#sugg == 1 and sugg[1].role == "DAMAGER" and #sugg[1].classes > 0, "suggestions returned for the open DPS slot")
local anyPoison = false
for _, c in ipairs(sugg[1].classes) do
  local p = UD:GetSpec(c.best)
  if p.caps.dispel_poison then anyPoison = true end
  print(string.format("  suggest %s %s (gain %.1f): %s", p.name, p.class, c.gain, table.concat(c.reasons, "; ")))
end
ok(anyPoison, "a suggestion adds a poison dispeller")
ok(UD:GetSpec(sugg[1].classes[1].best).caps.dispel_poison ~= nil, "top suggestion closes the poison gap")
-- Memoized: the same group returns the same answer; a settings change recomputes it.
local again = A:SuggestClasses(slots, ns.SLOT_ROLES, "AltarOfFangs", ns.db.settings, 5)
ok(again == sugg, "suggestions reused while nothing changed")
ns.db.settings.ignoredNeeds.dispel_poison = true
local without = A:SuggestClasses(slots, ns.SLOT_ROLES, "AltarOfFangs", ns.db.settings, 5)
ok(without ~= sugg, "ignoring a need recomputes the suggestions")
ns.db.settings.ignoredNeeds.dispel_poison = nil
do
  local mm, bm = UD:GetSpec(254), UD:GetSpec(253)
  local lust = mm.caps.bloodlust and mm.caps.bloodlust[1]
  ok(lust and lust.name == "Harrier's Cry" and not lust.pet and not lust.conditional and not lust.verify, "Marksmanship brings its own Bloodlust (Harrier's Cry), no pet needed")
  ok(mm.caps.freedom and mm.caps.freedom[1].talent and not mm.caps.freedom[1].pet, "Marksmanship Master's Call comes from a talent, not a pet")
  ok(bm.caps.bloodlust[1].name:find("Primal Rage", 1, true) and bm.caps.bloodlust[1].pet, "Beast Mastery keeps pet Primal Rage")
end

-- 12.1 class audit (Wowhead class guides)
do
  local function names(list) local t = {} for _, e in ipairs(list or {}) do t[#t + 1] = e.name end return table.concat(t, ",") end
  local function hasCC(id, n) for _, c in ipairs(UD:GetSpec(id).cc) do if c.name == n then return c end end end
  local mf = UD:GetSpec(250).caps.interrupt[1]
  ok(mf.talent and mf.core and not UD:IsSoft(mf), "core talent (Mind Freeze) is marked talent but counts as reliable")
  ok(UD:IsSoft(UD:GetSpec(103).caps.soothe[1]), "optional talent (Soothe) stays not guaranteed")
  local off = { countTalentSources = false }
  ok(UD:Sources(UD:GetSpec(250), "interrupt", off) ~= nil and UD:Sources(UD:GetSpec(103), "soothe", off) == nil,
    "'count talent sources' off still keeps core talents, drops optional ones")
  local rd = UD:GetSpec(105).caps
  ok(not rd.dispel_curse[1].talent and not rd.dispel_poison[1].talent, "Resto Druid gets Improved Nature's Cure free")
  for _, id in ipairs({ 62, 63, 64 }) do
    ok(hasCC(id, "Dragon's Breath") and hasCC(id, "Supernova") and not hasCC(id, "Blast Wave"), "mage " .. id .. ": Dragon's Breath/Supernova choice, no Blast Wave")
  end
  local dev = UD:GetSpec(1480)
  ok(hasCC(1480, "Void Nova") and not hasCC(1480, "Chaos Nova") and not dev.caps.interrupt[1].verify, "Devourer: Void Nova, kit confirmed")
  ok(not hasCC(260, "Between the Eyes"), "Outlaw: Between the Eyes no longer a stun")
  ok(not hasCC(258, "Psychic Horror") and not hasCC(254, "Bursting Shot") and not hasCC(254, "Scatter Shot"), "Psychic Horror and Bursting Shot removed, Scatter Shot PvP-only")
  local ts = hasCC(262, "Thunderstorm")
  ok(ts and not ts.verify and not hasCC(263, "Thunderstorm") and not hasCC(264, "Thunderstorm"), "Thunderstorm: Elemental only, confirmed")
  ok(not hasCC(577, "Fel Eruption") and not hasCC(581, "Fel Eruption") and not hasCC(1480, "Fel Eruption"), "Fel Eruption removed from the game")
  local sw = 0
  for _, c in ipairs(UD:GetSpec(73).cc) do if c.name == "Shockwave" then sw = sw + 1 end end
  ok(sw == 1 and hasCC(73, "Disrupting Shout"), "Prot Warrior: one Shockwave, plus Disrupting Shout")
  local mmI = hasCC(254, "Intimidation")
  local ros = UD:GetSpec(254).caps.external_defensive[1]
  ok(mmI and not mmI.pet and ros.name == "Roar of Sacrifice" and ros.talent and not ros.pet, "Marksmanship: petless Intimidation and Roar of Sacrifice")
  ok(UD:GetSpec(253).caps.freedom[1].conditional == "Cunning pet out", "BM Master's Call needs a Cunning pet")
  ok(UD:GetSpec(66).caps.battle_rez and UD:GetSpec(70).caps.battle_rez, "Intercession on every Paladin spec")
  ok(names(UD:GetSpec(66).caps.interrupt):find("Avenger's Shield", 1, true), "Prot Paladin: Avenger's Shield interrupt")
  ok(UD:GetSpec(1468).caps.soothe and UD:GetSpec(270).caps.soothe, "Evoker and Monk soothes added (talent)")
  ok(not UD:GetSpec(265).caps.dispel_magic[1].verify, "Singe Magic (Imp) confirmed")
  -- every interrupt is either baseline, a core talent, a pet or a known long/optional source
  local bad = {}
  for id, p in pairs(UD.specs) do
    for _, e in ipairs(p.caps.interrupt or {}) do
      if e.talent and not e.core and e.name ~= "Avenger's Shield" then bad[#bad + 1] = id .. ":" .. e.name end
    end
  end
  ok(#bad == 0, "primary interrupts are reliable: " .. table.concat(bad, " "))
end

-- 4. alt capability: Paralyzing Shots via freedom
r = A:Analyze({ { specID = 70 }, { specID = 72 } }, "AltarOfFangs", ns.db.settings)
it = item(r, "AOF_PARALYZE")
ok(#r.caps.dispel_magic == 0, "ret+fury has no magic dispel")
-- Blessing of Freedom is an optional talent in 12.1 (choice node), so freedom alone is thin.
ok(it.status == "thin", "Paralyzing Shots: talent-only freedom is thin (got " .. it.status .. ")")

-- 5. needs_verification never "missing"; returning dungeons not falsely clean
for _, key in ipairs({ "RubyLifePools", "KingsRest", "TempleOfSethraliss" }) do
  r = A:Analyze(noPoison, key, ns.db.settings)
  for _, x in ipairs(r.dungeon.items) do
    if x.unconfirmed then ok(x.status ~= "missing", key .. " " .. x.req.id .. " unconfirmed but missing") end
  end
  ok(#r.dungeon.gaps > 0 or r.dungeon.incomplete or r.dungeon.unconfirmedCount == 0 or r.summary:find("unconfirmed"), key .. " not falsely clean")
  print(key .. ": " .. r.summary)
end
-- synthetic all-unverified dungeon
DD.list.FakeDungeon = { name = "Fake", requirements = {
  { id = "F1", need = "dispel_bleed", severity = "critical", minProviders = 1, source = "x", confidence = "needs_verification" } } }
r = A:Analyze({ { specID = 71 } }, "FakeDungeon", ns.db.settings)
ok(r.dungeon.incomplete, "fake dungeon incomplete")
ok(r.dungeon.items[1].status == "thin", "unverified gap capped at thin")
ok(r.summary:find("incomplete"), "summary says incomplete")
DD.list.FakeDungeon = nil

-- 6. nil / unknown dungeon
r = A:Analyze(noPoison, nil, ns.db.settings); ok(r.dungeon == nil, "nil dungeon")
r = A:Analyze(noPoison, "Nope", ns.db.settings); ok(r.dungeon.unknown, "unknown dungeon flagged")

-- 7. A Paladin's fallback brez
r = A:Analyze({ { specID = 65 }, { specID = 71 } }, nil, ns.db.settings)
ok(r.brez.fallbackOnly and hasFinding(r, "Intercession"), "Intercession is fallback-only")
r = A:Analyze({ { specID = 65 }, { specID = 250 } }, nil, ns.db.settings)
ok(r.brez.count == 1 and not r.brez.fallbackOnly, "Intercession ignored when DK present")

-- 8. Pending spec member
r = A:Analyze({ { classFile = "PALADIN" }, { specID = 71 } }, "AltarOfFangs", ns.db.settings)
ok(r.pendingCount == 1, "pending counted")
ok(#r.caps.freedom == 1, "pending paladin still provides class-wide freedom")
ok(#r.caps.interrupt == 1, "pending paladin not credited with Rebuke (Holy lacks it)")

-- 9. Category toggles
ns.db.settings.dungeonCategories.dispels = false
r = A:Analyze(noPoison, "AltarOfFangs", ns.db.settings)
ok(item(r, "AOF_ENVENOM_POISON") == nil and r.dungeon.hidden > 0, "dispel category hidden")
ns.db.settings.dungeonCategories.dispels = true

-- 10. Share strings
local s = ns.Share.Encode("My: comp", { 73, 264, 62, 0, 259 }, "KingsRest")
local d = ns.Share.Decode(s)
ok(d and d.name == "My  comp" and d.slots[2] == 264 and d.slots[4] == 0 and d.dungeon == "KingsRest", "share roundtrip")
ok(ns.Share.Decode(s:gsub("264", "265")) == nil, "tampered string rejected")
ok(ns.Share.Decode("garbage") == nil, "garbage rejected")

-- 11. Live tracking: join, pending spec, inspect, leave + replace
ROSTER = {
  player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
  party1 = { guid = "A", name = "Ann", class = "SHAMAN", role = "HEALER" },
  party2 = { guid = "B", name = "Bob", class = "MAGE", role = "DAMAGER" },
}
LISTING = "Murder Row (Mythic Keystone)"
ns.db.selectedDungeon = "NONE"
local UI = ns.UI
UI:Show("live")
RunTimers()
local T = ns.Tracker
ok(T.enabled, "tracker enabled in live tab")
ok(#T.members == 3, "3 members tracked")
local pend = 0 for _, m in ipairs(T.members) do if m.pending then pend = pend + 1 end end
ok(pend == 2, "2 pending specs before inspect")
ok(#NOTIFIED >= 1, "inspect requested")
local eff, src = ns:GetEffectiveDungeon()
ok(eff == "MurderRow" and src == "auto", "auto-detected listing dungeon")
ok(#T.applicants == 1 and T.applicants[1].specID == 264, "applicant spec read")
-- inspect returns
INSPECT_CACHE.A = 264
local trackerFrame
for _, fr in ipairs(ALLFRAMES) do if fr._events.INSPECT_READY then trackerFrame = fr end end
trackerFrame._scripts.OnEvent(trackerFrame, "INSPECT_READY", "A")
RunTimers()
local annSpec
for _, m in ipairs(T.members) do if m.name == "Ann" then annSpec = m.specID end end
ok(annSpec == 264, "inspect resolved Ann's spec")
-- Bob leaves, Cid joins
ROSTER.party2 = { guid = "C", name = "Cid", class = "ROGUE", role = "DAMAGER" }
trackerFrame._scripts.OnEvent(trackerFrame, "GROUP_ROSTER_UPDATE")
trackerFrame._scripts.OnEvent(trackerFrame, "GROUP_ROSTER_UPDATE")
trackerFrame._scripts.OnEvent(trackerFrame, "GROUP_ROSTER_UPDATE")
RunTimers()
local names = {}
for _, m in ipairs(T.members) do names[#names + 1] = m.name end
local joined = table.concat(names, ",")
ok(not joined:find("Bob") and joined:find("Cid"), "roster replaced: " .. joined)
local comp = T:GetComp()
r = A:Analyze(comp, ns:GetEffectiveDungeon(), ns.db.settings)
ok(r.filled == 3, "live analysis has 3 members")
-- manual selection beats auto
ns:SetManualDungeon("AltarOfFangs")
eff, src = ns:GetEffectiveDungeon()
ok(eff == "AltarOfFangs" and src == "manual", "manual wins over listing")
RunTimers()
LISTING = nil
trackerFrame._scripts.OnEvent(trackerFrame, "LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
ok(ns.state.liveDungeon == "AltarOfFangs" and ns:GetEffectiveDungeon() == "AltarOfFangs", "manual not overwritten when listing goes away")
ok(T.hosting == false, "not hosting after delist")

-- 12. UI smoke over every tab, both views, with and without dungeon
for _, view in ipairs({ "everything", "essentials" }) do
  ns.db.settings.view = { composition = view, dungeons = view, plan = view }
  for _, tab in ipairs({ "builder", "live", "applicants", "dungeons", "plan", "history", "settings" }) do
    UI:Show(tab); RunTimers()
  end
end
ok(not T.enabled, "tracker disabled after leaving live tab")
UI:Show("builder"); RunTimers()
ns.db.currentComp = { 73, 256, 63, 71, 260 }
UI.cp.nameBox:SetText("Test")
UI:SaveCurrent(); UI:SaveCurrent()
ok(#ns.db.savedComps == 1, "save with same name updates in place")
do -- planner actions fit their column (Saved used to run into Needs)
  local cp, g = UI.cp, 6
  local top = cp.nameBox:GetWidth() + g + cp.saveBtn:GetWidth() + g + cp.savedBtn:GetWidth()
  local bottom = cp.exportBtn:GetWidth() + g + cp.clearBtn:GetWidth() + g + cp.copyLiveBtn:GetWidth()
  ok(top == bottom and top == cp.actionsRowW and top <= cp.actions:GetWidth()
    and cp.savedBtn:GetWidth() == cp.copyLiveBtn:GetWidth(), "Save/Saved row fits the column and lines up with the row below: " .. top .. "/" .. cp.actions:GetWidth())
end
local okImp = UI:ImportString(ns.Share.Encode("Other", { 581, 264, 62, 1473, 259 }, "NONE"))
ok(okImp and #ns.db.savedComps == 2, "import adds a comp")
ok(UI.pages.saved == nil and UI.tabButtons.saved == nil and UI.tabButtons.composition and UI.tabButtons.plan, "tabs: Saved folded into Composition, Plan added")
UI:Hide()
ok(not T.enabled, "tracker off when hidden")

-- 13. Meta feature removed: no tab, no data
ok(ns.MetaData == nil and UI.pages.meta == nil and UI.GetMeta == nil, "meta feature fully removed")
-- 14. Persistence across /reload (same SavedVariables table, fresh addon state)
ns.db.selectedDungeon = "KingsRest"
local before = #ns.db.savedComps
local ns2 = boot()
ok(ns2.db.selectedDungeon == "KingsRest", "dungeon persists")
ok(#ns2.db.savedComps == before, "saved comps persist")
ns2.UI:Show("builder"); RunTimers(); ns2.UI:Hide()

-- 15. Damaged saved data is cleaned up on load
EnsembleDB = { savedComps = { { name = "Alpha", slots = { 73 } }, "junk" }, currentComp = "x" }
local ns3 = boot()
ok(ns3.db.schema == 5, "schema set")
ok(#ns3.db.savedComps == 1 and ns3.db.savedComps[1].name == "Alpha", "junk comp dropped")
ok(ns3.db.savedComps[1].slots[5] == 0, "short slots padded")
ok(type(ns3.db.currentComp) == "table" and ns3.db.currentComp[1] == 0, "bad currentComp reset")

-- 16. Slash commands
ns3:SetManualDungeon("TempleOfSethraliss")
ok(ns3.db.selectedDungeon == "TempleOfSethraliss", "dungeon picked")
SlashCmdList.ENSEMBLE("reset")
ok(ns3.db.selectedDungeon == "TempleOfSethraliss", "reset needs confirm")
SlashCmdList.ENSEMBLE("reset confirm")
ok(ns3.db.selectedDungeon == "AUTO", "reset confirm works")


-- 17. Applicant fit (new feature)
do
  EnsembleDB = nil
  local nsF = boot()
  local Fit, TT, UIF = nsF.ApplicantFit, nsF.Tracker, nsF.UI
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
    party2 = { guid = "M", name = "Mia", class = "MAGE", role = "DAMAGER" },
  }
  INSPECT_CACHE = { H = 256, M = 63 }
  LISTING = "Altar of Fangs (Mythic Keystone)"
  APPLICANTS = {
    [1] = { { name = "Shamy", class = "SHAMAN", role = "HEALER", spec = 264 } },
    [2] = { { name = "Stabby", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3100 } },
    [3] = { { name = "Kitty", class = "DRUID", role = "DAMAGER", spec = 103 } },
    [4] = { { name = "Pally", class = "PALADIN", role = "DAMAGER", spec = nil } },
    [5] = { { name = "Bear", class = "DRUID", role = "TANK", spec = 104 }, { name = "Arc", class = "MAGE", role = "DAMAGER", spec = 62 } },
    [6] = { { name = "Smash", class = "WARRIOR", role = "DAMAGER", spec = 71 } },
  }
  UIF:Show("applicants"); RunTimers()
  ok(TT.enabled and TT.hosting, "applicants tab enables tracker")
  local ctx, evals = Fit:ForLiveGroup()
  ok(ctx.dungeonKey == "AltarOfFangs", "fit uses listing dungeon")
  ok(ctx.open.DAMAGER == 2 and ctx.open.TANK == 0 and ctx.open.HEALER == 0, "open roles: 2 dps")
  local by = {}
  for _, ev in ipairs(evals) do by[ev.applicantID] = ev
    print(string.format("  #%d %-10s %3d %-9s %s", ev.applicantID, ev.members[1].name, ev.score, ev.rating.key, ev.headline))
  end
  ok(#evals == 6, "six applications")
  ok(evals[1].applicantID == 3 and by[3].rating.key == "great", "feral druid ranked first and great")
  ok(by[3].headline:find("Poison"), "feral headline is the poison gap: " .. by[3].headline)
  local hasPoisonFix = false
  for _, f in ipairs(by[3].dungeonFixes) do if f.cap == "dispel_poison" then hasPoisonFix = true end end
  ok(hasPoisonFix, "feral dungeon fix lists poison dispel")
  local hasBuff = false
  for _, c in ipairs(by[3].complements) do if c.text:find("Mark of the Wild") then hasBuff = true end end
  ok(hasBuff, "feral complement: adds Mark of the Wild (informational)")
  for _, c in ipairs(by[3].complements) do if c.text:find("Mark of the Wild") then ok(c.weight == 1, "buff complement is low weight") end end
  ok(by[1].roleConflict and by[1].rating.key == "poor", "healer applicant with healer present is poor")
  ok(by[5].roleConflict and by[5].rating.key == "poor", "duo with a tank is poor (tank taken)")
  ok(evals[#evals].roleConflict and evals[#evals - 1].roleConflict, "conflicts sorted last")
  ok(by[2].score < by[3].score and by[2].rating.key ~= "great", "rogue rated below druid")
  ok(by[4].pending, "class-only applicant marked pending")
  -- Applicant synergy: Havoc applicant into a caster-heavy party
  local syn = false
  for _, c in ipairs(by[3].complements) do if c.synergy and c.text:find("Battle Shout") then syn = true end end
  ok(syn, "feral applicant: benefits from your Battle Shout")
  local samec = false
  for _, o in ipairs(by[6].overlaps) do if o:find("Same class") and o:find("Battle Shout") then samec = true end end
  ok(samec, "warrior overlap with existing warrior noted")
  ok(#by[3].brings > 3, "brings list populated")
  -- Pick rating (1.2.0): look-ahead no longer props up the score. The rogue adds only the third
  -- kick for Toxic Atrophy (three casts back to back), so it is Poor; "Group after:" carries the rest.
  ok(by[2].rating.key == "poor" and by[2].headline:find("^Shores up Interrupt for .*Toxic Atrophy"), "rogue: poor pick, headline says what it adds")
  ok(by[2].groupAfter.status == "missing" and by[2].groupAfter.text:find("Poison", 1, true) and by[2].groupAfter.slots == 1,
    "rogue: group after = missing Poison dispel, 1 slot open (" .. by[2].groupAfter.text .. ")")
  ok(by[2].potential == nil and by[2].fitScore == by[2].score, "no look-ahead part in the score")
  ok(#(Fit:BestPartners(ctx, by[2]) or {}) == 1 and #by[2].bestPartners == 1, "best partner suggested for remaining slot")
  -- Only one DPS slot left: no lookahead, rogue no longer good.
  ROSTER.party3 = { guid = "D", name = "Dee", class = "DEMONHUNTER", role = "DAMAGER" }
  INSPECT_CACHE.D = 577
  for _, fr in ipairs(ALLFRAMES) do if fr._events.INSPECT_READY then fr._scripts.OnEvent(fr, "GROUP_ROSTER_UPDATE") end end
  RunTimers()
  local _, ev1 = Fit:ForLiveGroup()
  local b1 = {}
  for _, ev in ipairs(ev1) do b1[ev.applicantID] = ev end
  -- 12.1 data: Feral's Soothe/Stampeding Roar/Maim are optional talents, so a Retribution
  -- Paladin (reliable Cleanse Toxins) is now the best last pick; Feral still rates well.
  ok((b1[3].rating.key == "great" or b1[3].rating.key == "good") and b1[2].rating.key == "poor" and b1[2].potential == nil,
    "last slot: druid good or better, rogue poor (got " .. b1[3].rating.key .. " / " .. b1[2].rating.key .. " " .. b1[2].score .. ")")
  ROSTER.party3 = nil
  for _, fr in ipairs(ALLFRAMES) do if fr._events.INSPECT_READY then fr._scripts.OnEvent(fr, "GROUP_ROSTER_UPDATE") end end
  RunTimers()
  -- Cache: same inputs reuse, settings change recomputes
  local c1 = select(1, Fit:ForLiveGroup()); local c2 = select(1, Fit:ForLiveGroup())
  ok(c1 == c2, "fit cache reused")
  nsF.db.settings.countTalentSources = false
  nsF:Fire("SETTINGS_CHANGED")
  ok(select(1, Fit:ForLiveGroup()) ~= c1, "settings change invalidates fit cache")
  nsF.db.settings.countTalentSources = true
  -- Key level
  nsF.state.keyLevelOverride = 15
  local ctx2, evals2 = Fit:ForLiveGroup()
  local note = false
  for _, n in ipairs(evals2[1].notes) do if n:find("%+15") then note = true end end
  ok(ctx2.keyLevel == 15 and note, "high key note")
  nsF.state.keyLevelOverride = nil
  -- No dungeon: still works
  LISTING = "Unknown Place"; nsF.db.settings.liveAutoDungeon = false
  local ctx3, evals3 = Fit:ForLiveGroup()
  ok(ctx3.dungeonKey == nil and #evals3 == 6 and evals3[1].dungeonName == nil, "fit without a dungeon")
  nsF.db.settings.liveAutoDungeon = true; LISTING = "Altar of Fangs (Mythic Keystone)"
  -- UI paths
  UIF.ap.selected = 5; UIF:Refresh(); RunTimers()
  UIF:StepKeyLevel(1); RunTimers()
  UIF:Show("live"); RunTimers()
  UIF:Show("applicants"); RunTimers()
  -- Group Finder panel lifecycle
  PVEFrame:Show(); RunTimers()
  ok(UIF.fp and UIF.fp:IsShown(), "finder panel shown when Group Finder opens while hosting")
  ok(TT:IsHeldBy("finder"), "finder holds tracker")
  UIF:Hide(); RunTimers()
  ok(TT.enabled, "tracker stays on for finder panel after window closes")
  nsF.db.settings.applicantPanel = false; UIF:UpdateFinderPanel(); RunTimers()
  ok(not UIF.fp:IsShown() and not TT:IsHeldBy("finder") and TT:IsHeldBy("tooltip"), "setting off hides panel; tracker kept only for Group Finder tooltips")
  nsF.db.settings.applicantPanel = true; UIF:UpdateFinderPanel(); RunTimers()
  ok(UIF.fp:IsShown(), "setting on shows it again")
  -- Movable panel: docked by default, drag undocks and saves, Dock re-attaches
  ok(UIF.fp._point and UIF.fp._point[2] == PVEFrame and not UIF.fp.dock:IsShown(), "panel docked to Group Finder by default")
  -- Default dock: under the Group Finder (clear of add-ons attached to its right edge), two columns
  ok(UIF.fp._point[1] == "TOPLEFT" and UIF.fp._point[3] == "BOTTOMLEFT" and UIF.fp._point[5] < -20, "docked below the Group Finder's tabs")
  PVEFrame._w = 563; UIF:RefreshFinderPanel()
  ok(UIF.fp:GetWidth() == 563, "as wide as the Group Finder")
  local r1, r2, r3 = UIF.fp.rows[1]._point, UIF.fp.rows[2]._point, UIF.fp.rows[3]._point
  ok(r1[2] == r3[2] and r2[2] > r1[2] and r2[3] == r1[3] and r3[3] < r1[3], "applicants laid out in two columns")
  ok(UIF.fp.side:IsShown() and UIF.fp.side.text:GetText() == "Dock right", "switch-side button shown while docked")
  UIF.fp.side:Click(); RunTimers(); UIF:RefreshFinderPanel()
  ok(nsF.db.settings.finderPanel.side == "right" and UIF.fp._point[3] == "TOPRIGHT" and UIF.fp:GetWidth() == 280, "right side: single column")
  UIF.fp.side:Click(); RunTimers(); UIF:RefreshFinderPanel()
  ok(nsF.db.settings.finderPanel.side == "below" and UIF.fp._point[3] == "BOTTOMLEFT", "side button flips back below")
  UIF.fp._left, UIF.fp._top = 300, 500
  UIF.fp._scripts.OnDragStart(UIF.fp); UIF.fp._scripts.OnDragStop(UIF.fp); RunTimers()
  local fpPos = nsF.db.settings.finderPanel
  ok(fpPos.docked == false and fpPos.x == 300 and fpPos.y == 500, "drag saves position and undocks")
  ok(UIF.fp._point[2] == UIParent and UIF.fp._point[4] == 300 and UIF.fp.dock:IsShown(), "panel placed at saved spot with Dock button")
  UIF:RefreshFinderPanel()
  ok(UIF.fp._point[2] == UIParent, "refresh keeps the moved position")
  UIF.fp.dock:Click(); RunTimers()
  ok(fpPos.docked and UIF.fp._point[2] == PVEFrame and not UIF.fp.dock:IsShown(), "Dock button re-attaches")
  fpPos.docked = false; UIF:PositionFinderPanel()
  UIF.fp.dock:Click()
  ok(fpPos.docked and UIF.fp._point[2] == PVEFrame, "Dock re-attaches again")
  PVEFrame:Hide(); RunTimers()
  ok(not UIF.fp:IsShown() and not TT.enabled, "closing Group Finder hides panel and releases tracker")
  -- Not hosting
  LISTING = nil
  UIF:Show("applicants"); RunTimers()
  ok(not TT.hosting, "not hosting state")
  UIF:Hide()
end

-- 18. Ability links, icons, tooltips, dungeon icons
do
  MythicCompDB = nil
  local nsL = boot()
  local Links, UD2, UIL = nsL.Links, nsL.UD, nsL.UI
  local mf = Links:Ability("Mind Freeze", "interrupt")
  ok(mf:find("|Haddon:Ensemble:a:47528:interrupt:Mind Freeze|h", 1, true) and mf:find("|T" .. (1000000 + 47528), 1, true),
    "class ability link with icon + type")
  ok(mf:find(Links.TYPES.interrupt.hex, 1, true), "colored by type")
  local sl = Links:Ability("Spell Lock (Felhunter)", "interrupt")
  ok(sl:find(":19647:", 1, true) and sl:find("Spell Lock (Felhunter)", 1, true), "suffix stripped for ID, kept for display")
  UD2.SPELL_IDS["Kick"] = 999999
  ok(Links:Ability("Kick", "interrupt"):find(":1766:", 1, true), "stale ID falls back to player's spell by name")
  UD2.SPELL_IDS["Kick"] = 1766
  local hx = Links:Decorate("Hex (Phantom Hex Priest)", "curse")
  local n = 0 for _ in hx:gmatch("|Haddon") do n = n + 1 end
  ok(n == 1 and hx:find(":270492:curse:Hex|h", 1, true) and hx:find("(Phantom Hex Priest)", 1, true), "Hex linked once, not inside NPC name")
  local hv = Links:Decorate("Hex Volley (Risen Hexer)", "interrupt")
  ok(hv:find(":269972:interrupt:Hex Volley|h", 1, true), "longest name wins")
  local ev = Links:Decorate("Envenom DoTs (High Evolutionist)", "poison")
  ok(ev:find(":1307571:poison:Envenom|h", 1, true) and ev:find("|T" .. (1000000 + 1307571), 1, true), "Altar of Fangs ability now has its real icon")
  local multi = Links:Decorate("Ancestral Fury (Shadow-Borne Champion), Bestial Berserk (Queen Patlaa)", "enrage")
  ok(multi:find("Ancestral Fury|h", 1, true) and multi:find("Bestial Berserk|h", 1, true), "abilities after a paren group still linked")
  ok(Links:Buff("CHAOS_BRAND"):find(":1490:buff:Chaos Brand|h", 1, true), "buff link")
  -- Analysis output carries links
  local r = nsL.Analysis:Analyze({ { specID = 73 }, { specID = 256 }, { specID = 63 } }, "AltarOfFangs", nsL.db.settings)
  ok(r.summary:find(":1307571:poison:Envenom|h", 1, true), "summary links the ability with the requirement's type")
  local lbl = nsL.Analysis.Labels(r.caps.interrupt, "interrupt")
  ok(lbl[1]:find("|Haddon:Ensemble:a:", 1, true), "provider labels are links")
  local found = false
  for _, it in ipairs(r.dungeon.items) do
    for _, l in ipairs(nsL.Analysis.Labels(it.providers, it.req.need)) do if l:find("|Haddon:Ensemble:a:", 1, true) then found = true end end
  end
  ok(found, "dungeon providers name their ability as a link")
  -- Tooltip handler
  local f = CreateFrame("Frame")
  Links:Enable(f)
  ok(f._scripts.OnHyperlinkEnter ~= nil, "hyperlink scripts installed")
  local lines, spellShown = {}, nil
  GameTooltip.SetSpellByID = function(_, id) spellShown = id end
  GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
  f._scripts.OnHyperlinkEnter(f, "addon:Ensemble:e:270492:curse:Hex")
  ok(spellShown == 270492 and lines[1]:find("Curse debuff"), "tooltip shows the spell and its type")
  spellShown, lines = nil, {}
  GameTooltip.SetText = function(_, t) lines[#lines + 1] = "T:" .. t end
  f._scripts.OnHyperlinkEnter(f, "addon:Ensemble:e:0:poison:Envenom")
  ok(spellShown == nil and lines[1] == "T:Envenom" and lines[2]:find("Poison"), "name-only tooltip when ID unknown")
  -- Dungeon icons
  ok(UIL:DungeonIcon("AltarOfFangs") == 7001 and UIL:DungeonIcon("KingsRest") == 7002, "in-game dungeon icons by map ID")
  local savedMap = DUNGEON_MAPS[587]; DUNGEON_MAPS[587] = nil
  ok(tostring(UIL:DungeonIcon("MurderRow")):find("Hourglass"), "keystone fallback when the map data isn't loaded")
  DUNGEON_MAPS[587] = savedMap
  ok(UIL:DungeonLabel("AltarOfFangs"):find("|T7001:16:16", 1, true), "dungeon label shows icon")
  UIL:Show("builder"); RunTimers(); UIL:Show("applicants"); RunTimers(); UIL:Hide()
end

-- 19. Second data pass
do
  MythicCompDB = nil
  local nsD = boot()
  local DDx, Lx = nsD.Dungeons, nsD.Links
  ok(#DDx:Validate() == 0, "all requirements valid after second pass")
  local function has(key, id) for _, r in ipairs(DDx.list[key].requirements) do if r.id == id then return r end end end
  ok(has("RubyLifePools", "RLP_ICE_BULWARK") == nil and has("RubyLifePools", "RLP_TEMPEST_STORMSHIELD") == nil, "contradicted purge guesses removed")
  for _, id in ipairs({ "AOF_PIERCING_HISS", "AOF_MASS_ENVENOM", "AOF_EVOLVE" }) do ok(has("AltarOfFangs", id), id) end
  for _, id in ipairs({ "DN_HEALING_BREEZE", "DN_FRIGID_ROAR", "DN_ARC_LIGHTNING", "DN_FREEDOM" }) do ok(has("DenOfNalorakk", id), id) end
  for _, id in ipairs({ "KR_HUNTING_LEAP", "KR_GROUP_DAMAGE", "TOS_KNOT_OF_SNAKES", "RLP_TANK", "VA_MAD_SHRIEK", "BV_SCREECH", "MR_FEL_CRAZED" }) do
    local found = false
    for _, k in ipairs(DDx.order) do if has(k, id) then found = true end end
    ok(found, id)
  end
  local den = Lx:Decorate("Lightning Bolt (Stormbound Mystic)", "interrupt", "DenOfNalorakk")
  local tos = Lx:Decorate("Lightning Bolt (Storm Adept)", "interrupt", "TempleOfSethraliss")
  ok(den:find(":1246687:", 1, true) and tos:find(":1291262:", 1, true), "per-dungeon spell IDs for shared names")
  ok(Lx:Decorate("Hunting Leap (Thorny Saptor)", "cc", "TheBlindingVale"):find(":1303039:", 1, true)
     and Lx:Decorate("Hunting Leap (Honored Raptor)", "cc", "KingsRest"):find(":270500:", 1, true), "Hunting Leap differs per dungeon")
  ok(Lx:Decorate("Back to Work! (Keen Taskmaster)", "enrage", "MurderRow"):find(":1216970:enrage:Back to Work!|h", 1, true), "name with ! links")
end

-- 20. Ability tracker pass
do
  MythicCompDB = nil
  local nsT = boot()
  local DDt, A2 = nsT.Dungeons, nsT.Analysis
  ok(#DDt:Validate() == 0, "valid after tracker pass")
  local function req(key, id) for _, r in ipairs(DDt.list[key].requirements) do if r.id == id then return r end end end
  local ta = req("AltarOfFangs", "AOF_TOXIC_ATROPHY")
  ok(ta.confidence == "verified" and ta.minProviders == 3, "Toxic Atrophy confirmed interruptible, three kicks for its three casts")
  ok(req("AltarOfFangs", "AOF_FREEDOM") and req("TheBlindingVale", "BV_FREEDOM") and req("VoidscarArena", "VA_FREEDOM"), "freedom checks added")
  ok(req("TheBlindingVale", "BV_POTAD_TOSS") and req("VoidscarArena", "VA_SHELL_GUARD"), "stop checks added")
  ok(req("DenOfNalorakk", "DN_GLACIAL_TOMB") == nil and req("DenOfNalorakk", "DN_FREEDOM").source:find("Rimeshatter"), "Den freedom merged")
  ok(DDt.SPELL_IDS["A Knot of Snakes"] == 1290031 and DDt.SPELL_IDS["Knot of Snakes"] == nil, "Knot of Snakes renamed with real ID")
  -- No ability is left without an ID
  local zero = {}
  for name, id in pairs(DDt.SPELL_IDS) do if id == 0 then zero[#zero + 1] = name end end
  ok(#zero == 0, "every dungeon ability has a spell ID: " .. table.concat(zero, ","))
  -- A group with Blessing of Freedom covers the new freedom checks; one without shows them
  local withPal = A2:Analyze({ { specID = 66 }, { specID = 256 }, { specID = 63 } }, "VoidscarArena", nsT.db.settings)
  local without = A2:Analyze({ { specID = 73 }, { specID = 256 }, { specID = 63 } }, "VoidscarArena", nsT.db.settings)
  local function status(r, id) for _, it in ipairs(r.dungeon.items) do if it.req.id == id then return it.status end end end
  ok(status(withPal, "VA_FREEDOM") == "covered" and status(without, "VA_FREEDOM") == "missing", "freedom check works")
end

-- 21. Appearance: theme, scale, lock
do
  MythicCompDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  local nsA = boot()
  local UIA = nsA.UI
  ok(nsA.db.settings.theme.hex == "7EB7FF", "theme defaults")
  local r, g, b = UIA.HexToRGB("#A78BFA")
  ok(r and UIA.RGBToHex(r, g, b) == "A78BFA" and UIA.HexToRGB("zzz") == nil, "hex conversion")
  UIA:Show("settings"); RunTimers()
  ok(UIA.SetThemeHex("a78bfa"), "set theme hex")
  ok(nsA.db.settings.theme.hex == "A78BFA", "hex saved normalized")
  ok(UIA.titleText:GetText() == "Ensemble", "title stays the plain white name when the accent changes")
  ok(UIA.tabButtons.settings.line._color[1] > 0.6 and UIA.tabButtons.settings.line._color[3] > 0.95, "registered accent recolored")
  local sc = UIA.subtitleText._color
  ok(sc and math.abs(sc[1] - 0xA7 / 255) < 0.01 and math.abs(sc[2] - 0x8B / 255) < 0.01 and math.abs(sc[3] - 0xFA / 255) < 0.01,
    "window subtitle follows the chosen accent color")
  ok(not UIA.SetThemeHex("12345"), "invalid hex rejected")
  RAID_CLASS_COLORS = setmetatable({ WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }, { __index = function() return { r = 1, g = 1, b = 1 } end })
  nsA.db.settings.theme.classColor = true; UIA:ApplyTheme(); RunTimers()
  ok(UIA.tabButtons.settings.line._color[1] > 0.7 and UIA.tabButtons.settings.line._color[3] < 0.5, "class color applied")
  ok(UIA.subtitleText._color[1] > 0.7 and UIA.subtitleText._color[3] < 0.5, "window subtitle follows the class color")
  UIA.SetThemeHex(UIA.PRESETS[3].hex)
  ok(nsA.db.settings.theme.classColor == false and nsA.db.settings.theme.hex == "7CE36A", "preset clears class color")
  -- Resizing adds room; text size is separate
  ok(nsA.db.settings.window.width == 952 and nsA.db.settings.window.height == 630 and nsA.db.settings.textSize == 100, "size/text defaults")
  UIA:SetWindowSize(1400, 900); RunTimers()
  ok(UIA.frame._w == 1400 and UIA.frame._h == 900 and nsA.db.settings.window.width == 1400, "window resized")
  ok(UIA.frame:GetScale() == 1, "resizing never scales")
  UIA:SetWindowSize(300, 200)
  ok(nsA.db.settings.window.width == UIA.MIN_W and nsA.db.settings.window.height == UIA.MIN_H, "minimum size enforced")
  UIA:SetWindowSize(1400, 900)
  ok(UIA.pl.leftPanel._w > 400, "extra width widens the Plan tab's columns: " .. tostring(UIA.pl.leftPanel._w))
  local before = UIA.cp.sumTitle._fontSize
  UIA:SetTextSize(120); RunTimers()
  ok(UIA.logo and UIA.LOGO == "Interface\\AddOns\\Ensemble\\Media\\LogoMark", "window header shows the addon logo")
  ok(UIA.subtitleText and UIA.subtitleText:GetText() == "A Mythic+ Companion" and UIA.subtitleText._fontSize == 10, "subtitle under the name at a fixed size")
  ok(UIA.headerFit and UIA.headerFit.subtitleShown and UIA.subtitleText:IsShown(), "subtitle fits beside the tabs at the narrowest window")
  ok(nsA.db.settings.textSize == 120 and UIA.cp.sumTitle._fontSize == 16 and before == 13 and UIA.titleText._fontSize == 15, "text size applies to existing text (tab row stays fixed)")
  ok(UIA.frame._w == 1400, "text size leaves the window size alone")
  UIA:SetTextSize(200); ok(nsA.db.settings.textSize == 125, "text size clamped high")
  UIA:SetTextSize(10); ok(nsA.db.settings.textSize == 80, "text size clamped low")
  UIA:SetTextSize(110); ok(nsA.db.settings.textSize == 110, "text size set")
  UIA.grip._scripts.OnMouseDown(UIA.grip); ok(UIA.frame._sizing, "grip resizes")
  UIA.grip._scripts.OnMouseUp(UIA.grip)
  UIA.lockBtn:Click(); RunTimers()
  ok(nsA.db.settings.window.locked and UIA.lockBtn.text:GetText() == "Locked" and not UIA.grip:IsShown(), "locked: grip hidden")
  UIA.lockBtn:Click(); RunTimers()
  ok(not nsA.db.settings.window.locked and UIA.grip:IsShown(), "unlocked: grip shown")
  UIA:ResetGeometry(); ok(nsA.db.settings.window.width == 952 and nsA.db.settings.window.point == "CENTER", "reset geometry")
  UIA:SetTextSize(100)
  for _, tab in ipairs({ "builder", "live", "applicants", "plan", "settings" }) do UIA:Show(tab); RunTimers() end
  UIA:Hide()
end

-- 22. Dropdown field
do
  local UIx = boot().UI
  UIx:Show("builder"); RunTimers()
  local t = UIx.cp.dungeonBtn.text:GetText()
  ok(UIx.cp.dungeonBtn.chev and #UIx.cp.dungeonBtn.chev == 2 and not t:find("  v", 1, true), "dropdown has a chevron, no 'v'")
  UIx:Show("applicants"); RunTimers()
  ok(UIx.ap.dungeonBtn.chev ~= nil and not UIx.ap.dungeonBtn.text:GetText():find("  v", 1, true), "applicants dropdown too")
  UIx:Hide()
end

-- 23. /ens verify
do
  MythicCompDB = nil
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
  }
  INSPECT_CACHE = { H = 256 }
  LISTING = "Altar of Fangs (Mythic Keystone)"
  APPLICANTS = { [1] = { { name = "Kitty", class = "DRUID", role = "DAMAGER", spec = 103 } } }
  local nsV = boot()
  local ok1, report = pcall(function() return nsV.Verify:Build() end)
  ok(ok1 and type(report) == "string", "verify runs without errors: " .. tostring(report):sub(1, 200))
  ok(report:find("Summary:", 1, true) and report:find("== Specs ==", 1, true) and report:find("== Group Finder ==", 1, true), "report has sections")
  ok(report:find("applicants with a spec ID: 1 of 1", 1, true), "applicant spec detection reported")
  ok(report:find("Altar of Fangs", 1, true), "dungeon list reported")
  ok(report:find("missing: ColorPickerFrame.SetupColorPickerAndShow", 1, true), "missing functions reported")
  -- All data confirmed (October 13: Shadow Bolt's slow and Living Bomb's Magic type in game).
  ok(not report:find("[INFO] utility:", 1, true) and not report:find("[INFO] dungeon:", 1, true)
    and not report:find("TOS_AVATAR", 1, true), "class and dungeon data fully confirmed")
  ok(report:find("[OK] nothing left unconfirmed", 1, true), "verify says nothing is left unconfirmed")
  ok(not report:find("[INFO] boss card:", 1, true) and report:find("== Boss cards ==", 1, true)
    and report:find("28 boss cards", 1, true), "boss cards checked, all confirmed")
  nsV.BossData.list.AltarOfFangs[1].lines[1].nv = true
  ok(nsV.Verify:Build():find("[INFO] boss card: Rav'i (ALL)", 1, true), "an unconfirmed boss line is listed")
  nsV.BossData.list.AltarOfFangs[1].lines[1].nv = nil
  do
    local section = report:match("== Still marked unconfirmed in the data ==(.*)$") or ""
    print(section)
    local _, nThunder = section:gsub("Thunderstorm", "")
    ok(nThunder == 0 and not section:find("utility:", 1, true), "no class ability left unconfirmed")
    ok(not section:find("Scatter Shot", 1, true) and not section:find("Psychic Horror", 1, true) and true, "confirmed or removed abilities no longer listed")
  end
  -- 1.6.5: one command. /ens report runs the checks; /ens verify is gone (prints the help list).
  SlashCmdList.ENSEMBLE("report")
  ok(type(nsV.db.lastReport) == "string" and nsV.db.lastReport:find("-- Checks --", 1, true) and nsV.db.lastVerify == nil,
    "/ens report builds the one log (saved for fallback), no separate verify log")
  PRINTED = ""
  SlashCmdList.ENSEMBLE("verify")
  ok(PRINTED:find("/ens report season", 1, true) ~= nil and nsV.Verify.Run == nil, "/ens verify is gone: prints the help list")
  print(report:sub(1, 1500))
end

-- 24. Still needed (replaces Suggestions)
do
  MythicCompDB = nil
  local nsN = boot()
  local A, UDn = nsN.Analysis, nsN.UD
  -- Warrior tank + Holy Priest + Fury Warrior + Arms Warrior: no lust, thin kicks, no poison dispel etc.
  local mem = { { specID = 73 }, { specID = 257 }, { specID = 72 }, { specID = 71 } }
  local r = A:Analyze(mem, "TempleOfSethraliss", nsN.db.settings)
  local needs = A:StillNeeded(r)
  ok(#needs > 0, "still-needed list not empty: " .. #needs)
  local byTitle, lust, poison = {}, nil, nil
  for _, e in ipairs(needs) do
    ok(not byTitle[e.title], "one entry per capability set: " .. e.title); byTitle[e.title] = true
    for _, k in ipairs(e.keys) do
      if k == "bloodlust" then lust = e end
      if k == "dispel_poison" then poison = e end
    end
  end
  ok(lust and lust.status == "missing", "missing bloodlust is a need")
  ok(poison and #poison.sources >= 1 and poison.sources[1].dungeon == "TempleOfSethraliss", "dungeon poison dispel need has sources")
  for i = 2, #needs do
    local rank = { missing = 1, thin = 2 }
    ok((rank[needs[i - 1].status] or 3) <= (rank[needs[i].status] or 3), "sorted missing before thin")
  end
  -- Coverers: open slot is 1 DPS, so DPS-capable lust classes come first
  local open = nsN.ApplicantFit:OpenRoles(mem)
  ok(open.DAMAGER == 1 and open.HEALER == 0 and open.TANK == 0, "one DPS slot open")
  local cov = A:Coverers({ "bloodlust" }, open, nsN.db.settings)
  local classes, firstOut = {}, nil
  for i, c in ipairs(cov) do
    classes[c.classFile] = c
    if not c.inRole and not firstOut then firstOut = i end
    if firstOut then ok(not c.inRole, "in-role classes sorted first") end
  end
  ok(classes.SHAMAN and classes.MAGE and classes.HUNTER and classes.EVOKER, "lust classes listed")
  ok(not classes.WARRIOR and not classes.ROGUE, "classes without lust not listed")
  ok(classes.MAGE.inRole and classes.MAGE.abilities[1].name == "Time Warp" and classes.MAGE.abilities[1].allSpecs, "Mage: Time Warp, all specs")
  -- Spec-limited ability: poison dispel by Druid (Restoration only via Nature's Cure, or Remove Corruption for all)
  local pc = A:Coverers({ "dispel_poison" }, open, nsN.db.settings)
  local any = false
  for _, c in ipairs(pc) do for _, a in ipairs(c.abilities) do if not a.allSpecs then any = true end end end
  ok(any, "spec-limited abilities flagged")
  -- Full group: everyone is a swap option (inRole true)
  local full = A:Coverers({ "bloodlust" }, { TANK = 0, HEALER = 0, DAMAGER = 0 }, nsN.db.settings)
  local allIn = true
  for _, c in ipairs(full) do if not c.inRole then allIn = false end end
  ok(allIn, "full group lists every class as a swap option")
  -- Covered comp: nothing needed
  local r0 = A:Analyze({}, nil, nsN.db.settings)
  ok(#A:StillNeeded(r0) >= 0, "empty comp does not error")

  -- UI rendering
  local UIn = nsN.UI
  for s = 1, 5 do nsN.db.currentComp[s] = 0 end
  nsN.db.currentComp[1], nsN.db.currentComp[2], nsN.db.currentComp[3], nsN.db.currentComp[4] = 73, 257, 72, 71
  nsN:SetManualDungeon("TempleOfSethraliss")
  UIn:Show("builder"); RunTimers()
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  local side, an = UIn.cp.sideList, UIn.cp.analysis
  local sideText = dump(side)
  ok(not sideText:find("STILL NEEDED", 1, true),
    "Still needed section removed from the side column")
  local analysisText = dump(an)
  local function after(header, needle)
    local h = analysisText:find(header, 1, true); if not h then return false end
    local nextH = analysisText:find("\n|cff%x%x%x%x%x%x[A-Z][A-Z /&][A-Z /&]", h + #header) or #analysisText
    local n = analysisText:find(needle, h, true)
    return n ~= nil and n < nextH
  end
  ok(after("THROUGHPUT", "Bloodlust / Heroism") and after("THROUGHPUT", "Time Warp") and after("THROUGHPUT", "Can cover it"),
    "missing Bloodlust: row open with who can cover it")
  ok(after("SURVIVAL", "Battle resurrection") and after("SURVIVAL", "Rebirth"), "missing battle rez: coverers")
  ok(after("DISPELS", "Needed for:") and after("DISPELS", "Cytotoxin") and after("DISPELS", "Cleanse Toxins"),
    "poison dispel: dungeon reason and coverers in one row")
  ok(after("DISPELS", "Imbued Conduction") and after("DISPELS", "Covered by: "), "magic dispel row: who covers it and what needs it")
  ok(not analysisText:find("COMPOSITION ANALYSIS", 1, true) and not analysisText:find("TOP GAPS", 1, true), "one merged panel")
  -- Every THIN or MISSING row lists who can cover it
  local ready = UIn.cp.lastReady
  for _, grp in ipairs(ready.groups) do
    for _, row in ipairs(grp.rows) do
      if row.status == "thin" or row.status == "missing" then
        ok(after(grp.label:upper(), row.label) and analysisText:find("Can cover it", analysisText:find(row.label, 1, true), true) ~= nil,
          "coverers listed for " .. row.status .. " " .. row.label)
      end
    end
  end
  -- Covered rows fold to one line; click to open
  local okRow = nil
  for _, grp in ipairs(ready.groups) do for _, row in ipairs(grp.rows) do if row.status == "ok" and not okRow then okRow = row end end end
  ok(okRow and not UIn:IsOpen("row:" .. okRow.cap, false), "covered rows folded by default")
  local hdrBtn
  for i = 1, an.bused do if (an.bpool[i].tip and an.bpool[i].tip:find("Click to show details", 1, true) == 1) then hdrBtn = an.bpool[i]; break end end
  local usedBefore = an.used
  hdrBtn:Click(); RunTimers()
  ok(an.used > usedBefore, "clicking a folded row opens it")
  UIn.cp.expandBtn:Click(); RunTimers()
  local allOpen = true
  for _, grp in ipairs(ready.groups) do for _, row in ipairs(grp.rows) do
    if not UIn:IsOpen("row:" .. row.cap, UIn.readyMode == "all") then allOpen = false end
  end end
  ok(UIn.readyMode == "all" and allOpen and not dump(an):find("Click to show details", 1, true), "expand all opens every row")
  ok(dump(an):find("Covered by: ", 1, true), "expanded rows show details")
  -- Expand all also opens "All gaps" (this comp has more than 3 problems)
  ok(#ready.risks > 3, "comp has more than 3 problems")
  local at = dump(an)
  local ap = at:find("All gaps", 1, true)
  ok(ap and at:find("- |r", 1, true) and UIn:IsOpen("risks", UIn.readyMode == "all"), "expand all opens All gaps")
  local listed = 0
  for _, row in ipairs(ready.risks) do if at:find(UIn.RiskText(row, true), ap, true) then listed = listed + 1 end end
  ok(listed == #ready.risks, "every problem listed after Expand all")
  -- R3: the status tag isn't repeated in words ("THIN  thin ...", "MISSING  no ...").
  ok(not at:find("THIN|r  thin ", 1, true) and not at:find("MISSING|r  no ", 1, true), "All gaps: status said once")
  -- Folding it by hand after Expand all sticks; Expand all again reopens it
  UIn:SetOpen("risks", false); RunTimers()
  ok(not UIn:IsOpen("risks", true), "All gaps can be folded by hand")
  UIn.cp.expandBtn:Click(); RunTimers()
  ok(UIn:IsOpen("risks", UIn.readyMode == "all"), "Expand all reopens it")
  -- Collapse all folds everything, problems and every expanded list included
  UIn:SetOpen("need:interrupt", true); UIn:SetOpen("risks", true); UIn:SetOpen("cov:cov:dispel_poison", true)
  for _, k in ipairs({ "why:DAMAGER:SHAMAN", "sheet:interrupts", "savedq" }) do UIn:SetOpen(k, true) end
  RunTimers()
  UIn.cp.collapseBtn:Click(); RunTimers()
  local txt = dump(an)
  local openRows = 0
  for i = 1, an.bused do if an.bpool[i]:IsShown() and (an.bpool[i].tip and an.bpool[i].tip:find("Click to fold", 1, true) == 1) then openRows = openRows + 1 end end
  ok(openRows == 0, "collapse all folds every row, problems included")
  ok(not UIn:IsOpen("risks", UIn.readyMode == "all"), "collapse all folds All gaps")
  ok(not txt:find("show fewer", 1, true) and not txt:find("Needed for:", 1, true) and not txt:find("Can cover it", 1, true),
    "collapse all closes every expanded list")
  ok(not dump(UIn.cp.sideList):find("show fewer", 1, true),
    "collapse all also folds suggestions and saved comps")
  ok(txt:find("MISSING", 1, true), "folded problem rows still show their status")
  -- A single row can still be opened after Collapse all
  local hb
  for i = 1, an.bused do if an.bpool[i]:IsShown() and (an.bpool[i].tip and an.bpool[i].tip:find("Click to show details", 1, true) == 1) then hb = an.bpool[i]; break end end
  hb:Click(); RunTimers()
  openRows = 0
  for i = 1, an.bused do if an.bpool[i]:IsShown() and (an.bpool[i].tip and an.bpool[i].tip:find("Click to fold", 1, true) == 1) then openRows = openRows + 1 end end
  ok(openRows == 1, "one row opens on click after Collapse all")
  -- Collapse works from the default state too (no Expand all first)
  UIn.readyMode = nil; UIn.expand = {}; UIn:Refresh(); RunTimers()
  UIn.cp.collapseBtn:Click(); RunTimers()
  openRows = 0
  for i = 1, an.bused do if an.bpool[i]:IsShown() and (an.bpool[i].tip and an.bpool[i].tip:find("Click to fold", 1, true) == 1) then openRows = openRows + 1 end end
  ok(openRows == 0, "collapse all works straight from the default view")
  UIn.readyMode = nil; UIn.expand = {}; UIn:Refresh(); RunTimers()
  -- Interrupt need with its dungeon reasons, in Kicks & stops (a healer-only kick group)
  for s = 1, 5 do nsN.db.currentComp[s] = 0 end
  nsN.db.currentComp[1], nsN.db.currentComp[2] = 66, 257
  UIn:Refresh(); RunTimers()
  analysisText = dump(an)
  ok(after("KICKS & STOPS", "Lightning Bolt") and after("KICKS & STOPS", "Can cover it"), "interrupt need: reasons and coverers")
  nsN.db.currentComp[1], nsN.db.currentComp[2], nsN.db.currentComp[3], nsN.db.currentComp[4] = 73, 257, 72, 71
  UIn:Refresh(); RunTimers()
  analysisText = dump(an)
  -- "+N more" requirement lists expand and fold again
  UIn:SetOpen("row:interrupt", true); RunTimers()     -- Temple lists more than 3 kick casts
  local moreBtn
  for i = 1, an.bused do if an.bpool[i]:IsShown() and an.bpool[i].tip == "Show all" then moreBtn = an.bpool[i]; break end end
  ok(moreBtn ~= nil, "requirement list shows +N more")
  local u = an.used; moreBtn:Click(); RunTimers()
  ok(an.used > u, "+N more expands")
  local fewer
  for i = 1, an.bused do if an.bpool[i]:IsShown() and an.bpool[i].tip == "Show fewer" then fewer = an.bpool[i]; break end end
  ok(fewer ~= nil, "and can be folded again")
  fewer:Click(); RunTimers()
  ok(an.used == u, "folded back to the short list")
  -- Expand all / collapse all also reset rows the user touched
  UIn.cp.collapseBtn:Click(); RunTimers()
  ok(UIn.expand["row:interrupt"] == nil and UIn.readyMode == "none", "collapse all folds rows opened by hand")
  UIn.readyMode = nil; UIn:Refresh(); RunTimers()
  -- Essentials (1.7.0, replaced Summary view) keeps every problem, in plain words, and counts the rest
  UIn:SetView("composition", "essentials"); UIn:Refresh(); RunTimers()
  analysisText = dump(an)
  ok(analysisText:find("Cytotoxin", 1, true) and analysisText:find("Brings it", 1, true) and analysisText:find("COVERED (", 1, true),
    "essentials: problems with the cast and who brings it, covered needs counted")
  ok(nsN.db.settings.compact == nil, "the Summary view setting is gone")
  UIn:SetView("composition", "everything"); UIn:Refresh(); RunTimers()
  -- A need unticked in What to check leaves the list; the dungeon's other needs stay (the
  -- six per-topic switches without a control were removed in 1.6.5, S10)
  nsN.db.settings.ignoredNeeds.soothe = true; nsN:Fire("SETTINGS_CHANGED"); UIn:Refresh(); RunTimers()
  analysisText = dump(an)
  ok(after("DISPELS", "Cytotoxin") and not analysisText:find("Soothe (enrage)", 1, true), "an ignored need leaves the list, the dungeon's other needs stay")
  nsN.db.settings.ignoredNeeds.soothe = nil; nsN:Fire("SETTINGS_CHANGED")
  -- Summary strip
  UIn:Refresh(); RunTimers()
  ok(UIn.cp.sumTitle:GetText():find("missing", 1, true) and UIn.cp.sumRisks:GetText():find("Biggest risks", 1, true), "summary strip")
  local lustChip
  for _, b in ipairs(UIn.cp.chips) do if b:IsShown() and b.text:GetText():find("Lust", 1, true) then lustChip = b end end
  ok(lustChip ~= nil, "Lust chip")
  lustChip:Click(); RunTimers()
  ok(UIn:IsOpen("row:bloodlust", false), "chip jumps to the row (opened)")
  ok(UIn.cp.grid == nil and UIn.cp.gridBtn == nil and UIn.RenderGrid == nil, "grid view removed")
  -- Slot badges
  local sub2 = UIn.cp.slotRows[2].sub:GetText()
  ok(sub2:find("Magic", 1, true) and UIn.cp.slotRows[2].tip:find("Magic dispel", 1, true), "slot shows what the player brings")
  -- Empty comp
  for s = 1, 5 do nsN.db.currentComp[s] = 0 end
  nsN:Fire("COMP_CHANGED"); RunTimers()
  ok(dump(an):find("No players yet", 1, true), "empty-state text")
  UIn:Hide()
end

-- 25. Auto-open Applicants on listing
do
  MythicCompDB = nil
  LISTING = nil
  local nsL = boot()
  local UIl = nsL.UI
  local watcher
  for _, fr in ipairs(ALLFRAMES) do if fr._events.LFG_LIST_ACTIVE_ENTRY_UPDATE and fr._events.PLAYER_ENTERING_WORLD then watcher = fr end end
  ok(watcher ~= nil, "listing watcher registered")
  local function fire(ev) watcher._scripts.OnEvent(watcher, ev or "LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers() end
  fire("PLAYER_ENTERING_WORLD")
  ok(not (UIl.frame and UIl.frame:IsShown()), "baseline does not open")
  NOW = NOW + 10   -- made later, not one that loads late (block 109)
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  fire()
  ok(UIl.frame and UIl.frame:IsShown() and UIl.currentTab == "applicants", "listing opens the Applicants tab")
  UIl:Hide()
  fire()
  ok(not UIl.frame:IsShown(), "listing update while already listed does not reopen")
  LISTING = nil; fire()
  LISTING = "Some Raid"; fire()
  ok(not UIl.frame:IsShown(), "non-Season listing ignored")
  LISTING = nil; fire()
  nsL.db.settings.autoOpenOnListing = false
  LISTING = "Kings' Rest (Mythic Keystone)"; fire()
  ok(not UIl.frame:IsShown(), "setting off: no auto-open")
  nsL.db.settings.autoOpenOnListing = true
  LISTING = nil; fire()
  local oldIC = InCombatLockdown; InCombatLockdown = function() return true end
  LISTING = "Kings' Rest (Mythic Keystone)"; fire()
  ok(not UIl.frame:IsShown(), "no auto-open in combat")
  InCombatLockdown = oldIC
  LISTING = nil
end

-- 26. Default dungeon: keystone (Builder), listing or zone (Live/Applicants)
do
  EnsembleDB = {}
  OWNED_KEY, OWNED_LEVEL, LISTING, INSTANCE, ACTIVE_CHALLENGE = 249, 14, nil, nil, nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  local nsD = boot()
  local UId = nsD.UI
  ok(nsD.db.selectedDungeon == "AUTO", "dungeon pick defaults to AUTO")
  local k, src = nsD:GetEffectiveDungeon(false)
  ok(k == "KingsRest" and src == "keystone", "Builder defaults to your keystone's dungeon")
  UId:Show("builder"); RunTimers()
  ok(UId.cp.dungeonBtn.text:GetText():find("Kings' Rest", 1, true) and UId.cp.dungeonBtn.tooltip == "Auto: your keystone (+14)."
    and UId.cp.dungeonBtn.text:GetText():find("auto|r", 1, true), "builder dropdown shows the keystone dungeon")
  -- Manual pick wins, Auto is offered back
  nsD:SetManualDungeon("AltarOfFangs")
  ok(nsD:GetEffectiveDungeon() == "AltarOfFangs" and nsD.db.selectedDungeon == "AltarOfFangs", "manual builder pick")
  RunTimers()
  ok(UId.cp.dungeonBtn.tooltip == "Your pick. Auto would be Kings' Rest." and not UId.cp.dungeonBtn.text:GetText():find("auto|r", 1, true),
    "the picker's hover text points at the auto choice")
  -- New keystone (different dungeon) resets the builder to follow it
  nsD:CheckKeystoneChange()   -- records Kings' Rest as the current key
  OWNED_KEY = 588
  nsD:CheckKeystoneChange()
  ok(nsD.db.selectedDungeon == "AUTO" and nsD:GetEffectiveDungeon(false) == "AltarOfFangs", "new key: builder follows it again")
  nsD:SetManualDungeon("NONE")
  ok(nsD:GetEffectiveDungeon(false) == nil, "explicit generic-only still possible")
  nsD:CheckKeystoneChange()
  ok(nsD.db.selectedDungeon == "NONE", "same key does not override a pick")
  nsD:SetManualDungeon("AUTO")
  nsD:SetManualDungeon("NONE"); ok(nsD.db.selectedDungeon == "NONE", "dungeon none")
  nsD:SetManualDungeon("AUTO"); ok(nsD.db.selectedDungeon == "AUTO", "dungeon auto")
  -- No keystone: nothing
  OWNED_KEY = nil
  ok(nsD:GetEffectiveDungeon(false) == nil, "no key, no default")
  OWNED_KEY = 249

  -- Live: listing beats zone beats nothing; keystone NOT used in live
  UId:Show("live"); RunTimers()
  ok(nsD:GetEffectiveDungeon() == nil, "live: no listing, not in a dungeon -> none (keystone ignored)")
  INSTANCE = { "Temple of Sethraliss", "party" }
  for _, fr in ipairs(ALLFRAMES) do if fr._events.ZONE_CHANGED_NEW_AREA and fr._events.INSPECT_READY then fr._scripts.OnEvent(fr, "ZONE_CHANGED_NEW_AREA") end end
  RunTimers()
  k, src = nsD:GetEffectiveDungeon()
  ok(k == "TempleOfSethraliss" and src == "auto" and nsD.state.autoSource == "zone", "live: dungeon you're in")
  ok(UId.cp.dungeonBtn.tooltip == "Auto: the dungeon you're in.", "zone: the picker says why")
  LISTING = "Murder Row (Mythic Keystone)"
  nsD.Tracker:RequestUpdate(); RunTimers()
  k = nsD:GetEffectiveDungeon()
  ok(k == "MurderRow" and nsD.state.autoSource == "listing", "live: listing beats zone")
  -- Active key beats instance name
  LISTING = nil; ACTIVE_CHALLENGE, INSTANCE[3] = 588, 8
  nsD.Tracker:RequestUpdate(); RunTimers()
  ok(nsD:GetEffectiveDungeon() == "AltarOfFangs", "active keystone run detected")
  ACTIVE_CHALLENGE = nil
  nsD.Tracker:RequestUpdate(); RunTimers()
  -- Manual live pick is separate from builder and resets when the group's dungeon changes
  nsD:SetManualDungeon("KingsRest")
  ok(nsD.state.liveDungeon == "KingsRest" and nsD.db.selectedDungeon == "AUTO", "live pick does not touch builder pick")
  nsD.Tracker:RequestUpdate(); RunTimers()
  ok(nsD:GetEffectiveDungeon() == "KingsRest", "live pick sticks while the group's dungeon is unchanged")
  LISTING = "Murder Row (Mythic Keystone)"
  nsD.Tracker:RequestUpdate(); RunTimers()
  ok(nsD.state.liveDungeon == "AUTO" and nsD:GetEffectiveDungeon() == "MurderRow", "new listing: live pick resets to auto")
  -- Applicants tab uses the same live default
  UId:Show("applicants"); RunTimers()
  ok(UId.ap.dungeonBtn.text:GetText():find("Murder Row", 1, true) and UId.ap.dungeonBtn.text:GetText():find("auto", 1, true),
    "applicants dropdown shows listing dungeon, marked auto")
  ok(nsD:GetEffectiveDungeon(false) == "KingsRest", "builder context still on the keystone")
  -- Dropdown has an Auto entry describing the source
  local shown
  local oldShow = UId.ShowMenu
  UId.ShowMenu = function(_, _, items) shown = items end
  UId:OpenDungeonMenu(UId.ap.dungeonBtn)
  UId.ShowMenu = oldShow
  ok(shown and shown[1].text:find("Auto: Murder Row", 1, true) and shown[1].text:find("your listing", 1, true) and shown[1].selected,
    "menu Auto entry names the listing")
  -- Setting off: no auto anywhere
  nsD.db.settings.liveAutoDungeon = false
  nsD.Tracker:RequestUpdate(); RunTimers()
  ok(nsD:GetEffectiveDungeon() == nil and nsD:GetEffectiveDungeon(false) == nil, "auto-select setting off")
  nsD.db.settings.liveAutoDungeon = true
  -- Saving a comp stores the resolved dungeon, never "AUTO"
  UId:Show("builder"); RunTimers()
  UId.cp.nameBox:SetText("KeyComp"); UId:SaveCurrent()
  ok(nsD.db.savedComps[#nsD.db.savedComps].dungeon == "KingsRest", "saved comp stores resolved dungeon")
  UId:Hide()
  LISTING, INSTANCE, OWNED_KEY, OWNED_LEVEL = nil, nil, nil, nil
end

-- 27. Left column: cheat sheet, quick saved comps, post gaps
do
  EnsembleDB = nil
  OWNED_KEY, LISTING, INSTANCE = nil, nil, nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  local nsC = boot()
  local UIc = nsC.UI
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  for s = 1, 5 do nsC.db.currentComp[s] = 0 end
  UIc:Show("builder"); RunTimers()
  local side = UIc.cp.sideList
  UIc:Show("plan"); RunTimers()
  local plan = UIc.pl.list
  ok(dump(plan):find("Pick a dungeon to see", 1, true), "cheat sheet empty state")
  nsC:SetManualDungeon("TempleOfSethraliss"); RunTimers()
  local t = dump(plan)
  -- Issue #5: the panel title names the dungeon; no second header inside the list, and the
  -- left panel is "Your plan" (its "Your assignments" section stays).
  ok(UIc.pl.rightTitle:GetText() == "ASSIGNMENTS: TEMPLE OF SETHRALISS" and not t:find("ASSIGNMENTS: TEMPLE OF SETHRALISS", 1, true),
    "assignments: the dungeon is in the panel title, not repeated as a header")
  ok(UIc.pl.leftTitle:GetText() == "YOUR PLAN" and t:find("YOUR ASSIGNMENTS", 1, true) == nil, "left panel title is Your plan")
  ok(t:find("KICK", 1, true) and t:find("Lightning Bolt", 1, true) and t:find("Flame Shock", 1, true), "must-kicks listed")
  ok(t:find("DISPEL", 1, true) and t:find("Imbued Conduction", 1, true) and t:find("Magic:", 1, true), "must-dispels listed with type")
  ok(t:find("STOP", 1, true) and t:find("Arrow Barrage", 1, true), "must-stops listed")
  ok(t:find("Hhaddon:Ensemble", 1, true) == nil and t:find("|Haddon:Ensemble", 1, true), "abilities are links with tooltips")
  -- Issue #6: critical, high and medium casts are all on the sheet, most severe first; low stays off.
  local rows = UIc:CheatSheetRows("TempleOfSethraliss")
  local SEVN = { critical = 1, high = 2, medium = 3, low = 4 }
  local sheetIDs = {}
  for _, row in ipairs(rows) do
    for i, req in ipairs(row.reqs) do
      sheetIDs[req.id] = true
      ok(req.severity ~= "low", "no low-severity cast on the sheet: " .. req.id)
      ok(i == 1 or SEVN[row.reqs[i - 1].severity] <= SEVN[req.severity], "sheet sorted most severe first: " .. req.id)
    end
  end
  for _, q in ipairs(nsC.Dungeons.list.TempleOfSethraliss.requirements) do
    local cat = nsC.Dungeons:CategoryOf(q)
    if not q.invalid and q.severity ~= "low" and nsC.db.settings.dungeonCategories[cat] ~= false then
      ok(sheetIDs[q.id], "every critical/high/medium requirement is on the sheet: " .. q.id)
    end
  end
  nsC.db.settings.dungeonCategories.dispels = false; UIc:Refresh(); RunTimers()
  ok(not dump(plan):find("Imbued Conduction", 1, true), "cheat sheet respects hidden categories")
  nsC.db.settings.dungeonCategories.dispels = true
  -- Every dungeon produces a sheet without errors
  for _, key in ipairs(nsC.Dungeons.order) do
    local okR, res = pcall(UIc.CheatSheetRows, UIc, key)
    ok(okR and res and #res > 0, "cheat sheet for " .. key)
  end
  -- Quick saved comps
  UIc:Show("composition"); RunTimers()
  ok(dump(side):find("None yet", 1, true), "quick saved empty state")
  nsC.db.savedComps = {
    { name = "Old", slots = { 73, 256, 63, 71, 260 }, dungeon = "KingsRest", created = 1 },
    { name = "New", slots = { 581, 264, 62, 1473, 259 }, dungeon = "MurderRow", created = 9 },
  }
  UIc:Refresh(); RunTimers()
  t = dump(side)
  local iNew, iOld = t:find("New", 1, true), t:find("Old", 1, true)
  ok(iNew and iOld and iNew < iOld and t:find("Murder Row", 1, true), "quick saved: newest first, with dungeon")
  local loadBtn
  for i = 1, side.bused do if side.bpool[i].tip == "Click to load into the planner" then loadBtn = side.bpool[i]; break end end
  ok(loadBtn ~= nil, "quick saved rows clickable")
  loadBtn:Click(); RunTimers()
  ok(nsC.db.currentComp[1] == 581 and nsC.db.selectedDungeon == "MurderRow" and UIc.cp.nameBox:GetText() == "New", "click loads the comp")
  -- Post gaps
  nsC.db.currentComp = { 73, 257, 72, 71, 0 }
  nsC:SetManualDungeon("TempleOfSethraliss"); UIc:Show("plan"); RunTimers()
  local msg = UIc:GapsMessage(UIc.cp.lastAnalysis)
  ok(msg:find("^%[Ensemble%] Temple of Sethraliss") and msg:find("Missing: ", 1, true) and msg:find("Bloodlust", 1, true)
    and msg:find("Poison dispel (Cytotoxin)", 1, true) and not msg:find("|", 1, true) and #msg <= 255, "gap message: " .. msg)
  -- Issue #9: the Post buttons are real buttons under the list; hover previews the text.
  local postBtn = UIc.pl.postGapsBtn
  ok(postBtn and postBtn:IsEnabled() and postBtn.tooltip:find("Not in a group", 1, true) and postBtn.tooltip:find(msg, 1, true),
    "post gaps button present, its tooltip previews the post")
  ok(UIc.pl.postPlanBtn:IsEnabled() and UIc.pl.postPlanBtn.tooltip:find(" assignments", 1, true),
    "post everything button previews the assignments post: " .. tostring(UIc.pl.postPlanBtn.tooltip))
  ok(UIc.pl.postPlanBtn.text:GetText() == "Post everything" and UIc.pl.postPlanBtn.tooltip:find("full chat style: Settings > Party chat", 1, true)
    and UIc.pl.chatStyleBtn == nil, "the chat style is named in Post everything's tooltip (the link beside the buttons is gone, 1.7.0)")
  local planLines = dump(plan)
  ok(not planLines:find("> Post gaps", 1, true) and not planLines:find("> Post assignments", 1, true), "the Post lines are gone from the list")
  SENT = {}; PRINTED = ""
  postBtn:Click()
  ok(#SENT == 0 and PRINTED:find("shown only to you", 1, true), "solo: printed locally, not sent")
  ROSTER.party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" }
  postBtn:Click(); postBtn:Click()   -- the planner's group in a real party: twice (1.8.0)
  ok(#SENT == 1 and SENT[1].channel == "PARTY" and SENT[1].msg == msg, "in a party: sent to party chat")
  local oldSend = SendChatMessage
  SendChatMessage = function() error("blocked") end; PRINTED = ""
  postBtn:Click(); postBtn:Click()
  ok(PRINTED:find("couldn't send", 1, true), "blocked send falls back to printing")
  SendChatMessage = oldSend
  ROSTER.party1 = nil
  -- Long messages are trimmed
  local big = { findings = {}, filled = 1, dungeon = { key = "KingsRest", items = {} } }
  for i = 1, 40 do table.insert(big.findings, { cap = "dispel_magic", severity = "high", short = "no x" .. i, text = "x" }) end
  for _, l in ipairs(UIc:GapsLines(nsC.Analysis:Analyze({ { specID = 73 } }, "KingsRest", nsC.db.settings))) do
    ok(#l <= 255 and not l:find("%.%.%.$"), "gaps post line under 255, never cut (" .. #l .. ")")
  end
  -- Live tab: cheat sheet + post, no saved list
  UIc:Show("live"); RunTimers()
  t = dump(side)
  ok(not t:find("SAVED COMPS", 1, true), "no saved list for your party")
  UIc:Hide()
end

-- 28. Dungeons matched by ID, not name
do
  EnsembleDB = nil
  local nsI = boot()
  local DDi = nsI.Dungeons
  ok(DDi:KeyForChallengeMap(584) == "TheBlindingVale" and DDi:KeyForChallengeMap(250) == "TempleOfSethraliss", "challenge map IDs")
  local n = 0 for _ in pairs(DDi.CHALLENGE_MAP_IDS) do n = n + 1 end
  ok(n == #DDi.order, "every dungeon has a challenge map ID")
  ok(DDi:KeyForActivity(1949, { fullName = "Something Localized" }) == "TheBlindingVale", "known activity ID wins over name")
  ok(DDi:KeyForInstanceMap(1877) == "TempleOfSethraliss", "instance map ID learned from the map data")
  ok(DDi:KeyForActivity(7777, { fullName = "Tempel von Sethraliss (Mythischer Schlüsselstein)", mapID = 1877 }) == "TempleOfSethraliss",
    "non-English listing resolved through its instance map ID")
  -- Zone detection by instance ID with a non-English name
  local oldGII = GetInstanceInfo
  GetInstanceInfo = function() return "Königsruh", "party", 8, "Mythic", 5, 0, false, 1762 end
  ok(nsI:CurrentInstanceDungeon() == "KingsRest", "current dungeon by instance ID, not name")
  GetInstanceInfo = oldGII
  -- Keystone by map ID even if the name lookup fails
  local saved = DUNGEON_MAPS[588]; DUNGEON_MAPS[588] = { "Altar der Fänge", 7001, 2901 }
  OWNED_KEY, OWNED_LEVEL = 588, 12
  ok(nsI:OwnKeystoneDungeon() == "AltarOfFangs", "keystone matched by map ID")
  DUNGEON_MAPS[588] = saved; OWNED_KEY, OWNED_LEVEL = nil, nil
end

-- 29. Season-change warning
do
  EnsembleDB = nil
  local nsS = boot()
  PRINTED = ""
  nsS:CheckSeason()
  ok(nsS.state.seasonMismatch == nil and not PRINTED:find("dungeon list has changed", 1, true), "no warning when data matches")
  local saved = DUNGEON_MAPS[399]
  DUNGEON_MAPS[399] = nil
  DUNGEON_MAPS[700] = { "Shiny New Dungeon", 7099, 3000 }
  nsS:CheckSeason()
  ok(nsS.state.seasonMismatch and PRINTED:find("Shiny New Dungeon", 1, true) and PRINTED:find("Ruby Life Pools", 1, true),
    "warning names new and retired dungeons")
  PRINTED = ""
  nsS:CheckSeason()
  ok(PRINTED == "", "warns only once per change")
  nsS.UI:Show("builder"); RunTimers()
  local t = {} for i = 1, nsS.UI.cp.dungeon.used do t[#t + 1] = nsS.UI.cp.dungeon.pool[i]:GetText() end
  ok(table.concat(t, "\n"):find("dungeon list has changed", 1, true), "banner in Dungeon readiness")
  nsS.UI:Hide()
  DUNGEON_MAPS[399] = saved; DUNGEON_MAPS[700] = nil
  nsS:CheckSeason()
  ok(nsS.state.seasonMismatch == nil and nsS.db.seasonWarnedSig == nil, "warning clears when data matches again")
  local oldMT = C_ChallengeMode.GetMapTable
  C_ChallengeMode.GetMapTable = function() return {} end
  nsS:CheckSeason()
  ok(nsS.state.seasonMismatch == nil, "empty (not loaded) map list never warns")
  C_ChallengeMode.GetMapTable = oldMT
end

-- 30. Weekly affixes
do
  EnsembleDB = nil
  CURRENT_AFFIXES = { 158, 10, 9, 147 }   -- Voidbound, Fortified, Tyrannical, Guile
  local nsA2 = boot()
  local AF = nsA2.Affixes
  AF:Refresh()
  ok(#AF:Current() == 4 and AF:Current()[1].def.key == "VOIDBOUND", "current affixes read and matched")
  local function keys(level) local t = {} for _, a in ipairs((AF:Active(level))) do t[#t + 1] = a.def and a.def.key or "?" end return table.concat(t, ",") end
  ok(keys(4) == "", "+4: nothing (Lindormi not this week)")
  ok(keys(6) == "VOIDBOUND", "+6: Bargain only")
  ok(keys(8) == "VOIDBOUND,FORTIFIED", "+8: Bargain + this week's Fortified")
  ok(keys(10) == "VOIDBOUND,FORTIFIED,TYRANNICAL", "+10: both Fortified and Tyrannical")
  ok(keys(14) == "FORTIFIED,TYRANNICAL,GUILE", "+14: Guile replaces the Bargain")
  local _, assumed = AF:Active(nil)
  ok(assumed, "unknown level flagged as assumed")
  -- By name when the ID is unknown
  CURRENT_AFFIXES = { 777, 999 }; AF:Refresh()
  ok(AF:Current()[1].def and AF:Current()[1].def.key == "PULSAR" and AF:Current()[2].def == nil, "matched by name; unknown affix kept without rules")
  CURRENT_AFFIXES = { 158, 10, 9, 147 }; AF:Refresh()
  -- Requirements flow into the dungeon check at the right level
  local mem = { { specID = 73 }, { specID = 257 }, { specID = 63 } }
  local r8 = nsA2.Analysis:Analyze(mem, "KingsRest", nsA2.db.settings, { keyLevel = 8 })
  local r14 = nsA2.Analysis:Analyze(mem, "KingsRest", nsA2.db.settings, { keyLevel = 14 })
  local function has(r, id) for _, it in ipairs(r.dungeon.items) do if it.req.id == id then return it end end end
  ok(has(r8, "AFX_VOIDBOUND_1") and has(r8, "AFX_FORTIFIED_1") and not has(r8, "AFX_GUILE_1"), "+8 items: Voidbound + Fortified")
  ok(has(r14, "AFX_GUILE_1") and has(r14, "AFX_GUILE_2") and not has(r14, "AFX_VOIDBOUND_1"), "+14 items: Guile, no Bargain")
  ok(has(r8, "AFX_VOIDBOUND_1").category == "affixes", "affix category")
  nsA2.db.settings.dungeonCategories.affixes = false
  local rOff = nsA2.Analysis:Analyze(mem, "KingsRest", nsA2.db.settings, { keyLevel = 8 })
  ok(not has(rOff, "AFX_VOIDBOUND_1"), "affix category can be switched off")
  nsA2.db.settings.dungeonCategories.affixes = true
  -- Every affix requirement uses a valid capability
  for _, d in ipairs(AF.DEFS) do
    for _, q in ipairs(d.requirements) do
      ok(nsA2.UD.CAP_INFO[q.need] ~= nil, "affix need valid: " .. d.key)
      for _, a in ipairs(q.alt or {}) do ok(nsA2.UD.CAP_INFO[a] ~= nil, "affix alt valid: " .. d.key .. " " .. a) end
    end
  end
  -- UI line
  nsA2.db.currentComp = { 73, 257, 63, 0, 0 }
  nsA2:SetManualDungeon("KingsRest")
  nsA2.state.keyLevelOverride = 14
  nsA2.UI:Show("builder"); RunTimers()
  local t = {} for i = 1, nsA2.UI.cp.dungeon.used do t[#t + 1] = nsA2.UI.cp.dungeon.pool[i]:GetText() end
  local dt = table.concat(t, "\n")
  ok(dt:find("Affixes at +14:", 1, true) and dt:find("Xal'atath's Guile", 1, true) and dt:find("(affix: Xal'atath's Guile)", 1, true), "affix line, and affix needs tagged in their rows")
  nsA2.UI:Show("plan"); RunTimers()
  local st = {} for i = 1, nsA2.UI.pl.list.used do st[#st + 1] = nsA2.UI.pl.list.pool[i]:GetText() end
  ok(table.concat(st, "\n"):find("AFFIX", 1, true), "affix row in the cheat sheet")
  nsA2.state.keyLevelOverride = nil
  nsA2.UI:Hide()
  CURRENT_AFFIXES = {}
end

-- 31. Kick and dispel assignments
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  local nsK = boot()
  local AS, A3 = nsK.Assignments, nsK.Analysis
  ok(nsK.UD:Cooldown("Pummel", "interrupt") == 15 and nsK.UD:Cooldown("Silence", "interrupt") == 30, "cooldown table")
  -- Prot Warrior (Pummel 15), Holy Priest, Fire Mage (Counterspell 25), Assassination Rogue (Kick 15)
  local mem = { { specID = 73 }, { specID = 257 }, { specID = 63 }, { specID = 259 } }
  local r = A3:Analyze(mem, "TempleOfSethraliss", nsK.db.settings)
  local plan = AS:Build(r)
  ok(#plan.kicks > 0 and #plan.dispels > 0, "plan has kicks and dispels")
  local lb = plan.byReq.TOS_LIGHTNING_BOLT
  ok(lb and #lb.kickers == 2, "high-severity cast gets a two-kicker rotation")
  ok(lb.kickers[1].cd <= lb.kickers[2].cd, "rotation starts with the shortest cooldown")
  ok(lb.every and lb.every < 15, "combined kick rate reported: every ~" .. tostring(lb.every) .. "s")
  -- Load balancing: 15s kickers share more than the 25s kicker
  local counts = {}
  for _, row in ipairs(plan.kicks) do for _, k in ipairs(row.kickers) do counts[k.ability] = (counts[k.ability] or 0) + 1 end end
  ok((counts["Counterspell"] or 0) <= (counts["Pummel"] or 0) and (counts["Counterspell"] or 0) <= (counts["Kick"] or 0),
    "longer cooldown kicker gets fewer casts: " .. tostring(counts["Pummel"]) .. "/" .. tostring(counts["Kick"]) .. "/" .. tostring(counts["Counterspell"]))
  for _, row in ipairs(plan.kicks) do
    local seen = {}
    for _, k in ipairs(row.kickers) do ok(not seen[k.index], "no player twice in one rotation"); seen[k.index] = true end
    if row.backup then ok(not seen[row.backup.index], "backup is someone else") end
  end
  -- Dispels: Holy Priest takes the magic debuff; nobody for poison
  local ic = plan.byReq.TOS_IMBUED_CONDUCTION
  ok(ic and ic.primary and ic.primary.ability == "Purify" and ic.type == "Magic", "magic debuff -> Purify")
  ok(ic.notes[1] and ic.notes[1]:find("No backup", 1, true), "critical debuff with one dispeller flagged")
  local cy = plan.byReq.TOS_CYTOTOXIN
  ok(cy and not cy.primary and cy.severe, "nobody can remove poison: flagged")
  -- Only a long-cooldown kick: Shadow Priest (Silence 30s) alone
  local r2 = A3:Analyze({ { specID = 258 } }, "TempleOfSethraliss", nsK.db.settings)
  local p2 = AS:Build(r2)
  local row2 = p2.byReq.TOS_LIGHTNING_BOLT
  ok(row2 and row2.kickers[1] and row2.kickers[1].ability == "Silence" and row2.severe and row2.notes[1]:find("long%-cooldown"),
    "long-cooldown-only kick flagged")
  -- No kicker: interrupt-or-stop cast falls back to stoppers
  local r3 = A3:Analyze({ { specID = 65 } }, "TempleOfSethraliss", nsK.db.settings)   -- Holy Paladin: no kick
  local p3 = AS:Build(r3)
  local ed = p3.byReq.TOS_ESSENCE_DISRUPTION
  ok(ed and #ed.kickers == 0 and ed.stoppers and ed.stoppers[1], "no kicker: assigns a stop instead")
  -- Shared cooldown: Restoration Druid's Nature's Cure covers Magic + Poison
  local r4 = A3:Analyze({ { specID = 105 } }, "TempleOfSethraliss", nsK.db.settings)
  local p4 = AS:Build(r4)
  local shared = false
  for _, row in ipairs(p4.dispels) do for _, n in ipairs(row.notes) do if n:find("same cooldown", 1, true) then shared = true end end end
  ok(shared, "shared dispel cooldown noted")
  -- Two dispellers of the same type split dangerous debuffs
  local r5 = A3:Analyze({ { specID = 257 }, { specID = 256 } }, "TempleOfSethraliss", nsK.db.settings)
  local p5 = AS:Build(r5)
  local ic5 = p5.byReq.TOS_IMBUED_CONDUCTION
  ok(ic5.primary and ic5.backup and ic5.primary.index ~= ic5.backup.index, "primary and backup dispeller")
  -- Duplicate specs get distinct labels
  local r6 = A3:Analyze({ { specID = 72 }, { specID = 72 } }, "TempleOfSethraliss", nsK.db.settings)
  local p6 = AS:Build(r6)
  local labels = {}
  for _, p in ipairs(p6.people) do labels[#labels + 1] = p.label end
  ok(labels[1] ~= labels[2], "duplicate specs labeled apart: " .. table.concat(labels, " / "))
  -- Chat lines
  local lines = AS:ChatLines(plan, "Temple of Sethraliss")
  ok(#lines >= 3 and #lines <= 9, "chat lines: " .. #lines)
  for _, l in ipairs(lines) do ok(#l <= 255 and not l:find("|", 1, true), "chat line length/plain") end
  ok(lines[1]:find("assignments", 1, true) and lines[1]:find("1st/2nd", 1, true), "header explains the order")
  local hp
  for _, l in ipairs(lines) do if l:find("^Holy Priest: ") then hp = l end end
  ok(hp and hp:find("DISPEL", 1, true) and hp:find("(Magic)", 1, true), "one line per player, name first: " .. tostring(hp))
  local jobsAll = AS:PlayerJobs(plan)
  ok(#jobsAll == #plan.labels, "every player gets a line")
  -- UI: assignments under the cheat sheet + post button
  nsK.db.currentComp = { 73, 257, 63, 259, 0 }
  nsK:SetManualDungeon("TempleOfSethraliss")
  nsK.UI:Show("plan"); RunTimers()
  local side = nsK.UI.pl.list
  local t = {} for i = 1, side.used do t[#t + 1] = side.pool[i]:GetText() end
  local tx = table.concat(t, "\n")
  local tips = {} for i = 1, side.bused do tips[#tips + 1] = tostring(side.bpool[i].tip) end
  local tt = table.concat(tips, "\n")
  ok(tx:find("Kick: ", 1, true) and tx:find("Dispel: ", 1, true) and tx:find("Prot Warrior", 1, true),
    "assignments shown under each cast, one short line each")
  ok(tt:find("Pummel 15s", 1, true) and tt:find("Purify 8s", 1, true) and tt:find("Base cooldowns", 1, true),
    "abilities, cooldowns and the cooldown note are in the line's tooltip")
  ok(not tx:find("Base cooldowns", 1, true), "cooldown footnote moved into the tooltips")
  ok(not tx:find("Duty across all", 1, true) and tt:find("1st ", 1, true), "kick order shown as 1st/2nd, no duty totals")
  local postBtn = nsK.UI.pl.postPlanBtn
  ok(postBtn and postBtn:IsEnabled() and postBtn.tooltip:find(" assignments", 1, true), "post assignments button")
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" }, party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" } }
  SENT = {}
  postBtn:Click(); postBtn:Click()   -- the planner's group in a real party: twice (1.8.0)
  RunTimers(); RunTimers(); RunTimers(); RunTimers(); RunTimers(); RunTimers()
  ok(#SENT >= 3 and SENT[1].channel == "PARTY" and SENT[1].msg:find(" assignments", 1, true), "plan posted to party, one line per player (" .. #SENT .. ")")
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  nsK.UI:Hide()
end

-- 32. Applicant comparison, sort and filter
do
  EnsembleDB = nil
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
    party2 = { guid = "M", name = "Mia", class = "MAGE", role = "DAMAGER" },
  }
  INSPECT_CACHE = { H = 256, M = 63 }
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  APPLICANTS = {
    [1] = { { name = "Shamy", class = "SHAMAN", role = "DAMAGER", spec = 263, score = 2700, ilvl = 640 } },
    [2] = { { name = "Stabby", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3100, ilvl = 650 } },
    [3] = { { name = "Bear", class = "DRUID", role = "TANK", spec = 104, score = 3500, ilvl = 660 } },
  }
  local nsP = boot()
  local UIp = nsP.UI
  UIp:Show("applicants"); RunTimers()
  local ctx, evals = nsP.ApplicantFit:ForLiveGroup()
  local byName = {}
  for _, ev in ipairs(evals) do byName[ev.members[1].name] = ev end
  local cmp = nsP.ApplicantFit:Compare(ctx, byName.Shamy, byName.Stabby)
  ok(cmp.winner == "a" and cmp.verdict:find("better fit", 1, true), "comparison verdict: " .. cmp.verdict)
  ok(#cmp.stats == 3 and cmp.stats[2].better == "b" and cmp.stats[3].better == "b", "stats: rating and ilvl favor B")
  local hasPoison = false
  for _, x in ipairs(cmp.onlyA) do if x:find("Poison", 1, true) then hasPoison = true end end
  ok(hasPoison, "only A brings Poison dispel")
  ok(#cmp.fixA >= 1 and #cmp.fixB == 0, "dungeon needs only A closes")
  local cmpRole = nsP.ApplicantFit:Compare(ctx, byName.Bear, byName.Stabby)
  ok(cmpRole.winner == "b" and cmpRole.verdict:find("open slot", 1, true), "role conflict decides")
  -- UI pins
  local function cardFor(name)
    for _, c in ipairs(UIp.ap.cards) do if c:IsShown() and c.name:GetText():find(name, 1, true) then return c end end
  end
  cardFor("Shamy").cmp:Click(); RunTimers()
  local function detail() local t = {} for i = 1, UIp.ap.detail.used do t[#t + 1] = UIp.ap.detail.pool[i]:GetText() end return table.concat(t, "\n") end
  ok(detail():find("pin one more", 1, true) and cardFor("Shamy").cmp.text:GetText() == "Pinned", "one pin: hint shown")
  cardFor("Stabby").cmp:Click(); RunTimers()
  ok(detail():find("Comparing", 1, true) and detail():find("SIDE BY SIDE", 1, true), "two pins: comparison shown")
  cardFor("Bear").cmp:Click(); RunTimers()
  ok(#UIp.ap.compare == 2 and UIp.ap.compare[1] == 2 and UIp.ap.compare[2] == 3, "third pin replaces the oldest")
  cardFor("Bear").cmp:Click(); RunTimers()
  ok(#UIp.ap.compare == 1, "clicking a pinned card unpins")
  -- Invite straight from the card
  local invited = {}
  C_LFGList.InviteApplicant = function(id) invited[#invited + 1] = id end
  UIp:Refresh(); RunTimers()
  local inv = cardFor("Shamy").inv
  ok(inv:IsEnabled() and inv.text:GetText() == "Invite", "invite button ready on each applicant")
  inv:Click(); RunTimers()
  ok(invited[1] == 1, "invite sends that applicant's application")
  inv = cardFor("Shamy").inv
  ok(inv.text:GetText() == "Invited" and not inv:IsEnabled(), "card shows Invited afterward")
  local oldIn, oldLead, oldAsst = IsInGroup, UnitIsGroupLeader, UnitIsGroupAssistant
  IsInGroup = function() return true end
  UnitIsGroupLeader = function() return false end
  UnitIsGroupAssistant = function() return false end
  UIp:Refresh(); RunTimers()
  inv = cardFor("Stabby").inv
  ok(not inv:IsEnabled() and inv.tooltip:find("group leader", 1, true), "only the leader or an assistant can invite")
  IsInGroup, UnitIsGroupLeader, UnitIsGroupAssistant = oldIn, oldLead, oldAsst
  C_LFGList.InviteApplicant = function() error("blocked") end
  PRINTED = ""
  UIp:Refresh(); RunTimers()
  cardFor("Stabby").inv:Click(); RunTimers()
  ok(PRINTED:find("didn't accept the invite", 1, true), "a refused invite says so")
  local fullCtx = { open = { TANK = 0, HEALER = 0, DAMAGER = 0 } }
  local can, why = UIp:CanInvite(byName.Bear, fullCtx)
  ok(not can and why:find("full", 1, true), "no invite when the group is full")
  C_LFGList.InviteApplicant = nil
  UIp:Refresh(); RunTimers()
  ok(not cardFor("Bear").inv:IsEnabled(), "no invite button action without the client function")
  -- Sorting and filter
  nsP.db.settings.applicantView.sort = "rating"; UIp:Refresh(); RunTimers()
  local order = {}
  for _, c in ipairs(UIp.ap.cards) do if c:IsShown() then order[#order + 1] = c.name:GetText():match("|c%x%x%x%x%x%x%x%x(%a+)") end end
  ok(order[1] == "Bear" and order[2] == "Stabby", "sorted by rating: " .. table.concat(order, ","))
  ok(UIp.ap.sortBtns.rating.active and not UIp.ap.sortBtns.fit.active, "sort button state")
  nsP.db.settings.applicantView.hidePoor = true; UIp:Refresh(); RunTimers()
  local shown = 0
  for _, c in ipairs(UIp.ap.cards) do if c:IsShown() then shown = shown + 1 end end
  ok(shown == 1 and cardFor("Shamy") and not cardFor("Bear") and not cardFor("Stabby"), "Hide Poor removes poor fits (" .. shown .. " shown)")
  local _, evals2 = nsP.ApplicantFit:ForLiveGroup()
  ok(#evals2 == 3, "shared evaluation list not mutated by the view")
  -- Pin removed when the applicant leaves
  UIp.ap.compare = { 1, 2 }
  APPLICANTS[2] = nil
  nsP.Tracker:RequestUpdate(); RunTimers()
  ok(#UIp.ap.compare == 1, "pin dropped when applicant is gone")
  UIp:Hide()
  LISTING = nil
  APPLICANTS = { [7] = { { name = "Applicant-Realm", class = "SHAMAN", role = "HEALER", spec = 264, score = 2900 } } }
end

-- 33. Run history
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
  }
  INSPECT_CACHE = { H = 257 }
  local nsH = boot()
  local Hs = nsH.History
  local hf
  for _, fr in ipairs(ALLFRAMES) do if fr._events.CHALLENGE_MODE_COMPLETED then hf = fr end end
  ok(hf ~= nil, "history listens for key events")
  local function fire(ev) hf._scripts.OnEvent(hf, ev); RunTimers() end
  local function runKey(mapID, level, timed)
    ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES = mapID, level, { 10, 158 }
    fire("CHALLENGE_MODE_START")
    COMPLETION = { mapChallengeModeID = mapID, level = level, time = 1700500, onTime = timed, keystoneUpgradeLevels = timed and 2 or 0 }
    DEATHS = 4
    fire("CHALLENGE_MODE_COMPLETED")
    ACTIVE_CHALLENGE = nil
  end
  runKey(250, 12, true)
  local h = nsH.db.history
  ok(#h == 1 and h[1].key == "TempleOfSethraliss" and h[1].level == 12 and h[1].result == "timed", "timed run recorded")
  ok(h[1].time == 1701 and h[1].deaths == 4 and h[1].upgrade == 2 and h[1].timeLimit == 1800, "time, deaths, upgrade, limit")
  ok(#h[1].comp == 2 and h[1].comp[1].specID ~= nil, "group snapshot stored")
  ok(#h[1].gaps > 0, "gaps stored at record time")
  ok(nsH.db.activeRun == nil and not nsH.Tracker:IsHeldBy("history"), "tracker released after the key")
  runKey(249, 10, false)
  ok(h[1].result == "overtime", "over-time run recorded")
  -- Leaving the instance keeps the run (1.7.2: you can go back in); a vote to abandon ends it
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = 588, 9
  fire("CHALLENGE_MODE_START")
  fire("PLAYER_ENTERING_WORLD")     -- /reload inside the key: kept
  ok(nsH.db.activeRun ~= nil, "reload inside a key keeps the run")
  ACTIVE_CHALLENGE = nil
  fire("PLAYER_ENTERING_WORLD")
  ok(#h == 2 and nsH.db.activeRun == nil and nsH.History:Away() ~= nil, "leaving without finishing: not abandoned yet")
  hf._scripts.OnEvent(hf, "INSTANCE_ABANDON_VOTE_FINISHED", true); RunTimers()
  ok(#h == 3 and h[1].result == "abandoned" and nsH.History:Away() == nil, "voted to abandon = abandoned")
  -- Practice runs are not recorded
  local before = #h
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = 250, 2
  fire("CHALLENGE_MODE_START")
  COMPLETION = { mapChallengeModeID = 250, level = 2, time = 1000, onTime = true, practiceRun = true }
  fire("CHALLENGE_MODE_COMPLETED")
  ACTIVE_CHALLENGE = nil
  ok(#h == before, "practice runs skipped")
  -- Recording off
  nsH.db.settings.history = false
  ACTIVE_CHALLENGE = 250; fire("CHALLENGE_MODE_START"); ACTIVE_CHALLENGE = nil
  ok(nsH.db.activeRun == nil, "recording can be turned off")
  nsH.db.settings.history = true
  -- Insights from synthetic runs
  local function mk(result, gaps, key) local g = {} for _, t in ipairs(gaps) do g[#g + 1] = { title = t, status = "missing" } end
    return { key = key or "KingsRest", level = 10, result = result, gaps = g } end
  local runs = {
    mk("overtime", { "Bloodlust / Heroism" }), mk("overtime", { "Bloodlust / Heroism" }), mk("timed", { "Bloodlust / Heroism" }),
    mk("timed", {}), mk("timed", {}), mk("timed", { "Curse dispel" }), mk("overtime", {}), mk("abandoned", { "Bloodlust / Heroism" }),
  }
  local ins = Hs:Insights(runs)
  ok(ins.total == 8 and ins.finished == 7 and ins.timed == 4 and ins.abandoned == 1, "insight totals")
  ok(#ins.gaps == 1 and ins.gaps[1].title == "Bloodlust / Heroism", "only gaps with enough samples on both sides")
  ok(math.abs(ins.gaps[1].rateWith - 1/3) < 1e-6 and math.abs(ins.gaps[1].rateWithout - 0.75) < 1e-6, "rates with/without the gap")
  ok(ins.dungeons[1].key == "KingsRest" and ins.dungeons[1].n == 7, "per-dungeon stats")
  -- Cap
  for i = 1, 520 do table.insert(nsH.db.history, 1, mk("timed", {})) end
  runKey(250, 12, true)
  ok(#nsH.db.history == Hs.MAX_RUNS, "history capped at " .. Hs.MAX_RUNS)
  -- UI
  nsH.db.history = { h[1] or mk("timed", {}) }
  nsH.UI:Show("history"); RunTimers()
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  local rt = dump(nsH.UI.hp.runs)
  ok(rt:find("Temple of Sethraliss", 1, true) and rt:find("TIMED", 1, true) and rt:find("Affixes: Fortified", 1, true), "run list rendered")
  ok(dump(nsH.UI.hp.insights):find("1 key recorded", 1, true), "insights rendered")
  nsH.UI.hp.filter = "KingsRest"; nsH.UI:Refresh(); RunTimers()
  ok(dump(nsH.UI.hp.runs):find("No Kings' Rest keys recorded yet.", 1, true), "dungeon filter")
  nsH.UI.hp.clear:Click(); nsH.UI.hp.clear:Click(); RunTimers()
  ok(#nsH.db.history == 0, "clear history (two clicks)")
  nsH.UI:Show("history"); RunTimers()
  ok(nsH.UI.currentTab == "history", "History tab opens")
  nsH.UI:Hide()
end

-- 34. Review fixes
do
  EnsembleDB = nil
  CURRENT_AFFIXES = { 160, 162 }
  local nsR = boot()
  local AF = nsR.Affixes
  AFFIX_INFO[160] = "Xal'atath's Bargain: Devour"; AFFIX_INFO[162] = "Xal'atath's Bargain: Pulsar"
  AF:Refresh()
  ok(AF:Current()[1].def.key == "DEVOUR" and AF:Current()[2].def.key == "PULSAR", "affix 160 = Devour, 162 = Pulsar")
  -- Ascendant: a stop job, not a kick rotation; stop providers assigned
  CURRENT_AFFIXES = { 148 }; AF:Refresh()
  local r = nsR.Analysis:Analyze({ { specID = 65 } }, "TempleOfSethraliss", nsR.db.settings, { keyLevel = 8 })
  local plan = nsR.Assignments:Build(r)
  ok(plan.byReq.AFX_ASCENDANT_1 == nil, "Ascendant (stop or interrupt) is not a kick row")
  -- Dispel row with an alternative: Altar of Fangs enrage (soothe or stop)
  CURRENT_AFFIXES = {}; AF:Refresh()
  local r2 = nsR.Analysis:Analyze({ { specID = 73 }, { specID = 65 } }, "AltarOfFangs", nsR.db.settings)
  local p2 = nsR.Assignments:Build(r2)
  local en = p2.byReq.AOF_ENRAGE
  ok(en and not en.primary and en.stoppers and not en.severe, "no soother: the stun alternative is assigned, not flagged")
  -- Kick fallback includes the requirement's own need (stop-type requirement)
  local fake = { members = r2.members, filled = 2, caps = r2.caps, dungeon = { items = {
    { req = { id = "X1", need = "interrupt", alt = { "stop" }, severity = "high", source = "Test Cast (Mob)" }, status = "thin", providers = {} } } } }
  local saveCaps = fake.caps.interrupt; fake.caps.interrupt = {}
  -- Members have Pummel; to force "no kicker", build with a healer-only roster instead
  local r3 = nsR.Analysis:Analyze({ { specID = 65 } }, "TempleOfSethraliss", nsR.db.settings)
  local p3 = nsR.Assignments:Build(r3)
  ok(p3.byReq.TOS_ESSENCE_DISRUPTION.stoppers ~= nil, "no kicker falls back to stoppers")
  fake.caps.interrupt = saveCaps
  -- Chat chunking never exceeds 250 and never emits a bare prefix
  local longPlan = { kicks = { { severity = "high", cast = string.rep("x", 300), kickers = { { label = "Ann" } } },
    { severity = "high", cast = "Short", kickers = { { label = "Bob" } } } }, dispels = {} }
  for _, l in ipairs(nsR.Assignments:ChatLines(longPlan, "D")) do
    ok(#l <= 255 and not l:match(": $"), "chunked line ok (" .. #l .. ")")
  end
  -- Chat lockdown: print locally instead of sending
  C_ChatInfo = { InChatMessagingLockdown = function() return true end }
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" }, party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" } }
  nsR.db.currentComp = { 73, 257, 0, 0, 0 }
  nsR:SetManualDungeon("TempleOfSethraliss")
  nsR.UI:Show("builder"); RunTimers()
  SENT = {}; PRINTED = ""
  nsR.UI:PostGaps()
  ok(#SENT == 0 and PRINTED:find("copy window", 1, true), "chat lockdown: the gaps post goes to the copy window, like the assignments post")
  C_ChatInfo = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  nsR.UI:Hide()
  -- History: don't abandon while still in a keystone instance with state pending
  local hf
  for _, fr in ipairs(ALLFRAMES) do if fr._events.CHALLENGE_MODE_COMPLETED then hf = fr end end
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES = 250, 9, { 148 }
  hf._scripts.OnEvent(hf, "CHALLENGE_MODE_START"); RunTimers()
  ACTIVE_CHALLENGE = nil
  local oldGII = GetInstanceInfo
  GetInstanceInfo = function() return "Temple of Sethraliss", "party", 8, "Mythic Keystone", 5, 0, false, 1877 end
  nsR.History:OnEnteringWorld()
  ok(nsR.db.activeRun ~= nil, "still in the keystone instance: run kept")
  GetInstanceInfo = oldGII
  nsR.History:OnEnteringWorld()
  ok(nsR.db.activeRun == nil and nsR.History:Away() and #nsR.db.history == 0, "outside: not finished, not abandoned yet")
  hf._scripts.OnEvent(hf, "INSTANCE_ABANDON_VOTE_FINISHED", true); RunTimers()
  ok(nsR.History:Away() == nil and nsR.db.history[1].result == "abandoned", "outside, and the group votes to abandon: abandoned")
  -- Recorded gaps used the run's affixes (Ascendant), not this week's (none)
  local hadAscendant = false
  local r4 = nsR.Analysis:Analyze({ { specID = 73 } }, "TempleOfSethraliss", nsR.db.settings, { keyLevel = 9, affixIDs = { 148 } })
  for _, it in ipairs(r4.dungeon.items) do if it.req.id == "AFX_ASCENDANT_1" then hadAscendant = true end end
  ok(hadAscendant, "Analyze honors a run's own affix list")
  ACTIVE_CHALLENGE, ACTIVE_KEY_AFFIXES = nil, {}
  CURRENT_AFFIXES = {}
end

-- 35. In-client report: Lindormi ID and confirmed instance IDs
do
  EnsembleDB = nil
  local nsZ = boot()
  ok(nsZ.Affixes.Match(165, "Lindormis Fuehrung").key == "LINDORMI", "Lindormi matched by ID 165")
  ok(nsZ.Dungeons:KeyForInstanceMap(2813) == "MurderRow" and nsZ.Dungeons:KeyForInstanceMap(2993) == "AltarOfFangs",
    "confirmed instance IDs known without map data")
end

-- 36. Class suggestions for empty slots only
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  local nsG = boot()
  local A4 = nsG.Analysis
  local slots = { { specID = 73 }, { specID = 257 }, { specID = 63 }, nil, nil }
  local groups = A4:SuggestClasses(slots, nsG.SLOT_ROLES, "TempleOfSethraliss", nsG.db.settings, 4)
  ok(#groups == 1 and groups[1].role == "DAMAGER" and groups[1].open == 2, "only the open role is suggested (2 DPS open)")
  local cl = groups[1].classes
  ok(#cl == 4, "up to 4 classes")
  for i = 2, #cl do ok(cl[i - 1].gain >= cl[i].gain, "ranked best fit first") end
  local seen = {}
  for _, c in ipairs(cl) do
    ok(not seen[c.classFile], "one entry per class"); seen[c.classFile] = true
    ok(#c.reasons > 0, "each suggestion explains why: " .. c.classFile)
    for _, id in ipairs(c.specs) do ok(nsG.UD:GetSpec(id).role == "DAMAGER", "suggested specs fit the open role") end
  end
  -- Synergy reasons appear (a buff for existing players, or an existing buff for them)
  local syn = false
  for _, c in ipairs(cl) do for _, r in ipairs(c.reasons) do if r:find("boosts", 1, true) or r:find("benefits from your", 1, true) then syn = true end end end
  ok(syn, "synergy with filled slots is a reason")
  -- Full group: nothing suggested
  local full = A4:SuggestClasses({ { specID = 73 }, { specID = 257 }, { specID = 63 }, { specID = 259 }, { specID = 262 } },
    nsG.SLOT_ROLES, "TempleOfSethraliss", nsG.db.settings)
  ok(#full == 0, "full group: no suggestions (no swaps)")
  -- Empty healer slot only: healers suggested, nobody else
  local h = A4:SuggestClasses({ { specID = 73 }, nil, { specID = 63 }, { specID = 259 }, { specID = 262 } },
    nsG.SLOT_ROLES, "TempleOfSethraliss", nsG.db.settings)
  ok(#h == 1 and h[1].role == "HEALER" and h[1].slot == 2, "only the empty healer slot")
  -- UI: click fills the empty slot, never replaces a filled one
  nsG.db.currentComp = { 73, 257, 63, 0, 0 }
  nsG:SetManualDungeon("TempleOfSethraliss")
  nsG.UI:Show("builder"); RunTimers()
  local side = nsG.UI.cp.sideList
  local t = {} for i = 1, side.used do t[#t + 1] = side.pool[i]:GetText() end
  local tx = table.concat(t, "\n")
  ok(tx:find("SUGGESTED FOR OPEN SLOTS", 1, true) and tx:find("2 open", 1, true) and tx:find("Why: ", 1, true), "suggestions rendered")
  local btn
  for i = 1, side.bused do if side.bpool[i].tip and side.bpool[i].tip:find("in the open slot", 1, true) then btn = side.bpool[i]; break end end
  ok(btn ~= nil, "suggestion is clickable in the Builder")
  btn:Click(); RunTimers()
  ok(nsG.db.currentComp[1] == 73 and nsG.db.currentComp[2] == 257 and nsG.db.currentComp[3] == 63 and nsG.db.currentComp[4] ~= 0
    and nsG.db.currentComp[5] == 0, "click filled the first empty DPS slot only")
  nsG.db.currentComp = { 73, 257, 63, 259, 262 }
  nsG:Fire("COMP_CHANGED"); RunTimers()
  t = {} for i = 1, side.used do t[#t + 1] = side.pool[i]:GetText() end
  ok(table.concat(t, "\n"):find("All five slots are filled", 1, true), "full group message")
  nsG.UI:Hide()
end

-- 37. No duplicate classes in suggestions (except across roles)
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  local nsD2 = boot()
  local A5 = nsD2.Analysis
  -- Warrior tank, Holy Paladin healer, Fury Warrior + Fire Mage DPS, one DPS open
  local slots = { { specID = 73 }, { specID = 65 }, { specID = 72 }, { specID = 63 }, nil }
  local g = A5:SuggestClasses(slots, nsD2.SLOT_ROLES, "TempleOfSethraliss", nsD2.db.settings, 40)
  local dps = g[1]
  local classes = {}
  for _, c in ipairs(dps.classes) do classes[c.classFile] = true end
  ok(not classes.WARRIOR and not classes.MAGE, "classes already in the DPS role are not suggested again")
  ok(classes.PALADIN, "a class in another role (Holy Paladin healer) can still be suggested for DPS")
  -- Healer and DPS open with a Paladin tank: Paladin can appear for both (different roles)
  local g2 = A5:SuggestClasses({ { specID = 73 }, nil, { specID = 72 }, { specID = 63 }, nil }, nsD2.SLOT_ROLES, "KingsRest", nsD2.db.settings, 40)
  local seen = {}
  for _, grp in ipairs(g2) do
    local inRole = {}
    for _, c in ipairs(grp.classes) do
      ok(not inRole[c.classFile], "no class twice within a role")
      inRole[c.classFile] = true
    end
    seen[grp.role] = inRole
  end
  ok(seen.HEALER and seen.DAMAGER, "both open roles listed")
  -- Pending live member (class only) blocks its class in its role too
  local g3 = A5:SuggestClasses({ { specID = 73 }, { specID = 256 }, { classFile = "ROGUE", role = "DAMAGER" }, nil, nil },
    nsD2.SLOT_ROLES, "TempleOfSethraliss", nsD2.db.settings, 40)
  local rogue = false
  for _, c in ipairs(g3[1].classes) do if c.classFile == "ROGUE" then rogue = true end end
  ok(not rogue, "spec-pending member's class not suggested again for the same role")
end

-- 38. Expanders everywhere, coverers on every THIN/MISSING, summary strip links
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  local nsE = boot()
  local UIe = nsE.UI
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  local function btnWith(l, pred) for i = 1, l.bused do local b = l.bpool[i]; if b:IsShown() and pred(b) then return b end end end
  nsE.db.currentComp = { 73, 257, 72, 71, 0 }
  nsE:SetManualDungeon("TempleOfSethraliss")
  UIe:Show("builder"); RunTimers()
  -- Suggestion reasons: "+N more reasons" expands and folds
  local side = UIe.cp.sideList
  local why = btnWith(side, function(b) return b.tip == "Show all" end)
  ok(why ~= nil, "suggestion reasons have a +N more toggle")
  local u = side.used; why:Click(); RunTimers()
  ok(side.used >= u and dump(side):find("show fewer", 1, true), "reasons expanded, with show fewer")
  btnWith(side, function(b) return b.tip == "Show fewer" end):Click(); RunTimers()
  ok(not dump(side):find("show fewer", 1, true), "reasons folded again")
  -- Cheat sheet "+N more casts"
  UIe:Show("plan"); RunTimers()
  local plan = UIe.pl.list
  local rows = UIe:CheatSheetRows("TempleOfSethraliss")
  local big
  for _, r in ipairs(rows) do if #r.reqs > 5 then big = r end end
  if big then
    ok(dump(plan):find("more cast", 1, true), "cheat sheet shows +N more casts")
    btnWith(plan, function(b) return b.tip == "Show all" end):Click(); RunTimers()
    ok(dump(plan):find("show fewer", 1, true), "cheat sheet expands")
  else
    ok(not dump(plan):find("more in Dungeon readiness", 1, true), "no dead-end '+N more' text in the cheat sheet")
  end
  UIe:Show("composition"); RunTimers()
  -- Summary risks line opens the full problem list
  UIe.cp.riskBtn._scripts.OnClick(UIe.cp.riskBtn); RunTimers()
  ok(dump(UIe.cp.ready):find("All gaps", 1, true) and UIe:IsOpen("risks", false), "risks line opens All gaps")
  -- Finder panel: 8 shown, +N more expands to 16
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  APPLICANTS = {}
  for i = 1, 12 do APPLICANTS[i] = { { name = "A" .. i, class = "ROGUE", role = "DAMAGER", spec = 259 } } end
  PVEFrame:Show(); RunTimers()
  local fp = UIe.fp
  local shown = 0 for i = 1, 16 do if fp.rows[i]:IsShown() then shown = shown + 1 end end
  ok(shown == 8 and fp.more.text:GetText() == "+ 4 more", "panel shows 8 with +4 more")
  fp.more:Click(); RunTimers()
  shown = 0 for i = 1, 16 do if fp.rows[i]:IsShown() then shown = shown + 1 end end
  ok(shown == 12 and fp.more.text:GetText() == "- show fewer", "panel expands to show everyone")
  fp.more:Click(); RunTimers()
  shown = 0 for i = 1, 16 do if fp.rows[i]:IsShown() then shown = shown + 1 end end
  ok(shown == 8, "and folds back")
  -- Applicant detail: remaining gaps with coverers
  UIe:Show("applicants"); RunTimers()
  local d = dump(UIe.ap.detail)
  ok(d:find("Still ", 1, true) and d:find("can cover:", 1, true), "applicant detail: remaining gaps list who can cover them")
  PVEFrame:Hide(); RunTimers()
  UIe:Hide()
  LISTING = nil
  APPLICANTS = { [7] = { { name = "Applicant-Realm", class = "SHAMAN", role = "HEALER", spec = 264, score = 2900 } } }
end

-- 39. Review fixes (presentation)
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  local nsF2 = boot()
  local U2 = nsF2.UI
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  -- Long-cooldown-only kicks: MISSING row keeps its explanation
  nsF2.db.currentComp = { 0, 0, 102, 258, 0 }
  nsF2:SetManualDungeon("NONE")
  U2:Show("builder"); RunTimers()
  local t = dump(U2.cp.ready)
  ok(t:find("rotational", 1, true) and t:find("Covered by: ", 1, true), "missing interrupt row explains long-cooldown-only kicks")
  nsF2.db.currentComp = { 73, 257, 72, 71, 63 }
  nsF2:SetManualDungeon("TempleOfSethraliss")
  -- Chips never run past the strip: they wrap onto more rows at any width
  local function check(width)
    U2.cp.chipBar._w = width; U2:Refresh(); RunTimers()
    local inside, shown = true, 0
    for _, b in ipairs(U2.cp.chips) do
      if b:IsShown() then
        shown = shown + 1
        local x = b._point[4]
        if x + b._w > width + 0.5 then inside = false end
      end
    end
    return inside, shown, U2.cp.chipRows, U2.cp.sumPanel._h
  end
  local in1, n1, rows1, h1 = check(200)
  ok(in1 and n1 == #U2.cp.lastReady.chips and rows1 > 1, "narrow strip: every chip shown, wrapped, inside the edge (" .. rows1 .. " rows)")
  local in2, n2, rows2, h2 = check(2000)
  ok(in2 and n2 == n1 and rows2 == 1 and h2 < h1, "wide strip: one row, shorter panel")
  local in3 = check(952 - 40)
  ok(in3, "default width: chips inside the edge")
  local below = false
  for _, pt in ipairs(U2.cp.left._points or {}) do if pt[2] == U2.cp.sumPanel and pt[3] == "BOTTOMLEFT" then below = true end end
  ok(below, "columns hang below the summary strip, so a taller strip pushes them down")
  U2.cp.chipBar._w = 900
  -- Coverers include a short requirement's alternative (Altar enrage: soothe or stop)
  local r = nsF2.Analysis:Analyze({ { specID = 65 } }, "AltarOfFangs", nsF2.db.settings)
  for _, it in ipairs(r.dungeon.items) do if it.req.id == "AOF_ENRAGE" then it.status = "missing" end end  -- as if nobody could stop it
  local ready = nsF2.Analysis:Readiness(r)
  local sooth = ready.rows.soothe
  local hasStop = false
  for _, k in ipairs(sooth and sooth.coverKeys or {}) do if k == "stop" then hasStop = true end end
  ok(sooth and hasStop, "coverers for soothe also consider stops")
  -- Text size grows slot rows
  U2:SetTextSize(125)
  ok(U2.cp.slotRows[1]._h > 40, "slot rows grow with text size")
  U2:SetTextSize(100)
  ok(U2.cp.slotRows[1]._h == 40, "and shrink back")
  U2:Hide()
end

-- 40. Learning features
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 72, role = "DAMAGER" } }
  local nsL = boot()
  local UIl = nsL.UI
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  -- 1. Explanations: every capability has one; shown in open rows; off switch removes only teaching text
  for _, c in ipairs(nsL.UD.CAPS) do ok(nsL.UD:CapExplain(c.key) ~= nil, "explanation for " .. c.key) end
  nsL.db.currentComp = { 73, 257, 72, 71, 0 }
  nsL:SetManualDungeon("TempleOfSethraliss")
  UIl:Show("builder"); RunTimers()
  local rt = dump(UIl.cp.ready)
  ok(rt:find("Removes Poisons from your group.", 1, true), "explanation shown under an open need")
  UIl:Show("plan"); RunTimers()
  ok(dump(UIl.pl.list):find("Dispel every one or it stuns on expiry.", 1, true), "mechanic notes in Assignments")
  UIl:Show("composition"); RunTimers()
  nsL.db.settings.explain = false; UIl:Refresh(); RunTimers()
  local rt2 = dump(UIl.cp.ready)
  ok(not rt2:find("Removes Poisons from your group.", 1, true) and rt2:find("Can cover it", 1, true) and rt2:find("Cytotoxin", 1, true),
    "expert mode drops explanations but keeps every gap and coverer")
  UIl:Show("plan"); RunTimers()
  ok(not dump(UIl.pl.list):find("Dispel every one or it stuns", 1, true), "expert mode: Assignments without notes")
  UIl:Show("composition"); RunTimers()
  nsL.db.settings.explain = true
  -- glossary
  UIl:ShowGlossary(); RunTimers()
  local g = dump(UIl.glossary.list)
  ok(UIl.glossary:IsShown() and g:find("THIN", 1, true) and g:find("Rotational kick", 1, true) and g:find("Curse dispel", 1, true), "glossary")
  UIl.glossary:Hide()
  -- 2. Every requirement has a mechanic note
  local missingNote = 0
  for _, k in ipairs(nsL.Dungeons.order) do for _, q in ipairs(nsL.Dungeons.list[k].requirements) do if not q.note then missingNote = missingNote + 1 end end end
  ok(missingNote == 0, "every requirement explains its mechanic")
  -- 7. Your job (your spec is Fury Warrior, in slot 3)
  UIl:Show("plan"); RunTimers()
  local pt = dump(UIl.pl.mine)
  ok(pt:find("YOUR ASSIGNMENTS", 1, true) and pt:find("As Fury Warrior", 1, true) and pt:find("Kick:", 1, true), "your assignments from the plan")
  ok(UIl.pl.rightTitle:GetText():find("^ASSIGNMENTS: ") and dump(UIl.pl.list):find("KICK", 1, true), "full assignments beside them")
  nsL.db.currentComp = { 73, 257, 71, 63, 0 }; UIl:Refresh(); RunTimers()
  ok(dump(UIl.pl.mine):find("Put your own spec (Fury Warrior)", 1, true), "hint when your spec isn't in the comp")
  UIl:Show("composition"); RunTimers()
  -- 6. Spec preview in the slot menu
  nsL.db.currentComp = { 73, 257, 72, 71, 0 }; UIl:Refresh(); RunTimers()
  local prev = UIl:SpecPreviewText(5, 263)
  ok(prev:find("Enhancement Shaman", 1, true) and prev:find("Poison dispel", 1, true) and prev:find("Net: +", 1, true), "spec preview: " .. prev:sub(1, 80))
  ok(UIl:SpecPreviewText(3, 72):find("Already in this slot", 1, true), "preview for the current spec")
  local repl = UIl:SpecPreviewText(2, 256)
  ok(repl:find("replacing Holy Priest", 1, true), "preview says what it replaces")
  local items
  local oldShow = UIl.ShowMenu
  UIl.ShowMenu = function(_, _, it) items = it end
  UIl:OpenSpecMenu(UIl.cp.slotRows[5], 5)
  UIl.ShowMenu = oldShow
  local firstSpec
  for _, it in ipairs(items) do if it.specID and not firstSpec then firstSpec = it end end
  ok(firstSpec and type(firstSpec.tooltip) == "function" and firstSpec.tooltip():find("Net:", 1, true), "spec menu items carry the preview")
  ok(items[2].text == "Pick a friend or guildmate..." and items[2].onClick, "the slot menu offers the friends and guild picker (1.5.1)")
  -- 3. Dungeon primer
  UIl:Show("dungeons"); RunTimers()
  UIl:SetPrimerPick("TempleOfSethraliss"); UIl:Refresh(); RunTimers()
  UIl:ShowBestClasses(); RunTimers()   -- 1.7.0: the right-hand column became the "Best classes here" panel
  local at, vt = dump(UIl.pp.asks), dump(UIl.bestClasses.list)
  UIl.bestClasses:Hide()
  ok(at:find("MAGIC DISPEL", 1, true) and at:find("Imbued Conduction", 1, true) and at:find("Dispel every one", 1, true), "primer: needs with mechanics")
  ok(vt:find("TANK", 1, true) and vt:find("HEALER", 1, true) and vt:find("DPS", 1, true) and vt:find("answers:", 1, true), "primer: best value per role")
  ok(vt:find("KEY NEEDS: TEMPLE OF SETHRALISS", 1, true) and not vt:find("Kick: 1", 1, true), "primer: key needs, no assignments")
  local prof = nsL.Analysis:DungeonProfile("TempleOfSethraliss", nsL.db.settings)
  ok(prof.needs[1].worst == "critical", "primer: most dangerous need first")
  for _, role in ipairs({ "TANK", "HEALER", "DAMAGER" }) do
    local l = prof.roles[role]
    for i = 2, #l do ok(l[i - 1].score >= l[i].score, "primer ranking " .. role) end
  end
  ok(UIl.cp.lastPlan ~= false, "primer leaves the Builder's plan alone")
  UIl:Show("dungeons"); ok(UIl.currentTab == "dungeons", "Dungeon tab opens")
  UIl:Hide()
end

-- 41. Score breakdown, wait times, Group Finder tooltips
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
  }
  INSPECT_CACHE = { H = 257 }
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  APPLICANTS = { [1] = { { name = "Shamy", class = "SHAMAN", role = "DAMAGER", spec = 263 } },
                 [2] = { { name = "Bear", class = "DRUID", role = "TANK", spec = 104 } } }
  NOW = 1000
  local nsS2 = boot()
  local US = nsS2.UI
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  US:Show("applicants"); RunTimers()
  local _, evs = nsS2.ApplicantFit:ForLiveGroup()
  local sham
  for _, ev in ipairs(evs) do if ev.applicantID == 1 then sham = ev end end
  local sum = 0
  for _, b in ipairs(sham.breakdown) do sum = sum + b.points end
  ok(math.abs(sum - sham.gain) < 0.01, "breakdown adds up to the gain")
  US.ap.selected = 1; US:Refresh(); RunTimers()
  ok(dump(US.ap.detail):find("+ Why " .. sham.score .. "?", 1, true), "Why N? line (folded)")
  US:SetOpen("score:1", true); RunTimers()
  local d = dump(US.ap.detail)
  ok(d:find("covers Poison dispel for Cytotoxin", 1, true) and d:find("between them.", 1, true) and d:find("Total:", 1, true)
    and not d:find("Looking ahead", 1, true), "breakdown shown (pick rating, no look-ahead part)")
  ok(d:find("Group after: ", 1, true), "detail: Group after line under Group after inviting")
  US.ap.selected = 2; US:SetOpen("score:2", true); RunTimers()
  ok(dump(US.ap.detail):find("capped at 15", 1, true), "role-conflict breakdown explains the cap")
  -- Wait times
  local card
  for _, c in ipairs(US.ap.cards) do if c:IsShown() and c.name:GetText():find("Shamy", 1, true) then card = c end end
  ok(card.wait:GetText():find("waiting 0:00", 1, true), "wait time starts at 0:00, on its own line part")
  NOW = 1000 + 200; TickAll()
  ok(card.wait:GetText():find("waiting 3:20", 1, true), "ticker updates wait time: " .. card.wait:GetText())
  -- Group Finder tooltip hook
  PVEFrame:Show(); RunTimers()
  ok(HOOKS.LFGListApplicantMember_OnEnter == nil, "no hook when the Blizzard function doesn't exist")
  LFGListApplicantMember_OnEnter = function() end
  US.tipHooked = nil; US:AttachFinderPanel()
  ok(type(HOOKS.LFGListApplicantMember_OnEnter) == "function", "hooked Blizzard applicant tooltip")
  local lines = {}
  GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
  local parent = CreateFrame("Frame"); parent.applicantID = 1
  local member = CreateFrame("Button"); member.GetParent = function() return parent end
  HOOKS.LFGListApplicantMember_OnEnter(member)
  local tl = table.concat(lines, "\n")
  ok(tl:find("Ensemble: ", 1, true) and tl:find("/100", 1, true) and not tl:find("|H", 1, true), "fit added to the Blizzard tooltip")
  nsS2.db.settings.finderTooltip = false; lines = {}
  HOOKS.LFGListApplicantMember_OnEnter(member)
  ok(#lines == 0, "tooltip lines can be switched off")
  LFGListApplicantMember_OnEnter = nil
  PVEFrame:Hide(); RunTimers()
  US:Hide()
  LISTING = nil
  APPLICANTS = { [7] = { { name = "Applicant-Realm", class = "SHAMAN", role = "HEALER", spec = 264, score = 2900 } } }
end

-- 42. Lessons after each key
do
  EnsembleDB = nil
  local nsH2 = boot()
  local Hs = nsH2.History
  local function run(result, gaps, key) return { key = key or "TempleOfSethraliss", result = result, gaps = gaps, deaths = 3 } end
  local poison = { title = "Poison dispel", status = "missing", severity = "medium", source = "Cytotoxin" }
  local lust = { title = "Bloodlust / Heroism", status = "missing", severity = "high" }
  local old1 = run("overtime", { poison })
  local cur = run("overtime", { poison, lust })
  local runs = { cur, old1, run("timed", { poison }) }
  local text, tone = Hs:Lesson(cur, runs)
  ok(tone == "warn" and text:find("Over time with no Bloodlust / Heroism", 1, true) and text:find("Poison dispel (Cytotoxin, medium)", 1, true), "lesson: " .. text)
  local t2 = Hs:Lesson(run("overtime", { poison }), runs)
  ok(t2:find("Also missing in 2 other over-time keys here", 1, true), "lesson spots a repeat pattern: " .. t2)
  local t3, tone3 = Hs:Lesson(run("timed", {}), runs)
  ok(tone3 == "good" and t3:find("nothing missing", 1, true), "timed clean lesson")
  ok(Hs:Lesson(run("timed", { poison }), runs):find("Timed despite no Poison dispel", 1, true), "timed despite a gap")
  ok(Hs:Lesson(run("overtime", {}), runs):find("time went elsewhere", 1, true), "over time with no gaps")
  ok(Hs:Lesson(run("abandoned", { poison }), runs) == nil, "no lesson for abandoned keys")
  nsH2.db.history = { cur, old1 }
  nsH2.UI:Show("history"); RunTimers()
  local t = {} for i = 1, nsH2.UI.hp.runs.used do t[#t + 1] = nsH2.UI.hp.runs.pool[i]:GetText() end
  ok(table.concat(t, "\n"):find("Lesson: Over time with", 1, true), "lesson shown in the run list")
  nsH2.UI:Hide()
end

-- 43. Learning review fixes
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  local nsQ = boot()
  nsQ.db.currentComp = { 0, 0, 0, 0, 0 }
  nsQ:SetManualDungeon("NONE")
  nsQ.UI:Show("builder"); RunTimers()
  local t = nsQ.UI:SpecPreviewText(1, 73)
  ok(t:find("Empty group", 1, true) and not t:find("adds a gap", 1, true) and t:find("Net: +", 1, true), "empty Builder preview shows only what the spec covers")
  -- Verbs: missing -> covers, thin -> shores up
  local A = nsQ.Analysis
  local one = A:Analyze({ { specID = 73 } }, "KingsRest", nsQ.db.settings)
  local two = A:Analyze({ { specID = 73 }, { specID = 72 } }, "KingsRest", nsQ.db.settings)
  local none = A:Analyze({ { specID = 65 } }, "KingsRest", nsQ.db.settings)
  local function has(delta, pat) for _, d in ipairs(delta) do if d.text:find(pat) then return true end end end
  ok(has(A:ScoreDelta(none, A:Analyze({ { specID = 65 }, { specID = 73 } }, "KingsRest", nsQ.db.settings)), "^covers Interrupt"), "missing -> covers")
  ok(has(A:ScoreDelta(one, two), "^shores up Interrupt"), "thin -> shores up")
  -- Lesson repeat counting respects status
  local Hs = nsQ.History
  local thin = { title = "Magic dispel", status = "thin", severity = "critical" }
  local miss = { title = "Magic dispel", status = "missing", severity = "critical" }
  local cur = { key = "KingsRest", result = "overtime", gaps = { thin } }
  local txt = Hs:Lesson(cur, { cur, { key = "KingsRest", result = "overtime", gaps = { miss } }, { key = "KingsRest", result = "overtime", gaps = { thin } } })
  ok(txt:find("Also thin in 1 other", 1, true), "repeat counted only for the same status: " .. txt)
  nsQ.UI:Hide()
end

-- 44. Your fit in Group Finder search results, best key, need filters, chat style, minimap logo
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  local savedPlayer = ROSTER.player
  ROSTER.player = { guid = "P", name = "Me", class = "ROGUE", spec = 259, role = "DAMAGER" }
  local nsF = boot()
  local UDf, LFf, Af = nsF.UD, nsF.ListingFit, nsF.Analysis
  -- Localized spec names -> spec IDs (search results may only give the name)
  local oldGSI = GetSpecializationInfoByID
  GetSpecializationInfoByID = function(id)
    local p = UDf:GetSpec(id)
    if p then return id, "Loc" .. p.name, "", 1, p.role, p.class end
  end
  ok(LFf.SpecFromName("DRUID", "LocBalance") == 102 and LFf.SpecFromName("DRUID", "Nope") == nil, "spec found from its localized name")

  -- Evaluate: Blood DK + Holy Paladin + Balance Druid in Murder Row (needs a soothe); you are an Assassination Rogue.
  local members = { { specID = 250, role = "TANK" }, { specID = 65, role = "HEALER" }, { specID = 102, role = "DAMAGER" } }
  local me = LFf:PlayerMember()
  ok(me and me.specID == 259 and me.isPlayer, "you are read from your own spec")
  local res = LFf:Evaluate(members, "MurderRow", me, nsF.db.settings)
  ok(res.rating and res.score >= 0 and not res.roleConflict, "listing evaluated: " .. tostring(res.rating and res.rating.word) .. " " .. tostring(res.score))
  local function has(list, cap) for _, e in ipairs(list) do if e.cap == cap then return true end end end
  ok(has(res.maybeAdds, "soothe"), "Soothe: you'd add it, but their Druid may have it through a talent")
  ok(not has(res.adds, "soothe"), "an uncertain gap is not listed as a sure add")
  local allLists = 0
  for _, l in ipairs({ res.adds, res.maybeAdds, res.maybe, res.still }) do allLists = allLists + #l end
  ok(allLists > 0, "breakdown has entries")
  -- A healer applying to a group that has one: Poor, no slot
  local healer = { specID = 105, profile = UDf:GetSpec(105), isPlayer = true, role = "HEALER" }
  local r2 = LFf:Evaluate(members, "TempleOfSethraliss", healer, nsF.db.settings)
  ok(r2.roleConflict and r2.rating.key == "poor" and r2.score <= 15, "no open slot for your role is Poor")
  -- Your own talents: a talent you know counts as certain
  local oldIPS = IsPlayerSpell
  IsPlayerSpell = function(id) return id == UDf:SpellID("Soothe") end
  local druid = LFf:PlayerProfile(103)
  local soothe = druid.caps.soothe[1]
  ok(soothe.owned and not soothe.talent, "a talent you have is no longer 'maybe'")
  IsPlayerSpell = function() return false end
  local druid2 = LFf:PlayerProfile(103)
  ok(druid2.caps.soothe and druid2.caps.soothe[1].talent, "a talent you seem to lack stays a talent (never removed)")
  IsPlayerSpell = oldIPS

  -- Reading a search result (stubbed client API)
  local oldInfoTable = C_LFGList.GetActivityInfoTable
  C_LFGList.GetActivityInfoTable = function(id) if id == 9001 then return { mapID = 2813, fullName = "Murder Row" } end return oldInfoTable(id) end
  local RESULTS = {
    [41] = { info = { activityIDs = { 9001 }, numMembers = 3 }, members = {
      { classFilename = "DEATHKNIGHT", specName = "LocBlood", assignedRole = "TANK" },
      { classFilename = "PALADIN", specName = "LocHoly", assignedRole = "HEALER" },
      { classFilename = "DRUID", specName = "LocBalance", assignedRole = "DAMAGER" } } },
    [42] = { info = { activityIDs = { 9001 }, numMembers = 1 }, members = { { classFilename = "MAGE", assignedRole = "DAMAGER" } } },
    [43] = { info = { activityIDs = { 777 }, numMembers = 1 }, members = { { classFilename = "MAGE", specName = "LocFire", assignedRole = "DAMAGER" } } },
  }
  C_LFGList.GetSearchResultInfo = function(id) return RESULTS[id] and RESULTS[id].info end
  C_LFGList.GetSearchResultPlayerInfo = function(id, i) return RESULTS[id] and RESULTS[id].members[i] end
  C_LFGList.GetSearchResults = function() return 3, { 41, 42, 43 } end
  local m41 = LFf:Members(41)
  ok(#m41 == 3 and m41[1].specID == 250 and m41[3].specID == 102, "search result members mapped to spec IDs")
  ok(LFf:Members(42)[1].specID == nil and LFf:Members(42)[1].classFile == "MAGE", "member without a spec keeps its class")
  ok(LFf:DungeonFor(41) == "MurderRow" and LFf:DungeonFor(43) == nil, "listing dungeon from the activity's instance map; non-Season listings ignored")
  ok(LFf:Cached(41) == nil, "nothing cached before the first evaluation")
  local r41 = LFf:ForResult(41)
  ok(r41 and r41.resultID == 41 and LFf:Cached(41) == r41, "result evaluated and cached")
  ok(LFf:ForResult(43) == nil, "no answer for a non-Season listing")
  -- The line for your Sign Up note
  local FSa = nsF.FinderSearch
  C_MythicPlus.GetSeasonBestForMap = function(mapID) if mapID == nsF.Dungeons.CHALLENGE_MAP_IDS.MurderRow then return { level = 13 }, nil end end
  C_ChallengeMode.GetOverallDungeonScore = function() return 2950.4 end
  local line = FSa:ApplyLineText(41)
  ok(line and line:find("2950, timed %+13 here%.") and #line <= FSa.APPLY_MAX, "apply line: spec, rating, best here: " .. tostring(line))
  local dialog = CreateFrame("Frame")
  LFGListApplicationDialog_Show = function() end
  FSa:Hook()
  ok(FSa.applyHooked and HOOKS.LFGListApplicationDialog_Show, "sign up hook attached")
  HOOKS.LFGListApplicationDialog_Show(dialog, 41)
  ok(FSa.applyBox:IsShown() and FSa.applyBox.box:GetText() == line, "line shown under the dialog")
  FSa.applyBox.box._scripts.OnTextChanged(FSa.applyBox.box, true)
  ok(FSa.applyBox.box:GetText() == line, "read-only: typing restores the line")
  nsF.db.settings.applyLine = false
  HOOKS.LFGListApplicationDialog_Show(dialog, 41)
  ok(not FSa.applyBox:IsShown(), "setting off: no line")
  nsF.db.settings.applyLine = true
  HOOKS.LFGListApplicationDialog_Show(dialog, 43)
  ok(not FSa.applyBox:IsShown(), "non-Season listing: no line")
  -- Issue #4: another addon replaces LFGListApplicationDialog_Show after our hook, so the
  -- function hook never fires. The dialog's OnShow hook still shows the line, from the
  -- dialog's own resultID, else the search panel's selected result.
  local realDialog = CreateFrame("Frame", "LFGListApplicationDialog"); realDialog:Hide()
  FSa.dialogHooked = nil
  FSa:Hook()
  ok(FSa.dialogHooked, "sign up: the dialog's OnShow is hooked")
  FSa.applyBox:Hide()
  realDialog.resultID = 41
  realDialog:Show()   -- the replacing addon's own show: only OnShow reaches us
  ok(FSa.applyBox:IsShown() and FSa.applyBox.box:GetText() == line, "sign up: OnShow shows the line with the dialog's resultID")
  realDialog:Hide(); FSa.applyBox:Hide()
  realDialog.resultID = nil
  LFGListFrame = { SearchPanel = { selectedResult = 41 } }
  realDialog:Show()
  ok(FSa.applyBox:IsShown() and FSa.applyBox.box:GetText() == line, "sign up: falls back to the search panel's selected result")
  realDialog:Hide(); FSa.applyBox:Hide()
  LFGListFrame = nil
  realDialog:Show()
  ok(not FSa.applyBox:IsShown(), "sign up: no listing known, no line (and no error)")
  realDialog:Hide()
  local hookAgain = realDialog._scripts.OnShow
  FSa:Hook()
  ok(realDialog._scripts.OnShow == hookAgain, "sign up: OnShow is hooked once")
  -- /ens verify: issecurevariable on the three hooked globals names the addon that replaced one.
  LFGListSearchEntry_Update = function() end
  LFGListUtil_SetSearchEntryTooltip = function() end
  issecurevariable = function(name)
    if name == "LFGListApplicationDialog_Show" or name == "LFGListSearchEntry_Update" then return false, "EllesmereUIQoL" end
    return true
  end
  local vt = nsF.Verify:Build()
  ok(vt:find("[WARN] LFGListApplicationDialog_Show was replaced by EllesmereUIQoL (affects the Sign Up note line). The Sign Up line uses the dialog's OnShow instead, so it still works.", 1, true),
    "verify: a replaced Sign Up function names the addon and says the line still works")
  ok(vt:find("[WARN] LFGListSearchEntry_Update was replaced by EllesmereUIQoL (affects listing markers in search results). Listing markers in search results may not appear while it's loaded.", 1, true),
    "verify: a replaced row function names the addon and the feature affected")
  ok(vt:find("[OK] LFGListUtil_SetSearchEntryTooltip is Blizzard's own", 1, true), "verify: an untouched hooked function is OK")
  issecurevariable = nil
  vt = nsF.Verify:Build()
  ok(vt:find("issecurevariable missing", 1, true), "verify: a missing issecurevariable is a WARN, not an error")
  LFGListApplicationDialog = nil
  LFGListSearchEntry_Update, LFGListUtil_SetSearchEntryTooltip = nil, nil
  C_MythicPlus.GetSeasonBestForMap, C_ChallengeMode.GetOverallDungeonScore, LFGListApplicationDialog_Show = nil, nil, nil

  -- Markers on Blizzard's rows (styles) and the tooltip
  local FSf = nsF.FinderSearch
  LFGListSearchEntry_Update = function() end
  LFGListUtil_SetSearchEntryTooltip = function() end
  FSf:Hook()
  ok(FSf.rowsHooked and FSf.tipHooked and HOOKS.LFGListSearchEntry_Update and HOOKS.LFGListUtil_SetSearchEntryTooltip, "row and tooltip hooks attached")
  local hookedOnce = HOOKS.LFGListSearchEntry_Update
  FSf:Hook()
  ok(HOOKS.LFGListSearchEntry_Update == hookedOnce, "hooks are not attached twice")
  local row = CreateFrame("Button", nil, UIParent); row.resultID = 41
  function row:GetHeight() return 36 end
  HOOKS.LFGListSearchEntry_Update(row); RunTimers()
  local mk = FSf:MarkerFor(row)
  ok(rawget(row, "cmMarker") == nil, "no field written onto the Blizzard result button")
  ok(mk and mk.segs[1] and mk.segs[1]:IsShown() and rawget(mk, "badge") == nil, "edge stripe is the listing marker (no badges)")
  nsF.db.settings.listingMarker = "off"; FSf:UpdateButton(row)
  ok(not mk.segs[1]:IsShown() and not mk.tint:IsShown(), "marker off hides everything")
  nsF.db.settings.listingMarker = "stripe"; nsF.db.settings.listingHidePoor = true
  local pr = CreateFrame("Button", nil, UIParent); pr.resultID = 41
  function pr:GetHeight() return 36 end
  local savedRating = r41.rating
  r41.rating = nsF.ApplicantFit.RATINGS.poor
  FSf:UpdateButton(pr)
  ok(not (FSf:MarkerFor(pr) and FSf:MarkerFor(pr).segs[1] and FSf:MarkerFor(pr).segs[1]:IsShown()), "Poor fits can be left unmarked")
  r41.rating = savedRating; nsF.db.settings.listingHidePoor = false
  local lines = {}
  local tip = { AddLine = function(_, t) lines[#lines + 1] = t end, Show = function() end }
  HOOKS.LFGListUtil_SetSearchEntryTooltip(tip, 41)
  local all = table.concat(lines, "\n")
  ok(all:find("your fit", 1, true) and all:find("may already have it", 1, true) and all:find("talents can't be seen", 1, true) and not all:find("affixes", 1, true), "tooltip shows your fit and uncertainty, no affix note")
  ok(all:find("Group after you: ", 1, true) and not all:find("Still missing after you", 1, true), "tooltip: Group after you replaces Still missing after you")
  nsF.db.settings.listingTooltip = false
  lines = {}; FSf:AddTooltip(tip, 41)
  ok(#lines == 0, "tooltip lines can be turned off")
  nsF.db.settings.listingTooltip = true
  C_LFGList.GetActivityInfoTable = oldInfoTable

  -- Best key for this group
  local ranked = Af:RankDungeons(members, nsF.db.settings)
  ok(#ranked == #nsF.Dungeons.order, "every Season dungeon ranked")
  local sorted = true
  for i = 2, #ranked do if ranked[i].penalty + 0.01 < ranked[i - 1].penalty then sorted = false end end
  ok(sorted, "best key list sorted best first")
  nsF.db.currentComp = { 250, 65, 102, 0, 0 }
  nsF:SetManualDungeon("AUTO")
  nsF.UI:Show("builder"); RunTimers()
  nsF.UI:ShowBestKey()
  ok(nsF.UI.bestKey and nsF.UI.bestKey:IsShown() and nsF.UI.bestKey.list.used > 8, "best key popup lists the dungeons")
  nsF.UI.cp.bestKeyBtn:Click()
  ok(nsF.UI.bestKey:IsShown(), "the Best key button opens it")

  -- Needs that matter: ignoring a need removes it everywhere
  local base = Af:Analyze({ { specID = 250 } }, "TempleOfSethraliss", nsF.db.settings)
  local function itemFor(r, need) for _, it in ipairs(r.dungeon.items) do if it.req.need == need then return it end end end
  ok(itemFor(base, "dispel_poison") ~= nil, "poison requirement present by default")
  nsF.db.settings.ignoredNeeds = { dispel_poison = true }
  local ign = Af:Analyze({ { specID = 250 } }, "TempleOfSethraliss", nsF.db.settings)
  ok(itemFor(ign, "dispel_poison") == nil and Af:Readiness(ign, nsF.db.settings).rows.dispel_poison == nil, "ignored need left out of checks and readiness")
  ok(Af:Penalty(ign) < Af:Penalty(base), "ignored need no longer costs points")
  nsF.db.settings.ignoredNeeds = { interrupt = true }
  local ki = Af:Analyze({ { specID = 65 } }, "TempleOfSethraliss", nsF.db.settings)
  local agg = false
  for _, it in ipairs(ki.dungeon.items) do if it.aggregate or it.req.need == "interrupt" then agg = true end end
  ok(not agg, "ignoring interrupts drops the kick count check too")
  nsF.db.settings.ignoredNeeds = {}
  nsF.db.settings.hideLowSeverity = true
  local lowLeft = false
  for _, it in ipairs(Af:Analyze({ { specID = 250 } }, "TempleOfSethraliss", nsF.db.settings).dungeon.items) do
    if it.req.severity == "low" then lowLeft = true end
  end
  ok(not lowLeft, "low-severity requirements hidden")
  nsF.db.settings.hideLowSeverity = false

  -- Party chat style
  local rr = Af:Analyze({ { specID = 250 } }, "TempleOfSethraliss", nsF.db.settings)
  local full = nsF.UI:GapsMessage(rr)
  nsF.db.settings.chatStyle = "short"
  local short = nsF.UI:GapsMessage(rr)
  ok(full:find("Cytotoxin", 1, true) and short:find("^%[Ensemble%]") and not short:find("Cytotoxin", 1, true), "short gaps post drops the casts")
  local plan = nsF.Assignments:Build(Af:Analyze({ { specID = 250 }, { specID = 65 }, { specID = 259 }, { specID = 62 } }, "TempleOfSethraliss", nsF.db.settings))
  local sl = nsF.Assignments:ChatLines(plan, "Temple", "short")
  local fl = nsF.Assignments:ChatLines(plan, "Temple", "full")
  ok(#sl == #fl and #sl >= 3, "short and full posts both give every player a line")
  local slt = table.concat(sl, "\n", 2)
  ok(not slt:find("Backup", 1, true) and not slt:find("[", 1, true) and table.concat(fl, "\n", 2):find("[", 1, true), "short drops mobs and backups")
  -- Healers kick less: a Resto Shaman (30s Wind Shear) no longer carries the most kicks
  local tp = nsF.Assignments:Build(Af:Analyze({ { specID = 581 }, { specID = 264 }, { specID = 63 }, { specID = 70 }, { specID = 102 } }, "TempleOfSethraliss", nsF.db.settings))
  local kc = {}
  for _, row in ipairs(tp.kicks) do for _, k in ipairs(row.kickers) do kc[k.index] = (kc[k.index] or 0) + 1 end end
  ok((kc[2] or 0) < math.max(kc[1] or 0, kc[4] or 0), "healer takes fewer kicks than the tank or melee (" .. tostring(kc[2]) .. ")")
  -- Defensive alternatives are a group note, not one player's job
  local mr = nsF.Assignments:Build(Af:Analyze({ { specID = 73 }, { specID = 257 }, { specID = 253 }, { specID = 265 }, { specID = 258 } }, "MurderRow", nsF.db.settings))
  local mrl = table.concat(nsF.Assignments:ChatLines(mr, "Murder Row", "full"), "\n")
  ok(mrl:find("Nobody can remove", 1, true) and mrl:find("Bleed", 1, true), "no-dispel needs become a group line")
  -- The group line names the defensives the group has (as the sheet's note does); they're
  -- still not one player's job.
  local defLine, curseLine, playerHasDef
  for _, l in ipairs(nsF.Assignments:ChatLines(mr, "Murder Row", "full")) do
    if l:find("^Nobody can remove") then
      if l:find("Guardian Spirit", 1, true) then defLine = l else curseLine = l end
    elseif l:find("Guardian Spirit", 1, true) then playerHasDef = true end
  end
  ok(defLine and defLine:find("Bleed (Cutpurse / Glaive Toss / Sharp Nail / Flay)", 1, true) and defLine:find(": use defensives (", 1, true) and not playerHasDef,
    "defensives named in the group line, not as a job: " .. tostring(defLine))
  ok(curseLine == "Nobody can remove Curse (Curse of Doom), and nobody has an external defensive for it: use your own.",
    "a cast with no defensive gets its own line: " .. tostring(curseLine))
  -- With no defensive for it, the line says so instead of "use defensives".
  local saved = {}
  for i, row in ipairs(mr.dispels) do saved[i] = row.defensives; row.defensives = nil end
  local noDef
  for _, l in ipairs(nsF.Assignments:ChatLines(mr, "Murder Row", "full")) do if l:find("^Nobody can remove") then noDef = l end end
  ok(noDef and not noDef:find("use defensives", 1, true) and noDef:find("Bleed (Cutpurse / Glaive Toss / Sharp Nail / Flay)", 1, true) and noDef:find("Curse (Curse of Doom)", 1, true)
    and noDef:find("nobody has an external defensive for them: use your own.", 1, true),
    "no defensive in the group: said plainly: " .. tostring(noDef))
  for i, row in ipairs(mr.dispels) do row.defensives = saved[i] end
  ok(nsF.Assignments:Priority(mr) ~= nil and mrl:find("Kick first if two cast at once:", 1, true), "priority line")
  ok(nsF.Assignments.MobName({ source = "Lightning Bolt (Storm Adept, Imbued Stormcaller)" }) == "Storm Adept"
    and nsF.Assignments.MobName({ source = "Mirror Images (boss; five spawn)" }) == nil
    and nsF.Assignments.MobName({ source = "Seduction (Seductive Sayaad channel on a random player)" }) == "Seductive Sayaad", "mob names from sources")
  nsF.db.settings.chatStyle = "full"

  -- Settings window: sections, gear shortcuts, presets, reset per section
  nsF.UI:Show("settings"); RunTimers()
  local U = nsF.UI
  ok(U.settingsFrames.general:IsShown() and not U.settingsFrames.finder:IsShown(), "settings open on General")
  for _, sec in ipairs(U.SETTINGS_SECTIONS) do
    U:ShowSettingsSection(sec.key)
    ok(U.settingsFrames[sec.key]:IsShown() and U.settingsNav[sec.key].mark:IsShown(), "section " .. sec.key .. " shows")
  end
  U:Show("builder"); RunTimers()
  U:OpenSettings("chat")
  ok(U.currentTab == "settings" or U.pages.settings:IsShown(), "gear opens the settings tab")
  ok(U.settingsFrames.chat:IsShown(), "gear jumps to its section")
  U:ApplySettingsPreset("expert")
  local st = nsF.db.settings
  ok(st.explain == false and U:AllViews() == "everything" and st.chatStyle == "short" and st.applicantView.hidePoor == true, "Expert preset applied")
  ok(U:CurrentSettingsPreset() == "expert", "current preset recognized")
  U:ApplySettingsPreset("learning")
  ok(st.explain == true and U:AllViews() == "essentials" and st.chatStyle == "full" and U:CurrentSettingsPreset() == "learning", "Learning preset applied")
  U:SetAllViews("everything")   -- the rest of this block checks the Everything layouts
  st.chatStyle = "short"
  ok(U:CurrentSettingsPreset() == nil, "a changed setting reads as your own mix")
  U:ResetSettingsSection("chat")
  ok(st.chatStyle == "full", "reset section restores its defaults")
  st.ignoredNeeds = { soothe = true }; st.listingMarker = "stripe"
  U:ResetSettingsSection("checks")
  ok(next(st.ignoredNeeds) == nil and st.listingMarker == "stripe", "reset only touches its own section")
  U:ResetSettingsSection("finder")
  ok(st.listingMarker == "stripe", "finder section reset")
  -- What to check: a group's switch covers all of its needs
  U:ShowSettingsSection("checks")
  local head
  for _, c in ipairs(U.checks) do
    if rawget(c, "tip") == "Turn every need in this group on or off." then head = c; break end
  end
  ok(head ~= nil, "group switches exist")
  head:GetScript("OnClick")(head); RunTimers()
  local off = 0
  for _ in pairs(st.ignoredNeeds) do off = off + 1 end
  ok(off >= 3, "group switch turns all of its needs off (" .. off .. ")")
  head:GetScript("OnClick")(head); RunTimers()
  ok(next(st.ignoredNeeds) == nil, "and back on")
  ok(U.checksGear ~= nil or (U.cp and U.cp.checksGear ~= nil), "gear next to Readiness")

  -- Minimap button uses the logo
  ok(nsF.UI.minimapButton ~= nil and nsF.UI.LOGO:find("LogoMark", 1, true), "minimap button built with the addon logo")

  -- Key level from listing titles
  local P = LFf.ParseLevel
  ok(P("+15 timing") == 15 and P("TSE + 12 chill") == 12 and P("+12-14 KR") == 12, "level from +N")
  ok(P("15 TSE no leavers") == 15 and P("key 9 please") == 9 and P("lvl 11") == 11, "level from other common forms")
  ok(P("+2k rio only") == nil and P("2.8k io, chill") == nil and P("3k io") == nil, "ratings are not mistaken for levels")
  ok(LFf:LevelFromTitle({ name = "+16 weekly" }) == 16 and LFf:LevelFromTitle({ name = "come chill" }) == nil, "title read")
  issecretvalue = function() return true end
  local lv, why = LFf:LevelFromTitle({ name = "+16" })
  ok(lv == nil and why == "protected", "protected titles are not read")
  issecretvalue = nil
  local lvE, whyE = LFf:LevelFromTitle({ name = "|Kq1234|k" })
  ok(lvE == nil and whyE == "encoded", "encoded (|K) titles are recognized, not parsed")
  local lvl, src = LFf:LevelFor({ name = "+14 TSE" })
  ok(lvl == 14 and src == "title", "listing level from title")
  lvl, src = LFf:LevelFor({ name = "chill" })
  ok(lvl == nil and src == "none", "no level guessed when the title doesn't say")
  ok(r41.level == nil and r41.levelSource == "none", "untitled listing evaluated without a key level")
  local aNo = Af:Analyze(members, "MurderRow", nsF.db.settings, { noAffixes = true })
  local aLv = Af:Analyze(members, "MurderRow", nsF.db.settings, { keyLevel = 12 })
  ok(aNo.dungeon.affixLevel == nil and aLv.dungeon.affixLevel == 12, "noAffixes leaves this week's affixes out of the check")
  local aDef = Af:Analyze(members, "MurderRow", nsF.db.settings)
  ok(aDef.dungeon.affixLevel ~= nil, "Builder/Live checks still count affixes")
  RESULTS[41].info.name = "+12 Murder Row"
  LFf:ClearCache()
  local r12 = LFf:ForResult(41)
  ok(r12.level == 12 and r12.levelSource == "title", "listing evaluated at the title's level")
  lines = {}; HOOKS.LFGListUtil_SetSearchEntryTooltip(tip, 41)
  ok(table.concat(lines, "\n"):find("+12 (from the listing title)", 1, true), "tooltip names the level's source")


  -- Bloodlust is assumed whenever a member's spec can bring it (even a pet or talent)
  local gp = LFf.GroupProfile(253)
  local pr8 = gp.caps.bloodlust[1]
  ok(pr8 and not pr8.pet and not pr8.conditional and pr8.assumed, "a Beast Mastery hunter's Primal Rage counts as certain in listing fit")
  ok(UDf:GetSpec(253).caps.bloodlust[1].pet, "the Builder's data is untouched")
  local bm = { { specID = 253, profile = gp, role = "DAMAGER" } }
  local hr = LFf:Evaluate(bm, "MurderRow", { specID = 262, profile = LFf:PlayerProfile(262), isPlayer = true, role = "DAMAGER" }, nsF.db.settings)
  local function inList(l, cap) for _, e in ipairs(l) do if e.cap == cap then return true end end end
  ok(not inList(hr.adds, "bloodlust") and not inList(hr.maybeAdds, "bloodlust") and not inList(hr.maybe, "bloodlust"), "a shaman joining a hunter's group doesn't 'add' or 'maybe' Bloodlust")
  nsF.UI:Hide()
  GetSpecializationInfoByID = oldGSI
  ROSTER.player = savedPlayer
  C_LFGList.GetSearchResultInfo, C_LFGList.GetSearchResultPlayerInfo, C_LFGList.GetSearchResults = nil, nil, nil
  LFGListSearchEntry_Update, LFGListUtil_SetSearchEntryTooltip = nil, nil
end

-- 45. The Blizzard Options entry
do
  EnsembleDB = {}
  local registered = {}
  Settings = {
    RegisterCanvasLayoutCategory = function(panel, name) registered.name = name; return { name = name } end,
    RegisterAddOnCategory = function(cat) registered.cat = cat end,
  }
  local nsM = boot()
  ok(registered.name == "Ensemble" and registered.cat ~= nil and nsM.UI.blizzCategory ~= nil, "entry in Blizzard's Options > AddOns")
  Settings = nil
end

-- 46. /ens report and the error log
do
  local prevCalls, handler = 0, nil
  local prev = function() prevCalls = prevCalls + 1 end
  geterrorhandler = function() return handler or prev end
  seterrorhandler = function(h) handler = h end
  local nextStack = ""
  debugstack = function() return nextStack end
  ROSTER = { player = { guid = "P", name = "Secretname", class = "WARRIOR", spec = 73, role = "TANK" } }
  local nsP = boot()
  local R = nsP.Report
  ok(R and R.captureActive and handler ~= nil, "error capture chained onto the game's handler")
  nextStack = "Interface/AddOns/Ensemble/UI.lua:120: in function 'Refresh'\n[C]: ?"
  handler("Interface/AddOns/Ensemble/UI.lua:120: attempt to index nil")
  nextStack = "Interface/AddOns/OtherAddon/x.lua:5: in function 'Foo'"
  handler("Interface/AddOns/OtherAddon/x.lua:5: not ours")
  nextStack = "Interface/AddOns/Ensemble/UI.lua:120: in function 'Refresh'\n[C]: ?"
  handler("Interface/AddOns/Ensemble/UI.lua:120: attempt to index nil")
  ok(prevCalls == 3, "every error still reaches the previous handler")
  local errs = nsP.db.errors
  ok(#errs == 1 and errs[1].count == 2 and errs[1].version, "only this addon's errors are logged, repeats counted")
  nsP.db.settings.chatStyle = "short"; nsP.db.settings.ignoredNeeds = { soothe = true }
  nsP.db.settings.window.x = 55
  nsP.db.currentComp = { 73, 257, 0, 0, 0 }
  local changed = table.concat(R:ChangedSettings(), " ")
  ok(changed:find("chatStyle=short", 1, true) and changed:find("ignoredNeeds={soothe}", 1, true) and not changed:find("window.x", 1, true),
    "changed settings listed, window position left out: " .. changed)
  BugGrabber = { GetDB = function() return { { message = "Interface/AddOns/Ensemble/Report.lua:9: from bug grabber", counter = 3 },
    { message = "Interface/AddOns/Else/a.lua:1: other" } } end }
  local text = R:Build()
  BugGrabber = nil
  ok(text:find("=== Ensemble report ===", 1, true) and text:find("What happened:", 1, true), "report starts with the questions")
  ok(text:find("Addon ", 1, true) and text:find("Planner slots: Protection Warrior, Holy Priest, empty", 1, true), "version line and Planner slots")
  ok(text:find("attempt to index nil", 1, true) and text:find("[x2", 1, true) and text:find("UI.lua:120", 1, true), "logged error with count and stack line")
  ok(text:find("from bug grabber", 1, true) ~= nil and not text:find("Else/a.lua", 1, true), "only this addon's BugGrabber errors")
  ok(text:find("-- Problems: ", 1, true) and text:find("-- Checks --", 1, true) and text:find("=== end of report ===", 1, true), "the checks are part of the report")
  ok(not text:find("Secretname", 1, true), "no player names in the report")
  ok(text:find("Settings changed from defaults: ", 1, true) and text:find("chatStyle=short", 1, true), "settings in the report")
  SlashCmdList.ENSEMBLE("report")
  ok(nsP.Verify.frame and nsP.Verify.frame:IsShown() and nsP.Verify.frame.report:find("=== Ensemble report ===", 1, true), "/ens report opens the copy window")
  ok(nsP.db.lastReport ~= nil, "last report kept in SavedVariables")
  R:ClearErrors()
  ok(R:Build():find("none recorded", 1, true), "empty log reads 'none recorded'")
  -- A client that refuses the handler change: nothing breaks
  seterrorhandler = function() error("blocked") end
  handler = nil
  local nsQ = boot()
  ok(nsQ.Report.captureActive == false and nsQ.Report:Build():find("capture not active", 1, true), "refused handler: report still works")
  -- Issue #8: with BugGrabber owning the handler, the empty error line says so.
  BugGrabber = { GetDB = function() return { { message = "Interface/AddOns/Else/a.lua:1: other" } } end }
  local bgText = nsQ.Report:Build()
  BugGrabber = nil
  ok(bgText:find("Lua errors from this addon: none recorded (BugGrabber is catching errors; none from this addon)", 1, true)
    and not bgText:find("capture not active", 1, true), "BugGrabber present: the error line says it is catching errors")
  geterrorhandler, seterrorhandler, debugstack = nil, nil, nil
end

-- 47. Boss cards: data, edits, jobs, chat, boss tracking and the window
do
  ROSTER = { player = { guid = "P", name = "Me", class = "SHAMAN", spec = 262, role = "DAMAGER" } }
  local nsB = boot()
  local BC, BD, BW, DDb = nsB.BossCards, nsB.BossData, nsB.BossWindow, nsB.Dungeons
  -- Data
  local total, badReq, longLine, badRole, nameMismatch = 0, {}, {}, 0, {}
  local reqIds = {}
  for _, key in ipairs(DDb.order) do for _, q in ipairs(DDb.list[key].requirements) do reqIds[q.id] = true end end
  local ROLES = { ALL = true, TANK = true, HEAL = true, DPS = true }
  for _, key in ipairs(DDb.order) do
    local cards = BD.list[key] or {}
    total = total + #cards
    for i, b in ipairs(cards) do
      if DDb.list[key].bosses[i] ~= b.name then nameMismatch[#nameMismatch + 1] = b.name end
      for _, id in ipairs(b.reqs) do if not reqIds[id] then badReq[#badReq + 1] = id end end
      for _, l in ipairs(b.lines) do
        if #l.text > 95 then longLine[#longLine + 1] = l.text end
        if not ROLES[l.role] then badRole = badRole + 1 end
      end
    end
  end
  ok(total == 28, "a card for every boss in all 8 dungeons (" .. total .. ")")
  ok(#nameMismatch == 0, "card names match the dungeon boss lists: " .. table.concat(nameMismatch, ", "))
  ok(#badReq == 0, "linked requirements exist: " .. table.concat(badReq, ", "))
  ok(#longLine == 0 and badRole == 0, "lines short enough for chat, roles valid: " .. table.concat(longLine, " / "))
  -- Parse / serialize
  local parsed = BC:Parse("TANK: face away\nHealer: dispel it\nno prefix here\n\n  dps : kick it  ")
  ok(#parsed == 4 and parsed[1].role == "TANK" and parsed[2].role == "HEAL" and parsed[3].role == "ALL" and parsed[4].role == "DPS"
    and parsed[4].text == "kick it", "notes parse with role prefixes; unknown lines count as ALL")
  ok(BC:Serialize(parsed):find("^TANK: face away\nHEAL: dispel it"), "notes serialize back to ROLE: lines")
  -- Edits
  BC:SetEdit("AltarOfFangs", 1, "ALL: my own note\nTANK: my tank note")
  local lines, edited, changed = BC:Lines("AltarOfFangs", 1)
  ok(edited and not changed and #lines == 2 and lines[1].text == "my own note", "an edit replaces the card")
  nsB.db.bossNotes.AltarOfFangs["Rav'i"].base = "ALL: an older default"
  local _, _, changed2 = BC:Lines("AltarOfFangs", 1)
  ok(changed2, "a changed built-in card is noticed")
  BC:Reset("AltarOfFangs", 1)
  ok(not BC:IsEdited("AltarOfFangs", 1), "reset goes back to the built-in card")
  BC:SetEdit("AltarOfFangs", 1, BC:DefaultText("AltarOfFangs", 1))
  ok(not BC:IsEdited("AltarOfFangs", 1), "saving the default unchanged stores nothing")
  -- Order by role
  local ord = BC:Ordered(BD.list.AltarOfFangs[1].lines, "HEAL", false)
  ok(ord[1].role == "HEAL" and ord[#ord].role == "ALL", "your role first, then everyone's")
  local hasTank = false
  for _, l in ipairs(ord) do if l.role == "TANK" then hasTank = true end end
  ok(not hasTank and #BC:Ordered(BD.list.AltarOfFangs[1].lines, "HEAL", true) == #BD.list.AltarOfFangs[1].lines, "other roles only when showing all")
  ok(BC:MyRole() == "DPS", "your role from your spec")
  -- Jobs from the plan (solo Elemental Shaman: the only kicker)
  local plan, r = BC:Plan("AltarOfFangs")
  local jobs = BC:Jobs("AltarOfFangs", 2, plan, r)
  ok(jobs[1] and jobs[1].text:find("Kick Toxic Atrophy", 1, true) and jobs[1].text:find("Wind Shear", 1, true), "your job on this boss: " .. tostring(jobs[1] and jobs[1].text))
  ok(#BC:Jobs("AltarOfFangs", 3, plan, r) == 0, "no job lines where the boss has no linked casts")
  -- Chat
  local cl = BC:ChatLines("AltarOfFangs", 1)
  ok(cl[1]:find("^%[Ensemble%] Rav'i %- ALL: ") and cl[2]:find("^TANK: ") and cl[3]:find("^HEAL: ") and cl[4]:find("^DPS: "), "one chat line per role, ALL first")
  for _, l in ipairs(cl) do ok(#l <= 250 and not l:find("|", 1, true), "boss chat line plain and short (" .. #l .. ")") end
  -- Tracking
  ok(BC:Enter("AltarOfFangs") and BC.state.index == 1, "entering starts at the first boss")
  BC:OnEncounterStart(0, "The Writhing Coil")
  ok(BC.state.index == 2, "pulling a boss turns to its card")
  BC:OnEncounterEnd(0, "The Writhing Coil", 23, 5, 0)
  ok(not BC.state.killed[2], "a wipe doesn't count as a kill")
  BC:OnEncounterEnd(0, "Rav'i", 23, 5, 1)
  ok(BC.state.killed[1] and BC.state.index == 2, "a kill turns to the next boss alive")
  BC:OnEncounterEnd(0, "The Writhing Coil", 23, 5, 1)
  ok(BC.state.index == 3 and nsB.db.bossProgress.killed[2], "progress saved for a /reload")
  BC:Leave(); BC:Enter("AltarOfFangs")
  ok(BC.state.killed[1] and BC.state.killed[2] and BC.state.index == 3, "re-entering restores progress")
  BC:NewRun()
  ok(next(BC.state.killed) == nil and BC.state.index == 1, "a new key starts over")
  ok(BC:IndexForEncounter("RubyLifePools", 0, "Kyrakka") == 3, "partial encounter names match (Kyrakka)")
  -- Window: auto-open, job highlight, font size, roles, fade, post
  BC:Leave()
  local realCur = nsB.CurrentInstanceDungeon
  nsB.CurrentInstanceDungeon = function() return "AltarOfFangs" end
  BC:CheckZone(); RunTimers()
  ok(BW:IsShown(), "window opens on entering a Season dungeon")
  BC:Show(2); RunTimers()
  ok(BW.title:GetText():find("The Writhing Coil", 1, true) and BW.page:GetText():find("2/3", 1, true), "title shows the boss and page")
  ok(BW.items[1] and BW.items[1].job and BW.items[1].tag:find("YOU", 1, true), "your assignment comes first, tagged YOU")
  ok(BW.rows[1].bar:IsShown() and BW.rows[1].edge:IsShown() and not BW.rows[2].bar:IsShown(), "job lines highlighted, notes not")
  local mine = #BW.items
  nsB.db.settings.bossWindow.showAll = true; BW:Refresh()
  ok(#BW.items > mine, "show all roles adds the other roles' notes")
  BW:SetFontSize(99); ok(nsB.db.settings.bossWindow.fontSize == BW.FONT_MAX, "text size capped")
  BW:SetFontSize(1); ok(nsB.db.settings.bossWindow.fontSize == BW.FONT_MIN, "text size floor")
  BW:SetFontSize(14)
  nsB:Fire("BOSS_COMBAT", true); ok(BW.frame:GetAlpha() < 1, "fades in combat")
  nsB:Fire("BOSS_COMBAT", false); ok(BW.frame:GetAlpha() == 1, "back after combat")
  BW:Step(1); ok(BC.state.index == 3, "arrows turn the page")
  ROSTER.party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" }
  BC:Show(3)   -- the arrow stopped at the trash before it, which posts itself (block 103)
  SENT = {}; BW:Post(); RunTimers(); RunTimers(); RunTimers(); RunTimers(); RunTimers()
  ok(#SENT >= 3 and SENT[1].msg:find("^%[Ensemble%] Zul'jan %- ALL:") and SENT[1].channel == "PARTY", "post sends the card to party chat")
  C_ChatInfo = { InChatMessagingLockdown = function() return true end }
  SENT = {}; BW:Post(); RunTimers()
  ok(#SENT == 0 and nsB.Verify.frame and nsB.Verify.frame:IsShown() and nsB.Verify.frame.report:find("Zul'jan", 1, true), "chat blocked: opens the copy window instead")
  C_ChatInfo = nil
  ROSTER.party1 = nil
  BW:Hide(true)
  nsB.db.settings.bossWindow.autoOpen = false
  BC:Leave(); BC:CheckZone(); RunTimers()
  ok(not BW:IsShown(), "auto-open can be turned off")
  nsB.CurrentInstanceDungeon = realCur
  BC:CheckZone()
  -- Slash and editor
  BW:Open("RubyLifePools")
  ok(BW:IsShown() and BW.title:GetText():find("Melidrussa", 1, true), "the boss window opens on a given dungeon's cards")
  nsB.UI:OpenBossEditor("RubyLifePools", 1)
  local ed = nsB.UI.bossEditor
  ok(ed and ed:IsShown() and ed.edit:GetText():find("^ALL: "), "editor opens with the card's text")
  ed.edit:SetText("TANK: my note"); ed.save:Click(); RunTimers()   -- the window redraws next frame (1.5.0, C3)
  ok(BC:IsEdited("RubyLifePools", 1) and BW.title:GetText():find("(edited)", 1, true), "editor saves; the window marks it edited")
  BC:Reset("RubyLifePools", 1)
  -- Dungeon tab
  nsB.UI:Show("dungeons"); nsB.UI:SetPrimerPick("TempleOfSethraliss"); nsB.UI:RefreshPrimer(); RunTimers()
  local pt = {}
  local L = nsB.UI.pp.asks
  for i = 1, L.used do pt[#pt + 1] = L.pool[i]:GetText() end
  local ptxt = table.concat(pt, "\n")
  ok(ptxt:find("ADDERIS AND ASPIX", 1, true) and ptxt:find("> Edit card", 1, true), "boss cards in the Dungeon walkthrough")
  local t1 = ptxt:find("TRASH BEFORE ADDERIS AND ASPIX", 1, true)
  local b1 = ptxt:find("1. ADDERIS AND ASPIX", 1, true)
  local t2 = ptxt:find("TRASH BEFORE MEREKTHA", 1, true)
  local b4 = ptxt:find("4. AVATAR OF SETHRALISS", 1, true)
  ok(t1 and b1 and t2 and b4 and t1 < b1 and b1 < t2 and t2 < b4, "trash, then its boss, in dungeon order")
  nsB.UI:Hide(); BW:Hide()
end

-- 48. Slash command and share-string prefix
do
  EnsembleDB = nil
  local nsR = boot()
  ok(SLASH_ENSEMBLE1 == "/ens" and SLASH_ENSEMBLE2 == nil, "/ens only")
  ok(nsR.Share.Encode("New", { 73, 257, 0, 0, 0 }, "KingsRest"):find("^ENS1:"), "share strings are ENS1")
  ok(nsR.Share.Decode("XX1:a:NONE:0,0,0,0,0:1") == nil, "other prefixes rejected")
end

-- 49. Ability links on boss cards (encounter journal)
do
  -- Like the client (issue #10): EJ_GetInstanceForMap takes a UI map ID, so an instance map ID
  -- gives 0; GetInstanceForGameMap takes the instance map ID (2993 -> 1322, in game).
  EJ_GetInstanceForMap = function(map) return 0 end
  EJ_GetEncounterInfoByIndex = function(n, jid)
    if jid ~= 1322 then return nil end
    local bosses = { { "Rav'i", 10 }, { "The Writhing Coil", 20 }, { "Zul'jan", 30 } }
    local b = bosses[n]; if not b then return nil end
    return b[1], "", 9000 + n, b[2]
  end
  local SECTIONS = {
    [10] = { title = "Hydrastrike", spellID = 1111, firstChildSectionID = 11 },
    [11] = { title = "Triple Shot", spellID = 2222, siblingSectionID = 12 },
    [12] = { title = "Overview", spellID = 0 },
    [20] = { title = "Death Rattle", spellID = 3333 },
    [30] = { title = "Boneslicer", spellID = 4444 },
  }
  C_EncounterJournal = { GetSectionInfo = function(id) return SECTIONS[id] end,
    GetInstanceForGameMap = function(map) return map == 2993 and 1322 or 0 end }
  EnsembleDB = nil
  local nsL2 = boot()
  local BC2 = nsL2.BossCards
  local js = BC2:JournalSpells("AltarOfFangs")
  ok(js.Hydrastrike and js.Hydrastrike.id == 1111 and js["Death Rattle"] and not js.Overview, "boss abilities read from the journal (sections without a spell skipped)")
  local line = BC2:Decorate("AltarOfFangs", "Defensive for Hydrastrike.")
  ok(line:find("|Haddon:Ensemble:e:1111:boss:Hydrastrike|h", 1, true), "journal abilities become links: " .. line)
  local both = BC2:Decorate("AltarOfFangs", "Kick all three Toxic Atrophy casts in a row.")
  ok(both:find(":interrupt:Toxic Atrophy|h", 1, true), "dungeon-data abilities keep their own type")
  ok(not BC2:Decorate("AltarOfFangs", "Dispel it (Hydrastrike)."):find("|H", 1, true), "text in brackets is never linked")
  local bw = nsL2.BossWindow
  nsL2.db.settings.bossWindow.showAll = true
  bw.view = { dk = "AltarOfFangs", index = 1 }; bw:Show()
  local any = false
  for _, it in ipairs(bw.items) do if it.text:find("|Haddon:Ensemble:e:1111:boss:", 1, true) then any = true end end
  ok(any and bw.content.cmLinks, "boss window shows ability links and handles their tooltips")
  ok(table.concat(nsL2.BossCards:ChatLines("AltarOfFangs", 1), "\n"):find("|H", 1, true) == nil, "chat posts stay plain text")
  -- /ens verify season: dungeon pool, journal bosses with ability IDs, affixes
  local stubInstance = DUNGEON_MAPS[588][3]
  DUNGEON_MAPS[588][3] = 2993            -- the live client's instance map for Altar of Fangs
  local season = nsL2.Verify:BuildSeason()
  DUNGEON_MAPS[588][3] = stubInstance
  ok(season:find("588 | Altar of Fangs | instance 2993", 1, true) and season:find("addon: AltarOfFangs", 1, true), "season dump lists dungeons with IDs")
  ok(season:find("boss 1: Rav'i", 1, true) and season:find("Hydrastrike=1111", 1, true), "season dump lists journal bosses and ability IDs")
  ok(season:find("== This week's affixes ==", 1, true), "season dump has the affix section")
  SlashCmdList.ENSEMBLE("report season")
  ok(nsL2.db.lastSeason and nsL2.db.lastSeason:find("season data", 1, true), "/ens report season opens the copy window")
  -- Issue #10: which call finds the journal, and the in-dungeon fallback.
  local jid, how = BC2:JournalInstance("AltarOfFangs")
  ok(jid == 1322 and how == "C_EncounterJournal.GetInstanceForGameMap", "journal found from the instance map, anywhere")
  ok(BC2:JournalInstance("MurderRow") == nil, "no journal for a dungeon the client doesn't map (outside it)")
  C_EncounterJournal.GetInstanceForGameMap = nil
  C_Map = { GetBestMapForUnit = function(u) return u == "player" and 2433 or nil end }
  EJ_GetInstanceForMap = function(map) return map == 2433 and 1304 or 0 end
  ok(BC2:JournalInstance("MurderRow") == nil, "fallback not used outside the dungeon")
  local realCur = nsL2.CurrentInstanceDungeon
  nsL2.CurrentInstanceDungeon = function() return "MurderRow" end
  local j2, how2 = BC2:JournalInstance("MurderRow")
  ok(j2 == 1304 and how2 == "EJ_GetInstanceForMap(C_Map.GetBestMapForUnit)", "inside the dungeon: UI map fallback")
  ok(BC2:JournalInstance("AltarOfFangs") == nil, "the fallback only answers for the dungeon you are in")
  C_Map.GetBestMapForUnit = function() error("client error") end
  ok(BC2:JournalInstance("MurderRow") == nil, "a failing map call is contained")
  nsL2.CurrentInstanceDungeon = realCur
  -- /ens verify lists each dungeon's journal ID and the call that found it.
  C_EncounterJournal.GetInstanceForGameMap = function(map)
    local J = { [2993] = 1322, [2521] = 1302, [1877] = 1300, [1762] = 1301, [2859] = 1309, [2923] = 1313, [2825] = 1311, [2813] = 1304 }
    return J[map] or 0
  end
  local vtx = nsL2.Verify:Build()
  ok(vtx:find("[OK] journal found for 8 of 8 dungeons", 1, true) and vtx:find("Murder Row 2813 -> 1304 (C_EncounterJournal.GetInstanceForGameMap)", 1, true),
    "verify: every dungeon's journal ID and the call that found it")
  C_EncounterJournal.GetInstanceForGameMap = nil
  vtx = nsL2.Verify:Build()
  ok(vtx:find("GetInstanceForGameMap missing", 1, true) and vtx:find("journal found for 0 of 8 dungeons", 1, true), "verify: missing call is a WARN")
  EJ_GetInstanceForMap, EJ_GetEncounterInfoByIndex, C_EncounterJournal, C_Map = nil, nil, nil, nil
end

-- 50. Full review (October 2026): resource and data fixes
do
  EnsembleDB = nil
  local nsF = boot()
  -- Journal not ready: not cached as empty, so links appear once it loads.
  local BCF = nsF.BossCards
  ok(next(BCF:JournalSpells("AltarOfFangs")) == nil, "no journal: no ability links yet")
  EJ_GetEncounterInfoByIndex = function(n, jid) if jid == 1322 and n == 1 then return "Rav'i", "", 9001, 10 end end
  C_EncounterJournal = { GetSectionInfo = function(id) if id == 10 then return { title = "Hydrastrike", spellID = 1111 } end end,
    GetInstanceForGameMap = function(map) return map == 2993 and 1322 or 0 end }
  ok(BCF:JournalSpells("AltarOfFangs").Hydrastrike ~= nil, "journal read once it is available")
  EJ_GetInstanceForMap, EJ_GetEncounterInfoByIndex, C_EncounterJournal = nil, nil, nil
  -- Boss-card plan reused while nothing changes; settings clear it.
  local mem = { { specID = 73, isPlayer = true }, { specID = 256 }, { specID = 63 } }
  local p1 = BCF:Plan("AltarOfFangs", mem)
  ok(p1 and BCF:Plan("AltarOfFangs", mem) == p1, "boss-card plan cached")
  nsF:Fire("SETTINGS_CHANGED")
  ok(BCF:Plan("AltarOfFangs", mem) ~= p1, "settings change rebuilds the plan")
  -- Roster events that change nothing don't redraw the windows.
  local fired = 0
  nsF:On("LIVE_ROSTER_CHANGED", function() fired = fired + 1 end)
  local T = nsF.Tracker
  T:Acquire("test"); RunTimers()
  local afterAcquire = fired
  T:Rescan(); T:Rescan()
  ok(afterAcquire >= 1 and fired == afterAcquire, "unchanged roster: no extra LIVE_ROSTER_CHANGED")
  T:Release("test")
  -- Listing fit: your own profile is built once, not on every row redraw.
  local me1 = nsF.ListingFit:PlayerMember()
  ok(me1 and nsF.ListingFit:PlayerMember() == me1, "listing fit reuses your profile")
  nsF.ListingFit:ClearCache()
  ok(nsF.ListingFit:PlayerMember() ~= me1, "spec/talent change rebuilds it")
  -- Link decoration is cached and still correct.
  local L = nsF.Links
  local d1 = L:Decorate("Kick Hex Volley and Hex.", "interrupt", "KingsRest")
  ok(d1:find(":interrupt:Hex Volley|h", 1, true) and d1:find(":interrupt:Hex|h", 1, true), "longest name first, both linked")
  ok(L:Decorate("Kick Hex Volley and Hex.", "interrupt", "KingsRest") == d1, "decorated text reused")
  -- Hotfix data: Regurgitate is a Disease; freedom-only abilities aren't called Magic.
  local reg
  for _, q in ipairs(nsF.Dungeons.list.AltarOfFangs.requirements) do if q.id == "AOF_REGURGITATE" then reg = q end end
  ok(reg and reg.need == "dispel_disease", "Regurgitate needs a Disease dispel")
  ok(L.NEED_TYPE.freedom == "snare" and L.TYPES.snare.enemy:find("freedom", 1, true), "freedom needs read as roots/snares")
  local kr
  for _, q in ipairs(nsF.Dungeons.list.KingsRest.requirements) do if q.id == "KR_SHADOW_BOLT" then kr = q end end
  ok(kr and kr.source:find("^Shadow Bolt") and kr.confidence == "verified" and kr.need == "dispel_magic"
    and nsF.Dungeons.SPELL_IDS["Shadow Bolt"] == 1258431, "Risen Hexer's Shadow Bolt: Magic slow, confirmed, with its spell ID")
  -- Dev-build leftovers are gone.
  ok(nsF.Analysis.Suggest == nil and nsF.db.settings.window.scale == nil, "swap suggestions and window scale removed")
end

-- 51. Experience weighting, "what we need", host coaching, data date, tour
do
  EnsembleDB = nil
  C_LFGList.GetApplicantDungeonScoreForListing = function(id, m, activityID)
    local x = APPLICANTS[id] and APPLICANTS[id][m]
    if not (x and x.best) then return nil end
    return { mapScore = 300, mapName = "Altar of Fangs", bestRunLevel = x.best[1], finishedSuccess = x.best[2] }
  end
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
    party2 = { guid = "M", name = "Mia", class = "MAGE", role = "DAMAGER" },
  }
  INSPECT_CACHE = { H = 256, M = 63 }
  LISTING = "Altar of Fangs (Mythic Keystone)"
  APPLICANTS = {
    [1] = { { name = "Vet", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3000, best = { 16, true } } },
    [2] = { { name = "Newb", class = "ROGUE", role = "DAMAGER", spec = 259, score = 900, best = { 0, false } } },
    [3] = { { name = "NoData", class = "ROGUE", role = "DAMAGER", spec = 259, score = 2000 } },
    [4] = { { name = "Cleanser", class = "PALADIN", role = "DAMAGER", spec = 70, score = 2500, best = { 15, true } } },
  }
  local nsE = boot()
  local Fit, UIE = nsE.ApplicantFit, nsE.UI
  -- Experience points against the key level
  ok(Fit:Experience({ { bestHere = { level = 15, timed = true } } }, 15).points == 100, "timed at the key level: full experience")
  ok(Fit:Experience({ { bestHere = { level = 13, timed = true } } }, 15).points == 80, "timed two below: close")
  ok(Fit:Experience({ { bestHere = { level = 0 } } }, 15).verdict == "new", "no run here: new")
  ok(Fit:Experience({ { name = "x" } }, 15) == nil and Fit:Experience({ { bestHere = { level = 9, timed = true } } }, nil) == nil,
    "no data or no key level: not judged")
  ok(Fit:ExperienceWeight(4) == 0.10 and Fit:ExperienceWeight(8) == 0.20 and Fit:ExperienceWeight(12) == 0.30, "weight grows with the key level")
  -- High key: the proven player rates above the newer one with the same spec
  nsE.state.keyLevelOverride = 15
  UIE:Show("applicants"); RunTimers()
  local _, evals = Fit:ForLiveGroup()
  local by = {}
  for _, ev in ipairs(evals) do by[ev.members[1].name] = ev end
  ok(by.Vet and by.Newb and by.Vet.fitScore == by.Newb.fitScore, "same spec: same utility fit")
  local rank = {}
  for i, ev in ipairs(evals) do rank[ev.members[1].name] = i end
  ok(by.Vet.score > by.Newb.score and rank.Vet < rank.Newb, "+15: the proven player ranks above the newer one")
  ok(by.NoData.experience == nil and by.NoData.score == by.NoData.fitScore, "no per-dungeon data: utility fit alone, no penalty")
  ok(by.Vet.members[1].bestHere.level == 16, "best run read from the Group Finder")
  local gap15 = by.Vet.score - by.Newb.score
  -- Low key: experience counts less, and a newer player who fits well gets the coaching line
  nsE.state.keyLevelOverride = 4
  nsE.ApplicantFit.cache_reset = true
  local _, low = Fit:ForLiveGroup()
  local lb = {}
  for _, ev in ipairs(low) do lb[ev.members[1].name] = ev end
  ok(lb.Vet.score - lb.Newb.score < gap15, "+4: experience matters less than at +15")
  ok(lb.Newb.fitScore < 60 or (lb.Newb.coaching and lb.Newb.coaching:find("good key to give them the run", 1, true)),
    "low key: coaching for a newer player who fits well")
  -- Detail panel shows the split
  UIE.ap.selected = by.Vet.applicantID; UIE:Refresh()
  local detail = ""
  for i = 1, UIE.ap.detail.used do detail = detail .. UIE.ap.detail.pool[i]._text .. "\n" end
  ok(detail:find("Utility %d+, experience %d+") ~= nil, "applicant detail shows utility and experience")
  ok(UIE.ap.cards[1].sub:GetText():find("best here", 1, true) ~= nil, "card shows the best run here")
  -- "What we need" for the listing
  local text = UIE:NeedsListingText(select(1, UIE:LiveAnalysis()), nsE.Tracker:GetComp())
  ok(text:find("^LF 2 DPS") and #text <= UIE.NEEDS_TEXT_MAX + 20, "listing text: open roles first, short: " .. text)
  UIE:CopyNeedsText()
  ok(nsE.Verify.frame and nsE.Verify.frame.report == text, "listing text opens in the copy window")
  UIE:BuildFinderPanel()
  ok(UIE.ap.needs ~= nil and UIE.fp ~= nil and UIE.fp.needs ~= nil, "What we need buttons on Applicants and the Group Finder panel")
  -- Only-gap headline
  ok(by.Cleanser.onlyGap and by.Cleanser.headline:find("^Leaves nothing missing: covers ") ~= nil,
    "an applicant who closes the last gap says so: " .. tostring(by.Cleanser.headline))
  -- Data date
  UIE:Show("dungeons"); RunTimers()
  ok(UIE.pp.asks.pool[1]._text:find("checked against Blizzard's hotfixes through", 1, true), "Dungeon tab shows how current the data is")
  ok(nsE.Report:Build():find(nsE.Dungeons.DATA_CHECKED, 1, true), "bug report states the data date")
  nsE.state.keyLevelOverride = nil
  -- Tour: starts on the first plain open, steps through, remembered
  UIE:Hide()
  nsE.db.tourSeen = nil
  UIE:Show(); RunTimers()
  local Tour = nsE.Tour
  ok(Tour:IsActive() and Tour.step == 1 and Tour.frame:IsShown() and nsE.db.tourSeen, "tour starts the first time the window opens")
  for _ = 1, #Tour.STEPS - 1 do Tour.frame.next._scripts.OnClick(Tour.frame.next) end
  ok(Tour.step == #Tour.STEPS and Tour.frame.next.text:GetText() == "Done", "tour reaches its last step")
  Tour.frame.next._scripts.OnClick(Tour.frame.next)
  ok(not Tour:IsActive() and not Tour.frame:IsShown(), "Done ends the tour")
  UIE:Hide(); UIE:Show(); RunTimers()
  ok(not Tour:IsActive(), "tour shows only once")
  Tour:Start()
  ok(Tour:IsActive() and Tour.step == 1, "the tour replays")
  Tour.frame.skip._scripts.OnClick(Tour.frame.skip)
  ok(not Tour:IsActive(), "Skip ends it")
  C_LFGList.GetApplicantDungeonScoreForListing = nil
  LISTING = nil
end

-- 52. Mythic Dungeon Tools route tracking removed (1.3.0, issue #11): nothing reads MDT, even
-- when it's loaded; saved route-pull Bloodlust entries are dropped on load.
do
  local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local t = f:read("*a"); f:close(); return t end
  local toc = slurp(ADDON_DIR .. "/Ensemble.toc") or ""
  ok(not toc:find("Route.lua", 1, true) and not toc:find("MythicDungeonTools", 1, true), "TOC: no Route.lua, no MDT dependency")
  ok(slurp(ADDON_DIR .. "/Route.lua") == nil, "Route.lua is gone")
  for _, f in ipairs(FILES) do
    local src = slurp(ADDON_DIR .. "/" .. f) or ""
    ok(not src:find("rawget(_G, \"MDT\")", 1, true) and not src:find("MythicDungeonToolsAPI", 1, true) and not src:find("ns.Route", 1, true),
      "no code reads Mythic Dungeon Tools: " .. f)
  end
  -- Saved data from 1.2.1: route-pull Bloodlust entries and the old setting.
  EnsembleDB = { settings = { routePlan = false }, lust = {
    KingsRest = { { at = "p3", note = "big pack" }, { at = "b4", note = "on pull" } },   -- mixed: keep the boss one
    AltarOfFangs = { { at = "p7" }, { at = "p12" } },                                   -- only pulls: back to the default
    MurderRow = {},                                                                      -- emptied on purpose: stays empty
  } }
  -- An MDT that's loaded (old global and the new API) changes nothing.
  MDT = { GetDB = function() error("must not be read") end }
  MythicDungeonToolsAPI = { GetDB = function() error("must not be read") end }
  local nsR = boot()
  ok(nsR.Route == nil, "no route module")
  ok(nsR.db.settings.routePlan == nil and nsR.DEFAULTS.settings.routePlan == nil, "the route setting is gone (saved value dropped)")
  local kr = nsR.db.lust.KingsRest
  ok(#kr == 1 and kr[1].at == "b4" and kr[1].note == "on pull", "route-pull lust dropped, the boss one kept")
  ok(nsR.db.lust.AltarOfFangs == nil and not select(2, nsR.Walkthrough:Lust("AltarOfFangs")) and #nsR.Walkthrough:Lust("AltarOfFangs") == 2,
    "a plan of only route pulls falls back to the dungeon default")
  ok(type(nsR.db.lust.MurderRow) == "table" and #nsR.db.lust.MurderRow == 0 and select(2, nsR.Walkthrough:Lust("MurderRow")),
    "a plan emptied on purpose stays empty")
  -- Walkthrough, Plan tab, boss window and Settings: guide order, no route anywhere.
  ok(nsR.Walkthrough:Build("KingsRest").order == "guide", "walkthrough in the guides' order")
  local spots = nsR.Walkthrough:Spots("KingsRest")
  local onlyTB = #spots == 8
  for _, sp in ipairs(spots) do if not sp.at:match("^[tb]%d$") then onlyTB = false end end
  ok(onlyTB, "Bloodlust spots: the trash before each boss and the boss, nothing else")
  nsR.db.currentComp = { 73, 256, 63, 71, 260 }
  nsR:SetManualDungeon("KingsRest")
  local UIR = nsR.UI
  UIR:Show("plan"); RunTimers()
  local t = {} for i = 1, UIR.pl.mine.used do t[#t + 1] = UIR.pl.mine.pool[i]:GetText() end
  ok(not table.concat(t, "\n"):upper():find("ROUTE", 1, true), "Plan tab: no route section")
  nsR.BossCards.state = { dk = "KingsRest", index = 1, killed = {} }
  local kinds = {}
  for _, r in ipairs(nsR.BossWindow:Rows("KingsRest", 1, "TANK", true, true)) do kinds[r.kind] = true end
  ok(not (kinds.pull or kinds.pullmine or kinds.pulljob or kinds.next), "boss window: no PULL or NEXT rows")
  nsR.BossCards.state = { killed = {} }
  UIR:Show("settings"); UIR:ShowSettingsSection("bosses"); RunTimers()
  local mdtText = false
  for _, fr in ipairs(ALLFRAMES) do
    local tx = rawget(fr, "_text")
    if type(tx) == "string" and tx:find("Mythic Dungeon Tools", 1, true) then mdtText = true end
  end
  ok(not mdtText, "no window text mentions Mythic Dungeon Tools")
  local vt = nsR.Verify:Build()
  ok(not vt:find("Mythic Dungeon Tools", 1, true) and not vt:find("== Route", 1, true) and not vt:find("enemy forces", 1, true),
    "verify: no Route section")
  -- 21 since 1.5.0: SCENARIO_CRITERIA_UPDATE is back, for History's boss splits (not the route).
  ok(vt:find("all 24 game events the addon uses accepted", 1, true), "verify: 24 events (boss splits, listing updates and leaving a key since 1.7.2; the route is still gone)")
  -- Dungeon names with or without the apostrophe still find Kings' Rest (the aliases were MDT's).
  ok(nsR.Dungeons:FindKey("King's Rest") == "KingsRest" and nsR.Dungeons:FindKey("Kings Rest") == "KingsRest"
    and nsR.Dungeons:FindKey("Kings' Rest (Mythic Keystone)") == "KingsRest", "Kings' Rest found by any spelling")
  UIR:Hide()
  MDT, MythicDungeonToolsAPI = nil, nil
end

-- 53. Dungeon walkthrough, role filter and the Bloodlust plan
do
  EnsembleDB = { lust = { KingsRest = { { at = "zz" }, "bad", { at = "b1", note = 5 } }, Junk = 7 } }
  local nsW = boot()
  ok(#nsW.db.lust.KingsRest == 1 and nsW.db.lust.KingsRest[1].note == nil and nsW.db.lust.Junk == nil, "damaged lust data cleaned on load")
  nsW.db.lust = {}
  local WT, DDw = nsW.Walkthrough, nsW.Dungeons
  -- Guide order: every requirement shows somewhere, in trash/boss order
  for _, dk in ipairs(DDw.order) do
    local w = WT:Build(dk)
    local seen = {}
    for _, st in ipairs(w.steps) do for _, q in ipairs(st.reqs) do seen[q.id] = true end end
    local missing = {}
    for _, q in ipairs(DDw.list[dk].requirements) do if not q.invalid and not seen[q.id] then missing[#missing + 1] = q.id end end
    ok(w.order == "guide" and #missing == 0, "walkthrough keeps every requirement: " .. dk .. " " .. table.concat(missing, ","))
    for id in pairs(DDw.AREAS[dk] or {}) do
      local found = false
      for _, q in ipairs(DDw.list[dk].requirements) do if q.id == id then found = true end end
      ok(found, "area tag names a real requirement: " .. id)
    end
  end
  local w = WT:Build("KingsRest")
  ok(w.steps[1].kind == "trash" and w.steps[1].boss == 1 and w.steps[2].kind == "boss" and w.steps[2].boss == 1
    and w.steps[#w.steps].kind == "boss" and w.steps[#w.steps].boss == 4, "guide order: trash, boss, ... last boss")
  local ids = {} for _, q in ipairs(w.steps[1].reqs) do ids[q.id] = true end
  ok(ids.KR_HEX_VOLLEY and not ids.KR_HEX, "Hex Volley before the first boss, Hex later")
  -- Bloodlust plan
  local uses, custom = WT:Lust("KingsRest")
  ok(#uses == 2 and not custom and uses[1].at == "b2", "default lust plan")
  ok(WT:LustChat("KingsRest"):find("^Lust: Mchimba the Embalmer") , "lust chat line: " .. WT:LustChat("KingsRest"))
  WT:SetLustAt("KingsRest", 3, "t1")
  uses, custom = WT:Lust("KingsRest")
  ok(custom and #uses == 3 and uses[1].at == "t1", "added lust sorted into dungeon order")
  WT:SetLustAt("KingsRest", 2, "b3")
  ok(WT:Lust("KingsRest")[2].at == "b3" and WT:Lust("KingsRest")[2].note == nil, "moving a lust drops the old note")
  local UIw = nsW.UI
  UIw:Build()
  local items = UIw:OpenLustMenu(nil, "KingsRest", 1)
  local noteItem
  for _, it in ipairs(items) do if it.text == "Add a note..." then noteItem = it end end
  ok(#items >= 10 and noteItem, "lust menu: every spot, note, remove")
  noteItem.onClick()
  ok(UIw.share:IsShown() and UIw.share.import.text:GetText() == "Save", "note prompt")
  UIw.share.box:SetText("first big pack|x"); UIw.share.import:Click()
  ok(WT:Lust("KingsRest")[1].note == "first big packx" and not UIw.share:IsShown(), "note saved (no escape codes)")
  WT:RemoveLust("KingsRest", 3)
  ok(#WT:Lust("KingsRest") == 2, "lust removed")
  -- Dungeon tab: lust markers, role filter
  UIw:Show("dungeons"); UIw:SetPrimerPick("KingsRest"); UIw:Refresh(); RunTimers()
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  local tx = dump(UIw.pp.walk)
  ok(tx:find("BLOODLUST|r  first big packx", 1, true) and tx:find("BLOODLUST", 1, true) < tx:find("1. THE GOLDEN SERPENT", 1, true), "lust marker in the walkthrough")
  local magic
  for _, q in ipairs(DDw.list.KingsRest.requirements) do if q.need == "dispel_magic" then magic = q end end
  ok(magic and UIw:WalkRoleWants("HEAL", magic) and not UIw:WalkRoleWants("TANK", magic) and UIw:WalkRoleWants("TANK", { need = "interrupt" }), "role relevance")
  nsW.db.settings.walkRole = "TANK"; UIw:Refresh(); RunTimers()
  local tt = dump(UIw.pp.walk)
  ok(#tt < #tx and not tt:find("|cff61cc78HEAL|r", 1, true) and tt:find("Hex Volley", 1, true), "tank filter: no healer lines, kicks stay")
  nsW.db.settings.walkRole = "ALL"
  -- Reset, and the plan post carries the lust line
  WT:ResetLust("KingsRest")
  ok(not select(2, WT:Lust("KingsRest")), "reset to the default")
  nsW.db.currentComp = { 73, 256, 63, 71, 260 }
  nsW.db.settings.compMode = "planner"
  nsW:SetManualDungeon("KingsRest"); UIw:Show("plan"); RunTimers()
  local lines = UIw:PlanChatLines(UIw.cp.lastPlan, "KingsRest")
  ok(lines[1]:find("assignments", 1, true) and lines[2]:find("^Lust: "), "plan post: lust second")
  ok(dump(UIw.pl.mine):find("BLOODLUST", 1, true), "Plan tab shows the lust plan")
  -- Boss window: lust on the boss
  WT:SetLustAt("KingsRest", 1, "b1")
  local rows = nsW.BossWindow:Rows("KingsRest", 1, "TANK", false, false)
  local lustRow
  for _, r in ipairs(rows) do if r.kind == "lust" then lustRow = r end end
  ok(lustRow and lustRow.text:find("Bloodlust", 1, true), "boss window: lust row on its boss")
  UIw:Hide()
end

-- 54. Assignments chosen by hand
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  local nsO = boot()
  local AS = nsO.Assignments
  -- slot: the planner's members, whose edits go by slot (1.7.2; the Plan tab below shows them).
  local members = { { specID = 73, isPlayer = true, slot = 1 }, { specID = 256, slot = 2 }, { specID = 63, slot = 3 },
    { specID = 71, slot = 4 }, { specID = 260, slot = 5 } }
  local r = nsO.Analysis:Analyze(members, "KingsRest", nsO.db.settings)
  local plan = AS:Build(r)
  local row = plan.byReq.KR_HEX_VOLLEY
  local choices, kind = AS:Choices(r, row.req)
  ok(kind == "kick" and #choices >= 3, "kick choices for Hex Volley")
  local pick = choices[#choices].index   -- the slowest kicker
  AS:SetOverride(r, "KR_HEX_VOLLEY", "kick", { pick })
  local plan2 = AS:Build(r)
  local row2 = plan2.byReq.KR_HEX_VOLLEY
  ok(row2.manual and #row2.kickers == 1 and row2.kickers[1].index == pick and row2.backup, "your kicker stands, a backup is still picked")
  ok(AS:OverrideCount() == 1 and AS.overrideVersion > 0, "override counted")
  -- A different player in that slot: the override stops applying
  local members2 = { { specID = 73, isPlayer = true }, { specID = 256 }, { specID = 63 }, { specID = 71 }, { specID = 260 } }
  members2[pick] = { specID = 577 }
  local r2 = nsO.Analysis:Analyze(members2, "KingsRest", nsO.db.settings)
  ok(not AS:Build(r2).byReq.KR_HEX_VOLLEY.manual, "override ignored once that player changes")
  -- Dispel primary
  local drow
  for _, d in ipairs(plan.dispels) do if d.primary then drow = d; break end end
  local dch, dkind = AS:Choices(r, drow.req)
  if #dch > 1 then
    local other
    for _, c in ipairs(dch) do if c.index ~= drow.primary.index then other = c.index end end
    AS:SetOverride(r, drow.req.id, "dispel", { other })
    local d2 = AS:Build(r).byReq[drow.req.id]
    ok(dkind == "dispel" and d2.manual and d2.primary.index == other, "your dispeller stands")
  else
    ok(dkind == "dispel", "dispel choices")
  end
  -- UI: lines are clickable on the Plan tab; the menu edits; reset
  nsO.db.currentComp = { 73, 256, 63, 71, 260 }
  nsO.db.settings.compMode = "planner"
  nsO:SetManualDungeon("KingsRest")
  local UIo = nsO.UI
  UIo:Show("plan"); RunTimers()
  local L = UIo.pl.list
  local t = {} for i = 1, L.used do t[#t + 1] = L.pool[i]:GetText() end
  ok(table.concat(t, "\n"):find("(set by you)", 1, true) and table.concat(t, "\n"):find("Reset all assignments", 1, true), "edited lines marked, reset offered")
  local items = UIo:OpenAssignMenu(nil, UIo.cp.lastPlan.byReq.KR_HEX_VOLLEY)
  ok(items and items[1].header and items[#items].text == "Back to automatic", "assignment menu")
  local add
  for _, it in ipairs(items) do if it.text and not it.selected and not it.header and it.text ~= "Back to automatic" then add = it; break end end
  add.onClick(); RunTimers()
  ok(#UIo.cp.lastPlan.byReq.KR_HEX_VOLLEY.kickers == 2, "adding a second kicker to the rotation")
  -- the boss-card plan follows the edit
  nsO.BossCards:ClearPlanCache()
  AS:ClearOverrides(); RunTimers()
  ok(AS:OverrideCount() == 0 and not UIo.cp.lastPlan.byReq.KR_HEX_VOLLEY.manual, "reset to automatic")
  UIo:Hide()
end

-- 55. Applicants on the Composition tab while hosting
do
  EnsembleDB = nil
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
    party2 = { guid = "M", name = "Mia", class = "MAGE", role = "DAMAGER" },
  }
  INSPECT_CACHE = { H = 256, M = 63 }
  LISTING = "Altar of Fangs (Mythic Keystone)"
  APPLICANTS = {
    [1] = { { name = "Shamy", class = "SHAMAN", role = "DAMAGER", spec = 263 } },
    [2] = { { name = "Stabby", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3100 } },
    [3] = { { name = "Kitty", class = "DRUID", role = "DAMAGER", spec = 103 } },
    [4] = { { name = "Smash", class = "WARRIOR", role = "DAMAGER", spec = 71 } },
    [5] = { { name = "Arc", class = "MAGE", role = "DAMAGER", spec = 62 } },
    [6] = { { name = "Hunt", class = "HUNTER", role = "DAMAGER", spec = 253 } },
  }
  local nsP = boot()
  local UIp = nsP.UI
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  UIp:Show("applicants"); RunTimers()
  UIp:Show("composition"); RunTimers()
  local cp = UIp.cp
  ok(UIp:CompMode() == "live" and cp.appPanel:IsShown() and not cp.sideList.sf:IsShown(), "hosting: applicant panel instead of the left list")
  local shown = 0
  for _, row in ipairs(cp.appPanel.rows) do if row:IsShown() then shown = shown + 1 end end
  ok(shown >= 3 and shown <= 6 and cp.appPanel.rows[1].inv.text:GetText() == "Invite", "best-fit rows with Invite (" .. shown .. ")")
  ok(cp.appPanel.more:GetText():find("more on the Applicants tab", 1, true) or shown == 6, "the rest point to the Applicants tab")
  -- Preview
  local first = cp.appPanel.rows[1]
  first:Click(); RunTimers()
  ok(cp.preview ~= nil, "click previews")
  local previewed = false
  for s = 1, 5 do if cp.slotRows[s].sub:GetText():find("Preview:", 1, true) then previewed = true end end
  ok(previewed, "previewed applicant sits in an open slot")
  do -- the hint under the rows is bounded on both sides, so it wraps instead of running into Needs
    local more, right = cp.appPanel.more, false
    for _, p in ipairs(rawget(more, "_points") or {}) do if p[1] == "RIGHT" and p[2] == cp.appPanel then right = true end end
    ok(right and more:GetText() ~= nil, "applicant hint wraps inside the column")
  end
  local rt = dump(cp.ready)
  ok(rt:find("Preview:", 1, true) and rt:find("click to clear", 1, true), "Needs says it's a preview")
  do -- only rows whose status changes carry "was X" / "new"; unchanged rows carry nothing
    local pev, pctx = UIp:PreviewApplicant()
    local before = nsP.Analysis:Readiness(pctx.base, nsP.db.settings).rows
    local after = nsP.Analysis:Readiness(pev.after, nsP.db.settings).rows
    local changed, nBefore = 0, 0
    for _ in pairs(before) do nBefore = nBefore + 1 end
    for cap, row in pairs(after) do if not before[cap] or before[cap].status ~= row.status then changed = changed + 1 end end
    local wasN, newN, unchangedMarked = 0, 0, 0
    for i = 1, cp.ready.used do
      local t = cp.ready.pool[i]:GetText() or ""
      local w = t:match("  was (%u+)|r")
      if w then wasN = wasN + 1 end
      if t:find("  new|r", 1, true) then newN = newN + 1 end
      for cap, row in pairs(after) do
        if before[cap] and before[cap].status == row.status and t:find(row.label .. "|r", 1, true) and (w or t:find("  new|r", 1, true)) then
          unchangedMarked = unchangedMarked + 1
        end
      end
    end
    local cnt = 0 for _ in pairs(UIp.previewWas or {}) do cnt = cnt + 1 end
    ok(cnt == nBefore and nBefore > 0, "preview remembers every row's status before (" .. cnt .. "/" .. nBefore .. ")")
    ok(changed > 0 and wasN + newN == changed and unchangedMarked == 0,
      string.format("changes marked: %d was + %d new for %d changed rows, %d unchanged rows marked", wasN, newN, changed, unchangedMarked))
  end
  first:Click(); RunTimers()
  ok(cp.preview == nil and not dump(cp.ready):find("Preview:", 1, true), "click again clears it")
  -- Toggle back to the usual view, and again
  cp.appPanel.hide:Click(); RunTimers()
  ok(not cp.appPanel:IsShown() and cp.sideList.sf:IsShown() and dump(cp.sideList):find("Show applicants here", 1, true), "list view while hosting")
  local back
  for i = 1, cp.sideList.bused do if cp.sideList.bpool[i].tip and cp.sideList.bpool[i].tip:find("best-fit applicants", 1, true) then back = cp.sideList.bpool[i] end end
  back:Click(); RunTimers()
  ok(cp.appPanel:IsShown(), "and back to the panel")
  -- Planner: never the panel
  UIp:SetCompMode("planner"); RunTimers()
  ok(not cp.appPanel:IsShown(), "planner: no applicant panel")
  -- The Applicants tab is unchanged
  UIp:Show("applicants"); RunTimers()
  ok(UIp.ap.cards[1] and UIp.ap.cards[1]:IsShown() and UIp.ap.cards[1].cmp.text:GetText() ~= nil, "Applicants tab keeps cards and compare")
  -- 1.2.0 layouts: "Group after:" on every surface (mock-ups approved October 13)
  local ctxG, evG = nsP.ApplicantFit:ForLiveGroup()
  local card1, ev1 = UIp.ap.cards[1], evG[1]
  ok(card1:GetHeight() == 80, "card is 80px tall (one more line)")
  ok(card1.after:GetText():find("Group after: ", 1, true) and card1.after:GetText():find(ev1.groupAfter.missing[1] or "Ready", 1, true),
    "card: Group after line (" .. card1.after:GetText() .. ")")
  local hp = rawget(card1.headline, "_points") or {}
  ok(hp[1] and hp[1][1] == "TOPLEFT" and hp[1][2] == card1.sub, "card: headline sits under the name block")
  UIp:Show("composition"); RunTimers()
  local row1 = cp.appPanel.rows[1]
  ok(row1.tag:GetText():find(ev1.rating.word:upper(), 1, true) and row1.after:GetText():find(ev1.groupAfter.short, 1, true),
    "panel row: rating word over the group status")
  ok(row1.tooltip and row1.tooltip:find("Group after: ", 1, true), "panel row: full Group after line on hover")
  local np = rawget(row1.name, "_points") or {}
  local nameRight
  for _, p in ipairs(np) do if p[1] == "RIGHT" then nameRight = p end end
  ok(nameRight and nameRight[2] == row1.inv and nameRight[4] == -72, "panel row: name leaves room for the status column")
  -- Group Finder panel rows
  PVEFrame:Show(); RunTimers(); UIp:RefreshFinderPanel()
  local fr = UIp.fp.rows[1]
  ok(fr:IsShown() and fr.after:GetText():find(ev1.groupAfter.short, 1, true), "Group Finder row: status at the end of the headline line")
  -- Blizzard applicant tooltip (shown with the Group Finder open, which is what keeps the
  -- applicant data live for it; 1.6.5 clears the roster when nothing holds the tracker)
  local tipLines, oldAdd = {}, GameTooltip.AddLine
  GameTooltip.AddLine = function(_, t) tipLines[#tipLines + 1] = t end
  local fakeMember = { applicantID = ev1.applicantID }
  UIp:AddApplicantTooltip(fakeMember)
  GameTooltip.AddLine = oldAdd
  PVEFrame:Hide(); RunTimers()
  local tipAll = table.concat(tipLines, "\n")
  ok(tipAll:find("Ensemble: ", 1, true) and tipAll:find("Group after: ", 1, true), "Blizzard tooltip: Group after line")
  -- Compare: a Group after line under each applicant
  UIp:Show("applicants"); RunTimers()
  UIp.ap.compare = { evG[1].applicantID, evG[2].applicantID }; UIp:Refresh(); RunTimers()
  local cmpText = dump(UIp.ap.detail)
  local _, nGA = cmpText:gsub("Group after: ", "")
  ok(nGA >= 2, "Compare: Group after under A and B (" .. nGA .. ")")
  UIp.ap.compare = {}
  UIp:Hide()
  LISTING, APPLICANTS = nil, {}
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
end

-- 56. Patch data: Living Bomb dispel (12.1.5), data date (12.1.7)
do
  EnsembleDB = nil
  local nsP = boot()
  local DDp = nsP.Dungeons
  ok(DDp.DATA_PATCH == "12.1.7" and DDp.DATA_CHECKED == "December 21, 2026"
    and DDp:FreshnessText():find("patch 12.1.7", 1, true), "data dated to patch 12.1.7")
  local lb
  for _, q in ipairs(DDp.list.RubyLifePools.requirements) do if q.id == "RLP_LIVING_BOMB" then lb = q end end
  ok(lb and lb.need == "dispel_magic" and not lb.invalid and lb.confidence == "verified"
    and lb.source:find("^Living Bomb %(Primalist Cinderweaver, Blazebound Destroyer"), "Living Bomb: Magic dispel, both casters, confirmed")
  ok(DDp.SPELL_IDS["Living Bomb"] == 373693, "Living Bomb has its spell ID")
  -- Murder Row casters (Method.gg; ISSUES #2)
  local mr = {}
  for _, q in ipairs(DDp.list.MurderRow.requirements) do mr[q.id] = q end
  local AS = nsP.Assignments
  ok(AS.MobName(mr.MR_SEDUCTION) == "Seductive Sayaad" and AS.MobName(mr.MR_FEL_MISSILES) == "Felonious Mage"
    and AS.MobName(mr.MR_HEARTSTOP) == "Street Sneak", "Murder Row casts credited to the right mobs")
  -- Placed in the trash before Kokia (boss 2), not on a boss card
  local w = nsP.Walkthrough:Build("RubyLifePools")
  local where
  for _, st in ipairs(w.steps) do for _, q in ipairs(st.reqs) do
    if q.id == "RLP_LIVING_BOMB" then where = st end end end
  ok(where and where.kind == "trash" and where.boss == 2, "walkthrough: Living Bomb in the trash before Kokia")
  -- No Magic dispeller: missing. A Priest healer covers it.
  local A = nsP.Analysis
  local function status(specs)
    local r = A:Analyze(specs, "RubyLifePools", nsP.db.settings)
    for _, it in ipairs(r.dungeon and r.dungeon.items or {}) do
      if it.req.id == "RLP_LIVING_BOMB" then return it.status end
    end
  end
  local none = status({ { specID = 73 }, { specID = 71 }, { specID = 72 }, { specID = 251 } })
  local priest = status({ { specID = 73 }, { specID = 256 }, { specID = 71 }, { specID = 72 } })
  ok(none == "missing" and priest == "covered", "Living Bomb counts toward Magic dispel coverage: " .. tostring(none) .. "/" .. tostring(priest))
end

-- 57. Fit rating rework (1.2.0): pick rating, critical-gap rule, no-real-difference guard,
-- "Group after:" status, listing fit
do
  EnsembleDB = nil
  local nsR = boot()
  local Fit, LF, UDr, Ar, DDr = nsR.ApplicantFit, nsR.ListingFit, nsR.UD, nsR.Analysis, nsR.Dungeons
  local H = DDr.HEURISTICS
  local set = nsR.db.settings
  ok(H.FIT_GREAT == 80 and H.FIT_GOOD == 45 and H.FIT_FAIR == 15 and H.FIT_STAKES_FULL == 6 and H.FIT_STAKES_MID == 70
    and H.FIT_FLAT_SPREAD == nil and H.FIT_FLAT_SCORE == nil, "bands kept; the stakes replace the flat rule (1.6.5)")
  ok(Fit:RatingFor(80).key == "great" and Fit:RatingFor(79).key == "good" and Fit:RatingFor(45).key == "good"
    and Fit:RatingFor(44).key == "fair" and Fit:RatingFor(15).key == "fair" and Fit:RatingFor(14).key == "poor"
    and Fit:RatingFor(100, true).key == "poor", "RatingFor follows the bands; a role conflict is always poor")
  ok(Fit.Position(5, 10, 0) == 0.5 and Fit.Position(-3, 10, 0) == 0 and Fit.Position(20, 10, 0) == 1 and Fit.Position(3, 3, 3) == 0.5,
    "Position: clamped 0-1, the middle when nothing separates the picks")

  -- Critical-gap rule (1.2.1: partial vs full), every spec of every role, several dungeons and
  -- party states, with and without a key level: a FULL closer never rates below anyone who
  -- doesn't fully close a critical gap; a PARTIAL closer never rates below its floor.
  local states = { {}, { 73 }, { 256 }, { 73, 256 }, { 73, 72 }, { 73, 256, 63 }, { 73, 256, 63, 577 }, { 63, 62, 64 } }
  local checked, closers, partials, partialChecked = 0, 0, 0, 0
  for _, dk in ipairs({ "AltarOfFangs", "KingsRest", "RubyLifePools", "TempleOfSethraliss", "VoidscarArena" }) do
    for _, lvl in ipairs({ false, 12 }) do
      for _, st in ipairs(states) do
        local mem = {}
        for i, id in ipairs(st) do mem[i] = { specID = id } end
        local ctx = Fit:BuildContext(mem, dk, set, lvl or nil)
        local byRole = {}
        for id, sp in pairs(UDr.specs) do
          local ev = Fit:Evaluate(ctx, { applicantID = id, members = { { name = "s" .. id, specID = id } } })
          if not ev.roleConflict then
            byRole[sp.role] = byRole[sp.role] or {}
            table.insert(byRole[sp.role], ev)
          end
        end
        for role, list in pairs(byRole) do
          local minFull, maxOther
          for _, ev in ipairs(list) do
            if ev.closesCriticalFull then closers = closers + 1; minFull = math.min(minFull or 999, ev.score)
            else maxOther = math.max(maxOther or -1, ev.score) end
            if ev.closesCritical and not ev.closesCriticalFull then
              partials = partials + 1
              local pf = ctx.critPartialFloor[role]
              if pf then
                partialChecked = partialChecked + 1
                ok(ev.critFloor == Fit.Staked(pf, ev.stakes) and ev.score >= ev.critFloor,
                  string.format("partial close floor: %s %s %s spec %d, %d >= %s", dk, tostring(lvl), role, ev.members[1].specID, ev.score, tostring(ev.critFloor)))
              end
            end
          end
          if minFull and maxOther then
            checked = checked + 1
            ok(minFull >= maxOther, string.format("critical-gap rule: %s %s %s, full closers min %d >= others max %d", dk, tostring(lvl), role, minFull, maxOther))
          end
        end
      end
    end
  end
  ok(checked > 0 and closers > 0 and partials > 0 and partialChecked > 0,
    "critical-gap rule exercised (" .. checked .. " role cases, " .. closers .. " full closers, " .. partials .. " partial, " .. partialChecked .. " floors checked)")

  -- The October 14 case: Temple of Sethraliss, Prot Warrior + Fury Warrior, +12. Shadow Priest
  -- covers Imbued Conduction only with Mass Dispel (long cooldown): a partial close, about 50
  -- (Good), below the Elemental Shaman who closes far more.
  local ctxT = Fit:BuildContext({ { specID = 73 }, { specID = 72 } }, "TempleOfSethraliss", set, 12)
  local evSh = Fit:Evaluate(ctxT, { applicantID = 1, members = { { name = "Shadow", specID = 258 } } })
  local evEl = Fit:Evaluate(ctxT, { applicantID = 2, members = { { name = "Ele", specID = 262 } } })
  ok(evSh.critClose and evSh.critClose.kind == "partial" and evSh.critClose.closes[1].how == "Mass Dispel, long cooldown",
    "Temple: Shadow Priest partly closes Imbued Conduction (" .. tostring(evSh.critClose and evSh.critClose.closes[1].how) .. ")")
  -- On the 1.6.5 ladder the Shadow Priest's own position (54; 60 since 1.7.0's severity audit
  -- raised Accumulate Charge, which its purge answers) is already above the partial floor (50):
  -- still Good, still well below the Elemental Shaman.
  ok(evSh.critFloor == 50 and evSh.score >= evSh.critFloor and evSh.score < 70 and evSh.rating.key == "good" and evEl.score > evSh.score + 20,
    "Temple: Shadow Priest Good, at or above its partial floor of 50 (raw " .. tostring(evSh.rawImmediate) .. ", score " .. evSh.score .. ")")
  ok(evEl.score == 100 and evSh.score < evEl.score, "Temple: Shadow below Elemental (" .. evSh.score .. " < " .. evEl.score .. ")")
  local both = Fit:EvaluateAll(ctxT, { { applicantID = 1, members = { { name = "Shadow", specID = 258 } } },
                                        { applicantID = 2, members = { { name = "Ele", specID = 262 } } } })
  ok(both[1].members[1].name == "Ele" and both[2].score == evSh.score and not both[2].critLifted, "Temple: a partial closer is never lifted")

  -- The rule also holds against experience: an inexperienced FULL closer vs a proven non-closer.
  -- (Voidscar Arena, nobody in the group: a healer's kick against the other healers, who close
  -- nothing. The only healer with a kick is the Restoration Shaman, and since its Wind Shear is a
  -- long-cooldown one (30 s; 1.7.2) it closes the gap only partly, so it counts as a normal kick
  -- here.)
  local fullSpec, noSpec, ctxK
  local shear = UDr:GetSpec(264).caps.interrupt[1]
  local shearWasLong = shear.long
  shear.long = nil
  for _, dk in ipairs({ "VoidscarArena", "KingsRest" }) do
    local c = Fit:BuildContext({}, dk, set, 12)
    for _, role in ipairs({ "HEALER", "DAMAGER", "TANK" }) do
      local f, n
      for _, id in ipairs(UDr:SpecsForRole(role)) do
        local cc = Fit.CriticalClose(c.baseCritical, Ar:Analyze({ { specID = id } }, dk, set))
        if cc and cc.kind == "full" then f = f or id elseif not cc then n = n or id end
      end
      if f and n and not fullSpec then fullSpec, noSpec, ctxK = f, n, c end
    end
  end
  ok(fullSpec and noSpec, "found a spec that fully closes a critical gap and one that closes none")
  local evs = Fit:EvaluateAll(ctxK, {
    { applicantID = 1, members = { { name = "Fresh", specID = fullSpec, bestHere = { level = 0 } } } },
    { applicantID = 2, members = { { name = "Vet", specID = noSpec, bestHere = { level = 20, timed = true } } } },
  })
  local fresh, vet
  for _, ev in ipairs(evs) do if ev.applicantID == 1 then fresh = ev else vet = ev end end
  ok(fresh.closesCriticalFull and not vet.closesCritical and fresh.score >= vet.score,
    "experience can't lift a non-closer above a full closer (" .. fresh.score .. " vs " .. vet.score .. ")")
  shear.long = shearWasLong

  -- No real difference: with a huge flat spread every pick is the same and experience decides.
  local oldFull, oldFlat = H.FIT_STAKES_FULL, H.FIT_STAKES_FLAT
  H.FIT_STAKES_FULL, H.FIT_STAKES_FLAT = 1e9, 1e9
  local ctxF = Fit:BuildContext({ { specID = 73 }, { specID = 256 }, { specID = 63 } }, "AltarOfFangs", set, 8)
  local evF = Fit:EvaluateAll(ctxF, {
    { applicantID = 1, members = { { name = "Low", specID = 259, bestHere = { level = 3, timed = true } } } },
    { applicantID = 2, members = { { name = "High", specID = 70, bestHere = { level = 10, timed = true } } } },
    { applicantID = 3, members = { { name = "Tank", specID = 104 } } },
  })
  H.FIT_STAKES_FULL, H.FIT_STAKES_FLAT = oldFull, oldFlat
  local flatNote = false
  for _, n in ipairs(evF[1].notes) do if n:find("No real difference", 1, true) and n:find("decide on experience", 1, true) then flatNote = true end end
  ok(evF[1].flat and evF[2].flat and evF[1].fitScore == H.FIT_STAKES_MID and evF[2].fitScore == H.FIT_STAKES_MID,
    "nothing at stake: every pick's utility sits at the middle (" .. evF[1].fitScore .. "/" .. evF[2].fitScore .. ")")
  ok(evF[1].score > evF[2].score and evF[1].score == math.floor(0.8 * 70 + 0.2 * evF[1].experience.points + 0.5),
    "nothing at stake: experience is what separates them (" .. evF[1].score .. " vs " .. evF[2].score .. ")")
  ok(evF[1].members[1].name == "High" and flatNote, "flat: ordered by experience, card says to decide on experience")
  ok(evF[3].roleConflict and evF[3].rating.key == "poor" and not evF[3].flat, "flat: a role already filled stays Poor")
  ok(evF[1].idealPick == nil, "flat: no 'ideal pick' note")
  -- The stakes themselves: full scale from FIT_STAKES_FULL ladder points per player applying.
  local sHalf = Fit.Stakes(3, 0, 1)
  ok(sHalf == 0.5 and Fit.Staked(1, 0.5) == 85 and Fit.Staked(0, 0.5) == 35 and Fit.Stakes(6, 0, 1) == 1 and Fit.Stakes(6, 0, 2) == 0.5
    and Fit.Staked(1, 1) == 100 and Fit.Staked(0, 1) == 0 and Fit.Staked(0.3, 0) == 70, "stakes: the scale narrows around 70 as the spread shrinks")
  ok(select(2, Fit.Stakes(0.9, 0, 1)) == true and select(2, Fit.Stakes(1.1, 0, 1)) == false and select(2, Fit.Stakes(1.9, 0, 2)) == true,
    "no real difference: under one ladder point of spread per player")

  -- Experience weighting carries over (not flat).
  local ctxE = Fit:BuildContext({ { specID = 73 }, { specID = 256 }, { specID = 63 } }, "AltarOfFangs", set, 12)
  local evE = Fit:Evaluate(ctxE, { applicantID = 9, members = { { name = "E", specID = 259, bestHere = { level = 12, timed = true } } } })
  ok(evE.score == math.floor(0.7 * evE.fitScore + 0.3 * 100 + 0.5), "experience counts 30% at +12")

  -- "Group after:" status
  local function analysis(specs, dk)
    local m = {} for i, id in ipairs(specs) do m[i] = { specID = id } end
    return Ar:Analyze(m, dk, set)
  end
  local rA = analysis({ 73, 256, 63, 577 }, "AltarOfFangs")
  local ga = Fit:GroupAfter(rA, set, 1)
  local ready = Ar:Readiness(rA, set)
  ok(ga.status == (ready.counts.missing > 0 and "missing" or ready.counts.thin > 0 and "thin" or "ready")
    and #ga.missing == ready.counts.missing and #ga.thin == ready.counts.thin, "group after matches the Needs counts")
  for _, l in ipairs(ga.missing) do ok(ga.text:find(l, 1, true) and ga.brief:find(l, 1, true), "group after names missing need " .. l) end
  for _, l in ipairs(ga.thin) do ok(ga.text:find(l, 1, true), "group after full text names thin need " .. l) end
  ok(ga.text:find(", 1 slot open$") and ga.short:find("missing") , "group after: slots and short form (" .. ga.text .. ")")
  ok(not ga.text:find("%d+/100") and not ga.text:find("score"), "group after is never a score")
  local oldR = Ar.Readiness
  Ar.Readiness = function() return { risks = {} } end
  local gaR = Fit:GroupAfter(rA, set, 0)
  Ar.Readiness = oldR
  ok(gaR.status == "ready" and gaR.text == "Ready" and gaR.short == "Ready", "group after: Ready, no slots text when full")
  ok(Fit.GROUP_AFTER_COLOR.ready and Fit.GROUP_AFTER_ICON.missing:find("NotReady"), "group after colors and icons")

  -- Listing fit: same pick rating, critical floor, group after you
  LF:PlayerProfile(nil)
  local function lm(specs) local t = {} for i, id in ipairs(specs) do t[i] = { specID = id, role = UDr:GetSpec(id).role, profile = LF.GroupProfile(id) } end return t end
  local function me(id) return { specID = id, profile = LF.GroupProfile(id), isPlayer = true, label = "You", role = UDr:GetSpec(id).role } end
  local resRet = LF:Evaluate(lm({ 73, 256, 63, 577 }), "AltarOfFangs", me(70), set)
  local resRog = LF:Evaluate(lm({ 73, 256, 63, 577 }), "AltarOfFangs", me(259), set)
  ok(resRet.score > resRog.score and resRet.rating.key == "great" and resRog.rating.key == "poor",
    "listing: Retribution a great pick, Assassination a poor one (" .. resRet.score .. "/" .. resRog.score .. ")")
  ok(resRet.groupAfter.status ~= "missing" and #resRet.still == 0 and resRog.groupAfter.status == "missing" and #resRog.groupAfter.missing == #resRog.still,
    "listing: group after you from what's still missing")
  -- Critical-gap rule in listing fit: full closers never below a spec that doesn't fully close
  -- one; partial closers never below their floor.
  local lchecked = 0
  for _, case in ipairs({ { "TempleOfSethraliss", {}, "HEALER" }, { "TempleOfSethraliss", { 73, 72 }, "DAMAGER" },
                          { "KingsRest", { 256 }, "DAMAGER" }, { "AltarOfFangs", { 256 }, "DAMAGER" } }) do
    local lmin, lmax, pbad = nil, nil, 0
    for id, sp in pairs(UDr.specs) do
      if sp.role == case[3] then
        local r = LF:Evaluate(lm(case[2]), case[1], me(id), set)
        if r.closesCriticalFull then lmin = math.min(lmin or 999, r.score) else lmax = math.max(lmax or -1, r.score) end
        if r.closesCritical and not r.closesCriticalFull and r.critFloor and r.score < r.critFloor then pbad = pbad + 1 end
      end
    end
    if lmin and lmax then lchecked = lchecked + 1; ok(lmin >= lmax, "listing: critical-gap rule " .. case[1] .. " (" .. lmin .. " >= " .. lmax .. ")") end
    ok(pbad == 0, "listing: partial closers keep their floor in " .. case[1])
  end
  ok(lchecked > 0, "listing critical-gap rule exercised (" .. lchecked .. ")")
  local lSh = LF:Evaluate(lm({ 73, 72 }), "TempleOfSethraliss", me(258), set, 12, "title")
  local lEl = LF:Evaluate(lm({ 73, 72 }), "TempleOfSethraliss", me(262), set, 12, "title")
  ok(lSh.critClose and lSh.critClose.kind == "partial" and lSh.critFloor == 50 and lSh.score >= 50 and lEl.score > lSh.score,
    "listing: Temple, Shadow " .. lSh.score .. " (partial close, floor 50) below Elemental " .. lEl.score)
end

-- 58. Code review fixes (1.2.1): Invite after an outside invite, "Why N?" arithmetic, best-value
-- filters, the per-applicant rating cache, listing fit on equal terms
do
  EnsembleDB = nil
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
  }
  INSPECT_CACHE = { H = 256 }
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  APPLICANT_STATUS = {}
  APPLICANTS = {
    [1] = { { name = "Shamy", class = "SHAMAN", role = "DAMAGER", spec = 263, score = 2700 } },
    [2] = { { name = "Stabby", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3100 } },
    [3] = { { name = "Shade", class = "PRIEST", role = "DAMAGER", spec = 258, score = 2900 } },
    [4] = { { name = "Bear", class = "DRUID", role = "TANK", spec = 104, score = 3500 } },
  }
  local nsQ = boot()
  local UIq, FitQ, T = nsQ.UI, nsQ.ApplicantFit, nsQ.Tracker
  C_LFGList.InviteApplicant = function() end
  UIq:Show("applicants"); RunTimers()
  local function cardFor(name)
    for _, c in ipairs(UIq.ap.cards) do if c:IsShown() and c.name:GetText():find(name, 1, true) then return c end end
  end

  -- Item 2: invited through Blizzard's own button -> the card says Invited and is disabled.
  local inv = cardFor("Stabby").inv
  ok(inv.text:GetText() == "Invite" and inv:IsEnabled(), "Invite ready before the outside invite")
  APPLICANT_STATUS[2] = "invited"
  T:Rescan(); RunTimers(); UIq:Refresh(); RunTimers()
  inv = cardFor("Stabby").inv
  ok(inv.text:GetText() == "Invited" and not inv:IsEnabled(), "an outside invite shows as Invited (" .. inv.text:GetText() .. ")")
  UIq:Show("composition"); RunTimers()
  local rowInv
  for _, row in ipairs(UIq.cp.appPanel.rows) do
    if row:IsShown() and row.name:GetText():find("Stabby", 1, true) then rowInv = row.inv end
  end
  ok(rowInv and rowInv.text:GetText() == "Invited" and not rowInv:IsEnabled(), "Composition row: Invited too")
  APPLICANT_STATUS[2] = nil; T:Rescan(); RunTimers()

  -- Item 5: one new application costs one evaluation; one leaving costs none; same answer as
  -- an uncached pass.
  local calls, realEval = 0, FitQ.Evaluate
  FitQ.Evaluate = function(...) calls = calls + 1; return realEval(...) end
  FitQ:ForLiveGroup()
  calls = 0
  APPLICANTS[5] = { { name = "Arc", class = "MAGE", role = "DAMAGER", spec = 62, score = 2600 } }
  T:Rescan()
  local ctxC, evC = FitQ:ForLiveGroup()
  ok(calls == 1 and #evC == 5, "one new application: one evaluation (" .. calls .. ")")
  calls = 0
  APPLICANTS[1] = nil; T:Rescan()
  ctxC, evC = FitQ:ForLiveGroup()
  ok(calls == 0 and #evC == 4, "one application leaves: no evaluation (" .. calls .. ")")
  calls = 0
  APPLICANT_STATUS[3] = "invited"; T:Rescan()
  local _, evS = FitQ:ForLiveGroup()
  local shade
  for _, ev in ipairs(evS) do if ev.members[1].name == "Shade" then shade = ev end end
  ok(calls == 0 and shade.members[1].status == "invited", "a status change re-reads the rows without re-rating")
  APPLICANT_STATUS[3] = nil; T:Rescan()
  FitQ.Evaluate = realEval
  local function same(a, b)
    if #a ~= #b then return false, "count" end
    for i = 1, #a do
      local x, y = a[i], b[i]
      if x.applicantID ~= y.applicantID or x.score ~= y.score or x.rating.key ~= y.rating.key or x.headline ~= y.headline
        or (x.critLifted or false) ~= (y.critLifted or false) or table.concat(x.notes, "/") ~= table.concat(y.notes, "/") then
        return false, tostring(x.applicantID)
      end
    end
    return true
  end
  APPLICANTS[6] = { { name = "Hunt", class = "HUNTER", role = "DAMAGER", spec = 253, score = 2500 } }
  T:Rescan()
  local ctxI, evI = FitQ:ForLiveGroup()
  local ctxU = FitQ:BuildContext(T:GetComp(), ctxI.dungeonKey, nsQ.db.settings, ctxI.keyLevel)
  local evU = FitQ:EvaluateAll(ctxU, T:GetApplicantGroups())
  local same1, why1 = same(evI, evU)
  ok(same1, "cached and uncached passes agree (" .. tostring(why1) .. ")")
  FitQ:Rank(evI); FitQ:Rank(evI)
  ok(same(evI, evU), "ranking the same evaluations again changes nothing")

  -- Item 3: every "Why N?" step adds up, in order, for many applicants (experience, premades,
  -- role conflicts, partial and full critical closes, the lift).
  local set = nsQ.db.settings
  local stepCases, bad = 0, 0
  local sawStakes, partialRaised, stakesSeen = false, nil, 0
  local function checkSteps(ctx, ev, label)
    local steps = FitQ:ScoreSteps(ctx, ev)
    local prev, last
    for i, st in ipairs(steps) do
      if st.value then
        if i == 1 then
          -- The position between the weakest and the best pick, in ladder points.
          if st.value ~= ev.position then bad = bad + 1; print("  step1 " .. label) end
          if not st.text:find(string.format("so %d/100 between them", ev.position), 1, true) then bad = bad + 1; print("  step1 text " .. label) end
          local spread = ev.best - ev.worst
          local rel = spread > 1e-6 and math.min(1, math.max(0, (ev.gain - ev.worst) / spread)) or 0.5
          if math.floor(rel * 100 + 0.5) ~= ev.position then bad = bad + 1; print("  position " .. label) end
          sawStakes = false
          if ev.stakes >= 1 and ev.fitScore ~= ev.position then bad = bad + 1; print("  full stakes " .. label) end
          local full = 6 * #ev.roles
          if math.abs(ev.stakes - math.min(1, spread / full)) > 1e-9 then bad = bad + 1; print("  stakes value " .. label) end
        elseif st.text:find("^Little is at stake") then
          sawStakes = true
          local spread = ev.best - ev.worst
          local rel = spread > 1e-6 and math.min(1, math.max(0, (ev.gain - ev.worst) / spread)) or 0.5
          -- Both shares are whole percents, as printed.
          local p, w = math.floor(rel * 100 + 0.5), math.floor(ev.stakes * 100 + 0.5)
          if st.value ~= ev.fitScore or st.value ~= math.floor((w * p + (100 - w) * 70) / 100 + 0.5)
             or not st.text:find("= " .. st.value .. ".", 1, true) or ev.stakes >= 1 then
            bad = bad + 1; print("  stakes " .. label)
          end
        elseif st.text:find("^Experience counts") then
          local w = ev.experience.weight
          if st.value ~= math.floor((1 - w) * prev + w * ev.experience.points + 0.5) or not st.text:find("= " .. st.value .. ".", 1, true) then
            bad = bad + 1; print("  exp " .. label)
          end
        elseif st.text:find("^Raised to") then
          if not (st.value > prev and st.text:find("Raised to " .. st.value .. ":", 1, true)) then bad = bad + 1; print("  raise " .. label) end
        elseif st.text:find("capped at 15") then
          if st.value ~= math.min(prev, 15) then bad = bad + 1; print("  cap " .. label) end
        end
        prev, last = st.value, st.value
      end
    end
    if last ~= ev.score then bad = bad + 1; print(string.format("  last %s ~= score %d %s", tostring(last), ev.score, label)) end
    if (ev.stakes < 1) ~= sawStakes then bad = bad + 1; print("  stakes step missing " .. label) end
    if sawStakes then stakesSeen = stakesSeen + 1 end
    if ev.critFloored == "partial" and not partialRaised then
      for _, st in ipairs(steps) do if st.text:find("^Raised to") then partialRaised = st.text end end
    end
    local sum = 0
    for _, b in ipairs(ev.breakdown or {}) do sum = sum + b.points end
    if math.abs(sum - ev.gain) > 0.05 * (#(ev.breakdown or {}) + 1) then bad = bad + 1; print("  gap lines " .. label) end
    stepCases = stepCases + 1
  end
  for _, dk in ipairs({ "TempleOfSethraliss", "KingsRest", "VoidscarArena", "AltarOfFangs" }) do
    for _, lvl in ipairs({ false, 4, 12 }) do
      for _, st in ipairs({ {}, { 73 }, { 73, 72 }, { 73, 256 }, { 73, 256, 63 } }) do
        local mem = {}
        for i, id in ipairs(st) do mem[i] = { specID = id } end
        local ctx = FitQ:BuildContext(mem, dk, set, lvl or nil)
        local groups, n = {}, 0
        for id in pairs(nsQ.UD.specs) do
          n = n + 1
          groups[#groups + 1] = { applicantID = id, members = { { name = "s" .. id, specID = id,
            bestHere = (n % 3 ~= 0) and { level = (n * 7) % 16, timed = n % 2 == 0 } or nil } } }
        end
        groups[#groups + 1] = { applicantID = 9001, members = { { name = "p1", specID = 262 }, { name = "p2", specID = 258 } } }
        for _, ev in ipairs(FitQ:EvaluateAll(ctx, groups)) do
          checkSteps(ctx, ev, dk .. " " .. tostring(lvl) .. " " .. table.concat(st, ",") .. " #" .. tostring(ev.applicantID))
        end
      end
    end
  end
  ok(stepCases > 1000 and bad == 0, "Why N? steps add up in every case (" .. stepCases .. " cases, " .. bad .. " wrong)")
  ok(stakesSeen > 0, "the stakes step is exercised (" .. stakesSeen .. " cases with little at stake)")
  ok(partialRaised and partialRaised:find("they only partly close a critical gap (", 1, true) and partialRaised:find("counts for 50%", 1, true),
    "a raised partial closer names the rule: " .. tostring(partialRaised))
  -- The Temple case reads in order: its position, then the partial rule with its source.
  -- (Three Warriors since 1.7.2: with two, the Disease dispel nothing in Temple asks for was
  -- what put a Shadow Priest above 50.)
  local ctxT = FitQ:BuildContext({ { specID = 73 }, { specID = 71 }, { specID = 72 } }, "TempleOfSethraliss", set, 12)
  local evT = FitQ:Evaluate(ctxT, { applicantID = 1, members = { { name = "Shadow", specID = 258 } } })
  local stT = FitQ:ScoreSteps(ctxT, evT)
  ok(stT[1].value == evT.position and stT[1].text:find("so " .. evT.position .. "/100", 1, true)
    and stT[2].text:find("They only partly close a critical gap (Magic dispel for Imbued Conduction: Mass Dispel, long cooldown)", 1, true)
    and stT[2].text:find("at least 50; they're already there.", 1, true),
    "Temple: Why shows the position, then the partial rule with its source: " .. tostring(stT[2] and stT[2].text))
  -- In the window: "Why N?" heads the steps and the last line is the score.
  UIq:Show("applicants"); RunTimers()
  local _, evW = FitQ:ForLiveGroup()
  UIq.ap.selected = evW[1].applicantID
  UIq:SetOpen("score:" .. tostring(evW[1].applicantID), true); UIq:Refresh(); RunTimers()
  local dt = {}
  for i = 1, UIq.ap.detail.used do dt[#dt + 1] = UIq.ap.detail.pool[i]:GetText() or "" end
  local all = table.concat(dt, "\n")
  local lastStep = FitQ:ScoreSteps(ctxI, evW[1])
  ok(all:find("Why " .. evW[1].score .. "?", 1, true) and all:find(lastStep[#lastStep].text, 1, true), "the window shows the steps under Why " .. evW[1].score .. "?")

  -- Item 4: best-value classes honor ignored needs and "hide low", like the walkthrough.
  local A = nsQ.Analysis
  local dkP
  for _, key in ipairs(nsQ.Dungeons.order) do
    local hasPoison, hasLow = false, false
    for _, q in ipairs(nsQ.Dungeons.list[key].requirements) do
      if q.need == "dispel_poison" then hasPoison = true end
      if q.severity == "low" then hasLow = true end
    end
    if hasPoison and hasLow then dkP = key; break end
  end
  ok(dkP ~= nil, "a dungeon with Poison dispel and low-severity requirements (" .. tostring(dkP) .. ")")
  local s2 = nsQ.Util.DeepCopy(set)
  s2.ignoredNeeds = { dispel_poison = true }; s2.hideLowSeverity = true
  local prof = A:DungeonProfile(dkP, s2, 12)
  local poisonShown, lowShown, coverPoison = false, false, false
  for _, n in ipairs(prof.needs) do
    if n.key == "dispel_poison" then poisonShown = true end
    for _, q in ipairs(n.reqs) do if q.severity == "low" then lowShown = true end end
  end
  for _, list in pairs(prof.roles) do
    for _, e in ipairs(list) do for _, c in ipairs(e.covers) do if c.key == "dispel_poison" then coverPoison = true end end end
  end
  ok(not poisonShown and not lowShown and not coverPoison, "best-value classes: ignored Poison dispel and low entries left out")
  local oldIgn, oldLow = set.ignoredNeeds, set.hideLowSeverity
  set.ignoredNeeds, set.hideLowSeverity = { dispel_poison = true }, true   -- the walkthrough reads the saved settings
  local walk = nsQ.Walkthrough:Build(dkP)
  set.ignoredNeeds, set.hideLowSeverity = oldIgn, oldLow
  local wIds, pIds = {}, {}
  for _, stp in ipairs(walk and walk.steps or {}) do for _, q in ipairs(stp.reqs or {}) do wIds[q.id] = true end end
  for _, n in ipairs(prof.needs) do for _, q in ipairs(n.reqs) do if not q.affix then pIds[q.id] = true end end end
  local diff = 0
  for id in pairs(wIds) do if not pIds[id] then diff = diff + 1 end end
  for id in pairs(pIds) do if not wIds[id] then diff = diff + 1 end end
  ok(diff == 0, "best-value classes and the walkthrough count the same requirements (" .. diff .. " differ)")

  -- Item 6: listing fit on equal terms. With every talent known, you never rate above the best
  -- spec of your role, and your own spec as a comparison scores the same as you.
  local LF, UDq = nsQ.ListingFit, nsQ.UD
  local oldIPS = IsPlayerSpell
  IsPlayerSpell = function() return true end
  LF:ClearCache()
  local function lm(specs) local t = {} for i, id in ipairs(specs) do t[i] = { specID = id, role = UDq:GetSpec(id).role, profile = LF.GroupProfile(id) } end return t end
  local eqBad, eqN, addsKnown = 0, 0, 0
  for _, dk in ipairs({ "TempleOfSethraliss", "KingsRest", "RubyLifePools", "AltarOfFangs" }) do
    for _, st in ipairs({ { 73 }, { 73, 256 }, { 73, 256, 63 } }) do
      for id in pairs(UDq.specs) do
        local known = { specID = id, profile = LF:PlayerProfile(id), isPlayer = true, label = "You", role = UDq:GetSpec(id).role }
        local asSpec = { specID = id, profile = LF.GroupProfile(id), isPlayer = true, label = "You", role = UDq:GetSpec(id).role }
        local r1 = LF:Evaluate(lm(st), dk, known, set, 12, "title")
        local r2 = LF:Evaluate(lm(st), dk, asSpec, set, 12, "title")
        eqN = eqN + 1
        if r1.score ~= r2.score or r1.gain > r1.best + 1e-6 then eqBad = eqBad + 1 end
        if #r1.adds + #r1.maybeAdds > #r2.adds + #r2.maybeAdds then addsKnown = addsKnown + 1 end
      end
    end
  end
  IsPlayerSpell = oldIPS
  LF:ClearCache()
  ok(eqN > 400 and eqBad == 0, "listing: your known talents never change the rating or lift you above the best spec (" .. eqBad .. " of " .. eqN .. ")")
  ok(addsKnown > 0, "listing: \"You'd add\" still counts your known talents (" .. addsKnown .. " cases add more)")
  -- Bloodlust: the comparison specs get it assumed like you do (a Hunter's pet Bloodlust).
  local hunter = LF:Evaluate(lm({ 73, 256, 63 }), "AltarOfFangs", { specID = 253, profile = LF.GroupProfile(253), isPlayer = true, role = "DAMAGER" }, set)
  ok(hunter.gain <= hunter.best + 1e-6, "listing: Bloodlust assumed on both sides")

  UIq:Hide()
  C_LFGList.InviteApplicant = nil
  LISTING, APPLICANTS, APPLICANT_STATUS = nil, {}, nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
end

-- 58b. Code review fixes (1.2.1): chat posts never cut, secret-value guards in run-time paths,
-- /ens verify coverage, reset wording and session state
do
  EnsembleDB = nil
  local nsV = boot()
  local Util, AS, BC, Av, UDv = nsV.Util, nsV.Assignments, nsV.BossCards, nsV.Analysis, nsV.UD
  local set = nsV.db.settings
  local function squash(t) return (t:gsub("%s+", "")) end

  -- Util.ChatWrap: never loses text, never over the limit, never splits a UTF-8 character.
  local long = string.rep("abcdefghij", 60)
  local w = Util.ChatWrap("P: ", long, "P (cont.): ", 250)
  local joined, over = "", 0
  for i, l in ipairs(w) do
    if #l > 250 then over = over + 1 end
    joined = joined .. l:sub((i == 1 and #"P: " or #"P (cont.): ") + 1)
  end
  ok(#w == 3 and over == 0 and joined == long, "ChatWrap: a 600-character word is carried over, nothing lost")
  local utf = string.rep("\195\169", 300)   -- "é" x 300
  local bad = 0
  for _, l in ipairs(Util.ChatWrap("", utf, "", 101)) do
    local b = l:byte(1); if b and b >= 128 and b < 192 then bad = bad + 1 end
    local e = l:byte(#l); if e == 195 then bad = bad + 1 end
  end
  ok(bad == 0, "ChatWrap: never splits a UTF-8 character")
  local list = {}
  for i = 1, 40 do list[i] = "Cast number " .. i .. " [Some Mob]" end
  local ww = Util.ChatWrap("Ann: KICK ", table.concat(list, ", ") .. ".", "Ann (cont.): ", 250)
  local all = table.concat(ww, " ")
  local missing = 0
  for i = 1, 40 do if not all:find("Cast number " .. i .. " [Some Mob]", 1, true) then missing = missing + 1 end end
  ok(#ww > 1 and missing == 0 and ww[2]:find("^Ann %(cont%.%): Cast number"), "ChatWrap: breaks between items, continuation names the player")

  -- Assignments post: every player's whole line survives (random planner groups, every
  -- dungeon, both styles), no line over 255 and none ends in "...".
  local seed = 12345
  local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return (seed % n) + 1 end
  local byRole = { TANK = UDv:SpecsForRole("TANK"), HEALER = UDv:SpecsForRole("HEALER"), DAMAGER = UDv:SpecsForRole("DAMAGER") }
  local groups, cut, lost, longest, extra = 0, 0, 0, 0, 0
  local function checkPlan(plan, style)
    local lines = AS:ChatLines(plan, "Dungeon", style)
    local byName = {}
    for _, l in ipairs(lines) do
      longest = math.max(longest, #l)
      if #l > 255 or l:find("%.%.%.$") then cut = cut + 1 end
    end
    for _, job in ipairs(AS:PlayerJobs(plan)) do
      local name = AS.ShortName(job.label)
      local body = ""
      for _, l in ipairs(lines) do
        if l:sub(1, #name + 2) == name .. ": " then body = body .. l:sub(#name + 3)
        elseif l:sub(1, #name + 10) == name .. " (cont.): " then body = body .. l:sub(#name + 11); extra = extra + 1 end
      end
      if squash(body) ~= squash(AS:JobText(job, style)) then lost = lost + 1 end
    end
  end
  for g = 1, 240 do
    local dk = nsV.Dungeons.order[rnd(#nsV.Dungeons.order)]
    local specs = { byRole.TANK[rnd(#byRole.TANK)], byRole.HEALER[rnd(#byRole.HEALER)] }
    for _ = 1, 3 do specs[#specs + 1] = byRole.DAMAGER[rnd(#byRole.DAMAGER)] end
    local mem = {}
    for i, id in ipairs(specs) do mem[i] = { specID = id, label = "P" .. i .. "-Realm" } end
    local plan = AS:Build(Av:Analyze(mem, dk, set))
    checkPlan(plan, g % 2 == 0 and "short" or "full")
    groups = groups + 1
  end
  -- And a plan built to overflow: one player owns many casts with mob names and backups.
  local kicks = {}
  for i = 1, 14 do
    kicks[i] = { severity = "high", cast = "Very Dangerous Cast " .. i, req = { source = "Cast " .. i .. " (Enemy Caster Number " .. i .. ")" },
      kickers = { { index = 1, label = "Ann-Realm", ability = "Kick", cd = 15 } }, backup = { index = 2, label = "Bob-Realm" } }
  end
  local bigPlan = { kicks = kicks, dispels = {}, labels = { "Ann-Realm", "Bob-Realm" }, empty = false }
  checkPlan(bigPlan, "full")
  ok(groups == 240 and cut == 0 and lost == 0, string.format("assignments post: %d groups, %d lines cut, %d players lost text (longest %d)", groups, cut, lost, longest))
  ok(extra > 0, "assignments post: an overlong line goes on as \"Name (cont.):\" (" .. extra .. " continuation lines)")

  -- Boss cards: every role line kept whole, even with a long edit.
  local realLines = BC.Lines
  BC.Lines = function(self, dk, i)
    local out = {}
    for k, l in ipairs(realLines(self, dk, i)) do out[k] = l end   -- (the real list is cached: copy it)
    out[#out + 1] = { role = "ALL", text = string.rep("Stand in the swirl then move out. ", 14) }
    return out
  end
  local bcCut, bcLost = 0, 0
  for _, dk in ipairs(nsV.Dungeons.order) do
    for i = 1, #BC:Bosses(dk) do
      local lines = BC:ChatLines(dk, i)
      local want = ""
      for _, role in ipairs(nsV.BossData.ROLES) do
        for _, l in ipairs(BC:Lines(dk, i)) do if l.role == role then want = want .. l.text end end
      end
      local head = "[Ensemble] " .. BC:Boss(dk, i).name .. " - "
      local got = ""
      for _, l in ipairs(lines) do
        if #l > 255 or l:find("%.%.%.$") then bcCut = bcCut + 1 end
        if l:sub(1, #head) == head then l = l:sub(#head + 1) end
        got = got .. (l:gsub("^%u+: ", ""))
      end
      if squash(got) ~= squash(want) then bcLost = bcLost + 1 end
    end
  end
  BC.Lines = realLines
  ok(bcCut == 0 and bcLost == 0, "boss card posts: nothing cut (" .. bcCut .. ") or lost (" .. bcLost .. ")")

  -- Gaps post: a long list goes on to a second line.
  local realSN = Av.StillNeeded
  Av.StillNeeded = function()
    local t = {}
    for i = 1, 30 do t[i] = { title = "Need number " .. i, status = i % 3 == 0 and "thin" or "missing", sources = {} } end
    return t
  end
  nsV.UI:Show("composition"); RunTimers()
  local gl = nsV.UI:GapsLines({ dungeon = { key = "KingsRest" }, filled = 3 })
  Av.StillNeeded = realSN
  local gall, gbad = table.concat(gl, " "), 0
  for _, l in ipairs(gl) do if #l > 255 or l:find("%.%.%.$") then gbad = gbad + 1 end end
  local gmiss = 0
  for i = 1, 30 do if not gall:find("Need number " .. i .. "[,%.]") then gmiss = gmiss + 1 end end
  ok(#gl > 1 and gbad == 0 and gmiss == 0 and gl[2]:find("(cont.)", 1, true), "gaps post: " .. #gl .. " lines, nothing cut or lost")
  -- Bloodlust line in the assignments post: carried on, not cut at 255.
  local realLust = nsV.Walkthrough.LustChat
  nsV.Walkthrough.LustChat = function() return "Lust: " .. string.rep("Boss with a long name (on pull) > ", 10) .. "last boss" end
  local pl = nsV.UI:PlanChatLines(bigPlan, "KingsRest")
  nsV.Walkthrough.LustChat = realLust
  local lustTxt = ""
  for _, l in ipairs(pl) do if l:find("^Lust") then lustTxt = lustTxt .. l end end
  ok(lustTxt:find("last boss", 1, true) and pl[3]:find("^Lust %(cont%.%)"), "Bloodlust line carried on, not cut")

  -- Secret values (the route's enemy-forces reads went with route tracking in 1.3.0).
  local SECRET = {}
  local function mark(v) local t = { v = v }; SECRET[t] = true; return t end
  issecretvalue = function(v) return SECRET[v] == true end
  -- Secret values: roster reads (class and spec hidden for party1 -> spec pending, no error).
  local T = nsV.Tracker
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H58", name = "Hal", class = "PRIEST", role = "HEALER" },
  }
  INSPECT_CACHE = {}
  local realClass, realRole = UnitClass, UnitGroupRolesAssigned
  local sClass, sRole = mark("PRIEST"), mark("HEALER")
  UnitClass = function(u) if u == "party1" then return "Priest", sClass end return realClass(u) end
  UnitGroupRolesAssigned = function(u) if u == "party1" then return sRole end return realRole(u) end
  T.secretReads = 0
  local okScan = pcall(T.Rescan, T)
  local hal
  for _, m in ipairs(T.members) do if m.name == "Hal" then hal = m end end
  ok(okScan and hal and hal.pending and hal.classFile == nil and hal.role == "NONE" and T.secretReads >= 2,
    "roster: secret class and role read as unknown (" .. tostring(T.secretReads) .. " hidden reads)")
  UnitClass, UnitGroupRolesAssigned = realClass, realRole
  -- The rescan timer contains its own errors.
  T:Acquire("test58")
  local realExists = UnitExists
  UnitExists = function() error("client error") end
  T.rescanErrors = 0
  T:RequestUpdate(0)
  local okTimer = pcall(RunTimers)
  UnitExists = realExists
  ok(okTimer and T.rescanErrors == 1 and T.lastRescanError:find("client error", 1, true), "roster: a rescan error inside the timer is contained and counted")
  -- Secret values: the inspect path (INSPECT_READY, PLAYER_SPECIALIZATION_CHANGED, the inspect
  -- timer). A hidden GUID or spec must never error and never be stored as a key.
  local trk
  for _, fr in ipairs(ALLFRAMES) do if fr._events.INSPECT_READY then trk = fr end end
  local realGUID, realInsp = UnitGUID, GetInspectSpecialization
  local sGuid = mark("H58")
  local okReady = pcall(trk._scripts.OnEvent, trk, "INSPECT_READY", sGuid)
  ok(okReady, "inspect: a hidden GUID in INSPECT_READY is ignored, no error")
  UnitGUID = function(u) if u == "party1" then return mark("H58") end return realGUID(u) end
  local okSpec = pcall(trk._scripts.OnEvent, trk, "PLAYER_SPECIALIZATION_CHANGED", "party1")
  ok(okSpec, "inspect: a hidden GUID on a spec change is ignored, no error")
  local okReady2 = pcall(trk._scripts.OnEvent, trk, "INSPECT_READY", "H58")
  ok(okReady2, "inspect: a party member whose GUID is hidden matches nothing, no error")
  UnitGUID = realGUID
  GetInspectSpecialization = function() return mark(256) end
  local okReady3 = pcall(trk._scripts.OnEvent, trk, "INSPECT_READY", "H58")
  ok(okReady3, "inspect: a hidden spec from GetInspectSpecialization is ignored, no error")
  GetInspectSpecialization = realInsp
  -- The inspect timer contains its own errors and counts them.
  T.rescanErrors = 0
  local realCan = CanInspect
  CanInspect = function() error("inspect client error") end
  NOW = (NOW or 0) + 10   -- past INSPECT_TIMEOUT, so an earlier pending inspect is dropped
  ROSTER.party2 = { guid = "NEW58", name = "Newcomer", class = "MAGE", role = "DAMAGER" }  -- spec unknown: queued for inspect
  T:Rescan()
  local okInsp = pcall(RunTimers)
  CanInspect = realCan
  ROSTER.party2 = nil
  ok(okInsp and T.rescanErrors >= 1 and T.lastRescanError:find("inspect client error", 1, true),
    "inspect: an error inside the inspect timer is contained and counted")
  T.rescanErrors = 1
  -- /ens verify reports both, and the guarded functions it didn't list before (item 10).
  T.secretReads = 3
  ACTIVE_CHALLENGE = 249
  local realLead, realSB = UnitIsGroupLeader, C_SpellBook
  UnitIsGroupLeader, C_SpellBook = nil, nil
  local realIPS = IsPlayerSpell
  IsPlayerSpell = nil
  local text = nsV.Verify:Build()
  IsPlayerSpell, UnitIsGroupLeader, C_SpellBook = realIPS, realLead, realSB
  ok(text:find("party reads hidden by the game (secret values): 3", 1, true) and text:find("roster scans or inspects that errored: 1", 1, true),
    "verify: roster secret reads and contained errors reported")
  for _, name in ipairs({ "C_ChallengeMode.GetOverallDungeonScore", "C_ChatInfo.InChatMessagingLockdown", "UnitIsGroupAssistant",
                          "C_MythicPlus.RequestMapInfo" }) do
    ok(text:find(name .. " present", 1, true) or text:find(name .. " missing: ", 1, true), "verify reports " .. name)
  end
  ok(text:find("[WARN] UnitIsGroupLeader missing: the Invite buttons", 1, true)
    and text:find("[WARN] IsPlayerSpell / C_SpellBook.IsSpellKnown missing: your talents can't be read", 1, true),
    "verify: a missing guarded function says what it costs")
  issecretvalue, ACTIVE_CHALLENGE = nil, nil
  T:Release("test58")
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }

  -- Reset: the prompt and Settings > Data name everything that's wiped; session state clears.
  PRINTED = ""
  SlashCmdList.ENSEMBLE("reset")
  local wipes = { "saved comps", "every setting", "run history", "boss-card edits", "Bloodlust timing" }
  local allNamed = true
  for _, wd in ipairs(wipes) do if not PRINTED:find(wd, 1, true) then allNamed = false end end
  ok(allNamed and PRINTED:find("can't be undone", 1, true), "/ens reset names everything it wipes")
  nsV.UI:Show("settings"); RunTimers()
  local note
  for _, fr in ipairs(ALLFRAMES) do
    local t = rawget(fr, "_text")
    if type(t) == "string" and t:find("Can't be undone", 1, true) and t:find("Wipes ", 1, true) then note = t end
  end
  local noteOK = note ~= nil
  for _, wd in ipairs(wipes) do if not (note and note:find(wd, 1, true)) then noteOK = false end end
  ok(noteOK, "Settings > Data names everything a reset wipes: " .. tostring(note))
  local helpOK = true
  PRINTED = ""
  SlashCmdList.ENSEMBLE("help")
  for _, wd in ipairs(wipes) do if not PRINTED:find(wd, 1, true) then helpOK = false end end
  ok(helpOK, "/ens help's reset line names everything it wipes")
  AS.overrides = { X = { kind = "kick", who = {} } }
  BC.state = { dk = "KingsRest", index = 3, killed = { [1] = true, [2] = true } }
  SlashCmdList.ENSEMBLE("reset confirm")
  ok(next(AS.overrides) == nil and next(BC.state.killed) == nil and BC.state.index == 1 and nsV.db.bossProgress and next(nsV.db.bossProgress.killed) == nil,
    "reset clears assignments chosen by hand and boss progress")
  BC.state = { killed = {} }
  nsV.UI:Hide()
end

-- 59. Release packaging: the license inside the addon folder matches the repo's, and the TOC
-- carries the project IDs the release workflow uploads to.
do
  local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local t = f:read("*a"); f:close(); return t end
  local inFolder, root = slurp(ADDON_DIR .. "/LICENSE.txt"), slurp(ADDON_DIR .. "/../LICENSE")
  ok(inFolder and root and inFolder == root, "Ensemble/LICENSE.txt is an exact copy of LICENSE")
  local toc = slurp(ADDON_DIR .. "/Ensemble.toc") or ""
  ok(toc:find("\n## X%-Curse%-Project%-ID: 1745945") ~= nil, "TOC has the CurseForge project ID")
  -- Not published to Wago since October 24, 2026: no Wago ID, so the packager never uploads there.
  ok(not toc:find("X%-Wago%-ID"), "TOC has no Wago project ID")
end

-- 60. Plan tab (1.3.0 issues #5, #6, #7, #9), the issue's own case: Den of Nalorakk +17 with
-- Veng DH, Resto Shaman, Demo Warlock, Arcane Mage and Arms Warrior in the planner.
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 71, role = "DAMAGER" } }
  CURRENT_AFFIXES = { 158, 10, 9, 147 }
  local ns60 = boot()
  local function d60(L) local t = {} for i = 1, L.used do t[#t + 1] = L.pool[i]:GetText() end return table.concat(t, "\n") end
  ns60.Affixes:Refresh()
  ns60.state.keyLevelOverride = 17
  ns60.db.currentComp = { 581, 264, 266, 62, 71 }
  ns60:SetManualDungeon("DenOfNalorakk")
  ns60.UI:Show("plan"); RunTimers()
  local pl = ns60.UI.pl
  local t = d60(pl.list)
  -- #6: medium casts (Earth Bolt, Scavenge; the Magic dispels) are on the sheet with their assignments.
  local rows = ns60.UI:CheatSheetRows("DenOfNalorakk")
  local where = {}
  for _, row in ipairs(rows) do for i, req in ipairs(row.reqs) do where[req.id] = { cat = row.cat, i = i, n = #row.reqs } end end
  ok(where.DN_EARTH_BOLT and where.DN_EARTH_BOLT.cat == "interrupts" and where.DN_SPARE and where.DN_SPARE.cat == "interrupts",
    "#6: Earth Bolt and Scavenge are under KICK")
  ok(where.DN_GLACIAL_TORMENT and where.DN_CRYO_SURGE and where.DN_GLACIAL_TORMENT.cat == "dispels",
    "#6: Glacial Torment and Cryo Surge are under DISPEL")
  ok(where.DN_BREEZE_PURGE == nil, "#6: low severity stays off the sheet")
  ok(t:find("Glacial Torment", 1, true) and t:find("Cryo Surge", 1, true), "#6: the Magic dispel list is shown")
  -- Past five in a category, the rest fold behind "+N more" (nothing dropped).
  local kick = where.DN_EARTH_BOLT
  if kick.n > 5 then
    ok(t:find("more cast", 1, true), "#6: a long KICK list folds behind +N more")
  else
    ok(t:find("Earth Bolt", 1, true), "#6: Earth Bolt shown")
  end
  -- Every assignment the player has ("Your assignments") can be found on the sheet.
  local jobsAll = ns60.Assignments:PlayerJobs(ns60.UI.cp.lastPlan, false)
  local onSheet, counted = true, 0
  for _, j in ipairs(jobsAll) do
    for _, list in ipairs({ j.kicks, j.dispels, j.backups }) do
      for _, e in ipairs(list) do
        local id = e.row and e.row.req and e.row.req.id
        if id and not id:find("^AFFIX") then counted = counted + 1; if not where[id] then onSheet = false; print("not on sheet: " .. id) end end
      end
    end
  end
  ok(onSheet and counted > 0, "#6: every assigned kick, dispel and backup has its cast on the sheet (" .. counted .. ")")
  -- #7: Xal'atath's Guile's two lines name their need.
  ok(t:find("Group defensives:|r Xal'atath's Guile", 1, true) and t:find("Externals:|r Xal'atath's Guile", 1, true),
    "#7: each Guile line names its need")
  -- #5: titles.
  ok(pl.rightTitle:GetText() == "ASSIGNMENTS: DEN OF NALORAKK" and not t:find("ASSIGNMENTS: DEN OF NALORAKK", 1, true), "#5: one assignments heading")
  ok(pl.leftTitle:GetText() == "YOUR PLAN" and d60(pl.mine):find("YOUR ASSIGNMENTS", 1, true), "#5: Your plan panel keeps its Your assignments section")
  -- The Dungeon tab's sheet keeps its own header (it has no panel title naming the dungeon).
  ns60.UI:Show("dungeons"); RunTimers()
  ns60.UI:ShowBestClasses(); RunTimers()
  ok(d60(ns60.UI.bestClasses.list):find("KEY NEEDS: DEN OF NALORAKK", 1, true), "#5: the Dungeon tab's Best classes panel keeps its Key needs header")
  ns60.UI.bestClasses:Hide()
  -- #9: buttons enable with a group and disable (with the reason) without one.
  ns60.UI:Show("plan"); RunTimers()
  ok(pl.postPlanBtn:IsEnabled() and pl.postGapsBtn:IsEnabled(), "#9: both Post buttons on with a group")
  ns60.db.currentComp = { 0, 0, 0, 0, 0 }; ns60.UI:Refresh(); RunTimers()
  ok(not pl.postPlanBtn:IsEnabled() and pl.postPlanBtn.tooltip == "Add players first." and not pl.postGapsBtn:IsEnabled()
    and pl.postGapsBtn:GetAlpha() < 1, "#9: off without players, tooltip says why")
  ns60.db.currentComp = { 73, 257, 62, 71, 260 }
  ns60.db.settings.chatStyle = "short"; ns60.UI:Refresh(); RunTimers()
  ok(pl.postPlanBtn.tooltip:find("short chat style: Settings > Party chat", 1, true), "#9: Post everything's tooltip follows the chat style")
  ns60.state.keyLevelOverride = nil
  CURRENT_AFFIXES = {}
  ns60.UI:Hide()
end

-- 61. Boss order where the data allows a choice (1.3.0): The Blinding Vale's first two bosses.
do
  EnsembleDB = { bossOrder = { TheBlindingVale = { 2, 1, 3, 4 }, KingsRest = { 2, 1, 3, 4 },
    MurderRow = "bad", AltarOfFangs = { 1, 2 } } }
  local ns61 = boot()
  local DD61, BC, WT = ns61.Dungeons, ns61.BossCards, ns61.Walkthrough
  local function d61(L) local t = {} for i = 1, L.used do t[#t + 1] = L.pool[i]:GetText() end return table.concat(t, "\n") end
  -- Data: only The Blinding Vale has a choice (Method.gg); the rest are fixed.
  local withChoice = {}
  for dk in pairs(DD61.BOSS_ORDER) do withChoice[#withChoice + 1] = dk end
  ok(#withChoice == 1 and DD61.BOSS_ORDER.TheBlindingVale[1][1] == 1 and DD61.BOSS_ORDER.TheBlindingVale[1][2] == 2
    and not DD61.BOSS_ORDER.TheBlindingVale[1].sharedTrash, "data: Blinding Vale's first two bosses, separate paths; no other dungeon")
  -- Validation of the data and of saved orders.
  ok(DD61:BossOrderGroupOK("TheBlindingVale", { 2, 3 }) and not DD61:BossOrderGroupOK("TheBlindingVale", { 1, 3 })
    and not DD61:BossOrderGroupOK("TheBlindingVale", { 4, 5 }) and not DD61:BossOrderGroupOK("TheBlindingVale", { 2 }),
    "group check: next to each other, in range, at least two")
  DD61.BOSS_ORDER.KingsRest = { { 1, 3 }, { 2, 3 } }
  local probs = table.concat(DD61:Validate(), " ")
  ok(probs:find("KingsRest:BOSS_ORDER", 1, true) and #DD61.BOSS_ORDER.KingsRest == 1 and DD61.BOSS_ORDER.KingsRest[1][1] == 2,
    "invalid groups dropped and reported, valid ones kept")
  DD61.BOSS_ORDER.KingsRest = nil
  ok(DD61:ValidBossOrder("TheBlindingVale", { 2, 1, 3, 4 }) and not DD61:ValidBossOrder("TheBlindingVale", { 1, 3, 2, 4 })
    and not DD61:ValidBossOrder("TheBlindingVale", { 1, 2, 3 }) and not DD61:ValidBossOrder("TheBlindingVale", { 1, 1, 3, 4 })
    and not DD61:ValidBossOrder("KingsRest", { 2, 1, 3, 4 }), "saved orders checked against the data")
  ok(ns61.db.bossOrder.TheBlindingVale and ns61.db.bossOrder.KingsRest == nil and ns61.db.bossOrder.MurderRow == nil
    and ns61.db.bossOrder.AltarOfFangs == nil, "on load: a fitting order kept, the rest dropped")
  -- Moving bosses.
  ns61.db.bossOrder = {}
  ok(BC:Neighbor("TheBlindingVale", 2, -1) == 1 and BC:Neighbor("TheBlindingVale", 3, -1) == nil and BC:Neighbor("TheBlindingVale", 1, -1) == nil,
    "only bosses in the same group can swap")
  ok(not BC:MoveBoss("KingsRest", 2, -1) and ns61.db.bossOrder.KingsRest == nil, "a fixed dungeon can't be reordered")
  local fired = 0
  ns61:On("BOSS_ORDER_CHANGED", function() fired = fired + 1 end)
  ok(BC:MoveBoss("TheBlindingVale", 2, -1) and fired == 1, "Ikuzz moved first")
  local o = BC:Order("TheBlindingVale")
  ok(o[1] == 2 and o[2] == 1 and o[3] == 3 and o[4] == 4 and BC:Position("TheBlindingVale", 2) == 1 and BC:IsCustomOrder("TheBlindingVale"),
    "order saved: Ikuzz, Trinity, Ruia, Ziekket")
  -- Walkthrough: each trash section moves with its boss; nothing is lost.
  local w = WT:Build("TheBlindingVale")
  local seq = {}
  for _, st in ipairs(w.steps) do if st.kind ~= "anywhere" then seq[#seq + 1] = st.kind:sub(1, 1) .. st.boss end end
  ok(table.concat(seq, ",") == "t2,b2,t1,b1,t3,b3,t4,b4", "walkthrough in your order: " .. table.concat(seq, ","))
  local t1
  for _, st in ipairs(w.steps) do if st.kind == "trash" and st.boss == 1 then t1 = st end end
  local ids = {} for _, q in ipairs(t1.reqs) do ids[q.id] = true end
  ok(ids.BV_SPORE_SPINES and t1.pos == 2, "the Trinity's trash stays with the Trinity, now second")
  local seen = {}
  for _, st in ipairs(w.steps) do for _, q in ipairs(st.reqs) do seen[q.id] = true end end
  local lost = {}
  for _, q in ipairs(DD61.list.TheBlindingVale.requirements) do if not q.invalid and not seen[q.id] then lost[#lost + 1] = q.id end end
  ok(#lost == 0, "every requirement still shows: " .. table.concat(lost, ","))
  -- Bloodlust: spots and numbering follow the order.
  local spots = WT:Spots("TheBlindingVale")
  ok(spots[1].label == "Trash before Ikuzz the Light Hunter" and spots[2].at == "b2" and spots[3].at == "t1", "Bloodlust spots in your order")
  WT:SetLustAt("TheBlindingVale", 1, "b1"); WT:SetLustAt("TheBlindingVale", 2, "b2")
  local uses = WT:Lust("TheBlindingVale")
  ok(uses[1].at == "b2", "lust numbering: Ikuzz's lust is #1 when Ikuzz is first")
  BC:MoveBoss("TheBlindingVale", 1, -1)   -- back to the guides' order
  uses = WT:Lust("TheBlindingVale")
  ok(ns61.db.bossOrder.TheBlindingVale == nil and uses[1].at == "b1" and fired == 2, "the guides' order again: entry cleared, lusts re-sorted")
  WT:ResetLust("TheBlindingVale")
  BC:MoveBoss("TheBlindingVale", 2, -1)
  local def = WT:Lust("TheBlindingVale")
  local ranks = {}
  for i, u in ipairs(def) do ranks[i] = BC:Position("TheBlindingVale", tonumber(u.at:sub(2))) end
  local sorted = true
  for i = 2, #ranks do if ranks[i] < ranks[i - 1] then sorted = false end end
  ok(sorted and #def == #ns61.Dungeons.LUST.TheBlindingVale and ns61.db.lust.TheBlindingVale == nil, "the default plan is shown in your order, unsaved")
  WT:SetLustAt("TheBlindingVale", 1, "t2")
  ok(ns61.db.lust.TheBlindingVale and ns61.db.lust.TheBlindingVale[1].at == "t2", "editing copies the plan in the order shown")
  WT:ResetLust("TheBlindingVale")
  -- Boss window: first boss and next boss follow the order.
  ns61.BossWindow.view = { dk = "TheBlindingVale" }   -- /ens boss The Blinding Vale
  ok(select(2, ns61.BossWindow:Current()) == 2, "boss window outside the dungeon starts on your first boss")
  ns61.BossWindow:Open("TheBlindingVale")
  ok(select(2, ns61.BossWindow:Current()) == 2, "/ens boss <dungeon> opens on your first boss")
  ns61.BossWindow:Hide()
  ns61.BossWindow.view = {}
  BC.state = { dk = "TheBlindingVale", killed = {} }
  BC:NewRun()
  ok(BC.state.index == 2, "a new key starts on your first boss")
  BC:OnEncounterEnd(nil, "Ikuzz the Light Hunter", 8, 5, 1)
  ok(BC.state.index == 1, "after Ikuzz dies, the window turns to the Trinity")
  BC:OnEncounterEnd(nil, "Lightblossom Trinity", 8, 5, 1)
  ok(BC.state.index == 3, "then Ruia")
  BC.state.index = 2; BC:Step(1)
  ok(BC.state.index == 1, "paging follows your order")
  ns61.BossWindow:Show()
  ok(ns61.BossWindow.title:GetText():find("Lightblossom Trinity", 1, true) and ns61.BossWindow.page:GetText():find("2/4", 1, true),
    "boss window title numbers the boss by your order")
  ns61.BossWindow:Hide()
  BC.state = { killed = {} }
  -- Dungeon tab: move and reset controls, only where the data allows.
  ns61.UI:Show("dungeons"); ns61.UI:SetPrimerPick("TheBlindingVale"); ns61.UI:Refresh(); RunTimers()
  local L = ns61.UI.pp.walk
  local tx = d61(L)
  ok(tx:find("1. IKUZZ THE LIGHT HUNTER", 1, true) and tx:find("Boss order: yours, Ikuzz the Light Hunter first.", 1, true),
    "walkthrough numbers bosses by your order and says the order is yours")
  local function btn(pattern)
    for i = 1, L.used do
      if L.pool[i]:GetText():find(pattern, 1, true) then
        for j = 1, L.bused do
          local b = L.bpool[j]
          if b:IsShown() and rawget(b, "_point") and L.pool[i]._point and b._point[5] == L.pool[i]._point[5] + 2 then return b end
        end
      end
    end
  end
  local later = btn("> Move later|r")
  ok(tx:find("Move later|r|cff", 1, true) and tx:find("(after Lightblossom Trinity)", 1, true) and tx:find("(before Ikuzz the Light Hunter)", 1, true),
    "move lines name the boss they swap with")
  ok(later ~= nil, "move line is clickable")
  if later then later:Click(); RunTimers() end
  ok(ns61.db.bossOrder.TheBlindingVale == nil, "Move later puts Ikuzz back second")
  BC:MoveBoss("TheBlindingVale", 2, -1); ns61.UI:Refresh(); RunTimers()
  local reset = btn("> Reset to the guides' order")
  ok(reset ~= nil, "reset line shown with your own order")
  if reset then reset:Click(); RunTimers() end
  ok(ns61.db.bossOrder.TheBlindingVale == nil and not d61(L):find("Boss order: yours", 1, true), "reset to the guides' order")
  ns61.UI:SetPrimerPick("KingsRest"); ns61.UI:Refresh(); RunTimers()
  ok(not d61(L):find("> Move ", 1, true), "fixed-order dungeon: no move lines")
  -- sharedTrash (no current dungeon has it): the group's trash becomes one section before it.
  DD61.BOSS_ORDER.KingsRest = { { 2, 3, sharedTrash = true } }
  w = WT:Build("KingsRest")
  local plain = {}
  for _, st in ipairs(w.steps) do if st.kind ~= "anywhere" then plain[#plain + 1] = st.kind:sub(1, 1) .. st.boss end end
  ok(table.concat(plain, ",") == "t1,b1,t2,b2,t3,b3,t4,b4", "shared path in the guides' order: sections as usual")
  BC:MoveBoss("KingsRest", 3, -1)
  w = WT:Build("KingsRest")
  local seq2, mergedSt = {}, nil
  for _, st in ipairs(w.steps) do
    if st.kind ~= "anywhere" then seq2[#seq2 + 1] = st.kind:sub(1, 1) .. st.boss .. (st.merged and "m" or "") end
    if st.merged then mergedSt = st end
  end
  ok(table.concat(seq2, ",") == "t1,b1,t3m,b3,b2,t4,b4", "shared path reordered: one trash section before the group: " .. table.concat(seq2, ","))
  local mids = {} for _, q in ipairs(mergedSt.reqs) do mids[q.id] = true end
  ok(mids.KR_UNHOLY_MENDING and mids.KR_HEX, "the merged section holds both bosses' trash")
  WT:SetLustAt("KingsRest", 1, "t2")
  ok(#WT:LustAt("KingsRest", mergedSt) == 1, "a lust before either boss shows in the merged section")
  WT:ResetLust("KingsRest")
  ns61.UI:Refresh(); RunTimers()
  ok(d61(L):find("TRASH BEFORE THE COUNCIL OF TRIBES AND MCHIMBA THE EMBALMER", 1, true), "merged header names the group")
  DD61.BOSS_ORDER.KingsRest = nil
  ns61.db.bossOrder.KingsRest = nil
  -- Reset wipes the order with everything else.
  BC:MoveBoss("TheBlindingVale", 2, -1)
  ok(ns61.RESET_WIPES:find("boss order", 1, true), "reset names the boss order")
  ns61:ResetDB()
  ok(next(ns61.db.bossOrder) == nil and not BC:IsCustomOrder("TheBlindingVale"), "reset clears the boss order")
  ns61.UI:Hide()
end

-- 62. Sources window and the Bloodlust default line (1.3.0)
do
  EnsembleDB = nil
  local ns62 = boot()
  local DD62, UI62 = ns62.Dungeons, ns62.UI
  -- The list: grouped by use, one link per site's guide index, https only.
  local groups, total = {}, 0
  for _, g in ipairs(DD62.SOURCES) do
    groups[#groups + 1] = g.group
    for _, it in ipairs(g.items) do
      total = total + 1
      ok(type(it.url) == "string" and it.url:find("^https://[%w%.%-]+/") and not it.url:find("%s"), "source link is a plain https URL: " .. tostring(it.url))
    end
  end
  ok(table.concat(groups, "|") == "Dungeons and boss cards|Classes and specs|Hotfix checks" and total == 6, "three groups, six links")
  local all = ""
  for _, g in ipairs(DD62.SOURCES) do for _, it in ipairs(g.items) do all = all .. it.name .. " " .. it.url .. "\n" end end
  ok(all:find("method.gg", 1, true) and all:find("icy-veins.com", 1, true) and all:find("wowhead.com/guides/dungeons", 1, true)
    and all:find("raider.io", 1, true) and all:find("wowhead.com/guides/classes", 1, true) and all:find("blizzard.com", 1, true),
    "Method.gg, Icy Veins, Wowhead (dungeons and classes), Raider.IO, Blizzard")
  ok(not all:lower():find("wowcarry", 1, true), "the Bloodlust timing source is not listed")
  -- The Sources window; each link in a read-only box; the footer.
  UI62:ShowSources()
  local p = UI62.sources
  ok(p and p:IsShown() and #p.boxes == 6 and p.boxes[1]:GetText() == DD62.SOURCES[1].items[1].url, "/ens sources opens the window with every link")
  local b = p.boxes[3]
  b:SetText("typed"); b._scripts.OnTextChanged(b, true)
  ok(b:GetText() == DD62.SOURCES[1].items[3].url, "link boxes are read-only (typing restores the link)")
  ok(p.footer:GetText() == "Ensemble isn't affiliated with these sites. Thanks to their authors.", "footer: not affiliated, thanks")
  p:Hide()
  -- Settings > Data button and the Dungeon tab's link.
  UI62:Show("settings"); UI62:ShowSettingsSection("data"); RunTimers()
  ok(UI62.sourcesBtn ~= nil, "Settings > Data has a Sources button")
  UI62.sourcesBtn:Click()
  ok(p:IsShown(), "the Sources button opens the window"); p:Hide()
  UI62:Show("dungeons"); RunTimers()
  local L = UI62.pp.walk
  local srcBtn
  for j = 1, L.bused do if L.bpool[j].tip == "The guides this data comes from" then srcBtn = L.bpool[j] end end
  ok(L.pool[1]:GetText():find("checked against", 1, true) and L.pool[1]:GetText():find("Sources|r", 1, true) and srcBtn,
    "Dungeon tab: Sources link on the data line")
  if srcBtn then srcBtn:Click() end
  ok(p:IsShown(), "the Dungeon tab link opens the window"); p:Hide()
  -- Bloodlust: one line for every dungeon, no source named.
  ok(DD62.LUST_SOURCE == nil, "no per-dungeon Bloodlust source text")
  local same = true
  for _, dk in ipairs(DD62.order) do
    if ns62.Walkthrough:LustSource(dk) ~= "A suggested default. Tanks and routes differ: set your own." then same = false end
  end
  ok(same, "every dungeon's default Bloodlust says it's a suggestion")
  UI62:Hide()
end

-- 63. The Ensemble name (1.3.0): TOC, /ens only, fresh saved data, chat prefix, window
-- subtitle, minimap tooltip, plain party posts, and no old name anywhere in the addon.
do
  local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local t = f:read("*a"); f:close(); return t end
  local toc = slurp(ADDON_DIR .. "/Ensemble.toc") or ""
  ok(toc:find("\n## Title: Ensemble\r?\n") ~= nil, "TOC title is Ensemble")
  ok(toc:find("\n## SavedVariables: EnsembleDB\r?\n") ~= nil, "TOC saves EnsembleDB only")
  ok(toc:find("A Mythic+ Companion", 1, true) and toc:find("Learn the dungeon. Build the group. Time the key.", 1, true)
    and toc:find("/ens", 1, true), "TOC notes: subtitle, summary and /ens")
  ok(toc:find("Interface\\AddOns\\Ensemble\\Media\\Logo", 1, true) ~= nil, "TOC icon in the Ensemble folder")
  ok(toc:find("AddonCompartmentFunc: Ensemble_OnAddonCompartmentClick", 1, true) ~= nil, "compartment function named in the TOC")
  -- Saved data from the beta under the old name is never read: Ensemble starts fresh.
  KeystoneCommandDB = { settings = { textSize = 110, minimap = { hide = true } } }
  EnsembleDB = nil
  SLASH_KEYSTONECOMMAND1, SlashCmdList.KEYSTONECOMMAND = nil, nil
  local ns63 = boot()
  ok(EnsembleDB == ns63.db and ns63.db.settings.textSize == 100 and not ns63.db.settings.minimap.hide,
    "fresh EnsembleDB; the beta's saved data isn't migrated")
  ok(KeystoneCommandDB.settings.textSize == 110, "the old saved data is left untouched")
  KeystoneCommandDB = nil
  -- /ens is the only command.
  ok(SLASH_ENSEMBLE1 == "/ens" and SLASH_ENSEMBLE2 == nil and type(SlashCmdList.ENSEMBLE) == "function", "/ens registered")
  ok(SLASH_KEYSTONECOMMAND1 == nil and SlashCmdList.KEYSTONECOMMAND == nil, "no /kc")
  -- Only the baseline commands: everything else is done in the interface.
  local H = ns63.SLASH_HELP
  local cmds = {}
  for _, l in ipairs(H) do cmds[#cmds + 1] = l:match("^(/ens[%w ]-) %- ") end
  ok(#H == 6 and table.concat(cmds, ",") == "/ens,/ens minimap,/ens report,/ens report season,/ens reset confirm,/ens help",
    "/ens help lists only the baseline commands: " .. table.concat(cmds, ","))
  PRINTED = ""
  SlashCmdList.ENSEMBLE("help")
  ok(select(2, PRINTED:gsub("\n", "")) == 6, "/ens help prints six lines")
  local Tour63 = ns63.Tour
  local dk0, lock0 = ns63.db.selectedDungeon, ns63.db.settings.window.locked
  for _, gone in ipairs({ "tour", "glossary", "sources", "bestkey", "boss", "boss ruby life pools", "lock", "unlock",
      "text 110", "panel dock", "dungeon none", "planner", "party", "composition", "settings", "show", "hide",
      "toggle", "bug", "credits", "verify", "verify season" }) do
    PRINTED = ""
    SlashCmdList.ENSEMBLE(gone)
    ok(PRINTED:find("/ens report season", 1, true) ~= nil, "/ens " .. gone .. " is gone: prints the help list")
  end
  ok(ns63.db.selectedDungeon == dk0 and ns63.db.settings.window.locked == lock0 and ns63.db.settings.textSize == 100
    and not (Tour63 and Tour63:IsActive()) and not (ns63.BossWindow and ns63.BossWindow:IsShown())
    and not (ns63.UI.glossary and ns63.UI.glossary:IsShown()) and not (ns63.UI.sources and ns63.UI.sources:IsShown()),
    "dropped commands change nothing")
  -- The kept ones still work.
  local hide0 = ns63.db.settings.minimap.hide
  SlashCmdList.ENSEMBLE("minimap"); ok(ns63.db.settings.minimap.hide ~= hide0, "/ens minimap toggles the button")
  SlashCmdList.ENSEMBLE("minimap")
  PRINTED = ""; SlashCmdList.ENSEMBLE("reset")
  ok(PRINTED:find("/ens reset confirm", 1, true) ~= nil, "/ens reset asks for confirm")
  ok(type(Ensemble_OnAddonCompartmentClick) == "function" and type(Ensemble_OnAddonCompartmentEnter) == "function"
    and type(Ensemble_OnAddonCompartmentLeave) == "function", "compartment globals exist")
  -- Chat prefix (D): the emblem as a text-height icon, then "Ensemble:" in white.
  PRINTED = ""
  ns63:Print("hello")
  ok(PRINTED == "|TInterface\\AddOns\\Ensemble\\Media\\LogoMark:0|t |cffffffffEnsemble:|r hello\n", "chat prefix: logo icon, white Ensemble:")
  ok(slurp(ADDON_DIR .. "/Media/LogoMark.tga") ~= nil, "the chat icon's texture ships in the folder")
  -- Window header: white name, subtitle underneath (where the slogan was).
  ns63.UI:Show("composition"); RunTimers()
  ok(ns63.UI.titleText:GetText() == "Ensemble" and ns63.UI.titleText._color and ns63.UI.titleText._color[1] > 0.9
    and ns63.UI.titleText._color[3] > 0.9, "window title: Ensemble in white")
  local sacc, scol = ns63.UI.Kit.C.accent, ns63.UI.subtitleText._color
  ok(ns63.UI.subtitleText:GetText() == "A Mythic+ Companion" and scol and scol[1] == sacc[1] and scol[2] == sacc[2] and scol[3] == sacc[3],
    "window subtitle: A Mythic+ Companion in the accent color")
  -- Minimap tooltip: name in white, subtitle in the accent, then the actions unchanged.
  local lines = {}
  local oldAdd, oldOwner, oldShow = GameTooltip.AddLine, GameTooltip.SetOwner, GameTooltip.Show
  GameTooltip.AddLine = function(_, t, r, g, b) lines[#lines + 1] = { t = t, r = r, g = g, b = b } end
  GameTooltip.SetOwner = function() end
  GameTooltip.Show = function() end
  ns63.UI.minimapButton._scripts.OnEnter(ns63.UI.minimapButton)
  ok(lines[1] and lines[1].t == "Ensemble" and lines[1].r == 1 and lines[1].g == 1 and lines[1].b == 1, "minimap tooltip: Ensemble in white")
  local acc = ns63.UI.Kit.C.accent
  ok(lines[2] and lines[2].t == "A Mythic+ Companion" and lines[2].r == acc[1] and lines[2].b == acc[3], "minimap tooltip: subtitle in the accent blue")
  ok(lines[3] and lines[3].t == "Left-click: toggle   Right-click: settings   Drag: move" and #lines == 3, "minimap tooltip: actions unchanged")
  GameTooltip.AddLine, GameTooltip.SetOwner, GameTooltip.Show = oldAdd, oldOwner, oldShow
  ns63.UI:Hide()
  -- Party posts: the [Ensemble] tag in both chat styles, plain text (no icons or colors).
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  local r = ns63.Analysis:Analyze({ { specID = 250 } }, "TempleOfSethraliss", ns63.db.settings)
  for _, style in ipairs({ "full", "short" }) do
    ns63.db.settings.chatStyle = style
    local gl = ns63.UI:GapsLines(r)
    local plain = true
    for _, l in ipairs(gl) do if l:find("|T", 1, true) or l:find("|c", 1, true) then plain = false end end
    ok(gl[1] and gl[1]:find("^%[Ensemble%] ") and plain, "gaps post (" .. style .. "): [Ensemble], plain text")
  end
  ns63.db.settings.chatStyle = "full"
  -- Bug reports claim only errors from the Ensemble folder itself.
  local OP = ns63.Report.OurPath
  ok(OP("Interface/AddOns/Ensemble/UI.lua:120: attempt to index nil") and OP("Interface\\AddOns\\Ensemble\\Core.lua:5")
    and OP("[string \"@Interface/AddOns/Ensemble/UI.lua\"]:9") and OP("Ensemble/UI.lua:3"), "our error paths recognized")
  ok(not OP("Interface/AddOns/RemixEnsemble/Core.lua:4") and not OP("Interface/AddOns/EnsembleTracker/x.lua:1")
    and not OP("Interface/AddOns/Ensembles/x.lua:1"), "another addon's folder with Ensemble in its name isn't ours")
  -- No old name anywhere in the shipped addon.
  local shipped = { "Ensemble.toc", "LICENSE.txt" }
  for _, f in ipairs(FILES) do shipped[#shipped + 1] = f end
  for _, f in ipairs(shipped) do
    local src = slurp(ADDON_DIR .. "/" .. f) or ""
    local low = src:lower()
    ok(not low:find("keystone command", 1, true) and not low:find("keystonecommand", 1, true)
      and not src:find("/kc[^%w]") and not src:find("[KC]", 1, true) and not src:find("KC1", 1, true)
      and not src:find("Command the key", 1, true), "no old name in " .. f)
  end
end

-- 64. Dungeon tab: "Open boss cards" opens the boss window on the dungeon the tab shows. On
-- Auto the tab follows detection (the dungeon you're in, else your listing, else your key); a
-- hand pick holds until the detected dungeon changes, like the Composition picker.
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  OWNED_KEY, OWNED_LEVEL, LISTING, INSTANCE, ACTIVE_CHALLENGE = 249, 12, nil, nil, nil   -- Kings' Rest +12
  local ns64 = boot()
  local UI64, BW64 = ns64.UI, ns64.BossWindow
  ns64.BossCards.state = { killed = {} }   -- not inside a dungeon
  -- 1.8.0: the picker says "auto" and its hover text why (the level control took the note's room).
  local function note()
    local pick = UI64.pp.dungeonBtn
    return (pick.text:GetText():find("auto|r$") and "auto / " or "") .. tostring(pick.tooltip)
  end
  UI64:Show("dungeons"); RunTimers()
  local btn = UI64.pp.bossBtn
  ok(btn and btn.text:GetText() == "Open boss cards" and btn.tooltip and btn.tooltip:find("this dungeon's cards", 1, true),
    "Dungeon tab has an Open boss cards button")
  ok(UI64.primerKey == "KingsRest" and note():find("auto / Auto: your key +12.", 1, true), "Auto: the tab starts on your key: " .. note())
  btn:Click(); RunTimers()
  ok(BW64:IsShown() and BW64.title:GetText():find("The Golden Serpent", 1, true), "opens the detected dungeon's first boss card")
  BW64:Hide(true)
  -- Detection changes while on Auto: a listing beats the key, the zone beats both.
  LISTING = "Temple of Sethraliss (Mythic Keystone)"; UI64:QueueRefresh(); RunTimers()
  ok(UI64.primerKey == "TempleOfSethraliss" and note():find("your listing", 1, true), "Auto follows a new listing")
  INSTANCE = { "Ruby Life Pools", "party" }; UI64:QueueRefresh(); RunTimers()
  ok(UI64.primerKey == "RubyLifePools" and note():find("you're in it", 1, true), "Auto follows the dungeon you're in")
  btn:Click(); RunTimers()
  ok(BW64:IsShown() and BW64.title:GetText():find("Melidrussa", 1, true), "the button opens the followed dungeon")
  BW64:Hide(true)
  INSTANCE, LISTING = nil, nil; UI64:QueueRefresh(); RunTimers()
  ok(UI64.primerKey == "KingsRest", "leaving the dungeon and delisting: back to your key")
  -- A hand pick holds while detection stays the same, and the button follows it.
  UI64:SetPrimerPick("TempleOfSethraliss"); RunTimers()
  ok(UI64.primerKey == "TempleOfSethraliss" and not note():find("Auto", 1, true), "hand pick shown (no Auto note)")
  UI64:QueueRefresh(); RunTimers()
  ok(UI64.primerKey == "TempleOfSethraliss", "the hand pick holds while detection is unchanged")
  btn:Click(); RunTimers()
  ok(BW64:IsShown() and BW64.title:GetText():find("Adderis and Aspix", 1, true), "opens the dungeon picked on the tab")
  btn:Click(); RunTimers()
  ok(BW64:IsShown(), "a second click keeps the window open")
  BW64:Hide(true)
  -- Detection changes: the hand pick ends and the tab follows again.
  OWNED_KEY, OWNED_LEVEL = 588, 10; UI64:QueueRefresh(); RunTimers()   -- a new key: Altar of Fangs
  ok(UI64.primerPick == nil and UI64.primerKey == "AltarOfFangs", "a new key ends the hand pick")
  -- The menu: Auto first (naming what it follows), then every dungeon.
  local items
  local oldShow = UI64.ShowMenu
  UI64.ShowMenu = function(_, _, it) items = it end
  UI64.pp.dungeonBtn:Click()
  UI64.ShowMenu = oldShow
  ok(items and items[1].text:find("Auto: Altar of Fangs", 1, true) and items[1].selected and #items == 1 + #ns64.Dungeons.order,
    "menu: Auto (selected, names the detected dungeon) plus every dungeon")
  items[3].onClick(); RunTimers()
  ok(UI64.primerPick ~= nil and UI64.primerKey == UI64.primerPick, "picking from the menu sets a hand pick")
  UI64.pp.dungeonBtn:Click()
  -- (menu rebuilt; choose Auto again)
  UI64:SetPrimerPick(nil); RunTimers()
  ok(UI64.primerPick == nil and UI64.primerKey == "AltarOfFangs", "Auto goes back to detection")
  -- Nothing detected: the last dungeon shown stays.
  OWNED_KEY, OWNED_LEVEL = nil, nil; UI64:QueueRefresh(); RunTimers()
  ok(UI64.primerKey == "AltarOfFangs", "nothing detected: the tab keeps the last dungeon")
  -- A hand pick on Composition's planner counts, after the zone and listing.
  ns64:SetManualDungeon("DenOfNalorakk", false); UI64:QueueRefresh(); RunTimers()
  ok(UI64.primerKey == "DenOfNalorakk" and note():find("your Composition pick", 1, true), "Auto follows a Composition hand pick")
  ns64:SetManualDungeon("AUTO", false)
  -- "Auto dungeon" off in Settings: no detection, the tab keeps what it shows.
  OWNED_KEY = 249; ns64.db.settings.liveAutoDungeon = false; UI64:QueueRefresh(); RunTimers()
  ok(UI64.primerKey == "DenOfNalorakk" and UI64:PrimerDetected() == nil, "auto dungeon off: your key isn't followed, the tab keeps what it shows")
  ns64.db.settings.liveAutoDungeon = true
  OWNED_KEY, OWNED_LEVEL = nil, nil
  UI64:Hide()
end

-- 65. Issues #12 and #13: the journal answers only for the selected instance; verify WARNs on
-- an empty read; the party re-run note only outside an instance.
do
  -- Like the client (October 18, build 70448): encounter reads return nothing until
  -- EJ_SelectInstance(jid) has selected that journal instance.
  local selected, selects = 0, {}
  local function installJournal()
    EJ_GetCurrentInstance = function() return selected end
    EJ_SelectInstance = function(j) selects[#selects + 1] = j; selected = j end
  end
  EJ_GetEncounterInfoByIndex = function(n, jid)
    if jid ~= 1322 or selected ~= 1322 then return nil end
    local bosses = { { "Rav'i", 10 }, { "The Writhing Coil", 20 }, { "Zul'jan", 30 } }
    local b = bosses[n]; if not b then return nil end
    return b[1], "", 9000 + n, b[2], nil, nil, 3300 + n
  end
  local SECTIONS = { [10] = { title = "Hydrastrike", spellID = 1111 }, [20] = { title = "Death Rattle", spellID = 3333 } }
  C_EncounterJournal = { GetSectionInfo = function(id) return SECTIONS[id] end,
    GetInstanceForGameMap = function(map) return map == 2993 and 1322 or 0 end }
  EJ_SelectInstance, EJ_GetCurrentInstance, EncounterJournal = nil, nil, nil
  EnsembleDB = nil
  local ns65 = boot()
  local BC65 = ns65.BossCards
  -- No EJ_SelectInstance (an older or changed client): reads are empty and not cached.
  ok(next(BC65:JournalSpells("AltarOfFangs")) == nil, "#12: without a selection the journal reads no abilities")
  ok(BC65:EncounterIDs("AltarOfFangs") == nil, "#12: without a selection no encounter IDs (names stay the fallback)")
  -- The select call appears: the next read works, so the empty read wasn't cached.
  installJournal()
  local js = BC65:JournalSpells("AltarOfFangs")
  ok(js.Hydrastrike and js.Hydrastrike.id == 1111 and js["Death Rattle"], "#12: abilities read after selecting the instance")
  ok(selects[1] == 1322, "#12: EJ_SelectInstance called with the dungeon's journal ID")
  local ids = BC65:EncounterIDs("AltarOfFangs")
  ok(ids and ids.byName.ravi == 1 and ids.byID[3303] == 3, "#12: encounter IDs read after selecting the instance")
  ok(BC65:IndexForEncounter("AltarOfFangs", 3302, "Unknown") == 2, "#12: a boss kill matches by journal ID")
  -- Cached once read: no further selects.
  local n0 = #selects
  BC65:JournalSpells("AltarOfFangs"); BC65:EncounterIDs("AltarOfFangs")
  ok(#selects == n0, "#12: a successful read is cached")
  -- Journal window open on another dungeon: its selection is put back after our read.
  EnsembleDB = nil
  local ns65b = boot()
  EncounterJournal = { IsShown = function() return true end }
  selected, selects = 1311, {}
  ok(ns65b.BossCards:JournalSpells("AltarOfFangs").Hydrastrike ~= nil, "#12: read works with the journal open")
  ok(selects[1] == 1322 and selects[2] == 1311 and selected == 1311, "#12: the open journal's selection is restored")
  -- Journal window hidden: no restore (the window selects its own instance when opened).
  EncounterJournal = { IsShown = function() return false end }
  selected, selects = 1311, {}
  ns65b.BossCards:EncounterIDs("AltarOfFangs")
  ok(#selects == 1 and selected == 1322, "#12: hidden journal: selection not restored")
  -- Already selected: no select call; a failing select is contained.
  EnsembleDB = nil
  local ns65c = boot()
  selected, selects = 1322, {}
  ok(ns65c.BossCards:JournalSpells("AltarOfFangs").Hydrastrike ~= nil and #selects == 0, "#12: no select when already on that instance")
  EnsembleDB = nil
  local ns65d = boot()
  selected = 0
  EJ_SelectInstance = function() error("client error") end
  ok(next(ns65d.BossCards:JournalSpells("AltarOfFangs")) == nil and ns65d.BossCards:EncounterIDs("AltarOfFangs") == nil,
    "#12: a failing select is contained and reads empty")
  local okW = pcall(function() return ns65d.BossCards:WithJournalInstance(1322, function() error("read failed") end) end)
  ok(okW, "#12: an error inside a read is contained")

  -- #13: /ens verify. The dungeon here is Altar of Fangs; its journal is found.
  local BCv = ns65d.BossCards
  local realCur = BCv.CurrentDungeon
  BCv.CurrentDungeon = function() return "AltarOfFangs" end
  EJ_SelectInstance = nil
  local vtx = ns65d.Verify:Build()
  ok(vtx:find("[WARN] EJ_SelectInstance missing", 1, true), "#13: missing EJ_SelectInstance is a WARN")
  ok(vtx:find("[WARN] Altar of Fangs: 0 boss abilities from the journal (journal 1322 found but read empty)", 1, true),
    "#13: a found journal with no abilities is a WARN")
  ok(vtx:find("[WARN] journal bosses here: 0, cards: ", 1, true) and vtx:find("journal 1322 found but read empty", 1, true),
    "#13: a found journal with no bosses is a WARN")
  installJournal(); selected = 0
  vtx = ns65d.Verify:Build()
  ok(vtx:find("[OK] EJ_SelectInstance present", 1, true), "#13: EJ_SelectInstance present is OK")
  ok(vtx:find("[OK] Altar of Fangs: 2 boss abilities from the journal", 1, true), "#13: abilities read: OK")
  ok(vtx:find("[OK] journal bosses here: 3, cards: ", 1, true), "#13: bosses read: OK")
  -- No journal at all for the dungeon stays INFO.
  C_EncounterJournal.GetInstanceForGameMap = function() return 0 end
  EnsembleDB = nil
  local ns65e = boot()
  ns65e.BossCards.CurrentDungeon = function() return "AltarOfFangs" end
  vtx = ns65e.Verify:Build()
  ok(vtx:find("[INFO] Altar of Fangs: 0 boss abilities from the journal;", 1, true) and not vtx:find("journal bosses here", 1, true),
    "#13: no journal found stays INFO")
  C_EncounterJournal.GetInstanceForGameMap = function(map) return map == 2993 and 1322 or 0 end
  BCv.CurrentDungeon = realCur

  -- #13: the party re-run note only outside an instance.
  issecretvalue = function() return false end
  IsInInstance = function() return false end
  ok(ns65d.Verify:Build():find("[SKIP] party units inside a key: not in an instance, not checked", 1, true), "#13: the not-checked line outside an instance")
  IsInInstance = function() return true, "party" end
  ok(not ns65d.Verify:Build():find("party units inside a key: not in an instance", 1, true), "#13: no such line inside an instance")
  IsInInstance = function() error("client error") end
  ok(ns65d.Verify:Build():find("party units inside a key: not in an instance", 1, true), "#13: a failing IsInInstance keeps the line")
  issecretvalue, IsInInstance = nil, nil

  -- /ens verify season: bosses listed after selecting; an empty read is named, not silent.
  local stubInstance = DUNGEON_MAPS[588][3]
  DUNGEON_MAPS[588][3] = 2993
  EnsembleDB = nil
  local ns65f = boot()
  selected = 0
  local season = ns65f.Verify:BuildSeason()
  ok(season:find("boss 1: Rav'i", 1, true) and season:find("Hydrastrike=1111", 1, true), "#12: season dump reads bosses after selecting")
  EJ_SelectInstance = nil; selected = 0
  season = ns65f.Verify:BuildSeason()
  ok(season:find("(journal 1322 found but lists no bosses", 1, true) and not season:find("boss 1: Rav'i", 1, true),
    "#12: season dump names a found but empty journal")
  DUNGEON_MAPS[588][3] = stubInstance
  EJ_GetInstanceForMap, EJ_GetEncounterInfoByIndex, C_EncounterJournal, C_Map = nil, nil, nil, nil
  EJ_SelectInstance, EJ_GetCurrentInstance, EncounterJournal = nil, nil, nil
end

-- 66. Review fixes before 1.3.2 (R1-R11, October 19)
do
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = l.pool[i]:GetText() end return table.concat(t, "\n") end
  EnsembleDB = nil
  local ns66 = boot()
  local UI66, V66 = ns66.UI, ns66.Verify
  -- R1: no player name in /ens verify.
  local NF = V66.IsNameField
  ok(NF("name") and NF("leaderName") and NF("fullName") and not NF("specName") and not NF("className")
    and not NF("classFilename") and not NF("activityName"), "R1: name fields recognized, spec and class names kept")
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
             party1 = { guid = "A", name = "Ann", class = "SHAMAN", role = "HEALER" } }
  INSPECT_CACHE.A = 264
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  APPLICANTS = { [7] = { { name = "Secretname-Realm", class = "SHAMAN", role = "DAMAGER", spec = 262, score = 2900 } },
                 [8] = { { name = "Other-Realm", class = "MAGE", role = "DAMAGER", spec = 63, score = 2500 } } }
  UI66:Show("composition"); RunTimers(); RunTimers()
  local vt = V66:Build()
  ok(vt:find("first applicant returns: <name> | SHAMAN", 1, true) and not vt:find("Secretname", 1, true),
    "R1: verify shows the applicant's data without their name")
  -- R2: previewing an applicant leaves the real group as the last group checked.
  ns66.db.settings.compMode = "auto"; ns66.db.settings.compApplicants = "panel"
  UI66:SetTab("composition"); RunTimers()
  local real = #(UI66.cp.lastMembers or {})
  UI66.cp.preview = 7; UI66:Refresh(); RunTimers()
  ok(UI66.previewWas ~= nil and #UI66.cp.lastMembers == real and UI66.cp.lastAnalysis.filled == real,
    "R2: lastMembers / lastAnalysis stay the real group during a preview (" .. real .. ")")
  local okR, rep = pcall(ns66.Report.Build, ns66.Report)
  ok(okR and not tostring(rep):find("Elemental Shaman", 1, true), "R2: /ens report's group doesn't include the previewed applicant")
  UI66.cp.preview = nil
  -- R5: the NONE tag doesn't double the fold marker.
  ok(UI66.READY_TAG.none == "|cff9499a8NONE|r", "R5: NONE tag without a dash")
  ns66.db.settings.compMode = "planner"
  for s, id in ipairs({ 73, 0, 0, 0, 0 }) do ns66.db.currentComp[s] = id end
  ns66:SetManualDungeon("AltarOfFangs"); UI66:SetTab("composition"); RunTimers()
  UI66:ExpandAll(); RunTimers()
  local an = dump(UI66.cp.ready)
  ok(an:find("NONE|r", 1, true) and not an:find("- |r|cff9499a8-  NONE", 1, true) and not an:find("+ |cff9499a8-  NONE", 1, true),
    "R5: no \"- -  NONE\" or \"+ -  NONE\" rows")
  -- R4: one reason per need: "covers Interrupt for A, B", never the same words twice.
  local groups = ns66.Analysis:SuggestClasses({ [1] = { specID = 73 } }, ns66.SLOT_ROLES, "MurderRow", ns66.db.settings, 4)
  local checked, repeated, merged = 0, 0, 0
  for _, g in ipairs(groups) do for _, c in ipairs(g.classes) do
    local heads = {}
    for _, reason in ipairs(c.reasons) do
      checked = checked + 1
      local head = reason:match("^(covers [^|]- for )") or reason:match("^(backs up [^|]- for )")
      if head then
        if heads[head] then repeated = repeated + 1 end
        heads[head] = true
        if reason:find(", |H", 1, true) then merged = merged + 1 end
      end
      local _, n = reason:gsub("covers Interrupt for", "")
      if n > 1 then repeated = repeated + 1 end
    end
  end end
  ok(checked > 0 and repeated == 0 and merged > 0, string.format("R4: reasons merged by need (%d reasons, %d merged, %d repeats)", checked, merged, repeated))
  -- R4: merging drops nothing: every cast a single-cast reason named is still named.
  local function casts(list)
    local n = 0
    for _, reason in ipairs(list) do local _, k = reason:gsub("|Haddon:Ensemble:", ""); n = n + k end
    return n
  end
  local anyClass = groups[1] and groups[1].classes[1]
  ok(anyClass and casts(anyClass.reasons) > 0, "R4: merged reasons keep their cast links")
  -- R6: an ability named like its need isn't preceded by the same words.
  local _, evals = ns66.ApplicantFit:ForLiveGroup()
  local slotR = ns66.Analysis:Analyze({ { specID = 262 }, { specID = 73 } }, "KingsRest", ns66.db.settings)
  local _, tip = UI66:SlotBadges(slotR, 1)
  ok(tip:find("Bloodlust / Heroism", 1, true) and not tip:find("Bloodlust / Heroism: Bloodlust", 1, true), "R6: slot tooltip says Bloodlust once")
  ns66.db.settings.compMode = "auto"; UI66:SetTab("applicants"); RunTimers()
  UI66.ap.selected = 7; UI66:Refresh(); RunTimers()
  local det = dump(UI66.ap.detail)
  ok(det:find("Bloodlust / Heroism", 1, true) and not det:find("Bloodlust / Heroism: |H", 1, true), "R6: applicant brings Bloodlust once")
  -- R7: "GOOD FIT   51 / 100", not "fit 51 / 100".
  ok(det:find(" / 100", 1, true) and not det:find("   fit %d+ / 100"), "R7: fit line says FIT once")
  -- R8: the link tooltip for an unknown spell has no developer instructions.
  local lines = {}
  local oldAdd, oldSet = GameTooltip.AddLine, GameTooltip.SetText
  GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
  GameTooltip.SetText = function(_, t) lines[#lines + 1] = t end
  local content = UI66.ap.detail.content
  content._scripts.OnHyperlinkEnter(content, "addon:Ensemble:a:0:utility:Mystery Spell")
  GameTooltip.AddLine, GameTooltip.SetText = oldAdd, oldSet
  local tipText = table.concat(lines, "\n")
  ok(tipText:find("Mystery Spell", 1, true) and not tipText:find(".lua", 1, true), "R8: no file names in the link tooltip")
  -- R9: tour text (1.6.0: the Plan step says what happens when chat is blocked, and no longer
  -- claims the game blocks addon chat inside a key, which is unconfirmed).
  local steps = ns66.Tour.STEPS
  ok(steps[1].text:find("the dungeon you're in", 1, true) and steps[4].text:find("copy window", 1, true)
    and not steps[4].text:find("during a key", 1, true) and not steps[4].text:find("may block", 1, true),
    "R9: tour says Auto's sources and what happens when chat is blocked, without the unconfirmed claim")
  -- R10: the Blizzard Options panel names every settings section.
  Settings = { RegisterCanvasLayoutCategory = function() return {} end, RegisterAddOnCategory = function() end }
  UI66.blizzCategory = nil
  UI66:RegisterBlizzardOptions()
  local body
  for _, fr in ipairs(ALLFRAMES) do if type(fr._text) == "string" and fr._text:find("Every setting is in", 1, true) then body = fr._text end end
  local allNamed = body ~= nil
  for _, sec in ipairs(UI66.SETTINGS_SECTIONS) do if not (body and body:find(sec.label, 1, true)) then allNamed = false end end
  ok(allNamed, "R10: Options panel lists every settings section")
  Settings = nil
  -- R11: boss window footer: a gap between the left and right buttons at the smallest width.
  local BW = ns66.BossWindow
  ns66.db.settings.bossWindow.showAll = false
  BW.view = { dk = "KingsRest" }; BW:Show(); RunTimers()
  local function w(b) return rawget(b, "_w") end
  local leftEnd = 4 + w(BW.roleBtn) + 2 + w(BW.smaller) + w(BW.bigger)
  local rightStart = (BW.MIN_W - 2) - 18 - w(BW.post) - 2 - w(BW.edit)
  ok(w(BW.roleBtn) == 92 and rightStart - leftEnd >= 4, string.format("R11: footer gap at the minimum width (%d px)", rightStart - leftEnd))
  BW:Hide(true)
  UI66:Hide()
  ROSTER, LISTING = {}, nil
  APPLICANTS = { [7] = { { name = "Applicant-Realm", class = "SHAMAN", role = "HEALER", spec = 264, score = 2900 } } }
end

-- 67. Issue #16: layout at 125% text in the smallest window (October 20)
do
  EnsembleDB = nil
  local ns67 = boot()
  local UI67 = ns67.UI
  CURRENT_AFFIXES = { 10, 147 }
  OWNED_KEY, OWNED_LEVEL = 588, 12
  ns67.db.settings.compMode = "planner"
  for s2, id in ipairs({ 581, 0, 0, 0, 0 }) do ns67.db.currentComp[s2] = id end
  UI67:Show("composition"); RunTimers()
  -- A stand-in for the client's text measuring: visible characters x font size x 0.6.
  local function measure(self)
    local t = tostring(rawget(self, "_text") or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "  ")
    return #t * (rawget(self, "_fontSize") or 12) * 0.6
  end
  local function installMeasure() for _, fr in ipairs(ALLFRAMES) do rawset(fr, "GetUnboundedStringWidth", measure) end end
  UI67:SetTab("plan"); RunTimers()
  UI67:SetTab("settings"); RunTimers()
  UI67:SetTab("composition"); RunTimers()
  installMeasure()
  UI67:SetTextSize(125); RunTimers()
  local FP = UI67.FontPx
  local function size(fs) return rawget(fs, "_fontSize") end
  local post = UI67.pl.postPlanBtn.text
  ok(size(post) == 12 and measure(post) <= 110, "fit: \"Post everything\" steps down to fit its 122px button at 125% (" .. tostring(size(post)) .. ")")
  ok(size(UI67.cp.saveBtn.text) == FP(12), "fit: a short label keeps the player's text size")
  local clear = UI67.cp.slotRows[1].clear.text
  ok(size(clear) >= 12 and size(clear) < FP(12) and measure(clear) <= 8, "fit: the slot's x fits its 20px button")
  ok(size(UI67.cp.copyLiveBtn.text) >= 12 and measure(UI67.cp.copyLiveBtn.text) <= 80, "fit: \"Copy party\" fits")
  ok(UI67.cp.dungeonBtn.tooltip == "Auto: your keystone (+12).", "dungeon picker: where it came from on hover")
  local chip = UI67.cp.chips[1]
  ok(chip and rawget(chip.text, "cmFit") == nil and size(chip.text) == FP(11), "chips aren't fitted (they size themselves to the label)")
  UI67:SetTextSize(100); RunTimers()
  ok(size(post) == 12 and size(UI67.cp.saveBtn.text) == 12, "fit: back at 100% every label is at its design size")
  UI67:SetTextSize(80); RunTimers()
  ok(size(post) == FP(12) and FP(12) < 12, "fit: at 80% labels follow the smaller text")
  UI67:SetTextSize(125); RunTimers()
  -- Slots: the two lines hang from the row, not the icon; the row fits both at 125%.
  local row = UI67.cp.slotRows[1]
  local np, sp = row.name._points[1], row.sub._points[1]
  ok(np[1] == "TOPLEFT" and np[2] == row and sp[1] == "BOTTOMLEFT" and sp[2] == row, "slots: name and sub anchored to the row")
  ok(row._h == FP(13) + FP(11) + 14, "slots: row height fits both lines (" .. tostring(row._h) .. ")")
  ok(row.role.cmFit ~= nil, "slots: role label fitted")
  ok(row.name:GetText():find("Veng Demon Hunter", 1, true) and row.tip:find("^Vengeance Demon Hunter\n"),
    "slots: short spec name, full name in the tooltip")
  -- Settings and the Needs header.
  local gf, lockFull, lockShort
  for _, fr in ipairs(ALLFRAMES) do
    local t = rawget(fr, "_text")
    if t == "Groups you could join" then gf = fr end
    if type(t) == "string" and t:find("^Lock window %(") then lockFull = true end
    if t == "Lock window" then lockShort = true end
  end
  ok(gf and gf._point[2] == 320, "Settings > Group Finder: right column at x 320")
  ok(lockShort and not lockFull, "Settings > Appearance: \"Lock window\", details in the tooltip")
  local ep = UI67.cp.expandBtn._point
  ok(ep[1] == "RIGHT" and ep[2] == UI67.cp.collapseBtn and ep[4] == -6, "Needs header: gap between Expand all and Collapse all")
  -- The boss window and the applicant panel draw over the main window, under the addon's pop-ups.
  local BW67 = ns67.BossWindow
  BW67:Open("AltarOfFangs"); RunTimers()
  local main = UI67.frame
  local function over(f)
    return f:GetFrameStrata() == main:GetFrameStrata() and f:GetFrameLevel() >= main:GetFrameLevel() + 100
  end
  ok(main:GetFrameStrata() == "HIGH" and over(BW67.frame), "boss window draws over the main window")
  UI67:BuildFinderPanel()
  ok(over(UI67.fp), "applicant panel draws over the main window")
  UI67:ShowSources()
  ok(UI67.sources:GetFrameStrata() == "DIALOG", "the addon's pop-ups stay above both (DIALOG)")
  BW67:Hide(true); UI67.sources:Hide()
  UI67:SetTextSize(100); UI67:Hide()
  OWNED_KEY, OWNED_LEVEL = nil, nil
  CURRENT_AFFIXES = {}
end

-- 68. Small cleanups (October 24): Addon Compartment tooltip, R15 deferred inspect clear,
-- clipping at a word, "Your assignments" naming each ability once, the compare column, the
-- dead boss-card renderer and wiki callout gone.
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 71, role = "DAMAGER" } }
  local ns68 = boot()
  local UI68 = ns68.UI
  -- Addon Compartment tooltip: same header as the minimap tooltip, then its own actions.
  local lines = {}
  local oldAdd, oldOwner, oldShow = GameTooltip.AddLine, GameTooltip.SetOwner, GameTooltip.Show
  GameTooltip.AddLine = function(_, t, r, g, b) lines[#lines + 1] = { t = t, r = r, g = g, b = b } end
  GameTooltip.SetOwner = function() end
  GameTooltip.Show = function() end
  Ensemble_OnAddonCompartmentEnter(nil, UIParent)
  GameTooltip.AddLine, GameTooltip.SetOwner, GameTooltip.Show = oldAdd, oldOwner, oldShow
  local acc = UI68.Kit.C.accent
  ok(lines[1] and lines[1].t == "Ensemble" and lines[1].r == 1 and lines[1].g == 1 and lines[1].b == 1, "compartment tooltip: Ensemble in white")
  ok(lines[2] and lines[2].t == "A Mythic+ Companion" and lines[2].r == acc[1] and lines[2].g == acc[2] and lines[2].b == acc[3],
    "compartment tooltip: subtitle in the accent color")
  ok(lines[3] and lines[3].t == "Left-click: toggle window" and lines[4] and lines[4].t == "Right-click: settings" and #lines == 4,
    "compartment tooltip: actions unchanged")
  -- R15: our own inspect is cleared on the next frame, after every INSPECT_READY handler read it.
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 71, role = "DAMAGER" },
             party1 = { guid = "Q1", name = "Quin", class = "MAGE", role = "DAMAGER" } }
  INSPECT_CACHE = {}
  NOTIFIED = {}
  UI68:Show("composition"); RunTimers()
  local trk
  for _, fr in ipairs(ALLFRAMES) do if fr._events.INSPECT_READY then trk = fr end end
  local cleared = 0
  local oldClear = ClearInspectPlayer
  ClearInspectPlayer = function() cleared = cleared + 1 end
  ok(#NOTIFIED >= 1, "R15: an inspect was requested")
  INSPECT_CACHE.Q1 = 62
  trk._scripts.OnEvent(trk, "INSPECT_READY", "Q1")
  ok(cleared == 0, "R15: not cleared inside the INSPECT_READY handler")
  local secondRead = GetInspectSpecialization("party1")
  ok(secondRead == 62, "R15: a second addon's handler after ours can still read")
  RunTimers()
  ok(cleared == 1, "R15: cleared on the next frame")
  -- A new inspect of ours started before the next frame: the clear is skipped.
  ROSTER.party2 = { guid = "Q2", name = "Ria", class = "PRIEST", role = "HEALER" }
  ROSTER.party3 = { guid = "Q3", name = "Sol", class = "ROGUE", role = "DAMAGER" }
  for _ = 1, 3 do trk._scripts.OnEvent(trk, "GROUP_ROSTER_UPDATE") end
  RunTimers()
  cleared = 0
  local pendingGuid = ROSTER[NOTIFIED[#NOTIFIED]] and ROSTER[NOTIFIED[#NOTIFIED]].guid
  INSPECT_CACHE[pendingGuid or "Q2"] = 256
  trk._scripts.OnEvent(trk, "INSPECT_READY", pendingGuid or "Q2")
  local nb = #NOTIFIED
  ns68.Tracker:ProcessInspectQueue()   -- the next inspect starts before the deferred clear runs
  local started = #NOTIFIED > nb
  RunTimers()
  ok(started and cleared == 0, "R15: a new inspect isn't canceled by the deferred clear")
  ClearInspectPlayer = oldClear
  UI68:Hide()
  -- Util.Clip: at the last space that fits, never inside a UTF-8 character.
  local Clip = ns68.Util.Clip
  ok(Clip("short", 10) == "short", "Clip: short text unchanged")
  ok(Clip("Ikuzz at 50% if you go there first", 20) == "Ikuzz at 50% if you", "Clip: at a word")
  local accented = string.rep("a", 9) .. "\195\169" .. "tude"   -- 9 a's, then e-acute (2 bytes)
  local c = Clip(accented, 10)
  ok(c == string.rep("a", 9), "Clip: never splits a UTF-8 character (" .. #c .. " bytes)")
  local WT = ns68.Walkthrough
  ns68.db.lust = { MurderRow = { { at = "b1" } } }
  WT:SetLustNote("MurderRow", 1, string.rep("word ", 30))
  local note = ns68.db.lust.MurderRow[1].note
  ok(note and #note <= 80 and not note:find(" $") and note:sub(-4) == "word", "Bloodlust note cut at a word: " .. tostring(note and #note))
  -- "Your assignments": an ability is named once after the casts it answers.
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 71, role = "DAMAGER" } }
  CURRENT_AFFIXES = { 158, 10, 9, 147 }
  ns68 = boot()
  UI68 = ns68.UI
  ns68.Affixes:Refresh()
  ns68.state.keyLevelOverride = 17
  ns68.db.currentComp = { 581, 264, 266, 62, 71 }
  ns68:SetManualDungeon("DenOfNalorakk")
  UI68:Show("plan"); RunTimers()
  local kickLine
  for i = 1, UI68.pl.mine.used do
    local t = UI68.pl.mine.pool[i]:GetText() or ""
    if t:find("Kick:", 1, true) then kickLine = t end
  end
  local _, pummels = (kickLine or ""):gsub("Pummel", "")
  local _, casts = (kickLine or ""):gsub(";", "")
  ok(kickLine and pummels == 1 and casts >= 1, "Your assignments: Pummel named once after " .. (casts + 1) .. " casts")
  UI68:Hide()
  CURRENT_AFFIXES = {}
  ns68.state.keyLevelOverride = nil
  -- The compare view's labels sit in their own column (no space padding).
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
  }
  INSPECT_CACHE = { H = 256 }
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  APPLICANTS = {
    [1] = { { name = "Shamy", class = "SHAMAN", role = "DAMAGER", spec = 263, score = 2700, ilvl = 640 } },
    [2] = { { name = "Stabby", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3100, ilvl = 650 } },
  }
  UI68:Show("applicants"); RunTimers()
  UI68:TogglePin(1); UI68:TogglePin(2); RunTimers()
  local det = UI68.ap.detail
  local label, value
  for i = 1, det.used do
    local fs = det.pool[i]
    local t = fs:GetText() or ""
    if t:find("M+ rating", 1, true) then label = fs end
    if t:find("^A 2700") then value = fs end
  end
  ok(label and value and not label:GetText():find("  ", 1, true), "compare: label and values are separate lines")
  ok(label and value and label._point[5] == value._point[5] and value._point[4] > label._point[4] + 50,
    "compare: values start at a fixed column on the label's row")
  UI68:Hide()
  ROSTER, LISTING, APPLICANTS = {}, nil, {}
  -- Dead code and the dead wiki callout are gone.
  ok(UI68.RenderBossCards == nil, "the old boss-card renderer is gone")
  local wf = io.open(ADDON_DIR .. "/../tools/make_wiki.py", "r")
  local wiki = wf and wf:read("*a") or ""
  if wf then wf:close() end
  ok(wiki ~= "" and not wiki:find("Your route, pull by pull", 1, true) and not wiki:find("Mythic Dungeon Tools", 1, true),
    "wiki: the Mythic Dungeon Tools route callout is gone")
end

-- 69. The Blinding Vale's default Bloodlust follows the first boss (October 24, the author):
-- Ikuzz first -> on Ikuzz "at 50%"; the Trinity first -> on the Trinity "after the first
-- garden". Marker, Plan line, boss window and party post all agree; a saved plan stays put.
do
  EnsembleDB = nil
  local ns69 = boot()
  local WT, BC, BW = ns69.Walkthrough, ns69.BossCards, ns69.BossWindow
  local dk = "TheBlindingVale"
  local bosses = BC:Bosses(dk)
  ok(bosses[1].name == "Lightblossom Trinity" and bosses[2].name == "Ikuzz the Light Hunter", "Vale data order: Trinity 1, Ikuzz 2")
  local function check(firstIdx, note, label)
    local uses, custom = WT:Lust(dk)
    ok(not custom and uses[1].at == "b" .. firstIdx and uses[1].note == note, label .. ": default lust 1 on " .. bosses[firstIdx].name)
    -- Walkthrough marker on the first boss step.
    local marked
    for _, st in ipairs(WT:Build(dk).steps) do
      if st.kind == "boss" and #WT:LustAt(dk, st) > 0 and not marked then marked = st end
    end
    ok(marked and marked.boss == firstIdx and marked.pos == 1, label .. ": walkthrough marker on the first boss")
    -- Plan / Dungeon tab line, party post, boss window.
    ok(WT:LustText(dk, uses[1]) == bosses[firstIdx].name .. " (" .. note .. ")", label .. ": Plan line names that boss and its note")
    local chat = WT:LustChat(dk)
    ok(chat and chat:find("^Lust: " .. bosses[firstIdx].name:gsub("%p", "%%%0") .. " %(" .. note:gsub("%p", "%%%0") .. "%)"),
      label .. ": party post starts on that boss: " .. tostring(chat))
    local rows = BW:LustRows(dk, "b" .. firstIdx)
    local other = BW:LustRows(dk, "b" .. (3 - firstIdx))
    ok(#rows == 1 and rows[1].text == "Bloodlust: " .. note and #other == 0, label .. ": boss window shows it on that boss only")
  end
  check(1, "after the first garden", "Trinity first")
  BC:MoveBoss(dk, 2, -1)
  check(2, "at 50%", "Ikuzz first")
  -- The rest of the plan is unchanged (Ruia at 40%, Ziekket if it's back).
  local uses = WT:Lust(dk)
  ok(#uses == 3 and uses[2].at == "b3" and uses[2].note == "at 40%" and uses[3].at == "b4", "the later defaults stay on Ruia and Ziekket")
  ok(ns69.db.lust == nil or ns69.db.lust[dk] == nil, "showing the default saves nothing")
  -- A saved plan stays where the player put it when the order changes.
  WT:SetLustNote(dk, 1, "my note")
  local own = ns69.db.lust[dk]
  ok(own[1].at == "b2" and own[1].note == "my note", "editing copies the resolved default (Ikuzz)")
  BC:MoveBoss(dk, 1, -1)   -- Trinity first again
  uses = WT:Lust(dk)
  local onIkuzz
  for _, u in ipairs(uses) do if u.at == "b2" and u.note == "my note" then onIkuzz = true end end
  ok(onIkuzz and select(2, WT:Lust(dk)) == true, "a saved plan doesn't move with the order")
  WT:ResetLust(dk)
  ok(WT:Lust(dk)[1].at == "b1" and WT:Lust(dk)[1].note == "after the first garden", "reset: back to the default, on the first boss")
  -- Data-driven: dungeons without an order choice keep their defaults as written.
  local ao = WT:Lust("AltarOfFangs")
  ok(ao[1].at == "b1" and ao[1].note == "on pull" and ao[2].at == "b3", "fixed-order dungeons unchanged")
  -- Every default note entry names a real boss.
  local badNotes = {}
  for dk2, list in pairs(ns69.Dungeons.LUST) do
    for _, u in ipairs(list) do
      for bi in pairs(u.notes or {}) do if not BC:Bosses(dk2)[bi] then badNotes[#badNotes + 1] = dk2 .. ":" .. tostring(bi) end end
      if u.notes then ok(BC:OrderGroup(dk2, tonumber(u.at:match("%d+"))) ~= nil, dk2 .. ": per-boss notes only inside an order group") end
    end
  end
  ok(#badNotes == 0, "per-boss notes name real bosses: " .. table.concat(badNotes, ","))
  ns69.db.bossOrder = {}
end

-- 70. Fill group, the planner (1.4.0): rating model, levels, filters, musts, the solid-source
-- rule, choosing the group, pending invites, the pool gap line, timing at 4 open slots.
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING = "Den of Nalorakk (Mythic Keystone)"
  APPLICANT_STATUS = {}
  local ns70 = boot()
  local FG, H70 = ns70.FillGroup, ns70.Dungeons.HEURISTICS
  local function plan(apps, level)
    APPLICANTS = apps
    ns70.state.keyLevelOverride = level
    ns70.Tracker:Rescan()
    ns70.ApplicantFit.ClearCache(); FG.ClearCache()
    return FG:Current()
  end
  local function names(list) local t = {} for _, ev in ipairs(list or {}) do t[#t + 1] = ev.members[1].name end return table.concat(t, ",") end
  local BASE = {
    [1] = { { name = "Bralia", class = "PALADIN", role = "HEALER", spec = 65, score = 3464, ilvl = 328 } },
    [2] = { { name = "Bramok", class = "SHAMAN", role = "DAMAGER", spec = 262, score = 3390, ilvl = 324 } },
    [3] = { { name = "Kelor", class = "MONK", role = "DAMAGER", spec = 269, score = 3429, ilvl = 326 } },
    [4] = { { name = "Doriah", class = "PRIEST", role = "DAMAGER", spec = 258, score = 3453, ilvl = 325 } },
    [5] = { { name = "Faren", class = "DEMONHUNTER", role = "DAMAGER", spec = 577, score = 3461, ilvl = 325 } },
    [6] = { { name = "Lumira", class = "PRIEST", role = "HEALER", spec = 257, score = 2950, ilvl = 320 } },
    [7] = { { name = "Darik", class = "MAGE", role = "DAMAGER", spec = 63, score = 3500, ilvl = 300 } },
  }
  local function with(extra)
    local t = {}
    for k, v in pairs(BASE) do t[k] = v end
    for k, v in pairs(extra or {}) do t[k] = v ~= false and v or nil end
    return t
  end

  -- Rating model (Midnight Season 2 calculators) and "Suggested for the key" (two levels below).
  ok(FG.RatingForLevel(5) == 1720 and FG.RatingForLevel(7) == 2080 and FG.RatingForLevel(12) == 2920
    and FG.RatingForLevel(16) == 3400 and FG.RatingForLevel(18) == 3640 and FG.RatingForLevel(20) == 3880,
    "rating model reproduces the published anchors")
  local want = { [7] = 1700, [8] = 1800, [9] = 2050, [10] = 2200, [11] = 2300, [12] = 2550, [13] = 2650, [14] = 2900,
    [15] = 3000, [16] = 3150, [17] = 3250, [18] = 3400, [20] = 3600 }
  local bad = {}
  for L, v in pairs(want) do if FG:SuggestedRating(L) ~= v then bad[#bad + 1] = L .. "=" .. tostring(FG:SuggestedRating(L)) end end
  ok(#bad == 0 and FG:SuggestedRating(6) == nil and FG:SuggestedRating(nil) == nil, "suggested rating: the agreed table, off up to +6 " .. table.concat(bad, " "))
  ok(FG:SuggestedItemLevel(12) == 300 and FG:SuggestedItemLevel(6) == nil, "suggested item level: end-of-run reward two levels below, from the game")
  local oldReward = C_MythicPlus.GetRewardLevelForDifficultyLevel
  C_MythicPlus.GetRewardLevelForDifficultyLevel = nil
  local v, why = FG:SuggestedItemLevel(12)
  ok(v == 311 and why == "table", "no reward API: the season's table (#18, 1.5.1)")
  C_MythicPlus.GetRewardLevelForDifficultyLevel = function() error("boom") end
  ok(FG:SuggestedItemLevel(12) == 311, "reward API error: the table, no Lua error")
  -- The game answers 0 for the end of run (12.1.5, #18): the table, two levels below the key,
  -- capped at +10's loot (311), off up to +6.
  C_MythicPlus.GetRewardLevelForDifficultyLevel = function() return 318, 0 end
  local tv = {}
  for L = 6, 20 do tv[#tv + 1] = tostring(FG:SuggestedItemLevel(L)) end
  ok(table.concat(tv, ",") == "nil,302,305,305,308,308,311,311,311,311,311,311,311,311,311",
    "suggested item level from the table: +7 302 ... +12 and up 311, off up to +6 (" .. table.concat(tv, ",") .. ")")
  ok(select(2, FG:SuggestedItemLevel(14)) == "table" and FG:Filters(ns70.db.settings, 14).ilvl.on and FG:Filters(ns70.db.settings, 14).ilvl.value == 311,
    "the filter is in force from the table")
  C_MythicPlus.GetRewardLevelForDifficultyLevel = oldReward
  ok(select(2, FG:SuggestedItemLevel(12)) == "game", "a value from the game wins over the table")

  -- Levels.
  local s = ns70.db.settings
  ok(FG:Level(s, 2) == "relaxed" and FG:Level(s, 6) == "relaxed" and FG:Level(s, 7) == "standard" and FG:Level(s, 11) == "standard"
    and FG:Level(s, 12) == "strict" and FG:Level(s, 20) == "strict", "Match the key level: Relaxed to +6, Standard +7 to +11, Strict from +12")
  local lv, auto, unknown = FG:Level(s, nil)
  ok(lv == "standard" and auto and unknown, "no key level: Standard, said so")
  s.fill.level = "relaxed"; ok(FG:Level(s, 20) == "relaxed", "a fixed level ignores the key"); s.fill.level = "auto"
  local LF = FG.LevelFails
  ok(LF("relaxed", "missing", "critical") and not LF("relaxed", "missing", "high")
    and LF("standard", "missing", "high") and not LF("standard", "missing", "medium") and not LF("standard", "thin", "critical")
    and LF("strict", "missing", "medium") and not LF("strict", "missing", "low") and LF("strict", "thin", "high")
    and not LF("strict", "thin", "medium"), "level thresholds as agreed")

  -- Filters and their sources.
  local f = FG:Filters(s, 17)
  ok(f.rating.on and f.rating.value == 3250 and f.ilvl.on and f.ilvl.value == 305 and f.leaver and f.noData, "filters: suggested for +17")
  f = FG:Filters(s, 5)
  ok(not f.rating.on and f.rating.why == "off up to +6" and not f.ilvl.on, "filters: off up to +6")
  ok(not FG:Filters(s, nil).rating.on and FG:Filters(s, nil).rating.why == "key level unknown", "filters: key level unknown")
  s.fill.rating.source, s.fill.ilvl.source = "listing", "listing"
  LISTING_MIN_RATING, LISTING_MIN_ILVL = 2800, nil
  f = FG:Filters(s, 17)
  ok(f.rating.on and f.rating.value == 2800 and not f.ilvl.on and f.ilvl.why == "your listing sets none", "filters: from my listing")
  s.fill.rating.source, s.fill.rating.value = "custom", 3100
  ok(FG:Filters(s, 17).rating.value == 3100, "filters: custom value")
  s.fill.rating.on = false
  ok(not FG:Filters(s, 17).rating.on, "filters: a filter can be turned off")
  s.fill.rating = { on = true, source = "suggested", value = 2500 }; s.fill.ilvl.source = "suggested"
  LISTING_MIN_RATING = nil
  f = FG:Filters(s, 17)
  local FM = FG.FilterMember
  ok(FM({ score = 3300, itemLevel = 320 }, f) == nil, "a player above both minimums passes")
  ok(FM({ score = 2950, itemLevel = 320 }, f) == "M+ rating 2950 (needs 3250)", "rating below: skipped with the reason")
  ok(FM({ score = 3300, itemLevel = 300 }, f) == "item level 300 (needs 305)", "item level below: skipped")
  ok(FM({ score = 3300, itemLevel = 320, isLeaver = true }, f) == "has the game's leaver flag", "leaver flag: skipped")
  ok(FM({ score = nil, itemLevel = 320 }, f) == "no M+ rating from the game", "missing data fails a filter")
  s.fill.skipNoData = false
  ok(FM({ score = nil, itemLevel = 320 }, FG:Filters(s, 17)) == nil, "missing data allowed when that switch is off")
  s.fill.skipNoData = true
  s.fill.skipLeavers = false
  ok(FM({ score = 3300, itemLevel = 320, isLeaver = true }, FG:Filters(s, 17)) == nil, "leavers allowed when that switch is off")
  s.fill.skipLeavers = true
  ok(FG.FilterApplication({ members = { { name = "A", score = 3300, itemLevel = 320 }, { name = "B", score = 3000, itemLevel = 320 } } }, f)
    == "B: M+ rating 3000 (needs 3250)", "a premade is all-or-nothing, the failing member named")

  -- Solid sources: optional talents count (the author's call), pets, conditional, long cooldowns,
  -- unconfirmed and fallbacks don't.
  local SS = FG.SolidSource
  ok(SS({ name = "x" }) and SS({ talent = true }) and SS({ talent = true, core = true }) and not SS({ long = true })
    and not SS({ pet = true }) and not SS({ conditional = "x" }) and not SS({ verify = true }) and not SS({ fallback = true }),
    "solid sources: talents yes; pets, conditional, long CD, unconfirmed, fallback no")

  -- Musts: Bloodlust plus the boss cards' needs; low severity unticked.
  local bn = FG:BossNeeds("DenOfNalorakk")
  local ids = {}
  for _, e in ipairs(bn) do ids[#ids + 1] = e.req.id .. (e.default and "" or "-") end
  ok(table.concat(ids, ",") == "DN_TOXIC_SPORES,DN_WINTERS_SHROUD,DN_GLACIAL_TORMENT,DN_FREEDOM", "Den of Nalorakk: 4 boss needs " .. table.concat(ids, ","))
  local va = FG:BossNeeds("VoidscarArena")
  ok(#va == 2 and va[1].req.id == "VA_HULKING_CLAW" and va[1].default, "Voidscar Arena: 2 boss needs, Hulking Claw's Poison ticked")   -- 1.7.2 added it
  ok(va[2].req.id == "VA_FREEDOM" and va[2].req.severity == "low" and not va[2].default, "Voidscar Arena's low freedom need starts unticked")
  local m = FG:Musts("DenOfNalorakk")
  ok(m.lust and #m.reqs == 4 and not m.custom, "musts default: Bloodlust and the 4 boss needs")
  local lbl, where
  for _, row in ipairs(m.rows) do if row.req.id == "DN_FREEDOM" then lbl, where = FG:MustLabel(row) end end
  ok(lbl == "Freedom (root/snare removal)" and where == "Rimeshatter, Sentinel of Winter", "a must names the boss's own cast: " .. tostring(where))
  local other = FG:OtherNeeds("DenOfNalorakk")
  local curse
  for _, q in ipairs(other) do if q.need == "dispel_curse" then curse = q end end
  ok(curse and #other > 0, "the dungeon's other needs can be added")
  FG:SetMust("DenOfNalorakk", "DN_FREEDOM", false)
  FG:SetMust("DenOfNalorakk", curse.id, true)
  FG:SetMust("DenOfNalorakk", "lust", false)
  m = FG:Musts("DenOfNalorakk")
  local has = {}
  for _, q in ipairs(m.reqs) do has[q.id] = true end
  ok(not m.lust and not has.DN_FREEDOM and has[curse.id] and m.custom and #m.reqs == 4, "musts: untick, add and Bloodlust saved")
  ok(ns70.db.fillMusts.DenOfNalorakk.on.DN_FREEDOM == false and ns70.db.fillMusts.DenOfNalorakk.lust == false, "saved per dungeon, only the differences")
  ok(FG:Musts("MurderRow").lust and not FG:Musts("MurderRow").custom, "other dungeons keep their defaults")
  FG:ResetMusts("DenOfNalorakk")
  ok(FG:Musts("DenOfNalorakk").lust and #FG:Musts("DenOfNalorakk").reqs == 4 and ns70.db.fillMusts.DenOfNalorakk == nil, "Reset needs: the dungeon's defaults again")

  -- A group passes at Standard (+10): the highest total of the groups that pass, never a partial.
  local p = plan(with({ [8] = { { name = "Oakra", class = "DRUID", role = "HEALER", spec = 105, score = 3300, ilvl = 320 } } }), 10)
  ok(p and p.status == "ready" and p.level == "standard" and #p.picks == 4, "Standard at +10: a full group passes")
  local roles = {}
  for _, ev in ipairs(p.picks) do roles[#roles + 1] = ev.roles[1] end
  ok(table.concat(roles, ",") == "HEALER,DAMAGER,DAMAGER,DAMAGER", "the plan fills the open slots exactly (tank is you)")
  ok(p.judge.pass and #p.judge.mustRows == 5 and p.sig:find("^DenOfNalorakk:"), "judged with every must; a signature for the click")
  ok(FG:ButtonText(p) == "Fill group (4)", "button: Fill group (4)")
  ok(p.runnerUp and p.runnerUp.out and p.runnerUp.inn and p.runnerUp.diff >= 0, "the next best group is named")
  local best = 0
  for _, ev in ipairs(p.picks) do best = best + ev.score end
  ok(best == p.total, "the plan's total is the sum of its pick ratings")
  ok(names(p.skipped):find("Lumira") == nil, "+10: Lumira's 2950 passes the 2200 minimum")

  -- Strict at +17: the filters skip, the fallback battle rez is thin, nothing is invited.
  p = plan(BASE, 17)
  ok(p.status == "none" and p.level == "strict" and #p.picks == 0, "Strict at +17: no group passes, no partial plan")
  local sk = {}
  for _, x in ipairs(p.skipped) do sk[x.ev.members[1].name] = x.reason end
  ok(sk.Lumira == "M+ rating 2950 (needs 3250)" and sk.Darik == "item level 300 (needs 305)", "skipped with their reasons")
  ok(p.closest and p.closest.judge.fails[1] and p.closest.judge.fails[1].label == "Battle resurrection (only a fallback)",
    "closest group: only Intercession, which Strict doesn't take")
  -- 1.4.1 review (R4): at Strict a fallback can't count, so it's a pool gap with who could bring it.
  -- 1.5.1: the band summarizes the closest group; who could bring it moves to the panel's row.
  ok(p.blocking == "Closest group: short of 1 - passes Standard", "what's stopping it: " .. tostring(p.blocking))
  ok(p.poolGaps[1] and FG.JoinOr(p.poolGaps[1].coverers) == "Death Knight, Druid or Warlock", "the pool gap still names who could bring it")
  -- Intercession passes Standard as a thin battle rez (no DK, Druid or Warlock in the group).
  p = plan(BASE, 10)
  local thinBrez
  for _, t in ipairs(p.judge and p.judge.thin or {}) do if t:find("Battle resurrection", 1, true) then thinBrez = true end end
  ok(p.status == "ready" and thinBrez and names(p.picks):find("Bralia"), "Standard: Intercession counts as a thin battle rez")

  -- The pool gap line: nobody applying brings Bloodlust.
  p = plan({ [1] = BASE[1], [3] = BASE[3], [4] = BASE[4], [5] = BASE[5] }, 10)
  ok(p.status == "none" and p.poolGaps[1] and p.poolGaps[1].label == "Bloodlust" and p.poolGaps[1].must, "pool gap: Bloodlust, a must")
  local cov = table.concat(p.poolGaps[1].coverers, ",")
  ok(cov:find("Shaman") and cov:find("Mage") and cov:find("Evoker") and cov:find("Hunter"), "who could bring it: " .. cov)
  ok(p.blocking == "Closest group: short of 2 (1 is a must)" and p.closest.mustMissing and not p.closest.passesAt,
    "the band says the closest group is short of a must (1.5.1): " .. tostring(p.blocking))
  -- Not enough applicants.
  p = plan({ [1] = BASE[1], [2] = BASE[2] }, 10)
  ok(p.status == "short" and p.blocking == "Waiting for applicants: 2 DPS", "too few applicants: " .. tostring(p.blocking))
  -- Pending invites count toward the group.
  APPLICANT_STATUS = { [2] = "invited" }
  p = plan(with({ [8] = { { name = "Oakra", class = "DRUID", role = "HEALER", spec = 105, score = 3300, ilvl = 320 } } }), 10)
  ok(#p.pending == 1 and p.pending[1].applicantID == 2 and p.slots == 3 and #p.picks == 3 and not names(p.picks):find("Bramok"),
    "a pending invite holds its slot and counts toward the group")
  APPLICANT_STATUS = {}
  -- The leaver flag (the 17th applicant return).
  local lv8 = { [8] = { { name = "Oakra", class = "DRUID", role = "HEALER", spec = 105, score = 3300, ilvl = 320, leaver = true } } }
  p = plan(with(lv8), 10)
  local leaverSkipped
  for _, x in ipairs(p.skipped) do if x.ev.members[1].name == "Oakra" then leaverSkipped = x.reason end end
  ok(ns70.Tracker.applicants[#ns70.Tracker.applicants].isLeaver ~= nil and leaverSkipped == "has the game's leaver flag",
    "leaver flag read and skipped")

  -- Timing: 4 open slots, a full pool (10 healers, 20 DPS) with you as DPS: tank, healer and
  -- 2 DPS open, the worst case.
  ROSTER = { player = { guid = "P", name = "Faelan", class = "MAGE", spec = 63, role = "DAMAGER" } }
  local big, id = {}, 100
  local tanks = { { "WARRIOR", 73 }, { "PALADIN", 66 }, { "DRUID", 104 }, { "DEATHKNIGHT", 250 }, { "MONK", 268 }, { "DEMONHUNTER", 581 } }
  local heals = { { "PALADIN", 65 }, { "DRUID", 105 }, { "PRIEST", 256 }, { "SHAMAN", 264 }, { "MONK", 270 }, { "EVOKER", 1468 } }
  local dps = { { "SHAMAN", 262 }, { "HUNTER", 254 }, { "ROGUE", 259 }, { "WARLOCK", 265 }, { "DEATHKNIGHT", 251 }, { "MONK", 269 },
    { "PRIEST", 258 }, { "EVOKER", 1467 }, { "DRUID", 102 }, { "WARRIOR", 72 } }
  for i = 1, 10 do id = id + 1; local t = tanks[(i - 1) % #tanks + 1]; big[id] = { { name = "T" .. i, class = t[1], role = "TANK", spec = t[2], score = 3000 + i, ilvl = 320 } } end
  for i = 1, 10 do id = id + 1; local t = heals[(i - 1) % #heals + 1]; big[id] = { { name = "H" .. i, class = t[1], role = "HEALER", spec = t[2], score = 3000 + i, ilvl = 320 } } end
  for i = 1, 20 do id = id + 1; local t = dps[(i - 1) % #dps + 1]; big[id] = { { name = "D" .. i, class = t[1], role = "DAMAGER", spec = t[2], score = 3000 + i, ilvl = 320 } } end
  APPLICANTS = big
  ns70.state.keyLevelOverride = 10
  ns70.Tracker:Rescan(); ns70.ApplicantFit.ClearCache(); FG.ClearCache()
  local ctx, evals = ns70.ApplicantFit:ForLiveGroup()
  local t0 = os.clock()
  p = FG:Plan(ctx, evals)
  local ms = (os.clock() - t0) * 1000
  -- 2,048 groups since 1.8.0 (8 x 8 x 28 = 1,792 before): the cut to 8 per role now keeps everyone
  -- the kept ones can't stand in for, here two more players.
  ok(p.status == "ready" and p.leaves <= 2048 and p.checked <= H70.FILL_MAX_FULL_CHECKS,
    string.format("4 open slots, 40 applicants: %s, %d groups, %d full checks", p.status, p.leaves, p.checked))
  FG.lastTiming = { ms = ms, leaves = p.leaves, checked = p.checked }
  print(string.format("  (timing) Fill group plan at 4 open slots, 40 applicants: %.1f ms, %d groups counted, %d full analyses", ms, p.leaves, p.checked))
  ok(ms < 5000, "the worst case plans in reasonable time here (" .. math.floor(ms) .. " ms)")
  APPLICANTS, LISTING, ROSTER = {}, nil, {}
  ns70.state.keyLevelOverride = nil
  ns70.Tracker:Rescan()
end

-- 71. Fill group in the interface and the invite flow (1.4.0): the band, IN PLAN / SKIPPED,
-- the Fill plan, the click (re-plan, unchanged group only, the pause), one click for every
-- invite or one per click once the game shows it takes only one, the blocked event, the tab
-- dot, Auto-fill (arming, the wait, the sound), the docked panel turning into the plan, the
-- pop-up, Settings > Fill group, saved-data cleaning, /ens verify.
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING = "Den of Nalorakk (Mythic Keystone)"
  APPLICANT_STATUS = {}
  APPLICANTS = {
    [1] = { { name = "Bralia", class = "PALADIN", role = "HEALER", spec = 65, score = 3464, ilvl = 328 } },
    [2] = { { name = "Bramok", class = "SHAMAN", role = "DAMAGER", spec = 262, score = 3390, ilvl = 324 } },
    [3] = { { name = "Kelor", class = "MONK", role = "DAMAGER", spec = 269, score = 3429, ilvl = 326 } },
    [4] = { { name = "Doriah", class = "PRIEST", role = "DAMAGER", spec = 258, score = 3453, ilvl = 325 } },
    [5] = { { name = "Faren", class = "DEMONHUNTER", role = "DAMAGER", spec = 577, score = 3461, ilvl = 325 } },
    [6] = { { name = "Lumira", class = "PRIEST", role = "HEALER", spec = 257, noScore = true, ilvl = 320 } },
    [8] = { { name = "Oakra", class = "DRUID", role = "HEALER", spec = 105, score = 3300, ilvl = 320 } },
  }
  BUILD = "70448"
  GetBuildInfo = function() return "12.1.5", BUILD, "Oct 1 2026", 120105 end
  SOUNDKIT = { READY_CHECK = 8960 }
  SOUNDS = {}
  PlaySound = function(id) SOUNDS[#SOUNDS + 1] = id end
  local invited = {}
  C_LFGList.InviteApplicant = function(id) invited[#invited + 1] = id end
  local ns71 = boot()
  local UI71, FG = ns71.UI, ns71.FillGroup
  ns71.state.keyLevelOverride = 10
  NOW = 1000
  UI71:Show("applicants"); RunTimers()
  local ap = UI71.ap
  local plan = ap.plan
  ok(plan and plan.status == "ready" and ap.band:IsShown(), "hosting: the Fill group band shows, a group passes")
  ok(ap.band.title:GetText():find("Full group ready", 1, true) and ap.band.fill.text:GetText() == "Fill group (4)", "band: ready, Fill group (4)")
  ok(ap.band.fill.glowOn == true and ap.band.fill.glow:IsShown() and (rawget(ap.band.fill.glowAnim, "_played") or 0) >= 1,
    "the button's glow breathes while a plan passes")
  ok(not ap.band.fill:IsEnabled(), "the button waits a moment after the plan changes")
  NOW = NOW + 2
  RunTimers(); UI71:Refresh()
  ok(ap.band.fill:IsEnabled(), "then it can be clicked")
  ok(ap.context:GetText():find("Pool covers what Standard asks for", 1, true), "context line: the pool check")   -- 1.8.0: names the level
  local top
  for _, pt in ipairs(rawget(ap.sf, "_points") or {}) do if pt[1] == "TOPLEFT" then top = pt end end
  ok(top and top[3] == -(8 + 56 + 6 + 20), "the cards start under the band and the line kept free for \"+ 2 new\"")
  -- Cards: IN PLAN with an accent edge; SKIPPED dimmed with the reason.
  local inPlanN, skippedCard = 0, nil
  for _, c in ipairs(ap.cards) do
    if c:IsShown() and c.chip:IsShown() then
      if c.chip.text:GetText() == "IN PLAN" then inPlanN = inPlanN + 1 end
      if c.chip.text:GetText() == "SKIPPED" then skippedCard = c end
    end
  end
  ok(inPlanN == 4, "four cards marked IN PLAN")
  ok(skippedCard and skippedCard:GetAlpha() < 1 and skippedCard.headline:GetText():find("Skipped: no M+ rating from the game", 1, true),
    "a skipped applicant stays on the list, dimmed, with the reason")
  -- The band opens the Fill plan.
  ap.band:Click(); RunTimers()
  local function detail() local t = {} for i = 1, ap.detail.used do t[#t + 1] = ap.detail.pool[i]:GetText() end return table.concat(t, "\n") end
  ok(ap.detailTitle:GetText() == "FILL PLAN" and detail():find("4 players, invited together with one click", 1, true)
    and detail():find("WHY THIS GROUP", 1, true) and detail():find("(you)", 1, true) and detail():find("SKIPPED (1)", 1, true)
    and detail():find("Ensemble only invites when you click.", 1, true), "Fill plan: the group, why, who was skipped, the invite rule")
  ap.cards[1]:Click(); RunTimers()
  ok(ap.detailTitle:GetText() == "APPLICANT FIT", "clicking a card goes back to Applicant fit")

  -- The click: one click sends every invite (first fill on this build).
  local sig = ap.plan.sig
  ok(FG:InviteMode() == "all", "first fill on a build: one click for the whole plan")
  PRINTED = ""
  ap.band.fill:Click()
  ok(#invited == 4 and FG.lastFill.sent == 4 and PRINTED:find("Invited 4 of 4 players.", 1, true), "Fill group: four invites from one click")
  ok(FG:LastFillText():find("4 of 4 invites sent", 1, true), "the last fill is recorded for /ens verify")
  -- The game took only the first one: from now on, one per click on this build.
  APPLICANT_STATUS = { [invited[1]] = "invited" }
  RunTimers()
  ok(FG.lastFill.confirmed == 1 and FG.lastFill.stuck == 3 and FG:InviteMode() == "one" and ns71.db.fillInvite.build == "70448",
    "only 1 of 4 taken: invite one per click on this build")
  ok(FG:LastFillText():find("3 not taken", 1, true), "verify line says how many weren't taken")
  ns71.Tracker:Rescan(); ns71.ApplicantFit.ClearCache(); FG.ClearCache()
  NOW = NOW + 2
  local p2 = FG:Current()
  ok(#p2.pending == 1 and FG:ButtonText(p2) == "Invite next (2 of 4)", "button: Invite next (2 of 4)")
  invited = {}
  FG:Fill(p2.sig)
  ok(#invited == 1, "one invite per click")
  -- A new game build tests again.
  BUILD = "70500"
  ok(FG:InviteMode() == "all", "a new game build: one click for everything again")
  BUILD = "70448"
  -- The click re-plans and invites only the group shown; never right after a change.
  APPLICANT_STATUS = {}
  ns71.Tracker:Rescan(); ns71.ApplicantFit.ClearCache(); FG.ClearCache()
  ns71.db.fillInvite = nil
  invited = {}
  local ok1, msg1 = FG:Fill("DenOfNalorakk:9,99")
  ok(not ok1 and msg1:find("The group changed", 1, true) and #invited == 0, "a changed group isn't invited")
  local cur = FG:Current()
  FG.planChangedAt = NOW
  local ok2, msg2 = FG:Fill(cur.sig)
  ok(not ok2 and msg2:find("just changed", 1, true) and #invited == 0, "no invite in the pause after a change")
  NOW = NOW + 2
  -- An error on the second invite: stop there, and one per click from now on.
  local calls = 0
  C_LFGList.InviteApplicant = function(id) calls = calls + 1; if calls == 2 then error("blocked") end; invited[#invited + 1] = id end
  FG:Fill(cur.sig)
  ok(#invited == 1 and FG.lastFill.errors[1] and FG:InviteMode() == "one", "an error on the second invite: one per click")
  -- The game's blocked event naming Ensemble during a fill does the same.
  ns71.db.fillInvite = nil
  C_LFGList.InviteApplicant = function(id) invited[#invited + 1] = id end
  APPLICANT_STATUS = {}
  ns71.Tracker:Rescan(); ns71.ApplicantFit.ClearCache(); FG.ClearCache()
  NOW = NOW + 2
  cur = FG:Current()
  NOW = NOW + 2
  FG:Fill(cur.sig)
  local bw
  for _, fr in ipairs(ALLFRAMES) do if fr._events.ADDON_ACTION_BLOCKED then bw = fr end end
  bw._scripts.OnEvent(bw, "ADDON_ACTION_BLOCKED", "OtherAddon", "Foo")
  ok(FG:InviteMode() == "all", "another addon's blocked event changes nothing")
  bw._scripts.OnEvent(bw, "ADDON_ACTION_BLOCKED", "Ensemble", "InviteApplicant()")
  ok(FG:InviteMode() == "one" and FG.lastFill.blocked == "InviteApplicant()", "blocked during a fill: one per click")
  ns71.db.fillInvite = nil
  -- Not the leader: no invites.
  ROSTER.party1 = { guid = "Q", name = "Mia", class = "MAGE", spec = 63, role = "DAMAGER" }
  local oldLead = UnitIsGroupLeader
  UnitIsGroupLeader = function() return false end
  local can, why = FG:CanInvite({ status = "ready", picks = {}, pending = {} })
  ok(not can and why:find("leader", 1, true), "only the leader (or an assistant) can fill")
  UnitIsGroupLeader = oldLead
  ROSTER.party1 = nil
  APPLICANT_STATUS = {}
  ns71.Tracker:Rescan(); ns71.ApplicantFit.ClearCache(); FG.ClearCache()

  -- Auto-fill: armed per listing; the wait; the sound; told once per group.
  ns71.db.settings.fill.autoArm = true
  LISTING = nil; UI71:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE")
  LISTING = "Den of Nalorakk (Mythic Keystone)"; UI71:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE")
  ok(FG.armed and ns71.Tracker:IsHeldBy("autofill"), "a new listing arms Auto-fill (setting on), and it keeps the data fresh")
  ns71.Tracker:Rescan(); ns71.ApplicantFit.ClearCache(); FG.ClearCache()
  local alerts = {}
  ns71:On("FILL_ALERT", function(p) alerts[#alerts + 1] = p or false end)
  SOUNDS = {}
  FG.notifiedSig, FG.pendingSig = nil, nil
  FG:CheckAutoFill()
  ok(FG.pendingSig and #alerts == 0 and #SOUNDS == 0, "Auto-fill waits before telling you")
  RunTimers()
  ok(FG.notifiedSig and alerts[#alerts] and alerts[#alerts].status == "ready" and SOUNDS[1] == 8960, "then: the sound and the alert")
  local sig1 = FG.notifiedSig
  FG:CheckAutoFill(); RunTimers()
  ok(#SOUNDS == 1, "the same group isn't announced twice")
  -- The tab dot while you're on another tab.
  UI71:SetTab("dungeons"); RunTimers()
  ok(UI71.tabButtons.applicants.dot:IsShown(), "a dot on the Applicants tab while a group passes")
  UI71:SetTab("applicants"); RunTimers()
  ok(not UI71.tabButtons.applicants.dot:IsShown(), "no dot on the Applicants tab itself")
  -- The docked panel turns into the plan (C) while the Group Finder is open.
  PVEFrame:Show()
  UI71:UpdateFinderPanel(); RunTimers()
  local fp = UI71.fp
  ok(fp and fp.planView:IsShown() and fp.planView.title:GetText():find("Full group ready", 1, true)
    and fp.planView.fill.text:GetText() == "Fill group (4)" and not fp.rows[1]:IsShown(), "the docked panel shows the plan")
  ok(fp.planView.side:GetText():find("Musts: Bloodlust", 1, true), "with the musts and the level")
  local pts = rawget(fp.planView, "_points") or {}
  local lastTop
  for _, pt in ipairs(pts) do if pt[1] == "TOPLEFT" then lastTop = pt end end
  ok(lastTop and lastTop[2] == 0 and lastTop[3] == 0 and fp.planView.enter and (rawget(fp.planView.enter, "_played") or 0) >= 1,
    "the plan slides in (the animation plays) and ends in place")
  fp.planView.back:Click(); RunTimers()
  ok(not fp.planView:IsShown(), "Back to list shows the applicants again")
  UI71.fpListFor = nil
  UI71:QueueFinderRefresh(); RunTimers()
  ok(fp.planView:IsShown(), "the plan is back for a new alert")
  -- The pop-up: window and Group Finder both closed.
  PVEFrame:Hide(); UI71:Hide()
  UI71:UpdateFillPopup()
  local pop = UI71.fillPopup
  ok(pop and pop:IsShown() and pop.title:GetText():find("Full group ready", 1, true) and pop.fill.text:GetText() == "Fill group (4)",
    "window and Group Finder closed: the pop-up")
  pop.close:Click()
  ok(not pop:IsShown(), "x hides it until a different group passes")
  UI71.fillPopupDismissed = nil
  ns71.db.settings.fill.popup = false
  UI71:UpdateFillPopup()
  ok(not pop:IsShown(), "no pop-up when that's turned off")
  ns71.db.settings.fill.popup = true
  UI71:UpdateFillPopup()
  ok(pop:IsShown(), "pop-up on again")
  UI71:Show("applicants"); RunTimers()
  ok(not pop:IsShown(), "opening the window hides the pop-up")
  -- The plan stops passing: the alert ends by itself.
  local saved = APPLICANTS
  APPLICANTS = { [1] = saved[1] }
  ns71.Tracker:Rescan(); ns71.ApplicantFit.ClearCache(); FG.ClearCache()
  FG:CheckAutoFill(); RunTimers()
  ok(FG.notifiedSig == nil and alerts[#alerts] == false, "no group passes any more: the alert goes away")
  APPLICANTS = saved
  -- The listing ends: Auto-fill turns off.
  LISTING = nil; UI71:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE")
  ok(not FG.armed and not ns71.Tracker:IsHeldBy("autofill"), "listing gone: Auto-fill off")
  LISTING = "Den of Nalorakk (Mythic Keystone)"; UI71:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE")
  ns71.Tracker:Rescan()

  -- Settings > Fill group.
  UI71:OpenSettings("fill"); RunTimers()
  ok(UI71.settingsFrames.fill:IsShown() and UI71.settingsNav.fill, "Settings has a Fill group section")
  local order = {}
  for _, sec in ipairs(UI71.SETTINGS_SECTIONS) do order[#order + 1] = sec.key end
  -- 1.5.0: Saved players follows Fill group.
  ok(table.concat(order, ","):find("finder,fill,players,chat", 1, true), "between Group Finder and Party chat (then Saved players)")
  local rows = UI71.fillMustRows
  ok(rows[1].check.label:GetText():find("^Bloodlust") and UI71.fillMustsPick.text:GetText():find("Den of Nalorakk", 1, true),
    "musts for the key being run, Bloodlust first")
  local freedomRow
  for _, r in ipairs(rows) do if r.check:IsShown() and r.check.label:GetText():find("Rimeshatter", 1, true) then freedomRow = r end end
  ok(freedomRow and freedomRow.get() == true, "boss needs ticked by default, with the boss's cast")
  freedomRow.check:Click(); RunTimers()
  ok(ns71.db.fillMusts.DenOfNalorakk.on.DN_FREEDOM == false, "unticking saves for this dungeon")
  ns71.FillGroup:ResetMusts("DenOfNalorakk"); RunTimers()
  local fr = UI71.fillFilterRows.rating
  ok(fr.src.text:GetText() == "Suggested for the key" and fr.note:GetText():find("In force for +10: 2200", 1, true), "rating filter: suggested, the value for the key")
  ns71.db.settings.fill.rating.source = "custom"; ns71.db.settings.fill.rating.value = 3000
  UI71:RefreshSettings()
  ok(fr.val:GetText() == "3000" and fr.src.text:GetText() == "Custom", "a custom minimum")
  UI71:ResetSettingsSection("fill")
  ok(ns71.db.settings.fill.rating.source == "suggested" and ns71.db.settings.fill.autoArm == false, "Reset section puts Fill group back")
  UI71:Hide()

  -- /ens verify: the Fill group section.
  local report = ns71.Verify:Build()
  ok(report:find("== Fill group ==", 1, true) and report:find("reward item level for +10: end of run 300", 1, true)
    and report:find("leaver flag (17th applicant return) readable", 1, true) and report:find("plan now: ready", 1, true),
    "verify: reward API, leaver flag, the plan")
  ok(report:find("invites sent", 1, true), "verify: the last fill")

  -- Saved data: bad musts and settings are cleaned.
  EnsembleDB = { schema = 4, fillMusts = { DenOfNalorakk = { lust = "yes", on = { DN_FREEDOM = 1, [3] = true, DN_TOXIC_SPORES = false } },
    NotADungeon = { on = {} }, MurderRow = "x" }, fillInvite = { oneAtATime = true },
    settings = { fill = { level = "max", rating = { source = "web", value = "a" }, ilvl = 7, wait = 999 } } }
  local nsS = boot()
  local fm = nsS.db.fillMusts
  ok(fm.DenOfNalorakk and fm.DenOfNalorakk.lust == nil and fm.DenOfNalorakk.on.DN_FREEDOM == nil and fm.DenOfNalorakk.on.DN_TOXIC_SPORES == false
    and fm.NotADungeon == nil and fm.MurderRow == nil, "saved musts cleaned")
  local fs = nsS.db.settings.fill
  ok(fs.level == "auto" and fs.rating.source == "suggested" and fs.rating.value == 2500 and type(fs.ilvl) == "table" and fs.wait == 120
    and nsS.db.fillInvite == nil, "Fill group settings cleaned")
  ok(nsS.RESET_WIPES:find("Fill group musts", 1, true), "a full reset names the musts")

  C_LFGList.InviteApplicant = nil
  GetBuildInfo, PlaySound, SOUNDKIT = nil, nil, nil
  APPLICANTS, LISTING, ROSTER, APPLICANT_STATUS = {}, nil, {}, nil
  PVEFrame._shown = false
end

-- 72. 1.4.0 test findings (October 24, 125% text): Settings > Fill group stacks by real
-- height, the musts' buttons follow the last must ("Reset needs"); the hosting applicant panel
-- on Composition follows the slots and its rows fit at larger text; verify WARNs on a 0
-- end-of-run reward item level.
do
  EnsembleDB = nil
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" },
  }
  INSPECT_CACHE = { H = 256 }
  LISTING = "Altar of Fangs (Mythic Keystone)"
  APPLICANTS = {
    [1] = { { name = "Shamy", class = "SHAMAN", role = "DAMAGER", spec = 263 } },
    [2] = { { name = "Stabby", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3100 } },
    [3] = { { name = "Kitty", class = "DRUID", role = "DAMAGER", spec = 103 } },
  }
  local ns72 = boot()
  local UI72 = ns72.UI
  local function pt(fr, i) return (rawget(fr, "_points") or {})[i or 1] or {} end
  local function find(text) for _, fr in ipairs(ALLFRAMES) do if rawget(fr, "_text") == text then return fr end end end

  -- Settings > Fill group (Advanced since 1.8.0): each level hangs below the description above it.
  ns72.db.settings.fillView = "advanced"
  UI72:OpenSettings("fill"); RunTimers()
  local relaxed, strictNote = find("Relaxed"), find("Nothing medium+ missing; critical and high not thin")
  local autoNote = find("Relaxed to +6, Standard +7 to +11, Strict from +12")
  -- The label is a font string inside the check; the check is its parent's anchor chain.
  local relaxedCheck
  for _, c in ipairs(UI72.checks) do if c.label == relaxed then relaxedCheck = c end end
  ok(relaxedCheck and pt(relaxedCheck)[1] == "TOPLEFT" and pt(relaxedCheck)[2] == autoNote and pt(relaxedCheck)[3] == "BOTTOMLEFT",
    "Fill group: a level hangs below the previous level's description")
  local head = find("Always require:")
  -- 1.5.0: the Reserve a slot row sits between them, hanging from the last level.
  local resBtn = UI72.fillReserveBtn
  ok(resBtn and pt(resBtn)[2] == strictNote and pt(resBtn)[3] == "BOTTOMLEFT", "Reserve a slot hangs below the last level")
  ok(head and pt(head)[2] == resBtn and pt(head)[3] == "BOTTOMLEFT", "\"Always require\" hangs below the Reserve row")
  local box = UI72.fillMustsBox
  ok(pt(box)[2] == UI72.fillMustsNote and pt(UI72.fillMustsNote)[2] == head, "the musts box hangs below its note")
  local add, reset = UI72.fillMustsAdd, UI72.fillMustsReset
  ok(pt(add)[1] == "TOPLEFT" and pt(add)[2] == box and pt(add)[3] == "BOTTOMLEFT", "\"+ Add a need\" sits right under the last must")
  ok(reset.text:GetText() == "Reset needs" and pt(reset)[2] == add and not find("Back to boss needs"), "\"Reset needs\" beside it (was \"Back to boss needs\")")
  ok(reset.tooltip:find("defaults", 1, true), "its tooltip says what it resets to")
  -- The box is as tall as its rows, so the buttons move with the dungeon's list.
  local inner = UI72.fillMustInner
  local function rowsFor(dk) UI72.fillMustsDk = dk; UI72:RefreshSettings(); return inner:GetHeight(), box:GetHeight() end
  local hA, bA = rowsFor("AltarOfFangs")
  local hK, bK = rowsFor("KingsRest")
  ok(bA == hA and bK == hK and hK > hA, string.format("box follows the list: Altar of Fangs %d px, Kings' Rest %d px", bA, bK))
  -- With real positions: capped so the buttons stay inside the panel; the rest scrolls.
  rawset(box, "_top", 300); rawset(UI72.fillPanel, "_bottom", 100)
  UI72:LayoutFillMusts()
  ok(box:GetHeight() == math.min(hK, 300 - 100 - 44), "capped by the room under it (" .. box:GetHeight() .. ")")
  rawset(box, "_top", 1000); UI72:LayoutFillMusts()
  ok(box:GetHeight() == hK, "plenty of room: the whole list, no scrolling")
  rawset(box, "_top", nil); rawset(UI72.fillPanel, "_bottom", nil)
  UI72.fillMustsDk = nil
  -- The invite note hangs below the wait note (two lines at larger text).
  local waitNote = find("Gives more players time to apply, so the first full group isn't the only one seen.")
  local inviteNote = find("Ensemble only invites when you click: Auto-fill finds the group and tells you; you send the invites.")
  ok(pt(inviteNote)[2] == waitNote and pt(inviteNote)[3] == "BOTTOMLEFT", "Auto-fill notes stack")

  -- Composition while hosting, at 125%: the panel follows the slots.
  UI72:Show("applicants"); RunTimers()
  UI72:Show("composition"); RunTimers()
  local cp = UI72.cp
  local f = cp.appPanel
  ok(f:IsShown(), "hosting: the applicant panel shows")
  local FP = UI72.FontPx
  local function slotTop()
    local h = math.max(40, FP(13) + FP(11) + 14)
    return -8 - ns72.NUM_SLOTS * (h + 4) - 4
  end
  ok(pt(f)[1] == "TOPLEFT" and pt(f)[3] == slotTop() - 4, "100%: the panel starts under the slots (" .. tostring(pt(f)[3]) .. ")")
  local function measure(self)
    local t = tostring(rawget(self, "_text") or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "  ")
    return #t * (rawget(self, "_fontSize") or 12) * 0.6
  end
  for _, fr in ipairs(ALLFRAMES) do rawset(fr, "GetUnboundedStringWidth", measure) end
  UI72:SetTextSize(125); RunTimers()
  ok(pt(f)[3] == slotTop() - 4 and slotTop() < -228, "125%: the panel moves down with the taller slots (" .. tostring(pt(f)[3]) .. ")")
  local rowH = UI72:AppRowH()
  ok(rowH == FP(12) + FP(10) + 14 and rowH > 36, "125%: applicant rows grow (" .. rowH .. " px)")
  local r1, r2 = f.rows[1], f.rows[2]
  ok(r1._h == rowH - 4 and pt(r2)[3] == -20 - rowH, "rows at the new pitch")
  ok(pt(r1.name)[1] == "TOPLEFT" and pt(r1.name)[2] == 36 and pt(r1.head)[1] == "BOTTOMLEFT" and pt(r1.head)[3] == 4, "name on the row's top edge, headline on its bottom edge")
  -- The title stops before the links and fits.
  local tp
  for _, p in ipairs(rawget(f.title, "_points")) do if p[1] == "RIGHT" then tp = p end end
  ok(tp and tp[2] == f.open and f.title.cmFit ~= nil, "title ends before \"Open tab\" and fits its room")
  -- The name and headline end left of the status column, however wide it is.
  -- The game replaces a repeated anchor; the stub keeps every call, so read the last RIGHT.
  local function rightGap(fs)
    local g
    for _, p in ipairs(rawget(fs, "_points")) do if p[1] == "RIGHT" then g = -p[4] end end
    return g
  end
  UI72:Refresh(); RunTimers()
  local widest = math.max(measure(r1.tag), measure(r1.after))
  ok(rightGap(r1.name) >= widest + 12 and rightGap(r1.head) == rightGap(r1.name) and rightGap(r1.name) >= 72,
    string.format("125%%: text ends left of the status (%d px gap, status %d px)", rightGap(r1.name), widest))
  UI72:SetTextSize(100); RunTimers()
  ok(UI72:AppRowH() == 36 and pt(f)[3] == slotTop() - 4, "back at 100%: 36 px rows, panel under the slots")
  UI72:Hide()

  -- /ens verify: a 0 end-of-run reward item level is a WARN, not OK.
  local orig = C_MythicPlus.GetRewardLevelForDifficultyLevel
  C_MythicPlus.GetRewardLevelForDifficultyLevel = function() return 318, 0 end
  local report = ns72.Verify:Build()
  ok(report:find("[WARN] reward item level for +10: end of run 0, weekly 318 - no end-of-run value", 1, true),
    "verify: end of run 0 WARNs (the suggested item level stays off)")
  C_MythicPlus.GetRewardLevelForDifficultyLevel = orig
  report = ns72.Verify:Build()
  ok(report:find("[OK] reward item level for +10: end of run 300, weekly 310 (suggested item level reads this)", 1, true),
    "verify: a real value stays OK")
  for _, fr in ipairs(ALLFRAMES) do rawset(fr, "GetUnboundedStringWidth", nil) end

  -- The group-ready sound (the author's pick, October 24: chime A with a picker).
  local FG72 = ns72.FillGroup
  local files, kits = {}, {}
  local fileWillPlay = true
  PlaySoundFile = function(path, ch) files[#files + 1] = path .. "|" .. tostring(ch); return fileWillPlay, 1 end
  SOUNDKIT = { READY_CHECK = 8960 }
  PlaySound = function(id, ch) kits[#kits + 1] = id .. "|" .. tostring(ch); return true end
  local fs72 = ns72.db.settings.fill
  ok(fs72.soundChoice == "chime" and fs72.sound == true, "default: the sound is on, Ensemble's chime")
  ok(FG72:PlayReadySound() == "chime" and files[1] == ns72.READY_SOUND .. "|Master" and #kits == 0, "the chime plays from the addon's Media folder, on Master")
  ok(ns72.READY_SOUND == "Interface\\AddOns\\Ensemble\\Media\\GroupReady.ogg", "path to the chime")
  local slurp = function(path) local fh = io.open(path, "rb"); if not fh then return nil end local t = fh:read("*a"); fh:close(); return t end
  local ogg = slurp(ADDON_DIR .. "/Media/GroupReady.ogg")
  ok(ogg and ogg:sub(1, 4) == "OggS" and #ogg < 64 * 1024, "the chime ships in Media as a small Ogg file")
  fs72.soundChoice = "readycheck"
  ok(FG72:PlayReadySound() == "readycheck" and kits[1] == "8960|Master" and #files == 1, "the game's ready check, by choice")
  fs72.soundChoice = "chime"
  fileWillPlay = false
  ok(FG72:PlayReadySound() == "readycheck" and #kits == 2, "the chime can't play: the ready check instead")
  local report = ns72.Verify:Build()
  ok(report:find("[WARN] last group-ready sound: game ready check (picked: Ensemble chime)", 1, true), "verify: says the chime didn't play")
  fileWillPlay = true
  local savedPSF = PlaySoundFile
  PlaySoundFile = nil
  ok(FG72:PlayReadySound() == "readycheck", "no PlaySoundFile: the ready check")
  report = ns72.Verify:Build()
  ok(report:find("[WARN] PlaySoundFile (Auto-fill's Ensemble chime) missing: the game's ready-check sound plays instead", 1, true), "verify: PlaySoundFile missing WARNs")
  PlaySoundFile = savedPSF
  FG72:PlayReadySound()
  report = ns72.Verify:Build()
  ok(report:find("[OK] PlaySoundFile (Auto-fill's Ensemble chime)", 1, true) and report:find("[OK] last group-ready sound: Ensemble chime", 1, true),
    "verify: the chime present and played")
  -- Notify plays it once, and nothing when the sound is off.
  local origFire = ns72.Fire
  ns72.Fire = function() end
  local before = #files
  FG72:Notify({})
  ok(#files == before + 1, "a new group: the chime plays")
  fs72.sound = false
  FG72:Notify({})
  ok(#files == before + 1 and #kits == 3, "sound off: nothing plays")
  fs72.sound = true
  ns72.Fire = origFire
  -- Settings > Fill group: the menu and the Play button.
  UI72:OpenSettings("fill"); RunTimers()
  ok(UI72.fillSoundBtn.text:GetText() == "Ensemble chime", "Settings: the sound menu shows the chime")
  local items
  local oldShow = UI72.ShowMenu
  UI72.ShowMenu = function(_, _, it) items = it end
  UI72.fillSoundBtn:Click()
  UI72.ShowMenu = oldShow
  ok(items and #items == 2 and items[1].text == "Ensemble chime" and items[1].selected and items[2].text == "Game ready check", "the menu: chime (picked), game ready check")
  items[2].onClick()
  ok(fs72.soundChoice == "readycheck" and UI72.fillSoundBtn.text:GetText() == "Game ready check", "picking the ready check")
  local k0 = #kits
  UI72.fillSoundPlay:Click()
  ok(#kits == k0 + 1, "Play: hear the picked sound")
  UI72:ResetSettingsSection("fill")
  ok(fs72.soundChoice == "chime" or ns72.db.settings.fill.soundChoice == "chime", "Reset section: back to the chime")
  UI72:Hide()
  -- Saved data: an unknown choice goes back to the chime.
  EnsembleDB = { schema = 4, settings = { fill = { soundChoice = "airhorn" } } }
  local nsS72 = boot()
  ok(nsS72.db.settings.fill.soundChoice == "chime", "saved sound choice cleaned")
  PlaySoundFile, PlaySound, SOUNDKIT = nil, nil, nil
  APPLICANTS, LISTING, ROSTER, INSPECT_CACHE = {}, nil, {}, {}
end

-- 73. 1.4.1 code review fixes (October 24, 2026): the planner never misses a passing group (the
-- quick counts never rule one out; a need-aware keep after the per-role cut), Strict counts only
-- solid sources where a fallback can't pass, a party member's spec change after joining from the
-- listing, the rating/item level steppers, the sound with game sound off, thin musts shown as
-- thin, a one-click fill remembered, and the small interface fixes.
do
  -- A seeded generator of our own, so LuaJIT and Lua 5.1 test the same groups.
  local seed = 12345
  local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return math.floor(seed / 65536) % n + 1 end
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING = "Den of Nalorakk (Mythic Keystone)"
  APPLICANT_STATUS, APPLICANTS, INSPECT_CACHE = {}, {}, {}
  local ns73 = boot()
  local FG, UD, DD, A, H = ns73.FillGroup, ns73.UD, ns73.Dungeons, ns73.Analysis, ns73.Dungeons.HEURISTICS
  local s = ns73.db.settings
  local byRole = { TANK = {}, HEALER = {}, DAMAGER = {} }
  for id, p in pairs(UD.specs) do table.insert(byRole[p.role], { id = id, class = p.class }) end
  for _, r in pairs(byRole) do table.sort(r, function(a, b) return a.id < b.id end) end

  -- The quick counts are a necessary condition of the judge: a group they rule out never passes.
  -- (Before the review, a critical need at Strict asked for 2 solid sources while the judge takes
  -- one solid plus a pet's or a conditional one: Temple of Sethraliss's Magic dispel.)
  local bad, ruled, passed = 0, 0, 0
  for _ = 1, 300 do
    local dk = DD.order[rnd(#DD.order)]
    local level = FG.LEVELS[rnd(3)]
    local musts = FG:Musts(dk)
    local function mem(role, pend)
      local sp = byRole[role][rnd(#byRole[role])]
      return { specID = (not pend) and sp.id or nil, classFile = sp.class, role = role, label = role }
    end
    local all = { mem("TANK"), mem("HEALER"), mem("DAMAGER"), mem("DAMAGER"), mem("DAMAGER", rnd(12) == 1) }
    local specs = FG.BuildSpecs(A:Analyze({ all[1] }, dk, s), level, musts, s)
    local counts = {}
    for _, m in ipairs(all) do for i, v in ipairs(FG.MemberCounts(m, specs, s)) do counts[i] = (counts[i] or 0) + v end end
    local cheap = FG.CheapFails(specs, counts)
    local pass = FG:Judge(A:Analyze(all, dk, s), level, musts, s).pass
    if cheap > 0 then ruled = ruled + 1 end
    if pass then passed = passed + 1 end
    if cheap > 0 and pass then bad = bad + 1 end
  end
  ok(bad == 0 and ruled > 50 and passed > 50, string.format("quick counts never rule out a passing group (%d ruled out, %d pass, %d both)", ruled, passed, bad))

  -- The plan against the same search with no per-role cut and no check cap: never "none" when a
  -- group passes. The cut is 4 per role here so it bites often; the keep-back must be used.
  local listings = { "Den of Nalorakk (Mythic Keystone)", "Altar of Fangs (Mythic Keystone)", "Kings' Rest (Mythic Keystone)",
    "Murder Row (Mythic Keystone)", "The Blinding Vale (Mythic Keystone)", "Temple of Sethraliss (Mythic Keystone)",
    "Voidscar Arena (Mythic Keystone)", "Ruby Life Pools (Mythic Keystone)" }
  local function plan(apps, level)
    APPLICANTS = apps
    ns73.state.keyLevelOverride = level
    ns73.Tracker:Rescan()
    ns73.ApplicantFit.ClearCache(); FG.ClearCache()
    return FG:Current()
  end
  local oldPer, oldCap = H.FILL_POOL_PER_ROLE, H.FILL_MAX_FULL_CHECKS
  local missed, readyBoth, keptBack, lower, worst = 0, 0, 0, 0, 1
  for t = 1, 12 do
    LISTING = listings[(t % #listings) + 1]
    local apps, id = {}, 1
    for i = 1, 1 + rnd(3) do
      local sp = byRole.HEALER[rnd(#byRole.HEALER)]
      apps[id] = { { name = "H" .. i, class = sp.class, role = "HEALER", spec = sp.id, score = 3000 + rnd(600), ilvl = 320 } }; id = id + 1
    end
    for i = 1, 8 + rnd(10) do
      local sp = byRole.DAMAGER[rnd(#byRole.DAMAGER)]
      apps[id] = { { name = "D" .. i, class = sp.class, role = "DAMAGER", spec = sp.id, score = 3000 + rnd(600), ilvl = 320 } }; id = id + 1
    end
    H.FILL_POOL_PER_ROLE, H.FILL_MAX_FULL_CHECKS = 4, 60
    local p = plan(apps, 14)
    keptBack = keptBack + (p.keptBack or 0)
    H.FILL_POOL_PER_ROLE, H.FILL_MAX_FULL_CHECKS = 99, 100000
    local q = plan(apps, 14)
    if q.status == "ready" then
      if p.status ~= "ready" then missed = missed + 1
      else readyBoth = readyBoth + 1; if p.total < q.total then lower = lower + 1; worst = math.min(worst, p.total / q.total) end end
    end
  end
  H.FILL_POOL_PER_ROLE, H.FILL_MAX_FULL_CHECKS = oldPer, oldCap
  ok(missed == 0 and readyBoth > 0 and keptBack > 0, string.format("Strict: the cut never hides a passing group (%d missed, %d ready, %d kept back)", missed, readyBoth, keptBack))
  -- The cut goes by each player's own rating, so a group whose last player ranks low alone can be
  -- cut now and then (about 1 pool in 100; one here since Restoration's Wind Shear is 30 s, 1.7.2).
  ok(lower <= 1 and worst >= 0.9, string.format("and the plan's group is the uncut search's best total, or close to it (%d lower, worst %.2f of it)", lower, worst))

  -- Strict with Intercession the only battle rez: a pool gap with who could bring it, decided by
  -- the quick counts (no full analyses), not "Closest group: thin Battle resurrection".
  LISTING = "Kings' Rest (Mythic Keystone)"
  local pal = {}
  for i = 1, 3 do pal[i] = { { name = "HP" .. i, class = "PALADIN", role = "HEALER", spec = 65, score = 3300 + i, ilvl = 320 } } end
  local dps = { { "SHAMAN", 262 }, { "MAGE", 63 }, { "ROGUE", 259 }, { "PRIEST", 258 }, { "DEMONHUNTER", 577 }, { "MONK", 269 }, { "EVOKER", 1467 } }
  for i, d in ipairs(dps) do pal[#pal + 1] = { { name = "D" .. i, class = d[1], role = "DAMAGER", spec = d[2], score = 3200 + i, ilvl = 320 } } end
  local p = plan(pal, 14)
  ok(p.status == "none" and p.checked <= 1 and not p.capped, "Strict, Intercession only: no group, " .. tostring(p.checked) .. " full analyses")
  ok(p.blocking == "Closest group: short of 1 - passes Standard" and FG.JoinOr(p.poolGaps[1].coverers) == "Death Knight, Druid or Warlock",
    "Strict: the closest group passes Standard; the pool gap names who could bring it: " .. tostring(p.blocking))
  p = plan(pal, 10)
  ok(p.status == "ready", "Standard: Intercession still passes as a thin battle rez")

  -- A thin must passes below Strict but is listed as thin, never shown as covered.
  local req = { id = "T_MUST", need = "interrupt", source = "Test Cast (Test Boss)", severity = "critical", confidence = "verified", minProviders = 2 }
  local r = { caps = { interrupt = { { index = 1, member = {}, entry = { name = "Kick" } } } }, dungeon = { items = {} }, findings = {} }
  local j = FG:Judge(r, "standard", { lust = false, reqs = { req }, labels = { T_MUST = "Interrupts for Test Cast" } }, s)
  local thinMust = false
  for _, t in ipairs(j.thin) do if t == "Interrupts for Test Cast (must)" then thinMust = true end end
  ok(j.mustRows[1].status == "thin" and thinMust, "a thin must is in the thin list, marked (must)")
  j = FG:Judge(r, "strict", { lust = false, reqs = { req }, labels = { T_MUST = "Interrupts for Test Cast" } }, s)
  ok(not j.pass and j.fails[1].must, "and Strict still stops on it")

  -- A one-click fill that the game took whole is remembered for the build (verify after /reload).
  ns73.db.fillInvite = nil
  APPLICANTS = {}
  ns73.Tracker:Rescan()
  FG:ConfirmFill({ ids = { 901, 902 }, errors = {}, sent = 2, planned = 2, mode = "all" })
  local fi = ns73.db.fillInvite
  ok(fi and fi.oneAtATime == false and fi.build == FG.GameBuild() and FG:InviteMode() == "all", "a whole one-click fill is saved for this build")
  local report = ns73.Verify:Build()
  ok(report:find("[OK] invites: one click sends the whole plan (seen on build", 1, true), "verify: the one-click result shows after a reload")
  ns73.db.fillInvite = { oneAtATime = true, build = FG.GameBuild(), reason = "learned" }
  FG:ConfirmFill({ ids = { 901, 902 }, errors = {}, sent = 2, planned = 2, mode = "all" })
  ok(ns73.db.fillInvite.oneAtATime == true, "never replaces a learned one-per-click for the build")
  ns73.db.fillInvite = nil
  FG:ConfirmFill({ ids = { 901, 902 }, errors = {}, sent = 2, planned = 2, mode = "all", blocked = "InviteApplicant" })
  ok(ns73.db.fillInvite == nil, "a blocked fill isn't saved as a success")

  -- Sound with game sound off: neither plays; verify doesn't blame the chime.
  SOUNDKIT = { READY_CHECK = 8960 }
  PlaySoundFile = function() return false end
  PlaySound = function() return false end
  ok(FG:PlayReadySound("chime") == nil and FG.lastSound.soundOff, "game sound off: nothing played, recorded as sound off")
  report = ns73.Verify:Build()
  ok(report:find("[INFO] last group-ready sound: nothing played - the game wasn't playing sounds", 1, true)
    and not report:find("(picked: Ensemble chime)", 1, true), "verify: sound off, not a chime problem")
  PlaySound = function() return true end
  FG:PlayReadySound("chime")
  report = ns73.Verify:Build()
  ok(FG.lastSound.played == "readycheck" and report:find("[WARN] last group-ready sound: game ready check (picked: Ensemble chime)", 1, true),
    "the chime alone won't play: the ready check, and verify says so")
  PlaySound = function() end
  ok(FG:PlayReadySound("readycheck") == "readycheck", "a PlaySound that returns nothing still counts as played")
  PlaySoundFile, PlaySound, SOUNDKIT = nil, nil, nil

  -- A party member who joined from the listing, then changes spec: the old spec doesn't come back.
  LISTING = "Den of Nalorakk (Mythic Keystone)"
  APPLICANTS = { [1] = { { name = "Bralia-Stormrage", class = "PALADIN", role = "HEALER", spec = 65, score = 3400, ilvl = 320 } } }
  local T = ns73.Tracker
  T:Acquire("test73"); T:Rescan()
  APPLICANTS = {}
  ROSTER.party1 = { guid = "G-B", name = "Bralia", class = "PALADIN", spec = 65, role = "HEALER" }
  local origUnitName = UnitName
  UnitName = function(u) if u == "party1" then return "Bralia", "Stormrage" end return origUnitName(u) end
  T:Rescan()
  local function specOf() for _, m in ipairs(T.members) do if m.guid == "G-B" then return m.specID end end end
  ok(specOf() == 65, "joined from the listing: the spec from the application")
  ROSTER.party1.spec, ROSTER.party1.role = 70, "DAMAGER"
  NOTIFIED = {}
  local fr
  for _, f in ipairs(ALLFRAMES) do if f._events and f._events.PLAYER_SPECIALIZATION_CHANGED and f._events.INSPECT_READY then fr = f end end
  fr._scripts.OnEvent(fr, "PLAYER_SPECIALIZATION_CHANGED", "party1")
  T:Rescan(); RunTimers()
  ok(specOf() == nil and #NOTIFIED > 0, "a spec change: the old spec is gone and an inspect is queued")
  INSPECT_CACHE["G-B"] = 70
  fr._scripts.OnEvent(fr, "INSPECT_READY", "G-B")
  T:Rescan()
  ok(specOf() == 70, "the inspect gives the new spec")
  UnitName = origUnitName
  T:Release("test73")
  ROSTER.party1 = nil

  -- Settings: "+" and "-" step from the number shown (Suggested 3250 at +17 -> 3300, not 2550).
  ns73.state.keyLevelOverride = 17
  APPLICANTS = {}
  T:Rescan()
  local UI73 = ns73.UI
  UI73:Show("applicants"); RunTimers()
  UI73:OpenSettings("fill"); RunTimers()
  local fr73 = UI73.fillFilterRows.rating
  ok(fr73.val:GetText() == "3250", "suggested minimum for +17 shown: " .. tostring(fr73.val:GetText()))
  local plusB, minusB
  for _, f in ipairs(ALLFRAMES) do
    if rawget(f, "tooltip") == "Raise (sets a custom number)" and not plusB then plusB = f end
    if rawget(f, "tooltip") == "Lower (sets a custom number)" and not minusB then minusB = f end
  end
  plusB:Click(); RunTimers()
  ok(s.fill.rating.source == "custom" and s.fill.rating.value == 3300 and fr73.val:GetText() == "3300", "\"+\" from Suggested 3250: Custom 3300")
  minusB:Click(); minusB:Click(); RunTimers()
  ok(s.fill.rating.value == 3200, "then \"-\" steps from the custom number")
  UI73:ResetSettingsSection("fill")

  -- The musts note names where the dungeon came from.
  UI73.fillMustsDk = nil
  ns73.state.liveDungeon = "MurderRow"
  local dk, how = UI73:FillMustsDungeon()
  ok(dk == "MurderRow" and how == "your pick on the Applicants tab", "musts follow a hand pick, and say so: " .. tostring(how))
  ns73.state.liveDungeon = "AUTO"
  local instance0, listing0 = INSTANCE, LISTING
  LISTING, INSTANCE = nil, { "Altar of Fangs", "party" }   -- asked of the game since 1.8.0, not of the tracker's last answer
  dk, how = UI73:FillMustsDungeon()
  ok(dk == "AltarOfFangs" and how == "the dungeon you're in", "musts follow the dungeon you're in: " .. tostring(how))
  LISTING, INSTANCE = "Murder Row (Mythic Keystone)", nil
  dk, how = UI73:FillMustsDungeon()
  ok(dk == "MurderRow" and how == "your listing", "and your listing")
  LISTING, INSTANCE = listing0, instance0

  -- The pop-up's Fill group button keeps its tooltip while off.
  local motion = false
  local oldCF = CreateFrame
  CreateFrame = function(...)
    local f = oldCF(...)
    rawset(f, "SetMotionScriptsWhileDisabled", function(_, v) if v then motion = true end end)
    return f
  end
  UI73.fillPopup = nil
  UI73:BuildFillPopup()
  CreateFrame = oldCF
  ok(motion, "pop-up: the Fill group button shows its tooltip while off")

  -- "Hide Poor" never hides a player in the Fill plan (the band names them).
  LISTING = "Den of Nalorakk (Mythic Keystone)"
  APPLICANTS = {
    [1] = { { name = "Poorly", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3000, ilvl = 320 } },
    [2] = { { name = "Other", class = "MAGE", role = "DAMAGER", spec = 63, score = 3000, ilvl = 320 } },
  }
  T:Rescan()
  local Fit = ns73.ApplicantFit
  local origLive, origCurrent = Fit.ForLiveGroup, FG.Current
  Fit.ForLiveGroup = function(self)
    local ctx, list = origLive(self)
    for _, ev in ipairs(list) do
      local rt = {}
      for k, v in pairs(ev.rating) do rt[k] = v end
      rt.key = "poor"; ev.rating = rt
    end
    return ctx, list
  end
  FG.Current = function()
    local _, list = Fit:ForLiveGroup()
    local pick
    for _, ev in ipairs(list) do if ev.members[1].name == "Poorly" then pick = ev end end
    return { status = "none", picks = { pick }, skipped = {}, pending = {}, poolGaps = {}, level = "standard", blocking = "test" }
  end
  s.applicantView.hidePoor = true
  UI73:Show("applicants"); UI73:Refresh(); RunTimers()
  local shown, poorlyShown = 0, false
  for _, c in ipairs(UI73.ap.cards) do
    if c:IsShown() then
      shown = shown + 1
      if tostring(c.name:GetText()):find("Poorly", 1, true) then poorlyShown = true end
    end
  end
  ok(poorlyShown and shown == 1, "Hide Poor: the planned player stays, the other Poor one is hidden (" .. shown .. " shown)")
  Fit.ForLiveGroup, FG.Current = origLive, origCurrent
  s.applicantView.hidePoor = false
  UI73:Hide()
  ns73.state.keyLevelOverride = nil
  APPLICANTS, LISTING, ROSTER, INSPECT_CACHE, NOTIFIED = {}, nil, {}, {}, {}
end

-- 74. Efficiency (1.5.0, C1-C3): only the open tab refreshes on the events it shows; History
-- draws 50 runs at a time and counts repeated gaps in one pass; the boss window coalesces.
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, APPLICANTS, APPLICANT_STATUS, INSPECT_CACHE = nil, {}, {}, {}
  local ns74 = boot()
  local UI74 = ns74.UI
  ns74.db.settings.bossWindow.autoOpen = false   -- entering a dungeon would open it and hold the roster
  UI74:Show("history"); RunTimers()
  local count = 0
  local origRefresh = UI74.Refresh
  UI74.Refresh = function(self, ...) count = count + 1; return origRefresh(self, ...) end
  local function fired(tab, ev)
    UI74:SetTab(tab); RunTimers(); count = 0
    ns74:Fire(ev); RunTimers()
    return count
  end
  -- C1: each event refreshes the tabs that show it and skips the rest.
  local cases = {
    { "COMP_CHANGED", { composition = 1, plan = 1, applicants = 0, dungeons = 0, history = 0, settings = 0 } },
    { "LUST_CHANGED", { composition = 0, plan = 1, applicants = 0, dungeons = 1, history = 0, settings = 0 } },
    { "BOSS_ORDER_CHANGED", { composition = 0, plan = 1, applicants = 0, dungeons = 1, history = 0, settings = 0 } },
    { "ASSIGNMENTS_CHANGED", { composition = 0, plan = 1, applicants = 0, dungeons = 0, history = 0, settings = 0 } },
    { "HISTORY_CHANGED", { composition = 0, plan = 0, applicants = 1, dungeons = 1, history = 1, settings = 0 } },
    { "DUNGEON_CHANGED", { composition = 1, plan = 1, applicants = 1, dungeons = 1, history = 0, settings = 0 } },
    { "BOSS_DUNGEON_ENTERED", { composition = 0, plan = 0, applicants = 0, dungeons = 1, history = 0, settings = 0 } },
    { "FILL_ALERT", { composition = 0, plan = 0, applicants = 1, dungeons = 0, history = 0, settings = 0 } },
    { "SETTINGS_CHANGED", { composition = 1, plan = 1, applicants = 1, dungeons = 1, history = 1, settings = 1 } },
  }
  for _, c in ipairs(cases) do
    for tab, want in pairs(c[2]) do
      local got = fired(tab, c[1])
      ok(got == want, "C1: " .. c[1] .. " on " .. tab .. " refreshes " .. want .. " time(s) (got " .. got .. ")")
    end
  end
  -- The roster refreshes the live views only: Applicants always, Composition and Plan in party
  -- mode, never History or Dungeon (before 1.5.0, any tab while the mode was still "live").
  ns74.db.settings.compMode = "party"
  ok(fired("applicants", "LIVE_ROSTER_CHANGED") == 1, "C1: roster refreshes Applicants")
  ok(fired("composition", "LIVE_ROSTER_CHANGED") == 1, "C1: roster refreshes Composition in party mode")
  ok(fired("plan", "LIVE_ROSTER_CHANGED") == 1, "C1: roster refreshes Plan in party mode")
  UI74:SetTab("applicants"); RunTimers()   -- leaves the mode "live", as the old code saw it
  ok(fired("history", "LIVE_ROSTER_CHANGED") == 0, "C1: roster skips History while hosting")
  UI74:SetTab("applicants"); RunTimers()
  ok(fired("dungeons", "LIVE_ROSTER_CHANGED") == 0, "C1: roster skips the Dungeon tab while hosting")
  ns74.db.settings.compMode = "planner"
  ok(fired("composition", "LIVE_ROSTER_CHANGED") == 0, "C1: roster skips Composition in planner mode")
  -- Settings refreshes on roster and dungeon changes only while Fill group's section is open.
  UI74:SetTab("settings"); UI74:ShowSettingsSection("general")
  ok(fired("settings", "LIVE_ROSTER_CHANGED") == 0 and fired("settings", "DUNGEON_CHANGED") == 0,
    "C1: Settings > General skips roster and dungeon changes")
  UI74:ShowSettingsSection("fill")
  ok(fired("settings", "DUNGEON_CHANGED") == 1 and fired("settings", "FILL_SETTINGS_CHANGED") == 1,
    "C1: Settings > Fill group follows the dungeon and its own settings")
  -- A skipped tab is never stale: showing it refreshes it.
  UI74:SetTab("history"); RunTimers(); count = 0
  ns74:Fire("ASSIGNMENTS_CHANGED"); RunTimers()
  UI74:SetTab("plan")
  ok(count == 1, "C1: a tab that skipped an event refreshes when shown")
  -- The Applicants tab dot still follows the roster from another tab.
  local dotCalls = 0
  local origDot = UI74.SyncFillTabDot
  UI74.SyncFillTabDot = function(self) dotCalls = dotCalls + 1; return origDot(self) end
  UI74:SetTab("history"); RunTimers(); dotCalls = 0
  ns74:Fire("LIVE_ROSTER_CHANGED"); RunTimers()
  ok(dotCalls >= 1, "C1: the tab dot follows the roster on other tabs")
  UI74.SyncFillTabDot = origDot
  UI74.Refresh = origRefresh

  -- C2: History draws 50 runs, then 50 more per click; nothing stored is out of reach.
  local seed = 7
  local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return math.floor(seed / 65536) % n + 1 end
  local DD74 = ns74.Dungeons
  local titles = { "Bloodlust", "Battle resurrection", "Poison dispel", "Magic dispel" }
  local results = { "timed", "overtime", "overtime", "abandoned" }
  local runs = {}
  for i = 1, 130 do
    local gaps = {}
    for _ = 1, rnd(3) - 1 do
      gaps[#gaps + 1] = { title = titles[rnd(#titles)], status = rnd(2) == 1 and "missing" or "thin", severity = "high" }
    end
    runs[i] = { key = DD74.order[rnd(3)], level = 10, result = results[rnd(#results)], started = 1000 + i,
      comp = {}, gaps = gaps, affixes = {} }
  end
  ns74.db.history = runs
  local H74 = ns74.History
  -- The one-pass count gives the same lessons as the old scan of every run for every run.
  local function OldRepeats(run, all, lead)
    local n = 0
    for _, other in ipairs(all) do
      if other ~= run and other.key == run.key and other.result == "overtime" then
        for _, g in ipairs(other.gaps or {}) do
          if g.title == lead.title and g.status == lead.status then n = n + 1; break end
        end
      end
    end
    return n
  end
  local idx, same, checked = H74:RepeatIndex(runs), true, 0
  for _, run in ipairs(runs) do
    local a = H74:Lesson(run, runs, idx)
    local b = H74:Lesson(run, runs)
    if a ~= b then same = false end
    if run.result == "overtime" and #run.gaps > 0 and a then
      local want = OldRepeats(run, runs, (function()
        local gs = {}
        for _, g in ipairs(run.gaps) do gs[#gs + 1] = g end
        table.sort(gs, function(x, y)
          if (x.status == "missing") ~= (y.status == "missing") then return x.status == "missing" end
          return tostring(x.title) < tostring(y.title)
        end)
        return gs[1]
      end)())
      local got = tonumber(a:match("in (%d+) other over%-time key")) or 0
      if got ~= want then same = false end
      checked = checked + 1
    end
  end
  ok(same and checked > 10, "C2: lessons from the one-pass count match the old scan (" .. checked .. " over-time runs)")
  UI74:Show("history"); RunTimers()
  local function texts()
    local out = {}
    for i = 1, UI74.hp.runs.used do out[#out + 1] = tostring(UI74.hp.runs.pool[i]:GetText()) end
    return out
  end
  local function moreLine()
    for _, t in ipairs(texts()) do if t:find("Show %d+ more") then return t end end
  end
  local function shownRuns()
    local n = 0
    for _, t in ipairs(texts()) do if t:find("^|c%x+Gaps: ") or t:find("No gaps%.") then n = n + 1 end end
    return n
  end
  ok(shownRuns() == 50 and moreLine() and moreLine():find("Show 50 more", 1, true) and moreLine():find("80 older", 1, true),
    "C2: the newest 50 runs, then \"Show 50 more\" (80 older)")
  local L = UI74.hp.runs
  local btn
  for i = 1, L.bused do if L.bpool[i]:IsShown() then btn = L.bpool[i] end end
  btn:Click(); RunTimers()
  ok(shownRuns() == 100 and moreLine() and moreLine():find("Show 30 more", 1, true), "C2: one click shows 50 more")
  for i = 1, L.bused do if L.bpool[i]:IsShown() then btn = L.bpool[i] end end
  btn:Click(); RunTimers()
  ok(shownRuns() == 130 and not moreLine(), "C2: every stored run reachable; no more line at the end")
  UI74.hp.filter = DD74.order[1]; UI74.hp.shown = UI74.HISTORY_PAGE; UI74:Refresh()
  local n1 = 0
  for _, r in ipairs(runs) do if r.key == DD74.order[1] then n1 = n1 + 1 end end
  ok(shownRuns() == math.min(50, n1), "C2: a dungeon filter starts again at 50")
  UI74.hp.filter = nil
  ns74.db.history = {}
  UI74:Hide()

  -- C3: the boss window rebuilds once per frame however many events arrive.
  local BW = ns74.BossWindow
  BW:Open(DD74.order[1]); RunTimers()
  local bwCount = 0
  local origBW = BW.Refresh
  BW.Refresh = function(self, ...) bwCount = bwCount + 1; return origBW(self, ...) end
  for _, ev in ipairs({ "LIVE_ROSTER_CHANGED", "ASSIGNMENTS_CHANGED", "LUST_CHANGED", "SETTINGS_CHANGED",
    "BOSS_ORDER_CHANGED", "BOSS_CARD_CHANGED", "BOSS_NOTES_CHANGED" }) do ns74:Fire(ev) end
  ok(bwCount == 0, "C3: nothing redraws inside the burst")
  RunTimers()
  ok(bwCount == 1, "C3: seven events, one redraw next frame (got " .. bwCount .. ")")
  BW:Hide(true); bwCount = 0
  ns74:Fire("ASSIGNMENTS_CHANGED"); RunTimers()
  ok(bwCount == 0, "C3: a hidden boss window doesn't redraw")
  BW.Refresh = origBW
end

-- 75. Boss splits in History (1.5.0, F1): kill times from the key's boss objectives (scenario
-- criteria), ENCOUNTER_END as the second path, deaths per stretch, hidden values left out, a
-- /reload mid-key, the comparison with your best timed run, the lesson and verify.
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  INSPECT_CACHE = {}
  local SECRET = {}
  local function mark(v) local t = { v = v }; SECRET[t] = true; return t end
  local ELAPSED = 0
  CRITERIA = {}
  C_Scenario = { GetStepInfo = function() return "Temple", "", #CRITERIA end }
  C_ScenarioInfo = { GetCriteriaInfo = function(i) return CRITERIA[i] end }
  GetWorldElapsedTime = function() return 1, ELAPSED, true end
  local function crit(enc, name, done) return { criteriaType = 165, assetID = enc, description = name, completed = done } end
  local function setCrit(done)
    CRITERIA = {
      crit(2124, "Adderis and Aspix", done >= 1), crit(2125, "Merektha", done >= 2),
      crit(2126, "Galvazzt", done >= 3), crit(2127, "Avatar of Sethraliss", done >= 4),
      { criteriaType = 0, assetID = 0, description = "Enemy Forces", completed = false },
    }
  end
  local nsS = boot()
  local Hs = nsS.History
  local hf
  for _, fr in ipairs(ALLFRAMES) do if fr._events.CHALLENGE_MODE_COMPLETED then hf = fr end end
  ok(hf._events.SCENARIO_CRITERIA_UPDATE and hf._events.ENCOUNTER_END, "F1: history listens for objectives and boss kills")
  local function fire(ev, ...) hf._scripts.OnEvent(hf, ev, ...); RunTimers() end
  local function kill(n, t, deaths)
    ELAPSED, DEATHS = t, deaths
    setCrit(n); fire("SCENARIO_CRITERIA_UPDATE")
  end
  local function runKey(level, times, deaths, finish, timed)
    ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES = 250, level, {}
    DEATHS, ELAPSED = 0, 0
    setCrit(0); fire("CHALLENGE_MODE_START")
    for i, t in ipairs(times) do kill(i, t, deaths[i]) end
    ELAPSED = finish
    COMPLETION = { mapChallengeModeID = 250, level = level, time = finish * 1000, onTime = timed, keystoneUpgradeLevels = timed and 1 or 0 }
    fire("CHALLENGE_MODE_COMPLETED")
    ACTIVE_CHALLENGE = nil
    return nsS.db.history[1]
  end
  -- A timed run: four kills in order with their times and the deaths so far.
  local best = runKey(12, { 300, 700, 1100, 1500 }, { 0, 1, 1, 2 }, 1700, true)
  ok(best.splits and #best.splits == 4, "F1: four boss splits recorded")
  ok(best.splits[1].enc == 2124 and best.splits[1].boss == 1 and best.splits[1].t == 300 and best.splits[1].via == "criteria",
    "F1: a split holds the encounter, our boss, the time and its source")
  ok(best.splits[2].deaths == 1 and best.splits[4].deaths == 2, "F1: the death count at each kill")
  -- The same kill's ENCOUNTER_END after the objective adds nothing.
  ACTIVE_CHALLENGE = 250; setCrit(0); fire("CHALLENGE_MODE_START")
  kill(1, 280, 0)
  ELAPSED = 290; fire("ENCOUNTER_END", 2124, "Adderis and Aspix", 8, 5, 1)
  ok(#nsS.db.activeRun.splits == 1 and nsS.db.activeRun.splits[1].t == 280, "F1: one split per boss, the objective's first")
  -- ENCOUNTER_END alone (no objectives) still records; a wipe doesn't.
  local saved = C_ScenarioInfo
  C_ScenarioInfo = nil
  ELAPSED, DEATHS = 640, 1
  fire("ENCOUNTER_END", 2125, "Merektha", 8, 5, 0)
  ok(#nsS.db.activeRun.splits == 1, "F1: a wipe isn't a split")
  fire("ENCOUNTER_END", 2125, "Merektha", 8, 5, 1)
  local sp2 = nsS.db.activeRun.splits[2]
  ok(sp2 and sp2.enc == 2125 and sp2.boss == 2 and sp2.via == "encounter" and sp2.t == 640, "F1: ENCOUNTER_END is the second path")
  C_ScenarioInfo = saved
  -- Hidden values: a hidden timer leaves the time out, a hidden encounter ID records nothing, no error.
  issecretvalue = function(v) return SECRET[v] == true end
  local realElapsed = GetWorldElapsedTime
  GetWorldElapsedTime = function() return 1, mark(900), true end
  DEATHS = 1
  setCrit(3); CRITERIA[3].completed = true; fire("SCENARIO_CRITERIA_UPDATE")
  local sp3 = nsS.db.activeRun.splits[3]
  ok(sp3 and sp3.enc == 2126 and sp3.t == nil, "F1: a hidden timer leaves the time out")
  GetWorldElapsedTime = realElapsed
  CRITERIA[4] = { criteriaType = 165, assetID = mark(2127), description = mark("x"), completed = true }
  local okHidden = pcall(fire, "SCENARIO_CRITERIA_UPDATE")
  ok(okHidden and #nsS.db.activeRun.splits == 3, "F1: a hidden encounter ID records nothing and doesn't error")
  local okEnc = pcall(fire, "ENCOUNTER_END", mark(2127), mark("x"), 8, 5, mark(1))
  ok(okEnc and #nsS.db.activeRun.splits == 3, "F1: hidden ENCOUNTER_END arguments are ignored")
  issecretvalue = nil
  -- A /reload mid-key: bosses already down are recorded once, marked as seen late.
  ELAPSED = 1300; setCrit(4)
  fire("PLAYER_ENTERING_WORLD")
  local sp4
  for _, sp in ipairs(nsS.db.activeRun.splits) do if sp.enc == 2127 then sp4 = sp end end
  ok(nsS.db.activeRun.splits[3] == sp3 and nsS.db.activeRun.splits[4] == sp4,
    "F1: with a split missing its time, splits stay in the order seen (1.5.0 review, R4)")
  ok(sp4 and sp4.enc == 2127 and sp4.approx and sp4.t == 1300, "F1: after a reload, a boss already down is marked approximate")
  fire("PLAYER_ENTERING_WORLD")
  ok(#nsS.db.activeRun.splits == 4, "F1: a second reload adds nothing")
  COMPLETION = { mapChallengeModeID = 250, level = 12, time = 1750000, onTime = false }
  ELAPSED = 1750; fire("CHALLENGE_MODE_COMPLETED"); ACTIVE_CHALLENGE = nil
  -- Splits survive the run and an abandoned key with no kills stores none.
  ACTIVE_CHALLENGE = 250; setCrit(0); fire("CHALLENGE_MODE_START"); ACTIVE_CHALLENGE = nil; fire("PLAYER_ENTERING_WORLD")
  fire("INSTANCE_ABANDON_VOTE_FINISHED", true)
  ok(nsS.db.history[1].result == "abandoned" and nsS.db.history[1].splits == nil, "F1: no kills, no splits")

  -- Comparison with your best timed run; over-time lesson names the stretch that lost the most.
  local slow = runKey(13, { 330, 760, 1400, 1820 }, { 0, 1, 5, 6 }, 2050, false)
  local rows = Hs:SplitRows(slow, Hs:BestTimed("TempleOfSethraliss", slow))
  ok(rows[1].delta == 30 and rows[1].segLoss == 30, "F1: first boss +0:30 against the best")
  ok(rows[3].delta == 300 and rows[3].segLoss == 240 and rows[3].deaths == 4, "F1: Galvazzt's stretch lost 4:00, with 4 deaths there")
  ok(rows[5] and rows[5].final and rows[5].delta == 350 and rows[5].segLoss == 30, "F1: the stretch after the last boss")
  ok(Hs:BestTimed("TempleOfSethraliss", best) == nil, "F1: the best run isn't compared with itself (no other timed run)")
  slow.gaps = {}   -- a full group: no utility gaps, so the lesson looks at the time
  local text = Hs:Lesson(slow, nsS.db.history)
  ok(text:find("the most time went between Merektha and Galvazzt (+4:00 vs your best timed +12, 4 deaths there)", 1, true),
    "F1: lesson: " .. text)
  slow.splits = nil
  ok(Hs:Lesson(slow, nsS.db.history):find("the time went elsewhere", 1, true), "F1: no splits: the old lesson")
  -- History shows the splits line with the differences.
  local UIs = nsS.UI
  UIs:Show("history"); RunTimers()
  local found
  for i = 1, UIs.hp.runs.used do
    local t = tostring(UIs.hp.runs.pool[i]:GetText())
    if t:find("Bosses:", 1, true) and t:find("Adderis and Aspix 5:00", 1, true) then found = t end
  end
  ok(found ~= nil, "F1: History lists each boss with its kill time")
  UIs:Hide()
  -- Verify: outside a key it says where to run it; inside it reads the objectives.
  local vt = nsS.Verify:Build()
  ok(vt:find("C_ScenarioInfo.GetCriteriaInfo present", 1, true) and vt:find("GetWorldElapsedTime present", 1, true)
    and vt:find("[SKIP] boss splits: not inside a key, not checked", 1, true), "F1: the checks outside a key")
  ACTIVE_CHALLENGE = 250; ELAPSED = 600; DEATHS = 2; setCrit(2)
  vt = nsS.Verify:Build()
  ok(vt:find("boss objectives: 5 criteria read, 4 bosses found, 2 down", 1, true) and vt:find("key timer: 10:00 elapsed", 1, true)
    and vt:find("death count: 2", 1, true), "F1: verify inside a key")
  C_ScenarioInfo = nil
  vt = nsS.Verify:Build()
  ok(vt:find("C_ScenarioInfo.GetCriteriaInfo missing", 1, true), "F1: verify without the objectives API")
  ACTIVE_CHALLENGE, C_Scenario, GetWorldElapsedTime, CRITERIA, DEATHS = nil, nil, nil, nil, 0
end

-- 76. Past keys together (1.5.0, F2): History saves realm-qualified names; counts per player;
-- what counts as failed (a setting, abandoned keys included or from +12); the card, tooltip and
-- sort; Fill group's Prefer / Lower priority / Skip only among groups that pass; the opt-in
-- pick-rating step; no names in verify; saved-data cleaning.
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = {
    player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "D", name = "Dru", class = "DRUID", role = "HEALER" },
    party2 = { guid = "X", name = "Havi", class = "DEMONHUNTER", role = "DAMAGER" },
    party3 = { guid = "W", name = "Wari", class = "WARRIOR", role = "DAMAGER" },
  }
  INSPECT_CACHE = { D = 105, X = 577, W = 72 }
  APPLICANTS, APPLICANT_STATUS, LISTING = {}, {}, nil
  local origUnitName = UnitName
  UnitName = function(u) if u == "party2" then return "Havi", "Stormrage" end return origUnitName(u) end
  local nsK = boot()
  local Hk, T, FG = nsK.History, nsK.Tracker, nsK.FillGroup
  -- History saves "Name-Realm" (your own realm when the game gives none) and marks you.
  local hf
  for _, fr in ipairs(ALLFRAMES) do if fr._events.CHALLENGE_MODE_COMPLETED then hf = fr end end
  local function fire(ev) hf._scripts.OnEvent(hf, ev); RunTimers() end
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES = 585, 10, {}
  fire("CHALLENGE_MODE_START")
  local comp = nsK.db.activeRun.comp
  local byName = {}
  for _, m in ipairs(comp) do byName[m.name] = m end
  ok(byName.Havi and byName.Havi.full == "Havi-Stormrage" and byName.Dru.full == "Dru-Realm", "F2: History saves realm-qualified names")
  ok(byName.Faelan and byName.Faelan.me == true, "F2: your own entry is marked")
  -- Inside the key the game hides a name: the one read earlier stays.
  local SECRET = {}
  issecretvalue = function(v) return SECRET[v] == true end
  UnitName = function(u)
    local t = { v = "hidden" }; SECRET[t] = true
    if u == "party1" then return t, nil end
    if u == "party2" then return "Havi", "Stormrage" end
    return origUnitName(u)
  end
  T:Rescan(); Hk:Snapshot()
  local kept
  for _, m in ipairs(nsK.db.activeRun.comp) do if m.classFile == "DRUID" then kept = m.full end end
  ok(kept == "Dru-Realm", "F2: a name hidden in the key keeps the earlier read")
  issecretvalue = nil
  UnitName = function(u) if u == "party2" then return "Havi", "Stormrage" end return origUnitName(u) end
  COMPLETION = { mapChallengeModeID = 585, level = 10, time = 1500000, onTime = true }
  fire("CHALLENGE_MODE_COMPLETED"); ACTIVE_CHALLENGE = nil

  -- Counts per player; old runs (short names only) don't count; same name, other realm, apart.
  local function run(result, level, ...)
    local c = {}
    for _, full in ipairs({ ... }) do c[#c + 1] = { name = full:match("^[^-]+"), full = full, classFile = "MAGE", role = "DAMAGER", specID = 63 } end
    return { key = "VoidscarArena", level = level, result = result, comp = c, gaps = {}, started = 0 }
  end
  local old = { key = "VoidscarArena", level = 10, result = "timed", gaps = {}, comp = { { name = "Shammy", classFile = "SHAMAN" } } }
  nsK.db.history = {
    run("timed", 10, "Shammy-Realm", "Twin-Realm"), run("timed", 11, "Shammy-Realm"), run("overtime", 12, "Shammy-Realm"),
    run("overtime", 10, "Magey-Realm"), run("overtime", 11, "Magey-Realm"), run("timed", 10, "Magey-Realm"),
    run("abandoned", 13, "Roguey-Realm"), run("abandoned", 10, "Roguey-Realm"), run("timed", 10, "Roguey-Realm"),
    run("overtime", 10, "Twin-Otherrealm"), old,
  }
  Hk:ClearPastCache()
  local s = nsK.db.settings
  local sh = Hk:With("Shammy-Realm")
  ok(sh and sh.timed == 2 and sh.overtime == 1, "F2: Shammy 2 timed, 1 over time")
  ok(Hk:WithText(sh) == "2 timed, 1 over time", "F2: \"With you\" text")
  ok(Hk:With("Twin-Realm").timed == 1 and Hk:With("Twin-Otherrealm").overtime == 1 and Hk:With("Twin-Realm").overtime == 0,
    "F2: same name on another realm stays apart")
  local shCount = 0
  for _ in pairs(Hk:PastIndex()) do shCount = shCount + 1 end
  ok(not Hk:With("Shammy") and shCount == 5, "F2: runs saved with short names only don't count")
  ok(Hk:With("faelan-realm") == nil and Hk:With("Faelan-Realm") == nil, "F2: you never count as someone you played with")
  -- One bad key never outweighs good ones; more failed than timed = failed with.
  ok(Hk:Standing("Shammy-Realm") == "timed", "F2: 2 timed, 1 over time = timed with")
  ok(Hk:Standing("Magey-Realm") == "failed", "F2: 2 over time, 1 timed = failed with")
  -- Abandoned keys per the setting.
  s.pastKeys.failed = "overtime"
  ok(Hk:Standing("Roguey-Realm") == "timed", "F2: Over time only: abandoned keys don't count")
  s.pastKeys.failed = "abandoned"
  ok(Hk:Standing("Roguey-Realm") == "failed" and Hk:FailedCount(Hk:With("Roguey-Realm")) == 2, "F2: Over time and abandoned: both abandons count")
  s.pastKeys.failed = "abandonedHigh"
  ok(Hk:FailedCount(Hk:With("Roguey-Realm")) == 1 and Hk:Standing("Roguey-Realm") == "timed",
    "F2: abandoned from +12: the +13 counts, the +10 doesn't (1 failed, 1 timed: still timed with)")
  s.pastKeys.failed = "overtime"

  -- Fill group: one open DPS slot in Voidscar Arena, no Bloodlust in the party (a must).
  LISTING = "Voidscar Arena (Mythic Keystone)"
  APPLICANTS = {
    [1] = { { name = "Magey", class = "MAGE", role = "DAMAGER", spec = 63, score = 3000, ilvl = 620 } },
    [2] = { { name = "Roguey", class = "ROGUE", role = "DAMAGER", spec = 261, score = 3000, ilvl = 620 } },
    [3] = { { name = "Shammy", class = "SHAMAN", role = "DAMAGER", spec = 262, score = 3000, ilvl = 620 } },
  }
  s.fill.level = "relaxed"
  s.fill.rating.on, s.fill.ilvl.on = false, false
  T:Enable(); T:Rescan()
  local H74 = nsK.Dungeons.HEURISTICS
  local oldPts = H74.PAST_KEYS_POINTS
  local function plan() FG.ClearCache(); return FG:Current() end
  local function pick(p) return p and p.status == "ready" and p.picks[1] and p.picks[1].members[1].name end
  local p0 = plan()
  ok(p0 and p0.status == "ready" and (pick(p0) == "Magey" or pick(p0) == "Shammy"), "F2: off: the plan picks a Bloodlust DPS (" .. tostring(pick(p0)) .. ")")
  ok(not p0.picks[1].members[1].full or p0.picks[1].members[1].full:find("-Realm", 1, true), "F2: applicants carry full names")
  -- Even with huge points, a failing group (no Bloodlust) never passes because of history.
  H74.PAST_KEYS_POINTS = { relaxed = 1000, standard = 1000, strict = 0 }
  nsK.db.history = { run("timed", 10, "Roguey-Realm"), run("timed", 10, "Roguey-Realm") }
  Hk:ClearPastCache()
  s.fill.preferTimed = true
  local p1 = plan()
  ok(p1.status == "ready" and pick(p1) ~= "Roguey", "F2: a failing group never passes because of history (" .. tostring(pick(p1)) .. ")")
  -- Among groups that pass, Prefer decides.
  nsK.db.history = { run("timed", 10, "Shammy-Realm") }
  Hk:ClearPastCache()
  ok(pick(plan()) == "Shammy", "F2: Prefer players I've timed with picks Shammy among passing groups")
  nsK.db.history = { run("timed", 10, "Magey-Realm") }
  Hk:ClearPastCache()
  ok(pick(plan()) == "Magey", "F2: ... and Magey when it's Magey")
  -- Lower priority: the failed-with player drops behind the other passing group.
  s.fill.preferTimed = false
  nsK.db.history = { run("overtime", 10, "Magey-Realm") }
  Hk:ClearPastCache()
  s.fill.failedWith = "lower"
  ok(pick(plan()) == "Shammy", "F2: Lower priority moves Magey behind Shammy")
  nsK.db.history = { run("overtime", 10, "Shammy-Realm") }
  Hk:ClearPastCache()
  ok(pick(plan()) == "Magey", "F2: ... and Shammy behind Magey")
  -- At Strict, past keys only break ties (0 points).
  H74.PAST_KEYS_POINTS = oldPts
  ok(Hk:PastPoints("strict") == 0 and Hk:PastPoints("relaxed") == 5 and Hk:PastPoints("standard") == 3, "F2: 5 / 3 / tiebreak points")
  -- Skip: like a filter, with the reason.
  s.fill.failedWith = "skip"
  nsK.db.history = { run("overtime", 10, "Magey-Realm"), run("overtime", 11, "Magey-Realm") }
  Hk:ClearPastCache()
  local p2 = plan()
  local why
  for _, x in ipairs(p2.skipped) do if x.ev.members[1].name == "Magey" then why = x.reason end end
  ok(why == "past keys: 2 over time with you", "F2: Skip names the reason (" .. tostring(why) .. ")")
  ok(pick(p2) == "Shammy", "F2: the skipped player isn't planned")
  local UIk = nsK.UI
  UIk:Show("applicants"); RunTimers()
  local skippedCard
  for _, c in ipairs(UIk.ap.cards) do
    if c:IsShown() and tostring(c.name:GetText()):find("Magey", 1, true) then skippedCard = c end
  end
  ok(skippedCard and skippedCard:GetAlpha() < 1 and tostring(skippedCard.headline:GetText()):find("Skipped: past keys", 1, true),
    "F2: the skipped card is dimmed with the reason")
  ok(skippedCard and tostring(skippedCard.sub:GetText()):find("With you: 2 over time", 1, true), "F2: the card says \"With you\"")
  -- Sort: Past keys.
  s.fill.failedWith = "off"
  nsK.db.history = { run("timed", 10, "Roguey-Realm"), run("timed", 10, "Roguey-Realm"), run("timed", 10, "Shammy-Realm") }
  Hk:ClearPastCache()
  s.applicantView.sort = "past"
  UIk:Refresh()
  local order = {}
  for _, c in ipairs(UIk.ap.cards) do if c:IsShown() then order[#order + 1] = tostring(c.name:GetText()):gsub("|c%x%x%x%x%x%x%x%x", ""):match("(%a+)") end end
  ok(order[1] == "Roguey" and order[2] == "Shammy" and order[3] == "Magey", "F2: Past keys sort: " .. table.concat(order, ", "))
  s.applicantView.sort = "fit"
  -- Blizzard's applicant tooltip gains the line.
  local lines = {}
  local origAdd = GameTooltip.AddLine
  rawset(GameTooltip, "AddLine", function(_, t) lines[#lines + 1] = t end)
  rawset(GameTooltip, "Show", function() end)
  UIk:AddApplicantTooltip({ applicantID = 2 })
  rawset(GameTooltip, "AddLine", nil); rawset(GameTooltip, "Show", nil)
  local tipLine
  for _, l in ipairs(lines) do if tostring(l):find("With you: 2 timed", 1, true) then tipLine = l end end
  ok(tipLine ~= nil, "F2: the applicant tooltip says \"With you: 2 timed\"")
  nsK.Tracker:Acquire("test")   -- the checks below read the live group with the window closed
  UIk:Hide()

  -- Pick rating: off by default (unchanged); on adds a step before the critical-gap floor.
  local Fit = nsK.ApplicantFit
  Fit.ClearCache()
  local _, evOff = Fit:ForLiveGroup()
  local offScore = {}
  for _, ev in ipairs(evOff) do offScore[ev.members[1].name] = ev.score; ok(ev.past == nil, "F2: rating off: no past step for " .. ev.members[1].name) end
  s.pastKeys.rating = true
  Fit.ClearCache()
  local ctxOn, evOn = Fit:ForLiveGroup()
  local rog
  for _, ev in ipairs(evOn) do if ev.members[1].name == "Roguey" then rog = ev end end
  ok(rog and rog.past and rog.past.timed == 1 and rog.past.points == 5 and rog.pastScore == math.min(100, rog.blended + 5),
    "F2: rating on: Roguey +5 at Relaxed (" .. tostring(rog and rog.blended) .. " -> " .. tostring(rog and rog.pastScore) .. ")")
  local stepText
  for _, st in ipairs(Fit:ScoreSteps(ctxOn, rog)) do if st.text:find("^Past keys with you") then stepText = st end end
  ok(stepText and stepText.value == rog.pastScore and stepText.text:find("(2 timed)", 1, true), "F2: Why N? shows the Past keys step")
  -- The history changing re-rates (the cache follows it).
  nsK.db.history = {}
  Hk:ClearPastCache()
  local _, evNone = Fit:ForLiveGroup()
  local rog2
  for _, ev in ipairs(evNone) do if ev.members[1].name == "Roguey" then rog2 = ev end end
  ok(rog2 and rog2.past == nil and rog2.score == offScore.Roguey, "F2: no shared keys: the same rating as with the setting off")
  s.pastKeys.rating = false
  Fit.ClearCache()

  -- Verify: counts, never names.
  nsK.db.history = { run("timed", 10, "Shammy-Realm") }
  Hk:ClearPastCache()
  local vt = nsK.Verify:Build()
  ok(vt:find("past keys together: 1 of 1 recorded keys have full names", 1, true) and vt:find("applicants you've played with: 1 of 3", 1, true),
    "F2: verify counts matches")
  ok(not vt:find("Shammy", 1, true) and not vt:find("Magey", 1, true) and not vt:find("Roguey", 1, true), "F2: verify names nobody")
  local rep = nsK.Report:Build()
  ok(not rep:find("Shammy", 1, true), "F2: the bug report names nobody")

  -- Saved data.
  EnsembleDB = nsK.db
  nsK.db.settings.pastKeys = { failed = "nonsense", rating = "yes" }
  nsK.db.settings.fill.failedWith = 3
  nsK.db.settings.fill.preferTimed = "x"
  nsK.db.settings.applicantView.sort = "bogus"
  nsK.db.history = { run("timed", 10, "A-Realm"), 5 }
  nsK.db.history[1].comp[1].full = 7
  nsK.db.history[1].splits = { { enc = "x" }, { enc = 2124, t = "soon" } }
  local nsK2 = boot()
  local st = nsK2.db.settings
  ok(st.pastKeys.failed == "overtime" and st.pastKeys.rating == false and st.fill.failedWith == "off" and st.fill.preferTimed == false
    and st.applicantView.sort == "fit", "F2: settings cleaned")
  ok(#nsK2.db.history == 1 and nsK2.db.history[1].comp[1].full == nil and #nsK2.db.history[1].splits == 1
    and nsK2.db.history[1].splits[1].t == nil, "F2: history entries cleaned (names, splits)")
  -- Reset section covers the past keys settings.
  nsK2.db.settings.pastKeys.rating = true
  nsK2.UI:Show("settings"); nsK2.UI:ResetSettingsSection("finder")
  ok(nsK2.db.settings.pastKeys.rating == false, "F2: Settings > Group Finder's reset covers past keys")
  nsK2.UI:Hide()
  UnitName = origUnitName
  APPLICANTS, LISTING, ROSTER, INSPECT_CACHE = {}, nil, {}, {}
end

-- 77. Reserve a slot and Saved players (1.5.0): names, the saved list, reservations counting like
-- a member (Needs, ratings, Fill group), the reason on the reserved role's applicants, every
-- way a reservation clears, a /reload while listed, the dialog with suggestions, Settings >
-- Saved players, verify and report without names, saved-data cleaning.
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = {
    player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "D", name = "Dru", class = "DRUID", role = "HEALER" },
    party2 = { guid = "X", name = "Havi", class = "DEMONHUNTER", role = "DAMAGER" },
  }
  INSPECT_CACHE = { D = 105, X = 577 }
  APPLICANTS, APPLICANT_STATUS, LISTING = {}, {}, nil
  local nsR = boot()
  local P, T, FG, UIr, Fit = nsR.Players, nsR.Tracker, nsR.FillGroup, nsR.UI, nsR.ApplicantFit
  -- Names.
  ok(P:Normalize("ann") == "Ann-Realm" and P:Normalize(" Ann-Area 52 ") == "Ann-Area52" and P:Normalize("  ") == nil,
    "Saved players: names are Name-Realm (your realm when none is given)")
  -- The saved list.
  ok(P:Save("ann", 262) and P:Find("ANN-realm") and P:Find("Ann-Realm").default == 262, "Saved players: first spec is the default")
  P:Save("Ann-Realm", 264)
  local ann = P:Find("Ann-Realm")
  ok(#ann.specs == 2 and ann.default == 262, "Saved players: another spec doesn't change the default")
  P:Save("Anduin-Stormrage", 257); P:Save("Bran-Realm", 73)
  local m = P:Matches("an")
  ok(#m == 3 and m[1].full == "Anduin-Stormrage" and m[2].full == "Ann-Realm" and m[3].full == "Bran-Realm",
    "suggestions: names starting with the text first (A-Z), then names containing it")
  ok(#P:Matches("storm") == 1 and #P:Matches("") == 0, "suggestions: a realm matches too; nothing for empty text")
  ok(P:SetDefault("Ann-Realm", 264) and P:Find("Ann-Realm").default == 264, "Saved players: set the default")
  ok(P:RemoveSpec("Ann-Realm", 264) and P:Find("Ann-Realm").default == 262, "removing the default spec moves the default")
  ok(not P:RemoveSpec("Ann-Realm", 262), "the last spec stays (remove the player instead)")
  ok(P:Remove("Bran-Realm") and not P:Find("Bran-Realm"), "Saved players: remove")
  ok(P:SpecsText(P:Find("Ann-Realm")) == "Elemental Shaman (default)", "specs text")

  -- Reserve: the spec is required, the role follows it, a role with no slot is refused.
  LISTING = "Voidscar Arena (Mythic Keystone)"
  T:Enable(); T:Rescan()
  local okR, why = P:Reserve(nil, "Ann")
  ok(not okR and why:find("Pick a spec", 1, true), "a reservation needs a spec")
  okR, why = P:Reserve(105, "Ann")
  ok(not okR and why == "No open healer slot to reserve.", "no open healer slot")
  ok(P:Reserve(262, "ann") and #P:Reservations() == 1 and P:Reservations()[1].full == "Ann-Realm", "reserved: Elemental Shaman for Ann")
  ok(nsR.db.reserved.seenListed == true, "made while listed: ends with this listing")
  okR, why = P:Reserve(63, "Ann-Realm")
  ok(not okR and why:find("already has a reserved slot", 1, true), "one reservation per name")
  -- Counts like a member.
  local comp = P:LiveComp()
  local res
  for _, x in ipairs(comp) do if x.reserved then res = x end end
  ok(#comp == 4 and res and res.specID == 262 and res.label == "Reserved: Elemental Shaman (Ann)", "the live comp has the reserved slot")
  ok(#T:GetComp() == 3, "the real party is unchanged (History, boss cards, the Plan tab)")
  Fit.ClearCache()
  local ctx = Fit:ForLiveGroup()
  ok(ctx.open.DAMAGER == 1 and ctx.reservedRoles.DAMAGER == 1, "applicants see one open DPS slot")
  local hasLust = false
  for _, x in ipairs(ctx.base.members) do if x.reserved then hasLust = true end end
  local r = ctx.base
  local lustOK = true
  for _, f in ipairs(r.findings or {}) do if tostring(f.text or ""):find("Bloodlust", 1, true) and f.status == "missing" then lustOK = false end end
  ok(hasLust and lustOK, "Needs count the reserved spec's utility (Bloodlust from the Shaman)")
  -- One more DPS reservation fills the role: DPS applicants rate Poor, with the reason.
  ok(P:Reserve(63), "an unnamed reservation")
  APPLICANTS = {
    [1] = { { name = "Roguey", class = "ROGUE", role = "DAMAGER", spec = 261, score = 3000, ilvl = 620 } },
    [2] = { { name = "Ann", class = "SHAMAN", role = "DAMAGER", spec = 262, score = 3000, ilvl = 620 } },
  }
  T:Rescan()
  Fit.ClearCache()
  local ctx2, evs = Fit:ForLiveGroup()
  local rog, annEv
  for _, ev in ipairs(evs) do
    if ev.members[1].name == "Roguey" then rog = ev elseif ev.members[1].name == "Ann" then annEv = ev end
  end
  ok(rog and rog.roleConflict and rog.rating.key == "poor" and rog.headline == "No open DPS slot - the last 2 DPS slots are reserved",
    "the reserved role's applicant: Poor, \"" .. tostring(rog and rog.headline) .. "\"")
  ok(annEv and annEv.headline == "Your reserved slot is for Ann: invite them yourself", "your friend applying: named on their card")
  C_LFGList.InviteApplicant = function() end
  ok(UIr:CanInvite(annEv, ctx2), "your own click can still invite into a reserved slot")
  C_LFGList.InviteApplicant = nil
  -- Fill group: every open slot reserved.
  FG.ClearCache()
  local plan = FG:Current()
  ok(plan and plan.status == "full" and plan.reservedAll, "Fill group: every open slot reserved = nothing to fill")
  UIr:Show("applicants"); RunTimers()
  ok(tostring(UIr.ap.band.title:GetText()):find("Every open slot is reserved", 1, true), "the band says so")
  ok(tostring(UIr.ap.band.reserve.text:GetText()) == "Reserved (2)", "the band's button counts the reservations")
  -- Release one: Fill group plans that slot again; the ready title names the reservation.
  P:Release(2)
  nsR.db.settings.fill.level = "relaxed"
  nsR.db.settings.fill.rating.on, nsR.db.settings.fill.ilvl.on = false, false
  APPLICANTS = { [1] = { { name = "Roguey", class = "ROGUE", role = "DAMAGER", spec = 261, score = 3000, ilvl = 620 } } }
  T:Rescan(); Fit.ClearCache(); FG.ClearCache()
  plan = FG:Current()
  ok(plan and plan.status == "ready" and #plan.picks == 1 and plan.picks[1].members[1].name == "Roguey",
    "Fill group plans only the rest: Roguey passes with the Shaman's Bloodlust reserved (" .. tostring(plan and plan.status) .. ")")
  UIr:Refresh()
  ok(tostring(UIr.ap.band.title:GetText()):find("Group ready (1 slot reserved for Ann)", 1, true), "\"Group ready (1 slot reserved for Ann)\"")
  UIr:Hide()
  -- Composition shows the slot.
  nsR.db.settings.compMode = "party"
  UIr:Show("composition"); RunTimers()
  local slotText
  for _, row in ipairs(UIr.cp.slotRows) do
    if tostring(row.name:GetText()):find("Reserved: Elemental Shaman (Ann)", 1, true) then slotText = row.sub:GetText() end
  end
  ok(slotText and slotText:find("held for a friend", 1, true), "Composition: \"Reserved: Elemental Shaman (Ann)\"")
  UIr:Hide()
  -- Clears when that player joins (full name).
  ROSTER.party3 = { guid = "A", name = "Ann", class = "SHAMAN", role = "DAMAGER" }
  local origUnitName = UnitName
  UnitName = function(u) if u == "party3" then return "Ann", nil end return origUnitName(u) end
  nsR.Players:OnRoster()
  ok(#P:Reservations() == 0, "Ann joined: her reservation clears")
  ROSTER.party3 = nil
  UnitName = origUnitName
  -- Clears when the group is full.
  P:Reserve(63)
  ROSTER.party3 = { guid = "Y", name = "Yy", class = "MAGE", role = "DAMAGER" }
  ROSTER.party4 = { guid = "Z", name = "Zz", class = "PRIEST", role = "DAMAGER" }
  P:OnRoster()
  ok(#P:Reservations() == 0, "a full group clears every reservation")
  ROSTER.party3, ROSTER.party4 = nil, nil
  -- Clears when the listing ends; a /reload while listed keeps it.
  P:Reserve(63, "Ann")
  UIr.wasListed = nil
  UIr:OnListingUpdate("PLAYER_ENTERING_WORLD"); RunTimers()
  ok(#P:Reservations() == 1, "a /reload while listed keeps the reservation")
  LISTING = nil
  UIr:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  ok(#P:Reservations() == 0, "the listing ended: reservations clear")
  -- Made before listing: waits for the listing (a reload while not listed keeps it).
  ok(P:Reserve(63, "Ann") and nsR.db.reserved.seenListed == false, "reserved before listing")
  UIr.wasListed = nil
  UIr:OnListingUpdate("PLAYER_ENTERING_WORLD"); RunTimers()
  ok(#P:Reservations() == 1, "... kept until a listing ends")
  LISTING = "Voidscar Arena (Mythic Keystone)"
  UIr:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE")
  ok(nsR.db.reserved.seenListed == true, "... and now it belongs to this listing")
  -- A /reload after the listing ended while the game was closed: checked again, then cleared.
  LISTING = nil
  UIr.wasListed = nil
  UIr:OnListingUpdate("PLAYER_ENTERING_WORLD")
  ok(#P:Reservations() == 1, "not listed on login: checked again a few seconds later")
  RunTimers()
  ok(#P:Reservations() == 0, "... still not listed: cleared")
  LISTING = "Voidscar Arena (Mythic Keystone)"

  -- The dialog: suggestions, the default spec, Save this player.
  UIr:Show("applicants"); RunTimers()
  UIr:OpenReserveDialog("reserve")
  local d = UIr.reserveDialog
  ok(d:IsShown() and not d.ok:IsEnabled(), "dialog: Reserve waits for a spec")
  d.name:SetText("an"); UIr:ReserveNameChanged()
  ok(d.sug:IsShown() and d.sug.rows[2].player.full == "Ann-Realm" and d.sug.rows[1]:IsShown() and not d.sug.rows[3]:IsShown(),
    "dialog: suggestions as you type")
  d.sug.rows[2]:Click()
  ok(d.name:GetText() == "Ann-Realm" and d.st.specID == 262 and not d.sug:IsShown() and not d.save:IsShown() and d.ok:IsEnabled(),
    "dialog: a suggestion fills the name and default spec")
  -- A spec picked by hand that isn't on their list: Save this player adds it (default unchanged).
  d.st.specID = 63; UIr:SyncReserveDialog()
  ok(d.save:IsShown() and d.st.saveOn, "dialog: Save this player shows (ticked) for a new spec")
  d.ok:Click()
  ok(not d:IsShown() and #P:Reservations() == 1 and P:HasSpec(P:Find("Ann-Realm"), 63) and P:Find("Ann-Realm").default == 262,
    "dialog: reserved, and the spec added to Ann's list")
  P:Release(1)
  -- A new name: saved when ticked, not when unticked.
  UIr:OpenReserveDialog("reserve")
  d.name:SetText("Zed"); UIr:ReserveNameChanged()
  d.st.specID = 73; UIr:SyncReserveDialog()
  ok(not d.sug:IsShown() and d.save:IsShown(), "dialog: a new name offers Save this player")
  d.save:Click()
  ok(d.st.saveOn == false, "dialog: untick")
  d.ok:Click()
  ok(#P:Reservations() == 0 and d.err:GetText() == "No open tank slot to reserve.", "dialog: the reason when the role is full")
  d.st.specID = 577; UIr:SyncReserveDialog(); d.ok:Click()
  ok(#P:Reservations() == 1 and not P:Find("Zed-Realm"), "dialog: unticked: reserved, not saved")
  P:Release(1)
  -- Save mode (Settings > Saved players): the name is required.
  UIr:OpenReserveDialog("save")
  d.st.specID = 270; UIr:SyncReserveDialog()
  ok(not d.ok:IsEnabled(), "save mode: needs a name")
  d.name:SetText("mira-tichondrius"); UIr:ReserveNameChanged(); d.ok:Click()
  ok(P:Find("Mira-tichondrius") and P:Find("Mira-tichondrius").default == 270, "save mode: added")
  -- Settings > Saved players lists them; its menu removes one.
  UIr:OpenSettings("players"); RunTimers()
  local L = UIr.savedList
  local rows = {}
  for i = 1, L.used do rows[#rows + 1] = tostring(L.pool[i]:GetText()) end
  local txt = table.concat(rows, "\n")
  ok(txt:find("Ann", 1, true) and txt:find("Elemental Shaman (default), Fire Mage", 1, true) and txt:find("Mira", 1, true),
    "Settings > Saved players lists each player and their specs")
  ok(not UIr.settingsFrames.players.reset:IsShown(), "no section reset for your own list")
  UIr:Hide()
  -- Verify and the report never name anyone.
  P:Reserve(262, "Ann")
  local vt = nsR.Verify:Build()
  ok(vt:find("reserved slots: 1 (DPS), 1 named; saved players: 3", 1, true), "verify counts reservations and saved players")
  ok(not vt:find("Ann", 1, true) and not vt:find("Mira", 1, true) and not vt:find("Anduin", 1, true), "verify names nobody")
  ok(not nsR.Report:Build():find("Anduin", 1, true), "the report names nobody")
  -- Saved data.
  EnsembleDB = nsR.db
  nsR.db.savedPlayers = { { full = "Ok-Realm", specs = { 262, 9999 }, default = 9999 }, { full = 5 }, { full = "ok-realm", specs = { 63 } },
    { full = "Nospec-Realm", specs = {} } }
  nsR.db.reserved = { seenListed = "x", list = { { specID = 9999 }, { specID = 262, full = 7 }, "bad" } }
  local nsR2 = boot()
  local sp = nsR2.db.savedPlayers
  ok(#sp == 1 and sp[1].full == "Ok-Realm" and #sp[1].specs == 1 and sp[1].default == 262, "saved players cleaned (bad spec, duplicate, empty)")
  local rv = nsR2.db.reserved
  ok(rv.seenListed == false and #rv.list == 1 and rv.list[1].specID == 262 and rv.list[1].full == nil, "reservations cleaned")
  APPLICANTS, LISTING, ROSTER, INSPECT_CACHE = {}, nil, {}, {}
end

-- 78. Saved players in the Composition planner (1.5.0): a saved player fills a slot with their
-- spec and their name shows on it; a saved comp keeps who was in each slot; share strings and
-- posts stay spec-only.
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" } }
  APPLICANTS, LISTING = {}, nil
  local nsC = boot()
  local P, UIc = nsC.Players, nsC.UI
  P:Save("Ann-Realm", 262); P:Save("Ann-Realm", 264); P:SetDefault("Ann-Realm", 264)
  P:Save("Mira-Realm", 270)
  local dps = P:ForRole("DAMAGER")
  ok(#dps == 1 and dps[1].p.full == "Ann-Realm" and dps[1].specID == 262, "planner: saved players by role (Ann's DPS spec)")
  local heal = P:ForRole("HEALER")
  ok(#heal == 2 and heal[1].specID == 264 and heal[2].specID == 270, "planner: Ann's default healer spec, then Mira")
  nsC.db.settings.compMode = "planner"
  UIc:Show("composition"); RunTimers()
  local captured
  local origMenu = UIc.ShowMenu
  UIc.ShowMenu = function(_, _, items) captured = items end
  UIc:OpenSpecMenu(UIc.cp.slotRows[3], 3)   -- a DPS slot
  UIc.ShowMenu = origMenu
  local hdr, annItem = false, nil
  for _, it in ipairs(captured) do
    if it.header and it.text == "Saved players" then hdr = true end
    if tostring(it.text):find("^Ann  %-  ") then annItem = it end
  end
  ok(hdr and annItem and annItem.specID == 262, "planner: the slot menu lists saved players first")
  annItem.onClick(); RunTimers()
  ok(nsC.db.currentComp[3] == 262 and P:PlannerPerson(3) and P:PlannerPerson(3).full == "Ann-Realm", "planner: Ann fills the slot with her spec")
  ok(tostring(UIc.cp.slotRows[3].name:GetText()):find("Ann", 1, true), "planner: her name shows on the slot")
  -- Another writer changes the slot's spec: the name no longer applies.
  nsC.db.currentComp[3] = 63; nsC:Fire("COMP_CHANGED", "suggest"); RunTimers()
  ok(P:PlannerPerson(3) == nil and not tostring(UIc.cp.slotRows[3].name:GetText()):find("Ann", 1, true), "planner: a different spec drops the name")
  P:SetPlannerSlot(3, "Ann-Realm", 262)
  P:SetPlannerSlot(2, "Mira-Realm", 270)
  -- Plain spec from the menu clears the person.
  UIc.ShowMenu = function(_, _, items) captured = items end
  UIc:OpenSpecMenu(UIc.cp.slotRows[2], 2)
  UIc.ShowMenu = origMenu
  for _, it in ipairs(captured) do if not it.header and it.specID == 270 and not tostring(it.text):find("Mira", 1, true) then it.onClick() end end
  ok(nsC.db.currentComp[2] == 270 and P:PlannerPerson(2) == nil, "planner: picking a plain spec clears the name")
  P:SetPlannerSlot(2, "Mira-Realm", 270)
  -- Save and load keep the people; share strings don't carry them.
  UIc.cp.nameBox:SetText("Our usual team"); UIc:SaveCurrent()
  local saved
  for _, c in ipairs(nsC.db.savedComps) do if c.name == "Our usual team" then saved = c end end
  ok(saved and saved.people and saved.people[3].full == "Ann-Realm" and saved.people[2].full == "Mira-Realm" and saved.people[1] == false,
    "a saved comp keeps who was in each slot")
  local str = nsC.Share.Encode("Our usual team", nsC.db.currentComp, "NONE")
  ok(not str:find("Ann", 1, true) and not str:find("Mira", 1, true), "share strings stay spec-only")
  for s = 1, 5 do nsC.db.currentComp[s] = 0; nsC.db.currentPeople[s] = false end
  UIc:LoadSavedComp(saved); RunTimers()
  ok(P:PlannerPerson(3) and P:PlannerPerson(3).full == "Ann-Realm" and nsC.db.currentComp[3] == 262, "loading it puts the usual team back")
  local okImp = UIc:ImportString(str)
  local imported
  for _, c in ipairs(nsC.db.savedComps) do if c.name ~= "Our usual team" then imported = c end end
  ok(okImp and imported and imported.people == nil, "an imported comp has no names")
  -- Posts from the planner name specs, not people.
  local members = UIc:GroupInputs()
  local rr = nsC.Analysis:Analyze(members, "TempleOfSethraliss", nsC.db.settings)
  local plan = nsC.Assignments:Build(rr)
  local got = UIc:PlanChatLines(plan, "TempleOfSethraliss")
  local lines = table.concat(got, "\n")
  ok(#got > 0 and not lines:find("Ann", 1, true) and not lines:find("Mira", 1, true), "planner posts never name saved players")
  UIc:Hide()
  -- Saved data.
  EnsembleDB = nsC.db
  nsC.db.currentPeople = { { full = "X-Realm", spec = 262 }, { full = 3 }, "bad", nil, false, [9] = 1 }
  nsC.db.savedComps[1].people = { { full = "", spec = 1 } }
  local nsC2 = boot()
  local cpp = nsC2.db.currentPeople
  ok(cpp[1].full == "X-Realm" and cpp[2] == false and cpp[3] == false and cpp[4] == false and cpp[9] == nil, "planner people cleaned")
  ok(nsC2.db.savedComps[1].people[1] == false, "saved comp people cleaned")
  ROSTER = {}
end

-- 79. The 1.5.0 review fixes (R1-R6, N1-N6): planner names on every slot writer, the party read
-- with the tracker idle, invited applicants holding slots and a reserved friend's invite
-- (release, back after a time-out, stays released on a decline), split order with the timer
-- hidden, realm names, Hide Poor and a reserved friend, the report, Saved players full,
-- Composition after a key, the comparison run's level, the capped past-keys step.
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" } }
  INSPECT_CACHE = {}
  APPLICANTS, APPLICANT_STATUS, LISTING = {}, {}, nil
  local nsF = boot()
  local P, T, UIf, H = nsF.Players, nsF.Tracker, nsF.UI, nsF.History

  -- R1: the slot's x, Copy party and a suggestion click drop the saved player on that slot.
  P:Save("Ann-Realm", 262)
  nsF.db.settings.compMode = "planner"
  UIf:Show("composition"); RunTimers()
  P:SetPlannerSlot(3, "Ann-Realm", 262); RunTimers()
  UIf.cp.slotRows[3].clear:Click(); RunTimers()
  ok(nsF.db.currentComp[3] == 0 and nsF.db.currentPeople[3] == false, "R1: the slot's x drops the saved player")
  nsF.db.currentComp[3] = 262; nsF:Fire("COMP_CHANGED", "slot"); RunTimers()
  ok(P:PlannerPerson(3) == nil, "R1: the same spec written later doesn't bring the name back")
  -- A suggestion click into a slot that still carries a stale name for the same spec.
  for s2 = 1, 5 do nsF.db.currentComp[s2] = 0; nsF.db.currentPeople[s2] = false end
  nsF.db.currentComp[1] = 73
  UIf:Refresh(); RunTimers()
  local function suggestion()
    local side = UIf.cp.sideList
    for i = 1, side.bused do
      local b = side.bpool[i]
      if b.tip and b.tip:find("^Click to put") then return b end
    end
  end
  local sb = suggestion()
  ok(sb ~= nil, "R1: a suggestion to click")
  sb:Click(); RunTimers()
  local slot, spec
  for s2 = 2, 5 do if nsF.db.currentComp[s2] ~= 0 then slot, spec = s2, nsF.db.currentComp[s2] end end
  nsF.db.currentComp[slot] = 0
  nsF.db.currentPeople[slot] = { full = "Ann-Realm", spec = spec }   -- left over from before the fix
  UIf:Refresh(); RunTimers()
  suggestion():Click(); RunTimers()
  ok(nsF.db.currentComp[slot] == spec and P:PlannerPerson(slot) == nil, "R1: a suggestion click drops the name on its slot")
  -- Copy party labels the real party only.
  nsF.db.currentPeople[1] = { full = "Ann-Realm", spec = 73 }
  ROSTER.party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" }   -- alone there's nothing to copy (1.8.0)
  T:Enable(); T:Rescan()
  UIf:CopyLiveToBuilder(); RunTimers()
  ROSTER.party1 = nil
  local named = false
  for s2 = 1, 5 do if P:PlannerPerson(s2) then named = true end end
  ok(nsF.db.currentComp[1] == 73 and not named, "R1: Copy party never carries a saved player's name")
  T:Disable()
  UIf:Hide()

  -- R2: a join while on Settings (nothing holds the roster tracker): the reservation sees it.
  LISTING = "Voidscar Arena (Mythic Keystone)"
  UIf:OpenSettings("fill"); RunTimers()
  T:Disable()   -- the window holds it on every tab while you host (1.8.0): let go, as with the window closed
  ok(not T.enabled, "R2: nothing holds the tracker")
  ROSTER.party1 = { guid = "D", name = "Dru", class = "DRUID", role = "HEALER" }
  local okR, why = P:Reserve(257, "Pip")
  ok(not okR and why == "No open healer slot to reserve.", "R2: the Druid who just joined holds the healer slot")
  ok(P:FreeFor("DAMAGER") == 3 and P:FreeFor("TANK") == 0, "R2: free slots from the party read directly")
  UIf:Hide()

  -- R3: invited applicants hold their role; a named reservation releases on its player's invite.
  T:Enable(); T:Rescan()
  ok(P:Reserve(262, "Ann") and P:Reserve(63), "R3: Ann (named) and an unnamed DPS reserved")
  APPLICANTS = {
    [5] = { { name = "Ann", class = "SHAMAN", role = "DAMAGER", spec = 262 } },
    [6] = { { name = "Bob-Otherrealm", class = "MAGE", role = "DAMAGER", spec = 63 } },
  }
  APPLICANT_STATUS = { [5] = "applied", [6] = "invited" }
  ok(P:FreeFor("DAMAGER") == 0, "R3: an invited DPS takes the last DPS slot")
  okR, why = P:Reserve(577)
  ok(not okR and why == "No open DPS slot to reserve.", "R3: no reservation over an invited player")
  P.inviteLog = { released = 0, restored = 0, stayed = 0, notRestored = 0, statuses = {} }
  -- Blizzard's own Invite button: only the status changes; the event comes in with the window closed.
  T:Disable()
  local watch
  for _, fr in ipairs(ALLFRAMES) do
    if fr._events.LFG_LIST_APPLICANT_UPDATED and fr._events.GROUP_ROSTER_UPDATE and not fr._events.INSPECT_READY then watch = fr end
  end
  ok(watch ~= nil, "R3: applicant events are watched with the window closed")
  APPLICANT_STATUS[5] = "invited"
  watch._scripts.OnEvent(watch, "LFG_LIST_APPLICANT_UPDATED", 5)
  local res = nsF.db.reserved
  ok(#res.list == 1 and res.list[1].full == nil and #res.pending == 1 and res.pending[1].full == "Ann-Realm"
    and res.pending[1].applicantID == 5, "R3: Ann invited: her reservation releases (the unnamed one stays)")
  ok(P:FreeFor("DAMAGER") == 0, "R3: her invite still holds the slot (counted once)")
  -- No chat message.
  PRINTED = ""
  -- A time-out brings it back while that listing is up.
  APPLICANT_STATUS[5] = "timedout"
  watch._scripts.OnEvent(watch, "LFG_LIST_APPLICANT_UPDATED", 5)
  ok(#res.list == 2 and #res.pending == 0 and res.list[2].full == "Ann-Realm" and res.list[2].specID == 262,
    "R3: the invite timed out: Ann's reservation is back")
  ok(PRINTED == "", "R3: no chat message when it releases or comes back")
  -- Your own Invite click (she applied again).
  APPLICANT_STATUS[5] = "applied"
  T:Enable(); T:Rescan()
  C_LFGList.InviteApplicant = function(id) APPLICANT_STATUS[id] = "invited" end
  local fitCtx, evs = nsF.ApplicantFit:ForLiveGroup()
  local annEv
  for _, ev in ipairs(evs) do if ev.applicantID == 5 then annEv = ev end end
  ok(UIf:InviteApplicant(annEv, fitCtx), "R3: your own Invite click")
  T:Rescan(); RunTimers()
  ok(#res.pending == 1 and #res.list == 1, "R3: ... releases her reservation too")
  -- A declined invite keeps it released.
  APPLICANT_STATUS[5] = "invitedeclined"
  P:OnApplicants()
  ok(#res.list == 1 and res.list[1].full == nil and #res.pending == 0, "R3: a declined invite: stays released")
  -- Unnamed reservations are never released (Bob is invited with the reserved spec).
  ok(#res.list == 1 and res.list[1].specID == 63, "R3: the unnamed reservation stays")
  -- The listing ends while the invite is out: no coming back later.
  P:Reserve(262, "Ann"); APPLICANT_STATUS[5] = "invited"; P:OnApplicants()
  ok(#res.pending == 1, "R3: released again")
  LISTING = nil
  UIf:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  ok(#res.pending == 0 and #res.list == 0, "R3: the listing ended: nothing waits for the invite")
  LISTING = "Voidscar Arena (Mythic Keystone)"
  APPLICANT_STATUS[5] = "timedout"; P:OnApplicants()
  ok(#res.list == 0, "R3: a time-out after the listing ended brings nothing back")
  -- A time-out with the slot taken meanwhile: stays released.
  APPLICANT_STATUS = { [5] = "applied", [6] = "invited" }
  ok(P:Reserve(262, "Ann"), "R3: reserved again")
  APPLICANT_STATUS[5] = "invited"; P:OnApplicants()
  ROSTER.party2 = { guid = "X", name = "Havi", class = "DEMONHUNTER", role = "DAMAGER" }
  ROSTER.party3 = { guid = "W", name = "Wari", class = "WARRIOR", role = "DAMAGER" }
  T:Rescan()
  APPLICANT_STATUS[5] = "timedout"; P:OnApplicants()
  ok(#res.list == 0 and P.inviteLog.notRestored == 1, "R3: timed out but the DPS slots filled meanwhile: not restored")
  ROSTER.party2, ROSTER.party3 = nil, nil
  T:Rescan()
  -- Accepted, then joins: done with.
  APPLICANT_STATUS = { [5] = "applied", [6] = "applied" }
  P:Reserve(262, "Ann")
  APPLICANT_STATUS[5] = "inviteaccepted"; P:OnApplicants()
  ok(#res.pending == 1, "R3: an accepted invite releases it as well")
  ROSTER.party2 = { guid = "A", name = "Ann", class = "SHAMAN", role = "DAMAGER" }
  P:OnRoster()
  ok(#res.pending == 0 and #res.list == 0, "R3: she joined: nothing left waiting")
  ROSTER.party2 = nil
  -- Verify: counts and the game's status names, never a name.
  local vt = nsF.Verify:Build()
  ok(vt:find("reserved friends' invites: 0 out now; this session", 1, true) and vt:find("timedout", 1, true)
    and vt:find("invitedeclined", 1, true), "R3: verify shows the statuses seen")
  ok(not vt:find("Ann", 1, true) and not vt:find("Bob", 1, true), "R3: verify names nobody")
  -- Saved data: pending entries are cleaned.
  nsF.db.reserved.pending = { { specID = 262, full = "Ann-Realm", applicantID = 5, status = 3 }, { specID = 9999, full = "X", applicantID = 1 },
    { specID = 262, applicantID = 2 }, "bad" }
  EnsembleDB = nsF.db
  local nsF2 = boot()
  local pd = nsF2.db.reserved.pending
  ok(#pd == 1 and pd[1].full == "Ann-Realm" and pd[1].status == nil, "R3: released reservations cleaned on load")
  C_LFGList.InviteApplicant = nil
  T:Disable()

  -- R4: with the timer hidden, splits keep the order seen and deaths per stretch stay >= 0.
  local realKE, realDC = H.KeyElapsed, H.DeathCount
  local deaths = { 1, 4, 6, 13 }
  local di = 0
  H.KeyElapsed = function() return nil end
  H.DeathCount = function() di = di + 1; return deaths[di] end
  nsF.db.activeRun = { key = "TempleOfSethraliss", splits = {} }
  for _, enc in ipairs({ 2124, 2125, 2126, 2127 }) do H:OnEncounterEnd(enc, nil, 1) end
  local order = {}
  for _, sp in ipairs(nsF.db.activeRun.splits) do order[#order + 1] = sp.enc end
  ok(table.concat(order, ",") == "2124,2125,2126,2127", "R4: no times: the order seen (" .. table.concat(order, ",") .. ")")
  local dd = {}
  for _, row in ipairs(H:SplitRows(nsF.db.activeRun, nil)) do dd[#dd + 1] = tostring(row.deaths) end
  ok(table.concat(dd, ",") == "1,3,2,7", "R4: deaths per stretch 1, 3, 2, 7 (" .. table.concat(dd, ",") .. ")")
  -- With every time known they still sort by time.
  local times = { 300, 100, 200 }
  di = 0
  H.KeyElapsed = function() return times[di + 1] end
  H.DeathCount = function() di = di + 1; return di end
  nsF.db.activeRun = { key = "TempleOfSethraliss", splits = {} }
  for _, enc in ipairs({ 2124, 2125, 2126 }) do H:OnEncounterEnd(enc, nil, 1) end
  order = {}
  for _, sp in ipairs(nsF.db.activeRun.splits) do order[#order + 1] = sp.enc end
  ok(table.concat(order, ",") == "2125,2126,2124", "R4: every time known: by kill time")
  H.KeyElapsed, H.DeathCount = realKE, realDC
  nsF.db.activeRun = nil

  -- R5: realms without spaces or hyphens on both sides; empty parts refused.
  ok(P:Normalize("Ann-Azjol-Nerub") == "Ann-AzjolNerub" and P:Normalize("ann-Area 52") == "Ann-Area52", "R5: typed realms cleaned")
  ok(P:Normalize("Ann-") == nil and P:Normalize("-Realm") == nil and P:Normalize("-") == nil, "R5: an empty name or realm part is refused")
  ok(T.NormalizeName("Ann-Area52") == "Ann-Area52" and T.NormalizeName("Ann") == "Ann-Realm" and T.NormalizeName("Ann-") == nil,
    "R5: applicant names normalized the same way")
  local origUnitName = UnitName
  UnitName = function(u)
    if u == "party1" then return "Ann", "Azjol-Nerub" end
    if u == "party2" then return "Zed", "Area 52" end
    return origUnitName(u)
  end
  ok(T.FullName("party1") == "Ann-AzjolNerub" and T.FullName("party2") == "Zed-Area52", "R5: party realms cleaned")
  LISTING = "Voidscar Arena (Mythic Keystone)"
  ROSTER.party1 = nil
  ok(P:Reserve(262, "Ann-Azjol-Nerub"), "R5: reserved for Ann of Azjol-Nerub (typed with the hyphen)")
  ROSTER.party1 = { guid = "A", name = "Ann", class = "SHAMAN", role = "DAMAGER" }
  ROSTER.party2 = { guid = "Z", name = "Zed", class = "MAGE", role = "DAMAGER" }
  P:OnRoster()
  ok(#P:Reservations() == 0, "R5: she joins: the reservation clears")
  vt = nsF.Verify:Build()
  ok(vt:find("party names: 2 of 2 from another realm, 2 of those written with spaces or hyphens", 1, true), "R5: verify counts cross-realm names")
  ok(not vt:find("Zed", 1, true) and not vt:find("Azjol", 1, true), "R5: ... without names")
  UnitName = origUnitName
  ROSTER.party1, ROSTER.party2 = nil, nil

  -- R6 / N2: your reserved friend's card survives Hide Poor; the report marks the reserved slot.
  ROSTER.party1 = { guid = "D", name = "Dru", class = "DRUID", role = "HEALER" }
  INSPECT_CACHE = { D = 105 }
  APPLICANTS = { [5] = { { name = "Ann", class = "SHAMAN", role = "DAMAGER", spec = 262 } },
                 [6] = { { name = "Roguey", class = "ROGUE", role = "DAMAGER", spec = 261 } } }
  APPLICANT_STATUS = {}
  P:Reserve(262, "Ann"); P:Reserve(63); P:Reserve(577)
  nsF.db.settings.applicantView.hidePoor = true
  UIf:Show("applicants"); T:Rescan(); RunTimers(); UIf:Refresh()
  local annShown, rogShown = false, false
  for _, c in ipairs(UIf.ap.cards) do
    if c:IsShown() then
      local nm = tostring(c.name:GetText())
      if nm:find("Ann", 1, true) then annShown = true end
      if nm:find("Roguey", 1, true) then rogShown = true end
    end
  end
  ok(annShown and not rogShown, "R6: Hide Poor keeps your reserved friend's card (and hides the other Poor one)")
  nsF.db.settings.compMode = "party"
  UIf:Show("composition"); RunTimers()
  local rep = nsF.Report:Build()
  ok(rep:find("Elemental Shaman (reserved)", 1, true) and not rep:find("Ann", 1, true), "N2: the report marks a reserved slot (spec only)")
  UIf:Hide()
  nsF.db.settings.applicantView.hidePoor = false
  P:ClearReservations("test")
  ROSTER.party1 = nil

  -- N3: Saved players full: reserved, and the dialog says the player wasn't saved.
  local realMax = P.MAX_SAVED
  P.MAX_SAVED = #P:List()
  UIf:Show("applicants"); RunTimers()
  UIf:OpenReserveDialog("reserve")
  local d = UIf.reserveDialog
  d.name:SetText("Newfriend"); UIf:ReserveNameChanged()
  d.st.specID = 577; UIf:SyncReserveDialog()
  d.ok:Click()
  ok(#P:Reservations() == 1 and not P:Find("Newfriend-Realm") and d:IsShown()
    and tostring(d.err:GetText()):find("Not saved: Saved players is full", 1, true) and d.ok.text:GetText() == "Close",
    "N3: reserved, not saved, and the dialog says so")
  d.ok:Click()
  ok(not d:IsShown() and #P:Reservations() == 1, "N3: Close closes it (no second reservation)")
  UIf:OpenReserveDialog("reserve")
  ok(d.ok.text:GetText() == "Reserve" and d.err:GetText() == "", "N3: the next open starts fresh")
  d:Hide(); UIf:Hide()
  P.MAX_SAVED = realMax
  P:ClearReservations("test")

  -- N4: in party mode Composition refreshes when a key is recorded.
  nsF.state.mode = "builder"
  ok(UIf:TabWants("composition", "HISTORY_CHANGED") == false, "N4: planner mode skips it")
  nsF.state.mode = "live"
  ok(UIf:TabWants("composition", "HISTORY_CHANGED") == true, "N4: party mode refreshes on HISTORY_CHANGED")
  nsF.state.mode = "builder"

  -- N5: the comparison run is at the key's own level, else the nearest (higher on a tie).
  local function tr(level, time)
    return { key = "TempleOfSethraliss", level = level, result = "timed", time = time, splits = { { enc = 2124, t = 100 } } }
  end
  local r8, r12, r14, r12b = tr(8, 1100), tr(12, 1500), tr(14, 1600), tr(12, 1550)
  local hist = { r8, r12, r14 }
  local idx = H:BestIndex(hist)
  ok(H:BestTimed("TempleOfSethraliss", tr(12, 1700), idx) == r12, "N5: same level wins over a faster lower key")
  ok(H:BestTimed("TempleOfSethraliss", tr(13, 1700), idx) == r14, "N5: a tie between +12 and +14 goes to the higher")
  ok(H:BestTimed("TempleOfSethraliss", tr(20, 1700), idx) == r14, "N5: the nearest level")
  ok(H:BestTimed("TempleOfSethraliss", r12, idx) == r14, "N5: never the run itself (nearest other level)")
  idx = H:BestIndex({ r8, r12, r14, r12b })
  ok(H:BestTimed("TempleOfSethraliss", r12, idx) == r12b and H:BestTimed("TempleOfSethraliss", tr(12, 1), idx) == r12,
    "N5: the fastest at that level, the second when the first is the run itself")

  -- N6: the past-keys step says when the cap changed the result.
  local fake = { roles = { "DAMAGER" }, fitScore = 98, best = 1, worst = 0, gain = 1, blended = 98, pastScore = 100,
    past = { points = 5, w = 5, timed = 1, failed = 0, parts = { "1 timed" }, level = "relaxed" } }
  local capText, plainText
  for _, st in ipairs(nsF.ApplicantFit:ScoreSteps(nil, fake)) do if st.text:find("^Past keys") then capText = st.text end end
  fake.blended, fake.pastScore = 90, 95
  for _, st in ipairs(nsF.ApplicantFit:ScoreSteps(nil, fake)) do if st.text:find("^Past keys") then plainText = st.text end end
  ok(capText and capText:find(": +5, capped at 100.", 1, true), "N6: \"+5, capped at 100\" (" .. tostring(capText) .. ")")
  ok(plainText and plainText:find(": +5 = 95.", 1, true), "N6: unchanged when the cap doesn't apply")

  APPLICANTS, APPLICANT_STATUS, LISTING, ROSTER, INSPECT_CACHE = {}, {}, nil, {}, {}
end

-- 80. 1.5.1 Fill group (approved October 26, 2026): one player per class in each role (a setting,
-- on by default), the tiebreak chain (best timed here, this dungeon's score, M+ rating, item
-- level, then the wait) in Fill group and every Applicants sort, and what Fill group leans toward
-- when nothing passes (CLOSEST tags, the level the closest group would pass, the repeat-class
-- group, "Best so far").
do
  EnsembleDB = nil
  C_LFGList.GetApplicantDungeonScoreForListing = function(id, m)
    local x = APPLICANTS[id] and APPLICANTS[id][m]
    if not (x and x.best) then return nil end
    return { mapScore = x.best[3] or 0, bestRunLevel = x.best[1], finishedSuccess = x.best[2] }
  end
  ROSTER = {
    player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "V", name = "Vexa", class = "ROGUE", role = "DAMAGER" },
  }
  INSPECT_CACHE = { V = 260 }
  LISTING = "Den of Nalorakk (Mythic Keystone)"
  APPLICANT_STATUS = {}
  APPLICANTS = {}
  local ns80 = boot()
  local FG, Fit, UI80 = ns80.FillGroup, ns80.ApplicantFit, ns80.UI
  -- Musts off, so these cases test the class rule and the order, not the dungeon's needs.
  for _, e in ipairs(FG:BossNeeds("DenOfNalorakk")) do FG:SetMust("DenOfNalorakk", e.req.id, false) end
  FG:SetMust("DenOfNalorakk", "lust", false)
  local s80 = ns80.db.settings
  local function plan(apps, level)
    APPLICANTS = apps
    ns80.state.keyLevelOverride = level or 4
    ns80.Tracker:Rescan()
    Fit.ClearCache(); FG.ClearCache()
    return FG:Current()
  end
  local function names(list) local t = {} for _, ev in ipairs(list or {}) do t[#t + 1] = ev.members[1].name end table.sort(t) return table.concat(t, ",") end
  local function skippedBy(p) local t = {} for _, x in ipairs(p.skipped) do t[x.ev.members[1].name] = x.reason end return t end
  local function one(name, class, role, spec, score, best, ilvl)
    return { { name = name, class = class, role = role, spec = spec, score = score or 3000, ilvl = ilvl or 320, best = best } }
  end

  ok(s80.fill.oneClassPerRole == true, "one player per class in each role: on by default")
  -- Your party's class holds its role; a premade repeating a class in a role is skipped; another
  -- role of the same class is fine.
  local pool = {
    [1] = one("Rhia", "DRUID", "HEALER", 105, 3180),
    [2] = one("Kael", "SHAMAN", "DAMAGER", 262, 3260),
    [3] = one("Ruun", "SHAMAN", "DAMAGER", 263, 3205),
    [4] = one("Doriah", "PRIEST", "DAMAGER", 258, 3240),
    [5] = one("Zed", "ROGUE", "DAMAGER", 261, 3290),
    [6] = { { name = "Twin1", class = "MAGE", role = "DAMAGER", spec = 63, score = 3000, ilvl = 320 },
            { name = "Twin2", class = "MAGE", role = "DAMAGER", spec = 64, score = 3000, ilvl = 320 } },
    [7] = { { name = "Duo1", class = "SHAMAN", role = "HEALER", spec = 264, score = 3000, ilvl = 320 },
            { name = "Duo2", class = "EVOKER", role = "DAMAGER", spec = 1467, score = 3000, ilvl = 320 } },
  }
  local p = plan(pool)
  local sk = skippedBy(p)
  ok(sk.Zed == "same class as Vexa (DPS)", "a Rogue DPS applicant with a Rogue DPS in your party: skipped with the reason (" .. tostring(sk.Zed) .. ")")
  ok(sk.Twin1 == "repeats a class in a role (2 Mage DPS)", "a premade with two Mage DPS: skipped (" .. tostring(sk.Twin1) .. ")")
  ok(sk.Duo1 == nil, "a premade with a Shaman healer and an Evoker DPS isn't skipped")
  ok(p.status == "ready", "a group passes with the rule on")
  local shamanDPS = 0
  for _, ev in ipairs(p.picks) do
    for i, m in ipairs(ev.members) do if m.classFile == "SHAMAN" and ev.roles[i] == "DAMAGER" then shamanDPS = shamanDPS + 1 end end
  end
  ok(shamanDPS <= 1, "never two Shaman DPS in the plan")
  -- Every group the search counts respects the rule; with the rule off it counts more.
  local leavesOn = p.leaves
  s80.fill.oneClassPerRole = false; FG.ClearCache()
  local pOff = plan(pool)
  ok(pOff.leaves > leavesOn and next(skippedBy(pOff)) ~= "Zed" and skippedBy(pOff).Zed == nil and skippedBy(pOff).Twin1 == nil,
    "rule off: nobody skipped for their class, more groups counted (" .. leavesOn .. " -> " .. pOff.leaves .. ")")
  s80.fill.oneClassPerRole = true; FG.ClearCache()
  -- You hold your own class; a reserved slot and an invited player hold theirs.
  local sk2 = skippedBy(plan({ [1] = one("Rhia", "DRUID", "HEALER", 105), [2] = one("Brick", "WARRIOR", "TANK", 73),
    [3] = one("Arm", "WARRIOR", "DAMAGER", 71), [4] = one("Kael", "SHAMAN", "DAMAGER", 262), [5] = one("Doriah", "PRIEST", "DAMAGER", 258) }))
  ok(sk2.Arm == nil, "a Warrior DPS isn't blocked by you tanking as a Warrior (another role)")
  APPLICANT_STATUS = { [4] = "invited" }
  local p3 = plan({ [1] = one("Rhia", "DRUID", "HEALER", 105), [4] = one("Kael", "SHAMAN", "DAMAGER", 262),
    [5] = one("Ruun", "SHAMAN", "DAMAGER", 263), [6] = one("Doriah", "PRIEST", "DAMAGER", 258) })
  ok(skippedBy(p3).Ruun == "same class as Kael (DPS)", "an invited Shaman DPS holds the class: " .. tostring(skippedBy(p3).Ruun))
  APPLICANT_STATUS = {}
  plan({ [1] = one("Rhia", "DRUID", "HEALER", 105) })
  local okR = ns80.Players:Reserve(63, nil, false)
  local p4 = plan({ [1] = one("Rhia", "DRUID", "HEALER", 105), [2] = one("Ilsa", "MAGE", "DAMAGER", 64), [3] = one("Kael", "SHAMAN", "DAMAGER", 262) })
  ok(okR and skippedBy(p4).Ilsa == "same class as your reserved slot (DPS)", "a reserved Mage DPS holds the class: " .. tostring(skippedBy(p4).Ilsa))
  ns80.Players:Release(1)
  -- The per-role cut keeps at most two of a class, so a pool full of one class still plans.
  local many = { [1] = one("Rhia", "DRUID", "HEALER", 105, 3000) }
  for i = 2, 10 do many[i] = one("Sha" .. i, "SHAMAN", "DAMAGER", 262, 3400 + i) end
  many[11] = one("Doriah", "PRIEST", "DAMAGER", 258, 2600)
  local p5 = plan(many)
  ok(p5.status == "ready" and names(p5.picks):find("Doriah", 1, true), "nine Shaman DPS and one Priest: the plan takes one Shaman and the Priest")
  -- Only a repeat could pass: the repeat-class group is named, with the classes it repeats.
  local p6 = plan({ [1] = one("Rhia", "DRUID", "HEALER", 105), [2] = one("Kael", "SHAMAN", "DAMAGER", 262), [3] = one("Ruun", "SHAMAN", "DAMAGER", 263) })
  ok(p6.status == "short" and p6.classBlocked and p6.blocking == "Waiting for applicants of another class",
    "two Shaman DPS for two DPS slots: waiting for another class (" .. tostring(p6.blocking) .. ")")
  ok(p6.repeatGroup and p6.repeatGroup.dups == "2 Shaman DPS" and #p6.repeatGroup.picks == 3, "the repeat-class group: " .. tostring(p6.repeatGroup and p6.repeatGroup.dups))
  ok(p6.bestSoFar and #p6.bestSoFar.picks == 2 and p6.bestSoFar.missing[1] and p6.bestSoFar.missing[1].role == "DAMAGER"
    and p6.bestSoFar.missing[1].n == 1, "Best so far: the healer and one Shaman; one DPS slot open")
  ok(p6.closestIDs[1] and (p6.closestIDs[2] or p6.closestIDs[3]) and not (p6.closestIDs[2] and p6.closestIDs[3]), "CLOSEST: the best so far, one Shaman")

  -- The tiebreak chain.
  local function ev(m, extra)
    local e = { applicantID = extra and extra.id or 1, members = m }
    return e
  end
  local A1 = ev({ { bestHere = { level = 14, timed = true, score = 300 }, score = 3310, itemLevel = 326, firstSeen = 50 } }, { id = 1 })
  local B1 = ev({ { bestHere = { level = 12, timed = true, score = 320 }, score = 3420, itemLevel = 328, firstSeen = 10 } }, { id = 2 })
  local c, step = Fit.TieCompare(A1, B1)
  ok(c == -1 and step == 1, "step 1: the higher best timed level here wins (+14 over +12), even with a lower rating")
  local A2 = ev({ { bestHere = { level = 12, timed = true, score = 330 }, score = 3000, itemLevel = 300 } }, { id = 3 })
  c, step = Fit.TieCompare(A2, B1)
  ok(c == -1 and step == 2, "step 2: same level, the higher score in this dungeon")
  local A3 = ev({ { bestHere = { level = 12, timed = true, score = 320 }, score = 3500, itemLevel = 300 } }, { id = 4 })
  c, step = Fit.TieCompare(A3, B1)
  ok(c == -1 and step == 3, "step 3: then the M+ rating")
  local A4 = ev({ { bestHere = { level = 12, timed = true, score = 320 }, score = 3420, itemLevel = 330 } }, { id = 5 })
  c, step = Fit.TieCompare(A4, B1)
  ok(c == -1 and step == 4, "step 4: then the item level")
  local same = ev({ { bestHere = { level = 12, timed = true, score = 320 }, score = 3420, itemLevel = 328, firstSeen = 5 } }, { id = 6 })
  ok(Fit.TieCompare(same, B1) == 0 and Fit.TieBefore(same, B1) and not Fit.TieBefore(B1, same), "a full tie: the longest wait goes first")
  local over = ev({ { bestHere = { level = 16, timed = false, score = 290 }, score = 3420 } }, { id = 7 })
  local none = ev({ { score = 3420 } }, { id = 8 })
  ok(Fit.TieKey(over).timed == 0 and Fit.TieKey(none).timed == 0 and Fit.TieKey(none).map == 0,
    "an over-time best run has no timed level; missing per-dungeon data counts as no run here")
  ok(Fit.TieCompare(over, none) == -1, "an over-time run still beats no run on this dungeon's score")
  local premade = ev({ { bestHere = { level = 14, timed = true, score = 300 }, score = 3000 }, { score = 3400 } }, { id = 9 })
  ok(Fit.TieKey(premade).timed == 14 and Fit.TieKey(premade).rating == 3200, "a premade: the average of members with the value")

  -- Two Demonology Warlocks at the same rating: Fill group and the Applicants sort pick the one
  -- with the higher best timed run here (Brenna +14, Tor +12, though Tor's rating is higher).
  local tiePool = {
    [1] = one("Rhia", "DRUID", "HEALER", 105, 3180, { 14, true, 300 }),
    [2] = one("Tor", "WARLOCK", "DAMAGER", 266, 3420, { 12, true, 310 }),
    [3] = one("Brenna", "WARLOCK", "DAMAGER", 266, 3310, { 14, true, 300 }),
    [4] = one("Kael", "SHAMAN", "DAMAGER", 262, 3260, { 15, true, 320 }),
  }
  local pt = plan(tiePool)
  local ctx, evals = Fit:ForLiveGroup()
  local by = {}
  for i, e in ipairs(evals) do by[e.members[1].name] = i end
  ok(by.Brenna and by.Tor and by.Brenna < by.Tor, "Applicants: Brenna above Tor (same rating; higher best timed here)")
  ok(pt.status == "ready" and names(pt.picks) == "Brenna,Kael,Rhia", "Fill group picks Brenna, one Warlock only: " .. names(pt.picks))
  ok(pt.runnerUp and pt.runnerUp.tied and pt.runnerUp.tieStep == 1 and pt.runnerUp.inn.members[1].name == "Tor",
    "the next best group is the tie with Tor, decided by best timed here")
  -- The interface: the Fit tooltip, "Why this group", the Rating sort's ties, CLOSEST tags.
  UI80:Show("applicants"); RunTimers()
  local ap = UI80.ap
  ok(ap.sortBtns.fit.tooltip:find("Ties: best timed here, then this dungeon's score, M+ rating, item level, then who waited longest.", 1, true),
    "the Fit sort's tooltip names the tiebreak order")
  ap.band:Click(); RunTimers()
  local function detail() local t = {} for i = 1, ap.detail.used do t[#t + 1] = ap.detail.pool[i]:GetText() end return table.concat(t, "\n") end
  ok(detail():find("Tied with Tor in Brenna's place (fit", 1, true) and detail():find("Brenna's best timed here is higher, +14 vs +12.", 1, true),
    "Why this group says what broke the tie")
  -- Rating sort: equal ratings fall to the chain. Tie two DPS on rating; the higher best timed first.
  APPLICANTS[3][1].score = 3420
  ns80.db.settings.applicantView.sort = "rating"
  Fit.ClearCache(); FG.ClearCache(); ns80.Tracker:Rescan(); UI80:Refresh()
  local order = {}
  for _, cd in ipairs(ap.cards) do if cd:IsShown() then order[#order + 1] = cd.name:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end end
  local iB, iT
  for i, n in ipairs(order) do if n:find("Brenna") then iB = i end if n:find("Tor") then iT = i end end
  ok(iB and iT and iB < iT, "Rating sort: a tie on rating goes to the higher best timed here (Brenna before Tor)")
  ns80.db.settings.applicantView.sort = "fit"
  -- Nothing passes at Strict: CLOSEST tags on the closest group, its rows, the level it would pass.
  FG:SetMust("DenOfNalorakk", "lust", true)
  APPLICANTS = { [1] = one("Rhia", "DRUID", "HEALER", 105, 3500), [3] = one("Brenna", "WARLOCK", "DAMAGER", 266, 3500),
    [5] = one("Doriah", "PRIEST", "DAMAGER", 258, 3500), [6] = one("Faren", "DEMONHUNTER", "DAMAGER", 577, 3500) }
  ns80.state.keyLevelOverride = 14
  Fit.ClearCache(); FG.ClearCache(); ns80.Tracker:Rescan(); UI80:Refresh()
  local pc = ap.plan
  ok(pc and pc.status == "none" and pc.closest and pc.closest.mustMissing and pc.blocking:find("^Closest group: short of"),
    "no Bloodlust applying: the closest group, short of a must (" .. tostring(pc and pc.blocking) .. ")")
  local closestN, tip = 0, nil
  for _, cd in ipairs(ap.cards) do
    if cd:IsShown() and cd.chip:IsShown() and cd.chip.text:GetText() == "CLOSEST" then closestN = closestN + 1; tip = cd.chip.tip end
  end
  ok(closestN == 3 and tip and tip:find("^In the closest group: short of %d+%. See the Fill plan%.$"), "three cards tagged CLOSEST, one-line tooltip: " .. tostring(tip))
  ok(not ap.band.line:GetText():find("Strict", 1, true), "the band's line stays short (no level or skipped count)")
  ap.showPlan = true; UI80:Refresh()
  local d = detail()
  ok(d:find("CLOSEST GROUP", 1, true) and d:find("No Bloodlust: a must; nobody applying brings it", 1, true)
    and d:find("A must blocks every level", 1, true), "Fill plan: the closest group, the Bloodlust row with its rule, the must hint")
  -- No need named twice in the panel (the no-stacking rule).
  local _, nLust = d:gsub("Bloodlust", "")
  ok(nLust == 1, "Bloodlust is named once in the Fill plan (" .. nLust .. ")")
  ok(not d:find("Nobody applying brings Bloodlust", 1, true), "the pool gap folds into its row")
  -- The Settings checkbox and verify.
  local vt = ns80.Verify:Build()
  ok(vt:find("one player per class in each role: on", 1, true) and not vt:find("Brenna", 1, true) and not vt:find("Rhia", 1, true),
    "verify: the class rule's state, counts only, no names")
  ok(vt:find("suggested item level for a +12: ", 1, true), "verify: which source the suggested item level uses (#18)")
  local chk
  for _, c in ipairs(UI80.checks or {}) do if c.label and c.label.GetText and tostring(c.label:GetText()):find("One player per class", 1, true) then chk = c end end
  ok(chk ~= nil, "Settings > Fill group has \"One player per class in each role\"")

  -- The reserve dialog stacks by real height (1.5.1): a note that wraps to two lines at 125%
  -- pushes the buttons down; an error pushes the note down.
  UI80:OpenReserveDialog("reserve")
  local dlg = UI80.reserveDialog
  dlg.note.GetStringHeight = function() return 30 end
  dlg.note:SetText(dlg.note:GetText())
  local function noteTop() for _, pt in ipairs(rawget(dlg.note, "_points") or {}) do if pt[1] == "TOPLEFT" then return -pt[3] end end end
  local h1 = dlg:GetHeight()
  ok(noteTop() == 160 and h1 >= 160 + 30 + 10 + 22 + 10, "a two-line note: the dialog grows so the buttons sit under it (" .. tostring(h1) .. ")")
  dlg.err:SetText("Pick a spec.")
  ok(noteTop() == 140 + 12 + 6 and dlg:GetHeight() >= noteTop() + 30 + 42, "an error pushes the note down, the dialog follows")
  dlg.err:SetText("")
  ok(noteTop() == 160, "the error cleared: the note goes back")
  dlg.note.GetStringHeight = nil
  dlg:Hide()
  -- A full tie on the chain and the same wait (1.5.1 build review): "Why this group" says there's
  -- no difference instead of claiming one waited longer.
  local twins = {
    [1] = one("Rhia", "DRUID", "HEALER", 105, 3180, { 14, true, 300 }),
    [2] = one("Tor", "WARLOCK", "DAMAGER", 266, 3310, { 14, true, 300 }),
    [3] = one("Brenna", "WARLOCK", "DAMAGER", 266, 3310, { 14, true, 300 }),
    [4] = one("Kael", "SHAMAN", "DAMAGER", 262, 3260, { 15, true, 320 }),
  }
  local ptw = plan(twins)
  local tw = ptw.runnerUp
  local fs1 = tw and tw.out and tw.out.members[1].firstSeen
  local fs2 = tw and tw.inn and tw.inn.members[1].firstSeen
  ok(ptw.status == "ready" and tw and tw.tied and tw.tieStep == nil and fs1 == fs2,
    "two identical Warlocks who applied together: a full tie, the same wait")
  UI80:Show("applicants"); RunTimers()
  ap = UI80.ap
  if not ap.detailOpen then ap.band:Click(); RunTimers() end
  ok(detail():find(": no difference between them.", 1, true) and not detail():find("has waited longer", 1, true),
    "a full tie with the same wait: no difference, not a claim about the wait")
  C_LFGList.GetApplicantDungeonScoreForListing = nil
  APPLICANTS, APPLICANT_STATUS, LISTING, ROSTER, INSPECT_CACHE = {}, {}, nil, {}, {}
end

-- 81. F1 extras (1.5.1, approved October 26, 2026): wipes per boss with the boss's lowest
-- health (ENCOUNTER_END's encounterUnitStatus), shown on History's Bosses line; the boss window
-- matches kills by encounter ID before names and catches up from the key's objectives.
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  INSPECT_CACHE = {}
  local SECRET = {}
  local function mark(v) local t = { v = v }; SECRET[t] = true; return t end
  CRITERIA = {}
  C_Scenario = { GetStepInfo = function() return "Temple", "", #CRITERIA end }
  C_ScenarioInfo = { GetCriteriaInfo = function(i) return CRITERIA[i] end }
  GetWorldElapsedTime = function() return 1, 100, true end
  local function crit(enc, name, done) return { criteriaType = 165, assetID = enc, description = name, completed = done } end
  local nsW = boot()
  local Hw, BC = nsW.History, nsW.BossCards
  local dk
  for k, d in pairs(nsW.Dungeons.list) do if d.name == "Temple of Sethraliss" then dk = k end end
  local hf
  for _, fr in ipairs(ALLFRAMES) do if fr._events.CHALLENGE_MODE_COMPLETED and fr ~= BC.frame then hf = fr end end
  local function fire(fr, ev, ...) fr._scripts.OnEvent(fr, ev, ...); RunTimers() end
  local function units(...) local t = {} for i, v in ipairs({ ... }) do t[i] = { creatureID = 1000 + i, creatureName = "Boss " .. i, remainingHealthPercent = v } end return t end

  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES = 250, 12, {}
  DEATHS = 0
  CRITERIA = { crit(2124, "Adderis and Aspix", false), crit(2125, "Merektha", false) }
  fire(hf, "CHALLENGE_MODE_START")
  -- Two wipes on Merektha (40% then 12%), then the kill; a two-boss wipe on Adderis and Aspix
  -- counts the boss with the most health left.
  fire(hf, "ENCOUNTER_END", 2125, "Merektha", 8, 5, 0, units(40))
  fire(hf, "ENCOUNTER_END", 2125, "Merektha", 8, 5, 0, units(12))
  fire(hf, "ENCOUNTER_END", 2124, "Adderis and Aspix", 8, 5, 0, units(30, 55))
  local run = nsW.db.activeRun
  ok(Hw:WipeText(run, 2125) == "wiped 2x, best 12%", "wipes per boss: two wipes, the lowest health reached (" .. tostring(Hw:WipeText(run, 2125)) .. ")")
  ok(Hw:WipeText(run, 2124) == "wiped 1x, best 55%", "several bosses: the one with the most health left counts")
  ok(not run.splits or #run.splits == 0, "a wipe is never a split")
  -- No status (or a hidden one): the wipe still counts, without a health.
  fire(hf, "ENCOUNTER_END", 2126, "Galvazzt", 8, 5, 0, nil)
  ok(Hw:WipeText(run, 2126) == "wiped 1x", "no boss health from the game: the wipe still counts")
  issecretvalue = function(v) return SECRET[v] == true end
  fire(hf, "ENCOUNTER_END", 2126, "Galvazzt", 8, 5, 0, { { creatureID = 1, creatureName = "x", remainingHealthPercent = mark(5) } })
  ok(Hw:WipeText(run, 2126) == "wiped 2x" and Hw.lastWipe and Hw.lastWipe.raw == nil, "a hidden health is left out, no error")
  issecretvalue = nil
  -- The kill, then the key ends over time: Merektha's wipes on its split, Galvazzt never killed.
  CRITERIA = { crit(2124, "Adderis and Aspix", false), crit(2125, "Merektha", true) }
  fire(hf, "SCENARIO_CRITERIA_UPDATE")
  COMPLETION = { mapChallengeModeID = 250, level = 12, time = 2600 * 1000, onTime = false, keystoneUpgradeLevels = 0 }
  fire(hf, "CHALLENGE_MODE_COMPLETED")
  ACTIVE_CHALLENGE = nil
  local saved = nsW.db.history[1]
  ok(saved.wipes and #saved.wipes == 3 and saved.splits and #saved.splits == 1, "the run keeps its wipes and its split")
  -- History draws them on the Bosses line, including the boss never killed.
  nsW.UI:Show("history"); RunTimers()
  local hist = {}
  local HL = nsW.UI.hp.runs
  for i = 1, (HL.used or 0) do hist[#hist + 1] = HL.pool[i]:GetText() or "" end
  local htext = table.concat(hist, "\n")
  ok(htext:find("wiped 2x, best 12%", 1, true) and htext:find("Galvazzt", 1, true) and htext:find("wiped 2x", 1, true),
    "History: the Bosses line shows wipes, a boss never killed included")

  -- The boss window: the encounter ID first, even with a hidden or different name.
  local realIDs = BC.EncounterIDs
  BC.EncounterIDs = function(self, d) return { byID = { [3207] = 2 }, byName = {} } end
  local idx, how = BC:IndexForEncounter(dk, 3207, nil)
  ok(idx == 2 and how == "id", "the encounter ID matches a card with no name")
  idx, how = BC:IndexForEncounter(dk, 3207, "Adderis and Aspix")
  ok(idx == 2 and how == "id", "the encounter ID comes before the name")
  idx, how = BC:IndexForEncounter(dk, 9999, "Galvazzt")
  ok(idx == 3 and how == "name", "an unknown ID falls back to the name")
  BC.matches = { id = 0, name = 0, screen = 0, objectives = 0 }
  BC.state = { dk = dk, killed = {}, index = 1 }
  BC:OnEncounterEnd(9999, nil, 8, 5, 1)
  ok(BC.state.killed[1] and BC.matches.screen == 1, "neither matches: the card on screen, counted for verify")
  BC:OnEncounterEnd(3207, nil, 8, 5, 1)
  ok(BC.state.killed[2] and BC.matches.id == 1, "a kill matched by ID with the name hidden")
  -- The key's objectives catch the window up (a /reload, or a kill whose event was hidden).
  BC.state = { dk = dk, killed = {}, index = 1 }
  CRITERIA = { crit(2124, "Adderis and Aspix", true), crit(3207, "?", true), crit(2126, "Galvazzt", false) }
  fire(hf, "SCENARIO_CRITERIA_UPDATE")
  ok(BC.state.killed[1] and BC.state.killed[2] and not BC.state.killed[3] and BC.state.index == 3 and BC.matches.objectives == 2,
    "objectives: both bosses down marked killed, the window on the next one")
  ok(hf._events.SCENARIO_CRITERIA_UPDATE and not BC.frame._events.SCENARIO_CRITERIA_UPDATE,
    "1.7.2: History reads the key's objectives once and hands them to the boss window")
  BC.EncounterIDs = realIDs
  -- Verify: the last wipe's raw health and how kills were matched.
  local vt = nsW.Verify:Build()
  ok(vt:find("last wipe: ", 1, true) and vt:find("boss window kills this session: 1 by encounter ID", 1, true),
    "verify: the last wipe and the kill matching")
  -- Saved data: a bad wipe entry is dropped on load, a bad health cleared.
  saved.wipes[#saved.wipes + 1] = { enc = "x", n = 1 }
  saved.wipes[#saved.wipes + 1] = { enc = 9, n = 1, best = "y" }
  EnsembleDB = nsW.db
  local nsW2 = boot()
  local sw = nsW2.db.history[1].wipes
  ok(#sw == 4 and sw[4].enc == 9 and sw[4].best == nil, "saved wipes cleaned on load: a bad entry dropped, a bad health cleared")
  CRITERIA, C_ScenarioInfo, C_Scenario = {}, nil, nil
  ROSTER, INSPECT_CACHE = {}, {}
end

-- 82. The friends and guild picker (1.5.1, approved October 27, 2026, option A): character
-- friends, Battle.net friends on a Retail character in this region and the guild as names for
-- the reserve dialog (autocomplete and a browse list beside it) and the Composition planner
-- (with "Show offline"); the spec menu narrowed to the class; a person once; nothing saved.
do
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Etan", class = "DEMONHUNTER", spec = 581, role = "TANK" } }
  LISTING = "Den of Nalorakk (Mythic Keystone)"
  APPLICANTS, APPLICANT_STATUS = {}, {}
  local SECRET = {}
  local function mark(v) local t = { v = v }; SECRET[t] = true; return t end
  GetMaxLevelForPlayerExpansion = function() return 90 end
  local CLASS_BY_GUID = { F1 = "PALADIN", F2 = "WARRIOR", F3 = "PRIEST", F4 = "MAGE" }
  GetPlayerInfoByGUID = function(g) local c = CLASS_BY_GUID[g]; return c and c:lower(), c end
  FRIENDS = {
    { name = "Kaelith", connected = true, level = 90, guid = "F1", area = "Silvermoon City", className = "Paladin" },
    { name = "Thorn-Area52", connected = true, level = 90, guid = "F2", area = "Dornogal", className = "Warrior" },
    { name = "Lowbie", connected = true, level = 40, guid = "F3", className = "Priest" },
    { name = "Ilsa", connected = false, guid = "F4", className = "Mage" },
  }
  C_FriendList = {
    GetNumFriends = function() return #FRIENDS end,
    GetFriendInfoByIndex = function(i) return FRIENDS[i] end,
    ShowFriends = function() FRIENDS_ASKED = true end,
  }
  BNET = {
    { { isOnline = true, clientProgram = "WoW", wowProjectID = 1, characterName = "Karro", realmName = "Illidan",
        classFilename = "DRUID", characterLevel = 90, areaName = "Silvermoon City", isInCurrentRegion = true } },
    { { isOnline = true, clientProgram = "WoW", wowProjectID = 2, characterName = "Classic", realmName = "X", classFilename = "ROGUE", characterLevel = 60 } },
    { { isOnline = true, clientProgram = "App" } },
    { { isOnline = true, clientProgram = "WoW", wowProjectID = 1, characterName = "Abroad", realmName = "Draenor",
        classFilename = "HUNTER", characterLevel = 90, isInCurrentRegion = false } },
  }
  BNGetNumFriends = function() return #BNET, #BNET end
  C_BattleNet = {
    GetFriendNumGameAccounts = function(i) return #BNET[i] end,
    GetFriendGameAccountInfo = function(i, j) return BNET[i][j] end,
  }
  local CLASSID = { [8] = "MAGE", [3] = "HUNTER", [11] = "DRUID", [1] = "WARRIOR", [10] = "MONK", [12] = "DEMONHUNTER" }
  C_CreatureInfo = { GetClassInfo = function(id) return CLASSID[id] and { classFile = CLASSID[id] } end }
  IN_GUILD = true
  IsInGuild = function() return IN_GUILD end
  GUILD = {
    { name = "Kazrin", classID = 8, level = 90, presence = 1, zone = "Dornogal", overallDungeonScore = 3120 },
    { name = "Orrin", classID = 3, level = 90, presence = 3, lastOnlineDay = 2 },
    { name = "Etan", classID = 12, level = 90, presence = 1, isSelf = true },
    { name = "Thorn-Area52", classID = 1, level = 90, presence = 1, overallDungeonScore = 3010 },
    { name = "Shen", classID = 10, level = 90, presence = 1, overallDungeonScore = 2870 },
  }
  C_Club = {
    GetGuildClubId = function() return IN_GUILD and 77 or nil end,
    GetClubMembers = function() local t = {} for i = 1, #GUILD do t[i] = i end return t end,
    GetMemberInfo = function(_, id) return GUILD[id] end,
  }
  C_GuildInfo = { GuildRoster = function() ROSTER_ASKED = true end }
  local nsP = boot()
  local Fr, P, UIp = nsP.Friends, nsP.Players, nsP.UI
  local function fullsOf(list) local t = {} for _, e in ipairs(list) do t[#t + 1] = e.full .. ":" .. e.source end table.sort(t) return table.concat(t, ",") end

  local list = Fr:List()
  ok(fullsOf(list) == "Kaelith-Realm:friend,Karro-Illidan:bnet,Kazrin-Realm:guild,Shen-Realm:guild,Thorn-Area52:friend",
    "online, max level, Retail in this region; you left out; a person once (first source wins): " .. fullsOf(list))
  local kaz = Fr:Find("Kazrin-Realm", list)
  ok(kaz and kaz.classFile == "MAGE" and kaz.rating == 3120 and kaz.online, "a guildmate: class from the class ID, M+ rating")
  local off = Fr:List({ offline = true })
  local ilsa, orrin = Fr:Find("Ilsa-Realm", off), Fr:Find("Orrin-Realm", off)
  ok(ilsa and not ilsa.online and orrin and orrin.where == "offline 2 days", "Show offline: offline friends and guildmates, with how long")
  ok(Fr.reads.friend.online == 3 and Fr.reads.bnet.online == 1 and Fr.reads.guild.online == 3,
    "counts per source (for verify): Battle.net only Retail in this region, the guild without you")
  ok(table.concat(Fr:ClassSpecs("DRUID"), ",") == "104,105,102,103" and table.concat(Fr:ClassSpecs("DRUID", "TANK"), ",") == "104",
    "a class's specs, optionally by role")
  -- Hidden values are left out; missing APIs don't break the rest.
  issecretvalue = function(v) return SECRET[v] == true end
  GUILD[1].name = mark("Kazrin")
  local hid = Fr:List()
  ok(not Fr:Find("Kazrin-Realm", hid) and (Fr.secretReads or 0) > 0, "a hidden name is left out, counted")
  GUILD[1].name = "Kazrin"; issecretvalue = nil
  local saveClub = C_Club; C_Club = nil
  local noGuild = Fr:List()
  ok(Fr.reads.guild.why == "api" and Fr:Find("Karro-Illidan", noGuild), "no club API: the guild is left out, the rest still listed")
  C_Club = saveClub
  -- Autocomplete: saved players first, then the others with their source.
  P:Save("Kael-Stormrage", 262)
  ok(#Fr:Matches("ka") == 3 and Fr:Matches("ka")[1].full == "Kaelith-Realm", "matches: names starting with the text, saved players left to their own list")

  -- The reserve dialog.
  UIp:Show("applicants"); RunTimers()
  UIp:OpenReserveDialog("reserve")
  local d = UIp.reserveDialog
  ok(d.nameNote:GetText() == "optional: type or browse" and d.browse:IsShown(), "the name box: a hint and a Browse button")
  d.name:SetText("ka"); UIp:ReserveNameChanged(true)
  local rows = {}
  for _, b in ipairs(d.sug.rows) do if b:IsShown() then rows[#rows + 1] = (b.text:GetText() or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end end
  ok(#rows == 4 and rows[1]:find("^Saved  Kael") and rows[2]:find("^Friend  Kaelith") and rows[3]:find("^Battle.net  Karro")
    and rows[4]:find("^Guild  Kazrin") and rows[4]:find("3120", 1, true), "suggestions: Saved first, then Friend, Battle.net, Guild (" .. table.concat(rows, " | ") .. ")")
  UIp:PickReserveFriend(Fr:Find("Karro-Illidan", list))
  ok(d.name:GetText() == "Karro-Illidan" and d.st.classFile == "DRUID" and d.st.specID == nil and d.spec.text:GetText():find("Pick their Druid spec", 1, true),
    "a Battle.net friend picked: the name, and the spec to pick from their class")
  local menu
  local oldShow = UIp.ShowMenu
  UIp.ShowMenu = function(_, _, it) menu = it end
  UIp:OpenReserveSpecMenu(d.spec)
  UIp.ShowMenu = oldShow
  local specIDs = {}
  for _, it in ipairs(menu) do if it.specID then specIDs[#specIDs + 1] = it.specID end end
  ok(menu[1].header and menu[1].text == "Druid: the spec they'll play" and table.concat(specIDs, ",") == "104,105,102,103",
    "the spec menu narrows to the Druid's specs")
  ok(d.save:IsShown(), "\"Save this player\" offered for a new name, as before")
  -- Browse: the list beside the dialog.
  d.browse:Click(); RunTimers()
  local fp = UIp.friendsPicker
  local function pickerText() local t = {} for i = 1, fp.list.used do t[#t + 1] = fp.list.pool[i]:GetText() or "" end return table.concat(t, "\n") end
  local pt = pickerText()
  local anchoredTo
  for _, pnt in ipairs(rawget(fp, "_points") or {}) do if pnt[1] == "TOPLEFT" then anchoredTo = pnt[2] end end
  ok(fp:IsShown() and anchoredTo == d and d.browse.active, "Browse opens the list beside the dialog")
  ok(pt:find("FRIENDS (2 ONLINE)", 1, true) and pt:find("BATTLE.NET (1 IN WOW)", 1, true)
    and pt:find("GUILD (2 ONLINE)", 1, true), "sections with the online people they can show (Thorn once, as a friend): " .. pt:gsub("\n", " / "))
  ok(not pt:find("Ilsa", 1, true) and not pt:find("Orrin", 1, true) and not pt:find("Lowbie", 1, true), "online and max level only by default")
  -- A saved player shows once, under Saved players, naming the other source.
  P:Save("Thorn-Area52", 73)
  UIp:RefreshFriendsPicker()
  pt = pickerText()
  local _, nThorn = pt:gsub("Thorn", "")
  ok(nThorn == 1 and pt:find("Friend", 1, true), "a saved friend shows once, under Saved players, with where else they are")
  fp.search:SetText("kaz"); fp.search._scripts.OnTextChanged(fp.search, true)
  pt = pickerText()
  ok(pt:find("Kazrin", 1, true) and not pt:find("Karro", 1, true), "search filters the names")
  fp.search:SetText(""); fp.search._scripts.OnTextChanged(fp.search, true)
  fp.offline:Click()
  pt = pickerText()
  ok(pt:find("Ilsa", 1, true) and pt:find("offline 2 days", 1, true), "Show offline lists them, dimmed, with how long")
  fp.offline:Click()
  local savedBefore = #P:List()
  UIp:PickFromFriendsPicker(Fr:Find("Kazrin-Realm", list))
  ok(d.name:GetText() == "Kazrin-Realm" and d.st.classFile == "MAGE" and fp:IsShown() and #P:List() == savedBefore,
    "picking from the list fills the dialog, keeps the list, saves nothing")
  d:Hide()
  ok(not fp:IsShown(), "closing the dialog closes its list")

  -- The Composition planner: the picker on its own, by role, then the spec.
  UIp:OpenFriendsPicker({ mode = "planner", slot = 1, role = "TANK" })
  pt = pickerText()
  ok(fp:IsShown() and tostring(fp.title:GetText()):find("PICK FOR THE TANK SLOT", 1, true), "planner: the picker on its own, for the tank slot")
  ok(tostring(fp.filterNote:GetText()):find("Classes that can tank", 1, true), "planner: says it shows classes that can tank: " .. tostring(fp.filterNote:GetText()))
  ok(pt:find("Karro", 1, true) and pt:find("Shen", 1, true) and pt:find("Kaelith", 1, true) and not pt:find("Kazrin", 1, true),
    "planner: only classes that can tank (a Mage left out)")
  UIp:PickFromFriendsPicker(Fr:Find("Karro-Illidan", list))
  ok(nsP.db.currentComp[1] == 104 and nsP.db.currentPeople[1] and nsP.db.currentPeople[1].full == "Karro-Illidan" and not fp:IsShown(),
    "a Druid for the tank slot: Guardian (their only tank spec), with their name; the picker closes")
  UIp:OpenFriendsPicker({ mode = "planner", slot = 3, role = "DAMAGER" })
  UIp.ShowMenu = function(_, _, it) menu = it end
  UIp:PickFromFriendsPicker(Fr:Find("Karro-Illidan", list))
  UIp.ShowMenu = oldShow
  specIDs = {}
  for _, it in ipairs(menu) do if it.specID then specIDs[#specIDs + 1] = it.specID end end
  ok(table.concat(specIDs, ",") == "102,103" and menu[1].header, "a Druid for a DPS slot: Balance or Feral to pick")
  for _, it in ipairs(menu) do if it.specID == 103 then it.onClick() end end
  ok(nsP.db.currentComp[3] == 103 and nsP.db.currentPeople[3].full == "Karro-Illidan" and #P:List() == savedBefore,
    "the planner slot gets the spec and the name; nothing saved")
  -- Verify: each source's counts, no names.
  local vt = nsP.Verify:Build()
  ok(vt:find("friends picker: friends 3 online (2 listed); Battle.net friends in WoW 1 online (1 listed); guild 3 online", 1, true),
    "verify: the picker's sources, counts only")
  ok(not vt:find("Karro", 1, true) and not vt:find("Kazrin", 1, true) and not vt:find("Kaelith", 1, true), "verify names nobody")

  -- 1.5.1 build review fixes.
  -- (a) Guild presence: only Online, Away and Busy are in game. OnlineMobile (the Battle.net app)
  -- and Unknown count as offline, so they're never offered as joining now.
  issecretvalue = nil
  GUILD = {
    { name = "Mob", classID = 8, level = 90, presence = 2 },
    { name = "Unk", classID = 3, level = 90, presence = 0 },
    { name = "Afk", classID = 11, level = 90, presence = 4 },
    { name = "Dnd", classID = 1, level = 90, presence = 5 },
    { name = "On", classID = 10, level = 90, presence = 1 },
  }
  Enum = Enum or {}
  local savedEnum = Enum.ClubMemberPresence
  for pass = 1, 2 do
    Enum.ClubMemberPresence = (pass == 1) and nil or { Unknown = 0, Online = 1, OnlineMobile = 2, Offline = 3, Away = 4, Busy = 5 }
    local g = {}
    for _, e in ipairs(Fr:List()) do if e.source == "guild" then g[#g + 1] = e.full:match("^[^%-]+") end end
    table.sort(g)
    ok(table.concat(g, ",") == "Afk,Dnd,On",
      "guild: Online, Away and Busy are in game; the phone app and Unknown aren't (" .. (pass == 1 and "fallback values" or "the game's Enum") .. "): " .. table.concat(g, ","))
    local off = {}
    for _, e in ipairs(Fr:List({ offline = true })) do if e.source == "guild" and not e.online then off[#off + 1] = e.full:match("^[^%-]+") end end
    table.sort(off)
    ok(table.concat(off, ",") == "Mob,Unk", "with Show offline, the phone app and Unknown are listed as offline")
  end
  Enum.ClubMemberPresence = savedEnum

  -- (b) The browse list reads the sources once per change, not per keystroke, and a burst of
  -- roster events rebuilds it once.
  UIp:OpenFriendsPicker({ mode = "reserve" })
  local fpk = UIp.friendsPicker
  local r0 = fpk.st.reads
  for _, t in ipairs({ "k", "ka", "kaz" }) do fpk.search:SetText(t); fpk.search._scripts.OnTextChanged(fpk.search, true) end
  ok(fpk.st.reads == r0, "typing in the search box filters the cached list (no new reads)")
  TIMERS = {}
  for _ = 1, 5 do nsP:Fire("FRIENDS_CHANGED") end
  ok(fpk.st.reads == r0 and #TIMERS == 1, "five roster events while open: one rebuild queued")
  RunTimers()
  ok(fpk.st.reads == r0 + 1, "the queued rebuild reads the sources once")
  fpk.offline:Click()
  ok(fpk.st.reads == r0 + 2, "Show offline reads them again (offline people are a different list)")

  -- (c) A saved player who isn't in your friends or guild: status unknown, so the row never
  -- shows them online.
  P:Save("Stranger-Faraway", 581)
  fpk.search:SetText("stranger"); fpk.search._scripts.OnTextChanged(fpk.search, true)
  local srow
  for i = 1, fpk.list.used do
    local t = fpk.list.pool[i]:GetText() or ""
    if t:find("Stranger", 1, true) then srow = { text = t } end
  end
  for i = 1, (fpk.list.bused or 0) do
    local b = fpk.list.bpool[i]
    if srow and type(b.tip) == "string" and b.tip:find("Stranger-Faraway", 1, true) then srow.tip = b.tip end
  end
  ok(srow and srow.text:find("StatusIcon-Offline", 1, true) and not srow.text:find("StatusIcon-Online", 1, true),
    "an unknown saved player isn't drawn as online")
  ok(srow and type(srow.tip) == "string" and srow.tip:find("online status unknown", 1, true), "its tooltip says the status is unknown")
  fpk:Hide()

  C_FriendList, C_BattleNet, BNGetNumFriends, C_Club, C_CreatureInfo, C_GuildInfo, IsInGuild = nil, nil, nil, nil, nil, nil, nil
  GetMaxLevelForPlayerExpansion, GetPlayerInfoByGUID = nil, nil
  APPLICANTS, APPLICANT_STATUS, LISTING, ROSTER, INSPECT_CACHE = {}, {}, nil, {}, {}
end

-- 83. The tour revamp and What's new (1.6.0, approved October 29, 2026): a five-step tour, one
-- step per tab; first-time tips (hosting, the boss window, a recorded key, the reserve dialog),
-- once each, with Show tips / Show tips again; What's new from CHANGELOG.md's Highlights blocks
-- (version compare with -beta, skipped versions, fresh installs, the header dot, Show me);
-- nothing in combat or inside a key.
do
  local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local t = f:read("*a"); f:close(); return t end
  local oldMeta = C_AddOns.GetAddOnMetadata
  local function bootAt(version, db)
    C_AddOns.GetAddOnMetadata = function(_, field) if field == "Version" then return version end return oldMeta() end
    EnsembleDB = db
    KEEP_TOUR, KEEP_TIPS = true, true
    local n = boot()
    KEEP_TOUR, KEEP_TIPS = nil, nil
    return n
  end

  -- (a) Versions.
  local n0 = boot()
  local WN = n0.WhatsNew
  ok(WN.Compare("1.6.0", "1.5.1") == 1 and WN.Compare("1.5.1", "1.6.0") == -1 and WN.Compare("1.6.0", "1.6.0") == 0,
    "versions compare by number")
  ok(WN.Compare("1.10.0", "1.9.9") == 1, "1.10.0 is newer than 1.9.9 (numbers, not text)")
  ok(WN.Compare("1.6.0-beta", "1.6.0") == -1 and WN.Compare("1.6.0", "1.6.0-beta") == 1 and WN.Compare("v1.6.0-beta", "1.6.0-beta") == 0,
    "a beta comes before its release; a leading v is fine")
  ok(WN.Compare("1.6.1-beta", "1.6.0") == 1, "a beta of a later version is newer than the release before it")
  ok(WN.Parse("dev") == nil and WN.Compare("dev", "1.6.0") == nil and WN.Parse("1.6") == nil and WN.Parse("1.6.0 beta") == nil,
    "anything that isn't a version is refused")

  -- (b) Highlights.lua matches CHANGELOG.md (the generator's own rules, read again here).
  local text = slurp(ADDON_DIR .. "/../CHANGELOG.md") or ""
  local fromLog = {}
  local pos = 1
  while true do
    local s0, e0, ver = text:find("\n## (%d+%.%d+%.%d+)[ \t]*\n", pos)
    if not s0 then break end
    local nextS = text:find("\n## ", e0, true)
    local body = text:sub(e0 + 1, (nextS or #text + 1) - 1)
    local hs, he = body:find("### Highlights[ \t]*\n")
    if hs then
      local stop = body:find("\n#", he, true)
      local block = body:sub(he + 1, stop or #body)
      local items = {}
      for line in block:gmatch("[^\n]+") do
        local title, rest = line:match("^%- %*%*(.-)%*%*%s*(.-)%s*$")
        if title then
          local show = rest:match("<!%-%-%s*show:%s*([%w_-]+)%s*%-%->")
          rest = rest:gsub("%s*<!%-%-.-%-%->", "")
          title = title:gsub("[:%.]+$", "")
          rest = rest:sub(1, 1):upper() .. rest:sub(2)
          items[#items + 1] = { title = title, text = rest, show = show }
        end
      end
      if #items > 0 then fromLog[#fromLog + 1] = { version = ver, items = items } end
    end
    pos = e0
  end
  local same = #fromLog == #(n0.HIGHLIGHTS or {}) and #fromLog > 0
  for i, g in ipairs(fromLog) do
    local h = n0.HIGHLIGHTS[i]
    same = same and h and h.version == g.version and #h.items == #g.items
    for j, it in ipairs(g.items) do
      local hi = h and h.items[j]
      same = same and hi and hi.title == it.title and hi.text == it.text and hi.show == it.show
    end
  end
  ok(same, "Highlights.lua matches CHANGELOG.md's Highlights blocks (run tools/make_highlights.py)")
  ok(fromLog[1] and fromLog[1].version == "1.7.0" and fromLog[#fromLog].version == "1.6.0", "newest first: 1.7.0's highlights, down to 1.6.0's (the first)")
  local showOK = true
  for _, g in ipairs(n0.HIGHLIGHTS) do
    for _, it in ipairs(g.items) do if it.show and not WN.SHOW_ME[it.show] then showOK = false end end
  end
  ok(showOK, "every Show me target in the changelog exists")
  ok((slurp(ADDON_DIR .. "/Ensemble.toc") or ""):find("\nHighlights.lua\nTour.lua", 1, true), "Highlights.lua loads before Tour.lua")

  -- (c) The tour: five steps, one per tab, each naming the tab's question, each outlining
  -- something on the tab it shows.
  local Tour = n0.Tour
  local tabsSeen, titlesOK, onTab = {}, true, true
  ok(#Tour.STEPS == 5, "five tour steps")
  local UI0 = n0.UI
  UI0:Show(); RunTimers()
  Tour:Start()
  for i, st in ipairs(Tour.STEPS) do
    if i > 1 then Tour.frame.next:Click() end
    tabsSeen[#tabsSeen + 1] = st.tab
    titlesOK = titlesOK and st.title:find("?", 1, true) ~= nil
    local first = st.target()
    onTab = onTab and UI0.currentTab == st.tab and first ~= nil and Tour.hl:IsShown()
  end
  ok(table.concat(tabsSeen, ",") == "composition,applicants,dungeons,plan,history", "one step per tab, History included")
  ok(titlesOK, "each step names its tab's question")
  ok(onTab, "each step shows its tab and outlines something on it")
  Tour.frame.next:Click()
  ok(not Tour:IsActive(), "Done ends the tour")
  -- The callout grows with the text size and stays inside the window.
  ok(Tour:CalloutWidth() == 300, "callout 300 px wide at 100%")
  n0.db.settings.textSize = 125
  ok(Tour:CalloutWidth() == 375, "callout 375 px wide at 125%")
  n0.db.settings.textSize = 100
  local win = { l = 0, r = 952, t = 600, b = 0 }
  ok(Tour.Place({ l = 20, r = 400, t = 520, b = 300 }, win, 300, 140) == "below", "room below the target: below")
  ok(Tour.Place({ l = 20, r = 400, t = 300, b = 60 }, win, 300, 140) == "above", "room only above: above")
  ok(Tour.Place({ l = 12, r = 420, t = 540, b = 12 }, win, 300, 140) == "right", "a tall target with room beside it: beside it")
  local where = Tour.Place({ l = 12, r = 940, t = 540, b = 12 }, win, 375, 200)
  ok(where == "inside", "a target that fills the smallest window: the callout goes inside it, never off the window")
  local _, side = Tour.Place({ l = 700, r = 940, t = 520, b = 300 }, win, 300, 140)
  ok(side == "RIGHT", "near the window's right edge the callout aligns right")
  -- Placement with real positions: the History step at the smallest window ends up inside.
  rawset(UI0.frame, "_left", 0); rawset(UI0.frame, "_right", 952); rawset(UI0.frame, "_top", 600); rawset(UI0.frame, "_bottom", 0)
  local runs = UI0.hp.runs.sf
  rawset(runs, "_left", 12); rawset(runs, "_right", 520); rawset(runs, "_top", 520); rawset(runs, "_bottom", 12)
  Tour:Start(); for _ = 1, 4 do Tour.frame.next:Click() end
  ok(Tour.step == 5 and Tour.frame.placed ~= "above" and Tour.frame.placed ~= "below",
    "the History step at the smallest window isn't pushed off the window (" .. tostring(Tour.frame.placed) .. ")")
  Tour:Stop()
  -- Never in combat or inside a key: the first open waits.
  n0.db.tourSeen = nil
  UI0:Hide()
  InCombatLockdown = function() return true end
  UI0:Show(); RunTimers()
  ok(not Tour:IsActive() and not n0.db.tourSeen, "no tour in combat; it waits")
  InCombatLockdown = function() return false end
  ACTIVE_CHALLENGE = 2
  UI0:Hide(); UI0:Show(); RunTimers()
  ok(not Tour:IsActive() and not n0.db.tourSeen, "no tour inside a key")
  ACTIVE_CHALLENGE = nil
  UI0:Hide(); UI0:Show(); RunTimers()
  ok(Tour:IsActive() and n0.db.tourSeen, "the next open after the key: the tour")
  Tour:Stop(); UI0:Hide()

  -- (d) A fresh install: the tour, no What's new; the version is recorded.
  local nF = bootAt("1.6.0", nil)
  ok(nF.db.lastSeenVersion == "1.6.0", "fresh install records the installed version")
  ok(not nF.WhatsNew:HasUnseen(), "fresh install: nothing unseen")
  nF.UI:Show(); RunTimers()
  ok(nF.Tour:IsActive() and not (nF.UI.whatsNew and nF.UI.whatsNew:IsShown()), "fresh install: the tour, not What's new")
  ok(not nF.UI.whatsNewBtn.dot:IsShown(), "fresh install: no dot")
  nF.Tour:Stop(); nF.UI:Hide()

  -- (e) Updating from before 1.6.0 (the tour was seen): What's new once, then a quiet button.
  local nU = bootAt("1.6.0", { tourSeen = true })
  ok(nU.db.lastSeenVersion == nU.WhatsNew.BEFORE_TRACKING, "an existing player starts from before version tracking")
  ok(nU.WhatsNew:HasUnseen() and nU.WhatsNew:Unseen()[1].version == "1.6.0", "1.6.0's highlights are unseen")
  nU.UI:Show(); RunTimers()
  local wnp = nU.UI.whatsNew
  ok(wnp and wnp:IsShown() and not nU.Tour:IsActive(), "the first open after the update shows What's new, not the tour")
  local listText = {}
  for i = 1, wnp.list.used do listText[#listText + 1] = wnp.list.pool[i]:GetText() or "" end
  listText = table.concat(listText, "\n")
  ok(listText:find("1.6.0", 1, true) and listText:find("A new tour", 1, true) and listText:find("Show me", 1, true),
    "the panel lists 1.6.0's highlights with Show me")
  ok(nU.db.lastSeenVersion == "1.6.0" and not nU.UI.whatsNewBtn.dot:IsShown(), "opened: seen, no dot")
  wnp:Hide(); nU.UI:Hide(); nU.UI:Show(); RunTimers()
  ok(not wnp:IsShown(), "shown once: the next open is quiet")
  -- The button opens it any time (the list from before, under no NEW tag).
  nU.UI.whatsNewBtn:Click()
  ok(wnp:IsShown(), "the header button opens it")
  -- Show me: the panel closes and a one-step tour points at the spot.
  local showRow
  for i = 1, wnp.list.bused do
    local b = wnp.list.bpool[i]
    if b:IsShown() and b._scripts.OnClick then showRow = showRow or b end
  end
  showRow:Click()
  ok(not wnp:IsShown() and nU.Tour:IsActive() and #nU.Tour.steps == 5, "the tour highlight's Show me runs the tour")
  nU.Tour:Stop()
  nU.WhatsNew:ShowMe("whatsnew")
  ok(nU.Tour:IsActive() and #nU.Tour.steps == 1 and nU.Tour.steps[1].target() == nU.UI.whatsNewBtn
    and nU.Tour.frame.next.text:GetText() == "Done" and not nU.Tour.frame.skip:IsShown(),
    "a one-step Show me outlines the What's new button, with Done only")
  nU.Tour:Stop()
  nU.WhatsNew:ShowMe("tips")
  ok(nU.UI.currentTab == "settings" and nU.UI.settingsSection == "general" and nU.Tour.steps[1].target() == nU.UI.tipsRow,
    "Show me for tips opens Settings > General on the tips row")
  nU.Tour:Stop(); nU.UI:Hide()
  ok(nU.WhatsNew:ShowMe("nope") == false, "an unknown Show me does nothing")

  -- (f) Skipped versions: every one since the last seen, newest first; never a future one.
  local nS = bootAt("1.8.0", { tourSeen = true, lastSeenVersion = "1.6.0" })
  nS.HIGHLIGHTS = {
    { version = "1.9.0", items = { { title = "Future", text = "Not yet." } } },
    { version = "1.7.0", items = { { title = "Seven", text = "From 1.7.0." } } },
    { version = "1.8.0", items = { { title = "Eight", text = "From 1.8.0." } } },
    { version = "1.6.0", items = { { title = "Six", text = "Already seen." } } },
  }
  local un = nS.WhatsNew:Unseen()
  ok(#un == 2 and un[1].version == "1.8.0" and un[2].version == "1.7.0", "skipped versions: both, newest first, not the future one")
  nS.UI:Show(); RunTimers()
  local L = nS.UI.whatsNew.list
  local all = {}
  for i = 1, L.used do all[#all + 1] = L.pool[i]:GetText() or "" end
  all = table.concat(all, "\n")
  local p8, p7, pE, p6 = all:find("Eight", 1, true), all:find("Seven", 1, true), all:find("EARLIER", 1, true), all:find("Six", 1, true)
  ok(p8 and p7 and pE and p6 and p8 < p7 and p7 < pE and pE < p6 and not all:find("Future", 1, true),
    "the panel: new versions first, then Earlier, nothing from a later version")
  nS.UI.whatsNew:Hide(); nS.UI:Hide()
  -- A version without highlights opens nothing; a beta of the same version doesn't count as newer.
  local nN = bootAt("1.8.1", { tourSeen = true, lastSeenVersion = "1.8.0" })
  nN.HIGHLIGHTS = { { version = "1.8.0", items = { { title = "Eight", text = "x" } } } }
  ok(not nN.WhatsNew:HasUnseen(), "a version with no highlights (minor fixes) shows nothing")
  local nB = bootAt("1.8.0", { tourSeen = true, lastSeenVersion = "1.8.0-beta" })
  nB.HIGHLIGHTS = { { version = "1.8.0", items = { { title = "Eight", text = "x" } } } }
  ok(nB.WhatsNew:HasUnseen(), "from the 1.8.0 beta to the release, 1.8.0's highlights are new")

  -- (g) Opened on a tab (a new listing), in combat or inside a key: the dot waits.
  local nD = bootAt("1.6.0", { tourSeen = true })
  nD.UI:Show("applicants"); RunTimers()
  ok(not (nD.UI.whatsNew and nD.UI.whatsNew:IsShown()) and nD.UI.whatsNewBtn.dot:IsShown(), "opened on a tab: no panel, the dot shows")
  nD.UI:Hide()
  InCombatLockdown = function() return true end
  nD.UI:Show(); RunTimers()
  ok(not (nD.UI.whatsNew and nD.UI.whatsNew:IsShown()), "no What's new in combat")
  InCombatLockdown = function() return false end
  nD.UI:Hide(); ACTIVE_CHALLENGE = 2
  nD.UI:Show(); RunTimers()
  ok(not (nD.UI.whatsNew and nD.UI.whatsNew:IsShown()) and nD.UI.whatsNewBtn.dot:IsShown(), "none inside a key; the dot stays")
  ACTIVE_CHALLENGE = nil
  nD.UI:Hide(); nD.UI:Show(); RunTimers()
  ok(nD.UI.whatsNew:IsShown() and not nD.UI.whatsNewBtn.dot:IsShown(), "after the key, the next plain open shows it")
  nD.UI.whatsNew:Hide(); nD.UI:Hide()
  -- Never on login: nothing opens the window by itself.
  ok(not nD.UI.frame:IsShown(), "What's new never opens the window by itself")
  -- A full reset isn't an update: What's new stays seen, tips and the tour start over.
  nD.db.tipsSeen = { hosting = true }
  nD:ResetDB()
  ok(nD.db.lastSeenVersion == "1.6.0" and nD.db.tipsSeen == nil and nD.db.tourSeen == nil, "a reset keeps What's new seen, forgets tips and the tour")

  -- (h) Saved data and settings.
  local nZ = bootAt("1.6.0", { tourSeen = "yes", tipsSeen = { hosting = true, [3] = true, history = "no" }, lastSeenVersion = 7,
    settings = { tips = "maybe" } })
  ok(nZ.db.tipsSeen.hosting == true and nZ.db.tipsSeen[3] == nil and nZ.db.tipsSeen.history == nil, "seen tips cleaned")
  ok(nZ.db.tourSeen == nil and nZ.db.settings.tips == true, "bad tour flag dropped, tips setting back to on")
  ok(nZ.db.lastSeenVersion == "1.6.0", "a bad saved version is dropped (then recorded fresh)")
  local gen = table.concat(nZ.UI.SECTION_KEYS.general, ",")
  ok(gen:find("tips", 1, true), "General's Reset section covers Show tips")
  nZ.db.settings.tips = false
  nZ.UI:ResetSettingsSection("general")
  ok(nZ.db.settings.tips == true, "Reset section turns tips back on")

  -- (i) First-time tips: each trigger once, one at a time.
  local nT = bootAt("1.6.0", { tourSeen = true, lastSeenVersion = "1.6.0" })
  local T, UIT = nT.Tour, nT.UI
  local function tipID() return T.tipShowing and T.tipShowing.id or nil end
  -- History: a recorded key and the window open elsewhere.
  UIT:Show("composition"); RunTimers()
  ok(tipID() == nil, "no tip before anything applies")
  nT.db.history = { { dungeon = "MurderRow", level = 10, result = "timed", time = 0 } }
  nT:Fire("HISTORY_CHANGED"); RunTimers()
  ok(tipID() == "history" and T.tip:IsShown() and T.tip.hl:IsShown() and nT.db.tipsSeen.history == true,
    "a recorded key: the History tip on the History tab, saved as seen")
  ok(T.tipShowing.target() == UIT.tabButtons.history, "it outlines the History tab")
  T.tip.next:Click()
  ok(not T.tip:IsShown() and tipID() == nil, "Got it closes it")
  UIT:Refresh()
  ok(tipID() == nil, "shown once")
  -- Hosting: a listing, the Applicants tab with the Fill group band.
  LISTING = "Murder Row (Mythic Keystone)"
  APPLICANTS = {}
  nT.Tracker:Enable(); nT.Tracker:Rescan()
  UIT:Show("applicants"); RunTimers()
  ok(tipID() == "hosting" and T.tipShowing.target() == UIT.ap.band, "first listing: the Fill group tip on the band")
  -- One at a time: the boss window's tip waits while this one shows.
  nT.BossWindow:Show()
  ok(tipID() == "hosting" and not nT.db.tipsSeen.bosswindow, "one tip at a time")
  T:HideTip()
  -- The boss window (its own window: the tip takes its strata, above it).
  nT.BossWindow:Hide(); nT.BossWindow:Show()
  ok(tipID() == "bosswindow" and T.tip:GetFrameStrata() == nT.BossWindow.frame:GetFrameStrata()
    and T.tip:GetFrameLevel() > nT.BossWindow.frame:GetFrameLevel(), "the boss window tip sits above the boss window")
  nT.BossWindow:Hide()
  ok(tipID() == nil and not T.tip:IsShown(), "the tip closes with its window")
  -- The reserve dialog: reserve mode only.
  UIT:OpenReserveDialog("save")
  ok(tipID() == nil, "no reserve tip when adding a saved player")
  UIT.reserveDialog:Hide()
  UIT:OpenReserveDialog("reserve")
  local a, b
  if T.tipShowing then a, b = T.tipShowing.target() end
  ok(tipID() == "reserve" and a == UIT.reserveDialog.name and b == UIT.reserveDialog.browse
    and T.tip:GetFrameStrata() == "DIALOG", "first reserve: the tip on the name box and Browse, over the dialog")
  UIT.reserveDialog:Hide()
  ok(tipID() == nil, "closing the dialog closes its tip")
  ok(nT.db.tipsSeen.hosting and nT.db.tipsSeen.bosswindow and nT.db.tipsSeen.reserve and nT.db.tipsSeen.history, "every tip seen once")
  -- Show tips again, combat and keys, the setting, the tour and What's new (the main window
  -- closed, so only the boss window's tip applies).
  UIT:Hide()
  T:ResetTips()
  InCombatLockdown = function() return true end
  nT.BossWindow:Show()
  ok(tipID() == nil, "no tip in combat")
  InCombatLockdown = function() return false end
  nT:Fire("BOSS_COMBAT", false); RunTimers()
  ok(tipID() == "bosswindow", "after combat, the waiting tip shows")
  nT:Fire("BOSS_COMBAT", true)
  ok(tipID() == nil and not T.tip:IsShown(), "combat starting hides a tip")
  nT.BossWindow:Hide()
  T:ResetTips()
  ACTIVE_CHALLENGE = 2
  nT.BossWindow:Show()
  ok(tipID() == nil, "no tip inside a key")
  ACTIVE_CHALLENGE = nil
  nT.BossWindow:Hide()
  T:ResetTips()
  nT.db.settings.tips = false
  nT.BossWindow:Show()
  ok(tipID() == nil, "Show tips off: none")
  nT.BossWindow:Hide()
  nT.db.settings.tips = true
  T:Start()
  nT.BossWindow:Show()
  ok(tipID() == nil, "no tip during the tour")
  T:Stop(); nT.BossWindow:Hide()
  UIT:ShowWhatsNew()
  nT.BossWindow:Show()
  ok(tipID() == nil, "no tip over What's new")
  UIT.whatsNew:Hide(); RunTimers()
  ok(tipID() == "bosswindow", "after What's new closes, the tip shows")
  T.tip.skip:Click()
  ok(nT.db.settings.tips == false and not T.tip:IsShown(), "No more tips turns tips off")
  nT.BossWindow:Hide()
  -- Settings > General: the row and the button.
  UIT:OpenSettings("general")
  ok(UIT.tipsRow and UIT.tipsReset and UIT.tipsRow.Sync, "Settings > General has Show tips and Show tips again")
  UIT.tipsRow:Click()
  ok(nT.db.settings.tips == true, "the row turns tips back on")
  nT.db.tipsSeen = { reserve = true }
  UIT.tipsReset:Click()
  ok(next(nT.db.tipsSeen) == nil and UIT.tipsResetNote:GetText():find("show again", 1, true), "Show tips again forgets every seen tip")
  UIT:Hide()
  -- No names, no API without a guard: the tips read only our own state and frames.
  local src = slurp(ADDON_DIR .. "/Tour.lua") or ""
  ok(not src:find("PVEFrame", 1, true) and not src:find("LFGListFrame", 1, true), "tips never anchor to Blizzard's frames")
  ok(src:find("pcall(C_ChallengeMode.GetActiveChallengeMapID)", 1, true) ~= nil, "the key check is guarded")

  C_AddOns.GetAddOnMetadata = oldMeta
  APPLICANTS, APPLICANT_STATUS, LISTING, ROSTER = {}, {}, nil, {}
  InCombatLockdown = function() return false end
  ACTIVE_CHALLENGE = nil
end

-- 84. The companion hook (November 6, 2026, approved by the author): the namespace is published
-- as EnsembleCore so an optional folder that depends on Ensemble (the raid test module) can use the
-- addon's code natively; the shared widgets are on UI.Kit.
do
  local nH = boot()
  ok(EnsembleCore == nH, "EnsembleCore is this load's namespace")
  ok(EnsembleCore.UI and EnsembleCore.UD and EnsembleCore.Util and EnsembleCore.On, "the namespace carries the modules")
  local K = nH.UI.Kit
  for _, k in ipairs({ "Panel", "Tab", "Dropdown", "AccentText", "SliderCtl", "EditBox", "Check", "SetSpecIcon",
                       "SpecLabel", "LineList", "PageFrame", "Button", "FlatButton", "Text", "Skin", "Accent" }) do
    ok(type(K[k]) == "function", "UI.Kit." .. k .. " is published")
  end
end


-- 85. 1.6.5: the review fixes (B1-B7, S1, S4, S8, S10), approved November 9-11, 2026.
do
  local savedRoster, savedListing, savedApps = ROSTER, LISTING, APPLICANTS
  -- B1: the level of the key that is running, not the keystone in your bags.
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, APPLICANTS = nil, {}
  OWNED_KEY, OWNED_LEVEL = 588, 9                      -- your own Altar of Fangs +9
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES = 250, 14, { 9, 10, 147 }   -- inside a Temple +14
  local n1 = boot()
  local AF, Fit1 = n1.Affixes, n1.ApplicantFit
  local k, lv, ids = n1:ActiveKey()
  ok(k == "TempleOfSethraliss" and lv == 14 and #ids == 3, "B1: the running key is read (dungeon, level, affix IDs)")
  ok(AF:KeyLevel("TempleOfSethraliss") == 14, "B1: affixes use the running key's level")
  local gl, gsrc = Fit1:GetKeyLevel("TempleOfSethraliss")
  ok(gl == 14 and gsrc == "the running key", "B1: ratings use it too, with its source label")
  ok(AF:KeyLevel("AltarOfFangs") == 9 and select(2, Fit1:GetKeyLevel("AltarOfFangs")) == "your keystone",
    "B1: another dungeon still reads your own keystone")
  local savedAffixes = CURRENT_AFFIXES
  CURRENT_AFFIXES = { 158, 10, 9, 147 }; AF:Refresh()   -- Voidbound, Fortified, Tyrannical, Guile
  local at14, at4 = {}, {}
  for _, a in ipairs(AF:Active(AF:KeyLevel("TempleOfSethraliss"))) do at14[#at14 + 1] = tostring(a.id) end
  for _, a in ipairs(AF:Active(4)) do at4[#at4 + 1] = tostring(a.id) end
  ok(#at14 > #at4 and #AF:Active(14) == #at14, "B1: the affix list is the one for +14 (" .. table.concat(at14, ",") .. "), not a low key's (" .. table.concat(at4, ",") .. ")")
  CURRENT_AFFIXES = savedAffixes; AF:Refresh()
  -- 1.7.2: the running key's level wins over one set by hand (up to 1.7.1 the hand-set one did).
  n1:SetKeyLevel("TempleOfSethraliss", 17)
  ok(AF:KeyLevel("TempleOfSethraliss") == 14 and select(2, Fit1:GetKeyLevel("TempleOfSethraliss")) == "the running key", "B1: a level set by hand doesn't override the running key")
  local vt1 = n1.Verify:Build()
  ok(vt1:find("[OK] running key: Temple of Sethraliss +14, affix IDs 9, 10, 147", 1, true), "B1: the checks name the running key")
  local savedSecret = issecretvalue
  issecretvalue = function(v) return v == 14 end
  ok(select(2, n1:ActiveKey()) == nil and AF:KeyLevel("TempleOfSethraliss") == nil, "B1: a hidden level reads as unknown, no error")
  issecretvalue = savedSecret
  local gak = C_ChallengeMode.GetActiveKeystoneInfo
  C_ChallengeMode.GetActiveKeystoneInfo = nil
  ok(n1:ActiveKey() == nil and n1.Verify:Build():find("[WARN] C_ChallengeMode.GetActiveKeystoneInfo missing", 1, true), "B1: a missing function is a WARN")
  C_ChallengeMode.GetActiveKeystoneInfo = gak
  ACTIVE_CHALLENGE = nil
  ok(n1:ActiveKey() == nil and AF:KeyLevel("TempleOfSethraliss") == nil, "B1: outside a key nothing is assumed from it")
  OWNED_KEY, OWNED_LEVEL = nil, nil

  -- B2 and S4: spec changes while nothing holds the tracker; an application's spec is confirmed.
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "G-B", name = "Bob", class = "PALADIN", role = "HEALER" },
  }
  INSPECT_CACHE = { ["G-B"] = 65 }
  local n2 = boot()
  local T = n2.Tracker
  local function specOf() for _, m in ipairs(T.members) do if m.guid == "G-B" then return m.specID end end end
  T:Acquire("t85"); T:Rescan(); RunTimers()
  ok(specOf() == 65, "B2: spec read while held")
  T:Release("t85")
  ok(#T.members == 0 and #T.applicants == 0 and not T.enabled, "B3: the roster is emptied when the last owner lets go")
  -- Window closed: Bob switches to Retribution.
  ROSTER.party1.role = "DAMAGER"; INSPECT_CACHE["G-B"] = 0
  local watch = T.specWatch
  ok(T.specWatchOK and watch._events.PLAYER_SPECIALIZATION_CHANGED, "B2: the spec-change listener is always registered")
  watch._scripts.OnEvent(watch, "PLAYER_SPECIALIZATION_CHANGED", "party1")
  NOTIFIED = {}
  T:Acquire("t85"); T:Rescan(); RunTimers()
  ok(specOf() == nil and #NOTIFIED > 0, "B2: reopened, the old spec is gone and an inspect is queued")
  watch._scripts.OnEvent(watch, "PLAYER_SPECIALIZATION_CHANGED", nil)
  ok((T.rescanErrors or 0) == 0, "B2: an event without a unit is ignored")
  -- A cached spec whose role differs from the assigned role is dropped once, then kept if an inspect confirms it.
  local fr
  for _, f in ipairs(ALLFRAMES) do if f._events and f._events.PLAYER_SPECIALIZATION_CHANGED and f._events.INSPECT_READY then fr = f end end
  INSPECT_CACHE["G-B"] = 65
  NOTIFIED = {}
  fr._scripts.OnEvent(fr, "INSPECT_READY", "G-B"); T:Rescan(); RunTimers()   -- Holy read, assigned DAMAGER
  ok(specOf() == nil and #NOTIFIED > 0, "B2: a cached spec whose role differs from the assigned role is dropped and inspected again")
  fr._scripts.OnEvent(fr, "INSPECT_READY", "G-B"); T:Rescan(); RunTimers()   -- the inspect says Holy again
  T:Rescan(); RunTimers()
  ok(specOf() == 65, "B2: a spec an inspect confirmed stays even when the assigned role differs (" .. tostring(specOf()) .. ")")
  T:Release("t85")
  ROSTER.party1.role = "HEALER"; INSPECT_CACHE["G-B"] = 65
  T:Acquire("t85"); T:Rescan(); RunTimers()
  ROSTER.party1.role = "DAMAGER"                      -- changed spec unseen; no event reached us
  INSPECT_CACHE["G-B"] = 0
  n2.Tracker:ForgetSpec("party1"); INSPECT_CACHE["G-B"] = 65; T:Rescan(); RunTimers()
  T:Release("t85")

  -- S4: a spec taken from an application queues one confirming inspect.
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING = "Altar of Fangs (Mythic Keystone)"
  APPLICANTS = { [1] = { { name = "Bob", class = "PALADIN", role = "HEALER", spec = 65 } } }
  INSPECT_CACHE = {}
  local n3 = boot()
  local T3 = n3.Tracker
  T3:Acquire("t85"); T3:Rescan(); RunTimers()
  ok(T3:SpecNameCount() == 1, "S4: the application's spec is remembered by name")
  APPLICANTS = {}
  ROSTER.party1 = { guid = "G-B", name = "Bob", class = "PALADIN", role = "HEALER" }
  NOTIFIED = {}
  T3:Rescan(); RunTimers()
  local got
  for _, m in ipairs(T3.members) do if m.guid == "G-B" then got = m.specID end end
  ok(got == 65 and #NOTIFIED == 1 and T3:SpecNameCount() == 0, "S4: joined with the application's spec, and one inspect confirms it")
  NOTIFIED = {}
  local fr3
  for _, f in ipairs(ALLFRAMES) do if f._events and f._events.PLAYER_SPECIALIZATION_CHANGED and f._events.INSPECT_READY then fr3 = f end end
  INSPECT_CACHE["G-B"] = 70; ROSTER.party1.role = "DAMAGER"
  fr3._scripts.OnEvent(fr3, "INSPECT_READY", "G-B"); T3:Rescan(); RunTimers()
  for _, m in ipairs(T3.members) do if m.guid == "G-B" then got = m.specID end end
  ok(got == 70, "S4: the inspect's answer replaces the application's spec")
  -- S10: names from old applications are trimmed.
  APPLICANTS = { [2] = { { name = "Cy", class = "MAGE", role = "DAMAGER", spec = 63 } } }
  T3:Rescan(); RunTimers()
  APPLICANTS = {}
  NOW = NOW + 400
  T3:Rescan(); RunTimers()
  ok(T3:SpecNameCount() == 0, "S10: an application's spec is dropped five minutes after it was last seen")
  T3:Release("t85")
  LISTING = nil

  -- B3: a run is never saved with the previous group's roster.
  ROSTER = {
    player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "O1", name = "Old", class = "PRIEST", role = "HEALER" },
    party2 = { guid = "O2", name = "Older", class = "MAGE", role = "DAMAGER" },
  }
  INSPECT_CACHE = { O1 = 257, O2 = 63 }
  local n4 = boot()
  local H4, T4 = n4.History, n4.Tracker
  T4:Acquire("t85"); T4:Rescan(); RunTimers()
  n4.db.activeRun = { comp = {} }
  H4:Snapshot()
  ok(#n4.db.activeRun.comp == 3 and n4.db.activeRun.comp[2].full ~= nil, "B3: the old group is in the snapshot")
  -- A new group, no spec read yet (fewer known than before).
  ROSTER.party1 = { guid = "N1", name = "Nia", class = "DRUID", role = "HEALER" }
  ROSTER.party2 = { guid = "N2", name = "Noor", class = "HUNTER", role = "DAMAGER" }
  INSPECT_CACHE = {}
  T4:Rescan(); RunTimers()
  H4:Snapshot()
  local names = {}
  for _, p in ipairs(n4.db.activeRun.comp) do names[#names + 1] = tostring(p.name) end
  local joined = table.concat(names, ",")
  ok(joined:find("Nia", 1, true) and joined:find("Noor", 1, true) and not joined:find("Old", 1, true),
    "B3: a different set of players replaces the saved one even with fewer specs read (" .. joined .. ")")
  -- The same players with names hidden later keep the earlier names.
  local realName = UnitName
  UnitName = function(u) if u == "player" then return realName(u) end return nil end
  T4:Rescan(); RunTimers(); H4:Snapshot()
  UnitName = realName
  names = {}
  for _, p in ipairs(n4.db.activeRun.comp) do names[#names + 1] = tostring(p.full or p.name) end
  ok(table.concat(names, ","):find("Nia", 1, true) ~= nil, "B3: hidden names don't look like new players (" .. table.concat(names, ",") .. ")")
  n4.db.activeRun = nil
  T4:Release("t85")

  -- B4, B5, B7: tips, the tour and What's new.
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  KEEP_TIPS = true
  local savedDB = EnsembleDB
  EnsembleDB = { tourSeen = true, lastSeenVersion = "0.0.0", history = { { key = "AltarOfFangs", level = 10, result = "timed", comp = {} } } }
  local n5 = boot()
  KEEP_TIPS = nil
  local Tour5, UI5 = n5.Tour, n5.UI
  ok(n5.db.tipsSeen.history == true and n5.db.tipsBaseline == true, "B7: with keys already recorded, the first-key tip is marked seen at login")
  n5.db.tipsSeen.history = nil                        -- as an updating 1.6.0 player would have it
  n5.VERSION = "1.6.0"
  UI5:Show(); RunTimers()
  ok(UI5.whatsNew and UI5.whatsNew:IsShown() and not Tour5.tipShowing and n5.db.tipsSeen.history == nil,
    "B4: What's new opens alone; no tip is used up under it")
  UI5.whatsNew:Hide(); RunTimers()
  UI5:SetTab("plan"); RunTimers()
  ok(Tour5.tipShowing and Tour5.tipShowing.id == "history", "the tip shows once What's new is closed")
  UI5:SetTab("history"); RunTimers()
  ok(not Tour5.tipShowing, "B5: the tip goes when what it points at no longer applies (its tab opened)")
  -- A fresh install keeps the tip for its first key.
  EnsembleDB = nil
  KEEP_TIPS = true
  local n6 = boot()
  KEEP_TIPS = nil
  ok(n6.db.tipsBaseline == true and not n6.db.tipsSeen.history, "B7: a new player keeps the first-key tip")
  -- B5: a hand tab click during the tour.
  local Tour6, UI6 = n6.Tour, n6.UI
  n6.db.tourSeen = true; n6.db.lastSeenVersion = n6.VERSION; n6.db.settings.tips = false
  UI6:Show(); RunTimers()
  Tour6:Start(); RunTimers()
  ok(Tour6:IsActive() and Tour6.step == 1, "the tour runs")
  UI6:SetTab("plan"); RunTimers()
  ok(Tour6:IsActive() and Tour6.step == 4 and UI6.currentTab == "plan", "B5: clicking a tab moves the tour to that tab's step (" .. tostring(Tour6.step) .. ")")
  UI6:SetTab("settings"); RunTimers()
  ok(not Tour6:IsActive(), "B5: a tab without a step ends the tour")
  Tour6:Start(); RunTimers()
  Tour6:Go(3); RunTimers()
  ok(Tour6:IsActive() and Tour6.step == 3 and UI6.currentTab == "dungeons", "the tour's own tab changes don't end it")
  Tour6:Stop()
  EnsembleDB = savedDB

  -- B6: a finished dungeon re-entered opens on its first boss.
  local n7 = boot()
  local BC = n7.BossCards
  local nb = #BC:Bosses("TempleOfSethraliss")
  local function saveProgress(killedUpTo, index)
    local killed = {}
    for i = 1, killedUpTo do killed[i] = true end
    n7.db.bossProgress = { dk = "TempleOfSethraliss", at = time(), killed = killed, index = index }
    BC:Leave()
  end
  ACTIVE_CHALLENGE = nil
  saveProgress(nb, nb)
  BC:Enter("TempleOfSethraliss")
  ok(next(BC.state.killed) == nil and BC.state.index ~= nb, "B6: all bosses dead and no key running: starts fresh (boss " .. tostring(BC.state.index) .. ")")
  -- A boss still alive: progress comes back.
  saveProgress(1, 2)
  BC:Enter("TempleOfSethraliss")
  ok(BC.state.killed[1] == true and BC.state.index == 2, "B6: with a boss still alive the progress is restored")
  -- A running key restores even an all-dead save (a /reload at the end of a key).
  saveProgress(nb, nb)
  ACTIVE_CHALLENGE = 250
  BC:Enter("TempleOfSethraliss")
  ok(BC.state.killed[nb] == true, "B6: while a key is running the progress is restored")
  local bf
  for _, f in ipairs(ALLFRAMES) do if f._events and f._events.ENCOUNTER_START and f._events.CHALLENGE_MODE_COMPLETED then bf = f end end
  ok(bf ~= nil, "B6: boss cards listen for the key's completion")
  bf._scripts.OnEvent(bf, "CHALLENGE_MODE_COMPLETED")
  ok(n7.db.bossProgress == nil, "B6: completing the key clears the saved progress")
  ACTIVE_CHALLENGE = nil

  -- S1: a setting of the wrong type is replaced by its default, group by group.
  local function bootWith(settings)
    local keep = EnsembleDB
    EnsembleDB = { settings = settings, tourSeen = true }
    local n = boot()
    EnsembleDB = keep
    return n
  end
  local cases = {
    { "window", "broken" }, { "bossWindow", 5 }, { "fill", "x" }, { "checks", 1 }, { "applicantView", true },
    { "textSize", "big" }, { "minimap", "hidden" }, { "walkRole", 7 }, { "ignoredNeeds", "none" }, { "theme", 3 },
    { "pastKeys", "on" }, { "finderPanel", 0 }, { "dungeonCategories", "all" }, { "explain", "yes" }, { "chatStyle", {} },
  }
  for _, c in ipairs(cases) do
    local okB, nS = pcall(bootWith, { [c[1]] = c[2] })
    local def = okB and nS.DEFAULTS.settings[c[1]]
    local good = okB and type(nS.db.settings[c[1]]) == type(def)
    if good then
      local okU = pcall(function()
        nS.UI:Show(); RunTimers()
        for _, tab in ipairs({ "composition", "applicants", "dungeons", "plan", "history", "settings" }) do nS.UI:SetTab(tab); RunTimers() end
        nS.UI:Hide()
      end)
      good = okU
    end
    ok(good, "S1: settings." .. c[1] .. " of the wrong type is replaced and every tab draws")
  end
  local okN, nN = pcall(function() local keep = EnsembleDB; EnsembleDB = { settings = "gone" }; local n = boot(); EnsembleDB = keep; return n end)
  ok(okN and type(nN.db.settings) == "table" and nN.db.settings.fill.level ~= nil, "S1: a settings value that isn't a table is rebuilt")
  local nNest = bootWith({ fill = { rating = "high", wait = "long" }, window = { width = "wide" } })
  ok(type(nNest.db.settings.fill.rating) == "table" and type(nNest.db.settings.fill.wait) == "number" and type(nNest.db.settings.window.width) == "number",
    "S1: nested settings are checked too")
  -- S10: the six control-less switches are gone; a saved one is dropped and changes nothing.
  local nC = bootWith({ checks = { buffs = false, dispels = false, interrupts = false } })
  local cc = nC.db.settings.checks
  ok(cc.buffs == false and cc.dispels == nil and cc.interrupts == nil and nC.DEFAULTS.settings.checks.lust == nil,
    "S10: only the raid buff switch is left in settings.checks")
  local rC = nC.Analysis:Analyze({ { specID = 73 }, { specID = 257 }, { specID = 63 }, { specID = 259 }, { specID = 254 } }, "AltarOfFangs", nC.db.settings)
  local sawInterrupt = false
  for _, f in ipairs(rC.findings) do if f.check == "interrupts" or f.check == "dispels" or f.check == "lust" then sawInterrupt = true end end
  ok(sawInterrupt, "S10: the generic checks run whatever an old save said")
  ok(nC.BossWindow.closedByUser == nil, "S10: the unused boss window flag is gone")

  -- S8: the Dungeon tab follows a new listing at once.
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING = nil
  local n8 = boot()
  local UI8 = n8.UI
  UI8:Show("dungeons"); RunTimers()
  local before = UI8.primerKey
  local watcher
  for _, f in ipairs(ALLFRAMES) do if f._events and f._events.LFG_LIST_ACTIVE_ENTRY_UPDATE and not f._events.INSPECT_READY and f._scripts.OnEvent then watcher = watcher or f end end
  UI8:OnListingUpdate(); RunTimers()
  UI8.autoOpenBlock = true
  LISTING = "Kings' Rest (Mythic Keystone)"
  local fired = 0
  n8:On("LISTING_CHANGED", function() fired = fired + 1 end)
  local tabBefore = UI8.currentTab
  UI8:OnListingUpdate(); RunTimers()
  ok(fired == 1, "S8: a new listing tells the tabs")
  UI8:SetTab("dungeons"); RunTimers()
  UI8:OnListingUpdate(); RunTimers()
  ok(fired == 1, "S8: an unchanged listing doesn't fire again")
  LISTING = "Ruby Life Pools (Mythic Keystone)"
  UI8:OnListingUpdate(); RunTimers()
  ok(fired == 2 and UI8.primerKey == "RubyLifePools", "S8: the Dungeon tab shows the listing's new dungeon without leaving the tab (" .. tostring(UI8.primerKey) .. ")")
  LISTING = nil
  UI8:OnListingUpdate(); RunTimers()
  ok(fired == 3, "S8: the listing ending is told too")
  ok(n8.UI.TAB_EVENTS.dungeons.LISTING_CHANGED == true, "S8: the Dungeon tab listens for it")
  UI8:Hide()

  -- S7 and S11.
  local src = io.open(ADDON_DIR .. "/UI.lua"):read("*a")
  ok(src:find("the Everything view on every tab, shorter chat posts, Poor applicants hidden", 1, true) and not src:find("one-line chat posts", 1, true),
    "S7: the Expert preset says shorter chat posts")
  ROSTER, LISTING, APPLICANTS = savedRoster, savedListing, savedApps
end


-- 86. 1.6.5: the new pick rating scale (ladder and stakes), premades on it, Fill group counting
-- a premade once per member, the one report command, Recent activity, the error hint.
do
  local savedRoster, savedListing, savedApps = ROSTER, LISTING, APPLICANTS
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, APPLICANTS = nil, {}
  EnsembleDB = nil
  local n = boot()
  local Fit, A, UD, H = n.ApplicantFit, n.Analysis, n.UD, n.Dungeons.HEURISTICS
  local set = n.db.settings
  ok(H.FIT_LADDER.critical == 5 and H.FIT_LADDER.high == 4 and H.FIT_LADDER.medium == 2 and H.FIT_LADDER.low == 0.5
    and H.FIT_THIN == 0.4 and H.FIT_THIN_HIGH_KEY == 0.55 and H.FIT_SYNERGY_DIV == 8 and H.FIT_STAKES_FLAT == 1,
    "the approved ladder is in the heuristics")
  -- The author's reference group: Temple of Sethraliss, VDH, Resto Shaman, Fire Mage, Arms Warrior.
  local SETH = { 581, 264, 63, 71 }
  local function ctxAt(level, members)
    local mem = {}
    for i, id in ipairs(members or SETH) do mem[i] = { specID = id, label = "M" .. i } end
    return Fit:BuildContext(mem, "TempleOfSethraliss", set, level)
  end
  local function rate(ctx, ...)
    local members = {}
    for i, id in ipairs({ ... }) do members[i] = { name = "A" .. i, specID = id, classFile = UD:GetSpec(id).class } end
    return Fit:Evaluate(ctx, { applicantID = 1, members = members })
  end
  local c10, c12 = ctxAt(10), ctxAt(12)
  local lock, shadow, druid, rogue, arms = rate(c10, 265), rate(c10, 258), rate(c10, 102), rate(c10, 259), rate(c10, 71)
  -- Reference 4: the Balance Druid (the only battle rez) reads Good, upper half.
  ok(druid.score >= 60 and druid.score <= 79 and druid.rating.key == "good", "reference: the Balance Druid is Good, upper half (" .. druid.score .. ")")
  -- Reference 1: the only battle rez is never below a second Magic dispeller, at any level.
  local okRez = true
  for _, lv in ipairs({ 6, 8, 10 }) do
    local c = ctxAt(lv)
    if rate(c, 102).score < rate(c, 258).score then okRez = false end
  end
  -- (Tied until 1.7.2, when the Shadow Priest's Disease dispel stopped counting: Temple never asks for one.)
  ok(okRez and druid.score >= shadow.score, "reference: bringing the only battle rez rates no lower than a second dispeller for the critical cast (" .. druid.score .. " / " .. shadow.score .. ")")
  ok(lock.score >= 95 and lock.rating.key == "great" and rogue.score < 20 and arms.score <= rogue.score,
    "reference: the best pick stays Great and the weakest Poor (" .. lock.score .. ", " .. rogue.score .. ", " .. arms.score .. ")")
  local d12 = rate(c12, 102)
  ok(rate(c12, 265).score == 100 and d12.rating.key == "good", "reference: at +12 the Warlock is 100 and the Druid still Good (" .. d12.score .. ")")
  -- Why N? reads in ladder points.
  local sawRez, sum = false, 0
  for _, b in ipairs(druid.breakdown) do
    sum = sum + b.points
    if b.text == "fixes missing battle rez" and b.points == 4 then sawRez = true end
  end
  ok(sawRez and math.abs(sum - druid.gain) < 1e-6, "Why N?: \"+4 fixes missing battle rez\", and the lines add up to the gain")
  ok(math.abs(A:LadderTotal(c10.base, 10) - c10.baseLadder) < 1e-9 and A:Penalty(c10.base, 10) == c10.basePenalty,
    "the penalty Needs and suggestions use is untouched beside the ladder")
  -- Thin counts a share, and more from +12; an unconfirmed item half.
  local partsLo, partsHi = A:LadderParts(c10.base, 10), A:LadderParts(c12.base, 12)
  local thinID
  for id, p in pairs(partsLo) do if p.status == "thin" and p.severity == "critical" then thinID = id end end
  ok(thinID and partsLo[thinID].points == 2 and math.abs(partsHi[thinID].points - 2.75) < 1e-9, "a thin critical need counts 2 points, 2.75 from +12")

  -- A group with little at stake: reference 3, a narrow spread, not identical ratings and not 0-100.
  local narrow
  for _, dk in ipairs(n.Dungeons.order) do
    for _, last in ipairs({ 577, 63, 254, 259, 265 }) do
      local mem = { { specID = 73 }, { specID = 264 }, { specID = 102 }, { specID = last } }
      local c = Fit:BuildContext(mem, dk, set, 6)
      local spread = c.bestGain.DAMAGER - c.worstGain.DAMAGER
      if spread > 0.3 and spread < 3 and not narrow then narrow = { c = c, spread = spread } end
    end
  end
  ok(narrow ~= nil, "a low-stakes group exists in the data")
  if narrow then
    local lo, hi = 101, -1
    for _, id in ipairs(UD:SpecsForRole("DAMAGER")) do
      local ev = Fit:Evaluate(narrow.c, { applicantID = id, members = { { name = "S", specID = id, classFile = UD:GetSpec(id).class } } })
      if ev.score < lo then lo = ev.score end
      if ev.score > hi then hi = ev.score end
    end
    local s = narrow.spread / 6
    ok(hi > lo and hi - lo <= math.floor(s * 100 + 1.5) and lo >= math.floor((1 - s) * 70) and hi < 100,
      string.format("little at stake (%.1f ladder points): ratings span %d-%d, not 0-100", narrow.spread, lo, hi))
  end

  -- Premades: measured against real fills of their slots.
  local c3 = ctxAt(10, { 581, 264, 63 })               -- two DPS slots open
  local range = Fit:PremadeRange(c3, { "DAMAGER", "DAMAGER" })
  ok(range.best > range.worst and #range.bestNames == 2 and Fit:PremadeRange(c3, { "DAMAGER", "DAMAGER" }) == range,
    "premade scale: the best and the weakest pair, cached per shape")
  local function specOfName(nm) for id in pairs(UD.specs) do if (UD:SpecName(id) .. " " .. UD:ClassName(UD:GetSpec(id).class)) == nm then return id end end end
  local b1, b2 = specOfName(range.bestNames[1]), specOfName(range.bestNames[2])
  local bestPair = rate(c3, b1, b2)
  ok(bestPair.score == math.floor(bestPair.stakes * 100 + (1 - bestPair.stakes) * 70 + 0.5) and bestPair.position == 100 and bestPair.rating.key == "great",
    "the best pair sits at the top of the scale and rates Great (" .. bestPair.score .. "; before 1.6.5 no premade could)")
  local oldFull = H.FIT_STAKES_FULL
  H.FIT_STAKES_FULL = 1
  ok(rate(c3, b1, b2).score == 100, "with the full scale at stake, the best pair reaches 100")
  H.FIT_STAKES_FULL = oldFull
  local weakPair = rate(c3, 577, 577)
  ok(weakPair.score < bestPair.score and weakPair.position <= 10, "a pair that closes nothing sits at the bottom (" .. weakPair.score .. ")")
  ok(math.abs(bestPair.stakes - math.min(1, (range.best - range.worst) / 12)) < 1e-9, "a pair's stakes scale with two players (12 ladder points for the full scale)")
  local steps = Fit:ScoreSteps(c3, bestPair)
  ok(steps[1].text:find("a premade is measured against groups that could really fill its slots", 1, true)
    and steps[1].text:find(range.bestNames[1], 1, true), "Why N? for a premade names what it's measured against")
  -- Three players, and mixed roles.
  local cT = Fit:BuildContext({ { specID = 63 } }, "KingsRest", set, 12)       -- a mage alone: tank, healer, 2 DPS open
  local trio = rate(cT, 66, 264, 265)                                           -- tank + healer + DPS
  local r3 = Fit:PremadeRange(cT, { "TANK", "HEALER", "DAMAGER" })
  ok(#r3.bestNames == 3 and trio.position >= 0 and trio.position <= 100 and not trio.roleConflict and trio.best == r3.best,
    "a three-player, mixed-role premade is placed on its own scale (" .. trio.score .. ")")
  local cD = ctxAt(10, { 581, 264 })                                            -- three DPS slots
  local dpsTrio = rate(cD, 265, 102, 258)
  ok(dpsTrio.score > rate(cD, 577, 259, 71).score and Fit:PremadeRange(cD, { "DAMAGER", "DAMAGER", "DAMAGER" }).best >= dpsTrio.gain - 1e-6,
    "three DPS applying together: a strong trio out-rates a weak one, and never beats the best fill found")
  -- The floors hold on the ladder: a full closer of a missing critical need never rates below a non-closer.
  local floorsOK, closers = true, 0
  for _, case in ipairs({ { "TempleOfSethraliss", { 73, 72 } }, { "KingsRest", {} }, { "TempleOfSethraliss", { 73 } }, { "AltarOfFangs", { 73, 257 } } }) do
    local dk, mem = case[1], {}
    for i, id in ipairs(case[2]) do mem[i] = { specID = id } end
    local c = Fit:BuildContext(mem, dk, set, 12)
    local evs = {}
    for _, id in ipairs(UD:SpecsForRole("DAMAGER")) do
      evs[#evs + 1] = Fit:Evaluate(c, { applicantID = id, members = { { name = "S", specID = id, classFile = UD:GetSpec(id).class } } })
    end
    local bestNon = -1
    for _, ev in ipairs(evs) do if not ev.closesCriticalFull and ev.score > bestNon then bestNon = ev.score end end
    for _, ev in ipairs(evs) do
      if ev.closesCriticalFull then closers = closers + 1; if ev.score < bestNon then floorsOK = false end end
    end
  end
  ok(floorsOK and closers > 0, "critical-gap floors on the ladder: " .. closers .. " full closers, none below a non-closer")
  -- Listing fit uses the same scale.
  local LF = n.ListingFit
  ok(type(LF.Evaluate) == "function" and Fit.Relative == nil and H.FIT_FLAT_SPREAD == nil, "one scale for applicants and listings; the old flat rule is gone")

  -- Fill group: a premade's rating counts once per member.
  ROSTER = {
    player = { guid = "P", name = "Me", class = "SHAMAN", spec = 264, role = "HEALER" },
    party1 = { guid = "T", name = "Tank", class = "WARRIOR", role = "TANK" },
    party2 = { guid = "D", name = "Dee", class = "MAGE", role = "DAMAGER" },
  }
  INSPECT_CACHE = { T = 73, D = 63 }
  LISTING = "Voidscar Arena (Mythic Keystone)"
  APPLICANT_STATUS = {}
  local f = boot()
  local FG, fs = f.FillGroup, f.db.settings.fill
  fs.level, fs.rating.on, fs.ilvl.on, fs.skipNoData, fs.skipLeavers = "relaxed", false, false, false, false
  local function planWith(apps, scores)
    APPLICANTS = apps
    f.state.keyLevelOverride = 5
    f.Tracker:Acquire("t86"); f.Tracker:Rescan(); RunTimers()
    f.ApplicantFit.ClearCache(); FG.ClearCache()
    local ctx, evals = f.ApplicantFit:ForLiveGroup()
    for _, ev in ipairs(evals) do
      local v = scores[ev.members[1].name]
      if v then ev.score = v end
    end
    return FG:Plan(ctx, evals), evals
  end
  local function who(plan) local t = {} for _, ev in ipairs(plan.picks or {}) do for _, m in ipairs(ev.members) do t[#t + 1] = m.name end end table.sort(t) return table.concat(t, ",") end
  local PAIR = { { name = "Pia", class = "HUNTER", role = "DAMAGER", spec = 253 }, { name = "Pol", class = "ROGUE", role = "DAMAGER", spec = 259 } }
  local function single(nm, class, spec) return { { name = nm, class = class, role = "DAMAGER", spec = spec } } end
  local apps = { [1] = PAIR, [2] = single("Ann", "WARLOCK", 265), [3] = single("Ben", "DRUID", 102), [4] = single("Cal", "MONK", 269) }
  local p1 = planWith(apps, { Pia = 85, Ann = 90, Ben = 60, Cal = 40 })
  ok(p1.status == "ready" and who(p1) == "Pia,Pol" and p1.total == 170,
    "two DPS slots: a pair rated 85 (170) beats singles 90 + 60 (" .. tostring(p1.status) .. ": " .. who(p1) .. ", total " .. tostring(p1.total) .. ")")
  ok(p1.runnerUp and p1.runnerUp.diff == 20, "the runner-up difference uses the same totals (20)")
  local p2 = planWith(apps, { Pia = 85, Ann = 90, Ben = 86, Cal = 40 })
  ok(p2.status == "ready" and who(p2) == "Ann,Ben" and p2.total == 176, "the pair (170) loses to singles 90 + 86 (" .. who(p2) .. ")")
  -- No premade applying: totals are the plain sum, as before.
  local p3 = planWith({ [2] = apps[2], [3] = apps[3], [4] = apps[4] }, { Ann = 90, Ben = 60, Cal = 40 })
  ok(p3.status == "ready" and who(p3) == "Ann,Ben" and p3.total == 150, "no premade applying: every plan as before")
  f.Tracker:Release("t86")
  -- Three slots: a pair and a single against three singles.
  ROSTER.party2 = nil
  local apps3 = { [1] = PAIR, [2] = single("Ann", "WARLOCK", 265), [3] = single("Ben", "DRUID", 102), [4] = single("Cal", "MONK", 269) }
  local p4 = planWith(apps3, { Pia = 85, Ann = 80, Ben = 70, Cal = 60 })
  ok(p4.status == "ready" and who(p4) == "Ann,Pia,Pol" and p4.total == 250, "three slots: pair 85 + single 80 (250) beats three singles (210): " .. who(p4))
  local p5 = planWith(apps3, { Pia = 60, Ann = 80, Ben = 70, Cal = 65 })
  ok(p5.status == "ready" and who(p5) == "Ann,Ben,Cal" and p5.total == 215, "three slots: three singles (215) beat pair 60 + single 80 (200): " .. who(p5))
  f.Tracker:Release("t86")
  -- A failing group with a premade never wins, whatever its total.
  ROSTER.player = { guid = "P", name = "Me", class = "PRIEST", spec = 257, role = "HEALER" }   -- no Bloodlust in the party
  ROSTER.party2 = { guid = "D", name = "Dee", class = "WARLOCK", role = "DAMAGER" }
  INSPECT_CACHE.D = 265
  local appsL = { [1] = PAIR, [2] = single("Mag", "MAGE", 63), [3] = single("Ben", "DRUID", 102) }
  local p6 = planWith(appsL, { Pia = 100, Mag = 30, Ben = 30 })
  ok(p6.status == "ready" and who(p6) == "Ben,Mag", "a pair without the Bloodlust must never wins on its total (" .. tostring(p6.status) .. ": " .. who(p6) .. ")")
  f.Tracker:Release("t86")
  LISTING, APPLICANTS = nil, {}

  -- The one report: layout, the consolidated checks, no names.
  ROSTER = {
    player = { guid = "P", name = "Secretname", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "A", name = "Hiddenann", class = "SHAMAN", role = "HEALER" },
  }
  INSPECT_CACHE = { A = 264 }
  LISTING = "Altar of Fangs (Mythic Keystone)"
  APPLICANTS = { [1] = { { name = "Applicantbob", class = "MAGE", role = "DAMAGER", spec = 63 } } }
  local prevCalls, handler = 0, nil
  local savedGet, savedSet, savedStack = geterrorhandler, seterrorhandler, debugstack
  geterrorhandler = function() return handler or function() prevCalls = prevCalls + 1 end end
  seterrorhandler = function(h) handler = h end
  debugstack = function() return "Interface/AddOns/Ensemble/UI.lua:120: in function 'Refresh'" end
  local r = boot()
  local R, Act = r.Report, r.Activity
  r.UI:Show("applicants"); RunTimers()
  r.UI:SetTab("plan"); RunTimers()
  local text = R:Build()
  local order = {}
  for _, head in ipairs({ "What happened:", "Addon ", "-- Right now --", "-- Problems: ", "-- Lua errors", "-- Recent activity", "Settings changed from defaults:", "-- Checks --", "=== end of report ===" }) do
    order[#order + 1] = text:find(head, 1, true) or -1
  end
  local inOrder = true
  for i = 2, #order do if order[i] <= order[i - 1] then inOrder = false end end
  ok(inOrder, "report: what happened, header, Right now, Problems, errors, activity, settings, Checks, in that order")
  ok(text:find("Window: open on plan", 1, true) and text:find("Screen: UI scale", 1, true) and text:find("key level: ", 1, true)
    and text:find("Hosting: yes | 1 application(s) | sort fit", 1, true) and text:find("Boss window: closed", 1, true)
    and text:find("Your spec: Protection Warrior (TANK)", 1, true) and text:find("specs 2 known, 0 pending", 1, true),
    "report: Right now names the window, sizes, key level, hosting, the boss window and your spec")
  ok(not text:find("Secretname", 1, true) and not text:find("Hiddenann", 1, true) and not text:find("Applicantbob", 1, true), "report: no player names anywhere")
  -- Every FAIL and WARN of the checks is a problem line; none is dropped or capped.
  local _, counts, lines = r.Verify:Build()
  local nProblems = select(2, text:match("%-%- Problems.-\n(.-)\n\n"):gsub("%[[FW][AR][IR][LN]%] ", ""))
  ok(nProblems == (counts.FAIL or 0) + (counts.WARN or 0) and nProblems > 12, "report: all " .. nProblems .. " FAIL and WARN lines listed (no cap)")
  local rep = r.Verify:Report()
  ok(#rep.problems == nProblems and rep.problems[1]:find("^%[FAIL%] ") ~= nil, "problems: FAIL first, each with its section")
  -- Consolidation: existence-only checks fold into a count; value lines stay; not-applicable parts are one line.
  local checks = table.concat(rep.checks, "\n")
  ok(checks:find("Dungeons: 8 matched", 1, true) and not checks:find("Kings' Rest (map", 1, true), "checks: eight matched dungeons fold into a count")
  ok(checks:find("class spells: 133 OK, 0 missing", 1, true) and checks:find("applicants with a spec ID: 1 of 1", 1, true), "checks: a line with a value to compare stays")
  ok(not text:find("re-run", 1, true) and not text:find("Re-run", 1, true) and not text:find("/ens verify", 1, true), "report: no \"run it again\" hints and no old command")
  ok(r.Verify.Folds({ status = "OK", text = "GameTooltip:SetSpellByID" }) and not r.Verify.Folds({ status = "OK", text = "28 boss cards" })
    and not r.Verify.Folds({ status = "OK", text = "chat send: SendChatMessage" }) and not r.Verify.Folds({ status = "WARN", text = "x" })
    and r.Verify.Folds({ status = "OK", text = "21 events", fold = 21 }) and not r.Verify.Folds({ status = "OK", text = "plain", fold = false }),
    "the fold rule: an OK line with nothing to compare, unless marked")
  r.UI:OnListingUpdate(); RunTimers()               -- the watcher's baseline: listed
  LISTING, APPLICANTS = nil, {}
  ROSTER = { player = ROSTER.player }
  r.UI:OnListingUpdate(); RunTimers()
  r.Tracker:Rescan(); RunTimers()
  local rep2 = table.concat(r.Verify:Report().checks, "\n")
  ok(rep2:find("\nGroup Finder: not hosting, not checked\n", 1, true) and rep2:find("Party: not in a group, not checked", 1, true)
    and select(2, r.Verify:Build()).SKIP > 3, "checks: a part that doesn't apply is one \"not checked\" line, never a problem")

  -- Recent activity: capped, newest first, counts only.
  local act = table.concat(Act:Lines(), "\n")
  ok(act:find("tab: plan", 1, true) and act:find("listing: ended", 1, true) and act:find("application", 1, true), "activity: tabs, the listing and applicant counts are logged")
  ok(not act:find("Secretname", 1, true) and not act:find("Hiddenann", 1, true) and not act:find("Applicantbob", 1, true), "activity: no names")
  Act:Clear()
  for i = 1, 40 do Act:Log("test", "event " .. i) end
  local L = Act:Lines()
  ok(#Act.list == 25 and #L == 25 and L[1]:find("event 40", 1, true) and L[25]:find("event 16", 1, true), "activity: the last 25, newest first")
  Act:Log("test", "event 40"); Act:Log("test", "event 40")
  ok(#Act.list == 25 and Act:Lines()[1]:find("(x3)", 1, true), "activity: the same event again is counted, not repeated")
  NOW = NOW + 75
  ok(Act:Lines()[1]:find("1m 15s ago", 1, true), "activity: seconds ago")
  ok(r.db.activity == nil and EnsembleDB.activity == nil, "activity: never saved")
  ok(R:Build():find("-- Recent activity (newest first; this session) --\n  1m 15s ago  test: event 40 (x3)", 1, true), "activity: printed in the report after the errors")

  -- The error hint: once per session, never in combat or inside a key; the error records its tab.
  PRINTED = ""
  local savedCombat = InCombatLockdown
  InCombatLockdown = function() return true end
  handler("Interface/AddOns/Ensemble/UI.lua:120: attempt to index nil")
  RunTimers()
  ok(not PRINTED:find("Ensemble hit an error", 1, true) and R.hintPending, "error hint: waits while in combat")
  InCombatLockdown = savedCombat
  ACTIVE_CHALLENGE = 250
  r:Fire("BOSS_COMBAT", false); RunTimers()
  ok(not PRINTED:find("Ensemble hit an error", 1, true), "error hint: waits inside a key")
  ACTIVE_CHALLENGE = nil
  r:Fire("BOSS_COMBAT", false); RunTimers()
  ok(select(2, PRINTED:gsub("Ensemble hit an error: /ens report builds a report%.", "")) == 1, "error hint: one chat line once it's quiet")
  handler("Interface/AddOns/Ensemble/Core.lua:5: another one"); RunTimers()
  handler("Interface/AddOns/OtherAddon/x.lua:5: not ours"); RunTimers()
  ok(select(2, PRINTED:gsub("Ensemble hit an error", "")) == 1, "error hint: once per session")
  ok(r.db.errors[1].tab == "plan" and R:Build():find(", on plan] Interface/AddOns/Ensemble/Core.lua:5: another one", 1, true), "errors: the tab open at the time is in the report")
  r.UI:Hide()
  handler("Interface/AddOns/Ensemble/Core.lua:9: closed"); RunTimers()
  ok(r.db.errors[1].tab == "window closed", "errors: a closed window says so")
  geterrorhandler, seterrorhandler, debugstack = savedGet, savedSet, savedStack
  -- The old log is dropped from saved data.
  EnsembleDB = { lastVerify = "old text", tourSeen = true }
  local o = boot()
  ok(o.db.lastVerify == nil, "the separate verify log is removed from saved data")
  EnsembleDB = nil
  ROSTER, LISTING, APPLICANTS = savedRoster, savedListing, savedApps
end

-- 87. 1.7.0: Essentials view, Your brief, the boss window on trash, owners and the Essentials
-- post, each need once on the Dungeon tab, trash rows the player hides or moves (November 16)
do
  local savedRoster, savedListing, savedApps, savedCache = ROSTER, LISTING, APPLICANTS, INSPECT_CACHE
  local savedOwned, savedLevel, savedAffixes = OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES
  local TOS = "TempleOfSethraliss"
  local function clean(t) return (tostring(t or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", "")) end
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = clean(l.pool[i]:GetText()) end return table.concat(t, "\n") end
  -- The click row drawn on the line whose text holds `text` (LineList puts it 2px above the line).
  local function lastY(fr) local p = rawget(fr, "_points") or {}; p = p[#p]; return p and p[5] end
  local function button(l, text)
    for j = 1, l.used do
      local fs = l.pool[j]
      if fs:IsShown() and clean(fs:GetText()):find(text, 1, true) then
        for i = 1, l.bused do
          local b = l.bpool[i]
          if b:IsShown() and lastY(b) == lastY(fs) + 2 then return b end
        end
      end
    end
  end
  KEEP_VIEW = true
  ROSTER = { player = { guid = "P", name = "Etan", class = "DEMONHUNTER", spec = 581, role = "TANK" } }
  LISTING, APPLICANTS, INSPECT_CACHE = nil, {}, {}
  OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = nil, nil, {}

  -- Saved data: the defaults, the one-time role filter move, the sanitizer.
  EnsembleDB = nil
  local n = boot()
  local s = n.db.settings
  ok(s.view.composition == "essentials" and s.view.dungeons == "essentials" and s.view.plan == "essentials" and s.walkRole == "YOU"
    and n.db.schema == 5 and next(n.db.trashEdits) == nil and s.compact == nil, "1.7.0 defaults: Essentials on the three tabs, the role filter on You, no trash changes")
  EnsembleDB = { schema = 4, tourSeen = true, settings = { walkRole = "ALL", compact = true, view = { composition = "everything", dungeons = "loud", plan = 7 } },
    trashEdits = { NoSuchDungeon = { X = { [1] = 0 } }, TempleOfSethraliss = { TOS_ACCUMULATE = { [3] = 0, [1] = 0 }, NOPE = { [1] = 0 },
      TOS_LIGHTNING_BOLT = { [1] = 9, [3] = 4 }, TOS_BLEED = { [1] = "x", [2] = 2 }, TOS_TANK = "junk" } } }
  local m = boot()
  ok(m.db.settings.walkRole == "YOU" and m.db.settings.compact == nil and m.db.schema == 5, "updating: the old default role filter (All) moves to You once, Summary view is dropped")
  ok(m.db.settings.view.composition == "everything" and m.db.settings.view.dungeons == "essentials" and m.db.settings.view.plan == "essentials",
    "a damaged view setting falls back to Essentials, a valid one stays")
  local te = m.db.trashEdits
  ok(te.NoSuchDungeon == nil and te[TOS].NOPE == nil and te[TOS].TOS_TANK == nil and te[TOS].TOS_BLEED == nil
    and te[TOS].TOS_ACCUMULATE[3] == 0 and te[TOS].TOS_ACCUMULATE[1] == nil
    and te[TOS].TOS_LIGHTNING_BOLT[3] == 4 and te[TOS].TOS_LIGHTNING_BOLT[1] == nil,
    "saved trash changes: unknown dungeons, rows and sections, and targets that aren't a boss are dropped; valid ones stay")
  EnsembleDB = { schema = 4, tourSeen = true, settings = { walkRole = "HEAL" } }
  ok(boot().db.settings.walkRole == "HEAL", "a role picked by hand stays through the update")
  EnsembleDB = { schema = 5, tourSeen = true, settings = { walkRole = "ALL" } }
  ok(boot().db.settings.walkRole == "ALL", "All picked after the update stays")

  -- The walkthrough: each need in full once (D1), and your trash changes.
  EnsembleDB = nil
  local e = boot()
  local WT, AS, A, BC, BW, U = e.Walkthrough, e.Assignments, e.Analysis, e.BossCards, e.BossWindow, e.UI
  local fired = 0
  e:On("TRASH_CHANGED", function() fired = fired + 1 end)
  local function step(kind, boss) for _, st in ipairs(WT:Build(TOS).steps) do if st.kind == kind and st.boss == boss then return st end end end
  local function has(st, id) for _, q in ipairs(st.reqs) do if q.id == id then return true end end return false end
  local rows, full = 0, 0
  for _, st in ipairs(WT:Build(TOS).steps) do
    for _, q in ipairs(st.reqs) do rows = rows + 1; if not st.also[q.id] then full = full + 1 end end
  end
  ok(rows == 24 and full == 16, "D1: Temple of Sethraliss prints 24 need rows for 16 needs; each need is first shown once (" .. rows .. " / " .. full .. ")")
  ok(not step("trash", 1).also.TOS_LIGHTNING_BOLT and step("trash", 3).also.TOS_LIGHTNING_BOLT and step("boss", 4).also.TOS_FLAME_SHOCK,
    "D1: a later section marks a need an earlier one already showed")
  ok(WT:HideRow(TOS, "TOS_ACCUMULATE", 3) and fired == 1 and not has(step("trash", 3), "TOS_ACCUMULATE")
    and #step("trash", 3).hidden == 1 and step("trash", 3).hidden[1].id == "TOS_ACCUMULATE", "hide a trash row: gone from its section, still counted")
  ok(e.db.trashEdits[TOS].TOS_ACCUMULATE[3] == 0 and select(2, WT:SkippedReqs(TOS)) == 1 and WT:SkippedReqs(TOS).TOS_ACCUMULATE,
    "a row hidden in its only section (and on no boss) is skipped altogether; saved per dungeon")
  ok(WT:HideRow(TOS, "TOS_LIGHTNING_BOLT", 1) and has(step("trash", 3), "TOS_LIGHTNING_BOLT") and not WT:SkippedReqs(TOS).TOS_LIGHTNING_BOLT
    and not step("trash", 3).also.TOS_LIGHTNING_BOLT, "hidden in one of two sections: still in the other (now its first), so not skipped")
  ok(WT:HideRow(TOS, "TOS_FLAME_SHOCK", 4) and has(step("boss", 4), "TOS_FLAME_SHOCK") and not WT:SkippedReqs(TOS).TOS_FLAME_SHOCK,
    "a row hidden on trash stays on the boss that has it, so the plan keeps it")
  ok(WT:MoveRow(TOS, "TOS_IMBUED_CONDUCTION", 3, 2) and has(step("trash", 2), "TOS_IMBUED_CONDUCTION") and not has(step("trash", 3), "TOS_IMBUED_CONDUCTION")
    and step("trash", 2).moved.TOS_IMBUED_CONDUCTION == 3, "move a trash row: it shows in the other boss's section, marked with where the guides have it")
  local h, mv = WT:TrashEditCounts(TOS)
  ok(h == 3 and mv == 1 and WT:HasTrashEdits(TOS) and not WT:HasTrashEdits("KingsRest"), "counts: 3 hidden, 1 moved, this dungeon only")
  ok(not WT:HideRow(TOS, "TOS_ACCUMULATE", 1) and not WT:MoveRow(TOS, "TOS_ACCUMULATE", 3, 9) and not WT:HideRow(TOS, "NOPE", 1)
    and not WT:RestoreRow(TOS, "TOS_SPARE", 2), "a row can only be changed in a section the guides put it in, and only moved to a real boss")
  ok(WT:MoveRow(TOS, "TOS_BLEED", 1, 2) and #WT:Areas(TOS).TOS_BLEED == 1 and step("trash", 2).moved.TOS_BLEED == nil,
    "moved into a section that already has it: shown once, as the guides' own row")
  local sr = WT:SectionRows(TOS, 3)
  local state = {}
  for _, x in ipairs(sr) do state[x.req.id] = x.state .. (x.to and (">" .. x.to) or "") end
  ok(state.TOS_ACCUMULATE == "hidden" and state.TOS_IMBUED_CONDUCTION == "movedOut>2" and state.TOS_LIGHTNING_BOLT == "shown", "the editor's rows for a section say what you did to each")
  local sr2 = {}
  for _, x in ipairs(WT:SectionRows(TOS, 2)) do sr2[x.req.id] = x.state end
  ok(sr2.TOS_IMBUED_CONDUCTION == "movedIn" and sr2.TOS_CYTOTOXIN == "shown", "the target section lists the row moved in")
  -- Reach: the plan drops what you skip; Needs and ratings keep the guides' list.
  local group = { { specID = 581, isPlayer = true }, { specID = 264 }, { specID = 63 }, { specID = 70 }, { specID = 102 } }
  local r = A:Analyze(group, TOS, e.db.settings)
  local plan = AS:Build(r)
  ok(plan.byReq.TOS_ACCUMULATE == nil and #plan.skipped == 1 and plan.skipped[1].id == "TOS_ACCUMULATE" and plan.byReq.TOS_FLAME_SHOCK ~= nil
    and plan.byReq.TOS_LIGHTNING_BOLT ~= nil, "the plan leaves out the trash you skip and counts it")
  ok(item(r, "TOS_ACCUMULATE") ~= nil and item(r, "TOS_ACCUMULATE").status == "covered", "Needs keep the guides' full list")
  local ladderWith = A:LadderTotal(A:Analyze({ { specID = 581 }, { specID = 257 } }, TOS, e.db.settings), 10)
  ok(WT:RestoreRow(TOS, "TOS_ACCUMULATE", 3) and has(step("trash", 3), "TOS_ACCUMULATE") and AS:Build(r).byReq.TOS_ACCUMULATE ~= nil, "show a row again: back in its section and in the plan")
  ok(WT:ResetTrash(TOS) and e.db.trashEdits[TOS] == nil and not WT:HasTrashEdits(TOS) and has(step("trash", 3), "TOS_IMBUED_CONDUCTION")
    and not WT:ResetTrash(TOS), "Reset to the guides drops every change for the dungeon")
  ok(A:LadderTotal(A:Analyze({ { specID = 581 }, { specID = 257 } }, TOS, e.db.settings), 10) == ladderWith, "pick ratings read the same gaps with or without trash changes")

  -- Owners, the big ones and the Essentials post.
  plan = AS:Build(r)
  local big, rest = AS:BigRows(plan)
  local order = {}
  for _, x in ipairs(big) do order[#order + 1] = x.kind .. ":" .. x.row.req.id end
  ok(#big == 7 and #rest == 9 and table.concat(order, " ") == "dispel:TOS_IMBUED_CONDUCTION dispel:TOS_ACCUMULATE kick:TOS_ESSENCE_DISRUPTION kick:TOS_FLAME_SHOCK kick:TOS_LIGHTNING_BOLT kick:TOS_POISON_SPIT other:TOS_ARROW_BARRAGE",
    "the big ones: the critical dispel, then the high purge, kicks and stop (" .. #big .. " + " .. #rest .. ")")
  ok(AS:RowVerb(big[1]) == "DISPEL" and AS:RowVerb(big[2]) == "PURGE" and AS:RowVerb(big[3]) == "KICK" and AS:RowVerb(big[7]) == "STOP"
    and AS:OwnerNames(big[3]) == "Vengeance Demon Hunter, Retribution Paladin" and AS:OwnerNames(big[7]) == "anyone with CC", "owners: a kick's rotation without the order; a stop is anyone's")
  local ess = AS:EssentialLines(plan, "Temple of Sethraliss", WT:LustChat(TOS))
  -- (1.7.2: Restoration's Wind Shear is 30 s, so it helps on one cast instead of leading two.)
  ok(#ess == 8 and ess[1] == "[Ensemble] Temple of Sethraliss, the big ones:"
    and ess[2] == "DISPEL Imbued Conduction (Magic): Restoration Shaman (no backup)"
    and ess[3] == "PURGE Accumulate Charge: Fire Mage"
    and ess[4] == "KICK Essence Disruption: Vengeance Demon Hunter, Retribution Paladin"
    and ess[5] == "KICK Flame Shock + Poison Spit: Vengeance Demon Hunter, Fire Mage"
    and ess[6] == "KICK Lightning Bolt: Retribution Paladin, Restoration Shaman"
    and ess[7] == "STOP Arrow Barrage: anyone with CC" and ess[8]:find("^Lust: Merektha"), "the Essentials post: casts with the same owners share a line:\n  " .. table.concat(ess, "\n  "))
  for _, l in ipairs(ess) do ok(#l <= 250 and not l:find("|", 1, true) and not l:find("1st", 1, true), "Essentials line plain, short, no ordinals (" .. #l .. ")") end
  -- (1.8.0: it also has the big needs that are nobody's own kick or dispel, here Arrow Barrage.)
  ok(#AS:ChatLines(plan, "Temple of Sethraliss", "full") == 8, "the full post is the per-player post (header, five players, the stop, priority)")
  -- Nobody can dispel the critical debuff: it is an uncovered-gap line, not an owner line.
  local r2 = A:Analyze({ { specID = 581, isPlayer = true }, { specID = 260 }, { specID = 253 } }, TOS, e.db.settings)   -- no healer: nobody removes Magic
  local ess2 = table.concat(AS:EssentialLines(AS:Build(r2), "Temple of Sethraliss", nil), "\n")
  ok(ess2:find("Nobody can remove Magic (Imbued Conduction)", 1, true) and not ess2:find("DISPEL Imbued Conduction", 1, true) and not ess2:find("Lust:", 1, true),
    "the Essentials post names a critical need nobody covers (and has no Bloodlust line without a plan)")
  ok(#AS:EssentialLines(nil, "X") == 0 and #AS:EssentialLines(AS:Build(A:Analyze({}, TOS, e.db.settings)), "X") == 0, "no group: nothing to post")

  -- Your brief.
  local Brief = e.Brief
  local function names(l) local t = {} for _, x in ipairs(l) do t[#t + 1] = x.cast end return table.concat(t, ", ") end
  local solo = A:Analyze({ { specID = 581, isPlayer = true } }, TOS, e.db.settings)
  local b = Brief:Build(TOS, solo, AS:Build(solo))
  ok(b.solo and b.kick.abilities[1] == "Disrupt" and names(b.kick.mine) == "Essence Disruption, Flame Shock, Lightning Bolt, Poison Spit" and names(b.kick.free) == "Venom Bolt"
    and #b.kick.backup == 0 and b.kick.shared == nil, "brief, no group: every critical and high kick is yours first, the rest when free")
  -- (1.8.0: with nobody to dispel them, the medium casts you can stop instead are yours too.)
  ok(names(b.stop.mine) == "Arrow Barrage, Addle Mind, Poisoned Cheap Shot" and names(b.stop.also):find("A Knot of Snakes", 1, true) and b.defense.count == 4 and b.defense.label == "tank busters"
    and #b.notYours == 1 and b.notYours[1].cast == "Imbued Conduction" and b.notYours[1].why:find("you can't remove it", 1, true),
    "brief: your stop, the tank busters, and the critical dispel that isn't yours")
  ok(b.lust and #b.lust.uses == 2 and not b.lust.custom and not b.lust.yours and b.rest > 0 and b.skipped == 0, "brief: the Bloodlust plan and a count of what it leaves out")
  b = Brief:Build(TOS, r, plan)
  ok(not b.solo and names(b.kick.mine) == "Essence Disruption, Flame Shock, Poison Spit" and not b.kick.shared
    and b.kick.mine[1].partners[1].label == "Retribution Paladin" and b.kick.mine[2].partners[1].label == "Fire Mage"
    and names(b.kick.free) == "" and names(b.kick.backup) == "Lightning Bolt, Venom Bolt"
    and b.notYours[1].why:find("Restoration Shaman takes it", 1, true), "brief, in a group: yours with who shares each, backups, and who takes what isn't yours")
  -- One partner for every big kick: said once, in the heading; the rest is when free.
  local rs = A:Analyze({ { specID = 581, isPlayer = true }, { specID = 257 }, { specID = 70 } }, TOS, e.db.settings)
  b = Brief:Build(TOS, rs, AS:Build(rs))
  ok(names(b.kick.mine) == "Essence Disruption, Flame Shock, Lightning Bolt, Poison Spit" and b.kick.shared and b.kick.shared[1].label == "Retribution Paladin"
    and names(b.kick.free) == "Venom Bolt", "brief, in a group: one partner for all of them is named once, and the medium kick is when free")
  local rh = A:Analyze({ { specID = 581 }, { specID = 264, isPlayer = true }, { specID = 63 }, { specID = 70 }, { specID = 102 } }, TOS, e.db.settings)
  b = Brief:Build(TOS, rh, AS:Build(rh))
  ok(b.dispel.mine[1].cast == "Imbued Conduction" and b.dispel.mine[1].noBackup and names(b.kick.mine) == "Lightning Bolt" and b.defense.label:find("heal through", 1, true),
    "brief for the healer: the critical dispel is theirs alone, and the tank busters to heal through")
  local rn = A:Analyze({ { specID = 257, isPlayer = true }, { specID = 581 } }, TOS, e.db.settings)
  b = Brief:Build(TOS, rn, AS:Build(rn))
  local kickNote = false
  for _, x in ipairs(b.notYours) do if x.cast == "Lightning Bolt" and x.why:find("Your spec has no kick.", 1, true) and x.why:find("Vengeance Demon Hunter kicks it", 1, true) then kickNote = true end end
  ok(b.kick.none and kickNote, "brief for a spec with no interrupt says so and names who has the kick")
  ok(Brief:Build(TOS, A:Analyze({ { specID = 264 } }, TOS, e.db.settings), plan) == nil and Brief:Build("Nope", r, plan) == nil, "no brief when you aren't in the group or the dungeon is unknown")
  ok(Brief.CountNames("Sunder Slam, Lightning Bite (Krolusk, big), Tainted Strike") == 3, "ability names are counted outside the brackets")

  -- Composition, layout 1A.
  e.db.settings.compMode = "planner"
  e.db.currentComp = { 581, 257, 260, 63, 0 }
  e:SetManualDungeon(TOS)
  e.state.keyLevelOverride = 10
  U:Show("composition"); RunTimers()
  local cp = U.cp
  ok(clean(cp.sumTitle:GetText()) == " Not ready for this +10 yet: 2 things missing" and clean(cp.sumRisks:GetText()) == "Fix first: Battle rez, Poison dispel.  Then (thin): Magic dispel",
    "verdict strip: " .. clean(cp.sumTitle:GetText()) .. " / " .. clean(cp.sumRisks:GetText()))
  ok(cp.sumRight:IsShown() and clean(cp.sumRight:GetText()) == " 14 of 17 needs covered\n1 slot open" and not cp.chipBar:IsShown() and not cp.riskBtn:IsShown(),
    "verdict strip: how much is covered and the open slots on the right, no chips")
  ok(cp.midTitle:GetText() == "WHAT'S MISSING (2) AND THIN (1)" and not cp.expandBtn:IsShown() and cp.viewSwitch.btns.essentials.active and not cp.viewSwitch.btns.everything.active,
    "the right panel is titled by what's missing; the switch shows Essentials")
  local needs = dump(cp.ready)
  ok(needs:find("MISSING  Battle resurrection  HIGH", 1, true) and needs:find("Nobody here has it. Brings a dead player back during combat. Brings it: Death Knight, Druid, Paladin, Warlock.", 1, true)
    and needs:find("THIN  Magic dispel for  Imbued Conduction (Imbued Stormcaller)  CRITICAL", 1, true) and needs:find("Only Holy Priest brings it (single point of failure).", 1, true),
    "missing rows: status and severity as words, the cast, plain words and who brings it")
  ok(needs:find("COVERED (14)", 1, true) and needs:find("Kicks (3)", 1, true) and needs:find("Nobody brings, and nothing here asks for (2): Freedom, Group speed", 1, true)
    and needs:find("Raid buffs (3)", 1, true) and not needs:find("Covered by:", 1, true), "covered needs on one line, with a count; nothing dropped without one")
  local side = dump(cp.sideList)
  ok(side:find("BEST FOR THE OPEN SLOT", 1, true) and side:find("1. Warlock  any spec", 1, true) and side:find("Backs up Magic dispel for  Imbued Conduction, adds battle rez (+4 on hover)", 1, true)
    and side:find("+ 7 more classes", 1, true) and not side:find("boosts more of the group", 1, true) and not side:find("4. ", 1, true),
    "best for the open slot: three classes, one reason line each (the gaps first), the rest counted")
  local wl = button(cp.sideList, "1. Warlock")
  ok(wl and wl.tip:find("benefits from your", 1, true) and wl.tip:find("Click to put", 1, true), "every reason is on hover")
  button(cp.sideList, "+ 7 more classes"):Click(); RunTimers()
  ok(dump(cp.sideList):find("10. ", 1, true) and dump(cp.sideList):find("- show fewer", 1, true), "+ N more classes opens the full list")
  button(cp.ready, "THIN  Magic dispel"):Click(); RunTimers()   -- 1.8.0: opens in place (block 101)
  button(cp.ready, "> See all needs"):Click(); RunTimers()
  ok(e.db.settings.view.composition == "everything" and cp.midTitle:GetText() == "NEEDS" and dump(cp.ready):find("Covered by:", 1, true)
    and cp.chipBar:IsShown() and not cp.sumRight:IsShown() and cp.expandBtn:IsShown(), "See all needs under a gap goes to that need under Everything")
  cp.viewSwitch.btns.essentials:Click(); RunTimers()
  ok(e.db.settings.view.composition == "essentials" and cp.sumRight:IsShown() and e.db.settings.view.plan == "essentials", "the switch is per tab and saved")
  e.db.currentComp = { 581, 264, 63, 70, 102 }; U:Refresh(); RunTimers()
  ok(clean(cp.sumTitle:GetText()):find("Nearly there for this +10: 1 thing thin", 1, true) or clean(cp.sumTitle:GetText()):find("Nothing missing or thin", 1, true)
    or clean(cp.sumTitle:GetText()):find("Not ready", 1, true), "the verdict follows the group: " .. clean(cp.sumTitle:GetText()))
  ok(clean(cp.sumRight:GetText()):find("group full", 1, true) and dump(cp.sideList):find("All five slots are filled.", 1, true), "a full group says so")
  e.db.currentComp = { 0, 0, 0, 0, 0 }; U:Refresh(); RunTimers()
  ok(clean(cp.sumTitle:GetText()):find("Add players to see what this group is missing for Temple of Sethraliss.", 1, true) and dump(cp.ready):find("No players yet.", 1, true),
    "no players: the strip and the panel ask for them")

  -- Plan: owners, the big ones, the three post buttons.
  e.db.currentComp = { 581, 264, 63, 70, 102 }
  U:SetTab("plan"); RunTimers()
  local pl = U.pl
  local sheet, mine = dump(pl.list), dump(pl.mine)
  ok(sheet:find("THE BIG ONES (7)", 1, true) and sheet:find("CRITICAL  Dispel (Magic)   Imbued Conduction (Imbued Stormcaller)\nResto Shaman\nNo backup dispeller.", 1, true)
    and sheet:find("HIGH  Kick   Essence Disruption (Temple Disruptor channel into the Eye)\nVeng Demon Hunter + Ret Paladin", 1, true)
    and sheet:find("HIGH  Stop   Arrow Barrage (Sandswept Hunter channel)\nAnyone with CC", 1, true), "the sheet: the big ones with owners:\n" .. sheet)
  ok(not sheet:find("1st", 1, true) and not sheet:find(" > Ret", 1, true) and not sheet:find("Kick: ", 1, true) and sheet:find("Two casts at once? Kick first:", 1, true),
    "owners instead of ordinals; the kick-first line stays")
  ok(sheet:find("+ 9 more assignments (medium and low): Addle Mind, Poisoned Cheap Shot", 1, true), "the rest is counted and named")
  local own = button(pl.list, "Veng Demon Hunter + Ret Paladin")
  ok(own and own.tip:find("1st Vengeance Demon Hunter - Disrupt 15s", 1, true) and own.tip:find("Click to choose who takes it.", 1, true), "the exact order and cooldowns are on hover; clicking changes who takes it")
  button(pl.list, "+ 9 more assignments"):Click(); RunTimers()
  ok(dump(pl.list):find("MEDIUM  Dispel (Curse)   Addle Mind (Faithless Subjugator)", 1, true) and dump(pl.list):find("- 9 more assignments", 1, true), "+ N more opens the rest with who takes each")
  ok(mine:find("For Vengeance Demon Hunter.", 1, true) and mine:find("Yours to kick (Disrupt)\n", 1, true) and mine:find("Essence Disruption Temple Disruptor  with Ret Paladin", 1, true)
    and mine:find("Flame Shock Twisted Hexxer  with Fire Mage", 1, true) and mine:find("Backup on Lightning Bolt, Venom Bolt.", 1, true) and mine:find("Your defensives (4 tank busters)", 1, true) and mine:find("BLOODLUST", 1, true)
    and not mine:find("1st of 2", 1, true) and mine:find("The exact order is under Everything.", 1, true), "Your plan: yours, who shares each, backups; the Bloodlust plan under it:\n" .. mine)
  ok(pl.postEssBtn:IsEnabled() and pl.postEssBtn.text:GetText() == "Post essentials" and pl.postEssBtn.tooltip:find("KICK Flame Shock + Poison Spit: Vengeance Demon Hunter, Fire Mage", 1, true)
    and pl.postCount:GetText() == "8 lines (essentials)" and pl.postPlanBtn.text:GetText() == "Post everything" and pl.postGapsBtn:IsEnabled(),
    "three post buttons; the default one previews its text and says how long it is")
  ROSTER.party1 = { guid = "H", name = "Hal", class = "SHAMAN", role = "HEALER" }
  SENT = {}
  pl.postEssBtn:Click(); pl.postEssBtn:Click(); RunTimers()   -- the planner's group in a real party: twice (1.8.0)
  ok(#SENT == 8 and SENT[1].channel == "PARTY" and SENT[1].msg == "[Ensemble] Temple of Sethraliss, the big ones:" and SENT[7].msg == "STOP Arrow Barrage: anyone with CC",
    "Post essentials sends the Essentials post to party chat (" .. #SENT .. " lines)")
  SENT = {}
  pl.postPlanBtn:Click(); pl.postPlanBtn:Click(); RunTimers()
  ok(#SENT == 9 and SENT[1].msg:find("assignments. Kick your own casts first", 1, true) and SENT[2].msg:find("^Lust: "), "Post everything sends the per-player post, with the stop anyone can take (1.8.0)")
  ROSTER.party1 = nil
  WT:HideRow(TOS, "TOS_ACCUMULATE", 3); RunTimers()
  ok(dump(pl.list):find("1 trash row hidden by you isn't in the plan or its posts: Accumulate Charge.", 1, true) and dump(pl.list):find("THE BIG ONES (6)", 1, true) and dump(pl.list):find("9 more assignments", 1, true),
    "the Plan follows a trash change at once, and says what it left out")
  WT:ResetTrash(TOS); RunTimers()
  pl.viewSwitch.btns.everything:Click(); RunTimers()
  ok(dump(pl.mine):find("YOUR ASSIGNMENTS", 1, true) and dump(pl.mine):find("1st of 2", 1, true) and dump(pl.list):find("Kick: Veng Demon Hunter > Ret Paladin", 1, true)
    and not dump(pl.list):find("THE BIG ONES", 1, true) and e.db.settings.view.composition == "essentials", "Everything on the Plan tab is the full sheet with the exact order")
  e.db.currentComp = { 0, 0, 0, 0, 0 }
  pl.viewSwitch.btns.essentials:Click(); RunTimers()
  ok(dump(pl.list):find("THE BIG ONES (7)", 1, true) and not dump(pl.list):find("Resto Shaman", 1, true) and not pl.postEssBtn:IsEnabled()
    and pl.postEssBtn.tooltip == "Add players first." and pl.postCount:GetText() == "", "no players: the big ones from the data, no owners, posts off")

  -- Dungeon tab, layout 2A.
  U:SetTab("dungeons"); RunTimers()
  U:SetPrimerPick(TOS); U:Refresh(); RunTimers()
  local pp = U.pp
  ok(pp.roleBtns.YOU.text:GetText() == "You: Tank" and pp.roleBtns.YOU.active and not pp.roleBtns.ALL.active and pp.viewSwitch.btns.essentials.active
    and clean(pp.walkTitle:GetText()) == "WALKTHROUGH for tanks, in the order you meet it" or clean(pp.walkTitle:GetText()) == "Walkthrough for tanks, in the order you meet it",
    "the role filter starts on You (your spec's role): " .. clean(pp.walkTitle:GetText()))
  local brief, walk = dump(pp.brief), dump(pp.asks)
  ok(clean(pp.briefTitle:GetText()):find("VENG DEMON HUNTER", 1, true) and brief:find("Kick (Disrupt)\nFirst:  Essence Disruption Temple Disruptor", 1, true)
    and brief:find("Not yours, but know it\n Imbued Conduction Imbued Stormcaller  CRITICAL", 1, true) and brief:find("Bloodlust (suggested)\n1. Merektha, on pull", 1, true)
    and brief:find("No group needed.", 1, true), "Your brief is the left panel:\n" .. brief)
  ok(pp.bossBtn:IsShown() and pp.bestBtn.text:GetText() == "Best classes here" and pp.value == nil, "Open boss cards and Best classes here sit under the brief")
  ok(walk:find("TRASH BEFORE ADDERIS AND ASPIX\nHIGH  Kick   Lightning Bolt (Storm Adept, Imbued Stormcaller)\nHIGH  Stop   Arrow Barrage (Sandswept Hunter channel)\n+ 2 more: Serrated Charge, Sunder Slam / Lightning Bite / Venomous Slash / Tainted Strike", 1, true),
    "Essentials: the critical and high rows, one line each, the rest counted and named:\n" .. walk)
  ok(walk:find("TRASH BEFORE GALVAZZT\nHIGH  Purge   Accumulate Charge (Agitated Nimbus)\nCRITICAL  Magic dispel   Imbued Conduction (Imbued Stormcaller)  (not your role's, but know it)\nDispel every one or it stuns on expiry.", 1, true)
    and walk:find("Also here: Lightning Bolt (kick)", 1, true), "a critical row shows for every role; a need already shown is named on Also here")
  ok(not walk:find("Random-target bolt", 1, true) and walk:find("> Edit this section", 1, true) and walk:find("+ 2 for other roles", 1, true),
    "explanations move to hover; each trash section can be edited; other roles' boss lines are counted")
  local lb = button(pp.asks, "HIGH  Kick   Lightning Bolt")
  ok(lb and lb.tip:find("Random-target bolt; keep interrupts on it.", 1, true) and lb.tip:find("Interrupt:", 1, true), "hover a row for its note and what the need means")
  button(pp.asks, "+ 2 more: Serrated Charge"):Click(); RunTimers()
  ok(dump(pp.asks):find("MEDIUM  External   Sunder Slam", 1, true) and dump(pp.asks):find("- 2 more (medium and low)", 1, true), "+ N more opens that section's rest in full")
  pp.roleBtns.DPS:Click(); RunTimers()
  walk = dump(pp.asks)
  ok(e.db.settings.walkRole == "DPS" and walk:find("CRITICAL  Magic dispel   Imbued Conduction", 1, true) and not walk:find("External   Sunder Slam", 1, true)
    and walk:find("for other roles (medium and low): Sunder Slam", 1, true), "another role: its own rows, still every critical one, the rest counted (1.7.0 review, R4)")
  pp.roleBtns.ALL:Click(); RunTimers()
  ok(dump(pp.asks):find("CRITICAL  Magic dispel   Imbued Conduction (Imbued Stormcaller)\nDispel every one", 1, true) and not dump(pp.asks):find("not your role's", 1, true), "All: nothing is marked as another role's")
  pp.viewSwitch.btns.everything:Click(); RunTimers()
  walk = dump(pp.asks)
  local _, lbRows = walk:gsub("INTERRUPT   Lightning Bolt", "")
  ok(lbRows == 2 and walk:find("Random-target bolt; keep interrupts on it.", 1, true) and not walk:find("Also here:", 1, true) and walk:find("> Edit this section", 1, true)
    and dump(pp.brief):find("Kick (Disrupt)", 1, true), "Everything: every row in full in every section, as before; the brief stays")
  U:ShowBestClasses(); RunTimers()
  ok(U.bestClasses:IsShown() and clean(U.bestClasses.title:GetText()) == "BEST CLASSES: TEMPLE OF SETHRALISS" and dump(U.bestClasses.list):find("answers:", 1, true), "Best classes here opens the old right-hand column")
  U.bestClasses:Hide()
  pp.viewSwitch.btns.essentials:Click(); pp.roleBtns.YOU:Click(); RunTimers()

  -- The trash editor, from the walkthrough.
  local edits = {}
  for i = 1, pp.asks.bused do local bb = pp.asks.bpool[i]; if bb:IsShown() and rawget(bb, "tip") and bb.tip:find("Hide the trash your group skips", 1, true) then edits[#edits + 1] = bb end end
  ok(#edits == 4, "an Edit this section link under each of the four trash sections (" .. #edits .. ")")
  edits[3]:Click(); RunTimers()
  local ed = U.trashEditor
  ok(ed and ed:IsShown() and clean(ed.title:GetText()) == "Edit section: Trash before Galvazzt  (Temple of Sethraliss)" and ed.dk == TOS and ed.section == 3
    and dump(ed.list):find("CRITICAL  Magic dispel   Imbued Conduction (Imbued Stormcaller)\n> Hide: we skip this\n> Move to another section...", 1, true)
    and clean(ed.note:GetText()) == "Nothing changed: this dungeon follows the guides." and not ed.reset:IsEnabled(), "the section editor lists the section's rows:\n" .. dump(ed.list))
  local hides = {}
  for i = 1, ed.list.bused do local bb = ed.list.bpool[i]; if bb:IsShown() and rawget(bb, "tip") and bb.tip:find("Leave it out of this section", 1, true) then hides[#hides + 1] = bb end end
  ok(#hides == 3, "three rows to hide before Galvazzt")
  button(ed.list, "> Hide: we skip this"):Click(); RunTimers()
  ok(e.db.trashEdits[TOS].TOS_IMBUED_CONDUCTION[3] == 0 and dump(ed.list):find("hidden by you: CRITICAL  Magic dispel   Imbued Conduction", 1, true)
    and dump(ed.list):find("> Show it again", 1, true) and clean(ed.note:GetText()) == "1 hidden and 0 moved in this dungeon." and ed.reset:IsEnabled(), "Hide in the editor: the row turns to hidden, with Show it again")
  walk = dump(pp.asks)
  ok(walk:find("1 hidden by you: Imbued Conduction", 1, true) and walk:find("Trash sections: 1 hidden and 0 moved by you.  > Reset to the guides", 1, true)
    and not walk:find("CRITICAL  Magic dispel", 1, true), "the walkthrough follows at once: the row is gone, counted and named")
  ok(dump(pp.brief):find("1 trash row hidden by you (left out here).", 1, true) and not dump(pp.brief):find("Imbued Conduction", 1, true), "Your brief leaves it out and counts it")
  local items = U:TrashMoveMenu(nil, TOS, "TOS_LIGHTNING_BOLT", 3, 3)
  ok(#items == 4 and items[1].header and items[2].text == "Trash before Adderis and Aspix" and items[4].text == "Trash before Avatar of Sethraliss", "Move to: every other boss's section")
  items[4].onClick(); RunTimers()
  ok(e.db.trashEdits[TOS].TOS_LIGHTNING_BOLT[3] == 4 and dump(ed.list):find("moved by you to Trash before Avatar of Sethraliss: HIGH  Kick   Lightning Bolt", 1, true)
    and dump(pp.asks):find("TRASH BEFORE AVATAR OF SETHRALISS", 1, true), "Move in the editor: the row leaves this section for the other")
  U:OpenTrashEditor(TOS, 4)
  ok(dump(ed.list):find("moved here by you (from Trash before Galvazzt)", 1, true) and dump(ed.list):find("> Put it back (Trash before Galvazzt)", 1, true), "the other section shows where the row came from")
  ed.reset:Click(); RunTimers()
  ok(e.db.trashEdits[TOS] == nil and dump(pp.asks):find("CRITICAL  Magic dispel   Imbued Conduction", 1, true) and not dump(pp.asks):find("hidden by you", 1, true)
    and not ed.reset:IsEnabled(), "Reset to the guides puts everything back")
  ed:Hide()

  -- The boss window: the trash on the way, then the card.
  local function winTitle() return clean(BW.title:GetText()) .. "  " .. clean(BW.page:GetText()) end
  ok(#BC:Pages(TOS) == 8 and BC:Pages(TOS)[1].phase == "trash" and BC:Pages(TOS)[2].phase == "boss" and BC:HasTrashPage(TOS, 3), "pages: the trash before each boss, then the boss")
  ok(#BC:Pages("AltarOfFangs") == 6 and #BC:Pages("Nope") == 0, "every boss with trash rows gets a page for them")
  BW:Open(TOS); RunTimers()
  ok(winTitle():find("^Adderis and Aspix  1/4") and BW.post:IsShown() and BW.shownPhase == "boss", "opened by hand: the first boss's card, as before")
  BW:Step(-1)
  local function winText() local t = {} for _, it in ipairs(BW.items) do t[#t + 1] = "[" .. clean(it.tag) .. "] " .. clean(it.text) end return table.concat(t, "\n") end
  ok(winTitle() == "On the way to Adderis and Aspix  1/4" and BW.post:IsShown() and BW.shownPhase == "trash", "the arrows page to the trash before it, which has a Post of its own (block 103)")
  ok(winText() == "[STOP] HIGH   Arrow Barrage (Sandswept Hunter channel)\n[KICK] HIGH   Lightning Bolt (Storm Adept, Imbued Stormcaller)\n[TANK] Defensive:  Sunder Slam,  Lightning Bite (Merektha),  Venomous Slash,  Tainted Strike (Avatar of Sethraliss)\n[] + 1 more: bleed Serrated Charge\n[] + 1 for other roles (the role button shows them).\n[] Next: Adderis and Aspix \194\183 no Bloodlust planned",
    "alone: what happens in the section, no names:\n" .. winText())
  BW:Step(1); BW:Step(1)
  ok(winTitle() == "On the way to Merektha  2/4" and winText():find("Next: Merektha \194\183 Bloodlust on pull", 1, true), "the next page is the next section, which says a Bloodlust is planned on its boss")
  BW.edit:GetScript("OnClick")(BW.edit); RunTimers()
  ok(ed:IsShown() and ed.section == 2, "Edit on a trash page opens that section's editor")
  ed:Hide()
  -- In a group.
  ROSTER.party1 = { guid = "A", name = "Ann", class = "PRIEST", role = "HEALER" }
  ROSTER.party2 = { guid = "B", name = "Bob", class = "MAGE", role = "DAMAGER" }
  ROSTER.party3 = { guid = "C", name = "Cal", class = "PALADIN", role = "DAMAGER" }
  ROSTER.party4 = { guid = "D", name = "Dee", class = "DRUID", role = "DAMAGER" }
  INSPECT_CACHE = { A = 257, B = 63, C = 70, D = 102 }
  e.Tracker:Rescan(); RunTimers(); RunTimers()
  BW.view = { dk = TOS, index = 3, phase = "trash" }; BW:Refresh()
  ok(winText() == "[KICK] HIGH   Lightning Bolt (Storm Adept, Imbued Stormcaller)  yours with Cal\n[DISPEL] CRITICAL   Imbued Conduction (Imbued Stormcaller)  Ann no backup\n[PURGE] HIGH   Accumulate Charge (Agitated Nimbus)  Bob\n[] Next: Galvazzt \194\183 no Bloodlust planned",
    "in a group: your row on top with who shares it, then the others with their owners:\n" .. winText())
  ok(BW.items[1].job and not BW.items[2].job, "your row is highlighted")
  WT:HideRow(TOS, "TOS_ACCUMULATE", 3); RunTimers()
  ok(winText():find("[] 1 hidden by you: Accumulate Charge", 1, true) and not winText():find("[PURGE]", 1, true), "a hidden row leaves the window too, and stays counted")
  WT:ResetTrash(TOS); RunTimers()
  -- The Dungeon tab's brief follows the group while the tab is open.
  U:SetTab("dungeons"); RunTimers(); RunTimers()
  ok(e.Tracker.enabled and dump(pp.brief):find("Essence Disruption Temple Disruptor  with Cal", 1, true) and dump(pp.brief):find("Ann takes it.", 1, true)
    and dump(pp.brief):find("For the group you're in.", 1, true), "in a group the brief says Yours and names who shares each cast:\n" .. dump(pp.brief))
  U:Hide()
  -- Inside the dungeon: follows pulls and kills.
  BW:Hide(true)
  local realCur = e.CurrentInstanceDungeon
  e.CurrentInstanceDungeon = function() return TOS end
  BC:CheckZone(); RunTimers()
  ok(BW:IsShown() and BC:Phase() == "trash" and winTitle() == "On the way to Adderis and Aspix  1/4" and e.db.bossProgress.phase == "trash", "entering the dungeon: the trash on the way to the first boss")
  BC:OnEncounterStart(0, "Adderis and Aspix"); RunTimers()
  ok(BC:Phase() == "boss" and winTitle():find("^Adderis and Aspix  1/4") and BW.post:IsShown(), "on the pull: the boss card")
  BC:OnEncounterEnd(0, "Adderis and Aspix", 8, 5, 0); RunTimers()
  ok(BC:Phase() == "boss" and BC.state.index == 1, "a wipe keeps the card")
  BC:OnEncounterEnd(0, "Adderis and Aspix", 8, 5, 1); RunTimers()
  ok(BC:Phase() == "trash" and BC.state.index == 2 and winTitle() == "On the way to Merektha  2/4", "after the kill: the trash on the way to the next boss")
  BW:Step(1)
  ok(BC:Phase() == "boss" and BC.state.index == 2, "inside, the arrows page the same way")
  for _, name in ipairs({ "Merektha", "Galvazzt", "Avatar of Sethraliss" }) do BC:OnEncounterEnd(0, name, 8, 5, 1) end
  RunTimers()
  ok(BC:Phase() == "boss" and BC.state.index == 4 and clean(BW.title:GetText()):find("(defeated)", 1, true), "after the last kill the last card stays, marked defeated")
  local rep = e.Report:Build()
  ok(rep:find("Views: Composition essentials, Dungeon essentials (role filter YOU), Plan essentials | trash rows changed by you: 0 hidden, 0 moved in 0 dungeon(s)", 1, true)
    and rep:find("in Temple of Sethraliss (the boss card)", 1, true), "the report names the views, the trash changes (counts) and the boss window's page")
  local checks = table.concat(e.Verify:Report().checks, "\n")
  ok(checks:find("boss window pages: ", 1, true) and checks:find("here now: the card of boss 4 of 4", 1, true), "the checks count the boss window's pages and say where it is")
  -- A /reload mid-fight opens on the card; between pulls on the trash.
  BC:Leave(); e.db.bossProgress = { dk = TOS, index = 2, killed = { [1] = true }, at = time() }
  ENCOUNTER_IN_PROGRESS = true
  BC:Enter(TOS)
  ok(BC:Phase() == "boss" and BC.state.index == 2, "coming back mid-fight opens on the boss card")
  BC:Leave(); ENCOUNTER_IN_PROGRESS = nil
  e.db.bossProgress = { dk = TOS, index = 2, killed = { [1] = true }, at = time() }
  BC:Enter(TOS)
  ok(BC:Phase() == "trash" and BC.state.index == 2, "coming back between pulls opens on the trash")
  -- A section with every row hidden keeps its page (the count); one that never had rows has none.
  for _, id in ipairs({ "TOS_CYTOTOXIN", "TOS_SPARE", "TOS_ADDLE_MIND", "TOS_BLEED" }) do WT:HideRow(TOS, id, 2) end
  ok(BC:HasTrashPage(TOS, 2) and #WT:TrashStep(TOS, 2).reqs == 0 and #WT:TrashStep(TOS, 2).hidden == 4, "a section you hid completely still has its page, with the count")
  WT:ResetTrash(TOS)
  BC:Leave()
  e.CurrentInstanceDungeon = realCur
  BW:Hide(true)

  -- Presets and the General setting.
  U:ApplySettingsPreset("expert")
  ok(U:AllViews() == "everything" and U:View("plan") == "everything", "Expert: Everything on every tab")
  U:SetView("plan", "essentials")
  ok(U:AllViews() == nil and U:CurrentSettingsPreset() == nil, "tabs on different views read as your own mix")
  U:ApplySettingsPreset("learning")
  ok(U:AllViews() == "essentials" and U:CurrentSettingsPreset() == "learning", "Learning: Essentials on every tab")
  e.db.settings.view.dungeons = "everything"
  U:ResetSettingsSection("general")
  ok(e.db.settings.view.dungeons == "essentials" and e.db.settings.walkRole == "YOU", "Reset section (General) puts the views and the role filter back")

  -- 125% text at the smallest window: the new labels fit their boxes (the stand-in measure of block 67).
  local function measure(self)
    local t = tostring(rawget(self, "_text") or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "  ")
    return #t * (rawget(self, "_fontSize") or 12) * 0.6
  end
  for _, fr in ipairs(ALLFRAMES) do rawset(fr, "GetUnboundedStringWidth", measure) end
  U:Show("dungeons"); RunTimers()
  U:SetTextSize(125); RunTimers()
  local function fits(btn, pad) return measure(btn.text) <= (btn:GetWidth() or 0) - (pad or 12) end
  local allFit, which = true, ""
  for name, btn in pairs({ you = pp.roleBtns.YOU, all = pp.roleBtns.ALL, tank = pp.roleBtns.TANK, heal = pp.roleBtns.HEAL, dps = pp.roleBtns.DPS,
    ess = pp.viewSwitch.btns.essentials, every = pp.viewSwitch.btns.everything, boss = pp.bossBtn, best = pp.bestBtn,
    postEss = pl.postEssBtn, postAll = pl.postPlanBtn, postGaps = pl.postGapsBtn, bestKey = cp.bestKeyBtn }) do
    if not fits(btn) then allFit = false; which = which .. " " .. name end
  end
  ok(allFit, "125%: every new button label fits its box (stand-in measure):" .. which)
  ok(fits(cp.modeBtn, 44) and fits(pl.modeBtn, 44), "125%: \"Auto: My party\" still fits the mode menus")
  pp.roleBtns.YOU.text:SetText("You: Healer")
  ok(fits(pp.roleBtns.YOU), "125%: \"You: Healer\" fits")
  U:SetTextSize(100); RunTimers()
  U:Hide()

  -- The severity audit (November 17): severity decides what Essentials shows first.
  local function sev(dk, id) for _, q in ipairs(e.Dungeons.list[dk].requirements) do if q.id == id then return q.severity end end end
  local audit = { MurderRow = { MR_HEARTSTOP = "high", MR_SOOTHE = "high", MR_CURSE_OF_DOOM = "high", MR_CORRODING = "high",
      MR_BLADE_DANCE = "medium", MR_FEL_MISSILES = "medium", MR_HEALTH_FUNNEL = "medium" },
    TempleOfSethraliss = { TOS_ACCUMULATE = "high", TOS_POISON_SPIT = "high" }, KingsRest = { KR_FROST_SHOCK = "medium", KR_SOOTHE = "medium" } }
  local auditOK, wrong = true, ""
  for dk, rows in pairs(audit) do for id, want in pairs(rows) do
    if sev(dk, id) ~= want then auditOK = false; wrong = wrong .. " " .. id .. "=" .. tostring(sev(dk, id)) end
  end end
  ok(auditOK, "the audited severities (nine changed; Health Funnel and Kings' Rest's soothe row kept):" .. wrong)

  -- The files, and What's new for this version.
  local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local t = f:read("*a"); f:close(); return t end
  ok(#FILES == 26 and FILES[11] == "Walkthrough.lua" and FILES[12] == "Brief.lua" and FILES[19] == "UI.lua" and FILES[20] == "Essentials.lua", "two new files, loaded after what they use (" .. #FILES .. ")")
  local h170
  for _, h in ipairs(e.HIGHLIGHTS or {}) do if h.version == "1.7.0" then h170 = h end end
  ok(h170 and #h170.items >= 2, "1.7.0 has highlights for What's new")
  KEEP_VIEW = nil
  EnsembleDB = nil
  e.state.keyLevelOverride = nil
  ROSTER, LISTING, APPLICANTS, INSPECT_CACHE = savedRoster, savedListing, savedApps, savedCache
  OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = savedOwned, savedLevel, savedAffixes
end

-- 88. The 1.7.0 review fixes (November 17): stoppers posted as stops, the role filter never
-- hides a critical row or an uncounted one, Your brief's big kicks, the group joined with the
-- Dungeon tab open, hide and move into one section, the objectives turning to trash, and the nits.
do
  local savedRoster, savedListing, savedApps, savedCache = ROSTER, LISTING, APPLICANTS, INSPECT_CACHE
  local savedOwned, savedLevel, savedAffixes = OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES
  local TOS = "TempleOfSethraliss"
  local function clean(t) return (tostring(t or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", "")) end
  local function dump(l) local t = {} for i = 1, l.used do t[#t + 1] = clean(l.pool[i]:GetText()) end return table.concat(t, "\n") end
  local function count(hay, needle) local n, i = 0, 1 while true do local a, b = hay:find(needle, i, true) if not a then return n end n = n + 1; i = b + 1 end end
  KEEP_VIEW = true
  ROSTER = { player = { guid = "P", name = "Etan", class = "PALADIN", spec = 70, role = "DAMAGER" } }
  LISTING, APPLICANTS, INSPECT_CACHE = nil, {}, {}
  OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = nil, nil, {}
  EnsembleDB = nil
  local e = boot()
  local A, AS, BC, BW, WT, UI, Brief = e.Analysis, e.Assignments, e.BossCards, e.BossWindow, e.Walkthrough, e.UI, e.Brief

  -- R1: a row nobody can kick or dispel, owned by who can stop it, is posted as a STOP.
  local function post(group, dk)
    local r = A:Analyze(group, dk, e.db.settings)
    return table.concat(AS:EssentialLines(AS:Build(r), dk, nil), "\n")
  end
  local war = { { specID = 73, isPlayer = true }, { specID = 70 }, { specID = 72 } }
  local aof = post(war, "AltarOfFangs")
  ok(aof:find("STOP Paralyzing Shots (instead of a Magic dispel): Retribution Paladin", 1, true) and not aof:find("Paralyzing Shots (Magic)", 1, true),
    "R1: freedom instead of a Magic dispel is posted as a stop:\n" .. aof)
  local kr = post(war, "KingsRest")
  ok(kr:find("STOP Hex (instead of a Curse dispel): Protection Warrior, Retribution Paladin", 1, true) and not kr:find("DISPEL Hex", 1, true),
    "R1: a curse nobody removes, kicked instead, is a stop:\n" .. kr)
  local vs = post({ { specID = 257, isPlayer = true }, { specID = 256 } }, "VoidscarArena")
  ok(vs:find("STOP Mending Void (instead of a kick): Holy Priest, Discipline Priest", 1, true) and not vs:find("KICK Mending Void", 1, true),
    "R1: two priests stop the cast nobody can kick:\n" .. vs)
  ok(AS.InsteadOf("kick") == "a kick" and AS.InsteadOf("dispel", "Magic") == "a Magic dispel" and AS.InsteadOf("dispel", "Purge") == "a purge"
    and AS.InsteadOf(nil, "Soothe") == "a soothe" and AS.InsteadOf(nil, "kick") == "a kick", "R1: what a stop replaces, in words")
  ok(not kr:find("Intervene, Blessing of Protection, Intervene", 1, true) and not table.concat(AS:ChatLines(AS:Build(A:Analyze(war, "KingsRest", e.db.settings)), "KR", "full"), "\n"):find("Intervene, Blessing of Protection, Intervene", 1, true),
    "nit: two Warriors' Intervene is named once")
  -- The boss window's trash page, as the Ret in that group.
  local realMembers = BC.Members
  BC.Members = function() return { { specID = 73 }, { specID = 70, isPlayer = true }, { specID = 72 } } end
  BC:ClearPlanCache()
  local para, bound, tankRow, claws, tankMine
  for _, idx in ipairs(BC:Order("AltarOfFangs")) do
    for _, row in ipairs(BW:TrashRows("AltarOfFangs", idx, "DPS", false)) do
      local t = clean(row.text)
      if t:find("Paralyzing Shots", 1, true) then para = row end
      if t:find("Ravenous Claws", 1, true) then claws = row end
      if t:find("Corrosive Fangs", 1, true) then tankRow = row; if row.kind == "mine" then tankMine = true end end
    end
  end
  for _, idx in ipairs(BC:Order("KingsRest")) do
    for _, row in ipairs(BW:TrashRows("KingsRest", idx, "DPS", false)) do
      if clean(row.text):find("Bound by Shadow", 1, true) then bound = row end
    end
  end
  ok(para and para.tag == "STOP" and clean(para.text):find("yours (instead of a Magic dispel)", 1, true), "R1: boss window: your stop instead of a dispel is tagged STOP")
  ok(claws and claws.tag == "STOP" and clean(claws.text):find("(instead of a soothe)", 1, true), "R1: boss window: a soothe you stop instead")
  ok(bound and bound.tag == "STOP" and clean(bound.text):find("(instead of a purge)", 1, true) and not clean(bound.text):find("PURGE", 1, true), "R1: boss window: a purge you stop instead")
  ok(tankRow and not tankMine and clean(tankRow.text):find("Noxious Spray (Prot Warrior, Ret Paladin, Fury Warrior) [you can answer it]", 1, true),
    "nit: tank busters anyone with an external answers aren't a DPS's job band: \"you can answer it\"")
  BC.Members = realMembers; BC:ClearPlanCache()

  -- R3: Your brief lists the big kicks someone else owns; "+ N more" is medium and low only.
  local grp = { { specID = 581 }, { specID = 264 }, { specID = 63, isPlayer = true }, { specID = 70 }, { specID = 71 } }
  local r = A:Analyze(grp, TOS, e.db.settings)
  local plan = AS:Build(r)
  local b = Brief:Build(TOS, r, plan)
  local why = {}
  for _, x in ipairs(b.notYours) do why[x.req.id] = x.why end
  ok(why.TOS_ESSENCE_DISRUPTION and why.TOS_ESSENCE_DISRUPTION:find("kick it. Kick it when theirs is down.", 1, true) and why.TOS_POISON_SPIT and why.TOS_LIGHTNING_BOLT,
    "R3: the high kicks others own are under Not yours, with who takes them")
  local shown = {}
  for _, list in ipairs({ b.kick.mine, b.kick.free, b.kick.backup, b.stop.mine, b.stop.also, b.dispel.mine, b.dispel.backup, b.defense.mine, b.notYours }) do
    for _, x in ipairs(list) do shown[x.req.id] = true end
  end
  local bigHidden, smallCount = 0, 0
  for _, x in ipairs(AS:Rows(plan)) do if not shown[x.row.req.id] then if x.big then bigHidden = bigHidden + 1 else smallCount = smallCount + 1 end end end
  ok(bigHidden == 0 and b.restBig == 0 and b.rest == smallCount and b.rest > 0, "R3: every big row is in the brief; the count is only the medium and low ones")
  -- Every spec, every dungeon, solo and in that group: no big row is left to the count.
  local leak = ""
  for _, dk in ipairs(e.Dungeons.order) do
    for _, sp in ipairs({ 581, 264, 63, 70, 257, 102, 73 }) do
      local g = { { specID = sp, isPlayer = true }, { specID = 104 }, { specID = 65 }, { specID = 253 } }
      local rr = A:Analyze(g, dk, e.db.settings)
      local bb = Brief:Build(dk, rr, AS:Build(rr))
      if bb and bb.restBig > 0 then leak = leak .. " " .. dk .. "/" .. sp end
      local rs = A:Analyze({ { specID = sp, isPlayer = true } }, dk, e.db.settings)
      local bs = Brief:Build(dk, rs, AS:Build(rs))
      if bs and bs.restBig > 0 then leak = leak .. " " .. dk .. "/" .. sp .. "(solo)" end
    end
  end
  ok(leak == "", "R3: no brief leaves a critical or high row to the count:" .. leak)
  local rd = A:Analyze({ { specID = 72, isPlayer = true }, { specID = 73 } }, "AltarOfFangs", e.db.settings)
  local bd = Brief:Build("AltarOfFangs", rd, AS:Build(rd))
  local tankNote = false
  for _, x in ipairs(bd.notYours) do if x.why:find("A tank buster", 1, true) then tankNote = true end end
  local hasBigTank = false
  for _, x in ipairs(AS:Rows(AS:Build(rd))) do if x.big and e.Dungeons:CategoryOf(x.row.req) == "tank" then hasBigTank = true end end
  ok((not hasBigTank) or tankNote, "R3: a DPS's brief names a big tank buster rather than counting it")
  -- A stop-instead kick someone else owns.
  local rp = A:Analyze({ { specID = 257 }, { specID = 256, isPlayer = true } }, "VoidscarArena", e.db.settings)
  local bp = Brief:Build("VoidscarArena", rp, AS:Build(rp))
  ok(#bp.stop.mine > 0 and bp.stop.mine[1].instead == "kick", "R3: your stop instead of a kick stays under Stop")

  -- R2: the Everything walkthrough keeps other roles' critical rows and counts the rest.
  UI:Show(); UI:SetTab("dungeons"); UI:SetPrimerPick(TOS)
  e.db.settings.walkRole = "YOU"; e.db.settings.view.dungeons = "everything"
  UI:RefreshPrimer()
  local ev = dump(UI.pp.asks)
  ok(ev:find("Imbued Conduction (Imbued Stormcaller)  CRITICAL  (not your role's, but know it)", 1, true),
    "R2: Everything, filtered to a DPS, still shows the critical Magic dispel, marked:\n" .. ev)
  ok(ev:find("+ 1 for other roles: Addle Mind (curse dispel)", 1, true) and ev:find("for other roles: Sunder Slam (external)", 1, true) and not ev:find("EXTERNAL   Sunder Slam", 1, true),
    "R2: the rows the filter leaves out are counted and named")
  e.db.settings.walkRole = "ALL"; UI:RefreshPrimer()
  local all = dump(UI.pp.asks)
  ok(not all:find("for other roles", 1, true) and not all:find("not your role's", 1, true), "R2: All marks and counts nothing")

  -- R4: Essentials: a big repeat from another role is on Also here, and the section isn't
  -- called empty when big rows recur.
  e.db.settings.walkRole = "YOU"; e.db.settings.view.dungeons = "essentials"
  ROSTER.player = { guid = "P", name = "Etan", class = "WARRIOR", spec = 72, role = "DAMAGER" }
  UI:SetPrimerPick("AltarOfFangs"); UI:RefreshPrimer()
  local es = dump(UI.pp.asks)
  local zul = es:match("TRASH BEFORE ZUL'JAN\n(.-)> Edit this section") or ""
  ok(zul:find("Envenom DoTs (poison dispel, high, other roles)", 1, true) and not zul:find("Nothing critical or high", 1, true),
    "R4: Trash before Zul'jan names the other role's high repeat and isn't called empty:\n" .. zul)
  ok(es:find("for other roles (medium and low): Corrosive Fangs", 1, true), "R4: other roles' medium and low rows are counted")
  ROSTER.player = { guid = "P", name = "Etan", class = "PALADIN", spec = 70, role = "DAMAGER" }

  -- R5: joining a group with the Dungeon tab open: the brief follows the group.
  UI:SetPrimerPick(TOS); UI:RefreshPrimer(); RunTimers()
  ok(not e.Tracker.enabled and dump(UI.pp.brief):find("No group needed", 1, true), "R5: alone on the Dungeon tab: no tracker, a solo brief")
  ROSTER.party1 = { guid = "A", name = "Ann", class = "SHAMAN", spec = 264, role = "HEALER" }
  ROSTER.party2 = { guid = "B", name = "Bob", class = "MAGE", spec = 63, role = "DAMAGER" }
  INSPECT_CACHE = { A = 264, B = 63 }
  for _, fr in ipairs(ALLFRAMES) do
    if fr._events and fr._events.GROUP_ROSTER_UPDATE and fr._scripts.OnEvent then pcall(fr._scripts.OnEvent, fr, "GROUP_ROSTER_UPDATE") end
  end
  RunTimers(); UI:RefreshPrimer()
  ok(e.Tracker.enabled and not dump(UI.pp.brief):find("No group needed", 1, true), "R5: a group joined with the tab open turns the roster on and the brief names the group")
  ROSTER.party1, ROSTER.party2 = nil, nil
  for _, fr in ipairs(ALLFRAMES) do
    if fr._events and fr._events.GROUP_ROSTER_UPDATE and fr._scripts.OnEvent then pcall(fr._scripts.OnEvent, fr, "GROUP_ROSTER_UPDATE") end
  end
  RunTimers()
  ok(not e.Tracker.enabled, "R5: leaving the group with the tab open lets the roster go")
  UI:Hide()

  -- R6: hide a row in one section, then move it there from another: it shows, not also hidden.
  ok(WT:HideRow(TOS, "TOS_LIGHTNING_BOLT", 3) and WT:MoveRow(TOS, "TOS_LIGHTNING_BOLT", 1, 3), "R6: hide in 3, move 1 -> 3")
  local h3, s3 = false, false
  for _, st in ipairs(WT:Build(TOS).steps) do
    if st.kind == "trash" and st.boss == 3 then
      for _, q in ipairs(st.reqs) do if q.id == "TOS_LIGHTNING_BOLT" then s3 = true end end
      for _, q in ipairs(st.hidden) do if q.id == "TOS_LIGHTNING_BOLT" then h3 = true end end
    end
  end
  local state3
  for _, x in ipairs(WT:SectionRows(TOS, 3)) do if x.req.id == "TOS_LIGHTNING_BOLT" then state3 = x.state end end
  ok(s3 and not h3 and state3 == "shown" and select(1, WT:TrashEditCounts(TOS)) == 0, "R6: the move shows it there and clears that hide")
  WT:ResetTrash(TOS)
  e.db.trashEdits[TOS] = { TOS_LIGHTNING_BOLT = { [1] = 3, [3] = 0 } }   -- a save from before the fix
  WT.trashVersion = (WT.trashVersion or 0) + 1
  h3, s3 = false, false
  for _, st in ipairs(WT:Build(TOS).steps) do
    if st.kind == "trash" and st.boss == 3 then
      for _, q in ipairs(st.reqs) do if q.id == "TOS_LIGHTNING_BOLT" then s3 = true end end
      for _, q in ipairs(st.hidden) do if q.id == "TOS_LIGHTNING_BOLT" then h3 = true end end
    end
  end
  for _, x in ipairs(WT:SectionRows(TOS, 3)) do if x.req.id == "TOS_LIGHTNING_BOLT" then state3 = x.state end end
  ok(s3 and not h3 and state3 == "movedIn", "R6: an older save holding both shows the row once, as moved in, not also hidden")
  WT:ResetTrash(TOS)

  -- R7: the boss on screen dies by its objective while the encounter still reads as in
  -- progress: the window turns to the next boss's trash, not its card.
  local realCrit, realIEIP = e.History.BossCriteria, IsEncounterInProgress
  BC.state = { dk = TOS, killed = {} }; BC:NewRun()
  local first = BC:Order(TOS)[1]
  BC:Show(first, "boss")
  IsEncounterInProgress = function() return true end
  e.History.BossCriteria = function() return { { completed = true, enc = nil, name = BC:Boss(TOS, first).name } } end
  BC:SyncObjectives()
  ok(BC.state.killed[first] and BC.state.index ~= first and BC:Phase() == "trash", "R7: a kill seen through the objectives turns to the next boss's trash")
  -- Catching up after a /reload mid-fight on the next boss keeps its card.
  BC.state = { dk = TOS, killed = {} }; BC:NewRun()
  local second = BC:Order(TOS)[2]
  BC:Show(second, "boss")
  BC:SyncObjectives()
  ok(BC.state.index == second and BC:Phase() == "boss", "R7: catching up on an earlier kill while fighting the next boss keeps its card")
  e.History.BossCriteria, IsEncounterInProgress = realCrit, realIEIP
  BC:Leave()

  -- Nit: the guide's chat line names the Plan's post buttons.
  local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local t = f:read("*a"); f:close(); return t end
  local guide = slurp(ADDON_DIR .. "/../docs/Guide.md") or ""
  ok(not guide:find("Post assignments covers", 1, true) and not guide:find("matched the kill is matched", 1, true), "nit: the guide's stale button name and doubled words are gone")

  -- The TOC lists 12.1.7 (live December 1); 12.1.5 was dropped once it was gone.
  local toc = slurp(ADDON_DIR .. "/Ensemble.toc") or ""
  local iface = toc:match("## Interface:%s*([^\r\n]+)") or ""
  ok(iface == "120107", "the TOC's interface line lists 12.1.7 only: " .. iface)

  KEEP_VIEW = nil
  EnsembleDB = nil
  ROSTER, LISTING, APPLICANTS, INSPECT_CACHE = savedRoster, savedListing, savedApps, savedCache
  OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = savedOwned, savedLevel, savedAffixes
end

-- 89. 1.7.1 (found in game November 23): only a dungeon listing counts as hosting. A raid, quest, PvP or custom listing
-- keeps the Applicant fit panel, the Applicants tab, Composition's applicants, Fill group,
-- Auto-fill, reserved slots and the tooltip lines quiet (found in game November 23, 2026).
do
  local savedRoster, savedListing, savedApps, savedCache = ROSTER, LISTING, APPLICANTS, INSPECT_CACHE
  local savedInfo = LISTING_INFO
  ROSTER = { player = { guid = "P", name = "Etan", class = "DEMONHUNTER", spec = 581, role = "TANK" } }
  APPLICANTS = { [1] = { { name = "Mia-Realm", class = "MAGE", role = "DAMAGER", spec = 63, score = 2800 } },
                 [2] = { { name = "Bo-Realm", class = "PRIEST", role = "HEALER", spec = 257, score = 2700 } } }
  LISTING, LISTING_INFO, INSPECT_CACHE = nil, nil, {}
  EnsembleDB = nil
  local e = boot()
  local T, UI, FG = e.Tracker, e.UI, e.FillGroup
  local RAID = "The Venomous Abyss (Heroic)"

  -- What kind of listing it is.
  ok(T:ListingKind() == nil and not T:HostingDungeon(), "no listing: no kind")
  LISTING = "Voidscar Arena (Mythic Keystone)"
  local k, why = T:ListingKind()
  ok(k == "dungeon" and why == "dungeon match", "a Season dungeon listing is a dungeon: " .. tostring(why))
  LISTING, LISTING_INFO = RAID, { categoryID = 3, isMythicPlusActivity = false }
  k, why = T:ListingKind()
  ok(k == "other" and why == "activity" and not T:HostingDungeon(), "a raid listing isn't")
  LISTING_INFO = nil
  ok(T:ListingKind() == "other", "nor is a listing the game describes with no category or Mythic+ flag")
  LISTING, LISTING_INFO = "Some Future Dungeon", { isMythicPlusActivity = true }
  k, why = T:ListingKind()
  ok(k == "dungeon" and why == "Mythic+ activity", "a Mythic+ key for a dungeon our data doesn't know counts (the game's flag)")
  LISTING_INFO = { categoryID = 2 }
  k, why = T:ListingKind()
  ok(k == "dungeon" and why == "dungeon category", "... or the game's Dungeons category")
  LISTING_INFO = false
  k, why = T:ListingKind()
  ok(k == "dungeon" and why == "unreadable", "an activity the game doesn't describe keeps the host features on, as before")

  -- Raid listing with applicants and the Group Finder open: nothing of Ensemble's shows.
  e.db.settings.fill.autoArm = true
  LISTING, LISTING_INFO = nil, nil
  UI:OnListingUpdate("PLAYER_ENTERING_WORLD")
  LISTING, LISTING_INFO = RAID, { categoryID = 3 }
  UI:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  ok(not FG.armed, "a new raid listing doesn't arm Auto-fill")
  ok(not (UI.frame and UI.frame:IsShown()), "a raid listing doesn't open the window")
  PVEFrame:Show(); RunTimers()
  T:Rescan(); RunTimers(); UI:RefreshFinderPanel()
  ok(not T.hosting and T.listedOther and #T.applicants == 0, "raid listing: not hosting, no applicants read")
  ok(not (UI.fp and UI.fp:IsShown()), "raid listing: the Applicant fit panel stays hidden")
  ok(FG:Current() == nil and UI:FillAlertPlan() == nil, "raid listing: no Fill plan, no Auto-fill alert")
  local tipLines, oldAdd = {}, GameTooltip.AddLine
  GameTooltip.AddLine = function(_, t) tipLines[#tipLines + 1] = t end
  UI:AddApplicantTooltip({ applicantID = 1 })
  GameTooltip.AddLine = oldAdd
  ok(#tipLines == 0, "raid listing: no Ensemble lines on Blizzard's applicant tooltip")
  ok(not e.Players:Listed(), "raid listing: reserved slots don't belong to it (a reservation keeps waiting for a dungeon listing)")
  UI:Show("applicants"); RunTimers()
  ok(UI.ap.idle:IsShown() and tostring(UI.ap.idle.text:GetText()):find("isn't for a dungeon", 1, true), "Applicants tab says why it's empty")
  ok(UI:CompMode() == "builder", "alone with a raid listing, Composition stays on the planner")
  ROSTER.party1 = { guid = "Q", name = "Kai", class = "MAGE", spec = 63, role = "DAMAGER" }
  T:Rescan(); RunTimers()
  UI:Show("composition"); RunTimers()
  ok(UI:CompMode() == "live" and UI.cp.liveStatus:GetText():find("other than a dungeon", 1, true), "in the raid group, Composition's status names the listing")
  ok(not UI.cp.appPanel:IsShown(), "... and shows no applicants under the slots")
  ROSTER.party1 = nil; T:Rescan(); RunTimers()
  ok(e.Report:Build():find("Hosting: no (listed for something other than a dungeon", 1, true), "the report: not hosting, and why")
  ok(e.Verify:Build():find("[SKIP] Group Finder: your listing isn't for a dungeon", 1, true), "the checks skip the host part")
  UI:Hide()

  -- Relist for a dungeon: everything comes back, Auto-fill arms.
  LISTING, LISTING_INFO = "Voidscar Arena (Mythic Keystone)", nil
  UI:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  T:Rescan(); RunTimers(); UI:RefreshFinderPanel()
  ok(T.hosting and not T.listedOther and #T.applicants == 2, "dungeon listing: hosting, applicants read")
  ok(UI.fp and UI.fp:IsShown(), "dungeon listing: the panel shows")
  ok(FG.armed, "switching from the raid listing to a dungeon one arms Auto-fill")
  ok(e.Verify:Build():find("listing counts as a dungeon: dungeon match", 1, true), "the checks say how the listing was told apart")
  -- Back to the raid listing: Auto-fill disarms and the panel goes.
  LISTING, LISTING_INFO = RAID, { categoryID = 3 }
  UI:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  T:Rescan(); RunTimers(); UI:RefreshFinderPanel()
  ok(not FG.armed and not UI.fp:IsShown(), "changed to a raid listing: Auto-fill off, panel hidden")
  -- The tooltip asks the game itself: right after a listing change, before the tracker's next
  -- update, the old dungeon listing's applicants are still in the tracker.
  LISTING, LISTING_INFO = "Voidscar Arena (Mythic Keystone)", nil
  T:Rescan(); RunTimers()
  local function TipLines()
    local lines, add = {}, GameTooltip.AddLine
    GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
    UI:AddApplicantTooltip({ applicantID = 1 })
    GameTooltip.AddLine = add
    return lines
  end
  ok(#TipLines() > 0, "dungeon listing: the tooltip gets Ensemble's lines")
  LISTING, LISTING_INFO = RAID, { categoryID = 3 }
  ok(#T.applicants == 2 and #TipLines() == 0, "listing just changed to a raid, tracker not yet updated: no tooltip lines")
  PVEFrame:Hide(); RunTimers()

  EnsembleDB = nil
  ROSTER, LISTING, APPLICANTS, INSPECT_CACHE, LISTING_INFO = savedRoster, savedListing, savedApps, savedCache, savedInfo
end

-- 90. 1.7.2 severity audit follow-up (December 2, 2026): Chaos Bolt and Nanea's Lightning Bolt
-- have their own high rows, Altar of Fangs asks for a group defensive, Dark Revelation's minions
-- are on the purge row, and Shell Guard / Potad-Toss no longer say to CC them.
do
  EnsembleDB = nil
  local e = boot()
  local DD = e.Dungeons
  ok(#DD:Validate() == 0, "1.7.2 data validates")
  local function req(key, id) for _, r in ipairs(DD.list[key].requirements) do if r.id == id then return r end end end
  local cb, mrs = req("MurderRow", "MR_CHAOS_BOLT"), req("MurderRow", "MR_SPARE")
  ok(cb and cb.need == "interrupt" and cb.severity == "high" and cb.minProviders == 2
    and cb.source:find("Chaos Bolt", 1, true), "Chaos Bolt: its own high interrupt row")
  ok(mrs and not mrs.source:find("Chaos Bolt", 1, true) and mrs.severity == "medium", "Murder Row's spare kicks no longer list Chaos Bolt")
  local nb, dns = req("DenOfNalorakk", "DN_NANEA_BOLT"), req("DenOfNalorakk", "DN_SPARE")
  ok(nb and nb.need == "interrupt" and nb.severity == "high" and nb.source:find("Nanea", 1, true), "Nanea's Lightning Bolt: its own high row")
  ok(dns and not dns.source:find("Nanea", 1, true) and not dns.note:find("Nanea", 1, true), "Den's spare kicks no longer name Nanea")
  ok(DD.AREAS.DenOfNalorakk.DN_NANEA_BOLT[1] == 3, "Nanea's row sits in its guide section")
  -- Chaos Bolt is only Lithiel's: on her card, in full at the boss (not the trash before her),
  -- and one of Fill group's default musts (December 22, 2026 review).
  local atBoss, atTrash
  for _, st in ipairs(e.Walkthrough:Build("MurderRow").steps) do
    for _, q in ipairs(st.reqs) do
      if q.id == "MR_CHAOS_BOLT" then
        if st.kind == "boss" and st.boss == 4 and not st.also[q.id] then atBoss = true else atTrash = true end
      end
    end
  end
  ok(atBoss and not atTrash, "Chaos Bolt shows in full at Lithiel and nowhere else")
  local must
  for _, x in ipairs(e.FillGroup:Musts("MurderRow").rows) do if x.req.id == "MR_CHAOS_BOLT" then must = x end end
  ok(must and must.boss and must.on, "Chaos Bolt is a default Fill group must")
  local gd = req("AltarOfFangs", "AOF_GROUP_DAMAGE")
  ok(gd and gd.need == "group_defensive" and gd.source:find("Blood Sacrifice", 1, true) and gd.source:find("Rattle", 1, true),
    "Altar of Fangs: Blood Sacrifice and Rattle ask for a group defensive")
  ok(req("KingsRest", "KR_BOUND_SHADOW").source:find("Dark Revelation", 1, true), "Dark Revelation's minions are on the purge row")
  for _, x in ipairs({ { "VoidscarArena", "VA_SHELL_GUARD" }, { "TheBlindingVale", "BV_POTAD_TOSS" } }) do
    local r = req(x[1], x[2])
    ok(r and r.severity == "low" and not r.note:find("CC", 1, true), x[2] .. ": low, and no longer says to CC it")
  end
  EnsembleDB = nil
end

-- 91. 1.7.2 security and performance review (December 13, 2026): pasted comp names are
-- cleaned, the single Invite button counts invites still out, a reset lets go of the tracker,
-- the season check redraws only on a change, the listing stripes trust a fresh result, the
-- key's objectives are read once per update, and the friends events wait for the picker.
do
  EnsembleDB = nil
  local e = boot()
  local Share, UI = e.Share, e.UI
  -- S1: a pasted string's name can't carry escape codes, line breaks or any length.
  local function Signed(body)
    local sum = 0
    for i = 1, #body do sum = (sum * 31 + body:byte(i)) % 999983 end
    return body .. ":" .. sum
  end
  local evil = Signed("ENS1:|TInterface\\Icons\\Spell_Nature_Bloodlust:2000:2000|t|cffff0000Big|r" .. string.rep("x", 80) .. ":NONE:73,264,62,0,259")
  local d = Share.Decode(evil)
  ok(d and not d.name:find("|", 1, true) and #d.name <= Share.NAME_MAX, "S1: a pasted name loses its escape codes and is capped: " .. tostring(d and d.name))
  ok(d and d.slots[2] == 264, "S1: the rest of the string still imports")
  local okImp, msg = UI:ImportString(evil)
  ok(okImp and not msg:find("|", 1, true) and not e.db.savedComps[#e.db.savedComps].name:find("|", 1, true), "S1: nothing with an escape code is saved or printed")
  local accents = Share.CleanName(string.rep("é", 45))
  ok(#accents == 80 and accents == string.rep("é", 40), "S1: the cap counts letters and never cuts one in half")
  ok(Share.CleanName("Tues\nnight|r") == "Tues night r", "S1: line breaks and pipes become spaces")
  -- A comp imported by an older version is cleaned when the data loads.
  EnsembleDB.savedComps[#EnsembleDB.savedComps + 1] = { name = "|T1:2000:2000|tOld", slots = { 0, 0, 0, 0, 0 } }
  local e2 = boot()
  local last = e2.db.savedComps[#e2.db.savedComps]
  ok(last.name == "T1 2000 2000 tOld", "S1: an older saved name with escape codes is cleaned on load: " .. tostring(last.name))
  e = e2; Share, UI = e.Share, e.UI

  -- B1: invites still out take their spots.
  local ev2 = { applicantID = 7, members = { { status = "applied" }, { status = "applied" } } }
  local ctx = { open = { TANK = 0, HEALER = 0, DAMAGER = 3 } }
  local oldInv, oldNum = C_LFGList.InviteApplicant, C_LFGList.GetNumInvitedApplicantMembers
  C_LFGList.InviteApplicant = function() end
  C_LFGList.GetNumInvitedApplicantMembers = function() return 0 end
  ok(UI:CanInvite(ev2, ctx), "B1: two players, three spots, nothing out: can invite")
  C_LFGList.GetNumInvitedApplicantMembers = function() return 2 end
  local can, why = UI:CanInvite(ev2, ctx)
  ok(not can and why:find("Only 1 open spot", 1, true), "B1: two invites out leave one spot: " .. tostring(why))
  C_LFGList.GetNumInvitedApplicantMembers = function() return 3 end
  can, why = UI:CanInvite({ applicantID = 8, members = { { status = "applied" } } }, ctx)
  ok(not can and why == "Every open slot has an invite waiting for an answer.", "B1: three invites out: no spot left, and it says why: " .. tostring(why))
  -- Without the game's count: the tracker's applicants marked invited.
  C_LFGList.GetNumInvitedApplicantMembers = nil
  local oldApps = e.Tracker.applicants
  e.Tracker.applicants = { { applicantID = 1, memberIndex = 1, status = "invited" },
    { applicantID = 1, memberIndex = 2, status = "invited" }, { applicantID = 7, memberIndex = 1, status = "applied" } }
  ok(UI:PendingInviteCount() == 2 and not UI:CanInvite(ev2, ctx), "B1: without the game's count, invited applicants count")
  e.Tracker.applicants = oldApps
  C_LFGList.InviteApplicant, C_LFGList.GetNumInvitedApplicantMembers = oldInv, oldNum

  -- B2: /ens reset during a key lets go of the roster tracker History held.
  e.Tracker:Acquire("history")
  e.db.activeRun = { key = "KingsRest", started = 1 }
  e:ResetDB()
  ok(not e.Tracker:IsHeldBy("history") and e.db.activeRun == nil, "B2: a reset mid-key releases the tracker")

  -- B3: the season check redraws only when the mismatch is new or changes.
  local changes = 0
  e:On("DUNGEON_CHANGED", function() changes = changes + 1 end)
  local saved = DUNGEON_MAPS[399]
  DUNGEON_MAPS[399] = nil
  e:CheckSeason()
  ok(changes == 1, "B3: a new mismatch redraws once")
  e:CheckSeason(); e:CheckSeason()
  ok(changes == 1, "B3: the same mismatch on later loading screens doesn't redraw")
  DUNGEON_MAPS[399] = saved
  e:CheckSeason()
  ok(changes == 2 and e.state.seasonMismatch == nil, "B3: the mismatch ending redraws once (the banner goes)")
  e:CheckSeason()
  ok(changes == 2, "B3: no mismatch, nothing to redraw")

  -- P1: a listing checked a moment ago isn't re-read on every scroll; an update marks it.
  local LF = e.ListingFit
  local savedPlayer = ROSTER.player
  ROSTER.player = { guid = "P", name = "Me", class = "ROGUE", spec = 259, role = "DAMAGER" }
  local oldInfoTable, oldInfo, oldPI = C_LFGList.GetActivityInfoTable, C_LFGList.GetSearchResultInfo, C_LFGList.GetSearchResultPlayerInfo
  C_LFGList.GetActivityInfoTable = function(id) if id == 9001 then return { mapID = 2813, fullName = "Murder Row" } end return oldInfoTable(id) end
  local MEMBERS = { { classFilename = "DEATHKNIGHT", specID = 250, assignedRole = "TANK" } }
  local reads = 0
  C_LFGList.GetSearchResultInfo = function(id) if id == 51 then reads = reads + 1; return { activityIDs = { 9001 }, numMembers = #MEMBERS } end end
  C_LFGList.GetSearchResultPlayerInfo = function(id, i) return id == 51 and MEMBERS[i] or nil end
  LF:ClearCache()
  local r = LF:ForResult(51)
  ok(r and LF:Cached(51) == r, "P1: evaluated and cached")
  reads = 0
  for _ = 1, 10 do LF:Cached(51) end
  ok(reads == 0, "P1: ten redraws of a fresh result read nothing")
  MEMBERS[2] = { classFilename = "PRIEST", specID = 256, assignedRole = "HEALER" }
  local lff
  for _, fr in ipairs(ALLFRAMES) do if fr._events.LFG_LIST_SEARCH_RESULT_UPDATED then lff = fr end end
  ok(lff ~= nil, "P1: listing fit listens for a result's updates")
  lff._scripts.OnEvent(lff, "LFG_LIST_SEARCH_RESULT_UPDATED", 51)
  ok(LF:Cached(51) == nil and reads > 0, "P1: an updated listing is checked again (a new member: no stale answer)")
  local r2 = LF:ForResult(51)
  ok(r2 and r2 ~= r and LF:Cached(51) == r2, "P1: re-evaluated with the new member")
  local oldNOW = NOW
  NOW = NOW + LF.FRESH_SECONDS + 1
  reads = 0
  ok(LF:Cached(51) == r2 and reads > 0, "P1: after a few seconds the stripe checks the listing again")
  NOW = oldNOW
  lff._scripts.OnEvent(lff, "LFG_LIST_SEARCH_RESULT_UPDATED", nil)
  reads = 0; LF:Cached(51)
  ok(reads > 0, "P1: an update without a readable ID checks every listing again")
  C_LFGList.GetActivityInfoTable, C_LFGList.GetSearchResultInfo, C_LFGList.GetSearchResultPlayerInfo = oldInfoTable, oldInfo, oldPI
  ROSTER.player = savedPlayer
  LF:ClearCache()

  -- P2: one read of the key's objectives per update, shared by History and the boss window.
  local H, BC = e.History, e.BossCards
  local hf
  for _, fr in ipairs(ALLFRAMES) do if fr._events.CHALLENGE_MODE_COMPLETED and fr._events.SCENARIO_CRITERIA_UPDATE then hf = fr end end
  local realCrit = H.BossCriteria
  local critReads = 0
  H.BossCriteria = function() critReads = critReads + 1; return { { enc = 2124, completed = false, name = "x" } }, 1 end
  e.db.activeRun = { key = "TempleOfSethraliss", started = 1 }
  local oldState = BC.state
  BC.state = { dk = "TempleOfSethraliss", killed = {}, index = 1 }
  hf._scripts.OnEvent(hf, "SCENARIO_CRITERIA_UPDATE")
  ok(critReads == 1, "P2: the objectives are read once for both: " .. critReads)
  e.db.activeRun = nil; BC.state = { killed = {} }
  hf._scripts.OnEvent(hf, "SCENARIO_CRITERIA_UPDATE")
  ok(critReads == 1, "P2: no key and no boss window: nothing read")
  H.BossCriteria = realCrit; BC.state = oldState

  -- P3: the friends and guild events are registered only while the picker is open.
  local Fr = e.Friends
  ok(not Fr.frame._events.GUILD_ROSTER_UPDATE, "P3: guild events not registered at login")
  UI:OpenFriendsPicker({ mode = "reserve" })
  ok(Fr.frame._events.GUILD_ROSTER_UPDATE and Fr.frame._events.BN_FRIEND_INFO_CHANGED, "P3: registered while the picker is open")
  UI.friendsPicker:Hide()
  ok(not Fr.frame._events.GUILD_ROSTER_UPDATE and not Fr.frame._events.FRIENDLIST_UPDATE, "P3: unregistered when it closes")
  EnsembleDB = nil
end

-- 92. December 22, 2026 review: a finished key reads its deaths through the secret-value guard,
-- and the open slot's reason line names a new raid buff only when the class closes no gap.
do
  EnsembleDB = nil
  local e = boot()
  local H, UI = e.History, e.UI
  local oldSecret, oldDeaths = issecretvalue, DEATHS
  DEATHS = 7
  issecretvalue = function(v) return v == 7 end
  e.db.activeRun = { key = "KingsRest", mapID = 249, level = 10, started = 1, deaths = 3 }
  H:Finish("timed", nil)
  issecretvalue = oldSecret
  local run
  for _, x in ipairs(e.db.history) do if x.key == "KingsRest" then run = x end end
  ok(run and run.deaths == 3, "a hidden death count keeps the last one read: " .. tostring(run and run.deaths))
  e.db.activeRun = { key = "KingsRest", mapID = 249, level = 10, started = 1, deaths = 3 }
  H:Finish("timed", nil)
  DEATHS = oldDeaths
  local seven = false
  for _, x in ipairs(e.db.history) do if x.deaths == 7 then seven = true end end
  ok(seven, "a readable death count is saved")

  local lines, L = {}, {}
  function L:Header() end
  function L:Add(text) lines[#lines + 1] = text end
  local oldSuggest = e.Analysis.SuggestClasses
  local buff = e.Links:Buff("arcane_intellect") .. ": new, boosts 3 members"
  e.Analysis.SuggestClasses = function()
    return { { role = "DAMAGER", open = 1, slot = 5, classes = {
      { classFile = "MAGE", best = 63, specs = { 63 }, reasons = { "adds purge", buff } },
      { classFile = "MAGE", best = 62, specs = { 62 }, reasons = { buff } } } } }
  end
  UI:RenderBestForSlot(L, {}, e.SLOT_ROLES, nil, e.db.settings, false)
  e.Analysis.SuggestClasses = oldSuggest
  local text = table.concat(lines, "\n")
  local _, named = text:gsub(": new, boosts 3 members", "")
  ok(text:find("Adds purge (+1 on hover)", 1, true) and named == 1,
    "best for the open slot: a new raid buff is the reason line only when no gap is closed")
  EnsembleDB = nil
end

-- 93. History: early wipes and resumed keys
-- 93a. A key that ended before its first kill (wipes, no splits) draws, and so does a saved run
-- without any one of its optional fields (1.7.2; the missing splits stopped the whole list).
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  INSPECT_CACHE = {}
  local e = boot()
  local UI = e.UI
  local hf
  for _, fr in ipairs(ALLFRAMES) do if fr._events.CHALLENGE_MODE_COMPLETED and fr._events.SCENARIO_CRITERIA_UPDATE then hf = fr end end
  local function fire(ev, ...) hf._scripts.OnEvent(hf, ev, ...); RunTimers() end
  local function text()
    local L, t = UI.hp.runs, {}
    for i = 1, (L.used or 0) do t[#t + 1] = L.pool[i]:GetText() or "" end
    return table.concat(t, "\n")
  end
  local function older() return { key = "KingsRest", mapID = 249, level = 11, result = "timed", started = 1, time = 1500, gaps = {} } end
  e.db.history = { older() }
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES, DEATHS = 250, 12, {}, 5
  fire("CHALLENGE_MODE_START")
  fire("ENCOUNTER_END", 2124, "Adderis and Aspix", 8, 5, 0, { { creatureID = 1, creatureName = "A", remainingHealthPercent = 34 } })
  ACTIVE_CHALLENGE = nil
  fire("INSTANCE_ABANDON_VOTE_FINISHED", true)
  local run = e.db.history[1]
  ok(run.result == "abandoned" and run.wipes and #run.wipes == 1 and not run.splits, "93a: an early wipe, then the key ends: wipes and no splits")
  local okDraw, err = pcall(function() UI:Show("history"); RunTimers(); UI:RefreshHistory() end)
  ok(okDraw, "93a: History draws a run with wipes and no kills: " .. tostring(err))
  ok(text():find("Bosses:", 1, true) and text():find("wiped 1x, best 34%", 1, true), "93a: the wipe is on the Bosses line")
  ok(text():find("Kings' Rest", 1, true), "93a: the runs below it are still listed")

  -- The same from a saved file, and with each optional field missing in turn.
  local function full(result)
    return { key = "TempleOfSethraliss", mapID = 250, level = 12, affixes = { 10 }, started = 1000, ended = 3000, result = result,
      comp = { { specID = 73, classFile = "WARRIOR", role = "TANK", name = "Me", full = "Me-Realm", me = true } },
      splits = { { enc = 2124, boss = 1, t = 300, deaths = 1, n = 1 }, { enc = 2125, boss = 2, t = 700, deaths = 2, n = 2, approx = true } }, seq = 2,
      wipes = { { enc = 2126, n = 2, boss = 3, best = 12 } }, deaths = 4, time = 2000, timeLimit = 1800, upgrade = 0,
      gaps = { { title = "Curse dispel", status = "missing", severity = "high" } } }
  end
  local bad = {}
  for _, field in ipairs({ "none", "key", "mapID", "level", "affixes", "started", "ended", "comp", "splits", "seq", "wipes", "deaths", "time", "timeLimit", "upgrade", "gaps" }) do
    for _, result in ipairs({ "timed", "overtime", "abandoned" }) do
      local a, b = full(result), full("timed")
      a[field], b.time = nil, 1700
      local keep = EnsembleDB
      EnsembleDB = { history = { a, b, older() }, tourSeen = true }
      local n = boot()
      EnsembleDB = keep
      local good, why = pcall(function()
        n.UI:Show("history"); RunTimers(); n.UI:RefreshHistory()
        n.History:PastIndex(); n.History:PastStats(); n.History:Insights(n.db.history); n.Verify:Build()
      end)
      local L, last = n.UI.hp and n.UI.hp.runs or {}, false
      for i = 1, (L.used or 0) do if (L.pool[i]:GetText() or ""):find("Kings' Rest", 1, true) then last = true end end
      if not (good and last) then bad[#bad + 1] = field .. "/" .. result .. ": " .. tostring(why) end
      n.UI:Hide()
    end
  end
  ok(#bad == 0, "93a: every saved run draws with any one field missing: " .. table.concat(bad, " | "))
  UI:Hide()
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, DEATHS, EnsembleDB = nil, nil, 0, nil
end

-- 93b. Stepping out of a key and coming back (1.7.2). A small model of the game: a clock with real
-- timer delays, a key with its own timer, deaths and objectives, and switches for everything the
-- game's documentation leaves open (does the active key stay set while you're outside, does the
-- reset event fire when you leave, does the start event fire again when you're back).
do
  local real = { time = time, after = C_Timer.After, newTimer = C_Timer.NewTimer, secret = issecretvalue }
  local realElapsed, realCS, realSI = rawget(_G, "GetWorldElapsedTime"), rawget(_G, "C_Scenario"), rawget(_G, "C_ScenarioInfo")
  local TEMPLE, KINGS = { map = 250, inst = 1877, name = "Temple of Sethraliss" }, { map = 249, inst = 1762, name = "Kings' Rest" }
  local ENC = { [250] = { { 2124, "Adderis and Aspix" }, { 2125, "Merektha" }, { 2126, "Galvazzt" }, { 2127, "Avatar of Sethraliss" } },
    [249] = { { 2139, "The Golden Serpent" }, { 2142, "Mchimba the Embalmer" }, { 2140, "The Council of Tribes" }, { 2143, "Dazar, The First King" } },
    [9990] = { { 1, "A" }, { 2, "B" }, { 3, "C" }, { 4, "D" } } }
  local LIMIT = 1800   -- the stub's time limit
  local W

  local function sync()   -- what the client shows for the world's state
    local k, inside = W.key, W.inside
    local shows = k and (inside == "key" or W.keepsMap)
    ACTIVE_CHALLENGE = shows and not W.late and k.d.map or nil   -- (late: not told yet)
    ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES = shows and k.level or 0, {}
    DEATHS = k and inside == "key" and k.deaths or 0
    if inside == "key" then INSTANCE = { k.d.name, "party", W.difficulty or 8, k.d.inst }
    elseif type(inside) == "table" then INSTANCE = { inside.name, "party", 23, inside.inst }
    else INSTANCE = { "Dornogal", "none" } end
  end
  local function fire(ev, ...)
    sync()
    for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev, ...) end end
  end
  local function advance(sec)
    local to = W.now + sec
    while true do
      local pick
      for i, t in ipairs(W.queue) do if t.at <= to and (not pick or t.at < W.queue[pick].at) then pick = i end end
      if not pick then break end
      local t = table.remove(W.queue, pick)
      W.now = math.max(W.now, t.at); sync()
      if not t.canceled then t.fn() end
    end
    W.now = to; sync(); RunTimers()
  end
  -- A group of n; who: another character of yours ("P2").
  local function group(n, who)
    ROSTER = { player = { guid = who or "P", name = who and "Alt" or "Me", class = who and "SHAMAN" or "WARRIOR", spec = who and 264 or 73, role = who and "HEALER" or "TANK" } }
    local C = { { "PRIEST", "HEALER" }, { "MAGE", "DAMAGER" }, { "ROGUE", "DAMAGER" }, { "DRUID", "DAMAGER" } }
    for i = 1, (n or 5) - 1 do ROSTER["party" .. i] = { guid = "G" .. i, name = (who and "Other" or "Mate") .. i, class = C[i][1], role = C[i][2] } end
  end
  local function world(opts)
    W = { now = 1000000, queue = {}, inside = false }
    for k, v in pairs(opts or {}) do W[k] = v end
    TIMERS = {}
    group(); INSPECT_CACHE, COMPLETION = { G1 = 257, G2 = 63, G3 = 259, G4 = 102 }, nil
    time = function() return W.now end
    C_Timer.NewTimer = function(d, fn)
      local t = { at = W.now + (d or 0), fn = fn, Cancel = function(self) self.canceled = true end }
      W.queue[#W.queue + 1] = t
      return t
    end
    C_Timer.After = function(d, fn) C_Timer.NewTimer(d, fn) end
    GetWorldElapsedTime = function()
      local k = W.key
      if W.noTimer or not k or W.inside ~= "key" or W.now < k.start + 10 then return 1, 0, true end
      return 1, W.now - k.start - 10 + k.deaths * 5, true
    end
    C_Scenario = { GetStepInfo = function() return "", "", W.key and W.inside == "key" and 4 or 0 end }
    C_ScenarioInfo = { GetCriteriaInfo = function(i)
      if W.delve then return { criteriaType = 165, assetID = 9000 + i, description = "Delve boss", completed = true } end
      if not (W.key and W.inside == "key") then return nil end
      local e = ENC[W.key.d.map][i]
      return e and { criteriaType = 165, assetID = e[1], description = e[2], completed = (W.key.down[i] and true) or false } or nil
    end }
    EnsembleDB = nil
    W.ns = boot()
    advance(5)
    return W.ns
  end
  local function start(d, level)
    W.inside = "key"
    W.key = { d = d, level = level, start = W.now, deaths = 0, down = {} }
    fire("CHALLENGE_MODE_START", d.map)
  end
  local function kill(i) W.key.down[i] = true; fire("SCENARIO_CRITERIA_UPDATE") end
  local function wipe_(i) fire("ENCOUNTER_END", ENC[W.key.d.map][i][1], ENC[W.key.d.map][i][2], 8, 5, 0, { { remainingHealthPercent = 40 } }) end
  local function die(n) W.key.deaths = W.key.deaths + n; fire("CHALLENGE_MODE_DEATH_COUNT_UPDATED") end
  local function leave(place)   -- a loading screen out of the instance
    W.inside = place or false
    if W.resetOnLeave and W.key then fire("CHALLENGE_MODE_RESET", W.key.d.map) end
    fire("PLAYER_ENTERING_WORLD", false, false); fire("ZONE_CHANGED_NEW_AREA")
  end
  local function back()
    W.inside = "key"
    fire("PLAYER_ENTERING_WORLD", false, false)
    if W.startAgain then fire("CHALLENGE_MODE_START", W.key.d.map) end
    advance(30)
  end
  local function relog(place, wait)   -- a /reload or a login (saved data written and read back)
    W.inside = place; W.queue = {}
    EnsembleDB = W.ns.Util.DeepCopy(EnsembleDB)
    sync(); W.ns = boot()
    fire("PLAYER_ENTERING_WORLD", false, true)
    if W.startAgain and place == "key" then fire("CHALLENGE_MODE_START", W.key.d.map) end
    advance(wait or 30)
    return W.ns
  end
  local function complete(timed)
    local k = W.key
    for i = 1, 4 do if not k.down[i] then kill(i) end end
    COMPLETION = { mapChallengeModeID = k.d.map, level = k.level, time = (W.now - k.start - 10 + k.deaths * 5) * 1000, onTime = timed, keystoneUpgradeLevels = timed and 1 or 0 }
    fire("CHALLENGE_MODE_COMPLETED")
    advance(5)
  end
  -- One line per saved run, newest first: "Temple +12 timed s4 w1 d3" (splits, wipes, deaths).
  local function runs()
    local t = {}
    for _, r in ipairs(W.ns.db.history or {}) do
      local w = 0
      for _, x in ipairs(r.wipes or {}) do w = w + x.n end
      t[#t + 1] = string.format("%s +%s %s s%d w%d d%d", tostring(r.key):match("^%u%l+") or "?", tostring(r.level), tostring(r.result), #(r.splits or {}), w, r.deaths or 0)
    end
    return table.concat(t, " | ")
  end
  local function open()
    return (W.ns.db.activeRun and "in" or W.ns.History:Away() and "away" or "none") .. (W.ns.Tracker:IsHeldBy("history") and "+tracker" or "")
  end
  -- The run you're in and the newest saved one; an empty one when there's none, so a check fails
  -- instead of the whole block.
  local function live() return W.ns.db.activeRun or { comp = {}, splits = {} } end
  local function newest() return W.ns.db.history[1] or { comp = {} } end
  local function group_of(r) local t = {} for _, m in ipairs(r.comp) do t[#t + 1] = m.name end return table.concat(t, ",") end
  local where
  local function is(got, want, msg) ok(got == want, "93b [" .. where .. "] " .. msg .. ": got \"" .. tostring(got) .. "\", want \"" .. want .. "\"") end

  -- Every combination of what the game may do while you're outside and when you're back.
  local worlds = {}
  for _, keepsMap in ipairs({ false, true }) do for _, startAgain in ipairs({ false, true }) do for _, resetOnLeave in ipairs({ false, true }) do
    worlds[#worlds + 1] = { keepsMap = keepsMap, startAgain = startAgain, resetOnLeave = resetOnLeave }
  end end end
  for _, opts in ipairs(worlds) do
    where = (opts.keepsMap and "key stays set outside" or "no key outside") .. (opts.startAgain and ", start fires again" or "")
      .. (opts.resetOnLeave and ", reset fires on leaving" or "")

    -- Out and back twice (a release, then a hearth) and a timed finish: one record with everything.
    local n = world(opts)
    start(TEMPLE, 12); advance(300); wipe_(1); die(2); kill(1); advance(60)
    leave(); advance(10)
    is(open() .. runs(), "away", "outside: the run waits, nothing is saved as abandoned")
    advance(60); W.key.deaths = 3; W.key.down[2] = true   -- the group goes on without you
    back()
    is(open() .. runs(), "in+tracker", "back: the same run is live again")
    local r = live()
    ok(#r.splits == 2 and r.left == nil and r.restart == nil and r.splits[1].t == 300 and not r.splits[1].approx and r.splits[2].approx and r.deaths == 3 and r.started == 1000005,
      "93b [" .. where .. "] back: its first split, the boss that died meanwhile (approximate), the deaths and the start")
    advance(200); kill(3); leave(); advance(5); back(); die(1); advance(100); complete(true)
    is(runs(), "Temple +12 timed s4 w1 d4", "a timed finish after coming back is recorded once")
    is(open(), "none", "and nothing stays open")
    r = newest()
    ok(r.left == nil and r.restart == nil and r.who == nil and r.ended == W.now - 5 and r.time == W.now - 5 - 1000005 - 10 + 20, "93b [" .. where .. "] the saved run has the game's time and no leftover fields")
    fire("CHALLENGE_MODE_COMPLETED"); advance(5); leave(); advance(4000); fire("CHALLENGE_MODE_RESET"); advance(5)
    is(runs(), "Temple +12 timed s4 w1 d4", "a second completion, leaving and the reset afterward add nothing")

    -- RP-1: back in, and the game takes a moment to say which key is running.
    n = world(opts); start(TEMPLE, 12); advance(300); wipe_(1); die(1); kill(1); leave(); advance(20)
    W.late, W.inside = true, "key"
    fire("PLAYER_ENTERING_WORLD", false, false)
    if W.startAgain then fire("CHALLENGE_MODE_START", W.key.d.map) end
    advance(2); W.late = false; advance(30); complete(true)
    is(runs(), "Temple +12 timed s4 w1 d1", "the active key shows late: still one run, with its wipe")

    -- The time limit passes while you're outside; you come back to a depleted key and finish it.
    n = world(opts); start(TEMPLE, 12); advance(400); kill(1); leave(); advance(LIMIT)
    is(open() .. runs(), "away", "over time while you're outside: still waiting")
    back(); advance(60); complete(false)
    is(runs(), "Temple +12 overtime s4 w0 d0", "a depleted key you return to is recorded once, over time")

    -- /reload in the first seconds, a /reload and a login later on.
    n = world(opts); start(TEMPLE, 12); advance(2); relog("key", 60); advance(400); wipe_(1); kill(1); relog("key"); advance(50); relog("key"); advance(100)
    is(open() .. runs(), "in+tracker", "a /reload at the start and later, and a login inside the key: the run goes on")
    ok(live().started == 1000005, "93b [" .. where .. "] with its own start")
    complete(true)
    is(runs(), "Temple +12 timed s4 w1 d0", "and is recorded once")
    -- A disconnect that puts you outside, still in the group; then back in.
    n = world(opts); start(TEMPLE, 12); advance(400); kill(1); advance(30); relog(false)
    is(open() .. runs(), "away", "logged in outside, still in the group: not finished yet")
    relog(false)
    is(open() .. runs(), "away", "a /reload outside keeps it waiting")
    back(); complete(true)
    is(runs(), "Temple +12 timed s4 w0 d0", "logged in outside and ran back: the same run, timed")

    -- Really abandoned: each way out, once each, with its own splits and deaths.
    local function abandon(what, fn)
      n = world(opts); start(TEMPLE, 12); advance(300); die(3); kill(1); advance(20); leave(); advance(10)
      fn()
      is(runs(), "Temple +12 abandoned s1 w0 d3", what .. ": abandoned, once")
      is(open(), "none", what .. ": closed")
      ok(#newest().comp == 5 and newest().gaps and newest().ended == 1000005 + 323, "93b [" .. where .. "] " .. what .. ": with its group and gaps, ended when you left")
      advance(9000); fire("PLAYER_ENTERING_WORLD", false, false); advance(30)
      is(runs(), "Temple +12 abandoned s1 w0 d3", what .. ": no duplicate later")
    end
    abandon("you leave the group", function() group(1); fire("GROUP_LEFT"); advance(5) end)
    abandon("the group votes to abandon", function() fire("INSTANCE_ABANDON_VOTE_FINISHED", true); advance(1) end)
    abandon("an hour outside", function() advance(3600) end)
    abandon("an hour outside with a /reload on the way", function() advance(3000); relog(false); is(open(), "away", "50 minutes"); advance(600) end)
    abandon("next login, no longer in a group", function() group(1); W.key = nil; relog(false) end)
    abandon("its dungeon was reset", function() W.key = nil; leave(TEMPLE); advance(30) end)
    abandon("another key", function() W.key = nil; leave(KINGS); advance(30); is(open(), "away", "another dungeon isn't another key"); start(KINGS, 10)
      is(open(), "in+tracker", "the new key is on record"); W.ns.db.activeRun = nil; W.ns.Tracker:Release("history") end)
    -- Voted while you're in it: the final state is read, but a key that's over may count no deaths.
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1); W.key.deaths = 2; fire("INSTANCE_ABANDON_VOTE_FINISHED", true); leave(); advance(30)
    is(runs() .. open(), "Temple +12 abandoned s1 w0 d2none", "a vote inside the key")
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1); die(3); W.key.deaths = 0; fire("INSTANCE_ABANDON_VOTE_FINISHED", true)
    is(runs() .. open(), "Temple +12 abandoned s1 w0 d3none", "deaths read before the key was over are kept")
    -- The group falls apart while you're inside.
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1); group(1); fire("GROUP_LEFT"); advance(5)
    is(open() .. runs(), "in+tracker", "out of the group but still in the key: not over yet")
    leave(); advance(5)
    is(runs() .. open(), "Temple +12 abandoned s1 w0 d0none", "then moved out of it: abandoned")

    -- Another dungeon on the way (not a key), and back.
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1)
    for _, place in ipairs({ KINGS, { name = "Some Old Dungeon", inst = 1 } }) do
      leave(place); advance(60)
      is(open() .. runs(), "away", "in another dungeon (" .. place.name .. "): the run waits")
      ok(n:CurrentInstanceDungeon() ~= "TempleOfSethraliss", "93b [" .. where .. "] " .. place.name .. " isn't the key's dungeon")
      back()
    end
    complete(true)
    is(runs(), "Temple +12 timed s4 w0 d0", "and goes on when you're back in its key")

    -- Two keys of the same dungeon and level in a row; the first one abandoned.
    n = world(opts); start(TEMPLE, 12); advance(300); die(3); wipe_(1); kill(1); leave(); advance(60)
    group(5); ROSTER.party1 = { guid = "N1", name = "Newbie", class = "SHAMAN", role = "HEALER" }
    leave(TEMPLE); W.key = nil; advance(2); start(TEMPLE, 12); advance(40)
    is(runs(), "Temple +12 abandoned s1 w1 d3", "same dungeon and level again: the first key is abandoned with its own numbers")
    is(group_of(newest()):gsub("Me,", ""):gsub(",Me", ""), "Mate1,Mate2,Mate3,Mate4", "the first key keeps its own group")
    r = live()
    ok(#r.splits == 0 and not r.wipes and (r.deaths or 0) == 0 and r.started == W.now - 40, "93b [" .. where .. "] the second key starts clean, from its own start")
    die(1); advance(500); kill(1); leave(); advance(30); back(); advance(60); complete(true)
    is(runs(), "Temple +12 timed s4 w0 d1 | Temple +12 abandoned s1 w1 d3", "two keys of the same dungeon in a row: two records")
    -- A third, right after a finished one, with a /reload in its first seconds.
    leave(); advance(100); W.key = nil; start(TEMPLE, 12); advance(4); relog("key"); advance(30); kill(1); advance(5); leave(); advance(5); back(); advance(1900); complete(false)
    is(runs(), "Temple +12 overtime s4 w0 d0 | Temple +12 timed s4 w0 d1 | Temple +12 abandoned s1 w1 d3", "and a third after a finished one")
    -- The same again, with a /reload before the second key's timer has told them apart.
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1); leave(); advance(60); W.key = nil; start(TEMPLE, 12); advance(5); relog("key"); advance(300); complete(true)
    is(runs(), "Temple +12 timed s4 w0 d0 | Temple +12 abandoned s1 w0 d0", "a /reload in the first seconds of the second key: still two records")
    -- A different level, and a different dungeon, with no loading screen noticed in between.
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1); W.key = nil; start(TEMPLE, 11); advance(1)
    is(runs(), "Temple +12 abandoned s1 w0 d0", "the same dungeon a level lower: another key at once")
    advance(300); W.key = nil; start(KINGS, 11); advance(1)
    is(runs(), "Temple +11 abandoned s0 w0 d0 | Temple +12 abandoned s1 w0 d0", "another dungeon at the same level: another key at once")
    advance(29); kill(1); advance(5); complete(true)
    is(runs(), "Kings +11 timed s4 w0 d0 | Temple +11 abandoned s0 w0 d0 | Temple +12 abandoned s1 w0 d0", "another dungeon: another key")
    -- The group started another key of the same dungeon and level while you were outside.
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1); leave(); advance(600); W.key = { d = TEMPLE, level = 12, start = W.now - 60, deaths = 0, down = {} }; W.inside = "key"
    fire("PLAYER_ENTERING_WORLD", false, false); advance(30)
    is(runs(), "Temple +12 abandoned s1 w0 d0", "a key that started after yours isn't yours, even without its start event")

    -- The group finishes it while you're outside.
    n = world(opts); start(TEMPLE, 12); advance(300); die(2); kill(1); leave(); advance(300)
    COMPLETION = { mapChallengeModeID = 249, level = 12, time = 600000, onTime = true, keystoneUpgradeLevels = 2 }
    fire("CHALLENGE_MODE_COMPLETED"); advance(5)
    is(open() .. runs(), "away", "someone's other key completing isn't yours")
    COMPLETION.mapChallengeModeID, COMPLETION.level = 250, 11
    fire("CHALLENGE_MODE_COMPLETED"); advance(5)
    is(open() .. runs(), "away", "nor one at another level")
    COMPLETION.level = 12
    fire("CHALLENGE_MODE_COMPLETED"); advance(5)
    is(runs() .. open(), "Temple +12 timed s1 w0 d2none", "finished without you, and the game says so: timed, with what was recorded")
    ok(newest().time == 600 and newest().ended == W.now - 5, "93b [" .. where .. "] with the game's time, ended now")

    -- Nothing from outside reaches the key you left.
    n = world(opts); start(TEMPLE, 12); advance(300); die(2); kill(1); leave(); advance(10)
    W.delve = true; fire("SCENARIO_CRITERIA_UPDATE"); fire("ENCOUNTER_END", 9001, "Delve boss", 8, 5, 0, {}); fire("ENCOUNTER_END", 9001, "Delve boss", 8, 5, 1)
    fire("CHALLENGE_MODE_DEATH_COUNT_UPDATED"); W.delve = nil
    ROSTER.party2 = { guid = "N2", name = "Stranger", class = "PALADIN", role = "DAMAGER" }; n.History:Snapshot()
    local a = n.History:Away()
    ok(a and #a.splits == 1 and not a.wipes and a.deaths == 2 and group_of(a):find("Mate2", 1, true) and not group_of(a):find("Stranger", 1, true),
      "93b [" .. where .. "] fights, deaths and roster changes outside don't touch the run")
    ROSTER.party2 = { guid = "G2", name = "Mate2", class = "MAGE", role = "DAMAGER" }

    -- What the rest of the addon sees while you're outside: no key, whatever the game answers. A
    -- group you build out there follows your own keystone and your listing.
    ok(n:CurrentInstanceDungeon() == nil and n.BossCards.state.dk == nil and n:ActiveKey() == nil and not n:InKey(),
      "93b [" .. where .. "] outside: not in a dungeon or a key, the boss window lets go")
    ok(n.ApplicantFit:GetKeyLevel("TempleOfSethraliss") == nil, "93b [" .. where .. "] outside: the key's level isn't used for a new group")
    OWNED_KEY, OWNED_LEVEL = 250, 10
    local lvl, src = n.ApplicantFit:GetKeyLevel("TempleOfSethraliss")
    ok(lvl == 10 and src == "your keystone", "93b [" .. where .. "] outside: your own keystone's level counts: " .. tostring(lvl) .. " " .. tostring(src))
    OWNED_KEY, OWNED_LEVEL = nil, nil
    n.Tracker:Acquire("test"); n.Tracker:Rescan()
    ok(n.state.autoDungeon == nil, "93b [" .. where .. "] outside: no dungeon picked for you")
    LISTING = "Kings' Rest (Mythic Keystone)"; n.Tracker:Rescan()
    ok(n.state.autoDungeon == "KingsRest" and n.state.autoSource == "listing", "93b [" .. where .. "] outside: a new listing picks the dungeon")
    LISTING = nil; n.Tracker:Rescan(); n.Tracker:Release("test")
    local text = n.Verify:Build()
    ok(text:find("you stepped out of Temple of Sethraliss +12 (not finished); out here the game " .. (opts.keepsMap and "still shows" or "doesn't show"), 1, true)
      and text:find("boss splits: not inside a key", 1, true), "93b [" .. where .. "] outside: the report says what the game answers")
    back()
    ok(n.BossCards.state.dk == "TempleOfSethraliss" and n.BossCards.state.killed[1] and not n.BossCards.state.killed[2]
      and n.BossCards.state.index == n.BossCards:Order("TempleOfSethraliss")[2], "93b [" .. where .. "] back: the boss window is where it was")
    local ak, al = n:ActiveKey()
    ok(ak == "TempleOfSethraliss" and al == 12 and n:InKey() and n.ApplicantFit:GetKeyLevel("TempleOfSethraliss") == 12, "93b [" .. where .. "] back: the key and its level too")
    ok(not n.Verify:Build():find("stepped out", 1, true), "93b [" .. where .. "] back: the report says you're in it")

    -- Another character: neither closes, resumes nor changes the first one's key, and has its own.
    n = world(opts); start(TEMPLE, 12); advance(300); die(1); kill(1); advance(20)
    group(5, "P2"); local first = W.key; W.key = nil
    n = relog(false)
    is(open() .. runs(), "none", "another character logs in mid-key: no key of its own, nothing saved")
    ok(n.db.awayRuns.P and group_of(n.db.awayRuns.P):find("Mate1", 1, true) and not group_of(n.db.awayRuns.P):find("Other1", 1, true),
      "93b [" .. where .. "] the first character's run waits with its own group")
    group(1, "P2"); fire("GROUP_LEFT"); advance(5); group(5, "P2")
    start(TEMPLE, 12); advance(100)
    is(open() .. runs(), "in+tracker", "its own key, same dungeon and level, is a new record")
    ok(#live().splits == 0 and group_of(live()):find("Alt", 1, true), "93b [" .. where .. "] with its own group and no kills")
    leave(); advance(5)
    ok(n.db.awayRuns.P and n.db.awayRuns.P2 and n.History:Away() == n.db.awayRuns.P2, "93b [" .. where .. "] both can be outside a key at once")
    back(); advance(60); fire("INSTANCE_ABANDON_VOTE_FINISHED", true); leave(); advance(5)
    is(runs(), "Temple +12 abandoned s0 w0 d0", "a vote in the second character's key only ends that one")
    local second = first; W.key = second; group(5)
    n = relog("key")
    is(open(), "in+tracker", "the first character logs back in inside its key: the same run goes on")
    ok(live().started == 1000005 and live().deaths == 1 and next(n.db.awayRuns or {}) == nil, "93b [" .. where .. "] with its own start and deaths")
    complete(true)
    is(runs(), "Temple +12 abandoned s0 w0 d0 | Temple +12 timed s4 w0 d1", "newest first, by when each key started")
    -- Another character that logs in inside a key like it. Its start wasn't recorded, so it only
    -- gets a record of its own where the game announces the start again.
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1); group(5, "P2"); n = relog("key", 5); kill(2); advance(60)
    is(open() .. runs(), opts.startAgain and "in+tracker" or "none", "another character inside the same dungeon and level doesn't take the run over")
    ok(n.db.awayRuns and n.db.awayRuns.P and #n.db.awayRuns.P.splits == 1, "93b [" .. where .. "] the first one's run still waits, unchanged")
    -- The first character never comes back: its run is saved an hour later, whoever is playing.
    n = world(opts); start(TEMPLE, 12); advance(300); kill(1); group(5, "P2"); W.key = nil; relog(false); start(KINGS, 9); advance(1000); complete(true); leave(); advance(2700)
    is(runs(), "Kings +9 timed s4 w0 d0 | Temple +12 abandoned s1 w0 d0", "never came back: abandoned, below the key that started after it")
  end

  -- The game hides or doesn't give the key's timer: the dungeon and level decide.
  where = "no timer"
  local n = world({ noTimer = true }); start(TEMPLE, 12); advance(300); kill(1); leave(); advance(60); back(); complete(true)
  is(runs(), "Temple +12 timed s4 w0 d0", "without a timer the same dungeon and level pick the run up")
  n = world({ noTimer = true }); start(TEMPLE, 12); advance(300); kill(1); leave(); advance(60); W.key = nil; start(TEMPLE, 12); advance(60); complete(true)
  is(runs(), "Temple +12 timed s4 w0 d0 | Temple +12 abandoned s1 w0 d0", "without a timer a start is a new key")
  where = "hidden values"
  n = world(); start(TEMPLE, 12); advance(300); kill(1)
  issecretvalue = function(v) return v == 250 or v == 12 or v == "party" end
  leave(); advance(5); local okBack = pcall(back)
  issecretvalue = real.secret
  ok(okBack and (n.db.activeRun or n.History:Away()) and #n.db.history == 0, "93b [hidden values] a hidden map, level and instance type: no error, nothing closed")
  n = world(); start(TEMPLE, 12); advance(300); kill(1)
  issecretvalue = function(v) return v == "party" end
  relog("key"); issecretvalue = real.secret
  is(open() .. runs(), "in+tracker", "only the instance type hidden: the active key says you're in it")
  n = world(); start(TEMPLE, 12); advance(300); kill(1); leave(); advance(60); W.key = nil
  issecretvalue = function(v) return v == 249 end
  start(KINGS, 10); advance(60); issecretvalue = real.secret; complete(true)
  is(runs(), "Kings +10 timed s4 w0 d0 | Temple +12 abandoned s1 w0 d0", "a start whose dungeon is hidden is a new key, named when it's done")
  where = "difficulty not 8"
  n = world({ difficulty = 23 }); start(TEMPLE, 12); advance(300); kill(1); relog("key"); leave(); advance(10); back()
  is(open() .. runs(), "in+tracker", "in its dungeon with a key running: in it, whatever the difficulty says")
  -- A dungeon the addon's data doesn't have.
  where = "unknown dungeon"
  n = world({ keepsMap = true }); start({ map = 9990, inst = 7, name = "New Dungeon" }, 12); advance(300); kill(1); leave(); advance(10)
  is(open() .. runs(), "away", "stepped out: waits")
  back(); complete(true)
  is(runs(), "? +12 timed s4 w0 d0", "and goes on")
  where = "key not reported yet"
  n = world(); start(TEMPLE, 12); advance(300); kill(1); leave(); advance(10)
  local key = W.key; W.key = nil; W.inside = "key"; sync = (function(old) return function() if W.key then return old() end ACTIVE_CHALLENGE = nil; INSTANCE = { TEMPLE.name, "party", 8, TEMPLE.inst } end end)(sync)
  fire("PLAYER_ENTERING_WORLD", false, false); advance(9)
  is(open() .. runs(), "away", "back inside, the key not reported yet: nothing decided")
  W.key = key; advance(10)
  is(open() .. runs(), "in+tracker", "reported a few seconds late: the run goes on")
  W.key = nil; relog("key", 9)
  is(open() .. runs(), "in+tracker", "after a /reload the group is followed while the key loads")
  W.key = key; advance(10)
  is(open() .. runs(), "in+tracker", "and the run goes on")
  W.key = nil; relog("key", 300)
  is(open() .. runs(), "in+tracker", "never reported: a run in a keystone dungeon isn't closed")

  -- A solo key: no group to leave, so only the other reasons close it.
  where = "solo"
  n = world(); group(1); start(TEMPLE, 12); advance(300); kill(1); leave(); fire("GROUP_LEFT"); advance(60)
  is(open() .. runs(), "away", "a solo key waits too")
  back(); complete(true)
  is(runs(), "Temple +12 timed s4 w0 d0", "and is picked up again")
  n = world(); group(1); start(TEMPLE, 12); advance(300); kill(1); leave(); advance(3700)
  is(runs() .. open(), "Temple +12 abandoned s1 w0 d0none", "a solo key you don't go back to is abandoned after an hour")

  where = "other"
  n = world(); start(TEMPLE, 12); advance(60); fire("INSTANCE_ABANDON_VOTE_FINISHED", false); advance(5)
  is(open() .. runs(), "in+tracker", "a failed vote keeps the run")
  -- 1.7.1's saved data: a key in progress during the update (it didn't save whose key it was).
  if n.db.activeRun then n.db.activeRun.who = nil end
  kill(1); relog("key"); leave(); advance(5); back(); complete(true)
  is(runs(), "Temple +12 timed s4 w0 d0", "a key in progress during the update goes on")
  n = world(); start(TEMPLE, 12); advance(60); n.db.activeRun.who = nil; relog("key"); group(5, "P2"); relog(false)
  ok(W.ns.db.awayRuns and W.ns.db.awayRuns.P and not W.ns.db.awayRuns.P2, "93b: and stays with the character who had it when another one logs in")
  n = world(); start(TEMPLE, 12); advance(60); n.db.activeRun.who = nil; relog(false)
  is(open(), "away", "the same, logged in outside")
  ok(W.ns.db.awayRuns.P ~= nil, "93b: it belongs to the character who logs in")
  n = world(); n.db.settings.history = false; start(TEMPLE, 12); advance(60); leave(); advance(5); back()
  is(open() .. runs(), "none", "recording off: nothing starts")
  -- Damaged saved data is dropped, a good run is kept.
  local keep = EnsembleDB
  EnsembleDB = { awayRuns = "broken", tourSeen = true }
  ok(boot().History:Away() == nil, "93b: a damaged list of unfinished keys is dropped on load")
  EnsembleDB = { awayRuns = { P = "broken", P2 = { started = 1 }, P3 = { left = W.now, splits = 5 } }, tourSeen = true }
  n = boot()
  ok(n.db.awayRuns.P == nil and n.db.awayRuns.P2 == nil and n.db.awayRuns.P3 and n.db.awayRuns.P3.splits == nil, "93b: damaged unfinished keys are dropped or cleaned on load")
  EnsembleDB = keep

  -- History while you're outside: the key is listed as not finished, and isn't in the totals.
  n = world()
  n.db.history = { { key = "KingsRest", mapID = 249, level = 11, result = "timed", started = 1, time = 1500, gaps = {} } }
  start(TEMPLE, 12); advance(300); wipe_(2); die(2); kill(1); n.UI:Show("history"); advance(1)
  local function text(L) local t = {} for i = 1, (L.used or 0) do t[#t + 1] = L.pool[i]:GetText() or "" end return table.concat(t, "\n") end
  ok(not text(n.UI.hp.runs):find("Sethraliss", 1, true), "93b: a key you're in isn't listed")
  leave(); advance(5)
  local shown = text(n.UI.hp.runs)
  ok(shown:find("Temple of Sethraliss", 1, true) and shown:find("NOT FINISHED", 1, true) and shown:find("2 deaths", 1, true) and shown:find("wiped 1x, best 40%", 1, true)
    and shown:find("You stepped out of this key: go back in and it carries on.", 1, true) and shown:find("aren't back by " .. date("%H:%M", 1000005 + 304 + 3600) .. ".", 1, true),
    "93b: outside, the open tab lists it as not finished, with its bosses and until when")
  ok(not shown:find("ABANDONED", 1, true) and shown:find("Kings' Rest", 1, true) and select(2, shown:gsub("Lesson:", "")) == 1 and select(2, shown:gsub("No gaps", "")) == 1,
    "93b: no gaps or lesson for it yet, the saved runs follow")
  ok(text(n.UI.hp.insights):find("1 key recorded: 1 timed, 0 over time, 0 abandoned", 1, true), "93b: the totals leave it out")
  back()
  ok(not text(n.UI.hp.runs):find("Sethraliss", 1, true), "93b: back in the key, the open tab doesn't list it anymore")
  leave(); advance(5)
  n.UI.hp.filter = "KingsRest"; n.UI:RefreshHistory()
  ok(not text(n.UI.hp.runs):find("NOT FINISHED", 1, true), "93b: the dungeon filter applies to it")
  n.UI.hp.filter = nil; n.db.history = {}; n.UI:RefreshHistory()
  ok(not text(n.UI.hp.runs):find("No keys recorded yet", 1, true), "93b: the empty note doesn't show above an unfinished key")
  advance(5000)
  ok(text(n.UI.hp.runs):find("ABANDONED", 1, true) and not text(n.UI.hp.runs):find("NOT FINISHED", 1, true), "93b: when the wait is over the open tab says abandoned")
  n.UI:Hide()

  time, C_Timer.After, C_Timer.NewTimer, issecretvalue = real.time, real.after, real.newTimer, real.secret
  GetWorldElapsedTime, C_Scenario, C_ScenarioInfo = realElapsed, realCS, realSI
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES, INSTANCE, COMPLETION, DEATHS = nil, nil, {}, nil, nil, 0
  ROSTER, INSPECT_CACHE, TIMERS, EnsembleDB = {}, {}, {}, nil
end

-- 94. Class data: cooldowns per spec
-- /ens report never shows another player's words: no listing title, no name, no note or comment,
-- whatever field the game puts it in (it used to print one stranger's listing title).
do
  EnsembleDB = nil
  local e = boot()
  local V = e.Verify
  local oldRoster, oldApps, oldListing = ROSTER, APPLICANTS, LISTING
  local oldInfo, oldPI, oldRes, oldMember = C_LFGList.GetSearchResultInfo, C_LFGList.GetSearchResultPlayerInfo,
    C_LFGList.GetSearchResults, C_LFGList.GetApplicantMemberInfo
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  APPLICANTS = { [7] = { { name = "Secretname-Realm", class = "SHAMAN", role = "DAMAGER", spec = 262 } } }
  -- A later patch could add a text return (a comment, say) after the ones known today.
  C_LFGList.GetApplicantMemberInfo = function(...)
    local t = { oldMember(...) }
    t[18] = "whisper Hiddenalt first"
    return unpack(t, 1, 18)
  end
  C_LFGList.GetSearchResults = function() return 1, { 61 } end
  C_LFGList.GetSearchResultInfo = function() return { activityIDs = { 9001 }, numMembers = 1,
    name = "+12 with Strangerboss", comment = "Commentguy only", leaderName = "Leadername-Realm" } end
  C_LFGList.GetSearchResultPlayerInfo = function() return { classFilename = "PALADIN", className = "Paladin", specName = "Holy",
    assignedRole = "HEALER", level = 90, isLeader = true, name = "Membername-Realm", note = "Notetext here", lfgRoles = {} } end
  local rep = e.Report:Build()
  local full = V:Build()
  C_LFGList.GetSearchResultInfo, C_LFGList.GetSearchResultPlayerInfo, C_LFGList.GetSearchResults, C_LFGList.GetApplicantMemberInfo =
    oldInfo, oldPI, oldRes, oldMember
  ROSTER, APPLICANTS, LISTING = oldRoster, oldApps, oldListing
  for _, w in ipairs({ "Strangerboss", "Commentguy", "Leadername", "Membername", "Notetext", "Secretname", "Hiddenalt" }) do
    ok(not rep:find(w, 1, true) and not full:find(w, 1, true), "9d: /ens report leaves out another player's text: " .. w)
  end
  ok(rep:find("first readable title: 21 characters (left out of the report)", 1, true), "9d: a readable title is reported by its length only")
  ok(full:find("first member fields: assignedRole=HEALER, classFilename=PALADIN, className=Paladin, isLeader=true, level=90, lfgRoles=<table>, name=<name>, note=<text>, specName=Holy", 1, true),
    "9d: the member's fields, classes, specs and roles still show")
  ok(full:find("first applicant returns: <name> | SHAMAN | SHAMAN | 90 |", 1, true) and full:find("| 262 | false | <text>", 1, true),
    "9d: the applicant's class, numbers and spec still show, an unknown text doesn't")
  local oldSecret = issecretvalue
  issecretvalue = function(v) return v == "hush" end
  ok(V.SafeValue("hush", "specName") == "<hidden>", "9d: a hidden value isn't touched")
  issecretvalue = oldSecret
  ok(V.SafeValue(nil) == "nil" and V.SafeValue(3) == "3" and V.SafeValue("Elemental") == "Elemental" and V.SafeValue("Bob") == "<text>",
    "9d: numbers and known words pass, anything else doesn't")
  EnsembleDB = nil
end

-- Cooldowns (1.7.2): one per spec where specs differ, the long-cooldown mark read from them, and
-- a kick plan that never rests on long-cooldown kicks while someone has a short one.
do
  EnsembleDB = nil
  CURRENT_AFFIXES = {}
  local e = boot()
  local UD, A, AS, Fit, FG = e.UD, e.Analysis, e.Assignments, e.ApplicantFit, e.FillGroup
  local set = e.db.settings
  local function plan(dk, ...)
    local m = {}
    for i, id in ipairs({ ... }) do m[i] = type(id) == "table" and id or { specID = id } end
    local r = A:Analyze(m, dk, set)
    return AS:Build(r), r
  end
  ok(UD:Cooldown("Wind Shear", "interrupt", 264) == 30 and UD:Cooldown("Wind Shear", "interrupt", 262) == 12 and UD:Cooldown("Wind Shear", "interrupt", 263) == 12
    and UD:Cooldown("Wind Shear", "interrupt") == 12, "Wind Shear: 30 s for Restoration, 12 s for the others")
  ok(UD:Cooldown("Mass Dispel", "dispel_magic") == 120 and UD:Cooldown("Counterspell", "interrupt") == 25 and UD:Cooldown("Silence", "interrupt") == 30,
    "Mass Dispel 2 min, Counterspell 25 s, Silence 30 s")
  -- Every kick, dispel, purge and soothe has a cooldown of its own, and a kick is marked
  -- long-cooldown exactly when its cooldown says so.
  local noCd, wrong = {}, {}
  for id, p in pairs(UD.specs) do
    for _, key in ipairs({ "interrupt", "dispel_magic", "dispel_curse", "dispel_poison", "dispel_disease", "dispel_bleed", "purge", "soothe" }) do
      for _, x in ipairs(p.caps[key] or {}) do
        local cd, known = UD:Cooldown(x.name, key, id)
        if not known then noCd[#noCd + 1] = id .. ":" .. x.name end
        if key == "interrupt" and (x.long or false) ~= (cd >= UD.LONG_COOLDOWN) then wrong[#wrong + 1] = id .. ":" .. x.name end
      end
    end
  end
  ok(#noCd == 0, "every kick, dispel, purge and soothe has a cooldown: " .. table.concat(noCd, " "))
  ok(#wrong == 0, "a kick is long-cooldown from " .. UD.LONG_COOLDOWN .. " s up, and only then: " .. table.concat(wrong, " "))
  for id, own in pairs(UD.SPEC_COOLDOWNS) do
    for name in pairs(own) do
      local has = false
      for _, list in pairs(UD:GetSpec(id).caps) do for _, x in ipairs(list) do if x.name == name then has = true end end end
      ok(has and UD.COOLDOWNS[name], "a spec's own cooldown is for an ability it has: " .. id .. " " .. name)
    end
  end

  -- The plan: a Restoration Shaman never leads a kick that has a short-cooldown kicker, and still helps.
  local p, r = plan("KingsRest", 73, 264, 63, 259, 253)
  local leads, helps = 0, 0
  for _, row in ipairs(p.kicks) do
    for i, k in ipairs(row.kickers) do if k.index == 2 then if i == 1 then leads = leads + 1 else helps = helps + 1 end end end
  end
  ok(leads == 0 and helps > 0, "Kings' Rest: the Restoration Shaman leads no kick rotation (" .. leads .. ") and still helps (" .. helps .. ")")
  ok(r.interrupts.short == 4 and r.interrupts.long == 1, "and isn't counted as a rotational kick")
  local _, rEle = plan("KingsRest", 73, 262)
  ok(rEle.interrupts.short == 2 and rEle.interrupts.long == 0, "an Elemental Shaman is")
  local choice
  for _, c in ipairs(AS:Choices(r, p.byReq.KR_BIND_SOUL.req, set)) do if c.index == 2 then choice = c end end
  ok(choice and choice.cd == 30, "the assignment menu shows the spec's own cooldown")
  local two = plan("KingsRest", 73, 264).byReq.KR_BIND_SOUL
  ok(two.kickers[1].index == 1 and two.kickers[2].cd == 30 and two.every == 10, "with nobody else it shares every kick, second (every ~" .. tostring(two.every) .. "s)")

  -- Three long-cooldown kickers and two short ones: every cast has a short one first.
  local bad = {}
  p = plan("KingsRest", 73, 264, 102, 266, 258)
  for _, row in ipairs(p.kicks) do
    if row.kickers[1].long then bad[#bad + 1] = row.cast end
    for _, n in ipairs(row.notes) do if n:find("Only long-cooldown", 1, true) then bad[#bad + 1] = row.cast .. " (note)" end end
  end
  ok(#bad == 0, "no cast rests on long-cooldown kicks while someone has a short one: " .. table.concat(bad, ", "))
  local lone = plan("KingsRest", 264, 102).byReq.KR_BIND_SOUL
  ok(lone.kickers[1].index == 1 and lone.severe and lone.notes[1] == "Only long-cooldown kicks (Wind Shear 30s): expect to miss casts; plan stops.",
    "with only long ones the plan says so: " .. tostring(lone.notes[1]))

  -- Spec not known yet: the slowest cooldown the player's role leaves open.
  local function pend(role)
    local x = UD:ClassCommonProfile("SHAMAN", role).caps.interrupt[1]
    return x.name, x.cd, x.long or false
  end
  local nm, cd, long = pend("HEALER")
  ok(nm == "Wind Shear (assumed)" and cd == 30 and long == true, "a healer Shaman whose spec isn't known: 30 s")
  _, cd, long = pend("DAMAGER"); ok(cd == 12 and long == false, "a damage dealer Shaman: 12 s")
  _, cd, long = pend(nil); ok(cd == 30 and long == true, "role not known either: 30 s")
  _, cd = pend("NONE"); ok(cd == 30, "and a role of NONE is the same")
  p = plan("KingsRest", 73, { classFile = "SHAMAN", role = "HEALER" })
  ok(p.byReq.KR_BIND_SOUL.kickers[1].index == 1 and p.byReq.KR_BIND_SOUL.kickers[2].cd == 30, "the plan uses it for a member whose spec is pending")
  p = plan("KingsRest", 73, { classFile = "MAGE", role = "DAMAGER" })
  ok(p.byReq.KR_BIND_SOUL.kickers[2].cd == 25, "a Mage's assumed Counterspell keeps its own cooldown")
  local short = { short = true }
  FG:Musts("KingsRest")   -- sets the module up
  ok(FG.MemberCounts({ classFile = "SHAMAN", role = "HEALER" }, { short }, set)[1] == 0 and FG.MemberCounts({ classFile = "SHAMAN", role = "DAMAGER" }, { short }, set)[1] == 1
    and FG.MemberCounts({ specID = 264 }, { short }, set)[1] == 0, "Fill group counts rotational kicks the same way")
  -- An applicant whose spec isn't known: rated on the role they apply for.
  local asked, real = {}, UD.ClassCommonProfile
  UD.ClassCommonProfile = function(self, cls, role) asked[#asked + 1] = tostring(cls) .. ":" .. tostring(role); return real(self, cls, role) end
  local ctx = Fit:BuildContext({ { specID = 73 } }, "KingsRest", set, 12)
  Fit:EvaluateAll(ctx, { { applicantID = 1, members = { { name = "Healer", classFile = "SHAMAN", role = "HEALER" } } } })
  UD.ClassCommonProfile = real
  local other
  for _, a in ipairs(asked) do if a ~= "SHAMAN:HEALER" then other = a end end
  ok(asked[1] and not other, "an applicant whose spec isn't known is rated on the role they apply for: " .. tostring(other or asked[1]))

  -- A Demonology Warlock: Axe Toss is its only kick, and Fel Ravager purges (since 12.0.5).
  local pd, rd = plan("KingsRest", 73, 266)
  local dk, dp = UD:GetSpec(266).caps.interrupt, UD:GetSpec(266).caps.purge
  ok(#dk == 1 and dk[1].name == "Axe Toss (Felguard)" and dk[1].long and rd.interrupts.long == 1 and rd.interrupts.short == 1, "Demonology: Axe Toss (30 s) is its only kick, a long-cooldown one")
  ok(pd.byReq.KR_BIND_SOUL.kickers[2].ability == "Axe Toss (Felguard)", "and what the kick plan gives it")
  ok(#dp == 1 and dp[1].name == "Devour Magic (Fel Ravager)" and dp[1].talent and not dp[1].core and UD:SpellID(dp[1].name) == 19505, "Demonology: Grimoire: Fel Ravager purges, an optional talent")

  -- Mass Dispel: too slow to hold a debuff alone, and the plan says how slow.
  p = plan("TempleOfSethraliss", 73, 258)
  local ic = p.byReq.TOS_IMBUED_CONDUCTION
  ok(ic.primary and ic.primary.cd == 120 and table.concat(ic.notes, " "):find("Only Mass Dispel (120s): one cleanse per 120s - plan defensives.", 1, true),
    "Mass Dispel alone: " .. table.concat(ic.notes, " "))
  EnsembleDB = nil
end

-- 9b: Intercession is every Paladin's (the note always said "Holy Paladin's"), on its real terms: 3 Holy
-- Power, whoever else is in the group. Counting it only as a fallback is Ensemble's own call.
do
  EnsembleDB = nil
  local e = boot()
  local A, UD, set = e.Analysis, e.UD, e.db.settings
  local function finding(r, words) for _, f in ipairs(r.findings) do if f.text:find(words, 1, true) then return f end end end
  for _, id in ipairs({ 65, 66, 70 }) do
    local name = UD:GetSpec(id).name
    local r = A:Analyze({ { specID = id }, { specID = 71 } }, nil, set)
    local f = finding(r, "Battle rez only via")
    local plain = f and f.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("[%[%]]", ""):gsub("%s+", " ")
    ok(r.brez.fallbackOnly and plain == "Battle rez only via a Paladin's Intercession, which costs 3 Holy Power.", name .. " Paladin: " .. tostring(plain))
    local tag = table.concat(A.Labels(r.brez.providers, "battle_rez"), " ")
    ok(tag:find("(costs 3 Holy Power)", 1, true) and not tag:find("only when", 1, true), name .. ": listed with what it costs, not with a condition the game doesn't have")
    r = A:Analyze({ { specID = id }, { specID = 250 } }, nil, set)
    ok(r.brez.count == 1 and not r.brez.fallbackOnly and not finding(r, "Single battle rez") and not finding(r, "Battle rez only"),
      name .. " beside a Death Knight: the Paladin can still bring them back, so no single-source note")
  end
  ok(finding(A:Analyze({ { specID = 250 }, { specID = 71 } }, nil, set), "Single battle rez source"), "a Death Knight alone keeps it")
  ok(finding(A:Analyze({ { classFile = "PALADIN" }, { specID = 71 } }, nil, set), "Battle rez only via a Paladin's"), "a Paladin whose spec isn't known: the same note")
  EnsembleDB = nil
end

-- 95. Dungeon needs: dispels nothing asks for
do
  local savedRoster, savedListing, savedApps, savedKey, savedLevel = ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL = nil, {}, nil, nil
  EnsembleDB = nil
  KEEP_VIEW = true
  local e = boot()
  KEEP_VIEW = nil
  local A, UD, DD, FG, Fit, UI, H = e.Analysis, e.UD, e.Dungeons, e.FillGroup, e.ApplicantFit, e.UI, e.History
  UI:Show("composition"); RunTimers()   -- builds the window's parts
  local set = e.db.settings
  local DISPELS = { "dispel_magic", "dispel_curse", "dispel_poison", "dispel_disease" }
  local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h(.-)|h", "%1")) end
  local function comp(ids)
    local m = {}
    for i, id in ipairs(ids) do local p = UD:GetSpec(id); m[i] = { specID = id, classFile = p.class, role = p.role, label = "P" .. i } end
    return m
  end
  local function finding(r, cap) for _, f in ipairs(r.findings) do if f.cap == cap then return f end end end
  local function has(list, word) for _, x in ipairs(list) do if plain(x):find(word, 1, true) then return x end end end

  -- What each dungeon asks for, read here on its own: as a need or an alternative.
  local function asked(key, cap)
    for _, q in ipairs(DD.list[key].requirements) do
      if q.need == cap then return true end
      for _, a in ipairs(q.alt or {}) do if a == cap then return true end end
    end
    return false
  end
  local none = comp({ 73, 71, 72, 259, 261 })          -- nobody dispels anything
  local nAsked, nUnasked, nOpen, wrong = 0, 0, 0, {}
  for _, key in ipairs(DD.order) do
    for _, lvl in ipairs({ 4, 10, 14 }) do
      local r = A:Analyze(none, key, set, { keyLevel = lvl })
      local rows = A:Readiness(r, set).rows
      for _, cap in ipairs(DISPELS) do
        if asked(key, cap) then
          nAsked = nAsked + 1
          -- (Where every cast that asks is answered another way, the row takes those casts' status; RR-1.)
          local want, open_ = "ok", false
          for _, it in ipairs(r.dungeon.items) do
            local mine = it.req.need == cap
            for _, a in ipairs(it.req.alt or {}) do mine = mine or a == cap end
            if mine and it.status == "missing" then open_ = true end
            if it.req.need == cap and it.status == "thin" then want = "thin" end
          end
          if open_ then want = "missing" end
          nOpen = nOpen + (open_ and 1 or 0)
          if (rows[cap].status ~= want and not (want == "ok" and rows[cap].status == "none")) or (finding(r, cap) ~= nil) ~= open_ or r.unasked[cap] then wrong[#wrong + 1] = key .. " " .. cap end
        else
          nUnasked = nUnasked + 1
          if rows[cap].status ~= "none" or finding(r, cap) or not r.unasked[cap] then wrong[#wrong + 1] = key .. " " .. cap end
        end
      end
    end
  end
  ok(nAsked == 3 * 20 and nUnasked == 3 * 12 and nOpen == 45 and #wrong == 0,
    "a dispel is MISSING where the dungeon asks for it and NONE where nothing does (" .. nAsked .. " / " .. nUnasked .. " / " .. nOpen .. "): " .. table.concat(wrong, ", "))
  local r0 = A:Analyze(none, nil, set)
  local rows0 = A:Readiness(r0, set).rows
  for _, cap in ipairs(DISPELS) do
    ok(finding(r0, cap) and rows0[cap].status == "missing", "no dungeon picked: every dispel still counts (" .. cap .. ")")
  end
  ok(finding(A:Analyze(none, "NoSuchDungeon", set), "dispel_curse"), "an unknown dungeon changes nothing")

  -- A group that covers everything Ruby Life Pools asks for, with no Curse, Poison or Disease dispel.
  local RLP = "RubyLifePools"
  local five = comp({ 73, 256, 260, 254, 265 })
  local four = comp({ 73, 256, 260, 254 })
  local r5 = A:Analyze(five, RLP, set, { keyLevel = 12 })
  local ready = A:Readiness(r5, set)
  ok(#A:StillNeeded(r5) == 0 and ready.counts.missing == 0 and not plain(r5.summary):find("dispel", 1, true),
    "Ruby: nothing missing: " .. plain(r5.summary))
  ok(UI:NeedsListingText(r5, five) == "Group is full.", "Ruby: the listing text names no dispel: " .. UI:NeedsListingText(r5, five))
  ok(not has({ UI:NeedsListingText(A:Analyze(four, RLP, set), four) }, "Curse dispel"), "Ruby: nor with a slot open")
  ok(not has({ Fit:GroupAfter(r5, set, 0).text }, "dispel"), "Ruby: Group after: " .. Fit:GroupAfter(r5, set, 0).text)
  for _, d in ipairs(A:RankDungeons(five, set)) do
    if d.key == RLP then ok(d.counts.missing == 0 and #d.risks == 0, "Best key: Ruby has no gap for this group") end
  end
  -- Fill group: no strictness asks for them; a must that does still counts.
  for _, level in ipairs(FG.LEVELS) do
    local j = FG:Judge(r5, level, { reqs = {} }, set)
    ok(j.pass and #j.fails == 0 and #j.thin == 0, "Fill group at " .. level .. ": the Ruby group passes")
    for _, sp in ipairs(FG.BuildSpecs(r5, level, { reqs = {} }, set)) do
      ok(not (sp.generic and sp.label:find("Curse", 1, true)), "Fill group at " .. level .. ": Curse isn't looked for")
    end
  end
  local curseMust = { reqs = { { id = "T_CURSE", need = "dispel_curse", severity = "medium", minProviders = 1, source = "Test", confidence = "verified" } } }
  local jm = FG:Judge(r5, "relaxed", curseMust, set)
  local seen
  for _, sp in ipairs(FG.BuildSpecs(r5, "relaxed", curseMust, set)) do if sp.must and sp.keys[1] == "dispel_curse" then seen = true end end
  ok(not jm.pass and jm.fails[1].must and jm.fails[1].status == "missing" and seen, "a Curse dispel picked as a must is still asked for")
  local strictDen = FG:Judge(A:Analyze(five, "DenOfNalorakk", set, { keyLevel = 12 }), "strict", { reqs = {} }, set)
  local denCurse
  for _, f in ipairs(strictDen.fails) do if f.label == "Curse dispel" then denCurse = true end end
  ok(denCurse, "Den asks for a Curse dispel: Strict still fails without one")

  -- Suggestions, ratings, comparing, your own fit.
  local reasons = {}
  for _, s in ipairs((A:SuggestClasses(four, e.SLOT_ROLES, RLP, set))) do
    for _, c in ipairs(s.classes) do for _, x in ipairs(c.reasons) do reasons[#reasons + 1] = x end end
  end
  ok(#reasons > 0 and not has(reasons, "Curse dispel") and not has(reasons, "Poison dispel") and not has(reasons, "Disease dispel"),
    "Ruby: no suggestion is made for a dispel nothing asks for")
  local ctx = Fit:BuildContext(four, RLP, set, 12)
  local function rate(id, i) return Fit:Evaluate(ctx, { applicantID = i or id, members = { { name = "A" .. id, specID = id, classFile = UD:GetSpec(id).class } } }) end
  local mage = rate(63)
  local curseLine
  for _, c in ipairs(mage.complements) do if c.cap == "dispel_curse" then curseLine = c end end
  ok(curseLine and curseLine.weight == 0 and curseLine.text == "Adds Curse dispel (nothing here asks for it)",
    "an applicant's unasked dispel is listed, not praised: " .. tostring(curseLine and curseLine.text))
  ok(not mage.headline:find("Curse", 1, true), "... and never the headline: " .. plain(mage.headline))
  local steps = {}
  for _, b in ipairs(mage.breakdown) do steps[#steps + 1] = b.text end
  ok(#steps > 0 and not has(steps, "Curse"), "Why N?: no points for it: " .. plain(table.concat(steps, ", ")))
  ok(not has(Fit:Evaluate(ctx, { applicantID = 5, members = { { name = "B", specID = 265, classFile = "WARLOCK" } } }).groupAfter.missing, "dispel"),
    "Group after: no dispel missing with a Warlock")
  local cmp = Fit:Compare(ctx, mage, rate(71))
  local listed = has(cmp.onlyA, "Curse dispel (nothing here asks for it)")
  ok(listed and listed == cmp.onlyA[#cmp.onlyA] and not cmp.verdict:find("Curse", 1, true), "Compare: listed last, never the verdict: " .. plain(cmp.verdict))
  -- Fill group with real applicants: only a Marksmanship Hunter and an Affliction Warlock apply.
  local fs = set.fill
  fs.level, fs.rating.on, fs.ilvl.on, fs.skipNoData, fs.skipLeavers = "strict", false, false, false, false
  local trio = comp({ 73, 256, 260 })
  local ctx3 = Fit:BuildContext(trio, RLP, set, 12)
  local function app(i, id) return { applicantID = i, members = { { name = "Q" .. i, specID = id, classFile = UD:GetSpec(id).class, role = "DAMAGER", status = "applied" } } } end
  local plan3 = FG:Plan(ctx3, Fit:EvaluateAll(ctx3, { app(1, 254), app(2, 265) }), set)
  ok(plan3.status == "ready" and #plan3.poolGaps == 0 and plan3.groupAfter.status ~= "missing",
    "Fill group at Strict finds the Ruby group: " .. tostring(plan3.status) .. " " .. tostring(plan3.blocking))
  local ctxDen = Fit:BuildContext(four, "DenOfNalorakk", set, 12)
  local mageDen = Fit:Evaluate(ctxDen, { applicantID = 1, members = { { name = "A", specID = 63, classFile = "MAGE" } } })
  ok(has((function() local t = {} for _, c in ipairs(mageDen.complements) do t[#t + 1] = c.text end return t end)(), "Adds Curse dispel - your group has none"),
    "in a dungeon that asks for it, the same dispel still counts")
  local lf = e.ListingFit:Evaluate(four, RLP, { specID = 63, classFile = "MAGE", role = "DAMAGER", label = "You" }, set, 12)
  local shorts = {}
  for _, list in ipairs({ lf.adds, lf.maybeAdds, lf.maybe, lf.still }) do for _, x in ipairs(list) do shorts[#shorts + 1] = x.label end end
  ok(not has(shorts, "Curse dispel") and not has(shorts, "Disease dispel") and not has(shorts, "Poison dispel"),
    "someone else's listing: no unasked dispel to add or still missing: " .. table.concat(shorts, ", "))
  local bits = UI:SlotBadges(A:Analyze(comp({ 73, 256, 63 }), RLP, set), 3)
  ok(plain(bits):find("Curse", 1, true) and not plain(bits):find("Curse!", 1, true), "slot badge: no ! on a dispel nothing asks for: " .. plain(bits))
  ok(plain((UI:SlotBadges(A:Analyze(comp({ 73, 256, 63 }), "DenOfNalorakk", set), 3))):find("Curse!", 1, true), "slot badge: ! where the dungeon asks for it")

  -- In the window: the verdict and "Fix first".
  for i, m in ipairs(five) do e.db.currentComp[i] = m.specID end
  e.db.selectedDungeon = RLP
  OWNED_KEY, OWNED_LEVEL = DD.CHALLENGE_MAP_IDS[RLP], 12
  UI:SetCompMode("planner"); UI:Show("composition"); RunTimers()
  local all = {}
  for _, fr in ipairs(ALLFRAMES) do if type(fr._text) == "string" and fr._shown then all[#all + 1] = plain(fr._text) end end
  ok(not has(all, "Not ready for this +12") and not has(all, "Fix first"), "Essentials: the group is ready, nothing to fix first")
  UI:Hide()
  OWNED_KEY, OWNED_LEVEL = nil, nil

  -- History: a new run saves no such gap, and one saved by an older version isn't shown or counted.
  local function run(key, result, gaps) return { key = key, level = 12, affixes = {}, result = result, started = 1, gaps = gaps, comp = {} } end
  e.db.activeRun = { key = RLP, level = 12, affixes = {}, started = 1, comp = {}, splits = {} }
  local realSnap = H.Snapshot
  H.Snapshot = function()
    local a = e.db.activeRun
    if a then a.comp = {} for i, m in ipairs(five) do a.comp[i] = { specID = m.specID, classFile = m.classFile, role = m.role, name = "x" } end end
  end
  H:Finish("overtime")
  H.Snapshot = realSnap
  ok(e.db.history[1] and e.db.history[1].key == RLP and #e.db.history[1].gaps == 0, "History: the Ruby run is saved with no gaps")
  local curse = { title = "Curse dispel", status = "missing", key = "dispel_curse", severity = "medium" }
  local old = run(RLP, "overtime", { curse, { title = "Battle resurrection", status = "missing", key = "battle_rez", severity = "high" } })
  local den = run("DenOfNalorakk", "overtime", { curse })
  ok(#H:RunGaps(old) == 1 and H:RunGaps(old)[1].key == "battle_rez" and #H:RunGaps(den) == 1 and #old.gaps == 2,
    "History: an old run's unasked dispel is left out, the saved run unchanged")
  ok(not H:Lesson(old, { old }):find("Curse", 1, true) and H:Lesson(den, { den }):find("no Curse dispel", 1, true), "History: the lesson too: " .. H:Lesson(old, { old }))
  local runs = {}
  for i = 1, 8 do runs[i] = run(RLP, i > 4 and "timed" or "overtime", i <= 4 and { curse } or {}) end
  local shown
  for _, g in ipairs(H:Insights(runs).gaps) do if g.title == "Curse dispel" then shown = true end end
  ok(not shown, "History: Insights doesn't blame it")
  for _, x in ipairs(runs) do x.key = "DenOfNalorakk" end
  for _, g in ipairs(H:Insights(runs).gaps) do if g.title == "Curse dispel" then shown = true end end
  ok(shown, "History: Insights still counts it where the dungeon asks")

  -- An affix that asks for a dispel makes it count, in its key levels only.
  EnsembleDB = nil
  local f = boot()
  local pulsar
  for _, d in ipairs(f.Affixes.DEFS) do if d.key == "PULSAR" then pulsar = d end end
  pulsar.requirements = { { need = "purge", alt = { "dispel_curse" }, severity = "medium", minProviders = 1, source = "Test affix", confidence = "verified" } }
  local opts10, opts12 = { keyLevel = 10, affixIDs = { 162 } }, { keyLevel = 12, affixIDs = { 162 } }
  local bare = comp({ 73, 270, 260, 259, 251 })   -- no purge and no Curse dispel
  local a10 = f.Analysis:Analyze(bare, RLP, f.db.settings, opts10)
  ok(not a10.unasked.dispel_curse and finding(a10, "dispel_curse") and a10.unasked.dispel_disease
    and f.Analysis:Readiness(a10, f.db.settings).rows.dispel_curse.status == "missing", "asked by this week's affix alone: it still counts")
  ok(f.Analysis:Readiness(f.Analysis:Analyze(five, RLP, f.db.settings, opts10), f.db.settings).rows.dispel_curse.status == "none", "... and a purge answers it as well")
  local jA = f.FillGroup:Judge(a10, "strict", { reqs = {} }, f.db.settings)
  local okA
  for _, x in ipairs(jA.fails) do if x.label == "Curse dispel" then okA = true end end
  ok(okA, "... in Fill group too")
  ok(f.Analysis:Analyze(five, RLP, f.db.settings, opts12).unasked.dispel_curse, "... only at the levels the affix is on")
  f.db.settings.dungeonCategories.affixes = false
  ok(f.Analysis:Analyze(five, RLP, f.db.settings, opts10).unasked.dispel_curse, "... and not with This week's affixes unticked")
  f.db.settings.dungeonCategories.affixes = true
  f.db.settings.ignoredNeeds = { dispel_magic = true }
  local rIgn = f.Analysis:Analyze(none, RLP, f.db.settings, { keyLevel = 12 })
  ok(not finding(rIgn, "dispel_magic") and not f.Analysis:Readiness(rIgn, f.db.settings).rows.dispel_magic, "a need unticked in What to check stays out")
  EnsembleDB = nil
  ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL = savedRoster, savedListing, savedApps, savedKey, savedLevel
end
-- Suggestions for open slots weigh a thin need at the key's level (9c).
do
  local savedRoster, savedListing, savedApps, savedKey, savedLevel = ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL = nil, {}, nil, nil
  EnsembleDB = nil
  local e = boot()
  local A, DD, Fit, FG = e.Analysis, e.Dungeons, e.ApplicantFit, e.FillGroup
  local set, TOS = e.db.settings, "TempleOfSethraliss"
  local slots = { { specID = 73 }, { specID = 257 } }
  local function suggested(level)
    OWNED_KEY, OWNED_LEVEL = DD.CHALLENGE_MAP_IDS[TOS], level
    local names, wrong = {}, 0
    for _, g in ipairs((A:SuggestClasses(slots, e.SLOT_ROLES, TOS, set, 4))) do
      for _, c in ipairs(g.classes) do
        names[#names + 1] = c.classFile
        -- The gain is the same difference the slot preview shows for that spec at this level.
        local opts, best = { keyLevel = level }, nil
        for _, id in ipairs(c.specs) do
          local gain = A:Penalty(A:Analyze(slots, TOS, set, opts), level)
            - A:Penalty(A:Analyze({ slots[1], slots[2], { specID = id } }, TOS, set, opts), level)
          if not best or gain > best then best = gain end
        end
        if math.abs(best - c.gain) > 1e-6 then wrong = wrong + 1 end
      end
    end
    return names, wrong
  end
  local at10, wrong10 = suggested(10)
  local at12, wrong12 = suggested(12)
  ok(#at10 == 4 and #at12 == 4 and wrong10 == 0 and wrong12 == 0, "suggestions weigh needs at the key's level (+10: " .. wrong10 .. " off, +12: " .. wrong12 .. " off)")
  ok(at10[2] == "SHAMAN" and at12[2] == "PRIEST", "... so a second dispeller for Temple counts for more from +12: " .. table.concat(at10, ", ") .. " / " .. table.concat(at12, ", "))
  -- Best key weighs them at the level it read the affixes at, also with no level handed in.
  for _, d in ipairs(A:RankDungeons(slots, set)) do
    if d.key == TOS then
      ok(d.level == 12 and math.abs(d.penalty - A:Penalty(A:Analyze(slots, TOS, set, { keyLevel = 12 }), 12)) < 1e-6, "Best key: your own +12 weighs its thin needs as a +12")
    else ok(d.level == nil, "Best key: no level known for " .. d.key) end
  end
  -- Pick ratings and Fill group read the affixes at the level they were asked about, too.
  OWNED_KEY, OWNED_LEVEL = nil, nil
  local ctx = Fit:BuildContext(slots, TOS, set, 14)
  local ev = Fit:Evaluate(ctx, { applicantID = 1, members = { { name = "A", specID = 63, classFile = "MAGE", role = "DAMAGER", status = "applied" } } })
  ok(ctx.base.dungeon.affixLevel == 14 and ev.after.dungeon.affixLevel == 14 and not ctx.base.dungeon.affixLevelAssumed, "a rating at +14 checks the affixes of a +14")
  local real, calls, off = A.Analyze, 0, 0
  A.Analyze = function(self, m, dk, s, opts) calls = calls + 1; if not opts or opts.keyLevel ~= 14 then off = off + 1 end return real(self, m, dk, s, opts) end
  FG:Plan(ctx, { ev }, set)
  A.Analyze = real
  ok(calls > 0 and off == 0, "... and so does Fill group (" .. calls .. " checks, " .. off .. " without the level)")
  OWNED_KEY, OWNED_LEVEL, EnsembleDB = nil, nil, nil
  ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL = savedRoster, savedListing, savedApps, savedKey, savedLevel
end
-- Kezkitt's Light Bolt (The Blinding Vale) has its own high kick row (10).
do
  local savedRoster, savedListing, savedApps, savedKey, savedLevel = ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL
  ROSTER = { player = { guid = "P", name = "Me", class = "ROGUE", spec = 260, role = "DAMAGER" } }
  LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL = nil, {}, nil, nil
  EnsembleDB = nil
  KEEP_VIEW = true
  local e = boot()
  KEEP_VIEW = nil
  local A, DD, UD, UI, BC, FG = e.Analysis, e.Dungeons, e.UD, e.UI, e.BossCards, e.FillGroup
  local set, VALE = e.db.settings, "TheBlindingVale"
  local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h(.-)|h", "%1")) end
  local function req(id) for _, q in ipairs(DD.list[VALE].requirements) do if q.id == id then return q end end end
  ok(#DD:Validate() == 0, "the data validates")
  local lb, sp = req("BV_LIGHT_BOLT"), req("BV_SPARE")
  ok(lb and lb.need == "interrupt" and lb.severity == "high" and lb.minProviders == 2 and lb.source == "Light Bolt (Kezkitt)" and lb.confidence == "verified",
    "Kezkitt's Light Bolt: its own high interrupt row")
  ok(sp.severity == "medium" and not sp.source:find("Kezkitt", 1, true) and sp.source:find("Light Bolt (Radiant Spellsower)", 1, true)
    and sp.source:find("Seed Shot", 1, true), "the spare kicks keep the trash's Light Bolt and Seed Shot: " .. sp.source)
  -- At the Lightblossom Trinity in full, and not in any trash; the spare kicks only in the trash before them.
  local at = {}
  for _, st in ipairs(e.Walkthrough:Build(VALE).steps) do
    for _, q in ipairs(st.reqs) do
      if q.id == "BV_LIGHT_BOLT" or q.id == "BV_SPARE" then at[#at + 1] = q.id .. "@" .. st.kind .. tostring(st.boss) .. (st.also[q.id] and " again" or "") end
    end
  end
  table.sort(at)
  ok(table.concat(at, ", ") == "BV_LIGHT_BOLT@boss1, BV_SPARE@trash1", "Light Bolt at the Trinity, the spare kicks in the trash before them: " .. table.concat(at, ", "))
  -- Fill group: a default must, by its cast and its boss.
  local must
  for _, x in ipairs(FG:Musts(VALE).rows) do if x.req.id == "BV_LIGHT_BOLT" then must = x end end
  ok(must and must.boss and must.on, "Light Bolt is a default Fill group must")
  local label, sub = FG:MustLabel(must)
  ok(label == "Interrupt (2)" and sub == "Light Bolt, Lightblossom Trinity", "... named by its cast and boss: " .. label .. " - " .. sub)
  -- The plan gives it owners; the boss page says when one is you; Essentials shows it.
  local group = { { specID = 73 }, { specID = 257 }, { specID = 260, isPlayer = true }, { specID = 63 }, { specID = 262 } }
  for i, m in ipairs(group) do local pr = UD:GetSpec(m.specID); m.classFile, m.role, m.label = pr.class, pr.role, "P" .. i end
  local r = A:Analyze(group, VALE, set, { keyLevel = 10 })
  local plan = e.Assignments:Build(r, set)
  local row
  for _, k in ipairs(plan.kicks) do if k.req.id == "BV_LIGHT_BOLT" then row = k end end
  ok(row and row.severity == "high" and #row.kickers == 2 and row.cast == "Light Bolt", "the plan gives it two kickers")
  local named
  for _, j in ipairs(BC:Jobs(VALE, 1, plan, r)) do if plain(j.text):find("Light Bolt", 1, true) then named = j end end
  ok(named and named.kind == "kick", "the Trinity's boss page says it's yours: " .. tostring(named and plain(named.text)))
  UI:SetView("dungeons", "essentials"); UI:Show("dungeons"); UI:SetPrimerPick(VALE); UI:RefreshPrimer(); RunTimers()
  local shown
  for _, fr in ipairs(ALLFRAMES) do
    if type(fr._text) == "string" and fr._shown then
      local t = plain(fr._text)
      if t:find("Light Bolt (Kezkitt)", 1, true) and t:find("Kick", 1, true) and t:find("HIGH", 1, true) then shown = t end
    end
  end
  ok(shown, "Essentials on the Dungeon tab shows it: " .. tostring(shown))
  UI:Hide()
  -- Two spells of one name: Kezkitt's own on its row and the boss card, the trash's on the spare kicks.
  local function spell(text) return tonumber(tostring(text):match("|Haddon:Ensemble:e:(%d+):[%w_]+:Light Bolt|h")) end
  ok(spell(A.Decorate(lb.source, lb.need, VALE)) == 1235616 and spell(A.Decorate(sp.source, sp.need, VALE)) == 1238063, "each Light Bolt links to its own spell")
  local card
  for _, l in ipairs(BC:Lines(VALE, 1)) do if l.text:find("Light Bolt", 1, true) then card = BC:Decorate(VALE, l.text) end end
  ok(spell(card) == 1235616 and spell(A.Decorate("Light Bolt", "interrupt", VALE)) == 1235616, "the boss card and a bare name: Kezkitt's")
  ok(A.Decorate("Light Bolt Volley (Radiant Spellsower)", "interrupt", VALE):find("e:1301834:", 1, true), "Light Bolt Volley is still its own spell")
  -- /ens report compares names with the game's: the caster isn't part of one.
  local realInfo, byID = C_Spell.GetSpellInfo, {}
  for _, t in ipairs({ UD.SPELL_IDS, DD.SPELL_IDS }) do for name, id in pairs(t) do byID[id] = name end end
  for _, key in ipairs(DD.order) do for name, id in pairs(DD.list[key].spellIds or {}) do byID[id] = name:gsub(" %b()", "") end end
  C_Spell.GetSpellInfo = function(x) if type(x) == "number" then return byID[x] and { name = byID[x], spellID = x } or nil end return realInfo(x) end
  local realLocale = GetLocale
  GetLocale = function() return "enUS" end
  local text = e.Verify:Build()
  C_Spell.GetSpellInfo, GetLocale = realInfo, realLocale
  local line = text:match("[^\n]*The Blinding Vale spells:[^\n]*")
  ok(not text:find("Light Bolt (Radiant Spellsower) =", 1, true) and line and line:find("0 name differences", 1, true),
    "/ens report: no name difference for a spell listed by its caster: " .. tostring(line))
  EnsembleDB = nil
  ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL = savedRoster, savedListing, savedApps, savedKey, savedLevel
end
-- Atroxus asks for a Poison dispel after Hulking Claw (11); Poison was already asked for in Voidscar Arena.
do
  EnsembleDB = nil
  local e = boot()
  local A, DD, UD, FG = e.Analysis, e.Dungeons, e.UD, e.FillGroup
  local set, VOID = e.db.settings, "VoidscarArena"
  local function comp(ids)
    local m = {}
    for i, id in ipairs(ids) do local p = UD:GetSpec(id); m[i] = { specID = id, classFile = p.class, role = p.role, label = "P" .. i } end
    return m
  end
  local claw
  for _, q in ipairs(DD.list[VOID].requirements) do if q.id == "VA_HULKING_CLAW" then claw = q end end
  ok(#DD:Validate() == 0 and claw and claw.need == "dispel_poison" and claw.severity == "medium" and claw.minProviders == 1
    and claw.source:find("Hulking Claw (Atroxus", 1, true), "Hulking Claw: a medium Poison dispel need")
  local at = {}
  for _, st in ipairs(e.Walkthrough:Build(VOID).steps) do
    for _, q in ipairs(st.reqs) do if q.id == "VA_HULKING_CLAW" then at[#at + 1] = st.kind .. tostring(st.boss) end end
  end
  ok(table.concat(at, ",") == "boss2", "it shows at Atroxus only: " .. table.concat(at, ","))
  local must
  for _, x in ipairs(FG:Musts(VOID).rows) do if x.req.id == "VA_HULKING_CLAW" then must = x end end
  local label, sub = FG:MustLabel(must)
  ok(must.boss and must.on and label == "Poison dispel" and sub == "Hulking Claw, Atroxus", "a default Fill group must: " .. label .. " - " .. sub)
  local unasked = A:UnaskedDispels(VOID, set)
  ok(not unasked.dispel_poison and not unasked.dispel_magic and unasked.dispel_curse and unasked.dispel_disease,
    "Voidscar Arena asks for Poison and Magic, not Curse or Disease")
  -- Nobody dispels Poison: one MISSING need, high from Corrosive Essence, both casts under it.
  local none = A:Analyze(comp({ 73, 257, 259, 63, 253 }), VOID, set, { keyLevel = 12 })
  local row = A:Readiness(none, set).rows.dispel_poison
  ok(row.status == "missing" and row.severity == "high" and #row.items == 2, "no Poison dispel: MISSING, high, for both casts")
  -- With Corrosive Essence out of the picture the boss alone keeps it a gap.
  local kept = DD.list[VOID].requirements
  local less = {}
  for _, q in ipairs(kept) do if q.id ~= "VA_CORROSIVE" then less[#less + 1] = q end end
  DD.list[VOID].requirements = less
  local alone = A:Readiness(A:Analyze(comp({ 73, 257, 259, 63, 253 }), VOID, set, { keyLevel = 12 }), set).rows.dispel_poison
  DD.list[VOID].requirements = kept
  ok(alone.status == "missing" and alone.severity == "medium", "asked for by Hulking Claw alone: still a gap")
  -- One Poison dispeller covers the claw and gets it in the plan.
  local one = A:Analyze(comp({ 73, 264, 259, 63, 253 }), VOID, set, { keyLevel = 12 })
  local item, owner
  for _, it in ipairs(one.dungeon.items) do if it.req.id == "VA_HULKING_CLAW" then item = it end end
  for _, d in ipairs(e.Assignments:Build(one, set).dispels) do if d.req.id == "VA_HULKING_CLAW" then owner = d.primary and d.primary.index end end
  ok(item.status == "covered" and owner == 2, "one Poison dispeller covers it, and the plan names them")
  ok(A.Decorate(claw.source, claw.need, VOID):find("e:1222642:poison:Hulking Claw", 1, true), "it links to its spell, as a Poison")
  EnsembleDB = nil
end

-- 96. Key level and assignments
-- Proposal 4: a key level set by hand belongs to its dungeon and goes when the dungeon, the
-- listing or the key changes; the running key's level always wins.
do
  local saved = { ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES, INSTANCE, CURRENT_AFFIXES }
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, APPLICANTS, INSTANCE, CURRENT_AFFIXES = nil, {}, nil, {}
  OWNED_KEY, OWNED_LEVEL = 249, 10   -- your own Kings' Rest +10
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES = nil, nil, {}
  local ns96 = boot()
  local UI, T, Fit, AF = ns96.UI, ns96.Tracker, ns96.ApplicantFit, ns96.Affixes
  ns96.db.settings.bossWindow.autoOpen = false
  local function fire(ev, ...)
    for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev, ...) end end
    RunTimers()
  end
  local function list(name) LISTING = name; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE") end
  local function at(dk) local l, src = ns96:KeyLevel(dk); return tostring(l) .. " " .. tostring(src) end
  fire("PLAYER_ENTERING_WORLD")
  UI:Show("applicants"); RunTimers()
  local ap = UI.ap
  local function shown() return ap.level:GetText() .. " " .. ap.levelNote:GetText() end

  -- Every reader gives the same level and source; the note names the source.
  ns96:SetManualDungeon("KingsRest", true); RunTimers()
  ok(shown() == "+10 your keystone", "4: your own keystone is named as the source: " .. shown())
  ap.plus:Click(); RunTimers()
  ok(shown() == "+11 set by hand" and AF:KeyLevel("KingsRest") == 11 and Fit:GetKeyLevel("KingsRest") == 11, "4: + sets the level by hand: " .. shown())
  ok(at("MurderRow") == "nil nil" and at("DenOfNalorakk") == "nil nil" and at(nil) == "nil nil", "4: it counts for that dungeon only")
  ok(ns96.Report:Build():find("key level: +11 (set by hand)", 1, true), "4: the report names the same source")
  ap.auto:Click(); RunTimers()
  ok(shown() == "+10 your keystone", "4: Auto goes back to your keystone")
  ap.minus:Click(); RunTimers()
  ok(shown() == "+9 set by hand", "4: - too")

  -- Another dungeon picked by hand, and back: automatic again.
  ns96:SetManualDungeon("DenOfNalorakk", true); RunTimers()
  ok(shown() == "+? level unknown", "4: another dungeon doesn't get it: " .. shown())
  ap.plus:Click(); RunTimers()
  ok(shown() == "+11 set by hand", "4: from an unknown level, + starts at the assumed +10")
  ns96:SetManualDungeon("KingsRest", true); RunTimers()
  ok(shown() == "+10 your keystone", "4: going back to the first dungeon starts over: " .. shown())
  ns96:SetManualDungeon("DenOfNalorakk", true); RunTimers()
  ok(shown() == "+? level unknown", "4: and so does the second")
  -- No dungeon at all, then one.
  ns96:SetManualDungeon("NONE", true); RunTimers()
  ap.plus:Click(); RunTimers()
  ok(shown() == "+11 set by hand" and at("KingsRest") == "10 your keystone", "4: a level with no dungeon picked stays there")
  ns96:SetManualDungeon("AUTO", true); RunTimers()
  ok(at(nil) == "11 set by hand", "4: still no dungeon: kept")

  -- Listing. Set before listing the same dungeon: creating the listing clears it.
  ns96:SetManualDungeon("MurderRow", true); RunTimers()
  ns96:SetKeyLevel("MurderRow", 14, "live"); RunTimers()
  list("Murder Row (Mythic Keystone)")
  ok(ns96:GetEffectiveDungeon(true) == "MurderRow" and shown() == "+? level unknown", "4: a new listing clears it: " .. shown())
  -- Set while listed: an edit of the listing that keeps the dungeon keeps it (so does a roster change).
  ap.plus:Click(); ap.plus:Click(); RunTimers()
  list("Murder Row (Mythic Keystone)"); fire("GROUP_ROSTER_UPDATE")
  ok(shown() == "+12 set by hand", "4: editing the same listing keeps it: " .. shown())
  -- The window closed and opened again (the roster tracker lets go in between), with a dungeon event meanwhile.
  UI:Hide(); RunTimers()
  ok(not T.enabled and ns96.state.autoDungeon == nil, "4: nothing holds the roster now")
  ns96:Fire("DUNGEON_CHANGED")
  UI:Show("applicants"); RunTimers()
  ok(shown() == "+12 set by hand", "4: closing the window keeps it: " .. shown())
  list("Den of Nalorakk (Mythic Keystone)")
  ok(shown() == "+? level unknown", "4: listing another dungeon clears it")
  list("Murder Row (Mythic Keystone)")
  ok(shown() == "+? level unknown", "4: and listing the first one again doesn't bring it back")
  ap.plus:Click(); RunTimers()
  LISTING_INFO = { isMythicPlusActivity = false }
  list("Murder Row (Mythic)")
  LISTING_INFO = nil
  ok(shown() == "+? level unknown", "4: the same dungeon as another activity is another listing")
  ap.plus:Click(); RunTimers()
  ok(shown() == "+11 set by hand", "4: set again")
  ns96:SetManualDungeon("MurderRow", true); RunTimers()   -- the same dungeon, now picked by hand
  ok(shown() == "+11 set by hand", "4: picking the dungeon it's for keeps it")
  list(nil)
  ok(shown() == "+? level unknown", "4: ending the listing clears it")

  -- Detected: walking into the dungeon you set it for keeps it, leaving for another one drops it.
  ns96:SetKeyLevel("MurderRow", 13, "live")
  INSTANCE = { "Murder Row", "party" }; fire("ZONE_CHANGED_NEW_AREA")
  ok(ns96:GetEffectiveDungeon(true) == "MurderRow" and shown() == "+13 set by hand", "4: entering the same dungeon keeps it")
  INSTANCE = { "Den of Nalorakk", "party" }; fire("ZONE_CHANGED_NEW_AREA")
  ok(shown() == "+? level unknown", "4: entering another one drops it")
  INSTANCE = { "Murder Row", "party" }; fire("ZONE_CHANGED_NEW_AREA")
  ok(shown() == "+? level unknown", "4: for good")
  UI:Hide(); RunTimers()
  ns96:SetKeyLevel("MurderRow", 13, "live")
  INSTANCE = { "Den of Nalorakk", "party" }; fire("ZONE_CHANGED_NEW_AREA")
  INSTANCE = { "Murder Row", "party" }; fire("ZONE_CHANGED_NEW_AREA")
  ok(at("MurderRow") == "nil nil", "4: also with the window closed")
  UI:Show("applicants"); RunTimers()

  -- A key starts: the running level wins, and what was set by hand is gone for good.
  ns96:SetKeyLevel("MurderRow", 15, "live"); RunTimers()
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = 587, 8
  UI:Refresh()
  ok(shown() == "+8 the running key", "4: the running key's level wins at once: " .. shown())
  fire("CHALLENGE_MODE_START")
  ok(shown() == "+8 the running key" and not ap.minus:IsEnabled() and not ap.plus:IsEnabled()
    and ap.plus.tooltip:find("its own level counts", 1, true), "4: - and + are off while it runs, and say why")
  ok(ns96:SetKeyLevel("MurderRow", 20, "live") == false and at("MurderRow") == "8 the running key", "4: it can't be set over a running key")
  ns96:SetKeyLevel("KingsRest", 16, "dungeons")
  ok(at("KingsRest") == "10 your keystone", "4: a level for a place that is on another dungeon doesn't stick")
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = nil, nil
  fire("CHALLENGE_MODE_COMPLETED"); UI:Refresh()
  ok(shown() == "+? level unknown" and ap.plus:IsEnabled(), "4: after the key, still inside, the old hand-set level doesn't come back: " .. shown())
  INSTANCE = nil; fire("PLAYER_ENTERING_WORLD"); UI:Refresh()
  ok(at("MurderRow") == "nil nil", "4: nor outside")
  -- The game hides the running level: setting it by hand still works.
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, INSTANCE = 587, nil, { "Murder Row", "party" }
  fire("CHALLENGE_MODE_START")
  ok(shown() == "+? level unknown" and ap.plus:IsEnabled(), "4: a hidden running level is unknown")
  ap.plus:Click(); RunTimers()
  ok(shown() == "+11 set by hand", "4: and can be set by hand")
  ACTIVE_CHALLENGE, INSTANCE = nil, nil
  fire("ZONE_CHANGED_NEW_AREA")
  ok(at("MurderRow") == "nil nil", "4: until you leave the dungeon")

  -- The planner, the party and the Dungeon tab each keep the level set there.
  ns96.db.settings.compMode = "planner"
  ns96:SetManualDungeon("AUTO", true)
  UI:Show("composition"); RunTimers()
  local dk, place = UI:KeyLevelTarget()
  ok(dk == "KingsRest" and place == "planner", "4: Composition's level is for the planner's dungeon")
  UI:StepKeyLevel(1); RunTimers()
  ok(at("KingsRest") == "11 set by hand", "4: set in the planner")
  UI:SetPrimerPick("DenOfNalorakk"); UI:SetPrimerPick(nil); RunTimers()
  ok(at("KingsRest") == "11 set by hand", "4: reading about another dungeon on the Dungeon tab keeps it")
  UI:Show("dungeons"); UI:SetPrimerPick("DenOfNalorakk"); RunTimers()
  UI:StepKeyLevel(-1); RunTimers()
  ok(at("DenOfNalorakk") == "9 set by hand" and at("KingsRest") == "11 set by hand", "4: the Dungeon tab's level is its own")
  UI:SetPrimerPick("MurderRow"); RunTimers()
  UI:SetPrimerPick("DenOfNalorakk"); RunTimers()
  ok(at("DenOfNalorakk") == "nil nil" and at("KingsRest") == "11 set by hand", "4: it goes when the tab moves on")
  -- The same dungeon in two places: it holds while either is still on it.
  ns96:SetManualDungeon("KingsRest", true)
  ns96:SetKeyLevel("KingsRest", 12, "live")
  ns96:SetManualDungeon("MurderRow", false); RunTimers()
  ok(at("KingsRest") == "12 set by hand", "4: still the party's dungeon")
  ns96:SetManualDungeon("AUTO", true); RunTimers()
  ok(at("KingsRest") == "10 your keystone", "4: nobody is on it any more")
  -- A new keystone moves the planner to its dungeon.
  ns96:SetManualDungeon("AUTO", false); RunTimers()
  ns96:SetKeyLevel("KingsRest", 14, "planner")
  OWNED_KEY, OWNED_LEVEL = 586, 7; fire("BAG_UPDATE_DELAYED")
  ok(ns96:GetEffectiveDungeon(false) == "DenOfNalorakk" and at("KingsRest") == "nil nil" and at("DenOfNalorakk") == "7 your keystone",
    "4: a keystone for another dungeon drops the planner's level")
  -- Best key counts every dungeon at the level the rest of the window uses.
  ns96.db.currentComp = { 73, 257, 63, 71, 260 }
  ns96:SetKeyLevel("DenOfNalorakk", 13, "planner")
  UI:Show("composition"); RunTimers()
  local asked
  local rank = ns96.Analysis.RankDungeons
  ns96.Analysis.RankDungeons = function(self, m, s, f) asked = { f("DenOfNalorakk"), f("KingsRest") }; return rank(self, m, s, f) end
  UI:ShowBestKey(); RunTimers()
  ns96.Analysis.RankDungeons = rank
  ok(asked and asked[1] == 13 and asked[2] == nil and UI.bestKey.list.pool[1]:GetText():find("or the one you set", 1, true), "4: Best key uses the level you set")
  UI.bestKey:Hide()
  -- Limits, nonsense and a full reset.
  ns96:SetKeyLevel("DenOfNalorakk", 99, "planner")
  ok(at("DenOfNalorakk") == "30 set by hand" and ns96:SetKeyLevel("DenOfNalorakk", "x", "planner") == false, "4: capped at +30")
  ns96:SetKeyLevel("DenOfNalorakk", 0, "planner")
  ok(at("DenOfNalorakk") == "2 set by hand", "4: and at +2")
  ns96:ResetDB(); RunTimers()
  ok(at("DenOfNalorakk") == "7 your keystone", "4: /ens reset forgets it")
  UI:Hide(); RunTimers()
  ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, ACTIVE_KEY_AFFIXES, INSTANCE, CURRENT_AFFIXES = unpack(saved, 1, 10)
end

-- Proposal 5: an assignment changed by hand follows the player (GUID, else full name, else the
-- planner slot), not their place in the list.
do
  local saved = { ROSTER, LISTING, APPLICANTS, INSPECT_CACHE, OWNED_KEY, issecretvalue }
  local savedInGroup = IsInGroup
  EnsembleDB = nil
  LISTING, APPLICANTS, INSPECT_CACHE, OWNED_KEY = nil, {}, {}, nil
  local function P(guid, name, class, spec, role) INSPECT_CACHE[guid] = spec; return { guid = guid, name = name, class = class, spec = spec, role = role } end
  local me = P("G-me", "Me", "WARRIOR", 73, "TANK")
  local heal, bob = P("G-heal", "Hal", "PRIEST", 257, "HEALER"), P("G-bob", "Bob", "SHAMAN", 263, "DAMAGER")
  local cara, zed = P("G-cara", "Cara", "MAGE", 63, "DAMAGER"), P("G-zed", "Zed", "SHAMAN", 263, "DAMAGER")
  local dan, abe = P("G-dan", "Dan", "PRIEST", 258, "DAMAGER"), P("G-abe", "Abe", "SHAMAN", 263, "DAMAGER")
  ROSTER = { player = me, party1 = heal, party2 = bob, party3 = cara, party4 = zed }
  local ns5 = boot()
  local UI, T, AS, BC = ns5.UI, ns5.Tracker, ns5.Assignments, ns5.BossCards
  local HEX = "KR_HEX_VOLLEY"
  ns5.db.settings.compMode = "party"
  ns5:SetManualDungeon("KingsRest", true)
  UI:Show("plan"); T:Rescan(); RunTimers()
  local function party(p2, p3, p4)
    ROSTER = { player = me, party1 = heal, party2 = p2, party3 = p3, party4 = p4 }
    T:Rescan(); RunTimers()
  end
  local function row(id) return UI.cp.lastPlan.byReq[id or HEX] end
  local function names(k)
    local t = {}
    for _, w in ipairs(k or row().kickers) do t[#t + 1] = w.label end
    return table.concat(t, ",")
  end
  local function boss() local plan = BC:Plan("KingsRest"); return names(plan.byReq[HEX].kickers) .. (plan.byReq[HEX].manual and " (you)" or "") end
  -- The menu, as a click on the line opens it: pick exactly these players, in this order.
  local function pickKick(...)
    local want = { ... }
    local function item(name) for _, it in ipairs(UI:OpenAssignMenu(nil, row())) do if it.text:find(name, 1, true) and not it.header then return it end end end
    local first = item(want[1])
    if not first.selected then first.onClick(); RunTimers() end
    for _, n in ipairs({ "Me", "Hal", "Bob", "Cara", "Zed", "Dan", "Abe" }) do
      local it = n ~= want[1] and item(n)
      if it and it.selected then it.onClick(); RunTimers() end
    end
    for i = 2, #want do item(want[i]).onClick(); RunTimers() end
  end

  pickKick("Cara")
  ok(names() == "Cara" and row().manual, "5: the menu gives Hex Volley to Cara")
  party(dan, cara, zed)   -- Bob leaves, Dan joins: the list re-sorts
  ok(names() == "Cara" and row().manual, "5: still Cara's after the group changed: " .. names())
  ok(boss() == "Cara (you)", "5: and in the boss window: " .. boss())
  local essentials = table.concat(UI:EssentialChatLines(UI.cp.lastPlan, "KingsRest"), "\n")
  local everything = table.concat(UI:PlanChatLines(UI.cp.lastPlan, "KingsRest"), "\n")
  ok(essentials:find("KICK Hex Volley[^\n]*: Cara") and everything:find("Cara: KICK [^\n]*Hex Volley"), "5: both posts name Cara")

  -- Two players of the same spec.
  party(bob, cara, zed); AS:ClearOverrides(); RunTimers()
  pickKick("Zed")
  ok(names() == "Zed", "5: Zed, not Bob (both Enhancement)")
  party(abe, cara, zed)   -- Bob out, Abe in: another Enhancement Shaman, sorted first
  ok(names() == "Zed" and boss() == "Zed (you)", "5: still Zed with a new player of the same spec: " .. names())
  party(abe, cara, bob)
  ok(not row().manual and boss():find("(you)", 1, true) == nil, "5: Zed left: automatic, nobody inherits it: " .. names())
  ok(UI.pl.list.pool[1] and not (function() for i = 1, UI.pl.list.used do if (UI.pl.list.pool[i]:GetText() or ""):find("Reset all assignments", 1, true) then return true end end end)(),
    "5: nothing to reset while no edit counts")
  party(abe, cara, zed)
  ok(names() == "Zed" and row().manual, "5: Zed is back: it counts again")
  -- The boss window names who is here now, also when only the player changed, not the spec.
  AS:ClearOverrides(); RunTimers()
  party(abe, cara, dan)
  ok(BC:Plan("KingsRest").labels[3] == "Abe", "5: Abe's place in the plan")
  party(bob, cara, dan)   -- the same place, the same spec
  ok(BC:Plan("KingsRest").labels[3] == "Bob", "5: the boss window's plan never keeps the name of someone who left: " .. tostring(BC:Plan("KingsRest").labels[3]))

  -- The game hides both Shamans' names but not their GUIDs: still Zed.
  party(bob, cara, zed)
  pickKick("Zed")
  issecretvalue = function(v) return v == "Bob" or v == "Zed" end
  party(abe, bob, zed)
  local hidden = UI.cp.lastAnalysis.members[row().kickers[1].index]
  ok(row().manual and hidden.guid == "G-zed" and hidden.full == nil, "5: found by GUID when the name is hidden")
  issecretvalue = saved[6]
  AS:ClearOverrides(); RunTimers()

  -- A rotation keeps its order; a spec change ends it; a menu opened before a change still means the player it named.
  party(bob, cara, zed)
  pickKick("Zed", "Cara")
  ok(names() == "Zed,Cara", "5: a rotation in the order picked: " .. names())
  party(dan, cara, zed)
  ok(names() == "Zed,Cara", "5: the order holds")
  local function respec(spec)
    zed.spec = spec; INSPECT_CACHE["G-zed"] = spec
    for _, fr in ipairs(ALLFRAMES) do if fr._events.PLAYER_SPECIALIZATION_CHANGED then fr._scripts.OnEvent(fr, "PLAYER_SPECIALIZATION_CHANGED", "party4") end end
    RunTimers(); T:Rescan(); RunTimers()
  end
  respec(262)
  ok(not row().manual, "5: Zed changed spec: automatic again")
  respec(263)
  AS:ClearOverrides()
  party(bob, cara, zed)
  local menu = UI:OpenAssignMenu(nil, row())
  local caraItem
  for _, it in ipairs(menu) do if it.text:find("Cara", 1, true) and not it.header then caraItem = it end end
  local was = caraItem.selected
  party(dan, cara, zed)
  caraItem.onClick(); RunTimers()
  local has = names():find("Cara", 1, true) ~= nil
  ok(AS:OverrideCount() == 1 and (has == not was or not row().manual) and not names():find("Dan", 1, true), "5: a menu still open while the group changes moves Cara, nobody else: " .. names())

  -- A spec that wasn't read yet when it was changed isn't a spec change.
  AS:ClearOverrides()
  local mem = { { specID = 73, guid = "a" }, { specID = 257, guid = "b" }, { classFile = "SHAMAN", role = "DAMAGER", guid = "c" }, { specID = 63, guid = "d" } }
  local function plan(m) return AS:Build(ns5.Analysis:Analyze(m, "KingsRest", ns5.db.settings)).byReq[HEX] end
  AS:SetOverride(ns5.Analysis:Analyze(mem, "KingsRest", ns5.db.settings), HEX, "kick", { 3 })
  mem[3] = { specID = 263, guid = "c" }
  ok(plan(mem).manual, "5: the spec arrives after the edit: it stays")
  mem[3] = { specID = 262, guid = "c" }
  ok(not plan(mem).manual, "5: a real spec change after that ends it")

  -- No GUID: the full name; neither: the only one of that spec, never a guess between two.
  AS:ClearOverrides()
  local a, b, c = { specID = 263, guid = "x", full = "Ann-Realm" }, { specID = 263, guid = "y", full = "Ben-Realm" }, { specID = 63, guid = "z", full = "Cy-Realm" }
  local tank = { specID = 73, guid = "t", isPlayer = true }
  local r1 = ns5.Analysis:Analyze({ tank, a, b, c }, "KingsRest", ns5.db.settings)
  AS:SetOverride(r1, HEX, "kick", { 3 })
  local pb = plan({ tank, { specID = 263, full = "ben-Realm" }, { specID = 263, full = "Ann-Realm" }, c })
  ok(pb.manual and pb.kickers[1].index == 2, "5: found by full name when the game hides the GUID")
  ok(not plan({ tank, { specID = 263 }, { specID = 263 }, c }).manual, "5: both hidden: not guessed")
  AS:SetOverride(r1, HEX, "kick", { 4 })
  local pc = plan({ tank, { specID = 63 }, { specID = 263 }, { specID = 263 } })
  ok(pc.manual and pc.kickers[1].index == 2, "5: hidden, but the only Fire Mage: still theirs")

  -- Planner and party keep their own.
  AS:ClearOverrides()
  party(bob, cara, zed)
  pickKick("Zed")
  ns5.db.currentComp = { 73, 257, 263, 63, 263 }
  ns5:SetManualDungeon("KingsRest", false)
  UI:SetCompMode("planner"); UI:SetTab("plan"); RunTimers()
  ok(not row().manual, "5: the party's edit doesn't land on the planner's slots")
  local second
  for _, it in ipairs(UI:OpenAssignMenu(nil, row())) do if it.text:find("Enhancement Shaman (2)", 1, true) then second = it end end
  if not second.selected then second.onClick(); RunTimers() end
  for _ = 1, 3 do for _, it in ipairs(UI:OpenAssignMenu(nil, row())) do if it.selected and not it.text:find("(2)", 1, true) then it.onClick(); RunTimers(); break end end end
  ok(row().manual and row().kickers[1].index == 5 and #row().kickers == 1, "5: the planner's second Shaman, slot 5")
  ns5.db.currentComp[3] = 0; UI:Refresh()   -- the first Shaman's slot is cleared: slot 5 is now fourth in the list
  ok(row().manual and row().kickers[1].index == 4, "5: still slot 5's when a slot above it empties")
  ns5.db.currentComp[3] = 263; UI:Refresh()
  ok(row().kickers[1].index == 5, "5: and when it fills again")
  UI:SetCompMode("party"); UI:SetTab("plan"); T:Rescan(); RunTimers()
  ok(names() == "Zed" and row().manual, "5: back on the party, its own edit is still there: " .. names())
  -- Reset on one side leaves the other.
  AS:ClearOverrides(UI.cp.lastAnalysis); RunTimers()
  ok(not row().manual and AS:OverrideCount() == 1, "5: Reset on the party keeps the planner's")
  -- Back to automatic, from the menu.
  UI:SetCompMode("planner"); UI:SetTab("plan"); RunTimers()
  local items = UI:OpenAssignMenu(nil, row())
  ok(items[#items].text == "Back to automatic", "5: offered where the edit counts")
  items[#items].onClick(); RunTimers()
  ok(not row().manual and AS:OverrideCount() == 0, "5: and it goes back")

  -- A saved player in a planner slot: by name, across slots, and into the party when they join.
  ns5.db.currentPeople = { false, false, false, { full = "Cara-Realm", spec = 63 }, false }
  UI:Refresh()
  AS:SetOverride(UI.cp.lastAnalysis, HEX, "kick", { 4 }); RunTimers()
  ns5.db.currentComp, ns5.db.currentPeople = { 73, 257, 63, 263, 263 }, { false, false, { full = "Cara-Realm", spec = 63 }, false, false }
  UI:Refresh()
  ok(row().manual and row().kickers[1].index == 3, "5: a saved player moved to another slot keeps it")
  ns5.db.currentPeople[3] = false; UI:Refresh()
  ok(not row().manual, "5: another Fire Mage in that slot doesn't get it")
  ns5.db.currentComp, ns5.db.currentPeople = { 73, 257, 263, 63, 263 }, { false, false, false, false, false }
  UI:Refresh()
  ok(not row().manual, "5: not in the slot it was made in either, without Cara")
  UI:SetCompMode("party"); UI:SetTab("plan"); T:Rescan(); RunTimers()
  ok(names() == "Cara" and row().manual, "5: planned for Cara, and Cara is in the party: " .. names())
  items = UI:OpenAssignMenu(nil, row())
  items[#items].onClick(); RunTimers()
  ok(not row().manual, "5: Back to automatic works there too")

  -- Copy party: the edits come along, on the slots the players went to.
  pickKick("Zed")
  UI:CopyLiveToBuilder(); UI:SetTab("plan"); RunTimers()
  local zedSlot = row().kickers[1].index
  ok(ns5.state.mode == "builder" and row().manual and #row().kickers == 1 and ns5.db.currentComp[zedSlot] == 263
    and zedSlot == 5, "5: Copy party takes the edit to Zed's slot")
  ns5:ResetDB(); RunTimers()
  ok(AS:OverrideCount() == 0, "5: /ens reset drops both")

  -- Dispels work the same way.
  ns5.db.settings.compMode = "party"
  ns5.db.settings.view.plan = "everything"
  ns5:SetManualDungeon("KingsRest", true)
  UI:Show("plan"); party(bob, cara, zed)
  local did, pick
  for _, d in ipairs(UI.cp.lastPlan.dispels) do
    if d.primary and d.backup and (d.primary.label == "Bob" or d.primary.label == "Zed" or d.backup.label == "Bob" or d.backup.label == "Zed") then did, pick = d.req.id, d.backup; break end
  end
  ok(did ~= nil, "5: a dispel with a Shaman on it")
  AS:SetOverride(UI.cp.lastAnalysis, did, "dispel", { pick.index }); RunTimers()
  ok(row(did).primary.label == pick.label, "5: the backup takes the dispel")
  if pick.label == "Zed" then party(abe, cara, zed) else party(abe, cara, pick.label == "Bob" and bob or zed) end
  ok(row(did).manual and row(did).primary.label == pick.label, "5: and keeps it when the list re-sorts: " .. tostring(row(did).primary.label))
  UI:Hide(); RunTimers()
  ROSTER, LISTING, APPLICANTS, INSPECT_CACHE, OWNED_KEY, issecretvalue = unpack(saved, 1, 6)
  IsInGroup = savedInGroup
end

-- Fix 9a: your own keystone changing level (the same dungeon) redraws everything that shows it; so
-- does one for another dungeon, a depleted one, none at all, and a key that starts or ends.
do
  local saved = { ROSTER, LISTING, OWNED_KEY, OWNED_LEVEL, ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, INSTANCE, CURRENT_AFFIXES }
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, INSTANCE, ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, CURRENT_AFFIXES = nil, nil, nil, nil, {}
  OWNED_KEY, OWNED_LEVEL = 249, 10   -- Kings' Rest +10
  local ns9 = boot()
  local UI, BW = ns9.UI, ns9.BossWindow
  ns9.db.settings.bossWindow.autoOpen = false
  ns9.db.settings.compMode = "planner"
  ns9.db.currentComp = { 73, 257, 63, 71, 260 }
  local redraws = 0
  ns9:On("DUNGEON_CHANGED", function() redraws = redraws + 1 end)
  local function fire(ev)
    for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev) end end
    RunTimers()
  end
  local function key(map, level) OWNED_KEY, OWNED_LEVEL = map, level; fire("BAG_UPDATE_DELAYED") end
  local function listText(L) local t = {} for i = 1, L.used do t[#t + 1] = L.pool[i]:GetText() or "" end return table.concat(t, "\n") end
  fire("PLAYER_ENTERING_WORLD")
  UI:Show("composition"); RunTimers()
  local function note() return UI.cp.key.level:GetText() .. " " .. UI.cp.key.note:GetText() .. " / " .. UI.cp.dungeonBtn.tooltip end
  ok(note() == "+10 your keystone / Auto: your keystone (+10).", "9a: +10 to start with: " .. note())
  key(249, 11)
  ok(note() == "+11 your keystone / Auto: your keystone (+11).", "9a: a level up redraws Composition: " .. note())
  redraws = 0
  key(249, 11); key(249, 11)
  ok(redraws == 0, "9a: other bag changes redraw nothing")
  key(249, 9)
  ok(note() == "+9 your keystone / Auto: your keystone (+9).", "9a: so does a depleted key: " .. note())
  UI:ShowBestKey(); RunTimers()
  key(249, 12)
  ok(listText(UI.bestKey.list):find("your key +12", 1, true), "9a: and Best key while it's open")
  UI.bestKey:Hide()
  -- The Dungeon tab and the Applicants tab.
  UI:Show("dungeons"); RunTimers()
  key(249, 13)
  ok(UI.pp.key.level:GetText() == "+13" and UI.pp.dungeonBtn.tooltip:find("+13", 1, true), "9a: the Dungeon tab's level: " .. tostring(UI.pp.dungeonBtn.tooltip))
  ns9:SetManualDungeon("KingsRest", true)
  UI:Show("applicants"); RunTimers()
  key(249, 14)
  ok(UI.ap.level:GetText() == "+14" and UI.ap.levelNote:GetText() == "your keystone", "9a: the Applicants tab: " .. UI.ap.level:GetText())
  -- A level set by hand stays; Auto shows the new one.
  UI.ap.plus:Click(); RunTimers()
  key(249, 16)
  ok(UI.ap.level:GetText() == "+15" and UI.ap.levelNote:GetText() == "set by hand", "9a: a level set by hand stays: " .. UI.ap.level:GetText())
  UI.ap.auto:Click(); RunTimers()
  ok(UI.ap.level:GetText() == "+16", "9a: Auto goes to the new level")
  -- A key that starts and ends: the note says whose level it is, without touching anything.
  -- (History off: while it records a key, it re-reads the roster, which redraws this tab too.)
  ns9.db.settings.history = false
  INSTANCE = { "Kings' Rest", "party" }; fire("PLAYER_ENTERING_WORLD")
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = 249, 8; fire("CHALLENGE_MODE_START")
  ok(UI.ap.level:GetText() == "+8" and UI.ap.levelNote:GetText() == "the running key", "9a: a key that starts: " .. UI.ap.levelNote:GetText())
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = nil, nil; fire("CHALLENGE_MODE_RESET")
  ok(UI.ap.level:GetText() == "+16" and UI.ap.levelNote:GetText() == "your keystone", "9a: and one that is reset: " .. UI.ap.levelNote:GetText())
  INSTANCE = nil; fire("PLAYER_ENTERING_WORLD")
  -- Auto-fill's bar follows the level.
  local FG = ns9.FillGroup
  local checks, real = 0, FG.CheckAutoFill
  FG.CheckAutoFill = function(...) checks = checks + 1; return real(...) end
  key(249, 17)
  ok(checks == 0, "9a: Auto-fill off: nothing to check")
  FG.armed = true
  key(249, 18)
  ok(checks > 0, "9a: Auto-fill on: the group is checked at the new level")
  FG.armed, FG.CheckAutoFill = false, real

  -- Another dungeon: the planner follows it again, with its level; the boss window too.
  UI:Show("composition"); RunTimers()
  BW.view = {}
  BW:Show(); RunTimers()
  ok(BW:Current() == "KingsRest", "9a: the boss window opens on your key's dungeon")
  local before = BW.title:GetText()
  ns9:SetManualDungeon("MurderRow", false); RunTimers()
  key(586, 7)
  ok(ns9:GetDungeonPick(false) == "AUTO" and ns9:GetEffectiveDungeon(false) == "DenOfNalorakk" and note() == "+7 your keystone / Auto: your keystone (+7).",
    "9a: a keystone for another dungeon is followed: " .. note())
  local first = ns9.BossCards:Bosses("DenOfNalorakk")[ns9.BossCards:Order("DenOfNalorakk")[1]].name
  ok(BW.title:GetText() ~= before and BW.title:GetText():find(first, 1, true), "9a: the boss window turns to it: " .. BW.title:GetText())
  BW:Hide()
  -- No keystone at all, and one again.
  ns9:SetKeyLevel("DenOfNalorakk", 12, "planner")
  key(nil, nil)
  ok(note() == "+? pick a dungeon / No keystone found; pick a dungeon." and ns9:GetEffectiveDungeon(false) == nil, "9a: no keystone any more: " .. note())
  key(586, 7)
  ok(note() == "+7 your keystone / Auto: your keystone (+7)." and ns9:KeyLevel("DenOfNalorakk") == 7, "9a: and one again")
  -- A pick made by hand holds through a level change and a lost key.
  ns9:SetManualDungeon("MurderRow", false); RunTimers()
  key(586, 8); key(nil, nil); key(586, 6)
  ok(ns9:GetEffectiveDungeon(false) == "MurderRow", "9a: a dungeon picked by hand holds while your key is for the same one")
  UI:Hide(); RunTimers()
  ROSTER, LISTING, OWNED_KEY, OWNED_LEVEL, ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, INSTANCE, CURRENT_AFFIXES = unpack(saved, 1, 8)
end

-- API-1: a dungeon picked by hand in a group holds while the detected one stays the same, also when
-- the roster tracker stopped in between (another tab, the window closed); so does its key level.
do
  local saved = { ROSTER, LISTING, OWNED_KEY, OWNED_LEVEL, INSTANCE, INSPECT_CACHE, CURRENT_AFFIXES }
  EnsembleDB = nil
  ROSTER = { player = { guid = "P1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" },
    party1 = { guid = "P2", name = "Ann", class = "WARRIOR", spec = 73, role = "TANK" } }
  INSPECT_CACHE, LISTING, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = { P2 = 73 }, nil, nil, nil, {}
  INSTANCE = { "Kings' Rest", "party" }
  local nsA = boot()
  local UI, T = nsA.UI, nsA.Tracker
  nsA.db.settings.bossWindow.autoOpen = false
  nsA.db.settings.compMode = "party"
  local function fire(ev)
    for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev) end end
    RunTimers()
  end
  local function now() return tostring((nsA:GetEffectiveDungeon(true))) .. " " .. tostring((nsA:KeyLevel("RubyLifePools"))) end
  local function list(name) LISTING = name; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE") end
  local function zone(name) INSTANCE = name and { name, "party" } or nil; fire("ZONE_CHANGED_NEW_AREA") end
  local function pick() nsA:SetManualDungeon("RubyLifePools", true); nsA:SetKeyLevel("RubyLifePools", 14, "live"); RunTimers() end
  fire("PLAYER_ENTERING_WORLD")
  UI:Show("composition"); RunTimers()
  ok(now() == "KingsRest nil", "API-1: the dungeon you're in: " .. now())
  pick()
  UI:SetTab("history"); RunTimers()
  ok(not T.enabled and nsA.state.autoDungeon == nil and nsA.state.autoSource == nil, "API-1: nothing holds the roster on History")
  UI:SetTab("composition"); RunTimers()
  ok(now() == "RubyLifePools 14", "API-1: back from another tab: " .. now())
  UI:Hide(); RunTimers()
  UI:Show("applicants"); RunTimers()
  ok(now() == "RubyLifePools 14" and UI.ap.level:GetText() == "+14", "API-1: the window closed and opened: " .. now())
  -- Stepping out and back in isn't another dungeon.
  zone(nil); zone("Kings' Rest")
  ok(now() == "RubyLifePools 14", "API-1: out and back into the same dungeon: " .. now())
  zone("Murder Row")
  ok(now() == "MurderRow nil" and nsA:GetDungeonPick(true) == "AUTO", "API-1: another dungeon drops both: " .. now())
  -- The change happens while the window is closed: seen when it opens.
  pick()
  UI:Hide(); RunTimers()
  zone("Den of Nalorakk")
  UI:Show("composition"); RunTimers()
  ok(now() == "DenOfNalorakk nil", "API-1: another dungeon while the window was closed: " .. now())
  -- Picked with nothing detected: the first dungeon found is a change.
  zone(nil); pick()
  UI:SetTab("history"); UI:SetTab("composition"); RunTimers()
  ok(now() == "RubyLifePools 14", "API-1: nothing detected, a tab switch: " .. now())
  zone("Den of Nalorakk")
  ok(now() == "DenOfNalorakk nil", "API-1: then a dungeon is found: " .. now())
  -- A listing counts the same way; "no dungeon" is a pick too.
  pick()
  list("Murder Row (Mythic Keystone)")
  ok(now() == "MurderRow nil", "API-1: your listing for another dungeon: " .. now())
  nsA:SetManualDungeon("NONE", true); RunTimers()
  UI:SetTab("history"); UI:SetTab("composition"); RunTimers()
  ok(nsA:GetDungeonPick(true) == "NONE" and nsA:GetEffectiveDungeon(true) == nil, "API-1: No dungeon holds too")
  list(nil)
  ok(nsA:GetEffectiveDungeon(true) == "DenOfNalorakk", "API-1: the listing ends inside another dungeon: that one counts")
  UI:Hide(); RunTimers()
  ROSTER, LISTING, OWNED_KEY, OWNED_LEVEL, INSTANCE, INSPECT_CACHE, CURRENT_AFFIXES = unpack(saved, 1, 7)
end

-- 97. Applicants: steady list and compare
do
  EnsembleDB = nil
  local OVER = nil   -- the frame the mouse is over
  local function under(f)
    f.IsVisible = function(self) return self:IsShown() and true or false end
    f.IsMouseOver = function(self) return OVER == self end
  end
  local function person(name, class, role, spec, score) return { { name = name, class = class, role = role, spec = spec, score = score, ilvl = 320 } } end
  local function crowd()
    return {
      [1] = person("Anvil", "ROGUE", "DAMAGER", 259, 2000),
      [2] = person("Birch", "SHAMAN", "DAMAGER", 262, 2600),
      [3] = person("Cedar", "PALADIN", "HEALER", 65, 2900),
      [4] = person("Delta", "DEATHKNIGHT", "TANK", 250, 2300),   -- no open tank slot: Poor
    }
  end
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, APPLICANT_STATUS, APPLICANTS = "Den of Nalorakk (Mythic Keystone)", {}, crowd()
  local invited = {}
  local oldInvite = C_LFGList.InviteApplicant
  C_LFGList.InviteApplicant = function(id) invited[#invited + 1] = id end
  local n = boot()
  local UI, T = n.UI, n.Tracker
  n.state.keyLevelOverride = 10
  local view = n.db.settings.applicantView
  NOW = 5000
  UI:Show("applicants"); RunTimers()
  local ap, cp = UI.ap, UI.cp
  under(ap.area); under(cp.appPanel); under(cp.sideList.sf)
  -- A change in the Group Finder, as the addon hears it (rescan, then every open list redraws).
  local function change(fn) fn(); T:Rescan(); RunTimers() end
  -- The mouse leaves; the watch runs before and after the short delay.
  local function leave() OVER = nil; TickAll(); RunTimers(); NOW = NOW + 1; TickAll(); RunTimers() end
  local NAMES = { "Anvil", "Birch", "Cedar", "Delta", "Ember", "Flint", "Grove" }
  local function who(text) for _, x in ipairs(NAMES) do if tostring(text):find(x, 1, true) then return x end end return "?" end
  local function cards()
    local t = {}
    for _, c in ipairs(ap.cards) do if c:IsShown() then t[#t + 1] = who(c.name:GetText()) end end
    return table.concat(t, " ")
  end
  local function card(name) for _, c in ipairs(ap.cards) do if c:IsShown() and who(c.name:GetText()) == name then return c end end end
  local function tag(c) return c.chip:IsShown() and c.chip.text:GetText() or "" end

  -- (a) The Applicants tab. Sorted by M+ rating, so the order is known.
  view.sort = "rating"; UI:Refresh()
  ok(cards() == "Cedar Birch Delta Anvil", "97: highest rating first (" .. cards() .. ")")
  ok(ap.count:IsShown() and ap.count:GetText() == "4 applicants  -  highest M+ rating first", "97: the line over the cards says how many and in what order")
  local contentH, sfTop = ap.content:GetHeight(), ap.sf._point
  local function topOf() for _, p in ipairs(rawget(ap.sf, "_points")) do if p[1] == "TOPLEFT" then return p[3] end end end
  local sfY = topOf()
  OVER = ap.area
  UI:Refresh()
  change(function() APPLICANTS[5] = person("Ember", "PRIEST", "HEALER", 257, 3400); APPLICANTS[6] = person("Flint", "HUNTER", "DAMAGER", 253, 3300) end)
  ok(cards() == "Cedar Birch Delta Anvil", "97: mouse over the cards: two better applicants don't move one (" .. cards() .. ")")
  ok(ap.new:IsShown() and ap.new.text:GetText():find("+ 2 new applicants", 1, true) == 1 and ap.new.glow:IsShown() and not ap.count:IsShown(),
    "97: they wait behind a clear line at the top")
  ok(ap.new.tooltip:find("holds still", 1, true) and topOf() == sfY and ap.content:GetHeight() == contentH, "97: that line takes no room from the cards, and the scroll height stays")
  -- Someone leaves: the place stays, marked, and nothing on it invites.
  change(function() APPLICANTS[2] = nil end)
  local gone = card("Birch")
  ok(cards() == "Cedar Birch Delta Anvil" and tag(gone) == "GONE" and gone:GetAlpha() < 1 and gone.headline:GetText():find("No longer applying.", 1, true),
    "97: an applicant who left keeps the place, marked GONE")
  ok(not gone.inv:IsEnabled() and gone.inv.tooltip == "No longer applying." and not gone.cmp:IsEnabled(), "97: their Invite and Compare can't be clicked")
  gone.inv:Click(); gone.cmp:Click(); RunTimers()
  ok(#invited == 0 and #ap.compare == 0, "97: and a click on them does nothing")
  gone:Click(); RunTimers()
  local function detail() local t = {} for i = 1, ap.detail.used do t[#t + 1] = tostring(ap.detail.pool[i]:GetText()) end return table.concat(t, "\n") end
  ok(detail():find("Birch", 1, true) and detail():find("No longer applying.", 1, true) and not detail():find("Group after", 1, true),
    "97: their card on the right says they left")
  -- Ratings and texts of the held cards follow the live data.
  change(function() APPLICANTS[4][1].score = 3900 end)
  ok(cards() == "Cedar Birch Delta Anvil" and card("Delta").sub:GetText():find("3900", 1, true), "97: a held card's own numbers still update")
  -- Invite while the order is held: the player on the card, once.
  card("Anvil").inv:Click(); RunTimers()
  ok(#invited == 1 and invited[1] == 1, "97: Invite on a held card invites the player on it")
  change(function() APPLICANT_STATUS[1] = "invited" end)
  ok(card("Anvil").inv.text:GetText() == "Invited" and not card("Anvil").inv:IsEnabled() and cards() == "Cedar Birch Delta Anvil", "97: the card says Invited, in its place")
  -- Still held a moment after the mouse left, then in order.
  OVER = nil; TickAll(); RunTimers()
  ok(cards() == "Cedar Birch Delta Anvil", "97: the mouse just left: not yet")
  NOW = NOW + 1; TickAll(); RunTimers()
  ok(cards() == "Delta Ember Flint Cedar Anvil", "97: shortly after, the list is in order again, without the one who left (" .. cards() .. ")")
  ok(not ap.new:IsShown() and ap.count:GetText() == "5 applicants  -  highest M+ rating first" and tag(ap.cards[1]) ~= "GONE" and ap.cards[1]:GetAlpha() == 1, "97: and the line is back")
  ok(ap.steady.ticker == nil, "97: nothing is watched when nothing waits")

  -- A redraw never hides a card that stays: that would drop a click in progress.
  local hides = 0
  local c1 = ap.cards[1]
  c1.Hide = function(self) hides = hides + 1; self._shown = false end
  UI:Refresh()
  ok(hides == 0 and c1:IsShown(), "97: a refresh doesn't hide and show the cards")
  c1.Hide = nil

  -- (b) At once on the player's own choice, or on "+ 1 new".
  OVER = ap.area; UI:Refresh()
  change(function() APPLICANTS[7] = person("Grove", "DRUID", "DAMAGER", 102, 3950) end)
  ok(cards() == "Delta Ember Flint Cedar Anvil" and ap.new.text:GetText():find("+ 1 new applicant|", 1, true) == 1, "97: one more waits")
  ap.sf:SetVerticalScroll(60)
  ap.new:Click(); RunTimers()
  ok(cards() == "Grove Delta Ember Flint Cedar Anvil" and ap.sf:GetVerticalScroll() == 0 and not ap.new:IsShown(), "97: a click on the line sorts at once and goes to the top")
  change(function() APPLICANTS[7][1].score = 1000 end)
  ok(cards() == "Grove Delta Ember Flint Cedar Anvil" and ap.count:GetText():find("sorts again when your mouse leaves", 1, true), "97: then it holds still again, and says so")
  ap.sortBtns.ilvl:Click(); RunTimers(); ap.sortBtns.rating:Click(); RunTimers()
  ok(cards() == "Delta Ember Flint Cedar Anvil Grove", "97: a new sort applies at once (" .. cards() .. ")")
  change(function() APPLICANTS[7][1].score = 3950 end)
  view.hidePoor = true; UI:Refresh()
  ok(cards():find("^Grove") and not cards():find("Delta"), "97: Hide Poor applies at once")
  ok(ap.count:GetText():find("3 applicants, 3 Poor hidden", 1, true), "97: and the line counts who it hides (" .. ap.count:GetText() .. ")")
  view.hidePoor = false; UI:Refresh()
  change(function() APPLICANTS[7][1].score = 1000 end)
  UI:StepKeyLevel(1); RunTimers()
  ok(cards():find("Grove$"), "97: another key level applies at once")
  -- (c) Leaving the tab, the window or the listing starts over (the Group Finder or Auto-fill can
  -- keep the applicants live meanwhile, so nothing else clears the order).
  T:Acquire("test97")
  change(function() APPLICANTS[7][1].score = 3950 end)
  ok(cards():find("Grove$"), "97: held once more")
  UI:SetTab("dungeons"); RunTimers(); UI:SetTab("applicants"); RunTimers()
  ok(cards():find("^Grove"), "97: back on the tab with the mouse there: its own order")
  change(function() APPLICANTS[7][1].score = 1000 end)
  UI:Hide(); RunTimers(); UI:Show(); RunTimers()
  ok(cards():find("Grove$"), "97: the window closed under the mouse and opened again: its own order")
  change(function() APPLICANTS[3] = nil; APPLICANTS[4] = nil end)
  ok(cards():find("Cedar") and cards():find("Delta") and tag(card("Cedar")) == "GONE", "97: two left")
  change(function() LISTING, APPLICANTS = nil, {} end)
  ok(cards() == "" and ap.idle:IsShown() and ap.idle.text:GetText():find("not hosting", 1, true) and not ap.new:IsShown() and not ap.strip:IsShown(),
    "97: the listing ended: no card is left to click")
  T:Release("test97")
  -- (d) Joined, turned down, timed out; and a click that comes too late.
  change(function() LISTING, APPLICANTS, APPLICANT_STATUS = "Den of Nalorakk (Mythic Keystone)", crowd(), {} end)
  OVER = ap.area; UI:Refresh()
  local before = cards()
  change(function() APPLICANT_STATUS = { [1] = "inviteaccepted", [2] = "invitedeclined", [3] = "timedout" } end)
  ok(cards() == before and tag(card("Anvil")) == "JOINED" and card("Anvil").headline:GetText():find("Joined your group.", 1, true), "97: who joined says JOINED")
  ok(tag(card("Birch")) == "GONE" and card("Birch").headline:GetText():find("They turned down the invite.", 1, true)
    and card("Cedar").headline:GetText():find("Their application timed out.", 1, true), "97: the reason, when the game says it")
  APPLICANT_STATUS[4] = nil
  change(function() APPLICANT_STATUS = {}; APPLICANTS[2] = person("Birch", "SHAMAN", "DAMAGER", 262, 2600) end)
  leave()
  invited = {}
  local c = card("Birch")
  APPLICANTS[2] = nil           -- left this moment; the card hasn't heard yet
  PRINTED = ""
  c.inv:Click()
  ok(#invited == 0 and PRINTED:find("no longer applying", 1, true), "97: a click on someone who just left invites nobody and says why")
  RunTimers()
  ok(not card("Birch"), "97: and the list catches up")
  -- With Hide Poor on, one who turns Poor under the mouse isn't pulled away or counted as hidden.
  change(function() APPLICANTS = crowd() end)
  view.hidePoor = true; UI:Refresh()
  OVER = ap.area; UI:Refresh()

  ok(card("Cedar") and not card("Delta") and ap.count:GetText():find("2 applicants, 2 Poor hidden", 1, true), "97: the tank is hidden (" .. ap.count:GetText() .. ")")
  change(function() ROSTER.party1 = { guid = "H", name = "Healy", class = "PRIEST", spec = 257, role = "HEALER" } end)
  ok(card("Cedar") and card("Cedar").badge:GetText():find("POOR", 1, true) and cards() == "Cedar Birch" and ap.new:IsShown(),
    "97: a healer joined: the healer on the list turns Poor in place, and one who is no longer Poor waits")
  leave()
  ok(not card("Cedar") and cards() == "Birch Anvil" and ap.count:GetText():find("2 applicants, 2 Poor hidden", 1, true), "97: and is hidden once the mouse left (" .. ap.count:GetText() .. ")")
  ROSTER.party1 = nil; view.hidePoor = false; view.sort = "fit"
  change(function() APPLICANTS = crowd() end)

  -- (e) The rows under Composition's slots.
  n.db.settings.compApplicants = "panel"
  UI:SetTab("composition"); RunTimers()
  local f = cp.appPanel
  local function rows()
    local t = {}
    for _, r in ipairs(f.rows) do if r:IsShown() then t[#t + 1] = who(r.name:GetText()) end end
    return table.concat(t, " ")
  end
  local function row(name) for _, r in ipairs(f.rows) do if r:IsShown() and who(r.name:GetText()) == name then return r end end end
  ok(f:IsShown() and rows() ~= "" and f.title:IsShown() and not f.new:IsShown(), "97: Composition: the applicants under the slots (" .. rows() .. ")")
  local held, stripH = rows(), cp.sumPanel:GetHeight()
  OVER = f; UI:Refresh()
  change(function() APPLICANTS[5] = person("Ember", "PRIEST", "HEALER", 257, 3400); APPLICANTS[6] = person("Flint", "HUNTER", "DAMAGER", 253, 3300); APPLICANTS[2] = nil end)
  ok(rows() == held, "97: Composition: mouse over the rows: the same order (" .. rows() .. ", was " .. held .. ")")
  ok(f.new:IsShown() and f.new.text:GetText():find("+ 2 new", 1, true) == 1 and not f.title:IsShown(), "97: Composition: + 2 new in the title's place")
  ok(row("Birch").tag:GetText():find("GONE", 1, true) and not row("Birch").inv:IsEnabled(), "97: Composition: the one who left is marked")
  invited = {}
  row("Birch").inv:Click(); row("Birch"):Click(); RunTimers()
  ok(#invited == 0 and cp.preview == nil, "97: Composition: no invite and no preview from that row")
  row("Cedar").inv:Click()
  ok(#invited == 1 and invited[1] == 3, "97: Composition: Invite is for the player on the row")
  n.db.settings.view.composition = "essentials"; UI:Refresh()
  n.db.settings.view.composition = "everything"; UI:Refresh()
  ok(cp.chipRows > 0 and cp.chipBar:GetHeight() > 0, "97: Composition: Everything picked just after the mouse left: the chips have their line")
  stripH = cp.sumPanel:GetHeight()
  cp.chipRows = 9; UI:Refresh()
  ok(cp.chipRows == 9 and cp.steady.pending, "97: Composition: the line of chips above keeps its height meanwhile")
  leave()
  ok(rows() ~= held and not rows():find("Birch") and rows():find("Flint") and f.title:IsShown() and cp.chipRows ~= 9, "97: Composition: in order once the mouse left (" .. rows() .. ")")
  ok(cp.sumPanel:GetHeight() == stripH, "97: Composition: and the chips have their own height again")
  -- List view: the same list, in the suggestions' place.
  n.db.settings.compApplicants = "list"; UI:Refresh()
  local function side() local t = {} for i = 1, cp.sideList.used do t[#t + 1] = tostring(cp.sideList.pool[i]:GetText()) end return t end
  local function listed() local t = {} for _, x in ipairs(side()) do local w = who(x); if w ~= "?" then t[#t + 1] = w end end return table.concat(t, " ") end
  held = listed()
  local h = cp.sideList.y
  OVER = cp.sideList.sf; UI:Refresh()
  change(function() APPLICANTS[7] = person("Grove", "DRUID", "DAMAGER", 102, 3950); APPLICANTS[1] = nil end)
  local text = table.concat(side(), "\n")
  ok(listed() == held and text:find("+ 1 NEW, CLICK TO SHOW", 1, true) and text:find("GONE", 1, true), "97: List view holds still too (" .. listed() .. ", was " .. held .. ")")
  ok(cp.sideList.y == h, "97: List view: nothing moved down (" .. cp.sideList.y .. ", was " .. h .. ")")
  for i = 1, cp.sideList.bused do local b = cp.sideList.bpool[i]; if tostring(b.tip):find("The list holds still", 1, true) then b:Click() break end end
  RunTimers()
  ok(listed():find("Grove") and not listed():find("Anvil"), "97: List view: a click on that line sorts now")
  n.db.settings.compApplicants = "panel"
  OVER = nil

  -- (f) The panel by the Group Finder.
  UI:Hide()
  change(function() APPLICANTS = crowd() end)
  PVEFrame:Show(); RunTimers()
  local fp = UI.fp
  under(fp)
  local function frows()
    local t = {}
    for _, r in ipairs(fp.rows) do if r:IsShown() then t[#t + 1] = who(r.top:GetText()) end end
    return table.concat(t, " ")
  end
  held = frows()
  ok(held ~= "" and not fp.new:IsShown(), "97: Group Finder panel: the list (" .. held .. ")")
  OVER = fp; UI:RefreshFinderPanel()
  local fpH = fp:GetHeight()
  change(function() APPLICANTS[5] = person("Ember", "PRIEST", "HEALER", 257, 3400); APPLICANTS[2] = nil; APPLICANTS[6] = person("Flint", "HUNTER", "DAMAGER", 253, 3300) end)
  ok(frows() == held and fp:GetHeight() == fpH and fp.new:IsShown() and fp.new.text:GetText():find("+ 2 new", 1, true) == 1,
    "97: Group Finder panel: holds still, + 2 new (" .. frows() .. ")")
  local g
  for _, r in ipairs(fp.rows) do if r:IsShown() and who(r.top:GetText()) == "Birch" then g = r end end
  ok(g and g.top:GetText():find("GONE", 1, true) and g._scripts.OnClick == nil, "97: Group Finder panel: the one who left is marked")
  -- At 125% text the button is as wide as its label, and the dungeon line beside it fits what's left.
  fp.sub.GetWidth = function(fs) local x = 0; for _, p in ipairs(rawget(fs, "_points")) do if p[1] == "RIGHT" then x = p[2] end end return 270 + x end
  fp.sub.GetUnboundedStringWidth = function(fs) return 130 * fs._fontSize / 13 end
  fp.new.text.GetUnboundedStringWidth = function(fs) return 150 * fs._fontSize / 14 end
  n.db.settings.textSize = 125; UI:ApplyTextSize()
  UI:RefreshFinderPanel()
  ok(fp.new.text._fontSize == 14 and fp.new:GetWidth() == 164 and fp.sub._fontSize == 10, "97: Group Finder panel: + 2 new and the dungeon beside it at 125% ("
    .. tostring(fp.new.text._fontSize) .. ", " .. tostring(fp.new:GetWidth()) .. ", " .. tostring(fp.sub._fontSize) .. ")")
  fp.sub.GetWidth, fp.sub.GetUnboundedStringWidth, fp.new.text.GetUnboundedStringWidth = nil, nil, nil
  n.db.settings.textSize = 100; UI:ApplyTextSize(); UI:RefreshFinderPanel()
  fp.new:Click(); RunTimers()
  ok(frows() ~= held and frows():find("Ember") and not frows():find("Birch") and not fp.new:IsShown(), "97: Group Finder panel: a click on it sorts now (" .. frows() .. ")")
  held = frows()
  change(function() APPLICANTS[2] = person("Birch", "SHAMAN", "DAMAGER", 262, 2600) end)
  ok(frows() == held and fp.new:IsShown(), "97: Group Finder panel: held again")
  T:Acquire("test97")
  PVEFrame:Hide(); RunTimers(); PVEFrame:Show(); RunTimers()
  ok(frows():find("Birch") and not fp.new:IsShown(), "97: Group Finder panel: closed under the mouse and opened again: its own order")
  T:Release("test97")
  change(function() APPLICANTS[2] = nil end); fp.steady:Reset(); UI:RefreshFinderPanel()
  -- Auto-fill found a group while the mouse is on the list: its plan waits as well.
  local FG = n.FillGroup
  FG:SetArmed(true)
  local plan
  change(function() APPLICANTS[7] = person("Grove", "MONK", "DAMAGER", 269, 3400); APPLICANTS[8] = person("Birch", "SHAMAN", "DAMAGER", 262, 3300); APPLICANTS[1] = nil end)
  plan = FG:Current()
  ok(plan and plan.status == "ready" and UI:FillAlertPlan() and true or false, "97: a full group passes (" .. tostring(plan and plan.status) .. ")")
  ok(not fp.planView:IsShown() and fp.new:IsShown() and fp.new.text:GetText():find("Full group ready", 1, true) and frows():find("Ember") and true or false,
    "97: Auto-fill's plan doesn't come up under the mouse; the line says it's there")
  fp.new:Click(); RunTimers()
  ok(fp.planView:IsShown() and not fp.new:IsShown(), "97: a click on it shows the plan")
  UI:RefreshFinderPanel()
  ok(fp.planView:IsShown(), "97: and it stays")
  FG:SetArmed(false)
  PVEFrame:Hide(); RunTimers()
  -- The line also says when one who waits is in the Fill plan; tags on the cards follow the plan.
  local grove = APPLICANTS[7]
  change(function() APPLICANTS[7] = nil end)
  OVER = nil; UI:Show("applicants"); RunTimers()
  OVER = ap.area; UI:Refresh()
  held = cards()
  ok(FG:Current().status ~= "ready" and tag(card("Cedar")) ~= "IN PLAN", "97: no full group yet")
  change(function() APPLICANTS[7] = grove end)
  ok(FG:Current().status == "ready" and cards() == held and ap.new.text:GetText():find("+ 1 new applicant, 1 in the Fill plan", 1, true) == 1,
    "97: the one who waits completes a group: the line says so (" .. ap.new.text:GetText() .. ")")
  local planned = 0
  for _, x in ipairs(ap.cards) do if x:IsShown() and tag(x) == "IN PLAN" then planned = planned + 1 end end
  ok(planned == 3, "97: and the cards on screen are marked IN PLAN in place (" .. planned .. ")")
  leave()
  UI:Hide()
  LISTING, APPLICANTS, APPLICANT_STATUS, ROSTER = nil, {}, {}, {}
  C_LFGList.InviteApplicant = oldInvite
end

-- 7: a click on a card while two are compared.
do
  EnsembleDB = nil
  local function person(name, class, role, spec, score) return { { name = name, class = class, role = role, spec = spec, score = score, ilvl = 320 } } end
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, APPLICANT_STATUS, APPLICANTS = "Den of Nalorakk (Mythic Keystone)", {}, {
    [1] = person("Anvil", "ROGUE", "DAMAGER", 259, 2000), [2] = person("Birch", "SHAMAN", "DAMAGER", 262, 2600),
    [3] = person("Cedar", "PALADIN", "HEALER", 65, 2900), [4] = person("Delta", "MAGE", "DAMAGER", 64, 2300) }
  local n = boot()
  local UI, T = n.UI, n.Tracker
  n.db.settings.applicantView.sort = "rating"   -- Cedar, Birch, Delta, Anvil
  UI:Show("applicants"); RunTimers()
  local ap = UI.ap
  local function change(fn) fn(); T:Rescan(); RunTimers() end
  local function card(name) for _, c in ipairs(ap.cards) do if c:IsShown() and c.name:GetText():find(name, 1, true) then return c end end end
  local function detail() local t = {} for i = 1, ap.detail.used do t[#t + 1] = tostring(ap.detail.pool[i]:GetText()) end return table.concat(t, "\n") end
  local function lit() local t = {} for _, x in ipairs({ "Anvil", "Birch", "Cedar", "Delta" }) do local c = card(x); if c and c.selected then t[#t + 1] = x end end return table.concat(t, " ") end
  local function comparing() return detail():find("SIDE BY SIDE", 1, true) ~= nil and not detail():find("Back to comparison", 1, true) end
  local function single(name) return not detail():find("SIDE BY SIDE", 1, true) and detail():find("Group after", 1, true) and detail():find(name, 1, true) and true or false end
  local function back()
    for i = 1, ap.detail.bused do local b = ap.detail.bpool[i]; if b.tip == "The two you pinned, side by side" then b:Click(); RunTimers(); return true end end
    return false
  end
  local function click(b) b:Click(); RunTimers() end
  click(card("Anvil").cmp); click(card("Birch").cmp)
  ok(comparing() and lit() == "Anvil Birch", "97: two pinned: the comparison, and their cards are the highlighted ones (" .. lit() .. ")")
  -- A third card, a pinned card, and back.
  local scrolled
  ap.detail.sf.SetVerticalScroll = function(self, y) scrolled = y end
  click(card("Cedar"))
  ap.detail.sf.SetVerticalScroll = nil
  ok(single("Cedar") and lit() == "Cedar" and scrolled == 0, "97: a click on a third card shows that applicant from the top (" .. lit() .. ")")
  local line = detail():match("[^\n]*Back to comparison[^\n]*") or ""
  ok(line:find("Anvil", 1, true) and line:find("Birch", 1, true) and #ap.compare == 2, "97: with a line back that names the two")
  ok(back() and comparing() and lit() == "Anvil Birch", "97: which leads back to them")
  click(card("Anvil"))
  ok(single("Anvil") and lit() == "Anvil" and detail():find("Back to comparison", 1, true) and #ap.compare == 2, "97: a pinned card opens the same way and stays pinned")
  -- Pinning a third from there compares it with the newest pin.
  click(card("Cedar")); click(card("Cedar").cmp)
  ok(comparing() and lit() == "Birch Cedar", "97: pinning a third shows the new pair (" .. lit() .. ")")
  -- Unpinning: from the comparison the other one stays on the right; beside it, whoever is shown stays.
  click(card("Birch").cmp)
  ok(single("Cedar") and lit() == "Cedar" and detail():find("pin one more", 1, true), "97: one unpinned: the other stays on the right")
  click(card("Birch").cmp); click(card("Delta")); click(card("Birch").cmp)
  ok(single("Delta") and lit() == "Delta" and not detail():find("Back to comparison", 1, true) and detail():find("pin one more", 1, true),
    "97: unpinned while looking at a third: still the third, without the line back")
  -- One of the two leaves.
  click(card("Birch").cmp)
  ok(comparing(), "97: compared again")
  change(function() APPLICANTS[2] = nil end)
  ok(single("Cedar") and lit() == "Cedar" and #ap.compare == 1, "97: one of the two left: on with the other")
  click(card("Anvil").cmp); click(card("Delta"))
  change(function() APPLICANTS[1] = nil end)
  ok(single("Delta") and not detail():find("Back to comparison", 1, true), "97: one of the two left while looking at a third: still the third")
  change(function() APPLICANTS[1] = person("Anvil", "ROGUE", "DAMAGER", 259, 2000) end)
  click(card("Anvil").cmp); click(card("Delta"))
  change(function() APPLICANTS[4] = nil end)
  ok(comparing() and lit() == "Anvil Cedar", "97: the third left: back to the comparison (" .. lit() .. ")")
  -- The Fill plan is up: a card, or the second pin, takes its place.
  click(ap.band); ok(detail():find("Fill group", 1, true) and lit() == "" , "97: the Fill plan is up")
  click(card("Cedar")); ok(single("Cedar") and detail():find("Back to comparison", 1, true), "97: a card from there")
  click(card("Cedar").cmp); click(ap.band); click(card("Cedar").cmp)
  ok(comparing(), "97: the second pin shows the comparison, not the plan")
  -- The same from the Group Finder panel and Composition's List view.
  UI:Hide(); PVEFrame:Show(); RunTimers()
  for _, r in ipairs(UI.fp.rows) do if r:IsShown() and r.top:GetText():find("Anvil", 1, true) then click(r) break end end
  ok(UI.currentTab == "applicants" and single("Anvil") and detail():find("Back to comparison", 1, true), "97: a row by the Group Finder opens that applicant too")
  back(); PVEFrame:Hide(); RunTimers()
  n.db.settings.compApplicants = "list"; UI:SetTab("composition"); RunTimers()
  for i = 1, UI.cp.sideList.bused do local b = UI.cp.sideList.bpool[i]; if b.tip == "Click for the full fit breakdown" then b:Click() break end end
  RunTimers()
  ok(UI.currentTab == "applicants" and detail():find("Back to comparison", 1, true) and not comparing(), "97: and a line in Composition's List view")
  UI:Hide()
  LISTING, APPLICANTS, APPLICANT_STATUS, ROSTER = nil, {}, {}, {}
end

-- 9e: what a preview shows is what gets copied or sent.
do
  EnsembleDB = nil
  LISTING, APPLICANTS, APPLICANT_STATUS = "Voidscar Arena (Mythic Keystone)", {}, {}
  ROSTER = { player = { guid = "P", name = "Faelan", class = "WARRIOR", spec = 73, role = "TANK" },
    party1 = { guid = "H", name = "Healy", class = "PRIEST", spec = 256, role = "HEALER" } }
  local n = boot()
  local UI, P = n.UI, n.Players
  UI:Show("plan"); RunTimers()
  n.Tracker:Rescan(); RunTimers()
  local pl = UI.pl
  local tipText
  local oldTip = GameTooltip.SetText
  GameTooltip.SetText = function(self, t) tipText = t end
  -- The line's hover text, less its first line, and what a click on it puts in the copy window.
  local function preview()
    local b = pl.list.bpool[pl.list.bused]   -- the list's last line
    tipText = nil
    b._scripts.OnEnter(b)
    b:Click(); RunTimers()
    return tostring(tipText):match("^For your Group Finder listing's description:\n(.*)$"), n.Verify.frame and n.Verify.frame.report
  end
  local shown, copied = preview()
  ok(shown and shown == copied and shown:find("^LF 3 DPS"), "97: the preview is the text it copies: " .. tostring(shown) .. " / " .. tostring(copied))
  -- A reserved slot: the friend's role and what they bring are off both.
  ok(P:Reserve(262), "97: a slot reserved")
  UI:Refresh()
  local withFriend, copied2 = preview()
  ok(withFriend == copied2 and withFriend:find("^LF 2 DPS") and not withFriend:find("Lust", 1, true) and shown:find("Lust", 1, true),
    "97: with a reserved slot too: " .. tostring(withFriend) .. " / " .. tostring(copied2))
  -- Read when you hover it, so a change since the list was drawn is in it.
  n.state.keyLevelOverride = 2
  local low, copied3 = preview()
  n.state.keyLevelOverride = 20
  local high, copied4 = preview()
  ok(low == copied3 and high == copied4 and low ~= nil, "97: and at any key level: " .. tostring(low) .. " / " .. tostring(high))
  -- The posts: each button's hover text ends with the exact lines it sends.
  local sent = {}
  local oldSend, oldIn = SendChatMessage, IsInGroup
  SendChatMessage = function(m) sent[#sent + 1] = m end
  IsInGroup = function() return true end
  for _, style in ipairs({ "full", "short" }) do
    n.db.settings.chatStyle = style
    UI:Refresh()
    for _, b in ipairs(pl.postButtons) do
      sent = {}
      b:Click(); RunTimers()
      local text = table.concat(sent, "\n")
      ok(#sent > 0 and b.tooltip:sub(-#text) == text and b.tooltip:sub(1, -#text - 1):find("Sends to party chat:\n$"),
        "97: " .. b.text:GetText() .. " (" .. style .. "): the preview is what it sends (" .. #sent .. " lines)")
    end
  end
  SendChatMessage, IsInGroup = oldSend, oldIn
  GameTooltip.SetText = oldTip
  UI:Hide()
  LISTING, APPLICANTS, APPLICANT_STATUS, ROSTER = nil, {}, {}, {}
end

-- 98. Small fixes
do
  EnsembleDB = nil
  local e = boot()
  local UI, A = e.UI, e.Analysis
  -- A deleted comp can be brought back from the Saved menu; a reset forgets it.
  local menu
  local realMenu = UI.ShowMenu
  UI.ShowMenu = function(_, _, items) menu = items end
  local function entry(pattern)
    UI:OpenSavedMenu(nil)
    for _, it in ipairs(menu) do if it.text:find(pattern) then return it end end
  end
  UI:Build()
  local comp = { name = "Fortress", slots = { 73, 65, 63, 71, 259 }, dungeon = "KingsRest", created = 5 }
  e.db.savedComps = { comp }
  ok(not entry("Bring back"), "98: nothing to bring back before a delete")
  UI:DeleteSavedComp(comp)
  ok(#e.db.savedComps == 0 and entry("Bring back.*Fortress"), "98: a deleted comp is offered in the Saved menu")
  e.db.savedComps[1] = { name = "Fortress", slots = { 73 }, created = 6 }
  entry("Bring back").onClick()
  ok(#e.db.savedComps == 2 and e.db.savedComps[2] == comp and comp.name == "Fortress (2)" and comp.slots[5] == 259 and comp.dungeon == "KingsRest",
    "98: it comes back whole, and never under a name in use")
  ok(not entry("Bring back"), "98: once")
  UI:DeleteSavedComp(comp)
  e.state.liveDungeon = "KingsRest"
  e:ResetDB()
  ok(not entry("Bring back") and e.state.liveDungeon == "AUTO", "98: a reset forgets the deleted comp and the party's picked dungeon")
  UI.ShowMenu = realMenu

  -- A rating's total is the same whatever order the gaps are listed in.
  local realParts = A.LadderParts
  local function total(...)
    local parts = {}
    for i, v in ipairs({ ... }) do parts[i] = { points = v } end
    A.LadderParts = function() return parts, 0 end
    return A:LadderTotal({}, 10)
  end
  ok(0.1 + 0.2 + 0.3 ~= 0.3 + 0.2 + 0.1 and total(0.1, 0.2, 0.3) == total(0.3, 0.2, 0.1), "98: ladder points add up the same in any order")
  A.LadderParts = realParts
  EnsembleDB = nil
end

-- 99. Key level control and what changes
-- Proposal 12: Composition, Applicants, Dungeon and Plan have the same key level control beside the
-- dungeon picker, and a level changed on any of them shows on that tab at once.
do
  local saved = { ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, INSTANCE, CURRENT_AFFIXES }
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 71, role = "DAMAGER" } }
  LISTING, APPLICANTS, INSTANCE, ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = nil, {}, nil, nil, nil
  OWNED_KEY, OWNED_LEVEL = 249, 9            -- your own Kings' Rest +9
  CURRENT_AFFIXES = { 158, 10, 9, 147 }      -- Voidbound, Fortified, Tyrannical, Guile
  KEEP_VIEW = true
  local e = boot()
  KEEP_VIEW = nil
  local UI = e.UI
  e.db.settings.bossWindow.autoOpen = false
  e.db.settings.compMode = "planner"
  for i, id in ipairs({ 73, 257, 63, 71, 0 }) do e.db.currentComp[i] = id end
  local function lines(L) local t = {} for i = 1, L.used do t[#t + 1] = L.pool[i]:GetText() or "" end return table.concat(t, "\n") end
  local tabs = {
    composition = { ctl = function() return UI.cp.key end, picker = function() return UI.cp.dungeonBtn end,
      text = function() return UI.cp.sumTitle:GetText() .. "\n" .. UI.cp.sumRisks:GetText() .. "\n" .. UI.cp.sumRight:GetText() .. "\n" .. lines(UI.cp.ready) end },
    dungeons = { ctl = function() return UI.pp.key end, picker = function() return UI.pp.dungeonBtn end,
      text = function() return lines(UI.pp.asks) end },
    plan = { ctl = function() return UI.pl.key end, picker = function() return UI.pl.dungeonBtn end,
      text = function() return lines(UI.pl.list) end },
    applicants = { ctl = function() return UI.ap.key end, picker = function() return UI.ap.dungeonBtn end,
      text = function() return UI.ap.level:GetText() end },
  }
  local function shown(k) return k.level:GetText() .. " " .. k.note:GetText() end

  -- The three tabs that didn't have it, in both views: it follows your keystone, + and - set it by
  -- hand, the tab's own text follows, and Auto (only there when set by hand) goes back.
  for _, view in ipairs({ "essentials", "everything" }) do
    for _, tab in ipairs({ "composition", "dungeons", "plan" }) do
      local x = tabs[tab]
      UI:SetAllViews(view)
      UI:Show(tab); RunTimers()
      local k, what = x.ctl(), "12: " .. tab .. " (" .. view .. "): "
      ok(shown(k) == "+9 your keystone" and not k.auto:IsShown() and k.note:GetWidth() == UI.KEY_LEVEL_CELL, what .. "your keystone's level: " .. shown(k))
      ok(x.picker().text:GetText():find("Kings' Rest.*auto|r$"), what .. "the picker says the dungeon was found for you")
      local at9 = x.text()
      k.plus:Click(); RunTimers()
      ok(shown(k) == "+10 set by hand" and k.auto:IsShown() and k.auto.tooltip:find("your keystone's +9", 1, true), what .. "+ : " .. shown(k))
      local at10 = x.text()
      local without = at9:gsub("[^\n]*Next at[^\n]*", "")   -- the Dungeon tab names the next level's change
      ok(at10 ~= at9 and at10:find("Tyrannical", 1, true) and not without:find("Tyrannical", 1, true), what .. "+10 brings this week's second affix")
      k.plus:Click(); k.plus:Click(); RunTimers()
      ok(x.text() ~= at10 and x.text():find("Xal'atath's Guile", 1, true) and shown(k) == "+12 set by hand", what .. "+12 brings Guile: " .. shown(k))
      k.auto:Click(); RunTimers()
      ok(shown(k) == "+9 your keystone" and x.text() == at9 and not k.auto:IsShown(), what .. "Auto goes back")
      k.minus:Click(); RunTimers()
      ok(shown(k) == "+8 set by hand", what .. "- : " .. shown(k))
      k.auto:Click(); RunTimers()
    end
  end
  -- The verdict, the brief and the best picks for the open slot follow it too.
  UI:SetAllViews("essentials")
  UI:Show("composition"); RunTimers()
  e:SetManualDungeon("TempleOfSethraliss", false); RunTimers()   -- a thin need there, which counts for more from +12
  UI.cp.key.plus:Click(); RunTimers()
  local side11, title11 = lines(UI.cp.sideList), UI.cp.sumTitle:GetText()
  UI.cp.key.plus:Click(); RunTimers()
  ok(title11:find("this +11", 1, true) and UI.cp.sumTitle:GetText():find("this +12", 1, true), "12: the verdict names the level")
  ok(lines(UI.cp.sideList) ~= side11, "12: the best picks for the open slot follow the level")
  e:SetManualDungeon("AUTO", false); RunTimers()
  for _ = 1, 3 do UI.cp.key.plus:Click() end RunTimers()

  -- The planner and your party each have their own dungeon and level; a level goes with its dungeon.
  e.db.settings.compMode = "party"; e:SetManualDungeon("MurderRow", true)
  UI:Show("composition"); RunTimers()
  local k = UI.cp.key
  ok(shown(k) == "+? level unknown" and k.cell.tip:find("affixes assume +10", 1, true) and lines(UI.cp.ready):find("assuming +10; set it above", 1, true),
    "12: party mode, a dungeon your key isn't for: " .. shown(k))
  k.plus:Click(); RunTimers()
  ok(shown(k) == "+11 set by hand" and k.auto.tooltip:find("assume +10", 1, true), "12: from the assumed +10: " .. shown(k))
  UI:Show("applicants"); RunTimers()
  ok(shown(UI.ap.key) == "+11 set by hand", "12: Applicants, on the same key, says the same")
  e.db.settings.compMode = "planner"
  UI:Show("composition"); RunTimers()
  ok(shown(k) == "+12 set by hand" and UI.cp.dungeonBtn.text:GetText():find("Kings' Rest", 1, true), "12: the planner still has its own: " .. shown(k))
  UI:Show("dungeons"); RunTimers()
  ok(shown(UI.pp.key) == "+12 set by hand", "12: the Dungeon tab, on the planner's dungeon, too: " .. shown(UI.pp.key))
  UI:SetPrimerPick("RubyLifePools"); RunTimers()
  ok(shown(UI.pp.key) == "+? level unknown" and UI.pp.dungeonBtn.tooltip:find("^The dungeon you picked"), "12: and another dungeon there has none")
  UI:SetPrimerPick(nil); RunTimers()

  -- No dungeon: off where a level has nothing to count for, on where ratings go by it.
  e:SetManualDungeon("NONE", false); e:SetManualDungeon("NONE", true)
  for _, tab in ipairs({ "composition", "plan" }) do
    UI:Show(tab); RunTimers()
    local c = tabs[tab].ctl()
    ok(shown(c) == "+? pick a dungeon" and not c.plus:IsEnabled() and not c.minus:IsEnabled() and c.plus.tooltip == "Pick a dungeon first." and not c.auto:IsShown(),
      "12: " .. tab .. " without a dungeon: " .. shown(c))
    ok(tabs[tab].picker().tooltip:find("only the general checks count. Auto would be Kings' Rest", 1, true), "12: and the picker says so: " .. tostring(tabs[tab].picker().tooltip))
  end
  UI:Show("applicants"); RunTimers()
  UI.ap.key.plus:Click(); RunTimers()
  ok(shown(UI.ap.key) == "+11 set by hand", "12: Applicants takes one without a dungeon")
  UI:Show("plan"); RunTimers()
  ok(shown(UI.pl.key) == "+? pick a dungeon", "12: which Plan doesn't show")
  e:SetManualDungeon("AUTO", false); e:SetManualDungeon("AUTO", true)

  -- A running key: its own level, and - and + are off on every tab.
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = 249, 14
  for _, tab in ipairs({ "composition", "dungeons", "plan" }) do
    UI:Show(tab); UI:Refresh()
    local c = tabs[tab].ctl()
    ok(shown(c) == "+14 the running key" and not c.plus:IsEnabled() and not c.minus:IsEnabled() and not c.auto:IsShown(), "12: " .. tab .. " in a running key: " .. shown(c))
  end
  ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL = nil, nil

  -- The smallest window at 125% text: nothing in the four headers touches its neighbor, and the
  -- control's texts fit. Positions from the anchors, text width as in block 67.
  local function measure(self)
    local t = tostring(rawget(self, "_text") or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "  ")
    return #t * (rawget(self, "_fontSize") or 12) * 0.6
  end
  for _, fr in ipairs(ALLFRAMES) do rawset(fr, "GetUnboundedStringWidth", measure) end
  local BAR = UI.MIN_W - 24
  local left, right
  local function width(f) return rawget(f, "_fontSize") and rawget(f, "_text") ~= "" and measure(f) or f:GetWidth() end
  function left(f)
    local p = f._points[1]
    if p[1] == "LEFT" then return type(p[2]) == "number" and p[2] or right(p[2]) + p[4] end
    return right(f) - width(f)
  end
  function right(f)
    local p = f._points[1]
    if p[1] == "RIGHT" then return type(p[2]) == "number" and BAR + p[2] or left(p[2]) + p[4] end
    return left(f) + width(f)
  end
  UI:SetWindowSize(1, 1)
  for _, pct in ipairs({ 100, 125 }) do
    UI:SetTextSize(pct); RunTimers()
    local show
    for _, fr in ipairs(ALLFRAMES) do
      if rawget(fr, "_text") == "Show:" then show = fr end
    end
    local gaps = { composition = left(UI.cp.modeBtn) - right(UI.cp.key), dungeons = left(show) - right(UI.pp.key),
      plan = left(UI.pl.modeBtn) - right(UI.pl.key), applicants = 928 - 300 - right(UI.ap.key) }
    ok(gaps.composition >= 8 and gaps.dungeons >= 8 and gaps.applicants >= 8, string.format("12: at %d%%, room beside the control (Composition %.0f, Dungeon %.0f, Applicants %.0f)",
      pct, gaps.composition, gaps.dungeons, gaps.applicants))
    ok(gaps.plan - 16 >= measure({ _text = "No party yet", _fontSize = 11 }), string.format("12: at %d%%, Plan's note has its room (%.0f)", pct, gaps.plan))
    local c = UI.cp.key
    for _, t in ipairs({ "your keystone", "the running key", "level unknown", "pick a dungeon" }) do
      c.note:SetWidth(UI.KEY_LEVEL_CELL); c.note:SetText(t)
      ok(measure(c.note) <= UI.KEY_LEVEL_CELL, "12: at " .. pct .. "% \"" .. t .. "\" fits under the level")
    end
    c.note:SetWidth(UI.KEY_LEVEL_CELL - UI.KEY_LEVEL_AUTO - 2); c.note:SetText("set by hand")
    ok(measure(c.note) <= c.note:GetWidth() and measure(c.auto.text) <= UI.KEY_LEVEL_AUTO - 12, "12: at " .. pct .. "% \"set by hand\" and Auto fit side by side")
    ok(UI.FontPx(13) + UI.FontPx(10) <= c.cell:GetHeight(), "12: at " .. pct .. "% the two lines fit the control's height")
  end
  UI:SetTextSize(100); UI:Hide()
  ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, ACTIVE_CHALLENGE, ACTIVE_KEY_LEVEL, INSTANCE, CURRENT_AFFIXES = unpack(saved, 1, 9)
  EnsembleDB = nil
end

-- Proposal 20: the Dungeon tab's line on what changes at this key level. Every threshold in it comes
-- from the code that applies it.
do
  local saved = { ROSTER, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES }
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 71, role = "DAMAGER" } }
  OWNED_KEY, OWNED_LEVEL = nil, nil
  AFFIX_INFO[165] = "Lindormi's Guidance"
  CURRENT_AFFIXES = { 165, 158, 10, 9, 147 }
  KEEP_VIEW = true
  local e = boot()
  KEEP_VIEW = nil
  local UI, AF, FG, A, H = e.UI, e.Affixes, e.FillGroup, e.Analysis, e.Dungeons.HEURISTICS
  local settings = e.db.settings
  local function plain(t) return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")) end
  -- The line, its hover text, and the line above it.
  local function line()
    local L = UI.pp.asks
    for i = 1, L.used do
      local t = plain(L.pool[i]:GetText() or "")
      if t:find("^New at %+") or t:find("^Nothing new at %+") or t:find("^Next at %+") then
        local tip
        for b = 1, L.bused do if tostring(L.bpool[b].tip):find("What the key level changes", 1, true) then tip = L.bpool[b].tip end end
        return t, tip, plain(L.pool[i - 1]:GetText())
      end
    end
  end
  local function at(level) e:SetKeyLevel(UI.primerKey, level, "dungeons"); RunTimers(); return (line()) end
  UI:SetAllViews("essentials")
  UI:Show("dungeons"); RunTimers()

  -- Level unknown: the assumed +10, which the line above says.
  local t, tip, above = line()
  ok(t == "New at +10: Tyrannical (bosses hit harder and live longer). Next at +12: Xal'atath's Guile instead of Voidbound, and stricter checks."
    and above:find("Affixes at +10:", 1, true) and above:find("assuming +10; set it above", 1, true) and tip:find("unknown, so +10 is assumed", 1, true), "20: level unknown: " .. tostring(t))
  -- The control on the same tab changes it at once.
  UI.pp.key.plus:Click(); RunTimers()
  t, tip = line()
  ok(t:find("^Nothing new at %+11%. Next at %+12: ") and tip:find("This key is +11.", 1, true), "20: + shows at once: " .. t)
  UI.pp.key.plus:Click(); RunTimers()
  ok(line() == "New at +12: Xal'atath's Guile instead of Voidbound (each death removes 15 seconds from the timer), a thin need counts for more, and "
    .. "Fill group also asks for the medium needs. Nothing new after that.", "20: +12: " .. line())
  ok(at(2) == "Next at +5: Xal'atath's Bargain: Voidbound (swap to the Voidbound Emissary and burn it).", "20: the lowest key: " .. at(2))
  ok(at(6) == "New at +6: Lindormi's Guidance no longer applies. Next at +7: Fortified, and stricter checks.", "20: +6: " .. at(6))
  ok(at(7):find("^New at %+7: Fortified .* and Fill group also asks for the high needs%. Next at %+10: Tyrannical%.$"), "20: +7: " .. at(7))
  ok(at(20) == "Nothing new at +20. The last change was at +12: Xal'atath's Guile instead of Voidbound, and stricter checks.", "20: +20: " .. at(20))
  -- The hover text has every step of the week, with what the checks mean.
  t, tip = line()
  ok(tip:find("+5: ", 1, true) and tip:find("+7: ", 1, true) and tip:find("+10: ", 1, true) and tip:find("+12: ", 1, true) and not tip:find("+11: ", 1, true)
    and tip:find("from Relaxed to Standard: no critical or high need missing.", 1, true)
    and tip:find("from Standard to Strict: no critical, high, or medium need missing, and no critical or high one thin.", 1, true)
    and tip:find("A thin need (covered, but not well enough) counts for more", 1, true), "20: the hover text: " .. tip)
  -- Everything lists each affix's advice right above, so the line doesn't repeat it.
  UI:SetView("dungeons", "everything"); RunTimers()
  ok(at(12):find("^New at %+12: Xal'atath's Guile instead of Voidbound, a thin need"), "20: Everything: " .. at(12))
  UI:SetView("dungeons", "essentials"); RunTimers()

  -- It says what the code does at every level: the affixes, Fill group's strictness and what a
  -- thin need weighs all change where the line says, and nowhere else.
  local thinOne = { findings = {}, dungeon = { items = { { status = "thin", req = { severity = "high" } } } } }
  local function wrong()
    local bad = {}
    for level = e.KEY_LEVEL_MIN + 1, e.KEY_LEVEL_MAX do
      local c = AF:Change(level, settings) or { starts = {}, ends = {} }
      local n0, n1 = #AF:Active(level - 1), #AF:Active(level)
      if n1 - n0 ~= #c.starts - #c.ends then bad[#bad + 1] = level .. " affixes" end
      if (A:Penalty(thinOne, level) ~= A:Penalty(thinOne, level - 1)) ~= (c.thin and true or false) then bad[#bad + 1] = level .. " thin" end
      if (FG:Level(settings, level) ~= FG:Level(settings, level - 1)) ~= (c.fill ~= nil) then bad[#bad + 1] = level .. " fill" end
    end
    return table.concat(bad, ", ")
  end
  ok(wrong() == "", "20: every step is where the code changes: " .. wrong())
  -- Other thresholds and another setting move the line, not only the behavior.
  local high, strict = H.HIGH_KEY_LEVEL, H.FILL_STRICT_FROM
  H.HIGH_KEY_LEVEL, H.FILL_STRICT_FROM = 9, 14
  ok(wrong() == "" and at(9):find("^New at %+9: a thin need counts for more%. Next at %+10: Tyrannical"), "20: it follows the thin threshold: " .. at(9))
  ok(at(14):find("^New at %+14: Fill group also asks for the medium needs%. Nothing new after that"), "20: and Fill group's: " .. at(14))
  H.HIGH_KEY_LEVEL, H.FILL_STRICT_FROM = high, strict
  settings.fill.level = "standard"
  ok(at(7):find("^New at %+7: Fortified %(.*%)%. Next at") and wrong() == "", "20: a strictness set by hand doesn't change with the level: " .. at(7))
  settings.fill.level = "auto"
  -- This week's order of Fortified and Tyrannical, and another Bargain.
  CURRENT_AFFIXES = { 148, 9, 10, 147 }; AF:Refresh()
  ok(at(7):find("^New at %+7: Tyrannical") and at(5):find("^New at %+5: Xal'atath's Bargain: Ascendant %(stop, displace or dispel its orbs%)%."), "20: another week: " .. at(5))
  -- Not known yet, or left out of the checks: no line, so it never says "nothing new" wrongly.
  settings.dungeonCategories.affixes = false
  ok(at(10) == nil, "20: no line with affixes off in What to check")
  settings.dungeonCategories.affixes = true
  CURRENT_AFFIXES = {}; AF:Refresh()
  ok(at(9) == nil and plain(UI.pp.asks.pool[2]:GetText()):find("not loaded yet", 1, true), "20: no line before the week's affixes load")
  UI:Hide()
  AFFIX_INFO[165] = nil
  ROSTER, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = unpack(saved, 1, 4)
  EnsembleDB = nil
end

-- 100. Last time here
do
  KEEP_VIEW = true
  ROSTER = { player = { guid = "P", name = "Etan", class = "PALADIN", spec = 70, role = "DAMAGER" } }
  LISTING, APPLICANTS, INSPECT_CACHE = nil, {}, {}
  OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES, ACTIVE_CHALLENGE = nil, nil, {}, nil
  EnsembleDB = nil
  local e = boot()
  local H, UI, TOS = e.History, e.UI, "TempleOfSethraliss"
  local DAY, now = 86400, e.Dungeons.SEASON_START + 100 * 86400
  local function clean(t) return (tostring(t or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  -- A key `days` ago: kills = { seconds or false per boss }, wipes = { [boss] = n }.
  local function key(days, level, result, kills, wipes, time, deaths)
    local r = { key = TOS, mapID = 250, level = level, result = result, started = now - days * DAY, ended = now - days * DAY + 2000, time = time,
      timeLimit = 1800, deaths = deaths, affixes = {}, gaps = {}, comp = { { specID = 65, classFile = "PALADIN", role = "HEALER", name = "Zed", full = "Zed-Realm" } } }
    for i, t in pairs(kills or {}) do r.splits = r.splits or {}; r.splits[i] = { enc = 2123 + i, boss = i, t = t, n = i } end
    for i, n in pairs(wipes or {}) do r.wipes = r.wipes or {}; r.wipes[#r.wipes + 1] = { enc = 2123 + i, boss = i, n = n, best = 12 } end
    return r
  end
  local function last(...) e.db.history = { ... }; return H:LastTime(TOS) end
  local function text(...) local l = last(...); return l and (l.lead .. ": " .. l.text) end
  local best = key(9, 12, "timed", { 300, 700, 1100, 1500 }, nil, 1700, 2)

  ok(last() == nil and H:LastTime(nil) == nil, "100: no key recorded: no line")
  -- Over time, with a timed key to compare: the same stretch the History tab's lesson names.
  local slow = key(1, 13, "overtime", { 330, 760, 1400, 1820 }, { [3] = 2 }, 2050, 9)
  local l = last(slow, best)
  ok(l and l.lead .. ": " .. l.text == "Last time: +13, over time. Most time lost before the Galvazzt kill (+4:00); 2 wipes there.", "100: over time: " .. tostring(l and l.text))
  local lesson = H:Lesson(slow, e.db.history)
  ok(lesson == "Over time with no utility gaps: " .. H:StretchText(H:WorstStretch(slow)) .. "." and l.tip:find("The most time went between Merektha and Galvazzt (+4:00 vs your best timed +12)", 1, true)
    and l.tip:find("34:10 / 30:00, 9 deaths", 1, true) and l.tip:find("Galvazzt: wiped 2x, best 12%.", 1, true), "100: its hover text says what History says:\n" .. l.tip .. "\n" .. lesson)
  ok(not (l.text .. l.tip):find("Zed", 1, true), "100: no player's name")
  ok(text(key(1, 13, "overtime", { 330, 760, 1400, 1820 }, { [3] = 1, [2] = 3 }, 2050), best) == "Last time: +13, over time. Most time lost before the Galvazzt kill (+4:00); 1 wipe there, 3 on Merektha.", "100: wipes elsewhere are named too")
  ok(text(key(1, 13, "overtime", { 300, 700, 1100, 1500 }, { [1] = 1 }, 2050), best) == "Last time: +13, over time. Most time lost after Avatar of Sethraliss (+5:50); 1 wipe on Adderis and Aspix.", "100: the stretch after the last boss")
  -- Nothing to compare with: no "time lost", never a guess.
  ok(text(slow) == "Last time: +13, over time. 2 wipes on Galvazzt.", "100: no timed key to compare: only what's known: " .. text(slow))
  ok(text(key(1, 11, "overtime", nil, nil, 2050, 9), best) == "Last time: +11, over time. 9 deaths.", "100: a key without splits")
  ok(text(key(1, 11, "overtime", nil, nil, 2050), best) == "Last time: +11, over time.", "100: a key with nothing else recorded")
  ok(text(key(1, 11, "overtime", nil, { [1] = 1, [2] = 4, [4] = 2 }, 2050)) == "Last time: +11, over time. 4 wipes on Merektha, 3 on other bosses.", "100: wipes on three bosses are all counted")
  -- Timed: no time to have lost.
  ok(text(key(1, 11, "timed", { 330, 760, 1300, 1600 }, { [2] = 1 }, 1750), best) == "Last time: +11, timed. 1 wipe on Merektha.", "100: a timed key says so, with its wipes")
  -- The newest counts at any level; the line names the level.
  ok(text(key(1, 2, "timed", nil, nil, 900), slow, best) == "Last time: +2, timed.", "100: a much lower key is still your last time, and says its level")
  -- Abandoned: only with a wipe to learn from; a newer one passed over is never called your last time.
  ok(text(key(1, 14, "abandoned", { 400 }, { [2] = 3 }), best) == "Last time: +14, abandoned. 3 wipes on Merektha.", "100: an abandoned key with wipes counts")
  local after = last(key(1, 14, "abandoned"), slow, best)
  ok(after.lead == "Last finished key" and after.text:find("^%+13, over time") and after.tip:find("You've abandoned a newer key here.", 1, true), "100: a group that broke up is passed over, and the line says it's the last finished one")
  ok(last(key(1, 14, "abandoned")) == nil, "100: only a group that broke up: no line")
  -- From before the season, still open, or recording off: none.
  ok(last(key(130, 13, "overtime", nil, { [1] = 1 }, 2050)) == nil, "100: a key from an older season doesn't count")
  e.db.awayRuns = { P = key(0, 15, nil, { 400 }, { [2] = 1 }) }; e.db.awayRuns.P.left = now
  ok(text(slow, best):find("^Last time: %+13"), "100: a key you stepped out of hasn't ended, so it isn't your last time")
  e.db.awayRuns = nil
  e.db.settings.history = false
  ok(last(slow, best) == nil, "100: recording off: no line")
  e.db.settings.history = true
  local other = key(1, 13, "overtime"); other.key = "KingsRest"
  ok(last(other) == nil, "100: another dungeon's key")

  -- On the Dungeon tab: the brief's first line, and a click opens this dungeon in History.
  e.db.history = { slow, best }
  UI:Show("dungeons"); UI:SetPrimerPick(TOS); UI:Refresh(); RunTimers()
  local brief = UI.pp.brief
  ok(clean(brief.pool[1]:GetText()) == "Last time: " .. l.text, "100: Your brief opens with it: " .. clean(brief.pool[1]:GetText()))
  e.db.settings.history = false; e:Fire("SETTINGS_CHANGED"); RunTimers()
  ok(not clean(brief.pool[1]:GetText()):find("Last time", 1, true), "100: gone with recording off")
  e.db.settings.history = true; e:Fire("SETTINGS_CHANGED"); RunTimers()
  -- A key that ends while the tab is open updates it.
  table.insert(e.db.history, 1, key(0, 12, "timed", nil, nil, 1750)); e:Fire("HISTORY_CHANGED"); RunTimers()
  ok(clean(brief.pool[1]:GetText()) == "Last time: +12, timed.", "100: a key that just ended shows at once")
  local link
  for i = 1, brief.bused do local b = brief.bpool[i]; if tostring(rawget(b, "tip")):find("open this dungeon in History", 1, true) then link = b end end
  UI.hp.filter = "KingsRest"
  link:Click(); RunTimers()
  ok(UI.currentTab == "history" and UI.hp.filter == TOS and clean(UI.hp.filterBtn.text:GetText()):find("Temple of Sethraliss", 1, true) and clean(UI.hp.runs.pool[1]:GetText()):find("+12", 1, true),
    "100: a click opens this dungeon in History")
  -- An unknown spec still has a last time.
  ROSTER = {}
  UI:SetTab("dungeons"); RunTimers()
  ok(clean(brief.pool[1]:GetText()) == "Last time: +12, timed." and clean(brief.pool[2]:GetText()):find("Your spec isn't known yet", 1, true), "100: before your spec is read, too")
  UI:Hide()
  KEEP_VIEW = nil
end

-- 101. Gaps opened in place, first-run choice
-- Proposal 13: a gap clicked in Essentials opens where it is, with what Everything shows for it; only
-- "See all needs" (or the switch) goes to Everything.
do
  local saved = { ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES }
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 71, role = "DAMAGER" } }
  LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = nil, {}, nil, nil, {}
  KEEP_VIEW = true
  local e = boot()
  KEEP_VIEW = nil
  local UI, db = e.UI, e.db
  db.settings.compMode = "planner"
  for i, id in ipairs({ 73, 257, 63, 71, 0 }) do db.currentComp[i] = id end
  e:SetManualDungeon("AltarOfFangs", false)
  UI:Show("composition"); RunTimers()
  local list = UI.cp.ready
  local function clean(t) return (tostring(t):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h(.-)|h", "%1")) end
  local function rows() local t = {} for i = 1, list.used do t[i] = clean(list.pool[i]:GetText()) end return t end
  local function dump() return table.concat(rows(), "\n") end
  -- The clickable area at the line that holds `text`.
  local function at(text)
    for i = 1, list.used do
      if clean(list.pool[i]:GetText()):find(text, 1, true) then
        local y = list.pool[i]._point[5]
        for b = 1, list.bused do if list.bpool[b]._point[5] == y + 2 then return list.bpool[b], y end end
      end
    end
  end
  -- What's under a need: the lines after its row, up to the next row or `stop`.
  local function under(head, stop)
    local t, on = {}, false
    for _, line in ipairs(rows()) do
      if on and (line:find("^[+-]  ?[A-Z]") or line:find(stop or "^> See all needs")) then break end
      if on then t[#t + 1] = line end
      if line:find(head, 1, true) then on = true end
    end
    return table.concat(t, "\n")
  end
  local closed = dump()
  ok(closed:find("+  MISSING  Battle resurrection", 1, true) and closed:find("+  MISSING  Poison dispel for", 1, true) and not closed:find("See all needs", 1, true),
    "13: every gap is closed to start with, marked as one that opens")

  -- Open: in place, with the other gaps as they were and the view untouched.
  local before = select(2, at("MISSING  Poison dispel"))
  at("MISSING  Poison dispel"):Click(); RunTimers()
  local opened = dump()
  ok(db.settings.view.composition == "essentials" and UI.cp.midTitle:GetText() == "WHAT THIS GROUP IS MISSING (3)" and select(2, at("MISSING  Poison dispel")) == before,
    "13: it opens where it is, and the tab stays on Essentials")
  ok(opened:find("-  MISSING  Poison dispel", 1, true) and opened:find("+  MISSING  Battle resurrection", 1, true) and opened:find("Needed for:", 1, true)
    and opened:find("Random-target poison DoT", 1, true) and opened:find("Can cover it:", 1, true) and opened:find("Naturalize (Preservation)", 1, true),
    "13: the casts with their notes, and the classes with their abilities and specs: " .. under("MISSING  Poison dispel"))
  ok(at("MISSING  Poison dispel").tip:find("Click to close it.", 1, true), "13: hovering it says it closes")
  local detail = under("MISSING  Poison dispel")
  -- The lists inside it open too, and a second gap beside it.
  at("+ 1 more class"):Click(); RunTimers()
  ok(under("MISSING  Poison dispel"):find("Shaman", 1, true) and dump():find("- show fewer", 1, true), "13: + N more inside it works in place")
  at("- show fewer"):Click(); RunTimers()
  at("MISSING  Battle resurrection"):Click(); RunTimers()
  ok(under("MISSING  Battle resurrection"):find("Druid:  Rebirth", 1, true) and under("MISSING  Poison dispel") == detail, "13: two at once")
  -- Redraws keep them; a click closes.
  e:Fire("DUNGEON_CHANGED"); e:Fire("COMP_CHANGED", "slot"); RunTimers()
  UI:SetTab("plan"); UI:SetTab("composition"); RunTimers()
  ok(under("MISSING  Battle resurrection"):find("Rebirth", 1, true) and under("MISSING  Poison dispel") == detail, "13: they stay open across redraws and tabs")
  at("MISSING  Battle resurrection"):Click(); RunTimers()
  ok(not dump():find("Rebirth", 1, true) and under("MISSING  Poison dispel") == detail and db.settings.view.composition == "essentials", "13: a second click closes it")

  -- A thin one names who has it.
  e:SetManualDungeon("TempleOfSethraliss", false); RunTimers()
  ok(not dump():find("See all needs", 1, true), "13: another dungeon closes them")
  at("THIN  Magic dispel"):Click(); RunTimers()
  ok(dump():find("Covered by: Holy Priest", 1, true) and dump():find("Imbued Conduction (Imbued Stormcaller)  CRITICAL", 1, true), "13: a thin need says who has it: " .. under("THIN  Magic dispel"))
  -- Covered: gone, and closed if it comes back.
  db.currentComp[5] = 264; e:Fire("COMP_CHANGED", "slot"); RunTimers()
  local covered = dump()
  db.currentComp[5] = 0; e:Fire("COMP_CHANGED", "slot"); RunTimers()
  ok(not covered:find("THIN  Magic dispel", 1, true) and dump():find("+  THIN  Magic dispel", 1, true), "13: a need that gets covered closes")
  e:SetManualDungeon("AltarOfFangs", false); RunTimers()
  ok(dump() == closed, "13: back on the first dungeon, everything is closed again")

  -- "See all needs": Everything, at that need, with exactly what the opened gap showed.
  at("MISSING  Poison dispel"):Click(); RunTimers()
  local scrolled
  local realScroll = list.ScrollTo
  list.ScrollTo = function(self, y) scrolled = y; return realScroll(self, y) end
  at("> See all needs"):Click(); RunTimers()
  ok(db.settings.view.composition == "everything" and UI.cp.midTitle:GetText() == "NEEDS" and scrolled == UI.cp.rowY.dispel_poison - 4,
    "13: See all needs goes to that need in Everything")
  ok(under("MISSING  Poison dispel", "^MISSING") == detail, "13: which shows the same there: " .. under("MISSING  Poison dispel", "^MISSING"))
  -- Everything's own links stay in Everything; the switch goes back to the opened gap.
  scrolled = nil
  for _, b in ipairs(UI.cp.chips) do if b:IsShown() and b.tooltip:find("^Poison dispel") then b:Click(); break end end
  RunTimers()
  ok(scrolled == UI.cp.rowY.dispel_poison - 4 and db.settings.view.composition == "everything", "13: a chip still scrolls to its need")
  UI.cp.viewSwitch.btns.essentials:Click(); RunTimers()
  ok(under("MISSING  Poison dispel") == detail and dump():find("+  MISSING  Battle resurrection", 1, true), "13: back in Essentials it's still open")
  list.ScrollTo = realScroll
  UI:Hide()

  -- Party mode: a previewed applicant who'd cover it doesn't close it.
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" }, party1 = { guid = "Q1", name = "Q", class = "MAGE", spec = 63, role = "DAMAGER" } }
  INSPECT_CACHE = { P = 73, Q1 = 63 }
  LISTING = "Altar of Fangs (Mythic Keystone)"
  APPLICANTS = { [7] = { { name = "Applicant-Realm", class = "DRUID", role = "HEALER", spec = 105, score = 2900 } } }
  db.settings.compMode = "party"
  UI:Show("composition"); RunTimers()
  for _, fr in ipairs(ALLFRAMES) do if fr._events.LFG_LIST_ACTIVE_ENTRY_UPDATE then fr._scripts.OnEvent(fr, "LFG_LIST_ACTIVE_ENTRY_UPDATE") end end
  RunTimers()
  at("MISSING  Battle resurrection"):Click(); RunTimers()
  ok(dump():find("-  MISSING  Battle resurrection", 1, true), "13: opened in party mode")
  UI.cp.preview = 7; UI:Refresh()
  ok(UI.previewWas and not dump():find("Battle resurrection", 1, true), "13: the preview covers it")
  UI.cp.preview = nil; UI:Refresh()
  ok(dump():find("-  MISSING  Battle resurrection", 1, true), "13: and it's open again when the preview ends")
  UI:Hide(); RunTimers()
  ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = unpack(saved, 1, 6)
  INSPECT_CACHE = {}
  EnsembleDB = nil
end

-- 102. Fill group settings: Simple and Advanced
do
  local ROSTER0, LISTING0, APPLICANTS0 = ROSTER, LISTING, APPLICANTS
  KEEP_VIEW = true
  local function fresh(saved)
    ROSTER = { player = { guid = "P-1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" } }
    LISTING, LISTING_INFO, APPLICANTS, ACTIVE_CHALLENGE, INSTANCE = nil, nil, {}, nil, nil
    OWNED_KEY, OWNED_LEVEL = 249, 10   -- Kings' Rest
    TIMERS = {}
    EnsembleDB = saved
    local n = boot()
    n.UI:OpenSettings("fill"); RunTimers()
    return n, n.UI, n.FillGroup
  end
  local function check(U, label) for _, c in ipairs(U.checks) do if c.label:GetText() == label then return c end end end
  local function line(U) return (U.fillPage.lineText:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  local SIMPLE = { "Match the key level", "Relaxed", "Standard", "Strict", "Minimum M+ rating", "Minimum item level",
    "Turn Auto-fill on when I list a group", "Play a sound when a full group is ready" }
  local ADVANCED = { "Skip players with the leaver flag", "Skip players the game sends no data for", "One player per class in each role",
    "Prefer players I've timed with", "Show a pop-up when the window is closed" }
  local function shownAll(U, list) for _, l in ipairs(list) do local c = check(U, l); if not (c and c:IsShown()) then return false, l end end return true end
  local function shownNone(U, list) for _, l in ipairs(list) do local c = check(U, l); if not c or c:IsShown() then return false, l end end return true end
  local function advancedPieces(U)
    return { U.fillMustsPick, U.fillMustsNote, U.fillMustsBox, U.fillMustsAdd, U.fillMustsReset, U.fillFailedBtn, U.fillSoundBtn, U.fillSoundPlay, U.fillWaitText }
  end

  -- A new player: Simple, with what a normal host needs and nothing else.
  local n1, U1, FG1 = fresh(nil)
  local f1 = n1.db.settings.fill
  ok(U1:FillView() == "simple" and U1.fillPage.switch.btns.simple.active and not U1.fillPage.switch.btns.advanced.active, "a new player starts in Simple")
  ok(shownAll(U1, SIMPLE) and U1.fillReserveBtn:IsShown() and U1.fillFilterRows.rating.src:IsShown() and U1.fillFilterRows.ilvl.val:IsShown(),
    "Simple: the level, the two minimums, Auto-fill, its sound and reserved slots")
  ok(shownNone(U1, ADVANCED), "Simple: no advanced tick box")
  local hidden = true
  for _, w in ipairs(advancedPieces(U1)) do hidden = hidden and not w:IsShown() end
  ok(hidden, "Simple: no musts editor, past keys, sound menu or wait")
  ok(U1.fillPage.line:IsShown() and line(U1) == "The settings most hosts need. The rest is under Advanced, all on the defaults.", "nothing changed: the line says so")
  ok(U1.fillPage.levelNote:GetText():find("Bloodlust and what the bosses need", 1, true), "Simple says what the musts are, since their list isn't there")
  -- Every setting is either on the Simple page or counted by it, so none can hide without a word.
  local simpleKeys, counted = { level = true, rating = true, ilvl = true, autoArm = true, sound = true }, {}
  for _, a in ipairs(U1.FILL_ADVANCED) do counted[a[1]] = true end
  local missed
  for k in pairs(n1.DEFAULTS.settings.fill) do if simpleKeys[k] == counted[k] then missed = k end end
  ok(missed == nil, "every Fill group setting is on Simple or counted there: " .. tostring(missed))

  -- The count: one for each advanced setting off its default, whichever way it's changed.
  local other = { skipLeavers = false, skipNoData = false, oneClassPerRole = false, preferTimed = true, failedWith = "lower", soundChoice = "readycheck", popup = false, wait = 0 }
  local each = true
  for k, v in pairs(other) do
    local d = f1[k]
    f1[k] = v; U1:RefreshSettings()
    each = each and line(U1) == "The settings most hosts need. 1 advanced setting changed.  > Show it" and #U1:FillChanged() == 1
    f1[k] = d
  end
  ok(each, "each advanced setting counts when it's changed")
  f1.level, f1.rating.source, f1.rating.value, f1.ilvl.on, f1.sound, f1.autoArm = "strict", "custom", 3000, false, false, true
  U1:RefreshSettings()
  ok(#U1:FillChanged() == 0, "the settings Simple shows aren't counted")
  f1.wait, f1.failedWith = 30, "skip"
  FG1:SetMust("KingsRest", "lust", false)
  U1:RefreshSettings()
  ok(line(U1) == "The settings most hosts need. 3 advanced settings changed.  > Show them", "3 advanced settings changed: " .. line(U1))
  local tip = U1.fillPage.line.tip
  ok(tip:find("Wait before telling me: 30 seconds", 1, true) and tip:find("Players I've failed with: Skip", 1, true)
    and tip:find("Always require in Kings' Rest: 1 changed", 1, true), "the hover names each one")
  -- A must put back by hand is on its default again, though it stays saved.
  FG1:SetMust("KingsRest", "lust", true)
  ok(FG1:Musts("KingsRest").custom and FG1:MustsChanged("KingsRest") == 0 and #U1:FillChanged() == 2, "a must ticked again doesn't count")
  local low, trash
  for _, e in ipairs(FG1:BossNeeds("KingsRest")) do if not e.default then low = e.req.id end end
  trash = FG1:OtherNeeds("KingsRest")[1].id
  if low then FG1:SetMust("KingsRest", low, true) end
  FG1:SetMust("KingsRest", trash, true)
  ok(FG1:MustsChanged("KingsRest") == (low and 2 or 1), "one you add counts, and a low one you tick")
  FG1:SetMust("KingsRest", trash, false)
  if low then FG1:SetMust("KingsRest", low, false) end
  ok(FG1:MustsChanged("KingsRest") == 0, "taken off again: nothing changed")

  -- The line leads to them: Advanced, everything there, each changed one marked.
  FG1:SetMust("MurderRow", "lust", false); RunTimers()
  U1.fillPage.line:Click(); RunTimers()
  ok(U1:FillView() == "advanced" and n1.db.settings.fillView == "advanced" and not U1.fillPage.line:IsShown(), "a click leads to Advanced")
  ok(shownAll(U1, SIMPLE) and shownAll(U1, ADVANCED), "Advanced: every tick box")
  local there = true
  for _, w in ipairs(advancedPieces(U1)) do there = there and w:IsShown() end
  ok(there and U1.fillReserveBtn:IsShown(), "Advanced: the musts editor, past keys, the sound menu, the wait and reserved slots")
  local marks = U1.fillPage.marks
  ok(marks.wait:IsShown() and marks.failedWith:IsShown() and not marks.skipLeavers:IsShown() and not marks.popup:IsShown(), "the changed ones say so")
  ok(not marks.musts:IsShown(), "the dungeon shown has its default musts")
  local items
  local showMenu = U1.ShowMenu
  U1.ShowMenu = function(_, _, list) items = list end
  U1.fillMustsPick:Click()
  local tagged = {}
  for _, it in ipairs(items) do if it.text:find("changed", 1, true) then tagged[#tagged + 1] = it end end
  ok(#tagged == 1 and tagged[1].text:find("Murder Row", 1, true), "the dungeon menu says where the musts were changed")
  tagged[1].onClick(); RunTimers()
  ok(U1.fillMustsPick.text:GetText():find("Murder Row", 1, true) and marks.musts:IsShown(), "and that dungeon's list is marked")
  -- What worked there still does: a must, the past-key menu, Reset needs, a tick box.
  local lust = U1.fillMustRows[1].check
  lust:Click(); RunTimers()
  ok(FG1:Musts("MurderRow").lust and not marks.musts:IsShown(), "ticking the must again takes the mark away")
  lust:Click(); RunTimers()
  U1.fillMustsReset:Click(); RunTimers()
  ok(n1.db.fillMusts.MurderRow == nil and FG1:Musts("MurderRow").lust, "Reset needs still resets the dungeon")
  U1.fillFailedBtn:Click()
  ok(items[1].text == "No change" and items[2].text == "Lower priority" and items[3].text == "Skip" and items[3].selected, "the past-key menu")
  items[1].onClick(); RunTimers()
  ok(f1.failedWith == "off" and U1.fillFailedBtn.text:GetText() == "No change" and not marks.failedWith:IsShown(), "back to its default: no mark")
  check(U1, "Prefer players I've timed with"):Click(); RunTimers()
  ok(f1.preferTimed == true and marks.preferTimed:IsShown(), "a tick box saves and is marked")
  U1.ShowMenu = showMenu

  -- The view changes nothing Fill group does.
  f1.rating = { on = true, source = "custom", value = 2700 }
  local function sum() local x = FG1:Filters(nil, 10); return tostring(x.rating.value) .. tostring(x.ilvl.on) .. tostring(x.leaver) .. FG1:Level(nil, 10) end
  local before = sum()
  U1.fillPage.switch.btns.simple:Click(); RunTimers()
  ok(U1:FillView() == "simple" and sum() == before and f1.wait == 30, "back to Simple: the settings stay as they were")
  ok(shownNone(U1, ADVANCED) and U1.fillPage.line:IsShown() and not U1.fillMustsBox:IsShown(), "and the advanced ones are out of the way")
  -- Reserve a slot from Simple.
  U1.fillReserveBtn:Click()
  ok(U1.reserveDialog and U1.reserveDialog:IsShown(), "Reserve a slot works from Simple")
  U1.reserveDialog:Hide()

  -- Reset section covers both views, leaves the musts to Reset needs, and never switches the view.
  FG1:SetMust("KingsRest", "lust", false)
  U1:ResetSettingsSection("fill"); RunTimers()
  ok(f1 ~= n1.db.settings.fill and n1.db.settings.fill.wait == 15 and n1.db.settings.fill.preferTimed == false and n1.db.settings.fill.level == "auto", "Reset section: Simple's settings and the ones under Advanced")
  ok(U1:FillView() == "simple" and line(U1):find("1 advanced setting changed", 1, true) and U1.fillPage.line.tip:find("Kings' Rest", 1, true),
    "the musts keep your changes, and the line still says so")
  ok(U1.settingsFrames.fill.reset.tooltip:find("Reset needs", 1, true), "the button's tooltip says where to reset those")
  U1:SetFillView("advanced"); U1:ResetSettingsSection("fill"); RunTimers()
  ok(U1:FillView() == "advanced", "in Advanced it stays in Advanced")
  -- General's reset and the Learning / Expert presets don't touch it.
  U1:ResetSettingsSection("general"); U1:ApplySettingsPreset("learning")
  ok(U1:FillView() == "advanced" and U1:CurrentSettingsPreset() == "learning", "presets leave it alone")
  -- At a larger text size the columns move down with the line over them.
  U1:SetFillView("simple")
  local function top() return rawget(U1.fillPage.left, "_points")[1][3] end
  local at100 = top()
  U1:SetTextSize(125); U1:RefreshSettings()
  ok(top() < at100 and at100 < -44, "Simple's columns start under the line, lower at 125%")
  U1:SetTextSize(100)

  -- Players from before: Advanced when they changed something there, else Simple.
  local function start(saved) saved.tourSeen, saved.schema = true, 5; local _, U = fresh(saved); return U:FillView() end
  ok(start({ settings = { fill = { wait = 45 } } }) == "advanced", "an advanced setting changed before: starts in Advanced")
  ok(start({ settings = { fill = { failedWith = "lower" } } }) == "advanced", "past keys too")
  ok(start({ fillMusts = { AltarOfFangs = { lust = false, on = {} } } }) == "advanced", "and changed musts")
  ok(start({ settings = { fill = { level = "strict", rating = { on = true, source = "custom", value = 3000 } } } }) == "simple", "only settings Simple shows: Simple")
  ok(start({ settings = { fill = {} } }) == "simple", "nothing changed: Simple")
  ok(start({ settings = { fillView = "simple", fill = { wait = 45 } } }) == "simple", "a view picked by hand is kept")
  ok(start({ settings = { fillView = 7, fill = { wait = 45 } } }) == "advanced", "a damaged value is decided again")

  -- The Fill plan's hint about a must leads to where the musts are now.
  local src = io.open(ADDON_DIR .. "/UI.lua"):read("*a")
  ok(src:find("Settings > Fill group, Advanced, under Always require", 1, true) and not src:find("Settings > Fill group > Always require", 1, true),
    "the Fill plan's must hint names Advanced")
  ok(check(U1, "Play a sound when a full group is ready").tip:find("under Advanced", 1, true), "the sound's help says where the menu is")

  KEEP_VIEW = nil
  ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL = ROSTER0, LISTING0, APPLICANTS0, nil, nil
  EnsembleDB = nil
end

-- 103. Boss window: fade and trash posts
-- The combat fade: a readable default and a slider that takes effect at once.
do
  ROSTER = { player = { guid = "P", name = "Etan", class = "PALADIN", spec = 70, role = "DAMAGER" } }
  EnsembleDB = nil
  local e = boot()
  local BW, UI, BC = e.BossWindow, e.UI, e.BossCards
  local bw = function() return e.db.settings.bossWindow end
  BW:Open("AltarOfFangs"); RunTimers()
  local function alpha() return BW.frame:GetAlpha() end
  ok(alpha() == 1, "103: full outside combat")
  e:Fire("BOSS_COMBAT", true)
  ok(alpha() == 0.8, "103: a new player's window stays readable in combat (" .. alpha() .. ")")
  BW:Step(1); ok(alpha() == 0.8, "103: paging keeps the fade")
  BW.view = { dk = "AltarOfFangs", index = 2, phase = "trash" }; BW:Refresh()
  ok(BW.shownPhase == "trash" and alpha() == 0.8, "103: a trash page fades the same")
  -- The slider: in Settings > Boss cards, its range can't hide the window, and it needs no /reload.
  UI:OpenSettings("bosses"); RunTimers()
  local fade = UI.bossFade.slider
  local function drag(v) fade:GetScript("OnValueChanged")(fade, v) end
  ok(fade.label:GetText() == "80%" and BW.FADE_MIN >= 25 and BW.FADE_MAX <= 100, "103: the slider shows its value: " .. tostring(fade.label:GetText()))
  drag(60)
  ok(bw().combatAlpha == 60 and alpha() == 0.6 and fade.label:GetText() == "60%", "103: a drag applies at once, in combat too")
  bw().combatAlpha = 1; BW:ApplyCombatFade()
  ok(alpha() == BW.FADE_MIN / 100, "103: a value under the range still can't hide the window")
  bw().combatAlpha = 60
  -- Out of combat, the mouse on the slider previews it on the open window.
  e:Fire("BOSS_COMBAT", false); ok(alpha() == 1, "103: back after combat")
  fade:GetScript("OnEnter")(fade); ok(alpha() == 0.6, "103: the mouse on the slider previews it")
  fade:GetScript("OnLeave")(fade); ok(alpha() == 1, "103: and only while it's there")
  fade:GetScript("OnEnter")(fade); fade:Hide(); ok(alpha() == 1, "103: closing the settings ends the preview")
  fade:Show()
  -- Off: no fade, and the slider is dimmed.
  bw().fadeInCombat = false; e:Fire("SETTINGS_CHANGED"); RunTimers()
  e:Fire("BOSS_COMBAT", true)
  ok(alpha() == 1 and fade:GetAlpha() < 1 and UI.bossFade.label:GetAlpha() < 1, "103: with the fade off the window stays full, and the slider is dimmed")
  ok(table.concat(e.Report:ChangedSettings(), " "):find("bossWindow.combatAlpha=60", 1, true), "103: the report names a changed fade")
  UI:ResetSettingsSection("bosses"); RunTimers()
  ok(bw().fadeInCombat and bw().combatAlpha == 80 and alpha() == 0.8 and fade:GetAlpha() == 1, "103: Reset section puts the default back at once")
  e:Fire("BOSS_COMBAT", false)
  UI:Hide(); BW:Hide(true)
  -- Saved data from before the slider: untouched gets the new default, off stays off.
  local function upgrade(fadeOn)
    e.db.settings.bossWindow = { autoOpen = true, showAll = false, fadeInCombat = fadeOn, locked = false, fontSize = 12 }
    local n = boot()
    n.BossWindow:Open("AltarOfFangs"); RunTimers()
    n:Fire("BOSS_COMBAT", true)
    local a = n.BossWindow.frame:GetAlpha()
    n.BossWindow:Hide(true)
    e = n
    return a
  end
  ok(upgrade(true) == 0.8, "103: a player who never touched it gets the new default")
  ok(upgrade(false) == 1, "103: a player who turned it off keeps it off")
end

-- Post on a trash page: that section, in the page's own rows.
do
  local TOS = "TempleOfSethraliss"
  local oldChat, oldPrinted = C_ChatInfo, PRINTED
  KEEP_VIEW = true
  ROSTER = { player = { guid = "P", name = "Etan", class = "PALADIN", spec = 70, role = "DAMAGER" } }
  LISTING, APPLICANTS, INSPECT_CACHE, C_ChatInfo = nil, {}, {}, nil
  OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = nil, nil, {}
  EnsembleDB = nil
  local e = boot()
  local BW, BC, WT, AS, DD, UD = e.BossWindow, e.BossCards, e.Walkthrough, e.Assignments, e.Dungeons, e.UD
  local function clean(t) return (tostring(t or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", "")) end
  local function page(i) BW.view = { dk = TOS, index = i, phase = "trash" }; BW:Refresh() end
  local function post() return table.concat(BW:TrashLines(TOS, BW.view.index), "\n") end
  -- Alone: the casts, nobody named or missing, printed for you.
  SENT = {}
  BW:Open(TOS); page(1); RunTimers()
  ok(BW.post:IsShown() and post() == "[Ensemble] On the way to Adderis and Aspix - KICK Lightning Bolt [Storm Adept]. STOP Arrow Barrage [Sandswept Hunter].",
    "103: alone, what the section asks for and no names:\n" .. post())
  PRINTED = ""
  BW.post:Click(); RunTimers()
  ok(#SENT == 0 and PRINTED:find("Arrow Barrage", 1, true) and PRINTED:find("not in a group: shown only to you", 1, true), "103: alone it's printed for you")
  -- In a group: who takes each, in the order the page and Post essentials use.
  ROSTER.party1 = { guid = "A", name = "Ann", class = "PRIEST", role = "HEALER" }
  ROSTER.party2 = { guid = "B", name = "Bob", class = "MAGE", role = "DAMAGER" }
  ROSTER.party3 = { guid = "C", name = "Cal", class = "PALADIN", role = "DAMAGER" }
  ROSTER.party4 = { guid = "D", name = "Dee", class = "DRUID", role = "DAMAGER" }
  INSPECT_CACHE = { A = 257, B = 63, C = 70, D = 102 }
  e.Tracker:Rescan(); RunTimers(); RunTimers()
  page(3)
  ok(post() == "[Ensemble] On the way to Galvazzt - DISPEL Imbued Conduction [Imbued Stormcaller] (Magic): Ann (no backup). PURGE Accumulate Charge [Agitated Nimbus]: Bob (backup Ann). KICK Lightning Bolt [Storm Adept]: Etan, Bob (backup Cal).",
    "103: the full chat style:\n" .. post())
  ok(BW.post.tooltip:find("Sends to party chat:\n" .. post(), 1, true) ~= nil, "103: hovering Post shows the exact text")
  -- A full post over the limit goes out short instead of longer (names of 24 bytes could get there).
  local fullText, max = post(), AS.SECTION_MAX
  AS.SECTION_MAX = 0
  ok(#post() < #fullText and not post():find("backup B", 1, true) and post():find("Imbued Conduction (Magic): Ann", 1, true), "103: too long in full: the short form")
  AS.SECTION_MAX = max
  e.db.settings.chatStyle = "short"; BW:Refresh()
  ok(post() == "[Ensemble] On the way to Galvazzt - DISPEL Imbued Conduction (Magic): Ann (no backup). PURGE Accumulate Charge: Bob. KICK Lightning Bolt: Etan, Bob.",
    "103: the short chat style:\n" .. post())
  local ess = table.concat(AS:EssentialLines((BC:Plan(TOS)), TOS, nil), "\n")
  ok(clean(BW.items[1].text):find("Lightning Bolt (Storm Adept, Imbued Stormcaller)  yours with Bob", 1, true), "103: the page names them too")
  ok(ess:find("Imbued Conduction (Magic): Ann (no backup)", 1, true) and ess:find("Lightning Bolt: Etan, Bob", 1, true) and ess:find("Accumulate Charge: Bob", 1, true), "103: Post essentials names the same people:\n" .. ess)
  ok(#SENT == 0, "103: nothing is posted until you click")
  BW.post:Click()
  ok(#SENT == 1 and SENT[1].msg == post() and SENT[1].channel == "PARTY", "103: one click, one message in party chat")
  -- Your changes: a hidden row is out, a moved one is in the section you moved it to.
  WT:HideRow(TOS, "TOS_ACCUMULATE", 3); WT:MoveRow(TOS, "TOS_LIGHTNING_BOLT", 3, 4); page(3)
  ok(not post():find("Accumulate Charge", 1, true) and not post():find("Lightning Bolt", 1, true) and post():find("Imbued Conduction", 1, true), "103: hidden and moved rows leave the post:\n" .. post())
  page(4); ok(post():find("KICK Lightning Bolt", 1, true), "103: a row you moved here is in it:\n" .. post())
  WT:ResetTrash(TOS)
  -- The boss card's own Post is unchanged.
  BW.view = { dk = TOS, index = 3 }; BW:Refresh()
  ok(BW.post.tooltip == "Post this boss card to party chat", "103: a boss card's Post still says so")
  SENT = {}; BW:Post(); RunTimers()
  ok(#SENT >= 3 and SENT[1].msg:find("^%[Ensemble%] Galvazzt %- "), "103: and sends the card")
  -- Chat locked by the game: the copy window, as for every post.
  C_ChatInfo = { InChatMessagingLockdown = function() return true end }
  page(3); SENT = {}; BW:Post(); RunTimers()
  ok(#SENT == 0 and e.Verify.frame:IsShown() and e.Verify.frame.report:find("On the way to Galvazzt - DISPEL", 1, true), "103: blocked chat opens the copy window")
  e.Verify.frame:Hide(); C_ChatInfo = nil
  -- Every section, with groups that miss things: at most three chat messages, each one legal,
  -- with every big row the page shows and who takes it.
  local realMembers = BC.Members
  local groups = {
    { 73, 256, 260, 254, 265 }, { 581, 264, 63, 70, 71 }, { 66, 270, 258, 102, 252 }, { 73, 72 }, { 257, 256 }, { 268, 1468, 1473, 577, 253 },
  }
  local worst, bad, sections, none = 0, nil, 0, 0
  for _, g in ipairs(groups) do
    BC.Members = function()
      local out = {}
      for i, id in ipairs(g) do out[i] = { specID = id, isPlayer = i == 1, label = ("W"):rep(11) .. i .. "-Realm", guid = "G" .. i } end
      return out
    end
    BC:ClearPlanCache()
    for _, style in ipairs({ "full", "short" }) do
      e.db.settings.chatStyle = style
      for _, dk in ipairs(DD.order) do
        for i = 1, #BC:Bosses(dk) do
          local lines = BW:TrashLines(dk, i)
          local text = table.concat(lines, " ")
          worst = math.max(worst, #lines); sections = sections + 1
          for _, l in ipairs(lines) do if #l > 250 or l:find("|", 1, true) then bad = l end end
          local big = 0
          for _, q in ipairs(WT:TrashStep(dk, i).reqs) do
            if AS.BIG[q.severity] then
              big = big + 1
              if not text:find(AS.CastName(q), 1, true) then bad = dk .. " " .. i .. " leaves out " .. q.id end
            end
          end
          if #lines == 0 then none = none + 1; if big > 0 then bad = dk .. " " .. i .. " has nothing to post" end end
          local plan = BC:Plan(dk)
          for _, row in ipairs(BW:TrashRows(dk, i, "DPS", true)) do
            if clean(row.text):find("nobody here can", 1, true) and not text:find("Nobody c", 1, true) then bad = dk .. " " .. i .. ": the page says nobody can, the post doesn't: " .. text end
          end
        end
      end
    end
  end
  ok(worst <= AS.SECTION_MAX and not bad, "103: " .. sections .. " section posts, at most " .. worst .. " messages each: " .. tostring(bad))
  -- A section with nothing critical or high has no Post button.
  local quiet
  BC.Members = realMembers; BC:ClearPlanCache()
  for _, dk in ipairs(DD.order) do
    for i = 1, #BC:Bosses(dk) do if BC:HasTrashPage(dk, i) and #BW:TrashLines(dk, i) == 0 then quiet = { dk = dk, index = i, phase = "trash" } end end
  end
  ok(none > 0 and quiet, "103: some sections have nothing big")
  BW.view = quiet; BW:Refresh()
  ok(BW.shownPhase == "trash" and not BW.post:IsShown() and clean(BW.items[1].text):find("Nothing critical or high here", 1, true), "103: nothing big in the section: no Post button")
  -- A planned Bloodlust on the trash is said, as the page's LUST row does.
  BW.view = { dk = "VoidscarArena", index = 1, phase = "trash" }; BW:Refresh()
  ok(table.concat(BW:TrashLines("VoidscarArena", 1), " "):find("Lust here (the opening arena champion pull).", 1, true), "103: a Bloodlust planned there is in the post")
  BW:Hide(true)
  ROSTER, INSPECT_CACHE, C_ChatInfo, PRINTED, KEEP_VIEW = {}, {}, oldChat, oldPrinted, nil
end

-- 104. Report: cooldown check
do
  local oldBase, oldTip, oldKnown, oldCharges, oldSecret, oldBook = GetSpellBaseCooldown, C_TooltipInfo, IsPlayerSpell, C_Spell.GetSpellCharges, issecretvalue, C_SpellBook
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Etan", class = "MAGE", spec = 63, role = "DAMAGER" } }
  local e = boot()
  local V, UD = e.Verify, e.UD
  -- The game: base[id] in seconds, tip[id] the tooltip's own text, charges[id], known[id].
  local base, tip, charges, known = {}, {}, {}, nil
  function GetSpellBaseCooldown(id) if base[id] == "error" then error("refused") end return base[id] and base[id] * 1000, 1500 end
  C_TooltipInfo = { GetSpellByID = function(id)
    return { type = 1, id = id, lines = { { leftText = "A spell" }, { leftText = "40 yd range", rightText = nil }, { leftText = "Instant", rightText = tip[id] },
      { leftText = "Stops the cast. The next one has a 99 sec cooldown for them." } } }
  end }
  C_Spell.GetSpellCharges = function(id) return charges[id] end
  function IsPlayerSpell(id) if known then return known[id] or false end return true end
  local function check(class, spec)
    ROSTER.player.class, ROSTER.player.spec = class, spec
    local rep = V:Report()
    local out = { problems = {}, lines = {} }
    for _, l in ipairs(rep.problems) do if l:find("Your cooldowns", 1, true) then out.problems[#out.problems + 1] = l end end
    local on
    for _, l in ipairs(rep.checks) do
      if l:find("^Your cooldowns") then on = true elseif not l:find("^ ") then on = false end
      if on then out.lines[#out.lines + 1] = l end
    end
    out.text = table.concat(out.lines, "\n")
    return out
  end
  local CS, STEAL, CURSE, SHEAR = UD.SPELL_IDS.Counterspell, UD.SPELL_IDS.Spellsteal, UD.SPELL_IDS["Remove Curse"], UD.SPELL_IDS["Wind Shear"]

  -- Everything agrees: one folded count.
  base = { [CS] = 25, [STEAL] = 0, [CURSE] = 8 }
  tip = { [CS] = "25 sec cooldown", [CURSE] = "8 sec cooldown" }
  local r = check("MAGE", 63)
  ok(#r.problems == 0 and r.text == "Your cooldowns: 3 match the game", "104: cooldowns that agree are a count:\n" .. r.text)
  -- A difference: the spell and both numbers.
  base[CS], tip[CS] = 24, "24 sec cooldown"
  r = check("MAGE", 63)
  ok(#r.problems == 1 and r.problems[1] == "[WARN] Your cooldowns: Counterspell (2139): the addon has 25 s, the game 24 s for you now, 24 s without talents"
    and r.text == "Your cooldowns: 2 match the game, 1 under Problems", "104: a difference is a warning with both numbers: " .. tostring(r.problems[1]) .. "\n" .. r.text)
  -- A talent shortens it: the spell's own value agrees, so it's fine.
  base[CS], tip[CS] = 25, "20 sec cooldown"
  ok(#check("MAGE", 63).problems == 0 and check("MAGE", 63).text:find("^Your cooldowns: 3 match"), "104: a talent's shorter cooldown isn't a difference")
  -- An ability the addon has without a cooldown, which the game gives one.
  base[STEAL] = 8
  ok(check("MAGE", 63).problems[1]:find("Spellsteal (30449): the addon has 0 s, the game 8 s without talents", 1, true), "104: a cooldown the addon doesn't know of")
  base[STEAL] = 0
  -- The mistake this check is for: Restoration's 30 s Wind Shear, in the base or only in the tooltip.
  known = { [SHEAR] = true }
  base[SHEAR], tip[SHEAR] = 12, "30 sec cooldown"
  r = check("SHAMAN", 264)
  ok(#r.problems == 0 and r.text:find("^Your cooldowns: 1 match the game\n") and r.text:find("you don't know them right now: ", 1, true), "104: a spec's own cooldown, read from the tooltip:\n" .. r.text)
  local own = UD.SPEC_COOLDOWNS[264]
  UD.SPEC_COOLDOWNS[264] = nil
  ok(tostring(check("SHAMAN", 264).problems[1]):find("Wind Shear (57994): the addon has 12 s, the game 30 s for you now, 12 s without talents", 1, true), "104: the 1.7.1 mistake would have been reported")
  UD.SPEC_COOLDOWNS[264] = own
  tip[SHEAR] = nil
  r = check("SHAMAN", 264)
  ok(#r.problems == 0 and r.text:find("couldn't check Wind Shear (57994): the spell's own is 12 s, and your spec's can't be read", 1, true), "104: without the tooltip that can't be settled:\n" .. r.text)
  -- No false alarm when the game gives nothing to compare with.
  known = { [CS] = true }
  local function quiet(why, word)
    local x = check("MAGE", 63)
    ok(#x.problems == 0 and x.text:find("couldn't check Counterspell (2139)" .. (word and (": " .. word) or ""), 1, true), "104: " .. why .. ":\n" .. x.text .. table.concat(x.problems))
  end
  base[CS], tip[CS] = nil, nil; quiet("no value", "not given")
  base[CS] = 0; quiet("zero", "the game says 0")
  base[CS] = "error"; quiet("the game refuses", "refused")
  base[CS] = nil; tip[CS] = "20 sec cooldown"; quiet("only a shorter tooltip", "20 s now, which a talent could explain")
  base[CS], tip[CS], charges[CS] = 0, nil, { maxCharges = 2, currentCharges = 2, cooldownDuration = 0 }; quiet("on charges, none recharging", "on charges")
  charges[CS].cooldownDuration = 25
  ok(#check("MAGE", 63).problems == 0 and check("MAGE", 63).text:find("^Your cooldowns: 1 match"), "104: a recharge that agrees counts")
  charges = {}
  local SECRET = {}
  base[CS] = setmetatable({}, { __mul = function() return SECRET end }); tip[CS] = "24 sec cooldown"
  issecretvalue = function(v) return v == SECRET or v == "24 sec cooldown" end
  quiet("hidden by the game", "hidden right now")
  issecretvalue = nil
  local fn = GetSpellBaseCooldown; GetSpellBaseCooldown = nil; tip[CS] = nil
  quiet("the function is gone", "GetSpellBaseCooldown isn't there")
  GetSpellBaseCooldown = fn
  -- A client in another language: the game's own wording is what's read.
  SPELL_RECAST_TIME_SEC, SPELL_RECAST_TIME_MIN = "%.3g Sek. Abklingzeit", "%.3g Min. Abklingzeit"
  base[CS], tip[CS] = nil, "25 Sek. Abklingzeit"
  ok(check("MAGE", 63).text:find("^Your cooldowns: 1 match"), "104: read in the client's language")
  SPELL_RECAST_TIME_SEC, SPELL_RECAST_TIME_MIN = nil, nil
  local MD = UD.SPELL_IDS["Mass Dispel"]
  known = { [MD] = true }; base[MD], tip[MD] = 120, "2 min cooldown"
  ok(check("PRIEST", 258).text:find("^Your cooldowns: 1 match") , "104: minutes: " .. check("PRIEST", 258).text)
  -- A pet's kick counts while that pet is out.
  local LOCK = UD.SPELL_IDS["Spell Lock"]
  local oldEnum = Enum
  Enum = { SpellBookSpellBank = { Player = 0, Pet = 1 } }
  C_SpellBook = { IsSpellKnown = function(id, bank) return bank == 1 and id == LOCK end }
  known = {}; base[LOCK] = 24
  r = check("WARLOCK", 265)
  ok(r.text:find("^Your cooldowns: 1 match") and r.text:find("Singe Magic (Imp)", 1, true), "104: the pet you have out:\n" .. r.text)
  Enum, C_SpellBook = oldEnum, oldBook
  -- Can't tell what you know: no comparison, no alarm.
  IsPlayerSpell = nil
  r = check("MAGE", 63)
  ok(#r.problems == 0 and r.text:find("the game doesn't say if you know it", 1, true), "104: unreadable talents")
  ROSTER = {}
  ok(table.concat(V:Report().checks, "\n"):find("Your cooldowns: your spec isn't known, not checked", 1, true), "104: no spec")
  GetSpellBaseCooldown, C_TooltipInfo, IsPlayerSpell, C_Spell.GetSpellCharges, issecretvalue, C_SpellBook = oldBase, oldTip, oldKnown, oldCharges, oldSecret, oldBook
end

-- 105. The first-run question, and Applicants while you are not hosting
-- Learning or Expert (1.8.0): one question before the tour, the first time the window opens.
do
  KEEP_TOUR, KEEP_VIEW, KEEP_TIPS = true, true, true
  local ROSTER0, LISTING0, APPLICANTS0 = ROSTER, LISTING, APPLICANTS
  local function fresh(saved)
    ROSTER = { player = { guid = "P-1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" } }
    LISTING, LISTING_INFO, APPLICANTS, ACTIVE_CHALLENGE, INSTANCE, OWNED_KEY = nil, nil, {}, nil, nil, nil
    InCombatLockdown = function() return false end
    TIMERS = {}
    EnsembleDB = saved
    local n = boot()
    return n, n.UI, n.Tour
  end
  local function open(U) U:Hide(); U:Show(); RunTimers() end

  -- The first open: the question, and nothing else.
  local n1, U1, T1 = fresh(nil)
  ok(U1:CurrentSettingsPreset() == "learning", "a new player's settings are Learning's")
  U1:Show(); RunTimers()
  ok(T1:Asking() and not T1:IsActive() and not n1.db.tourSeen, "first open: the question comes before the tour")
  ok(not (U1.whatsNew and U1.whatsNew:IsShown()), "no What's new with it")
  local box = T1.question.box
  ok(box.title:GetText() == "How much explaining do you want?" and #box.cards == 2, "one question, two choices")
  ok(box.cards[1].title:GetText() == "Learning" and box.cards[2].title:GetText() == "Expert", "Learning first, then Expert")
  ok(box.note:GetText():find("Settings > General", 1, true) and box.note:GetText():find("any time", 1, true), "it says where to change it")
  -- What each choice says is what its preset does.
  local PL, PE = U1.PRESETS_SETTINGS.learning, U1.PRESETS_SETTINGS.expert
  ok(PL.explain and PL.view == "essentials" and PL.chatStyle == "full" and not PL.hidePoor
    and box.cards[1].body:GetText() == PL.plain and PL.plain:find("explained", 1, true) and PL.plain:find("what matters most", 1, true)
    and PL.plain:find("in full", 1, true) and PL.plain:find("every applicant is listed", 1, true), "Learning's line matches the preset")
  ok(not PE.explain and PE.view == "everything" and PE.chatStyle == "short" and PE.hidePoor
    and box.cards[2].body:GetText() == PE.plain and PE.plain:find("without the explanations", 1, true) and PE.plain:find("every row", 1, true)
    and PE.plain:find("shorter", 1, true) and PE.plain:find("Poor are hidden", 1, true), "Expert's line matches the preset")
  -- Expert: the preset, then the tour from its first step, in Everything's words.
  box.cards[2]:Click(); RunTimers()
  ok(U1:CurrentSettingsPreset() == "expert" and n1.db.settings.explain == false and n1.db.settings.applicantView.hidePoor == true, "Expert sets the preset")
  ok(not T1:Asking() and T1:IsActive() and T1.step == 1 and U1.currentTab == "composition" and n1.db.tourSeen, "and leads into the tour")
  ok(T1.frame.body:GetText():find("beside it is every need", 1, true), "the Composition step describes the view that's shown")
  local all = true
  for i = 1, #T1.STEPS do
    if i > 1 then T1.frame.next:Click() end
    local a, b = T1.STEPS[i].target()
    all = all and T1.step == i and a ~= nil and a:IsShown() and (b == nil or b:IsShown()) and T1.hl:IsShown()
  end
  ok(all, "every step outlines something on the Everything view too")
  T1:Stop(); open(U1)
  ok(not T1:Asking() and not T1:IsActive(), "asked once")

  -- Learning: nothing changes but the tour that follows.
  local n2, U2, T2 = fresh(nil)
  U2:Show(); RunTimers()
  T2.question.box.cards[1]:Click(); RunTimers()
  ok(U2:CurrentSettingsPreset() == "learning" and T2:IsActive() and T2.step == 1 and not T2:Asking(), "Learning: the preset and the tour")
  ok(T2.frame.body:GetText():find("only what's missing", 1, true), "in Essentials' words")
  T2:Stop()

  -- Escape closes the whole window: Learning, and the tour the next time. No second question.
  local n3, U3, T3 = fresh(nil)
  U3:Show(); RunTimers()
  -- Hidden with the interface (Alt+Z): OnHide runs while the window still counts as shown.
  U3.frame:GetScript("OnHide")(U3.frame)
  ok(T3:Asking() and not n3.db.levelAsked, "hiding the interface doesn't answer it")
  U3.frame:Hide()   -- what Escape does (UISpecialFrames)
  ok(not T3:Asking() and U3:CurrentSettingsPreset() == "learning" and not n3.db.tourSeen, "closed without an answer: Learning")
  U3:Show(); RunTimers()
  ok(not T3:Asking() and T3:IsActive() and T3.step == 1, "the next open is the tour, not the question again")
  T3:Stop()

  -- Never in combat or in a key; one that starts under the question only puts it off.
  local n4, U4, T4 = fresh(nil)
  InCombatLockdown = function() return true end
  U4:Show(); RunTimers()
  ok(not T4:Asking() and not T4:IsActive(), "no question in combat")
  InCombatLockdown = function() return false end
  open(U4)
  ok(T4:Asking(), "the next open asks")
  n4:Fire("BOSS_COMBAT", true)
  ok(not T4:Asking() and U4.frame:IsShown() and not T4:IsActive(), "combat takes it away, not the window")
  open(U4)
  ok(T4:Asking() and not n4.db.levelAsked, "still unanswered, so it's asked again")
  ACTIVE_CHALLENGE = 2
  U4:Refresh()
  ok(not T4:Asking(), "a key that starts under it takes it away too")
  open(U4)
  ok(not T4:Asking() and not T4:IsActive(), "no question inside a key")
  ACTIVE_CHALLENGE = nil
  open(U4)
  ok(T4:Asking(), "after the key it's asked")
  -- A listing opens the window's Applicants tab on its own: the question stays, then the tour.
  U4:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE")
  LISTING = "Murder Row (Mythic Keystone)"
  U4:OnListingUpdate("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  ok(U4.currentTab == "applicants" and T4:Asking() and T4.tipShowing == nil and not n4.db.tipsSeen.hosting,
    "a new listing switches the tab behind it, and no tip is used up under it")
  T4.question.box.cards[1]:Click(); RunTimers()
  ok(T4:IsActive() and T4.step == 1, "the answer still leads into the tour")
  T4:Stop()

  -- The window opened on a tab (a listing, the minimap's right-click): not asked, like the tour.
  local n5, U5, T5 = fresh(nil)
  U5:Show("applicants"); RunTimers()
  ok(not T5:Asking() and not T5:IsActive() and not n5.db.levelAsked, "opened on a tab: neither the question nor the tour")
  -- "Take the tour" before any plain open: the tour, and it counts as seen, as before.
  open(U5)
  ok(T5:Asking(), "the first plain open asks")
  T5:Start()
  ok(not T5:Asking() and T5:IsActive(), "a tour started by hand closes the question")
  T5:Stop()

  -- Existing players: never asked. Someone who changed a setting before their first tour isn't either.
  local _, U6, T6 = fresh({ tourSeen = true, lastSeenVersion = "1.7.1" })
  U6:Show(); RunTimers()
  ok(not T6:Asking(), "an update never asks a player who has seen the tour")
  local n7, U7, T7 = fresh({ settings = { explain = false } })
  U7:Show(); RunTimers()
  ok(not T7:Asking() and T7:IsActive() and n7.db.settings.explain == false, "settings already changed: the tour alone, settings untouched")
  T7:Stop()
  -- An update a player skipped before their first open: What's new waits its turn.
  local n8, U8, T8 = fresh({ lastSeenVersion = "1.6.0" })
  n8.VERSION = "1.8.0"
  n8.HIGHLIGHTS = { { version = "1.8.0", items = { { title = "Eight", text = "x" } } } }
  U8:Show(); RunTimers()
  ok(T8:Asking() and n8.WhatsNew:HasUnseen() and not (U8.whatsNew and U8.whatsNew:IsShown()), "What's new doesn't cover the question")
  -- After /ens reset confirm the question comes back with the tour, once.
  T8.question.box.cards[2]:Click(); T8:Stop(); U8:Hide()
  n8:ResetDB()
  U8:Show(); RunTimers()
  ok(T8:Asking() and U8:CurrentSettingsPreset() == "learning", "a reset asks again, with the tour")
  T8.question.box.cards[1]:Click(); T8:Stop(); open(U8)
  ok(not T8:Asking() and not T8:IsActive(), "and only once")
  -- Damaged saved data.
  local n9 = fresh({ levelAsked = "yes" })
  ok(n9.db.levelAsked == nil, "a bad saved answer is dropped")

  -- The panel fits its text: both buttons as tall as the longer one, wider at 125%.
  local _, U10, T10 = fresh(nil)
  U10:Show(); RunTimers()
  local b10 = T10.question.box
  local w100 = b10:GetWidth()
  b10.cards[1].body.GetStringHeight = function() return 90 end
  T10:LayoutQuestion()
  ok(b10.cards[1]:GetHeight() == b10.cards[2]:GetHeight() and b10.cards[2]:GetHeight() >= 12 + 12 + 6 + 90 + 12, "both choices are as tall as the longer text")
  local settings10 = EnsembleDB.settings
  settings10.textSize = 125
  T10:LayoutQuestion()
  ok(b10:GetWidth() > w100 and b10:GetWidth() <= U10.MIN_W - 40, "wider at 125%, inside the smallest window")
  U10:Hide()

  KEEP_TOUR, KEEP_VIEW, KEEP_TIPS = nil, nil, nil
  ROSTER, LISTING, APPLICANTS, ACTIVE_CHALLENGE, INSTANCE, OWNED_KEY = ROSTER0, LISTING0, APPLICANTS0, nil, nil, nil
  EnsembleDB = nil
end

-- The Applicants tab while not hosting (1.8.0): one line and what's worth doing before a listing.
do
  local ROSTER0, LISTING0, APPLICANTS0, lead0, group0 = ROSTER, LISTING, APPLICANTS, UnitIsGroupLeader, IsInGroup
  ROSTER = { player = { guid = "P-1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" } }
  LISTING, LISTING_INFO, APPLICANTS, ACTIVE_CHALLENGE, INSTANCE, OWNED_KEY = nil, nil, {}, nil, nil, nil
  EnsembleDB = nil
  local e = boot()
  local UI, T = e.UI, e.Tracker
  UI:Show("applicants"); RunTimers()
  local ap = UI.ap
  local function rescan() T:Rescan(); RunTimers(); UI:Refresh() end
  local function hostParts() local l = { ap.legend, ap.context, ap.needs, ap.sortLbl, ap.hidePoor, ap.sf, ap.right }; for _, b in pairs(ap.sortBtns) do l[#l + 1] = b end; return l end
  local function all(shown) for _, w in ipairs(hostParts()) do if (w:IsShown() and true or false) ~= shown then return false end end return true end

  -- Alone, nothing listed.
  ok(ap.idle:IsShown() and all(false) and not ap.band:IsShown() and not ap.strip:IsShown(), "not hosting: no columns, sort, filter, legend or band")
  local text = ap.idle.text:GetText()
  ok(not text:find("\n") and text:find("List your key in the Group Finder", 1, true) and text:find("everyone who applies shows up here", 1, true),
    "one line: what to do next and what the tab is for")
  ok(ap.left:IsShown() and ap.dungeonBtn:IsShown() and ap.minus:IsShown() and ap.level:IsShown() and ap.plus:IsShown(), "the dungeon and the key level stay")
  -- What's useful before a listing, one click away.
  ap.idle.reserve:Click()
  ok(UI.reserveDialog:IsShown() and UI.reserveDialog.st.mode == "reserve", "Reserve a slot opens its dialog")
  UI.reserveDialog:Hide()
  local menu
  local showMenu = UI.ShowMenu
  UI.ShowMenu = function(_, _, items) menu = items end
  e.db.reserved.list = { { specID = 257, full = "Ann-Realm" } }
  e:Fire("RESERVED_CHANGED"); RunTimers()
  ok(ap.idle.reserve.text:GetText() == "Reserved (1)" and ap.idle.reserve.tooltip:find("Reserved: ", 1, true), "it counts what's reserved, and names it on hover")
  ap.idle.reserve:Click()
  ok(menu and menu[2].text:find("^Release: "), "and then offers to release it")
  UI.ShowMenu = showMenu
  e.db.reserved.list = {}
  local copied
  local copy = UI.CopyNeedsText
  UI.CopyNeedsText = function() copied = true end
  ap.idle.needs:Click()
  UI.CopyNeedsText = copy
  ok(copied, "What we need, for the listing you're about to make")
  ap.idle.fill:Click(); RunTimers()
  ok(UI.currentTab == "settings" and UI.settingsSection == "fill", "Fill group settings opens that section")
  UI:Show("applicants"); RunTimers()

  -- In someone else's group: its leader lists the key. With the lead: you do.
  IsInGroup = function() return true end
  UnitIsGroupLeader = function() return false end
  UI:Refresh()
  ok(ap.idle.text:GetText():find("Once its leader lists a key", 1, true), "in a group you don't lead, the leader is the one to list it")
  UnitIsGroupLeader = function() return true end
  UI:Refresh()
  ok(ap.idle.text:GetText() == text, "with the lead: list your key")
  UnitIsGroupLeader, IsInGroup = lead0, group0

  -- A raid or other listing keeps its message, without the empty columns.
  LISTING, LISTING_INFO = "Manaforge Omega", { categoryID = 3 }
  rescan()
  ok(T.listedOther and ap.idle:IsShown() and all(false) and ap.idle.text:GetText():find("Your listing isn't for a dungeon (a raid, quest, PvP or custom group), so Ensemble doesn't rate its applicants.", 1, true),
    "a raid listing: its own message, no columns")

  -- A dungeon listing: today's page, with its own message while nobody has applied.
  LISTING, LISTING_INFO = "Murder Row (Mythic Keystone)", nil
  rescan()
  ok(T.hosting and not ap.idle:IsShown() and all(true) and ap.band:IsShown() and ap.strip:IsShown(), "listed: the columns, sort and filter, legend and Fill group are back")
  ok(ap.empty:IsShown() and ap.empty:GetText() == "No applicants yet. Ratings appear as soon as someone applies.", "nobody has applied: today's message")
  local pts = rawget(ap.left, "_points")
  ok(#pts == 2 and pts[1][3] == ap.top and pts[2][1] == "BOTTOMLEFT" and ap.left:GetWidth() < 500, "the card column has its own width and full height again")
  -- Without the lead the cards still say why they can't invite.
  APPLICANTS = { [1] = { { name = "Shamy-Realm", class = "SHAMAN", role = "HEALER", spec = 264 } } }
  ROSTER.party1 = { guid = "P-2", name = "Kai", class = "WARRIOR", spec = 73, role = "TANK" }
  UnitIsGroupLeader = function() return false end
  local invite0 = C_LFGList.InviteApplicant
  C_LFGList.InviteApplicant = function() end
  rescan()
  ok(all(true) and ap.cards[1]:IsShown() and not ap.cards[1].inv:IsEnabled() and tostring(ap.cards[1].inv.tooltip):find("Only the group leader (or an assistant) can invite.", 1, true),
    "no lead: the reason stays on the Invite button")
  C_LFGList.InviteApplicant = invite0
  UnitIsGroupLeader, ROSTER.party1 = lead0, nil
  -- Opening the tab on a listing goes straight to the columns.
  UI:Hide(); RunTimers()
  ok(not T.hosting, "the tracker rests while the window is closed")
  UI:Show("applicants")
  ok(T.hosting and not ap.idle:IsShown() and all(true), "a listed key never shows the not-hosting line for a moment")
  RunTimers()
  -- The listing ends while a player is picked: nothing of the old list is left.
  LISTING, APPLICANTS = nil, {}
  rescan()
  ok(ap.idle:IsShown() and all(false) and not ap.cards[1]:IsShown() and not ap.showPlan, "the listing ends: back to the line")

  -- The panel is as tall as its text (it wraps at 125% or for the raid message).
  local h1 = ap.left:GetHeight()
  ap.idle.text.GetStringHeight = function() return 48 end
  UI:Refresh()
  ok(ap.left:GetHeight() == h1 + 36, "the panel grows with its text")
  ap.idle.text.GetStringHeight = nil

  -- The tour's step outlines what's there; the hosting tip waits for the band it points at.
  local Tour = e.Tour
  Tour:Start(); Tour.frame.next:Click()
  local target = Tour.STEPS[2].target()
  ok(Tour.step == 2 and UI.currentTab == "applicants" and target:IsShown() and target == ap.left and ap.idle:IsShown() and Tour.hl:IsShown(),
    "the tour's Applicants step outlines the panel while not hosting")
  Tour:Stop()
  e.db.tipsSeen = {}
  UI:Refresh()
  ok(Tour.tipShowing == nil and not e.db.tipsSeen.hosting, "no hosting tip without a listing")
  LISTING = "Murder Row (Mythic Keystone)"
  rescan()
  ok(Tour.tipShowing and Tour.tipShowing.id == "hosting" and Tour.tipShowing.target() == ap.band and ap.band:IsShown(), "listed: the tip, on the band")
  Tour:HideTip()
  UI:Hide()
  ROSTER, LISTING, APPLICANTS = ROSTER0, LISTING0, APPLICANTS0
  EnsembleDB = nil
end

-- 106. Review fixes: boss window, tour, game API
-- The boss window starts every page at its top: all pages share one scroll frame.
do
  local TOS = "TempleOfSethraliss"
  ROSTER = { player = { guid = "P", name = "Etan", class = "PALADIN", spec = 70, role = "DAMAGER" } }
  LISTING, APPLICANTS, INSTANCE, ACTIVE_CHALLENGE, INSPECT_CACHE = nil, {}, nil, nil, {}
  KEEP_VIEW = true
  EnsembleDB = nil
  local e = boot()
  local BW, BC, UI = e.BossWindow, e.BossCards, e.UI
  local function clean(t) return (tostring(t or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", "")) end
  local realCur = e.CurrentInstanceDungeon
  e.CurrentInstanceDungeon = function() return TOS end
  BC:CheckZone(); RunTimers()
  BW.scroll._h = 20
  local function scroll() return BW.scroll:GetVerticalScroll() end
  local function toEnd() for _ = 1, 20 do BW.scroll:GetScript("OnMouseWheel")(BW.scroll, -1) end end
  toEnd()
  ok(BW.shownPhase == "trash" and scroll() > 0, "109: the trash page scrolls (" .. scroll() .. ")")
  local read = scroll()
  e:Fire("LIVE_ROSTER_CHANGED"); RunTimers()
  ok(scroll() == read, "109: a redraw of the same page keeps your place")
  BC:OnEncounterStart(0, "Adderis and Aspix"); RunTimers()
  ok(BW.shownPhase == "boss" and scroll() == 0, "109: the pull opens the boss card at its top (" .. scroll() .. ")")
  toEnd()
  BC:OnEncounterEnd(0, "Adderis and Aspix", 8, 5, 1); RunTimers()
  ok(BW.shownPhase == "trash" and scroll() == 0, "109: so does the next section after the kill")
  -- Read ahead: the card is already up and scrolled when the boss is pulled.
  BW:Step(1); RunTimers(); toEnd()
  ok(BW.shownPhase == "boss" and scroll() > 0, "109: the next card, read to its end before the pull")
  BC:OnEncounterStart(0, "Merektha"); RunTimers()
  ok(scroll() == 0, "109: the pull takes it back to its top")
  -- A taller window or fewer rows can't leave the list scrolled past its end.
  toEnd()
  BW.scroll._h = 500; BW:Layout()
  ok(scroll() == 0, "109: a window tall enough for everything isn't scrolled")

  -- The title: the place in the order has its own text; a long one is shortened, then cut, with the whole on hover.
  local tipText
  local oldTip = GameTooltip.SetText
  GameTooltip.SetText = function(_, t) tipText = t end
  BW.title.GetUnboundedStringWidth = function(self) return 7 * #clean(self:GetText()) end
  local function page(dk, i, phase) BC:Leave(); BW.view = { dk = dk, index = i, phase = phase }; BW:Refresh() end
  local function hover() tipText = nil; BW.head:GetScript("OnEnter")(BW.head); return tipText end
  BW.title._w = 212
  page("RubyLifePools", 1, "trash")
  ok(clean(BW.title:GetText()) == "To Melidrussa Chillworn" and clean(BW.page:GetText()) == "1/3", "109: a title without room says it shorter: " .. clean(BW.title:GetText()))
  ok(hover() == "On the way to Melidrussa Chillworn  1/3", "109: and hovering shows the whole: " .. tostring(tipText))
  BW.title._w = 400; BW:Layout()
  ok(clean(BW.title:GetText()) == "On the way to Melidrussa Chillworn" and hover() == nil, "109: a wider window has room for it, and needs no hover")
  BW.title._w = 100
  page("RubyLifePools", 3)
  ok(clean(BW.title:GetText()) == "Kyrakka and Erkhart Stormvein" and clean(BW.page:GetText()) == "3/3" and hover() == "Kyrakka and Erkhart Stormvein  3/3",
    "109: a cut boss name keeps its place in the order, and hovers")
  BW.head:GetScript("OnLeave")(BW.head)
  GameTooltip.SetText = oldTip

  -- "> Open in the boss window" under a boss, while you're in that dungeon and in another one.
  BC:CheckZone(); RunTimers()
  ok(BC.state.dk == TOS and BC:Phase() == "trash", "109: back in the dungeon")
  local function link(boss, view)
    BW:Hide(true)
    UI:Show("dungeons"); UI:SetView("dungeons", view); RunTimers()
    local L = UI.pp.asks
    local open, at = {}, nil
    for i = 1, L.bused do
      local b = L.bpool[i]
      if b:IsShown() and rawget(b, "tip") and type(b.tip) == "string" and (b.tip:find("in the boss window", 1, true) or b.tip:find("so the window shows that dungeon", 1, true)) then open[#open + 1] = b end
    end
    return open[boss]
  end
  UI:Show("dungeons"); UI:SetPrimerPick(TOS)
  for _, view in ipairs({ "essentials", "everything" }) do
    BC:Show(1, "trash")
    local l = link(3, view)
    ok(l and l.tip == "Shows this card in the boss window.", "109: " .. view .. ": the link says what it does")
    if l then l:Click(); RunTimers() end
    ok(BW:IsShown() and BW.shownPhase == "boss" and clean(BW.title:GetText()) == "Galvazzt", "109: " .. view .. ": and opens that boss: " .. clean(BW.title:GetText()))
  end
  UI:SetPrimerPick("KingsRest"); BC:Show(1, "trash")
  local l = link(2, "essentials")
  ok(l and l.tip == "You're in Temple of Sethraliss, so the window shows that dungeon until you leave it.", "109: another dungeon's link says the window stays: " .. tostring(l and l.tip))
  if l then l:Click(); RunTimers() end
  ok(clean(BW.title:GetText()):find("Adderis and Aspix", 1, true) and BC.state.index == 1, "109: and it stays")

  -- Settings > Boss cards follows the window's own buttons.
  UI:OpenSettings("bosses"); RunTimers()
  local s = e.db.settings.bossWindow
  local function box() for _, c in ipairs(UI.checks) do if c.label:GetText() == "Show every role's notes" then return c end end end
  local synced = 0
  local c = box(); local realSync = c.Sync
  c.Sync = function(self) synced = synced + 1; return realSync(self) end
  BW.bigger:Click(); BW.bigger:Click()
  ok(s.fontSize == 14 and UI.bossFontLabel:GetText() == "Text size: 14 px", "109: A+ on the window, and Settings says the size: " .. tostring(UI.bossFontLabel:GetText()))
  synced = 0; BW.roleBtn:Click()
  ok(s.showAll == true and synced > 0, "109: the role button updates its checkbox too")
  UI:Hide()

  -- A /reload in the middle of a fight: no combat event comes, so the window asks the game.
  BW:Hide(true)
  local oldLock, oldAffecting = InCombatLockdown, UnitAffectingCombat
  InCombatLockdown = function() return true end
  BW:Show()
  ok(BW.frame:GetAlpha() == 0.8, "109: opened in combat, it's faded at once (" .. BW.frame:GetAlpha() .. ")")
  e:Fire("BOSS_COMBAT", false)
  ok(BW.frame:GetAlpha() == 1, "109: and full again when the fight ends")
  BW:Hide(true)
  InCombatLockdown = function() return false end
  UnitAffectingCombat = function(u) return u == "player" end
  BW:Show()
  ok(BW.frame:GetAlpha() == 0.8, "109: also when only the player's own combat flag says so")
  UnitAffectingCombat = function() return false end
  BW:Hide(true); BW:Show()
  ok(BW.frame:GetAlpha() == 1, "109: opened out of combat, it's full")
  InCombatLockdown, UnitAffectingCombat = oldLock, oldAffecting
  BW:Hide(true)
  e.CurrentInstanceDungeon = realCur
  KEEP_VIEW = nil; ROSTER = {}
end

-- The boss editor: text you typed is never thrown away without your say.
do
  ROSTER = { player = { guid = "P", name = "Etan", class = "PALADIN", spec = 70, role = "DAMAGER" } }
  EnsembleDB = nil
  local e = boot()
  local UI, BC = e.UI, e.BossCards
  local RLP = "RubyLifePools"
  local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  UI:OpenBossEditor(RLP, 1)
  local ed = UI.bossEditor
  local first = ed.edit:GetText()
  ed.edit:SetText(first .. "\nALL: my own line")
  UI:OpenBossEditor(RLP, 2)
  ok(ed.i == 2 and ed.edit:GetText() == BC:EditText(RLP, 2) and plain(ed.note:GetText()):find("What you typed for Melidrussa Chillworn is kept, not saved", 1, true),
    "109: Edit on another boss says your text is kept: " .. plain(ed.note:GetText()))
  UI:OpenBossEditor(RLP, 1)
  ok(ed.edit:GetText() == first .. "\nALL: my own line" and plain(ed.note:GetText()):find("what you typed before, not saved yet", 1, true) and not BC:IsEdited(RLP, 1),
    "109: and that card brings it back, still unsaved")
  ed:Hide()   -- Escape
  UI:OpenBossEditor(RLP, 1)
  ok(ed.edit:GetText() == first .. "\nALL: my own line", "109: Escape keeps it too")
  ed.cancel:Click(); UI:OpenBossEditor(RLP, 1)
  ok(ed.edit:GetText() == first and plain(ed.note:GetText()) == "", "109: Cancel drops it")
  ed.edit:SetText("ALL: saved line"); ed.save:Click(); UI:OpenBossEditor(RLP, 1)
  ok(ed.edit:GetText() == "ALL: saved line" and plain(ed.note:GetText()) == "Your edited version. Reset to default to undo.", "109: Save saves it, and nothing is left over: " .. plain(ed.note:GetText()))
  UI:OpenBossEditor(RLP, 2)
  ok(plain(ed.note:GetText()) == "", "109: nothing typed, nothing said")
  -- The note sits over the buttons, on as many lines as it needs, and the text box ends above it.
  local function boxBottom() local b = 0 for _, p in ipairs(rawget(ed.box, "_points")) do if p[1] == "BOTTOMRIGHT" then b = p[3] end end return b end
  ok(boxBottom() == 44, "109: no note: the text box has the room (" .. tostring(boxBottom()) .. ")")
  local lines = BC.Lines
  BC.Lines = function(s, a, b) return (lines(s, a, b)), true, true end
  ed.note.GetStringHeight = function() return 24 end
  UI:OpenBossEditor(RLP, 1)
  ok(plain(ed.note:GetText()):find("The built-in card has been updated since you edited this one. Reset to see the new version.", 1, true) and boxBottom() == 70,
    "109: the update note has its own room above the buttons (" .. tostring(boxBottom()) .. ")")
  BC.Lines = lines
  ed:Hide()
  ROSTER = {}
end

-- The tour's card and the tips: sized for their text the first time, and placed again when the
-- page under them changes shape.
do
  KEEP_TOUR, KEEP_TIPS, KEEP_VIEW = true, true, true
  local ROSTER0, LISTING0, APPLICANTS0 = ROSTER, LISTING, APPLICANTS
  ROSTER = { player = { guid = "P-1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" } }
  LISTING, APPLICANTS, ACTIVE_CHALLENGE, INSTANCE, TIMERS = nil, {}, nil, nil, {}
  EnsembleDB = nil
  local e = boot()
  e.db.levelAsked = true
  local UI, Tour = e.UI, e.Tour
  -- The game measures a text without a width as one line.
  local make = Tour.MakeCallout
  Tour.MakeCallout = function(self, parent)
    local f = make(self, parent)
    for _, t in ipairs({ f.title, f.body }) do
      t._w = 0
      t.GetStringHeight = function(s) return s._w > 0 and 12 * math.ceil(#s:GetText() * 6 / s._w) or 12 end
    end
    return f
  end
  UI:Show(); RunTimers()
  local f = Tour.frame
  local function need() return 10 + f.title:GetStringHeight() + 6 + f.body:GetStringHeight() + 14 + 22 + 10 end
  ok(Tour.step == 1 and f:GetHeight() == need() and f:GetHeight() > 150, "109: the first card of the tour has room for its text (" .. f:GetHeight() .. ")")
  -- The Applicants step: listing the group turns the note into a column, and the card follows it.
  local boxes
  local place = Tour.Place
  Tour.Place = function(t, ...) boxes = t; return place(t, ...) end
  local function at(frame, l, r, t, b) frame._left, frame._right, frame._top, frame._bottom = l, r, t, b end
  at(UI.frame, 0, 952, 630, 0)
  f.next:Click(); RunTimers()
  at(UI.ap.left, 12, 940, 560, 480); UI:Refresh()
  ok(Tour.step == 2 and f.placed == "below" and boxes.b == 480, "109: not hosting: the card is under the note (" .. tostring(f.placed) .. ")")
  at(UI.ap.left, 12, 452, 560, 60); UI:Refresh()
  ok(f.placed == "right" and boxes.r == 452, "109: the page turned into a column under it: the card moves beside it (" .. tostring(f.placed) .. ")")
  Tour:Stop(); boxes = nil; UI:Refresh()
  ok(boxes == nil, "109: nothing is placed once the tour is over")
  -- A tip is measured the same way, and follows its target too.
  e.db.tipsSeen = {}
  for _, t in ipairs(Tour.TIPS) do if t.id ~= "bosswindow" then e.db.tipsSeen[t.id] = true end end
  at(UIParent, 0, 1920, 1080, 0)
  e.BossWindow:Show(); RunTimers()
  f = Tour.tip
  ok(Tour.tipShowing and Tour.tipShowing.id == "bosswindow" and f:GetHeight() == need(), "109: the first tip has room for its text (" .. f:GetHeight() .. ")")
  at(e.BossWindow.frame, 1500, 1820, 900, 700); UI:Refresh()
  ok(f.placed == "below" and boxes and boxes.b == 700, "109: and stays by its window")
  Tour:HideTip(); e.BossWindow:Hide(true); UI:Hide()
  UIParent._left, UIParent._right, UIParent._top, UIParent._bottom = nil, nil, nil, nil
  KEEP_TOUR, KEEP_TIPS, KEEP_VIEW = nil, nil, nil
  ROSTER, LISTING, APPLICANTS = ROSTER0, LISTING0, APPLICANTS0
  EnsembleDB = nil
end

-- The full-group view in the docked panel: tall enough for "Group after" under the names when the
-- panel is narrow, and as before when it's wide.
do
  local ROSTER0, LISTING0, APPLICANTS0 = ROSTER, LISTING, APPLICANTS
  ROSTER = { player = { guid = "P1", name = "Me", class = "PALADIN", spec = 70, role = "DAMAGER" } }
  OWNED_KEY, OWNED_LEVEL, INSTANCE, ACTIVE_CHALLENGE, TIMERS = 250, 12, nil, nil, {}
  LISTING, LISTING_INFO = "Temple of Sethraliss (Mythic Keystone)", { isMythicPlusActivity = true, categoryID = 2 }
  APPLICANTS = {}
  for i, s in ipairs({ { "WARRIOR", "TANK", 73 }, { "SHAMAN", "HEALER", 264 }, { "MAGE", "DAMAGER", 63 }, { "DRUID", "DAMAGER", 102 } }) do
    APPLICANTS[i] = { { name = "Applicant" .. i .. "-Realm", class = s[1], role = s[2], spec = s[3], score = 2900 + i * 20, ilvl = 330 } }
  end
  for _, side in ipairs({ "right", "below" }) do
    EnsembleDB = nil
    local e = boot()
    local UI = e.UI
    e.db.settings.fill.level, e.db.settings.fill.levelBy, e.db.settings.fill.wait = "standard", nil, 0
    e.db.settings.finderPanel.side = side
    UI:Show("applicants"); e.Tracker:RequestUpdate(0); RunTimers(); UI:Refresh()
    e.FillGroup:SetArmed(true); e.FillGroup:CheckAutoFill(); RunTimers(); UI.frame:Hide()
    PVEFrame._shown = true; PVEFrame._w = 563; UI:UpdateFinderPanel(); RunTimers()
    local v = UI.fp.planView
    ok(v:IsShown(), "109: the docked panel shows the full group (" .. side .. ")")
    local _, breaks = tostring(v.side:GetText()):gsub("\n", "")
    local lines = breaks + 1
    v.side.GetStringHeight = function() return 11 * lines end
    UI:RefreshFinderPanel()
    local top
    for _, p in ipairs(rawget(v.side, "_points")) do if p[1] == "TOPLEFT" then top = -p[3] end end
    -- The buttons are 24 high, 8 up; the note beside them ends at the same height.
    ok(lines >= 3 and top + 11 * lines + 8 <= UI.fp:GetHeight() - 32, "109: Group after ends above the buttons (" .. side .. ": " .. (top + 11 * lines) .. " of " .. UI.fp:GetHeight() .. ")")
    ok(side == "below" or top == 112, "109: narrow: it's under the four names")
    if side == "below" then ok(top == 36 and UI.fp:GetHeight() == 176, "109: wide: beside them, at the same height as before") end
    PVEFrame._shown = false; UI:UpdateFinderPanel(); e.FillGroup:SetArmed(false)
  end
  PVEFrame._w = 100
  OWNED_KEY, OWNED_LEVEL, LISTING_INFO = nil, nil, nil
  ROSTER, LISTING, APPLICANTS = ROSTER0, LISTING0, APPLICANTS0
  EnsembleDB = nil
end

-- "Show explanations" says where it does something, and does it there.
do
  KEEP_VIEW = true
  EnsembleDB = nil
  local e = boot()
  local UI = e.UI
  local function clean(t) return (tostring(t or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  UI:OpenSettings("general"); RunTimers()
  local box
  for _, c in ipairs(UI.checks) do if c.label:GetText() == "Show explanations in the Everything view" then box = c end end
  ok(box and box.tip:find("in Everything and in a gap you open in Essentials", 1, true), "109: the setting's name and hover say where it applies")
  local function dump(L) local t = {} for i = 1, L.used do t[#t + 1] = clean(L.pool[i]:GetText()) end return table.concat(t, "\n") end
  -- What each place says with the setting on and off.
  local function both(draw)
    e.db.settings.explain = true; local on = draw()
    e.db.settings.explain = false; local off = draw()
    return on, off
  end
  e:SetManualDungeon("TempleOfSethraliss"); e.db.currentComp[1] = 73
  local function plan(view) return function() e.db.settings.view.plan = view; UI:Show("plan"); UI:Refresh(); RunTimers(); return dump(UI.pl.list) end end
  local on, off = both(plan("everything"))
  ok(#off < #on and on:find("Dispel every one or it stuns on expiry.", 1, true) and not off:find("Dispel every one or it stuns on expiry.", 1, true), "109: Everything on Plan: off takes the teaching text away")
  on, off = both(plan("essentials"))
  ok(on == off and #on > 100, "109: Essentials keeps its text either way, as the hover says")
  UI:Show("composition"); RunTimers()
  UI:SetOpen("gap:dispel_poison", true)
  on, off = both(function() UI:Refresh(); return dump(UI.cp.ready) end)
  ok(on:find("> See all needs", 1, true) and on:find("Removes Poisons", 1, true) and #off < #on, "109: a gap opened in Essentials follows it")
  UI:Hide()
  KEEP_VIEW = nil; EnsembleDB = nil
end

-- A member whose spec isn't known yet is asked about again until it is.
do
  local ROSTER0, LISTING0, APPLICANTS0, realCan, realTimer, oldInspect = ROSTER, LISTING, APPLICANTS, CanInspect, C_Timer.NewTimer, InspectFrame
  ROSTER = { player = { guid = "P1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" },
             party1 = { guid = "P2", name = "Ann", class = "WARRIOR", role = "TANK" },
             party2 = { guid = "P3", name = "Bob", class = "PRIEST", role = "HEALER" } }
  LISTING, APPLICANTS, INSPECT_CACHE, NOTIFIED, TIMERS = nil, {}, {}, {}, {}
  -- Timers that wait for their time, with NOW as the clock.
  local pending = {}
  C_Timer.NewTimer = function(sec, fn)
    local t = { at = NOW + sec, fn = fn }
    function t:Cancel() self.canceled = true end
    pending[#pending + 1] = t
    return t
  end
  local function live() local n = 0 for _, t in ipairs(pending) do if not t.canceled and not t.done then n = n + 1 end end return n end
  local function wait(sec)
    for _ = 1, sec * 4 do
      NOW = NOW + 0.25
      for _, t in ipairs({ unpack(pending) }) do if not t.canceled and not t.done and t.at <= NOW then t.done = true; t.fn() end end
      for i = #pending, 1, -1 do if pending[i].done or pending[i].canceled then table.remove(pending, i) end end
      RunTimers()
    end
  end
  EnsembleDB = nil
  local e = boot()
  local T = e.Tracker
  local function fire(ev, ...) for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev, ...) end end end
  local function spec(name) for _, m in ipairs(T.members) do if m.name == name then return m.specID end end end
  local near = {}
  CanInspect = function(u) return near[u] or false end
  T:Acquire("test"); wait(5)
  ok(#NOTIFIED == 0 and not spec("Ann") and live() == 1, "109: out of range: nobody inspected, and one timer waits")
  -- Ann comes into range, and no roster event says so. Her first inspect gets no answer.
  near.party1 = true
  wait(15)
  ok(#NOTIFIED == 1 and NOTIFIED[1] == "party1", "109: in range now: asked within 15 seconds (" .. #NOTIFIED .. ")")
  wait(30)
  local asked = #NOTIFIED
  ok(asked >= 2 and asked <= 4, "109: no answer: asked again, every 12 seconds or so (" .. asked .. " in 45 seconds)")
  -- In combat: nothing is asked and nothing waits; the end of the fight starts it again.
  local oldLock = InCombatLockdown
  InCombatLockdown = function() return true end
  wait(15); NOTIFIED = {}
  wait(120)
  ok(#NOTIFIED == 0, "109: never in combat (" .. #NOTIFIED .. ")")
  InCombatLockdown = oldLock
  fire("PLAYER_REGEN_ENABLED"); wait(15)
  ok(#NOTIFIED >= 1, "109: again after the fight")
  -- With the Inspect window open its player stays the one inspected.
  wait(10)
  InspectFrame = { IsShown = function() return true end }
  NOTIFIED = {}; wait(60)
  ok(#NOTIFIED == 0, "109: never while the Inspect window is open")
  InspectFrame = nil
  wait(20); ok(#NOTIFIED >= 1, "109: again once it's closed")
  -- Both answer: known, and nothing is left running.
  near.party2 = true
  INSPECT_CACHE = { P2 = 73, P3 = 257 }
  wait(20); fire("INSPECT_READY", "P2"); fire("INSPECT_READY", "P3"); wait(20)
  ok(spec("Ann") == 73 and spec("Bob") == 257, "109: the specs arrive")
  NOTIFIED = {}; wait(120)
  ok(#NOTIFIED == 0 and live() == 0, "109: everyone known: nothing asked, no timer (" .. #NOTIFIED .. ", " .. live() .. ")")
  -- Hidden by the game (in a key): one answer is enough, it isn't asked for over and over.
  local hidden = {}
  local oldSecret, oldGet = issecretvalue, GetInspectSpecialization
  issecretvalue = function(v) return v == hidden end
  GetInspectSpecialization = function(u) if u == "party3" then return hidden end return oldGet(u) end
  ROSTER.party3 = { guid = "P4", name = "Cal", class = "ROGUE", role = "DAMAGER" }; near.party3 = true
  fire("GROUP_ROSTER_UPDATE"); wait(5)
  fire("INSPECT_READY", "P4"); wait(5); NOTIFIED = {}; wait(120)
  ok(#NOTIFIED == 0 and not spec("Cal"), "109: an answer the game hides isn't asked for again (" .. #NOTIFIED .. ")")
  issecretvalue, GetInspectSpecialization = oldSecret, oldGet
  INSPECT_CACHE.P4 = 260
  fire("PLAYER_ENTERING_WORLD"); wait(20)
  ok(spec("Cal") == 260, "109: after the next loading screen it's read")
  -- Nobody holds the tracker: nothing runs.
  ROSTER.party4 = { guid = "P5", name = "Dee", class = "DRUID", role = "DAMAGER" }
  fire("GROUP_ROSTER_UPDATE"); wait(5)
  ok(live() > 0, "109: an unknown member keeps it going")
  T:Release("test"); ok(live() == 0, "109: let go of, the tracker leaves no timer")
  C_Timer.NewTimer, CanInspect, InspectFrame, TIMERS = realTimer, realCan, oldInspect, {}
  INSPECT_CACHE, NOTIFIED = {}, {}
  ROSTER, LISTING, APPLICANTS = ROSTER0, LISTING0, APPLICANTS0
end

-- The game's newer functions first, the deprecated globals behind them; and the checks follow.
do
  local ROSTER0 = ROSTER
  ROSTER = { player = { guid = "P1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" },
             party1 = { guid = "P2", name = "Ann", class = "WARRIOR", role = "NONE" } }
  local oldGet, oldIn, oldC = GetInspectSpecialization, IsEncounterInProgress, C_InstanceEncounter
  local function problems(e) return table.concat(e.Verify:Report().problems, "\n") end
  INSPECT_CACHE = { P2 = 71 }
  C_SpecializationInfo.GetInspectSpecialization = function(u) return u == "party1" and 73 or 0 end
  C_InstanceEncounter = { IsEncounterInProgress = function() return true end }
  EnsembleDB = nil
  local e = boot()
  local function annSpec() e.Tracker:Acquire("test"); e.Tracker:Rescan(); local id for _, m in ipairs(e.Tracker.members) do if m.name == "Ann" then id = m.specID end end e.Tracker:Release("test"); return id end
  ok(annSpec() == 73, "109: party specs come from C_SpecializationInfo first (" .. tostring(annSpec()) .. ")")
  ok(e.BossCards.EncounterRunning() == true, "109: a running boss fight from C_InstanceEncounter first")
  ok(not problems(e):find("InspectSpec", 1, true) and not problems(e):find("EncounterInProgress", 1, true), "109: and the report has no problem with either")
  -- The old globals are gone: still fine, and not a problem in the report.
  GetInspectSpecialization, IsEncounterInProgress = nil, nil
  e = boot()
  ok(annSpec() == 73 and e.BossCards.EncounterRunning() == true, "109: without the old globals nothing changes")
  ok(not problems(e):find("GetInspectSpecialization", 1, true) and not problems(e):find("IsEncounterInProgress", 1, true), "109: and the report still has no problem")
  -- Neither: no error, and the report says what's missing.
  C_SpecializationInfo.GetInspectSpecialization, C_InstanceEncounter = nil, nil
  e = boot()
  ok(annSpec() == nil and e.BossCards.EncounterRunning() == false, "109: neither one: unknown, no error")
  ok(problems(e):find("missing: C_SpecializationInfo.GetInspectSpecialization / GetInspectSpecialization", 1, true)
    and problems(e):find("C_InstanceEncounter.IsEncounterInProgress / IsEncounterInProgress missing", 1, true), "109: the report names both")
  GetInspectSpecialization, IsEncounterInProgress, C_InstanceEncounter = oldGet, oldIn, oldC
  e = boot()
  ok(annSpec() == 71 and not problems(e):find("InspectSpec", 1, true) and not problems(e):find("EncounterInProgress", 1, true), "109: only the old ones: used as before, and no problem in the report")
  INSPECT_CACHE, ROSTER, TIMERS = {}, ROSTER0, {}
end

-- Your own spec changes while you're alone: the open tab and the listings on screen follow.
do
  local ROSTER0 = ROSTER
  KEEP_VIEW = true
  ROSTER = { player = { guid = "P1", name = "Me", class = "PALADIN", spec = 66, role = "NONE" } }
  LISTING, OWNED_KEY, OWNED_LEVEL, EnsembleDB = nil, 249, 12, nil
  local e = boot()
  local UI = e.UI
  local function fire(ev, ...) for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev, ...) end end end
  UI:Show("dungeons"); RunTimers()
  local redrawn, stale = 0, nil
  e.FinderSearch.RefreshAll = function() redrawn = redrawn + 1 end
  ok(UI.pp.roleBtns.YOU.text:GetText() == "You: Tank" and not e.Tracker.enabled, "109: alone, a tank")
  ROSTER.player.spec = 65
  fire("PLAYER_SPECIALIZATION_CHANGED", "player"); fire("TRAIT_CONFIG_UPDATED", 1); RunTimers()
  ok(UI.pp.roleBtns.YOU.text:GetText() == "You: Healer", "109: healer now, and the Dungeon tab says so: " .. tostring(UI.pp.roleBtns.YOU.text:GetText()))
  ok(redrawn == 1, "109: the listings on screen are rated again, once (" .. redrawn .. ")")
  fire("PLAYER_SPECIALIZATION_CHANGED", "party1"); RunTimers()
  ok(redrawn == 1, "109: a party member's change isn't yours")
  UI:Hide()
  OWNED_KEY, OWNED_LEVEL, KEEP_VIEW, ROSTER = nil, nil, nil, ROSTER0
end

-- A listing that loads late after a /reload opens nothing; a new one right after it does.
do
  local ROSTER0, LISTING0 = ROSTER, LISTING
  ROSTER = { player = { guid = "P1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" } }
  local KEY = "Altar of Fangs (Mythic Keystone)"
  local function start(armed)
    EnsembleDB, LISTING, TIMERS = nil, nil, {}
    local e = boot()
    e.db.settings.fill.autoArm = armed or nil
    local function fire(ev, ...) for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev, ...) end end RunTimers() end
    fire("PLAYER_ENTERING_WORLD", false, true)
    return e, fire, function() return e.UI.frame ~= nil and e.UI.frame:IsShown() end
  end
  local e, fire, open = start(true)
  NOW = NOW + 1; LISTING = KEY; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", false)
  ok(not open(), "109: a listing that loads a second after a /reload opens nothing")
  ok(e.FillGroup.armed and e.UI.listedKey == "AltarOfFangs", "109: but it counts as listed")
  fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", false); ok(not open(), "109: nor does its next update")
  NOW = NOW + 60; LISTING = nil; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE"); LISTING = KEY; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", true)
  ok(open() and e.UI.currentTab == "applicants", "109: the next one you make opens it")
  e.UI:Hide(); e.FillGroup:SetArmed(false)
  e, fire, open = start()
  NOW = NOW + 1; LISTING = KEY; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", true)
  ok(open() and e.UI.currentTab == "applicants", "109: a new listing right after a login opens it, as before")
  e.UI:Hide()
  e, fire, open = start()
  NOW = NOW + 10; LISTING = KEY; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE")
  ok(open(), "109: later on the event's argument isn't needed")
  e.UI:Hide()
  ROSTER, LISTING = ROSTER0, LISTING0
end

-- A Battle.net friend whose realm the game doesn't say is left out instead of getting your realm.
do
  local oldNum, oldBN, ROSTER0 = BNGetNumFriends, C_BattleNet, ROSTER
  ROSTER = { player = { guid = "P1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" } }
  EnsembleDB = nil
  local e = boot()
  local G = { { "Bob", "Stormrage" }, { "Cat" }, { "Dee", "" }, { "Eve", "Area 52" } }
  BNGetNumFriends = function() return #G, #G end
  C_BattleNet = {
    GetFriendNumGameAccounts = function() return 1 end,
    GetFriendGameAccountInfo = function(i)
      return { characterName = G[i][1], realmName = G[i][2], isOnline = true, clientProgram = "WoW", wowProjectID = 1,
        isInCurrentRegion = true, classFilename = "MAGE", characterLevel = 90 }
    end,
  }
  local names = {}
  for _, x in ipairs(e.Friends:List({ offline = true })) do if x.source == "bnet" then names[#names + 1] = x.full end end
  table.sort(names)
  ok(table.concat(names, " ") == "Bob-Stormrage Eve-Area52", "109: no realm, no guess: " .. table.concat(names, " "))
  BNGetNumFriends, C_BattleNet, ROSTER = oldNum, oldBN, ROSTER0
end

-- A dungeon picked in a season that is over: back to Auto.
do
  local ROSTER0 = ROSTER
  ROSTER = { player = { guid = "P1", name = "Me", class = "MAGE", spec = 63, role = "DAMAGER" } }
  OWNED_KEY, OWNED_LEVEL = 249, 12
  for _, c in ipairs({ { "GoneDungeon", "AUTO", "KingsRest" }, { "MurderRow", "MurderRow", "MurderRow" }, { "NONE", "NONE" }, { "AUTO", "AUTO", "KingsRest" } }) do
    EnsembleDB = { selectedDungeon = c[1] }
    local e = boot()
    ok(e.db.selectedDungeon == c[2] and e:GetEffectiveDungeon(false) == c[3], "109: a saved pick of " .. c[1] .. " gives " .. tostring((e:GetEffectiveDungeon(false))))
  end
  OWNED_KEY, OWNED_LEVEL, EnsembleDB, ROSTER = nil, nil, nil, ROSTER0
end

-- 107. Review fixes: ratings and needs
-- Ratings, suggestions and listings (AN-1 to AN-19, UI-11), and what the game hides during a key
-- (MK-1, MK-2) and the work a joining player costs (MK-7).
do
  local saved = { ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES }
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 72, role = "DAMAGER" } }
  LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = nil, {}, nil, nil, {}
  KEEP_VIEW = true
  local e = boot()
  KEEP_VIEW = nil
  local A, UD, DD, Fit, LF, UI = e.Analysis, e.UD, e.Dungeons, e.ApplicantFit, e.ListingFit, e.UI
  local defs = e.db.settings
  local function plain(s) return (tostring(s):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t%s*", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  local ids = {}
  for id, p in pairs(UD.specs) do ids[UD:SpecName(id) .. " " .. p.class] = id end
  -- "Holy PRIEST" -> a member; the extra fields go on it.
  local function M(text, extra)
    local id = assert(ids[text], text)
    local p = UD:GetSpec(id)
    local m = { specID = id, classFile = p.class, role = p.role, label = UD:SpecName(id) .. " " .. UD:ClassName(p.class), name = "Ann" }
    for k, v in pairs(extra or {}) do m[k] = v end
    return m
  end
  local function G(...) local t = {} for i, x in ipairs({ ... }) do t[i] = type(x) == "table" and x or M(x) end return t end
  local function judge(group, dungeonKey, level, apps, settings)
    local ctx = Fit:BuildContext(group, dungeonKey, settings or defs, level)
    return Fit:Evaluate(ctx, { applicantID = 1, members = apps }), ctx
  end
  -- The first line of a list (texts, or tables with a text) that holds `text`.
  local function line(list, text)
    for _, x in ipairs(list or {}) do
      local t = plain(type(x) == "table" and (x.long or x.text) or x)
      if t:find(text, 1, true) then return t, x end
    end
  end
  local function lines(list) local t = {} for i = 1, list.used do t[i] = plain(list.pool[i]:GetText()) end return table.concat(t, "\n") end

  -- AN-1: "OK if the last slot brings ..." names what's still missing, and only with one slot left.
  local ev, ctx = judge(G("Vengeance DEMONHUNTER", "Marksmanship HUNTER", "Restoration SHAMAN"), "AltarOfFangs", 6, G("Fury WARRIOR"))
  ok(ev.headline == "OK if the last slot brings Battle resurrection (e.g. Balance Druid)", "AN-1: everything the last slot has to bring: " .. ev.headline)
  ok(ev.groupAfter.text:find("1 missing (Battle resurrection),", 1, true) and ev.groupAfter.text:find("1 slot open", 1, true), "AN-1: the same need as Group after: " .. ev.groupAfter.text)
  ev = judge(G("Windwalker MONK", "Protection WARRIOR", "Elemental SHAMAN"), "VoidscarArena", 3, G("Mistweaver MONK"))
  ok(ev.headline == "OK if the last slot brings Battle resurrection (e.g. Feral Druid)", "AN-1: not \"brings no battle rez\": " .. ev.headline)
  ev = judge(G("Vengeance DEMONHUNTER", "Fire MAGE", "Subtlety ROGUE"), "RubyLifePools", 10, G("Elemental SHAMAN"))
  ok(ev.headline:find("Battle resurrection, Magic dispel and External defensive (e.g.", 1, true), "AN-1: three needs read as a list: " .. ev.headline)
  local lastSlot, wrong = 0, nil
  for _, dk in ipairs(DD.order) do
    for _, pair in ipairs({ { "Protection WARRIOR", "Subtlety ROGUE" }, { "Vengeance DEMONHUNTER", "Fire MAGE" }, { "Protection PALADIN", "Holy PRIEST" },
        { "Mistweaver MONK", "Havoc DEMONHUNTER" } }) do
      for _, x in ipairs({ "Assassination ROGUE", "Arms WARRIOR", "Shadow PRIEST" }) do
        local g = G(pair[1], pair[2])
        ev = judge(g, dk, 10, G(x))
        if ev.headline:find("last slot", 1, true) then wrong = "two slots open: " .. dk end
        g[3] = M("Marksmanship HUNTER")
        ev = judge(g, dk, 10, G(x))
        if ev.headline:find("last slot", 1, true) then
          lastSlot = lastSlot + 1
          for _, row in ipairs(A:Readiness(ev.after, defs).risks) do
            if row.status == "missing" and not ev.headline:find(row.label, 1, true) then wrong = ev.headline .. " | " .. ev.groupAfter.text end
          end
        end
      end
    end
  end
  ok(lastSlot > 0 and not wrong, "AN-1: never with two slots open, never without a missing need: " .. tostring(wrong or lastSlot))

  -- AN-2: "Fills ... gap" only when nothing is left, thin needs included.
  ev = judge(G("Protection WARRIOR", "Destruction WARLOCK", "Frost DEATHKNIGHT", "Preservation EVOKER"), "AltarOfFangs", 7, G("Beast Mastery HUNTER"))
  ok(plain(ev.headline):find("^Fills your only gap: Freedom") and ev.groupAfter.text == "Ready" and ev.onlyGap, "AN-2: the only gap: " .. plain(ev.headline))
  ev = judge(G("Restoration DRUID", "Protection PALADIN", "Feral DRUID"), "AltarOfFangs", 5, G("Augmentation EVOKER"))
  ok(plain(ev.headline) == "Fills all your gaps: Bloodlust / Heroism, Group defensive, Interrupt" and ev.groupAfter.text:find("^Ready"), "AN-2: all of them, Bloodlust too: " .. plain(ev.headline))
  ev = judge(G("Windwalker MONK", "Preservation EVOKER", "Assassination ROGUE", "Protection PALADIN"), "TempleOfSethraliss", 5, G("Elemental SHAMAN"))
  ok(plain(ev.headline) == "Leaves nothing missing: covers Purge (enemy Magic) for Accumulate Charge" and ev.groupAfter.status == "thin" and ev.onlyGap,
    "AN-2: thin needs left: " .. plain(ev.headline) .. " | " .. ev.groupAfter.text)
  ev = judge(G("Destruction WARLOCK", "Protection PALADIN", "Demonology WARLOCK", "Subtlety ROGUE"), "TheBlindingVale", 8, G("Holy PALADIN"))
  ok(not ev.onlyGap and not ev.headline:find("gap", 1, true) and ev.groupAfter.text:find("1 missing (Bloodlust / Heroism)", 1, true),
    "AN-2: Bloodlust still missing: no \"only gap\": " .. plain(ev.headline))
  ev = judge(G("Blood DEATHKNIGHT", "Restoration SHAMAN", "Subtlety ROGUE", "Windwalker MONK"), "KingsRest", nil, G("Beast Mastery HUNTER"))
  ok(plain(ev.headline) == "Fills all your gaps: Bleed cleanse with an external defensive, External defensive", "AN-2/5: a gap answered another way says how: " .. plain(ev.headline))

  -- AN-3: a premade one slot too big.
  ev, ctx = judge(G("Protection WARRIOR", "Holy PRIEST", "Fury WARRIOR", "Assassination ROGUE"), "MurderRow", 10,
    { M("Subtlety ROGUE"), M("Affliction WARLOCK", { name = "Bob" }) })
  ok(ev.roleConflict and ev.headline == "Only 1 DPS slot open, and 2 of them are DPS", "AN-3: one slot for two: " .. ev.headline)
  ok(line(Fit:ScoreSteps(ctx, ev), "There isn't an open slot for each of them, so the score is capped at 15"), "AN-3: and in \"Why N?\"")
  ev = judge(G("Protection WARRIOR", "Holy PRIEST"), "MurderRow", 10, G("Blood DEATHKNIGHT"))
  ok(ev.headline == "No open Tank slot - you already have a tank", "AN-3: a full role reads as before")

  -- AN-4: the kick count is credited to whoever completes it. AN-14: missing to thin is "partly".
  local g = G("Holy PRIEST")
  ev = judge(g, "KingsRest", 10, G("Protection WARRIOR"))
  ok(line(ev.dungeonFixes, "Adds a kick (1 of 3 wanted)") and not line(ev.dungeonFixes, "kick rotation"), "AN-4: the first kick doesn't complete the rotation")
  ok(line(ev.dungeonFixes, "Partly covers Interrupt for Bind Soul") and not line(ev.dungeonFixes, "Covers Interrupt for Bind Soul"), "AN-14: one of two kicks covers it partly")
  ok(line(ev.dungeonFixes, "Covers Interrupt for Deathly Roar"), "AN-14: a cast that's answered now is covered")
  ok(line(ev.breakdown, "partly covers Interrupt for Bind Soul") and line(ev.breakdown, "covers Interrupt for Deathly Roar"), "AN-14: the points say the same")
  g = G("Holy PRIEST", "Protection WARRIOR", "Arms WARRIOR")
  ev = judge(g, "KingsRest", 10, G("Fire MAGE"))
  ok(ev.headline == "Brings the kick rotation up to what Kings' Rest wants" and ev.after.interrupts.short == 3, "AN-4: the third kick completes it: " .. plain(ev.headline))
  local function reasons(dungeonKey, role, classFile, ...)
    for _, o in ipairs((A:SuggestClassesUncached(A:RosterToSlots(G(...)), e.SLOT_ROLES, dungeonKey, defs, 40))) do
      for _, c in ipairs(o.role == role and o.classes or {}) do if c.classFile == classFile then return c.reasons end end
    end
    return {}
  end
  local why = reasons("KingsRest", "TANK", "DRUID", "Holy PRIEST")
  ok(line(why, "adds a kick (1 of 3 wanted)") and not line(why, "kick count up"), "AN-4: suggestions: the first kick is one of three")
  ok(line(why, "partly covers Interrupt for Hex Volley"), "AN-14: suggestions: partly")
  ok(line(reasons("KingsRest", "DAMAGER", "SHAMAN", "Holy PRIEST", "Protection WARRIOR", "Arms WARRIOR"), "brings your kick count up to what Kings' Rest wants"), "AN-4: suggestions: the third completes it")

  -- AN-5: nobody is credited with a need they can't do.
  ev = judge(G("Restoration SHAMAN", "Fire MAGE"), "MurderRow", 12, G("Protection WARRIOR"))
  ok(line(ev.dungeonFixes, "Heartstop Poison with an external defensive") and not line(ev.dungeonFixes, "Poison dispel"), "AN-5: a Warrior has no Poison dispel: " .. plain(ev.headline))
  ok(line(ev.breakdown, "Heartstop Poison with an external defensive") and not line(ev.breakdown, "Poison dispel"), "AN-5: nor in the points")
  why = reasons("RubyLifePools", "TANK", "MONK", "Fire MAGE")
  ok(line(why, "covers Cold Claws with a freedom effect") and not line(why, "Magic dispel for Cold Claws"), "AN-5: suggestions say what answers it")
  local bad
  for _, dk in ipairs(DD.order) do
    for _, req in ipairs(DD.list[dk].requirements) do
      for _, a in ipairs(req.alt or {}) do if not UD.CAP_WITH[a] then bad = a end end
    end
  end
  ok(not bad, "AN-5: every alternative in the dungeon data has its words: " .. tostring(bad))

  -- AN-10: the best way to fill the rest never names a class twice in a role.
  local twice, filled = nil, 0
  for _, dk in ipairs(DD.order) do
    for _, x in ipairs({ "Holy PRIEST", "Preservation EVOKER", "Brewmaster MONK" }) do
      ev, ctx = judge(G("Fury WARRIOR"), dk, 10, G(x))
      local _, picks = Fit:BestPartners(ctx, ev)
      local seen = { ["DAMAGER:WARRIOR"] = true }
      for _, id in ipairs(picks or {}) do
        local p = UD:GetSpec(id)
        filled = filled + 1
        if seen[p.role .. ":" .. p.class] then twice = dk .. ": " .. table.concat(ev.bestPartners, ", ") end
        seen[p.role .. ":" .. p.class] = true
      end
    end
  end
  ok(filled == #DD.order * 3 * 3 and not twice, "AN-10: no class twice in a role: " .. tostring(twice or filled))

  -- AN-11: a run of this dungeon never counts less than none. AN-13: the coaching note.
  local none = Fit:Experience({ { bestHere = { level = 0, timed = false } } }, 12)
  for _, x in ipairs({ { 1, true }, { 4, true }, { 1, false }, { 8, false } }) do
    local r = Fit:Experience({ { bestHere = { level = x[1], timed = x[2] } } }, 12)
    ok(r.points >= none.points, "AN-11: +" .. x[1] .. (x[2] and " timed" or " over time") .. ": " .. r.points .. ", no run: " .. none.points)
  end
  local party = G("Protection WARRIOR", "Destruction WARLOCK", "Frost DEATHKNIGHT", "Preservation EVOKER")
  local function coached(level, timed) return judge(party, "AltarOfFangs", 5, { M("Beast Mastery HUNTER", { bestHere = { level = level, timed = timed } }) }).coaching end
  ok(coached(14, false) == nil, "AN-13: +14 over time isn't \"less experienced\" at +5")
  ok(coached(2, true) and coached(0, false), "AN-13: +2 and no run still are")
  ev = judge(G("Fury WARRIOR", "Devourer DEMONHUNTER", "Holy PRIEST", "Balance DRUID"), "KingsRest", 6, { M("Guardian DRUID", { bestHere = { level = 2, timed = true } }) })
  ok(ev.flat and ev.fitScore >= DD.HEURISTICS.FIT_GOOD and not ev.coaching and line(ev.notes, "decide on experience"), "AN-13: not \"a strong fit\" where every pick is the same")

  -- AN-12: a member whose spec isn't read yet takes a slot their class can play, DPS first.
  local friend = { classFile = "MAGE", label = "Friend", pending = true }
  local slots = A:RosterToSlots({ M("Fury WARRIOR"), friend })
  ok(slots[1] == nil and slots[2] == nil and slots[4] == friend, "AN-12: a Mage isn't put in the tank slot")
  local open = Fit:OpenRoles({ M("Fury WARRIOR"), friend })
  ok(open.TANK == 1 and open.HEALER == 1 and open.DAMAGER == 1, "AN-12: the tank is still open")
  slots = A:RosterToSlots(G("Fury WARRIOR", "Arms WARRIOR", "Fire MAGE", { classFile = "HUNTER", label = "F" }, { classFile = "PRIEST", label = "G" }))
  ok(slots[2] and slots[2].classFile == "PRIEST" and slots[1] and slots[1].classFile == "HUNTER", "AN-12: five members always have five slots")
  -- AN-15: the role the group gave counts, not the spec's.
  local dk = M("Blood DEATHKNIGHT", { role = "DAMAGER" })
  open = Fit:OpenRoles({ M("Fury WARRIOR"), dk })
  ok(open.TANK == 1 and open.HEALER == 1 and open.DAMAGER == 1, "AN-15: a tank spec queued as DPS takes a DPS slot")
  ev = judge({ M("Fury WARRIOR"), dk }, "KingsRest", 10, G("Protection PALADIN"))
  ok(not ev.roleConflict and ev.groupAfter.text:find("2 slots open", 1, true), "AN-15: a tank can join them: " .. ev.groupAfter.text)
  open = Fit:OpenRoles(G("Protection WARRIOR", "Blood DEATHKNIGHT"))
  ok(open.TANK + open.HEALER + open.DAMAGER == 3, "AN-15: two tanks leave three slots, not four")

  local T, on = e.Tracker, e.Tracker.enabled
  local getComp = T.GetComp
  T.enabled, T.GetComp = true, function() return { M("Fury WARRIOR"), dk } end
  local roles, n = e.Players.PartyRoles()
  T.enabled, T.GetComp = on, getComp
  ok(roles.TANK == 0 and roles.DAMAGER == 2 and n == 2, "AN-15: reserved slots count them the same way")

  -- AN-18: a need the dungeon never asks for is no reason to invite.
  ev, ctx = judge(G("Arms WARRIOR"), "MurderRow", 3, G("Marksmanship HUNTER"))
  local text, c = line(ev.complements, "Freedom")
  ok(text == "Adds Freedom (root/snare removal) (nothing here asks for it)" and c.weight == 0, "AN-18: Freedom in Murder Row: " .. tostring(text))
  ev = judge(G("Arms WARRIOR"), nil, 3, G("Marksmanship HUNTER"))
  text, c = line(ev.complements, "Freedom")
  ok(text == "Adds Freedom (root/snare removal) - your group has none" and c.weight == 5, "AN-18: without a dungeon it counts as before")
  ev = judge(G("Augmentation EVOKER"), "KingsRest", 10, G("Marksmanship HUNTER"))
  text, c = line(ev.complements, "Freedom")
  ok(c and c.weight == 5, "AN-18: and where it answers a gap another way (Frost Shock)")

  -- AN-19 a: "Why N?" adds up as printed.
  local steps, off = 0, nil
  for best = 4, 26, 2 do
    for i = 0, 50 do
      local pos, stakes = i / 50 + 0.004, Fit.Stakes(best, 0, 1)
      local p, w = math.floor(pos * 100 + 0.5), math.floor(stakes * 100 + 0.5)
      local mid = Fit.Staked(pos, 0)
      steps = steps + 1
      if Fit.Staked(pos, stakes) ~= math.floor((w * p + (100 - w) * mid) / 100 + 0.5) then off = p .. " at " .. w .. "%" end
    end
  end
  ok(steps > 0 and not off, "AN-19 a: the sum on the screen is the score: " .. tostring(off))
  -- b: no praise next to the dungeon's gaps.
  local r = A:Analyze(G("Protection PALADIN", "Restoration SHAMAN", "Fire MAGE", "Assassination ROGUE", "Beast Mastery HUNTER"), "KingsRest", defs)
  local praised
  for _, a in ipairs({ "Protection PALADIN", "Guardian DRUID", "Blood DEATHKNIGHT" }) do
    for _, b in ipairs({ "Restoration SHAMAN", "Holy PRIEST", "Preservation EVOKER" }) do
      for _, d in ipairs(DD.order) do
        r = A:Analyze(G(a, b, "Fire MAGE", "Beast Mastery HUNTER", "Feral DRUID"), d, defs)
        if #r.dungeon.gaps > 0 and r.summary:find("Strong utility coverage", 1, true) then praised = plain(r.summary) end
      end
    end
  end
  ok(not praised, "AN-19 b: no \"Strong utility coverage\" after a gap: " .. tostring(praised))
  -- c: their own spec isn't the "ideal pick" instead of them.
  ctx = Fit:BuildContext(G("Protection WARRIOR", "Restoration SHAMAN", "Fire MAGE", "Fury WARRIOR"), "MurderRow", defs, 12)
  local bp = UD:GetSpec(ctx.bestSpec.DAMAGER)
  ev = Fit:Evaluate(ctx, { applicantID = 1, members = { { specID = ctx.bestSpec.DAMAGER, classFile = bp.class, role = bp.role, name = "Ann", bestHere = { level = 2, timed = true } } } })
  ok(ev.score < DD.HEURISTICS.FIT_GREAT and ev.idealPick == nil, "AN-19 c: no ideal pick for the ideal pick")
  -- d, e: a member whose spec isn't known.
  r = A:Analyze({ { classFile = "WARRIOR", label = "Hal", pending = true } }, "KingsRest", defs)
  local by
  for _, it in ipairs(r.dungeon.items) do by = by or line(A.Labels(it.providers or {}, it.req.need), "Pummel") end
  ok(by == "Hal: Pummel (assumed)", "AN-19 d: (assumed) once: " .. tostring(by))
  ok(line(r.findings, "1 member's spec isn't known yet"), "AN-19 e: one member")
  r = A:Analyze({ { classFile = "WARRIOR", pending = true }, { classFile = "MAGE", pending = true } }, nil, defs)
  ok(line(r.findings, "2 members' specs aren't known yet"), "AN-19 e: two members")
  r = A:Analyze(G("Shadow PRIEST", "Discipline PRIEST"), nil, defs)
  ok(line(r.findings, "No rotational interrupt: the only one is a long cooldown."), "AN-19 e: no \"Only 0 rotational interrupts\"")
  -- g: a premade's buff line says who.
  ev = judge(G("Enhancement SHAMAN"), "KingsRest", 10, { M("Fury WARRIOR"), M("Outlaw ROGUE", { name = "Bob" }) })
  ok(line(ev.complements, "Ann and Bob benefit from your Skyfury"), "AN-19 g: who benefits")
  local nBen = 0
  for _, x in ipairs(ev.complements) do if x.text:find("enefit", 1, true) and x.text:find("Skyfury", 1, true) then nBen = nBen + 1 end end
  ok(nBen == 1, "AN-19 g: once")
  -- h: two without a slot.
  local a1, c1 = judge(G("Protection WARRIOR", "Holy PRIEST"), "MurderRow", 10, G("Blood DEATHKNIGHT"))
  local a2 = Fit:Evaluate(c1, { applicantID = 2, members = { M("Discipline PRIEST", { name = "Bob" }) } })
  ok(a1.score ~= a2.score and Fit:Compare(c1, a1, a2).verdict == "neither fits an open slot", "AN-19 h: no better fit without a slot")
  -- i: what's left of a need they fixed.
  local delta = A:LadderDelta(A:Analyze(G("Fire MAGE"), nil, defs), A:Analyze(G("Fire MAGE", "Protection PALADIN"), nil, defs))
  ok(line(delta, "fixes missing battle rez") and line(delta, "leaves a gap: only a fallback battle rez") and not line(delta, "adds a gap"), "AN-19 i: the first battle rez adds no gap")
  -- j: AoE stop is missing with or without another stop.
  local off2 = {}
  for k, v in pairs(defs) do off2[k] = v end
  off2.countTalentSources = false
  local two, three = G("Blood DEATHKNIGHT", "Feral DRUID"), G("Blood DEATHKNIGHT", "Feral DRUID", "Subtlety ROGUE")
  local q2, q3 = A:Readiness(A:Analyze(two, "RubyLifePools", off2), off2), A:Readiness(A:Analyze(three, "RubyLifePools", off2), off2)
  ok(q2.rows.aoe_stop.status == "missing" and q3.rows.aoe_stop.status == "missing", "AN-19 j: a stopper doesn't turn AoE stop into a gap: " .. q2.rows.aoe_stop.status)
  -- UI-11
  local syn = A:SynergyDelta(A:Analyze(G("Fire MAGE", "Shadow PRIEST"), nil, defs), A:Analyze(G("Fire MAGE", "Shadow PRIEST", "Havoc DEMONHUNTER"), nil, defs))
  ok(line(syn, "is new, boosting") and not line(syn, "brings it"), "UI-11: a new buff: " .. plain(syn[1] and syn[1].long))

  -- AN-6, AN-7: the listing tooltip.
  local tip, shown = { Show = function() end }, {}
  function tip:AddLine(t) shown[#shown + 1] = plain(t) end
  LF:PlayerProfile(ids["Blood DEATHKNIGHT"])   -- sets the module up, as opening a search does
  local function listing(meText, dungeonKey, ...)
    local group = G(...)
    for _, m in ipairs(group) do m.profile = LF.GroupProfile(m.specID); m.name = nil end
    local me = M(meText)
    local res = LF:Evaluate(group, dungeonKey, { specID = me.specID, profile = LF:PlayerProfile(me.specID), isPlayer = true, label = "You", role = me.role }, defs, nil)
    local real = LF.ForResult
    LF.ForResult = function() return res end
    shown = {}
    e.FinderSearch:AddTooltip(tip, 1)
    LF.ForResult = real
    return res, table.concat(shown, "\n")
  end
  local res, t = listing("Protection PALADIN", "VoidscarArena", "Beast Mastery HUNTER", "Discipline PRIEST")
  ok(res.groupAfter.status == "thin" and t:find("Group after you: 3 thin", 1, true), "AN-6: needs you help with and that stay thin count: " .. t)
  ok(t:find("Interrupt (Shadowbolt Volley, still thin)", 1, true) and t:find("Battle resurrection (still thin)", 1, true), "AN-6: and say so")
  res, t = listing("Shadow PRIEST", "TempleOfSethraliss", "Restoration DRUID")
  ok(t:find("Interrupt (Flame Shock, still missing)", 1, true) and t:find("3 missing: Bloodlust / Heroism, Interrupt (Flame Shock)", 1, true),
    "AN-6: Silence helps, the need is still missing: " .. t)
  res, t = listing("Fury WARRIOR", "KingsRest", "Arms WARRIOR")
  ok(#t > 0 and not t:find("Curse dispel", 1, true), "AN-7: Hex gets kicked: Curse dispel isn't missing: " .. t)
  ok(t:find("Magic dispel (Frost Shock slow)", 1, true), "AN-7: a cast nobody answers is named")
  -- AN-19 k: a need only your own unlearned talent would make OK isn't passed over in silence.
  for _, x in ipairs({ { "Holy PRIEST", "MurderRow", "Restoration SHAMAN", "dispel_poison", "Poison dispel" },
      { "Arms WARRIOR", "DenOfNalorakk", "Brewmaster MONK", "dispel_bleed", "Bleed cleanse" } }) do
    res, t = listing(x[1], x[2], x[3])
    local soft
    for _, y in ipairs(res.maybe) do if y.cap == x[4] then soft = y end end
    ok(soft and soft.talentOnly and res.groupAfter.unsure > 0 and t:find(x[5] .. " (only through a talent)", 1, true), "AN-19 k: " .. x[5] .. " named as not guaranteed: " .. t)
  end

  -- The needs themselves: AN-8 (the kick count's severity), AN-16, AN-17 (alternatives).
  local rd = A:Readiness(A:Analyze(G("Protection PALADIN", "Shadow PRIEST", "Arcane MAGE"), "KingsRest", defs, { keyLevel = 15 }), defs)
  local kick = rd.rows.interrupt
  ok(kick.status == "thin" and kick.severity == "high", "AN-8: a short kick count has the count's severity: " .. tostring(kick.severity))
  local before
  for _, row in ipairs(rd.risks) do
    if row.cap == "interrupt" then break end
    if row.status == "thin" then before = row.cap end
  end
  ok(not before, "AN-8: and comes before the medium ones: " .. tostring(before))
  rd = A:Readiness(A:Analyze(G("Fire MAGE", "Protection WARRIOR"), "KingsRest", defs), defs)
  local magic, freedom = rd.rows.dispel_magic, rd.rows.freedom
  ok(#magic.coverKeys == 1 and magic.altKeys and magic.altKeys[1].key == "freedom", "AN-17: Freedom doesn't bring a missing Magic dispel")
  ok(freedom.status == "none" and freedom.altFor and #freedom.altFor == 4, "AN-16: but Freedom isn't a need nothing here asks for")

  -- The Composition tab says it all in words.
  e.db.settings.compMode = "planner"
  UI:Show("composition"); RunTimers()
  local function plan(dungeonKey, level, ...)
    for s = 1, 5 do e.db.currentComp[s] = 0 end
    for _, m in ipairs(G(...)) do
      for s = 1, 5 do if e.SLOT_ROLES[s] == m.role and e.db.currentComp[s] == 0 then e.db.currentComp[s] = m.specID; break end end
    end
    e.state.keyLevelOverride = level
    e:SetManualDungeon(dungeonKey, false); UI:Refresh()
    return lines(UI.cp.ready), plain(UI.cp.sumRisks:GetText())
  end
  local v
  t, v = plan("KingsRest", 15, "Protection PALADIN", "Shadow PRIEST", "Arcane MAGE")
  ok(t:find("Only Protection Paladin, Shadow Priest (Silence, long cooldown), and Arcane Mage bring it (2 of 3 rotational interrupts)", 1, true), "AN-8: why Interrupt is thin: " .. t)
  ok(t:find("Interrupt  HIGH", 1, true) and v:find("Interrupt, Battle rez", 1, true), "AN-8: with its severity, before battle rez: " .. v)
  t = plan("NONE", nil, "Shadow PRIEST", "Discipline PRIEST")
  ok(t:find("Only Shadow Priest's Silence, a long cooldown.", 1, true), "AN-9: Silence isn't \"nobody\": " .. t)
  t = plan("KingsRest", 10, "Fire MAGE", "Protection WARRIOR")
  ok(t:find("Nobody brings, but it would help too: Freedom", 1, true) and t:find("(also answers Embalming Fluid + 3 more)", 1, true), "AN-16: Freedom beside the gap it answers: " .. t)
  ok(not (t:match("nothing here asks for[^\n]*") or ""):find("Freedom", 1, true), "AN-16: and not among the needs nothing asks for")
  local brings, answers = t:match("Magic dispel or freedom removes it%. Brings it: ([^\n]-)%. A freedom effect also answers Frost Shock slow: ([^\n]*)")
  ok(answers and answers:find("Hunter", 1, true) and not brings:find("Hunter", 1, true), "AN-17: a Hunter answers Frost Shock, but doesn't bring Magic dispel: " .. tostring(brings))
  -- The same in Everything.
  e.db.settings.view = { composition = "everything", dungeons = "essentials", plan = "essentials" }
  local mode = UI.readyMode
  UI.readyMode = "all"
  t = plan("KingsRest", 10, "Fire MAGE", "Protection WARRIOR")
  ok(t:find("A freedom effect also answers Frost Shock slow:", 1, true), "AN-17: in Everything too")
  UI.readyMode = nil
  t = plan("KingsRest", 10, "Fire MAGE", "Protection WARRIOR")
  ok(t:find("nobody brings it; it also answers Embalming Fluid + 3 more", 1, true), "AN-16: in Everything too")
  UI.readyMode = mode
  e.db.settings.view = { composition = "essentials", dungeons = "essentials", plan = "essentials" }
  -- AN-19 f
  t, v = plan("NONE", nil, "Guardian DRUID", "Preservation EVOKER", "Frost DEATHKNIGHT")
  ok(v:find("Any picks work for the open slots", 1, true), "AN-19 f: two slots open: " .. v)
  t, v = plan("NONE", nil, "Brewmaster MONK", "Mistweaver MONK", "Arms WARRIOR", "Balance DRUID", "Enhancement SHAMAN")
  ok(v:find("The general checks are fine; pick a dungeon", 1, true), "AN-19 f: no dungeon picked: " .. v)
  -- AN-7, Best key: no cast that's answered already.
  plan("KingsRest", 10, "Arms WARRIOR", "Protection WARRIOR")
  UI:ShowBestKey(); RunTimers()
  t = lines(UI.bestKey.list)
  local named, hex = false, nil
  for l in t:gmatch("[^\n]+") do
    if l:find("Curse dispel", 1, true) then named = true; if l:find("Curse dispel (Hex", 1, true) then hex = l end end
  end
  ok(named and not hex, "AN-7: Best key doesn't blame Hex: " .. tostring(hex or named))
  UI.bestKey:Hide()
  e.state.keyLevelOverride = nil
  UI:Hide()

  ROSTER, LISTING, APPLICANTS, OWNED_KEY, OWNED_LEVEL, CURRENT_AFFIXES = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
  EnsembleDB = nil
end

-- What the game hides from addons during a key or a boss fight (MK-1, MK-2). A hidden value here is
-- a text that stays hidden in every text made from it, like the game's.
do
  local saved = { ROSTER, LISTING, APPLICANTS, CURRENT_AFFIXES }
  local oldInfoTable, oldInfo, oldPI, oldResults = C_LFGList.GetActivityInfoTable, C_LFGList.GetSearchResultInfo, C_LFGList.GetSearchResultPlayerInfo, C_LFGList.GetSearchResults
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "ROGUE", spec = 259, role = "DAMAGER" } }
  LISTING, APPLICANTS, CURRENT_AFFIXES = nil, {}, {}
  local e = boot()
  local LF, FS, FG = e.ListingFit, e.FinderSearch, e.FillGroup
  local HID = "<?secret?>"
  local info, member = nil, nil
  C_LFGList.GetActivityInfoTable = function(id) if id == 9001 then return { mapID = 2813, fullName = "Murder Row" } end return oldInfoTable(id) end
  C_LFGList.GetSearchResultInfo = function(id) return id == 61 and info or nil end
  C_LFGList.GetSearchResultPlayerInfo = function(id, i) return id == 61 and member and member[i] or nil end
  C_LFGList.GetSearchResults = function() return 1, { 61 } end
  local function open()
    info = { activityIDs = { 9001 }, numMembers = 2, isDelisted = false }
    member = { { classFilename = "DEATHKNIGHT", specID = 250, assignedRole = "TANK" }, { classFilename = "MAGE", assignedRole = "DAMAGER" } }
  end
  open()
  ok(#LF:Members(61) == 2 and LF.ResultInfo(61) == info, "nothing hidden: the result is read")
  local had = LF:DungeonFor(61)
  ok(had == "MurderRow", "nothing hidden: the listing's dungeon")
  issecretvalue = function(v) return type(v) == "string" and v:find(HID, 1, true) ~= nil end
  ok(LF:DungeonFor(61) == had and #LF:Members(61) == 2, "the check alone changes nothing")
  -- One hidden field at a time: no answer, and no error.
  local bad
  for _, x in ipairs({ "numMembers", "isDelisted", "activityIDs", "classFilename", "assignedRole", "specID" }) do
    open(); LF:ForResult(61); LF:MarkStale(61)   -- seen before the key, looked at again during it
    if x == "activityIDs" then info.activityIDs = { HID } elseif info[x] ~= nil then info[x] = HID else member[1][x] = HID end
    local good, members = pcall(LF.Members, LF, 61)
    local good2, cached = pcall(LF.Cached, LF, 61)
    local good3, res = pcall(LF.ForResult, LF, 61)
    if not (good and good2 and good3) or members ~= nil or cached ~= nil or res ~= nil then bad = x .. ": " .. tostring(good and members and #members or members) end
    if info[x] ~= nil and LF.ResultInfo(61) ~= nil then bad = x end
  end
  ok(not bad, "MK-1: a hidden search result reads as no result: " .. tostring(bad))
  ok(pcall(LF.ForResult, LF, HID) and LF:ForResult(HID) == nil, "MK-1: a hidden result ID too")
  local button = CreateFrame("Button")
  button.resultID = 61
  open(); LF:ForResult(61); LF:MarkStale(61); info.numMembers = HID
  ok(pcall(FS.UpdateButton, FS, button), "MK-1: a row in the list draws without an error")

  -- The report: a skipped check, not a failed one, and never a lost report.
  local text = e.Report:Build()
  ok(text:find("search results: hidden by the game right now", 1, true) and not text:find("group finder search: error", 1, true), "MK-2: hidden results are skipped, not a FAIL")
  LISTING = "Altar of Fangs (Mythic Keystone)"
  LISTING_MIN_RATING, LISTING_MIN_ILVL = HID, 300
  local r, i, hidden = FG:ListingMinimums()
  ok(r == nil and i == nil and hidden == true, "MK-2: a hidden minimum isn't a number")
  text = e.Report:Build()
  ok(text:find("listing minimums: rating <hidden>, item level 300", 1, true) and not text:find(HID, 1, true) and not text:find("could not run", 1, true), "MK-2: the report has its checks")
  local fill = e.db.settings.fill
  fill.rating = { on = true, source = "listing" }
  ok(FG:Filters(e.db.settings, 10).rating.why == "hidden by the game right now", "MK-2: \"From my listing\" doesn't say your listing sets none")
  LISTING_MIN_RATING = nil
  ok(FG:Filters(e.db.settings, 10).rating.why == "your listing sets none", "MK-2: when it does set none, it says so")
  LISTING_MIN_RATING, LISTING_MIN_ILVL = nil, nil
  issecretvalue = nil
  C_LFGList.GetActivityInfoTable, C_LFGList.GetSearchResultInfo, C_LFGList.GetSearchResultPlayerInfo, C_LFGList.GetSearchResults = oldInfoTable, oldInfo, oldPI, oldResults
  ROSTER, LISTING, APPLICANTS, CURRENT_AFFIXES = saved[1], saved[2], saved[3], saved[4]
  EnsembleDB = nil
end

-- MK-7: the work one change costs while hosting. The look-ahead waits until somebody reads it, an
-- event that changes nothing keeps the ratings, and a premade's scale starts from what's known.
do
  local saved = { ROSTER, LISTING, APPLICANTS, CURRENT_AFFIXES, INSPECT_CACHE }
  EnsembleDB = nil
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" } }
  LISTING, CURRENT_AFFIXES = "Temple of Sethraliss (Mythic Keystone)", {}
  APPLICANTS = {
    [1] = { { name = "Ann", class = "SHAMAN", role = "HEALER", spec = 264, score = 2700, ilvl = 640 } },
    [2] = { { name = "Bob", class = "ROGUE", role = "DAMAGER", spec = 259, score = 3100, ilvl = 650 } },
    [3] = { { name = "Cat", class = "MAGE", role = "DAMAGER", spec = 63, score = 3100, ilvl = 650 }, { name = "Dan", class = "HUNTER", role = "DAMAGER", spec = 254, score = 3000, ilvl = 650 } },
  }
  local e = boot()
  local Fit, A, UI = e.ApplicantFit, e.Analysis, e.UI
  local analyses, fills = 0, 0
  local analyze, fill = A.Analyze, Fit.GreedyFill
  A.Analyze = function(...) analyses = analyses + 1; return analyze(...) end
  Fit.GreedyFill = function(...) fills = fills + 1; return fill(...) end

  UI:Show("applicants"); RunTimers()   -- the tracker reads the applicants
  Fit.ClearCache()
  fills = 0
  local ctx, evals = Fit:ForLiveGroup()
  local by = {}
  for _, ev in ipairs(evals) do by[ev.members[1].name] = ev end
  ok(#evals == 3 and fills == 0, "MK-7: rating a list with slots to spare looks no further ahead (" .. fills .. " times)")
  analyses = 0
  e:Fire("SETTINGS_CHANGED")
  local ctx2, evals2 = Fit:ForLiveGroup()
  ok(ctx2 == ctx and evals2 == evals and analyses == 0, "MK-7: a settings event that changes nothing keeps the ratings (" .. analyses .. " analyses)")
  e.db.settings.ignoredNeeds.soothe = true
  e:Fire("SETTINGS_CHANGED")
  ok(Fit:ForLiveGroup() ~= ctx, "MK-7: a need switched off counts right away")
  e.db.settings.ignoredNeeds.soothe = nil

  -- The scale of a premade: the first pick is known, and shapes share what they tried.
  local members, settings = ctx.members, e.db.settings
  local one = Fit:BuildContext(members, "TempleOfSethraliss", settings, 10)
  analyses = 0
  local single = Fit:PremadeRange(one, { "DAMAGER" })
  ok(analyses == 0 and single.best == one.bestGain.DAMAGER, "MK-7: one pick needs no new analysis (" .. analyses .. ")")
  Fit:PremadeRange(one, { "DAMAGER", "DAMAGER" })
  local shared = Fit:PremadeRange(one, { "DAMAGER", "HEALER" })
  local two = Fit:BuildContext(members, "TempleOfSethraliss", settings, 10)
  local alone = Fit:PremadeRange(two, { "DAMAGER", "HEALER" })
  ok(shared.best == alone.best and shared.worst == alone.worst and table.concat(shared.bestNames, ",") == table.concat(alone.bestNames, ","), "MK-7: sharing doesn't change the scale")
  -- The best pair by hand: the first pick and its best partner, each analyzed.
  local base = A:LadderTotal(analyze(A, members, "TempleOfSethraliss", settings, two.opts), 10)
  local function gain(list)
    local g = {}
    for _, m in ipairs(members) do g[#g + 1] = m end
    for _, id in ipairs(list) do g[#g + 1] = { specID = id } end
    return base - A:LadderTotal(analyze(A, g, "TempleOfSethraliss", settings, two.opts), 10)
  end
  local first, second = nil, nil
  for _, role in ipairs({ "DAMAGER", "HEALER" }) do
    for _, id in ipairs(e.UD:SpecsForRole(role)) do local v = gain({ id }); if not first or v > first.v then first = { v = v, id = id, role = role } end end
  end
  for _, id in ipairs(e.UD:SpecsForRole(first.role == "HEALER" and "DAMAGER" or "HEALER")) do local v = gain({ first.id, id }); second = math.max(second or v, v) end
  ok(math.abs(second - alone.best) < 0.001, "MK-7: and it's the scale from full analyses: " .. second .. " / " .. alone.best)

  -- The details still say how to fill the rest, worked out there.
  local score = by.Ann.score
  UI.ap.selected = 1; UI:Refresh(); RunTimers()
  local t = {}
  for i = 1, UI.ap.detail.used do t[i] = UI.ap.detail.pool[i]:GetText() end
  local note = table.concat(t, "\n"):match("Best way to fill the rest after inviting: ([^\n|]*)")
  local _, commas = (note or ""):gsub(",", "")
  ok(note and commas == 2 and fills > 0, "MK-7: the details name three partners: " .. tostring(note))
  ok(by.Ann.score == score, "MK-7: and the rating stays")
  UI:Hide()
  A.Analyze, Fit.GreedyFill = analyze, fill
  ROSTER, LISTING, APPLICANTS, CURRENT_AFFIXES, INSPECT_CACHE = saved[1], saved[2], saved[3], saved[4], saved[5]
  EnsembleDB = nil
end

-- 108. Review fixes: Fill group, reserved slots, posts, brief
do
  -- Fill group (FP-1 to FP-5, FP-8, FP-10, FP-11) and the posts.
  EnsembleDB = nil
  local e = boot()
  local T, FG, Fit, UI, P = e.Tracker, e.FillGroup, e.ApplicantFit, e.UI, e.Players
  local AN, H, s = e.Analysis, e.Dungeons.HEURISTICS, e.db.settings
  local ROSTER0, INSPECT0, LISTING0, APPLICANTS0, STATUS0 = ROSTER, INSPECT_CACHE, LISTING, APPLICANTS, APPLICANT_STATUS
  s.fill.rating.on, s.fill.ilvl.on = false, false
  -- A repeatable random number, 1 to n.
  local state = 1
  local function rnd(n) state = (state * 1103515245 + 12345) % 2147483648; return math.floor(state / 65536) % n + 1 end
  local byRole = {}
  for _, r in ipairs({ "TANK", "HEALER", "DAMAGER" }) do byRole[r] = e.UD:SpecsForRole(r) end
  local function person(name, role) local id = byRole[role][rnd(#byRole[role])]
    return { name = name, class = e.UD:GetSpec(id).class, role = role, spec = id, score = 3000, ilvl = 330 } end
  -- List a key with these applicants and this party; returns Fill group's plan for it.
  local function plan(dk, level, party, apps)
    LISTING = e.Dungeons.list[dk].name .. " (Mythic Keystone)"
    ROSTER, INSPECT_CACHE = party, {}
    for u, m in pairs(party) do if u ~= "player" then INSPECT_CACHE[m.guid] = m.spec end end
    APPLICANTS, APPLICANT_STATUS = apps, {}
    e.state.keyLevelOverride = level
    T:Rescan(); RunTimers(); Fit.ClearCache(); FG.ClearCache()
    local ctx, evals = Fit:ForLiveGroup()
    return FG:Plan(ctx, evals), ctx, evals
  end
  T:Acquire("test 107")

  -- FP-5: the quick count says exactly what the full judge says, whatever is set to be checked.
  local wrong, passed, dungeons = 0, 0, e.Dungeons.order
  local dispels = { "dispel_magic", "dispel_curse", "dispel_poison", "dispel_disease", "battle_rez" }
  for i = 1, 1200 do
    state = i * 7919
    local dk, level = dungeons[rnd(#dungeons)], FG.LEVELS[rnd(3)]
    s.ignoredNeeds = rnd(4) == 1 and { [dispels[rnd(5)]] = true } or {}
    s.countTalentSources = rnd(5) > 1
    e.db.fillMusts = nil
    for _, row in ipairs(FG:Musts(dk).rows) do if rnd(2) == 1 then FG:SetMust(dk, row.req.id, false) end end
    local musts, all, fixed, counts = FG:Musts(dk), {}, {}, {}
    for j, r in ipairs({ "TANK", "HEALER", "DAMAGER", "DAMAGER", "DAMAGER" }) do
      local x = person("P" .. j, r)
      all[j] = { specID = rnd(6) > 1 and x.spec or nil, classFile = x.class, role = r, label = x.name }
    end
    for j = 1, rnd(5) - 1 do fixed[j] = all[j] end
    local opts = { keyLevel = 14 }
    local specs = FG.BuildSpecs(AN:Analyze(fixed, dk, s, opts), level, musts, s)
    for _, m in ipairs(all) do for j, v in ipairs(FG.MemberCounts(m, specs, s)) do counts[j] = (counts[j] or 0) + v end end
    local pass = FG:Judge(AN:Analyze(all, dk, s, opts), level, musts, s).pass
    if pass then passed = passed + 1 end
    if pass ~= (FG.CheapFails(specs, counts) == 0) then wrong = wrong + 1 end
  end
  s.ignoredNeeds, s.countTalentSources, e.db.fillMusts = {}, true, nil
  ok(wrong == 0 and passed > 100, "FP-5: the quick count and the full judge agree on every group (" .. wrong .. " of 1200 don't)")
  -- Temple of Sethraliss at +14, listed alone: groups with one Magic dispeller used up the full
  -- checks, and the cut to 8 per role dropped a player who brings two needs at once.
  for _, c in ipairs({ { 12, 25 }, { 30, 40 }, { 33, 40 }, { 52, 40 }, { 63, 40 } }) do
    state = c[1] * 104729
    local apps = {}
    for i = 1, c[2] do
      local x = rnd(20)
      apps[i] = { person("A" .. i .. "-Realm", x <= 3 and "TANK" or x <= 6 and "HEALER" or "DAMAGER") }
    end
    local me = person("Me", "DAMAGER"); me.guid = "ME" .. c[1]
    local p, ctx, evals = plan("TempleOfSethraliss", 14, { player = me }, apps)
    local per, checks = H.FILL_POOL_PER_ROLE, H.FILL_MAX_FULL_CHECKS
    H.FILL_POOL_PER_ROLE, H.FILL_MAX_FULL_CHECKS = 99, 100000
    local all = FG:Plan(ctx, evals, nil, { noAlt = true })
    H.FILL_POOL_PER_ROLE, H.FILL_MAX_FULL_CHECKS = per, checks
    ok(all.status == "ready" and p.status == "ready" and p.total == all.total and not p.capped and p.checked <= 2,
      string.format("FP-5: the group a search without limits finds (%s %s, %s %s, %d checks)", p.status, tostring(p.total), all.status, tostring(all.total), p.checked))
  end
  -- A Death Knight whose spec isn't known yet doesn't hide the Paladin's fallback battle rez.
  do
    local g = { { classFile = "DEATHKNIGHT", role = "TANK" }, { specID = 65 }, { specID = 63 }, { specID = 254 }, { specID = 260 } }
    local j = FG:Judge(AN:Analyze(g, "KingsRest", s, { keyLevel = 8 }), "standard", { reqs = {} }, s)
    local missing, thin = false, false
    for _, f in ipairs(j.fails) do if f.label:find("Battle resurrection", 1, true) then missing = true end end
    for _, t in ipairs(j.thin) do if t == "Battle resurrection (only a fallback)" then thin = true end end
    ok(thin and not missing, "FP-5: Intercession beside an unread Death Knight is thin, not missing")
  end

  -- FP-1: more players of a role than it has slots (one will swap): no plan, no sixth invite.
  local INVITED = {}
  local invite0, count0 = C_LFGList.InviteApplicant, C_LFGList.GetNumInvitedApplicantMembers
  C_LFGList.InviteApplicant = function(id) INVITED[#INVITED + 1] = id; APPLICANT_STATUS[id] = "invited" end
  C_LFGList.GetNumInvitedApplicantMembers = function()
    local n = 0
    for id, a in pairs(APPLICANTS) do if APPLICANT_STATUS[id] == "invited" then n = n + #a end end
    return n
  end
  local function clean(t) return (tostring(t or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  local function one(name, class, role, spec, more)
    local a = { name = name .. "-Realm", class = class, role = role, spec = spec, score = 3000, ilvl = 330 }
    for k, v in pairs(more or {}) do a[k] = v end
    return { a }
  end
  local function detail()
    local t, L = {}, UI.ap.detail
    for i = 1, L.used do t[#t + 1] = clean(L.pool[i]:GetText()) end
    return table.concat(t, "\n")
  end
  -- What Fill group shows now, after the game's events.
  local clock = GetTime
  local now = 1000
  GetTime = function() return now end
  local function look()
    now = now + 100
    INSPECT_CACHE = {}
    for _ = 1, 3 do   -- a spec that isn't the assigned role's is inspected twice
      T:Rescan(); RunTimers()
      for u, m in pairs(ROSTER) do
        INSPECT_CACHE[m.guid] = u ~= "player" and m.spec or nil
        for _, fr in ipairs(u ~= "player" and ALLFRAMES or {}) do
          if fr._events.INSPECT_READY and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, "INSPECT_READY", m.guid) end
        end
      end
    end
    T:Rescan(); RunTimers()
    FG:Current(); now = now + 100
    UI.ap.showPlan = true; UI:Refresh(); RunTimers()
    return FG:Current()
  end
  local function band() return clean(UI.ap.band.title:GetText()) .. " | " .. clean(UI.ap.band.line:GetText()) end
  local function inviteAll()
    INVITED = {}
    for id = 1, 9 do
      local ctx, evals = Fit:ForLiveGroup()
      for _, ev in ipairs(evals) do if ev.applicantID == id then UI:InviteApplicant(ev, ctx); T:Rescan(); RunTimers() end end
    end
    return #INVITED
  end
  local function who(guid, name, class, spec, role) return { guid = guid, name = name, class = class, spec = spec, role = role } end
  s.fill.level, s.fill.wait, e.state.keyLevelOverride = "relaxed", 0, 5
  LISTING = e.Dungeons.list.AltarOfFangs.name .. " (Mythic Keystone)"
  UI:Show("applicants"); RunTimers()
  APPLICANT_STATUS = {}
  ROSTER = { player = who("P", "Me", "MAGE", 63, "DAMAGER"), party1 = who("B1", "Bea", "HUNTER", 253, "DAMAGER"),
    party2 = who("C1", "Cy", "PRIEST", 258, "DAMAGER"), party3 = who("D1", "Di", "PALADIN", 70, "DAMAGER") }
  APPLICANTS = { one("Tay", "WARRIOR", "TANK", 73), one("Hea", "DRUID", "HEALER", 105) }
  local sounds, play0 = 0, FG.PlayReadySound
  FG.PlayReadySound = function() sounds = sounds + 1 end
  FG:SetArmed(true)
  local p = look(); FG:CheckAutoFill(); RunTimers()
  ok(p.status == "roles" and #p.picks == 0 and sounds == 0 and not UI.ap.band.fill:IsEnabled()
    and band():find("No full group yet | 4 DPS: one has to change role first.", 1, true), "FP-1: four DPS: no full group fits yet (" .. band() .. ")")
  ok(detail():find("No full group fits yet", 1, true) and detail():find("4 DPS: one has to change role first.", 1, true), "FP-1: the plan says so too")
  ok(inviteAll() == 1, "FP-1: one place left takes one invite by hand (" .. #INVITED .. ")")
  -- The Paladin swaps to tank: the plan is back, for the healer only.
  APPLICANT_STATUS = {}
  ROSTER.party3 = who("D2", "Di", "PALADIN", 66, "TANK")
  p = look()
  ok(p.status == "ready" and #p.picks == 1 and p.picks[1].members[1].name == "Hea-Realm" and UI.ap.band.fill:IsEnabled(), "FP-1: one of them swapped: ready again (" .. band() .. ")")
  -- Swapped back before the click: the group on the button no longer passes, and nothing goes out.
  local sig = p.sig
  ROSTER.party3 = who("D3", "Di", "PALADIN", 70, "DAMAGER")
  INVITED = {}
  local filled = FG:Fill(sig)
  ok(not filled and #INVITED == 0, "FP-1: a click on the old group invites nobody")
  FG:SetArmed(false)
  FG.PlayReadySound = play0
  -- Two healers, one of them invited by hand.
  ROSTER = { player = who("P", "Me", "PRIEST", 257, "HEALER") }
  APPLICANTS = { one("Dru", "DRUID", "HEALER", 105), one("Tay", "WARRIOR", "TANK", 73), one("Mag", "MAGE", "DAMAGER", 63),
    one("Rog", "ROGUE", "DAMAGER", 260), one("Ret", "PALADIN", "DAMAGER", 70) }
  APPLICANT_STATUS = {}
  ok(look().status == "ready", "FP-1: one healer: a full group")
  APPLICANT_STATUS = { [1] = "invited" }
  p = look()
  ok(p.status == "roles" and p.blocking == "2 healers with your invites: one has to decline or change role first.", "FP-1: an invited second healer counts (" .. tostring(p.blocking) .. ")")
  ok(inviteAll() == 3, "FP-1: three places left take three invites (" .. #INVITED .. ")")

  -- FP-8: a reservation without a name ends when somebody takes its role; until then it holds a slot
  -- only while there is one.
  local function held() return #P:Held() end
  local me = who("P", "Me", "WARRIOR", 73, "TANK")
  local function fresh(...)
    P:ClearReservations("test"); APPLICANT_STATUS = {}
    ROSTER = { player = me, ... }
    look()
  end
  APPLICANTS = { one("Mag", "MAGE", "DAMAGER", 63), one("Rog", "ROGUE", "DAMAGER", 260), one("Dk", "DEATHKNIGHT", "DAMAGER", 252),
    one("Hol", "PALADIN", "HEALER", 65) }
  fresh()
  P:Reserve(65)
  p = look()
  ok(p.status == "ready" and #p.after.members == 5 and band():find("Group ready (1 slot reserved)", 1, true), "FP-8: a healer slot held")
  ROSTER.party1 = who("H1", "Ann", "PRIEST", 257, "HEALER")
  p = look()
  ok(#P:Reservations() == 0 and p.slots == 3 and (not p.after or #p.after.members == 5) and UI.ap.band.reserve.text:GetText() == "Reserve a slot",
    "FP-8: the friend joined as another healer: the reservation is done")
  -- The same with the window closed.
  fresh(); P:Reserve(65); UI:Hide(); T:Release("test 107"); RunTimers()
  ROSTER.party1 = who("H2", "Ann", "PRIEST", 257, "HEALER")
  P:OnRoster()
  ok(not T.enabled and #P:Reservations() == 0, "FP-8: ... with the window closed too")
  T:Acquire("test 107"); UI:Show("applicants"); RunTimers()
  -- Your own swap only sets it aside.
  fresh(); P:Reserve(65)
  ROSTER.player = who("P", "Me", "DRUID", 105, "HEALER")
  look()
  ok(#P:Reservations() == 1 and held() == 0 and UI:ReservedText() == "Reserved: Holy Paladin - slot taken", "FP-8: you're the healer for now: it waits (" .. tostring(UI:ReservedText()) .. ")")
  ROSTER.player = me; look()
  ok(held() == 1 and UI:ReservedText() == "Reserved: Holy Paladin", "FP-8: ... and holds the slot again")
  -- An invite by hand takes the slot while it's out; declined, it's held again.
  APPLICANT_STATUS = { [4] = "invited" }
  p = look()
  ok(p.status == "ready" and #p.after.members == 5 and held() == 0 and band():find("Full group ready", 1, true), "FP-8: a healer invited by hand isn't counted beside it (" .. band() .. ")")
  APPLICANT_STATUS = {}
  p = look()
  ok(#P:Reservations() == 1 and held() == 1 and p.reserved == 1, "FP-8: the invite was declined: held again")
  -- With a name: somebody else has the slot, then leaves.
  fresh(); P:Reserve(65, "Ann")
  ROSTER.party1 = who("H3", "Bob", "PRIEST", 257, "HEALER")
  p = look()
  ok(#P:Reservations() == 1 and held() == 0 and p.reserved == 0 and p.slots == 3, "FP-8: Ann's slot waits while Bob has it")
  ROSTER.party1 = nil; look()
  ok(held() == 1, "FP-8: Bob left: it's hers again")
  -- DPS: a stranger joining says nothing; a full role does, and the class in the party goes first.
  fresh(); P:Reserve(263); P:Reserve(253)
  ROSTER.party1 = who("D4", "Dee", "SHAMAN", 262, "DAMAGER"); look()
  ok(#P:Reservations() == 2 and held() == 2, "FP-8: a DPS joined with DPS slots left: both stay")
  ROSTER.party2 = who("D5", "Eve", "ROGUE", 260, "DAMAGER"); look()
  ok(#P:Reservations() == 1 and P:Reservations()[1].specID == 253, "FP-8: the role is full: the Shaman's goes, the Hunter's stays")
  ok(P:FreeFor("DAMAGER") == 0 and P:FreeFor("HEALER") == 1, "FP-8: free slots after it")
  fresh()

  -- FP-10: a friend you hold a slot for is never planned for another one.
  P:ClearReservations("test")
  APPLICANTS = { one("Ann", "SHAMAN", "DAMAGER", 262), one("Mag", "MAGE", "DAMAGER", 63), one("Ret", "PALADIN", "DAMAGER", 70),
    one("Dk", "DEATHKNIGHT", "DAMAGER", 252), one("Hol", "PALADIN", "HEALER", 65) }
  local function names(list) local t = {} for _, ev in ipairs(list) do t[#t + 1] = ev.members[1].name:match("^%a+") end table.sort(t) return table.concat(t, " ") end
  fresh(); s.fill.oneClassPerRole = false
  p = look()
  local before = p.sig
  ok(p.status == "ready" and names(p.picks):find("Ann", 1, true), "FP-10: Ann is in the plan (" .. names(p.picks) .. ")")
  P:Reserve(264, "Ann")
  INVITED = {}
  ok(not FG:Fill(before) and #INVITED == 0, "FP-10: reserved for her after the plan was shown: the old group isn't invited")
  p = look()
  local why = p.skipped[1] and p.skipped[1].reason
  ok(p.status == "ready" and names(p.picks) == "Dk Mag Ret" and why == "you're holding a slot for them: invite them yourself", "FP-10: the plan fills the other three (" .. names(p.picks) .. "; " .. tostring(why) .. ")")
  ok(FG:Fill(p.sig) and table.concat(INVITED, " "):find("^[2-4] [2-4] [2-4]$"), "FP-10: the click invites those three, not her (" .. table.concat(INVITED, " ") .. ")")
  -- Invited by hand as DPS instead: her reservation steps aside and Fill group plans a healer.
  APPLICANT_STATUS = { [1] = "invited" }
  P:OnApplicants()
  p = look()
  ok(#P:Reservations() == 0 and p.status == "ready" and names(p.picks):find("Hol", 1, true) and #p.after.members == 5, "FP-10: invited by hand as DPS: a healer is planned (" .. names(p.picks) .. ")")
  -- Her slot is taken by somebody else: nothing is held for her, so she's an applicant like the rest.
  fresh(); P:Reserve(264, "Ann")
  ROSTER.party1 = who("H5", "Bob", "PRIEST", 257, "HEALER")
  p = look()
  ok(p.status == "ready" and #p.skipped == 0 and p.reserved == 0, "FP-10: her slot went to Bob: she's planned like anyone")
  s.fill.oneClassPerRole = true

  -- FP-11: the class rule reads the role the group gave, as the open slots do.
  fresh(); P:ClearReservations("test")
  ROSTER.party1 = who("E1", "Eli", "SHAMAN", 262, "HEALER")   -- Elemental, assigned as healer
  APPLICANTS = { one("Enh", "SHAMAN", "DAMAGER", 263), one("Mag", "MAGE", "DAMAGER", 63), one("Ret", "PALADIN", "DAMAGER", 70) }
  p = look()
  ok(p.status == "ready" and names(p.picks) == "Enh Mag Ret" and #p.skipped == 0,
    "FP-11: an Enhancement Shaman fits beside one who holds the healer slot (" .. names(p.picks) .. ")")
  ROSTER.party1 = who("E1", "Eli", "SHAMAN", 262, "DAMAGER")
  APPLICANTS = { one("Enh", "SHAMAN", "DAMAGER", 263), one("Mag", "MAGE", "DAMAGER", 63), one("Ret", "PALADIN", "DAMAGER", 70), one("Hea", "PRIEST", "HEALER", 257) }
  p = look()
  ok(#p.skipped == 1 and p.skipped[1].reason == "same class as Eli (DPS)", "FP-11: ... and not beside one who holds a DPS slot (" .. names(p.picks) .. ")")

  -- FP-2: a need somebody applying brings, but skipped or without an open slot, says so.
  fresh()
  s.fill.ilvl.on, s.fill.ilvl.source, s.fill.ilvl.value = true, "custom", 320
  APPLICANTS = { one("Hol", "PALADIN", "HEALER", 65), one("Mag", "MAGE", "DAMAGER", 63, { ilvl = 300 }), one("Rog", "ROGUE", "DAMAGER", 260),
    one("Dk", "DEATHKNIGHT", "DAMAGER", 252), one("Ret", "PALADIN", "DAMAGER", 70) }
  p = look()
  ok(clean(UI.ap.context:GetText()):find("Nobody who fits brings: Bloodlust", 1, true), "FP-2: the line says nobody who fits (" .. clean(UI.ap.context:GetText()) .. ")")
  ok(detail():find("No Bloodlust: a must; nobody who fits brings it (Evoker, Hunter, Mage or Shaman); Mag-Realm does but is skipped", 1, true),
    "FP-2: the plan names who does and why not")
  APPLICANTS[6] = one("Mig", "MAGE", "DAMAGER", 62, { ilvl = 300 }); look()
  ok(detail():find("-Realm and 1 more do but are skipped", 1, true), "FP-2: ... and how many")
  s.fill.ilvl.on = false
  APPLICANTS = { one("Tam", "SHAMAN", "TANK", 262), one("Hol", "PALADIN", "HEALER", 65), one("Rog", "ROGUE", "DAMAGER", 260) }
  APPLICANTS[1] = { one("Tam", "MONK", "TANK", 268)[1], one("Sha", "SHAMAN", "DAMAGER", 262)[1] }
  p = look()
  ok(p.status == "short" and detail():find("Nobody who fits brings Bloodlust: Evoker, Hunter, Mage or Shaman; Tam-Realm", 1, true) and detail():find("has no open slot", 1, true),
    "FP-2: a premade with a second tank brings it but has no open slot")
  ok(detail():find("2 DPS: nobody who fits yet", 1, true), "FP-2: best so far: a DPS applies, but not one who fits")
  APPLICANTS = { one("Rog", "ROGUE", "DAMAGER", 260), one("Dk", "DEATHKNIGHT", "DAMAGER", 252) }
  look()
  ok(detail():find("Healer: nobody applying yet", 1, true) and detail():find("Nobody applying brings Bloodlust", 1, true)
    and clean(UI.ap.context:GetText()):find("Nobody applying brings: Bloodlust", 1, true), "FP-2: nobody at all: as before")
  ROSTER.player = who("P", "Me", "SHAMAN", 262, "DAMAGER")
  APPLICANTS = { one("Tay", "WARRIOR", "TANK", 73), one("Enh", "SHAMAN", "DAMAGER", 263), one("Hol", "PALADIN", "HEALER", 65), one("Mag", "MAGE", "DAMAGER", 63) }
  look()
  ok(detail():find("DPS: nobody of another class applying yet", 1, true), "FP-11: the class rule's wording")
  ROSTER.player = me

  -- FP-3: the good line says what the level asks for, not "every need".
  APPLICANTS = { one("Hol", "PALADIN", "HEALER", 65), one("Mag", "MAGE", "DAMAGER", 63), one("Rog", "ROGUE", "DAMAGER", 260), one("Ret", "PALADIN", "DAMAGER", 70) }
  look()
  ok(clean(UI.ap.context:GetText()):find("Pool covers what Relaxed asks for", 1, true), "FP-3: what Relaxed asks for")
  -- (c) Nothing about a pool before the first applicant, and the whole line on hover.
  local hover = UI.ap.contextHover
  ok(hover:IsShown() and clean(hover.tip) == "Your party: 1/5\nOpen: Healer, 3 DPS\nPool covers what Relaxed asks for", "the line's tooltip has all of it")
  local shown
  local set0 = GameTooltip.SetText
  GameTooltip.SetText = function(_, t) shown = t end
  hover:GetScript("OnEnter")(hover)
  GameTooltip.SetText = set0
  ok(shown == hover.tip, "... and shows it on hover")
  APPLICANTS = {}
  look()
  ok(clean(UI.ap.context:GetText()) == "Your party: 1/5   -   Open: Healer, 3 DPS" and T.hosting, "no applicants yet: no list of what nobody brings (" .. clean(UI.ap.context:GetText()) .. ")")

  -- FP-12: the report counts applicants whose role isn't their spec's, by role, without names.
  APPLICANTS = { one("Ann", "SHAMAN", "HEALER", 262), one("Mag", "MAGE", "DAMAGER", 63) }
  look()
  local vt = e.Verify:Build()
  ok(vt:find("applied in another role than their spec's: 1 of 2 (healer in a DPS spec)", 1, true) and not vt:find("Ann", 1, true), "FP-12: the report counts it, no names")
  fresh()

  -- FP-4: "Why this group" with fits set by hand: past keys named, and one swap only when it is one.
  local function whyText(fits)
    look()
    local ctx, evals = Fit:ForLiveGroup()
    for _, ev in ipairs(evals) do ev.score = fits[ev.members[1].name:match("^%a+")] end
    local pl = FG:Plan(ctx, evals)
    UI:RenderFillPlan(UI.ap.detail, pl, ctx)
    Fit.ClearCache(); FG.ClearCache()
    return (detail():match("Why this group\n([^\n]*)") or detail():match("WHY THIS GROUP\n([^\n]*)") or pl.status), pl
  end
  APPLICANTS = { one("Hol", "PALADIN", "HEALER", 65), one("Mag", "MAGE", "DAMAGER", 63), one("Ret", "PALADIN", "DAMAGER", 70),
    one("Dk", "DEATHKNIGHT", "DAMAGER", 252), one("Rog", "ROGUE", "DAMAGER", 260) }
  local fits = { Hol = 50, Mag = 80, Ret = 70, Dk = 60, Rog = 62 }
  local text = whyText(fits)
  ok(text == "Highest total fit (262) of the full groups that pass. Next best: Dk-Realm instead of Rog-Realm (total 2 lower).", "FP-4: no past keys: as before (" .. text .. ")")
  s.fill.preferTimed = true
  e.db.history = { { started = 9000, result = "timed", level = 10, dungeonKey = "AltarOfFangs", comp = { { label = "Dk", full = "Dk-Realm", classFile = "DEATHKNIGHT" } } } }
  e:Fire("HISTORY_CHANGED")
  text = whyText(fits)
  ok(text == "Highest total fit after past keys (265: 260 + 5) of the full groups that pass. Next best: Rog-Realm instead of Dk-Realm (total 3 lower).",
    "FP-4: past keys decided it (" .. text .. ")")
  fits.Rog = 65
  text = whyText(fits)
  ok(text:find("Tied with Rog-Realm in Dk-Realm's place (fit 65): past keys decide.", 1, true), "FP-4: ... and break a tie (" .. text .. ")")
  s.fill.preferTimed, e.db.history = false, {}
  e:Fire("HISTORY_CHANGED")
  -- A pair against two single players: not one swap.
  APPLICANTS = { one("Hol", "PALADIN", "HEALER", 65), one("Mag", "MAGE", "DAMAGER", 63), one("Ret", "PALADIN", "DAMAGER", 70),
    one("War", "WARLOCK", "DAMAGER", 265), { one("Dk", "DEATHKNIGHT", "DAMAGER", 252)[1], one("Rog", "ROGUE", "DAMAGER", 260)[1] } }
  fits = { Hol = 50, Mag = 80, Ret = 74, War = 73, Dk = 75 }
  text = whyText(fits)
  ok(text:find("(280) of the full groups that pass. Next best: total 3 lower. A group applying together", 1, true), "FP-4: two for one: only the total (" .. text .. ")")
  fits.Ret, fits.War = 75, 75
  text = whyText(fits)
  ok(text:find("Another group has the same total: the tiebreaks decided.", 1, true), "FP-4: ... and a tie names nobody (" .. text .. ")")
  fresh()
  UI:Hide(); RunTimers()
  GetTime = clock
  C_LFGList.InviteApplicant, C_LFGList.GetNumInvitedApplicantMembers = invite0, count0
  T:Release("test 107")
  e.state.keyLevelOverride = nil
  ROSTER, INSPECT_CACHE, LISTING, APPLICANTS, APPLICANT_STATUS = ROSTER0, INSPECT0, LISTING0, APPLICANTS0, STATUS0
  EnsembleDB = nil
end
do
  -- The posts (FP-6, FP-9 and the soothe and purge wording) and your brief (FP-7).
  EnsembleDB = nil
  local e = boot()
  local AS, AN, UD, DD, BR, s = e.Assignments, e.Analysis, e.UD, e.Dungeons, e.Brief, e.db.settings
  local NAMES = { "Ann", "Bob", "Cal", "Dee", "Eve" }
  local function planOf(dk, specs, me)
    local mem = {}
    for i, id in ipairs(specs) do
      local sp = UD:GetSpec(id)
      mem[i] = { specID = id, classFile = sp.class, role = sp.role, label = NAMES[i], isPlayer = i == (me or 1) or nil }
    end
    local r = AN:Analyze(mem, dk, s)
    return AS:Build(r, s), r
  end
  local function clean(t) return (tostring(t):gsub("|H.-|h", ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|[hr]", "")) end
  local function text(lines) return table.concat(lines, "\n") end
  local state = 7
  local function rnd(n) state = (state * 1103515245 + 12345) % 2147483648; return math.floor(state / 65536) % n + 1 end
  local tanks, healers, dps = UD:SpecsForRole("TANK"), UD:SpecsForRole("HEALER"), UD:SpecsForRole("DAMAGER")
  local function randomGroup() return { tanks[rnd(#tanks)], healers[rnd(#healers)], dps[rnd(#dps)], dps[rnd(#dps)], dps[rnd(#dps)] } end

  -- FP-6: Post everything has every critical and high cast that Post essentials has.
  local missing, uncovered, oddLine = {}, 0, nil
  for _, dk in ipairs(DD.order) do
    for _ = 1, 40 do
      local plan = planOf(dk, randomGroup())
      local ess = text(AS:EssentialLines(plan, "D"))
      for _, style in ipairs({ "full", "short" }) do
        local lines = AS:ChatLines(plan, "D", style)
        local all = text(lines)
        for _, x in ipairs((AS:BigRows(plan))) do
          -- (The short style names a player's dispels by type.)
          if ess:find(x.row.cast, 1, true) and not all:find(x.row.cast, 1, true) and not (style == "short" and x.kind == "dispel" and x.row.primary) then missing[x.row.cast] = true end
          if x.kind == "other" and not AS:OwnerNames(x) then uncovered = uncovered + 1 end
        end
        for _, l in ipairs(lines) do
          if #l > 255 or l:find("|", 1, true) or l:find("remove Soothe", 1, true) or l:find("remove Purge", 1, true) or l:find("[%.!?]%.$") then oddLine = l end
        end
      end
    end
  end
  ok(next(missing) == nil, "FP-6: Post everything leaves out no critical or high cast: " .. tostring((next(missing))))
  ok(oddLine == nil, "every line of it is plain and fits a chat message: " .. tostring(oddLine))
  local rlp = planOf("RubyLifePools", { 73, 65, 253, 63, 260 })
  ok(text(AS:ChatLines(rlp, "RLP", "full")):find("\nSTOP Flaming Barrage [Ashseer Flamelasher]: anyone with CC\n", 1, true)
    and text(AS:ChatLines(rlp, "RLP", "short")):find("\nSTOP Flaming Barrage: anyone with CC\n", 1, true), "FP-6: a stop anyone can take is a line of its own")
  for _, row in ipairs(rlp.others) do row.who = {} end
  ok(text(AS:ChatLines(rlp, "RLP", "full")):find("\nNobody covers STOP Flaming Barrage: plan defensives.", 1, true), "FP-6: and so is one nobody can take")

  -- FP-9: two mobs of The Blinding Vale cast a Light Bolt. The mob is named wherever the cast is.
  local bv = planOf("TheBlindingVale", { 73, 65, 253, 63, 260 })
  local bare, both = nil, true
  local posts = { AS:EssentialLines(bv, "BV"), AS:ChatLines(bv, "BV", "full"), AS:ChatLines(bv, "BV", "short") }
  for i, lines in ipairs(posts) do
    for _, l in ipairs(lines) do
      if (l:gsub("Light Bolt Volley", ""):gsub("Light Bolt %[", "")):find("Light Bolt", 1, true) then bare = l end
    end
    local t = text(lines)
    both = both and t:find("Light Bolt [Kezkitt]", 1, true) and (i == 1 or t:find("Light Bolt [Radiant Spellsower]", 1, true)) and true or false
  end
  ok(both and not bare, "FP-9: a post says which Light Bolt: " .. tostring(bare))
  ok(posts[3][2]:find("Disorienting Screech 1st, Light Bolt [Radiant Spellsower] 1st", 1, true), "FP-9: the short style adds a mob only there: " .. posts[3][2])
  local pri = AS:Priority(bv) or "none"
  ok(pri:find("Light Bolt [Kezkitt]", 1, true) and pri:find(" > Light Bolt [Radiant Spellsower]", 1, true), "FP-9: kick first ranks both: " .. pri)
  local job = { kicks = {}, stops = {}, dispels = {}, backups = {} }
  for _, row in ipairs(bv.kicks) do if row.cast == "Light Bolt" then job.backups[#job.backups + 1] = { row = row, cast = row.cast, kick = true } end end
  ok(AS:JobText(job, "full") == "Backup for Light Bolt [Kezkitt], Light Bolt [Radiant Spellsower]." or AS:JobText(job, "full") == "Backup for Light Bolt [Radiant Spellsower], Light Bolt [Kezkitt].",
    "FP-9: backing up both says both: " .. AS:JobText(job, "full"))
  local nokick = planOf("TheBlindingVale", { 257 })
  for _, row in ipairs(nokick.kicks) do row.kickers, row.stoppers = {}, nil end
  local un = text(AS:ChatLines(nokick, "BV", "full"))
  ok(un:find("Nobody can kick [^\n]*Light Bolt %[Kezkitt%]") and un:find("Nobody can kick [^\n]*Light Bolt %[Radiant Spellsower%]"), "FP-9: so does what nobody can kick: " .. un)

  -- Soothes and purges read as such, and only talk of defensives when their row lists one.
  local function nobody(dk, specs)
    local out = {}
    for _, l in ipairs(AS:ChatLines((planOf(dk, specs)), "D", "full")) do if l:find("^Nobody can") then out[#out + 1] = l end end
    return text(out)
  end
  local va = nobody("VoidscarArena", { 73, 65, 258, 63, 252 })
  ok(va:find("Nobody can soothe Bolster / Feral Rage / Bloodsurge.", 1, true) and not va:find("Soothe (", 1, true), "an enrage nobody can soothe: " .. va)
  local mr = nobody("MurderRow", { 73, 270, 251, 260, 71 })
  ok(mr:find("Nobody can purge Fel Crazed.", 1, true), "a buff nobody can purge: " .. mr)
  ok((mr .. "\n"):find("Nobody can soothe Back to Work!\n", 1, true) or not mr:find("Back to Work", 1, true), "no second full stop after a cast that ends in one")
  local dn = nobody("DenOfNalorakk", { 66, 65, 70, 258, 252 })
  ok(dn:find("Nobody can soothe Mother's Wrath / Bestial Wrath: use defensives (Blessing of Protection).", 1, true), "a soothe whose row lists a defensive names yours: " .. dn)
  local trash = AS:SectionLines(planOf("MurderRow", { 66, 65, 70, 258, 252 }), DD.list.MurderRow.requirements, "[Ensemble] On the way - ", "full")
  ok(text(trash):find("Nobody can soothe Back to Work!", 1, true) and not text(trash):find("remove Soothe", 1, true), "the trash post says the same")

  -- FP-7: your brief names every cast the plan names you for, and every need you can answer.
  -- What it only counts isn't yours, as the line says.
  local lost, more = {}, 0
  local function check(dk, specs, me)
    local plan, r = planOf(dk, specs, me)
    local b = BR:Build(dk, r, plan)
    local shown = {}
    for _, list in ipairs({ b.kick.mine, b.kick.free, b.kick.backup, b.stop.mine, b.stop.also, b.dispel.mine, b.dispel.backup, b.defense.mine, b.notYours, b.answer or {} }) do
      for _, x in ipairs(list) do shown[x.req.id] = (shown[x.req.id] or 0) + 1; if shown[x.req.id] > 1 then lost[x.req.id .. " twice"] = true end end
    end
    for _, x in ipairs(AS:Rows(plan)) do
      if not shown[x.row.req.id] then
        more = more + 1
        for _, list in ipairs({ x.row.stoppers or {}, x.row.who or {}, x.row.kickers or {}, { x.row.primary }, { x.row.backup } }) do
          for _, w in ipairs(list) do if w.index == me then lost[x.row.cast] = true end end
        end
      end
    end
    return b
  end
  for _, dk in ipairs(DD.order) do
    for _, list in ipairs({ tanks, healers, dps }) do for _, id in ipairs(list) do check(dk, { id }, 1) end end
    for _ = 1, 25 do check(dk, randomGroup(), rnd(5)) end
  end
  ok(next(lost) == nil and more > 100, "FP-7: nothing that's yours is only counted: " .. tostring((next(lost))) .. ", " .. more)
  e.UI:Show("dungeons"); RunTimers()
  local function brief(...)
    local L = e.UI.pp.brief
    L:Clear(); e.UI:RenderBrief(L, check(...)); L:Finish()
    local t = {}
    for i = 1, L.used do t[i] = clean(L.pool[i]:GetText()) end
    return text(t)
  end
  local tos = brief("TempleOfSethraliss", { 73, 257, 260, 72, 265 }, 1)
  ok(tos:find("Addle Mind Faithless Subjugator  instead of a Curse dispel, with Pummel", 1, true), "FP-7: a medium cast you stop instead of a dispel: " .. tos)
  local ret = brief("TheBlindingVale", { 70 }, 1)
  ok(ret:find("You can also answer: Bloodthorn Roots (Freedom), Earthrupture Strike (External).", 1, true), "FP-7: the smaller needs you can answer: " .. ret)
  ok(ret:find("When free: Light Bolt [Radiant Spellsower]", 1, true), "FP-9: your brief says which Light Bolt")
  e.UI:Hide(); RunTimers()
end
do
  -- Damaged saved data (MK-3): only the damaged part goes, and the window always opens.
  local function boots(saved)
    EnsembleDB = saved
    local e = boot()
    e.db.tourSeen, e.db.levelAsked = true, true
    e.UI:Show("history"); RunTimers()
    return e
  end
  local function run(more)
    local r = { key = "TempleOfSethraliss", mapID = 250, level = 12, time = 1700, timeLimit = 1800, deaths = 2, started = 1800000000, result = "overtime",
      comp = { { specID = 73, classFile = "WARRIOR", role = "TANK", name = "Ann", full = "Ann-Realm" }, { specID = 65, classFile = "PALADIN", role = "HEALER", name = "Bob", full = "Bob-Realm" } },
      gaps = { { title = "Bloodlust", key = "bloodlust", status = "missing", severity = "high" } }, affixes = { 9, 10 } }
    for k, v in pairs(more or {}) do r[k] = v end
    return r
  end
  local good = { "level", "time", "timeLimit", "deaths", "started" }
  local e = boots({ schema = 5, settings = { textSize = 0, window = { point = "MIDDLE", relPoint = "CENTER", x = 5, y = 5, width = 1000, height = 700 },
      bossWindow = { fontSize = -4, point = "RIGHT", relPoint = 5, x = "a", width = "wide" }, finderPanel = { docked = false, point = "Q", relPoint = "TOP", x = 1, y = 1 } },
    savedComps = { { name = "Mine", slots = { 73, 65, 0, 0, 0 }, created = "x", dungeon = 7 }, { name = "Other", slots = { 73, 0, 0, 0, 0 }, created = 5 } },
    bossNotes = { AltarOfFangs = { ["Rav'i"] = { text = "ALL: Mine", base = 7 }, ["Zul'jan"] = 7 }, KingsRest = 7 },
    errors = { 7, { msg = "a real one", count = "x", time = {} } },
    history = { run({ comp = { 7, { specID = "x", classFile = 5, name = "Ann", full = "Ann-Realm" }, false, { specID = 65, classFile = "PALADIN", name = "Bob", full = 5 } } }),
      run({ gaps = { 7, { title = 7 }, { title = "Bloodlust", status = "missing", source = {}, severity = 5 } } }), run({ affixes = { false, 9, "x" } }), 7,
      run({ level = "x" }), run({ time = "x", timeLimit = {} }), run({ deaths = "x" }), run({ started = "x" }), run({ result = "timed", upgrade = true }), run({ key = 7, mapID = "x" }),
      run({ comp = 7, gaps = 7, affixes = "x" }) } })
  local set, h = e.db.settings, e.db.history
  ok(e.UI.frame and e.UI.frame:IsShown() and set.textSize == 80, "MK-3: a text size of 0 is the smallest the slider has, and the window opens")
  ok(set.window.point == "CENTER" and set.window.x == 0 and set.window.width == 1000, "MK-3: a window point the game doesn't know: back to the middle, at its size")
  ok(set.bossWindow.point == nil and set.bossWindow.x == nil and set.bossWindow.width == nil and set.bossWindow.fontSize == e.BossWindow.FONT_MIN and set.finderPanel.docked and set.finderPanel.point == "TOPLEFT",
    "MK-3: the boss window and the Group Finder panel too")
  ok(#h == 10 and #h[1].comp == 2 and h[1].comp[1].full == "Ann-Realm" and h[1].comp[1].specID == nil and h[1].comp[2].specID == 65 and h[1].comp[2].full == nil,
    "MK-3: a run keeps the good players beside a bad one")
  ok(#h[2].gaps == 1 and h[2].gaps[1].title == "Bloodlust" and h[2].gaps[1].source == nil and h[2].gaps[1].severity == nil and #h[3].affixes == 1 and h[3].affixes[1] == 9, "MK-3: its good gaps and affixes too")
  local bad = { nil, nil, nil, { "level" }, { "time", "timeLimit" }, { "deaths" }, { "started" }, { "upgrade" } }
  local kept = true
  for i = 4, 8 do
    local gone = {}
    for _, k in ipairs(bad[i]) do gone[k] = true; kept = kept and h[i][k] == nil end
    for _, k in ipairs(good) do kept = kept and (gone[k] or h[i][k] ~= nil) end
    kept = kept and #h[i].comp == 2 and #h[i].gaps == 1
  end
  ok(kept and h[9].key == nil and h[9].mapID == nil and h[10].comp == nil and h[10].gaps == nil and h[10].affixes == nil and h[10].time == 1700, "MK-3: a bad number goes, the rest of the run stays")
  ok(e.db.savedComps[1].name == "Mine" and e.db.savedComps[1].created == nil and e.db.savedComps[1].dungeon == nil and e.db.savedComps[2].created == 5, "MK-3: so with a saved comp")
  ok(e.db.bossNotes.AltarOfFangs["Rav'i"].text == "ALL: Mine" and e.db.bossNotes.AltarOfFangs["Zul'jan"] == nil and e.db.bossNotes.KingsRest == nil and #e.db.errors == 1 and e.db.errors[1].count == nil,
    "MK-3: and with your boss-card edits and the kept errors")
  local seen = {}
  for i = 1, e.UI.hp.runs.used do seen[i] = tostring(e.UI.hp.runs.pool[i]:GetText()) end
  local page = table.concat(seen, "\n")
  ok(select(2, page:gsub("OVER TIME", "")) == 9 and page:find("Unknown dungeon  ", 1, true) and not page:find("map nil", 1, true) and not page:find("nil", 1, true), "MK-3: the History tab lists them all")
  ok(select(2, page:gsub("%a%a%a %d%d, %d%d:%d%d", "")) == 9, "a run without a start time shows no date")
  for _, tab in ipairs({ "composition", "applicants", "dungeons", "plan", "settings" }) do e.UI:SetTab(tab); RunTimers() end
  e.BossWindow:Show(); e.BossWindow:Hide()
  ok(e.Report:Build():find("a real one", 1, true) ~= nil, "MK-3: /ens report still writes")
  e.UI:Hide(); RunTimers()

  -- A clean save comes through untouched.
  local before = run()
  e = boots({ schema = 5, settings = { textSize = 110, window = { point = "TOPLEFT", relPoint = "BOTTOMLEFT", left = 40, top = 700, x = 0, y = 0, width = 1000, height = 700 } }, history = { run() } })
  local same = e.db.settings.textSize == 110 and e.db.settings.window.left == 40 and e.db.settings.window.point == "TOPLEFT"
  for k, v in pairs(before) do if type(v) ~= "table" then same = same and e.db.history[1][k] == v end end
  ok(same and #e.db.history[1].comp == 2 and e.db.history[1].comp[1].full == "Ann-Realm" and e.db.history[1].gaps[1].severity == "high" and #e.db.history[1].affixes == 2, "undamaged data isn't touched")
  e.UI:Hide(); RunTimers()

  -- Time lost is only read against this season's timed keys.
  local H, SEASON = e.History, e.Dungeons.SEASON_START
  local function key(level, time, started, result)
    return { key = "TempleOfSethraliss", level = level, result = result or "timed", time = time, started = started, splits = { { enc = 2124, t = time / 4 }, { enc = 2125, t = time / 2 } } }
  end
  local old, new, slow = key(12, 1200, SEASON - 100), key(10, 1500, SEASON + 100), key(12, 2000, SEASON + 200, "overtime")
  e.db.history = { slow, new, old }
  ok(H:BestTimed("TempleOfSethraliss", slow) == new, "a key is compared with a timed one of this season, not last season's at its level")
  e.db.history = { slow, old }
  ok(H:BestTimed("TempleOfSethraliss", slow) == nil and H:WorstStretch(slow) == nil and not (H:LastTime("TempleOfSethraliss") or { text = "" }).text:find("Most time lost", 1, true),
    "with none this season, nothing says where time was lost")
  ok(H:BestTimed("TempleOfSethraliss", key(12, 1300, SEASON - 50)) == old and #e.db.history == 2 and e.db.history[2] == old, "older keys still compare with each other, and stay in the history")
  e.db.history = {}

  -- MK-5: a key the game announces before it shows it as active.
  local ACTIVE0 = ACTIVE_CHALLENGE
  local hf
  for _, f in ipairs(ALLFRAMES) do if f._events and f._events.CHALLENGE_MODE_START and f._events.INSTANCE_ABANDON_VOTE_FINISHED then hf = f end end
  ACTIVE_CHALLENGE = nil
  e.db.activeRun = nil
  hf._scripts.OnEvent(hf, "CHALLENGE_MODE_START", 250)
  ok(e.db.activeRun and e.db.activeRun.mapID == 250 and e.db.activeRun.key == "TempleOfSethraliss", "MK-5: the start event's own map says which dungeon it is")
  e.db.activeRun = nil
  hf._scripts.OnEvent(hf, "CHALLENGE_MODE_START")
  ok(e.db.activeRun and e.db.activeRun.mapID == nil and e.db.activeRun.key == nil, "MK-5: with neither, it's recorded without one")
  e.db.activeRun = nil
  ACTIVE_CHALLENGE = ACTIVE0
  RunTimers()

  -- MK-4: a post in several lines stops when the group ends in the middle of it.
  local ROSTER0, SENT0 = ROSTER, SENT
  ROSTER = { player = { guid = "P", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" }, party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" } }
  SENT, PRINTED = {}, ""
  e.UI:SendLines({ "one", "two", "three" }, "Test")
  local first = #SENT
  ROSTER = { player = ROSTER.player }
  RunTimers()
  ok(first == 1 and #SENT == 1 and not PRINTED:find("two", 1, true) and not PRINTED:find("not in a group", 1, true), "MK-4: the group ended after the first line: nothing more is sent or printed (" .. #SENT .. ")")
  ROSTER = { player = ROSTER.player, party1 = { guid = "H", name = "Hal", class = "PRIEST", role = "HEALER" } }
  SENT = {}
  e.UI:SendLines({ "one", "two", "three" }, "Test"); RunTimers()
  ok(#SENT == 3 and SENT[3].msg == "three" and SENT[3].channel == "PARTY", "MK-4: with the group there, all of it goes out")
  local raid = IsInRaid
  SENT = {}
  e.UI:SendLines({ "one", "two" }, "Test"); IsInRaid = function() return true end; RunTimers(); IsInRaid = raid
  ok(#SENT == 2 and SENT[1].channel == "PARTY" and SENT[2].channel == "RAID", "MK-4: a group that became a raid gets the rest in raid chat")
  ROSTER, SENT = ROSTER0, SENT0
  EnsembleDB = nil
end

-- 109. Review fixes: main window, lists, menus
do
  local ROSTER0, LISTING0, INFO0, APPLICANTS0, INSPECT0, KEY0, LEVEL0, KEEP0 = ROSTER, LISTING, LISTING_INFO, APPLICANTS, INSPECT_CACHE, OWNED_KEY, OWNED_LEVEL, KEEP_VIEW
  local lead0 = UnitIsGroupLeader
  KEEP_VIEW = true
  local ns8, UI, T
  local ME = { guid = "P-me", name = "Me", class = "PALADIN", spec = 70, role = "DAMAGER" }
  local TANKY = { guid = "P-tank", name = "Tanky", class = "WARRIOR", spec = 73, role = "TANK" }
  local HEALY = { guid = "P-heal", name = "Healy", class = "PRIEST", spec = 256, role = "HEALER" }
  local function fresh()
    EnsembleDB, ROSTER, LISTING, LISTING_INFO, APPLICANTS = nil, { player = ME }, nil, nil, {}
    INSPECT_CACHE, OWNED_KEY, OWNED_LEVEL, INSTANCE, PRINTED, TIMERS = { ["P-tank"] = 73, ["P-heal"] = 256 }, nil, nil, nil, "", {}
    ns8 = boot(); UI, T = ns8.UI, ns8.Tracker
  end
  local function fire(ev, ...)
    for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev, ...) end end
  end
  local function said(text) return PRINTED:find(text, 1, true) ~= nil end
  local function plan() return table.concat(ns8.db.currentComp, ",") end

  -- UI-1: Copy party reads the party on the spot, on the planner too.
  fresh()
  ROSTER.party1, ROSTER.party2 = TANKY, HEALY
  UI:Show("composition"); RunTimers()
  UI:SetCompMode("planner"); RunTimers()
  ns8.db.currentComp = { 250, 105, 62, 64, 253 }
  ok(not T.enabled and #T:GetComp() == 0, "UI-1: on the planner nothing reads the party")
  UI.cp.copyLiveBtn:Click()
  ok(plan() == "73,256,70,0,0", "UI-1: Copy party copies the party: " .. plan())
  ok(not T.enabled, "UI-1: and lets go of the roster again")
  RunTimers()
  -- A member whose spec isn't known: named, and read by the next click.
  ns8.db.currentComp = { 250, 105, 62, 64, 253 }
  INSPECT_CACHE = { ["P-tank"] = 73 }
  ROSTER.party3 = { guid = "P-new", name = "Newbie", class = "MAGE", spec = 63, role = "DAMAGER" }
  PRINTED = ""
  UI.cp.copyLiveBtn:Click()
  ok(plan() == "73,256,70,0,0" and said("Spec not known yet: Newbie.") and T:IsHeldBy("copy"), "UI-1: an unread spec is named and read on: " .. plan() .. " / " .. PRINTED)
  INSPECT_CACHE["P-new"] = 63
  PRINTED = ""
  UI.cp.copyLiveBtn:Click()
  ok(plan() == "73,256,70,63,0" and PRINTED == "" and not T.enabled, "UI-1: the next click has it: " .. plan())
  -- Alone: nothing is lost.
  ROSTER = { player = ME }
  PRINTED = ""
  UI.cp.copyLiveBtn:Click(); RunTimers()
  ok(plan() == "73,256,70,63,0" and said("You're not in a group, so there's no party to copy."), "UI-1: alone the planner stays as it is: " .. plan())

  -- UI-3: a save without a name takes a number nobody has.
  fresh()
  UI:Show("composition"); RunTimers()
  local function save(a) ns8.db.currentComp = { a, 264, 63, 102, 259 }; UI.cp.nameBox:SetText(""); UI:SaveCurrent() end
  save(73); save(66)
  UI:DeleteSavedComp(ns8.db.savedComps[1])
  save(250)
  local names = {}
  for _, c in ipairs(ns8.db.savedComps) do names[#names + 1] = c.name .. "=" .. c.slots[1] end
  ok(table.concat(names, " ") == "Comp 2=66 Comp 1=250", "UI-3: an unnamed save never replaces another comp: " .. table.concat(names, " "))

  -- UI-14: loading a comp alone leaves the mode on Automatic; joining a party then shows the party.
  fresh()
  UI:Show("composition"); RunTimers()
  save(73)
  ns8.db.savedComps[1].dungeon = "KingsRest"
  UI:LoadSavedComp(ns8.db.savedComps[1]); RunTimers()
  ok(ns8.db.settings.compMode == "auto" and ns8.state.mode == "builder", "UI-14: loading a comp leaves Automatic on: " .. tostring(ns8.db.settings.compMode))
  UI:SetTab("plan"); RunTimers()
  ok(UI.pl.postEssBtn:IsEnabled() and not UI.pl.postWarn:IsShown(), "UI-14: alone there's no party to warn about")
  ROSTER.party1 = TANKY
  fire("GROUP_ROSTER_UPDATE"); RunTimers()
  ok(ns8.state.mode == "live" and not UI.pl.postWarn:IsShown(), "UI-14: in a party, Plan is the party's")
  -- Fixed on the planner in a real party: said over the buttons, and Post asks once more.
  ROSTER = { player = ME }
  UI:SetCompMode("planner"); RunTimers()
  ROSTER.party1 = TANKY
  fire("GROUP_ROSTER_UPDATE"); RunTimers()
  ok(UI.pl.postWarn:IsShown() and UI.pl.postWarn:GetText() == "This is the planner's group, not your party.", "UI-14: the planner in a real party says so by the Post buttons")
  ok(UI.pl.postEssBtn.tooltip:find("planner's group, not your party", 1, true) ~= nil, "UI-14: and in their hover")
  for _, b in ipairs(UI.pl.postButtons) do
    local label, before = b.text:GetText(), #SENT
    b:Click()
    ok(#SENT == before and b.text:GetText() == "Click again", "UI-14: one click on " .. label .. " sends nothing")
    b:Click()
    ok(#SENT > before and b.text:GetText() == label, "UI-14: the second click on " .. label .. " sends")
  end
  UI:SetCompMode("auto"); RunTimers()
  local before = #SENT
  UI.pl.postGapsBtn:Click()
  ok(ns8.state.mode == "live" and not UI.pl.postWarn:IsShown() and #SENT > before, "UI-14: the party's own post is one click")
  UI:Hide(); RunTimers()

  -- UI-4, UI-7, UI-23: while you host, the window reads the roster on every tab.
  fresh()
  OWNED_KEY, OWNED_LEVEL = 249, 12   -- your own keystone: Kings' Rest
  LISTING = "Temple of Sethraliss (Mythic Keystone)"   -- you list a friend's
  for i, x in ipairs({ { "WARRIOR", "TANK", 73 }, { "SHAMAN", "HEALER", 264 }, { "MAGE", "DAMAGER", 63 }, { "DRUID", "DAMAGER", 102 } }) do
    APPLICANTS[i] = { { name = "App" .. i .. "-Realm", class = x[1], role = x[2], spec = x[3], score = 2900 + i * 20, ilvl = 330 } }
  end
  UI:Show("applicants"); RunTimers()
  ok(ns8.FillGroup:Current().status == "ready", "UI-23: a full group is ready")
  UI.ap.compare = {}
  UI:TogglePin(2); UI:TogglePin(3); UI:SelectApplicant(3); RunTimers()
  local function kept() return table.concat(UI.ap.compare, ",") .. "/" .. tostring(UI.ap.selected) end
  ok(kept() == "2,3/3", "UI-7: two pinned, the second one open: " .. kept())
  local function dot() return UI.tabButtons.applicants.dot:IsShown() end
  for _, tab in ipairs({ "history", "settings", "dungeons" }) do
    UI:SetTab(tab); RunTimers()
    ok(dot() and T:IsHeldBy("window"), "UI-23: the dot shows on " .. tab)
    UI:SetTab("applicants")
    ok(kept() == "2,3/3", "UI-7: a look at " .. tab .. " loses nobody: " .. kept())
    RunTimers()
    ok(kept() == "2,3/3" and not dot(), "UI-7: nor once the roster is read: " .. kept())
  end
  UI:OpenSettings("fill"); RunTimers()
  local dk, how = UI:FillMustsDungeon()
  ok(dk == "TempleOfSethraliss" and how == "your listing", "UI-4: Settings > Fill group is on the listed dungeon: " .. dk .. ", " .. how)
  -- A closed window reads nothing, and still loses nobody.
  UI:Hide(); RunTimers()
  ok(not T.enabled, "UI-7: a closed window lets go of the roster")
  dk, how = UI:FillMustsDungeon()
  ok(dk == "TempleOfSethraliss" and how == "your listing", "UI-4: also with nothing reading the roster: " .. dk .. ", " .. how)
  UI:Show("applicants")
  ok(kept() == "2,3/3" and T.hosting, "UI-7: open again, with the listing read before the page is drawn: " .. kept())
  RunTimers()
  ok(kept() == "2,3/3" and T.hosting, "UI-7: and after: " .. kept())
  -- One of them leaves while you look elsewhere: only that pin goes.
  UI:SetTab("history"); RunTimers()
  APPLICANTS[2] = nil
  fire("LFG_LIST_APPLICANT_LIST_UPDATED"); RunTimers()
  UI:SetTab("applicants"); RunTimers()
  ok(kept() == "3/3", "UI-7: an applicant who left loses their pin: " .. kept())
  -- The listing ends, and starts, with another tab open.
  APPLICANTS[2] = { { name = "App2-Realm", class = "SHAMAN", role = "HEALER", spec = 264, score = 2940, ilvl = 330 } }
  UI:SetTab("settings"); RunTimers()
  ok(dot(), "UI-23: ready again")
  LISTING = nil
  fire("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  ok(not T.enabled and not dot(), "UI-23: the listing ends: nothing is read and the dot goes")
  ns8.db.settings.autoOpenOnListing = false
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  fire("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  ok(T:IsHeldBy("window") and dot() and UI.currentTab == "settings", "UI-23: a new listing: read again, the dot is back")
  -- A raid listing isn't hosting: nothing is held for it.
  LISTING, LISTING_INFO = "Some Raid", { categoryID = 3 }
  fire("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
  ok(not T.enabled, "UI-23: a raid listing holds nothing")
  LISTING, LISTING_INFO = nil, nil
  UI:Hide(); RunTimers()

  -- UI-5: another subject opens at the top; the same one stays where it was.
  local function deep(L)   -- scrolled down, in a view too small for the list
    L.sf.GetHeight = function() return 10 end
    L.sf:SetVerticalScroll(30)
  end
  fresh()
  UI:Show("dungeons"); RunTimers()
  UI:SetPrimerPick("AltarOfFangs"); RunTimers()
  local asks, brief = UI.pp.asks, UI.pp.brief
  deep(asks); deep(brief)
  UI:Refresh(); RunTimers()
  ok(asks.sf:GetVerticalScroll() == 30, "UI-5: a redraw of the same dungeon keeps your place")
  UI:SetPrimerPick("KingsRest"); RunTimers()
  ok(asks.sf:GetVerticalScroll() == 0 and brief.sf:GetVerticalScroll() == 0, "UI-5: another dungeon opens at the top: " .. asks.sf:GetVerticalScroll() .. "/" .. brief.sf:GetVerticalScroll())
  UI:OpenTrashEditor("KingsRest", 1); RunTimers()
  deep(UI.trashEditor.list)
  UI:RenderTrashEditor()
  ok(UI.trashEditor.list.sf:GetVerticalScroll() == 30, "UI-5: the same trash section keeps your place")
  UI:OpenTrashEditor("KingsRest", 2); RunTimers()
  ok(UI.trashEditor.list.sf:GetVerticalScroll() == 0, "UI-5: another trash section opens at the top")
  UI.trashEditor:Hide()
  ns8.db.currentComp = { 73, 264, 63, 102, 259 }
  for _, x in ipairs({ { "composition", UI.cp.ready }, { "plan", UI.pl.list } }) do
    ns8:SetManualDungeon("KingsRest"); UI:SetTab(x[1]); RunTimers()
    deep(x[2]); UI:Refresh()
    ok(x[2].sf:GetVerticalScroll() == 30, "UI-5: a redraw of " .. x[1] .. " keeps your place")
    ns8:SetManualDungeon("AltarOfFangs"); RunTimers()
    ok(x[2].sf:GetVerticalScroll() == 0, "UI-5: another dungeon on " .. x[1] .. " starts at the top")
  end
  ns8:SetManualDungeon("AUTO"); ns8.db.currentComp = { 0, 0, 0, 0, 0 }; RunTimers()
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  for i, x in ipairs({ { "WARRIOR", "TANK", 73 }, { "SHAMAN", "HEALER", 264 }, { "MAGE", "DAMAGER", 63 } }) do
    APPLICANTS[i] = { { name = "App" .. i .. "-Realm", class = x[1], role = x[2], spec = x[3], score = 2900 + i * 20, ilvl = 330 } }
  end
  UI:SetTab("applicants"); RunTimers()
  local D = UI.ap.detail
  deep(D)
  UI:SelectApplicant(UI.ap.selected); RunTimers()
  ok(D.sf:GetVerticalScroll() == 30, "UI-5: the same applicant again: your place is kept")
  UI:SelectApplicant(UI.ap.selected == 3 and 1 or 3); RunTimers()
  ok(D.sf:GetVerticalScroll() == 0, "UI-5: another applicant opens at the top")
  deep(D); UI.ap.band:Click(); RunTimers()
  ok(UI.ap.showPlan == true and D.sf:GetVerticalScroll() == 0, "UI-5: so does the Fill plan")
  deep(D); UI:SelectApplicant(1); RunTimers(); deep(D)
  UI:TogglePin(1); UI:TogglePin(2); RunTimers()
  ok(UI.ap.comparing and D.sf:GetVerticalScroll() == 0, "UI-5: and a comparison")
  UI:Hide(); RunTimers()

  -- UI-6: History on a dungeon without keys, and what the clear button clears.
  fresh()
  ns8.db.history = { { key = "TempleOfSethraliss", level = 10, result = "timed", time = 1500, timeLimit = 1800, started = 1, comp = {}, gaps = {}, splits = {}, deaths = 0 } }
  UI:Show("history"); RunTimers()
  UI.hp.filter = "AltarOfFangs"; UI:Refresh(); RunTimers()
  local function lines(L) local t = {} for i = 1, L.used do t[#t + 1] = L.pool[i]:GetText() end return table.concat(t, "\n") end
  local runs = lines(UI.hp.runs)
  ok(runs:find("No Altar of Fangs keys recorded yet.", 1, true) and runs:find("Show all dungeons|r|cff9499a8  (1 key)", 1, true) and not runs:find("No keys recorded", 1, true),
    "UI-6: no keys here isn't no keys: " .. runs)
  local all = UI.hp.runs.bpool[UI.hp.runs.bused]
  if all then all:Click(); RunTimers() end
  ok(UI.hp.filter == nil and lines(UI.hp.runs):find("Temple of Sethraliss", 1, true), "UI-6: one click shows the others")
  ok(UI.hp.clear.text:GetText() == "Clear all keys" and tostring(UI.hp.clear.tooltip):find("in every dungeon", 1, true), "UI-6: the button says it clears them all")

  -- UI-8: Reset section and the full reset show at once.
  fresh()
  local pve = PVEFrame
  PVEFrame = CreateFrame("Frame"); PVEFrame:Show()
  local s = ns8.db.settings
  local BW = ns8.BossWindow
  local function at(f) local p = rawget(f, "_point"); return p[4], p[5] end
  UI:Show("settings"); RunTimers()
  local hx, hy = at(UI.minimapButton)
  for _, full in ipairs({ false, true }) do
    local how = full and " (full reset)" or " (Reset section)"
    local function reset(section) if full then ns8:ResetDB() else UI:ResetSettingsSection(section) end RunTimers(); s = ns8.db.settings end
    s.minimap.angle = 90; UI:UpdateMinimapPosition()
    reset("general")
    local x, y = at(UI.minimapButton)
    ok(x == hx and y == hy, "UI-8: the minimap button is back in place" .. how)
    BW:Show()
    local b = s.bossWindow
    b.width, b.height, b.point, b.relPoint, b.x, b.y = 700, 600, "CENTER", "CENTER", 5, 5
    BW:ApplyGeometry()
    reset("bosses")
    ok(BW.frame:GetWidth() == 320 and BW.frame:GetHeight() == 210 and rawget(BW.frame, "_point")[1] == "RIGHT", "UI-8: so is the boss window" .. how)
    s.window.locked = true; UI:UpdateLockState()
    reset("appearance")
    ok(not s.window.locked and UI.lockBtn.text:GetText() == "Unlocked", "UI-8: the window is unlocked" .. how)
    s.applicantPanel, s.finderTooltip = false, false; UI:UpdateFinderPanel()
    ok(not T:IsHeldBy("finder") and not T:IsHeldBy("tooltip"), "UI-8: the applicant panel and its tooltip lines are off")
    reset("finder")
    ok(T:IsHeldBy("finder") and T:IsHeldBy("tooltip"), "UI-8: and back on" .. how)
  end
  -- The mode, when Composition is the open tab.
  ROSTER.party1 = TANKY
  UI:SetTab("composition"); UI:SetCompMode("planner"); RunTimers()
  ns8:ResetDB(); RunTimers()
  ok(ns8.state.mode == "live", "UI-8: a full reset in a party shows the party again")
  UI:Hide(); BW:Hide(); PVEFrame = pve; RunTimers()

  -- UI-13: nobody picked the dungeon the tab starts on.
  fresh()
  UI:Show("dungeons"); RunTimers()
  ok(UI.pp.dungeonBtn.tooltip:find("Nothing detected, so this is the first dungeon on the list", 1, true) and not UI.pp.dungeonBtn.tooltip:find("you picked", 1, true), "UI-13: " .. UI.pp.dungeonBtn.tooltip)
  UI:SetPrimerPick("KingsRest"); RunTimers()
  ok(UI.pp.dungeonBtn.tooltip:find("The dungeon you picked.", 1, true) ~= nil, "UI-13: a pick is one")
  UI:Hide()

  -- UI-15: joining a listed group opens nothing; listing one as its leader does.
  for _, case in ipairs({ { "alone", true }, { "leader", true }, { "member", false } }) do
    local who, opens = case[1], case[2]
    fresh()
    ns8.db.settings.fill.autoArm = true
    fire("PLAYER_ENTERING_WORLD"); RunTimers()
    if who ~= "alone" then ROSTER.party1 = TANKY end
    UnitIsGroupLeader = function(u) return who == "leader" and u == "player" end
    LISTING = "Temple of Sethraliss (Mythic Keystone)"
    fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", opens); RunTimers()   -- (the event says whether you created it)
    local open = UI.frame and UI.frame:IsShown() and UI.currentTab == "applicants" or false
    ok(open == opens and ns8.FillGroup.armed == opens, "UI-15: " .. who .. ": window " .. tostring(open) .. ", Auto-fill " .. tostring(ns8.FillGroup.armed))
    if who == "member" then
      -- Handed the lead later: nothing opens by itself, and the next listing is theirs.
      UnitIsGroupLeader = function(u) return u == "player" end
      fire("PARTY_LEADER_CHANGED"); fire("LFG_LIST_ACTIVE_ENTRY_UPDATE"); RunTimers()
      ok(not (UI.frame and UI.frame:IsShown()) and not ns8.FillGroup.armed, "UI-15: the lead alone doesn't open it either")
      LISTING = nil; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE")
      LISTING = "Murder Row (Mythic Keystone)"; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", true); RunTimers()
      ok(UI.frame:IsShown() and ns8.FillGroup.armed, "UI-15: their own listing does")
    end
    if UI.frame then UI:Hide() end
    ns8.FillGroup:SetArmed(false); RunTimers()
  end
  UnitIsGroupLeader = lead0

  -- UI-21: Settings > Boss cards opens the dungeon you're checking, not the last one looked at.
  fresh()
  ns8.BossWindow:Open("MurderRow"); ns8.BossWindow:Hide(true)
  ns8:SetManualDungeon("KingsRest"); UI:OpenSettings("bosses"); RunTimers()
  for _, b in ipairs(ALLFRAMES) do if rawget(b, "tooltip") == "Outside a dungeon it shows the dungeon you're checking." then b:Click() end end
  ok((ns8.BossWindow:Current()) == "KingsRest", "UI-21: it opened " .. tostring((ns8.BossWindow:Current())))
  ns8.BossWindow:Hide(true); UI:Hide(); RunTimers()

  -- UI-19: a menu is as wide as its longest row; a row that's cut anyway shows itself on hover.
  do
    local F
    for i = 1, 5 do local n, v = debug.getupvalue(getmetatable(UIParent).__index, i); if n == "Frame" then F = v end end
    F.GetUnboundedStringWidth = function(self)
      return 6 * #((tostring(rawget(self, "_text") or ""):gsub("|T.-|t", "++"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")))
    end
    fresh()
    OWNED_KEY, OWNED_LEVEL = 249, 12
    UI:Show("composition"); RunTimers()
    local function row(text) for _, b in ipairs(ALLFRAMES) do if b.text and b:IsShown() and type(b.text) == "table" and tostring(b.text:GetText()):find(text, 1, true) then return b end end end
    local anchor = CreateFrame("Button"); anchor:SetSize(100, 20)
    local long = "Trash before Kystia Manaheart  (where the guides have it)"   -- 57 letters: 342 px here
    UI:ShowMenu(anchor, { { text = "Short" }, { text = long } })
    local b = row(long)
    ok(b:GetWidth() >= 342 + 30 and row("Short"):GetWidth() == b:GetWidth() and not b._scripts.OnEnter, "UI-19: the menu fits its longest row: " .. b:GetWidth())
    UI:ShowMenu(anchor, { { text = "Short" } })
    ok(row("Short"):GetWidth() == 182, "UI-19: a short menu keeps its width")
    local very = ("A very long name "):rep(8)
    UI:ShowMenu(anchor, { { text = very }, { text = very .. "!", tooltip = "Its own tip" } })
    local tip
    local set0 = GameTooltip.SetText
    GameTooltip.SetText = function(_, t) tip = t end
    b = row(very); (b._scripts.OnEnter or print)(b)
    ok(b:GetWidth() == 452 and tip == very, "UI-19: past the limit the row says itself in full on hover")
    b = row(very .. "!"); (b._scripts.OnEnter or print)(b)
    ok(tip == "Its own tip", "UI-19: a row's own tooltip stays")
    GameTooltip.SetText = set0
    local many = {}
    for i = 1, 20 do many[i] = { text = "Row " .. i .. (" and more"):rep(6) } end
    UI:ShowMenu(anchor, many)
    b = row("Row 20 ")
    ok(b:GetWidth() == 252 and rawget(b, "_point")[4] == 4 + 260 and b._scripts.OnEnter ~= nil, "UI-19: two columns share the screen: " .. b:GetWidth())
    UI:HideMenu(); UI:Hide()
    F.GetUnboundedStringWidth = nil
  end

  -- UI-24: every must is drawn, however many were added.
  fresh()
  UI.fillMustsDk = nil
  UI:OpenSettings("fill"); RunTimers()
  UI.fillMustsDk = "KingsRest"
  for _, q in ipairs(ns8.FillGroup:OtherNeeds("KingsRest")) do ns8.FillGroup:SetMust("KingsRest", q.id, true) end
  UI:RefreshSettings()
  local drawn, last = 0, nil
  for _, r in ipairs(UI.fillMustRows) do if r.check:IsShown() then drawn, last = drawn + 1, r end end
  local want = 1 + #ns8.FillGroup:Musts("KingsRest").rows
  ok(want > 16 and drawn == want, "UI-24: " .. drawn .. " of " .. want .. " musts drawn")
  last.check:Click(); RunTimers()
  ok(#ns8.FillGroup:Musts("KingsRest").rows == want - 2, "UI-24: the last one can be unticked")
  UI:Hide()

  -- UI-26: one pop-up at a time, and none behind a closed window.
  fresh()
  UI:Show("composition"); RunTimers()
  local function up() local t = {} for _, k in ipairs({ "bestKey", "glossary", "whatsNew", "sources", "bestClasses", "share" }) do if UI[k] and UI[k]:IsShown() then t[#t + 1] = k end end return table.concat(t, " ") end
  for _, x in ipairs({ { "bestKey", "ShowBestKey" }, { "glossary", "ShowGlossary" }, { "sources", "ShowSources" }, { "whatsNew", "ShowWhatsNew" },
    { "bestClasses", "ShowBestClasses" }, { "share", "ShowImport" } }) do
    UI[x[2]](UI); RunTimers()
    ok(up() == x[1], "UI-26: only the last one opened shows: " .. up())
  end
  UI:Hide(); UI:Show(); RunTimers()
  ok(up() == "", "UI-26: the window opens again without it: " .. up())
  UI:Hide()

  -- UI-27: an empty planner without a dungeon has nothing to suggest yet, and says that.
  fresh()
  UI:Show("composition"); RunTimers()
  local function side() UI:Refresh(); return lines(UI.cp.sideList) end
  for _, view in ipairs({ "essentials", "everything" }) do
    ns8.db.settings.view.composition = view
    ns8.db.currentComp = { 0, 0, 0, 0, 0 }
    local t = side()
    ok(t:find("Pick a dungeon or a first spec to get suggestions.", 1, true) and not t:find("nothing left that this slot", 1, true), "UI-27: " .. view .. ": " .. t)
    ns8.db.currentComp = { 73, 0, 0, 0, 0 }
    ok(not side():find("Pick a dungeon or a first spec", 1, true), "UI-27: one player is enough (" .. view .. ")")
  end
  ns8.db.currentComp = { 0, 0, 0, 0, 0 }
  ns8:SetManualDungeon("KingsRest"); RunTimers()
  ok(not side():find("Pick a dungeon or a first spec", 1, true), "UI-27: so is a dungeon")
  UI:Hide()

  -- UI-28: reserved slots aren't players who are here.
  fresh()
  LISTING = "Temple of Sethraliss (Mythic Keystone)"
  UI:Show("applicants"); RunTimers()
  for _, id in ipairs({ 73, 264, 63, 102 }) do ns8.Players:Reserve(id) end
  RunTimers(); UI:Refresh()
  ok(#ns8.Players:Reservations() == 4 and UI.ap.context:GetText():find("Your party: 1/5 (4 reserved)   -   Open: none", 1, true) and not UI.ap.context:GetText():find("full", 1, true),
    "UI-28: " .. UI.ap.context:GetText())
  ns8.Players:ClearReservations("test"); RunTimers(); UI:Refresh()
  ok(UI.ap.context:GetText():find("Your party: 1/5   -   Open: Tank", 1, true) ~= nil, "UI-28: none reserved: " .. UI.ap.context:GetText())
  LISTING = nil
  UI:Hide(); RunTimers()

  -- UI-30: the only kicker's row says why a click does nothing.
  fresh()
  UI:Show("plan"); ns8:SetManualDungeon("KingsRest"); RunTimers()
  local function kick(comp)
    ns8.db.currentComp = comp; ns8.db.settings.view.plan = "everything"; UI:Refresh()
    for _, r in ipairs(UI.cp.lastPlan.kicks) do if #r.kickers > 0 then return r end end
  end
  local solo = kick({ 73, 257, 0, 0, 0 })
  local items = UI:OpenAssignMenu(nil, solo)
  ok(#solo.kickers == 1 and items[2].tooltip == "Nobody else here can kick it", "UI-30: alone: " .. tostring(items[2].tooltip))
  local pair = kick({ 73, 257, 63, 0, 0 })
  ns8.Assignments:SetOverride(UI.cp.lastAnalysis, pair.req.id, "kick", { pair.kickers[1].index }); RunTimers()
  for _, r in ipairs(UI.cp.lastPlan.kicks) do if r.req.id == pair.req.id then pair = r end end
  local on, off
  for _, it in ipairs(UI:OpenAssignMenu(nil, pair)) do if it.selected then on = it elseif it.tooltip then off = it end end
  ok(on.tooltip == "The only kicker on this one: add another first" and off.tooltip == "Click to add them to the rotation", "UI-30: " .. tostring(on.tooltip))
  off.onClick(); RunTimers()
  for _, r in ipairs(UI.cp.lastPlan.kicks) do if r.req.id == pair.req.id then pair = r end end
  ok(#pair.kickers == 2 and UI:OpenAssignMenu(nil, pair)[2].tooltip == "Click to take them out of the rotation", "UI-30: with two, either can go")
  UI:Hide()

  -- UI-17: on Settings > Data everything hangs from the warning above it, however many lines that takes.
  do
    fresh()
    UI:OpenSettings("data"); RunTimers()
    local function above(text)   -- what the piece with this text hangs from
      for _, f in ipairs(ALLFRAMES) do
        local label = type(rawget(f, "text")) == "table" and rawget(f.text, "_text") or rawget(f, "_text")
        if label == text then local p = rawget(f, "_point"); return p[1] == "TOPLEFT" and p[3] == "BOTTOMLEFT" and type(p[2]) == "table" and p[2] or nil end
      end
    end
    local note = above("Reset all Ensemble data")
    ok(note and note:GetText():find("^Wipes saved comps"), "UI-17: the reset button hangs from its warning")
    ok(above("Report a problem") and above("Report a problem").text:GetText() == "Reset all Ensemble data" and above("Game data") and above("Game data").text:GetText() == "Copy a bug report",
      "UI-17: and the rest from what's above it")
    UI:Hide()
  end

  UnitIsGroupLeader = lead0
  ROSTER, LISTING, LISTING_INFO, APPLICANTS, INSPECT_CACHE, OWNED_KEY, OWNED_LEVEL, KEEP_VIEW = ROSTER0, LISTING0, INFO0, APPLICANTS0, INSPECT0, KEY0, LEVEL0, KEEP0
  EnsembleDB = nil
end

-- 110. Data check: classes
do
  EnsembleDB = nil
  local ns = boot()
  local UD, A, LF = ns.UD, ns.Analysis, ns.ListingFit
  local set = ns.db.settings
  local off = setmetatable({ countTalentSources = false }, { __index = set })
  local function src(id, cap, name) for _, e in ipairs(UD:GetSpec(id).caps[cap] or {}) do if e.name == name then return e end end end
  local function finding(ids, key, s)
    local g = {}
    for i, id in ipairs(ids) do g[i] = { specID = id, role = UD:GetSpec(id).role, classFile = UD:GetSpec(id).class, label = "P" .. i } end
    for _, f in ipairs(A:Analyze(g, nil, s or set).findings) do if f.text:find(key, 1, true) then return f end end
  end

  -- An AoE stop a second talent makes: Blind with Airborne Irritant, Intimidation with Guttural Roar.
  for _, id in ipairs({ 259, 260, 261 }) do
    local e, one = src(id, "aoe_stop", "Blind (Airborne Irritant)"), src(id, "stop", "Blind")
    ok(e and e.talent and not e.pet and one and one.talent, "classes: Rogue " .. id .. ": Blind stops one, with Airborne Irritant several")
  end
  for id, pet in pairs({ [253] = true, [254] = false, [255] = true }) do
    local e = src(id, "aoe_stop", "Intimidation (Guttural Roar)")
    ok(e and e.talent and (e.pet or false) == pet and src(id, "stop", "Intimidation"), "classes: Hunter " .. id .. ": Intimidation with Guttural Roar is an AoE stop")
  end
  ok(not finding({ 259, 260, 261 }, "No AoE stop") and not finding({ 254 }, "No AoE stop"), "classes: a Rogue or a Hunter can bring the group's AoE stop")
  ok(finding({ 259, 254 }, "No AoE stop", off), "classes: not when optional talents don't count")
  ok(UD:SpellID("Blind (Airborne Irritant)") == 2094 and UD:SpellID("Intimidation (Guttural Roar)") == 19577, "classes: with the ability's own icon")
  -- Knowing Blind doesn't prove the second talent.
  local known0 = IsPlayerSpell
  IsPlayerSpell = function() return true end
  local mine = LF:PlayerProfile(259)
  IsPlayerSpell = known0
  ok(mine.caps.stop[2].name == "Blind" and not mine.caps.stop[2].talent, "classes: your Blind is certain once you know it")
  ok(mine.caps.aoe_stop[1].name == "Blind (Airborne Irritant)" and mine.caps.aoe_stop[1].talent, "classes: its AoE stop stays a maybe")

  -- Vengeance: Sigil of Chains is no talent since 12.1, so it counts with optional talents off.
  ok(not UD:IsSoft(src(581, "aoe_stop", "Sigil of Chains")) and not UD:IsSoft(src(581, "knockback", "Sigil of Chains")), "classes: Sigil of Chains is certain")
  ok(not finding({ 581 }, "No AoE stop", off) and not finding({ 581 }, "No stop-capable CC", off), "classes: and answers a stop without counting talents")

  -- Evoker: Zephyr speeds up the group as well.
  for _, id in ipairs({ 1467, 1468, 1473 }) do
    ok(src(id, "movement", "Zephyr") and src(id, "group_defensive", "Zephyr"), "classes: Evoker " .. id .. ": Zephyr is speed and a group defensive")
  end
  ok(not finding({ 1467 }, "No group movement-speed cooldown"), "classes: so an Evoker's group has a speed cooldown")

  -- Mistweaver's Tiger's Lust is a talent like the other Monks'.
  for _, id in ipairs({ 268, 269, 270 }) do ok(src(id, "freedom", "Tiger's Lust") and src(id, "freedom", "Tiger's Lust").talent, "classes: Monk " .. id .. ": Tiger's Lust is a talent") end

  -- Demonology dispels Magic with its Imp Lord talent: an Imp would cost the Felguard, its kick.
  local singe = src(266, "dispel_magic", "Singe Magic (Imp Lord)")
  ok(singe and singe.talent and not singe.pet and #UD:GetSpec(266).caps.dispel_magic == 1, "classes: Demonology's Magic dispel is the Imp Lord's")
  local cd, known = UD:Cooldown("Singe Magic (Imp Lord)", "dispel_magic", 266)
  ok(cd == 15 and known and src(265, "dispel_magic", "Singe Magic (Imp)").pet, "classes: every 15 s; the other Warlocks still need the Imp out")

  -- Paladin: Repentance left the game in 12.0.
  for _, id in ipairs({ 65, 66, 70 }) do ok(not src(id, "stop", "Repentance") and src(id, "stop", "Hammer of Justice"), "classes: Paladin " .. id .. ": no Repentance") end
  ok(UD:SpellID("Repentance") == nil, "classes: nor its icon")
end

-- 111. Data check: Altar of Fangs, Murder Row, Voidscar Arena, The Blinding Vale
-- (December 29, 2026: Method.gg, Icy Veins, Raider.IO's boss guides and every hotfix post since 12.1.)
do
  EnsembleDB = nil
  local e = boot()
  local DD, WT, BC, Lx = e.Dungeons, e.Walkthrough, e.BossCards, e.Links
  ok(#DD:Validate() == 0, "data check A: the data validates")
  local function req(key, id) for _, r in ipairs(DD.list[key].requirements) do if r.id == id then return r end end end
  -- The trash sections (by the boss they lead to) the walkthrough shows a row in.
  local function sections(key, id)
    local out = {}
    for _, st in ipairs(WT:Build(key).steps) do
      if st.kind == "trash" then for _, q in ipairs(st.reqs) do if q.id == id then out[#out + 1] = st.boss end end end
    end
    return table.concat(out, ",")
  end
  -- Murder Row: Warehouse Workers and Taskmasters lead to Zaen; imps, Flayers, Invokers,
  -- Warlocks, Doomguards and Lucsei to Xathuux; only Defiled Golems to Lithiel.
  for id, want in pairs({ MR_CORRODING = "1", MR_TANK = "1", MR_BLEEDS = "1,2,3", MR_SOOTHE = "2,3", MR_HEALTH_FUNNEL = "3",
      MR_CURSE_OF_DOOM = "3", MR_SPARE = "3", MR_BLADE_DANCE = "3,4" }) do
    ok(sections("MurderRow", id) == want, "Murder Row: " .. id .. " in trash section " .. want .. " (got " .. sections("MurderRow", id) .. ")")
  end
  ok(req("MurderRow", "MR_BLADE_DANCE").source:find("Defiled Slam (Defiled Golem)", 1, true), "Defiled Slam asks for the same group defensives")
  ok(req("MurderRow", "MR_SPARE").source:find("Doom Bolt (Doomguard)", 1, true), "Doom Bolt is the Doomguard's, not Lithiel's")
  -- The Blinding Vale: Petalwings and Saptors are on the way to Ruia too.
  ok(sections("TheBlindingVale", "BV_SCREECH") == "1,3" and sections("TheBlindingVale", "BV_HUNTING_LEAP") == "1,3",
    "The Blinding Vale: Screech and Hunting Leap before the first boss and before Ruia")
  -- Every row that names a trash cast to kick names its mob, so the plan can say who casts it.
  for _, x in ipairs({ { "VoidscarArena", "VA_VOLLEY", "Voidtouched Magi" }, { "VoidscarArena", "VA_LAVA_BOLT", "Enthralled Shaman" },
      { "MurderRow", "MR_SPARE", "Unleashed Imp" }, { "TheBlindingVale", "BV_LIGHTSPORE", "Lightspawn Lasher" } }) do
    ok(e.Assignments.MobName(req(x[1], x[2])) == x[3], x[2] .. ": cast by the " .. x[3])
  end
  -- Shared names link to this dungeon's spell, and as what it is here: Zaen's Envenom is a tank
  -- hit, not Altar of Fangs' interruptible cast; Lekshi's Thornblade isn't the Stalker's.
  local card = BC:Decorate("MurderRow", "Defensive for Envenom.")
  ok(card:find(":1222795:tank:Envenom|h", 1, true), "Zaen's card links his own Envenom: " .. card)
  ok(Lx:Decorate("Envenom (High Evolutionist)", nil, "AltarOfFangs"):find(":1307571:interrupt:Envenom|h", 1, true), "Altar of Fangs' Envenom is unchanged")
  ok(BC:Decorate("TheBlindingVale", "Heal Thornblade targets"):find(":1235640:bleed:Thornblade|h", 1, true)
    and Lx:Decorate(req("TheBlindingVale", "BV_BLEEDS").source, "bleed", "TheBlindingVale"):find(":1238076:bleed:Thornblade|h", 1, true),
    "the Trinity's Thornblade and the Stalker's each link their own spell")
  local dr = BC:Decorate("AltarOfFangs", "Death Rattle: run")
  ok(dr:find(":1299053:boss:Death Rattle|h", 1, true) and not dr:find("1294849", 1, true), "Death Rattle isn't linked as the trash Rattle: " .. dr)
  -- Ruia's Grievous Thrash and Ziekket's Thornspike are bleeds too, on their cards and in the row.
  local bleeds = req("TheBlindingVale", "BV_BLEEDS")
  for _, x in ipairs({ { 3, "Grievous Thrash (Lightwarden Ruia)" }, { 4, "Thornspike (Ziekket)" } }) do
    local on = false
    for _, id in ipairs(BC:Boss("TheBlindingVale", x[1]).reqs) do if id == "BV_BLEEDS" then on = true end end
    ok(on and bleeds.source:find(x[2], 1, true), "bleed cleanse on the boss card: " .. x[2])
  end
  local strike = false
  for _, l in ipairs(BC:Boss("MurderRow", 3).lines) do if l.role == "TANK" and l.text:find("Defensive for Legion Strike", 1, true) then strike = true end end
  ok(strike, "Xathuux: the tank is told to use a defensive on Legion Strike")
  -- Voidscar: Method recommends the right path before Atroxus in general, not "only" with Poison dispels.
  ok(not req("VoidscarArena", "VA_CORROSIVE").note:find("only", 1, true) and req("VoidscarArena", "VA_VOLLEY").note:find("left-hand path", 1, true),
    "Voidscar Arena: the path notes say what the guide says")
  EnsembleDB = nil
end

-- 112. Data check: Den of Nalorakk, Kings' Rest, Ruby Life Pools, Temple of Sethraliss, affixes
do
  EnsembleDB = nil
  local e = boot()
  local DD, AS, L, AF, WT = e.Dungeons, e.Assignments, e.Links, e.Affixes, e.Walkthrough
  ok(#DD:Validate() == 0, "112: the data validates")
  local function req(key, id) for _, r in ipairs(DD.list[key].requirements) do if r.id == id then return r end end end

  -- Two casters, two Lightning Bolts: each has its own tooltip.
  local function link(id) local r = req("DenOfNalorakk", id); return L:Decorate(r.source, "interrupt", "DenOfNalorakk") end
  ok(link("DN_NANEA_BOLT"):find(":1290205:", 1, true) and link("DN_SPARE"):find(":1246687:", 1, true), "112: Nanea's Lightning Bolt has its own spell ID")

  -- Rows that named no mob: which one to kick or watch.
  for _, x in ipairs({ { "DenOfNalorakk", "DN_EARTH_BOLT", "Earthwhisper Tender" }, { "DenOfNalorakk", "DN_EFFIGY_CURSE", "Spirit of Hunger" },
      { "DenOfNalorakk", "DN_WINTERS_SHROUD", "Fractured Shivercore" }, { "RubyLifePools", "RLP_SPARE", "Flashfrost Chillweaver" }, { "KingsRest", "KR_SPARE", "Risen Hexer" } }) do
    ok(AS.MobName(req(x[1], x[2])) == x[3], "112: " .. x[2] .. " names its mob: " .. tostring(AS.MobName(req(x[1], x[2]))))
  end
  for _, x in ipairs({ { "RubyLifePools", "RLP_SPARE", { "Blazebound Destroyer", "Tempest Channeler", "Ruinous Stormbringer" } }, { "KingsRest", "KR_SPARE", { "Queen Wasi", "Phantom Hex Priest" } } }) do
    for _, mob in ipairs(x[3]) do ok(req(x[1], x[2]).source:find("(" .. mob .. ")", 1, true), "112: " .. x[2] .. " names the " .. mob) end
  end

  -- A tank row shows only in trash that has one of its casts.
  local function trashHas(key, boss, id)
    for _, st in ipairs(WT:Build(key).steps) do
      if st.kind == "trash" and st.boss == boss then for _, q in ipairs(st.reqs) do if q.id == id then return true end end end
    end
    return false
  end
  ok(trashHas("RubyLifePools", 1, "RLP_TANK") and trashHas("RubyLifePools", 2, "RLP_TANK") and not trashHas("RubyLifePools", 3, "RLP_TANK"),
    "112: no tank buster row before Kyrakka and Erkhart")
  ok(trashHas("TempleOfSethraliss", 1, "TOS_TANK") and trashHas("TempleOfSethraliss", 4, "TOS_TANK") and not trashHas("TempleOfSethraliss", 2, "TOS_TANK"),
    "112: Temple's tank row stays out of the trash before Merektha")

  -- Boss cards: Vile Charge goes on a random player, and Chillstorm's target has a job.
  local function lineWith(key, boss, text)
    for _, l in ipairs(e.BossData.list[key][boss].lines) do if l.text:find(text, 1, true) then return l end end
  end
  local vc, cs = lineWith("TempleOfSethraliss", 4, "Vile Charge"), lineWith("RubyLifePools", 1, "Chillstorm on you")
  ok(vc and vc.role == "ALL" and #vc.text <= 60, "112: Vile Charge is everyone's, not the tank's")
  ok(cs and cs.role == "ALL" and #cs.text <= 60, "112: whoever has Chillstorm drops it away from the group")

  -- What a missed kick does, and how to remove it.
  ok(req("KingsRest", "KR_WRETCHED").note:find("Disease DoT", 1, true) and req("KingsRest", "KR_POISON_NOVA").note:find("Poison DoT", 1, true)
    and req("KingsRest", "KR_DEATHLY_ROAR").note:find("fear", 1, true), "112: Kings' Rest's kicks say what lands")

  -- Lindormi's Guidance: keystone levels 2-5 (Blizzard), so +5 has it beside the Bargain.
  local function active(level)
    local t = {}
    for _, a in ipairs((AF:Active(level, { 165, 158, 10, 9, 147 }))) do t[#t + 1] = a.def.key end
    return table.concat(t, " ")
  end
  ok(active(2) == "LINDORMI" and active(4) == "LINDORMI" and active(5) == "LINDORMI VOIDBOUND" and active(6) == "VOIDBOUND"
    and active(7) == "VOIDBOUND FORTIFIED" and active(10) == "VOIDBOUND FORTIFIED TYRANNICAL" and active(12) == "FORTIFIED TYRANNICAL GUILE",
    "112: the affixes at each key level: +5 " .. active(5) .. ", +6 " .. active(6))
  EnsembleDB = nil
end

-- 113. Final review
do
  local ROSTER0, LISTING0, INFO0, APPLICANTS0, STATUS0, INSTANCE0 = ROSTER, LISTING, LISTING_INFO, APPLICANTS, APPLICANT_STATUS, INSTANCE
  local activity0, entry0 = C_LFGList.GetActivityInfoTable, C_LFGList.GetActiveEntryInfo
  local ME = { guid = "P-me", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" }
  local n
  local function fire(ev, ...)
    for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev, ...) end end
  end
  local function fresh()
    EnsembleDB, ROSTER, INSTANCE, APPLICANTS, APPLICANT_STATUS, TIMERS = nil, { player = ME }, { "Dornogal", "none" }, {}, {}, {}
    LISTING = { activityIDs = { 777 }, name = "x", requiredDungeonScore = 0 }
    C_LFGList.GetActiveEntryInfo = function() return LISTING end
    C_LFGList.GetActivityInfoTable = function() return { fullName = "Temple of Sethraliss (Mythic Keystone)", isMythicPlusActivity = true, categoryID = 2 } end
    n = boot(); RunTimers()
  end
  local function app(id, name, spec, score)
    local s = n.UD.specs[spec]
    APPLICANTS[id] = { { name = name .. "-Realm", class = s.class, spec = spec, role = s.role, score = score, itemLevel = 715, level = 90,
      tank = s.role == "TANK", healer = s.role == "HEALER", damage = s.role == "DAMAGER" } }
  end

  -- RP-3: "From my listing": raising the listing's own minimum changes who is skipped at once.
  fresh()
  app(1, "Heala", 264, 2600); app(2, "Healb", 65, 2000); app(11, "Da", 63, 2600); app(12, "Db", 259, 2000); app(13, "Dc", 254, 2600)
  n.db.settings.fill.rating = { on = true, source = "listing" }
  n:Fire("FILL_SETTINGS_CHANGED")
  n.UI:Show("applicants"); RunTimers()
  ok(#n.FillGroup:Current().skipped == 0, "RP-3: the listing asks for nothing: nobody skipped")
  LISTING = { activityIDs = { 777 }, name = "x", requiredDungeonScore = 2500 }
  fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", false); RunTimers()
  ok(#n.FillGroup:Current().skipped == 2, "RP-3: it asks for 2500 now: two are skipped (" .. #n.FillGroup:Current().skipped .. ")")

  -- RP-4: a friend whose name the game hasn't loaded yet isn't somebody else.
  for _, first in ipairs({ "Ann", "Unknown" }) do
    fresh()
    n.UI:Show("applicants"); RunTimers()
    n.Players:Reserve(63, "Ann-Realm"); n.Players:Reserve(259); n.Players:Reserve(254); RunTimers()
    ROSTER.party1 = { guid = "G1", name = first, realm = first == "Ann" and "Realm" or nil, class = "MAGE", spec = 63, role = "DAMAGER" }
    fire("GROUP_ROSTER_UPDATE"); RunTimers()
    ROSTER.party1.name, ROSTER.party1.realm = "Ann", "Realm"
    fire("GROUP_ROSTER_UPDATE"); RunTimers()
    ok(#n.db.reserved.list == 2, "RP-4: joined as " .. first .. ": only their own slot is used up (" .. #n.db.reserved.list .. ")")
  end

  -- RP-2: with nothing reserved, asking about reserved slots reads no applicant; with one, only the invited.
  fresh()
  for i = 1, 40 do app(i, "App" .. i, 63, 2000) end
  local reads, member0 = 0, C_LFGList.GetApplicantMemberInfo
  C_LFGList.GetApplicantMemberInfo = function(...) reads = reads + 1; return member0(...) end
  n.UI:ReservedText(); n.UI:ReadyTitle()
  local none = reads
  n.Players:Reserve(259); reads = 0
  APPLICANT_STATUS = { [3] = "invited" }
  n.Players:Held()
  ok(none == 0 and reads == 1, "RP-2: reserved slots read only the invited applicants (" .. none .. ", " .. reads .. ")")
  C_LFGList.GetApplicantMemberInfo = member0

  -- RP-6 and the Mistweaver's own Detox.
  local head = n.History:Lesson({ key = "KingsRest", result = "overtime", deaths = 1, gaps = {}, comp = {} }, {})
  ok(type(head) == "string" and head:find("(1 death)", 1, true) ~= nil, "RP-6: one death (" .. tostring(head) .. ")")
  ok(n.UD:SpellID("Detox", 270) == 115450 and n.UD:SpellID("Detox", 268) == 218164 and n.UD:SpellID("Detox") == 218164
    and n.Links:Ability("Detox", "dispel_magic", 270):find("115450", 1, true) ~= nil, "a Mistweaver's Detox is their own spell")

  C_LFGList.GetActivityInfoTable, C_LFGList.GetActiveEntryInfo = activity0, entry0
  ROSTER, LISTING, LISTING_INFO, APPLICANTS, APPLICANT_STATUS, INSTANCE = ROSTER0, LISTING0, INFO0, APPLICANTS0, STATUS0, INSTANCE0
  EnsembleDB = nil
end

-- 114. Interface review: what you opened, the tour's text, History's place
do
  local ROSTER0, LISTING0, APPLICANTS0, INSTANCE0 = ROSTER, LISTING, APPLICANTS, INSTANCE
  EnsembleDB, LISTING, APPLICANTS, INSTANCE, TIMERS = nil, nil, {}, nil, {}
  KEEP_VIEW = true   -- Essentials is where gaps open
  ROSTER = { player = { guid = "P-me", name = "Me", class = "PALADIN", spec = 70, role = "DAMAGER" },
    party1 = { guid = "P-1", name = "Tank", class = "WARRIOR", spec = 73, role = "TANK" },
    party2 = { guid = "P-2", name = "Heal", class = "PRIEST", spec = 257, role = "HEALER" } }
  local n = boot(); local UI = n.UI
  UI:Show("composition"); RunTimers()
  -- RU-1: a gap you opened is still open after a look at a tab that doesn't read the group.
  UI:SetOpen("gap:bloodlust", true); RunTimers()
  ok(UI.expand["gap:bloodlust"] == true, "RU-1: a gap opens")
  for _, tab in ipairs({ "settings", "history", "dungeons" }) do
    UI:SetTab(tab); RunTimers(); UI:SetTab("composition"); RunTimers()
    ok(UI.expand["gap:bloodlust"] == true, "RU-1: it stays open after a look at " .. tab)
  end
  UI:Hide(); RunTimers(); UI:Show("composition"); RunTimers()
  ok(UI.expand["gap:bloodlust"] == true, "RU-1: and after closing the window")

  -- RU-2: the tour's text follows the page between Essentials and Everything.
  n.Tour:Start(); RunTimers()
  local step, body = n.Tour.STEPS[n.Tour.step], n.Tour.frame.body
  ok(step.everything and body:GetText() == step.text, "RU-2: the first step describes Essentials")
  UI:SetView(step.tab, "everything"); RunTimers()
  ok(body:GetText() == step.everything, "RU-2: and Everything once you pick it")
  n.Tour:Stop()

  -- RU-3: another dungeon's keys start at the top; a redraw keeps your place.
  for i = 1, 6 do
    n.db.history[i] = { key = i % 2 == 0 and "KingsRest" or "RubyLifePools", level = 10, result = "timed", time = 1500,
      timeLimit = 1800, started = 1700000000 + i * 3600, comp = {}, gaps = {}, deaths = 1 }
  end
  UI:SetTab("history"); RunTimers()
  local runs, insights = UI.hp.runs.sf, UI.hp.insights.sf
  for _, sf in ipairs({ runs, insights }) do
    sf.GetHeight = function() return 10 end   -- a view too small for the list
    sf:SetVerticalScroll(30)
  end
  UI:Refresh()
  ok(runs:GetVerticalScroll() == 30 and insights:GetVerticalScroll() == 30, "RU-3: a redraw of History keeps your place")
  UI.hp.filter = "KingsRest"; UI:Refresh()
  ok(runs:GetVerticalScroll() == 0 and insights:GetVerticalScroll() == 0, "RU-3: another dungeon starts at the top")

  ROSTER, LISTING, APPLICANTS, INSTANCE = ROSTER0, LISTING0, APPLICANTS0, INSTANCE0
  EnsembleDB, KEEP_VIEW = nil, nil
end

-- 115. Ratings review
do
  EnsembleDB = nil
  local n = boot()
  local A, UD, UI = n.Analysis, n.UD, n.UI
  local set = n.db.settings
  local id = {}
  for sid, p in pairs(UD.specs) do id[p.name .. " " .. p.class] = sid end
  local function G(...)
    local t = {}
    for i, name in ipairs({ ... }) do local p = UD:GetSpec(id[name]); t[i] = { specID = id[name], role = p.role, classFile = p.class, label = name } end
    return t
  end
  local function plain(x) return (tostring(x):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t%s*", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  local function linked(x) return tonumber(x:match("Haddon:Ensemble:%a:(%d+)")) end

  -- A purge or soothe no cast is short of is no gap, so nobody is suggested for bringing one.
  local function has(r, cap) for _, f in ipairs(r.findings) do if f.cap == cap then return true end end return false end
  local g = G("Protection PALADIN", "Restoration SHAMAN", "Unholy DEATHKNIGHT", "Demonology WARLOCK")
  ok(not has(A:Analyze(g, "TheBlindingVale", set), "soothe") and not has(A:Analyze(g, "AltarOfFangs", set), "soothe"), "no soothe note where nothing asks for one or stops answer it")
  ok(has(A:Analyze(g, "MurderRow", set), "soothe") and has(A:Analyze(g, "NONE", set), "soothe"), "but where a cast is short of it, and with no dungeon")

  -- One need, one entry: the general finding joins the cast that says the same.
  local r = A:Analyze(G("Vengeance DEMONHUNTER", "Discipline PRIEST", "Fury WARRIOR"), "KingsRest", set, { keyLevel = 12 })
  local twice, seen = nil, {}
  for _, e in ipairs(A:StillNeeded(r)) do
    if #e.findings > 0 then for _, o in ipairs(A:StillNeeded(r)) do if o.title ~= e.title and o.keys[1] == e.keys[1] and o.status == e.status then twice = e.title end end end
    seen[e.title] = true
  end
  ok(not twice and seen["Poison dispel or Freedom (root/snare removal)"] and not seen["Poison dispel"], "a missing Poison dispel is listed once: " .. tostring(twice))

  -- Two casters with a spell of the same name: every link goes to the caster's own.
  local function req(dk, rid) for _, q in ipairs(n.Dungeons.list[dk].requirements) do if q.id == rid then return q end end end
  ok(linked(A.CastLink(req("DenOfNalorakk", "DN_NANEA_BOLT"))) == 1290205 and linked(A.CastLink(req("TheBlindingVale", "BV_SPARE"))) == 1238063
    and linked(A.CastLink(req("TheBlindingVale", "BV_BLEEDS"))) == 1238076 and linked(A.CastLink(req("TheBlindingVale", "BV_LIGHT_BOLT"))) == 1235616, "links follow the caster")
  ok(plain(A.CastLink(req("DenOfNalorakk", "DN_NANEA_BOLT"))) == "Lightning Bolt", "without naming the caster")

  -- Suggestions: a cast's name once, and a need once.
  local lightBolt, repeated
  for _, dk in ipairs({ "TheBlindingVale", "MurderRow", "TempleOfSethraliss" }) do
    for _, grp in ipairs((A:SuggestClasses({ G("Protection WARRIOR")[1] }, n.SLOT_ROLES, dk, set, 40))) do
      for _, c in ipairs(grp.classes) do
        local all = plain(table.concat(c.reasons, "; "))
        for _, w in ipairs(c.reasons) do
          local _, times = (plain(w):gsub(" for ", ", ") .. ","):gsub(", Light Bolt%f[,]", "")
          if times > 1 then lightBolt = plain(w) end
        end
        if all:find("covers Soothe (enrage) for", 1, true) and all:find("adds soothe", 1, true) or all:find("covers Purge (enemy Magic) for", 1, true) and all:find("adds purge", 1, true) then repeated = all end
      end
    end
  end
  ok(not lightBolt, "two Light Bolts are named once: " .. tostring(lightBolt))
  ok(not repeated, "no \"adds soothe\" beside the cast it covers: " .. tostring(repeated))

  -- The severity on an Interrupt gap is that of what the line names.
  UI:Show("composition"); UI:SetView("composition", "essentials"); RunTimers()
  for s, name in ipairs({ "Vengeance DEMONHUNTER", "Discipline PRIEST", "Fury WARRIOR" }) do n.db.currentComp[s] = id[name] end
  n:SetManualDungeon("MurderRow", false); UI:Refresh()
  local t = {}
  for i = 1, UI.cp.ready.used do t[i] = plain(UI.cp.ready.pool[i]:GetText()) end
  t = table.concat(t, "\n")
  ok(t:find("Interrupt for the kick rotation + 1 more  HIGH", 1, true), "a short kick count leads over a spare kick: " .. t)

  -- One tank buster.
  local me = G("Discipline PRIEST"); me[1].isPlayer = true
  r = A:Analyze(me, "TheBlindingVale", set)
  local b = n.Brief:Build("TheBlindingVale", r, n.Assignments:Build(r))
  ok(b.defense.count == 1 and b.defense.label == "heal through it or use an external", "one tank buster: " .. tostring(b.defense.label))
  EnsembleDB = nil
end

-- 116. A player's walk: the dungeon stays when the group fills, and the lines around it
do
  local ROSTER0, LISTING0, APPLICANTS0, STATUS0, INSTANCE0 = ROSTER, LISTING, APPLICANTS, APPLICANT_STATUS, INSTANCE
  local INSPECT0, KEY0, LEVEL0 = INSPECT_CACHE, OWNED_KEY, OWNED_LEVEL
  KEEP_VIEW = true
  local n, UI, T
  local ME = { guid = "P-me", name = "Me", class = "WARRIOR", spec = 73, role = "TANK" }
  local function fire(ev, ...)
    for _, fr in ipairs(ALLFRAMES) do if fr._events[ev] and fr._scripts.OnEvent then fr._scripts.OnEvent(fr, ev, ...) end end
  end
  local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h(.-)|h", "%1")) end
  local function text(L) local t = {} for i = 1, L.used do t[i] = plain(L.pool[i]:GetText()) end return table.concat(t, "\n") end
  local function fresh()
    EnsembleDB, ROSTER, LISTING, APPLICANTS, APPLICANT_STATUS, INSTANCE, TIMERS = nil, { player = ME }, nil, {}, {}, nil, {}
    INSPECT_CACHE, OWNED_KEY, OWNED_LEVEL = { G1 = 257, G2 = 63, G3 = 259, G4 = 254 }, nil, nil
    n = boot(); UI, T = n.UI, n.Tracker
    RunTimers()
  end
  local MATES = { { "PRIEST", 257, "HEALER" }, { "MAGE", 63, "DAMAGER" }, { "ROGUE", 259, "DAMAGER" }, { "HUNTER", 254, "DAMAGER" } }
  local function fill(k)
    for i, m in ipairs(MATES) do ROSTER["party" .. i] = i <= k and { guid = "G" .. i, name = "Mate" .. i, class = m[1], spec = m[2], role = m[3] } or nil end
    fire("GROUP_ROSTER_UPDATE"); RunTimers()
  end
  local function list(name) LISTING = name; fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", name ~= nil); RunTimers() end

  -- RW-1: the group fills, the listing ends: the plan stays on its dungeon and level.
  fresh()
  list("Kings' Rest (Mythic Keystone)")
  UI:Show("composition"); fill(3)
  n:SetKeyLevel("KingsRest", 12, "live")
  fill(4); list(nil)
  ok(n:GetEffectiveDungeon(true) == "KingsRest" and n:KeyLevel("KingsRest") == 12, "RW-1: full and unlisted: still Kings' Rest +12")
  UI:Refresh()
  ok(UI.cp.dungeonBtn.tooltip:find("the dungeon your group was listed for", 1, true) ~= nil and UI.cp.sumTitle:GetText():find("+12", 1, true) ~= nil,
    "RW-1: and says where it's from: " .. tostring(UI.cp.dungeonBtn.tooltip))
  UI:SetTab("dungeons"); RunTimers()
  ok(UI:PrimerDetected() == "KingsRest", "RW-1: the Dungeon tab follows it too")
  -- Another listing, another dungeon, or leaving the group ends it.
  list("Murder Row (Mythic Keystone)")
  ok(select(1, T:DetectDungeon()) == "MurderRow" and n:KeyLevel("MurderRow") == nil, "RW-1: a new listing takes over, without the old level")
  list(nil)
  INSTANCE = { "Temple of Sethraliss", "party", 23, 1877 }
  ok(select(1, T:DetectDungeon()) == "TempleOfSethraliss", "RW-1: inside another dungeon, that one counts")
  INSTANCE = nil
  ok(T:DetectDungeon() == nil, "RW-1: and the old listing is forgotten")
  list("Murder Row (Mythic Keystone)"); list(nil)
  ok(select(2, T:DetectDungeon()) == "listed", "RW-1: listed again")
  ROSTER = { player = ME }; fire("GROUP_LEFT"); fire("GROUP_ROSTER_UPDATE"); RunTimers()
  ok(T:DetectDungeon() == nil, "RW-1: you left the group: nothing is left over")
  list("Murder Row (Mythic Keystone)"); n:SetKeyLevel("MurderRow", 14, "live"); list(nil)
  ok(T:DetectDungeon() == nil and n:KeyLevel("MurderRow") == nil, "RW-1: delisted alone: gone, with its level")

  -- RW-35: applicant cards grow with the text, so "Group after" keeps its own line.
  fresh()
  ok(UI:CardH() == 80, "RW-35: cards are as tall as before at the usual text size (" .. UI:CardH() .. ")")
  n.db.settings.textSize = 125; n:Fire("SETTINGS_CHANGED", "textSize")
  local big = UI:CardH()
  ok(big >= 90 and big <= 100, "RW-35: and taller at 125% (" .. big .. ")")
  n.db.settings.textSize = 100

  -- RW-36: no open slot is the reason before the class rule; with one open, the class is.
  local function app(id, name, class, spec, role)
    APPLICANTS[id] = { { name = name .. "-Realm", class = class, spec = spec, role = role, score = 2500, itemLevel = 715, level = 90,
      tank = role == "TANK", healer = role == "HEALER", damage = role == "DAMAGER" } }
  end
  local function skipped()
    n.FillGroup.ClearCache()
    local t = {}
    for _, x in ipairs(n.FillGroup:Current().skipped) do t[#t + 1] = x.ev.members[1].name:match("^%a+") .. ": " .. x.reason end
    return table.concat(t, "; ")
  end
  fresh(); list("Kings' Rest (Mythic Keystone)"); fill(2)
  UI:Show("applicants"); RunTimers()
  app(1, "Tan", "WARRIOR", 73, "TANK"); app(2, "Fro", "MAGE", 64, "DAMAGER")
  fire("LFG_LIST_APPLICANT_LIST_UPDATED"); RunTimers()
  local got = skipped()
  ok(not got:find("Tan", 1, true) and got:find("Fro: same class as Mate2", 1, true), "RW-36: a second tank has no slot; a second mage repeats a class: " .. got)

  -- RW-37 and RR-1: covered, but not by a dispel: it says so.
  fresh()
  UI:SetAllViews("essentials")
  for i, id in ipairs({ 250, 264, 64, 253, 577 }) do n.db.currentComp[i] = id end
  UI:Show("composition"); n:SetManualDungeon("AltarOfFangs", false); n:SetKeyLevel("AltarOfFangs", 12, "planner"); RunTimers()
  local t = text(UI.cp.ready)
  ok(t:find("Disease dispel (another way)", 1, true) and not t:find("MISSING  Disease", 1, true)
    and not plain(UI.cp.sumRisks:GetText()):find("Disease", 1, true), "RR-1: Freedom answers Regurgitate: Disease dispel isn't missing: " .. t)
  UI:Hide()
  ROSTER, LISTING, APPLICANTS, APPLICANT_STATUS, INSTANCE = ROSTER0, LISTING0, APPLICANTS0, STATUS0, INSTANCE0
  INSPECT_CACHE, OWNED_KEY, OWNED_LEVEL = INSPECT0, KEY0, LEVEL0
  EnsembleDB, KEEP_VIEW = nil, nil
end

print(string.format("%d passed, %d failed", passes, fails))
return fails
