// Backwards-compatible wrapper for the shared Ephemeron mark. New code
// should use [EphemeronMark] directly.
import 'package:material_ui/material_ui.dart';

import 'ephemeron_mark.dart';

class BlackHoleMark extends StatelessWidget {
  const BlackHoleMark({super.key, this.size = 40, this.animating = false});

  final double size;
  final bool animating;

  @override
  Widget build(BuildContext context) =>
      EphemeronMark(size: size, animating: animating);
}

typedef BlackHoleMarkPainter = EphemeronMarkPainter;
