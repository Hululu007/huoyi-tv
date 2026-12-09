// 网盘媒体库女优专辑索引（2026-12-02 用户令）：
// - 聚合只认成人分型记录的女优名字段：一人一条、计数真数、
//   同记录同名只计一次；无女优名/空白名/普通影视演职员不进；
// - 头像优先记录里的逐人头像，缺了落她作品的封面，都缺为空；
// - 索引页搜索按名命中，点人进专辑页只出她自己的作品；
// - 墙面出「女优专辑」段，无女优记录时整段不出现。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_avatar.dart';
import 'package:moyi/actress/actress_json_fallback.dart'
    show normalizeActressJsonName;
import 'package:moyi/cloud_scrape/drive_actress_index.dart';
import 'package:moyi/cloud_scrape/drive_media_wall.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/multimedia_screen.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

const _pan115 = SourceSite('cloud:pan115', '115网盘', '');

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;
}

ScrapeRecord _record({
  required String key,
  required ScrapeKind kind,
  required int updatedAtMs,
  String code = '',
  ScrapedMeta? meta,
}) => ScrapeRecord(
  key: key,
  fileName: key,
  kind: kind,
  code: code,
  status: 'scraped',
  updatedAtMs: updatedAtMs,
  meta: meta,
  fingerprint: 'pan115|$key|$key',
);

ScrapedMeta _meta({
  required String title,
  String cover = '',
  List<String> actresses = const [],
  Map<String, String> avatars = const {},
}) => ScrapedMeta(
  title: title,
  coverUrl: cover,
  actresses: actresses,
  actressAvatars: avatars,
);

WallEntry _entry({
  required String key,
  required ScrapeKind kind,
  required int updatedAtMs,
  String code = '',
  ScrapedMeta? meta,
}) => WallEntry(
  _record(key: key, kind: kind, updatedAtMs: updatedAtMs, code: code, meta: meta),
);

/// 墙面序（更新倒序）的夹具条目集：
/// 甲女优 3 部（a1/a2/a3，a3 名单里同名写两遍）、乙女优 2 部
/// （a1/b1，头像在 b1 上）；n1 是普通影视演职员、e1 无女优
/// 名、w1 空白名，都不许进索引。
List<WallEntry> _fixtureEntries() => [
  _entry(
    key: 'pan115:n1',
    kind: ScrapeKind.normal,
    updatedAtMs: 500,
    meta: _meta(title: '电影戊', cover: 'https://img.example/n1.jpg', actresses: ['某演员']),
  ),
  _entry(
    key: 'pan115:a1',
    kind: ScrapeKind.coded,
    updatedAtMs: 400,
    code: 'SSIS-001',
    meta: _meta(
      title: '作品一',
      cover: 'https://img.example/a1.jpg',
      actresses: ['甲女优', '乙女优'],
    ),
  ),
  _entry(
    key: 'pan115:b1',
    kind: ScrapeKind.uncensored,
    updatedAtMs: 300,
    code: 'ABW-002',
    meta: _meta(
      title: '作品四',
      cover: 'https://img.example/b1.jpg',
      actresses: ['乙女优'],
      avatars: {'乙女优': 'https://img.example/ety.jpg'},
    ),
  ),
  _entry(
    key: 'pan115:a2',
    kind: ScrapeKind.coded,
    updatedAtMs: 200,
    code: 'SSIS-002',
    meta: _meta(title: '作品二', cover: 'https://img.example/a2.jpg', actresses: ['甲女优']),
  ),
  _entry(
    key: 'pan115:a3',
    kind: ScrapeKind.fc2,
    updatedAtMs: 100,
    code: 'FC2-123',
    meta: _meta(
      title: '作品三',
      cover: 'https://img.example/a3.jpg',
      actresses: ['甲女优', '甲女优'],
    ),
  ),
  _entry(
    key: 'pan115:w1',
    kind: ScrapeKind.western,
    updatedAtMs: 60,
    meta: _meta(title: '作品七', cover: 'https://img.example/w1.jpg', actresses: ['  ']),
  ),
  _entry(
    key: 'pan115:e1',
    kind: ScrapeKind.coded,
    updatedAtMs: 50,
    code: 'SSIS-003',
    meta: _meta(title: '作品六', cover: 'https://img.example/e1.jpg'),
  ),
];

/// 1×1 透明 PNG（头像假取数用：魔数与真解码都过）。
final _pngBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// 假头像解析器：内存成功账＋可控的 JavDB 按名表；字节取数
/// 一律回 1×1 PNG 并记请求地址。
class _FakeAvatar {
  _FakeAvatar({this.javdbMap = const {}});

  final Map<String, String> javdbMap;
  final requestedUrls = <String>[];
  final store = ActressAvatarStore(
    read: () async => null,
    write: (_) async {},
  );

  late final resolver = ActressAvatarResolver(
    store: store,
    javdbMapFetch: () async => javdbMap,
    chaoliuMapFetch: () async => const {},
  );

  Future<Uint8List> fetchBytes(String url) async {
    requestedUrls.add(url);
    return _pngBytes;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('女优索引聚合（纯逻辑）', () {
    test('一人多部只出一条、计数真数、无女优名与普通影视演职员不进', () {
      final index = buildDriveActressIndex(_fixtureEntries());
      expect(index.length, 2);
      // 作品数多在前：甲（3）先于乙（2）。
      expect(index[0].name, '甲女优');
      expect(index[0].count, 3);
      expect(
        [for (final w in index[0].works) w.record.key],
        ['pan115:a1', 'pan115:a2', 'pan115:a3'],
      );
      expect(index[1].name, '乙女优');
      expect(index[1].count, 2);
      expect(
        [for (final w in index[1].works) w.record.key],
        ['pan115:a1', 'pan115:b1'],
      );
    });

    test('头像优先、缺头像落她作品封面、都缺为空', () {
      final index = buildDriveActressIndex(_fixtureEntries());
      final jia = index.firstWhere((a) => a.name == '甲女优');
      final yi = index.firstWhere((a) => a.name == '乙女优');
      // 乙的头像在她第二部作品的记录上，也要捞得到且优先于封面。
      expect(yi.avatarUrl, 'https://img.example/ety.jpg');
      expect(yi.imageUrl, 'https://img.example/ety.jpg');
      expect(yi.hasRecordAvatar, isTrue);
      // 甲全程没头像：落她第一部作品的封面（聚合口径；真头
      // 像靠开页时按名补，见组件测）。
      expect(jia.avatarUrl, '');
      expect(jia.hasRecordAvatar, isFalse);
      expect(jia.coverUrl, 'https://img.example/a1.jpg');
      expect(jia.imageUrl, 'https://img.example/a1.jpg');
      // 头像封面都没有：imageUrl 为空（界面出占位，不编图）。
      final bare = buildDriveActressIndex([
        _entry(
          key: 'pan115:c1',
          kind: ScrapeKind.coded,
          updatedAtMs: 10,
          meta: _meta(title: '作品八', actresses: ['丙女优']),
        ),
      ]);
      expect(bare.single.imageUrl, '');
    });

    test('搜索按名命中', () {
      final index = buildDriveActressIndex(_fixtureEntries());
      expect(
        [for (final a in filterDriveActressIndex(index, '甲')) a.name],
        ['甲女优'],
      );
      expect(filterDriveActressIndex(index, '').length, 2);
      expect(filterDriveActressIndex(index, '丁女优'), isEmpty);
    });
  });

  group('女优索引页（组件）', () {
    testWidgets('名单/计数/搜索/点人进专辑页只出她自己的作品', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final opened = <String>[];
      final avatar = _FakeAvatar();
      await tester.pumpWidget(
        MaterialApp(
          home: DriveActressIndexPage(
            actresses: buildDriveActressIndex(_fixtureEntries()),
            onOpenEntry: (entry) => opened.add(entry.record.key),
            avatarResolver: avatar.resolver,
            avatarFetchBytes: avatar.fetchBytes,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('共 2 人'), findsOneWidget);
      expect(find.text('甲女优'), findsOneWidget);
      expect(find.text('3 部'), findsOneWidget);
      expect(find.text('乙女优'), findsOneWidget);
      expect(find.text('2 部'), findsOneWidget);
      expect(find.text('某演员'), findsNothing);

      // 搜索按名命中：只剩甲，人数行变「找到 1 人」。
      await tester.enterText(
        find.byKey(const ValueKey('drive-actress-search')),
        '甲',
      );
      await tester.pump();
      expect(find.text('找到 1 人'), findsOneWidget);
      expect(find.text('甲女优'), findsOneWidget);
      expect(find.text('乙女优'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('drive-actress-search')),
        '',
      );
      await tester.pump();
      expect(find.text('乙女优'), findsOneWidget);

      // 点甲 → 专辑页：只有她的三部，乙的作品四不在。
      await tester.tap(find.byKey(const ValueKey('drive-actress-甲女优')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('网盘里共 3 部'), findsOneWidget);
      expect(find.text('作品一'), findsOneWidget);
      expect(find.text('作品二'), findsOneWidget);
      expect(find.text('作品三'), findsOneWidget);
      expect(find.text('作品四'), findsNothing);

      // 点作品卡回宿主分发（记录 key 对上）。
      await tester.tap(find.text('作品二'));
      await tester.pump();
      expect(opened, ['pan115:a2']);
    });

    testWidgets('全量为空出诚实空态', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DriveActressIndexPage(
            actresses: const [],
            onOpenEntry: (_) {},
          ),
        ),
      );
      await tester.pump();
      expect(find.text('还没有带女优信息的刮削内容'), findsOneWidget);
    });

    testWidgets('缺记录头像的女优开页后按名补 JavDB 头像并落缓存', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final avatar = _FakeAvatar(
        javdbMap: {'甲女优': 'https://img.example/jdb-jia.jpg'},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DriveActressIndexPage(
            actresses: buildDriveActressIndex(_fixtureEntries()),
            onOpenEntry: (_) {},
            avatarResolver: avatar.resolver,
            avatarFetchBytes: avatar.fetchBytes,
          ),
        ),
      );
      // 候选链全程异步：多 pump 几轮让按名补与落账走完。
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // 甲：记录没头像 → 按名从 JavDB 表补到、取了字节、落
      // 成功账（下次直用缓存）。
      expect(
        avatar.requestedUrls,
        contains('https://img.example/jdb-jia.jpg'),
      );
      expect(
        await avatar.store.goodUrlFor(normalizeActressJsonName('甲女优')),
        'https://img.example/jdb-jia.jpg',
      );
      // 乙：记录自带头像直用，同样落账（字节可能命中进程内
      // 缓存而不经取数，故只断言成功账与图，不查请求账）。
      expect(
        await avatar.store.goodUrlFor(normalizeActressJsonName('乙女优')),
        'https://img.example/ety.jpg',
      );
      // 两张卡都已换成真头像（内存图解码出的 Image）。
      for (final name in ['甲女优', '乙女优']) {
        final card = find.byKey(ValueKey('drive-actress-$name'));
        final images = tester.widgetList<Image>(
          find.descendant(of: card, matching: find.byType(Image)),
        );
        expect(
          images.any((image) => image.image is MemoryImage),
          isTrue,
          reason: '$name 的卡应显示真头像',
        );
      }
    });
  });

  group('墙面女优专辑段（组件）', () {
    Future<void> pumpWall(
      WidgetTester tester, {
      required List<WallEntry> entries,
      ValueChanged<DriveActressEntry>? onOpenActress,
      VoidCallback? onOpenActressIndex,
    }) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final avatar = _FakeAvatar();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DriveMediaWall(
              entries: entries,
              repository: FixtureRepository(),
              onOpenEntry: (_) {},
              onOpenList: (_, _) {},
              onOpenActress: onOpenActress,
              onOpenActressIndex: onOpenActressIndex,
              avatarResolver: avatar.resolver,
              avatarFetchBytes: avatar.fetchBytes,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    /// 滚墙直到目标真进了视口（不只是被 ListView 预构建）：
    /// 矩形完整落在视口内才停，点按才有着落。
    Future<void> scrollWallUntilVisible(
      WidgetTester tester,
      Finder target,
    ) async {
      final wallList = find.byKey(const ValueKey('drive-media-wall'));
      final viewHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      for (var i = 0; i < 30; i++) {
        if (target.evaluate().isNotEmpty) {
          final rect = tester.getRect(target);
          if (rect.top >= 0 && rect.bottom <= viewHeight) return;
        }
        await tester.drag(wallList, const Offset(0, -200));
        await tester.pump();
      }
    }

    testWidgets('有女优记录出段，点头像卡回女优、点段头回索引', (tester) async {
      DriveActressEntry? tapped;
      var indexOpened = false;
      await pumpWall(
        tester,
        entries: _fixtureEntries(),
        onOpenActress: (actress) => tapped = actress,
        onOpenActressIndex: () => indexOpened = true,
      );
      final card = find.byKey(const ValueKey('wall-actress-甲女优'));
      await scrollWallUntilVisible(tester, card);
      expect(find.text('女优专辑'), findsOneWidget);
      expect(card, findsOneWidget);
      await tester.tap(card);
      await tester.pump();
      expect(tapped?.name, '甲女优');
      expect(tapped?.count, 3);
      // 段头在卡上方：往回滚到它进视口再点。
      final header = find.byKey(const ValueKey('wall-actress-header'));
      final wallList = find.byKey(const ValueKey('drive-media-wall'));
      for (var i = 0; i < 10; i++) {
        if (header.evaluate().isNotEmpty &&
            tester.getRect(header).top >= 0) {
          break;
        }
        await tester.drag(wallList, const Offset(0, 200));
        await tester.pump();
      }
      await tester.tap(header);
      await tester.pump();
      expect(indexOpened, isTrue);
    });

    testWidgets('没有带女优信息的记录时整段不出现', (tester) async {
      await pumpWall(
        tester,
        entries: [
          _entry(
            key: 'pan115:n1',
            kind: ScrapeKind.normal,
            updatedAtMs: 500,
            meta: _meta(
              title: '电影戊',
              cover: 'https://img.example/n1.jpg',
              actresses: ['某演员'],
            ),
          ),
          _entry(
            key: 'pan115:e1',
            kind: ScrapeKind.coded,
            updatedAtMs: 50,
            code: 'SSIS-003',
            meta: _meta(title: '作品六', cover: 'https://img.example/e1.jpg'),
          ),
        ],
        onOpenActress: (_) {},
        onOpenActressIndex: () {},
      );
      final wallList = find.byKey(const ValueKey('drive-media-wall'));
      for (var i = 0; i < 20; i++) {
        await tester.drag(wallList, const Offset(0, -300));
        await tester.pump();
      }
      expect(find.text('女优专辑'), findsNothing);
      expect(
        find.byKey(const ValueKey('wall-actress-header')),
        findsNothing,
      );
    });
  });

  group('网盘页贯通（组件）', () {
    late Directory docsDir;

    setUp(() async {
      docsDir = await Directory.systemTemp.createTemp('drive_actress_test');
      PathProviderPlatform.instance = _FakePathProvider(docsDir.path);
      // 后台自动队列单例的落盘库预写新鲜记录，防它在测试里
      // 真跑刮削链残留定时器（与 drive_wall_revamp_test 同口径）。
      final runnerStore = ScrapeStore.atPath(
        '${docsDir.path}/cloud_scrape_store.json',
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final (key, fingerprint) in [
        ('pan115:f1', '|pan115:f1|剧集'),
        ('pan115:e1', '|pan115:e1|仙剑 第1集.mp4'),
        ('pan115:m1', '|pan115:m1|电影A.mp4'),
        // 本测目录项 a1/b1 也预写新鲜记录：后台队列与屏内补
        // 刮都按指纹/条目 id 命中跳过，不真跑刮削链。
        ('pan115:a1', '|pan115:a1|作品一'),
        ('pan115:b1', '|pan115:b1|作品四'),
      ]) {
        await runnerStore.put(
          ScrapeRecord(
            key: key,
            fileName: key,
            kind: ScrapeKind.unknown,
            code: '',
            status: 'scraped',
            updatedAtMs: now,
            fingerprint: fingerprint,
          ),
        );
      }
    });

    tearDown(() async {
      if (await docsDir.exists()) await docsDir.delete(recursive: true);
    });

    testWidgets('墙面段头点进索引页，名单来自刮削记录', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      SharedPreferences.setMockInitialValues({});
      final localStore = LocalStore(await SharedPreferences.getInstance());
      addTearDown(localStore.dispose);
      final store = ScrapeStore.inMemory();
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.put(
        _record(
          key: 'pan115:a1',
          kind: ScrapeKind.coded,
          updatedAtMs: now - 100,
          code: 'SSIS-001',
          meta: _meta(
            title: '作品一',
            cover: 'https://img.example/a1.jpg',
            actresses: ['甲女优', '乙女优'],
          ),
        ),
      );
      await store.put(
        _record(
          key: 'pan115:b1',
          kind: ScrapeKind.uncensored,
          updatedAtMs: now,
          code: 'ABW-002',
          meta: _meta(
            title: '作品四',
            cover: 'https://img.example/b1.jpg',
            actresses: ['乙女优'],
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultimediaScreen(
              repository: _ActressFakeRepository(),
              store: localStore,
              driveSites: const [_pan115],
              onOpenDrama: (_) {},
              metadataFetcher:
                  ({required String title, String? year, String? typeHint}) async =>
                      null,
              coverFetcher: (_) async => '',
              scrapeStoreLoader: () async => store,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('drive-media-wall')), findsOneWidget);

      final wallList = find.byKey(const ValueKey('drive-media-wall'));
      final header = find.byKey(const ValueKey('wall-actress-header'));
      for (var i = 0; i < 20 && header.evaluate().isEmpty; i++) {
        await tester.drag(wallList, const Offset(0, -300));
        await tester.pump();
      }
      expect(header, findsOneWidget);
      await tester.tap(header);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // 索引页：两人都在（甲 1 部、乙 2 部），人数行对得上。
      // 断言圈在索引页内——墙面在路由下层还留着同名卡。
      final page = find.byType(DriveActressIndexPage);
      expect(page, findsOneWidget);
      expect(
        find.descendant(of: page, matching: find.text('共 2 人')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: page, matching: find.text('甲女优')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: page, matching: find.text('乙女优')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: page, matching: find.text('2 部')),
        findsOneWidget,
      );
    });
  });
}

/// 目录只回本测两条（id 与刮削记录对上，屏内补刮命中新鲜
/// 记录跳过、不真跑链）；其余源回空页。
class _ActressFakeRepository extends FixtureRepository {
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    if (source == 'cloud:pan115' && category.isEmpty && query.isEmpty) {
      return CatalogPage([
        Drama(id: 'pan115:a1', source: source, title: '作品一', kind: 'video'),
        Drama(id: 'pan115:b1', source: source, title: '作品四', kind: 'video'),
      ]);
    }
    return CatalogPage(const []);
  }
}
