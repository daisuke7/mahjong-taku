import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'ui/home_screen.dart';
import 'ui/widgets/fold.dart';
import 'ui/widgets/fold_layout.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 向きは固定しない。卓の構成は画面の縦横比で決める
  // (iPhone Duo の内側画面や Android の大画面は向きの固定に従わないため。
  // docs/portrait-layout-design.md)。
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const MahjongApp());
}

class MahjongApp extends StatelessWidget {
  const MahjongApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '麻雀卓',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1B5E20),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0D3B20),
        fontFamilyFallback: const ['Hiragino Sans', 'Noto Sans JP'],
      ),
      builder: (context, child) =>
          FoldFeatures(child: FoldAppBarTheme(child: child!)),
      home: const HomeScreen(),
    );
  }
}
