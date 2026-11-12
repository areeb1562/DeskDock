import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/deskdock_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Align pointer/drag input sampling to high-refresh (>=100Hz) display VSyncs.
  GestureBinding.instance.resamplingEnabled = true;
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(
    const ProviderScope(
      child: DeskDockApp(),
    ),
  );
}
