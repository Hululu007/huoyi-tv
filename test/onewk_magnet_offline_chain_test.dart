// 1wk 磁力 → 115 离线链核对补齐（2026-12-01）：补位解析
// 字段与站方对齐（标签 span 在锚前、日期时间连写形态）、
// 详情页站方/补位磁力逐条手动提交 115 离线的接线与中文
// 回执钉死例。夹具形态照用户截图样本与本机实拉真行
// （[adn-808-c …][7.8GiB][2026-11-1713:24]、标签格在锚
// 前）造；真网实拉数字见工地报告，115 真提交待真机。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/magnet_web_sources.dart';
import 'package:moyi/actress/onewk_web.dart';
import 'package:moyi/cloud_drive/cloud_115_offline.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart' show CloudDirectLink;
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

const _adnMagnetId =
    'bWFnbmV0Oj94dD11cm46YnRpaDoxRTA2QTZCNDBDMjc5QzVEQTA5MzEwMzFDREJCQkQx'
    'Nzg2NDYyNDVGJmFtcDtkbj1bamF2bGlzdC5tZV0=';
const _adnMagnetUrl =
    'magnet:?xt=urn:btih:1E06A6B40C279C5DA0931031CDBBBD178646245F'
    '&dn=[javlist.me]';
const _ssisMagnetId =
    'bWFnbmV0Oj94dD11cm46YnRpaDo3Q0VBOEU3NTAxN0M2MTg0NjFGNDU1OEI3NEMwOUZG'
    'QzMzRDA2RTk4JmFtcDtkbj1bamF2bGlzdC5tZV0=';

/// 截图形态的磁力地址表：标签格（span 字幕/高清）在锚前、
/// 锚文本 [名][大小][日期]、日期与时间无空格连写
/// （2026-11-1713:24）、行尾复制钮。
const _magnetTableHtml = '''
<table id="Magnet-cont" border="1">
<h2>磁力地址:</h2>
<tr><td>标签</td><td>磁力地址</td><td style="white-space: nowrap;"></td></tr>
<tr><td><span class="MagnetSpan1">字幕</span></td><td><a id="$_adnMagnetId" href="" target="_blank">[adn-808-c毎日僕の家にやってくる美少女][7.8GiB][2026-11-1713:24]</a></td><input type="text" id="$_adnMagnetId" value="" class="hidden2"><td><button class="SkuButton">复制</button></td></tr>
<tr><td><span class="MagnetSpan1">字幕</span><span class="MagnetSpan2">高清</span></td><td><a id="$_ssisMagnetId" href="" target="_blank">[SSIS-123_FHD_CH][5.43GB][2022-12-31]</a></td><input type="text" id="$_ssisMagnetId" value="" class="hidden2"><td><button class="SkuButton">复制</button></td></tr>
</table>
''';

void main() {
  group('补位解析字段与站方对齐（截图形态夹具）', () {
    test('标签在锚前照样带出：字幕/高清进 tags、不再全丢', () {
      final links = onewkMagnetsOf(_magnetTableHtml);
      expect(links, hasLength(2));
      expect(links[0].tags, ['字幕']);
      expect(links[1].tags, ['字幕', '高清']);
    });

    test('日期时间连写形态：[2026-11-1713:24] 解出 20261117', () {
      final links = onewkMagnetsOf(_magnetTableHtml);
      final adn = links.first;
      expect(adn.url, _adnMagnetUrl);
      expect(adn.name, startsWith('adn-808-c'));
      expect(adn.sizeLabel, '7.8GiB');
      expect(adn.date, '20261117');
      expect(adn.metaLabel, contains('2026-11-17'));
      expect(adn.metaLabel, contains('字幕'));
      expect(adn.metaLabel, contains('7.8GiB'));
      final ssis = links[1];
      expect(ssis.name, 'SSIS-123_FHD_CH');
      expect(ssis.sizeLabel, '5.43GB');
      expect(ssis.date, '20221231');
    });

    test('全程：按番号查→认亲→解出带标签的磁力', () async {
      Future<String> fetch(String url) async {
        if (url == '$onewkBaseUrl/search.php') {
          return '<form><input type="hidden" name="code" value="1796127048">'
              '<input type="hidden" name="hash" value="abcdef0123456789"></form>';
        }
        if (url.contains('/search.php')) {
          return '<div class="post grid"><a href="/c/xyzABC==">t</a>'
              '<span class="time">ADN-808</span></div>';
        }
        if (url.contains('/c/')) return _magnetTableHtml;
        throw StateError('未预期的网址：$url');
      }

      final links = await onewkMagnetsForCode(fetch, 'ADN-808');
      expect(links, hasLength(2));
      expect(links.first.tags, ['字幕']);
      expect(links.first.date, '20261117');
    });
  });

  group('详情页逐条提交 115 离线', () {
    const frameChannel = MethodChannel('moyi/frame_extractor');
    setUpAll(() {
      SourceSite.importedSites['onewk'] = const SourceSite(
        'onewk',
        '🔞1wk',
        '',
        section: SourceSite.sectionVideo,
        origin: SourceSite.originBuiltin,
        importType: 'py',
      );
    });
    tearDownAll(() {
      SourceSite.importedSites.remove('onewk');
    });
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(frameChannel, (_) async => null);
    });

    const magnet1 = MagnetLink(
      name: 'ADN-808-c',
      url:
          'magnet:?xt=urn:btih:1111111111111111111111111111111111111111',
      sizeLabel: '7.8GiB',
      date: '20261117',
      tags: ['字幕'],
    );
    const magnet2 = MagnetLink(
      name: 'ADN-808',
      url:
          'magnet:?xt=urn:btih:2222222222222222222222222222222222222222',
      sizeLabel: '5.43GB',
      date: '20261110',
    );

    Future<void> pumpDetail(
      WidgetTester tester, {
      required Drama drama,
      required List<MagnetLink> detailMagnets,
      Pan115Gateway? gateway,
      Future<List<MagnetWebHit>> Function(String code)? webLoader,
    }) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = LocalStore(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        MaterialApp(
          home: DetailScreen(
            drama: drama,
            repository: _DetailRepository(detailMagnets),
            store: store,
            pan115Gateway: gateway,
            localMagnetLoader: (code) async => const [],
            webMagnetLoader: webLoader ?? (code) async => const [],
            javdbStillsClient: JavdbApiClient(
              fetch: (url) async =>
                  jsonEncode({'success': true, 'data': {'movies': []}}),
            ),
          ),
        ),
      );
    }

    Future<bool> waitFor(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (finder.evaluate().isNotEmpty) return true;
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
        await tester.pump(const Duration(milliseconds: 100));
      }
      return false;
    }

    const stationDrama = Drama(
      id: 'onewk:ADN-808',
      source: 'onewk',
      sourceId: 'ADN-808',
      title: 'ADN-808 样本',
      episodes: 1,
    );

    testWidgets('站方区：点第二条离线钮直提该条＋中文回执（自动提交仍只提第一条）', (
      tester,
    ) async {
      final gateway = _FakePan115Gateway(loggedIn: true);
      await pumpDetail(
        tester,
        drama: stationDrama,
        detailMagnets: const [magnet1, magnet2],
        gateway: gateway,
      );
      // 自动离线先行：候选第一条被自动提交（既有口径不改）。
      expect(await waitFor(tester, find.textContaining('已提交 115 离线')), isTrue);
      expect(gateway.submitCalls, [magnet1.url]);
      // 手动点第二条的行尾离线钮：直提第二条并给回执。
      final realButton = find.byKey(
        ValueKey('station-magnet-offline-${magnet2.url}'),
      );
      expect(await waitFor(tester, realButton), isTrue);
      await tester.tap(realButton);
      expect(await waitFor(tester, find.text('已提交 115 离线下载')), isTrue);
      expect(gateway.submitCalls, [magnet1.url, magnet2.url]);
      expect(
        gateway.recordedHashes,
        contains(pan115InfoHashOf(magnet2.url)),
      );
    });

    testWidgets('站方区：未登录点离线钮先引导登录、不提交', (tester) async {
      final gateway = _FakePan115Gateway(loggedIn: false);
      await pumpDetail(
        tester,
        drama: stationDrama,
        detailMagnets: const [magnet1],
        gateway: gateway,
      );
      final button = find.byKey(
        ValueKey('station-magnet-offline-${magnet1.url}'),
      );
      expect(await waitFor(tester, button), isTrue);
      await tester.tap(button);
      expect(
        await waitFor(
          tester,
          find.text('115 未登录：请先到网盘页登录 115，再回来提交离线'),
        ),
        isTrue,
      );
      expect(gateway.submitCalls, isEmpty);
    });

    testWidgets('站方区：已提交过的条目再点只回执不重提', (tester) async {
      final gateway = _FakePan115Gateway(loggedIn: true)
        ..seedSubmitted(pan115InfoHashOf(magnet1.url));
      await pumpDetail(
        tester,
        drama: stationDrama,
        detailMagnets: const [magnet1],
        gateway: gateway,
      );
      final button = find.byKey(
        ValueKey('station-magnet-offline-${magnet1.url}'),
      );
      expect(await waitFor(tester, button), isTrue);
      await tester.tap(button);
      expect(
        await waitFor(tester, find.text('这条磁力已经提交过 115 离线了')),
        isTrue,
      );
      expect(gateway.submitCalls, isEmpty);
    });

    testWidgets('站方区：无 115 网关时不出离线钮（只有复制钮）', (tester) async {
      await pumpDetail(
        tester,
        drama: stationDrama,
        detailMagnets: const [magnet1],
      );
      expect(
        await waitFor(
          tester,
          find.byKey(const ValueKey('station-magnets-section')),
        ),
        isTrue,
      );
      expect(
        find.byKey(ValueKey('station-magnet-offline-${magnet1.url}')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('station-magnet-copy-${magnet1.url}')),
        findsOneWidget,
      );
    });

    testWidgets('补位区：点第二条离线钮直提该条＋中文回执', (tester) async {
      final gateway = _FakePan115Gateway(loggedIn: true);
      const hit1 = MagnetWebHit(
        sourceId: 'onewk',
        sourceLabel: '1wk',
        link: magnet1,
      );
      const hit2 = MagnetWebHit(
        sourceId: 'onewk',
        sourceLabel: '1wk',
        link: magnet2,
      );
      await pumpDetail(
        tester,
        drama: const Drama(
          id: 'zakatv:ADN-808',
          source: 'zakatv',
          sourceId: 'ADN-808',
          title: 'ADN-808 样本',
          episodes: 1,
        ),
        detailMagnets: const [],
        gateway: gateway,
        webLoader: (code) async => const [hit1, hit2],
      );
      expect(await waitFor(tester, find.textContaining('已提交 115 离线')), isTrue);
      expect(gateway.submitCalls, [magnet1.url]);
      final button = find.byKey(ValueKey('web-magnet-offline-${magnet2.url}'));
      expect(await waitFor(tester, button), isTrue);
      await tester.tap(button);
      expect(await waitFor(tester, find.text('已提交 115 离线下载')), isTrue);
      expect(gateway.submitCalls, [magnet1.url, magnet2.url]);
    });
  });
}

class _DetailRepository extends FixtureRepository {
  _DetailRepository(this.magnets);

  final List<MagnetLink> magnets;

  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail(
    drama,
    [Episode({'id': 'e1', 'title': '预览', 'currentEpisode': 1}, 1)],
    magnets: magnets,
  );
}

class _FakePan115Gateway implements Pan115Gateway {
  _FakePan115Gateway({required this.loggedIn});

  final bool loggedIn;
  final submitCalls = <String>[];
  final recordedHashes = <String>[];
  final _submitted = <String>{};

  void seedSubmitted(String hash) => _submitted.add(hash);

  @override
  Future<bool> isLoggedIn() async => loggedIn;

  @override
  Future<CloudDriveFile?> findFileByCode(String code) async => null;

  @override
  Future<CloudDirectLink?> directLink(CloudDriveFile file) async =>
      const CloudDirectLink(url: 'https://cdn.example.com/v.mp4');

  @override
  Future<List<Pan115OfflineTask>> listOfflineTasks() async => const [];

  @override
  Future<bool> submitOffline(String url) async {
    submitCalls.add(url);
    return true;
  }

  @override
  Future<Set<String>> submittedHashes() async => {..._submitted};

  @override
  Future<void> recordSubmitted(String hash) async {
    recordedHashes.add(hash);
    _submitted.add(hash);
  }
}
