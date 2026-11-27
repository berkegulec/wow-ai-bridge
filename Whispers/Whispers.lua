-- Whispers (Turkish interface: "Fısıltılar"): Knight Online style private message windows.
--
-- Every whisper, incoming or outgoing, goes to that person's small window; the input box
-- at the bottom whispers back. A minimized window becomes a tab in a strip above the chat
-- box; new messages make the tab blink and show an unread count. Battle.net whispers take
-- the same path.
--
-- Standalone: needs neither AI Chat (ClaudeChat) nor the WoW AI Bridge app. When AI Chat
-- is loaded, incoming lines get a [Translate] link that hands the line to AI Chat.
--
-- Saved data: WhispersDB (account-wide settings), WhispersCharDB (per character: people,
-- recent history, window positions, the tab strip). Lua 5.1 allows 200 locals per file and
-- 60 upvalues per function, so features live in tables: PM (people, windows), Strip (tab
-- strip), Alert (sound, toast), Chat (chat frame filter), Tr (AI Chat translation), Opt
-- (settings window), UI (look and helpers).
--
-- Interface text: the English text is the key. L"..." returns the Turkish text from
-- Locale_tr.lua when the interface is Turkish.

local ADDON_NAME, ns = ...

local HISTORY = 100 -- lines kept per person
local MAX_PEOPLE = 60 -- beyond this, the oldest closed conversations are dropped at login
local SOUND_GAP = 5 -- seconds: no repeated sound for messages in a row from one person
local TOAST_TIME = 6 -- seconds
local TR_WAIT = 120 -- seconds to wait for a translation
local WIN_W, WIN_H, MIN_W, MIN_H = 320, 260, 220, 150
local PAD_X, PAD_Y, GAP, SIDE = 8, 5, 4, 4 -- bubble padding, space between bubbles, side margin
local TAB_H, TABS_PER_ROW = 22, 6
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ACCENT = { 0.85, 0.47, 0.34 }
local LINK_COLOR = "|cff6fb6ff"
local BN_COLOR = "|cff82c5ff"
local NAME_COLOR = "|cffffb88c"

-- WhispersDB (settings), WhispersCharDB (people)
local DB, CDB
local PM = { windows = {}, live = {}, liveID = {}, count = 0, events = {} }
local UI = {}
local Font = { messages = {} }
local Strip = { tabs = {} }
local Alert = { at = {} }
local Chat = {}
local Tr = {
  wait = {},
  ids = setmetatable({}, { __mode = "k" }), -- line -> chat line ID (this session only)
  busy = setmetatable({}, { __mode = "k" }), -- line -> time the translation was asked
  done = setmetatable({}, { __mode = "k" }), -- line -> translated
}
local Opt = {}
local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded

-- Language: DB.lang nil = auto (Turkish when the client is trTR or WoWTR, the Turkish
-- patch, is loaded; English otherwise), "tr" or "en". Decided on first use, after the saved
-- variables are loaded, so L is never called at file level.
local L
do
  local TR = ns.TR or {}
  local current
  function UI.autoLang()
    if (GetLocale and GetLocale() == "trTR") or (isLoaded and isLoaded("WoWTR")) then
      return "tr"
    end
    return "en"
  end
  function UI.lang()
    if not current then
      local want = WhispersDB and WhispersDB.lang
      current = (want == "tr" or want == "en") and want or UI.autoLang()
    end
    return current
  end
  function L(text)
    if UI.lang() == "tr" then
      return TR[text] or text
    end
    return text
  end
end -- language

---------------------------------------------------------------------------
-- Look: AI Chat's flat theme (plain fill, 1 px border, orange accent)
---------------------------------------------------------------------------

Font.chat = CreateFont("WhispersFont")
Font.small = CreateFont("WhispersSmallFont")
Font.title = CreateFont("WhispersTitleFont")
Font.button = CreateFont("WhispersButtonFont")
Font.buttonHi = CreateFont("WhispersButtonFontHighlight")

-- Installed on disk (enabled or not).
function UI.installed(name)
  local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
  if not info then
    return false
  end
  local ok, found, _, _, _, reason = pcall(info, name)
  return ok and found ~= nil and reason ~= "MISSING"
end

-- WoW's default fonts lack ğ, ş and ı. Order: the Turkish font AI Chat copies at install,
-- WoWTR's own copy, the Noto Sans that ships with this addon (OFL), the game's chat font.
function UI.fontPaths()
  if not UI.paths then
    local base, _, flags = ChatFontNormal:GetFont()
    local paths = {}
    if UI.installed("ClaudeChat") then
      paths[#paths + 1] = "Interface\\AddOns\\ClaudeChat\\Fonts\\frizquadrata_tr.ttf"
    end
    if UI.installed("WoWTR") then
      paths[#paths + 1] = "Interface\\AddOns\\WoWTR\\Assets\\Fonts\\frizquadrata_tr.ttf"
    end
    paths[#paths + 1] = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Fonts\\NotoSans-Regular.ttf"
    paths[#paths + 1] = base
    UI.paths, UI.flags = paths, flags or ""
  end
  return UI.paths
end

function UI.applyFont(object, size)
  for _, path in ipairs(UI.fontPaths()) do
    if object:SetFont(path, size, UI.flags) ~= false and object:GetFont() then
      return
    end
  end
end

function UI.setupFonts()
  UI.applyFont(Font.chat, DB.fontSize)
  UI.applyFont(Font.small, math.max(9, DB.fontSize - 2))
  Font.small:SetTextColor(0.6, 0.6, 0.6)
  UI.applyFont(Font.title, 13)
  Font.title:SetTextColor(1, 1, 1)
  UI.applyFont(Font.button, 12)
  Font.button:SetTextColor(1, 0.82, 0)
  UI.applyFont(Font.buttonHi, 12)
  Font.buttonHi:SetTextColor(1, 1, 1)
end

-- A message frame does not redraw its lines when its font object changes: one font object
-- per size, and the window is redrawn when the size changes.
function UI.messageFont()
  local size = DB.fontSize
  local f = Font.messages[size]
  if not f then
    f = CreateFont("WhispersMessageFont" .. size)
    Font.messages[size] = f
  end
  UI.applyFont(f, size)
  return f
end

function UI.backdrop(f, alpha)
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(0.06, 0.06, 0.07, alpha)
    f:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.7)
  end
end

-- Dark box with a grey border (input fields, check boxes).
function UI.box(parent, w, h)
  local box = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  box:SetSize(w, h)
  if box.SetBackdrop then
    box:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    box:SetBackdropColor(0.03, 0.03, 0.04, 0.9)
    box:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  else
    box.SetBackdropBorderColor = function() end
  end
  return box
end

-- Flat button that turns orange on hover, like AI Chat's.
function UI.button(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  b:SetSize(width, 20)
  if b.SetBackdrop then
    b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    b:SetBackdropColor(0.14, 0.14, 0.16, 0.95)
    b:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  end
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetPoint("TOPLEFT", 1, -1)
  hl:SetPoint("BOTTOMRIGHT", -1, 1)
  hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.25)
  local pushed = b:CreateTexture(nil, "ARTWORK")
  pushed:SetPoint("TOPLEFT", 1, -1)
  pushed:SetPoint("BOTTOMRIGHT", -1, 1)
  pushed:SetColorTexture(0, 0, 0, 0.35)
  b:SetPushedTexture(pushed)
  local label = b:CreateFontString(nil, "OVERLAY")
  label:SetPoint("CENTER")
  b:SetFontString(label)
  b:SetNormalFontObject(Font.button)
  b:SetHighlightFontObject(Font.buttonHi)
  b:SetPushedTextOffset(0, -1)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

-- Single-line input on a flat box; the border turns orange while it has focus.
function UI.input(parent)
  local bg = UI.box(parent, 10, 22)
  bg:EnableMouse(true)
  local edit = CreateFrame("EditBox", nil, bg)
  edit:SetPoint("TOPLEFT", 6, -2)
  edit:SetPoint("BOTTOMRIGHT", -4, 2)
  edit:SetFontObject(Font.chat)
  edit:SetAutoFocus(false)
  edit:EnableMouse(true)
  edit:SetMaxLetters(255)
  bg:SetScript("OnMouseDown", function()
    edit:SetFocus()
  end)
  edit:HookScript("OnEditFocusGained", function()
    bg:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.9)
  end)
  edit:HookScript("OnEditFocusLost", function()
    bg:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  end)
  edit.bg = bg
  return edit
end

-- Small draggable panel; its position is kept in DB[posKey]. Escape closes it.
function UI.panel(name, w, h, posKey, point)
  local f = CreateFrame("Frame", name, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(w, h)
  local pos = DB[posKey]
  if type(pos) == "table" and pos[1] then
    f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else
    f:SetPoint(point[1], UIParent, point[2], point[3], point[4])
  end
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false)
    local p, _, rel, x, y = self:GetPoint(1)
    DB[posKey] = { p, rel, x, y }
  end)
  UI.backdrop(f, 0.92)
  f.title = f:CreateFontString(nil, "OVERLAY")
  f.title:SetFontObject(Font.buttonHi)
  f.title:SetPoint("TOPLEFT", 12, -11)
  f.title:SetJustifyH("LEFT")
  f.close = UI.button(f, "x", 22, function()
    f:Hide()
  end)
  f.close:SetPoint("TOPRIGHT", -6, -6)
  tinsert(UISpecialFrames, name)
  return f
end

-- Hover help in our own frame: GameTooltip's font has no Turkish letters without WoWTR.
function UI.hint(owner, text)
  local h = UI.hintFrame
  if not h then
    h = CreateFrame("Frame", "WhispersHint", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    h:SetFrameStrata("TOOLTIP")
    UI.backdrop(h, 0.95)
    h.text = h:CreateFontString(nil, "OVERLAY")
    h.text:SetFontObject(Font.chat)
    h.text:SetPoint("TOPLEFT", 8, -8)
    h.text:SetWidth(234)
    h.text:SetJustifyH("LEFT")
    UI.hintFrame = h
  end
  h.text:SetText(text)
  h:SetSize(250, h.text:GetStringHeight() + 16)
  h:ClearAllPoints()
  h:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 4)
  h:Show()
end

function UI.unhint()
  if UI.hintFrame then
    UI.hintFrame:Hide()
  end
end

function UI.hover(widget, text)
  widget:HookScript("OnEnter", function(self)
    UI.hint(self, text)
  end)
  widget:HookScript("OnLeave", UI.unhint)
end

-- Plain text (no color codes, links or textures) cut to n characters, UTF-8 safe.
function UI.preview(text, n)
  text = tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1")
  text = text:gsub("|T.-|t", ""):gsub("||", "|")
  local count, i, len = 0, 1, #text
  while i <= len do
    count = count + 1
    if count > n then
      return text:sub(1, i - 1) .. "..."
    end
    local c = text:byte(i)
    i = i + ((c >= 240 and 4) or (c >= 224 and 3) or (c >= 192 and 2) or 1)
  end
  return text
end

-- In newer clients some chat values are "secret" during combat: they cannot be compared
-- or read by addons. Such messages are left to the normal chat.
function UI.secret(...)
  if not issecretvalue then
    return false
  end
  for i = 1, select("#", ...) do
    if issecretvalue((select(i, ...))) then
      return true
    end
  end
  return false
end

function UI.say(text)
  local f = DEFAULT_CHAT_FRAME or ChatFrame1
  if f then
    f:AddMessage("|cffd97757" .. L"Whispers" .. ":|r " .. text)
  end
end

---------------------------------------------------------------------------
-- People and conversations
--
-- WhispersCharDB.people[key] = { key, name (to whisper), display, class, bn, tag,
--   lines = { { t = time, d = kind, m = text } }, state = "open" | "min" | nil, unread,
--   last, pos = { point, relPoint, x, y, w, h } }
-- Line kinds: i incoming, o outgoing, s notice (AFK, offline), t translation.
-- Battle.net names (|K...|k) and IDs change between sessions: the saved key is the
-- BattleTag; the live name and ID are kept only in PM.live and PM.liveID.
---------------------------------------------------------------------------

function PM.get(key)
  return key and CDB.people[key]
end

-- Name without our own realm (cross-realm names keep theirs).
function PM.short(name)
  local ok, short = pcall(Ambiguate or tostring, name, "none")
  if ok and type(short) == "string" and short ~= "" then
    return short
  end
  return name
end

function PM.charKey(name)
  return "c:" .. PM.short(name):lower()
end

-- canonical: the name comes from the server (an event), so its spelling wins over a name
-- typed by the player (/pm thrall).
function PM.person(name, guid, canonical)
  if type(name) ~= "string" then
    return
  end
  name = strtrim(name)
  if name == "" then
    return
  end
  local short = PM.short(name)
  local key = "c:" .. short:lower()
  local p = CDB.people[key]
  if not p then
    p = { key = key, lines = {}, name = name, display = short }
    CDB.people[key] = p
  elseif canonical then
    p.name, p.display = name, short
  end
  if guid and GetPlayerInfoByGUID then
    local ok, _, class = pcall(GetPlayerInfoByGUID, guid)
    if ok and type(class) == "string" then
      p.class = class
    end
  end
  return p
end

function PM.bnInfo(id)
  if C_BattleNet and C_BattleNet.GetAccountInfoByID then
    local ok, info = pcall(C_BattleNet.GetAccountInfoByID, id)
    if ok and type(info) == "table" then
      return info.battleTag, info.accountName
    end
  end
  if BNGetFriendInfoByID then
    local ok, _, account, tag = pcall(BNGetFriendInfoByID, id)
    if ok and type(tag) == "string" then
      return tag, account
    end
  end
end

function PM.bnKey(id)
  local tag = PM.bnInfo(id)
  return "bn:" .. (tag and tag:lower() or tostring(id))
end

function PM.bnPerson(id, liveName)
  id = tonumber(id)
  if not id then
    return
  end
  local tag, account = PM.bnInfo(id)
  local key = "bn:" .. (tag and tag:lower() or tostring(id))
  local p = CDB.people[key]
  if not p then
    p = { key = key, lines = {} }
    CDB.people[key] = p
  end
  p.bn, p.tag = true, tag or p.tag
  p.display = (tag and tag:match("^[^#]+")) or p.display or "Battle.net"
  PM.live[key] = account or liveName
  PM.liveID[key] = id
  return p
end

-- Battle.net ID for sending: this session's, or found by BattleTag in the friend list.
function PM.bnSendID(p)
  local id = PM.liveID[p.key]
  if id or not p.tag then
    return id
  end
  local count = (BNGetNumFriends and BNGetNumFriends()) or 0
  for i = 1, count do
    local info = C_BattleNet and C_BattleNet.GetFriendAccountInfo and C_BattleNet.GetFriendAccountInfo(i)
    if type(info) == "table" and info.battleTag == p.tag then
      PM.liveID[p.key] = info.bnetAccountID
      return info.bnetAccountID
    end
  end
end

-- Existing person for a chat event, without creating one.
function PM.lookup(event, author, bnID)
  if event:find("BN_", 1, true) then
    return bnID and CDB.people[PM.bnKey(bnID)]
  end
  return type(author) == "string" and CDB.people[PM.charKey(author)]
end

function PM.shortName(p)
  return p.display or p.name or "?"
end

function PM.combat()
  return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player")) or false
end

function PM.nameColor(p)
  if p.bn then
    return BN_COLOR
  end
  local c = p.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[p.class]
  if type(c) == "table" and type(c.r) == "number" then
    return string.format("|cff%02x%02x%02x", math.floor(c.r * 255), math.floor(c.g * 255), math.floor(c.b * 255))
  end
  return NAME_COLOR
end

-- Bubbles like a phone chat: theirs on the left, yours on the right in another color,
-- notices and day changes in the middle.
PM.STYLE = {
  i = { side = "left", bg = { 0.15, 0.16, 0.19, 0.96 }, edge = { 0.3, 0.32, 0.37, 1 }, color = { 0.95, 0.95, 0.95 } },
  bn = { side = "left", bg = { 0.1, 0.17, 0.24, 0.96 }, edge = { 0.2, 0.36, 0.5, 1 }, color = { 0.95, 0.95, 0.95 } },
  o = { side = "right", bg = { 0.4, 0.22, 0.14, 0.96 }, edge = { ACCENT[1], ACCENT[2], ACCENT[3], 0.9 }, color = { 1, 1, 1 } },
  t = { side = "left", bg = { 0.1, 0.11, 0.13, 0.92 }, edge = { 0.24, 0.25, 0.28, 1 }, color = { 0.78, 0.8, 0.84 } },
  s = { side = "center", bg = { 0.1, 0.1, 0.11, 0.85 }, edge = { 0.1, 0.1, 0.11, 0 }, color = { 1, 0.82, 0 }, small = true },
  day = { side = "center", bg = { 0.12, 0.12, 0.14, 0.85 }, edge = { 0.12, 0.12, 0.14, 0 }, color = { 0.65, 0.65, 0.68 }, small = true },
}

function PM.clock(t)
  return date("%H:%M", t)
end

function PM.dayLabel(t)
  local day = date("%Y%m%d", t)
  if day == date("%Y%m%d", time()) then
    return L"Today"
  end
  if day == date("%Y%m%d", time() - 86400) then
    return L"Yesterday"
  end
  return date("%d.%m.%Y", t)
end

-- after: put the new line right after this one (a translation under its original).
-- lineID: the chat line ID of an incoming whisper (for AI Chat's translation; this
-- session only, so it is not saved).
function PM.add(p, d, m, lineID, after)
  local l = { t = time(), d = d, m = tostring(m or "") }
  local lines = p.lines
  local at = #lines + 1
  if after then
    for i = #lines, 1, -1 do
      if lines[i] == after then
        at = i + 1
        break
      end
    end
  end
  table.insert(lines, at, l)
  while #lines > HISTORY do
    table.remove(lines, 1)
  end
  p.last = l.t
  if lineID and d == "i" and l.m:find("%a%a") then
    Tr.ids[l] = lineID
  end
  PM.refresh(p.key, d == "o")
  return l
end

---------------------------------------------------------------------------
-- Windows: one per person, created on first use and reused after that
---------------------------------------------------------------------------

function PM.place(f, p)
  f:ClearAllPoints()
  local pos = p.pos
  if type(pos) == "table" and pos[1] then
    f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    f:SetSize(pos[5] or WIN_W, pos[6] or WIN_H)
    return
  end
  -- First time: a little cascade so new windows do not cover each other exactly.
  local n = 0
  for _, w in pairs(PM.windows) do
    if w:IsShown() then
      n = n + 1
    end
  end
  n = n % 6
  f:SetPoint("CENTER", UIParent, "CENTER", -260 + n * 26, 140 - n * 26)
  f:SetSize(WIN_W, WIN_H)
end

function PM.dropped(f)
  f:StopMovingOrSizing()
  f:SetUserPlaced(false)
  local p = PM.get(f.key)
  if not p then
    return
  end
  local point, _, rel, x, y = f:GetPoint(1)
  p.pos = {
    point, rel, math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5),
    math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5),
  }
end

function PM.wheel(scroll, delta)
  local range = scroll:GetVerticalScrollRange() or 0
  local value = (scroll:GetVerticalScroll() or 0) - delta * 40
  scroll:SetVerticalScroll(math.max(0, math.min(range, value)))
end

PM.TOOLTIP_LINKS = { item = true, spell = true, enchant = true, quest = true, achievement = true, talent = true }

function PM.onLink(_, link, text, button)
  if SetItemRef then
    pcall(SetItemRef, link, text, button, DEFAULT_CHAT_FRAME)
  end
end

function PM.onLinkEnter(self, link)
  local kind = tostring(link or ""):match("^(%a+):")
  if kind and PM.TOOLTIP_LINKS[kind] and GameTooltip then
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    if pcall(GameTooltip.SetHyperlink, GameTooltip, link) then
      GameTooltip:Show()
    else
      GameTooltip:Hide()
    end
  end
end

function PM.onLinkLeave()
  if GameTooltip then
    GameTooltip:Hide()
  end
end

function PM.enter(input)
  local text = strtrim(input:GetText() or "")
  if text == "" then
    input:ClearFocus()
    return
  end
  local p = PM.get(input.win.key)
  if p and PM.send(p, text) then
    input:SetText("") -- the line itself is written when the server confirms it (INFORM)
  end
end

function PM.window(p)
  local f = PM.windows[p.key]
  if f then
    return f
  end
  PM.count = PM.count + 1
  f = CreateFrame("Frame", "WhispersWindow" .. PM.count, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f.key = p.key
  PM.windows[p.key] = f
  f:SetFrameStrata("MEDIUM")
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(MIN_W, MIN_H, 800, 700)
  elseif f.SetMinResize then
    f:SetMinResize(MIN_W, MIN_H)
  end
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", PM.dropped)
  UI.backdrop(f, 0.9)
  PM.place(f, p)

  f.title = f:CreateFontString(nil, "OVERLAY")
  f.title:SetFontObject(Font.title)
  f.title:SetPoint("TOPLEFT", 10, -9)
  f.title:SetPoint("RIGHT", f, "RIGHT", -58, 0)
  f.title:SetJustifyH("LEFT")
  f.title:SetWordWrap(false)
  f.close = UI.button(f, "x", 22, function()
    PM.close(f.key)
  end)
  f.close:SetPoint("TOPRIGHT", -5, -5)
  UI.hover(f.close, L"Close")
  f.mini = UI.button(f, "", 22, function()
    PM.minimize(f.key)
  end)
  f.mini:SetPoint("RIGHT", f.close, "LEFT", -3, 0)
  local bar = f.mini:CreateTexture(nil, "OVERLAY")
  bar:SetSize(9, 2)
  bar:SetPoint("CENTER", 0, -3)
  bar:SetColorTexture(1, 0.82, 0, 1)
  UI.hover(f.mini, L"Minimize to a tab")
  local line = f:CreateTexture(nil, "ARTWORK")
  line:SetHeight(1)
  line:SetPoint("TOPLEFT", 6, -30)
  line:SetPoint("TOPRIGHT", -6, -30)
  line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.45)

  local input = UI.input(f)
  input.bg:SetPoint("BOTTOMLEFT", 8, 8)
  input.bg:SetPoint("BOTTOMRIGHT", -24, 8)
  input:SetScript("OnEnterPressed", PM.enter)
  input:SetScript("OnEscapePressed", input.ClearFocus)
  input.win = f
  f.input = input

  -- Message area: a scrolling list of bubbles (a message frame cannot align lines
  -- left and right).
  local scroll = CreateFrame("ScrollFrame", nil, f)
  scroll:SetPoint("TOPLEFT", 6, -34)
  scroll:SetPoint("BOTTOMRIGHT", input.bg, "TOPRIGHT", 18, 4)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(10, 10)
  scroll:SetScrollChild(content)
  scroll:EnableMouse(true)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", PM.wheel)
  scroll:RegisterForDrag("LeftButton") -- dragging the text moves the window
  scroll:SetScript("OnDragStart", function()
    f:StartMoving()
  end)
  scroll:SetScript("OnDragStop", function()
    PM.dropped(f)
  end)
  scroll:SetScript("OnSizeChanged", function()
    PM.resized(f)
  end)
  f.scroll, f.content, f.bubbles = scroll, content, {}

  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(14, 14)
  grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    f:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    PM.dropped(f)
  end)
  f:Hide()
  return f
end

function PM.title(f, p)
  local name = PM.live[p.key] or PM.shortName(p)
  local extra = p.bn and "  |cff8a8a8aBattle.net|r" or ""
  f.title:SetText(PM.nameColor(p) .. name .. "|r" .. extra)
end

function PM.bubble(f, i)
  local b = f.bubbles[i]
  if b then
    return b
  end
  b = CreateFrame("Frame", nil, f.content, BackdropTemplateMixin and "BackdropTemplate" or nil)
  b.win = f
  if b.SetBackdrop then
    b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
  end
  b.text = b:CreateFontString(nil, "OVERLAY")
  b.text:SetPoint("TOPLEFT", PAD_X, -PAD_Y)
  b.text:SetJustifyV("TOP")
  b.text:SetWordWrap(true)
  if b.text.SetNonSpaceWrap then
    b.text:SetNonSpaceWrap(true)
  end
  b.time = b:CreateFontString(nil, "OVERLAY")
  b.time:SetFontObject(Font.small)
  b.time:SetPoint("BOTTOMRIGHT", -PAD_X + 2, 3)
  -- Item links in the text: tooltip on hover, click like in the chat.
  b:EnableMouse(true)
  if b.SetHyperlinksEnabled then
    b:SetHyperlinksEnabled(true)
  end
  b:SetScript("OnHyperlinkClick", PM.onLink)
  b:SetScript("OnHyperlinkEnter", PM.onLinkEnter)
  b:SetScript("OnHyperlinkLeave", PM.onLinkLeave)
  b:SetScript("OnMouseWheel", function(_, delta)
    PM.wheel(f.scroll, delta)
  end)
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", function()
    f:StartMoving()
  end)
  b:SetScript("OnDragStop", function()
    PM.dropped(f)
  end)
  -- [Translate] next to their bubble (AI Chat).
  b.tr = CreateFrame("Button", nil, b)
  b.tr:SetHeight(14)
  b.tr:SetPoint("BOTTOMLEFT", b, "BOTTOMRIGHT", 4, 1)
  b.tr.label = b.tr:CreateFontString(nil, "OVERLAY")
  b.tr.label:SetFontObject(Font.small)
  b.tr.label:SetPoint("LEFT")
  b.tr:SetScript("OnClick", function(self)
    Tr.request(f.key, self:GetParent().line)
  end)
  b.tr:Hide()
  f.bubbles[i] = b
  return b
end

-- Colors, text and size of one bubble; stamp is the small text at its bottom right.
function PM.fill(b, kind, text, stamp, maxText, font)
  local st = PM.STYLE[kind]
  b.side = st.side
  if b.SetBackdropColor then
    b:SetBackdropColor(st.bg[1], st.bg[2], st.bg[3], st.bg[4])
    b:SetBackdropBorderColor(st.edge[1], st.edge[2], st.edge[3], st.edge[4])
  end
  local fs = b.text
  fs:SetFontObject(st.small and Font.small or font)
  fs:SetTextColor(st.color[1], st.color[2], st.color[3])
  fs:SetJustifyH(st.side == "center" and "CENTER" or "LEFT")
  fs:SetWidth(0) -- natural width first, then wrap at maxText
  fs:SetText(text)
  local natural = (fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()) or fs:GetStringWidth() or 0
  local w = math.min(math.ceil(natural) + 2, maxText)
  fs:SetWidth(w)
  local h = fs:GetStringHeight() or 14
  b.time:SetText(stamp or "")
  b.time:SetShown(stamp ~= nil)
  local stampW = stamp and (b.time:GetStringWidth() or 0) or 0
  local pad = st.small and 6 or PAD_X
  b:SetSize(math.floor(math.max(w, stampW) + pad * 2 + 0.5),
    math.floor(h + (st.small and 6 or PAD_Y * 2) + (stamp and 11 or 0) + 0.5))
  b:Show()
end

function PM.trButton(b, l)
  local tr = b.tr
  if l.d == "i" and Tr.ids[l] and not Tr.done[l] and Tr.on() then
    local busy = Tr.busy[l] and GetTime() - Tr.busy[l] < TR_WAIT
    tr.label:SetText(LINK_COLOR .. (busy and L"Translating..." or L"Translate") .. "|r")
    tr:SetWidth((tr.label:GetStringWidth() or 40) + 2)
    tr:Show()
  else
    tr:Hide()
  end
end

-- All bubbles from the saved lines, a day pill where the day changes.
function PM.layout(f, p)
  local scroll, content = f.scroll, f.content
  local width = scroll:GetWidth() or 0
  if width < 50 then
    width = f:GetWidth() - 18
  end
  content:SetWidth(width)
  local maxText = math.floor(width * 0.75) - PAD_X * 2
  local font = UI.messageFont()
  local n, total, prevDay = 0, GAP, nil
  for _, l in ipairs(p.lines) do
    local t = tonumber(l.t) or time()
    local day = date("%Y%m%d", t)
    if day ~= prevDay then
      prevDay = day
      n = n + 1
      local pill = PM.bubble(f, n)
      pill.line = nil
      PM.fill(pill, "day", PM.dayLabel(t), nil, maxText, font)
      pill.tr:Hide()
      total = total + pill:GetHeight() + GAP
    end
    n = n + 1
    local b = PM.bubble(f, n)
    b.line = l
    local kind = (l.d == "i" and p.bn) and "bn" or l.d
    local stamp = nil
    if l.d == "t" then
      stamp = L"Translation" .. "  " .. PM.clock(t)
    elseif l.d ~= "s" then
      stamp = PM.clock(t)
    end
    PM.fill(b, PM.STYLE[kind] and kind or "s", l.m, stamp, maxText, font)
    PM.trButton(b, l)
    total = total + b:GetHeight() + GAP
  end
  for i = n + 1, #f.bubbles do
    f.bubbles[i]:Hide()
  end
  -- Few messages sit at the bottom, like a phone chat.
  local y = math.max(0, (scroll:GetHeight() or 0) - total) + GAP
  for i = 1, n do
    local b = f.bubbles[i]
    b:ClearAllPoints()
    if b.side == "right" then
      b:SetPoint("TOPRIGHT", content, "TOPRIGHT", -SIDE, -y)
    elseif b.side == "left" then
      b:SetPoint("TOPLEFT", content, "TOPLEFT", SIDE, -y)
    else
      b:SetPoint("TOP", content, "TOP", 0, -y)
    end
    y = y + b:GetHeight() + GAP
  end
  content:SetHeight(math.max(1, y))
end

function PM.atBottom(f)
  local scroll = f.scroll
  return (scroll:GetVerticalScrollRange() or 0) - (scroll:GetVerticalScroll() or 0) < 6
end

function PM.toBottom(f)
  local scroll = f.scroll
  if scroll.UpdateScrollChildRect then
    scroll:UpdateScrollChildRect()
  end
  scroll:SetVerticalScroll(scroll:GetVerticalScrollRange() or 0)
  -- The scroll range can update one frame later.
  C_Timer.After(0, function()
    if f:IsShown() then
      scroll:SetVerticalScroll(scroll:GetVerticalScrollRange() or 0)
    end
  end)
end

-- Redraw an open window; it stays where the player scrolled unless it was at the
-- bottom (or stick: our own message).
function PM.refresh(key, stick)
  local f = PM.windows[key]
  local p = PM.get(key)
  if not (f and p and f:IsShown()) then
    return
  end
  stick = stick or PM.atBottom(f)
  PM.layout(f, p)
  if stick then
    PM.toBottom(f)
  end
end

function PM.resized(f)
  if f.layoutQueued then
    return
  end
  f.layoutQueued = true
  C_Timer.After(0, function()
    f.layoutQueued = nil
    PM.refresh(f.key)
  end)
end

function PM.redraw(f, p)
  f.input:SetFontObject(Font.chat)
  f.input.bg:SetHeight(math.max(22, DB.fontSize + 9))
  PM.title(f, p)
  PM.layout(f, p)
  PM.toBottom(f)
end

function PM.redrawAll()
  for key, f in pairs(PM.windows) do
    local p = PM.get(key)
    if p and f:IsShown() then
      PM.redraw(f, p)
    end
  end
end

-- focus: put the cursor in the input box (only when the player asked for the window;
-- a window that opens by itself must not take the keyboard while they are moving).
function PM.open(p, focus)
  local f = PM.window(p)
  p.state, p.unread = "open", 0
  Strip.remove(p.key)
  Alert.dismiss(p.key)
  f:Show()
  PM.redraw(f, p)
  f:Raise()
  if focus then
    f.input:SetFocus()
  end
end

function PM.toTab(p)
  p.state = "min"
  local f = PM.windows[p.key]
  if f and f:IsShown() then
    f.input:ClearFocus()
    f:Hide()
  end
  Strip.add(p.key)
end

function PM.minimize(key)
  local p = PM.get(key)
  if p then
    PM.toTab(p)
  end
end

function PM.close(key)
  local f = PM.windows[key]
  if f then
    f.input:ClearFocus()
    f:Hide()
  end
  local p = PM.get(key)
  if not p then
    return
  end
  p.state, p.unread = nil, 0
  Alert.dismiss(key)
  if DB.keepHistory == false then
    wipe(p.lines)
  end
  Strip.remove(key)
end

---------------------------------------------------------------------------
-- Sending and receiving
---------------------------------------------------------------------------

function PM.send(p, text)
  local ok, err
  if p.bn then
    local id = PM.bnSendID(p)
    if not id or not BNSendWhisper then
      PM.add(p, "s", L"This Battle.net friend is not online right now.")
      return false
    end
    ok, err = pcall(BNSendWhisper, id, text)
  else
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    ok, err = pcall(send, text, "WHISPER", nil, p.name)
  end
  if not ok then
    PM.add(p, "s", L"Couldn't send:" .. " " .. tostring(err))
  end
  return ok
end

-- Incoming mode: nil = open the window unless in combat (then only the tab), "always",
-- "tab" (never open by itself).
function PM.autoOpen()
  local mode = DB.incoming
  if mode == "tab" then
    return false
  end
  return mode == "always" or not PM.combat()
end

function PM.incoming(p, l)
  local f = PM.windows[p.key]
  if f and f:IsShown() then
    p.unread = 0
  elseif p.state ~= "min" and PM.autoOpen() then
    PM.open(p)
  else
    p.unread = (p.unread or 0) + 1
    PM.toTab(p)
    Alert.toast(p, l)
  end
  Alert.sound(p)
  Alert.flash()
end

function PM.outgoing(p)
  local f = PM.windows[p.key]
  if (f and f:IsShown()) or p.state == "min" or DB.outgoingOpens == false then
    return
  end
  if DB.incoming ~= "always" and PM.combat() then
    PM.toTab(p)
  else
    PM.open(p)
  end
end

-- With whispers hidden from the chat frame, the game no longer sets the reply target
-- for the R key (it does that while showing the line): set it here.
function PM.replyTarget(author, chatType)
  if DB.hideChat == false then
    return
  end
  local set = ChatEdit_SetLastTellTarget or (ChatFrameUtil and ChatFrameUtil.SetLastTellTarget)
  if set then
    pcall(set, author, chatType)
  end
end

-- Chat event arguments after msg and author: ... = arg3..; arg6 flags = select(4),
-- arg11 lineID = select(9), arg12 guid = select(10), arg13 bnSenderID = select(11).
function PM.onWhisper(event, msg, author, ...)
  if type(msg) ~= "string" or type(author) ~= "string" or UI.secret(msg, author) then
    return
  end
  local lineID, guid, bnID = select(9, ...), select(10, ...), select(11, ...)
  if UI.secret(lineID, guid, bnID) then
    lineID, guid, bnID = nil, nil, nil
  end
  local bn = event == "CHAT_MSG_BN_WHISPER" or event == "CHAT_MSG_BN_WHISPER_INFORM"
  local p
  if bn then
    p = PM.bnPerson(bnID, author)
  else
    p = PM.person(author, guid, true)
  end
  if not p then
    return
  end
  local out = event == "CHAT_MSG_WHISPER_INFORM" or event == "CHAT_MSG_BN_WHISPER_INFORM"
  local l = PM.add(p, out and "o" or "i", msg, tonumber(lineID))
  if out then
    PM.outgoing(p)
    return
  end
  PM.replyTarget(author, bn and "BN_WHISPER" or "WHISPER")
  PM.incoming(p, l)
end

for _, event in ipairs({ "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_BN_WHISPER", "CHAT_MSG_BN_WHISPER_INFORM" }) do
  PM.events[event] = PM.onWhisper
end

-- Automatic replies (AFK, busy) to a whisper we sent: a notice in that person's window.
function PM.notice(event, author, label, msg)
  if UI.secret(msg, author) then
    return
  end
  local p = PM.lookup(event, author)
  if p and p.state then
    PM.add(p, "s", label .. ": " .. tostring(msg or ""))
  end
end

function PM.events.CHAT_MSG_AFK(event, msg, author)
  PM.notice(event, author, L"AFK", msg)
end

function PM.events.CHAT_MSG_DND(event, msg, author)
  PM.notice(event, author, L"Do not disturb", msg)
end

function PM.events.CHAT_MSG_SYSTEM(_, msg)
  local name = Chat.notFound(msg)
  local p = name and CDB.people[PM.charKey(name)]
  if p and p.state then
    PM.add(p, "s", L"Not online, or nobody has this name.")
  end
end

-- Shift-click on an item while our input box has focus puts the link there. Newer
-- clients moved the function to ChatFrameUtil; both hooks may fire for one click.
function PM.insertLink(text)
  if type(text) ~= "string" then
    return
  end
  for _, f in pairs(PM.windows) do
    if f:IsShown() and f.input:HasFocus() then
      local now = GetTime()
      if PM.lastInsert == text and PM.lastInsertAt == now then
        return
      end
      PM.lastInsert, PM.lastInsertAt = text, now
      f.input:Insert(text)
      return
    end
  end
end

function PM.hookLinks()
  if ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", PM.insertLink)
  end
  if ChatFrameUtil and ChatFrameUtil.InsertLink then
    hooksecurefunc(ChatFrameUtil, "InsertLink", PM.insertLink)
  end
end

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------

function PM.loadDB()
  if type(WhispersDB) ~= "table" then
    WhispersDB = {}
  end
  if type(WhispersCharDB) ~= "table" then
    WhispersCharDB = {}
  end
  DB, CDB = WhispersDB, WhispersCharDB
  DB.fontSize = math.max(10, math.min(18, tonumber(DB.fontSize) or 13))
  if type(CDB.people) ~= "table" then
    CDB.people = {}
  end
  if type(CDB.tabs) ~= "table" then
    CDB.tabs = {}
  end
  for key, p in pairs(CDB.people) do
    if type(p) ~= "table" or type(p.lines) ~= "table" then
      CDB.people[key] = nil
    else
      p.key = key
    end
  end
end

-- Empty closed conversations go; above MAX_PEOPLE the oldest closed ones go too.
function PM.prune()
  local closed, total = {}, 0
  for key, p in pairs(CDB.people) do
    if #p.lines == 0 and not p.state then
      CDB.people[key] = nil
    else
      total = total + 1
      if not p.state then
        closed[#closed + 1] = p
      end
    end
  end
  table.sort(closed, function(a, b)
    return (a.last or 0) < (b.last or 0)
  end)
  for i = 1, total - MAX_PEOPLE do
    local p = closed[i]
    if not p then
      break
    end
    CDB.people[p.key] = nil
  end
end

-- After a login or /reload: open windows come back open, minimized ones as tabs.
function PM.restore()
  for _, p in pairs(CDB.people) do
    if p.state == "open" then
      PM.open(p)
    elseif p.state == "min" then
      Strip.add(p.key)
    end
  end
  Strip.refresh()
end

---------------------------------------------------------------------------
-- Tab strip: one tab per minimized window, above the chat box unless the player moved it
---------------------------------------------------------------------------

function Strip.create()
  local s = CreateFrame("Frame", "WhispersStrip", UIParent)
  s:SetSize(10, TAB_H)
  s:SetFrameStrata("MEDIUM")
  s:SetClampedToScreen(true)
  s:SetMovable(true)
  Strip.frame = s
  Strip.place()
  return s
end

function Strip.place()
  local s = Strip.frame
  if not s then
    return
  end
  s:ClearAllPoints()
  local pos = CDB.stripPos
  if type(pos) == "table" and pos[1] then
    s:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  elseif ChatFrame1 then
    s:SetPoint("BOTTOMLEFT", ChatFrame1, "TOPLEFT", -2, 30) -- above the chat tabs
  else
    s:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 20, 260)
  end
end

-- lit: the bright half of a blink. Unread tabs keep an orange border.
function Strip.paint(b, lit)
  if not b.SetBackdropColor then
    return
  end
  if lit then
    b:SetBackdropColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.85)
  else
    b:SetBackdropColor(0.1, 0.1, 0.12, 0.95)
  end
  if b.unread then
    b:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 1)
  else
    b:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  end
end

function Strip.hint(b)
  local p = PM.get(b.key)
  if not p then
    return
  end
  local last = p.lines[#p.lines]
  local text = PM.nameColor(p) .. (PM.live[p.key] or PM.shortName(p)) .. "|r"
  if last then
    text = text .. "\n" .. UI.preview(last.m, 70)
  end
  UI.hint(b, text .. "\n|cff8a8a8a" .. L"Click: open\nRight-click: close\nDrag: move the strip" .. "|r")
end

function Strip.dragStop()
  local s = Strip.frame
  s:StopMovingOrSizing()
  s:SetUserPlaced(false)
  local p, _, rel, x, y = s:GetPoint(1)
  CDB.stripPos = { p, rel, x, y }
end

function Strip.tab(i)
  local b = Strip.tabs[i]
  if b then
    return b
  end
  b = CreateFrame("Button", "WhispersTab" .. i, Strip.frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
  b:SetHeight(TAB_H)
  if b.SetBackdrop then
    b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
  end
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetPoint("TOPLEFT", 1, -1)
  hl:SetPoint("BOTTOMRIGHT", -1, 1)
  hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.22)
  b.text = b:CreateFontString(nil, "OVERLAY")
  b.text:SetFontObject(Font.buttonHi)
  b.text:SetPoint("CENTER")
  b.text:SetWordWrap(false)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnClick", function(self, mouse)
    UI.unhint()
    if mouse == "RightButton" then
      PM.close(self.key)
    else
      local p = PM.get(self.key)
      if p then
        PM.open(p, true)
      end
    end
  end)
  b:SetScript("OnDragStart", function()
    UI.unhint()
    Strip.frame:StartMoving()
  end)
  b:SetScript("OnDragStop", Strip.dragStop)
  b:SetScript("OnEnter", Strip.hint)
  b:SetScript("OnLeave", UI.unhint)
  Strip.tabs[i] = b
  return b
end

function Strip.add(key)
  for _, k in ipairs(CDB.tabs) do
    if k == key then
      Strip.refresh()
      return
    end
  end
  CDB.tabs[#CDB.tabs + 1] = key
  Strip.refresh()
end

function Strip.remove(key)
  local keys = CDB.tabs
  for i = #keys, 1, -1 do
    if keys[i] == key then
      table.remove(keys, i)
    end
  end
  Strip.refresh()
end

-- Tabs left to right, a new row above after TABS_PER_ROW.
function Strip.refresh()
  local keys = CDB.tabs
  for i = #keys, 1, -1 do
    local p = CDB.people[keys[i]]
    if not p or p.state ~= "min" then
      table.remove(keys, i)
    end
  end
  if #keys == 0 and not Strip.frame then
    return
  end
  local s = Strip.frame or Strip.create()
  local x, row, width = 0, 0, 0
  for i, key in ipairs(keys) do
    local p = CDB.people[key]
    local b = Strip.tab(i)
    b.key = key
    local unread = p.unread or 0
    local text = PM.shortName(p)
    if unread > 0 then
      text = text .. " |cffffd200(" .. unread .. ")|r"
    end
    b.text:SetText(text)
    local w = math.min(160, math.max(64, math.floor(b.text:GetStringWidth() + 18)))
    b:SetWidth(w)
    if i > 1 and (i - 1) % TABS_PER_ROW == 0 then
      row, x = row + 1, 0
    end
    b:ClearAllPoints()
    b:SetPoint("BOTTOMLEFT", s, "BOTTOMLEFT", x, row * (TAB_H + 3))
    x = x + w + 3
    width = math.max(width, x)
    b.unread = unread > 0
    Strip.paint(b, b.unread and Strip.phase)
    b:Show()
  end
  for i = #keys + 1, #Strip.tabs do
    Strip.tabs[i]:Hide()
  end
  s:SetSize(math.max(10, width), (row + 1) * (TAB_H + 3))
  s:SetShown(#keys > 0)
  Strip.blink()
end

function Strip.pulse()
  Strip.phase = not Strip.phase
  for _, b in ipairs(Strip.tabs) do
    if b:IsShown() and b.unread then
      Strip.paint(b, Strip.phase)
    end
  end
end

-- One shared ticker while any tab has unread messages (and blinking is on).
function Strip.blink()
  local any = false
  for _, b in ipairs(Strip.tabs) do
    if b:IsShown() and b.unread then
      any = true
    end
  end
  if any and DB.blink ~= false then
    if not Strip.ticker then
      Strip.ticker = C_Timer.NewTicker(0.5, Strip.pulse)
    end
  elseif Strip.ticker then
    Strip.ticker:Cancel()
    Strip.ticker, Strip.phase = nil, nil
    for _, b in ipairs(Strip.tabs) do
      Strip.paint(b, false)
    end
  end
end

---------------------------------------------------------------------------
-- Alerts: sound, the short notice (toast), the taskbar icon
---------------------------------------------------------------------------

function Alert.sound(p)
  if DB.sound == false then
    return
  end
  local now = GetTime()
  if now - (Alert.at[p.key] or -1000) < SOUND_GAP then
    return
  end
  Alert.at[p.key] = now
  PlaySound((SOUNDKIT and SOUNDKIT.TELL_MESSAGE) or 3081)
end

-- The chat frame flashes the client's taskbar icon only for whispers it shows.
function Alert.flash()
  if DB.hideChat ~= false and FlashClientIcon then
    FlashClientIcon()
  end
end

function Alert.create()
  local t = CreateFrame("Button", "WhispersToast", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  t:SetSize(300, 44)
  t:SetFrameStrata("HIGH")
  t:SetClampedToScreen(true)
  t:SetPoint("TOP", UIParent, "TOP", 0, -150)
  UI.backdrop(t, 0.92)
  t.text = t:CreateFontString(nil, "OVERLAY")
  t.text:SetFontObject(Font.chat)
  t.text:SetPoint("TOPLEFT", 10, -9)
  t.text:SetPoint("RIGHT", -10, 0)
  t.text:SetJustifyH("LEFT")
  t.text:SetJustifyV("TOP")
  t:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  t:SetScript("OnClick", function(self, mouse)
    self:Hide()
    local p = PM.get(self.key)
    if mouse == "LeftButton" and p then
      PM.open(p, true)
    end
  end)
  Alert.frame = t
  return t
end

function Alert.dismiss(key)
  local t = Alert.frame
  if t and t.key == key then
    t:Hide()
  end
end

-- Shown when a message went to a tab (window minimized, in combat, or tab-only mode).
function Alert.toast(p, l)
  if DB.toast == false then
    return
  end
  local t = Alert.frame or Alert.create()
  t.key = p.key
  t.text:SetText("|cffd97757" .. PM.shortName(p) .. "|r: " .. UI.preview(l.m, 70)
    .. "\n|cff8a8a8a" .. L"Click: open, right-click: close" .. "|r")
  t:SetHeight(math.max(40, t.text:GetStringHeight() + 18))
  t:Show()
  local token = {}
  t.token = token
  C_Timer.After(TOAST_TIME, function()
    if t.token == token then
      t:Hide()
    end
  end)
end

---------------------------------------------------------------------------
-- Chat frame filter: whispers shown in our windows are hidden from the normal chat
---------------------------------------------------------------------------

Chat.HIDE = {
  CHAT_MSG_WHISPER = true,
  CHAT_MSG_WHISPER_INFORM = true,
  CHAT_MSG_BN_WHISPER = true,
  CHAT_MSG_BN_WHISPER_INFORM = true,
  CHAT_MSG_AFK = true,
  CHAT_MSG_DND = true,
}

-- true = hide the line. Runs for every chat frame that shows the event, before our own
-- event handler, so it only decides and never records.
function Chat.filter(_, event, msg, author, ...)
  if not DB or DB.hideChat == false then
    return false
  end
  local flags = select(4, ...)
  if UI.secret(msg, author, flags) then
    return false
  end
  if flags == "GM" or flags == "DEV" then
    return false -- Game Masters stay in the chat too
  end
  if event == "CHAT_MSG_WHISPER" or event == "CHAT_MSG_BN_WHISPER" then
    return true -- always lands in a window or a tab
  end
  local p = PM.lookup(event, author, select(11, ...))
  local shown = (p and p.state) and true or false
  if event == "CHAT_MSG_AFK" or event == "CHAT_MSG_DND" then
    return shown
  end
  -- Outgoing: hidden when it opens a window, or the person already has one.
  return DB.outgoingOpens ~= false or shown
end

-- "No player named '%s' is currently playing." -> the name, in the client's language.
function Chat.notFound(msg)
  if type(msg) ~= "string" or UI.secret(msg) or type(ERR_CHAT_PLAYER_NOT_FOUND_S) ~= "string" then
    return
  end
  if not Chat.pattern then
    local pattern = ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
    Chat.pattern = "^" .. pattern:gsub("%%s", "(.+)") .. "$"
  end
  return msg:match(Chat.pattern)
end

function Chat.systemFilter(_, _, msg)
  if not DB or DB.hideChat == false then
    return false
  end
  local name = Chat.notFound(msg)
  local p = name and CDB.people[PM.charKey(name)]
  return (p and p.state) and true or false
end

function Chat.install()
  if Chat.installed then
    return
  end
  Chat.installed = true
  local add = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
  if not add then
    return
  end
  for event in pairs(Chat.HIDE) do
    add(event, Chat.filter)
  end
  add("CHAT_MSG_SYSTEM", Chat.systemFilter)
end

---------------------------------------------------------------------------
-- AI Chat translation (optional)
--
-- AI Chat adds its own chat filter at login and remembers each incoming line by its line
-- ID; its link "addon:claudechat:tr:<id>" asks for a translation, and the answer is printed
-- to the chat frame as "Claude <name>: <text>". We click that link for the player and copy
-- the printed answer into the window. Nothing in AI Chat is changed.
---------------------------------------------------------------------------

function Tr.on()
  if DB.translate == false or not (isLoaded and isLoaded("ClaudeChat")) then
    return false
  end
  return not (type(ClaudeChatDB) == "table" and ClaudeChatDB.translate == "off")
end

function Tr.short(p)
  return ((PM.shortName(p):match("^[^%-]+")) or ""):lower()
end

function Tr.request(key, l)
  local p = PM.get(key)
  local id = l and Tr.ids[l]
  if not p or not id or (Tr.busy[l] and GetTime() - Tr.busy[l] < TR_WAIT) then
    return
  end
  Tr.busy[l] = GetTime()
  Tr.wait[Tr.short(p)] = { key = key, at = GetTime(), line = l }
  PM.refresh(key)
  if SetItemRef then
    pcall(SetItemRef, "addon:claudechat:tr:" .. id .. ":0", "[" .. L"Translate" .. "]", "LeftButton", DEFAULT_CHAT_FRAME)
  end
end

function Tr.mirror(_, text)
  if not next(Tr.wait) or type(text) ~= "string" or UI.secret(text) then
    return
  end
  local who, body = text:match("^|cffd97757Claude|r |cff8a8a8a(.-):|r (.*)$")
  local wait = who and Tr.wait[who:lower()]
  if not wait then
    return
  end
  Tr.wait[who:lower()] = nil
  Tr.busy[wait.line] = nil
  local p = PM.get(wait.key)
  if p and GetTime() - wait.at <= TR_WAIT then
    Tr.done[wait.line] = true
    PM.add(p, "t", body, nil, wait.line)
  else
    PM.refresh(wait.key)
  end
end

function Tr.hook()
  if Tr.hooked or not (isLoaded and isLoaded("ClaudeChat")) then
    return
  end
  Tr.hooked = true
  for i = 1, (NUM_CHAT_WINDOWS or 10) do
    local frame = _G["ChatFrame" .. i]
    if frame and frame.AddMessage then
      hooksecurefunc(frame, "AddMessage", Tr.mirror)
    end
  end
end

---------------------------------------------------------------------------
-- Settings window (/whispers, /fisilti, the addon compartment)
---------------------------------------------------------------------------

Opt.LANGS = { "auto", "tr", "en" }
Opt.LANG_NAMES = { tr = "Türkçe", en = "English" }
Opt.WORDS = { settings = true, options = true, config = true, ayarlar = true, ayar = true }
Opt.ROWS = {
  { kind = "cycle", key = "lang", label = "Language / Dil",
    help = "Interface language. Auto: Turkish when the game is in Turkish or WoWTR is loaded, otherwise English. Changing it reloads the interface." },
  { kind = "cycle", key = "incoming", label = "Incoming whisper",
    help = "When someone writes to you: open their window, or only show their tab in the strip. A window you minimized stays minimized and its tab blinks.",
    options = {
      { "combat", "Open window, tab in combat" },
      { "always", "Always open window" },
      { "tab", "Only show a tab" },
    } },
  { kind = "check", key = "outgoingOpens", label = "Open a window for /w too",
    help = "When you type /w name message in the normal chat box, that person's PM window opens too (in combat, only its tab)." },
  { kind = "check", key = "hideChat", label = "Hide whispers from the normal chat",
    help = "Whispers show only in PM windows. GM whispers stay in the chat too, and the reply key (R) still answers the last person." },
  { kind = "check", key = "blink", label = "Blink the tab on new messages",
    help = "A message from someone whose window is minimized makes their tab blink orange; the number is the unread count." },
  { kind = "check", key = "sound", label = "Play a sound on new messages",
    help = "The game's whisper sound. Quiet for 5 seconds when one person sends several messages in a row." },
  { kind = "check", key = "toast", label = "Short notice when a message goes to a tab",
    help = "A message that arrives while its window is not open (minimized or in combat) shows at the top of the screen for a few seconds: who and the first line. Click it to open the window." },
  { kind = "check", key = "keepHistory", label = "Keep history after closing",
    help = "Closing a window keeps the last 100 lines with that person; they show again when the window opens. When off, closing the window deletes the conversation." },
  { kind = "check", key = "translate", label = "[Translate] on incoming lines (AI Chat)",
    help = "When the AI Chat addon is loaded, incoming lines get a [Translate] link and AI Chat does the translation (the WoW AI Bridge app must be running). Without AI Chat this setting does nothing." },
  { kind = "step", key = "fontSize", label = "Text size",
    help = "Text size in PM windows. Left-click makes it bigger, right-click smaller." },
}

function Opt.value(r)
  if r.kind == "check" then
    return DB[r.key] ~= false
  end
  if r.kind == "step" then
    return DB.fontSize
  end
  if r.key == "lang" then
    if DB.lang == "tr" or DB.lang == "en" then
      return Opt.LANG_NAMES[DB.lang]
    end
    return L"Auto" .. " (" .. Opt.LANG_NAMES[UI.autoLang()] .. ")"
  end
  local want = DB[r.key] or r.options[1][1]
  for _, o in ipairs(r.options) do
    if o[1] == want then
      return L(o[2])
    end
  end
  return L(r.options[1][2])
end

-- Index of the current value in a list; step moves forward (1) or back (-1).
function Opt.next(list, current, step, field)
  local index = 1
  for i, v in ipairs(list) do
    if (field and v[field] or v) == current then
      index = i
    end
  end
  return list[(index - 1 + step) % #list + 1]
end

-- Settings default to on; a check stores false when off and nil when on.
function Opt.change(r, step)
  if r.kind == "check" then
    if DB[r.key] == false then
      DB[r.key] = nil
    else
      DB[r.key] = false
    end
    if r.key == "blink" then
      Strip.refresh()
    elseif r.key == "translate" then
      PM.redrawAll()
    end
  elseif r.kind == "step" then
    DB.fontSize = math.max(10, math.min(18, DB.fontSize + step))
    UI.setupFonts()
    PM.redrawAll()
  elseif r.key == "lang" then
    local want = Opt.next(Opt.LANGS, DB.lang or "auto", step)
    if want == "auto" then
      DB.lang = nil
    else
      DB.lang = want
    end
    ReloadUI()
    return
  else
    local want = Opt.next(r.options, DB[r.key] or r.options[1][1], step, 1)[1]
    if want == r.options[1][1] then
      DB[r.key] = nil
    else
      DB[r.key] = want
    end
  end
  Opt.refresh()
end

function Opt.refresh()
  local f = Opt.frame
  if not f then
    return
  end
  for _, row in ipairs(f.rows) do
    local r = row.def
    local value = Opt.value(r)
    if r.kind == "check" then
      row.mark:SetShown(value)
    elseif r.kind == "step" then
      row.value:SetText(tostring(value))
    else
      row.control:SetText(value)
    end
  end
end

function Opt.setHelp(text)
  local f = Opt.frame
  if f then
    f.help:SetText(text and L(text) or L"Commands: /pm <name> [message] opens that person's window, /whispers opens this window. Tabs: click to open, right-click to close, drag to move the strip.")
  end
end

function Opt.row(f, r)
  local row = CreateFrame("Button", nil, f)
  row.def = r
  row:SetHeight(24)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.05)
  row.label = row:CreateFontString(nil, "OVERLAY")
  row.label:SetFontObject(Font.buttonHi)
  row.label:SetJustifyH("LEFT")
  row.label:SetWordWrap(false)
  row.label:SetText(L(r.label))
  local function click(_, mouse)
    Opt.change(r, mouse == "RightButton" and -1 or 1)
  end
  if r.kind == "check" then
    row.box = UI.box(row, 14, 14)
    row.box:SetPoint("LEFT", 4, 0)
    row.mark = row.box:CreateTexture(nil, "OVERLAY")
    row.mark:SetPoint("TOPLEFT", 3, -3)
    row.mark:SetPoint("BOTTOMRIGHT", -3, 3)
    row.mark:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    row.label:SetPoint("LEFT", row.box, "RIGHT", 8, 0)
    row.label:SetPoint("RIGHT", -4, 0)
  elseif r.kind == "step" then
    row.control = CreateFrame("Frame", nil, row)
    row.control:SetSize(90, 20)
    local minus = UI.button(row.control, "-", 22, function()
      Opt.change(r, -1)
    end)
    minus:SetPoint("LEFT")
    local plus = UI.button(row.control, "+", 22, function()
      Opt.change(r, 1)
    end)
    plus:SetPoint("RIGHT")
    row.value = row.control:CreateFontString(nil, "OVERLAY")
    row.value:SetFontObject(Font.buttonHi)
    row.value:SetPoint("CENTER")
  else
    row.control = UI.button(row, "", 200, click)
    row.control:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.control:HookScript("OnEnter", function()
      Opt.setHelp(r.help)
    end)
  end
  if row.control then
    row.control:SetPoint("RIGHT", -4, 0)
    row.label:SetPoint("LEFT", 4, 0)
    row.label:SetPoint("RIGHT", row.control, "LEFT", -8, 0)
  end
  row:SetScript("OnClick", click)
  row:SetScript("OnEnter", function()
    Opt.setHelp(r.help)
  end)
  row:SetScript("OnLeave", function()
    Opt.setHelp(nil)
  end)
  return row
end

-- Two clicks within 4 seconds delete every conversation of this character.
function Opt.wipeClick()
  local f = Opt.frame
  local now = GetTime()
  if Opt.confirmAt and now - Opt.confirmAt < 4 then
    Opt.confirmAt = nil
    for _, w in pairs(PM.windows) do
      w:Hide()
    end
    wipe(CDB.people)
    wipe(CDB.tabs)
    Strip.refresh()
    f.wipe:SetText(L"Delete all history")
    UI.say(L"All whisper history deleted.")
    return
  end
  Opt.confirmAt = now
  f.wipe:SetText(L"|cffff6060Sure? Click again|r")
  C_Timer.After(4, function()
    if Opt.confirmAt == now then
      Opt.confirmAt = nil
      f.wipe:SetText(L"Delete all history")
    end
  end)
end

function Opt.create()
  local f = UI.panel("WhispersSettings", 460, 100, "optPos", { "CENTER", "CENTER", 0, 80 })
  Opt.frame = f
  f.title:SetText(L"Whispers: settings")
  f.rows = {}
  local y = -38
  for _, r in ipairs(Opt.ROWS) do
    local row = Opt.row(f, r)
    row:SetPoint("TOPLEFT", 10, y)
    row:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    f.rows[#f.rows + 1] = row
    y = y - 26
  end
  f.help = f:CreateFontString(nil, "OVERLAY")
  f.help:SetFontObject(Font.small)
  f.help:SetPoint("TOPLEFT", 14, y - 6)
  f.help:SetPoint("RIGHT", f, "RIGHT", -14, 0)
  f.help:SetHeight(48)
  f.help:SetJustifyH("LEFT")
  f.help:SetJustifyV("TOP")
  local reset = UI.button(f, L"Reset strip", 120, function()
    CDB.stripPos = nil
    Strip.place()
  end)
  reset:SetPoint("BOTTOMLEFT", 12, 12)
  f.wipe = UI.button(f, L"Delete all history", 150, Opt.wipeClick)
  f.wipe:SetPoint("LEFT", reset, "RIGHT", 6, 0)
  f:SetHeight(-y + 6 + 48 + 44)
  Opt.setHelp(nil)
  f:Hide()
  return f
end

function Opt.toggle()
  local f = Opt.frame or Opt.create()
  if f:IsShown() then
    f:Hide()
  else
    Opt.refresh()
    f:Show()
  end
end

---------------------------------------------------------------------------
-- Commands and loading
---------------------------------------------------------------------------

function PM.help()
  UI.say(L"/pm <name> [message]: opens that person's PM window; sends the message if you write one.")
  UI.say(L"/whispers: settings. Tabs: click to open, right-click to close, drag to move the strip.")
end

-- /pm, /whispers, /fisilti: no word or "settings" opens the settings; otherwise the first
-- word is a name, and the rest (if any) is whispered to them.
function PM.slash(msg)
  msg = strtrim(msg or "")
  local word, rest = msg:match("^(%S+)%s*(.-)$")
  local low = word and word:lower()
  if not word or Opt.WORDS[low] then
    Opt.toggle()
    return
  end
  if low == "help" or low == "yardim" or low == "yardım" then
    PM.help()
    return
  end
  local p = PM.person((word:gsub("^%l", string.upper)))
  if not p then
    return
  end
  if rest ~= "" then
    PM.send(p, rest)
  end
  PM.open(p, rest == "")
end

SLASH_WHISPERS1 = "/pm"
SLASH_WHISPERS2 = "/whispers"
SLASH_WHISPERS3 = "/fisilti"
SlashCmdList.WHISPERS = function(msg)
  if DB then
    PM.slash(msg)
  end
end

function Whispers_Compartment()
  if DB then
    Opt.toggle()
  end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(self, event, ...)
  local handler = PM.events[event]
  if handler then
    handler(event, ...)
  elseif event == "ADDON_LOADED" and ... == ADDON_NAME then
    self:UnregisterEvent("ADDON_LOADED")
    PM.loadDB()
    UI.setupFonts()
    PM.prune()
  elseif event == "PLAYER_LOGIN" then
    self:UnregisterEvent("PLAYER_LOGIN")
    if not DB then
      return
    end
    for name in pairs(PM.events) do
      self:RegisterEvent(name)
    end
    PM.restore()
    PM.hookLinks()
    Tr.hook()
    -- One frame later, after every addon's PLAYER_LOGIN: AI Chat's own filter (which
    -- remembers lines for [Translate]) must come before ours in the chain.
    C_Timer.After(0, Chat.install)
  end
end)
