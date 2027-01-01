import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'apron_operations_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // تثبيت اتجاه الشاشة الرأسي لسهولة التشغيل في كابينة الحافلة
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  runApp(const SaasApronOperationsApp());
}

class SaasApronOperationsApp extends StatelessWidget {
  const SaasApronOperationsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SAAS Apron Ops - JED',
      debugShowCheckedModeBanner: false,

      // مواكبة لغة الجهاز تلقائياً (العربية والإنجليزية)
      supportedLocales: const [
        Locale('ar', 'SA'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],

      // مواكبة الوضع النهاري والليلي للجهاز تلقائياً (ThemeMode.system)
      themeMode: ThemeMode.system,

      // السمة النهارية (تباين عالٍ لشمس ساحة المطار)
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF008069),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFEFEAE2),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF1F2C34),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),

      // السمة الليلية (مريحة للعين في المناوبات الليلية بالمطار)
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00A884),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B141A),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF1F2C34),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),

      home: const ApronOperationsScreen(),
    );
  }
}
