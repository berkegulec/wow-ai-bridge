"""ClaudeChat.lua map points history (Feat.pointsHistory, /ai noktalar): the last map points of the
answers in every chat, newest first, at most 10, each the answer's own "wp" link (entry number
and point index), a blank line between link lines; no points: one line; the click goes through
the normal link handler without errors; English.

Usage: python tools/lua/pointstest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

tests_tr = r'''
local n = #lines()
SlashCmdList.CLAUDECHAT("noktalar")
check("no points yet", since(n):find("Claude henüz haritada bir yer göstermedi.", 1, true))
local function answer(q, points)
  local id = ask(q)
  K.onInbox({ answers = { { id = id, ok = true, text = "Orada.", points = points } } })
  runTimers()
end
answer("Hogger nerede?", { { map = "Elwynn Forest", x = 26.1, y = 86.4, label = "Hogger" } })
answer("Trainer?", { { map = "Teldrassil", x = 56, y = 59, label = "Dolanaar" }, { map = "Teldrassil", x = 40.2, y = 80.1, label = "" } })
for i = 1, 5 do answer("q" .. i, { { map = "Darkshore", x = i, y = i, label = "P" .. i }, { map = "Darkshore", x = 50 + i, y = 50, label = "Q" .. i } }) end
n = #lines()
SlashCmdList.CLAUDECHAT("noktalar")
local t = since(n)
check("header: 10 of 13", t:find("Son harita noktaları (en yenisi üstte, 10 / 13)", 1, true), t)
local links = {}
for l in t:gmatch("[^\n]+") do
  local data = l:match("|H(addon:claudechat:wp:%d+:%d+)|h")
  if data then links[#links + 1] = { data = data, text = l } end
end
check("10 links, newest first, point order kept within an answer", #links == 10 and links[1].text:find("[Haritada göster: P5  (Darkshore 5, 5)]", 1, true)
  and links[2].text:find("Q5", 1, true) and links[10].text:find("Q1", 1, true), links[1] and links[1].text)
check("blank line between link lines", (function()
  local all = lines()
  for i = n + 2, #all do if all[i]:find("|Haddon:claudechat:wp:", 1, true) and all[i - 1] ~= " " then return false end end
  return true
end)())
local chat
for _, f in ipairs(frames) do if f._kind == "ScrollingMessageFrame" then chat = f end end
local ok = pcall(chat._scripts.OnHyperlinkClick, chat, links[1].data, "x", "LeftButton")
check("click goes through the link handler", ok)
SlashCmdList.CLAUDECHAT("temizle")
n = #lines()
SlashCmdList.CLAUDECHAT("noktalar")
check("cleared chat: its points are gone", since(n):find("Claude henüz haritada bir yer göstermedi.", 1, true), since(n))
return finish()
'''

tests_en = r'''
local id = ask("Where?")
K.onInbox({ answers = { { id = id, ok = true, text = "There.", points = { { map = "Elwynn Forest", x = 26, y = 86, label = "Hogger" } } } } })
runTimers()
local n = #lines()
SlashCmdList.CLAUDECHAT("points")
check("EN: header", since(n):find("Last map points (newest first, 1 of 1)", 1, true), since(n))
return finish()
'''

H.main(sys.argv[1], tests_tr=tests_tr, tests_en=tests_en)
