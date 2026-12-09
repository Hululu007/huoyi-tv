import 'package:moyi/player_core.dart';
import 'package:moyi/vlc_video_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 选核契约（2026-12-01 IJK 删除后）：三核 EXO/MPV/VLC；
/// MDK 撤除——存量 'mdk' 读时映射 VLC、落盘不改写；
/// IJK 删除——存量 'ijk' 读时映射 MPV、落盘不改写。
void main() {
  test('core list is exactly exo/mpv/vlc with no ijk or mdk', () {
    expect(PlayerCore.values, [
      PlayerCore.exo,
      PlayerCore.mpv,
      PlayerCore.vlc,
    ]);
    expect(PlayerCore.values.any((core) => core.id == 'ijk'), isFalse);
    expect(PlayerCore.values.any((core) => core.id == 'mdk'), isFalse);
  });
  test('parse falls back to mpv for unknown values', () {
    expect(PlayerCore.parse('mpv'), PlayerCore.mpv);
    expect(PlayerCore.parse('exo'), PlayerCore.exo);
    expect(PlayerCore.parse(null), PlayerCore.mpv);
    expect(PlayerCore.parse('bogus'), PlayerCore.mpv);
  });

  test("parse maps stored 'mdk' to vlc (MDK removed 2026-11-30)", () {
    expect(PlayerCore.parse('mdk'), PlayerCore.vlc);
  });

  test("parse maps stored 'ijk' to mpv (IJK removed 2026-12-01)", () {
    expect(PlayerCore.parse('ijk'), PlayerCore.mpv);
    expect(PlayerCore.parse('vlc'), PlayerCore.vlc);
  });

  test('storage round-trips vlc untouched', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await PlayerCoreStorage.write(prefs, PlayerCore.vlc);
    expect(PlayerCoreStorage.read(prefs), PlayerCore.vlc);
    expect(prefs.getString(PlayerCoreStorage.key), 'vlc');
  });

  test("stored 'ijk' reads as mpv and the stored value is not rewritten",
      () async {
    SharedPreferences.setMockInitialValues({'playerCore': 'ijk'});
    final prefs = await SharedPreferences.getInstance();
    expect(PlayerCoreStorage.read(prefs), PlayerCore.mpv);
    // 读时映射不动存储：原值仍是 'ijk'，靠 parse 每次映射。
    expect(prefs.getString('playerCore'), 'ijk');
  });

  test("stored 'mdk' reads as vlc and the stored value is not rewritten",
      () async {
    SharedPreferences.setMockInitialValues({'playerCore': 'mdk'});
    final prefs = await SharedPreferences.getInstance();
    expect(PlayerCoreStorage.read(prefs), PlayerCore.vlc);
    // 读时映射不动存储：原值仍是 'mdk'，靠 parse 每次映射。
    expect(prefs.getString('playerCore'), 'mdk');
  });

  test('effectivePlayerCore follows the stored core', () {
    expect(effectivePlayerCore(stored: PlayerCore.exo), PlayerCore.exo);
    expect(effectivePlayerCore(stored: PlayerCore.mpv), PlayerCore.mpv);
    expect(effectivePlayerCore(stored: PlayerCore.vlc), PlayerCore.vlc);
  });

  test('dialog titles carry engine names', () {
    expect(PlayerCore.mpv.dialogTitle, 'MPV (media_kit)');
    expect(PlayerCore.exo.dialogTitle, 'EXO (Media3)');
    expect(PlayerCore.vlc.dialogTitle, 'VLC (libVLC)');
  });

  test('every core has a description', () {
    for (final core in PlayerCore.values) {
      expect(core.description.isNotEmpty, isTrue);
      expect(core.label.isNotEmpty, isTrue);
    }
  });

  test('options list all three cores when everything is available', () {
    final options = playerCoreOptions(exoAvailable: true);
    expect(options.length, 3);
    expect(options.map((option) => option.core), PlayerCore.values);
    expect(options.every((option) => option.enabled), isTrue);
  });

  test('options disable vlc with note when it is unavailable', () {
    final options = playerCoreOptions(
      exoAvailable: true,
      vlcAvailable: false,
      vlcDisabledNote: '本机 VLC 播放库加载失败',
    );
    final vlc = options.firstWhere((option) => option.core == PlayerCore.vlc);
    expect(vlc.enabled, isFalse);
    expect(vlc.disabledNote, '本机 VLC 播放库加载失败');
    expect(
      options
          .where((option) => option.core != PlayerCore.vlc)
          .every((option) => option.enabled),
      isTrue,
    );
  });

  test('options disable exo when it is unavailable', () {
    final options = playerCoreOptions(exoAvailable: false);
    final exo = options.firstWhere((option) => option.core == PlayerCore.exo);
    expect(exo.enabled, isFalse);
    expect(exo.disabledNote, '仅 Android 可用');
    expect(
      options
          .where((option) => option.core != PlayerCore.exo)
          .every((option) => option.enabled),
      isTrue,
    );
  });

  test('vlc handle defaults and speed tracking', () async {
    final handle = VlcPlaybackHandle();
    expect(handle.speed, 1.0);
    expect(handle.position, Duration.zero);
    expect(handle.duration, Duration.zero);
    expect(handle.playing, isFalse);
    expect(handle.completed, isFalse);
    expect(handle.positionSeconds, 0);
    expect(handle.durationSeconds, 0);
    await handle.setSpeed(1.5);
    expect(handle.speed, 1.5);
    await handle.play();
    await handle.pause();
    await handle.seek(const Duration(seconds: 10));
  });
}
