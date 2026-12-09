import 'package:flutter/material.dart';

/// 「所有文件访问权限」主动弹窗的触发族（2026-12-01 主动弹窗批，
/// 用户 21:25 令）：缺这个权限的场景主动弹一次提醒，而不是只
/// 靠数据库管理页的常驻行被动等人来看。每个触发族同一次 App
/// 使用（同一进程会话）内最多弹一次，见 [AllFilesPermissionPromptGate]。
enum AllFilesPermissionPromptFamily {
  /// 数据库管理页挂载扫描判定缺权限（扫不到 MYTV/db）。
  mountScan,

  /// 导入/直读撞权限墙失败（控制器权限分支认定的那一类）。
  importDenied,
}

/// 主动弹窗的会话级防重复标记：纯内存集合，进程结束即清零，
/// 不落盘、不新增任何 prefs 键。claim 是同步操作，同一触发族
/// 并发触发也只放行第一个。
class AllFilesPermissionPromptGate {
  AllFilesPermissionPromptGate._();

  static final Set<AllFilesPermissionPromptFamily> _shown = {};

  /// 认领一次弹出机会：true = 本会话该触发族还没弹过、可以弹
  /// （并已记账）；false = 已弹过，不许再弹。
  static bool claim(AllFilesPermissionPromptFamily family) =>
      _shown.add(family);

  static bool hasShown(AllFilesPermissionPromptFamily family) =>
      _shown.contains(family);

  @visibleForTesting
  static void reset() => _shown.clear();
}

/// 弹窗正文：为什么需要这个权限，一次说清。
const allFilesPermissionPromptBody =
    '火蚁TV要扫描 MYTV/db 文件夹里的 .db 数据库，也要直接读取你选的'
    '数据库文件。没有「所有文件访问权限」，这些文件扫不到、也读不了。'
    '点「获取全部文件权限」，在系统设置里给火蚁TV打开这个权限，'
    '回来就能用了。';

/// 弹一次「获取全部文件权限」提醒框。回 true = 用户点了主按钮
/// 「获取全部文件权限」；点「暂不」或点框外关掉回 false。本函
/// 数只管弹窗本身，去不去开权限由调用方的 onGrant 决定（管理
/// 页走它自己的 _requestMountPermission，两路同一通道）。
Future<bool> showAllFilesPermissionPrompt(BuildContext context) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey('all-files-permission-prompt'),
      title: const Text('需要「所有文件访问权限」'),
      content: const Text(allFilesPermissionPromptBody),
      actions: [
        TextButton(
          key: const ValueKey('all-files-permission-prompt-later'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('暂不'),
        ),
        FilledButton(
          key: const ValueKey('all-files-permission-prompt-grant'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('获取全部文件权限'),
        ),
      ],
    ),
  );
  return go ?? false;
}

/// 带防重复的弹出入口：同会话同触发族只弹第一次；用户点了
/// 「获取全部文件权限」才回调 [onGrant]（跳系统设置页开权限）。
/// 已弹过的、页面已销毁的都静默返回，不打扰。
Future<void> maybeShowAllFilesPermissionPrompt({
  required BuildContext context,
  required AllFilesPermissionPromptFamily family,
  required Future<void> Function() onGrant,
}) async {
  if (!AllFilesPermissionPromptGate.claim(family)) return;
  if (!context.mounted) return;
  final go = await showAllFilesPermissionPrompt(context);
  if (!go || !context.mounted) return;
  await onGrant();
}
