# .vroq proje formatı — v1

## Klasör düzeni (çalışma kopyası)
```
<projects>/<id>.vroqproj/
  manifest.json       güncel manifest (gerçeğin kaynağı)
  manifest.json.bak   son geçerli manifest (kurtarma)
  assets/             projeye kopyalanan medya (Full Project Package)
  cache/              küçük resim/dalga formu/proxy (çoğaltmada kopyalanmaz)
```
`id`: 32 karakter küçük harf hex. Bu kalıba uymayan id ile yol oluşturulmaz (path traversal koruması).

## Manifest alanları
`format: "vroq"`, `formatVersion`, `id`, `name`, `createdAt`, `modifiedAt` (ISO-8601 UTC),
`timeline {width, height, fpsNum, fpsDen, aspect}`, `tracks[] {id, kind, name, locked, hidden, muted, clips[]}`,
`clips[] {id, assetId, startUs, sourceInUs, durationUs}` (zaman: tamsayı mikrosaniye),
`assets[] {id, kind, relativePath, sha256?, sizeBytes?, name?, media?}`, `export {preset, container, videoCodec, audioCodec, ...}`.

`media {durationUs?, width?, height?, rotation?, frameRate?, videoCodec?, audioCodec?, sampleRate?, channels?, bitrateBps?, mimeType?}` — içe aktarmada okunan teknik bilgi; tümü isteğe bağlı (eski dosyalar aynen açılır, sürüm artırımı gerekmedi). `width/height` kodlanmış boyuttur; ekranda `rotation` uygulanır.

İçe aktarılan medya `assets/<assetId>.<uzantı>` olarak kopyalanır (asıl adı `name` alanında). Kopya önce `.part` dosyasına yazılır, sonra yeniden adlandırılır; yarım kalan `.part` dosyaları proje açılırken silinir. Küçük resimler `cache/thumbs/<assetId>.jpg` (yeniden üretilebilir önbellek). Aynı SHA-256'ya sahip dosya ikinci kez eklenmez. Medya kaldırılırken önce manifest kaydedilir, dosyalar sonra silinir.

Doğrulama: çözünürlük çift sayı ve 16–8192; asset yolu göreli ve proje içinde (`..`, `.`, boş parça, `\\`, `:` yasak); her clip var olan bir asset'e işaret eder.

## Kayıt güvenliği
1. Yeni içerik `manifest.json.tmp`'ye yazılır ve flush edilir.
2. Geri okunup ayrıştırılır (bozuk yazım diske geçmez).
3. Mevcut manifest **geçerliyse** `.bak`'a kopyalanır (bozuk dosya iyi yedeğin üstüne yazılmaz).
4. `tmp` atomik olarak `manifest.json` üzerine taşınır.

Yüklemede ana dosya bozuksa `.bak` geri yüklenir ve kullanıcıya bildirilir; ikisi de bozuksa proje "okunamıyor" olarak listelenir (sessizce gizlenmez).

## Sürüm politikası
- Eski sürümler `migrateManifestJson` adımlarıyla yükseltilir.
- Daha yeni sürüm dosyaları reddedilir (`UnsupportedFormatVersion`), asla üzerine yazılmaz.

## Planlanan
Taşınabilir paket: zip tabanlı `.vroq` (Phase 6) — "Full Project Package" ve "Project Only" modları.
