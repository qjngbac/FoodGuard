/// 条形码校验位算法（docs/08 §3.3，T-311）
class BarcodeChecksum {
  /// 校验 EAN-13 条形码（13 位数字）
  static bool isValidEan13(String code) {
    if (!RegExp(r'^\d{13}$').hasMatch(code)) return false;
    final digits = code.split('').map(int.parse).toList();
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      sum += digits[i] * (i.isEven ? 1 : 3);
    }
    final check = (10 - (sum % 10)) % 10;
    return digits[12] == check;
  }

  /// 校验 EAN-8 条形码（8 位数字）
  static bool isValidEan8(String code) {
    if (!RegExp(r'^\d{8}$').hasMatch(code)) return false;
    final digits = code.split('').map(int.parse).toList();
    var sum = 0;
    for (var i = 0; i < 7; i++) {
      sum += digits[i] * (i.isEven ? 3 : 1);
    }
    final check = (10 - (sum % 10)) % 10;
    return digits[7] == check;
  }

  /// 校验 UPC-A 条形码（12 位数字）
  static bool isValidUpcA(String code) {
    if (!RegExp(r'^\d{12}$').hasMatch(code)) return false;
    final digits = code.split('').map(int.parse).toList();
    var sum = 0;
    for (var i = 0; i < 11; i++) {
      sum += digits[i] * (i.isEven ? 3 : 1);
    }
    final check = (10 - (sum % 10)) % 10;
    return digits[11] == check;
  }

  static bool isValidUpcE(String code) => _upcEToUpcA(code.trim()) != null;

  static String? _upcEToUpcA(String code) {
    if (!RegExp(r'^\d{8}$').hasMatch(code)) return null;
    final numberSystem = code[0];
    if (numberSystem != '0' && numberSystem != '1') return null;

    final digits = code.substring(1, 7);
    final last = digits[5];
    final body = switch (last) {
      '0' || '1' || '2' =>
        '$numberSystem${digits.substring(0, 2)}${last}0000${digits.substring(2, 5)}',
      '3' => '$numberSystem${digits.substring(0, 3)}00000${digits.substring(3, 5)}',
      '4' => '$numberSystem${digits.substring(0, 4)}00000${digits[4]}',
      _ => '$numberSystem${digits}0000$last',
    };
    final upcA = '$body${code[7]}';
    return isValidUpcA(upcA) ? upcA : null;
  }

  /// 综合校验条码格式与校验位（支持 EAN-13 / EAN-8 / UPC-A）
  static bool isValid(String code) {
    final t = code.trim();
    if (t.length == 13) return isValidEan13(t);
    if (t.length == 8) return isValidEan8(t) || isValidUpcE(t);
    if (t.length == 12) return isValidUpcA(t);
    // 其它长度（如 CODE-128 工业码）只要是纯字符且长度合理即可
    return t.length >= 4 && t.length <= 30;
  }

  /// 把扫描/手输得到的商品码统一成 13 位商品码；校验位不合法或不是食品码时返回 null。
  /// UPC-A(12) 前置补 0 即为 EAN-13；EAN-8 保持原样（种子库均为 13 位，不做臆造扩展）。
  static String? toProductCode(String raw, {bool upcE = false}) {
    final t = raw.trim();
    if (t.length == 13 && isValidEan13(t)) return t;
    if (t.length == 12 && isValidUpcA(t)) return '0$t';
    if (t.length == 8) {
      if (!upcE && isValidEan8(t)) return t;
      final upcA = _upcEToUpcA(t);
      if (upcA != null) return '0$upcA';
    }
    return null;
  }

  /// 将 14 位 GTIN-14（首位为 0 的单品包装码）规范化为 13 位 EAN-13
  static String? _gtin14Or13ToProductCode(String digits) {
    final d = digits.trim();
    if (d.length == 14 && d.startsWith('0')) {
      return toProductCode(d.substring(1));
    }
    return toProductCode(d);
  }

  /// 从食品包装二维码 / DataMatrix / GS1 Digital Link / 追溯码文本中提取合法商品条码。
  /// 支持：
  /// 1. 纯商品条码文本（EAN-13 / UPC-A / EAN-8）
  /// 2. GS1 Digital Link URL（如 `https://id.gs1.org/01/06921168593605/...`）
  /// 3. GS1 应用标识符 AI(01)（如 `(01)06921168593605(10)202601` 或 `0106921168593605...`）
  /// 4. 追溯/商品链接参数（如 `?barcode=6921168593605` / `gtin=06921168593605`）
  /// 5. 文本中独立的 13 位合法 EAN-13（优先 `69` 开头中国商品码）
  static String? extractProductCodeFromQr(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;

    // 1. 纯条码直接命中
    final direct = toProductCode(t);
    if (direct != null) return direct;

    // 2. GS1 Digital Link 路径：.../01/<13或14位GTIN>
    final gs1UrlMatch = RegExp(r'/01/(\d{13,14})(?:[/?#]|$)').firstMatch(t);
    if (gs1UrlMatch != null) {
      final code = _gtin14Or13ToProductCode(gs1UrlMatch.group(1)!);
      if (code != null) return code;
    }

    // 3. GS1 AI (01) 括号格式或紧凑格式
    final gs1ParenMatch = RegExp(r'\(01\)\s*(\d{13,14})').firstMatch(t);
    if (gs1ParenMatch != null) {
      final code = _gtin14Or13ToProductCode(gs1ParenMatch.group(1)!);
      if (code != null) return code;
    }
    // 紧凑 GS1（允许前导 FNC1 / ]d2 / ]Q3 控制符）
    final compact = t.replaceFirst(RegExp(r'^(\][dDQqCc][0-9]|\x1d)+'), '');
    final gs1CompactMatch = RegExp(r'^01(\d{14})(?:$|[^\d]|\d{2,})').firstMatch(compact);
    if (gs1CompactMatch != null) {
      final code = _gtin14Or13ToProductCode(gs1CompactMatch.group(1)!);
      if (code != null) return code;
    }

    // 4. URL 查询参数中的条码字段
    final queryMatch = RegExp(
      r'(?:^|[?&#])(?:barcode|gtin|ean|ean13|upc|code|goodscode|productcode)=(0?\d{12,13})(?:[&#]|$)',
      caseSensitive: false,
    ).firstMatch(t);
    if (queryMatch != null) {
      final code = _gtin14Or13ToProductCode(queryMatch.group(1)!);
      if (code != null) return code;
    }

    // 5. 文本中独立的 14 位 (0+EAN13) 或 13 位 EAN-13（优先 69 开头中国码）
    String? firstValid;
    for (final m in RegExp(r'(?<!\d)(0?\d{13})(?!\d)').allMatches(t)) {
      final candidate = _gtin14Or13ToProductCode(m.group(1)!);
      if (candidate == null) continue;
      if (candidate.startsWith('69')) return candidate;
      firstValid ??= candidate;
    }
    return firstValid;
  }

  /// 判断二维码文本是否像网页/公众号/营销活动链接（用于给出更友好的用户提示）
  static bool isLikelyWebOrMarketingQr(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('weixin://') ||
        lower.startsWith('alipays://') ||
        lower.startsWith('www.') ||
        lower.contains('://');
  }
}
