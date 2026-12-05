/// Hàm thuần của màn hình Manual wells (không phụ thuộc widget) — test được bằng `flutter test`.
library manual_wells_logic;

import 'dart:ui';

import '../models/stage_meta.dart';

/// Điền sẵn ①②③④ từ lưới đã có (vd. kết quả tự động): 4 well góc của lưới -> chọn theo vị trí trên ảnh
/// (trên-trái, trên-phải, dưới-trái, dưới-phải).
ManualWells? prefillFromGrid(List<Map<String, dynamic>> boxes, int rows, int cols) {
  if (boxes.length != rows * cols || rows < 2 || cols < 2) return null;
  final idx = [0, cols - 1, (rows - 1) * cols, rows * cols - 1];
  Offset c(int i) => Offset(((boxes[i]['x1'] as num) + (boxes[i]['x2'] as num)) / 2,
      ((boxes[i]['y1'] as num) + (boxes[i]['y2'] as num)) / 2);
  int pick(double Function(Offset) score) => idx.reduce((a, b) => score(c(a)) >= score(c(b)) ? a : b);
  final tl = pick((p) => -(p.dx + p.dy)), tr = pick((p) => p.dx - p.dy);
  final bl = pick((p) => p.dy - p.dx), br = pick((p) => p.dx + p.dy);
  List<double> box(int i) => [for (final k in ['x1', 'y1', 'x2', 'y2']) (boxes[i][k] as num).toDouble()];
  final sameRow = tl ~/ cols == tr ~/ cols;
  return ManualWells([box(tl), box(tr), box(bl), box(br)], sameRow ? cols : rows, sameRow ? rows : cols, true);
}

/// Box ④ dự đoán từ ①②③ khi coi lưới là hình bình hành: tâm = tâm② + tâm③ − tâm① (kẹp vào trong ảnh),
/// kích thước = trung bình 3 box. Không phụ thuộc số well mỗi chiều.
Rect predictedFourthBox(Rect b1, Rect b2, Rect b3, double imgW, double imgH) {
  final c = b2.center + b3.center - b1.center;
  final center = Offset(c.dx.clamp(0.0, imgW - 1), c.dy.clamp(0.0, imgH - 1));
  return Rect.fromCenter(
      center: center, width: (b1.width + b2.width + b3.width) / 3, height: (b1.height + b2.height + b3.height) / 3);
}

/// Tứ giác ①②④③ lồi chặt (mọi tích có hướng của 2 cạnh liên tiếp cùng dấu và khác 0) <=> ④ nằm ở góc đối diện ①.
bool anchorsConvex(Offset c1, Offset c2, Offset c3, Offset c4) {
  final q = [c1, c2, c4, c3];
  var sign = 0;
  for (var i = 0; i < 4; i++) {
    final e1 = q[(i + 1) % 4] - q[i], e2 = q[(i + 2) % 4] - q[(i + 1) % 4];
    final cross = e1.dx * e2.dy - e1.dy * e2.dx;
    if (cross == 0) return false;
    final s = cross > 0 ? 1 : -1;
    if (sign == 0) {
      sign = s;
    } else if (s != sign) {
      return false;
    }
  }
  return true;
}

/// Bước chưa đặt box đầu tiên sau [after] (đi vòng qua mọi bước), null nếu đã đủ.
int? nextMissingStep(List<bool> placed, int after) {
  final n = placed.length;
  for (var i = 1; i <= n; i++) {
    final k = (after + i) % n;
    if (!placed[k]) return k;
  }
  return null;
}
