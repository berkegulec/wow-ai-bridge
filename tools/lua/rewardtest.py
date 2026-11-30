"""ClaudeChat.lua quest reward picker (Feat.rewardText / Feat.rewardOffer / Feat.rewardEvent): when the
quest turn-in window shows more than one reward choice, one suggestion goes into the offer strip; its
extra context lists every choice next to what is equipped in that slot. Uncached items are retried
(up to three times), the suggestion is dropped when the window closes, a typed question sees the
choices through questDialogText, and nothing picks the reward. Runs the real code with fakes in the
Lua 5.1 DLL (same runner as memtest.py).

Usage: python tools/lua/rewardtest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
items = src[src.index("-- label: satırın başı"):src.index("-- Çantanın tamamı")]
dialog = src[src.index("-- NPC'nin sunduğu görev penceresi"):src.index("-- Görev defterindeki bir görevin uzun metni.")]
offers = src[src.index("-- Görev ödülü önerisi:"):src.index("local function startOffers()")]
start = src[src.index("local function startOffers()"):]
start = start[:start.index("\nend\n")]
body = items + dialog + offers

prelude = r'''
local out, failed = {}, 0
local function log(s) out[#out + 1] = s end
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local function L(text) return text end
local function safe(fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if ok then return a, b, c end
end
local function plain(v) return v end
function strtrim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function clean(text)
  text = tostring(text or "")
  text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
  text = text:gsub("|r", "")
  text = text:gsub("|H.-|h(.-)|h", "%1")
  text = text:gsub("|T.-|t", "")
  text = text:gsub("|", "/")
  text = text:gsub("[\r\n]+", " ")
  return strtrim(text)
end
local function utf8sub(text) return text end
local DB = {}
local Feat = {}

local SLOT_NAMES = { [16] = "Ana el", [18] = "Uzak", [5] = "Göğüs" }
local INV_SLOTS = { INVTYPE_RANGED = { 18 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_CHEST = { 5 } }

-- Game state
local cache = {}
local items = {
  ["item:2903"] = { name = "Thick Bark Bow", equip = "INVTYPE_RANGED", tip = { "Thick Bark Bow", "Bow", "7.1 damage per second" } },
  ["item:2904"] = { name = "Oak Staff", equip = "INVTYPE_2HWEAPON", tip = { "Oak Staff", "Staff", "5.0 damage per second" } },
  ["item:2905"] = { name = "Woven Vest", equip = "INVTYPE_CHEST", tip = { "Woven Vest", "Cloth", "12 Armor" } },
}
local function link(id) return "|cff1eff00|H" .. id .. ":0:0:0|h[" .. items[id].name .. "]|h|r" end
local choices, usable, questID
local equipped = { [18] = "Worn Shortbow" }
local timers = {}
C_Timer = { After = function(delay, fn) timers[#timers + 1] = { delay = delay, fn = fn } end }
local function runTimers()
  local t = timers
  timers = {}
  for _, x in ipairs(t) do x.fn() end
end
local function GetItemInfoAny(s)
  local id = s:match("(item:%d+)")
  local it = items[id]
  if it and cache[id] then
    return it.name, nil, 2, 10, 8, "Weapon", "Bows", 1, it.equip
  end
end
local function tooltipLines(kind, a, b)
  if kind == "link" then
    local it = items[a:match("(item:%d+)")]
    return it and cache[a:match("(item:%d+)")] and it.tip or {}
  end
  return { equipped[b], "3.0 damage per second" }
end
function GetInventoryItemLink(unit, slot) return equipped[slot] and ("|Hitem:25|h[" .. equipped[slot] .. "]|h") end
function GetNumQuestChoices() return #choices end
function GetQuestItemLink(kind, i)
  if kind ~= "choice" then return nil end
  local id = choices[i]
  if id and cache[id] then return link(id) end
end
function GetQuestItemInfo(kind, i)
  local id = choices[i]
  return items[id].name, 1234, 1, 2, usable[i] ~= false
end
function GetQuestID() return questID end

-- Quest window
local shown = false
QuestFrame = { IsShown = function() return shown end }
function GetTitleText() return "The Road to Darnassus" end
function GetQuestText() return "Well done." end
function GetObjectiveText() return "" end

-- Offer strip (same behaviour as the addon's offer/dropOffers)
local offerList = {}
local function offer(key, text, question, extra)
  if DB.offers == false then return end
  for i = #offerList, 1, -1 do
    if offerList[i].key == key then table.remove(offerList, i) end
  end
  table.insert(offerList, 1, { key = key, text = text, question = question, extra = extra })
end
local function dropOffers(prefix)
  for i = #offerList, 1, -1 do
    if offerList[i].key:find(prefix, 1, true) == 1 then table.remove(offerList, i) end
  end
end
local function reset()
  cache = { ["item:2903"] = true, ["item:2904"] = true, ["item:2905"] = true }
  choices, usable, questID = { "item:2903", "item:2904" }, {}, 931
  offerList, timers, shown = {}, {}, true
  Feat.rewardOpen, Feat.extra = nil, nil
  DB = {}
end
'''

tests = r'''
-- Two choices: one suggestion, choices compared with what is equipped
reset()
Feat.rewardEvent("QUEST_COMPLETE")
local o = offerList[1]
check("two choices: one suggestion", #offerList == 1 and o.key == "reward931", o and o.key)
check("strip text", o and o.text == "Ödül seç: hangisi bana daha iyi?", o and o.text)
check("question asks for one clear pick", o and o.question:find("birini net seç", 1, true), o and o.question)
check("extra starts with the header", o and o.extra:find("Görev ödülü seçenekleri (yalnız birini alabilirsin): SEÇENEK 1: Thick Bark Bow", 1, true) == 1, o and o.extra)
check("choice 1 compared with the ranged slot", o and o.extra:find("Thick Bark Bow / Bow / 7.1 damage per second >> ŞU AN GİYİLİ (Uzak): Worn Shortbow / 3.0 damage per second", 1, true), o and o.extra)
check("choice 2 with an empty main hand", o and o.extra:find("SEÇENEK 2: Oak Staff / Oak Staff / Staff / 5.0 damage per second >> ŞU AN GİYİLİ (Ana el): boş", 1, true), o and o.extra)
check("no escape codes or newlines", o and not o.extra:find("|", 1, true) and not o.extra:find("\n", 1, true), o and o.extra)
check("no retry when cached", #timers == 0, #timers)

-- Window closes: suggestion dropped
Feat.rewardEvent("QUEST_FINISHED")
check("window closed: suggestion dropped", #offerList == 0, #offerList)
check("window closed: state cleared", Feat.rewardOpen == nil, Feat.rewardOpen)

-- One choice (or none): nothing
reset()
choices = { "item:2903" }
Feat.rewardEvent("QUEST_COMPLETE")
check("one choice: no suggestion", #offerList == 0, #offerList)
choices = {}
Feat.rewardEvent("QUEST_COMPLETE")
check("no choices: no suggestion", #offerList == 0, #offerList)

-- Uncached item: retried after half a second, offered once it is cached
reset()
cache["item:2904"] = nil
Feat.rewardEvent("QUEST_COMPLETE")
check("uncached: not offered yet", #offerList == 0, #offerList)
check("uncached: retry scheduled", #timers == 1 and timers[1].delay == 0.5, #timers)
cache["item:2904"] = true
runTimers()
check("retry: offered once cached", offerList[1] and offerList[1].extra:find("SEÇENEK 2: Oak Staff", 1, true), #offerList)

-- Never cached: after three retries offered with the names it has
reset()
cache["item:2904"] = nil
Feat.rewardEvent("QUEST_COMPLETE")
for i = 1, 3 do runTimers() end
check("three retries, then offered", #offerList == 1 and #timers == 0, #timers)
check("uncached choice falls back to its name", offerList[1] and offerList[1].extra:find("SEÇENEK 2: Oak Staff", 1, true), offerList[1] and offerList[1].extra)

-- Window closed while waiting for the cache: no late suggestion
reset()
cache["item:2904"] = nil
Feat.rewardEvent("QUEST_COMPLETE")
Feat.rewardEvent("QUEST_FINISHED")
cache["item:2904"] = true
runTimers()
check("closed during retry: nothing offered", #offerList == 0, #offerList)

-- A choice this character cannot use is marked
reset()
choices = { "item:2903", "item:2904", "item:2905" }
usable = { [2] = false }
Feat.rewardEvent("QUEST_COMPLETE")
check("unusable choice marked", offerList[1] and offerList[1].extra:find("Oak Staff.-%(bu karakter kullanamaz%) SEÇENEK 3: Woven Vest"), offerList[1] and offerList[1].extra)

-- Offers setting off: nothing
reset()
DB.offers = false
Feat.rewardEvent("QUEST_COMPLETE")
check("offers off: nothing", #offerList == 0, #offerList)

-- No quest ID API: key still set
reset()
local realID = GetQuestID
GetQuestID = nil
Feat.rewardEvent("QUEST_COMPLETE")
check("no GetQuestID: key reward0", offerList[1] and offerList[1].key == "reward0", offerList[1] and offerList[1].key)
GetQuestID = realID

-- Missing or failing APIs: no error, no suggestion
reset()
local realNum = GetNumQuestChoices
GetNumQuestChoices = nil
Feat.rewardEvent("QUEST_COMPLETE")
check("missing GetNumQuestChoices: nothing", #offerList == 0, #offerList)
GetNumQuestChoices = function() error("boom") end
check("failing GetNumQuestChoices: no error", pcall(Feat.rewardEvent, "QUEST_COMPLETE") and #offerList == 0, #offerList)
GetNumQuestChoices = realNum
reset()
local realLink = GetQuestItemLink
GetQuestItemLink = function() error("boom") end
Feat.rewardEvent("QUEST_COMPLETE")
for i = 1, 3 do runTimers() end
check("failing GetQuestItemLink: names only", offerList[1] and offerList[1].extra:find("SEÇENEK 1: Thick Bark Bow SEÇENEK 2: Oak Staff", 1, true), offerList[1] and offerList[1].extra)
GetQuestItemLink = realLink

-- Typed question: the open quest window shows the choices
reset()
local d = questDialogText()
check("quest window text has the choices", d and d:find("The Road to Darnassus", 1, true) and d:find("SEÇENEK 2: Oak Staff", 1, true), d)
-- Asked from the suggestion: the choices come as the extra, not twice
Feat.extra = Feat.rewardText()
d = questDialogText()
check("asked from the suggestion: not repeated", d and not d:find("SEÇENEK", 1, true), d)
Feat.extra = nil
choices = { "item:2903" }
d = questDialogText()
check("one choice: quest window text unchanged", d and not d:find("SEÇENEK", 1, true), d)
shown = false
check("window closed: no quest window text", questDialogText() == nil, questDialogText())

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

problems = []
if '"QUEST_COMPLETE", "QUEST_FINISHED"' not in start:
    problems.append("startOffers does not register QUEST_COMPLETE and QUEST_FINISHED")
if "Feat.rewardEvent" not in start:
    problems.append("startOffers does not pass the events to Feat.rewardEvent")
if "GetQuestReward(" in src:
    problems.append("the addon calls GetQuestReward (it must never pick the reward)")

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
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=rewardtest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
for p in problems:
    text += "\nFAIL  " + p
if problems:
    text += "\n" + str(len(problems)) + " FAILED"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
