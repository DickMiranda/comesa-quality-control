import 'package:flutter/material.dart';

import 'models.dart';

/// Paleta industrial COMESA: azul oscuro, blanco y verde.
const azulComesa = Color(0xFF0B2545);
const azulMedio = Color(0xFF13315C);
const verdeComesa = Color(0xFF2E9E5B);
const ambar = Color(0xFFE0A100);
const rojo = Color(0xFFC62828);

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: azulComesa,
    brightness: b,
    primary: dark ? const Color(0xFF8FB3E8) : azulComesa,
    secondary: verdeComesa,
    surface: dark ? const Color(0xFF0E1726) : Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xFF08111E) : const Color(0xFFF2F5F9),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF0E1726) : azulComesa,
      foregroundColor: Colors.white,
      centerTitle: false,
      titleTextStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: .5, color: Colors.white),
    ),
    cardTheme: CardTheme(
      elevation: 0,
      color: dark ? const Color(0xFF12203A) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: verdeComesa,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(54),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: .5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      filled: true,
      isDense: true,
    ),
  );
}

Color colorEstado(EstadoQC e) => switch (e) {
      EstadoQC.pendiente => ambar,
      EstadoQC.liberado => verdeComesa,
      EstadoQC.observado => rojo,
      EstadoQC.otro => Colors.blueGrey,
    };

IconData iconoEstado(EstadoQC e) => switch (e) {
      EstadoQC.pendiente => Icons.pending_actions,
      EstadoQC.liberado => Icons.verified,
      EstadoQC.observado => Icons.report_problem,
      EstadoQC.otro => Icons.help_outline,
    };

String nombreEstado(EstadoQC e) => switch (e) {
      EstadoQC.pendiente => 'Pendiente',
      EstadoQC.liberado => 'Liberado',
      EstadoQC.observado => 'Observado',
      EstadoQC.otro => 'Otro',
    };

IconData iconoCategoria(Categoria c) => switch (c) {
      Categoria.fundicion => Icons.local_fire_department,
      Categoria.metalmecanica => Icons.precision_manufacturing,
      Categoria.sinClasificar => Icons.help_outline,
    };

String nombreCategoria(Categoria c) => switch (c) {
      Categoria.fundicion => 'Fundición',
      Categoria.metalmecanica => 'Metal mecánica',
      Categoria.sinClasificar => 'Sin clasificar',
    };

class EstadoChip extends StatelessWidget {
  final EstadoQC estado;
  final String texto;
  const EstadoChip(this.estado, this.texto, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = colorEstado(estado);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.withOpacity(.14), borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(iconoEstado(estado), size: 14, color: c),
        const SizedBox(width: 4),
        Text(texto.isEmpty ? nombreEstado(estado) : texto,
            style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 12)),
      ]),
    );
  }
}
