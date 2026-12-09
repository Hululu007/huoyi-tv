enum PlaybackErrorKind { network, source, decode, permission, other }

extension PlaybackErrorKindText on PlaybackErrorKind {
  String get label => switch (this) {
    PlaybackErrorKind.network => '网络问题',
    PlaybackErrorKind.source => '站源问题',
    PlaybackErrorKind.decode => '解码问题',
    PlaybackErrorKind.permission => '权限问题',
    PlaybackErrorKind.other => '播放失败',
  };

  String get suggestion => switch (this) {
    PlaybackErrorKind.network => '请检查网络后重试',
    PlaybackErrorKind.source => '可换一集、换线路或换源试试',
    PlaybackErrorKind.decode => '可换清晰度、换线路或换一集试试',
    PlaybackErrorKind.permission => '可能需要登录或开通权限，可换线路试试',
    PlaybackErrorKind.other => '可重试或换一集试试',
  };

  bool get suggestRoute => switch (this) {
    PlaybackErrorKind.source ||
    PlaybackErrorKind.decode ||
    PlaybackErrorKind.permission => true,
    _ => false,
  };
}

/// 结构化 HTTP 状态 → 错误分类。本机流代理把上游状态码记在流会话里，
/// 播放面出错时经桥查回（AppRepository.streamStatus），比内核错误
/// 文本可靠：文本里有没有「404」取决于内核文案，状态码是事实。
/// 返回 null 表示这个状态不单独定性（2xx/3xx/未知），回落文本匹配。
PlaybackErrorKind? playbackErrorKindForHttpStatus(int status) {
  if (status <= 0) return null;
  if (status == 401 || status == 402 || status == 403) {
    return PlaybackErrorKind.permission;
  }
  if (status == 404 || status == 410) return PlaybackErrorKind.source;
  if (status == 408 || status == 429 || status >= 500) {
    return PlaybackErrorKind.network;
  }
  if (status >= 400) return PlaybackErrorKind.source;
  return null;
}

/// 错误分类：带结构化上游状态时以状态为准，文本匹配作回落。
PlaybackErrorKind classifyPlaybackError(String message, {int httpStatus = 0}) {
  final structured = playbackErrorKindForHttpStatus(httpStatus);
  if (structured != null) return structured;
  final text = message.toLowerCase();
  if (_matches(text, const [
    '权限',
    '无权',
    '未登录',
    '登录',
    '授权',
    'vip',
    '会员',
    '试看结束',
    '401',
    '403',
    'forbidden',
    'unauthorized',
  ])) {
    return PlaybackErrorKind.permission;
  }
  if (_matches(text, const [
    '网络',
    '连接',
    '超时',
    'timeout',
    'dns',
    '无法连接',
    '断网',
    'failed host lookup',
    'socket',
    'connection refused',
    'reset by peer',
    '502',
    '503',
    '504',
  ])) {
    return PlaybackErrorKind.network;
  }
  if (_matches(text, const ['解码', '格式不支持', 'codec', '解码器', '无法解码', '渲染'])) {
    return PlaybackErrorKind.decode;
  }
  if (_matches(text, const [
    '站源',
    '未返回播放地址',
    '解析失败',
    '取流失败',
    '源站',
    '空地址',
    '无播放地址',
    '暂无播放源',
    '404',
  ])) {
    return PlaybackErrorKind.source;
  }
  return PlaybackErrorKind.other;
}

bool _matches(String text, List<String> needles) => needles.any(text.contains);
