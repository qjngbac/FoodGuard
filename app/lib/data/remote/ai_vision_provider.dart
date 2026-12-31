import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/util/checksum.dart';
import '../../core/util/text_normalizer.dart';
import '../../domain/entity/nutrition_facts.dart';
import '../ocr/ocr_layout_parser.dart';

/// 预设 OpenAI 兼容视觉模型通道（用户仅需自填对应平台 API Key）
class AiVisionPreset {
  const AiVisionPreset({
    required this.label,
    required this.baseUrl,
    required this.model,
  });

  final String label;
  final String baseUrl;
  final String model;
}

const List<AiVisionPreset> kAiVisionPresets = [
  AiVisionPreset(
    label: '通义千问 (Qwen-VL)',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    model: 'qwen-vl-plus',
  ),
  AiVisionPreset(
    label: '智谱 (GLM-4V)',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    model: 'glm-4v-flash',
  ),
  AiVisionPreset(
    label: 'OpenAI (GPT-4o-mini)',
    baseUrl: 'https://api.openai.com/v1',
    model: 'gpt-4o-mini',
  ),
  AiVisionPreset(
    label: 'Gemini (兼容接口)',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    model: 'gemini-2.5-flash',
  ),
];

/// 可选 AI 视觉直读配置（BYOK：默认关闭，所有凭证仅存本机 SharedPreferences）
class AiVisionConfig {
  const AiVisionConfig({
    this.enabled = false,
    this.baseUrl = 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    this.model = 'qwen-vl-plus',
    this.credential = '',
  });

  final bool enabled;
  final String baseUrl;
  final String model;
  final String credential;

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty &&
      model.trim().isNotEmpty &&
      credential.trim().isNotEmpty;

  bool get isActive => enabled && isConfigured;

  AiVisionConfig copyWith({
    bool? enabled,
    String? baseUrl,
    String? model,
    String? credential,
  }) =>
      AiVisionConfig(
        enabled: enabled ?? this.enabled,
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
        credential: credential ?? this.credential,
      );
}

class AiVisionConfigController extends StateNotifier<AiVisionConfig> {
  AiVisionConfigController() : super(const AiVisionConfig()) {
    _load();
  }

  static const _kEnabled = 'setting_ai_vision_enabled';
  static const _kBaseUrl = 'setting_ai_vision_base_url';
  static const _kModel = 'setting_ai_vision_model';
  static const _kCred = 'setting_ai_vision_cred';

  Future<void> _load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      state = AiVisionConfig(
        enabled: sp.getBool(_kEnabled) ?? false,
        baseUrl: sp.getString(_kBaseUrl) ??
            'https://dashscope.aliyuncs.com/compatible-mode/v1',
        model: sp.getString(_kModel) ?? 'qwen-vl-plus',
        credential: sp.getString(_kCred) ?? '',
      );
    } catch (_) {}
  }

  Future<void> setEnabled(bool v) async {
    state = state.copyWith(enabled: v);
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kEnabled, v);
    } catch (_) {}
  }

  Future<void> saveConfig({
    required String baseUrl,
    required String model,
    required String credential,
    bool? enabled,
  }) async {
    final next = state.copyWith(
      baseUrl: baseUrl.trim(),
      model: model.trim(),
      credential: credential.trim(),
      enabled: enabled,
    );
    state = next;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kBaseUrl, next.baseUrl);
      await sp.setString(_kModel, next.model);
      await sp.setString(_kCred, next.credential);
      if (enabled != null) {
        await sp.setBool(_kEnabled, next.enabled);
      }
    } catch (_) {}
  }
}

final aiVisionConfigProvider =
    StateNotifierProvider<AiVisionConfigController, AiVisionConfig>(
  (ref) => AiVisionConfigController(),
);

final aiVisionProvider = Provider<AiVisionProvider>((ref) {
  final p = AiVisionProvider();
  ref.onDispose(p.dispose);
  return p;
});

/// AI 视觉识别结果：直接复用 OcrParsedResult，并附带识别到的品名/品牌或错误原因
class AiVisionResult {
  const AiVisionResult({
    this.parsed,
    this.productName,
    this.brand,
    this.errorMessage,
  });

  final OcrParsedResult? parsed;
  final String? productName;
  final String? brand;
  final String? errorMessage;

  bool get isSuccess => parsed != null;
}

/// OpenAI 兼容多模态视觉直读配料表客户端（仅在用户主动开启并填入 API Key 时调用）
class AiVisionProvider {
  AiVisionProvider({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const String _prompt = '''
请仔细读取这张食品包装图片中的中文信息，严格只输出一个 JSON 对象（不要包含 Markdown 解释或多余文字），字段如下：
{
  "productName": "商品全称（若图中未出现则为 null）",
  "brand": "品牌名（若未出现则为 null）",
  "barcode": "13位EAN-13条码数字（若未出现则为 null）",
  "ingredientsText": "完整配料表正文（保留顿号和括号内食品添加剂，去除'配料：'前缀，全部转为简体中文；若无则为 null）",
  "traceText": "过敏原/可能含有提示（如无则为 null）",
  "nutrition": {
    "basis": "solid 或 liquid（每100g填solid，每100mL填liquid，不确定填 null）",
    "energyKj": 数字(单位kJ，若图中是kcal请乘以4.184换算，无则null),
    "proteinG": 数字(单位g，无则null),
    "fatG": 数字(单位g，无则null),
    "saturatedFatG": 数字(单位g，无则null),
    "transFatG": 数字(单位g，无则null),
    "carbohydrateG": 数字(单位g，无则null),
    "sugarG": 数字(单位g，无则null),
    "dietaryFiberG": 数字(单位g，无则null),
    "sodiumMg": 数字(单位mg，若图中是g请乘以1000换算，无则null)
  }
}
只填写图片中真实可见的内容，绝对不要编造配料或数值。
''';

  Future<AiVisionResult> recognizeImage(
    String imagePath, {
    required AiVisionConfig config,
  }) async {
    if (!config.isConfigured) {
      return const AiVisionResult(
        errorMessage: '请先在设置页配置 AI 视觉模型地址、模型名与 API Key',
      );
    }

    final file = File(imagePath);
    if (!file.existsSync()) {
      return const AiVisionResult(errorMessage: '未找到待识别图片文件');
    }

    try {
      final bytes = await file.readAsBytes();
      final lower = imagePath.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
      final dataUri = 'data:$mime;base64,${base64Encode(bytes)}';

      final endpoint = _buildCompletionsUri(config.baseUrl);
      if (!isAllowedEndpoint(endpoint)) {
        return const AiVisionResult(
          errorMessage: '出于密钥与图片安全，AI 接口地址必须使用 https://（本地调试除外）',
        );
      }
      final body = jsonEncode({
        'model': config.model.trim(),
        'temperature': 0.0,
        'max_tokens': 1200,
        'messages': [
          {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': _prompt},
              {
                'type': 'image_url',
                'image_url': {'url': dataUri},
              },
            ],
          },
        ],
      });

      final authHeader = ['Bearer', config.credential.trim()].join(' ');
      final resp = await _client
          .post(
            endpoint,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': authHeader,
            },
            body: body,
          )
          .timeout(const Duration(seconds: 28));

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return AiVisionResult(
          errorMessage: 'AI 识图请求失败（HTTP ${resp.statusCode}），已自动回退本地 OCR',
        );
      }

      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      final content = _extractAssistantText(decoded);
      if (content == null || content.trim().isEmpty) {
        return const AiVisionResult(
          errorMessage: 'AI 视觉模型返回为空，已自动回退本地 OCR',
        );
      }

      return parseModelOutput(content);
    } catch (_) {
      return const AiVisionResult(errorMessage: 'AI 识图超时或网络异常，已自动回退本地 OCR');
    }
  }

  static bool isAllowedEndpoint(Uri uri) {
    if (uri.host.isEmpty) return false;
    if (uri.scheme == 'https') return true;
    return uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1');
  }

  static Uri _buildCompletionsUri(String baseUrl) {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/chat/completions')) {
      return Uri.parse(trimmed);
    }
    return Uri.parse('$trimmed/chat/completions');
  }
  static String? _extractAssistantText(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) return null;
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final first = choices.first;
    if (first is! Map) return null;
    final msg = first['message'];
    if (msg is! Map) return null;
    final content = msg['content'];
    if (content is String) return content;
    if (content is List) {
      final buf = StringBuffer();
      for (final part in content) {
        if (part is Map && part['text'] is String) {
          buf.writeln(part['text']);
        }
      }
      return buf.toString();
    }
    return null;
  }

  /// 纯函数：解析大模型返回的 JSON（兼容 ```json 代码块包裹与繁简转换）
  static AiVisionResult parseModelOutput(String rawContent) {
    var text = rawContent.trim();
    final fenceMatch =
        RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false)
            .firstMatch(text);
    if (fenceMatch != null) {
      text = fenceMatch.group(1)!.trim();
    } else {
      final start = text.indexOf('{');
      final end = text.lastIndexOf('}');
      if (start >= 0 && end > start) {
        text = text.substring(start, end + 1);
      }
    }

    try {
      final map = jsonDecode(text);
      if (map is! Map<String, dynamic>) {
        return const AiVisionResult(
          errorMessage: 'AI 返回格式非 JSON，已自动回退本地 OCR',
        );
      }

      String? cleanStr(dynamic v) {
        if (v == null) return null;
        final s = TextNormalizer.toSimplified(v.toString()).trim();
        if (s.isEmpty || s.toLowerCase() == 'null') return null;
        return s;
      }

      final productName = cleanStr(map['productName']);
      final brand = cleanStr(map['brand']);
      final rawBarcode = cleanStr(map['barcode']);
      final barcode = rawBarcode != null
          ? BarcodeChecksum.extractProductCodeFromQr(rawBarcode)
          : null;

      final rawIng = cleanStr(map['ingredientsText']);
      final ingredientsText =
          rawIng != null ? TextNormalizer.cleanIngredientsText(rawIng) : null;
      final traceText = cleanStr(map['traceText']);

      final core = <String, double>{};
      FoodForm? basis;
      final nut = map['nutrition'];
      if (nut is Map) {
        final basisStr = nut['basis']?.toString().trim().toLowerCase();
        if (basisStr == 'liquid' || basisStr == '100ml') {
          basis = FoodForm.liquid;
        } else if (basisStr == 'solid' || basisStr == '100g') {
          basis = FoodForm.solid;
        }
        double? parseNum(dynamic v) {
          if (v is num) return v.toDouble();
          if (v is String) {
            final cleaned = v.replaceAll(RegExp(r'[^\d.\-]'), '');
            return double.tryParse(cleaned);
          }
          return null;
        }

        const keys = [
          'energyKj',
          'proteinG',
          'fatG',
          'saturatedFatG',
          'transFatG',
          'carbohydrateG',
          'sugarG',
          'dietaryFiberG',
          'sodiumMg',
        ];
        for (final k in keys) {
          final val = parseNum(nut[k]);
          if (val != null && val >= 0) {
            core[k] = val;
          }
        }
      }

      if ((ingredientsText == null || ingredientsText.isEmpty) &&
          core.isEmpty) {
        return const AiVisionResult(
          errorMessage: 'AI 未从图片中识别出配料表或营养成分表，已自动回退本地 OCR',
        );
      }

      final parsed = OcrParsedResult(
        fullText: ingredientsText ?? '',
        ingredientsText:
            (ingredientsText != null && ingredientsText.isNotEmpty)
                ? ingredientsText
                : null,
        traceText: traceText,
        coreNutrition: core,
        detectedBasis: basis,
        barcode: barcode,
      );

      return AiVisionResult(
        parsed: parsed,
        productName: productName,
        brand: brand,
      );
    } catch (_) {
      return const AiVisionResult(
        errorMessage: 'AI 返回 JSON 解析失败，已自动回退本地 OCR',
      );
    }
  }

  void dispose() => _client.close();
}
