import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_update.dart';
import 'core_bridge.dart';
import 'exe_intake.dart';
import 'exe_plugin_repo.dart';
import 'exe_plugin_stations.dart';
import 'import_center.dart';
import 'import_file_store.dart';
import 'imported_site_record.dart';
import 'jar_import.dart';
import 'local_store.dart';
import 'magnet_engine_service.dart';
import 'neon_glass_kit.dart';
import 'plugin_icons.dart';
import 'plugin_manager.dart';
import 'py_bridge.dart';
import 'widgets/exe_install_wizard.dart';
import 'zip_install.dart';
import 'zip_pick_screen.dart';

/// 测试接缝：替换站点插件仓库客户端的工厂（生产不设，走默认
/// 客户端拉共用仓真索引）。
ExePluginRepo Function()? debugExePluginRepoFactory;

/// 插件管理 + 插件市场：本地（从文件安装 + 已安装管理）与远程（索引拉取）两区。
class PluginMarketScreen extends StatefulWidget {
  const PluginMarketScreen({
    super.key,
    required this.store,
    required this.repository,
  });

  final LocalStore store;
  final AppRepository repository;

  @override
  State<PluginMarketScreen> createState() => _PluginMarketScreenState();
}

class _PluginMarketScreenState extends State<PluginMarketScreen> {
  late final ImportEngine _engine = ImportEngine(
    store: widget.store,
    repository: widget.repository,
  );
  final _urlController = TextEditingController();
  Set<String> _uninstalled = {};
  var _busy = false;
  var _marketState = 'idle'; // idle | loading | ready | empty | error
  var _marketError = '';
  var _marketItems = const <RemotePluginItem>[];
  var _installingKey = '';

  // 引擎区（2026-11-28 第一步）：与插件线分开的一类条目，
  // 只有 P2P 磁力引擎一个，走 magnet_engine_service。
  final _engineService = MagnetEngineService();
  var _engineBusy = false;
  String? _engineVersion;
  var _engineEnabled = false;

  // .exe 站点包投放夹（MYTV/plugins）：进本页扫描一次（两时机
  // 之一，另一时机是 App 启动）。扫描时已装低版已静默装新版，
  // 这里只留待装（点装走向导）与无法识别（灰置带原因）两类。
  var _dropEntries = const <ExeDropScanEntry>[];
  var _dropScanning = false;

  // 站点插件仓库（第四区段，批 4）：与凡人共用仓，索引是 fxp1
  // 格式、与上面远程插件的松散文件索引是两套解析。进页拉索引
  // 后静默对账：已装包出了更高版直接装新版（界面无「更新」
  // 字样）；卸载过的包在列表隐藏、除非仓库出了更高版。
  late final ExePluginRepo _repoClient =
      debugExePluginRepoFactory?.call() ?? ExePluginRepo();
  var _repoState = 'loading'; // loading | ready | error
  var _repoError = '';
  ExeRepoIndex? _repoIndex;
  var _repoAccounts = const <ExePluginAccount>[];
  var _repoUninstalled = const <String, String>{};
  var _repoInstallingId = '';

  @override
  void initState() {
    super.initState();
    _refreshLocal();
    _loadMarketUrl();
    _refreshEngine();
    unawaited(_scanDropFolder());
    unawaited(_loadRepo());
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _refreshLocal() async {
    final preferences = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _uninstalled =
          preferences.getStringList(PluginManager.uninstalledPrefsKey)?.toSet() ??
          {};
    });
  }

  Future<void> _loadMarketUrl() async {
    _urlController.text = await PluginManager.loadMarketUrl();
  }

  Future<void> _refreshEngine() async {
    final store = _engineService.store;
    final version = await store.installedVersion();
    final enabled = version != null && await store.isEnabled();
    if (!mounted) return;
    setState(() {
      _engineVersion = version;
      _engineEnabled = enabled;
    });
  }

  /// 一键直装引擎：拉索引 → 下载引擎包 → 验包哈希与包内
  /// 逐文件哈希 → 落私有目录（全程在应用内，不跳安装器）。
  Future<void> _installEngine() async {
    setState(() => _engineBusy = true);
    try {
      final preferences = await SharedPreferences.getInstance();
      final indexUrl =
          preferences.getString(kMagnetEngineIndexUrlPrefsKey) ??
          kMagnetEngineDefaultIndexUrl;
      final entries = await fetchMagnetEngineIndex(indexUrl);
      final entry = entries.where((item) => item.id == 'magnet').firstOrNull;
      if (entry == null) {
        if (mounted) _toast('引擎索引里暂时没有可装的引擎');
        return;
      }
      final response = await http
          .get(Uri.parse(entry.url))
          .timeout(const Duration(seconds: 120));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      var build = 0;
      try {
        build = (await AppUpdateChannel.appInfo()).build;
      } catch (_) {
        // 拿不到安装序号就跳过最低版本门，不拦安装。
      }
      final result = await _engineService.store.installFromZipBytes(
        response.bodyBytes,
        expectedZipSha256: entry.sha256,
        currentAppVersion: build,
      );
      if (!mounted) return;
      _toast(
        result.ok ? '已安装「P2P 磁力引擎」v${result.version}' : result.message,
      );
      if (result.ok) await _refreshEngine();
    } catch (error) {
      if (mounted) _toast('引擎安装失败：$error');
    } finally {
      if (mounted) setState(() => _engineBusy = false);
    }
  }

  Future<void> _setEngineEnabled(bool enabled) async {
    await _engineService.store.setEnabled(enabled);
    if (!enabled) await _engineService.stop();
    if (!mounted) return;
    setState(() => _engineEnabled = enabled);
    _toast(enabled ? 'P2P 磁力引擎已开启' : 'P2P 磁力引擎已关闭，磁力只走网盘');
  }

  Future<void> _uninstallEngine() async {
    final confirmed = await _confirm(
      '卸载引擎',
      '确定卸载「P2P 磁力引擎」吗？磁力将只走 115 网盘，可随时重装。',
    );
    if (!confirmed) return;
    setState(() => _engineBusy = true);
    await _engineService.stop();
    await _engineService.store.uninstall();
    if (!mounted) return;
    setState(() => _engineBusy = false);
    _toast('已卸载「P2P 磁力引擎」');
    await _refreshEngine();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm(String title, String content) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  /// 登记表变化后：通知全部站点列表立即刷新（设置列表、站点切换、
  /// 跨站探活池都挂在 store 上），再刷新本页的安装状态。
  Future<void> _afterRegistryChange() async {
    widget.store.refreshSiteRegistry();
    await _refreshLocal();
  }

  Future<void> _installBuiltin(BuiltinPluginInfo plugin) async {
    setState(() => _busy = true);
    final ok = await PluginManager.installBuiltinPlugin(plugin.id);
    if (!mounted) return;
    setState(() => _busy = false);
    _toast(ok ? '已安装「${plugin.name}」' : '安装失败，请重试');
    await _afterRegistryChange();
  }

  Future<void> _uninstallBuiltin(BuiltinPluginInfo plugin) async {
    final confirmed = await _confirm(
      '卸载插件',
      '确定卸载「${plugin.name}」吗？它注册的 ${plugin.siteCount} 个站点将一并撤掉，可随时重装。',
    );
    if (!confirmed) return;
    setState(() => _busy = true);
    await PluginManager.uninstallBuiltinPlugin(plugin.id);
    if (!mounted) return;
    setState(() => _busy = false);
    _toast('已卸载「${plugin.name}」');
    await _afterRegistryChange();
  }

  Future<void> _uninstallImportedJar(ImportedJarGroup group) async {
    final confirmed = await _confirm(
      '卸载插件',
      '确定卸载「${group.displayName}」吗？它注册的 ${group.siteCount} 个站点将一并撤掉，jar 文件副本一并删除。',
    );
    if (!confirmed) return;
    setState(() => _busy = true);
    await JarImport.removeImportedJar(group.jarId);
    if (!mounted) return;
    setState(() => _busy = false);
    _toast('已卸载「${group.displayName}」');
    await _afterRegistryChange();
  }

  Future<void> _uninstallImportedPy(ImportedSiteRecord record) async {
    final confirmed = await _confirm(
      '卸载插件',
      '确定卸载「${record.name}」吗？${record.type == ImportedSiteRecord.typeJsonList ? '导入的 JSON 列表文件与蜘蛛文件副本将一并删除。' : '导入的蜘蛛文件副本将一并删除。'}',
    );
    if (!confirmed) return;
    unawaited(
      ImportFileStore.pathOf(
        record.fileName,
      ).then((path) => PyBridge.dispose(path)),
    );
    await ImportFileStore.deleteRecordFiles(
      type: record.type,
      fileName: record.fileName,
      ext: record.ext,
    );
    await widget.store.syncImportedSites([
      for (final item in widget.store.importedSiteRecords)
        if (item.id != record.id) item,
    ]);
    if (!mounted) return;
    _toast('已卸载「${record.name}」');
    await _afterRegistryChange();
  }

  Future<void> _pickAndInstallFile() async {
    // 选择器调用与读字节原来都在 try 外面：选择器打不开/抛错、文件
    // 读不出都会漏出，全程无提示（与统一导入入口 9395cf3 修的是
    // 同款毛病）。现包进 try/catch：取消（返回 null）静默返回，
    // 失败立刻弹明确提示。
    final PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['jar', 'zip', 'py'],
      );
    } catch (error) {
      if (!mounted) return;
      _toast('打开文件选择器失败：$error');
      return;
    }
    if (file == null || !mounted) return;
    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (error) {
      if (!mounted) return;
      _toast('无法读取所选文件：$error');
      return;
    }
    final lower = file.name.toLowerCase();
    if (lower.endsWith('.zip')) {
      await _installZipFile(file.name, bytes);
      return;
    }
    if (lower.endsWith('.jar')) {
      // 市场内单 jar 安装：同款（同一 md5）已安装则跳过并提示，
      // 不重复注册（导入中心原有的重装语义不动）。
      final group = JarImport.groupForJarMd5(md5.convert(bytes).toString());
      if (group != null) {
        _toast('「${group.displayName}」已安装，跳过，不重复注册');
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final report = await _engine.importAll([
        ImportCandidate(name: file.name, bytes: bytes),
      ]);
      if (!mounted) return;
      _showReport(report);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _afterRegistryChange();
  }

  /// zip 选择安装：先开选择器列出识别到的影视源 / 直播列表 / 组件，
  /// 用户勾选后再装；与文件管理器点 zip 选魔蚁走同一个选择器。
  /// 安装结果弹窗由选择器自己出，这里只在装上东西后刷新登记表。
  Future<void> _installZipFile(String fileName, List<int> bytes) async {
    final changed = await openZipPicker(
      context: context,
      zipName: fileName,
      zipBytes: bytes,
      installer: ZipPickInstaller.forApp(
        store: widget.store,
        repository: widget.repository,
      ),
    );
    if (!mounted) return;
    if (changed) await _afterRegistryChange();
  }

  void _showReport(ImportReport report) {
    final firstFailure = report.outcomes
        .where((item) => !item.ok)
        .map((item) => '${item.fileName}：${item.reason}')
        .join('\n');
    _toast(
      '成功 ${report.successCount} · 重复 ${report.duplicateCount} · '
      '失败 ${report.failedCount}'
      '${firstFailure.isEmpty ? '' : '\n$firstFailure'}',
    );
  }

  /// 投放夹扫描（进插件管理时机）：装载器内部已把已装低版静默
  /// 装新版并收走源文件；本页只呈现待装与无法识别两类。自动装
  /// 新版有发生时给一句提示并刷新站点登记。
  Future<void> _scanDropFolder() async {
    if (_dropScanning) return;
    _dropScanning = true;
    try {
      final entries = await ExePluginStations.instance.scanDropFolder(
        store: widget.store,
      );
      if (!mounted) return;
      final autoUpdated = entries
          .where((e) => e.status == ExeDropStatus.autoUpdated)
          .length;
      setState(() {
        _dropEntries = [
          for (final e in entries)
            if (e.status == ExeDropStatus.pending ||
                e.status == ExeDropStatus.unrecognized)
              e,
        ];
      });
      if (autoUpdated > 0) {
        _toast('投放夹里的 $autoUpdated 个站点包已自动装入新版');
        await _afterRegistryChange();
      }
    } finally {
      _dropScanning = false;
    }
  }

  /// 投放夹待装点装：走统一安装向导（removeSourceOnSuccess——
  /// 装成功源文件收走，失败/取消保留），装完重扫刷新本节。
  Future<void> _installDropEntry(ExeDropScanEntry entry) async {
    final results = await showExeInstallWizard(
      context,
      [entry.file],
      removeSourceOnSuccess: true,
      store: widget.store,
    );
    if (!mounted) return;
    if (results.any((r) => r.ok)) await _afterRegistryChange();
    await _scanDropFolder();
  }

  /// 本地选文件装 .exe 站点包：走统一安装向导；已装同版只提示
  /// 不重装。选文件路永不删源文件——选择器给本地路径就直接装
  /// 它，没给路径时把字节写进自有缓存再装（写的是副本）。
  Future<void> _pickAndInstallExe() async {
    final PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['exe'],
      );
    } catch (error) {
      if (!mounted) return;
      _toast('打开文件选择器失败：$error');
      return;
    }
    if (file == null || !mounted) return;
    File target;
    final pickedPath = file.path;
    if (pickedPath != null && pickedPath.isNotEmpty) {
      target = File(pickedPath);
    } else {
      final List<int> bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (error) {
        if (!mounted) return;
        _toast('无法读取所选文件：$error');
        return;
      }
      try {
        final temp = await getTemporaryDirectory();
        final dir = Directory('${temp.path}/exe_intake');
        await dir.create(recursive: true);
        target = File('${dir.path}/${file.name}');
        await target.writeAsBytes(bytes, flush: true);
      } catch (error) {
        if (!mounted) return;
        _toast('无法读取所选文件：$error');
        return;
      }
    }
    final installedName = await exeAlreadyInstalledName(target);
    if (!mounted) return;
    if (installedName != null) {
      _toast('「$installedName」已装入');
      return;
    }
    final results = await showExeInstallWizard(
      context,
      [target],
      store: widget.store,
    );
    if (!mounted) return;
    if (results.any((r) => r.ok)) await _afterRegistryChange();
  }

  Future<void> _saveMarketUrl() async {
    await PluginManager.saveMarketUrl(_urlController.text);
    _toast('远程索引地址已保存');
    await _loadMarket();
  }

  Future<void> _loadMarket() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _marketState = 'idle';
        _marketItems = const [];
        _marketError = '';
      });
      return;
    }
    setState(() {
      _marketState = 'loading';
      _marketError = '';
    });
    try {
      final items = await fetchPluginMarket(url);
      if (!mounted) return;
      setState(() {
        _marketItems = items;
        _marketState = items.isEmpty ? 'empty' : 'ready';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _marketItems = const [];
        _marketState = 'error';
        _marketError = error.toString();
      });
    }
  }

  Future<void> _installRemote(RemotePluginItem item) async {
    setState(() => _installingKey = item.key);
    try {
      final response = await http
          .get(Uri.parse(item.url))
          .timeout(const Duration(seconds: 60));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = response.bodyBytes;
      final expectedMd5 = item.md5;
      if (expectedMd5 != null && expectedMd5.isNotEmpty) {
        final actual = md5.convert(bytes).toString();
        if (actual != expectedMd5) {
          throw const FormatException('下载文件 md5 与索引不一致，已拒绝安装');
        }
      }
      if (item.type == 'jar') {
        final group = JarImport.groupForJarMd5(md5.convert(bytes).toString());
        if (group != null) {
          if (mounted) _toast('「${group.displayName}」已安装，跳过，不重复注册');
          return;
        }
      }
      final fileName = '${item.key}.${item.type}';
      final report = await _engine.importAll([
        ImportCandidate(name: fileName, bytes: bytes),
      ]);
      if (!mounted) return;
      _showReport(report);
    } catch (error) {
      if (mounted) _toast('安装失败：$error');
    } finally {
      if (mounted) setState(() => _installingKey = '');
    }
    await _afterRegistryChange();
  }

  /// 刷新站点插件的本地账目（已装包 + 已卸载记录）：仓库行的
  /// 已装态与隐藏判定都读这份快照。账目读失败不挡索引展示，
  /// 按空账处理。
  Future<void> _refreshRepoLocal() async {
    try {
      final accounts = await ExePluginStations.instance.listInstalled();
      final uninstalled = await ExePluginStations.instance
          .uninstalledVersions();
      if (!mounted) return;
      setState(() {
        _repoAccounts = accounts;
        _repoUninstalled = uninstalled;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _repoAccounts = const [];
        _repoUninstalled = const {};
      });
    }
  }

  /// 进页拉仓库索引：成功后先刷本地账目，再静默对账新版——
  /// 已装包在索引里有更高版本就直接覆盖装（保启用状态），
  /// 全程不出现「更新」字样，只在真装上时给一句中性提示。
  Future<void> _loadRepo() async {
    setState(() {
      _repoState = 'loading';
      _repoError = '';
    });
    final ExeRepoIndex index;
    try {
      index = await _repoClient.fetchIndex();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _repoState = 'error';
        _repoError = error.toString();
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _repoIndex = index;
      _repoState = 'ready';
    });
    await _refreshRepoLocal();
    try {
      final updated = await _repoClient.autoUpdateInstalled(
        index,
        store: widget.store,
      );
      if (!mounted || updated.isEmpty) return;
      _toast('${updated.length} 个站点包已自动装入新版');
      await _afterRegistryChange();
      await _refreshRepoLocal();
    } catch (_) {
      // 静默对账失败不挡浏览：留旧版，下次进页再对账。
    }
  }

  ExePluginAccount? _repoAccountFor(String pluginId) {
    for (final account in _repoAccounts) {
      if (account.pluginId == pluginId) return account;
    }
    return null;
  }

  /// 仓库行点装：下载 → 验 sha256（客户端内）→ 落临时文件 →
  /// 走统一安装向导（与选文件/投放夹同一条链），完后删临时
  /// 文件。已装同版或更高版只提示、不重装。
  Future<void> _installRepoEntry(ExeRepoEntry entry) async {
    final account = _repoAccountFor(entry.pluginId);
    if (account != null &&
        !exeRepoUpdateAvailable(
          installedVersion: account.version,
          indexVersion: entry.version,
        )) {
      _toast('「${entry.name}」已装入');
      return;
    }
    setState(() => _repoInstallingId = entry.pluginId);
    final File tempFile;
    try {
      tempFile = await _repoClient.downloadToTempFile(entry);
    } catch (error) {
      if (!mounted) return;
      setState(() => _repoInstallingId = '');
      _toast('下载失败：$error');
      return;
    }
    if (!mounted) {
      await _deleteRepoTemp(tempFile);
      return;
    }
    setState(() => _repoInstallingId = '');
    final results = await showExeInstallWizard(
      context,
      [tempFile],
      store: widget.store,
    );
    await _deleteRepoTemp(tempFile);
    if (!mounted) return;
    if (results.any((r) => r.ok)) await _afterRegistryChange();
    await _refreshRepoLocal();
  }

  Future<void> _deleteRepoTemp(File tempFile) async {
    try {
      final dir = tempFile.parent;
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      // 临时文件清不掉不挡流程，系统临时目录会回收。
    }
  }

  /// 卸载一个 .exe 站点包（已装列表与仓库行长按共用）：走装载
  /// 器整包卸载——摘站行、删包文件、jar 共引按引用计数释放，
  /// 并记已卸载版本（仓库列表据此隐藏，见 _repoUninstalled）。
  Future<void> _uninstallExeAccount(ExePluginAccount account) async {
    final stationCount =
        account.stationIds.length + account.jarStations.length;
    final confirmed = await _confirm(
      '卸载站点包',
      '确定卸载「${account.name}」吗？它注册的 $stationCount 个站点将一并撤掉，可随时重装。',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await ExePluginStations.instance.uninstall(
        account.pluginId,
        store: widget.store,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('卸载失败：$error');
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _toast('已卸载「${account.name}」');
    await _afterRegistryChange();
    await _refreshRepoLocal();
  }

  @override
  Widget build(BuildContext context) {
    final builtin = PluginManager.builtinPlugins();
    final jarGroups = JarImport.importedJarGroups();
    final importedPy = widget.store.importedSiteRecords
        .where((record) => record.type == ImportedSiteRecord.typePy)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('插件市场')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          const Text(
            '本地插件',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('plugin-install-from-file'),
            onPressed: _busy ? null : () => unawaited(_pickAndInstallFile()),
            icon: const Icon(Icons.file_upload_outlined),
            label: const Text('从文件安装（jar / zip / py）'),
          ),
          const SizedBox(height: 4),
          const Text(
            '选 zip 包会先列出里面的影视源、直播列表与组件，勾选后再安装。',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 12),
          const Text(
            '站点插件包（.exe）',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('exe-plugin-install-from-file'),
            onPressed: _busy ? null : () => unawaited(_pickAndInstallExe()),
            icon: const Icon(Icons.install_desktop_outlined),
            label: const Text('从文件安装 .exe 站点包'),
          ),
          const SizedBox(height: 4),
          const Text(
            '也可以把 .exe 站点包放进手机根目录的 MYTV/plugins 文件夹：进本页自动扫描，没装的列在下面点装，已装的出了新版会自动装入并收走源文件。',
            style: TextStyle(fontSize: 12),
          ),
          if (_dropEntries.isNotEmpty) ...[
            const SizedBox(height: 8),
            NeonGlassCard(
              child: Column(
                children: [
                  for (var i = 0; i < _dropEntries.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _dropRow(_dropEntries[i]),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Text('内置插件', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          NeonGlassCard(
            child: Column(
              children: [
                for (var i = 0; i < builtin.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _builtinRow(builtin[i]),
                ],
              ],
            ),
          ),
          if (jarGroups.isNotEmpty || importedPy.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text(
              '已导入插件',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            NeonGlassCard(
              child: Column(
                children: [
                  for (var i = 0; i < jarGroups.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _importedJarRow(jarGroups[i]),
                  ],
                  for (var i = 0; i < importedPy.length; i++) ...[
                    if (jarGroups.isNotEmpty || i > 0) const Divider(height: 1),
                    _importedPyRow(importedPy[i]),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          const Text(
            '引擎',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          NeonGlassCard(child: _engineRow()),
          const SizedBox(height: 24),
          const Text(
            '远程插件',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('plugin-market-url'),
            controller: _urlController,
            decoration: const InputDecoration(
              labelText: '远程插件索引地址',
              hintText: 'https://…/plugins.json',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton(
                onPressed: _busy ? null : () => unawaited(_saveMarketUrl()),
                child: const Text('保存地址并刷新'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _marketState == 'loading'
                    ? null
                    : () => unawaited(_loadMarket()),
                child: const Text('刷新'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _remoteBody(),
          const SizedBox(height: 24),
          const Text(
            '站点插件',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '${_repoIndex?.name ?? exePluginRepoLabel} · 一站一包，点装走安装向导；'
            '已装的出了新版会自动装入，卸载过的默认隐藏、出了更高版才再出现。',
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton(
                key: const ValueKey('exe-repo-refresh'),
                onPressed: _repoState == 'loading'
                    ? null
                    : () => unawaited(_loadRepo()),
                child: const Text('刷新仓库'),
              ),
            ],
          ),
          if (_repoAccounts.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              '已装入的站点包',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            NeonGlassCard(
              child: Column(
                children: [
                  for (var i = 0; i < _repoAccounts.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _repoAccountRow(_repoAccounts[i]),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          _repoBody(),
        ],
      ),
    );
  }

  /// 引擎行：未装给安装键；已装给开关 + 卸载（与截图那家壳
  /// 的「已安装·版本号·一句话说明·右侧开关」同形态）。
  Widget _engineRow() {
    final installed = _engineVersion != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          const NeonIconTile(
            icon: Icons.bolt_outlined,
            child: Icon(Icons.bolt_outlined, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'P2P 磁力引擎',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  installed
                      ? '已安装 · v$_engineVersion · 磁力边下边播，失败自动切网盘'
                      : '未安装 · 装上后磁力多一条 P2P 直连线路',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (_engineBusy)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (!installed)
            FilledButton(
              key: const ValueKey('magnet-engine-install'),
              onPressed: () => unawaited(_installEngine()),
              child: const Text('安装'),
            )
          else ...[
            Switch(
              value: _engineEnabled,
              onChanged: (value) => unawaited(_setEngineEnabled(value)),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_uninstallEngine()),
              child: const Text('卸载'),
            ),
          ],
        ],
      ),
    );
  }

  /// 投放夹一行：待装给「装入」按钮（点装走统一安装向导），
  /// 无法识别灰置带中文原因、无按钮、不挡邻包。
  Widget _dropRow(ExeDropScanEntry entry) {
    final recognized = entry.status == ExeDropStatus.pending;
    final peek = entry.peek;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          const ExePluginFileMark(),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  recognized ? (peek?.name ?? entry.fileName) : entry.fileName,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: recognized ? null : Colors.grey,
                  ),
                ),
                Text(
                  recognized
                      ? '版本 ${peek?.version ?? ''} · ${peek?.stationCount ?? 0} 个站点'
                            '${entry.error == null ? '' : ' · 上次没装成：${entry.error}'}'
                      : (entry.error ?? '无法识别'),
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),
          if (recognized)
            FilledButton(
              onPressed: () => unawaited(_installDropEntry(entry)),
              child: const Text('装入'),
            ),
        ],
      ),
    );
  }

  Widget _builtinRow(BuiltinPluginInfo plugin) {
    final installed = !_uninstalled.contains(plugin.id);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          NeonIconTile(
            icon: Icons.extension_outlined,
            child: PluginTypeIcon(kind: plugin.kind, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  plugin.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${plugin.detail} · ${plugin.siteCount} 个站点'
                  '${installed ? '' : ' · 未安装'}',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (installed)
            OutlinedButton(
              onPressed: _busy ? null : () => unawaited(_uninstallBuiltin(plugin)),
              child: const Text('卸载'),
            )
          else
            FilledButton(
              onPressed: _busy ? null : () => unawaited(_installBuiltin(plugin)),
              child: const Text('安装'),
            ),
        ],
      ),
    );
  }

  Widget _importedJarRow(ImportedJarGroup group) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          const NeonIconTile(
            icon: Icons.extension_outlined,
            child: PluginTypeIcon(kind: PluginIconKind.jar, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.displayName,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '导入的 jar 插件 · ${group.siteCount} 个站点',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ],
            ),
          ),
          OutlinedButton(
            onPressed: _busy ? null : () => unawaited(_uninstallImportedJar(group)),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
  }

  Widget _importedPyRow(ImportedSiteRecord record) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          const NeonIconTile(
            icon: Icons.extension_outlined,
            child: PluginTypeIcon(kind: PluginIconKind.py, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '导入的 py 插件 · ${record.fileName}',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ],
            ),
          ),
          OutlinedButton(
            onPressed: _busy ? null : () => unawaited(_uninstallImportedPy(record)),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
  }

  Widget _remoteBody() {
    switch (_marketState) {
      case 'loading':
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      case 'error':
        return Padding(
          padding: const EdgeInsets.all(8),
          child: Text('拉取失败：$_marketError'),
        );
      case 'empty':
        return const Padding(
          padding: EdgeInsets.all(8),
          child: Text('远程索引为空，没有可安装的插件。'),
        );
      case 'ready':
        return NeonGlassCard(
          child: Column(
            children: [
              for (var i = 0; i < _marketItems.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _remoteRow(_marketItems[i]),
              ],
            ],
          ),
        );
      case 'idle':
      default:
        return const Padding(
          padding: EdgeInsets.all(8),
          child: Text('未设置远程地址。填入插件索引 JSON 地址并保存，即可浏览远程插件。'),
        );
    }
  }

  Widget _remoteRow(RemotePluginItem item) {
    final installing = _installingKey == item.key;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          NeonIconTile(
            icon: Icons.extension_outlined,
            child: item.icon.isEmpty
                ? PluginTypeIcon(kind: item.kind, size: 20)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.network(
                      item.icon,
                      width: 20,
                      height: 20,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          PluginTypeIcon(kind: item.kind, size: 20),
                    ),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (item.version.isNotEmpty) 'v${item.version}',
                    item.type,
                    if (item.description.isNotEmpty) item.description,
                  ].join(' · '),
                  style: const TextStyle(fontSize: 11.5),
                ),
              ],
            ),
          ),
          FilledButton(
            onPressed: installing ? null : () => unawaited(_installRemote(item)),
            child: installing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('安装'),
          ),
        ],
      ),
    );
  }

  /// 站点插件仓库区主体：按拉取状态出加载/失败/列表。列表只
  /// 列可见条目（卸载隐藏判定在 visibleExeRepoEntries）。
  Widget _repoBody() {
    switch (_repoState) {
      case 'loading':
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      case 'error':
        return Padding(
          padding: const EdgeInsets.all(8),
          child: Text('仓库拉取失败：$_repoError'),
        );
      case 'ready':
        final entries = visibleExeRepoEntries(
          _repoIndex?.entries ?? const [],
          uninstalledVersions: _repoUninstalled,
        );
        if (entries.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(8),
            child: Text('仓库里暂时没有可装的站点包。'),
          );
        }
        return NeonGlassCard(
          child: Column(
            children: [
              for (var i = 0; i < entries.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _repoEntryRow(entries[i]),
              ],
            ],
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  /// 已装站点包行：名/版本/站数 + 卸载钮；整行长按同一卸载
  /// 确认（与选站弹窗的长按卸载口径一致）。
  Widget _repoAccountRow(ExePluginAccount account) {
    final stationCount =
        account.stationIds.length + account.jarStations.length;
    return InkWell(
      onLongPress: _busy
          ? null
          : () => unawaited(_uninstallExeAccount(account)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            const NeonIconTile(
              icon: Icons.install_desktop_outlined,
              child: Icon(Icons.install_desktop_outlined, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    account.name,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'v${account.version} · $stationCount 个站',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            ),
            IconButton(
              key: ValueKey('exe-repo-uninstall-${account.pluginId}'),
              tooltip: '卸载',
              onPressed: _busy
                  ? null
                  : () => unawaited(_uninstallExeAccount(account)),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ),
    );
  }

  /// 仓库条目行：名/版本/大小/站数；未装给安装钮（点行同效），
  /// 已装同版标「已装入」；已装的行长按可卸载整包。
  Widget _repoEntryRow(ExeRepoEntry entry) {
    final account = _repoAccountFor(entry.pluginId);
    final installedCurrent =
        account != null &&
        !exeRepoUpdateAvailable(
          installedVersion: account.version,
          indexVersion: entry.version,
        );
    final installing = _repoInstallingId == entry.pluginId;
    return InkWell(
      onTap: installing || installedCurrent
          ? null
          : () => unawaited(_installRepoEntry(entry)),
      onLongPress: account == null || _busy
          ? null
          : () => unawaited(_uninstallExeAccount(account)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            const NeonIconTile(
              icon: Icons.extension_outlined,
              child: Icon(Icons.extension_outlined, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      'v${entry.version}',
                      if (entry.size > 0) _formatRepoSize(entry.size),
                      if (entry.stations > 0) '${entry.stations} 个站',
                      if (entry.updatedAt.isNotEmpty) entry.updatedAt,
                    ].join(' · '),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            ),
            if (installedCurrent)
              const Text('已装入', style: TextStyle(fontSize: 12.5))
            else
              FilledButton(
                key: ValueKey('exe-repo-install-${entry.pluginId}'),
                onPressed: installing
                    ? null
                    : () => unawaited(_installRepoEntry(entry)),
                child: installing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('安装'),
              ),
          ],
        ),
      ),
    );
  }

  static String _formatRepoSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
