import 'package:flutter/widgets.dart';

import '../app/theme.dart';

/// The Vesopa "V", drawn from the official logo's own shapes (`logo.svg` at
/// the top of the repository, viewBox 46.35 × 33.09): two lime strokes and
/// one dark one. Drawn rather than shipped as a picture so it stays sharp at
/// every size; nothing about it is redrawn or changed.
class VesopaMark extends StatelessWidget {
  const VesopaMark({super.key, this.width = 28});

  final double width;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Vesopa',
    image: true,
    child: CustomPaint(size: Size(width, width * 33.09 / 46.35), painter: _MarkPainter()),
  );
}

class _MarkPainter extends CustomPainter {
  static const _w = 46.35;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / _w;
    Path poly(List<double> p) {
      final path = Path()..moveTo(p[0] * s, p[1] * s);
      for (var i = 2; i < p.length; i += 2) {
        path.lineTo(p[i] * s, p[i + 1] * s);
      }
      return path..close();
    }

    final lime = Paint()..color = Drop.lime;
    canvas.drawPath(poly([9.95, 0, 0, 0, 18.01, 33.09, 27.96, 33.09]), lime);
    canvas.drawPath(poly([27.4, 16.54, 37.35, 16.54, 46.35, 0, 36.4, 0]), lime);
    canvas.drawPath(poly([27.4, 16.54, 18.39, 33.09, 28.34, 33.09, 37.35, 16.54]), Paint()..color = Drop.mark);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
