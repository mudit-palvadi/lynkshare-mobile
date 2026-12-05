import 'package:client/features/nearby_transfer/presentation/widgets/transfer_progress_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pumpDetails(
  WidgetTester tester, {
  required int fileIndex,
  required int fileCount,
  required int bytesTransferred,
  required int totalBytes,
  required int bytesPerSecond,
  required int etaSeconds,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TransferProgressDetails(
          fileIndex: fileIndex,
          fileCount: fileCount,
          bytesTransferred: bytesTransferred,
          totalBytes: totalBytes,
          bytesPerSecond: bytesPerSecond,
          etaSeconds: etaSeconds,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('shows the current file, bytes, speed and eta', (tester) async {
    await pumpDetails(
      tester,
      fileIndex: 1,
      fileCount: 5,
      bytesTransferred: 3 * 1024 * 1024,
      totalBytes: 10 * 1024 * 1024,
      bytesPerSecond: 2 * 1024 * 1024,
      etaSeconds: 4,
    );

    expect(find.text('File 2 of 5'), findsOneWidget);
    expect(find.text('3.00 MB of 10.00 MB'), findsOneWidget);
    expect(find.text('2.00 MB/s · ETA 4s'), findsOneWidget);
  });

  testWidgets('shows a calculating state before the first rate sample', (
    tester,
  ) async {
    await pumpDetails(
      tester,
      fileIndex: 0,
      fileCount: 1,
      bytesTransferred: 0,
      totalBytes: 1024,
      bytesPerSecond: 0,
      etaSeconds: 0,
    );

    expect(find.text('Calculating speed...'), findsOneWidget);
  });

  testWidgets('shows a zero eta when the bytes are complete', (tester) async {
    await pumpDetails(
      tester,
      fileIndex: 1,
      fileCount: 2,
      bytesTransferred: 2048,
      totalBytes: 2048,
      bytesPerSecond: 1024,
      etaSeconds: 0,
    );

    expect(find.text('1.00 KB/s · ETA 0s'), findsOneWidget);
  });

  testWidgets('formats a long eta in minutes', (tester) async {
    await pumpDetails(
      tester,
      fileIndex: 0,
      fileCount: 2,
      bytesTransferred: 1024 * 1024,
      totalBytes: 4 * 1024 * 1024,
      bytesPerSecond: 1024 * 1024,
      etaSeconds: 125,
    );

    expect(find.text('1.00 MB/s · ETA 2m 5s'), findsOneWidget);
  });
}
