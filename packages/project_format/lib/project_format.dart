/// VROQ STUDIO project format (.vroq).
///
/// A project lives in a folder named `<id>.vroqproj` containing:
/// - `manifest.json`      current manifest (source of truth)
/// - `manifest.json.bak`  last known-good manifest (used for recovery)
/// - `assets/`            media copied into the project (Full Project Package)
///
/// See docs/PROJECT_FORMAT.md.
library;

export 'src/ids.dart';
export 'src/manifest.dart';
export 'src/migration.dart';
export 'src/project_store.dart';
export 'src/validation.dart';
