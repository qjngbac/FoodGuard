import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/ocr/ocr_layout_parser.dart';
import '../../domain/data/nutrient_catalog.dart';
import '../../domain/entity/nutrition_facts.dart';

/// 共享的营养成分表表单控制器：统一管理 9 项核心字段、单位换算及按需扩展成分。
class NutritionFormController extends ChangeNotifier {
  final TextEditingController energy = TextEditingController();
  final TextEditingController protein = TextEditingController();
  final TextEditingController fat = TextEditingController();
  final TextEditingController saturatedFat = TextEditingController();
  final TextEditingController transFat = TextEditingController();
  final TextEditingController carbohydrate = TextEditingController();
  final TextEditingController sugar = TextEditingController();
  final TextEditingController dietaryFiber = TextEditingController();
  final TextEditingController sodium = TextEditingController();

  final Map<String, TextEditingController> _extraCtrls = {};

  bool isLiquid = false;
  String energyUnit = 'kJ';
  String sodiumUnit = 'mg';
  bool autoBasisDetected = false;
  String? servingSizeNote;

  Map<String, TextEditingController> get extraControllers =>
      Map.unmodifiable(_extraCtrls);

  List<TextEditingController> get _coreControllers => [
        energy,
        protein,
        fat,
        saturatedFat,
        transFat,
        carbohydrate,
        sugar,
        dietaryFiber,
        sodium,
      ];

  bool get hasAnyNutrition =>
      _coreControllers.any((c) => c.text.trim().isNotEmpty) ||
      _extraCtrls.values.any((c) => c.text.trim().isNotEmpty);

  bool get hasSecondaryCore => [
        saturatedFat,
        transFat,
        sugar,
        dietaryFiber,
      ].any((c) => c.text.trim().isNotEmpty);

  void setLiquid(bool value, {bool fromAutoDetect = false}) {
    isLiquid = value;
    autoBasisDetected = fromAutoDetect;
    notifyListeners();
  }

  void setEnergyUnit(String unit) {
    if (energyUnit == unit) return;
    energyUnit = unit;
    notifyListeners();
  }

  void setSodiumUnit(String unit) {
    if (sodiumUnit == unit) return;
    sodiumUnit = unit;
    notifyListeners();
  }

  void clearExtraControllers() {
    for (final c in _extraCtrls.values) {
      c.dispose();
    }
    _extraCtrls.clear();
  }

  void clearAll() {
    for (final c in _coreControllers) {
      c.clear();
    }
    clearExtraControllers();
    isLiquid = false;
    energyUnit = 'kJ';
    sodiumUnit = 'mg';
    autoBasisDetected = false;
    servingSizeNote = null;
    notifyListeners();
  }

  void loadFromFacts(NutritionFacts? n) {
    for (final c in _coreControllers) {
      c.clear();
    }
    clearExtraControllers();
    energyUnit = 'kJ';
    sodiumUnit = 'mg';
    autoBasisDetected = false;
    servingSizeNote = null;

    if (n == null) {
      isLiquid = false;
      notifyListeners();
      return;
    }

    isLiquid = n.basis == FoodForm.liquid;
    energy.text = _formatNum(n.energyKj, maxDecimals: 0);
    protein.text = _formatNum(n.proteinG);
    fat.text = _formatNum(n.fatG);
    saturatedFat.text = _formatNum(n.saturatedFatG);
    transFat.text = _formatNum(n.transFatG);
    carbohydrate.text = _formatNum(n.carbohydrateG);
    sugar.text = _formatNum(n.sugarG);
    dietaryFiber.text = _formatNum(n.dietaryFiberG);
    sodium.text = _formatNum(n.sodiumMg, maxDecimals: 0);

    for (final entry in n.extraNutrients.entries) {
      _extraCtrls[entry.key] = TextEditingController(
        text: _formatNum(entry.value),
      );
    }
    notifyListeners();
  }

  void applyParsedOcr(OcrParsedResult parsed) {
    for (final c in _coreControllers) {
      c.clear();
    }
    clearExtraControllers();
    energyUnit = 'kJ';
    sodiumUnit = 'mg';
    servingSizeNote = parsed.servingSizeNote;

    if (parsed.detectedBasis != null) {
      isLiquid = parsed.detectedBasis == FoodForm.liquid;
      autoBasisDetected = parsed.detectedBasis == FoodForm.liquid;
    } else {
      autoBasisDetected = false;
    }

    final core = parsed.coreNutrition;
    energy.text = _formatNum(core['energyKj'], maxDecimals: 0);
    protein.text = _formatNum(core['proteinG']);
    fat.text = _formatNum(core['fatG']);
    saturatedFat.text = _formatNum(core['saturatedFatG']);
    transFat.text = _formatNum(core['transFatG']);
    carbohydrate.text = _formatNum(core['carbohydrateG']);
    sugar.text = _formatNum(core['sugarG']);
    dietaryFiber.text = _formatNum(core['dietaryFiberG']);
    sodium.text = _formatNum(core['sodiumMg'], maxDecimals: 0);

    for (final entry in parsed.extraNutrition.entries) {
      _extraCtrls[entry.key] = TextEditingController(
        text: _formatNum(entry.value),
      );
    }
    notifyListeners();
  }

  /// 多面拍照合并：仅补全尚未填写的核心营养素与新增扩展成分，不覆盖先前拍到的已有数值
  void mergeParsedOcr(OcrParsedResult parsed) {
    if (parsed.detectedBasis != null && !hasAnyNutrition) {
      isLiquid = parsed.detectedBasis == FoodForm.liquid;
      autoBasisDetected = parsed.detectedBasis == FoodForm.liquid;
    } else if (parsed.detectedBasis == FoodForm.liquid && !isLiquid && !hasAnyNutrition) {
      isLiquid = true;
      autoBasisDetected = true;
    }
    servingSizeNote ??= parsed.servingSizeNote;

    final core = parsed.coreNutrition;
    void fillIfEmpty(TextEditingController c, String key, {int maxDecimals = 2}) {
      if (c.text.trim().isEmpty && core[key] != null) {
        c.text = _formatNum(core[key], maxDecimals: maxDecimals);
      }
    }

    fillIfEmpty(energy, 'energyKj', maxDecimals: 0);
    fillIfEmpty(protein, 'proteinG');
    fillIfEmpty(fat, 'fatG');
    fillIfEmpty(saturatedFat, 'saturatedFatG');
    fillIfEmpty(transFat, 'transFatG');
    fillIfEmpty(carbohydrate, 'carbohydrateG');
    fillIfEmpty(sugar, 'sugarG');
    fillIfEmpty(dietaryFiber, 'dietaryFiberG');
    fillIfEmpty(sodium, 'sodiumMg', maxDecimals: 0);

    for (final entry in parsed.extraNutrition.entries) {
      final existing = _extraCtrls[entry.key];
      if (existing == null) {
        _extraCtrls[entry.key] = TextEditingController(
          text: _formatNum(entry.value),
        );
      } else if (existing.text.trim().isEmpty) {
        existing.text = _formatNum(entry.value);
      }
    }
    notifyListeners();
  }

  void addExtraNutrient(String code, {double? initialValue}) {
    if (_extraCtrls.containsKey(code)) return;
    _extraCtrls[code] = TextEditingController(
      text: initialValue != null ? _formatNum(initialValue) : '',
    );
    notifyListeners();
  }

  void removeExtraNutrient(String code) {
    final removed = _extraCtrls.remove(code);
    removed?.dispose();
    notifyListeners();
  }

  NutritionFacts? buildNutritionFacts() {
    if (!hasAnyNutrition) return null;

    double? parseD(TextEditingController c) => double.tryParse(c.text.trim());

    final fatVal = parseD(fat);
    final rawSat = parseD(saturatedFat);
    final satVal =
        (fatVal != null && rawSat != null && rawSat > fatVal) ? fatVal : rawSat;

    double? energyVal = parseD(energy);
    if (energyVal != null && energyUnit == 'kcal') {
      energyVal = (energyVal * 4.184).roundToDouble();
    }

    double? sodiumVal = parseD(sodium);
    if (sodiumVal != null && sodiumUnit == 'g') {
      sodiumVal = (sodiumVal * 1000).roundToDouble();
    }

    final extraMap = <String, double>{};
    for (final entry in _extraCtrls.entries) {
      final v = parseD(entry.value);
      if (v != null && v >= 0) {
        extraMap[entry.key] = v;
      }
    }

    return NutritionFacts(
      basis: isLiquid ? FoodForm.liquid : FoodForm.solid,
      energyKj: energyVal,
      proteinG: parseD(protein),
      fatG: fatVal,
      saturatedFatG: satVal,
      transFatG: parseD(transFat),
      carbohydrateG: parseD(carbohydrate),
      sugarG: parseD(sugar),
      dietaryFiberG: parseD(dietaryFiber),
      sodiumMg: sodiumVal,
      extraNutrients: extraMap,
    );
  }

  static String _formatNum(double? v, {int maxDecimals = 2}) {
    if (v == null) return '';
    if (v == v.roundToDouble()) return v.round().toString();
    final s = v.toStringAsFixed(maxDecimals);
    return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
  }

  @override
  void dispose() {
    for (final c in _coreControllers) {
      c.dispose();
    }
    clearExtraControllers();
    super.dispose();
  }
}

/// 营养成分表通用编辑区：默认展示常见核心项，并按需展开次级核心项与扩展营养素（钙、铁、维C等）。
class NutritionEditorSection extends StatefulWidget {
  const NutritionEditorSection({
    super.key,
    required this.controller,
    this.compactDialogMode = false,
  });

  final NutritionFormController controller;
  final bool compactDialogMode;

  @override
  State<NutritionEditorSection> createState() => _NutritionEditorSectionState();
}

class _NutritionEditorSectionState extends State<NutritionEditorSection> {
  late bool _secondaryExpanded;
  bool _hadSecondaryOnLastCheck = false;

  @override
  void initState() {
    super.initState();
    _hadSecondaryOnLastCheck = widget.controller.hasSecondaryCore;
    _secondaryExpanded = _hadSecondaryOnLastCheck;
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant NutritionEditorSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      _hadSecondaryOnLastCheck = widget.controller.hasSecondaryCore;
      _secondaryExpanded = _hadSecondaryOnLastCheck;
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final hasSec = widget.controller.hasSecondaryCore;
    if (hasSec && !_hadSecondaryOnLastCheck) {
      _secondaryExpanded = true;
    }
    _hadSecondaryOnLastCheck = hasSec;
    setState(() {});
  }

  Future<void> _openAddExtraPicker() async {
    final active = widget.controller.extraControllers.keys.toSet();
    final selectedCode = await showDialog<String>(
      context: context,
      builder: (ctx) => _ExtraNutrientPickerDialog(alreadySelected: active),
    );
    if (selectedCode != null && mounted) {
      widget.controller.addExtraNutrient(selectedCode);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final extraEntries = c.extraControllers.entries.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.compactDialogMode)
          Row(
            children: [
              const Text(
                '食品形态：',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              SegmentedButton<FoodForm>(
                segments: const [
                  ButtonSegment(
                    value: FoodForm.solid,
                    label: Text('固体 (每100g)', style: TextStyle(fontSize: 11)),
                  ),
                  ButtonSegment(
                    value: FoodForm.liquid,
                    label: Text('液体 (每100mL)', style: TextStyle(fontSize: 11)),
                  ),
                ],
                selected: {c.isLiquid ? FoodForm.liquid : FoodForm.solid},
                onSelectionChanged: (set) =>
                    c.setLiquid(set.first == FoodForm.liquid),
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          )
        else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('按液体计算（每 100 mL）'),
            subtitle: c.autoBasisDetected
                ? const Text(
                    '已根据包装“每100mL”自动切换',
                    style: TextStyle(fontSize: 11.5, color: kPrimary),
                  )
                : null,
            value: c.isLiquid,
            onChanged: (v) => c.setLiquid(v),
          ),
        if (c.servingSizeNote != null) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              borderRadius: BorderRadius.circular(kRadiusS),
              border: Border.all(color: Colors.blue.shade200),
            ),
            child: Row(
              children: [
                Icon(Icons.swap_horiz, size: 16, color: Colors.blue.shade800),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    c.servingSizeNote!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.blue.shade900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 4),
        _energyField(c),
        if (widget.compactDialogMode) ...[
          Row(
            children: [
              Expanded(child: _numField(c.protein, '蛋白质', 'g')),
              const SizedBox(width: 8),
              Expanded(child: _numField(c.fat, '脂肪', 'g')),
            ],
          ),
          _macroDecimalSanityBanner(c.protein, '蛋白质'),
          _macroDecimalSanityBanner(c.fat, '脂肪'),
          const SizedBox(height: 8),
          _numField(c.carbohydrate, '碳水化合物', 'g'),
          _macroDecimalSanityBanner(c.carbohydrate, '碳水化合物'),
          const SizedBox(height: 8),
        ] else ...[
          _numField(c.protein, '蛋白质 (g)', null),
          _macroDecimalSanityBanner(c.protein, '蛋白质'),
          const SizedBox(height: 8),
          _numField(c.fat, '脂肪 (g)', null),
          _macroDecimalSanityBanner(c.fat, '脂肪'),
          const SizedBox(height: 8),
          _numField(c.carbohydrate, '碳水化合物 (g)', null),
          _macroDecimalSanityBanner(c.carbohydrate, '碳水化合物'),
          const SizedBox(height: 8),
        ],
        _sodiumField(c),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: ValueKey('secondary_${_secondaryExpanded ? 1 : 0}'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 10, bottom: 4),
            initiallyExpanded: _secondaryExpanded,
            onExpansionChanged: (v) => setState(() => _secondaryExpanded = v),
            title: const Text(
              '更多常见项（饱和脂肪 / 反式脂肪 / 糖 / 膳食纤维）',
              style: TextStyle(fontSize: 13, color: kTextSec),
            ),
            children: [
              if (widget.compactDialogMode) ...[
                Row(
                  children: [
                    Expanded(child: _numField(c.saturatedFat, '饱和脂肪', 'g')),
                    const SizedBox(width: 8),
                    Expanded(child: _numField(c.transFat, '反式脂肪', 'g')),
                  ],
                ),
                _macroDecimalSanityBanner(c.saturatedFat, '饱和脂肪'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: _numField(c.sugar, '糖', 'g')),
                    const SizedBox(width: 8),
                    Expanded(child: _numField(c.dietaryFiber, '膳食纤维', 'g')),
                  ],
                ),
                _macroDecimalSanityBanner(c.sugar, '糖'),
              ] else ...[
                _numField(c.saturatedFat, '饱和脂肪 (g)', null),
                _macroDecimalSanityBanner(c.saturatedFat, '饱和脂肪'),
                const SizedBox(height: 8),
                _numField(c.transFat, '反式脂肪 (g)', null),
                const SizedBox(height: 8),
                _numField(c.sugar, '糖 (g)', null),
                _macroDecimalSanityBanner(c.sugar, '糖'),
                const SizedBox(height: 8),
                _numField(c.dietaryFiber, '膳食纤维 (g)', null),
              ],
            ],
          ),
        ),
        if (extraEntries.isNotEmpty) ...[
          const Divider(height: 16),
          Row(
            children: [
              const Icon(Icons.playlist_add_check, size: 16, color: kPrimary),
              const SizedBox(width: 6),
              Text(
                '包装标示的其他成分（${extraEntries.length} 项）',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: kPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final entry in extraEntries)
            _buildExtraNutrientRow(entry.key, entry.value, c),
        ],
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: _openAddExtraPicker,
            icon: const Icon(Icons.add_circle_outline, size: 17),
            label: const Text('添加其他营养成分（钙/铁/维生素/胆固醇等）'),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExtraNutrientRow(
    String code,
    TextEditingController ctrl,
    NutritionFormController formCtrl,
  ) {
    final def = findExtraNutrient(code);
    final label = def != null ? '${def.nameZh} (${def.unit})' : code;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: ctrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: label,
                isDense: true,
                contentPadding: widget.compactDialogMode
                    ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
                    : null,
              ),
              style: widget.compactDialogMode
                  ? const TextStyle(fontSize: 13)
                  : null,
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: '移除该项',
            icon: const Icon(Icons.close, size: 18, color: kTextSec),
            onPressed: () => formCtrl.removeExtraNutrient(code),
          ),
        ],
      ),
    );
  }

  Widget _numField(TextEditingController c, String label, String? suffix) {
    return TextField(
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        suffixText: suffix,
        isDense: true,
        contentPadding: widget.compactDialogMode
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
            : null,
      ),
      style: widget.compactDialogMode ? const TextStyle(fontSize: 13) : null,
    );
  }

  Widget _macroDecimalSanityBanner(TextEditingController ctrl, String name) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: ctrl,
      builder: (_, textVal, _) {
        final val = double.tryParse(textVal.text.trim());
        if (val == null || val <= 100) return const SizedBox.shrink();
        final fixed = (val / 10).toStringAsFixed(1);
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: _anomalyBanner(
            text: '$name每 100g 超过 100g（$val），是否漏识了小数点？',
            actionLabel: '一键改为 $fixed g',
            onTap: () => ctrl.text = fixed,
          ),
        );
      },
    );
  }

  Widget _energyField(NutritionFormController c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: c.energy,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: '能量 (${c.energyUnit})',
                  isDense: true,
                  contentPadding: widget.compactDialogMode
                      ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
                      : null,
                ),
                style: widget.compactDialogMode
                    ? const TextStyle(fontSize: 13)
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: 'kJ',
                    label: Text('kJ', style: TextStyle(fontSize: 11))),
                ButtonSegment(
                    value: 'kcal',
                    label: Text('kcal', style: TextStyle(fontSize: 11))),
              ],
              selected: {c.energyUnit},
              onSelectionChanged: (s) => c.setEnergyUnit(s.first),
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: c.energy,
          builder: (_, textVal, _) {
            final val = double.tryParse(textVal.text.trim());
            final isAnomaly =
                c.energyUnit == 'kJ' && val != null && val > 0 && val < 100;
            if (!isAnomaly) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _anomalyBanner(
                text: '能量数值偏小($val)，包装是否为 kcal？',
                actionLabel: '一键折算为 ${(val * 4.184).round()} kJ',
                onTap: () => c.energy.text = (val * 4.184).round().toString(),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _sodiumField(NutritionFormController c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: c.sodium,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: '钠 (${c.sodiumUnit})',
                  isDense: true,
                  contentPadding: widget.compactDialogMode
                      ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
                      : null,
                ),
                style: widget.compactDialogMode
                    ? const TextStyle(fontSize: 13)
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: 'mg',
                    label: Text('mg', style: TextStyle(fontSize: 11))),
                ButtonSegment(
                    value: 'g',
                    label: Text('g', style: TextStyle(fontSize: 11))),
              ],
              selected: {c.sodiumUnit},
              onSelectionChanged: (s) => c.setSodiumUnit(s.first),
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: c.sodium,
          builder: (_, textVal, _) {
            final val = double.tryParse(textVal.text.trim());
            final isAnomaly =
                c.sodiumUnit == 'mg' && val != null && val > 0 && val < 1.0;
            if (!isAnomaly) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _anomalyBanner(
                text: '钠数值偏小($val)，包装是否为克(g)？',
                actionLabel: '一键折算为 ${(val * 1000).round()} mg',
                onTap: () => c.sodium.text = (val * 1000).round().toString(),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _anomalyBanner({
    required String text,
    required String actionLabel,
    required VoidCallback onTap,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Row(
        children: [
          Icon(Icons.tips_and_updates_outlined,
              size: 14, color: Colors.amber.shade900),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11, color: Colors.amber.shade900),
            ),
          ),
          InkWell(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.amber.shade200,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                actionLabel,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: Colors.amber.shade900,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExtraNutrientPickerDialog extends StatefulWidget {
  const _ExtraNutrientPickerDialog({required this.alreadySelected});

  final Set<String> alreadySelected;

  @override
  State<_ExtraNutrientPickerDialog> createState() =>
      _ExtraNutrientPickerDialogState();
}

class _ExtraNutrientPickerDialogState
    extends State<_ExtraNutrientPickerDialog> {
  String _query = '';
  String _category = '全部';

  static const _categories = ['全部', '矿物质', '维生素', '脂类/糖类', '强化成分'];

  @override
  Widget build(BuildContext context) {
    final available = kExtraNutrientCatalog.where((def) {
      if (widget.alreadySelected.contains(def.code)) return false;
      if (_category != '全部' && def.category != _category) return false;
      if (_query.isNotEmpty) {
        final q = _query.toLowerCase();
        return def.nameZh.toLowerCase().contains(q) ||
            def.code.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return AlertDialog(
      title: const Text('添加营养成分项', style: TextStyle(fontSize: 16)),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      content: SizedBox(
        width: 360,
        height: 360,
        child: Column(
          children: [
            TextField(
              autofocus: false,
              decoration: const InputDecoration(
                hintText: '搜索名称，如：钙、维C、胆固醇、牛磺酸',
                prefixIcon: Icon(Icons.search, size: 18),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final cat in _categories)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(cat, style: const TextStyle(fontSize: 11.5)),
                        selected: _category == cat,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _category = cat),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: available.isEmpty
                  ? const Center(
                      child: Text(
                        '没有更多可添加的成分（或已在表单中）',
                        style: TextStyle(fontSize: 13, color: kTextSec),
                      ),
                    )
                  : ListView.separated(
                      itemCount: available.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, i) {
                        final item = available[i];
                        final nrvNote = item.nrvValue != null
                            ? 'NRV ${item.nrvValue!.toStringAsFixed(item.nrvValue! == item.nrvValue!.roundToDouble() ? 0 : 1)} ${item.unit}'
                            : '参考 ${item.unit}';
                        return ListTile(
                          dense: true,
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 4),
                          title: Text('${item.nameZh} (${item.unit})'),
                          subtitle: Text(
                            '${item.category} · $nrvNote',
                            style: const TextStyle(
                                fontSize: 11.5, color: kTextSec),
                          ),
                          trailing:
                              const Icon(Icons.add_circle_outline, size: 18),
                          onTap: () => Navigator.pop(ctx, item.code),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      ],
    );
  }
}
