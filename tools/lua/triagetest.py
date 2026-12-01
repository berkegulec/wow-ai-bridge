"""ClaudeChat.lua quest tags and quest log triage (Feat.questInfo, Feat.questColor, questText,
Feat.Triage): every quest in the log gets its suggested group size, elite / other tag and the
game's difficulty color (Classic GetQuestLogTitle with the group size or the old tag text as its
3rd value, C_QuestLog.GetInfo, GetQuestTagInfo both ways, GetQuestDifficultyColor by identity or
by RGB, the level-difference fallback); the context line carries the tags behind a legend (no
legend without tags). The "triage" suggestion: nothing at login, one quiet suggestion when the
log reaches max - 5 (behind the recap), no repeat for the same count, a higher count only after
AGAIN, dropped below the threshold, setting and offers off, the quest-count fallbacks. The app's
`tri` list: only quests in the log, the four tags, | removed and the reason cut; tags kept per
character, a later run overwrites, turn-in / QUEST_REMOVED / IsOnQuest == false forget them
(never just being missing from the list, as under a collapsed header). "drop" only opens the
quest in the quest log (selectQuest noWatch: no AddQuestWatch, nothing in combat); the addon
never abandons a quest.

Part 2 loads the whole addon on the uitest.py mocks: the Add menu shows the colored level, the
tags and the triage mark; right click opens the quest without watching it; "Defterimi ayıkla"
asks with `tri=true` and the tagged context; an answer's `tri` list is applied with its chat
lines; the guide shows a step's tag; /ai test reports the 3rd GetQuestLogTitle value.

Usage: python tools/lua/triagetest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import re
import sys

src = open(sys.argv[1], encoding="utf-8").read()
quest_part = src[src.index("-- Quest tags: suggested group size"):src.index("-- Gizli değer (Midnight)")]
select_part = src[src.index("-- Görev defterindeki sırası (yoksa nil)."):src.index("-- \"Haritada göster\" noktası hangi görevle ilgili")]
offers_part = src[src.index("local offers = {} -- en yenisi başta"):src.index("-- Görev ödülü önerisi:")]
triage_part = src[src.index("-- Quest log triage: when the log is nearly full"):src.index("local lastZone, lastInstance, lastDeathOffer")]
menu_part = src[src.index("local function questMenu()"):src.index("local function quickMenu()")]

static_ok = True
static_msgs = []


def static(label, ok):
    global static_ok
    static_ok = static_ok and ok
    static_msgs.append(("OK    " if ok else "FAIL  ") + label)


code_only = re.sub(r"--[^\n]*", "", src)
static("the addon never abandons a quest (no AbandonQuest / SetAbandonQuest)",
       "AbandonQuest" not in code_only)
static("triage code makes no gameplay or chat calls",
       not any(bad in re.sub(r"--[^\n]*", "", triage_part) for bad in ("SendChatMessage", "AcceptQuest", "CompleteQuest", "GetQuestReward", "CastSpell")))
static("Add menu right click opens the quest without watching it", "selectQuest(q, false, true)" in menu_part)
static("QUEST_REMOVED is registered", '"QUEST_REMOVED"' in offers_part)

lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p


def run(chunk_text, name):
    chunk = chunk_text.encode("utf-8")
    L = lua.luaL_newstate()
    lua.luaL_openlibs(L)
    r = lua.luaL_loadbuffer(L, chunk, len(chunk), name.encode())
    if r == 0:
        r = lua.lua_pcall(L, 0, 1, 0)
    res = lua.lua_tolstring(L, -1, None)
    text = res.decode("utf-8", "replace") if res else "(empty)"
    return r, text


# ---- Part 1: the real code pieces with fakes ---------------------------------------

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
local function utf8sub(text, maxChars)
  local count, i, len = 0, 1, #text
  while i <= len do
    count = count + 1
    if count > maxChars then return text:sub(1, i - 1) .. "..." end
    local c = text:byte(i)
    i = i + (c >= 240 and 4 or c >= 224 and 3 or c >= 192 and 2 or 1)
  end
  return text
end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local MAX_QUESTS = 25
local DB = {}
local Feat = {}
local Death = {}
local Remind = { check = function() end }
local Guide = { turnedIn = function() end }
local asked = {}
local function ask(q) asked[#asked + 1] = q end
local shown = {}
local function display(kind, text) shown[#shown + 1] = text end
local function plain(s) return s end
local function journal() end
local key = "Elune-Realm"
local function charKey() return key end
function Feat.atBottom() return true end
function Feat.follow() end
function Feat.updateMini() end
function Feat.later() end
local now = 1800000000
function time() return now end
function GetTime() return now end
local combat = false
function InCombatLockdown() return combat end
C_Timer = { After = function(_, fn) fn() end }
function CreateFrame()
  local f = {}
  function f.RegisterEvent() end
  function f.SetScript() end
  return f
end
local playerLevel = 12
function UnitLevel() return playerLevel end

-- Classic quest log: { title, level, group (3rd value), header, complete, id }
local entries = {}
local withQuestCount = true
function GetNumQuestLogEntries()
  local q = 0
  for _, e in ipairs(entries) do if not e.header then q = q + 1 end end
  if withQuestCount then return #entries, q end
  return #entries
end
function GetQuestLogTitle(i)
  local e = entries[i]
  if not e then return nil end
  return e.title, e.level, e.third, e.header, false, e.done and 1 or nil, 0, e.id
end
function GetNumQuestLeaderBoards() return 0 end
function GetQuestLogLeaderBoard() end
local tags = {}
function GetQuestTagInfo(id) local t = tags[id] if t then return t[1], t[2] end end
ELITE = "Elite"
MAX_QUESTLOG_QUESTS = 20
C_QuestLog = {}

-- The game's colors: the real one returns one of these tables (by level difference)
QuestDifficultyColors = {
  impossible = { r = 1, g = 0.1, b = 0.1 }, verydifficult = { r = 1, g = 0.5, b = 0.25 },
  difficult = { r = 1, g = 1, b = 0 }, standard = { r = 0.25, g = 0.75, b = 0.25 },
  trivial = { r = 0.5, g = 0.5, b = 0.5 }, header = { r = 0.7, g = 0.7, b = 0.7 },
}
local copyColors = false
function GetQuestDifficultyColor(level)
  local d = level - playerLevel
  local k = d >= 5 and "impossible" or d >= 3 and "verydifficult" or d >= -2 and "difficult" or -d <= 8 and "standard" or "trivial"
  local c = QuestDifficultyColors[k]
  if copyColors then return { r = c.r, g = c.g, b = c.b } end
  return c
end
local function setLog(list)
  entries = {}
  for _, e in ipairs(list) do entries[#entries + 1] = e end
end
'''

tests = r'''
local function find(k)
  for _, o in ipairs(offers) do
    if o.key == k then return o end
  end
end
local function byId(list, id) for _, q in ipairs(list) do if q.id == id then return q end end end

-- Classic path: group size as the 3rd value, tags from GetQuestTagInfo, colors by identity
setLog({
  { title = "Darkshore", header = true },
  { title = "The Fall of Ameth'Aran", level = 19, third = 0, id = 1001 },
  { title = "Beached Sea Turtle", level = 12, third = 0, id = 1002 },
  { title = "The Absent Minded Prospector", level = 15, third = 3, id = 1003 },
  { title = "Blackfathom Villainy", level = 27, third = 5, id = 1004 },
  { title = "Washed Ashore", level = 3, third = 0, id = 1005 },
  { title = "Bashal'Aran", level = 11, third = 0, id = 1006, done = true },
})
tags[1003] = { 1, "Elite" }
tags[1004] = { 81, "Dungeon" }
local log1 = questLog()
check("headers skipped", #log1 == 6, #log1)
local q3, q4 = byId(log1, 1003), byId(log1, 1004)
check("group size from the 3rd value", q3.group == 3 and q4.group == 5 and byId(log1, 1001).group == nil, tostring(q3.group))
check("elite tag (GetQuestTagInfo 'Elite')", q3.elite == true and q3.tag == nil, tostring(q3.elite))
check("other tag kept as the game's text", q4.tag == "Dungeon" and not q4.elite, tostring(q4.tag))
check("colors: red, yellow, orange, gray", byId(log1, 1001).color == "red" and byId(log1, 1002).color == "yellow"
  and q3.color == "orange" and byId(log1, 1005).color == "gray", byId(log1, 1005).color)
check("green inside the game's green range", byId(log1, 1006).color == "yellow" and Feat.questColor(5) == "green", Feat.questColor(5))

-- A color table copied by the game (no identity) still maps by RGB
copyColors = true
check("color by RGB when not the same table", Feat.questColor(19) == "red" and Feat.questColor(15) == "orange" and Feat.questColor(5) == "green", Feat.questColor(15))
copyColors = false

-- Fallback without GetQuestDifficultyColor: level difference, Classic green range (12 -> 6)
local gdc = GetQuestDifficultyColor
GetQuestDifficultyColor = nil
check("fallback red / orange / yellow", Feat.questColor(17) == "red" and Feat.questColor(15) == "orange" and Feat.questColor(10) == "yellow", Feat.questColor(15))
check("fallback green and gray", Feat.questColor(6) == "green" and Feat.questColor(5) == "gray", Feat.questColor(5))
GetQuestGreenRange = function() return 9 end
check("fallback uses GetQuestGreenRange", Feat.questColor(3) == "green" and Feat.questColor(2) == "gray", Feat.questColor(2))
GetQuestGreenRange = nil
playerLevel = 0
check("no player level, no color", Feat.questColor(10) == nil)
playerLevel = 12
check("no level, no color", Feat.questColor(nil) == nil and Feat.questColor(0) == nil)
GetQuestDifficultyColor = gdc

-- Old clients: the tag text is the 3rd value; GetQuestTagInfo missing
local gqti = GetQuestTagInfo
GetQuestTagInfo = nil
setLog({ { title = "Old Elite", level = 12, third = "Elite", id = 2001 }, { title = "Old Group", level = 12, third = "Group", id = 2002 } })
local old = questLog()
check("old client: 'Elite' text -> elite", old[1].elite == true and old[1].group == nil, tostring(old[1].elite))
check("old client: other text -> tag", old[2].tag == "Group" and not old[2].elite, tostring(old[2].tag))
GetQuestTagInfo = function() error("boom") end
setLog({ { title = "Broken API", level = 12, third = 0, id = 2003 } })
local broken = questLog()
check("GetQuestTagInfo error: quest still listed, no tag", #broken == 1 and broken[1].tag == nil and not broken[1].elite and broken[1].color == "yellow", #broken)
GetQuestTagInfo = gqti

-- C_QuestLog path: suggestedGroup, difficultyLevel, tag info as a table
C_QuestLog = {
  GetNumQuestLogEntries = function() return 3, 2 end,
  GetInfo = function(i)
    return ({ { title = "Zone", isHeader = true },
      { title = "Retail Elite", level = 12, difficultyLevel = 16, questID = 3001, suggestedGroup = 2 },
      { title = "Retail Plain", level = 12, questID = 3002, suggestedGroup = 0 } })[i]
  end,
  GetQuestTagInfo = function(id) if id == 3001 then return { tagID = 1, tagName = "Elite" } end end,
  IsComplete = function() return false end,
}
local modern = questLog()
check("C_QuestLog: group, elite, color from difficultyLevel", #modern == 2 and modern[1].group == 2 and modern[1].elite
  and modern[1].color == "orange" and modern[2].group == nil and modern[2].color == "yellow", modern[1] and modern[1].color)
C_QuestLog = {}

-- Context line: legend and tags; none without tags
setLog({
  { title = "The Absent Minded Prospector", level = 15, third = 3, id = 1003 },
  { title = "Beached Sea Turtle", level = 12, third = 0, id = 1002 },
})
local text = questText()
check("context legend in front of the quest log", text:find("Görev defteri (etiketler: [grup N] önerilen kişi sayısı, [elit] elit görev, renk oyunun sana göre zorluk rengi): ", 1, true) == 1, text)
check("context tags after the id", text:find("[15] The Absent Minded Prospector (id 1003) [grup 3] [elit] [turuncu]", 1, true)
  and text:find("[12] Beached Sea Turtle (id 1002) [sarı]", 1, true), text)
GetQuestDifficultyColor, playerLevel = nil, 0
setLog({ { title = "Plain", level = 12, third = 0, id = 1 } })
tags[1] = nil
text = questText()
check("no tags: plain header", text == "Görev defteri: [12] Plain (id 1)", text)
GetQuestDifficultyColor, playerLevel = gdc, 12

-- Triage suggestion ------------------------------------------------------------
local function fill(n)
  local list = {}
  for i = 1, n do list[i] = { title = "Quest " .. i, level = 12, third = 0, id = 5000 + i } end
  setLog(list)
end
local T = Feat.Triage
fill(16)
T.check(true)
check("login with 16/20: no suggestion, count recorded", not find("triage") and T.shown and T.shown.n == 16, #offers)
T.check()
check("same count: nothing", not find("triage"), #offers)
offer("recap", "Kaldığın yer", "q")
fill(17)
T.check()
local o = find("triage")
check("17/20 after login: suggestion right away", o and o.text == "Görev defterin dolmak üzere (17/20): ayıklayayım mı?", o and o.text)
check("quiet: behind the recap", offers[1].key == "recap" and offers[2].key == "triage", offers[1].key)
check("question starts with the triage words", o and T.wanted(o.question) and o.question:find("şimdi / sonra / grup / bırak", 1, true), o and o.question)
check("no extra context (the quest log is in every context)", o and o.extra == nil)
dropOffers("triage")
fill(18)
T.check()
check("18 soon after: not again", not find("triage"), #offers)
now = now + T.AGAIN + 1
T.check()
o = find("triage")
check("18 after AGAIN: suggested again", o and o.text:find("(18/20)", 1, true), o and o.text)
fill(14)
T.check()
check("below max - FREE_LEFT: suggestion dropped", not find("triage"), #offers)
fill(15)
now = now + T.AGAIN + 1
T.check()
check("15/20 again later: suggested", find("triage") ~= nil, #offers)
dropOffers("triage")
DB.triageOffer = false
fill(19)
now = now + T.AGAIN + 1
T.check()
check("setting off: nothing", not find("triage"), #offers)
DB.triageOffer = nil
DB.offers = false
T.check()
check("offers off: nothing", not find("triage"), #offers)
DB.offers = nil
withQuestCount = false
fill(19)
check("no quest count from the API: questLog() is counted", select(1, T.counts()) == 19, select(1, T.counts()))
withQuestCount = true
C_QuestLog = { GetMaxNumQuestsCanAccept = function() return 25 end }
check("max from C_QuestLog.GetMaxNumQuestsCanAccept", select(2, T.counts()) == 25, select(2, T.counts()))
C_QuestLog = {}
MAX_QUESTLOG_QUESTS = nil
check("max falls back to 20", select(2, T.counts()) == 20, select(2, T.counts()))
MAX_QUESTLOG_QUESTS = 20
offers = {}

-- Asking: the click asks, nothing by itself
check("wanted: Turkish and English, not other questions", T.wanted(T.question()) and T.wanted("  Sort my quest log: x")
  and T.wanted("Görev defterimi ayıkla: kısa") and not T.wanted("Defterim dolu, ne yapayım?"))
check("nothing asked before a click", #asked == 0, #asked)
T.ask()
check("ask() asks the triage question", asked[1] == T.question(), asked[1])

-- The app's tri list
setLog({
  { title = "The Absent Minded Prospector", level = 15, third = 3, id = 1003 },
  { title = "Beached Sea Turtle", level = 12, third = 0, id = 1002 },
  { title = "Washed Ashore", level = 3, third = 0, id = 1005 },
  { title = "Bashal'Aran", level = 11, third = 0, id = 1006 },
})
offer("triage", "x", "q")
shown = {}
local n = T.apply({
  { id = 1003, tag = "group", note = "Elit, 3 |cffff0000kişiyle|r   git" },
  { id = 1002, tag = "now", note = "" },
  { id = 1005, tag = "drop", note = string.rep("ç", 100) },
  { id = 9999, tag = "now", note = "not in the log" },
  { id = 1006, tag = "maybe", note = "bad tag" },
  "junk", { tag = "now" },
})
local t = DB.triage and DB.triage[key]
check("3 tags kept (only quests in the log, the four tags)", n == 3 and t and t[1003] and t[1002] and t[1005] and not t[9999] and not t[1006], n)
check("tag and time stored", t[1003].tag == "group" and t[1003].at == now and t[1002].tag == "now", t[1003].tag)
check("reason: | removed, spaces squeezed, cut to 80 letters", t[1003].note == "Elit, 3 cffff0000kişiyler git"
  and t[1005].note == string.rep("ç", 80) .. "..." and t[1002].note == nil, t[1003].note)
check("triage suggestion dropped", not find("triage"), #offers)
check("chat lines: count and drop list", shown[1] == "Etiketlenen görev: 3. Etiketler Ekle menüsünde, rehberde ve bağlamda görünür."
  and shown[2] and shown[2]:find("Bırakman önerilen görevler: Washed Ashore.", 1, true) and shown[2]:find("sağ tıkla", 1, true), shown[2])
check("nothing valid: no lines, nothing stored", T.apply({ { id = 1, tag = "now" } }) == 0 and #shown == 2 and T.apply(nil) == 0, #shown)
T.apply({ { id = 1002, tag = "later", note = "uzak" } })
check("later run overwrites one, keeps the others", t[1002].tag == "later" and t[1003].tag == "group" and t[1005].tag == "drop", t[1002].tag)
key = "Other-Realm"
check("per character", T.get(1003) == nil and T.mark(1003) == "")
key = "Elune-Realm"
check("marks: colored tag in front", T.mark(1003) == "|cffffd200[grup]|r " and T.mark(1002) == "|cff6fb6ff[sonra]|r "
  and T.mark(1005) == "|cffff7060[bırak]|r " and T.mark(1006) == "", T.mark(1003))
check("mark by title (guide)", T.markTitle("Washed Ashore") == "|cffff7060[bırak]|r " and T.markTitle("Nope") == "" and T.markTitle(nil) == "")
text = questText()
check("context carries the triage tag", text:find("(id 1002) [sarı] (ayıklama: sonra)", 1, true), text)

-- Forgetting: turn-in, QUEST_REMOVED, IsOnQuest == false; never just because it is not listed
onGameEvent("QUEST_TURNED_IN", 1002)
check("turn-in forgets", T.get(1002) == nil and T.get(1003) ~= nil)
onGameEvent("QUEST_REMOVED", 1005)
check("QUEST_REMOVED forgets", T.get(1005) == nil)
t[1006] = { tag = "now", at = now }
setLog({})
T.check()
check("missing from questLog() (collapsed header): kept", T.get(1003) ~= nil and T.get(1006) ~= nil)
C_QuestLog = { IsOnQuest = function(id) return id ~= 1006 end }
t[1009] = { tag = "later", at = now - T.KEEP - 1 }
T.check(true)
check("login check does not prune", T.get(1006) ~= nil)
T.check()
check("IsOnQuest false: pruned; true: kept (even when old)", T.get(1006) == nil and T.get(1003) ~= nil and T.get(1009) ~= nil)
t[1009] = nil
C_QuestLog = {}
t[1007] = { tag = "later", at = now - T.KEEP - 1 }
t[1008] = { tag = "later", at = now - T.KEEP + 60 }
T.check()
check("no IsOnQuest: only tags older than KEEP go", T.get(1007) == nil and T.get(1008) ~= nil and T.get(1003) ~= nil)
t[1008] = nil

-- /ai test line
setLog({ { title = "Darkshore", header = true }, { title = "The Absent Minded Prospector", level = 15, third = 3, id = 1003 } })
local rep
T.report(function(ok, name, detail) rep = { ok, name, detail } end)
check("report line", rep and rep[1] == "info" and rep[2] == "Görev etiketleri"
  and rep[3] == "defter 1/20; grup 1, elit 1, renkli 1; ayıklama etiketi 1; GetQuestLogTitle 3. değer: number 3", rep and rep[3])

-- "drop" opens the quest without watching it
local watched, opened = {}, {}
function GetQuestLogIndexByID(id) return id == 1003 and 2 or 0 end
function AddQuestWatch(i) watched[#watched + 1] = i end
QuestMapFrame_OpenToQuestDetails = nil
function QuestLog_OpenToQuest(i) opened[#opened + 1] = i end
check("noWatch: opened, not watched", selectQuest({ id = 1003, title = "x" }, false, true) and #watched == 0 and opened[1] == 2, #watched)
selectQuest({ id = 1003, title = "x" }, false)
check("normal select still watches", watched[1] == 2, watched[1])
combat = true
opened = {}
selectQuest({ id = 1003, title = "x" }, false, true)
check("in combat: nothing opened", #opened == 0, #opened)
combat = false
shown = {}
check("quest gone: says so", selectQuest({ id = 4040, title = "Gone" }, false, true) == false and shown[1]:find("Gone", 1, true), shown[1])

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

r1, text1 = run(prelude + quest_part + select_part + offers_part + tests, "=triagetest")

# ---- Part 2: the whole addon on the uitest.py mocks ---------------------------------

ui = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "uitest.py"), encoding="utf-8").read()
start = ui.index("prelude = r'''") + len("prelude = r'''")
ui_prelude = ui[start:ui.index("'''", start)]
ui_prelude = ui_prelude.replace("local reloaded", 'LOCALE = "trTR"\nlocal reloaded')

ui_tests = r'''
local failed = 0
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end

-- Classic quest log for the whole addon
local entries = {
  { title = "Darkshore", header = true },
  { title = "The Absent Minded Prospector", level = 20, third = 3, id = 1003 },
  { title = "Beached Sea Turtle", level = 17, third = 0, id = 1002 },
  { title = "Washed Ashore", level = 9, third = 0, id = 1005 },
}
local noField = { GetInfo = true, GetNumQuestLogEntries = true, GetQuestTagInfo = true, GetLogIndexForQuestID = true,
  IsOnQuest = true, GetMaxNumQuestsCanAccept = true, AddQuestWatch = true, GetTitleForQuestID = true }
C_QuestLog = setmetatable({}, { __index = function(_, k) if noField[k] then return nil end return loose end })
function GetNumQuestLogEntries() return #entries, #entries - 1 end
function GetQuestLogTitle(i)
  local e = entries[i]
  if not e then return nil end
  return e.title, e.level, e.third, e.header, false, nil, 0, e.id
end
function GetNumQuestLeaderBoards() return 0 end
function GetQuestTagInfo(id) if id == 1003 then return 1, "Elite" end end
GetQuestDifficultyColor = false
QuestDifficultyColors = false
GetQuestGreenRange = false
MAX_QUESTLOG_QUESTS = 20
ELITE = "Elite"
local watched, opened = {}, {}
function GetQuestLogIndexByID(id) for i, e in ipairs(entries) do if e.id == id then return i end end return 0 end
function AddQuestWatch(i) watched[#watched + 1] = i end
QuestMapFrame_OpenToQuestDetails = false
function QuestLog_OpenToQuest(i) opened[#opened + 1] = i end

local loader
for _, f in ipairs(frames) do
  if f._events and f._events.ADDON_LOADED then loader = f end
end
fire(loader, "OnEvent", "ADDON_LOADED", "ClaudeChat")
fire(loader, "OnEvent", "PLAYER_LOGIN")
runTimers()
local DB = ClaudeChatDB
local chat
for _, f in ipairs(frames) do if f._kind == "ScrollingMessageFrame" then chat = f end end
local function lines() return chat._lines or {} end
local function pendingQuestion()
  for id, p in pairs(DB.pending) do if not p.kind then return id, p end end
end
local addButton
for _, f in ipairs(frames) do if f._kind == "Button" and f._text == "Ekle" then addButton = f end end
check("Add button found", addButton ~= nil)
local function menuRows()
  local rows = {}
  for _, b in ipairs(ClaudeChatMenu and ClaudeChatMenu.buttons or {}) do
    if b._shown then rows[#rows + 1] = b end
  end
  return rows
end
local function row(pattern)
  for _, b in ipairs(menuRows()) do
    if b.text._text:find(pattern, 1, true) then return b end
  end
end
local function openAdd()
  if ClaudeChatMenu and ClaudeChatMenu._shown then ClaudeChatMenu:Hide() end
  addButton:Click()
end

-- Add menu: colored level (UnitLevel 17: 20 orange, 17 yellow, 9 gray), group and elite tags
openAdd()
local prospector, turtle, ashore = row("The Absent Minded Prospector"), row("Beached Sea Turtle"), row("Washed Ashore")
check("menu: level in difficulty color, group and elite after the title",
  prospector and prospector.text._text == "|cffff8040[20 zor]|r The Absent Minded Prospector [grup 3] [elit]", prospector and prospector.text._text)
check("menu: yellow and gray levels", turtle and turtle.text._text:find("|cffffff00[17]|r", 1, true) == 1
  and ashore and ashore.text._text:find("|cff808080[9 gri]|r", 1, true) == 1, ashore and ashore.text._text)
check("menu: triage item and right-click hint", row("Defterimi ayıkla: şimdi / sonra / grup / bırak") ~= nil
  and row("(Sağ tık: görevi oyunun görev defterinde aç)") ~= nil)

-- Right click: opens the quest in the quest log, does not watch it
ashore:Click("RightButton")
check("right click opens without watching", opened[1] == 4 and #watched == 0, tostring(opened[1]) .. "/" .. #watched)
openAdd()
row("Washed Ashore"):Click("LeftButton")
local token
for _, f in ipairs(frames) do
  if f._kind == "EditBox" and tostring(f._text):find("[Görev: Washed Ashore]", 1, true) then token = f._text end
end
check("left click still adds the quest to the question box", token ~= nil and #watched == 0, token)

-- "Defterimi ayıkla": asks with tri and the tagged context
openAdd()
row("Defterimi ayıkla"):Click("LeftButton")
runTimers()
local qid = pendingQuestion()
local payload = K.lastPayload or ""
check("triage question sent with tri=true", qid and payload:find("tri=true", 1, true) and payload:find("q=Görev defterimi ayıkla:", 1, true), payload:sub(1, 200))
check("context has the legend and the tags", payload:find("Görev defteri (etiketler:", 1, true)
  and payload:find("(id 1003) [grup 3] [elit] [turuncu]", 1, true), payload:match("Görev defteri[^;]*"))

-- The answer's tri list
K.onInbox({ answers = { { id = qid, ok = true, text = "Önce kaplumbağa; Prospector grup ister.",
  tri = { { id = 1003, tag = "group", note = "Elit" }, { id = 1002, tag = "now", note = "yakında" }, { id = 1005, tag = "drop", note = "gri" } } } } })
runTimers()
local key
for k in pairs(DB.triage or {}) do key = k end
local t = key and DB.triage[key]
check("tags saved for the character", t and t[1003].tag == "group" and t[1002].tag == "now" and t[1005].tag == "drop", key)
local saw, sawDrop
for _, l in ipairs(lines()) do
  saw = saw or l:find("Etiketlenen görev: 3.", 1, true)
  sawDrop = sawDrop or l:find("Bırakman önerilen görevler: Washed Ashore.", 1, true)
end
check("chat lines after the answer", saw and sawDrop)
openAdd()
check("menu: triage marks in front", row("The Absent Minded Prospector").text._text:find("|cffffd200[grup]|r ", 1, true) == 1
  and row("Washed Ashore").text._text:find("|cffff7060[bırak]|r ", 1, true) == 1, row("Washed Ashore").text._text)

-- A normal question: no tri; the context carries the triage tag
SlashCmdList.CLAUDECHAT("Sırada ne var?")
runTimers()
payload = K.lastPayload or ""
check("normal question: no tri", not payload:find("tri=", 1, true) and payload:find("(ayıklama: grup)", 1, true), payload:match("Görev defteri[^;]*"))

-- Guide steps show their quest's tag
local gid = pendingQuestion()
DB.pending[gid] = nil
SlashCmdList.CLAUDECHAT("Rehber: sıradaki plan")
runTimers()
gid = pendingQuestion()
K.onInbox({ answers = { { id = gid, ok = true, text = "Plan.", steps = { { t = "Kaplumbağayı bul", quest = "Beached Sea Turtle" }, { t = "Prospector için grup kur", quest = "The Absent Minded Prospector" } } } } })
runTimers()
local g = ClaudeChatGuide
check("guide: next step with its tag", g and g.rows[1].text._text:find("[şimdi]", 1, true) and g.rows[2].text._text:find("[grup]", 1, true), g and g.rows[1].text._text)

-- Guide window: minimize keeps the title and the next step; Clear drops the steps marked done
local function guideButton(text)
  for _, f in ipairs(frames) do
    if f._kind == "Button" and f._text == text and f._parent == g then return f end
  end
end
local minB, clearB = guideButton("-"), guideButton("Temizle")
check("guide: minimize and clear buttons", minB and clearB, tostring(minB) .. " " .. tostring(clearB))
if minB and clearB then
  clearB:Click()
  check("guide: clear with nothing done keeps the steps", #DB.guide.steps == 2)
  g.rows[1]:Click("RightButton") -- step 1 done; step 2 is next
  minB:Click()
  check("guide: minimized shows only the next step", DB.guideMin and not g.rows[1]._shown and g.rows[2]._shown and minB._text == "+")
  minB:Click()
  check("guide: restored shows every step", not DB.guideMin and g.rows[1]._shown and g.rows[2]._shown and minB._text == "-")
  clearB:Click()
  check("guide: clear drops the done step", #DB.guide.steps == 1 and DB.guide.steps[1].t == "Prospector için grup kur" and g._shown and not g.rows[2]._shown)
  g.rows[1]:Click("RightButton")
  clearB:Click()
  check("guide: clearing the last step ends the guide", DB.guide == nil and not g._shown)
end

-- /ai test: the quest tag line with the 3rd GetQuestLogTitle value
K.usedSlots, K.voiceBroken, K.soundOK = 0, false, true -- K's mock answers every field with a function
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
SlashCmdList.CLAUDECHAT("test")
runTimers()
-- The report opens in its own window (help window), not in the chat.
local testLine
if ClaudeChatHelp and ClaudeChatHelp.scroll then ClaudeChatHelp.scroll:SetSize(500, 380) end -- layout needs a width
local report = ClaudeChatHelp and ClaudeChatHelp.text and ClaudeChatHelp.text:GetText() or ""
for l in (report .. "\n"):gmatch("([^\n]*)\n") do if l:find("Görev etiketleri:", 1, true) then testLine = l end end
check("/ai test line", testLine and testLine:find("defter 3/20; grup 1, elit 1, renkli 3; ayıklama etiketi 3; GetQuestLogTitle 3. değer: number 3", 1, true), testLine)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

r2, text2 = run(ui_prelude + "\nlocal chunk = function(...)\n" + src + "\nend\nchunk(\"ClaudeChat\", ns)\n" + ui_tests, "=triagetest-ui")

sys.stdout.reconfigure(encoding="utf-8")
print("\n".join(static_msgs))
print(("ERROR: " if r1 else "") + text1)
print("-- whole addon")
print(("ERROR: " if r2 else "") + text2)
bad = r1 or r2 or "FAILED" in text1 or "FAILED" in text2 or not static_ok
sys.exit(1 if bad else 0)
