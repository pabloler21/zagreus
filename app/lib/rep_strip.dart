import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'style.dart';

/// One cell per rep; the marked ones are those the report talks about.
class RepStrip extends StatelessWidget {
  final Report report;
  final ValueListenable<int?> active;

  /// Null when there is no video to move: the cells only inform.
  final ValueChanged<int>? onRep;
  const RepStrip(this.report, this.active, this.onRep, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const space = 4.0;
      final columns = (constraints.maxWidth + space) ~/ (48 + space);
      final width = (constraints.maxWidth - space * (columns - 1)) / columns;
      return ValueListenableBuilder(
        valueListenable: active,
        builder: (context, current, _) => Wrap(
          spacing: space,
          runSpacing: space,
          children: [
            for (final r in report.reps)
              SizedBox(
                width: width,
                child: _cell(r, onRep != null && r.number == current),
              ),
          ],
        ),
      );
    },
  );

  Widget _cell(Rep r, bool current) {
    final marked = report.main?.reps.contains(r.number) ?? r.error != null;
    final score = r.score == null
        ? 'sin nota'
        : 'nota ${r.score!.toStringAsFixed(1)}';
    final tap = onRep == null ? null : () => onRep!(r.number);
    final radius = BorderRadius.circular(4);
    return Semantics(
      container: true,
      button: tap != null,
      selected: tap == null ? null : current,
      label: 'Repetición ${r.number}, $score${marked ? ', con una marca' : ''}',
      onTap: tap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: tap,
          borderRadius: radius,
          // The gap keeps the border visible around a marked, light cell.
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              border: Border.all(
                color: current ? ink : Colors.transparent,
                width: 2,
              ),
              borderRadius: radius,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Ink(
                color: marked ? ink : raised,
                child: Center(
                  heightFactor: 1,
                  child: Text(
                    two(r.number),
                    style: mono.copyWith(color: marked ? ground : muted),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
