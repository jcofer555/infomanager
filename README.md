# InfoManager

By **jcofer555**.

An Ashita v4 addon for HorizonXI. It keeps a record of every character you log in on and shows it in one **Character Info** window. It also adds a small gil and items panel and an EXP bar at the bottom of the screen.

## Install

1. Copy this whole repo into `addons\infomanager\`, so you have `addons\infomanager\infomanager.lua`, the `im_*.lua` module files, the `*_data.lua` files, `slips.lua`, `exp_camps.lua`, `aggro_mobs.lua`, `log_guides.lua`, `atlist.lua`, `events_known.lua`, `events_at.lua` and the `metrics\` and `tools\` folders side by side.
2. Optional: put `log_names.lua` next to it, or in `config\addons\infomanager\`. It holds the quest and mission names shown on the Quests and Missions tabs.
3. In game, type `/addon load infomanager`.

Later versions can be installed from inside the game: see [Updating the addon](#updating-the-addon).

## The Character Info window

The window starts hidden. Type `/info`, or click **Main** on the Show / Hide bar, to open it.

Use the **Character** box at the top to pick which saved character to look at. At the right edge of the same row are the InfoManager version you are running, **Check now** and **Update** (see [Updating the addon](#updating-the-addon)); in a narrow window they move to a row of their own. Total gil across all your characters is shown under the job line. In the Jobs, Skills and Warps tabs you can click a column header to sort by it (click again to reverse). Under that, on every tab, are the Aggro warning tint and Always on top checkboxes, and your job, level, EXP, TNL and EXP boost.

| Tab | What it shows |
|---|---|
| Status | **Copy equipped gear** (at the top) copies what you are wearing for pasting into Notepad and saves it as a text file. Stats and resistances, plus details from `/checkparam` and a **hit rates** column: your melee and ranged hit and crit rates against the last monster you attacked and for the session, and how many of its attacks you avoided. **Share to chat** (at the bottom) sends any of Stats, Details, Resistances and Last mob (the hit rates column) to Say, Tell, Party, Linkshell, Linkshell2, Shout or Yell: one click sends it once, split into lines 2 seconds apart |
| Jobs | The level of every job, in alphabetical order. **Share** says your jobs and levels (highest first) in a channel you pick |
| Skills | Combat, Magic and Crafting skills in one tab, each in a section you can open or close, with the job they were captured on. Levels show decimals (like 6.1) counted from your skill-up messages (~ means the starting decimal was a guess until the next level). Combat and Magic have a **Highest** column: the best level seen on any job or level sync, gold when it's above your current level (hover for the job). Crafting lists HorizonXI's Clamming skill too. All three have a **Per hour** column: tick a skill to count its skill-ups per hour (counts restart when the addon reloads). The row under the mouse is highlighted |
| Rank | Nation rank and fame. Type a fame level you already know; talking to the fame NPC or a fame achievement line in chat ("Achieve a fame level of 9 with the Tenshodo") replaces it |
| Currencies | Every currency from the game's Currencies and Currencies 2 menus that isn't 0 (or all of them), with gil first |
| Resets | Countdowns for Test Your Mite, Pulling the Strings, Pulling the Plug, Eco Warrior (with the nation rotation) and Highwind, recorded automatically (key items, chat lines, imports, or the slash commands). Each entry has a **Clear** button in case one got added by mistake. Below it is a Highwind table per airship (Clear button, 4 hour respawn, next Jeuno departure). Once all three nations are done, the next one you record, even the last one you did, starts a new rotation. Each nation in the Eco Warrior list has a **Yell LFP** button: click it and pick **Summoner**, **Puller** or **Summoner or Puller**, and it yells `{Summoner} {Looking for Party} Eco {<nation>} {/tell}`, `{Fisherman} {Looking for Party} ...` (puller) or `{Summoner} or {Fisherman} {Looking for Party} ...` (the `{}` parts, the nation too, as auto-translate). **Getting the reward key item** records that nation as done right away (like `/ecobastok now`): Indigested Stalagmite = San d'Oria, Indigested Meat = Windurst, Indigested Ore = Bastok. **Talking to Eeko-Weeko** in Windurst updates it on its own: when she says she heard your name "from the direction of" some consulates, those nations are marked done (and the Eco timer starts if it wasn't running). **Highwind from Discord:** the Highwind TOD Bot in the HorizonXI Highwind Discord (#highwind-todos) posts each airship's last kill. Select its `/tod` reply in Discord, press Ctrl+C, and click **Import from clipboard** under the Highwind table (or use the **Paste box**). To skip the click, type `/hwwatch` in game (or click **Start clipboard helper** in Settings > **Helpers**, or tick **Start it with the addon** there): it starts `tools\highwind_import.ps1` hidden, and it stops by itself when the game closes or on `/hwwatch` again. You can also run `tools\highwind_import.bat` yourself. The helper watches your clipboard and hands any copied bot reply to InfoManager, which imports it within a few seconds. It only reads your clipboard and never signs in to Discord. A time with no date counts as the most recent time it was that clock time, so copy a fresh `/tod` reply. Discord's **Copy Text** form (with `<t:...>` times) works too and gives exact dates. Once 4 hours have passed with no newer kill reported, the airship shows **Unknown** (the TOD Bot's ¯\\_(ツ)_/¯: it can spawn any time, or may already be up). Kill times are kept exactly as reported. **Seeing "<name> defeats the Highwind." in chat** records Highwind as done (like `/highwind`) and, on one of the four airships, that airship's kill time. Each airship's countdown is also a timer on the **Timers** tab (and its on-screen list). **Sharing in game:** each airship with a kill time has a **Share** button that pops up where to send it (party, linkshell, linkshell 2, say, shout, yell, or a tell to a name you type): `HW {Kazham} available in 1h 20m` or `in 34m`, or `available now`, with the airship as auto-translate. **Share all in chat** sends one line with every airship that has a time (soonest first: `HW {Bastok} available in 1h 20m, {Kazham} available now`) to the channel you pick next to it (party, linkshell, linkshell 2, say, shout, yell or a tell). Also `/hwshare`. Resets are also kept in their own file (`resets.lua`), so they survive reloads and a rebuilt character entry |
| Warps | Gate crystals (Teleport spells) and outpost warps, each with an **Owned** checkbox and All / None buttons. Click anywhere on a row to tick or untick it (rank 3 is needed to use outpost warps from Jeuno). They also tick themselves: a gate crystal when you have its key item; an outpost when you deliver its supplies (the supplies key item goes away in that outpost's zone) or when the outpost teleporter lists it as usable; and talking to a gate guard of your nation sets the whole outpost list from the game |
| Key Items | Temporary and permanent key items, with a search box. Gift tokens count as temporary. **Have it** marks a key item you own that the server list doesn't show yet |
| Quests | Every quest by area with its walkthrough next to the list. Completed quests are green, the ones you are on are orange. Pick an area or **All**, filter by status, search, or **Mark done** by hand (see [Walkthroughs and key items](#walkthroughs-and-key-items)) |
| Missions | Every mission in order with its full walkthrough: San d'Oria, Bastok, Windurst, Rise of the Zilart, Chains of Promathia and Treasures of Aht Urhgan. Completed missions are green, the one you are on is orange. Pick one line or **All**, filter by status, search, or **Mark done** by hand (see [Walkthroughs and key items](#walkthroughs-and-key-items)) |
| Items > Owned | Searches the bags of every saved character, like the Find addon (storage slips included, and seals and other items an NPC stores for you as **Stored (NPC)**, as of the last time that character opened the game's Currencies menus), with job, equipment slot, item level and bag filters. Each kind of location has its own color |
| History | Gil, EXP, Item, Chat, Parties, Combat and Abilities history in one tab, picked with a dropdown (see below). **Chat** keeps your say, tell, party, linkshell, linkshell 2, shout and yell lines (yours and other players', 5000 per character) and the game's **System** lines (area names, items found and lots, trades, server messages, errors, conquest updates and so on) and what **NPC**s say (3000 of each per character; not combat, EXP, skill-ups or emotes), saved only on your PC in `chat_history.lua`, searchable by name or words and filterable by character, channel and date |
| Items > Lookup | Look up any item (details, jobs with yours in green, how many you and your other characters own) or any ability, spell or weapon skill (see below) |
| Trials | Weapon skill quest points for each "of Trials" weapon (1 per weapon skill, +1 / +2 / +4 for level 1 / 2 / 3 skillchains, 300 needed), the Blade of Darkness count (100 kills with Chaosbringer), and the 18 **Unlocking a Myth** quests for the mythic weapon skills. Those need a different amount depending on the **Runic Disc floor** you set there (16000 at floor 0, down to 580 at floor 95 and 250 with a Runic Key); it also updates itself when the game records a floor on your disc. The wiki says these quests are not on HorizonXI yet. A trial turns green and shows **[Done]** once it reaches its points, its quest shows as completed in your log, or you tick **Done**, and it stays done even if the points are reset. While a trial weapon is equipped, a small window on screen shows its count; hold Shift and drag to move it, or turn it off at the top of the tab |
| Battlefields | Every BCNM and KSNM from the wiki: zone, level cap, members, time, orb and rewards with drop rates. Search by name, zone or **an item it drops**, and show only ones with rewards you own |
| HAAP | Each HAAP NPC's items, whether your rank, mission or quest progress makes you eligible, and your HAAP points (from chat, or typed in) |
| Lists > Friends | Friends list (the blacklist has its own **Blacklist** subtab: add a name or your target, **Unblacklist** or **Make friend** on each row, the auto-reply option and the log; the Friends subtab keeps **Blacklist** / **Unblacklist** buttons for the name you type). A **Zone** column shows where each friend is when they're in your party or alliance or near you (green), otherwise the last zone you saw them in and when. The game doesn't tell addons where other players are beyond that. Tell / Invite / Remove buttons, Add to event (adds them to the event open on the Events tab). Tells and invites to or from blacklisted players are blocked, and their party invites are declined. **Tell them they are blacklisted** (off by default) sends your message back when a blacklisted person sends you a tell, at most once every 30 minutes per person. A friend row's **Blacklist** button moves them straight to the blacklist; anyone on the blacklist is never also on the friends list. **Blocked tells and declined invites** (under the blacklist) logs what was stopped: when, who, whether it was a tell or a party invite, and the message (newest first, last 200) |
| Timers | Your own named countdowns, as many as you like: hours / minutes / seconds or a quick preset, a note, Start / Pause / Resume / Restart / Stop / Edit / Delete, repeat when done, **Once every Vana'diel day** (goes off each game day at the game hour you pick). Reminders set to **Also use as a timer** (Reminders > Items or Effects) are listed here too. Each timer shows a bar with the time left; Edit, Stop, Move and Delete are under its **...** button, and **New timer** and **On-screen timers** fold away below the list. Highwind's can-spawn countdowns show up here too if you tick **Make timers from the spawn times** under Highwind on the Resets tab (off by default). **Show running timers on screen** (On-screen timers) puts a small window with every running timer (soonest first, paused ones optional) anywhere you Shift + drag it; Show or hide it with the Timers button on the Show / Hide bar. Every timer (Highwind and reminder ones too) has its own **Options** button: a message in chat when it ends, whether it shows in the on-screen list, a screen flash and/or a beep: number of flashes, seconds per flash, color, volume and number of beeps, with a Test button. They keep counting while the game is closed, and are shared by all your characters |
| Synthesis | Every crafting and desynthesis recipe on the HorizonXI wiki. Filter by name or ingredient, craft, crystal, level range, **Within my skill** and **I have the ingredients**, then click recipes in the dropdown to add them to your list (click again to take one off; hover for the ingredients, HQ results and guild skill needed). Your list shows how many you can make now, and its own **Synthesis window** shows it on screen (see below). Recipes the wiki marks as upcoming say **not out yet**. Synergy, and recipes the wiki tags as out of era, are left out |
| Character Check | Look up any player on [horizonxi.com/players](https://horizonxi.com/players): online or not, jobs, rank, linkshell, search comment, worn gear and bazaar (see [Character Check tab](#character-check-tab)) |
| Bindings | Your own shortcuts: a controller button or key pressed 1 to 5 times quickly (with an optional hold), running a command or showing / hiding a window; Mouse & quick logout options at the bottom (see Bindings tab below) |
| Lists > To-Do | The **Lists** tab holds To-Do, Friends and Blacklist. To-Do: your own to-do lists, as many as you like (shared by all your characters): add a line, tick it off, double-click to edit, and use **...** to move it up or down, move it to another list or delete it. Lines that name something the addon knows are linked: an item (`Silent Oil`, `12 Silent Oil` or `Silent Oil x12`) shows how many you have (and of how many you want) with a **Find** button that opens Items > Owned on it; a key item shows whether you have it; `Highwind Bastok` shows that airship's countdown |
| Delivery Box | Counts the items you pick as you take them out of your delivery box, by the player who sent them, with a history, a sync code to share them and an optional Discord post (see [Delivery Box tab](#delivery-box-tab)) |
| Events | Event groups: a player list with parties and invites, points, the event's info, drops and key items, a blacklist, a sync to another player and a points post to Discord (see [Events tab](#events-tab)) |
| Vana Time | Vana'diel date and time, moon phase, next full and new moon, the next 16 days, guild hours, and airship / ferry times |
| Weather | The weather forecast for any zone (normal, common and rare), or search every zone for an element |
| Guides | Crafting, fishing, clamming and equipment guides from the wiki. Items they name that you own are marked in green |
| Skillchains | Skillchain calculator: pick an opener to see every closer and the skillchain it makes. The **Skillchain** filter (Distortion, Fusion and so on) keeps only the openers and closers that make that one. Covers weapon skills and the avatars' Blood Pacts (pick **Blood Pact** as the weapon, or search an avatar's name). Level 70 Blood Pacts are left out because HorizonXI removed their skillchain properties. The ones you know are in green: for the weapons you have equipped that is the game's own list, for other weapons it goes by your main job, skill level and finished weapon skill quests |
| Exp Camps | EXP camps from the HorizonXI wiki (party, mana burn, undead/cure burn, BST burn and BST solo), with camp type, section and zone pickers, search, a level range box (like `30-35`), and an "only my level" filter |
| LFP | Builds a looking-for-party message from your jobs and sends it to the channels you pick (see below). The default template is `{Looking for Party} {jobs} send me a /tell!` (`{Looking for Party}` goes out as auto-translate) |
| Reminders | **Items** (the Items window panel settings and the item reminders) and **Effects** (Effects Reminders), see below |
| Settings | General (window options, checks, window layers, Arrange tabs), Show / Hide bar, Exp, Bags, Gil, Clock, Helpers, Aggro warning, Outpost warps, Sync settings and more (see below) |
| Metrics | A full copy of the Metrics parser (see below) |

The current character's data refreshes every 60 seconds while the window is open.

### Example images

These are **mock-ups**, not in-game screenshots: they are drawn in HTML to show the layout of each feature, with made-up names and numbers. Colors follow the Default theme; the real windows use your game's font and theme. Their HTML source is in docs/screenshots/src (node shoot.js main rank ... redraws them).

| | |
|---|---|
| ![Main window: header with the game and local time, Total gil (click to switch to the character's gil), the rows of tabs and the Status tab](docs/screenshots/example_main.png) | ![Show / Hide bar](docs/screenshots/example_bar.png) |
| ![Items tab with its Owned and Lookup subtabs](docs/screenshots/example_items.png) | ![Lists tab with To-Do, Friends and Blacklist subtabs](docs/screenshots/example_lists.png) |
| ![Settings > General > Arrange tabs: tab order, combined tabs, order inside tabs](docs/screenshots/example_arrange.png) | ![Settings > Gil: gil session and the above / below alerts](docs/screenshots/example_gil.png) |
| ![Reminders > Effects: Only tell me when it wears off, Counts as on, Ding! option, the wore-off popup and the Ding! button](docs/screenshots/example_effects.png) | ![Resets tab: Eco nations with the Yell LFP choice, ENM key items with their chat options, Highwind](docs/screenshots/example_resets.png) |
| ![Settings > Sync settings](docs/screenshots/example_sync.png) | ![Outpost warp window next to the teleporter's menu](docs/screenshots/example_outpost.png) |
| ![Clock with the map grid square and the ring compass](docs/screenshots/example_clock.png) | ![Item reminder popup and the Bags window](docs/screenshots/example_reminder.png) |
| ![Timers tab](docs/screenshots/example_timers.png) | ![Trials tab with finished trials](docs/screenshots/example_trials.png) |
| ![Rank tab: nation and rank bar, reputation bars, Settings popup and the fame NPC hover](docs/screenshots/example_rank.png) | ![History tab, Chat: each channel and speaker name in its color](docs/screenshots/example_history.png) |
| ![Warps tab: teleports and outpost warps, ticked for you from key items, supply runs and gate guards](docs/screenshots/example_warps.png) | ![Missions tab: the list on the left and the walkthrough on the right (the Quests tab looks the same)](docs/screenshots/example_missions.png) |
| ![Skillchains tab: every closer for an opener and the skillchain it makes](docs/screenshots/example_skillchains.png) | |

### Show and Hide

- **`/info`** shows the window, and typing it again hides it. The **Main** button on the Show / Hide bar does the same.
- **Hide button (top right of the window)** and **the X on the window** both hide it.
- The window's position and size are saved.

### Show / Hide bar

A small bar on screen with a button for each window: **Main**, **Metrics**, **Gil**, **Bags**, **Items**, **Cooldowns** and **Timers** (you can hide any of them, and add **Clock**, a button for any tab, or your own). Main shows or hides the Character Info window, the same as typing `/info`. Each one shows or hides its own window, and they work separately. The Timers window (the on-screen list of running timers) only appears while there is a timer to list; its button is the same switch as "Show running timers on screen" in the Timers tab. Highwind rows in it have a small **Share** button that pops up where to send it. A button reads **Hide** while its window is showing and **Show** while it's hidden. Drag the bar by its edge (or Shift + drag) to move it. Its spot is saved. All these windows and the bar use the theme picked on the Status tab. Settings > General > Windows can turn the bar off.

## Items window panel

These are two small windows drawn behind other windows: the **Gil window** (Gil, Total gil and the gil session) and the **Items window**. The Items window shows:

- Silent Oil and Prism Powder (green above 7, orange from 3 to 7, red at 2 or fewer)
- Shihei and Shinobi-Tabi (green above 20, orange from 6 to 20, red at 5 or fewer)
- Instant Warp and Instant Reraise
- Chariot Band (3 charges), Emperor Band (5 charges) and Empress Band (10 charges). A ring only shows if you own it.
- Warp Cudgel, Reraise Earring and Reraise Hairpin uses (added up across every copy you own)
- Food rows for your current main job, always at the bottom:
  - **BST:** Tuna Sushi, with the Silent Oil colors.
  - **PLD:** Ikra Gunkan, with the Silent Oil colors.
  - **WHM and SMN:** Wizard Cookie, with the Shihei colors.
  - **NIN:** Meat Jerky and Selbina Milk, with the Silent Oil colors, and Garlic Cracker, with the Shihei colors.

**Synthesis window:** the recipes you added on the Synthesis tab, each with how many you can make and, for the crystal and every ingredient, how many are in your inventory out of how many one synth takes (green = enough, orange = enough counting your other bags, red = short). It turns on when you add your first recipe, and only appears while there is a recipe to list (with **Only what I can make now** on, that means one you have the ingredients for). Show or hide it with the **Synthesis** button on the Show / Hide bar, a Bindings shortcut, or `/info synth`; Shift + drag to move it (saved per character); its layer and text size are set like every other window's.

**Recipe finder:** opens beside the game's own synthesis menu when you open it, and closes with it. It lists the recipes that use the items you put in (and the crystal), with what you have and still need, and narrows down with every item you add. The same filters as the Synthesis tab are at the top, and **Add an item you have** picks items by hand. **+** puts a recipe in your Synthesis window. Drag it anywhere and pull its edges to size it. The game doesn't document where that menu keeps its items, so the addon learns it from the first synth you make with 2 or more items; until then add them by hand. **Learn the synthesis menu again** on the Synthesis tab starts that over. Open it yourself with the button on the Synthesis tab, `/info recipes`, a Bindings shortcut, or its button on the Show / Hide bar (add it under Settings > Show / Hide bar). It only shows recipes: it never puts items in or starts a synth.

**Cooldowns window:** the recast countdowns of your Chariot / Emperor / Empress Band, Warp Cudgel and Reraise Earring / Hairpin have their own small window (a row only while it counts down). Show or hide it with the **Cooldowns** button on the Show / Hide bar, a Bindings shortcut, or `/info cooldowns`; Shift + drag to move it (saved per character).

**Controls:**

- Gil is green at 20,000 or more and red below that (Gil and Total gil each on its own).
- **Show / Hide:** use the Gil and Items buttons on the Show / Hide bar.
- **Shift + drag the Gil or Items window** to move it. Each has its own saved spot. Their bottom edge stays where you put it, so rows coming and going grow or shrink them upward (the Bags and Cooldowns windows work the same way). To make one grow downward instead, set its **Grow direction** to Down in Settings > General > Windows.
- Both have a faint grey background so the text is easy to read. With a theme picked, they use the theme's colors.
- **Gil session:** under Total gil, the gil gained (or lost) this session and gil per hour, like XIUI. Settings > Gil turns it on or off, keeps it across reloads or not, and resets it (`/imgil reset`).
- **Bags window:** its own window showing how full each bag you pick is, colored by how full it is (warning and danger percentages and colors are set in Settings > Bags). Shift + drag it anywhere; its spot is saved. Show or hide it with the Bags button on the Show / Hide bar. **Order in the Bags window** (Settings > Bags) moves bags up or down, and **Grow direction** there picks whether the window grows up or down.
- **Reminder dots:** each item row has a dot on the right. Reminders are saved per character, so each one can have its own. Click it to turn on a reminder: when you have none of that item outside town, a popup says so. The popup can **Snooze** (5 minutes to 2 hours, or minutes you type), hide until you zone, until the addon reloads, or turn the reminder off. In Reminders > Items you choose whether the popup stays open until you answer it or closes itself after a set time. Click a reminder's name there for its own options: a **name to show** instead of the item's, which jobs it is for (the same jobs as its panel row, every job, or jobs you pick, main or sub), remind at N or fewer left, time without it before the first reminder, remind again every N minutes or seconds, whether zoning restarts the count, remind in town too, popup / chat message / flash / sound, and **Also use as a timer** (every N minutes or seconds, or once every Vana'diel day; it shows on the Timers tab with its own options). Warp counts Instant Warp, a Warp Cudgel, or Black Mage (main or sub) level 17+ with the Warp spell.


### Items window panel settings

Open **Reminders > Items** (the **Items window panel** section; or type `/info item options`, which opens it directly) to choose what shows under Gil and Total gil. **Show the gil panel** (on Settings > Gil) turns the whole panel on or off. Every row has the same options, built-in or added by you:

- turn each item row on or off, and hide it when you have none;
- pick the main jobs it shows for (none picked = every job), and the sub jobs that can actually use it (Shihei and Shinobi-Tabi: NIN). Those sub jobs count only with **Also show rows my sub job can use** on;
- set the counts where the text changes color (low / middle / high) and the three colors;
- set the text size for one row (the Gil, Items and Cooldowns windows each have their own size on Settings > Show / Hide bar);
- **Show out of:** the number after the slash, like Tales: 0/1. Items you can only carry one of show out of 1 on their own; 0 shows just the count;
- tick **Food** to list the row at the bottom with the other food;
- give any row your own name (**Name to show**); the panel, reminder popup, chat and timer use it;
- add any item by its in-game name or its full name ("Tales of the Wandering Heroes" finds the item the game calls "Wandering Tale"). If there is no such item it offers the closest ones. Settings are saved in `tally_items.lua`.

## Bottom bar

The bottom bar shows your job, EXP, EXP/hr and TNL. While an EXP boost buff is on, it also shows how much boost you have left.

- **Drag the bar** to move it.
- **Drag its lower right corner** to resize it.
- **Settings > Exp** has its options: show it or not, lock it in place, which parts it shows (job and level, XP, percent, XP per hour, TNL, the progress bar, Exp Buff), text size, width, height, background and your own colors.

## Commands

| Command | What it does |
|---|---|
| `/info` | Shows or hides the Character Info window |
| `/find [text]` | Opens the window on the Items tab and searches for the text you typed |
| `/info gil` | Shows or hides the Gil window |
| `/info gil pos <x> <y>` | Moves the Gil window |
| `/info item options` | Opens Reminders > Items (which rows the panel shows, colors, sizes) |
| `/imgil reset` | Starts a new gil session on the panel |
| `/clock` | Shows or hides the Vana'diel clock |
| `/hwwatch` | Starts or stops the hidden Highwind clipboard helper (imports a copied Highwind TOD Bot reply) |
| `/hwshare [p\|l\|l2\|s\|sh\|yell\|t name]` | Says each airship's Highwind time in chat (`HW {Bastok} available in 1h 20m`, or `timer unknown` when there is no current kill time) (in the channel picked on the Resets tab, or the one you type) |
| `/friendshare` | Starts or stops the hidden friend location helper (see Sharing locations with friends) |
| `/lookup <name>` | Opens the Lookup tab and searches items for the name |
| `/charcheck [name]` | Opens the Character Check tab and looks the player up (your target when you leave the name out) |
| `/gearcopy` | Copies the gear you are wearing, slot by slot, so you can paste it into Notepad, and saves it as a text file (same as **Copy equipped gear** on the Status tab) |
| `/dbt` | Opens the Delivery Box tab. `/dbt help` lists the rest: `add` / `remove "Item Name"`, `list`, `export`, `import <file>`, `upload`, `webhook <url>`, `auto on\|off` and `reset` |
| `/et` | Opens the Events tab, or hides the window when you are already on it. `/et help` lists the rest: `show`, `hide`, `add <name>`, `delay <seconds>`, `upload` (points) and `at <Tab phrase>` |
| `/info update check` | Looks on GitHub for newer versions (see [Updating the addon](#updating-the-addon)) |
| `/info update [version]` | After a check found newer versions: installs the picked one, or the one you type |
| `/info aggro` | Lists monsters within 25 yalms and why each one does or doesn't trigger the aggro tint |
| `/info clamming <value>` | Sets your clamming skill by hand (it is also picked up from skill-up messages) |
| `/info bar` | Shows or hides the bottom bar |
| `/info bar width <n>` / `/info bar pos <x> <y>` / `/info bar reset` | Sizes, places or resets the bottom bar |
| `/info exp <tales\|chariot\|empress\|emperor\|anniversary> <amount left>` | Sets the EXP boost tracker by hand |
| `/info exp clear` | Clears the EXP boost tracker |
| `/crystal <holla\|dem\|mea\|altep\|yhoat\|vahzl\|all>` | Marks a gate crystal as owned, or unmarks it |
| `/outpost <region>` (or `all`) | Marks an outpost warp as owned, or unmarks it. Example: `/outpost ronfaure` |
| `/testyourmite`, `/pullingthestrings`, `/pullingtheplug`, `/highwind` | Starts that event's reset timer now. Add `reset` to clear it. |
| `/ecobastok`, `/ecosandoria`, `/ecowindurst` | Records an Eco Warrior run for that nation. Add `now` to record it even while it's on cooldown, or `reset` to clear it. `/eco reset` makes the top line available again. |
| `/info chariot` (or `/info charges`) | Prints the raw data from your rings and charged items, for troubleshooting |
| `/info ki`, `/info ki dump`, `/info log`, `/info dump`, `/info find <number>` | Troubleshooting commands for key items, the quest and mission log, and currencies |

**Notes:**

- `/find` is handled by this addon. If the Find addon is also loaded, its own `/find` command won't run.
- `/checkparam` output is saved for the Status tab. Opening the window runs `/checkparam` for you, and those chat lines are hidden.

## Metrics tab

The Metrics tab runs the Metrics addon by Metra inside this window. You get its Parse, Focus, Battle Log, XP, Loot, Report and Settings tabs. Its settings window opens as its own separate window.

**Setup:**

1. Nothing to install: the Metrics code ships with InfoManager in `addons\infomanager\metrics\` (Metra's Metrics, BSD licensed; see `metrics\LICENSE.txt`). The separate Metrics addon isn't needed and can be deleted.
2. If the separate Metrics addon is still installed, don't load it (`/addon unload metrics`). Otherwise Metrics runs twice.
3. Set up your Metrics settings again from the Settings tab. This copy saves its settings under infomanager's settings folder. Exports still go to `config\Metrics\`.

Metrics commands such as `/met reset` and `/met nano` still work. If the tab shows an error, copy its text so it can be fixed.

**Damage over time:** the checkbox at the top of the Metrics tab (on by default) adds Dia, Diaga, Bio and Foe Requiem tick damage to the caster's damage, listed as "Dia II (ticks)" and so on under DoTs. The game never shows DoT ticks, so they're estimated the way HorizonXI's server applies them: one tick every 3 seconds for the spell's duration while the monster is alive (Dia 1 and Dia II 2 per tick, Bio from the caster's dark magic skill, Foe Requiem I to VI 1 to 6 per tick; gear bonuses can't be seen). Dia and Bio replace each other on a monster.

## Walkthroughs and key items

- In the **Quests** and **Missions** tabs, click a quest or mission to read its walkthrough next to the list: start NPC, requirements, rewards and the steps, taken from the HorizonXI wiki (`log_guides.lua`, text under CC BY-SA 4.0). Any key items the page names are listed with **[You have it]** or **[Not owned]** (rewards are marked).
- The steps are a checklist. While you are on a quest or mission, a step turns green and gets its tick as you do it, and the next one is orange. The game only tells the addon about the quest log, so the rest is worked out from your key items, the items in your bags, the zone you are in, who you talk or trade to and what your party defeats. A step nothing can be seen of (waiting, a choice in a menu) is ticked when a later one is. **Click a box** to tick a step and the ones above it, or to untick one; **Clear** unticks them all. Quests you were already on when you installed this start with only the first steps ticked. Finished quests and missions are all green. Ticks are saved per character (`quest_steps.lua`).
- The **Missions** tab is laid out as a guide: under **Nation / Area** pick San d'Oria, Bastok, Windurst, Rise of the Zilart, Chains of Promathia or Treasures of Aht Urhgan and read its missions start to finish, or **All** to list every line. It opens on your own nation and the mission you are on (**Show it** goes back there); **How these missions work** covers how to start and the rewards. Zilart and Promathia end with their epilogue quests, and Aht Urhgan starts with the Boarding Permit quest. The search looks in mission names and steps. For Promathia 5-3 (Three Paths) it lists the steps of each path and ticks the ones you have done, from the game's mission log. **Mark done** at the top of a page marks a mission completed by hand until the log shows it.
- The **Status** filter in Quests and Missions has **Not started**: everything with a HorizonXI wiki page that isn't in your log yet.
- The **Key Items** tab has a checkbox to also list key items you don't have (every key item in the game, plus the ones quests and missions name). Conquest "... supplies" key items and the clamming kit count as temporary.
- There is one Walkthrough window and one Key item window; opening another quest or key item shows it in the same window. Both can be resized by dragging an edge or the bottom-right corner.
- In the **Key Items** tab, double-click a key item to see every quest and mission that names it, with Completed / Current / Not started. Click one to jump to it in the Quests or Missions tab (it's highlighted and its walkthrough opens).

## Bindings tab

Your own shortcuts. Click **Record a button or key** and press it (hold another button or key first for a combination like *Hold LB + A*), pick how many quick presses (1 to 5), then choose what it does: **run a command** (any slash command; several separated by `;`) or **show / hide a window** (Character Info, Metrics, Gil, Bags, Items, Timers, Clock). Works with Xbox controllers (XInput or DirectInput) and the keyboard. Presses still reach the game, so pick ones the game and xmacro don't need; the tab warns when a pattern clashes with a built-in one (B x3, X x3, Esc x3, LB / RB x3, Ctrl / Alt x3) or with xmacro's LB / RB. Buttons that also move around menus (D-pad, A, B; arrow keys, Enter, Esc) don't count on their own while a game menu is open, nor do the D-pad, A and B while xmacro's editor is open, so scrolling doesn't set off a binding; with another button held they always count. Keyboard bindings don't fire while you're typing in chat. **Test** runs one, **Edit** loads it into the form below to change its button, presses, command or name (**Save changes** keeps it, **Cancel edit** leaves it as it was), **Delete** removes it, and **Max time between presses** sets how quick the presses must be. Saved for all characters in `binds.lua`.

## Resets from key items

**Test Your Mite**, **Pulling the Strings** and **Pulling the Plug** read your key items (from the list the server sends when you zone): the Resets tab shows each as **ready** when you hold its entry key item (Astral Covenant, Shaft Gate Operating Dial, Censer of Acrimony). If you hold a **Florid Stone** but not the Astral Covenant, it reminds you in chat and on the Resets tab to trade it to Ghebi Damomohe in Lower Jeuno (I-7). The fight is recorded as done (same as `/testyourmite` etc.) when chat says its boss was defeated (Pasuk, Fantoccini, Memory Receptacle) or when the key item gets used up (switching characters doesn't count). Click an ENM there to list it as available in the table above (for one you cleared by mistake; the row says *added by hand*). The two chat message options ("recorded as done" and the Florid Stone reminder) sit right under that line.

## Lists tab

Make lists of things to do. Lines that name an item show how many you have (and `/N` for how many you want) with a **Find** button; lines that name a key item show have / missing; `Highwind <airship>` lines show its countdown.

## Delivery Box tab

The dboxtracker addon as a tab. It counts the items you choose as you take them out of your delivery box, by the player who sent them, separately for each of your characters. It only reads what the server already sends when you use the delivery box, and it always shows the character you are on.

- **By sender:** each player with what they sent. The buttons on a row are **-** and **+** (change the count by 1), **>>** (share the row in chat) and **x** (delete the row). **Manual entry** adds or removes any count.
- **Tracked items:** the items to count. Nothing is counted until you add an item here or with `/dbt add "Item Name"`.
- **Sync:** export your list as a code or file for another player, or import theirs. The codes also work with the separate dboxtracker addon. Files go in `dbox_exports` and `dbox_imports` in `config\addons\infomanager\`.
- **History:** the last 200 pickups and changes.
- **Discord:** paste a webhook URL to post the totals to a channel, by itself after each pickup or with **Upload now**. The webhook is never part of Settings > Sync settings.

**Coming from dboxtracker:** the tab keeps its own counts and doesn't copy the ones dboxtracker saved. Unload dboxtracker (`/addon unload dboxtracker`) so it doesn't count too. If both are running, the tab holds back its automatic Discord uploads and says so. Hiding the tab stops its counting.

## Events tab

The eventtracker addon as a tab, without its delivery box part (that is the Delivery Box tab). Each character has its own events. Create one by typing a name, then click it to open it.

- **Players:** add names by hand, from your target, your party or the game's Search Results window (it reads the names off the screen, so the Character Info window steps aside for a moment). Split them into 1 to 3 parties, mark the leaders, and invite with a delay between invites.
- **Points:** give or take points for the players you tick, and share the list in chat.
- **Info, Drops and Key Items:** known events come with their details, drop list and key items from the HorizonXI wiki. "Name obtains" lines in chat are recorded for the event's players.
- **Sorting:** click a column header (Event, Player, Points, Party, Lead, Item, Rate, a key item...) to sort that table, again to reverse. It only changes what you see, not the saved order, and a row stays where it is while the mouse is over the table. **Sort by points** on the Points tab is a shortcut for highest first.
- **Blacklist:** one list for all this character's events, separate from Lists > Blacklist.
- **Sync:** sends an event to another player through /tell lines that both sides hide. It also works with the separate eventtracker addon (1.18 or newer).
- **Discord:** posts the points to your webhook. The webhook and bot token are never part of Settings > Sync settings.

**Coming from eventtracker:** the tab keeps its own events and doesn't read the ones eventtracker saved. Unload eventtracker (`/addon unload eventtracker`), or both answer `/et` and both handle syncs. Hiding the tab stops its invites, drop recording and syncs.

## Updating the addon

Click **Check now** at the top of the Character Info window (or type `/info update check`). When there are newer versions on GitHub, a dropdown lists them with what each one changed, the newest picked. **Update** (or `/info update`) then installs the picked version in the background; until a check has found one it does nothing. Only the files that differ are downloaded, and each one is checked before anything is replaced. When it says it is done, type `/addon reload infomanager` (or click **Reload the addon**) to start using it.

- **Checking:** once you are logged in, the addon looks for a newer version by itself, at most every 6 hours, and tells you in chat. It never installs anything until you ask. Untick **Check for addon updates** in Settings > General to stop it; **Check now** looks right away.
- **Backups:** the files an update replaces are saved first in `config\addons\infomanager\update_backups\<date-time>`; the last 5 are kept. To go back, copy them over the addon folder and reload. Your settings and saved data are not touched. If you edited the addon's own files, an update replaces them too (your version is in the backup).
- **Git clones:** if the addon folder is a git clone, it is updated with git (a fast-forward of `main`) instead. It is left alone when it has your own commits or unsaved changes to the same files. Files you put back to an older version by hand are fine: they are backed up and replaced.

## Guides updates

**Wiki data updates:** guides (`guides_data.lua`), quest and mission walkthroughs (`log_guides.lua`), battles (`battles_data.lua`), weapon skills and Blood Pact skillchains (`sc_data.lua`), aggressive monsters for the aggro tint (`aggro_mobs.lua`) and synthesis recipes (`synth_data.lua`) are rebuilt from the HorizonXI wiki every Monday by a GitHub job (`tools/update_*.php` and `tools/update_synth.py`). The Guides tab's **Get the newest wiki data** button downloads them; guides refresh at once, the rest after `/addon reload infomanager`. To stop updates, untick **Update wiki data** in Settings > General > Wiki data: the addon then keeps using copies of the files you have now (in `config\addons\infomanager\data_frozen`), even when the addon itself is updated. Abilities and spells (`skills_data.lua`), EXP camps, quest names, weather, storage slips and auto-translate phrases are not rebuilt automatically.

## Color themes

The **Theme** dropdown on Settings > General recolors the Character Info window, the Show / Hide bar
and the Gil, Items and Bags windows. Choices: Default, Midnight, Crimson, Forest, Amethyst, Ocean, Gold, Slate and
Light. Your pick is saved in `window_settings.lua`.

## Effects Reminders

**Last food:** when you eat something, the line under your job and EXP (shown on every tab) says what it was and when, for each character.

Reminders > **Effects**: one list of effects to keep up. **Food** is the first entry (on by default); add anything an ability or spell puts on you (Protect, Haste, Berserk, Reraise, Signet...; type part of the name and pick it from the game's list; effects with variants like Copy Image (2) / (3) / (4+) count as one, so it only reminds when none is on). When an effect isn't on, outside town, it says so in chat (plus an optional screen flash and/or beep). Each entry has the same options, in minutes or seconds (pick per entry, for short effects like Copy Image): time without it before the first reminder, remind again every N minutes (0 = once), warn N minutes before it wears off, whether zoning restarts the count, and whether to remind in town too. Each can be ticked off or removed. **Only tell me when it wears off** says "<effect> just wore off." the moment it goes away and nothing else (no "is not on" reminders; the wait / remind-again sliders are hidden). **Tell me the moment it drops** says so right away (e.g. when all your Copy Image shadows are taken at once) instead of waiting for the first reminder. **When it wears off, offer a "Tell party" button** (off by default) pops up a small window with a **Tell party** button ("Protect wore off." in /p); nothing is said unless you click it or press a Bindings shortcut set to *Send the wore-off party message*, so it stays within HorizonXI's no-automation rule. **Show the Tell party popup now** shows a preview (its button sends nothing); drag the popup where you want it and it opens there from then on (**Put the popup back** resets it). **Seconds the popup stays** sets how long it is on screen (30 normally, 0 = until you click it). Each entry (Food too) lists the **spells and effects that count** as it being on: **Remove** any, or type a name to add more (spell names work too, like Protect III or Utsusemi). Any one of them keeps the reminder quiet. Every number in the addon is one box with **-** and **+** on either side: drag it, or click the number to type one (Enter or a click elsewhere sets it).

**Also use as a timer** (each entry): on top of its normal reminder, the entry goes off again and again on a set time, whether the effect is on or not: either every N minutes / seconds, or **once every Vana'diel day** (57 min 36 s of real time) at the game hour you pick. **Add as a timer** makes one with any name that is only a timer. Its countdown shows on the Timers tab and in the on-screen timers, and it has its own chat message / flash / sound options, separate from the entry's normal reminder.

**Ding!** (Settings > Exp, on by default): when you attain a new level, a button shows for 10 seconds (**seconds it stays** changes that, 0 = until you click it); clicking it says "Ding!" with your job and level (like "Ding! WAR70/NIN35") in linkshell, then in linkshell 2 two seconds later. The level is always your true one, even while level synced. Nothing is said unless you click it. **Test** shows it without sending.

## Aggro warning tint

Turn it on with the **Aggro warning tint** checkbox above the tabs (it's off by default and the setting is saved). While it's on:

- the screen gets a **light blue** tint when you're within 13 yalms of an **aggressive** monster that can aggro you by **sound**, and
- a **light red** tint when you're within 20 yalms of an **aggressive** one that can aggro you by **sight** and is facing you (both at once shows both).

It only counts monsters that would aggro you: ones the wiki marks aggressive (A) that aren't Too Weak for your level (everything counts while you're resting) and aren't already claimed. Sneak cancels the blue tint and Invisible the red one, except for true-hearing / true-sight monsters. The monster data (`aggro_mobs.lua`) is built from the HorizonXI wiki bestiary and only lists monsters marked aggressive there (a spot check of 49 zone entries against the wiki all matched). For sight, the monster has to be facing you (you're within 45 degrees of where it looks) and there can't be a closed door right between you. The door check is approximate, because the game only gives the spot a door is at. Sound warnings ignore both, so a monster with sight and sound still gives the blue tint from behind. Walls aren't checked, so treat it as a heads-up.

It turns off while you're on a chocobo and comes back when the chocobo has 1 minute left, and it ignores monsters more than 8 yalms above or below you (other floors) and other players, and monsters that are asleep (Sleep, Lullaby and the like, until they take damage or wake up). The **...** button next to the checkbox changes both.

**Always on top** sits right under it on every tab (same setting as Settings > General > Always on top).

## LFP tab

The LFP (looking for party) tab helps you advertise for a party:

1. Tick the jobs to list. Only jobs you've unlocked are shown, in alphabetical order, with their real levels. To add jobs from your other characters, tick them under **Also include jobs from**: each one gets its own row of jobs (levels from its last `/info` save), and everything ticked goes into `{jobs}`, highest level first (same level: alphabetical). The message still goes out from the character you're logged in as, and saved sets remember the other characters' jobs too.
2. Pick a message from the template list, or type your own. You can manage the list too: **Add as template** adds the text in the box, **Save changes to template** overwrites the picked template with it, **Remove template** deletes the picked one, and **Reset templates** brings back the defaults. `{jobs}` becomes the jobs you ticked with their levels (for example `WAR75/NIN37`; pick a slash, space, dash, comma or spaced slash between them; the comma choice reads `NIN28 or THF16` for two jobs and `NIN28, THF16, or WAR75` for three or more with **Job separator**), and `{main}` becomes your current main job.
   **Auto-translate:** pick a category or search under the message box and click a phrase to add it as `{Phrase}` (for example `{Looking for Party}`). It's sent as the game's auto-translate phrase, the same way xmacro does it, using `atlist.lua` (every English phrase, from Windower's public resource data). Unknown `{tags}` are sent as typed.
3. Tick where to send it: Say, Party, Linkshell, Linkshell2, Shout, Yell or Tell. For Tell, type the player's name.
4. Click **Send**. It also sets your search comment (`/seacom`) to the message, unless you untick **Also set my search comment**. Each click sends the message once to each ticked channel. When several channels are ticked, the messages go out 2 seconds apart so the game doesn't drop any. Nothing repeats or sends on a timer, so it stays within HorizonXI's rules against automation.

To keep a setup, type a name and click **Save set**. Saved sets are kept per character, and each one in the list has **Send** (sends that set's message once, to its channels), **Load** and **Delete** buttons.

## History tab

Everything in History is saved on your PC (in `config\addons\infomanager`) and is there after an addon reload or a game restart. Gil, EXP, items and parties are written right after each change, chat within 10 seconds, combat within 20 seconds and abilities within 30 seconds (and all of them when the addon unloads). Each save writes a new file and keeps the previous one as `.bak`, so a crash mid-save can't wipe your history. Gil, items and party members that changed while the addon wasn't running (during a reload) are added as one row marked **While the addon was off**.

**Parties:** every player who joins or leaves your party or alliance, with the date and time, their job and level, and which party they were in (My party, Party 2 or Party 3). **Show: People** lists each player once with how many times they joined, the time spent together, last job and last seen. Filter by event, party, date or a name (saved in `party_history.lua`, 5000 per character).

**Combat:** your and your party / alliance members' (and their pets') melee rounds, ranged attacks, weapon skills, spells, abilities and items, with the target and the result (damage, hits / crits / misses, healing). Also what monsters do to you, your party / alliance and their pets (side **Enemy**): melee and ranged attacks, TP moves and spells, with the damage, misses, shadows, dodges, parries and counters, and the effects they put on you. Totals of damage dealt, damage taken and healing for what the filters show. Filter by who, side, type, target, date or search (saved in `combat_log.lua`, the newest 8000 actions per character).

**Abilities:** what Combat leaves out. A spell, item or TP move is listed as soon as it starts, and its **Outcome** then says how it ended: Finished, Interrupted, Paralyzed or Intimidated (**Not seen** when the ending was out of range or you zoned). **Result** says what it did to each target: effects gained or removed, resists, no effect, HP / MP / TP restored or drained, damage, magic bursts and skillchains. It covers you, your party / alliance and their pets (jug pet and automaton TP moves too), the monsters you fight, and other players who cast on your party. Effects wearing off are listed as type **Effect**. Melee and ranged attacks are only in Combat. Filter by who, side, type, target, date or search (saved in `ability_log.lua`, the newest 5000 rows per character).

Pick **Gil**, **EXP** or **Items** in the History dropdown.

**Items** saves a row every time the total count of an item on this character goes up or down (moving it between your own bags doesn't count): when, which item, how many, and the likely source and who, worked out like the Gil history. Items that came or went with a gil change (a shop purchase, a trade, an NPC reward) are also listed in that gil row's **Items** column.

### Gil

Each time this character's gil goes up or down, a row is saved with the date and time, the amount (green when received, red when sent), the new balance, the source, and who it was from or to when known:

| Source | From / to |
|---|---|
| Trade | The player you traded with |
| NPC shop | The shop NPC you bought from or sold to |
| NPC trade | The NPC you traded to |
| Auction House | (none) |
| Bazaar | The buyer, or the seller you bought from |
| Delivery box | (none) |
| Monster drop | The monster you just defeated |
| Quest / NPC reward, NPC | The NPC you were talking to |
| Found / reward, Other | (none; something the addon couldn't name) |

Dropdowns filter by character (or all), direction (received or sent), source, from/to name and date (today, yesterday, last 7 or 30 days, or a month), plus a text search. Received, sent and net totals for the filtered rows show above the table, and every column header sorts. Only changes made while the addon is running are recorded, starting now. Up to 3,000 rows are kept per character.

### EXP

Each EXP or limit point gain in chat ("You gain 120 experience points", including EXP chains) is saved with the date, time, amount, chain number, what it came from (the monster defeated just before, or a training regime) and your job and level at the time. EXP lost on death and level ups and downs are saved too. Dropdowns filter by character, type, source monster, job and date, plus a text search. Totals for the filtered rows show above the table, and every column header sorts. Only gains made while the addon is running are recorded, starting now. Up to 5,000 rows are kept per character.

## Lookup tab

**Items:** type part of any item's name to list matching items from the game's own data (optionally only items you own, only equipment, or only gear your job can use). Click one to see its description, level, slot, jobs (your current job in green), damage and delay, stack size, Rare / Ex, how many you own and in which bags, and how many your other characters have. **Share in chat** sends the item to party, linkshell, say, shout, yell or a tell as an auto-translate phrase, so others can open its details from the chat log. **Copy for chat** copies the item so Ctrl+V adds it, as the same kind of phrase, to the end of the chat line you are typing (pasted outside the game it is just the name). Ctrl+V also pastes ordinary text into the open chat line, even when Ashita's `keyboard.blockbindsduringinput` setting turns its own Ctrl+V bind off as you type.

**Placeholders:** every unused item in the game's data. They are all named ".", so they are listed by item number, 250 to a page, and can be searched by number. Click one to see its details or share it in chat.

**Abilities and spells:** search for any job ability, spell, song, ninjutsu, job trait, blood pact, pet command, wyvern ability or weapon skill by name. Use the **Job** dropdown to list everything one job gets (the **My job** button picks your current main job), and the **Type** dropdown to narrow to one kind (for example SMN + Blood Pact: Rage). **Only what I have now** hides anything above your current level in that job. Each row shows the job and the level it unlocks at. Weapon skills show the skill level they need instead. Click a row to see its details below the list: every job that gets it and at what level, plus the description, MP, cast and recast times, element, skillchain and Horizon changes, where the wiki has them. The data comes from the HorizonXI wiki (CC BY-SA 4.0) and is bundled in `skills_data.lua`.

## Character Check tab

Type a name (or part of one) and press Enter, or use **My target** or **Me**. Names in green are online. Click one to see what the site's player page shows: current job, nation and rank, linkshell, search comment, the level of every job, worn gear (hover an item for its details and how many you own) and what they sell in their bazaar. Anonymous players show only what the site shows for them, without jobs or rank.

The details come from horizonxi.com, so they can be a little behind the game. The site is only asked when you search, click a name or press **Refresh**, in the background, and nothing is saved.

## Settings tab

The Settings tab has these pages: **General** (at the top: the color **Theme**, Always on top and Hide overlays, **Help tooltips**, **Update wiki data** (the **?** button explains it) and **Check for addon updates**; then its own tabs: **Checks**, **Windows** and **Arrange tabs**), **Show / Hide bar**, **Exp**, Bags, **Gil**, Clock, **HP/MP ticks**, **Low MP alert**, **Login timer**, TrueFont, TrueFPS, Helpers, **Aggro warning**, **Outpost warps**, Credits and Sync settings. Reminders (Items and Effects) has its own tab on the main row. The keyboard Esc x3 and controller shortcuts are on the **Bindings** tab (Built-in shortcuts), and the ENM chat message options are on the **Resets** tab under the ENM key items.

**Show / Hide bar** (Settings > Show / Hide bar): turn the bar on or off, **Keep it in the middle at the top of the screen** (on by default; it stays centered as buttons come and go, and turning it off lets you drag the bar anywhere), pick and order its buttons, and set the **text size of each window** on its own (Character Info, Bags, Timers, Synthesis, Recipe finder, Clock, Exp Bar, Gil, Items, Cooldowns, the popups and so on). Metrics' own windows are sized in the Metrics settings.

**Tables:** the row under the mouse lights up in the addon's tables, Metrics' included. Click a column's header to sort by it (again to reverse), and drag the line between two columns to change their width. On **Battlefields**, hovering a reward shows the item; **Item tooltips** at the top turns that off.

**Currencies** lists gil and every currency with its amount, how much is stored (only for items an NPC stores for you, such as seals; points such as Imperial Standing show -) and in your bags, and its kind (**Also show the ones at 0** lists the rest). **Key Items** groups them as Temporary, Permanent and (when ticked) Not owned, with the quests and missions that name each one.

**Aggro warning** (Settings > Aggro warning): the tint on / off, **Sound distance (blue)** and **Sight distance (red)** in yalms (13 and 20 by default), **Sight: only monsters that are facing you** and **Sight: not through a closed door** (both on by default), **Off while on a chocobo** (back on with 1 minute left) and **Ignore monsters this many yalms above / below** (0 = every height). The Aggro checkbox above the tabs still turns the tint on or off.

**Gil** (Settings > Gil): **Show the gil panel**, the gil session options, plus two alerts: **Tell me when my gil goes above an amount** and **Tell me when my gil falls below an amount**. Each has its own amount, chat line (`{gil}`, and `{amount}` for the low one) and flash / sound, and tells you once each time you cross it.

In the Character Info window, click **Total gil** (under the job and EXP line) to switch it to the selected character's gil; click again to go back to the total.

The game time (with the day) and your local time are on their own row under the Character picker, on every tab. The local time follows **12 hour** and **Seconds** on Settings > Clock.

The tabs sit in rows of ten; **Tabs per row** on Settings > General > Arrange tabs changes that (1 to 40). When a row is wider than the window, its longest names are cut short; hover one for the full name.

**Arrange tabs** (Settings > General > Arrange tabs):
- **Tabs:** tick / untick each tab (and each combined tab) to show or hide it in the tab bar, and order them with Top / Up / Down / Bottom. **Rename** gives any tab (or combined tab) your own name; the list shows its original name and which combined tabs it is also in. **Open on this tab** picks the tab the window opens on (or the one you had open last). **Show every tab** and **Original tab names** undo hiding and renaming in one click. *Reset to defaults* also brings back the built-in Items and Lists combined tabs. 
- **Combined tabs:** type a name and click *Make a combined tab*, then use *Add a tab...* to put tabs in it. It shows those tabs as a row of tabs inside it, in the order you set (Top / Up / Down / Bottom). Adding a tab doesn't take it off the tab bar: untick it in the Tabs list if you only want it inside the combined tab. Choose how it shows its tabs: **Subtabs** (a row of tabs inside it) or **Sections on one page** (every tab one under another, each under a header with its name that you can click to fold; the order you set is the order of the sections). You can switch a combined tab between the two at any time. *Take out*, *Rename*, or *Delete* the combined tab (asks first; the tabs in it are not deleted).
- **Built-in combined tabs:** **Items** (Owned, Lookup) and **Lists** (To-Do, Friends, Blacklist) are combined tabs like any other: reorder their tabs, use **Move to...** to put a tab into another combined tab, *Take out* to put it back on the tab bar on its own, or delete them (their tabs come back on their own).
- **Order inside tabs:** put the parts of a tab in the order you like: Status (the side-by-side stats / details / last mob, Resistances, Share to chat, plus the order of the side-by-side columns), Rank (Nation and rank, Reputation), Warps (Teleports, Outpost Warps) and Resets (Reset times, Eco Warrior Nations, ENM key items, Highwind). The other tabs are a single list or table.

Every Up / Down list in the addon (tabs, combined tabs, order inside tabs, Show / Hide bar, Bags order, Lists items, Timers) also has Move to top / bottom.

**Chat line on notifications:** Effects Reminders (each effect) have a **Message in chat** box next to the flash / sound options; untick it to get only the flash / sound and no chat line. The checkboxes under the ENM key items on the Resets tab turn the "<ENM> recorded as done" line and the Florid Stone reminder in chat on or off (the Resets tab still shows both). The Gil alerts have their own Chat message boxes, and each timer has its own "Message in chat when it ends".

**Sync settings** (Settings > Sync settings): share your settings with another player who uses InfoManager. Tick what to share (or All): tab layout, window / checks / aggro / layers / text sizes / theme, Show / Hide bar buttons, Exp Bar options, Items window panel rows, Bags window, gil session and gil alerts, reminder options, Effects Reminders, mouse / quick logout / TrueFont / TrueFPS / outpost options, clock and Highwind timer / share options, ENM messages, Bindings, your own timers, Synthesis recipes and window options, To-Do lists, blacklist and friends (names and notes only). Click **Make the code**, then **Copy to clipboard** (paste it to them) or **Save as a file** (`config\addons\infomanager\sync_out.txt`; send it when the code is too long for one Discord message). They click **Read code from clipboard** (or save your file as `sync_in.txt` in the same folder and click **Read sync_in.txt**), see who it's from and what's in it, untick anything they don't want and click **Import these** (asks first). Their files are backed up to `sync_backups\<time>` and the addon reloads with the new settings; **Undo it** puts the backup back. Lists (friends, blacklist, to-do lists, timers, bindings, effects) are added to theirs, never replacing them. Location keys, Highwind kill times, gil history, item reminders, window positions and character data are never in a code, and a code is only read as data, never run. Nothing goes through the game or a server.

**Reset to defaults:** most Settings pages have a **Reset to defaults** button at the bottom (it asks first). It resets only that page's settings, never your own data: lists, friends and their keys, the blacklist, reminders, effects in your list, history and so on are kept. The Items window panel and the Show / Hide bar keep their own reset buttons.

**Controller tabs** (Bindings tab > Built-in shortcuts, on by default): while the Character Info window is showing, D-pad Left / Right moves a highlight over the tabs (shown at the top of the window) and A opens that tab. Only those presses are kept from the game, and A only while the highlight is up (4 seconds after your last press). B x3 / X x3 still hide / show the window.

**Windows** (Settings > General > Windows): show or hide each window (the same as the Show / Hide bar's buttons, plus the bar itself and the Exp Bar), and pick a layer for each: Normal, **Always on top** or **Always behind** (Character Info, Show / Hide bar, Bags, Timers, Synthesis, Recipe finder, Clock, Exp Bar, Gil, Items, Cooldowns, the reminder and wore-off popups, Ding!, Outpost warps, Walkthrough, Key item and the Log out / Shut down prompt). The Clock is behind by default. Gil, Items and Cooldowns are drawn on the screen itself: Always on top draws them over everything, otherwise they sit under the windows. **Grow direction** picks which way the Bags, Gil, Items, Cooldowns and Clock windows grow when they get more rows: **Up** (the bottom edge stays put) or **Down** (the top edge stays put). The Clock starts on Down, the others on Up.

**Help tooltips** (Settings > General) turns off the help text that pops up over buttons and options. Item tooltips still show.

**General and General > Checks**

**Window:** **Always on top** keeps the Character Info window and the walkthrough and key item windows in front of other addon windows (XIUI and others). Other windows still come forward while you click or drag them. When another addon's window has its own always on top (xmacro, mapnotes, eventtracker), that one stays in front when it opens, instead of the two flashing. With xmacro, whichever of the two windows you click stays in front.
XIUI (and similar overlays) draws on a layer that is always above every window, so the only way to keep it from covering the Character Info window is to hide it. **Hide XIUI and other overlays while the window is open** is its own setting (it works with Always on top on or off) and hides Ashita's on-screen text and overlays, which XIUI follows, while the window is showing, and brings them back as soon as you hide it. They also come back while XIUI's own settings window (`/xiui`) is open, because XIUI can't show it otherwise; that window opens in front.

**Tabs:** untick a tab to hide it, and use **Up** / **Down** to change the tab order (**Default tab order** puts it back). Hiding Items, History or Metrics also stops that tab's background work (saving bag contents, recording gil, EXP and items, or the damage parser).

**Auto /checkparam every 60 seconds** (a background check) refreshes the Status details while the window is showing. It never runs while zoning or for 20 seconds after, and its lines are kept out of chat.

**Background checks:** untick to stop one from running: the aggro tint, the gil panel, EXP boost tracking, currency capture, conquest capture, key item capture, quest and mission log capture (this is also how the addon tells if your subjob is unlocked), fame and clamming from chat, the controller shortcut (on an Xbox controller, press **B three times quickly** to hide the Character Info window and **X three times quickly** to show it; the presses still reach the game), and the keyboard shortcut (press **Esc three times quickly** to hide the window; Esc still reaches the game). Hover a check to see what it does. Choices are saved in `window_settings.lua`.

**Items window panel** is the panel's on/off switch plus its item rows, colors and sizes (see [Items window panel settings](#items-window-panel-settings)).

**Bags & reminders:** the Bags window, gil session and item reminders (see [Items window panel](#items-window-panel)).

**Clock:** a Vana'diel clock window that shows the time and day (in its element color), and optionally the Vana'diel date, the day's element, moon phase, on Lightsday when **Movalpolos Water** gives Refresh (on its own rows under the rest, while your MP percent is below the moon phase percent, per the HorizonXI wiki; on by default) with a small **Use** button that shows only when you have one in your inventory, your MP percent is below that number, no food effect is on and you are not resting, mounted or knocked out (on Lightsday, Settings > Clock says why when the button isn't there, and so does pointing at the MP row of an unlocked clock; it can be clicked even while the clock is locked), your local time (12 or 24 hour, with or without seconds), zone name, your **map grid square** like `(J-5)` (the same square the game's `<pos>` and map show; raw X / Y / Z is a separate option) and a **compass** (which way you face). It shows at character select too. Options: stacked or one-line layout, compass style (a ring with N / E / S / W and an arrow, a heading strip, the old needle, or text only), **North up** (the arrow turns) or **Turn with me** (the ring turns so where you face is always up), compass size and colors, text color and size, background, and locking it in place. It never pulls itself in front of other windows, and it hides while a game menu, the map or a cutscene is up, including small menus like the target menu (Chat, Magic, Abilities) unless you untick **Small menus too**; only typing in chat keeps it showing (addon windows are always drawn above the game's own windows, so stepping aside is the only way to stay behind them). It never turns off Ashita's own "clock" addon. The time shown in the game's own main menu is part of the game and can't be removed. `/clock` toggles it.

**HP/MP ticks** (Settings > HP/MP ticks, off by default): a number on screen that counts down to the next HP/MP tick while you rest with `/heal`: 20 seconds for the first one, then every 10. It lines itself up with the HP and MP you actually gain. It only shows while resting unless **Keep it on screen when not resting** is on. Shift + drag moves it, and its text size, background and colors can be changed. Regen and Refresh ticks are not counted.

**Low MP alert** (Settings > Low MP alert, off by default): type the name of someone in your party or alliance, such as your healer, and it tells you not to pull when their MP drops below the percent you set. Pick any of: a message on screen that stays until their MP is back up to **OK again**, a line in your own chat log, a screen flash and a sound. You can write the message yourself (`{name}` and `{mp}` are filled in), and have the chat line, flash and sound repeat every so many seconds while it's still low. Only you see it; nothing is sent to the party. The game gives no MP for someone in another zone, so they only count while in yours, and it stays quiet in town unless **In town too** is ticked. **Show it now to place it** plus Shift + drag moves the message.

**Login timer** (Settings > Login timer, on by default): after a game crash or a lost connection the server keeps your character online for a while and turns you away (POL-3301 / 3305). A small window, only on the character select screen, counts down to when it's worth trying again, then says you can try. It counts from the last moment you were in the world, which is written to `login_timer.txt` every second (with the full wait, so the file always starts from 75 again), so after a crash the time since the last write shows how much is left. The server never says how long is left, so it's an estimate: 75 seconds, and you can set 10 to 1200. If you still get turned away, raise it: the [HorizonXI wiki](https://horizonffxi.wiki/POL_-_3301/3305) says to wait 10 minutes. The wiki also says trying too soon will likely start the wait over; press **Restart** if that happens. **Hide** puts it away until the next time. A normal `/logout` or `/shutdown` doesn't start it unless you tick that option. Drag it to move it; **Show it now** in its settings lets you place it while in the game.

**Mouse & quick logout** (at the bottom of the **Bindings** tab): **Draw a mouse pointer over addon windows** stops the pointer from disappearing over addon windows. It uses the normal Windows pointer when that is showing, and draws one otherwise. A drawn pointer only moves when the game draws a frame, so it trails behind the mouse; **Always use the drawn pointer** brings it back if the Windows one flickers or disappears.

**Quick logout / shutdown** (off by default): press **LB** or **Ctrl three times quickly** for a "Log out?" prompt, or **RB** or **Alt three times quickly** for "Shut down?". Nothing is sent until you pick **Yes** (click it or press **Start**); **No**, B or Back cancels. A isn't used, because with xmacro the bumper presses leave its macro palette open and A would also run the highlighted macro. It works whether the game's gamepad setting uses XInput or DirectInput.

**TrueFont:** [TrueFont](https://github.com/SQLCommit/TrueFont) by SQLCommit draws the game's own text with TrueType fonts you pick. A copy ships in InfoManager's `plugins` folder (see `plugins\README.md`). Tick **Use TrueFont** and InfoManager copies `truefont.dll` into Ashita's plugins folder if it isn't there, loads it, and loads it again every time InfoManager loads; untick it to unload. Buttons open its settings and turn it on or off, show original text, rebuild and rescan fonts. TrueFont starts with every font group off, so open its settings and tick the groups you want.

**Outpost warps** (on by default): when you talk to an outpost teleporter, a window lists each region with its zone, minimum level, which nation holds it, whether you have that outpost, and the price in gil and conquest points. It works for the nation teleporters (Jeanvirgaud, Conrad, Rottata) and HorizonXI's Jeuno ones (Twinkstix in Lower Jeuno, Burnstix in Port Jeuno, Sprinkstix in Upper Jeuno), which have their own lower levels and prices and need rank 3. Levels and prices come from the HorizonXI wiki; you pay the lower price when your nation holds the region. **From my nation / From Jeuno** switches the table. It looks like the game's own menus and sits beside the teleporter's menu (drag it once to move it; it remembers), and closes when the menu does. The highlight follows the line you're on: the lines of each page are read from the menu the server sends, and Up / Down is counted from your arrow keys, numpad or D-pad. If it slips, click the row you're on. The last visit is logged in `outpost_log.txt` (in `config\addons\infomanager`). You still pick the warp in the game's menu. The game's menu itself can't be redrawn.

**Gil goal:** when your gil reaches the amount you set, say a message in a chat channel (`{gil}` becomes the amount), flash the screen and/or beep. Once per goal until you drop under it again.

**Show / Hide bar:** add or remove the bar's buttons and move them **Up** / **Down** to change their order. **Edit** changes a button's label, and for the ones you made also its command and addon. Besides Main, Metrics, Gil, Bags, Items, Timers and Synthesis you can add **Clock** and **Recipe finder**, and **make your own buttons**: a label and a command it sends when clicked, such as another addon's toggle (`/xmacro`). It reads **Show <label>** / **Hide <label>**. For addons that share window snapping (xmacro, eventtracker, mapnotes) it follows the window that command opens (`/xmacro` the macro editor, `/mn` the notes window, `/mn map` the map, `/et` the event list), even when you close it another way. Windows that are always on screen, like xmacro's bar, don't count. For other addons it flips with each click, and **Set to Show / Set to Hide** in the settings fixes it if it's the wrong way round. The built-in buttons always follow their window. **Add a tab** is a dropdown of every tab of the Character Info window (combined tabs, the tabs inside them and Settings too): pick one and the bar gets a **Show <tab>** button that opens the window right on that tab. It reads **Hide <tab>** while that tab is open, and clicking it then hides the window. Reorder, rename (**Edit**) or **Remove** it like the others; while a tab is hidden in Arrange tabs its button stays off the bar. **Default buttons and order** puts the built-in ones back with their own names; tab buttons and buttons you made stay until you remove them.

The bar's **Metrics** button opens Metrics' own small window, the same window the separate Metrics addon had (its own position, theme, Hide / Show button, and its separate windows in multi window mode). Closing it with its X or the bar button hides it.

**TrueFPS:** [TrueFPS](https://github.com/SQLCommit/TrueFPS) by SQLCommit is its own Ashita plugin for high frame rates, faster cutscenes and cutscene freeze recovery. A copy ships in InfoManager's `plugins` folder and can be installed from this page. It shows whether it is installed, loads or unloads it, opens its settings, sets its frame limit, cutscene speed, smooth mode and FPS counter, and can load it whenever InfoManager loads.

**Credits:** see [Credits](#credits).

## Saved files

These files are saved in `config\addons\infomanager\`:

| File | Holds |
|---|---|
| `char_info.lua` (and `.bak`) | All saved character data |
| `items\` | Each character's bag contents, for the Items tab |
| `conquest.lua` | Conquest region owners |
| `key_items.txt` | Key item dump output |
| `window_settings.lua` | Character Info window position and size, theme, and Settings tab choices |
| `tally_settings.lua` | Gil window, Items window and Show / Hide bar spots, and which are hidden |
| `bar_settings.lua` | Bottom bar position, size and visibility |
| `lfp_settings.lua` | Saved LFP tab sets, per character |
| `gil_history.lua` | Gil history rows, per character |
| `exp_history.lua` | EXP history rows, per character |
| `item_history.lua` | Item history rows, per character |
| `ability_log.lua` | Abilities history rows, per character |
| `panel_extras.lua` | Bags window, gil session and item reminder settings |
| `social.lua` | Friends list, blacklist and where you last saw each friend |
| `resets.lua` | A second copy of every character's reset timers and Eco Warrior rotation |
| `timers.lua` | Your Timers tab countdowns |
| `<character>\dbox.lua`, `<character>\dbox_data.lua` | Delivery Box tab options (with the Discord webhook) and counts, per character |
| `<character>\events.lua` | Events tab: events, points, blacklist, templates and Discord settings (with the webhook and bot token), per character |
| `events_autotranslate.txt`, `events_capture\` | Auto-translate phrases you added with `/et at`, and what the Search Results reader last read |
| `quest_steps.lua` | Ticked walkthrough steps, per character |
| `trials.lua`, `haap.lua` | Trials points and HAAP points, per character |
| `synth.lua` | Synthesis recipes you added and the Synthesis window options, and the Recipe finder's place and size |
| `synth_menu.lua` | Where the game's synthesis menu keeps its items, as learned from your synths |
| `trials_window.lua` | Trial counter window: on or off, and its spot |
| `gear\` | Text files made by **Copy equipped gear** or `/gearcopy`, one per copy |
| `ticks_settings.lua` | HP/MP tick countdown options and its spot |
| `lowmp_settings.lua` | Low MP alert options, the name to watch and where the message is |
| `login_wait.lua` | Login timer options and its spot |
| `login_timer.txt` | Rewritten every second while you play: the login wait in seconds, when it was written and your character |
| `clock_settings.lua` | Clock window settings and Highwind kill times |
| `misc_settings.lua` | Mouse pointer, quick logout / shutdown and TrueFPS settings |
| `update_check.lua`, `update_backups\` | When the addon last looked for an update, and the files the last 5 updates replaced |
| `log_names.lua` (optional) | Quest and mission names |

Metrics settings are stored in Ashita's per-character settings folders under `config\addons\infomanager\`.

## Requirements

- Ashita v4 (HorizonXI)
- Nothing else. InfoManager doesn't need any other addon (TrueFPS is optional): the storage slip list (`slips.lua`), the EXP camp list (`exp_camps.lua`), the aggro monster list (`aggro_mobs.lua`), the quest and mission walkthroughs (`log_guides.lua`) and the Metrics code (`metrics\`) ship in its own folder. Keep the whole `addons\infomanager\` folder together.

## Sharing locations with friends

Friends who also run InfoManager can see each other's zone and map square (like `J-5`) in the Zone column of Lists > Friends, through a small relay server (already set up at the address below). In Settings > **Helpers**, enter the server address, tick sharing and click **Start helper** (or `/friendshare`, or tick **Start it with the addon**). Each friend has their own **location key**: click **Key** on their row, **Make one**, then **Save and tell it to them** (it /tells them the key, and if they run InfoManager with you on their friends list it fills in your row for them; otherwise they paste it into **Key** on your row). You only see each other when both rows have the same key. Leave a key empty to stop sharing with that friend. Keys are saved encrypted with Windows' own data protection (only your Windows account can read them), and only a hash of each key is sent to the server, never the key itself. Sharing is on, the server address is filled in (`https://infomanager.jonshome.us`) and the helper starts with the addon by default.  If the server can't be reached, the Friends tab and chat say so.


## Credits

- **Metrics** by Metra of HorizonXI (BSD license) runs inside the Metrics tab. Its license is in `metrics\LICENSE.txt`.
- **XIUI** by Team XIUI ([github.com/tirem/XIUI](https://github.com/tirem/XIUI)): the gil session tracking and bag fullness colors follow how XIUI does them, and the clock uses the game menu and cutscene memory signatures (by Velyn) that XIUI uses.
- **Find** by MalRD, zombie343 and sippius (Ashita v4 port): Items > Owned and `/find` work the same way and use its storage slip list.
- **TrueFont** and **TrueFPS** by SQLCommit (MIT license, [github.com/SQLCommit/TrueFont](https://github.com/SQLCommit/TrueFont), [github.com/SQLCommit/TrueFPS](https://github.com/SQLCommit/TrueFPS)): separate Ashita plugins. Copies of both ship in `plugins\` with their licenses and third-party notices (TrueFont includes FreeType, © The FreeType Project, FreeType License); each has its own Settings page here.
- **HorizonXI wiki** ([horizonffxi.wiki](https://horizonffxi.wiki), CC BY-SA 4.0): quests, missions, battlefields, HAAP, abilities, weapon skills, guides, airship times and the weather forecast.
- **boussole** by loonsies ([github.com/loonsies/boussole](https://github.com/loonsies/boussole)): the clock's map grid square (like J-5) reads the game's map table the same way it does.
- **LandSandBoat** (GPL): weather patterns and guild hours.
- **pyogenes.com**: Vana'diel time and moon phase formulas.

## Window snapping
While you drag a window, its edges snap to the edges of other windows within 10 pixels: this addon's own windows, the windows of jcofer555's other addons that have it (eventtracker, mapnotes, xmacro, infomanager), and the edges of the screen. Side by side windows also line up their tops or bottoms, and stacked windows line up their left or right sides. It lives in `winsnap.lua`, which is the same file in each of those addons.
