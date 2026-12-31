import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:paddle_ocr_native/paddle_ocr_native.dart';

import '../../core/config/app_edition.dart';
import '../../core/util/checksum.dart';
import '../../core/util/text_normalizer.dart';
import 'ocr_image_enhancer.dart';
import 'ocr_layout_parser.dart';

export 'ocr_layout_parser.dart' show OcrLineBox, OcrParsedResult;

/// 拍照 / 相册 → 端上 PaddleOCR 中文离线识别（PP-OCRv6 + ONNX Runtime，含 2D 版面解析 + 同图条码扫描）
/// 降级：模型加载或解码异常时返回 null，UI 引导重试或手动输入。
class OcrService {
  OcrService({
    ImagePicker? picker,
    PaddleOcr? paddleOcr,
  })  : _picker = picker ?? ImagePicker(),
        _paddleOcr = paddleOcr ?? PaddleOcr();

  /// 针对食品包装密集小字与窄长印刷体调优的 PP-OCRv6 检测/识别参数
  static const PaddleOcrConfig _packagingOcrConfig = PaddleOcrConfig(
    detThresh: 0.3,
    detBoxThresh: 0.5,
    detUnclipRatio: 1.5,
    detLimitSideLen: 1280,
    detLimitType: 'max',
    detMaxSideLimit: 4000,
    recScoreThresh: 0.3,
    recBatchSize: 6,
  );

  static const EngineConfig _engineConfig = EngineConfig(numThreads: 4);

  final ImagePicker _picker;
  final PaddleOcr _paddleOcr;
  String? _lastError;

  /// 最近一次离线识别失败的诊断信息（成功时清空），便于真机排障
  String? get lastError => _lastError;

  Future<XFile?> pickFromCamera() =>
      _picker.pickImage(source: ImageSource.camera, imageQuality: 95, maxWidth: 2048);

  Future<XFile?> pickFromGallery() =>
      _picker.pickImage(source: ImageSource.gallery, imageQuality: 95, maxWidth: 2048);

  /// 识别图片文字（全流程自动繁体转简体并过滤日文假名）；失败返回 null
  Future<String?> recognize(String path) async {
    final structured = await recognizeStructured(path);
    return structured?.fullText;
  }

  /// 一图同拍结构化识别：保留 PaddleOCR 2D 框坐标，同步提取配料表、营养成分表（含扩展成分）、液态基准与条形码；
  /// 若初次识别几乎未检出文字（反光/深底白字等情况），自动做一轮灰度+对比度拉伸重试。
  Future<OcrParsedResult?> recognizeStructured(
    String path, {
    String? originalImagePath,
    bool forceContrastEnhance = false,
  }) async {
    _lastError = null;
    if (!kEnableOfflineOcr) {
      String? barcode;
      if (originalImagePath != null && originalImagePath.isNotEmpty) {
        barcode = await detectBarcodeFromImage(originalImagePath);
      }
      barcode ??= await detectBarcodeFromImage(path);
      if (barcode != null && barcode.isNotEmpty) {
        return OcrParsedResult(
          fullText: '',
          barcode: barcode,
        );
      }
      _lastError = '当前为轻量版（未内置本地离线 OCR 模型），可点击「AI 视觉」识图，或手动输入配料表。';
      return null;
    }
    try {
      String? tempEnhanced;
      try {
        late ({List<OcrLineBox> boxes, String text}) primary;
        if (forceContrastEnhance) {
          tempEnhanced = await OcrImageEnhancer.createContrastEnhancedCopy(path);
          primary = await _processOnce(tempEnhanced ?? path);
        } else {
          primary = await _processOnce(path);
          final poorCapture = primary.boxes.length <= 1 && primary.text.length < 15;
          if (poorCapture) {
            tempEnhanced = await OcrImageEnhancer.createContrastEnhancedCopy(path);
            if (tempEnhanced != null) {
              final retry = await _processOnce(tempEnhanced);
              if (retry.boxes.length > primary.boxes.length ||
                  retry.text.length > primary.text.length + 6) {
                primary = retry;
              }
            }
          }
        }

        if (primary.boxes.isEmpty && primary.text.isEmpty) {
          _lastError = '未在图片中检测到清晰文字，可尝试框选配料区、点「黑白扫描」重识或手动输入。';
          return null;
        }

        // 顺手识别同图底部/侧边的商品条形码（优先从原图识别，避免用户裁剪时把条码裁掉）
        String? barcode;
        if (originalImagePath != null && originalImagePath.isNotEmpty) {
          barcode = await detectBarcodeFromImage(originalImagePath);
        }
        barcode ??= await detectBarcodeFromImage(path);

        return OcrLayoutParser.parse(
          primary.boxes,
          fallbackText: primary.text,
          barcode: barcode,
        );
      } finally {
        if (tempEnhanced != null) {
          try {
            final f = File(tempEnhanced);
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        }
      }
    } on PaddleOcrException catch (e) {
      _lastError = switch (e.code) {
        PaddleOcrErrorCode.initializationFailed ||
        PaddleOcrErrorCode.modelLoadFailed =>
          '离线 OCR 模型加载失败（${e.code.name}）：${e.message}',
        PaddleOcrErrorCode.imageDecodeFailed =>
          '图片解码失败（${e.code.name}），请重新拍照或换一张清晰图片：${e.message}',
        _ => '离线 OCR 识别异常（${e.code.name}）：${e.message}',
      };
      return null;
    } catch (e) {
      _lastError = '离线 OCR 识别失败：$e';
      return null;
    }
  }

  Future<({List<OcrLineBox> boxes, String text})> _processOnce(String path) async {
    await _paddleOcr.init(
      config: _packagingOcrConfig,
      engine: _engineConfig,
    );
    final run = await _paddleOcr.recognize(path);

    final boxes = <OcrLineBox>[];
    final lines = <String>[];
    for (final region in run.results) {
      final txt = TextNormalizer.stripJapaneseKana(
        TextNormalizer.toSimplified(region.text),
      ).trim();
      if (txt.isEmpty) continue;
      lines.add(txt);

      final rect = region.boundingBox;
      if (rect.width > 0 && rect.height > 0) {
        boxes.add(OcrLineBox(
          text: txt,
          left: rect.left,
          top: rect.top,
          right: rect.right,
          bottom: rect.bottom,
        ));
      }
    }

    return (boxes: boxes, text: lines.join('\n').trim());
  }

  /// 从单张图片中离线提取标准食品条形码或追溯二维码中的 GTIN（不开启摄像头）
  Future<String?> detectBarcodeFromImage(String imagePath) async {
    MobileScannerController? scanner;
    try {
      const formats = [
        BarcodeFormat.ean13,
        BarcodeFormat.ean8,
        BarcodeFormat.upcA,
        BarcodeFormat.upcE,
        BarcodeFormat.code128,
        BarcodeFormat.qrCode,
        BarcodeFormat.dataMatrix,
      ];
      scanner = MobileScannerController(
        autoStart: false,
        formats: formats,
      );
      final capture = await scanner.analyzeImage(
        imagePath,
        formats: formats,
      );
      if (capture == null || capture.barcodes.isEmpty) return null;
      for (final b in capture.barcodes) {
        final raw = b.rawValue?.trim();
        if (raw == null || raw.isEmpty) continue;
        final code = switch (b.format) {
          BarcodeFormat.upcE => BarcodeChecksum.toProductCode(raw, upcE: true),
          BarcodeFormat.ean8 => BarcodeChecksum.isValidEan8(raw) ? raw : null,
          BarcodeFormat.qrCode ||
          BarcodeFormat.dataMatrix =>
            BarcodeChecksum.extractProductCodeFromQr(raw),
          _ => BarcodeChecksum.toProductCode(raw),
        };
        if (code != null) return code;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      await scanner?.dispose();
    }
  }

  void dispose() {
    _paddleOcr.dispose();
  }
}

/// 从整段 OCR 文本中切出"配料表"段落并深度清洗多余前缀/尾缀（确保全简体）
String? extractIngredients(String raw) => OcrLayoutParser.extractIngredients(raw);

/// 从整段 OCR 文本中切出"可能含有"（交叉污染）提示（确保全简体）
String? extractTrace(String raw) => OcrLayoutParser.extractTrace(raw);

/// 结构化提取营养成分表数字（含常见 9 项 + 扩展多成分）
Map<String, double>? extractNutrition(String raw) => OcrLayoutParser.extractNutrition(raw);
