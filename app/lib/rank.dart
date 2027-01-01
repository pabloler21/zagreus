import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'strength.dart';
import 'style.dart';

/// Reads only the commands the emblems use: M L H V Z and h v z.
Path emblemPath(String d) {
  final path = Path();
  final tokens = RegExp(r'[a-zA-Z]|-?(?:\d+(?:\.\d+)?|\.\d+)')
      .allMatches(d)
      .map((m) => m[0]!)
      .iterator;
  var command = '';
  var x = 0.0, y = 0.0, startX = 0.0, startY = 0.0;
  double next() => tokens.moveNext()
      ? double.parse(tokens.current)
      : throw FormatException('Path ends early', d);
  while (tokens.moveNext()) {
    var first = double.tryParse(tokens.current);
    if (first == null) {
      command = tokens.current;
      if (command == 'Z' || command == 'z') {
        path.close();
        x = startX;
        y = startY;
        command = '';
        continue;
      }
      first = next();
    }
    // A number with no letter before it repeats the last command.
    switch (command) {
      case 'M':
        x = startX = first;
        y = startY = next();
        path.moveTo(x, y);
        command = 'L';
        continue;
      case 'L':
        x = first;
        y = next();
      case 'H':
        x = first;
      case 'V':
        y = first;
      case 'h':
        x += first;
      case 'v':
        y += first;
      default:
        throw FormatException('Unknown path command "$command"', d);
    }
    path.lineTo(x, y);
  }
  return path;
}

final _emblems = <String, List<Path>>{};

Future<List<Path>> _load(String id) async {
  final svg = await rootBundle.loadString('assets/local/rank_$id.svg');
  final paths = [
    for (final m in RegExp(r'<path[^>]*\sd="([^"]*)"').allMatches(svg))
      emblemPath(m[1]!),
  ];
  // The first figure of every emblem is even-odd, the second one is not.
  paths.firstOrNull?.fillType = PathFillType.evenOdd;
  return _emblems[id] = paths;
}

/// The mark of a rank. Decorative: its name sits beside it.
class Emblem extends StatefulWidget {
  final String id;
  final double size;
  const Emblem(this.id, {this.size = 44, super.key});
  @override
  State<Emblem> createState() => _EmblemState();
}

class _EmblemState extends State<Emblem> {
  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(Emblem old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _read();
  }

  Future<void> _read() async {
    if (_emblems.containsKey(widget.id)) return;
    try {
      await _load(widget.id);
    } catch (_) {
      // Without its file the emblem is an empty space.
      return;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: widget.size,
      child: switch (_emblems[widget.id]) {
        final paths? => CustomPaint(painter: _EmblemPainter(paths)),
        null => null,
      },
    ),
  );
}

class _EmblemPainter extends CustomPainter {
  final List<Path> paths;
  const _EmblemPainter(this.paths);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 96);
    final paint = Paint()..color = ink;
    for (final path in paths) {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_EmblemPainter old) => old.paths != paths;
}

/// The climb inside a rank, one step per division. Decorative.
class RankBar extends StatelessWidget {
  final Placement p;
  const RankBar(this.p, {super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: 8,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          for (final part in barSteps(p))
            Expanded(
              child: ColoredBox(
                color: neutral,
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: part,
                  child: const ColoredBox(color: ink),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Emblem, name, bar and what is missing for the next step.
class RankView extends StatelessWidget {
  final Placement p;
  final double emblem;
  const RankView(this.p, {this.emblem = 44, super.key});

  @override
  Widget build(BuildContext context) {
    final far = farLabel(p), missing = missingLabel(p);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Emblem(p.id, size: emblem),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(rankLabel(p.name, p.division), style: title),
                  if (far.isNotEmpty)
                    Text(far, style: const TextStyle(color: muted)),
                ],
              ),
              RankBar(p),
              if (missing.isNotEmpty) Text(missing),
            ],
          ),
        ),
      ],
    );
  }
}
