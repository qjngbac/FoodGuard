/// 编译期版本开关：
/// - full 完整离线版（默认）：--dart-define=ENABLE_OFFLINE_OCR=true（内置 PaddleOCR PP-OCRv6）
/// - lite 轻量版：--dart-define=ENABLE_OFFLINE_OCR=false（移除本地离线 OCR 模型，体积极轻）
const bool kEnableOfflineOcr = bool.fromEnvironment(
  'ENABLE_OFFLINE_OCR',
  defaultValue: true,
);