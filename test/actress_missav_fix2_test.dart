// 演员库 MissAV 三修＋挂载汇总验收（2026-11-30 12:57/13:05 用户令）：
// 1. 作品页「类型」下钻：用录制的 MissAV 真页面（索引页＋VR 条目页）
//    按蜘蛛同款锚点规则驱动假仓库，走真实的「索引→下钻→组装」
//    路径出列表；取数全败时出带原因的失败空态＋重试，不许静默空白。
// 2. 列表缓存：作品页与名单页落盘缓存——二次打开零取数、
//    刷新按钮强制重取、导入新库（代次变化）后缓存失效。
// 3. 分类关联：名单页分类筛选走「分类∪标签」双通道出人
//    （真库定案：分类名下作品无演员关联、数据在标签里），
//    点人进关联作品页；关联页本地（分类＋标签）＋挂载＋在线按
//    番号归一去重混排、总数对账。
// 2026-12-01 纠正批：演员库框架换 1wk——下钻改走 1wk TAG
// 索引（录制页解析不变）、双通道与关联页改以 1wk「国产」
// 为例、名单页第三家合并源改注入 onewkCatalog。
// 4. 挂载汇总：挂载段并入作品页总流（本地之后、在线之前）、
//    会话分类过滤与指纹、取消挂载后缓存失效不再出现。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_category_works_page.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_detail_page.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_list_disk_cache.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mounted_merge.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/actress_roster_sources.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/onewk_categories.dart';
import 'package:moyi/actress/mounted_library.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

Future<void> _settleUntil(
  WidgetTester tester,
  bool Function() until, {
  int rounds = 50,
}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump(const Duration(milliseconds: 80));
    if (until()) return;
  }
}

Future<LocalStore> _makeStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalStore(await SharedPreferences.getInstance());
  addTearDown(store.dispose);
  return store;
}

class _FakeFilmService extends FilmLibraryService {
  _FakeFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return const FilmLibraryOpenResult(
      dbPath: '/fake/MYTV/db/女优库.db',
      displayPath: 'MYTV/db/女优库.db',
      strict: true,
      total: 0,
      schema: GenericDbSchema(tables: [], fingerprint: 'test'),
      domain: '',
    );
  }

  @override
  Future<({String key, List<(String, int)> values})> tags() async {
    return (key: 'video_tag.tag_name', values: const <(String, int)>[]);
  }
}

class _FakeJavdb extends JavdbApiClient {
  _FakeJavdb({this.actorPages = const {}, this.searchResults = const []});

  final Map<int, List<JavdbActor>> actorPages;
  final List<JavdbMovie> searchResults;

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async =>
      actorPages[page] ?? const [];

  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async => const [];

  @override
  Future<List<JavdbMovie>> searchMovies(String query, {int page = 1}) async =>
      searchResults;
}

class _ThrowingJavdb extends JavdbApiClient {
  @override
  Future<List<JavdbActor>> actors({int page = 1}) async =>
      throw Exception('javdb down');

  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async =>
      throw Exception('javdb down');
}

/// 按蜘蛛同款锚点规则解析录制真页面的 MissAV 假仓库：
/// 'genres' 回索引页文件夹条目（parse_index 同规则），条目网址
/// 回作品列表页解析结果（parse_list 同规则，只 VR 页有录制，
/// 其余条目回空页）。
/// 2026-11-30 MJV 新源批后「类型」下钻改走 MJV：本假仓库
/// 另给 'chaoliu' 供数——'mjv_genres' 回一个类型子项文件
/// 夹（子路径形），子路径回同一张录制 VR 作品页的解析结果。
/// 2026-12-01 纠正批后下钻第一优先改走 1wk：本假仓库另给
/// 'onewk' 供数——'idx:coded_tag' 回录制索引页解析出的 VR
/// 条目（改挂 1wk 下钻 id 'lst:tag/VR'），该 id 回同一张录
/// 制 VR 作品页的解析结果。
class _FixtureMissavRepo extends FixtureRepository {
  _FixtureMissavRepo({this.failAll = false});

  final bool failAll;
  final catalogCalls = <String>[];

  static final _indexRe = RegExp(
    r'''<a[^>]+href=["']?(https?://[^"'\s>]+/(?:dm\d+/)?cn/genres/([^"'\s>/]+))["']?[^>]*>(.*?)</a>''',
    dotAll: true,
    caseSensitive: false,
  );
  static final _listRe = RegExp(
    r'''<a[^>]+href=["']?(https?://[^"'\s>]+/cn/([a-z0-9][a-z0-9\-_]*))["']?[^>]*>(.*?)</a>''',
    dotAll: true,
    caseSensitive: false,
  );
  static final _codeRe = RegExp(r'^[a-z][a-z0-9]*-\d+$');
  static final _altRe = RegExp(r'''alt=["']([^"']+)["']''');
  static final _titleAttrRe = RegExp(r'''title=["']([^"']+)["']''');
  static final _tagStripRe = RegExp(r'<[^>]+>');

  List<Drama> _parseIndex(String html) {
    final out = <Drama>[];
    final seen = <String>{};
    for (final m in _indexRe.allMatches(html)) {
      final url = m.group(1)!;
      final slug = m.group(2)!;
      if (!seen.add(slug) || slug.toLowerCase() == 'ranking') continue;
      out.add(
        Drama(
          id: 'missav:$url',
          source: 'missav',
          sourceId: url,
          title: Uri.decodeComponent(slug),
          kind: 'folder',
          folderId: url,
        ),
      );
    }
    return out;
  }

  List<Drama> _parseList(String html) {
    final out = <Drama>[];
    final seen = <String>{};
    for (final m in _listRe.allMatches(html)) {
      final code = m.group(2)!.toLowerCase();
      if (!_codeRe.hasMatch(code) || !seen.add(code)) continue;
      final body = m.group(3) ?? '';
      var title =
          _altRe.firstMatch(body)?.group(1) ??
          _titleAttrRe.firstMatch(body)?.group(1) ??
          body.replaceAll(_tagStripRe, ' ').trim();
      if (title.isEmpty) title = code.toUpperCase();
      out.add(
        Drama(
          id: 'missav:$code',
          source: 'missav',
          sourceId: code,
          title: title,
          tags: [code.toUpperCase()],
        ),
      );
    }
    return out;
  }

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    catalogCalls.add('$source|$category|$page|$query');
    if (failAll) throw Exception('network down');
    if (source == 'onewk') {
      if (category == 'idx:coded_tag' && page == 1) {
        final html = await File(
          'test/fixtures/missav_genres_index.html',
        ).readAsString();
        return CatalogPage([
          for (final entry in _parseIndex(html))
            if (entry.title == 'VR')
              const Drama(
                id: 'onewk:lst:tag/VR',
                source: 'onewk',
                sourceId: 'lst:tag/VR',
                title: 'VR',
                kind: 'folder',
                folderId: 'lst:tag/VR',
              ),
        ]);
      }
      if (category == 'lst:tag/VR' && page == 1) {
        final html = await File(
          'test/fixtures/missav_genre_vr.html',
        ).readAsString();
        return CatalogPage(_parseList(html));
      }
      return CatalogPage(const []);
    }
    if (source == 'chaoliu') {
      if (category == 'mjv_genres' && page == 1) {
        return CatalogPage(const [
          Drama(
            id: 'chaoliu:chinese_category/999/VR',
            source: 'chaoliu',
            sourceId: 'chinese_category/999/VR',
            title: 'VR',
            kind: 'folder',
            folderId: 'chinese_category/999/VR',
          ),
        ]);
      }
      if (category == 'chinese_category/999/VR' && page == 1) {
        final html = await File(
          'test/fixtures/missav_genre_vr.html',
        ).readAsString();
        return CatalogPage(_parseList(html));
      }
      return CatalogPage(const []);
    }
    if (source != 'missav') return CatalogPage(const []);
    if (category == 'genres' && page == 1) {
      final html = await File(
        'test/fixtures/missav_genres_index.html',
      ).readAsString();
      return CatalogPage(_parseIndex(html));
    }
    if (category.endsWith('/cn/genres/VR') && page == 1) {
      final html = await File(
        'test/fixtures/missav_genre_vr.html',
      ).readAsString();
      return CatalogPage(_parseList(html));
    }
    return CatalogPage(const []);
  }

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];
}

/// 计数型内存库（名单页缓存断言用）。
class _CountingDb extends MemoryActressDatabase {
  int listPersonsCalls = 0;

  @override
  Future<List<ActressPerson>> listPersons({
    required ActressSexFilter sex,
    required ActressSort sort,
    required String query,
    required int offset,
    required int limit,
    String tag = '',
    String category = '',
    String videoTag = '',
    List<String> categoryNames = const [],
    List<String> categoryBrands = const [],
  }) {
    listPersonsCalls++;
    return super.listPersons(
      sex: sex,
      sort: sort,
      query: query,
      offset: offset,
      limit: limit,
      tag: tag,
      category: category,
      videoTag: videoTag,
      categoryNames: categoryNames,
      categoryBrands: categoryBrands,
    );
  }
}

Future<ActressPerson> _seedPerson(
  MemoryActressDatabase db, {
  required String name,
  List<String> tags = const [],
  required List<RosterFilm> works,
}) async {
  final person = (await db.upsertRosterPerson(
    RosterPerson(
      source: ActressRosterSourceId.chaoliu,
      sourceId: 'seed-$name',
      name: name,
      sex: 'female',
      aliases: const [],
      tags: tags,
    ),
  ))!;
  await db.upsertWorks(person.localId, works);
  return person;
}

Directory _tempDir() => Directory.systemTemp.createTempSync('missav_fix2_');

ActressListDiskCache _tempCache(Directory dir) =>
    ActressListDiskCache(directoryResolver: () async => dir);

/// 假挂载合并服务：store 文件由测试写，reader/searcher 全假件。
ActressMountedMergeService _fakeMountedService(
  Directory dir, {
  required Future<MountedReaderHandle?> Function(String) opener,
  required Future<List<MountedLibraryItem>> Function(
    MountedLibraryEntry,
    String, {
    int offset,
    int limit,
  })
  searcher,
}) {
  return ActressMountedMergeService(
    store: MountedLibraryStore(directoryResolver: () async => dir),
    overlayStore: MountedOverlayStore(directoryResolver: () async => dir),
    readerOpener: opener,
    searcher: searcher,
  );
}

Future<void> _writeMounts(Directory dir, List<Object> entries) async {
  await File(
    '${dir.path}/mounted_libraries.json',
  ).writeAsString(jsonEncode(entries));
}

class _FakeReader implements MountedReaderHandle {
  _FakeReader(this.cats, this.byCategory);

  final List<({String name, int count})> cats;
  final Map<String, List<MountedLibraryItem>> byCategory;

  @override
  Future<List<({String name, int count})>> categories() async => cats;

  @override
  Future<List<MountedLibraryItem>> items({
    String? category,
    int offset = 0,
    int limit = 50,
  }) async {
    final all = byCategory[category ?? ''] ?? const <MountedLibraryItem>[];
    if (offset >= all.length) return const [];
    final end = offset + limit > all.length ? all.length : offset + limit;
    return all.sublist(offset, end);
  }

  @override
  Future<void> close() async {}
}

MountedLibraryItem _mountedItem(
  String key,
  String title, {
  String category = '有码',
  String code = '',
}) => MountedLibraryItem(
  rowKey: key,
  title: title,
  cover: '',
  category: category,
  rawPlay: 'https://play.example/$key.mp4',
  code: code,
);

void main() {
  setUp(() async {
    NvkuEntryCache.clearForTest();
    await ActressMytvBind.instance.ensureBound();
  });

  group('作品页下钻（录制夹具真路径）', () {
    testWidgets('点「类型」（1wk TAG 索引）：索引→下钻 VR 子项→真作品列表', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      final repo = _FixtureMissavRepo();
      final dir = _tempDir();
      addTearDown(() => dir.deleteSync(recursive: true));
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo,
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
            localLibrary: WhosLocalLibrary.fromWorks(const []),
            diskCache: _tempCache(dir),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag'))
                .evaluate()
                .isNotEmpty,
      );
      await tester.tap(
        find.byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag')),
      );
      await _settleUntil(
        tester,
        () => find.textContaining('DSVR-1965').evaluate().isNotEmpty,
      );
      expect(find.textContaining('DSVR-1965'), findsWidgets);
      // 下钻真发生了：先问 1wk 的 TAG 索引、再问 VR 条目下钻 id。
      expect(repo.catalogCalls, contains('onewk|idx:coded_tag|1|'));
      expect(repo.catalogCalls, contains('onewk|lst:tag/VR|1|'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('取数全败：失败空态带原因＋重试，不许静默空白', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      final repo = _FixtureMissavRepo(failAll: true);
      final dir = _tempDir();
      addTearDown(() => dir.deleteSync(recursive: true));
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo,
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
            localLibrary: WhosLocalLibrary.fromWorks(const []),
            diskCache: _tempCache(dir),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag'))
                .evaluate()
                .isNotEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag')));
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-tail-error-empty'))
                .evaluate()
                .isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('nvku-tail-error-empty')),
        findsOneWidget,
      );
      expect(find.textContaining('重试'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('作品页缓存', () {
    testWidgets('二次打开零取数出缓存；刷新强取；导入代次变化失效', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = _tempDir();
      addTearDown(() => dir.deleteSync(recursive: true));
      final db = MemoryActressDatabase();

      Future<void> pumpPage(AppRepository repo) async {
        final store = await _makeStore();
        await tester.pumpWidget(
          MaterialApp(
            home: ActressNvkuPage(
              repository: repo,
              store: store,
              database: db,
              filmService: _FakeFilmService(database: db),
              javdbClient: _FakeJavdb(),
              localLibrary: WhosLocalLibrary.fromWorks(const []),
              diskCache: _tempCache(dir),
            ),
          ),
        );
        await _settleUntil(
          tester,
          () =>
              find
                  .byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag'))
                  .evaluate()
                  .isNotEmpty,
        );
      }

      // 首次打开：真取数，下钻出 VR 作品并落盘。
      final repo1 = _FixtureMissavRepo();
      await pumpPage(repo1);
      await tester.tap(find.byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag')));
      await _settleUntil(
        tester,
        () => find.textContaining('DSVR-1965').evaluate().isNotEmpty,
      );
      expect(repo1.catalogCalls, isNotEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      NvkuEntryCache.clearForTest();

      // 二次打开：仓库全败也照样出缓存，且一次目录取数都不许有。
      final repo2 = _FixtureMissavRepo(failAll: true);
      await pumpPage(repo2);
      await tester.tap(find.byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag')));
      await _settleUntil(
        tester,
        () => find.textContaining('DSVR-1965').evaluate().isNotEmpty,
      );
      expect(find.textContaining('DSVR-1965'), findsWidgets);
      expect(repo2.catalogCalls, isEmpty);

      // 下拉刷新：绕开缓存真重取——仓库全败 → 失败空态出现。
      // （原「刷新」钮已随双站切换批撤除；这里调 Refresh-
      // Indicator 的 show() 触发它挂的 onRefresh，与手势
      // 下拉走的是同一条 _boot(refresh: true) 强取路。
      // show() 的 Future 要等指示器动画走完才完成、假时钟
      // 下不能直接 await（会死等），触发后靠下面的沉降等
      // 结果。）
      tester
          .state<RefreshIndicatorState>(find.byType(RefreshIndicator).first)
          .show()
          .ignore();
      await tester.pump();
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-tail-error-empty'))
                .evaluate()
                .isNotEmpty,
      );
      expect(repo2.catalogCalls, isNotEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      NvkuEntryCache.clearForTest();

      // 导入新库（代次 +1）后：旧缓存键失效，不许再出缓存作品。
      ActressDbTaskController.instance.notifyDbMutated();
      final repo3 = _FixtureMissavRepo(failAll: true);
      await pumpPage(repo3);
      await tester.tap(find.byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag')));
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-tail-error-empty'))
                .evaluate()
                .isNotEmpty,
      );
      expect(find.textContaining('DSVR-1965'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('名单页缓存', () {
    testWidgets('二次打开零查库零拉段；刷新按钮强制重取', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = _tempDir();
      addTearDown(() => dir.deleteSync(recursive: true));
      final db = _CountingDb();
      await _seedPerson(
        db,
        name: '缓存甲',
        works: const [
          RosterFilm(code: 'HCM-001', date: '2024-01-01', category: '有码'),
        ],
      );
      var onewkCatalogCalls = 0;
      Future<CatalogPage> onewkCatalog({
        required int page,
        required String category,
      }) async {
        onewkCatalogCalls++;
        return CatalogPage(const []);
      }

      Future<void> pumpList({
        required JavdbApiClient javdb,
        required OnewkCatalogFetch catalog,
      }) async {
        final store = await _makeStore();
        await tester.pumpWidget(
          MaterialApp(
            home: ActressListPage(
              repository: _FixtureMissavRepo(),
              store: store,
              database: db,
              javdbClient: javdb,
              onewkCatalog: catalog,
              diskCache: _tempCache(dir),
            ),
          ),
        );
      }

      await pumpList(
        javdb: _FakeJavdb(
          actorPages: {
            1: const [JavdbActor(id: 'j-cache', name: '缓存乙')],
          },
        ),
        catalog: onewkCatalog,
      );
      await _settleUntil(
        tester,
        () => find.text('缓存甲').evaluate().isNotEmpty,
      );
      expect(find.text('缓存甲'), findsWidgets);
      expect(find.text('缓存乙'), findsWidgets);
      // 落盘是异步写：给它几个真实异步窗口落稳再关页
      // （与真机上用户停留片刻同理）。
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      NvkuEntryCache.clearForTest();
      db.listPersonsCalls = 0;
      onewkCatalogCalls = 0;

      // 二次打开：进程缓存已清，只剩落盘——三段全从盘恢复，
      // 不许查库、不许拉 JavDB/1wk。
      await pumpList(
        javdb: _ThrowingJavdb(),
        catalog: ({required int page, required String category}) async {
          onewkCatalogCalls++;
          throw Exception('onewk down');
        },
      );
      await _settleUntil(
        tester,
        () => find.text('缓存甲').evaluate().isNotEmpty,
      );
      expect(find.text('缓存甲'), findsWidgets);
      expect(find.text('缓存乙'), findsWidgets);
      expect(db.listPersonsCalls, 0);
      expect(onewkCatalogCalls, 0);

      // 刷新：强制重取本地名单（JavDB 假件抛错不挡本地段）。
      await tester.tap(
        find.byKey(const ValueKey('actress-list-refresh-button')),
      );
      await _settleUntil(tester, () => db.listPersonsCalls > 0);
      expect(db.listPersonsCalls, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('名单页默认全出（分类行删除后）', () {
    // 2026-12-02 改测：名单页分类行整行删除，原「点国产
    // 片→双通道并集筛人→点人进关联作品页」的整组行为随
    // 之撤下。本组改验新口径：不点任何东西，作品带分类/
    // 标签数据的人都默认全出；点人进普通详情页，不再进
    // 女优×分类关联作品页（关联页本体由下面「关联作品
    // 页」组单独验、其他入口照旧）。
    testWidgets('不筛分类：两人都默认全出，点人进普通详情页', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = _tempDir();
      addTearDown(() => dir.deleteSync(recursive: true));
      final db = MemoryActressDatabase();
      // 甲：作品分类是「有码」、作品标签带「国产」。
      await _seedPerson(
        db,
        name: '标签甲',
        works: const [
          RosterFilm(code: 'AAA-001', date: '2024-01-01', category: '有码'),
        ],
      );
      db.setWorkTagsForCode(jiaWorksCodeKey, const ['国产']);
      // 乙：作品分类是「国产原创」。
      await _seedPerson(
        db,
        name: '分类乙',
        tags: const ['国产原创'],
        works: const [
          RosterFilm(code: 'BBB-001', date: '2024-01-01', category: '国产原创'),
        ],
      );
      final store = await _makeStore();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: _FixtureMissavRepo(),
            store: store,
            database: db,
            javdbClient: _FakeJavdb(),
            onewkCatalog:
                ({required int page, required String category}) async =>
                    CatalogPage(const []),
            diskCache: _tempCache(dir),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('标签甲').evaluate().isNotEmpty,
      );
      // 分类行不在：原「国产」片的 key 找不到。
      expect(
        find.byKey(const ValueKey('actress-category-onewk:domestic')),
        findsNothing,
      );
      expect(find.text('标签甲'), findsWidgets);
      expect(find.text('分类乙'), findsWidgets);
      expect(find.text('暂无人物'), findsNothing);

      // 点甲 → 进普通详情页，不再进关联作品页。
      await tester.tap(find.text('标签甲').first);
      await _settleUntil(
        tester,
        () => find.byType(ActressDetailPage).evaluate().isNotEmpty,
      );
      expect(find.byType(ActressDetailPage), findsOneWidget);
      expect(find.byType(ActressCategoryWorksPage), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('关联作品页', () {
    testWidgets('本地（分类＋标签）＋挂载＋在线按番号去重、总数对账', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = _tempDir();
      addTearDown(() => dir.deleteSync(recursive: true));
      final db = MemoryActressDatabase();
      final jia = await _seedPerson(
        db,
        name: '关联甲',
        works: const [
          // 标签通道命中（标签「国产」）。
          RosterFilm(code: 'AAA-001', date: '2024-01-01', category: '有码'),
          // 分类通道命中（分类「国产原创」映射到 1wk 国产）。
          RosterFilm(code: 'AAA-002', date: '2024-01-02', category: '国产原创'),
          // 两条通道都不命中：不许出现在关联列表里。
          RosterFilm(code: 'AAA-003', date: '2024-01-03', category: '无码'),
        ],
      );
      db.setWorkTagsForCode('AAA-001', const ['国产']);
      await tester.runAsync(
        () => _writeMounts(dir, [
          {'p': '/fake/m1.db', 'n': '挂载一.db', 's': 10, 'at': 1},
        ]),
      );
      final mounted = _fakeMountedService(
        dir,
        opener: (path) async => _FakeReader(const [], const {}),
        searcher: (entry, query, {offset = 0, limit = 30}) async {
          if (offset > 0) return const [];
          if (query == '关联甲') {
            return [_mountedItem('m-xyz', '关联甲 出演作品', code: 'XYZ-999')];
          }
          // findByCodes：本地番号命中挂载同番号（去重用，不出新行）。
          if (query.toUpperCase() == 'AAA-001') {
            return [_mountedItem('m-aaa', 'AAA-001 挂载份', code: 'AAA-001')];
          }
          return const [];
        },
      );
      final store = await _makeStore();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressCategoryWorksPage(
            person: jia,
            category: onewkCategoryOf('onewk:domestic')!,
            mapping: buildOnewkMapping(
              mains: const [(name: '国产原创', count: 5)],
              brands: const [],
            ),
            database: db,
            repository: _AssocRepo(),
            store: store,
            javdbClient: _FakeJavdb(
              searchResults: const [
                // 与本地 AAA-001 同番号：番号去重，不许出第二张卡。
                JavdbMovie(id: 'jm1', number: 'AAA-001', title: '在线重复份'),
              ],
            ),
            mountedMerge: mounted,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('assoc-count-line'))
                .evaluate()
                .isNotEmpty,
      );
      final countText = tester
          .widget<Text>(find.byKey(const ValueKey('assoc-count-line')))
          .data!;
      // 本地 2（AAA-001 标签＋AAA-002 分类）＋挂载 1（XYZ-999）
      // ＋在线 1（MJV 搜名 ONL-001；JavDB 的 AAA-001 是重复份）。
      expect(countText, '共 4 部（本地 2 · 挂载 1 · 在线 1）');
      expect(find.textContaining('AAA-003'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('挂载汇总', () {
    test('会话：库序流式、分类过滤、指纹随集合变', () async {
      final dir = _tempDir();
      addTearDown(() => dir.deleteSync(recursive: true));
      await _writeMounts(dir, [
        {'p': '/fake/a.db', 'n': '甲库.db', 's': 10, 'at': 1},
        {'p': '/fake/b.db', 'n': '乙库.db', 's': 20, 'at': 2},
      ]);
      final readers = <String, _FakeReader>{
        '/fake/a.db': _FakeReader(
          const [(name: '有码', count: 2), (name: '国产原创', count: 1)],
          const {
            '': [
              MountedLibraryItem(
                rowKey: 'a1',
                title: '甲库一',
                cover: '',
                category: '有码',
                rawPlay: 'https://p/a1',
                code: 'AA-001',
              ),
              MountedLibraryItem(
                rowKey: 'a2',
                title: '甲库二',
                cover: '',
                category: '国产原创',
                rawPlay: 'https://p/a2',
                code: 'AA-002',
              ),
            ],
            '有码': [
              MountedLibraryItem(
                rowKey: 'a1',
                title: '甲库一',
                cover: '',
                category: '有码',
                rawPlay: 'https://p/a1',
                code: 'AA-001',
              ),
            ],
            '国产原创': [
              MountedLibraryItem(
                rowKey: 'a2',
                title: '甲库二',
                cover: '',
                category: '国产原创',
                rawPlay: 'https://p/a2',
                code: 'AA-002',
              ),
            ],
          },
        ),
        '/fake/b.db': _FakeReader(
          const [(name: '有码', count: 1)],
          const {
            '': [
              MountedLibraryItem(
                rowKey: 'b1',
                title: '乙库一',
                cover: '',
                category: '有码',
                rawPlay: 'https://p/b1',
                code: 'BB-001',
              ),
            ],
            '有码': [
              MountedLibraryItem(
                rowKey: 'b1',
                title: '乙库一',
                cover: '',
                category: '有码',
                rawPlay: 'https://p/b1',
                code: 'BB-001',
              ),
            ],
          },
        ),
      };
      final service = _fakeMountedService(
        dir,
        opener: (path) async => readers[path],
        searcher: (entry, query, {offset = 0, limit = 30}) async => const [],
      );
      final fp1 = await service.mountsFingerprint();
      expect(fp1, isNotEmpty);

      // 全量会话：甲库两条先行、乙库一条随后；isShown 去重生效。
      final session = await service.startSession();
      final batch1 = await session.nextBatch(
        isShown: (item) => item.title == '甲库二',
      );
      expect(batch1.map((d) => d.title), ['甲库一', '乙库一']);
      await session.close();

      // 分类会话（1wk 国产）：只流命中分类的行。
      final catSession = await service.startSession(
        categoryTid: 'domestic',
        categoryNames: const ['国产原创'],
      );
      final catBatch = await catSession.nextBatch(isShown: (_) => false);
      expect(catBatch.map((d) => d.title), ['甲库二']);
      await catSession.close();

      // 取消一个挂载 → 指纹必须变（缓存键随之失效）。生产里
      // 增删挂载走存储自身的增删方法维护其进程缓存；这里
      // 改文件模拟，须换新存储实例重读（与新开页面同理）。
      await _writeMounts(dir, [
        {'p': '/fake/a.db', 'n': '甲库.db', 's': 10, 'at': 1},
      ]);
      final service2 = _fakeMountedService(
        dir,
        opener: (path) async => readers[path],
        searcher: (entry, query, {offset = 0, limit = 30}) async => const [],
      );
      final fp2 = await service2.mountsFingerprint();
      expect(fp2, isNot(fp1));
    });

    testWidgets('作品页总流含挂载行（本地之后）；取消挂载后不再出现', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = _tempDir();
      addTearDown(() => dir.deleteSync(recursive: true));
      final cacheDir = _tempDir();
      addTearDown(() => cacheDir.deleteSync(recursive: true));
      await tester.runAsync(
        () => _writeMounts(dir, [
          {'p': '/fake/m.db', 'n': '挂载库.db', 's': 10, 'at': 1},
        ]),
      );
      final db = MemoryActressDatabase();
      ActressMountedMergeService buildService() => _fakeMountedService(
        dir,
        opener: (path) async => _FakeReader(
          const [(name: '有码', count: 1)],
          {
            '': [_mountedItem('m1', '挂载作品甲', code: 'MNT-001')],
            '有码': [_mountedItem('m1', '挂载作品甲', code: 'MNT-001')],
          },
        ),
        searcher: (entry, query, {offset = 0, limit = 30}) async => const [],
      );

      Future<void> pumpPage(ActressMountedMergeService service) async {
        final store = await _makeStore();
        await tester.pumpWidget(
          MaterialApp(
            home: ActressNvkuPage(
              repository: _FixtureMissavRepo(),
              store: store,
              database: db,
              filmService: _FakeFilmService(database: db),
              javdbClient: _FakeJavdb(),
              localLibrary: WhosLocalLibrary.fromWorks(const []),
              diskCache: _tempCache(cacheDir),
              mountedMerge: service,
            ),
          ),
        );
      }

      // 默认总流（最新发布）：本地为空 → 挂载段出「挂载作品甲」。
      await pumpPage(buildService());
      await _settleUntil(
        tester,
        () => find.text('挂载作品甲').evaluate().isNotEmpty,
      );
      expect(find.text('挂载作品甲'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      NvkuEntryCache.clearForTest();

      // 取消挂载后重开：指纹变 → 缓存失效 → 挂载作品不再出现。
      await tester.runAsync(() => _writeMounts(dir, const []));
      await pumpPage(buildService());
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-chip-onewk:coded'))
                .evaluate()
                .isNotEmpty,
      );
      // 给尾段足够轮次跑完，确认挂载行始终不出现。
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(find.text('挂载作品甲'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

/// 关联页在线段假仓库：1wk 按名搜无货、回落 MJV/chaoliu
/// 按女优名搜回一部新番号作品（2026-12-01 纠正批口径）。
class _AssocRepo extends FixtureRepository {
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    // 在线 py 腿（2026-11-30 MJV 新源批后是 MJV/chaoliu 按名搜）。
    if (source == 'chaoliu' && query == '关联甲' && page == 1) {
      return CatalogPage(const [
        Drama(
          id: 'chaoliu:onl-001',
          source: 'chaoliu',
          sourceId: 'onl-001',
          title: '关联甲 在线作品',
          tags: ['ONL-001'],
        ),
      ]);
    }
    return CatalogPage(const []);
  }

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];
}

/// 甲的标签通道种子番号（setWorkTagsForCode 的键与作品 codeKey 同口径）。
const jiaWorksCodeKey = 'AAA-001';
