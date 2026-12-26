String? extractOdaRoomCode(String? rawValue) {
  if (rawValue == null || rawValue.trim().isEmpty) return null;
  final raw = rawValue.trim();
  final uri = Uri.tryParse(raw);
  final candidate = uri != null && uri.hasQuery
      ? (uri.queryParameters['code'] ?? raw)
      : raw;
  final code = candidate.trim().toUpperCase();
  if (!RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$').hasMatch(code)) {
    return null;
  }
  return code;
}
