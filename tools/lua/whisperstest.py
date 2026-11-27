"""Offline test for the Whispers addon (Whispers/Whispers.lua + Locale_tr.lua).

1. Locale: every interface text (L"..." and the settings table) has a Turkish text in
   Locale_tr.lua, no unused keys, keys are English (no Turkish letters), %s/%d, |c...|r
   and line breaks match.
2. Turkish run (enUS client with WoWTR loaded, AI Chat loaded): loads the addon against a
   mocked WoW UI and drives it like the chat frame would: incoming whisper opens a window
   (hidden from the chat, sound, R target, no keyboard grab), WhatsApp style bubbles
   (theirs left, yours right in another color, width limit, day pill, few messages at the
   bottom), minimize to a tab, message
   while minimized (count, blink, toast), toast click, sending from the window and the
   server echo, shift-click item link, combat (tab only), /w from the normal chat, close
   with and without history, AFK and offline notices, GM and secret messages, Battle.net,
   /pm, tab rows, AI Chat translation link and copied answer, /reload restore (windows,
   tabs, positions, plain saved data), every settings row, wipe, language switch.
3. English run (enUS, no WoWTR): no Turkish letters anywhere on screen.

python tools/lua/whisperstest.py Whispers/Whispers.lua
"""
import ctypes
import os
import re
import sys

src_path = sys.argv[1]
src = open(src_path, encoding="utf-8").read()
tr_path = os.path.join(os.path.dirname(os.path.abspath(src_path)), "Locale_tr.lua")
tr_src = open(tr_path, encoding="utf-8").read()
sys.stdout.reconfigure(encoding="utf-8")
failed = False

# 1) Locale -----------------------------------------------------------------
LIT = r'"((?:[^"\\\n]|\\.)*)"'
TURKISH = re.compile(r"[çğıöşüÇĞİÖŞÜ]")


def strip_comments(text):
    out = []
    for line in text.split("\n"):
        res, quoted, j = "", False, 0
        while j < len(line):
            c = line[j]
            if c == "\\" and quoted:
                res += line[j:j + 2]
                j += 2
                continue
            if c == '"':
                quoted = not quoted
            if not quoted and line.startswith("--", j):
                break
            res += c
            j += 1
        out.append(res)
    return "\n".join(out)


code = strip_comments(src)
keys = []
for m in re.finditer(r"\bL" + LIT, code):
    keys.append(m.group(1))
a = code.index("Opt.ROWS = {")
rows = code[a:code.index("\n}\n", a)]
for m in re.finditer(r"(?:label|help) = " + LIT, rows):
    keys.append(m.group(1))
for m in re.finditer(r'\{\s*"\w+",\s*' + LIT + r"\s*\}", rows):
    keys.append(m.group(1))
keys = list(dict.fromkeys(keys))

tr = {}
for m in re.finditer(r"^  \[" + LIT + r"\] = " + LIT + r",$", tr_src, re.M):
    tr[m.group(1)] = m.group(2)

FMT = re.compile(r"%[-0-9.]*[sdfx%]")
problems = []
for k in keys:
    if k not in tr:
        problems.append("missing Turkish text: " + k)
    if TURKISH.search(k):
        problems.append("key is not English: " + k)
for k, v in tr.items():
    if k not in keys:
        problems.append("unused: " + k)
    if FMT.findall(k) != FMT.findall(v):
        problems.append(f"format codes differ: {k!r} -> {v!r}")
    if k.count("|c") != v.count("|c") or k.count("|r") != v.count("|r"):
        problems.append(f"color codes differ: {k!r} -> {v!r}")
    if k.count("\\n") != v.count("\\n"):
        problems.append(f"line breaks differ: {k!r} -> {v!r}")
for p in problems:
    print("FAIL  locale: " + p)
print(f"locale: {len(keys)} keys, {len(tr)} Turkish texts, {len(problems)} problems")
failed = failed or bool(problems)

# 2) and 3) Mocked UI ---------------------------------------------------------
prelude = r'''
local out = {}
local function log(...) local t = {} for i = 1, select("#", ...) do t[#t+1] = tostring((select(i, ...))) end out[#out+1] = table.concat(t, " ") end
local function check(label, ok) log((ok and "OK    " or "FAIL  ") .. label) end
local function noop() end

-- Unknown globals: an object whose fields and calls are all empty.
local loose
loose = setmetatable({}, { __index = function() return loose end, __call = function() return nil end })
local G = _G
setmetatable(G, { __index = function(_, k)
  if type(k) == "string" and k:match("^[A-Z]") and not k:match("^Whispers") then return loose end
end })

function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
tinsert = table.insert
date = os.date
local clock, now = 1800000000, 1000
function time() return clock end
function GetTime() return now end
local function advance(s) clock, now = clock + s, now + s end
local combat = false
function InCombatLockdown() return combat end
function UnitAffectingCombat() return combat end
function GetLocale() return LOCALE end
local loaded = { WoWTR = WOWTR, ClaudeChat = true }
C_AddOns = {
  IsAddOnLoaded = function(n) return loaded[n] and true or false end,
  GetAddOnInfo = function(n) if loaded[n] then return n, n, "", true, nil end return nil, nil, nil, false, "MISSING" end,
}
ClaudeChatDB = {}
function Ambiguate(name) return (name:gsub("%-Forever$", "")) end
function GetPlayerInfoByGUID(guid)
  if guid == "Player-1-HUNTER" then return "Hunter", "HUNTER" end
  if guid == "Player-1-MAGE" then return "Mage", "MAGE" end
end
RAID_CLASS_COLORS = { HUNTER = { r = 0.67, g = 0.83, b = 0.45 }, MAGE = { r = 0.25, g = 0.78, b = 0.92 } }
ChatTypeInfo = {
  WHISPER = { r = 1, g = 0.5, b = 1 }, WHISPER_INFORM = { r = 1, g = 0.5, b = 1 },
  BN_WHISPER = { r = 0, g = 1, b = 0.96 }, BN_WHISPER_INFORM = { r = 0, g = 1, b = 0.96 },
}
local sent = {}
local function recordSend(msg, kind, _, target) sent[#sent + 1] = { msg = msg, kind = kind, target = target } end
SendChatMessage = recordSend
C_ChatInfo = { SendChatMessage = recordSend }
function BNSendWhisper(id, msg) sent[#sent + 1] = { msg = msg, kind = "BN", target = id } end
local sounds, flashes = 0, 0
function PlaySound() sounds = sounds + 1 end
function FlashClientIcon() flashes = flashes + 1 end
local tell
function ChatEdit_SetLastTellTarget(name, kind) tell = name .. "/" .. kind end
ChatFrameUtil = {}
function ChatEdit_InsertLink() return false end
local filters = {}
function ChatFrame_AddMessageEventFilter(event, fn) filters[event] = filters[event] or {} table.insert(filters[event], fn) end
local itemRefs = {}
function SetItemRef(link) itemRefs[#itemRefs + 1] = link end
function issecretvalue(v) return v == "<secret>" end
ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
NUM_CHAT_WINDOWS = 1
local reloaded
function ReloadUI() reloaded = true end
local printed = {}
function print(...) local t = {} for i = 1, select("#", ...) do t[#t+1] = tostring((select(i, ...))) end printed[#printed+1] = table.concat(t, " ") end
function hooksecurefunc(a, b, c)
  local t, k, fn = G, a, b
  if type(a) == "table" then t, k, fn = a, b, c end
  local old = t[k]
  t[k] = function(...) local r = { old(...) } fn(...) return unpack(r) end
end
BackdropTemplateMixin = {}
SOUNDKIT = { TELL_MESSAGE = 3081 }
UISpecialFrames = {}
SlashCmdList = {}
local timers, tickers = {}, {}
C_Timer = {
  After = function(_, fn) timers[#timers + 1] = fn end,
  NewTicker = function(_, fn) local t = { fn = fn } function t:Cancel() self.cancelled = true end tickers[#tickers + 1] = t return t end,
}
local function runTimers() local t = timers timers = {} for _, fn in ipairs(t) do fn() end end
local function runTickers() for _, t in ipairs(tickers) do if not t.cancelled then t.fn() end end end
local function activeTicker() for _, t in ipairs(tickers) do if not t.cancelled then return true end end return false end

-- Frames ------------------------------------------------------------------
local M = {}
local W = { __index = function(t, k) local m = M[k] if m then return m end if type(k) == "string" and k:match("^[A-Z]") then return noop end end }
local frames = {}
local function widget(kind, name, parent)
  local w = setmetatable({ _kind = kind, _name = name, _shown = true, _w = 0, _h = 0, _scripts = {}, _text = "", _children = {}, _parent = parent }, W)
  if type(parent) == "table" and parent._children then parent._children[#parent._children + 1] = w end
  frames[#frames + 1] = w
  if name then G[name] = w end
  return w
end
local function fire(w, e, ...) local fn = w._scripts[e] if fn then fn(w, ...) end end
local focus
function M:SetScript(e, fn) self._scripts[e] = fn end
function M:GetScript(e) return self._scripts[e] end
function M:HookScript(e, fn) local old = self._scripts[e] self._scripts[e] = old and function(...) old(...) fn(...) end or fn end
function M:Show() if not self._shown then self._shown = true fire(self, "OnShow") end end
function M:Hide() if self._shown then self._shown = false fire(self, "OnHide") end end
function M:SetShown(v) if v then self:Show() else self:Hide() end end
function M:IsShown() return self._shown end
function M:GetParent() return self._parent end
local function sized(self, w, h) if w ~= self._w or h ~= self._h then self._w, self._h = w, h fire(self, "OnSizeChanged", w, h) end end
function M:SetSize(w, h) sized(self, w, h) end
function M:SetWidth(w) sized(self, w, self._h) end
function M:SetHeight(h) sized(self, self._w, h) end
function M:GetWidth() return self._w end
function M:GetHeight() return self._h end
function M:SetText(t) self._text = t or "" end
function M:GetText() return self._text end
function M:Insert(t) self._text = self._text .. t end
function M:GetStringWidth() return #tostring(self._text) * 6 end
function M:GetStringHeight() return 14 end
function M:SetPoint(p, a, b, c, d) self._point = { p, a, b, c, d } end
function M:ClearAllPoints() self._point = nil end
function M:GetPoint() local p = self._point or { "CENTER" } return p[1], p[2], p[3], p[4], p[5] end
function M:GetFont() return "font.ttf", 13, "" end
function M:SetFont() return true end
function M:CreateFontString(name) return widget("FontString", name, self) end
function M:CreateTexture(name) return widget("Texture", name, self) end
function M:RegisterEvent(e) self._events = self._events or {} self._events[e] = true end
function M:UnregisterEvent(e) if self._events then self._events[e] = nil end end
function M:Click(button) fire(self, "OnClick", button or "LeftButton") end
function M:AddMessage(t) self._lines = self._lines or {} self._lines[#self._lines + 1] = t end
function M:Clear() self._lines = {} end
function M:SetBackdropColor(r, g, b, a) self._bg = { r, g, b, a } end
function M:SetFocus() if focus ~= self then if focus then local f = focus focus = nil fire(f, "OnEditFocusLost") end focus = self fire(self, "OnEditFocusGained") end end
function M:ClearFocus() if focus == self then focus = nil fire(self, "OnEditFocusLost") end end
function M:HasFocus() return focus == self end

function CreateFrame(kind, name, parent) return widget(kind, name, parent) end
function CreateFont(name) return widget("Font", name) end
UIParent = widget("Frame", "UIParent")
ChatFontNormal = widget("Font", "ChatFontNormal")
ChatFrame1 = widget("ScrollingMessageFrame", "ChatFrame1")
DEFAULT_CHAT_FRAME = ChatFrame1

local function dispatch(event, ...)
  for _, f in ipairs(frames) do
    if f._events and f._events[event] and f._scripts.OnEvent then f._scripts.OnEvent(f, event, ...) end
  end
end
-- Like the real chat frame: filters first (true hides the line), then the line in
-- ChatFrame1, then the event reaches the addon's frames. Returns: hidden.
local function chat(event, ...)
  local hidden = false
  for _, fn in ipairs(filters[event] or {}) do
    if fn(ChatFrame1, event, ...) then hidden = true break end
  end
  if not hidden then ChatFrame1:AddMessage(tostring((...))) end
  dispatch(event, ...)
  return hidden
end
-- Whisper event arguments arg1..arg13.
local function W(msg, author, lineID, guid, flags, bnID)
  return msg, author, "", "", author, flags or "", 0, 0, "", 0, lineID or 0, guid or "", bnID or 0
end
local function win(key) -- newest window of a person
  for i = #frames, 1, -1 do local f = frames[i] if f.key == key and f.bubbles then return f end end
end
-- Shown bubbles of a window in order; day pills have no line.
local function bubbles(f)
  local t = {}
  for _, b in ipairs(f.bubbles) do if b:IsShown() then t[#t + 1] = b end end
  return t
end
local function count(f) local n = 0 for _, b in ipairs(bubbles(f)) do if b.line then n = n + 1 end end return n end
local function last(f) local t = bubbles(f) return t[#t] end
local function lastLine(f) local b = last(f) return b and b.text:GetText() or "" end
local function has(f, text) for _, b in ipairs(bubbles(f)) do if b.text:GetText():find(text, 1, true) then return true end end return false end
local function tabs()
  local t = {}
  for i = 1, 30 do local b = G["WhispersTab" .. i] if b and b:IsShown() then t[#t + 1] = b end end
  return t
end
local ns = {}
'''

tests_tr = r'''
dispatch("ADDON_LOADED", "Whispers")
dispatch("PLAYER_LOGIN")
check("saved data created", WhispersDB and WhispersDB.fontSize == 13 and type(WhispersCharDB.people) == "table")
check("chat filter waits one frame (AI Chat's own filter first)", filters.CHAT_MSG_WHISPER == nil)
runTimers()
check("chat filter on whispers, Battle.net, AFK/DND, system", filters.CHAT_MSG_WHISPER and filters.CHAT_MSG_BN_WHISPER_INFORM and filters.CHAT_MSG_AFK and filters.CHAT_MSG_SYSTEM)

-- Incoming whisper out of combat
local hidden = chat("CHAT_MSG_WHISPER", W("Selam avcı, grup?", "Thrall-Forever", 501, "Player-1-HUNTER"))
local T = win("c:thrall")
check("incoming: hidden from the normal chat", hidden)
check("incoming: Thrall's window opened", T and T:IsShown())
check("title in class color", T.title:GetText():find("|cffaad372Thrall", 1, true))
local first, b1 = bubbles(T)[1], last(T)
check("day pill 'Bugün' in the middle first", first.line == nil and first.text:GetText() == "Bugün" and first.side == "center" and first._point[1] == "TOP")
check("their message: left bubble with its time", lastLine(T) == "Selam avcı, grup?" and b1.side == "left" and b1._point[1] == "TOPLEFT" and b1.time:GetText() == date("%H:%M", time()))
check("Turkish interface (WoWTR loaded): [Çevir] next to their bubble", b1.tr:IsShown() and b1.tr.label:GetText():find("Çevir", 1, true))
check("sound, taskbar flash, R reply target", sounds == 1 and flashes == 1 and tell == "Thrall-Forever/WHISPER")
check("window that opened by itself does not take the keyboard", not T.input:HasFocus())
check("no toast while the window is open", not WhispersToast)
advance(2)
chat("CHAT_MSG_WHISPER", W("Neredesin?", "Thrall-Forever", 502, "Player-1-HUNTER"))
check("same person 2 s later: line added, no second sound", count(T) == 2 and sounds == 1)

-- AI Chat translation
local src = last(T)
src.tr:Click()
check("[Çevir] clicks AI Chat's own link, button says Çevriliyor", itemRefs[#itemRefs] == "addon:claudechat:tr:502:0" and src.tr.label:GetText():find("Çevriliyor", 1, true))
chat("CHAT_MSG_WHISPER", W("Ve?", "Thrall-Forever", 5021, "Player-1-HUNTER"))
ChatFrame1:AddMessage("|cffd97757Claude|r |cff8a8a8aThrall:|r Where are you?")
local list, at = bubbles(T), nil
for i, b in ipairs(list) do if b.text:GetText() == "Where are you?" then at = i end end
check("AI Chat's answer goes right under its original", at and list[at - 1] == src and list[at + 1].text:GetText() == "Ve?" and list[at].time:GetText():find("Çeviri", 1, true) and list[at].side == "left")
check("translated line: no more [Çevir]", not src.tr:IsShown())
ChatFrame1:AddMessage("|cffd97757Claude|r |cff8a8a8aThrall:|r Unasked")
check("only an awaited translation is copied", not has(T, "Unasked"))

-- Minimize to a tab
T.mini:Click()
local tb = tabs()
check("minimize: window hidden, one tab 'Thrall'", not T:IsShown() and #tb == 1 and tb[1].text:GetText() == "Thrall" and WhispersStrip:IsShown())
check("strip sits above the chat box", WhispersStrip._point[2] == ChatFrame1 and WhispersStrip._point[3] == "TOPLEFT")
check("state saved as minimized", WhispersCharDB.people["c:thrall"].state == "min")
advance(10)
chat("CHAT_MSG_WHISPER", W("Hadi gel", "Thrall-Forever", 503, "Player-1-HUNTER"))
tb = tabs()
check("message while minimized: stays minimized, tab shows (1)", not T:IsShown() and tb[1].text:GetText():find("(1)", 1, true))
check("toast: who and the line", WhispersToast:IsShown() and WhispersToast.text:GetText():find("Thrall", 1, true) and WhispersToast.text:GetText():find("Hadi gel", 1, true))
check("sound again after the quiet time", sounds == 2)
runTickers()
check("tab blinks: orange", tb[1]._bg[1] == 0.85)
runTickers()
check("tab blinks: dark", tb[1]._bg[1] == 0.1)
WhispersToast:Click("LeftButton")
check("toast click: window open, cursor in its box, strip empty", T:IsShown() and T.input:HasFocus() and #tabs() == 0 and not WhispersStrip:IsShown())
check("unread cleared, blinking stopped", WhispersCharDB.people["c:thrall"].unread == 0 and not activeTicker())
check("history redrawn: 4 whispers + 1 translation", count(T) == 5)
ClaudeChatDB.translate = "off"
T.mini:Click()
tabs()[1]:Click("LeftButton")
check("AI Chat translation off: no [Çevir]", not last(T).tr:IsShown())
ClaudeChatDB.translate = nil

-- Sending from the window
T.input:SetText("geliyorum")
T.input._scripts.OnEnterPressed(T.input)
local s = sent[#sent]
check("Enter whispers the text to Thrall, box cleared", s and s.msg == "geliyorum" and s.kind == "WHISPER" and s.target == "Thrall-Forever" and T.input:GetText() == "")
hidden = chat("CHAT_MSG_WHISPER_INFORM", W("geliyorum", "Thrall-Forever", 504))
local mine = last(T)
check("server echo: hidden from chat, my bubble on the right", hidden and lastLine(T) == "geliyorum" and mine.side == "right" and mine._point[1] == "TOPRIGHT")
check("my bubble has another color", mine._bg[1] == 0.4 and src._bg[1] == 0.15)
local long = string.rep("uzun mesaj ", 12)
chat("CHAT_MSG_WHISPER_INFORM", W(long, "Thrall-Forever", 5041))
check("long message wraps at 3/4 of the width", last(T)._w <= T.content._w * 0.75 + 0.5 and last(T)._w > 100)
T.scroll:SetSize(302, 600)
runTimers()
check("few messages sit at the bottom of a tall window", bubbles(T)[1]._point[5] < -200)
T.input:SetText("  ")
T.input._scripts.OnEnterPressed(T.input)
check("empty Enter: nothing sent, keyboard released", #sent == 1 and not T.input:HasFocus())
T.input:SetFocus()
ChatEdit_InsertLink("|cff0070dd|Hitem:2361::::::::9:::::::|h[Battleworn Hammer]|h|r")
check("shift-click puts the item link in the focused box", T.input:GetText():find("[Battleworn Hammer]", 1, true))
T.input:SetText("")
T.input:ClearFocus()

-- Combat: a new person only gets a tab
combat = true
advance(10)
chat("CHAT_MSG_WHISPER", W("Yardım lazım", "Jaina-Forever", 505, "Player-1-MAGE"))
local J = win("c:jaina")
tb = tabs()
check("in combat: no window, Jaina's tab with (1)", not (J and J:IsShown()) and #tb == 1 and tb[1].text:GetText():find("Jaina", 1, true) and tb[1].text:GetText():find("(1)", 1, true))
check("in combat: toast and sound", WhispersToast:IsShown() and WhispersToast.text:GetText():find("Jaina", 1, true) and sounds == 3)
combat = false

-- /w typed in the normal chat
hidden = chat("CHAT_MSG_WHISPER_INFORM", W("selam", "Sylvanas-Forever", 506))
local S = win("c:sylvanas")
check("/w from the normal chat opens that window, not focused", hidden and S and S:IsShown() and not S.input:HasFocus() and lastLine(S) == "selam" and last(S).side == "right")
WhispersDB.outgoingOpens = false
hidden = chat("CHAT_MSG_WHISPER_INFORM", W("naber", "Anduin-Forever", 507))
check("setting off: /w opens nothing and stays in the chat", not hidden and not win("c:anduin"))
hidden = chat("CHAT_MSG_WHISPER_INFORM", W("ikinci", "Sylvanas-Forever", 508))
check("setting off: an open window still gets it, hidden from chat", hidden and has(S, "ikinci"))
WhispersDB.outgoingOpens = nil

-- Close: history kept unless the setting is off
S.close:Click()
check("close: window gone, no tab for it", not S:IsShown() and #tabs() == 1)
check("close: history kept", #WhispersCharDB.people["c:sylvanas"].lines == 2)
chat("CHAT_MSG_WHISPER", W("dönüyorum", "Sylvanas-Forever", 509, "Player-1-MAGE"))
check("new message reopens it with the history", S:IsShown() and count(S) == 3)
WhispersDB.keepHistory = false
S.close:Click()
check("history off: closing deletes the conversation", #WhispersCharDB.people["c:sylvanas"].lines == 0)
WhispersDB.keepHistory = nil

-- Notices
hidden = chat("CHAT_MSG_AFK", "Yemekteyim", "Thrall-Forever")
check("AFK reply: notice in the middle of Thrall's window, hidden", hidden and lastLine(T) == "AFK: Yemekteyim" and last(T).side == "center")
hidden = chat("CHAT_MSG_SYSTEM", "No player named 'Thrall' is currently playing.")
check("offline notice in the window, hidden", hidden and lastLine(T):find("Çevrimiçi değil", 1, true))
hidden = chat("CHAT_MSG_SYSTEM", "No player named 'Kimse' is currently playing.")
check("offline notice for someone without a window stays in the chat", not hidden)

-- GM, secret values
hidden = chat("CHAT_MSG_WHISPER", W("GM mesajı", "Gamemaster-Forever", 510, "", "GM"))
local GM = win("c:gamemaster")
check("GM whisper: window, and also stays in the chat", not hidden and GM and GM:IsShown())
GM.close:Click()
hidden = chat("CHAT_MSG_WHISPER", W("<secret>", "Gizli", 511))
check("secret message: left to the chat, no window, no error", not hidden and not win("c:gizli"))

-- Battle.net
C_BattleNet = { GetAccountInfoByID = function(id) if id == 77 then return { battleTag = "Kardes#1234", accountName = "|Kq5|k" } end end }
hidden = chat("CHAT_MSG_BN_WHISPER", W("naber kanka", "|Kq5|k", 512, "", "", 77))
local B = win("bn:kardes#1234")
check("Battle.net: own window, BattleTag key, live name in the title", hidden and B and B:IsShown() and B.title:GetText():find("|Kq5|k", 1, true) and lastLine(B) == "naber kanka" and last(B)._bg[1] == 0.1)
B.input:SetText("iyi")
B.input._scripts.OnEnterPressed(B.input)
check("Battle.net reply goes through BNSendWhisper", sent[#sent].kind == "BN" and sent[#sent].target == 77)
B.close:Click()

-- /pm
SlashCmdList.WHISPERS("varian merhaba")
local V = win("c:varian")
check("/pm name message: sends and opens the window", sent[#sent].msg == "merhaba" and sent[#sent].target == "Varian" and V and V:IsShown())
V.close:Click()
SlashCmdList.WHISPERS("Garrosh")
local Gr = win("c:garrosh")
check("/pm name: window with the cursor in its box", Gr and Gr:IsShown() and Gr.input:HasFocus())
Gr.close:Click()
check("closing the window released the keyboard", not Gr.input:HasFocus())

-- Many tabs: a second row above
for _, n in ipairs({ "Aa", "Bb", "Cc", "Dd", "Ee", "Ff", "Gg" }) do
  SlashCmdList.WHISPERS(n)
  win("c:" .. n:lower()).mini:Click()
end
tb = tabs()
check("8 tabs: 6 in the first row, the rest above", #tb == 8 and tb[6]._point[5] == 0 and tb[7]._point[5] == 25 and tb[7]._point[4] == 0)
WhispersTab1:Hide() WhispersTab1:Show()
WhispersTab1._scripts.OnDragStop(WhispersTab1)
check("dragging a tab saves the strip's place", WhispersCharDB.stripPos and WhispersCharDB.stripPos[1] == "BOTTOMLEFT")
T:SetSize(360, 240)
T._scripts.OnDragStop(T)
check("window place and size saved", WhispersCharDB.people["c:thrall"].pos[5] == 360)

-- /reload: saved data is plain, windows and tabs come back
local bad = false
local function copy(v)
  if type(v) == "function" or type(v) == "userdata" then bad = true end
  if type(v) ~= "table" then return v end
  if getmetatable(v) or v._kind then bad = true end
  local t = {}
  for k, x in pairs(v) do t[copy(k)] = copy(x) end
  return t
end
local savedDB, savedChar = copy(WhispersDB), copy(WhispersCharDB)
check("saved data holds only plain values", not bad)
-- Tear the old UI down like a reload does: no more events, timers or tickers.
for _, f in ipairs(frames) do f._events = nil end
for k in pairs(filters) do filters[k] = nil end
for _, t in ipairs(tickers) do t.cancelled = true end
WhispersDB, WhispersCharDB = savedDB, savedChar
chunk("Whispers", ns)
dispatch("ADDON_LOADED", "Whispers")
dispatch("PLAYER_LOGIN")
runTimers()
local T2 = win("c:thrall")
check("reload: Thrall's window open again, with history", T2 and T2 ~= T and T2:IsShown() and count(T2) >= 8)
check("reload: window at its saved place and size", T2._w == 360 and T2._point[1] == "CENTER")
tb = tabs()
check("reload: 8 tabs back, Jaina still (1)", #tb == 8 and tb[1].text:GetText():find("Jaina", 1, true) and tb[1].text:GetText():find("(1)", 1, true))
check("reload: strip at its saved place", WhispersStrip._point[2] == UIParent)
check("reload: whispers still hidden from the chat", chat("CHAT_MSG_WHISPER", W("tekrar", "Thrall-Forever", 600, "Player-1-HUNTER")))

-- Settings
SlashCmdList.WHISPERS("")
local O = WhispersSettings
check("/pm alone opens the settings", O and O:IsShown() and O.title:GetText() == "Fısıltılar: ayarlar" and #O.rows == 10)
local checks = { "outgoingOpens", "hideChat", "blink", "sound", "toast", "keepHistory", "translate" }
for _, row in ipairs(O.rows) do if row.def.kind == "check" then row:Click() end end
local off = 0
for _, k in ipairs(checks) do if WhispersDB[k] == false then off = off + 1 end end
check("every check row turns its setting off", off == #checks)
check("blink off: tab blinking stopped", not activeTicker())
for _, row in ipairs(O.rows) do if row.def.kind == "check" then row:Click() end end
off = 0
for _, k in ipairs(checks) do if WhispersDB[k] ~= nil then off = off + 1 end end
check("second click turns them back on", off == 0 and activeTicker())
local inc, size, lang
for _, row in ipairs(O.rows) do
  if row.def.key == "incoming" then inc = row elseif row.def.key == "fontSize" then size = row elseif row.def.key == "lang" then lang = row end
end
check("incoming row shows the default", inc.control:GetText() == "Pencere açılsın, savaşta sekme")
inc:Click("LeftButton")
check("incoming: always open", WhispersDB.incoming == "always" and inc.control:GetText() == "Pencere hep açılsın")
inc:Click("LeftButton")
check("incoming: only a tab", WhispersDB.incoming == "tab")
advance(10)
chat("CHAT_MSG_WHISPER", W("sekme mi?", "Thrall-Forever", 601, "Player-1-HUNTER"))
check("tab-only mode: an open window still shows the line", has(T2, "sekme mi?"))
T2.close:Click()
chat("CHAT_MSG_WHISPER", W("kapalıyken", "Thrall-Forever", 602, "Player-1-HUNTER"))
check("tab-only mode: closed window comes back as a tab", not T2:IsShown() and WhispersCharDB.people["c:thrall"].state == "min")
inc:Click("RightButton")
inc:Click("LeftButton") inc:Click("LeftButton")
check("incoming cycles back to the default", WhispersDB.incoming == nil)
size:Click("LeftButton")
check("text size up", WhispersDB.fontSize == 14 and size.value:GetText() == "14")
size:Click("RightButton")
check("text size down", WhispersDB.fontSize == 13)
O.rows[4]._scripts.OnEnter(O.rows[4])
check("hover shows the row's help in Turkish", O.help:GetText():find("GM fısıltıları", 1, true))
local reset, wipeB
for _, c in ipairs(O._children) do
  if c._kind == "Button" and c._text == "Şeridi sıfırla" then reset = c end
end
reset:Click()
check("reset strip: back above the chat box", WhispersCharDB.stripPos == nil and WhispersStrip._point[2] == ChatFrame1)
O.wipe:Click()
check("delete history asks first", O.wipe:GetText():find("Emin misin", 1, true) and next(WhispersCharDB.people) ~= nil)
O.wipe:Click()
check("second click deletes everything", next(WhispersCharDB.people) == nil and #tabs() == 0)
check("language row: Otomatik (Türkçe)", lang.control:GetText() == "Otomatik (Türkçe)")
lang:Click("LeftButton")
check("language change saves and reloads", WhispersDB.lang == "tr" and reloaded)
return table.concat(out, "\n")
'''

tests_en = r'''
local TR_LETTERS = { "ç", "ğ", "ı", "ö", "ş", "ü", "Ç", "Ğ", "İ", "Ö", "Ş", "Ü" }
local function turkishLeft()
  local found = {}
  for _, f in ipairs(frames) do
    for _, t in ipairs({ f._text, unpack(f._lines or {}) }) do
      if type(t) == "string" then
        for _, c in ipairs(TR_LETTERS) do
          if t:find(c, 1, true) then found[#found + 1] = t break end
        end
      end
    end
  end
  return found
end
dispatch("ADDON_LOADED", "Whispers")
dispatch("PLAYER_LOGIN")
runTimers()
chat("CHAT_MSG_WHISPER", W("Hello hunter, group?", "Thrall-Forever", 701, "Player-1-HUNTER"))
local T = win("c:thrall")
local theirs = last(T)
check("EN: window opened, Translate next to their bubble", T and T:IsShown() and theirs.tr:IsShown() and theirs.tr.label:GetText():find("Translate", 1, true))
check("EN: day pill says Today", bubbles(T)[1].text:GetText() == "Today")
chat("CHAT_MSG_WHISPER_INFORM", W("on my way", "Thrall-Forever", 702))
check("EN: own message on the right", lastLine(T) == "on my way" and last(T).side == "right")
theirs.tr:Click()
T.mini:Click()
chat("CHAT_MSG_WHISPER", W("hurry", "Thrall-Forever", 703, "Player-1-HUNTER"))
check("EN: toast in English", WhispersToast:IsShown() and WhispersToast.text:GetText():find("Click: open, right-click: close", 1, true))
WhispersTab1._scripts.OnEnter(WhispersTab1)
check("EN: tab hint in English", WhispersHint and WhispersHint.text:GetText():find("Drag: move the strip", 1, true))
T.mini:GetScript("OnEnter")(T.mini)
chat("CHAT_MSG_SYSTEM", "No player named 'Thrall' is currently playing.")
SlashCmdList.WHISPERS("help")
SlashCmdList.WHISPERS("settings")
local O = WhispersSettings
check("EN: /pm settings opens the settings", O and O:IsShown() and O.title:GetText() == "Whispers: settings")
for _, row in ipairs(O.rows) do row._scripts.OnEnter(row) end
local lang
for _, row in ipairs(O.rows) do if row.def.key == "lang" then lang = row end end
check("EN: language row says Auto (English)", lang.control:GetText() == "Auto (English)")
local bad = turkishLeft()
check("EN: no Turkish letters on screen (" .. #bad .. ")", #bad == 0)
for i = 1, math.min(#bad, 10) do log("  Turkish left: " .. bad[i]) end
lang:Click("LeftButton")
check("EN: language switch to Turkish reloads", WhispersDB.lang == "tr" and reloaded)
return table.concat(out, "\n")
'''

lua = ctypes.CDLL(os.environ.get("LUA51_DLL", r"C:\Program Files\obs-studio\bin\64bit\lua51.dll"))
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
lua.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
lua.lua_close.argtypes = [ctypes.c_void_p]


def run(name, locale, wowtr, tests):
    head = f'LOCALE = "{locale}"\nWOWTR = {"true" if wowtr else "false"}\n'
    body = (head + prelude
            + "\n(function(...)\n" + tr_src + "\nend)(\"Whispers\", ns)\n"
            + "local chunk = function(...)\n" + src + "\nend\nchunk(\"Whispers\", ns)\n"
            + tests).encode("utf-8")
    L = lua.luaL_newstate()
    lua.luaL_openlibs(L)
    r = lua.luaL_loadbuffer(L, body, len(body), ("=" + name).encode())
    if r == 0:
        r = lua.lua_pcall(L, 0, 1, 0)
    text = (lua.lua_tolstring(L, -1, None) or b"").decode("utf-8", "replace")
    lua.lua_close(L)
    print(f"--- {name}")
    print(text if r == 0 else "FAIL  Lua error: " + text)
    return r == 0 and "FAIL  " not in text


ok_tr = run("turkish", "enUS", True, tests_tr)
ok_en = run("english", "enUS", False, tests_en)
failed = failed or not ok_tr or not ok_en
print("all passed" if not failed else "SOME CHECKS FAILED")
sys.exit(1 if failed else 0)
