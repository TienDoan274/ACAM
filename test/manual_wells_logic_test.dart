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

  group('grabBox (px man hinh, ban kinh bat goc 26)', () {
    (BoxGrab, int) g(Rect box, double x, double y) => grabBox(box, Offset(x, y), radius: 26);
    // Box nhỏ như trên điện thoại ở mức phóng của bước ①②③④ (~30 px): cả box nằm trong bán kính bắt góc
    const small = Rect.fromLTWH(100, 100, 30, 30);
    test('box nho: cham giua box la doi, khong phai doi co', () {
      expect(g(small, 115, 115).$1, BoxGrab.move);
      expect(g(small, 108, 108).$1, BoxGrab.move);
    });
    test('box nho: sat goc ben trong, hoac ngoai box gan goc -> doi co dung goc do', () {
      expect(g(small, 103, 103), (BoxGrab.resize, 0));
      expect(g(small, 140, 140), (BoxGrab.resize, 2));
      expect(g(small, 95, 112), (BoxGrab.resize, 0));
      expect(g(small, 138, 96), (BoxGrab.resize, 1));
      expect(g(small, 96, 136), (BoxGrab.resize, 3));
    });
    test('xa box -> none', () => expect(g(small, 200, 200).$1, BoxGrab.none));
    test('box lon: vung goc van la 26 px, con lai trong box la doi', () {
      const big = Rect.fromLTWH(100, 100, 200, 200);
      expect(g(big, 110, 110), (BoxGrab.resize, 0));
      expect(g(big, 120, 120).$1, BoxGrab.move);
      expect(g(big, 305, 200).$1, BoxGrab.move); // ngoài mép 5 px: vẫn tính là chạm box
      expect(g(big, 312, 200).$1, BoxGrab.none);
    });
  });
}
