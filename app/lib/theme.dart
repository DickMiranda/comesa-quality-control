import 'package:flutter/material.dart';

import 'models.dart';

/// Paleta industrial COMESA: azul oscuro, blanco y verde.
const azulComesa = Color(0xFF0B2545);
const azulMedio = Color(0xFF13315C);
const verdeComesa = Color(0xFF2E9E5B);
const ambar = Color(0xFFE0A100);
const rojo = Color(0xFFC62828);

/// v1.7 · Temas profesionales (claro y oscuro en cada uno). Todos conservan la identidad COMESA:
/// azul industrial para la estructura y verde para la acción principal.
class Paleta {
  final String nombre;
  final Color primario, primarioOscuro, acento, barra, barraOscura, fondo, fondoOscuro, tarjetaOscura;
  const Paleta(this.nombre, {required this.primario, required this.primarioOscuro, required this.acento, required this.barra,
      required this.barraOscura, required this.fondo, required this.fondoOscuro, required this.tarjetaOscura});
}

const paletas = <String, Paleta>{
  'comesa': Paleta('COMESA (azul industrial)',
      primario: azulComesa, primarioOscuro: Color(0xFF8FB3E8), acento: verdeComesa, barra: azulComesa,
      barraOscura: Color(0xFF0E1726), fondo: Color(0xFFF2F5F9), fondoOscuro: Color(0xFF08111E), tarjetaOscura: Color(0xFF12203A)),
  'acero': Paleta('Acero (gris azulado)',
      primario: Color(0xFF2F4858), primarioOscuro: Color(0xFF9FB8C8), acento: Color(0xFF2E8B6E), barra: Color(0xFF2F4858),
      barraOscura: Color(0xFF151B20), fondo: Color(0xFFF1F3F5), fondoOscuro: Color(0xFF0D1114), tarjetaOscura: Color(0xFF1A2228)),
  'grafito': Paleta('Grafito (neutro)',
      primario: Color(0xFF263238), primarioOscuro: Color(0xFFB0BEC5), acento: Color(0xFF00897B), barra: Color(0xFF263238),
      barraOscura: Color(0xFF121212), fondo: Color(0xFFF4F4F4), fondoOscuro: Color(0xFF0B0B0B), tarjetaOscura: Color(0xFF1C1C1C)),
  'contraste': Paleta('Alto contraste',
      primario: Color(0xFF002B5C), primarioOscuro: Color(0xFFBFD9FF), acento: Color(0xFF00703C), barra: Color(0xFF00152E),
      barraOscura: Colors.black, fondo: Colors.white, fondoOscuro: Colors.black, tarjetaOscura: Color(0xFF111111)),
};

ThemeData buildTheme(Brightness b, {String tema = 'comesa'}) {
  final dark = b == Brightness.dark;
  final p = paletas[tema] ?? paletas['comesa']!;
  final scheme = ColorScheme.fromSeed(
    seedColor: p.primario,
    brightness: b,
    primary: dark ? p.primarioOscuro : p.primario,
    secondary: p.acento,
    surface: dark ? p.barraOscura : Colors.white,
  );
  // v1.8.4 · Colores de texto EXPLÍCITOS en todos los componentes (filtros, selectores, listas desplegables, búsquedas,
  // menús y ventanas): texto oscuro sobre fondo claro en el tema claro y texto claro sobre fondo oscuro en el oscuro.
  // Antes algunos heredaban el blanco de la barra superior y quedaban invisibles sobre fondos blancos.
  final texto = scheme.onSurface, textoSuave = scheme.onSurfaceVariant, deshabilitado = scheme.onSurface.withOpacity(.38);
  final panel = dark ? p.tarjetaOscura : Colors.white, relleno = dark ? const Color(0xFF1A2A44) : const Color(0xFFF6F8FB);
  final base = ThemeData(brightness: b, useMaterial3: true).textTheme.apply(bodyColor: texto, displayColor: texto);
  final menu = MenuStyle(backgroundColor: WidgetStatePropertyAll(panel), surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    textTheme: base,
    primaryTextTheme: base,
    disabledColor: deshabilitado,
    iconTheme: IconThemeData(color: textoSuave),
    listTileTheme: ListTileThemeData(textColor: texto, iconColor: textoSuave, selectedColor: scheme.primary),
    popupMenuTheme: PopupMenuThemeData(color: panel, surfaceTintColor: Colors.transparent, textStyle: TextStyle(color: texto, fontSize: 15),
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(color: s.contains(WidgetState.disabled) ? deshabilitado : texto, fontSize: 15))),
    menuTheme: MenuThemeData(style: menu),
    dropdownMenuTheme: DropdownMenuThemeData(textStyle: TextStyle(color: texto), menuStyle: menu,
        inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: relleno, labelStyle: TextStyle(color: textoSuave), hintStyle: TextStyle(color: textoSuave))),
    menuButtonTheme: MenuButtonThemeData(style: ButtonStyle(foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? deshabilitado : texto))),
    dialogTheme: DialogTheme(backgroundColor: panel, surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(color: texto, fontSize: 20, fontWeight: FontWeight.w700), contentTextStyle: TextStyle(color: texto, fontSize: 15, height: 1.35)),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: panel, modalBackgroundColor: panel, surfaceTintColor: Colors.transparent),
    searchBarTheme: SearchBarThemeData(backgroundColor: WidgetStatePropertyAll(relleno), textStyle: WidgetStatePropertyAll(TextStyle(color: texto)),
        hintStyle: WidgetStatePropertyAll(TextStyle(color: textoSuave))),
    searchViewTheme: SearchViewThemeData(backgroundColor: panel, headerTextStyle: TextStyle(color: texto), headerHintStyle: TextStyle(color: textoSuave)),
    textSelectionTheme: TextSelectionThemeData(cursorColor: scheme.primary, selectionColor: scheme.primary.withOpacity(.30), selectionHandleColor: scheme.primary),
    checkboxTheme: CheckboxThemeData(side: BorderSide(color: textoSuave, width: 1.6)),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? scheme.primary : textoSuave)),
    segmentedButtonTheme: SegmentedButtonThemeData(style: ButtonStyle(
      foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? deshabilitado
          : s.contains(WidgetState.selected) ? scheme.onSecondaryContainer : texto),
    )),
    expansionTileTheme: ExpansionTileThemeData(textColor: texto, collapsedTextColor: texto, iconColor: textoSuave, collapsedIconColor: textoSuave),
    scaffoldBackgroundColor: dark ? p.fondoOscuro : p.fondo,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? p.barraOscura : p.barra,
      foregroundColor: Colors.white,
      centerTitle: false,
      titleTextStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: .3, color: Colors.white),
    ),
    cardTheme: CardTheme(
      elevation: 0,
      color: dark ? p.tarjetaOscura : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: dark ? Colors.white10 : const Color(0xFFE3E8EF)),
      ),
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    ),
    chipTheme: ChipThemeData(
      labelStyle: TextStyle(fontSize: 12.5, color: texto),
      secondaryLabelStyle: TextStyle(fontSize: 12.5, color: scheme.onSecondaryContainer, fontWeight: FontWeight.w600),
      backgroundColor: panel,
      selectedColor: scheme.secondaryContainer,
      disabledColor: scheme.onSurface.withOpacity(.08),
      checkmarkColor: scheme.onSecondaryContainer,
      iconTheme: IconThemeData(color: textoSuave, size: 16),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(fontSize: 11.5, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.acento,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(50),
        textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, letterSpacing: .3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      filled: true,
      fillColor: relleno,
      isDense: true,
      labelStyle: TextStyle(color: textoSuave),
      floatingLabelStyle: TextStyle(color: scheme.primary),
      hintStyle: TextStyle(color: textoSuave),
      helperStyle: TextStyle(color: textoSuave),
      prefixIconColor: textoSuave,
      suffixIconColor: textoSuave,
    ),
  );
}

/// v1.8 · Color de texto o icono LEGIBLE sobre [fondo]: blanco sobre fondos oscuros y azul muy oscuro sobre
/// fondos claros (ámbar, celeste…). Evita textos blancos invisibles en el tema claro.
Color sobre(Color fondo) =>
    ThemeData.estimateBrightnessForColor(fondo) == Brightness.dark ? Colors.white : const Color(0xFF0B1A2E);

/// v1.8.4 · Semáforo de estados (solo visual: nunca cambia el estado real del registro).
const amarilloPendiente = Color(0xFFF2B705); // pendiente de menos de 24 h
const rojoPendiente = Color(0xFFE53935);     // pendiente de 24 h o más
const rojoIntenso = Color(0xFF9F0F0F);       // observado
const kHorasAlerta = 24;

Color colorEstado(EstadoQC e) => switch (e) {
      EstadoQC.pendiente => amarilloPendiente,
      EstadoQC.liberado => verdeComesa,
      EstadoQC.observado => rojoIntenso,
      EstadoQC.otro => Colors.blueGrey,
    };

/// Color según estado y antigüedad: pendiente < 24 h amarillo, ≥ 24 h rojo; observado rojo intenso; liberado verde.
/// Se recalcula en cada redibujo (las listas se redibujan cada minuto), así el cambio a las 24 h es automático.
/// v1.8.4 · Variante LEGIBLE de un color de estado para usarlo como TEXTO o icono: en tema claro oscurece los tonos
/// claros (amarillo, verde) y en tema oscuro aclara los muy oscuros (rojo intenso). El color de la barra no cambia.
Color tonoLegible(BuildContext context, Color c) {
  final hsl = HSLColor.fromColor(c);
  if (Theme.of(context).brightness == Brightness.light) {
    return c.computeLuminance() > 0.25 ? hsl.withLightness((hsl.lightness * .55).clamp(0.0, 1.0)).toColor() : c;
  }
  return c.computeLuminance() < 0.12 ? hsl.withLightness(.68).toColor() : c;
}

Color colorSemaforo(EstadoQC e, Duration? edad) =>
    e == EstadoQC.pendiente && edad != null && edad.inHours >= kHorasAlerta ? rojoPendiente : colorEstado(e);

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
      Categoria.excluida => Icons.block,
    };

String nombreCategoria(Categoria c) => switch (c) {
      Categoria.fundicion => 'Fundición',
      Categoria.metalmecanica => 'Metalmecánica / Maestranza',
      Categoria.sinClasificar => 'Sin clasificar',
      Categoria.excluida => 'Terceros y Almacén',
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
        Icon(iconoEstado(estado), size: 14, color: tonoLegible(context, c)),
        const SizedBox(width: 4),
        Text(texto.isEmpty ? nombreEstado(estado) : texto,
            style: TextStyle(color: tonoLegible(context, c), fontWeight: FontWeight.w700, fontSize: 12)),
      ]),
    );
  }
}


/// v1.7 · Título de una sola línea que se reduce para caber, en vez de partir una palabra
/// («Liberaciones» nunca deja una letra suelta en la segunda línea).
class TituloAjustado extends StatelessWidget {
  final String texto;
  final TextStyle? estilo;
  final TextAlign alineacion;
  const TituloAjustado(this.texto, {super.key, this.estilo, this.alineacion = TextAlign.start});
  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: alineacion == TextAlign.center ? Alignment.center : Alignment.centerLeft,
        child: Text(texto, style: estilo, maxLines: 1, softWrap: false, textAlign: alineacion),
      );
}


/// v1.7 · «OT 0662-2026 · COD 1136-152C», ambos en negrita, en una o dos líneas sin cortar palabras.
class TextoOtCod extends StatelessWidget {
  final String ot, cod;
  final double? tamano;
  const TextoOtCod({super.key, required this.ot, required this.cod, this.tamano});
  @override
  Widget build(BuildContext context) {
    final st = TextStyle(fontWeight: FontWeight.w800, fontSize: tamano);
    return Text.rich(
      TextSpan(children: [
        // Espacio no separable: «OT» y «COD» nunca quedan separados de su número.
        TextSpan(text: 'OT\u00A0${(ot.isEmpty ? '—' : ot)}', style: st),
        TextSpan(text: ' · ', style: TextStyle(fontSize: tamano)),
        TextSpan(text: 'COD\u00A0${(cod.isEmpty ? '—' : cod)}', style: st),
      ]),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}
