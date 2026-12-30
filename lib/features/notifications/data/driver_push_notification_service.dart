import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../../../services/notification_alerts.dart';

/// Keeps the active driver's Firebase Messaging token registered with the
/// dispatch backend. Notification payloads are displayed by Android/iOS while
/// Alpha Plus is backgrounded; the existing Firestore offer stream remains the
/// source of truth for the in-app request card.
class DriverPushNotificationService {
  DriverPushNotificationService({
    FirebaseMessaging? messaging,
    FirebaseFunctions? functions,
  }) : _messagingOverride = messaging,
       _functionsOverride = functions;

  static final DriverPushNotificationService instance =
      DriverPushNotificationService();

  final FirebaseMessaging? _messagingOverride;
  final FirebaseFunctions? _functionsOverride;

  FirebaseMessaging get _messaging =>
      _messagingOverride ?? FirebaseMessaging.instance;
  FirebaseFunctions get _functions =>
      _functionsOverride ??
      FirebaseFunctions.instanceFor(region: 'africa-south1');

  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  String? _driverId;
  String? _registeredToken;
  Timer? _registrationRetryTimer;
  DateTime? _registeredAt;
  Object? _refreshAttempt;

  Future<void> start(String driverId) async {
    final String normalizedDriverId = driverId.trim();
    if (normalizedDriverId.isEmpty) return;
    if (_driverId == normalizedDriverId && _tokenSubscription != null) return;

    await _tokenSubscription?.cancel();
    await _messageSubscription?.cancel();
    await _openedSubscription?.cancel();
    _openedSubscription = null;
    _messageSubscription = null;
    _tokenSubscription = null;
    _driverId = normalizedDriverId;
    _registeredToken = null;
    _registeredAt = null;
    _registrationRetryTimer?.cancel();
    _registrationRetryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      final DateTime? registeredAt = _registeredAt;
      if (registeredAt == null ||
          DateTime.now().difference(registeredAt) >=
              const Duration(minutes: 5)) {
        unawaited(refreshRegistration());
      }
    });

    try {
      final NotificationSettings settings = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      // Keep token and tap listeners installed even if permission was denied.
      // A later Settings change is handled by the registration retry.
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('Ride notifications are disabled in device settings.');
      }
      await _messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
      _messageSubscription = FirebaseMessaging.onMessage.listen((
        RemoteMessage message,
      ) {
        if (_driverId != normalizedDriverId) return;
        final bool rideOffer = message.data['type'] == 'ride_offer';
        // The authenticated Firestore offer layer owns foreground ride audio.
        if (rideOffer) return;
        final String eventId = message.data['eventId'] ??
                  message.messageId ??
                  'update:${message.sentTime}';
        unawaited(
          NotificationAlerts.show(
            eventId: eventId,
            title: message.notification?.title ?? 'Alpha Plus update',
            body: message.notification?.body ?? '',
            urgent: false,
          ),
        );
      });
      void opened(RemoteMessage message) {
        if (_driverId != normalizedDriverId || message.data['type'] != 'ride_offer') return;
        final eventId = message.data['eventId'];
        if (eventId != null) unawaited(NotificationAlerts.markSystemDelivered(eventId));
        // The shell's live Firestore stream displays only an authorized, pending offer.
      }
      _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen(opened);
      unawaited(_messaging.getInitialMessage().then<void>((initial) {
        if (initial != null) opened(initial);
      }).catchError((Object error) {
        debugPrint('Unable to read notification launch: $error');
      }));
      _tokenSubscription = _messaging.onTokenRefresh.listen(
        (String refreshedToken) {
          if (_driverId != normalizedDriverId) return;
          _registeredAt = null;
          unawaited(
            _register(
              normalizedDriverId,
              refreshedToken,
              force: true,
            ).catchError((Object error) {
              debugPrint('Unable to refresh driver push token: $error');
            }),
          );
        },
        onError: (Object error) {
          debugPrint('Driver push token stream failed: $error');
        },
      );
      await refreshRegistration();
    } on Object catch (error) {
      debugPrint('Unable to enable driver ride notifications: $error');
    }
  }

  Future<void> _register(
    String driverId,
    String token, {
    bool force = false,
  }) async {
    if (_driverId != driverId || (!force && token == _registeredToken)) return;
    await _functions.httpsCallable('registerDriverPushToken').call<void>(
      <String, dynamic>{'token': token},
    );
    if (_driverId == driverId) {
      _registeredToken = token;
      _registeredAt = DateTime.now();
    }
  }

  Future<void> refreshRegistration() async {
    final String? driverId = _driverId;
    if (driverId == null || _refreshAttempt != null) return;
    final Object attempt = Object();
    _refreshAttempt = attempt;
    try {
      final NotificationSettings settings = await _messaging
          .getNotificationSettings()
          .timeout(const Duration(seconds: 10));
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      final String? token = await _messaging.getToken().timeout(
        const Duration(seconds: 10),
      );
      if (token != null &&
          token.trim().isNotEmpty &&
          identical(_refreshAttempt, attempt)) {
        await _register(
          driverId,
          token.trim(),
          force: true,
        ).timeout(const Duration(seconds: 10));
      }
    } on Object catch (error) {
      if (identical(_refreshAttempt, attempt)) _registeredAt = null;
      debugPrint('Unable to refresh driver notification registration: $error');
    } finally {
      if (identical(_refreshAttempt, attempt)) _refreshAttempt = null;
    }
  }

  Future<void> stop({bool unregister = false}) async {
    final String? token = _registeredToken;
    _driverId = null;
    _registeredToken = null;
    _registeredAt = null;
    _refreshAttempt = null;
    _registrationRetryTimer?.cancel();
    _registrationRetryTimer = null;
    await _tokenSubscription?.cancel();
    _tokenSubscription = null;
    await _messageSubscription?.cancel();
    await _openedSubscription?.cancel();
    _openedSubscription = null;
    _messageSubscription = null;

    if (!unregister || token == null) return;
    try {
      await _functions.httpsCallable('unregisterDriverPushToken').call<void>(
        <String, dynamic>{'token': token},
      );
    } on Object catch (error) {
      debugPrint('Unable to unregister driver push token: $error');
    }
  }
}
