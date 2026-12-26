import 'package:easylink/camera_card.dart';
import 'package:easylink/microphone_card.dart';
import 'package:easylink/windows_camera.dart';
import 'package:easylink/windows_microphone.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _Camera extends CameraPlatform {
  bool trusted = true;
  bool installed = false;
  int setups = 0;

  @override
  Future<CameraStatus> status() async => CameraStatus(
    supported: true,
    controlPath: installed ? 'verified' : null,
    canInstall: trusted,
    canUninstall: true,
  );

  @override
  Future<String> setup({required bool install}) async {
    setups++;
    installed = install;
    return 'ok';
  }
}

class _Audio extends MicrophonePlatform {
  int probes = 0;
  MicrophoneDevice state = MicrophoneDevice.missing;

  @override
  Future<MicrophoneDevice> status({bool last = false}) async {
    probes++;
    return state;
  }
}

Widget _app(Listenable controller, Widget Function() card) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: ListenableBuilder(
        listenable: controller,
        builder: (_, _) => card(),
      ),
    ),
  ),
);

void main() {
  test('native pair_missing is actionable and blocks routing', () {
    expect(
      MicrophoneDevice.parse('pair_missing'),
      MicrophoneDevice.pairMissing,
    );
  });
  test('native port_type is actionable and blocks routing', () {
    expect(MicrophoneDevice.parse('port_type'), MicrophoneDevice.portType);
  });
  test('native port_name is actionable and blocks routing', () {
    expect(MicrophoneDevice.parse('port_name'), MicrophoneDevice.portName);
  });
  test('native driver_catalog is actionable and blocks routing', () {
    expect(
      MicrophoneDevice.parse('driver_catalog'),
      MicrophoneDevice.driverCatalog,
    );
  });
  test('native driver_identity is actionable and blocks routing', () {
    expect(
      MicrophoneDevice.parse('driver_identity'),
      MicrophoneDevice.driverIdentity,
    );
  });
  testWidgets(
    'incomplete camera repair requires a trusted package and confirmation',
    (tester) async {
      final platform = _Camera()..trusted = false;
      final camera = WindowsCamera(() => null, platform: platform);
      addTearDown(camera.dispose);
      await camera.check();
      await tester.pumpWidget(_app(camera, () => CameraCard(camera: camera)));
      expect(find.text('更新或修复'), findsNothing);
      expect(find.textContaining('未找到可信'), findsOneWidget);
      platform.trusted = true;
      await tester.tap(find.text('重新检查'));
      await tester.pumpAndSettle();
      expect(find.text('安装虚拟摄像头'), findsNothing);
      await tester.tap(find.text('更新或修复'));
      await tester.pumpAndSettle();
      expect(find.textContaining('未签名'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(platform.setups, 0);
      await tester.tap(find.text('更新或修复'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续修复'));
      await tester.pumpAndSettle();
      expect(platform.setups, 1);
      expect(find.textContaining('组件已安装'), findsOneWidget);
      expect(find.text('开启虚拟摄像头'), findsNothing);
      expect(camera.active, isFalse);
    },
  );

  testWidgets('preview-only grants do not suggest installing components', (
    tester,
  ) async {
    final camera = WindowsCamera(() => null, platform: _Camera());
    addTearDown(camera.dispose);
    await camera.check();
    await tester.pumpWidget(
      _app(camera, () => CameraCard(camera: camera, allowed: false)),
    );
    expect(find.textContaining('重新配对'), findsOneWidget);
    expect(find.text('安装虚拟摄像头'), findsNothing);
    expect(find.text('更新或修复'), findsNothing);
    expect(find.text('卸载组件'), findsNothing);
    final mic = WindowsMicrophone(() => null, platform: _Audio());
    addTearDown(mic.dispose);
    await mic.check();
    await tester.pumpWidget(
      _app(mic, () => MicrophoneCard(microphone: mic, allowed: false)),
    );
    expect(find.textContaining('重新配对'), findsOneWidget);
    expect(find.text('查看安装步骤'), findsNothing);
  });

  testWidgets('mic guide can recheck the device without starting audio', (
    tester,
  ) async {
    final audio = _Audio();
    final mic = WindowsMicrophone(() => null, platform: audio);
    addTearDown(mic.dispose);
    await mic.check();
    await tester.pumpWidget(_app(mic, () => MicrophoneCard(microphone: mic)));
    await tester.tap(find.text('查看安装步骤'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第三方非开源'), findsOneWidget);
    expect(audio.probes, 1);
    audio.state = MicrophoneDevice.incompatible;
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('重新检测'),
      ),
    );
    await tester.pumpAndSettle();
    expect(audio.probes, 2);
    expect(find.text('打开声音设置'), findsOneWidget);
    await tester.tap(find.text('查看安装步骤'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无需重复安装'), findsOneWidget);
    expect(find.textContaining('Install Driver'), findsNothing);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(mic.active, isFalse);
    expect(audio.probes, 2);
  });
}
