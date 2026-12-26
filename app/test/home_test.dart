import 'package:easylink/workspace.dart';
import 'package:easylink/history.dart';
import 'package:easylink/v2.dart';
import 'dart:typed_data';

import 'package:easylink/device_profile.dart';
import 'package:easylink/device_settings.dart';
import 'package:easylink/main.dart';
import 'package:easylink/network_help.dart';
import 'package:easylink/transfer.dart';
import 'package:easylink/update_service.dart' show currentVersion;

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _Transfer extends Transfer {
  int scans = 0, sends = 0;
  @override
  bool sending = false;
  @override
  bool downloading = false;
  void simulate(bool send, bool active) {
    sending = active && send;
    downloading = active && !send;
    status = active ? 'sample.zip' : 'done';
    progress = active
        ? TransferProgress.fromEvent({
            'phase': send ? 'send' : 'receive',
            'bytes': 25,
            'total': 100,
            'count': 1,
            'name': 'sample.zip',
          })
        : null;
    notifyListeners();
  }

  final found = <Peer>[];

  @override
  bool get available => true;
  @override
  List<Peer> get peers => found;
  @override
  Future<void> scan() async {
    scans++;
    notifyListeners();
  }

  @override
  Future<void> sendBatch(SendBatch batch) async {
    sends++;
    lastSentTo = batch.peer;
    status = '发送完成，对方已接收 ${batch.files.length} 个文件。';
    notifyListeners();
  }

  bool waiting = false;
  @override
  bool get receiving => waiting || super.receiving;

  void readyCode(bool ready) {
    waiting = true;
    fingerprint = ready ? 'AA' * 32 : null;
    notifyListeners();
  }

  void request({int count = 1}) {
    offer = Offer.fromEvent({
      'id': '1',
      'alias': '书房电脑',
      'fingerprint': 'EF' * 32,
      'files': [
        {'name': '相册.zip', 'size': 500},
        for (var i = 1; i < count; i++)
          {'name': '${"旅行照片" * 12}-$i.zip', 'size': 500},
      ],
    });
    notifyListeners();
  }
}

class _Profile extends DeviceProfile {
  int additions = 0;
  @override
  bool get persistent => true;
  @override
  String get fingerprint => 'AB' * 32;
  @override
  Future<bool> trust({
    required String fingerprint,
    required String alias,
    required String icon,
  }) async {
    additions++;
    return true;
  }
}

void main() {
  late _Transfer tx, rx;
  late _Profile profile;
  Future<void> start(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tx = _Transfer();
    rx = _Transfer();
    profile = _Profile();
    tx.found.add(
      Peer.fromEvent({
        'alias': '书房电脑',
        'endpoint': '192.168.1.2:1234',
        'fingerprint': 'CD' * 32,
        'icon': 'laptop',
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: easyTheme(Brightness.light),
        home: FilePage(
          sender: tx,
          receiver: rx,
          profile: profile,
          pickFiles: () async => [
            XFile.fromData(Uint8List(100), path: '/a/照片.png', name: '照片.png'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String name) async {
    final button = find.text(name).last;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Desktop has one drop area that opens the file picker',
    (tester) async {
      await start(tester, const Size(1180, 840));
      await tap(tester, '发送');
      expect(find.text('媒体'), findsNothing);
      await tap(tester, '将文件拖到这里，或点击选择文件');
      expect(find.textContaining('照片.png'), findsWidgets);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  for (final size in [const Size(320, 560), const Size(1180, 840)]) {
    testWidgets(
      'Settings dialogs stay centered and verification is stable at $size',
      (tester) async {
        await start(tester, size);
        await tap(tester, '设置');
        expect(find.text('本机核验码'), findsNothing);
        expect(find.text('存储管理'), findsNothing);
        expect(find.text('摄像头设置'), findsNothing);
        expect(find.text('麦克风设置'), findsNothing);
        await tap(tester, '音视频设置');
        for (final label in [
          '480p',
          '720p',
          '1080p',
          '同时共享麦克风',
          '环境降噪',
          '消除回声',
          '自动调节音量',
          '用作会议设备',
          '保存',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.text('麦克风'), findsNWidgets(2));
        expect(find.text('摄像头'), findsNWidgets(2));
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(Dialog), findsOneWidget);
        final panel = find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(Material),
            )
            .first;
        expect(tester.getCenter(panel), size.center(Offset.zero));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Long batch scrolls independently of the receive actions', (
    tester,
  ) async {
    await start(tester, const Size(320, 540));
    rx.request(count: 50);
    await tester.pumpAndSettle();
    final accept = find.text('接收文件');
    final before = tester.getRect(accept);
    await tester.drag(find.byType(ListView), const Offset(0, -380));
    await tester.pumpAndSettle();
    expect(find.textContaining('旅行照片'), findsWidgets);
    expect(tester.getRect(accept), before);
    await tap(tester, '拒绝');
    expect(tester.takeException(), isNull);
  });

  for (final size in [
    const Size(320, 640),
    const Size(400, 870),
    const Size(1180, 820),
  ]) {
    testWidgets('Receive logo stays centered above name at $size', (
      tester,
    ) async {
      await start(tester, size);
      rx.readyCode(true);
      await tester.pump();
      final logo = find.byType(Beacon);
      final name = find.text(profile.alias);
      expect(find.byType(Portrait), findsNothing);
      final bounds = tester.getRect(name);
      expect(
        tester.widget<Text>(name).style!.fontSize,
        greaterThanOrEqualTo(40),
      );
      final scroll = Scrollable.of(tester.element(logo)).position;
      expect(scroll.maxScrollExtent, 0);
      await tester.drag(logo, const Offset(0, -90));
      await tester.pump();
      expect(scroll.pixels, 0);
      expect(tester.getCenter(logo).dx, closeTo(bounds.center.dx, 1));
      expect(tester.getRect(logo).bottom, lessThanOrEqualTo(bounds.top));
      await tester.pump(const Duration(milliseconds: 900));
      expect(tester.getRect(name), bounds);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('QR readiness does not move the receive controls', (
    tester,
  ) async {
    await start(tester, const Size(320, 680));
    rx.readyCode(false);
    await tester.pump();
    final qr = find.byIcon(Icons.qr_code_rounded);
    expect(
      tester.getCenter(qr).dy,
      tester.getCenter(find.byIcon(Icons.history)).dy,
    );
    final before = tester.getRect(qr);
    IconButton button() => tester.widget<IconButton>(
      find.ancestor(of: qr, matching: find.bySubtype<IconButton>()),
    );
    expect(button().onPressed, isNull);
    rx.readyCode(true);
    await tester.pump();
    expect(button().onPressed, isNotNull);
    expect(tester.getRect(qr), before);
  });

  testWidgets('Receive first, back to Receive, grouped tools and branding', (
    tester,
  ) async {
    await start(tester, const Size(390, 920));
    expect(tx.scans, 0);
    expect(find.text('媒体'), findsNothing);
    expect(
      tester.getCenter(find.text('接收')).dx,
      lessThan(tester.getCenter(find.text('发送')).dx),
    );
    await tap(tester, '发送');
    expect(find.text('媒体'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('媒体'), findsNothing);
    await tap(tester, '设置');
    expect(find.text('隐私政策'), findsNothing);
    expect(find.text('关于 EasyLink'), findsNothing);
    expect(find.text('存储管理'), findsNothing);
    await tester.drag(find.text('文件保存位置'), const Offset(0, -280));
    await tester.pumpAndSettle();
    expect(find.text('EasyLink'), findsOneWidget);
    expect(
      tester.getCenter(find.text('v$currentVersion')).dy,
      greaterThan(tester.getCenter(find.text('EasyLink')).dy),
    );
    await tap(tester, '高级选项');
    for (final title in ['传输与安全', '应用更新', '故障排查']) {
      expect(find.text(title), findsOneWidget);
    }
  });
  testWidgets('history accessibility target opens the history route', (
    tester,
  ) async {
    await start(tester, const Size(480, 1066));
    final button = find.bySemanticsLabel('传输历史');
    expect(tester.getSize(button).width, lessThanOrEqualTo(48));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byTooltip('历史选项'), findsOneWidget);
    await tester.tap(find.byTooltip('历史选项'));
    await tester.pumpAndSettle();
    expect(find.text('清空记录'), findsOneWidget);
  });

  for (final send in [true, false]) {
    testWidgets('full screen, minimize, reopen and finish send=$send', (
      tester,
    ) async {
      await start(tester, const Size(320, 680));
      if (send) {
        await tester.tap(find.text('发送'));
        await tester.pump();
      }
      final task = send ? tx : rx;
      task.simulate(send, true);
      await tester.pump();
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('设置'), findsNothing);
      expect(find.text(send ? '取消发送' : '取消接收'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('设置'), findsOneWidget);
      task.simulate(send, true);
      await tester.pump();
      await tester.tap(find.text('查看传输进度'));
      await tester.pump();
      expect(find.text('25%'), findsOneWidget);
      task.latestResult = HistoryEntry(
        incoming: !send,
        peer: 'Orion',
        time: DateTime.now(),
        total: 1,
        result: HistoryResult.completed,
        files: const [HistoryFile(name: 'sample.zip', size: 100)],
      );
      task.simulate(send, false);
      await tester.pump();
      expect(find.text(send ? '发送完成' : '接收完成'), findsOneWidget);
      expect(find.text('设置'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('sample.zip'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pump();
      expect(find.text('25%'), findsNothing);
      expect(find.text('设置'), findsOneWidget);
    });
  }
  testWidgets(
    'settings use aligned values, language dialog and dedicated trust page',
    (tester) async {
      await start(tester, const Size(390, 880));
      await tap(tester, '设置');
      final values = find.text('跟随系统');
      expect(values, findsNWidgets(2));
      expect(
        tester.getTopRight(values.first).dx,
        tester.getTopRight(find.text('0')).dx,
      );
      await tap(tester, '语言');
      expect(find.byType(SimpleDialog), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, '可信设备');
      expect(find.text('本机设置'), findsNothing);
      expect(find.text('暂无可信设备'), findsOneWidget);
    },
  );
  testWidgets('Android navigation opens shared audio/video and settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 789);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final actions = <Object>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Workspace(
          sections: Section.values,
          current: Section.files,
          onSelect: actions.add,
          onSettings: () => actions.add('settings'),
          profile: _Profile(),
          hasRequest: false,
          child: const SizedBox(),
        ),
      ),
    );
    for (final name in ['首页', '传输', '音视频', '设置']) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }
    expect(actions, [
      Section.files,
      Section.history,
      Section.preview,
      'settings',
    ]);
  });
  for (final width in [320.0, 1180.0]) {
    testWidgets('$width: discovery, approval, trust and queue retention', (
      tester,
    ) async {
      await start(tester, Size(width, 840));
      expect(tx.scans, 0);
      await tap(tester, '发送');
      expect(tx.scans, 1);
      expect(find.text('接收'), findsOneWidget);
      expect(rx.receiving, isFalse);
      if (width < 500) await tap(tester, '文件');
      await tap(tester, '书房电脑');
      if (width >= 500) await tap(tester, '文件');
      expect(find.text('确认发送'), findsOneWidget);
      expect(tx.sends, 0);
      expect(profile.additions, 0);
      await tap(tester, '取消');
      await tap(tester, '书房电脑');
      await tap(tester, '发送');
      expect(tx.sends, 1);
      await tap(tester, '信任此设备');
      await tap(tester, '取消');
      expect(profile.additions, 0);
      await tap(tester, '信任此设备');
      await tap(tester, '信任');
      expect(profile.additions, 1);
      // The trust notification temporarily covers the desktop Settings button.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tap(tester, '设置');
      rx.request();
      await tester.pumpAndSettle();
      expect(find.text('收到文件请求'), findsOneWidget);
      expect(find.text('接收文件'), findsOneWidget);
      expect(find.text('设置'), findsNothing);
      expect(find.text('应用内 / EasyLink'), findsOneWidget);
      expect(find.text('查看完整指纹'), findsNothing);
      await tester.tap(find.byTooltip('核对设备指纹'));
      await tester.pumpAndSettle();
      await tap(tester, '关闭');
      expect(rx.downloading, isFalse);
      await tap(tester, '拒绝');
      await tap(tester, '发送');
      expect(find.text('照片.png'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('name validation, temporary identity and narrow layout', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceSettings(profile: DeviceProfile(), editable: true),
      ),
    );
    await tester.enterText(find.byType(TextField), '  ');
    await tester.tap(find.text('保存设置'));
    await tester.pumpAndSettle();
    expect(find.textContaining('32 个字符'), findsOneWidget);
    expect(find.textContaining('临时核对码'), findsOneWidget);
    expect(find.text('移除信任'), findsNothing);
    final tablet = find.widgetWithText(ChoiceChip, '平板');
    await tester.tap(tablet);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(tablet).selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('address diagnostics explain isolation and can be refreshed', (
    tester,
  ) async {
    int count = 0;
    await tester.pumpWidget(
      MaterialApp(home: NetworkHelp(check: () async => count++ > 0)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('未找到适合扫码'), findsOneWidget);
    await tap(tester, '检查网络');
    expect(find.textContaining('可用于扫码'), findsOneWidget);
    expect(find.textContaining('禁止设备互访'), findsOneWidget);
  });
}
