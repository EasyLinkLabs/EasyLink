import 'package:easylink/pairing.dart';
import 'package:easylink/transfer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

class _Listening extends Transfer {
  _Listening() {
    fingerprint = 'AB' * 32;
    listeningPort = 54443;
  }
  @override
  bool get receiving => fingerprint != null;
}

void main() {
  testWidgets(
    'receive code refresh, interface selection and revocation on a narrow phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final receiver = _Listening();
      addTearDown(receiver.dispose);
      var ready = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showReceiveCode(
                  context,
                  receiver,
                  networks: () async => {
                    '127.0.0.1': 'lo',
                    '8.8.8.8': 'external',
                    if (ready) ...{
                      '192.168.1.128': 'wlan0',
                      '10.42.42.15': 'eth0',
                    },
                  },
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      ready = true;
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('192.168.1.128'), findsOneWidget);
      await tester.tap(find.text('切换网络'));
      await tester.pumpAndSettle();
      expect(find.text('8.8.8.8'), findsNothing);
      await tester.tap(find.text('10.42.42.15'));
      await tester.pumpAndSettle();
      expect(find.text('10.42.42.15'), findsNWidgets(2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.byType(QrImageView), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      receiver.stop();
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      expect(find.text('打开'), findsOneWidget);
    },
  );
}
