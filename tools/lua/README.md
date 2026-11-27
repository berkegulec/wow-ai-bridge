# Lua checks

The addon runs on WoW's Lua 5.1, which has hard limits: at most 200 active local names in a chunk (a file) and 60 upvalues per function. Going over makes the whole addon fail to load. These scripts catch that before the game does.

They need Python 3 and a Lua 5.1 DLL. By default they use the one that ships with OBS Studio (`C:\Program Files\obs-studio\bin\64bit\lua51.dll`); set `LUA51_DLL` to use another.

| Script | What |
|---|---|
| `luacompile.py <file.lua>` | Real compile with Lua 5.1: syntax errors and the local/upvalue limits. |
| `lualocals.py <file.lua>` | Peak number of active file-level locals (the 200 limit). |
| `luaupval.py <file.lua>` | Functions with the most upvalues (the 60 limit). |
| `luacheck_lite.py <file.lua>` | Block balance and names used without a local declaration (should all be WoW globals). |
| `luaorder.py <file.lua>` | Locals used before they are declared (`row` in the settings panel is a known false positive). |
| `feattest.py ClaudeChat.lua` | Runs the 0.6 features (bank, alts, recap, macro, dungeon card, toast, copy, self-test, reload link) against mocked game APIs. |
| `slottest.py Kopru.lua` | Mailbox logic: low warning, out of mailboxes, missing mailboxes, no safety loads during web search. |
| `scrolltest.py ClaudeChat.lua` | Chat scroll helpers (stick to bottom, "New message" button). |

Run them all after every Lua change:

```powershell
foreach ($t in "luacompile","lualocals","luaupval","luacheck_lite","luaorder") { python tools\lua\$t.py ClaudeChat\ClaudeChat.lua }
python tools\lua\luacompile.py ClaudeChat\Kopru.lua
python tools\lua\feattest.py ClaudeChat\ClaudeChat.lua
python tools\lua\slottest.py ClaudeChat\Kopru.lua
python tools\lua\scrolltest.py ClaudeChat\ClaudeChat.lua
```
