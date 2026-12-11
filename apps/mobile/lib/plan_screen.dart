import 'dart:async';

import 'package:flutter/material.dart';

import 'data/database.dart';
import 'data/memories_repository.dart';
import 'data/speech.dart';
import 'template_picker.dart' show templateSize;
import 'templates.dart';
import 'theme.dart';

/// Where the creator says what they want to film, between picking a
/// template and seeing its grid. It only captures the plan: [onDone] hands
/// it to the caller, who keeps it and builds the shots.
class PlanScreen extends StatefulWidget {
  const PlanScreen({
    super.key,
    required this.template,
    required this.speech,
    required this.memories,
    required this.onDone,
    this.initialPlan,
  });

  final Template template;
  final Speech speech;
  final MemoriesRepository memories;

  /// Called once with the plan, trimmed, or with null when the creator
  /// skipped or left it empty.
  final ValueChanged<String?> onDone;

  /// A plan already kept with the project, when coming back to change it.
  final String? initialPlan;

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  static const _micOff =
      "Shotlist can't use the mic yet. Turn on the mic and speech "
      'recognition in Settings, or type your plan here.';
  static const _noSpeech =
      "This phone can't turn speech into words right now. Type your plan "
      'here instead.';
  static const _lostIt = "Didn't catch that. Tap the mic and go again.";

  late final _plan = TextEditingController(text: widget.initialPlan);
  late final Future<List<Memory>> _memories = widget.memories.all();

  StreamSubscription<String>? _hearing;
  Completer<void>? _heardAll;
  bool _starting = false;
  bool _leaving = false;
  bool _typing = false;
  String? _message;

  bool get _listening => _hearing != null;

  @override
  void dispose() {
    if (_listening) unawaited(widget.speech.stop());
    _hearing?.cancel();
    _plan.dispose();
    super.dispose();
  }

  Future<void> _tapMic() async {
    if (_starting || _leaving) return;
    if (_listening) return _stop();
    _starting = true;
    final readiness = await widget.speech.prepare();
    _starting = false;
    if (!mounted) return;
    switch (readiness) {
      case SpeechReadiness.denied:
        setState(() => _cantListen(_micOff));
      case SpeechReadiness.unavailable:
        setState(() => _cantListen(_noSpeech));
      case SpeechReadiness.ready:
        _listen();
    }
  }

  void _cantListen(String message) {
    _message = message;
    _typing = true;
  }

  void _listen() {
    final before = _plan.text.trimRight();
    final heardAll = _heardAll = Completer<void>();
    final hearing = widget.speech.listen().listen(
      (words) {
        _plan.text = [before, words].where((part) => part.isNotEmpty).join(' ');
      },
      onError: (Object _) {
        if (mounted) setState(() => _message = _lostIt);
      },
      onDone: () {
        heardAll.complete();
        if (identical(_heardAll, heardAll) && mounted) {
          setState(() => _hearing = null);
        }
      },
    );
    setState(() {
      _hearing = hearing;
      _message = null;
      _typing = false;
    });
  }

  /// Stops and waits for the last words, but not for long.
  Future<void> _stop() async {
    final heardAll = _heardAll;
    if (!_listening || heardAll == null) return;
    await widget.speech.stop();
    await heardAll.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    await _hearing?.cancel();
    if (mounted) setState(() => _hearing = null);
  }

  Future<void> _finish({required bool skipped}) async {
    if (_leaving) return;
    setState(() => _leaving = true);
    await _stop();
    final plan = _plan.text.trim();
    widget.onDone(skipped || plan.isEmpty ? null : plan);
  }

  @override
  Widget build(BuildContext context) {
    final flavour = Flavour.named(widget.template.flavour);
    return SafeArea(
      child: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    Brand.margin,
                    8,
                    Brand.margin,
                    16,
                  ),
                  sliver: SliverFillRemaining(
                    hasScrollBody: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PickedTemplate(
                          template: widget.template,
                          flavour: flavour,
                        ),
                        const Spacer(),
                        const SizedBox(height: 32),
                        Center(
                          child: _Mic(
                            listening: _listening,
                            flavour: flavour,
                            onTap: _tapMic,
                          ),
                        ),
                        if (_message case final message?) ...[
                          const SizedBox(height: 16),
                          _Message(message),
                        ],
                        const SizedBox(height: 16),
                        if (_typing)
                          _TypedPlan(plan: _plan)
                        else
                          _Transcript(plan: _plan),
                        const Spacer(),
                        FutureBuilder(
                          future: _memories,
                          builder: (context, snapshot) {
                            final memories = snapshot.data ?? const <Memory>[];
                            if (memories.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return _Remembered(
                              memories: memories,
                              flavour: flavour,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Brand.margin,
              8,
              Brand.margin,
              16,
            ),
            child: Column(
              children: [
                ListenableBuilder(
                  listenable: _plan,
                  builder: (context, _) => FilledButton(
                    key: const Key('plan-done'),
                    onPressed: _leaving || _plan.text.trim().isEmpty
                        ? null
                        : () => _finish(skipped: false),
                    child: const Text('Build my shots'),
                  ),
                ),
                const SizedBox(height: 4),
                TextButton(
                  key: const Key('plan-skip'),
                  onPressed: _leaving ? null : () => _finish(skipped: true),
                  style: TextButton.styleFrom(foregroundColor: Brand.graphite),
                  child: const Text('Skip'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What the mic has caught, as quiet grey text under it. Only the last
/// [lines] show, the newest at the bottom and the older ones fading away
/// upward. The space is kept from the start so the mic never moves.
class _Transcript extends StatelessWidget {
  const _Transcript({required this.plan});

  final TextEditingController plan;

  static const lines = 3;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: Brand.graphite);
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    final height = lineHeight * lines;
    final still = MediaQuery.disableAnimationsOf(context);
    return SizedBox(
      height: height,
      child: ListenableBuilder(
        listenable: plan,
        builder: (context, _) {
          final words = plan.text.trim();
          return AnimatedSwitcher(
            duration: still ? Duration.zero : const Duration(milliseconds: 250),
            switchInCurve: Curves.easeOut,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            child: words.isEmpty
                ? const SizedBox.shrink()
                : ConstrainedBox(
                    key: const Key('plan-transcript'),
                    constraints: BoxConstraints(maxHeight: height),
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) => LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: bounds.height < height - 1
                            ? const [Colors.black, Colors.black]
                            : const [Colors.transparent, Colors.black],
                        stops: const [0, 0.45],
                      ).createShader(bounds),
                      child: SingleChildScrollView(
                        reverse: true,
                        physics: const NeverScrollableScrollPhysics(),
                        child: Text(
                          words,
                          key: const Key('plan-transcript-text'),
                          textAlign: TextAlign.center,
                          style: style,
                        ),
                      ),
                    ),
                  ),
          );
        },
      ),
    );
  }
}

/// Somewhere to type the plan when the mic can't be used at all.
class _TypedPlan extends StatelessWidget {
  const _TypedPlan({required this.plan});

  final TextEditingController plan;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return TextField(
      key: const Key('plan-text'),
      controller: plan,
      minLines: 3,
      maxLines: 6,
      textCapitalization: TextCapitalization.sentences,
      style: text.bodyMedium,
      cursorColor: Brand.clapper,
      decoration: InputDecoration(
        hintText: 'Your plan',
        hintStyle: text.bodyMedium?.copyWith(color: Brand.graphite),
        contentPadding: const EdgeInsets.all(12),
        enabledBorder: _border(Brand.hairline),
        focusedBorder: _border(Brand.clapper),
      ),
    );
  }

  static OutlineInputBorder _border(Color colour) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(Brand.rowRadius),
    borderSide: BorderSide(color: colour),
  );
}

/// The template the creator just picked, as a poster panel in its tint.
class _PickedTemplate extends StatelessWidget {
  const _PickedTemplate({required this.template, required this.flavour});

  final Template template;
  final Flavour flavour;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: flavour.tint,
        borderRadius: BorderRadius.circular(Brand.panelRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            template.name.toUpperCase(),
            style: Brand.posterTitle.copyWith(color: flavour.ink),
          ),
          const SizedBox(height: 12),
          Text(
            templateSize(template),
            key: const Key('plan-template-size'),
            style: text.labelMedium?.copyWith(color: flavour.ink),
          ),
        ],
      ),
    );
  }
}

/// The big mic: the template's tint when idle, its ink with a pop ring
/// while listening.
class _Mic extends StatelessWidget {
  const _Mic({
    required this.listening,
    required this.flavour,
    required this.onTap,
  });

  final bool listening;
  final Flavour flavour;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: listening ? 'Stop listening' : 'Start talking',
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: listening ? flavour.pop : Brand.white,
            width: 4,
          ),
        ),
        child: Material(
          color: listening ? flavour.ink : flavour.tint,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('mic'),
            onTap: onTap,
            child: SizedBox.square(
              dimension: 96,
              child: Icon(
                listening ? Icons.stop_rounded : Icons.mic_none_rounded,
                key: Key(listening ? 'mic-listening' : 'mic-idle'),
                size: 40,
                color: listening ? Brand.white : flavour.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A plain note for when the mic can't be used.
class _Message extends StatelessWidget {
  const _Message(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('plan-message'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Brand.mist,
        borderRadius: BorderRadius.circular(Brand.rowRadius),
      ),
      child: Text(message),
    );
  }
}

/// What the agent already knows about the creator, to look at, not to edit.
class _Remembered extends StatelessWidget {
  const _Remembered({required this.memories, required this.flavour});

  final List<Memory> memories;
  final Flavour flavour;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      key: const Key('plan-memories'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        Text('What we remember about you', style: text.labelMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final memory in memories)
              Container(
                constraints: const BoxConstraints(minHeight: 32),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: flavour.tint,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  memory.content,
                  style: text.labelMedium?.copyWith(color: flavour.ink),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
