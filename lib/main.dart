import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'services/place_repository.dart';
import 'services/storage_service.dart';
import 'services/web_import_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repository = PlaceRepository(StorageService());
  await repository.load();
  runApp(
    MeiShiJingDianLeiDaApp(
      repository: repository,
      webImportService: createWebImportService(),
    ),
  );
}

class MeiShiJingDianLeiDaApp extends StatelessWidget {
  const MeiShiJingDianLeiDaApp({
    super.key,
    required this.repository,
    required this.webImportService,
  });

  final PlaceRepository repository;
  final WebImportService webImportService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '踩點趣',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      // 全域避開 Android/iOS 下方系統導覽列，確保所有頁面與彈窗都不會超出導覽列範圍；
      // 鍵盤彈出時改由 Scaffold 的 viewInsets 處理，不額外留白。
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        final keyboardOpen = mediaQuery.viewInsets.bottom > 0;
        final systemBottom = mediaQuery.padding.bottom > 0
            ? mediaQuery.padding.bottom
            : mediaQuery.viewPadding.bottom;
        final bottomInset = keyboardOpen ? 0.0 : systemBottom;
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        final barColor = theme.colorScheme.surface;

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            systemNavigationBarColor: barColor,
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
          child: ColoredBox(
            color: barColor,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: MediaQuery(
                data: keyboardOpen
                    ? mediaQuery
                    : mediaQuery.copyWith(
                        padding: mediaQuery.padding.copyWith(bottom: 0),
                        viewPadding: mediaQuery.viewPadding.copyWith(bottom: 0),
                      ),
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        );
      },
      home: HomeScreen(
        repository: repository,
        webImportService: webImportService,
      ),
    );
  }
}
