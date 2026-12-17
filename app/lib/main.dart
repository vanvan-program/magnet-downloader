import 'package:material_ui/material_ui.dart';

import 'src/app_state.dart';
import 'src/core_api.dart';
import 'src/ui/home_page.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState(CoreApi.create())..startupArgs = args;
  runApp(MagnetApp(state: state));
  state.bootstrap();
}

class MagnetApp extends StatelessWidget {
  const MagnetApp({super.key, required this.state});

  final AppState state;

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
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        return MaterialApp(
          title: 'YukiDL',
          debugShowCheckedModeBanner: false,
          themeMode: _mode(state.config.theme),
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
          home: HomePage(state: state),
        );
      },
    );
  }
}
