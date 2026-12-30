import 'package:flutter/material.dart';

/// Shows [before] on the left and [after] on the right of a line that can be
/// dragged. Takes its shape from [after].
class BeforeAfter extends StatefulWidget {
  const BeforeAfter({super.key, required this.before, required this.after});

  final ImageProvider before;
  final ImageProvider after;

  @override
  State<BeforeAfter> createState() => _BeforeAfterState();
}

class _BeforeAfterState extends State<BeforeAfter> {
  static const _step = 0.1;

  /// Share of the width that shows the "before" photo.
  var _split = 0.5;

  void _set(double value) => setState(() => _split = value.clamp(0.0, 1.0));

  static String _describe(double split) =>
      '${(split.clamp(0.0, 1.0) * 100).round()}% before';

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      return Semantics(
        slider: true,
        label: 'Before and after',
        value: _describe(_split),
        increasedValue: _describe(_split + _step),
        decreasedValue: _describe(_split - _step),
        onIncrease: () => _set(_split + _step),
        onDecrease: () => _set(_split - _step),
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _set(d.localPosition.dx / width),
          onHorizontalDragStart: (d) => _set(d.localPosition.dx / width),
          onHorizontalDragUpdate: (d) => _set(d.localPosition.dx / width),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              children: [
                Image(
                  image: widget.after,
                  width: width,
                  fit: BoxFit.fitWidth,
                  gaplessPlayback: true,
                  frameBuilder: _untilLoaded,
                  errorBuilder: _unreadable,
                ),
                Positioned.fill(
                  child: ClipRect(
                    clipper: _LeftPart(_split),
                    child: Image(
                      image: widget.before,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: _unreadable,
                    ),
                  ),
                ),
                if (_split > 0.25)
                  const Positioned(left: 8, top: 8, child: _Tag('Before')),
                if (_split < 0.75)
                  const Positioned(right: 8, top: 8, child: _Tag('After')),
                Positioned(
                  left: _split * width - 20,
                  top: 0,
                  bottom: 0,
                  width: 40,
                  child: const _Handle(),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  /// Holds the place of the image until it is decoded.
  static Widget _untilLoaded(
    BuildContext context,
    Widget image,
    int? frame,
    bool wasLoaded,
  ) {
    if (wasLoaded || frame != null) return image;
    final colors = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: ColoredBox(
        color: colors.surfaceContainerHigh,
        child: Icon(
          Icons.image_outlined,
          size: 48,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }

  static Widget _unreadable(BuildContext _, Object _, StackTrace? _) =>
      const Center(child: Icon(Icons.broken_image_outlined));
}

class _LeftPart extends CustomClipper<Rect> {
  const _LeftPart(this.split);
  final double split;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * split, size.height);

  @override
  bool shouldReclip(_LeftPart old) => old.split != split;
}

class _Handle extends StatelessWidget {
  const _Handle();

  @override
  Widget build(BuildContext context) => const Stack(
    alignment: Alignment.center,
    children: [
      SizedBox(
        width: 2,
        height: double.infinity,
        child: ColoredBox(color: Colors.white),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 4)],
        ),
        child: SizedBox.square(
          dimension: 36,
          child: Icon(Icons.compare_arrows, color: Colors.black87, size: 22),
        ),
      ),
    ],
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    ),
  );
}
