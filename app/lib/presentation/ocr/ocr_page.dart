import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/config/app_edition.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/text_normalizer.dart';
import '../../data/ocr/ocr_image_enhancer.dart';
import '../../data/ocr/ocr_layout_parser.dart';
import '../../data/providers.dart';
import '../../data/remote/ai_vision_provider.dart';
import '../../domain/entity/additive.dart';
import '../../domain/entity/nutrition_facts.dart';
import '../../domain/service/ingredient_parser.dart';
import '../result/result_page.dart';
import '../settings/settings_dialogs.dart';
import '../widgets/nutrition_editor_section.dart';
import 'image_crop_page.dart';

/// 拍照 / 相册 → 端上中文 OCR → 校对 → 送去做分析
class OcrPage extends ConsumerStatefulWidget {
  const OcrPage({
    super.key,
    this.barcode,
    this.productName,
    this.brand,
    this.categoryCode,
    this.returnToCaller = false,
  });

  final String? barcode;
  final String? productName;
  final String? brand;
  final String? categoryCode;

  /// 为 true 时，完成识别与入库后直接 pop 回调用方（用于比对扫码托盘一键补拍）
  final bool returnToCaller;

  @override
  ConsumerState<OcrPage> createState() => _OcrPageState();
}

class _OcrPageState extends ConsumerState<OcrPage> {
  final _name = TextEditingController();
  final _barcode = TextEditingController();
  final _ingredients = TextEditingController();
  final _nutritionCtrl = NutritionFormController();

  bool _busy = false;
  bool _submitting = false;
  bool _autoDirectRecognize = false;
  bool _useAiVisionOverride = true;
  String _busyHint = '正在识别…（在本机完成）';
  int _photoSidesCount = 0;
  String? _error;
  String? _traceText;
  String? _categoryCode;
  String? _imagePath;
  String? _originalImagePath;

  @override
  void initState() {
    super.initState();
    if (widget.productName != null) _name.text = widget.productName!;
    if (widget.barcode != null) _barcode.text = widget.barcode!;
    _categoryCode = widget.categoryCode;
  }

  @override
  void dispose() {
    for (final c in [_name, _barcode, _ingredients]) {
      c.dispose();
    }
    _nutritionCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(
    ImageSourcePlacement source, {
    bool appendMerge = false,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final svc = ref.read(ocrServiceProvider);
    XFile? file;
    try {
      file = source == ImageSourcePlacement.camera
          ? await svc.pickFromCamera()
          : await svc.pickFromGallery();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '无法打开相机/相册：$e';
        });
      }
      return;
    }
    if (file == null) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    _originalImagePath = file.path;

    String targetPath = file.path;
    if (!_autoDirectRecognize) {
      if (!mounted) return;
      final croppedPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => ImageCropPage(imagePath: file!.path)),
      );
      if (croppedPath == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      targetPath = croppedPath;
    }

    await _recognizeImage(targetPath, appendMerge: appendMerge);
  }

  Future<void> _pickAppendSide() async {
    final source = await showModalBottomSheet<ImageSourcePlacement>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                '补拍另一面并合并识别',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '适合营养成分表和配料表分在包装正反/两侧的情况，将自动补全缺失信息。',
                style: TextStyle(fontSize: 12),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍照补拍另一面'),
              onTap: () => Navigator.pop(ctx, ImageSourcePlacement.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选另一面照片'),
              onTap: () => Navigator.pop(ctx, ImageSourcePlacement.gallery),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source != null && mounted) {
      await _run(source, appendMerge: true);
    }
  }

  Future<void> _reCrop() async {
    final src = _originalImagePath ?? _imagePath;
    if (src == null) return;
    final croppedPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => ImageCropPage(imagePath: src)),
    );
    if (croppedPath != null && mounted) {
      await _recognizeImage(croppedPath);
    }
  }

  Future<void> _rotateAndRecognize() async {
    final src = _imagePath ?? _originalImagePath;
    if (src == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final rotated = await OcrImageEnhancer.createRotatedCopy(src, quarterTurns: 1);
    if (!mounted) return;
    if (rotated == null) {
      setState(() {
        _busy = false;
        _error = '图片旋转失败，请尝试框选或重新拍照。';
      });
      return;
    }
    await _recognizeImage(rotated);
  }

  Future<void> _contrastEnhanceRecognize() async {
    final src = _imagePath ?? _originalImagePath;
    if (src == null || _busy) return;
    await _recognizeImage(src, forceContrastEnhance: true);
  }

  Future<void> _documentScanRecognize() async {
    final src = _imagePath ?? _originalImagePath;
    if (src == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _busyHint = '正在生成黑白文档扫描图…';
    });
    final scanned = await OcrImageEnhancer.createDocumentScanCopy(src);
    if (!mounted) return;
    if (scanned == null) {
      setState(() {
        _busy = false;
        _error = '黑白扫描增强失败，请尝试框选重识或高对比度重识。';
      });
      return;
    }
    await _recognizeImage(scanned);
  }

  Future<void> _aiVisionRecognize() async {
    final src = _imagePath ?? _originalImagePath;
    if (src == null || _busy) return;
    final aiCfg = ref.read(aiVisionConfigProvider);
    if (!aiCfg.isConfigured) {
      await showAiVisionConfigDialog(context, ref, autoEnableOnSave: true);
      if (!mounted) return;
      final refreshed = ref.read(aiVisionConfigProvider);
      if (!refreshed.isConfigured) return;
    }
    await _recognizeImage(src, forceAiVision: true);
  }

  Future<void> _recognizeImage(
    String imagePath, {
    bool appendMerge = false,
    bool forceContrastEnhance = false,
    bool forceAiVision = false,
  }) async {
    final aiCfg = ref.read(aiVisionConfigProvider);
    final shouldTryAi = forceAiVision
        ? aiCfg.isConfigured
        : (!forceContrastEnhance && aiCfg.isActive && _useAiVisionOverride);

    setState(() {
      _busy = true;
      _error = null;
      _imagePath = imagePath;
      _busyHint =
          shouldTryAi ? '正在用 AI 视觉模型直读包装…' : '正在识别…（在本机完成）';
    });

    final svc = ref.read(ocrServiceProvider);

    if (shouldTryAi) {
      final aiRes = await ref
          .read(aiVisionProvider)
          .recognizeImage(imagePath, config: aiCfg);
      if (!mounted) return;
      if (aiRes.isSuccess && aiRes.parsed != null) {
        var detectedBarcode = aiRes.parsed!.barcode;
        if ((detectedBarcode == null || detectedBarcode.isEmpty) &&
            _barcode.text.trim().isEmpty) {
          detectedBarcode = await svc.detectBarcodeFromImage(imagePath);
          if ((detectedBarcode == null || detectedBarcode.isEmpty) &&
              _originalImagePath != null &&
              _originalImagePath != imagePath) {
            detectedBarcode =
                await svc.detectBarcodeFromImage(_originalImagePath!);
          }
          if (!mounted) return;
        }
        if (_name.text.trim().isEmpty &&
            aiRes.productName != null &&
            aiRes.productName!.isNotEmpty) {
          _name.text = aiRes.productName!;
        }
        _applyParsedResult(
          aiRes.parsed!,
          appendMerge: appendMerge,
          detectedBarcode: detectedBarcode,
          fromAi: true,
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(aiRes.errorMessage ?? 'AI 识图失败，已自动回退本地 OCR'),
        ),
      );
      if (mounted) {
        setState(() => _busyHint = '正在识别…（回退本机 OCR）');
      }
    }

    final parsed = await svc.recognizeStructured(
      imagePath,
      originalImagePath: _originalImagePath,
      forceContrastEnhance: forceContrastEnhance,
    );
    if (!mounted) return;

    if (parsed == null) {
      setState(() {
        _busy = false;
        _error = svc.lastError ??
            '本地离线识别未检出清晰文字，可尝试框选配料区、点「黑白扫描」重识或手动输入。';
      });
      return;
    }

    _applyParsedResult(parsed, appendMerge: appendMerge);
  }

  /// 使用离线知识库词典为缺少分隔符的 OCR 配料文本自动补顿号，并再次清理尾部非配料噪声
  String _polishIngredientsText(String raw) {
    final cleaned = TextNormalizer.cleanIngredientsText(raw);
    if (cleaned.isEmpty) return '';
    final pack = ref.read(packProvider).valueOrNull;
    if (pack == null) return cleaned;
    final dict = <String>{
      ...pack.allKnownNames,
      for (final m in pack.rawMaterials) m.keyword,
    };
    return IngredientParser.insertMissingSeparators(cleaned, dict);
  }

  void _applyParsedResult(
    OcrParsedResult parsed, {
    required bool appendMerge,
    String? detectedBarcode,
    bool fromAi = false,
  }) {
    final effectiveBarcode =
        (detectedBarcode != null && detectedBarcode.isNotEmpty)
            ? detectedBarcode
            : parsed.barcode;

    if (appendMerge) {
      _nutritionCtrl.mergeParsedOcr(parsed);
      if (_traceText == null || _traceText!.isEmpty) {
        _traceText = parsed.traceText;
      } else if (parsed.traceText != null &&
          parsed.traceText!.isNotEmpty &&
          !_traceText!.contains(parsed.traceText!)) {
        _traceText = '${_traceText!}；${parsed.traceText!}';
      }
      if (effectiveBarcode != null &&
          effectiveBarcode.isNotEmpty &&
          _barcode.text.trim().isEmpty) {
        _barcode.text = effectiveBarcode;
      }
      setState(() {
        _busy = false;
        _photoSidesCount = (_photoSidesCount == 0 ? 1 : _photoSidesCount) + 1;
        final rawNewIng = parsed.ingredientsText;
        final newIng =
            rawNewIng != null && rawNewIng.isNotEmpty ? _polishIngredientsText(rawNewIng) : null;
        if (newIng != null && newIng.isNotEmpty) {
          if (_ingredients.text.trim().isEmpty) {
            _ingredients.text = newIng;
          } else if (!_ingredients.text.contains(newIng)) {
            _ingredients.text = '${_ingredients.text.trim()}、$newIng';
          }
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fromAi
                ? 'AI 视觉已合并第 $_photoSidesCount 面包装识别结果'
                : '已合并第 $_photoSidesCount 面包装识别结果',
          ),
        ),
      );
      return;
    }

    _traceText = parsed.traceText;
    _nutritionCtrl.applyParsedOcr(parsed);
    if (effectiveBarcode != null &&
        effectiveBarcode.isNotEmpty &&
        _barcode.text.trim().isEmpty) {
      _barcode.text = effectiveBarcode;
    }

    setState(() {
      _busy = false;
      _photoSidesCount = 1;
      final ingredients = parsed.ingredientsText;
      if (ingredients != null && ingredients.isNotEmpty) {
        _ingredients.text = _polishIngredientsText(ingredients);
      } else if (!parsed.hasAnyNutrition && parsed.fullText.trim().isNotEmpty) {
        // 如果单独截取的是纯配料表文字主体（不含“配料：”前缀且无营养表），直接清洗补顿号后填入供人工微调
        _ingredients.text = _polishIngredientsText(parsed.fullText);
      } else {
        _ingredients.clear();
      }
      if (_ingredients.text.isEmpty) {
        if (!kEnableOfflineOcr && !fromAi) {
          _error = effectiveBarcode != null && effectiveBarcode.isNotEmpty
              ? '轻量版已自动识别出条码 $effectiveBarcode；不含本地离线 OCR，可点「AI 视觉」识图或手动输入配料表。'
              : '当前为轻量版（未内置本地离线 OCR 模型），可点「AI 视觉」识图或手动输入配料表。';
        } else {
          _error = parsed.hasAnyNutrition
              ? '已识别营养成分表！如果配料在包装另一面，可点上方「补拍另一面合并」，或手动输入/框选区域重识。'
              : '未能自动定位配料表，可点击「框选区域重识」或手动粘贴输入。';
        }
      }
    });
    if (fromAi) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('AI 视觉模型识别完成，请核对后分析')),
      );
    }
  }

  static const MethodChannel _galleryChannel =
      MethodChannel('com.aeromantic.fangxinyong/gallery');

  Future<void> _savePhotoToGallery(String path, {BuildContext? feedbackCtx}) async {
    final targetCtx = feedbackCtx ?? context;
    try {
      final saved = await _galleryChannel.invokeMethod<String>(
        'saveImageToGallery',
        {'path': path},
      );
      if (!targetCtx.mounted) return;
      ScaffoldMessenger.of(targetCtx).showSnackBar(
        SnackBar(
          content: Text(
            saved != null && saved.isNotEmpty
                ? '已保存到相册（$saved）'
                : '已保存到系统相册',
          ),
        ),
      );
    } catch (e) {
      if (!targetCtx.mounted) return;
      ScaffoldMessenger.of(targetCtx).showSnackBar(
        SnackBar(content: Text('保存相册失败：$e')),
      );
    }
  }

  Future<void> _showSavePhotoSheet(BuildContext dialogCtx, String currentPath) async {
    final hasSeparateOriginal = _originalImagePath != null &&
        _originalImagePath != currentPath &&
        File(_originalImagePath!).existsSync();
    await showModalBottomSheet<void>(
      context: dialogCtx,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.download_outlined, color: kPrimary),
              title: Text(hasSeparateOriginal ? '保存当前裁剪图到相册' : '保存图片到相册'),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                _savePhotoToGallery(currentPath, feedbackCtx: dialogCtx);
              },
            ),
            if (hasSeparateOriginal)
              ListTile(
                leading: const Icon(Icons.photo_outlined, color: kTextPri),
                title: const Text('保存原始拍摄图到相册'),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _savePhotoToGallery(
                    _originalImagePath!,
                    feedbackCtx: dialogCtx,
                  );
                },
              ),
            ListTile(
              leading: const Icon(Icons.close, color: kTextSec),
              title: const Text('取消'),
              onTap: () => Navigator.of(sheetCtx).pop(),
            ),
          ],
        ),
      ),
    );
  }

  void _showFullPhoto() {
    final path = _imagePath ?? _originalImagePath;
    if (path == null) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              GestureDetector(
                onLongPress: () => _showSavePhotoSheet(ctx, path),
                child: Center(
                  child: InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 5.0,
                    child: Image.file(File(path)),
                  ),
                ),
              ),
              Positioned(
                top: MediaQuery.of(ctx).padding.top + 8,
                right: 12,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black.withValues(alpha: 0.6),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _showSavePhotoSheet(ctx, path),
                      icon: const Icon(Icons.download_outlined),
                      tooltip: '保存到相册',
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black.withValues(alpha: 0.6),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close),
                      tooltip: '关闭',
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.of(ctx).padding.bottom + 16,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        '双指缩放 · 长按图片或点右上角可保存到相册',
                        style: TextStyle(color: Colors.white70, fontSize: 11.5),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionChip({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool highlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(
        avatar: Icon(
          icon,
          size: 16,
          color: highlight ? kPrimary : kTextPri,
        ),
        label: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: highlight ? kPrimary : kTextPri,
            fontWeight: highlight ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        backgroundColor: highlight ? kPrimary.withValues(alpha: 0.08) : null,
        side: BorderSide(
          color: highlight
              ? kPrimary.withValues(alpha: 0.4)
              : Colors.grey.shade300,
        ),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onPressed: onPressed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final packAsync = ref.watch(packProvider);
    final categories = packAsync.value?.categories ?? const <FoodCategory>[];
    final aiCfg = ref.watch(aiVisionConfigProvider);
    final hasPhoto = _imagePath != null;
    final linkedBarcode =
        (widget.barcode != null && widget.barcode!.isNotEmpty)
            ? widget.barcode
            : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('拍照识别配料表'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.tune_outlined),
            tooltip: '识别设置',
            onSelected: (value) async {
              if (value == 'auto_direct') {
                setState(
                    () => _autoDirectRecognize = !_autoDirectRecognize);
              } else if (value == 'ai_override') {
                setState(
                    () => _useAiVisionOverride = !_useAiVisionOverride);
              } else if (value == 'ai_config') {
                await showAiVisionConfigDialog(
                  context,
                  ref,
                  autoEnableOnSave: true,
                );
              }
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem<String>(
                value: 'auto_direct',
                checked: _autoDirectRecognize,
                child: const Text('拍完即识（跳过手动裁剪）'),
              ),
              if (aiCfg.isActive)
                CheckedPopupMenuItem<String>(
                  value: 'ai_override',
                  checked: _useAiVisionOverride,
                  child: Text('优先 AI 视觉（${aiCfg.model}）'),
                ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'ai_config',
                child: Row(
                  children: [
                    const Icon(Icons.auto_awesome_outlined,
                        size: 18, color: kPrimary),
                    const SizedBox(width: 8),
                    Text(aiCfg.isConfigured ? '管理 AI 视觉模型' : '配置 AI 视觉模型'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          if (hasPhoto) ...[
            GestureDetector(
              onTap: _showFullPhoto,
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(kRadiusM),
                    child: Image.file(
                      File(_imagePath!),
                      height: 116,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                  if (_photoSidesCount > 0)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '已识 $_photoSidesCount 面',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.56),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.zoom_in, size: 13, color: Colors.white),
                          SizedBox(width: 2),
                          Text(
                            '查看大图',
                            style: TextStyle(color: Colors.white, fontSize: 10.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildActionChip(
                    icon: Icons.content_cut,
                    label: '框选重识',
                    onPressed: _busy ? null : _reCrop,
                  ),
                  _buildActionChip(
                    icon: Icons.add_a_photo_outlined,
                    label: '补拍另一面',
                    onPressed: _busy ? null : _pickAppendSide,
                  ),
                  _buildActionChip(
                    icon: Icons.auto_awesome_outlined,
                    label: aiCfg.isConfigured ? 'AI 视觉重识' : 'AI 视觉(配置)',
                    onPressed: _busy ? null : _aiVisionRecognize,
                    highlight: true,
                  ),
                  _buildActionChip(
                    icon: Icons.rotate_right,
                    label: '旋转90°',
                    onPressed: _busy ? null : _rotateAndRecognize,
                  ),
                  _buildActionChip(
                    icon: Icons.document_scanner_outlined,
                    label: '黑白扫描',
                    onPressed: _busy ? null : _documentScanRecognize,
                  ),
                  _buildActionChip(
                    icon: Icons.contrast,
                    label: '高对比度',
                    onPressed: _busy ? null : _contrastEnhanceRecognize,
                  ),
                  _buildActionChip(
                    icon: Icons.photo_camera_outlined,
                    label: '重拍',
                    onPressed:
                        _busy ? null : () => _run(ImageSourcePlacement.camera),
                  ),
                  _buildActionChip(
                    icon: Icons.photo_library_outlined,
                    label: '换图',
                    onPressed:
                        _busy ? null : () => _run(ImageSourcePlacement.gallery),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: '商品名称（选填，方便历史查找）',
              prefixIcon: const Icon(Icons.shopping_bag_outlined, size: 20),
              hintText: '例如：特仑苏纯牛奶',
              helperText: linkedBarcode != null ? '已关联条形码：$linkedBarcode' : null,
              helperStyle: const TextStyle(color: kPrimary, fontSize: 12),
              isDense: true,
            ),
          ),
          if (!hasPhoto) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed:
                        _busy ? null : () => _run(ImageSourcePlacement.camera),
                    icon: const Icon(Icons.photo_camera),
                    label: const Text('拍照'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        _busy ? null : () => _run(ImageSourcePlacement.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('从相册选'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lightbulb_outline, size: 15, color: kTextSec),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '将配料表和营养成分表尽量拍全即可自动拆解；若分在正反两面，拍完可点「补拍另一面」。右上角可切换裁剪模式或配置 AI 视觉。',
                    style: const TextStyle(
                        fontSize: 12, color: kTextSec, height: 1.4),
                  ),
                ),
              ],
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 24),
            const Center(child: CircularProgressIndicator()),
            const SizedBox(height: 8),
            Center(child: Text(_busyHint)),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kWarnBg,
                borderRadius: BorderRadius.circular(kRadiusS),
              ),
              child: Text(_error!, style: const TextStyle(color: kGradeC, fontSize: 13)),
            ),
          ],
          if (_ingredients.text.isNotEmpty ||
              _imagePath != null ||
              _nutritionCtrl.hasAnyNutrition) ...[
            if ((widget.barcode == null || widget.barcode!.isEmpty) &&
                _barcode.text.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _barcode,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '已从同图识别到条形码（可修改）',
                  prefixIcon: Icon(Icons.qr_code_scanner),
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _ingredients,
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(
                alignLabelWithHint: true,
                labelText: '配料表（请核对后再分析）',
              ),
            ),
            if (_traceText != null &&
                _traceText!.isNotEmpty &&
                _ingredients.text.trim().length >= 4) ...[
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(kRadiusS),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline,
                        size: 16, color: Colors.amber.shade900),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '致敏原/提示信息：$_traceText',
                        style: TextStyle(
                            fontSize: 12, color: Colors.amber.shade900),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '营养成分表（每 100 g / 100 mL）',
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    NutritionEditorSection(controller: _nutritionCtrl),
                  ],
                ),
              ),
            ),
            if (categories.isNotEmpty) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: DropdownButtonFormField<String>(
                    initialValue: _categoryCode,
                    decoration: const InputDecoration(
                      labelText: '食品类别（选填，用于 GB2760 合规判定）',
                      border: InputBorder.none,
                    ),
                    items: [
                      const DropdownMenuItem<String>(
                          value: null, child: Text('自动推断')),
                      ...categories.map(
                        (c) => DropdownMenuItem<String>(
                          value: c.code,
                          child: Text(c.nameZh),
                        ),
                      ),
                    ],
                    onChanged: (v) => setState(() => _categoryCode = v),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _ingredients,
              builder: (_, val, _) => FilledButton.icon(
                onPressed: (val.text.trim().isEmpty || _submitting)
                    ? null
                    : _submit,
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.analytics_outlined),
                label: Text(_submitting ? '正在分析…' : '去分析'),
              ),
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final text = TextNormalizer.cleanIngredientsText(_ingredients.text.trim());
    if (text.isEmpty) return;

    setState(() => _submitting = true);
    try {
      final facts = _nutritionCtrl.buildNutritionFacts();
      final effectiveBarcode =
          _barcode.text.trim().isEmpty ? widget.barcode : _barcode.text.trim();

      final result = await ref.read(analysisProvider.notifier).analyze(
            ingredientsText: text,
            nutrition: facts,
            traceText: _traceText,
            categoryCode: _categoryCode,
            barcode: effectiveBarcode,
            productName: _name.text.trim().isEmpty ? null : _name.text.trim(),
            brand: widget.brand,
            foodForm: _nutritionCtrl.isLiquid ? FoodForm.liquid : FoodForm.solid,
          );

      if (!mounted || result == null) return;
      if (widget.returnToCaller) {
        Navigator.of(context).pop(effectiveBarcode ?? 'ok');
        return;
      }
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const ResultPage(isNewlyAdded: true)),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}

enum ImageSourcePlacement { camera, gallery }
