"""ClaudeChat.lua chat summary (Feat.ChatLog, /ai sohbetozeti): guild, officer, party, raid and
instance lines are kept in memory (60 at most, links turned into their [names], short author
names, secret values skipped; whispers and public channels not kept, nothing saved to DB);
/ai sohbetozeti asks once with the lines as extra (oldest first, 40 lines / 3000 letters at
most), "guild" / "grup" pick one kind; nothing to sum up: one line, nothing asked; the quick
menu row appears once there are lines; English.

Usage: python tools/lua/chatlogtest.py ClaudeChat/ClaudeChat.lua
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import addonharness as H

tests_tr = r'''
local function say(event, msg, who) fireAll(event, msg, who) end
local n = #lines()
check("nothing yet: one line, nothing asked", (function()
  for i in pairs(DB.pending) do DB.pending[i] = nil end
  SlashCmdList.CLAUDECHAT("sohbetozeti")
  runTimers()
  return since(n):find("Özetlenecek guild ya da grup sohbeti yok", 1, true) and next(DB.pending) == nil
end)())
say("CHAT_MSG_WHISPER", "secret plans", "Ana-Forever")
say("CHAT_MSG_CHANNEL", "WTS stuff", "Trader")
say("CHAT_MSG_GUILD", "anyone for |cff1eff00|Hitem:1::::::::|h[Deadmines]|h|r run?", "Thrall-Forever")
say("CHAT_MSG_PARTY", "need a sec", "Ana-Forever")
say("CHAT_MSG_RAID_WARNING", "pull in 5", "Leader")
issecretvalue = function(v) return v == "hidden" end
say("CHAT_MSG_GUILD", "hidden", "X")
issecretvalue = function() return false end
check("menu row once there are lines", (function()
  local quick = button("Hazır sorular")
  quick:Click()
  return row("Guild / grup sohbetini özetle (3 satır)") ~= nil
end)())
ClaudeChatMenu:Hide()
local id = ask("") -- clear pending
for i in pairs(DB.pending) do DB.pending[i] = nil end
SlashCmdList.CLAUDECHAT("sohbetozeti")
runTimers()
local c = ctx()
check("question with the count", body().q:find("Sohbeti kısaca özetle (3 satır)", 1, true), body().q)
check("lines oldest first, link names, short authors, no whisper or public channel",
  c:find("SOHBET (son satırlar, eskiden yeniye):", 1, true) and c:find("[guild] Thrall: anyone for [Deadmines] run?", 1, true)
  and c:find("[grup] Ana: need a sec", 1, true) and c:find("[grup] Leader: pull in 5", 1, true)
  and c:find("Thrall", 1, true) < c:find("Leader", 1, true) and not c:find("secret plans", 1, true) and not c:find("WTS", 1, true), c)
SlashCmdList.CLAUDECHAT("sohbetozeti guild")
runTimers()
check("guild only", body().q:find("(1 satır)", 1, true) and not ctx():find("need a sec", 1, true), body().q)
for i = 1, 80 do say("CHAT_MSG_GUILD", "line " .. i, "G") end
SlashCmdList.CLAUDECHAT("sohbetozeti")
runTimers()
check("40 lines at most, the newest", body().q:find("(40 satır)", 1, true) and ctx():find("G: line 80", 1, true) and not ctx():find("G: line 40\n", 1, true), body().q)
check("nothing saved to DB", DB.chatLog == nil)
return finish()
'''

tests_en = r'''
fireAll("CHAT_MSG_PARTY", "ready?", "Ana")
SlashCmdList.CLAUDECHAT("chatsummary")
runTimers()
check("EN: question and lines", body().q:find("Briefly sum up the chat (lines: 1)", 1, true) and ctx():find("[group] Ana: ready?", 1, true), ctx())
return finish()
'''

H.main(sys.argv[1], tests_tr=tests_tr, tests_en=tests_en)
