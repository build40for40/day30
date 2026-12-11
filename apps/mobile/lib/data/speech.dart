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

  /// Starts listening. Each event is everything heard since this call, so a
  /// later event replaces the earlier one. The stream closes when listening
  /// ends: after [stop], or when the phone stops by itself on a long pause.
  /// It carries an error when the phone gives up.
  Stream<String> listen();

  /// Stops listening. The last words may still arrive before the stream
  /// closes.
  Future<void> stop();
}

/// [Speech] through the `speech_to_text` plugin: `SFSpeechRecognizer` on
/// iOS and `SpeechRecognizer` on Android.
class PhoneSpeech implements Speech {
  PhoneSpeech({SpeechToText? plugin, this.onDevice = false})
    : _plugin = plugin ?? SpeechToText();

  final SpeechToText _plugin;

  /// True keeps the audio on the phone, and fails on phones that can't
  /// recognise speech without their maker's servers.
  final bool onDevice;

  bool _ready = false;
  StreamController<String>? _heard;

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
    final heard = _heard = StreamController<String>();
    _start(heard);
    return heard.stream;
  }

  Future<void> _start(StreamController<String> heard) async {
    try {
      await _plugin.listen(
        onResult: (result) {
          if (!heard.isClosed) heard.add(result.recognizedWords);
        },
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
          onDevice: onDevice,
        ),
      );
    } on Exception catch (error) {
      if (!heard.isClosed) heard.addError(error);
      if (identical(_heard, heard)) _close();
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _plugin.stop();
    } on Exception {
      _close();
    }
  }

  void _status(String status) {
    if (status == SpeechToText.doneStatus) _close();
  }

  void _error(SpeechRecognitionError error) {
    final heard = _heard;
    if (heard == null || heard.isClosed) return;
    // Silence isn't a failure: the creator just hasn't said anything yet.
    if (error.errorMsg != 'error_no_match' &&
        error.errorMsg != 'error_speech_timeout') {
      heard.addError(error);
    }
    _close();
  }

  void _close() {
    _heard?.close();
    _heard = null;
  }
}

/// A [Speech] for tests: set [readiness], then [say] what the creator says.
class FakeSpeech implements Speech {
  FakeSpeech({this.readiness = SpeechReadiness.ready});

  SpeechReadiness readiness;
  int prepares = 0;
  int stops = 0;
  StreamController<String>? _heard;

  bool get listening => _heard != null;

  @override
  Future<SpeechReadiness> prepare() async {
    prepares++;
    return readiness;
  }

  @override
  Stream<String> listen() {
    _heard?.close();
    final heard = _heard = StreamController<String>();
    return heard.stream;
  }

  /// The running transcript so far, as the phone would report it.
  void say(String words) => _heard!.add(words);

  /// The phone gives up, as it does when recognition breaks mid-sentence.
  void fail() {
    _heard!.addError(StateError('speech failed'));
    _end();
  }

  /// The phone stops by itself, as it does on a long pause.
  void pause() => _end();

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
