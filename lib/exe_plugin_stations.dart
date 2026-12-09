/// .exe 站点插件包装载器（火蚁TV）：自有格式 FXPK/fxp1 的解析与组包、
/// staging 落盘、安装账与对账、进度/取消信号、三条注册适配
/// （py→导入式注册、jar→包专属 configId 直建 JarSiteSpec、
/// idj→转交 IdjPluginStore）。
///
/// 格式与凡人影视同源（双边 .exe 包互通）：
///
///   [魔数 4B "FXPK"][格式版本 uint16 LE = 1][头长 uint32 LE]
///   [头 JSON][载荷区][文件尾 32B 全文件 SHA-256]
///
/// 头 JSON：{pluginId, name, version, format:'fxp1', filesSha256,
/// stations:[站行], idjPlugins:[{file,id,version}]}。载荷逐段登记
/// {type: py|jar|idj|icon, name, offset, length, sha256}，offset 自
/// 文件首起算的绝对偏移。校验序钉死：魔数→版本→头长→全文件哈希→
/// 逐载荷哈希，任一不过整包拒装、不留半成品。
///
/// 另兼容 zip 存量布局（魔数 PK）：assets/stations/manifest.json +
/// assets/stations/{py,jars,icons}/，py/jar 文件必须在清单
/// filesSha256 登记且哈希相符。
///
/// 注册落点（火蚁侧）：
/// - py 站：载荷经 ImportFileStore 落盘，ImportedSiteRecord 经
///   LocalStore.syncImportedSites 登记——与普通导入站同一条恢复链，
///   跨重启自动恢复。插件托管标记＝apk_ 站 id 命名空间＋本装载器的
///   安装账索引（py 行的 SourceSite.importExt 是蜘蛛 ext、不可占用；
///   jar 行的 importExt 记 pluginId，与 idj 行同手法）。
/// - jar 站：jar 内容寻址落 `exe_plugins/_jars/<sha256>.jar`（support 下）
///   多包共引；JarSiteSpec 以包专属 configId（`exeplugin_<pluginId>`）
///   直建注册，站行直写 SourceSite.importedSites；重启靠安装账里的
///   jarStations 描述符经 [ExePluginStations.restoreJarSites] 重建。
/// - idj 区段：转交 IdjPluginStore.installBundleBytes；失败单独记账、
///   不回滚 py/jar 段；卸载时只连带卸载本包带入的，先前已装的保留。
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actress/actress_mytv_bind.dart';
import 'core_bridge.dart';
import 'idj_plugin_store.dart';
import 'import_file_store.dart';
import 'imported_site_record.dart';
import 'jar_bridge.dart';
import 'local_store.dart';
import 'models.dart';

/// .exe 包魔数（FXPK）。
const List<int> exePackageMagic = [0x46, 0x58, 0x50, 0x4B];

/// .exe 包格式版本（fxp1）。
const int exePackageFormatVersion = 1;

/// 已卸载记录偏好键（pluginId → 卸载时版本）：市场侧据此隐藏已卸载包，
/// 远程出了更高版本才重新出现（批 4 消费）。新键已在
/// local_snapshot.dart 的 globalKeys 登记。
const String huoyiExePluginUninstalledPrefsKey =
    'huoyi_exe_plugin_uninstalled';

/// 魔数嗅探结果：import_center 的分发与装载器入口共用。
enum ExePackageKind {
  /// FXPK 自有格式。
  fxp,

  /// PK zip 存量布局。
  zip,

  /// MZ 开头：真 Windows 可执行文件。
  windowsExe,

  /// 认不出。
  unknown,
}

/// 按魔数嗅探包类型（不看扩展名——juhe 摊平教训：格式判定只认魔数）。
ExePackageKind sniffExePackageKind(List<int> bytes) {
  if (bytes.length >= 4 &&
      bytes[0] == exePackageMagic[0] &&
      bytes[1] == exePackageMagic[1] &&
      bytes[2] == exePackageMagic[2] &&
      bytes[3] == exePackageMagic[3]) {
    return ExePackageKind.fxp;
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04) {
    return ExePackageKind.zip;
  }
  if (bytes.length >= 2 && bytes[0] == 0x4D && bytes[1] == 0x5A) {
    return ExePackageKind.windowsExe;
  }
  return ExePackageKind.unknown;
}

/// 站行 kind：py 载荷导入式注册。
const String exeStationKindPyImport = 'pyImport';

/// 站行 kind：jar 载荷直建 JarSiteSpec 注册。
const String exeStationKindJarImport = 'jarImport';

/// .exe 站行允许的 zone（火蚁有动态注册落点的区）。
const Set<String> exeStationZones = {'video', 'drama'};

/// .exe 拒收的 zone：小说/漫画/听书走老源格式导入、永远不做 .exe。
const Set<String> exeStationLegacyZones = {'novel', 'comic', 'audio'};

/// 站行 10 键模板全集（打包侧与装载侧共用校验的口径来源）。
const List<String> exeStationTemplateKeys = [
  'id',
  'kind',
  'name',
  'zone',
  'file',
  'contentType',
  'adult',
  'sort',
  'homeUrl',
  'ext',
];

bool _truthy(Object? value) =>
    value == true || value == 1 || value == '1' || value == 'true';

int _intOf(Object? value) =>
    value is num ? value.toInt() : int.tryParse('${value ?? ''}') ?? 0;

String _textOf(Object? value) => value?.toString().trim() ?? '';

/// 一条 .exe 站行（10 键模板校验后的定型）。
class ExeStationRow {
  const ExeStationRow({
    required this.id,
    required this.kind,
    required this.name,
    required this.zone,
    required this.contentType,
    required this.adult,
    required this.sort,
    required this.homeUrl,
    required this.ext,
    this.file = '',
    this.jarFile = '',
    this.className = '',
    this.jarMd5 = '',
    this.icon = '',
  });

  final String id;
  final String kind;
  final String name;
  final String zone;
  final String contentType;
  final bool adult;
  final int sort;
  final String homeUrl;
  final String ext;

  /// pyImport：载荷 py 文件名（包内相对名）。
  final String file;

  /// jarImport：载荷 jar 文件名（包内相对名）。
  final String jarFile;

  /// jarImport：蜘蛛类名（简单名或全名）。
  final String className;

  /// jarImport：jar 的 md5（可空）。
  final String jarMd5;

  /// 站图标载荷名（可空）。
  final String icon;

  bool get isPy => kind == exeStationKindPyImport;
  bool get isJar => kind == exeStationKindJarImport;

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'name': name,
    'zone': zone,
    'contentType': contentType,
    'adult': adult,
    'sort': sort,
    'homeUrl': homeUrl,
    'ext': ext,
    if (file.isNotEmpty) 'file': file,
    if (jarFile.isNotEmpty) 'jarFile': jarFile,
    if (className.isNotEmpty) 'className': className,
    if (jarMd5.isNotEmpty) 'jarMd5': jarMd5,
    if (icon.isNotEmpty) 'icon': icon,
  };
}

/// 站行共用校验（装载器与打包工具共用）：把一条原始站行 JSON 定型为
/// [ExeStationRow]；必填键缺失、zone 不收、kind 不支持一律抛
/// [FormatException] 带站 id 与中文原因，整包拒装——onewk 教训：
/// 极简站行缺 file 字段曾让真机装不上，宁可装前拒、不许装后坏。
///
/// 必填：id/kind/name/zone/contentType；pyImport 另须 file；
/// jarImport 另须 jarFile＋className。adult/sort/homeUrl/ext 缺省补
/// 默认值；[strictTemplate] 为真时 10 键须全在（打包侧出包前自检用，
/// jarImport 行以 jarFile 顶 file 位）。
ExeStationRow validateExeStationRow(
  Object? raw, {
  bool strictTemplate = false,
}) {
  if (raw is! Map) {
    throw const FormatException('站行不是对象，整包拒装');
  }
  final row = raw.map((key, value) => MapEntry('$key', value));
  final id = _textOf(row['id']);
  if (id.isEmpty) {
    throw const FormatException('站行缺少 id 字段，整包拒装');
  }
  final kind = _textOf(row['kind']);
  if (kind != exeStationKindPyImport && kind != exeStationKindJarImport) {
    throw FormatException('站 $id 的 kind 不支持：${kind.isEmpty ? '（空）' : kind}');
  }
  final name = _textOf(row['name']);
  if (name.isEmpty) {
    throw FormatException('站 $id 缺少名称字段，整包拒装');
  }
  final zone = _textOf(row['zone']);
  if (zone.isEmpty) {
    throw FormatException('站 $id 缺少 zone 字段，整包拒装');
  }
  if (exeStationLegacyZones.contains(zone)) {
    throw FormatException(
      '站 $id 是小说/漫画/听书站（zone=$zone）：这类站走老源格式导入、不做 .exe 插件包',
    );
  }
  if (!exeStationZones.contains(zone)) {
    throw FormatException('站 $id 的 zone 不支持：$zone（.exe 只收影视/短剧站）');
  }
  final contentType = _textOf(row['contentType']);
  if (contentType.isEmpty) {
    throw FormatException('站 $id 缺少 contentType 字段，整包拒装');
  }
  var file = '';
  var jarFile = '';
  var className = '';
  var jarMd5 = '';
  if (kind == exeStationKindPyImport) {
    file = _textOf(row['file']);
    if (file.isEmpty) {
      throw FormatException('站 $id 缺少文件字段');
    }
  } else {
    jarFile = _textOf(row['jarFile']);
    if (jarFile.isEmpty) {
      throw FormatException('站 $id 缺少 jar 文件字段');
    }
    className = _textOf(row['className']);
    if (className.isEmpty) {
      throw FormatException('站 $id 缺少 className 字段');
    }
    jarMd5 = _textOf(row['jarMd5']);
  }
  if (strictTemplate) {
    for (final key in exeStationTemplateKeys) {
      if (key == 'file' && kind == exeStationKindJarImport) continue;
      if (!row.containsKey(key)) {
        throw FormatException('站 $id 站行不完整：缺少 $key 字段（10 键模板）');
      }
    }
  }
  return ExeStationRow(
    id: id,
    kind: kind,
    name: name,
    zone: zone,
    contentType: contentType,
    adult: _truthy(row['adult']),
    sort: _intOf(row['sort']),
    homeUrl: _textOf(row['homeUrl']),
    ext: _textOf(row['ext']),
    file: file,
    jarFile: jarFile,
    className: className,
    jarMd5: jarMd5,
    icon: _textOf(row['icon']),
  );
}

/// 清单里登记的 idj 区段引用（信息性；转交以载荷段为准）。
class ExeIdjBundleRef {
  const ExeIdjBundleRef({required this.file, this.id = '', this.version = ''});

  final String file;
  final String id;
  final String version;

  factory ExeIdjBundleRef.fromJson(Map<String, dynamic> json) =>
      ExeIdjBundleRef(
        file: _textOf(json['file']),
        id: _textOf(json['id']),
        version: _textOf(json['version']),
      );
}

/// .exe 包清单（FXPK 头 JSON / zip 内 manifest.json 同形）。
class ExePluginManifest {
  const ExePluginManifest({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.stations,
    this.filesSha256 = const {},
    this.idjBundles = const [],
    this.format = 'fxp1',
  });

  final String pluginId;
  final String name;
  final String version;
  final List<ExeStationRow> stations;
  final Map<String, String> filesSha256;
  final List<ExeIdjBundleRef> idjBundles;

  /// 'fxp1'＝FXPK 自有格式；'zip'＝zip 存量布局。
  final String format;
}

/// 解析清单 JSON：pluginId/version 缺失整份抛错；站行逐条过
/// [validateExeStationRow]，任一坏行整包拒装（不跳过——坏行装出一半
/// 才是 onewk 式事故）。
ExePluginManifest parseExePluginManifest(
  String jsonText, {
  String format = 'fxp1',
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonText);
  } on FormatException {
    throw const FormatException('插件包清单不是合法 JSON');
  }
  if (decoded is! Map) {
    throw const FormatException('插件包清单不是对象');
  }
  final root = decoded.map((key, value) => MapEntry('$key', value));
  final pluginId = _textOf(root['pluginId']);
  if (pluginId.isEmpty) {
    throw const FormatException('插件包清单缺少 pluginId');
  }
  final version = _textOf(root['version']);
  if (version.isEmpty) {
    throw const FormatException('插件包清单缺少 version');
  }
  final filesSha256 = <String, String>{};
  final rawHashes = root['filesSha256'];
  if (rawHashes is Map) {
    rawHashes.forEach((key, value) {
      filesSha256['$key'] = '${value ?? ''}';
    });
  }
  final stations = <ExeStationRow>[];
  final rawStations = root['stations'];
  if (rawStations is List) {
    for (final raw in rawStations) {
      stations.add(validateExeStationRow(raw));
    }
  }
  final idjBundles = <ExeIdjBundleRef>[];
  final rawIdj = root['idjPlugins'];
  if (rawIdj is List) {
    for (final item in rawIdj) {
      if (item is Map) {
        idjBundles.add(
          ExeIdjBundleRef.fromJson(
            item.map((key, value) => MapEntry('$key', value)),
          ),
        );
      }
    }
  }
  return ExePluginManifest(
    pluginId: pluginId,
    name: _textOf(root['name']).isEmpty ? pluginId : _textOf(root['name']),
    version: version,
    stations: stations,
    filesSha256: filesSha256,
    idjBundles: idjBundles,
    format: format,
  );
}

/// 解包后的中间形态：清单＋按相对路径取载荷字节＋idj 载荷枚举。
class _ParsedPackage {
  _ParsedPackage(this.manifest, this.payloadBytesByPath, {this.idjPayloads = const {}});

  final ExePluginManifest manifest;

  /// py/jar/icon 载荷：键＝相对路径（`py/<file>`、`jars/<jarFile>`）或
  /// 图标文件名。取不到返回 null。
  final List<int>? Function(String relativePath) payloadBytesByPath;

  /// idj 载荷：键＝包内文件名，值＝.idjplugin 字节。
  final Map<String, List<int>> idjPayloads;
}

int _u16le(List<int> bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8);

int _u32le(List<int> bytes, int offset) =>
    bytes[offset] |
    (bytes[offset + 1] << 8) |
    (bytes[offset + 2] << 16) |
    (bytes[offset + 3] << 24);

/// 解析 FXPK 包：魔数→版本→头长→全文件哈希→头 JSON→逐载荷哈希。
_ParsedPackage _parseFxpPackage(List<int> bytes) {
  if (bytes.length < 10 + 32) {
    throw const FormatException('不是火蚁站点包：文件太小');
  }
  if (sniffExePackageKind(bytes) != ExePackageKind.fxp) {
    throw const FormatException('不是火蚁站点包：魔数不符');
  }
  final version = _u16le(bytes, 4);
  if (version != exePackageFormatVersion) {
    throw FormatException('站点包格式版本不支持：$version');
  }
  final headerLength = _u32le(bytes, 6);
  final headerStart = 10;
  final headerEnd = headerStart + headerLength;
  if (headerLength <= 0 || headerEnd > bytes.length - 32) {
    throw const FormatException('站点包损坏：头长度越界');
  }
  final digest = sha256.convert(bytes.sublist(0, bytes.length - 32));
  final trailer = bytes.sublist(bytes.length - 32);
  var hashOk = digest.bytes.length == trailer.length;
  if (hashOk) {
    for (var i = 0; i < trailer.length; i++) {
      if (digest.bytes[i] != trailer[i]) {
        hashOk = false;
        break;
      }
    }
  }
  if (!hashOk) {
    throw const FormatException('站点包校验失败：文件哈希不符（包已损坏或被篡改）');
  }
  final Object? headerDecoded;
  try {
    headerDecoded = jsonDecode(
      utf8.decode(bytes.sublist(headerStart, headerEnd)),
    );
  } on FormatException {
    throw const FormatException('站点包损坏：包头不是合法 JSON');
  }
  if (headerDecoded is! Map) {
    throw const FormatException('站点包损坏：包头不是对象');
  }
  final header = headerDecoded.map((key, value) => MapEntry('$key', value));
  final manifest = parseExePluginManifest(jsonEncode(header));
  final payloads = <String, List<int>>{};
  final idjPayloads = <String, List<int>>{};
  final rawPayloads = header['payloads'];
  if (rawPayloads is List) {
    for (final item in rawPayloads) {
      if (item is! Map) continue;
      final entry = item.map((key, value) => MapEntry('$key', value));
      final type = _textOf(entry['type']);
      final name = _textOf(entry['name']);
      final offset = _intOf(entry['offset']);
      final length = _intOf(entry['length']);
      final expected = _textOf(entry['sha256']);
      if (name.isEmpty || offset < 0 || length < 0) continue;
      if (offset + length > bytes.length - 32) {
        throw FormatException('站点包损坏：载荷 $name 越界');
      }
      final slice = bytes.sublist(offset, offset + length);
      if (expected.isNotEmpty &&
          sha256.convert(slice).toString() != expected) {
        throw FormatException('站点包校验失败：载荷 $name 哈希不符');
      }
      if (type == 'idj') {
        idjPayloads[name] = slice;
        continue;
      }
      final key = switch (type) {
        'py' => 'py/$name',
        'jar' => 'jars/$name',
        _ => name,
      };
      payloads[key] = slice;
    }
  }
  return _ParsedPackage(
    manifest,
    (path) => payloads[path],
    idjPayloads: idjPayloads,
  );
}

/// 解析 zip 存量布局包：manifest.json + assets/stations/…；
/// py/jar 文件必须在 filesSha256 登记且哈希相符。
_ParsedPackage _parseZipPackage(List<int> bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('不是火蚁站点包：zip 解包失败');
  }
  ArchiveFile? find(String path) {
    for (final file in archive.files) {
      if (file.name == path) return file;
    }
    return null;
  }

  ArchiveFile? findSuffix(String suffix) {
    for (final file in archive.files) {
      if (file.name.endsWith(suffix)) return file;
    }
    return null;
  }

  final manifestFile =
      find('assets/stations/manifest.json') ?? find('manifest.json');
  if (manifestFile == null) {
    throw const FormatException('站点包缺少清单 manifest.json');
  }
  final manifest = parseExePluginManifest(
    utf8.decode(manifestFile.content as List<int>),
    format: 'zip',
  );

  List<int>? bytesAt(String path) {
    final file = find(path) ?? findSuffix('/${path.split('/').last}');
    if (file == null) return null;
    return file.content as List<int>;
  }

  List<int>? checked(String relativePath) {
    final data = bytesAt('assets/stations/$relativePath');
    if (data == null) return null;
    final expected = manifest.filesSha256['assets/stations/$relativePath'];
    if (expected == null || expected.isEmpty) {
      throw FormatException('插件包未登记文件哈希：$relativePath');
    }
    if (sha256.convert(data).toString() != expected) {
      throw FormatException('插件包文件哈希不符：$relativePath');
    }
    return data;
  }

  final byPath = <String, List<int>>{};
  for (final row in manifest.stations) {
    if (row.isPy) {
      final data = checked('py/${row.file}');
      if (data == null) {
        throw FormatException('插件包缺少站 ${row.id} 的文件 ${row.file}');
      }
      byPath['py/${row.file}'] = data;
    } else if (row.isJar) {
      final data = checked('jars/${row.jarFile}');
      if (data == null) {
        throw FormatException('插件包缺少站 ${row.id} 的 jar ${row.jarFile}');
      }
      byPath['jars/${row.jarFile}'] = data;
    }
    if (row.icon.isNotEmpty) {
      final icon = bytesAt('assets/stations/icons/${row.icon}');
      if (icon != null) byPath[row.icon] = icon;
    }
  }
  final idjPayloads = <String, List<int>>{};
  for (final file in archive.files) {
    if (file.name.endsWith('.idjplugin')) {
      idjPayloads[file.name.split('/').last] = file.content as List<int>;
    }
  }
  return _ParsedPackage(
    manifest,
    (path) => byPath[path],
    idjPayloads: idjPayloads,
  );
}

/// 组一个 FXPK 包（打包工具与测试夹具共用）：头长迭代收敛（偏移写进
/// 头 JSON、头长又决定偏移，两轮内收敛）；filesSha256 按 py/<名>、
/// jars/<名> 相对路径自动补登记（idj/icon 段不登记，与凡人口径一致）。
List<int> buildFxpPackageBytes({
  required String pluginId,
  required String name,
  required String version,
  List<Map<String, dynamic>> stations = const [],
  List<({String type, String name, List<int> bytes})> payloads = const [],
}) {
  final filesSha256 = <String, String>{};
  for (final payload in payloads) {
    if (payload.type == 'py') {
      filesSha256['py/${payload.name}'] =
          sha256.convert(payload.bytes).toString();
    } else if (payload.type == 'jar') {
      filesSha256['jars/${payload.name}'] =
          sha256.convert(payload.bytes).toString();
    }
  }
  var headerLength = 0;
  late List<int> headerBytes;
  late List<Map<String, dynamic>> payloadMeta;
  for (var attempt = 0; attempt < 4; attempt++) {
    var offset = 10 + headerLength;
    payloadMeta = [];
    for (final payload in payloads) {
      payloadMeta.add({
        'type': payload.type,
        'name': payload.name,
        'offset': offset,
        'length': payload.bytes.length,
        'sha256': sha256.convert(payload.bytes).toString(),
      });
      offset += payload.bytes.length;
    }
    headerBytes = utf8.encode(
      jsonEncode({
        'pluginId': pluginId,
        'name': name,
        'version': version,
        'format': 'fxp1',
        'filesSha256': filesSha256,
        'stations': stations,
        'payloads': payloadMeta,
      }),
    );
    if (headerBytes.length == headerLength) break;
    headerLength = headerBytes.length;
  }
  final out = <int>[
    ...exePackageMagic,
    exePackageFormatVersion & 0xFF,
    (exePackageFormatVersion >> 8) & 0xFF,
    headerLength & 0xFF,
    (headerLength >> 8) & 0xFF,
    (headerLength >> 16) & 0xFF,
    (headerLength >> 24) & 0xFF,
    ...headerBytes,
  ];
  for (final payload in payloads) {
    out.addAll(payload.bytes);
  }
  out.addAll(sha256.convert(out).bytes);
  return out;
}

/// 安装阶段（向导批接 UI 时直接消费；label 是给用户看的中文阶段名）。
enum ExeInstallPhase {
  reading('读取插件包'),
  verifying('校验包完整性'),
  unpacking('解包落盘'),
  registering('注册站点'),
  done('安装完成'),
  failed('安装失败'),
  cancelled('已取消');

  const ExeInstallPhase(this.label);
  final String label;
}

/// 一次安装进度事件。
class ExeInstallProgress {
  const ExeInstallProgress({required this.phase, this.detail});

  final ExeInstallPhase phase;

  /// 失败/取消时的中文原因，其余阶段为空。
  final String? detail;

  String get label => phase.label;
}

/// 安装取消信号：置位后装载器在落盘改名前的检查点停手，staging
/// 清净、已装旧版零变化。
class ExeInstallCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;
}

/// 安装被取消时抛出（区别于失败：不带错误语义）。
class ExeInstallCancelled implements Exception {
  const ExeInstallCancelled();

  @override
  String toString() => '安装已取消';
}

/// idj 区段单个包的转交结果（与 py/jar 段分开记账）。
class ExeIdjTransferResult {
  const ExeIdjTransferResult({
    required this.pluginId,
    required this.ok,
    this.preExisting = false,
    this.error,
  });

  /// idj 插件 id（解析失败时为空串）。
  final String pluginId;
  final bool ok;

  /// 先前已装同 id 同版本：本包没带入，卸载本包时不连带卸载。
  final bool preExisting;
  final String? error;
}

/// jar 站描述符：落 installed.json，重启恢复 JarSiteSpec 注册靠它
/// （py 站靠 LocalStore 记录自恢复，不需要描述符）。
class ExeJarStation {
  const ExeJarStation({
    required this.id,
    required this.name,
    required this.className,
    required this.jarSha256,
    this.jarMd5 = '',
    this.ext = '',
    this.zone = 'video',
  });

  final String id;
  final String name;

  /// 注册用全名类名（com.github.catvod.spider.*）。
  final String className;
  final String jarSha256;
  final String jarMd5;
  final String ext;
  final String zone;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'className': className,
    'jarSha256': jarSha256,
    'jarMd5': jarMd5,
    'ext': ext,
    'zone': zone,
  };

  factory ExeJarStation.fromJson(Map<String, dynamic> json) =>
      ExeJarStation(
        id: _textOf(json['id']),
        name: _textOf(json['name']),
        className: _textOf(json['className']),
        jarSha256: _textOf(json['jarSha256']),
        jarMd5: _textOf(json['jarMd5']),
        ext: _textOf(json['ext']),
        zone: _textOf(json['zone']).isEmpty ? 'video' : _textOf(json['zone']),
      );
}

/// 一个已装包的安装账（installed.json 定型）。
class ExePluginAccount {
  ExePluginAccount(this.data);

  final Map<String, dynamic> data;

  String get pluginId => _textOf(data['pluginId']);
  String get name => _textOf(data['name']);
  String get version => _textOf(data['version']);
  String get packageSha256 => _textOf(data['packageSha256']);

  List<String> get stationIds => [
    for (final item in (data['stations'] as List? ?? const [])) '$item',
  ];

  List<String> get jarSha256s => [
    for (final item in (data['jarSha256s'] as List? ?? const [])) '$item',
  ];

  List<ExeJarStation> get jarStations => [
    for (final item in (data['jarStations'] as List? ?? const []))
      if (item is Map)
        ExeJarStation.fromJson(
          item.map((key, value) => MapEntry('$key', value)),
        ),
  ];

  List<String> get idjBroughtIn => [
    for (final item in (data['idjBroughtIn'] as List? ?? const [])) '$item',
  ];

  List<String> get idjPreExisting => [
    for (final item in (data['idjPreExisting'] as List? ?? const [])) '$item',
  ];

  int get stationCount => stationIds.length;
}

/// 一次安装的结果。
class ExePluginInstall {
  const ExePluginInstall({
    required this.manifest,
    required this.rows,
    required this.installDir,
    required this.packageSha256,
    this.idjResults = const [],
    this.idjBroughtIn = const [],
  });

  final ExePluginManifest manifest;

  /// 本次注册的 py/jar 站行。
  final List<ExeStationRow> rows;
  final Directory installDir;
  final String packageSha256;
  final List<ExeIdjTransferResult> idjResults;
  final List<String> idjBroughtIn;

  int get stationCount => rows.length;
}

/// 批量安装里单个包的结果。
class ExeBatchItemResult {
  const ExeBatchItemResult({
    required this.file,
    required this.ok,
    this.install,
    this.error,
    this.cancelled = false,
    this.skipped = false,
    this.sourceRemoved = false,
  });

  factory ExeBatchItemResult.skipped(File file) =>
      ExeBatchItemResult(file: file, ok: false, skipped: true);

  final File file;
  final bool ok;
  final ExePluginInstall? install;
  final String? error;
  final bool cancelled;

  /// 总取消后没轮到装的包。
  final bool skipped;

  /// 投放夹一路装成功后源文件已被收走（仅
  /// [ExePluginStations.installPackagesBatch] 带
  /// removeSourceOnSuccess 时才可能为 true；其余路恒 false）。
  final bool sourceRemoved;

  /// 展示名：装成才有（清单里的包名），否则为空。
  String? get name => install?.manifest.name;
}

/// 只读包头解出的包身份（投放扫描与文件关联防重共用）：不解
/// 全包、不落盘。坏包由 peekPackageHeader 抛 FormatException
/// 带中文原因。
class ExePackagePeek {
  const ExePackagePeek({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.stationCount,
  });

  final String pluginId;
  final String name;
  final String version;

  /// 站数＝清单 stations 行数＋idj 载荷段数。
  final int stationCount;
}

/// 投放夹扫描对单个文件的处置（与凡人口径一致）。
enum ExeDropStatus {
  /// 未装过：列待装，用户点装才走完整安装链。
  pending,

  /// 已装低版、投放高版：扫描时已静默装入新版并收走源文件。
  autoUpdated,

  /// 已装同版或更高版：不列待装、不动文件。
  skipped,

  /// 读头都过不了：带中文原因灰置，不挡邻包。
  unrecognized,
}

/// 投放夹里一个文件的扫描结果。
class ExeDropScanEntry {
  const ExeDropScanEntry({
    required this.file,
    required this.fileName,
    required this.status,
    this.peek,
    this.error,
  });

  final File file;
  final String fileName;
  final ExeDropStatus status;

  /// 识别成功时的包身份；无法识别时为空。
  final ExePackagePeek? peek;

  /// 无法识别的中文原因，或自动装入失败的原因（此时状态为
  /// pending，点装可重试）。
  final String? error;
}

/// 错误转用户可读中文：AppFailure/FormatException 取原文，其余给兜底。
String _userErrorText(Object error, String fallback) {
  if (error is AppFailure) return error.message;
  if (error is FormatException) return error.message;
  return fallback;
}

/// .exe 站点插件装载器：安装/卸载/对账/恢复的逻辑层（无 UI）。
///
/// 构造可注入落盘根与 idj 商店（测试用）；生产用 [instance] 单例。
/// py 注册需要 [LocalStore]：调用方传参优先，未传时用 [registryStore]
/// 回落（main.dart 启动时接线）。
class ExePluginStations {
  ExePluginStations({
    Future<Directory> Function()? supportDirectoryProvider,
    IdjPluginStore? idjStore,
    Future<Directory?> Function()? dropDirectoryProvider,
  }) : _supportDirectoryProvider = supportDirectoryProvider,
       _idjStoreOverride = idjStore,
       _dropDirectoryProvider = dropDirectoryProvider;

  static final ExePluginStations instance = ExePluginStations();

  /// py 注册的回落登记通道（main.dart 在 LocalStore 建好后接线）。
  static LocalStore? registryStore;

  final Future<Directory> Function()? _supportDirectoryProvider;
  final IdjPluginStore? _idjStoreOverride;

  /// 投放夹目录解析（测试注入）；为空走缺省实现（MYTV/plugins，
  /// 见 [dropPluginsDir]）。回 null＝投放夹不可达，扫描回空表。
  final Future<Directory?> Function()? _dropDirectoryProvider;

  IdjPluginStore get _idjStore => _idjStoreOverride ?? IdjPluginStore();

  Map<String, ExePluginAccount>? _accounts;

  /// 插件托管索引：站 id → pluginId。供选站弹窗插件区准入等消费方
  /// 同步判定（待并项接口，见批 1 报告）。
  final Map<String, String> _sitePluginIndex = {};

  /// 某站是否由 .exe 插件包托管（账号已加载后有效；启动时
  /// [restoreJarSites] 会先行加载账号）。
  bool isManagedSiteId(String siteId) => _sitePluginIndex.containsKey(siteId);

  /// 某站所属的 .exe 插件包 id；不托管返回 null。
  String? pluginIdForSiteId(String siteId) => _sitePluginIndex[siteId];

  Future<Directory> _supportDir() async {
    final provider = _supportDirectoryProvider;
    if (provider != null) return provider();
    return getApplicationSupportDirectory();
  }

  /// 装载根目录：appSupport 下的 exe_plugins。
  Future<Directory> rootDir() async {
    final support = await _supportDir();
    return Directory('${support.path}/exe_plugins');
  }

  /// 一个包的安装目录。
  Future<Directory> pluginDir(String pluginId) async {
    final root = await rootDir();
    return Directory('${root.path}/${_safeSegment(pluginId)}');
  }

  /// 内容寻址的共享 jar 文件（多包共引、引用归零才删）。
  Future<File> sharedJarFile(String jarSha256) async {
    final root = await rootDir();
    return File('${root.path}/_jars/$jarSha256.jar');
  }

  static String _safeSegment(String value) {
    final cleaned = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? '_' : cleaned;
  }

  static int _compareVersions(String a, String b) {
    List<int> parts(String v) => v
        .split('.')
        .map((part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final pa = parts(a);
    final pb = parts(b);
    final length = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < length; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }

  /// jar 行类名定型：含 '.' 视为全名原样用；简单名按 TVBox 蜘蛛
  /// 约定补 com.github.catvod.spider 前缀（与 JarSiteSpec.classNameForApi
  /// 同规则）。
  static String fullJarClassName(String className) {
    final trimmed = className.trim();
    if (trimmed.contains('.')) return trimmed;
    return 'com.github.catvod.spider.$trimmed';
  }

  /// jar 行的包专属 configId：按包隔离 JarBridge 的 jar 缓存键。
  static String configIdForPlugin(String pluginId) => 'exeplugin_$pluginId';

  Future<Map<String, ExePluginAccount>> _ensureAccountsLoaded() async {
    final cached = _accounts;
    if (cached != null) return cached;
    final accounts = <String, ExePluginAccount>{};
    final root = await rootDir();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        final file = File('${entity.path}/installed.json');
        if (!await file.exists()) continue;
        try {
          final decoded = jsonDecode(await file.readAsString());
          if (decoded is Map) {
            final account = ExePluginAccount(
              decoded.map((key, value) => MapEntry('$key', value)),
            );
            if (account.pluginId.isNotEmpty) {
              accounts[account.pluginId] = account;
            }
          }
        } catch (_) {
          // 坏账跳过：不挡其他包的恢复。
        }
      }
    }
    _accounts = accounts;
    _rebuildSiteIndex();
    return accounts;
  }

  void _rebuildSiteIndex() {
    _sitePluginIndex.clear();
    final accounts = _accounts;
    if (accounts == null) return;
    for (final account in accounts.values) {
      for (final stationId in account.stationIds) {
        _sitePluginIndex[stationId] = account.pluginId;
      }
      for (final jarStation in account.jarStations) {
        _sitePluginIndex[jarStation.id] = account.pluginId;
      }
    }
  }

  /// 全部已装包账目（按包名排序）。
  Future<List<ExePluginAccount>> listInstalled() async {
    final accounts = await _ensureAccountsLoaded();
    final list = accounts.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  /// 已卸载记录（pluginId → 卸载时版本）：市场侧隐藏判定用（批 4）。
  Future<Map<String, String>> uninstalledVersions() => _loadUninstalled();

  Future<Map<String, String>> _loadUninstalled() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(huoyiExePluginUninstalledPrefsKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (key, value) => MapEntry('$key', '${value ?? ''}'),
        );
      }
    } catch (_) {}
    return {};
  }

  Future<void> _recordUninstalled(String pluginId, String version) async {
    if (pluginId.isEmpty || version.isEmpty) return;
    final map = await _loadUninstalled();
    map[pluginId] = version;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      huoyiExePluginUninstalledPrefsKey,
      jsonEncode(map),
    );
  }

  /// 重装版本不低于卸载记录时清记录（装回来了就不再隐藏）。
  Future<void> _clearUninstalledIfNewer(
    String pluginId,
    String version,
  ) async {
    final map = await _loadUninstalled();
    final recorded = map[pluginId];
    if (recorded == null) return;
    if (_compareVersions(version, recorded) >= 0) {
      map.remove(pluginId);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        huoyiExePluginUninstalledPrefsKey,
        jsonEncode(map),
      );
    }
  }

  /// 重启恢复：读全部安装账，重建 jar 站的 JarSiteSpec 注册与站行、
  /// 重建插件托管索引。py 站由 LocalStore 的导入记录自恢复，不在此。
  /// 返回恢复的 jar 站数；jar 文件缺失的站跳过（账还在，文件回来可再恢复）。
  Future<int> restoreJarSites() async {
    final accounts = await _ensureAccountsLoaded();
    var restored = 0;
    for (final account in accounts.values) {
      for (final jarStation in account.jarStations) {
        final jarFile = await sharedJarFile(jarStation.jarSha256);
        if (!await jarFile.exists()) continue;
        _registerJarStation(
          pluginId: account.pluginId,
          station: jarStation,
          jarPath: jarFile.path,
        );
        restored++;
      }
    }
    return restored;
  }

  /// jar 站注册：JarSiteSpec 直建（包专属 configId）＋站行直写导入站表。
  /// 站行 importExt 记 pluginId 作插件托管标记（jar 播放不读此字段，
  /// 与 idj 行记插件 id 同手法）。
  void _registerJarStation({
    required String pluginId,
    required ExeJarStation station,
    required String jarPath,
  }) {
    JarBridge.register(
      JarSiteSpec(
        siteId: station.id,
        configId: configIdForPlugin(pluginId),
        name: station.name,
        className: station.className,
        jarUrl: jarPath,
        jarMd5: station.jarMd5,
        ext: station.ext,
      ),
    );
    SourceSite.importedSites[station.id] = SourceSite(
      station.id,
      station.name,
      'EXE 插件 jar · ${station.className}',
      section: station.zone == SourceSite.sectionDrama
          ? SourceSite.sectionDrama
          : SourceSite.sectionVideo,
      origin: SourceSite.originImport,
      importType: 'jar',
      importExt: pluginId,
    );
  }

  void _unregisterJarStation(String stationId) {
    JarBridge.unregister(stationId);
    SourceSite.importedSites.remove(stationId);
  }

  LocalStore? _effectiveStore(LocalStore? store) => store ?? registryStore;

  /// 从字节安装一个 .exe 包（import_center 嗅探分发走这里）：魔数分发
  /// FXPK / zip 存量两种格式，真 Windows exe 与未知格式中文拒收。
  Future<ExePluginInstall> installFromBytes(
    List<int> bytes, {
    LocalStore? store,
    void Function(ExeInstallProgress progress)? onProgress,
    ExeInstallCancelToken? cancelToken,
  }) async {
    void emit(ExeInstallPhase phase, [String? detail]) {
      onProgress?.call(ExeInstallProgress(phase: phase, detail: detail));
    }

    try {
      emit(ExeInstallPhase.verifying);
      final parsed = switch (sniffExePackageKind(bytes)) {
        ExePackageKind.fxp => _parseFxpPackage(bytes),
        ExePackageKind.zip => _parseZipPackage(bytes),
        ExePackageKind.windowsExe => throw const FormatException(
          '不是火蚁站点包：这是 Windows 程序文件，火蚁TV 无法安装',
        ),
        ExePackageKind.unknown => throw const FormatException(
          '不是火蚁站点包：无法识别此文件（不是站点插件包格式）',
        ),
      };
      final effectiveStore = _effectiveStore(store);
      if (parsed.manifest.stations.any((row) => row.isPy) &&
          effectiveStore == null) {
        throw const FormatException('站点登记通道未就绪，请重启应用后再试');
      }
      return await _installParsed(
        parsed,
        packageBytes: bytes,
        store: effectiveStore,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    } on ExeInstallCancelled {
      emit(ExeInstallPhase.cancelled);
      rethrow;
    } catch (error) {
      emit(ExeInstallPhase.failed, _userErrorText(error, '安装失败'));
      rethrow;
    }
  }

  /// 从文件安装一个 .exe 包（三路安装的汇合口之一；向导批在此接 UI）。
  Future<ExePluginInstall> installFromFile(
    File file, {
    LocalStore? store,
    void Function(ExeInstallProgress progress)? onProgress,
    ExeInstallCancelToken? cancelToken,
  }) async {
    onProgress?.call(const ExeInstallProgress(phase: ExeInstallPhase.reading));
    if (!await file.exists()) {
      onProgress?.call(
        const ExeInstallProgress(
          phase: ExeInstallPhase.failed,
          detail: '插件包文件不存在',
        ),
      );
      throw const FormatException('插件包文件不存在');
    }
    final bytes = await file.readAsBytes();
    return installFromBytes(
      bytes,
      store: store,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// 批量安装：逐包滚动、单包失败不挡后续、总取消后未轮到的包记
  /// skipped。[removeSourceOnSuccess] 是投放夹专属口径：包内容
  /// 已落进应用内部插件存放区，投放源文件装成功即收走（结果行
  /// sourceRemoved 标记），失败/取消不删、原样留着；文件关联、
  /// 仓库下载、本地选文件三路都不传此参数、永不删源文件。
  Future<List<ExeBatchItemResult>> installPackagesBatch(
    List<File> files, {
    LocalStore? store,
    ExeInstallCancelToken? cancelToken,
    void Function(int index, int total, ExeInstallProgress progress)?
    onProgress,
    bool removeSourceOnSuccess = false,
  }) async {
    final results = <ExeBatchItemResult>[];
    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      if (cancelToken?.isCancelled == true) {
        results.add(ExeBatchItemResult.skipped(file));
        continue;
      }
      try {
        final install = await installFromFile(
          file,
          store: store,
          cancelToken: cancelToken,
          onProgress: onProgress == null
              ? null
              : (progress) => onProgress(i, files.length, progress),
        );
        final removed = removeSourceOnSuccess
            ? await _removeDropSourceFile(file)
            : false;
        results.add(
          ExeBatchItemResult(
            file: file,
            ok: true,
            install: install,
            sourceRemoved: removed,
          ),
        );
      } on ExeInstallCancelled {
        results.add(
          ExeBatchItemResult(
            file: file,
            ok: false,
            cancelled: true,
            error: '已取消',
          ),
        );
      } catch (error) {
        results.add(
          ExeBatchItemResult(
            file: file,
            ok: false,
            error: _userErrorText(error, '安装失败'),
          ),
        );
      }
    }
    return results;
  }

  Future<ExePluginInstall> _installParsed(
    _ParsedPackage parsed, {
    required List<int> packageBytes,
    required LocalStore? store,
    void Function(ExeInstallProgress progress)? onProgress,
    ExeInstallCancelToken? cancelToken,
  }) async {
    void emit(ExeInstallPhase phase) {
      onProgress?.call(ExeInstallProgress(phase: phase));
    }

    final manifest = parsed.manifest;
    final accounts = await _ensureAccountsLoaded();
    final oldAccount = accounts[manifest.pluginId];
    final root = await rootDir();
    await root.create(recursive: true);
    final targetDir = await pluginDir(manifest.pluginId);
    final stagingDir = Directory('${targetDir.path}.staging');
    final newlyCreatedSharedJars = <String>[];
    final jarStations = <ExeJarStation>[];
    final packageSha256 = sha256.convert(packageBytes).toString();

    emit(ExeInstallPhase.unpacking);
    try {
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
      await Directory('${stagingDir.path}/py').create(recursive: true);
      await Directory('${stagingDir.path}/icons').create(recursive: true);
      for (final row in manifest.stations) {
        if (row.isPy) {
          final data = parsed.payloadBytesByPath('py/${row.file}');
          if (data == null) {
            throw FormatException('插件包缺少站 ${row.id} 的文件 ${row.file}');
          }
          await File(
            '${stagingDir.path}/py/${row.file}',
          ).writeAsBytes(data, flush: true);
        } else if (row.isJar) {
          final data = parsed.payloadBytesByPath('jars/${row.jarFile}');
          if (data == null) {
            throw FormatException('插件包缺少站 ${row.id} 的 jar ${row.jarFile}');
          }
          final hash = sha256.convert(data).toString();
          final shared = await sharedJarFile(hash);
          if (!await shared.exists()) {
            await shared.parent.create(recursive: true);
            await shared.writeAsBytes(data, flush: true);
            newlyCreatedSharedJars.add(hash);
          }
          jarStations.add(
            ExeJarStation(
              id: row.id,
              name: row.name,
              className: fullJarClassName(row.className),
              jarSha256: hash,
              jarMd5: row.jarMd5,
              ext: row.ext,
              zone: row.zone,
            ),
          );
        }
        if (row.icon.isNotEmpty) {
          final icon = parsed.payloadBytesByPath(row.icon);
          if (icon != null) {
            await File(
              '${stagingDir.path}/icons/${row.icon}',
            ).writeAsBytes(icon, flush: true);
          }
        }
      }
      // 取消检查点：staging 改名就位之前停手，旧版零变化。
      if (cancelToken?.isCancelled == true) {
        throw const ExeInstallCancelled();
      }
      // idj 区段转交（与 py/jar 段分开记账，失败不回滚其余段）。
      final idjResults = await _transferIdjPayloads(parsed);
      final idjBroughtIn = [
        for (final result in idjResults)
          if (result.ok && !result.preExisting) result.pluginId,
      ];
      final idjPreExisting = [
        for (final result in idjResults)
          if (result.ok && result.preExisting) result.pluginId,
      ];
      final accountData = <String, dynamic>{
        'pluginId': manifest.pluginId,
        'name': manifest.name,
        'version': manifest.version,
        'installedAt': DateTime.now().toIso8601String(),
        'stations': [for (final row in manifest.stations) row.id],
        'jarSha256s': jarStations.map((s) => s.jarSha256).toSet().toList(),
        'jarStations': [for (final station in jarStations) station.toJson()],
        'packageSha256': packageSha256,
        'idjBroughtIn': idjBroughtIn,
        'idjPreExisting': idjPreExisting,
      };
      await File(
        '${stagingDir.path}/installed.json',
      ).writeAsString(jsonEncode(accountData), flush: true);
      if (await targetDir.exists()) {
        await targetDir.delete(recursive: true);
      }
      await stagingDir.rename(targetDir.path);

      emit(ExeInstallPhase.registering);
      // py 段注册（导入式）：新行入账、旧行摘除、保留站开关状态继承。
      final pyRows = manifest.stations.where((row) => row.isPy).toList();
      if (pyRows.isNotEmpty) {
        await _registerPyRows(
          store: store!,
          rows: pyRows,
          parsed: parsed,
          oldStationIds: oldAccount?.stationIds.toSet() ?? const {},
        );
      }
      // jar 段注册：新行直建、升级删掉的旧行注销。
      final newJarIds = jarStations.map((s) => s.id).toSet();
      if (oldAccount != null) {
        for (final old in oldAccount.jarStations) {
          if (!newJarIds.contains(old.id)) {
            _unregisterJarStation(old.id);
          }
        }
      }
      for (final station in jarStations) {
        final jarFile = await sharedJarFile(station.jarSha256);
        _registerJarStation(
          pluginId: manifest.pluginId,
          station: station,
          jarPath: jarFile.path,
        );
      }
      accounts[manifest.pluginId] = ExePluginAccount(accountData);
      _rebuildSiteIndex();
      if (oldAccount != null) {
        await _releaseSharedJars(oldAccount.jarSha256s);
      }
      await _clearUninstalledIfNewer(manifest.pluginId, manifest.version);
      emit(ExeInstallPhase.done);
      return ExePluginInstall(
        manifest: manifest,
        rows: manifest.stations,
        installDir: targetDir,
        packageSha256: packageSha256,
        idjResults: idjResults,
        idjBroughtIn: idjBroughtIn,
      );
    } catch (_) {
      // 失败/取消清净：staging 与本次新落的无引用共享 jar 不留。
      try {
        if (await stagingDir.exists()) {
          await stagingDir.delete(recursive: true);
        }
      } catch (_) {}
      for (final hash in newlyCreatedSharedJars) {
        try {
          final file = await sharedJarFile(hash);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// py 注册适配：载荷经 ImportFileStore 落盘、ImportedSiteRecord 经
  /// LocalStore.syncImportedSites 登记（与普通导入站同恢复链）。
  /// 插件托管标记＝apk_ id 命名空间＋装载器账目索引；记录的 ext 是
  /// 站行 ext 原样（蜘蛛 ext，不可占用）。升级时保留站的 enabled 与
  /// 首次导入时间继承旧记录，被删站的文件同步清掉。
  Future<void> _registerPyRows({
    required LocalStore store,
    required List<ExeStationRow> rows,
    required _ParsedPackage parsed,
    required Set<String> oldStationIds,
  }) async {
    final oldRecords = {
      for (final record in store.importedSiteRecords) record.id: record,
    };
    final newIds = rows.map((row) => row.id).toSet();
    final next = store.importedSiteRecords
        .where(
          (record) =>
              !oldStationIds.contains(record.id) &&
              !newIds.contains(record.id),
        )
        .toList();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final row in rows) {
      final data = parsed.payloadBytesByPath('py/${row.file}');
      if (data == null) {
        throw FormatException('插件包缺少站 ${row.id} 的文件 ${row.file}');
      }
      final fileName = await ImportFileStore.save(row.id, 'py', data);
      next.add(
        ImportedSiteRecord(
          id: row.id,
          name: row.name,
          type: ImportedSiteRecord.typePy,
          fileName: fileName,
          contentHash: sha256.convert(data).toString(),
          enabled: oldRecords[row.id]?.enabled ?? true,
          importedAtMs: oldRecords[row.id]?.importedAtMs ?? now,
          ext: row.ext,
          baseName: row.name,
        ),
      );
    }
    await store.syncImportedSites(next);
    for (final id in oldStationIds.difference(newIds)) {
      final old = oldRecords[id];
      if (old != null && old.type == ImportedSiteRecord.typePy) {
        await ImportFileStore.delete(old.fileName);
      }
    }
  }

  /// idj 区段转交：逐包交给 IdjPluginStore；同 id 同版本记先前已装
  /// 跳过；单个失败收中文原因、不抛、不回滚 py/jar 段。
  Future<List<ExeIdjTransferResult>> _transferIdjPayloads(
    _ParsedPackage parsed,
  ) async {
    final results = <ExeIdjTransferResult>[];
    for (final entry in parsed.idjPayloads.entries) {
      var pluginId = '';
      try {
        final text = utf8.decode(entry.value);
        final manifest = IdjPluginStore.parseBundleText(text).manifest;
        pluginId = manifest.id;
        final index = await _idjStore.readIndex();
        final existing = index[pluginId];
        if (existing != null &&
            IdjPluginManifest.compareVersions(
                  existing.version,
                  manifest.version,
                ) ==
                0) {
          results.add(
            ExeIdjTransferResult(
              pluginId: pluginId,
              ok: true,
              preExisting: true,
            ),
          );
          continue;
        }
        await _idjStore.installBundleBytes(
          entry.value,
          sourceLabel: entry.key,
        );
        results.add(ExeIdjTransferResult(pluginId: pluginId, ok: true));
      } catch (error) {
        results.add(
          ExeIdjTransferResult(
            pluginId: pluginId,
            ok: false,
            error: _userErrorText(error, 'idj 插件转交失败'),
          ),
        );
      }
    }
    return results;
  }

  /// 卸载一个包：摘 py 记录与文件、注销 jar 站、连带卸载本包带入的
  /// idj（先前已装的保留）、删安装目录、释放无引用共享 jar、记
  /// 已卸载版本（市场隐藏口径）。
  Future<void> uninstall(String pluginId, {LocalStore? store}) async {
    final accounts = await _ensureAccountsLoaded();
    final account = accounts[pluginId];
    final dir = await pluginDir(pluginId);
    if (account == null && !await dir.exists()) {
      throw FormatException('未安装的插件包：$pluginId');
    }
    if (account != null) {
      final jarIds = account.jarStations.map((s) => s.id).toSet();
      final pyCandidateIds = account.stationIds
          .where((id) => !jarIds.contains(id))
          .toSet();
      if (pyCandidateIds.isNotEmpty) {
        final effectiveStore = _effectiveStore(store);
        if (effectiveStore == null) {
          throw const FormatException('站点登记通道未就绪，无法卸载，请重启应用后再试');
        }
        final records = effectiveStore.importedSiteRecords;
        final removed = records
            .where((record) => pyCandidateIds.contains(record.id))
            .toList();
        if (removed.isNotEmpty) {
          await effectiveStore.syncImportedSites(
            records
                .where((record) => !pyCandidateIds.contains(record.id))
                .toList(),
          );
          for (final record in removed) {
            if (record.type == ImportedSiteRecord.typePy) {
              await ImportFileStore.delete(record.fileName);
            }
          }
        }
      }
      for (final station in account.jarStations) {
        _unregisterJarStation(station.id);
      }
      for (final idjId in account.idjBroughtIn) {
        try {
          await _idjStore.uninstall(idjId);
        } catch (_) {
          // 连带卸载失败不挡主卸载。
        }
      }
    }
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    accounts.remove(pluginId);
    _rebuildSiteIndex();
    if (account != null) {
      await _releaseSharedJars(account.jarSha256s);
      await _recordUninstalled(pluginId, account.version);
    }
  }

  /// 释放不再被任何已装包引用的共享 jar。
  Future<void> _releaseSharedJars(Iterable<String> hashes) async {
    final accounts = await _ensureAccountsLoaded();
    final referenced = <String>{
      for (final account in accounts.values) ...account.jarSha256s,
    };
    for (final hash in hashes) {
      if (referenced.contains(hash)) continue;
      try {
        final file = await sharedJarFile(hash);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  // ---------- 只读头（投放扫描/关联防重用） ----------

  /// 只读包头解出的身份（不解全包、不落盘）：pluginId/包名/
  /// 版本/站数。坏包抛 FormatException 带中文原因（魔数不对/
  /// 头解析不过）。zip 存量包读清单条目解身份（口径同安装链）。
  Future<ExePackagePeek> peekPackageHeader(File file) async {
    final raf = await file.open();
    try {
      final head = await raf.read(10);
      if (head.length >= 4 &&
          head[0] == exePackageMagic[0] &&
          head[1] == exePackageMagic[1] &&
          head[2] == exePackageMagic[2] &&
          head[3] == exePackageMagic[3]) {
        if (head.length < 10) {
          throw const FormatException('无法识别：包头不完整');
        }
        final version = head[4] | (head[5] << 8);
        if (version != exePackageFormatVersion) {
          throw FormatException('无法识别：包格式版本不支持（v$version）');
        }
        final headerLength =
            head[6] | (head[7] << 8) | (head[8] << 16) | (head[9] << 24);
        if (headerLength <= 0 || headerLength > 16 * 1024 * 1024) {
          throw const FormatException('无法识别：包头长度不对');
        }
        final headerBytes = await raf.read(headerLength);
        final Object? decoded;
        try {
          decoded = jsonDecode(utf8.decode(headerBytes));
        } catch (_) {
          throw const FormatException('无法识别：包头不是合法 JSON');
        }
        if (decoded is! Map) {
          throw const FormatException('无法识别：包头不是 JSON 对象');
        }
        final pluginId = '${decoded['pluginId'] ?? ''}'.trim();
        final pkgVersion = '${decoded['version'] ?? ''}'.trim();
        if (pluginId.isEmpty || pkgVersion.isEmpty) {
          throw const FormatException('无法识别：包头缺少 pluginId 或 version');
        }
        var stationCount = 0;
        final stationsRaw = decoded['stations'];
        if (stationsRaw is List) stationCount += stationsRaw.length;
        final payloadsRaw = decoded['payloads'];
        if (payloadsRaw is List) {
          for (final p in payloadsRaw) {
            if (p is Map && p['type'] == 'idj') stationCount++;
          }
        }
        return ExePackagePeek(
          pluginId: pluginId,
          name: '${decoded['name'] ?? pluginId}',
          version: pkgVersion,
          stationCount: stationCount,
        );
      }
      if (head.length >= 4 &&
          head[0] == 0x50 &&
          head[1] == 0x4B &&
          head[2] == 0x03 &&
          head[3] == 0x04) {
        final parsed = _parseZipPackage(await file.readAsBytes());
        return ExePackagePeek(
          pluginId: parsed.manifest.pluginId,
          name: parsed.manifest.name,
          version: parsed.manifest.version,
          stationCount:
              parsed.manifest.stations.length + parsed.manifest.idjBundles.length,
        );
      }
      throw const FormatException('无法识别：不是火蚁站点包');
    } finally {
      await raf.close();
    }
  }

  /// 装成功后收走投放源文件（包内容已落进应用内部插件存放区，
  /// 投放夹里的源文件随即删除、不留残件）。只供投放夹路径调
  /// 用——文件关联（源多为系统内容流）、本地选文件、仓库下载
  /// 都不走这里。删失败只回 false、不拦安装结果。
  Future<bool> _removeDropSourceFile(File file) async {
    try {
      if (!await file.exists()) return false;
      await file.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------- 投放夹扫描 ----------

  /// 投放夹目录：手机根目录 MYTV/plugins（与 MYTV/db 同根，
  /// 取路走 ActressMytvBind 的绑定解析）。绑定已成时建目录后
  /// 回；未绑定但 MYTV 文件夹探得到时回只读探查到的目录（列
  /// 不出/删不动由扫描与删除各自吞错）；两路都拿不到回 null
  /// （扫描回空表，不拦启动）。测试可经构造参数注入。
  Future<Directory?> dropPluginsDir() async {
    final provider = _dropDirectoryProvider;
    if (provider != null) return provider();
    try {
      final bind = await ActressMytvBind.instance.ensureBound();
      if (bind.bound) {
        final dir = Directory('${bind.m3uDir.parent.path}/plugins');
        try {
          await dir.create(recursive: true);
        } catch (_) {}
        return dir;
      }
      final probe = await ActressMytvBind.instance.probeDbDirForRead();
      final dbDir = probe.dbDir;
      if (dbDir != null) {
        return Directory('${dbDir.parent.path}/plugins');
      }
    } catch (_) {}
    return null;
  }

  /// 扫投放夹（MYTV/plugins）：逐个只读头与安装账对账，四类
  /// 处置（与凡人口径一致）：
  /// - 未装过 → [ExeDropStatus.pending]，列待装，用户点装才走
  ///   完整校验安装链（走向导带 removeSourceOnSuccess）；
  /// - 已装且投放版更高 → 静默自动装入（覆盖保 enabled），装
  ///   完即收走源文件，记 [ExeDropStatus.autoUpdated]，待装列
  ///   表不留条目；自动装入失败标 pending 带中文原因、源文件
  ///   保留、旧版不动；
  /// - 已装同版/更高版 → [ExeDropStatus.skipped]，不列待装、
  ///   不动文件；
  /// - 坏包 → [ExeDropStatus.unrecognized] 带中文原因，灰置不
  ///   挡邻包。
  /// 扫描整体失败回空表，不拦启动与插件管理面打开。防重入：
  /// 同一实例扫描进行中再调直接回空表（两时机可能撞上）。
  bool _dropScanRunning = false;

  Future<List<ExeDropScanEntry>> scanDropFolder({LocalStore? store}) async {
    if (_dropScanRunning) return const [];
    _dropScanRunning = true;
    final results = <ExeDropScanEntry>[];
    try {
      final dir = await dropPluginsDir();
      if (dir == null || !await dir.exists()) return results;
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File &&
            (entity.path.toLowerCase().endsWith('.exe') ||
                entity.path.toLowerCase().endsWith('.apk'))) {
          files.add(entity);
        }
      }
      files.sort((a, b) => a.path.compareTo(b.path));
      final accounts = {for (final a in await listInstalled()) a.pluginId: a};
      for (final file in files) {
        final fileName = file.path.split('/').last;
        final ExePackagePeek peek;
        try {
          peek = await peekPackageHeader(file);
        } catch (error) {
          results.add(
            ExeDropScanEntry(
              file: file,
              fileName: fileName,
              status: ExeDropStatus.unrecognized,
              error: error is FormatException
                  ? error.message
                  : '无法识别：包头解析失败',
            ),
          );
          continue;
        }
        final installed = accounts[peek.pluginId];
        if (installed == null) {
          results.add(
            ExeDropScanEntry(
              file: file,
              fileName: fileName,
              peek: peek,
              status: ExeDropStatus.pending,
            ),
          );
          continue;
        }
        if (_compareVersions(peek.version, installed.version) > 0) {
          try {
            await installFromFile(file, store: store);
            await _removeDropSourceFile(file);
            // 本地快照同步成装载器账目的最新一份（同夹里同包的
            // 第二个文件再对账时版本已是新版）。
            final fresh = (await _ensureAccountsLoaded())[peek.pluginId];
            if (fresh != null) accounts[peek.pluginId] = fresh;
            results.add(
              ExeDropScanEntry(
                file: file,
                fileName: fileName,
                peek: peek,
                status: ExeDropStatus.autoUpdated,
              ),
            );
          } catch (error) {
            results.add(
              ExeDropScanEntry(
                file: file,
                fileName: fileName,
                peek: peek,
                status: ExeDropStatus.pending,
                error: error is FormatException
                    ? error.message
                    : '自动装入失败，点装入可重试',
              ),
            );
          }
        } else {
          results.add(
            ExeDropScanEntry(
              file: file,
              fileName: fileName,
              peek: peek,
              status: ExeDropStatus.skipped,
            ),
          );
        }
      }
    } catch (_) {
      // 扫描整体失败不拦启动与插件管理面打开。
    } finally {
      _dropScanRunning = false;
    }
    return results;
  }

  /// 测试用：清内存账目与索引（落盘不动）。
  void debugResetForTest() {
    _accounts = null;
    _sitePluginIndex.clear();
  }
}
