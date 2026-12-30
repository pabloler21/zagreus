import 'package:flutter/widgets.dart';

import 'session.dart';

typedef Points = List<Offset?>;

class PoseTrack {
  final Size source;
  final int maxGap;
  final List<(int, Points?)> frames;
  PoseTrack._(this.source, this.maxGap, this.frames);

  factory PoseTrack.parse(Json data) {
    final source = Size(
      (data['width'] as num).toDouble(),
      (data['height'] as num).toDouble(),
    );
    final gap = data['max_gap_ms'] as int;
    if (source.isEmpty || !source.isFinite || gap <= 0) {
      throw const FormatException();
    }
    final frames = <(int, Points?)>[];
    for (final sample in data['samples'] as List) {
      final t = sample[0] as int;
      if (t < 0 || frames.isNotEmpty && frames.last.$1 >= t) {
        throw const FormatException();
      }
      final raw = sample[1] as List?;
      if (raw != null && raw.length != 22) throw const FormatException();
      frames.add((
        t,
        raw?.map<Offset?>((p) {
          if (p == null) return null;
          final point = Offset(
            (p[0] as num).toDouble(),
            (p[1] as num).toDouble(),
          );
          return point.isFinite ? point : null;
        }).toList(),
      ));
    }
    return PoseTrack._(source, gap, frames);
  }

  // The simulation has no underlying video. Fit all visible joints once.
  PoseTrack cropped() {
    final points = frames
        .expand((e) => e.$2 ?? <Offset?>[])
        .whereType<Offset>();
    if (points.isEmpty) return this;
    Offset pixel(Offset p) => p.scale(source.width, source.height);
    var box = Rect.fromPoints(pixel(points.first), pixel(points.first));
    for (final p in points) {
      box = box.expandToInclude(Rect.fromPoints(pixel(p), pixel(p)));
    }
    box = box.inflate(box.longestSide * 0.12 + 1);
    Offset normalize(Offset p) =>
        (pixel(p) - box.topLeft).scale(1 / box.width, 1 / box.height);
    return PoseTrack._(box.size, maxGap, [
      for (final (t, body) in frames)
        (t, body?.map((p) => p == null ? null : normalize(p)).toList()),
    ]);
  }

  Points? at(int ms) {
    if (frames.isEmpty || ms < 0) return null;
    var lo = 0, hi = frames.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (frames[mid].$1 < ms) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo > 0 &&
        (lo == frames.length || ms - frames[lo - 1].$1 <= frames[lo].$1 - ms)) {
      lo--;
    }
    final (time, points) = frames[lo];
    return (time - ms).abs() * 2 <= maxGap ? points : null;
  }

  Rect bounds(Size viewport) {
    final fit = applyBoxFit(BoxFit.contain, source, viewport);
    return Alignment.center.inscribe(fit.destination, Offset.zero & viewport);
  }

  Offset project(Offset point, Rect box) =>
      Offset(box.left + box.width * point.dx, box.top + box.height * point.dy);
}

class Skeleton extends CustomPainter {
  final PoseTrack track;
  final int time;
  final String side;
  final bool leg;
  Skeleton(this.track, this.time, this.side, {this.leg = false});
  static const links = [
    (11, 12),
    (11, 13),
    (13, 15),
    (12, 14),
    (14, 16),
    (11, 23),
    (12, 24),
    (23, 24),
    (23, 25),
    (25, 27),
    (24, 26),
    (26, 28),
    (27, 31),
    (28, 32),
  ];
  @override
  void paint(Canvas canvas, Size size) {
    final frame = track.at(time);
    if (frame == null) return;
    final box = track.bounds(size);
    final pen = Paint()..color = const Color(0xfff4f4f1);
    canvas.save();
    canvas.clipRect(box);
    for (final (a, b) in links) {
      final start = frame[a - 11], end = frame[b - 11];
      if (start == null || end == null) continue;
      final highlight =
          (leg ? b >= 25 && b <= 28 : b >= 13 && b <= 16) &&
          (side == 'both' || (a.isOdd ? 'left' : 'right') == side);
      pen.strokeWidth = highlight ? 4 : 2;
      final p = track.project(start, box), q = track.project(end, box);
      canvas.drawLine(p, q, pen);
      if (highlight) {
        for (final point in [p, q]) {
          canvas.drawRect(
            Rect.fromCenter(center: point, width: 8, height: 8),
            pen,
          );
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(Skeleton old) =>
      old.track != track ||
      old.time != time ||
      old.side != side ||
      old.leg != leg;
}
