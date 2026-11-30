"""ClaudeChat.lua pet context (Feat.petText): the hunter's pet line that goes with every question
(family, level, happiness, loyalty, training points, experience, diet and possible food in the
bags). No pet -> nil; a missing or failing pet API only drops its own part. Runs the real code
with fakes in the Lua 5.1 DLL (same runner as memtest.py).

Usage: python tools/lua/pettest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
body = src[src.index("-- Pet durumu:"):src.index("-- Banka kapları:")]

prelude = r'''
local out, failed = {}, 0
local function log(s) out[#out + 1] = s end
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local function L(text) return EN and EN[text] or text end
local function safe(fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if ok then return a, b, c end
end
local Feat = {}
function Feat.bagIDs() return { 0, 1 } end
local bags = {}
function GetContainerNumSlots(bag) return bags[bag] and #bags[bag] or 0 end
local function bagSlot(bag, slot)
  local it = bags[bag] and bags[bag][slot]
  if it then return "|cffffffff|Hitem:" .. it.id .. "|h[" .. it.name .. "]|h|r", it.count, 1, it.id end
end
local classes = {}
local function GetItemInfoAny(link)
  local name = link:match("%[(.-)%]")
  local classID = classes[name]
  if classID == "error" then error("not cached") end
  return name, link, 1, 5, 1, "Type", "Sub", 20, "", 0, 1, classID
end

local function setPet()
  function HasPetUI() return true, true end
  function UnitExists(unit) return unit == "pet" end
  function UnitName(unit) return "Shadowclaw" end
  function UnitCreatureFamily(unit) return "Cat" end
  function UnitLevel(unit) return 10 end
  function GetPetHappiness() return 3, 125, 1 end
  function GetPetLoyalty() return "Loyalty Level 2" end
  function GetPetTrainingPoints() return 20, 15 end
  function GetPetExperience() return 400, 1500 end
  function GetPetFoodTypes() return "Meat", "Fish" end
end
'''

tests = r'''
-- No pet
function HasPetUI() return false, false end
function UnitExists(unit) return false end
check("no pet: nil", Feat.petText() == nil, Feat.petText())

-- Pet UI says no (e.g. a pet that is not the player's): nil even if the unit exists
UnitExists = function(unit) return unit == "pet" end
check("HasPetUI false: nil", Feat.petText() == nil, Feat.petText())

-- Hunter with a pet and food in the bags
setPet()
bags[0] = { { id = 117, name = "Tough Jerky", count = 5 }, { id = 159, name = "Refreshing Spring Water", count = 10 },
  { id = 25, name = "Worn Shortsword", count = 1 } }
bags[1] = { { id = 2672, name = "Stringy Wolf Meat", count = 2 }, { id = 117, name = "Tough Jerky", count = 3 } }
classes["Tough Jerky"], classes["Refreshing Spring Water"], classes["Worn Shortsword"], classes["Stringy Wolf Meat"] = 0, 0, 2, 7
local line = Feat.petText()
check("full line", line == "Pet: Shadowclaw (Cat), seviye 10; mutluluk: mutlu (hasar %125); sadakat: Loyalty Level 2; "
  .. "eğitim puanı: 5 boş / 20; deneyim: 400/1500; yediği: Meat, Fish; "
  .. "çantadaki olası yiyecekler: Tough Jerky x8, Stringy Wolf Meat x2, Refreshing Spring Water x10", line)
check("weapons are not food", not line:find("Shortsword", 1, true), line)

-- English: the percent sign goes after the number
EN = loadEN()
line = Feat.petText()
check("EN: damage 125%", line:find("(damage 125%)", 1, true) and not line:find("%125", 1, true), line)
EN = nil

-- A bear eats six food types: all of them reach the line (not only the first three)
GetPetFoodTypes = function() return "Meat", "Fish", "Bread", "Cheese", "Fruit", "Fungus" end
line = Feat.petText()
check("six food types", line:find("yediği: Meat, Fish, Bread, Cheese, Fruit, Fungus;", 1, true), line)

-- Sixteen non-foods (cloth, herbs, ore, potions, bandages) before the food: the food still makes the cap
bags[0] = {}
local junk = { "Linen Cloth", "Light Leather", "Ruined Leather Scraps", "Light Hide", "Peacebloom", "Silverleaf",
  "Copper Ore", "Rough Stone", "Malachite", "Minor Healing Potion", "Linen Bandage", "Scroll of Agility",
  "Elixir of Minor Fortitude", "Earthroot", "Coarse Stone", "Wool Cloth" }
for i, n in ipairs(junk) do
  bags[0][i] = { id = 1000 + i, name = n, count = 1 }
  classes[n] = (n:find("Potion") or n:find("Bandage") or n:find("Scroll") or n:find("Elixir")) and 0 or 7
end
bags[1] = { { id = 117, name = "Tough Jerky", count = 4 }, { id = 4536, name = "Shiny Red Apple", count = 2 } }
classes["Tough Jerky"], classes["Shiny Red Apple"] = 0, 0
local itemSpells = { ["Tough Jerky"] = "Food", ["Shiny Red Apple"] = "Food", ["Minor Healing Potion"] = "Healing Potion",
  ["Linen Bandage"] = "First Aid" }
GetItemSpell = function(link) local n = link:match("%[(.-)%]"); return itemSpells[n], 1 end
GetSpellInfo = function(id) if id == 433 then return "Food" end end
line = Feat.petText()
local foods = line:match("çantadaki olası yiyecekler: (.*)$") or ""
check("food ranked before non-food", foods:find("^Tough Jerky x4, Shiny Red Apple x2, ") ~= nil, foods)
local n = select(2, foods:gsub(", ", ", ")) + 1
check("still capped at 15", n == 15, n)
check("potion ahead of cloth", foods:find("Minor Healing Potion", 1, true) and foods:find("Minor Healing Potion", 1, true) < (foods:find("Linen Cloth", 1, true) or 1e9), foods)
GetItemSpell, GetSpellInfo = nil, nil
bags[0] = { { id = 117, name = "Tough Jerky", count = 5 }, { id = 159, name = "Refreshing Spring Water", count = 10 },
  { id = 25, name = "Worn Shortsword", count = 1 } }
bags[1] = { { id = 2672, name = "Stringy Wolf Meat", count = 2 }, { id = 117, name = "Tough Jerky", count = 3 } }
setPet()

-- Missing GetPetLoyalty (and a failing GetPetTrainingPoints): the line comes without them
GetPetLoyalty = nil
GetPetTrainingPoints = function() error("not on this client") end
line = Feat.petText()
check("no loyalty part", line and not line:find("sadakat", 1, true) and line:find("mutluluk: mutlu", 1, true), line)
check("no training points part", line and not line:find("eğitim", 1, true) and line:find("yediği: Meat", 1, true), line)

-- Unhappy, no damage value, uncached item counts as a candidate
setPet()
GetPetHappiness = function() return 1 end
classes["Tough Jerky"] = "error"
line = Feat.petText()
check("unhappy without damage", line:find("mutluluk: mutsuz;", 1, true), line)
check("uncached item still listed", line:find("Tough Jerky x8", 1, true), line)

-- Warlock-like pet: no diet -> no food part, no bag scan
setPet()
GetPetFoodTypes = function() return nil end
GetPetHappiness = nil
line = Feat.petText()
check("no diet: no food part", line == "Pet: Shadowclaw (Cat), seviye 10; sadakat: Loyalty Level 2; eğitim puanı: 5 boş / 20; deneyim: 400/1500", line)

-- Hunter pet with an empty bag
setPet()
bags[0], bags[1] = {}, {}
line = Feat.petText()
check("empty bags", line:find("çantadaki olası yiyecekler: yok", 1, true), line)

-- WoW Forever: the pet functions live in C_PetInfo (no globals); food types may come as one table,
-- loyalty as level + name; CanPetEatItem decides the bag foods.
setPet()
bags[0] = { { id = 117, name = "Tough Jerky", count = 5 }, { id = 159, name = "Refreshing Spring Water", count = 10 },
  { id = 2589, name = "Linen Cloth", count = 3 } }
bags[1] = {}
classes["Tough Jerky"], classes["Refreshing Spring Water"], classes["Linen Cloth"] = 0, 0, 7
GetPetHappiness, GetPetLoyalty, GetPetTrainingPoints, GetPetFoodTypes = nil, nil, nil, nil
C_PetInfo = {
  -- Shapes seen in game (2026-12-01): 3, 125, 20 / "Best Friend" / 90, 37 / a table.
  GetPetHappiness = function() return 2, 100, 20 end,
  GetPetLoyalty = function() return "Submissive" end,
  GetPetTrainingPoints = function() return 60, 25 end,
  GetPetFoodTypes = function() return { "Meat", "Fish" } end,
  CanPetEatItem = function(id) return id == 117 end,
}
line = Feat.petText()
check("Forever C_PetInfo line", line == "Pet: Shadowclaw (Cat), seviye 10; mutluluk: memnun (hasar %100); sadakat: Submissive; "
  .. "eğitim puanı: 35 boş / 60; deneyim: 400/1500; yediği: Meat, Fish; çantadaki olası yiyecekler: Tough Jerky x5", line)
C_PetInfo = nil

-- Every pet API missing but the pet exists (HasPetUI missing too)
HasPetUI, UnitName, UnitCreatureFamily, UnitLevel, GetPetHappiness, GetPetLoyalty = nil, nil, nil, nil, nil, nil
GetPetTrainingPoints, GetPetExperience, GetPetFoodTypes = nil, nil, nil
line = Feat.petText()
check("bare pet", line == "Pet: ?", line)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

locale_src = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Locale_en.lua"), encoding="utf-8").read()
# loadEN() returns the English table (Locale_en.lua run as a function body with its "..." arguments)
loader = "local function loadEN() local function chunk(...) " + locale_src + " end local ns = {} chunk(nil, ns) return ns.EN end "
chunk = (loader + prelude + body + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=pettest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
