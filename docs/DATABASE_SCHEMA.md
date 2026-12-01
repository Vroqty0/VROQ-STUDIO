# SQLite şeması — v1

Dosya: `<uygulama belgeleri>/VROQ/vroq.db`. Proje içeriği burada tutulmaz; yalnızca indeks ve uygulama meta verisi.

| Tablo | Amaç |
|---|---|
| `projects` | Hızlı listeleme indeksi: id, name, created_at, modified_at, last_opened_at, width, height, fps_num, fps_den, aspect. Her açılışta diskten yeniden kurulur. |
| `preferences` | key/value tercihler (ör. `ui.language`). |
| `export_history` | Phase 2'de doldurulacak. |
| `cache_entries` | Phase 2'de doldurulacak (küçük resim, dalga formu, proxy). |

Zamanlar epoch milisaniye (UTC). Göçler `AppDatabase._migrations` listesinde; i. eleman v(i)→v(i+1). Var olan göç asla değiştirilmez. API anahtarları **asla** SQLite'a yazılmaz (Android Keystore, Phase 4).
