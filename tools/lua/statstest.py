"""ClaudeChat.lua item stats in the context (Feat.itemStats, gearText, Feat.charStats,
Feat.containers): the useful tooltip lines of an item (armor, stats, weapon damage, speed and DPS,
Equip:/Use: effects, set bonuses, durability) in one capped line, with the noise (name, binding,
Unique, levels, sell price, flavor text, "<Made by>", class/race lines that do not block the player)
filtered with the game's own strings, also when WoWTR has translated them. Runs the real code
with fakes in the Lua 5.1 DLL (same runner as memtest.py).

Usage: python tools/lua/statstest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()


def part(start, end):
    return src[src.index(start):src.index(end, src.index(start))]


helpers = (part("local function safe(fn, ...)", "-- WoW kaçış kodlarını")
           + part("local function clean(text)", "-- UTF-8 harfleri bölmeden")
           + part("local function utf8sub(text, maxChars)", "local function addonInstalled")
           + part("local SLOT_NAMES = {", "local function xpText()")
           + part("function Feat.api(name, ...)", "Feat.TRAINER_MAX"))
body = part("-- Giyili eşyalar, her biri statlarıyla", "-- Sırt çantaları:")

prelude = r'''
local out, failed = {}, 0
local function log(s) out[#out + 1] = s end
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local EN
local function L(text) return EN and EN[text] or text end
function strtrim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function plain(v) return v end
local Feat = {}
function Feat.lang() return EN and "en" or "tr" end
UIParent = {}

-- Game strings: WoWTR has translated the binding line; the rest are the client's English.
ITEM_SOULBOUND = "Ruha Bağlı"
ITEM_BIND_ON_EQUIP = "Binds when equipped"
ITEM_MIN_LEVEL = "Requires Level %d"
ITEM_CREATED_BY = "|cff00ff00<Made by %s>|r"
SELL_PRICE = "Sell Price"
DURABILITY_TEMPLATE = "Durability %d / %d"
INVTYPE_HEAD, INVTYPE_CHEST, INVTYPE_LEGS, INVTYPE_FINGER = "Head", "Chest", "Legs", "Finger"
INVTYPE_RANGED, INVTYPE_RANGEDRIGHT, INVTYPE_WEAPON = "Ranged", "Ranged", "One-Hand"
-- ITEM_UNIQUE, ITEM_LEVEL, ITEM_CLASSES_ALLOWED, ITEM_SET_NAME... are missing: English fallbacks.

function UnitClass() return "Hunter", "HUNTER" end
function UnitRace() return "Night Elf", "NightElf" end

-- Items: name -> GetItemInfo values and tooltip lines ({left, right}).
local items = {
  ["Beaststalker Cap"] = { info = { 4, 30, 25, "Armor", "Mail", 1, "INVTYPE_HEAD", 0, 500, 4, 3 }, tip = {
    { "Beaststalker Cap" }, { "Ruha Bağlı" }, { "Head", "Mail" }, { "200 Armor" }, { "+10 Agility" },
    { "Durability 50 / 60" }, { "Requires Level 25" },
    { "Beaststalker Armor (2/8)" }, { "  Beaststalker Cap" }, { "Beaststalker Tunic" },
    { "Set: +40 Attack Power." },
    { "(4) Set: Your normal ranged attacks have a 4% chance of restoring 200 mana, which is a very long bonus line to cut." },
    { "\"Worn by the hunters of old.\"" } } },
  ["Hunting Tunic"] = { info = { 2, 8, 5, "Armor", "Leather", 1, "INVTYPE_CHEST", 0, 120, 4, 2 }, tip = {
    { "Hunting Tunic" }, { "Ruha Bağlı" }, { "Unique" }, { "Chest", "Leather" }, { "45 Armor" }, { "+2 Agility" },
    { "+1 Stamina" }, { "Durability 40 / 45" }, { "Classes: Hunter" }, { "Races: Night Elf, Human" },
    { "Requires Level 5" }, { "Item Level 8" }, { "Equip: Increases ranged attack power by 4." },
    { "\"A well-worn tunic.\"" }, { "|cff00ff00<Made by Bob>|r" }, { "Sell Price: 5s" }, { " " } } },
  ["Simple Ring"] = { info = { 1, 5, 1, "Armor", "Miscellaneous", 1, "INVTYPE_FINGER", 0, 10, 4, 0 }, tip = {
    { "Simple Ring" }, { "Finger" }, { "Ruha Bağlı" } } },
  ["Hunter's Bow"] = { info = { 2, 10, 8, "Weapon", "Bows", 1, "INVTYPE_RANGEDRIGHT", 0, 300, 2, 2 }, tip = {
    { "Hunter's Bow" }, { "Binds when equipped" }, { "Ranged", "Bow" }, { "5 - 11 Damage", "Speed 2.30" },
    { "(3.5 damage per second)" }, { "Durability 30 / 30" }, { "Classes: Warrior, Rogue" } } },
  ["Leather Pants"] = { info = { 2, 7, 5, "Armor", "Leather", 1, "INVTYPE_LEGS", 0, 10, 4, 2 }, tip = {
    { "Leather Pants" }, { "Binds when equipped" }, { "Legs", "Leather" }, { "30 Armor" }, { "+1 Agility" },
    { "Durability 35 / 35" }, { "Requires Level 4" } } },
  ["Tough Jerky"] = { info = { 1, 5, 1, "Consumable", "Food & Drink", 20, "", 0, 6, 0, 0 }, tip = {
    { "Tough Jerky" }, { "Requires Level 5" }, { "Use: Restores 61 health over 18 sec." },
    { "Must remain seated while eating." }, { "Sell Price: 6c" } } },
  ["Linen Cloth"] = { info = { 1, 5, 0, "Trade Goods", "Cloth", 20, "", 0, 13, 7, 0 }, tip = {
    { "Linen Cloth" }, { "Sell Price: 13c" } } },
  ["Long Blade"] = { info = { 2, 12, 10, "Weapon", "Swords", 1, "INVTYPE_WEAPON", 0, 400, 2, 7 }, tip = {
    { "Long Blade" }, { "One-Hand", "Sword" }, { "8 - 16 Damage", "Speed 2.40" },
    { "Equip: " .. string.rep("Improves your chance to hit by a lot. ", 10) } } },
}
local function linkOf(name) return "|cffffffff|Hitem:1::::::::|h[" .. name .. "]|h|r" end
local function nameOf(link) return link:match("%[(.-)%]") end
local function GetItemInfoAny(link)
  local name = nameOf(link)
  local it = items[name]
  if not it then return nil end
  local i = it.info
  return name, link, i[1], i[2], i[3], i[4], i[5], i[6], i[7], i[8], i[9], i[10], i[11]
end
local worn = {}
function GetInventoryItemLink(unit, slot) return worn[slot] and linkOf(worn[slot]) end
local function data(name)
  local it = name and items[name]
  if not it then return nil end
  local lines = {}
  for i, l in ipairs(it.tip) do lines[i] = { leftText = l[1], rightText = l[2] } end
  return { lines = lines }
end
local tipCalls = 0
C_TooltipInfo = {
  GetHyperlink = function(link) tipCalls = tipCalls + 1; return data(nameOf(link)) end,
  GetInventoryItem = function(unit, slot) tipCalls = tipCalls + 1; return data(worn[slot]) end,
}
local bags = {}
function GetContainerNumSlots(bag) return bags[bag] and #bags[bag] or 0 end
function GetContainerItemInfo(bag, slot)
  local it = bags[bag] and bags[bag][slot]
  if it then return nil, it.count, nil, nil, nil, nil, linkOf(it.name), nil, nil, it.id end
end
'''

tests = r'''
-- Item stats: noise dropped, the translated binding line too, durability rewritten
local s, n = Feat.itemStats("link", linkOf("Hunting Tunic"))
check("link: tunic stats without durability", s == "45 Armor / +2 Agility / +1 Stamina / Equip: Increases ranged attack power by 4.", s)
worn[5] = "Hunting Tunic"
s, n = Feat.itemStats("inv", "player", 5)
check("inv: tunic with durability", s == "45 Armor / +2 Agility / +1 Stamina / Dayanıklılık 40/45 / Equip: Increases ranged attack power by 4.", s)
check("line count", n == 5, n)
check("no binding / unique / levels / flavor / made by / price", not (s:find("Ruha", 1, true) or s:find("Unique", 1, true)
  or s:find("Requires", 1, true) or s:find("Item Level", 1, true) or s:find("well-worn", 1, true) or s:find("Bob", 1, true)
  or s:find("Sell", 1, true) or s:find("Classes", 1, true) or s:find("Races", 1, true) or s:find("Chest", 1, true)), s)

-- A weapon: damage, speed, DPS; a class line that blocks the player stays
s = Feat.itemStats("link", linkOf("Hunter's Bow"))
check("bow: damage, speed, dps, blocking class line", s == "5 - 11 Damage, Speed 2.30 / (3.5 damage per second) / Classes: Warrior, Rogue", s)

-- Set: the set name and bonuses stay (long bonus cut), the set's item names go
worn[1] = "Beaststalker Cap"
s = Feat.itemStats("inv", "player", 1)
check("set name and bonus kept", s:find("200 Armor / +10 Agility / Dayanıklılık 50/60 / Beaststalker Armor (2/8) / Set: +40 Attack Power. / (4) Set: Your normal", 1, true) ~= nil, s)
check("set items dropped", not s:find("Beaststalker Tunic", 1, true) and not s:find("/ Beaststalker Cap", 1, true), s)
check("long bonus shortened", s:find("...", 1, true) ~= nil and not s:find("bonus line to cut", 1, true), s)
check("flavor after set dropped", not s:find("hunters of old", 1, true), s)

-- Nothing useful: nil
check("ring without stats: nil", Feat.itemStats("link", linkOf("Simple Ring")) == nil, Feat.itemStats("link", linkOf("Simple Ring")))
check("unknown item: nil", Feat.itemStats("link", linkOf("Nope")) == nil, "not nil")

-- Per item cap (default 220) and a custom one
s = Feat.itemStats("link", linkOf("Long Blade"))
check("cap 220 letters", #s == 223 and s:sub(-3) == "...", #s)
s = Feat.itemStats("link", linkOf("Long Blade"), nil, 40)
check("custom cap", #s == 43, #s)

-- Consumable: only the Use: line
s = Feat.itemStats("link", linkOf("Tough Jerky"), nil, nil, true)
check("use only", s == "Use: Restores 61 health over 18 sec.", s)

-- WoWTR translated the durability line's template too: still found
DURABILITY_TEMPLATE = "Dayanıklılık %d / %d"
items["Hunting Tunic"].tip[8] = { "Dayanıklılık 40 / 45" }
s = Feat.itemStats("inv", "player", 5)
check("translated durability template", s:find("/ Dayanıklılık 40/45 /", 1, true) ~= nil, s)
DURABILITY_TEMPLATE = "Durability %d / %d"
items["Hunting Tunic"].tip[8] = { "Durability 40 / 45" }

-- Scan tooltip path (no C_TooltipInfo)
local saved = C_TooltipInfo
C_TooltipInfo = nil
local shown
function CreateFrame(kind, name)
  local tip = {}
  function tip:SetOwner() end
  function tip:ClearLines() shown = nil end
  function tip:SetHyperlink(link) shown = items[nameOf(link)].tip end
  function tip:SetInventoryItem(unit, slot) shown = items[worn[slot]].tip end
  function tip:NumLines() return shown and #shown or 0 end
  function tip:Hide() end
  for i = 1, 30 do
    _G[name .. "TextLeft" .. i] = { GetText = function() return shown and shown[i] and shown[i][1] end }
    _G[name .. "TextRight" .. i] = { IsShown = function() return shown and shown[i] and shown[i][2] ~= nil end,
      GetText = function() return shown and shown[i] and shown[i][2] end }
  end
  return tip
end
s = Feat.itemStats("link", linkOf("Hunter's Bow"))
check("scan tooltip path", s == "5 - 11 Damage, Speed 2.30 / (3.5 damage per second) / Classes: Warrior, Rogue", s)
C_TooltipInfo = saved

-- gearText: stats after "name (type, ilvl)", rings without stats, empty slots
worn[11], worn[18] = "Simple Ring", "Hunter's Bow"
local gear, withStats = gearText(true)
check("gear: chest line", gear:find("Göğüs: Hunting Tunic (Leather, ilvl 8): 45 Armor / +2 Agility / +1 Stamina / Dayanıklılık 40/45 / Equip:", 1, true) ~= nil, gear)
check("gear: bow with weapon type", gear:find("Uzak: Hunter's Bow (Bows, ilvl 10): 5 - 11 Damage", 1, true) ~= nil, gear)
check("gear: ring without misc type or stats", gear:find("Yüzük 1: Simple Ring (ilvl 5); ", 1, true) ~= nil, gear)
check("gear: empty slot", gear:find("Boyun: boş", 1, true) ~= nil, gear)
check("gear: count with stats", withStats == 3, withStats)
check("gear: under the total cap", #gear <= Feat.GEAR_MAX + 20, #gear)

-- Total cap: stats stop when the budget is used, names stay
Feat.GEAR_MAX = 0
local namesOnly, none = gearText(true)
check("gear cap 0: names only", none == 0 and not namesOnly:find("Armor", 1, true), namesOnly)
Feat.GEAR_MAX = #namesOnly + 150
gear, withStats = gearText(true)
check("gear cap: fewer stats", withStats >= 1 and withStats < 3 and gear:find("Uzak: Hunter's Bow (Bows, ilvl 10)", 1, true) ~= nil, withStats)
check("gear cap: the ranged weapon (last slot) keeps its stats first",
  gear:find("Uzak: Hunter's Bow (Bows, ilvl 10): 5 - 11 Damage", 1, true) ~= nil
  and not gear:find("Kafa: Beaststalker Cap (Mail, ilvl 30):", 1, true)
  and not gear:find("Göğüs: Hunting Tunic (Leather, ilvl 8):", 1, true), gear)
check("gear cap: total length", #gear <= Feat.GEAR_MAX + 10, #gear)
Feat.GEAR_MAX = 2500

-- Priority order: weapons, then trinkets, rings, cloak, neck, then armor
check("gear order starts with ranged, main hand, off hand", Feat.GEAR_ORDER[1] == 18 and Feat.GEAR_ORDER[2] == 16 and Feat.GEAR_ORDER[3] == 17,
  table.concat(Feat.GEAR_ORDER, ","))
local inOrder = {}
for _, slot in ipairs(Feat.GEAR_ORDER) do inOrder[slot] = (inOrder[slot] or 0) + 1 end
local orderOk = true
for slot = 1, 18 do
  if SLOT_NAMES[slot] and inOrder[slot] ~= 1 then orderOk = false end
  if not SLOT_NAMES[slot] and inOrder[slot] then orderOk = false end
end
check("gear order covers every listed slot once (no shirt)", orderOk, table.concat(Feat.GEAR_ORDER, ","))

-- Set pieces: the set name and bonuses only on the first piece that is written
items["Beaststalker Tunic"] = { info = { 4, 32, 26, "Armor", "Mail", 1, "INVTYPE_CHEST", 0, 600, 4, 3 }, tip = {
  { "Beaststalker Tunic" }, { "Ruha Bağlı" }, { "Chest", "Mail" }, { "300 Armor" }, { "+12 Agility" },
  { "Durability 80 / 100" }, { "Beaststalker Armor (2/8)" }, { "  Beaststalker Cap" }, { "Beaststalker Tunic" },
  { "Set: +40 Attack Power." },
  { "(4) Set: Your normal ranged attacks have a 4% chance of restoring 200 mana, which is a very long bonus line to cut." },
  { "Equip: +8 Attack Power." } } }
worn[5] = "Beaststalker Tunic"
gear = gearText(true)
local cap = gear:match("Kafa: Beaststalker Cap %(Mail, ilvl 30%): ([^;]*)") or ""
local tunic = gear:match("Göğüs: Beaststalker Tunic %(Mail, ilvl 32%): ([^;]*)") or ""
check("set: the first piece (head, before chest in the order) has the set block", cap:find("Beaststalker Armor (2/8) / Set: +40", 1, true) ~= nil, cap)
check("set: the second piece only its own stats", tunic == "300 Armor / +12 Agility / Dayanıklılık 80/100 / Equip: +8 Attack Power.", tunic)
local _, n2, setName = Feat.itemStats("inv", "player", 5, nil, nil, { ["Beaststalker Armor"] = true })
check("itemStats: a seen set is dropped, no set name returned", n2 == 4 and setName == nil, tostring(n2) .. " " .. tostring(setName))
local _, _, setName2 = Feat.itemStats("inv", "player", 5)
check("itemStats: the set name is returned", setName2 == "Beaststalker Armor", setName2)
-- The piece that would carry the set block does not fit: the next piece carries it
local names0 = gearText(false)
local longBonus = items["Beaststalker Tunic"].tip[11]
items["Beaststalker Tunic"].tip[11] = { "(4) Set: +2 Agility." } -- shorter than the cap's 220-letter line
Feat.GEAR_MAX = #names0 + 100 + 160 -- bow (~95) and the tunic with its set block (~140), not the cap's 220
gear = gearText(true)
items["Beaststalker Tunic"].tip[11] = longBonus
tunic = gear:match("Göğüs: Beaststalker Tunic %(Mail, ilvl 32%): ([^;]*)") or ""
check("set: a piece over the cap leaves the set block to the next one", tunic:find("Beaststalker Armor (2/8)", 1, true) ~= nil
  and not gear:find("Kafa: Beaststalker Cap (Mail, ilvl 30):", 1, true), gear)
Feat.GEAR_MAX = 2500

-- Names only, the signature and the item count (shirt not listed)
worn[4] = "Simple Ring" -- stands in for a shirt: slot 4 is not in the line
local namesLine, statCount, sig, count = gearText(false)
check("names only: no stats read", statCount == 0 and not namesLine:find("Armor", 1, true) and namesLine:find("Göğüs: Beaststalker Tunic (Mail, ilvl 32)", 1, true) ~= nil, namesLine)
check("names only: no tooltip scans", (function() local before = tipCalls; gearText(false); return tipCalls == before end)(), tipCalls)
local _, statCount2, sig2, count2 = gearText(true)
check("item count skips the shirt slot", count == 4 and count2 == 4, tostring(count) .. " " .. tostring(count2))
check("signature same with or without stats", sig == sig2 and type(sig) == "string", tostring(sig) .. " " .. tostring(sig2))
check("/ai test numbers: from the line itself", (function() local w, c = safe(Feat.gearTest); return w == statCount2 and c == 4 end)(), statCount2)
items["Hunting Tunic"].tip[8] = { "Durability 10 / 45" }
worn[5] = "Hunting Tunic"
local _, _, sig3 = gearText(false)
check("signature changes when an item changes", sig3 ~= sig, sig3)
items["Hunting Tunic"].tip[8] = { "Durability 3 / 45" }
local _, _, sig4 = gearText(false)
check("signature does not change with durability", sig4 == sig3, sig4)
items["Hunting Tunic"].tip[8] = { "Durability 40 / 45" }
worn[4] = nil

-- When the stats go (Feat.gearContext)
function UnitStat(unit, i) return 10, 12, 2, 0 end
local charLine, gearLine = Feat.gearContext("Where is the flight master?")
check("plain question, no chat: names only, no char stats", charLine == nil and not gearLine:find("Armor", 1, true)
  and not gearLine:find("daha önce", 1, true), gearLine)
for _, q in ipairs({ "[Çanta] neyi satayım?", "[Banka] ne var?", "Bu " .. linkOf("Long Blade") .. " iyi mi?",
  "yeni yay alsam mı?", "Is this a better bow?", "Agility mi stamina mı?", "which ring should I wear" }) do
  charLine, gearLine = Feat.gearContext(q)
  check("item question gets stats: " .. q, charLine ~= nil and gearLine:find("Armor", 1, true) ~= nil, gearLine)
end
check("no session: nothing to remember", Feat.gearPending == nil, tostring(Feat.gearPending))
Feat.rewardOpen = true
charLine, gearLine = Feat.gearContext("hangisini seçeyim?")
check("reward window open: stats", gearLine:find("Armor", 1, true) ~= nil, gearLine)
Feat.rewardOpen = nil
-- Memory chat: stats on the first question, then names with a note while the gear is the same
local chat = { mem = true, cid = "c1" }
Feat.ctxSession = chat
charLine, gearLine = Feat.gearContext("Where is the flight master?")
check("memory chat, first question: stats", charLine ~= nil and gearLine:find("Armor", 1, true) ~= nil, gearLine)
check("memory chat: what was sent is pending", type(Feat.gearPending) == "table" and Feat.gearPending.cid == "c1" and Feat.gearPending.sig == sig3,
  tostring(Feat.gearPending))
chat.gear, Feat.gearPending = Feat.gearPending, nil -- the answer came (applyInbox)
charLine, gearLine = Feat.gearContext("Where is the flight master?")
check("memory chat, same gear: names and the note", charLine == nil and not gearLine:find("Armor", 1, true)
  and gearLine:find("bu sohbette daha önce gönderildi", 1, true) ~= nil and Feat.gearPending == nil, gearLine)
charLine, gearLine = Feat.gearContext("Is this a better bow?")
check("memory chat, same gear, item question: stats again", gearLine:find("Armor", 1, true) ~= nil, gearLine)
Feat.gearPending = nil
worn[12] = "Simple Ring"
charLine, gearLine = Feat.gearContext("Where is the flight master?")
check("memory chat, gear changed: stats", gearLine:find("Armor", 1, true) ~= nil and Feat.gearPending ~= nil, gearLine)
chat.gear, Feat.gearPending = Feat.gearPending, nil
chat.cid = "c2" -- memory turned off and on / chat cleared: a new Claude session
charLine, gearLine = Feat.gearContext("Where is the flight master?")
check("memory chat, new session key: stats", gearLine:find("Armor", 1, true) ~= nil, gearLine)
Feat.gearPending = nil
chat.mem = false
charLine, gearLine = Feat.gearContext("Where is the flight master?")
check("memory off: names only, nothing pending", not gearLine:find("Armor", 1, true) and not gearLine:find("daha önce", 1, true)
  and Feat.gearPending == nil, gearLine)
Feat.ctxSession = nil
worn[12] = nil
EN = loadEN()
chat = { mem = true, cid = "c3" }
Feat.ctxSession = chat
Feat.gearContext("x")
chat.gear, Feat.gearPending = Feat.gearPending, nil
charLine, gearLine = Feat.gearContext("x")
check("EN note", gearLine:find("were sent earlier in this chat", 1, true) ~= nil, gearLine)
Feat.ctxSession = nil
EN = nil
UnitStat = nil
worn[5] = "Hunting Tunic"
worn[1] = "Beaststalker Cap"

-- English
EN = loadEN()
gear = gearText(true)
check("EN gear", gear:find("Equipment: ", 1, true) == 1 and gear:find("Durability 40/45", 1, true) ~= nil, gear)
EN = nil

-- Character stats line
SPELL_STAT1_NAME, SPELL_STAT2_NAME = "Strength", "Agility" -- the rest missing: English fallback
local stats = { 20, 35, 30, 15, 25 }
function UnitStat(unit, i) return stats[i] - 2, stats[i], 2, 0 end
function UnitArmor() return 100, 152, 152, 0, 0 end
function UnitAttackPower() return 40, 5, -2 end
function UnitRangedAttackPower() return 60, 10, 0 end
function GetCritChance() return 5.234 end
GetRangedCritChance = nil
function GetDodgeChance() error("not here") end
function UnitHealthMax() return 320 end
function UnitPowerMax(unit, kind) return kind == 0 and 180 or 0 end
local line = Feat.charStats()
check("char stats", line == "Karakter değerleri (eşya ve buff'larla): Strength 20, Agility 35, Stamina 30, Intellect 15, Spirit 25; "
  .. "zırh 152; yakın dövüş saldırı gücü 43, uzak saldırı gücü 70; kritik %5.2; can 320, mana 180", line)
EN = loadEN()
line = Feat.charStats()
check("EN char stats", line:find("armor 152; melee attack power 43, ranged attack power 70; crit 5.2%; health 320, mana 180", 1, true) ~= nil, line)
EN = nil
UnitPowerMax = function() return 0 end -- a warrior: no mana
UnitRangedAttackPower = nil
line = Feat.charStats()
check("no mana, no ranged AP", not line:find("mana", 1, true) and not line:find("uzak saldırı", 1, true), line)
UnitStat, UnitArmor, UnitAttackPower, GetCritChance, UnitHealthMax, UnitPowerMax = nil, nil, nil, nil, nil, nil
check("all missing: nil", Feat.charStats() == nil, Feat.charStats())

-- Bags (full list): equippable with stats, consumable with its Use: line, others without
bags[0] = { { name = "Leather Pants", count = 1, id = 1 }, { name = "Tough Jerky", count = 5, id = 2 },
  { name = "Linen Cloth", count = 3, id = 3 }, { name = "Tough Jerky", count = 2, id = 2 } }
local lines, kinds = Feat.containers({ 0 })
check("kinds", kinds == 3, kinds)
check("equippable with stats", lines[1] == "- Leather Pants (yeşil, Bacak Leather, ilvl 7, gereken seviye 5, satış 10b): 30 Armor / +1 Agility", lines[1])
check("consumable with Use:", lines[2] == "- Tough Jerky x7 (beyaz, satış 6b): Use: Restores 61 health over 18 sec.", lines[2])
check("trade good without stats", lines[3] == "- Linen Cloth x3 (beyaz, satış 13b)", lines[3])
lines = Feat.containers({ 0 }, true)
check("compact list (saved snapshots) has no stats", lines[1] == "Leather Pants" and lines[2] == "Tough Jerky x7", table.concat(lines, ", "))

-- Per item and total caps in bags
bags[0] = { { name = "Long Blade", count = 1, id = 4 }, { name = "Leather Pants", count = 1, id = 1 } }
lines = Feat.containers({ 0 })
local blade = lines[1]:match("%): (.*)$") or ""
check("bag per item cap", #blade == Feat.BAG_STATS_MAX + 3, #blade)
Feat.BAG_STATS_TOTAL = 50
lines = Feat.containers({ 0 })
check("bag total cap: later items without stats", lines[1]:find("): 8 - 16 Damage", 1, true) ~= nil and not lines[2]:find("Armor", 1, true),
  table.concat(lines, " | "))
Feat.BAG_STATS_TOTAL = 6000

-- One question with [Çanta] and [Banka]: both lists share one budget (Feat.bagStatsLeft, set by buildContext)
Feat.bagStatsLeft = 200
lines = Feat.containers({ 0 })
local left = Feat.bagStatsLeft
check("shared budget: the bag list uses it", left < 200 and left >= 0 and lines[1]:find("Damage", 1, true) ~= nil, left)
lines = Feat.containers({ 0 }, true)
check("shared budget: a compact list does not touch it", Feat.bagStatsLeft == left, Feat.bagStatsLeft)
Feat.bagStatsLeft = 0
lines = Feat.containers({ 0 })
check("shared budget used up: the second list without stats", not lines[1]:find("Damage", 1, true) and not lines[2]:find("Armor", 1, true),
  table.concat(lines, " | "))
Feat.bagStatsLeft = nil
lines = Feat.containers({ 0 })
check("outside buildContext: own budget", lines[1]:find("Damage", 1, true) ~= nil and Feat.bagStatsLeft == nil, table.concat(lines, " | "))
check("buildContext sets and clears the shared budget", src_build_ok, "static")

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

locale_src = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Locale_en.lua"), encoding="utf-8").read()
# loadEN() returns the English table (Locale_en.lua run as a function body with its "..." arguments)
loader = "local function loadEN() local function chunk(...) " + locale_src + " end local ns = {} chunk(nil, ns) return ns.EN end "
build = part("function buildContext(raw)", "end -- oyun bağlamı bloğu")
ask_body = part("local function ask(question)", "function Feat.askNext(entry, i)")
inbox = part("local function applyInbox(inbox)", "K:OnAnswer()")
static_ok = ("Feat.bagStatsLeft = Feat.BAG_STATS_TOTAL" in build and "Feat.bagStatsLeft = nil" in build
             and "safe(Feat.gearContext, raw)" in build and "Feat.charStats," not in build and "gearText," not in build
             and "Feat.ctxSession, Feat.gearPending = session, nil" in ask_body and "gear = Feat.gearPending" in ask_body
             and "session.gear = pending.gear" in inbox and "safe(gearText, true)" in src)
static = "local src_build_ok = " + ("true" if static_ok else "false") + "\n"
chunk = (loader + static + prelude + helpers + body + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=statstest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
