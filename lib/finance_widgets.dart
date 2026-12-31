import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'greenhouse_client.dart';
import 'greenhouse_theme.dart';

Json object(Object? value) => value is Json ? value : <String, dynamic>{};
List<Json> objects(Object? value) =>
    value is List ? value.whereType<Json>().toList() : [];
String label(Object? value, [String fallback = '—']) =>
    value is String && value.trim().isNotEmpty ? value : fallback;
String endpoint(Object? id) => Uri.encodeComponent(label(id, ''));
String isoDay(DateTime date) => DateFormat('yyyy-MM-dd').format(date);
String isoMonth(DateTime date) => DateFormat('yyyy-MM').format(date);
String humanDate(Object? value) {
  final date = DateTime.tryParse(label(value, ''));
  return date == null ? '—' : DateFormat.MMMd().format(date.toLocal());
}

BigInt? minor(Object? value) =>
    BigInt.tryParse(label(object(value)['amount'], ''));

String money(Object? value) {
  final amount = minor(value);
  if (amount == null) return '—';
  final digits = amount.abs().toString().padLeft(3, '0');
  final whole = digits.substring(0, digits.length - 2);
  final formatted = whole.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '${amount.isNegative ? '-' : ''}\$$formatted.${digits.substring(digits.length - 2)}';
}

/// Formats an account's own balance, keeping its reported currency visible.
String moneyWithCurrency(Object? value) {
  final amount = minor(value);
  if (amount == null) return '—';
  final currency = label(object(value)['currency'], 'USD');
  if (currency == 'USD') return money(value);
  final digits = amount.abs().toString().padLeft(3, '0');
  final whole = digits.substring(0, digits.length - 2);
  final formatted = whole.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '${amount.isNegative ? '-' : ''}$currency $formatted.${digits.substring(digits.length - 2)}';
}

String words(Object? value) => label(value).replaceAll(RegExp('[-_]'), ' ');

class Metric extends StatelessWidget {
  const Metric(this.title, this.value, {super.key});
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 5),
      Text(value, style: Theme.of(context).textTheme.titleMedium),
    ],
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {this.action, super.key});
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        ?action,
      ],
    ),
  );
}

class FinanceList extends StatelessWidget {
  const FinanceList({required this.children, this.onRefresh, super.key})
    : slivers = null,
      itemCount = null,
      itemBuilder = null,
      controller = null;

  const FinanceList.builder({
    required this.itemCount,
    required this.itemBuilder,
    this.controller,
    this.onRefresh,
    super.key,
  }) : children = null,
       slivers = null;

  const FinanceList.slivers({required this.slivers, this.onRefresh, super.key})
    : children = null,
      itemCount = null,
      itemBuilder = null,
      controller = null;

  final List<Widget>? children;
  final List<Widget>? slivers;
  final int? itemCount;
  final IndexedWidgetBuilder? itemBuilder;
  final ScrollController? controller;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    const physics = AlwaysScrollableScrollPhysics();
    const padding = EdgeInsets.fromLTRB(18, 10, 18, 28);
    final list = slivers != null
        ? CustomScrollView(
            physics: physics,
            slivers: [
              SliverPadding(
                padding: padding.copyWith(bottom: 0),
                sliver: SliverMainAxisGroup(slivers: slivers!),
              ),
            ],
          )
        : itemBuilder == null
        ? ListView(physics: physics, padding: padding, children: children!)
        : ListView.builder(
            controller: controller,
            physics: physics,
            padding: padding,
            itemCount: itemCount,
            itemBuilder: itemBuilder!,
          );
    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 670),
          child: onRefresh == null
              ? list
              : RefreshIndicator(onRefresh: onRefresh!, child: list),
        ),
      ),
    );
  }
}

class LoadScreen<T> extends StatefulWidget {
  LoadScreen({
    required this.load,
    required List<Widget> Function(T, Future<void> Function()) content,
    super.key,
  }) : body = ((data, reload) =>
           FinanceList(onRefresh: reload, children: content(data, reload)));

  const LoadScreen.body({required this.load, required this.body, super.key});
  final Widget Function(T, Future<void> Function()) body;
  final Future<T> Function() load;

  @override
  State<LoadScreen<T>> createState() => _LoadScreenState<T>();
}

class _LoadScreenState<T> extends State<LoadScreen<T>> {
  late Future<T> future = widget.load();

  Future<void> reload() async {
    final request = widget.load();
    setState(() {
      future = request;
    });
    try {
      await request;
    } catch (_) {
      // FutureBuilder presents the request error.
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return FinanceList(
          onRefresh: reload,
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(errorMessage(snapshot.error!)),
                  TextButton(onPressed: reload, child: const Text('Try again')),
                ],
              ),
            ),
          ],
        );
      }
      if (snapshot.hasData) {
        return Stack(
          children: [
            widget.body(snapshot.data as T, reload),
            if (snapshot.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator(),
          ],
        );
      }
      return const Center(child: CircularProgressIndicator());
    },
  );
}

/// One dated observation. A null value marks an unknown day and breaks the line.
class TrendPoint {
  const TrendPoint(this.date, this.value);
  final DateTime date;
  final double? value;
}

/// A compact dated trend that never draws across an unknown observation.
class TrendChart extends StatelessWidget {
  const TrendChart(
    this.points, {
    required this.color,
    this.label,
    this.height = 32,
    super.key,
  });
  final List<TrendPoint> points;
  final Color color;
  final String? label;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: label,
    child: ExcludeSemantics(
      child: CustomPaint(
        size: Size(double.infinity, height),
        painter: _TrendPainter(points, color),
      ),
    ),
  );
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.points, this.color);
  final List<TrendPoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || size.isEmpty) return;
    final known = points.where((point) => point.value != null).toList();
    if (known.isEmpty) return;
    final low = known.map((point) => point.value!).reduce(math.min);
    final high = known.map((point) => point.value!).reduce(math.max);
    final spread = high - low;
    final first = points.first.date;
    final last = points.last.date;
    final span = last.difference(first).inSeconds;

    double xFor(DateTime date) => span <= 0
        ? size.width / 2
        : 3 + date.difference(first).inSeconds / span * (size.width - 6);
    double yFor(double value) => spread == 0
        ? size.height / 2
        : size.height - 6 - (value - low) / spread * (size.height - 12);

    final line = Path();
    var drawing = false;
    for (final point in points) {
      final value = point.value;
      if (value == null) {
        drawing = false;
        continue;
      }
      final offset = Offset(xFor(point.date), yFor(value));
      if (drawing) {
        line.lineTo(offset.dx, offset.dy);
      } else {
        line.moveTo(offset.dx, offset.dy);
      }
      drawing = true;
    }
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // A lone known day has no slope; show a dot instead of inventing a line.
    for (var i = 0; i < points.length; i++) {
      final value = points[i].value;
      if (value == null) continue;
      final isolated =
          (i == 0 || points[i - 1].value == null) &&
          (i == points.length - 1 || points[i + 1].value == null);
      if (!isolated) continue;
      canvas.drawCircle(
        Offset(xFor(points[i].date), yFor(value)),
        2.8,
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_TrendPainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.color != color;
}
