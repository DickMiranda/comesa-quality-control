// v1.4.0 · Diagnóstico del sistema (solo lectura) + informe para soporte.
// El informe EXCLUYE: APP_KEY, URL completa del backend, tokens, claves privadas, CLASPRC_JSON y
// cualquier otra credencial.
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../constantes.dart';
import '../main.dart';
import '../push.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets/estado_sync.dart';
import '../widgets/tiempos_arranque.dart';

/// Quita cualquier rastro de credenciales de un texto antes de mostrarlo o exportarlo.
String sinCredenciales(String s, {String? appKey}) {
  var t = s;
  if (appKey != null && appKey.isNotEmpty) t = t.replaceAll(appKey, '[APP_KEY oculta]');
  t = t.replaceAll(RegExp(r'https://script\.google\.com/macros/s/[A-Za-z0-9_\-]+'), 'https://script.google.com/macros/s/[oculto]');
  t = t.replaceAll(RegExp(r'(key|token|private_key|refresh_token|access_token|Bearer|CLASPRC_JSON)\s*[=:]\s*\S+', caseSensitive: false), r'$1=[oculto]');
  t = t.replaceAll(RegExp(r'-----BEGIN [A-Z ]+-----[\s\S]*?-----END [A-Z ]+-----'), '[clave privada oculta]');
  return t;
}

class DiagnosticoScreen extends StatefulWidget {
  const DiagnosticoScreen({super.key});
  @override
  State<DiagnosticoScreen> createState() => _DiagnosticoScreenState();
}

class _DiagnosticoScreenState extends State<DiagnosticoScreen> {
  Map<String, dynamic>? _dg;
  int? _latencia;
  String? _error, _permiso, _dispositivo;
  bool _cargando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final info = DeviceInfoPlugin();
      final a = await info.androidInfo;
      _dispositivo = '${a.manufacturer} ${a.model} · Android ${a.version.release} (SDK ${a.version.sdkInt})';
    } catch (_) {
      _dispositivo = 'no disponible';
    }
    _permiso = await Push.estadoPermiso();
    try {
      final (_, ms) = await appState.api.ping();
      _latencia = ms;
      _dg = await appState.api.getDiagnostico();
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _cargando = false);
  }

  String _informe() {
    final d = _dg ?? const {};
    final s = appState.sync;
    final b = StringBuffer()
      ..writeln('INFORME DE DIAGNÓSTICO · COMESA QUALITY CONTROL')
      ..writeln('Generado: ${dmy(ahoraPeru())} ${two(ahoraPeru().hour)}:${two(ahoraPeru().minute)} (Lima)')
      ..writeln('')
      ..writeln('[Aplicación] versión $kAppVersion · paquete pe.comesa.comesa_qc')
      ..writeln('[Dispositivo] $_dispositivo')
      ..writeln('[Espacio disponible] no disponible (Android no lo expone a la app sin permisos adicionales)')
      ..writeln('[Backend] versión ${d['version'] ?? '?'} · modo ${d['modo'] ?? '?'} · tiempo de respuesta ${_latencia ?? '?'} ms')
      ..writeln('[Google Sheets] ${d['archivo'] ?? 'sin conexión'} · hoja ${d['hoja'] ?? '?'} · filas ${d['totalFilas'] ?? '?'} · '
          'escritura habilitada ${d['escrituraHabilitada'] ?? '?'} · columnas faltantes ${(d['faltantesEscritura'] as List? ?? []).join(', ')}')
      ..writeln('[Firebase] ${Push.disponible ? 'inicializado' : 'no disponible'}${Push.ultimoError == null ? '' : ' · ${Push.ultimoError}'} · '
          'FCM configurado en backend: ${d['fcmConfigurado'] ?? '?'}')
      ..writeln('[Notificaciones] permiso $_permiso · nuevas solicitudes ${appState.pushActivo ? 'activadas' : 'desactivadas'} · '
          'recordatorios ${appState.prefs.notifRecordatorios} · alertas ${appState.prefs.notifAlertasSistema}')
      ..writeln('[Sincronización] cada 60 s con la app visible · estado ${s.estado.name} · última OK ${s.ultimaOk ?? '—'} · '
          'fallos seguidos ${s.fallos} · consultas ${s.consultas}${s.ultimoFallo == null ? '' : ' · último fallo: ${s.ultimoFallo}'}')
      ..writeln('[Cuota backend] ${jsonEncode(d['cuota'] ?? {})}')
      ..writeln('[Escaneo y cuota v1.5.0] ${jsonEncode(d['escaneo'] ?? {})}')
      ..writeln('[Respaldo] último íntegro: ${jsonEncode(d['respaldo'])}')
      ..writeln('[Errores recientes del backend]');
    for (final e in (d['erroresRecientes'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(e as Map);
      b.writeln('  ${m['fecha']} ${m['tipo']}: ${m['detalle']}');
    }
    b
      ..writeln('[Preferencias] ${appState.prefs.resumen()}')
      ..writeln('')
      ..writeln('Este informe no incluye APP_KEY, URL completa del backend, tokens ni claves privadas.');
    if (_error != null) b.writeln('[Error de consulta] $_error');
    return sinCredenciales(b.toString(), appKey: appState.config.key);
  }

  Future<void> _compartir() async {
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/Diagnostico_COMESA_QC_${ymd(ahoraPeru())}.txt');
      await f.writeAsString(_informe(), flush: true);
      await Share.shareXFiles([XFile(f.path, mimeType: 'text/plain')], subject: 'Diagnóstico COMESA QC');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo generar el informe: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _dg;
    final s = appState.sync;
    final (icono, color, texto) = descripcionEstado(appState);
    Widget fila(IconData i, String t, String v, [Color? c]) =>
        ListTile(dense: true, leading: Icon(i, color: c ?? azulMedio), title: Text(t), subtitle: Text(v));
    final errores = (d?['erroresRecientes'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Diagnóstico del sistema'),
        actions: [IconButton(onPressed: _cargando ? null : _cargar, icon: const Icon(Icons.refresh))],
        bottom: _cargando ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
        Card(
          child: Column(children: [
            fila(Icons.phone_android, 'Aplicación instalada', 'COMESA QC v$kAppVersion · $_dispositivo'),
            fila(Icons.dns, 'Backend', d == null ? (_error ?? '…') : 'v${d['version']} · tiempo de respuesta ${_latencia ?? '?'} ms'),
            fila(d?['modo'] == 'PRODUCCION' ? Icons.verified_user : Icons.science, 'Estado de producción', d == null ? '—' : 'MODO ${d['modo']}',
                d?['modo'] == 'PRODUCCION' ? verdeComesa : ambar),
            fila(Icons.table_chart, 'Conexión a Google Sheets',
                d == null ? 'sin conexión' : '${d['archivo']} · hoja ${d['hoja']} · ${d['totalFilas']} filas · escritura ${d['escrituraHabilitada'] == true ? 'habilitada' : 'BLOQUEADA'}',
                d?['escrituraHabilitada'] == true ? verdeComesa : rojo),
            fila(Icons.local_fire_department, 'Firebase', Push.disponible ? 'Inicializado · FCM en backend: ${d?['fcmConfigurado'] == true ? 'configurado' : '—'}' : 'No disponible',
                Push.disponible ? verdeComesa : rojo),
            fila(Icons.notifications, 'Notificaciones', 'Permiso: $_permiso · nuevas solicitudes ${appState.pushActivo ? 'activadas' : 'desactivadas'}'),
            fila(icono, 'Última sincronización', '$texto · fallos seguidos ${s.fallos}', color),
            fila(Icons.backup, 'Estado del respaldo', d?['respaldo'] == null ? 'sin datos' : 'Último íntegro: ${Map<String, dynamic>.from(d!['respaldo'] as Map)['fecha']}'),
            fila(Icons.sd_storage, 'Espacio disponible del dispositivo', 'No disponible: Android no lo expone a la app sin permisos adicionales.'),
            fila(Icons.timer, 'Cuota del backend hoy',
                d == null ? '—' : '${((((d['cuota'] as Map?)?['usoHoyMs'] as num?) ?? 0) / 60000).toStringAsFixed(1)} min de 70 min · disparadores: ${(d['cuota'] as Map?)?['disparadores']}'),
          ]),
        ),
        if (d?['escaneo'] is Map) _Cuota(e: Map<String, dynamic>.from(d!['escaneo'] as Map)),
        if (d?['aplicaciones'] is Map) _Versiones(a: Map<String, dynamic>.from(d!['aplicaciones'] as Map), propia: appState.api.cfg.instalacion), // v1.6
        const TiemposArranque(), // v1.5.1
        Card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const ListTile(title: Text('ERRORES RECIENTES', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
            if (s.ultimoFallo != null) fila(Icons.cloud_off, 'Este teléfono (último fallo de conexión)', s.ultimoFallo!, ambar),
            if (errores.isEmpty) const ListTile(dense: true, title: Text('Sin errores recientes registrados en el backend.')),
            for (final e in errores) fila(Icons.error_outline, '${e['fecha']} · ${e['tipo']}', sinCredenciales('${e['detalle']}'), rojo),
          ]),
        ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _cargando ? null : _compartir,
        icon: const Icon(Icons.description),
        label: const Text('Generar informe de diagnóstico'),
      ),
    );
  }
}

/// v1.5.0 · Consumo de cuota y escaneo (datos de propiedades del backend: no consulta el Excel).
class _Cuota extends StatelessWidget {
  final Map<String, dynamic> e;
  const _Cuota({required this.e});
  @override
  Widget build(BuildContext context) {
    num n(String k) => (e[k] as num?) ?? 0;
    final pct = n('pctUsado').toDouble();
    final riesgo = '${e['riesgo'] ?? '—'}';
    final colR = riesgo == 'ALTO' ? rojo : (riesgo == 'MEDIO' ? ambar : verdeComesa);
    String min(num ms) => '${(ms / 60000).toStringAsFixed(1)} min';
    String seg(dynamic ms) => ms == null ? '—' : '${((ms as num) / 1000).toStringAsFixed(2)} s';
    final h = Map<String, dynamic>.from((e['horario'] as Map?) ?? const {});
    Widget fila(String t, String v, [Color? c]) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [Expanded(child: Text(t, style: const TextStyle(fontSize: 13))), Text(v, style: TextStyle(fontWeight: FontWeight.w800, color: c))]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('CUOTA DE GOOGLE APPS SCRIPT (HOY)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: (pct / 100).clamp(0, 1).toDouble(), minHeight: 10, color: colR, borderRadius: BorderRadius.circular(5)),
          const SizedBox(height: 6),
          fila('Consumo diario', '${min(n('usoHoyMs'))} de ${min(n('presupuestoMs'))} (${pct.toStringAsFixed(1)} %)'),
          fila('Proyección al final del día', min(n('proyeccionMs'))),
          fila('Riesgo de alcanzar el límite', riesgo, colR),
          fila('Frecuencia actual de revisión', 'cada ${e['intervaloMin']} min · ${e['nivel']}'),
          fila('Tiempo promedio / máximo por revisión', '${seg(e['promedioMs'])} / ${seg(e['maximoMs'])}'),
          fila('Revisiones ejecutadas / omitidas / fallidas', '${e['ejecutadas']} / ${e['omitidas']} / ${e['fallidas']}', n('fallidas') > 0 ? rojo : null),
          fila('Rápidas · verificaciones · completas', '${e['rapidas']} · ${e['verificaciones']} · ${e['completas']}'),
          fila('Última revisión exitosa', '${e['ultimaExitosa'] ?? '—'}'),
          fila('Solicitudes nuevas detectadas hoy', '${e['nuevasDetectadas']}'),
          fila('Pendientes de notificación', '${e['pendientesAviso']}${e['diferidos'] == true ? ' (diferidas hasta las ${h['inicio']})' : ''}'),
          fila('Avisos enviados · no requeridos · fallidos', '${e['avisosEnviados']} · ${e['avisosNoRequeridos']} · ${e['avisosFallidos']}'),
          fila('Errores de Firebase hoy', '${e['fcmError']}', n('fcmError') > 0 ? rojo : null),
          fila('Horario de avisos', '${h['inicio']}–${h['fin']} · ${h['enHorario'] == true ? 'en horario' : 'próximo: ${h['proximoInicio']}'}'),
          if ('${e['alerta'] ?? ''}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [const Icon(Icons.warning_amber, color: ambar), const SizedBox(width: 8), Expanded(child: Text('${e['alerta']}'))]),
            ),
        ]),
      ),
    );
  }
}


/// v1.6 · Versiones de COMESA QC vistas por el backend (actualización coordinada). Solo lectura.
class _Versiones extends StatelessWidget {
  final Map<String, dynamic> a;
  /// ID de instalación de ESTE teléfono (para la lista de control de la actualización).
  final String propia;
  const _Versiones({required this.a, this.propia = ''});

  @override
  Widget build(BuildContext context) {
    final l = (a['instalaciones'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList()
      ..sort((x, y) => '${y['ultimaVez']}'.compareTo('${x['ultimaVez']}'));
    final antigua = '${a['ultimaSolicitudAppAntigua'] ?? ''}';
    return Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const ListTile(title: Text('VERSIONES DE LA APP EN USO', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
        ListTile(
          dense: true,
          leading: const Icon(Icons.badge_outlined),
          title: Text('Este teléfono: ${propia.length >= 8 ? propia.substring(0, 8) : '—'} · v$kAppVersion',
              style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
        for (final i in l)
          ListTile(
            dense: true,
            leading: Icon(Icons.phone_android, color: '${i['version']}'.startsWith('1.6') ? verdeComesa : ambar),
            title: Text('Instalación ${i['id']} · v${i['version']}${propia.startsWith('${i['id']}') ? '  (este teléfono)' : ''}'),
            subtitle: Text('Última vez: ${i['ultimaVez']}'),
          ),
        ListTile(
          dense: true,
          leading: Icon(Icons.history, color: antigua.isEmpty ? verdeComesa : ambar),
          title: Text(antigua.isEmpty ? 'Sin solicitudes de apps anteriores a v1.6' : 'Última solicitud de una app anterior a v1.6: $antigua'),
          subtitle: Text('Exigir verificación completa: ${a['exigirVerificacionCompleta'] ?? 'NO'}'),
        ),
      ]),
    );
  }
}
