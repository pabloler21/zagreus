import 'package:material_ui/material_ui.dart';

import 'marks.dart';
import 'style.dart';

/// A row that opens what is under it. What is inside stays alive when closed.
class Fold extends StatefulWidget {
  final String title;
  final String? subtitle;

  /// Shown before the arrow, such as a score.
  final Widget? value;
  final List<Widget> children;
  const Fold(
    this.title, {
    required this.children,
    this.subtitle,
    this.value,
    super.key,
  });
  @override
  State<Fold> createState() => _FoldState();
}

class _FoldState extends State<Fold> {
  bool open = false;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    maintainState: true,
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.only(bottom: 16),
    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
    shape: const Border(),
    collapsedShape: const Border(),
    textColor: ink,
    iconColor: ink,
    title: Text(widget.title),
    subtitle: switch (widget.subtitle) {
      final text? => Text(text, style: const TextStyle(color: muted)),
      null => null,
    },
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [?widget.value, Glyph(open ? Mark.up : Mark.down)],
    ),
    onExpansionChanged: (value) => setState(() => open = value),
    children: widget.children,
  );
}
