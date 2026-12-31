import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fangxinyong/data/ocr/ocr_image_enhancer.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('OcrImageEnhancer 支持 90° 旋转纠偏与高对比度灰度输出', () async {
    final tmpDir = Directory.systemTemp.createTempSync('ocr_enh_test_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));

    // 生成一张 100x40 的非正方形测试图，便于严格检验顺时针旋转 90° 后宽高互换为 40x100
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 100, 40),
      Paint()..color = const Color(0xFF446688),
    );
    canvas.drawRect(
      const Rect.fromLTWH(10, 10, 80, 20),
      Paint()..color = const Color(0xFFEEEEEE),
    );
    final pic = recorder.endRecording();
    final img = await pic.toImage(100, 40);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();

    final srcPath = '${tmpDir.path}/sample.png';
    File(srcPath).writeAsBytesSync(bytes!.buffer.asUint8List());

    final rotPath = await OcrImageEnhancer.createRotatedCopy(
      srcPath,
      quarterTurns: 1,
      outputDirectory: tmpDir.path,
    );
    expect(rotPath, isNotNull);
    final rotCodec = await ui.instantiateImageCodec(File(rotPath!).readAsBytesSync());
    final rotFrame = await rotCodec.getNextFrame();
    expect(rotFrame.image.width, 40);
    expect(rotFrame.image.height, 100);
    rotFrame.image.dispose();

    final enhPath = await OcrImageEnhancer.createContrastEnhancedCopy(
      srcPath,
      outputDirectory: tmpDir.path,
    );
    expect(enhPath, isNotNull);
    final enhCodec = await ui.instantiateImageCodec(File(enhPath!).readAsBytesSync());
    final enhFrame = await enhCodec.getNextFrame();
    expect(enhFrame.image.width, 100);
    expect(enhFrame.image.height, 40);
    enhFrame.image.dispose();

    final scanPath = await OcrImageEnhancer.createDocumentScanCopy(
      srcPath,
      outputDirectory: tmpDir.path,
    );
    expect(scanPath, isNotNull);
    final scanCodec = await ui.instantiateImageCodec(File(scanPath!).readAsBytesSync());
    final scanFrame = await scanCodec.getNextFrame();
    expect(scanFrame.image.width, 100);
    expect(scanFrame.image.height, 40);
    scanFrame.image.dispose();
  });

  test('applyDocumentScanRgba 将紫底阴影上的深色笔画净化为白底黑字', () {
    const w = 40;
    const h = 40;
    final rgba = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final idx = (y * w + x) * 4;
        // 模拟偏暗紫色背景（左右带光照渐变）
        final shade = 120 + (x * 40 ~/ w);
        rgba[idx] = shade;
        rgba[idx + 1] = (shade * 0.72).round();
        rgba[idx + 2] = (shade * 1.05).round().clamp(0, 255);
        rgba[idx + 3] = 255;
      }
    }
    // 中央画一条 2px 深色文字笔画
    for (var x = 10; x < 30; x++) {
      for (var y = 19; y <= 20; y++) {
        final idx = (y * w + x) * 4;
        rgba[idx] = 28;
        rgba[idx + 1] = 24;
        rgba[idx + 2] = 30;
      }
    }

    final out = OcrImageEnhancer.applyDocumentScanRgba(rgba, w, h);
    // 角落紫底应被净化为纯白 255
    expect(out[0], 255);
    expect(out[1], 255);
    expect(out[2], 255);
    // 中央深色笔画应被压成纯黑 0
    final strokeIdx = (19 * w + 20) * 4;
    expect(out[strokeIdx], 0);
    expect(out[strokeIdx + 1], 0);
    expect(out[strokeIdx + 2], 0);
  });
}
