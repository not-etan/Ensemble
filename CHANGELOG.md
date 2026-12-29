# Changelog

## 1.8.0
### Highlights
- **Key level next to the dungeon:** set it on Composition, Applicants, Dungeon and Plan. One line tells you what changes at that level and what the next step brings.
- **Gaps open where they are:** click a gap on Composition to see who covers it, every cast that asks for it and which classes bring it, without leaving Essentials.
- **Applicants hold still:** while your mouse is over the list nobody moves, so an Invite button can't slide under your click. New applicants wait behind "+ 2 new".
- **Last time here:** Your brief opens with your last key in that dungeon: the result, where the time went and which boss wiped you.
- **Simple settings for Fill group:** the settings most hosts need are on one short page, and Advanced has the rest.

### New
- **Key level:** a control beside the dungeon picker replaces the box that only Applicants had. It's the running key's level while you're in one, else the level you set, else your own keystone's, and the line under it says which. A level you set by hand belongs to that dungeon and goes when you list another one or a key starts. The picker says "auto" when the dungeon was found for you.
- **What changes at this key level:** one line under the affixes on the Dungeon tab: an affix that starts, thin needs counting for more, Fill group asking for more, and the next level that brings something. Hover it for every step this week.
- **Composition, Essentials:** clicking a gap opens it in place; "See all needs" under it goes to Everything. The title counts what's missing and what's thin apart.
- **Boss window:** it fades to 80% in combat instead of 35%, with a slider in Settings > Boss cards. A trash page can be posted now: its critical and high casts with who takes each, a Bloodlust planned there and what nobody covers, in three messages at most.
- **First open:** one question before the tour, Learning or Expert. Closing it keeps Learning.
- **Fill group settings:** Simple and Advanced. If you had already changed an advanced setting, the page opens on Advanced; Simple says how many you've changed.
- **Applicants tab while you're not hosting:** one line on what the tab is for and what to do next, with What we need, Reserve a slot and the settings under it.
- **The dungeon stays when your group fills:** the listing ends at that moment, and the plan and its posts used to go with it, right before the key. The dungeon and level now stay until you leave the group, list something else or enter another dungeon.
- **`/ens report`:** compares your own kick, dispel, purge and soothe cooldowns with the game's.

### Fixed
- **History:** a key that ended after a wipe but before its first boss kill no longer stops the list from drawing.
- **Stepping out of a key:** going back in continues the same run instead of recording a second one. It's marked NOT FINISHED while you're out, and saved as abandoned when you leave the group, start another key, the group votes to abandon or an hour passes. Runs are kept per character.
- **Dispels a dungeon never needs:** a dispel type that nothing in the dungeon or this week's affixes asks for is no longer a gap, in the verdict, What we need, suggestions, ratings, Best key, Fill group, posts and History. Neither is one whose casts your group all answers another way, such as Hex with kicks. With no dungeon picked, all four types still count.
- **Cooldowns:** Restoration Shaman's Wind Shear is 30 seconds, Mass Dispel 2 minutes, Counterspell 25 seconds and Silence 30. Kick orders, ratings and Fill group follow. A cast is never left to a long-cooldown kick alone while someone has a short one.
- **Class data, checked again:** Rogues (Blind with Airborne Irritant) and Hunters (Intimidation with Guttural Roar) count as AoE stops, Marksmanship brings Roar of Sacrifice, Vengeance's Sigil of Chains always counts, and Zephyr counts as group speed. Demonology's only interrupt is Axe Toss; it dispels Magic with its Imp Lord and purges with Fel Ravager. Mistweaver's Tiger's Lust is a talent. Repentance is gone, as in the game.
- **Battle rez:** any Paladin's Intercession counts as a thin battle rez, and beside a Death Knight, Druid or Warlock you're no longer told you have only one.
- **Dungeon data, checked again against the current guides and Blizzard's hotfixes through December 21:**
  - Murder Row: Curse of Doom, Health Funnel, Fel Rage, Blade Dance and the imps now show before Xathuux, Back to Work! before Zaen, and Corroding Spittle also before Kystia. Chaos Bolt has its own row, on Lithiel's card and in Fill group's default musts. Xathuux's card tells the tank to save a defensive for Legion Strike.
  - Altar of Fangs: Toxic Atrophy asks for three kicks, one for each of its back-to-back casts. Blood Sacrifice and Rattle ask for a healing cooldown or group defensive.
  - The Blinding Vale: Kezkitt's Light Bolt has its own row. Grievous Thrash and Thornspike are listed as bleeds, and Disorienting Screech and Hunting Leap also show before Ruia. Potad-Toss no longer says to stop it with CC.
  - Voidscar Arena: Hulking Claw is a Poison dispel, the notes say what each path asks for, and Shell Guard no longer says to stop it with CC.
  - Den of Nalorakk: Loa Speaker Nanea's Lightning Bolt has its own row and tooltip.
  - Kings' Rest: the kick rows say what happens when a cast lands, and Minion of Zul's purge row names Dark Revelation.
  - Temple of Sethraliss and Ruby Life Pools: Vile Charge is a line for whoever it targets, not the tank; there's a line for whoever gets Chillstorm; tank busters show on Kokia's, Merektha's and the Avatar's cards, and not in trash that has none.
  - Lindormi's Guidance lasts through +5.
- **Key level set by hand:** it only counts for the dungeon you set it for, and the running key always wins.
- **Assignments:** a change you make follows the player when the group changes; your party and the planner each keep their own, and Copy party takes them along. The boss window and Your brief no longer name a player who left.
- **Fill group:** it finds full groups it used to miss at +12 and up, says when two healers, two tanks or four DPS stand in the way, never plans the friend you're holding a slot for, and follows your listing's own minimum rating and item level when you change them.
- **Reserved slots:** a slot without a name ends when somebody takes its role, and a friend's slot shows "slot taken" when somebody else has it.
- **Ratings and suggestions:** they name the gravest gap first, never the same one twice, and tell "covers" from "partly covers". "Why N?" adds up to N. An applicant who applies with a premade too big for your group says so.
- **Applicants:** Invite can't be clicked for someone who just left, and counts invites still waiting for an answer. "Back to comparison" returns to the two you pinned, and pins stay. A line over the cards says how many applicants there are and how many are hidden.
- **Posts:** they name the mob when two share a cast's name, name every cast of a need, and say "Nobody can soothe" or "purge" where that's what's missing. Post everything includes the critical and high stops anyone can take. If the group ends in the middle of a post, the rest isn't sent.
- **Listings:** joining a listed group no longer opens the window or turns on Auto-fill. A `/reload` while you're listed doesn't open it either.
- **Boss window:** it closes when you leave the dungeon, opens at the top on the pull, keeps its fade after a `/reload` in combat, and shows long names in full.
- **Boss notes:** text you typed and didn't save is kept until you save or cancel.
- **Planner:** an unnamed save never replaces another comp, a deleted comp can be brought back from the Saved menu, loading a comp no longer locks the planner, and posting the planner's group while you're in a real one asks for a second click. Copy party names anyone whose spec isn't known yet.
- **Specs that don't load:** the addon asks again, outside combat, until they do.
- **Pasted comp strings:** a comp name can no longer carry text codes, such as a picture big enough to cover the screen, and is kept to 40 letters.
- **Larger text and small windows:** menus, applicant cards, settings rows and the docked panel fit at 125% text; a row that's cut reads in full on hover. Only one pop-up opens at a time.
- **Saved data:** a damaged value is dropped on its own and never keeps the window from opening. "Clear all keys" says what it does, and every reset shows at once.
- **`/ens reset` during a key** no longer leaves group tracking running, and `/ens report` never includes another player's text.
- **Clearer words** in about a hundred places, and one name for the number on an applicant's card: the fit score.
- **Faster:** changing a setting or having someone join while you host takes about half the time with many applicants, and search results, boss objectives and friend updates are read less often.

## 1.7.1
- **Fixed, raid and other listings:** a Group Finder listing for a raid, a quest, PvP or a custom group no longer counts as hosting a key. The Applicant fit panel no longer opens beside the Group Finder for it, its applicants aren't rated (on the Applicants tab, under Composition's slots or in Blizzard's tooltips), and Fill group, Auto-fill and reserved slots stay off; the Applicants tab says why. A Mythic+ key for a dungeon outside Ensemble's data still counts when the game marks it as a dungeon.
- **Patch 12.1.7:** updated for 12.1.7, now that it's live. The patch changes no class utility, dungeon or affix the addon tracks, and the dungeon data is checked against Blizzard's hotfixes through November 24.

## 1.7.0
### Highlights
- **Essentials first:** Composition, Dungeon and Plan now open on what matters most: the critical and high needs in plain words, one line each, with everything else counted and named on a "+ N more" line. Everything (top right of each tab) shows every row, as before; your choice is remembered per tab. <!-- show: tour -->
- **Your brief:** the Dungeon tab opens with one panel for your own spec: what you kick, stop, dispel and use a defensive on, what isn't yours but can end the key, and the Bloodlust plan. No group needed; in a group it names who shares each cast.
- **The boss window covers the trash:** between bosses it shows the trash on the way to the next one, with your casts on top, then turns to the boss card on the pull. Hide the trash your group skips, or move a row to the section where you fight it.

### Changes
- **Composition (Essentials):** the strip gives a verdict ("Not ready for this +10 yet: 2 things missing", "Fix first: ...") with how many needs are covered and how many slots are open. The right panel lists only what's missing or thin, each with the cast that asks for it, why it matters in a few words and which classes bring it; covered needs, raid buffs and the week's affixes take one line each. "Best for the open slot" shows three classes with one reason line each (the gaps they close first; raid buffs only when nothing else is left), every reason on hover and "+ N more classes" for the rest. Clicking a gap opens it under Everything. The old Summary view button is replaced by the Essentials / Everything switch.
- **Dungeon tab:** Your brief is the left panel; the walkthrough is on the right. The role filter gains "You" (your spec's role) and starts there; a role you picked by hand before stays. "Best classes here" opens what used to be the right-hand column (how much each class answers on its own, and the dungeon's key needs). In Essentials, a section shows its critical and high rows (a critical one for every role, marked when it isn't yours), the rest on a "+ N more" line, other roles' high rows on one line, and explanations on hover.
- **Each need once:** on the Dungeon tab a need is shown in full in the first section it happens in; later sections name it on one "Also here:" line. Temple of Sethraliss goes from 23 full rows to 16.
- **Plan (Essentials):** "Your plan" says what's yours to kick, stop and dispel, who you share each cast with, what you take when free and what you back up, instead of "1st of 2". The sheet becomes "The big ones": the critical and high casts with who owns each (the exact order and cooldowns on hover; click to change who takes it), then "+ N more assignments" naming the rest. Everything keeps the full sheet with the order.
- **Post essentials:** the new default post: the critical and high casts with their owners (casts with the same owners share a line), the Bloodlust plan, and anything nobody in the group covers. Usually about five lines. "Post everything" is the per-player post as before; "Post gaps" is unchanged. The chat style is named in Post everything's tooltip.
- **The boss window on trash:** in a Season dungeon the window starts on the trash before the first boss, shows the boss card when it's pulled and moves to the next section after each kill. A trash page lists your casts first (with who shares them), the other critical and high rows with who takes each, then one "+ N more" line; alone it says what happens there without names. The arrows page through trash sections and boss cards alike. Posting a trash section isn't offered; Edit opens the section's editor.
- **Your trash changes:** from "Edit this section" under each trash section on the Dungeon tab, or Edit on a trash page in the boss window, hide a trash row ("we skip this") or move it to another boss's section. Saved per dungeon; "Reset to the guides" puts everything back. Hidden rows stay counted ("2 hidden by you"). They change the Dungeon tab, the boss window, Your brief, the Plan and its posts; Needs, pick ratings and Fill group keep the guides' full list.
- **Role filter in Everything:** filtering the walkthrough to one role never hides a critical row (it shows, marked "not your role's, but know it"), and the rows it leaves out are counted and named on one "+ N for other roles" line per section.
- **Stops named as stops:** when nobody in the group can kick or dispel a cast but someone can stop it, posts and the boss window say so ("STOP Paralyzing Shots (instead of a Magic dispel)") instead of listing that player under KICK or DISPEL.
- **Patch 12.1.7:** marked as up to date for 12.1.7 (live December 1) as well as 12.1.5.
- **Fixed:** with two players who bring the same defensive, "Nobody can remove ...: use defensives (...)" named it twice.
- **Settings:** General's "Summary view" is now "Essentials view on every tab". The Learning preset uses Essentials, Expert uses Everything.
- **Dungeon data:** every dungeon's needs were checked against the current guides, since how serious a need is now decides what shows first. Raised to high: Heartstop Poison, Fel Rage, Curse of Doom and Corroding Spittle in Murder Row, Accumulate Charge and Poison Spit in Temple of Sethraliss. Raised to medium: Blade Dance in Murder Row, Frost Shock in Kings' Rest. Lowered to medium: Fel Missiles in Murder Row (the guides treat it as a spare-interrupt cast). Pick ratings in those dungeons move a little with them.
- **`/ens report`:** says which view each tab is on, the role filter, how many trash rows you changed (counts only), and whether the boss window is on a trash section or a boss card.

## 1.6.5
### Highlights
- **Fairer pick ratings:** a rating now counts each gap a player closes by how serious it is, so one very heavy mechanic no longer pushes every other useful pick down to Poor. When little separates the picks, ratings stay close together instead of being stretched from 0 to 100. Every rating changes a little.
- **Groups applying together rate fairly:** a premade is measured against the best group that could really fill its slots, so a strong pair can read Great (none could before), and Fill group counts a pair's rating once for each of its players.
- **One report command:** /ens report now also checks the addon against your game: what was on screen, every problem found, recent errors and what the addon just did, in one block to copy. /ens verify is gone.

### Changes
- **Pick ratings, the new scale:** gaps count 5 (critical), 4 (high), 2 (medium) or half a point (low); a thin need counts less than half of a missing one (a little more from +12), and raid buff synergy adds a little. A player who brings your only battle rez now reads Good even when someone else covers a critical dispel. The best pick is no longer always 100: with little at stake, ratings sit around 70 a few points apart, and the card says when there's no real difference. Experience counts in the score in that case too. The Great, Good, Fair and Poor cut-offs are unchanged, and the same scale rates you for the listings you browse. Needs, class suggestions and Best key are unchanged.
- **Why N?:** the breakdown reads in the new points ("+4 fixes missing battle rez"), shows how much is at stake when that moved the rating, and for a group applying together names the best group it was measured against.
- **Fill group and premades:** a group applying together still gets one rating and one all-or-nothing invite, but its rating now counts once for each of its players when groups are compared. Before, a pair could never out-total two single applicants. Coverage still comes first: a group that doesn't pass never wins.
- **`/ens report`:** one report, most useful first: three lines to fill in, your version and client, a "Right now" section (tab, window and text size, interface scale and screen size, dungeon and key level with where each came from, your group, hosting, the boss window, your spec), every problem the checks found, the addon's recent errors with the tab that was open, its recent activity, changed settings, and the checks' facts with existence-only checks folded into counts. Parts that don't apply say "not checked" instead of asking you to run it again. `/ens report season` replaces `/ens verify season`. Never player names.
- **Recent activity:** the report lists the last 25 or so things the addon did this session (tab changes, listings, group and application counts, key start and end, boss kills, Fill plan changes, invites), with how long ago. Counts and specs only; never saved.
- **An error says so once:** the first time in a session that Ensemble catches an error of its own, one chat line points to `/ens report`. Never in combat or inside a key.
- **Inside someone else's key:** the key level (and so the affixes and ratings) now comes from the key that is running, not only from your own keystone. Before, everything read "key level unknown: assuming +10" in another player's key.
- **Fixes, group and specs:** a party member who changes spec while the window is closed no longer comes back with the old spec; a spec that doesn't match a player's assigned role is checked again; a player who joins from your listing gets one check that their spec is still the one they applied with. A recorded key can no longer be saved with the previous group's players.
- **Fixes, tour and tips:** a tip no longer opens underneath What's new or the tour (and gets used up unseen); a tip goes away when you leave the tab it points at; clicking a tab during the tour moves the tour to that tab (or ends it on Settings). "Your first key is recorded" no longer shows to players who already have recorded keys.
- **Fixes, boss window:** re-entering a dungeon you already finished opens on the first boss again, not on the last one marked defeated.
- **Fixes, other:** the Dungeon tab's Auto follows a new listing right away; a damaged settings file can no longer break the window (a setting of the wrong kind goes back to its default); the Expert preset's tooltip says "shorter chat posts".
- **Data:** checked against Blizzard's hotfixes through November 6, 2026 (nothing changed for the dungeons or class utility).

## 1.6.0
### Highlights
- **A new tour, and tips when they help:** the tour is now five short steps, one for each tab. Tips for hosting, the boss window, your first recorded key and reserving a slot show once, the first time each comes up; turn them off in Settings > General. <!-- show: tour -->
- **What's new:** after an update, its highlights show once when you open the window. The button beside "?" brings them back, with a dot while there's something you haven't seen. <!-- show: whatsnew -->

### Changes
- **Tour:** one step for each tab (Composition, Applicants, Dungeon, Plan, History), each naming the question it answers. It now covers History, the Dungeon tab and the boss cards, hosting with Fill group and Reserve a slot, and applying with the Group Finder's listing ratings. Each step outlines something on the tab it shows, and the box stays inside the window at larger text sizes and the smallest window size. Replay it from Settings > General.
- **First-time tips:** a short tip the first time you host a listing (Fill group), the boss window opens, a key is recorded (History) and you reserve a slot. Each shows once. Settings > General has "Show tips" and "Show tips again"; "No more tips" on a tip turns them off.
- **What's new:** the highlights of every update you haven't seen yet, newest first (all of them if you skipped a version), with "Show me" to point each one out. A fresh install gets the tour instead.
- **Never in your way:** the tour, tips and What's new never open in combat or inside a key; they wait for the next time.
- **Fixes:** the tour no longer says the game may block addon chat inside a key (that's unconfirmed); it says what happens instead: when chat is blocked, the text opens in a copy window. A full reset now also forgets which tips you've seen.

## 1.5.1
- **One player per class in each role:** Fill group never plans two players of one class in the same role (a Restoration and an Elemental Shaman together is fine; two Shaman DPS aren't), counting your party, players you've invited and reserved slots. An applicant whose class already holds that role shows as skipped with the reason, and a premade that repeats a class in a role is skipped. On by default; turn it off in Settings > Fill group. Your own Invite clicks aren't limited.
- **Tiebreaks:** when two applicants rate the same (two Demonology Warlocks, say), the one with the higher best timed run in this dungeon goes first, then the higher score in this dungeon, M+ rating and item level, then whoever waited longer. Fill group and every Applicants sort use the same order, and the Fill plan says what broke a tie.
- **What Fill group leans toward:** when no group passes, the closest group's cards are tagged CLOSEST and the Fill plan lists each thing it's short of once, with the rule it breaks ("Strict wants it not thin", "a must") and who could bring it. It also says when that group would pass at a lower level, names a group that would pass with a repeat class, and shows the best applicant so far for each open slot when there aren't enough applicants yet. Fill group still only invites a full group, and only when you click.
- **Pick from your friends and guild:** reserving a slot, adding a saved player or filling a Composition planner slot can now use your online friends, Battle.net friends and guildmates (with their M+ rating). Type a name, or click Browse for the list (search, show offline). The game doesn't share their spec, so you pick it from their class's specs. Guildmates on the Battle.net mobile app count as offline, since they can't join. Picking someone never saves them.
- **Wipes per boss:** History's Bosses line shows failed pulls on each boss and the lowest health it reached ("wiped 2x, best 12%"), including a boss you never killed.
- **Boss window:** it recognizes kills by the game's encounter ID before the boss's name, and catches up from the key's objectives after a reload.
- **Suggested item level works again:** the game doesn't report the end-of-dungeon loot level, so Fill group's suggested minimum item level uses this season's loot table instead (311 at +12 and up). `/ens verify` says which one it used.
- **Fixes:** the reserve dialog's note no longer runs into its buttons at larger text sizes.

## 1.5.0
- **Reserve a slot:** hold an open slot for a friend who's joining. Pick their spec (and, if you like, their name) from the Fill group band or Settings > Fill group: Fill group plans only the rest, the slot counts in Needs and Fill group's checks, and it clears when they join, when you release it, when the group is full or when the listing ends. When you invite the friend you named (from any Invite button), their reservation steps aside so the slot isn't counted twice: it comes back if the invite times out while you're still listed, and stays released if they decline. Players you've invited count as taking their slot, and your friend's application stays visible with "Hide Poor" on.
- **Saved players:** a list of the people you play with (Settings > Saved players). Their names are suggested as you type a reservation, and the Composition planner can put one in a slot with their spec; a saved comp keeps who was in each slot. Names stay on your computer: never in `/ens verify`, `/ens report`, party posts or share strings.
- **Past keys together:** applicant cards and tooltips say how your recorded keys with that player went ("With you: 2 timed, 1 over time"), with a "Past keys" sort. Fill group can prefer players you've timed with and lower or skip players you've failed with, only among groups that already cover the key (all off by default). Optional: show it in pick ratings. Counts keys recorded from this version on.
- **Boss splits:** History records when each boss died and the deaths in each stretch, compared with your best timed run of that dungeon at the same key level (or the nearest level you've timed, the higher one on a tie); an over-time key with no utility gaps now says where the time went.
- **Faster:** the window rebuilds only the tab that shows what changed, History shows 50 keys at a time ("Show 50 more"), and the boss window redraws once per burst of updates.
- **Downloads:** Ensemble is no longer published on Wago. Get updates from CurseForge or GitHub.

## 1.4.1
Includes everything from the 1.4.0 beta.

- **Fill group:** a band on the Applicants tab finds a full group among your applicants (one tank, one healer, three DPS, counting anyone already invited) that covers what the key needs, and invites it when you click. Click the band for the plan; when nothing passes, it says what it's waiting for.
- **Your rules** (Settings > Fill group): how complete the group must be (Relaxed, Standard, Strict, or by key level), musts per dungeon (Bloodlust and the boss needs), and who can be invited (minimum M+ rating and item level, the leaver flag). Only dependable sources count. Skipped applicants stay listed with the reason.
- **Auto-fill:** tells you when a full group is ready with Ensemble's new chime (or the game's ready-check sound) and the plan by the Group Finder, or a pop-up when everything's closed. It never invites by itself. Restart the game after updating to hear the chime.
- **Invites:** one click sends every invite; if the game takes only some, the button becomes "Invite next" until the next game update.
- **The Blinding Vale:** the default first Bloodlust follows whichever boss you do first.
- **Party posts:** "Nobody can remove ..." names your group's defensives, or says there are none.
- **Fixes:** layout at larger text sizes; a party member's new spec is read after they change it; Compare lines up its numbers; long notes are shortened at a word; and smaller fixes.
- **New logo and banner.** Data checked against Blizzard's hotfixes through October 23, 2026.

## 1.3.2
- **Boss ability links work again:** the game's dungeon journal only answers for the dungeon it has selected, so the boss cards got no abilities from it, and boss kills were matched by name alone. Ensemble now selects the dungeon before reading (and puts the journal back on the dungeon you had open, if its window is showing), and an empty read is tried again later instead of being kept for the whole session.
- **`/ens verify`:** a journal entry that's found but lists no bosses or no abilities is now a warning instead of a pass, and the report checks for the journal function the fix relies on. The "Re-run inside a Mythic+ key with a party" hint only shows when you're outside an instance.
- **`/ens verify season`** lists each dungeon's bosses and abilities again (same journal fix), and says so when a journal entry is found but lists no bosses.
- **`/ens verify` no longer shows another player's name:** the applicant check printed the first applicant's name and realm, and verify reports are often pasted in public. Names are now left out (also from the search-result check).
- **Best key and bug reports use your real group:** while you preview an applicant on the Composition tab, Best key ranked dungeons, and `/ens report` described the group, as if that applicant had already joined.
- **Clearer wording:** the "All gaps" list says each status once ("THIN  Battle resurrection", not "THIN  thin Battle resurrection"); a suggestion's "Why:" lists several casts of one need together ("covers Interrupt for Seduction, Fel Missiles") instead of repeating the words for each, which also leaves room for its other reasons; rows nobody covers read "NONE" without a second dash beside the fold marker; Bloodlust is no longer named twice in an applicant's utility and the slot tooltip; the applicant fit line reads "GOOD FIT   51 / 100"; an ability tooltip without a known spell no longer mentions the addon's files; the tour says the game may block addon chat during a key (the text then opens in a copy window) and that Auto also follows the dungeon you're in; Blizzard's Options > AddOns page lists the Boss cards settings too.
- **Boss window:** its smallest width is now 250 (was 240), so the Edit button no longer overlaps the text-size buttons.
- **Larger text sizes:** at 110-125% text, button labels that didn't fit ("Post assignments", "Summary view", "Copy party", "What we need", "Rating", "Open the boss window", "Reset its position and size", the slot's "x") now step down just enough to fit, never below the 100% size; short labels keep the bigger text. On the Composition tab, a slot's spec name and its second line no longer overlap ("Empty" was drawn over "Click to choose a spec"), the role label (TANK, HEAL) fits, and planner specs use their short names ("Veng Demon Hunter"; the full name is in the slot's tooltip). The note beside the dungeon picker is shorter ("From your keystone (+12)", "Your pick; Auto: Kings' Rest") with the full sentence on hover. Settings > Group Finder's two columns no longer touch, Settings > Appearance's lock option reads "Lock window" (details on hover), and "Expand all" and "Collapse all" have room between them.
- **Windows stack properly:** the boss window and the Group Finder applicant panel now always appear over the main window (the boss window could open behind it).

## 1.3.1
- **Window title:** "A Mythic+ Companion" under the Ensemble name now shows in your accent color (blue by default, or the color you picked in Settings > Appearance, including your class color) instead of gray, and changes with it.

## 1.3.0
**First public release.** A Mythic+ companion for *Midnight* Season 2 (patch 12.1.5) that helps you understand each dungeon, build stronger groups and walk into every key with a plan.

- **Composition:** check any group against the dungeon and this week's affixes, see every gap and who could cover it, and get class suggestions for open slots.
- **Applicants:** every applicant is rated Great, Good, Fair or Poor with a score out of 100, a "Group after:" line and a point-by-point "Why?". Browsing for a group? Every Mythic+ listing shows how well you'd fit, plus a line for your Sign Up note.
- **Dungeon:** a walkthrough of all eight Season 2 dungeons, trash and bosses in order, with boss cards and a boss window that follows your key.
- **Plan:** kick rotations, dispels and Bloodlust timing shared out by cooldown, posted to party chat in one click.

Type `/ens` to start. Found a problem? `/ens report` builds a bug report to paste in a comment or GitHub issue.

**Changes since the 1.2.1 beta:**
- **New name: Ensemble.** `/ens` opens it. The slash commands are down to the essentials (`/ens`, `minimap`, `verify`, `report`, `reset confirm` and `help`); everything else is done with the window's buttons and Settings. Settings, saved comps and run history from the beta don't carry over: Ensemble starts fresh. Messages in your own chat start with the addon's emblem, and party-chat posts start with "[Ensemble]". Shared comp strings now start with `ENS1:`, so strings exported from the beta won't import.
- **Sign Up note line:** it now appears even when another addon changes Blizzard's Sign Up dialog code (some interface addons do). `/ens verify` names any addon that replaced the Group Finder code Ensemble relies on, and the feature it affects.
- **Plan tab:** the full kick and dispel sheet now includes medium-danger casts after the critical and high ones (they were left out, which also hid some assignments), with "+N more" past five per category. "Post assignments" and "Post gaps" are real buttons under the sheet, with the same hover preview. The panels are titled "Your plan" and "Assignments: (dungeon)" instead of repeating their headings, and each affix line names its need, so Xal'atath's Guile no longer looks listed twice.
- **Boss order:** where groups can choose which boss comes first (this season, The Blinding Vale's first two bosses), the Dungeon tab has "Move earlier / later" buttons. Your order is saved per dungeon and also sets the Bloodlust order and the boss window's next boss.
- **Dungeon tab follows your dungeon:** on Auto it shows the dungeon you're in, your listing's or your keystone's, and keeps up as that changes; a dungeon you pick by hand holds until the detected one changes. A new "Open boss cards" button opens the boss window on the dungeon you're reading.
- **Sources:** a new window lists the guides the data comes from, with links to copy (Settings > Data or the Dungeon tab). Each dungeon's default Bloodlust timing now simply says it's a suggested default.
- **Ability links from the dungeon journal** now work: the addon was asking the journal the wrong way, so boss abilities had no links and boss kills relied on names alone (which matters on non-English clients).
- **Mythic Dungeon Tools route features removed:** the latest Mythic Dungeon Tools no longer lets other addons read routes, so the pull-by-pull plan, route order and the boss window's pull rows had stopped working. Bloodlust spots saved at a route pull go back to that dungeon's default.
- **Bug reports** say when BugGrabber is catching errors instead of "error capture not active".

## 1.2.1
- **Critical gaps, full or partial:** an applicant who fully closes a critical gap (with a dependable ability of their own) still never rates below anyone who doesn't. One who only covers it with a weaker source (a talent, a pet, a long cooldown, a conditional or unconfirmed ability, or a spec the game hasn't shared) now gets less credit: at least halfway from the weakest pick to the best pick that closes nothing, and never raised further. Before, either kind was raised to the top non-closer. Example: Temple of Sethraliss, Protection and Fury Warrior, +12: a Shadow Priest covering Imbued Conduction with Mass Dispel alone rated 100 (Great), tied with an Elemental Shaman who closes far more; now 50 (Good). The same rule applies to the listing stripe for groups you could join.
- **"Why 78?" adds up:** the steps now show in the order they apply, each ending on the number the next starts from: the pick position ("this one closes 74.0, so 32/100 as a pick"), the experience blend ("70% of utility 32 + 30% of experience 65 = 42"), then the critical-gap rule with the ability that triggered it. Before, the position line showed the already-raised number and the experience line showed the final score instead of the blend.
- **Preview on the Composition tab:** only Needs rows whose status changes are marked "was MISSING" (or "new"); every row used to say "new".
- **Invite buttons** switch to "Invited" when you invite someone with the Group Finder's own button, on the Applicants tab and under the Composition slots.
- **Best value here** (Dungeon tab) leaves out needs you've unticked and, with "Hide low-severity requirements" on, low entries, like the walkthrough beside it.
- **Groups you could join** are rated on equal terms: every spec you're compared with gets Bloodlust assumed like you do, and the rating treats talents as uncertain for everyone (as a host sees you), so you never rate above the best spec of your role. "What you'd add" still counts the talents you have.
- **Chat posts are never cut:** a line too long for one chat message carries on to the next ("Ryvax (cont.): ..."), in the assignments post, the Bloodlust line, boss cards and the gaps post. Nothing is dropped any more (the assignments post used to drop backups and mob names first, then cut with "..."). The gaps post now uses the copy window when the game is blocking addon chat, like the other posts.
- **Faster with many applicants:** a new or departing application re-rates only that application instead of everyone (about 4 ms instead of about 75 ms with 12 applicants and 4 open slots, plain Lua 5.1 in the test harness).
- **Inside a key:** enemy forces and the roster scan treat values the game hides from addons as unknown instead of risking an error, and a roster scan that errors no longer escapes its timer. `/ens verify` reports both, and now also lists the functions the addon can do without and what each one missing costs.
- **Reset** (`/ens reset`, Settings > Data) says everything it wipes: saved comps, the planner comp, every setting, run history, boss-card edits, Bloodlust timing and the error log. It also clears this session's hand-picked assignments and boss progress.
- **Inside a key:** party inspects (how the addon learns other players' specs) now treat IDs the game hides from addons as unknown, like the roster scan already did, and an error inside the inspect timer is contained and reported by `/ens verify` instead of escaping.
- **Docs:** the overview is shorter, with a new opening, and the README and overview no longer suggest support for other addons: Mythic Dungeon Tools route features carry a note that Ensemble isn't affiliated with MDT, and the Raider.IO panel mention is gone.
- **Releases** are now packaged and uploaded to CurseForge, Wago and GitHub automatically. The zip holds just the `Ensemble` folder (with `LICENSE.txt` inside); the full guide is on the wiki instead of a readme beside the folder.
- The listing-marker frames are kept in the addon's own table instead of a field on the Group Finder's result buttons, and the listing fit cache is cleared with each new search.

## 1.2.0
- **Fit ratings mean "how good a pick is this person for this slot?"** An applicant's rating now compares them with every other spec of their role for that slot: 100 is as good as the best pick, 0 no better than the weakest. Ratings used to bunch up at Good and Great because the look-ahead (how well the rest of the group could still be filled) made up most of the score, and with slots open it was nearly the same for everyone. The look-ahead still shows in the headline ("OK if the last slot brings Poison dispel") and the notes, but no longer changes the rating.
- New bands from the measurement report: Great 80+, Good 45+, Fair 15+, Poor below.
- **Group after:** a plain line beside each rating says whether the group is OK once they join: "Ready", or what's left ("1 missing (Poison dispel), 1 thin (Interrupt), 1 slot open"). It's on applicant cards (now one line taller), the rows under the Composition slots (short form, full line on hover), the panel beside the Group Finder, Compare, the breakdown and Blizzard's applicant tooltip. It's never a second score.
- **No real difference:** when every pick for the slot is within 5 points, everyone gets the same rating, the card says to decide on experience, and the list is ordered by experience.
- **Critical gaps first:** an applicant who closes a critical gap never rates below one who doesn't, whatever their experience.
- **Groups you could join:** the listing stripe is now your pick rating for that group, with the same rules. In the tooltip, "Group after you:" replaces "Still missing after you" (missing needs keep their casts, plus how many stay thin or rest on a talent).
- "Why 78?" and the breakdown explain the new rating; the look-ahead line is gone.

## 1.1.1
- Updated for patch 12.1.5 (`## Interface: 120105`).
- Ruby Life Pools: Living Bomb (Primalist Cinderweaver and Blazebound Destroyer) is now a Magic effect that can be dispelled, which stops its explosion (12.1.5 dungeon tuning). It's a new Magic dispel need in the trash before Kokia Blazehoof.
- Kings' Rest: the Risen Hexer's Shadow Bolt is confirmed to still leave a Magic slow (no longer marked unconfirmed), and its ability link now has an icon and tooltip.
- Murder Row: Seduction is credited to the Seductive Sayaad, Fel Missiles to the Felonious Mage (a channel) and Heartstop Poison to the Street Sneak (all were credited to the Row Hooligan). Kick plans and chat posts name the right mob.
- Nothing in the data is marked unconfirmed any more.
- Composition (planner): the Saved menu no longer overlaps the Needs panel. The name box is narrower, so Save and Saved line up with Export, Clear all and Copy party below.
- Composition (your party, while hosting): the hint under the applicant rows ("+ N more on the Applicants tab. Click a row to preview.") wraps inside the column instead of running into the Needs panel.
- Data checked against 12.1.5's patch notes, its Mythic+ dungeon tuning and the hotfixes through October 13. The rest of the tuning is damage, health and cooldown numbers, and no class utility the addon tracks changed.

## 1.1.0
- Invite applicants straight from the Applicants tab: an Invite button on every card.
- Boss cards rewritten as short what-to-do lines (the why stays in the Dungeon walkthrough).
- Boss cards: ability names are highlighted with their icon and show the game's tooltip on hover.
- Dungeon data checked against every hotfix since 12.1.0 (to October 6): Kings' Rest's Risen Hexer now casts Shadow Bolt (its slow is marked unconfirmed until checked in game); Envenom is credited to the High Evolutionist; Toxic Spew to the Potatoad Matriarch; Rav'i's Regurgitate asks for a Disease dispel (on Rav'i's card too); Ascendant's alternatives match the Season 2 guide.
- Tooltips no longer call root and snare effects "Magic debuff".
- Faster: the Composition and Dungeon tabs redraw several times faster, the boss window no longer re-runs the plan when you page or resize, and unchanged roster or applicant updates no longer redraw the windows.
- `/ens verify season`: the game's dungeon pool, bosses, ability spell IDs and affixes in one block (for updates). `/ens verify` now checks every game event the addon uses.
- Applicant ratings weigh experience: each applicant's best run of the listed dungeon against your key level (10% of the score up to +5, 20% to +9, 30% from +10). Sorting by Fit uses it, with ties going to the higher M+ rating.
- "What we need": a short line for your listing's description (open roles and missing needs), from the Applicants tab, the Group Finder panel and the Plan tab.
- Host coaching: "Fills your only gap" headlines, and at low keys a note when a less experienced applicant fits well.
- A short first-run tour (`/ens tour`, or Settings > General).
- The Dungeon tab, Settings > Data and bug reports show how current the data is.
- Pull-by-pull assignments from your Mythic Dungeon Tools route: the Plan tab lists each pull's kicks and dispels, and the boss window shows the pull you're on and how many assignments the next one has for you. Follows imported and shared routes. Settings > Boss cards to turn it off.
- Shorter text: no repeated "nobody has it" lines, short need names in lists, one line per kick or dispel assignment (abilities and cooldowns in its tooltip), a one-line CC summary, and needs nobody brings merged into one line.

- Tabs follow the three questions: **Composition** (who to bring: the old Builder and Live in one tab, switching automatically between your party and the planner, with a manual switch), **Applicants**, **Dungeon** (what to know), **Plan** (who handles what), History, Settings. Saved comps moved into a Saved menu beside Save; the grid view is gone.
- One set of words: needs, gaps and assignments (Readiness is now Needs).
- While you host, your best-fit applicants show under the Composition slots with Invite; click one to preview them in your group (Needs marks what changes). "List view" switches back; the Applicants tab keeps compare, filters and the full breakdown.
- The Dungeon tab is a walkthrough in the order you meet things: trash sections and bosses with what happens there, following your Mythic Dungeon Tools route when you have one (the guides' order otherwise), filtered by role.
- Bloodlust timing: a default per dungeon you can change (move it, add a note, add or remove one), shown on the Plan and Dungeon tabs, in the boss window and in the assignments post.
- Change who takes a kick or dispel: click an assignment line on the Plan tab. Lasts the session; "Reset all assignments to automatic" undoes it.
- A line for your Sign Up note when you apply to a group: your spec, rating, best run in that dungeon and what you'd bring, to copy into the note.

## 1.0.0
- First release for Midnight Season 2 (12.1).
- Boss cards: a short, role-split card for all 28 Season 2 bosses, a pop-up boss window that follows your progress through the dungeon (resizable, own text size, your plan jobs highlighted), editable cards, and one-click posting to chat. `/ens boss` and Settings > Boss cards.
- `/ens report` (also Settings > Data): a copyable bug report with version, setup, changed settings, other addons and the addon's recent Lua errors.
