# Changelog

Changes to the in-game addon (**AI Chat**) and the Windows app (**WoW AI Bridge**). Newest first. Türkçesi: [CHANGELOG.tr.md](CHANGELOG.tr.md).

## Unreleased

### Added

- **Your spellbook goes to Claude.** With *Detailed character info* on, every question carries the spells you know: the highest rank of each, with pet abilities in their own group. Guides are built around them and add a trainer step when there are new spells or ranks to learn. Action bar layouts only use spells you know. `/ai test` shows how many spells were read.
- **Memory summary.** A chat with memory no longer starts over after 40 questions. When its context passes the limit in **Settings → Memory summary** (75k, 150k or 300k tokens, or never; 150k by default, about 30 questions), the session is summarized in the background with Claude Code's `/compact` and the chat goes on from the summary. The context size shows next to each answer in Activity and in the **Sessions** window, which also has **Summarize now**. In game the **Memory** button shows how full the context is ("Memory: 55%"), its hint gives the sizes, and the chat gets a line when a summary starts and when it is done.
- **English and Turkish.** The addon and the app both come in two languages. The language follows the game (Turkish client or WoWTR installed) and Windows, and can be changed in settings. In English the whole prompt and game context sent to Claude is English too. Commands work in both languages.
- **Place on bar.** When Claude suggests a key layout, one click puts the spells, the answer's macros and bag items on the bar you see (stance and form bars too). **Undo** puts the old layout back. Out of combat only.
- **Starred answers.** Star and tag answers; the Starred window searches and filters them and jumps back to the chat.
- **Options page.** AI Chat has its own page in the game's Esc > Options > AddOns list, with buttons that open its settings, the chat window and help.
- **Whispers.** A separate addon for whisper windows (one window per person, chat bubbles, tabs on a strip above the chat box) lives in its own repository: [berkegulec/wow-whispers](https://github.com/berkegulec/wow-whispers). With AI Chat installed it gets a [Translate] link.

- **Blocked actions named.** When the game says "Interface action failed because of an AddOn", it doesn't say which addon. The chat now gets a line with the addon and function the game blamed (once per addon and function), and `/ai test` shows the last one.

### Changed

- **New look in game.** Flat window; settings and help open in their own windows; the window minimizes to a draggable strip that shows "thinking…", new answers and suggestions; the chat list hides itself when the window is narrow (down to 400×260).
- **Names.** The app is **WoW AI Bridge** in every language. In game the addon is AI Chat and the main command is `/ai` (`/aichat` and `/claude` also work).
- **English file names.** The app is now `WowAiBridge.exe`, its data files have English names (`settings.json`, `sessions.json`, …) and so do the command-line flags (`--install-addon`, `--snapshot`, …). The first start moves the old files and the Windows startup entry; the old Turkish flags still work. The voice engine is now `ClaudeChatVoice.dll`: **Silent sending → Update** installs it, and the old one keeps working until then.
- **App window.** Activity lines are tagged IN / OUT / TEST / ERROR, and the Claude and app settings are in their own window. "Game running" only counts the game from the chosen `_forever_` folder with an open window.

### Fixed

- Turning **Memory** off and on again started a new Claude session, so the chat forgot everything said before. The chat now keeps its session: turned back on, it goes on where it left off, and the questions asked while memory was off are passed to the session with the next question.
- Links under answers (map points, quests, star, copy…) sometimes did nothing: pressing on a link and moving the mouse a little was taken as dragging the window. A short drag on a link now counts as a click and no longer moves the window. Links stacked on top of each other left the middle one unreachable; there is now a blank line between link lines. Quest, read-aloud, help and reload links now explain themselves in the status line when you hover them.
- A translation of a Battle.net friend's message stayed at "Translating" in a Whispers window. Translations are now matched by chat line, and a friend's name code is no longer sent to the app.
- The hint line above the input box flickered when it was long.
- Dungeon cards are asked again when the language changes.
- About 70 English texts had lost a space ("[Quest:" stuck to the quest name).

## 0.6.0 · 2026-11-27

First public release.

- In-game chat window and a Windows app that passes the questions to Claude Code: it runs on your Claude subscription, no API key.
- Each chat can be one Claude session with memory; you can open a copy of it on the PC.
- Map points, step-by-step guides, reminders, translation of incoming messages, screenshots with a question, death analysis, macros, bank and character inventory, dungeon cards and the `/ai test` self-test.
- Questions reach the app through a silent text-to-speech voice (or the clipboard); answers come back through 300 load-on-demand mailbox addons.
