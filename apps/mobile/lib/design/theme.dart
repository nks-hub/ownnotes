import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/platforms.dart';
import 'tokens.dart';
import 'typography.dart';

/// Material 3 themes with the OwnNotes colour roles (spec sections 3.2-3.6).
/// Use as `theme: OwnTheme.light(), darkTheme: OwnTheme.dark()`.
abstract final class OwnTheme {
  static ThemeData light([TextScaler scaler = TextScaler.noScaling]) =>
      _build(OwnColors.light, Brightness.light, scaler);
  static ThemeData dark([TextScaler scaler = TextScaler.noScaling]) =>
      _build(OwnColors.dark, Brightness.dark, scaler);

  /// Colour scheme mapped from the roles. [OwnColors.canvas] is the surface;
  /// the document colour is the lowest container and the raised surface the
  /// container levels above it.
  static ColorScheme scheme(OwnColors c, Brightness brightness) {
    final light = brightness == Brightness.light;
    return ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.onAccent,
      primaryContainer: c.selected,
      onPrimaryContainer: c.onSelected,
      secondary: c.textSecondary,
      onSecondary: c.canvas,
      secondaryContainer: c.selected,
      onSecondaryContainer: c.onSelected,
      tertiary: c.info,
      onTertiary: c.canvas,
      tertiaryContainer: c.infoContainer,
      onTertiaryContainer: c.info,
      error: c.error,
      onError: light ? const Color(0xFFFFFFFF) : c.canvas,
      errorContainer: c.errorContainer,
      onErrorContainer: c.error,
      surface: c.canvas,
      onSurface: c.text,
      onSurfaceVariant: c.textSecondary,
      surfaceDim: c.canvas,
      surfaceBright: c.document,
      surfaceContainerLowest: c.document,
      surfaceContainerLow: c.canvas,
      surfaceContainer: c.raised,
      surfaceContainerHigh: c.raised,
      surfaceContainerHighest: c.raised,
      outline: c.outline,
      outlineVariant: c.divider,
      shadow: const Color(0xFF000000),
      scrim: const Color(0xFF000000),
      inverseSurface: c.text,
      onInverseSurface: c.canvas,
      inversePrimary: light ? OwnColors.dark.accent : OwnColors.light.accent,
      surfaceTint: const Color(0x00000000),
    );
  }

  static ThemeData _build(
    OwnColors c,
    Brightness brightness,
    TextScaler scaler,
  ) {
    final desktop = isDesktopApp;
    final scheme = OwnTheme.scheme(c, brightness);
    final base = ThemeData(colorScheme: scheme, useMaterial3: true);
    final text = OwnType.textTheme(
      base.textTheme,
      desktop: desktop,
    ).apply(bodyColor: c.text, displayColor: c.text);
    final control = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(OwnShape.controlRadius),
    );
    final buttonSize = Size(64, desktop ? 36 : OwnShape.target);
    final buttonPadding = EdgeInsets.symmetric(
      horizontal: desktop ? 14 : 20,
      vertical: desktop ? 7 : 12,
    );
    final heading = text.titleLarge!;
    final toolbarHeight = math.max(
      desktop ? 44.0 : kToolbarHeight,
      scaler.scale(heading.fontSize!) * heading.height! + 8,
    );
    BorderSide? ring(Set<WidgetState> s, BorderSide? rest) =>
        s.contains(WidgetState.focused)
        ? BorderSide(color: c.accent, width: OwnShape.focusRing)
        : rest;
    final outlineSide = BorderSide(color: c.outline, width: 1);

    return base.copyWith(
      colorScheme: scheme,
      textTheme: text,
      primaryTextTheme: text,
      scaffoldBackgroundColor: c.canvas,
      canvasColor: c.canvas,
      extensions: [c],
      dividerTheme: DividerThemeData(color: c.divider, space: 1, thickness: 1),
      iconTheme: IconThemeData(color: c.text, size: OwnShape.icon),
      appBarTheme: AppBarTheme(
        toolbarHeight: toolbarHeight,
        titleSpacing: desktop ? 12 : null,
        backgroundColor: c.canvas,
        foregroundColor: c.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: Border(bottom: BorderSide(color: c.divider)),
        surfaceTintColor: Colors.transparent,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(color: c.text, size: OwnShape.icon),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          visualDensity: desktop ? VisualDensity.standard : null,
          minimumSize: desktop ? buttonSize : const Size(64, 52),
          padding: buttonPadding,
          shape: control,
          textStyle: OwnType.button,
          backgroundColor: c.accent,
          foregroundColor: c.onAccent,
          disabledBackgroundColor: c.raised,
          disabledForegroundColor: c.textSecondary,
        ).copyWith(side: WidgetStateProperty.resolveWith((s) => ring(s, null))),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style:
            OutlinedButton.styleFrom(
              visualDensity: desktop ? VisualDensity.standard : null,
              minimumSize: buttonSize,
              padding: buttonPadding,
              shape: control,
              textStyle: OwnType.button,
              foregroundColor: c.accent,
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (s) => ring(s, outlineSide),
              ),
            ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          visualDensity: desktop ? VisualDensity.standard : null,
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: control,
          textStyle: OwnType.button,
          foregroundColor: c.accent,
        ).copyWith(side: WidgetStateProperty.resolveWith((s) => ring(s, null))),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: Size.square(desktop ? 36 : OwnShape.target),
          iconSize: desktop ? 20 : OwnShape.icon,
          visualDensity: VisualDensity.standard,
          foregroundColor: c.text,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        elevation: 2,
        shape: control,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: desktop,
        filled: true,
        fillColor: c.document,
        labelStyle: TextStyle(color: c.textSecondary),
        helperStyle: OwnType.metadata.copyWith(color: c.textSecondary),
        errorStyle: OwnType.metadata.copyWith(color: c.error),
        contentPadding: EdgeInsets.symmetric(
          horizontal: desktop ? OwnSpace.m : OwnSpace.l,
          vertical: desktop ? 10 : OwnSpace.l,
        ),
        enabledBorder: _field(outlineSide),
        disabledBorder: _field(BorderSide(color: c.divider)),
        focusedBorder: _field(BorderSide(color: c.accent, width: 2)),
        errorBorder: _field(BorderSide(color: c.error)),
        focusedErrorBorder: _field(BorderSide(color: c.error, width: 2)),
        border: _field(outlineSide),
      ),
      cardTheme: CardThemeData(
        color: c.document,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OwnShape.sheetRadius),
          side: BorderSide(color: c.divider),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.document,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OwnShape.sheetRadius),
        ),
        titleTextStyle: text.titleMedium,
        contentTextStyle: text.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.document,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: c.outline,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(OwnShape.sheetRadius),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.text,
        contentTextStyle: text.bodyMedium?.copyWith(color: c.canvas),
        actionTextColor: brightness == Brightness.light
            ? OwnColors.dark.accent
            : OwnColors.light.accent,
        shape: control,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: c.text,
        textColor: c.text,
        selectedColor: c.onSelected,
        selectedTileColor: c.selected,
        minVerticalPadding: desktop ? OwnSpace.xs : OwnSpace.s,
        minLeadingWidth: desktop ? 24 : null,
        horizontalTitleGap: desktop ? 12 : null,
        titleTextStyle: desktop ? text.bodyMedium : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OwnShape.navItemRadius),
        ),
      ),
      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: c.canvas,
        surfaceTintColor: Colors.transparent,
        indicatorColor: c.selected,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OwnShape.navItemRadius),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.raised,
        selectedColor: c.selected,
        checkmarkColor: c.onSelected,
        side: BorderSide(color: c.divider),
        labelStyle: OwnType.metadata.copyWith(color: c.text),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.accent : null,
        ),
        checkColor: WidgetStatePropertyAll(c.onAccent),
        side: WidgetStateBorderSide.resolveWith(
          (s) => BorderSide(
            color: s.contains(WidgetState.selected) ? c.accent : c.outline,
            width: 2,
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.onAccent : c.outline,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.accent : c.canvas,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.accent : c.outline,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: c.accent,
        linearTrackColor: c.raised,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: c.text,
          borderRadius: BorderRadius.circular(OwnShape.compactRadius),
        ),
        textStyle: OwnType.metadata.copyWith(color: c.canvas),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.accent,
        selectionColor: c.selected,
        selectionHandleColor: c.accent,
      ),
    );
  }

  static OutlineInputBorder _field(BorderSide side) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(OwnShape.controlRadius),
    borderSide: side,
  );
}
