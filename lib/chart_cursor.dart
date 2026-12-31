import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Displays a value beside the chart's draggable inspection marker.
class ChartCursor extends StatelessWidget {
  const ChartCursor({
    required this.child,
    required this.position,
    required this.value,
    required this.onMove,
    super.key,
  });

  final Widget child;
  final Offset? position;
  final String value;
  final ValueChanged<Offset> onMove;

  @override
  Widget build(BuildContext context) {
    final position = this.position;
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final markerX = (position?.dx ?? 0.0)
            .clamp(0.0, math.max(0.0, width - 1))
            .toDouble();
        const hitWidth = 32.0;
        final hitLeft = (markerX - hitWidth / 2)
            .clamp(0.0, math.max(0.0, width - hitWidth))
            .toDouble();
        void seek(DragUpdateDetails event) {
          final box = context.findRenderObject()! as RenderBox;
          onMove(box.globalToLocal(event.globalPosition));
        }

        return Stack(
          children: [
            child,
            if (position != null)
              Positioned(
                left: hitLeft,
                width: math.min(hitWidth, width),
                top: 0,
                bottom: 0,
                child: Semantics(
                  label: 'Chart value marker',
                  child: GestureDetector(
                    key: const ValueKey('chart-value-marker'),
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: seek,
                    child: Stack(
                      children: [
                        Positioned(
                          left: markerX - hitLeft,
                          top: 0,
                          bottom: 0,
                          child: ColoredBox(
                            color: colors.onSurface,
                            child: const SizedBox(width: 1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (position != null)
              Positioned.fill(
                child: CustomSingleChildLayout(
                  delegate: _CursorTooltipLayout(Offset(markerX, position.dy)),
                  child: GestureDetector(
                    key: const ValueKey('chart-value-tooltip'),
                    onHorizontalDragUpdate: seek,
                    child: Material(
                      color: colors.inverseSurface,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          value,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onInverseSurface),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _CursorTooltipLayout extends SingleChildLayoutDelegate {
  const _CursorTooltipLayout(this.position);

  final Offset position;
  static const _gap = 6.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final available = math.max(position.dx, constraints.maxWidth - position.dx);
    return BoxConstraints(
      maxWidth: math.max(0, available - 2 * _gap),
      maxHeight: constraints.maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final right = size.width - position.dx;
    final x = right >= childSize.width + 2 * _gap
        ? position.dx + _gap
        : position.dx - childSize.width - _gap;
    final y = (position.dy - childSize.height / 2)
        .clamp(0.0, math.max(0.0, size.height - childSize.height))
        .toDouble();
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_CursorTooltipLayout oldDelegate) =>
      oldDelegate.position != position;
}
