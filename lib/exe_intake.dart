import 'dart:io';

import 'exe_plugin_stations.dart';

/// .exe 文件关联接住链的共用对账（暂存链 SEND 路与分享链 VIEW
/// 路共用）：装前只读头与安装账按 pluginId+version 对账，已装
/// 同版直接回包名、调用方只提示「已装入」不重复走安装链建行
/// （防重复打开装两遍）。读头或对账失败回 null，不拦安装链
/// 自己给中文原因。
Future<String?> exeAlreadyInstalledName(File file) async {
  try {
    final stations = ExePluginStations.instance;
    final peek = await stations.peekPackageHeader(file);
    final accounts = await stations.listInstalled();
    for (final account in accounts) {
      if (account.pluginId == peek.pluginId && account.version == peek.version) {
        return peek.name;
      }
    }
  } catch (_) {}
  return null;
}
