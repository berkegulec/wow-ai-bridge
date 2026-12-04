"""ClaudeChat.lua settings layout and "Defaults" (Feat.SETTINGS sections, Feat.resetSettings): the five
sections in order with every row once; the first click on Varsayılanlar only asks (nothing
changes), a second click within 5 seconds resets every setting (font size 13) and keeps the
language, chats and saved data; a second click later only asks again; English.

Usage: python tools/lua/settingstest.py ClaudeChat/ClaudeChat.lua
"""
import os
import re
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

src = open(sys.argv[1], encoding="utf-8").read()
block = src[src.index("Feat.SETTINGS = {"):src.index("local function defaultHelp()")]
titles = re.findall(r'^    title = "([^"]*)"', block, re.M)
labels = re.findall(r'label = "((?:[^"\\]|\\.)*)"', block)
statics = [
    ("five sections in order", titles == ["Görünüm", "Cevap gelince", "Sohbet ve çeviri", "Claude'a giden bilgiler", "Öneriler ve bekçiler"]),
    ("every row once (22)", len(labels) == 22 and len(set(labels)) == 22),
]

tests_tr = r'''
SlashCmdList.CLAUDECHAT("ayarlar")
local defaults = button("Varsayılanlar")
check("Defaults button", defaults ~= nil)
DB.offers, DB.translate, DB.breakEvery, DB.fontSize, DB.mobHints, DB.ahMax = false, "all", 60, 17, false, 200
DB.mutedOffers = { roll = "x" }
DB.phrases = { { en = "hi" } }
local sessions = #DB.sessions
defaults:Click()
check("first click: nothing changed yet", DB.offers == false and DB.translate == "all" and DB.fontSize == 17)
defaults:Click()
check("second click: settings back to defaults", DB.offers == nil and DB.translate == nil and DB.breakEvery == nil and DB.mobHints == nil
  and DB.mutedOffers == nil and DB.ahMax == nil and DB.fontSize == 13, DB.fontSize)
check("chats and saved data kept", #DB.sessions == sessions and DB.phrases and DB.phrases[1].en == "hi")
DB.offers = false
defaults:Click()
clock = clock + 10
defaults:Click()
check("second click after 5 seconds: only asks again", DB.offers == false)
return finish()
'''

tests_en = r'''
SlashCmdList.CLAUDECHAT("settings")
check("EN: Defaults button and section titles", button("Defaults") ~= nil)
local found = {}
for _, f in ipairs(frames) do if f._text == "Chat and translation" or f._text == "Suggestions and watchers" then found[f._text] = true end end
check("EN: new section titles", found["Chat and translation"] and found["Suggestions and watchers"])
return finish()
'''

H.main(sys.argv[1], tests_tr=tests_tr, tests_en=tests_en, statics=statics)
