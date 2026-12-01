# WoW AI Bridge

[![GitHub stars](https://img.shields.io/github/stars/berkegulec/wow-ai-bridge?style=flat&logo=github&label=stars)](https://github.com/berkegulec/wow-ai-bridge/stargazers)
[![Version](https://img.shields.io/badge/version-0.7.0-d97757)](https://github.com/berkegulec/wow-ai-bridge)
[![License: MIT](https://img.shields.io/badge/license-MIT-3c8dbc)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Windows-0078D6?logo=windows)
![Game](https://img.shields.io/badge/World%20of%20Warcraft-Forever-f8b700)
![AI](https://img.shields.io/badge/AI-Claude%20%7C%20Codex%20%28soon%29-555)

Chat with an AI assistant from inside World of Warcraft: Forever. Type a question in an in-game window ("Where is Hogger?", "How do I finish this quest?") and the answer shows up in the same window a few seconds later. No alt-tab, no copy-paste.

Today the assistant is **Claude** (through Claude Code, using your Claude subscription). Support for **OpenAI Codex** and for direct API keys (Anthropic / OpenAI) is planned.

> Türkçe açıklama: [README.tr.md](README.tr.md). What's new: [CHANGELOG.md](CHANGELOG.md). The in-game addon (**AI Chat**, "AI Sohbet" in Turkish) and the Windows app (**WoW AI Bridge**) come in **English and Turkish**. The language follows the game (Turkish client or WoWTR installed) and Windows, and can be changed in each one's settings ("Dil / Language"); answers come in the addon's language, and in English the whole prompt and game context sent to Claude is English too. In game the command is `/ai` (`/aichat` and `/claude` also work).

This is an unofficial fan project. It is not affiliated with or endorsed by Blizzard Entertainment, Anthropic or OpenAI.

## What it can do

- **Ask anything in game.** The assistant sees your zone and coordinates, level, class, target, quest log, recent events (quests taken and finished, zones entered, level-ups, deaths) and, if you allow it, your XP, gold, bags, talents, the spells in your spellbook (highest rank, pet abilities too), your hunter pet (family, level, happiness, loyalty, training points, diet and possible food in your bags), skills, gear with each item's stats (armor, stats, weapon damage and DPS, Equip:/Use: effects, set bonuses, durability), your character's totals (Strength to Spirit, armor, attack power, crit and dodge, health and mana), group and travel (hearth, Hearthstone, known flight points), and each quest's group size, elite tag and difficulty color. The stats and totals go when the question is about items (bags, bank, an item link, words like gear, upgrade, bow, stat) and, in a memory chat, on the first question and when your gear changes; otherwise only the item names. The full bag list and the open bank list carry the stats of wearable items and the "Use:" line of consumables, so upgrade advice compares real numbers. Ask "how do I feed my pet?" and Claude can write a one-key `/cast Feed Pet` + `/use <food>` macro with a food your pet eats and put it on your bar (you press it). Guides and action bar layouts only use spells you know, and a guide adds a trainer step when there are new spells or ranks to learn. Answers are about *your* character.
- **Map pins and quest tracking.** When the answer points to a place, a "Show on map" link drops a waypoint and turns the arrow toward it. "Select quest" tracks the related quest.
- **Map points history.** `/ai points` lists the last 10 map points Claude gave; one click marks one again.
- **Bags, bank and alts.** Attach your full bags, your bank (last seen state, plus the shared account bank) or all your characters: "What should I sell?", "Is there an upgrade in my bags?", "Which character has my Linen Cloth?". Tracked quests are marked and listed first when you attach a quest.
- **Screenshots.** Attach a screenshot of what is on screen (talent tree, item, map) to your question.
- **Guide mode.** "Guide: plan for the next hour" gives a step list on the side of the screen; quest steps tick themselves off when you turn the quest in.
- **A plan for the time you have.** `/ai plan 2` (hours; `1.5` or `90m` too) gives a guide plan that fits that time.
- **Dungeon cards.** When you enter a dungeon, open a small card with the bosses and tactics, dangers, loot for your class and related quests. Cards are cached.
- **Dungeon "what now?".** With a saved dungeon card, the next boss and its tactic follow your kills (`/ai now`).
- **Death analysis.** "Why did I die?" uses the last seconds of damage taken (when the combat log is available to addons) and your target's state.
- **Corpse run or spirit healer?** As a ghost a suggestion and a state line (corpse position, spirit healer cost) help decide.
- **Reminders.** "Remind me to buy a mount at level 20", "...when I enter Stormwind", "...in 30 minutes".
- **Auction house comparison.** With the auction window open, search as usual, then *Add → Auction results* (`[Auction]`): the first 20 results of your search go with the question, each with item level, quality, cheapest price, quantity and stats, plus what you wear in that slot and your money, so you can ask "which is the best bow for me under 1 gold?". Shift+click a result row: the item link goes into the box and, while the window is open, its cheapest price and quantity go with it. The addon remembers the cheapest price of every result it has seen (per realm, the last 300 items); a `[Bags]` question then lists those prices for the items in your bags (last 7 days), so "vendor or auction?" is answered with real numbers. The addon only reads what your own search shows: it never searches, buys, bids or posts. It uses the game's modern auction API (`C_AuctionHouse`); if a part of it is missing, that part is left out.
- **Talent plan.** Ask "make me a talent plan up to 60" and Claude's plan (one talent point per level) is saved for this character after the addon checks every talent name and rank against the game's own talent list. From then on the watcher's talent suggestion names the next planned talent itself ("Talent points: 1. Next in your plan: Improved Aspect of the Hawk 2") and a click shows the plan instead of asking Claude; the talent line in the context says what comes next. `/ai talent` shows what is done and what comes next, `/ai talent delete` clears it. You still click the talent yourself.
- **Money goals.** "Remind me to buy a mount when I have 90 gold" sets a goal for this character: `/ai remind` shows the progress ("Mount: 12g 40s / 90g, 14%") and it fires like any reminder the moment your money reaches it. The addon also keeps a small per-day net income ledger per character (last 7 days), which goes to Claude with *Detailed character info* together with your goals, so "how long until I can afford it?" gets a real estimate.
- **Macros.** Ask for a macro and click "Create macro": it is created (or updated) and put on your cursor, ready to drop on an action bar.
- **Action bar layout.** Ask "which ability on which key?" and click "Place on bar": the suggested spells (and macros or bag items) go on keys 1-12 of the bar you currently see (stance and form bars included). Only spells in your spellbook are placed; the old layout is saved and "Undo" (or `/ai cubuk geri`) puts it back. Out of combat only.
- **Follow-up questions.** Under an answer Claude can suggest up to three short next questions as links ("» [What food does it like?]" under an answer about feeding your pet). Click one and it is asked in the same chat; each can be asked once, then it turns into dim text. Claude adds them only when there is a natural next step; nothing is asked on its own. Turn them off in Settings → *Follow-up questions* (Claude is then not asked for them; nor while *Links under answers* is off, since they could not be shown).
- **Translation.** Incoming whisper, party, raid and guild messages get a [Translate] link; `/cevir <text>` translates your message to English for chat, and [Add to my phrases] keeps the English line for later. A translation has a [Reply] link: Claude suggests up to three short English replies that fit your character (with their Turkish meaning in the Turkish interface); click one and it goes into the chat box with the chat's prefix (`/w` the author, also for a public-channel post, `/p`, `/g`, `/raid`...), and you press Enter.
- **Quick English phrases and the abbreviation glossary.** *Quick questions → Phrases* holds ready English lines in four groups (asking for a group, in the dungeon, trade, saying goodbye) plus your saved ones. Click one and it goes into the game's chat box with the right prefix: `/p`, `/raid` or `/i` in a group, otherwise `/w` to whoever whispered you last (for "asking for a group", whoever posted LFM last), right click `/g`; you read it and press Enter, the addon never sends chat. Messages with abbreviations (LFM, OOM, CC, pst, sfk...) get a small [?] link, also in the general and trade channels; click it and their meanings are written to the chat. About 70 terms; `/ai sozluk lfm` (or `/ai glossary`) looks one up. Settings → *Abbreviation hint [?] in chat*.
- **Quest targets in tooltips.** A creature your quests ask for shows "Quest: <title> (3/10)" in its tooltip.
- **Guild / group chat summary.** `/ai chatsummary` (or *Quick questions*) sums up the last guild and group chat lines on request; they are kept in memory only.
- **Smart suggestions.** Level up, take a quest, finish objectives, enter a new zone or dungeon, die, choose a quest reward, open a trainer or the flight map, rest in a new inn: a suggestion bar offers the obvious question. The watchers, batch turn-in and travel suggestions below also use it, so turning *Smart suggestions* off turns them off too. Nothing is ever asked on its own.
- **Loot roll advisor.** A group loot roll for a green or better item gives "Roll: <item>. Need or Greed?"; Claude compares it with your gear. You roll yourself.
- **Group role note.** Joining a party gives a quiet "what is my role here?" suggestion answered from the group's classes and levels.
- **Dangerous target warning.** Targeting an elite, rare elite, world boss or a high rare gives a quiet "can I kill it?" suggestion (never in combat).
- **Fewer suggestions.** Right-click a suggestion's x to never see that kind again (`/ai suggestions reset` undoes it).
- **Sell gray items.** At a vendor a suggestion sells your gray items on your click (12 at most, all can be bought back).
- **Level-up card.** The level-up suggestion knows your talent points, the trainer and the dungeons that open now.
- **Quest chain follow-up.** After a turn-in a quiet suggestion asks whether the chain goes on (Settings → *Quest chain suggestion*).
- **Pet taming guide.** Hunters get a taming question and their stable in the context.
- **Profession plan.** With a profession window open, Claude plans how to level it and what to buy.
- **Quest reward picker.** When a turn-in window offers more than one reward, the bar shows "Pick a reward: which one is better for me?". Click it and Claude compares each choice with what you wear in that slot and names one with a one-sentence reason; you still pick it yourself. A question you type while the window is open sees the choices too.
- **Trainer advisor.** When a class or profession trainer window opens and there is something to learn, the bar shows "Trainer, new spells: 4 (total 1g 20s, you have 85s). Which should I learn?". Click it and Claude sees the trainer's real list (available now, and what comes within two levels, with prices; a note if the window's filter hides rows) and your money, and gives an order, affordable first. The hunter's Beast Training window does the same for the pet's ranks and free training points. A question typed while the window is open sees the list too. Nothing is bought or taught for you; the suggestion goes away when the window closes.
- **Travel context.** With *Detailed character info* on, a "Travel:" line goes with every question: where your hearth is set, whether the Hearthstone is ready (or minutes left, or not in your bags), whether you are resting, and the flight points you know. Flight points can only be read while a flight map is open, so the addon saves them (per character, all continents) each time you open one and says when that was; a point discovered later ("New flight path discovered!") is added from the message. Before the first flight map the line says the known points are not known yet, and Claude is told never to suggest flying to a point you do not know ("Your hearth is in Dolanaar and ready; you have no Rut'theran flight point yet, walk there first"). Suggestions: "Flight map: where should I fly?" once per session when the flight map opens, and "Rest area: Auberdine. Set my hearth here?" the first time you rest somewhere your hearth is not set (once per place, gone when you leave or set your hearth). You pick the flight and talk to the innkeeper yourself. Turn the suggestions off in Settings → *Travel suggestions* (the flight points are still saved).
- **Quest tags and quest log triage.** The quest log in the context carries each quest's suggested group size, elite (or other game) tag and the game's difficulty color for you, so Claude does not send a low-level player alone into an elite or red quest; the *Add* menu shows the same (right click opens the quest in the game's quest log). When the log is nearly full (15/20) a quiet suggestion offers to sort it; Claude then tags every quest now / later / group / drop, and the tags show in color in the *Add* menu, the guide and the context. You abandon quests yourself; the addon only opens them in the quest log. Settings → *Quest log triage suggestion*.
- **Batch turn-in.** When two or more quests are ready to turn in (or one is and your bags have 2 or fewer free slots), one suggestion replaces the per-quest ones: "3 quests ready to turn in: plan the route", "2 quests ready to turn in (bag slots left: 2): plan the route". Click it and a guide question goes to Claude: the turn-ins along the shortest route, a vendor or repair stop in between, and the next quests those NPCs give; the steps tick themselves off as you turn the quests in. The same count is not suggested twice, a higher one is; it goes away once you start turning in, and it takes the place of the watchers' bag suggestion. In combat it waits until the fight is over. Turn it off in Settings → *Batch turn-in suggestion*.
- **Silent watchers.** Without asking Claude, the addon keeps an eye on your pet's happiness, your ammo (a hunter's below 100 or none equipped; for any class the wrong kind for your weapon), gear durability (below 25%), free bag slots (2 or fewer, quiver not counted) and unspent talent points, and drops a one-line suggestion ("Your pet is unhappy: feed it", "Ammo running low: 43 Rough Arrow left", "Your weapon is at 20%: where is a repair vendor?", "Unspent talent points: 1"; armor reads "Your armor is...", an off-hand the game has not loaded yet "Your gear is..."). Click it to ask with the context; ignore it and nothing is sent. Each comes at most once every half hour per character (talent points every two hours, a new point only after it stays unspent for 10 minutes, since the level-up suggestion already asks about it), goes away when fixed, and is never checked in combat. At most two new ones appear at a time (the rest follow later, and the "where you left off" recap at login stays in front); pet happiness is re-checked only when its level changes. Nothing is bought or used for you. With *Detailed character info* on, a short "Supplies:" line (ammo, lowest durability, free slots) also goes with every question. Turn them off in Settings → *Watchers*; `/ai test` shows what each watcher reads.
- **Session summary.** Each play session is recorded per character (levels, XP, quests turned in, net money, deaths); at the next login a quiet suggestion offers Claude's comment on the last session, and `/ai summary` shows this and the last session.
- **Leveling pace.** XP per hour this session and the time to the next level go with the context and show in `/ai status`.
- **Farm report.** `/ai farm` starts and ends a farm run: loot per item, net money and money per hour, vendor and auction value, and Claude's take on a click.
- **Break reminder.** Optional (Settings), off by default.
- **Key bindings.** Toggle the window, ask, stop speech, screenshot question, and (new) the quick questions and English phrases menus.
- **Aspect watcher.** A hunter without an Aspect on gets a quiet reminder.
- **Where you left off.** After a break, get a short recap of what you were doing.
- **Separate chats with memory.** Each in-game chat can be one real, continuing assistant session that remembers the whole conversation. When the session gets long (150k tokens by default, about 30 questions; set it in **Settings → Memory summary**) it is summarized in the background with Claude Code's `/compact` and the chat goes on from the summary. The app shows each chat's context size, and so does the Memory button in game ("Memory: 55%", with the sizes in its hint); you can open a copy of the session on the PC.
- **Read aloud, post to group, copy.** Links under every answer.
- **Cancel, progress, notifications.** Cancel a pending question, see "searching the web..." while it happens, and get a small notification when an answer arrives while the window is closed.
- **Self-test.** `/ai test` checks everything that can only be checked in game and sends the report to the app.
- **Starred answers.** Star and tag any answer ("farm, macro"); a separate Starred window lets you search, filter by tag and jump back to the chat.
- **Forgiving commands.** Turkish letters and small typos in `/ai` commands are understood or answered with "Did you mean ...?"; `/ai help <topic>` shows one help section.
- **New in this version.** After an update a one-time suggestion lists what is new.
- **Settings sections and Defaults.** Five sections (appearance, answers, chat and translation, info sent, suggestions and watchers) and a two-click Defaults button.
- **Links under answers.** Star, Copy and a More menu (tag, post to group or guild, read aloud).
- **Window.** Help opens in its own window (the **?** button or `/ai yardim`), not in the chat. Flat, resizable chat window (down to 400×260; the chat list hides itself when the window is narrow). Settings open in their own window (one or two columns depending on its width, a short explanation for each setting); the game's Esc > Options > AddOns list has an AI Chat page with buttons that open it, the chat window and help. The minimize button turns the window into a small draggable strip on screen that shows "thinking...", "New answer" and suggestions; click it to bring the window back.

## Whispers (separate addon)

Knight Online style private message windows ("Fısıltılar" in Turkish) are a separate addon in their own repo: [berkegulec/wow-whispers](https://github.com/berkegulec/wow-whispers). It needs neither AI Chat nor the app; when AI Chat is loaded too, incoming whispers get a [Translate] link.

## How it works

WoW addons cannot access the internet or start programs, so a small Windows app runs next to the game:

- **Game → app:** the addon "speaks" the question (with its context) through the game's text-to-speech using a silent voice the app installs. The voice writes the text into a folder instead of playing sound. Fallback without the voice: press Ctrl+C in the game and the app reads the clipboard.
- **App → assistant:** the app runs the assistant (today `claude -p`) with the question, the game context and the rules for map pins, guide steps, reminders and macros.
- **App → game:** the app writes the answer into small load-on-demand "mailbox" addons and rings a signal file. The addon loads the next mailbox and shows the answer. Each mailbox can be read once per game session (300 per session; `/reload` resets them, and the addon offers a reload link when they run low).

No keys are sent to the game, game memory is not read, the screen is not read (screenshots are only taken when you ask). Blizzard has no official position on tools like this; use at your own risk.

## Parts

| Folder | What |
|---|---|
| `ClaudeChat/` | In-game addon (Lua): chat window, chats, suggestions, guide, cards, transport (`Bridge.lua`). |
| `app/` | Windows app (C#, .NET 10, WinForms): status, assistant settings, install buttons, activity log, history, sessions, tray icon. |
| `voice/` | The silent "ClaudeChat" SAPI voice (built with .NET Framework 4). The small prebuilt `ClaudeChatVoice.dll` is kept in the repo because the app build bundles it; it is built from `ClaudeChatVoice.cs` next to it. |

## Requirements

- Windows 10/11, World of Warcraft: Forever.
- [.NET 10 SDK](https://dotnet.microsoft.com/) to build the app.
- [Claude Code](https://claude.com/claude-code) installed and signed in (a Claude subscription).
- Optional: the [WoWTR](https://www.curseforge.com/wow/addons/wowtr) Turkish addon. The game's default font has no ğ, ş, ı; when WoWTR is installed, the installer copies WoWTR's Turkish font into this addon (it keeps working if WoWTR is later disabled). That font is licensed (ITC Friz Quadrata), so it is not part of this repository. Without WoWTR the addon uses the bundled [Noto Sans](https://notofonts.github.io/) (SIL Open Font License, see `ClaudeChat/Fonts/OFL.txt`).

## Build and install

```powershell
dotnet publish app\WowAiBridge.csproj -c Release -o "$env:LOCALAPPDATA\Programs\WowAiBridge"
```

Rebuilding the voice (only if you change `voice\ClaudeChatVoice.cs`):

```powershell
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:library /optimize+ /codepage:65001 /out:voice\ClaudeChatVoice.dll voice\ClaudeChatVoice.cs
```

Then start `WowAiBridge.exe`:

1. Pick the game folder (the `_forever_` folder with `Wow.exe`) if it was not found.
2. **Addon → Install.** Fully restart the game afterwards (the game only sees new files at startup).
3. **Silent sending → Install.** Asks for Windows admin permission once; restart the game afterwards. Without it you press Ctrl+C for every question.
4. In game: the minimap button or `/ai`. Ask from chat with `/sor <question>`. `/ai yardim` shows help, `/ai test` runs the self-test.

Test modes (no window): `--install-addon <folder>`, `--bridge-test <folder>`, `--snapshot <png>`, `--session-test`, `--compact-test`, `--screenshot-test`, `--features-test`, `--features06-test [--offline]`. The old Turkish flags (`--addon-kur`, `--sinama`, ...) still work. See [README.tr.md](README.tr.md) for details.

App data lives in `%APPDATA%\ClaudeChat` (`settings.json`, `system-prompt.txt`, `answers.json`, `history.jsonl`, `sessions.json`, `game-test.txt`, `log.txt`). Upgrading from 0.6.0 or older (`ClaudeWowKoprusu.exe`, Turkish file names): the first start moves the old files to the new names and the Windows startup entry to the new exe; the old `%LOCALAPPDATA%\Programs\ClaudeWowKoprusu` folder can then be deleted, and **Silent sending → Update** installs the renamed voice engine (the old one keeps working until then). The addon's bank/character records and dungeon cards are in the game's `ClaudeChatDB` saved variables.

## Credits

Made by [berkegulec](https://github.com/berkegulec) · [github.com/berkegulec/wow-ai-bridge](https://github.com/berkegulec/wow-ai-bridge)

In game the addon is called **AI Chat** / **AI Sohbet** (provider-neutral); internal names (`ClaudeChat`, `/claude`, saved variables) stay the same.

## License

[MIT](LICENSE). Third-party notices: [app/THIRD-PARTY-NOTICES.txt](app/THIRD-PARTY-NOTICES.txt). The bundled Noto Sans font is under the SIL Open Font License 1.1: [ClaudeChat/Fonts/OFL.txt](ClaudeChat/Fonts/OFL.txt).

Lua checks used during development (compile with Lua 5.1, the 200-local and 60-upvalue limits, mock tests including a whole-window UI smoke test and the action bar placement): [tools/lua](tools/lua).
