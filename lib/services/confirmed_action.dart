import 'dart:async';

/// A server-confirmed snapshot may beat the callable response back to the UI.
/// Never treat an optimistic local write or a button tap as confirmation.
Future<void> runConfirmedAction({
  required Stream<bool> confirmations,
  required Future<void> Function() send,
}) async {
  final confirmed = Completer<void>();
  final subscription = confirmations.listen((value) {
    if (value && !confirmed.isCompleted) confirmed.complete();
  }, onError: (Object error) { /* The callable remains the fallback. */ });
  try {
    await Future.any<void>([Future<void>.sync(send), confirmed.future]);
  } finally {
    await subscription.cancel();
  }
}
