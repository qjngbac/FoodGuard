import '../../core/util/text_normalizer.dart';
import '../../domain/data/nutrient_catalog.dart';
import '../../domain/entity/nutrition_facts.dart';

/// OCR 识别出的单行几何信息（保留坐标以便 2D 表格重建与区块切分）
class OcrLineBox {
  const OcrLineBox({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get centerY => (top + bottom) / 2;
  double get centerX => (left + right) / 2;
  double get width => right > left ? right - left : 0;
  double get height => bottom > top ? bottom - top : 12;

  OcrLineBox copyWith({String? text}) => OcrLineBox(
        text: text ?? this.text,
        left: left,
        top: top,
        right: right,
        bottom: bottom,
      );
}

/// 一图同拍智能解析输出：同时拆出配料表、营养成分表（含扩展多成分）、液态基准、折算提示与条形码
class OcrParsedResult {
  const OcrParsedResult({
    required this.fullText,
    this.ingredientsText,
    this.traceText,
    this.coreNutrition = const {},
    this.extraNutrition = const {},
    this.detectedBasis,
    this.servingSizeNote,
    this.barcode,
  });

  final String fullText;
  final String? ingredientsText;
  final String? traceText;
  final Map<String, double> coreNutrition;
  final Map<String, double> extraNutrition;
  final FoodForm? detectedBasis;
  final String? servingSizeNote;
  final String? barcode;

  bool get hasAnyNutrition => coreNutrition.isNotEmpty || extraNutrition.isNotEmpty;
}

class _NutrientDef {
  const _NutrientDef({
    required this.key,
    required this.aliases,
    this.isCore = true,
    this.isEnergy = false,
    this.targetUnit = 'g',
    this.blockedLeft = const [],
  });

  final String key;
  final List<String> aliases;
  final bool isCore;
  final bool isEnergy;

  /// 目标归一化单位：kJ / g / mg / µg
  final String targetUnit;
  final List<String> blockedLeft;
}

final List<_NutrientDef> _coreNutrientDefs = [
  const _NutrientDef(key: 'energyKj', aliases: ['能量', '热量'], isEnergy: true, targetUnit: 'kJ'),
  const _NutrientDef(
    key: 'proteinG',
    aliases: ['蛋白质', '蛋白'],
    targetUnit: 'g',
    blockedLeft: ['胶原', '水解', '乳清', '大豆', '豌豆', '卵', '谷', '酪', '清', '分离', '牛奶'],
  ),
  const _NutrientDef(
    key: 'fatG',
    aliases: ['总脂肪', '脂肪'],
    targetUnit: 'g',
    blockedLeft: ['饱和', '反式', '不饱和', '单', '多', '胆固'],
  ),
  const _NutrientDef(key: 'saturatedFatG', aliases: ['饱和脂肪酸', '饱和脂肪'], targetUnit: 'g'),
  const _NutrientDef(key: 'transFatG', aliases: ['反式脂肪酸', '反式脂肪'], targetUnit: 'g'),
  const _NutrientDef(key: 'carbohydrateG', aliases: ['总碳水化合物', '碳水化合物', '碳水'], targetUnit: 'g'),
  const _NutrientDef(
    key: 'sugarG',
    aliases: ['含糖量', '其中糖', '糖类', '糖'],
    targetUnit: 'g',
    blockedLeft: [
      '砂', '冰', '红', '黑', '麦芽', '果葡', '葡', '乳', '海藻', '枫', '玉米',
      '饴', '浆', '醇', '低', '代', '蔗', '木', '寡', '盐油',
      '果', '伯', '精', '异', '低聚', '菊', '塔格', '阿洛酮', '结晶', '棉',
    ],
  ),
  const _NutrientDef(
    key: 'dietaryFiberG',
    aliases: ['膳食纤维', '纤维'],
    targetUnit: 'g',
    blockedLeft: ['羧甲基', '聚', '果皮'],
  ),
  const _NutrientDef(
    key: 'sodiumMg',
    aliases: ['钠盐', '钠'],
    targetUnit: 'mg',
    blockedLeft: [
      '酸', '化', '氢', '氯', '氟', '碳', '磷', '铝', '硫', '枸', '山梨', '苯甲', '脱氢乙',
      '亚硝', '焦', '柠檬', '苹果', '抗坏血', '羧甲基纤维素', '蛋白', '谷氨酸', '呈味',
      '二', '三', '一', '四', '六', '精', '糖精', '碳酸氢', '磷酸氢二', '聚磷酸', '乳酸',
    ],
  ),
];

String _canonicalTargetUnit(String rawUnit) {
  final u = rawUnit.toLowerCase();
  if (u.contains('µg') || u.contains('μg') || u.contains('ug') || u.contains('微克')) return 'µg';
  if (u.contains('mg')) return 'mg';
  if (u == 'g') return 'g';
  return 'mg';
}

final List<_NutrientDef> _allNutrientDefs = [
  ..._coreNutrientDefs,
  for (final d in kExtraNutrientCatalog)
    _NutrientDef(
      key: d.code,
      aliases: d.aliases,
      isCore: false,
      targetUnit: _canonicalTargetUnit(d.unit),
      blockedLeft: d.blockedLeft,
    ),
];

class _ParsedVal {
  const _ParsedVal(this.value, this.unit);
  final double value;
  final String unit;
}

/// 纯 Dart OCR 版面解析引擎（同时支持 2D 坐标重构与纯文本降级）
class OcrLayoutParser {
  static final RegExp _explicitIngredientsHeader = RegExp(
    r'(?:配\s*料\s*(?:表|清单)?|原\s*料\s*与\s*辅\s*料|原\s*辅\s*料|原\s*料\s*清\s*单|主\s*要\s*配\s*料|物\s*料\s*清\s*单)',
  );

  // 注意使用 (?<!营养) 负向前瞻，绝对避免把"营养成分表"中的"成分表"当成配料表起点
  static final RegExp _fallbackIngredientsHeader = RegExp(
    r'(?<!营养)(?:主要成分|成分表?|原料)',
  );

  static final RegExp _nutritionHeaderAnchor = RegExp(
    r'(?:营养成分表?|营养标签|营养信息|项目\s*(?:/|每|\s+NRV))',
    caseSensitive: false,
  );

  static final RegExp _ingredientsStopBoundary = RegExp(
    r'^(?:营养成分表?|营养标签|营养信息|营养素参考值|项目\s*(?:/|每|NRV)|产品名称|食品名称|品名|产品种类|产品类型|食品类型|食品类别|产品分类|生产日期|保质期|贮存|贮藏|储藏|储存|保存方法|置阴凉|请置于|避免阳光|阴凉干燥|开封后请|密封保存|食用方法|饮用方法|冲调方法|食用建议|食用提示|食用限量|每日食用|过量食用|不宜食用|不适宜人群|适宜人群|儿童请在|请勿吞食|注意事项|温馨提示|特别提示|温馨告知|执行标准|产品标准|食品生产许可|生产许可证|许可证编号|生产企业|受托生产|生产商|生产厂家|制造商|委托方|受委托方|受托方|总经销商|销售商|经销|产地|地址|净含量|净重|规格|质量等级|条形码|商品条码|服务热线|客服电话|消费者|咨询电话|联系电话|官方网址|网址|https?://|www\.|扫码|本产品含有|本品含有|可能含有|致敏|过敏原|切勿|请勿|喝前|冷藏后|每\s*\d+\s*(?:g|克|ml|毫升)\s*(?:添加|含)|69\d{10,})',
    caseSensitive: false,
  );

  static final RegExp _nutritionStopBoundary = RegExp(
    r'^(?:配\s*料\s*(?:表|清单)?|原\s*料\s*与\s*辅\s*料|原\s*辅\s*料|产品种类|产品类型|保质期|贮存|贮藏|生产日期|执行标准|生产商|生产厂家|本产品含有|本品含有|可能含有|切勿|请勿)',
    caseSensitive: false,
  );

  static final RegExp _nutritionFootnote = RegExp(
    r'(?:避免过量摄入|营养素参考值|NRV%|参考值|能量和营养成分)',
    caseSensitive: false,
  );

  static final RegExp _subNutrientDashPrefix = RegExp(
    r'(?:^|(?<=[\s,，、]))[—\-–_·•一]+(?=\s*(?:饱和脂肪|反式脂肪|反式脂肪酸|单不饱和|多不饱和|糖|膳食纤维|乳糖))',
  );

  static final RegExp _unitValuePattern = RegExp(
    r'(?:<|<=|≤|[:：\s]|^)(\d+(?:\.\d+)?)\s*(kJ|千焦|kcal|千卡|大卡|[µμ]gRE|ugRE|[µμ]gDFE|ugDFE|mgα-TE|mg|毫克|[µμ]g|ug|mcg|微克|g|克)?',
    caseSensitive: false,
  );

  static final RegExp _strictUnitValuePattern = RegExp(
    r'(?:<|<=|≤|[:：\s]|^)(\d+(?:\.\d+)?)\s*(kJ|千焦|kcal|千卡|大卡|[µμ]gRE|ugRE|[µμ]gDFE|ugDFE|mgα-TE|mg|毫克|[µμ]g|ug|mcg|微克|g|克)(?!\s*%)',
    caseSensitive: false,
  );

  static final RegExp _parenUnitPrefix = RegExp(
    r'^\s*[\(（]\s*(kJ|千焦|kcal|千卡|大卡|[µμ]gRE|ugRE|[µμ]gDFE|ugDFE|mgα-TE|mg|毫克|[µμ]g|ug|mcg|微克|g|克)\s*[\)）]',
    caseSensitive: false,
  );

  /// 完整解析：同时处理 2D 几何框与纯文本
  static OcrParsedResult parse(List<OcrLineBox> rawLines, {String? fallbackText, String? barcode}) {
    final lines = rawLines
        .map((l) => l.copyWith(text: _normalizeLineText(l.text)))
        .where((l) => l.text.isNotEmpty)
        .toList();

    if (lines.isEmpty) {
      final text = _normalizeLineText(fallbackText ?? '');
      final ing = extractIngredients(text);
      final nut = _extractNutritionDetailed(text);
      return OcrParsedResult(
        fullText: text,
        ingredientsText: ing,
        traceText: extractTrace(text),
        coreNutrition: nut.core,
        extraNutrition: nut.extra,
        detectedBasis: nut.basis,
        servingSizeNote: nut.servingNote,
        barcode: barcode,
      );
    }

    // 按从上到下排序构建可读全文
    final sorted = List<OcrLineBox>.from(lines)
      ..sort((a, b) {
        final dy = (a.centerY - b.centerY).abs();
        final thresh = (a.height + b.height) * 0.35;
        if (dy <= thresh) return a.left.compareTo(b.left);
        return a.centerY.compareTo(b.centerY);
      });

    final fullText = sorted.map((e) => e.text).join('\n');

    // 检查是否左右双栏布局（营养表在一侧、配料表在另一侧）
    final split = _trySplitColumns(sorted);
    final nutRegionLines = split?.$1 ?? sorted;
    final ingRegionLines = split?.$2 ?? sorted;

    // 1. 提取营养成分表（2D 表格重建）
    final nut = _extractNutritionFromBoxes(nutRegionLines);

    // 2. 提取配料表（智能边界切分 + 跨行断词缝合）
    var ingredientsText = _extractIngredientsFromBoxes(ingRegionLines);
    if (ingredientsText == null || ingredientsText.isEmpty) {
      ingredientsText = extractIngredients(fullText);
    }

    return OcrParsedResult(
      fullText: fullText,
      ingredientsText: ingredientsText,
      traceText: extractTrace(fullText),
      coreNutrition: nut.core,
      extraNutrition: nut.extra,
      detectedBasis: nut.basis,
      servingSizeNote: nut.servingNote,
      barcode: barcode,
    );
  }

  /// 探测是否左右双栏并排布局（左配料右营养表 或 左营养表右配料）
  /// 支持双锚点（配料表+营养表）以及单锚点（仅识别到营养表表头、另一侧配料表头被裁切或误识时的通用分栏）
  static (List<OcrLineBox>, List<OcrLineBox>)? _trySplitColumns(List<OcrLineBox> lines) {
    if (lines.length < 4) return null;
    double minX = double.infinity;
    double maxX = 0;
    for (final l in lines) {
      if (l.left < minX) minX = l.left;
      if (l.right > maxX) maxX = l.right;
    }
    final spanX = maxX - minX;
    if (spanX <= 120) return null;

    OcrLineBox? nutAnchor;
    OcrLineBox? ingAnchor;
    for (final l in lines) {
      if (nutAnchor == null && _nutritionHeaderAnchor.hasMatch(l.text)) {
        nutAnchor = l;
      }
      if (ingAnchor == null && _explicitIngredientsHeader.hasMatch(l.text)) {
        ingAnchor = l;
      }
    }
    if (nutAnchor == null) return null;

    // 情况 1：同时识别到营养表表头与配料表表头
    if (ingAnchor != null) {
      final horizGap = (nutAnchor.centerX - ingAnchor.centerX).abs();
      final sameBand = (nutAnchor.centerY - ingAnchor.centerY).abs() < spanX * 0.55;
      final neitherFullWidth =
          nutAnchor.width < spanX * 0.65 && ingAnchor.width < spanX * 0.65;
      if (horizGap > spanX * 0.30 && sameBand && neitherFullWidth) {
        final midX = (nutAnchor.centerX + ingAnchor.centerX) / 2;
        final nutOnLeft = nutAnchor.centerX < ingAnchor.centerX;
        final leftLines = lines.where((l) => l.centerX <= midX).toList();
        final rightLines = lines.where((l) => l.centerX > midX).toList();
        if (leftLines.isNotEmpty && rightLines.isNotEmpty) {
          return nutOnLeft ? (leftLines, rightLines) : (rightLines, leftLines);
        }
      }
    }

    // 情况 2（通用单锚点分栏）：营养表表头明显偏左或偏右，且另一侧存在与营养表同高度并排的文本块
    final nutRelCenter = (nutAnchor.centerX - minX) / spanX;
    final nutIsCompact = nutAnchor.width < spanX * 0.55;
    if (nutIsCompact && (nutRelCenter >= 0.58 || nutRelCenter <= 0.42)) {
      final nutOnRight = nutRelCenter >= 0.58;
      // 营养表标题（如“营养成分表”）通常居中于表上方，先结合下方表头/营养素行还原营养表真实左右边界
      var nutBoxLeft = nutAnchor.left;
      var nutBoxRight = nutAnchor.right;
      final nutZoneTop = nutAnchor.top - nutAnchor.height * 2;
      for (final l in lines) {
        if (l.top < nutAnchor.top) continue;
        final isTableCell =
            RegExp(r'^(?:项目|NRV|每\s*100|\d+(?:\.\d+)?\s*%)', caseSensitive: false)
                    .hasMatch(l.text) ||
                _matchAnyNutrient(l.text) != null;
        if (!isTableCell) continue;
        if (nutOnRight) {
          if (l.left >= minX + spanX * 0.35 && l.left < nutBoxLeft) {
            nutBoxLeft = l.left;
          }
          if (l.right > nutBoxRight) nutBoxRight = l.right;
        } else {
          if (l.right <= maxX - spanX * 0.35 && l.right > nutBoxRight) {
            nutBoxRight = l.right;
          }
          if (l.left < nutBoxLeft) nutBoxLeft = l.left;
        }
      }
      // 找到与营养表在垂直方向存在重叠的对侧文本行，计算两栏之间的自然分界线
      final otherSide = lines.where((l) {
        if (l.bottom < nutZoneTop) return false;
        return nutOnRight
            ? l.right < nutBoxLeft + spanX * 0.03
            : l.left > nutBoxRight - spanX * 0.03;
      }).toList();
      if (otherSide.length >= 2) {
        final splitX = nutOnRight
            ? (otherSide.map((e) => e.right).reduce((a, b) => a > b ? a : b) +
                    nutBoxLeft) /
                2
            : (nutBoxRight +
                    otherSide.map((e) => e.left).reduce((a, b) => a < b ? a : b)) /
                2;
        if (splitX > minX + spanX * 0.25 && splitX < maxX - spanX * 0.25) {
          final leftLines = lines.where((l) => l.centerX <= splitX).toList();
          final rightLines = lines.where((l) => l.centerX > splitX).toList();
          if (leftLines.isNotEmpty && rightLines.isNotEmpty) {
            return nutOnRight ? (rightLines, leftLines) : (leftLines, rightLines);
          }
        }
      }
    }
    return null;
  }

  static String? _extractIngredientsFromBoxes(List<OcrLineBox> lines) {
    var startIdx = -1;
    for (var i = 0; i < lines.length; i++) {
      if (_explicitIngredientsHeader.hasMatch(lines[i].text)) {
        startIdx = i;
        break;
      }
    }
    if (startIdx == -1) {
      for (var i = 0; i < lines.length; i++) {
        if (_fallbackIngredientsHeader.hasMatch(lines[i].text)) {
          startIdx = i;
          break;
        }
      }
    }
    if (startIdx == -1) {
      // 通用兜底：若“配料：”表头被反光/裁切或误识，按顿号/逗号密集特征定位配料正文行
      for (var i = 0; i < lines.length; i++) {
        final t = lines[i].text.trim();
        if (t.isEmpty ||
            _ingredientsStopBoundary.hasMatch(t) ||
            _looksLikeNutritionRow(t) ||
            _nutritionFootnote.hasMatch(t)) {
          continue;
        }
        final dunhaoCount = '、'.allMatches(t).length;
        final commaCount = RegExp(r'[,，]').allMatches(t).length;
        if (dunhaoCount >= 2 || commaCount >= 3) {
          startIdx = i;
          break;
        }
      }
    }
    if (startIdx == -1) return null;

    final collected = <String>[];
    final startText = lines[startIdx].text;
    final mStart = _explicitIngredientsHeader.firstMatch(startText) ??
        _fallbackIngredientsHeader.firstMatch(startText);
    collected.add(mStart != null ? startText.substring(mStart.start) : startText);

    for (var i = startIdx + 1; i < lines.length; i++) {
      final t = lines[i].text.trim();
      if (t.isEmpty) continue;
      if (_ingredientsStopBoundary.hasMatch(t)) break;
      // 营养表数值行特征：如 "能量 159kJ 2%"、"钠 70mg"
      if (_looksLikeNutritionRow(t)) break;
      collected.add(t);
    }

    final joined = _joinWrappedLines(collected);
    final cleaned = TextNormalizer.cleanIngredientsText(joined);
    return cleaned.isEmpty ? null : cleaned;
  }

  static bool _looksLikeNutritionRow(String t) {
    if (RegExp(r'^(?:项目|NRV|每\s*100)', caseSensitive: false).hasMatch(t)) return true;
    return RegExp(
      r'^(?:能量|热量|蛋白质|脂肪|—?\s*饱和脂肪|—?\s*反式脂肪|碳水化合物|—?\s*糖|膳食纤维|钠|钙|铁|锌|胆固醇)\s*\d',
    ).hasMatch(_stripSubDash(t));
  }

  /// 缝合跨行断词（如 "羧\n甲基纤维素钠"、"三氯蔗\n糖"）
  static String _joinWrappedLines(List<String> lines) {
    if (lines.isEmpty) return '';
    final buf = StringBuffer(lines.first.trim());
    for (var i = 1; i < lines.length; i++) {
      final next = lines[i].trim();
      if (next.isEmpty) continue;
      final cur = buf.toString();
      if (cur.isEmpty) {
        buf.write(next);
        continue;
      }
      final prevLast = cur.codeUnitAt(cur.length - 1);
      final nextFirst = next.codeUnitAt(0);
      final bothAsciiWord = _isAsciiWordChar(prevLast) && _isAsciiWordChar(nextFirst);
      if (bothAsciiWord) {
        buf.write(' ');
      }
      buf.write(next);
    }
    return buf.toString();
  }

  static bool _isAsciiWordChar(int code) =>
      (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 45;

  static _DetailedNutrition _extractNutritionFromBoxes(List<OcrLineBox> lines) {
    // 1. 划定营养成分表垂直范围
    var startIdx = -1;
    for (var i = 0; i < lines.length; i++) {
      if (_nutritionHeaderAnchor.hasMatch(lines[i].text)) {
        startIdx = i;
        break;
      }
    }
    if (startIdx == -1) {
      // 没有表头时从第一个核心营养素行开始找
      for (var i = 0; i < lines.length; i++) {
        if (_matchAnyNutrient(lines[i].text) != null) {
          startIdx = i;
          break;
        }
      }
    }
    if (startIdx == -1) {
      return const _DetailedNutrition();
    }

    var endIdx = lines.length;
    for (var i = startIdx + 1; i < lines.length; i++) {
      if (_nutritionStopBoundary.hasMatch(lines[i].text)) {
        endIdx = i;
        break;
      }
    }

    final tableLines = lines.sublist(startIdx, endIdx);
    if (tableLines.isEmpty) return const _DetailedNutrition();

    // 2. 从表头识别液体/固体基准与每份折算比例（仅取表头行，防止正文/脚注里的每100mL覆盖每份折算）
    final headerText = _extractHeaderSlice(tableLines.map((e) => e.text).toList());
    final basisInfo = _detectBasisAndScale(headerText);

    // 3. 按 Y 坐标聚类成水平表格行
    final rows = _clusterRowsByY(tableLines);

    // 找出 NRV% 表头的 X 坐标（若存在），用于排除右侧百分数列
    double? nrvColX;
    for (final l in tableLines) {
      if (RegExp(r'NRV|参考值', caseSensitive: false).hasMatch(l.text)) {
        nrvColX = l.centerX;
        break;
      }
    }

    final core = <String, double>{};
    final extra = <String, double>{};

    void storeValue(_NutrientDef def, double rawVal, String rawUnit) {
      final converted = _convertUnit(def, rawVal, rawUnit) * basisInfo.scale;
      final rounded = _roundForDef(def, converted);
      if (def.isCore) {
        core.putIfAbsent(def.key, () => rounded);
      } else {
        extra.putIfAbsent(def.key, () => rounded);
      }
    }

    // 策略 1：对 Y 轴聚类的每一行直接横扫提取（同时过滤 NRV% 列与纯百分比碎片，并修正 0g->Og 等常见印刷误识）
    bool isNrvCell(OcrLineBox cell) {
      final t = cell.text.trim();
      if (RegExp(r'^\d+(?:\.\d+)?\s*%$').hasMatch(t)) return true;
      if (nrvColX != null &&
          (cell.centerX - nrvColX).abs() <= cell.width * 0.9 + 18 &&
          RegExp(r'^\d+(?:\.\d+)?\s*%?$').hasMatch(t)) {
        return true;
      }
      return false;
    }

    String fixNutCellText(String raw) {
      return raw
          .replaceAll(RegExp(r'(?<![A-Za-z])[Oo](?=\s*(?:g|mg|kJ)\b)'), '0')
          .replaceAll(RegExp(r'\b\d+(?:\.\d+)?\s*%'), '');
    }

    for (final row in rows) {
      final rowStr = row
          .where((cell) => !isNrvCell(cell))
          .map((e) => fixNutCellText(e.text))
          .join(' ');
      if (rowStr.trim().isEmpty || _nutritionFootnote.hasMatch(rowStr)) continue;
      _scanSingleLine(rowStr, storeValue);
    }

    // 策略 2：若遇到轻微倾斜或 OCR 分块导致部分项未在同行匹配，做 Y 轴最近邻二次补齐
    final labelBoxes = <(OcrLineBox, _NutrientDef)>[];
    final valueBoxes = <(OcrLineBox, _ParsedVal)>[];
    double avgH = 0;
    for (final l in tableLines) {
      avgH += l.height;
    }
    avgH = tableLines.isNotEmpty ? (avgH / tableLines.length) : 24;

    for (final l in tableLines) {
      if (isNrvCell(l)) continue;
      final t = fixNutCellText(_stripSubDash(l.text.trim())).trim();
      if (t.isEmpty || _nutritionFootnote.hasMatch(t)) continue;
      if (RegExp(r'^(?:营养成分表?|项目|每\s*\d+|NRV|营养素参考值)', caseSensitive: false).hasMatch(t)) {
        continue;
      }

      final def = _matchExactOrLeadingNutrient(t);
      final strictVal = _extractStrictUnitValue(t);
      if (def != null && strictVal == null) {
        labelBoxes.add((l, def));
      } else if (def == null && strictVal != null) {
        valueBoxes.add((l, strictVal));
      }
    }

    if (labelBoxes.isNotEmpty && valueBoxes.isNotEmpty) {
      final usedValIdx = <int>{};
      for (final (lblBox, def) in labelBoxes) {
        final alreadyFound = def.isCore ? core.containsKey(def.key) : extra.containsKey(def.key);
        if (alreadyFound) continue;

        var bestIdx = -1;
        var bestDy = double.infinity;
        for (var j = 0; j < valueBoxes.length; j++) {
          if (usedValIdx.contains(j)) continue;
          final valBox = valueBoxes[j].$1;
          // 数值列应在标签右侧或同一列附近，且 Y 差值在一行高度容差内
          if (valBox.centerX + 8 < lblBox.left) continue;
          final dy = (valBox.centerY - lblBox.centerY).abs();
          if (dy <= avgH * 1.15 && dy < bestDy) {
            bestDy = dy;
            bestIdx = j;
          }
        }
        if (bestIdx != -1) {
          usedValIdx.add(bestIdx);
          final parsed = valueBoxes[bestIdx].$2;
          storeValue(def, parsed.value, parsed.unit);
        }
      }
    }

    // 策略 3：如果按框还是抓得太少（例如 OCR 把整列塞成单个多行块），走增强纯文本兜底
    if (core.length < 2) {
      final sliceText = tableLines.map((e) => e.text).join('\n');
      final textNut = _extractNutritionDetailed(sliceText);
      for (final e in textNut.core.entries) {
        core.putIfAbsent(e.key, () => e.value);
      }
      for (final e in textNut.extra.entries) {
        extra.putIfAbsent(e.key, () => e.value);
      }
    }

    return _DetailedNutrition(
      core: core,
      extra: extra,
      basis: basisInfo.basis,
      servingNote: (core.isNotEmpty || extra.isNotEmpty) ? basisInfo.note : null,
    );
  }

  static List<List<OcrLineBox>> _clusterRowsByY(List<OcrLineBox> lines) {
    final sorted = List<OcrLineBox>.from(lines)
      ..sort((a, b) => a.centerY.compareTo(b.centerY));
    final rows = <List<OcrLineBox>>[];
    for (final l in sorted) {
      if (rows.isEmpty) {
        rows.add([l]);
        continue;
      }
      final curRow = rows.last;
      final rowY = curRow.map((e) => e.centerY).reduce((a, b) => a + b) / curRow.length;
      final rowH = curRow.map((e) => e.height).reduce((a, b) => a > b ? a : b);
      final tol = (l.height > rowH ? l.height : rowH) * 0.55;
      if ((l.centerY - rowY).abs() <= tol) {
        curRow.add(l);
      } else {
        rows.add([l]);
      }
    }
    for (final r in rows) {
      r.sort((a, b) => a.left.compareTo(b.left));
    }
    return rows;
  }

  /// 纯文本版配料表提取（兼容原有调用与纯文本测试）
  static String? extractIngredients(String raw) {
    final normalized = _normalizeLineText(raw);
    if (normalized.isEmpty) return null;
    final lines = normalized.split(RegExp(r'[\r\n]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (lines.length > 1) {
      final boxes = <OcrLineBox>[];
      for (var i = 0; i < lines.length; i++) {
        boxes.add(OcrLineBox(text: lines[i], left: 0, top: i * 30.0, right: 500, bottom: i * 30.0 + 24));
      }
      final byLines = _extractIngredientsFromBoxes(boxes);
      if (byLines != null && byLines.isNotEmpty) return byLines;
    }

    final singleLine = normalized.replaceAll(RegExp(r'\s+'), ' ');
    final start = _explicitIngredientsHeader.firstMatch(singleLine) ??
        _fallbackIngredientsHeader.firstMatch(singleLine);
    final body = start != null ? singleLine.substring(start.start) : singleLine;
    final cleaned = TextNormalizer.cleanIngredientsText(body);
    return cleaned.isEmpty ? null : cleaned;
  }

  /// 纯文本版交叉污染与致敏成分提示提取
  static String? extractTrace(String raw) {
    final simplified = TextNormalizer.toSimplified(raw);
    final m = RegExp(
      r'(可能含有|此生产线|同一生产线|本生产线|本产品含有|本品含有|致敏原(?:提示)?\s*[:：]?|致敏物质\s*[:：]?|过敏原(?:提示)?\s*[:：]?)[^\n。；;]{0,80}',
    ).firstMatch(simplified);
    if (m == null) return null;
    var hit = m.group(0)!.trim();
    // 截断同一行后续配料说明或果汁添加量声明（如 "本产品含有乳成分 每100mL添加果汁1mL"）
    final extraNote = RegExp(r'\s+(?:每\s*\d+|产品|配料|贮存|营养)').firstMatch(hit);
    if (extraNote != null && extraNote.start > 0) {
      hit = hit.substring(0, extraNote.start).trim();
    }
    return hit.isEmpty ? null : hit;
  }

  /// 纯文本版营养表提取（含核心 + 扩展成分，兼容已有单测）
  static Map<String, double>? extractNutrition(String raw) {
    final detailed = _extractNutritionDetailed(raw);
    final merged = <String, double>{...detailed.core, ...detailed.extra};
    return merged.isEmpty ? null : merged;
  }

  static _DetailedNutrition _extractNutritionDetailed(String raw) {
    if (raw.trim().isEmpty) return const _DetailedNutrition();
    final normalized = _normalizeLineText(raw);

    var targetText = normalized;
    final tableIndex = targetText.indexOf(
      RegExp(r'(?:营养成分表|营养成分|项目\s*(?:/|每)|NRV%?)', caseSensitive: false),
    );
    if (tableIndex != -1) {
      targetText = targetText.substring(tableIndex);
      final end = targetText.indexOf(
        RegExp(r'(?:配料|保质期|贮存|生产许可|执行标准|生产商|产地|食用方法|注意事项|产品种类|产品类型|本产品含有)',
            caseSensitive: false),
      );
      if (end > 0) targetText = targetText.substring(0, end);
    }

    final basisInfo = _detectBasisAndScale(_extractHeaderSlice(targetText.split(RegExp(r'[\r\n]+'))));
    final core = <String, double>{};
    final extra = <String, double>{};

    void storeValue(_NutrientDef def, double rawVal, String rawUnit) {
      final converted = _convertUnit(def, rawVal, rawUnit) * basisInfo.scale;
      final rounded = _roundForDef(def, converted);
      if (def.isCore) {
        core.putIfAbsent(def.key, () => rounded);
      } else {
        extra.putIfAbsent(def.key, () => rounded);
      }
    }

    // 1. 策略 A：单行扫描提取（排除 NRV% 与每 100g 干扰）
    final lines = targetText.split(RegExp(r'[\r\n]+'));
    for (final line in lines) {
      if (RegExp(r'配料|添加量|致敏').hasMatch(line) || _nutritionFootnote.hasMatch(line)) continue;
      _scanSingleLine(line, storeValue);
    }

    // 2. 策略 B：双列/多列纯文本网格对齐兜底
    if (core.length < 3) {
      // 注意：先去掉表头里的 "项目 每100g NRV%"，避免误把表头里的 "NRV%" 当成末尾分界线把整张表截光！
      var valText = targetText
          .replaceAll(RegExp(r'营养成分表?|项目', caseSensitive: false), '')
          .replaceAll(RegExp(r'每\s*\d+(?:\.\d+)?\s*(?:克|g|毫升|ml|份)', caseSensitive: false), '');
      // 仅在表头之后、且出现在数字之后再出现 NRV% 列表头时截断后续百分数列
      final firstValMatch = _strictUnitValuePattern.firstMatch(valText);
      if (firstValMatch != null) {
        final afterFirstVal = valText.indexOf(RegExp(r'(?:NRV|营养素参考值|参考值)', caseSensitive: false), firstValMatch.start);
        if (afterFirstVal > firstValMatch.start) {
          valText = valText.substring(0, afterFirstVal);
        }
      }
      valText = _stripSubDash(valText).replaceAll(RegExp(r'\bNRV%?', caseSensitive: false), '');

      final posTargets = <MapEntry<int, _NutrientDef>>[];
      for (final def in _allNutrientDefs) {
        for (final a in def.aliases) {
          var searchFrom = 0;
          while (true) {
            final p = valText.indexOf(a, searchFrom);
            if (p == -1) break;
            if (_leftBlocked(valText, p, def.blockedLeft)) {
              searchFrom = p + 1;
              continue;
            }
            posTargets.add(MapEntry(p, def));
            break;
          }
          if (posTargets.any((e) => e.value.key == def.key)) break;
        }
      }
      posTargets.sort((a, b) => a.key.compareTo(b.key));

      final valMatches = <MapEntry<int, _ParsedVal>>[];
      for (final m in _strictUnitValuePattern.allMatches(valText)) {
        final v = double.tryParse(m.group(1)!);
        if (v != null) {
          valMatches.add(MapEntry(m.start, _ParsedVal(v, (m.group(2) ?? '').toLowerCase())));
        }
      }

      if (posTargets.isNotEmpty && valMatches.isNotEmpty) {
        final lastTargetPos = posTargets.map((e) => e.key).reduce((a, b) => a > b ? a : b);
        final colValues = valMatches.where((e) => e.key > lastTargetPos).toList();
        if (colValues.length == posTargets.length) {
          for (var i = 0; i < posTargets.length; i++) {
            storeValue(posTargets[i].value, colValues[i].value.value, colValues[i].value.unit);
          }
        }
      }
    }

    return _DetailedNutrition(
      core: core,
      extra: extra,
      basis: basisInfo.basis,
      servingNote: (core.isNotEmpty || extra.isNotEmpty) ? basisInfo.note : null,
    );
  }

  static void _scanSingleLine(
    String rawLine,
    void Function(_NutrientDef def, double val, String unit) onHit,
  ) {
    var cleanedLine = _stripSubDash(rawLine);
    cleanedLine = cleanedLine.replaceAll(
      RegExp(r'每\s*\d+(?:\.\d+)?\s*(?:克|g|毫升|ml|份)', caseSensitive: false),
      '',
    );
    cleanedLine = cleanedLine.replaceAll(RegExp(r'\d+(?:\.\d+)?\s*(?:%|％|百分之)'), '');

    for (final def in _allNutrientDefs) {
      int matchedIndex = -1;
      String? matchedAlias;
      for (final a in def.aliases) {
        var startFrom = 0;
        while (true) {
          final p = cleanedLine.indexOf(a, startFrom);
          if (p == -1) break;
          if (_leftBlocked(cleanedLine, p, def.blockedLeft) || _rightBlocked(cleanedLine, p + a.length, a)) {
            startFrom = p + 1;
            continue;
          }
          matchedIndex = p;
          matchedAlias = a;
          break;
        }
        if (matchedAlias != null) break;
      }
      if (matchedAlias == null || matchedIndex == -1) continue;

      final after = cleanedLine.substring(matchedIndex + matchedAlias.length);
      final m = _unitValuePattern.firstMatch(after);
      if (m != null) {
        final val = double.tryParse(m.group(1)!);
        if (val != null) {
          var unit = (m.group(2) ?? '').toLowerCase();
          if (unit.isEmpty) {
            final pm = _parenUnitPrefix.firstMatch(after);
            if (pm != null) unit = (pm.group(1) ?? '').toLowerCase();
          }
          onHit(def, val, unit);
        }
      }
    }
  }

  static _NutrientDef? _matchAnyNutrient(String text) {
    final t = _stripSubDash(text);
    for (final def in _allNutrientDefs) {
      for (final a in def.aliases) {
        final p = t.indexOf(a);
        if (p != -1 && !_leftBlocked(t, p, def.blockedLeft) && !_rightBlocked(t, p + a.length, a)) return def;
      }
    }
    return null;
  }

  static _NutrientDef? _matchExactOrLeadingNutrient(String text) {
    final clean = _stripSubDash(text).replaceAll(RegExp(r'[\s:：()（）]'), '');
    for (final def in _allNutrientDefs) {
      for (final a in def.aliases) {
        if (clean == a || clean.startsWith(a)) return def;
      }
    }
    return null;
  }

  static _ParsedVal? _extractStrictUnitValue(String text) {
    final m = _strictUnitValuePattern.firstMatch(text);
    if (m == null) return null;
    final v = double.tryParse(m.group(1)!);
    if (v == null) return null;
    return _ParsedVal(v, (m.group(2) ?? '').toLowerCase());
  }

  static _BasisScale _detectBasisAndScale(String header) {
    if (RegExp(r'(?:每|/|\\)\s*100\s*(?:ml|毫升)', caseSensitive: false).hasMatch(header)) {
      return const _BasisScale(basis: FoodForm.liquid, scale: 1.0);
    }
    if (RegExp(r'(?:每|/|\\)\s*100\s*(?:g|克)', caseSensitive: false).hasMatch(header)) {
      return const _BasisScale(basis: FoodForm.solid, scale: 1.0);
    }
    final m = RegExp(
      r'每\s*(?:份|瓶|袋|包|杯|罐|盒|支|条)?\s*[（(]?\s*(\d+(?:\.\d+)?)\s*(ml|毫升|g|克)[）)]?',
      caseSensitive: false,
    ).firstMatch(header);
    if (m != null) {
      final sz = double.tryParse(m.group(1)!);
      final u = (m.group(2) ?? '').toLowerCase();
      final isLiquid = u == 'ml' || u == '毫升';
      if (sz != null && sz > 0 && sz != 100) {
        final szStr = sz == sz.roundToDouble() ? sz.toStringAsFixed(0) : sz.toString();
        return _BasisScale(
          basis: isLiquid ? FoodForm.liquid : FoodForm.solid,
          scale: 100.0 / sz,
          note: '表头为每 $szStr${isLiquid ? 'mL' : 'g'}，已自动折算为每 100${isLiquid ? 'mL' : 'g'}',
        );
      }
      return _BasisScale(basis: isLiquid ? FoodForm.liquid : FoodForm.solid, scale: 1.0);
    }
    return const _BasisScale(basis: null, scale: 1.0);
  }

  static double _convertUnit(_NutrientDef def, double val, String unit) {
    if (def.isEnergy) {
      if (unit.contains('kcal') || unit.contains('千卡') || unit.contains('大卡')) {
        return val * 4.184;
      }
      return val;
    }
    if (def.targetUnit == 'mg') {
      if (unit == 'g' || unit == '克') return val * 1000.0;
      if (unit.contains('µg') || unit.contains('μg') || unit.contains('ug') || unit.contains('mcg') || unit.contains('微克')) {
        return val / 1000.0;
      }
      return val;
    }
    if (def.targetUnit == 'µg') {
      if (unit == 'mg' || unit == '毫克') return val * 1000.0;
      return val;
    }
    // targetUnit == 'g'
    if (unit == 'mg' || unit == '毫克') return val / 1000.0;
    return val;
  }

  static double _roundForDef(_NutrientDef def, double val) {
    if (def.targetUnit == 'µg') {
      return double.parse(val.toStringAsFixed(2));
    }
    return double.parse(val.toStringAsFixed(1));
  }

  static String _normalizeLineText(String raw) =>
      TextNormalizer.toSimplified(TextNormalizer.toHalfWidth(raw)).trim();

  static String _stripSubDash(String s) => s.replaceAll(_subNutrientDashPrefix, '');

  static bool _leftBlocked(String text, int at, List<String> blocks) {
    for (final b in blocks) {
      final start = at - b.length;
      if (start < 0) continue;
      if (text.substring(start, at) == b) return true;
    }
    return false;
  }

  /// P0-4: 单字营养素别名（如 "糖"/"钠"/"钙"/"铁"）右侧若紧邻汉字，说明属于复合词（如 "赤藓糖醇"/"山梨糖醇"/"麦芽糖浆"/"糖精钠"），绝不当作营养素行
  static bool _rightBlocked(String text, int end, String alias) {
    if (alias.length != 1 || end >= text.length) return false;
    return RegExp(r'[\u4e00-\u9fff]').hasMatch(text[end]);
  }

  /// P0-4: 仅截取营养成分表表头行（首个核心营养素数据行之前，最多 4 行）用于判定每100g/每100mL/每份折算，
  /// 避免正文或脚注中的 "每100mL" 覆盖表头的 "每份(330mL)" 折算基准。
  static String _extractHeaderSlice(List<String> rawLines) {
    final headerLines = <String>[];
    final nutrientRowRe = RegExp(
      r'(?:能量|热量|蛋白质|脂肪|碳水化合物|钠)\s*[:：]?\s*\d+(?:\.\d+)?\s*(?:kj|kcal|千焦|千卡|g|克|mg|毫克)',
      caseSensitive: false,
    );
    for (final raw in rawLines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (headerLines.isNotEmpty && nutrientRowRe.hasMatch(line)) break;
      headerLines.add(line);
      if (headerLines.length >= 4) break;
    }
    return headerLines.join(' ');
  }
}

class _BasisScale {
  const _BasisScale({this.basis, required this.scale, this.note});
  final FoodForm? basis;
  final double scale;
  final String? note;
}

class _DetailedNutrition {
  const _DetailedNutrition({
    this.core = const {},
    this.extra = const {},
    this.basis,
    this.servingNote,
  });
  final Map<String, double> core;
  final Map<String, double> extra;
  final FoodForm? basis;
  final String? servingNote;
}
