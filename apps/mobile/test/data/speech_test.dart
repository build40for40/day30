import 'package:day30/data/speech.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

void main() {
  late FakePlugin plugin;
  late PhoneSpeech speech;
  late List<String> heard;
  late List<Object> errors;
  late bool closed;

  Future<void> startListening() async {
    plugin = FakePlugin();
    speech = PhoneSpeech(plugin: plugin);
    heard = [];
    errors = [];
    closed = false;
    expect(await speech.prepare(), SpeechReadiness.ready);
    speech.listen().listen(
      heard.add,
      onError: errors.add,
      onDone: () => closed = true,
    );
  }

  // testWidgets for its fake timers, so restarts happen without waiting.
  testWidgets('keeps listening when the phone ends a session on a pause', (
    tester,
  ) async {
    await startListening();
    await tester.pump();
    plugin.hear('Matcha run');

    plugin.endSession(error: 'error_speech_timeout');
    await tester.pump(const Duration(seconds: 1));
    plugin.hear('then the gym');
    await tester.pump();

    expect(plugin.listens, 2);
    expect(heard.last, 'Matcha run then the gym');
    expect(errors, isEmpty);
    expect(closed, isFalse);
  });

  testWidgets('stop ends it for good, with the last words in', (tester) async {
    await startListening();
    await tester.pump();
    plugin.hear('Matcha run');

    await speech.stop();
    plugin.hear('Matcha run then the gym');
    plugin.endSession();
    await tester.pump(const Duration(seconds: 5));

    expect(plugin.stops, 1);
    expect(heard.last, 'Matcha run then the gym');
    expect(closed, isTrue);
    expect(plugin.listens, 1);
  });

  testWidgets('a real failure ends listening with an error', (tester) async {
    await startListening();
    await tester.pump();

    plugin.endSession(error: 'error_permission');
    await tester.pump(const Duration(seconds: 5));

    expect(errors.single, isA<SpeechRecognitionError>());
    expect(closed, isTrue);
    expect(plugin.listens, 1);
  });

  testWidgets('gives up when the recogniser keeps stopping straight away', (
    tester,
  ) async {
    await startListening();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 2));
      if (plugin.listening) plugin.endSession(error: 'error_busy');
    }

    expect(plugin.listens, 5);
    expect(errors.single, isA<SpeechRecognitionError>());
    expect(closed, isTrue);
  });
}

/// The plugin as Android drives it: a session ends with "notListening" and
/// "done", and only then any error.
class FakePlugin extends Fake implements SpeechToText {
  SpeechStatusListener? _onStatus;
  SpeechErrorListener? _onError;
  SpeechResultListener? _onResult;
  bool listening = false;
  int listens = 0;
  int stops = 0;

  @override
  bool get isListening => listening;

  @override
  Future<bool> initialize({
    SpeechErrorListener? onError,
    SpeechStatusListener? onStatus,
    debugLogging = false,
    Duration finalTimeout = SpeechToText.defaultFinalTimeout,
    List<SpeechConfigOption>? options,
  }) async {
    _onError = onError;
    _onStatus = onStatus;
    return true;
  }

  @override
  Future<void> listen({
    SpeechResultListener? onResult,
    Duration? listenFor,
    Duration? pauseFor,
    String? localeId,
    SpeechSoundLevelChange? onSoundLevelChange,
    cancelOnError = false,
    partialResults = true,
    onDevice = false,
    ListenMode listenMode = ListenMode.confirmation,
    sampleRate = 0,
    SpeechListenOptions? listenOptions,
  }) async {
    listens++;
    _onResult = onResult;
    listening = true;
    _onStatus!(SpeechToText.listeningStatus);
  }

  /// The session ends when the test says, so last words can land first.
  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> cancel() async => listening = false;

  void hear(String words) => _onResult!(
    SpeechRecognitionResult([
      SpeechRecognitionWords(words, null, 1),
    ], ResultType.partial.value),
  );

  void endSession({String? error}) {
    listening = false;
    _done();
    if (error != null) _onError!(SpeechRecognitionError(error, true));
  }

  void _done() {
    _onStatus!(SpeechToText.notListeningStatus);
    _onStatus!(SpeechToText.doneStatus);
  }
}
