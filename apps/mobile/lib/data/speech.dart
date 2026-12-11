import 'dart:async';

import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Whether the phone can turn speech into words for us right now.
enum SpeechReadiness {
  ready,

  /// The creator said no to the mic or to speech recognition.
  denied,

  /// The phone has no speech recognition, or it's switched off.
  unavailable,
}

/// The phone's own speech to text. Nothing here talks to our server or to a
/// cloud speech service of ours, so there are no keys in the app.
abstract interface class Speech {
  /// Checks the phone can listen, asking for the mic and speech recognition
  /// the first time. Call it when the creator taps the mic, not before.
  Future<SpeechReadiness> prepare();

  /// Starts listening, and keeps listening until [stop], through pauses and
  /// however long the creator talks. Each event is everything heard since
  /// this call, so a later event replaces the earlier one. The stream closes
  /// after [stop], or carries an error and closes when the phone gives up.
  Stream<String> listen();

  /// Stops listening. The last words may still arrive before the stream
  /// closes.
  Future<void> stop();
}

/// [Speech] through the `speech_to_text` plugin: `SFSpeechRecognizer` on
/// iOS and `SpeechRecognizer` on Android. Both end a recognition session by
/// themselves on a pause or after a while, so this starts a new one each
/// time until [stop] and joins up what each one heard.
class PhoneSpeech implements Speech {
  PhoneSpeech({SpeechToText? plugin, this.onDevice = false})
    : _plugin = plugin ?? SpeechToText();

  /// What the phone reports when a session ends with nothing really wrong:
  /// silence, or a recogniser still busy with the last session.
  static const _carryOn = {
    'error_no_match',
    'error_speech_timeout',
    'error_busy',
    'error_client',
    'error_retry',
    'error_request_cancelled',
    'error_speech_recognizer_already_active',
  };

  static const _listenFor = Duration(minutes: 10);

  /// On Android this is also how long the plugin waits after the creator
  /// stops talking before it says the session is over, and the mic is deaf
  /// until the next one starts, so it stays short.
  static const _pauseFor = Duration(seconds: 3);

  /// A session that ends this soon having heard nothing is a stumble, and
  /// this many in a row means the recogniser is broken.
  static const _stumble = Duration(seconds: 1);
  static const _stumblesBeforeGivingUp = 5;
  static const _breather = Duration(milliseconds: 250);

  /// How long to wait for the plugin to say a session is done once the mic
  /// has gone quiet, before starting the next one anyway.
  static const _lateDone = Duration(seconds: 3);

  final SpeechToText _plugin;

  /// True keeps the audio on the phone, and fails on phones that can't
  /// recognise speech without their maker's servers.
  final bool onDevice;

  bool _ready = false;
  _Dictation? _now;

  @override
  Future<SpeechReadiness> prepare() async {
    if (_ready) return SpeechReadiness.ready;
    try {
      _ready = await _plugin.initialize(onStatus: _status, onError: _error);
      if (_ready) return SpeechReadiness.ready;
      return await _plugin.hasPermission
          ? SpeechReadiness.unavailable
          : SpeechReadiness.denied;
    } on Exception {
      return SpeechReadiness.unavailable;
    }
  }

  @override
  Stream<String> listen() {
    _close();
    final dictation = _now = _Dictation();
    _session(dictation);
    return dictation.heard.stream;
  }

  Future<void> _session(_Dictation dictation) async {
    if (!identical(_now, dictation)) return;
    final session = dictation.startSession();
    try {
      await _plugin.listen(
        onResult: (result) => dictation.hear(result.recognizedWords),
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          partialResults: true,
          onDevice: onDevice,
          listenFor: _listenFor,
          pauseFor: _pauseFor,
        ),
      );
    } on Exception catch (error) {
      dictation.lastError = error;
      return _ended(dictation, session);
    }
    if (!_plugin.isListening) _ended(dictation, session);
  }

  void _ended(_Dictation dictation, int session) {
    if (!identical(_now, dictation) || !dictation.endSession(session)) return;
    if (dictation.stopping) return _close();
    if (dictation.stumbles >= _stumblesBeforeGivingUp) {
      _now = null;
      return dictation.fail(
        dictation.lastError ?? StateError('The recogniser keeps stopping'),
      );
    }
    dictation.next = Timer(
      _breather * dictation.stumbles,
      () => _session(dictation),
    );
  }

  @override
  Future<void> stop() async {
    final dictation = _now;
    if (dictation == null) return;
    dictation.stopping = true;
    if (!dictation.inSession) return _close();
    try {
      await _plugin.stop();
    } on Exception {
      _close();
    }
  }

  void _status(String status) {
    final dictation = _now;
    if (dictation == null) return;
    final session = dictation.session;
    if (status == SpeechToText.doneStatus) {
      _ended(dictation, session);
    } else if (status == SpeechToText.notListeningStatus) {
      dictation.lateDone?.cancel();
      dictation.lateDone = Timer(_lateDone, () => _ended(dictation, session));
    }
  }

  void _error(SpeechRecognitionError error) {
    final dictation = _now;
    if (dictation == null) return;
    if (_carryOn.contains(error.errorMsg)) {
      dictation.lastError = error;
      return;
    }
    _now = null;
    dictation.fail(error);
    unawaited(_plugin.cancel().catchError((_) {}));
  }

  void _close() {
    _now?.close();
    _now = null;
  }
}

/// One go at the mic, from [PhoneSpeech.listen] to the stream closing,
/// across as many of the phone's recognition sessions as it takes.
class _Dictation {
  final heard = StreamController<String>();
  final _sinceStart = Stopwatch();
  String _kept = '';
  String _words = '';
  int session = 0;
  bool inSession = false;
  bool stopping = false;
  int stumbles = 0;
  Object? lastError;
  Timer? next;
  Timer? lateDone;

  int startSession() {
    inSession = true;
    _words = '';
    _sinceStart
      ..reset()
      ..start();
    return ++session;
  }

  void hear(String words) {
    if (heard.isClosed) return;
    _words = words;
    heard.add(_joined(_kept, words));
  }

  /// Ends [session] if it's the one running, and says whether it was.
  bool endSession(int session) {
    if (session != this.session || !inSession) return false;
    inSession = false;
    lateDone?.cancel();
    final stumbled =
        _words.isEmpty && _sinceStart.elapsed < PhoneSpeech._stumble;
    stumbles = stumbled ? stumbles + 1 : 0;
    if (!stumbled) lastError = null;
    _kept = _joined(_kept, _words);
    return true;
  }

  void fail(Object error) {
    if (!heard.isClosed) heard.addError(error);
    close();
  }

  void close() {
    next?.cancel();
    lateDone?.cancel();
    heard.close();
  }
}

String _joined(String kept, String words) =>
    [kept, words].where((part) => part.isNotEmpty).join(' ');

/// A [Speech] for tests: set [readiness], then [say] what the creator says.
class FakeSpeech implements Speech {
  FakeSpeech({this.readiness = SpeechReadiness.ready});

  SpeechReadiness readiness;
  int prepares = 0;
  int stops = 0;
  StreamController<String>? _heard;
  String _kept = '';
  String _said = '';

  bool get listening => _heard != null;

  @override
  Future<SpeechReadiness> prepare() async {
    prepares++;
    return readiness;
  }

  @override
  Stream<String> listen() {
    _heard?.close();
    _kept = '';
    _said = '';
    final heard = _heard = StreamController<String>();
    return heard.stream;
  }

  /// What the phone has heard since it last paused.
  void say(String words) {
    _said = words;
    _heard!.add(_joined(_kept, words));
  }

  /// The phone gives up, as it does when recognition breaks mid-sentence.
  void fail() {
    _heard!.addError(StateError('speech failed'));
    _end();
  }

  /// The phone ends a session by itself on a pause. Listening carries on,
  /// and the next [say] adds to what was heard before.
  void pause() {
    _kept = _joined(_kept, _said);
    _said = '';
  }

  @override
  Future<void> stop() async {
    stops++;
    _end();
  }

  void _end() {
    _heard?.close();
    _heard = null;
  }
}
