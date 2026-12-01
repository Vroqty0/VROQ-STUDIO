# Mimari

## Katmanlar
```
UI (Flutter widget'ları, features/*)          ← iş mantığı içermez
   │  ChangeNotifier dinler, servis çağırır
Domain servisleri (domain/project_service)    ← kurallar, tutarlılık
   │
Veri: ProjectStore (dosya)  ProjectIndexRepository (SQLite)  RustCore (FFI)
```
- **Bağımlılık enjeksiyonu:** `AppServices.init()` tüm bağımlılıkları kurar, `ServicesScope` (InheritedWidget) ile ağaca verir. Global/service-locator yok.
- **Gerçeğin kaynağı:** diskteki `.vroqproj/manifest.json`. SQLite yalnızca hızlı listeleme indeksi ve tercihlerdir. Her açılışta `rescan()` indeksi diskten yeniden kurar; çökme sonrası tutarsızlık kalmaz.
- **Rust çekirdeği:** std-only, C ABI (`engine/rust_core/src/ffi.rs`). Dart tarafı `apps/mobile/lib/core/rust_core.dart`. ABI sürümü uyuşmazsa çekirdek "yüklenmedi" sayılır; sonuçlar Dart'ta taklit edilmez.
- **Neden flutter_rust_bridge değil (şimdilik):** Phase 1 yüzeyi 6 fonksiyon; kod üretimi araç zinciri eklemeye değmez. Yüzey büyüyünce (Phase 2–3: async iş kuyruğu, kare akışı) FRB'ye geçiş değerlendirilecek.

## Bağımlılıklar ve gerekçeleri
| Paket | Neden |
|---|---|
| sqflite | Android'de yerel SQLite, transaction, göç |
| path_provider | Uygulamaya özel belge klasörü (depolama izni gerektirmez) |
| path | Platformdan bağımsız yol birleştirme |
| ffi | dart:ffi için string/bellek yardımcıları |

Rust tarafında üçüncü parti crate yok.

## İleri fazlar için kararlar
- Önizleme ve export **aynı render grafiğini** kullanacak (Rust compositing → Flutter `Texture`).
- Büyük dosya hash'i ve medya işleri arka plan isolate / Rust thread'lerinde yapılacak.
- Masaüstü için aynı `ProjectIndexRepository`, `sqflite_common_ffi` ile çalışacak.
