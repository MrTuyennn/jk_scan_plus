import 'package:flutter/material.dart';
import 'package:jk_camera_scan_plus/jk_camera_scan_plus.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(home: ScannerPage());
  }
}

class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key});

  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  final JkCameraScannerController _controller = JkCameraScannerController();

  BarcodeResult? _lastResult;
  TorchState _torchState = TorchState.off;
  CameraFacing _facing = CameraFacing.back;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickFromGallery() async {
    final List<BarcodeResult> results =
        await JkCameraScanPlus.pickAndScanImage();
    if (!mounted) return;
    setState(() => _lastResult = results.isEmpty ? null : results.first);
    if (results.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('No barcode found (or picker was canceled).')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('jk_camera_scan_plus example')),
      body: Column(
        children: <Widget>[
          Expanded(
            child: ScannerView(
              controller: _controller,
              options: const ScanOptions(),
              onScan: (List<BarcodeResult> results) {
                if (results.isEmpty) return;
                setState(() => _lastResult = results.first);
              },
              onError: (ScannerException error) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('${error.type}: ${error.message}')),
                );
              },
              errorBuilder: (BuildContext context, ScannerException error) {
                return ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          error.message,
                          style: const TextStyle(color: Colors.white),
                          textAlign: TextAlign.center,
                        ),
                        if (error.type ==
                            ScannerErrorType
                                .cameraPermissionDenied) ...<Widget>[
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: JkCameraScanPlus.openAppSettings,
                            child: const Text('Open Settings'),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _lastResult == null
                  ? 'No scan yet'
                  : '${_lastResult!.format}: ${_lastResult!.displayValue ?? _lastResult!.rawValue}',
              textAlign: TextAlign.center,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: <Widget>[
                IconButton(
                  tooltip: 'Toggle torch',
                  icon: Icon(_torchState == TorchState.on
                      ? Icons.flash_on
                      : Icons.flash_off),
                  onPressed: () async {
                    final TorchState state = await _controller.toggleTorch();
                    if (!mounted) return;
                    setState(() => _torchState = state);
                  },
                ),
                IconButton(
                  tooltip: 'Switch camera',
                  icon: const Icon(Icons.cameraswitch),
                  onPressed: () async {
                    final CameraFacing facing =
                        await _controller.switchCamera();
                    if (!mounted) return;
                    setState(() => _facing = facing);
                  },
                ),
                IconButton(
                  tooltip: 'Pick from gallery',
                  icon: const Icon(Icons.photo_library),
                  onPressed: _pickFromGallery,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('Facing: $_facing'),
          ),
        ],
      ),
    );
  }
}
