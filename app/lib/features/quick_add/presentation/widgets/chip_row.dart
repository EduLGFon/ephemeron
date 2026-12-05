import 'package:material_ui/material_ui.dart';

import '../../../../core/design/tokens.dart' show DsSpace;

class ChipRow extends StatelessWidget {
  const ChipRow({super.key, required this.children, this.padding});

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: DsSpace.x8),
            children[i],
          ],
        ],
      ),
    );
  }
}
