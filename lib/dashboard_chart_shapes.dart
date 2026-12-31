part of 'dashboard_widgets.dart';

const _advancedChartKinds = {
  'scatter',
  'radar',
  'radial-bar',
  'treemap',
  'funnel',
  'sunburst',
  'heatmap',
  'sankey',
};

class _AdvancedChartMark {
  const _AdvancedChartMark(this.path, this.color, this.rows, {this.label});
  final Path path;
  final Color color;
  final List<_Datum> rows;
  final String? label;
}

List<_AdvancedChartMark> _advancedChartMarks(
  _WidgetValues data,
  Size size,
  List<Color> palette,
) {
  if (size.isEmpty || palette.isEmpty) return [];
  final rows = data.rows
      .where((row) => _numeric(row.value)?.isFinite == true)
      .toList();
  if (rows.isEmpty) return [];
  final marks = <_AdvancedChartMark>[];
  Color color(int index) => palette[index % palette.length];
  void add(
    Path path,
    int index,
    List<_Datum> selected, {
    String? label,
    double opacity = 1,
  }) {
    marks.add(
      _AdvancedChartMark(
        path,
        color(index).withValues(alpha: opacity),
        selected,
        label: label,
      ),
    );
  }

  Path rect(Rect bounds) => Path()..addRect(bounds);
  final center = size.center(Offset.zero);
  final radius = math.min(size.width, size.height) * .46;
  Path sector(double inner, double outer, double start, double sweep) {
    final outerRect = Rect.fromCircle(center: center, radius: outer);
    final path = Path()
      ..moveTo(
        center.dx + inner * math.cos(start),
        center.dy + inner * math.sin(start),
      );
    path.lineTo(
      center.dx + outer * math.cos(start),
      center.dy + outer * math.sin(start),
    );
    void arc(Rect bounds, double angle, double amount) {
      if (amount.abs() >= 2 * math.pi - 1e-10) {
        path.arcTo(bounds, angle, amount / 2, false);
        path.arcTo(bounds, angle + amount / 2, amount / 2, false);
      } else {
        path.arcTo(bounds, angle, amount, false);
      }
    }

    arc(outerRect, start, sweep);
    if (inner > 0) {
      path.lineTo(
        center.dx + inner * math.cos(start + sweep),
        center.dy + inner * math.sin(start + sweep),
      );
      arc(
        Rect.fromCircle(center: center, radius: inner),
        start + sweep,
        -sweep,
      );
    } else {
      path.lineTo(center.dx, center.dy);
    }
    return path..close();
  }

  final positive = rows.where((row) => _numeric(row.value)! > 0).toList();
  if (data.kind == 'scatter') {
    final points = <({_Datum row, double x, double y})>[];
    for (final (i, row) in data.rows.indexed) {
      final raw = i < data.seriesPoints.length ? data.seriesPoints[i] : null;
      final x = raw == null ? (i + 1).toDouble() : _numeric(raw['count']);
      final y = raw == null ? _numeric(row.value) : _numeric(raw['amount']);
      if (x != null && y != null && x.isFinite && y.isFinite) {
        points.add((row: row, x: x, y: y));
      }
    }
    if (points.isEmpty) return [];
    final maxX = points.map((point) => point.x).fold(0.0, math.max);
    final lowY = points.map((point) => point.y).fold(0.0, math.min);
    final highY = points.map((point) => point.y).fold(0.0, math.max);
    for (final (i, point) in points.indexed) {
      final x = maxX == 0
          ? size.width / 2
          : 8 + point.x / maxX * math.max(0, size.width - 16);
      final y = highY == lowY
          ? size.height / 2
          : 8 +
                (highY - point.y) /
                    (highY - lowY) *
                    math.max(0, size.height - 16);
      add(
        Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: 5)),
        i,
        [point.row],
      );
    }
  } else if (data.kind == 'radar') {
    final low = rows.map((row) => _numeric(row.value)!).fold(0.0, math.min);
    final high = rows.map((row) => _numeric(row.value)!).fold(0.0, math.max);
    final span = high - low;
    final points = <Offset>[];
    for (final (i, row) in rows.indexed) {
      final angle = -math.pi / 2 + 2 * math.pi * i / rows.length;
      final distance = span == 0
          ? 0.0
          : radius * (_numeric(row.value)! - low) / span;
      points.add(center + Offset(math.cos(angle), math.sin(angle)) * distance);
    }
    if (points.length >= 3) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      add(path..close(), 0, rows, opacity: .3);
    }
    for (final (i, point) in points.indexed) {
      add(Path()..addOval(Rect.fromCircle(center: point, radius: 5)), i, [
        rows[i],
      ]);
    }
  } else if (data.kind == 'radial-bar') {
    if (positive.isEmpty) return [];
    final maxValue = positive
        .map((row) => _numeric(row.value)!)
        .reduce(math.max);
    final step = radius * .8 / positive.length;
    for (final (i, row) in positive.indexed) {
      final inner = radius * .16 + i * step;
      add(
        sector(
          inner,
          inner + step * .8,
          -math.pi / 2,
          2 * math.pi * _numeric(row.value)! / maxValue,
        ),
        i,
        [row],
      );
    }
  } else if (data.kind == 'treemap') {
    final total = positive.fold(0.0, (sum, row) => sum + _numeric(row.value)!);
    if (total == 0) return [];
    void layout(List<_Datum> items, Rect bounds, int offset) {
      if (items.length == 1) {
        add(
          rect(bounds.deflate(math.min(1, bounds.shortestSide / 4))),
          offset,
          items,
        );
        return;
      }
      final weight = items.fold(0.0, (sum, row) => sum + _numeric(row.value)!);
      var split = 1;
      var first = _numeric(items.first.value)!;
      while (split < items.length - 1 && first < weight / 2) {
        first += _numeric(items[split].value)!;
        split++;
      }
      final fraction = first / weight;
      if (bounds.width >= bounds.height) {
        final x = bounds.left + bounds.width * fraction;
        layout(
          items.sublist(0, split),
          Rect.fromLTRB(bounds.left, bounds.top, x, bounds.bottom),
          offset,
        );
        layout(
          items.sublist(split),
          Rect.fromLTRB(x, bounds.top, bounds.right, bounds.bottom),
          offset + split,
        );
      } else {
        final y = bounds.top + bounds.height * fraction;
        layout(
          items.sublist(0, split),
          Rect.fromLTRB(bounds.left, bounds.top, bounds.right, y),
          offset,
        );
        layout(
          items.sublist(split),
          Rect.fromLTRB(bounds.left, y, bounds.right, bounds.bottom),
          offset + split,
        );
      }
    }

    layout(positive, Offset.zero & size, 0);
  } else if (data.kind == 'funnel') {
    if (positive.isEmpty) return [];
    final maxValue = positive
        .map((row) => _numeric(row.value)!)
        .reduce(math.max);
    final step = size.height / positive.length;
    for (final (i, row) in positive.indexed) {
      final top = size.width * _numeric(row.value)! / maxValue;
      final bottom = i + 1 < positive.length
          ? size.width * _numeric(positive[i + 1].value)! / maxValue
          : top * .7;
      final path = Path()
        ..moveTo((size.width - top) / 2, i * step)
        ..lineTo((size.width + top) / 2, i * step)
        ..lineTo((size.width + bottom) / 2, (i + 1) * step - 1)
        ..lineTo((size.width - bottom) / 2, (i + 1) * step - 1)
        ..close();
      add(path, i, [row]);
    }
  } else if (data.kind == 'sunburst') {
    final total = positive.fold(0.0, (sum, row) => sum + _numeric(row.value)!);
    if (total == 0) return [];
    final groups = <String, List<_Datum>>{};
    for (final row in positive) {
      (groups[row.group] ??= []).add(row);
    }
    var angle = -math.pi / 2;
    for (final (i, group) in groups.entries.indexed) {
      final groupTotal = group.value.fold(
        0.0,
        (sum, row) => sum + _numeric(row.value)!,
      );
      final sweep = 2 * math.pi * groupTotal / total;
      add(
        sector(radius * .18, radius * .57, angle, sweep),
        i,
        group.value,
        label: group.key,
      );
      var childAngle = angle;
      for (final row in group.value) {
        final childSweep = 2 * math.pi * _numeric(row.value)! / total;
        add(sector(radius * .59, radius, childAngle, childSweep), i, [
          row,
        ], opacity: .7);
        childAngle += childSweep;
      }
      angle += sweep;
    }
  } else if (data.kind == 'heatmap') {
    final keys = rows.map((row) => row.key).toSet().toList();
    final groups = rows.map((row) => row.group).toSet().toList();
    final maximum = rows
        .map((row) => _numeric(row.value)!.abs())
        .fold(0.0, math.max);
    for (final row in rows) {
      final x = keys.indexOf(row.key), y = groups.indexOf(row.group);
      final width = size.width / keys.length,
          height = size.height / groups.length;
      final intensity = maximum == 0
          ? .08
          : math.max(.08, _numeric(row.value)!.abs() / maximum);
      add(
        rect(
          Rect.fromLTWH(
            x * width,
            y * height,
            width,
            height,
          ).deflate(math.min(1, math.min(width, height) / 4)),
        ),
        0,
        [row],
        opacity: intensity,
      );
    }
  } else if (data.kind == 'sankey') {
    if (positive.isEmpty) return [];
    final left = <String, List<_Datum>>{}, right = <String, List<_Datum>>{};
    // The API orders nodes independently of the category-sorted points.
    for (final node in data.flowNodes) {
      (node.source ? left : right)[node.key] = [];
    }
    String sourceOf(_Datum row) => row.group.isEmpty ? 'Total' : row.group;
    for (final row in positive) {
      (left[sourceOf(row)] ??= []).add(row);
      (right[row.key] ??= []).add(row);
    }
    left.removeWhere((_, rows) => rows.isEmpty);
    right.removeWhere((_, rows) => rows.isEmpty);
    final ranks = {for (final (i, key) in right.keys.indexed) key: i};
    for (final links in left.values) {
      links.sort((a, b) => ranks[a.key]!.compareTo(ranks[b.key]!));
    }
    final maxNodes = math.max(left.length, right.length);
    final total = positive.fold(0.0, (sum, row) => sum + _numeric(row.value)!);
    final gap = math.min(8.0, size.height / (maxNodes * 3));
    final scale = (size.height - gap * (maxNodes - 1)) / total;
    Map<String, double> positions(Map<String, List<_Datum>> nodes) {
      var y = gap * (maxNodes - nodes.length) / 2;
      return {
        for (final entry in nodes.entries)
          entry.key: (() {
            final start = y;
            y +=
                entry.value.fold(
                      0.0,
                      (sum, row) => sum + _numeric(row.value)!,
                    ) *
                    scale +
                gap;
            return start;
          })(),
      };
    }

    final leftY = positions(left), rightY = positions(right);
    final leftStart = Map<String, double>.of(leftY),
        rightStart = Map<String, double>.of(rightY);
    final nodeWidth = math.min(10.0, size.width / 8);
    for (final row in left.values.expand((links) => links)) {
      final source = sourceOf(row);
      final h = _numeric(row.value)! * scale,
          y1 = leftY[source]!,
          y2 = rightY[row.key]!;
      final x1 = nodeWidth,
          x2 = size.width - nodeWidth,
          middle = size.width / 2;
      final path = Path()
        ..moveTo(x1, y1)
        ..cubicTo(middle, y1, middle, y2, x2, y2)
        ..lineTo(x2, y2 + h)
        ..cubicTo(middle, y2 + h, middle, y1 + h, x1, y1 + h)
        ..close();
      add(path, left.keys.toList().indexOf(source), [row], opacity: .45);
      leftY[source] = y1 + h;
      rightY[row.key] = y2 + h;
    }
    for (final (i, entry) in left.entries.indexed) {
      add(
        rect(
          Rect.fromLTWH(
            0,
            leftStart[entry.key]!,
            nodeWidth,
            leftY[entry.key]! - leftStart[entry.key]!,
          ),
        ),
        i,
        entry.value,
        label: entry.key,
      );
    }
    for (final (i, entry) in right.entries.indexed) {
      add(
        rect(
          Rect.fromLTWH(
            size.width - nodeWidth,
            rightStart[entry.key]!,
            nodeWidth,
            rightY[entry.key]! - rightStart[entry.key]!,
          ),
        ),
        i,
        entry.value,
        label: entry.key,
      );
    }
  }
  return marks;
}
