/// Xem kết quả Stage 2 phóng to: plate đã warp + các box cuối cùng của lưới, vẽ vector (nét giữ nguyên độ dày
/// khi zoom), tất cả cùng 1 màu.
///
/// Panel: chọn màu trên bảng màu (sắc độ × độ sáng) + độ dày nét bằng thanh kéo; lưu [Stage2Style].
/// Ảnh preview trong card không đổi (vẫn tô theo nguồn box, khớp chú thích số lượng).
/// Ảnh hiển thị là bản ≤2048 px (prepareEditImage): ảnh >4096 px vượt giới hạn texture GLES trên máy test.
library stage2_viewer_screen;

import 'dart:io';

import 'package:flutter/material.dart';

import '../utils/stage2_style.dart';
import '../widgets/plate_edit_canvas.dart' show EditImage;

class Stage2ViewerScreen extends StatefulWidget {
  final EditImage image; // plate đã warp
  final List<Map<String, dynamic>> boxes; // box cuối cùng, px ảnh warp gốc
  final String title;
  final String? summary;

  const Stage2ViewerScreen({
    super.key,
    required this.image,
    required this.boxes,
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
                  CustomPaint(painter: _BoxesPainter(widget.boxes, _style, _tc, im.srcW, im.srcH)),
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
                  Text('${widget.boxes.length} wells',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                  if (widget.summary != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(widget.summary!, style: TextStyle(fontSize: 11, color: Colors.grey[700])),
                    ),
                  const SizedBox(height: 10),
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
                    'Tap or drag on the palette to pick a colour. The line width stays the same on screen '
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
  final List<Map<String, dynamic>> boxes;
  final Stage2Style style;
  final TransformationController tc;
  final int srcW, srcH;

  _BoxesPainter(this.boxes, this.style, this.tc, this.srcW, this.srcH) : super(repaint: tc);

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / srcW, sy = size.height / srcH;
    // Nét tính theo px màn hình: chia cho mức zoom để không dày lên khi phóng to
    final paint = Paint()
      ..color = Color(style.boxColor)
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.lineWidth / tc.value.getMaxScaleOnAxis();
    for (final b in boxes) {
      canvas.drawRect(
          Rect.fromLTRB((b['x1'] as num) * sx, (b['y1'] as num) * sy, (b['x2'] as num) * sx, (b['y2'] as num) * sy),
          paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BoxesPainter old) => true;
}
