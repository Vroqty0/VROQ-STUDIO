import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app.dart';
import 'app/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: VroqColors.black,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: VroqColors.charcoal,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  try {
    final services = await AppServices.init();
    runApp(VroqApp(services: services));
  } catch (e, st) {
    debugPrint('VROQ startup failed: $e\n$st');
    runApp(StartupErrorApp(error: e));
  }
}
