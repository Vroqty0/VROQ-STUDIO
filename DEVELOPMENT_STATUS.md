# DEVELOPMENT_STATUS

_Son güncelleme: 2026-12-01_

## Mevcut faz
**PHASE 2 — MEDYA (devam ediyor, Android öncelikli).** Son dilim: 2c (zaman çizelgesi düzenleme).
Phase 1 kabul kriteri cihazda doğrulandı (kullanıcı: oluştur → kaydet → kapat → yeniden aç → sil çalıştı, sürüm 0.1.3).

## Phase 2c — dokunmatik zaman çizelgesi ve klip düzenleme (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Zaman çizelgesi (`timeline_view.dart`):** oynatma çizgisi ortada sabit, kanallar altından kayar. Tek parmak = gezinme (önizlemeyi duraklatır, hızlı arama), iki parmak = yakınlaştırma (6–800 px/sn). Cetvel, video kliplerinde küçük resim şeridi, ses klipleri yeşil; gizli/susturulmuş kanallar soluk. Uzun klipler yalnızca görünen kısmı kadar çizilir.
- **Seçim + kırpma:** klibe dokun → kırmızı çerçeve ve iki tutamaç. Kırpma **ripple**: klibin başlangıcı yerinde kalır, sonraki klipler uzunluk farkı kadar kayar (boşluk/çakışma oluşmaz). Kareye yaslanır; en az 0,1 sn; kaynak süresini aşamaz (süresi bilinmeyen medya uzatılamaz); fotoğraflar 10 dk'ya kadar uzar. Sol tutamaçta sürüklerken iz parmağı takip eder, bırakınca boşluk kapanır. Sürükleme sırasında önizleme yeni kenar karesini gösterir (orijinal klip aralığı içinde); bırakınca çalma listesi bir kez yeniden yüklenir.
- **Araç çubuğu:** Böl (oynatma çizgisinden; seçili klip ya da çizginin altındaki ilk kilitsiz klip), Sola/Sağa taşı (komşuyla yer değiştirir, ikilinin kapladığı aralık korunur), Sil (ripple).
- **Geri al / Yinele:** taslak manifest anlık görüntüleri (100 adım). İçe aktarma ve medya kaldırma geçmişi temizler (diskteki dosyalarla tutarlılık için).
- **Düzen:** önizleme (ekranın ~%34'ü) + oynat/zaman kodu/geri al/yinele + zaman çizelgesi + araç çubuğu sabit; Medya, Kanallar, ayarlar altta kayar. Eski kaydırıcı kaldırıldı (zaman çizelgesi gezinmeyi üstlendi).
- **Testler:** `clip_edit_test` (kare yaslama, uç kırpma/ripple/sınırlar, baş kırpma kaynak noktası, fotoğraf uzatma, bilinmeyen süre, bölme, kilitli kanal, taşıma, `clipAt`, geri al/yinele). CI run 46709476693: analyze temiz (yalnızca eski info'lar), 32 test geçti.

## Phase 2b (dilim 1) — önizleme oynatma (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Oynatıcı:** Media3 ExoPlayer 1.4.1 (Apache-2.0), Flutter `SurfaceProducer` dokusuna çizer (Impeller uyumlu; yüzey arka planda bırakılır, dönüşte yeniden bağlanır). Kanal `vroq/player` (`PlayerBridge.kt`).
- **Zaman çizelgesi → çalma listesi:** `playback_plan.dart` (saf Dart, testli). Önizlenen kanal: ilk görünür video kanalı, yoksa ilk ses kanalı. Video/ses klipleri `ClippingMediaSource` (sourceIn..sourceIn+süre); fotoğraflar ve boşluklar `SilenceMediaSource` (resmi Flutter çizer, boşluk siyah). Tek saat tüm zaman çizelgesini sürer.
- **Editör:** önizleme çerçevesinde video dokusu (kendi en-boy oranı, platform döndürmediyse Flutter döndürür), oynat/duraklat, kaydırıcı (sürüklerken anahtar kareye hızlı arama, bırakınca tam arama), zaman kodu. Taslak değişince çalma listesi yalnızca bölümler değiştiyse yeniden yüklenir; susturma yalnızca ses düzeyini değiştirir.
- Uygulama arka plana geçince ve Editör sekmesinden çıkınca duraklar.
- **Testler:** `playback_plan_test` (boşluk, çakışma kesme, gizli kanal → ses, eksik dosya, konum eşleme), `preview_controller_test` (sahte oynatıcı ile yükleme, arama, susturma, sona gelince baştan, sürükleme).
- **Sınırlar:** tek kanal önizlenir (çok katmanlı birleştirme ve ayrı ses kanalı karışımı yok).

## Phase 2a — tamamlandı (CI'da derlendi + testler geçti, cihazda doğrulama bekliyor)
- **Medya içe aktarma (Android):** sistem belge seçicisi (depolama izni gerekmez), çoklu seçim, video/ses/fotoğraf. Kopya `.part` dosyasına akışla yazılır, `fsync` + yeniden adlandırma; ilerleme çubuğu; boş alan denetimi (dosya + 64 MB pay).
- **Meta veri:** süre (µs), çözünürlük, döndürme, kare hızı, video/ses kodeği, örnekleme hızı, kanal, bit hızı, MIME (`MediaMetadataRetriever` + `MediaExtractor`; fotoğraflarda EXIF yönü).
- **Küçük resim:** 320 px JPEG, `cache/thumbs/` (video: ~1. saniye; ses: gömülü kapak; fotoğraf: döndürülmüş).
- **Bütünlük:** SHA-256 Rust çekirdeğinde, arka plan isolate'te. Aynı dosya ikinci kez eklenmez.
- **Tutarlılık:** önce dosyalar, sonra manifest; kayıt başarısızsa kopyalar silinir. Medya kaldırmada önce manifest, sonra dosya. Yarım `.part` dosyaları proje açılışında temizlenir.
- **Editör:** Medya kutusu (küçük resim, süre), ayrıntı sayfası, "Zaman çizelgesine ekle" (uygun kilitsiz kanalın sonuna), klip kaldırma (ripple), önizleme çerçevesinde ilk klibin küçük resmi, kaydedilmemiş değişiklik algısı klipleri de kapsar.
- **Format:** `AssetRef.name`, `AssetRef.media` (isteğe bağlı, geriye uyumlu; sürüm artırımı yok), sıkılaştırılmış göreli yol denetimi.
- **Uygulama ikonu** (kaynak: `docs/brand/app_icon.svg`).
- **FFmpeg kararı:** LGPL, dinamik `.so`, GPL bileşen yok; kodlama MediaCodec ile (`docs/LICENSES.md`).

## Phase 1 — tamamlandı
Rust çekirdeği (zaman matematiği, zaman kodu, SHA-256, C ABI), `.vroq` proje formatı (atomik kayıt, `.bak` kurtarma, göç altyapısı), SQLite indeks, 5 sekmeli mobil kabuk, TR/EN, uygulama içi güncelleme (GitHub Releases + SHA-256 + aynı imza), imzalı CI yayını.

## Bekleyen
- Phase 2b devamı: FFmpeg LGPL derlemesi (CI), Medya Araçları ekranı (sıkıştır, kırp, birleştir, GIF, meta veri görüntüleyici).
- Windows masaüstü (`apps/desktop`) — mobil öncelikli.

## Bilinen hatalar / riskler
- Phase 2a, 2b ve 2c cihazda henüz denenmedi (Kotlin köprüleri ve dokunmatik hareketler yalnızca CI'da derlendi).
- Kırpma sırasında klibin orijinal aralığı dışına uzatılan kısım, parmak kalkana kadar önizlemede görünmez.
- Zaman çizelgesinde savurma (fling) ataleti ve kanallar arası klip sürükleme yok.
- Önizlemede bir videodan sonraki videonun ilk karesi çizilene kadar kısa süre önceki kare görünebilir.
- Seçicideki dosya izni geçicidir; kopya hemen yapıldığı için sorun değil, ama "projeye kopyalamadan bağla" modu ileride kalıcı izin (`takePersistableUriPermission`) gerektirecek.
- Platformun çözemediği biçimler (bazı MKV/WEBM/FLAC) "desteklenmeyen dosya" olarak reddedilir; FFmpeg ile çözülecek.
- Flutter 3.47+ `package:flutter/material.dart` için kullanımdan kaldırma bildirimi veriyor (`material_ui`'ye geçiş) — yalnızca bilgi düzeyi, derlemeyi etkilemiyor.
- En büyük mimari risk: çok katmanlı gerçek zamanlı önizleme (Rust compositing + Flutter Texture).

## Derleme durumu
| Hedef | Durum |
|---|---|
| Rust (x86_64 Linux, Android arm64/armv7/x86_64) | ✅ |
| Flutter Android APK | ✅ CI run 46709476693 (dal `phase2c-timeline-edit`): analyze temiz (yalnızca info), 32 uygulama testi geçti |
| Windows | ❌ başlanmadı |

## Test sonuçları
- Rust: 6 birim + 4 FFI testi.
- project_format: + MediaInfo gidiş-dönüş, eski asset'ler, geçersiz meta veri/yol, asset dosya yardımcıları, `.part` temizliği.
- Uygulama: + `clip_edit_test` (kırpma, bölme, taşıma, geri al), `timeline_ops` (uzantı seçimi, ardışık yerleştirme, kilitli kanal, ripple silme, asset kaldırma sonrası geçerli manifest), `ProbedMedia` ayrıştırma, süre biçimi.

## Engeller
- Bu oturumda Flutter/Dart/Android SDK yok (ağ kısıtlı) → derleme ve testler CI'da.

## Sonraki görevler
1. Cihazda dene: içe aktar → zaman çizelgesine ekle → gezin/yakınlaştır → klip seç → iki uçtan kırp → Böl → taşı → sil → geri al/yinele → kaydet/kapat/aç. Dikey telefon videosu, fotoğraf uzatma, arka plana alma.
2. FFmpeg LGPL derleme betiği + CI önbelleği.
3. Dışa aktarma (MediaCodec, tek kanal) — zaman çizelgesinden MP4.
4. Zaman çizelgesi: fling ataleti, klibi sürükleyerek taşıma, kenarlara/oynatma çizgisine mıknatıs.
