String _two(int v) => v.toString().padLeft(2, '0');

/// Local date/time as dd.MM.yyyy HH:mm (no intl dependency needed yet).
String formatDateTime(DateTime d) {
  final l = d.toLocal();
  return '${_two(l.day)}.${_two(l.month)}.${l.year} ${_two(l.hour)}:${_two(l.minute)}';
}

String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return i == 0 ? '$bytes B' : '${v.toStringAsFixed(1)} ${units[i]}';
}

/// Duration as m:ss or h:mm:ss (used when the Rust core is unavailable and
/// for media that is not on the timeline grid). With [tenths], m:ss.d.
String formatDurationUs(int us, {bool tenths = false}) {
  final t = tenths ? (us / 100000).round() : (us / 1000000).round() * 10;
  final totalSec = t ~/ 10;
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final sec = totalSec % 60;
  final main = h > 0 ? '$h:${_two(m)}:${_two(sec)}' : '$m:${_two(sec)}';
  return tenths ? '$main.${t % 10}' : main;
}
