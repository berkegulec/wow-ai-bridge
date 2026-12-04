"""ClaudeChat.lua trainer advisor (Feat.trainerText / Feat.beastText / Feat.Trainer): when a class or
profession trainer window opens (TRAINER_SHOW) and there is something to learn, one suggestion goes
into the offer strip with the count, the total cost and the player's money; its extra context is the
trainer's real list (available rows, rows within two levels, prices, filter notes). The Beast Training
window (CRAFT_SHOW, checked by the localized name of spell 5149) gives a pet training suggestion with
the pet's free training points. Closing the window drops the suggestion; nothing is bought or taught.
Runs the real code with fakes in the Lua 5.1 DLL (same runner as memtest.py).

Usage: python tools/lua/trainertest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()


def section(start, end):
    i = src.index(start)
    return src[i:src.index(end, i)]


coins = section("local function coins(c)", "-- Bir çanta yuvası")
context = section("-- Eğitmen listesi: sınıf ya da meslek", "-- Banka kapları:")
advisor = section("-- Eğitmen danışmanı: eğitmen penceresi", "function Feat.Trainer.start()")
start = src[src.index("function Feat.Trainer.start()"):]
start = start[:start.index("\nend\n") + 5]
later = section("Feat.timers = {}", "function Feat.isBanker")
feat_start = section("function Feat.start()", "\nend\n")
self_test = section("function Feat.selfTest()", "\nend\n")
build = section("function buildContext(raw)", "\nend\n")
body = coins + context + advisor + start + later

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
local lang = "tr"
local Feat = { lang = function() return lang end }
local function charKey() return "Elune-Realm" end
local now = 1000
function time() return now end
date = os.date

-- Timers (Feat.later uses C_Timer.After)
local timers = {}
C_Timer = { After = function(delay, fn) timers[#timers + 1] = { delay = delay, fn = fn } end }
local function runTimers()
  local t = timers
  timers = {}
  for _, x in ipairs(t) do x.fn() end
end

-- Class / profession trainer
local services, profession, money, level, filters, npc
function GetNumTrainerServices() return #services end
function GetTrainerServiceInfo(i)
  local s = services[i]
  return s.name, s.rank, s.kind, true
end
function GetTrainerServiceCost(i) return services[i].cost or 0, 0, 0 end
function GetTrainerServiceLevelReq(i) return services[i].req end
function GetTrainerServiceSkillReq(i)
  local s = services[i]
  if s.skill then return s.skill, s.skillLevel, true end
end
function IsTradeskillTrainer() return profession end
function GetTrainerServiceTypeFilter(kind) return filters[kind] end
function GetMoney() return money end
function UnitLevel(unit) return unit == "pet" and petLevel or level end
function UnitName(unit) return unit == "npc" and npc or nil end

-- Craft window (Beast Training or Enchanting)
local craftName, spellName, crafts, tpTotal, tpSpent
petLevel = 10
function GetCraftName() return craftName end
function GetSpellInfo(id) if id == 5149 then return spellName end end
function GetNumCrafts() return #crafts end
function GetCraftInfo(i)
  local c = crafts[i]
  return c.name, c.rank, c.kind, 0, true, c.tp, c.req
end
function GetPetTrainingPoints() return tpTotal, tpSpent end

-- Offer strip (same behaviour as the addon's offers / offer / dropOffers)
local offers = {}
local function offer(key, text, question, extra)
  if DB.offers == false then return end
  for i = #offers, 1, -1 do
    if offers[i].key == key then table.remove(offers, i) end
  end
  table.insert(offers, 1, { key = key, text = text, question = question, extra = extra })
end
local function dropOffers(prefix)
  for i = #offers, 1, -1 do
    if offers[i].key:find(prefix, 1, true) == 1 then table.remove(offers, i) end
  end
end

local function classList()
  return {
    { name = "Hunter", kind = "header" },
    { name = "Arcane Shot", rank = "Rank 2", kind = "available", cost = 3000, req = 10 },
    { name = "Serpent Sting", rank = "Rank 2", kind = "available", cost = 4000, req = 10 },
    { name = "Track Beasts", rank = "", kind = "available", cost = 2500, req = 4 },
    { name = "Aspect of the Monkey", rank = "Rank 1", kind = "available", cost = 2500, req = 4 },
    { name = "Hunter's Mark", rank = "Rank 1", kind = "unavailable", cost = 5000, req = 12 },
    { name = "Concussive Shot", rank = "Rank 1", kind = "unavailable", cost = 6000, req = 14 },
    { name = "Raptor Strike", rank = "Rank 1", kind = "used", cost = 10, req = 1 },
  }
end
local function beastList()
  return {
    { name = "Growl", rank = "Rank 2", kind = "optimal", tp = 15, req = 10 },
    { name = "Bite", rank = "Rank 1", kind = "used", tp = 1, req = 1 },
    { name = "Bite", rank = "Rank 2", kind = "optimal", tp = 20, req = 16 },
    { name = "Great Stamina", rank = "Rank 1", kind = "optimal", tp = 50, req = 10 },
  }
end
local function reset()
  services, profession, money, level, npc = classList(), false, 8500, 10, "Dazalar"
  filters = { available = 1, unavailable = 1 }
  craftName, spellName, crafts, tpTotal, tpSpent, petLevel = "Beast Training", "Beast Training", beastList(), 40, 10, 10
  offers, timers, DB, lang = {}, {}, {}, "tr"
  Feat.timers = {}
  Feat.trainerOpen, Feat.craftOpen, Feat.extra = nil, nil, nil
  if Feat.Trainer then Feat.Trainer.offered, Feat.Trainer.craftOffered = nil, nil end
end
local function find(s, part) return s and s:find(part, 1, true) end
'''

tests = r'''
local T = Feat.Trainer

-- Class trainer: four available spells, money below the total
reset()
T.onEvent("TRAINER_SHOW")
check("waits a moment before reading", #offers == 0 and #timers == 1 and timers[1].delay == 0.3, #timers)
runTimers()
local o = offers[1]
check("one trainer suggestion", #offers == 1 and o.key == "trainer", o and o.key)
check("strip text: count, total, money", o and o.text == "Eğitmen: 4 yeni büyü (toplam 1a 20g, sende 85g). Hangilerini alayım?", o and o.text)
check("question asks for the order, affordable first", o and find(o.question, "Önce paramın yettiklerini"), o and o.question)
check("extra header: class trainer and NPC", o and find(o.extra, "Eğitmen listesi (sınıf eğitmeni Dazalar, pencere açık): ALINABİLİR: Arcane Shot (Rank 2) 30g, seviye 10; Serpent Sting (Rank 2) 40g, seviye 10; Track Beasts 25g, seviye 4;") == 1, o and o.extra)
check("unavailable within two levels listed", o and find(o.extra, ". 12. SEVİYEYE KADAR ALINAMAYANLAR: Hunter's Mark (Rank 1) 50g, seviye 12"), o and o.extra)
check("further levels, known spells and headers left out", o and not find(o.extra, "Concussive") and not find(o.extra, "Raptor") and not find(o.extra, "Hunter;"), o and o.extra)
check("total and money in the extra", o and find(o.extra, ". Toplam 4 alınabilir, hepsi 1a 20g; paran 85g."), o and o.extra)
check("no filter note when both filters are on", o and not find(o.extra, "süzgeci"), o and o.extra)
local seen = DB.trainerSeen and DB.trainerSeen["Elune-Realm"]
check("last trainer saved per character", seen and seen.count == 4 and seen.at == 1000, seen and seen.count)
check("typed question sees the list while the window is open", find(Feat.trainerContext(), "Eğitmen listesi (sınıf eğitmeni"), Feat.trainerContext())
Feat.extra = o.extra
check("asked from the suggestion: list not sent twice", Feat.trainerContext() == nil, Feat.trainerContext())
Feat.extra = nil

-- Buying one (TRAINER_UPDATE) refreshes the shown suggestion
services[2].kind = "used"
T.onEvent("TRAINER_UPDATE")
runTimers()
check("update while shown: count refreshed", offers[1] and offers[1].text == "Eğitmen: 3 yeni büyü (toplam 90g, sende 85g). Hangilerini alayım?", offers[1] and offers[1].text)
-- Dismissed suggestion does not come back on update
offers = {}
T.onEvent("TRAINER_UPDATE")
runTimers()
check("update after dismissing: not shown again", #offers == 0, #offers)

-- Closing the window drops the suggestion
T.onEvent("TRAINER_UPDATE")
offer("trainer", "x", "y", "z")
offer("zoneX", "a", "b")
T.onEvent("TRAINER_CLOSED")
check("closed: suggestion dropped, others kept", #offers == 1 and offers[1].key == "zoneX", #offers)
check("closed: state cleared", Feat.trainerOpen == nil and Feat.trainerContext() == nil, Feat.trainerOpen)

-- Closed before the delay: nothing
reset()
T.onEvent("TRAINER_SHOW")
T.onEvent("TRAINER_CLOSED")
runTimers()
check("closed before reading: nothing", #offers == 0, #offers)

-- Nothing to learn: no suggestion
reset()
for _, s in ipairs(services) do if s.kind == "available" then s.kind = "used" end end
T.onEvent("TRAINER_SHOW")
runTimers()
check("nothing available: no suggestion", #offers == 0, #offers)
check("nothing available: typed question still sees the list", find(Feat.trainerContext(), "ALINABİLİR: yok. 12. SEVİYEYE KADAR"), Feat.trainerContext())

-- List arrives late (TRAINER_UPDATE after an empty TRAINER_SHOW)
reset()
local full = services
services = {}
T.onEvent("TRAINER_SHOW")
runTimers()
check("empty list at show: nothing yet", #offers == 0, #offers)
services = full
T.onEvent("TRAINER_UPDATE")
runTimers()
check("late list: offered on update", offers[1] and offers[1].key == "trainer", #offers)

-- Filters hide rows: noted in the text
reset()
filters.unavailable = nil
local text = Feat.trainerText()
check("unavailable filter off: noted", find(text, "'alınamaz' süzgeci kapalı"), text)
filters.available = 0
text = Feat.trainerText()
check("available filter off: noted", find(text, "'alınabilir' süzgeci kapalı: liste eksik"), text)
local realFilter = GetTrainerServiceTypeFilter
GetTrainerServiceTypeFilter = nil
text = Feat.trainerText()
check("no filter API: no note", text and not find(text, "süzgeci"), text)
GetTrainerServiceTypeFilter = realFilter

-- Profession trainer: recipes and skill requirement
reset()
profession = true
npc = nil
services = {
  { name = "Cooking", kind = "header" },
  { name = "Spiced Wolf Meat", rank = "", kind = "available", cost = 100, req = 0, skill = "Cooking", skillLevel = 10 },
  { name = "Journeyman Cook", rank = "", kind = "available", cost = 500, req = 10, skill = "Cooking", skillLevel = 50 },
  { name = "Expert Cook", rank = "", kind = "unavailable", cost = 10000, req = 0, skill = "Cooking", skillLevel = 125 },
}
T.onEvent("TRAINER_SHOW")
runTimers()
o = offers[1]
check("profession trainer: recipe text", o and o.text == "Meslek eğitmeni: 2 yeni tarif (toplam 6g, sende 85g). Hangilerini alayım?", o and o.text)
check("profession trainer: header and skill requirement", o and find(o.extra, "Eğitmen listesi (meslek eğitmeni, pencere açık): ALINABİLİR: Spiced Wolf Meat 1g, Cooking 10; Journeyman Cook 5g, seviye 10, Cooking 50"), o and o.extra)
check("profession trainer: unavailable without a level left out", o and not find(o.extra, "Expert Cook"), o and o.extra)

-- Free spells, no money
reset()
services = { { name = "Tracking", rank = "", kind = "available", cost = 0, req = 1 } }
money = 0
T.onEvent("TRAINER_SHOW")
runTimers()
check("free spell and no money", offers[1] and offers[1].text == "Eğitmen: 1 yeni büyü (toplam bedava, sende 0). Hangilerini alayım?", offers[1] and offers[1].text)

-- At most 40 rows
reset()
services = {}
for i = 1, 50 do services[i] = { name = "Spell" .. i, rank = "Rank 1", kind = "available", cost = 100, req = 10 } end
text = Feat.trainerText()
local _, rows = text:gsub("Spell%d+", "")
check("40 rows at most, the rest counted", rows == 40 and find(text, "(+10 satır daha)") and find(text, "Toplam 50 alınabilir"), rows)

-- English coins
reset()
lang = "en"
T.onEvent("TRAINER_SHOW")
runTimers()
check("English: gold/silver", offers[1] and find(offers[1].text, "(toplam 1g 20s, sende 85s)"), offers[1] and offers[1].text)

-- Offers setting off
reset()
DB.offers = false
T.onEvent("TRAINER_SHOW")
runTimers()
check("offers off: nothing", #offers == 0, #offers)

-- Missing or failing trainer APIs
reset()
local realNum, realInfo = GetNumTrainerServices, GetTrainerServiceInfo
GetNumTrainerServices = nil
T.onEvent("TRAINER_SHOW")
check("missing GetNumTrainerServices: no error", pcall(runTimers) and #offers == 0, #offers)
GetNumTrainerServices = realNum
GetTrainerServiceInfo = function() error("boom") end
T.onEvent("TRAINER_UPDATE")
check("failing GetTrainerServiceInfo: no error, nothing", pcall(runTimers) and #offers == 0, #offers)
GetTrainerServiceInfo = realInfo
local realCost = GetTrainerServiceCost
GetTrainerServiceCost = nil
reset()
T.onEvent("TRAINER_SHOW")
runTimers()
check("missing cost API: still offered as free", offers[1] and find(offers[1].text, "4 yeni büyü (toplam bedava"), offers[1] and offers[1].text)
GetTrainerServiceCost = realCost

-- Beast Training
reset()
T.onEvent("CRAFT_SHOW")
check("beast training waits a moment", #offers == 0 and #timers == 1, #timers)
runTimers()
o = offers[1]
check("beast training suggestion", o and o.key == "beasttrain" and o.text == "Pet eğitimi: 2 yeni rütbe, 30 boş eğitim puanı. Hangilerini öğreteyim?", o and o.text)
check("beast training question", o and find(o.question, "boş eğitim puanıyla hangi rütbeleri"), o and o.question)
check("beast training list", o and o.extra == "Pet eğitim listesi (Beast Training, pencere açık; pet seviyesi 10, boş eğitim puanı 30 / 40): ÖĞRETİLEBİLİR: Growl (Rank 2) 15 eğitim puanı; Great Stamina (Rank 1) 50 eğitim puanı. PET SEVİYESİ YETMİYOR: Bite (Rank 2) 20 eğitim puanı, pet seviyesi 16. PET BİLİYOR: Bite (Rank 1).", o and o.extra)
check("typed question sees the pet list", find(Feat.trainerContext(), "Pet eğitim listesi"), Feat.trainerContext())
T.onEvent("CRAFT_CLOSE")
check("craft closed: dropped", #offers == 0 and Feat.craftOpen == nil, #offers)

-- Craft window that is not Beast Training (Enchanting)
reset()
craftName = "Enchanting"
T.onEvent("CRAFT_SHOW")
runTimers()
check("enchanting: no suggestion", #offers == 0, #offers)
check("enchanting: no context", Feat.trainerContext() == nil, Feat.trainerContext())

-- Localized client: compared with the spell's own name
reset()
craftName, spellName = "Dressage des bêtes", "Dressage des bêtes"
T.onEvent("CRAFT_SHOW")
runTimers()
check("localized Beast Training: offered", offers[1] and offers[1].key == "beasttrain", #offers)
reset()
craftName, spellName = "Beast Training", "Dressage des bêtes"
T.onEvent("CRAFT_SHOW")
runTimers()
check("English name on a localized client: not Beast Training", #offers == 0, #offers)
reset()
local realSpell = GetSpellInfo
GetSpellInfo = nil
T.onEvent("CRAFT_SHOW")
runTimers()
check("no GetSpellInfo: English name accepted", offers[1] and offers[1].key == "beasttrain", #offers)
GetSpellInfo = realSpell

-- Pet knows everything or is too low: nothing
reset()
crafts = { { name = "Bite", rank = "Rank 1", kind = "used", tp = 1, req = 1 }, { name = "Bite", rank = "Rank 2", kind = "optimal", tp = 20, req = 16 } }
T.onEvent("CRAFT_SHOW")
runTimers()
check("nothing to teach: no suggestion", #offers == 0, #offers)

-- Missing craft APIs: silent
reset()
local realCraft = GetCraftInfo
GetCraftInfo = nil
T.onEvent("CRAFT_SHOW")
check("missing GetCraftInfo: no error, nothing", pcall(runTimers) and #offers == 0, #offers)
GetCraftInfo = realCraft
local realName = GetCraftName
GetCraftName = function() error("boom") end
T.onEvent("CRAFT_SHOW")
check("failing GetCraftName: no error, nothing", pcall(runTimers) and #offers == 0, #offers)
GetCraftName = realName
local realTP = GetPetTrainingPoints
GetPetTrainingPoints = nil
reset()
GetPetTrainingPoints = nil
T.onEvent("CRAFT_SHOW")
runTimers()
check("missing training points: still offered", offers[1] and find(offers[1].extra, "boş eğitim puanı 0 / 0"), offers[1] and offers[1].extra)
GetPetTrainingPoints = realTP

-- /ai test line
reset()
local rowsT = {}
local function add(ok, name, detail) rowsT[#rowsT + 1] = { ok = ok, name = name, detail = detail } end
T.report(add)
check("/ai test: not seen yet", rowsT[1] and rowsT[1].name == "Eğitmen danışmanı" and rowsT[1].detail == "var (eğitmen penceresini aç); Beast Training okunabilir", rowsT[1] and rowsT[1].detail)
DB.trainerSeen = { ["Elune-Realm"] = { count = 4, at = 0 } }
rowsT = {}
T.report(add)
check("/ai test: last trainer", rowsT[1] and find(rowsT[1].detail, ": 4 yeni; Beast Training okunabilir"), rowsT[1] and rowsT[1].detail)
local realN2 = GetNumTrainerServices
GetNumTrainerServices, GetNumCrafts = nil, nil
rowsT = {}
T.report(add)
check("/ai test: no API", rowsT[1] and rowsT[1].detail == "eğitmen API'si yok; Beast Training okunamıyor", rowsT[1] and rowsT[1].detail)
GetNumTrainerServices = realN2

-- WoW Forever: no Craft API; the hunter's pet trainer goes through the trainer window with
-- training points (GetTrainerServiceCost's 2nd value) and C_PetInfo.GetPetTrainingPoints.
reset()
local saved = { GetNumCrafts, GetCraftInfo, GetCraftName, GetPetTrainingPoints, GetTrainerServiceCost, UnitClass }
GetNumCrafts, GetCraftInfo, GetCraftName, GetPetTrainingPoints = nil, nil, nil, nil
C_PetInfo = { GetPetTrainingPoints = function() return 90, 37 end }
UnitClass = function() return "Avcı", "HUNTER" end
services = { { name = "Arcane Resistance", rank = "Rank 1", kind = "available", cost = 396, tp = 15, req = 0 },
  { name = "Bite", rank = "Rank 2", kind = "available", cost = 0, tp = 7, req = 0 },
  { name = "Bite", rank = "Rank 3", kind = "unavailable", cost = 0, tp = 12, req = 12 } }
GetTrainerServiceCost = function(i) return services[i].cost or 0, services[i].tp or 0, 0 end
T.onEvent("TRAINER_SHOW")
runTimers()
check("Forever pet trainer: pet training suggestion with free points", offers[1] and offers[1].key == "trainer"
  and offers[1].text == "Pet eğitimi: 2 yeni rütbe, 53 boş eğitim puanı. Hangilerini öğreteyim?", offers[1] and offers[1].text)
check("Forever pet trainer: list with training point costs", offers[1] and find(offers[1].extra, "Pet eğitim listesi (pet eğitmeni Dazalar, pencere açık; boş eğitim puanı 53 / 90): ALINABİLİR: Arcane Resistance (Rank 1) 3g 96b, 15 eğitim puanı; Bite (Rank 2) bedava, 7 eğitim puanı")
  and find(offers[1].extra, "Bite (Rank 3) bedava, 12 eğitim puanı, seviye 12"), offers[1] and offers[1].extra)
check("Forever pet trainer: the Beast Training question", offers[1] and find(offers[1].question, "Beast Training listesi bağlamda"))
rowsT = {}
T.report(add)
check("/ai test: Beast Training through the trainer window", rowsT[1] and find(rowsT[1].detail, "; Beast Training eğitmen penceresinden okunur (GetTrainerServiceCost)"), rowsT[1] and rowsT[1].detail)
-- C_Trainer.GetTrainerType naming the trainer wins; a class trainer for a warrior stays a class trainer
reset()
C_Trainer = { GetTrainerType = function() return "CLASS" end }
UnitClass = function() return "Savaşçı", "WARRIOR" end
GetTrainerServiceCost = function(i) return services[i].cost or 0, 0, 0 end
T.onEvent("TRAINER_SHOW")
runTimers()
check("class trainer stays a class trainer", offers[1] and find(offers[1].text, "Eğitmen: ") and not find(offers[1].extra, "eğitim puanı"), offers[1] and offers[1].text)
C_Trainer = nil
-- WoW Forever's hunter class trainer as read in game (2026-12-02): GetTrainerServiceInfo gives
-- name, kind, icon, level, rank; GetTrainerType is 0; one money cost per service; the training
-- points label is shown here too, with the trainer NPC targeted.
reset()
UnitClass = function() return "Avcı", "HUNTER" end
C_Trainer = { GetTrainerType = function() return 0 end }
ClassTrainerFrameTrainingPointsLabel = { IsShown = function() return true end }
UnitExists = function(u) return u == "npc" end
local realInfo2, realReq2 = GetTrainerServiceInfo, GetTrainerServiceLevelReq
services = { { name = "Track Undead", kind = "available", req = 18, rank = "", cost = 1440 },
  { name = "Aimed Shot", kind = "available", req = 20, rank = "Rank 1", cost = 1890 },
  { name = "Volley", kind = "unavailable", req = level + 1, rank = "Rank 1", cost = 2500 } }
GetTrainerServiceInfo = function(i) local s = services[i] return s.name, s.kind, 136142, s.req, s.rank, "" end
GetTrainerServiceLevelReq = nil
GetTrainerServiceCost = function(i) return services[i].cost end
T.onEvent("TRAINER_SHOW")
runTimers()
check("Forever class trainer: not pet training despite the training points label", offers[1] and find(offers[1].text, "Eğitmen: ") and not find(offers[1].extra, "Pet eğitim"), offers[1] and offers[1].text)
check("Forever class trainer: services read in Forever's order", offers[1] and find(offers[1].extra, "ALINABİLİR: Track Undead 14g 40b, seviye 18; Aimed Shot (Rank 1) 18g 90b, seviye 20")
  and find(offers[1].extra, "Volley (Rank 1) 25g, seviye " .. (level + 1)), offers[1] and offers[1].extra)
-- the same label without a trainer NPC (Beast Training opened from the spellbook): pet training
UnitExists = function() return false end
local isPet, how = Feat.isPetTrainer(#services)
check("label without an NPC: pet training", isPet == true and how == "TrainingPointsLabel", tostring(how))
GetTrainerServiceInfo, GetTrainerServiceLevelReq = realInfo2, realReq2
C_Trainer, ClassTrainerFrameTrainingPointsLabel, UnitExists = nil, nil, nil
GetNumCrafts, GetCraftInfo, GetCraftName, GetPetTrainingPoints, GetTrainerServiceCost, UnitClass = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
C_PetInfo = nil

-- Event frame
reset()
local registered, handler = {}, nil
function CreateFrame()
  return {
    RegisterEvent = function(self, e) registered[#registered + 1] = e end,
    SetScript = function(self, name, fn) handler = fn end,
  }
end
T.start()
check("events registered", table.concat(registered, ",") == "TRAINER_SHOW,TRAINER_UPDATE,TRAINER_CLOSED,CRAFT_SHOW,CRAFT_UPDATE,CRAFT_CLOSE", table.concat(registered, ","))
handler(nil, "TRAINER_SHOW")
runTimers()
check("event frame drives the suggestion", offers[1] and offers[1].key == "trainer", #offers)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

problems = []
if "Feat.Trainer.start" not in feat_start:
    problems.append("Feat.start does not start Feat.Trainer")
if "Feat.Trainer.report" not in self_test:
    problems.append("Feat.selfTest does not show the trainer line")
if "Feat.trainerContext" not in build:
    problems.append("buildContext does not include Feat.trainerContext")
for bad in ("BuyTrainerService(", "DoCraft(", "SetTrainerServiceTypeFilter("):
    if bad in src:
        problems.append("the addon calls " + bad.rstrip("(") + " (it must never buy, teach or change the window)")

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
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=trainertest")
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
