import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:moyi/exe_plugin_stations.dart';
import 'package:moyi/widgets/exe_install_wizard.dart';

/// 安装向导组件测（批 2+3，凡人 2 例口径适配）：标题/阶段文案/
/// 按钮态随状态机切换——进行时是阶段列表（勾/转圈/待办）+
/// 「取消」，装完换成汇总 +「完成」，点完成关窗并回结果。批量
/// 安装走 debugExeWizardBatchRunner 测试接缝（真安装链的文件
/// IO 在 testWidgets 假异步区无法推进，链本身由装载器单测
/// 覆盖）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory workDir;
  late File wizardFile;
  var runnerCalls = 0;

  ExePluginInstall fakeInstall(String name) => ExePluginInstall(
    manifest: ExePluginManifest(
      pluginId: 'com.fanren.plugin.py.wizard',
      name: name,
      version: '1.0.0',
      stations: const [],
    ),
    rows: const [],
    installDir: workDir,
    packageSha256: '',
  );

  setUp(() async {
    workDir = await Directory.systemTemp.createTemp('exe_wizard_work');
    wizardFile = File('${workDir.path}/wizard.exe');
    await wizardFile.writeAsBytes([1, 2, 3], flush: true);
    runnerCalls = 0;
    debugExeWizardBatchRunner =
        (
          files, {
          onProgress,
          cancelToken,
        }) async {
          runnerCalls++;
          onProgress?.call(
            0,
            1,
            const ExeInstallProgress(phase: ExeInstallPhase.reading),
          );
          onProgress?.call(
            0,
            1,
            const ExeInstallProgress(phase: ExeInstallPhase.unpacking),
          );
          // 假区定时器：普通 pump 不推进它，pump(Duration) 才走完。
          await Future<void>.delayed(const Duration(milliseconds: 10));
          onProgress?.call(
            0,
            1,
            const ExeInstallProgress(phase: ExeInstallPhase.done),
          );
          return [
            ExeBatchItemResult(
              file: files.single,
              ok: true,
              install: fakeInstall('向导包'),
            ),
          ];
        };
  });

  tearDown(() async {
    debugExeWizardBatchRunner = null;
    if (await workDir.exists()) await workDir.delete(recursive: true);
  });

  testWidgets('向导状态机：进行时阶段列表+取消 → 完成态汇总+完成按钮', (
    tester,
  ) async {
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    List<ExeBatchItemResult>? wizardResults;
    showExeInstallWizard(
      captured,
      [wizardFile],
    ).then((results) => wizardResults = results);
    await tester.pump();
    await tester.pump();
    expect(runnerCalls, 1);
    // 进行时：标题「正在安装 …」、四阶段文案在列、底部是「取消」、
    // 没有「完成」。
    expect(find.byKey(const ValueKey('exe-install-wizard')), findsOneWidget);
    expect(find.textContaining('正在安装'), findsOneWidget);
    expect(find.text('读取插件包'), findsOneWidget);
    expect(find.text('校验包完整性'), findsOneWidget);
    expect(find.text('解包落盘'), findsOneWidget);
    expect(find.text('注册站点'), findsOneWidget);
    expect(find.byKey(const ValueKey('exe-wizard-cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('exe-wizard-done')), findsNothing);

    // 放行批量队列走完（推进假区定时器）。
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    // 终态：标题「安装完成」、汇总行「向导包：已装入」、底部换
    // 「完成」、「取消」消失。
    expect(find.text('安装完成'), findsOneWidget);
    expect(find.text('向导包：已装入'), findsOneWidget);
    expect(find.byKey(const ValueKey('exe-wizard-cancel')), findsNothing);
    expect(find.byKey(const ValueKey('exe-wizard-done')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('exe-wizard-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exe-install-wizard')), findsNothing);
    expect(wizardResults, hasLength(1));
    expect(wizardResults!.single.ok, isTrue);
    expect(wizardResults!.single.name, '向导包');
  });

  testWidgets('投放夹点装汇总：源文件已移除如实写明', (tester) async {
    debugExeWizardBatchRunner =
        (files, {onProgress, cancelToken}) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return [
            ExeBatchItemResult(
              file: files.single,
              ok: true,
              install: fakeInstall('向导包'),
              sourceRemoved: true,
            ),
          ];
        };
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    showExeInstallWizard(
      captured,
      [wizardFile],
      removeSourceOnSuccess: true,
    ).ignore();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.text('安装完成'), findsOneWidget);
    expect(find.text('向导包：已装入，源文件已移除'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('exe-wizard-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exe-install-wizard')), findsNothing);
  });
}
