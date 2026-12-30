import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One audible alert per event, including duplicate push/live-feed deliveries.
class NotificationAlerts {
  static const MethodChannel _channel = MethodChannel('alpha/notifications');
  static final Set<String> _delivered = <String>{};

  static String? _activeOffer;
  static final Set<String> _systemDelivered = <String>{};

  static Future<void> markSystemDelivered(String eventId) async {
    _systemDelivered.add(eventId);
    if (_systemDelivered.length > 200) _systemDelivered.remove(_systemDelivered.first);
    if (_activeOffer == eventId) await stopOffer();
  }

  static Future<void> startOffer({required String eventId, required DateTime expiresAt}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (_activeOffer == eventId || _systemDelivered.contains(eventId)) return;
    final remaining = expiresAt.difference(DateTime.now()).inMilliseconds;
    if (remaining <= 0) { await stopOffer(); return; }
    _activeOffer = eventId;
    try {
      await _channel.invokeMethod<void>('startOffer', <String, Object>{
        'eventId': eventId, 'remainingMs': remaining,
      });
    } on PlatformException {
      if (_activeOffer == eventId) _activeOffer = null;
    } on MissingPluginException {
      if (_activeOffer == eventId) _activeOffer = null;
    }
  }

  static Future<void> stopOffer() async {
    if (_activeOffer == null) return;
    _activeOffer = null;
    try { await _channel.invokeMethod<void>('stopOffer'); }
    on PlatformException { /* UI actions must remain available without audio. */ }
    on MissingPluginException { /* Unsupported platform. */ }
  }

  static Future<void> show({
    required String eventId,
    required String title,
    required String body,
    bool urgent = false,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!_delivered.add(eventId)) return;
    if (_delivered.length > 200) _delivered.remove(_delivered.first);
    try {
      await _channel.invokeMethod<void>('show', <String, Object>{
        'eventId': eventId,
        'title': title,
        'body': body,
        'urgent': urgent,
      });
    } on PlatformException catch (error) {
      _delivered.remove(eventId);
      debugPrint('Notification alert unavailable: ${error.code}');
    } on MissingPluginException {
      _delivered.remove(eventId);
    }
  }
}

