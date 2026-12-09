import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/exe_plugin_stations.dart';
import 'package:moyi/idj_plugin_store.dart';
import 'package:moyi/imported_site_record.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';

/// .exe 投放夹扫描验收（批 2+3，凡人口径适配）：新包列待装、
/// 低版静默升、自动装失败保留、坏包不挡邻包、装后源文件消失
/// 且复扫为空、失败不删；外加取消清 staging 复跑。落盘根与投
/// 放目录全走构造注入的临时目录，probe 用假实现。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docsDir;
  late Directory supportDir;
  late Directory workDir;
  late Directory dropDir;
  late SharedPreferences prefs;
  late LocalStore store;
  late IdjPluginStore idjStore;
  late ExePluginStations stations;

  Future<Map<String, dynamic>> fakeProbe({
    required String pluginId,
    required String script,
    required Map<String, dynamic> manifest,
  }) async {
    return {
      'ok': true,
      'capabilities': ['home', 'play'],
    };
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    docsDir = await Directory.systemTemp.createTemp('exe_drop_docs');
    supportDir = await Directory.systemTemp.createTemp('exe_drop_support');
    workDir = await Directory.systemTemp.createTemp('exe_drop_work');
    dropDir = await Directory.systemTemp.createTemp('exe_drop_folder');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async {
            switch (call.method) {
              case 'getApplicationDocumentsDirectory':
                return docsDir.path;
              case 'getApplicationSupportDirectory':
                return supportDir.path;
              case 'getTemporaryDirectory':
                return docsDir.path;
              default:
                return null;
            }
          },
        );
    SourceSite.importedSites.clear();
    SourceSite.importedPyFiles.clear();
    ExePluginStations.registryStore = null;
    ExePluginStations.instance.debugResetForTest();
    store = LocalStore(prefs);
    idjStore = IdjPluginStore(
      preferences: prefs,
      rootOverride: Directory('${docsDir.path}/idj_plugins'),
      supportOverride: Directory('${supportDir.path}/idj'),
      probe: fakeProbe,
    );
    stations = ExePluginStations(
      supportDirectoryProvider: () async => supportDir,
      idjStore: idjStore,
      dropDirectoryProvider: () async => dropDir,
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    for (final dir in [docsDir, supportDir, workDir, dropDir]) {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  const pyBytes = '# fake spider\nclass Spider: pass\n';

  Map<String, dynamic> pyRow(String id, String file) => {
    'id': id,
    'kind': 'pyImport',
    'name': '投放测试站',
    'zone': 'video',
    'file': file,
    'contentType': 'video',
    'adult': false,
    'sort': 1,
    'homeUrl': '',
    'ext': '',
  };

  List<int> dropPkgBytes({
    String pluginId = 'com.fanren.plugin.py.drop',
    String name = '投放包',
    String version = '1.0.0',
    String stationId = 'apk_drop',
  }) => buildFxpPackageBytes(
    pluginId: pluginId,
    name: name,
    version: version,
    stations: [pyRow(stationId, 'drop.py')],
    payloads: [(type: 'py', name: 'drop.py', bytes: utf8.encode(pyBytes))],
  );

  Future<File> dropFxp(String fileName, List<int> bytes) async {
    final file = File('${dropDir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<File> writeWorkFxp(String fileName, List<int> bytes) async {
    final file = File('${workDir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  ImportedSiteRecord? recordOf(String id) {
    for (final record in store.importedSiteRecords) {
      if (record.id == id) return record;
    }
    return null;
  }

  group('投放夹扫描（MYTV/plugins）', () {
    test('新包列待装：只读头出身份、扫描不装不删、点装成功源文件收走且复扫为空', () async {
      final dropped = await dropFxp('drop.exe', dropPkgBytes());
      final scan = await stations.scanDropFolder(store: store);
      expect(scan, hasLength(1));
      final entry = scan.single;
      expect(entry.status, ExeDropStatus.pending);
      expect(entry.peek?.pluginId, 'com.fanren.plugin.py.drop');
      expect(entry.peek?.name, '投放包');
      expect(entry.peek?.version, '1.0.0');
      expect(entry.peek?.stationCount, 1);
      // 只读头不安装、不删原文件。
      expect(recordOf('apk_drop'), isNull);
      expect(await dropped.exists(), isTrue);
      // 点装走向导同路（批量 + removeSourceOnSuccess）：装成功
      // 源文件被收走、站出列；复扫投放夹已空、不再列它。
      final results = await stations.installPackagesBatch(
        [entry.file],
        store: store,
        removeSourceOnSuccess: true,
      );
      expect(results.single.ok, isTrue);
      expect(results.single.sourceRemoved, isTrue);
      expect(recordOf('apk_drop'), isNotNull);
      expect(await dropped.exists(), isFalse, reason: '装完源文件消失');
      final rescan = await stations.scanDropFolder(store: store);
      expect(rescan, isEmpty);
    });

    test('已装低版 + 投放高版 → 静默自动装新版、源文件收走、enabled 保留', () async {
      final v1 = await writeWorkFxp('drop_v1.exe', dropPkgBytes());
      await stations.installFromFile(v1, store: store);
      // 用户把站停用（经 LocalStore 记录改 enabled——与 UI 停用同路）。
      final record = recordOf('apk_drop')!;
      await store.syncImportedSites([
        for (final r in store.importedSiteRecords)
          r.id == record.id ? r.copyWith(enabled: false) : r,
      ]);
      expect(recordOf('apk_drop')!.enabled, isFalse);
      final droppedV11 = await dropFxp('drop.exe', dropPkgBytes(version: '1.1.0'));
      final scan = await stations.scanDropFolder(store: store);
      expect(scan.single.status, ExeDropStatus.autoUpdated);
      expect(await droppedV11.exists(), isFalse, reason: '装完源文件消失');
      final accounts = await stations.listInstalled();
      expect(accounts.single.version, '1.1.0');
      expect(recordOf('apk_drop')!.enabled, isFalse, reason: '自动装新版保 enabled');
    });

    test('自动装新版失败：源文件保留、标待装带原因、旧版不动', () async {
      final v1 = await writeWorkFxp('drop_v1.exe', dropPkgBytes());
      await stations.installFromFile(v1, store: store);
      // 高版但载荷被篡改一字节：只读头能过、整包校验在安装时拦下。
      final tampered = dropPkgBytes(version: '1.1.0');
      tampered[tampered.length - 40] ^= 0xFF;
      final dropped = await dropFxp('drop.exe', tampered);
      final scan = await stations.scanDropFolder(store: store);
      expect(scan.single.status, ExeDropStatus.pending);
      expect(scan.single.error, isNotNull);
      expect(await dropped.exists(), isTrue, reason: '装失败不删源文件');
      final accounts = await stations.listInstalled();
      expect(accounts.single.version, '1.0.0');
    });

    test('坏包标无法识别带中文原因、不挡邻包', () async {
      await dropFxp('bad.exe', utf8.encode('NOPE-not-a-package'));
      await dropFxp('good.exe', dropPkgBytes());
      final scan = await stations.scanDropFolder(store: store);
      expect(scan, hasLength(2));
      final bad = scan.firstWhere((e) => e.fileName == 'bad.exe');
      expect(bad.status, ExeDropStatus.unrecognized);
      expect(bad.error, isNotNull);
      expect(bad.peek, isNull);
      final good = scan.firstWhere((e) => e.fileName == 'good.exe');
      expect(good.status, ExeDropStatus.pending);
    });

    test('批量装失败不删源文件（收走只对成功生效）', () async {
      final junk = await dropFxp(
        'junk.exe',
        utf8.encode('MZ-not-a-huoyi-package......'),
      );
      final results = await stations.installPackagesBatch(
        [junk],
        store: store,
        removeSourceOnSuccess: true,
      );
      expect(results.single.ok, isFalse);
      expect(results.single.sourceRemoved, isFalse);
      expect(await junk.exists(), isTrue);
    });

    test('同版已装：标 skipped、不列待装、不动文件', () async {
      final v1 = await writeWorkFxp('drop_v1.exe', dropPkgBytes());
      await stations.installFromFile(v1, store: store);
      final dropped = await dropFxp('drop.exe', dropPkgBytes());
      final scan = await stations.scanDropFolder(store: store);
      expect(scan.single.status, ExeDropStatus.skipped);
      expect(await dropped.exists(), isTrue);
    });
  });

  group('取消清 staging（向导取消的装载器侧复跑）', () {
    test('解包阶段取消：结果记已取消、staging 与正式目录都不留、源文件保留', () async {
      final dropped = await dropFxp('drop.exe', dropPkgBytes());
      final token = ExeInstallCancelToken();
      final results = await stations.installPackagesBatch(
        [dropped],
        store: store,
        cancelToken: token,
        removeSourceOnSuccess: true,
        onProgress: (index, total, progress) {
          if (progress.phase == ExeInstallPhase.unpacking) token.cancel();
        },
      );
      expect(results.single.ok, isFalse);
      expect(results.single.cancelled, isTrue);
      expect(results.single.sourceRemoved, isFalse);
      expect(await dropped.exists(), isTrue, reason: '取消不删源文件');
      final pluginDir = await stations.pluginDir('com.fanren.plugin.py.drop');
      expect(await pluginDir.exists(), isFalse, reason: '取消不留正式目录');
      expect(
        await Directory('${pluginDir.path}.staging').exists(),
        isFalse,
        reason: '取消清 staging',
      );
      expect(await stations.listInstalled(), isEmpty);
      expect(recordOf('apk_drop'), isNull);
    });
  });
}
