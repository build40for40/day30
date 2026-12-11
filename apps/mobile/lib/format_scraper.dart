import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'format_plan.dart';
import 'theme.dart';

class FormatScraper extends StatefulWidget {
  const FormatScraper({
    super.key,
    required this.api,
    required this.name,
    this.onUseShots,
  });

  final Api api;
  final String name;
  final Future<void> Function(ReelPlan plan, String idea)? onUseShots;

  @override
  State<FormatScraper> createState() => _FormatScraperState();
}

class _FormatScraperState extends State<FormatScraper> {
  final _form = GlobalKey<FormState>();
  final _idea = TextEditingController();
  ReelFormat _format = ReelFormat.auto;
  ReelPlan? _plan;
  String? _error;
  bool _busy = false;
  bool _openingShots = false;

  @override
  void dispose() {
    _idea.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final plan = await widget.api.plan(_idea.text.trim(), _format);
      if (mounted) setState(() => _plan = plan);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = switch (error.status) {
            413 => 'Shorten your idea to 1,500 characters.',
            422 => 'Try a different Reel idea.',
            429 => 'Give it a minute, then try again.',
            503 => 'The planner is busy. Try again in a moment.',
            504 => 'That took a little too long. Try again.',
            _ when error.error == ApiError.network =>
              'Check your signal and try again.',
            _ => 'The plan didn’t come through. Try again.',
          };
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(ReelPlan plan) async {
    await Clipboard.setData(ClipboardData(text: plan.toClipboardText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Reel plan copied.')));
  }

  Future<void> _useShots(ReelPlan plan) async {
    if (_openingShots) return;
    setState(() => _openingShots = true);
    try {
      await widget.onUseShots!(plan, _idea.text.trim());
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t open the shot grid. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _openingShots = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return ListView(
      key: ValueKey(plan == null ? 'reel-idea' : 'reel-plan'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: plan == null ? _input(context) : _result(context, plan),
    );
  }

  List<Widget> _input(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text('Hi, ${widget.name}', style: text.bodyMedium),
      ),
      const _Poster(
        title: 'Format Scraper',
        detail: 'Find your Reel format and get the shots to film.',
        flavour: Flavour.matcha,
      ),
      const SizedBox(height: 24),
      Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<ReelFormat>(
              initialValue: _format,
              isExpanded: true,
              decoration: _field('Format'),
              items: [
                for (final format in ReelFormat.values)
                  DropdownMenuItem(
                    value: format,
                    child: Text(format.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (format) => setState(() => _format = format!),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('reel-idea-field'),
              controller: _idea,
              enabled: !_busy,
              minLines: 4,
              maxLines: 7,
              textCapitalization: TextCapitalization.sentences,
              decoration: _field(
                'What’s your Reel about?',
                hint: 'Include who it’s for and what you can film.',
              ),
              validator: (value) {
                final idea = value?.trim() ?? '';
                if (idea.isEmpty) return 'Add a Reel idea to get started.';
                if (idea.length > 1500) {
                  return 'Keep your idea under 1,500 characters.';
                }
                return null;
              },
            ),
            if (_error case final message?) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _generate,
              child: _busy
                  ? const Text('Building your plan…')
                  : const Text('Build my Reel plan'),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _result(BuildContext context, ReelPlan plan) {
    final text = Theme.of(context).textTheme;
    final flavour = switch (plan.format) {
      ReelFormat.dayInTheLife ||
      ReelFormat.dayInTheLifeTalkingHead => Flavour.tangerine,
      ReelFormat.talkingHead || ReelFormat.personalBrand => Flavour.lilac,
      ReelFormat.voiceover || ReelFormat.auto => Flavour.matcha,
    };
    return [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        children: [
          TextButton.icon(
            onPressed: () => setState(() => _plan = null),
            icon: const Icon(Icons.arrow_back, size: 18),
            label: const Text('Edit idea'),
          ),
          TextButton.icon(
            onPressed: () => _copy(plan),
            icon: const Icon(Icons.copy_outlined, size: 18),
            label: const Text('Copy plan'),
          ),
        ],
      ),
      _Poster(
        title: plan.format.label,
        detail: plan.reason,
        meta: '${shotSeconds(plan.durationMs)} · ${plan.shots.length} shots',
        flavour: flavour,
      ),
      if (widget.onUseShots != null &&
          (plan.format == ReelFormat.dayInTheLife ||
              plan.format == ReelFormat.dayInTheLifeTalkingHead)) ...[
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _openingShots ? null : () => _useShots(plan),
          child: const Text('Use these shots'),
        ),
      ],
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Flavour.strawberry.tint,
          borderRadius: BorderRadius.circular(Brand.rowRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Hook',
              style: text.labelLarge?.copyWith(color: Flavour.strawberry.ink),
            ),
            const SizedBox(height: 4),
            SelectableText(plan.hook, style: text.titleMedium),
            const SizedBox(height: 8),
            Text(plan.openLoop, style: text.bodyMedium),
          ],
        ),
      ),
      const SizedBox(height: 12),
      ExpansionTile(
        title: const Text('Read the script'),
        tilePadding: EdgeInsets.zero,
        children: [
          SizedBox(
            width: double.infinity,
            child: SelectableText(plan.script, style: text.bodyLarge),
          ),
          const SizedBox(height: 12),
        ],
      ),
      const SizedBox(height: 12),
      Text('Shot list', style: text.titleLarge),
      const SizedBox(height: 8),
      GridView.count(
        primary: false,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisCount: 3,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
        childAspectRatio: 0.8 / MediaQuery.textScalerOf(context).scale(1),
        children: [
          for (final (index, shot) in plan.shots.indexed)
            _ShotTile(
              key: ValueKey('reel-shot-${index + 1}'),
              number: index + 1,
              shot: shot,
            ),
        ],
      ),
    ];
  }
}

InputDecoration _field(String label, {String? hint}) => InputDecoration(
  labelText: label,
  hintText: hint,
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(Brand.rowRadius),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(Brand.rowRadius),
    borderSide: const BorderSide(color: Brand.hairline),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(Brand.rowRadius),
    borderSide: const BorderSide(color: Brand.clapper),
  ),
);

class _Poster extends StatelessWidget {
  const _Poster({
    required this.title,
    required this.detail,
    required this.flavour,
    this.meta,
  });
  final String title;
  final String detail;
  final Flavour flavour;
  final String? meta;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: flavour.tint,
        borderRadius: BorderRadius.circular(Brand.panelRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: text.headlineMedium?.copyWith(
              color: flavour.ink,
              fontWeight: FontWeight.w800,
              height: 1.05,
            ),
          ),
          if (meta case final info?) ...[
            const SizedBox(height: 8),
            Text(info, style: text.labelLarge?.copyWith(color: flavour.ink)),
          ],
          const SizedBox(height: 8),
          Text(detail, style: text.bodyMedium?.copyWith(color: flavour.ink)),
        ],
      ),
    );
  }
}

class _ShotTile extends StatelessWidget {
  const _ShotTile({super.key, required this.number, required this.shot});

  final int number;
  final ReelShot shot;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final hook = number == 1;
    final ink = hook ? Flavour.strawberry.ink : Brand.clapper;
    return Material(
      color: hook ? Flavour.strawberry.tint : Colors.white,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: hook ? Flavour.strawberry.ink : Brand.hairline),
        borderRadius: BorderRadius.circular(Brand.rowRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showDetails(context),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$number', style: text.labelMedium?.copyWith(color: ink)),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    shot.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(
                      color: ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Text(
                shot.range,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall?.copyWith(color: Brand.graphite),
              ),
              Text(
                '${shotSeconds(shot.durationMs)} · ${shot.editLabel}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall?.copyWith(color: Brand.graphite),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showDetails(BuildContext context) {
    final text = Theme.of(context).textTheme;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Shot $number', style: text.labelLarge),
              Text(shot.title, style: text.titleLarge),
              Text(
                '${shot.range} · ${shotSeconds(shot.durationMs)} · ${shot.editLabel}',
                style: text.labelMedium?.copyWith(color: Brand.graphite),
              ),
              const SizedBox(height: 12),
              Text(shot.direction, style: text.bodyLarge),
              const SizedBox(height: 8),
              Text(shot.audioLabel, style: text.labelLarge),
              if (shot.spoken.isNotEmpty) SelectableText('“${shot.spoken}”'),
              if (shot.cue.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(shot.cue, style: text.bodyMedium),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
