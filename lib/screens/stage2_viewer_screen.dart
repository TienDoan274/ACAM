/// Xem kết quả Stage 2 phóng to: plate đã warp + box vẽ vector (nét giữ nguyên độ dày khi zoom). Ba chế độ
/// ([Stage2View]):
/// - Grid: các box cuối cùng của lưới, cùng 1 màu.
/// - Detector: mọi box thô của YOLO, trước khi ghép lưới, cùng 1 màu.
/// - Compare: box cuối tô theo nguồn (màu của card: giữ box YOLO / kéo về lưới / nội suy) + box thô bị bỏ màu đỏ.
/// Hai chế độ sau cần box thô lưu kèm kết quả ([Stage2Raw]); không có (kết quả cũ, hình học thuần) thì bị khoá.
///
/// Panel: chọn màu trên bảng màu (sắc độ × độ sáng) + độ dày nét bằng thanh kéo; lưu [Stage2Style].
/// Ảnh preview trong card không đổi (vẫn tô theo nguồn box, khớp chú thích số lượng).
/// Ảnh hiển thị là bản ≤2048 px (prepareEditImage): ảnh >4096 px vượt giới hạn texture GLES trên máy test.
library stage2_viewer_screen;

import 'dart:io';

import 'package:flutter/material.dart';

import '../models/stage_meta.dart' show Stage2Raw;
import '../utils/stage2_style.dart';
import '../widgets/plate_edit_canvas.dart' show EditImage;

enum Stage2View { grid, detector, compare }

class Stage2ViewerScreen extends StatefulWidget {
  final EditImage image; // plate đã warp
  final List<Map<String, dynamic>> boxes; // box cuối cùng, px ảnh warp gốc
  final Stage2Raw? raw; // box thô của detector; null -> chỉ có chế độ Grid
  final String title;
  final String? summary;

  const Stage2ViewerScreen({
    super.key,
    required this.image,
    required this.boxes,
    this.raw,
    required this.title,
    this.summary,
  });

  @override
  State<Stage2ViewerScreen> createState() => _Stage2ViewerScreenState();
}

class _Stage2ViewerScreenState extends State<Stage2ViewerScreen> {
  final _tc = TransformationController();
  Stage2Style _style = Stage2Style.standard;
  bool _panel = true;
  Stage2View _view = Stage2View.grid;

  static const _droppedColor = 0xFFE53935; // box thô không ô nào dùng (chế độ Compare)
  static const _compareKinds = ['detected', 'moved', 'filled'];

  static List<double> _xyxy(Map<String, dynamic> b) =>
      [for (final k in const ['x1', 'y1', 'x2', 'y2']) (b[k] as num).toDouble()];

  /// Box cuối theo nguồn (chế độ Compare).
  late final Map<String, List<List<double>>> _byKind = {
    for (final k in _compareKinds)
      k: [
        for (final b in widget.boxes)
          if (Stage2Style.kindOf(b) == k) _xyxy(b)
      ],
  };

  late final List<List<double>> _dropped = [
    if (widget.raw != null)
      for (final i in widget.raw!.dropped) widget.raw!.boxes[i]
  ];

  /// Các lớp box sẽ vẽ: (box [x1, y1, x2, y2, ...], màu ARGB).
  List<(List<List<double>>, int)> get _layers {
    final raw = widget.raw;
    switch (raw == null ? Stage2View.grid : _view) {
      case Stage2View.grid:
        return [([for (final b in widget.boxes) _xyxy(b)], _style.boxColor)];
      case Stage2View.detector:
        return [(raw!.boxes, _style.boxColor)];
      case Stage2View.compare:
        return [
          for (final k in _compareKinds) (_byKind[k]!, Stage2Style.kindColor(k)),
          (_dropped, _droppedColor),
        ];
    }
  }

  @override
  void initState() {
    super.initState();
    Stage2Style.load().then((s) {
      if (mounted) setState(() => _style = s);
    });
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  void _update(Stage2Style s, {bool save = true}) {
    setState(() => _style = s);
    if (save) s.save();
  }

  @override
  Widget build(BuildContext context) {
    final im = widget.image;
    final insets = MediaQuery.of(context).systemGestureInsets;
    final hasRaw = widget.raw != null;
    final view = hasRaw ? _view : Stage2View.grid;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        toolbarHeight: 44,
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, style: const TextStyle(fontSize: 14), overflow: TextOverflow.ellipsis),
        actions: [
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: () => setState(() => _panel = !_panel),
            icon: const Icon(Icons.palette_outlined, size: 18),
            label: Text(_panel ? 'Hide panel' : 'Box style'),
          ),
        ],
      ),
      body: Row(children: [
        Expanded(
          child: InteractiveViewer(
            transformationController: _tc,
            minScale: 1,
            maxScale: 12,
            child: Center(
              child: AspectRatio(
                aspectRatio: im.dispW / im.dispH,
                child: Stack(fit: StackFit.expand, children: [
                  Image.file(File(im.path), fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                  CustomPaint(painter: _BoxesPainter(_layers, _style.lineWidth, _tc, im.srcW, im.srcH)),
                ]),
              ),
            ),
          ),
        ),
        if (_panel)
          Container(
            width: 230,
            color: Theme.of(context).colorScheme.surface,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.1,
              child: ListView(
                padding: EdgeInsets.fromLTRB(10, 10, 10 + insets.right, 10),
                children: [
                  SegmentedButton<Stage2View>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
                      textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 11)),
                    ),
                    segments: [
                      const ButtonSegment(value: Stage2View.grid, label: Text('Grid')),
                      ButtonSegment(value: Stage2View.detector, label: const Text('Detector'), enabled: hasRaw),
                      ButtonSegment(value: Stage2View.compare, label: const Text('Compare'), enabled: hasRaw),
                    ],
                    selected: {view},
                    onSelectionChanged: (s) => setState(() => _view = s.first),
                  ),
                  if (!hasRaw)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('Rerun Stage 2 to see detector boxes',
                          style: TextStyle(fontSize: 11, color: Colors.grey[600])),
                    ),
                  const SizedBox(height: 10),
                  Text(
                      view == Stage2View.detector
                          ? '${widget.raw!.boxes.length} detector boxes'
                          : '${widget.boxes.length} wells',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                  if (view == Stage2View.detector)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text('What the model found, before the grid is fitted',
                          style: TextStyle(fontSize: 11, color: Colors.grey[700])),
                    )
                  else if (widget.summary != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(widget.summary!, style: TextStyle(fontSize: 11, color: Colors.grey[700])),
                    ),
                  const SizedBox(height: 10),
                  if (view == Stage2View.compare) ...[
                    _legend(Stage2Style.kindColor('detected'), '${_byKind['detected']!.length} detected'),
                    _legend(Stage2Style.kindColor('moved'), '${_byKind['moved']!.length} moved onto grid'),
                    _legend(Stage2Style.kindColor('filled'), '${_byKind['filled']!.length} filled from grid'),
                    _legend(_droppedColor, '${_dropped.length} detector boxes ignored'),
                  ] else ...[
                    Row(children: [
                      const Expanded(child: Text('Box color', style: TextStyle(fontSize: 12))),
                      _StylePreview(_style),
                    ]),
                    const SizedBox(height: 6),
                    _PaletteBoard(
                      argb: _style.boxColor,
                      onChanged: (c) => _update(_style.withColor(c), save: false),
                      onChangeEnd: () => _style.save(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(children: [
                    const Expanded(child: Text('Line width', style: TextStyle(fontSize: 12))),
                    Text('${_style.lineWidth.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')} px',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ]),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                      trackHeight: 3,
                    ),
                    child: Slider(
                      min: Stage2Style.minLineWidth,
                      max: Stage2Style.maxLineWidth,
                      divisions: ((Stage2Style.maxLineWidth - Stage2Style.minLineWidth) / 0.25).round(),
                      value: _style.lineWidth,
                      onChanged: (v) => _update(_style.withLineWidth(v), save: false),
                      onChangeEnd: (_) => _style.save(),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _update(Stage2Style.standard),
                      icon: const Icon(Icons.restart_alt, size: 16),
                      label: const Text('Default style', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  Text(
                    view == Stage2View.compare
                        ? 'Colours show where each box comes from. The line width stays the same on screen '
                            'at any zoom. Pinch to zoom.'
                        : 'Tap or drag on the palette to pick a colour. The line width stays the same on screen '
                            'at any zoom. Pinch to zoom.',
                    style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                  ),
                ],
              ),
            ),
          ),
      ]),
    );
  }
}

/// 1 dòng chú giải chế độ Compare: ô viền màu + số lượng.
Widget _legend(int argb, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(border: Border.all(color: Color(argb), width: 2.5)),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
      ]),
    );

/// Mẫu nét hiện tại: ô vuông viền màu + độ dày đang chọn, trên nền xám như plate.
class _StylePreview extends StatelessWidget {
  final Stage2Style style;
  const _StylePreview(this.style);

  @override
  Widget build(BuildContext context) => Container(
        width: 44,
        height: 30,
        color: const Color(0xFF9E9E9E),
        alignment: Alignment.center,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(border: Border.all(color: Color(style.boxColor), width: style.lineWidth)),
        ),
      );
}

/// Bảng màu: ngang = sắc độ (hue 0..360), dọc = độ sáng HSL (trên trắng -> giữa màu thuần -> dưới đen).
/// Chạm hoặc kéo để chọn. Kéo dọc thắng cuộn của ListView (detector nằm trong nhận sự kiện trước).
class _PaletteBoard extends StatelessWidget {
  final int argb;
  final ValueChanged<int> onChanged;
  final VoidCallback onChangeEnd;
  const _PaletteBoard({required this.argb, required this.onChanged, required this.onChangeEnd});

  static const height = 120.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, cons) {
        final size = Size(cons.maxWidth, height);
        void pick(Offset p) {
          final x = p.dx.clamp(0.0, size.width), y = p.dy.clamp(0.0, size.height);
          final hue = (x / size.width * 360).clamp(0.0, 359.9);
          final light = (1 - y / size.height).clamp(0.0, 1.0);
          onChanged(HSLColor.fromAHSL(1, hue, 1, light).toColor().toARGB32());
        }

        return GestureDetector(
          onTapDown: (d) => pick(d.localPosition),
          onTapUp: (_) => onChangeEnd(),
          onVerticalDragStart: (d) => pick(d.localPosition),
          onVerticalDragUpdate: (d) => pick(d.localPosition),
          onVerticalDragEnd: (_) => onChangeEnd(),
          onHorizontalDragStart: (d) => pick(d.localPosition),
          onHorizontalDragUpdate: (d) => pick(d.localPosition),
          onHorizontalDragEnd: (_) => onChangeEnd(),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: CustomPaint(size: size, painter: _PalettePainter(Color(argb))),
          ),
        );
      });
}

class _PalettePainter extends CustomPainter {
  final Color selected;
  _PalettePainter(this.selected);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(colors: [
            for (var h = 0; h <= 360; h += 60) HSLColor.fromAHSL(1, h % 360, 1, 0.5).toColor(),
          ]).createShader(rect));
    // HSL với S = 1: L > 0.5 là pha tuyến tính với trắng, L < 0.5 với đen -> khớp đúng màu pick() trả về
    canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFFFFF), Color(0x00FFFFFF), Color(0x00000000), Color(0xFF000000)],
            stops: [0, 0.5, 0.5, 1],
          ).createShader(rect));
    final hsl = HSLColor.fromColor(selected);
    final p = Offset(hsl.hue / 360 * size.width, (1 - hsl.lightness) * size.height);
    canvas.drawCircle(p, 8, Paint()..color = selected);
    canvas.drawCircle(
        p,
        8,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = Colors.white);
    canvas.drawCircle(
        p,
        9.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.black);
  }

  @override
  bool shouldRepaint(covariant _PalettePainter old) => old.selected != selected;
}

class _BoxesPainter extends CustomPainter {
  final List<(List<List<double>>, int)> layers; // (box [x1, y1, x2, y2, ...] px ảnh warp gốc, màu ARGB)
  final double lineWidth;
  final TransformationController tc;
  final int srcW, srcH;

  _BoxesPainter(this.layers, this.lineWidth, this.tc, this.srcW, this.srcH) : super(repaint: tc);

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / srcW, sy = size.height / srcH;
    // Nét tính theo px màn hình: chia cho mức zoom để không dày lên khi phóng to
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = lineWidth / tc.value.getMaxScaleOnAxis();
    for (final (boxes, argb) in layers) {
      paint.color = Color(argb);
      for (final b in boxes) {
        canvas.drawRect(Rect.fromLTRB(b[0] * sx, b[1] * sy, b[2] * sx, b[3] * sy), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BoxesPainter old) => true;
}
