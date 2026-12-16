import 'package:flutter/material.dart';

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
      title: '美食景點雷達',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      home: HomeScreen(
        repository: repository,
        webImportService: webImportService,
      ),
    );
  }
}
