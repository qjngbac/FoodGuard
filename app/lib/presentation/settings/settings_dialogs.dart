import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/local_store.dart';
import '../../data/remote/ai_vision_provider.dart';
import '../../data/remote/crowd_pack_sync_service.dart';

/// 配置可选 AI 视觉模型弹窗（BYOK：预设一键填入 + Base URL / 模型名 / API Key）
Future<void> showAiVisionConfigDialog(
  BuildContext context,
  WidgetRef ref, {
  bool autoEnableOnSave = false,
}) async {
  final current = ref.read(aiVisionConfigProvider);
  final urlCtrl = TextEditingController(text: current.baseUrl);
  final modelCtrl = TextEditingController(text: current.model);
  final credCtrl = TextEditingController(text: current.credential);
  var obscure = true;

  try {
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('配置 AI 视觉模型 (BYOK)'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '所有密钥仅保存在本机，仅在你开启开关并拍照识图时直连所选模型接口，不经过任何第三方中转。',
                    style: TextStyle(fontSize: 12, color: kTextSec, height: 1.4),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '常用平台一键预设：',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: kAiVisionPresets.map((preset) {
                      final selected = urlCtrl.text.trim() == preset.baseUrl &&
                          modelCtrl.text.trim() == preset.model;
                      return ChoiceChip(
                        label: Text(preset.label,
                            style: const TextStyle(fontSize: 11.5)),
                        selected: selected,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) {
                          setDialogState(() {
                            urlCtrl.text = preset.baseUrl;
                            modelCtrl.text = preset.model;
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: '接口地址 (Base URL)',
                      hintText: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: modelCtrl,
                    decoration: const InputDecoration(
                      labelText: '视觉模型名称',
                      hintText: 'qwen-vl-plus / glm-4v-flash / gpt-4o-mini',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: credCtrl,
                    obscureText: obscure,
                    decoration: InputDecoration(
                      labelText: 'API Key',
                      hintText: 'sk-...',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 18,
                        ),
                        onPressed: () =>
                            setDialogState(() => obscure = !obscure),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('保存配置'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      final rawBase = urlCtrl.text.trim();
      if (rawBase.isNotEmpty) {
        final parsedUri = Uri.tryParse(rawBase);
        if (parsedUri == null || !AiVisionProvider.isAllowedEndpoint(parsedUri)) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('接口地址必须使用 https://（本地调试 localhost/127.0.0.1 除外）'),
              ),
            );
          }
          return;
        }
      }
      final hasCred = credCtrl.text.trim().isNotEmpty &&
          urlCtrl.text.trim().isNotEmpty &&
          modelCtrl.text.trim().isNotEmpty;
      await ref.read(aiVisionConfigProvider.notifier).saveConfig(
            baseUrl: urlCtrl.text,
            model: modelCtrl.text,
            credential: credCtrl.text,
            enabled: autoEnableOnSave ? hasCred : null,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              hasCred
                  ? (autoEnableOnSave ? 'AI 视觉识图已配置并开启' : 'AI 视觉模型配置已保存')
                  : '已保存（填写 API Key 后即可启用）',
            ),
          ),
        );
      }
    }
  } finally {
    urlCtrl.dispose();
    modelCtrl.dispose();
    credCtrl.dispose();
  }
}

/// 从静态 URL 一键同步社区真实条码包（支持 GitHub Raw / 静态 JSON / CSV）
Future<bool> showCrowdPackSyncUrlDialog(
  BuildContext context,
  LocalStore store,
) async {
  final svc = CrowdPackSyncService();
  final lastUrl = await svc.loadLastUrl();
  if (!context.mounted) {
    svc.dispose();
    return false;
  }

  final ctrl = TextEditingController(text: lastUrl);
  var syncing = false;
  String? errText;
  var importedCount = 0;

  try {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('从链接同步真实条码包'),
          content: SizedBox(
            width: 350,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '填入公开的 JSON 或 CSV 真实条码包链接（如 GitHub Raw），拉取后将自动校验 EAN-13 校验位并合并到本机永久条码库：',
                  style: TextStyle(fontSize: 12.5, color: kTextSec, height: 1.4),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  enabled: !syncing,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: '静态条码包 URL',
                    hintText: 'https://raw.githubusercontent.com/.../crowd_pack.json',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    errorText: errText,
                  ),
                ),
                if (syncing) ...[
                  const SizedBox(height: 12),
                  const Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text('正在拉取并校验条码数据...',
                          style: TextStyle(fontSize: 12, color: kTextSec)),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: syncing ? null : () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: syncing
                  ? null
                  : () async {
                      setDialogState(() {
                        syncing = true;
                        errText = null;
                      });
                      final res = await svc.syncFromUrl(ctrl.text, store);
                      if (!ctx.mounted) return;
                      if (!res.isSuccess) {
                        setDialogState(() {
                          syncing = false;
                          errText = res.errorMessage;
                        });
                        return;
                      }
                      importedCount = res.imported;
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              '同步完成：新增/更新 ${res.imported} 款真实条码，跳过无效 ${res.skipped} 条',
                            ),
                          ),
                        );
                      }
                      Navigator.pop(ctx, res.imported > 0);
                    },
              child: const Text('立即同步'),
            ),
          ],
        ),
      ),
    );
    return ok == true && importedCount > 0;
  } finally {
    ctrl.dispose();
    svc.dispose();
  }
}
