import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'core_bridge.dart';
import 'local_store.dart';
import 'models.dart';
import 'nonvideo_content.dart';
import 'playback_queue.dart';
import 'player_screen.dart';

/// 详情页内嵌播区（挂载库详情 / 片库详情共用）：详情起源播放
/// 一律在本页内播、不推播放器页（2026-12-09 定版，与主详情页
/// [_embeddedArea] 同口径）。内嵌统一用 guo 播放器（embedded/
/// 全屏/关闭/切集回调齐全）；播放器偏好 xigua 只管非详情入口，
/// 选项本身不删。
///
/// 父级把本组件放在滚动区之上的固定头区（Column 头 + Expanded
/// 滚动区），全屏只改本组件高度、不换父级，原生画面不重挂。
/// 返回键：全屏先退全屏、非全屏关播回详情（PopScope 拦截，
/// 不弹详情页本身）。
class DetailEmbeddedPlayer extends StatefulWidget {
  const DetailEmbeddedPlayer({
    super.key,
    required this.detail,
    required this.initialIndex,
    required this.repository,
    required this.store,
    required this.onClose,
    this.initialPosition = 0,
    this.resumeScopeId,
    this.queue,
    this.onPlaybackExhausted,
    this.onRetryProbe,
    this.onPlaybackStarted,
    this.playerFactory,
    this.videoBuilder,
  });

  final DramaDetail detail;
  final int initialIndex;
  final double initialPosition;
  final String? resumeScopeId;
  final PlaybackQueue? queue;
  final AppRepository repository;
  final LocalStore store;

  /// 关播（播放器返回钮 / 非全屏返回键）：父级撤掉本组件。
  final VoidCallback onClose;
  final void Function(BuildContext)? onPlaybackExhausted;
  final Future<bool> Function(BuildContext)? onRetryProbe;
  final void Function(BuildContext, PlaybackPlan, int episodeIndex)?
  onPlaybackStarted;
  @visibleForTesting
  final Player Function()? playerFactory;
  @visibleForTesting
  final Widget Function(Widget controls)? videoBuilder;

  @override
  State<DetailEmbeddedPlayer> createState() => _DetailEmbeddedPlayerState();
}

class _DetailEmbeddedPlayerState extends State<DetailEmbeddedPlayer> {
  bool _fullscreen = false;
  late int _index = widget.initialIndex;

  @override
  Widget build(BuildContext context) {
    final episodes = widget.detail.episodes;
    if (episodes.isEmpty) return const SizedBox.shrink();
    final index = _index.clamp(0, episodes.length - 1);
    final nonVideo = nonVideoKindOfEpisode(episodes[index]) != null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_fullscreen) {
          setState(() => _fullscreen = false);
        } else {
          widget.onClose();
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          height: _fullscreen
              ? MediaQuery.sizeOf(context).height
              : nonVideo
              ? 560
              : constraints.maxWidth * 9 / 16,
          width: double.infinity,
          child: PlayerScreen(
            detail: widget.detail,
            initialIndex: widget.initialIndex.clamp(0, episodes.length - 1),
            initialPosition: widget.initialPosition,
            resumeScopeId: widget.resumeScopeId,
            queue: widget.queue,
            repository: widget.repository,
            store: widget.store,
            embedded: true,
            embeddedFullscreen: _fullscreen,
            onEmbeddedClose: widget.onClose,
            onEmbeddedFullscreen: () =>
                setState(() => _fullscreen = !_fullscreen),
            onEmbeddedIndexChanged: (value) {
              if (mounted) setState(() => _index = value);
            },
            onPlaybackExhausted: widget.onPlaybackExhausted,
            onRetryProbe: widget.onRetryProbe,
            onPlaybackStarted: widget.onPlaybackStarted,
            playerFactory: widget.playerFactory,
            videoBuilder: widget.videoBuilder,
          ),
        ),
      ),
    );
  }
}
