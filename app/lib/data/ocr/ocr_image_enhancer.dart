import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 端上 OCR 视觉预处理工具：
/// 1. 低对比度 / 金属反光 / 深底白字包装的灰度+对比度拉伸重试
/// 2. 侧向拍摄包装的顺时针 90° 旋转纠偏
/// 3. A4 黑白文档扫描增强（基于二维积分图的局部自适应去底色阴影 + 抗锯齿白底黑字）
class OcrImageEnhancer {
  /// 纯内存 RGBA 像素级「A4 黑白文档扫描」处理（O(W×H) 二维积分图，去彩底阴影并保留笔画抗锯齿）
  static Uint8List applyDocumentScanRgba(
    Uint8List rgba,
    int width,
    int height,
  ) {
    final total = width * height;
    if (width <= 0 || height <= 0 || rgba.length < total * 4) {
      return Uint8List.fromList(rgba);
    }

    // 1. 计算灰度亮度表 + 二维积分图（(w+1)*(h+1)）
    final gray = Uint8List(total);
    final stride = width + 1;
    final integral = Int64List(stride * (height + 1));

    for (var y = 0; y < height; y++) {
      var rowSum = 0;
      final yOff = y * width;
      final iRow = (y + 1) * stride;
      final iPrevRow = y * stride;
      for (var x = 0; x < width; x++) {
        final px = (yOff + x) << 2;
        final lum = (77 * rgba[px] + 150 * rgba[px + 1] + 29 * rgba[px + 2]) >> 8;
        gray[yOff + x] = lum;
        rowSum += lum;
        integral[iRow + x + 1] = integral[iPrevRow + x + 1] + rowSum;
      }
    }

    // 2. 局部自适应白纸黑字映射：高于局部背景 95% 推纯白，低于 62% 推纯黑，中间线性过渡防笔画锯齿
    final radius = (math.min(width, height) / 28).round().clamp(8, 32);
    final out = Uint8List(total * 4);

    for (var y = 0; y < height; y++) {
      final y0 = math.max(0, y - radius);
      final y1 = math.min(height - 1, y + radius);
      final r0 = y0 * stride;
      final r1 = (y1 + 1) * stride;
      final yOff = y * width;
      for (var x = 0; x < width; x++) {
        final x0 = math.max(0, x - radius);
        final x1 = math.min(width - 1, x + radius);
        final area = (x1 - x0 + 1) * (y1 - y0 + 1);
        final sum = integral[r1 + x1 + 1] -
            integral[r0 + x1 + 1] -
            integral[r1 + x0] +
            integral[r0 + x0];
        final localMean = sum / area;

        final lum = gray[yOff + x];
        int v;
        if (localMean <= 12.0) {
          v = lum < 8 ? 0 : 255;
        } else {
          final ratio = lum / localMean;
          if (ratio >= 0.95) {
            v = 255;
          } else if (ratio <= 0.62) {
            v = 0;
          } else {
            v = (((ratio - 0.62) / 0.33) * 255.0).round().clamp(0, 255);
          }
        }

        final px = (yOff + x) << 2;
        out[px] = v;
        out[px + 1] = v;
        out[px + 2] = v;
        out[px + 3] = rgba[px + 3];
      }
    }
    return out;
  }

  /// 将 ui.Image 转为「A4 黑白文档扫描」效果的新 ui.Image（供裁剪页实时预览或落盘）
  static Future<ui.Image?> createDocumentScanImage(ui.Image src) async {
    try {
      final raw = await src.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (raw == null) return null;
      final processed = applyDocumentScanRgba(
        raw.buffer.asUint8List(),
        src.width,
        src.height,
      );
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        processed,
        src.width,
        src.height,
        ui.PixelFormat.rgba8888,
        completer.complete,
      );
      return await completer.future;
    } catch (_) {
      return null;
    }
  }

  /// 生成「A4 黑白文档扫描」临时 PNG 图片；失败安全返回 null
  static Future<String?> createDocumentScanCopy(
    String imagePath, {
    String? outputDirectory,
  }) async {
    ui.Image? src;
    ui.Image? outImg;
    try {
      final file = File(imagePath);
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        src = frame.image;
      } finally {
        codec.dispose();
      }

      outImg = await createDocumentScanImage(src);
      if (outImg == null) return null;
      final png = await outImg.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return null;

      final dirPath = outputDirectory ?? (await getTemporaryDirectory()).path;
      final outPath = p.join(
        dirPath,
        'ocr_scan_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await File(outPath).writeAsBytes(png.buffer.asUint8List(), flush: true);
      return outPath;
    } catch (_) {
      return null;
    } finally {
      outImg?.dispose();
      src?.dispose();
    }
  }
  /// 生成灰度 + 高对比度临时图；若解码或平台环境不支持则安全返回 null
  static Future<String?> createContrastEnhancedCopy(
    String imagePath, {
    String? outputDirectory,
  }) async {
    ui.Image? src;
    ui.Image? outImg;
    try {
      final file = File(imagePath);
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        src = frame.image;
      } finally {
        codec.dispose();
      }

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);

      const c = 1.65;
      const t = 128.0 * (1.0 - c) + 8.0;
      const r = 0.299 * c;
      const g = 0.587 * c;
      const b = 0.114 * c;
      final paint = Paint()
        ..colorFilter = const ColorFilter.matrix([
          r, g, b, 0, t,
          r, g, b, 0, t,
          r, g, b, 0, t,
          0, 0, 0, 1, 0,
        ]);
      canvas.drawImage(src, Offset.zero, paint);
      final picture = recorder.endRecording();
      try {
        outImg = await picture.toImage(src.width, src.height);
      } finally {
        picture.dispose();
      }
      final png = await outImg.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return null;

      final dirPath = outputDirectory ?? (await getTemporaryDirectory()).path;
      final outPath = p.join(
        dirPath,
        'ocr_enh_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await File(outPath).writeAsBytes(png.buffer.asUint8List(), flush: true);
      return outPath;
    } catch (_) {
      return null;
    } finally {
      outImg?.dispose();
      src?.dispose();
    }
  }

  /// 生成顺时针旋转 90° * quarterTurns 后的临时图片
  static Future<String?> createRotatedCopy(
    String imagePath, {
    int quarterTurns = 1,
    String? outputDirectory,
  }) async {
    final turns = ((quarterTurns % 4) + 4) % 4;
    if (turns == 0) return imagePath;
    ui.Image? src;
    ui.Image? outImg;
    try {
      final file = File(imagePath);
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        src = frame.image;
      } finally {
        codec.dispose();
      }

      final swap = turns == 1 || turns == 3;
      final targetW = swap ? src.height : src.width;
      final targetH = swap ? src.width : src.height;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.translate(targetW / 2.0, targetH / 2.0);
      canvas.rotate(turns * 3.1415926535897932 / 2.0);
      canvas.drawImage(src, Offset(-src.width / 2.0, -src.height / 2.0), Paint());

      final picture = recorder.endRecording();
      try {
        outImg = await picture.toImage(targetW, targetH);
      } finally {
        picture.dispose();
      }
      final png = await outImg.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return null;

      final dirPath = outputDirectory ?? (await getTemporaryDirectory()).path;
      final outPath = p.join(
        dirPath,
        'ocr_rot_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await File(outPath).writeAsBytes(png.buffer.asUint8List(), flush: true);
      return outPath;
    } catch (_) {
      return null;
    } finally {
      outImg?.dispose();
      src?.dispose();
    }
  }
}
