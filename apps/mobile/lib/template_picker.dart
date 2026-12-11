import 'package:flutter/material.dart';

import 'api.dart';
import 'data/formats_repository.dart';
import 'templates.dart';
import 'theme.dart';

/// Lists the templates the Worker serves, falling back to the ones saved on
/// the phone when it can't be reached.
class TemplatePicker extends StatefulWidget {
  const TemplatePicker({
    super.key,
    required this.api,
    required this.formats,
    this.onPick,
  });

  final Api api;
  final FormatsRepository formats;

  /// Called with the template the creator tapped. Null leaves the cards
  /// read-only.
  final ValueChanged<Template>? onPick;

  @override
  State<TemplatePicker> createState() => _TemplatePickerState();
}

class _TemplatePickerState extends State<TemplatePicker> {
  late Future<List<Template>> _formats;

  @override
  void initState() {
    super.initState();
    _formats = widget.formats.latest(widget.api);
  }

  void _retry() {
    setState(() {
      _formats = widget.formats.latest(widget.api);
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return FutureBuilder(
      future: _formats,
      builder: (context, snapshot) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(Brand.margin, 8, Brand.margin, 32),
          children: [
            Text('Pick a template', style: text.headlineMedium),
            const SizedBox(height: 4),
            const Text('Each one opens a grid of shots to fill.'),
            const SizedBox(height: 24),
            if (snapshot.connectionState != ConnectionState.done)
              const Padding(
                padding: EdgeInsets.only(top: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (snapshot.hasError)
              _Unreachable(onRetry: _retry)
            else
              for (final format in snapshot.requireData) ...[
                TemplateCard(
                  format: format,
                  onTap: widget.onPick == null
                      ? null
                      : () => widget.onPick!(format),
                ),
                const SizedBox(height: 12),
              ],
          ],
        );
      },
    );
  }
}

class _Unreachable extends StatelessWidget {
  const _Unreachable({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Couldn't fetch the templates. Check your signal and try again.",
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    );
  }
}

class TemplateCard extends StatelessWidget {
  const TemplateCard({super.key, required this.format, this.onTap});

  final Template format;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final flavour = Flavour.named(format.flavour);
    final radius = BorderRadius.circular(Brand.panelRadius);
    return Material(
      color: Brand.white,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: const BorderSide(color: Brand.hairline),
      ),
      child: InkWell(
        key: Key('template-${format.id}'),
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(format.name, style: text.titleMedium),
              const SizedBox(height: 4),
              Text(format.summary),
              const SizedBox(height: 12),
              Container(
                constraints: const BoxConstraints(minHeight: 32),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: ShapeDecoration(
                  color: flavour.tint,
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  templateSize(format),
                  style: text.labelMedium?.copyWith(color: flavour.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "9 shots, about 30 seconds".
String templateSize(Template format) {
  final shots = format.shots.length;
  return '$shots ${shots == 1 ? 'shot' : 'shots'}, '
      'about ${format.runningTime.inSeconds} seconds';
}
