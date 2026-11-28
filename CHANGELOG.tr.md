# Değişiklikler

Oyundaki addon'un (**AI Sohbet**) ve Windows uygulamasının (**WoW AI Bridge**) değişiklikleri, en yenisi üstte. English: [CHANGELOG.md](CHANGELOG.md).

## Yayımlanmadı

### Yeni

- **Yetenek kitabın Claude'a gidiyor.** *Ayrıntılı karakter bilgisi* açıkken her soruyla bildiğin büyüler gider: her birinin en yüksek rütbesi, pet yetenekleri ayrı grupta. Rehber planı bunlara göre kurar; seviyende eğitmende öğrenebileceğin yeni büyü ya da rütbe varsa plana eğitmen adımı ekler. Tuş dizilimi yalnız bildiğin büyüleri kullanır. `/ai test` kaç büyü okunduğunu gösterir.
- **Hafıza özeti.** Hafızası açık sohbet artık 40 soruda baştan başlamıyor. Bağlam **Ayarlar → Hafıza özeti** sınırını geçince (75, 150 ya da 300 bin token ya da hiç; varsayılan 150 bin, yaklaşık 30 soru) oturum arka planda Claude Code'un `/compact` komutuyla özetlenir, sohbet özetin üstünden devam eder. Bağlamın boyu Etkinlik'te her cevabın yanında ve **Oturumlar** penceresinde görünür; orada bir de **Şimdi özetle** düğmesi var. Oyunda **Hafıza** düğmesi bağlamın ne kadar dolduğunu gösterir ("Hafıza: %55"), üstüne gelince boyları yazar; özet başlayınca ve bitince sohbete birer satır düşer.
- **Türkçe ve İngilizce.** Addon da uygulama da iki dilli. Dil oyuna (Türkçe istemci ya da WoWTR kurulu) ve Windows'a göre seçilir, ayarlardan değişir. İngilizcede Claude'a giden istem ve oyun bağlamı da baştan sona İngilizce. Komutlar iki dilde de çalışır.
- **Çubuğa diz.** Claude bir tuş dizilimi önerince tek tıkla büyüler, cevaptaki makrolar ve çantadaki eşyalar o an gördüğün çubuğa konur (duruş ve biçim çubukları dahil). **Geri al** eski düzeni geri koyar. Yalnız dövüş dışında.
- **Yıldızlılar.** Cevapları yıldızla ve etiketle; Yıldızlılar penceresinde ara, etikete göre süz, sohbete dön.
- **Ayarlar sayfası.** AI Sohbet oyunun Esc > Ayarlar > AddOns listesinde kendi sayfasıyla görünür; düğmeler ayarları, sohbet penceresini ve yardımı açar.
- **Fısıltılar.** Fısıltı pencereleri için ayrı bir addon (kişi başına pencere, baloncuklar, sohbet kutusunun üstünde sekme şeridi) kendi reposunda: [berkegulec/wow-whispers](https://github.com/berkegulec/wow-whispers). AI Sohbet kuruluysa mesajların yanında [Çevir] çıkar.

- **Engellenen eylemin sahibi.** Oyun "Interface action failed because of an AddOn" derken hangi addon olduğunu söylemiyor. Artık sohbete oyunun suçladığı addon ve işlevle bir satır düşer (her addon ve işlev için bir kez), `/ai test` sonuncuyu gösterir.

### Değişen

- **Oyunda yeni görünüm.** Düz pencere; ayarlar ve yardım kendi pencerelerinde açılır; pencere küçülünce "düşünüyor…", yeni cevap ve öneri gösteren sürüklenebilir bir şeride döner; pencere daralınca sohbet listesi kendiliğinden gizlenir (400×260'a kadar).
- **Adlar.** Uygulama her dilde **WoW AI Bridge**. Oyunda addon AI Sohbet, ana komut `/ai` (`/aisohbet`, `/claude` ve `/sor` da çalışır).
- **İngilizce dosya adları.** Uygulama artık `WowAiBridge.exe`; veri dosyaları (`settings.json`, `sessions.json`, …) ve komut satırı bayrakları (`--install-addon`, `--snapshot`, …) İngilizce adlı. İlk açılış eski dosyaları ve Windows açılışındaki kaydı taşır; eski Türkçe bayraklar da çalışır. Ses motoru artık `ClaudeChatVoice.dll`: **Görünmez gönderim → Güncelle** onu kurar, o zamana kadar eskisi çalışır.
- **Uygulama penceresi.** Etkinlik satırları GELEN / GİDEN / TEST / HATA etiketli; Claude ve uygulama ayarları kendi penceresinde. "Oyun açık" yalnız seçili `_forever_` klasöründeki, penceresi açık oyun için yazar.

### Düzelen

- **Hafıza** kapatılıp yeniden açılınca yeni bir Claude oturumu açılıyor, sohbet önce konuşulanları unutuyordu. Artık sohbet oturumunu koruyor: yeniden açılınca kaldığı yerden devam ediyor, hafıza kapalıyken sorulanlar da sıradaki soruyla oturuma aktarılıyor.
- Cevap altındaki linkler (haritada göster, görevi seç, yıldızla, kopyala…) bazen tıklamayı almıyordu: link üstünde basıp fare biraz kayınca pencere sürükleniyor sayılıyordu. Artık link üstündeki kısa sürükleme tık sayılıyor, pencere kıpırdamıyor. Alt alta duran linklerde ortadakinin üstüne gelinemiyordu; link satırlarının arasında artık boş satır var. Görev, sesli oku, yardım ve yeniden yükle linklerinin üstüne gelince durum satırında ne yaptıkları yazıyor.
- Battle.net arkadaşından gelen mesajın çevirisi Fısıltılar penceresinde "Çevriliyor"da kalıyordu. Çeviri artık sohbet satırına göre eşleniyor, arkadaşın ad kodu da uygulamaya gitmiyor.
- Yazı kutusunun üstündeki ipucu satırı uzunken yanıp sönüyordu.
- Dil değişince zindan kartları yeni dilde yeniden soruluyor.
- İngilizce metinlerden 70 kadarında kaybolan boşluk geri geldi ("[Quest:" görev adına yapışıyordu).

## 0.6.0 · 2026-11-27

İlk yayımlanan sürüm.

- Oyunda sohbet penceresi ve soruları Claude Code'a ileten Windows uygulaması: Claude aboneliğinle çalışır, API anahtarı gerekmez.
- Her sohbet hafızası olan bir Claude oturumu olabilir; bir kopyası bilgisayarda açılabilir.
- Harita işaretleri, adım adım rehber, hatırlatıcılar, gelen mesajların çevirisi, soruyla ekran görüntüsü, ölüm analizi, makrolar, banka ve karakter dökümü, zindan kartları ve `/ai test` ile kendini sınama.
- Sorular uygulamaya sessiz bir metin okuma sesiyle (ya da panoyla) gider; cevaplar 300 posta kutusu addon'uyla geri gelir.
