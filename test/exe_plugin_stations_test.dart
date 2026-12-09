import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/builtin_py_sites.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/exe_plugin_stations.dart';
import 'package:moyi/idj_plugin_store.dart';
import 'package:moyi/import_center.dart';
import 'package:moyi/import_file_store.dart';
import 'package:moyi/imported_site_record.dart';
import 'package:moyi/jar_bridge.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/py_spider_validator.dart';

import 'fixtures.dart';

/// .exe 站点插件装载器验收（批 1）：凡人口径移植并按火蚁落点适配——
/// 嗅探/篡改/组包、站行 10 键校验、逐站包并存、升级对账、jar 内容
/// 寻址共引、idj 区段转交、进度/取消/批量、chaoliu.exe 真包整链、
/// import_center 魔数嗅探分发。网络与 probe 全用假实现；
/// path_provider 通道挂假处理器指到临时目录。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docsDir;
  late Directory supportDir;
  late Directory workDir;
  late SharedPreferences prefs;
  late LocalStore store;
  late IdjPluginStore idjStore;
  late ExePluginStations stations;

  /// probe 假实现：缺省放行；probeFailIds 里的插件抛中文失败。
  final probeFailIds = <String>{};

  Future<Map<String, dynamic>> fakeProbe({
    required String pluginId,
    required String script,
    required Map<String, dynamic> manifest,
  }) async {
    if (probeFailIds.contains(pluginId)) {
      throw AppFailure('试加载失败：插件缺少 manifest 声明的能力函数：play');
    }
    return {
      'ok': true,
      'capabilities': ['home', 'play'],
    };
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    docsDir = await Directory.systemTemp.createTemp('exe_docs');
    supportDir = await Directory.systemTemp.createTemp('exe_support');
    workDir = await Directory.systemTemp.createTemp('exe_work');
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
    probeFailIds.clear();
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
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    for (final dir in [docsDir, supportDir, workDir]) {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  // ---------- 夹具 ----------

  /// 完整 10 键 py 站行（与已上架真包同形）。
  Map<String, dynamic> pyRow(
    String id,
    String file, {
    String name = '测试PY站',
    String contentType = 'video',
    String zone = 'video',
  }) => {
    'id': id,
    'kind': 'pyImport',
    'name': name,
    'zone': zone,
    'file': file,
    'contentType': contentType,
    'adult': false,
    'sort': 1,
    'homeUrl': '',
    'ext': '',
  };

  Map<String, dynamic> jarRow(
    String id,
    String className, {
    String name = '测试JAR站',
    String jarFile = 'shared.jar',
  }) => {
    'id': id,
    'kind': 'jarImport',
    'name': name,
    'zone': 'video',
    'jarFile': jarFile,
    'className': className,
    'jarMd5': '',
    'contentType': 'video',
    'adult': false,
    'sort': 2,
    'homeUrl': '',
    'ext': '',
  };

  Future<File> writeFxp(
    String fileName, {
    required String pluginId,
    required String name,
    required String version,
    List<Map<String, dynamic>> stationsRows = const [],
    List<({String type, String name, List<int> bytes})> payloads = const [],
  }) async {
    final bytes = buildFxpPackageBytes(
      pluginId: pluginId,
      name: name,
      version: version,
      stations: stationsRows,
      payloads: payloads,
    );
    final file = File('${workDir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  List<int> zipBytes(Map<String, List<int>> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    return ZipEncoder().encode(archive);
  }

  Future<File> writeZipPackage(
    String fileName, {
    required Map<String, dynamic> manifest,
    required Map<String, List<int>> files,
  }) async {
    final all = <String, List<int>>{
      'assets/stations/manifest.json': utf8.encode(jsonEncode(manifest)),
      ...files,
    };
    final file = File('${workDir.path}/$fileName');
    await file.writeAsBytes(zipBytes(all), flush: true);
    return file;
  }

  const pyBytes = '# fake spider\nclass Spider: pass\n';

  ImportedSiteRecord? recordOf(String id) {
    for (final record in store.importedSiteRecords) {
      if (record.id == id) return record;
    }
    return null;
  }

  // ---------- 外壳嗅探与校验 ----------

  group('外壳嗅探与 .exe 校验', () {
    test('FXPK 通：单站 py 包安装→记录建行→解析链取到落盘文件', () async {
      final file = await writeFxp(
        'a.exe',
        pluginId: 'com.fanren.plugin.py.testpy',
        name: '测试PY包',
        version: '1.0.0',
        stationsRows: [pyRow('apk_testpy', 'testpy.py')],
        payloads: [(type: 'py', name: 'testpy.py', bytes: utf8.encode(pyBytes))],
      );
      final install = await stations.installFromFile(file, store: store);
      expect(install.rows, hasLength(1));
      final record = recordOf('apk_testpy');
      expect(record, isNotNull);
      expect(record!.type, ImportedSiteRecord.typePy);
      expect(record.fileName, 'apk_testpy.py');
      // 播放解析链（core_bridge._pySpiderPath 同路）：importedPyFiles
      // 给文件名 → ImportFileStore.pathOf 给路径 → 文件逐字节等于载荷。
      expect(SourceSite.importedPyFiles['apk_testpy'], 'apk_testpy.py');
      final landed = File(
        await ImportFileStore.pathOf(SourceSite.importedPyFiles['apk_testpy']!),
      );
      expect(await landed.exists(), isTrue);
      expect(await landed.readAsString(), pyBytes);
      expect(SourceSite.importedSites['apk_testpy'], isNotNull);
      // 插件托管标记：装载器账目索引认领，内置命名空间不认领。
      expect(stations.isManagedSiteId('apk_testpy'), isTrue);
      expect(
        stations.pluginIdForSiteId('apk_testpy'),
        'com.fanren.plugin.py.testpy',
      );
    });

    test('PK 兼容通：zip 布局存量包（manifest.json）照常装', () async {
      final py = utf8.encode(pyBytes);
      final file = await writeZipPackage(
        'legacy.apk',
        manifest: {
          'pluginId': 'com.fanren.plugin.py.legacy',
          'name': '存量包',
          'version': '1.0.0',
          'filesSha256': {
            'assets/stations/py/legacy.py': sha256.convert(py).toString(),
          },
          'stations': [pyRow('apk_legacy', 'legacy.py')],
        },
        files: {'assets/stations/py/legacy.py': py},
      );
      final install = await stations.installFromFile(file, store: store);
      expect(install.rows.single.id, 'apk_legacy');
      expect(recordOf('apk_legacy'), isNotNull);
    });

    test('乱魔数拒：中文提示、不留行不落盘', () async {
      final file = File('${workDir.path}/junk.exe');
      await file.writeAsBytes(utf8.encode('XXXX-not-a-package-at-all......'));
      await expectLater(
        stations.installFromFile(file, store: store),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('不是火蚁站点包'),
          ),
        ),
      );
      expect(recordOf('apk_testpy'), isNull);
      final dir = await stations.pluginDir('com.fanren.plugin.py.testpy');
      expect(await dir.exists(), isFalse);
    });

    test('篡改一字节拒装：全文件哈希拦下、不留半成品', () async {
      final file = await writeFxp(
        'tamper.exe',
        pluginId: 'com.fanren.plugin.py.tamper',
        name: '篡改包',
        version: '1.0.0',
        stationsRows: [pyRow('apk_tamper', 'tamper.py')],
        payloads: [(type: 'py', name: 'tamper.py', bytes: utf8.encode(pyBytes))],
      );
      final bytes = await file.readAsBytes();
      bytes[bytes.length - 40] ^= 0xFF; // 载荷区内翻一字节
      await file.writeAsBytes(bytes, flush: true);
      await expectLater(
        stations.installFromFile(file, store: store),
        throwsA(isA<FormatException>()),
      );
      expect(recordOf('apk_tamper'), isNull);
      final dir = await stations.pluginDir('com.fanren.plugin.py.tamper');
      expect(await dir.exists(), isFalse);
    });

    test('未登记哈希拒装：清单漏写 filesSha256 的 zip 包被拒', () async {
      final py = utf8.encode(pyBytes);
      final file = await writeZipPackage(
        'nosha.apk',
        manifest: {
          'pluginId': 'com.fanren.plugin.py.nosha',
          'name': '漏哈希包',
          'version': '1.0.0',
          'stations': [pyRow('apk_nosha', 'nosha.py')],
        },
        files: {'assets/stations/py/nosha.py': py},
      );
      await expectLater(
        stations.installFromFile(file, store: store),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('未登记文件哈希'),
          ),
        ),
      );
    });
  });

  // ---------- 站行 10 键校验 ----------

  group('站行 10 键校验', () {
    test('缺 file 字段拒装（onewk 教训）：中文原因带站 id', () async {
      final row = pyRow('apk_nofile', 'nofile.py')..remove('file');
      final file = await writeFxp(
        'nofile.exe',
        pluginId: 'com.fanren.plugin.py.nofile',
        name: '缺字段包',
        version: '1.0.0',
        stationsRows: [row],
        payloads: [(type: 'py', name: 'nofile.py', bytes: utf8.encode(pyBytes))],
      );
      await expectLater(
        stations.installFromFile(file, store: store),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('站 apk_nofile 缺少文件字段'),
          ),
        ),
      );
      expect(recordOf('apk_nofile'), isNull);
    });

    test('zone=novel/comic/audio 拒收：走老源格式导入', () async {
      final file = await writeFxp(
        'novel.exe',
        pluginId: 'com.fanren.plugin.py.novel',
        name: '小说包',
        version: '1.0.0',
        stationsRows: [pyRow('apk_novel', 'novel.py', zone: 'novel')],
        payloads: [(type: 'py', name: 'novel.py', bytes: utf8.encode(pyBytes))],
      );
      await expectLater(
        stations.installFromFile(file, store: store),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('老源格式导入'),
          ),
        ),
      );
      for (final zone in ['comic', 'audio']) {
        expect(
          () => validateExeStationRow(pyRow('apk_x', 'x.py', zone: zone)),
          throwsA(isA<FormatException>()),
          reason: 'zone=$zone 同样拒收',
        );
      }
    });

    test('zone=live 拒收：.exe 只收影视/短剧站', () async {
      expect(
        () => validateExeStationRow(pyRow('apk_live', 'live.py', zone: 'live')),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('zone 不支持'),
          ),
        ),
      );
    });

    test('严格模板：缺 ext 键打包侧自检不过、装载侧宽容补默认', () async {
      final row = pyRow('apk_strict', 'strict.py')..remove('ext');
      expect(
        () => validateExeStationRow(row, strictTemplate: true),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('10 键模板'),
          ),
        ),
      );
      final parsed = validateExeStationRow(row);
      expect(parsed.ext, '');
      // jarImport 行以 jarFile 顶 file 位：严格模板下不要求 file 键。
      final jarParsed = validateExeStationRow(
        jarRow('jar:apk:strict:SpiderS', 'SpiderS'),
        strictTemplate: true,
      );
      expect(jarParsed.isJar, isTrue);
    });
  });

  // ---------- 逐包并存 / 升级 / jar 共引 ----------

  group('逐站包：并存、升级对账、jar 共引', () {
    test('多包并存：装 A（py）、B（jar）各行都在，卸 A 不伤 B', () async {
      final a = await writeFxp(
        'pa.exe',
        pluginId: 'com.fanren.plugin.py.pa',
        name: 'A包',
        version: '1.0.0',
        stationsRows: [pyRow('apk_pa', 'pa.py')],
        payloads: [(type: 'py', name: 'pa.py', bytes: utf8.encode(pyBytes))],
      );
      final b = await writeFxp(
        'pb.exe',
        pluginId: 'com.fanren.plugin.jar.pb',
        name: 'B包',
        version: '1.0.0',
        stationsRows: [jarRow('jar:apk:pb:SpiderB', 'SpiderB')],
        payloads: [
          (type: 'jar', name: 'shared.jar', bytes: utf8.encode('shared-jar')),
        ],
      );
      await stations.installFromFile(a, store: store);
      await stations.installFromFile(b, store: store);
      expect(recordOf('apk_pa'), isNotNull);
      final specB = JarBridge.specFor('jar:apk:pb:SpiderB');
      expect(specB, isNotNull);
      expect(specB!.configId, 'exeplugin_com.fanren.plugin.jar.pb');
      expect(specB.className, 'com.github.catvod.spider.SpiderB');
      final rowB = SourceSite.importedSites['jar:apk:pb:SpiderB'];
      expect(rowB, isNotNull);
      expect(rowB!.importType, 'jar');
      // jar 行插件托管标记：importExt 记 pluginId（idj 同手法）。
      expect(rowB.importExt, 'com.fanren.plugin.jar.pb');
      expect(await File(specB.jarUrl).exists(), isTrue);

      await stations.uninstall('com.fanren.plugin.py.pa', store: store);
      expect(recordOf('apk_pa'), isNull);
      expect(JarBridge.specFor('jar:apk:pb:SpiderB'), isNotNull);
      expect(await File(specB.jarUrl).exists(), isTrue);
    });

    test('升级对账：同 pluginId v1{X,Y}→v2{Y改名,Z增,X删}，Y 的 enabled 保留',
        () async {
      final v1 = await writeFxp(
        'up1.exe',
        pluginId: 'com.fanren.plugin.py.up',
        name: '升级包',
        version: '1.0.0',
        stationsRows: [
          pyRow('apk_upx', 'upx.py', name: '站X'),
          pyRow('apk_upy', 'upy.py', name: '站Y'),
        ],
        payloads: [
          (type: 'py', name: 'upx.py', bytes: utf8.encode(pyBytes)),
          (type: 'py', name: 'upy.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      await stations.installFromFile(v1, store: store);
      // 用户把 Y 停用（经 LocalStore 记录改 enabled——与 UI 停用同路）。
      await store.syncImportedSites([
        for (final record in store.importedSiteRecords)
          record.id == 'apk_upy'
              ? record.copyWith(enabled: false)
              : record,
      ]);
      expect(recordOf('apk_upy')!.enabled, isFalse);
      final xPath = await ImportFileStore.pathOf(
        SourceSite.importedPyFiles['apk_upx']!,
      );

      final v2 = await writeFxp(
        'up2.exe',
        pluginId: 'com.fanren.plugin.py.up',
        name: '升级包',
        version: '2.0.0',
        stationsRows: [
          pyRow('apk_upy', 'upy.py', name: '站Y改名'),
          pyRow('apk_upz', 'upz.py', name: '站Z'),
        ],
        payloads: [
          (type: 'py', name: 'upy.py', bytes: utf8.encode(pyBytes)),
          (type: 'py', name: 'upz.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      final install2 = await stations.installFromFile(v2, store: store);
      expect(install2.manifest.version, '2.0.0');
      final ids = store.importedSiteRecords.map((r) => r.id).toSet();
      expect(ids, {'apk_upy', 'apk_upz'});
      final y = recordOf('apk_upy')!;
      expect(y.name, '站Y改名');
      expect(y.enabled, isFalse, reason: '保留站的开关状态不被升级重置');
      expect(await File(xPath).exists(), isFalse, reason: '被删站文件清掉');
      final accounts = await stations.listInstalled();
      expect(accounts.single.version, '2.0.0');
    });

    test('jar 共引去重：两包共 jar 只落一份，卸一保留、卸二删净', () async {
      final jar = utf8.encode('one-shared-jar-for-two-packages');
      final hash = sha256.convert(jar).toString();
      Future<File> jarPkg(String pluginId, String stationId, String cls) =>
          writeFxp(
            '$cls.exe',
            pluginId: pluginId,
            name: '$cls 包',
            version: '1.0.0',
            stationsRows: [jarRow(stationId, cls)],
            payloads: [(type: 'jar', name: 'shared.jar', bytes: jar)],
          );
      await stations.installFromFile(
        await jarPkg(
          'com.fanren.plugin.jar.one',
          'jar:apk:one:ClsOne',
          'ClsOne',
        ),
        store: store,
      );
      await stations.installFromFile(
        await jarPkg(
          'com.fanren.plugin.jar.two',
          'jar:apk:two:ClsTwo',
          'ClsTwo',
        ),
        store: store,
      );
      final shared = await stations.sharedJarFile(hash);
      expect(await shared.exists(), isTrue);
      final jarFiles = await shared.parent
          .list()
          .where((e) => e is File && e.path.endsWith('.jar'))
          .length;
      expect(jarFiles, 1, reason: '同哈希 jar 磁盘只存一份');
      expect(JarBridge.specFor('jar:apk:one:ClsOne')!.jarUrl, shared.path);
      expect(JarBridge.specFor('jar:apk:two:ClsTwo')!.jarUrl, shared.path);
      // configId 按包独立（JarBridge 缓存隔离）。
      expect(
        JarBridge.specFor('jar:apk:one:ClsOne')!.configId,
        isNot(JarBridge.specFor('jar:apk:two:ClsTwo')!.configId),
      );

      await stations.uninstall('com.fanren.plugin.jar.one', store: store);
      expect(await shared.exists(), isTrue, reason: '还有包引用，jar 保留');
      expect(JarBridge.specFor('jar:apk:one:ClsOne'), isNull);
      expect(JarBridge.specFor('jar:apk:two:ClsTwo'), isNotNull);

      await stations.uninstall('com.fanren.plugin.jar.two', store: store);
      expect(await shared.exists(), isFalse, reason: '无人引用才删净');
    });

    test('单站 jar 包：安装注册出列；重启恢复靠账目重建 spec', () async {
      final file = await writeFxp(
        'single.exe',
        pluginId: 'com.fanren.plugin.jar.single',
        name: '单站包',
        version: '1.0.0',
        stationsRows: [jarRow('jar:apk:single:OnlySpider', 'OnlySpider')],
        payloads: [
          (type: 'jar', name: 'shared.jar', bytes: utf8.encode('jar-x')),
        ],
      );
      final install = await stations.installFromFile(file, store: store);
      expect(install.rows, hasLength(1));
      final accounts = await stations.listInstalled();
      expect(accounts.single.stationCount, 1);
      expect(JarBridge.specFor('jar:apk:single:OnlySpider'), isNotNull);

      // 模拟重启：注册全清，换一个新装载器实例（账目缓存空）恢复。
      JarBridge.unregister('jar:apk:single:OnlySpider');
      SourceSite.importedSites.remove('jar:apk:single:OnlySpider');
      final revived = ExePluginStations(
        supportDirectoryProvider: () async => supportDir,
        idjStore: idjStore,
      );
      final restored = await revived.restoreJarSites();
      expect(restored, 1);
      final spec = JarBridge.specFor('jar:apk:single:OnlySpider');
      expect(spec, isNotNull);
      expect(spec!.className, 'com.github.catvod.spider.OnlySpider');
      expect(
        SourceSite.importedSites['jar:apk:single:OnlySpider']!.importExt,
        'com.fanren.plugin.jar.single',
      );
      expect(revived.isManagedSiteId('jar:apk:single:OnlySpider'), isTrue);
    });
  });

  // ---------- idj 区段转交 ----------

  group('idj 区段转交', () {
    const miniScript =
        'export default { home: async () => ({}), play: async () => ({}) };';

    String idjBundleText({String version = '1.0.0'}) {
      final hash = base64Encode(sha256.convert(utf8.encode(miniScript)).bytes);
      return jsonEncode({
        'manifest': {
          'schema': 1,
          'id': 'com.idj.ext.mini',
          'name': '迷你插件',
          'version': version,
          'entry': 'main.js',
          'type': 'video',
          'adult': false,
          'author': 'test',
          'description': '测试用迷你插件',
          'capabilities': ['home', 'category', 'search', 'detail', 'play'],
          'minAppVersion': '1.5',
          'permissions': {
            'http': ['example.com'],
            'media': ['example.com'],
            'cloudflare': false,
            'login': false,
            'storage': true,
          },
          'settings': [],
          'integrity': 'sha256-$hash',
        },
        'files': {'main.js': miniScript},
      });
    }

    Future<File> idjPackage(
      String fileName, {
      String pluginId = 'com.fanren.plugin.idj.mini',
      String version = '1.0.0',
      List<Map<String, dynamic>> stationsRows = const [],
      List<({String type, String name, List<int> bytes})> extraPayloads =
          const [],
    }) => writeFxp(
      fileName,
      pluginId: pluginId,
      name: 'idj 站点包',
      version: '1.0.0',
      stationsRows: stationsRows,
      payloads: [
        (
          type: 'idj',
          name: 'mini.idjplugin',
          bytes: utf8.encode(idjBundleText(version: version)),
        ),
        ...extraPayloads,
      ],
    );

    test('只带 idj 的包：转交装入、记本包带入、卸载连带消失', () async {
      final install = await stations.installFromFile(
        await idjPackage('m.exe'),
        store: store,
      );
      expect(install.rows, isEmpty);
      expect(install.idjResults.single.ok, isTrue);
      expect(install.idjResults.single.pluginId, 'com.idj.ext.mini');
      expect(install.idjBroughtIn, ['com.idj.ext.mini']);
      final index = await idjStore.readIndex();
      expect(index.containsKey('com.idj.ext.mini'), isTrue);

      await stations.uninstall('com.fanren.plugin.idj.mini', store: store);
      final indexAfter = await idjStore.readIndex();
      expect(indexAfter.containsKey('com.idj.ext.mini'), isFalse);
    });

    test('先前已装同 id 同版本：记先前已装，卸包保留', () async {
      await idjStore.installBundleBytes(utf8.encode(idjBundleText()));
      final install = await stations.installFromFile(
        await idjPackage('m2.exe'),
        store: store,
      );
      expect(install.idjResults.single.preExisting, isTrue);
      expect(install.idjBroughtIn, isEmpty);
      await stations.uninstall('com.fanren.plugin.idj.mini', store: store);
      final index = await idjStore.readIndex();
      expect(
        index.containsKey('com.idj.ext.mini'),
        isTrue,
        reason: '用户先前单独装的同 id 插件不许被卸包误删',
      );
      await idjStore.uninstall('com.idj.ext.mini');
    });

    test('先前已装旧版本：转交走覆盖、记本包带入，卸包连带卸载', () async {
      await idjStore.installBundleBytes(
        utf8.encode(idjBundleText(version: '0.9.0')),
      );
      final install = await stations.installFromFile(
        await idjPackage('m3.exe'),
        store: store,
      );
      expect(install.idjResults.single.ok, isTrue);
      expect(install.idjResults.single.preExisting, isFalse);
      final index = await idjStore.readIndex();
      expect(index['com.idj.ext.mini']!.version, '1.0.0');
      await stations.uninstall('com.fanren.plugin.idj.mini', store: store);
      final indexAfter = await idjStore.readIndex();
      expect(indexAfter.containsKey('com.idj.ext.mini'), isFalse);
    });

    test('idj 转交失败与 py 段分开记账：py 照装、失败有中文原因', () async {
      probeFailIds.add('com.idj.ext.mini');
      final file = await idjPackage(
        'mixed.exe',
        pluginId: 'com.fanren.plugin.py.mixed',
        stationsRows: [pyRow('apk_mixed', 'mixed.py')],
        extraPayloads: [
          (type: 'py', name: 'mixed.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      final install = await stations.installFromFile(file, store: store);
      expect(recordOf('apk_mixed'), isNotNull, reason: 'idj 段失败不回滚 py 段');
      expect(install.idjResults.single.ok, isFalse);
      expect(install.idjResults.single.error, contains('试加载失败'));
      final index = await idjStore.readIndex();
      expect(index.containsKey('com.idj.ext.mini'), isFalse);
    });
  });

  // ---------- 图标段 ----------

  test('包内图标段：落盘到包目录 icons/', () async {
    final row = pyRow('apk_icon', 'icon.py')..['icon'] = 'icon.png';
    final file = await writeFxp(
      'icon.exe',
      pluginId: 'com.fanren.plugin.py.icon',
      name: '图标包',
      version: '1.0.0',
      stationsRows: [row],
      payloads: [
        (type: 'py', name: 'icon.py', bytes: utf8.encode(pyBytes)),
        (type: 'icon', name: 'icon.png', bytes: const [1, 2, 3, 4]),
      ],
    );
    await stations.installFromFile(file, store: store);
    final dir = await stations.pluginDir('com.fanren.plugin.py.icon');
    final icon = File('${dir.path}/icons/icon.png');
    expect(await icon.exists(), isTrue);
    expect(await icon.readAsBytes(), [1, 2, 3, 4]);
  });

  // ---------- 进度、取消与批量 ----------

  group('安装进度、取消与批量队列', () {
    test('进度事件序列：读取→校验→解包→注册→完成，阶段名齐全', () async {
      final file = await writeFxp(
        'prog.exe',
        pluginId: 'com.fanren.plugin.py.prog',
        name: '进度包',
        version: '1.0.0',
        stationsRows: [pyRow('apk_prog', 'prog.py')],
        payloads: [(type: 'py', name: 'prog.py', bytes: utf8.encode(pyBytes))],
      );
      final phases = <ExeInstallPhase>[];
      final labels = <String>[];
      await stations.installFromFile(
        file,
        store: store,
        onProgress: (p) {
          phases.add(p.phase);
          labels.add(p.label);
        },
      );
      expect(phases, [
        ExeInstallPhase.reading,
        ExeInstallPhase.verifying,
        ExeInstallPhase.unpacking,
        ExeInstallPhase.registering,
        ExeInstallPhase.done,
      ]);
      expect(labels, ['读取插件包', '校验包完整性', '解包落盘', '注册站点', '安装完成']);
    });

    test('失败时停在失败阶段并带中文原因', () async {
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.py.prog',
        name: '进度包',
        version: '1.0.0',
        stations: [pyRow('apk_prog', 'prog.py')],
        payloads: [(type: 'py', name: 'prog.py', bytes: utf8.encode(pyBytes))],
      );
      bytes[bytes.length - 40] ^= 0xFF; // 篡改载荷区一字节
      final file = File('${workDir.path}/tampered.exe');
      await file.writeAsBytes(bytes, flush: true);
      final events = <ExeInstallProgress>[];
      await expectLater(
        stations.installFromFile(file, store: store, onProgress: events.add),
        throwsA(isA<FormatException>()),
      );
      expect(events.last.phase, ExeInstallPhase.failed);
      expect(events.last.detail, isNotNull);
      expect(
        events.map((e) => e.phase),
        isNot(contains(ExeInstallPhase.unpacking)),
        reason: '校验不过不进解包',
      );
    });

    test('取消在解包后触发：staging 清净、旧版行与文件零变化', () async {
      final v1 = await writeFxp(
        'cancel_v1.exe',
        pluginId: 'com.fanren.plugin.py.cancel',
        name: '取消包',
        version: '1.0.0',
        stationsRows: [pyRow('apk_cancel', 'cancel.py', name: '旧版站')],
        payloads: [
          (type: 'py', name: 'cancel.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      await stations.installFromFile(v1, store: store);
      final v2 = await writeFxp(
        'cancel_v2.exe',
        pluginId: 'com.fanren.plugin.py.cancel',
        name: '取消包',
        version: '2.0.0',
        stationsRows: [pyRow('apk_cancel', 'cancel.py', name: '新版站')],
        payloads: [
          (type: 'py', name: 'cancel.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      final token = ExeInstallCancelToken();
      final phases = <ExeInstallPhase>[];
      await expectLater(
        stations.installFromFile(
          v2,
          store: store,
          cancelToken: token,
          onProgress: (p) {
            phases.add(p.phase);
            if (p.phase == ExeInstallPhase.unpacking) token.cancel();
          },
        ),
        throwsA(isA<ExeInstallCancelled>()),
      );
      expect(phases.last, ExeInstallPhase.cancelled);
      final row = recordOf('apk_cancel');
      expect(row?.name, '旧版站');
      final accounts = await stations.listInstalled();
      expect(accounts.single.version, '1.0.0');
      final root = Directory('${supportDir.path}/exe_plugins');
      final leftovers = await root
          .list(recursive: true)
          .where((e) => e.path.contains('staging'))
          .toList();
      expect(leftovers, isEmpty, reason: '取消后 staging 清净');
    });

    test('批量队列：3 包中第 2 包坏 → 第 3 包照常、计数对', () async {
      Future<File> good(String id, String station) => writeFxp(
        '$id.exe',
        pluginId: 'com.fanren.plugin.py.$id',
        name: '批量$id',
        version: '1.0.0',
        stationsRows: [pyRow(station, '$station.py')],
        payloads: [
          (type: 'py', name: '$station.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      final bad = File('${workDir.path}/batch_bad.exe');
      await bad.writeAsBytes(utf8.encode('XXXXbad'), flush: true);
      final results = await stations.installPackagesBatch(
        [await good('b1', 'apk_b1'), bad, await good('b3', 'apk_b3')],
        store: store,
      );
      expect(results, hasLength(3));
      expect(results[0].ok, isTrue);
      expect(results[1].ok, isFalse);
      expect(results[1].error, isNotNull);
      expect(results[2].ok, isTrue, reason: '单包失败不挡后续包');
      expect(recordOf('apk_b1'), isNotNull);
      expect(recordOf('apk_b3'), isNotNull);
    });

    test('批量总取消：当前包停、后续包 skipped 不装', () async {
      Future<File> good(String id, String station) => writeFxp(
        '$id.exe',
        pluginId: 'com.fanren.plugin.py.$id',
        name: '批量$id',
        version: '1.0.0',
        stationsRows: [pyRow(station, '$station.py')],
        payloads: [
          (type: 'py', name: '$station.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      final token = ExeInstallCancelToken();
      final results = await stations.installPackagesBatch(
        [await good('c1', 'apk_c1'), await good('c2', 'apk_c2')],
        store: store,
        cancelToken: token,
        onProgress: (index, total, progress) {
          if (progress.phase == ExeInstallPhase.unpacking) token.cancel();
        },
      );
      expect(results, hasLength(2));
      expect(results[0].cancelled, isTrue);
      expect(results[1].skipped, isTrue);
      expect(recordOf('apk_c1'), isNull);
      expect(recordOf('apk_c2'), isNull);
    });
  });

  // ---------- chaoliu.exe 真包整链 ----------

  test('真包 chaoliu.exe：识别→校验→落盘→注册建行→解析链取文件，与内置潮流双身份并存',
      () async {
    final fixture = File('test/fixtures/chaoliu.exe');
    expect(await fixture.exists(), isTrue, reason: '真包夹具在树内');
    final install = await stations.installFromFile(fixture, store: store);
    expect(install.manifest.pluginId, 'com.fanren.plugin.py.chaoliu');
    expect(install.manifest.version, '1.0.0');
    expect(install.rows.single.id, 'apk_chaoliu');

    final record = recordOf('apk_chaoliu');
    expect(record, isNotNull);
    expect(record!.name, '🔞潮流AV');
    expect(record.type, ImportedSiteRecord.typePy);
    final site = SourceSite.importedSites['apk_chaoliu'];
    expect(site, isNotNull);
    expect(site!.section, SourceSite.sectionVideo);
    // 解析链：importedPyFiles → ImportFileStore.pathOf → 真蜘蛛文件。
    final fileName = SourceSite.importedPyFiles['apk_chaoliu'];
    expect(fileName, 'apk_chaoliu.py');
    final landed = File(await ImportFileStore.pathOf(fileName!));
    final landedBytes = await landed.readAsBytes();
    expect(landedBytes.length, 68458);
    expect(sha256.convert(landedBytes).toString(), record.contentHash);
    expect(validatePySource(utf8.decode(landedBytes)).ok, isTrue);

    // 双身份隔离（C5）：内置潮流站 id 是 chaoliu，装载器不碰它、
    // 不合并、不去重，两边各占一行。
    expect(BuiltinPySites.chaoliuSiteId, 'chaoliu');
    expect(recordOf('chaoliu'), isNull);
    expect(SourceSite.importedPyFiles.containsKey('chaoliu'), isFalse);
    expect(stations.isManagedSiteId('apk_chaoliu'), isTrue);
    expect(stations.isManagedSiteId('chaoliu'), isFalse);

    await stations.uninstall('com.fanren.plugin.py.chaoliu', store: store);
    expect(recordOf('apk_chaoliu'), isNull);
    expect(await landed.exists(), isFalse);
    expect(stations.isManagedSiteId('apk_chaoliu'), isFalse);
    final uninstalled = await stations.uninstalledVersions();
    expect(uninstalled['com.fanren.plugin.py.chaoliu'], '1.0.0');
  });

  // ---------- import_center 魔数嗅探分发 ----------

  group('import_center 魔数嗅探分发', () {
    ImportEngine engine() =>
        ImportEngine(store: store, repository: FakeImportRepository());

    test('FXPK 字节以 .exe 名经导入中心装成', () async {
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.py.dispatch',
        name: '分发包',
        version: '1.0.0',
        stations: [pyRow('apk_dispatch', 'dispatch.py')],
        payloads: [
          (type: 'py', name: 'dispatch.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      final report = await engine().importAll([
        ImportCandidate(name: 'dispatch.exe', bytes: bytes),
      ]);
      expect(report.outcomes.single.status, ImportOutcomeStatus.success);
      expect(report.outcomes.single.siteId, 'apk_dispatch');
      expect(recordOf('apk_dispatch'), isNotNull);
    });

    test('真 Windows exe 与未知格式 .exe：中文拒收、不落行', () async {
      final mz = <int>[0x4D, 0x5A, ...List.filled(64, 0)];
      final report = await engine().importAll([
        ImportCandidate(name: 'real.exe', bytes: mz),
        ImportCandidate(name: 'junk.exe', bytes: utf8.encode('XXXX-junk')),
      ]);
      expect(report.outcomes[0].status, ImportOutcomeStatus.failed);
      expect(report.outcomes[0].reason, contains('Windows 程序文件'));
      expect(report.outcomes[1].status, ImportOutcomeStatus.failed);
      expect(report.outcomes[1].reason, contains('无法识别'));
      expect(store.importedSiteRecords, isEmpty);
    });

    test('魔数胜扩展名：FXPK 叫 .bin 也走装载器；普通 .py 仍走原路', () async {
      final fxp = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.py.binname',
        name: '改名包',
        version: '1.0.0',
        stations: [pyRow('apk_binname', 'binname.py')],
        payloads: [
          (type: 'py', name: 'binname.py', bytes: utf8.encode(pyBytes)),
        ],
      );
      final report = await engine().importAll([
        ImportCandidate(name: 'whatever.bin', bytes: fxp),
        ImportCandidate(name: 'plain.py', bytes: utf8.encode(_fullSpider)),
      ]);
      expect(report.outcomes[0].status, ImportOutcomeStatus.success);
      expect(recordOf('apk_binname'), isNotNull);
      expect(report.outcomes[1].status, ImportOutcomeStatus.success);
      expect(report.outcomes[1].siteId, startsWith('py:'));
    });
  });
}

const _fullSpider = '''
class Spider:
    def getName(self): return "样例站"
    def getDependence(self): return []
    def init(self, extend=""): return None
    def destroy(self): return None
    def homeContent(self, filter=None): return {}
    def homeVideoContent(self): return {}
    def categoryContent(self, tid=None, pg=1, filter=None, extend=None): return {}
    def detailContent(self, ids=None): return {}
    def searchContent(self, key=None, quick=False, pg="1"): return {}
    def playerContent(self, flag=None, id=None, vipFlags=None): return {}
    def localProxy(self, param=None): return []
    def isVideoFormat(self, url=None): return False
    def manualVideoCheck(self): return False
    def action(self, action=None): return {}
''';

class FakeImportRepository extends FixtureRepository {
  final added = <CustomSourceSite>[];
  var _sequence = 0;

  @override
  Future<List<CustomSourceSite>> customSources() async => List.of(added);

  @override
  Future<CustomSourceSite> addCustomSource({
    required String name,
    required String base,
    String rule = '',
    String kind = '',
  }) async {
    final site = CustomSourceSite(
      id: 'custom:${_sequence++}',
      name: name,
      base: base,
      rule: rule,
      kind: kind,
    );
    added.add(site);
    return site;
  }

  @override
  Future<Map<String, dynamic>> importCustomSources(String content) async => {
    'added': const [],
    'updated': const [],
    'skipped': const [],
    'failed': const ['未接受'],
  };
}
