import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Colours and shapes used across the app.
class Look {
  static const ink = Color(0xFF17191C);
  static const soft = Color(0xFF5C626A);
  static const tile = Color(0xFFF0F1F3);
  static const line = Color(0xFFE2E4E8);
  static const accent = Color(0xFFD4490C);
  static const green = Color(0xFF1C9A57);
  static const idle = Color(0xFFA9AEB6);
  static const cream = Color(0xFFF7EEDC);
  static const radius = BorderRadius.all(Radius.circular(12));
  static const side = 20.0;

  static const title = TextStyle(
      fontSize: 28, height: 1.15, fontWeight: FontWeight.w700, color: ink);
  static const heading = TextStyle(
      fontSize: 15, height: 1.3, fontWeight: FontWeight.w600, color: soft);
  static const body = TextStyle(
      fontSize: 17, height: 1.3, fontWeight: FontWeight.w600, color: ink);
  static const note = TextStyle(
      fontSize: 15, height: 1.35, fontWeight: FontWeight.w500, color: soft);

  static ThemeData theme() {
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      fontFamily: 'Hanken',
      scaffoldBackgroundColor: Colors.white,
      colorScheme: const ColorScheme.light(
          primary: accent,
          onPrimary: Colors.white,
          secondary: ink,
          onSecondary: Colors.white,
          surface: Colors.white,
          onSurface: ink,
          error: Color(0xFFB3261E)),
    );
    return base.copyWith(
      splashFactory: InkRipple.splashFactory,
      textSelectionTheme: const TextSelectionThemeData(
          cursorColor: accent, selectionHandleColor: accent),
      sliderTheme: base.sliderTheme.copyWith(
          activeTrackColor: accent,
          inactiveTrackColor: line,
          thumbColor: ink,
          overlayColor: accent.withValues(alpha: .1),
          trackHeight: 5),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? accent : const Color(0xFFC4C8CE)),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      snackBarTheme: const SnackBarThemeData(
          backgroundColor: ink,
          behavior: SnackBarBehavior.floating,
          contentTextStyle: TextStyle(
              fontFamily: 'Hanken',
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: Colors.white),
          shape: RoundedRectangleBorder(borderRadius: radius)),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: tile,
        labelStyle: note,
        floatingLabelStyle: TextStyle(color: soft),
        border: OutlineInputBorder(
            borderRadius: radius, borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
            borderRadius: radius, borderSide: BorderSide(color: ink, width: 2)),
      ),
    );
  }

  static const bars = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.white,
      systemNavigationBarIconBrightness: Brightness.dark);

  static void say(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }
}

enum Fill { grey, black, orange, outline }

/// The one button shape in the app.
class Block extends StatelessWidget {
  const Block(this.label,
      {super.key, this.onTap, this.fill = Fill.grey, this.height = 52, this.textSize = 16});
  final double textSize;
  final String label;
  final VoidCallback? onTap;
  final Fill fill;
  final double height;

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    final back = switch (fill) {
      Fill.grey => Look.tile,
      Fill.black => Look.ink,
      Fill.orange => off ? Look.tile : Look.accent,
      Fill.outline => Colors.white,
    };
    final front = switch (fill) {
      Fill.black => Colors.white,
      Fill.orange => off ? Look.idle : Colors.white,
      _ => off ? Look.idle : Look.ink,
    };
    return Semantics(
      button: true,
      selected: fill == Fill.black,
      enabled: !off,
      child: Material(
        color: back,
        shape: RoundedRectangleBorder(
            borderRadius: Look.radius,
            side: fill == Fill.outline
                ? const BorderSide(color: Color(0xFFCDD1D6))
                : BorderSide.none),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: textSize,
                          fontWeight: FontWeight.w600,
                          color: front)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A sheet that slides up from the bottom.
Future<T?> showSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(top: false, child: builder(context)),
      ),
    );
