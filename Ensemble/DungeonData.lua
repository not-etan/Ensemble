-- Ensemble / DungeonData.lua  (Feature 5 data)
-- HAND-MAINTAINED. Update by editing this file; ships with normal addon releases.
-- Re-check after every hotfix / M+ tuning pass.
--
-- Requirement fields
--   id            unique string
--   need          capability key from UtilityDatabase (UD.CAPS)
--   alt           optional list of other capability keys that also satisfy it
--   severity      "critical" | "high" | "medium" | "low"
--   minProviders  how many distinct group members should be able to answer it
--   source        the ability that creates the need, and where it happens
--   note          optional handling note
--   category      optional override: "interrupts" | "dispels" | "stops" | "tank" | "other"
--                 (default: derived from the `need` key's category in UD.CAPS)
--   confidence    "verified" | "needs_verification"
--
-- Sources: the five Midnight dungeons started from the seed data supplied with the build
-- spec (Method.gg / Icy Veins / Wowhead, mid-August 2026). All eight dungeons were then
-- checked against Method.gg's Season 2 dungeon guides and per-dungeon ability trackers
-- (Interrupt / Stop / Freedom tags, spell IDs). Entries whose handling those pages state are
-- "verified"; anything inferred (e.g. an unstated dispel type) is "needs_verification".
--
-- Severity audit (November 17, 2026, for 1.7.0, where severity decides what the Essentials
-- view shows first): every requirement compared with Method.gg's current guides (Aug 18 - Oct 14)
-- and Icy Veins' Murder Row guide (Aug 11). Raised to high: Heartstop Poison, Fel Rage (soothe
-- row), Curse of Doom, Corroding Spittle (Murder Row; Important tags, "make sure", "as quickly
-- as you can"), Accumulate Charge (Purge + Important), Poison Spit ("keep interrupts on", as the
-- other high boss casts). Raised to medium: Blade Dance (Important), Frost Shock (Spectral
-- Shaman, Important). Lowered to medium: Fel Missiles (Method: "use spare interrupts").
-- Follow-up (December 2, 2026, for 1.7.2, approved by the author): Chaos Bolt (Lithiel) and
-- Loa Speaker Nanea's Lightning Bolt split out of the spare-kick rows as high rows (Method:
-- "Keep an interrupt rotation"); new AOF_GROUP_DAMAGE for Blood Sacrifice (Ritual Chieftain)
-- and Rattle (Rattling Writhe), both Important (Method: healers be ready; Icy Veins: major
-- defensives for Rattle); Dark Revelation added to KR_BOUND_SHADOW (Method: "purge or focus
-- the Minions of Zul that spawn from them"); Shell Guard and Potad-Toss notes no longer say
-- "stop it with CC" (Method: wait for the stun; beware the hit and push).
-- Follow-up (December 29, 2026, for 1.7.2, approved by the author): Kezkitt's Light Bolt (The
-- Blinding Vale) split out of the spare-kick row the same way (Method: "Keep an interrupt rotation
-- on Kezkitt's random target Light Bolt"; Icy Veins: interrupt it when possible). Method links it
-- as its own spell, apart from the Radiant Spellsower's Light Bolt in the trash ("use spare
-- interrupts"), which stays in BV_SPARE. New VA_HULKING_CLAW: the Poison Atroxus's Hulking Claw
-- leaves on the tank, medium (Icy Veins: the healer can dispel the follow-up Poison effect; Method
-- names the tank buster without the Poison).
-- Data check (December 29, 2026): Den of Nalorakk, Kings' Rest, Ruby Life Pools and Temple of
-- Sethraliss compared row by row with Method.gg's guides and trackers, Icy Veins (November 30),
-- Wowhead's Season 2 overviews and Raider.IO's boss guides. Rows that named no mob now do; Loa
-- Speaker Nanea's Lightning Bolt has its own spell ID; the tank rows left the trash that has none of
-- their casts; Wretched Discharge, Poison Nova and Deathly Roar say what lands. No severity changed.
--
-- Data check (December 29, 2026, for 1.7.2): Altar of Fangs, Murder Row, Voidscar Arena and The
-- Blinding Vale, every row against Method.gg (Aug 18 - Oct 14), Icy Veins (Nov 30), Raider.IO's
-- boss guides (Aug 20-25) and the hotfix posts reread through December 21 (still the newest).
--   Murder Row  Trash sections were one boss late: Warehouse Workers and Taskmasters lead to
--           Zaen; imps, Flayers, Invokers, Warlocks, Doomguards and Lucsei to Xathuux; only Defiled
--           Golems to Lithiel (both guides; Blizzard, Aug 18, puts a Warlock and Flayer pack
--           "before Xathuux"). Massive Felwyrms cast Corroding Spittle before Kystia. Doom Bolt is
--           the Doomguard's, not Lithiel's. Defiled Slam joins the group defensive row (Important).
--   Altar of Fangs  Toxic Atrophy wants 3 kicks: three casts back to back (all three guides).
--   The Blinding Vale  Petalwings and Saptors are also before Ruia (Icy Veins; Method: "familiar"
--           mobs there). Grievous Thrash and Thornspike join the bleeds (Method: bleed cleanse).
--   Voidscar Arena  Before Atroxus Method recommends the right-hand path in general, more so with
--           several Poison dispels (the note said only with them). Rows name their mobs.
--
-- Hotfix cross-check (October 12, 2026): every Blizzard hotfix post from 12.1.0's release
-- (August 11) through October 6, read via Wowhead's blue tracker / Blizzard's hotfix page
-- and Icy Veins' weekly summaries. Changes that touch this file:
--   Aug 18  Kings' Rest Dark Revelation prefers non-tanks; Murder Row forces 655
--   Aug 21  Altar of Fangs: High Evolutionist's Envenom 3s / Mass Envenom 3.5s casts
--   Aug 25  Kings' Rest: Risen Hexer casts Shadow Bolt (was Shadowfrost Bolt); Phantom Hex
--           Priest's spells are Shadow (was Nature). Blinding Vale: Potatoad Matriarch's
--           Toxic Spew initial damage -50%.
--   Sep 22  Blade of the Altar's Laced Edge and Shrouded Fang's Slither Strike can no longer
--           be cast while crowd controlled (bug fix; CC now stops them as intended).
-- Everything else in those posts was damage/health tuning, mob counts or bug fixes with no
-- effect on which utility a dungeon asks for. No PvE class utility changed in that window.
--
-- Patch 12.1.5 (October 13, 2026): Blizzard's 12.1.5 patch notes, the Mythic+ dungeon tuning
-- that went live with it (Wowhead, "Mythic Dungeon Tuning with Weekly Reset"), and the hotfix
-- thread through October 13 (no posts after October 6). Changes that touch this file:
--   Oct 13  Ruby Life Pools: Living Bomb (Primalist Cinderweaver, Blazebound Destroyer) is now
--           a Magic effect and can be dispelled; dispelling it prevents the explosion. New
--           RLP_LIVING_BOMB (Wowhead's 12.1.5 Ruby Life Pools notes; confirmed by the author).
-- Also October 13 (author's in-game checks and Method.gg): Kings' Rest's Shadow Bolt still
-- leaves a Magic slow (KR_SHADOW_BOLT confirmed, spell ID added); Murder Row's Seduction is
-- cast by the Seductive Sayaad, Fel Missiles by the Felonious Mage (a channel) and Heartstop
-- Poison by the Street Sneak (all were credited to the Row Hooligan).
-- The rest of the tuning pass (Altar of Fangs, Murder Row, Ruby Life Pools, Temple of
-- Sethraliss, The Blinding Vale, Voidscar Arena) is damage, health, cooldown and duration
-- numbers that no note or boss card quotes. Murder Row's Murder in a Row safe-spot fix is a
-- bug fix. Class changes in 12.1.5 touch no tracked utility (Marksmanship's Unload removal
-- and Merithra's Blessing's shorter duration aren't tracked).
--
-- Hotfix cross-check (October 24, 2026): Blizzard's hotfix post for October 13-23 (entries on
-- October 14, 15, 16, 20, 21 and 23). Nothing touches this file: Den of Nalorakk's Echoing
-- Maul sometimes showing in the wrong place and Murder Row's Fel Spray hitting outside its
-- area (October 23) are bug fixes that leave the boss cards' handling as written; Murder in a
-- Row's barrel radius visual (October 16) is a visual; Guardian Druid's Rebirth mana cost in
-- Bear Form (October 14) doesn't change who can battle-rez. The rest is Labyrinth, Delves,
-- items, quests and PvP.
-- Hotfix cross-check (November 14, 2026): Blizzard's hotfix post through November 6, 2026 (the
-- newest; entries on October 26, 27 and 30, November 5 and 6), read in full. Nothing changes this
-- file: October 26 is interface and Labyrinth fixes; October 27 is class damage and healing
-- tuning (Feral, Restoration Druid, Marksmanship, Fire, Subtlety, Affliction, Destruction), a
-- Mistweaver Mistline fix and PvP-only changes, none of it a tracked utility; October 30 is
-- housing, items and the Labyrinth; November 5 and 6 are The Venomous Abyss (the raid) and a delve.
-- Patch 12.1.7 (December 1, 2026): Blizzard's 12.1.7 content update notes (Wowhead's copy,
-- November 30) have no class, dungeon, Mythic+ or affix section (story, Talebound, Lorewalking,
-- Timewalking, the Omnium Folio, housing, professions, interface), and the hotfix thread's only
-- post after November 6 (November 24: more Ascendant Venomstones from raid bosses, +10/+14/+18
-- keys and delves) is loot. Nothing changes this file.
-- Hotfix cross-check (December 22, 2026): Blizzard's hotfix thread for December 2-21 (entries on
-- December 2, 4, 7, 8, 9, 11, 15 and 21). No Mythic+ section, no Season 2 dungeon and no change
-- to a tracked utility (the class lines are Parry and Dodge from stats, Death Knight Runeforging
-- and a Hunter stable slot). Nothing changes this file.

local _, ns = ...

local DD = { list = {}, order = {} }
ns.Dungeons = DD

-- How current the game data is: shown in the Dungeon tab, Settings > Data, /ens report and
-- /ens report. Update both with every data pass.
DD.DATA_PATCH = "12.1.7"
-- When this season began, as time() (August 18, 2026 in the Americas; Blizzard's "Midnight Season
-- 2 Begins August 18"). Keys recorded before it don't count as "Last time" in Your brief: a
-- dungeon that comes back in a later season has other levels, timers and mechanics.
DD.SEASON_START = 1787011200
DD.DATA_CHECKED = "December 21, 2026"   -- newest hotfix post the data was checked against
function DD:FreshnessText()
  return "Data for patch " .. self.DATA_PATCH .. ", checked against Blizzard's hotfixes through " .. self.DATA_CHECKED .. "."
end

-- The guides the data comes from, credited in the Sources window (Settings >
-- Data, the Dungeon tab). One link per site's guide index, not per article. Every URL was
-- opened and checked on October 16, 2026; re-check them with each season update.
DD.SOURCES = {
  { group = "Dungeons and boss cards", items = {
    { name = "Method.gg dungeon guides", url = "https://www.method.gg/guides" },
    { name = "Icy Veins dungeon guides", url = "https://www.icy-veins.com/wow/dungeons-guide" },
    { name = "Wowhead dungeon guides", url = "https://www.wowhead.com/guides/dungeons" },
    { name = "Raider.IO quick boss guides", url = "https://raider.io/news?tag=quick-boss-guides" },
  } },
  { group = "Classes and specs", items = {
    { name = "Wowhead class guides", url = "https://www.wowhead.com/guides/classes" },
  } },
  { group = "Hotfix checks", items = {
    { name = "Blizzard's hotfix notes (World of Warcraft news)", url = "https://news.blizzard.com/en-us/feed/world-of-warcraft" },
  } },
}
DD.SOURCES_FOOTER = "Ensemble isn't affiliated with these sites. Thanks to their authors."

---------------------------------------------------------------------------
-- TUNABLE HEURISTICS. These are judgment calls, not published facts -- adjust freely.
---------------------------------------------------------------------------
DD.HEURISTICS = {
  -- A dungeon with at least this many interrupt-flagged requirements is "kick-heavy".
  KICK_HEAVY_REQUIREMENTS = 5,
  -- Short-cooldown interrupts a group should bring into a kick-heavy dungeon.
  KICKS_WANTED_KICK_HEAVY = 3,
  -- ...and into any other dungeon.
  KICKS_WANTED_DEFAULT = 2,
  -- If the only provider of a critical/high requirement is "soft" (talent, pet, long CD,
  -- conditional, unconfirmed, or a spec-pending member), report it as thin.
  SOFT_SOLE_PROVIDER_IS_THIN = true,
  -- If a CRITICAL requirement has exactly one provider of any kind, report it as thin
  -- (one death / one missed cast and it's uncovered).
  CRITICAL_SOLE_PROVIDER_IS_THIN = true,

  -- Applicant fit (Applicants tab / Group Finder panel) ----------------------------
  -- Keystone level from which thin coverage is weighted as heavily as a missing one
  -- (less slack for a single kicker/dispeller dying or being out of range).
  HIGH_KEY_LEVEL = 12,
  -- Fit score = a PICK rating: how much this player closes of the group's gaps, placed between
  -- the weakest (0) and the best (100) pick of the same role for this slot. Rating bands on
  -- that score (measurement reports: `python3 tests/run_tests.py --fit`):
  -- 1.2.0 report (768 ratings): Great 15%, Good 25%, Fair 33%, Poor 27%.
  -- 1.2.1 report (1,024 ratings, Temple of Sethraliss added): Great 15%, Good 25%, Fair 31%, Poor 29%.
  -- 1.6.5 (the ladder and stakes below; same cut-offs): see the 1.6.5 report in the notes.
  FIT_GREAT = 80,
  FIT_GOOD = 45,
  FIT_FAIR = 15,
  -- The rating ladder (1.6.5, approved November 11, 2026; tuned in `tests/fit_rework.lua`).
  -- Pick ratings measure gaps in ladder points, not in the penalty points Needs, suggestions and
  -- Best key use: the penalty climbs so steeply with severity (2 / 8 / 20 / 40) that one heavy
  -- item set the whole scale and everything under it read Poor. A gap counts by its severity
  -- step; a thin need counts a share of a missing one (a larger share from HIGH_KEY_LEVEL up);
  -- an unconfirmed dungeon item counts half; raid buff synergy = its penalty points / FIT_SYNERGY_DIV.
  FIT_LADDER = { critical = 5, high = 4, medium = 2, low = 0.5 },
  FIT_THIN = 0.4,
  FIT_THIN_HIGH_KEY = 0.55,
  FIT_UNCONFIRMED = 0.5,
  FIT_SYNERGY_DIV = 8,
  -- Stakes: the full 0-100 scale is used only when the best and the weakest pick are at least
  -- this many ladder points apart per player applying (6 = more than one high-severity fix).
  -- With less at stake, ratings are pulled toward FIT_STAKES_MID instead of being stretched:
  --   s = min(1, spread / (FIT_STAKES_FULL x players)); score = s x position x 100 + (1 - s) x FIT_STAKES_MID.
  -- This replaces 1.2.0's flat rule (everyone 70 under a 5-point spread).
  FIT_STAKES_FULL = 6,
  FIT_STAKES_MID = 70,
  -- Under this many ladder points of spread per player applying, the card also says "no real
  -- difference between picks: decide on experience" (the ratings then sit within about 17 points).
  FIT_STAKES_FLAT = 1,
  -- Critical-gap rule (1.2.1). A FULL close (a critical need leaves MISSING through a solid
  -- source of theirs) never rates below anyone who doesn't fully close one. A PARTIAL close
  -- (only through a weak source: a talent, pet, long cooldown, conditional, unconfirmed or
  -- spec-pending source) still counts, but only up to this share of the way from the weakest
  -- pick to the best pick that closes nothing (0.5 = halfway).
  FIT_CRIT_PARTIAL_SHARE = 0.5,
  -- Applicant comparison: fit scores closer than this count as "similar".
  COMPARE_CLOSE = 10,

  -- Raid buff synergy: points per member who fully benefits from a buff the group has
  -- (DPS count 1, tanks/healers 0.5, partial benefit halves it). Subtracted from the gap
  -- penalty, so it nudges suggestions and applicant ratings toward groups whose buffs
  -- match their damage profile. Kept small so real utility gaps always matter more.
  BUFF_SYNERGY_POINTS = 1.5,

  -- Applicant experience: how much an applicant's best run of THIS dungeon (Blizzard's own
  -- per-dungeon score) counts next to their utility fit. Less at low keys, where a newer
  -- player is a fine pick and the point is to learn; more where a missed mechanic ends the key.
  EXPERIENCE_WEIGHT_LOW = 0.10,    -- keys up to +5
  EXPERIENCE_WEIGHT_MID = 0.20,    -- +6 to +9
  EXPERIENCE_WEIGHT_HIGH = 0.30,   -- +10 and up
  LOW_KEY_LEVEL = 9,               -- keys up to here get the "low key" host coaching

  -- Fill group (1.4.0) --------------------------------------------------------------
  -- "Match the key level": Relaxed up to +6, Standard from +7, Strict from +12.
  FILL_STANDARD_FROM = 7,
  FILL_STRICT_FROM = 12,
  -- "Suggested for the key" filters start here (off up to +6: newer players, low keys), and
  -- ask for what timing every dungeon this many levels below the key would give.
  FILL_SUGGEST_FROM = 7,
  FILL_SUGGEST_OFFSET = 2,
  -- Mythic+ end-of-run loot item level by key level, Midnight Season 2 (#18, 1.5.1). The game
  -- is asked first (C_MythicPlus.GetRewardLevelForDifficultyLevel); in 12.1.5 it answered 0 for
  -- the end of run (build 70575, October 24, 2026), so the suggested item level falls back to
  -- this table. Loot stops rising at +10 (FILL_END_OF_RUN_CAP), so the suggested minimum (two
  -- levels below the key) stops rising at +12. Sources, all three agreeing exactly: Wowhead's
  -- "Mythic+ Season Overview" (updated September 29, 2026), Icy Veins' Midnight Mythic+ Season 2
  -- guide (August 5, 2026), Warcraft Wiki's Midnight Season 2 page; Method.gg's track page backs
  -- them (Hero 1/6 305, 3/6 311; its dungeon page is 3 low at the Hero ranks). Re-check each
  -- season (Season Update runbook).
  FILL_END_OF_RUN_ILVL = { [2] = 295, [3] = 295, [4] = 298, [5] = 302, [6] = 305, [7] = 305, [8] = 308, [9] = 308, [10] = 311 },
  FILL_END_OF_RUN_CAP = 10,
  FILL_RATING_ROUND = 50,
  -- Mythic+ rating model for the suggested minimum: a timed key's dungeon score is
  -- RATING_BASE at +RATING_BASE_LEVEL, RATING_PER_LEVEL more per level, RATING_AFFIX_BONUS more at
  -- each level in RATING_AFFIX_LEVELS, plus up to 15 for speed (left out); the overall rating
  -- adds the best run of each of RATING_DUNGEONS dungeons. From the Midnight Season 2 rating
  -- calculators (mrmythical.com, misti.services; expcarry.com gives the same base), checked
  -- October 23, 2026 against three published anchors: Keystone Legend 3000 (all eight timed
  -- around +12-13: model 2920 / 3040), Season 1's Keystone Myth 3400 (flat +16: 3400) and
  -- Season 2's 3600 (+18 average: 3640). Re-check every season (Season Update runbook).
  RATING_BASE = 155,
  RATING_BASE_LEVEL = 2,
  RATING_PER_LEVEL = 15,
  RATING_AFFIX_LEVELS = { 5, 7, 10, 12 },
  RATING_AFFIX_BONUS = 15,
  RATING_DUNGEONS = 8,
  -- The planner keeps the best few applicants per role by pick rating, and runs at most this
  -- many full analyses per plan (best total first).
  FILL_POOL_PER_ROLE = 8,
  -- Past keys together (1.5.0, F2): points per player for Fill group's "Prefer players I've
  -- timed with" / "Lower priority" and the opt-in "Past keys" step in pick ratings. They shrink
  -- as strictness rises; at Strict past keys only break ties. Applied only among groups that
  -- already pass, so coverage always wins.
  PAST_KEYS_POINTS = { relaxed = 5, standard = 3, strict = 0 },
  FILL_MAX_FULL_CHECKS = 60,
  -- The Fill group button pauses this long after the planned group changes, so a click
  -- never lands on a group you didn't see.
  FILL_INVITE_PAUSE = 1.5,
}

-- Spell IDs for dungeon abilities named in requirement `source` text: used for icons and
-- tooltips. Taken from Method.gg's Season 2 guides (Wowhead links). Names are global; when
-- two dungeons use the same name for different spells, the dungeon's own `spellIds` table
-- overrides it (e.g. Lightning Bolt in Den of Nalorakk vs Temple of Sethraliss). Two casters in one
-- dungeon with different spells of the same name: `spellIds` can also name the caster the way
-- `source` does ("Light Bolt (Radiant Spellsower)"). `spellTypes` = { [name] = a Links.TYPES key }
-- says what the ability is in that dungeon, where no requirement of its own does. An ability missing here
-- still shows color-coded, with a "?" icon and a name-only tooltip.
DD.SPELL_IDS = {
  -- Kings' Rest
  ["Hex Volley"] = 269972, ["Unholy Mending"] = 270901, ["Bind Soul"] = 270920,
  ["Soul Bolt"] = 1294972, ["Wretched Discharge"] = 267763, ["Poison Nova"] = 267273, ["Deathly Roar"] = 269369,
  ["Spectral Bolt"] = 1295125, ["Hex"] = 270492, ["Bound by Shadow"] = 269935, ["Captain's Bulwark"] = 1296671,
  ["Ancestral Fury"] = 269976, ["Bestial Berserk"] = 1297763, ["Frost Shock"] = 270499,
  ["Serpent Strike"] = 1306763, ["Embalming Fluid"] = 271563, ["Mortal Bleed"] = 1297918,
  ["Sudden Rupture"] = 1297781, ["Bloodthirsty Axe"] = 1301851, ["Severing Axe"] = 266231,
  ["Soul Crush"] = 1302028, ["Blade Combo"] = 268586, ["Savage Maul"] = 1303490,
  ["Shadow Bolt"] = 1258431,   -- Wowhead; 1294815 was the old Shadowfrost Bolt (renamed Aug 25)
  -- Temple of Sethraliss
  ["Imbued Conduction"] = 1296052, ["Lightning Bolt"] = 1291262, ["Flame Shock"] = 268013,
  ["Essence Disruption"] = 1303535, ["Arrow Barrage"] = 1308116, ["Poison Spit"] = 267027,
  ["Venom Bolt"] = 1310683, ["Cytotoxin"] = 1308148, ["Poisoned Cheap Shot"] = 1308100,
  ["Addle Mind"] = 1314082, ["Accumulate Charge"] = 1293464, ["Serrated Charge"] = 1291399,
  ["Sunder Slam"] = 1291468, ["Lightning Bite"] = 1290797, ["Venomous Slash"] = 1308546,
  ["Tainted Strike"] = 1303446,
  -- Ruby Life Pools
  ["Ice Shield"] = 372743, ["Frigid Shard"] = 372808, ["Cinderbolt"] = 384194, ["Blaze Volley"] = 373017,
  ["Frostbolt"] = 371984, ["Fiery Blast"] = 1305955, ["Thunder Blast"] = 392576, ["Storm Bolt"] = 385310,
  ["Flaming Barrage"] = 385536, ["Stormslam"] = 381512, ["Cold Claws"] = 1305234,
  ["Stormcloud Barrier"] = 391031, ["Blaze of Glory"] = 373972, ["Rolling Thunder"] = 392641,
  ["Ice Bulwark"] = 372988, ["Tempest Stormshield"] = 1310355, ["Living Bomb"] = 373693,
  -- Altar of Fangs
  ["Paralyzing Shots"] = 1294569, ["Envenom"] = 1307571, ["Corrosive Fangs"] = 1294845,
  ["Toxic Atrophy"] = 1310358, ["Regurgitate"] = 1296058, ["Ravenous Claws"] = 1306338,
  ["Blood Sacrifice"] = 1306641, ["Rattle"] = 1294849,
  ["Death Rattle"] = 1299053,   -- the Coil's; listed so "Rattle" in it isn't linked as the trash cast
  -- Murder Row
  ["Fel Missiles"] = 1216570, ["Seduction"] = 1201554, ["Heartstop Poison"] = 1216590,
  ["Corroding Spittle"] = 1217633, ["Mirror Images"] = 1264095, ["Felfire Burst"] = 1223204,
  ["Doom Bolt"] = 1258420, ["Chaos Bolt"] = 474375, ["Defiled Slam"] = 1294824,
  -- Den of Nalorakk
  ["Starvation Effigy"] = 1238760, ["Toxic Spores"] = 1234846, ["Winter's Shroud"] = 1235829,
  ["Earth Bolt"] = 1241214, ["Glacial Torment"] = 1235548,
  -- The Blinding Vale
  ["Toxic Spew"] = 1250937, ["Warden's Wrath"] = 1239821, ["Lightspore Shot"] = 1247669,
  ["Light Bolt"] = 1238063, ["Seed Shot"] = 1238232, ["Spore Spines"] = 1238084,
  -- Voidscar Arena
  ["Shadowbolt Volley"] = 1299938, ["Corrosive Essence"] = 1289265, ["Lava Bolt"] = 1228176,
  ["Melt Armor"] = 1250043,
  ["Demoralizing Shout"] = 1298899, ["Violent Sand"] = 1249621, ["Mad Shriek"] = 1233398,
  ["Mending Void"] = 1310324, ["Bolster"] = 1310319, ["Feral Rage"] = 1249661, ["Bloodsurge"] = 1254826,
  ["Savage Leap"] = 1267894, ["Rip And Slice"] = 1311778, ["Shred Defense"] = 1233535, ["Head Bash"] = 1245186,
  ["Brutalize"] = 1300243, ["Gravitic Orbs"] = 1223298, ["Shell Guard"] = 1250021,
  ["Hulking Claw"] = 1222642,
  -- (second pass) Altar of Fangs
  ["Piercing Hiss"] = 1294557, ["Mass Envenom"] = 1307567, ["Evolve"] = 1306385, ["Dismember"] = 1306911,
  ["Noxious Spray"] = 1294934,
  -- Murder Row
  ["Fel Crazed"] = 1229433, ["Health Funnel"] = 1214980, ["Back to Work!"] = 1216970, ["Fel Rage"] = 1214922,
  ["Cutpurse"] = 1216300, ["Glaive Toss"] = 1295035, ["Sharp Nail"] = 1311136, ["Flay"] = 1295427,
  ["Shield Bash"] = 1216529, ["Curse of Doom"] = 1217973, ["Blade Dance"] = 1302007,
  -- Den of Nalorakk
  ["Healing Breeze"] = 1297696, ["Frigid Roar"] = 1309919, ["Arc Lightning"] = 1297778, ["Scavenge"] = 1239352,
  ["Cryo Surge"] = 1239860, ["Glacial Tomb"] = 1241464, ["Rimeshatter"] = 1263590, ["Mother's Wrath"] = 1238053, ["Bestial Wrath"] = 1246865,
  ["Razor Dive"] = 1238439, ["Shred Armor"] = 1311695, ["Frostbite"] = 1265402,
  -- The Blinding Vale
  ["Light Bolt Volley"] = 1301834, ["Disorienting Screech"] = 1238294, ["Call The Grove"] = 1267029,
  ["Hunting Leap"] = 270500, ["Thornblade"] = 1238076, ["Grievous Gash"] = 1242135, ["Grievous Thrash"] = 1241058, ["Thornspike"] = 1247685,
  ["Earthrupture Strike"] = 1237855, ["Spouting Floret"] = 1271385, ["Potad-Toss"] = 1250829, ["Bloodthorn Roots"] = 1236658,
  -- Ruby Life Pools
  ["Steel Barrage"] = 372047, ["Crushing Smash"] = 372730, ["Searing Blows"] = 372858, ["Fire Maw"] = 392394,
  ["Thunder Jaw"] = 392395, ["Inferno"] = 373692, ["Molten Blood"] = 392569, ["Frost Overload"] = 373680,
  -- Kings' Rest
  ["Lucre's Call"] = 265923, ["Serpentine Gust"] = 265781, ["Gilded Destruction"] = 1303267,
  -- Temple of Sethraliss
  ["A Knot of Snakes"] = 1290031, ["Lightning Spire"] = 274006, ["Caustic Stomp"] = 1303486,
}

DD.SEVERITY_RANK = { critical = 1, high = 2, medium = 3, low = 4 }
DD.CATEGORIES = {
  { key = "interrupts", label = "Interrupts" },
  { key = "dispels",    label = "Dispels" },
  { key = "stops",      label = "Stops / CC" },
  { key = "tank",       label = "Tank mitigation" },
  { key = "other",      label = "Other" },
  { key = "affixes",    label = "Weekly affixes" },
}

local V, NV = "verified", "needs_verification"
-- Mechanic notes ("what it does; what to do") come from Method.gg's Season 2 dungeon guides,
-- with Icy Veins as a fallback (October 2026). Fel Crazed has no published effect description,
-- so its note only says what to do. Poison Nova, Deathly Roar, Wretched Discharge and Blaze
-- Volley: what they do is from Wowhead's and Raider.IO's Season 2 guides (December 29, 2026).

local function add(key, def)
  def.key = key
  for _, req in ipairs(def.requirements) do req.dungeon = key end
  DD.list[key] = def
  table.insert(DD.order, key)
end

---------------------------------------------------------------------------
-- Altar of Fangs (new in 12.1)
---------------------------------------------------------------------------
add("AltarOfFangs", {
  spellTypes = { ["Death Rattle"] = "boss" },
  name = "Altar of Fangs",
  bosses = { "Rav'i", "The Writhing Coil", "Zul'jan" },
  requirements = {
    { id = "AOF_PARALYZE", need = "dispel_magic", alt = { "freedom" }, severity = "high", minProviders = 1,
      source = "Paralyzing Shots (Twinfang Harrower, before boss 1)",
      note = "Debuffs two players; Magic dispel OR a freedom effect removes it.", confidence = V },
    { id = "AOF_REGURGITATE", need = "dispel_disease", alt = { "freedom" }, severity = "medium", minProviders = 1,
      source = "Regurgitate (Rav'i, anyone the waves hit)",
      note = "Waves at a random player; dodge them, and Disease dispel anyone hit.", confidence = V },
    { id = "AOF_ENVENOM_INT", need = "interrupt", severity = "high", minProviders = 2,
      source = "Envenom (High Evolutionist; trash before The Writhing Coil and Zul'jan)",
      note = "Interrupt as many casts as possible; spare kicks go here.", confidence = V },
    { id = "AOF_ENVENOM_POISON", note = "Random-target poison DoT; kick what you can and Poison dispel the rest.", need = "dispel_poison", severity = "high", minProviders = 1,
      source = "Envenom DoTs (High Evolutionist)", confidence = V },
    { id = "AOF_CORROSIVE_FANGS", need = "external_defensive", category = "tank", severity = "medium", minProviders = 1,
      source = "Corrosive Fangs (Rattling Writhe), Dismember (Ritual Chieftain), Noxious Spray (Ascendant Serpent)",
      note = "Tank defensives; an external is the backup.", confidence = V },
    { id = "AOF_TOXIC_ATROPHY", need = "interrupt", severity = "high", minProviders = 3,
      source = "Toxic Atrophy (The Writhing Coil)",
      note = "Three casts back to back; interrupt all three. The Writhes cast it too: interrupt or CC them.",
      confidence = V },
    { id = "AOF_FREEDOM", need = "freedom", severity = "medium", minProviders = 1,
      source = "Regurgitate (Rav'i), Toxic Atrophy (The Writhing Coil)", note = "Freedom effects remove the CC.",
      confidence = V },
    { id = "AOF_ENRAGE", need = "soothe", alt = { "stop" }, severity = "medium", minProviders = 1,
      source = "Ravenous Claws (Ravenous Descendant stacks)", note = "Stacking Ravenous enrage; Soothe or CC resets the stacks.", confidence = V },
    { id = "AOF_PIERCING_HISS", need = "interrupt", severity = "high", minProviders = 2,
      source = "Piercing Hiss (Primal Serpent)", note = "Interrupt every cast.", confidence = V },
    { id = "AOF_MASS_ENVENOM", need = "interrupt", severity = "high", minProviders = 2,
      source = "Mass Envenom (Ula'tek's Chosen; High Evolutionist after Evolve)", note = "Interrupt every cast.", confidence = V },
    { id = "AOF_EVOLVE", need = "stop", severity = "high", minProviders = 1,
      source = "Evolve (High Evolutionist channel)", note = "CC to stop the channel; it turns Envenom into Mass Envenom.", confidence = V },
    { id = "AOF_GROUP_DAMAGE", need = "group_defensive", severity = "medium", minProviders = 1,
      source = "Blood Sacrifice (Ritual Chieftain), Rattle (Rattling Writhe channel)",
      note = "Heavy AoE damage (Blood Sacrifice adds a healing absorb); healing cooldowns or group defensives.",
      confidence = V },
    { id = "AOF_HATCHLINGS", need = "aoe_stop", alt = { "root" }, severity = "low", minProviders = 1,
      source = "Hatchling packs", note = "CC and slows to lock them down.", confidence = V },
  },
})

---------------------------------------------------------------------------
-- Murder Row
---------------------------------------------------------------------------
add("MurderRow", {
  -- Zaen's Envenom is a tank hit, not the Altar of Fangs cast of the same name.
  spellIds = { ["Envenom"] = 1222795 }, spellTypes = { ["Envenom"] = "tank" },
  name = "Murder Row",
  bosses = { "Kystia Manaheart", "Zaen Bladesorrow", "Xathuux the Annihilator", "Lithiel Cinderfury" },
  requirements = {
    { id = "MR_SEDUCTION", need = "interrupt", alt = { "stop" }, severity = "high", minProviders = 2,
      source = "Seduction (Seductive Sayaad channel on a random player)", note = "Interrupt or CC.", confidence = V },
    { id = "MR_FEL_MISSILES", need = "interrupt", alt = { "stop" }, severity = "medium", minProviders = 2,
      source = "Fel Missiles (Felonious Mage channel)", note = "Interrupt or CC the channel.", confidence = V },
    { id = "MR_HEARTSTOP", need = "dispel_poison", alt = { "external_defensive" }, severity = "high", minProviders = 1,
      source = "Heartstop Poison (Street Sneak, on the tank)", note = "Poison dispel or defensives.", confidence = V },
    { id = "MR_CORRODING", need = "dispel_magic", severity = "high", minProviders = 1,
      source = "Corroding Spittle (Massive Felwyrm, Nibbles; random player)", note = "Magic dispel, or the target uses a personal defensive.",
      confidence = V },
    { id = "MR_MIRROR_IMAGES", need = "interrupt", alt = { "aoe_stop" }, severity = "high", minProviders = 2,
      source = "Mirror Images (boss; five spawn periodically)", note = "Interrupts or CC while they are burned down.",
      confidence = V },
    { id = "MR_SPARE", need = "interrupt", severity = "medium", minProviders = 3,
      source = "Felfire Burst (Unleashed Imp, Lithiel's Wild Imps), Doom Bolt (Doomguard)", note = "Spare interrupts.", confidence = V },
    { id = "MR_CHAOS_BOLT", note = "Lithiel's bolt; keep an interrupt rotation on it.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Chaos Bolt (Lithiel Cinderfury)", confidence = V },
    { id = "MR_FEL_CRAZED", note = "Buff on the Felonious Mage; purge it off if you have a purge.", need = "purge", severity = "medium", minProviders = 1,
      source = "Fel Crazed (Felonious Mage)", confidence = V },
    { id = "MR_HEALTH_FUNNEL", need = "interrupt", alt = { "stop" }, severity = "medium", minProviders = 1,
      source = "Health Funnel (Fel Invoker)", note = "Interrupt or CC.", confidence = V },
    { id = "MR_SOOTHE", need = "soothe", severity = "high", minProviders = 1,
      source = "Back to Work! (Keen Taskmaster), Fel Rage (Wrathguard Flayer)",
      note = "Fel Rage can also be interrupted.", confidence = V },
    { id = "MR_BLEEDS", need = "dispel_bleed", alt = { "external_defensive" }, severity = "medium", minProviders = 1,
      source = "Cutpurse (Row Hooligan), Glaive Toss (Bribed Guard / Captain), Sharp Nail (Warehouse Worker), Flay (Wrathguard Flayer)", note = "Bleed cleanse or defensives.", confidence = V },
    { id = "MR_TANK", note = "Shield Bash stacks on the tank and Glaive Toss cleaves; defensive as stacks climb.", need = "external_defensive", category = "tank", severity = "medium", minProviders = 1,
      source = "Shield Bash stacks, Glaive Toss (Bribed Guard / Captain)", confidence = V },
    { id = "MR_CURSE_OF_DOOM", need = "dispel_curse", severity = "high", minProviders = 1,
      source = "Curse of Doom (Corrupted Warlock)", note = "Curse dispel it, or stack as a group to share the hit.", confidence = V },
    { id = "MR_BLADE_DANCE", need = "group_defensive", severity = "medium", minProviders = 1,
      source = "Blade Dance (Felmaster Lucsei), Defiled Slam (Defiled Golem)", note = "Group defensives or healing cooldowns.", confidence = V },
  },
})

---------------------------------------------------------------------------
-- Den of Nalorakk
---------------------------------------------------------------------------
add("DenOfNalorakk", {
  -- Not Temple of Sethraliss' Lightning Bolt: the Stormbound Mystic's, and Nanea's own.
  spellIds = { ["Lightning Bolt"] = 1246687, ["Lightning Bolt (Loa Speaker Nanea)"] = 1290205 },
  name = "Den of Nalorakk",
  bosses = { "The Hoardmonger", "Sentinel of Winter", "Nalorakk" },
  requirements = {
    { id = "DN_EFFIGY_CURSE", note = "The Effigy weakens the party with debuffs; kill it fast and Curse dispel.", need = "dispel_curse", severity = "high", minProviders = 1,
      source = "Starvation Effigy debuffs (Spirit of Hunger)", confidence = V },
    { id = "DN_TOXIC_SPORES", note = "Each mushroom soak stacks a poison; Poison dispel soakers and spread the soaks.", need = "dispel_poison", severity = "high", minProviders = 1,
      source = "Toxic Spores (boss soak)", confidence = V },
    { id = "DN_WINTERS_SHROUD", need = "interrupt", severity = "high", minProviders = 2,
      source = "Winter's Shroud (Fractured Shivercore)", note = "Keep interrupts on it.", confidence = V },
    { id = "DN_EARTH_BOLT", need = "interrupt", severity = "medium", minProviders = 2,
      source = "Earth Bolt (Earthwhisper Tender)", note = "Spare interrupts.", confidence = V },
    { id = "DN_GLACIAL_TORMENT", need = "dispel_magic", severity = "medium", minProviders = 1,
      source = "Glacial Torment DoT", note = "Magic (confirmed on Wowhead); dispel quickly.", confidence = V },
    { id = "DN_HEALING_BREEZE", need = "interrupt", severity = "high", minProviders = 2,
      source = "Healing Breeze (Earthwhisper Tender)", note = "Interrupt every cast; purge if one lands.", confidence = V },
    { id = "DN_BREEZE_PURGE", note = "Heals the caster and nearby mobs; kick every cast, purge any buff that lands.", need = "purge", severity = "low", minProviders = 1,
      source = "Healing Breeze (if a cast lands)", confidence = V },
    { id = "DN_FRIGID_ROAR", need = "interrupt", severity = "high", minProviders = 2,
      source = "Frigid Roar (Frigid Mauler)", note = "Interrupt every cast.", confidence = V },
    { id = "DN_ARC_LIGHTNING", need = "interrupt", severity = "high", minProviders = 2,
      source = "Arc Lightning (Stormbound Mystic)", note = "Interrupt every cast.", confidence = V },
    { id = "DN_SPARE", need = "interrupt", severity = "medium", minProviders = 2,
      source = "Scavenge (Keen-Eyed Striker), Lightning Bolt (Stormbound Mystic)",
      note = "Spare interrupts.", confidence = V },
    { id = "DN_NANEA_BOLT", note = "Random-target bolt; keep an interrupt rotation on it.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Lightning Bolt (Loa Speaker Nanea)", confidence = V },
    { id = "DN_CRYO_SURGE", note = "Debuff damages allies standing close; Magic dispel it or spread out.", need = "dispel_magic", severity = "medium", minProviders = 1,
      source = "Cryo Surge (Glacial Revenant)", confidence = V },
    { id = "DN_FREEDOM", need = "freedom", severity = "medium", minProviders = 1,
      source = "Glacial Tomb (Avatar of Determination), Frigid Roar (Frigid Mauler), Rimeshatter (Sentinel of Winter)",
      note = "Freedom effects remove these; Glacial Tomb can also be broken.", confidence = V },
    { id = "DN_SOOTHE", need = "soothe", alt = { "external_defensive" }, severity = "medium", minProviders = 1,
      source = "Mother's Wrath (Territorial Matriarch), Bestial Wrath (Bonded Beasttamer)",
      note = "Soothe; Mother's Wrath can be tanked with defensives.", confidence = V },
    { id = "DN_BLEED", note = "Stacking bleed on a random player; Bleed cleanse or defensive at high stacks.", need = "dispel_bleed", alt = { "external_defensive" }, severity = "low", minProviders = 1,
      source = "Razor Dive (Keen-Eyed Striker)", confidence = V },
    { id = "DN_TANK", note = "Shred Armor stacks and Frostbite adds frost damage to melee; tank needs defensives.", need = "external_defensive", category = "tank", severity = "medium", minProviders = 1,
      source = "Shred Armor stacks (Loyal Saberfang), Frostbite (Frostfang)", confidence = V },
  },
})

---------------------------------------------------------------------------
-- The Blinding Vale
---------------------------------------------------------------------------
add("TheBlindingVale", {
  spellIds = {
    ["Hunting Leap"] = 1303039,                   -- not Kings' Rest's Hunting Leap
    ["Light Bolt"] = 1235616, ["Light Bolt (Radiant Spellsower)"] = 1238063,   -- Kezkitt's; the trash's own
    ["Thornblade"] = 1235640, ["Thornblade (Underbrush Stalker)"] = 1238076,          -- Lekshi's; the trash's own
  },
  name = "The Blinding Vale",
  bosses = { "Lightblossom Trinity", "Ikuzz the Light Hunter", "Lightwarden Ruia", "Ziekket" },
  requirements = {
    { id = "BV_TOXIC_SPEW", note = "Poison DoT on the whole group; Poison dispel as many as you can.", need = "dispel_poison", severity = "high", minProviders = 1,
      source = "Toxic Spew (Potatoad Matriarch, mini-boss before Ziekket; group DoT)", confidence = V },
    { id = "BV_WARDENS_WRATH", note = "Hits the tank hard; keep interrupts on it to cut tank damage.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Warden's Wrath (Lightwarden Ruia, in Moonkin form)", confidence = V },
    { id = "BV_LIGHTSPORE", need = "interrupt", alt = { "stop" }, severity = "high", minProviders = 2,
      source = "Lightspore Shot (Lightspawn Lasher, Ziekket's adds)", note = "Interrupts and CC.", confidence = V },
    { id = "BV_SPARE", need = "interrupt", severity = "medium", minProviders = 2,
      source = "Light Bolt (Radiant Spellsower), Seed Shot (Leafy Grovecrawler)", note = "Spare interrupts.", confidence = V },
    { id = "BV_LIGHT_BOLT", note = "Random-target bolt; keep an interrupt rotation on it.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Light Bolt (Kezkitt)", confidence = V },
    { id = "BV_SPORE_SPINES", need = "dispel_magic", alt = { "freedom", "external_defensive" }, category = "tank",
      severity = "medium", minProviders = 1,
      source = "Spore Spines (Lasher, tank DoT)", note = "Defensives, freedom, or Magic dispel.", confidence = V },
    { id = "BV_LIGHT_BOLT_VOLLEY", need = "interrupt", severity = "high", minProviders = 2,
      source = "Light Bolt Volley (Radiant Spellsower)", note = "Interrupt every cast.", confidence = V },
    { id = "BV_SCREECH", need = "interrupt", severity = "high", minProviders = 2,
      source = "Disorienting Screech (Lightfeather Petalwing)", note = "Interrupt every cast.", confidence = V },
    { id = "BV_CALL_THE_GROVE", need = "stop", severity = "medium", minProviders = 1,
      source = "Call The Grove (Radiant Spellsower)", note = "CC to stop it waking Dormant Lashers.", confidence = V },
    { id = "BV_HUNTING_LEAP", note = "Channeled frontal on a random player; dodge it or CC to stop it.", need = "stop", severity = "low", minProviders = 1,
      source = "Hunting Leap (Thorny Saptor)", confidence = V },
    { id = "BV_POTAD_TOSS", need = "stop", severity = "low", minProviders = 1,
      source = "Potad-Toss (Newborn Potadpole)", note = "Random-target hit with a push; brace for it, and break eggs before they hatch.", confidence = V },
    { id = "BV_FREEDOM", need = "freedom", severity = "medium", minProviders = 1,
      source = "Bloodthorn Roots (Ikuzz the Light Hunter)", note = "Freedom effects remove the roots.", confidence = V },
    { id = "BV_BLEEDS", note = "Thornblade and Grievous Thrash bleed players, Grievous Gash and Thornspike the tank; Bleed cleanse them.", need = "dispel_bleed", alt = { "external_defensive" }, severity = "medium", minProviders = 1,
      source = "Thornblade (Underbrush Stalker), Grievous Gash (Luminous Thornmaw), Grievous Thrash (Lightwarden Ruia), Thornspike (Ziekket)", confidence = V },
    { id = "BV_TANK", note = "Tank-buster that leaves a puddle; tank defensive and drop it away from the group.", need = "external_defensive", category = "tank", severity = "medium", minProviders = 1,
      source = "Earthrupture Strike (Virid Grovekeeper)", confidence = V },
    { id = "BV_SPOUTING_FLORET", need = "group_defensive", severity = "low", minProviders = 1,
      source = "Spouting Floret (Sporeblight Belcher)", note = "Healing cooldowns.", confidence = V },
  },
})

---------------------------------------------------------------------------
-- Voidscar Arena
---------------------------------------------------------------------------
add("VoidscarArena", {
  name = "Voidscar Arena",
  bosses = { "Taz'Rah", "Atroxus", "Charonus" },
  requirements = {
    { id = "VA_VOLLEY", need = "interrupt", severity = "critical", minProviders = 3,
      source = "Shadowbolt Volley (Voidtouched Magi, right-hand path at the start)",
      note = "Interrupt every cast. The left-hand path needs fewer interrupts.", confidence = V },
    { id = "VA_CORROSIVE", need = "dispel_poison", severity = "high", minProviders = 2,
      source = "Corrosive Essence (Agitated Voidscythe, debuffs 3 players)",
      note = "Poison dispels or defensives. On the right-hand path before Atroxus, the better one with several Poison dispels.",
      confidence = V },
    { id = "VA_HULKING_CLAW", note = "Tank-buster that leaves a Poison; dispel it off the tank.", need = "dispel_poison", severity = "medium", minProviders = 1,
      source = "Hulking Claw (Atroxus, Poison on the tank)", confidence = V },
    { id = "VA_LAVA_BOLT", need = "interrupt", severity = "medium", minProviders = 2,
      source = "Lava Bolt (Enthralled Shaman)", note = "Spare interrupts.", confidence = V },
    { id = "VA_MELT_ARMOR", need = "dispel_magic", alt = { "external_defensive" }, category = "tank",
      severity = "medium", minProviders = 1,
      source = "Melt Armor (Sycophantic Tarasek, stacking tank debuff)", note = "Magic dispel or defensives.", confidence = V },
    { id = "VA_DEMORALIZING_SHOUT", need = "interrupt", severity = "high", minProviders = 2,
      source = "Demoralizing Shout (Dominated Brawler)", note = "Interrupt every cast.", confidence = V },
    { id = "VA_VIOLENT_SAND", need = "interrupt", severity = "high", minProviders = 2,
      source = "Violent Sand (Angry Krolusk)", note = "Interrupt every cast.", confidence = V },
    { id = "VA_MAD_SHRIEK", need = "interrupt", severity = "high", minProviders = 2,
      source = "Mad Shriek (Killvore Screamer)", note = "Interrupt every cast. (Method's guide calls it Mass Shriek.)", confidence = V },
    { id = "VA_FREEDOM", need = "freedom", severity = "low", minProviders = 1,
      source = "Violent Sand (Angry Krolusk), Gravitic Orbs (Charonus)", note = "Freedom effects remove these.", confidence = V },
    { id = "VA_SHELL_GUARD", need = "stop", severity = "low", minProviders = 1,
      source = "Shell Guard (Protective Turtle)", note = "Don't attack into the shell; wait for the stun, then attack.", confidence = V },
    { id = "VA_MENDING_VOID", need = "interrupt", alt = { "stop" }, severity = "high", minProviders = 1,
      source = "Mending Void (Voidminder)", note = "Interrupt or CC.", confidence = V },
    { id = "VA_SOOTHE", note = "These enrages raise the mobs' damage on the tank; Soothe them off.", need = "soothe", severity = "medium", minProviders = 1,
      source = "Bolster (Longtooth Tuskarr), Feral Rage (Raging Raptor), Bloodsurge (Dominated Brawler)", confidence = V },
    { id = "VA_BLEEDS", note = "Savage Leap bleeds a random player, Rip And Slice the tank; Bleed cleanse them.", need = "dispel_bleed", alt = { "external_defensive" }, severity = "medium", minProviders = 1,
      source = "Savage Leap (Feral Saberon), Rip And Slice (Agitated Voidscythe)", confidence = V },
    { id = "VA_TANK", note = "Tank busters (one knocks back, one amplifies damage); tank needs defensives.", need = "external_defensive", category = "tank", severity = "medium", minProviders = 1,
      source = "Shred Defense (Savage Shredclaw), Head Bash (Brutok), Brutalize (Devouring Brutalizer), Bloodsurge (Dominated Brawler)", confidence = V },
  },
})

---------------------------------------------------------------------------
-- Ruby Life Pools (returning; reworked for S2)
---------------------------------------------------------------------------
add("RubyLifePools", {
  name = "Ruby Life Pools",
  bosses = { "Melidrussa Chillworn", "Kokia Blazehoof", "Kyrakka and Erkhart Stormvein" },
  requirements = {
    { id = "RLP_ICE_SHIELD", need = "interrupt", alt = { "stop" }, severity = "high", minProviders = 2,
      source = "Ice Shield (Flashfrost Chillweaver shields a mob)", note = "Interrupt or CC the cast.", confidence = V },
    { id = "RLP_FRIGID_SHARD", need = "interrupt", severity = "high", minProviders = 2,
      source = "Frigid Shard (Melidrussa)", note = "Now interruptible; cuts tank damage.", confidence = V },
    { id = "RLP_CINDERBOLT", note = "Random-target bolt; interrupt the cast.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Cinderbolt (Primalist Cinderweaver)", confidence = V },
    -- 12.1.5: Living Bomb is now a Magic effect and can be dispelled; dispelling it prevents
    -- the explosion (Wowhead's 12.1.5 Ruby Life Pools tuning notes; confirmed by the author).
    { id = "RLP_LIVING_BOMB", note = "Random-player DoT that explodes when it expires; Magic dispel it to stop the explosion (since 12.1.5).",
      need = "dispel_magic", severity = "medium", minProviders = 1,
      source = "Living Bomb (Primalist Cinderweaver, Blazebound Destroyer; trash before Kokia)", confidence = V },
    { id = "RLP_BLAZE_VOLLEY", note = "Group-wide hit from the Firestorm add; keep interrupts on it and kill the add.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Blaze Volley (Kokia's Blazebound Firestorm add)", confidence = V },
    { id = "RLP_SPARE", need = "interrupt", severity = "medium", minProviders = 3,
      source = "Frostbolt (Flashfrost Chillweaver), Fiery Blast (Blazebound Destroyer), Thunder Blast (Tempest Channeler), Storm Bolt (Ruinous Stormbringer)",
      note = "Spare interrupts; Storm Bolt hits random players, the others the tank.", confidence = V },
    { id = "RLP_FLAMING_BARRAGE", need = "stop", severity = "high", minProviders = 1,
      source = "Flaming Barrage (Ashseer Flamelasher channel into the tank)", note = "CC to stop it.", confidence = V },
    { id = "RLP_STORMSLAM", need = "dispel_magic", severity = "high", minProviders = 1,
      source = "Stormslam (Erkhart, Magic debuff on the tank)", note = "Dispel before the next cast.", confidence = V },
    { id = "RLP_COLD_CLAWS", need = "dispel_magic", alt = { "freedom" }, severity = "medium", minProviders = 1,
      source = "Cold Claws (Infused Whelps, stacking on the tank)", note = "Clear before 20 stacks.", confidence = V },
    { id = "RLP_STORMCLOUD", need = "purge", severity = "medium", minProviders = 1,
      source = "Stormcloud Barrier (Primal Thundercloud)", note = "Purge to detonate the cloud.", confidence = V },
    { id = "RLP_BLAZE_OF_GLORY", need = "purge", severity = "low", minProviders = 1,
      source = "Blaze of Glory (Ashseer Flamelasher on death)", note = "Purge or avoid the swirlies.", confidence = V },
    { id = "RLP_ROLLING_THUNDER", need = "dispel_magic", severity = "low", minProviders = 1,
      source = "Rolling Thunder (Thunderhead lieutenant, often skipped)",
      note = "Stagger dispels: each removal pulses group damage.", confidence = V },
    { id = "RLP_TANK", need = "external_defensive", category = "tank", severity = "medium", minProviders = 1,
      source = "Steel Barrage (Defier Draghar), Crushing Smash, Searing Blows (Kokia), Fire Maw, Thunder Jaw",
      note = "Tank defensive every Searing Blows; an external is the backup.", confidence = V },
    { id = "RLP_GROUP_DAMAGE", need = "group_defensive", severity = "medium", minProviders = 1,
      source = "Inferno (Blazebound Destroyer), Molten Blood (Flamegullet), Frost Overload (Melidrussa)",
      note = "Group defensives or healing cooldowns.", confidence = V },
  },
})

---------------------------------------------------------------------------
-- Kings' Rest (returning; reworked for S2)
---------------------------------------------------------------------------
add("KingsRest", {
  name = "Kings' Rest",
  bosses = { "The Golden Serpent", "Mchimba the Embalmer", "The Council of Tribes", "Dazar, the First King" },
  requirements = {
    { id = "KR_HEX_VOLLEY", need = "interrupt", severity = "critical", minProviders = 2,
      source = "Hex Volley (Risen Hexer)", note = "Interrupt every cast.", confidence = V },
    { id = "KR_UNHOLY_MENDING", need = "interrupt", severity = "critical", minProviders = 2,
      source = "Unholy Mending (Seneschal M'bara)", note = "Interrupt every cast; purge if one lands.", confidence = V },
    { id = "KR_BIND_SOUL", need = "interrupt", severity = "critical", minProviders = 2,
      source = "Bind Soul (Queen Wasi)", note = "Interrupt every cast.", confidence = V },
    { id = "KR_WRETCHED", note = "Interrupt every cast: one that lands puts a Disease DoT on the whole group, which can wipe you on Mchimba.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Wretched Discharge (Half-Finished Mummy, trash and Mchimba)", confidence = V },
    { id = "KR_POISON_NOVA", note = "Zanazal's cast: interrupt every one, since one that lands puts a Poison DoT on the whole group.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Poison Nova (Council of Tribes)", confidence = V },
    { id = "KR_DEATHLY_ROAR", note = "Reban's group-wide fear on the Dazar fight; keep it interrupted.", need = "interrupt", severity = "high", minProviders = 1,
      source = "Deathly Roar (Reban, Dazar encounter)", confidence = V },
    { id = "KR_SPARE", need = "interrupt", severity = "medium", minProviders = 3,
      source = "Shadow Bolt (Risen Hexer), Soul Bolt (Queen Wasi), Spectral Bolt (Phantom Hex Priest)", note = "Spare interrupts.", confidence = V },
    { id = "KR_HEX", need = "dispel_curse", alt = { "interrupt" }, severity = "high", minProviders = 1,
      source = "Hex (Phantom Hex Priest)", note = "Interrupt or Curse dispel every cast.", confidence = V },
    { id = "KR_BOUND_SHADOW", need = "purge", alt = { "stop" }, severity = "medium", minProviders = 1,
      source = "Bound by Shadow (Minion of Zul shield; Shadow of Zul's Dark Revelation spawns more)",
      note = "Purging the shield kills the minion. Dark Revelation targets: move away from the group.", confidence = V },
    { id = "KR_MENDING_PURGE", note = "Kick every cast; if one lands, purge the buff off the mob.", need = "purge", severity = "medium", minProviders = 1,
      source = "Unholy Mending (if a cast lands)", confidence = V },
    { id = "KR_CAPTAINS_BULWARK", need = "purge", alt = { "stop" }, severity = "medium", minProviders = 1,
      source = "Captain's Bulwark (Guard Captain Atu)", note = "Purge it, or CC to delay the cast.", confidence = V },
    { id = "KR_SOOTHE", note = "Enrages the Champion, and Patlaa and her raptor; Soothe them off.", need = "soothe", severity = "medium", minProviders = 1,
      source = "Ancestral Fury (Shadow-Borne Champion), Bestial Berserk (Queen Patlaa)", confidence = V },
    -- Aug 25 hotfix: Risen Hexer now casts Shadow Bolt (was Shadowfrost Bolt). It still leaves
    -- a Magic slow (confirmed in game by the author, October 13, 2026); Method.gg's guide still
    -- calls it Shadowfrost Bolt: "use a Magic dispel or freedom to remove the effect".
    { id = "KR_SHADOW_BOLT", note = "Random-target bolt; kick it, and Magic dispel or free anyone it slows.", need = "dispel_magic", alt = { "freedom" }, severity = "medium", minProviders = 1,
      source = "Shadow Bolt (Risen Hexer, if not kicked)", confidence = V },
    { id = "KR_FROST_SHOCK", note = "Random-target slow; Magic dispel or freedom removes it.", need = "dispel_magic", alt = { "freedom" }, severity = "medium", minProviders = 1,
      source = "Frost Shock slow (Spectral Shaman)", confidence = V },
    { id = "KR_SERPENT_STRIKE", note = "Random-target poison DoT; Poison dispel or a freedom effect.", need = "dispel_poison", alt = { "freedom" }, severity = "medium", minProviders = 1,
      source = "Serpent Strike DoT (Queen Patlaa)", confidence = V },
    { id = "KR_EMBALMING", note = "Mobs leave poison circles on death; dodge them, Poison dispel anyone hit.", need = "dispel_poison", alt = { "freedom" }, severity = "medium", minProviders = 1,
      source = "Embalming Fluid (puddles on death)", confidence = V },
    { id = "KR_BLEEDS", need = "dispel_bleed", alt = { "external_defensive" }, severity = "medium", minProviders = 1,
      source = "Mortal Bleed, Sudden Rupture, Bloodthirsty Axe, Severing Axe",
      note = "Bleed cleanse or defensives (Blood Drain punishes bleeding players).", confidence = V },
    { id = "KR_TANK", note = "Soul Crush amplifies damage, Blade Combo ramps up after Maul; tank defensive.", need = "external_defensive", category = "tank", severity = "medium", minProviders = 1,
      source = "Soul Crush (Ghostly Brute), Blade Combo / Savage Maul (Dazar)", confidence = V },
    { id = "KR_HUNTING_LEAP", need = "stop", severity = "low", minProviders = 1,
      source = "Hunting Leap (Honored Raptor)", note = "CC to stop the frontal.", confidence = V },
    { id = "KR_ANIMATED_GOLD", need = "aoe_stop", alt = { "root" }, severity = "low", minProviders = 1,
      source = "Lucre's Call (Golden Serpent's Animated Gold)", note = "Slows and CC keep the blobs off the boss.",
      confidence = V },
    { id = "KR_GROUP_DAMAGE", need = "group_defensive", severity = "medium", minProviders = 1,
      source = "Serpentine Gust (Golden Serpent), Gilded Destruction (Dazar)", note = "Group defensives or healing cooldowns.",
      confidence = V },
  },
})

---------------------------------------------------------------------------
-- Temple of Sethraliss (returning; reworked for S2)
---------------------------------------------------------------------------
add("TempleOfSethraliss", {
  name = "Temple of Sethraliss",
  bosses = { "Adderis and Aspix", "Merektha", "Galvazzt", "Avatar of Sethraliss" },
  requirements = {
    { id = "TOS_IMBUED_CONDUCTION", need = "dispel_magic", severity = "critical", minProviders = 1,
      source = "Imbued Conduction (Imbued Stormcaller)", note = "Dispel every one or it stuns on expiry.",
      confidence = V },
    { id = "TOS_LIGHTNING_BOLT", note = "Random-target bolt; keep interrupts on it.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Lightning Bolt (Storm Adept, Imbued Stormcaller)", confidence = V },
    { id = "TOS_FLAME_SHOCK", note = "Random-target cast; run an interrupt rotation on it.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Flame Shock (Twisted Hexxer, trash and final boss)", confidence = V },
    { id = "TOS_ESSENCE_DISRUPTION", note = "Channels into the nearest Eye; stop it with interrupts and CC.", need = "interrupt", alt = { "stop" }, severity = "high", minProviders = 2,
      source = "Essence Disruption (Temple Disruptor channel into the Eye)", confidence = V },
    { id = "TOS_ARROW_BARRAGE", need = "stop", severity = "high", minProviders = 1,
      source = "Arrow Barrage (Sandswept Hunter channel)", note = "Use CC to stop it.", confidence = V },
    { id = "TOS_POISON_SPIT", note = "Applies a poison DoT; keep interrupts on it, Poison dispel any that land.", need = "interrupt", severity = "high", minProviders = 2,
      source = "Poison Spit (Merektha's Toxic Vipers)", confidence = V },
    { id = "TOS_SPARE", need = "interrupt", severity = "medium", minProviders = 2,
      source = "Venom Bolt (Brood Tender)", note = "Spare interrupts.", confidence = V },
    { id = "TOS_CYTOTOXIN", note = "Random-target poison debuff; Poison dispel it or use a defensive.", need = "dispel_poison", severity = "medium", minProviders = 1,
      source = "Cytotoxin (Poisonous Viper), Poison Spit DoTs", confidence = V },
    { id = "TOS_CHEAP_SHOT", need = "dispel_poison", alt = { "interrupt" }, severity = "medium", minProviders = 1,
      source = "Poisoned Cheap Shot (Shrouded Fang)", note = "Interrupt or Poison dispel the stun.", confidence = V },
    { id = "TOS_ADDLE_MIND", need = "dispel_curse", alt = { "interrupt" }, severity = "medium", minProviders = 1,
      source = "Addle Mind (Faithless Subjugator)", note = "Interrupt or Curse dispel the disorient.", confidence = V },
    { id = "TOS_ACCUMULATE", note = "Stacks make Release Charge hit much harder; purge the stacks off.", need = "purge", severity = "high", minProviders = 1,
      source = "Accumulate Charge (Agitated Nimbus)", confidence = V },
    { id = "TOS_TORMENTORS", need = "aoe_stop", severity = "medium", minProviders = 1,
      source = "Faithless Tormentor waves (Avatar of Sethraliss)",
      note = "Kite, CC and AoE them; each one that dies heals the Avatar 0.7%. DPS take the purple Corrupted Lifeforce soaks.",
      confidence = V },
    { id = "TOS_BLEED", note = "Random-target bleed; Bleed cleanse or defensive if it overlaps other damage.", need = "dispel_bleed", alt = { "external_defensive" }, severity = "low", minProviders = 1,
      source = "Serrated Charge (Barbed Krolusk / Swarming Krolusks)", confidence = V },
    { id = "TOS_TANK", note = "Tank busters (Sunder Slam amplifies damage, Slash leaves circles); defensive each.", need = "external_defensive", category = "tank", severity = "medium", minProviders = 1,
      source = "Sunder Slam, Lightning Bite (Merektha), Venomous Slash, Tainted Strike (Avatar of Sethraliss)", confidence = V },
    -- Avatar of Sethraliss (Method.gg / Wowhead guides): no group-wide damage cooldown is called
    -- for. Its utility asks are Flame Shock kicks (TOS_FLAME_SHOCK), Faithless Tormentor CC
    -- (TOS_TORMENTORS) and Tainted Strike (TOS_TANK); the rest is soaking and positioning.
    { id = "TOS_KNOT_OF_SNAKES", need = "aoe_stop", severity = "medium", minProviders = 1,
      source = "A Knot of Snakes (Merektha)", note = "Stack in melee so one AoE CC destroys them.", confidence = V },
    { id = "TOS_GROUP_DAMAGE", need = "group_defensive", severity = "medium", minProviders = 1,
      source = "Lightning Spire soaks (Galvazzt), Caustic Stomp (Orb Watcher)",
      note = "Spread defensives and healing cooldowns.", confidence = V },
  },
})

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function norm(s)
  return (tostring(s or ""):lower():gsub("%(.-%)", ""):gsub("[^%w]", ""))
end

-- Map free text (slash command, LFG activity name) to a dungeon key.
---------------------------------------------------------------------------
-- Identity by ID (locale-proof). Names are only a last-resort fallback.
-- Challenge-mode (keystone) map IDs confirmed in 12.1.0 (build 69933) by /ens verify.
---------------------------------------------------------------------------
DD.CHALLENGE_MAP_IDS = {
  AltarOfFangs = 588, TheBlindingVale = 584, VoidscarArena = 585, DenOfNalorakk = 586,
  MurderRow = 587, RubyLifePools = 399, KingsRest = 249, TempleOfSethraliss = 250,
}
-- Group Finder activity IDs seen in-client (activity 1949 confirmed by /ens verify).
-- Others are resolved through the activity's instance map ID, then by name.
DD.ACTIVITY_IDS = { [1949] = "TheBlindingVale" }

local byChallenge = {}
for key, id in pairs(DD.CHALLENGE_MAP_IDS) do byChallenge[id] = key end

function DD:KeyForChallengeMap(mapID)
  return mapID and byChallenge[mapID] or nil
end

-- Instance (world) map IDs, learned from C_ChallengeMode.GetMapUIInfo's 6th return.
-- Confirmed in 12.1.0 (build 69933) by /ens verify; runtime learning covers later changes.
DD.INSTANCE_MAP_IDS = {
  AltarOfFangs = 2993, RubyLifePools = 2521, KingsRest = 1762, VoidscarArena = 2923,
  DenOfNalorakk = 2825, MurderRow = 2813, TheBlindingVale = 2859, TempleOfSethraliss = 1877,
}
local byInstance, instanceLearned = {}, false
for key, id in pairs(DD.INSTANCE_MAP_IDS) do byInstance[id] = key end
function DD:LearnInstanceMaps()
  if instanceLearned or not (C_ChallengeMode and C_ChallengeMode.GetMapUIInfo) then return end
  local any = false
  for key, id in pairs(self.CHALLENGE_MAP_IDS) do
    local ok, name, _, _, _, _, instanceMapID = pcall(C_ChallengeMode.GetMapUIInfo, id)  -- 6th return = instance mapID
    if ok and name then any = true end
    if ok and type(instanceMapID) == "number" and instanceMapID > 0 then byInstance[instanceMapID] = key end
  end
  instanceLearned = any        -- retry later if the map data wasn't loaded yet
end
function DD:KeyForInstanceMap(instanceMapID)
  if not instanceMapID then return nil end
  self:LearnInstanceMaps()
  return byInstance[instanceMapID]
end

-- A Group Finder activity -> dungeon key: known activity ID, the activity's instance
-- map ID, then (English clients) its name.
local byActivity = {}
function DD:KeyForActivity(activityID, info)
  if activityID and self.ACTIVITY_IDS[activityID] then return self.ACTIVITY_IDS[activityID] end
  if activityID and byActivity[activityID] then return byActivity[activityID] end
  if type(info) ~= "table" then return nil end
  local key = self:KeyForInstanceMap(info.mapID)
    or self:FindKey(info.fullName) or self:FindKey(info.shortName)
  if key and activityID then byActivity[activityID] = key end
  return key
end

function DD:FindKey(text)
  local n = norm(text)
  if n == "" then return nil end
  for _, key in ipairs(self.order) do
    local d = self.list[key]
    -- norm() drops case and punctuation, so "King's Rest" and "Kings Rest" match "Kings' Rest".
    if norm(key) == n or norm(d.name) == n then return key end
  end
  -- Substring match (e.g. "Kings' Rest (Mythic Keystone)").
  for _, key in ipairs(self.order) do
    local dn = norm(self.list[key].name)
    if #n >= 5 and (n:find(dn, 1, true) or dn:find(n, 1, true)) then return key end
  end
  return nil
end

function DD:CategoryOf(req)
  if req.category then return req.category end
  local cap = ns.UD and ns.UD.CAP_INFO[req.need]
  return cap and cap.category or "other"
end

-- WHERE each trash requirement happens, for the Dungeon tab's walkthrough: the trash
-- section(s) it shows up in, by the boss that section leads to (1 = trash before the first
-- boss, 2 = trash between bosses 1 and 2...). Boss mechanics come from BossData's `reqs`
-- instead, so a requirement listed on a boss card needs an entry here only when its mobs
-- also appear as trash. A requirement with neither shows under "Throughout the dungeon".
-- From Method.gg's and Icy Veins' Season 2 guides (trash sections by boss), October 2026.
DD.AREAS = {
  AltarOfFangs = {
    AOF_PARALYZE = { 1 }, AOF_ENRAGE = { 1 }, AOF_PIERCING_HISS = { 1 }, AOF_CORROSIVE_FANGS = { 1, 2, 3 },
    AOF_GROUP_DAMAGE = { 1, 2 },
    AOF_ENVENOM_INT = { 2, 3 }, AOF_ENVENOM_POISON = { 2, 3 }, AOF_EVOLVE = { 2, 3 }, AOF_HATCHLINGS = { 2 },
    AOF_MASS_ENVENOM = { 2, 3 },
  },
  MurderRow = {
    MR_SEDUCTION = { 1 }, MR_FEL_MISSILES = { 1 }, MR_FEL_CRAZED = { 1 }, MR_HEARTSTOP = { 1 }, MR_TANK = { 1 },
    MR_CORRODING = { 1 }, MR_BLEEDS = { 1, 2, 3 }, MR_SOOTHE = { 2, 3 }, MR_HEALTH_FUNNEL = { 3 }, MR_CURSE_OF_DOOM = { 3 },
    MR_SPARE = { 3 }, MR_BLADE_DANCE = { 3, 4 },
  },
  DenOfNalorakk = {
    DN_EFFIGY_CURSE = { 1 }, DN_EARTH_BOLT = { 1 }, DN_HEALING_BREEZE = { 1 }, DN_BREEZE_PURGE = { 1 },
    DN_BLEED = { 1 }, DN_SOOTHE = { 1, 3 }, DN_SPARE = { 1, 3 }, DN_NANEA_BOLT = { 3 }, DN_FRIGID_ROAR = { 2 }, DN_CRYO_SURGE = { 2 },
    DN_FREEDOM = { 2 }, DN_TANK = { 2, 3 }, DN_ARC_LIGHTNING = { 3 },
  },
  TheBlindingVale = {
    BV_SPORE_SPINES = { 1 }, BV_LIGHT_BOLT_VOLLEY = { 1 }, BV_SCREECH = { 1, 3 }, BV_CALL_THE_GROVE = { 1 },
    BV_HUNTING_LEAP = { 1, 3 }, BV_TANK = { 1 }, BV_SPOUTING_FLORET = { 1 }, BV_SPARE = { 1 }, BV_BLEEDS = { 1, 3 },
    BV_TOXIC_SPEW = { 4 }, BV_POTAD_TOSS = { 4 },
  },
  VoidscarArena = {
    VA_VOLLEY = { 1 }, VA_LAVA_BOLT = { 1 }, VA_MELT_ARMOR = { 1 }, VA_DEMORALIZING_SHOUT = { 1 },
    VA_VIOLENT_SAND = { 1 }, VA_FREEDOM = { 1 }, VA_SHELL_GUARD = { 1 }, VA_SOOTHE = { 1 }, VA_BLEEDS = { 1, 2 },
    VA_TANK = { 1, 2, 3 }, VA_CORROSIVE = { 2 }, VA_MAD_SHRIEK = { 2 }, VA_MENDING_VOID = { 3 },
  },
  RubyLifePools = {
    RLP_ICE_SHIELD = { 1 }, RLP_COLD_CLAWS = { 1 }, RLP_SPARE = { 1, 2, 3 }, RLP_TANK = { 1, 2 },
    RLP_CINDERBOLT = { 2 }, RLP_LIVING_BOMB = { 2 }, RLP_FLAMING_BARRAGE = { 2 }, RLP_BLAZE_OF_GLORY = { 2 }, RLP_ROLLING_THUNDER = { 2 },
    RLP_GROUP_DAMAGE = { 2 }, RLP_STORMCLOUD = { 3 },
  },
  KingsRest = {
    KR_HEX_VOLLEY = { 1 }, KR_SHADOW_BOLT = { 1 }, KR_BOUND_SHADOW = { 1, 4 }, KR_SOOTHE = { 1, 2 },
    KR_SPARE = { 1, 2, 3 }, KR_UNHOLY_MENDING = { 2 }, KR_MENDING_PURGE = { 2 }, KR_BIND_SOUL = { 2 },
    KR_WRETCHED = { 2 }, KR_CAPTAINS_BULWARK = { 2 }, KR_SERPENT_STRIKE = { 2 }, KR_EMBALMING = { 2 },
    KR_BLEEDS = { 2, 3 }, KR_HEX = { 3 }, KR_FROST_SHOCK = { 3 }, KR_HUNTING_LEAP = { 3 }, KR_TANK = { 3 },
  },
  TempleOfSethraliss = {
    TOS_ARROW_BARRAGE = { 1 }, TOS_CHEAP_SHOT = { 1 }, TOS_LIGHTNING_BOLT = { 1, 3 }, TOS_BLEED = { 1, 2 },
    TOS_TANK = { 1, 4 }, TOS_CYTOTOXIN = { 2 }, TOS_SPARE = { 2 }, TOS_ADDLE_MIND = { 2 },
    TOS_IMBUED_CONDUCTION = { 3 }, TOS_ACCUMULATE = { 3 }, TOS_ESSENCE_DISRUPTION = { 4 }, TOS_FLAME_SHOCK = { 4 },
    TOS_TORMENTORS = { 4 }, TOS_GROUP_DAMAGE = { 4 },
  },
}

-- Default Bloodlust timing, shown until the player sets their own (Plan or Dungeon tab).
-- `at` is where it goes: "b<N>" = boss N, "t<N>" = the trash before boss N. For a boss inside
-- a DD.BOSS_ORDER group, N is a place in the order, not a boss: the default follows whichever
-- boss the player does there (October 24, 2026, the author: The Blinding Vale's first Bloodlust
-- goes on the first boss, Ikuzz or the Trinity). `notes` = { [boss index] = note } gives each
-- boss that can end up there its own note; `note` is the fallback. Method.gg and
-- Icy Veins give no timing; these follow WoWCarry's Season 2 guides (one source, so they
-- show as suggestions). Ruby Life Pools has no guide timing: first and last boss.
DD.LUST = {
  AltarOfFangs    = { { at = "b1", note = "on pull" }, { at = "b3", note = "on pull" } },
  MurderRow       = { { at = "b1", note = "when Nibbles hits 20% and Kystia is stunned" },
                      { at = "b4", note = "after her first gateway, once the shield ends" } },
  DenOfNalorakk   = { { at = "b1", note = "on pull" }, { at = "b3", note = "on pull" } },
  TheBlindingVale = { { at = "b1", notes = { [1] = "after the first garden", [2] = "at 50%" } },
                      { at = "b3", note = "at 40%" }, { at = "b4", note = "if it's back" } },
  VoidscarArena   = { { at = "t1", note = "the opening arena champion pull" }, { at = "b2", note = "on pull" },
                      { at = "b3", note = "on pull, if it's back" } },
  RubyLifePools   = { { at = "b1", note = "on pull" }, { at = "b3", note = "on pull" } },
  KingsRest       = { { at = "b2", note = "on pull, or the opening pack if it's kept small" }, { at = "b4", note = "on pull" } },
  TempleOfSethraliss = { { at = "b2", note = "on pull, or on Adderis and Aspix instead" }, { at = "b4", note = "when the Tormentor waves stack up" } },
}
-- Shown with every dungeon's default (1.3.0: one line for all, no source named in game).
DD.LUST_SOURCE_DEFAULT = "A suggested default. Tanks and routes differ: set your own."

-- Boss order the group can choose. Each entry is a list of groups of boss indexes (positions
-- in `bosses` above) that can be done in any order among themselves, e.g. { { 1, 2 } } = the
-- first two bosses in either order. A group's bosses must sit next to each other in the
-- default order. Trash sections move with the boss they lead to (right for separate
-- approaches, such as two wings off a hub). Mark a group `sharedTrash = true` only where a
-- guide shows its bosses share one path: when the order changes, the group's trash is then
-- shown as one section before the group. Add an entry only when a current guide states the
-- choice, with the source in a comment. Dungeons without an entry have a fixed order.
-- (Checked October 16, 2026: Method.gg's and Icy Veins' Season 2 guides state no choice for
-- the other seven dungeons.)
DD.BOSS_ORDER = {
  -- Method.gg's Blinding Vale guide (updated October 14, 2026): from the start, head right
  -- to Ikuzz the Light Hunter or left to the Lightblossom Trinity; Lightwarden Ruia opens
  -- after both, then Ziekket. Separate paths, so the trash stays with each boss. (Icy Veins
  -- lists Trinity first without mentioning the choice.)
  TheBlindingVale = { { 1, 2 } },
}

-- Valid groups for a dungeon: indexes in range, at least two, next to each other in the
-- default order, no boss in two groups. Invalid groups are dropped by Validate.
function DD:BossOrderGroupOK(dk, g, used)
  local d = self.list[dk]
  local n = d and d.bosses and #d.bosses or 0
  if type(g) ~= "table" or #g < 2 then return false end
  local lo, hi, seen = math.huge, -math.huge, {}
  for _, bi in ipairs(g) do
    if type(bi) ~= "number" or bi < 1 or bi > n or bi % 1 ~= 0 or seen[bi] or (used and used[bi]) then return false end
    seen[bi] = true
    lo, hi = math.min(lo, bi), math.max(hi, bi)
  end
  return hi - lo + 1 == #g
end

-- Whether a saved order (a list of boss indexes, first to last) fits the data: every boss
-- once, and only bosses in the same group swapped among that group's places.
function DD:ValidBossOrder(dk, order)
  local d = self.list[dk]
  local n = d and d.bosses and #d.bosses or 0
  if n == 0 or type(order) ~= "table" or #order ~= n then return false end
  local groupOf = {}
  for gi, g in ipairs(self.BOSS_ORDER[dk] or {}) do for _, bi in ipairs(g) do groupOf[bi] = gi end end
  local seen = {}
  for pos = 1, n do
    local bi = order[pos]
    if type(bi) ~= "number" or bi < 1 or bi > n or seen[bi] then return false end
    seen[bi] = true
    if bi ~= pos and (not groupOf[bi] or groupOf[bi] ~= groupOf[pos]) then return false end
  end
  return true
end

-- Validate every need/alt against the capability vocabulary. Run once at load; bad keys
-- are reported and the requirement is marked invalid so it can never read as "covered".
function DD:Validate()
  local problems = {}
  for _, key in ipairs(self.order) do
    for _, req in ipairs(self.list[key].requirements) do
      local bad = not ns.UD:IsCap(req.need)
      if req.alt then for _, a in ipairs(req.alt) do if not ns.UD:IsCap(a) then bad = true end end end
      if not DD.SEVERITY_RANK[req.severity] then bad = true end
      if req.confidence ~= V and req.confidence ~= NV then req.confidence = NV end
      if type(req.minProviders) ~= "number" or req.minProviders < 1 then req.minProviders = 1 end
      if bad then
        req.invalid = true
        table.insert(problems, key .. ":" .. tostring(req.id))
      end
    end
  end
  -- Boss-order groups that don't fit the dungeon's bosses are dropped (that dungeon then has
  -- a fixed order) and reported.
  for dk, groups in pairs(self.BOSS_ORDER) do
    local keep, used = {}, {}
    for _, g in ipairs(type(groups) == "table" and groups or {}) do
      if self.list[dk] and self:BossOrderGroupOK(dk, g, used) then
        keep[#keep + 1] = g
        for _, bi in ipairs(g) do used[bi] = true end
      else
        table.insert(problems, dk .. ":BOSS_ORDER")
      end
    end
    self.BOSS_ORDER[dk] = #keep > 0 and keep or nil
  end
  return problems
end

local problems = DD:Validate()
if #problems > 0 then
  ns:On("LOGIN", function()
    ns:Print("DungeonData has invalid entries (ignored): " .. table.concat(problems, ", "))
  end)
end
