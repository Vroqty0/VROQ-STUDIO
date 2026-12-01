# Derleme kılavuzu

## Gereksinimler
| Araç | Sürüm | Not |
|---|---|---|
| Flutter SDK | stable (≥ 3.22) | `flutter doctor` temiz olmalı |
| Android Studio | güncel | SDK Platform + **NDK (Side by side)** |
| JDK | 17 | |
| Rust | stable, `rustup` ile | |
| cargo-ndk | `cargo install cargo-ndk` | betik eksikse kurar |

## Android
```bash
bash scripts/bootstrap_mobile.sh
export ANDROID_NDK_HOME="$HOME/Android/Sdk/ndk/<sürüm>"   # Windows: %LOCALAPPDATA%\Android\Sdk\ndk\<sürüm>
bash scripts/build_rust_android.sh
cd apps/mobile
flutter run                     # bağlı telefon / emülatör
flutter build apk --release     # build/app/outputs/flutter-apk/app-release.apk
```
Windows'ta betikleri Git Bash ile çalıştır.

`build_rust_android.sh` atlanırsa uygulama yine açılır; Ana Sayfa'da "Rust çekirdeği: Yüklenmedi" görünür ve hash/zaman kodu "kullanılamıyor" olur.

## CI
`.github/workflows/android.yml`: Rust clippy+test → project_format testleri → Android platform dosyaları → Rust .so (arm64-v8a, armeabi-v7a, x86_64) → `flutter analyze` + `flutter test` → release APK (artifact).

## İmzalama
Şimdilik release APK debug anahtarıyla imzalanır. Play Store için kendi keystore'unu oluştur; `key.properties` ve `.jks` asla depoya eklenmez (`.gitignore`'da).

## Windows
Phase 1'in masaüstü kısmı henüz başlanmadı.
