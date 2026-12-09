// 分类恢复验收（2026-11-30 10:56 用户澄清口径）：
// 1. 可见分类集只缺「女优一览」「女优排行」两个，其余
//    （类型/发行商/VR/今日热门/中文字幕/无码流出等）都在
//    （此条钉的是 MissAV 映射数据层本体，保留不删）；
// 2. 作品页点「类型」：本地库没有这类作品时，在线段下钻
//    索引页条目补出作品列表（不许停在空态）；
// 3. 名单页三家合并：本地库＋JavDB＋在线站按名去重，
//    同名只出一张卡（本地优先），在线站独有女优真在
//    合并里出卡。
// 2026-12-01 纠正批：演员库框架换 1wk——第 2 条下钻改走
// 1wk TAG 索引、第 3 条第三家改 1wk。
// 在线取数全用假件注入，不碰真网真库。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_list_disk_cache.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/missav_categories.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

Future<void> _settleUntil(
  WidgetTester tester,
  bool Function() until, {
  int rounds = 40,
}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (until()) return;
  }
}

Future<LocalStore> _makeStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalStore(await SharedPreferences.getInstance());
  addTearDown(store.dispose);
  return store;
}

/// 假影视库服务（最小版，与 merge_home 同款）：open/tags
/// 给固定值，本地作品本体走注入的 WhosLocalLibrary。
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

/// 下钻假仓库（2026-12-01 纠正批后）：「类型」下钻走 1wk
/// TAG 索引——'onewk' 的 'idx:coded_tag' 回一个文件夹条目
/// （剧情），拿条目下钻 id 再问回一部带番号的作品；其余
/// 目录一律回空。
class _DrillRepo extends FixtureRepository {
  final pairs = <String>[];

  static const _genreSub = 'lst:tag/7';

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    pairs.add('$source|$category|$page');
    if (source != 'onewk') return CatalogPage(const []);
    if (category == 'idx:coded_tag' && page == 1) {
      return CatalogPage(const [
        Drama(
          id: 'onewk:$_genreSub',
          source: 'onewk',
          sourceId: _genreSub,
          title: '劇情',
          kind: 'folder',
          folderId: _genreSub,
        ),
      ]);
    }
    if (category == _genreSub && page == 1) {
      return CatalogPage(const [
        Drama(
          id: 'onewk:abc-123',
          source: 'onewk',
          sourceId: 'abc-123',
          title: '下钻作品甲',
          tags: ['ABC-123'],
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

/// 假 JavDB 客户端：演员榜第一页可编程，其余回空。
class _FakeJavdb extends JavdbApiClient {
  _FakeJavdb({this.actorPages = const {}});

  final Map<int, List<JavdbActor>> actorPages;

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async =>
      actorPages[page] ?? const [];

  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async => const [];
}

/// 假 1wk 名册取数（2026-12-01 纠正批）：第一段（有码女
/// 优索引）回三人（与本地同名、与 JavDB 同名、1wk 独有
/// 各一），其余段回空名单。
Future<CatalogPage> _fakeOnewkCatalog({
  required int page,
  required String category,
}) async {
  if (category != 'idx:coded_actress') return CatalogPage(const []);
  return CatalogPage(const [
    Drama(
      id: 'onewk:lst:zi-jia',
      source: 'onewk',
      sourceId: 'lst:zi-jia',
      title: '中字甲',
      kind: 'folder',
      folderId: 'lst:zi-jia',
      cover: 'https://img.example/zi.jpg',
    ),
    Drama(
      id: 'onewk:lst:zhan-wai-ding',
      source: 'onewk',
      sourceId: 'lst:zhan-wai-ding',
      title: '站外丁',
      kind: 'folder',
      folderId: 'lst:zhan-wai-ding',
      cover: 'https://img.example/ding.jpg',
    ),
    Drama(
      id: 'onewk:lst:onewk-wu',
      source: 'onewk',
      sourceId: 'lst:onewk-wu',
      title: '1wk独有戊',
      kind: 'folder',
      folderId: 'lst:onewk-wu',
      cover: 'https://img.example/wu.jpg',
    ),
  ]);
}

Future<void> _seedPerson(
  MemoryActressDatabase db, {
  required String name,
  required List<String> tags,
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
}

void main() {
  setUp(() async {
    NvkuEntryCache.clearForTest();
    // 落盘列表缓存（2026-11-30 三修批新增）是应用级单例，
    // 同文件多用例共用一个应用目录时须一并清，免串扰。
    await ActressListDiskCache.instance.clearAll();
    await ActressMytvBind.instance.ensureBound();
  });

  group('可见分类集', () {
    test('只缺女优一览/女优排行，其余 32 项都在、原序保留', () {
      final tids = [for (final c in kMissavVisibleCategories) c.tid];
      expect(tids, hasLength(32));
      expect(tids, isNot(contains('actresses')));
      expect(tids, isNot(contains('actresses/ranking')));
      for (final tid in [
        'genres',
        'makers',
        'genres/VR',
        'today-hot',
        'weekly-hot',
        'monthly-hot',
        'chinese-subtitle',
        'uncensored-leak',
        'new',
        'release',
      ]) {
        expect(tids, contains(tid), reason: tid);
      }
      // 原序保留：中文字幕仍在首位、VR 仍紧跟发行商。
      expect(tids.first, 'chinese-subtitle');
      expect(tids.indexOf('genres/VR'), tids.indexOf('makers') + 1);
      // 行构建与集合一致。
      expect(missavVisibleCategoryRow(), hasLength(32));
      expect(
        missavVisibleCategoryRow().map((c) => c.id),
        containsAll([
          'missav:genres',
          'missav:makers',
          'missav:today-hot',
        ]),
      );
      expect(
        missavVisibleCategoryRow().map((c) => c.id),
        isNot(contains('missav:actresses')),
      );
    });
  });

  group('作品页', () {
    testWidgets('点「类型」：本地为空时在线下钻补出作品', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      final repo = _DrillRepo();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo,
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
            // 本地库注入空集：任何分类本地段都为空。
            localLibrary: WhosLocalLibrary.fromWorks(const []),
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
      // 分类行是 1wk 框架：TAG 索引与排行榜在、MissAV 胶囊不在。
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:genres')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-onewk:coded')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-onewk:rank:daily')),
        findsOneWidget,
      );
      // 点「类型」（1wk TAG 索引）：本地为空 → 在线索引页
      // 下钻 → 作品出卡。
      await tester.tap(
        find.byKey(const ValueKey('nvku-chip-onewk:idx:coded_tag')),
      );
      await _settleUntil(
        tester,
        () => find.text('下钻作品甲').evaluate().isNotEmpty,
      );
      expect(find.text('下钻作品甲'), findsOneWidget);
      // 下钻真发生了：先问 1wk TAG 索引、再问条目下钻 id。
      expect(repo.pairs, contains('onewk|idx:coded_tag|1'));
      expect(repo.pairs, contains('onewk|${_DrillRepo._genreSub}|1'));
      // 不许再出误导空态文案。
      expect(find.textContaining('本地库里没有'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('名单页', () {
    testWidgets('三家合并去重：本地＋JavDB＋1wk 同名只出一张卡', (
      tester,
    ) async {
      final db = MemoryActressDatabase();
      await _seedPerson(
        db,
        name: '中字甲',
        tags: ['高清中字字幕'],
        works: const [
          RosterFilm(code: 'GZZ-001', date: '2024-01-01', category: '高清中字字幕'),
        ],
      );
      await _seedPerson(
        db,
        name: '国产乙',
        tags: ['国产'],
        works: const [
          RosterFilm(code: 'GCY-001', date: '2024-01-01', category: '国产原创'),
        ],
      );
      final javdb = _FakeJavdb(
        actorPages: {
          1: const [
            // 与本地同名：本地行代表她。
            JavdbActor(id: 'j1', name: '中字甲'),
            // 本地没有、1wk 名册里也有同名：只出一张。
            JavdbActor(id: 'j2', name: '站外丁'),
          ],
        },
      );
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
            javdbClient: javdb,
            onewkCatalog: _fakeOnewkCatalog,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('1wk独有戊').evaluate().isNotEmpty,
      );
      // 三家各就其位、同名只出一张。
      expect(find.text('中字甲'), findsOneWidget);
      expect(find.text('国产乙'), findsOneWidget);
      expect(find.text('站外丁'), findsOneWidget);
      expect(find.text('1wk独有戊'), findsOneWidget);
      // 1wk 独有卡真在（key 带名册 sourceId）。
      expect(
        find.byKey(const ValueKey('actress-onewk-person-lst:onewk-wu')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      // 头像加载的 600ms 重试定时器在假时钟里还挂着，冲
      // 掉再收尾（与 fallback_mapping 组同口径）。
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
