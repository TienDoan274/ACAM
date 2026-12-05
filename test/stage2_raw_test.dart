import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:microplate_analyzer/models/stage_meta.dart';

void main() {
  final boxes = [
    {'x1': 1.0, 'y1': 2.0, 'x2': 3.0, 'y2': 4.0, 'conf': 0.9, 'interpolated': false, 'snapped': false},
    {'x1': 5.0, 'y1': 6.0, 'x2': 7.0, 'y2': 8.0, 'conf': 0.0, 'interpolated': true, 'snapped': false},
  ];
  Stage2Meta meta(String p) => Stage2Meta(source: Stage2Meta.sourceAuto, resultPath: p, rows: 1, cols: 2);

  test('file box v2: raw + det_index', () async {
    final p = '${Directory.systemTemp.createTempSync('s2raw').path}/b.json';
    await Stage2Meta.writeBoxes(p, boxes, 1, 2, [100, 50],
        raw: [[1, 2, 3, 4, 0.9], [50, 60, 70, 80, 0.3]], detIndex: [0, -1]);
    expect((await meta(p).readBoxes()).length, 2);
    final r = (await meta(p).readRaw())!;
    expect(r.boxes, [[1.0, 2.0, 3.0, 4.0, 0.9], [50.0, 60.0, 70.0, 80.0, 0.3]]);
    expect(r.detIndex, [0, -1]);
    expect(r.dropped, [1]);
  });

  test('file box cu (khong co raw): readRaw null, readBoxes van doc duoc', () async {
    final p = '${Directory.systemTemp.createTempSync('s2old').path}/b.json';
    await Stage2Meta.writeBoxes(p, boxes, 1, 2, [100, 50]);
    expect(await meta(p).readRaw(), isNull);
    expect((await meta(p).readBoxes()).length, 2);
  });
}
