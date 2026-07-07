import 'package:flutter/material.dart';
import 'package:jk_camera_scan_plus_android/jk_camera_scan_plus_android.dart';

void main() {
  // Registers the Android platform implementation, matching what Flutter's
  // plugin loader does automatically for a real app depending on
  // jk_camera_scan_plus. This example only exists to satisfy pub.dev's
  // "every package needs an example" scoring; see jk_camera_scan_plus/example
  // for the real usage demo.
  JkCameraScanPlusAndroid.registerWith();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: Scaffold(
        body: Center(
          child: Text(
              'jk_camera_scan_plus_android\n(platform implementation package)'),
        ),
      ),
    );
  }
}
