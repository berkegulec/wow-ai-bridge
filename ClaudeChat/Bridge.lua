-- Bridge.lua: ClaudeChat addon'u ile bilgisayardaki "WoW AI Bridge"
-- uygulaması arasındaki taşıma katmanı:
--
-- Oyun -> uygulama
--   Oyunun metin okuma (TTS) özelliği, uygulamanın Windows'a kurduğu sessiz
--   "ClaudeChat" sesiyle kullanılır. Ses, "okunan" metni ses çıkarmadan
--   uygulamanın klasörüne dosya olarak bırakır. Ses kurulu değilse yedek yol:
--   oyuncu kutudaki metni Ctrl+C ile kopyalar, uygulama panoyu okur.
--   Mesaj: "CLCH:<istek id>:<parça>/<parça sayısı>:<base64 JSON>"
--
-- Uygulama -> oyun
--   ClaudeChat_S01..S300 adlı, isteğe bağlı yüklenen (LoadOnDemand) addon'lar.
--   Uygulama son cevapları hepsinin Inbox.lua dosyasına yazar. LoadAddOn()
--   dosyayı o an diskten okur, yani henüz yüklenmemiş bir kutu taze veri
--   getirir. Her kutu oturum başına bir kez yüklenebilir (/reload sıfırlar).
--   Ne zaman yükleneceğini sig\NNN.wav "zil" dosyaları söyler: boş dosya
--   çalmaz, sessiz WAV çalar. Oyun yalnız açılışta var olan dosyaları gördüğü
--   için hepsini kurulum boş olarak oluşturur; sonra yalnız içerikleri değişir.
local _, ns = ...

local K = {}
ns.Bridge = K

K.PREFIX = "CLCH"
K.VOICE_NAME = "ClaudeChat"
K.SLOTS = 300 -- uygulamadaki Paths.Slots ile aynı olmalı
K.SIGNALS = 500
K.CHUNK = 24000 -- konuşulan mesaj başına base64 karakter (Forever ~30 000'de keser)

local BASE = "Interface\\AddOns\\ClaudeChat\\sig\\"
local SIG_PATH = BASE .. "%03d.wav"
local OK_PATH = BASE .. "ok.wav"
local STATUS_PATH = BASE .. "%s.wav"
local SCHEDULE_NO_SOUND = { 8, 20, 40, 75, 120, 240 } -- zil kullanılamıyorsa kutuyu bu saniyelerde aç
-- Zil varken yalnız emniyet için (zil kaçarsa). Erken açılan kutu boşa gider: uzun (web'li)
-- cevaplar kutu harcamasın diye seyrek, uygulama web'de ararken hiç açılmaz.
local SCHEDULE_SAFETY = { 180, 420 }
local APP_TICK = 2
local STALE = 15 -- bu kadar saniye nabız değişmezse uygulama donmuş demektir
local REASONS = { "need-login", "problem" }
-- web: uygulama o an Claude'un web araması yaptığını gösterir (0.5 kurulumuyla gelir;
-- dosya yoksa hiç çalmaz, durum yalnız "düşünüyor" kalır).
local STATUS_FILES = { "ok", "st", "beat1", "beat2", "need-login", "problem", "web" }

local LoadAddOn = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
local IsAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
local EnableAddOn = (C_AddOns and C_AddOns.EnableAddOn) or EnableAddOn
local IsPlaying = C_Sound and C_Sound.IsPlaying
local DEFERRED_DELAY = 0.01

---------------------------------------------------------------------------
-- Kodlama
---------------------------------------------------------------------------

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function K.Base64(s)
  local out = {}
  local floor = math.floor
  for i = 1, #s, 3 do
    local a, b, c = s:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local c1, c2 = floor(n / 262144) % 64, floor(n / 4096) % 64
    local c3, c4 = floor(n / 64) % 64, n % 64
    out[#out + 1] = B64:sub(c1 + 1, c1 + 1)
      .. B64:sub(c2 + 1, c2 + 1)
      .. (b and B64:sub(c3 + 1, c3 + 1) or "=")
      .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
  end
  return table.concat(out)
end

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function jsonString(s)
  s = tostring(s):gsub('[%c"\\]', function(c)
    return ESCAPES[c] or string.format("\\u%04x", c:byte())
  end)
  return '"' .. s .. '"'
end

function K.Json(v)
  local t = type(v)
  if t == "string" then
    return jsonString(v)
  elseif t == "number" then
    return tostring(v)
  elseif t == "boolean" then
    return v and "true" or "false"
  elseif t == "table" then
    if #v > 0 or next(v) == nil then
      local parts = {}
      for i = 1, #v do
        parts[i] = K.Json(v[i])
      end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local parts = {}
    for k, val in pairs(v) do
      parts[#parts + 1] = jsonString(k) .. ":" .. K.Json(val)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "null"
end

local function messages(id, payload)
  local data = K.Base64(payload)
  local count = math.max(1, math.ceil(#data / K.CHUNK))
  local list = {}
  for i = 1, count do
    list[i] = string.format("%s:%s:%d/%d:%s", K.PREFIX, id, i, count, data:sub((i - 1) * K.CHUNK + 1, i * K.CHUNK))
  end
  return list
end

---------------------------------------------------------------------------
-- Oyun -> uygulama: görünmez ses ya da pano
---------------------------------------------------------------------------

function K:FindVoice()
  local get = C_VoiceChat and C_VoiceChat.GetTtsVoices
  if not get then
    return nil
  end
  local ok, list = pcall(get)
  if not ok or type(list) ~= "table" then
    return nil
  end
  for _, v in ipairs(list) do
    if type(v.name) == "string" and v.name:find("^" .. K.VOICE_NAME) then
      return v.voiceID
    end
  end
end

function K:VoiceAvailable()
  if self.voiceBroken then
    return false
  end
  self.voiceID = self:FindVoice()
  return self.voiceID ~= nil
end

-- SpeakText'in imzası oyun sürümleri arasında değişti; çalışanı hatırla.
function K:Speak(text)
  local speak = C_VoiceChat and C_VoiceChat.SpeakText
  if not speak then
    return false
  end
  if self.signature ~= "old" then
    -- (voiceID, text, rate, volume, overlap): overlap kesmek yerine sıraya koyar.
    if pcall(speak, self.voiceID, text, 0, 0, true) then
      self.signature = "new"
      return true
    end
  end
  if self.signature ~= "new" then
    local dest = Enum and Enum.VoiceTtsDestination and Enum.VoiceTtsDestination.LocalPlayback or 1
    if pcall(speak, self.voiceID, text, dest, 0, 0) then
      self.signature = "old"
      return true
    end
  end
  return false
end

function K:SendVoice(id, payload)
  for _, msg in ipairs(messages(id, payload)) do
    if not self:Speak(msg) then
      self.voiceBroken = true
      return false
    end
  end
  return true
end

-- Claude'a gitmeyen komutlar ("oku": metni uygulama sesli okur, "sus": okumayı keser).
-- Yalnız görünmez sesle gider; Ctrl+C yedeği komut için kullanılmaz.
function K:SendCommand(cmd, text)
  if not self:VoiceAvailable() then
    return false
  end
  local id = string.format("c%d%04d", time(), math.random(0, 9999))
  -- lang: arayüz dili (ClaudeChat.lua verir); uygulama sesi buna göre seçer.
  return self:SendVoice(id, K.Json({ v = 1, id = id, cmd = cmd, t = text or "", lang = self.lang and self.lang() or nil }))
end

-- Pano yedeği: tek parça, oyuncu Ctrl+C ile kopyalar.
function K:ClipText(id, payload)
  return string.format("%s:%s:1/1:%s", K.PREFIX, id, K.Base64(payload))
end

---------------------------------------------------------------------------
-- Uygulama -> oyun: zil dosyaları ve posta kutuları
---------------------------------------------------------------------------

local function playable(path)
  local ok, willPlay, handle = pcall(PlaySoundFile, path, "Master")
  if ok and willPlay then
    if handle and StopSound then
      StopSound(handle)
    end
    return true
  end
  return false
end

-- Her dosyayı çalmayı dener; cb({ [path] = çalıyor mu }). Bazı istemciler boş
-- dosyaya da "çalarım" der ve hemen durur; C_Sound.IsPlaying varsa bir kare
-- sonra gerçekten çalıp çalmadığına bakılır.
function K:Probe(paths, cb)
  local results, handles, waiting = {}, {}, false
  for _, path in ipairs(paths) do
    local ok, willPlay, handle = pcall(PlaySoundFile, path, "Master")
    if not (ok and willPlay) then
      results[path] = false
    elseif self.deferred and handle then
      handles[path] = handle
      waiting = true
    else
      results[path] = true
      if handle and StopSound then
        StopSound(handle)
      end
    end
  end
  if not waiting then
    return cb(results)
  end
  C_Timer.After(DEFERRED_DELAY, function()
    for path, handle in pairs(handles) do
      local ok, playing = pcall(IsPlaying, handle)
      results[path] = (ok and playing) and true or false
      if StopSound then
        StopSound(handle)
      end
    end
    cb(results)
  end)
end

local function slotName(i)
  return string.format("ClaudeChat_S%02d", i)
end

-- db: ClaudeChatDB; hasPending(): cevap bekleyen soru var mı;
-- onInbox(inbox): yeni cevaplar; onTrouble(kind, n): "missing" (n = eksik kutu) | "out" |
-- "low" (n = kalan kutu)
function K:Init(db, hasPending, onInbox, onTrouble)
  self.db = db
  self.hasPending = hasPending
  self.onInbox = onInbox
  self.onTrouble = onTrouble
  db.nextSig = db.nextSig or 1
  self.failed = {}
  self.deferred = IsPlaying ~= nil
  self.soundOK = playable(OK_PATH)
  -- Oyun kapalıyken ya da /reload öncesi çalınmış zilleri atla; sonunda
  -- bekleyen soru varsa bir kutu açar (yokken gelmiş cevaplar).
  if hasPending() then
    self:OnSent() -- /reload öncesi sorulmuş soru: yedek zamanlayıcı da çalışsın
  end
  if self.soundOK and not db.sigWait then
    self:SkipRung()
  elseif hasPending() then
    self:LoadNextSlot()
  end
  C_Timer.NewTicker(1, function()
    K:Tick()
  end)
end

function K:SkipRung()
  local db = self.db
  self.scanning = true
  local function done()
    self.scanning = false
    if self.hasPending and self.hasPending() then
      self:LoadNextSlot() -- yokken gelmiş cevapları al
    end
  end
  local function step()
    if db.nextSig > K.SIGNALS then
      return done()
    end
    local path = SIG_PATH:format(db.nextSig)
    self:Probe({ path }, function(r)
      if r[path] then
        db.nextSig = db.nextSig + 1
        step()
      else
        done()
      end
    end)
  end
  step()
end

-- Her isteğin taşıdığı alanlar: uygulama hangi zili çalacağını bilsin.
-- Önceki soru hâlâ cevap bekliyorsa yeni soru bir sonraki zili alır; uygulama
-- soruları sırayla cevapladığı için ziller de sırayla çalar.
function K:RequestFields()
  local db = self.db
  local sig = db.nextSig
  if self.hasPending and self.hasPending() and db.lastSig and db.lastSig >= sig then
    sig = db.lastSig + 1
  end
  if sig > K.SIGNALS then
    -- Bütün ziller kullanıldı: uygulamadan hepsini boşaltmasını iste.
    db.nextSig = 1
    db.sigWait = true
    db.pendingReset = true
    sig = 1
  end
  db.lastSig = sig
  return sig, db.pendingReset and true or false
end

function K:OnSent()
  self.sentAt = GetTime()
  self.scheduleIndex = 1
end

function K:OnAnswer()
  local db = self.db
  if db.sigWait then
    -- Sıfırlamanın cevabı zamanlayıcıyla geldi; uygulama o arada zil(ler)i
    -- yeniden çaldı. Çalmış olanları atla ki sıradaki cevap hemen görülsün.
    db.sigWait = nil
    db.pendingReset = nil
    if self.soundOK and not self.scanning then
      self:SkipRung()
    end
  end
  db.pendingReset = nil
end

-- Beklenen zilden (nextSig) son verilen zile kadar en fazla 5 zil dinlenir:
-- bir soru kaybolsa bile sonrakinin zili görülür.
local function rungIn(results, from, to)
  local rung
  for n = from, to do
    if results[SIG_PATH:format(n)] then
      rung = n
    end
  end
  return rung
end

function K:Tick()
  if not (self.hasPending and self.hasPending()) then
    return
  end
  local db = self.db
  self.soundOK = playable(OK_PATH)
  local useSignals = self.soundOK and not db.sigWait and db.nextSig <= K.SIGNALS and not self.scanning

  if useSignals then
    local from = db.nextSig
    local to = math.min(K.SIGNALS, from + 4, math.max(from, db.lastSig or from))
    local paths = {}
    for n = from, to do
      paths[#paths + 1] = SIG_PATH:format(n)
    end
    if self.deferred then
      if not self.checkingSig then
        self.checkingSig = true
        self:Probe(paths, function(r)
          self.checkingSig = false
          local rung = rungIn(r, from, to)
          if rung and db.nextSig == from then
            db.nextSig = rung + 1
            self:LoadNextSlot()
          end
        end)
      end
    else
      local r = {}
      for _, path in ipairs(paths) do
        r[path] = playable(path)
      end
      local rung = rungIn(r, from, to)
      if rung then
        db.nextSig = rung + 1
        self:LoadNextSlot()
        return
      end
    end
  end

  if self.sentAt then
    local schedule = useSignals and SCHEDULE_SAFETY or SCHEDULE_NO_SOUND
    local due = schedule[self.scheduleIndex] or (schedule[#schedule] + 240 * (self.scheduleIndex - #schedule))
    local app = self.app
    if useSignals and app and app.web and app.lastCheck and GetTime() - app.lastCheck < 10 then
      return -- uygulama şu an web'de arıyor (yeni bakıldı): cevap hazır değil, zil çalacak
    end
    if GetTime() - self.sentAt >= due then
      self.scheduleIndex = self.scheduleIndex + 1
      self:LoadNextSlot()
    end
  end
end

function K:LoadNextSlot()
  for i = 1, K.SLOTS do
    local name = slotName(i)
    if not IsAddOnLoaded(name) and not self.failed[name] then
      _G.ClaudeChat_Inbox = nil
      local loaded, reason = LoadAddOn(name)
      if not loaded and reason == "DISABLED" and EnableAddOn then
        pcall(EnableAddOn, name)
        loaded, reason = LoadAddOn(name)
      end
      if loaded then
        self.usedSlots = i
        local inbox = _G.ClaudeChat_Inbox
        _G.ClaudeChat_Inbox = nil
        self.onInbox(inbox)
        if K.SLOTS - i <= 10 and not self.lowWarned then
          self.lowWarned = true
          self.onTrouble("low", K.SLOTS - i)
        end
        return true
      end
      self.failed[name] = reason or "?"
      if reason == "MISSING" then
        -- i > 1: kutular sonradan çoğaltıldı, yenileri oyun yeniden başlayınca görünür.
        self.onTrouble("missing", i)
        return false
      end
    end
  end
  self.onTrouble("out")
  return false
end

---------------------------------------------------------------------------
-- Uygulama açık mı? (sig\ içindeki durum dosyaları)
--   st.wav        her zaman çalar: dosyalar bu oyun oturumunda var
--   beat1, beat2  uygulama açıkken birkaç saniyede bir hangisinin çaldığını değiştirir
--   need-login, problem  en fazla biri çalar: uygulamanın neden cevap veremediği
---------------------------------------------------------------------------

function K:AppState()
  return self.app and self.app.state or "checking"
end

function K:CheckApp(onChange)
  if self.checkingApp then
    return
  end
  local paths = {}
  for i, name in ipairs(STATUS_FILES) do
    paths[i] = name == "ok" and OK_PATH or STATUS_PATH:format(name)
  end
  self.checkingApp = true
  self:Probe(paths, function(r)
    self.checkingApp = false
    local before = self:AppState()
    self:ApplyAppCheck(function(name)
      return r[name == "ok" and OK_PATH or STATUS_PATH:format(name)] == true
    end)
    if onChange and self:AppState() ~= before then
      onChange(self:AppState())
    end
  end)
end

function K:ApplyAppCheck(plays)
  local app = self.app or {}
  self.app = app
  local now = GetTime()
  if app.lastCheck and now - app.lastCheck > APP_TICK * 2.5 then
    app.pattern, app.changedAt = nil, nil
  end
  app.lastCheck = now
  app.web = plays("web")
  if not plays("ok") then
    app.state = "nosound"
  elseif not plays("st") then
    app.state = "restart"
  else
    local pattern = (plays("beat1") and 1 or 0) + (plays("beat2") and 2 or 0)
    if pattern ~= app.pattern then
      if app.pattern and pattern ~= 0 and app.pattern ~= 0 then
        app.switched = true
      end
      app.pattern, app.changedAt = pattern, now
    end
    if pattern == 0 then
      -- Tek sessiz kontrol uygulamanın dosya değiştirmesi olabilir: ikinciyi bekle.
      app.silent = (app.silent or 0) + 1
      if app.silent >= 2 then
        app.state, app.switched = "closed", nil
      end
    elseif pattern == 3 and now - app.changedAt >= 6 then
      app.silent = 0
      app.state = "unknown"
    else
      app.silent = 0
      if now - app.changedAt > STALE then
        app.state = "stuck"
      elseif not app.switched then
        app.state = app.state == "closed" and "closed" or "checking"
      else
        app.state = "ready"
        for _, reason in ipairs(REASONS) do
          if plays(reason) then
            app.state = reason
            break
          end
        end
      end
    end
  end
end
