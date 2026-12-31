import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../core/util/checksum.dart';
import '../domain/entity/nutrition_facts.dart';
import 'remote/off_provider.dart';

/// 端上轻量存储：条码缓存（30天TTL） + 自建永久条码库（众包回流沉淀） + 未收录配料
/// （与 scan_history 同文件不同连接，单用户场景下无并发问题）
class LocalStore {
  LocalStore._(this.db) {
    db.execute('PRAGMA busy_timeout = 3000;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS product_cache (
        barcode TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        fetched_at INTEGER NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS custom_product (
        barcode TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS unknown_ingredient (
        raw_text TEXT PRIMARY KEY,
        hit_count INTEGER NOT NULL DEFAULT 1,
        last_seen INTEGER NOT NULL
      )
    ''');
  }

  factory LocalStore.inMemory() => LocalStore._(sqlite3.openInMemory());

  final Database db;

  static const _ttlDays = 30;
  static LocalStore? _instance;

  static Future<LocalStore> open() async {
    if (_instance != null) return _instance!;
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'fangxinyong_app.db'));
    _instance = LocalStore._(sqlite3.open(file.path));
    return _instance!;
  }

  // ---------- 自建永久条码库（用户拍照/录入沉淀，永不过期，不随历史/缓存清空丢失） ----------
  ProductLookup? getCustomProduct(String barcode) {
    final clean = barcode.trim();
    if (clean.isEmpty) return null;
    final rows = db.select(
      'SELECT payload FROM custom_product WHERE barcode=?',
      [clean],
    );
    if (rows.isEmpty) return null;
    try {
      return ProductLookup.fromJson(
        jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  void saveCustomProduct(ProductLookup lookup) {
    final validCode = BarcodeChecksum.toProductCode(lookup.barcode);
    if (validCode == null || !lookup.hasIngredients) return;
    final saved = ProductLookup(
      barcode: validCode,
      nameZh: lookup.nameZh,
      brand: lookup.brand,
      quantity: lookup.quantity,
      imageUrl: lookup.imageUrl,
      ingredientsText: lookup.ingredientsText?.trim(),
      nutrition: lookup.nutrition,
      allergens: lookup.allergens,
      novaGroup: lookup.novaGroup,
      categoryHint: lookup.categoryHint,
      source: lookup.source == 'OFF' ? 'local_custom' : lookup.source,
    );
    db.execute(
      'INSERT OR REPLACE INTO custom_product (barcode, payload, updated_at) VALUES (?,?,?)',
      [validCode, jsonEncode(saved.toJson()), DateTime.now().millisecondsSinceEpoch],
    );
  }

  List<ProductLookup> listCustomProducts({int limit = 500}) {
    final rows = db.select(
      'SELECT payload FROM custom_product ORDER BY updated_at DESC LIMIT ?',
      [limit],
    );
    final out = <ProductLookup>[];
    for (final r in rows) {
      try {
        final item = ProductLookup.fromJson(
          jsonDecode(r['payload'] as String) as Map<String, dynamic>,
        );
        if (item != null && item.barcode.isNotEmpty) out.add(item);
      } catch (_) {}
    }
    return out;
  }

  int get customProductCount =>
      (db.select('SELECT COUNT(*) AS c FROM custom_product').first['c'] as num)
          .toInt();

  void deleteCustomProduct(String barcode) {
    db.execute('DELETE FROM custom_product WHERE barcode=?', [barcode.trim()]);
  }

  /// 导出众包/分享 JSON 包（可发给亲友导入，或保存备份）
  String exportCustomProductsJson({int limit = 2000}) {
    final items = listCustomProducts(limit: limit);
    return const JsonEncoder.withIndent('  ').convert({
      'schema': 'foodguard_crowd_pack_v1',
      'exportedAt': DateTime.now().millisecondsSinceEpoch,
      'count': items.length,
      'products': items.map((e) => e.toJson()).toList(),
    });
  }

  /// 导出兼容 ETL 知识库构建器（etl/build_knowledge_db.py）的 CSV（可直接丢进 data/raw/kb/seed_products_crowd.csv 重建）
  String exportCustomProductsCsv({int limit = 2000}) {
    final items = listCustomProducts(limit: limit);
    final buf = StringBuffer();
    buf.writeln(
      'barcode,name_zh,brand,category_code,ingredients_text,nutrition_json,nova_group,source',
    );
    String csvCell(String? v) {
      final s = (v ?? '').replaceAll('\r\n', ' ').replaceAll('\n', ' ').trim();
      if (s.contains(',') || s.contains('"')) {
        return '"${s.replaceAll('"', '""')}"';
      }
      return s;
    }

    for (final item in items) {
      final nutStr = item.nutrition != null && !item.nutrition!.isEmpty
          ? jsonEncode(item.nutrition!.toJson())
          : '';
      buf.writeln([
        csvCell(item.barcode),
        csvCell(item.nameZh ?? '未命名商品'),
        csvCell(item.brand),
        csvCell(item.categoryHint),
        csvCell(item.ingredientsText),
        csvCell(nutStr),
        csvCell((item.novaGroup ?? 4).toString()),
        csvCell('CROWD_LOCAL'),
      ].join(','));
    }
    return buf.toString();
  }

  /// 导入众包分享包（支持 JSON 包、JSON 数组，或标准 ETL CSV），仅接收校验位合法且含配料的商品。
  /// 默认不覆盖本机已存在的用户自建条码（`overwriteExisting = false`）。
  ({int imported, int skipped}) importCrowdPack(
    String rawContent, {
    bool overwriteExisting = false,
  }) {
    final content = rawContent.trim();
    if (content.isEmpty) return (imported: 0, skipped: 0);

    var imported = 0;
    var skipped = 0;

    if (content.startsWith('{') || content.startsWith('[')) {
      try {
        final decoded = jsonDecode(content);
        List<dynamic> list;
        if (decoded is Map<String, dynamic> && decoded['products'] is List) {
          list = decoded['products'] as List;
        } else if (decoded is List) {
          list = decoded;
        } else if (decoded is Map<String, dynamic> && decoded['barcode'] != null) {
          list = [decoded];
        } else {
          return (imported: 0, skipped: 1);
        }

        for (final entry in list) {
          if (entry is! Map) {
            skipped++;
            continue;
          }
          final item = ProductLookup.fromJson(Map<String, dynamic>.from(entry));
          final validCode = item == null
              ? null
              : BarcodeChecksum.toProductCode(item.barcode);
          if (validCode == null || !item!.hasIngredients) {
            skipped++;
            continue;
          }
          if (!overwriteExisting && getCustomProduct(validCode) != null) {
            skipped++;
            continue;
          }
          saveCustomProduct(
            ProductLookup(
              barcode: validCode,
              nameZh: item.nameZh,
              brand: item.brand,
              quantity: item.quantity,
              imageUrl: item.imageUrl,
              ingredientsText: item.ingredientsText,
              nutrition: item.nutrition,
              allergens: item.allergens,
              novaGroup: item.novaGroup,
              categoryHint: item.categoryHint,
              source: 'crowd_import',
            ),
          );
          imported++;
        }
        return (imported: imported, skipped: skipped);
      } catch (_) {
        return (imported: 0, skipped: 1);
      }
    }

    // CSV 导入支持
    final rows = _parseCsv(content);
    if (rows.length < 2) return (imported: 0, skipped: rows.isEmpty ? 0 : 1);
    final header = rows.first.map((e) => e.trim().toLowerCase()).toList();
    int idx(String name) => header.indexOf(name);
    final iBarcode = idx('barcode');
    final iName = idx('name_zh');
    final iBrand = idx('brand');
    final iCat = idx('category_code');
    final iIng = idx('ingredients_text');
    final iNut = idx('nutrition_json');
    final iNova = idx('nova_group');
    if (iBarcode == -1 || iIng == -1) {
      return (imported: 0, skipped: rows.length - 1);
    }

    for (var r = 1; r < rows.length; r++) {
      final row = rows[r];
      String cell(int col) => (col >= 0 && col < row.length) ? row[col].trim() : '';
      final validCode = BarcodeChecksum.toProductCode(cell(iBarcode));
      final ing = cell(iIng);
      if (validCode == null || ing.isEmpty) {
        skipped++;
        continue;
      }
      if (!overwriteExisting && getCustomProduct(validCode) != null) {
        skipped++;
        continue;
      }
      NutritionFacts? nut;
      final nutRaw = cell(iNut);
      if (nutRaw.isNotEmpty) {
        try {
          final m = jsonDecode(nutRaw);
          if (m is Map) nut = NutritionFacts.fromJson(Map<String, dynamic>.from(m));
        } catch (_) {}
      }
      saveCustomProduct(
        ProductLookup(
          barcode: validCode,
          nameZh: cell(iName).isEmpty ? null : cell(iName),
          brand: cell(iBrand).isEmpty ? null : cell(iBrand),
          categoryHint: cell(iCat).isEmpty ? null : cell(iCat),
          ingredientsText: ing,
          nutrition: nut,
          novaGroup: int.tryParse(cell(iNova)),
          source: 'crowd_import',
        ),
      );
      imported++;
    }
    return (imported: imported, skipped: skipped);
  }

  static List<List<String>> _parseCsv(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          row.add(cell.toString());
          cell.clear();
        } else if (ch == '\r') {
          continue;
        } else if (ch == '\n') {
          row.add(cell.toString());
          if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
          row = <String>[];
          cell.clear();
        } else {
          cell.write(ch);
        }
      }
    }
    row.add(cell.toString());
    if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
    return rows;
  }

  // ---------- 条码缓存 ----------
  ProductLookup? getCached(String barcode, {int ttlDays = _ttlDays}) {
    final rows = db.select(
        'SELECT payload, fetched_at FROM product_cache WHERE barcode=?',
        [barcode]);
    if (rows.isEmpty) return null;
    final fetched = (rows.first['fetched_at'] as num).toInt();
    final ageMs = DateTime.now().millisecondsSinceEpoch - fetched;
    if (ageMs < 0 || ageMs > ttlDays * 86400000) return null;
    try {
      return ProductLookup.fromJson(
          jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  void putCache(ProductLookup lookup) {
    db.execute(
      'INSERT OR REPLACE INTO product_cache (barcode, payload, fetched_at) VALUES (?,?,?)',
      [
        lookup.barcode,
        jsonEncode(lookup.toJson()),
        DateTime.now().millisecondsSinceEpoch
      ],
    );
  }

  void clearCache() => db.execute('DELETE FROM product_cache');

  // ---------- 未收录配料 ----------
  void addUnknown(String rawText) {
    final t = rawText.trim();
    if (t.isEmpty || t.length > 60) return;
    db.execute(
      'INSERT INTO unknown_ingredient (raw_text, hit_count, last_seen) VALUES (?,1,?) '
      'ON CONFLICT(raw_text) DO UPDATE SET hit_count=hit_count+1, last_seen=excluded.last_seen',
      [t, DateTime.now().millisecondsSinceEpoch],
    );
  }

  List<(String, int)> listUnknown({int limit = 500}) {
    final rows = db.select(
      'SELECT raw_text, hit_count FROM unknown_ingredient ORDER BY hit_count DESC, last_seen DESC LIMIT ?',
      [limit],
    );
    return rows
        .map((r) => (r['raw_text'].toString(), (r['hit_count'] as num).toInt()))
        .toList();
  }

  int get unknownCount =>
      (db.select('SELECT COUNT(*) AS c FROM unknown_ingredient').first['c']
              as num)
          .toInt();

  void clearUnknown() => db.execute('DELETE FROM unknown_ingredient');

  void close() {
    if (identical(_instance, this)) _instance = null;
    db.close();
  }
}
