"""ClaudeChat.lua "new in this version" (Feat.newsOffer): one quiet suggestion at login per
Feat.NEWS_ID; a click writes the short list into the chat and asks nothing; marked seen when
offered, so a later login (or a dismissed one) does not bring it back; English.

Usage: python tools/lua/newstest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

tests_tr = r'''
local shown = offerShown()
check("login: news suggestion", shown and shown:find("Bu sürümde yeni: neler eklendi?", 1, true), shown)
check("marked seen when offered", DB.newsSeen ~= nil)
for i in pairs(DB.pending) do DB.pending[i] = nil end
local n = #lines()
button("Sor"):Click()
runTimers()
local t = since(n)
check("click: the list in the chat, nothing asked", t:find("Bu sürümde yeni", 1, true) and t:find("/ai plan 2", 1, true) and next(DB.pending) == nil, t)
fire(frameFor("ADDON_LOADED"), "OnEvent", "PLAYER_LOGIN")
runTimers()
check("next login: not again", not (offerShown() or ""):find("Bu sürümde yeni", 1, true), offerShown())
return finish()
'''

tests_en = r'''
check("EN: news suggestion", (offerShown() or ""):find("New in this version: what was added?", 1, true), offerShown())
return finish()
'''

H.main(sys.argv[1], pre="ClaudeChatDB = nil\n", tests_tr=tests_tr, tests_en=tests_en)
