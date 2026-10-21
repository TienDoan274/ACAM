/// Màu box Stage 2.
/// - Card + ảnh preview PNG: tô theo nguồn box với màu cố định [kindColors], khớp chú thích số lượng trong card
///   (ImageUtils.drawWellBoxes qua [vizPalette] / [pngLineWidth]).
/// - Màn hình phóng to (Stage2ViewerScreen): mọi box cuối cùng cùng 1 màu user chọn trên bảng màu + độ dày nét
///   (thanh kéo), lưu ở SharedPreferences.
library stage2_style;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'image_utils.dart';

class Stage2Style {
  static const _prefsKey = 'stage2_viewer_style';

  /// Nguồn box: YOLO khớp lưới / nội suy từ lưới / YOLO lệch nên dùng vị trí lưới / sinh từ 3 box tay.
  static const kinds = ['detected', 'filled', 'moved', 'manual'];
  static const kindColors = {
    'detected': 0xFF00B400,
    'filled': 0xFFFF8C00,
    'moved': 0xFFFFD700,
    'manual': 0xFF00BEFF,
  };

  /// Nét box trên ảnh preview PNG (≤2048 px).
  static const pngLineWidth = 2;

  /// Thanh kéo độ dày nét ở màn hình phóng to (px màn hình, không đổi khi zoom).
  static const minLineWidth = 0.5;
  static const maxLineWidth = 6.0;

  final int boxColor; // ARGB
  final double lineWidth;
  const Stage2Style(this.boxColor, this.lineWidth);

  static const standard = Stage2Style(0xFF00E676, 2.0);

  static int kindColor(String kind) => kindColors[kind]!;

  Stage2Style withColor(int argb) => Stage2Style(argb, lineWidth);
  Stage2Style withLineWidth(double w) => Stage2Style(boxColor, w.clamp(minLineWidth, maxLineWidth).toDouble());

  /// Nguồn của 1 box (map từ InferenceService / Stage2Meta.readBoxes).
  static String kindOf(Map<String, dynamic> box, {bool manualGeom = false}) => manualGeom
      ? 'manual'
      : (box['snapped'] == true ? 'moved' : (box['interpolated'] == true ? 'filled' : 'detected'));

  /// Mã màu Stage 2 (ImageUtils.stage2VizCodes) -> [r, g, b] cho drawWellBoxes (gửi được qua isolate).
  static Map<int, List<int>> vizPalette() {
    List<int> rgb(String k) {
      final c = kindColor(k);
      return [(c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF];
    }

    return {
      0: rgb('detected'),
      ImageUtils.stage2Interpolated: rgb('filled'),
      ImageUtils.stage2Snapped: rgb('moved'),
      ImageUtils.stage2Manual: rgb('manual'),
    };
  }

  Map<String, dynamic> toJson() => {'color': boxColor, 'line_width': lineWidth};

  static Future<Stage2Style> load() async {
    try {
      final s = (await SharedPreferences.getInstance()).getString(_prefsKey);
      if (s == null) return standard;
      final j = jsonDecode(s) as Map<String, dynamic>;
      final w = (j['line_width'] as num?)?.toDouble() ?? standard.lineWidth;
      return Stage2Style((j['color'] as num?)?.toInt() ?? standard.boxColor, standard.lineWidth).withLineWidth(w);
    } catch (_) {
      return standard;
    }
  }

  Future<void> save() async => (await SharedPreferences.getInstance()).setString(_prefsKey, jsonEncode(toJson()));
}
