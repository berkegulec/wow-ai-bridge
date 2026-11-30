"""ClaudeChat.lua travel context (Feat.travelText / Feat.hearthState / Feat.Travel): the "Travel:" context
line gives the hearth location, whether the Hearthstone is ready (or minutes left, or not in the bags),
resting, and the known flight points saved from the last flight map (TAXIMAP_OPENED: only "CURRENT" and
"REACHABLE" nodes; kept per character and merged across continents) or an explicit "flight map not
opened yet". A "New flight path discovered!" message (UI_INFO_MESSAGE) goes into the journal and the
context until the point shows up on a flight map. Suggestions: the open flight map once per session
("taxi", dropped when it closes) and the first rest in a new rest area whose hearth is elsewhere (a quiet
"inn<place>" suggestion, once per place and character, dropped when resting ends or the hearth is set).
Nothing is flown, bound or bought. Runs the real code with fakes in the Lua 5.1 DLL (same runner as
memtest.py).

Usage: python tools/lua/traveltest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()


def section(start, end):
    i = src.index(start)
    return src[i:src.index(end, i)]


api = section("function Feat.api(name, ...)", "Feat.TRAINER_MAX")
context = section("-- Ulaşım: ocak yeri, ocak taşının", "-- Banka kapları:")
travel = section("-- Ulaşım önerileri: uçuş haritası", "-- Çeviri: gelen sohbet")
feat_start = section("function Feat.start()", "\nend\n")
self_test = section("function Feat.selfTest()", "\nend\n")
build = section("function buildContext(raw)", "\nend\n")
settings = section("Feat.SETTINGS = {", "\nend -- ")
body = api + context + travel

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
local function plain(v) return v end
local DB = {}
local Feat = {}
local function charKey() return "Elune-Realm" end
local journaled = {}
local function journal(text) journaled[#journaled + 1] = text end
local now = 100000
function time() return now end
date = os.date

local timers = {}
C_Timer = { After = function(delay, fn) timers[#timers + 1] = { delay = delay, fn = fn } end }
local function runTimers()
  local t = timers
  timers = {}
  for _, x in ipairs(t) do x.fn() end
end

-- Game state
local bind, stones, cdStart, cdDuration, clock, resting, zone, sub, combat
local nodes
function GetBindLocation() return bind end
function GetItemCount(id) return id == 6948 and stones or 0 end
C_Container = { GetItemCooldown = function(id) if id == 6948 then return cdStart, cdDuration, 1 end end }
function GetTime() return clock end
function IsResting() return resting end
function GetRealZoneText() return zone end
function GetSubZoneText() return sub end
function InCombatLockdown() return combat end
function NumTaxiNodes() return #nodes end
function TaxiNodeName(i) return nodes[i][1] end
function TaxiNodeGetType(i) return nodes[i][2] end
ERR_NEWTAXIPATH = "New flight path discovered!"
local messageNames = { [281] = "ERR_NEWTAXIPATH", [282] = "ERR_QUEST_ACCEPTED_S" }
function GetGameMessageInfo(id) return messageNames[id], nil, nil end

-- Offer strip (same behaviour as the addon's offer / dropOffers, quiet included)
local offers = {}
local function offer(key, text, question, extra, run, quiet)
  if DB.offers == false then return end
  for i = #offers, 1, -1 do
    if offers[i].key == key then table.remove(offers, i) end
  end
  local at = quiet and offers[1] and offers[1].key == "recap" and 2 or 1
  table.insert(offers, at, { key = key, text = text, question = question, extra = extra })
end
local function dropOffers(prefix)
  for i = #offers, 1, -1 do
    if offers[i].key:find(prefix, 1, true) == 1 then table.remove(offers, i) end
  end
end

local function reset()
  bind, stones, cdStart, cdDuration, clock, resting, zone, sub, combat = "Dolanaar", 1, 0, 0, 5000, false, "Teldrassil", "Dolanaar", false
  nodes = {}
  DB, offers, timers, journaled, EN = {}, {}, {}, {}, nil
  if Feat.Travel then Feat.Travel.taxiOffered, Feat.Travel.ready = nil, true end
end
local function find(s, part) return s and s:find(part, 1, true) end
local function findOffer(prefix)
  for _, o in ipairs(offers) do
    if o.key:find(prefix, 1, true) == 1 then return o end
  end
end
'''

tests = r'''
local T = Feat.Travel

-- Hearth ready, no flight map yet: the explicit "not opened yet"
reset()
check("ready, no flight map", Feat.travelText() == "Ulaşım: ocak yeri Dolanaar, ocak taşı hazır; uçuş haritası henüz açılmadı: bilinen uçuş noktaları bilinmiyor (bir uçuş ustasıyla konuşunca öğrenilir)", Feat.travelText())
cdStart, cdDuration, clock = 3000, 3600, 5000
check("cooldown: minutes left (rounded up)", find(Feat.travelText(), "ocak yeri Dolanaar, ocak taşı 27 dk sonra hazır;"), Feat.travelText())
cdStart, cdDuration = 4999, 1.5
check("global cooldown counts as ready", find(Feat.travelText(), "ocak taşı hazır;"), Feat.travelText())
cdStart, cdDuration, clock = 1000, 3600, 4599.5
check("under a second left: ready", find(Feat.travelText(), "ocak taşı hazır;"), Feat.travelText())
stones = 0
check("no Hearthstone in the bags", find(Feat.travelText(), "ocak yeri Dolanaar, ocak taşı çantada yok;"), Feat.travelText())
resting = true
check("resting", find(Feat.travelText(), "; dinleniyor (han ya da şehir);"), Feat.travelText())

-- Cooldown API fallbacks
reset()
local realC = C_Container
C_Container = nil
GetItemCooldown = function(id) return 3000, 3600, 1 end
check("fallback: global GetItemCooldown", find(Feat.travelText(), "ocak taşı 27 dk sonra hazır"), Feat.travelText())
GetItemCooldown = function() error("boom") end
C_Item = { GetItemCooldown = function() return 0, 0, 1 end }
check("fallback: C_Item.GetItemCooldown before a failing global", find(Feat.travelText(), "ocak taşı hazır"), Feat.travelText())
C_Item, GetItemCooldown = nil, nil
check("no cooldown API: hearth location only", find(Feat.travelText(), "Ulaşım: ocak yeri Dolanaar; uçuş"), Feat.travelText())
local realCount = GetItemCount
GetItemCount = nil
C_Container = realC
check("no item count API: cooldown still read", find(Feat.travelText(), "ocak yeri Dolanaar, ocak taşı hazır;"), Feat.travelText())
GetItemCount = realCount
bind = nil
check("no bind location: stone only", find(Feat.travelText(), "Ulaşım: ocak taşı hazır; uçuş haritası"), Feat.travelText())
bind = ""
GetBindLocation = function() error("boom") end
check("failing GetBindLocation: no error", find(Feat.travelText(), "Ulaşım: ocak taşı hazır;"), Feat.travelText())
GetBindLocation = function() return bind end

-- Flight map opens: known nodes saved, one suggestion per session
reset()
nodes = {
  { "Rut'theran Village, Teldrassil", "REACHABLE" },
  { "Auberdine, Darkshore", "CURRENT" },
  { "Astranaar, Ashenvale", "DISTANT" },
  { "Talrendis Point, Azshara", "NONE" },
  { "Odd, Somewhere", "SOMETHINGNEW" },
  { "", "REACHABLE" },
}
T.onEvent("TAXIMAP_OPENED")
local saved = DB.taxi and DB.taxi["Elune-Realm"]
check("known nodes saved (CURRENT and REACHABLE only), sorted", saved and table.concat(saved.names, "|") == "Auberdine, Darkshore|Rut'theran Village, Teldrassil", saved and table.concat(saved.names, "|"))
check("saved with the time", saved and saved.at == now, saved and saved.at)
local o = offers[1]
check("one taxi suggestion", #offers == 1 and o.key == "taxi" and o.text == "Uçuş haritası: nereye uçayım?", o and o.text)
check("taxi question: known points only, hearth as a fallback", o and find(o.question, "bilinen uçuş noktalarımdan hangisine") and find(o.question, "ocak taşını"), o and o.question)
check("rich context on: no extra (the line is in the context)", o and o.extra == nil, o and o.extra)
check("context lists the known points with the map date", find(Feat.travelText(), "; bilinen uçuş noktaları (" .. date("%d.%m", now) .. " tarihli uçuş haritasından; sonra açılanlar eksik olabilir): Auberdine, Darkshore / Rut'theran Village, Teldrassil"), Feat.travelText())
check("unknown node types not in the context", not find(Feat.travelText(), "Astranaar") and not find(Feat.travelText(), "Odd"), Feat.travelText())
T.onEvent("TAXIMAP_CLOSED")
check("closing the map drops the suggestion", #offers == 0, #offers)
T.onEvent("TAXIMAP_OPENED")
check("second map this session: no new suggestion", #offers == 0, #offers)

-- Another continent's map: merged (known points are never forgotten)
now = now + 60
nodes = { { "Ironforge, Dun Morogh", "CURRENT" }, { "Thelsamar, Loch Modan", "REACHABLE" } }
T.onEvent("TAXIMAP_OPENED")
check("other continent merged", table.concat(DB.taxi["Elune-Realm"].names, "|") == "Auberdine, Darkshore|Ironforge, Dun Morogh|Rut'theran Village, Teldrassil|Thelsamar, Loch Modan", table.concat(DB.taxi["Elune-Realm"].names, "|"))

-- New flight path message: journal and context until it is seen on a map
reset()
DB.taxi = { ["Elune-Realm"] = { names = { "Auberdine, Darkshore" }, at = now } }
zone, sub = "Ashenvale", "Astranaar"
T.onEvent("UI_INFO_MESSAGE", 281, "New flight path discovered!")
check("new flight point journaled", journaled[1] == "uçuş noktası açtı: Astranaar", journaled[1])
check("context: discovered since the map", find(Feat.travelText(), "; sonradan açılan uçuş noktaları: Astranaar"), Feat.travelText())
T.onEvent("UI_INFO_MESSAGE", 281, "New flight path discovered!")
check("same point not added twice", #DB.taxi["Elune-Realm"].new == 1, #DB.taxi["Elune-Realm"].new)
nodes = { { "Astranaar, Ashenvale", "CURRENT" }, { "Auberdine, Darkshore", "REACHABLE" } }
T.onEvent("TAXIMAP_OPENED")
check("seen on the map: moved to the known list", #DB.taxi["Elune-Realm"].new == 0 and not find(Feat.travelText(), "sonradan"), Feat.travelText())
sub = "Auberdine"
T.onEvent("UI_INFO_MESSAGE", "New flight path discovered!")
check("old-style message (text only); already known point not added", #journaled == 3 and #DB.taxi["Elune-Realm"].new == 0, #journaled)
reset()
ERR_NEWTAXIPATH = "Yeni ucus yolu kesfedildi!" -- a translated global
sub = "Rut'theran Village"
T.onEvent("UI_INFO_MESSAGE", 999, "New flight path discovered!")
check("translated global: English text still recognized", journaled[1] == "uçuş noktası açtı: Rut'theran Village", journaled[1])
T.onEvent("UI_INFO_MESSAGE", 281, "Yeni bir yol")
check("message type name ERR_NEWTAXIPATH recognized", #journaled == 2, #journaled)
T.onEvent("UI_INFO_MESSAGE", 282, "Quest accepted: x")
T.onEvent("UI_INFO_MESSAGE", "Quest accepted: x")
check("other messages ignored", #journaled == 2, #journaled)
ERR_NEWTAXIPATH = "New flight path discovered!"
sub, zone = "", ""
T.onEvent("UI_INFO_MESSAGE", 281, "New flight path discovered!")
check("no place name: nothing", #journaled == 2, #journaled)

-- Resting in a new rest area whose hearth is elsewhere: one quiet suggestion
reset()
zone, sub, resting = "Darkshore", "Auberdine", true
offer("recap", "Kaldığın yer", "q")
T.onEvent("PLAYER_UPDATE_RESTING")
local inn = findOffer("inn")
check("inn suggestion", inn and inn.key == "innDarkshore > Auberdine" and inn.text == "Dinlenme yeri: Auberdine. Ocağı buraya bağlayayım mı?", inn and inn.text)
check("inn suggestion is quiet: behind the recap", offers[1].key == "recap" and offers[2] == inn, offers[1].key)
check("inn question names the place and the current hearth", inn and find(inn.question, "Dinlenme yerine geldim: Auberdine (Darkshore). Ocak yerim şu an: Dolanaar."), inn and inn.question)
resting = false
T.onEvent("PLAYER_UPDATE_RESTING")
check("leaving the rest area drops it", findOffer("inn") == nil and offers[1].key == "recap", #offers)
resting = true
T.onEvent("PLAYER_UPDATE_RESTING")
check("same place again: not offered", findOffer("inn") == nil, #offers)
zone, sub = "Teldrassil", "Dolanaar"
T.onEvent("PLAYER_UPDATE_RESTING")
check("hearth already here: not offered", findOffer("inn") == nil, #offers)
bind, zone, sub = "Darnassus", "Darnassus", "Craftsmen's Terrace"
T.onEvent("PLAYER_UPDATE_RESTING")
check("city whose name is the hearth: not offered", findOffer("inn") == nil, #offers)
bind, zone, sub = "Dolanaar", "Ashenvale", "Astranaar"
combat = true
T.onEvent("PLAYER_UPDATE_RESTING")
check("in combat: nothing", findOffer("inn") == nil and not DB.innSeen["Elune-Realm"]["Ashenvale > Astranaar"], #offers)
combat = false
T.onEvent("PLAYER_UPDATE_RESTING")
check("after combat: offered", findOffer("innAshenvale > Astranaar") ~= nil, #offers)
bind = "Astranaar"
T.onEvent("HEARTHSTONE_BOUND")
check("hearth set: inn suggestion dropped, journaled", findOffer("inn") == nil and journaled[#journaled] == "ocağı bağladı: Astranaar", journaled[#journaled])

-- Login: the rest area you log in at only becomes "seen"
reset()
T.ready = nil
zone, sub, resting = "Darkshore", "Auberdine", true
T.onEvent("PLAYER_UPDATE_RESTING")
check("before ready: no suggestion, place seen", #offers == 0 and DB.innSeen["Elune-Realm"]["Darkshore > Auberdine"], #offers)
T.ready = true
T.onEvent("PLAYER_UPDATE_RESTING")
check("seen at login: not offered later", #offers == 0, #offers)

-- Settings: travel suggestions off, offers off, rich context off
reset()
DB.travelOffer = false
nodes = { { "Auberdine, Darkshore", "CURRENT" } }
T.onEvent("TAXIMAP_OPENED")
zone, sub, resting = "Darkshore", "Auberdine", true
T.onEvent("PLAYER_UPDATE_RESTING")
check("travel suggestions off: nothing offered, points still saved", #offers == 0 and #DB.taxi["Elune-Realm"].names == 1, #offers)
reset()
DB.offers = false
nodes = { { "Auberdine, Darkshore", "CURRENT" } }
T.onEvent("TAXIMAP_OPENED")
check("offers off: nothing, and the session's taxi suggestion is not used up", #offers == 0 and not T.taxiOffered, #offers)
reset()
DB.richContext = false
nodes = { { "Auberdine, Darkshore", "CURRENT" } }
T.onEvent("TAXIMAP_OPENED")
check("rich context off: the travel line goes as the extra", offers[1] and find(offers[1].extra, "Ulaşım: ocak yeri Dolanaar") and find(offers[1].extra, "Auberdine, Darkshore"), offers[1] and offers[1].extra)
zone, sub, resting = "Darkshore", "Auberdine", true
T.onEvent("PLAYER_UPDATE_RESTING")
check("rich context off: inn suggestion carries it too", findOffer("inn") and find(findOffer("inn").extra, "Ulaşım: "), #offers)

-- Cap on the list
reset()
nodes = {}
for i = 1, 45 do nodes[i] = { string.format("Point %02d, Zone", i), "REACHABLE" } end
T.onEvent("TAXIMAP_OPENED")
local text = Feat.travelText()
check("at most 40 names, the rest counted", find(text, "Point 40, Zone (+5 nokta daha)") and not find(text, "Point 41"), text)

-- Missing taxi APIs: silent
reset()
local realNum = NumTaxiNodes
NumTaxiNodes = nil
check("missing NumTaxiNodes: no error, nothing", pcall(T.onEvent, "TAXIMAP_OPENED") and #offers == 0 and DB.taxi == nil, #offers)
NumTaxiNodes = function() error("boom") end
check("failing NumTaxiNodes: no error, nothing", pcall(T.onEvent, "TAXIMAP_OPENED") and #offers == 0, #offers)
NumTaxiNodes = realNum
nodes = { { "Auberdine, Darkshore", "CURRENT" } }
local realType = TaxiNodeGetType
TaxiNodeGetType = nil
T.onEvent("TAXIMAP_OPENED")
check("missing TaxiNodeGetType: nothing counted as known", #offers == 0 and DB.taxi == nil, #offers)
TaxiNodeGetType = realType
local realRest = IsResting
IsResting = nil
check("missing IsResting: no error", pcall(T.onEvent, "PLAYER_UPDATE_RESTING") and #offers == 0, #offers)
IsResting = realRest

-- English
reset()
EN = loadEN()
cdStart, cdDuration, clock, resting = 3000, 3600, 5000, true
DB.taxi = { ["Elune-Realm"] = { names = { "Auberdine, Darkshore" }, new = { "Astranaar" }, at = now } }
check("EN line", Feat.travelText() == "Travel: hearth set to Dolanaar, Hearthstone ready in 27 min; resting (inn or city); known flight points (from the flight map seen on "
  .. date("%d.%m", now) .. "; ones learned later may be missing): Auberdine, Darkshore; flight points discovered since: Astranaar", Feat.travelText())
DB.taxi = nil
stones = 0
check("EN no map, no stone", Feat.travelText() == "Travel: hearth set to Dolanaar, no Hearthstone in the bags; resting (inn or city); flight map not opened yet: known flight points unknown (talking to a flight master records them)", Feat.travelText())
zone, sub = "Darkshore", "Auberdine"
T.onEvent("PLAYER_UPDATE_RESTING")
check("EN inn suggestion", findOffer("inn") and findOffer("inn").text == "Rest area: Auberdine. Set my hearth here?", findOffer("inn") and findOffer("inn").text)
EN = nil

-- /ai test line
reset()
local rows = {}
local function add(ok, name, detail) rows[#rows + 1] = { ok = ok, name = name, detail = detail } end
T.report(add)
check("/ai test: no map yet", rows[1] and rows[1].name == "Ulaşım" and rows[1].ok == "info" and rows[1].detail == "ocak yeri Dolanaar; ocak taşı hazır; uçuş haritası henüz açılmadı", rows[1] and rows[1].detail)
DB.taxi = { ["Elune-Realm"] = { names = { "A", "B", "C" }, at = 0 } }
C_Container = nil
rows = {}
T.report(add)
check("/ai test: points and unreadable stone", rows[1] and find(rows[1].detail, "ocak yeri Dolanaar; ocak taşı okunamadı; uçuş noktaları: 3 ("), rows[1] and rows[1].detail)
C_Container = realC

-- Event frame and the login timer
reset()
T.ready = nil
local registered, handler = {}, nil
function CreateFrame()
  return {
    RegisterEvent = function(self, e) registered[#registered + 1] = e end,
    SetScript = function(self, name, fn) handler = fn end,
  }
end
zone, sub, resting = "Darkshore", "Auberdine", true
T.start()
check("events registered", table.concat(registered, ",") == "TAXIMAP_OPENED,TAXIMAP_CLOSED,UI_INFO_MESSAGE,PLAYER_UPDATE_RESTING,HEARTHSTONE_BOUND", table.concat(registered, ","))
check("login timer", #timers == 1 and timers[1].delay == 10 and not T.ready, #timers)
runTimers()
check("login timer: ready, login rest area only seen", T.ready and #offers == 0 and DB.innSeen["Elune-Realm"]["Darkshore > Auberdine"], #offers)
nodes = { { "Auberdine, Darkshore", "CURRENT" } }
handler(nil, "TAXIMAP_OPENED")
check("event frame drives the suggestion", offers[1] and offers[1].key == "taxi", #offers)
handler(nil, "UI_INFO_MESSAGE", 281, "New flight path discovered!")
check("event frame passes both message arguments", journaled[1] == "uçuş noktası açtı: Auberdine", journaled[1])

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

problems = []
if "Feat.Travel.start" not in feat_start:
    problems.append("Feat.start does not start Feat.Travel")
if "Feat.Travel.report" not in self_test:
    problems.append("Feat.selfTest does not show the travel line")
if "Feat.travelText" not in build:
    problems.append("buildContext does not include Feat.travelText")
if "DB.travelOffer" not in settings:
    problems.append("the settings window has no travel suggestions row")
for bad in ("TakeTaxiNode(", "ConfirmBinder(", "ConfirmBinder ", "UseItemByName(", "UseContainerItem("):
    if bad in src:
        problems.append("the addon calls " + bad.rstrip("( ") + " (it must never fly, bind or use items)")

locale_src = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Locale_en.lua"), encoding="utf-8").read()
# loadEN() returns the English table (Locale_en.lua run as a function body with its "..." arguments)
loader = "local EN local function loadEN() local function chunk(...) " + locale_src + " end local ns = {} chunk(nil, ns) return ns.EN end "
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
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=traveltest")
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
