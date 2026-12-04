-- ClaudeChat (oyunda "AI Sohbet"): oyun içinden yapay zekâya (bugün Claude) soru sormak için sohbet penceresi.
--
-- WoW addon'ları internete çıkamaz ve program başlatamaz. Soruyu Claude'a
-- bilgisayardaki "WoW AI Bridge" uygulaması iletir; taşıma Bridge.lua'da.
-- Sohbetler ve pencere ayarları burada (ClaudeChatDB); Claude ayarları (model,
-- web araması, cevap uzunluğu) uygulamanın penceresinde.

local ADDON_NAME, ns = ...
local K = ns.Bridge

local GetMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
local VERSION = (GetMetadata and GetMetadata(ADDON_NAME, "Version")) or "?"
-- Oyunda görünen ad sağlayıcıdan bağımsız (bugün Claude, ileride Codex ve API'ler).
-- İç adlar (ClaudeChat, ClaudeChatDB, posta kutuları) eski uyumluluk için değişmez.
local TITLE = "AI Sohbet"

local MAX_HISTORY = 200 -- sohbet başına saklanan satır
local MAX_QUESTS = 25
local CONTEXT_LINES = 12 -- uygulamaya giden son soru/cevap satırı
local CONTEXT_ANSWER_CHARS = 700
local ANSWER_TIMEOUT = 6 * 60 -- saniye; bundan sonra "cevap gelmedi" yazılır
local PENDING_TIMEOUT = 30 * 60 -- saniye; bundan eski bekleyen sorular unutulur
local WOWTR_FONT = "Interface\\AddOns\\WoWTR\\Assets\\Fonts\\frizquadrata_tr.ttf"
local ICON = "Interface\\Icons\\INV_Misc_Note_01"
local DEFAULT_BUTTON_ANGLE = 200 -- derece; minimap'in sol altı
local FONT_SIZES = { 11, 12, 13, 14, 16, 18, 20, 22 }
local SIDEBAR_W = 180 -- sohbet listesi genişliği
local ROW_H = 40 -- listedeki bir sohbet satırı
local DEFAULT_W, DEFAULT_H, MIN_W, MIN_H = 660, 420, 400, 260

local TEXT_READY = "Hazır. Sorunu yaz, Enter'a bas."
local TEXT_SENT = "Gönderildi. Claude düşünüyor..."
local TEXT_COPY = "Görünmez gönderim kurulu değil: şimdi Ctrl+C'ye bas, cevap kendiliğinden gelir."

local APP_TEXT = {
  ready = { "Uygulama hazır", 0.45, 0.9, 0.45 },
  checking = { "Uygulama kontrol ediliyor...", 0.65, 0.65, 0.65 },
  closed = { "Uygulama kapalı: bilgisayarda WoW AI Bridge'i aç", 1, 0.4, 0.4 },
  stuck = { "Uygulama yanıt vermiyor", 1, 0.6, 0.2 },
  ["need-login"] = { "Uygulamada Claude girişi gerekli", 1, 0.6, 0.2 },
  problem = { "Uygulamada sorun var: penceresine bak", 1, 0.6, 0.2 },
  restart = { "Oyunu yeniden başlat (addon yeni kuruldu)", 1, 0.6, 0.2 },
  nosound = { "Oyun sesi kapalı: cevaplar geç gelir", 0.8, 0.8, 0.4 },
  unknown = { "", 0.65, 0.65, 0.65 },
}

local COLORS = {
  you = { 0.55, 0.80, 1.00 },
  claude = { 1.00, 0.72, 0.55 },
  err = { 1.00, 0.40, 0.40 },
  sys = { 0.65, 0.65, 0.65 },
}
local PREFIX = { you = "Sen: ", claude = "Claude: ", err = "Hata: ", sys = "" }
local LINK_COLOR = "|cff6fb6ff"

-- "Hazır sorular" menüsünün varsayılanları; oyuncu kendi sorularını ekleyebilir.
local QUICK_QUESTIONS = {
  { "Sıradaki işim ne?", "Görev defterime, seviyeme ve bulunduğum yere bakarak şimdi ne yapmamı önerirsin? Sırayla yaz." },
  { "Nerede kasılır?", "Bu seviyede ve bulunduğum yere yakın, deneyim kasmak için en iyi yer ve görevler hangileri?" },
  { "Görevlerimi sırala", "Görev defterimdeki görevleri en verimli bitirme sırasına koy: hangileri aynı bölgede, hangileri benim için zor ya da gruplu?" },
  { "Ekipmanım nasıl?", "Ekipmanıma bak: en zayıf parçalarım hangileri ve bu seviyede yakınlarda nereden daha iyisini bulurum?" },
  { "Yeteneklerim", "Sınıfıma ve seviyeme göre yetenek puanlarımı nasıl dağıtmalıyım, hangi büyüleri/yetenekleri öğrenmeliyim?" },
  -- "[Çanta]" yazan soruyla çantadaki bütün eşyalar gider.
  { "Çantamda ne satayım?", "[Çanta] Çantamdaki eşyalara bak: hangilerini satmalıyım ya da atmalıyım, hangilerini tutmalıyım (görev, meslek, işe yarar eşyalar)? Kısa liste ver." },
  { "Çantamda giyilecek var mı?", "[Çanta] Çantamda sınıfıma ve seviyeme göre şu an giydiğimden daha iyi bir eşya var mı? Varsa hangisini hangi yuvaya giymeliyim?" },
  -- "Rehber:" ile başlayan soru ekranın kenarında adım listesi açar.
  { "Rehber: 1 saatlik plan", "Rehber: önümüzdeki bir saat için görev defterime, seviyeme ve konumuma göre adım adım plan çıkar." },
}

local DB
local frame, messages, input, status, appLabel
local settingsButton, chatsButton
local side, main, list, titleButton, chatTitle, renameBox
local toolbar, questButton, quickButton, menu
local minimapButton, memButton
-- Sonradan eklenen özellikler kendi tablolarında: Lua 5.1'de dosya düzeyinde en fazla
-- 200 yerel olabilir, her özellik tek bir yerel harcar.
local Shot = {} -- ekran görüntüsü
local Side = { handlers = {} } -- sohbete yazılmayan istekler (çeviri, ölüm analizi...)
local Tr = { lines = {}, order = {}, results = {}, counter = 0 } -- sohbet çevirisi
local Guide = {} -- rehber modu: adım listesi
local Remind = {} -- hatırlatıcılar
local Death = {} -- ölüm analizi
-- Sonraki özellikler: sınama, kaldığın yer, makro, banka/karakterler, zindan kartı,
-- bildirim, kopyala (Feat.containers bağlam bloğunda tanımlanır).
local Feat = {}

-- Dil: arayüz ve cevaplar Türkçe ya da İngilizce (DB.lang: nil = otomatik, "tr", "en").
-- Yazıların anahtarı Türkçesi: L"..." İngilizcede Locale_en.lua'daki karşılığını verir
-- (yoksa Türkçesini). Dosya düzeyindeki tablolar ayarlar okunmadan kurulur; onları
-- Feat.localize oyun açılınca bir kez çevirir. Claude'a giden oyun bağlamı da seçili
-- dilde gider (görev, eşya, bölge adları oyunun kendi dilinde kalır).
local L
do
  local EN = ns.EN or {}
  local current
  local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  -- Otomatik: oyun Türkçeyse ya da WoWTR (Türkçe yama) yüklüyse Türkçe, değilse İngilizce.
  function Feat.autoLang()
    if (GetLocale and GetLocale() == "trTR") or (isLoaded and isLoaded("WoWTR")) then
      return "tr"
    end
    return "en"
  end
  function Feat.lang()
    if not current then
      local want = ClaudeChatDB and ClaudeChatDB.lang
      current = (want == "tr" or want == "en") and want or Feat.autoLang()
    end
    return current
  end
  function Feat.resetLang()
    current = nil
  end
  function L(text)
    if current ~= "tr" and Feat.lang() == "en" then
      return EN[text] or text
    end
    return text
  end
end -- dil

local rows = {}
local state = "idle" -- idle | copy | waiting

local chatFont = CreateFont("ClaudeChatFont")
local smallFont = CreateFont("ClaudeChatSmallFont")
local titleFont = CreateFont("ClaudeChatTitleFont")
local buttonFont = CreateFont("ClaudeChatButtonFont")
local buttonFontHighlight = CreateFont("ClaudeChatButtonFontHighlight")

-- Birbirini çağıran fonksiyonlar için ön bildirimler.
local toggle, showChat, renderSession, refreshList, placeMinimapButton, setStatus, readyStatus

---------------------------------------------------------------------------
-- Yardımcılar
---------------------------------------------------------------------------

local function safe(fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if ok then
    return a, b, c
  end
end

-- WoW kaçış kodlarını temizler, tek satıra indirir.
local function clean(text)
  text = tostring(text or "")
  text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
  text = text:gsub("|r", "")
  text = text:gsub("|H.-|h(.-)|h", "%1")
  text = text:gsub("|T.-|t", "")
  text = text:gsub("|", "/")
  text = text:gsub("[\r\n]+", " ")
  return strtrim(text)
end

-- UTF-8 harfleri bölmeden en fazla maxChars harf bırakır.
local function utf8sub(text, maxChars)
  local count, i, len = 0, 1, #text
  while i <= len do
    count = count + 1
    if count > maxChars then
      return text:sub(1, i - 1) .. "..."
    end
    local c = text:byte(i)
    if c >= 240 then
      i = i + 4
    elseif c >= 224 then
      i = i + 3
    elseif c >= 192 then
      i = i + 2
    else
      i = i + 1
    end
  end
  return text
end

local function addonInstalled(name)
  local getInfo = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
  if not getInfo then
    return false
  end
  local ok, found, _, _, _, reason = pcall(getInfo, name)
  return ok and found ~= nil and reason ~= "MISSING"
end

-- WoW'un varsayılan fontunda ğ, ş, ı gibi harfler yok. Sıra: uygulamanın kurulumda
-- WoWTR'den addon'umuza kopyaladığı Türkçe font (WoWTR kapatılsa da kalır; lisanslı
-- olduğu için addon'la dağıtılmaz), WoWTR'nin kendi kopyası, addon'la gelen Noto Sans
-- (açık lisans, OFL), en son oyunun sohbet fontu.
local function setupFont()
  local basePath, _, baseFlags = ChatFontNormal:GetFont()
  local paths = { "Interface\\AddOns\\ClaudeChat\\Fonts\\frizquadrata_tr.ttf" }
  if addonInstalled("WoWTR") then
    paths[#paths + 1] = WOWTR_FONT
  end
  paths[#paths + 1] = "Interface\\AddOns\\ClaudeChat\\Fonts\\NotoSans-Regular.ttf"
  paths[#paths + 1] = basePath
  local function apply(fontObject, size)
    for _, path in ipairs(paths) do
      if fontObject:SetFont(path, size, baseFlags or "") ~= false and fontObject:GetFont() then
        return
      end
    end
  end
  apply(chatFont, DB.fontSize)
  apply(smallFont, math.max(9, DB.fontSize - 2))
  smallFont:SetTextColor(0.6, 0.6, 0.6)
  apply(titleFont, DB.fontSize + 2)
  titleFont:SetTextColor(1, 0.82, 0)
  apply(buttonFont, 12)
  buttonFont:SetTextColor(1, 0.82, 0)
  apply(buttonFontHighlight, 12)
  buttonFontHighlight:SetTextColor(1, 1, 1)
end

-- Mesaj alanı (ScrollingMessageFrame) font nesnesi değişince yazılmış
-- satırları yeniden çizmiyor. Her boyut için ayrı bir font nesnesi verip
-- sohbeti baştan çizeriz; büyük yazıda başlık ve yazma kutusu da büyür.
local messageFonts = {}

local function messageFont(size)
  local f = messageFonts[size]
  if not f then
    f = CreateFont("ClaudeChatMessageFont" .. size)
    messageFonts[size] = f
  end
  local path, _, flags = chatFont:GetFont()
  f:SetFont(path, size, flags or "")
  return f
end

local function applyFontLayout()
  if not messages then
    return
  end
  local size = DB.fontSize
  titleButton:SetHeight(math.max(24, size + 10))
  renameBox:SetHeight(math.max(20, size + 8))
  input:SetHeight(math.max(20, size + 8))
  Feat.statusHeight()
  messages:SetFontObject(messageFont(size))
  messages:SetJustifyH("LEFT")
  renderSession()
end

-- Düz görünüm: tek renk zemin, 1 piksellik kenar. Oyunun hazır düğme ve çerçeve
-- şablonları sürümden sürüme değişiyor; düz doku (WHITE8X8) her sürümde aynı.
local WHITE = "Interface\\Buttons\\WHITE8X8"

-- Üstüne gelince turuncuya çalar; LockHighlight "açık" durumunu (Hafıza açık,
-- Sohbetler açık) aynı renkle sabit gösterir.
local function makeButton(parent, text, width, onClick)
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
  hl:SetColorTexture(0.85, 0.47, 0.34, 0.25)
  local pushed = b:CreateTexture(nil, "ARTWORK")
  pushed:SetPoint("TOPLEFT", 1, -1)
  pushed:SetPoint("BOTTOMRIGHT", -1, 1)
  pushed:SetColorTexture(0, 0, 0, 0.35)
  b:SetPushedTexture(pushed)
  local label = b:CreateFontString(nil, "OVERLAY")
  label:SetPoint("CENTER")
  b:SetFontString(label)
  b:SetNormalFontObject(buttonFont)
  b:SetHighlightFontObject(buttonFontHighlight)
  b:SetPushedTextOffset(0, -1)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function makeBackdrop(f, alpha)
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(0.06, 0.06, 0.07, alpha)
    f:SetBackdropBorderColor(0.85, 0.47, 0.34, 0.7)
  end
end

---------------------------------------------------------------------------
-- Oyun bağlamı: Claude'un "nerede, ne yapıyorum" sorularını cevaplayabilmesi için
--
-- Bölüm bir do...end bloğu: iç yardımcılar blok bitince kapsamdan çıkar. Lua 5.1
-- bir dosyada aynı anda en fazla 200 yerel ada izin veriyor. Dışarıda kullanılanlar:
---------------------------------------------------------------------------

local plain, questLog, charKey, journal, buildContext

do

local function mapPosition()
  local mapID = C_Map.GetBestMapForUnit("player")
  if not mapID then
    return
  end
  local info = C_Map.GetMapInfo(mapID)
  local pos = C_Map.GetPlayerMapPosition(mapID, "player")
  local x, y
  if pos then
    x, y = pos:GetXY()
  end
  return info and info.name, x, y
end

-- Quest tags: suggested group size, the game's quest tag (Elite, Dungeon...) and the
-- difficulty color the game shows for the quest's level. Every API is optional (pcall).
-- QuestDifficultyColors keys -> color names used in the context and the triage marks.
Feat.QUEST_COLORS = { impossible = "red", verydifficult = "orange", difficult = "yellow", standard = "green",
  trivial = "gray" }
Feat.QUEST_HEX = { red = "ff1a1a", orange = "ff8040", yellow = "ffff00", green = "40bf40", gray = "808080" }

-- tagID, tagName (C_QuestLog.GetQuestTagInfo gives a table, the old global two values).
function Feat.questTag(questID)
  if not questID then
    return nil
  end
  if C_QuestLog and type(C_QuestLog.GetQuestTagInfo) == "function" then
    local ok, info = pcall(C_QuestLog.GetQuestTagInfo, questID)
    if ok and type(info) == "table" then
      return info.tagID, info.tagName
    end
  end
  if type(GetQuestTagInfo) == "function" then
    local ok, id, name = pcall(GetQuestTagInfo, questID)
    if ok then
      return id, name
    end
  end
end

-- The game's difficulty color for a quest level: QuestDifficultyColors entry returned by
-- GetQuestDifficultyColor, else the Classic rule (level difference, GetQuestGreenRange).
function Feat.questColor(level)
  level = tonumber(level)
  if not level or level <= 0 then
    return nil
  end
  if type(GetQuestDifficultyColor) == "function" and type(QuestDifficultyColors) == "table" then
    local ok, c = pcall(GetQuestDifficultyColor, level)
    if ok and type(c) == "table" then
      for key, name in pairs(Feat.QUEST_COLORS) do
        local d = QuestDifficultyColors[key]
        if d == c or (type(d) == "table" and d.r and c.r and math.abs(d.r - c.r) < 0.01
            and math.abs((d.g or 0) - (c.g or 0)) < 0.01 and math.abs((d.b or 0) - (c.b or 0)) < 0.01) then
          return name
        end
      end
    end
  end
  local player = tonumber(UnitLevel and UnitLevel("player"))
  if not player or player <= 0 then
    return nil
  end
  local diff = level - player
  if diff >= 5 then
    return "red"
  elseif diff >= 3 then
    return "orange"
  elseif diff >= -2 then
    return "yellow"
  end
  local range
  if type(GetQuestGreenRange) == "function" then
    local ok, v = pcall(GetQuestGreenRange)
    range = ok and tonumber(v) or nil
  end
  if not range then
    range = player < 40 and math.floor(player / 10) + 5 or player < 60 and math.floor(player / 5) + 1 or 9
  end
  return -diff <= range and "green" or "gray"
end

-- Group size, elite flag, other tag and color for one quest (fills q in place).
function Feat.questInfo(q, group, tag, colorLevel)
  group = tonumber(group)
  q.group = group and group > 1 and group or nil
  local _, tagName = Feat.questTag(q.id)
  if type(tag) == "string" and tag ~= "" and not tagName then
    tagName = tag -- old GetQuestLogTitle: the tag text is its 3rd value
  end
  if type(tagName) == "string" and tagName ~= "" then
    local low = tagName:lower()
    if low == "elite" or (type(ELITE) == "string" and low == ELITE:lower()) then
      q.elite = true
    else
      q.tag = tagName
    end
  end
  q.color = Feat.questColor(colorLevel or q.level)
end

-- " [grup 3] [elit] [turuncu]" (the quest's own tags, empty if none).
function Feat.questTags(q)
  local out = ""
  if q.group then
    out = out .. string.format(L" [grup %d]", q.group)
  end
  if q.elite then
    out = out .. L" [elit]"
  elseif q.tag then
    out = out .. " [" .. q.tag .. "]"
  end
  local color = q.color == "red" and L"kırmızı" or q.color == "orange" and L"turuncu" or q.color == "yellow" and L"sarı"
    or q.color == "green" and L"yeşil" or q.color == "gray" and L"gri" or nil
  if color then
    out = out .. " [" .. color .. "]"
  end
  return out
end

function questLog()
  local quests = {}
  if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
    local count = C_QuestLog.GetNumQuestLogEntries() or 0
    for i = 1, count do
      local info = C_QuestLog.GetInfo(i)
      if info and not info.isHeader and not info.isHidden then
        local objectives = {}
        local list = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(info.questID)
        for _, o in ipairs(list or {}) do
          if o.text and o.text ~= "" then
            objectives[#objectives + 1] = o.text .. (o.finished and " (tamam)" or "")
          end
        end
        local q = {
          title = info.title,
          level = info.level,
          id = info.questID,
          done = C_QuestLog.IsComplete and C_QuestLog.IsComplete(info.questID) or false,
          objectives = objectives,
        }
        pcall(Feat.questInfo, q, info.suggestedGroup, nil, info.difficultyLevel)
        quests[#quests + 1] = q
      end
    end
  elseif GetNumQuestLogEntries and GetQuestLogTitle then
    local count = GetNumQuestLogEntries() or 0
    for i = 1, count do
      -- 3rd value: suggested group size (Classic Era); older clients put the tag text there.
      local title, level, group, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
      if title and not isHeader then
        local objectives = {}
        for j = 1, ((GetNumQuestLeaderBoards and GetNumQuestLeaderBoards(i)) or 0) do
          local text, _, finished = GetQuestLogLeaderBoard(j, i)
          if text and text ~= "" then
            objectives[#objectives + 1] = text .. (finished and L" (tamam)" or "")
          end
        end
        local q = {
          title = title,
          level = level,
          id = questID,
          done = isComplete == 1 or isComplete == true,
          objectives = objectives,
        }
        pcall(Feat.questInfo, q, type(group) == "number" and group or nil, type(group) == "string" and group or nil)
        quests[#quests + 1] = q
      end
    end
  end
  return quests
end

local function locationText()
  local zone = GetRealZoneText() or ""
  local subZone = GetSubZoneText() or ""
  local where = zone
  if subZone ~= "" and subZone ~= zone then
    where = where .. " > " .. subZone
  end
  local mapName, x, y = safe(mapPosition)
  if mapName and mapName ~= zone then
    where = where .. L" (harita: " .. mapName .. ")"
  end
  if x and y and (x > 0 or y > 0) then
    where = where .. string.format(L", koordinat %.1f %.1f", x * 100, y * 100)
  end
  local inInstance, instanceType = IsInInstance()
  if inInstance then
    where = where .. " [instance: " .. tostring(instanceType) .. "]"
  end
  return L"Konum: " .. where
end

local function characterText()
  return string.format(
    L"Karakter: seviye %s %s %s, %s",
    UnitLevel("player") or "?",
    UnitRace("player") or "?",
    UnitClass("player") or "?",
    UnitFactionGroup("player") or "?"
  )
end

local function targetText()
  if not UnitExists("target") then
    return nil
  end
  local level = UnitLevel("target")
  local kind
  if UnitIsPlayer("target") then
    kind = L"oyuncu"
  elseif UnitIsFriend("player", "target") then
    kind = L"dost NPC"
  else
    kind = L"düşman/nötr NPC"
  end
  return string.format(
    L"Hedef: %s (seviye %s, %s)",
    UnitName("target") or "?",
    (level and level > 0) and level or "??",
    kind
  )
end

local function questText()
  local quests = questLog()
  if #quests == 0 then
    return L"Görev defteri: boş"
  end
  local list = {}
  local tagged = false
  for i = 1, math.min(#quests, MAX_QUESTS) do
    local q = quests[i]
    local line = string.format("[%s] %s", q.level or "?", q.title)
    if q.id then
      line = line .. " (id " .. q.id .. ")"
    end
    local tags = safe(Feat.questTags, q) or ""
    tagged = tagged or tags ~= ""
    line = line .. tags
    local mark = Feat.Triage and safe(Feat.Triage.get, q.id)
    if mark then
      line = line .. string.format(L" (ayıklama: %s)", Feat.Triage.label(mark.tag))
    end
    if q.done then
      line = line .. L" - teslime hazır"
    end
    if #q.objectives > 0 then
      line = line .. ": " .. table.concat(q.objectives, ", ")
    end
    list[#list + 1] = line
  end
  -- The app sends its quest tag rule only when this legend is in the context (Prompts.HasQuestTags).
  return (tagged and L"Görev defteri (etiketler: [grup N] önerilen kişi sayısı, [elit] elit görev, renk oyunun sana göre zorluk rengi): "
    or L"Görev defteri: ") .. table.concat(list, " ; ")
end

-- Gizli değer (Midnight) ya da boşsa nil.
function plain(v)
  if v == nil or (issecretvalue and issecretvalue(v)) then
    return nil
  end
  return v
end

local GetItemInfoAny = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local SLOT_NAMES = {
  [1] = "Kafa", [2] = "Boyun", [3] = "Omuz", [5] = "Göğüs", [6] = "Bel", [7] = "Bacak",
  [8] = "Ayak", [9] = "Bilek", [10] = "Eldiven", [11] = "Yüzük 1", [12] = "Yüzük 2",
  [13] = "Tılsım 1", [14] = "Tılsım 2", [15] = "Pelerin", [16] = "Ana el", [17] = "Yan el",
  [18] = "Uzak", [19] = "Tabard",
}

-- Eşyanın giyildiği yer(ler): kıyaslama için oyuncunun o yuvadaki eşyası da gider.
local INV_SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 },
  INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 },
  INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
  INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 },
  INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 },
  INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 },
  INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}

local function xpText()
  local max = UnitXPMax("player")
  if not max or max == 0 then
    return nil
  end
  local cur = UnitXP("player") or 0
  local text = string.format(L"Deneyim: %d/%d (yüzde %d)", cur, max, math.floor(cur * 100 / max))
  local rested = GetXPExhaustion and GetXPExhaustion()
  if rested and rested > 0 then
    text = text .. L", dinlenmiş bonus " .. rested
  end
  return text
end

local function moneyText()
  local c = GetMoney and GetMoney()
  if not c then
    return nil
  end
  return string.format(L"Para: %d altın %d gümüş %d bakır", math.floor(c / 10000), math.floor(c / 100) % 100, c % 100)
end

local function bagText()
  local getFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  if not getFree or not getSlots then
    return nil
  end
  local free, total = 0, 0
  for bag = 0, 4 do
    free = free + (getFree(bag) or 0)
    total = total + (getSlots(bag) or 0)
  end
  return string.format(L"Çanta: %d/%d yer boş", free, total)
end

-- WoW Forever's talent points through the newer talent system (C_Traits): the active config
-- (C_ClassTalents.GetActiveConfigID), its tree (C_Traits.GetConfigInfo(config).treeIDs[1]) and the
-- tree's currency (C_Traits.GetTreeCurrencyInfo(config, tree, true): quantity = unspent, spent).
-- The game's own numbers; a WoW Forever addon (Road to Forever 0.11.0) reads the unspent count this
-- way and it matched the talent window. Not yet checked with this addon in game. Returns unspent,
-- spent (sums over the tree's currencies) or nil when any step is missing.
function Feat.traitPoints()
  local config = Feat.apiIn("C_ClassTalents", "GetActiveConfigID")
  if type(config) ~= "number" then
    return nil
  end
  local info = Feat.apiIn("C_Traits", "GetConfigInfo", config)
  local tree = type(info) == "table" and type(info.treeIDs) == "table" and info.treeIDs[1]
  if not tree then
    return nil
  end
  local currencies = Feat.apiIn("C_Traits", "GetTreeCurrencyInfo", config, tree, true)
  if type(currencies) ~= "table" or #currencies == 0 then
    return nil
  end
  local unspent, spent = 0, 0
  for _, c in ipairs(currencies) do
    if type(c) ~= "table" or type(c.quantity) ~= "number" then
      return nil
    end
    unspent = unspent + c.quantity
    spent = spent + (tonumber(c.spent) or 0)
  end
  return unspent, spent
end

-- WoW Forever's talent trees are a C_Traits tree (checked in game, 2026-12-02: config "Hunter",
-- one tree of 52 nodes for the three classic trees; GetNodeInfo gives activeRank / maxRanks /
-- activeEntry, while GetMaxTalentTier is 0 and GetNumUnspentTalents says 0 with a point unspent).
-- Every node with its name (entry -> definition -> overrideName or the spell's name), in the
-- tree's order. Same shape as Feat.talentTiers: { {tier, column, name, rank, max, selected} }.
function Feat.traitTalents()
  local config = Feat.apiIn("C_ClassTalents", "GetActiveConfigID")
  local info = type(config) == "number" and Feat.apiIn("C_Traits", "GetConfigInfo", config)
  local tree = type(info) == "table" and type(info.treeIDs) == "table" and info.treeIDs[1]
  local nodes = tree and Feat.apiIn("C_Traits", "GetTreeNodes", tree)
  if type(nodes) ~= "table" then
    return nil
  end
  local spellName = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
  local list = {}
  for _, id in ipairs(nodes) do
    local n = Feat.apiIn("C_Traits", "GetNodeInfo", config, id)
    local entryID = type(n) == "table" and (type(n.activeEntry) == "table" and n.activeEntry.entryID
      or type(n.entryIDs) == "table" and n.entryIDs[1])
    local entry = entryID and Feat.apiIn("C_Traits", "GetEntryInfo", config, entryID)
    local def = type(entry) == "table" and entry.definitionID and Feat.apiIn("C_Traits", "GetDefinitionInfo", entry.definitionID)
    local name = type(def) == "table" and def.overrideName ~= "" and def.overrideName or nil
    if not name and type(def) == "table" and def.spellID and spellName then
      local ok, s = pcall(spellName, def.spellID)
      name = ok and s or nil
    end
    if type(name) == "string" and name ~= "" and n.isVisible ~= false then
      local rank = tonumber(n.activeRank or n.currentRank or n.ranksPurchased) or 0
      list[#list + 1] = { tier = tonumber(n.posY) or 0, column = tonumber(n.posX) or 0, name = name,
        rank = rank, max = tonumber(n.maxRanks) or 1, selected = rank > 0 }
    end
  end
  return #list > 0 and list or nil
end

-- WoW Forever's talents (checked in game, 2026-12-01): no GetNumTalentTabs / GetTalentInfo /
-- GetTalentTabInfo, but a tiered API: GetMaxTalentTier, GetTalentTierInfo(tier, specGroup),
-- C_SpecializationInfo.GetTalentInfo({ tier, column, ... }) and GetTalentInfoBySpecialization;
-- its only "specialization" is the class itself. Every tier (row) and column (1-4) is read: the
-- table form (name, selected, a rank / maxRank if the client gives one) or the multi-value form
-- (talentID, name, icon, selected, ...); a talent counts rank 1 when selected and the client gives
-- no rank. Return values not yet seen in game: all through pcall and type checks. Returns
-- { {tier, column, name, rank, max, selected} } and the source, or nil.
function Feat.talentTiers()
  local traits = Feat.traitTalents()
  if traits then
    return traits, "C_Traits"
  end
  local maxTier = tonumber((Feat.api("GetMaxTalentTier")))
  if not maxTier or maxTier <= 0 then
    return nil
  end
  local group = tonumber((Feat.apiIn("C_SpecializationInfo", "GetActiveSpecGroup"))) or tonumber((Feat.api("GetActiveSpecGroup"))) or 1
  local list, source = {}, nil
  for tier = 1, math.min(maxTier, 15) do
    local _, chosen = Feat.api("GetTalentTierInfo", tier, group)
    for column = 1, 4 do
      local name, rank, max, selected
      local info = Feat.apiIn("C_SpecializationInfo", "GetTalentInfo", { tier = tier, column = column, groupIndex = group, specializationIndex = 1 })
      if type(info) == "table" and type(info.name) == "string" then
        name, selected = info.name, info.selected
        rank, max = tonumber(info.rank or info.currentRank), tonumber(info.maxRank or info.maxRanks)
        source = "C_SpecializationInfo.GetTalentInfo"
      else
        local r = { Feat.api("GetTalentInfoBySpecialization", 1, tier, column) }
        if type(r[2]) == "string" then
          name, selected = r[2], r[4]
          source = "GetTalentInfoBySpecialization"
        end
      end
      if type(name) == "string" and name ~= "" then
        if selected == nil and type(chosen) == "number" then
          selected = chosen == column
        end
        selected = selected and true or false
        rank = rank or (selected and 1 or 0)
        list[#list + 1] = { tier = tier, column = column, name = name, rank = rank, max = max or 1, selected = selected or rank > 0 }
      end
    end
  end
  return #list > 0 and list or nil, source
end

-- Talent trees: names and spent points. Old clients: GetNumTalentTabs / GetTalentTabInfo. WoW
-- Forever has neither: there the spent total is the sum of the ranks read from the tiers
-- (Feat.talentTiers), else C_Traits' spent points (Feat.traitPoints); no tree names (its one
-- specialization is the class). Returns { {name, spent} }, the source, and the total spent (nil
-- when unknown).
function Feat.talentTrees()
  local trees, total = {}, nil
  local tabs = tonumber((Feat.api("GetNumTalentTabs")))
  if tabs and type(_G.GetTalentTabInfo) == "function" then
    for t = 1, tabs do
      local r = { pcall(GetTalentTabInfo, t) }
      if r[1] then
        local name, points
        if type(r[2]) == "string" then
          name, points = r[2], r[4] -- Classic: name, icon, points
        else
          name, points = r[3], r[6] -- later: id, name, description, icon, points
        end
        if type(name) == "string" then
          trees[#trees + 1] = { name = name, spent = tonumber(points) }
          total = tonumber(points) and (total or 0) + tonumber(points) or total
        end
      end
    end
    return trees, "GetTalentTabInfo", total
  end
  local tiers, source = Feat.talentTiers()
  if tiers then
    local spent = 0
    for _, t in ipairs(tiers) do
      spent = spent + (t.rank or 0)
    end
    return trees, source, spent
  end
  local _, spent = Feat.traitPoints()
  return trees, spent and "C_Traits" or nil, spent
end

-- Unspent talent points: { points, source }, only from a function that returns the game's own
-- count: UnitCharacterPoints / GetUnspentTalentPoints / GetNumUnspentTalents (older clients), else
-- C_Traits (Feat.traitPoints). Nothing is worked out from the level, and
-- C_SpecializationInfo.HasPlayerEarnedATalentPoint is not used (true at any level above 9, also
-- with every point spent: it caused a false "10 unspent talent points"). nil: unreadable, and then
-- no warning: a false alarm is worse than none.
function Feat.talentPoints()
  for _, name in ipairs({ "UnitCharacterPoints", "GetUnspentTalentPoints" }) do
    local n = Feat.api(name, "player")
    if type(n) == "number" then
      return { points = n, source = name }
    end
  end
  -- C_Traits before GetNumUnspentTalents: in WoW Forever the latter said 0 while the talent tree's
  -- currency had a point unspent (checked in game, 2026-12-02).
  local unspent = Feat.traitPoints()
  if unspent then
    return { points = unspent, source = "C_Traits.GetTreeCurrencyInfo" }
  end
  local n = Feat.api("GetNumUnspentTalents")
  if type(n) == "number" then
    return { points = n, source = "GetNumUnspentTalents" }
  end
  return nil
end

local function talentText()
  local parts = {}
  if GetSpecialization and GetSpecializationInfo then
    local spec = GetSpecialization()
    local _, name = spec and GetSpecializationInfo(spec)
    if name then
      parts[#parts + 1] = L"uzmanlık " .. name
    end
  end
  local tabsAPI = type(_G.GetNumTalentTabs) == "function" and type(_G.GetTalentTabInfo) == "function"
  if tabsAPI then
    local trees = {}
    for t = 1, GetNumTalentTabs() or 0 do
      -- Classic: ad, simge, puan. Sonraki sürümler: id, ad, açıklama, simge, puan.
      local r = { GetTalentTabInfo(t) }
      local name, points
      if type(r[1]) == "string" then
        name, points = r[1], r[3]
      else
        name, points = r[2], r[5]
      end
      if type(name) == "string" then
        trees[#trees + 1] = name .. " " .. tostring(points or 0)
      end
    end
    if #trees > 0 then
      parts[#parts + 1] = L"ağaçlar " .. table.concat(trees, " / ")
    end
  end
  if not tabsAPI then
    -- WoW Forever: the talents taken, from the tiered API (Feat.talentTiers)
    local list = {}
    for _, t in ipairs(Feat.talentTiers() or {}) do
      if t.rank > 0 and #list < 30 then
        list[#list + 1] = t.max > 1 and string.format("%s %d/%d", t.name, t.rank, t.max) or t.name
      end
    end
    if #list > 0 then
      parts[#parts + 1] = L"alınan yetenekler: " .. table.concat(list, ", ")
    end
  end
  local tp = Feat.talentPoints()
  if tp and tp.points > 0 then
    parts[#parts + 1] = tp.points .. L" harcanmamış puan"
  end
  local plan = Feat.TalentPlan and safe(Feat.TalentPlan.contextText) -- "plan: next X"
  if plan then
    parts[#parts + 1] = plan
  end
  if #parts == 0 then
    return nil
  end
  return L"Yetenekler: " .. table.concat(parts, ", ")
end

local function skillText()
  local list = {}
  if GetProfessions and GetProfessionInfo then
    local profs = { GetProfessions() }
    for i = 1, select("#", GetProfessions()) do
      if profs[i] then
        local name, _, rank, max = GetProfessionInfo(profs[i])
        if name then
          list[#list + 1] = string.format("%s %s/%s", name, rank or "?", max or "?")
        end
      end
    end
  elseif GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() or 0 do
      local name, isHeader, _, rank, _, _, max = GetSkillLineInfo(i)
      if name and not isHeader and #list < 30 then
        list[#list + 1] = string.format("%s %s/%s", name, rank or "?", max or "?")
      end
    end
  end
  if #list == 0 then
    return nil
  end
  return L"Beceriler: " .. table.concat(list, ", ")
end

-- Yetenek kitabı: öğrenilmiş, kullanılan (pasif olmayan) büyüler sekme sekme, her birinin en
-- yüksek rütbesiyle (Classic'te her rütbe ayrı girdidir, sonuncusu en yükseği). Öğrenilmemiş ve
-- açılır menü (flyout) girdileri, lonca ve öbür uzmanlık sekmeleri atlanır; pet'in yetenekleri
-- ayrı grup. Claude rehberde ve tuş diziliminde oyuncunun bildiği büyülere bakar.
-- Dönüş: bağlam satırı (yoksa nil), büyü sayısı.
function Feat.spellbook()
  local groups, order, count, max = {}, {}, 0, 120
  local function add(group, name, sub)
    if type(name) ~= "string" or name == "" then
      return
    end
    sub = type(sub) == "string" and strtrim(sub) or ""
    local low = sub:lower()
    if low:find("passive", 1, true) or low:find("pasif", 1, true) then
      return
    end
    group = (type(group) == "string" and group ~= "") and group or "?"
    local g = groups[group]
    if not g then
      g = { names = {}, sub = {} }
      groups[group] = g
      order[#order + 1] = group
    end
    if g.sub[name] == nil then
      if count >= max then
        return
      end
      count = count + 1
      g.names[#g.names + 1] = name
    end
    g.sub[name] = sub
  end
  local petName = type(PET) == "string" and PET or "Pet"
  if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
    local banks = Enum and Enum.SpellBookSpellBank or {}
    local types = Enum and Enum.SpellBookItemType or {}
    local spellType = types.Spell
    -- Pet kitabındaki yetenekler (Bite, Claw...) Forever'da PetAction türünde; aynı türdeki
    -- komutlar (Attack, Follow, Stay, Aggressive...) yetenek değil, atlanır.
    local commands = {}
    for _, key in ipairs({ "PET_ACTION_ATTACK", "PET_ACTION_FOLLOW", "PET_ACTION_WAIT", "PET_ACTION_MOVE_TO",
      "PET_MODE_AGGRESSIVE", "PET_MODE_DEFENSIVE", "PET_MODE_PASSIVE", "PET_MODE_ASSIST", "PET_MODE_DEFENSIVEASSIST" }) do
      if type(_G[key]) == "string" then
        commands[_G[key]] = true
      end
    end
    for _, word in ipairs({ "Attack", "Follow", "Stay", "Move To", "Aggressive", "Defensive", "Passive", "Assist" }) do
      commands[word] = true
    end
    local function take(group, i, bank)
      local info = C_SpellBook.GetSpellBookItemInfo(i, bank)
      if not info or info.isPassive then
        return
      end
      local isPet = bank == banks.Pet and types.PetAction and info.itemType == types.PetAction
      if isPet and commands[info.name or ""] then
        return
      end
      if not spellType or info.itemType == spellType or isPet then
        add(group, info.name, info.subName)
      end
    end
    for t = 1, C_SpellBook.GetNumSpellBookSkillLines() or 0 do
      local line = C_SpellBook.GetSpellBookSkillLineInfo(t)
      if line and not line.shouldHide and not line.isGuild and not (line.offSpecID and line.offSpecID ~= 0) then
        local first = line.itemIndexOffset or 0
        for i = first + 1, first + (line.numSpellBookItems or 0) do
          take(line.name, i, banks.Player or 0)
        end
      end
    end
    local pets = banks.Pet and C_SpellBook.HasPetSpells and C_SpellBook.HasPetSpells()
    for i = 1, tonumber(pets) or 0 do
      take(petName, i, banks.Pet)
    end
  elseif GetNumSpellTabs and GetSpellTabInfo then
    local nameOf = GetSpellBookItemName or GetSpellName
    local function take(group, i, book)
      local kind = GetSpellBookItemInfo and GetSpellBookItemInfo(i, book)
      if nameOf and kind ~= "FUTURESPELL" and kind ~= "FLYOUT" and not (IsPassiveSpell and safe(IsPassiveSpell, i, book)) then
        add(group, nameOf(i, book))
      end
    end
    for t = 1, GetNumSpellTabs() or 0 do
      local name, _, offset, slots, isGuild, offSpec = GetSpellTabInfo(t)
      if not isGuild and not (offSpec and offSpec ~= 0) then
        for i = (offset or 0) + 1, (offset or 0) + (slots or 0) do
          take(name, i, "spell")
        end
      end
    end
    local pets = HasPetSpells and HasPetSpells()
    for i = 1, tonumber(pets) or 0 do
      take(petName, i, "pet")
    end
  end
  local parts = {}
  for _, group in ipairs(order) do
    local g, list = groups[group], {}
    for _, name in ipairs(g.names) do
      local sub = g.sub[name]
      list[#list + 1] = sub ~= "" and (name .. " (" .. sub .. ")") or name
    end
    parts[#parts + 1] = group .. ": " .. table.concat(list, ", ")
  end
  if #parts == 0 then
    return nil, 0
  end
  return L"Yetenek kitabı (bildiği büyüler, en yüksek rütbe): " .. table.concat(parts, "; "), count
end

-- Giyili eşyalar, her biri statlarıyla (Feat.itemStats): "Göğüs: Hunting Tunic (Leather, ilvl 8):
-- 45 Armor / +2 Agility / Dayanıklılık 40/45". Statlar toplam Feat.GEAR_MAX harfe sığdıkça,
-- Feat.GEAR_ORDER sırasıyla eklenir: önce silahlar (uzak, ana el, yan el), sonra tılsım, yüzük,
-- pelerin, kolye, en son zırh. Bir set'in adı ve bonusları yalnız ilk parçasında yazılır.
-- withStats false: yalnız adlar (statlar okunmaz).
-- Dönüş: satır, statı yazılan eşya sayısı, giyili eşyaların imzası (linklerden; dayanıklılık
-- değişince değişmez), satırdaki eşya sayısı.
Feat.GEAR_MAX = 2500
Feat.GEAR_ORDER = { 18, 16, 17, 13, 14, 11, 12, 15, 2, 1, 3, 5, 7, 10, 6, 8, 9 }

-- Kısa sayısal imza (Lua 5.1 sayısıyla taşmaz).
function Feat.hash(s)
  local h = 0
  s = tostring(s or "")
  for i = 1, #s do
    h = (h * 31 + s:byte(i)) % 2147483647
  end
  return tostring(h)
end

local function gearText(withStats)
  local list, index, used, statCount, links, items = {}, {}, 0, 0, {}, 0
  for slot = 1, 18 do
    local label = SLOT_NAMES[slot] and L(SLOT_NAMES[slot])
    if label then
      local link = GetInventoryItemLink("player", slot)
      links[#links + 1] = slot .. "=" .. tostring(link or "")
      if link then
        local name, _, _, ilvl, _, _, subType, _, _, _, _, classID, subID = GetItemInfoAny(link)
        name = name or link:match("%[(.-)%]")
        if name then
          local info = {}
          -- Silah ve zırh türü (Bow, Leather...); yüzük, kolye gibi "Miscellaneous" (alt sınıf 0) yazılmaz.
          if (classID == 2 or (classID == 4 and (tonumber(subID) or 0) > 0)) and type(subType) == "string" and subType ~= "" then
            info[#info + 1] = subType
          end
          if ilvl then
            info[#info + 1] = "ilvl " .. ilvl
          end
          list[#list + 1] = label .. ": " .. name .. (#info > 0 and (" (" .. table.concat(info, ", ") .. ")") or "")
          index[slot] = #list
          items = items + 1
        end
      else
        list[#list + 1] = label .. L": boş"
      end
    end
  end
  -- Adlar her zaman gider; statlar kalan yere sığdıkça, Feat.GEAR_ORDER sırasıyla.
  used = #table.concat(list, "; ")
  local sets = {}
  for _, slot in ipairs(withStats and Feat.GEAR_ORDER or {}) do
    local i = index[slot]
    local stats, _, setName
    if i then
      stats, _, setName = safe(Feat.itemStats, "inv", "player", slot, nil, nil, sets)
    end
    if stats and used + #stats + 2 <= Feat.GEAR_MAX then
      list[i] = list[i] .. ": " .. stats
      used = used + #stats + 2
      statCount = statCount + 1
      if setName then
        sets[setName] = true -- set bloğu bu parçada gitti: sonraki parçalarda yazılmaz
      end
    end
  end
  return L"Ekipman: " .. table.concat(list, "; "), statCount, Feat.hash(table.concat(links, ";")), items
end

-- Eşya statlarını isteyen soru: [Çanta]/[Banka], eşya linki, açık ödül penceresi ya da eşya
-- sözcükleri (küçük harfle aranır; Türkçe ve İngilizce).
Feat.GEAR_WORDS = { "eşya", "esya", "ekipman", "item", "gear", "upgrade", "stat", "silah", "weapon", "zırh", "zirh",
  "armor", "yüzük", "yuzuk", " ring", "trinket", "tılsım", "tilsim", "giy", "equip", "takayım", "takmalı", "yay", "bow",
  "tüfek", "gun", "dps", "saldırı gücü", "attack power", "agility", "çeviklik", "daha iyi", "better", "kıyas", "compare" }
function Feat.gearWanted(raw)
  raw = tostring(raw or "")
  if raw:find("|Hitem:", 1, true) or raw:find("[Çanta]", 1, true) or raw:find("[Banka]", 1, true) or Feat.rewardOpen
    or raw:find("[Müzayede]", 1, true) or raw:find("[Auction]", 1, true) or (Feat.AH and Feat.AH.open) then
    return true
  end
  local q = " " .. clean(raw):lower()
  for _, w in ipairs(Feat.GEAR_WORDS) do
    if q:find(w, 1, true) then
      return true
    end
  end
  return false
end

-- Ayrıntılı bağlamın eşya kısmı: karakter değerleri satırı ve ekipman satırı.
-- Statlar her soruda gitmez (hafızalı sohbette her tur yeniden eklenir, bağlamı doldurur):
-- soru eşyayla ilgiliyse (Feat.gearWanted) ya da hafızalı sohbette giyilenler bu sohbete son
-- gönderilenden farklıysa statlarla; yoksa yalnız adlar (hafızalı sohbette "değişmedi" notuyla).
-- Gönderilen imza Feat.gearPending'e yazılır; ask() onu bekleyen soruya, başarılı cevap
-- sohbete (session.gear) taşır. Feat.ctxSession: buildContext'i çağıran sohbet (ask()).
function Feat.gearTest() -- /ai test: statıyla giden eşya sayısı, satırdaki eşya sayısı
  local _, withStats, _, items = gearText(true)
  return withStats, items
end

function Feat.gearContext(raw)
  local s = Feat.ctxSession
  local cid = type(s) == "table" and s.mem and s.cid or nil
  local _, _, sig = gearText(false)
  local sent = cid ~= nil and type(s.gear) == "table" and s.gear.cid == cid and s.gear.sig == sig
  if Feat.gearWanted(raw) or (cid and not sent) then
    if cid then
      Feat.gearPending = { cid = cid, sig = sig }
    end
    return safe(Feat.charStats), (gearText(true))
  end
  local names = gearText(false)
  if sent then
    names = names .. L" (eşya statları ve karakter değerleri bu sohbette daha önce gönderildi; eşyalar değişmedi)"
  end
  return nil, names
end

-- Karakterin toplam değerleri (eşya ve buff'larla): ana statlar, zırh, saldırı gücü, kritik ve
-- kaçınma şansı, en yüksek can ve mana. Stat adları oyunun kendi yazısı (SPELL_STAT1_NAME...),
-- ipucundaki "+2 Agility" ile aynı dilde. Her API ayrı korunur; hiçbiri okunamazsa nil.
function Feat.charStats()
  local api, parts, stats = Feat.api, {}, {}
  local defaults = { "Strength", "Agility", "Stamina", "Intellect", "Spirit" }
  for i = 1, 5 do
    local _, value = api("UnitStat", "player", i)
    if type(value) == "number" then
      local name = plain(_G["SPELL_STAT" .. i .. "_NAME"])
      stats[#stats + 1] = ((type(name) == "string" and name ~= "") and name or defaults[i]) .. " " .. math.floor(value + 0.5)
    end
  end
  if #stats > 0 then
    parts[#parts + 1] = table.concat(stats, ", ")
  end
  local _, armor = api("UnitArmor", "player")
  if type(armor) == "number" then
    parts[#parts + 1] = L"zırh " .. math.floor(armor + 0.5)
  end
  local power = {}
  for _, ap in ipairs({ { "UnitAttackPower", L"yakın dövüş saldırı gücü " }, { "UnitRangedAttackPower", L"uzak saldırı gücü " } }) do
    local base, pos, neg = api(ap[1], "player")
    if type(base) == "number" then
      local total = base + (tonumber(pos) or 0) + (tonumber(neg) or 0)
      if total > 0 then
        power[#power + 1] = ap[2] .. math.floor(total + 0.5)
      end
    end
  end
  if #power > 0 then
    parts[#parts + 1] = table.concat(power, ", ")
  end
  local chances = {}
  for _, c in ipairs({ { "GetCritChance", L"kritik %%%.1f" }, { "GetRangedCritChance", L"uzak kritik %%%.1f" },
    { "GetDodgeChance", L"kaçınma %%%.1f" } }) do
    local v = api(c[1])
    if type(v) == "number" then
      chances[#chances + 1] = string.format(c[2], v)
    end
  end
  if #chances > 0 then
    parts[#parts + 1] = table.concat(chances, ", ")
  end
  local pools = {}
  local hp, mana = api("UnitHealthMax", "player"), api("UnitPowerMax", "player", 0)
  if type(hp) == "number" and hp > 0 then
    pools[#pools + 1] = L"can " .. hp
  end
  if type(mana) == "number" and mana > 0 then
    pools[#pools + 1] = L"mana " .. mana
  end
  if #pools > 0 then
    parts[#parts + 1] = table.concat(pools, ", ")
  end
  if #parts == 0 then
    return nil
  end
  return L"Karakter değerleri (eşya ve buff'larla): " .. table.concat(parts, "; ")
end

local function groupText()
  if not (IsInGroup and IsInGroup()) then
    return nil
  end
  local count = GetNumGroupMembers and GetNumGroupMembers() or 0
  if IsInRaid and IsInRaid() then
    return string.format(L"Grup: raid, %d kişi", count)
  end
  local members = {}
  for i = 1, 4 do
    local unit = "party" .. i
    if UnitExists(unit) then
      members[#members + 1] = string.format(L"seviye %s %s", UnitLevel(unit) or "?", UnitClass(unit) or "?")
    end
  end
  return string.format(L"Grup: %d kişi (%s)", count, table.concat(members, ", "))
end

-- NPC'nin sunduğu görev penceresi açıksa ("bu görevi alayım mı?").
local function questDialogText()
  if not (QuestFrame and QuestFrame:IsShown()) then
    return nil
  end
  local title = plain(GetTitleText and GetTitleText())
  if not title or title == "" then
    return nil
  end
  local text = L"Açık görev penceresi (NPC'nin sunduğu görev): " .. title
  local body = plain(GetQuestText and GetQuestText())
  if body and body ~= "" then
    text = text .. " - " .. utf8sub(clean(body), 600)
  end
  local objective = plain(GetObjectiveText and GetObjectiveText())
  if objective and objective ~= "" then
    text = text .. L" Hedef: " .. clean(objective)
  end
  -- Ödül seçenekleri (yazılan soru da görsün); öneriden sorulunca zaten eklenmiş olarak gelir.
  if not (type(Feat.extra) == "string" and Feat.extra:find(L"Görev ödülü seçenekleri (yalnız birini alabilirsin):", 1, true)) then
    local choices = Feat.rewardText and safe(Feat.rewardText)
    if choices then
      text = text .. " " .. choices
    end
  end
  return text
end

-- Görev defterindeki bir görevin uzun metni.
local function questDescription(questID)
  local desc, obj
  if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
    local index = C_QuestLog.GetLogIndexForQuestID(questID)
    if index and GetQuestLogQuestText then
      desc, obj = GetQuestLogQuestText(index)
      if (not desc or desc == "") and C_QuestLog.SetSelectedQuest then
        local before = C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
        C_QuestLog.SetSelectedQuest(questID)
        desc, obj = GetQuestLogQuestText()
        if before and before ~= 0 then
          C_QuestLog.SetSelectedQuest(before)
        end
      end
    end
  elseif GetQuestLogIndexByID and SelectQuestLogEntry and GetQuestLogQuestText then
    local index = GetQuestLogIndexByID(questID)
    if index and index > 0 then
      local before = GetQuestLogSelection and GetQuestLogSelection()
      SelectQuestLogEntry(index)
      desc, obj = GetQuestLogQuestText()
      if before and before > 0 then
        SelectQuestLogEntry(before)
      end
    end
  end
  return plain(desc), plain(obj)
end

-- Eşya ipucunun satırları. kind "link": a = eşya linki; kind "inv": a = birim, b = yuva.
-- max: en fazla satır (varsayılan 14; Feat.itemStats set bonusları için daha çok ister).
local scanTip
local function tooltipLines(kind, a, b, max)
  local lines = {}
  max = tonumber(max) or 14
  local function add(l, r)
    l, r = plain(l), plain(r)
    if type(l) == "string" and l ~= "" and #lines < max then
      lines[#lines + 1] = clean(l .. ((type(r) == "string" and r ~= "") and ("  " .. r) or ""))
    end
  end
  local data
  if C_TooltipInfo then
    if kind == "link" and C_TooltipInfo.GetHyperlink then
      data = C_TooltipInfo.GetHyperlink(a)
    elseif kind == "inv" and C_TooltipInfo.GetInventoryItem then
      data = C_TooltipInfo.GetInventoryItem(a, b)
    end
  end
  if data and data.lines then
    for _, line in ipairs(data.lines) do
      add(line.leftText, line.rightText)
    end
    return lines
  end
  if not scanTip then
    scanTip = CreateFrame("GameTooltip", "ClaudeChatScanTip", nil, "GameTooltipTemplate")
  end
  scanTip:SetOwner(UIParent, "ANCHOR_NONE")
  scanTip:ClearLines()
  if kind == "link" then
    scanTip:SetHyperlink(a)
  else
    scanTip:SetInventoryItem(a, b)
  end
  for i = 1, scanTip:NumLines() do
    local left, right = _G["ClaudeChatScanTipTextLeft" .. i], _G["ClaudeChatScanTipTextRight" .. i]
    add(left and left:GetText(), right and right:IsShown() and right:GetText())
  end
  scanTip:Hide()
  return lines
end

-- Eşyanın işe yarar statları tek satırda (Claude yükseltmeyi gerçek değerlerle kıyaslasın): zırh,
-- statlar, silah hasarı, hızı ve DPS, Equip:/Use:/Chance on hit:, set adı ve bonusları, giyilide
-- dayanıklılık. Atılanlar: ad, yuva/tür satırı, bağlanma, Unique, eşya ve gereken seviye (ayrıca
-- gidiyor), satış fiyatı, "<Made by ...>" gibi <...> satırları, tırnaklı süs metni, set'in eşya
-- adları, oyuncuyu engellemeyen sınıf/ırk kısıtı. Süzgeç oyunun kendi yazılarıyla (ITEM_SOULBOUND...,
-- yoksa Feat.STATS_TEXT'teki İngilizcesi): WoWTR o yazıları çevirirse çevirisi aranır.
-- max: harf sınırı (varsayılan Feat.STATS_MAX); useOnly: yalnız "Use:" satırları (tüketilebilir).
-- Dönüş: metin (okunacak bir şey yoksa nil), satır sayısı.
Feat.STATS_MAX = 220
Feat.STATS_TEXT = {
  ITEM_SOULBOUND = "Soulbound", ITEM_BIND_ON_PICKUP = "Binds when picked up", ITEM_BIND_ON_EQUIP = "Binds when equipped",
  ITEM_BIND_ON_USE = "Binds when used", ITEM_BIND_QUEST = "Quest Item", ITEM_BIND_TO_ACCOUNT = "Binds to account",
  ITEM_ACCOUNTBOUND = "Account Bound", ITEM_BNETACCOUNTBOUND = "Blizzard Account Bound",
  ITEM_UNIQUE = "Unique", ITEM_UNIQUE_EQUIPPABLE = "Unique-Equipped", ITEM_UNIQUE_MULTIPLE = "Unique (%d)",
  ITEM_LEVEL = "Item Level %d", ITEM_MIN_LEVEL = "Requires Level %d", ITEM_CONJURED = "Conjured Item",
  ITEM_CREATED_BY = "<Made by %s>", SELL_PRICE = "Sell Price", ITEM_CLASSES_ALLOWED = "Classes: %s",
  ITEM_RACES_ALLOWED = "Races: %s", DURABILITY_TEMPLATE = "Durability %d / %d", ITEM_SET_NAME = "%s (%d/%d)",
  ITEM_SET_BONUS = "Set: %s", ITEM_SET_BONUS_GRAY = "(%d) Set: %s", ITEM_SPELL_TRIGGER_ONUSE = "Use:",
}
Feat.STATS_DROP = { "ITEM_SOULBOUND", "ITEM_BIND_ON_PICKUP", "ITEM_BIND_ON_EQUIP", "ITEM_BIND_ON_USE", "ITEM_BIND_QUEST",
  "ITEM_BIND_TO_ACCOUNT", "ITEM_ACCOUNTBOUND", "ITEM_BNETACCOUNTBOUND", "ITEM_UNIQUE", "ITEM_UNIQUE_EQUIPPABLE",
  "ITEM_UNIQUE_MULTIPLE", "ITEM_LEVEL", "ITEM_MIN_LEVEL", "ITEM_CONJURED", "ITEM_CREATED_BY" }

-- Oyunun biçim yazısından (ör. "Requires Level %d") Lua deseni: %d/%s yakalanır, gerisi harfiyen.
-- prefix: yalnız baştan eşleşsin (satırın sonu serbest).
function Feat.statsPattern(name, prefix)
  local fmt = plain(_G[name])
  if type(fmt) ~= "string" or fmt == "" then
    fmt = Feat.STATS_TEXT[name]
  end
  if type(fmt) ~= "string" or fmt == "" then
    return nil
  end
  fmt = clean(fmt):gsub("%%%d*%$?[%d%.]*[dsf]", "~ARG~")
  fmt = fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
  fmt = fmt:gsub("~ARG~", "(.-)")
  return "^" .. fmt .. (prefix and "" or "$")
end

-- sets: verilirse (gearText) adı sets'te true olan set'in bloğu (set adı, eşya adları, bonuslar)
-- atılır; aynı set'in her parçası aynı bonus metnini taşımasın. Üçüncü dönüş: bloğu kalan set'in adı.
function Feat.itemStats(kind, a, b, max, useOnly, sets)
  local lines = safe(tooltipLines, kind, a, b, 30)
  if type(lines) ~= "table" or #lines < 2 then
    return nil
  end
  local P = Feat.statsPattern
  local drop = {}
  for _, name in ipairs(Feat.STATS_DROP) do
    drop[#drop + 1] = P(name)
  end
  drop[#drop + 1] = P("SELL_PRICE", true)
  -- Yuva/tür satırı ("Chest  Leather", "Ranged  Bow"): sol yarısı oyunun yuva adı.
  local slotNames = {}
  for equipLoc in pairs(INV_SLOTS) do
    slotNames[#slotNames + 1] = equipLoc
  end
  for _, equipLoc in ipairs({ "INVTYPE_BODY", "INVTYPE_TABARD", "INVTYPE_BAG", "INVTYPE_QUIVER", "INVTYPE_AMMO" }) do
    slotNames[#slotNames + 1] = equipLoc
  end
  local isSlot = {}
  for _, equipLoc in ipairs(slotNames) do
    local n = plain(_G[equipLoc])
    if type(n) == "string" and n ~= "" then
      isSlot[n] = true
    end
  end
  local myClass, myRace = plain(Feat.api("UnitClass", "player")), plain(Feat.api("UnitRace", "player"))
  local durP, setP, useP = P("DURABILITY_TEMPLATE"), P("ITEM_SET_NAME"), P("ITEM_SPELL_TRIGGER_ONUSE", true)
  local bonusP, grayP = P("ITEM_SET_BONUS", true), P("ITEM_SET_BONUS_GRAY", true)
  local classP, raceP = P("ITEM_CLASSES_ALLOWED"), P("ITEM_RACES_ALLOWED")
  local out, inSet, bonusSeen, dropSet, setName = {}, false, false, false, nil
  for i = 2, #lines do -- 1. satır eşyanın adı
    local raw = lines[i]
    local line = strtrim((raw:gsub("   *", ", ")))
    local left = strtrim(raw:match("^(.-)  ") or raw)
    local isBonus = (bonusP and line:find(bonusP)) or (grayP and line:find(grayP))
    local skip = line == ""
    if not skip and inSet then
      if isBonus then
        bonusSeen = true
        line = utf8sub(line, 90)
        skip = dropSet -- set bu satırda daha önce yazıldı
      elseif not bonusSeen then
        skip = true -- set'in eşya adları
      else
        inSet, dropSet = false, false
      end
    end
    if not skip and not isBonus then
      if line:sub(1, 1) == "\"" or line:find("^\226\128\156") or line:find("^<.*>$") or isSlot[left] then
        skip = true -- süs metni (tırnaklı), <Made by ...>, <Right Click to Read>, yuva/tür
      else
        for _, p in ipairs(drop) do
          if line:find(p) then
            skip = true
            break
          end
        end
      end
    end
    if not skip and not isBonus then
      local classes = classP and line:match(classP)
      local races = raceP and line:match(raceP)
      local cur, most
      if durP then
        cur, most = line:match(durP)
      end
      if classes then
        skip = myClass ~= nil and classes:find(myClass, 1, true) ~= nil
      elseif races then
        skip = myRace ~= nil and races:find(myRace, 1, true) ~= nil
      elseif tonumber(cur) and tonumber(most) then
        -- Linkin ipucu en yüksek değeri gösterir (çantadaki eşyanın gerçeği değil): yalnız giyilide.
        skip = kind ~= "inv"
        line = string.format(L"Dayanıklılık %d/%d", tonumber(cur), tonumber(most))
      elseif setP and line:find(setP) then
        inSet, bonusSeen = true, false
        local name = line:match(setP)
        if type(sets) == "table" and name and sets[name] then
          skip, dropSet = true, true
        else
          setName = name
        end
      end
    end
    if not skip and useOnly and not (useP and line:find(useP)) then
      skip = true
    end
    if not skip then
      out[#out + 1] = line
    end
  end
  if #out == 0 then
    return nil, 0
  end
  return utf8sub(table.concat(out, " / "), tonumber(max) or Feat.STATS_MAX), #out, setName
end

-- label: satırın başı (varsayılan "EKLENEN EŞYA: "; görev ödülünde "SEÇENEK n: ").
local function itemText(itemString, label)
  local name, _, _, _, _, _, _, _, equipLoc = GetItemInfoAny(itemString)
  local lines = safe(tooltipLines, "link", itemString) or {}
  local text = (label or L"EKLENEN EŞYA: ") .. (name or itemString)
  if #lines > 0 then
    text = text .. " | " .. table.concat(lines, " / ")
  end
  for _, slot in ipairs((equipLoc and INV_SLOTS[equipLoc]) or {}) do
    local label = SLOT_NAMES[slot] and L(SLOT_NAMES[slot]) or tostring(slot)
    if GetInventoryItemLink("player", slot) then
      local current = safe(tooltipLines, "inv", "player", slot) or {}
      text = text .. string.format(L" >> ŞU AN GİYİLİ (%s): ", label) .. table.concat(current, " / ")
    else
      text = text .. string.format(L" >> ŞU AN GİYİLİ (%s): boş", label)
    end
  end
  return text
end

-- Görev ödülü seçenekleri (teslim penceresinde birden fazla ödül varsa): her seçenek,
-- o yuvada şu an giyilenle birlikte. Yalnız okur; ödülü oyuncu seçer (GetQuestReward yok).
-- Döner: tek satır metin (iki seçenek yoksa nil); bir eşya henüz önbellekte değilse ikinci değer true.
function Feat.rewardText()
  local function call(fn, ...)
    if type(fn) ~= "function" then
      return nil
    end
    local function pass(ok, ...)
      if ok then
        return ...
      end
      return nil
    end
    return pass(pcall(fn, ...))
  end
  local n = tonumber(call(GetNumQuestChoices)) or 0
  if n <= 1 then
    return nil
  end
  local parts, missing = {}, false
  for i = 1, n do
    local label = string.format(L"SEÇENEK %d: ", i)
    local link = call(GetQuestItemLink, "choice", i)
    local name, _, _, _, usable = call(GetQuestItemInfo, "choice", i)
    local text
    if type(link) == "string" then
      local itemString = link:match("|H(item:[%-%d:]+)|h") or link
      if not (GetItemInfoAny and call(GetItemInfoAny, itemString)) then
        missing = true
      end
      text = safe(itemText, itemString, label)
    else
      missing = true
    end
    text = text or (label .. (plain(name) or "?"))
    if usable == false then
      text = text .. L" (bu karakter kullanamaz)"
    end
    parts[#parts + 1] = text
  end
  return clean(L"Görev ödülü seçenekleri (yalnız birini alabilirsin):" .. " " .. table.concat(parts, " ")), missing
end

-- Çantanın tamamı ("[Çanta]" yazan soruda): aynı eşyalar birleşir, her biri için
-- kalite, yuva/tür, eşya seviyesi, gereken seviye, görev eşyası mı, satış fiyatı.
local QUALITY_NAMES = { [0] = "gri/çöp", "beyaz", "yeşil", "mavi", "mor", "turuncu (efsanevi)", "artefakt", "yadigâr" }
local MAX_BAG_LINES = 120

local function coins(c)
  c = tonumber(c) or 0
  if c <= 0 then
    return nil
  end
  local parts = {}
  local g, s, b = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local en = Feat.lang() == "en" -- altın/gümüş/bakır: a g b; İngilizcede gold/silver/copper: g s c
  if g > 0 then
    parts[#parts + 1] = g .. (en and "g" or "a")
  end
  if s > 0 then
    parts[#parts + 1] = s .. (en and "s" or "g")
  end
  if b > 0 then
    parts[#parts + 1] = b .. (en and "c" or "b")
  end
  return table.concat(parts, " ")
end
Feat.coins = coins -- for code outside this block (money goals)

-- Bir çanta yuvası: link, adet, kalite, eşya id (yeni ve eski API).
local function bagSlot(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then
      return info.hyperlink, info.stackCount, info.quality, info.itemID
    end
    return nil
  end
  if GetContainerItemInfo then
    local _, count, _, quality, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
    return link, count, quality, itemID
  end
end

-- Verilen çanta kimliklerindeki eşyalar (aynıları birleşik). compact: yalnız "ad xN".
-- Dönüş: satırlar, eşya çeşidi sayısı.
Feat.BAG_STATS_MAX = 160
Feat.BAG_STATS_TOTAL = 6000
function Feat.containers(bagIDs, compact)
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  if not getSlots then
    return {}, 0
  end
  local items, order = {}, {}
  for _, bag in ipairs(bagIDs) do
    for slot = 1, (getSlots(bag) or 0) do
      local link, count, quality, itemID = bagSlot(bag, slot)
      if link then
        local key = itemID or link
        if items[key] then
          items[key].count = items[key].count + (count or 1)
        else
          items[key] = { link = link, count = count or 1, quality = quality }
          order[#order + 1] = items[key]
        end
      end
    end
  end
  local lines = {}
  -- Statlar (yalnız tam listede, canlı okunur; DB.inv'e giden kısa liste statsız): giyilebilenin
  -- statları, tüketilebilirin (sınıf 0) "Use:" satırı; eşya başına Feat.BAG_STATS_MAX, toplam
  -- Feat.BAG_STATS_TOTAL harf.
  local statsLeft = Feat.bagStatsLeft or Feat.BAG_STATS_TOTAL -- buildContext içinde paylaşılan bütçe
  for i = 1, math.min(#order, MAX_BAG_LINES) do
    local it = order[i]
    local name, _, quality, ilvl, reqLevel, _, subType, _, equipLoc, _, sellPrice, classID = GetItemInfoAny(it.link)
    if compact then
      lines[#lines + 1] = (name or it.link:match("%[(.-)%]") or "?") .. (it.count > 1 and (" x" .. it.count) or "")
    else
      local bits = {}
      local q = quality or it.quality
      if q and QUALITY_NAMES[q] then
        bits[#bits + 1] = L(QUALITY_NAMES[q])
      end
      local equip = equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE"
      local stats
      if (equip or classID == 0) and statsLeft > 0 then
        stats = safe(Feat.itemStats, "link", it.link, nil, Feat.BAG_STATS_MAX, not equip)
        statsLeft = statsLeft - (stats and #stats or 0)
      end
      if equip then
        local slots = INV_SLOTS[equipLoc]
        local where = (slots and SLOT_NAMES[slots[1]] and L(SLOT_NAMES[slots[1]])) or plain(_G[equipLoc]) or equipLoc
        bits[#bits + 1] = where .. ((subType and subType ~= "") and (" " .. subType) or "") .. (ilvl and (", ilvl " .. ilvl) or "")
      end
      if reqLevel and reqLevel > 1 then
        bits[#bits + 1] = L"gereken seviye " .. reqLevel
      end
      if classID == 12 then
        bits[#bits + 1] = L"görev eşyası"
      end
      local price = coins(sellPrice)
      if price then
        bits[#bits + 1] = L"satış " .. price
      elseif sellPrice == 0 then
        bits[#bits + 1] = L"satılamaz"
      end
      lines[#lines + 1] = "- " .. (name or it.link:match("%[(.-)%]") or "?") .. (it.count > 1 and (" x" .. it.count) or "")
        .. (#bits > 0 and (" (" .. table.concat(bits, ", ") .. ")") or "") .. (stats and (": " .. stats) or "")
    end
  end
  if #order > MAX_BAG_LINES then
    lines[#lines + 1] = string.format(L"... ve %d çeşit eşya daha", #order - MAX_BAG_LINES)
  end
  if Feat.bagStatsLeft and not compact then
    Feat.bagStatsLeft = math.max(0, statsLeft)
  end
  return lines, #order
end

-- Sırt çantaları: 0 (sırt) ve takılı çantalar.
function Feat.bagIDs()
  local ids = {}
  for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
    ids[#ids + 1] = bag
  end
  return ids
end

local function fullBagText()
  local lines, kinds = Feat.containers(Feat.bagIDs())
  if kinds == 0 then
    return L"ÇANTA (tamamı): boş"
  end
  return string.format(L"ÇANTA (tamamı, %d çeşit eşya; %s; satış fiyatı tanesi için, a = altın, g = gümüş, b = bakır):\n%s",
    kinds, ((bagText() or ""):gsub("^[^:]+: ", "")), table.concat(lines, "\n"))
end

-- Auction house (WoW Forever has the modern C_AuctionHouse, not QueryAuctionItems). The addon only
-- reads what the player's own search in the Blizzard auction window shows: it never searches,
-- buys, bids or posts. (a) "[Müzayede]" in a question adds the open search's results (top
-- Feat.AH.limit(), with stats and what is worn in that slot); (b) an item link in a question gets
-- its auction price when the window is open (or the last price seen); (c) every browse result
-- seen is remembered per realm (lowest price, when), and "[Çanta]" questions get the remembered
-- prices of bag items, for "vendor or auction?". Every API is called through pcall; missing
-- ones give nothing. Events: Feat.AH.start (from Feat.start).
Feat.AH = { MAX = 20, STATS_MAX = 160, KEEP = 300, OLD = 7 * 24 * 3600, LIMITS = { 20, 50, 100, 200 } }

-- How many results go (Settings > Auction results; DB.ahMax, default MAX).
function Feat.AH.limit()
  local n = tonumber(DB.ahMax)
  for _, v in ipairs(Feat.AH.LIMITS) do
    if v == n then
      return n
    end
  end
  return Feat.AH.MAX
end

function Feat.AH.call(name, ...)
  local api = C_AuctionHouse
  local fn = type(api) == "table" and api[name]
  if type(fn) ~= "function" then
    return nil
  end
  local function pass(ok, ...)
    if ok then
      return ...
    end
    return nil
  end
  return pass(pcall(fn, ...))
end

-- The open search's results: GetBrowseResults, else GetNumBrowseResults + GetBrowseResultInfo.
function Feat.AH.results()
  local A = Feat.AH
  local list = A.call("GetBrowseResults")
  if type(list) ~= "table" then
    list = {}
    local n = tonumber(A.call("GetNumBrowseResults")) or 0
    for i = 1, math.min(n, 500) do
      local info = A.call("GetBrowseResultInfo", i)
      if type(info) == "table" then
        list[#list + 1] = info
      end
    end
  end
  local out = {}
  for _, info in ipairs(list) do
    local key = type(info) == "table" and info.itemKey
    local id = type(key) == "table" and tonumber(key.itemID)
    if id then
      out[#out + 1] = { id = id, key = key, ilvl = tonumber(key.itemLevel), price = tonumber(info.minPrice), qty = tonumber(info.totalQuantity),
        suffix = tonumber(key.itemSuffix) or 0 }
    end
  end
  return out
end

-- Name, quality, link and slot of a result (GetItemKeyInfo, else the item cache).
function Feat.AH.itemInfo(r)
  local k = Feat.AH.call("GetItemKeyInfo", r.key)
  local name, link, quality, _, _, _, _, _, equipLoc = GetItemInfoAny(r.id)
  if type(k) == "table" then
    -- Random suffix ("of the Monkey"): only the key's name carries it (checked in game, 2026-12-04).
    name = ((r.suffix or 0) > 0 and type(k.itemName) == "string" and k.itemName) or name or k.itemName
    quality = quality or k.quality
  end
  return name, link, quality, equipLoc
end

-- The real link of a result whose auctions the player opened (item search); a random-suffix
-- item's exact stats are only there. The browse list and its key tooltip have the base item's
-- stats only ("Items in this group may vary in stats").
function Feat.AH.searchLink(r)
  local A = Feat.AH
  if (tonumber(A.call("GetNumItemSearchResults", r.key)) or 0) < 1 then
    return nil
  end
  local info = A.call("GetItemSearchResultInfo", r.key, 1)
  local link = type(info) == "table" and info.itemLink
  return type(link) == "string" and link:find("item:", 1, true) and link or nil
end

-- (c) Remembers the lowest price of every browse result seen (per realm, at most KEEP items).
function Feat.AH.remember()
  local results = Feat.AH.results()
  if #results == 0 then
    return 0
  end
  DB.ahPrices = DB.ahPrices or {}
  local realm = (GetRealmName and GetRealmName()) or "?"
  local book = DB.ahPrices[realm] or {}
  DB.ahPrices[realm] = book
  local now, n = time(), 0
  for _, r in ipairs(results) do
    if r.price and r.price > 0 then
      book[r.id] = { p = r.price, q = r.qty, at = now }
      n = n + 1
    end
  end
  local ids = {}
  for id in pairs(book) do
    ids[#ids + 1] = id
  end
  if #ids > Feat.AH.KEEP then
    table.sort(ids, function(a, b)
      return (book[a].at or 0) < (book[b].at or 0)
    end)
    for i = 1, #ids - Feat.AH.KEEP do
      book[ids[i]] = nil
    end
  end
  return n
end

function Feat.AH.seen(id)
  local book = DB.ahPrices and DB.ahPrices[(GetRealmName and GetRealmName()) or "?"]
  return book and book[tonumber(id) or 0]
end

-- (a) "[Müzayede]": the open search's results with stats, and the worn item of each slot once.
function Feat.AH.browseText()
  local A = Feat.AH
  if type(C_AuctionHouse) ~= "table" then
    return L"MÜZAYEDE: bu oyun sürümünde müzayede bilgisi addon'lara açık değil."
  end
  if not A.open then
    return L"MÜZAYEDE: müzayede penceresi açık değil (sonuçlar yalnız pencere açıkken, oyuncunun yaptığı aramadan okunur)."
  end
  local results = A.results()
  if #results == 0 then
    return L"MÜZAYEDE: açık bir arama sonucu yok (oyuncu müzayede penceresinde henüz arama yapmamış ya da sonuç boş)."
  end
  local lines, slots, baseOnly = {}, {}, false
  for i = 1, math.min(#results, A.limit()) do
    local r = results[i]
    local name, _, quality, equipLoc = A.itemInfo(r)
    local exact = r.suffix > 0 and safe(A.searchLink, r)
    local stats = safe(Feat.itemStats, "link", exact or ("item:" .. r.id))
    local q = QUALITY_NAMES[quality or -1]
    local line = string.format(L"%d. %s (%s%s): en ucuz %s, %s adet", i, name or ("item " .. r.id),
      r.ilvl and r.ilvl > 0 and ("ilvl " .. r.ilvl) or "?", q and (", " .. L(q)) or "", coins(r.price) or "?", tostring(r.qty or "?"))
    if r.suffix > 0 and not exact then
      line = line .. L" [ek statları yok, yalnız temel eşya]"
      baseOnly = true
    end
    if stats and stats ~= "" then
      line = line .. " | " .. utf8sub(stats, A.STATS_MAX)
    end
    lines[#lines + 1] = line
    for _, slot in ipairs((equipLoc and INV_SLOTS[equipLoc]) or {}) do
      slots[slot] = true
    end
  end
  local worn = {}
  for slot = 1, 19 do
    if slots[slot] then
      local label = SLOT_NAMES[slot] and L(SLOT_NAMES[slot]) or tostring(slot)
      local link = GetInventoryItemLink("player", slot)
      local stats = link and safe(Feat.itemStats, "inv", "player", slot)
      worn[#worn + 1] = string.format(L"ŞU AN GİYİLİ (%s): %s", label,
        link and ((link:match("%[(.-)%]") or "?") .. (stats and (" | " .. utf8sub(stats, A.STATS_MAX)) or "")) or L"boş")
    end
  end
  local money = GetMoney and coins(GetMoney()) or nil
  local head = string.format(L"MÜZAYEDE (oyuncunun açık aramasının sonuçları, ilk %d / %d; fiyat en ucuz tanesinin; paran %s; addon satın alamaz, oyuncu kendisi alır):",
    #lines, #results, money or "0")
  if baseOnly then
    head = head .. "\n" .. L"Adı \"of the ...\" / \"of ...\" ile biten eşyalar rastgele ekli: ekin statları (ör. of the Monkey: Agility + Stamina) bu listede yok, gösterilen yalnız temel eşyanınki; ekin değeri eşya seviyesiyle artar. Oyuncu eşyaya tıklayıp ilanlarını açarsa kesin statları okunur."
  end
  return head .. "\n" .. table.concat(lines, "\n") .. (#worn > 0 and ("\n" .. table.concat(worn, "\n")) or "")
end

-- (b) An item link in a question: its auction price from the open search, else the last seen.
function Feat.AH.priceNote(itemString)
  local id = tonumber(tostring(itemString or ""):match("item:(%d+)"))
  if not id then
    return nil
  end
  if Feat.AH.open then
    for _, r in ipairs(Feat.AH.results()) do
      if r.id == id and r.price then
        return string.format(L" | MÜZAYEDE (açık arama): en ucuz %s, %s adet", coins(r.price) or "?", tostring(r.qty or "?"))
      end
    end
  end
  local s = Feat.AH.seen(id)
  if s and s.p then
    return string.format(L" | MÜZAYEDE: en son %s tarihinde en ucuz %s görüldü", date("%d.%m", s.at or 0), coins(s.p) or "?")
  end
  return nil
end

-- (c) "[Çanta]": the remembered auction prices of the bag items (for "vendor or auction?").
function Feat.AH.bagMemory()
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  if not getSlots or not DB.ahPrices then
    return nil
  end
  local parts, done = {}, {}
  for _, bag in ipairs(Feat.bagIDs()) do
    for slot = 1, (getSlots(bag) or 0) do
      local link, _, _, itemID = bagSlot(bag, slot)
      itemID = itemID or (link and tonumber(link:match("item:(%d+)")))
      local s = itemID and not done[itemID] and Feat.AH.seen(itemID)
      if s and s.p and time() - (s.at or 0) <= Feat.AH.OLD then
        done[itemID] = true
        parts[#parts + 1] = string.format("%s %s (%s)", link and link:match("%[(.-)%]") or ("item " .. itemID), coins(s.p) or "?", date("%d.%m", s.at or 0))
      end
    end
  end
  if #parts == 0 then
    return nil
  end
  return L"MÜZAYEDE FİYAT HAFIZASI (çantadaki eşyalardan oyuncunun müzayede aramalarında görülen en ucuz fiyat, tanesi; son 7 gün; satıcıya satış fiyatıyla kıyasla, müzayedenin kesintisini unutma): "
    .. table.concat(parts, ", ")
end

-- The auction window is open with search results: every question gets them, no token needed.
function Feat.AH.showing()
  return Feat.AH.open and #Feat.AH.results() > 0 or false
end

function Feat.AH.onEvent(event)
  local A = Feat.AH
  if event == "AUCTION_HOUSE_SHOW" then
    A.open = true
  elseif event == "AUCTION_HOUSE_CLOSED" then
    A.open = nil
  else
    Feat.later("ah", 0.5, A.remember) -- browse results updated / added: remember the prices
  end
end

function Feat.AH.start()
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
    "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event)
    safe(Feat.AH.onEvent, event)
  end)
end

-- Pet durumu: tür, seviye, mutluluk, sadakat, eğitim puanı, deneyim, yediği yemek türleri ve
-- (yemek türü varsa, yani avcı pet'iyse) çantadaki olası yiyecekler. Claude besleme önerisini
-- pet'in yemek türüne göre yapar, isterse "/cast Feed Pet" + "/use <yemek>" makrosu yazar; makroya
-- oyuncu basar. Pet yoksa nil. Her API ayrı korunur: bazıları yalnız Classic'te var.
-- Oyun işlevini adıyla bulur: önce global, yoksa C_PetInfo'da (WoW Forever pet işlevlerini oraya
-- taşıdı: C_PetInfo.GetPetHappiness, GetPetLoyalty, GetPetTrainingPoints, GetPetFoodTypes, CanPetEatItem).
function Feat.apiFn(name)
  local fn = _G[name]
  if type(fn) ~= "function" and type(C_PetInfo) == "table" then
    fn = C_PetInfo[name]
  end
  return fn
end

function Feat.petText()
  local function call(name, ...)
    local fn = Feat.apiFn(name)
    if type(fn) ~= "function" then
      return nil
    end
    local ok, a, b, c = pcall(fn, ...)
    if ok then
      return a, b, c
    end
  end
  local hasUI = call("HasPetUI")
  if not call("UnitExists", "pet") or (type(HasPetUI) == "function" and not hasUI) then
    return nil
  end
  local parts = {}
  local name, family, level = call("UnitName", "pet"), call("UnitCreatureFamily", "pet"), call("UnitLevel", "pet")
  local head = L"Pet: " .. (type(name) == "string" and name or "?")
  if type(family) == "string" and family ~= "" then
    head = head .. " (" .. family .. ")"
  end
  if type(level) == "number" and level > 0 then
    head = head .. string.format(L", seviye %d", level)
  end
  parts[1] = head
  local happy, damage = call("GetPetHappiness")
  local moods = { L"mutsuz", L"memnun", L"mutlu" }
  if type(happy) == "number" and moods[happy] then
    parts[#parts + 1] = type(damage) == "number" and string.format(L"mutluluk: %s (hasar %%%d)", moods[happy], damage)
      or (L"mutluluk: " .. moods[happy])
  end
  local loyalty, loyaltyName = call("GetPetLoyalty")
  if type(loyaltyName) == "string" and loyaltyName ~= "" and type(loyalty) == "number" then
    parts[#parts + 1] = string.format(L"sadakat: %s (%d)", loyaltyName, loyalty)
  elseif type(loyalty) == "string" and loyalty ~= "" then
    parts[#parts + 1] = L"sadakat: " .. loyalty
  elseif type(loyalty) == "number" then
    parts[#parts + 1] = string.format(L"sadakat seviyesi: %d", loyalty)
  end
  local total, spent = call("GetPetTrainingPoints")
  if type(total) == "number" then
    parts[#parts + 1] = string.format(L"eğitim puanı: %d boş / %d", total - (tonumber(spent) or 0), total)
  end
  local xp, nextXP = call("GetPetExperience")
  if type(xp) == "number" and type(nextXP) == "number" and nextXP > 0 then
    parts[#parts + 1] = string.format(L"deneyim: %d/%d", xp, nextXP)
  end
  -- Pet'in can, zırh ve saldırı gücü.
  local health = call("UnitHealthMax", "pet")
  if type(health) == "number" and health > 0 then
    parts[#parts + 1] = string.format(L"can %d", health)
  end
  local baseArmor, effectiveArmor = call("UnitArmor", "pet")
  local armor = type(effectiveArmor) == "number" and effectiveArmor or baseArmor
  if type(armor) == "number" and armor > 0 then
    parts[#parts + 1] = string.format(L"zırh %d", armor)
  end
  local apBase, apPos, apNeg = call("UnitAttackPower", "pet")
  if type(apBase) == "number" then
    parts[#parts + 1] = string.format(L"saldırı gücü %d", apBase + (tonumber(apPos) or 0) + (tonumber(apNeg) or 0))
  end
  local diet = {}
  -- Feat.api bütün dönüş değerlerini geçirir (call üçte keser; ayı/domuz 6 tür yer). C_PetInfo
  -- sürümü tek tablo döndürebilir.
  local foodTypes = { Feat.api("GetPetFoodTypes") }
  if type(foodTypes[1]) == "table" then
    foodTypes = foodTypes[1]
  end
  for _, food in ipairs(foodTypes) do
    if type(food) == "string" and food ~= "" then
      diet[#diet + 1] = food
    end
  end
  if #diet > 0 then
    parts[#parts + 1] = L"yediği: " .. table.concat(diet, ", ")
    -- Eşyanın yemek türü API'de yok: tüketilebilir (0) ve ticaret eşyası (7, çiğ et/balık) adaylar, seçimi Claude yapar.
    -- Sınır (15) sıralamadan sonra uygulanır: yiyecek gibi duranlar önce, kumaş/ot/maden/iksir/bandaj sona.
    local seen, foods, rank, order = {}, {}, {}, {}
    local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
    for _, bag in ipairs(Feat.bagIDs()) do
      for slot = 1, (getSlots and tonumber(safe(getSlots, bag)) or 0) do
        local ok, link, count, _, itemID = pcall(bagSlot, bag, slot) -- safe() üç değerde keser
        if ok and link then
          local info = GetItemInfoAny and { pcall(GetItemInfoAny, link) } or {}
          local itemName, classID, subID = info[1] and info[2], info[1] and info[13] or nil, info[1] and info[14] or nil
          itemName = type(itemName) == "string" and itemName or link:match("%[(.-)%]")
          -- Forever: C_PetInfo.CanPetEatItem kesin söyler; yoksa (ya da cevap vermezse) eski tahmin.
          local eats = itemID and Feat.api("CanPetEatItem", itemID)
          if eats == false then
            itemName = nil
          elseif eats == true then
            classID, subID = 0, 5
          end
          if itemName and (classID == nil or classID == 0 or classID == 7) then
            if not seen[itemName] then
              seen[itemName] = 0
              foods[#foods + 1] = itemName
              rank[itemName], order[itemName] = Feat.foodRank(classID, subID, link), #foods
            end
            seen[itemName] = seen[itemName] + (count or 1)
          end
        end
      end
    end
    table.sort(foods, function(a, b)
      if rank[a] ~= rank[b] then
        return rank[a] < rank[b]
      end
      return order[a] < order[b]
    end)
    local list = {}
    for i = 1, math.min(#foods, 15) do
      list[i] = foods[i] .. (seen[foods[i]] > 1 and (" x" .. seen[foods[i]]) or "")
    end
    parts[#parts + 1] = L"çantadaki olası yiyecekler: " .. (#list > 0 and table.concat(list, ", ") or L"yok")
  end
  return table.concat(parts, "; ")
end

-- Çantadaki aday yiyeceğin sırası (küçük önce). Classic Era verisinde çoğu tüketilebilir ve ticaret
-- eşyası alt sınıf 0'da (kumaş, ot, maden, çiğ et aynı yerde): ad ve eşyanın büyüsü de bakılır.
Feat.FOOD_WORDS = { "meat", "fish", "flank", "steak", "haunch", "snout", "leg", "wing", "chop", "raw ",
  "bread", "cheese", "apple", "melon", "mushroom", "jerky", "egg", "clam" }
Feat.NOT_FOOD_SUB = { [0] = { [1] = true, [2] = true, [3] = true, [4] = true, [6] = true, [7] = true },
  [7] = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [7] = true, [9] = true,
    [10] = true, [12] = true } }

function Feat.foodRank(classID, subID, link)
  local name = type(link) == "string" and (link:match("%[(.-)%]") or link):lower() or ""
  if (classID == 0 and subID == 5) or (classID == 7 and subID == 8) then
    return 1
  end
  local notFood = Feat.NOT_FOOD_SUB[classID or -1]
  if notFood and notFood[subID or -1] then
    return 5
  end
  for _, w in ipairs(Feat.FOOD_WORDS) do
    if name:find(w, 1, true) then
      return 1
    end
  end
  if classID == 0 then
    local spell = Feat.api("GetItemSpell", link)
    if not spell and C_Item and type(C_Item.GetItemSpell) == "function" then
      local ok, s = pcall(C_Item.GetItemSpell, link)
      spell = ok and s or nil
    end
    if type(spell) == "string" then
      -- 433: "Food" (yerelleştirilmiş adı). İçecek ve iksirin büyüsü başka.
      local food = Feat.api("GetSpellInfo", 433)
      return (food and spell == food) and 1 or 2
    end
    return 3
  end
  return classID == nil and 3 or 4
end

-- Eğitmen listesi: sınıf ya da meslek eğitmeninin penceresi açıkken alınabilecekler ve iki
-- seviye içinde alınabilecek olanlar, fiyatları ve oyuncunun parası (Beast Training'de pet'in
-- rütbeleri ve eğitim puanı). Yalnız okunur, hiçbir şey satın alınmaz ya da öğretilmez.
-- İkinci değer öneri şeridi için özet. API'ler _G'den, korumalı: bu istemcide yoksa nil.
-- A function inside a C_ namespace (nil when either is missing); all values, or nil on error.
function Feat.apiIn(space, name, ...)
  local t = _G[space]
  local fn = type(t) == "table" and t[name]
  if type(fn) ~= "function" then
    return nil
  end
  local function pass(ok, ...)
    if ok then
      return ...
    end
    return nil
  end
  return pass(pcall(fn, ...))
end

function Feat.api(name, ...)
  local fn = _G[name]
  if type(fn) ~= "function" and type(C_PetInfo) == "table" then
    fn = C_PetInfo[name] -- WoW Forever'ın pet işlevleri (Feat.apiFn ile aynı)
  end
  if type(fn) ~= "function" then
    return nil
  end
  local function pass(ok, ...)
    if ok then
      return ...
    end
  end
  return pass(pcall(fn, ...))
end

Feat.TRAINER_MAX = 40 -- satır

-- Is the open trainer window the hunter's pet trainer? WoW Forever has no Craft (Beast Training)
-- window; there pet training goes through the trainer window with training points (the game has
-- ClassTrainerFrameTrainingPointsLabel). Checked in order: C_Trainer.GetTrainerType naming a pet
-- trainer, the training points label shown, or (for a hunter) a service with a training point
-- cost (GetTrainerServiceCost's 2nd value). None of this is confirmed in game yet: /ai test says
-- what it saw.
function Feat.isPetTrainer(n)
  local kind = Feat.apiIn("C_Trainer", "GetTrainerType")
  if type(kind) == "string" then
    return kind:lower():find("pet", 1, true) ~= nil, "GetTrainerType " .. kind
  end
  local _, class = Feat.api("UnitClass", "player")
  if class == "HUNTER" then
    for i = 1, math.min(tonumber(n) or 0, 60) do
      local _, tp = Feat.api("GetTrainerServiceCost", i)
      if (tonumber(tp) or 0) > 0 then
        return true, "GetTrainerServiceCost"
      end
    end
  end
  -- The training points label alone says nothing: in WoW Forever it is shown at the hunter's class
  -- trainer too (checked in game, 2026-12-02; GetTrainerType was 0 there, one money cost per
  -- service). Only without a trainer NPC (Beast Training opened from the spellbook) does it count.
  local label = _G.ClassTrainerFrameTrainingPointsLabel
  if type(label) == "table" and type(label.IsShown) == "function" and not Feat.api("UnitExists", "npc") then
    local ok, shown = pcall(label.IsShown, label)
    if ok and shown then
      return true, "TrainingPointsLabel"
    end
  end
  return false, kind ~= nil and ("GetTrainerType " .. tostring(kind)) or nil
end

function Feat.trainerText()
  local api = Feat.api
  local n = tonumber((api("GetNumTrainerServices"))) or 0
  if n <= 0 then
    return nil
  end
  local level = tonumber((api("UnitLevel", "player"))) or 0
  local profession = api("IsTradeskillTrainer") and true or false
  local pet, petHow = Feat.isPetTrainer(n)
  Feat.petTrainerHow = petHow -- /ai test
  pet = pet and not profession
  local avail, soon, count, total = {}, {}, 0, 0
  for i = 1, n do
    local r = { api("GetTrainerServiceInfo", i) }
    local name, rank, kind, level2 = r[1], r[2], r[3], nil
    if r[2] == "available" or r[2] == "unavailable" or r[2] == "used" then
      -- WoW Forever (checked in game, 2026-12-02): name, kind, icon, level, rank
      name, kind, rank, level2 = r[1], r[2], r[5], tonumber(r[4])
    end
    if type(name) == "string" and name ~= "" and (kind == "available" or kind == "unavailable") then
      local cost, tp = api("GetTrainerServiceCost", i)
      cost, tp = tonumber(cost) or 0, tonumber(tp) or 0
      local req = tonumber((api("GetTrainerServiceLevelReq", i))) or level2 or 0
      if kind == "available" or (req > 0 and req <= level + 2) then
        local row = name .. ((type(rank) == "string" and rank ~= "") and (" (" .. rank .. ")") or "") .. " "
          .. (coins(cost) or L"bedava") .. ((pet and tp > 0) and string.format(L", %d eğitim puanı", tp) or "")
        if req > 0 then
          row = row .. string.format(L", seviye %d", req)
        end
        local skill, skillLevel = api("GetTrainerServiceSkillReq", i)
        if profession and type(skill) == "string" and skill ~= "" and tonumber(skillLevel) then
          row = row .. ", " .. skill .. " " .. skillLevel
        end
        if kind == "available" then
          count, total = count + 1, total + cost
          avail[#avail + 1] = row
        else
          soon[#soon + 1] = row
        end
      end
    end
  end
  local money = tonumber((api("GetMoney"))) or 0
  local npc = api("UnitName", "npc")
  local rows, more = {}, 0
  for _, list in ipairs({ avail, soon }) do
    for _, row in ipairs(list) do
      if #rows < Feat.TRAINER_MAX then
        rows[#rows + 1] = row
      else
        more = more + 1
      end
    end
  end
  local free, totalTP
  if pet then
    local total, spent = api("GetPetTrainingPoints") -- C_PetInfo on Forever (Feat.apiFn)
    totalTP = tonumber(total)
    free = totalTP and (totalTP - (tonumber(spent) or 0)) or nil
  end
  local text = (pet and L"Pet eğitim listesi" or L"Eğitmen listesi") .. " ("
    .. (pet and L"pet eğitmeni" or profession and L"meslek eğitmeni" or L"sınıf eğitmeni")
    .. (type(npc) == "string" and npc ~= "" and (" " .. npc) or "") .. L", pencere açık"
    .. (free and string.format(L"; boş eğitim puanı %d / %d", free, totalTP) or "") .. "): "
    .. L"ALINABİLİR: " .. (#avail > 0 and table.concat(rows, "; ", 1, math.min(#avail, #rows)) or L"yok")
  if #rows > #avail then
    text = text .. string.format(L". %d. SEVİYEYE KADAR ALINAMAYANLAR: ", level + 2) .. table.concat(rows, "; ", #avail + 1, #rows)
  end
  if more > 0 then
    text = text .. string.format(L" (+%d satır daha)", more)
  end
  text = text .. string.format(L". Toplam %d alınabilir, hepsi %s; paran %s.", count, coins(total) or L"bedava", coins(money) or "0")
  -- Eğitmen penceresinin süzgeci satır gizler (GetNumTrainerServices yalnız görünenleri sayar).
  if type(_G.GetTrainerServiceTypeFilter) == "function" then
    for _, f in ipairs({ { "available", L" Pencerede 'alınabilir' süzgeci kapalı: liste eksik." },
      { "unavailable", L" Pencerede 'alınamaz' süzgeci kapalı: sonra alınacaklar görünmüyor." } }) do
      local on = api("GetTrainerServiceTypeFilter", f[1])
      if not on or on == 0 then
        text = text .. f[2]
      end
    end
  end
  return text, { count = count, cost = coins(total) or L"bedava", money = coins(money) or "0", profession = profession,
    pet = pet or nil, free = free }
end

-- Craft penceresi Beast Training mi? (Classic'te Enchanting de bu pencerede.) Yerelleştirilmiş
-- ad Beast Training büyüsünün (5149) adıyla karşılaştırılır.
function Feat.isBeastTraining()
  local name = Feat.api("GetCraftName") or Feat.api("GetCraftDisplaySkillLine")
  if type(name) ~= "string" or name == "" then
    return false
  end
  local bt = Feat.api("GetSpellInfo", 5149)
  return name == (type(bt) == "string" and bt ~= "" and bt or "Beast Training")
end

-- Beast Training listesi: GetCraftInfo -> ad, rütbe, tür ("used" = pet biliyor), _, _, eğitim
-- puanı, pet seviyesi.
function Feat.beastText()
  local api = Feat.api
  if not Feat.isBeastTraining() then
    return nil
  end
  local n = tonumber((api("GetNumCrafts"))) or 0
  if n <= 0 then
    return nil
  end
  local petLevel = tonumber((api("UnitLevel", "pet"))) or 0
  local totalTP, spentTP = api("GetPetTrainingPoints")
  totalTP = tonumber(totalTP) or 0
  local free = totalTP - (tonumber(spentTP) or 0)
  local learn, later, known, count, cheap = {}, {}, {}, 0, 0
  for i = 1, n do
    local name, rank, kind, _, _, tp, req = api("GetCraftInfo", i)
    if type(name) == "string" and name ~= "" and kind ~= "header" then
      local label = name .. ((type(rank) == "string" and rank ~= "") and (" (" .. rank .. ")") or "")
      tp, req = tonumber(tp) or 0, tonumber(req) or 0
      if kind == "used" then
        known[#known + 1] = label
      elseif req > petLevel then
        later[#later + 1] = label .. string.format(L" %d eğitim puanı, pet seviyesi %d", tp, req)
      else
        count = count + 1
        cheap = cheap + (tp <= free and 1 or 0)
        learn[#learn + 1] = label .. string.format(L" %d eğitim puanı", tp)
      end
    end
  end
  local parts, left = {}, Feat.TRAINER_MAX
  for _, g in ipairs({ { L"ÖĞRETİLEBİLİR: ", learn }, { L"PET SEVİYESİ YETMİYOR: ", later }, { L"PET BİLİYOR: ", known } }) do
    if #g[2] > 0 and left > 0 then
      local last = math.min(#g[2], left)
      left = left - last
      parts[#parts + 1] = g[1] .. table.concat(g[2], "; ", 1, last) .. (last < #g[2] and string.format(L" (+%d satır daha)", #g[2] - last) or "")
    end
  end
  local text = L"Pet eğitim listesi" .. " (Beast Training" .. L", pencere açık"
    .. string.format(L"; pet seviyesi %d, boş eğitim puanı %d / %d", petLevel, free, totalTP) .. "): "
    .. (#parts > 0 and table.concat(parts, ". ") or L"ÖĞRETİLEBİLİR: yok") .. "."
  return text, { count = count, affordable = cheap, free = free }
end

-- Eğitmen ya da Beast Training penceresi açıkken yazılan soruya da liste gider (öneriden
-- sorulduysa liste zaten Feat.extra'da: iki kez gitmez).
function Feat.trainerContext()
  local text
  if Feat.trainerOpen then
    text = Feat.trainerText()
  elseif Feat.craftOpen then
    text = Feat.beastText()
  end
  if not text or (type(Feat.extra) == "string"
      and (Feat.extra:find(L"Eğitmen listesi", 1, true) or Feat.extra:find(L"Pet eğitim listesi", 1, true))) then
    return nil
  end
  return text
end

-- Ulaşım: ocak yeri, ocak taşının bekleme süresi, dinlenme ve bilinen uçuş noktaları. Uçuş
-- noktaları yalnız uçuş haritası açıkken okunabilir (Feat.Travel.readTaxi, DB.taxi[karakter]):
-- liste son açılan haritanın tarihiyle gider, sonra "yeni uçuş noktası" mesajıyla açılanlar
-- ayrıca. Bilinen nokta hiç unutulmadığı için kıtalar birleşir. Yalnız okunur.
Feat.HEARTHSTONE, Feat.TAXI_MAX = 6948, 40

-- Ocak taşı: çantadaki sayısı (API yoksa nil) ve kalan bekleme saniyesi (0 = hazır, nil = okunamadı).
function Feat.hearthState()
  local id = Feat.HEARTHSTONE
  local count = Feat.api("GetItemCount", id)
  if type(count) ~= "number" and C_Item and type(C_Item.GetItemCount) == "function" then
    local ok, n = pcall(C_Item.GetItemCount, id)
    count = ok and n or nil
  end
  count = type(count) == "number" and count or nil
  local fns = { C_Container and C_Container.GetItemCooldown or false, C_Item and C_Item.GetItemCooldown or false,
    _G.GetItemCooldown or false }
  for i = 1, #fns do
    if type(fns[i]) == "function" then
      local ok, start, duration = pcall(fns[i], id)
      if ok and type(start) == "number" and type(duration) == "number" then
        if start <= 0 or duration <= 1.5 then -- 1.5: genel bekleme süresi, taşın kendi süresi değil
          return count, 0
        end
        local now = type(GetTime) == "function" and GetTime() or start
        return count, math.max(0, start + duration - now)
      end
    end
  end
  return count, nil
end

function Feat.hearthLine()
  local count, left = Feat.hearthState()
  if count == 0 then
    return L"ocak taşı çantada yok"
  elseif left and left >= 1 then
    return string.format(L"ocak taşı %d dk sonra hazır", math.ceil(left / 60))
  elseif left then
    return L"ocak taşı hazır"
  end
end

function Feat.travelText()
  local parts = {}
  local bind = plain(Feat.api("GetBindLocation"))
  bind = type(bind) == "string" and bind ~= "" and bind or nil
  local stone = Feat.hearthLine()
  if bind then
    parts[1] = L"ocak yeri " .. bind .. (stone and (", " .. stone) or "")
  elseif stone then
    parts[1] = stone
  end
  if Feat.api("IsResting") then
    parts[#parts + 1] = L"dinleniyor (han ya da şehir)"
  end
  local taxi = DB.taxi and DB.taxi[charKey()]
  local names = taxi and type(taxi.names) == "table" and taxi.names or {}
  if #names > 0 then
    local list = {}
    for i = 1, math.min(#names, Feat.TAXI_MAX) do
      list[i] = names[i]
    end
    parts[#parts + 1] = string.format(L"bilinen uçuş noktaları (%s tarihli uçuş haritasından; sonra açılanlar eksik olabilir): %s",
      date("%d.%m", taxi.at or 0), table.concat(list, " / "))
      .. (#names > #list and string.format(L" (+%d nokta daha)", #names - #list) or "")
  else
    parts[#parts + 1] = L"uçuş haritası henüz açılmadı: bilinen uçuş noktaları bilinmiyor (bir uçuş ustasıyla konuşunca öğrenilir)"
  end
  if taxi and type(taxi.new) == "table" and #taxi.new > 0 then
    parts[#parts + 1] = L"sonradan açılan uçuş noktaları: " .. table.concat(taxi.new, " / ")
  end
  return L"Ulaşım: " .. table.concat(parts, "; ")
end

-- Banka kapları: karakterin bankası ve (varsa) hesabın ortak bankası ayrı.
function Feat.bankIDs()
  local own, shared, seen = {}, {}, {}
  local function put(list, id)
    if type(id) == "number" and not seen[id] then
      seen[id] = true
      list[#list + 1] = id
    end
  end
  if Enum and type(Enum.BagIndex) == "table" then
    for name, id in pairs(Enum.BagIndex) do
      local l = tostring(name):lower()
      if l == "bank" or l == "reagentbank" or l:match("^bankbag_%d+$") or l:match("^characterbanktab_%d+$") then
        put(own, id)
      elseif l:match("^accountbanktab_%d+$") then
        put(shared, id)
      end
    end
  end
  if #own == 0 then -- eski API: -1 ana banka, sırt çantalarından sonrakiler banka çantaları
    put(own, BANK_CONTAINER or -1)
    local first = (NUM_BAG_SLOTS or 4) + 1
    for id = first, first + (NUM_BANKBAGSLOTS or 6) - 1 do
      put(own, id)
    end
  end
  table.sort(own)
  table.sort(shared)
  return own, shared
end

function Feat.slotCount(ids)
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  local n = 0
  for _, id in ipairs(ids) do
    n = n + ((getSlots and getSlots(id)) or 0)
  end
  return n
end

-- Karakter başına kayıt: DB.inv["Ad-Realm"] = { bags, bank, seviye, sınıf, para... }.
-- Banka yalnız açıkken okunabilir; kapalıyken son görülen hâli kullanılır.
function Feat.inv()
  DB.inv = DB.inv or {}
  local key = charKey()
  DB.inv[key] = DB.inv[key] or {}
  return DB.inv[key]
end

function Feat.saveBags()
  local inv = Feat.inv()
  inv.bags = (Feat.containers(Feat.bagIDs(), true))
  inv.at = time()
  inv.level = UnitLevel("player")
  inv.class = plain(UnitClass("player"))
  inv.money = GetMoney and GetMoney() or nil
  inv.zone = plain(GetRealZoneText())
end

function Feat.saveBank()
  if not Feat.bankOpen then
    return
  end
  local own, shared = Feat.bankIDs()
  if Feat.slotCount(own) > 0 then
    local inv = Feat.inv()
    inv.bank, inv.bankAt = (Feat.containers(own, true)), time()
  end
  if #shared > 0 and Feat.slotCount(shared) > 0 then
    DB.warband = { lines = (Feat.containers(shared, true)), at = time() }
  end
end

function Feat.bankText()
  local own, shared = Feat.bankIDs()
  local out = {}
  local inv = (DB.inv or {})[charKey()]
  if Feat.bankOpen then
    local lines, kinds = Feat.containers(own)
    out[#out + 1] = kinds == 0 and L"BANKA (şu an bankada): boş"
      or string.format(L"BANKA (şu an bankada, %d çeşit eşya; satış fiyatı tanesi için):\n%s", kinds, table.concat(lines, "\n"))
  elseif inv and inv.bank then
    out[#out + 1] = string.format(L"BANKA (son görülme %s; oyuncu bankayı açınca güncellenir):\n%s",
      date("%d.%m.%Y %H:%M", inv.bankAt or 0), #inv.bank > 0 and table.concat(inv.bank, "\n") or L"boş")
  else
    out[#out + 1] = L"BANKA: henüz görülmedi (oyuncu bankayı bir kez açınca addon kaydeder)."
  end
  if Feat.bankOpen and #shared > 0 and Feat.slotCount(shared) > 0 then
    local lines = Feat.containers(shared, true)
    out[#out + 1] = L"HESAP BANKASI (bütün karakterler ortak, şu an açık): " .. (#lines > 0 and table.concat(lines, ", ") or L"boş")
  elseif DB.warband and DB.warband.lines then
    out[#out + 1] = string.format(L"HESAP BANKASI (bütün karakterler ortak, son görülme %s): ", date("%d.%m.%Y", DB.warband.at or 0))
      .. (#DB.warband.lines > 0 and table.concat(DB.warband.lines, ", ") or L"boş")
  end
  return table.concat(out, "\n")
end

-- Bütün karakterlerin son görülen hâli (seviye, para, çanta ve banka kısaca).
function Feat.altsText()
  safe(Feat.saveBags) -- şu anki karakter taze olsun
  local me, all, keys = charKey(), DB.inv or {}, {}
  for key in pairs(all) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    return (all[a].at or 0) > (all[b].at or 0)
  end)
  local out = { L"KARAKTERLERİM (addon'un her karakterde son gördüğü; eşyalar kısaca, a = altın):" }
  local budget = 500 -- satır sınırı: soru çok uzamasın
  for _, key in ipairs(keys) do
    local inv = all[key]
    out[#out + 1] = string.format(L"== %s%s: seviye %s %s, para %s, son görülme %s%s", key, key == me and L" (şu anki karakter)" or "",
      tostring(inv.level or "?"), inv.class or "", coins(inv.money) or "0", inv.at and date("%d.%m.%Y", inv.at) or "?",
      inv.zone and (", " .. inv.zone) or "")
    for _, part in ipairs({ { L"Çanta", inv.bags }, { L"Banka", inv.bank, true } }) do
      local list = part[2]
      if list and #list > 0 and budget > 0 then
        local n = math.min(#list, budget, 80)
        out[#out + 1] = part[1] .. ": " .. table.concat(list, ", ", 1, n) .. (n < #list and (" ... (+" .. (#list - n) .. ")") or "")
        budget = budget - n
      elseif part[3] and not list then
        out[#out + 1] = L"Banka: henüz görülmedi"
      end
    end
  end
  if DB.warband and DB.warband.lines and #DB.warband.lines > 0 then
    out[#out + 1] = L"Hesap bankası (ortak): " .. table.concat(DB.warband.lines, ", ")
  end
  if #keys <= 1 then
    out[#out + 1] = L"(Başka karakter kaydı yok: addon her karakteri o karakterle oyuna girince kaydeder.)"
  end
  return table.concat(out, "\n")
end

-- Soruya eklenmiş görev ve eşyalar: Shift+tık linkleri ve "[Görev: ad]" yazıları.
local function attachedText(raw)
  local out, done = {}, {}
  local quests = questLog()
  local function addQuest(q)
    local key = q.id or q.title
    if done[key] then
      return
    end
    done[key] = true
    local line = string.format(L"EKLENEN GÖREV: [%s] %s", q.level or "?", q.title)
    if q.id then
      line = line .. " (id " .. q.id .. ")"
    end
    if q.done then
      line = line .. L" - teslime hazır"
    end
    if #q.objectives > 0 then
      line = line .. L" | Hedefler: " .. table.concat(q.objectives, ", ")
    end
    local desc, obj
    if q.id then
      desc, obj = safe(questDescription, q.id)
    end
    if obj and obj ~= "" then
      line = line .. L" | Görevin hedef metni: " .. clean(obj)
    end
    if desc and desc ~= "" then
      line = line .. L" | Görev metni: " .. utf8sub(clean(desc), 900)
    end
    out[#out + 1] = line
  end
  for id in raw:gmatch("|Hquest:(%d+)") do
    id = tonumber(id)
    local found
    for _, q in ipairs(quests) do
      if q.id == id then
        found = q
      end
    end
    if found then
      addQuest(found)
    elseif not done[id] then
      done[id] = true
      out[#out + 1] = string.format(L"EKLENEN GÖREV: id %d (görev defterinde değil)", id)
    end
  end
  raw = Feat.trTokens(raw)
  for title in raw:gmatch("%[Görev: (.-)%]") do
    for _, q in ipairs(quests) do
      if q.title == title then
        addQuest(q)
      end
    end
  end
  for itemString in raw:gmatch("|H(item:[%-%d:]+)|h") do
    if not done[itemString] then
      done[itemString] = true
      out[#out + 1] = itemText(itemString) .. (safe(Feat.AH.priceNote, itemString) or "") -- (b) auction price
    end
  end
  if raw:find("[Çanta]", 1, true) then
    out[#out + 1] = safe(fullBagText) or L"ÇANTA: okunamadı"
    out[#out + 1] = safe(Feat.AH.bagMemory) -- (c) remembered auction prices of bag items
    if DB.richContext == false then
      out[#out + 1] = safe(gearText, true) -- "giyebileceğim var mı?" için kıyas (ayrıntılı bilgi kapalıyken)
    end
  end
  if raw:find("[Banka]", 1, true) then
    out[#out + 1] = Feat.bankText and safe(Feat.bankText) or L"BANKA: okunamadı"
  end
  if raw:find("[Karakterlerim]", 1, true) then
    out[#out + 1] = Feat.altsText and safe(Feat.altsText) or L"KARAKTERLER: okunamadı"
  end
  -- (a) the open search's results: with the token, or by themselves while the window shows a search
  if raw:find("[Müzayede]", 1, true) or safe(Feat.AH.showing) then
    out[#out + 1] = safe(Feat.AH.browseText) or L"MÜZAYEDE: okunamadı"
  end
  return out
end

-- Son olaylar günlüğü (karakter başına): Claude "az önce ne yaptığını" bilsin.
local MAX_JOURNAL = 40
local JOURNAL_IN_CONTEXT = 12
local JOURNAL_MAX_AGE = 3 * 60 * 60

function charKey()
  return (UnitName("player") or "?") .. "-" .. ((GetRealmName and GetRealmName()) or "?")
end

function journal(text)
  DB.journal = DB.journal or {}
  local list = DB.journal
  list[#list + 1] = { t = time(), c = charKey(), e = text }
  while #list > MAX_JOURNAL do
    table.remove(list, 1)
  end
end

local function journalText()
  local now, key, lines = time(), charKey(), {}
  local list = DB.journal or {}
  for i = #list, 1, -1 do
    local j = list[i]
    if j.c == key and now - (j.t or 0) <= JOURNAL_MAX_AGE then
      table.insert(lines, 1, date("%H:%M", j.t) .. " " .. j.e)
      if #lines >= JOURNAL_IN_CONTEXT then
        break
      end
    end
  end
  if #lines == 0 then
    return nil
  end
  return string.format(L"Son olaylar (eskiden yeniye, saat %s): ", date("%H:%M")) .. table.concat(lines, "; ")
end

-- Her parça ayrı korunur: biri okunamazsa (ör. Midnight'ın gizli değerleri) diğerleri gider.
-- raw: sorunun linkleri temizlenmemiş hâli (eklenen görev/eşya için).
function buildContext(raw)
  local parts = {}
  Feat.bagStatsLeft = Feat.BAG_STATS_TOTAL -- [Çanta] ve [Banka] tek stat bütçesini paylaşır (Feat.containers)
  local fns = { locationText, characterText, targetText, questDialogText, questText, journalText }
  fns[#fns + 1] = Feat.trainerContext -- açık eğitmen / Beast Training penceresi
  fns[#fns + 1] = function() -- inside a dungeon with a saved card: killed and next boss
    return Feat.Dungeon and Feat.Dungeon.contextText()
  end
  fns[#fns + 1] = function() -- open profession window: skill line and recipes
    return Feat.Prof and Feat.Prof.context()
  end
  fns[#fns + 1] = function() -- "Durum: ölü, ruh hâlinde; ceset ..." while dead
    return Feat.Ghost and Feat.Ghost.text()
  end
  if DB.richContext ~= false then
    -- Karakter değerleri ve eşya statları yalnız gerektiğinde (Feat.gearContext); yoksa yalnız adlar.
    local charLine, gearLine = safe(Feat.gearContext, raw)
    fns[#fns + 1] = function() -- "Ulaşım:" ocak, dinlenme, bilinen uçuş noktaları
      return Feat.travelText and Feat.travelText()
    end
    for _, fn in ipairs({ xpText, function()
      return Feat.Sess and Feat.Sess.paceText and Feat.Sess.paceText() -- "Seviye hızı:" XP/hour, time to level
    end, moneyText, function()
      return Remind and Remind.moneyText and Remind.moneyText() -- "Para defteri:" and money goals
    end, bagText, talentText, Feat.spellbook, Feat.petText, skillText, function()
      return charLine
    end, function()
      return gearLine
    end, groupText }) do
      fns[#fns + 1] = fn
    end
    fns[#fns + 1] = function() -- "Ahır:" stabled pets (hunters, saved at the stable)
      return Feat.Stable and Feat.Stable.isHunter() and Feat.Stable.text()
    end
    fns[#fns + 1] = function() -- "Malzeme:" (cephane, dayanıklılık, boş yer); Feat.Watch aşağıda kurulur
      return Feat.Watch and Feat.Watch.supplyText()
    end
  end
  if raw then
    local extra = safe(attachedText, raw) or {}
    for _, line in ipairs(extra) do
      parts[#parts + 1] = line
    end
  end
  for _, fn in ipairs(fns) do
    local text = safe(function()
      local t = fn()
      if t == nil or (issecretvalue and issecretvalue(t)) then
        return nil
      end
      return clean(t)
    end)
    if text and text ~= "" then
      parts[#parts + 1] = text
    end
  end
  if GetLocale then
    parts[#parts + 1] = L"Oyun istemcisinin dili: " .. tostring(GetLocale()) -- makrolardaki büyü adları için
  end
  if Feat.extra then -- bir önerinin soruya eklediği bilgi (ör. kaldığın yer)
    parts[#parts + 1] = Feat.extra
    Feat.extra = nil
  end
  Feat.bagStatsLeft = nil
  return table.concat(parts, "\n")
end

end -- oyun bağlamı bloğu

---------------------------------------------------------------------------
-- Sohbetler (session)
---------------------------------------------------------------------------

local function currentSession()
  return DB.sessions[DB.current]
end

local function findSession(id)
  for _, s in ipairs(DB.sessions) do
    if s.id == id then
      return s
    end
  end
end

-- Sohbetin anahtarı: uygulama bununla sohbetin gerçek Claude oturumunu bulur.
-- Yeni anahtar = yeni Claude oturumu (yeni sohbet, temizle, hafızayı aç/kapat).
local function newChatKey(session)
  session.cid = string.format("%d-%d-%04d", time(), session.id, math.random(0, 9999))
end

local function newSession()
  DB.sessionCounter = (DB.sessionCounter or 0) + 1
  local session = { id = DB.sessionCounter, name = L"Yeni sohbet", history = {}, updated = time(), mem = DB.memDefault ~= false }
  newChatKey(session)
  DB.sessions[#DB.sessions + 1] = session
  DB.current = #DB.sessions
end

local function display(kind, text)
  local c = COLORS[kind] or COLORS.sys
  local bottom = Feat.atBottom()
  messages:AddMessage((PREFIX[kind] or "") .. tostring(text or ""), c[1], c[2], c[3])
  Feat.follow(bottom)
end

-- Başlıktaki "Hafıza" düğmesi. Açıkken sohbet uygulamada tek bir gerçek Claude
-- oturumudur (Claude bütün konuşmayı hatırlar); kapalıyken her soru ayrı sorulur.
local function updateMemButton()
  if memButton then
    local session = currentSession()
    local on = session.mem
    local mem = on and session.memInfo
    if mem and (mem.lim or 0) > 0 and (mem.tok or 0) > 0 then
      memButton:SetText(string.format(L"Hafıza: %%%d", math.floor(mem.tok / mem.lim * 100 + 0.5)))
    else
      memButton:SetText(on and L"Hafıza: açık" or L"Hafıza: kapalı")
    end
    if on then
      memButton:LockHighlight()
    else
      memButton:UnlockHighlight()
    end
  end
end

local function toggleMemory()
  local session = currentSession()
  session.mem = not session.mem
  -- Sohbetin anahtarı (cid) değişmez: uygulama aynı Claude oturumundan devam eder, hafıza
  -- kapalıyken konuşulanları da ona aktarır. Eskiden açınca yeni anahtar veriliyordu ve
  -- kapatıp açınca eski hafıza kayboluyordu (kullanıcı bildirdi).
  updateMemButton()
  if session.mem then
    display("sys", L"Hafıza açık: bu sohbet tek bir Claude oturumunda sürer, Claude bütün konuşmayı hatırlar; daha önce açıktıysa kaldığı yerden devam eder. (Düğmeye sağ tık: sohbeti bilgisayarda Claude Code'da aç.)")
  else
    display("sys", L"Hafıza kapalı: her soru ayrı sorulur, yanında yalnız son birkaç soru ve cevap gider. Claude oturumu silinmez: hafızayı yeniden açınca kaldığı yerden devam eder, arada konuşulanlar da ona aktarılır.")
  end
end

-- Claude cevabının altındaki bağlantı satırı: harita işaretleri, gruba yaz, sesli oku.
-- Bağlantı: |Haddon:claudechat:<tür>:<satır no>:<ek>|h[yazı]|h
local function actionLink(kind, n, extra, label, color)
  return string.format("%s|Haddon:claudechat:%s:%d:%d|h[%s]|h|r", color or LINK_COLOR, kind, n, extra or 0, label)
end

-- Claude cevabı: "Claude:" kendi satırında, cevabın her satırı ayrı ve girintili,
-- altında bağlantılar, en sonda bir boş satır (sorular birbirine karışmasın).
local function displayEntry(entry)
  if entry.k ~= "claude" and entry.k ~= "err" then
    display(entry.k, entry.s and (entry.t .. L"  |cff8a8a8a[ekran görüntüsü]|r") or entry.t)
    return
  end
  local c = COLORS[entry.k]
  local bottom = Feat.atBottom()
  messages:AddMessage(strtrim(PREFIX[entry.k]), c[1], c[2], c[3])
  local blank = false
  for line in (tostring(entry.t or "") .. "\n"):gmatch("(.-)\r?\n") do
    line = line:gsub("%s+$", "")
    if line == "" then
      if not blank then
        messages:AddMessage(" ")
      end
      blank = true
    else
      messages:AddMessage("    " .. line, c[1], c[2], c[3])
      blank = false
    end
  end
  if entry.k == "claude" and entry.n and DB.answerLinks ~= false then
    -- Her yer ve her görev kendi satırında (yan yana dizilince satır kırılıp
    -- birbirine karışıyordu); gruba yaz / sesli oku en altta, ayrı satırda.
    -- Link satırları arasında boş satır: oyunun link tıklama alanı satırdan biraz büyük,
    -- alt alta üç link satırında ortadakinin alanı komşularının altında kalıyor, fare ona
    -- gelmiyordu (kullanıcı bildirdi).
    local lastLink
    local function linkLine(text)
      messages:AddMessage(" ") -- ilk linkten önce cevaptan, sonrakilerde öncekinden ayırır
      messages:AddMessage("    " .. text)
      lastLink = true
    end
    for i, p in ipairs(entry.p or {}) do
      local label = (p.label and p.label ~= "") and p.label or p.map
      linkLine(actionLink("wp", entry.n, i, string.format(L"Haritada göster: %s  (%s %.0f, %.0f)", label, p.map, p.x, p.y)))
    end
    for i, q in ipairs(entry.q or {}) do
      linkLine(actionLink("quest", entry.n, i, L"Görevi seç: " .. q.title))
    end
    -- Makrolar: bağlantı makroyu oluşturur; altında makronun satırları sönük.
    for i, m in ipairs(entry.m or {}) do
      linkLine(actionLink("macro", entry.n, i, L"Makroyu oluştur: " .. m.name))
      for line in (tostring(m.body) .. "\n"):gmatch("(.-)\r?\n") do
        if line ~= "" then
          messages:AddMessage("        |cff9a9a9a" .. (line:gsub("|", "||")) .. "|r")
        end
      end
    end
    -- Yetenek dizilimi: tek bağlantı bütün tuşları dizer.
    if entry.b and #entry.b > 0 then
      local parts = {}
      for _, b in ipairs(entry.b) do
        parts[#parts + 1] = b.slot .. " " .. b.name
      end
      linkLine(actionLink("bar", entry.n, 0, L"Çubuğa diz: " .. table.concat(parts, ", ")))
    end
    -- Takip soruları: her biri kendi link satırında, tıklanınca bu sohbette sorulur (Feat.askNext).
    if DB.followUps ~= false and type(entry.f) == "table" then
      for i, q in ipairs(entry.f) do
        if type(q) == "string" and q ~= "" and type(entry.fa) == "table" and entry.fa[i] then
          linkLine("|cff6f6f6f» " .. (q:gsub("|", "")) .. "|r") -- soruldu: bir daha tıklanamaz
        elseif type(q) == "string" and q ~= "" then
          linkLine("|cff9a9a9a»|r " .. actionLink("ask", entry.n, i, (q:gsub("|", ""))))
        end
      end
    end
    local dim = "|cff7f97b2" -- ikincil bağlantılar sönük mavi
    local star = Feat.starIndex(entry.n)
    local tags = star and Feat.tagText(DB.starred[star].tags) or ""
    if lastLink then
      messages:AddMessage(" ")
    end
    -- The most used ones in the row; tagging, posting to the group / guild and reading aloud in
    -- "Daha fazla" (Feat.moreMenu). A tagged answer still shows its tags here.
    messages:AddMessage("    " .. (star and actionLink("star", entry.n, 0, L"Yıldızlı", "|cffffd200") or actionLink("star", entry.n, 0, L"Yıldızla", dim))
      .. (tags ~= "" and ("    " .. actionLink("tag", entry.n, 0, L"Etiket: " .. tags, dim)) or "")
      .. "    " .. actionLink("copy", entry.n, 0, L"Kopyala", dim)
      .. "    " .. actionLink("more", entry.n, 0, L"Daha fazla ›", dim))
  end
  messages:AddMessage(" ")
  Feat.follow(bottom)
end

-- points: { { map, x, y, label } }, quests: { { id, title, attached } } (yalnız Claude cevaplarında)
-- shot: soruyla ekran görüntüsü gitti (yalnız oyuncu satırlarında)
-- macros: { { name, body } }, bar: { { slot, name } } (yalnız Claude cevaplarında)
-- follow: { "soru", ... } Claude'un önerdiği takip soruları (en fazla 3, yalnız Claude cevaplarında)
local function record(session, kind, text, points, quests, shot, macros, bar, follow)
  DB.entryCounter = (DB.entryCounter or 0) + 1
  local entry = { k = kind, t = text, n = DB.entryCounter, p = points, q = quests, s = shot or nil, m = macros, b = bar, f = follow }
  local history = session.history
  history[#history + 1] = entry
  while #history > MAX_HISTORY do
    table.remove(history, 1)
  end
  if session == currentSession() then
    displayEntry(entry)
  end
  return entry
end

-- Hafıza bağlamı: hafızası açık sohbetin cevabıyla uygulama oturumun durumunu da yollar
-- (tok: Claude'un her soruda okuduğu bağlam, lim: özet sınırı, 0 = kapalı; cmp: bu cevaptan
-- sonra özet başladı; sums/sumFrom/sumTo: oturumun özet sayısı ve son özetin boyları).
-- session.memInfo'da saklanır, Hafıza düğmesi ve ipucu onu gösterir.
-- 820 -> "820", 1234 -> "1,2 bin" / "1.2k", 82400 -> "82 bin" / "82k".
function Feat.kilo(n)
  n = tonumber(n) or 0
  if n < 1000 then
    return tostring(math.floor(n))
  end
  local k = n / 1000
  local num = k < 10 and string.format("%.1f", k):gsub("%.0$", "") or string.format("%d", math.floor(k + 0.5))
  if Feat.lang() == "en" then
    return num .. "k"
  end
  return (num:gsub("%.", ",")) .. " bin"
end

-- before: cevap sohbete yazılmadan önce (önceki sorudan bu yana biten özetin satırı),
-- yoksa sonra (durum, başlayan özetin satırı, düğme).
function Feat.memInfo(session, a, before)
  local tok = tonumber(a.tok)
  if not tok or tok <= 0 or a.ok == false then
    return
  end
  local mem = session.memInfo or {}
  local sums = tonumber(a.sums) or 0
  if before then
    if mem.sums and sums > mem.sums then
      session.gear = nil -- özetten sonra eski turların eşya statları yok: sıradaki soru yeniden gönderir
    end
    if mem.sums and sums > mem.sums and (tonumber(a.sumTo) or 0) > 0 then
      record(session, "sys", string.format(L"Sohbet özetlendi: %s → %s token. Claude eski konuşmayı özetten hatırlıyor.",
        Feat.kilo(a.sumFrom), Feat.kilo(a.sumTo)))
    end
    return
  end
  session.memInfo = mem
  mem.sums, mem.tok, mem.lim, mem.at = sums, tok, tonumber(a.lim) or 0, time()
  mem.cmp = a.cmp == true or nil
  if mem.cmp then
    record(session, "sys", string.format(L"Sohbet uzadı (%s token): uygulama onu arka planda özetliyor, sıradaki soru özet bitince sorulur.",
      Feat.kilo(tok)))
  end
  updateMemButton()
end

-- Hafıza düğmesinin ipucu.
function Feat.memHint()
  local session = currentSession()
  local mem = session.mem and session.memInfo
  local lines = { "|cffffb88c" .. (session.mem and L"Hafıza açık" or L"Hafıza kapalı") .. "|r" }
  if not session.mem then
    lines[#lines + 1] = L"Her soru ayrı sorulur, yanında yalnız son birkaç soru ve cevap gider."
  elseif not mem then
    lines[#lines + 1] = L"Sohbet bilgisayarda tek bir Claude oturumu. Bağlamı ilk cevaptan sonra görünür."
  else
    if mem.lim > 0 then
      lines[#lines + 1] = string.format(L"Bağlam: %s / %s token", Feat.kilo(mem.tok), Feat.kilo(mem.lim))
      lines[#lines + 1] = L"Claude her soruda bütün konuşmayı yeniden okur. Sınıra gelince sohbet arka planda özetlenir."
    else
      lines[#lines + 1] = string.format(L"Bağlam: %s token (özet kapalı)", Feat.kilo(mem.tok))
    end
    if mem.cmp then
      lines[#lines + 1] = "|cffffd100" .. L"Şu an özetleniyor." .. "|r"
    end
    if (mem.sums or 0) > 0 then
      lines[#lines + 1] = string.format(L"Bu oturum %d kez özetlendi.", mem.sums)
    end
  end
  lines[#lines + 1] = "|cffaaaaaa" .. L"Sol tık: hafızayı aç / kapat. Sağ tık: sohbeti bilgisayarda aç. Sınır uygulamada: Ayarlar > Hafıza özeti." .. "|r"
  return table.concat(lines, "\n")
end

local function findEntry(n)
  for _, s in ipairs(DB.sessions) do
    for _, e in ipairs(s.history) do
      if e.n == n then
        return e, s
      end
    end
  end
end

-- Claude'un önceki konuşmayı hatırlaması için son soru/cevaplar.
local function historyForApp(session)
  local lines = {}
  local history = session.history
  for i = #history, 1, -1 do
    local entry = history[i]
    if entry.k == "you" or entry.k == "claude" then
      local text = clean(entry.t)
      if entry.k == "claude" then
        text = utf8sub(text, CONTEXT_ANSWER_CHARS)
      end
      table.insert(lines, 1, { r = entry.k == "you" and "oyuncu" or "claude", t = text })
      if #lines >= CONTEXT_LINES then
        break
      end
    end
  end
  return lines
end

-- Yardım kendi penceresinde (Feat.openHelp); sohbete yazılmaz.
local function showHelp()
  Feat.openHelp(true)
end

function renderSession()
  local session = currentSession()
  session.unread = nil
  messages:Clear()
  if #session.history == 0 then
    display("sys", "|cffd97757" .. TITLE .. " " .. VERSION .. "|r  |cff8a8a8a" .. Feat.AUTHOR .. "  -  " .. Feat.SITE:gsub("^https?://", "") .. "|r")
    display("sys", L"Sorunu aşağıdaki kutuya yaz, Enter'a bas. Neler yapabildiğimi görmek için: " .. actionLink("help", 0, 0, L"Yardım"))
  else
    for _, entry in ipairs(session.history) do
      displayEntry(entry)
    end
  end
  chatTitle:SetText(session.name)
  updateMemButton()
  Feat.stick()
  refreshList()
end

local function selectSession(id)
  for i, s in ipairs(DB.sessions) do
    if s.id == id then
      DB.current = i
    end
  end
  renameBox:Hide()
  titleButton:Show()
  showChat()
  renderSession()
  readyStatus() -- durum satırı yeni açılan sohbete göre
end

-- "+ Yeni sohbet": boş bir sohbet varsa yenisini açmak yerine ona geçer.
local function openNewSession()
  local empty
  for _, s in ipairs(DB.sessions) do
    if #s.history == 0 then
      empty = s
    end
  end
  if empty then
    empty.updated = time()
  else
    newSession()
  end
  selectSession((empty or DB.sessions[#DB.sessions]).id)
end

local function deleteSession(id)
  for pendingId, p in pairs(DB.pending) do
    if p.session == id then
      DB.pending[pendingId] = nil -- silinen sohbetin cevabı başka sohbete düşmesin
    end
  end
  if #DB.sessions <= 1 then
    local only = DB.sessions[1]
    wipe(only.history)
    only.name = L"Yeni sohbet"
    only.updated = time()
    newChatKey(only) -- eski Claude oturumundan devam etmesin
  else
    for i, s in ipairs(DB.sessions) do
      if s.id == id then
        table.remove(DB.sessions, i)
        break
      end
    end
    DB.current = math.min(DB.current, #DB.sessions)
  end
  showChat()
  renderSession()
  readyStatus()
end

local function sessionPending(session)
  for _, p in pairs(DB.pending) do
    if p.session == session.id and not p.late and not p.canceled then
      return true
    end
  end
  return false
end

local function stamp(t)
  if not t then
    return ""
  end
  if date("%Y%m%d", t) == date("%Y%m%d") then
    return date("%H:%M", t)
  end
  return date("%d.%m", t)
end

-- Listedeki bir sohbet satırı: ad, alt satırda saat/soru sayısı ya da
-- "Claude yazıyor...", okunmamış cevap noktası, üstüne gelince silme (x).
local function getRow(i)
  if rows[i] then
    return rows[i]
  end
  local row = CreateFrame("Button", nil, list)
  row.selected = row:CreateTexture(nil, "BACKGROUND")
  row.selected:SetAllPoints()
  row.selected:SetColorTexture(0.85, 0.47, 0.34, 0.2)
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.07)

  row.name = row:CreateFontString(nil, "OVERLAY")
  row.name:SetFontObject(chatFont)
  row.name:SetPoint("TOPLEFT", 6, -4)
  row.name:SetPoint("RIGHT", -20, 0)
  row.name:SetJustifyH("LEFT")
  row.name:SetWordWrap(false)
  row.info = row:CreateFontString(nil, "OVERLAY")
  row.info:SetFontObject(smallFont)
  row.info:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
  row.info:SetPoint("RIGHT", -20, 0)
  row.info:SetJustifyH("LEFT")
  row.info:SetWordWrap(false)

  row.dot = row:CreateTexture(nil, "OVERLAY")
  row.dot:SetSize(7, 7)
  row.dot:SetPoint("TOPRIGHT", -7, -7)
  row.dot:SetColorTexture(0.3, 0.9, 0.35, 1)

  local x = CreateFrame("Button", nil, row)
  x:SetSize(18, 18)
  x:SetPoint("BOTTOMRIGHT", -2, 2)
  local xText = x:CreateFontString(nil, "OVERLAY")
  xText:SetFontObject(buttonFont)
  xText:SetPoint("CENTER")
  xText:SetText("x")
  x:Hide()
  x:SetScript("OnClick", function(self)
    if self.confirm then
      self.confirm = nil
      deleteSession(row.sessionId)
      return
    end
    local token = {}
    self.confirm = token
    row.info:SetText(L"|cffff6060Silmek için tekrar tıkla|r")
    C_Timer.After(3, function()
      if self.confirm == token then
        self.confirm = nil
        refreshList()
      end
    end)
  end)
  row.deleteButton = x
  local function hover(on)
    x:SetShown((on or x.confirm) and true or false)
  end
  row:SetScript("OnEnter", function()
    hover(true)
  end)
  row:SetScript("OnLeave", function()
    if not x:IsMouseOver() then
      hover(false)
    end
  end)
  x:SetScript("OnLeave", function()
    if not row:IsMouseOver() then
      hover(false)
    end
  end)
  row:SetScript("OnClick", function(self)
    selectSession(self.sessionId)
  end)
  rows[i] = row
  return row
end

function refreshList()
  if not list then
    return
  end
  local sorted = {}
  for _, s in ipairs(DB.sessions) do
    sorted[#sorted + 1] = s
  end
  table.sort(sorted, function(a, b)
    return (a.updated or 0) > (b.updated or 0)
  end)
  local width = list:GetWidth()
  local height = math.max(ROW_H, DB.fontSize * 2 + 12) -- büyük yazıda satır da büyür
  local current = currentSession()
  for i, s in ipairs(sorted) do
    local row = getRow(i)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 0, -(i - 1) * height)
    row:SetSize(width, height - 2)
    if row.sessionId ~= s.id then
      row.deleteButton.confirm = nil -- satır başka sohbete geçti
    end
    row.sessionId = s.id
    row.name:SetText(s.name)
    if not row.deleteButton.confirm and not row:IsMouseOver() then
      row.deleteButton:Hide()
    end
    if not row.deleteButton.confirm then
      if sessionPending(s) then
        row.info:SetText(L"|cffffd100Claude yazıyor...|r")
      else
        local questions = 0
        for _, e in ipairs(s.history) do
          if e.k == "you" then
            questions = questions + 1
          end
        end
        row.info:SetText(string.format(L"%s · %d soru", stamp(s.updated), questions))
      end
    end
    local isCurrent = s == current
    row.selected:SetShown(isCurrent)
    if isCurrent then
      row.name:SetTextColor(1, 1, 1)
    else
      row.name:SetTextColor(1, 0.82, 0)
    end
    row.dot:SetShown(s.unread and not isCurrent or false)
    row:Show()
  end
  for i = #sorted + 1, #rows do
    rows[i]:Hide()
  end
  list:SetHeight(math.max(10, #sorted * height))
end

---------------------------------------------------------------------------
-- Soru / cevap akışı
---------------------------------------------------------------------------

function setStatus(text, r, g, b)
  status:SetText(text)
  status:SetTextColor(r or 0.7, g or 0.7, b or 0.7)
  if DB.minimized then
    safe(Feat.updateMini) -- küçültme şeridi bekleyen soruyu göstersin
  end
end

-- Süresi dolan sorular: ANSWER_TIMEOUT'ta "gelmedi" yazılır (geç gelen cevap
-- yine de gösterilir), PENDING_TIMEOUT'ta tamamen unutulur.
local function expirePending()
  local now = time()
  local expired = false
  for id, p in pairs(DB.pending) do
    local age = now - (p.at or 0)
    if age > PENDING_TIMEOUT then
      DB.pending[id] = nil
      expired = true
    elseif age > ANSWER_TIMEOUT and not p.late and (p.canceled or p.kind) then
      p.late = true -- iptal edilmiş ya da yan istek: sohbete "cevap gelmedi" yazılmaz
      expired = true
    elseif age > ANSWER_TIMEOUT and not p.late then
      p.late = true
      expired = true
      local session = findSession(p.session)
      if session then
        record(session, "err", L"Cevap gelmedi. Bilgisayarda uygulama açık mı? Sağ üstteki duruma bak, gerekirse tekrar sor.")
      end
      if p.via == "voice" and K:AppState() == "ready" then
        -- Uygulama açık ama soru ona ulaşmadı: görünmez ses çalışmıyor olabilir.
        K.voiceBroken = true
        if session then
          record(session, "sys", L"Bu oturumda sorular Ctrl+C ile gönderilecek. Sorun sürerse uygulamada \"Görünmez gönderim\"i yeniden kur.")
        end
      end
    end
  end
  return expired
end

local function hasPending()
  if expirePending() then
    if state == "waiting" then
      state = "idle"
    end
    if state ~= "copy" then
      setStatus(TEXT_READY)
    end
    refreshList()
  end
  for _, p in pairs(DB.pending) do
    if not p.late then
      return true
    end
  end
  return false
end

-- Durum satırı açık sohbetin durumunu gösterir: başka sohbetteki bekleyen soru
-- burada "düşünüyor" yazdırmaz, yalnız adıyla anılır.
function readyStatus()
  if state == "copy" then
    setStatus(TEXT_COPY, 1, 0.82, 0)
    return
  end
  local current = currentSession()
  local here, elsewhere, side = false, nil, false
  if hasPending() then
    for _, p in pairs(DB.pending) do
      if not p.late and not p.canceled then
        if p.kind then
          side = true
        elseif current and p.session == current.id then
          here = true
        else
          local s = findSession(p.session)
          elsewhere = elsewhere or (s and s.name) or L"başka bir"
        end
      end
    end
  end
  if Side.cancelButton then
    Side.cancelButton:SetShown(here)
  end
  if here and K.app and K.app.web then
    setStatus(L"Claude web'de arıyor...", 0.55, 0.8, 1)
  elseif here then
    setStatus(TEXT_SENT, 0.55, 0.8, 1)
  elseif elsewhere then
    setStatus(L"Hazır. (\"" .. utf8sub(elsewhere, 20) .. L"\" sohbetinde Claude düşünüyor)")
  elseif side then
    setStatus(L"Hazır. (Claude bir çeviri üzerinde çalışıyor)")
  else
    setStatus(TEXT_READY)
  end
end

local function updateAppLabel(appState)
  local t = APP_TEXT[appState or K:AppState()] or APP_TEXT.unknown
  appLabel:SetText(t[1])
  appLabel:SetTextColor(t[2], t[3], t[4])
  if DB.minimized then
    safe(Feat.updateMini)
  end
end

local copyId -- Ctrl+C bekleyen sorunun kimliği

-- Ctrl+C yapılmadan vazgeçildi: soru uygulamaya hiç gitmedi.
local function cancelCopy()
  if copyId then
    local p = DB.pending[copyId]
    DB.pending[copyId] = nil
    copyId = nil
    local session = p and findSession(p.session)
    if session then
      record(session, "sys", L"(Bu soru gönderilmedi.)")
    end
  end
  state = "idle"
  readyStatus()
  refreshList()
end

-- Cevabın ilgili olduğu görevler (en fazla 3): soruya eklenmiş olanlar (Görev ekle,
-- Shift+tık linki) önce, sonra cevapta adı geçen defterdeki görevler.
local function relatedQuests(raw, answer)
  local out, seen = {}, {}
  local quests = safe(questLog) or {}
  local function add(q, attached)
    if q and q.id and q.title and not seen[q.id] and #out < 3 then
      seen[q.id] = true
      out[#out + 1] = { id = q.id, title = q.title, attached = attached }
    end
  end
  raw = raw or ""
  for id in raw:gmatch("|Hquest:(%d+)") do
    for _, q in ipairs(quests) do
      if q.id == tonumber(id) then
        add(q, true)
      end
    end
  end
  raw = Feat.trTokens(raw)
  for title in raw:gmatch("%[Görev: (.-)%]") do
    for _, q in ipairs(quests) do
      if q.title == title then
        add(q, true)
      end
    end
  end
  local lower = (answer or ""):lower()
  for _, q in ipairs(quests) do
    if q.title and #q.title >= 4 and lower:find(q.title:lower(), 1, true) then
      add(q, false)
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Ekran görüntüsü: oyunun kendi Screenshot() komutu. Görüntü alınırken bu pencere
-- saydamlaşır; resim oyunun Screenshots klasörüne düşer, soru o anı (unix saniye)
-- taşır, uygulama resmi oradan bulup Claude'a gönderir.
---------------------------------------------------------------------------

function Shot.update()
  local b = Shot.button
  if b then
    b:SetText(Shot.at and L"Ekran eklendi" or L"Ekran ekle")
    if Shot.at then
      b:LockHighlight()
    else
      b:UnlockHighlight()
    end
  end
end

-- after: görüntü alındıktan (ya da alınamadıktan) sonra çağrılır.
function Shot.take(after)
  if Shot.busy then
    return
  end
  Shot.busy = true
  Shot.after = after
  frame:SetAlpha(0)
  -- Uygulama TGA okuyamaz; düşük JPG kalitesi yazıları bozar. O an değiştir, sonra geri al.
  Shot.restore = {}
  local okFormat, format = pcall(GetCVar, "screenshotFormat")
  if okFormat and format == "tga" and pcall(SetCVar, "screenshotFormat", "jpeg") then
    Shot.restore.screenshotFormat = format
  end
  local okQuality, quality = pcall(GetCVar, "screenshotQuality")
  if okQuality and tonumber(quality) and tonumber(quality) < 8 and pcall(SetCVar, "screenshotQuality", "8") then
    Shot.restore.screenshotQuality = quality
  end
  if not Shot.events then
    Shot.events = CreateFrame("Frame")
    Shot.events:RegisterEvent("SCREENSHOT_SUCCEEDED")
    Shot.events:RegisterEvent("SCREENSHOT_FAILED")
    Shot.events:SetScript("OnEvent", function(_, event)
      Shot.finish(event == "SCREENSHOT_SUCCEEDED")
    end)
  end
  -- Bir kare bekle: pencere saydamlaşmış olarak çizilsin.
  C_Timer.After(0.1, function()
    Shot.taken = time()
    if not pcall(Screenshot) then
      Shot.finish(false)
      return
    end
    C_Timer.After(3, function()
      Shot.finish(true) -- olay gelmediyse yine de dene; resim yoksa uygulama söyler
    end)
  end)
end

function Shot.finish(ok)
  if not Shot.busy then
    return
  end
  Shot.busy = false
  frame:SetAlpha(1)
  for name, value in pairs(Shot.restore or {}) do
    pcall(SetCVar, name, value)
  end
  Shot.restore = nil
  if ok then
    Shot.at = Shot.taken
    setStatus(L"Ekran görüntüsü eklendi: sorunu yaz, Enter'a bas. (Düğmeye sağ tık: kaldır)", 0.55, 0.8, 1)
  else
    setStatus(L"Ekran görüntüsü alınamadı.", 1, 0.4, 0.4)
  end
  Shot.update()
  local after = Shot.after
  Shot.after = nil
  if after then
    after()
  end
end

function Shot.clear()
  Shot.at = nil
  Shot.update()
  readyStatus()
end

-- Bir sonraki soruya eklenecek görüntünün anı; okununca düşer.
function Shot.use()
  local at = Shot.at
  Shot.at = nil
  Shot.update()
  return at
end

-- Düğme, tuş ataması ve /ai ekran: görüntüyü al, pencereyi aç, yazmaya başla.
function Shot.start()
  Shot.take(function()
    frame:Show()
    showChat()
    C_Timer.After(0, function()
      input:SetFocus()
    end)
  end)
end

---------------------------------------------------------------------------
-- Gönderim ve yan istekler. Yan istek sohbete yazılmaz: bir tür (kind) taşır,
-- cevabı Side.handlers[kind] işler (ör. çeviri sohbet penceresine yazılır).
---------------------------------------------------------------------------

-- Görünmez sesle gönderir; olmazsa kutuya kopyalanacak metni koyar (Ctrl+C).
-- true: gitti. false: oyuncunun Ctrl+C'ye basması bekleniyor.
function Side.send(id, payload, pending)
  DB.pending[id] = pending
  K:OnSent()
  if not K.voiceBroken and K:VoiceAvailable() and K:SendVoice(id, payload) then
    pending.via = "voice"
    return true
  end
  pending.via = "clip"
  frame:Show()
  showChat()
  state = "copy"
  copyId = id
  input:SetText(K:ClipText(id, payload))
  input:SetFocus()
  input:HighlightText()
  setStatus(TEXT_COPY, 1, 0.82, 0)
  return false
end

-- fields: isteğe eklenecek alanlar. data: cevap gelince işleyiciye geri verilir.
function Side.ask(kind, text, fields, data)
  if state == "copy" then
    cancelCopy()
  end
  local id = string.format("%d%04d", time(), math.random(0, 9999))
  local sig, reset = K:RequestFields()
  local body = { v = 1, id = id, kind = kind, q = text, sig = sig, reset = reset, addon = VERSION, lang = Feat.lang() }
  for k, v in pairs(fields or {}) do
    body[k] = v
  end
  Side.send(id, K.Json(body), { kind = kind, at = time(), data = data })
end

function Side.answer(pending, a)
  local handler = Side.handlers[pending.kind]
  if handler then
    safe(handler, pending.data or {}, a, strtrim(tostring(a.text or "")))
  end
end

local function ask(question)
  local raw = tostring(question or "") -- linkler (görev/eşya) bağlam için korunur
  question = clean(raw)
  if question == "" then
    return
  end
  if state == "copy" then
    cancelCopy() -- önceki soru kopyalanmadan yenisi yazıldı
  end
  frame:Show()
  showChat()

  local session = currentSession()
  local history = historyForApp(session)
  if #session.history == 0 then
    session.name = utf8sub(question, 24) -- sohbete ilk sorusunun adını ver
  end
  session.updated = time()
  local shotAt = Shot.use()
  local guide = Guide.wanted(question) -- "rehber: ..." ile başlayan soru adım listesi ister
  record(session, "you", question, nil, nil, shotAt ~= nil)

  local id = string.format("%d%04d", time(), math.random(0, 9999))
  local sig, reset = K:RequestFields()
  Feat.ctxSession, Feat.gearPending = session, nil -- Feat.gearContext: bu sohbete statlar gitti mi
  local payload = K.Json({
    v = 1,
    id = id,
    q = question,
    h = history, -- hafıza açıkken de gider: uygulama oturumu bulamazsa yeni oturuma aktarır
    c = session.cid,
    m = session.mem and true or false,
    shot = shotAt, -- ekran görüntüsünün alındığı an (yoksa alan gitmez)
    g = guide, -- rehber modu: cevap @adim satırları taşır
    cn = session.name, -- uygulamadaki oturum listesinde görünen ad
    death = Death.use(question), -- "neden öldüm?": son ölümün kaydı
    ctx = safe(buildContext, raw) or L"okunamadı",
    sig = sig,
    reset = reset,
    addon = VERSION,
    lang = Feat.lang(), -- cevabın dili
    -- Takip soruları kapalı ya da cevap altı bağlantılar kapalı (sorular görünmez): uygulama
    -- @sor kuralını göndermez.
    nf = (DB.followUps == false or DB.answerLinks == false) or nil,
    -- "Görev defterimi ayıkla: ...": the app sends its @gorev (triage) rule.
    tri = Feat.Triage and safe(Feat.Triage.wanted, question) or nil,
  })
  local pending = { session = session.id, at = time(), raw = raw:find("|H", 1, true) and raw or nil, guide = guide,
    gear = Feat.gearPending } -- cevap gelince session.gear olur (applyInbox)
  Feat.ctxSession, Feat.gearPending = nil, nil
  if not pending.raw and Feat.trTokens(raw):find("[Görev: ", 1, true) then
    pending.raw = raw
  end
  if Side.send(id, payload, pending) then
    state = "waiting"
    input:SetText("")
    input:ClearFocus()
  end
  renderSession()
  readyStatus() -- "Claude düşünüyor" ve Vazgeç düğmesi
end

-- Takip sorusu linki: cevabın altındaki i. soruyu yazılmış gibi bu sohbette sorar.
-- Kendiliğinden hiçbir şey sormaz; yalnız oyuncunun tıkıyla çağrılır (onLink "ask").
-- Her soru bir kez sorulur (entry.fa): çift tık ya da tekrar tık ikinci, ücretli bir istek göndermez.
function Feat.askNext(entry, i)
  i = tonumber(i) or 0
  local q = type(entry) == "table" and type(entry.f) == "table" and entry.f[i]
  if type(q) ~= "string" or strtrim(q) == "" then
    return false
  end
  if type(entry.fa) == "table" and entry.fa[i] then
    return false
  end
  entry.fa = type(entry.fa) == "table" and entry.fa or {}
  entry.fa[i] = true -- ask() sohbeti yeniden çizer: link sönük yazıya döner
  ask(q)
  return true
end

-- Posta kutusundaki takip soruları (a.f): en fazla 3 metin, | yok, en fazla 80 harf.
function Feat.followList(list)
  local out
  for _, q in ipairs(type(list) == "table" and list or {}) do
    if type(q) == "string" then
      q = strtrim((q:gsub("|", ""):gsub("%s+", " ")))
      if q ~= "" and (not out or #out < 3) then
        out = out or {}
        out[#out + 1] = utf8sub(q, 80)
      end
    end
  end
  return out
end

-- Uygulamanın posta kutusuna yazdığı cevaplar.
local function applyInbox(inbox)
  if type(inbox) ~= "table" then
    return
  end
  if type(inbox.app) == "table" then
    DB.app = inbox.app
  end
  local got = false
  local side = false
  -- Pencere kapalı kalırsa minimap altında kısa bildirim için son cevap.
  local toastSession, toastText
  for _, a in ipairs(type(inbox.answers) == "table" and inbox.answers or {}) do
    local pending = a.id and DB.pending[a.id]
    if pending then
      DB.pending[a.id] = nil
      if a.id == copyId then
        copyId = nil -- uygulama panodan almış: Ctrl+C algılanmasa da gitmiş
        state = "idle"
        input:SetText("")
      end
    end
    if pending and pending.canceled then
      side = true -- iptal edilmiş sorunun cevabı (ya da uygulamanın "iptal edildi"si): gösterilmez
    elseif pending and pending.kind then
      Side.answer(pending, a)
      side = true
    elseif pending then
      local session = findSession(pending.session) or currentSession()
      local text = strtrim(tostring(a.text or ""))
      local points
      if a.ok ~= false and type(a.points) == "table" then
        points = {}
        for _, p in ipairs(a.points) do
          local x, y = tonumber(type(p) == "table" and p.x), tonumber(type(p) == "table" and p.y)
          if x and y and type(p.map) == "string" and #points < 3 then
            points[#points + 1] = { map = p.map, x = x, y = y, label = type(p.label) == "string" and p.label or "" }
          end
        end
      end
      local quests, macros, bar, follow
      if a.ok ~= false then
        follow = Feat.followList(a.f)
        quests = safe(relatedQuests, pending.raw, text)
        if quests and #quests == 0 then
          quests = nil
        end
        for _, m in ipairs(type(a.macros) == "table" and a.macros or {}) do
          if type(m) == "table" and type(m.name) == "string" and type(m.body) == "string" and m.body ~= "" then
            macros = macros or {}
            if #macros < 3 then
              macros[#macros + 1] = { name = m.name, body = m.body }
            end
          end
        end
        for _, b in ipairs(type(a.bar) == "table" and a.bar or {}) do
          local slot = type(b) == "table" and tonumber(b.slot)
          if slot and slot >= 1 and slot <= 12 and slot % 1 == 0 and type(b.name) == "string" and b.name ~= "" then
            bar = bar or {}
            if #bar < 12 then
              bar[#bar + 1] = { slot = slot, name = b.name }
            end
          end
        end
      end
      safe(Feat.memInfo, session, a, true)
      if a.ok ~= false and type(pending.gear) == "table" and pending.gear.cid == session.cid then
        session.gear = pending.gear -- Claude bu sohbette bu eşyaların statlarını gördü (Feat.gearContext)
      end
      record(session, a.ok == false and "err" or "claude", text, points, quests, nil, macros, bar, follow)
      safe(Feat.memInfo, session, a)
      toastSession, toastText = session, text
      session.updated = time()
      if session ~= currentSession() then
        session.unread = true
        display("sys", L"Cevap \"" .. session.name .. L"\" sohbetine geldi (solda yeşil nokta).")
      end
      if a.ok ~= false then
        if pending.guide and type(a.steps) == "table" then
          safe(Guide.load, a.steps, text)
        end
        if type(a.reminders) == "table" then
          safe(Remind.add, a.reminders)
        end
        if type(a.tri) == "table" and Feat.Triage then
          safe(Feat.Triage.apply, a.tri) -- quest log triage tags (@gorev)
        end
        if type(a.tp) == "table" and Feat.TalentPlan then
          safe(Feat.TalentPlan.set, a.tp) -- talent plan (@yetenek)
        end
      end
      got = true
    end
  end
  if not got and not side then
    return
  end
  K:OnAnswer()
  if state == "waiting" and not hasPending() then
    state = "idle"
  end
  readyStatus()
  if not got then
    return -- yalnız yan istek cevabı: pencere açılmaz, ses çalmaz
  end
  refreshList()
  Feat.stick()
  if DB.soundAlert ~= false and SOUNDKIT and SOUNDKIT.TELL_MESSAGE then
    pcall(PlaySound, SOUNDKIT.TELL_MESSAGE)
  end
  if DB.minimized and not frame:IsShown() then
    Feat.miniNew = true -- küçültülmüş pencere açılmaz, şeritte yeni cevap görünür
    Feat.updateMini()
    return
  end
  if DB.autoOpen ~= false and not frame:IsShown() and not InCombatLockdown() then
    frame:Show()
    showChat()
  end
  if not frame:IsShown() and toastSession then
    safe(Feat.toast, toastSession, toastText)
  end
end

local function onTrouble(kind, n)
  if kind == "missing" and (n or 1) > 1 then
    -- Kutular yeni kurulumla çoğaldı ama oyun yalnız açılıştakileri görüyor.
    setStatus(L"Bu oturumun posta kutuları bitti: Yeniden yükle'ye tıkla (yeni kutular oyun yeniden başlayınca gelir).", 1, 0.6, 0.2)
    Feat.reloadOffer(L"Bu oturumun posta kutuları bitti; kalan cevaplar yeniden yükleyince gelir. (Uygulamanın kurduğu yeni kutular oyunu tamamen kapatıp açınca kullanılır.)")
  elseif kind == "missing" then
    setStatus(L"Posta kutuları eksik: uygulamada Addon'u kur, sonra oyunu yeniden başlat.", 1, 0.4, 0.4)
  elseif kind == "out" then
    setStatus(L"Bu oturumun posta kutuları bitti: Yeniden yükle'ye tıkla ya da /reload yap, kalan cevaplar gelir.", 1, 0.6, 0.2)
    Feat.reloadOffer(L"Bu oturumun posta kutuları bitti; kalan cevaplar yeniden yükleyince gelir.")
  elseif kind == "low" then
    Feat.reloadOffer(L"Posta kutusu azaldı: bu oturumda " .. tostring(n) .. L" cevaplık kaldı. Uygun bir anda yeniden yükle (bekleyen cevaplar kaybolmaz).", true)
  end
end

local function markCopied()
  if state ~= "copy" then
    return
  end
  state = "waiting"
  copyId = nil
  input:SetText("")
  input:ClearFocus()
  readyStatus()
end

local function onEnterPressed(self)
  local text = self:GetText() or ""
  if text:find(K.PREFIX .. ":", 1, true) == 1 then
    self:HighlightText()
    return
  end
  if strtrim(text) == "" then
    self:ClearFocus()
    return
  end
  ask(text)
end

local function onEscapePressed(self)
  if state == "copy" then
    self:SetText("")
    cancelCopy()
  end
  self:ClearFocus()
end

local function onKeyDown(_, key)
  if state == "copy" and key == "C" and IsControlKeyDown() then
    C_Timer.After(0.1, markCopied)
  end
end

local function onTextChanged(self, userInput)
  if state == "copy" and userInput then
    local text = self:GetText() or ""
    if text:find(K.PREFIX .. ":", 1, true) ~= 1 then
      -- Oyuncu kopyalamak yerine yeni bir şey yazmaya başladı.
      cancelCopy()
    end
  end
end

---------------------------------------------------------------------------
-- Cevap bağlantıları: haritada göster, gruba yaz, sesli oku
---------------------------------------------------------------------------

-- Cevap metni oyunda gösterilmek için "|" yerine "||" taşır; sohbet ve ses için düz metin.
local function plainAnswer(text)
  return clean((tostring(text or ""):gsub("||", "/")))
end

-- Bölge adı -> harita kimliği. Oyuncunun bulunduğu dünyanın bütün haritaları bir kez taranır.
local mapIndex
local ZONE_TYPE = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3

local function indexMaps()
  mapIndex = {}
  if not (C_Map and C_Map.GetMapInfo and C_Map.GetMapChildrenInfo) then
    return
  end
  local function add(id, name, mapType)
    if type(name) ~= "string" or name == "" then
      return
    end
    local key = name:lower()
    local before = mapIndex[key]
    -- Aynı adlı kat/zindan haritaları yerine bölgeyi tercih et.
    if not before or (mapType == ZONE_TYPE and before.type ~= ZONE_TYPE) then
      mapIndex[key] = { id = id, type = mapType }
    end
  end
  local top = C_Map.GetBestMapForUnit("player")
  for _ = 1, 10 do
    local info = top and C_Map.GetMapInfo(top)
    if not info or not info.parentMapID or info.parentMapID == 0 then
      break
    end
    top = info.parentMapID
  end
  -- 946 evren, 947 Azeroth, 1414 Kalimdor, 1415 Doğu Krallıkları
  for _, root in ipairs({ top or 946, 946, 947, 1414, 1415 }) do
    local info = C_Map.GetMapInfo(root)
    if info then
      add(root, info.name, info.mapType)
      for _, child in ipairs(C_Map.GetMapChildrenInfo(root, nil, true) or {}) do
        add(child.mapID, child.name, child.mapType)
      end
    end
  end
end

local function findMap(name)
  if not mapIndex or next(mapIndex) == nil then
    safe(indexMaps)
  end
  local key = strtrim(tostring(name or "")):lower()
  if key == "" or not mapIndex then
    return nil
  end
  if mapIndex[key] then
    return mapIndex[key].id
  end
  -- "Elwynn" ya da "Elwynn Forest (Goldshire)" gibi yarım/uzun adlar
  local best
  for k, v in pairs(mapIndex) do
    if #k >= 4 and (k:find(key, 1, true) or key:find(k, 1, true)) then
      if not best or (v.type == ZONE_TYPE and best.type ~= ZONE_TYPE) then
        best = v
      end
    end
  end
  return best and best.id
end

-- Görev defterindeki sırası (yoksa nil).
local function questIndex(id)
  if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
    return C_QuestLog.GetLogIndexForQuestID(id)
  end
  if GetQuestLogIndexByID then
    local i = GetQuestLogIndexByID(id)
    return (i and i > 0) and i or nil
  end
end

-- Görevi takibe alır, haritada seçili açar. focus: yön oku da göreve döner
-- (oyunun kendi görev odağı). Haritada göster'den gelince ok Claude'un noktasında kalır.
-- noWatch: only open it in the quest log (triage "drop": the player abandons it there).
local function selectQuest(q, focus, noWatch)
  local index = questIndex(q.id)
  if not index then
    display("sys", "\"" .. q.title .. L"\" artık görev defterinde değil.")
    return false
  end
  if not noWatch then
    if C_QuestLog and C_QuestLog.AddQuestWatch then
      pcall(C_QuestLog.AddQuestWatch, q.id)
    elseif AddQuestWatch then
      pcall(AddQuestWatch, index)
    end
  end
  if focus and C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
    pcall(C_SuperTrack.SetSuperTrackedQuestID, q.id)
  end
  if not InCombatLockdown() then
    if QuestMapFrame_OpenToQuestDetails then
      pcall(QuestMapFrame_OpenToQuestDetails, q.id)
    elseif QuestLog_OpenToQuest then
      pcall(QuestLog_OpenToQuest, index)
    elseif SelectQuestLogEntry and QuestLogFrame and ShowUIPanel then
      SelectQuestLogEntry(index)
      pcall(ShowUIPanel, QuestLogFrame)
    end
  end
  return true
end

-- "Haritada göster" noktası hangi görevle ilgili: etiket görevin adında ya da bir
-- hedefinde geçiyorsa o; yoksa soruya eklenmiş görev; yoksa cevapta adı geçen ilk görev.
local function questForPoint(entry, p)
  local list = entry.q or {}
  if #list == 0 then
    return nil
  end
  local label = strtrim((p.label or ""):lower())
  if #label >= 4 then
    local log = safe(questLog) or {}
    for _, info in ipairs(list) do
      local title = info.title:lower()
      if title:find(label, 1, true) or label:find(title, 1, true) then
        return info
      end
      for _, q in ipairs(log) do
        if q.id == info.id then
          for _, o in ipairs(q.objectives) do
            local target = o:lower():match("^(.-):") or o:lower()
            if target:find(label, 1, true) or (#target >= 4 and label:find(target, 1, true)) then
              return info
            end
          end
        end
      end
    end
  end
  for _, info in ipairs(list) do
    if info.attached then
      return info
    end
  end
  return list[1]
end

local function showOnMap(p, entry)
  local label = (p.label ~= "" and p.label) or p.map
  local mapID = findMap(p.map)
  if not mapID then
    display("sys", string.format(L"\"%s\" haritada bulunamadı. Koordinat: %.1f, %.1f", p.map, p.x, p.y))
    return
  end
  local quest = entry and questForPoint(entry, p)
  local x, y = p.x / 100, p.y / 100
  local done = {}
  if TomTom and TomTom.AddWaypoint then
    if pcall(TomTom.AddWaypoint, TomTom, mapID, x, y, { title = label, from = "ClaudeChat", persistent = false }) then
      done[#done + 1] = L"TomTom oku"
    end
  end
  if C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
    local can = true
    if C_Map.CanSetUserWaypointOnMap then
      local ok, result = pcall(C_Map.CanSetUserWaypointOnMap, mapID)
      can = ok and result
    end
    if can and pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(mapID, x, y)) then
      if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
      end
      done[#done + 1] = L"harita işareti ve yön oku"
    end
  end
  -- İlgili görev: takibe al ve haritada seçili aç. Görevin haritası noktanınkinden
  -- farklıysa (ör. teslim başka bölgede) harita noktanın bölgesinde açılır.
  local questMap = quest and GetQuestUiMapID and GetQuestUiMapID(quest.id)
  local sameMap = quest and (not questMap or questMap == 0 or questMap == mapID)
  local selected = false
  if quest and sameMap then
    selected = selectQuest(quest, false)
  elseif quest then
    local index = questIndex(quest.id)
    if index and C_QuestLog and C_QuestLog.AddQuestWatch then
      pcall(C_QuestLog.AddQuestWatch, quest.id)
    elseif index and AddQuestWatch then
      pcall(AddQuestWatch, index)
    end
  end
  if not selected and not InCombatLockdown() then
    if OpenWorldMap then
      pcall(OpenWorldMap, mapID)
    elseif WorldMapFrame and ShowUIPanel then
      pcall(ShowUIPanel, WorldMapFrame)
      if WorldMapFrame.SetMapID then
        pcall(WorldMapFrame.SetMapID, WorldMapFrame, mapID)
      end
    end
  end
  local questNote = quest and (L" Görev seçildi ve takipte: " .. quest.title .. ".") or ""
  if #done > 0 then
    display("sys", string.format(L"%s (%.1f, %.1f): %s kondu.%s", label, p.x, p.y, table.concat(done, L" ve "), questNote))
  else
    display("sys", string.format(L"%s: harita açıldı; bu oyun sürümü işaret koymaya izin vermiyor. Koordinat %.1f, %.1f.%s", label, p.x, p.y, questNote))
  end
end

local SendChat = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
local CHANNEL_NAMES = { RAID = "raide", PARTY = "gruba", INSTANCE_CHAT = "zindan grubuna", GUILD = "guild'e" }
local sayArmed

-- UTF-8 harfleri bölmeden en fazla maxBytes baytlık parçalar.
local function chunks(text, maxBytes)
  local out, line = {}, ""
  for word in text:gmatch("%S+") do
    if line == "" then
      line = word
    elseif #line + 1 + #word <= maxBytes then
      line = line .. " " .. word
    else
      out[#out + 1] = line
      line = word
    end
    while #line > maxBytes do
      local cut = maxBytes
      while cut > 1 and (line:byte(cut + 1) or 0) >= 128 and (line:byte(cut + 1) or 0) < 192 do
        cut = cut - 1
      end
      out[#out + 1] = line:sub(1, cut)
      line = line:sub(cut + 1)
    end
  end
  if line ~= "" then
    out[#out + 1] = line
  end
  return out
end

-- Sol tık: grup/raid/zindan grubu; sağ tık: guild. Yanlışlıkla gitmesin diye iki tık.
local function sendToGroup(entry, button)
  local channel
  if button == "RightButton" then
    if IsInGuild and IsInGuild() then
      channel = "GUILD"
    end
  elseif IsInRaid and IsInRaid() then
    channel = "RAID"
  elseif IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
    channel = "INSTANCE_CHAT"
  elseif IsInGroup and IsInGroup() then
    channel = "PARTY"
  end
  if not channel then
    setStatus(button == "RightButton" and L"Bir guild'de değilsin." or L"Grupta değilsin. (Sağ tık: guild'e yaz.)", 1, 0.6, 0.2)
    return
  end
  local key = entry.n .. channel
  if sayArmed ~= key then
    sayArmed = key
    setStatus(L"Cevabı " .. CHANNEL_NAMES[channel] .. L" yazmak için bağlantıya tekrar tıkla.", 1, 0.82, 0)
    C_Timer.After(4, function()
      if sayArmed == key then
        sayArmed = nil
        readyStatus()
      end
    end)
    return
  end
  sayArmed = nil
  local parts = chunks("Claude: " .. plainAnswer(entry.t), 250)
  if #parts > 4 then
    parts = { parts[1], parts[2], parts[3], parts[4] .. " ..." }
  end
  for i, msg in ipairs(parts) do
    C_Timer.After((i - 1) * 0.7, function()
      pcall(SendChat, msg, channel)
    end)
  end
  setStatus(L"Cevap " .. CHANNEL_NAMES[channel] .. L" yazıldı.", 0.45, 0.9, 0.45)
end

-- Uygulama Windows'un Türkçe sesiyle okur (oyunun kendi sesleri arasında Türkçe yok).
local function readAloud(entry)
  if K:VoiceAvailable() and K:SendCommand("oku", plainAnswer(entry.t)) then
    setStatus(L"Uygulama cevabı sesli okuyor. Durdurmak için: \"Sesi durdur\" düğmesi.", 0.55, 0.8, 1)
  else
    setStatus(L"Sesli okuma için uygulamada \"Görünmez gönderim\" kurulu olmalı.", 1, 0.6, 0.2)
  end
end

-- Uygulamanın okumasını keser (elle istenen ya da "Cevapları sesli oku" ile kendiliğinden başlayan).
local function stopSpeech()
  if K:SendCommand("sus", "") then
    setStatus(L"Sesli okuma durduruldu.", 0.8, 0.8, 0.8)
    return true
  end
  setStatus(L"Durdurmak için uygulamada \"Görünmez gönderim\" kurulu olmalı.", 1, 0.6, 0.2)
  return false
end

local function onLink(_, data, _, button)
  local kind, n, extra = tostring(data or ""):match("^addon:claudechat:(%a+):(%d+):(%d+)")
  if not kind then
    return
  end
  local dragged = Feat.dragLink
  if dragged and dragged.data == data and GetTime() - dragged.at < 1 then
    Feat.dragLink = nil -- bu basış sürüklemede zaten tık sayıldı
    return
  end
  if kind == "test" then
    Feat.linkClicked("pencere") -- /ai test
    return
  end
  if kind == "reload" then
    Feat.reload()
    return
  end
  if kind == "barundo" then
    Feat.undoBar()
    return
  end
  if kind == "help" then
    Feat.openHelp(true)
    return
  end
  local entry, entrySession = findEntry(tonumber(n))
  if not entry then
    return
  end
  if kind == "wp" then
    local p = entry.p and entry.p[tonumber(extra)]
    if p then
      if entry.q == nil then
        -- Bu sürümden önceki cevaplar: ilgili görevi cevabın metninden bul.
        entry.q = safe(relatedQuests, nil, entry.t) or {}
      end
      showOnMap(p, entry)
    end
  elseif kind == "quest" then
    local q = entry.q and entry.q[tonumber(extra)]
    if q and selectQuest(q, true) then
      display("sys", "\"" .. q.title .. L"\" seçildi: takipte, haritada açık, yön oku görevin hedefinde.")
    end
  elseif kind == "say" then
    sendToGroup(entry, button)
  elseif kind == "more" then
    Feat.moreMenu(entry, entrySession)
  elseif kind == "tts" then
    readAloud(entry)
  elseif kind == "macro" then
    local m = entry.m and entry.m[tonumber(extra)]
    if m then
      Feat.makeMacro(m)
    end
  elseif kind == "bar" then
    Feat.placeBar(entry)
  elseif kind == "ask" then
    Feat.askNext(entry, tonumber(extra))
  elseif kind == "star" then
    Feat.star(entry, entrySession)
  elseif kind == "tag" then
    Feat.editTags(entry, entrySession)
  elseif kind == "copy" then
    Feat.copy(entry)
  end
end

local function onLinkEnter(_, data)
  local kind = tostring(data or ""):match("^addon:claudechat:(%a+):")
  Feat.overLink = kind and data or nil -- sohbet alanındaki sürükleme bunu tık sayar
  if kind == "say" and not sayArmed then
    setStatus(L"Sol tık: gruba / raide yaz. Sağ tık: guild'e yaz.", 0.8, 0.8, 0.8)
  elseif kind == "wp" then
    setStatus(L"Haritada işaret koyar ve haritayı açar.", 0.8, 0.8, 0.8)
  elseif kind == "macro" then
    setStatus(L"Makroyu oluşturur ve imlece verir: eylem çubuğuna bırak.", 0.8, 0.8, 0.8)
  elseif kind == "bar" then
    setStatus(L"Ana eylem çubuğundaki tuşlara yerleştirir (dövüş dışında). Eski düzen yedeklenir, Geri al ile döner.", 0.8, 0.8, 0.8)
  elseif kind == "barundo" then
    setStatus(L"Son dizilimden önceki eylem çubuğunu geri koyar.", 0.8, 0.8, 0.8)
  elseif kind == "ask" then
    setStatus(L"Bu soruyu bu sohbette Claude'a sorar.", 0.8, 0.8, 0.8)
  elseif kind == "star" then
    setStatus(L"Cevabı yıldızlar (bir daha tık: kaldırır). Hepsi soldaki Yıldızlılar penceresinde.", 0.8, 0.8, 0.8)
  elseif kind == "tag" then
    setStatus(L"Etiket ver (farm, makro, zindan...): Yıldızlılar'da etikete göre süzülür.", 0.8, 0.8, 0.8)
  elseif kind == "copy" then
    setStatus(L"Cevabı seçili hâlde bir kutuda açar: Ctrl+C ile kopyala.", 0.8, 0.8, 0.8)
  elseif kind == "quest" then
    setStatus(L"Görevi seçer: takibe alır, görev defterinde açar, yön okunu ona çevirir.", 0.8, 0.8, 0.8)
  elseif kind == "tts" then
    setStatus(L"Cevabı bilgisayarda sesli okur.", 0.8, 0.8, 0.8)
  elseif kind == "more" then
    setStatus(L"Etiketle, gruba ya da guild'e yaz, sesli oku.", 0.8, 0.8, 0.8)
  elseif kind == "help" then
    setStatus(L"Yardım penceresini açar.", 0.8, 0.8, 0.8)
  elseif kind == "reload" then
    setStatus(L"Arayüzü yeniden yükler (/reload).", 0.8, 0.8, 0.8)
  end
end

local function onLinkLeave(_, data)
  if data and Feat.overLink and data ~= Feat.overLink then
    return -- önceki linkten çıkış yenisine girişten sonra geldi: yeni linkin açıklaması kalsın
  end
  Feat.overLink = nil
  if not sayArmed then
    readyStatus()
  end
end

---------------------------------------------------------------------------
-- Görev ekle ve hazır sorular menüleri
---------------------------------------------------------------------------

local MENU_ROW = 18

local function openMenu(anchor, items)
  if not menu then
    menu = CreateFrame("Frame", "ClaudeChatMenu", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    menu:SetFrameStrata("DIALOG")
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    makeBackdrop(menu, 0.95)
    menu.buttons = {}
    -- Başka bir yere tıklanınca kapan (olay yoksa Escape ya da düğme kapatır).
    pcall(menu.RegisterEvent, menu, "GLOBAL_MOUSE_DOWN")
    menu:SetScript("OnEvent", function(self)
      if self:IsShown() and not self:IsMouseOver() and not (self.anchor and self.anchor:IsMouseOver()) then
        self:Hide()
      end
    end)
    tinsert(UISpecialFrames, "ClaudeChatMenu")
  end
  if menu:IsShown() and menu.anchor == anchor then
    menu:Hide()
    return
  end
  menu.anchor = anchor
  local width = 180
  for i, item in ipairs(items) do
    local b = menu.buttons[i]
    if not b then
      b = CreateFrame("Button", nil, menu)
      b:SetHeight(MENU_ROW)
      b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      local hl = b:CreateTexture(nil, "HIGHLIGHT")
      hl:SetAllPoints()
      hl:SetColorTexture(1, 1, 1, 0.1)
      b.text = b:CreateFontString(nil, "OVERLAY")
      b.text:SetFontObject(buttonFontHighlight)
      b.text:SetPoint("LEFT", 6, 0)
      b.text:SetJustifyH("LEFT")
      b.text:SetWordWrap(false)
      menu.buttons[i] = b
    end
    b.text:SetWidth(0)
    b.text:SetText(item.text)
    local c = item.color or { 1, 1, 1 }
    b.text:SetTextColor(c[1], c[2], c[3])
    b:SetScript("OnClick", function(_, mouse)
      menu:Hide()
      if item.onClick then
        item.onClick(mouse)
      end
    end)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", 6, -6 - (i - 1) * MENU_ROW)
    b:Show()
    width = math.max(width, b.text:GetStringWidth() + 28)
  end
  for i = #items + 1, #menu.buttons do
    menu.buttons[i]:Hide()
  end
  width = math.min(width, 460)
  for i = 1, #items do
    menu.buttons[i]:SetWidth(width - 12)
    menu.buttons[i].text:SetWidth(width - 24)
  end
  menu:SetSize(width, #items * MENU_ROW + 12)
  menu:ClearAllPoints()
  menu:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 2)
  menu:Show()
end

local GREY = { 0.6, 0.6, 0.6 }

-- Kutunun başına "[Görev: ad]" ya da "[Çanta]" yazar; soru gidince içeriği bağlama eklenir.
-- İngilizce arayüzün işaretleri ("[Quest: ad]", "[Bags]"...) bağlamda Türkçeleriyle aynı.
function Feat.trTokens(raw)
  return (tostring(raw or ""):gsub("%[Quest: ", "[Görev: "):gsub("%[Bags%]", "[Çanta]")
    :gsub("%[Bank%]", "[Banka]"):gsub("%[My characters%]", "[Karakterlerim]"):gsub("%[Auction%]", "[Müzayede]"))
end

local function insertToken(token, note)
  if state == "copy" then
    input:SetText("")
    cancelCopy()
  end
  local text = input:GetText() or ""
  if not text:find(token, 1, true) then
    input:SetText(token .. text)
  end
  input:SetFocus()
  input:SetCursorPosition(#input:GetText())
  setStatus(note, 0.55, 0.8, 1)
end

local function insertQuest(q)
  insertToken(L"[Görev: " .. q.title .. "] ", (q.track and L"Takip ettiğin görev eklendi" or L"Görev eklendi")
    .. L": metni ve hedefleri soruyla gider. Sorunu yaz, Enter'a bas.")
end

local function questMenu()
  local items = {
    {
      text = L"Çantanın tamamı",
      onClick = function()
        insertToken(L"[Çanta] ", L"Çanta eklendi: çantadaki bütün eşyalar soruyla gider. Sorunu yaz, Enter'a bas.")
      end,
    },
    {
      text = L"Banka",
      onClick = function()
        insertToken(L"[Banka] ", L"Banka eklendi: bankadaki eşyalar (son açtığında gördüğü hâliyle) soruyla gider.")
      end,
    },
    {
      text = L"Karakterlerim",
      onClick = function()
        insertToken(L"[Karakterlerim] ", L"Karakterlerin eklendi: her karakterin seviyesi, parası, çantası ve bankası soruyla gider.")
      end,
    },
    {
      -- Only reads the player's own search in the auction window (Feat.AH); never searches.
      text = L"Müzayede sonuçları" .. (Feat.AH and Feat.AH.open and "" or L"  |cff999999(müzayede penceresi açık değil)|r"),
      onClick = function()
        insertToken(L"[Müzayede] ", string.format(L"Müzayede eklendi: müzayede penceresinde yaptığın aramanın ilk %d sonucu statlarıyla soruyla gider (ör. \"1 altının altında bana en iyi yay hangisi?\"). Sayı: Ayarlar > Müzayede sonuçları.", Feat.AH.limit()))
      end,
    },
    { text = L"Görevler:", color = GREY },
  }
  -- Takip ettiğin görevler başta ve işaretli (yön oku olan en başta), sonra defterin sırası.
  local quests = safe(questLog) or {}
  local rank = { focus = 1, watch = 2 }
  for i, q in ipairs(quests) do
    q.order, q.track = i, safe(Feat.questTrack, q.id)
  end
  table.sort(quests, function(a, b)
    local ra, rb = rank[a.track] or 3, rank[b.track] or 3
    if ra ~= rb then
      return ra < rb
    end
    return a.order < b.order
  end)
  for i = 1, math.min(#quests, MAX_QUESTS) do
    local q = quests[i]
    -- İşaret başta: uzun görev adı menüde kesilse de görünsün.
    local mark = q.track == "focus" and L"|cffffd200takip ediliyor (ok bunda):|r "
      or q.track == "watch" and L"|cff59e659takip ediliyor:|r " or ""
    -- Triage mark first, the level in the game's difficulty color, group / elite after the title.
    local tri = Feat.Triage and safe(Feat.Triage.mark, q.id) or ""
    local hex = Feat.QUEST_HEX[q.color or ""]
    -- The color is also said in words where it matters (not only by color): hard and gray quests.
    local word = (q.color == "red" or q.color == "orange") and (" " .. L"zor") or q.color == "gray" and (" " .. L"gri") or ""
    local level = hex and ("|cff" .. hex .. "[" .. (q.level or "?") .. word .. "]|r") or ("[" .. (q.level or "?") .. word .. "]")
    local tags = (q.group and string.format(L" [grup %d]", q.group) or "")
      .. (q.elite and L" [elit]" or q.tag and (" [" .. q.tag .. "]") or "")
    items[#items + 1] = {
      text = string.format("%s%s%s %s%s%s", tri, mark, level, q.title, tags, q.done and L"  (teslime hazır)" or ""),
      onClick = function(mouse)
        if mouse == "RightButton" then
          selectQuest(q, false, true) -- only opens it in the quest log; abandoning is the player's
        else
          insertQuest(q)
        end
      end,
    }
  end
  if #quests == 0 then
    items[#items + 1] = { text = L"  (görev defterin boş)", color = GREY }
  else
    if #quests >= 2 and Feat.Triage then
      items[#items + 1] = {
        text = L"Defterimi ayıkla: şimdi / sonra / grup / bırak",
        color = { 0.45, 0.9, 0.45 },
        onClick = function()
          Feat.Triage.ask()
        end,
      }
    end
    items[#items + 1] = { text = L"(Sağ tık: görevi oyunun görev defterinde aç)", color = GREY }
  end
  openMenu(questButton, items)
end

local function quickMenu()
  local items = {}
  for _, q in ipairs(QUICK_QUESTIONS) do
    items[#items + 1] = {
      text = q[1],
      onClick = function()
        ask(q[2])
      end,
    }
  end
  -- Same guide question as the batch suggestion, any time a quest is ready to turn in.
  local ready, free = Feat.readyQuests()
  if #ready > 0 then
    items[#items + 1] = {
      text = string.format(L"Rehber: teslimleri sırala (%d hazır)", #ready),
      onClick = function()
        ask(Feat.batchQuestion(ready, free))
      end,
    }
  end
  DB.quick = DB.quick or {}
  for i, text in ipairs(DB.quick) do
    items[#items + 1] = {
      text = utf8sub(text, 60),
      color = COLORS.you,
      onClick = function(mouse)
        if mouse == "RightButton" then
          table.remove(DB.quick, i)
          setStatus(L"Hazır soru silindi.")
        else
          ask(text)
        end
      end,
    }
  end
  if Feat.Stable and Feat.Stable.isHunter() then
    items[#items + 1] = {
      text = L"Avcı: hangi hayvanı ehlileştireyim?",
      onClick = function()
        ask(L"Bu bölgede ve yakınında seviyeme uygun hangi hayvanı ehlileştireyim? Her biri pet'ime hangi yeteneği ve rütbeyi öğretir (Bite, Claw, Dash, Cower...), pet'imin bildikleriyle karşılaştır; nerede bulunur, ne zaman ehlileştirebilirim?")
      end,
    }
  end
  if Feat.ChatLog and #Feat.ChatLog.lines > 0 then
    items[#items + 1] = {
      text = string.format(L"Guild / grup sohbetini özetle (%d satır)", #Feat.ChatLog.lines),
      color = { 0.55, 0.8, 1 },
      onClick = function()
        Feat.ChatLog.ask("")
      end,
    }
  end
  if Feat.Phrase then
    items[#items + 1] = {
      text = L"İfadeler: hazır İngilizce cümleler ›",
      color = { 0.55, 0.8, 1 },
      onClick = function()
        Feat.Phrase.menu()
      end,
    }
  end
  local typed = state ~= "copy" and clean(input:GetText() or "") or ""
  if typed ~= "" then
    items[#items + 1] = {
      text = L"+ Kutudaki yazıyı hazır soru yap",
      color = { 0.45, 0.9, 0.45 },
      onClick = function()
        table.insert(DB.quick, typed)
        setStatus(L"Hazır sorulara eklendi. Silmek için menüde üstüne sağ tıkla.", 0.45, 0.9, 0.45)
      end,
    }
  elseif #DB.quick == 0 then
    items[#items + 1] = { text = L"(Kutuya bir soru yazıp buradan kendi hazır sorunu ekleyebilirsin)", color = GREY }
  else
    items[#items + 1] = { text = L"(Kendi sorunu silmek için üstüne sağ tıkla)", color = GREY }
  end
  openMenu(quickButton, items)
end

-- "Daha fazla ›" under an answer: the less used actions in one menu. Posting keeps its two clicks
-- (the first one only arms it; open the menu again and click once more).
function Feat.moreMenu(entry, session)
  openMenu(quickButton, {
    { text = L"Etiketle", onClick = function()
      Feat.editTags(entry, session)
    end },
    { text = L"Gruba / raide yaz", onClick = function()
      sendToGroup(entry, "LeftButton")
    end },
    { text = L"Guild'e yaz", onClick = function()
      sendToGroup(entry, "RightButton")
    end },
    { text = L"Sesli oku", onClick = function()
      readAloud(entry)
    end },
    { text = L"(Yazmak için iki kez seçilir: ilki yalnız hazırlar.)", color = { 0.6, 0.6, 0.6 } },
  })
end

---------------------------------------------------------------------------
-- Akıllı öneriler: oyunda bir şey olunca hazır soru önerilir (kendiliğinden sorulmaz)
---------------------------------------------------------------------------

local offers = {} -- en yenisi başta
local offerBar, offerText, minimapDot
local MAX_OFFERS = 5

local function updateOfferBar()
  if not offerBar then
    return
  end
  local o = offers[1]
  -- Şerit açılıp kapanınca mesaj alanı kısalıp uzar: en alttaysa en altta kalsın.
  local bottom = Feat.atBottom()
  if not o or DB.offers == false then
    offerBar:Hide()
    messages:SetPoint("BOTTOMRIGHT", toolbar, "TOPRIGHT", -10, 4)
    if minimapDot then
      minimapDot:Hide()
    end
    Feat.follow(bottom)
    Feat.updateMini()
    return
  end
  local more = #offers > 1 and string.format("  |cff999999(+%d)|r", #offers - 1) or ""
  offerText:SetText(o.text .. more)
  offerBar:Show()
  messages:SetPoint("BOTTOMRIGHT", offerBar, "TOPRIGHT", -10, 4)
  if minimapDot then
    minimapDot:SetShown(not frame:IsShown())
  end
  Feat.follow(bottom)
  Feat.updateMini()
end

-- key: aynı öneri ikinci kez gelirse eskisinin yerine geçer.
-- extra: soruyla bağlama eklenecek bilgi. run: soru sormak yerine çalışır (ör. zindan kartı).
-- quiet: oyuncunun yapmadığı bir şeyden doğan öneri (bekçiler); şeritte "Kaldığın yer"
-- önerisinin önüne geçmez, onun arkasına girer.
-- The kind of a suggestion key, for "do not show this again": "roll12-" -> roll, "reward123" ->
-- reward, "watch-talent" stays, "inn<place>" -> inn.
function Feat.offerKind(key)
  key = tostring(key or "")
  return key:match("^watch%-%a+") or (key:sub(1, 3) == "inn" and "inn") or key:match("^%a+") or key
end

local function offer(key, text, question, extra, run, quiet)
  if DB.offers == false or (DB.mutedOffers and DB.mutedOffers[Feat.offerKind(key)]) then
    return
  end
  for i = #offers, 1, -1 do
    if offers[i].key == key then
      table.remove(offers, i)
    end
  end
  local at = quiet and offers[1] and offers[1].key == "recap" and 2 or 1
  table.insert(offers, at, { key = key, text = text, question = question, extra = extra, run = run })
  while #offers > MAX_OFFERS do
    table.remove(offers)
  end
  updateOfferBar()
end

-- Şerit yalnız bir şey kalktıysa yeniden çizilir (toplu teslim her çanta olayında çağırır).
local function dropOffers(prefix)
  local removed = false
  for i = #offers, 1, -1 do
    if offers[i].key:find(prefix, 1, true) == 1 then
      table.remove(offers, i)
      removed = true
    end
  end
  if removed then
    updateOfferBar()
  end
end

local function offerAsk()
  local o = table.remove(offers, 1)
  updateOfferBar()
  if o then
    if o.run then
      o.run()
      return
    end
    Death.armed = o.key == "death" or nil -- ölüm önerisi: ölüm kaydı soruya eklenir
    Feat.extra = o.extra
    ask(o.question)
  end
end

-- x: dismiss; right click on x: never show this kind again (/ai oneriler sifirla brings them back).
local function offerDismiss(_, mouse)
  local o = table.remove(offers, 1)
  if o and mouse == "RightButton" then
    DB.mutedOffers = DB.mutedOffers or {}
    local kind = Feat.offerKind(o.key)
    DB.mutedOffers[kind] = o.text or kind
    for i = #offers, 1, -1 do
      if Feat.offerKind(offers[i].key) == kind then
        table.remove(offers, i)
      end
    end
    setStatus(L"Bu tür öneri bir daha gösterilmeyecek. Geri açmak için: /ai oneriler sifirla", 1, 0.82, 0)
  end
  updateOfferBar()
end

-- Hovering the suggestion bar: the waiting suggestions in order, and what the buttons do.
function Feat.offerQueueText()
  local rest = {}
  for i = 2, math.min(#offers, 5) do
    rest[#rest + 1] = utf8sub(tostring(offers[i].text or ""), 50)
  end
  local hint = L"Sor: soruyu sorar. x: kapatır; x'e sağ tık: bu türü bir daha gösterme."
  if #rest == 0 then
    return hint
  end
  return string.format(L"Sırada %d öneri daha: %s. ", #offers - 1, table.concat(rest, " · ")) .. hint
end

-- /ai oneriler: the muted suggestion kinds; /ai oneriler sifirla: show them all again.
function Feat.mutedCommand(arg)
  arg = strtrim(tostring(arg or "")):lower()
  frame:Show()
  showChat()
  if arg == "sifirla" or arg == "sıfırla" or arg == "reset" then
    DB.mutedOffers = nil
    display("sys", L"Kapatılan bütün öneri türleri yeniden açıldı.")
    return
  end
  local list = {}
  for kind, example in pairs(DB.mutedOffers or {}) do
    list[#list + 1] = type(example) == "string" and utf8sub(example, 50) or kind
  end
  table.sort(list)
  display("sys", #list == 0 and L"Kapatılmış öneri türü yok. (Öneriyi kapatan x'e sağ tıklarsan o tür bir daha gösterilmez.)"
    or (L"Bir daha gösterilmeyen öneri türleri: " .. table.concat(list, "; ") .. L". Geri açmak için: /ai oneriler sifirla"))
end

local function questTitle(questID)
  if not questID then
    return nil
  end
  if C_QuestLog and C_QuestLog.GetTitleForQuestID then
    local title = plain(C_QuestLog.GetTitleForQuestID(questID))
    if title and title ~= "" then
      return title
    end
  end
  for _, q in ipairs(safe(questLog) or {}) do
    if q.id == questID then
      return q.title
    end
  end
end

-- Görev hedefleri yeni bittiyse ("teslime hazır") öner. İlk çağrı yalnız durumu kaydeder.
local questDone
local function snapshotQuests()
  local initial = questDone == nil
  local now = {}
  for _, q in ipairs(safe(questLog) or {}) do
    if q.id then
      now[q.id] = q.done and true or false
      if questDone and q.done and questDone[q.id] == false then
        journal(string.format(L"'%s' görevinin hedeflerini bitirdi", q.title))
        offer(
          "done" .. q.id,
          q.title .. L" bitti: nereye teslim edeceğim?",
          L"[Görev: " .. q.title .. L"] Bu görevin hedeflerini bitirdim. Kime, nereye teslim edeceğim? Yönü ve mesafeyi söyle."
        )
      end
    end
  end
  questDone = now
  safe(Feat.batchCheck, initial)
  if Feat.Triage then
    safe(Feat.Triage.check, initial) -- quest log nearly full: "triage" suggestion
  end
end

-- Toplu teslim: iki ya da daha çok görev teslime hazırsa (ya da biri hazırken çantada en
-- fazla iki yer kaldıysa) tek tek "bitti" önerileri yerine tek satır: "N görev teslime hazır:
-- yolu planla". Tıklanınca "Rehber:" sorusu gider, Claude teslimleri, satıcıyı ve sıradaki
-- görevleri adımlara dizer; adımlar teslim edildikçe Guide.turnedIn ile işaretlenir.
-- Aynı sayı yeniden önerilmez (Feat.batchShown); sayı artınca yeniden çıkar. Çanta yüzünden
-- yeniden önerme en fazla BATCH_AGAIN saniyede bir. Ayar: DB.batchOffer. Öneri anahtarı "batch".
Feat.BATCH_BAGS, Feat.BATCH_MAX, Feat.BATCH_AGAIN = 2, 10, 10 * 60

function Feat.batchCheck(initial)
  if DB.batchOffer == false or DB.offers == false or not questDone then
    return -- questDone yoksa görev defteri henüz okunmadı (giriş)
  end
  if InCombatLockdown and InCombatLockdown() then
    -- Dövüşte sadaktaki ok her atışta çanta olayı doğurur: görev defteri dövüş bitince okunur
    -- (Feat.onEvent, PLAYER_REGEN_ENABLED). "initial" kaybolmasın.
    Feat.batchDeferred = (initial or Feat.batchDeferred == "initial") and "initial" or true
    return
  end
  -- Ertelenen bakış dövüş dışında ilk çalışan bakışta biter: Feat.later aynı anahtarlı bekleyen
  -- zamanlayıcıyı (ör. çanta olayının argümansız çağrısı) yeniden kurmaz, "initial" buradan okunur.
  initial = initial or Feat.batchDeferred == "initial"
  Feat.batchDeferred = nil
  local ready = {}
  for _, q in ipairs(safe(questLog) or {}) do
    if q.done and q.title and q.title ~= "" then
      ready[#ready + 1] = q.title
    end
  end
  local n = #ready
  local bags = Feat.Watch and Feat.Watch.readBags and safe(Feat.Watch.readBags)
  local free = type(bags) == "table" and tonumber(bags.free) or nil
  local tight = n >= 1 and free ~= nil and free <= Feat.BATCH_BAGS
  local last = Feat.batchShown
  local showing = false
  for _, o in ipairs(offers) do
    showing = showing or o.key == "batch"
  end
  if n < 2 and not tight then
    if showing then
      dropOffers("batch")
    end
    if last then
      last.n, last.tight = math.min(last.n, n), false
    end
    return
  end
  dropOffers("done") -- tek tek "bitti" önerilerinin yerine toplu öneri
  local now = time()
  local more = not last or n > last.n or (tight and not last.tight and now - (last.at or 0) >= Feat.BATCH_AGAIN)
  if initial or not more then
    if last then
      last.n, last.tight = math.min(last.n, n), last.tight and tight
    else
      Feat.batchShown = { n = n, tight = tight, at = now }
    end
    return
  end
  Feat.batchShown = { n = n, tight = tight, at = now }
  dropOffers("watch-bags") -- bekçinin "çanta" önerisi yerine bu çıkar
  local text
  if tight and n == 1 then
    text = free <= 0 and L"Görev teslime hazır, çantan dolu: yolu planla"
      or string.format(L"Görev teslime hazır, çantada %d yer: yolu planla", free)
  elseif tight and free <= 0 then
    text = string.format(L"%d görev teslime hazır, çantan dolu: yolu planla", n)
  elseif tight then
    text = string.format(L"%d görev teslime hazır, çantada %d yer: yolu planla", n, free)
  else
    text = string.format(L"%d görev teslime hazır: yolu planla", n)
  end
  offer("batch", text, Feat.batchQuestion(ready, free))
end

-- The "Rehber:" question that orders the turn-ins into a guide (the batch suggestion and
-- Quick questions > Order my turn-ins). ready: titles of the finished quests; free: bag slots.
function Feat.batchQuestion(ready, free)
  local list = {}
  for i = 1, math.min(#ready, Feat.BATCH_MAX) do
    list[i] = L"[Görev: " .. ready[i] .. "]"
  end
  local question = L"Rehber: Bu görevlerin hedeflerini bitirdim, teslime hazırlar: " .. table.concat(list, " ") .. ". "
  if free then
    question = question .. string.format(L"Çantamda %d boş yer var. ", free)
  end
  return question
    .. L"Teslimleri en kısa yol sırasına diz, her teslim adımına görevin adını yaz. Yolda satıcı ya da tamirci gerekiyorsa araya koy; teslimden sonra o NPC'lerden alınabilecek sıradaki görevleri de ekle."
end

-- Finished quests and free bag slots now (Quick questions menu).
function Feat.readyQuests()
  local ready = {}
  for _, q in ipairs(safe(questLog) or {}) do
    if q.done and q.title and q.title ~= "" then
      ready[#ready + 1] = q.title
    end
  end
  local bags = Feat.Watch and Feat.Watch.readBags and safe(Feat.Watch.readBags)
  return ready, type(bags) == "table" and tonumber(bags.free) or nil
end

-- Quest log triage: when the log is nearly full (FREE_LEFT free slots or fewer) one quiet
-- "triage" suggestion. Clicked (or "Defterimi ayıkla" in the Add menu), Claude tags every quest
-- now / later / group / drop (@gorev lines; the app's "tri" list). Tags are kept per character in
-- DB.triage[charKey()][questID] = { tag, note, at }, shown in the Add menu, the guide and the
-- context, and dropped when the quest is turned in or removed. "drop" only opens the quest in
-- the game's quest log (right click in the Add menu): the addon never abandons a quest.
-- No repeat for the same count; a higher count is offered again at most every AGAIN seconds.
-- Setting: DB.triageOffer. Offer key "triage".
Feat.Triage = { FREE_LEFT = 5, AGAIN = 30 * 60, MAX_DEFAULT = 20, MAX_TAGS = 30, KEEP = 14 * 24 * 3600,
  HEX = { now = "59e659", later = "6fb6ff", group = "ffd200", drop = "ff7060" } }

function Feat.Triage.label(tag)
  return tag == "now" and L"şimdi" or tag == "later" and L"sonra" or tag == "group" and L"grup"
    or tag == "drop" and L"bırak" or tostring(tag)
end

function Feat.Triage.list(create)
  local key = charKey()
  if create then
    DB.triage = DB.triage or {}
    DB.triage[key] = DB.triage[key] or {}
  end
  return DB.triage and DB.triage[key]
end

function Feat.Triage.get(id)
  id = tonumber(id)
  local t = id and Feat.Triage.list()
  local m = t and t[id]
  if type(m) == "table" and Feat.Triage.HEX[m.tag] then
    return m
  end
end

-- "|cff..[sonra]|r " in front of a quest name (empty without a tag).
function Feat.Triage.mark(id)
  local m = Feat.Triage.get(id)
  if not m then
    return ""
  end
  return "|cff" .. Feat.Triage.HEX[m.tag] .. "[" .. Feat.Triage.label(m.tag) .. "]|r "
end

-- Same by quest title (guide steps only know the title).
function Feat.Triage.markTitle(title)
  if type(title) ~= "string" or title == "" or not Feat.Triage.list() then
    return ""
  end
  for _, q in ipairs(safe(questLog) or {}) do
    if q.title == title then
      return Feat.Triage.mark(q.id)
    end
  end
  return ""
end

-- Quests in the log (headers not counted) and the most it can hold.
function Feat.Triage.counts()
  local n
  local count = (C_QuestLog and C_QuestLog.GetNumQuestLogEntries) or GetNumQuestLogEntries
  if type(count) == "function" then
    local ok, _, quests = pcall(count)
    n = ok and tonumber(quests) or nil
  end
  n = n or #(safe(questLog) or {})
  local max
  if C_QuestLog and type(C_QuestLog.GetMaxNumQuestsCanAccept) == "function" then
    local ok, v = pcall(C_QuestLog.GetMaxNumQuestsCanAccept)
    max = ok and tonumber(v) or nil
  end
  max = max or tonumber(MAX_QUESTLOG_QUESTS) or Feat.Triage.MAX_DEFAULT
  return n, max
end

function Feat.Triage.question()
  return L"Görev defterimi ayıkla: defterimdeki her görevi şimdi / sonra / grup / bırak diye etiketle. Seviyeme, sınıfıma, bulunduğum yere, görevin rengine ve grup ya da elit olup olmadığına bak; bırakmamı önerdiklerinin nedenini kısaca söyle."
end

-- The question asks for @gorev lines (request field "tri"): it starts like Feat.Triage.question.
function Feat.Triage.wanted(question)
  local l = tostring(question or ""):lower()
  if l:find("^%s*görev defterimi ayıkla") or l:find("^%s*sort my quest log") then
    return true
  end
  return nil
end

function Feat.Triage.ask()
  ask(Feat.Triage.question())
end

-- Tags the game no longer has (abandoned while the events were missed): only with an API that
-- knows, because quests under a collapsed header are missing from questLog() but still in the
-- log. Without it, tags older than KEEP seconds go (a quest abandoned and taken again later
-- would show its old tag otherwise).
function Feat.Triage.prune()
  local t = Feat.Triage.list()
  if not t then
    return
  end
  local onQuest = C_QuestLog and type(C_QuestLog.IsOnQuest) == "function" and C_QuestLog.IsOnQuest
  local old = time() - Feat.Triage.KEEP
  for id, m in pairs(t) do
    local ok, on = false, nil
    if onQuest then
      ok, on = pcall(onQuest, id)
    end
    local gone
    if ok and on ~= nil then
      gone = on == false
    else
      gone = type(m) ~= "table" or (tonumber(m.at) or 0) < old
    end
    if gone then
      t[id] = nil
    end
  end
end

function Feat.Triage.forget(id)
  local t = Feat.Triage.list()
  id = tonumber(id)
  if t and id then
    t[id] = nil
  end
end

function Feat.Triage.check(initial)
  local T = Feat.Triage
  if not initial then
    safe(T.prune)
  end
  if DB.offers == false or DB.triageOffer == false then
    return
  end
  local n, max = T.counts()
  if not n or not max or max <= 0 then
    return
  end
  local last = T.shown
  if n < 2 or n < max - T.FREE_LEFT then
    dropOffers("triage")
    if last then
      last.n = math.min(last.n, n)
    end
    return
  end
  local now = time()
  if initial and not last then
    T.shown = { n = n, at = 0 } -- at login: no offer; the next accepted quest may offer at once
    return
  end
  if last and (n <= last.n or now - (last.at or 0) < T.AGAIN) then
    last.n = math.min(last.n, n)
    return
  end
  T.shown = { n = n, at = now }
  offer("triage", string.format(L"Görev defterin dolmak üzere (%d/%d): ayıklayayım mı?", n, max), T.question(),
    nil, nil, true)
end

-- The app's "tri" list: { { id, tag, note } }. Only quests in the log now; a later run
-- overwrites a quest's tag, quests it does not name keep theirs.
function Feat.Triage.apply(list)
  if type(list) ~= "table" then
    return 0
  end
  local titles = {}
  for _, q in ipairs(safe(questLog) or {}) do
    if q.id then
      titles[q.id] = q.title
    end
  end
  local t
  local n, drops = 0, {}
  for _, e in ipairs(list) do
    local id = type(e) == "table" and tonumber(e.id)
    local tag = type(e) == "table" and e.tag
    if id and titles[id] and Feat.Triage.HEX[tag] and n < Feat.Triage.MAX_TAGS then
      local note = type(e.note) == "string" and strtrim((e.note:gsub("|", ""):gsub("%s+", " "))) or ""
      t = t or Feat.Triage.list(true)
      t[id] = { tag = tag, note = note ~= "" and utf8sub(note, 80) or nil, at = time() }
      n = n + 1
      if tag == "drop" then
        drops[#drops + 1] = titles[id]
      end
    end
  end
  if n == 0 then
    return 0
  end
  dropOffers("triage")
  display("sys", string.format(L"Etiketlenen görev: %d. Etiketler Ekle menüsünde, rehberde ve bağlamda görünür.", n))
  if #drops > 0 then
    display("sys", string.format(L"Bırakman önerilen görevler: %s. Ekle menüsünde görevin üstüne sağ tıkla: oyunun görev defterinde açılır, bırakmayı (Abandon Quest) sen yaparsın.",
      table.concat(drops, ", ")))
  end
  return n
end

function Feat.Triage.report(add)
  local n, max = Feat.Triage.counts()
  local group, elite, colored = 0, 0, 0
  for _, q in ipairs(safe(questLog) or {}) do
    group = group + (q.group and 1 or 0)
    elite = elite + (q.elite and 1 or 0)
    colored = colored + (q.color and 1 or 0)
  end
  local tagged = 0
  for _ in pairs(Feat.Triage.list() or {}) do
    tagged = tagged + 1
  end
  -- Which kind the 3rd value of GetQuestLogTitle is on this client (group size or tag text).
  local third = "-"
  if type(GetQuestLogTitle) == "function" and type(GetNumQuestLogEntries) == "function" then
    local ok, entries = pcall(GetNumQuestLogEntries)
    for i = 1, ok and tonumber(entries) or 0 do
      local okT, title, _, v, header = pcall(GetQuestLogTitle, i)
      if okT and title and not header then
        third = type(v) .. " " .. tostring(v)
        break
      end
    end
  end
  add("info", L"Görev etiketleri", string.format(L"defter %d/%d; grup %d, elit %d, renkli %d; ayıklama etiketi %d; GetQuestLogTitle 3. değer: %s",
    n or 0, max or 0, group, elite, colored, tagged, third))
end

local lastZone, lastInstance, lastDeathOffer

local function markSeen(zone)
  DB.seenZones = DB.seenZones or {}
  local key = charKey()
  DB.seenZones[key] = DB.seenZones[key] or {}
  local seen = DB.seenZones[key][zone]
  DB.seenZones[key][zone] = true
  return seen
end

-- initial: oyuna girişte bulunulan bölge öneri doğurmaz, yalnız kaydedilir.
local function checkPlace(initial)
  local zone = plain(GetRealZoneText()) or ""
  if zone == "" then
    return
  end
  local inInstance, instanceType = IsInInstance()
  if inInstance and (instanceType == "party" or instanceType == "raid") then
    local name = (GetInstanceInfo and plain(GetInstanceInfo())) or zone
    if lastInstance ~= name then
      lastInstance = name
      journal(string.format(L"%s zindanına girdi", name))
      -- Zindan kartı: bosslar, tuzaklar, ganimet; bir kez hazırlanır, sonra hemen açılır.
      offer(
        "instance" .. name,
        name .. L": zindan kartını aç (bosslar, tuzaklar, ganimet)",
        nil,
        nil,
        function()
          Feat.card(name)
        end
      )
    end
    return
  end
  lastInstance = nil
  if lastZone == zone then
    return
  end
  lastZone = zone
  local seenBefore = markSeen(zone)
  if initial then
    return
  end
  journal(string.format(L"%s bölgesine girdi", zone))
  if not seenBefore then
    offer(
      "zone" .. zone,
      L"Yeni bölge: " .. zone .. L". Burada ne yapayım?",
      string.format(L"%s bölgesine ilk kez geldim. Seviyeme uygun burada hangi görevler, önemli NPC'ler, uçuş noktası ve tehlikeli yerler var?", zone)
    )
  end
end

local snapshotQueued
local function onGameEvent(event, ...)
  if event == "PLAYER_LEVEL_UP" then
    local level = tostring((...) or "?")
    journal(string.format(L"seviye %s oldu", level))
    C_Timer.After(1, function()
      safe(Remind.check) -- UnitLevel bir an sonra güncellenir
    end)
    local function levelOffer(extra)
      offer(
        "level" .. level,
        L"Seviye " .. level .. L" oldun: ne öğrenmeliyim, nerede kasmalıyım?",
        string.format(L"%s. seviyeye geldim. Sınıfım için bu seviyede hangi yetenek ve büyüleri öğrenmeliyim, en yakın eğitmen nerede? Harcanmamış yetenek puanım varsa nereye vermeliyim? Bu seviyede nerede kasmalıyım?", level),
        extra
      )
    end
    levelOffer(nil)
    -- A second later (talent points and the level have settled): what this level brings, as the
    -- suggestion's extra; only while the suggestion is still there.
    C_Timer.After(1, function()
      local card = safe(Feat.levelCard, tonumber(level))
      for _, o in ipairs(offers) do
        if o.key == "level" .. level then
          if card then
            levelOffer(card)
          end
          break
        end
      end
    end)
  elseif event == "QUEST_ACCEPTED" then
    dropOffers("chain") -- a new quest taken (maybe the follow-up itself)
    -- Classic: (defter sırası, görev id); yeni sürümler: (görev id)
    local a, b = ...
    local questID = b or a
    C_Timer.After(0.5, function()
      local title = questTitle(questID)
      if title then
        journal(string.format(L"'%s' görevini aldı", title))
        offer(
          "quest" .. questID,
          L"Yeni görev: " .. title .. L". Nasıl yapılır?",
          L"[Görev: " .. title .. L"] Bu görevi yeni aldım. Nasıl yapılır, nereye gitmeliyim, nelere dikkat etmeliyim?"
        )
      end
    end)
  elseif event == "QUEST_TURNED_IN" then
    local questID = ...
    journal(string.format(L"'%s' görevini teslim etti", questTitle(questID) or string.format(L"görev %s", tostring(questID))))
    safe(Guide.turnedIn, questID)
    dropOffers("done" .. tostring(questID))
    dropOffers("quest" .. tostring(questID))
    dropOffers("batch") -- toplu teslim başladı; sayı azaldıkça yeniden önerilmez
    if Feat.Triage then
      safe(Feat.Triage.forget, questID)
    end
    safe(Feat.chainOffer, questID, questTitle(questID)) -- "is there a follow-up?"
  elseif event == "QUEST_REMOVED" then
    -- Abandoned (or turned in): its triage tag goes. Missing on some clients (pcall'd register).
    if Feat.Triage then
      safe(Feat.Triage.forget, (...))
    end
  elseif event == "QUEST_LOG_UPDATE" then
    if not snapshotQueued then
      snapshotQueued = true
      C_Timer.After(1, function()
        snapshotQueued = false
        safe(snapshotQuests)
      end)
    end
  elseif event == "PLAYER_DEAD" then
    safe(Death.snapshot) -- son hasarlar ve ölüm anındaki durum ("neden öldüm?" için)
    local target = UnitExists("target") and plain(UnitName("target"))
    local where = plain(GetRealZoneText()) or "?"
    journal(target and string.format(L"öldü (%s, hedefi %s)", where, target) or string.format(L"öldü (%s)", where))
    if not lastDeathOffer or GetTime() - lastDeathOffer > 120 then
      lastDeathOffer = GetTime()
      offer(
        "death",
        L"Öldün: neden olabilir, nasıl kaçınırım?",
        L"Az önce öldüm (son olaylara ve bağlama bak). Neden olmuş olabilir, bir dahaki sefere nelere dikkat etmeliyim? Cesedime dönmek ya da ruh şifacısı için ne yapmalıyım?"
      )
    end
  elseif event == "ZONE_CHANGED_NEW_AREA" then
    C_Timer.After(1, function()
      safe(checkPlace, false)
      safe(Remind.check)
    end)
  elseif event == "PLAYER_ENTERING_WORLD" then
    C_Timer.After(2, function()
      safe(checkPlace, lastZone == nil)
    end)
  end
end

-- Görev ödülü önerisi: teslim penceresinde (QUEST_COMPLETE) birden fazla ödül varsa şeride
-- "hangisi daha iyi?" düşer; tıklanınca seçenekler, o yuvada giyilenle birlikte soruya eklenir.
-- Seçimi oyuncu yapar (GetQuestReward çağrılmaz). Eşya bilgisi ilk karede gelmeyebilir: yarım
-- saniye arayla en fazla üç deneme daha. Pencere kapanınca (QUEST_FINISHED) öneri kalkar.
function Feat.rewardOffer(try)
  try = try or 0
  if not Feat.rewardOpen then
    return
  end
  local text, missing = Feat.rewardText()
  if not text then
    return
  end
  if missing and try < 3 and C_Timer and C_Timer.After then
    C_Timer.After(0.5, function()
      safe(Feat.rewardOffer, try + 1)
    end)
    return
  end
  local id = 0
  if type(GetQuestID) == "function" then
    local ok, v = pcall(GetQuestID)
    id = ok and tonumber(v) or 0
  end
  offer(
    "reward" .. id,
    L"Ödül seç: hangisi bana daha iyi?",
    L"Görev ödülü seçenekleri bağlamda. Sınıfıma, seviyeme ve giydiklerime göre birini net seç, nedenini tek cümleyle söyle.",
    text
  )
end

function Feat.rewardEvent(event)
  if event == "QUEST_COMPLETE" then
    Feat.rewardOpen = true
    Feat.rewardOffer(0)
  elseif event == "QUEST_FINISHED" then
    Feat.rewardOpen = nil
    dropOffers("reward")
  end
end

local function startOffers()
  local f = CreateFrame("Frame")
  for _, e in ipairs({
    "PLAYER_LEVEL_UP", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "QUEST_LOG_UPDATE",
    "PLAYER_DEAD", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD",
    "QUEST_COMPLETE", "QUEST_FINISHED", -- görev ödülü seçici (Feat.rewardEvent)
  }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event, ...)
    if event == "QUEST_COMPLETE" or event == "QUEST_FINISHED" then
      safe(Feat.rewardEvent, event)
      return
    end
    safe(onGameEvent, event, ...)
  end)
  C_Timer.After(2, function()
    safe(snapshotQuests) -- başlangıç durumu: girişte "bitti" önerisi çıkmasın
    safe(checkPlace, true)
  end)
end

---------------------------------------------------------------------------
-- Sessiz bekçiler: pet'in mutluluğu, cephane, ekipman dayanıklılığı, çantadaki boş yer,
-- harcanmamış yetenek puanı. Claude'a sormadan okunur; eşik geçilince öneri şeridine tek
-- satır düşer (tıklanırsa bağlamla sorulur, tıklanmazsa hiçbir şey gitmez). Her kural
-- karakter başına en fazla yarım saatte bir önerilir (DB.watchSeen); durum düzelince öneri
-- şeritten kalkar. Dövüşte bakılmaz, dövüş bitince bakılır. Hiçbir şey satın alınmaz,
-- kullanılmaz. Ayar: DB.watchers. Öneri anahtarları "watch-<kural>".
-- (Dosya düzeyinde yeni yerel ad yok: hepsi Feat.Watch'ta.)
---------------------------------------------------------------------------

-- AMMO_LOW bir destenin (200) yarısı: tek deste taşıyan avcı ilk atışta uyarılmasın.
-- TALENT_WAIT: yeni yetenek puanı seviye önerisinde zaten soruluyor; bekçi yalnız bu kadar
-- süre harcanmadan kalırsa (ya da girişte) önerir.
-- MAX_NEW: bir bakışta en fazla bu kadar yeni öneri (girişte beş öneri birden şeridi doldurmasın);
-- kalanlar sıradaki bakışta (olayla ya da MORE_AFTER saniye sonra) kural sırasıyla gelir.
Feat.Watch = { COOLDOWN = 30 * 60, AMMO_LOW = 100, DURABILITY_LOW = 25, BAGS_LOW = 2, TALENT_WAIT = 10 * 60,
  MAX_NEW = 2, MORE_AFTER = 5 * 60 }

-- Menzilli silahın alt sınıfı (GetItemInfo'nun 13. değeri, sınıf 2 = silah) -> istediği cephane.
Feat.Watch.AMMO_WEAPONS = { [2] = "arrow", [18] = "arrow", [3] = "bullet" }

-- API _G'den alınıp korumalı çağrılır: bu istemcide yoksa ya da hata verirse nil.
function Feat.Watch.call(name, ...)
  local fn = _G[name]
  if type(fn) ~= "function" and type(C_PetInfo) == "table" then
    fn = C_PetInfo[name] -- WoW Forever'ın pet işlevleri
  end
  if type(fn) ~= "function" then
    return nil
  end
  local ok, a, b, c = pcall(fn, ...)
  if ok then
    return a, b, c
  end
end

-- Okuyucular durum tablosu döner; yoksa nil ve neden: "none" (gerekmiyor: pet yok,
-- silah cephane istemiyor...) ya da "api" (bu istemcide okunamıyor).
function Feat.Watch.readPet()
  local W = Feat.Watch
  if type(_G.GetPetHappiness) ~= "function" and not (type(C_PetInfo) == "table" and type(C_PetInfo.GetPetHappiness) == "function") then
    return nil, "api"
  end
  local hasUI = W.call("HasPetUI")
  if not W.call("UnitExists", "pet") or (type(_G.HasPetUI) == "function" and not hasUI) then
    return nil, "none"
  end
  local happy, damage = W.call("GetPetHappiness")
  if type(happy) ~= "number" then
    return nil, "none" -- mutluluğu olmayan pet (ör. büyücü cini)
  end
  return { happy = happy, damage = type(damage) == "number" and damage or nil }
end

function Feat.Watch.itemInfo(link)
  local info = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
  if type(info) ~= "function" or type(link) ~= "string" then
    return {}
  end
  -- r[1] = pcall sonucu; r[8] alt tür adı, r[13] sınıf, r[14] alt sınıf
  local r = { pcall(info, link) }
  return r[1] and r or {}
end

function Feat.Watch.readAmmo()
  local W = Feat.Watch
  if type(_G.GetInventoryItemCount) ~= "function" or type(_G.GetInventoryItemLink) ~= "function" then
    return nil, "api"
  end
  local ranged = W.call("GetInventoryItemLink", "player", 18)
  local _, class = W.call("UnitClass", "player")
  local need
  if type(ranged) == "string" then
    local r = W.itemInfo(ranged)
    if r[13] == 2 then
      need = W.AMMO_WEAPONS[r[14]] or false -- atılan silah, asa: cephane istemez
    elseif type(r[8]) == "string" and r[8] ~= "" then
      local sub = r[8]:lower()
      need = sub:find("bow") and "arrow" or sub:find("gun") and "bullet" or false
    end
  end
  if need == nil then -- silah henüz önbellekte değil: avcıysa cephane ister say
    need = type(ranged) == "string" and class == "HUNTER" and "any" or false
  end
  if not need then
    return nil, "none"
  end
  local ammo = W.call("GetInventoryItemLink", "player", 0)
  ammo = type(ammo) == "string" and ammo or nil
  -- hunter: azalan/eksik cephane yalnız avcıya önerilir (savaşçı, haydut yay/tüfeği çekmek için taşır)
  local state = { need = need, count = 0, name = ammo and ammo:match("%[(.-)%]") or nil, hunter = class == "HUNTER" }
  if not ammo then
    -- WoW Forever'da cephane yuvaya takılmaz, sadaktan/çantadan kullanılır: çantalardaki
    -- (sadak dahil) oklar/mermiler sayılır. Silaha uyan tür varsa o, yoksa öbür tür (uymuyor).
    local kinds = W.bagAmmo()
    local fit = need == "any" and (kinds.arrow.count >= kinds.bullet.count and kinds.arrow or kinds.bullet) or kinds[need]
    local other = need == "arrow" and kinds.bullet or need == "bullet" and kinds.arrow or nil
    state.bag = true
    if fit and fit.count > 0 then
      state.count, state.name = fit.count, fit.name
    elseif other and other.count > 0 then
      state.count, state.name, state.mismatch = other.count, other.name, true
    end
    return state
  end
  if ammo then
    state.count = tonumber((W.call("GetInventoryItemCount", "player", 0))) or 0
    local r = W.itemInfo(ammo)
    if need ~= "any" and r[13] == 6 then -- 6 = cephane; alt sınıf 2 ok, 3 mermi
      local kind = r[14] == 2 and "arrow" or r[14] == 3 and "bullet" or nil
      state.mismatch = kind ~= nil and kind ~= need or nil
    end
  end
  return state
end

-- Çantalardaki (sadak ve cephane kesesi dahil) ok ve mermiler: tür başına toplam adet ve en
-- büyük yığının adı. Cephane sınıfı 6; alt sınıf 2 ok, 3 mermi.
function Feat.Watch.bagAmmo()
  local W = Feat.Watch
  local kinds = { arrow = { count = 0 }, bullet = { count = 0 } }
  local numSlots = (C_Container and C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
  local itemInfo = C_Container and C_Container.GetContainerItemInfo
  if type(numSlots) ~= "function" then
    return kinds
  end
  for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
    local ok, n = pcall(numSlots, bag)
    for slot = 1, (ok and tonumber(n) or 0) do
      local link, count
      if type(itemInfo) == "function" then
        local okInfo, info = pcall(itemInfo, bag, slot)
        if okInfo and type(info) == "table" then
          link, count = info.hyperlink, info.stackCount
        end
      elseif type(_G.GetContainerItemInfo) == "function" then
        local okInfo, _, c, _, _, _, _, l = pcall(_G.GetContainerItemInfo, bag, slot)
        if okInfo then
          link, count = l, c
        end
      end
      if type(link) == "string" then
        local r = W.itemInfo(link)
        local kind = r[13] == 6 and (r[14] == 2 and "arrow" or r[14] == 3 and "bullet") or nil
        if kind then
          local k = kinds[kind]
          count = tonumber(count) or 1
          k.count = k.count + count
          if count > (k.biggest or 0) then
            k.biggest, k.name = count, link:match("%[(.-)%]")
          end
        end
      end
    end
  end
  return kinds
end

function Feat.Watch.ammoNoun(need)
  return need == "arrow" and L"ok" or need == "bullet" and L"mermi" or L"ok ya da mermi"
end

function Feat.Watch.readDurability()
  local W = Feat.Watch
  if type(_G.GetInventoryItemDurability) ~= "function" then
    return nil, "api"
  end
  local low
  for slot = 1, 18 do
    local cur, max = W.call("GetInventoryItemDurability", slot)
    if type(cur) == "number" and type(max) == "number" and max > 0 then
      local pct = math.floor(cur / max * 100)
      if not low or pct < low.pct then
        low = { pct = pct, slot = slot }
      end
    end
  end
  if not low then
    return nil, "none"
  end
  local link = W.call("GetInventoryItemLink", "player", low.slot)
  low.name = type(link) == "string" and link:match("%[(.-)%]") or nil
  -- Silah mı zırh mı: eşya sınıfı (2 silah, 4 zırh; kalkan zırhtır); önbellekte yoksa yuvaya
  -- göre (16 ana el, 18 menzilli silah; 17 yan el kalkan da olabilir: bilinmiyor).
  local class = W.itemInfo(link)[13]
  if class == 2 or class == 4 then
    low.weapon = class == 2
  elseif low.slot == 16 or low.slot == 18 then
    low.weapon = true
  elseif low.slot ~= 17 then
    low.weapon = false
  end
  return low
end

-- Yalnız genel çantalar: sadak ve özel çantaların (tür ~= 0) yeri sayılmaz.
function Feat.Watch.readBags()
  local getFree = (C_Container and C_Container.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
  if type(getFree) ~= "function" then
    return nil, "api"
  end
  local free, seen = 0, false
  for _, bag in ipairs(Feat.bagIDs()) do
    local ok, n, family = pcall(getFree, bag)
    if ok and type(n) == "number" and (family == nil or family == 0) then
      free, seen = free + n, true
    end
  end
  if not seen then
    return nil, "api"
  end
  return { free = free }
end

-- Hunter aspects (all ranks of Hawk, Monkey, Cheetah, Pack, Beast, Wild).
Feat.Watch.ASPECTS = { 13165, 14318, 14319, 14320, 14321, 14322, 25296, 13163, 5118, 13159, 13161, 20043, 20190 }

-- Hunter only: knows an aspect, and which one is on (aura spell ID, or the aura's name compared with
-- the aspects' names). "none" for other classes; "api" when no aura or spell API answers.
function Feat.Watch.readAspect()
  local W = Feat.Watch
  local _, class = W.call("UnitClass", "player")
  if class ~= "HUNTER" then
    return nil, "none"
  end
  local ids, names, known = {}, {}, false
  for _, id in ipairs(W.ASPECTS) do
    ids[id] = true
    local name = W.call("GetSpellInfo", id) or Feat.apiIn("C_Spell", "GetSpellName", id)
    if type(name) == "string" then
      names[name] = true
    end
    known = known or W.call("IsSpellKnown", id) == true or W.call("IsPlayerSpell", id) == true
  end
  local auraAPI = type(C_UnitAuras) == "table" and type(C_UnitAuras.GetAuraDataByIndex) == "function"
  if not auraAPI and type(_G.UnitBuff) ~= "function" then
    return nil, "api"
  end
  local active
  for i = 1, 40 do
    local name, spellId
    if auraAPI then
      local a = Feat.apiIn("C_UnitAuras", "GetAuraDataByIndex", "player", i, "HELPFUL")
      if type(a) ~= "table" then
        break
      end
      name, spellId = a.name, a.spellId
    else
      local r = { W.call("UnitBuff", "player", i) }
      if not r[1] then
        break
      end
      name, spellId = r[1], select(10, W.call("UnitBuff", "player", i))
    end
    if (spellId and ids[spellId]) or (type(name) == "string" and names[name]) then
      active = name or tostring(spellId)
      break
    end
  end
  return { known = known, active = active, resting = W.call("IsResting") and true or false,
    mounted = W.call("IsMounted") and true or false, dead = W.call("UnitIsDeadOrGhost", "player") and true or false }
end

function Feat.Watch.readTalent()
  local tp = safe(Feat.talentPoints)
  if not tp then
    return nil, "api"
  end
  return tp
end

-- Bağlama giden kısa satır (ayrıntılı karakter bilgisi açıkken her soruyla).
function Feat.Watch.supplyText()
  local W = Feat.Watch
  local parts = {}
  local a = safe(W.readAmmo)
  if a then
    parts[#parts + 1] = (a.name and string.format(L"cephane %d %s", a.count, a.name) or (a.bag and L"cephane yok" or L"cephane takılı değil"))
      .. (a.mismatch and string.format(L" (silaha uymuyor, %s gerekir)", W.ammoNoun(a.need)) or "")
  end
  local d = safe(W.readDurability)
  if d then
    parts[#parts + 1] = string.format(L"en düşük dayanıklılık %%%d (%s)", d.pct, d.name or "?")
  end
  local b = safe(W.readBags)
  if b then
    parts[#parts + 1] = string.format(L"genel çantalarda %d boş yer", b.free)
  end
  if #parts == 0 then
    return nil
  end
  return L"Malzeme: " .. table.concat(parts, "; ")
end

-- test(durum) -> şerit yazısı, soru (sorun yoksa nil). show(durum): /ai test satırı.
-- extra: ayrıntılı bilgi kapalıyken soruya eklenen satır. every: kendi bekleme süresi.
Feat.Watch.RULES = {
  {
    key = "pet",
    read = Feat.Watch.readPet,
    extra = function()
      return Feat.petText()
    end,
    test = function(s)
      if s.happy == 1 then
        return s.damage and string.format(L"Pet'in mutsuz (hasar %%%d): besle", s.damage) or L"Pet'in mutsuz: besle",
          L"[Çanta] Pet'im mutsuz, verdiği hasar düştü. Neyle beslemeliyim? Çantamda yediği bir yiyecek var mı, yoksa nereden bulurum?"
      end
    end,
    show = function(s)
      return string.format(L"mutluluk %d/3", s.happy)
    end,
    none = function()
      return L"pet yok"
    end,
  },
  {
    key = "ammo",
    read = Feat.Watch.readAmmo,
    extra = function()
      return Feat.Watch.supplyText()
    end,
    test = function(s)
      local W = Feat.Watch
      local noun = W.ammoNoun(s.need)
      if not s.name or s.count <= 0 then
        if not s.hunter then
          return nil -- avcı değil: menzilli silah çoğu zaman yalnız özellikleri için takılı
        end
        if s.bag then
          return string.format(L"Cephane bitti: çantanda %s yok", noun),
            string.format(L"Çantamda hiç %s kalmadı (silahım %s kullanıyor). Seviyeme uygun cephaneyi nereden alırım, en yakın satıcı nerede, kaç tane almalıyım?", noun, noun)
        end
        return L"Cephane takılı değil: menzilli silah ateş edemez",
          string.format(L"[Çanta] Menzilli silahıma takılı cephane yok (silahım %s kullanıyor). Çantamda uygun cephane var mı, yoksa en yakın nereden alırım?", noun)
      elseif s.mismatch and s.bag then
        return string.format(L"Çantandaki %s silahına uymuyor: %s gerekir", s.name, noun),
          string.format(L"Çantamdaki cephane (%s) silahıma uymuyor, silahım %s kullanıyor. Uygun cephaneyi nereden alırım?", s.name, noun)
      elseif s.mismatch then
        return string.format(L"%s silahına uymuyor: %s gerekir", s.name, noun),
          string.format(L"[Çanta] Takılı cephanem (%s) silahıma uymuyor, silahım %s kullanıyor. Çantamda uygun cephane var mı, yoksa en yakın nereden alırım?", s.name, noun)
      elseif s.hunter and s.count < W.AMMO_LOW then
        return string.format(L"Cephane azaldı: %d %s kaldı", s.count, s.name),
          string.format(L"Cephanem azaldı (%d %s kaldı, silahım %s kullanıyor). Seviyeme uygun cephaneyi nereden alırım, en yakın satıcı nerede, kaç tane almalıyım?", s.count, s.name, noun)
      end
    end,
    show = function(s)
      return s.name and string.format("%d %s", s.count, s.name) or (s.bag and L"çantada yok" or L"takılı değil")
    end,
    none = function()
      return L"silah cephane istemiyor"
    end,
  },
  {
    key = "durability",
    read = Feat.Watch.readDurability,
    extra = function()
      return Feat.Watch.supplyText()
    end,
    test = function(s)
      if s.pct < Feat.Watch.DURABILITY_LOW then
        local strip = s.weapon == true and L"Silahın %%%d: tamirci nerede?"
          or s.weapon == false and L"Zırhın %%%d: tamirci nerede?" or L"Ekipmanın %%%d: tamirci nerede?"
        return string.format(strip, s.pct),
          string.format(L"Ekipmanımın dayanıklılığı düştü, en kötüsü %s: %%%d. En yakın tamirci nerede, tamir yaklaşık ne tutar?", s.name or "?", s.pct)
      end
    end,
    show = function(s)
      return string.format(L"en düşük %%%d", s.pct)
    end,
    none = function()
      return L"dayanıklı eşya takılı değil"
    end,
  },
  {
    key = "bags",
    read = Feat.Watch.readBags,
    test = function(s)
      if s.free <= 0 then
        return L"Çantan dolu",
          L"[Çanta] Çantam doldu. Neyi satabilirim, neyi atabilirim, neyi bankaya koymalıyım?"
      elseif s.free <= Feat.Watch.BAGS_LOW then
        return string.format(L"Çantada %d yer kaldı", s.free),
          string.format(L"[Çanta] Çantamda yalnız %d boş yer kaldı. Neyi satabilirim, neyi atabilirim, neyi bankaya koymalıyım?", s.free)
      end
    end,
    show = function(s)
      return string.format(L"%d boş yer", s.free)
    end,
  },
  {
    key = "aspect",
    read = Feat.Watch.readAspect,
    test = function(s)
      if not s.known or s.active or s.resting or s.mounted or s.dead then
        return nil
      end
      return L"Aspect açık değil",
        L"Avcıyım ve hiçbir Aspect açık değil. Şu an hangi Aspect'i açmalıyım (Hawk, Monkey, Cheetah...)? Kısa söyle."
    end,
    show = function(s)
      return not s.known and L"Aspect bilinmiyor" or s.active and string.format(L"açık: %s", s.active) or L"Aspect açık değil"
    end,
    none = function()
      return L"avcı değil"
    end,
  },
  {
    key = "talent",
    read = Feat.Watch.readTalent,
    every = 2 * 60 * 60, -- bilerek bekletilen puan için daha seyrek
    test = function(s)
      local W = Feat.Watch
      if s.points <= 0 then
        W.talentSince = nil
        return nil
      end
      local now = time()
      -- Girişte bekleyen puan eski: hemen önerilebilir. Yeni puan (seviye atlayınca) önce
      -- TALENT_WAIT kadar bekler; seviye önerisi şeritteyken hiç önerilmez (o da soruyor).
      W.talentSince = W.talentSince or (W.login and now - W.TALENT_WAIT) or now
      if now - W.talentSince < W.TALENT_WAIT or W.shownPrefix("level") then
        return nil
      end
      -- With a talent plan the suggestion names the next planned talent and shows the plan
      -- on a click, without asking Claude.
      local planned = Feat.TalentPlan and safe(Feat.TalentPlan.offerText, s.points)
      if planned then
        return planned, nil, Feat.TalentPlan.command
      end
      return string.format(L"%d harcanmamış yetenek puanın var", s.points),
        string.format(L"%d harcanmamış yetenek puanım var. Sınıfıma ve seviyeme göre hangi ağaçta hangi yeteneğe vermeliyim?", s.points)
    end,
    show = function(s)
      local n = string.format(L"%d harcanmamış puan", s.points)
      return n .. " (" .. tostring(s.source) .. ")"
    end,
  },
}

function Feat.Watch.shown(key)
  for _, o in ipairs(offers) do
    if o.key == key then
      return true
    end
  end
  return false
end

function Feat.Watch.shownPrefix(prefix)
  for _, o in ipairs(offers) do
    if type(o.key) == "string" and o.key:find(prefix, 1, true) == 1 then
      return true
    end
  end
  return false
end

function Feat.Watch.check()
  local W = Feat.Watch
  if DB.watchers == false or DB.offers == false then
    return
  end
  if InCombatLockdown and InCombatLockdown() then
    W.deferred = true -- PLAYER_REGEN_ENABLED yeniden bakar
    return
  end
  W.deferred = nil
  DB.watchSeen = DB.watchSeen or {}
  local seen = DB.watchSeen[charKey()] or {}
  DB.watchSeen[charKey()] = seen
  local now = time()
  local added, held = 0, false
  for _, rule in ipairs(W.RULES) do
    local id = "watch-" .. rule.key
    local s = safe(rule.read)
    local text, question, run
    if rule.key == "pet" then
      W.lastHappy = s and s.happy or 0 -- onEvent mutluluk değişmedikçe yeniden baktırmaz
    end
    if s then
      text, question, run = safe(rule.test, s)
    end
    if text and rule.key == "bags" and W.shown("batch") then
      text = nil -- toplu teslim önerisi çantayı da söylüyor; ikisi birden çıkmasın
    end
    if not text then
      if W.shown(id) then
        dropOffers(id)
      end
    elseif not W.shown(id) and now - (seen[rule.key] or 0) >= (rule.every or W.COOLDOWN) then
      if added >= W.MAX_NEW then
        held = true -- bekleme süresi harcanmaz; sıradaki bakışta gelir
      else
        added = added + 1
        seen[rule.key] = now
        local extra = rule.extra and DB.richContext == false and safe(rule.extra) or nil
        offer(id, text, question, extra, run, true)
      end
    end
  end
  if held then
    Feat.later("watch-more", W.MORE_AFTER, W.check)
  end
end

function Feat.Watch.onEvent(event, unit, kind)
  local W = Feat.Watch
  if DB.watchers == false or DB.offers == false then
    return -- ayar açılınca kendisi bakar
  end
  if (event == "UNIT_HAPPINESS" or event == "UNIT_POWER_UPDATE") and unit ~= "pet" then
    return
  end
  if event == "UNIT_POWER_UPDATE" and kind ~= nil and kind ~= "HAPPINESS" then
    return -- pet'in odağı sürekli dolar; yalnız mutluluk
  end
  if event == "UNIT_HAPPINESS" or event == "UNIT_POWER_UPDATE" then
    -- Mutluluk her tikte olay doğurur: yalnız seviyesi (1/2/3) değişince bütün kurallara bakılır.
    local s = safe(W.readPet)
    if (s and s.happy or 0) == W.lastHappy then
      return
    end
  end
  if (event == "UNIT_INVENTORY_CHANGED" or event == "UNIT_PET") and unit ~= "player" then
    return
  end
  Feat.later("watch", 2, Feat.Watch.check)
end

-- /ai test: her kural için okunan değer, "gerekmiyor" ya da "okunamadı".
function Feat.Watch.report(add)
  local names = { pet = L"Bekçi: pet", ammo = L"Bekçi: cephane", durability = L"Bekçi: dayanıklılık", bags = L"Bekçi: çanta",
    talent = L"Bekçi: yetenek puanı", aspect = L"Bekçi: Aspect" }
  for _, rule in ipairs(Feat.Watch.RULES) do
    local s, why = safe(rule.read)
    local detail
    if s then
      detail = safe(rule.show, s) or "?"
    elseif why == "none" then
      detail = rule.none and safe(rule.none) or L"gerekmiyor"
    else
      detail = L"okunamadı"
    end
    if DB.watchers == false then
      detail = detail .. L" (bekçiler kapalı)"
    end
    add(s and true or why == "none" and "info" or false, names[rule.key] or rule.key, detail)
  end
end

function Feat.Watch.start()
  local f = CreateFrame("Frame")
  -- Birim olayları yalnız ilgili birim için (RegisterUnitEvent): yoksa her birimin (hedef, grup,
  -- isim plakaları) güç tiki işleyiciye gelirdi. Bu istemcide yoksa RegisterEvent + onEvent süzgeci.
  local units = { UNIT_HAPPINESS = "pet", UNIT_POWER_UPDATE = "pet", UNIT_PET = "player", UNIT_INVENTORY_CHANGED = "player" }
  for _, e in ipairs({ "UNIT_HAPPINESS", "UNIT_POWER_UPDATE", "UNIT_PET", "UPDATE_INVENTORY_DURABILITY",
    "UNIT_INVENTORY_CHANGED", "BAG_UPDATE_DELAYED", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "PLAYER_LEVEL_UP",
    "PLAYER_REGEN_ENABLED" }) do
    local ok = units[e] and type(f.RegisterUnitEvent) == "function" and pcall(f.RegisterUnitEvent, f, e, units[e])
    if not ok then
      pcall(f.RegisterEvent, f, e)
    end
  end
  f:SetScript("OnEvent", function(_, event, unit, kind)
    safe(Feat.Watch.onEvent, event, unit, kind)
  end)
  C_Timer.After(10, function()
    Feat.Watch.login = true -- girişteki ilk bakış: bekleyen yetenek puanı beklemeden önerilir
    safe(Feat.Watch.check)
    Feat.Watch.login = nil
  end)
end

---------------------------------------------------------------------------
-- Talent plan: when the player asks for a talent plan, Claude adds "@yetenek <level> <Talent>
-- <rank>" lines; the app sends them as `tp`. Each step is checked against the game's own talent
-- list (GetTalentInfo, pcall) and saved per character (DB.talentPlan[charKey()]). The talent
-- watcher's suggestion then names the next planned talent itself (no question to Claude), the
-- talent context line says what comes next, /ai yetenek shows the plan, /ai yetenek sil clears
-- it. The addon never learns a talent itself (no learn API is called): the player clicks it in the talent frame.
---------------------------------------------------------------------------

Feat.TalentPlan = { MAX = 51, SHOW = 8 }

-- The game's talents by lower-case name: { name, tab, index, rank, max }. nil without the API.
function Feat.TalentPlan.read()
  local tabs = Feat.api("GetNumTalentTabs")
  if type(tabs) ~= "number" or type(_G.GetNumTalents) ~= "function" or type(_G.GetTalentInfo) ~= "function" then
    -- WoW Forever: the tiered talent API (tier as tab, column as index)
    local tiers = Feat.talentTiers()
    if not tiers then
      return nil
    end
    local all = {}
    for _, t in ipairs(tiers) do
      all[t.name:lower()] = { name = t.name, tab = t.tier, index = t.column, rank = t.rank, max = t.max }
    end
    return all
  end
  local all = {}
  for tab = 1, tabs do
    local n = Feat.api("GetNumTalents", tab)
    for i = 1, type(n) == "number" and n or 0 do
      -- Classic order: name, icon, tier, column, rank, maxRank (a talent ID first on newer clients).
      local r = { pcall(GetTalentInfo, tab, i) }
      if r[1] then
        local name, rank, max = r[2], r[6], r[7]
        if type(name) ~= "string" then
          name, rank, max = r[3], r[7], r[8]
        end
        if type(name) == "string" and name ~= "" then
          all[name:lower()] = { name = name, tab = tab, index = i, rank = tonumber(rank) or 0, max = tonumber(max) or 0 }
        end
      end
    end
  end
  return next(all) and all or nil
end

-- "Improved Aspect of the Hawk (Rank 2)" -> "improved aspect of the hawk"
function Feat.TalentPlan.key(name)
  return strtrim((tostring(name or ""):gsub("%s*%(.-%)%s*$", ""):gsub("|", ""))):lower()
end

-- The app's tp list: { {lv, n, r} }. Valid steps are kept (level 1-100, a known talent, a rank
-- within its maximum; the first step for a level wins), sorted by level.
function Feat.TalentPlan.set(list)
  local P = Feat.TalentPlan
  local talents = P.read()
  local steps, bad, used = {}, {}, {}
  for _, s in ipairs(type(list) == "table" and list or {}) do
    local lv, rank = tonumber(type(s) == "table" and s.lv), tonumber(type(s) == "table" and s.r)
    local name = type(s) == "table" and type(s.n) == "string" and strtrim((s.n:gsub("|", ""))) or ""
    local t = talents and talents[P.key(name)]
    if lv and rank and name ~= "" and lv >= 1 and lv <= 100 and rank >= 1 and not used[lv] and #steps < P.MAX then
      if t and rank <= math.max(t.max, 1) then
        steps[#steps + 1] = { lv = math.floor(lv), n = t.name, r = math.floor(rank), tab = t.tab, i = t.index }
        used[lv] = true
      elseif not talents then
        steps[#steps + 1] = { lv = math.floor(lv), n = name, r = math.floor(rank) } -- no talent API: kept unchecked
        used[lv] = true
      else
        bad[#bad + 1] = name
      end
    end
  end
  table.sort(steps, function(a, b)
    return a.lv < b.lv
  end)
  if #steps == 0 then
    display("sys", L"Yetenek planı kaydedilmedi: plandaki yetenekler oyunda bulunamadı.")
    return
  end
  DB.talentPlan = DB.talentPlan or {}
  DB.talentPlan[charKey()] = { at = time(), steps = steps, unchecked = not talents or nil }
  local note = #bad > 0 and string.format(L" Tanınmayan yetenekler atlandı: %s.", table.concat(bad, ", ")) or ""
  display("sys", string.format(L"Yetenek planı kaydedildi: %d adım.", #steps) .. note .. L" /ai yetenek gösterir; puanları sen verirsin.")
  Feat.Watch.check()
end

-- The saved plan with each step marked done (the talent's rank now is at least the step's).
-- Returns the plan, the next step (nil when all done) and the number of done steps.
function Feat.TalentPlan.status()
  local plan = DB.talentPlan and DB.talentPlan[charKey()]
  if not plan or type(plan.steps) ~= "table" or #plan.steps == 0 then
    return nil
  end
  local talents = Feat.TalentPlan.read()
  -- No talent list (WoW Forever): the plan is one point per level in order, so the first
  -- "points spent" steps count as done (an estimate; /ai yetenek says so).
  local spent = not talents and select(3, Feat.talentTrees()) or nil
  plan.approx = spent and true or nil
  talents = talents or {}
  local nextStep, done = nil, 0
  for i, s in ipairs(plan.steps) do
    local t = talents[Feat.TalentPlan.key(s.n)]
    if spent then
      s.done = i <= spent or nil
    else
      s.done = t and t.rank >= s.r or nil
    end
    if s.done then
      done = done + 1
    elseif not nextStep then
      nextStep = s
    end
  end
  return plan, nextStep, done
end

-- The talent context line's part: "plan: next Improved Aspect of the Hawk 2 (level 11), 3/51 done".
function Feat.TalentPlan.contextText()
  local plan, s, done = Feat.TalentPlan.status()
  if not plan then
    return nil
  end
  if not s then
    return string.format(L"plan: hepsi yapıldı (%d adım)", #plan.steps)
  end
  return string.format(L"plan: sıradaki %s %d (seviye %d), %d/%d yapıldı", s.n, s.r, s.lv, done, #plan.steps)
end

-- The talent watcher with a plan: the next planned talent, shown in the chat on a click.
function Feat.TalentPlan.offerText(points)
  local plan, s = Feat.TalentPlan.status()
  if not plan or not s then
    return nil
  end
  return string.format(L"%d yetenek puanı: plana göre sıradaki %s %d", points, s.n, s.r)
end

-- /ai yetenek: the plan (done count, the next steps); /ai yetenek sil: clears it.
function Feat.TalentPlan.command(arg)
  arg = strtrim(tostring(arg or "")):lower()
  if arg == "sil" or arg == "delete" or arg == "clear" then
    if DB.talentPlan then
      DB.talentPlan[charKey()] = nil
    end
    display("sys", L"Yetenek planı silindi.")
    return
  end
  local plan, s, done = Feat.TalentPlan.status()
  if not plan then
    display("sys", L"Yetenek planın yok. \"Bana 60'a kadar yetenek planı çıkar\" diye sorarsan Claude bir plan yazar, addon kaydeder.")
    return
  end
  local lines = { string.format(L"Yetenek planı (%s, %d adım): %d yapıldı.", date("%d.%m", plan.at or 0), #plan.steps, done) }
  if plan.unchecked then
    lines[#lines + 1] = L"Oyun yetenek listesini vermedi: adlar denetlenemedi."
  end
  if plan.approx then
    lines[#lines + 1] = L"Yapılanlar harcanan puan sayısından tahmin edildi (plan sırasıyla)."
  end
  local shown = 0
  for _, step in ipairs(plan.steps) do
    if not step.done and shown < Feat.TalentPlan.SHOW then
      shown = shown + 1
      local mark = step == s and L"|cffffd200sıradaki:|r " or ""
      lines[#lines + 1] = string.format(L"  %sseviye %d: %s %d", mark, step.lv, step.n, step.r)
    end
  end
  if not s then
    lines[#lines + 1] = L"Plandaki her yetenek alındı."
  end
  lines[#lines + 1] = L"Silmek için: /ai yetenek sil"
  frame:Show()
  showChat()
  for _, l in ipairs(lines) do
    display("sys", l)
  end
end

---------------------------------------------------------------------------
-- Eğitmen danışmanı: eğitmen penceresi (TRAINER_SHOW) açılınca alınabilecek büyü varsa
-- şeride "Eğitmen: N yeni büyü (toplam X, sende Y)" düşer; Beast Training penceresi
-- (CRAFT_SHOW) açılınca pet'in öğrenebileceği rütbe varsa "Pet eğitimi: ...". Tıklanınca
-- eğitmenin gerçek listesi ve para bağlamla sorulur. Pencere kapanınca öneri kalkar.
-- Hiçbir şey satın alınmaz ya da öğretilmez (BuyTrainerService, DoCraft çağrılmaz).
-- Liste Feat.trainerText / Feat.beastText (oyun bağlamı bloğunda). Öneri anahtarları
-- "trainer" ve "beasttrain".
---------------------------------------------------------------------------

Feat.Trainer = { DELAY = 0.3 }

function Feat.Trainer.shown(key)
  for _, o in ipairs(offers) do
    if o.key == key then
      return true
    end
  end
  return false
end

function Feat.Trainer.offerTrainer()
  if not Feat.trainerOpen then
    return
  end
  local text, info = Feat.trainerText()
  if not text or not info or info.count <= 0 then
    dropOffers("trainer")
    return
  end
  Feat.Trainer.offered = true
  DB.trainerSeen = DB.trainerSeen or {}
  DB.trainerSeen[charKey()] = { count = info.count, at = time(), profession = info.profession or nil }
  local strip, question
  if info.pet then
    offer("trainer", string.format(L"Pet eğitimi: %d yeni rütbe, %d boş eğitim puanı. Hangilerini öğreteyim?", info.count, info.free or 0),
      L"Beast Training listesi bağlamda. Pet'imin boş eğitim puanıyla hangi rütbeleri hangi sırayla öğreteyim? Puanı yetmeyenleri ve bekleyebilecekleri ayrıca söyle.",
      text)
    return
  end
  if info.profession then
    strip = L"Meslek eğitmeni: %d yeni tarif (toplam %s, sende %s). Hangilerini alayım?"
    question = L"Meslek eğitmeninin listesi bağlamda. Hangi tarifleri hangi sırayla alayım? Önce paramın yettiklerini ve becerimi en çok yükseltenleri söyle; bekleyebilecekler hangileri?"
  else
    strip = L"Eğitmen: %d yeni büyü (toplam %s, sende %s). Hangilerini alayım?"
    question = L"Eğitmenin listesi bağlamda. Sınıfıma ve seviyeme göre hangilerini hangi sırayla alayım? Önce paramın yettiklerini söyle; bekleyebilecekler hangileri?"
  end
  offer("trainer", string.format(strip, info.count, info.cost, info.money), question, text)
end

function Feat.Trainer.offerBeast()
  if not Feat.craftOpen then
    return
  end
  local text, info = Feat.beastText()
  if not text or not info or info.count <= 0 then
    dropOffers("beasttrain")
    return
  end
  Feat.Trainer.craftOffered = true
  offer(
    "beasttrain",
    string.format(L"Pet eğitimi: %d yeni rütbe, %d boş eğitim puanı. Hangilerini öğreteyim?", info.count, info.free),
    L"Beast Training listesi bağlamda. Pet'imin boş eğitim puanıyla hangi rütbeleri hangi sırayla öğreteyim? Puanı yetmeyenleri ve bekleyebilecekleri ayrıca söyle.",
    text
  )
end

-- UPDATE olayları (satın alınca, süzgeç değişince) yalnız öneri hâlâ şeritteyse ya da bu
-- açılışta henüz öneri çıkmadıysa (liste geç geldi) yeniden bakar: kapatılan öneri geri gelmez.
function Feat.Trainer.onEvent(event)
  local T = Feat.Trainer
  if event == "TRAINER_SHOW" then
    Feat.trainerOpen, T.offered = true, nil
    Feat.later("trainer", T.DELAY, T.offerTrainer)
  elseif event == "TRAINER_UPDATE" then
    if Feat.trainerOpen and (not T.offered or T.shown("trainer")) then
      Feat.later("trainer", T.DELAY, T.offerTrainer)
    end
  elseif event == "TRAINER_CLOSED" then
    Feat.trainerOpen, T.offered = nil, nil
    dropOffers("trainer")
  elseif event == "CRAFT_SHOW" then
    Feat.craftOpen, T.craftOffered = true, nil
    Feat.later("beasttrain", T.DELAY, T.offerBeast)
  elseif event == "CRAFT_UPDATE" then
    if Feat.craftOpen and (not T.craftOffered or T.shown("beasttrain")) then
      Feat.later("beasttrain", T.DELAY, T.offerBeast)
    end
  elseif event == "CRAFT_CLOSE" then
    Feat.craftOpen, T.craftOffered = nil, nil
    dropOffers("beasttrain")
  end
end

-- /ai test: eğitmen API'si var mı, son görülen eğitmen.
function Feat.Trainer.report(add)
  local has = type(_G.GetNumTrainerServices) == "function" and type(_G.GetTrainerServiceInfo) == "function"
  local craft = type(_G.GetNumCrafts) == "function" and type(_G.GetCraftInfo) == "function"
  local seen = DB.trainerSeen and DB.trainerSeen[charKey()]
  local detail = not has and L"eğitmen API'si yok"
    or seen and string.format(L"son eğitmen %s: %d yeni", date("%d.%m %H:%M", seen.at or 0), seen.count or 0)
    or L"var (eğitmen penceresini aç)"
  local beast = craft and L"; Beast Training okunabilir"
    or has and (L"; Beast Training eğitmen penceresinden okunur" .. (Feat.petTrainerHow and (" (" .. Feat.petTrainerHow .. ")") or ""))
    or L"; Beast Training okunamıyor"
  add("info", L"Eğitmen danışmanı", detail .. beast)
end

function Feat.Trainer.start()
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_CLOSED", "CRAFT_SHOW", "CRAFT_UPDATE", "CRAFT_CLOSE" }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event)
    safe(Feat.Trainer.onEvent, event)
  end)
end

---------------------------------------------------------------------------
-- Ulaşım önerileri: uçuş haritası açılınca (TAXIMAP_OPENED) bilinen uçuş noktaları kaydedilir
-- (DB.taxi[karakter] = { names, new, at }) ve oturumda bir kez "nereye uçayım?" önerilir;
-- harita kapanınca öneri kalkar. "Yeni uçuş noktası" mesajı (UI_INFO_MESSAGE, ERR_NEWTAXIPATH)
-- günlüğe yazılır, nokta haritada görülene kadar "sonradan açılan" diye bağlama girer. Yeni bir
-- dinlenme yerine ilk gelişte (PLAYER_UPDATE_RESTING; karakter başına yer bir kez, DB.innSeen)
-- ocak oraya bağlı değilse sessiz öneri: "ocağı buraya bağlayayım mı?". Dinlenme bitince ya da
-- ocak bağlanınca (HEARTHSTONE_BOUND) kalkar. Ocağı oyuncu hancıyla konuşarak bağlar; uçuşu
-- oyuncu seçer. Ayar: DB.travelOffer. Öneri anahtarları "taxi" ve "inn<yer>".
---------------------------------------------------------------------------

-- READY_AFTER: girişte bulunulan dinlenme yeri öneri doğurmaz, yalnız "görüldü" olur.
Feat.Travel = { READY_AFTER = 10, NEW_TAXI_EN = "New flight path discovered!" }

function Feat.Travel.store()
  DB.taxi = DB.taxi or {}
  local key = charKey()
  local t = DB.taxi[key] or {}
  DB.taxi[key] = t
  t.names = type(t.names) == "table" and t.names or {}
  t.new = type(t.new) == "table" and t.new or {}
  return t
end

-- Haritadaki bilinen noktalar ("CURRENT" ve "REACHABLE"; başka ya da bilinmeyen türler sayılmaz)
-- kayda eklenir. Dönüş: haritada bilinen nokta sayısı.
function Feat.Travel.readTaxi()
  local api = Feat.api
  local found = {}
  for i = 1, tonumber((api("NumTaxiNodes"))) or 0 do
    local name, kind = api("TaxiNodeName", i), api("TaxiNodeGetType", i)
    if type(name) == "string" and name ~= "" and (kind == "CURRENT" or kind == "REACHABLE") then
      found[#found + 1] = name
    end
  end
  if #found == 0 then
    return 0
  end
  local t = Feat.Travel.store()
  local have = {}
  for _, v in ipairs(t.names) do
    have[v] = true
  end
  for _, v in ipairs(found) do
    if not have[v] then
      have[v] = true
      t.names[#t.names + 1] = v
    end
  end
  table.sort(t.names)
  for i = #t.new, 1, -1 do -- mesajla öğrenilen nokta artık haritada ("Auberdine" -> "Auberdine, Darkshore")
    for _, v in ipairs(t.names) do
      if v:find(t.new[i], 1, true) then
        table.remove(t.new, i)
        break
      end
    end
  end
  t.at = time()
  return #found
end

-- UI_INFO_MESSAGE: yeni sürümlerde (tür, mesaj), eskilerde (mesaj). WoWTR oyunun yazısını
-- çevirmiş olabilir: türün adı (GetGameMessageInfo) ve İngilizcesi de denenir.
function Feat.Travel.isNewTaxi(a, b)
  local text = _G.ERR_NEWTAXIPATH
  for _, v in ipairs({ a or false, b or false }) do
    if type(v) == "string" and ((text and v == text) or v == Feat.Travel.NEW_TAXI_EN) then
      return true
    end
  end
  if type(a) == "number" then
    return Feat.api("GetGameMessageInfo", a) == "ERR_NEWTAXIPATH"
  end
  return false
end

function Feat.Travel.learned()
  local place = plain(GetSubZoneText and GetSubZoneText()) or ""
  if place == "" then
    place = plain(GetRealZoneText and GetRealZoneText()) or ""
  end
  if place == "" then
    return
  end
  journal(L"uçuş noktası açtı: " .. place)
  local t = Feat.Travel.store()
  for _, v in ipairs(t.names) do
    if v:find(place, 1, true) then
      return
    end
  end
  for _, v in ipairs(t.new) do
    if v == place then
      return
    end
  end
  t.new[#t.new + 1] = place
end

-- Dinlenme alanına girince. Ayrıntılı bilgi kapalıyken "Ulaşım:" satırı öneriyle gider.
function Feat.Travel.checkRest()
  local T = Feat.Travel
  if not Feat.api("IsResting") then
    dropOffers("inn")
    return
  end
  if InCombatLockdown and InCombatLockdown() then
    return
  end
  local zone = plain(GetRealZoneText and GetRealZoneText()) or ""
  local sub = plain(GetSubZoneText and GetSubZoneText()) or ""
  local place = sub ~= "" and sub or zone
  if place == "" then
    return
  end
  DB.innSeen = DB.innSeen or {}
  local key = charKey()
  DB.innSeen[key] = DB.innSeen[key] or {}
  local id = zone .. " > " .. place
  if DB.innSeen[key][id] then
    return
  end
  DB.innSeen[key][id] = true
  local bind = plain(Feat.api("GetBindLocation"))
  bind = type(bind) == "string" and bind ~= "" and bind or nil
  -- Şehirde dinlenme bütün şehirde: ocak şehre bağlıysa (bind == bölge) sorulmaz.
  if not T.ready or DB.travelOffer == false or bind == place or bind == zone then
    return
  end
  offer(
    "inn" .. id,
    string.format(L"Dinlenme yeri: %s. Ocağı buraya bağlayayım mı?", place),
    string.format(L"Dinlenme yerine geldim: %s (%s). Ocak yerim şu an: %s. Görevlerime ve sıradaki gideceğim yerlere göre ocağı buraya bağlamalı mıyım, yoksa olduğu yerde mi kalsın? Kısa cevap ver.",
      place, zone, bind or L"bilinmiyor"),
    DB.richContext == false and safe(Feat.travelText) or nil,
    nil,
    true
  )
end

function Feat.Travel.onEvent(event, a, b)
  local T = Feat.Travel
  if event == "TAXIMAP_OPENED" then
    local count = T.readTaxi()
    if count > 0 and not T.taxiOffered and DB.travelOffer ~= false and DB.offers ~= false then
      T.taxiOffered = true -- oturumda bir kez
      offer(
        "taxi",
        L"Uçuş haritası: nereye uçayım?",
        L"Uçuş haritası açık. Görevlerime göre bilinen uçuş noktalarımdan hangisine uçmalıyım? Uçuşla gidilemiyorsa ocak taşını ya da en yakın noktadan yolu söyle.",
        DB.richContext == false and safe(Feat.travelText) or nil
      )
    end
  elseif event == "TAXIMAP_CLOSED" then
    dropOffers("taxi")
  elseif event == "UI_INFO_MESSAGE" then
    if T.isNewTaxi(a, b) then
      T.learned()
    end
  elseif event == "PLAYER_UPDATE_RESTING" then
    T.checkRest()
  elseif event == "HEARTHSTONE_BOUND" then
    dropOffers("inn")
    local bind = plain(Feat.api("GetBindLocation"))
    if type(bind) == "string" and bind ~= "" then
      journal(L"ocağı bağladı: " .. bind)
    end
  end
end

-- /ai test: ocak yeri, ocak taşı, kayıtlı uçuş noktaları.
function Feat.Travel.report(add)
  local bind = plain(Feat.api("GetBindLocation"))
  local t = DB.taxi and DB.taxi[charKey()]
  local n = t and type(t.names) == "table" and #t.names or 0
  add("info", L"Ulaşım", string.format(L"ocak yeri %s; %s; %s",
    type(bind) == "string" and bind ~= "" and bind or L"bilinmiyor",
    Feat.hearthLine() or L"ocak taşı okunamadı",
    n > 0 and string.format(L"uçuş noktaları: %d (%s)", n, date("%d.%m %H:%M", t.at or 0))
      or L"uçuş haritası henüz açılmadı"))
end

function Feat.Travel.start()
  local T = Feat.Travel
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "TAXIMAP_OPENED", "TAXIMAP_CLOSED", "UI_INFO_MESSAGE", "PLAYER_UPDATE_RESTING", "HEARTHSTONE_BOUND" }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event, a, b)
    safe(T.onEvent, event, a, b)
  end)
  C_Timer.After(T.READY_AFTER, function()
    safe(T.checkRest) -- girişteki dinlenme yeri: yalnız "görüldü"
    T.ready = true
  end)
end

---------------------------------------------------------------------------
-- Session summary: per character, what this play session brought (levels, XP, quests turned
-- in, net money, deaths). A /reload or a relog within RELOG minutes goes on with the same
-- session. At login the previous session becomes "last" and, if anything happened in it, a
-- quiet suggestion offers Claude's comment on it (the numbers go as the question's extra).
-- /ai ozet shows both. Nothing is sent at logout (the game cannot send then).
---------------------------------------------------------------------------

Feat.Sess = { RELOG = 5 * 60 }

function Feat.Sess.now()
  return DB.sess and DB.sess[charKey()]
end

-- Starts (or, after a /reload, continues) this character's session record.
function Feat.Sess.begin()
  DB.sess = DB.sess or {}
  DB.lastSess = DB.lastSess or {}
  local key, now = charKey(), time()
  local old = DB.sess[key]
  if old and now - (old.last or 0) <= Feat.Sess.RELOG then
    old.last = now
    return old, false
  end
  if old and Feat.Sess.busy(old) then
    DB.lastSess[key] = old
  end
  local money = GetMoney and GetMoney() or 0
  local s = { at = now, last = now, lv0 = UnitLevel("player") or 0, money0 = money, xp = 0, quests = 0, deaths = 0 }
  s.lv, s.money = s.lv0, money
  DB.sess[key] = s
  Feat.Sess.xpAt, Feat.Sess.xpMax = UnitXP and UnitXP("player"), UnitXPMax and UnitXPMax("player")
  return s, true
end

function Feat.Sess.busy(s)
  return (s.lv or 0) ~= (s.lv0 or 0) or (s.xp or 0) > 0 or (s.quests or 0) > 0 or (s.deaths or 0) > 0
    or (s.money or 0) ~= (s.money0 or 0)
end

-- "01.12 20:10, 2 sa 15 dk: seviye 11 -> 12, 4300 XP, 3 görev, para +1a 20g, 1 ölüm"
function Feat.Sess.text(s)
  local mins = math.max(0, math.floor(((s.last or s.at) - s.at) / 60))
  local parts = {}
  if (s.lv or 0) ~= (s.lv0 or 0) then
    parts[#parts + 1] = string.format(L"seviye %d -> %d", s.lv0 or 0, s.lv or 0)
  end
  if (s.xp or 0) > 0 then
    parts[#parts + 1] = string.format(L"%d XP", s.xp)
  end
  parts[#parts + 1] = string.format(L"teslim edilen görev: %d", s.quests or 0)
  parts[#parts + 1] = L"para " .. Remind.signed((s.money or 0) - (s.money0 or 0))
  parts[#parts + 1] = string.format(L"ölüm: %d", s.deaths or 0)
  return string.format(L"%s, %d sa %d dk: ", date("%d.%m %H:%M", s.at), math.floor(mins / 60), mins % 60) .. table.concat(parts, ", ")
end

function Feat.Sess.onEvent(event)
  local s = Feat.Sess.now()
  if not s then
    return
  end
  s.last = time()
  if event == "PLAYER_LEVEL_UP" then
    s.lv = (UnitLevel("player") or s.lv) -- may still be the old level: PLAYER_XP_UPDATE follows
  elseif event == "QUEST_TURNED_IN" then
    s.quests = (s.quests or 0) + 1
  elseif event == "PLAYER_DEAD" then
    s.deaths = (s.deaths or 0) + 1
  elseif event == "PLAYER_MONEY" then
    s.money = GetMoney and GetMoney() or s.money
  elseif event == "PLAYER_XP_UPDATE" then
    local xp, max = UnitXP and UnitXP("player"), UnitXPMax and UnitXPMax("player")
    local before, beforeMax = Feat.Sess.xpAt, Feat.Sess.xpMax
    if type(xp) == "number" and type(before) == "number" then
      local gained = xp - before
      if gained < 0 and type(beforeMax) == "number" then
        gained = (beforeMax - before) + xp -- a level-up in between
      end
      if gained > 0 then
        s.xp = (s.xp or 0) + gained
      end
    end
    Feat.Sess.xpAt, Feat.Sess.xpMax = xp, max
    s.lv = UnitLevel("player") or s.lv
  end
end

-- Leveling pace (context and /ai durum): XP per hour this session and the time to the next level
-- at that pace. Needs 10 minutes and some XP in this session; nil at the level cap.
Feat.Sess.PACE_AFTER = 10 * 60
function Feat.Sess.paceText()
  local s = Feat.Sess.now()
  local max = UnitXPMax and UnitXPMax("player")
  if not s or type(max) ~= "number" or max <= 0 then
    return nil
  end
  local elapsed = (time() - (s.at or time()))
  if elapsed < Feat.Sess.PACE_AFTER or (s.xp or 0) <= 0 then
    return nil
  end
  local perHour = math.floor(s.xp * 3600 / elapsed + 0.5)
  local left = max - (UnitXP("player") or 0)
  local mins = math.max(1, math.floor(left / perHour * 60 + 0.5))
  local rested = GetXPExhaustion and GetXPExhaustion()
  return string.format(L"Seviye hızı: bu oturumda saatte yaklaşık %d XP; sıradaki seviyeye %d XP, bu hızla yaklaşık %d sa %d dk",
    perHour, left, math.floor(mins / 60), mins % 60) .. ((type(rested) == "number" and rested > 0) and L" (dinlenme bonusu bitene kadar daha hızlı)" or "")
end

-- Login: the last session's comment as a quiet suggestion, once per session record.
function Feat.Sess.offer()
  local key = charKey()
  local last = DB.lastSess and DB.lastSess[key]
  DB.lastSessShown = DB.lastSessShown or {}
  if not last or DB.lastSessShown[key] == last.at or not Feat.Sess.busy(last) then
    return
  end
  DB.lastSessShown[key] = last.at
  local short = {}
  if (last.lv or 0) > (last.lv0 or 0) then
    short[#short + 1] = string.format(L"+%d seviye", last.lv - last.lv0)
  end
  short[#short + 1] = string.format(L"görev %d", last.quests or 0)
  short[#short + 1] = Remind.signed((last.money or 0) - (last.money0 or 0))
  offer("lastsess", L"Geçen oturum: " .. table.concat(short, ", ") .. L". Yorumlasın mı?",
    L"Geçen oturumumu kısaca yorumla: neyi iyi yaptım, nerede vakit kaybettim, bu oturumda neye odaklanayım?",
    L"GEÇEN OTURUM: " .. Feat.Sess.text(last), nil, true)
end

-- /ai ozet: this session and the last one.
function Feat.Sess.command()
  frame:Show()
  showChat()
  local s = Feat.Sess.now()
  display("sys", s and (L"Bu oturum: " .. Feat.Sess.text(s)) or L"Bu oturumun kaydı yok.")
  local last = DB.lastSess and DB.lastSess[charKey()]
  display("sys", last and (L"Geçen oturum: " .. Feat.Sess.text(last)) or L"Geçen oturumun kaydı yok.")
end

-- /ai plan <time>: a guide plan that fits the time the player has ("2", "1.5", "1,5", "90dk",
-- "90m"; 15 minutes to 8 hours). Goes through the guide mode ("Rehber:"), so the steps show
-- in the guide list.
function Feat.planMinutes(arg)
  local t = strtrim(tostring(arg or "")):lower():gsub(",", ".")
  local n, unit = t:match("^(%d+%.?%d*)%s*(%a*)")
  n = tonumber(n)
  if not n then
    return nil
  end
  local mins = (unit == "dk" or unit == "m" or unit == "min" or unit == "dakika" or unit == "minutes") and n or n * 60
  mins = math.floor(mins + 0.5)
  if mins < 15 or mins > 480 then
    return nil
  end
  return mins
end

function Feat.planFor(arg)
  local mins = Feat.planMinutes(arg)
  if not mins then
    display("sys", L"Kullanım: /ai plan <süre>, ör. /ai plan 2 (saat), /ai plan 1,5 ya da /ai plan 90dk (15 dakika ile 8 saat arası).")
    return
  end
  local h, m = math.floor(mins / 60), mins % 60
  local span = h > 0 and m > 0 and string.format(L"%d saat %d dakika", h, m) or h > 0 and string.format(L"%d saat", h)
    or string.format(L"%d dakika", m)
  ask(string.format(L"Rehber: bugün %s vaktim var. Görev defterime, seviyeme, konumuma ve rehberdeki adımlara göre bu süreye sığan bir plan çıkar: en verimli sırayla, yol ve satıcı molaları dahil; sürenin sonunda nerede ve hangi seviyede olacağımı söyle.", span))
end

---------------------------------------------------------------------------
-- Mob hint: the mouseover tooltip of a creature that a quest in the log asks for gets one line
-- "Quest: <title> (3/10)". Kill objectives are read from the quest log ("Kobold Vermin slain:
-- 3/10"; also "... killed" and the Turkish "öldürüldü"), rebuilt on QUEST_LOG_UPDATE. The hook
-- only adds a line (TooltipDataProcessor.AddTooltipPostCall, else GameTooltip:HookScript), so it
-- is safe in combat too; players, unknown names and secret values are skipped.
---------------------------------------------------------------------------

Feat.MobHint = { index = {}, SUFFIXES = { " slain", " killed", " öldürüldü", " öldürülen" } }

function Feat.MobHint.rebuild()
  local index = {}
  for _, q in ipairs(safe(questLog) or {}) do
    for _, o in ipairs(q.objectives or {}) do
      local name, a, b = tostring(o):gsub("%s*%(tamam%)$", ""):match("^(.-):%s*(%d+)%s*/%s*(%d+)%s*$")
      a, b = tonumber(a), tonumber(b)
      if name and a and b and a < b then
        name = strtrim(name):lower()
        for _, suffix in ipairs(Feat.MobHint.SUFFIXES) do
          if name:sub(-#suffix) == suffix then
            name = name:sub(1, -#suffix - 1)
          end
        end
        index[name] = index[name] or {}
        table.insert(index[name], { title = q.title, a = a, b = b })
      end
    end
  end
  Feat.MobHint.index = index
end

function Feat.MobHint.onTooltip(tt)
  if DB.mobHints == false or tt ~= GameTooltip or type(tt.GetUnit) ~= "function" then
    return
  end
  local _, unit = tt:GetUnit()
  if not unit or (issecretvalue and issecretvalue(unit)) or UnitIsPlayer(unit) then
    return
  end
  local name = UnitName(unit)
  if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) then
    return
  end
  for _, h in ipairs(Feat.MobHint.index[name:lower()] or {}) do
    tt:AddLine(string.format(L"Görev: %s (%d/%d)", h.title or "?", h.a, h.b), 1, 0.82, 0)
  end
end

function Feat.MobHint.start()
  local M = Feat.MobHint
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "QUEST_LOG_UPDATE", "UNIT_QUEST_LOG_CHANGED" }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function()
    Feat.later("mobhint", 1, M.rebuild)
  end)
  safe(M.rebuild)
  local hook = function(tt)
    safe(M.onTooltip, tt)
  end
  local processor = TooltipDataProcessor
  local types = Enum and Enum.TooltipDataType
  if type(processor) == "table" and type(processor.AddTooltipPostCall) == "function" and type(types) == "table" and types.Unit then
    if pcall(processor.AddTooltipPostCall, types.Unit, hook) then
      return
    end
  end
  if GameTooltip and GameTooltip.HookScript then
    pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", hook)
  end
end

---------------------------------------------------------------------------
-- Loot roll advisor: when a group loot roll starts (START_LOOT_ROLL) for a green or better item,
-- the suggestion bar asks "Roll: <item>. Need or Greed?". The question carries the item link, so
-- the context compares it with what is worn; Need/Greed availability and BoP go as extra. Gone
-- when the roll is cancelled or its time runs out. The addon never rolls: the player clicks.
---------------------------------------------------------------------------

Feat.Roll = { MIN_QUALITY = 2 }

function Feat.Roll.key(id)
  return "roll" .. tostring(id) .. "-" -- the dash keeps roll1 from matching roll12 in dropOffers
end

function Feat.Roll.onStart(id, ms)
  if DB.offers == false or not id then
    return
  end
  local link = Feat.api("GetLootRollItemLink", id)
  local _, name, _, quality, bop, canNeed, canGreed = Feat.api("GetLootRollItemInfo", id)
  if type(name) ~= "string" or (tonumber(quality) or 0) < Feat.Roll.MIN_QUALITY then
    return
  end
  local yes, no = L"var", L"yok"
  local extra = string.format(L"ZAR PENCERESİ: %s; Need %s, Greed %s%s. Zarı oyuncu kendisi atar.", name, canNeed and yes or no,
    canGreed ~= false and yes or no, bop and L"; alınca bağlanır (BoP)" or "")
  local question = L"Zar penceresindeki bu eşya için Need mi Greed mi atayım? Sınıfıma ve şu an giydiğime göre tek cümleyle söyle, gruptakileri de düşün."
  if type(link) == "string" then
    question = question .. " " .. link -- the link brings the item and the worn one into the context
  end
  offer(Feat.Roll.key(id), string.format(L"Zar: %s. Need mi Greed mi?", name), question, extra)
  local seconds = (tonumber(ms) or 0) / 1000
  if seconds > 0 then
    C_Timer.After(seconds, function()
      dropOffers(Feat.Roll.key(id))
    end)
  end
end

function Feat.Roll.start()
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "START_LOOT_ROLL")
  pcall(f.RegisterEvent, f, "CANCEL_LOOT_ROLL")
  f:SetScript("OnEvent", function(_, event, id, ms)
    if event == "START_LOOT_ROLL" then
      safe(Feat.Roll.onStart, id, ms)
    else
      dropOffers(Feat.Roll.key(id))
    end
  end)
end

---------------------------------------------------------------------------
-- Group role note: joining a party (not a raid) gives one quiet suggestion "You joined a group
-- (3): what is my role here?"; the context already carries the group's classes and levels
-- (groupText, also as extra when rich context is off). Gone when the group is left. Not at
-- login or after a /reload in a group.
---------------------------------------------------------------------------

Feat.Group = { READY_AFTER = 10 }

function Feat.Group.check()
  local G = Feat.Group
  local inGroup = IsInGroup and IsInGroup() or false
  local raid = IsInRaid and IsInRaid() or false
  local was = G.was
  G.was = inGroup
  if not inGroup then
    dropOffers("grouprole")
    return
  end
  if was or not G.ready or raid then
    return
  end
  local n = tonumber(GetNumGroupMembers and GetNumGroupMembers()) or 0
  local extra = DB.richContext == false and safe(groupText) or nil
  offer("grouprole", string.format(L"Gruba katıldın (%d kişi): bu grupta rolüm ne?", n),
    L"Gruba katıldım. Grubun sınıf ve seviyelerine göre benim rolüm ne olmalı (hasar, tank, iyileştirme, CC, pull), neye dikkat edeyim? Kısa söyle.",
    extra, nil, true)
end

function Feat.Group.start()
  local G = Feat.Group
  G.was = IsInGroup and IsInGroup() or false
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "GROUP_ROSTER_UPDATE")
  f:SetScript("OnEvent", function()
    safe(G.check)
  end)
  C_Timer.After(G.READY_AFTER, function()
    G.was = IsInGroup and IsInGroup() or false
    G.ready = true
  end)
end

---------------------------------------------------------------------------
-- Dangerous target: targeting a hostile elite / rare elite / world boss around your level or
-- above, or a rare two or more levels above you, gives a quiet "Target: elite Mor'Ladim, level
-- ??: can I kill it?" suggestion (not in combat; once per name every 10 minutes; gone when the
-- target changes). Read only: nothing is targeted, attacked or marked.
---------------------------------------------------------------------------

Feat.Rare = { AGAIN = 10 * 60, seen = {} }

function Feat.Rare.kindName(kind)
  local names = { elite = L"elit", rareelite = L"nadir elit", worldboss = L"dünya boss'u", rare = L"nadir" }
  return names[kind or ""]
end

function Feat.Rare.check()
  local R = Feat.Rare
  if not UnitExists("target") then
    dropOffers("rare")
    return
  end
  local name, kind, level = UnitName("target"), UnitClassification and UnitClassification("target"), UnitLevel("target")
  if issecretvalue and (issecretvalue(name) or issecretvalue(kind) or issecretvalue(level)) then
    return
  end
  local mine = UnitLevel("player") or 0
  level = tonumber(level) or 0
  local kindName = R.kindName(kind)
  local dangerous = kindName and not UnitIsPlayer("target") and not UnitIsDead("target")
    and UnitCanAttack and UnitCanAttack("player", "target")
    and ((kind ~= "rare" and (level <= 0 or level >= mine - 1)) or (kind == "rare" and (level <= 0 or level >= mine + 2)))
  if not dangerous or type(name) ~= "string" then
    dropOffers("rare")
    return
  end
  if (InCombatLockdown and InCombatLockdown()) or time() - (R.seen[name] or 0) < R.AGAIN then
    return
  end
  R.seen[name] = time()
  local lv = level > 0 and tostring(level) or "??"
  offer("rare", string.format(L"Hedef: %s %s, seviye %s: kesebilir miyim?", kindName, name, lv),
    string.format(L"Hedefimdeki %s (%s, seviye %s): tek başıma kesebilir miyim, yoksa uzak mı durayım? Sınıfıma, seviyeme ve varsa petime göre kısa söyle; kesilecekse nasıl.", name, kindName, lv),
    nil, nil, true)
end

function Feat.Rare.start()
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "PLAYER_TARGET_CHANGED")
  f:SetScript("OnEvent", function()
    if DB.offers ~= false then
      safe(Feat.Rare.check)
    end
  end)
end

---------------------------------------------------------------------------
-- Farm report: /ai farm starts a farm run, /ai farm again (or "bitir" / "stop") ends it. While it
-- runs, the player's own loot lines (CHAT_MSG_LOOT, matched with the game's LOOT_ITEM_SELF texts)
-- are counted per item; at the end the chat gets the time, the net money and money per hour, and
-- the items with their vendor value and, if seen, auction price; a suggestion offers Claude's
-- comment with the report as extra. Saved per character, so a /reload does not lose a run.
---------------------------------------------------------------------------

Feat.Farm = { SHOW = 10 }

-- A game format text ("You receive loot: %sx%d.") as a Lua pattern.
function Feat.Farm.pattern(fmt)
  if type(fmt) ~= "string" or fmt == "" then
    return nil
  end
  local p = fmt:gsub("([%%%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.-)"):gsub("%%%%d", "(%%d+)")
  return "^" .. p .. "$"
end

function Feat.Farm.run()
  return DB.farm and DB.farm[charKey()]
end

-- Item and count from one of the player's own loot lines; nil for other players' loot.
function Feat.Farm.parse(msg)
  local F = Feat.Farm
  for _, fmt in ipairs({ LOOT_ITEM_SELF_MULTIPLE, LOOT_ITEM_SELF, "You receive loot: %sx%d.", "You receive loot: %s." }) do
    local p = F.pattern(fmt)
    local link, n
    if p then
      link, n = msg:match(p) -- not "p and msg:match(p)": that keeps only the first capture
    end
    if link and link:find("|Hitem:", 1, true) then
      return link, tonumber(n) or 1
    end
  end
end

function Feat.Farm.onLoot(msg)
  local r = Feat.Farm.run()
  if not r or type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then
    return
  end
  local link, n = Feat.Farm.parse(msg)
  local id = link and tonumber(link:match("item:(%d+)"))
  if id then
    local e = r.items[id] or { n = 0, name = link:match("%[(.-)%]") or ("item " .. id) }
    e.n = e.n + n
    r.items[id] = e
  end
end

function Feat.Farm.report(r)
  local mins = math.max(1, math.floor((time() - r.at) / 60 + 0.5))
  local net = ((GetMoney and GetMoney()) or 0) - (r.money0 or 0)
  local list, vendor, auction = {}, 0, 0
  local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  for id, e in pairs(r.items) do
    local sell = info and select(12, pcall(info, id)) -- pcall's ok first, then sellPrice is the 11th
    sell = tonumber(sell) or 0
    local seen = Feat.AH and Feat.AH.seen(id)
    list[#list + 1] = { id = id, e = e, sell = sell * e.n, ah = seen and seen.p and seen.p * e.n or nil }
    vendor = vendor + sell * e.n
    auction = auction + (seen and seen.p and seen.p * e.n or 0)
  end
  table.sort(list, function(a, b)
    return (a.ah or a.sell) > (b.ah or b.sell)
  end)
  local lines = { string.format(L"Farm raporu: %d dk; para %s (saatte %s); eşya çeşidi %d, satıcı değeri %s%s.", mins,
    Remind.signed(net), Remind.signed(math.floor(net * 60 / mins)), #list, Feat.coins(vendor) or "0",
    auction > 0 and string.format(L", müzayede fiyatıyla %s", Feat.coins(auction)) or "") }
  for i = 1, math.min(#list, Feat.Farm.SHOW) do
    local x = list[i]
    lines[#lines + 1] = string.format("  %s x%d: %s%s", x.e.name, x.e.n, L"satıcı " .. (Feat.coins(x.sell) or "0"),
      x.ah and (", " .. L"müzayede " .. Feat.coins(x.ah)) or "")
  end
  return lines
end

function Feat.Farm.command(arg)
  local F = Feat.Farm
  arg = strtrim(tostring(arg or "")):lower()
  DB.farm = DB.farm or {}
  local r = F.run()
  frame:Show()
  showChat()
  if not r and arg ~= "bitir" and arg ~= "stop" then
    DB.farm[charKey()] = { at = time(), money0 = (GetMoney and GetMoney()) or 0, items = {} }
    display("sys", L"Farm başladı: topladığın ganimet ve para sayılıyor. Bitirmek için yine /ai farm.")
    return
  end
  if not r then
    display("sys", L"Süren bir farm yok. Başlatmak için: /ai farm")
    return
  end
  DB.farm[charKey()] = nil
  local lines = F.report(r)
  for _, l in ipairs(lines) do
    display("sys", l)
  end
  offer("farmreport", L"Farm bitti: Claude değerlendirsin mi?",
    L"Farm oturumumu değerlendir: saatlik kazancım iyi mi, bu seviyede daha verimli ne yapabilirim, topladıklarımı satıcıya mı müzayedeye mi satayım?",
    table.concat(lines, "\n"))
end

function Feat.Farm.start()
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "CHAT_MSG_LOOT")
  f:SetScript("OnEvent", function(_, _, msg)
    safe(Feat.Farm.onLoot, msg)
  end)
end

-- /ai noktalar: the last map points Claude gave (in any chat, newest first), each a link that
-- marks it on the map again (the answer's own "wp" link, so the related quest comes along).
Feat.POINTS_SHOW = 10
function Feat.pointsHistory()
  local list = {}
  for _, session in ipairs(DB.sessions or {}) do
    for _, e in ipairs(session.history or {}) do
      for i, p in ipairs(type(e.p) == "table" and e.p or {}) do
        list[#list + 1] = { e = e, i = i, p = p }
      end
    end
  end
  table.sort(list, function(a, b)
    if a.e.n ~= b.e.n then
      return (a.e.n or 0) > (b.e.n or 0)
    end
    return a.i < b.i
  end)
  frame:Show()
  showChat()
  if #list == 0 then
    display("sys", L"Claude henüz haritada bir yer göstermedi.")
    return
  end
  display("sys", string.format(L"Son harita noktaları (en yenisi üstte, %d / %d); tıklayınca yeniden işaretlenir:", math.min(#list, Feat.POINTS_SHOW), #list))
  for k = 1, math.min(#list, Feat.POINTS_SHOW) do
    local x = list[k]
    local label = (x.p.label and x.p.label ~= "") and x.p.label or x.p.map
    messages:AddMessage(" ") -- a blank line between link lines keeps each one reachable
    messages:AddMessage("    " .. actionLink("wp", x.e.n, x.i, string.format(L"Haritada göster: %s  (%s %.0f, %.0f)", label,
      tostring(x.p.map), tonumber(x.p.x) or 0, tonumber(x.p.y) or 0)))
  end
end

---------------------------------------------------------------------------
-- Chat summary: the last lines of the guild and group chats are kept in memory only (never
-- saved, never sent by themselves). /ai sohbetozeti [guild|grup] or the quick menu asks Claude
-- for a short summary of them in the player's language: who wants what, anything for me.
---------------------------------------------------------------------------

Feat.ChatLog = { MAX = 60, SEND = 40, CHARS = 3000, lines = {},
  KIND = { CHAT_MSG_GUILD = "guild", CHAT_MSG_OFFICER = "guild", CHAT_MSG_PARTY = "group", CHAT_MSG_PARTY_LEADER = "group",
    CHAT_MSG_RAID = "group", CHAT_MSG_RAID_LEADER = "group", CHAT_MSG_RAID_WARNING = "group",
    CHAT_MSG_INSTANCE_CHAT = "group", CHAT_MSG_INSTANCE_CHAT_LEADER = "group" } }

function Feat.ChatLog.add(event, msg, author)
  local C = Feat.ChatLog
  local kind = C.KIND[event]
  if not kind or type(msg) ~= "string" or type(author) ~= "string" or (issecretvalue and (issecretvalue(msg) or issecretvalue(author))) then
    return
  end
  local text = clean(msg:gsub("|H.-|h(.-)|h", "%1"))
  if text == "" then
    return
  end
  C.lines[#C.lines + 1] = { t = time(), kind = kind, who = author:match("^[^%-]+") or author, text = text }
  while #C.lines > C.MAX do
    table.remove(C.lines, 1)
  end
end

-- which: "guild", "group" or nil (both).
function Feat.ChatLog.text(which)
  local C = Feat.ChatLog
  local out, size = {}, 0
  for i = #C.lines, 1, -1 do
    local l = C.lines[i]
    if not which or l.kind == which then
      local line = string.format("%s [%s] %s: %s", date("%H:%M", l.t), l.kind == "guild" and "guild" or L"grup", l.who, l.text)
      size = size + #line
      if #out >= C.SEND or size > C.CHARS then
        break
      end
      table.insert(out, 1, line)
    end
  end
  return out
end

function Feat.ChatLog.ask(arg)
  arg = strtrim(tostring(arg or "")):lower()
  local which = (arg == "guild" or arg == "lonca") and "guild" or (arg == "grup" or arg == "group" or arg == "parti") and "group" or nil
  local list = Feat.ChatLog.text(which)
  if #list == 0 then
    frame:Show()
    showChat()
    display("sys", L"Özetlenecek guild ya da grup sohbeti yok (addon yalnız bu oturumda gelen satırları tutar).")
    return
  end
  Feat.extra = L"SOHBET (son satırlar, eskiden yeniye):" .. "\n" .. table.concat(list, "\n")
  ask(string.format(L"Sohbeti kısaca özetle (%d satır): kim ne istiyor, beni ilgilendiren bir şey var mı (davet, soru, ilan, buluşma)?", #list))
end

function Feat.ChatLog.start()
  local f = CreateFrame("Frame")
  for event in pairs(Feat.ChatLog.KIND) do
    pcall(f.RegisterEvent, f, event)
  end
  f:SetScript("OnEvent", function(_, event, msg, author)
    safe(Feat.ChatLog.add, event, msg, author)
  end)
end

-- Break reminder (off by default; Settings): after every DB.breakEvery minutes of play, one line in
-- the middle of the screen and in the chat. In combat it waits for the next check.
Feat.Break = { CHOICES = { 0, 45, 60, 90, 120 } }

function Feat.Break.tick()
  local every = tonumber(DB.breakEvery) or 0
  if every <= 0 then
    Feat.Break.since = time() -- counting starts when it is turned on
    return
  end
  if InCombatLockdown and InCombatLockdown() then
    return
  end
  local played = time() - (Feat.Break.since or time())
  if played >= every * 60 then
    Feat.Break.since = time()
    local text = string.format(L"Mola zamanı: %d dakikadır oynuyorsun. Biraz su iç, gözlerini dinlendir.", math.floor(played / 60))
    Tr.print("|cffffd200" .. text .. "|r")
    if UIErrorsFrame then
      pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, text, 1, 0.82, 0)
    end
  end
end

function Feat.Break.label()
  local every = tonumber(DB.breakEvery) or 0
  return every > 0 and string.format(L"%d dakikada bir", every) or L"Kapalı"
end

function Feat.Break.step(step)
  local list, current = Feat.Break.CHOICES, 1
  for i, v in ipairs(list) do
    if v == (tonumber(DB.breakEvery) or 0) then
      current = i
    end
  end
  local v = list[(current - 1 + step) % #list + 1]
  DB.breakEvery = v > 0 and v or nil
  Feat.Break.since = time()
end

---------------------------------------------------------------------------
-- Ghost: after releasing the spirit (PLAYER_ALIVE while a ghost) a suggestion asks "corpse run or
-- spirit healer?"; while dead or a ghost every question carries a "Durum: ..." line with where
-- the corpse is (C_DeathInfo.GetCorpseMapPosition) and the spirit healer's cost by level (Classic
-- rule: resurrection sickness and 25% durability from level 11). Gone when alive (PLAYER_UNGHOST).
---------------------------------------------------------------------------

Feat.Ghost = {}

function Feat.Ghost.text()
  local dead, ghost = Feat.api("UnitIsDeadOrGhost", "player"), Feat.api("UnitIsGhost", "player")
  if not dead then
    return nil
  end
  local parts = { ghost and L"Durum: ölü, ruh hâlinde" or L"Durum: ölü (ruh henüz bırakılmadı)" }
  local map = Feat.apiIn("C_Map", "GetBestMapForUnit", "player")
  local corpse = map and Feat.apiIn("C_DeathInfo", "GetCorpseMapPosition", map)
  local me = map and Feat.apiIn("C_Map", "GetPlayerMapPosition", map, "player")
  local function xy(v)
    if type(v) == "table" then
      local ok, x, y = pcall(v.GetXY, v)
      if ok and tonumber(x) then
        return x * 100, y * 100
      end
    end
  end
  local cx, cy = xy(corpse)
  if cx then
    local px, py = xy(me)
    parts[#parts + 1] = string.format(L"ceset bu haritada %.0f, %.0f", cx, cy) .. (px and string.format(L" (sen %.0f, %.0f)", px, py) or "")
  elseif ghost then
    parts[#parts + 1] = L"ceset bu haritada değil ya da okunamadı"
  end
  local level = tonumber((Feat.api("UnitLevel", "player"))) or 0
  parts[#parts + 1] = level > 10 and L"ruh şifacısıyla dirilmek: diriliş hastalığı ve ekipmana %25 dayanıklılık kaybı"
    or L"ruh şifacısıyla dirilmek: bu seviyede bedava (hastalık yok)"
  return table.concat(parts, "; ")
end

function Feat.Ghost.onEvent(event)
  if event == "PLAYER_UNGHOST" or (event == "PLAYER_ALIVE" and not Feat.api("UnitIsGhost", "player")) then
    dropOffers("ghost")
  elseif event == "PLAYER_ALIVE" then
    offer("ghost", L"Ruh hâlindesin: cesede mi koşayım, ruh şifacısına mı?",
      L"Ruh hâlindeyim. Cesedime koşayım mı, ruh şifacısından mı dirileyim? Uzaklığa, seviyeme ve dayanıklılığıma göre kısa söyle.")
  end
end

function Feat.Ghost.start()
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "PLAYER_ALIVE")
  pcall(f.RegisterEvent, f, "PLAYER_UNGHOST")
  f:SetScript("OnEvent", function(_, event)
    safe(Feat.Ghost.onEvent, event)
  end)
end

-- "New in this version": once per Feat.NEWS_ID, a quiet suggestion; a click writes the short list
-- (CHANGELOG's highlights) into the chat. Marked as seen when offered, so it never comes back.
Feat.NEWS_ID = "2026-12-bulut"
function Feat.newsLines()
  return {
    L"İfadeler (Hazır sorular menüsünde) ve mesajlardaki [?] kısaltma açıklaması; çevirinin yanında [Cevapla].",
    L"Para hedefi (\"90 altınım olunca binek almayı hatırlat\"), yetenek planı (/ai yetenek), müzayede kıyası (Ekle > Müzayede sonuçları).",
    L"Oturum özeti (/ai ozet), vaktine göre plan (/ai plan 2), farm raporu (/ai farm), harita noktaları geçmişi (/ai noktalar).",
    L"Öneriler: zar danışmanı, grup rolü, tehlikeli hedef, ruh hâli; x'e sağ tık o türü kapatır (/ai oneriler).",
    L"İpucunda görev hedefi, guild/grup sohbeti özeti (/ai sohbetozeti), mola hatırlatıcısı (Ayarlar), yeni tuş atamaları.",
    L"Komutlar Türkçe harfle de çalışır; /ai yardim <konu> tek bölümü gösterir.",
    L"Satıcıda gri eşya satma (/ai gri), meslek planı, zindanda sıradaki boss (/ai simdi), ehlileştirme sorusu, Aspect bekçisi, görev zinciri önerisi, ayarlarda Varsayılanlar.",
  }
end

function Feat.newsOffer()
  if DB.newsSeen == Feat.NEWS_ID then
    return
  end
  DB.newsSeen = Feat.NEWS_ID
  offer("news", L"Bu sürümde yeni: neler eklendi?", nil, nil, function()
    frame:Show()
    showChat()
    display("sys", "|cffffd200" .. L"Bu sürümde yeni" .. "|r")
    for _, l in ipairs(Feat.newsLines()) do
      display("sys", "  - " .. l)
    end
    display("sys", L"Ayrıntılar: /ai yardim ve CHANGELOG.")
  end, true)
end

---------------------------------------------------------------------------
-- Sell gray items: at an open vendor (MERCHANT_SHOW) with gray (poor quality) items that have a
-- sell price, a quiet suggestion "Vendor: 5 gray items (35s). Sell them?". Only the player's
-- click (or /ai gri) sells, out of combat, only gray items, and at most 12 per click: the
-- vendor's Buyback tab keeps the last 12, so everything sold can be bought back. The sold items
-- are listed in the chat. Items Claude suggests selling are never sold by the addon.
---------------------------------------------------------------------------

Feat.Grey = { MAX = 12 }

function Feat.Grey.scan()
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  local getInfo = (C_Container and C_Container.GetContainerItemInfo) or nil
  local itemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local list = {}
  if type(getSlots) ~= "function" or type(itemInfo) ~= "function" then
    return list
  end
  for _, bag in ipairs(Feat.bagIDs()) do
    local ok, n = pcall(getSlots, bag)
    for slot = 1, (ok and tonumber(n) or 0) do
      local link, count, quality, locked
      if getInfo then
        local okI, info = pcall(getInfo, bag, slot)
        if okI and type(info) == "table" then
          link, count, quality, locked = info.hyperlink, info.stackCount, info.quality, info.isLocked
        end
      elseif type(GetContainerItemInfo) == "function" then
        local okI, _, c, l, q, _, _, h = pcall(GetContainerItemInfo, bag, slot)
        if okI then
          link, count, quality, locked = h, c, q, l
        end
      end
      if type(link) == "string" and quality == 0 and not locked then
        local price = select(12, pcall(itemInfo, link))
        price = tonumber(price) or 0
        if price > 0 then
          list[#list + 1] = { bag = bag, slot = slot, link = link, count = tonumber(count) or 1, price = price * (tonumber(count) or 1) }
        end
      end
    end
  end
  return list
end

function Feat.Grey.onShow()
  if not Feat.Grey.open then
    return
  end
  local list, total = Feat.Grey.scan(), 0
  for _, g in ipairs(list) do
    total = total + g.price
  end
  if #list == 0 then
    dropOffers("grey")
    return
  end
  offer("grey", string.format(L"Satıcı: %d gri eşya (%s). Satayım mı?", #list, Feat.coins(total) or "0"), nil, nil, Feat.Grey.sell, true)
end

function Feat.Grey.sell()
  frame:Show()
  showChat()
  if not Feat.Grey.open then
    display("sys", L"Gri eşya satmak için önce bir satıcıyla konuş (satıcı penceresi açık olmalı).")
    return
  end
  if InCombatLockdown and InCombatLockdown() then
    display("sys", L"Dövüşteyken satış yapılmaz.")
    return
  end
  local use = (C_Container and C_Container.UseContainerItem) or UseContainerItem
  local list = Feat.Grey.scan()
  if type(use) ~= "function" or #list == 0 then
    display("sys", L"Satılacak gri eşya yok.")
    return
  end
  local sold, total = {}, 0
  for i = 1, math.min(#list, Feat.Grey.MAX) do
    local g = list[i]
    if pcall(use, g.bag, g.slot) then
      sold[#sold + 1] = string.format("%s x%d (%s)", g.link:match("%[(.-)%]") or "?", g.count, Feat.coins(g.price) or "0")
      total = total + g.price
    end
  end
  display("sys", string.format(L"Satılan gri eşya: %d, toplam %s: %s", #sold, Feat.coins(total) or "0", table.concat(sold, ", ")))
  display("sys", L"Yanlışlıkla satılan bir şey varsa satıcının Geri Al (Buyback) sekmesinden geri alabilirsin.")
  if #list > Feat.Grey.MAX then
    display("sys", string.format(L"%d gri eşya daha var (Geri Al sekmesi son 12'yi tutar): yine /ai gri.", #list - Feat.Grey.MAX))
  end
end

function Feat.Grey.start()
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "MERCHANT_SHOW")
  pcall(f.RegisterEvent, f, "MERCHANT_CLOSED")
  f:SetScript("OnEvent", function(_, event)
    if event == "MERCHANT_SHOW" then
      Feat.Grey.open = true
      Feat.later("grey", 0.3, Feat.Grey.onShow)
    else
      Feat.Grey.open = nil
      dropOffers("grey")
    end
  end)
end

-- Level-up card: what a new level brings, given to Claude with the level-up suggestion. Talent
-- points (and the talent plan's next step), the trainer (new ranks at even levels in this era),
-- dungeons that open now and the ones in range (the classic level ranges; the faction is left to
-- Claude, it knows where each is).
Feat.DUNGEONS = {
  { "Ragefire Chasm", 13, 18 }, { "Wailing Caverns", 17, 24 }, { "The Deadmines", 17, 26 }, { "Shadowfang Keep", 22, 30 },
  { "Blackfathom Deeps", 24, 32 }, { "The Stockade", 24, 32 }, { "Gnomeregan", 29, 38 }, { "Razorfen Kraul", 29, 38 },
  { "Scarlet Monastery", 30, 45 }, { "Razorfen Downs", 40, 50 }, { "Uldaman", 42, 52 }, { "Zul'Farrak", 44, 54 },
  { "Maraudon", 46, 55 }, { "Sunken Temple", 50, 60 }, { "Blackrock Depths", 52, 60 }, { "Lower Blackrock Spire", 55, 60 },
  { "Dire Maul", 55, 60 }, { "Scholomance", 58, 60 }, { "Stratholme", 58, 60 },
}

function Feat.levelCard(level)
  level = tonumber(level)
  if not level then
    return nil
  end
  local parts = { string.format(L"YENİ SEVİYE %d", level) }
  local tp = safe(Feat.talentPoints)
  if tp and tp.points > 0 then
    parts[#parts + 1] = string.format(L"harcanmamış yetenek puanı: %d", tp.points)
    local planned = Feat.TalentPlan and safe(Feat.TalentPlan.contextText)
    if planned then
      parts[#parts + 1] = planned
    end
  end
  if level % 2 == 0 then
    parts[#parts + 1] = L"çift seviye: sınıf eğitmeninde yeni büyü ya da rütbe olur"
  end
  local opened, range = {}, {}
  for _, d in ipairs(Feat.DUNGEONS) do
    if d[2] == level then
      opened[#opened + 1] = string.format("%s (%d-%d)", d[1], d[2], d[3])
    elseif level >= d[2] and level <= d[3] then
      range[#range + 1] = string.format("%s (%d-%d)", d[1], d[2], d[3])
    end
  end
  if #opened > 0 then
    parts[#parts + 1] = L"bu seviyede açılan zindan: " .. table.concat(opened, ", ")
  end
  if #range > 0 then
    parts[#parts + 1] = L"seviyene uygun zindanlar: " .. table.concat(range, ", ")
  end
  return table.concat(parts, "; ")
end

-- Quest chain: after a turn-in, a quiet "Turned in: X. Is there a follow-up?" (not again within
-- 3 minutes: batch turn-ins give one); taking a new quest drops it. Setting DB.chainOffer.
Feat.CHAIN_AGAIN = 3 * 60
function Feat.chainOffer(questID, title)
  if DB.chainOffer == false or type(title) ~= "string" or title == "" then
    return
  end
  if Feat.chainAt and time() - Feat.chainAt < Feat.CHAIN_AGAIN then
    return
  end
  Feat.chainAt = time()
  offer("chain", string.format(L"Teslim edildi: %s. Devamı var mı?", utf8sub(title, 40)),
    string.format(L"\"%s\" görevini teslim ettim. Bu zincirin devamı var mı, sıradaki görevi kimden ve nerede alırım? Devamı yoksa yakında ne yapayım?", title),
    nil, nil, true)
end

---------------------------------------------------------------------------
-- Pet taming guide (hunters): a quick question "which beast should I tame here?" (the pet line in
-- the context already lists the pet's abilities), and the stable: when the stable window opens
-- (PET_STABLE_SHOW) the stabled pets are saved per character and go with the rich context
-- ("Ahır (gg.aa): Wolf, 12; ..."). Classic GetStablePetInfo(i) or C_StableInfo.GetStablePetInfo(i)
-- (table), both pcall'd; neither is confirmed on WoW Forever yet.
---------------------------------------------------------------------------

Feat.Stable = { SLOTS = 5 }

function Feat.Stable.read()
  local pets = {}
  for i = 1, Feat.Stable.SLOTS do
    local name, level, family
    local info = Feat.apiIn("C_StableInfo", "GetStablePetInfo", i)
    if type(info) == "table" then
      name, level, family = info.name, info.level, info.familyName or info.family
    else
      local _, n, l, f = Feat.api("GetStablePetInfo", i)
      name, level, family = n, l, f
    end
    if type(name) == "string" and name ~= "" then
      pets[#pets + 1] = string.format("%s (%s, %s)", name, tostring(family or "?"), tostring(level or "?"))
    end
  end
  return pets
end

function Feat.Stable.save()
  local pets = Feat.Stable.read()
  DB.stable = DB.stable or {}
  DB.stable[charKey()] = { at = time(), pets = pets }
end

function Feat.Stable.text()
  local st = DB.stable and DB.stable[charKey()]
  if not st or type(st.pets) ~= "table" then
    return nil
  end
  return string.format(L"Ahır (%s tarihinde görüldü): ", date("%d.%m", st.at or 0))
    .. (#st.pets > 0 and table.concat(st.pets, "; ") or L"boş")
end

function Feat.Stable.isHunter()
  local _, class = Feat.api("UnitClass", "player")
  return class == "HUNTER"
end

function Feat.Stable.start()
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "PET_STABLE_SHOW")
  pcall(f.RegisterEvent, f, "PET_STABLE_UPDATE")
  f:SetScript("OnEvent", function()
    Feat.later("stable", 0.5, Feat.Stable.save)
  end)
end

---------------------------------------------------------------------------
-- Profession plan: while a profession window is open (TRADE_SKILL_SHOW) the addon reads the skill
-- line and the recipes (old GetTradeSkill* API with reagents and bag counts; or C_TradeSkillUI
-- names and difficulty only), offers a quiet "Tailoring 74/150: how do I level it?" and gives the
-- list to a question typed while it is open. Nothing is crafted: the player makes the items.
---------------------------------------------------------------------------

Feat.Prof = { MAX = 25, ORDER = { optimal = 1, medium = 2, easy = 3, trivial = 4 } }

function Feat.Prof.colorName(kind)
  local names = { optimal = L"turuncu", medium = L"sarı", easy = L"yeşil", trivial = L"gri" }
  return names[kind or ""] or tostring(kind or "?")
end

function Feat.Prof.read()
  local P = Feat.Prof
  local line, rank, maxRank = Feat.api("GetTradeSkillLine")
  local recipes = {}
  local n = tonumber((Feat.api("GetNumTradeSkills"))) or 0
  for i = 1, n do
    local name, kind, available = Feat.api("GetTradeSkillInfo", i)
    if type(name) == "string" and kind ~= "header" and kind ~= "subheader" then
      local reagents = {}
      for r = 1, tonumber((Feat.api("GetTradeSkillNumReagents", i))) or 0 do
        local rName, _, need, have = Feat.api("GetTradeSkillReagentInfo", i, r)
        if type(rName) == "string" then
          reagents[#reagents + 1] = string.format("%s %s/%s", rName, tostring(have or 0), tostring(need or "?"))
        end
      end
      recipes[#recipes + 1] = { name = name, kind = kind, available = tonumber(available) or 0, reagents = reagents }
    end
  end
  if #recipes == 0 then
    local ids = Feat.apiIn("C_TradeSkillUI", "GetAllRecipeIDs")
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
      local info = Feat.apiIn("C_TradeSkillUI", "GetRecipeInfo", id)
      if type(info) == "table" and type(info.name) == "string" and info.learned ~= false then
        local kinds = { [0] = "optimal", [1] = "medium", [2] = "easy", [3] = "trivial" }
        recipes[#recipes + 1] = { name = info.name, kind = kinds[info.relativeDifficulty] or "easy", available = tonumber(info.numAvailable) or 0, reagents = {} }
      end
    end
    if not line then
      local skill = Feat.apiIn("C_TradeSkillUI", "GetProfessionInfoBySkillLineID", Feat.apiIn("C_TradeSkillUI", "GetTradeSkillLine"))
      if type(skill) == "table" then
        line, rank, maxRank = skill.professionName, skill.skillLevel, skill.maxSkillLevel
      end
    end
  end
  table.sort(recipes, function(a, b)
    local oa, ob = P.ORDER[a.kind] or 5, P.ORDER[b.kind] or 5
    if oa ~= ob then
      return oa < ob
    end
    return a.name < b.name
  end)
  return line, tonumber(rank), tonumber(maxRank), recipes
end

function Feat.Prof.text()
  local line, rank, maxRank, recipes = Feat.Prof.read()
  if type(line) ~= "string" or #recipes == 0 then
    return nil
  end
  local rows, gray = {}, 0
  for _, r in ipairs(recipes) do
    if r.kind == "trivial" then
      gray = gray + 1
    elseif #rows < Feat.Prof.MAX then
      rows[#rows + 1] = string.format(L"%s (%s; yapılabilir %d%s)", r.name, Feat.Prof.colorName(r.kind), r.available,
        #r.reagents > 0 and ("; " .. L"malzeme: " .. table.concat(r.reagents, ", ")) or "")
    end
  end
  return string.format(L"Meslek penceresi: %s %s/%s (açık). Beceri kazandıranlar (turuncu kesin, sarı çoğunlukla, yeşil bazen): %s. Beceri vermeyen (gri) tarif: %d. Malzemelerde sayılar: çantada / gerekli.",
    line, tostring(rank or "?"), tostring(maxRank or "?"), #rows > 0 and table.concat(rows, "; ") or L"yok", gray), line, rank, maxRank
end

function Feat.Prof.offer()
  if not Feat.Prof.open then
    return
  end
  local text, line, rank, maxRank = Feat.Prof.text()
  if not text then
    return
  end
  offer("prof", string.format(L"Meslek: %s %s/%s. Nasıl yükselteyim?", line, tostring(rank or "?"), tostring(maxRank or "?")),
    L"Meslek penceremdeki listeye göre becerimi en ucuza nasıl yükseltirim? Hangi tarifleri hangi sırayla, kaçar tane yapayım? Eksik malzemeler için alışveriş listesi çıkar (çantamdakini düş).",
    text, nil, true)
end

-- A question typed while the window is open sees the list (not twice when it came from the offer).
function Feat.Prof.context()
  if not Feat.Prof.open or (type(Feat.extra) == "string" and Feat.extra:find(L"Meslek penceresi", 1, true)) then
    return nil
  end
  return (Feat.Prof.text())
end

function Feat.Prof.start()
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event)
    if event == "TRADE_SKILL_SHOW" then
      Feat.Prof.open = true
      Feat.later("prof", 0.5, Feat.Prof.offer)
    else
      Feat.Prof.open = nil
      dropOffers("prof")
    end
  end)
end

---------------------------------------------------------------------------
-- Dungeon "what now?": inside a dungeon whose card is saved (DB.cards), its "Boss: <name> -
-- <tactic>" lines are the order. Boss kills come from ENCOUNTER_END (success), BOSS_KILL or the
-- combat log's UNIT_DIED (each registered with pcall; which ones fire on WoW Forever is not known
-- yet). After a kill a quiet suggestion shows the next boss's tactic in the chat (no question to
-- Claude); /ai simdi does the same; questions inside carry "Zindan ilerlemesi: ...". The kills
-- are forgotten when another instance is entered.
---------------------------------------------------------------------------

Feat.Dungeon = { killed = {} }

function Feat.Dungeon.name()
  local inside = Feat.api("IsInInstance")
  if not inside then
    return nil
  end
  local name = plain(Feat.api("GetInstanceInfo"))
  return type(name) == "string" and name ~= "" and name or nil
end

function Feat.Dungeon.bosses()
  local name = Feat.Dungeon.name()
  local card = name and DB.cards and DB.cards[name]
  local list = {}
  for line in tostring(card and card.t or ""):gmatch("[^\n]+") do
    local boss, tactic = line:match("^[%s%-]*Boss:%s*(.-)%s+[%-–]%s+(.+)$")
    boss = boss or line:match("^[%s%-]*Boss:%s*(.-)%s*$")
    if boss and boss ~= "" then
      list[#list + 1] = { name = boss, tactic = tactic or "" }
    end
  end
  return list, name
end

-- The card's boss matching a dead unit's name (case ignored; "Edwin VanCleef" matches "VanCleef").
function Feat.Dungeon.match(dead)
  dead = tostring(dead or ""):lower()
  if dead == "" then
    return nil
  end
  for _, b in ipairs((Feat.Dungeon.bosses())) do
    local n = b.name:lower()
    if n == dead or n:find(dead, 1, true) or dead:find(n, 1, true) then
      return b
    end
  end
end

function Feat.Dungeon.next()
  local list = Feat.Dungeon.bosses()
  local done = {}
  for _, b in ipairs(list) do
    if Feat.Dungeon.killed[b.name] then
      done[#done + 1] = b.name
    end
  end
  for _, b in ipairs(list) do
    if not Feat.Dungeon.killed[b.name] then
      return b, done, list
    end
  end
  return nil, done, list
end

function Feat.Dungeon.contextText()
  local b, done, list = Feat.Dungeon.next()
  if #list == 0 then
    return nil
  end
  return L"Zindan ilerlemesi (kartın boss sırasıyla): öldürülen: " .. (#done > 0 and table.concat(done, ", ") or L"henüz yok")
    .. "; " .. (b and (L"sıradaki: " .. b.name) or L"karttaki bütün bosslar öldü")
end

function Feat.Dungeon.show()
  frame:Show()
  showChat()
  local b, done, list = Feat.Dungeon.next()
  if #list == 0 then
    display("sys", L"Bu zindanın kaydedilmiş kartı yok (ya da zindanda değilsin). Kart için: /ai zindan")
    return
  end
  if not b then
    display("sys", L"Karttaki bütün bosslar öldü. Sıradaki iş için Claude'a sorabilirsin.")
    return
  end
  display("sys", string.format(L"Sıradaki boss (%d/%d): %s", #done + 1, #list, b.name) .. (b.tactic ~= "" and (" - " .. b.tactic) or ""))
end

function Feat.Dungeon.kill(name)
  local b = Feat.Dungeon.match(name)
  if not b or Feat.Dungeon.killed[b.name] then
    return
  end
  Feat.Dungeon.killed[b.name] = true
  local nextBoss = Feat.Dungeon.next()
  offer("nextboss", nextBoss and string.format(L"%s öldü. Sıradaki: %s (taktik?)", b.name, nextBoss.name)
    or string.format(L"%s öldü: karttaki son boss.", b.name), nil, nil, Feat.Dungeon.show, true)
end

function Feat.Dungeon.onEvent(event, ...)
  local D = Feat.Dungeon
  if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
    local name = D.name()
    if name and name ~= D.current then
      D.current, D.killed = name, {}
    end
    if not name then
      dropOffers("nextboss")
    end
  elseif event == "ENCOUNTER_END" then
    local _, name, _, _, success = ...
    if success == 1 or success == true then
      D.kill(name)
    end
  elseif event == "BOSS_KILL" then
    local _, name = ...
    D.kill(name)
  elseif event == "COMBAT_LOG_EVENT_UNFILTERED" and D.current then
    local get = CombatLogGetCurrentEventInfo
    if type(get) == "function" then
      local ok, _, sub, _, _, _, _, _, _, destName = pcall(get)
      if ok and sub == "UNIT_DIED" and not (issecretvalue and issecretvalue(destName)) then
        D.kill(destName)
      end
    end
  end
end

function Feat.Dungeon.start()
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ENCOUNTER_END", "BOSS_KILL" }) do
    pcall(f.RegisterEvent, f, e)
  end
  -- The combat log only when Death.start could open it: in Forever it is closed to addons and
  -- registering it anyway is a blocked action (the "only Blizzard UI" popup); pcall does not stop that.
  if Death.logging then
    pcall(f.RegisterEvent, f, "COMBAT_LOG_EVENT_UNFILTERED")
  end
  f:SetScript("OnEvent", function(_, event, ...)
    safe(Feat.Dungeon.onEvent, event, ...)
  end)
end

function Feat.Sess.start()
  local S = Feat.Sess
  S.begin()
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_XP_UPDATE", "QUEST_TURNED_IN", "PLAYER_DEAD", "PLAYER_MONEY", "PLAYER_LOGOUT" }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event)
    safe(S.onEvent, event)
  end)
  C_Timer.After(9, function()
    safe(S.offer) -- after the recap (8 s), quiet: it goes behind it
    safe(Feat.newsOffer) -- "new in this version", once
  end)
end

---------------------------------------------------------------------------
-- Çeviri: gelen sohbet satırlarının yanına [Çevir]; cevap aynı sohbet penceresine
-- yazılır. /cevir <Türkçe> İngilizcesini verir, [Sohbete yaz] onu yazma kutusuna koyar.
---------------------------------------------------------------------------

Tr.GROUP = {
  CHAT_MSG_WHISPER = true,
  CHAT_MSG_BN_WHISPER = true,
  CHAT_MSG_PARTY = true,
  CHAT_MSG_PARTY_LEADER = true,
  CHAT_MSG_RAID = true,
  CHAT_MSG_RAID_LEADER = true,
  CHAT_MSG_RAID_WARNING = true,
  CHAT_MSG_INSTANCE_CHAT = true,
  CHAT_MSG_INSTANCE_CHAT_LEADER = true,
  CHAT_MSG_GUILD = true,
  CHAT_MSG_OFFICER = true,
}
Tr.PUBLIC = { CHAT_MSG_SAY = true, CHAT_MSG_YELL = true, CHAT_MSG_CHANNEL = true }
Tr.MODE_TEXT = { group = "Fısıltı, grup, guild", all = "Bütün kanallar", off = "Kapalı" }
Tr.NEXT = { group = "all", all = "off", off = "group" }

function Tr.mode()
  return Tr.MODE_TEXT[DB.translate or ""] and DB.translate or "group"
end

-- Oyuncunun baktığı sohbet penceresine yazar.
function Tr.print(text)
  local f = SELECTED_CHAT_FRAME or DEFAULT_CHAT_FRAME
  if f then
    f:AddMessage("|cffd97757Claude|r " .. text, 0.9, 0.9, 0.9)
  end
end

function Tr.oneLine(text)
  local t = tostring(text or ""):gsub("%s*\n+%s*", "  ")
  return strtrim(t)
end

function Tr.link(kind, n, label)
  return string.format("%s|Haddon:claudechat:%s:%d:0|h[%s]|h|r", LINK_COLOR, kind, n, label)
end

-- Sohbet süzgeci: false = mesaj gösterilsin; ikinci değer mesajın yeni hâli.
-- Lines without [Çevir] (public channels, translation off) still feed Feat.Phrase: who
-- posted LFM or whispered last, and a small [?] link when the line has abbreviations.
function Tr.filter(_, event, msg, author, ...)
  local mode = Tr.mode()
  local linked = mode ~= "off" and (Tr.GROUP[event] or (mode == "all" and Tr.PUBLIC[event])) and true or false
  local P = Feat.Phrase
  if not linked and not P then
    return false
  end
  if issecretvalue and (issecretvalue(msg) or issecretvalue(author)) then
    return false -- dövüşte gizli tutulan mesaj: dokunma
  end
  if type(msg) ~= "string" or type(author) ~= "string" or not msg:find("%a%a") or msg:find("claudechat:", 1, true) then
    return false
  end
  local me = UnitName("player")
  if me and (author == me or author:match("^[^%-]+") == me) then
    return false
  end
  local gloss
  if P then
    local ok, hits = pcall(P.see, event, msg, author)
    gloss = ok and hits or nil
  end
  local hint = gloss and P.hintOn()
  if not linked and not hint then
    return false
  end
  local lineID = select(9, ...)
  local id = not (issecretvalue and issecretvalue(lineID)) and tonumber(lineID) or nil
  if not id then
    Tr.seq = (Tr.seq or 0) + 1
    id = 900000000 + Tr.seq
  end
  if not Tr.lines[id] then
    Tr.lines[id] = { text = msg, author = author, gloss = gloss, event = event }
    Tr.order[#Tr.order + 1] = id
    if #Tr.order > 300 then
      Tr.lines[table.remove(Tr.order, 1)] = nil
    end
  end
  if not linked then
    return false, msg .. " " .. Tr.link("gl", id, "?"), author, ...
  end
  Tr.last = id
  return false, msg .. "  " .. Tr.link("tr", id, L"Çevir") .. (hint and (" " .. Tr.link("gl", id, "?")) or ""), author, ...
end

function Tr.translate(id)
  local line = Tr.lines[id]
  if not line then
    Tr.print(L"bu mesaj artık hatırlanmıyor.")
    return
  end
  if line.busy then
    return
  end
  line.busy = true
  -- Battle.net arkadaşının adı addon'lara yalnız |K...|k koduyla gelir: uygulamaya gitmez,
  -- sohbete kod olarak yazılır (oyun onu adla gösterir).
  local bn = line.author:find("|K", 1, true)
  Side.ask("tr", clean(line.text), { from = bn and "" or clean(line.author) }, { author = bn and line.author or clean(line.author), id = id })
end

function Tr.toEnglish(text)
  text = clean(text)
  if text == "" then
    if Tr.last then
      Tr.translate(Tr.last) -- /cevir tek başına: son gelen mesajı çevir
    else
      Tr.print(L"/cevir <Türkçe metin> İngilizcesini verir. Gelen mesajların yanındaki [Çevir] Türkçeye çevirir.")
    end
    return
  end
  Tr.print(L"|cff8a8a8açevriliyor: " .. text .. "|r")
  Side.ask("tren", text, nil, { src = text })
end

-- Sohbet penceresindeki bağlantılar (iki kancadan da gelebilir: bir kez işle).
function Tr.click(link)
  local kind, n = tostring(link or ""):match("^addon:claudechat:(%a+):(%d+)")
  if kind ~= "tr" and kind ~= "trw" and kind ~= "tt" and kind ~= "rl" and kind ~= "gl" and kind ~= "trp"
    and kind ~= "rp" and kind ~= "ry" then
    return
  end
  local now = GetTime()
  if Tr.clicked == link and Tr.clickedAt == now then
    return
  end
  Tr.clicked, Tr.clickedAt = link, now
  n = tonumber(n)
  if kind == "tt" then
    Feat.linkClicked("sohbet") -- /ai test
  elseif kind == "rl" then
    Feat.reload() -- posta kutuları bitti
  elseif kind == "tr" then
    Tr.translate(n)
  elseif kind == "gl" then
    if Feat.Phrase then
      Feat.Phrase.explain(n) -- [?]: the line's abbreviations into the chat
    end
  elseif kind == "trp" then
    if Feat.Phrase then
      Feat.Phrase.save((Tr.sources or {})[n], Tr.results[n]) -- [İfadelerime ekle]
    end
  elseif kind == "rp" then
    Tr.reply(n) -- [Cevapla] under a translation
  elseif kind == "ry" then
    Tr.putReply(n) -- one suggested reply into the chat box
  else
    local text = Tr.results[n]
    local open = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)
    if text and open then
      pcall(open, text)
    end
  end
end

Side.handlers.tr = function(data, a, text)
  local line = Tr.lines[data.id]
  if line then
    line.busy = nil
  end
  -- Başka addon'lar (Whispers) çeviriyi sohbet satırının numarasıyla alır, sohbete yazılanı
  -- ayrıştırmaları gerekmez: EventRegistry "ClaudeChat.Translation" (numara, başarılı mı, metin).
  if EventRegistry and EventRegistry.TriggerEvent then
    pcall(EventRegistry.TriggerEvent, EventRegistry, "ClaudeChat.Translation", data.id, a.ok ~= false, Tr.oneLine(text))
  end
  if a.ok == false then
    Tr.print(L"çeviri olmadı: " .. Tr.oneLine(text))
    return
  end
  local who = tostring(data.author or ""):match("^[^%-]+") or "?"
  local reply = Tr.lines[data.id] and ("  " .. Tr.link("rp", data.id, L"Cevapla")) or ""
  Tr.print("|cff8a8a8a" .. who .. ":|r " .. Tr.oneLine(text) .. reply)
end

-- [Cevapla]: Claude translates the line again and suggests up to three English replies. Where a
-- reply goes follows the line's chat: a whisper back (also for public channels, so an answer to
-- a trade post is not posted to everyone), /p, /raid, /i, /g, /o, /s, /y.
Tr.CHANNEL = {
  CHAT_MSG_WHISPER = "whisper", CHAT_MSG_BN_WHISPER = "whisper",
  CHAT_MSG_PARTY = "party", CHAT_MSG_PARTY_LEADER = "party",
  CHAT_MSG_RAID = "raid", CHAT_MSG_RAID_LEADER = "raid", CHAT_MSG_RAID_WARNING = "raid",
  CHAT_MSG_INSTANCE_CHAT = "instance", CHAT_MSG_INSTANCE_CHAT_LEADER = "instance",
  CHAT_MSG_GUILD = "guild", CHAT_MSG_OFFICER = "officer",
  CHAT_MSG_SAY = "say", CHAT_MSG_YELL = "yell", CHAT_MSG_CHANNEL = "channel",
}
Tr.PREFIX = { party = "/p ", raid = "/raid ", instance = "/i ", guild = "/g ", officer = "/o ", say = "/s ", yell = "/y " }

-- Who the player is, in one short line (no names of other players, no chat).
function Tr.shortContext()
  local zone = (GetRealZoneText and GetRealZoneText()) or ""
  local group = safe(groupText) or L"grupta değil"
  return (safe(characterText) or "") .. "; " .. string.format(L"bölge: %s", zone) .. "; " .. group
end

function Tr.reply(id)
  local line = Tr.lines[id]
  if not line then
    Tr.print(L"bu mesaj artık hatırlanmıyor.")
    return
  end
  if line.replyBusy then
    return
  end
  line.replyBusy = true
  -- Same guard as Tr.translate: a Battle.net friend's |K...|k name never goes to the app.
  local bn = line.author:find("|K", 1, true)
  Tr.print(L"|cff8a8a8acevap önerileri hazırlanıyor...|r")
  Side.ask("cevap", clean(line.text), {
    from = bn and "" or clean(line.author),
    ch = Tr.CHANNEL[line.event or ""] or "whisper",
    ctx = Tr.shortContext(),
  }, { id = id, author = line.author, event = line.event })
end

-- The suggested replies of a "cevap" answer: {t, m} tables (plain strings are accepted too).
function Tr.replyList(rp)
  local out = {}
  for _, r in ipairs(type(rp) == "table" and rp or {}) do
    local t = type(r) == "table" and r.t or r
    if type(t) == "string" then
      t = strtrim((t:gsub("|", "")))
      if t ~= "" and #out < 3 then
        local m = type(r) == "table" and type(r.m) == "string" and strtrim((r.m:gsub("|", ""))) or nil
        out[#out + 1] = { t = t, m = m ~= "" and m or nil }
      end
    end
  end
  return out
end

Side.handlers.cevap = function(data, a, text)
  local line = Tr.lines[data.id]
  if line then
    line.replyBusy = nil
  end
  local replies = a.ok ~= false and Tr.replyList(a.rp) or {}
  local first = Tr.oneLine((tostring(text or "")):match("^[^\n]*") or "")
  -- Other addons get the result by line ID; "ClaudeChat.Translation" stays as it was.
  if EventRegistry and EventRegistry.TriggerEvent then
    local texts = {}
    for i, r in ipairs(replies) do
      texts[i] = r.t
    end
    pcall(EventRegistry.TriggerEvent, EventRegistry, "ClaudeChat.Reply", data.id, a.ok ~= false, first, texts)
  end
  if a.ok == false then
    Tr.print(L"cevap önerisi olmadı: " .. Tr.oneLine(text))
    return
  end
  local who = tostring(data.author or ""):match("^[^%-]+") or "?"
  if first ~= "" then
    Tr.print("|cff8a8a8a" .. who .. ":|r " .. first)
  end
  if #replies == 0 then
    Tr.print(L"Claude bu mesaja cevap önermedi.")
    return
  end
  Tr.replies = Tr.replies or {}
  for _, r in ipairs(replies) do
    Tr.counter = Tr.counter + 1
    Tr.replies[Tr.counter] = { t = r.t, author = data.author, event = data.event }
    local meaning = r.m and Feat.lang() == "tr" and ("  |cff8a8a8a(" .. r.m .. ")|r") or ""
    Tr.print("» " .. Tr.link("ry", Tr.counter, r.t) .. meaning)
  end
  Tr.print(L"|cff8a8a8aTıkla: cevap sohbet kutusuna yazılır, Enter'a sen basarsın.|r")
end

-- A clicked reply: into the game's chat box with the line's prefix; the player presses Enter.
function Tr.putReply(n)
  local r = Tr.replies and Tr.replies[n]
  if not r then
    Tr.print(L"bu cevap artık hatırlanmıyor.")
    return
  end
  local open = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)
  local ch = Tr.CHANNEL[r.event or ""] or "whisper"
  local author = tostring(r.author or "")
  if ch == "whisper" or ch == "channel" then
    if author:find("|K", 1, true) then
      -- Battle.net friend: the game's own BN whisper box with the name code, then the text;
      -- if that is not there, /r (reply to the last whisper).
      local tell = ChatFrame_SendBNetTell or (ChatFrameUtil and ChatFrameUtil.SendBNetTell)
      local box = tell and pcall(tell, author) and ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()
      if box and pcall(box.Insert, box, r.t) then
        return true
      end
      return open and pcall(open, "/r " .. r.t) or false
    end
    return open and pcall(open, "/w " .. author .. " " .. r.t) or false
  end
  return open and pcall(open, (Tr.PREFIX[ch] or "") .. r.t) or false
end

Side.handlers.tren = function(data, a, text)
  if a.ok == false then
    Tr.print(L"çeviri olmadı: " .. Tr.oneLine(text))
    return
  end
  text = Tr.oneLine(text)
  Tr.counter = Tr.counter + 1
  Tr.results[Tr.counter] = (text:gsub("||", "|"))
  Tr.sources = Tr.sources or {}
  Tr.sources[Tr.counter] = data and data.src
  local save = Feat.Phrase and ("  " .. Tr.link("trp", Tr.counter, L"İfadelerime ekle")) or ""
  Tr.print(L"İngilizcesi: " .. text .. "  " .. Tr.link("trw", Tr.counter, L"Sohbete yaz") .. save)
end

function Tr.install()
  if Tr.installed then
    return
  end
  Tr.installed = true
  local add = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
  if add then
    for event in pairs(Tr.GROUP) do
      pcall(add, event, Tr.filter)
    end
    for event in pairs(Tr.PUBLIC) do
      pcall(add, event, Tr.filter)
    end
  end
  if EventRegistry and EventRegistry.RegisterCallback then
    pcall(EventRegistry.RegisterCallback, EventRegistry, "SetItemRef", function(_, link)
      Tr.click(link)
    end, Tr)
  end
  if SetItemRef then
    pcall(hooksecurefunc, "SetItemRef", function(link)
      Tr.click(link)
    end)
  end
end

SLASH_CLAUDECEVIR1 = "/cevir"
SlashCmdList.CLAUDECEVIR = function(msg)
  Tr.toEnglish(msg)
end

---------------------------------------------------------------------------
-- Quick English phrases and the abbreviation glossary (Feat.Phrase). The quick menu's
-- "İfadeler" submenu puts a ready English line into the game's chat box with the right
-- prefix (/p, /raid, /i, /g or /w <who whispered or posted LFM last>); the player presses
-- Enter, nothing is sent by the addon. Tr.filter feeds Feat.Phrase.see with every incoming
-- line (also public ones), so lines with abbreviations get a small [?] link that explains
-- them. Only addon:claudechat: links are handled (Tr.click); WoWTR and Whispers also touch
-- the chat, so nothing here replaces a Blizzard function.
---------------------------------------------------------------------------

-- Categories: cat is the Turkish menu name (L at use), tr is the Turkish meaning shown next
-- to the English line in the Turkish interface (the English interface shows en only).
Feat.PHRASES = {
  { cat = "Grup isteme", items = {
    { tr = "Grubunuza katılabilir miyim?", en = "Hi, can I join your group?" },
    { tr = "Davet eder misin?", en = "Could you invite me please?" },
    { tr = "Bu göreve grup arıyorum", en = "LFG for this quest, anyone want to group?" },
    { tr = "Hangi görevi yapıyorsunuz?", en = "Which quest are you doing?" },
    { tr = "Birlikte yapalım mı?", en = "Want to team up for this one?" },
    { tr = "Hunter'ım, seviyem uygun", en = "I'm a hunter, my level fits. Inv?" },
    { tr = "Grupta yer var mı?", en = "Do you still need someone?" },
  } },
  { cat = "Zindan içi", items = {
    { tr = "Hazırım", en = "Ready." },
    { tr = "Bir dakika bekleyin", en = "One sec please, wait for me." },
    { tr = "Manam bitti, içiyorum", en = "OOM, drinking." },
    { tr = "Hangi düşmanı vurayım?", en = "Which target should I attack first?" },
    { tr = "Tuzak kuruyorum, dikkat", en = "I'll trap this one, don't break it please." },
    { tr = "Pet'im çekebilir", en = "My pet can tank the adds." },
    { tr = "Yavaş gidelim lütfen", en = "Can we slow down a bit please?" },
    { tr = "Öldüm, ruhumla geliyorum", en = "I died, running back." },
    { tr = "Bu eşya bana yarar, need atabilir miyim?", en = "That item is an upgrade for me, ok if I need?" },
  } },
  { cat = "Ticaret", items = {
    { tr = "Fiyatı ne kadar?", en = "How much do you want for it?" },
    { tr = "Hâlâ satıyor musun?", en = "Still selling it?" },
    { tr = "Biraz indirim olur mu?", en = "Could you go a bit lower?" },
    { tr = "Anlaştık, takas açıyorum", en = "Deal, opening trade." },
    { tr = "Postayla gönderebilir misin?", en = "Can you send it by mail?" },
    { tr = "İlgilenmiyorum, teşekkürler", en = "No thanks, not interested." },
  } },
  { cat = "Vedalaşma", items = {
    { tr = "Teşekkürler, iyi oyunlar", en = "Thanks for the group, have fun!" },
    { tr = "Gitmem gerek, hoşça kalın", en = "I have to go, bye all." },
    { tr = "Hemen dönüyorum", en = "brb" },
    { tr = "Tekrar görüşelim", en = "Add me, let's group again sometime." },
    { tr = "İyi geceler", en = "Good night all!" },
  } },
}

-- Abbreviations: term = { spelled out, Turkish meaning, English meaning, weak }. A weak term
-- is also an everyday word: it is explained, but alone it does not add the [?] link.
Feat.GLOSSARY = {
  lfm = { "looking for more", "Grup eksik oyuncu arıyor; katılmak için fısılda", "The group needs more players; whisper to join" },
  lfg = { "looking for group", "Katılacak grup arıyor", "Looking for a group to join" },
  lf = { "looking for", "... arıyor", "Looking for ..." },
  inc = { "incoming", "Düşman geliyor (ya da: geliyorum)", "Enemies coming (or: I'm on my way)" },
  oom = { "out of mana", "Manası bitti, içmesi lazım", "Out of mana, needs to drink" },
  cc = { "crowd control", "Düşmanı etkisiz bırakma (koyun, tuzak, sap...)", "Keeping a mob out of the fight (sheep, trap, sap...)" },
  mt = { "main tank", "Ana tank", "Main tank" },
  ot = { "off tank", "Yedek tank: fazla düşmanları tutar", "Second tank, holds the extra mobs" },
  sap = { "Sap", "Rogue'un dövüş öncesi uyutması; vurma", "A rogue's out-of-combat stun; don't hit that mob", true },
  sheep = { "Polymorph", "Mage'in koyuna çevirmesi; vurma, bozulur", "A mage's Polymorph; don't hit it or it breaks", true },
  poly = { "Polymorph", "Mage'in koyuna çevirmesi; vurma, bozulur", "A mage's Polymorph; don't hit it or it breaks" },
  trap = { "Freezing Trap", "Hunter'ın donduran tuzağı; tuzaklı düşmana vurma", "A hunter's Freezing Trap; don't hit the trapped mob", true },
  pull = { "pull", "Düşmanı gruba çekmek (ilk vuruş)", "Bringing a mob to the group (the first hit)", true },
  puller = { "puller", "Düşmanları çeken kişi", "The one who pulls the mobs" },
  aggro = { "aggro", "Düşmanın kime saldırdığı; tanktan başkası alırsa tehlike", "Who the mob attacks; dangerous if it is not the tank" },
  agro = { "aggro", "Düşmanın kime saldırdığı", "Who the mob attacks" },
  add = { "add", "Dövüşe sonradan katılan düşman", "A mob that joins the fight late", true },
  adds = { "adds", "Dövüşe sonradan katılan düşmanlar", "Mobs that join the fight late" },
  ninja = { "ninja", "İzinsiz ganimet kapan kişi", "Someone who takes loot unfairly" },
  hr = { "hard reserve", "O eşya önceden ayrılmış; zar atma", "That item is reserved; don't roll on it" },
  sr = { "soft reserve", "Eşyayı önceden isteyenler arasında zar", "Roll only among those who reserved it" },
  res = { "reserved / resurrect", "Ayrılmış eşya ya da diriltme", "Reserved item, or resurrect" },
  rez = { "resurrect", "Diriltme", "Resurrect" },
  brb = { "be right back", "Hemen dönüyorum", "Back in a moment" },
  afk = { "away from keyboard", "Klavyenin başında değil", "Away from the keyboard" },
  wts = { "want to sell", "Satıyor", "Selling" },
  wtb = { "want to buy", "Alıyor", "Buying" },
  wtt = { "want to trade", "Takas istiyor", "Wants to trade" },
  pst = { "please send tell", "Fısılda (özel mesaj at)", "Whisper me" },
  pm = { "private message", "Özel mesaj (fısıltı)", "A whisper" },
  inv = { "invite", "Gruba davet (et)", "Invite to the group" },
  lvl = { "level", "Seviye", "Level" },
  ilvl = { "item level", "Eşya seviyesi", "Item level" },
  dps = { "damage per second / damage dealer", "Hasar veren oyuncu (ya da saniyedeki hasar)", "A damage dealer (or damage per second)" },
  heals = { "healer", "İyileştirici", "Healer" },
  aoe = { "area of effect", "Alan hasarı; birden çok düşmana", "Area damage, hits many mobs" },
  los = { "line of sight", "Görüş hattı: düşmanı köşeye çekmek", "Line of sight; pull the mob around a corner" },
  cd = { "cooldown", "Bekleme süresi", "Cooldown" },
  cds = { "cooldowns", "Güçlü yeteneklerin bekleme süreleri", "Big abilities on cooldown" },
  buff = { "buff", "Güçlendirme büyüsü", "A helpful spell", true },
  rdy = { "ready", "Hazır", "Ready" },
  ty = { "thank you", "Teşekkürler", "Thank you" },
  thx = { "thanks", "Teşekkürler", "Thanks" },
  np = { "no problem", "Rica ederim", "No problem" },
  gg = { "good game", "İyi oyundu", "Good game" },
  omw = { "on my way", "Yoldayım, geliyorum", "On my way" },
  otw = { "on the way", "Yoldayım", "On the way" },
  idk = { "I don't know", "Bilmiyorum", "I don't know" },
  ofc = { "of course", "Tabii ki", "Of course" },
  nvm = { "never mind", "Boş ver", "Never mind" },
  bbl = { "be back later", "Sonra döneceğim", "Back later" },
  gtg = { "got to go", "Gitmem gerek", "Has to go" },
  bop = { "bind on pickup", "Alınca bağlanır: satılamaz", "Binds when picked up, can't be sold" },
  boe = { "bind on equip", "Giyince bağlanır: satılabilir", "Binds when equipped, can be sold" },
  mob = { "mob", "Düşman yaratık", "An enemy creature", true },
  pat = { "patrol", "Gezen düşman; dikkat, kendiliğinden gelir", "A patrolling mob; it walks into you" },
  kos = { "kill on sight", "Görünce öldür", "Kill on sight" },
  ks = { "kill steal", "Başkasının düşmanını kapmak", "Taking someone else's kill" },
  gank = { "gank", "Zayıfı ya da meşgulü öldürmek (PvP)", "Killing a weaker or busy player (PvP)" },
  wipe = { "wipe", "Bütün grup öldü", "The whole group died", true },
  corpse = { "corpse run", "Ruhla cesede koşmak", "Running back to your body as a ghost", true },
  summ = { "summon", "Çağırma (warlock taşı)", "Summon (warlock)" },
  sum = { "summon", "Çağırma (warlock taşı)", "Summon (warlock)", true },
  dm = { "Deadmines / Dire Maul", "Zindan: Deadmines (ya da Dire Maul)", "Dungeon: Deadmines (or Dire Maul)" },
  wc = { "Wailing Caverns", "Zindan: Wailing Caverns", "Dungeon: Wailing Caverns" },
  sfk = { "Shadowfang Keep", "Zindan: Shadowfang Keep", "Dungeon: Shadowfang Keep" },
  bfd = { "Blackfathom Deeps", "Zindan: Blackfathom Deeps", "Dungeon: Blackfathom Deeps" },
  rfc = { "Ragefire Chasm", "Zindan: Ragefire Chasm", "Dungeon: Ragefire Chasm" },
  rfk = { "Razorfen Kraul", "Zindan: Razorfen Kraul", "Dungeon: Razorfen Kraul" },
  sm = { "Scarlet Monastery", "Zindan: Scarlet Monastery", "Dungeon: Scarlet Monastery" },
  gy = { "graveyard", "Mezarlık (Scarlet Monastery'nin bir kanadı da)", "Graveyard (also a Scarlet Monastery wing)" },
}

Feat.Phrase = { MAX_SAVED = 40, RECENT = 15 * 60, MAX_GLOSS = 6 }

-- Words of a chat line, lower case; links, colors and textures are removed first.
function Feat.Phrase.words(msg)
  local t = tostring(msg or ""):gsub("|H.-|h.-|h", " "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    :gsub("|T.-|t", " "):gsub("|K.-|k", " "):lower()
  return t:gmatch("[%w']+")
end

-- The glossary terms of a line (in order, each once, at most MAX_GLOSS); nil when only weak
-- (everyday) terms or none were found. "lf2m" counts as lfm.
function Feat.Phrase.terms(msg)
  local P = Feat.Phrase
  local hits, seen, strong = {}, {}, false
  for w in P.words(msg) do
    w = w:gsub("'s$", "")
    if w:find("^lf%d+m$") then
      w = "lfm"
    end
    local g = Feat.GLOSSARY[w]
    if g and not seen[w] and #hits < P.MAX_GLOSS then
      seen[w] = true
      hits[#hits + 1] = w
      strong = strong or not g[4]
    end
  end
  return strong and hits or nil
end

-- Called by Tr.filter for every incoming line: remembers who whispered last and who posted
-- LFM / LFG last (targets of the phrase menu), returns the line's glossary terms.
function Feat.Phrase.see(event, msg, author)
  local P = Feat.Phrase
  local hits = P.terms(msg)
  local name = tostring(author or "")
  -- A Battle.net friend's name is a |K...|k code: /w does not work with it.
  if name ~= "" and not name:find("|K", 1, true) then
    if event == "CHAT_MSG_WHISPER" then
      P.whisper = { name = name, at = GetTime() }
    elseif hits and (event == "CHAT_MSG_CHANNEL" or event == "CHAT_MSG_SAY" or event == "CHAT_MSG_YELL") then
      for _, w in ipairs(hits) do
        if w == "lfm" or w == "lfg" or w == "lf" then
          P.lfm = { name = name, at = GetTime() }
          break
        end
      end
    end
  end
  return hits
end

function Feat.Phrase.hintOn()
  return DB.glossHints ~= false
end

-- "lfm (looking for more): Grup eksik oyuncu arıyor" in the interface language.
function Feat.Phrase.describe(term)
  local g = Feat.GLOSSARY[term]
  if not g then
    return nil
  end
  local meaning = Feat.lang() == "tr" and g[2] or g[3]
  if g[1]:lower() == term then
    return string.format("|cffffd200%s|r: %s", term, meaning)
  end
  return string.format("|cffffd200%s|r (%s): %s", term, g[1], meaning)
end

-- [?] on a chat line: its abbreviations into the chat.
function Feat.Phrase.explain(id)
  local line = Tr.lines[id]
  local terms = line and (line.gloss or Feat.Phrase.terms(line.text))
  if not terms then
    Tr.print(L"bu mesaj artık hatırlanmıyor.")
    return
  end
  for _, w in ipairs(terms) do
    Tr.print(Feat.Phrase.describe(w))
  end
end

-- /ai sozluk [term]: one term, or the list of all terms.
function Feat.Phrase.lookup(word)
  word = strtrim(tostring(word or "")):lower()
  if word:find("^lf%d+m$") then
    word = "lfm"
  end
  if word ~= "" and Feat.GLOSSARY[word] then
    Tr.print(Feat.Phrase.describe(word))
    return
  end
  local all = {}
  for k in pairs(Feat.GLOSSARY) do
    all[#all + 1] = k
  end
  table.sort(all)
  if word ~= "" then
    Tr.print(string.format(L"\"%s\" sözlükte yok.", word))
  end
  Tr.print(L"Sözlük: " .. table.concat(all, ", ") .. L". Tek terim için: /ai sozluk <terim>")
end

-- [İfadelerime ekle] after a /cevir answer: the English line (and its Turkish source) saved.
function Feat.Phrase.save(src, en)
  en = strtrim(tostring(en or ""))
  if en == "" then
    Tr.print(L"bu çeviri artık hatırlanmıyor.")
    return
  end
  DB.phrases = DB.phrases or {}
  for _, p in ipairs(DB.phrases) do
    if p.en == en then
      Tr.print(L"Bu ifade zaten kayıtlı: Hazır sorular > İfadeler > İfadelerim.")
      return
    end
  end
  if #DB.phrases >= Feat.Phrase.MAX_SAVED then
    table.remove(DB.phrases, 1)
  end
  DB.phrases[#DB.phrases + 1] = { en = en, tr = src and utf8sub(strtrim(tostring(src)), 80) or nil, at = time() }
  Tr.print(L"İfadelerine eklendi: Hazır sorular > İfadeler > İfadelerim.")
end

-- Where a phrase goes: right click guild; otherwise the group (raid, instance, party); out of
-- a group the last whisperer, or for "Grup isteme" the last LFM poster first (both only if
-- recent); else no prefix (say). Returns the prefix and a short name for the status line.
function Feat.Phrase.target(mouse, cat)
  local P = Feat.Phrase
  if mouse == "RightButton" then
    if IsInGuild and IsInGuild() then
      return "/g ", CHANNEL_NAMES.GUILD
    end
    return nil, L"Bir guild'de değilsin."
  end
  if IsInRaid and IsInRaid() then
    return "/raid ", CHANNEL_NAMES.RAID
  elseif IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
    return "/i ", CHANNEL_NAMES.INSTANCE_CHAT
  elseif IsInGroup and IsInGroup() then
    return "/p ", CHANNEL_NAMES.PARTY
  end
  local now = GetTime()
  local function recent(r)
    return r and now - r.at <= P.RECENT and r.name or nil
  end
  local who = (cat == "Grup isteme" and recent(P.lfm)) or recent(P.whisper)
  if who then
    return "/w " .. who .. " ", string.format(L"%s adlı oyuncuya", (who:match("^[^%-]+") or who))
  end
  return "", L"yakındakilere (/s)"
end

-- Puts the line into the game's chat box; the player checks it and presses Enter.
function Feat.Phrase.put(text, mouse, cat)
  local prefix, where = Feat.Phrase.target(mouse, cat)
  if not prefix then
    setStatus(where, 1, 0.6, 0.2)
    return false
  end
  local open = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)
  if not open or not pcall(open, prefix .. text) then
    setStatus(L"Oyunun sohbet kutusu açılamadı.", 1, 0.6, 0.2)
    return false
  end
  setStatus(string.format(L"Sohbet kutusunda (%s): göndermek için Enter'a bas.", where), 0.45, 0.9, 0.45)
  return true
end

-- One menu row: the English line, and in Turkish its meaning first.
function Feat.Phrase.rowText(p)
  if Feat.lang() == "tr" and p.tr and p.tr ~= "" then
    return p.tr .. "  |cff8a8a8a" .. p.en .. "|r"
  end
  return p.en
end

-- The submenu: categories (index nil), one category (1..n) or the saved phrases ("saved").
function Feat.Phrase.menu(which)
  local P = Feat.Phrase
  local items = {}
  local hint = { text = L"(Sol tık: grup ya da son fısıldayan; sağ tık: guild. Enter'a sen basarsın.)", color = { 0.6, 0.6, 0.6 } }
  if not which then
    for i, c in ipairs(Feat.PHRASES) do
      items[#items + 1] = { text = L(c.cat) .. " ›", onClick = function() P.menu(i) end }
    end
    local n = DB.phrases and #DB.phrases or 0
    items[#items + 1] = { text = string.format(L"İfadelerim (%d) ›", n), color = COLORS.you, onClick = function() P.menu("saved") end }
    items[#items + 1] = { text = L"Kısaltma sözlüğü (sohbete yazar)", color = { 0.55, 0.8, 1 }, onClick = function() P.lookup("") end }
    openMenu(quickButton, items)
    return
  end
  items[1] = { text = L"« Geri", color = { 0.6, 0.6, 0.6 }, onClick = function() P.menu() end }
  if which == "saved" then
    DB.phrases = DB.phrases or {}
    for i, p in ipairs(DB.phrases) do
      items[#items + 1] = {
        text = P.rowText(p),
        color = COLORS.you,
        onClick = function(mouse)
          if IsControlKeyDown and IsControlKeyDown() then
            table.remove(DB.phrases, i)
            setStatus(L"İfade silindi.")
          else
            P.put(p.en, mouse)
          end
        end,
      }
    end
    if #DB.phrases == 0 then
      items[#items + 1] = { text = L"(Boş: /cevir <Türkçe> cevabındaki [İfadelerime ekle] buraya ekler)", color = { 0.6, 0.6, 0.6 } }
    else
      items[#items + 1] = { text = L"(Silmek için Ctrl+tık)", color = { 0.6, 0.6, 0.6 } }
    end
  else
    local c = Feat.PHRASES[which]
    for _, p in ipairs(c and c.items or {}) do
      items[#items + 1] = {
        text = P.rowText(p),
        onClick = function(mouse)
          P.put(p.en, mouse, c.cat)
        end,
      }
    end
  end
  items[#items + 1] = hint
  openMenu(quickButton, items)
end

---------------------------------------------------------------------------
-- Rehber modu: "Rehber: ..." diye başlayan soru adım listesi ister. Adımlar
-- ekranın kenarındaki küçük listede durur; görevli adım teslim edilince işaretlenir.
---------------------------------------------------------------------------

function Guide.wanted(question)
  local l = tostring(question or ""):lower()
  if l:find("^%s*rehber") or l:find("^%s*guide") then
    return true
  end
  return nil
end

function Guide.load(steps)
  local list = {}
  for _, s in ipairs(steps) do
    if type(s) == "table" and type(s.t) == "string" and s.t ~= "" and #list < 12 then
      local hasMap = type(s.map) == "string" and s.map ~= "" and tonumber(s.x) and tonumber(s.y)
      list[#list + 1] = {
        t = s.t,
        map = hasMap and s.map or nil,
        x = hasMap and tonumber(s.x) or nil,
        y = hasMap and tonumber(s.y) or nil,
        quest = type(s.quest) == "string" and s.quest ~= "" and s.quest or nil,
      }
    end
  end
  if #list == 0 then
    return
  end
  DB.guide = { steps = list, at = time(), c = charKey() }
  DB.guideHidden = nil
  Guide.refresh()
  display("sys", L"Rehber hazır: " .. #list .. L" adım ekranın sağında. Adıma tıkla: haritada göster. Sağ tık: yapıldı / geri al.")
end

Guide.MAX_H = 300 -- px of steps before the guide scrolls

function Guide.build()
  local f = CreateFrame("Frame", "ClaudeChatGuide", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  Guide.frame = f
  f:SetSize(276, 60)
  local pos = DB.guidePos
  if pos then
    f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else
    f:SetPoint("RIGHT", UIParent, "RIGHT", -60, 80)
  end
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false)
    local point, _, relPoint, x, y = self:GetPoint(1)
    DB.guidePos = { point, relPoint, x, y }
  end)
  makeBackdrop(f, 0.75)
  f.title = f:CreateFontString(nil, "OVERLAY")
  f.title:SetFontObject(buttonFontHighlight)
  f.title:SetPoint("TOPLEFT", 12, -10)
  local close = makeButton(f, "x", 22, function()
    DB.guideHidden = true
    f:Hide()
  end)
  close:SetPoint("TOPRIGHT", -6, -6)
  local finish = makeButton(f, L"Bitir", 48, function()
    DB.guide = nil
    f:Hide()
  end)
  finish:SetPoint("RIGHT", close, "LEFT", -2, 0)
  -- Clear: drops the steps marked done (the rest keep their order).
  local clear = makeButton(f, L"Temizle", 56, Guide.clearDone)
  clear:SetPoint("RIGHT", finish, "LEFT", -2, 0)
  -- Minimize: only the title and the next step stay on screen.
  f.minButton = makeButton(f, "-", 22, function()
    DB.guideMin = not DB.guideMin or nil
    Guide.refresh()
  end)
  f.minButton:SetPoint("RIGHT", clear, "LEFT", -2, 0)
  -- Steps scroll once they are taller than Guide.MAX_H.
  f.scroll = CreateFrame("ScrollFrame", nil, f)
  f.scroll:SetPoint("TOPLEFT", 12, -34)
  f.scroll:SetSize(250, 20)
  f.content = CreateFrame("Frame", nil, f.scroll)
  f.content:SetSize(250, 20)
  f.scroll:SetScrollChild(f.content)
  Feat.scrollBar(f.scroll, 30)
  f.rows = {}
end

function Guide.clearDone()
  local g = DB.guide
  if not g then
    return
  end
  local left = {}
  for _, s in ipairs(g.steps) do
    if not s.done then
      left[#left + 1] = s
    end
  end
  if #left == #g.steps then
    display("sys", L"Rehberde yapıldı işaretli adım yok. Adıma sağ tık: yapıldı.")
    return
  end
  if #left == 0 then
    DB.guide = nil
  else
    g.steps = left
  end
  Guide.refresh()
end

function Guide.row(i)
  local f = Guide.frame
  if f.rows[i] then
    return f.rows[i]
  end
  local r = CreateFrame("Button", nil, f.content)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r.text = r:CreateFontString(nil, "OVERLAY")
  r.text:SetFontObject(chatFont)
  r.text:SetPoint("TOPLEFT", 0, 0)
  r.text:SetWidth(250)
  r.text:SetJustifyH("LEFT")
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.07)
  r:SetScript("OnClick", function(self, button)
    Guide.click(self.index, button)
  end)
  f.rows[i] = r
  return r
end

-- One step row at y; returns the y below it.
function Guide.placeRow(r, i, s, isNext, y)
  local where = s.map and string.format("  |cff6fb6ff(%s %.0f, %.0f)|r", s.map, s.x, s.y) or ""
  -- The step's quest triage tag (sonra / grup...) after the number.
  local tri = not s.done and s.quest and Feat.Triage and safe(Feat.Triage.markTitle, s.quest) or ""
  if s.done then
    r.text:SetText("|cff777777" .. i .. ". " .. s.t .. L"  (yapıldı)|r")
  elseif isNext then
    r.text:SetText("|cffffd200» " .. i .. ".|r " .. tri .. "|cffffd200" .. s.t .. "|r" .. where)
  else
    r.text:SetText(i .. ". " .. tri .. s.t .. where)
  end
  r:ClearAllPoints()
  r:SetPoint("TOPLEFT", 0, y)
  local h = math.max(14, (r.text:GetStringHeight() or 12) + 4)
  r:SetSize(250, h)
  r:Show()
  return y - h - 3
end

function Guide.refresh()
  local g = DB.guide
  if not g or DB.guideHidden or g.c ~= charKey() then
    if Guide.frame then
      Guide.frame:Hide()
    end
    return
  end
  if not Guide.frame then
    Guide.build()
  end
  local f = Guide.frame
  local done, nextIndex = 0, nil
  for i, s in ipairs(g.steps) do
    if s.done then
      done = done + 1
    elseif not nextIndex then
      nextIndex = i
    end
  end
  f.title:SetText(string.format(L"Rehber  %d / %d", done, #g.steps))
  local min = DB.guideMin and true or false
  if f.minButton then
    f.minButton:SetText(min and "+" or "-")
  end
  local y, nextTop = 0, 0
  for i, s in ipairs(g.steps) do
    local r = Guide.row(i)
    r.index = i
    if min and i ~= nextIndex then
      r:Hide()
    else
      if i == nextIndex then
        nextTop = -y
      end
      y = Guide.placeRow(r, i, s, i == nextIndex, y)
    end
  end
  for i = #g.steps + 1, #f.rows do
    f.rows[i]:Hide()
  end
  local total = -y
  local view = math.min(total, Guide.MAX_H)
  f.content:SetHeight(math.max(1, total))
  f.scroll:SetHeight(math.max(1, view))
  f.scroll:SetShown(total > 0)
  -- A new next step: scroll it into view (the player's own scrolling stays otherwise).
  if nextIndex ~= f.shownNext then
    f.shownNext = nextIndex
    f.scroll:SetVerticalScroll(math.max(0, math.min(total - view, nextTop - 20)))
  end
  if f.scroll.bar then
    f.scroll.bar.update()
  end
  f:SetHeight(total > 0 and 34 + view + 8 or 38) -- every step done and minimized: the title alone
  f:Show()
end

function Guide.click(i, button)
  local g = DB.guide
  local s = g and g.steps[i]
  if not s then
    return
  end
  if button == "RightButton" then
    s.done = not s.done
    Guide.refresh()
    return
  end
  if s.map then
    showOnMap({ map = s.map, x = s.x, y = s.y, label = s.t }, nil)
  end
  if s.quest then
    for _, q in ipairs(safe(questLog) or {}) do
      if q.title == s.quest then
        selectQuest({ id = q.id, title = q.title }, not s.map)
        break
      end
    end
  end
end

function Guide.turnedIn(questID)
  local g = DB.guide
  local title = questTitle(questID)
  if not (g and title) then
    return
  end
  local changed = false
  for _, s in ipairs(g.steps) do
    if not s.done and s.quest == title then
      s.done = true
      changed = true
    end
  end
  if changed then
    Guide.refresh()
  end
end

function Guide.command(arg)
  if arg ~= "" then
    ask(L"Rehber: " .. arg)
    return
  end
  if not DB.guide then
    display("sys", L"Henüz rehber yok. Örnek: /ai rehber 15. seviyeye kadar plan  (ya da kutuya \"Rehber: ...\" yaz)")
    frame:Show()
    return
  end
  DB.guideHidden = (Guide.frame and Guide.frame:IsShown()) or nil
  Guide.refresh()
end

---------------------------------------------------------------------------
-- Hatırlatıcılar: oyuncu isteyince Claude "@hatirlat" satırı ekler, uygulama onu
-- ayırır; addon seviye, bölge ya da süre gelince ekranda ve sohbette hatırlatır.
---------------------------------------------------------------------------

Remind.WHEN = { level = "seviye %s olunca", zone = "%s bölgesine girince", time = "%s dakika sonra", money = "paran %s olunca" }
Remind.LEDGER_DAYS = 7 -- per-day net money kept per character (small SavedVariables)

function Remind.list()
  DB.reminders = DB.reminders or {}
  return DB.reminders
end

function Remind.describe(r)
  if r.when == "money" then
    return Remind.progress(r)
  end
  return string.format(Remind.WHEN[r.when] or "%s", tostring(r.v)) .. ": " .. r.t
end

-- A money goal: "Binek: 12a 40g / 90a, %14" (the character's money now / the goal).
function Remind.progress(r)
  local goal = tonumber(r.v) or 0
  local now = (GetMoney and GetMoney()) or 0
  local pct = goal > 0 and math.floor(now / goal * 100 + 0.5) or 0
  if now < goal then
    pct = math.min(pct, 99) -- 100 only once it is reached
  else
    pct = 100
  end
  return string.format(L"%s: %s / %s, %%%d", r.t, Feat.coins(now) or "0", Feat.coins(goal) or "0", pct)
end

function Remind.add(items)
  local list = Remind.list()
  for _, r in ipairs(items) do
    if type(r) == "table" and Remind.WHEN[r.when] and type(r.t) == "string" and r.v ~= nil and #list < 30 then
      local item = { when = r.when, v = tostring(r.v), t = r.t, c = charKey(), at = time() }
      if r.when == "time" then
        item.due = time() + (tonumber(r.v) or 0) * 60
      end
      local copper = r.when == "money" and math.floor(tonumber(r.v) or 0) or nil
      if copper and copper <= 0 then
        item = nil -- a money goal needs an amount
      elseif copper then
        item.v = tostring(copper)
        -- One goal per text: asking again ("Binek 100a") replaces the old one.
        for i = #list, 1, -1 do
          if list[i].when == "money" and list[i].c == item.c and list[i].t == item.t then
            table.remove(list, i)
          end
        end
      end
      if item then
        list[#list + 1] = item
        display("sys", L"Hatırlatma kuruldu: " .. Remind.describe(item))
      end
    end
  end
  Remind.check()
end

function Remind.due(r)
  if r.c ~= charKey() then
    return false
  end
  if r.when == "level" then
    return (UnitLevel("player") or 0) >= (tonumber(r.v) or 999)
  elseif r.when == "zone" then
    local want = r.v:lower()
    local zone = ((GetRealZoneText and GetRealZoneText()) or ""):lower()
    local sub = ((GetSubZoneText and GetSubZoneText()) or ""):lower()
    return want ~= "" and (zone == want or sub == want)
  elseif r.when == "time" then
    return time() >= (r.due or 0)
  elseif r.when == "money" then
    local now = GetMoney and GetMoney()
    return type(now) == "number" and now >= (tonumber(r.v) or math.huge)
  end
  return false
end

function Remind.fire(r)
  local text = r.when == "money" and string.format(L"Para hedefi tamam (%s): %s", Feat.coins(tonumber(r.v)) or "0", r.t)
    or (L"Hatırlatma: " .. r.t)
  Tr.print("|cffffd200" .. text .. "|r")
  if UIErrorsFrame then
    pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, text, 1, 0.82, 0)
  end
  if SOUNDKIT and SOUNDKIT.RAID_WARNING then
    pcall(PlaySound, SOUNDKIT.RAID_WARNING)
  end
  display("sys", text)
end

function Remind.check()
  local list = Remind.list()
  for i = #list, 1, -1 do
    if Remind.due(list[i]) then
      Remind.fire(table.remove(list, i))
    end
  end
end

-- PLAYER_MONEY: the per-day net ledger, and money goals fire at once (not on the 20 s ticker).
function Remind.onMoney()
  local now = GetMoney and GetMoney()
  if type(now) ~= "number" then
    return
  end
  local before = Remind.lastMoney
  Remind.lastMoney = now
  if before and now ~= before then
    DB.ledger = DB.ledger or {}
    local key = charKey()
    local days = DB.ledger[key] or {}
    DB.ledger[key] = days
    local today = date("%Y-%m-%d")
    local last = days[#days]
    if last and last.d == today then
      last.n = (last.n or 0) + (now - before)
    else
      days[#days + 1] = { d = today, n = now - before }
      while #days > Remind.LEDGER_DAYS do
        table.remove(days, 1)
      end
    end
  end
  for _, r in ipairs(Remind.list()) do
    if r.when == "money" and r.c == charKey() then
      Remind.check()
      return
    end
  end
end

-- "+1a 20g" / "-35g" / "0"
function Remind.signed(n)
  n = tonumber(n) or 0
  if n == 0 then
    return "0"
  end
  return (n > 0 and "+" or "-") .. (Feat.coins(math.abs(n)) or "0")
end

-- Context line (rich context): the last days' net money and the money goals with progress.
function Remind.moneyText()
  local parts = {}
  local days = DB.ledger and DB.ledger[charKey()] or {}
  local today = date("%Y-%m-%d")
  for i = #days, 1, -1 do
    local d = days[i]
    local label = d.d == today and L"bugün" or (tostring(d.d):gsub("^%d+%-(%d+)%-(%d+)$", "%2.%1"))
    parts[#parts + 1] = label .. " " .. Remind.signed(d.n)
  end
  local goals = {}
  for _, r in ipairs(Remind.list()) do
    if r.when == "money" and r.c == charKey() then
      goals[#goals + 1] = Remind.progress(r)
    end
  end
  if #parts == 0 and #goals == 0 then
    return nil
  end
  local out = {}
  if #parts > 0 then
    out[#out + 1] = L"Para defteri (günlük net kazanç, en yenisi başta): " .. table.concat(parts, ", ")
  end
  if #goals > 0 then
    out[#out + 1] = L"Para hedefi: " .. table.concat(goals, "; ")
  end
  return table.concat(out, ". ")
end

function Remind.start()
  Remind.lastMoney = GetMoney and GetMoney() or nil
  local f = CreateFrame("Frame")
  pcall(f.RegisterEvent, f, "PLAYER_MONEY")
  f:SetScript("OnEvent", function()
    safe(Remind.onMoney)
  end)
  C_Timer.After(5, function()
    safe(Remind.check)
  end)
  C_Timer.NewTicker(20, function()
    safe(Remind.check)
  end)
end

function Remind.command(arg)
  local list = Remind.list()
  if arg == "sil" or arg == "delete" or arg == "clear" then
    for i = #list, 1, -1 do
      if list[i].c == charKey() then
        table.remove(list, i)
      end
    end
    print(TITLE .. L": hatırlatmalar silindi.")
    return
  end
  local n = 0
  for _, r in ipairs(list) do
    if r.c == charKey() then
      n = n + 1
      print(TITLE .. L" hatırlatma " .. n .. ": " .. Remind.describe(r))
    end
  end
  if n == 0 then
    print(TITLE .. L": hatırlatma yok. Sohbete \"20 olunca bana mount almayı hatırlat\" ya da \"90 altınım olunca binek almayı hatırlat\" gibi yazabilirsin.")
  else
    print(L"Hepsini silmek için: /ai hatirlat sil")
  end
end

---------------------------------------------------------------------------
-- Ölüm analizi: oyuncuya gelen son hasarlar (dövüş kaydı addon'lara açıksa) ve
-- ölüm anındaki durum. "Neden öldüm?" sorusuna (ölüm önerisi dahil) eklenir.
---------------------------------------------------------------------------

Death.hits = {}
Death.WINDOW = 12 -- saniye

local function secret(...)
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

function Death.onCombatLog()
  local _, sub, _, _, srcName, _, _, destGUID = CombatLogGetCurrentEventInfo()
  if secret(sub, destGUID) or destGUID ~= Death.guid then
    return
  end
  local spell, amount, overkill
  if sub == "SWING_DAMAGE" then
    amount, overkill = select(12, CombatLogGetCurrentEventInfo())
    spell = L"Vuruş"
  elseif sub == "SPELL_DAMAGE" or sub == "SPELL_PERIODIC_DAMAGE" or sub == "RANGE_DAMAGE" then
    local _, name, _, a, o = select(12, CombatLogGetCurrentEventInfo())
    spell, amount, overkill = name, a, o
  elseif sub == "ENVIRONMENTAL_DAMAGE" then
    local env, a = select(12, CombatLogGetCurrentEventInfo())
    spell, amount = tostring(env) .. L" (çevre)", a
  else
    return
  end
  if secret(srcName, spell, amount, overkill) then
    return
  end
  local hits = Death.hits
  hits[#hits + 1] = { at = GetTime(), src = srcName or "?", spell = spell or "?", amount = tonumber(amount) or 0, over = tonumber(overkill) or 0 }
  if #hits > 40 then
    table.remove(hits, 1)
  end
end

function Death.start()
  Death.guid = UnitGUID and UnitGUID("player")
  if not CombatLogGetCurrentEventInfo or secret(Death.guid) then
    return
  end
  local f = CreateFrame("Frame")
  if pcall(f.RegisterEvent, f, "COMBAT_LOG_EVENT_UNFILTERED") then
    f:SetScript("OnEvent", function()
      Death.events = (Death.events or 0) + 1 -- /ai test: dövüş kaydı gerçekten geliyor mu
      pcall(Death.onCombatLog)
    end)
    Death.logging = true
  end
end

local function number(fn, unit)
  local ok, v = pcall(fn, unit)
  if ok and type(v) == "number" and not secret(v) then
    return v
  end
end

function Death.snapshot()
  local now = GetTime()
  local lines, total, last = {}, 0, nil
  for _, h in ipairs(Death.hits) do
    if now - h.at <= Death.WINDOW then
      lines[#lines + 1] = string.format(L"-%.1f sn: %s, %s, %d hasar%s", now - h.at, h.src, h.spell, h.amount, h.over > 0 and string.format(L" (fazlası %d)", h.over) or "")
      total = total + h.amount
      last = h
    end
  end
  wipe(Death.hits)
  local parts = {}
  if last then
    parts[#parts + 1] = string.format(L"Son %d saniyede aldığı hasar (toplam %d):\n%s", Death.WINDOW, total, table.concat(lines, "\n"))
    parts[#parts + 1] = L"Son darbe: " .. last.spell .. " (" .. last.src .. ")"
  elseif Death.logging then
    parts[#parts + 1] = L"Dövüş kaydında son saniyelerde oyuncuya hasar yok (düşme ya da kaydedilmeyen hasar olabilir)."
  else
    parts[#parts + 1] = L"Bu oyun sürümünde dövüş kaydı addon'lara kapalı: hasar ayrıntısı yok."
  end
  local maxHp = number(UnitHealthMax, "player")
  if maxHp then
    parts[#parts + 1] = L"Oyuncunun en yüksek canı: " .. maxHp
  end
  if UnitExists("target") then
    local name = plain(UnitName("target")) or "?"
    local level = number(UnitLevel, "target")
    local kind = UnitClassification and UnitClassification("target")
    local hp, hpMax = number(UnitHealth, "target"), number(UnitHealthMax, "target")
    parts[#parts + 1] = string.format(
      L"Ölürken hedefi: %s, seviye %s%s%s",
      name,
      level and level > 0 and tostring(level) or "??",
      (kind and kind ~= "normal" and not secret(kind)) and (", " .. kind) or "",
      (hp and hpMax and hpMax > 0) and string.format(L", canı %%%d", math.floor(hp / hpMax * 100 + 0.5)) or ""
    )
  end
  if IsInGroup and IsInGroup() then
    parts[#parts + 1] = string.format(L"Grupta (%s kişi).", tostring(GetNumGroupMembers and GetNumGroupMembers() or "?"))
  else
    parts[#parts + 1] = L"Yalnız."
  end
  Death.last = { at = time(), text = table.concat(parts, "\n") }
end

-- Son 10 dakikadaki ölümün kaydı; soru ölümle ilgiliyse (ya da ölüm önerisinden
-- geliyorsa) bir kez verilir.
function Death.use(question)
  local d = Death.last
  local armed = Death.armed
  Death.armed = nil
  if not d or time() - d.at > 600 then
    return nil
  end
  local q = tostring(question or "")
  if armed or q:find("öldüm") or q:find("Öldüm") or q:find("ölüm") or q:lower():find("died") or q:lower():find("death") then
    Death.last = nil
    return d.text
  end
end

---------------------------------------------------------------------------
-- Vazgeç: açık sohbette bekleyen soruyu iptal eder. Uygulama Claude'u durdurur
-- ve zili yine çalar (sıradaki cevaplar kaymasın); gelen cevap gösterilmez.
-- Bilgisayarda aç: hafızası açık sohbetin Claude oturumunun bir kopyası
-- bilgisayarda Claude Code'da açılır (oyundaki sohbet ayrı sürer).
---------------------------------------------------------------------------

function Side.current()
  local session = currentSession()
  local bestId, best
  for id, p in pairs(DB.pending) do
    if session and p.session == session.id and not p.late and not p.canceled and not p.kind then
      if not best or (p.at or 0) > (best.at or 0) then
        bestId, best = id, p
      end
    end
  end
  return bestId, best
end

function Side.cancel()
  local id, p = Side.current()
  if not id then
    display("sys", L"Bu sohbette bekleyen soru yok.")
    return
  end
  if state == "copy" and copyId == id then
    cancelCopy() -- henüz uygulamaya gitmedi
    return
  end
  p.canceled = true
  K:SendCommand("iptal", id)
  record(currentSession(), "sys", L"Soru iptal edildi.")
  if state == "waiting" and not Side.current() then
    state = "idle"
  end
  readyStatus()
  refreshList()
end

function Side.openOnPC()
  local session = currentSession()
  if not session.mem then
    display("sys", L"Bu sohbetin hafızası kapalı: bilgisayarda açılacak bir Claude oturumu yok.")
    return
  end
  K:SendCommand("ac", session.cid)
  display("sys", L"Bu sohbetin bir kopyası bilgisayarda Claude Code'da açılıyor (oyundaki sohbet ayrı devam eder).")
end

---------------------------------------------------------------------------
-- 0.6: sınama (/ai test), kaldığın yer, makro, banka ve karakter kaydı,
-- zindan kartı, pencere kapalıyken bildirim, cevabı kopyala, takipteki görev.
-- (Banka ve karakter dökümü oyun bağlamı bloğunda: Feat.bankText, Feat.altsText.)
---------------------------------------------------------------------------

do

-- Küçük, sürüklenebilir pencere; yeri DB[posKey]'de kalır, Esc kapatır.
function Feat.panel(name, w, h, posKey, point)
  local f = CreateFrame("Frame", name, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(w, h)
  local pos = DB[posKey]
  if pos then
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
  makeBackdrop(f, 0.88)
  f.title = f:CreateFontString(nil, "OVERLAY")
  f.title:SetFontObject(buttonFontHighlight)
  f.title:SetPoint("TOPLEFT", 12, -11)
  f.title:SetJustifyH("LEFT")
  f.title:SetWordWrap(false)
  f.close = makeButton(f, "x", 22, function()
    f:Hide()
  end)
  f.close:SetPoint("TOPRIGHT", -6, -6)
  tinsert(UISpecialFrames, name)
  return f
end

-- A thin scroll bar right of `anchor`: track, draggable thumb, mouse wheel. read() returns
-- value, max, share (0 = top; share = visible part, sizes the thumb); write(value) scrolls;
-- onWheel(delta) handles the mouse wheel over the bar. Hidden while everything fits;
-- bar.update() resyncs it.
function Feat.makeBar(anchor, read, write, onWheel)
  local bar = CreateFrame("Slider", nil, anchor:GetParent())
  bar:SetOrientation("VERTICAL")
  bar:SetWidth(6)
  bar:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 2, 0)
  bar:SetPoint("BOTTOMLEFT", anchor, "BOTTOMRIGHT", 2, 0)
  bar:SetFrameLevel((anchor:GetFrameLevel() or 1) + 3)
  local track = bar:CreateTexture(nil, "BACKGROUND")
  track:SetAllPoints()
  track:SetColorTexture(1, 1, 1, 0.07)
  bar:SetThumbTexture(WHITE)
  local thumb = bar.GetThumbTexture and bar:GetThumbTexture()
  if thumb then
    thumb:SetVertexColor(0.85, 0.47, 0.34, 0.8)
    thumb:SetWidth(6)
  end
  local syncing
  function bar.update()
    local value, max, share = read()
    max = max or 0
    bar.max = max
    if max <= 0.5 then
      bar:SetAlpha(0)
      bar:EnableMouse(false)
      return
    end
    bar:SetAlpha(1)
    bar:EnableMouse(true)
    syncing = true
    bar:SetMinMaxValues(0, max)
    bar:SetValue(math.max(0, math.min(max, value or 0)))
    syncing = nil
    if thumb then
      thumb:SetHeight(math.max(16, (bar:GetHeight() or 0) * math.min(1, share or 0.5)))
    end
  end
  bar:SetScript("OnValueChanged", function(_, value)
    if not syncing then
      write(value)
    end
  end)
  bar:SetScript("OnSizeChanged", bar.update)
  bar:SetScript("OnShow", bar.update)
  bar:EnableMouseWheel(true)
  bar:SetScript("OnMouseWheel", function(_, delta)
    onWheel(delta)
  end)
  bar:SetAlpha(0)
  bar:EnableMouse(false)
  return bar
end

-- Scroll bar and mouse wheel (step pixels a notch) for a template-less ScrollFrame.
function Feat.scrollBar(scroll, step)
  local function wheel(delta)
    local range = scroll:GetVerticalScrollRange() or 0
    scroll:SetVerticalScroll(math.max(0, math.min(range, (scroll:GetVerticalScroll() or 0) - delta * step)))
  end
  local bar = Feat.makeBar(scroll, function()
    local range = scroll:GetVerticalScrollRange() or 0
    local cur = scroll:GetVerticalScroll() or 0
    local view = scroll:GetHeight() or 0
    return cur, range, view > 0 and view / (view + range) or 0.5
  end, function(value)
    scroll:SetVerticalScroll(value)
  end, wheel)
  scroll:HookScript("OnScrollRangeChanged", bar.update)
  scroll:HookScript("OnVerticalScroll", bar.update)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, delta)
    wheel(delta)
  end)
  scroll.bar = bar
  return bar
end

-- Sınama ----------------------------------------------------------------

local function addonPresent(name)
  local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
  if not info then
    return nil
  end
  local ok, n, _, _, _, reason = pcall(info, name)
  return ok and n ~= nil and reason ~= "MISSING"
end

-- Oyunda çalışıp çalışmadığı ancak burada görülebilen şeyleri dener; sonucu
-- pencereye yazar ve uygulamaya gönderir (%APPDATA%\ClaudeChat\game-test.txt).
function Feat.selfTest()
  frame:Show()
  showChat()
  local list = {}
  local function add(ok, name, detail)
    list[#list + 1] = { ok = ok, name = name, detail = tostring(detail or "") }
  end
  local build, _, _, iface = GetBuildInfo()
  add("info", L"Sürüm", string.format(L"addon %s, oyun %s (arayüz %s), dil %s", VERSION, tostring(build), tostring(iface),
    tostring(GetLocale and GetLocale())))
  local voice = K:FindVoice() ~= nil
  add(voice and not K.voiceBroken, L"Görünmez ses", not voice and L"kurulu değil: uygulamada \"Görünmez gönderim\"i kur (yedek: Ctrl+C)"
    or K.voiceBroken and L"kurulu ama bu oturumda gönderemedi (/reload sıfırlar)" or L"kurulu")
  add(K.soundOK and true or false, L"Oyun sesi (zil)", K.soundOK and L"açık" or L"kapalı: cevaplar zilsiz, geç gelir")
  local appState = K:AppState()
  -- "unknown": both heartbeat files keep playing. WoW Forever keeps a sound file it has played
  -- in memory, so the app emptying it is not seen (checked in game 2026-12-01); answers still come.
  add(appState == "ready" or (appState == "unknown" and "info"), L"Uygulama", appState == "unknown"
    and L"durum okunamıyor (oyun ses dosyalarını bellekte tutuyor); cevaplar yine gelir" or appState)
  local slots = addonPresent("ClaudeChat_S01")
  local all = addonPresent(string.format("ClaudeChat_S%02d", K.SLOTS))
  add(slots and all and true or false, L"Posta kutuları", string.format(L"%s, bu oturumda kullanılan %d/%d",
    not slots and L"yok: uygulamada Addon'u kur, oyunu yeniden başlat"
      or not all and L"eksik (eski kurulum): uygulamada Addon'u kur ya da oyunu tamamen kapatıp aç" or L"kurulu",
    K.usedSlots or 0, K.SLOTS))
  local ctx = safe(buildContext, "")
  add(ctx ~= nil and #ctx > 0, L"Oyun bağlamı", ctx and (#ctx .. L" karakter") or L"okunamadı")
  local quests = safe(questLog)
  add(quests ~= nil, L"Görev defteri", quests and (#quests .. L" görev") or L"okunamadı")
  local _, kinds = safe(Feat.containers, Feat.bagIDs(), true)
  add(kinds ~= nil, L"Çanta", kinds and (kinds .. L" çeşit eşya") or L"okunamadı")
  local _, spells = safe(Feat.spellbook)
  add((spells or 0) > 0, L"Yetenek kitabı", spells and (spells .. L" büyü") or L"okunamadı")
  local pet = safe(Feat.petText)
  add("info", L"Pet durumu", pet and (pet:find(L"yediği: ", 1, true) and L"okundu (yemek türleriyle)" or L"okundu")
    or L"pet yok ya da okunamadı")
  -- Bağlama giden satırın kendisiyle sayılır (gömlek gibi listede olmayan yuvalar sayılmaz);
  -- GEAR_MAX'e sığmayan eşya "statı yazılan"dan düşer.
  local withStats, worn = 0, 0
  if Feat.gearTest then
    local w, c = safe(Feat.gearTest)
    withStats, worn = tonumber(w) or 0, tonumber(c) or 0
  end
  local charStats = Feat.charStats and safe(Feat.charStats)
  add(worn == 0 and "info" or (withStats > 0 and charStats ~= nil), L"Eşya statları", string.format(
    L"giyili eşya: %d, statıyla giden: %d; karakter değerleri %s", worn, withStats, charStats and L"okundu" or L"okunamadı"))
  if Feat.Watch then
    safe(Feat.Watch.report, add) -- sessiz bekçiler: kural başına bir satır
  end
  if Feat.Trainer then
    safe(Feat.Trainer.report, add) -- eğitmen danışmanı
  end
  if Feat.Travel then
    safe(Feat.Travel.report, add) -- ulaşım: ocak, uçuş noktaları
  end
  if Feat.Triage then
    safe(Feat.Triage.report, add) -- quest tags (group, elite, color) and triage tags
  end
  local own, shared = Feat.bankIDs()
  local inv = (DB.inv or {})[charKey()]
  add("info", L"Banka", string.format(L"%d kap%s; %s", #own, #shared > 0 and (L", hesap bankası " .. #shared .. L" sekme") or "",
    Feat.bankOpen and L"şu an açık" or (inv and inv.bankAt) and (L"son görülme " .. date("%d.%m %H:%M", inv.bankAt))
    or L"henüz görülmedi (bankayı bir kez aç)"))
  local chars = 0
  for _ in pairs(DB.inv or {}) do
    chars = chars + 1
  end
  add("info", L"Kayıtlı karakter", chars)
  add(type(Screenshot) == "function", L"Ekran görüntüsü", type(Screenshot) == "function" and L"var (\"Ekran ekle\" ile dene)" or L"yok")
  add(C_Map and C_Map.SetUserWaypoint and true or false, L"Harita işareti", C_Map and C_Map.SetUserWaypoint and L"var" or L"yok")
  add(type(CreateMacro) == "function", L"Makro oluşturma", type(CreateMacro) == "function" and L"var" or L"yok")
  local canPlace = type(PlaceAction) == "function" and type(GetActionInfo) == "function"
  local barSlot = safe(Feat.barSlot, 1)
  add(canPlace, L"Eylem çubuğuna dizme", canPlace and (L"var (1. tuşun yuvası " .. tostring(barSlot) .. ")") or L"yok")
  local filter = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
  add(filter and Tr.installed and true or false, L"Sohbet filtresi ([Çevir])", filter and L"var" or L"yok")
  if not Death.logging then
    add(false, L"Dövüş kaydı", L"addon'lara kapalı: ölüm analizinde hasar ayrıntısı olmaz")
  elseif (Death.events or 0) == 0 then
    add("info", L"Dövüş kaydı", L"açık, bu oturumda henüz olay yok (bir dövüşten sonra yeniden dene)")
  else
    add(true, L"Dövüş kaydı", L"açık, bu oturumda " .. Death.events .. L" olay")
  end
  add("info", L"Rehber / hatırlatma", string.format(L"rehber %s, %d hatırlatma", DB.guide and (#DB.guide.steps .. L" adım") or L"yok",
    #(safe(Remind.list) or {})))
  local blocked = DB.blocked and DB.blocked[#DB.blocked]
  add(blocked and "info" or true, L"Engellenen eylem", blocked
    and string.format("%s, %s() · %s", blocked.addon, blocked.fn, date("%d.%m %H:%M", blocked.at)) or L"yok")

  -- Sonuç sohbeti doldurmasın: kendi penceresinde (yardım penceresi), sohbete tek özet satırı.
  local report, lines, counts = {}, {}, { ok = 0, info = 0, bad = 0 }
  for _, l in ipairs(list) do
    local tag = l.ok == true and L"|cff59e659tamam|r" or l.ok == "info" and L"|cffbbbbbbbilgi|r" or L"|cffff6666sorun|r"
    local key = l.ok == true and "ok" or l.ok == "info" and "info" or "bad"
    counts[key] = counts[key] + 1
    lines[#lines + 1] = tag .. "  " .. l.name .. ": " .. l.detail
    report[#report + 1] = (l.ok == true and L"[tamam] " or l.ok == "info" and L"[bilgi] " or L"[sorun] ") .. l.name .. ": " .. l.detail
  end
  local shown = Feat.showReport and safe(Feat.showReport, TITLE .. L" sınaması", table.concat(lines, "\n"))
  if shown then
    display("sys", string.format(L"%s sınaması ayrı pencerede: %d tamam, %d sorun, %d bilgi.", TITLE, counts.ok, counts.bad, counts.info))
  else
    display("sys", TITLE .. L" sınaması:")
    for _, line in ipairs(lines) do
      display("sys", "  " .. line)
    end
  end
  display("sys", L"Bağlantıları da dene: aşağıdakine ve oyunun sohbet penceresindekine tıkla.")
  messages:AddMessage("    " .. actionLink("test", 0, 1, L"Sınama: bu bağlantıya tıkla"))
  Tr.print(L"sınama: " .. Tr.link("tt", 1, L"bu bağlantıya tıkla") .. L" (sohbet penceresi bağlantıları)")
  if K:SendCommand("rapor", table.concat(report, "\n")) then
    display("sys", L"Sonuç uygulamaya da gitti (uygulamanın günlüğünde; dosya: %APPDATA%\\ClaudeChat\\game-test.txt).")
  else
    display("sys", L"Sonuç uygulamaya gidemedi (görünmez ses kurulu değil); yukarıdaki satırlar yeterli.")
  end
end

-- Engellenen eylem: oyun "Interface action failed because of an AddOn" satırını oturumda
-- yalnız bir kez ve addon adı olmadan yazar. ADDON_ACTION_BLOCKED (dövüşte korumalı bir
-- çerçeveye dokunuldu) ve ADDON_ACTION_FORBIDDEN (yalnız Blizzard arayüzüne açık bir
-- işlev çağrıldı) olaylarında oyunun suçladığı addon ve işlev DB.blocked'a yazılır (son
-- 10); sohbete her addon ve işlev için bir satır düşer, /ai test sonuncuyu gösterir.
function Feat.onBlocked(event, addon, fn)
  addon, fn = tostring(addon or "?"), tostring(fn or "?")
  local combat = InCombatLockdown() and true or nil
  DB.blocked = DB.blocked or {}
  table.insert(DB.blocked, { at = time(), addon = addon, fn = fn, combat = combat,
    forbidden = event == "ADDON_ACTION_FORBIDDEN" or nil })
  while #DB.blocked > 10 do
    table.remove(DB.blocked, 1)
  end
  Feat.blockedSeen = Feat.blockedSeen or {}
  local key = addon .. "|" .. fn
  if Feat.blockedSeen[key] then
    return
  end
  Feat.blockedSeen[key] = true
  display("sys", string.format(L"Oyun bir eylemi engelledi (\"Interface action failed\"): sorumlu addon %s, işlev %s()%s.",
    addon == ADDON_NAME and TITLE or addon, fn, combat and L", dövüşte" or ""))
end

function Feat.watchBlocked()
  local f = CreateFrame("Frame")
  f:RegisterEvent("ADDON_ACTION_BLOCKED")
  f:RegisterEvent("ADDON_ACTION_FORBIDDEN")
  f:SetScript("OnEvent", function(_, event, addon, fn)
    safe(Feat.onBlocked, event, addon, fn)
  end)
end

function Feat.linkClicked(where)
  local text = where == "pencere" and L"Claude penceresindeki bağlantılar çalışıyor."
    or L"Oyunun sohbet penceresindeki bağlantılar ([Çevir], [Sohbete yaz]) çalışıyor."
  if where == "pencere" then
    display("sys", L"  |cff59e659tamam|r  " .. text)
  else
    Tr.print(text)
  end
  K:SendCommand("rapor", L"[tamam] " .. text)
end

-- Mesaj alanının kaydırması --------------------------------------------------
-- Oyunun ScrollingMessageFrame'i toplu eklemeden, boyutu değiştikten (öneri şeridi,
-- pencereyi büyütme) ya da gizliyken eklenen satırlardan sonra yanlış yerde, boş
-- görünebiliyor; kaydırınca düzeliyordu. En alttaysak bir kare sonra yeniden en alta
-- ineriz. Yukarı kaydırılmışsa yer değişmez, "En alta in" / "Yeni mesaj" düğmesi çıkar.

function Feat.atBottom()
  if not messages then
    return true
  end
  if messages.AtBottom then
    return messages:AtBottom() and true or false
  end
  return ((messages.GetScrollOffset and messages:GetScrollOffset()) or 0) == 0
end

function Feat.updateDown()
  if Feat.msgBar then
    Feat.msgBar.update()
  end
  local b = Feat.downButton
  if not b then
    return
  end
  if Feat.atBottom() then
    Feat.unseen = nil
    b:Hide()
  else
    b:SetText(Feat.unseen and L"Yeni mesaj" or L"En alta in")
    b:Show()
  end
end

function Feat.stick()
  if not messages then
    return
  end
  messages:ScrollToBottom()
  Feat.unseen = nil
  Feat.updateDown()
  if Feat.stickQueued then
    return
  end
  Feat.stickQueued = true
  C_Timer.After(0, function()
    Feat.stickQueued = nil
    messages:ScrollToBottom()
    Feat.updateDown()
  end)
end

-- Scroll bar for the messages (offset 0 = the newest line at the bottom).
function Feat.messageBar()
  if not (messages.GetMaxScrollRange and messages.GetScrollOffset and messages.SetScrollOffset) then
    return
  end
  Feat.msgBar = Feat.makeBar(messages, function()
    local max = messages:GetMaxScrollRange() or 0
    local lines = math.max(1, (messages:GetHeight() or 0) / 15)
    return max - (messages:GetScrollOffset() or 0), max, lines / (lines + max)
  end, function(value)
    local max = messages:GetMaxScrollRange() or 0
    messages:SetScrollOffset(math.max(0, math.floor(max - value + 0.5)))
    Feat.updateDown()
  end, function(delta)
    local wheel = messages:GetScript("OnMouseWheel")
    if wheel then
      wheel(messages, delta)
    end
  end)
end

-- Satır ekledikten sonra; bottom: eklemeden önce en altta mıydık.
function Feat.follow(bottom)
  if bottom then
    Feat.stick()
  else
    Feat.unseen = true
    Feat.updateDown()
  end
end

-- Posta kutuları azalınca / bitince: pencerede ve oyunun sohbet penceresinde bir kez
-- "Yeniden yükle" bağlantısı. Bekleyen sorular kayıtta kalır, cevaplar yüklemeden sonra gelir.
function Feat.reloadOffer(text, low)
  local key = low and "low" or "out"
  Feat.reloadShown = Feat.reloadShown or {}
  if Feat.reloadShown[key] then
    return
  end
  Feat.reloadShown[key] = true
  display("sys", text .. "  " .. actionLink("reload", 0, 0, L"Yeniden yükle"))
  Tr.print(text .. "  " .. Tr.link("rl", 0, L"Yeniden yükle"))
end

function Feat.reload()
  local reload = (C_UI and C_UI.Reload) or ReloadUI
  if reload then
    reload()
  else
    print(TITLE .. L": sohbete /reload yaz.")
  end
end

-- Kaldığın yer ---------------------------------------------------------------

-- 15 dakikadan uzun aradan sonra oyuna girince: son olaylar ve rehberin sıradaki
-- adımıyla "kaldığın yer" önerisi. /reload'da çıkmaz (çıkış anı kaydedilir).
function Feat.recap()
  local key = charKey()
  local last = DB.seen and DB.seen[key]
  if not last or time() - last < 15 * 60 then
    return
  end
  local entries, journalList = {}, DB.journal or {}
  for i = #journalList, 1, -1 do
    local j = journalList[i]
    if j.c == key then
      table.insert(entries, 1, date("%d.%m %H:%M", j.t) .. " " .. j.e)
      if #entries >= 10 then
        break
      end
    end
  end
  local nextStep
  if DB.guide and DB.guide.c == key then
    for _, s in ipairs(DB.guide.steps) do
      if not s.done then
        nextStep = s.t
        break
      end
    end
  end
  if #entries == 0 and not nextStep then
    return
  end
  local lastText = #entries > 0 and entries[#entries]:gsub("^%S+ %S+ ", "") or nextStep
  local extra = L"ÖNCEKİ OTURUMDAN SON OLAYLAR (eskiden yeniye): " .. (#entries > 0 and table.concat(entries, "; ") or L"hiç yok")
    .. (nextStep and (L"\nRehberde sıradaki adım: " .. nextStep) or "")
  offer("recap", L"Kaldığın yer: " .. utf8sub(lastText, 44) .. L". Özet ister misin?",
    L"Oyuna yeniden girdim. Kaldığım yeri kısaca özetle: en son ne yapıyordum, yarım kalan işlerim ve şimdi sıradaki adımım ne?", extra)
end

-- Makro ----------------------------------------------------------------------

-- quiet: eylem çubuğu dizilirken; makro imlece verilmez, numarası döner.
function Feat.makeMacro(m, quiet)
  if InCombatLockdown() then
    display("sys", L"Dövüşteyken makro oluşturulamaz: dövüş bitince bağlantıya yeniden tıkla.")
    return
  end
  if type(CreateMacro) ~= "function" then
    display("sys", L"Bu oyun sürümünde addon'lar makro oluşturamıyor: satırları /macro penceresine elle yaz.")
    return
  end
  local body = strtrim((tostring(m.body or ""):gsub("\r", "")))
  if #body > 255 then
    display("sys", L"Makro 255 karakterden uzun (" .. #body .. L"): oyun kabul etmez. Claude'dan kısaltmasını iste.")
    return
  end
  local name = utf8sub(strtrim(tostring(m.name or "Claude")), 16)
  local icon = "INV_MISC_QUESTIONMARK"
  local index = GetMacroIndexByName and GetMacroIndexByName(name) or 0
  local ok, result, done
  if index and index > 0 then
    ok, result = pcall(EditMacro, index, name, icon, body)
    if ok then
      result = index
    end
    done = L"güncellendi"
  else
    local global, perChar = GetNumMacros()
    local perCharacter = (perChar or 0) < (MAX_CHARACTER_MACROS or 18)
    if not perCharacter and (global or 0) >= (MAX_ACCOUNT_MACROS or 120) then
      display("sys", L"Makro yeri dolu: /macro ile birini sil, sonra bağlantıya yeniden tıkla.")
      return
    end
    ok, result = pcall(CreateMacro, name, icon, body, perCharacter)
    done = perCharacter and L"oluşturuldu (bu karaktere özel)" or L"oluşturuldu (bütün karakterler)"
  end
  if not ok then
    display("sys", L"Makro oluşturulamadı: " .. tostring(result))
    return
  end
  if quiet then
    display("sys", "\"" .. name .. L"\" makrosu " .. done .. ".")
    return type(result) == "number" and result or nil
  end
  if type(result) == "number" and result > 0 and PickupMacro and not GetCursorInfo() then
    pcall(PickupMacro, result)
    display("sys", "\"" .. name .. L"\" makrosu " .. done .. L" ve imlecinde: eylem çubuğunda bir yuvaya bırak. (/macro penceresinde de var.)")
  else
    display("sys", "\"" .. name .. L"\" makrosu " .. done .. L": /macro penceresinden eylem çubuğuna sürükle.")
  end
end

-- Eylem çubuğu --------------------------------------------------------------
-- Cevaptaki "@cubuk 1 Charge" satırları: ana çubuktaki 1-12. tuşlara büyü, makro ya da
-- eşya koyar. Yalnız dövüş dışında. Önceki düzen karakter başına yedeklenir
-- (DB.barUndo), "Geri al" onu geri koyar.

-- Ana çubuğun i. tuşunun eylem yuvası: o an görünen sayfa ve duruş/biçim çubuğu dahil
-- (Savaşçı duruşu, Druid biçimi, Rogue gizliliği ayrı yuvalar kullanır).
function Feat.barSlot(i)
  local button = _G["ActionButton" .. i]
  local slot = button and tonumber(rawget(button, "action"))
  if not slot and button and button.CalculateAction then
    slot = tonumber(safe(button.CalculateAction, button))
  end
  if slot and slot > 0 then
    return slot
  end
  local page = (GetActionBarPage and safe(GetActionBarPage)) or 1
  local bonus = (GetBonusBarOffset and safe(GetBonusBarOffset)) or 0
  if page == 1 and bonus > 0 then
    return ((NUM_ACTIONBAR_PAGES or 6) + bonus - 1) * 12 + i
  end
  return (page - 1) * 12 + i
end

local function cursorType()
  return GetCursorInfo and (GetCursorInfo())
end

local function pickSpell(id)
  if C_Spell and C_Spell.PickupSpell then
    pcall(C_Spell.PickupSpell, id)
  elseif PickupSpell then
    pcall(PickupSpell, id)
  end
  return cursorType() ~= nil
end

local function knownSpell(id)
  if IsPlayerSpell and safe(IsPlayerSpell, id) then
    return true
  end
  if IsSpellKnownOrOverridesKnown and safe(IsSpellKnownOrOverridesKnown, id) then
    return true
  end
  if IsSpellKnown then
    return safe(IsSpellKnown, id) and true or false
  end
  return not IsPlayerSpell -- bilme denetimi yoksa adla bulunan büyüye güvenilir
end

-- Yetenek kitabında adla arar (büyük/küçük harf ve "(Rank 3)" yok sayılır); öğrenilmemiş,
-- pasif ve açılır menü (flyout) girdileri atlanır. Dönüş: büyü kimliği, kitaptaki adı.
local function spellbookFind(want)
  local foundId, foundName
  if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
    local bank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
    local spellType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
    for t = 1, C_SpellBook.GetNumSpellBookSkillLines() or 0 do
      local line = C_SpellBook.GetSpellBookSkillLineInfo(t)
      local first = line and line.itemIndexOffset or 0
      for i = first + 1, first + (line and line.numSpellBookItems or 0) do
        local info = C_SpellBook.GetSpellBookItemInfo(i, bank)
        if info and info.name and info.name:lower() == want and info.spellID and not info.isPassive
          and (not spellType or info.itemType == spellType) then
          return info.spellID, info.name
        end
      end
    end
  elseif GetNumSpellTabs and GetSpellTabInfo then
    local nameOf = GetSpellBookItemName or GetSpellName
    for t = 1, GetNumSpellTabs() or 0 do
      local _, _, offset, count = GetSpellTabInfo(t)
      for i = (offset or 0) + 1, (offset or 0) + (count or 0) do
        local name = nameOf and nameOf(i, "spell")
        if name and name:lower() == want then
          local kind, id
          if GetSpellBookItemInfo then
            kind, id = GetSpellBookItemInfo(i, "spell")
          end
          if id and kind ~= "FUTURESPELL" and kind ~= "FLYOUT" then
            foundId, foundName = id, name -- rütbeler sırayla: en sonuncusu en yükseği
          end
        end
      end
    end
  end
  return foundId, foundName
end

-- Ad -> imlece alınmış eylem. Sıra: bilinen büyü, makro (bu cevaptaki makro henüz
-- oluşturulmadıysa oluşturulur), çantadaki eşya. Dönüş: neyin konduğu ya da nil, neden.
function Feat.barPick(name, entry)
  local bare = strtrim((tostring(name):gsub("%s*%b()%s*$", "")))
  local want = bare:lower()
  ClearCursor()
  local id
  if C_Spell and C_Spell.GetSpellInfo then
    local info = safe(C_Spell.GetSpellInfo, bare)
    id = info and info.spellID
  elseif GetSpellInfo then
    local ok, _, _, _, _, _, _, sid = pcall(GetSpellInfo, bare)
    id = ok and sid or nil
  end
  if not (id and knownSpell(id)) then
    id = safe(spellbookFind, want)
  end
  if id and pickSpell(id) then
    return L"büyü"
  end
  local index = GetMacroIndexByName and safe(GetMacroIndexByName, bare) or 0
  if (not index or index == 0) and entry then
    for _, m in ipairs(entry.m or {}) do
      if tostring(m.name):lower() == want then
        index = Feat.makeMacro(m, true)
      end
    end
  end
  if index and index > 0 and PickupMacro then
    pcall(PickupMacro, index)
    if cursorType() then
      return L"makro"
    end
  end
  local count = (C_Item and C_Item.GetItemCount and safe(C_Item.GetItemCount, bare)) or (GetItemCount and safe(GetItemCount, bare)) or 0
  if count > 0 then
    pcall((C_Item and C_Item.PickupItem) or PickupItem, bare)
    if cursorType() then
      return L"eşya"
    end
  end
  ClearCursor()
  return nil, id and L"imlece alınamadı" or L"yetenek kitabında, makrolarda ve çantada yok"
end

-- Yuvanın şimdiki hâli: geri almak için. Makro adıyla saklanır (yeni makro eklenince
-- makroların sırası, dolayısıyla numarası değişebilir).
local function saveSlot(slot)
  local kind, id = GetActionInfo(slot)
  local saved = { slot = slot, kind = kind, id = id }
  if kind == "macro" and GetMacroInfo then
    saved.name = safe(GetMacroInfo, id)
  end
  return saved
end

function Feat.placeBar(entry)
  local bar = entry and entry.b
  if not bar or #bar == 0 then
    return
  end
  if InCombatLockdown() then
    display("sys", L"Dövüşteyken eylem çubuğu değiştirilemez: dövüş bitince bağlantıya yeniden tıkla.")
    return
  end
  if not (PlaceAction and GetActionInfo and PickupAction and ClearCursor) then
    display("sys", L"Bu oyun sürümünde addon'lar eylem çubuğuna yetenek koyamıyor: yetenek kitabından elle sürükle.")
    return
  end
  local backup, placed, missing = {}, {}, {}
  for _, b in ipairs(bar) do
    local slot = Feat.barSlot(b.slot)
    local what, why = Feat.barPick(b.name, entry)
    if what then
      backup[#backup + 1] = saveSlot(slot)
      PlaceAction(slot)
      ClearCursor() -- yuvada önceden duran eylem imlece geçti: bırakılır (yedekte)
      placed[#placed + 1] = b.slot .. " " .. b.name
    else
      missing[#missing + 1] = b.name .. " (" .. why .. ")"
    end
  end
  if #backup > 0 then
    DB.barUndo = DB.barUndo or {}
    DB.barUndo[charKey()] = { at = time(), slots = backup }
  end
  local text = #placed > 0 and (L"Eylem çubuğuna dizildi: " .. table.concat(placed, ", ") .. ".") or L"Eylem çubuğuna hiçbir şey konamadı."
  if #missing > 0 then
    text = text .. L" Bulunamadı: " .. table.concat(missing, ", ") .. "."
  end
  if #backup > 0 then
    text = text .. "  " .. actionLink("barundo", 0, 0, L"Geri al")
  end
  display("sys", text)
end

-- Son dizilimden önceki düzeni geri koyar (yalnız büyü, makro, eşya ve boş yuva;
-- binek, uçuş menüsü gibi başka şeyler geri konamazsa söylenir).
function Feat.undoBar()
  local undo = DB.barUndo and DB.barUndo[charKey()]
  if not undo then
    display("sys", L"Geri alınacak bir eylem çubuğu dizilimi yok.")
    return
  end
  if InCombatLockdown() then
    display("sys", L"Dövüşteyken eylem çubuğu değiştirilemez: dövüş bitince yeniden dene.")
    return
  end
  local failed = {}
  for i = #undo.slots, 1, -1 do -- aynı yuva iki kez değiştiyse ilk hâli en son konur
    local s = undo.slots[i]
    ClearCursor()
    if s.kind == "spell" then
      pickSpell(s.id)
    elseif s.kind == "macro" then
      local index = s.name and GetMacroIndexByName and safe(GetMacroIndexByName, s.name) or s.id
      if index and index > 0 then
        pcall(PickupMacro, index)
      end
    elseif s.kind == "item" then
      pcall((C_Item and C_Item.PickupItem) or PickupItem, s.id)
    end
    if cursorType() then
      PlaceAction(s.slot)
    elseif s.kind then
      failed[#failed + 1] = tostring(s.slot)
    else
      PickupAction(s.slot) -- yuva boştu: konan eylem kaldırılır
    end
    ClearCursor()
  end
  DB.barUndo[charKey()] = nil
  display("sys", #failed == 0 and L"Eylem çubuğu eski hâline döndü."
    or (L"Eylem çubuğu eski hâline döndü; şu yuvalardaki eylem geri konamadı: " .. table.concat(failed, ", ") .. "."))
end

-- Takipteki görev: "focus" = yön oku bu görevde, "watch" = görev takip listesinde.
function Feat.questTrack(questID)
  if not questID then
    return nil
  end
  local getSuper = (C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID) or GetSuperTrackedQuestID
  local super = getSuper and safe(getSuper)
  if super and super ~= 0 and super == questID then
    return "focus"
  end
  if C_QuestLog and C_QuestLog.GetQuestWatchType then
    return safe(C_QuestLog.GetQuestWatchType, questID) ~= nil and "watch" or nil
  end
  local getIndex = (C_QuestLog and C_QuestLog.GetLogIndexForQuestID) or GetQuestLogIndexByID
  local index = getIndex and safe(getIndex, questID)
  if index and index > 0 and IsQuestWatched and safe(IsQuestWatched, index) then
    return "watch"
  end
  return nil
end

-- Zindan kartı -----------------------------------------------------------------

Feat.CARD_COLORS, Feat.CARD_LABELS = {}, {}
for label, color in pairs({ ["Özet"] = "|cffd0d0d0", Boss = "|cffffd200", Dikkat = "|cffff7a6b", Ganimet = "|cff59e659",
  ["Görev"] = "|cff6fb6ff", ["İpucu"] = "|cffd9a0ff" }) do
  Feat.CARD_COLORS[label:lower()] = color
  Feat.CARD_LABELS[label:lower()] = label
end
for alias, label in pairs({ summary = "Özet", ["watch out"] = "Dikkat", loot = "Ganimet", quest = "Görev", tip = "İpucu" }) do
  Feat.CARD_COLORS[alias] = Feat.CARD_COLORS[label:lower()] -- İngilizce kartın etiketleri
  Feat.CARD_LABELS[alias] = label
end

function Feat.cardText(text)
  local out = {}
  for line in (tostring(text or "") .. "\n"):gmatch("(.-)\r?\n") do
    local label, rest = line:match("^%s*%-?%s*([^:]+):%s*(.*)$")
    local color = label and #label <= 12 and Feat.CARD_COLORS[label:lower()]
    out[#out + 1] = color and (color .. L(Feat.CARD_LABELS[label:lower()]) .. ":|r " .. rest) or line
  end
  return table.concat(out, "\n")
end

function Feat.buildCard()
  local f = Feat.panel("ClaudeChatCard", 330, 120, "cardPos", { "LEFT", "LEFT", 40, 80 })
  Feat.cardFrame = f
  f.title:SetPoint("RIGHT", f, "RIGHT", -90, 0)
  local again = makeButton(f, L"Yenile", 58, function()
    Feat.card(f.name, true)
  end)
  again:SetPoint("RIGHT", f.close, "LEFT", -2, 0)
  f.body = f:CreateFontString(nil, "OVERLAY")
  f.body:SetFontObject(chatFont)
  f.body:SetPoint("TOPLEFT", 12, -36)
  f.body:SetWidth(306)
  f.body:SetJustifyH("LEFT")
  f.body:SetJustifyV("TOP")
  f.status = f:CreateFontString(nil, "OVERLAY")
  f.status:SetFontObject(smallFont)
  f.status:SetPoint("BOTTOMLEFT", 12, 12)
  f.status:SetTextColor(0.6, 0.6, 0.6)
  local chat = makeButton(f, L"Sohbette sor", 96, function()
    ask(string.format(L"%s zindanındayım. Kısa rehber ver: burada bitirebileceğim görevler (görev defterime bak), dikkat edilecek bosslar ve tuzaklar, sınıfım ve grubum için ipuçları, değerli ganimetler.", f.name))
  end)
  chat:SetPoint("BOTTOMRIGHT", -8, 8)
  return f
end

function Feat.showCard(name, text, note)
  local f = Feat.cardFrame or Feat.buildCard()
  if text then
    f.body:SetText(Feat.cardText(text))
  elseif f.name ~= name then
    f.body:SetText(L"|cff999999Bosslar, tuzaklar ve ganimetler birazdan burada.|r")
  end
  f.name = name
  f.title:SetText(name)
  f.status:SetText(note or "")
  f:SetHeight(math.min(math.max((f.body:GetStringHeight() or 40) + 76, 110), 640))
  f:Show()
end

-- Kart bir kez hazırlanır ve saklanır; "Yenile" yeniden sorar.
function Feat.card(name, refresh)
  name = strtrim(tostring(name or ""))
  if name == "" then
    local inInstance = IsInInstance()
    name = inInstance and ((GetInstanceInfo and plain(GetInstanceInfo())) or plain(GetRealZoneText())) or ""
  end
  if name == "" then
    print(TITLE .. L": zindanda değilsin. Bir zindanın kartı için: /ai zindan <zindan adı>")
    return
  end
  DB.cards = DB.cards or {}
  local c = DB.cards[name]
  -- Kart hangi dilde hazırlandıysa o dilde saklı (eskiler Türkçe); dil değiştiyse yeniden sorulur,
  -- yenisi gelene kadar eskisi görünür.
  if c and not refresh and (c.lang or "tr") == Feat.lang() then
    Feat.showCard(name, c.t, L"Hazırlandı: " .. date("%d.%m.%Y", c.at) .. L"  (Yenile: yeniden sor)")
    return
  end
  Feat.showCard(name, c and c.t, L"Claude hazırlıyor...")
  if Feat.cardBusy == name and GetTime() - (Feat.cardBusyAt or 0) < ANSWER_TIMEOUT then
    return -- zaten soruldu (cevap gelmezse süre dolunca yeniden sorulabilir)
  end
  Feat.cardBusy, Feat.cardBusyAt = name, GetTime()
  Side.ask("zindan", name, { ctx = safe(buildContext, "") or L"okunamadı" }, { name = name })
end

Side.handlers.zindan = function(data, a, text)
  if Feat.cardBusy == data.name then
    Feat.cardBusy = nil
  end
  local name = data.name or "?"
  if a.ok == false then
    local old = DB.cards and DB.cards[name]
    Feat.showCard(name, old and old.t, L"Olmadı: " .. utf8sub(clean(text), 80))
    return
  end
  DB.cards = DB.cards or {}
  DB.cards[name] = { t = text, at = time(), lang = Feat.lang() }
  local count, oldest = 0, nil
  for key, card in pairs(DB.cards) do
    count = count + 1
    if not oldest or (card.at or 0) < (DB.cards[oldest].at or 0) then
      oldest = key
    end
  end
  if count > 30 then
    DB.cards[oldest] = nil
  end
  Feat.showCard(name, text, L"Hazır. (Yenile: yeniden sor)")
end

-- Bildirim: cevap geldi ama pencere kapalı (dövüşte ya da kendiliğinden açılma kapalı).
function Feat.toast(session, text)
  if DB.toast == false then
    return
  end
  local t = Feat.toastFrame
  if not t then
    t = CreateFrame("Button", "ClaudeChatToast", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    Feat.toastFrame = t
    t:SetSize(270, 50)
    t:SetFrameStrata("HIGH")
    t:SetClampedToScreen(true)
    makeBackdrop(t, 0.9)
    t.text = t:CreateFontString(nil, "OVERLAY")
    t.text:SetFontObject(smallFont)
    t.text:SetPoint("TOPLEFT", 10, -8)
    t.text:SetPoint("BOTTOMRIGHT", -10, 8)
    t.text:SetJustifyH("LEFT")
    t.text:SetJustifyV("TOP")
    t:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    t:SetScript("OnClick", function(self, button)
      self:Hide()
      if button == "LeftButton" then
        frame:Show()
        selectSession(self.session)
      end
    end)
  end
  t:ClearAllPoints()
  if Minimap and Minimap:IsVisible() then
    t:SetPoint("TOPRIGHT", Minimap, "BOTTOMRIGHT", 0, -30)
  else
    t:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, -220)
  end
  t.session = session.id
  t.text:SetText(L"|cffd97757Claude cevap verdi|r  |cff8a8a8a" .. utf8sub(session.name or "", 22) .. L"  (tıkla: aç, sağ tık: kapat)|r\n"
    .. utf8sub(plainAnswer(text), 90))
  t:Show()
  local token = {}
  t.token = token
  C_Timer.After(15, function()
    if t.token == token then
      t:Hide()
    end
  end)
end

-- Kopyala: cevap seçili hâlde çok satırlı bir kutuda (Ctrl+C, Esc kapatır).
function Feat.copy(entry, title)
  local f = Feat.copyFrame
  if not f then
    f = Feat.panel("ClaudeChatCopy", 440, 280, "copyPos", { "CENTER", "CENTER", 0, 60 })
    Feat.copyFrame = f
    f.title:SetText(L"Cevap seçili: Ctrl+C ile kopyala, Esc kapatır")
    local scroll = CreateFrame("ScrollFrame", nil, f)
    scroll:SetPoint("TOPLEFT", 12, -36)
    scroll:SetPoint("BOTTOMRIGHT", -16, 12)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(chatFont)
    edit:SetWidth(408)
    edit:SetScript("OnEscapePressed", function()
      f:Hide()
    end)
    edit:SetScript("OnTextChanged", function(self, user)
      if user then -- yazılamaz: metin hep cevabın kendisi
        self:SetText(f.text or "")
        self:HighlightText()
      end
    end)
    scroll:SetScrollChild(edit)
    Feat.scrollBar(scroll, 40)
    f.scroll, f.edit = scroll, edit
  end
  f.title:SetText(title or L"Cevap seçili: Ctrl+C ile kopyala, Esc kapatır")
  f.text = (tostring(entry.t or ""):gsub("||", "|"))
  f.edit:SetText(f.text)
  f.scroll:SetVerticalScroll(0)
  f:Show()
  f.edit:SetFocus()
  f.edit:HighlightText()
end

-- Olaylar: banka açılıp kapanması, çanta değişimi, çıkış.

Feat.timers = {}
function Feat.later(key, delay, fn)
  if Feat.timers[key] then
    return
  end
  Feat.timers[key] = true
  C_Timer.After(delay, function()
    Feat.timers[key] = nil
    safe(fn)
  end)
end

function Feat.isBanker(kind)
  local types = Enum and Enum.PlayerInteractionType
  if type(types) ~= "table" or kind == nil then
    return false
  end
  for name, v in pairs(types) do
    if v == kind and tostring(name):find("Bank") and not tostring(name):find("Guild") then
      return true
    end
  end
  return false
end

function Feat.onEvent(event, arg)
  if event == "BANKFRAME_OPENED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" and Feat.isBanker(arg)) then
    Feat.bankOpen = true
    C_Timer.After(1, function()
      safe(Feat.saveBank)
    end)
  elseif event == "BANKFRAME_CLOSED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" and Feat.isBanker(arg)) then
    Feat.bankOpen = nil -- kapanırken okunan boş banka kaydın üstüne yazılmasın
  elseif event == "BAG_UPDATE_DELAYED" then
    if Feat.bankOpen then
      Feat.later("bank", 2, Feat.saveBank)
    end
    Feat.later("bags", 30, Feat.saveBags)
    Feat.later("batch", 3, Feat.batchCheck) -- toplu teslim: çanta dolmak üzereyken
  elseif event == "PLAYER_REGEN_ENABLED" then
    if Feat.batchDeferred then -- dövüşte ertelenen toplu teslim bakışı
      -- Feat.batchDeferred batchCheck'te silinir: bekleyen "batch" zamanlayıcısı varsa o çalışır
      -- ve "initial"ı yine görür.
      Feat.later("batch", 1, Feat.batchCheck)
    end
  elseif event == "PLAYER_LOGOUT" then
    safe(Feat.saveBags)
    DB.seen = DB.seen or {}
    DB.seen[charKey()] = time()
  end
end

function Feat.start()
  local f = CreateFrame("Frame")
  for _, e in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
    "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED", "PLAYER_LOGOUT" }) do
    pcall(f.RegisterEvent, f, e)
  end
  f:SetScript("OnEvent", function(_, event, arg)
    safe(Feat.onEvent, event, arg)
  end)
  C_Timer.After(8, function()
    safe(Feat.recap)
    safe(Feat.saveBags)
  end)
  if Feat.Watch then
    safe(Feat.Watch.start) -- sessiz bekçiler: pet, cephane, dayanıklılık, çanta, yetenek puanı
  end
  if Feat.Trainer then
    safe(Feat.Trainer.start) -- eğitmen danışmanı: eğitmen ve Beast Training pencereleri
  end
  if Feat.Travel then
    safe(Feat.Travel.start) -- ulaşım: uçuş haritası, yeni uçuş noktası, dinlenme yeri
  end
  if Feat.AH then
    safe(Feat.AH.start) -- auction house: open / closed, prices of the player's own searches
  end
  if Feat.Sess then
    safe(Feat.Sess.start) -- session summary: levels, XP, quests, money, deaths
  end
  if Feat.MobHint then
    safe(Feat.MobHint.start) -- "Quest: ... (3/10)" on quest mobs' tooltips
  end
  if Feat.Roll then
    safe(Feat.Roll.start) -- loot roll advisor (suggestion only, never rolls)
  end
  if Feat.Group then
    safe(Feat.Group.start) -- group role note when joining a party
  end
  if Feat.Rare then
    safe(Feat.Rare.start) -- quiet warning for a dangerous elite / rare target
  end
  if Feat.Farm then
    safe(Feat.Farm.start) -- farm report: the player's own loot while a farm run is on
  end
  if Feat.ChatLog then
    safe(Feat.ChatLog.start) -- guild / group chat lines in memory for /ai sohbetozeti
  end
  if Feat.Ghost then
    safe(Feat.Ghost.start) -- corpse run or spirit healer?
  end
  if Feat.Grey then
    safe(Feat.Grey.start) -- sell gray items at a vendor (player's click, 12 at most)
  end
  if Feat.Stable then
    safe(Feat.Stable.start) -- stabled pets, saved when the stable window opens
  end
  if Feat.Prof then
    safe(Feat.Prof.start) -- profession window: skill, recipes, reagents
  end
  if Feat.Dungeon then
    safe(Feat.Dungeon.start) -- dungeon progress along the saved card's bosses
  end
  if Feat.Break then
    Feat.Break.since = time()
    C_Timer.NewTicker(60, function()
      safe(Feat.Break.tick) -- break reminder (off unless set)
    end)
  end
end

end -- 0.6 özellikleri

-- Shift+tık ile eşya/görev linki: kutumuz odaktaysa linki oraya yaz.
local lastInsert, lastInsertAt
local function insertLinkHook(text)
  if not (input and input:HasFocus()) or type(text) ~= "string" or state == "copy" then
    return
  end
  local now = GetTime()
  if lastInsert == text and lastInsertAt == now then
    return -- aynı tıklama iki kancadan geldi
  end
  lastInsert, lastInsertAt = text, now
  input:Insert(text)
end

---------------------------------------------------------------------------
-- Ayarlar penceresi, küçültme şeridi, dar pencerede sohbet listesi
--
-- Ayarlar sohbetin yerine geçmez, kendi penceresinde açılır; pencere daraldıkça
-- bölümler tek sütuna iner. Küçült düğmesi pencereyi ekranda küçük bir şeride
-- çevirir: minimap'e gitmeden tek tıkla geri açılır. Hepsi Feat'te (dosya
-- düzeyinde en fazla 200 yerel ad).
---------------------------------------------------------------------------

-- Birçok komut "pencereyi aç, sohbeti göster" diye çağırır; mesaj alanı artık hep
-- görünür, yalnız en alta iner.
function showChat()
  if messages and not messages:IsShown() then
    messages:Show()
    Feat.stick()
  end
end

do

local ROW_H_SET = 24 -- ayar satırı
local SET_FONT_W = 84 -- yazı boyutu düğmeleri
local TWO_COLUMNS = 540 -- içerik bu genişlikten genişse iki sütun
local NARROW_W = 600 -- pencere bundan darsa sohbet listesi kendiliğinden gizlenir
local ACCENT = { 0.85, 0.47, 0.34 }

local WINDOW_MODES = { "open", "toast", "none" }
local WINDOW_TEXT = { open = "Açılır (dövüşte bildirim)", toast = "Açılmaz, bildirim çıkar", none = "Açılmaz, bildirim yok" }

local function windowMode()
  if DB.autoOpen ~= false then
    return "open"
  end
  return DB.toast == false and "none" or "toast"
end

-- (Lua'da "x and false or nil" hep nil verir; bu yüzden if.)
local function setWindowMode(mode)
  DB.autoOpen, DB.toast = nil, nil
  if mode ~= "open" then
    DB.autoOpen = false
  end
  if mode == "none" then
    DB.toast = false
  end
end

-- kind: "check" (açık/kapalı), "cycle" (tık: sıradaki seçenek, sağ tık: önceki),
-- "step" (- değer +). get: kutu için true/false, diğerleri için yazı.
-- help: satırın üstüne gelince pencerenin altında görünür.
Feat.LANGS = { "auto", "tr", "en" }
Feat.LANG_NAMES = { tr = "Türkçe", en = "English" }

Feat.SETTINGS = {
  {
    title = "Görünüm",
    rows = {
      {
        -- Değişince arayüz yeniden yüklenir: yazılar oyun açılırken kurulur.
        kind = "cycle",
        label = "Dil / Language",
        help = "Arayüzün ve cevapların dili. Otomatik: oyun Türkçeyse ya da WoWTR yüklüyse Türkçe, değilse İngilizce. Değişince arayüz yeniden yüklenir.",
        get = function()
          if Feat.LANG_NAMES[DB.lang or ""] then
            return Feat.LANG_NAMES[DB.lang]
          end
          return L"Otomatik" .. " (" .. Feat.LANG_NAMES[Feat.autoLang()] .. ")"
        end,
        set = function(step)
          local current = 1
          for i, lang in ipairs(Feat.LANGS) do
            if lang == (DB.lang or "auto") then
              current = i
            end
          end
          local want = Feat.LANGS[(current - 1 + step) % #Feat.LANGS + 1]
          local before = Feat.lang()
          DB.lang = want ~= "auto" and want or nil
          Feat.resetLang()
          if Feat.lang() ~= before then
            ReloadUI()
          end
        end,
      },
      {
        kind = "step",
        label = "Yazı boyutu",
        help = "Sohbetin, başlığın ve yazma kutusunun yazı boyutu. Ayarlar penceresi sabit boyutta kalır.",
        get = function()
          return tostring(DB.fontSize)
        end,
        set = function(step)
          local index = 1
          for i, size in ipairs(FONT_SIZES) do
            if size == DB.fontSize then
              index = i
            end
          end
          index = math.max(1, math.min(#FONT_SIZES, index + step))
          DB.fontSize = FONT_SIZES[index]
          setupFont()
          applyFontLayout()
        end,
      },
      {
        kind = "check",
        label = "Dar pencerede sohbet listesini gizle",
        help = "Pencere daraltılınca soldaki sohbet listesi kendiliğinden kapanır, genişletince geri gelir. Dar pencerede de Sohbetler düğmesiyle açılabilir.",
        get = function()
          return DB.autoSidebar ~= false
        end,
        set = function(on)
          DB.autoSidebar = on
          Feat.sideOverride = nil
          Feat.applySidebar()
        end,
      },
      {
        kind = "check",
        label = "Kapatınca ekranda kısa yol kalsın",
        help = "Açıkken kapat (x) ve Esc pencereyi küçültür: ekranda tıklayınca geri açılan küçük bir şerit kalır. Kapalıyken yalnız küçült (-) düğmesi şerit bırakır.",
        get = function()
          return DB.closeToMini == true
        end,
        set = function(on)
          DB.closeToMini = on or nil
        end,
      },
      {
        kind = "check",
        label = "Minimap simgesi",
        help = "Minimap'in kenarındaki Claude simgesi. Gizliyken /ai, tuş ataması ya da küçültme şeridi kullanılır.",
        get = function()
          return not DB.hideButton
        end,
        set = function(on)
          DB.hideButton = not on or nil
          placeMinimapButton()
        end,
      },
      {
        kind = "check",
        label = "Cevap altı bağlantılar",
        help = "Her cevabın altında Gruba yaz, Sesli oku ve Kopyala bağlantıları.",
        get = function()
          return DB.answerLinks ~= false
        end,
        set = function(on)
          DB.answerLinks = on
          renderSession()
        end,
      },
      {
        kind = "check",
        label = "Takip soruları",
        help = "Cevabın altında Claude'un önerdiği en fazla 3 kısa soru; tıklayınca o soru bu sohbette sorulur. Cevap altı bağlantılar da açık olmalı. Kapalıyken Claude'dan istenmez, eski cevaplardakiler de gizlenir.",
        get = function()
          return DB.followUps ~= false
        end,
        set = function(on)
          DB.followUps = on
          renderSession()
        end,
      },
      {
        kind = "check",
        label = "Fare ipucunda görev hedefi",
        help = "Fareyle üstüne geldiğin yaratık görev defterindeki bir görevin hedefiyse oyunun ipucuna tek satır eklenir: \"Görev: Kobold Kovun (3/10)\". Claude'a bir şey gitmez.",
        get = function()
          return DB.mobHints ~= false
        end,
        set = function(on)
          DB.mobHints = on
        end,
      },
    },
  },
  {
    title = "Cevap gelince",
    rows = {
      {
        kind = "check",
        label = "Ses çal",
        help = "Cevap geldiğinde kısa bir fısıltı sesi.",
        get = function()
          return DB.soundAlert ~= false
        end,
        set = function(on)
          DB.soundAlert = on
        end,
      },
      {
        kind = "cycle",
        label = "Pencere",
        help = "Pencere kapalıyken cevap gelirse: kendiliğinden açılır (dövüşteyken yalnız bildirim çıkar), açılmaz ama ekranın sağında bildirim çıkar, ya da hiçbiri. Küçültülmüş pencere açılmaz, şeritte \"Yeni cevap\" yazar.",
        get = function()
          return L(WINDOW_TEXT[windowMode()])
        end,
        set = function(step)
          local current = 1
          for i, mode in ipairs(WINDOW_MODES) do
            if mode == windowMode() then
              current = i
            end
          end
          setWindowMode(WINDOW_MODES[(current - 1 + step) % #WINDOW_MODES + 1])
        end,
      },
    },
  },
  {
    title = "Sohbet ve çeviri",
    rows = {
      {
        kind = "cycle",
        label = "Sohbette [Çevir]",
        help = "Gelen fısıltı, grup, raid ve guild mesajlarının yanına [Çevir] bağlantısı. \"Bütün kanallar\" genel ve ticaret kanallarını da katar.",
        get = function()
          return Tr.MODE_TEXT[Tr.mode()]
        end,
        set = function(step)
          local mode = Tr.NEXT[Tr.mode()]
          if step < 0 then
            mode = Tr.NEXT[mode] -- üç seçenek: iki ileri bir geri demek
          end
          DB.translate = mode
        end,
      },
      {
        kind = "check",
        label = "Sohbette kısaltma ipucu [?]",
        help = "LFM, OOM, CC gibi kısaltma geçen mesajların yanına küçük [?] bağlantısı; tıklayınca anlamları sohbete yazılır. Genel ve ticaret kanallarında da. Sözlüğün tamamı: /ai sozluk",
        get = function()
          return DB.glossHints ~= false
        end,
        set = function(on)
          DB.glossHints = on
        end,
      },
      {
        kind = "check",
        label = "Yeni sohbette hafıza",
        help = "Hafızası açık sohbet bilgisayarda gerçek bir Claude oturumudur, bütün konuşmayı hatırlar. Her sohbetin başlığındaki Hafıza düğmesiyle ayrıca açılıp kapanır; bu ayar yalnız yeni sohbetler için.",
        get = function()
          return DB.memDefault ~= false
        end,
        set = function(on)
          DB.memDefault = on
        end,
      },
    },
  },
  {
    title = "Claude'a giden bilgiler",
    rows = {
      {
        kind = "check",
        label = "Ayrıntılı karakter bilgisi",
        help = "Deneyim, para, çanta özeti, yetenekler, yetenek kitabındaki büyüler, pet durumu, beceriler, karakter değerleri, statlarıyla ekipman, grup ve ulaşım (ocak, bilinen uçuş noktaları) her soruyla gider. Kapalıyken yalnız yer, seviye, sınıf, hedef ve görev defteri gider.",
        get = function()
          return DB.richContext ~= false
        end,
        set = function(on)
          DB.richContext = on
        end,
      },
      {
        kind = "cycle",
        label = "Müzayede sonuçları",
        help = "Müzayede penceresinde arama açıkken soruyla giden sonuç sayısı (pencerenin sırasıyla, her biri statlarıyla). Çok sonuç Claude'un ekli eşyaları da görmesini sağlar ama her soruyu uzatır: 200 sonuç yaklaşık 10 bin token.",
        get = function()
          return tostring(Feat.AH.limit())
        end,
        set = function(step)
          local current = 1
          for i, n in ipairs(Feat.AH.LIMITS) do
            if n == Feat.AH.limit() then
              current = i
            end
          end
          DB.ahMax = Feat.AH.LIMITS[(current - 1 + step) % #Feat.AH.LIMITS + 1]
        end,
      },
    },
  },
  {
    title = "Öneriler ve bekçiler",
    rows = {
      {
        kind = "check",
        label = "Akıllı öneriler",
        help = "Seviye atlayınca, görev alınca, yeni bölgeye ya da zindana girince, görev ödülü seçerken ve eğitmen penceresi açılınca sohbetin altında soru önerisi. Bekçiler, toplu teslim ve ulaşım önerileri de bu açıkken çalışır. Kendiliğinden hiçbir şey sorulmaz.",
        get = function()
          return DB.offers ~= false
        end,
        set = function(on)
          DB.offers = on
          if not on then
            wipe(offers)
          end
          updateOfferBar()
        end,
      },
      {
        kind = "check",
        label = "Bekçiler",
        help = "Claude'a sormadan pet'in mutluluğuna, cephaneye, ekipmanın dayanıklılığına, çantadaki boş yere ve harcanmamış yetenek puanına bakar; sorun olunca sohbetin altında tek satır öneri çıkar (her biri en fazla yarım saatte bir, bir seferde en fazla iki). Akıllı öneriler açıkken çalışır. Tıklamazsan hiçbir şey sorulmaz.",
        get = function()
          return DB.watchers ~= false
        end,
        set = function(on)
          DB.watchers = on
          if on then
            safe(Feat.Watch.check)
          else
            dropOffers("watch-")
          end
        end,
      },
      {
        kind = "check",
        label = "Toplu teslim önerisi",
        help = "İki ya da daha çok görev teslime hazırken (ya da biri hazırken çanta dolmak üzereyken) tek tek öneriler yerine \"N görev teslime hazır: yolu planla\" çıkar. Tıklarsan Claude teslimleri, satıcıyı ve sıradaki görevleri rehber adımlarına dizer. Akıllı öneriler açıkken çalışır.",
        get = function()
          return DB.batchOffer ~= false
        end,
        set = function(on)
          DB.batchOffer = on
          if on then
            safe(Feat.batchCheck)
          else
            dropOffers("batch")
          end
        end,
      },
      {
        kind = "check",
        label = "Ulaşım önerileri",
        help = "Uçuş haritası açılınca (oturumda bir kez) \"nereye uçayım?\", ocağın bağlı olmadığı yeni bir dinlenme yerine ilk gelişte \"ocağı buraya bağlayayım mı?\" önerisi. Bilinen uçuş noktaları bu ayardan bağımsız kaydedilir. Akıllı öneriler açıkken çalışır.",
        get = function()
          return DB.travelOffer ~= false
        end,
        set = function(on)
          DB.travelOffer = on
          if not on then
            dropOffers("taxi")
            dropOffers("inn")
          end
        end,
      },
      {
        kind = "check",
        label = "Görev zinciri önerisi",
        help = "Bir görevi teslim edince sessiz bir öneri: \"Teslim edildi: X. Devamı var mı?\". Tıklarsan Claude zincirin devamını ve nereden alınacağını söyler. Arka arkaya teslimlerde 3 dakikada bir; yeni görev alınca kalkar.",
        get = function()
          return DB.chainOffer ~= false
        end,
        set = function(on)
          DB.chainOffer = on
          if not on then
            dropOffers("chain")
          end
        end,
      },
      {
        kind = "check",
        label = "Defter ayıklama önerisi",
        help = "Görev defterinde en fazla beş boş yer kalınca \"Görev defterin dolmak üzere: ayıklayayım mı?\" çıkar. Tıklarsan Claude her görevi şimdi / sonra / grup / bırak diye etiketler; etiketler Ekle menüsünde ve rehberde renkli görünür. Görevi bırakmayı sen yaparsın. Akıllı öneriler açıkken çalışır.",
        get = function()
          return DB.triageOffer ~= false
        end,
        set = function(on)
          DB.triageOffer = on
          if on then
            safe(Feat.Triage.check)
          else
            dropOffers("triage")
          end
        end,
      },
      {
        kind = "cycle",
        label = "Mola hatırlatıcısı",
        help = "Seçilen süre kadar oynayınca ekranın ortasında ve sohbette kısa bir mola hatırlatması. Varsayılan kapalı. Dövüşte beklenir.",
        get = function()
          return Feat.Break.label()
        end,
        set = function(step)
          Feat.Break.step(step)
        end,
      },
    },
  },
}

local function defaultHelp()
  local model = DB.app and DB.app.model or "?"
  return L"Model, web araması, cevap uzunluğu, sesli okuma ve sistem istemi bilgisayardaki "
    .. L"WoW AI Bridge uygulamasında. Uygulamanın son bildirdiği model: " .. model
    .. L". Ayrıntılı durum: /ai durum"
end

local function setHelp(text)
  local f = Feat.settingsFrame
  if f then
    f.help:SetText(text or defaultHelp())
  end
end

-- "Defaults": every setting in the settings window back to its default (the language, the window's
-- place, chats, plans and saved data stay). Two clicks, like posting to the group.
Feat.SETTING_KEYS = { "autoSidebar", "closeToMini", "hideButton", "answerLinks", "followUps", "mobHints", "soundAlert",
  "autoOpen", "toast", "translate", "glossHints", "memDefault", "richContext", "offers", "watchers", "batchOffer",
  "travelOffer", "chainOffer", "triageOffer", "breakEvery", "mutedOffers", "ahMax" }

function Feat.resetSettings(confirmed)
  if not confirmed then
    Feat.resetArmed = time()
    setStatus(L"Bütün ayarlar varsayılana dönecek (dil, sohbetler ve kayıtlar kalır). Onaylamak için Varsayılanlar'a yeniden tıkla.", 1, 0.82, 0)
    return false
  end
  Feat.resetArmed = nil
  for _, key in ipairs(Feat.SETTING_KEYS) do
    DB[key] = nil
  end
  DB.fontSize = 13
  safe(setupFont)
  safe(applyFontLayout)
  safe(placeMinimapButton)
  Feat.sideOverride = nil
  safe(Feat.applySidebar)
  safe(renderSession)
  Feat.settingsRefresh()
  setStatus(L"Ayarlar varsayılana döndü.", 0.45, 0.9, 0.45)
  return true
end

function Feat.settingsRefresh()
  local f = Feat.settingsFrame
  if not f or not f:IsShown() then
    return
  end
  for _, row in ipairs(f.rows) do
    local r = row.def
    if r.kind == "check" then
      local on = r.get() and true or false
      row.mark:SetShown(on)
      row.box:SetBackdropBorderColor(on and ACCENT[1] or 0.4, on and ACCENT[2] or 0.4, on and ACCENT[3] or 0.44, 1)
    elseif r.kind == "step" then
      row.value:SetText(r.get())
    else
      row.control:SetText(r.get())
    end
  end
end

local function flatBox(parent, w, h)
  local box = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  box:SetSize(w, h)
  if box.SetBackdrop then
    box:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    box:SetBackdropColor(0.1, 0.1, 0.12, 1)
    box:SetBackdropBorderColor(0.4, 0.4, 0.44, 1)
  else
    box.SetBackdropBorderColor = function() end
  end
  return box
end

local function hoverHelp(widget, r)
  widget:HookScript("OnEnter", function()
    setHelp(L(r.help))
  end)
  widget:HookScript("OnLeave", function()
    setHelp(nil)
  end)
end

local function buildRow(parent, r)
  local row = CreateFrame("Button", nil, parent)
  row.def = r
  row:SetHeight(ROW_H_SET)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.05)
  row.label = row:CreateFontString(nil, "OVERLAY")
  row.label:SetFontObject(buttonFontHighlight)
  row.label:SetJustifyH("LEFT")
  row.label:SetWordWrap(false)
  row.label:SetText(L(r.label))
  local function changeSetting(value)
    r.set(value)
    Feat.settingsRefresh()
  end
  if r.kind == "check" then
    row.box = flatBox(row, 14, 14)
    row.box:SetPoint("LEFT", 4, 0)
    row.mark = row.box:CreateTexture(nil, "OVERLAY")
    row.mark:SetPoint("TOPLEFT", 3, -3)
    row.mark:SetPoint("BOTTOMRIGHT", -3, 3)
    row.mark:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    row.label:SetPoint("LEFT", row.box, "RIGHT", 8, 0)
    row.label:SetPoint("RIGHT", -4, 0)
    row:SetScript("OnClick", function()
      changeSetting(not r.get())
    end)
  elseif r.kind == "step" then
    local control = CreateFrame("Frame", nil, row)
    control:SetSize(SET_FONT_W, 20)
    local minus = makeButton(control, "-", 22, function()
      changeSetting(-1)
    end)
    minus:SetPoint("LEFT")
    local plus = makeButton(control, "+", 22, function()
      changeSetting(1)
    end)
    plus:SetPoint("RIGHT")
    row.value = control:CreateFontString(nil, "OVERLAY")
    row.value:SetFontObject(buttonFontHighlight)
    row.value:SetPoint("CENTER")
    hoverHelp(minus, r)
    hoverHelp(plus, r)
    row.control = control
    -- Satırın kendisine tık: sol büyütür, sağ küçültür.
    row:SetScript("OnClick", function(_, mouse)
      changeSetting(mouse == "RightButton" and -1 or 1)
    end)
  else
    row.control = makeButton(row, "", 170, function(_, mouse)
      changeSetting(mouse == "RightButton" and -1 or 1)
    end)
    row.control:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    hoverHelp(row.control, r)
    row:SetScript("OnClick", function(_, mouse)
      changeSetting(mouse == "RightButton" and -1 or 1)
    end)
  end
  if row.control then
    row.control:SetPoint("RIGHT", -4, 0)
    row.label:SetPoint("LEFT", 4, 0)
    row.label:SetPoint("RIGHT", row.control, "LEFT", -8, 0)
  end
  hoverHelp(row, r)
  return row
end

-- Bölümleri genişliğe göre bir ya da iki sütuna dizer; her bölüm o an en kısa
-- sütunun altına gider.
local function layoutSettings(f)
  local width = f.scroll:GetWidth() or 0
  if width < 50 then
    return
  end
  local cols = width >= TWO_COLUMNS and 2 or 1
  local gap = 18
  local colW = math.floor((width - gap * (cols - 1)) / cols)
  local heights = {}
  for c = 1, cols do
    heights[c] = 0
  end
  for _, sec in ipairs(f.sections) do
    local c = 1
    for i = 2, cols do
      if heights[i] < heights[c] then
        c = i
      end
    end
    local x, y = (c - 1) * (colW + gap), -heights[c]
    sec.header:ClearAllPoints()
    sec.header:SetPoint("TOPLEFT", f.content, "TOPLEFT", x + 2, y - 2)
    sec.line:ClearAllPoints()
    sec.line:SetPoint("TOPLEFT", f.content, "TOPLEFT", x, y - 18)
    sec.line:SetWidth(colW)
    y = y - 24
    for _, row in ipairs(sec.rows) do
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", f.content, "TOPLEFT", x, y)
      row:SetWidth(colW)
      if row.def.kind == "cycle" then
        row.control:SetWidth(math.max(110, math.min(190, math.floor(colW * 0.56))))
      end
      y = y - ROW_H_SET
    end
    heights[c] = -y + 14
  end
  local tallest = 0
  for c = 1, cols do
    tallest = math.max(tallest, heights[c])
  end
  f.content:SetSize(width, math.max(1, tallest))
  local range = math.max(0, tallest - (f.scroll:GetHeight() or 0))
  f.scroll:SetVerticalScroll(math.min(f.scroll:GetVerticalScroll() or 0, range))
end

local function resetWindow()
  DB.pos, DB.width, DB.height, DB.miniPos = nil, nil, nil, nil
  frame:ClearAllPoints()
  frame:SetSize(DEFAULT_W, DEFAULT_H)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  frame:Show()
end

local function createSettingsWindow()
  local f = Feat.panel("ClaudeChatSettings", 600, 390, "settingsPos", { "CENTER", "CENTER", 0, 40 })
  f.title:SetText(L"Ayarlar  |cff8a8a8a" .. TITLE .. " " .. VERSION .. "|r")
  f:SetToplevel(true)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(340, 300, 1000, 800)
  elseif f.SetMinResize then
    f:SetMinResize(340, 300)
  end
  local size = DB.settingsSize
  if size then
    f:SetSize(size[1], size[2])
  end
  local band = f:CreateTexture(nil, "BORDER")
  band:SetPoint("TOPLEFT", 1, -1)
  band:SetPoint("TOPRIGHT", -1, -1)
  band:SetHeight(31)
  band:SetColorTexture(1, 1, 1, 0.035)

  -- Altta: düğmeler ve üstüne gelinen ayarın açıklaması
  local test = makeButton(f, L"Kendini sına", 104, function()
    Feat.selfTest()
  end)
  test:SetPoint("BOTTOMLEFT", 12, 12)
  local help = makeButton(f, L"Yardım", 70, function()
    Feat.openHelp(true)
  end)
  help:SetPoint("LEFT", test, "RIGHT", 6, 0)
  local reset = makeButton(f, L"Pencereyi sıfırla", 128, resetWindow)
  reset:SetPoint("LEFT", help, "RIGHT", 6, 0)
  local defaults = makeButton(f, L"Varsayılanlar", 96, function()
    Feat.resetSettings(Feat.resetArmed and time() - Feat.resetArmed <= 5)
  end)
  defaults:SetPoint("LEFT", reset, "RIGHT", 6, 0)
  -- Künye: geliştiren ve GitHub, sağ altta. Oyun bağlantı açamaz: tık adresi kopyalama kutusunda açar.
  local credit = CreateFrame("Button", nil, f)
  credit.text = credit:CreateFontString(nil, "OVERLAY")
  credit.text:SetFontObject(buttonFontHighlight)
  credit.text:SetPoint("RIGHT")
  credit.text:SetText("|cff8a8a8a" .. L"Geliştiren: " .. "|r" .. Feat.AUTHOR .. "  |cff6fb6ffGitHub|r")
  credit:SetSize((credit.text:GetStringWidth() or 120) + 4, 20)
  credit:SetPoint("BOTTOMRIGHT", -24, 12)
  credit:SetScript("OnClick", function()
    Feat.copy({ t = Feat.SITE }, L"GitHub adresi seçili: Ctrl+C ile kopyala, Esc kapatır")
  end)
  hoverHelp(credit, { help = TITLE .. " " .. VERSION .. "  ·  " .. Feat.SITE:gsub("^https?://", "") .. "  ·  " .. L"tıkla: adresi kopyala" })
  f:HookScript("OnSizeChanged", function(_, width)
    credit:SetShown((width or f:GetWidth() or 0) >= 680) -- dar pencerede düğmelerin üstüne binmesin
  end)
  hoverHelp(test, { help = L"Oyunda denenebilen her şeyi dener (ses, posta kutuları, font, harita, makro...) ve raporu uygulamaya gönderir. Aynısı: /ai test" })
  hoverHelp(help, { help = L"Neler yapılabildiği ve komutlar, ayrı pencerede. Aynısı: /ai yardim ya da üst çubuktaki ?" })
  hoverHelp(reset, { help = L"Sohbet penceresini varsayılan boyutuna ve ekranın ortasına getirir; küçültme şeridinin yeri de sıfırlanır." })
  hoverHelp(defaults, { help = L"Bu penceredeki bütün ayarları varsayılana döndürür (iki tık). Dil, sohbetler, planlar ve kayıtlar kalır." })

  f.help = f:CreateFontString(nil, "OVERLAY")
  f.help:SetFontObject(buttonFontHighlight)
  f.help:SetTextColor(0.68, 0.68, 0.68)
  f.help:SetJustifyH("LEFT")
  f.help:SetJustifyV("TOP")
  f.help:SetPoint("BOTTOMLEFT", test, "TOPLEFT", 2, 10)
  f.help:SetPoint("RIGHT", f, "RIGHT", -14, 0)
  f.help:SetHeight(56)
  local sep = f:CreateTexture(nil, "BORDER")
  sep:SetHeight(1)
  sep:SetPoint("BOTTOMLEFT", f.help, "TOPLEFT", -2, 6)
  sep:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  sep:SetColorTexture(1, 1, 1, 0.08)

  -- Ortada: kaydırılabilir ayarlar (pencere küçükse fare tekeriyle)
  local scroll = CreateFrame("ScrollFrame", nil, f)
  scroll:SetPoint("TOPLEFT", 12, -42)
  scroll:SetPoint("BOTTOMRIGHT", sep, "TOPRIGHT", 0, 6)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(10, 10)
  scroll:SetScrollChild(content)
  Feat.scrollBar(scroll, ROW_H_SET * 2)
  f.scroll, f.content = scroll, content

  f.rows, f.sections = {}, {}
  for _, def in ipairs(Feat.SETTINGS) do
    local sec = { rows = {} }
    sec.header = content:CreateFontString(nil, "OVERLAY")
    sec.header:SetFontObject(buttonFont)
    sec.header:SetText(L(def.title))
    sec.line = content:CreateTexture(nil, "BORDER")
    sec.line:SetHeight(1)
    sec.line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.35)
    for _, r in ipairs(def.rows) do
      local row = buildRow(content, r)
      sec.rows[#sec.rows + 1] = row
      f.rows[#f.rows + 1] = row
    end
    f.sections[#f.sections + 1] = sec
  end

  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -3, 3)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    f:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    local p, _, rel, x, y = f:GetPoint(1)
    DB.settingsPos = { p, rel, x, y }
    DB.settingsSize = { math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5) }
  end)

  scroll:SetScript("OnSizeChanged", function()
    layoutSettings(f)
  end)
  f:SetScript("OnShow", function()
    if settingsButton then
      settingsButton:LockHighlight()
    end
    setHelp(nil)
    layoutSettings(f)
    Feat.settingsRefresh()
  end)
  f:SetScript("OnHide", function()
    if settingsButton then
      settingsButton:UnlockHighlight()
    end
  end)
  return f
end

-- show: true her zaman açar; yoksa açıkken kapatır.
function Feat.openSettings(show)
  local f = Feat.settingsFrame
  if not f then
    f = createSettingsWindow()
    Feat.settingsFrame = f
    f:Hide()
  end
  if f:IsShown() and not show then
    f:Hide()
  else
    f:Show()
    f:Raise()
  end
end

-- Yardım penceresi -------------------------------------------------------
-- Yardım sohbete yazılmaz: kendi penceresinde, bölüm bölüm, kaydırılabilir.

Feat.AUTHOR = (GetMetadata and GetMetadata(ADDON_NAME, "Author")) or "berkegulec"
Feat.SITE = (GetMetadata and GetMetadata(ADDON_NAME, "X-Website")) or "https://github.com/berkegulec/wow-ai-bridge"

function Feat.helpSections()
  return {
    { L"Başlarken", {
      L"Bilgisayarda WoW AI Bridge uygulaması açık olsun (pencerenin üstünde durumu görünür).",
      L"Sorunu alttaki kutuya yaz, Enter'a bas. Oyunun sohbetinden de olur: /sor Hogger nerede?",
      L"Cevap birkaç saniye içinde sohbette belirir. Bekleyen soruyu Vazgeç düğmesi ya da /ai vazgec iptal eder.",
    } },
    { L"Sohbetler", {
      L"Soldaki listede sohbetler: tıkla geç, + Yeni sohbet ile yenisini aç, üstüne gelince x ile sil (iki tık).",
      L"Başlığa tıklayınca sohbetin adı değişir. Hafıza düğmesi açıkken sohbet bütün konuşmayı hatırlar; sağ tık bilgisayarda açar.",
    } },
    { L"Soruya eklemek", {
      L"Ekle: çantanın ya da bankanın tamamı, bütün karakterlerin ya da bir görevin tam metni (takip ettiğin görevler en üstte).",
      L"Çantadaki bir eşyaya Shift+tık: eşya kutuya düşer (\"bu bana iyi mi?\").",
      L"Müzayede: pencerede arama açıkken sonuçlar statlarıyla her soruyla gider ([Müzayede] yazmak gerekmez; kaç sonuç: Ayarlar > Müzayede sonuçları); pencere açıkken eşya linkine fiyatı eklenir. Addon arama yapmaz, satın almaz.",
      L"Ekran ekle: o an ekranda açık olanın (yetenek ağacı, eşya, harita) görüntüsü soruyla gider; sağ tık kaldırır.",
      L"Hazır sorular: tek tıkla sorulur; kutudaki soruyu oradan kendi hazır sorun yapabilirsin.",
      L"Hazır sorular > İfadeler: hazır İngilizce cümleler oyunun sohbet kutusuna doğru önekle (/p, /w...) yazılır; Enter'a sen basarsın. Mesajların yanındaki [?] kısaltmaları açıklar.",
    } },
    { L"Cevabın altındaki bağlantılar", {
      L"Haritada göster: işaret ve yön oku koyar. Görevi seç: görevi takibe alır, haritada açar.",
      L"Makroyu oluştur: \"bana makro yaz\" de; makro oluşur ve imlecine gelir.",
      L"Çubuğa diz: \"farm için yetenekleri 1-2-3-4 diye diz\" gibi sorularda yetenekleri ana çubuğa yerleştirir. Geri al ya da /ai cubuk geri eski düzeni getirir.",
      L"» Takip soruları: Claude'un önerdiği en fazla 3 kısa soru; tıklayınca bu sohbette sorulur (Ayarlar > Takip soruları ile kapanır).",
      L"Yıldızla / Etiketle: cevabı sakla, etiket ver (farm, makro...). Hepsi soldaki Yıldızlılar penceresinde: ara, etikete göre süz, sohbetine dön (/ai yildiz).",
      L"Gruba yaz (sağ tık: guild), Sesli oku, Kopyala.",
    } },
    { L"Kendiliğinden gelenler", {
      L"Akıllı öneriler: seviye atlayınca, görev alınca, yeni bölgeye ya da zindana girince, görev ödülü seçerken, eğitmen penceresi ya da uçuş haritası açılınca, yeni bir hana gelince, bekçiler (pet, cephane, dayanıklılık, çanta, yetenek puanı) ve toplu teslim için sohbetin altında soru önerisi; hiçbir şey kendiliğinden sorulmaz.",
      L"Zindan kartı: zindana girince önerilir (bosslar, tuzaklar, ganimet); /ai zindan <ad> ile de açılır.",
      L"Rehber: \"Rehber: ...\" diye sorarsan adımlar ekranın sağında liste olur (/ai rehber <hedef>).",
      L"Hatırlatıcı: \"20 olunca bana mount almayı hatırlat\" dersen zamanı gelince hatırlatır (/ai hatirlat).",
      L"Para hedefi: \"90 altınım olunca binek almayı hatırlat\" dersen /ai hatirlat ilerlemeyi gösterir (Binek: 12a 40g / 90a, %14); hedefe ulaşınca hatırlatır.",
      L"Çeviri: gelen mesajların yanındaki [Çevir] Türkçeye çevirir; /cevir <Türkçe> İngilizcesini verir.",
      L"Çevirinin yanındaki [Cevapla]: Claude en fazla 3 kısa İngilizce cevap önerir; tıklayınca sohbet kutusuna doğru önekle yazılır, Enter'a sen basarsın.",
    } },
    { L"Pencere", {
      L"Sağ üstteki - pencereyi ekranda küçük bir şeride çevirir; şeride tıklayınca geri gelir. Esc ya da x kapatır.",
      L"Ayarlar kendi penceresinde açılır. Pencereyi sağ alt köşeden büyütüp küçültebilirsin; darken sohbet listesi kendiliğinden gizlenir.",
      L"Tuş atamak için: Oyun menüsü > Ayarlar > Tuş Atamaları > AddOns > " .. TITLE .. ".",
    } },
    { L"Komutlar", {
      L"/ai: aç / kapat. /ai yardim, ayarlar, yeni, temizle, durum, test (sınama), ekran, oku, dur.",
      L"/ai rehber <hedef>, hatirlat, zindan [ad], cubuk geri, yildiz, vazgec, bilgisayarda, buton (minimap simgesi).",
      L"/ai başka bir addon'la çakışırsa aynısı: /aisohbet ya da /claude.",
      L"/sor <soru>: oyunun sohbetinden sor. /cevir <metin>: İngilizceye çevir.",
      L"/ai sozluk [terim]: kısaltma sözlüğü (lfm, oom, cc...).",
      L"/ai yetenek: Claude'un yazdığı yetenek planı (yapılanlar, sıradaki); /ai yetenek sil siler.",
      L"/ai simdi: zindan kartındaki sıradaki boss ve taktiği.",
      L"/ai gri: satıcı açıkken gri eşyaları sat (en fazla 12, Geri Al sekmesinden geri alınabilir).",
      L"/ai oneriler [sifirla]: bir daha gösterilmeyen öneri türleri (önerinin x'ine sağ tık kapatır).",
      L"/ai sohbetozeti [guild|grup]: son guild / grup sohbetinin özeti (yalnız istenince).",
      L"/ai noktalar: Claude'un verdiği son harita noktaları; tıklayınca yeniden işaretler.",
      L"/ai farm: farm başlat / bitir (ganimet, saatlik para, satıcı ve müzayede değeri).",
      L"/ai plan <süre>: o süreye sığan rehber planı (ör. /ai plan 2, /ai plan 90dk).",
      L"/ai ozet: bu ve geçen oyun oturumunun özeti (seviye, XP, görev, para, ölüm).",
    } },
    { L"Bilgisayardaki uygulamada", {
      L"Model, web araması, cevap uzunluğu, sesli okuma ve sistem istemi uygulamanın penceresinde.",
      L"Bir şey çalışmıyorsa: /ai test. Rapor uygulamaya gider.",
    } },
    -- Künye: yazar ve adres addon bilgisinden (ClaudeChat.toc: ## Author, ## X-Website).
    { L"Hakkında", {
      TITLE .. " " .. VERSION .. L" - MIT lisansı",
      L"Geliştiren: " .. Feat.AUTHOR .. "  (github.com/" .. Feat.AUTHOR .. ")",
      L"GitHub: " .. Feat.SITE:gsub("^https?://", ""),
    } },
  }
end

local function helpText()
  local out = {}
  for _, section in ipairs(Feat.helpSections()) do
    out[#out + 1] = "|cffffd200" .. section[1] .. "|r"
    for _, line in ipairs(section[2]) do
      out[#out + 1] = "  - " .. line
    end
    out[#out + 1] = " "
  end
  return table.concat(out, "\n")
end

local function createHelpWindow()
  local f = Feat.panel("ClaudeChatHelp", 540, 460, "helpPos", { "CENTER", "CENTER", 0, 20 })
  f.title:SetText(L"Yardım  |cff8a8a8a" .. TITLE .. " " .. VERSION .. "|r")
  f:SetToplevel(true)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(340, 260, 1000, 900)
  elseif f.SetMinResize then
    f:SetMinResize(340, 260)
  end
  local size = DB.helpSize
  if size then
    f:SetSize(size[1], size[2])
  end
  local band = f:CreateTexture(nil, "BORDER")
  band:SetPoint("TOPLEFT", 1, -1)
  band:SetPoint("TOPRIGHT", -1, -1)
  band:SetHeight(31)
  band:SetColorTexture(1, 1, 1, 0.035)

  local scroll = CreateFrame("ScrollFrame", nil, f)
  scroll:SetPoint("TOPLEFT", 14, -42)
  scroll:SetPoint("BOTTOMRIGHT", -14, 22)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(10, 10)
  scroll:SetScrollChild(content)
  local text = content:CreateFontString(nil, "OVERLAY")
  text:SetFontObject(buttonFontHighlight)
  text:SetTextColor(0.88, 0.88, 0.88)
  text:SetJustifyH("LEFT")
  text:SetJustifyV("TOP")
  text:SetPoint("TOPLEFT")
  if text.SetSpacing then
    text:SetSpacing(3)
  end
  f.text, f.scroll, f.content = text, scroll, content
  local function layout()
    local width = scroll:GetWidth() or 0
    if width < 50 then
      return
    end
    text:SetWidth(width - 6)
    text:SetText(f.source and f.source() or helpText())
    content:SetSize(width, (text:GetStringHeight() or 0) + 8)
  end
  scroll:SetScript("OnSizeChanged", layout)
  Feat.scrollBar(scroll, 40)
  local hint = f:CreateFontString(nil, "OVERLAY")
  hint:SetFontObject(buttonFontHighlight)
  hint:SetTextColor(0.55, 0.55, 0.55)
  hint:SetPoint("BOTTOMLEFT", 14, 7)
  hint:SetText(L"Fare tekeriyle kaydır. Esc kapatır.")
  local github = makeButton(f, L"GitHub'ı kopyala", 120, function()
    Feat.copy({ t = Feat.SITE }, L"GitHub adresi seçili: Ctrl+C ile kopyala, Esc kapatır")
  end)
  github:SetPoint("BOTTOMRIGHT", -22, 6)

  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -3, 3)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    f:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    local p, _, rel, x, y = f:GetPoint(1)
    DB.helpPos = { p, rel, x, y }
    DB.helpSize = { math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5) }
  end)
  f:SetScript("OnShow", function()
    layout()
    scroll:SetVerticalScroll(0)
    if Feat.helpButton then
      Feat.helpButton:LockHighlight()
    end
  end)
  f:SetScript("OnHide", function()
    if Feat.helpButton then
      Feat.helpButton:UnlockHighlight()
    end
  end)
  return f
end

function Feat.helpWindow()
  local f = Feat.helpFrame
  if not f then
    f = createHelpWindow()
    Feat.helpFrame = f
    f:Hide()
  end
  return f
end

-- Aynı pencerede başka bir metin (ör. /ai test sonucu): başlık ve metin verilir; Yardım
-- açılınca pencere yeniden yardıma döner. Dönüş: true (gösterildi).
function Feat.showReport(title, body)
  local f = Feat.helpWindow()
  f.source = function()
    return body
  end
  f.title:SetText(title)
  f:Hide()
  f:Show()
  f:Raise()
  return true
end

-- show: true her zaman açar; yoksa açıkken kapatır.
function Feat.openHelp(show)
  local f = Feat.helpWindow()
  if f.source then -- rapordan yardıma dön
    f.source = nil
    f.title:SetText(L"Yardım  |cff8a8a8a" .. TITLE .. " " .. VERSION .. "|r")
    f:Hide()
  end
  if f:IsShown() and not show then
    f:Hide()
  else
    f:Show()
    f:Raise()
  end
end

-- Yazma kutuları: oyunun dokulu kutusu yerine düz zemin, odaklanınca turuncu kenar.
function Feat.flatInput(edit)
  local name = edit:GetName()
  for _, key in ipairs({ "Left", "Middle", "Right", "Mid" }) do
    local region = edit[key]
    if type(region) ~= "table" then
      region = name and _G[name .. key]
    end
    if type(region) == "table" and region.Hide then
      region:Hide()
    end
  end
  local bg = flatBox(edit:GetParent(), 10, 10)
  bg:SetPoint("TOPLEFT", edit, "TOPLEFT", -6, 2)
  bg:SetPoint("BOTTOMRIGHT", edit, "BOTTOMRIGHT", 2, -2)
  bg:SetFrameLevel(math.max(0, edit:GetFrameLevel() - 1))
  if bg.SetBackdropColor then
    bg:SetBackdropColor(0.03, 0.03, 0.04, 0.9)
  end
  bg:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  edit:HookScript("OnEditFocusGained", function()
    bg:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.9)
  end)
  edit:HookScript("OnEditFocusLost", function()
    bg:SetBackdropBorderColor(0.3, 0.3, 0.34, 1)
  end)
  edit:HookScript("OnShow", function()
    bg:Show()
  end)
  edit:HookScript("OnHide", function()
    bg:Hide()
  end)
  bg:SetShown(edit:IsShown())
  return bg
end

-- Sohbet listesi --------------------------------------------------------

function Feat.narrow()
  return DB.autoSidebar ~= false and frame:GetWidth() < NARROW_W
end

-- DB.sidebar oyuncunun tercihi; dar pencerede liste ancak Sohbetler'e basılınca
-- (sideOverride) görünür, pencere genişleyince yine tercihe döner.
function Feat.sideShown()
  return (DB.sidebar and (Feat.sideOverride or not Feat.narrow())) and true or false
end

function Feat.applySidebar(force)
  local shown = Feat.sideShown()
  if shown == Feat.sideApplied and not force then
    return
  end
  Feat.sideApplied = shown
  local bottom = Feat.atBottom()
  main:ClearAllPoints()
  main:SetPoint("BOTTOMRIGHT", -10, 10)
  if shown then
    side:Show()
    main:SetPoint("TOPLEFT", side, "TOPRIGHT", 8, 0)
    chatsButton:LockHighlight()
    refreshList()
  else
    side:Hide()
    main:SetPoint("TOPLEFT", 10, -36)
    chatsButton:UnlockHighlight()
  end
  Feat.follow(bottom)
end

function Feat.toggleSidebar()
  if Feat.sideShown() then
    if Feat.narrow() then
      Feat.sideOverride = nil
    else
      DB.sidebar = false
    end
  else
    DB.sidebar = true
    Feat.sideOverride = Feat.narrow() or nil
  end
  Feat.applySidebar()
end

function Feat.windowResized()
  if not main then
    return
  end
  if not Feat.narrow() then
    Feat.sideOverride = nil
  end
  Feat.applySidebar()
end

-- Küçültme şeridi --------------------------------------------------------

function Feat.minimize()
  Feat.minimizing = true
  frame:Hide()
  Feat.minimizing = nil
end

-- Pencere kapanınca: küçült düğmesi ya da "kapatınca kısa yol kalsın" açıksa şerit kalır.
-- Arayüz gizlenince (Alt+Z) pencere yerinde kalır; açılışta önceki durum geri gelir.
function Feat.windowHidden(self)
  if self:IsShown() then
    return -- yalnız üst çerçeve gizlendi
  end
  if not Feat.restoring then
    DB.minimized = (Feat.minimizing or DB.closeToMini) and true or nil
  end
  Feat.updateMini()
end

local function placeMini(m)
  m:ClearAllPoints()
  local pos = DB.miniPos
  local left, top = frame:GetLeft(), frame:GetTop()
  if pos then
    m:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  elseif left and top then
    m:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top) -- pencerenin başlığının yerinde
  else
    m:SetPoint("TOP", UIParent, "TOP", 0, -120)
  end
end

local function miniHint(m)
  local hint = Feat.hint
  if not hint then
    return
  end
  local appText = APP_TEXT[K:AppState()]
  hint.text:SetText(
    "|cffffb88c" .. TITLE .. "|r\n"
      .. L"Tık: pencereyi aç\n"
      .. L"Sağ tık: aç ve yazmaya başla\n"
      .. L"Sürükle: şeridi taşı\n"
      .. (offers[1] and DB.offers ~= false and (L"|cffffd100Öneri: " .. offers[1].text .. "|r\n") or "")
      .. ((appText and appText[1] ~= "") and (appText[1] .. "\n") or "")
      .. "|cffaaaaaa" .. (status:GetText() or "") .. "|r"
  )
  hint:SetSize(250, hint.text:GetStringHeight() + 20)
  hint:ClearAllPoints()
  hint:SetPoint("BOTTOMLEFT", m, "TOPLEFT", 0, 4)
  hint:Show()
end

local function createMini()
  local m = CreateFrame("Button", "ClaudeChatMini", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  m:SetSize(110, 24)
  m:SetFrameStrata("MEDIUM")
  m:SetClampedToScreen(true)
  m:SetMovable(true)
  m:EnableMouse(true)
  m:RegisterForDrag("LeftButton")
  m:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  makeBackdrop(m, 0.92)
  local hl = m:CreateTexture(nil, "HIGHLIGHT")
  hl:SetPoint("TOPLEFT", 1, -1)
  hl:SetPoint("BOTTOMRIGHT", -1, 1)
  hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.22)
  local icon = m:CreateTexture(nil, "ARTWORK")
  icon:SetSize(16, 16)
  icon:SetPoint("LEFT", 5, 0)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  m.dot = m:CreateTexture(nil, "OVERLAY")
  m.dot:SetSize(7, 7)
  m.dot:SetPoint("RIGHT", -8, 0)
  m.text = m:CreateFontString(nil, "OVERLAY")
  m.text:SetFontObject(buttonFontHighlight)
  m.text:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  m.text:SetJustifyH("LEFT")
  m.text:SetWordWrap(false)
  m:SetScript("OnClick", function(_, mouse)
    if Feat.hint then
      Feat.hint:Hide()
    end
    frame:Show()
    if mouse == "RightButton" then
      input:SetFocus()
    end
  end)
  m:SetScript("OnDragStart", function(self)
    if Feat.hint then
      Feat.hint:Hide()
    end
    self:StartMoving()
  end)
  m:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false)
    local p, _, rel, x, y = self:GetPoint(1)
    DB.miniPos = { p, rel, x, y }
  end)
  m:SetScript("OnEnter", miniHint)
  m:SetScript("OnLeave", function()
    if Feat.hint then
      Feat.hint:Hide()
    end
  end)
  m:Hide()
  return m
end

-- Şeridin yazısı ve noktası: yeni cevap (sarı), Claude düşünüyor (mavi), öneri
-- (sarı), uygulama kapalı ya da sorunlu (kırmızı/turuncu), hazır (yeşil).
function Feat.updateMini()
  local m = Feat.mini
  if not (DB.minimized and frame and not frame:IsShown()) then
    if m then
      m:Hide()
    end
    return
  end
  if not m then
    m = createMini()
    Feat.mini = m
  end
  local appState = K:AppState()
  local text, r, g, b = TITLE, 0.45, 0.9, 0.45
  if Feat.miniNew then
    text, r, g, b = TITLE .. L"  |cffffd200Yeni cevap|r", 1, 0.82, 0
  elseif hasPending() then
    text, r, g, b = TITLE .. L"  |cff8cc8ffdüşünüyor...|r", 0.55, 0.8, 1
  elseif offers[1] and DB.offers ~= false then
    text, r, g, b = TITLE .. L"  |cffffd200Öneri var|r", 1, 0.82, 0
  elseif appState ~= "ready" and appState ~= "checking" and APP_TEXT[appState] then
    local t = APP_TEXT[appState]
    r, g, b = t[2], t[3], t[4]
  end
  m.text:SetText(text)
  m.dot:SetColorTexture(r, g, b, 1)
  m:SetWidth(math.max(92, math.floor(m.text:GetStringWidth() + 48)))
  if not m:IsShown() then
    placeMini(m)
    m:Show()
  end
end

end -- ayarlar penceresi ve küçültme şeridi

---------------------------------------------------------------------------
-- Yıldızlılar: cevabı yıldızla, etiketle, sonra geri dönüp bak
--
-- Yıldızlanan cevap sorusuyla birlikte DB.starred'a kopyalanır: sohbet geçmişi
-- 200 satırda budanır, sohbet silinebilir; yıldızlılar kalır. entry.n ile bağlı.
---------------------------------------------------------------------------

do

local MAX_STARRED = 300
local ROW = 36 -- listede bir yıldızlı
local GOLD = "|cffffd200"

function Feat.starIndex(n)
  for i, s in ipairs(DB.starred or {}) do
    if s.n == n then
      return i
    end
  end
end

-- Cevabın sorusu: geçmişte cevaptan önceki ilk oyuncu satırı.
local function questionOf(session, entry)
  local h = session and session.history or {}
  for i = #h, 1, -1 do
    if h[i] == entry then
      for j = i - 1, 1, -1 do
        if h[j].k == "you" then
          return h[j].t
        elseif h[j].k == "claude" then
          return nil
        end
      end
    end
  end
end

function Feat.tagText(tags)
  return (tags and #tags > 0) and table.concat(tags, ", ") or ""
end

-- "farm, makro; #zindan" -> { "farm", "makro", "zindan" } (en fazla 6, tekrar yok)
function Feat.parseTags(text)
  local tags, seen = {}, {}
  for part in tostring(text or ""):gmatch("[^,;#]+") do
    local tag = strtrim(part)
    if #tag > 24 then
      tag = utf8sub(tag, 20):gsub("%.%.%.$", "")
    end
    if tag ~= "" and not seen[tag:lower()] and #tags < 6 then
      seen[tag:lower()] = true
      tags[#tags + 1] = tag
    end
  end
  return tags
end

-- on: true yıldızlar, false kaldırır, nil değiştirir.
function Feat.star(entry, session, on)
  DB.starred = DB.starred or {}
  local i = Feat.starIndex(entry.n)
  if on == nil then
    on = not i
  end
  if on and not i then
    table.insert(DB.starred, 1, {
      n = entry.n, sid = session and session.id, sname = session and session.name or "?",
      q = questionOf(session, entry), t = entry.t, at = time(), tags = {},
    })
    while #DB.starred > MAX_STARRED do
      table.remove(DB.starred)
    end
    display("sys", GOLD .. L"Yıldızlandı.|r Hepsi Yıldızlılar penceresinde (soldaki düğme ya da /ai yildiz). "
      .. actionLink("tag", entry.n, 0, L"Etiketle"))
  elseif not on and i then
    table.remove(DB.starred, i)
    display("sys", L"Yıldız kaldırıldı.")
  end
  Feat.starredRefresh()
end

-- Etiket kutusu: Enter kaydeder (yıldızlı değilse yıldızlar), Esc vazgeçer.
function Feat.editTags(entry, session)
  local f = Feat.tagFrame
  if not f then
    f = Feat.panel("ClaudeChatTags", 380, 104, "tagPos", { "CENTER", "CENTER", 0, 140 })
    Feat.tagFrame = f
    f.title:SetText(L"Etiketler")
    local edit = CreateFrame("EditBox", "ClaudeChatTagEdit", f, "InputBoxTemplate")
    edit:SetPoint("TOPLEFT", 20, -40)
    edit:SetPoint("TOPRIGHT", -16, -40)
    edit:SetHeight(20)
    edit:SetAutoFocus(false)
    edit:SetFontObject(chatFont)
    edit:SetScript("OnEnterPressed", function(self)
      local i = Feat.starIndex(f.entry.n)
      if not i then
        Feat.star(f.entry, f.session, true)
        i = Feat.starIndex(f.entry.n)
      end
      if i then
        DB.starred[i].tags = Feat.parseTags(self:GetText())
        local text = Feat.tagText(DB.starred[i].tags)
        display("sys", text ~= "" and (GOLD .. L"Etiketler:|r " .. text) or L"Etiketler kaldırıldı.")
      end
      self:ClearFocus()
      f:Hide()
      Feat.starredRefresh()
    end)
    edit:SetScript("OnEscapePressed", function(self)
      self:ClearFocus()
      f:Hide()
    end)
    Feat.flatInput(edit)
    local hint = f:CreateFontString(nil, "OVERLAY")
    hint:SetFontObject(buttonFontHighlight)
    hint:SetTextColor(0.55, 0.55, 0.55)
    hint:SetPoint("TOPLEFT", edit, "BOTTOMLEFT", -4, -8)
    hint:SetText(L"Virgülle ayır: farm, makro, zindan. Enter kaydeder, Esc vazgeçer.")
    f.edit = edit
  end
  f.entry, f.session = entry, session
  local i = Feat.starIndex(entry.n)
  f.edit:SetText(i and Feat.tagText(DB.starred[i].tags) or "")
  f:Show()
  f:Raise()
  f.edit:SetFocus()
  f.edit:HighlightText()
end

-- Pencere ----------------------------------------------------------------

local function matches(s, filter, tag)
  if tag then
    local found = false
    for _, t in ipairs(s.tags or {}) do
      if t:lower() == tag:lower() then
        found = true
      end
    end
    if not found then
      return false
    end
  end
  if filter == "" then
    return true
  end
  local hay = ((s.q or "") .. " " .. (s.t or "") .. " " .. (s.sname or "") .. " " .. Feat.tagText(s.tags)):lower()
  return hay:find(filter, 1, true) ~= nil
end

local function firstLine(text, max)
  local line = tostring(text or ""):match("[^\r\n]+") or ""
  return utf8sub(line, max)
end

local function showDetail(f)
  local s = f.selected
  local has = s ~= nil
  for _, b in ipairs(f.actions) do
    b:SetShown(has)
  end
  if not s then
    f.detail:SetText(#(DB.starred or {}) == 0
      and L"Henüz yıldızlı yok. Bir cevabın altındaki Yıldızla bağlantısına tıkla; Etiketle ile etiket ver."
      or L"Listeden birini seç.")
  else
    local tags = Feat.tagText(s.tags)
    f.detail:SetText(GOLD .. date("%d.%m.%Y %H:%M", s.at or 0) .. "|r  |cff8a8a8a" .. (s.sname or "")
      .. (tags ~= "" and ("  -  " .. tags) or "") .. "|r\n\n"
      .. (s.q and (L"|cff8cc8ffSoru:|r " .. s.q .. "\n\n") or "")
      .. L"|cffffb88cCevap:|r " .. tostring(s.t or ""))
  end
  local width = f.detailScroll:GetWidth() or 0
  if width > 20 then
    f.detail:SetWidth(width - 6)
  end
  f.detailChild:SetSize(math.max(1, width), (f.detail:GetStringHeight() or 0) + 8)
  f.detailScroll:SetVerticalScroll(0)
end

local function getRow(f, i)
  local row = f.rows[i]
  if row then
    return row
  end
  row = CreateFrame("Button", nil, f.list)
  row:SetHeight(ROW)
  local sel = row:CreateTexture(nil, "BACKGROUND")
  sel:SetAllPoints()
  sel:SetColorTexture(0.85, 0.47, 0.34, 0.2)
  row.sel = sel
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.06)
  row.top = row:CreateFontString(nil, "OVERLAY")
  row.top:SetFontObject(buttonFont)
  row.top:SetPoint("TOPLEFT", 6, -4)
  row.top:SetPoint("RIGHT", -6, 0)
  row.top:SetJustifyH("LEFT")
  row.top:SetWordWrap(false)
  row.sub = row:CreateFontString(nil, "OVERLAY")
  row.sub:SetFontObject(buttonFontHighlight)
  row.sub:SetTextColor(0.75, 0.75, 0.75)
  row.sub:SetPoint("TOPLEFT", row.top, "BOTTOMLEFT", 0, -3)
  row.sub:SetPoint("RIGHT", -6, 0)
  row.sub:SetJustifyH("LEFT")
  row.sub:SetWordWrap(false)
  row:SetScript("OnClick", function(self)
    f.selected = self.item
    Feat.starredRefresh()
  end)
  f.rows[i] = row
  return row
end

function Feat.starredRefresh()
  local f = Feat.starredFrame
  if not f or not f:IsShown() then
    return
  end
  local filter = strtrim(f.search:GetText() or ""):lower()
  local shown = {}
  for _, s in ipairs(DB.starred or {}) do
    if matches(s, filter, f.tag) then
      shown[#shown + 1] = s
    end
  end
  local stillThere = false
  for _, s in ipairs(shown) do
    if s == f.selected then
      stillThere = true
    end
  end
  if not stillThere then
    f.selected = shown[1]
  end
  local width = f.listScroll:GetWidth() or 0
  for i, s in ipairs(shown) do
    local row = getRow(f, i)
    row.item = s
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
    row:SetWidth(math.max(50, width))
    local tags = Feat.tagText(s.tags)
    row.top:SetText(date("%d.%m %H:%M", s.at or 0) .. "  |cffbbbbbb" .. (s.sname or "") .. "|r"
      .. (tags ~= "" and ("  |cff8cc8ff" .. tags .. "|r") or ""))
    row.sub:SetText(firstLine(s.q or s.t, 90))
    row.sel:SetShown(s == f.selected)
    row:Show()
  end
  for i = #shown + 1, #f.rows do
    f.rows[i]:Hide()
  end
  f.list:SetSize(math.max(50, width), math.max(1, #shown * ROW))
  f.count:SetText(#shown .. " / " .. #(DB.starred or {}))
  f.tagButton:SetText(f.tag and (L"Etiket: " .. utf8sub(f.tag, 12)) or L"Etiket: hepsi")
  showDetail(f)
end

local function tagMenu(f)
  local counts, order = {}, {}
  for _, s in ipairs(DB.starred or {}) do
    for _, t in ipairs(s.tags or {}) do
      local key = t:lower()
      if not counts[key] then
        counts[key] = { name = t, n = 0 }
        order[#order + 1] = key
      end
      counts[key].n = counts[key].n + 1
    end
  end
  table.sort(order)
  local items = { { text = L"Hepsi", onClick = function()
    f.tag = nil
    Feat.starredRefresh()
  end } }
  for _, key in ipairs(order) do
    local c = counts[key]
    items[#items + 1] = { text = c.name .. "  |cff8a8a8a(" .. c.n .. ")|r", onClick = function()
      f.tag = c.name
      Feat.starredRefresh()
    end }
  end
  if #order == 0 then
    items[#items + 1] = { text = L"  (henüz etiket yok)", color = { 0.6, 0.6, 0.6 } }
  end
  openMenu(f.tagButton, items)
end

local function scrollable(parent)
  local scroll = CreateFrame("ScrollFrame", nil, parent)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(10, 10)
  scroll:SetScrollChild(child)
  Feat.scrollBar(scroll, ROW)
  return scroll, child
end

local function createStarredWindow()
  local f = Feat.panel("ClaudeChatStarred", 600, 480, "starredPos", { "CENTER", "CENTER", 40, 10 })
  f.title:SetText(L"Yıldızlılar")
  f:SetToplevel(true)
  f:SetResizable(true)
  if f.SetResizeBounds then
    f:SetResizeBounds(380, 320, 1100, 900)
  elseif f.SetMinResize then
    f:SetMinResize(380, 320)
  end
  if DB.starredSize then
    f:SetSize(DB.starredSize[1], DB.starredSize[2])
  end
  local band = f:CreateTexture(nil, "BORDER")
  band:SetPoint("TOPLEFT", 1, -1)
  band:SetPoint("TOPRIGHT", -1, -1)
  band:SetHeight(31)
  band:SetColorTexture(1, 1, 1, 0.035)
  f.rows, f.actions = {}, {}

  -- Üstte: arama ve etiket süzgeci
  local search = CreateFrame("EditBox", "ClaudeChatStarSearch", f, "InputBoxTemplate")
  search:SetPoint("TOPLEFT", 20, -42)
  search:SetHeight(20)
  search:SetAutoFocus(false)
  search:SetFontObject(chatFont)
  search:SetScript("OnTextChanged", function()
    Feat.starredRefresh()
  end)
  search:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  search:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
  end)
  Feat.flatInput(search)
  f.search = search
  local searchHint = f:CreateFontString(nil, "OVERLAY")
  searchHint:SetFontObject(buttonFontHighlight)
  searchHint:SetTextColor(0.45, 0.45, 0.45)
  searchHint:SetPoint("LEFT", search, "LEFT", 2, 0)
  searchHint:SetText(L"Ara: kelime, sohbet ya da etiket")
  search:HookScript("OnTextChanged", function(self)
    searchHint:SetShown((self:GetText() or "") == "")
  end)
  f.tagButton = makeButton(f, L"Etiket: hepsi", 130, function()
    tagMenu(f)
  end)
  f.tagButton:SetPoint("TOPRIGHT", -14, -42)
  f.count = f:CreateFontString(nil, "OVERLAY")
  f.count:SetFontObject(buttonFontHighlight)
  f.count:SetTextColor(0.55, 0.55, 0.55)
  f.count:SetPoint("RIGHT", f.tagButton, "LEFT", -8, 0)
  search:SetPoint("RIGHT", f.count, "LEFT", -12, 0)

  -- Orta: liste; altında seçilenin tamamı
  f.listScroll, f.list = scrollable(f)
  f.listScroll:SetPoint("TOPLEFT", 14, -70)
  f.listScroll:SetPoint("RIGHT", -14, 0)
  local sep = f:CreateTexture(nil, "BORDER")
  sep:SetHeight(1)
  sep:SetColorTexture(0.85, 0.47, 0.34, 0.35)
  sep:SetPoint("TOPLEFT", f.listScroll, "BOTTOMLEFT", 0, -4)
  sep:SetPoint("RIGHT", -14, 0)
  f.detailScroll, f.detailChild = scrollable(f)
  f.detailScroll:SetPoint("TOPLEFT", sep, "BOTTOMLEFT", 0, -6)
  f.detailScroll:SetPoint("BOTTOMRIGHT", -14, 36)
  f.detail = f.detailChild:CreateFontString(nil, "OVERLAY")
  f.detail:SetFontObject(chatFont)
  f.detail:SetJustifyH("LEFT")
  f.detail:SetJustifyV("TOP")
  f.detail:SetPoint("TOPLEFT")
  f.detail:SetTextColor(0.9, 0.9, 0.9)

  -- Altta: seçilen için işler
  local function selectedEntry()
    local s = f.selected
    local entry, session = findEntry(s and s.n or -1)
    return s, entry, session
  end
  local go = makeButton(f, L"Sohbete git", 96, function()
    local s, _, session = selectedEntry()
    local target = session and session.id or s.sid
    local exists = false
    for _, x in ipairs(DB.sessions) do
      if x.id == target then
        exists = true
      end
    end
    if exists then
      frame:Show()
      selectSession(target)
    else
      display("sys", L"Bu yıldızlının sohbeti silinmiş; cevap Yıldızlılar'da saklı.")
    end
  end)
  go:SetPoint("BOTTOMLEFT", 14, 10)
  local tag = makeButton(f, L"Etiketle", 74, function()
    local s, entry, session = selectedEntry()
    Feat.editTags(entry or { n = s.n, t = s.t }, session)
  end)
  tag:SetPoint("LEFT", go, "RIGHT", 6, 0)
  local copy = makeButton(f, L"Kopyala", 70, function()
    local s = f.selected
    Feat.copy({ t = (s.q and (L"Soru: " .. s.q .. "\n\n") or "") .. L"Cevap: " .. tostring(s.t or "") })
  end)
  copy:SetPoint("LEFT", tag, "RIGHT", 6, 0)
  local unstar = makeButton(f, L"Yıldızı kaldır", 104, function()
    local i = Feat.starIndex(f.selected.n)
    if i then
      table.remove(DB.starred, i)
    end
    f.selected = nil
    Feat.starredRefresh()
  end)
  unstar:SetPoint("LEFT", copy, "RIGHT", 6, 0)
  f.actions = { go, tag, copy, unstar }

  -- Liste üst yarı, ayrıntı alt yarı; pencereyle büyür.
  local function layout()
    local h = f:GetHeight() or 0
    f.listScroll:SetHeight(math.max(ROW * 2, math.floor((h - 120) * 0.45)))
    Feat.starredRefresh()
  end
  f:SetScript("OnSizeChanged", layout)

  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -3, 3)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    f:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    local p, _, rel, x, y = f:GetPoint(1)
    DB.starredPos = { p, rel, x, y }
    DB.starredSize = { math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5) }
  end)
  f:SetScript("OnShow", function()
    layout()
    if Feat.starButton then
      Feat.starButton:LockHighlight()
    end
  end)
  f:SetScript("OnHide", function()
    if Feat.starButton then
      Feat.starButton:UnlockHighlight()
    end
  end)
  return f
end

-- /ai kısa ve genel: başka bir addon da tanımlamışsa oyun ikisinden birini seçer,
-- hangisi olduğu belli olmaz. Oyuna girişte bakılır, çakışma varsa bir kez söylenir.
function Feat.slashConflict()
  for name in pairs(SlashCmdList) do
    if name ~= "CLAUDECHAT" then
      for i = 1, 20 do
        local cmd = _G["SLASH_" .. name .. i]
        if type(cmd) ~= "string" then
          break
        end
        if cmd:lower() == "/ai" then
          return name
        end
      end
    end
  end
end

-- show: true her zaman açar; yoksa açıkken kapatır.
function Feat.openStarred(show)
  local f = Feat.starredFrame
  if not f then
    f = createStarredWindow()
    Feat.starredFrame = f
    f:Hide()
  end
  if f:IsShown() and not show then
    f:Hide()
  else
    f:Show()
    f:Raise()
  end
end

end -- yıldızlılar bloğu


---------------------------------------------------------------------------
-- Pencere
---------------------------------------------------------------------------

local function savePosition()
  local point, _, relPoint, x, y = frame:GetPoint(1)
  DB.pos = { point, relPoint, x, y }
  DB.width, DB.height = frame:GetWidth(), frame:GetHeight()
end

-- Pencere birkaç parçada kurulur: Lua 5.1'de bir fonksiyon en fazla 60 dış
-- değişken (upvalue) kullanabilir; tek parça kurulum bu sınırı aşıyordu.
local function createWindow()
  frame = CreateFrame("Frame", "ClaudeChatFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  frame:SetSize(DB.width or DEFAULT_W, DB.height or DEFAULT_H)
  if DB.pos then
    frame:SetPoint(DB.pos[1], UIParent, DB.pos[2], DB.pos[3], DB.pos[4])
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  end
  frame:SetFrameStrata("MEDIUM")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:SetResizable(true)
  if frame.SetResizeBounds then
    frame:SetResizeBounds(MIN_W, MIN_H, 1400, 1000)
  elseif frame.SetMinResize then
    frame:SetMinResize(MIN_W, MIN_H)
  end
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false)
    savePosition()
  end)
  frame:SetScript("OnShow", function()
    DB.shown = true
    DB.minimized, Feat.miniNew = nil, nil -- küçültme şeridi kalkar
    Feat.updateMini()
    currentSession().unread = nil
    refreshList()
    updateOfferBar() -- minimap'teki öneri noktası söner
    K:CheckApp(updateAppLabel)
    Feat.stick() -- pencere kapalıyken gelen cevaplar boş görünmesin
  end)
  frame:SetScript("OnHide", function(self)
    if menu then
      menu:Hide()
    end
    if not self:IsShown() then -- Alt+Z'de pencere açık sayılır
      DB.shown = false
    end
    Feat.windowHidden(self)
  end)
  -- Dar pencerede sohbet listesi kendiliğinden kapanır (Feat.applySidebar).
  frame:SetScript("OnSizeChanged", function()
    Feat.windowResized()
  end)
  makeBackdrop(frame, 0.9)
  -- Başlık şeridi: biraz açık zemin, altında ince turuncu çizgi
  local band = frame:CreateTexture(nil, "BORDER")
  band:SetPoint("TOPLEFT", 1, -1)
  band:SetPoint("TOPRIGHT", -1, -1)
  band:SetHeight(29)
  band:SetColorTexture(1, 1, 1, 0.04)
  local line = frame:CreateTexture(nil, "BORDER")
  line:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, 0)
  line:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT", 0, 0)
  line:SetHeight(1)
  line:SetColorTexture(0.85, 0.47, 0.34, 0.45)
  tinsert(UISpecialFrames, "ClaudeChatFrame") -- Escape pencereyi kapatır
end

-- Üst çubuk: başlık, uygulama durumu, Sohbetler, Ayarlar, küçült, kapat
local function createTopBar()
  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(16, 16)
  icon:SetPoint("TOPLEFT", 9, -7)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  title:SetText(TITLE)

  local close = makeButton(frame, "x", 22, function()
    frame:Hide()
  end)
  close:SetPoint("TOPRIGHT", -5, -5)
  -- Küçült: pencere ekranda küçük bir şeride döner, tıklayınca geri açılır.
  local mini = makeButton(frame, "", 22, function()
    Feat.minimize()
  end)
  mini:SetPoint("RIGHT", close, "LEFT", -3, 0)
  local bar = mini:CreateTexture(nil, "OVERLAY")
  bar:SetSize(9, 2)
  bar:SetPoint("CENTER", 0, -3)
  bar:SetColorTexture(1, 0.82, 0, 1)

  -- Yardım: ayrı pencerede, sohbete yazılmaz.
  Feat.helpButton = makeButton(frame, "?", 22, function()
    Feat.openHelp()
  end)
  Feat.helpButton:SetPoint("RIGHT", mini, "LEFT", -3, 0)

  settingsButton = makeButton(frame, L"Ayarlar", 72, function()
    Feat.openSettings()
  end)
  settingsButton:SetPoint("RIGHT", Feat.helpButton, "LEFT", -6, 0)

  chatsButton = makeButton(frame, L"Sohbetler", 82, function()
    Feat.toggleSidebar()
  end)
  chatsButton:SetPoint("RIGHT", settingsButton, "LEFT", -4, 0)

  appLabel = frame:CreateFontString(nil, "OVERLAY")
  appLabel:SetFontObject(chatFont)
  appLabel:SetPoint("LEFT", title, "RIGHT", 10, 0)
  appLabel:SetPoint("RIGHT", chatsButton, "LEFT", -8, 0)
  appLabel:SetJustifyH("LEFT")
  appLabel:SetWordWrap(false)
end

-- Sol: sohbet listesi
local function createSidebar()
  side = CreateFrame("Frame", nil, frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
  side:SetPoint("TOPLEFT", 10, -36)
  side:SetPoint("BOTTOMLEFT", 10, 10)
  side:SetWidth(SIDEBAR_W)
  makeBackdrop(side, 0.35)
  if side.SetBackdropBorderColor then
    side:SetBackdropBorderColor(0.45, 0.45, 0.45, 0.8)
  end

  local newButton = makeButton(side, L"+ Yeni sohbet", SIDEBAR_W - 16, function()
    openNewSession()
    input:SetFocus()
  end)
  newButton:SetPoint("TOP", 0, -8)
  -- Yıldızlanan cevaplar: aranır, etikete göre süzülür.
  Feat.starButton = makeButton(side, L"Yıldızlılar", SIDEBAR_W - 16, function()
    Feat.openStarred()
  end)
  Feat.starButton:SetPoint("TOP", newButton, "BOTTOM", 0, -4)

  -- Şablonsuz kaydırma: fare tekeri ve ince çubuk. (Hazır kaydırma şablonları sürümler arasında değişiyor.)
  local scroll = CreateFrame("ScrollFrame", nil, side)
  scroll:SetPoint("TOPLEFT", 6, -58)
  scroll:SetPoint("BOTTOMRIGHT", -10, 8)
  list = CreateFrame("Frame", nil, scroll)
  list:SetSize(SIDEBAR_W - 16, 10)
  scroll:SetScrollChild(list)
  Feat.scrollBar(scroll, ROW_H)
end

-- Sağ: seçili sohbetin başlığı (tıklayınca adı değişir)
local function createChatHeader()
  main = CreateFrame("Frame", nil, frame)
  main:SetPoint("BOTTOMRIGHT", -10, 10)

  titleButton = CreateFrame("Button", nil, main)
  titleButton:SetPoint("TOPLEFT", 0, 0)
  titleButton:SetPoint("TOPRIGHT", 0, 0)
  titleButton:SetHeight(24)
  local titleHl = titleButton:CreateTexture(nil, "HIGHLIGHT")
  titleHl:SetAllPoints()
  titleHl:SetColorTexture(1, 1, 1, 0.06)
  chatTitle = titleButton:CreateFontString(nil, "OVERLAY")
  chatTitle:SetFontObject(titleFont)
  chatTitle:SetPoint("LEFT", 4, 0)
  chatTitle:SetPoint("RIGHT", -122, 0)
  chatTitle:SetJustifyH("LEFT")
  chatTitle:SetWordWrap(false)

  -- Başlığın sağında: bu sohbetin hafızası (gerçek Claude oturumu) açık mı
  memButton = makeButton(main, "", 112, function(_, mouse)
    if mouse == "RightButton" then
      Side.openOnPC() -- sağ tık: bu sohbetin Claude oturumunu bilgisayarda aç
    else
      toggleMemory()
    end
  end)
  memButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  memButton:SetPoint("RIGHT", titleButton, "RIGHT", -2, 0)
  memButton:SetFrameLevel(titleButton:GetFrameLevel() + 2)
  memButton:SetScript("OnEnter", function(self)
    local hint = Feat.hint
    if not hint then
      return
    end
    hint.text:SetText(Feat.memHint())
    hint:SetSize(250, hint.text:GetStringHeight() + 20)
    hint:ClearAllPoints()
    hint:SetPoint("TOPRIGHT", self, "BOTTOMRIGHT", 0, -2)
    hint:Show()
  end)
  memButton:SetScript("OnLeave", function()
    if Feat.hint then
      Feat.hint:Hide()
    end
  end)

  renameBox = CreateFrame("EditBox", "ClaudeChatRename", main, "InputBoxTemplate")
  renameBox:SetPoint("TOPLEFT", 8, -2)
  renameBox:SetPoint("TOPRIGHT", -120, -2)
  renameBox:SetHeight(20)
  renameBox:SetAutoFocus(false)
  renameBox:SetFontObject(chatFont)
  renameBox:Hide()
  local function endRename()
    renameBox:Hide()
    titleButton:Show()
  end
  renameBox:SetScript("OnEnterPressed", function(self)
    local name = clean(self:GetText())
    if name ~= "" then
      local session = currentSession()
      session.name = utf8sub(name, 40)
      chatTitle:SetText(session.name)
      refreshList()
    end
    self:ClearFocus()
  end)
  renameBox:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  renameBox:SetScript("OnEditFocusLost", endRename)
  Feat.flatInput(renameBox) -- odak kancaları SetScript'lerden sonra
  titleButton:SetScript("OnClick", function()
    titleButton:Hide()
    renameBox:SetText(currentSession().name)
    renameBox:Show()
    renameBox:SetFocus()
    renameBox:HighlightText()
  end)
end

-- Alt çubuklar: durum satırı, araç çubuğu, akıllı öneri şeridi
-- Durum satırı (ipuçları burada) sabit yükseklikte: dar pencerede iki, genişte bir satır;
-- sığmayan yazı kesilir. Yazıya göre büyüyüp küçülseydi üstündeki düğmeler ve öneri
-- şeridi kayar, fare üstünde durduğu bağlantıdan çıkıp yeniden girer, ipucu yanıp söner.
function Feat.statusHeight(width)
  if not status then
    return
  end
  local _, size = status:GetFont()
  size = tonumber(size) or DB.fontSize or 13
  local lines = (tonumber(width) or status:GetWidth() or 0) < 600 and 2 or 1
  status:SetHeight(math.ceil(size * 1.3) * lines)
  if status.SetMaxLines then
    status:SetMaxLines(lines)
  end
end

local function createBottomBars()
  status = main:CreateFontString(nil, "OVERLAY")
  status:SetFontObject(chatFont)
  status:SetJustifyH("LEFT")
  status:SetJustifyV("BOTTOM")
  status:SetWordWrap(true)

  -- Durum satırının üstü: Görev ekle, Hazır sorular
  toolbar = CreateFrame("Frame", nil, main)
  toolbar:SetHeight(20)
  toolbar:SetPoint("BOTTOMLEFT", status, "TOPLEFT", -4, 4)
  toolbar:SetPoint("BOTTOMRIGHT", status, "TOPRIGHT", 4, 4)
  questButton = makeButton(toolbar, L"Ekle", 92, questMenu) -- çanta ya da görev
  questButton:SetPoint("LEFT", 0, 0)
  quickButton = makeButton(toolbar, L"Hazır sorular", 108, quickMenu)
  quickButton:SetPoint("LEFT", questButton, "RIGHT", 4, 0)
  Shot.button = makeButton(toolbar, L"Ekran ekle", 100, function(_, mouse)
    if mouse == "RightButton" then
      Shot.clear()
    else
      Shot.start()
    end
  end)
  Shot.button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  Shot.button:SetPoint("LEFT", quickButton, "RIGHT", 4, 0)
  local stopButton = makeButton(toolbar, L"Sesi durdur", 92, stopSpeech)
  stopButton:SetPoint("RIGHT", 0, 0)
  -- Durum satırının sağında: bu sohbette bekleyen soru varken "Vazgeç"
  Side.cancelButton = makeButton(main, L"Vazgeç", 70, Side.cancel)
  Side.cancelButton:SetPoint("RIGHT", status, "RIGHT", 0, 0)
  Side.cancelButton:Hide()
  -- Dar pencerede düğmeler üst üste binmesin: önce Sesi durdur, sonra Ekran ekle, en son
  -- Hazır sorular gizlenir (tuş atamaları ve /ai dur, /ai ekran kalır).
  toolbar:SetScript("OnSizeChanged", function(self, width)
    width = width or self:GetWidth()
    Feat.statusHeight(width - 8) -- araç çubuğu durum satırından 8 piksel geniş
    stopButton:SetShown(width >= 410)
    Shot.button:SetShown(width >= 314)
    quickButton:SetShown(width >= 208)
  end)

  -- Araç çubuğunun üstü: akıllı öneri şeridi (öneri yokken gizli)
  offerBar = CreateFrame("Frame", nil, main, BackdropTemplateMixin and "BackdropTemplate" or nil)
  offerBar:SetHeight(26)
  offerBar:SetPoint("BOTTOMLEFT", toolbar, "TOPLEFT", 0, 4)
  offerBar:SetPoint("BOTTOMRIGHT", toolbar, "TOPRIGHT", 0, 4)
  makeBackdrop(offerBar, 0.6)
  if offerBar.SetBackdropBorderColor then
    offerBar:SetBackdropBorderColor(1, 0.82, 0, 0.8)
  end
  local offerClose = makeButton(offerBar, "x", 24, offerDismiss)
  offerClose:RegisterForClicks("LeftButtonUp", "RightButtonUp") -- right click: never show this kind again
  offerClose:SetPoint("RIGHT", -4, 0)
  local offerAskButton = makeButton(offerBar, L"Sor", 46, offerAsk)
  offerAskButton:SetPoint("RIGHT", offerClose, "LEFT", -2, 0)
  offerText = offerBar:CreateFontString(nil, "OVERLAY")
  offerText:SetFontObject(buttonFont)
  offerText:SetPoint("LEFT", 8, 0)
  offerText:SetPoint("RIGHT", offerAskButton, "LEFT", -6, 0)
  offerText:SetJustifyH("LEFT")
  offerText:SetWordWrap(false)
  offerBar:EnableMouse(true)
  offerBar:SetScript("OnEnter", function()
    if offers[1] then
      -- What a click asks (suggestions with their own action have no question), then the queue.
      local q = offers[1].question and (L"Sorulacak: " .. offers[1].question .. "  ") or ""
      setStatus(q .. Feat.offerQueueText(), 1, 0.82, 0)
    end
  end)
  offerBar:SetScript("OnLeave", function()
    readyStatus()
  end)
  offerBar:Hide()
end

-- Orta: mesajlar ya da ayarlar; en altta yazma kutusu
local function createChatArea()
  messages = CreateFrame("ScrollingMessageFrame", nil, main)
  messages:SetPoint("TOPLEFT", titleButton, "BOTTOMLEFT", 2, -4)
  messages:SetPoint("BOTTOMRIGHT", toolbar, "TOPRIGHT", -10, 4)
  messages:SetFontObject(messageFont(DB.fontSize))
  -- Cevap altındaki bağlantılar tıklanabilsin; boş yerden sürükleyince pencere taşınır.
  messages:SetHyperlinksEnabled(true)
  messages:EnableMouse(true)
  messages:SetScript("OnHyperlinkClick", onLink)
  messages:SetScript("OnHyperlinkEnter", onLinkEnter)
  messages:SetScript("OnHyperlinkLeave", onLinkLeave)
  -- Link üstünde basıp fare biraz kayınca WoW bunu sürükleme sayar: link çalışmaz, pencere
  -- kıpırdar. Fare bir linkin üstündeyken sürükleme pencereyi taşımaz, link tıklanmış sayılır;
  -- aynı basışta asıl tık da gelirse onLink onu bir kez daha çalıştırmaz (Feat.dragLink).
  messages:RegisterForDrag("LeftButton")
  messages:SetScript("OnDragStart", function()
    local data = Feat.overLink
    if data then
      onLink(messages, data, nil, "LeftButton")
      Feat.dragLink = { data = data, at = GetTime() }
      return
    end
    Feat.chatMoving = true
    frame:StartMoving()
  end)
  messages:SetScript("OnDragStop", function()
    if not Feat.chatMoving then
      return
    end
    Feat.chatMoving = nil
    frame:StopMovingOrSizing()
    frame:SetUserPlaced(false)
    savePosition()
  end)
  messages:SetJustifyH("LEFT")
  messages:SetFading(false)
  messages:SetMaxLines(3000) -- cevaplar satır satır yazıldığı için bol tutulur
  if messages.SetIndentedWordWrap then
    messages:SetIndentedWordWrap(true)
  end
  messages:EnableMouseWheel(true)
  messages:SetScript("OnMouseWheel", function(self, delta)
    for _ = 1, 3 do
      if delta > 0 then
        self:ScrollUp()
      else
        self:ScrollDown()
      end
    end
    Feat.updateDown()
  end)
  Feat.messageBar()
  -- Pencere boyutu değişince: en alttaysa en altta kalsın. (HookScript: çerçevenin kendi
  -- yerleşim işleyicisi bozulmasın.)
  messages:HookScript("OnSizeChanged", function()
    Feat.follow(Feat.atBottom())
  end)
  -- Yukarı kaydırılmışken: tek tıkla en alta in (yeni satır geldiyse "Yeni mesaj").
  Feat.downButton = makeButton(messages, L"En alta in", 84, function() -- ayarlar açılınca mesajlarla gizlenir
    Feat.stick()
  end)
  Feat.downButton:SetPoint("BOTTOMRIGHT", messages, "BOTTOMRIGHT", -4, 4)
  Feat.downButton:SetFrameLevel(messages:GetFrameLevel() + 5)
  Feat.downButton:Hide()

  input = CreateFrame("EditBox", "ClaudeChatInput", main, "InputBoxTemplate")
  input:SetPoint("BOTTOMLEFT", 8, 0)
  input:SetPoint("BOTTOMRIGHT", -20, 0)
  input:SetHeight(20)
  input:SetAutoFocus(false)
  input:SetMaxLetters(0)
  if input.SetMaxBytes then
    input:SetMaxBytes(0)
  end
  input:SetFontObject(chatFont)
  Feat.flatInput(input)
  input:SetScript("OnEnterPressed", onEnterPressed)
  input:SetScript("OnEscapePressed", onEscapePressed)
  input:SetScript("OnTextChanged", onTextChanged)
  input:SetScript("OnKeyDown", onKeyDown)
  -- Durum satırı yazma kutusunun hemen üstünde; kutu büyük yazıda büyür.
  status:SetPoint("BOTTOMLEFT", input, "TOPLEFT", -4, 6)
  status:SetPoint("BOTTOMRIGHT", input, "TOPRIGHT", 16, 6)

  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function()
    frame:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", function()
    frame:StopMovingOrSizing()
    frame:SetUserPlaced(false)
    savePosition()
  end)

end

local function createUI()
  createWindow()
  createTopBar()
  createSidebar()
  createChatHeader()
  createBottomBars()
  createChatArea()
  Feat.applySidebar(true)
  titleButton:SetHeight(math.max(24, DB.fontSize + 10))
  renameBox:SetHeight(math.max(20, DB.fontSize + 8))
  input:SetHeight(math.max(20, DB.fontSize + 8))
end

function toggle()
  if frame:IsShown() then
    frame:Hide()
  else
    frame:Show()
  end
end

-- Oyunun addon bölmesi (AddonCompartment) ve tuş ataması (Bindings.xml) için.
function ClaudeChat_Toggle()
  if frame then
    toggle()
  end
end

function ClaudeChat_Focus()
  if not frame then
    return
  end
  frame:Show()
  showChat()
  -- Bir kare bekle: tuşun harfi kutuya düşmesin.
  C_Timer.After(0, function()
    input:SetFocus()
  end)
end

function ClaudeChat_StopSpeech()
  if frame then
    stopSpeech()
  end
end

-- Açık olan oyun penceresinin (yetenek ağacı, eşya, harita) görüntüsünü alıp soru yazdırır.
function ClaudeChat_Shot()
  if frame then
    Shot.start()
  end
end

-- Key bindings for the quick questions menu and the English phrase menu (out of combat only:
-- they open the addon's own window, nothing else).
function ClaudeChat_Quick()
  if frame and not (InCombatLockdown and InCombatLockdown()) then
    frame:Show()
    showChat()
    quickMenu()
  end
end

function ClaudeChat_Phrases()
  if frame and Feat.Phrase and not (InCombatLockdown and InCombatLockdown()) then
    frame:Show()
    showChat()
    Feat.Phrase.menu()
  end
end

-- Tuş atamaları ekranındaki adlar (oyunun varsayılan fontunda ğ, ş, ı yok).
BINDING_HEADER_CLAUDECHAT = TITLE
BINDING_NAME_CLAUDECHAT_TOGGLE = "Pencereyi aç / kapat"
BINDING_NAME_CLAUDECHAT_FOCUS = "Aç ve soru yaz"
BINDING_NAME_CLAUDECHAT_STOP = "Sesi durdur"
BINDING_NAME_CLAUDECHAT_SHOT = "Ekran görüntüsüyle sor"
BINDING_NAME_CLAUDECHAT_QUICK = "Soru menüsünü aç"
BINDING_NAME_CLAUDECHAT_PHRASES = "Cümle menüsünü aç (sohbet)"

---------------------------------------------------------------------------
-- Minimap simgesi
---------------------------------------------------------------------------

function placeMinimapButton()
  local angle = math.rad(DB.minimapAngle or DEFAULT_BUTTON_ANGLE)
  local radius = (Minimap:GetWidth() / 2) + 5
  minimapButton:ClearAllPoints()
  minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
  if DB.hideButton then
    minimapButton:Hide()
  else
    minimapButton:Show()
  end
end

local function followCursor()
  local mx, my = Minimap:GetCenter()
  local px, py = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  px, py = px / scale, py / scale
  DB.minimapAngle = math.deg(math.atan2(py - my, px - mx)) % 360
  placeMinimapButton()
end

-- GameTooltip'in fontunda Türkçe harfler olmayabilir; kendi ipucu kutumuzu
-- Türkçe destekli fontla çiziyoruz.
local function createHint()
  local hint = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  hint:SetFrameStrata("TOOLTIP")
  hint:SetClampedToScreen(true)
  makeBackdrop(hint, 0.9)
  hint.text = hint:CreateFontString(nil, "OVERLAY")
  hint.text:SetFontObject(chatFont)
  hint.text:SetJustifyH("LEFT")
  hint.text:SetWidth(230)
  hint.text:SetPoint("TOPLEFT", 10, -10)
  hint:Hide()
  return hint
end

local function createMinimapButton()
  local b = CreateFrame("Button", "ClaudeChatMinimapButton", Minimap)
  minimapButton = b
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetSize(20, 20)
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetPoint("TOPLEFT", 7, -5)

  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetSize(17, 17)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
  icon:SetPoint("TOPLEFT", 7, -6)

  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetSize(53, 53)
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetPoint("TOPLEFT")

  -- Pencere kapalıyken gelen akıllı öneri: simgede sarı nokta.
  minimapDot = b:CreateTexture(nil, "OVERLAY", nil, 7)
  minimapDot:SetSize(7, 7)
  minimapDot:SetPoint("TOPLEFT", 21, -5)
  minimapDot:SetColorTexture(1, 0.82, 0, 1)
  minimapDot:Hide()

  local hint = createHint()
  Feat.hint = hint -- küçültme şeridi de kullanır

  b:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      frame:Show()
      showChat()
      input:SetFocus()
    else
      toggle()
    end
  end)
  b:SetScript("OnDragStart", function(self)
    hint:Hide()
    self:SetScript("OnUpdate", followCursor)
  end)
  b:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
  end)
  b:SetScript("OnEnter", function(self)
    hint.text:SetText(
      "|cffffb88c" .. TITLE .. "|r\n"
        .. L"Sol tık: pencereyi aç / kapat\n"
        .. L"Sağ tık: aç ve yazmaya başla\n"
        .. L"Sürükle: simgeyi taşı\n"
        .. (offers[1] and (L"|cffffd100Öneri: " .. offers[1].text .. "|r\n") or "")
        .. "|cffaaaaaa" .. (status:GetText() or "") .. "|r"
    )
    hint:SetSize(250, hint.text:GetStringHeight() + 20)
    hint:ClearAllPoints()
    hint:SetPoint("TOPRIGHT", self, "BOTTOMLEFT", 0, 0)
    hint:Show()
  end)
  b:SetScript("OnLeave", function()
    hint:Hide()
  end)

  placeMinimapButton()
end

---------------------------------------------------------------------------
-- Komutlar ve açılış
---------------------------------------------------------------------------

local function printStatus()
  local p = function(msg)
    print("|cffd97757" .. TITLE .. ":|r " .. msg)
  end
  p(L"sürüm " .. VERSION .. L", uygulama: " .. K:AppState())
  local voice = K:FindVoice() and L"kurulu" or L"kurulu değil (Ctrl+C yedeği kullanılır)"
  if K.voiceBroken then
    voice = voice .. L", ama bu oturumda soru ulaştırmadı (Ctrl+C kullanılıyor; /reload sıfırlar)"
  end
  p(L"görünmez ses: " .. voice)
  p(L"oyun sesi: " .. (K.soundOK and L"açık" or L"kapalı") .. L", sıradaki zil: " .. tostring(DB.nextSig) .. "/" .. K.SIGNALS)
  p(L"kullanılan posta kutusu: " .. tostring(K.usedSlots or 0) .. "/" .. K.SLOTS)
  local count = 0
  for _ in pairs(DB.pending) do
    count = count + 1
  end
  p(L"cevap bekleyen soru: " .. count)
  p(safe(Feat.Sess.paceText) or L"seviye hızı: henüz ölçülmedi (bu oturumda 10 dakika ve biraz XP gerekir)")
end

-- Commands forgive Turkish letters and small typos: "hatırlat" = "hatirlat"; an unknown single word
-- close to a command gets "did you mean ...?" instead of going to Claude.
Feat.COMMANDS = { "yardim", "help", "durum", "status", "yildiz", "star", "ayarlar", "settings", "yeni", "new",
  "temizle", "clear", "sus", "dur", "stop", "ekran", "screen", "test", "rehber", "guide", "hatirlat", "remind",
  "cevir", "translate", "zindan", "dungeon", "vazgec", "cancel", "bilgisayarda", "oku", "read", "buton", "button",
  "sozluk", "glossary", "yetenek", "talent", "ozet", "summary", "plan", "farm", "noktalar", "points", "sohbetozeti",
  "chatsummary", "oneriler", "suggestions", "gri", "gray", "simdi", "now" }

function Feat.fold(text)
  local t = tostring(text or ""):lower()
  for a, b in pairs({ ["ı"] = "i", ["İ"] = "i", ["ş"] = "s", ["Ş"] = "s", ["ğ"] = "g", ["Ğ"] = "g", ["ü"] = "u", ["Ü"] = "u",
    ["ö"] = "o", ["Ö"] = "o", ["ç"] = "c", ["Ç"] = "c" }) do
    t = t:gsub(a, b)
  end
  return t
end

-- Edit distance (small words only).
function Feat.distance(a, b)
  local prev = {}
  for j = 0, #b do
    prev[j] = j
  end
  for i = 1, #a do
    local cur = { [0] = i }
    for j = 1, #b do
      cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a:sub(i, i) == b:sub(j, j) and 0 or 1))
    end
    prev = cur
  end
  return prev[#b]
end

-- The closest command to a single word (distance 1-2, the word at least 4 letters), or nil.
function Feat.nearCommand(word)
  word = Feat.fold(word)
  if #word < 4 or #word > 16 or word:find("[^%a]") then
    return nil
  end
  local best, bestD
  for _, c in ipairs(Feat.COMMANDS) do
    local d = Feat.distance(word, c)
    if d <= 2 and (not bestD or d < bestD) then
      best, bestD = c, d
    end
  end
  return best
end

-- /ai yardim <konu>: that help section in the chat (titles matched without case or Turkish letters).
function Feat.helpTopic(topic)
  local want = Feat.fold(strtrim(topic))
  local titles = {}
  for _, section in ipairs(Feat.helpSections()) do
    titles[#titles + 1] = section[1]
    if want ~= "" and Feat.fold(section[1]):find(want, 1, true) then
      frame:Show()
      showChat()
      display("sys", "|cffffd200" .. section[1] .. "|r")
      for _, line in ipairs(section[2]) do
        display("sys", "  " .. line)
      end
      return true
    end
  end
  frame:Show()
  showChat()
  display("sys", string.format(L"Böyle bir yardım konusu yok: %s. Konular: %s", topic, table.concat(titles, ", ")))
  return false
end

-- /ai sağlayıcıdan bağımsız ana komut; /claude eski alışkanlık için, /sor doğrudan soru için.
-- Alt komutların Türkçesi ve İngilizcesi ikisi de çalışır (arayüz dili ne olursa olsun).
SLASH_CLAUDECHAT1 = "/ai"
SLASH_CLAUDECHAT2 = "/claude"
SLASH_CLAUDECHAT3 = "/sor"
SLASH_CLAUDECHAT4 = "/aisohbet" -- /ai başka bir addon'la çakışırsa yedek
SLASH_CLAUDECHAT5 = "/aichat" -- aynı yedek, İngilizce
SlashCmdList.CLAUDECHAT = function(msg)
  msg = strtrim(msg or "")
  local lower = msg:lower()
  if msg == "" then
    toggle()
    return
  end
  if lower == "yardim" or lower == "yardım" or lower == "help" then
    Feat.openHelp(true)
    return
  end
  local first, topic = msg:match("^(%S+)%s+(.+)$")
  if first and (Feat.fold(first) == "yardim" or first:lower() == "help") then
    Feat.helpTopic(topic) -- /ai yardim komutlar
    return
  end
  -- Turkish letters in a one-word command: "/ai hatırlat" -> "/ai hatirlat" (also capitals).
  if not msg:find("%s") then
    local folded = Feat.fold(msg)
    if folded ~= lower then
      for _, c in ipairs(Feat.COMMANDS) do
        if c == folded then
          SlashCmdList.CLAUDECHAT(folded)
          return
        end
      end
    end
  end
  if lower == "durum" or lower == "status" then
    printStatus()
    return
  end
  if lower == "yildiz" or lower == "yıldız" or lower == "yildizlilar" or lower == "yıldızlılar" or lower == "yildizli"
    or lower == "star" or lower == "stars" or lower == "starred" then
    Feat.openStarred(true)
    return
  end
  if lower == "ayarlar" or lower == "settings" then
    Feat.openSettings(true)
    return
  end
  if lower == "yeni" or lower == "new" then
    frame:Show()
    openNewSession()
    return
  end
  if lower == "temizle" or lower == "clear" then
    local session = currentSession()
    wipe(session.history)
    session.updated = time()
    newChatKey(session) -- temizlenen sohbet yeni bir Claude oturumuyla başlar
    frame:Show()
    showChat()
    renderSession()
    return
  end
  if lower == "sus" or lower == "dur" or lower == "stop" then
    stopSpeech()
    return
  end
  if lower == "ekran" or lower == "screen" or lower == "screenshot" then
    Shot.start()
    return
  end
  if lower == "test" or lower == "sinama" or lower == "sınama" then
    Feat.selfTest()
    return
  end
  local word, rest = msg:match("^%s*(%S+)%s*(.-)%s*$")
  word = (word or ""):lower()
  if word == "rehber" or word == "guide" then
    frame:Show()
    showChat()
    Guide.command(rest or "")
    return
  end
  if word == "hatirlat" or word == "hatırlat" or (word == "remind" and (rest == "" or rest == "delete" or rest == "clear")) then
    Remind.command(rest or "")
    return
  end
  if word == "cevir" or word == "çevir" or word == "translate" then
    Tr.toEnglish(rest or "")
    return
  end
  local sub = (rest or ""):lower()
  if (word == "yetenek" or word == "talent" or word == "talents")
    and (sub == "" or sub == "sil" or sub == "delete" or sub == "clear") then
    Feat.TalentPlan.command(sub) -- /ai yetenek [sil]; "/ai yetenek planı ..." is a question
    return
  end
  if lower == "ozet" or lower == "özet" or lower == "summary" or lower == "session" then
    Feat.Sess.command() -- /ai ozet: this and the last play session
    return
  end
  if lower == "noktalar" or lower == "points" or lower == "waypoints" then
    Feat.pointsHistory() -- /ai noktalar: the last map points, one click marks again
    return
  end
  if word == "sohbetozeti" or word == "sohbetözeti" or word == "chatsummary" then
    Feat.ChatLog.ask(rest) -- /ai sohbetozeti [guild|grup]
    return
  end
  if word == "farm" then
    Feat.Farm.command(rest) -- /ai farm: start / stop a farm run
    return
  end
  if word == "oneriler" or word == "öneriler" or word == "suggestions" then
    Feat.mutedCommand(rest) -- /ai oneriler [sifirla]
    return
  end
  if lower == "simdi" or lower == "şimdi" or lower == "now" or lower == "sonraki" or lower == "next" then
    Feat.Dungeon.show() -- /ai simdi: the next boss of the dungeon card
    return
  end
  if lower == "gri" or lower == "grey" or lower == "gray" then
    Feat.Grey.sell() -- /ai gri: sell gray items at an open vendor
    return
  end
  if word == "plan" then
    Feat.planFor(rest) -- /ai plan 2: a guide plan for the time the player has
    return
  end
  if word == "sozluk" or word == "sözlük" or word == "glossary" then
    Feat.Phrase.lookup(rest or "") -- /ai sozluk lfm
    return
  end
  if (word == "cubuk" or word == "çubuk" or word == "bar") and ((rest or ""):lower():find("^geri") or (rest or ""):lower():find("^undo")) then
    Feat.undoBar() -- /ai cubuk geri: son yetenek dizilimini geri al
    return
  end
  if word == "zindan" or word == "kart" or word == "dungeon" then
    -- /ai zindan: bulunduğun zindan; /ai zindan <ad>; sona "yenile" eklenirse yeniden sorar
    local name, again = (rest or ""), false
    if name:lower():find("%s*yenile$") then
      name, again = name:gsub("%s*[Yy]enile$", ""), true
    elseif name:lower():find("%s*refresh$") then
      name, again = name:gsub("%s*[Rr]efresh$", ""), true
    end
    Feat.card(name, again)
    return
  end
  if lower == "vazgec" or lower == "vazgeç" or lower == "iptal" or lower == "cancel" then
    Side.cancel()
    return
  end
  if lower == "bilgisayarda" or lower == "pc" then
    Side.openOnPC()
    return
  end
  if lower == "oku" or lower == "read" then
    local history = currentSession().history
    for i = #history, 1, -1 do
      if history[i].k == "claude" then
        readAloud(history[i])
        return
      end
    end
    print(TITLE .. L": bu sohbette okunacak cevap yok.")
    return
  end
  if lower == "buton" or lower == "simge" or lower == "button" or lower == "icon" then
    DB.hideButton = not DB.hideButton
    placeMinimapButton()
    print(TITLE .. L": minimap simgesi " .. (DB.hideButton and L"gizlendi (/ai buton ile geri gelir)." or L"gösteriliyor."))
    return
  end
  -- One unknown word close to a command: a hint instead of a question to Claude.
  local near = not msg:find("%s") and Feat.nearCommand(msg)
  if near then
    frame:Show()
    showChat()
    display("sys", string.format(L"Bilinmeyen komut: /ai %s. Bunu mu demek istedin: /ai %s? (Claude'a sormak için bir cümle yaz.)", msg, near))
    return
  end
  -- Sohbet kutusu kapandıktan sonra odağı kendi kutumuza almak için bir kare bekle.
  C_Timer.After(0, function()
    ask(msg)
  end)
end

-- Dosya düzeyinde kurulan yazılar: dil belli olunca (ADDON_LOADED) bir kez çevrilir.
function Feat.localize()
  if Feat.lang() == "tr" then
    return
  end
  TITLE = L(TITLE)
  TEXT_READY, TEXT_SENT, TEXT_COPY = L(TEXT_READY), L(TEXT_SENT), L(TEXT_COPY)
  for _, v in pairs(APP_TEXT) do
    v[1] = L(v[1])
  end
  for k, v in pairs(PREFIX) do
    PREFIX[k] = L(v)
  end
  for _, q in ipairs(QUICK_QUESTIONS) do
    q[1], q[2] = L(q[1]), L(q[2])
  end
  for _, t in ipairs({ Tr.MODE_TEXT, Remind.WHEN, CHANNEL_NAMES }) do
    for k, v in pairs(t) do
      t[k] = L(v)
    end
  end
  BINDING_HEADER_CLAUDECHAT = TITLE
  BINDING_NAME_CLAUDECHAT_TOGGLE = L(BINDING_NAME_CLAUDECHAT_TOGGLE)
  BINDING_NAME_CLAUDECHAT_FOCUS = L(BINDING_NAME_CLAUDECHAT_FOCUS)
  BINDING_NAME_CLAUDECHAT_STOP = L(BINDING_NAME_CLAUDECHAT_STOP)
  BINDING_NAME_CLAUDECHAT_SHOT = L(BINDING_NAME_CLAUDECHAT_SHOT)
  BINDING_NAME_CLAUDECHAT_QUICK = L(BINDING_NAME_CLAUDECHAT_QUICK)
  BINDING_NAME_CLAUDECHAT_PHRASES = L(BINDING_NAME_CLAUDECHAT_PHRASES)
end

local function loadDB()
  ClaudeChatDB = ClaudeChatDB or {}
  DB = ClaudeChatDB
  Feat.resetLang() -- dil seçimi DB'de; oyun açılırken otomatiğe bakılmış olabilir
  Feat.localize()
  DB.fontSize = DB.fontSize or 13
  DB.pending = DB.pending or {}
  DB.sessions = DB.sessions or {}
  if #DB.sessions == 0 then
    newSession()
    if DB.history then -- 0.1 sürümünden kalan tek geçmiş
      DB.sessions[1].history = DB.history
    end
  end
  for _, s in ipairs(DB.sessions) do
    if not s.id then -- 0.2 öncesi sohbetler
      DB.sessionCounter = (DB.sessionCounter or 0) + 1
      s.id = DB.sessionCounter
    end
    s.updated = s.updated or 0
    if not s.cid then -- 0.3 öncesi sohbetler
      newChatKey(s)
    end
    if s.mem == nil then
      s.mem = DB.memDefault ~= false
    end
    if type(s.history) ~= "table" then
      s.history = {}
    end
    -- 0.1'den kalan bozuk satırları ayıkla: her satır { k = tür, t = metin }
    for i = #s.history, 1, -1 do
      local e = s.history[i]
      if type(e) ~= "table" or type(e.t) ~= "string" then
        table.remove(s.history, i)
      end
    end
  end
  DB.history = nil
  DB.settings = nil -- 0.2'de Claude ayarları uygulamaya taşındı
  if DB.sidebar == nil then
    DB.sidebar = true
  end
  if DB.width and DB.width < MIN_W then -- 0.1'in dar penceresi: yeni varsayılan boyut
    DB.width, DB.height = nil, nil
  end
  if not DB.current or not DB.sessions[DB.current] then
    DB.current = #DB.sessions
  end
  for id, p in pairs(DB.pending) do
    if type(p) ~= "table" or time() - (p.at or 0) > PENDING_TIMEOUT then
      DB.pending[id] = nil
    end
  end
end

-- Oyunun Ayarlar > AddOns listesinde AI Sohbet sayfası (WoWTR'nin yaptığı gibi): kısa
-- tanıtım ve addon'un kendi pencerelerini açan düğmeler. Ayarların kendisi addon'un
-- penceresinde; düğme oyunun menülerini kapatıp onu açar.
do
  local function closeGameMenus()
    for _, f in ipairs({ SettingsPanel, InterfaceOptionsFrame, GameMenuFrame }) do
      if f and f.IsShown and f:IsShown() then
        pcall(HideUIPanel, f)
      end
    end
  end

  local function panelText(parent, font, anchor, y)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(font)
    fs:SetPoint("TOPLEFT", anchor, anchor == parent and "TOPLEFT" or "BOTTOMLEFT", anchor == parent and 20 or 0, y)
    fs:SetPoint("RIGHT", parent, "RIGHT", -20, 0)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    return fs
  end

  function Feat.optionsPanel()
    local modern = Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory
    if Feat.optionsCategory or not (modern or InterfaceOptions_AddCategory) then
      return
    end
    local p = CreateFrame("Frame")
    p.name = TITLE
    p:Hide()
    local title = panelText(p, titleFont, p, -20)
    title:SetText("|cffd97757" .. TITLE .. "|r  |cff8a8a8a" .. VERSION .. "|r")
    local intro = panelText(p, chatFont, title, -12)
    intro:SetText(L"Oyunun içinden yapay zekâ asistanıyla konuş: görevler, yerler, eşyalar, zindanlar. Addon'un ayarları kendi penceresinde; model, web araması ve sesli okuma bilgisayardaki WoW AI Bridge uygulamasında.")
    local prev
    for _, b in ipairs({
      { L"Ayarları aç", 130, function() Feat.openSettings(true) end },
      { L"Sohbet penceresini aç", 170, function() showChat() end },
      { L"Yardım", 90, function() Feat.openHelp(true) end },
    }) do
      local button = makeButton(p, b[1], b[2], function()
        closeGameMenus()
        b[3]()
      end)
      button:SetHeight(26)
      if prev then
        button:SetPoint("LEFT", prev, "RIGHT", 8, 0)
      else
        button:SetPoint("TOPLEFT", intro, "BOTTOMLEFT", 0, -16)
      end
      prev = button
    end
    local hint = panelText(p, smallFont, intro, -58)
    hint:SetText(L"Kısayol: /ai ayarlar, /ai yardım. Tuş atamak için: Ayarlar > Tuş Atamaları > AddOns.")
    local credit = panelText(p, smallFont, hint, -10)
    credit:SetText("|cff8a8a8a" .. L"Geliştiren: " .. "|r" .. Feat.AUTHOR .. "  ·  " .. Feat.SITE:gsub("^https?://", ""))
    if modern then
      local category = Settings.RegisterCanvasLayoutCategory(p, TITLE)
      Settings.RegisterAddOnCategory(category)
      Feat.optionsCategory = category
    else
      InterfaceOptions_AddCategory(p)
      Feat.optionsCategory = p
    end
  end
end -- oyunun Ayarlar listesi

-- Pencere ADDON_LOADED'da kurulur; taşıma (ses ve posta kutuları) oyuna
-- girince (PLAYER_LOGIN) başlar, /reload'da da yeniden başlar.
local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(self, event, name)
  if event == "ADDON_LOADED" then
    if name ~= ADDON_NAME then
      return
    end
    self:UnregisterEvent("ADDON_LOADED")
    loadDB()
    K.lang = Feat.lang -- uygulamaya giden komutlarda dil (sesli okuma)
    setupFont()
    createUI()
    createMinimapButton()
    safe(Feat.optionsPanel) -- Esc > Ayarlar > AddOns altında AI Sohbet
    safe(Feat.watchBlocked) -- "Interface action failed": hangi addon, hangi işlev
    renderSession()
    readyStatus()
    updateAppLabel("checking")
    -- Shift+tık linkleri (eşya, görev) kutumuza da düşsün. Yeni sürümlerde işlev ChatFrameUtil'e taşındı.
    if ChatEdit_InsertLink then
      hooksecurefunc("ChatEdit_InsertLink", insertLinkHook)
    end
    if ChatFrameUtil and ChatFrameUtil.InsertLink then
      hooksecurefunc(ChatFrameUtil, "InsertLink", insertLinkHook)
    end
    if DB.shown == false then
      Feat.restoring = true -- küçültülmüş mü kapalı mı, kayıtlı durum kalsın
      frame:Hide()
      Feat.restoring = nil
    end
    Feat.updateMini()
    return
  end

  self:UnregisterEvent("PLAYER_LOGIN")
  if not DB or not frame then
    return -- pencere kurulamadı; hata zaten oyunun hata penceresinde
  end
  K:Init(DB, hasPending, applyInbox, onTrouble)
  readyStatus()
  startOffers()
  safe(Tr.install)
  safe(Remind.start)
  safe(Death.start)
  safe(Guide.refresh)
  safe(Feat.start) -- banka/karakter kaydı, kaldığın yer
  local other = safe(Feat.slashConflict)
  if other then
    print("|cffd97757" .. TITLE .. L":|r /ai komutunu başka bir addon da kullanıyor (" .. other .. L"). Bu addon için /aisohbet ya da /claude yaz.")
  end
  C_Timer.NewTicker(2, function()
    if frame:IsShown() or DB.minimized then
      K:CheckApp(updateAppLabel)
      if hasPending() then
        readyStatus() -- "web'de arıyor" durumu
      end
    end
  end)
end)
