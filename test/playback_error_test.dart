import 'package:moyi/playback_error.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('permission wins over other matches', () {
    expect(
      classifyPlaybackError('需要登录后观看，错误 401'),
      PlaybackErrorKind.permission,
    );
    expect(
      classifyPlaybackError('VIP 会员专享，试看结束'),
      PlaybackErrorKind.permission,
    );
    expect(
      classifyPlaybackError('403 Forbidden'),
      PlaybackErrorKind.permission,
    );
  });

  test('network keywords', () {
    expect(classifyPlaybackError('网络连接超时，请重试'), PlaybackErrorKind.network);
    expect(
      classifyPlaybackError('SocketException: failed host lookup'),
      PlaybackErrorKind.network,
    );
    expect(
      classifyPlaybackError('503 Service Unavailable'),
      PlaybackErrorKind.network,
    );
  });

  test('decode keywords', () {
    expect(classifyPlaybackError('解码器不支持该格式'), PlaybackErrorKind.decode);
    expect(
      classifyPlaybackError('codec not supported'),
      PlaybackErrorKind.decode,
    );
  });

  test('source keywords', () {
    expect(classifyPlaybackError('站源未返回播放地址'), PlaybackErrorKind.source);
    expect(classifyPlaybackError('取流失败 404'), PlaybackErrorKind.source);
  });

  test('unknown errors fall back to other without route suggestion', () {
    const kind = PlaybackErrorKind.other;
    expect(classifyPlaybackError('播放接收已取消'), kind);
    expect(classifyPlaybackError(''), kind);
    expect(kind.suggestRoute, isFalse);
    expect(kind.label, '播放失败');
  });

  test('route suggestion follows kind', () {
    expect(PlaybackErrorKind.source.suggestRoute, isTrue);
    expect(PlaybackErrorKind.decode.suggestRoute, isTrue);
    expect(PlaybackErrorKind.permission.suggestRoute, isTrue);
    expect(PlaybackErrorKind.network.suggestRoute, isFalse);
  });

  test('labels and suggestions are non-empty', () {
    for (final kind in PlaybackErrorKind.values) {
      expect(kind.label, isNotEmpty);
      expect(kind.suggestion, isNotEmpty);
    }
  });

  group('结构化 HTTP 状态（流代理回源状态码）', () {
    test('结构化 404 让含糊文本也归站源问题', () {
      expect(
        classifyPlaybackError('Failed to open', httpStatus: 404),
        PlaybackErrorKind.source,
      );
      expect(
        classifyPlaybackError('', httpStatus: 404),
        PlaybackErrorKind.source,
      );
    });

    test('结构化状态优先于冲突的文本', () {
      expect(
        classifyPlaybackError('网络连接超时', httpStatus: 404),
        PlaybackErrorKind.source,
      );
      expect(
        classifyPlaybackError('取流失败 404', httpStatus: 503),
        PlaybackErrorKind.network,
      );
    });

    test('状态码映射表', () {
      expect(playbackErrorKindForHttpStatus(401), PlaybackErrorKind.permission);
      expect(playbackErrorKindForHttpStatus(403), PlaybackErrorKind.permission);
      expect(playbackErrorKindForHttpStatus(404), PlaybackErrorKind.source);
      expect(playbackErrorKindForHttpStatus(410), PlaybackErrorKind.source);
      expect(playbackErrorKindForHttpStatus(400), PlaybackErrorKind.source);
      expect(playbackErrorKindForHttpStatus(408), PlaybackErrorKind.network);
      expect(playbackErrorKindForHttpStatus(429), PlaybackErrorKind.network);
      expect(playbackErrorKindForHttpStatus(500), PlaybackErrorKind.network);
      expect(playbackErrorKindForHttpStatus(200), isNull);
      expect(playbackErrorKindForHttpStatus(302), isNull);
      expect(playbackErrorKindForHttpStatus(0), isNull);
    });

    test('没给状态时回落文本匹配，行为与从前一致', () {
      expect(classifyPlaybackError('取流失败 404'), PlaybackErrorKind.source);
      expect(
        classifyPlaybackError('网络连接超时，请重试'),
        PlaybackErrorKind.network,
      );
    });

    test('缺集文案归站源，与限流文案不同类', () {
      // Go 解析层 hongguoV5NoStreamError 的文案（单集缺源）。
      expect(
        classifyPlaybackError('该集暂无播放源：源站未提供这一集的播放流，可换一集试试'),
        PlaybackErrorKind.source,
      );
      // 空包限流文案不许被归成站源问题——两类错误在呈现上分得开。
      expect(
        classifyPlaybackError('红果 App 接口未返回有效数据：设备或游客会话可能被限流，请稍后重试'),
        isNot(PlaybackErrorKind.source),
      );
    });
  });

  test('EroShort 付费墙文案归为权限而非站源', () {
    // 蜘蛛原样返回的 msg（见 JarBridge.emptyUrlFailureMessage）：
    // 「该集需要登录或购买后才能播放」含「登录」，应判权限问题，
    // 而不是被通用「未返回播放地址」盖成站源问题。
    const msg = '该集需要登录或购买后才能播放';
    final kind = classifyPlaybackError(msg);
    expect(kind, PlaybackErrorKind.permission);
    expect(kind.label, '权限问题');
    expect(kind.suggestion, contains('登录'));
  });
}
