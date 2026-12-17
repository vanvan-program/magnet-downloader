import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';

import 'src/app_state.dart';
import 'src/core_api.dart';
import 'src/models.dart';
import 'src/ui/home_page.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState(CoreApi.create())..startupArgs = args;
  runApp(MagnetApp(state: state));
  state.bootstrap();
}

class MagnetApp extends StatefulWidget {
  const MagnetApp({super.key, required this.state});

  final AppState state;

  @override
  State<MagnetApp> createState() => _MagnetAppState();
}

class _MagnetAppState extends State<MagnetApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.state.checkClipboardOnResume();
      widget.state.refreshAndroidStorage();
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await widget.state.shutdown();
    return AppExitResponse.exit;
  }

  ThemeMode _mode(String theme) {
    switch (theme) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2F6FED);
    return ValueListenableBuilder<AppConfig>(
      valueListenable: widget.state.configNotifier,
      builder: (context, cfg, _) {
        return MaterialApp(
          title: 'YukiDL',
          debugShowCheckedModeBanner: false,
          themeMode: _mode(cfg.theme),
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: seed),
            useMaterial3: true,
            visualDensity: VisualDensity.adaptivePlatformDensity,
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
            useMaterial3: true,
            visualDensity: VisualDensity.adaptivePlatformDensity,
          ),
          home: HomePage(state: widget.state),
        );
      },
    );
  }
}
