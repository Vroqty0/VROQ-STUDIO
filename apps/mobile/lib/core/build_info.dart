/// Values injected at build time by CI with --dart-define.
/// Local `flutter run` builds get the defaults (build 0, updates disabled).
abstract final class BuildInfo {
  /// Monotonic build number (GitHub Actions run number).
  static const int buildNumber = int.fromEnvironment('VROQ_BUILD');

  static const String version =
      String.fromEnvironment('VROQ_VERSION', defaultValue: '0.1.0-dev');

  /// "owner/repo" whose GitHub Releases provide updates. Empty = disabled.
  static const String updateRepo = String.fromEnvironment('VROQ_UPDATE_REPO');

  static bool get updatesEnabled => updateRepo.isNotEmpty && buildNumber > 0;
}
