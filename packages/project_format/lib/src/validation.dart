/// Reasons a project name can be rejected. The UI maps these to localized text.
enum ProjectNameError { empty, tooLong, invalidCharacters }

const int kMaxProjectNameLength = 80;

final RegExp _forbidden = RegExp(r'[\u0000-\u001F\u007F<>:"/\\|?*]');

/// Returns null when [name] is acceptable after trimming.
ProjectNameError? validateProjectName(String name) {
  final t = name.trim();
  if (t.isEmpty) return ProjectNameError.empty;
  if (t.length > kMaxProjectNameLength) return ProjectNameError.tooLong;
  if (_forbidden.hasMatch(t)) return ProjectNameError.invalidCharacters;
  return null;
}

/// Width/height must be even (H.264 4:2:0 requirement) and within sane bounds.
bool isValidDimension(int v) => v >= 16 && v <= 8192 && v.isEven;

/// True for a non-empty, forward-slash path that stays inside its base
/// folder: no absolute path, drive letter, backslash, empty, `.` or `..`
/// segment.
bool isSafeRelativePath(String rel) {
  if (rel.isEmpty || rel.startsWith('/') || rel.contains('\\')) return false;
  if (rel.contains(':')) return false; // C:\ or URI schemes
  for (final seg in rel.split('/')) {
    if (seg.isEmpty || seg == '.' || seg == '..') return false;
  }
  return true;
}
