# WoW AI Bridge

[![GitHub stars](https://img.shields.io/github/stars/berkegulec/wow-ai-bridge?style=flat&logo=github&label=stars)](https://github.com/berkegulec/wow-ai-bridge/stargazers)
[![Version](https://img.shields.io/badge/version-0.6.0-d97757)](https://github.com/berkegulec/wow-ai-bridge)
[![License: MIT](https://img.shields.io/badge/license-MIT-3c8dbc)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Windows-0078D6?logo=windows)
![Game](https://img.shields.io/badge/World%20of%20Warcraft-Forever-f8b700)
![AI](https://img.shields.io/badge/AI-Claude%20%7C%20Codex%20%28soon%29-555)

Chat with an AI assistant from inside World of Warcraft: Forever. Type a question in an in-game window ("Where is Hogger?", "How do I finish this quest?") and the answer shows up in the same window a few seconds later. No alt-tab, no copy-paste.

Today the assistant is **Claude** (through Claude Code, using your Claude subscription). Support for **OpenAI Codex** and for direct API keys (Anthropic / OpenAI) is planned.

> Türkçe açıklama: [BENIOKU.md](BENIOKU.md). The in-game addon (**AI Chat**, "AI Sohbet" in Turkish) and the Windows app (**WoW AI Bridge**) come in **English and Turkish**. The language follows the game (Turkish client or WoWTR installed) and Windows, and can be changed in each one's settings ("Dil / Language"); answers come in the addon's language, and in English the whole prompt and game context sent to Claude is English too. In game the command is `/ai` (`/aichat` and `/claude` also work).

This is an unofficial fan project. It is not affiliated with or endorsed by Blizzard Entertainment, Anthropic or OpenAI.

## What it can do

- **Ask anything in game.** The assistant sees your zone and coordinates, level, class, target, quest log, recent events (quests taken and finished, zones entered, level-ups, deaths) and, if you allow it, your XP, gold, bags, talents, skills, gear and group. Answers are about *your* character.
- **Map pins and quest tracking.** When the answer points to a place, a "Show on map" link drops a waypoint and turns the arrow toward it. "Select quest" tracks the related quest.
- **Bags, bank and alts.** Attach your full bags, your bank (last seen state, plus the shared account bank) or all your characters: "What should I sell?", "Is there an upgrade in my bags?", "Which character has my Linen Cloth?". Tracked quests are marked and listed first when you attach a quest.
- **Screenshots.** Attach a screenshot of what is on screen (talent tree, item, map) to your question.
- **Guide mode.** "Guide: plan for the next hour" gives a step list on the side of the screen; quest steps tick themselves off when you turn the quest in.
- **Dungeon cards.** When you enter a dungeon, open a small card with the bosses and tactics, dangers, loot for your class and related quests. Cards are cached.
- **Death analysis.** "Why did I die?" uses the last seconds of damage taken (when the combat log is available to addons) and your target's state.
- **Reminders.** "Remind me to buy a mount at level 20", "...when I enter Stormwind", "...in 30 minutes".
- **Macros.** Ask for a macro and click "Create macro": it is created (or updated) and put on your cursor, ready to drop on an action bar.
- **Action bar layout.** Ask "which ability on which key?" and click "Place on bar": the suggested spells (and macros or bag items) go on keys 1-12 of the bar you currently see (stance and form bars included). Only spells in your spellbook are placed; the old layout is saved and "Undo" (or `/ai cubuk geri`) puts it back. Out of combat only.
- **Translation.** Incoming whisper, party, raid and guild messages get a [Translate] link; `/cevir <text>` translates your message to English for chat.
- **Smart suggestions.** Level up, take a quest, finish objectives, enter a new zone or dungeon, die: a suggestion bar offers the obvious question. Nothing is ever asked on its own.
- **Where you left off.** After a break, get a short recap of what you were doing.
- **Separate chats with memory.** Each in-game chat can be one real, continuing assistant session that remembers the whole conversation. You can open a copy of it on the PC.
- **Read aloud, post to group, copy.** Links under every answer.
- **Cancel, progress, notifications.** Cancel a pending question, see "searching the web..." while it happens, and get a small notification when an answer arrives while the window is closed.
- **Self-test.** `/ai test` checks everything that can only be checked in game and sends the report to the app.
- **Starred answers.** Star and tag any answer ("farm, macro"); a separate Starred window lets you search, filter by tag and jump back to the chat.
- **Window.** Help opens in its own window (the **?** button or `/ai yardim`), not in the chat. Flat, resizable chat window (down to 400×260; the chat list hides itself when the window is narrow). Settings open in their own window (one or two columns depending on its width, a short explanation for each setting). The minimize button turns the window into a small draggable strip on screen that shows "thinking...", "New answer" and suggestions; click it to bring the window back.

## Whispers (separate addon)

`Whispers/` is a small standalone addon in the same repo ("Fısıltılar" in Turkish): Knight Online style private message windows. It has nothing to do with AI and needs neither AI Chat nor the app.

- **One window per person.** An incoming whisper opens that person's small window (in combat only their tab appears, so the keyboard is never taken away). Type in the box at the bottom and press Enter to whisper back. `/w name ...` in the normal chat opens the window too. Battle.net whispers work the same way.
- **Bubbles, like a phone chat.** Their messages sit on the left in dark grey bubbles, yours on the right in orange-brown ones, each with its time; a day pill (Today, Yesterday, a date) where the day changes, notices (AFK, offline) in the middle. Long messages wrap at three quarters of the width; a few messages sit at the bottom of the window.
- **Tabs.** The minimize button turns a window into a tab in a strip above the chat box (drag a tab to move the strip). A new message makes the tab blink and shows the unread count, plays the whisper sound and shows a short notice at the top of the screen. Click a tab to open it, right-click to close it.
- **History and places.** The last 100 lines per person, window positions and sizes, the strip and which windows were open or minimized are saved per character (`WhispersCharDB`) and come back after `/reload` or a relog. Closing a window keeps its history unless you turn that off.
- **Normal chat.** Whispers are hidden from the normal chat box by default (GM whispers stay; R still replies to the last person). AFK/busy replies and "player not found" go into that person's window.
- **Optional translation.** When AI Chat is loaded, incoming lines get a [Translate] link; AI Chat translates and the answer is copied into the window.
- **Commands.** `/pm <name> [message]` opens a window (and sends the message), `/whispers` (or `/fisilti`, `/pm`) opens the settings: incoming mode (open window / tab in combat / always open / only a tab), /w opens a window, hide from chat, blink, sound, notice, keep history, [Translate], text size, language.

Install: copy the `Whispers` folder into `_forever_\Interface\AddOns` and fully restart the game (a new addon is only seen at startup). English and Turkish like AI Chat: the English text is the key, Turkish is in `Whispers/Locale_tr.lua`.

## How it works

WoW addons cannot access the internet or start programs, so a small Windows app runs next to the game:

- **Game → app:** the addon "speaks" the question (with its context) through the game's text-to-speech using a silent voice the app installs. The voice writes the text into a folder instead of playing sound. Fallback without the voice: press Ctrl+C in the game and the app reads the clipboard.
- **App → assistant:** the app runs the assistant (today `claude -p`) with the question, the game context and the rules for map pins, guide steps, reminders and macros.
- **App → game:** the app writes the answer into small load-on-demand "mailbox" addons and rings a signal file. The addon loads the next mailbox and shows the answer. Each mailbox can be read once per game session (300 per session; `/reload` resets them, and the addon offers a reload link when they run low).

No keys are sent to the game, game memory is not read, the screen is not read (screenshots are only taken when you ask). Blizzard has no official position on tools like this; use at your own risk.

## Parts

| Folder | What |
|---|---|
| `ClaudeChat/` | In-game addon (Lua): chat window, chats, suggestions, guide, cards, transport (`Kopru.lua`). |
| `uygulama/` | Windows app (C#, .NET 10, WinForms): status, assistant settings, install buttons, activity log, history, sessions, tray icon. |
| `Whispers/` | Separate PM addon (Lua): Knight Online style whisper windows and tabs. Standalone. |
| `ses/` | The silent "ClaudeChat" SAPI voice (built with .NET Framework 4). The small prebuilt `ClaudeChatSes.dll` is kept in the repo because the app build bundles it; it is built from `ClaudeChatSes.cs` next to it. |

## Requirements

- Windows 10/11, World of Warcraft: Forever.
- [.NET 10 SDK](https://dotnet.microsoft.com/) to build the app.
- [Claude Code](https://claude.com/claude-code) installed and signed in (a Claude subscription).
- Optional: the [WoWTR](https://www.curseforge.com/wow/addons/wowtr) Turkish addon. The game's default font has no ğ, ş, ı; when WoWTR is installed, the installer copies WoWTR's Turkish font into this addon (it keeps working if WoWTR is later disabled). That font is licensed (ITC Friz Quadrata), so it is not part of this repository. Without WoWTR the addon uses the bundled [Noto Sans](https://notofonts.github.io/) (SIL Open Font License, see `ClaudeChat/Fonts/OFL.txt`).

## Build and install

```powershell
dotnet publish uygulama\ClaudeWowKoprusu.csproj -c Release -o "$env:LOCALAPPDATA\Programs\ClaudeWowKoprusu"
```

Rebuilding the voice (only if you change `ses\ClaudeChatSes.cs`):

```powershell
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:library /optimize+ /codepage:65001 /out:ses\ClaudeChatSes.dll ses\ClaudeChatSes.cs
```

Then start `ClaudeWowKoprusu.exe`:

1. Pick the game folder (the `_forever_` folder with `Wow.exe`) if it was not found.
2. **Addon → Install.** Fully restart the game afterwards (the game only sees new files at startup).
3. **Silent sending → Install.** Asks for Windows admin permission once; restart the game afterwards. Without it you press Ctrl+C for every question.
4. In game: the minimap button or `/ai`. Ask from chat with `/sor <question>`. `/ai yardim` shows help, `/ai test` runs the self-test.

Test modes (no window): `--addon-kur <folder>`, `--sinama <folder>`, `--resim <png>`, `--oturum-sinama`, `--ekran-sinama`, `--yeni-sinama`, `--alti-sinama [--cevrimdisi]`. See [BENIOKU.md](BENIOKU.md) for details.

App data lives in `%APPDATA%\ClaudeChat` (settings, system prompt, last answers, chat sessions, self-test reports, log). The addon's bank/character records and dungeon cards are in the game's `ClaudeChatDB` saved variables.

## Credits

Made by [berkegulec](https://github.com/berkegulec) · [github.com/berkegulec/wow-ai-bridge](https://github.com/berkegulec/wow-ai-bridge)

In game the addon is called **AI Chat** / **AI Sohbet** (provider-neutral); internal names (`ClaudeChat`, `/claude`, saved variables) stay the same.

## License

[MIT](LICENSE). Third-party notices: [uygulama/UCUNCU-TARAF.txt](uygulama/UCUNCU-TARAF.txt). The bundled Noto Sans font is under the SIL Open Font License 1.1: [ClaudeChat/Fonts/OFL.txt](ClaudeChat/Fonts/OFL.txt).

Lua checks used during development (compile with Lua 5.1, the 200-local and 60-upvalue limits, mock tests including a whole-window UI smoke test and the action bar placement): [tools/lua](tools/lua).
