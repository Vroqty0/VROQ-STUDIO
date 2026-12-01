# VROQ STUDIO

Yerel öncelikli (local-first), çapraz platform video düzenleme ve içerik üretim uygulaması.
Flutter (arayüz) + Rust (performans çekirdeği) + SQLite (yerel indeks). Hesap, bulut ve gömülü yapay zekâ modeli yok.

**Durum:** Phase 2 (Medya) kod olarak tamam, cihaz testi bekliyor — Android uygulaması önceliklidir. Ayrıntı: [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)

## Telefonda çalıştırma — en kısa yol

### A) Bilgisayar olmadan (GitHub Actions ile APK)
1. Bu klasörü bir GitHub deposuna yükle (`main` dalına push).
2. Depoda **Actions → Android APK** iş akışı otomatik çalışır (~10–15 dk).
3. Bittiğinde çalışmanın sayfasındaki **Artifacts → vroq-studio-apk** dosyasını telefondan indir, zip'i aç, `app-release.apk`'yı kur
   (Android “bilinmeyen kaynaklardan yükleme” izni ister).

### Uygulama içi güncelleme
`main` dalına her push'ta CI, sabit VROQ imza anahtarıyla imzalı bir APK üretir ve `build-<n>` etiketiyle GitHub Release olarak yayınlar.
Uygulama açılışta (Ayarlar'dan kapatılabilir) son sürümü denetler; **Ayarlar → Uygulama güncellemeleri → İndir ve kur** ile
APK'yı indirir, SHA-256 ile doğrular ve Android yükleyicisini açar.
Koşullar: depo **herkese açık** olmalı (uygulamaya erişim anahtarı gömülmez) ve depoda `VROQ_SIGNING_PASSWORD` secret'ı tanımlı olmalı.
İmza anahtarı depoda yalnızca şifreli (`apps/mobile/signing/release.jks.enc`) durur; parola kaybolursa mevcut kurulumlar artık güncellenemez.

### B) Bilgisayarla (USB ile telefona)
Gerekenler: Flutter SDK (stable), Android Studio (SDK + NDK), Rust (`rustup`), JDK 17.
```bash
bash scripts/bootstrap_mobile.sh          # android/ klasörünü üretir, paketleri indirir
export ANDROID_NDK_HOME=~/Android/Sdk/ndk/<sürüm>
bash scripts/build_rust_android.sh        # Rust çekirdeğini .so olarak derler
cd apps/mobile && flutter run             # telefon USB hata ayıklama açıkken
```
Ayrıntılar: [docs/BUILD_GUIDE.md](docs/BUILD_GUIDE.md)

## Depo yapısı
```
apps/mobile/            Android uygulaması (Flutter)
packages/design_system/ Renkler, tema, ortak bileşenler
packages/project_format/ .vroq proje formatı (saf Dart, testli)
engine/rust_core/       Rust çekirdeği (C ABI, dart:ffi ile çağrılır)
scripts/                Kurulum / derleme betikleri
docs/                   Mimari, format, şema, derleme, test belgeleri
.github/workflows/      APK üreten CI
```
`apps/desktop`, `services/`, `backend/` ilgili fazlarda eklenecek; boş klasör olarak eklenmedi.
