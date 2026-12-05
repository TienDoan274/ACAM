// Luồng Manual wells trên widget thật (canvas + panel): box nào được gửi đi khi bấm "Use this grid".
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:microplate_analyzer/models/stage_meta.dart';
import 'package:microplate_analyzer/screens/manual_wells_screen.dart';
import 'package:microplate_analyzer/utils/pipeline_config.dart';
import 'package:microplate_analyzer/utils/well_grid.dart';
import 'package:microplate_analyzer/widgets/plate_edit_canvas.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late WellGrid grid;
  late EditImage image;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final cfg = await PipelineConfig.load();
    grid = WellGrid(GridParamsDyn(
      rows: cfg.rows,
      cols: cfg.cols,
      templateCornersUv: cfg.templateCornersUv,
      margin: cfg.plateMargin,
      gates: cfg.gatesPitch,
      snapTol: cfg.snapTolPitch,
      maxRefine: cfg.maxRefine,
      minConf: cfg.coarseAlignMinConf,
      scaleMin: cfg.coarseScaleMin,
      scaleMax: cfg.coarseScaleMax,
      phaseRadius: cfg.phaseRadius,
      growRadii: cfg.growRadii,
      growHomographyFrom: cfg.growHomographyFrom,
    ));
    final f = File('${Directory.systemTemp.createTempSync('mw').path}/plate.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 60, height: 40)));
    image = EditImage(f.path, 3000, 2000, 1500, 1000); // plate đã warp 3000x2000 px
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Mở màn hình; trả hàm đọc kết quả "Use this grid" (null khi chưa có).
  Future<ManualWells? Function()> open(WidgetTester tester, {ManualWells? initial, Size size = const Size(1200, 1500)}) async {
    ManualWells? result;
    // Màn hình cao: mọi nút của panel (ListView) đều được dựng, không phải cuộn mới thấy
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => result = await Navigator.push<ManualWells>(
              c, MaterialPageRoute(builder: (_) => ManualWellsScreen(image: image, grid: grid, initial: initial))),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return () => result;
  }

  Offset canvasCenter(WidgetTester tester) => tester.getCenter(find.byType(PlateEditCanvas));

  /// Chạm giữa canvas: mỗi bước màn hình đã phóng tới góc dự kiến của well đó.
  Future<void> tapWell(WidgetTester tester) async {
    await tester.tapAt(canvasCenter(tester));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String label) async {
    final f = find.text(label);
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('Confirm bam khi ngon tay con tren anh: box van duoc dat day du, khong de lai box co 0', (tester) async {
    final result = await open(tester);
    final confirm = find.text('Confirm');
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    final finger = await tester.startGesture(canvasCenter(tester)); // ngón 1 giữ trên well ①
    await tester.pump();
    await tester.tap(confirm); // ngón 2 bấm Confirm
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();
    for (final label in ['Confirm', 'Confirm', 'Confirm & check grid']) {
      await tapWell(tester);
      await press(tester, label);
    }
    await press(tester, 'Use this grid');
    final a = result()!.anchors;
    expect(a.length, 4);
    for (final b in a) {
      expect(b[2] - b[0], greaterThan(20), reason: 'box $b');
      expect(b[3] - b[1], greaterThan(20), reason: 'box $b');
    }
  });

  testWidgets('bo qua buoc 4 (box du doan chua xac nhan): chi gui 3 box', (tester) async {
    final result = await open(tester);
    for (var k = 0; k < 3; k++) {
      await tapWell(tester);
      await press(tester, 'Confirm');
    }
    await press(tester, 'Check grid & confirm'); // nhảy thẳng tới màn xem lưới, không đụng ④
    await press(tester, 'Use this grid');
    expect(result()!.anchors.length, 3);
  });

  testWidgets('xac nhan box du doan o buoc 4: gui du 4 box', (tester) async {
    final result = await open(tester);
    for (var k = 0; k < 3; k++) {
      await tapWell(tester);
      await press(tester, 'Confirm');
    }
    await press(tester, 'Confirm & check grid');
    await press(tester, 'Use this grid');
    expect(result()!.anchors.length, 4);
  });

  testWidgets('cham dat box khi chua co cham YOLO nao: box co co mac dinh, khong phai co 0', (tester) async {
    final result = await open(tester);
    for (var k = 0; k < 3; k++) {
      await tapWell(tester);
      await press(tester, 'Confirm');
    }
    await press(tester, 'Check grid & confirm');
    await press(tester, 'Use this grid');
    for (final b in result()!.anchors) {
      expect(b[2] - b[0], greaterThan(20), reason: 'box $b');
      expect(b[3] - b[1], greaterThan(20), reason: 'box $b');
    }
  });

  // Vị trí box ① sau lần chạm đầu ở giữa canvas (bước ①, chưa có box nào):
  //  - trước khi chạm, giữa canvas = vị trí dự kiến của ① lệch 2 bước lưới về phía tâm plate  -> [firstTapSrc]
  //  - đặt xong, khung nhìn lại lệch 2 bước lưới khỏi box, 9 bước lưới vừa cạnh ngắn canvas -> [boxOnScreen]
  ({Offset firstTapSrc, Offset boxOnScreen, double scale}) firstBox(WidgetTester tester) {
    final nodes = grid.nodes(grid.initialHomography(3000, 2000));
    final pitch = grid.pitch(nodes);
    final toMid = const Offset(1500, 1000) - Offset(nodes[0][0], nodes[0][1]);
    final dir = toMid / toMid.distance;
    final scale = tester.getSize(find.byType(PlateEditCanvas)).shortestSide / (9 * pitch);
    return (
      firstTapSrc: Offset(nodes[0][0], nodes[0][1]) + dir * (2 * pitch),
      boxOnScreen: canvasCenter(tester) - dir * (2 * pitch * scale),
      scale: scale,
    );
  }

  Future<List<List<double>>> finish(WidgetTester tester, ManualWells? Function() result) async {
    await press(tester, 'Confirm');
    for (final label in ['Confirm', 'Confirm']) {
      await tapWell(tester);
      await press(tester, label);
    }
    await press(tester, 'Check grid & confirm');
    await press(tester, 'Use this grid');
    return result()!.anchors;
  }

  // Canvas rộng ~cạnh ngắn màn hình điện thoại nằm ngang -> box chỉ ~30 px, nhỏ hơn vùng bắt góc (bán kính 26 px)
  const phoneLike = Size(600, 1500);

  testWidgets('box nho tren man hinh (~30 px): keo tu giua box la doi box, co box giu nguyen', (tester) async {
    final result = await open(tester, size: phoneLike);
    await tapWell(tester);
    final f = firstBox(tester);
    expect(0.8 * grid.pitch(grid.nodes(grid.initialHomography(3000, 2000))) * f.scale, lessThan(36)); // box nhỏ thật
    await tester.dragFrom(f.boxOnScreen, const Offset(24, 16));
    await tester.pumpAndSettle();
    final a = await finish(tester, result);
    final w0 = a[0][2] - a[0][0], h0 = a[0][3] - a[0][1], w1 = a[1][2] - a[1][0];
    expect([w0, h0], [closeTo(w1, 1e-6), closeTo(w1, 1e-6)], reason: 'box 1 $w0 x $h0, box 2 canh $w1');
    final c0 = Offset((a[0][0] + a[0][2]) / 2, (a[0][1] + a[0][3]) / 2);
    expect((c0 - f.firstTapSrc - const Offset(24, 16) / f.scale).distance, lessThan(2), reason: 'tam box 1 $c0');
  });

  testWidgets('keo goc box: goc doi dien dung yen, goc dang keo khong nhay toi ngon tay', (tester) async {
    final result = await open(tester, size: phoneLike);
    await tapWell(tester);
    final f = firstBox(tester);
    final half = 0.4 * grid.pitch(grid.nodes(grid.initialHomography(3000, 2000))); // nửa cạnh box (px ảnh)
    // Bắt góc dưới-phải từ ngoài box, lệch góc 8 px, kéo thêm (20, 10)
    await tester.dragFrom(f.boxOnScreen + Offset(half, half) * f.scale + const Offset(8, 8), const Offset(20, 10));
    await tester.pumpAndSettle();
    final a = await finish(tester, result);
    expect(a[0][0], closeTo(f.firstTapSrc.dx - half, 1e-6));
    expect(a[0][1], closeTo(f.firstTapSrc.dy - half, 1e-6));
    expect(a[0][2], closeTo(f.firstTapSrc.dx + half + 20 / f.scale, 2));
    expect(a[0][3], closeTo(f.firstTapSrc.dy + half + 10 / f.scale, 2));
  });

  testWidgets('cham (khong keo) sat goc box da dat: dat lai box tai diem cham, khong bi nuot', (tester) async {
    final result = await open(tester, size: phoneLike);
    await tapWell(tester);
    final f = firstBox(tester);
    await tester.tapAt(f.boxOnScreen + const Offset(22, 22)); // ngoài box, cách góc dưới-phải ~10 px
    await tester.pumpAndSettle();
    final a = await finish(tester, result);
    final c0 = Offset((a[0][0] + a[0][2]) / 2, (a[0][1] + a[0][3]) / 2);
    expect((c0 - f.firstTapSrc - const Offset(22, 22) / f.scale).distance, lessThan(2), reason: 'tam box 1 $c0');
  });

  testWidgets('ket qua cu 3 box mo lai roi dung luon: van dung 3 box do', (tester) async {
    const old = ManualWells([
      [300.0, 300.0, 380.0, 380.0],
      [2600.0, 310.0, 2680.0, 390.0],
      [310.0, 1600.0, 390.0, 1680.0],
    ], 24, 16, false);
    final result = await open(tester, initial: old);
    await press(tester, 'Check grid & confirm');
    await press(tester, 'Use this grid');
    expect(jsonEncode(result()!.toJson()), jsonEncode(old.toJson()));
  });
}
