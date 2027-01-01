/// Cast sessions sometimes omit the album or change tag capitalization.
double? cachedTrackTempo(Map<String, double> tempos, String key) {
  final exact = tempos[key];
  if (exact != null) return exact;
  String normalize(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final fields = key.split('|').map(normalize).toList();
  if (fields.length != 3 || fields[0].isEmpty || fields[1].isEmpty) return null;
  double? match;
  for (final entry in tempos.entries) {
    final parts = entry.key.split('|');
    if (parts.length != 3 || normalize(parts[0]) != fields[0] ||
        normalize(parts[1]) != fields[1]) continue;
    final album = normalize(parts[2]);
    if (album.isNotEmpty && fields[2].isNotEmpty && album != fields[2]) continue;
    if (match != null && match != entry.value) return null;
    match = entry.value;
  }
  return match;
}
