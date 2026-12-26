import 'dart:async';

import 'package:flutter/widgets.dart';

import 'oda_backend.dart';

/// Keeps the room presence alive while a game screen is open and follows host handoff.
class RoomPresenceService with WidgetsBindingObserver {
  RoomPresenceService({
    required this.roomId,
    required bool initialIsHost,
    required this.onHostChanged,
    this.onResumed,
  }) : _isHost = initialIsHost {
    WidgetsBinding.instance.addObserver(this);
    _sendHeartbeat();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _sendHeartbeat());
  }

  final String roomId;
  final void Function(bool isHost) onHostChanged;
  final Future<void> Function()? onResumed;
  Timer? _timer;
  bool _isHost;
  bool _busy = false;
  bool _disposed = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshAfterResume());
  }

  Future<void> _refreshAfterResume() async {
    await _sendHeartbeat();
    if (!_disposed) await onResumed?.call();
  }

  Future<void> _sendHeartbeat() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final result = await OdaBackend.heartbeatRoom(roomId);
      final isHost = result['is_host'] == true;
      if (!_disposed && isHost != _isHost) {
        _isHost = isHost;
        onHostChanged(isHost);
      }
    } catch (_) {
      // The next heartbeat retries after a temporary connection loss.
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
  }
}
