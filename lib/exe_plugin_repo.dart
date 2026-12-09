import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'exe_plugin_stations.dart';
import 'idj_plugin_store.dart';
import 'local_store.dart';

/// .exe 站点插件远程仓库客户端（批 4）：与凡人共用同一个仓库
/// （用户裁决 D1），索引格式与凡人 apk_plugin_repo 逐字对齐；本
/// 客户端只管 fxp1 索引，与插件市场现行松散文件型索引
/// （parsePluginMarketJson）是两套解析、并存分段、互不喂数据
/// （对差 C8）。
///
/// 索引格式：
/// ```json
/// {
///   "name": "凡人APK站点插件仓库",
///   "plugins": [
///     {"pluginId": "com.fanren.plugin.py.chaoliu", "name": "潮流AV",
///      "version": "1.0.0", "url": "packages/chaoliu.exe",
///      "format": "fxp1", "sha256": "<hex>", "size": 69030,
///      "stations": 1, "updatedAt": "2026-11-30"}
///   ]
/// }
/// ```
/// url 口径：http(s):// 开头按绝对地址用；否则相对索引地址所在
/// 目录解析。一站一包：pluginId 与包内清单必须一致（装载器侧
/// 校验）。分发只用 .exe 格式：条目 format 缺省按 fxp1，声明了
/// 其它格式的条目解析侧直接跳过、不进列表。
///
/// 老规矩三条（与凡人同口径）：
/// ① 装过的包在索引里出现更高 version 时静默覆盖装新版（保
///    enabled），界面不出现任何「更新」字样；
/// ② 卸载走长按（仓库区/已装列表）＋已装行卸载钮；
/// ③ 卸载过的包在仓库列表隐藏：本地留 pluginId→卸载时 version
///    记录（装载器 uninstalledVersions，批 1 的
///    huoyi_exe_plugin_uninstalled 账），仅当索引 version 高于
///    记录版本才重新出现。

/// 内置仓库索引地址：与凡人同址写死（D1 共用仓），界面只显示
/// 仓库名、不显示明文地址；与用户自填的远程插件索引地址
/// （moyi_plugin_market_url）各走各的源、互不影响。
const String exePluginRepoIndexUrl =
    'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json';

/// 仓库显示名兜底（索引自带 name 时以索引为准）。
const String exePluginRepoLabel = '站点插件仓库';

/// 索引一条 = 一个独立站点包。
class ExeRepoEntry {
  const ExeRepoEntry({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.url,
    required this.sha256,
    this.size = 0,
    this.stations = 0,
    this.updatedAt = '',
    this.format = 'fxp1',
  });

  final String pluginId;
  final String name;

  /// 版本（与已装版本比对决定静默装新版）。
  final String version;

  /// 已解析成绝对地址的下载 URL。
  final Uri url;

  /// 包文件 sha256（hex 小写）：下载后先验它再走安装链。
  final String sha256;
  final int size;
  final int stations;
  final String updatedAt;

  /// 包格式登记（"fxp1"；缺省兼容同值，装载器按魔数嗅探不靠它）。
  final String format;
}

class ExeRepoIndex {
  const ExeRepoIndex({required this.name, required this.entries});

  final String name;
  final List<ExeRepoEntry> entries;

  ExeRepoEntry? byPluginId(String pluginId) {
    for (final entry in entries) {
      if (entry.pluginId == pluginId) return entry;
    }
    return null;
  }
}

/// 解析仓库索引（纯函数）：整份不是 JSON 对象抛 FormatException；
/// 单条缺 pluginId/version/url/sha256 或声明非 fxp1 格式的跳过、
/// 不整份失败。
ExeRepoIndex parseExeRepoIndex(String text, {required String indexUrl}) {
  final decoded = jsonDecode(text);
  if (decoded is! Map) {
    throw const FormatException('仓库索引不是 JSON 对象');
  }
  final base = Uri.parse(indexUrl);
  final entries = <ExeRepoEntry>[];
  final rawPlugins = decoded['plugins'];
  if (rawPlugins is List) {
    for (final raw in rawPlugins) {
      if (raw is! Map) continue;
      final pluginId = '${raw['pluginId'] ?? ''}'.trim();
      final version = '${raw['version'] ?? ''}'.trim();
      final urlText = '${raw['url'] ?? ''}'.trim();
      final sha = '${raw['sha256'] ?? ''}'.trim().toLowerCase();
      if (pluginId.isEmpty || version.isEmpty || urlText.isEmpty || sha.isEmpty) {
        continue;
      }
      // 分发格式硬性条款：索引只列 .exe；声明了非 fxp1 格式的
      // 条目不进列表（缺省字段按 fxp1 兼容）。
      final format = '${raw['format'] ?? 'fxp1'}'.trim();
      if (format != 'fxp1') continue;
      final url = urlText.startsWith('http://') || urlText.startsWith('https://')
          ? Uri.parse(urlText)
          : base.resolve(urlText);
      entries.add(
        ExeRepoEntry(
          pluginId: pluginId,
          name: '${raw['name'] ?? pluginId}',
          version: version,
          url: url,
          sha256: sha,
          size: (raw['size'] as num?)?.toInt() ?? 0,
          stations: (raw['stations'] as num?)?.toInt() ?? 0,
          updatedAt: '${raw['updatedAt'] ?? ''}',
          format: format,
        ),
      );
    }
  }
  return ExeRepoIndex(name: '${decoded['name'] ?? exePluginRepoLabel}', entries: entries);
}

/// 索引版本是否高于已装版本（静默装新版的判定，纯函数）。
bool exeRepoUpdateAvailable({
  required String installedVersion,
  required String indexVersion,
}) => IdjPluginManifest.compareVersions(indexVersion, installedVersion) > 0;

/// 「已卸载隐藏」判定：有已卸载记录且索引版本不高于卸载时版本
/// → 隐藏；索引出了更高版本 → 重新出现。
bool exeRepoEntryHiddenAfterUninstall({
  required String indexVersion,
  required String? uninstalledVersion,
}) {
  if (uninstalledVersion == null) return false;
  return IdjPluginManifest.compareVersions(indexVersion, uninstalledVersion) <= 0;
}

/// 仓库列表实际可见条目：只摘「已卸载隐藏」的，其余（含已装的，
/// 界面标已装态）全列。
List<ExeRepoEntry> visibleExeRepoEntries(
  List<ExeRepoEntry> entries, {
  required Map<String, String> uninstalledVersions,
}) => [
  for (final entry in entries)
    if (!exeRepoEntryHiddenAfterUninstall(
      indexVersion: entry.version,
      uninstalledVersion: uninstalledVersions[entry.pluginId],
    ))
      entry,
];

typedef ExeRepoIndexFetcher = Future<String> Function(Uri uri);
typedef ExeRepoPackageFetcher = Future<List<int>> Function(Uri uri);
typedef ExeRepoTempDirProvider = Future<Directory> Function();

/// 仓库客户端：拉索引 / 下载验签 / 静默对账新版。网络层与临时
/// 目录可注入（测试用假索引/假包，不真联网）。
class ExePluginRepo {
  ExePluginRepo({
    ExeRepoIndexFetcher? indexFetcher,
    ExeRepoPackageFetcher? packageFetcher,
    ExeRepoTempDirProvider? tempDirectoryProvider,
    ExePluginStations? stations,
    this.indexUrl = exePluginRepoIndexUrl,
  }) : _indexFetcher = indexFetcher ?? _defaultFetchIndex,
       _packageFetcher = packageFetcher ?? _defaultFetchPackage,
       _tempDirectoryProvider = tempDirectoryProvider ?? getTemporaryDirectory,
       _stations = stations ?? ExePluginStations.instance;

  final String indexUrl;
  final ExeRepoIndexFetcher _indexFetcher;
  final ExeRepoPackageFetcher _packageFetcher;
  final ExeRepoTempDirProvider _tempDirectoryProvider;
  final ExePluginStations _stations;

  static Future<String> _defaultFetchIndex(Uri uri) async {
    final response = await http.get(uri).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw FormatException('仓库索引拉取失败（HTTP ${response.statusCode}）');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  static Future<List<int>> _defaultFetchPackage(Uri uri) async {
    final response = await http.get(uri).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw FormatException('插件包下载失败（HTTP ${response.statusCode}）');
    }
    return response.bodyBytes;
  }

  /// 拉索引并解析。失败抛中文 FormatException，调用方提示即可。
  Future<ExeRepoIndex> fetchIndex() async {
    final text = await _indexFetcher(Uri.parse(indexUrl));
    return parseExeRepoIndex(text, indexUrl: indexUrl);
  }

  /// 下载 → 校验 sha256 与索引一致 → 落临时文件（供仓库点装
  /// 向导用：下载完的文件再走安装向导的批量队列，仍汇到
  /// installFromFile 同一条链）。哈希不符直接抛、不留半成品；
  /// 调用方用完删临时文件所在目录。
  Future<File> downloadToTempFile(ExeRepoEntry entry) async {
    final bytes = await _packageFetcher(entry.url);
    final actual = sha256.convert(bytes).toString();
    if (actual != entry.sha256) {
      throw const FormatException('插件包校验失败：下载内容与仓库登记不一致，已取消安装');
    }
    final tempBase = await _tempDirectoryProvider();
    final repoTempRoot = await Directory(
      '${tempBase.path}/exe_plugin_repo',
    ).create(recursive: true);
    final tempDir = await repoTempRoot.createTemp('pkg_');
    try {
      final tempFile = File('${tempDir.path}/package.exe');
      await tempFile.writeAsBytes(bytes, flush: true);
      return tempFile;
    } catch (_) {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
      rethrow;
    }
  }

  /// 下载 → 校验 → 落临时文件 → 走 installFromFile 同一安装链
  /// （不另写第二条）。临时文件无论成败都删。
  Future<ExePluginInstall> installFromRepo(
    ExeRepoEntry entry, {
    LocalStore? store,
    void Function(ExeInstallProgress progress)? onProgress,
    ExeInstallCancelToken? cancelToken,
  }) async {
    final tempFile = await downloadToTempFile(entry);
    try {
      return await _stations.installFromFile(
        tempFile,
        store: store,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    } finally {
      final tempDir = tempFile.parent;
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  }

  /// 静默对账新版：已装包在索引里有更高 version 的逐个覆盖装
  /// （装载器本身保 enabled），单个失败不拦其余、不抛。返回实
  /// 际装上新版的 pluginId 清单（只供日志/测试，界面不展示
  /// 任何「更新」字样）。
  Future<List<String>> autoUpdateInstalled(
    ExeRepoIndex index, {
    LocalStore? store,
    void Function(String pluginId, ExeInstallProgress progress)? onProgress,
  }) async {
    final updated = <String>[];
    final accounts = await _stations.listInstalled();
    for (final account in accounts) {
      final entry = index.byPluginId(account.pluginId);
      if (entry == null) continue;
      if (!exeRepoUpdateAvailable(
        installedVersion: account.version,
        indexVersion: entry.version,
      )) {
        continue;
      }
      try {
        await installFromRepo(
          entry,
          store: store,
          onProgress: onProgress == null
              ? null
              : (progress) => onProgress(account.pluginId, progress),
        );
        updated.add(account.pluginId);
      } catch (_) {
        // 静默：失败留旧版，下次拉索引再对账。
      }
    }
    return updated;
  }
}
