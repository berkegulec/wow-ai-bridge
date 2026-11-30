"""ClaudeChat.lua spellbook context (Feat.spellbook): the "Spellbook" line that goes to Claude
with every question when detailed character info is on. Runs the real function with a fake
spellbook in the Lua 5.1 DLL (same runner as trtest.py), for both the Classic API
(GetSpellTabInfo, GetSpellBookItemName, "pet" book) and the newer C_SpellBook API.
Checks: highest rank only, passive / unlearned / flyout entries and guild / off-spec tabs
skipped, pet abilities as their own group, the 120-spell cap, nothing when there is no API.

Usage: python tools/lua/spelltest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
start = src.index("function Feat.spellbook()")
body = src[start:src.index("\nend\n", start) + 5]

prelude = r'''
local out, failed = {}, 0
local function log(s) out[#out + 1] = s end
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function safe(fn, ...) local ok, a, b = pcall(fn, ...) if ok then return a, b end end
local function L(text) return text end
local Feat = {}
PET = "Pet"
'''

tests = r'''
local HEAD = "Yetenek kitabı (bildiği büyüler, en yüksek rütbe): "

-- Classic API: each rank is its own entry, the last one is the highest.
local book = {
  { "Attack", "" }, { "Quickness", "Racial Passive" }, { "Find Herbs", "Apprentice" },
  { "Arcane Shot", "Rank 1" }, { "Serpent Sting", "Rank 1" }, { "Arcane Shot", "Rank 2" },
  { "Hunter's Mark", "Rank 1" }, { "Aimed Shot", "Rank 1", "FUTURESPELL" }, { "Track Beasts", "" },
  { "Guild Perk", "" },
}
local tabs = { { "General", 0, 3 }, { "Marksmanship", 3, 5 }, { "Beast Mastery", 8, 1 }, { "Guild", 9, 1, true } }
local pet = { { "Bite", "Rank 1" }, { "Avoidance", "Rank 1", passive = true }, { "Growl", "Rank 1" } }
local function entry(i, book_) return book_ == "pet" and pet[i] or book[i] end
function GetNumSpellTabs() return #tabs end
function GetSpellTabInfo(t) local x = tabs[t] return x[1], nil, x[2], x[3], x[4], 0 end
function GetSpellBookItemName(i, b) local e = entry(i, b) return e[1], e[2] end
function GetSpellBookItemInfo(i, b) local e = entry(i, b) return e[3] or "SPELL", 1000 + i end
function IsPassiveSpell(i, b) local e = entry(i, b) return e.passive or false end
function HasPetSpells() return #pet, "PET" end
local text, n = Feat.spellbook()
check("Classic: highest rank, passives / unlearned / guild tab skipped, pet group", text ==
  HEAD .. "General: Attack, Find Herbs (Apprentice); Marksmanship: Arcane Shot (Rank 2), Serpent Sting (Rank 1), Hunter's Mark (Rank 1); Beast Mastery: Track Beasts; Pet: Bite (Rank 1), Growl (Rank 1)", text)
check("Classic: count", n == 8, n)

-- No pet: no pet group.
function HasPetSpells() return nil end
text = Feat.spellbook()
check("Classic without a pet: no pet group", text and not text:find("Pet:", 1, true), text)

-- Cap: at most 120 spells.
book, tabs = {}, { { "Big", 0, 300 } }
for i = 1, 300 do book[i] = { "Spell " .. i, "" } end
text, n = Feat.spellbook()
check("at most 120 spells", n == 120 and text:find("Spell 120", 1, true) and not text:find("Spell 121", 1, true), n)

-- Newer C_SpellBook API: info tables, off-spec and hidden lines skipped, pet bank.
GetNumSpellTabs, GetSpellTabInfo, GetSpellBookItemName, GetSpellBookItemInfo, IsPassiveSpell, HasPetSpells = nil, nil, nil, nil, nil, nil
Enum = { SpellBookSpellBank = { Player = 0, Pet = 1 }, SpellBookItemType = { Spell = 1, FutureSpell = 2, Flyout = 3 } }
local items = {
  [0] = {
    { name = "Auto Attack", itemType = 1 }, { name = "Shadowmeld", subName = "Racial", itemType = 1 },
    { name = "Steady Shot", itemType = 1 }, { name = "Aimed Shot", itemType = 2 }, { name = "Lone Wolf", itemType = 1, isPassive = true },
    { name = "Call Pet", itemType = 3 },
    { name = "Kill Command", itemType = 1 },
  },
  [1] = { { name = "Claw", itemType = 1 }, { name = "Dash", itemType = 1 } },
}
local lines = {
  { name = "General", itemIndexOffset = 0, numSpellBookItems = 2 },
  { name = "Marksmanship", itemIndexOffset = 2, numSpellBookItems = 4 },
  { name = "Beast Mastery", itemIndexOffset = 6, numSpellBookItems = 1, offSpecID = 253 },
}
C_SpellBook = {
  GetNumSpellBookSkillLines = function() return #lines end,
  GetSpellBookSkillLineInfo = function(t) return lines[t] end,
  GetSpellBookItemInfo = function(i, bank) return items[bank][i] end,
  HasPetSpells = function() return 2, "PET" end,
}
text, n = Feat.spellbook()
check("C_SpellBook: off-spec, passive, unlearned and flyout skipped, pet bank", text ==
  HEAD .. "General: Auto Attack, Shadowmeld (Racial); Marksmanship: Steady Shot; Pet: Claw, Dash", text)
check("C_SpellBook: count", n == 5, n)

-- WoW Forever: pet book entries are PetAction (3) and Flyout is 4; pet commands are skipped.
Enum.SpellBookItemType = { None = 0, Spell = 1, FutureSpell = 2, PetAction = 3, Flyout = 4 }
PET_MODE_AGGRESSIVE = "Aggressive"
items[0][6].itemType = 4
items[1] = {
  { name = "Aggressive", itemType = 3 }, { name = "Attack", itemType = 3 }, { name = "Bite", subName = "Rank 2", itemType = 3 },
  { name = "Claw", subName = "Rank 2", itemType = 3 }, { name = "Growl", subName = "Rank 1", itemType = 3 },
  { name = "Cobra Reflexes", itemType = 3, isPassive = true },
}
C_SpellBook.HasPetSpells = function() return #items[1], "PET" end
text, n = Feat.spellbook()
check("Forever: pet abilities with ranks, commands and passives skipped", text ==
  HEAD .. "General: Auto Attack, Shadowmeld (Racial); Marksmanship: Steady Shot; Pet: Bite (Rank 2), Claw (Rank 2), Growl (Rank 1)", text)

-- No spellbook API at all.
C_SpellBook = nil
text, n = Feat.spellbook()
check("no API: nothing", text == nil and n == 0, text)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

chunk = (prelude + body + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=spelltest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
