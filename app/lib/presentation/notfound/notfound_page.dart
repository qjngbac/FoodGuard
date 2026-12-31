import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/providers.dart';
import '../../data/remote/off_provider.dart';
import '../../data/search_history_store.dart';
import '../input/input_page.dart';
import '../ocr/ocr_page.dart';
import '../widgets/auto_scroll_text.dart';

/// 无数据页（docs/01 P10，docs/08 §3.11）
/// 支持：
/// 1. 已知品名时自动匹配本地 3000+ 离线配方库中的同款/同系列参考配方；
/// 2. 支持按品名/品牌即时检索本地配方库并一键引用（保留当前真实条码，核对后自动建档）；
/// 3. 一键开启联网查询并重试、拍照识别配料表、手动输入配料表。
class NotFoundPage extends ConsumerStatefulWidget {
  const NotFoundPage({super.key, this.barcode, this.prefill});

  final String? barcode;
  final InputPrefill? prefill;

  @override
  ConsumerState<NotFoundPage> createState() => _NotFoundPageState();
}

class _NotFoundPageState extends ConsumerState<NotFoundPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<ProductLookup> _matches = const [];
  List<String> _searchHistory = const [];
  bool _searching = false;
  bool _hasSearched = false;

  @override
  void initState() {
    super.initState();
    _loadSearchHistory();
    final initialName = widget.prefill?.productName?.trim();
    if (initialName != null && initialName.isNotEmpty) {
      Future.microtask(
        () => _runSearch(
          initialName,
          brand: widget.prefill?.brand,
          recordHistory: false,
        ),
      );
    }
  }

  Future<void> _loadSearchHistory() async {
    final list = await SearchHistoryStore.load();
    if (mounted) setState(() => _searchHistory = list);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(
    String query, {
    String? brand,
    bool recordHistory = true,
  }) async {
    final q = query.trim();
    if (q.isEmpty && (brand == null || brand.trim().isEmpty)) {
      if (mounted) {
        setState(() {
          _matches = const [];
          _hasSearched = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _searching = true);
    if (recordHistory && q.isNotEmpty) {
      final updated = await SearchHistoryStore.add(q);
      if (mounted) setState(() => _searchHistory = updated);
    }
    final res = await ref
        .read(knowledgeRepoProvider)
        .searchProductsByName(q, brand: brand, limit: 4);
    if (!mounted) return;
    setState(() {
      _matches = res;
      _searching = false;
      _hasSearched = true;
    });
  }

  void _applyReference(ProductLookup refItem) {
    final realName = widget.prefill?.productName?.trim();
    final targetName =
        (realName != null && realName.isNotEmpty) ? realName : refItem.nameZh;
    final targetBrand =
        (widget.prefill?.brand?.trim().isNotEmpty ?? false)
            ? widget.prefill!.brand
            : refItem.brand;

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => InputPage(
          barcode: widget.barcode,
          prefill: InputPrefill(
            barcode: widget.barcode,
            productName: targetName,
            brand: targetBrand,
            ingredients: refItem.ingredientsText,
            nutrition: refItem.nutrition,
            inputSource: 'NAME_SEARCH_REF',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final networkEnabled = ref.watch(networkLookupProvider);
    ref.watch(domesticLookupProvider);
    final prefill = widget.prefill;
    final barcode = widget.barcode;
    final hasName = prefill?.productName != null &&
        prefill!.productName!.trim().isNotEmpty;

    return Scaffold(
      appBar: AppBar(title: const Text('未找到商品数据')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasName) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: kPrimary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(kRadiusM),
                  border: Border.all(color: kPrimary.withValues(alpha: 0.3)),
                ),
                child: Column(
                  children: [
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.check_circle_outline,
                            size: 16, color: kPrimary),
                        SizedBox(width: 6),
                        Text('已自动识别商品名称',
                            style: TextStyle(
                                fontSize: 12,
                                color: kPrimary,
                                fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      prefill.productName!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: kTextPri),
                    ),
                    if (prefill.brand != null &&
                        prefill.brand!.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('品牌：${prefill.brand!}',
                          style:
                              const TextStyle(fontSize: 12, color: kTextSec)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ] else ...[
              const Icon(Icons.search_off_outlined, size: 64, color: kTextSec),
              const SizedBox(height: 10),
              Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.teal.shade200),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bolt_rounded,
                          size: 16, color: Colors.teal.shade700),
                      const SizedBox(width: 4),
                      Text(
                        '纯离线/弱网极速模式 · 无需网络傻等',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.teal.shade800,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              barcode != null && barcode.isNotEmpty
                  ? '条形码：$barcode'
                  : '公开数据库暂未收录',
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Text(
              hasName
                  ? '已为您自动识别品名！可直接拍包装配料表精准建档，或引用下方本地同款参考配方。'
                  : '国内大量预包装食品尚未录入公开条码库。\n建议直接拍配料表，或在下方按品名搜索本地 3,000+ 常见食品参考配方。',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 13, color: kTextSec, height: 1.5),
            ),
            if (!networkEnabled && barcode != null && barcode.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                '当前仅查询了本地商品库，可使用条码号联网查询后重试。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: kTextSec),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.wifi),
                label: const Text('开启联网查询并重试'),
                onPressed: () async {
                  final f1 = ref
                      .read(networkLookupProvider.notifier)
                      .setEnabled(true);
                  final f2 = ref
                      .read(domesticLookupProvider.notifier)
                      .setEnabled(true);
                  await Future.wait([f1, f2]);
                  if (context.mounted) Navigator.of(context).pop('retry');
                },
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(
                hasName ? '已定位品名，拍包装背面一键建档' : '拍照识别配料表',
              ),
              onPressed: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                  builder: (_) => OcrPage(
                    barcode: barcode,
                    productName: prefill?.productName,
                    brand: prefill?.brand,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.keyboard_alt_outlined),
              label: const Text('手动输入配料表'),
              onPressed: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                  builder: (_) => InputPage(barcode: barcode, prefill: prefill),
                ),
              ),
            ),
            const SizedBox(height: 20),
            _buildLocalRecipeSearchCard(),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('返回首页'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocalRecipeSearchCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(kRadiusM),
        border: Border.all(color: kDivider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.menu_book_outlined, size: 17, color: kPrimary),
              SizedBox(width: 6),
              Text(
                '按品名查本地参考配方（3,000+ 常见食品）',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: kTextPri,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    TextField(
                      controller: _searchCtrl,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (v) => _runSearch(v),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        filled: true,
                        fillColor: Colors.white,
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _searchCtrl,
                          builder: (_, val, _) {
                            if (val.text.isNotEmpty) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: AutoScrollText(
                                  '输入品名/品牌，如：特仑苏、东方树叶、卫龙',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: Theme.of(context).hintColor,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: _searching ? null : () => _runSearch(_searchCtrl.text),
                style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                child: _searching
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('搜索'),
              ),
            ],
          ),
          if (!_hasSearched && _searchHistory.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.history_rounded, size: 14, color: kTextSec),
                const SizedBox(width: 4),
                const Expanded(
                  child: Text(
                    '最近搜索',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: kTextSec,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final updated = await SearchHistoryStore.clear();
                    if (mounted) setState(() => _searchHistory = updated);
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: kTextSec,
                    visualDensity: VisualDensity.compact,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('清空全部', style: TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _searchHistory
                  .map(
                    (term) => InputChip(
                      label: Text(term, style: const TextStyle(fontSize: 12)),
                      onPressed: () {
                        _searchCtrl.text = term;
                        _searchCtrl.selection =
                            TextSelection.collapsed(offset: term.length);
                        _runSearch(term);
                      },
                      onDeleted: () async {
                        final updated = await SearchHistoryStore.remove(term);
                        if (mounted) setState(() => _searchHistory = updated);
                      },
                      deleteIcon: const Icon(Icons.close, size: 14),
                      deleteButtonTooltipMessage: '删除该条记录',
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  )
                  .toList(),
            ),
          ],
          if (_matches.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              '以下为本地同款/同系列参考配方，引用后请对照实际包装核对再评分：',
              style: TextStyle(fontSize: 11.5, color: kTextSec),
            ),
            const SizedBox(height: 8),
            ..._matches.map((item) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: kDivider.withValues(alpha: 0.9)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.nameZh ?? '参考食品',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: kTextPri,
                                ),
                              ),
                            ),
                            if (item.brand != null &&
                                item.brand!.trim().isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: kPrimary.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  item.brand!,
                                  style: const TextStyle(
                                      fontSize: 10.5, color: kPrimary),
                                ),
                              ),
                          ],
                        ),
                        if (item.ingredientsText != null &&
                            item.ingredientsText!.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            '配料：${item.ingredientsText!}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11.5, color: kTextSec, height: 1.35),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: () => _applyReference(item),
                            icon: const Icon(Icons.edit_note, size: 16),
                            label: const Text('引用参考配方'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )),
          ] else if (_hasSearched && !_searching) ...[
            const SizedBox(height: 10),
            const Text(
              '未在本地配方库找到相似品名，建议直接拍照识别包装配料表。',
              style: TextStyle(fontSize: 12, color: kTextSec),
            ),
          ],
        ],
      ),
    );
  }
}
