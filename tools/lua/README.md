# Lua checks

The addon runs on WoW's Lua 5.1, which has hard limits: at most 200 active local names in a chunk (a file) and 60 upvalues per function. Going over makes the whole addon fail to load. These scripts catch that before the game does.

They need Python 3 and a Lua 5.1 DLL. By default they use the one that ships with OBS Studio (`C:\Program Files\obs-studio\bin\64bit\lua51.dll`); set `LUA51_DLL` to use another.

| Script | What |
|---|---|
| `luacompile.py <file.lua>` | Real compile with Lua 5.1: syntax errors and the local/upvalue limits. |
| `lualocals.py <file.lua>` | Peak number of active file-level locals (the 200 limit): file level plus each column-0 `do ... end -- comment` block. |
| `luaupval.py <file.lua>` | Functions with the most upvalues (the 60 limit). |
| `luacheck_lite.py <file.lua>` | Block balance and names used without a local declaration (should all be WoW globals). |
| `luaorder.py <file.lua>` | Locals used before they are declared (`row` in the settings panel is a known false positive). |
| `feattest.py ClaudeChat.lua` | Runs the 0.6 features (bank, alts, recap, macro, dungeon card, toast, copy, self-test, reload link) against mocked game APIs. |
| `slottest.py Kopru.lua` | Mailbox logic: low warning, out of mailboxes, missing mailboxes, no safety loads during web search. |
| `scrolltest.py ClaudeChat.lua` | Chat scroll helpers (stick to bottom, "New message" button). |
| `bartest.py ClaudeChat.lua` | Action bar placement: spells found by name (case and "(Rank N)" ignored), the answer's own macro created and placed, bag items, unknown spells skipped, undo (macros found by name after their numbers shift), combat refusal, stance/form bars and page math, Classic spellbook with ranks. |
| `loctest.py ClaudeChat.lua Locale_en.lua` | English interface: every translation key (`L"..."` and the file-level tables, slot and quality names) has an English text in `Locale_en.lua`, no unused keys, `%s`/`%d` and color codes match (a literal `%%` may move), no Turkish letters left in English. `--eksik` prints the missing keys as Lua lines to paste. |
| `uitest.py ClaudeChat.lua` | Loads the whole addon against a mocked WoW UI (ADDON_LOADED, PLAYER_LOGIN) and drives the window: settings window (one/two columns, every row clicked), help window (not written to the chat), starring and tagging answers and the Starred window (search, tags), the `/ai` command, minimize strip, close-to-strip, an answer arriving while minimized, the chat list in a narrow window. |
| `whisperstest.py Whispers.lua` | The separate Whispers (PM) addon: Turkish keys in `Locale_tr.lua` complete, then the whole addon against a mocked WoW UI and chat frame (Turkish and English runs): windows, WhatsApp style bubbles (left/right, colors, width, day pill), tabs, blinking, toast, sending, combat, /w, history, notices, GM and secret messages, Battle.net, /pm, AI Chat translation, /reload restore, every settings row. |

Run them all after every Lua change:

```powershell
foreach ($t in "luacompile","lualocals","luaupval","luacheck_lite","luaorder") { python tools\lua\$t.py ClaudeChat\ClaudeChat.lua }
python tools\lua\luacompile.py ClaudeChat\Kopru.lua
python tools\lua\feattest.py ClaudeChat\ClaudeChat.lua
python tools\lua\slottest.py ClaudeChat\Kopru.lua
python tools\lua\scrolltest.py ClaudeChat\ClaudeChat.lua
python tools\lua\uitest.py ClaudeChat\ClaudeChat.lua
python tools\lua\uitest.py ClaudeChat\ClaudeChat.lua --en
python tools\lua\loctest.py ClaudeChat\ClaudeChat.lua ClaudeChat\Locale_en.lua
python tools\lua\bartest.py ClaudeChat\ClaudeChat.lua
foreach ($t in "luacompile","lualocals","luaupval","luacheck_lite","luaorder") { python tools\lua\$t.py Whispers\Whispers.lua }
python tools\lua\whisperstest.py Whispers\Whispers.lua
```
