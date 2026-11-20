import '../../../presentation/material.dart';
import '../../../domain/models/identity.dart';
import '../../../domain/models/location.dart';

/// UI-only schematic renderer. A real renderer consumes the same immutable
/// GeoPoints and selection callback; map projection is kept outside repositories.
class DemoMapCanvas extends StatefulWidget {
  const DemoMapCanvas({
    super.key,
    required this.points,
    required this.now,
    required this.participant,
    required this.onSelect,
    this.ownPoint,
    this.center,
  });
  final List<GeoPoint> points;
  final GeoPoint? ownPoint;
  final GeoPoint? center;
  final DateTime now;
  final Participant Function(NodeId) participant;
  final ValueChanged<GeoPoint> onSelect;
  @override
  State<DemoMapCanvas> createState() => _DemoMapCanvasState();
}

class _DemoMapCanvasState extends State<DemoMapCanvas> {
  final _transform = TransformationController();
  @override
  void didUpdateWidget(DemoMapCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.center?.id != oldWidget.center?.id) {
      _transform.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _zoom(double factor) {
    final current = _transform.value.getMaxScaleOnAxis();
    final next = (current * factor).clamp(1.0, 4.0);
    _transform.value = Matrix4.diagonal3Values(next, next, 1);
  }

  Offset _project(GeoPoint point) {
    final center = widget.center;
    return Offset(
      .46 + (point.longitude - (center?.longitude ?? 34.35780)) / .011,
      .48 - (point.latitude - (center?.latitude ?? 61.78932)) / .009,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        Positioned.fill(
          child: ClipRect(
            child: InteractiveViewer(
              transformationController: _transform,
              minScale: 1,
              maxScale: 4,
              child: LayoutBuilder(
                builder: (context, constraints) => Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _SchematicPainter(dark: dark),
                      ),
                    ),
                    Positioned(
                      left: 22,
                      top: constraints.maxHeight * .24,
                      child: Text(
                        'ТЕСТОВЫЙ РАЙОН',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: dark
                              ? const Color(0xFFABB8CE)
                              : const Color(0xFF65718C),
                          letterSpacing: .6,
                        ),
                      ),
                    ),
                    for (final point in widget.points)
                      _marker(context, point, constraints, own: false),
                    if (widget.ownPoint != null)
                      _marker(
                        context,
                        widget.ownPoint!,
                        constraints,
                        own: true,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 12,
          top: 62,
          child: Column(
            children: [
              _MapButton(
                icon: Icons.add,
                tooltip: 'Приблизить карту',
                onPressed: () => _zoom(1.3),
              ),
              const SizedBox(height: 2),
              _MapButton(
                icon: Icons.remove,
                tooltip: 'Отдалить карту',
                onPressed: () => _zoom(1 / 1.3),
              ),
              const SizedBox(height: 12),
              _MapButton(
                icon: Icons.my_location_rounded,
                tooltip: 'Вернуть центр карты',
                onPressed: () => _transform.value = Matrix4.identity(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _marker(
    BuildContext context,
    GeoPoint point,
    BoxConstraints constraints, {
    required bool own,
  }) {
    final at = _project(point);
    final stale = point.isStale(widget.now);
    final peer = widget.participant(point.owner);
    final color = own
        ? const Color(0xFF3183DA)
        : stale
        ? const Color(0xFF738097)
        : const Color(0xFF6546FF);
    return Positioned(
      left: at.dx * constraints.maxWidth - 44,
      top: at.dy * constraints.maxHeight - 24,
      child: Semantics(
        button: true,
        excludeSemantics: true,
        onTap: () => widget.onSelect(point),
        label: own ? 'Моя позиция' : 'Позиция ${peer.title}',
        child: GestureDetector(
          onTap: () => widget.onSelect(point),
          child: SizedBox(
            width: 88,
            child: Column(
              children: [
                Container(
                  padding: EdgeInsets.all(own ? 10 : 4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: own
                        ? color.withValues(alpha: .16)
                        : Colors.transparent,
                  ),
                  child: Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.surface,
                        width: 3,
                      ),
                    ),
                    child: Text(
                      own ? 'Я' : peer.initial,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    own
                        ? 'Вы'
                        : '${peer.title}${stale ? ' · ${widget.now.difference(point.measuredAt).inMinutes} мин' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(fontSize: 10),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(14),
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, color: Theme.of(context).colorScheme.primary),
    ),
  );
}

class _SchematicPainter extends CustomPainter {
  const _SchematicPainter({required this.dark});
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = dark ? const Color(0xFF1C2A2D) : const Color(0xFFEDF2E9),
    );
    final park = Path()
      ..moveTo(0, size.height * .1)
      ..lineTo(size.width * .44, 0)
      ..lineTo(size.width * .35, size.height * .42)
      ..lineTo(0, size.height * .50)
      ..close();
    canvas.drawPath(
      park,
      Paint()..color = dark ? const Color(0xFF223632) : const Color(0xFFE2EDDF),
    );
    final river = Path()
      ..moveTo(-30, size.height * .78)
      ..cubicTo(
        size.width * .32,
        size.height * .59,
        size.width * .24,
        size.height * .91,
        size.width * .52,
        size.height * .66,
      )
      ..cubicTo(
        size.width * .76,
        size.height * .42,
        size.width * .82,
        size.height * .62,
        size.width + 30,
        size.height * .5,
      );
    canvas.drawPath(
      river,
      Paint()
        ..color = dark ? const Color(0xFF245066) : const Color(0xFF9FD2DF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 40,
    );
    final road = Paint()
      ..color = dark ? const Color(0xFF3A4650) : Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round;
    for (var i = -1; i < 6; i++) {
      final x = i * size.width / 4.8 + 20;
      final path = Path()
        ..moveTo(x, -20)
        ..lineTo(x + 18, size.height * .49)
        ..lineTo(x - 34, size.height + 20);
      canvas.drawPath(path, road);
    }
    for (var i = 1; i < 7; i++) {
      final y = i * size.height / 6.5;
      canvas.drawLine(
        Offset(-20, y - 20),
        Offset(size.width + 20, y + 16),
        road,
      );
    }
  }

  @override
  bool shouldRepaint(_SchematicPainter oldDelegate) => oldDelegate.dark != dark;
}
