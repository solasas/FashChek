import 'package:flutter/material.dart';

/// One choice out of a few, with a heading. The options are stacked when the
/// screen is too narrow, or the text too large, to show them side by side.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.title,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final Map<T, String> options;
  final T selected;

  /// Null while the choice cannot be changed.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final onChanged = this.onChanged;
      final style = Theme.of(context).textTheme.labelLarge;
      final widest = options.values
          .map((label) => _width(context, label, style))
          .reduce((a, b) => a > b ? a : b);
      final fits = (widest + 26) * options.length <= constraints.maxWidth;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<T>(
            direction: fits ? Axis.horizontal : Axis.vertical,
            showSelectedIcon: false,
            segments: [
              for (final MapEntry(:key, :value) in options.entries)
                ButtonSegment(value: key, label: Text(value)),
            ],
            selected: {selected},
            onSelectionChanged: onChanged == null
                ? null
                : (value) => onChanged(value.first),
          ),
        ],
      );
    },
  );

  static double _width(BuildContext context, String text, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}
