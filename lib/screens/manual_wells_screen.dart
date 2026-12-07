/// Stage 2 chỉnh tay: đánh dấu 4 well góc ① đầu-trái, ② cuối hàng trên cùng (phải), ③ cuối cột trái (dưới),
/// ④ góc đối diện ① trên plate đã warp + số well mỗi chiều -> app sinh toàn bộ lưới (khi detect tự động sai).
///
/// Luồng từng bước: mỗi bước tự phóng tới góc tương ứng của plate; user CHẠM vào well -> box hút vào
/// detection YOLO gần nhất (chấm xanh = well model tìm được) hoặc box cỡ mặc định. Đặt xong thì Ở LẠI bước đó
/// để xem / chỉnh box; bấm "Confirm" mới sang bước sau.
/// Bước ④: app đặt sẵn box dự đoán (② + ③ − ①, nét đứt, không hút vào YOLO); user sửa nếu lệch rồi Confirm.
/// Bước cuối: xem trước lưới trên cả plate + số well mỗi chiều + xác nhận. Box điền sẵn từ lưới tự động
/// ([ManualWellsScreen.startAtFirstStep]) -> vẫn mở ở bước ①, user xem từng góc rồi Confirm; lần chỉnh tay
/// trước đủ 4 box -> mở thẳng bước cuối; kết quả cũ chỉ có 3 box -> mở ở bước ④.
/// Nút của bước (Back / Confirm, hoặc Use this grid / Start over) nằm ở thanh cố định dưới panel: luôn thấy,
/// không phải cuộn (panel cao hơn màn hình điện thoại nằm ngang).
///
/// Trả về [ManualWells] 4 box (px ảnh warp): lưới là homography qua 4 tâm box. Lưới 16x24 + "Refine with
/// detector": InferenceService dùng làm lưới ban đầu rồi khớp với YOLO (chính xác ~1 px); kích thước khác:
/// lưới thuần hình học.
library manual_wells_screen;

export '../utils/manual_wells_logic.dart' show prefillFromGrid;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/stage_meta.dart';
import '../utils/manual_wells_logic.dart';
import '../utils/pipeline_config.dart';
import '../utils/well_grid.dart';
import '../widgets/help_example.dart';
import '../widgets/plate_edit_canvas.dart';

class ManualWellsScreen extends StatefulWidget {
  final EditImage image; // plate đã warp
  final WellGrid grid; // lưới cấu hình (16x24: vị trí dự kiến, preview)
  final ManualWells? initial;

  /// YOLO thô trên plate (px ảnh warp gốc): chấm "well model tìm được" + chạm hút box vào đó. null = không có.
  final Future<List<Det>> Function()? detectWells;

  /// [initial] là 4 well góc lấy từ lưới tự động (chưa ai kiểm): mở ở bước ① để user đi qua từng góc,
  /// thay vì mở thẳng bước xem lưới như khi mở lại lần chỉnh tay trước.
  final bool startAtFirstStep;

  const ManualWellsScreen(
      {super.key, required this.image, required this.grid, this.initial, this.detectWells, this.startAtFirstStep = false});

  @override
  State<ManualWellsScreen> createState() => _ManualWellsScreenState();
}

enum _Op { none, draw, move, resize }

double _median(List<double> v) {
  final s = [...v]..sort();
  final n = s.length;
  return n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2;
}

class _ManualWellsScreenState extends State<ManualWellsScreen> {
  static const double _hitRadius = 26; // px màn hình
  static const _review = 4; // bước cuối: xem lại lưới + số well
  static const _labels = ['①', '②', '③', '④'];
  static const _titles = [
    'First well',
    'Last well of the top row',
    'Last well of the left column',
    'Last well of the last row'
  ];
  static const _where = [
    'top-left corner of the grid',
    'right end of that row',
    'bottom end of that column',
    'corner opposite to ①'
  ];
  static const _colors = [Color(0xFFFF9800), Color(0xFF00E5FF), Color(0xFFFF4081), Color(0xFFB388FF)];
  static const _dotColor = Color(0xFF69F0AE);

  final _canvas = PlateEditController();
  final List<Rect?> _boxes = [null, null, null, null];

  /// Box ④ đã được user đặt / kéo / xác nhận. false: box ④ là box dự đoán từ ①②③ (nét đứt), tự tính lại.
  bool _fourthTouched = false;
  bool _snapFourthTouched = false;
  int _step = 0;
  int? _n12, _n13;
  bool _countsTouched = false;
  bool _refine = true;
  bool _dirty = false;
  int _rememberLong = 0, _rememberShort = 0;

  List<Det> _dets = const [];
  bool _detecting = false;
  late final List<Offset> _expected; // vị trí dự kiến ①②③④ theo template lưới -> phóng tới đúng góc
  late final double _pitch; // bước lưới dự kiến (px ảnh warp)

  _Op _op = _Op.none;
  int? _editK; // box đang sửa
  Offset _start = Offset.zero, _moveOffset = Offset.zero, _grabOffset = Offset.zero;
  Offset _downSrc = Offset.zero, _downScreen = Offset.zero;
  double _maxMove = 0; // px màn hình: < 10 -> chạm, không phải kéo
  double _lastScale = 1;
  List<Rect?>? _snap;

  PipelineConfig get _cfg => PipelineConfig.I;
  double get _w => widget.image.srcW.toDouble();
  double get _h => widget.image.srcH.toDouble();

  @override
  void initState() {
    super.initState();
    final m = widget.initial;
    if (m != null) {
      for (var k = 0; k < m.anchors.length && k < 4; k++) {
        final a = m.anchors[k];
        _boxes[k] = Rect.fromLTRB(a[0], a[1], a[2], a[3]);
      }
      _fourthTouched = m.anchors.length >= 4;
      _n12 = m.n12;
      _n13 = m.n13;
      _refine = m.refine;
      _countsTouched = true;
    }
    // Plate đã warp về khung chuẩn -> template lưới cho vị trí dự kiến của 3 well góc + bước lưới
    final g = widget.grid;
    final nodes = g.nodes(g.initialHomography(_w, _h));
    _pitch = g.pitch(nodes);
    final rows = g.p.rows, cols = g.p.cols;
    final corner = [
      for (final i in [0, cols - 1, (rows - 1) * cols, rows * cols - 1]) Offset(nodes[i][0], nodes[i][1])
    ];
    Offset pick(double Function(Offset) score) => corner.reduce((a, b) => score(a) >= score(b) ? a : b);
    _expected = [
      pick((p) => -(p.dx + p.dy)),
      pick((p) => p.dx - p.dy),
      pick((p) => p.dy - p.dx),
      pick((p) => p.dx + p.dy)
    ];
    _syncFourth();
    // Box từ lưới tự động -> bước ①. Còn lại: thiếu ①②③ -> bước thiếu đầu tiên; đủ nhưng ④ còn là box dự đoán
    // (kết quả cũ 3 box) -> bước ④; đủ cả 4 -> xem lưới
    _step = widget.startAtFirstStep
        ? 0
        : nextMissingStep([for (var k = 0; k < 3; k++) _boxes[k] != null], 2) ?? (_fourthTouched ? _review : 3);

    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _rememberLong = p.getInt('manual_wells_long') ?? 0;
        _rememberShort = p.getInt('manual_wells_short') ?? 0;
      });
    });
    final detect = widget.detectWells;
    if (detect != null) {
      _detecting = true;
      detect().then<void>((d) {
        if (mounted) {
          setState(() {
            _dets = d;
            _detecting = false;
          });
        }
      }, onError: (Object e) {
        if (mounted) setState(() => _detecting = false);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusStep();
    });
  }

  // ── Bước ──────────────────────────────────────────────────────────────────
  /// Box ④ chưa được user đụng tới: luôn bằng box dự đoán từ ①②③ (null khi ①②③ chưa đủ).
  void _syncFourth() {
    if (_fourthTouched) return;
    final a = _boxes[0], b = _boxes[1], c = _boxes[2];
    _boxes[3] = (a == null || b == null || c == null) ? null : predictedFourthBox(a, b, c, _w, _h);
  }

  void _goTo(int step) {
    setState(() {
      // Nút của panel bấm được bằng ngón thứ hai khi ngón đầu còn đặt trên canvas: chốt thao tác đang dở trước
      // (box đang đặt được hoàn tất như khi nhấc tay, không để lại box cỡ 0), rồi bỏ ảnh chụp trạng thái để ngón
      // còn trên canvas không hoàn tác được bước vừa chốt.
      _finishOp();
      _snap = null;
      _step = step;
    });
    _focusStep();
  }

  /// Bước ①②③④: phóng tới well đó (box đã có, hoặc vị trí dự kiến), lệch vào trong plate để thấy cả mép
  /// plate lẫn vài hàng / cột well; bước cuối: cả plate.
  void _focusStep() {
    if (_step == _review) {
      _canvas.fit();
      return;
    }
    final target = _boxes[_step]?.center ?? _expected[_step];
    final toMid = Offset(_w / 2, _h / 2) - target;
    final d = toMid.distance;
    _canvas.focus(d > 0 ? target + toMid / d * (2 * _pitch) : target, 9 * _pitch);
  }

  // ── Số well mỗi chiều ─────────────────────────────────────────────────────
  /// Mặc định: chiều dài hơn nhận số well lớn hơn (lần nhập trước, hoặc lưới cấu hình). Chưa đủ 3 box thì
  /// theo hướng ảnh: plate ngang -> hàng trên cùng (①→②) là chiều dài.
  (int, int) get _counts {
    if (_countsTouched && _n12 != null && _n13 != null) return (_n12!, _n13!);
    final long = _rememberLong >= 2 ? _rememberLong : math.max(_cfg.rows, _cfg.cols);
    final short = _rememberShort >= 2 ? _rememberShort : math.min(_cfg.rows, _cfg.cols);
    final b = _boxes;
    if (b[0] != null && b[1] != null && b[2] != null) {
      final d12 = (b[1]!.center - b[0]!.center).distance, d13 = (b[2]!.center - b[0]!.center).distance;
      return d12 >= d13 ? (long, short) : (short, long);
    }
    return _w >= _h ? (long, short) : (short, long);
  }

  void _setCounts(int n12, int n13) => setState(() {
        final mx = _cfg.manualMaxPerAxis;
        _n12 = n12.clamp(2, mx);
        _n13 = n13.clamp(2, mx);
        _countsTouched = true;
        _dirty = true;
      });

  /// Box dùng để dựng lưới (xem trước và kết quả "Use this grid"). ④ còn là box dự đoán (user chưa đặt, chưa
  /// Confirm) thì chỉ dùng ①②③: lưới affine như bản 3 box — box dự đoán chính là góc thứ 4 của hình bình hành
  /// đó nên không thêm thông tin, và chế độ lai không hút một box chưa ai kiểm vào YOLO. Kết quả cũ 3 box mở lại
  /// rồi dùng luôn vì vậy cho đúng lưới cũ.
  List<List<double>>? get _anchors {
    final used = _boxes.take(_fourthTouched ? 4 : 3);
    return used.any((b) => b == null) ? null : [for (final b in used) [b!.left, b.top, b.right, b.bottom]];
  }

  bool get _hybridPossible {
    final (n12, n13) = _counts;
    return widget.grid.isHybridCounts(n12, n13);
  }

  // ── Kiểm tra ──────────────────────────────────────────────────────────────
  (List<String>, List<String>) _check() {
    final missing = [for (var k = 0; k < 3; k++) if (_boxes[k] == null) _labels[k]];
    if (missing.isEmpty && _boxes[3] == null) missing.add(_labels[3]);
    if (missing.isNotEmpty) return (['mark well ${missing.join(' ')}'], <String>[]);
    final c = [for (final b in _boxes) b!.center];
    final e1 = c[1] - c[0], e2 = c[2] - c[0];
    final errors = <String>[], warns = <String>[];
    if (e1.distance < 1 || e2.distance < 1) return (['boxes overlap'], warns);
    final ang = math.acos(((e1.dx * e2.dx + e1.dy * e2.dy) / (e1.distance * e2.distance)).clamp(-1.0, 1.0)) * 180 / math.pi;
    if (ang < 60 || ang > 120) errors.add('② and ③ must be on different sides of ① (angle ${ang.round()}°)');
    if (_fourthTouched && !anchorsConvex(c[0], c[1], c[2], c[3])) errors.add('④ must be the corner opposite to ①');
    final (n12, n13) = _counts;
    final ratio = (e1.distance / (n12 - 1)) / (e2.distance / (n13 - 1));
    if (ratio < _cfg.manualPitchRatioMin || ratio > _cfg.manualPitchRatioMax) {
      warns.add('well spacing differs between the two directions (×${ratio.toStringAsFixed(2)}) — counts swapped?');
    }
    return (errors, warns);
  }

  // ── Chỉnh sửa ─────────────────────────────────────────────────────────────
  Offset _clamp(Offset p) => Offset(p.dx.clamp(0.0, _w - 1), p.dy.clamp(0.0, _h - 1));

  /// Cạnh box mặc định khi chạm ở chỗ không có chấm YOLO: trung vị box YOLO; không có thì trung bình các box
  /// tay đã đặt — trừ box [k] đang đặt (lúc này còn là hình cỡ 0 tại điểm chạm) và box dự đoán ④; không có nữa
  /// thì 0.8 bước lưới.
  double _defaultSide(int k) {
    if (_dets.isNotEmpty) return _median([for (final d in _dets) ((d.x2 - d.x1) + (d.y2 - d.y1)) / 2]);
    final set = [
      for (var i = 0; i < 4; i++)
        if (i != k && _boxes[i] != null && (i < 3 || _fourthTouched)) _boxes[i]!
    ];
    if (set.isNotEmpty) return set.map((r) => (r.width + r.height) / 2).reduce((a, b) => a + b) / set.length;
    return 0.8 * _pitch;
  }

  /// Chạm tại [p]: box YOLO có tâm gần nhất (trong 0.6 bước lưới), không có thì box vuông cỡ mặc định.
  void _place(int k, Offset p) {
    Det? best;
    var bd = 0.6 * _pitch;
    for (final d in _dets) {
      final dist = (Offset(d.cx, d.cy) - p).distance;
      if (dist < bd) {
        bd = dist;
        best = d;
      }
    }
    _boxes[k] = best != null
        ? Rect.fromLTRB(best.x1, best.y1, best.x2, best.y2)
        : Rect.fromCenter(center: p, width: _defaultSide(k), height: _defaultSide(k));
  }

  void _onStart(Offset src, PlateView v) {
    _lastScale = v.scale;
    _snap = List.of(_boxes);
    _snapFourthTouched = _fourthTouched;
    _downSrc = _clamp(src);
    _downScreen = v.toScreen(src);
    _maxMove = 0;
    setState(() {
      _op = _Op.none;
      _editK = null;
      if (_step < _review) {
        // Bước ①②③④: góc box -> đổi cỡ; trong box -> dời; chỗ trống -> box mới (chạm hoặc kéo để vẽ).
        // Chỉ box của bước hiện tại sửa được, box khác không bị đụng nhầm khi đặt well kề bên.
        final a = _boxes[_step];
        if (a != null) {
          final corners = [a.topLeft, a.topRight, a.bottomRight, a.bottomLeft];
          final (grab, i) = grabBox(Rect.fromPoints(v.toScreen(a.topLeft), v.toScreen(a.bottomRight)), _downScreen,
              radius: _hitRadius);
          if (grab == BoxGrab.resize) {
            _op = _Op.resize;
            _editK = _step;
            _start = corners[(i + 2) % 4]; // góc đối diện đứng yên
            _grabOffset = corners[i] - src; // góc đi theo ngón tay, không nhảy tới điểm chạm
            return;
          }
          if (grab == BoxGrab.move) {
            _op = _Op.move;
            _editK = _step;
            _moveOffset = a.topLeft - src;
            return;
          }
        }
        _op = _Op.draw;
        _editK = _step;
        _start = _downSrc;
        _grabOffset = Offset.zero;
        if (_step == 3) _fourthTouched = true;
        _boxes[_step] = Rect.fromPoints(_start, _start);
        return;
      }
      // Bước cuối: kéo box để tinh chỉnh (lưới xem trước chạy theo), chạm box -> làm lại bước đó
      for (var k = 0; k < 4; k++) {
        final b = _boxes[k];
        if (b != null && b.inflate(8 / v.scale).contains(src)) {
          _op = _Op.move;
          _editK = k;
          _moveOffset = b.topLeft - src;
          return;
        }
      }
    });
  }

  void _onUpdate(Offset src, PlateView v) {
    final k = _editK;
    if (k == null) return;
    _maxMove = math.max(_maxMove, (v.toScreen(src) - _downScreen).distance);
    setState(() {
      switch (_op) {
        case _Op.draw:
        case _Op.resize:
          _boxes[k] = Rect.fromPoints(_start, _clamp(src + _grabOffset));
        case _Op.move:
          final b = _boxes[k];
          if (b == null) return;
          _boxes[k] = (src + _moveOffset) & b.size;
        case _Op.none:
          return;
      }
      if (k == 3) {
        _fourthTouched = true;
      } else {
        _syncFourth();
      }
      _dirty = true;
    });
  }

  /// Kết thúc thao tác đang dở trên canvas như khi nhấc tay (không gọi setState). Trả (bước cần mở lại khi chạm
  /// 1 box ở màn xem lưới, có vừa đặt box hay không).
  (int?, bool) _finishOp() {
    final k = _editK, op = _op;
    final tap = _maxMove < 10;
    int? next;
    var placed = false;
    _op = _Op.none;
    _editK = null;
    if (k == null) return (null, false);
    if (_step < _review) {
      // Chạm (kể cả chạm vào box cũ hay sát góc của nó) = đặt box tại điểm chạm; kéo chỗ trống = box vẽ tay.
      // KHÔNG tự sang bước sau: user xem / chỉnh box rồi bấm Confirm.
      if (op == _Op.draw || tap) {
        final b = _boxes[k];
        if (op != _Op.draw || b == null || b.width * _lastScale < 10 || b.height * _lastScale < 10) _place(k, _downSrc);
        if (k == 3) _fourthTouched = true;
        _dirty = true;
        placed = true;
      }
      if (k < 3) _syncFourth();
    } else if (op == _Op.move && tap) {
      final s = _snap;
      if (s != null) {
        _boxes[k] = s[k];
        _fourthTouched = _snapFourthTouched;
      }
      next = k;
    }
    return (next, placed);
  }

  void _onEnd() {
    int? next;
    var placed = false;
    setState(() => (next, placed) = _finishOp());
    final n = next;
    if (n != null) {
      _goTo(n);
    } else if (placed) {
      _focusStep(); // đưa khung nhìn về box vừa đặt
    }
  }

  void _onCancel() => setState(() {
        final s = _snap;
        if (s != null) {
          for (var k = 0; k < 4; k++) {
            _boxes[k] = s[k];
          }
          _fourthTouched = _snapFourthTouched;
        }
        _op = _Op.none;
        _editK = null;
      });

  void _startOver() {
    setState(() {
      // Bỏ luôn thao tác đang dở (ngón còn trên canvas): không chốt, không hoàn tác được về các box vừa xoá
      _op = _Op.none;
      _editK = null;
      _snap = null;
      for (var k = 0; k < 4; k++) {
        _boxes[k] = null;
      }
      _fourthTouched = false;
      _dirty = true;
    });
    _goTo(0);
  }

  // ── Vẽ ────────────────────────────────────────────────────────────────────
  void _paint(Canvas canvas, PlateView v) {
    // Well model tìm được (YOLO): chấm nhỏ — chạm gần chấm thì box hút vào đó
    if (_dets.isNotEmpty) {
      final dot = Paint()..color = _dotColor.withValues(alpha: 0.9);
      final r = (0.1 * _pitch * v.scale).clamp(1.5, 4.0);
      for (final d in _dets) {
        canvas.drawCircle(v.toScreen(Offset(d.cx, d.cy)), r, dot);
      }
    }
    final anchors = _anchors;
    final (errors, _) = _check();
    if (anchors != null && errors.isEmpty) {
      final (n12, n13) = _counts;
      final g = widget.grid.fromAnchors(anchors, n12, n13);
      final p = Paint()
        ..color = Colors.white.withValues(alpha: _step == _review ? 0.8 : 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      for (final b in g.boxes) {
        canvas.drawRect(Rect.fromPoints(v.toScreen(Offset(b[0], b[1])), v.toScreen(Offset(b[2], b[3]))), p);
      }
    }
    for (var k = 0; k < 4; k++) {
      final b = _boxes[k];
      if (b == null) continue;
      final current = k == _step;
      final r = Rect.fromPoints(v.toScreen(b.topLeft), v.toScreen(b.bottomRight));
      final stroke = Paint()
        ..color = _colors[k]
        ..style = PaintingStyle.stroke
        ..strokeWidth = current ? 3 : 2;
      if (k == 3 && !_fourthTouched) {
        _dashedRect(canvas, r, stroke); // box ④ dự đoán, chưa được user xác nhận
      } else {
        canvas.drawRect(r, stroke);
      }
      final tp = TextPainter(
        text: TextSpan(
            text: _labels[k],
            style: TextStyle(color: _colors[k], fontSize: 16, fontWeight: FontWeight.bold, shadows: const [
              Shadow(color: Colors.black, blurRadius: 3),
            ])),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, r.topLeft - Offset(0, tp.height + 1));
      if (current) {
        for (final c in [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft]) {
          canvas.drawCircle(c, 6, Paint()..color = _colors[k]);
        }
      }
    }
  }

  void _dashedRect(Canvas canvas, Rect r, Paint p) {
    const dash = 7.0, gap = 5.0;
    void line(Offset a, Offset b) {
      final len = (b - a).distance;
      if (len <= 0) return;
      final dir = (b - a) / len;
      for (var t = 0.0; t < len; t += dash + gap) {
        canvas.drawLine(a + dir * t, a + dir * math.min(t + dash, len), p);
      }
    }

    line(r.topLeft, r.topRight);
    line(r.topRight, r.bottomRight);
    line(r.bottomRight, r.bottomLeft);
    line(r.bottomLeft, r.topLeft);
  }

  Future<void> _confirm() async {
    final (n12, n13) = _counts;
    final p = await SharedPreferences.getInstance();
    await p.setInt('manual_wells_long', math.max(n12, n13));
    await p.setInt('manual_wells_short', math.min(n12, n13));
    if (!mounted) return;
    Navigator.pop(context, ManualWells(_anchors!, n12, n13, _refine && _hybridPossible));
  }

  Future<void> _maybePop() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your well boxes will be lost.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.pop(context);
  }

  // ── Panel ─────────────────────────────────────────────────────────────────
  Color _stepColor(int k) => k < _review ? _colors[k] : Colors.teal;

  Widget _stepTile(int k) {
    final active = _step == k;
    final done = k < _review && _boxes[k] != null && (k < 3 || _fourthTouched);
    final color = _stepColor(k);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => _goTo(k),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: active ? color.withValues(alpha: 0.15) : null,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: active ? color : Colors.transparent),
          ),
          child: Row(children: [
            Container(
              width: 20,
              height: 20,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: k < _review
                  ? Text('${k + 1}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black))
                  : const Icon(Icons.grid_on, size: 12, color: Colors.white),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(k < _review ? _titles[k] : 'Check grid & confirm',
                  style: TextStyle(fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.normal)),
            ),
            if (done) const Icon(Icons.check, size: 16, color: Colors.green),
          ]),
        ),
      ),
    );
  }

  Widget _stepper(String label, int value, void Function(int) onChanged) => Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
        IconButton(
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove_circle_outline, size: 20),
          onPressed: () => onChanged(value - 1),
        ),
        SizedBox(width: 28, child: Text('$value', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold))),
        IconButton(
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline, size: 20),
          onPressed: () => onChanged(value + 1),
        ),
      ]);

  Widget _note(IconData icon, Color color, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: color))),
        ]),
      );

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Text(text, style: TextStyle(fontSize: 11, color: Colors.grey[600])),
      );

  List<Widget> _placeBody(int k) => [
        Text(
            k == 3 && !_fourthTouched
                ? 'Check the dashed box: it should sit on the ${_titles[k].toLowerCase()} — ${_where[k]}.'
                : 'Tap the ${_titles[k].toLowerCase()} — ${_where[k]}.',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        if (k == 3 && !_fourthTouched) _hint('Predicted from ①②③. If it is off, tap the right well or drag the box.'),
        if (_detecting)
          _hint('Finding wells…')
        else if (_dets.isNotEmpty)
          _hint('Green dots = wells the model found. Your tap snaps to the nearest dot.')
        else
          _hint('Your tap places a box on that well.'),
        if (_boxes[k] != null) _hint('Wrong well? Just tap the right one. Drag the box to move it, its corners to resize.'),
        if (_boxes[k] != null) _hint('Happy with the box? Press Confirm to go on.'),
      ];

  /// Thanh nút cố định dưới panel (ngoài ListView): luôn nằm trong màn hình.
  Widget _actionBar() {
    if (_step == _review) {
      final (errors, _) = _check();
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FilledButton.icon(
          onPressed: errors.isEmpty ? _confirm : null,
          icon: const Icon(Icons.check, size: 18),
          label: const Text('Use this grid'),
        ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: _startOver,
          icon: const Icon(Icons.restart_alt, size: 18),
          label: const Text('Start over'),
        ),
      ]);
    }
    final k = _step;
    // Wrap, không phải Row: "Back" + "Confirm & check grid" rộng hơn panel 240 px -> tự xuống dòng thay vì tràn
    return Wrap(alignment: k > 0 ? WrapAlignment.spaceBetween : WrapAlignment.end, runSpacing: 4, children: [
      if (k > 0) TextButton(onPressed: () => _goTo(k - 1), child: const Text('Back')),
      FilledButton.tonal(
        onPressed: _boxes[k] != null
            ? () {
                if (k == 3) _fourthTouched = true;
                _goTo(k + 1);
              }
            : null,
        child: Text(k < 3 ? 'Confirm' : 'Confirm & check grid'),
      ),
    ]);
  }

  List<Widget> _reviewBody() {
    final (errors, warns) = _check();
    final (n12, n13) = _counts;
    final hybrid = _hybridPossible;
    return [
      const Text('Every white box should sit on a well.', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      _hint('Tap ①②③④ on the photo to redo one, or drag it to fine-tune.'),
      const SizedBox(height: 4),
      _stepper('Wells in the top row (① → ②)', n12, (v) => _setCounts(v, n13)),
      _stepper('Wells in the left column (① → ③)', n13, (v) => _setCounts(n12, v)),
      Row(children: [
        Expanded(child: Text('${n12 * n13} wells in total', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
        TextButton.icon(
          onPressed: () => _setCounts(n13, n12),
          icon: const Icon(Icons.swap_horiz, size: 16),
          label: const Text('Swap', style: TextStyle(fontSize: 12)),
        ),
      ]),
      SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        value: _refine && hybrid,
        onChanged: hybrid ? (v) => setState(() => _refine = v) : null,
        title: const Text('Refine with detector', style: TextStyle(fontSize: 12)),
        subtitle: Text(
            hybrid
                ? 'Snap the grid to wells found by the model (recommended)'
                : 'Only for ${_cfg.rows}×${_cfg.cols} plates — boxes will be placed from your corner wells',
            style: const TextStyle(fontSize: 10)),
      ),
      for (final e in errors) _note(Icons.error_outline, Colors.red, e),
      for (final w in warns) _note(Icons.warning_amber, Colors.orange, w),
      if (errors.isEmpty && warns.isEmpty) _note(Icons.check_circle_outline, Colors.green, 'Grid preview looks consistent'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final (n12, n13) = _counts;
    final insets = MediaQuery.of(context).systemGestureInsets;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybePop();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: AppBar(toolbarHeight: 44, title: const Text('Manual wells', style: TextStyle(fontSize: 15))),
        body: Row(children: [
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: insets.left),
              child: PlateEditCanvas(
                image: widget.image,
                controller: _canvas,
                paintOverlay: _paint,
                onEditStart: _onStart,
                onEditUpdate: _onUpdate,
                onEditEnd: _onEnd,
                onEditCancel: _onCancel,
                loupeAt: switch (_op) {
                  _Op.draw || _Op.resize => _nonStartCorner(_editK == null ? null : _boxes[_editK!]),
                  _Op.move => _editK == null ? null : _boxes[_editK!]?.center,
                  _Op.none => null,
                },
              ),
            ),
          ),
          SizedBox(
            width: 260,
            child: Padding(
              padding: EdgeInsets.fromLTRB(10, 8, 10 + insets.right, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: ListView(children: [
                _WellsDiagram(nx: n12, ny: n13, step: _step, done: [for (final b in _boxes) b != null]),
                const SizedBox(height: 6),
                for (var k = 0; k <= _review; k++) _stepTile(k),
                const Divider(height: 12),
                ...(_step < _review ? _placeBody(_step) : _reviewBody()),
                ValueListenableBuilder<bool>(
                  valueListenable: _canvas.zoomed,
                  builder: (_, zoomed, __) {
                    if (zoomed) {
                      return TextButton.icon(
                        onPressed: _canvas.fit,
                        icon: const Icon(Icons.zoom_out_map, size: 16),
                        label: const Text('Show whole plate', style: TextStyle(fontSize: 12)),
                      );
                    }
                    if (_step < _review) {
                      return TextButton.icon(
                        onPressed: _focusStep,
                        icon: const Icon(Icons.zoom_in, size: 16),
                        label: Text('Zoom to well ${_labels[_step]}', style: const TextStyle(fontSize: 12)),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
                TextButton.icon(
                  onPressed: () => HelpExample.show(context, 'assets/help/wells_example.jpg', 'Which 4 wells to mark'),
                  icon: const Icon(Icons.photo_outlined, size: 16),
                  label: const Text('Example on a real plate', style: TextStyle(fontSize: 12)),
                ),
                _hint('Two fingers: zoom and pan.'),
                ])),
                const Divider(height: 10),
                _actionBar(),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  /// Góc box đang kéo (không phải góc cố định [_start]) — tâm kính lúp khi vẽ / đổi cỡ.
  Offset? _nonStartCorner(Rect? b) {
    if (b == null) return null;
    Offset far = b.topLeft;
    var best = -1.0;
    for (final c in [b.topLeft, b.topRight, b.bottomRight, b.bottomLeft]) {
      final d = (c - _start).distance;
      if (d > best) {
        best = d;
        far = c;
      }
    }
    return far;
  }
}

/// Sơ đồ plate nhỏ trong panel: lưới nx x ny chấm, 4 well ①②③④ tô màu (bước hiện tại có viền trắng);
/// bước cuối thêm số well mỗi chiều.
class _WellsDiagram extends StatelessWidget {
  final int nx, ny, step;
  final List<bool> done;
  const _WellsDiagram({required this.nx, required this.ny, required this.step, required this.done});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cell = math.min(c.maxWidth / (nx + 1), 100 / (ny + 1));
      return SizedBox(
        width: c.maxWidth,
        height: cell * (ny + 1),
        child: CustomPaint(painter: _DiagramPainter(nx, ny, step, done)),
      );
    });
  }
}

class _DiagramPainter extends CustomPainter {
  final int nx, ny, step;
  final List<bool> done;
  _DiagramPainter(this.nx, this.ny, this.step, this.done);

  static const _colors = _ManualWellsScreenState._colors;

  void _text(Canvas canvas, String s, Offset center, double size, Color color, {Color? bg}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontSize: size, fontWeight: FontWeight.bold, color: color)),
      textDirection: TextDirection.ltr,
    )..layout();
    if (bg != null) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(center: center, width: tp.width + 8, height: tp.height + 2), const Radius.circular(4)),
          Paint()..color = bg);
    }
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cell = math.min(size.width / (nx + 1), size.height / (ny + 1));
    final pw = cell * (nx + 1), ph = cell * (ny + 1);
    final o = Offset((size.width - pw) / 2, (size.height - ph) / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(o & Size(pw, ph), Radius.circular(cell * 0.6)),
        Paint()..color = const Color(0xFF37474F));
    Offset at(int c, int r) => o + Offset((c + 1) * cell, (r + 1) * cell);
    final dot = Paint()..color = const Color(0xFF90A4AE);
    final rd = math.max(0.7, cell * 0.28);
    for (var r = 0; r < ny; r++) {
      for (var c = 0; c < nx; c++) {
        canvas.drawCircle(at(c, r), rd, dot);
      }
    }
    if (step == 4) {
      final line = Paint()
        ..color = Colors.white70
        ..strokeWidth = 1.5;
      canvas.drawLine(at(0, 0), at(nx - 1, 0), line);
      canvas.drawLine(at(0, 0), at(0, ny - 1), line);
      _text(canvas, '$nx', (at(0, 0) + at(nx - 1, 0)) / 2, 10, Colors.white, bg: Colors.black87);
      _text(canvas, '$ny', (at(0, 0) + at(0, ny - 1)) / 2, 10, Colors.white, bg: Colors.black87);
    }
    final pos = [at(0, 0), at(nx - 1, 0), at(0, ny - 1), at(nx - 1, ny - 1)];
    for (var k = 0; k < 4; k++) {
      final current = k == step;
      final r = current ? math.max(7.0, cell * 0.9) : math.max(5.5, cell * 0.7);
      canvas.drawCircle(pos[k], r, Paint()..color = _colors[k].withValues(alpha: current || done[k] ? 1 : 0.5));
      if (current) {
        canvas.drawCircle(
            pos[k],
            r + 1.5,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2);
      }
      _text(canvas, '${k + 1}', pos[k], r * 1.2, Colors.black);
    }
  }

  @override
  bool shouldRepaint(covariant _DiagramPainter old) =>
      old.nx != nx || old.ny != ny || old.step != step || old.done.join() != done.join();
}
