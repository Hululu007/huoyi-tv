// 演员库首页 1wk 分类「每类都一样、翻不了页」实证钉死例
// （2026-12-02 分类检查批）：
// 1. 点不同 1wk 分类，页面问仓库的分类 id（tid）必须各
//    不相同、摆出的作品必须各不相同（本地库为空、只剩在
//    线尾段供数时）：防的是 tid 在页面/桥层被丢弃或写死
//    后「点哪个分类都是同一批」。
// 2. 同一分类滑到底必须真发第 2 页请求（页码递增）、第
//    2 页作品追加在第 1 页之后（不整页替换、不重复第 1
//    页）；没有第 3 页时不再发请求。
// 3. 本地映射落空的分类不许拿总流冒充：本地库只有映射
//    不上任何 1wk 内容分类的作品时，'western' 必须出空
//    （等在线尾段），不许把 'coded' 总流的作品摆进
//    'western' 名下；'coded' 本人照常出总流。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_list_disk_cache.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

Future<LocalStore> _makeStore() async {
  final store = LocalStore(await SharedPreferences.getInstance());
  addTearDown(store.dispose);
  return store;
}

/// 真延时沉降（与 framework_toggle 同机制）。
Future<void> _settleUntil(
  WidgetTester tester,
  bool Function() until, {
  int rounds = 60,
}) async {
  for (var i = 0; i < rounds; i++) {
    if (until()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _FakeFilmService extends FilmLibraryService {
  _FakeFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return FilmLibraryOpenResult(
      dbPath: '/fake/MYTV/db/女优库.db',
      displayPath: 'MYTV/db/女优库.db',
      strict: true,
      total: 0,
      schema: GenericDbSchema(tables: const [], fingerprint: 'test'),
      domain: '',
    );
  }

  @override
  Future<({String key, List<(String, int)> values})> tags() async {
    return (key: 'video_tag.tag_name', values: const <(String, int)>[]);
  }
}

class _FakeJavdb extends JavdbApiClient {
  @override
  Future<List<JavdbActor>> actors({int page = 1}) async => const [];

  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async => const [];

  @override
  Future<List<JavdbMovie>> searchMovies(String query, {int page = 1}) async =>
      const [];
}

/// 按分类供数的仓库：'onewk' 每页 8 部、共 2 页，作品名
/// 与番号都带分类与页码——页面摆错分类/摆错页一眼可辨。
/// 调用全记账（source|category|page）。
class _CategoryRepo extends FixtureRepository {
  final calls = <String>[];

  static const _prefix = {'coded': 'COD', 'western': 'WES', 'domestic': 'DOM'};

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    calls.add('$source|$category|$page');
    if (source != 'onewk') return CatalogPage(const []);
    final prefix = _prefix[category] ?? 'OTH';
    return CatalogPage(
      [
        for (var i = 1; i <= 8; i++)
          Drama(
            id: 'onewk:$prefix-$page${i.toString().padLeft(2, '0')}',
            source: 'onewk',
            sourceId: '$prefix-$page${i.toString().padLeft(2, '0')}',
            title:
                '$prefix-$page${i.toString().padLeft(2, '0')} '
                '$category第$page页第$i部',
            tags: ['$prefix-$page${i.toString().padLeft(2, '0')}'],
          ),
      ],
      hasMore: page < 2,
    );
  }
}

/// 全空仓库（只记账）：验本地段行为时用，在线尾段不供数。
class _EmptyRepo extends FixtureRepository {
  final calls = <String>[];

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    calls.add('$source|$category|$page');
    return CatalogPage(const []);
  }
}

void main() {
  group('1wk 分类列表与翻页（2026-12-02 检查批）', () {
    late Directory cacheDir;
    late ActressListDiskCache diskCache;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      NvkuEntryCache.clearForTest();
      cacheDir = await Directory.systemTemp.createTemp('onewk_cat_cache');
      diskCache = ActressListDiskCache(directoryResolver: () async => cacheDir);
      await ActressMytvBind.instance.ensureBound();
    });

    tearDown(() async {
      await cacheDir.delete(recursive: true);
    });

    Future<void> pumpPage(
      WidgetTester tester, {
      required FixtureRepository repo,
      required WhosLocalLibrary localLibrary,
    }) async {
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo,
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
            localLibrary: localLibrary,
            diskCache: diskCache,
          ),
        ),
      );
    }

    Future<void> tapChip(WidgetTester tester, String rowId) async {
      final chip = find.byKey(ValueKey('nvku-chip-$rowId'));
      await tester.ensureVisible(chip);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(chip);
    }

    testWidgets('点不同分类 tid 各异、列表各异；同分类翻页递增且追加', (
      tester,
    ) async {
      final repo = _CategoryRepo();
      await pumpPage(
        tester,
        repo: repo,
        localLibrary: WhosLocalLibrary.fromWorks(const []),
      );
      // 默认 'coded'：尾段问 onewk 的 coded 第 1 页、摆 coded 作品。
      await _settleUntil(
        tester,
        () => find.textContaining('coded第1页第1部').evaluate().isNotEmpty,
      );
      expect(repo.calls, contains('onewk|coded|1'));
      expect(find.textContaining('coded第1页第1部'), findsWidgets);

      // 切 'western'：tid 换 western、列表换 western 的作品，
      // coded 的作品不许还在。
      await tapChip(tester, 'onewk:western');
      await _settleUntil(
        tester,
        () => find.textContaining('western第1页第1部').evaluate().isNotEmpty,
      );
      expect(repo.calls, contains('onewk|western|1'));
      expect(find.textContaining('western第1页第1部'), findsWidgets);
      expect(find.textContaining('coded第1页第1部'), findsNothing);

      // 切 'domestic'：同理，tid 与列表再换一家。
      await tapChip(tester, 'onewk:domestic');
      await _settleUntil(
        tester,
        () => find.textContaining('domestic第1页第1部').evaluate().isNotEmpty,
      );
      expect(repo.calls, contains('onewk|domestic|1'));
      expect(find.textContaining('domestic第1页第1部'), findsWidgets);
      expect(find.textContaining('western第1页第1部'), findsNothing);

      // 切回 'western' 翻页：滑到底必须真发第 2 页请求，
      // 第 2 页作品追加、第 1 页作品仍在（不整页替换）。
      await tapChip(tester, 'onewk:western');
      await _settleUntil(
        tester,
        () => find.textContaining('western第1页第1部').evaluate().isNotEmpty,
      );
      for (var round = 0; round < 12; round++) {
        if (repo.calls.contains('onewk|western|2')) break;
        await tester.fling(
          find.byType(ListView).first,
          const Offset(0, -600),
          1200,
        );
        await _settleUntil(
          tester,
          () => repo.calls.contains('onewk|western|2'),
          rounds: 6,
        );
      }
      expect(repo.calls, contains('onewk|western|2'));
      await _settleUntil(
        tester,
        () => find.textContaining('western第2页第1部').evaluate().isNotEmpty,
      );
      expect(find.textContaining('western第2页第1部'), findsWidgets);
      expect(find.textContaining('western第1页第1部'), findsWidgets);
      // 第 2 页已是尾页（仓库 hasMore 到第 2 页止）：再滑
      // 不许发第 3 页请求。
      await tester.fling(
        find.byType(ListView).first,
        const Offset(0, -600),
        1200,
      );
      await _settleUntil(tester, () => false, rounds: 8);
      expect(
        repo.calls.where((call) => call == 'onewk|western|3'),
        isEmpty,
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('本地映射落空的分类不拿总流冒充', (tester) async {
      final repo = _EmptyRepo();
      await pumpPage(
        tester,
        repo: repo,
        localLibrary: WhosLocalLibrary.fromWorks(const [
          WhosLocalWork(
            id: 'w-zzx001',
            title: 'ZZX-001 本地作品甲',
            code: 'ZZX-001',
            brand: 'zzx',
            cover: 'https://img.example/zzx001.jpg',
          ),
          WhosLocalWork(
            id: 'w-zzx002',
            title: 'ZZX-002 本地作品乙',
            code: 'ZZX-002',
            brand: 'zzx',
            cover: 'https://img.example/zzx002.jpg',
          ),
        ]),
      );
      // 'coded' 总流：本地作品照常出。
      await _settleUntil(
        tester,
        () => find.text('ZZX-001 本地作品甲').evaluate().isNotEmpty,
      );
      expect(find.text('ZZX-001 本地作品甲'), findsOneWidget);

      // 'western'：厂牌 zzx 映射不上任何 1wk 内容分类、
      // 本地主分类也没有——本地段必须回空，总流作品不许
      // 顶着 western 的名出现；在线尾段问桥的 tid 仍是
      // western（尾段取空就是空态）。沉降条件看界面本身
      // （总流作品从树上消失），不看调用账——调用可能在
      // 点按当拍就记上、界面还没重建，拿调用当沉降信号
      // 会读到旧树（本批实测踩过）。
      await tapChip(tester, 'onewk:western');
      await _settleUntil(
        tester,
        () => find.text('ZZX-001 本地作品甲').evaluate().isEmpty,
      );
      expect(repo.calls, contains('onewk|western|1'));
      expect(find.text('ZZX-001 本地作品甲'), findsNothing);
      expect(find.text('ZZX-002 本地作品乙'), findsNothing);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('本地库 JSON 模式分类过滤（2026-12-02 检查批）', () {
    test('只给主分类、没给厂牌时不许回总流', () async {
      final lib = WhosLocalLibrary.fromWorks(const [
        WhosLocalWork(
          id: 'w-zzx001',
          title: 'ZZX-001 本地作品甲',
          code: 'ZZX-001',
          brand: 'zzx',
          cover: 'https://img.example/zzx001.jpg',
        ),
      ]);
      // JSON 模式没有主分类数据：映射只给主分类名时筛不
      // 出来，必须回空（上层转在线尾段），不许把未过滤
      // 的总流端出来冒充该分类。
      final rows = await lib.pageAsync(
        category: '',
        videoCategories: const ['国产'],
        page: 1,
        pageSize: 30,
      );
      expect(rows, isEmpty);
      // 不带任何过滤的总流照常出（'coded' 本人口径）。
      final all = await lib.pageAsync(category: 'new', page: 1, pageSize: 30);
      expect(all.map((work) => work.id), ['w-zzx001']);
    });
  });
}
