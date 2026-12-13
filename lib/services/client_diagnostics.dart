import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Fixed diagnostic categories only. Error messages, stacks, routes, account
/// identity and financial values never enter the reporting payload.
class ClientDiagnostics {
  ClientDiagnostics._();
  static final instance = ClientDiagnostics._();
  final List<Map<String, dynamic>> _pending = [];
  Future<void> Function(Map<String, dynamic>)? _save;
  bool _installed = false, _draining = false;
  DateTime? _lastSlowFrame;
  static const release = String.fromEnvironment('APP_RELEASE', defaultValue: '1.0.0');
  void install() {
    if (_installed) return;
    _installed = true;
    final priorFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      record('client_error');
      priorFlutter?.call(details);
    };
    final priorPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      record('unhandled_error');
      return priorPlatform?.call(error, stack) ?? false;
    };
    SchedulerBinding.instance.addTimingsCallback((frames) {
      final slow = frames.where((f) => f.totalSpan.inMilliseconds >= 700);
      if (slow.isEmpty) return;
      final now = DateTime.now();
      if (_lastSlowFrame != null && now.difference(_lastSlowFrame!) < const Duration(minutes: 2)) return;
      _lastSlowFrame = now;
      record('slow_frame', durationMs: slow.map((f) => f.totalSpan.inMilliseconds).reduce((a, b) => a > b ? a : b));
    });
  }
  void record(String kind, {String screen = 'unknown', int durationMs = 0}) {
    if (!const {'client_error','unhandled_error','slow_frame','sync_failed','api_timeout'}.contains(kind) || !const {'unknown','login','home','ledger','approvals','sync'}.contains(screen)) return;
    if (_pending.any((e) => e['kind'] == kind && e['screen'] == screen)) return;
    if (_pending.length >= 20) _pending.removeAt(0);
    _pending.add({'kind':kind,'screen':screen,'platform':kIsWeb?'web':defaultTargetPlatform.name,'release':release,'duration_ms':durationMs.clamp(0,120000)});
    unawaited(_drain());
  }
  void attach(Future<void> Function(Map<String,dynamic>) save) { _save = save; unawaited(_drain()); }
  void detach() { _save = null; }
  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_pending.isNotEmpty && _save != null) {
        final entry = _pending.first;
        try { await _save!(entry); _pending.remove(entry); } catch (_) { break; }
      }
    } finally { _draining = false; }
  }
}
