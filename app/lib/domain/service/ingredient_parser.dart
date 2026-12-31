import '../../core/util/text_normalizer.dart';
import '../data/scoring_constants.dart';

/// 解析出的原始配料项（尚未匹配知识库）
class ParsedItem {
  ParsedItem({
    required this.order,
    required this.rawText,
    this.depth = 0,
    this.parentOrder,
    this.percent,
  });

  final int order;
  final String rawText;
  final int depth;
  final int? parentOrder;
  final double? percent;

  String get normalized => TextNormalizer.normalizeKey(rawText);
}

/// 配料表解析器（纯 Dart，不依赖 IO）
/// 见 docs/06
class IngredientParser {
  IngredientParser({this.maxDepth = 3, this.dictionary});

  final int maxDepth;
  final Set<String>? dictionary;

  /// 解析配料表文本
  List<ParsedItem> parse(String rawText) {
    final text = TextNormalizer.fixOcrTypos(rawText);
    final body = TextNormalizer.extractIngredientsBody(text);
    if (body.trim().isEmpty) return const [];

    final items = <ParsedItem>[];
    final top = _splitTopLevelSeparator(body);
    if (top.length > 1) {
      _parseStrategyA(top, items);
    } else {
      // 分隔符缺失（OCR 常见）时，先按括号切段，段内用已知词典或最长正向匹配
      final segments = _splitTopLevelByBracket(body);
      var order = 0;
      for (final seg in segments) {
        final segItems = _expandBrackets(seg, 0);
        for (final it in segItems) {
          final hasBracket = it.contains('(') || it.contains('（');
          final words = (dictionary != null &&
                  dictionary!.isNotEmpty &&
                  !_isSeparatorPresent(it) &&
                  !hasBracket)
              ? _splitByKnownWords(it, dictionary!)
              : [it];
          for (final w in words) {
            items.add(ParsedItem(
              order: ++order,
              rawText: w,
              depth: 0,
              percent: TextNormalizer.extractPercent(w),
            ));
          }
        }
      }
    }
    return items;
  }

  static bool _isSeparatorPresent(String s) =>
      RegExp(r'[、,，;；。•·●・]').hasMatch(s);

  /// 括号感知的顶层切分：只切括号外的分隔符，并对 "面饼：" / "酱包：" 等分包头只剥前缀
  List<String> _splitTopLevelSeparator(String text) {
    final chunks = <String>[];
    final buf = StringBuffer();
    var depth = 0;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '（' || ch == '(' || ch == '【' || ch == '[') {
        depth++;
      } else if (ch == '）' || ch == ')' || ch == '】' || ch == ']') {
        if (depth > 0) depth--;
      } else if (depth == 0 && _isNonColonSeparator(ch)) {
        final piece = buf.toString().trim();
        if (piece.isNotEmpty) {
          chunks.add(piece);
          buf.clear();
        }
        continue;
      }
      buf.write(ch);
    }
    final tail = buf.toString().trim();
    if (tail.isNotEmpty) chunks.add(tail);

    final out = <String>[];
    for (final c in chunks) {
      out.addAll(_splitColonSafely(c));
    }
    return out;
  }

  /// 对冒号分段做智能识别：若冒号前是 "面饼 / 酱包 / 食品添加剂" 等引导头，只保留冒号后的配料；否则再按冒号拆分
  List<String> _splitColonSafely(String chunk) {
    final colonIdx = _topLevelColonIndex(chunk);
    if (colonIdx == -1) return [chunk];
    final prefix = chunk.substring(0, colonIdx).trim();
    final rest = chunk.substring(colonIdx + 1).trim();
    if (_isPureContainerHeader(prefix) || _isSubPackHeader(prefix)) {
      return rest.isEmpty ? const [] : _splitColonSafely(rest);
    }
    final parts = <String>[];
    if (prefix.isNotEmpty) parts.add(prefix);
    if (rest.isNotEmpty) parts.addAll(_splitColonSafely(rest));
    return parts;
  }

  static int _topLevelColonIndex(String s) {
    var depth = 0;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == '（' || ch == '(' || ch == '【' || ch == '[') {
        depth++;
      } else if (ch == '）' || ch == ')' || ch == '】' || ch == ']') {
        if (depth > 0) depth--;
      } else if (depth == 0 && (ch == ':' || ch == '：')) {
        return i;
      }
    }
    return -1;
  }

  static bool _isNonColonSeparator(String ch) => '、,，;；/|＋+&。•·●・'.contains(ch);

  /// 策略 A：按分隔符切分 + 括号展开
  void _parseStrategyA(List<String> top, List<ParsedItem> out) {
    var order = 0;

    void handle(String raw, {int depth = 0, int? forcedOrder}) {
      final text = raw.trim();
      if (text.isEmpty) return;
      if (_isPureContainerHeader(text) ||
          _isSubPackHeader(text) ||
          _isTopLevelNoise(text)) {
        return;
      }
      final myOrder = forcedOrder ?? ++order;
      final percent = TextNormalizer.extractPercent(text);
      final bracket = _matchBracket(text) ?? _matchUnclosedBracket(text);

      if (bracket == null || depth >= maxDepth) {
        // 若 OCR 局部漏掉顿号导致多个配料粘连成一个长段（>=8 字且自身非已知词），用词典二次切分
        if (bracket == null &&
            text.length >= 8 &&
            dictionary != null &&
            dictionary!.isNotEmpty &&
            !dictionary!.contains(TextNormalizer.normalizeKey(text))) {
          final splitWords = _splitByKnownWords(text, dictionary!);
          if (splitWords.length > 1) {
            for (final w in splitWords) {
              final cleanW = w.trim();
              if (cleanW.isEmpty || _isTopLevelNoise(cleanW)) continue;
              out.add(ParsedItem(
                order: forcedOrder ?? ++order,
                rawText: cleanW,
                depth: depth,
                parentOrder: forcedOrder,
                percent: TextNormalizer.extractPercent(cleanW),
              ));
            }
            return;
          }
        }
        out.add(ParsedItem(
          order: myOrder,
          rawText: text,
          depth: depth,
          parentOrder: forcedOrder,
          percent: percent,
        ));
        return;
      }

      final head = text.substring(0, bracket.start).trim();
      final inner = text.substring(bracket.innerStart, bracket.innerEnd).trim();
      final suffix = _stripLeadPunct(text.substring(bracket.end + 1));
      final isFuncClassHeader = inner.isNotEmpty &&
          _isFunctionClassContainerHeader(head);
      final isHeader = _isPureContainerHeader(head) ||
          _isSubPackHeader(head) ||
          isFuncClassHeader;
      final isContainer = isHeader || _isContainer(head);

      // 名称内嵌别名/化学式/拉丁学名（山梨(糖)醇、维生素E(dl-α-醋酸生育酚)）：
      // 括号两侧仍是同一个词，绝不可拆碎。
      if (!isContainer &&
          suffix.isNotEmpty &&
          !_hasListSeparator(inner) &&
          !_hasListSeparator(suffix)) {
        out.add(ParsedItem(
          order: myOrder,
          rawText: text,
          depth: depth,
          parentOrder: forcedOrder,
          percent: percent,
        ));
        return;
      }

      if (head.isNotEmpty && !isHeader) {
        out.add(ParsedItem(
          order: myOrder,
          rawText: head,
          depth: depth,
          parentOrder: forcedOrder,
          percent: percent,
        ));
      }

      if (inner.isNotEmpty) {
        for (final sub in _splitTopLevelSeparator(inner)) {
          final s = sub.trim();
          if (s.isEmpty || _isAnnotation(s)) continue;
          handle(s, depth: isContainer ? depth : depth + 1, forcedOrder: isContainer ? null : myOrder);
        }
      }

      if (suffix.isNotEmpty) {
        for (final s in _splitTopLevelSeparator(suffix)) {
          final t = _stripLeadPunct(s);
          if (t.isEmpty) continue;
          handle(t, depth: depth);
        }
      }
    }

    for (final raw in top) {
      handle(raw);
    }
  }

  static final RegExp _leadPunct = RegExp(r'^[\s:：,，、;；。+＋]+');

  static String _stripLeadPunct(String s) => s.replaceAll(_leadPunct, '').trim();

  static bool _hasListSeparator(String s) => RegExp(r'[、,，;；:：/|&]').hasMatch(s);

  /// 策略 B：括号递归展开（无分隔符场景，如 OCR 丢顿号）
  List<String> _expandBrackets(String segment, int depth) {
    if (depth >= maxDepth) return [segment.trim()];
    final bracket = _matchBracket(segment) ?? _matchUnclosedBracket(segment);
    if (bracket == null) return [segment.trim()];

    final head = segment.substring(0, bracket.start).trim();
    final inner = segment.substring(bracket.innerStart, bracket.innerEnd).trim();
    final tail = segment.substring(bracket.end + 1).trim();

    final isHeader = _isPureContainerHeader(head) ||
        _isSubPackHeader(head) ||
        (inner.isNotEmpty && _isFunctionClassContainerHeader(head));
    final isContainer = isHeader || _isContainer(head);

    // P0-3: 复用策略 A 的名称内嵌括号守卫，避免把 "山梨(糖)醇" 拆碎为 "山梨 / 糖 / 醇"，
    // 以及避免把 "维生素E(dl-α-醋酸生育酚)" 这类带化学异构体/拉丁别名的单个配料拆成两项。
    final isEmbeddedShort = tail.isNotEmpty &&
        !_hasListSeparator(tail) &&
        inner.length <= 4 &&
        tail.length <= 4;
    final isChemicalAlias = head.isNotEmpty &&
        tail.isEmpty &&
        RegExp(r'(?:^|[\s(（])(?:dl|d|l|α|β|γ|cis|trans)[-－]', caseSensitive: false)
            .hasMatch(inner);
    if (!isContainer && !_hasListSeparator(inner) && (isEmbeddedShort || isChemicalAlias)) {
      return [segment.trim()];
    }

    final results = <String>[];
    if (head.isNotEmpty && !isHeader) results.add(head);

    if (inner.isNotEmpty && !_isAnnotation(inner)) {
      if (_isContainer(head) || _isFunctionClassContainerHeader(head)) {
        for (final w in _splitByKnownWords(inner, dictionary ?? const <String>{})) {
          results.addAll(_expandBrackets(w, depth + 1));
        }
      } else {
        for (final s in _splitTopLevelSeparator(inner)) {
          if (_isAnnotation(s)) continue;
          results.addAll(_expandBrackets(s, depth + 1));
        }
      }
    }

    if (tail.isNotEmpty) results.addAll(_expandBrackets(tail, depth));
    return results.where((e) => e.isNotEmpty).toList();
  }

  /// 顶层非配料噪声（纯数字/克重/百分比/杀菌工艺标注，保留功能类别名和 TBHQ / CI 14700 等缩写代码）
  bool _isTopLevelNoise(String s) {
    final t = s.trim();
    if (t.isEmpty) return true;
    if (RegExp(
      r'^(?:不低于|不少于|平均|约|共|净含量|添加量)?\s*[≥≤><]?\s*\d+(?:\.\d+)?\s*(?:克|g|毫克|mg|微克|µg|μg|毫升|ml|l|升|%|％)?\s*(?:以上|以下|以内|左右)?$',
      caseSensitive: false,
    ).hasMatch(t)) {
      return true;
    }
    if (RegExp(r'^(?:添加量|净含量|含量|食品名称)$').hasMatch(t)) return true;
    if (RegExp(r'^(?:高温熟化|超高温煮沸|巴氏杀菌|超高温瞬时灭菌|高温灭菌)$').hasMatch(t)) {
      return true;
    }
    return false;
  }

  /// 括号里是"注解"而非独立配料：如"（45%）"、"（不低于8%）"、"（2.5克）"、"（含苯丙氨酸）"、"（甜味剂）"、拉丁学名
  bool _isAnnotation(String s) {
    final t = s.trim();
    if (t.isEmpty) return true;
    if (dictionary != null && dictionary!.contains(TextNormalizer.normalizeKey(t))) {
      return false;
    }
    if (_isTopLevelNoise(t)) return true;
    if (RegExp(r'^含.{0,10}$').hasMatch(t)) return true;
    if (RegExp(r'^(?:甜味剂|着色剂|食用色素|防腐剂|增稠剂|乳化剂|酸度调节剂|抗氧化剂|膨松剂|膨胀剂|水分保持剂|稳定剂|抗结剂|消泡剂|被膜剂|营养强化剂|保湿剂|调味剂|品质改良剂|食品用香料|食用香料|香精|香料)$').hasMatch(t)) return true;
    // 多词英文/拉丁学名注解（如 PRUNUS PERSICA, STEVIOL GLYCOSIDES），避免误杀 TBHQ / BHA / CI 14700 / E102 等短代码
    if (RegExp(r'^(?!(?:CI|INS|E)\s*\d+$)[a-zA-Z][a-zA-Z\-_\.]*(?:\s+[a-zA-Z\-_\.,()&]+)+$', caseSensitive: false).hasMatch(t) &&
        t.length >= 6) {
      return true;
    }
    return false;
  }

  /// 对 OCR 漏掉标点的配料文本，基于本地词典自动补全顿号分隔符（保留括号注解如“(含苯丙氨酸)”不拆散）
  static String insertMissingSeparators(String text, Set<String> dict) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || dict.isEmpty) return trimmed;

    // 1. 构建长度 >= 2 的小写词典桶（避免单字误切）
    final buckets = <int, Set<String>>{};
    for (final raw in dict) {
      final w = raw.trim().toLowerCase();
      if (w.length < 2) continue;
      buckets.putIfAbsent(w.length, () => <String>{}).add(w);
    }
    if (buckets.isEmpty) return trimmed;
    final lens = buckets.keys.toList()..sort((a, b) => b.compareTo(a));

    bool isSep(String ch) => '、,，;；/|＋+&。•·●・'.contains(ch);

    // 2. 先在闭合括号后紧跟非分隔符字符的位置（如 "阿斯巴甜(含苯丙氨酸)羧甲基纤维素钠"）切出边界
    final bracketSpaced = StringBuffer();
    var depth = 0;
    for (var i = 0; i < trimmed.length; i++) {
      final ch = trimmed[i];
      bracketSpaced.write(ch);
      if (ch == '（' || ch == '(' || ch == '【' || ch == '[') {
        depth++;
      } else if (ch == '）' || ch == ')' || ch == '】' || ch == ']') {
        if (depth > 0) depth--;
        if (depth == 0 && i + 1 < trimmed.length) {
          final next = trimmed[i + 1];
          if (!isSep(next) &&
              next != ' ' &&
              next != ':' &&
              next != '：' &&
              next != ')' &&
              next != '）' &&
              next != ']' &&
              next != '】') {
            bracketSpaced.write('、');
          }
        }
      }
    }

    // 3. 逐段处理：保留原有分隔符，仅对不含括号、无分隔符且长度 >= 6 的粘连长段做最长正向词典切分
    final s = bracketSpaced.toString();
    final result = StringBuffer();
    var segStart = 0;
    depth = 0;

    String splitPlainRun(String run) {
      final trimmedRun = run.trim();
      if (trimmedRun.length < 5 ||
          trimmedRun.contains(':') ||
          trimmedRun.contains('：')) {
        return run;
      }
      final lowerRun = trimmedRun.toLowerCase();
      if (buckets[lowerRun.length]?.contains(lowerRun) == true) {
        return run;
      }

      final tokens = <String>[];
      var i = 0;
      var buf = '';
      var dictHits = 0;
      while (i < trimmedRun.length) {
        String? hit;
        for (final len in lens) {
          if (i + len > trimmedRun.length) continue;
          final candLower = lowerRun.substring(i, i + len);
          if (buckets[len]!.contains(candLower)) {
            hit = trimmedRun.substring(i, i + len);
            break;
          }
        }
        if (hit != null) {
          if (buf.trim().isNotEmpty) {
            tokens.add(buf.trim());
            buf = '';
          }
          tokens.add(hit);
          dictHits++;
          i += hit.length;
        } else {
          buf += trimmedRun[i];
          i++;
        }
      }
      if (buf.trim().isNotEmpty) tokens.add(buf.trim());

      if (tokens.length >= 2 && dictHits >= 1) {
        return tokens.join('、');
      }
      return run;
    }

    void flushSegment(int start, int end) {
      if (end <= start) return;
      final seg = s.substring(start, end);
      final trimmedSeg = seg.trim();
      if (trimmedSeg.length < 5 ||
          trimmedSeg.contains(':') ||
          trimmedSeg.contains('：')) {
        result.write(seg);
        return;
      }

      final openIdx = trimmedSeg.indexOf(RegExp(r'[（(]'));
      if (openIdx >= 0) {
        // 括号前若有粘连（如 "磷脂阿斯巴甜(含苯丙氨酸)"），只对括号前的纯文本补顿号，括号注释紧贴末尾配料保留
        final prefix = trimmedSeg.substring(0, openIdx);
        final suffix = trimmedSeg.substring(openIdx);
        if (prefix.length >= 5) {
          result.write(splitPlainRun(prefix));
          result.write(suffix);
        } else {
          result.write(seg);
        }
        return;
      }

      result.write(splitPlainRun(seg));
    }

    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == '（' || ch == '(' || ch == '【' || ch == '[') {
        depth++;
      } else if (ch == '）' || ch == ')' || ch == '】' || ch == ']') {
        if (depth > 0) depth--;
      } else if (depth == 0 && isSep(ch)) {
        flushSegment(segStart, i);
        result.write(ch);
        segStart = i + 1;
      }
    }
    flushSegment(segStart, s.length);
    return result.toString();
  }

  /// 用已知词典切分无分隔符文本（最长正向匹配 + 长度分桶）
  List<String> _splitByKnownWords(String text, Set<String> dict) {
    if (dict.isEmpty) {
      // 无词典时退化为按 2–6 字的启发式切分（保守）：直接返回整段
      return text.isEmpty ? const [] : [text];
    }
    final buckets = <int, List<String>>{};
    for (final w in dict) {
      buckets.putIfAbsent(w.length, () => <String>[]).add(w);
    }
    final lens = buckets.keys.toList()..sort((a, b) => b.compareTo(a));
    final out = <String>[];
    var i = 0;
    var buf = '';
    while (i < text.length) {
      String? hit;
      for (final len in lens) {
        if (i + len > text.length) continue;
        final cand = text.substring(i, i + len);
        if (buckets[len]!.contains(cand)) {
          hit = cand;
          break;
        }
      }
      if (hit != null) {
        if (buf.isNotEmpty) {
          out.add(buf);
          buf = '';
        }
        out.add(hit);
        i += hit.length;
      } else {
        buf += text[i];
        i++;
      }
    }
    if (buf.isNotEmpty) out.add(buf);
    return out;
  }

  /// 是否为"容器型"引导词（括号内内容提升为顶层）
  bool _isContainer(String parentName) {
    if (parentName.isEmpty) return false;
    for (final p in kContainerPrefixes) {
      if (parentName.startsWith(p)) return true;
    }
    return false;
  }

  /// 是否为纯容器级引导名（仅用于引导括号内或冒号后添加剂，自身不属于独立配料）
  bool _isPureContainerHeader(String name) {
    final clean = name.replaceAll(RegExp(r'[:：\s]'), '');
    return clean == '食品添加剂' ||
        clean.startsWith('复配食品添加剂') ||
        clean.startsWith('复配') ||
        clean == '食品工业用加工助剂' ||
        clean == '主要原料' ||
        clean == '配料' ||
        clean == '原料' ||
        clean == '辅料' ||
        clean == '调料';
  }

  /// 是否为功能类别括号头（仅当后面紧跟具体成分括号时作为容器头跳过，无括号单写时保留以供 classOnly 扣分）
  bool _isFunctionClassContainerHeader(String name) {
    final clean = TextNormalizer.normalizeKey(name);
    if (clean.isEmpty) return false;
    if (clean == '食用香精' || clean == '食用香料' || clean == '香精' || clean == '香料') {
      return false;
    }
    return kFunctionClassOnlyNames.contains(clean);
  }

  /// 是否为方便面/即食食品的分包名称或非食用的结构标签（如 "面饼"、"酱包"、"油包平均1.3克"、"菜肴包"、"发热包"）
  bool _isSubPackHeader(String name) {
    final clean = name
        .replaceAll(RegExp(r'[:：\s]'), '')
        .replaceFirst(RegExp(r'(?:平均|约)?\d+(?:\.\d+)?(?:克|g|毫克|mg|毫升|ml)?$'), '');
    if (clean.isEmpty) return false;
    return RegExp(
      r'^(?:面饼|发热包|.{0,14}(?:料包|酱包|粉包|菜包|汤包|油包|干包|果包|浆包|肴包|米包|米粉包|酸菜包|笋包|粒包))$',
    ).hasMatch(clean);
  }

  /// 按顶层括号切段（用于策略 B）
  List<String> _splitTopLevelByBracket(String body) {
    final out = <String>[];
    var buf = StringBuffer();
    var depth = 0;
    for (var i = 0; i < body.length; i++) {
      final ch = body[i];
      if (ch == '（' || ch == '(') {
        depth++;
        buf.write(ch);
      } else if (ch == '）' || ch == ')') {
        if (depth > 0) depth--;
        buf.write(ch);
        if (depth == 0 && buf.isNotEmpty) {
          final current = buf.toString();
          final openIdx = current.lastIndexOf(RegExp(r'[（(]'));
          final head = openIdx > 0 ? current.substring(0, openIdx).trim() : '';
          final inner = openIdx >= 0
              ? current.substring(openIdx + 1, current.length - 1).trim()
              : '';
          final rem = body.substring(i + 1).trim();
          final isEmbeddedName = head.isNotEmpty &&
              inner.isNotEmpty &&
              inner.length <= 4 &&
              !_hasListSeparator(inner) &&
              rem.isNotEmpty &&
              !_hasListSeparator(rem) &&
              !rem.contains('(') &&
              !rem.contains('（') &&
              (rem.length <= 2 ||
                  (dictionary != null &&
                      (dictionary!.contains(current + rem) ||
                          dictionary!.contains(TextNormalizer.normalizeKey(current + rem)))));
          if (!isEmbeddedName) {
            out.add(current);
            buf = StringBuffer();
          }
        }
      } else {
        buf.write(ch);
      }
    }
    final rest = buf.toString().trim();
    if (rest.isNotEmpty) out.add(rest);
    return out;
  }

  /// 括号不配对（OCR 丢失右括号）时，把开括号之后的整段当作括号内容展开，
  /// 否则 "食品添加剂（柠檬酸、山梨酸钾" 会整串丢失、添加剂一个都识别不出。
  _BracketMatch? _matchUnclosedBracket(String text) {
    var start = -1;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '（' || ch == '(' || ch == '【' || ch == '[') {
        if (start < 0) start = i;
      } else if (ch == '）' || ch == ')' || ch == '】' || ch == ']') {
        if (start >= 0) return null;
      }
    }
    if (start < 0 || start == text.length - 1) return null;
    return _BracketMatch(start, text.length - 1, start + 1, text.length);
  }

  /// 找到文本中第一组顶层括号的位置
  _BracketMatch? _matchBracket(String text) {
    var depth = 0;
    var start = -1;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '（' || ch == '(' || ch == '【' || ch == '[') {
        if (depth == 0) start = i;
        depth++;
      } else if (ch == '）' || ch == ')' || ch == '】' || ch == ']') {
        if (depth > 0) {
          depth--;
          if (depth == 0 && start >= 0) {
            return _BracketMatch(start, i, start + 1, i);
          }
        }
      }
    }
    // 括号不配对：截断到最后位置之前，避免崩溃
    return null;
  }
}

class _BracketMatch {
  const _BracketMatch(this.start, this.end, this.innerStart, this.innerEnd);
  final int start;
  final int end;
  final int innerStart;
  final int innerEnd;
}
