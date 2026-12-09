import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/exe_plugin_repo.dart';
import 'package:moyi/exe_plugin_stations.dart';
import 'package:moyi/idj_plugin_store.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/plugin_manager.dart';

/// .exe 站点插件仓库客户端验收（批 4）：fxp1 索引解析（跳坏
/// 条目/跳非 fxp1）、与松散文件型索引两套解析并存（C8）、已卸
/// 载隐藏与更高版重现、下载验 sha256 后走装载器同一安装链、
/// 静默对账新版（只升已装、不新装未装）、卸载记账全链。网络
/// 全用注入的假拉取器，包字节用装载器组包器现组。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docsDir;
  late Directory supportDir;
  late Directory tempDir;
  late SharedPreferences prefs;
  late LocalStore store;
  late ExePluginStations stations;

  const pluginId = 'com.fanren.plugin.py.testrepo';
  const pyBytes = '# fake spider\nclass Spider: pass\n';

  Map<String, dynamic> pyRow() => {
    'id': 'apk_testrepo',
    'kind': 'pyImport',
    'name': '仓库测试站',
    'zone': 'video',
    'file': 'testrepo.py',
    'contentType': 'video',
    'adult': false,
    'sort': 1,
    'homeUrl': '',
    'ext': '',
  };

  List<int> packageBytes(String version) => buildFxpPackageBytes(
    pluginId: pluginId,
    name: '仓库测试包',
    version: version,
    stations: [pyRow()],
    payloads: [(type: 'py', name: 'testrepo.py', bytes: utf8.encode(pyBytes))],
  );

  ExeRepoEntry entryFor(List<int> bytes, String version) => ExeRepoEntry(
    pluginId: pluginId,
    name: '仓库测试包',
    version: version,
    url: Uri.parse('https://example.com/packages/testrepo.exe'),
    sha256: sha256.convert(bytes).toString(),
    size: bytes.length,
    stations: 1,
  );

  ExePluginRepo repoServing(Map<String, List<int>> byUrl) => ExePluginRepo(
    stations: stations,
    tempDirectoryProvider: () async => tempDir,
    indexFetcher: (uri) async => throw StateError('本组不拉索引'),
    packageFetcher: (uri) async {
      final bytes = byUrl[uri.toString()];
      if (bytes == null) throw const FormatException('假仓库没有这个包');
      return bytes;
    },
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    docsDir = await Directory.systemTemp.createTemp('exe_repo_docs');
    supportDir = await Directory.systemTemp.createTemp('exe_repo_support');
    tempDir = await Directory.systemTemp.createTemp('exe_repo_tmp');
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
                return tempDir.path;
              default:
                return null;
            }
          },
        );
    SourceSite.importedSites.clear();
    SourceSite.importedPyFiles.clear();
    ExePluginStations.registryStore = null;
    store = LocalStore(prefs);
    stations = ExePluginStations(
      supportDirectoryProvider: () async => supportDir,
      idjStore: IdjPluginStore(
        preferences: prefs,
        rootOverride: Directory('${docsDir.path}/idj_plugins'),
        supportOverride: Directory('${supportDir.path}/idj'),
        probe: ({required pluginId, required script, required manifest}) async =>
            {'ok': true, 'capabilities': ['home', 'play']},
      ),
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    for (final dir in [docsDir, supportDir, tempDir]) {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  group('索引解析', () {
    test('相对 url 按索引目录解析，字段齐全', () {
      final index = parseExeRepoIndex(
        jsonEncode({
          'name': '测试仓库',
          'plugins': [
            {
              'pluginId': pluginId,
              'name': '潮流AV',
              'version': '1.0.0',
              'url': 'packages/chaoliu.exe',
              'format': 'fxp1',
              'sha256': 'AB12',
              'size': 69030,
              'stations': 1,
              'updatedAt': '2026-11-30',
            },
            {
              'pluginId': 'com.fanren.plugin.py.abs',
              'name': '绝对地址',
              'version': '2.0.0',
              'url': 'https://cdn.example.com/a.exe',
              'sha256': 'cd34',
            },
          ],
        }),
        indexUrl: exePluginRepoIndexUrl,
      );
      expect(index.name, '测试仓库');
      expect(index.entries, hasLength(2));
      final first = index.entries.first;
      expect(
        first.url.toString(),
        'https://raw.githubusercontent.com/hoyittvggfh45/'
        'fanren-apk-plugins/main/packages/chaoliu.exe',
      );
      expect(first.sha256, 'ab12'); // 归一小写
      expect(first.size, 69030);
      expect(first.stations, 1);
      expect(index.entries[1].url.toString(), 'https://cdn.example.com/a.exe');
      expect(index.byPluginId(pluginId)?.name, '潮流AV');
    });

    test('缺关键字段与非 fxp1 条目跳过，不整份失败', () {
      final index = parseExeRepoIndex(
        jsonEncode({
          'plugins': [
            {'pluginId': '', 'version': '1.0.0', 'url': 'a.exe', 'sha256': 'aa'},
            {'pluginId': 'x', 'version': '', 'url': 'a.exe', 'sha256': 'aa'},
            {'pluginId': 'x', 'version': '1.0.0', 'url': '', 'sha256': 'aa'},
            {'pluginId': 'x', 'version': '1.0.0', 'url': 'a.exe'},
            {
              'pluginId': 'zip-one',
              'version': '1.0.0',
              'url': 'a.zip',
              'sha256': 'aa',
              'format': 'zip',
            },
            {
              'pluginId': 'no-format',
              'version': '1.0.0',
              'url': 'b.exe',
              'sha256': 'bb',
            },
            'not-a-map',
          ],
        }),
        indexUrl: exePluginRepoIndexUrl,
      );
      expect(index.entries, hasLength(1));
      expect(index.entries.single.pluginId, 'no-format');
      expect(index.entries.single.format, 'fxp1'); // 缺省兼容
    });

    test('整份不是 JSON 对象抛中文异常', () {
      expect(
        () => parseExeRepoIndex('[1,2]', indexUrl: exePluginRepoIndexUrl),
        throwsFormatException,
      );
    });
  });

  group('两套索引并存（C8）', () {
    test('fxp1 索引喂松散解析得空，松散索引喂 fxp1 解析得空', () {
      final fxp1Text = jsonEncode({
        'name': '凡人APK站点插件仓库',
        'plugins': [
          {
            'pluginId': pluginId,
            'name': '潮流AV',
            'version': '1.0.0',
            'url': 'packages/chaoliu.exe',
            'format': 'fxp1',
            'sha256': 'aa',
            'size': 10,
            'stations': 1,
          },
        ],
      });
      // 松散解析只认 type jar/py：fxp1 条目没有 type，全跳过。
      expect(parsePluginMarketJson(fxp1Text), isEmpty);
      final looseText = jsonEncode({
        'plugins': [
          {
            'key': 'loose',
            'name': '松散 py',
            'type': 'py',
            'version': '1.0.0',
            'url': 'https://example.com/loose.py',
            'md5': 'bb',
          },
        ],
      });
      // fxp1 解析要 pluginId+sha256：松散条目两样都没有，跳过。
      expect(
        parseExeRepoIndex(looseText, indexUrl: exePluginRepoIndexUrl).entries,
        isEmpty,
      );
      // 两边各自解析自己的索引都正常。
      expect(parsePluginMarketJson(looseText), hasLength(1));
      expect(
        parseExeRepoIndex(fxp1Text, indexUrl: exePluginRepoIndexUrl).entries,
        hasLength(1),
      );
    });
  });

  group('纯判定', () {
    test('装新版判定：只认严格更高版', () {
      expect(
        exeRepoUpdateAvailable(installedVersion: '1.0.0', indexVersion: '1.0.1'),
        isTrue,
      );
      expect(
        exeRepoUpdateAvailable(installedVersion: '1.0.0', indexVersion: '1.0.0'),
        isFalse,
      );
      expect(
        exeRepoUpdateAvailable(installedVersion: '1.2.0', indexVersion: '1.0.9'),
        isFalse,
      );
    });

    test('卸载隐藏：同版与低版隐藏、更高版重现、无记录不隐藏', () {
      expect(
        exeRepoEntryHiddenAfterUninstall(
          indexVersion: '1.0.0',
          uninstalledVersion: '1.0.0',
        ),
        isTrue,
      );
      expect(
        exeRepoEntryHiddenAfterUninstall(
          indexVersion: '0.9.0',
          uninstalledVersion: '1.0.0',
        ),
        isTrue,
      );
      expect(
        exeRepoEntryHiddenAfterUninstall(
          indexVersion: '1.0.1',
          uninstalledVersion: '1.0.0',
        ),
        isFalse,
      );
      expect(
        exeRepoEntryHiddenAfterUninstall(
          indexVersion: '1.0.0',
          uninstalledVersion: null,
        ),
        isFalse,
      );
      final entry = entryFor(packageBytes('1.0.0'), '1.0.0');
      expect(
        visibleExeRepoEntries([entry], uninstalledVersions: {pluginId: '1.0.0'}),
        isEmpty,
      );
      expect(
        visibleExeRepoEntries([entry], uninstalledVersions: const {}),
        hasLength(1),
      );
    });
  });

  group('下载安装整链', () {
    test('验 sha 后走装载器装上、临时文件清净', () async {
      final bytes = packageBytes('1.0.0');
      final entry = entryFor(bytes, '1.0.0');
      final repo = repoServing({entry.url.toString(): bytes});
      final install = await repo.installFromRepo(entry, store: store);
      expect(install.manifest.pluginId, pluginId);
      final accounts = await stations.listInstalled();
      expect(accounts.map((a) => a.pluginId), contains(pluginId));
      expect(
        store.importedSiteRecords.map((r) => r.id),
        contains('apk_testrepo'),
      );
      // 临时包目录已删（每包的 pkg_ 子目录不留；共享根目录可留）。
      final repoTempRoot = Directory('${tempDir.path}/exe_plugin_repo');
      final leftovers = await repoTempRoot
          .list()
          .where((e) => e.path.contains('pkg_'))
          .length;
      expect(leftovers, 0);
    });

    test('sha 不符拒装、不留账', () async {
      final bytes = packageBytes('1.0.0');
      final entry = ExeRepoEntry(
        pluginId: pluginId,
        name: '仓库测试包',
        version: '1.0.0',
        url: Uri.parse('https://example.com/packages/testrepo.exe'),
        sha256: '0' * 64,
      );
      final repo = repoServing({entry.url.toString(): bytes});
      await expectLater(
        repo.installFromRepo(entry, store: store),
        throwsFormatException,
      );
      expect(await stations.listInstalled(), isEmpty);
    });
  });

  group('静默对账新版', () {
    test('已装低版静默升到索引版、未装的不动', () async {
      final v1 = packageBytes('1.0.0');
      final v2 = packageBytes('1.1.0');
      final file = File('${tempDir.path}/v1.exe');
      await file.writeAsBytes(v1, flush: true);
      await stations.installFromFile(file, store: store);

      final entry = entryFor(v2, '1.1.0');
      final otherEntry = ExeRepoEntry(
        pluginId: 'com.fanren.plugin.py.notinstalled',
        name: '没装的包',
        version: '9.9.9',
        url: Uri.parse('https://example.com/packages/nope.exe'),
        sha256: 'f' * 64,
      );
      final repo = repoServing({entry.url.toString(): v2});
      final index = ExeRepoIndex(
        name: '测试仓库',
        entries: [entry, otherEntry],
      );
      final updated = await repo.autoUpdateInstalled(index, store: store);
      expect(updated, [pluginId]);
      final accounts = await stations.listInstalled();
      expect(accounts, hasLength(1));
      expect(accounts.single.version, '1.1.0');

      // 同版再对账：无动作。
      final again = await repo.autoUpdateInstalled(index, store: store);
      expect(again, isEmpty);
    });

    test('下载失败静默留旧版、不抛', () async {
      final v1 = packageBytes('1.0.0');
      final file = File('${tempDir.path}/v1.exe');
      await file.writeAsBytes(v1, flush: true);
      await stations.installFromFile(file, store: store);
      final entry = entryFor(packageBytes('1.1.0'), '1.1.0');
      final repo = ExePluginRepo(
        stations: stations,
        tempDirectoryProvider: () async => tempDir,
        indexFetcher: (uri) async => '',
        packageFetcher: (uri) async => throw const FormatException('网络断了'),
      );
      final updated = await repo.autoUpdateInstalled(
        ExeRepoIndex(name: '测试仓库', entries: [entry]),
        store: store,
      );
      expect(updated, isEmpty);
      expect((await stations.listInstalled()).single.version, '1.0.0');
    });
  });

  group('卸载隐藏全链', () {
    test('卸载记账后同版隐藏、索引出更高版重现、重装清账', () async {
      final v1 = packageBytes('1.0.0');
      final file = File('${tempDir.path}/v1.exe');
      await file.writeAsBytes(v1, flush: true);
      await stations.installFromFile(file, store: store);
      await stations.uninstall(pluginId, store: store);

      final uninstalled = await stations.uninstalledVersions();
      expect(uninstalled, {pluginId: '1.0.0'});
      final entryV1 = entryFor(v1, '1.0.0');
      expect(
        visibleExeRepoEntries([entryV1], uninstalledVersions: uninstalled),
        isEmpty,
      );
      final entryV2 = entryFor(packageBytes('1.0.1'), '1.0.1');
      expect(
        visibleExeRepoEntries([entryV2], uninstalledVersions: uninstalled),
        hasLength(1),
      );

      // 装回更高版：已卸载记录清除（装载器 _clearUninstalledIfNewer）。
      final repo = repoServing({entryV2.url.toString(): packageBytes('1.0.1')});
      await repo.installFromRepo(entryV2, store: store);
      expect(await stations.uninstalledVersions(), isEmpty);
    });
  });
}
