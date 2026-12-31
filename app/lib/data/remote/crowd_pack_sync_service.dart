import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../local_store.dart';

class CrowdPackSyncResult {
  const CrowdPackSyncResult({
    this.imported = 0,
    this.skipped = 0,
    this.errorMessage,
  });

  final int imported;
  final int skipped;
  final String? errorMessage;

  bool get isSuccess => errorMessage == null;
}

/// 静态 URL 社区真实条码包同步服务（零后端：支持 GitHub Raw / Gitee / 任意静态 JSON 或 CSV 链接）
class CrowdPackSyncService {
  CrowdPackSyncService({http.Client? client})
      : _client = client ?? http.Client();

  static const String _prefLastUrlKey = 'crowd_pack_last_sync_url';

  final http.Client _client;

  Future<String> loadLastUrl() async {
    try {
      final sp = await SharedPreferences.getInstance();
      return sp.getString(_prefLastUrlKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> saveLastUrl(String url) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_prefLastUrlKey, url.trim());
    } catch (_) {}
  }

  static const int maxPayloadBytes = 5 * 1024 * 1024; // 5 MB 上限，防内存溢出

  static bool isAllowedSyncUri(Uri? uri) {
    if (uri == null || uri.host.isEmpty) return false;
    if (uri.scheme == 'https') return true;
    return uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1');
  }

  Future<CrowdPackSyncResult> syncFromUrl(
    String rawUrl,
    LocalStore store,
  ) async {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (!isAllowedSyncUri(uri)) {
      return const CrowdPackSyncResult(
        errorMessage: '请输入有效的 https:// 静态条码包链接（JSON 或 CSV）',
      );
    }

    try {
      final resp = await _client.get(
        uri!,
        headers: const {
          'User-Agent': 'FangXinYong/1.0 (crowd-pack-sync)',
          'Accept': 'application/json, text/csv, text/plain, */*',
        },
      ).timeout(const Duration(seconds: 12));

      if (resp.statusCode != 200) {
        return CrowdPackSyncResult(
          errorMessage: '拉取失败（HTTP ${resp.statusCode}），请检查链接是否可公开访问',
        );
      }

      if (resp.bodyBytes.length > maxPayloadBytes) {
        return const CrowdPackSyncResult(
          errorMessage: '远程条码包超过 5 MB 上限，已拒绝导入',
        );
      }

      final body = utf8.decode(resp.bodyBytes, allowMalformed: true).trim();
      if (body.isEmpty) {
        return const CrowdPackSyncResult(errorMessage: '远程文件内容为空');
      }

      final stats = store.importCrowdPack(body);
      await saveLastUrl(trimmed);
      return CrowdPackSyncResult(
        imported: stats.imported,
        skipped: stats.skipped,
      );
    } catch (_) {
      return const CrowdPackSyncResult(
        errorMessage: '网络超时或无法连接该链接，请检查网络或代理设置',
      );
    }
  }

  void dispose() => _client.close();
}
