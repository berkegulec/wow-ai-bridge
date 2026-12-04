"""ClaudeChat.lua batch turn-in (Feat.batchCheck): when two or more quests are ready to turn in
(or one is and the bags are nearly full), one "N quests ready to turn in: plan the route" suggestion
replaces the per-quest "done" suggestions. Its question starts with "Rehber:" (guide steps) and
lists each quest as a [Görev: ...] token. Checks the thresholds, no repeat for the same count, the
bag-full variants, dropping on turn-in, the watchers' bag suggestion giving way, the setting, the
login snapshot and missing APIs. Runs the real code with fakes in the Lua 5.1 DLL (same runner as
memtest.py).

Usage: python tools/lua/batchtest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
offers_part = src[src.index("local offers = {} -- en yenisi başta"):src.index("-- Görev ödülü önerisi:")]
watch_part = src[src.index("-- Sessiz bekçiler:"):src.index("-- Eğitmen danışmanı: eğitmen penceresi")]
batch_part = src[src.index("-- Toplu teslim:"):src.index("local lastZone, lastInstance, lastDeathOffer")]

static_ok = True
static_msgs = []
if 'Feat.later("batch", 3, Feat.batchCheck)' not in src:
    static_ok = False
    static_msgs.append("FAIL  BAG_UPDATE_DELAYED schedules Feat.batchCheck")
else:
    static_msgs.append("OK    BAG_UPDATE_DELAYED schedules Feat.batchCheck")
start_part = src[src.index("function Feat.onEvent(event, arg)"):src.index("end -- 0.6 özellikleri")] if "function Feat.onEvent(event, arg)" in src else ""
if "PLAYER_REGEN_ENABLED" in start_part and "Feat.batchDeferred" in start_part and 'Feat.later("batch", 1, Feat.batchCheck)' in start_part:
    static_msgs.append("OK    a check deferred in combat runs at PLAYER_REGEN_ENABLED")
else:
    static_ok = False
    static_msgs.append("FAIL  a check deferred in combat runs at PLAYER_REGEN_ENABLED")
for bad in ("GetQuestReward", "CompleteQuest", "SelectGossip", "UseContainerItem", "CastSpell"):
    if bad in batch_part:
        static_ok = False
        static_msgs.append("FAIL  batch code calls " + bad)
static_msgs.append(("OK    " if static_ok else "FAIL  ") + "no gameplay calls in the batch code")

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
local DB = {}
local Feat = {}
local Death = {}
local Remind = { check = function() end }
local turnedIn = {}
local Guide = { turnedIn = function(id) turnedIn[#turnedIn + 1] = id end }
local asked = {}
local function ask(q) asked[#asked + 1] = q end
local function plain(s) return s end
local function journal() end
local function charKey() return "Elune-Realm" end
function Feat.atBottom() return true end
function Feat.follow() end
function Feat.updateMini() end
function Feat.bagIDs() return { 0, 1, 2 } end
local laters = {}
function Feat.later(key, delay, fn) laters[#laters + 1] = { key = key, delay = delay, fn = fn } end
local now = 1800000000
function time() return now end
function GetTime() return now end
function InCombatLockdown() return false end
C_Timer = { After = function(_, fn) fn() end }
function CreateFrame()
  local f = { events = {} }
  function f.RegisterEvent(self, e) self.events[#self.events + 1] = e end
  function f.SetScript(self, _, fn) self.handler = fn end
  return f
end
function wipe(t) for k in pairs(t) do t[k] = nil end end

-- Quest log and bags
local quests = {}
local function quest(id, title, done) quests[#quests + 1] = { id = id, title = title, level = 10, done = done, objectives = {} } end
local function setDone(id, done)
  for _, q in ipairs(quests) do if q.id == id then q.done = done end end
end
local function remove(id)
  for i = #quests, 1, -1 do if quests[i].id == id then table.remove(quests, i) end end
end
function questLog()
  local copy = {}
  for i, q in ipairs(quests) do copy[i] = { id = q.id, title = q.title, level = q.level, done = q.done, objectives = {} } end
  return copy
end
C_QuestLog = { GetTitleForQuestID = function(id)
  for _, q in ipairs(quests) do if q.id == id then return q.title end end
end }
local bags = { [0] = { 5, 0 }, [1] = { 0, 0 }, [2] = { 40, 1 } } -- bag 2 is a quiver
function GetContainerNumFreeSlots(bag) local b = bags[bag]; if b then return b[1], b[2] end return 0, 0 end
'''

tests = r'''
local function find(key)
  for _, o in ipairs(offers) do
    if o.key == key then return o end
  end
end
local function count(prefix)
  local n = 0
  for _, o in ipairs(offers) do
    if o.key:find(prefix, 1, true) == 1 then n = n + 1 end
  end
  return n
end

quest(101, "The Balance of Nature", false)
quest(102, "Webwood Venom", false)
quest(103, "Etched Sigil", false)

-- Login: bags change before the quest log was read -> nothing
Feat.batchCheck()
check("before the first snapshot: nothing", #offers == 0, #offers)
snapshotQuests()
check("first snapshot records only", #offers == 0, #offers)

-- One quest done, 5 free slots: the single suggestion stays
setDone(101, true)
snapshotQuests()
check("1 ready + 5 free: single 'done' suggestion", find("done101") ~= nil and not find("batch"), #offers)

-- Second quest done: one batch suggestion, singles dropped
setDone(102, true)
snapshotQuests()
local o = find("batch")
check("2 ready: batch suggestion", o and o.text == "2 görev teslime hazır: yolu planla", o and o.text)
local r, f = Feat.readyQuests()
check("quick menu: ready quests and free slots", #r == 2 and r[1] == "The Balance of Nature" and f == 5, #r .. " " .. tostring(f))
check("quick menu: same guide question as the suggestion", Feat.batchQuestion(r, f) == o.question, Feat.batchQuestion(r, f))
check("2 ready: singles dropped", count("done") == 0, count("done"))
check("question starts with Rehber:", o and o.question:find("Rehber:", 1, true) == 1, o and o.question)
check("question lists the quests as tokens", o and o.question:find("[Görev: The Balance of Nature] [Görev: Webwood Venom]", 1, true), o and o.question)
check("question has the free slots", o and o.question:find("Çantamda 5 boş yer var.", 1, true), o and o.question)
check("no extra context", o and o.extra == nil, o and o.extra)

-- Click: asks the question (never asks by itself)
check("nothing asked before the click", #asked == 0, #asked)
offerAsk()
check("click asks the guide question", asked[1] and asked[1]:find("Rehber:", 1, true) == 1, asked[1])

-- Same count again: not re-offered
snapshotQuests()
Feat.batchCheck()
check("same count: not offered again", not find("batch"), #offers)

-- Third quest done: offered again with the new count
setDone(103, true)
snapshotQuests()
o = find("batch")
check("3 ready: offered again", o and o.text == "3 görev teslime hazır: yolu planla", o and o.text)
check("3 ready: no single for the third", not find("done103"), #offers)

-- Turning one in drops it; the lower count is not re-offered
onGameEvent("QUEST_TURNED_IN", 101)
check("turn-in drops the batch suggestion", not find("batch"), #offers)
check("guide step ticked through Guide.turnedIn", turnedIn[1] == 101, turnedIn[1])
remove(101)
onGameEvent("QUEST_LOG_UPDATE")
check("2 left after turn-in: not re-offered", not find("batch"), #offers)

-- Bags nearly full with the same count: waits BATCH_AGAIN after the last offer
offers[#offers + 1] = { key = "watch-bags", text = "Çantada 2 yer kaldı" }
bags[0][1] = 2
Feat.batchCheck()
check("bags tight soon after: not re-offered", not find("batch"), #offers)
now = now + Feat.BATCH_AGAIN + 1
Feat.batchCheck()
o = find("batch")
check("bags tight later: re-offered with the slots", o and o.text == "2 görev teslime hazır, çantada 2 yer: yolu planla", o and o.text)
check("watchers' bag suggestion gives way", not find("watch-bags"), #offers)

-- The watchers do not add their bag suggestion while the batch one is shown
DB.watchSeen = nil
Feat.Watch.check()
check("watchers skip bags while batch shown", not find("watch-bags") and find("batch"), #offers)
dropOffers("batch")
Feat.Watch.check()
check("watchers offer bags again without batch", find("watch-bags") ~= nil, #offers)
dropOffers("watch-")

-- Everything turned in: nothing left, state goes down to zero
onGameEvent("QUEST_TURNED_IN", 102)
remove(102)
onGameEvent("QUEST_TURNED_IN", 103)
remove(103)
snapshotQuests()
check("nothing ready: nothing offered", #offers == 0, #offers)

-- One quest ready with 1 free slot: batch suggestion for a single quest
quest(104, "Crown of the Earth", false)
snapshotQuests()
bags[0][1] = 1
setDone(104, true)
snapshotQuests()
o = find("batch")
check("1 ready + 1 free: batch suggestion", o and o.text == "Görev teslime hazır, çantada 1 yer: yolu planla", o and o.text)
check("1 ready + 1 free: single dropped", not find("done104"), #offers)

-- Bags full, second quest done
bags[0][1] = 0
quest(105, "Denalan's Earth", false)
snapshotQuests()
setDone(105, true)
snapshotQuests()
o = find("batch")
check("bags full text", o and o.text == "2 görev teslime hazır, çantan dolu: yolu planla", o and o.text)
check("bags full question", o and o.question:find("Çantamda 0 boş yer var.", 1, true), o and o.question)

-- Setting off: singles as before, no batch
offers = {}
DB.batchOffer = false
quest(106, "Twisted Hatred", false)
snapshotQuests()
setDone(106, true)
snapshotQuests()
check("setting off: single suggestion, no batch", find("done106") ~= nil and not find("batch"), #offers)
DB.batchOffer = nil

-- Many quests: the question lists at most BATCH_MAX
offers = {}
bags[0][1] = 20
for i = 1, 14 do quest(200 + i, "Quest " .. i, false) end
snapshotQuests()
for i = 1, 14 do setDone(200 + i, true) end
snapshotQuests()
o = find("batch")
local tokens = 0
for _ in (o and o.question or ""):gmatch("%[Görev: ") do tokens = tokens + 1 end
check("count in the text, tokens capped", o and o.text == "17 görev teslime hazır: yolu planla" and tokens == Feat.BATCH_MAX, tostring(o and o.text) .. " / " .. tokens)

-- Bag API missing: count only, no slot sentence
GetContainerNumFreeSlots = nil
offers = {}
quest(300, "Last One", false)
snapshotQuests()
setDone(300, true)
snapshotQuests()
o = find("batch")
check("no bag API: still offered, no slot sentence", o and o.text == "18 görev teslime hazır: yolu planla" and not o.question:find("Çantamda", 1, true), o and o.question)

-- Offers off: nothing at all
offers = {}
DB.offers = false
quest(301, "Off", false)
snapshotQuests()
setDone(301, true)
snapshotQuests()
check("offers off: nothing", #offers == 0, #offers)
DB.offers = nil

-- In combat: the quest log is not read on every quiver change; it waits for the end of combat
offers = {}
Feat.batchShown = nil
quest(302, "Combat One", true)
InCombatLockdown = function() return true end
Feat.batchCheck()
check("in combat: nothing offered, deferred", #offers == 0 and Feat.batchDeferred == true, tostring(Feat.batchDeferred))
Feat.batchDeferred = nil
Feat.batchCheck(true)
Feat.batchCheck()
check("in combat at the login snapshot: stays initial", Feat.batchDeferred == "initial", tostring(Feat.batchDeferred))
InCombatLockdown = function() return false end
-- A "batch" timer from a bag event is still pending when combat ends: Feat.later keeps it and it
-- calls batchCheck() with no argument. The login flag must still hold.
Feat.batchCheck()
check("after combat, a pending argless check keeps initial: records only", #offers == 0 and Feat.batchShown ~= nil, #offers)
check("after combat: the deferred flag is cleared by the check itself", Feat.batchDeferred == nil, tostring(Feat.batchDeferred))
Feat.batchShown = nil
Feat.batchCheck()
check("after combat: offered", find("batch") ~= nil, #offers)

-- dropOffers redraws the strip only when it removed something; quiet offers stay behind the recap
local draws = 0
offerBar = { Hide = function() draws = draws + 1 end, Show = function() draws = draws + 1 end }
offerText = { SetText = function() end }
messages = { SetPoint = function() end }
frame = { IsShown = function() return true end }
offers = {}
dropOffers("done")
dropOffers("watch-bags")
check("nothing to drop: no redraw", draws == 0, draws)
offer("done1", "t", "q")
draws = 0
dropOffers("done")
check("dropped one: one redraw", draws == 1 and #offers == 0, draws)
offer("recap", "Kaldığın yer", "q")
offer("watch-pet", "pet", "q", nil, nil, true)
offer("watch-ammo", "ammo", "q", nil, nil, true)
check("quiet offers go behind the recap", offers[1].key == "recap" and offers[2].key == "watch-ammo" and offers[3].key == "watch-pet", offers[1].key)
offer("level11", "Seviye", "q")
check("a normal offer still goes in front", offers[1].key == "level11", offers[1].key)
offers = {}
offer("watch-pet", "pet", "q", nil, nil, true)
offer("watch-ammo", "ammo", "q", nil, nil, true)
check("no recap: quiet offers newest first", offers[1].key == "watch-ammo", offers[1].key)
offerBar = nil

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

# offers_part holds offer/dropOffers, snapshotQuests, Feat.batchCheck and onGameEvent.
chunk = (prelude + offers_part + watch_part + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=batchtest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
text = "\n".join(static_msgs) + "\n" + text
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text or not static_ok else 0)
