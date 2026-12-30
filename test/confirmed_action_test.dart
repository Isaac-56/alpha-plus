import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import '../lib/services/confirmed_action.dart';

void main() {
  test('server confirmation unlocks UI before a delayed callable response', () async {
    final events = StreamController<bool>();
    final response = Completer<void>();
    var finished = false;
    final action = runConfirmedAction(confirmations: events.stream, send: () => response.future)
        .then((_) => finished = true);
    events.add(false);
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    events.add(true);
    await action;
    expect(events.hasListener, isFalse);
    response.completeError(StateError('late transport failure'));
    await Future<void>.delayed(Duration.zero);
    await events.close();
  });
  test('a rejected action stays rejected without a server confirmation', () async {
    final events = StreamController<bool>();
    await expectLater(runConfirmedAction(confirmations: events.stream,
      send: () async => throw StateError('not assigned')), throwsStateError);
    expect(events.hasListener, isFalse);
    await events.close();
  });
  test('callable success works when the realtime listener is unavailable', () async {
    final events = StreamController<bool>();
    final response = Completer<void>();
    final action = runConfirmedAction(confirmations: events.stream, send: () => response.future);
    events.addError(StateError('listener unavailable'));
    response.complete();
    await action;
    await events.close();
  });
}
