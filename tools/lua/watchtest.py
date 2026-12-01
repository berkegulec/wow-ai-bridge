"""ClaudeChat.lua silent watchers (Feat.Watch): pet happiness, ammo, durability, free bag slots and
unspent talent points turn into one suggestion line each in the offer strip, without asking Claude.
Checks thresholds, the per-rule cooldown (per character), dropping a suggestion when the condition
clears, combat deferral, the setting, missing APIs, the "Supplies:" context line, the /ai test lines
and the event filter. Runs the real code with fakes in the Lua 5.1 DLL (same runner as memtest.py).

Usage: python tools/lua/watchtest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
body = src[src.index("-- Sessiz bekçiler:"):src.index("-- Çeviri: gelen sohbet")]
# Talent point readers (Feat.apiIn, Feat.talentTrees, Feat.talentPoints) live in the context block.
api_in = src[src.index("-- A function inside a C_ namespace"):src.index("function Feat.api(name, ...)")]
talent_body = api_in + src[src.index("-- WoW Forever's talent points through"):src.index("local function talentText()")]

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
local DB = {}
local Feat = {}
function Feat.api(name, ...)
  local fn = _G[name]
  if type(fn) ~= "function" then return nil end
  local function pass(ok, ...) if ok then return ... end end
  return pass(pcall(fn, ...))
end
function Feat.bagIDs() return { 0, 1, 2 } end
function Feat.petText() return "Pet: Shadowclaw (Cat)" end
local laters = {}
function Feat.later(key, delay, fn) laters[#laters + 1] = { key = key, delay = delay, fn = fn } end
local who = "Elune-Realm"
local function charKey() return who end
local now = 1800000000
function time() return now end
local combat = false
function InCombatLockdown() return combat end
C_Timer = { After = function() end }
local unitEvents = true -- false: this client has no RegisterUnitEvent
function CreateFrame()
  local f = { events = {}, unitEvents = {} }
  function f.RegisterEvent(self, e) self.events[#self.events + 1] = e end
  if unitEvents then
    function f.RegisterUnitEvent(self, e, unit) self.unitEvents[e] = unit end
  end
  function f.SetScript(self, _, fn) self.handler = fn end
  return f
end

-- Offer strip (same behaviour as the addon's offer/dropOffers)
local offers = {}
local function offer(key, text, question, extra, run, quiet)
  if DB.offers == false then return end
  for i = #offers, 1, -1 do
    if offers[i].key == key then table.remove(offers, i) end
  end
  local at = quiet and offers[1] and offers[1].key == "recap" and 2 or 1
  table.insert(offers, at, { key = key, text = text, question = question, extra = extra, quiet = quiet })
end
local function dropOffers(prefix)
  for i = #offers, 1, -1 do
    if offers[i].key:find(prefix, 1, true) == 1 then table.remove(offers, i) end
  end
end
local function find(key)
  for _, o in ipairs(offers) do
    if o.key == key then return o end
  end
end

-- Game state
local state
local items = {
  bow = { link = "|cffffffff|Hitem:2504|h[Worn Shortbow]|h|r", class = 2, sub = 2, subType = "Bows" },
  gun = { link = "|cffffffff|Hitem:2508|h[Old Blunderbuss]|h|r", class = 2, sub = 3, subType = "Guns" },
  thrown = { link = "|cffffffff|Hitem:2947|h[Small Throwing Knife]|h|r", class = 2, sub = 16, subType = "Thrown" },
  arrow = { link = "|cffffffff|Hitem:2512|h[Rough Arrow]|h|r", class = 6, sub = 2, subType = "Arrow" },
  bullet = { link = "|cffffffff|Hitem:2516|h[Light Shot]|h|r", class = 6, sub = 3, subType = "Bullet" },
  tunic = { link = "|cffffffff|Hitem:148|h[Rugged Tunic]|h|r", class = 4, sub = 2, subType = "Leather" },
}
local function reset()
  state = {
    pet = true, happy = 3, damage = 125, class = "HUNTER",
    slots = { [18] = items.bow, [0] = items.arrow, [5] = items.tunic }, ammo = 1000,
    durability = { [5] = { 80, 100 }, [18] = { 60, 75 } },
    bags = { [0] = { 10, 0 }, [1] = { 5, 0 }, [2] = { 40, 1 } }, -- bag 2 is a quiver (family 1)
    points = 0,
  }
  offers = {}
end
function UnitExists(unit) return unit == "pet" and state.pet end
function HasPetUI() return state.pet, state.pet end
function GetPetHappiness() if state.pet then return state.happy, state.damage, 0 end end
function UnitClass() return "Hunter", state.class end
function GetInventoryItemLink(unit, slot) local it = state.slots[slot]; return it and it.link end
function GetInventoryItemCount(unit, slot) return slot == 0 and state.ammo or 1 end
function GetItemInfo(link)
  for _, it in pairs(items) do
    if it.link == link then
      if it.uncached then return nil end
      return link:match("%[(.-)%]"), link, 1, 5, 1, "Weapon", it.subType, 1, "", 0, 1, it.class, it.sub
    end
  end
end
function GetInventoryItemDurability(slot) local d = state.durability[slot]; if d then return d[1], d[2] end end
function GetContainerNumFreeSlots(bag) local b = state.bags[bag]; if b then return b[1], b[2] end return 0, 0 end
function UnitCharacterPoints() return state.points, 0 end
-- Bag contents (WoW Forever keeps ammo in the quiver/bags, not in an ammo slot)
function GetContainerNumSlots(bag) return state.bagItems and state.bagItems[bag] and #state.bagItems[bag] or 0 end
function GetContainerItemInfo(bag, slot)
  local it = state.bagItems and state.bagItems[bag] and state.bagItems[bag][slot]
  if it then return 1, it.count, false, 1, false, false, it.item.link end
end
'''

tests = r'''
local W = Feat.Watch

-- Everything fine: nothing offered
reset()
W.check()
check("healthy: no suggestion", #offers == 0, #offers)

-- Pet unhappy
state.happy, state.damage = 1, 75
W.check()
local o = find("watch-pet")
check("unhappy pet: suggestion with damage", o and o.text == "Pet'in mutsuz (hasar %75): besle", o and o.text)
check("pet question attaches the bags", o and o.question:find("[Çanta]", 1, true) == 1, o and o.question)
check("rich context on: no extra", o and o.extra == nil, o and o.extra)
check("cooldown recorded per character", DB.watchSeen[who].pet == now, DB.watchSeen[who] and DB.watchSeen[who].pet)

-- Pet fed: the suggestion goes away
state.happy = 3
W.check()
check("happy again: suggestion dropped", find("watch-pet") == nil, #offers)

-- Unhappy again within 30 minutes: no new suggestion; after 30 minutes: again
state.happy = 1
now = now + 10 * 60
W.check()
check("cooldown: not offered again within 30 min", find("watch-pet") == nil, #offers)
now = now + 21 * 60
W.check()
check("after 30 min: offered again", find("watch-pet") ~= nil, #offers)

-- Another character has its own cooldown
offers = {}
who = "Other-Realm"
W.check()
check("other character: own cooldown", find("watch-pet") ~= nil, #offers)
who = "Elune-Realm"

-- No damage value: short text
reset()
DB.watchSeen = nil
state.happy, state.damage = 1, nil
W.check()
check("unhappy without damage", find("watch-pet") and find("watch-pet").text == "Pet'in mutsuz: besle", find("watch-pet") and find("watch-pet").text)

-- One stack (200) minus a few shots is not low; below 100 is
reset()
DB.watchSeen = nil
state.ammo = 199
W.check()
check("199 arrows: not low", find("watch-ammo") == nil, find("watch-ammo") and find("watch-ammo").text)
state.ammo = 43
W.check()
o = find("watch-ammo")
check("low ammo text", o and o.text == "Cephane azaldı: 43 Rough Arrow kaldı", o and o.text)
check("low ammo question names the ammo kind", o and o.question:find("silahım ok kullanıyor", 1, true), o and o.question)
state.ammo = 100
W.check()
check("100 or more: dropped", find("watch-ammo") == nil, #offers)

-- Not a hunter: a bow carried for its stats or for pulls gives no low / missing ammo suggestion
reset()
DB.watchSeen = nil
state.class = "WARRIOR"
state.ammo = 20
W.check()
check("warrior, few arrows: nothing", find("watch-ammo") == nil, find("watch-ammo") and find("watch-ammo").text)
state.slots[0] = nil
W.check()
check("warrior, no arrows: nothing", find("watch-ammo") == nil, find("watch-ammo") and find("watch-ammo").text)
state.slots[0] = items.bullet
W.check()
check("warrior, wrong ammo kind: still told", find("watch-ammo") and find("watch-ammo").text == "Light Shot silahına uymuyor: ok gerekir",
  find("watch-ammo") and find("watch-ammo").text)

-- Wrong ammo kind for the weapon
reset()
DB.watchSeen = nil
state.slots[0] = items.bullet
W.check()
o = find("watch-ammo")
check("mismatch text", o and o.text == "Light Shot silahına uymuyor: ok gerekir", o and o.text)
check("mismatch question attaches the bags", o and o.question:find("[Çanta]", 1, true) == 1, o and o.question)

-- Gun with bullets is fine, gun with arrows is not
reset()
DB.watchSeen = nil
state.slots[18], state.slots[0] = items.gun, items.bullet
W.check()
check("gun + bullets: fine", find("watch-ammo") == nil, find("watch-ammo") and find("watch-ammo").text)
state.slots[0] = items.arrow
W.check()
check("gun + arrows: mismatch", find("watch-ammo") and find("watch-ammo").text:find("mermi gerekir", 1, true), #offers)

-- No ammo equipped
reset()
DB.watchSeen = nil
state.slots[0] = nil
W.check()
check("no ammo slot item and none in bags", find("watch-ammo") and find("watch-ammo").text == "Cephane bitti: çantanda ok yok",
  find("watch-ammo") and find("watch-ammo").text)

-- WoW Forever: nothing in the ammo slot, arrows in the quiver are counted
reset()
DB.watchSeen = nil
state.slots[0] = nil
state.bagItems = { [2] = { { item = items.arrow, count = 200 }, { item = items.arrow, count = 150 } } }
W.check()
check("Forever: 350 arrows in the quiver, no warning", find("watch-ammo") == nil, find("watch-ammo") and find("watch-ammo").text)
local s = W.readAmmo()
check("Forever: counted from bags", s and s.bag and s.count == 350 and s.name == "Rough Arrow", s and s.count)
state.bagItems = { [2] = { { item = items.arrow, count = 43 } } }
W.check()
check("Forever: low arrows in bags", find("watch-ammo") and find("watch-ammo").text == "Cephane azaldı: 43 Rough Arrow kaldı",
  find("watch-ammo") and find("watch-ammo").text)
reset()
DB.watchSeen = nil
state.slots[0] = nil
state.bagItems = { [1] = { { item = items.bullet, count = 200 } } }
W.check()
check("Forever: only bullets for a bow", find("watch-ammo") and find("watch-ammo").text == "Çantandaki Light Shot silahına uymuyor: ok gerekir",
  find("watch-ammo") and find("watch-ammo").text)
state.bagItems = nil

-- Thrown weapon: no ammo rule
reset()
DB.watchSeen = nil
state.slots[18], state.slots[0] = items.thrown, nil
W.check()
check("thrown weapon: no ammo suggestion", find("watch-ammo") == nil, #offers)
local s, why = W.readAmmo()
check("thrown weapon: not needed", s == nil and why == "none", why)

-- Weapon not cached yet: a hunter still needs ammo, other classes skip
reset()
DB.watchSeen = nil
items.bow.uncached, items.arrow.uncached = true, true
state.ammo = 50
W.check()
check("uncached bow, hunter: low ammo", find("watch-ammo") and find("watch-ammo").text == "Cephane azaldı: 50 Rough Arrow kaldı", #offers)
s = W.readAmmo()
check("uncached: no mismatch check", s.need == "any" and not s.mismatch, s.need)
state.class = "WARRIOR"
s, why = W.readAmmo()
check("uncached bow, warrior: not needed", s == nil and why == "none", why)
items.bow.uncached, items.arrow.uncached = nil, nil

-- subType fallback when the client gives no class IDs
reset()
items.gun.class, items.gun.sub = nil, nil
state.slots[18], state.slots[0] = items.gun, items.arrow
s = W.readAmmo()
check("subType fallback: gun needs bullets", s and s.need == "bullet" and s.mismatch == true, s and s.need)
items.gun.class, items.gun.sub = 2, 3

-- Durability below 25%
reset()
DB.watchSeen = nil
state.durability[5] = { 10, 100 }
W.check()
o = find("watch-durability")
check("low durability text", o and o.text == "Zırhın %10: tamirci nerede?", o and o.text)
check("durability question names the worst item", o and o.question:find("Rugged Tunic: %10", 1, true), o and o.question)
state.durability[5] = { 25, 100 }
W.check()
check("25% is fine: dropped", find("watch-durability") == nil, #offers)

-- The strip names a weapon as a weapon (the bow is the lowest), unknown off-hand as gear
reset()
DB.watchSeen = nil
state.durability[18] = { 5, 75 }
W.check()
o = find("watch-durability")
check("low weapon: weapon text", o and o.text == "Silahın %6: tamirci nerede?", o and o.text)
check("low weapon: question names the bow", o and o.question:find("Worn Shortbow: %6", 1, true), o and o.question)
reset()
DB.watchSeen = nil
items.shield = { link = "|cffffffff|Hitem:2129|h[Large Round Shield]|h|r", class = 4, sub = 6, subType = "Shields" }
state.slots[17], state.durability[17] = items.shield, { 3, 50 }
W.check()
check("low shield: armor text", find("watch-durability") and find("watch-durability").text == "Zırhın %6: tamirci nerede?",
  find("watch-durability") and find("watch-durability").text)
items.shield.uncached = true
offers, DB.watchSeen = {}, nil
W.check()
check("uncached off-hand: gear text", find("watch-durability") and find("watch-durability").text == "Ekipmanın %6: tamirci nerede?",
  find("watch-durability") and find("watch-durability").text)
items.shield = nil

-- Bags: the quiver's free slots do not count
reset()
DB.watchSeen = nil
state.bags[0], state.bags[1] = { 2, 0 }, { 0, 0 }
W.check()
o = find("watch-bags")
check("2 slots left", o and o.text == "Çantada 2 yer kaldı", o and o.text)
check("bags question attaches the bags", o and o.question:find("[Çanta]", 1, true) == 1, o and o.question)
state.bags[0] = { 0, 0 }
DB.watchSeen = nil
offers = {}
W.check()
check("full bags", find("watch-bags") and find("watch-bags").text == "Çantan dolu", #offers)
state.bags[0] = { 3, 0 }
W.check()
check("3 slots: dropped", find("watch-bags") == nil, #offers)

-- Unspent talent point: a new one (level-up) waits 10 minutes, its own longer cooldown
reset()
DB.watchSeen = nil
W.talentSince = nil
state.points = 1
offer("level11", "Seviye 11 oldun: ne öğrenmeliyim, nerede kasmalıyım?", "q")
W.check()
check("new talent point: not offered right after the level-up", find("watch-talent") == nil, #offers)
now = now + 11 * 60
W.check()
check("level offer still showing: talent waits", find("watch-talent") == nil, #offers)
dropOffers("level")
W.check()
check("talent point after 10 minutes", find("watch-talent") and find("watch-talent").text == "1 harcanmamış yetenek puanın var", #offers)
offers = {}
now = now + 60 * 60
W.check()
check("talent: not again within 2 hours", find("watch-talent") == nil, #offers)
now = now + 61 * 60
W.check()
check("talent: again after 2 hours", find("watch-talent") ~= nil, #offers)
state.points = 0
W.check()
check("talent spent: dropped, wait reset", find("watch-talent") == nil and W.talentSince == nil, #offers)

-- Points left unspent from an earlier session: offered at the login check
reset()
DB.watchSeen = nil
state.points = 3
W.login = true
W.check()
W.login = nil
check("login: old points offered at once", find("watch-talent") and find("watch-talent").text == "3 harcanmamış yetenek puanın var", #offers)
W.talentSince = nil

-- Several at once, all with distinct keys
reset()
DB.watchSeen = nil
state.happy, state.ammo, state.points = 1, 20, 2
state.durability[5] = { 1, 100 }
state.bags[0], state.bags[1] = { 1, 0 }, { 0, 0 }
offer("recap", "Kaldığın yer: ...", "q") -- the login recap came 2 seconds earlier
laters = {}
W.login = true
W.check()
W.login = nil
check("login: at most two new suggestions per check", #offers == 3 and find("watch-pet") and find("watch-ammo")
  and not find("watch-durability"), #offers)
check("login: the recap stays in front", offers[1].key == "recap" and offers[2].quiet, offers[1].key)
check("held back: no cooldown used", DB.watchSeen[who].durability == nil and DB.watchSeen[who].talent == nil,
  DB.watchSeen[who].durability)
check("held back: another check scheduled", #laters == 1 and laters[1].key == "watch-more" and laters[1].delay == W.MORE_AFTER,
  #laters)
laters[1].fn()
check("next check: two more", #offers == 5 and find("watch-durability") and find("watch-bags") and not find("watch-talent"), #offers)
laters = {}
W.check()
W.talentSince = nil
check("five suggestions with distinct keys, recap still in front", #offers == 6 and find("watch-talent")
  and offers[1].key == "recap", #offers)
check("nothing held back: no extra check", #laters == 0, #laters)

-- Without a recap the newest suggestion goes in front
offers = {}
DB.watchSeen = nil
state.points = 0
W.check()
check("no recap: newest in front", offers[1] and offers[1].key == "watch-ammo" and offers[2].key == "watch-pet", offers[1] and offers[1].key)

-- Combat: nothing is checked, it waits for PLAYER_REGEN_ENABLED
reset()
DB.watchSeen = nil
state.happy = 1
combat = true
W.check()
check("in combat: nothing offered", #offers == 0 and W.deferred == true, #offers)
combat = false
laters = {}
W.onEvent("PLAYER_REGEN_ENABLED")
check("combat over: check scheduled", #laters == 1 and laters[1].key == "watch", #laters)
laters[1].fn()
check("after combat: offered", find("watch-pet") ~= nil and W.deferred == nil, #offers)

-- Event filter
laters = {}
W.onEvent("UNIT_POWER_UPDATE", "pet", "FOCUS")
W.onEvent("UNIT_POWER_UPDATE", "target", "HAPPINESS")
W.onEvent("UNIT_HAPPINESS", "player")
W.onEvent("UNIT_INVENTORY_CHANGED", "party1")
check("unrelated events ignored", #laters == 0, #laters)
W.onEvent("UPDATE_INVENTORY_DURABILITY")
W.onEvent("UNIT_INVENTORY_CHANGED", "player")
W.onEvent("BAG_UPDATE_DELAYED")
W.onEvent("CHARACTER_POINTS_CHANGED")
check("watched events schedule a check", #laters == 4, #laters)

-- Pet happiness ticks: only a change of level (1/2/3) since the last check schedules one
reset()
DB.watchSeen = nil
W.check() -- reads happiness 3
laters = {}
W.onEvent("UNIT_POWER_UPDATE", "pet", "HAPPINESS")
W.onEvent("UNIT_HAPPINESS", "pet")
check("happiness tick, same level: no check", #laters == 0, #laters)
state.happy = 2
W.onEvent("UNIT_HAPPINESS", "pet")
check("happiness level changed: check scheduled", #laters == 1 and laters[1].key == "watch", #laters)
laters[1].fn()
laters = {}
W.onEvent("UNIT_POWER_UPDATE", "pet", "HAPPINESS")
check("after the check: same level ignored again", #laters == 0, #laters)
state.pet = false
W.onEvent("UNIT_POWER_UPDATE", "pet")
check("pet gone: check scheduled", #laters == 1, #laters)
DB.watchers = false
laters = {}
W.onEvent("BAG_UPDATE_DELAYED")
check("watchers off: events do nothing", #laters == 0, #laters)
DB.watchers = nil

-- Setting off / offers off: nothing
reset()
DB.watchSeen = nil
state.happy = 1
DB.watchers = false
W.check()
check("watchers off: nothing", #offers == 0 and DB.watchSeen == nil, #offers)
DB.watchers = nil
DB.offers = false
W.check()
check("offers off: nothing, no cooldown used", #offers == 0 and DB.watchSeen == nil, #offers)
DB.offers = nil

-- Rich context off: the suggestion carries its own context line
reset()
DB.watchSeen = nil
DB.richContext = false
state.happy, state.ammo = 1, 20
W.check()
check("rich context off: pet extra", find("watch-pet").extra == "Pet: Shadowclaw (Cat)", find("watch-pet").extra)
check("rich context off: supplies extra", find("watch-ammo").extra and find("watch-ammo").extra:find("Malzeme: ", 1, true) == 1,
  find("watch-ammo").extra)
DB.richContext = nil

-- Supplies context line
reset()
state.ammo = 143
state.durability[5] = { 20, 100 }
check("supplies line", W.supplyText() == "Malzeme: cephane 143 Rough Arrow; en düşük dayanıklılık %20 (Rugged Tunic); genel çantalarda 15 boş yer",
  W.supplyText())
state.slots[0] = items.bullet
check("supplies line: mismatch", W.supplyText():find("cephane 143 Light Shot (silaha uymuyor, ok gerekir)", 1, true), W.supplyText())

-- /ai test lines
reset()
local lines = {}
local function add(ok, name, detail) lines[#lines + 1] = { ok = ok, name = name, detail = detail } end
W.report(add)
check("report: one line per rule", #lines == 6, #lines)
check("report: pet", lines[1].name == "Bekçi: pet" and lines[1].detail == "mutluluk 3/3" and lines[1].ok == true, lines[1].detail)
check("report: ammo", lines[2].detail == "1000 Rough Arrow", lines[2].detail)
check("report: durability", lines[3].detail == "en düşük %80", lines[3].detail)
check("report: bags", lines[4].detail == "15 boş yer", lines[4].detail)
check("report: talent", lines[6].detail == "0 harcanmamış puan (UnitCharacterPoints)", lines[6].detail)
state.pet = false
lines = {}
W.report(add)
check("report: no pet is info", lines[1].detail == "pet yok" and lines[1].ok == "info", lines[1].detail)

-- English: no "1 ... points", percent after the number, weapon / armor / gear
EN = loadEN()
reset()
DB.watchSeen = nil
state.points, state.happy = 1, 1
state.bags[0], state.bags[1] = { 1, 0 }, { 0, 0 }
state.durability[18] = { 5, 75 }
W.login = true
W.check()
offers = {}
DB.watchSeen = nil
W.check()
W.check()
W.check()
W.login = nil
W.talentSince = nil
check("EN talent", find("watch-talent") and find("watch-talent").text == "Unspent talent points: 1", find("watch-talent") and find("watch-talent").text)
check("EN bags", find("watch-bags") and find("watch-bags").text == "Bag slots left: 1", find("watch-bags") and find("watch-bags").text)
check("EN pet percent", find("watch-pet") and find("watch-pet").text == "Your pet is unhappy (damage 125%): feed it", find("watch-pet") and find("watch-pet").text)
check("EN weapon", find("watch-durability") and find("watch-durability").text == "Your weapon is at 6%: where is a repair vendor?",
  find("watch-durability") and find("watch-durability").text)
check("EN supplies line", W.supplyText():find("free slots in regular bags: 1", 1, true), W.supplyText())
EN = nil

-- APIs missing on this client: nothing breaks, nothing offered, test says "could not be read"
reset()
DB.watchSeen = nil
GetPetHappiness, GetInventoryItemDurability, UnitCharacterPoints, GetContainerNumFreeSlots, GetInventoryItemCount =
  nil, nil, nil, nil, nil
W.check()
check("missing APIs: no suggestion, no error", #offers == 0, #offers)
lines = {}
W.report(add)
local unread = 0
for _, l in ipairs(lines) do
  if l.detail == "okunamadı" and l.ok == false then unread = unread + 1 end
end
check("missing APIs: every rule 'okunamadı'", unread == 6, unread)
local savedLevel = UnitLevel
-- WoW Forever: no UnitCharacterPoints. The level, the specializations' 7th value and
-- HasPlayerEarnedATalentPoint must never give a count (that was the false "10 unspent points").
UnitLevel = function() return 19 end
GetSpecializationInfo = function(i) return 100 + i, "Tree" .. i, "", 0, "DAMAGER", 1, 0 end
GetNumSpecializations = function() return 3 end
C_SpecializationInfo = { HasPlayerEarnedATalentPoint = function() return true end }
offers = {}
DB.watchSeen = nil
W.talentSince = nil
W.login = true
W.check()
W.login = nil
check("Forever without C_Traits: no talent warning from the level or HasPlayerEarnedATalentPoint", find("watch-talent") == nil, find("watch-talent") and find("watch-talent").text)
lines = {}
W.report(add)
check("Forever without C_Traits: report 'okunamadı'", lines[6].detail == "okunamadı" and lines[6].ok == false, lines[6].detail)
-- C_Traits: the game's own count (sum of the tree's currencies)
local currency = { { traitCurrencyID = 1, quantity = 0, spent = 10, maxQuantity = 10 } }
C_ClassTalents = { GetActiveConfigID = function() return 77 end }
C_Traits = { GetConfigInfo = function(id) if id == 77 then return { treeIDs = { 5 } } end end,
  GetTreeCurrencyInfo = function(config, tree, exclude) if config == 77 and tree == 5 and exclude == true then return currency end end }
lines = {}
W.report(add)
check("C_Traits: every point spent -> 0", lines[6].detail == "0 harcanmamış puan (C_Traits.GetTreeCurrencyInfo)", lines[6].detail)
W.login = true
W.check()
W.login = nil
check("C_Traits: every point spent -> no warning", find("watch-talent") == nil)
currency = { { traitCurrencyID = 1, quantity = 2, spent = 8, maxQuantity = 10 } }
W.talentSince = nil
W.login = true
W.check()
W.login = nil
check("C_Traits: 2 unspent -> warning with the count", find("watch-talent") and find("watch-talent").text == "2 harcanmamış yetenek puanın var", find("watch-talent") and find("watch-talent").text)
currency = { { traitCurrencyID = 1, spent = 8 } }
lines = {}
W.report(add)
check("C_Traits without a quantity: 'okunamadı'", lines[6].detail == "okunamadı", lines[6].detail)
C_Traits = { GetConfigInfo = function() return { treeIDs = {} } end, GetTreeCurrencyInfo = function() return currency end }
lines = {}
W.report(add)
check("C_Traits without a tree: 'okunamadı'", lines[6].detail == "okunamadı", lines[6].detail)
-- WoW Forever as read in game: GetNumUnspentTalents gives the count (0 with every point spent)
C_ClassTalents, C_Traits = nil, nil
local unspent = 0
GetNumUnspentTalents = function() return unspent end
lines = {}
W.report(add)
check("Forever GetNumUnspentTalents: all spent -> 0", lines[6].detail == "0 harcanmamış puan (GetNumUnspentTalents)", lines[6].detail)
offers = {}
DB.watchSeen = nil
W.talentSince = nil
W.login = true
W.check()
W.login = nil
check("Forever GetNumUnspentTalents: all spent -> no warning (the old false '10')", find("watch-talent") == nil, find("watch-talent") and find("watch-talent").text)
unspent = 1
W.talentSince = nil
W.login = true
W.check()
W.login = nil
check("Forever GetNumUnspentTalents: 1 -> warning", find("watch-talent") and find("watch-talent").text == "1 harcanmamış yetenek puanın var", find("watch-talent") and find("watch-talent").text)
GetNumUnspentTalents = nil
GetSpecializationInfo, GetNumSpecializations, C_SpecializationInfo, C_ClassTalents, C_Traits = nil, nil, nil, nil, nil
UnitLevel = savedLevel
offers = {}
check("missing APIs: no supplies line", W.supplyText() == nil, W.supplyText())

-- A failing API only drops its own rule
reset()
DB.watchSeen = nil
GetPetHappiness = function() error("boom") end
UnitCharacterPoints = function() return 1 end
W.login = true
W.check()
W.login = nil
check("failing API: other rules still work", find("watch-talent") ~= nil and find("watch-pet") == nil, #offers)

-- Aspect (hunter): known aspect, none on, not resting / mounted / dead -> one suggestion
reset()
offers = {}
DB.watchSeen = nil
local auras = {}
C_UnitAuras = { GetAuraDataByIndex = function(unit, i) return auras[i] end }
IsSpellKnown = function(id) return id == 13165 end
GetSpellInfo = function(id) if id == 13165 then return "Aspect of the Hawk" end end
local resting = false
IsResting = function() return resting end
W.login = true
W.check()
W.login = nil
check("aspect: hunter without an aspect gets the suggestion", find("watch-aspect") and find("watch-aspect").text == "Aspect açık değil", find("watch-aspect") and find("watch-aspect").text)
auras = { { name = "Aspect of the Hawk", spellId = 14318 } }
W.check()
check("aspect on (by spell ID of another rank): dropped", find("watch-aspect") == nil)
auras = { { name = "Aspect of the Hawk" } }
lines = {}
W.report(add)
check("aspect on (by name): report", lines[5].name == "Bekçi: Aspect" and lines[5].detail == "açık: Aspect of the Hawk", lines[5].detail)
auras = {}
resting = true
DB.watchSeen = nil
W.check()
check("resting: no aspect suggestion", find("watch-aspect") == nil)
state.class = "WARRIOR"
lines = {}
W.report(add)
check("not a hunter: info line", lines[5].detail == "avcı değil" and lines[5].ok == "info", lines[5].detail)
C_UnitAuras, IsSpellKnown, IsResting = nil, nil, nil

-- start registers the events
local registered
local realCreate = CreateFrame
CreateFrame = function() local f = realCreate(); registered = f; return f end
W.start()
local want = { UNIT_HAPPINESS = true, UNIT_POWER_UPDATE = true, UNIT_PET = true, UPDATE_INVENTORY_DURABILITY = true,
  UNIT_INVENTORY_CHANGED = true, BAG_UPDATE_DELAYED = true, CHARACTER_POINTS_CHANGED = true, PLAYER_TALENT_UPDATE = true,
  PLAYER_LEVEL_UP = true, PLAYER_REGEN_ENABLED = true }
local n = 0
for _, e in ipairs(registered.events) do
  if want[e] then n = n + 1 end
end
for e in pairs(registered.unitEvents) do
  if want[e] then n = n + 1 end
end
check("start registers the watched events (PLAYER_TALENT_UPDATE too)", n == 10, n)
check("unit events only for their unit", registered.unitEvents.UNIT_HAPPINESS == "pet" and registered.unitEvents.UNIT_POWER_UPDATE == "pet"
  and registered.unitEvents.UNIT_PET == "player" and registered.unitEvents.UNIT_INVENTORY_CHANGED == "player" and #registered.events == 6,
  #registered.events)
-- No RegisterUnitEvent on this client (or it fails): plain RegisterEvent, onEvent filters
unitEvents = false
W.start()
check("no RegisterUnitEvent: all 10 with RegisterEvent", #registered.events == 10, #registered.events)
unitEvents = true
CreateFrame = function()
  local f = realCreate()
  f.RegisterUnitEvent = function() error("bad unit") end
  registered = f
  return f
end
W.start()
check("failing RegisterUnitEvent: falls back to RegisterEvent", #registered.events == 10, #registered.events)
CreateFrame = realCreate



log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

locale_src = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Locale_en.lua"), encoding="utf-8").read()
# loadEN() returns the English table (Locale_en.lua run as a function body with its "..." arguments)
loader = "local function loadEN() local function chunk(...) " + locale_src + " end local ns = {} chunk(nil, ns) return ns.EN end "
chunk = (loader + prelude + talent_body + body + tests).encode("utf-8")
lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
r = lua.luaL_loadbuffer(L, chunk, len(chunk), b"=watchtest")
if r == 0:
    r = lua.lua_pcall(L, 0, 1, 0)
res = lua.lua_tolstring(L, -1, None)
text = res.decode("utf-8", "replace") if res else "(empty)"
sys.stdout.reconfigure(encoding="utf-8")
print(("ERROR: " if r else "") + text)
sys.exit(1 if r or "FAILED" in text else 0)
