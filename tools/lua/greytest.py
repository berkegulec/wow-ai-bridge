"""ClaudeChat.lua selling gray items (Feat.Grey, /ai gri): at an open vendor a quiet suggestion with
the count and value of gray items that have a sell price; the click sells only gray, unlocked,
priced items, at most 12 (the Buyback tab keeps 12), lists them and the Buyback note, says how
many are left; nothing without a vendor, in combat or without grays; closing the vendor drops the
suggestion; nothing is sold by itself; English.

Usage: python tools/lua/greytest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
bag = {}
local function add(id, name, quality, count, price, locked) bag[#bag + 1] = { id = id, name = name, q = quality, c = count, p = price, locked = locked } end
for i = 1, 13 do add(100 + i, "Junk " .. i, 0, 1, 10) end
add(200, "Broken Fang", 0, 3, 5)
add(300, "Linen Cloth", 1, 10, 13)
add(400, "Locked Junk", 0, 1, 50, true)
add(500, "Priceless Junk", 0, 1, 0)
sold = {}
C_Container = {
  GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end,
  GetContainerItemInfo = function(b, s) local e = b == 0 and bag[s] if e then return { hyperlink = "|cff9d9d9d|Hitem:" .. e.id .. "::::::::|h[" .. e.name .. "]|h|r", stackCount = e.c, quality = e.q, isLocked = e.locked, itemID = e.id } end end,
  GetContainerNumFreeSlots = function() return 5, 0 end,
  UseContainerItem = function(b, s) sold[#sold + 1] = bag[s].name end,
}
C_Item = { GetItemInfo = function(link)
  local id = tonumber(tostring(link):match("item:(%d+)"))
  for _, e in ipairs(bag) do if e.id == id then return e.name, link, e.q, 1, 1, "t", "s", 20, "", "tex", e.p end end
end }
combat = false
function InCombatLockdown() return combat end
'''

tests_tr = r'''
local n = #lines()
SlashCmdList.CLAUDECHAT("gri")
check("no vendor: nothing sold", #sold == 0 and since(n):find("önce bir satıcıyla konuş", 1, true), since(n))
fireAll("MERCHANT_SHOW")
runTimers()
check("vendor: quiet suggestion with count and value", (offerShown() or ""):find("Satıcı: 14 gri eşya (1g 45b). Satayım mı?", 1, true), offerShown())
check("nothing sold by itself", #sold == 0)
n = #lines()
button("Sor"):Click()
runTimers()
check("click: 12 sold, all gray", #sold == 12 and sold[1] == "Junk 1" and sold[12] == "Junk 12", #sold)
local t = since(n)
check("listed with total, Buyback note, how many left", t:find("Satılan gri eşya: 12, toplam 1g 20b:", 1, true) and t:find("Geri Al (Buyback)", 1, true)
  and t:find("2 gri eşya daha var", 1, true), t)
for i = 12, 1, -1 do table.remove(bag, i) end
sold = {}
SlashCmdList.CLAUDECHAT("gri")
check("second round: the rest (no white, locked or unpriced item)", #sold == 2 and sold[1] == "Junk 13" and sold[2] == "Broken Fang", table.concat(sold, ","))
combat = true
sold = {}
n = #lines()
SlashCmdList.CLAUDECHAT("gri")
check("combat: nothing sold", #sold == 0 and since(n):find("Dövüşteyken satış yapılmaz.", 1, true))
combat = false
fireAll("MERCHANT_CLOSED")
check("vendor closed: suggestion gone", not (offerShown() or ""):find("gri eşya", 1, true))
return finish()
'''

tests_en = r'''
fireAll("MERCHANT_SHOW")
runTimers()
check("EN: suggestion", (offerShown() or ""):find("Vendor: gray items 14 (1s 45c). Sell them?", 1, true), offerShown())
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
