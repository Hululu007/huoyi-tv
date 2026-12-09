import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../exe_plugin_stations.dart';
import '../local_store.dart';

/// 站点插件包安装向导（与凡人影视同款定版）：三路首装（点文件
/// 关联打开 / 投放夹点装 / 本地选文件）触发后**都必须弹出这个
/// 安装窗口**，不许无窗口静默装；静默只限已装包的自动装新版
/// （投放夹扫描对账，那是更新不是首装）。
///
/// 样式：**仿经典 Windows 安装器**——蓝色渐变标题栏＋软件图标
/// ＋右上最小化/还原/关闭窗框钮、米白窗体、经典实心进度条、
/// 右下经典凸起按钮排布，目标是「旁人扫一眼以为手机在跑
/// Windows 安装程序」；只这一扇窗口仿，App 其余界面仍是火蚁
/// UI。关闭钮进行时等同「取消」、终态等同关窗；最小化/还原钮
/// 是窗框装饰（安装窗口是模态框、无处可最小化）。
///
/// 功能口径：状态机与装载器阶段一一对应（读取→校验→解包→
/// 注册→完成），阶段内不可量化，只按阶段数步进进度条 + 当前
/// 动作中文文案，不编百分比；进行时可取消（令牌在阶段间检
/// 查，取消清 staging、不动旧版与登记行）；终态给成功/失败
/// 中文结果。批量：同一窗口逐包滚动，副行「第 x 个／共 y
/// 个」，单包失败记原因、后续照常；总取消后当前包停、后续不
/// 再装。投放夹一路装成功后源文件被收走
/// （removeSourceOnSuccess），汇总行如实写「源文件已移除」。
Future<List<ExeBatchItemResult>> showExeInstallWizard(
  BuildContext context,
  List<File> files, {
  bool removeSourceOnSuccess = false,
  LocalStore? store,
}) async {
  final results = await showDialog<List<ExeBatchItemResult>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ExeInstallWizardDialog(
      files: files,
      removeSourceOnSuccess: removeSourceOnSuccess,
      store: store,
    ),
  );
  return results ?? const [];
}

/// 测试接缝：非 null 时向导用它代替装载器批量安装（组件测里
/// 真安装链的文件 IO 在假异步区无法推进，链本身由装载器单测
/// 覆盖；生产代码不设）。签名与 installPackagesBatch 对齐。
@visibleForTesting
Future<List<ExeBatchItemResult>> Function(
  List<File> files, {
  void Function(int index, int total, ExeInstallProgress progress)? onProgress,
  ExeInstallCancelToken? cancelToken,
})?
debugExeWizardBatchRunner;

const _phaseOrder = [
  ExeInstallPhase.reading,
  ExeInstallPhase.verifying,
  ExeInstallPhase.unpacking,
  ExeInstallPhase.registering,
];

// 经典 Windows 安装器配色（只用于本窗口）。
const _winBody = Color(0xFFECE9D8);
const _winFrame = Color(0xFF0846B4);
const _winText = Color(0xFF1B1B1B);
const _winMuted = Color(0xFF7A7668);
const _winBarBlue = Color(0xFF2B5CAB);
const _winDivider = Color(0xFFACA99B);

class _ExeInstallWizardDialog extends StatefulWidget {
  const _ExeInstallWizardDialog({
    required this.files,
    this.removeSourceOnSuccess = false,
    this.store,
  });

  final List<File> files;
  final bool removeSourceOnSuccess;
  final LocalStore? store;

  @override
  State<_ExeInstallWizardDialog> createState() =>
      _ExeInstallWizardDialogState();
}

class _ExeInstallWizardDialogState extends State<_ExeInstallWizardDialog> {
  final _token = ExeInstallCancelToken();
  final List<ExePackagePeek?> _peeks = [];
  final List<ExeBatchItemResult> _results = [];
  int _index = 0;
  ExeInstallPhase? _phase;
  String? _phaseDetail;
  bool _finished = false;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    final stations = ExePluginStations.instance;
    final runner = debugExeWizardBatchRunner;
    if (runner == null) {
      for (final file in widget.files) {
        ExePackagePeek? peek;
        try {
          peek = await stations.peekPackageHeader(file);
        } catch (_) {}
        _peeks.add(peek);
      }
    }
    if (!mounted) return;
    void handleProgress(int index, int total, ExeInstallProgress progress) {
      if (!mounted) return;
      setState(() {
        _index = index;
        _phase = progress.phase;
        _phaseDetail = progress.detail;
      });
    }

    final results = runner != null
        ? await runner(
            widget.files,
            cancelToken: _token,
            onProgress: handleProgress,
          )
        : await stations.installPackagesBatch(
            widget.files,
            store: widget.store,
            cancelToken: _token,
            onProgress: handleProgress,
            removeSourceOnSuccess: widget.removeSourceOnSuccess,
          );
    if (!mounted) return;
    setState(() {
      _results.addAll(results);
      _finished = true;
      _cancelled = results.any((r) => r.cancelled || r.skipped);
      _phase = _cancelled ? ExeInstallPhase.cancelled : ExeInstallPhase.done;
    });
  }

  String _titleOf(int index) {
    if (index < _peeks.length && _peeks[index] != null) {
      final peek = _peeks[index]!;
      return '${peek.name} ${peek.version}';
    }
    if (index < _results.length && _results[index].name != null) {
      return _results[index].name!;
    }
    if (index < widget.files.length) {
      return widget.files[index].path.split('/').last;
    }
    return '';
  }

  double get _progressValue {
    final totalUnits = widget.files.length * _phaseOrder.length;
    if (totalUnits == 0) return 0;
    var units = _results.length * _phaseOrder.length;
    if (!_finished && _phase != null) {
      final phaseIndex = _phaseOrder.indexOf(_phase!);
      if (phaseIndex >= 0) units += phaseIndex;
    }
    if (_finished) units = totalUnits;
    return (units / totalUnits).clamp(0.0, 1.0);
  }

  void _onCloseButton() {
    if (_finished) {
      Navigator.pop(context, _results);
    } else {
      _token.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.files.length;
    final current = _finished ? total : _index + 1;
    final allOk = _finished && _results.every((r) => r.ok);
    final title = _finished
        ? (_cancelled
              ? '已取消安装'
              : allOk
              ? '安装完成'
              : '安装结束')
        : '正在安装 ${_titleOf(_index)}';
    return PopScope(
      canPop: _finished,
      child: Dialog(
        key: const ValueKey('exe-install-wizard'),
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: Container(
          width: 360,
          decoration: BoxDecoration(
            color: _winBody,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _winFrame, width: 2),
            boxShadow: const [
              BoxShadow(
                color: Colors.black45,
                blurRadius: 18,
                offset: Offset(3, 5),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _titleBar(title),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (total > 1)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            '第 $current 个／共 $total 个',
                            style: const TextStyle(
                              fontSize: 12,
                              color: _winMuted,
                            ),
                          ),
                        ),
                      _finished ? _summary() : _phaseList(),
                    ],
                  ),
                ),
                _buttonBar(allOk),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 蓝色渐变标题栏：软件图标 + 标题 + 最小化/还原/关闭窗框钮。
  Widget _titleBar(String title) {
    return Container(
      height: 34,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF3D95FF),
            Color(0xFF2B7FE8),
            Color(0xFF0F62D6),
            Color(0xFF0A54C4),
          ],
          stops: [0.0, 0.45, 0.85, 1.0],
        ),
      ),
      padding: const EdgeInsets.only(left: 8, right: 6),
      child: Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: FittedBox(child: ExePluginFileMark()),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              title,
              key: const ValueKey('exe-wizard-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                shadows: [Shadow(color: Colors.black38, offset: Offset(1, 1))],
              ),
            ),
          ),
          _windowButton('–', onTap: null),
          const SizedBox(width: 2),
          _windowButton('▢', onTap: null, glyphSize: 9),
          const SizedBox(width: 2),
          _windowButton('✕', onTap: _onCloseButton, close: true),
        ],
      ),
    );
  }

  /// 标题栏窗框钮：最小化/还原是装饰（模态窗无处可去），关闭
  /// 钮红色渐变、真实可用（进行时＝取消、终态＝关窗）。
  Widget _windowButton(
    String glyph, {
    required VoidCallback? onTap,
    bool close = false,
    double glyphSize = 12,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 24,
        height: 21,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: close
                ? const [Color(0xFFF2A08E), Color(0xFFE0653F), Color(0xFFD14E26)]
                : const [Color(0xFF7DB4F5), Color(0xFF4A8FE8), Color(0xFF2B6CD4)],
          ),
          border: Border.all(color: Colors.white70, width: 1),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          glyph,
          style: TextStyle(
            fontSize: glyphSize,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            height: 1.0,
          ),
        ),
      ),
    );
  }

  /// 底部分隔线 + 右下经典按钮（进行时「取消」，终态「完成/关闭」）。
  Widget _buttonBar(bool allOk) {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _winDivider)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (!_finished)
            _classicButton(
              key: const ValueKey('exe-wizard-cancel'),
              label: '取消',
              onTap: () => _token.cancel(),
            )
          else
            _classicButton(
              key: const ValueKey('exe-wizard-done'),
              label: allOk ? '完成' : '关闭',
              onTap: () => Navigator.pop(context, _results),
            ),
        ],
      ),
    );
  }

  Widget _classicButton({
    required Key key,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minWidth: 88),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFDFDFB), Color(0xFFECE9E0), Color(0xFFDDD9CC)],
          ),
          border: Border.all(color: const Color(0xFF716F64)),
          borderRadius: BorderRadius.circular(2),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 13, color: _winText),
        ),
      ),
    );
  }

  Widget _phaseList() {
    final activeIndex = _phase == null ? 0 : _phaseOrder.indexOf(_phase!);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < _phaseOrder.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                if (i < activeIndex)
                  const Icon(Icons.check_circle, color: _winBarBlue, size: 18)
                else if (i == activeIndex)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _winBarBlue,
                    ),
                  )
                else
                  const Icon(
                    Icons.circle_outlined,
                    color: _winMuted,
                    size: 18,
                  ),
                const SizedBox(width: 10),
                Text(
                  _phaseOrder[i].label,
                  style: TextStyle(
                    fontSize: 14,
                    color: i <= activeIndex ? _winText : _winMuted,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        // 经典实心进度条：白轨 + 深蓝填充。
        Container(
          key: const ValueKey('exe-wizard-progress'),
          height: 18,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFF7F7B6E)),
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: _progressValue,
              child: Container(color: _winBarBlue),
            ),
          ),
        ),
        if (_phaseDetail != null) ...[
          const SizedBox(height: 8),
          Text(
            _phaseDetail!,
            style: const TextStyle(fontSize: 12, color: _winMuted),
          ),
        ],
      ],
    );
  }

  Widget _summary() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < _results.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _results[i].ok
                      ? Icons.check_circle
                      : _results[i].cancelled || _results[i].skipped
                      ? Icons.remove_circle_outline
                      : Icons.error_outline,
                  color: _results[i].ok ? _winBarBlue : _winMuted,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _resultText(i),
                    style: const TextStyle(fontSize: 13, color: _winText),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  String _resultText(int i) {
    final result = _results[i];
    final name = result.name ?? _titleOf(i);
    if (result.ok) {
      return result.sourceRemoved ? '$name：已装入，源文件已移除' : '$name：已装入';
    }
    if (result.cancelled) return '$name：已取消';
    if (result.skipped) return '$name：未安装';
    return '$name：${result.error ?? '安装失败，请稍后重试'}';
  }
}

/// 站点包条目的统一识别图：火蚁软件图标（本体 logo 资源）。
/// 这是「文件识别」层——向导标题栏与投放/已装列表里每个包都
/// 用它，不逐站画图。
class ExePluginFileMark extends StatelessWidget {
  const ExePluginFileMark({super.key});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.asset(
        'assets/ant_logo.png',
        width: 36,
        height: 36,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const SizedBox(
          width: 36,
          height: 36,
          child: Icon(Icons.extension, size: 28),
        ),
      ),
    );
  }
}
