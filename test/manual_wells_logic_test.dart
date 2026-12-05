import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:microplate_analyzer/utils/manual_wells_logic.dart';

void main() {
  test('prefillFromGrid: 4 well goc theo vi tri', () {
    final boxes = [
      for (var r = 0; r < 2; r++)
        for (var c = 0; c < 3; c++) {'x1': c * 100.0, 'y1': r * 100.0, 'x2': c * 100.0 + 40, 'y2': r * 100.0 + 40}
    ];
    final m = prefillFromGrid(boxes, 2, 3)!;
    expect([for (final a in m.anchors) [a[0], a[1]]], [[0.0, 0.0], [200.0, 0.0], [0.0, 100.0], [200.0, 100.0]]);
    expect([m.n12, m.n13, m.refine], [3, 2, true]);
  });

  test('predictedFourthBox: tam = 2 + 3 - 1, co = trung binh', () {
    final r = predictedFourthBox(const Rect.fromLTWH(80, 80, 40, 40), const Rect.fromLTWH(1080, 100, 44, 40),
        const Rect.fromLTWH(60, 780, 40, 36), 2000, 1000);
    expect(r.center.dx, closeTo(1082, 1e-6));
    expect(r.center.dy, closeTo(818, 1e-6));
    expect(r.width, closeTo(41.3333, 1e-3));
    expect(r.height, closeTo(38.6667, 1e-3));
  });

  test('predictedFourthBox: kep tam vao trong anh', () {
    final r = predictedFourthBox(const Rect.fromLTWH(0, 0, 40, 40), const Rect.fromLTWH(1900, 0, 40, 40),
        const Rect.fromLTWH(0, 990, 40, 40), 2000, 1000);
    expect(r.center.dx, closeTo(1920, 1e-6));
    expect(r.center.dy, closeTo(999, 1e-6));
  });

  test('anchorsConvex', () {
    const a = Offset(0, 0), b = Offset(100, 0), c = Offset(0, 60);
    expect(anchorsConvex(a, b, c, const Offset(105, 62)), isTrue);
    expect(anchorsConvex(a, b, c, const Offset(100, 0)), isFalse); // ④ trùng ②
    expect(anchorsConvex(a, b, c, const Offset(30, 20)), isFalse); // ④ trong tam giác ①②③
  });

  test('nextMissingStep', () {
    expect(nextMissingStep([true, false, true, false], 0), 1);
    expect(nextMissingStep([true, true, true, false], 2), 3);
    expect(nextMissingStep([true, true, true, true], 3), isNull);
  });
}
