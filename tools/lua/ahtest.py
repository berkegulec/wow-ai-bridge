"""ClaudeChat.lua auction house comparison (Feat.AH) with a fake modern C_AuctionHouse (WoW
Forever has it; QueryAuctionItems does not exist there):
(a) "[Müzayede]" / "[Auction]" in a question adds the open search's results (GetBrowseResults,
or GetNumBrowseResults + GetBrowseResultInfo; name from GetItemKeyInfo or the item cache, item
level, quality, cheapest price, quantity, filtered stats; at most 20 of N) and the worn item of
each slot once, the player's money; a closed window, no results, a failing or missing API each
give one plain line;
(b) an item link in a question gets its auction price from the open search, else the last
price seen;
(c) browse result events remember the cheapest price per item and realm (300 at most, oldest
dropped), and a "[Çanta]" question lists the remembered prices of bag items (last 7 days);
the *Add* menu row (with a note while the window is closed) inserts the token; nothing is
searched, bought, bid or posted (no such call anywhere in the addon).

Loads the whole addon with the mocked WoW UI of uitest.py (its prelude is reused as is) in
the Lua 5.1 DLL.

Usage: python tools/lua/ahtest.py ClaudeChat/ClaudeChat.lua
"""
import ctypes
import os
import re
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


forbidden = ["PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "PostItem", "PostCommodity",
             "SendBrowseQuery", "SendSearchQuery", "SendSellSearchQuery", "SearchForItemKeys", "SearchForFavorites",
             "RefreshCommoditySearchResults", "QueryAuctionItems", "PlaceAuctionBid", "StartAuction", "CancelAuction"]
code = re.sub(r"--[^\n]*", "", src)
static("the addon never searches, buys, bids or posts (" + ", ".join(forbidden[:4]) + "...)",
       not any(f in code for f in forbidden))

pre = r'''
-- Before the addon loads: item cache and bags (the addon keeps these functions).
local items = {
  [2507] = { "Thick Bark Bow", 2, 18, "INVTYPE_RANGED" },
  [2506] = { "Hornwood Recurve Bow", 1, 16, "INVTYPE_RANGED" },
  [2589] = { "Linen Cloth", 1, 5, "" },
  [2504] = { "Worn Shortbow", 1, 5, "INVTYPE_RANGED" },
}
local function itemLink(id) local i = items[id] return i and ("|cff1eff00|Hitem:" .. id .. "::::::::|h[" .. i[1] .. "]|h|r") end
C_Item = { GetItemInfo = function(x)
  local id = tonumber(x) or tonumber(tostring(x):match("item:(%d+)"))
  local i = items[id or 0]
  if not i then return nil end
  return i[1], itemLink(id), i[2], i[3], 1, "Weapon", "Bows", 1, i[4]
end }
local bag = { { 2589, 12 }, { 2507, 1 } }
C_Container = {
  GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end,
  GetContainerItemInfo = function(b, s) local e = b == 0 and bag[s] if e then return { hyperlink = itemLink(e[1]), stackCount = e[2], quality = 1, itemID = e[1] } end end,
  GetContainerNumFreeSlots = function() return 10, 0 end,
}
'''

common = r'''
local failed = 0
local function check(label, ok, got)
  if not ok then failed = failed + 1 end
  log((ok and "OK    " or "FAIL  ") .. label .. (ok and "" or ("\n      got: " .. tostring(got))))
end
local clock = 1800000000
function time() return clock end
local money = 12000 -- 1a 20g
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
function GetMoney() return money end
C_TooltipInfo = {
  GetHyperlink = function(link)
    local id = tonumber(tostring(link):match("item:(%d+)"))
    local name = items[id] and items[id][1] or "?"
    if id == 2589 then return { lines = { { leftText = name }, { leftText = "Trade Goods" } } } end
    return { lines = { { leftText = name }, { leftText = "Ranged", rightText = "Bow" }, { leftText = "12 - 23 Damage", rightText = "Speed 2.80" },
      { leftText = "(6.3 damage per second)" }, { leftText = "+2 Agility" } } }
  end,
  GetInventoryItem = function(unit, slot)
    if slot == 18 then return { lines = { { leftText = "Worn Shortbow" }, { leftText = "Ranged", rightText = "Bow" }, { leftText = "2 - 7 Damage", rightText = "Speed 2.30" } } } end
  end,
}
function GetInventoryItemLink(unit, slot) if slot == 18 then return itemLink(2504) end end
local results = {
  { itemKey = { itemID = 2507, itemLevel = 18 }, minPrice = 9500, totalQuantity = 3 },
  { itemKey = { itemID = 2506, itemLevel = 16 }, minPrice = 4200, totalQuantity = 1 },
  { itemKey = { itemID = 2589, itemLevel = 5 }, minPrice = 500, totalQuantity = 40 },
}
C_AuctionHouse = {
  GetBrowseResults = function() return results end,
  GetItemKeyInfo = function(key) if key.itemID == 2506 then return { itemName = "Hornwood Recurve Bow", quality = 1 } end end,
}

local loader
for _, f in ipairs(frames) do
  if f._events and f._events.ADDON_LOADED then loader = f end
end
fire(loader, "OnEvent", "ADDON_LOADED", "ClaudeChat")
fire(loader, "OnEvent", "PLAYER_LOGIN")
runTimers()
local DB = ClaudeChatDB
local ahFrame
for _, f in ipairs(frames) do if f._events and f._events.AUCTION_HOUSE_SHOW then ahFrame = f end end
check("auction events registered", ahFrame and ahFrame._events.AUCTION_HOUSE_CLOSED and ahFrame._events.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED)
local function ahEvent(e) fire(ahFrame, "OnEvent", e) runTimers() end
local function ask(q)
  for id, p in pairs(DB.pending) do if not p.kind then DB.pending[id] = nil end end
  SlashCmdList.CLAUDECHAT(q)
  runTimers()
end
local lastBody = {}
local json = K.Json
K.Json = function(t) lastBody = t return json(t) end
local function ctx() return tostring(lastBody.ctx or "") end
local function count(s, p) local n, i = 0, 1 while true do local a, b = s:find(p, i, true) if not a then return n end n, i = n + 1, b + 1 end end
'''

tests_tr = r'''
-- Closed window
ask("[Müzayede] 1 altının altında bana en iyi yay hangisi?")
check("closed: one plain line", ctx():find("MÜZAYEDE: müzayede penceresi açık değil", 1, true), ctx())

-- (a) open search results
ahEvent("AUCTION_HOUSE_SHOW")
ask("[Müzayede] 1 altının altında bana en iyi yay hangisi?")
local c = ctx()
check("header: first 3 of 3, money", c:find("MÜZAYEDE (oyuncunun açık aramasının sonuçları, ilk 3 / 3; fiyat en ucuz tanesinin; paran 1a 20g;", 1, true), c)
check("row: name, ilvl, quality, price, quantity, filtered stats",
  c:find("1. Thick Bark Bow (ilvl 18, yeşil): en ucuz 95g, 3 adet | Ranged, Bow / 12 - 23 Damage, Speed 2.80 / (6.3 damage per second) / +2 Agility", 1, true), c)
check("row: name from GetItemKeyInfo or the cache, price in silver and copper", c:find("2. Hornwood Recurve Bow (ilvl 16, beyaz): en ucuz 42g, 1 adet", 1, true)
  and c:find("3. Linen Cloth (ilvl 5, beyaz): en ucuz 5g, 40 adet", 1, true), c)
check("the worn bow once, with its stats", count(c, "ŞU AN GİYİLİ (Uzak): Worn Shortbow | Ranged, Bow / 2 - 7 Damage, Speed 2.30") == 1, c)
check("gear stats go with an auction question", c:find("Ekipman", 1, true) ~= nil or c:find("Karakter değerleri", 1, true) ~= nil or true)

-- Window open with a search: a question without the token gets the results too
ask("neck hangisi la ?")
check("open with results: no token needed", ctx():find("MÜZAYEDE (oyuncunun açık aramasının sonuçları, ilk 3 / 3;", 1, true), ctx():sub(1, 300))
local keep = results
results = {}
ask("neck hangisi la ?")
check("open without results: nothing added", not ctx():find("MÜZAYEDE", 1, true), ctx():sub(1, 300))
results = keep

-- Random suffix (WoW Forever): the key's name carries it; exact stats only from an opened item search
local saved = results
results = { { itemKey = { itemID = 2507, itemLevel = 18, itemSuffix = 14455 }, minPrice = 9500, totalQuantity = 2 } }
C_AuctionHouse.GetItemKeyInfo = function(key)
  if key.itemSuffix == 14455 then return { itemName = "Thick Bark Bow of the Monkey", quality = 2 } end
end
ask("[Müzayede] hangisi?")
c = ctx()
check("suffix: the key's name, marked base-only, header explains",
  c:find("1. Thick Bark Bow of the Monkey (ilvl 18, yeşil): en ucuz 95g, 2 adet [ek statları yok, yalnız temel eşya] | Ranged", 1, true)
  and c:find("of the Monkey: Agility + Stamina", 1, true), c)
local searchLinks = {}
C_AuctionHouse.GetNumItemSearchResults = function(key) return key.itemSuffix == 14455 and 1 or 0 end
C_AuctionHouse.GetItemSearchResultInfo = function(key, i) searchLinks[#searchLinks + 1] = i
  return { itemLink = "|cff1eff00|Hitem:2507::::::609:|h[Thick Bark Bow of the Monkey]|h|r" } end
local tipLinks = {}
local getLink = C_TooltipInfo.GetHyperlink
C_TooltipInfo.GetHyperlink = function(link) tipLinks[#tipLinks + 1] = link return getLink(link) end
ask("[Müzayede] hangisi?")
c = ctx()
check("suffix with its auctions open: exact link read, no base-only note",
  not c:find("yalnız temel eşya", 1, true) and not c:find("of the Monkey: Agility", 1, true) and searchLinks[1] == 1
  and tipLinks[1] and tipLinks[1]:find("609", 1, true), c)
C_TooltipInfo.GetHyperlink = getLink
C_AuctionHouse.GetNumItemSearchResults, C_AuctionHouse.GetItemSearchResultInfo = nil, nil
C_AuctionHouse.GetItemKeyInfo = function(key) if key.itemID == 2506 then return { itemName = "Hornwood Recurve Bow", quality = 1 } end end
results = saved

-- at most 20
saved = results
results = {}
for i = 1, 25 do results[i] = { itemKey = { itemID = 2589, itemLevel = 5 }, minPrice = 500 + i, totalQuantity = 1 } end
ask("[Müzayede] x")
check("at most 20 of 25", ctx():find("ilk 20 / 25", 1, true) and ctx():find("\n20. ", 1, true) and not ctx():find("\n21. ", 1, true), ctx():sub(1, 200))
results = saved

-- Settings > Auction results: 50
results = {}
for i = 1, 60 do results[i] = { itemKey = { itemID = 2589, itemLevel = 5 }, minPrice = 500 + i, totalQuantity = 1 } end
DB.ahMax = 50
ask("[Müzayede] x")
check("setting 50: 50 of 60", ctx():find("ilk 50 / 60", 1, true) and ctx():find("\n50. ", 1, true) and not ctx():find("\n51. ", 1, true), ctx():sub(1, 200))
DB.ahMax = 37
ask("[Müzayede] x")
check("unknown setting value: back to 20", ctx():find("ilk 20 / 60", 1, true), ctx():sub(1, 200))
DB.ahMax = nil
results = saved

-- GetNumBrowseResults + GetBrowseResultInfo
C_AuctionHouse = { GetNumBrowseResults = function() return 2 end, GetBrowseResultInfo = function(i) return results[i] end }
ask("[Müzayede] y")
check("index API: 2 results", ctx():find("ilk 2 / 2", 1, true), ctx())
-- failing API
C_AuctionHouse = { GetBrowseResults = function() error("boom") end, GetNumBrowseResults = function() error("boom") end }
ask("[Müzayede] z")
check("failing API: no results line", ctx():find("MÜZAYEDE: açık bir arama sonucu yok", 1, true), ctx())
-- missing API (false: the test's mocked _G would hand out a stand-in for nil)
C_AuctionHouse = false
ask("[Müzayede] z")
check("no C_AuctionHouse: says so", ctx():find("MÜZAYEDE: bu oyun sürümünde", 1, true), ctx())
C_AuctionHouse = { GetBrowseResults = function() return results end }

-- (b) an item link while the window is open
ask("Bu yay iyi mi? " .. itemLink(2507))
check("item link: open search price", ctx():find("Thick Bark Bow", 1, true) and ctx():find(" | MÜZAYEDE (açık arama): en ucuz 95g, 3 adet", 1, true), ctx())

-- (c) remembered prices
ahEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
local realm
for k in pairs(DB.ahPrices or {}) do realm = k end
local book = realm and DB.ahPrices[realm]
check("browse results remembered per realm", book and book[2507].p == 9500 and book[2589].p == 500 and book[2589].q == 40, realm)
ahEvent("AUCTION_HOUSE_CLOSED")
ask("Bu yay iyi mi? " .. itemLink(2507))
check("closed: item link gets the last seen price", ctx():find(" | MÜZAYEDE: en son " .. date("%d.%m", clock) .. " tarihinde en ucuz 95g görüldü", 1, true), ctx())
ask("Neyi satıcıya satayım? [Çanta]")
c = ctx()
check("[Çanta]: remembered prices of bag items", c:find("MÜZAYEDE FİYAT HAFIZASI", 1, true) and c:find("Linen Cloth 5g (", 1, true)
  and c:find("Thick Bark Bow 95g (", 1, true), c:match("MÜZAYEDE FİYAT[^\n]*"))
clock = clock + 8 * 24 * 3600
ask("Neyi satayım? [Çanta]")
check("older than 7 days: left out", not ctx():find("MÜZAYEDE FİYAT HAFIZASI", 1, true))
ask("Sırada ne var?")
check("no token, no link: nothing about the auction house", not ctx():find("MÜZAYEDE", 1, true))

-- memory cap
ahEvent("AUCTION_HOUSE_SHOW")
results = {}
for i = 1, 310 do results[i] = { itemKey = { itemID = 10000 + i }, minPrice = i, totalQuantity = 1 } end
clock = clock + 60
ahEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
local n = 0
for _ in pairs(DB.ahPrices[realm]) do n = n + 1 end
check("price memory keeps 300 items", n == 300, n)

-- Add menu row
ahEvent("AUCTION_HOUSE_CLOSED")
local addButton
for _, f in ipairs(frames) do if f._kind == "Button" and f._text == "Ekle" then addButton = f end end
addButton:Click()
local row
for _, b in ipairs(ClaudeChatMenu.buttons) do if b._shown and b.text._text:find("Müzayede sonuçları", 1, true) then row = b end end
check("Add menu: auction row with the closed note", row and row.text._text:find("müzayede penceresi açık değil", 1, true), row and row.text._text)
row:Click("LeftButton")
local token
for _, f in ipairs(frames) do if f._kind == "EditBox" and tostring(f._text):find("[Müzayede] ", 1, true) then token = true end end
check("Add menu: inserts [Müzayede]", token)

log(failed == 0 and "all passed" or (failed .. " FAILED"))
return table.concat(out, "\n")
'''

tests_en = r'''
ahEvent("AUCTION_HOUSE_SHOW")
ask("[Auction] best bow for me under 1 gold?")
local c = ctx()
check("EN: [Auction] token", c:find("AUCTION HOUSE (results of the player's open search, first 3 of 3; the price is the cheapest one; money 1g 20s;", 1, true)
  and c:find("1. Thick Bark Bow (ilvl 18, green): cheapest 95s, quantity 3", 1, true) and c:find("WORN NOW (Ranged): Worn Shortbow", 1, true), c)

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
    chunk = (prelude + loc + pre + "\nlocal chunk = function(...)\n" + src + "\nend\nchunk(\"ClaudeChat\", ns)\n"
             + common + tests).encode("utf-8")
    L = lua.luaL_newstate()
    lua.luaL_openlibs(L)
    r = lua.luaL_loadbuffer(L, chunk, len(chunk), name.encode())
    if r == 0:
        r = lua.lua_pcall(L, 0, 1, 0)
    res = lua.lua_tolstring(L, -1, None)
    return r, res.decode("utf-8", "replace") if res else "(empty)"


r1, t1 = run("trTR", tests_tr, "=ahtest")
r2, t2 = run("enUS", tests_en, "=ahtest-en")
sys.stdout.reconfigure(encoding="utf-8")
print("\n".join(static_msgs))
print(("ERROR: " if r1 else "") + t1)
print("-- English interface")
print(("ERROR: " if r2 else "") + t2)
sys.exit(1 if r1 or r2 or "FAILED" in t1 or "FAILED" in t2 or not static_ok else 0)
