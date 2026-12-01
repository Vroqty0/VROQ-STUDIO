# DEVELOPMENT_STATUS

_Son güncelleme: 2026-12-01_

## Mevcut faz
**PHASE 1 — FOUNDATION (devam ediyor, Android öncelikli).**
Kabul kriteri: "Uygulama açılır; proje oluşturulur, kaydedilir, yeniden açılır ve güvenle silinir." → Kod tamam, **cihazda doğrulama bekliyor**.

## Tamamlanan (kodu yazıldı + test edildi)
| Özellik | Doğrulama |
|---|---|
| Rust çekirdeği: sürüm/ABI el sıkışması, kare-doğru zaman matematiği, zaman kodu, akışlı SHA-256 | `cargo test`: 10/10 geçti; `cargo clippy -D warnings`: temiz |
| Rust C ABI sözleşmesi | Python ctypes ile Dart'ın çağıracağı imzalarla doğrulandı; 3 MB dosyada SHA-256 `hashlib` ile birebir |

## Yazıldı, henüz derlenmedi/çalıştırılmadı
Geliştirme ortamında Flutter/Dart SDK yoktu; bu kod **derlenmedi ve testleri çalıştırılmadı**. CI (GitHub Actions) ilk çalıştığında doğrulanacak.
- `packages/project_format`: manifest modeli, şema doğrulama, sürüm göçü altyapısı, atomik kayıt (tmp → flush → rename), `.bak` ile çökme kurtarma, çoğaltma, silme, yol güvenliği — 14 birim testi yazıldı.
- `packages/design_system`: siyah/kömür + agresif kırmızı tema, ortak bileşenler.
- `apps/mobile`: 5 sekmeli mobil kabuk (Ana Sayfa, Projeler, Editör, Araçlar, Daha Fazla → YZ, Yayıncı, Ayarlar), SQLite proje indeksi + tercih tablosu (şema göçleri), proje oluştur/aç/yeniden adlandır/çoğalt/sil (onaylı), editörde en-boy/FPS ve kanal kilit/gizle/sessiz ayarlarının kaydı, Rust ile süre zaman kodu ve manifest SHA-256 gösterimi, TR/EN dil altyapısı, gizlilik sayfası.
- Henüz olmayan modüller (Medya Araçları, YZ, Sosyal Yayıncı) çalışıyormuş gibi gösterilmiyor; hangi fazda geleceği yazıyor.

## Eklendi (2026-12-01, yazıldı — derlenmedi)
- Uygulama içi güncelleme: GitHub Releases denetimi, akışlı indirme + ilerleme, Rust ile SHA-256 doğrulama (arka plan isolate), Android yükleyici köprüsü (Kotlin MethodChannel + FileProvider, yalnızca cache/updates), "bilinmeyen uygulama" izni akışı, açılışta otomatik denetim (kapatılabilir), Ana Sayfa'da güncelleme bandı.
- CI: sabit anahtarla imzalama (apksigner), sürüm = 0.1.<run>, `main` push'unda Release yayını.
- `scripts/patch_android.py`: idempotent Android özelleştirmesi (sahte proje üzerinde iki kez çalıştırılıp doğrulandı).

## Bekleyen (Phase 1 içinde)
- Windows masaüstü uygulaması (`apps/desktop`) — kullanıcı mobil öncelik istedi.
- Cihazda uçtan uca doğrulama (oluştur → kaydet → kapat → yeniden aç → sil).
- Uygulama ikonu.

## Bilinen hatalar / riskler
- Dart kodu hiç derlenmedi: ilk CI çalışmasında küçük derleme hataları çıkabilir.
- Release APK şimdilik debug anahtarıyla imzalı (yan yükleme için yeterli, Play Store için değil).
- En büyük mimari risk (doküman B1): çok katmanlı gerçek zamanlı önizleme. Phase 2–3'te Rust tarafında compositing + Flutter Texture gerekecek.

## Derleme durumu
| Hedef | Durum |
|---|---|
| Rust (x86_64 Linux) | ✅ derlendi, test edildi |
| Rust (Android arm64/armv7/x86_64) | ✅ CI'da `cargo-ndk` ile derlendi |
| Flutter Android APK | ✅ CI'da derlendi (run 46691366692, ~24 MB); `flutter analyze` + `flutter test` geçti. Release imzası bekliyor (secret parolası yanlış) |
| Windows | ❌ başlanmadı |

## Test sonuçları
- Rust: 6 birim + 4 FFI testi geçti (gerçekten çalıştırıldı).
- Dart: CI'da çalıştırıldı ve geçti (project_format + app testleri).

## Engeller
- Bu oturumda Flutter SDK ve Android SDK kurulamıyor (ağ kapalı) → APK burada üretilemez.

## Sonraki görevler
1. Depoyu GitHub'a yükleyip CI'ı çalıştırmak; çıkan hataları düzeltmek.
2. APK'yı cihazda kurup Phase 1 kabul kriterini doğrulamak.
3. FFmpeg lisans kararı (LGPL, dinamik bağlama) → Phase 2'den önce.
4. Phase 2: FFmpeg entegrasyonu, medya içe aktarma (MediaStore), meta veri, küçük resim.
