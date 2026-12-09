// 详情内播定版（2026-12-09）：详情起源播放一律详情页内嵌，
// 不推播放器页——
// 1. 主详情页两种播放器偏好（guo/xigua，覆盖装保留的 xigua
//    偏好是原跳页根因）点播都内嵌、无路由推送、无 xigua 页；
// 2. 跨站换线（耗尽回调）与重试重探换的线路内嵌播，断点
//    作用域按宿主作品；
// 3. 115 直达内嵌播（本页集数为空时播区照样出）；
// 4. 挂载库详情点集 / 磁力 P2P 内嵌播；
// 5. 片库详情点正片内嵌播；
// 6. 海阔 play 路由：detail 标记缺失时页面形态/选集上下文
//    兜底内嵌，纯列表仍推页。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_magnet_enrich.dart';
import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/actress/mounted_library.dart';
import 'package:moyi/actress/mounted_library_detail_page.dart';
import 'package:moyi/cloud_drive/cloud_115_offline.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/miniapp/haikuo/haikuo_runner_page.dart';
import 'package:moyi/miniapp/haikuo/haikuo_runtime_html.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:moyi/resume_playback.dart';
import 'package:moyi/xigua/xigua_player_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

class _LoopbackRepository extends RouteRepository {
  @override
  Future<String> cover(Drama drama, {bool force = false}) async => '';

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    bool adBlock = true,
    int quality = 0,
    int route = 0,
  }) async {
    final plan = await super.resolve(
      drama,
      episode,
      adBlock: adBlock,
      quality: quality,
      route: route,
    );
    return plan.withUrl(
      plan.url.replaceFirst('https://media.test', 'http://127.0.0.1'),
    );
  }
}

class _EmptyDetailRepository extends _LoopbackRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail(drama, const []);
}

class _FakeChain extends ActressPlayChain {
  _FakeChain({required super.repository, required super.store, required super.avId});

  @override
  Future<ActressPlayCandidate?> nextPlayable({
    required int profileEpoch,
    bool Function()? shouldStop,
  }) async => null;
}

class _Ready115Gateway implements Pan115Gateway {
  @override
  Future<bool> isLoggedIn() async => true;

  @override
  Future<CloudDriveFile?> findFileByCode(String code) async =>
      const CloudDriveFile(
        id: 'file-1',
        name: 'ABC-123.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );

  @override
  Future<CloudDirectLink?> directLink(CloudDriveFile file) async =>
      const CloudDirectLink(url: 'http://127.0.0.1/pan115.m3u8');

  @override
  Future<List<Pan115OfflineTask>> listOfflineTasks() async => const [];

  @override
  Future<bool> submitOffline(String url) async => false;

  @override
  Future<Set<String>> submittedHashes() async => const {};

  @override
  Future<void> recordSubmitted(String hash) async {}
}

/// 磁力行测试网关：进页时网盘无文件（磁力区照常出、自动
/// 提交试一次失败），之后文件「出现」——点磁力行走 115 结论
/// playable，断言内嵌播 pan115:magnet 详情。
class _Magnet115Gateway extends _Ready115Gateway {
  var _fileReady = false;

  @override
  Future<CloudDriveFile?> findFileByCode(String code) async =>
      _fileReady ? super.findFileByCode(code) : null;

  @override
  Future<bool> submitOffline(String url) async {
    _fileReady = true;
    return false;
  }
}

class _P2pLauncher extends MagnetLineLauncher {
  _P2pLauncher()
    : super(
        engineReady: () async => true,
        clientProvider: () async => null,
        gateway: null,
      );

  @override
  Future<MagnetLineOutcome> play({
    required String code,
    required List<String> magnetUrls,
    void Function(String status)? onStatus,
  }) async => MagnetLineOutcome.p2p('http://127.0.0.1/p2p.m3u8');
}

class _PushCounter extends NavigatorObserver {
  var pushes = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushes++;
    super.didPush(route, previousRoute);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const frameChannel = MethodChannel('moyi/frame_extractor');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    messenger.setMockMethodCallHandler(frameChannel, (_) async => null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(frameChannel, null);
  });

  Future<void> settle(WidgetTester tester, [int rounds = 16]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> settleDispose(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await settle(tester, 4);
  }

  void usePhone(WidgetTester tester) {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  for (final pref in ['guo', 'xigua']) {
    testWidgets('详情点播内嵌不推页（播放器偏好 $pref）', (tester) async {
      usePhone(tester);
      SharedPreferences.setMockInitialValues({'player': pref});
      final store = LocalStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
      expect(store.player, pref);
      final observer = _PushCounter();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          navigatorObservers: [observer],
          home: DetailScreen(
            drama: FixtureRepository.free,
            repository: _LoopbackRepository(),
            store: store,
            playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
            videoBuilder: (controls) => controls,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pushesBefore = observer.pushes;
      await tester.tap(find.byKey(const ValueKey('detail-poster-play')));
      await settle(tester);
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(find.byType(XiguaPlayerScreen), findsNothing);
      expect(find.byType(DetailScreen), findsOneWidget);
      final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
      expect(player.embedded, isTrue);
      // 没有推出任何新路由（播放器页）。
      expect(observer.pushes, pushesBefore);
      await settleDispose(tester);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('跨站换线与重试重探都内嵌播、断点按宿主', (tester) async {
    usePhone(tester);
    SharedPreferences.setMockInitialValues({'player': 'xigua'});
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    DramaDetail cross(String source) => DramaDetail(
      Drama(id: '$source:1', source: source, title: '跨站线路 $source'),
      [
        Episode({
          'id': 'http://127.0.0.1/$source.m3u8',
          'title': '正片',
          'direct': true,
        }, 1),
      ],
    );
    final observer = _PushCounter();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        navigatorObservers: [observer],
        home: DetailScreen(
          drama: FixtureRepository.free,
          repository: _LoopbackRepository(),
          store: store,
          nextLineOnExhausted: () async =>
              (detail: cross('crossa'), episodeIndex: 0),
          onRetryProbe: () async =>
              (detail: cross('crossb'), episodeIndex: 0),
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pushesBefore = observer.pushes;
    await tester.tap(find.byKey(const ValueKey('detail-poster-play')));
    await settle(tester);
    var player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.embedded, isTrue);
    expect(player.onPlaybackExhausted, isNotNull);

    // 模拟播中耗尽：换到跨站线路，仍在本页内嵌。
    player.onPlaybackExhausted!(
      tester.element(find.byType(PlayerScreen)),
    );
    await settle(tester);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.embedded, isTrue);
    expect(player.detail.drama.source, 'crossa');
    expect(
      player.resumeScopeId,
      resumeScopeId(
        FixtureRepository.free.source,
        FixtureRepository.free.id,
      ),
    );
    expect(find.byType(DetailScreen), findsOneWidget);
    expect(observer.pushes, pushesBefore);

    // 报错屏重试：重探换新线，仍内嵌且回报已换线。
    expect(player.onRetryProbe, isNotNull);
    final retried = await player.onRetryProbe!(
      tester.element(find.byType(PlayerScreen)),
    );
    await settle(tester);
    expect(retried, isTrue);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.detail.drama.source, 'crossb');
    expect(player.embedded, isTrue);
    expect(observer.pushes, pushesBefore);
    await settleDispose(tester);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('115 直达内嵌播（本页无集数、xigua 偏好）', (tester) async {
    usePhone(tester);
    SharedPreferences.setMockInitialValues({'player': 'xigua'});
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    const drama = Drama(
      id: 'local:ABC-123',
      source: 'local',
      sourceId: 'ABC-123',
      title: 'ABC-123 测试作品',
    );
    final repository = _EmptyDetailRepository();
    final observer = _PushCounter();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        navigatorObservers: [observer],
        home: DetailScreen(
          drama: drama,
          repository: repository,
          store: store,
          pan115Gateway: _Ready115Gateway(),
          localMagnetLoader: (_) async => const [],
          webMagnetLoader: (_) async => const [],
          codeLineChainBuilder: (avId) =>
              _FakeChain(repository: repository, store: store, avId: avId),
          codeLineOnlineProbe: (_) async => null,
          codeLineSlowProbe: (_, _) async => null,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    // 等 115 文件就绪（海报点按落 115 线路）。
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find
          .byKey(const ValueKey('detail-poster-play'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    await settle(tester, 8);
    final pushesBefore = observer.pushes;
    await tester.tap(find.byKey(const ValueKey('detail-poster-play')));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byType(XiguaPlayerScreen), findsNothing);
    final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.embedded, isTrue);
    expect(player.detail.drama.source, 'pan115');
    expect(player.resumeScopeId, resumeScopeId(drama.source, drama.id));
    expect(find.byType(DetailScreen), findsOneWidget);
    expect(observer.pushes, pushesBefore);
    await settleDispose(tester);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('详情磁力行点播内嵌（115 结论、xigua 偏好）', (tester) async {
    usePhone(tester);
    SharedPreferences.setMockInitialValues({'player': 'xigua'});
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    const drama = Drama(
      id: 'local:ABC-123',
      source: 'local',
      sourceId: 'ABC-123',
      title: 'ABC-123 磁力作品',
    );
    final repository = _EmptyDetailRepository();
    final observer = _PushCounter();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        navigatorObservers: [observer],
        home: DetailScreen(
          drama: drama,
          repository: repository,
          store: store,
          pan115Gateway: _Magnet115Gateway(),
          localMagnetLoader: (_) async => const [
            'magnet:?xt=urn:btih:1663f760dd9aabbccddeeff0011223344556677',
          ],
          webMagnetLoader: (_) async => const [],
          codeLineChainBuilder: (avId) =>
              _FakeChain(repository: repository, store: store, avId: avId),
          codeLineOnlineProbe: (_) async => null,
          codeLineSlowProbe: (_, _) async => null,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find
          .byKey(const ValueKey('actress-local-magnet-play'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('actress-local-magnet-play')),
      240,
      maxScrolls: 40,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester, 4);
    final pushesBefore = observer.pushes;
    await tester.tap(find.byKey(const ValueKey('actress-local-magnet-play')));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.embedded, isTrue);
    expect(player.detail.drama.id, 'pan115:magnet:${drama.id}');
    expect(player.resumeScopeId, resumeScopeId(drama.source, drama.id));
    expect(observer.pushes, pushesBefore);
    await settleDispose(tester);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('挂载库详情点集与磁力 P2P 都内嵌播', (tester) async {
    usePhone(tester);
    SharedPreferences.setMockInitialValues({'player': 'xigua'});
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    final temp = Directory.systemTemp.createTempSync();
    addTearDown(() => temp.deleteSync(recursive: true));
    final observer = _PushCounter();
    const item = MountedLibraryItem(
      rowKey: 'id:1',
      title: '挂载作品',
      cover: '',
      category: '有码',
      rawPlay: 'http://127.0.0.1/mounted.m3u8',
      code: '',
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: MountedLibraryDetailPage(
          mountPath: '/mnt/test.db',
          mountName: '测试库.db',
          item: item,
          repository: _LoopbackRepository(),
          store: store,
          overlayStore: MountedOverlayStore(
            directoryResolver: () async => temp,
          ),
          playProbe: (_) async => true,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await settle(tester, 8);
    final pushesBefore = observer.pushes;
    await tester.tap(find.byKey(const ValueKey('mounted-episode-0')));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    var player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.embedded, isTrue);
    expect(player.detail.drama.source, 'mounted');
    expect(find.byType(MountedLibraryDetailPage), findsOneWidget);
    expect(observer.pushes, pushesBefore);
    await settleDispose(tester);
    expect(tester.takeException(), isNull);

    // 磁力集：P2P 结论同样内嵌。
    const magnetItem = MountedLibraryItem(
      rowKey: 'id:2',
      title: '挂载磁力作品',
      cover: '',
      category: '有码',
      rawPlay: 'magnet:?xt=urn:btih:1663f760dd9aabbccddeeff0011223344556677',
      code: '',
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: MountedLibraryDetailPage(
          mountPath: '/mnt/test.db',
          mountName: '测试库.db',
          item: magnetItem,
          repository: _LoopbackRepository(),
          store: store,
          overlayStore: MountedOverlayStore(
            directoryResolver: () async => temp,
          ),
          magnetLauncher: _P2pLauncher(),
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await settle(tester, 8);
    final pushesBeforeMagnet = observer.pushes;
    await tester.tap(find.byKey(const ValueKey('mounted-episode-0')));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.embedded, isTrue);
    expect(player.detail.episodes.first.id, 'http://127.0.0.1/p2p.m3u8');
    expect(observer.pushes, pushesBeforeMagnet);
    await settleDispose(tester);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('片库详情点正片内嵌播（xigua 偏好）', (tester) async {
    usePhone(tester);
    tester.view.physicalSize = const Size(390, 1400);
    SharedPreferences.setMockInitialValues({'player': 'xigua'});
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    final db = MemoryActressDatabase();
    final observer = _PushCounter();
    const entry = FilmLibraryEntry(
      vodId: 'SSIS-001',
      title: '测试作品标题',
      playUrl: 'http://127.0.0.1/film.m3u8',
      code: 'SSIS-001',
      site: 'whos',
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: FilmDetailPage(
          entry: entry,
          database: db,
          repository: _LoopbackRepository(),
          store: store,
          service: FilmLibraryService(database: db),
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await settle(tester, 8);
    final pushesBefore = observer.pushes;
    await tester.tap(find.text('正片'));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byType(XiguaPlayerScreen), findsNothing);
    final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.embedded, isTrue);
    expect(find.byType(FilmDetailPage), findsOneWidget);
    expect(observer.pushes, pushesBefore);
    await settleDispose(tester);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  test('海阔路由：标记缺失时页面形态/选集上下文兜底内嵌', () {
    expect(
      resolvePlayRoute(
        fromDetail: false,
        playerActive: false,
        pageIsDetail: true,
      ),
      HaikuoPlayRoute.inline,
    );
    expect(
      resolvePlayRoute(
        fromDetail: false,
        playerActive: false,
        hasEpisodeContext: true,
      ),
      HaikuoPlayRoute.inline,
    );
    expect(
      resolvePlayRoute(fromDetail: false, playerActive: false),
      HaikuoPlayRoute.push,
    );
    expect(
      resolvePlayRoute(
        fromDetail: false,
        playerActive: true,
        pageIsDetail: true,
      ),
      HaikuoPlayRoute.deliver,
    );
    // 运行时把页面形态上报原生，详情复判放宽到无海报详情。
    expect(haikuoRuntimeHtml, contains("type: 'pageForm'"));
    expect(haikuoRuntimeHtml, contains('notifyPageForm();'));
    expect(haikuoRuntimeHtml, contains('hasSynopsis'));
  });
}
