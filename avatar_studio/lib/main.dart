import 'package:flutter/material.dart';

import 'studio_page.dart';

void main() {
  runApp(const AvatarStudioApp());
}

class AvatarStudioApp extends StatelessWidget {
  const AvatarStudioApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EVA 立绘工坊',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE5532D), brightness: Brightness.dark),
        scaffoldBackgroundColor: const Color(0xFF101114),
        useMaterial3: true,
      ),
      home: const StudioPage(),
    );
  }
}
