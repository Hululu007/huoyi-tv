import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/player_core.dart';
import 'package:moyi/player_core_fallback.dart';
import 'package:moyi/vlc_player_bridge.dart';
import 'package:moyi/vlc_video_pane.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放器三核契约（2026-12-01 IJK 删除后）：三核名单、存量
/// 值迁移、VLC 探活门控（置灰在 player_core_test 的 options
/// 组、这里钉探活本体与回退环跳过）、EroShort 钉站不变。
/// 本组前身是 2026-11-30 全换 OK 阵容的四核契约，IJK 相关
/// 断言随 IJK 整套删除一并摘除/改写。
void main() {
  group('三核名单', () {
    test('枚举恰为 EXO/MPV/VLC，没有 ijk 也没有 mdk', () {
      expect(PlayerCore.values, [
        PlayerCore.exo,
        PlayerCore.mpv,
        PlayerCore.vlc,
      ]);
      expect(PlayerCore.values.any((core) => core.id == 'ijk'), isFalse);
      expect(PlayerCore.values.any((core) => core.id == 'mdk'), isFalse);
    });

    test('EroShort 钉站仍钉 MPV', () {
      for (final stored in PlayerCore.values) {
        expect(
          effectivePlayerCore(stored: stored, siteId: 'jar:zakatv:EroShort'),
          PlayerCore.mpv,
        );
      }
      expect(pinnedSitePlayerCores, {'jar:zakatv:EroShort': PlayerCore.mpv});
    });

    test("落盘存的是 'ijk' 时读回 MPV（读时映射），且落盘值不改写", () async {
      SharedPreferences.setMockInitialValues({'playerCore': 'ijk'});
      final preferences = await SharedPreferences.getInstance();
      expect(PlayerCoreStorage.read(preferences), PlayerCore.mpv);
      expect(preferences.getString('playerCore'), 'ijk');
    });
  });

  group('探活本体（本机测试环境无原生库）', () {
    setUp(() {
      VlcAvailability.resetForTest();
    });

    test('VLC 探库回 false 不抛异常（非安卓/无 libvlc）', () {
      expect(VlcLibraryProbe.probeLibrary(), isFalse);
    });

    test('VlcAvailability 缓存探活结论', () async {
      expect(VlcAvailability.cachedOrNull, isNull);
      expect(await VlcAvailability.ensure(), isFalse);
      expect(VlcAvailability.cachedOrNull, isFalse);
      expect(await VlcAvailability.ensure(), isFalse);
      VlcAvailability.resetForTest();
      expect(VlcAvailability.cachedOrNull, isNull);
    });
  });

  group('回退环探活门控', () {
    test('VLC 门控时从 MPV 出发跳过 VLC：EXO → 尽', () {
      final controller = CoreFallbackController(
        start: PlayerCore.mpv,
        unavailable: const {PlayerCore.vlc},
      );
      expect(controller.advance(CoreFailureKind.other), PlayerCore.exo);
      expect(controller.advance(CoreFailureKind.other), isNull);
      // 门控的核不记尝试。
      expect(controller.attempts, [PlayerCore.mpv, PlayerCore.exo]);
      expect(controller.hasUntried, isFalse);
    });

    test('起始核本人在门控集里不被自门控（调用方自担起始核）', () {
      final controller = CoreFallbackController(
        start: PlayerCore.vlc,
        unavailable: const {PlayerCore.vlc},
      );
      expect(controller.unavailable, isEmpty);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.mpv);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.exo);
      expect(controller.advance(CoreFailureKind.other), isNull);
    });

    test('无门控时三核全环 MPV → EXO → VLC（与 player_core_fallback 组互证）', () {
      final controller = CoreFallbackController(start: PlayerCore.mpv);
      expect(controller.unavailable, isEmpty);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.exo);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.vlc);
      expect(controller.advance(CoreFailureKind.other), isNull);
    });
  });

  group('统一状态源接线', () {
    test('VlcPlayerStateFeed 镜像句柄状态，buffer 回落进度', () {
      final handle = VlcPlaybackHandle();
      final feed = VlcPlayerStateFeed(handle);
      handle.updatePosition(const Duration(seconds: 30));
      handle.updateDuration(const Duration(seconds: 120));
      handle.updatePlaying(true);
      handle.updateVideoSize(1920, 1080);
      expect(feed.position, const Duration(seconds: 30));
      expect(feed.duration, const Duration(seconds: 120));
      expect(feed.playing, isTrue);
      expect(feed.videoWidth, 1920);
      // 还没报已缓冲位置时 buffer 回落当前进度（不编造）。
      expect(feed.buffer, const Duration(seconds: 30));
      handle.updateBuffered(const Duration(seconds: 90));
      expect(feed.buffer, const Duration(seconds: 90));
    });
  });

  group('面板冒烟（非安卓测试环境）', () {
    testWidgets('VlcVideoPane 无计划时建得出（黑底占位）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VlcVideoPane(
              plan: null,
              startPosition: 0,
              autoplay: true,
              handle: VlcPlaybackHandle(),
              onCompleted: () {},
              onError: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(VlcVideoPane), findsOneWidget);
    });
  });
}
