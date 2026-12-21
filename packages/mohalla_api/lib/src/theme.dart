import 'package:material_ui/material_ui.dart';

/// Paper POS family: cream paper, maroon ink, gold rule.
/// Same visual language as the other shop apps, kept plain for milestone 1.
const Color kCream = Color(0xFFFDF6EC);
const Color kCreamDeep = Color(0xFFF4E8D7);
const Color kMaroon = Color(0xFF7A1F1F);
const Color kMaroonDark = Color(0xFF5A1414);
const Color kGold = Color(0xFFC9A227);
const Color kInk = Color(0xFF2B2118);

ThemeData buildMohallaTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: ColorScheme.fromSeed(
      seedColor: kMaroon,
      primary: kMaroon,
      secondary: kGold,
      surface: kCream,
    ),
  );

  return base.copyWith(
    scaffoldBackgroundColor: kCream,
    appBarTheme: const AppBarTheme(
      backgroundColor: kMaroon,
      foregroundColor: kCream,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: kCream,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.3,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kCreamDeep, width: 1.2),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kCreamDeep, width: 1.2),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kMaroon, width: 1.6),
      ),
      labelStyle: const TextStyle(color: kInk),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kMaroon,
        foregroundColor: kCream,
        minimumSize: const Size.fromHeight(50),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: kMaroon),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: kCreamDeep, width: 1.2),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: kMaroon,
      foregroundColor: kCream,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: kMaroonDark,
      contentTextStyle: TextStyle(color: kCream),
      behavior: SnackBarBehavior.floating,
    ),
    dividerTheme: const DividerThemeData(color: kCreamDeep, thickness: 1),
    textTheme: base.textTheme.apply(bodyColor: kInk, displayColor: kInk),
  );
}
