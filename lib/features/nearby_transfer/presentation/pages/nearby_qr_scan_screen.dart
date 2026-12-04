import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../../core/theme/app_theme.dart';
import '../../data/discovery/lan_manual_address.dart';

/// Scans a receiver's `lynk://lan` QR and returns the parsed payload.
class NearbyQrScanScreen extends StatefulWidget {
  const NearbyQrScanScreen({super.key});

  @override
  State<NearbyQrScanScreen> createState() => _NearbyQrScanScreenState();
}

class _NearbyQrScanScreenState extends State<NearbyQrScanScreen> {
  late final MobileScannerController _controller;
  bool _scanned = false;
  bool _invalidShown = false;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_scanned || !mounted) return;
    String? raw;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.isNotEmpty) {
        raw = value;
        break;
      }
    }
    if (raw == null) return;

    final payload = LanQrPayload.tryParse(raw);
    if (payload == null) {
      if (_invalidShown) return;
      _invalidShown = true;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That is not a nearby transfer QR.')),
      );
      unawaited(
        Future<void>.delayed(const Duration(seconds: 2), () {
          _invalidShown = false;
        }),
      );
      return;
    }
    _scanned = true;
    if (!mounted) return;
    Navigator.of(context).pop(payload);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Scan nearby QR')),
      body: Stack(
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          Center(
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                border: Border.all(color: theme.primary, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          Positioned(
            bottom: 40,
            left: 24,
            right: 24,
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "Align the receiver's QR code within the frame",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
                SizedBox(height: 8),
                Text(
                  'On the receiver: Receive nearby > Show pairing QR.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
