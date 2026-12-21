// Preferencias PERSONALES de este teléfono (v1.4.0). Se guardan solo en el dispositivo.
// Ninguna preferencia cambia reglas del backend, cálculos oficiales ni configuración de producción.
import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Pantallas que se pueden elegir como inicio.
const pantallasInicio = {
  0: 'Inicio',
  1: 'Solicitudes pendientes',
  2: 'Liberaciones',
  3: 'Dashboard gerencial',
};

/// Indicadores del Dashboard que el usuario puede marcar como favoritos (no cambia su cálculo).
const indicadoresDashboard = {
  'total': 'Total de solicitudes',
  'liberadas': 'Liberadas',
  'pendientes': 'Pendientes',
  'observadas': 'Observadas',
  'pctLiberacion': '% de liberación',
  'pctObservacion': '% de observaciones',
  'pendientesAntiguas': 'Pendientes antiguas (≥ 48 h)',
  'atendidasPeriodo': 'Atendidas en el período',
  'tiempoAtencion': 'Tiempo promedio de atención',
  'diferenciasHorario': 'Diferencias de horario (declarada vs. detección)',
};

/// Períodos predefinidos del Dashboard.
const periodos = {
  'hoy': 'Hoy',
  'semana': 'Esta semana',
  'mes': 'Este mes',
  'mesAnterior': 'Mes anterior',
  'anio': 'Año actual',
  'todo': 'Todo el registro',
  'rango': 'Rango personalizado',
};

class Preferencias {
  String? inspectorActivo;
  int pantallaInicio = 1; // v1.9.0 · por omisión la app abre en LIBERACIONES PENDIENTES
  bool modalPendientes = true;
  /// v1.8.4 · Agregar «📷 Foto» en la columna U del Excel cuando se confirman las fotos de una LIBERACIÓN.
  bool enlaceExcelLiberar = true;
  double escalaTexto = 1.0;            // 1.0 · 1.15 · 1.3
  bool compacto = false;               // densidad de tarjetas
  bool animaciones = true;
  List<String> kpiFavoritos = indicadoresDashboard.keys.toList();
  String periodoPredeterminado = 'mes';
  bool notifRecordatorios = true;      // resumen de pendientes ≥ 48 h (08:00 y 14:00)
  bool notifAlertasSistema = true;     // alertas del sistema (liberación interrumpida / no conservada)
  bool avisoErroresSync = true;        // aviso visual en la app cuando no hay conexión
  Set<String> otSeguimiento = {};
  String ultimaVersionVista = '';
  /// v1.6: última selección de proceso (FUNDICIÓN, METAL MECÁNICA, TODAS, SIN CLASIFICAR).
  String procesoSeleccionado = 'todas';
  /// v1.7: áreas seleccionadas en Pendientes (y su ventana) y en Liberaciones. null = elegibles.
  Set<String>? areasPendientes;
  Set<String>? areasLiberaciones;
  /// v1.7: tema visual (ver temas.dart).
  String tema = 'comesa';

  Future<void> cargar() async {
    final p = await SharedPreferences.getInstance();
    inspectorActivo = p.getString('pref_inspector');
    pantallaInicio = p.getInt('pref_inicio') ?? 1;
    if (!pantallasInicio.containsKey(pantallaInicio)) pantallaInicio = 1;
    modalPendientes = p.getBool('pref_modal') ?? true;
    enlaceExcelLiberar = p.getBool('pref_enlace_excel_lib') ?? true;
    escalaTexto = p.getDouble('pref_escala') ?? 1.0;
    compacto = p.getBool('pref_compacto') ?? false;
    animaciones = p.getBool('pref_anim') ?? true;
    final fav = p.getStringList('pref_kpi');
    if (fav != null) kpiFavoritos = fav.where(indicadoresDashboard.containsKey).toList();
    periodoPredeterminado = p.getString('pref_periodo') ?? 'mes';
    if (!periodos.containsKey(periodoPredeterminado) || periodoPredeterminado == 'rango') periodoPredeterminado = 'mes';
    notifRecordatorios = p.getBool('pref_n_rec') ?? true;
    notifAlertasSistema = p.getBool('pref_n_alert') ?? true;
    avisoErroresSync = p.getBool('pref_aviso_sync') ?? true;
    otSeguimiento = (p.getStringList('pref_ot_seg') ?? const []).toSet();
    ultimaVersionVista = p.getString('pref_version_vista') ?? '';
    procesoSeleccionado = p.getString('pref_proceso') ?? 'todas';
    areasPendientes = p.getStringList('pref_areas_pend')?.toSet();
    areasLiberaciones = p.getStringList('pref_areas_lib')?.toSet();
    tema = p.getString('pref_tema') ?? 'comesa';
    // v1.9.0 · El «horario de detección» del teléfono se eliminó: la detección corre siempre con la app visible.
    for (final k in const ['pref_horario', 'pref_h_ini', 'pref_h_fin']) {
      if (p.containsKey(k)) unawaited(p.remove(k));
    }
  }

  Future<void> guardar() async {
    final p = await SharedPreferences.getInstance();
    if (inspectorActivo == null) {
      await p.remove('pref_inspector');
    } else {
      await p.setString('pref_inspector', inspectorActivo!);
    }
    await p.setInt('pref_inicio', pantallaInicio);
    await p.setBool('pref_modal', modalPendientes);
    await p.setBool('pref_enlace_excel_lib', enlaceExcelLiberar);
    await p.setDouble('pref_escala', escalaTexto);
    await p.setBool('pref_compacto', compacto);
    await p.setBool('pref_anim', animaciones);
    await p.setStringList('pref_kpi', kpiFavoritos);
    await p.setString('pref_periodo', periodoPredeterminado);
    await p.setBool('pref_n_rec', notifRecordatorios);
    await p.setBool('pref_n_alert', notifAlertasSistema);
    await p.setBool('pref_aviso_sync', avisoErroresSync);
    await p.setStringList('pref_ot_seg', otSeguimiento.toList());
    await p.setString('pref_version_vista', ultimaVersionVista);
    await p.setString('pref_proceso', procesoSeleccionado);
    if (areasPendientes == null) {
      await p.remove('pref_areas_pend');
    } else {
      await p.setStringList('pref_areas_pend', areasPendientes!.toList());
    }
    if (areasLiberaciones == null) {
      await p.remove('pref_areas_lib');
    } else {
      await p.setStringList('pref_areas_lib', areasLiberaciones!.toList());
    }
    await p.setString('pref_tema', tema);
  }

  /// Resumen exportable (para el informe de diagnóstico). No contiene credenciales.
  String resumen() => jsonEncode({
        'inspectorActivo': inspectorActivo ?? '(no definido)',
        'pantallaInicio': pantallasInicio[pantallaInicio],
        'resumenPendientesAlIniciar': modalPendientes,
        'enlaceExcelAlLiberar': enlaceExcelLiberar,
        'escalaTexto': escalaTexto,
        'compacto': compacto,
        'animaciones': animaciones,
        'periodoPredeterminado': periodos[periodoPredeterminado],
        'recordatorios': notifRecordatorios,
        'alertasSistema': notifAlertasSistema,
        'otEnSeguimiento': otSeguimiento.length,
        'tema': tema,
      });
}

String fmtMinutos(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// Rango [desde, hasta] (yyyy-MM-dd) de un período predefinido, en hora de Lima.
(String, String) rangoPeriodo(String periodo, DateTime hoyLima) {
  String f(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final hoy = DateTime(hoyLima.year, hoyLima.month, hoyLima.day);
  switch (periodo) {
    case 'hoy':
      return (f(hoy), f(hoy));
    case 'semana':
      return (f(hoy.subtract(Duration(days: hoy.weekday - 1))), f(hoy));
    case 'mes':
      return (f(DateTime(hoy.year, hoy.month, 1)), f(hoy));
    case 'mesAnterior':
      final ini = DateTime(hoy.year, hoy.month - 1, 1);
      return (f(ini), f(DateTime(hoy.year, hoy.month, 0)));
    case 'anio':
      return (f(DateTime(hoy.year, 1, 1)), f(hoy));
    default:
      return ('', '');
  }
}
