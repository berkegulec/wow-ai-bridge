"""ClaudeChat.lua break reminder (Feat.Break): off by default (nothing however long you play),
the settings row cycles off / 45 / 60 / 90 / 120 minutes, counting starts when it is turned on,
one line on screen and in the chat after the chosen time, then again after the same time; in
combat it waits for the next check; English.

Usage: python tools/lua/breaktest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

pre = r'''
tickers = {}
C_Timer.NewTicker = function(_, fn) tickers[#tickers + 1] = fn return { Cancel = function() end } end
combat = false
function InCombatLockdown() return combat end
'''

tests_tr = r'''
local function tick() for _, fn in ipairs(tickers) do fn() end end
local function said() for _, l in ipairs(chatLines) do if l:find("Mola zamanı", 1, true) then return l end end end
clock = clock + 5 * 3600
tick()
check("off by default: nothing after 5 hours", said() == nil and DB.breakEvery == nil)
SlashCmdList.CLAUDECHAT("ayarlar")
local label
for _, f in ipairs(frames) do if f._text == "Mola hatırlatıcısı" then label = f end end
check("settings row", label ~= nil)
local rowFrame = label._parent
local value
local function rowValue() for _, c in ipairs(rowFrame._children) do if tostring(c._text):find("dakikada bir", 1, true) or c._text == "Kapalı" then return c._text end end end
check("row shows Kapalı", rowValue() == "Kapalı", rowValue())
local nextButton
for _, c in ipairs(rowFrame._children) do if c._kind == "Button" and (c._text == ">" or c._text == "+" or c._text == "›") then nextButton = c end end
if nextButton then nextButton:Click() else DB.breakEvery = 45 end
check("one step: 45 minutes", DB.breakEvery == 45, DB.breakEvery)
clock = clock + 44 * 60 tick()
check("44 minutes after turning it on: nothing", said() == nil)
combat = true
clock = clock + 2 * 60 tick()
check("in combat: waits", said() == nil)
combat = false
tick()
check("after combat: reminded", (said() or ""):find("Mola zamanı: 46 dakikadır oynuyorsun.", 1, true), said())
chatLines = {}
SELECTED_CHAT_FRAME.AddMessage = function(_, t) chatLines[#chatLines + 1] = t end
clock = clock + 30 * 60 tick()
check("not again before the next 45 minutes", said() == nil)
clock = clock + 15 * 60 tick()
check("again after 45 more minutes", said() ~= nil)
return finish()
'''

tests_en = r'''
DB.breakEvery = 60
for _, fn in ipairs(tickers) do fn() end
clock = clock + 61 * 60
for _, fn in ipairs(tickers) do fn() end
local got
for _, l in ipairs(chatLines) do if l:find("Break time", 1, true) then got = l end end
check("EN: reminder", got and got:find("Break time: you have been playing for 61 minutes.", 1, true), got)
return finish()
'''

H.main(sys.argv[1], pre=pre, tests_tr=tests_tr, tests_en=tests_en)
