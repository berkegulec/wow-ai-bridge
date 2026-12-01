"""ClaudeChat.lua talent plan (Feat.TalentPlan, "@yetenek"): the app's `tp` list is checked
against the game's talents (GetNumTalentTabs / GetNumTalents / GetTalentInfo, Classic return
order, pcall), saved per character with unknown names, too high ranks and repeated levels left
out (said in the chat), names matched without case or "(Rank N)"; `/ai yetenek` shows done /
next; a learned rank marks a step done; the talent context line gains "plan: sıradaki ...";
the talent watcher's suggestion names the next planned talent and shows the plan on a click
without asking Claude (without a plan it still asks); `/ai yetenek sil` clears it; a failing or
missing talent API keeps the plan unchecked; the addon never calls LearnTalent.

Loads the whole addon with the mocked WoW UI of uitest.py (its prelude is reused as is) in
the Lua 5.1 DLL.

Usage: python tools/lua/talentplantest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
ui = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "uitest.py"), encoding="utf-8").read()
start = ui.index("prelude = r'''") + len("prelude = r'''")
base_prelude = ui[start:ui.index("'''", start)]
locale_src = open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "Locale_en.lua"), encoding="utf-8").read()

static_ok = True
static_msgs = []


def static(label, ok):
    global static_ok
    static_ok = static_ok and ok
    static_msgs.append(("OK    " if ok else "FAIL  ") + label)


static("the addon never learns a talent (no LearnTalent / LearnPreviewTalents)",
       "LearnTalent" not in src and "LearnPreviewTalents" not in src)

common = r'''
local failed = 0
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local clock = 1800000000
function time() return clock end
-- Two trees, Classic GetTalentInfo order: name, icon, tier, column, rank, maxRank
local trees = {
  { "Beast Mastery", { { "Improved Aspect of the Hawk", 0, 5 }, { "Endurance Training", 0, 5 }, { "Thick Hide", 0, 3 } } },
  { "Marksmanship", { { "Improved Concussive Shot", 0, 5 }, { "Efficiency", 0, 5 } } },
}
function GetNumTalentTabs() return #trees end
function GetTalentTabInfo(t) return trees[t][1], "icon", 0 end
function GetNumTalents(t) return #trees[t][2] end
function GetTalentInfo(t, i) local r = trees[t][2][i] return r[1], "icon", 1, i, r[2], r[3], false, true end
local points = 0
function UnitCharacterPoints() return points end
function UnitLevel() return 12 end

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
local function since(n) return table.concat(lines(), "\n", n + 1) end
local function ask(q)
  for id, p in pairs(DB.pending) do if not p.kind then DB.pending[id] = nil end end
  SlashCmdList.CLAUDECHAT(q)
  runTimers()
  for id, p in pairs(DB.pending) do if not p.kind then return id end end
end
local function ctx() return tostring(rawget(K, "lastPayload") or ""):match("ctx=([^;]*)") or "" end
local function answer(id, tp)
  K.onInbox({ answers = { { id = id, ok = true, text = "Beast Mastery önce.", tp = tp } } })
  runTimers()
end
local function button(text)
  for _, f in ipairs(frames) do if f._kind == "Button" and f._text == text then return f end end
end
local function offerShown(pattern)
  for _, f in ipairs(frames) do
    if f._kind == "FontString" and tostring(f._text):find(pattern, 1, true) and f._parent and f._parent._shown then return f._text end
  end
end
local watchFrame
for _, f in ipairs(frames) do if f._events and f._events.CHARACTER_POINTS_CHANGED then watchFrame = f end end
local function watch()
  fire(watchFrame, "OnEvent", "CHARACTER_POINTS_CHANGED")
  runTimers()
end
'''

tests_tr = r'''
local qid = ask("Bana 60'a kadar yetenek planı çıkar")
local n = #lines()
answer(qid, {
  { lv = 10, n = "improved aspect of the hawk", r = 1 },
  { lv = 11, n = "Improved Aspect of the Hawk (Rank 2)", r = 2 },
  { lv = 11, n = "Thick Hide", r = 1 },           -- same level twice: first wins
  { lv = 12, n = "Fake Talent", r = 1 },           -- unknown
  { lv = 13, n = "Thick Hide", r = 4 },            -- rank above its maximum (3)
  { lv = 14, n = "Efficiency", r = 1 },
  { lv = "x", n = "Thick Hide", r = 1 },           -- broken
})
local key
for k in pairs(DB.talentPlan or {}) do key = k end
local plan = key and DB.talentPlan[key]
check("plan saved per character, valid steps only, game names", plan and #plan.steps == 3 and plan.steps[1].n == "Improved Aspect of the Hawk"
  and plan.steps[2].lv == 11 and plan.steps[2].r == 2 and plan.steps[3].n == "Efficiency" and plan.steps[3].tab == 2 and not plan.unchecked,
  plan and #plan.steps)
check("saved line names the skipped talents", since(n):find("Yetenek planı kaydedildi: 3 adım. Tanınmayan yetenekler atlandı: Fake Talent, Thick Hide.", 1, true), since(n))

-- /ai yetenek
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
local shown = since(n)
check("/ai yetenek: done count and next step", shown:find("3 adım): 0 yapıldı.", 1, true)
  and shown:find("|cffffd200sıradaki:|r seviye 10: Improved Aspect of the Hawk 1", 1, true) and shown:find("seviye 14: Efficiency 1", 1, true), shown)

-- Learned rank 1: step 1 done
trees[1][2][1][2] = 1
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
shown = since(n)
check("learned rank marks the step done, next is rank 2", shown:find("1 yapıldı.", 1, true)
  and shown:find("sıradaki:|r seviye 11: Improved Aspect of the Hawk 2", 1, true) and not shown:find("seviye 10:", 1, true), shown)

-- Context line
ask("Sırada ne var?")
check("talent context line: plan next", ctx():find("plan: sıradaki Improved Aspect of the Hawk 2 (seviye 11), 1/3 yapıldı", 1, true), ctx():match("Yetenekler:[^\n]*"))

-- Watcher: a point to spend names the next planned talent, a click shows the plan (no question)
points = 1
clock = clock + 11 * 60
watch()
clock = clock + 11 * 60
watch()
local text = offerShown("plana göre sıradaki")
check("talent watcher names the next planned talent", text and text:find("1 yetenek puanı: plana göre sıradaki Improved Aspect of the Hawk 2", 1, true), text)
for id, p in pairs(DB.pending) do if not p.kind then DB.pending[id] = nil end end
n = #lines()
button("Sor"):Click()
runTimers()
local asked
for _, p in pairs(DB.pending) do if not p.kind then asked = true end end
check("click shows the plan, nothing asked", not asked and since(n):find("sıradaki:|r seviye 11", 1, true), since(n))

-- All done
trees[1][2][1][2] = 2
trees[2][2][2][2] = 1
ask("x")
check("all steps done", ctx():find("plan: hepsi yapıldı (3 adım)", 1, true), ctx():match("Yetenekler:[^\n]*"))

-- Delete
SlashCmdList.CLAUDECHAT("yetenek sil")
check("/ai yetenek sil clears this character's plan", DB.talentPlan[key] == nil)
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
check("/ai yetenek without a plan explains", since(n):find("Yetenek planın yok.", 1, true))
ask("y")
check("no plan: no plan part in the context", not ctx():find("plan:", 1, true))

-- Nothing valid
n = #lines()
local q3 = ask("yetenek planı nasıl olmalı?")
check("/ai yetenek <words> is a question, not the command", q3 ~= nil)
answer(q3, { { lv = 10, n = "Nope", r = 1 } })
check("no valid step: nothing saved, said so", DB.talentPlan[key] == nil and since(n):find("Yetenek planı kaydedilmedi", 1, true))

-- A failing talent API: kept unchecked
GetTalentInfo = function() error("no talents") end
answer(ask("yetenek planı 2"), { { lv = 10, n = "Whatever", r = 1 } })
check("talent API failing: plan kept unchecked", DB.talentPlan[key] and DB.talentPlan[key].unchecked == true and DB.talentPlan[key].steps[1].n == "Whatever")
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
check("/ai yetenek says the names could not be checked", since(n):find("adlar denetlenemedi", 1, true))

-- WoW Forever: no talent list; points spent per tree from GetSpecializationInfo's 7th value
GetNumTalentTabs, GetTalentInfo, GetNumTalents = nil, nil, nil
GetSpecializationInfo = function(i) return 100 + i, "Tree" .. i, "", 0, "DAMAGER", 1, 5 end
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
shown = since(n)
check("Forever without C_Traits: nothing marked done (the 7th value is not trusted)", shown:find("0 yapıldı.", 1, true) and not shown:find("tahmin edildi", 1, true), shown)
C_ClassTalents = { GetActiveConfigID = function() return 1 end }
C_Traits = { GetConfigInfo = function() return { treeIDs = { 9 } } end,
  GetTreeCurrencyInfo = function() return { { quantity = 0, spent = 1 } } end }
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
shown = since(n)
check("Forever with C_Traits: done estimated from the points spent", shown:find("1 yapıldı.", 1, true) and shown:find("Yapılanlar harcanan puan sayısından tahmin edildi", 1, true), shown)
C_ClassTalents, C_Traits = nil, nil
-- WoW Forever as read in game: a tiered talent API (GetMaxTalentTier, GetTalentTierInfo,
-- C_SpecializationInfo.GetTalentInfo({ tier, column }) as a table)
local grid = { { "Improved Aspect of the Hawk", "Endurance Training", "Thick Hide" }, { "Efficiency", "Improved Concussive Shot" } }
local picked = { 2, 0 } -- tier 1: column 2 (Endurance Training); tier 2: none
GetMaxTalentTier = function() return 2 end
GetTalentTierInfo = function(tier) return true, picked[tier] end
C_SpecializationInfo = { GetActiveSpecGroup = function() return 1 end,
  GetTalentInfo = function(q) local n = grid[q.tier] and grid[q.tier][q.column] if n then return { name = n, selected = picked[q.tier] == q.column } end end }
answer(ask("yetenek planı ver"), { { lv = 10, n = "Endurance Training", r = 1 }, { lv = 25, n = "Efficiency", r = 1 }, { lv = 30, n = "Nope", r = 1 } })
local fplan = DB.talentPlan[key]
check("Forever tiers: plan checked against the tier talents (unknown one skipped)", fplan and #fplan.steps == 2 and not fplan.unchecked
  and fplan.steps[1].tab == 1 and fplan.steps[1].i == 2 and fplan.steps[2].tab == 2, fplan and #fplan.steps)
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
shown = since(n)
check("Forever tiers: the chosen talent is done, the next is Efficiency", shown:find("1 yapıldı.", 1, true) and shown:find("sıradaki:|r seviye 25: Efficiency 1", 1, true)
  and not shown:find("tahmin edildi", 1, true), shown)
ask("Sırada ne var?")
check("Forever tiers: talents taken in the context", ctx():find("alınan yetenekler: Endurance Training", 1, true) and not ctx():find("ağaçlar", 1, true), ctx():match("Yetenekler:[^\n]*"))
-- the multi-value form (GetTalentInfoBySpecialization) when the table form gives nothing
C_SpecializationInfo = { GetTalentInfo = function() return nil end }
GetTalentInfoBySpecialization = function(spec, tier, column) local nm = grid[tier] and grid[tier][column] if nm then return tier * 10 + column, nm, "tex", picked[tier] == column end end
picked = { 2, 1 }
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
check("Forever tiers, multi-value form: both steps done", since(n):find("2 yapıldı.", 1, true), since(n))
GetMaxTalentTier, GetTalentTierInfo, C_SpecializationInfo, GetTalentInfoBySpecialization = nil, nil, nil, nil

-- WoW Forever as read in game (2026-12-02): the trees are one C_Traits tree. GetMaxTalentTier is 0
-- and GetNumUnspentTalents says 0, while the tree's currency has a point unspent.
GetMaxTalentTier = function() return 0 end
GetNumUnspentTalents = function() return 0 end
local nodes = {
  [101] = { entry = 1, rank = 2, max = 2, name = "Improved Aspect of the Hawk" },
  [102] = { entry = 2, rank = 1, max = 5, name = "Endurance Training" },
  [103] = { entry = 3, rank = 0, max = 1, name = "Efficiency" },
  [104] = { entry = 4, rank = 0, max = 1, spell = 19574 }, -- no overrideName: the spell's name
}
C_ClassTalents = { GetActiveConfigID = function() return 10145646 end }
C_Traits = {
  GetConfigInfo = function() return { name = "Hunter", treeIDs = { 1091 } } end,
  GetTreeNodes = function() return { 101, 102, 103, 104 } end,
  GetNodeInfo = function(_, id) local d = nodes[id] return { ID = id, isVisible = true, activeRank = d.rank, currentRank = d.rank, maxRanks = d.max,
    entryIDs = { d.entry }, activeEntry = d.rank > 0 and { entryID = d.entry, rank = d.rank } or nil, posX = id, posY = 100 } end,
  GetEntryInfo = function(_, e) return { definitionID = 500 + e } end,
  GetDefinitionInfo = function(def) for _, d in pairs(nodes) do if 500 + d.entry == def then return { overrideName = d.name, spellID = d.spell } end end end,
  GetTreeCurrencyInfo = function() return { { quantity = 1, spent = 3, maxQuantity = 11, spentInTree = 3 } } end,
}
C_Spell = { GetSpellName = function(id) return id == 19574 and "Bestial Wrath" or nil end }
ask("Sırada ne var?")
local yet = ctx():match("Yetenekler:[^\n]*") or ""
check("Forever C_Traits: talents taken with ranks, unspent from the tree currency", yet:find("alınan yetenekler: Improved Aspect of the Hawk 2/2, Endurance Training 1/5", 1, true)
  and yet:find("Endurance Training 1/5, 1 harcanmamış puan", 1, true), yet) -- Efficiency (rank 0) is not listed as taken
answer(ask("yetenek planı ver 2"), { { lv = 20, n = "Efficiency", r = 1 }, { lv = 40, n = "Bestial Wrath", r = 1 }, { lv = 41, n = "Nope", r = 1 } })
local tplan = DB.talentPlan[key]
check("Forever C_Traits: plan checked against the tree (spell-named node too, unknown skipped)", tplan and #tplan.steps == 2 and not tplan.unchecked
  and tplan.steps[2].n == "Bestial Wrath", tplan and #tplan.steps)
nodes[103].rank = 1
n = #lines()
SlashCmdList.CLAUDECHAT("yetenek")
check("Forever C_Traits: a taken talent counts done", since(n):find("1 yapıldı.", 1, true) and since(n):find("seviye 40: Bestial Wrath 1", 1, true), since(n))
GetMaxTalentTier, GetNumUnspentTalents, C_ClassTalents, C_Traits, C_Spell = nil, nil, nil, nil, nil

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

tests_en = r'''
answer(ask("Make me a talent plan up to 60"), { { lv = 10, n = "Improved Aspect of the Hawk", r = 1 }, { lv = 11, n = "Efficiency", r = 1 } })
local n = #lines()
SlashCmdList.CLAUDECHAT("talent")
local shown = since(n)
check("EN: /ai talent", shown:find("steps: 2): done 0.", 1, true) and shown:find("|cffffd200next:|r level 10: Improved Aspect of the Hawk 1", 1, true), shown)
ask("x")
check("EN: context", ctx():find("plan: next Improved Aspect of the Hawk 1 (level 10), 0/2 done", 1, true), ctx():match("Talents:[^\n]*"))
SlashCmdList.CLAUDECHAT("talent delete")
local key
for k in pairs(ClaudeChatDB.talentPlan) do key = k end
check("EN: /ai talent delete", key == nil)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p


def run(locale, tests, name):
    prelude = base_prelude.replace("local reloaded", 'LOCALE = "' + locale + '"\nlocal reloaded')
    loc = "(function(...)\n" + locale_src + "\nend)(\"ClaudeChat\", ns)\n"
    chunk = (prelude + loc + "\nlocal chunk = function(...)\n" + src + "\nend\nchunk(\"ClaudeChat\", ns)\n"
             + common + tests).encode("utf-8")
    L = lua.luaL_newstate()
    lua.luaL_openlibs(L)
    r = lua.luaL_loadbuffer(L, chunk, len(chunk), name.encode())
    if r == 0:
        r = lua.lua_pcall(L, 0, 1, 0)
    res = lua.lua_tolstring(L, -1, None)
    return r, res.decode("utf-8", "replace") if res else "(empty)"


r1, t1 = run("trTR", tests_tr, "=talentplantest")
r2, t2 = run("enUS", tests_en, "=talentplantest-en")
sys.stdout.reconfigure(encoding="utf-8")
print("\n".join(static_msgs))
print(("ERROR: " if r1 else "") + t1)
print("-- English interface")
print(("ERROR: " if r2 else "") + t2)
sys.exit(1 if r1 or r2 or "FAILED" in t1 or "FAILED" in t2 or not static_ok else 0)
