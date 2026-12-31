import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/util/text_normalizer.dart';
import '../../data/providers.dart';
import '../../domain/entity/additive.dart';
import '../../domain/entity/nutrition_facts.dart';
import '../result/result_page.dart';
import '../widgets/nutrition_editor_section.dart';

/// 预填数据：来自条码联网查询、OCR 或上一次输入
class InputPrefill {
  const InputPrefill({
    this.barcode,
    this.productName,
    this.brand,
    this.ingredients,
    this.nutrition,
    this.traceText,
    this.inputSource,
  });

  final String? barcode;
  final String? productName;
  final String? brand;
  final String? ingredients;
  final NutritionFacts? nutrition;
  final String? traceText;
  final String? inputSource;
}

class InputPage extends ConsumerStatefulWidget {
  const InputPage({super.key, this.barcode, this.prefill});

  final String? barcode;
  final InputPrefill? prefill;

  @override
  ConsumerState<InputPage> createState() => _InputPageState();
}

class _InputPageState extends ConsumerState<InputPage> {
  final _ingredients = TextEditingController();
  final _name = TextEditingController();
  final _barcode = TextEditingController();
  final _nutritionCtrl = NutritionFormController();

  bool _nutritionExpanded = false;
  String? _categoryCode;

  static const _sample =
      '小麦粉、植物油、白砂糖、食用盐、碳酸氢钠、焦亚硫酸钠、食用香精、特丁基对苯二酚';

  String? _traceText;

  @override
  void initState() {
    super.initState();
    if (widget.barcode != null) _barcode.text = widget.barcode!;
    final p = widget.prefill;
    if (p != null) {
      if (p.barcode != null) _barcode.text = p.barcode!;
      if (p.productName != null) _name.text = p.productName!;
      if (p.ingredients != null) _ingredients.text = p.ingredients!;
      _traceText = p.traceText;
      if (p.nutrition != null) {
        _nutritionExpanded = true;
        _nutritionCtrl.loadFromFacts(p.nutrition);
      }
    }
  }

  @override
  void dispose() {
    for (final c in [_ingredients, _name, _barcode]) {
      c.dispose();
    }
    _nutritionCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(analysisProvider);
    final packAsync = ref.watch(packProvider);
    final categories = packAsync.value?.categories ?? const <FoodCategory>[];

    return Scaffold(
      appBar: AppBar(title: const Text('输入配料表')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: '商品名称（选填）',
              prefixIcon: Icon(Icons.shopping_bag_outlined),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _barcode,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '条形码（选填）',
              prefixIcon: Icon(Icons.qr_code),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ingredients,
            minLines: 5,
            maxLines: 12,
            decoration: InputDecoration(
              alignLabelWithHint: true,
              labelText: '配料表（必填）',
              hintText: '例如：小麦粉、水、白砂糖、食用盐、碳酸氢钠',
              suffixIcon: Wrap(
                spacing: 4,
                children: [
                  IconButton(
                    tooltip: '填入示例',
                    icon: const Icon(Icons.auto_awesome_outlined),
                    onPressed: () => setState(() => _ingredients.text = _sample),
                  ),
                  IconButton(
                    tooltip: '清空',
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() => _ingredients.clear()),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: ExpansionTile(
              title: const Text('营养成分表（选填，每 100 g / 100 mL）'),
              initiallyExpanded: _nutritionExpanded,
              onExpansionChanged: (v) => setState(() => _nutritionExpanded = v),
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: NutritionEditorSection(controller: _nutritionCtrl),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (categories.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: DropdownButtonFormField<String>(
                  initialValue: _categoryCode,
                  decoration: const InputDecoration(
                    labelText: '食品类别（选填，用于 GB2760 合规判定）',
                    border: InputBorder.none,
                  ),
                  items: [
                    const DropdownMenuItem<String>(value: null, child: Text('自动推断')),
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
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: state.isBusy ? null : _submit,
            icon: state.isBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.analytics_outlined),
            label: Text(state.isBusy ? '分析中…' : '开始分析'),
          ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(state.error!, style: const TextStyle(color: kGradeD)),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    final rawText = _ingredients.text.trim();
    final text = TextNormalizer.cleanIngredientsText(rawText);
    if (text.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先填写配料表')));
      return;
    }
    final nutrition = _nutritionCtrl.buildNutritionFacts();

    final result = await ref.read(analysisProvider.notifier).analyze(
          ingredientsText: text,
          nutrition: nutrition,
          categoryCode: _categoryCode,
          barcode: _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
          productName: _name.text.trim().isEmpty ? null : _name.text.trim(),
          brand: widget.prefill?.brand,
          traceText: _traceText,
          foodForm: _nutritionCtrl.isLiquid ? FoodForm.liquid : FoodForm.solid,
        );
    if (!mounted || result == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ResultPage(isNewlyAdded: true)),
    );
  }
}
