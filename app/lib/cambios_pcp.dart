// v1.6 · Modificaciones de PCP en solicitudes, vistas por ESTE teléfono.
//
// Qué se registra: cuando una sincronización trae una solicitud cuyas columnas de PCP (todas
// menos las 8 de Control de Calidad) cambiaron respecto de la versión que el teléfono tenía, se
// guarda el valor anterior y el actual de cada campo. Solo lectura: nada se escribe en el Excel.
//
// Tiempos (sin confundirlos):
//  · «Recibido en este teléfono»: cuando la app recibió la versión nueva (hora de sincronización).
//  · «Cambio detectado por COMESA QC»: cuando el servidor vio el cambio (campo m del backend).
//  · Hora REAL de modificación en el Excel: NO VERIFICABLE (no hay activadores autorizados).
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Columnas que administra Control de Calidad: sus cambios NO son modificaciones de PCP.
const camposCalidad = {'CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'};

class CambioCampo {
  final String nombre;  // encabezado del Excel
  final String antes, despues;
  const CambioCampo(this.nombre, this.antes, this.despues);
  Map<String, dynamic> toJson() => {'n': nombre, 'a': antes, 'd': despues};
  factory CambioCampo.fromJson(Map<String, dynamic> j) => CambioCampo('${j['n']}', '${j['a']}', '${j['d']}');
}

class CambioPcp {
  final String id;
  final int fila;
  final String ot, codigo;
  final DateTime recibidoEn;        // hora del teléfono al sincronizar (NO es la hora de modificación)
  final String detectadoServidor;   // campo m del backend en la versión nueva ('' si no lo informó)
  final List<CambioCampo> campos;
  const CambioPcp({
    required this.id,
    required this.fila,
    required this.ot,
    required this.codigo,
    required this.recibidoEn,
    required this.detectadoServidor,
    required this.campos,
  });

  Map<String, dynamic> toJson() => {
        'id': id, 'f': fila, 'ot': ot, 'c': codigo, 'r': recibidoEn.toUtc().toIso8601String(),
        'm': detectadoServidor, 'x': campos.map((e) => e.toJson()).toList(),
      };
  factory CambioPcp.fromJson(Map<String, dynamic> j) => CambioPcp(
        id: '${j['id']}',
        fila: (j['f'] as num).toInt(),
        ot: '${j['ot']}',
        codigo: '${j['c']}',
        recibidoEn: DateTime.parse('${j['r']}').toLocal(),
        detectadoServidor: '${j['m'] ?? ''}',
        campos: [for (final e in (j['x'] as List)) CambioCampo.fromJson(Map<String, dynamic>.from(e as Map))],
      );
}

/// Compara dos versiones de los datos. Solo columnas de PCP; solo solicitudes con ID presentes en ambas.
/// Si la estructura de columnas cambió (encabezados distintos), no compara: evitaría falsos cambios.
List<CambioPcp> detectarCambiosPcp(SheetData antes, SheetData despues, DateTime ahora) {
  final mismasColumnas = antes.columnas.length == despues.columnas.length &&
      [for (var i = 0; i < antes.columnas.length; i++) antes.columnas[i].nombre == despues.columnas[i].nombre].every((x) => x);
  if (!mismasColumnas) return const [];
  final indices = [
    for (final c in despues.columnas)
      if (!camposCalidad.contains(c.campo)) c,
  ];
  final previas = {for (final s in antes.filas) if (s.id != null) s.id!: s};
  final out = <CambioPcp>[];
  for (final s in despues.filas) {
    final p = s.id == null ? null : previas[s.id];
    if (p == null) continue;
    final campos = <CambioCampo>[];
    for (final c in indices) {
      final a = c.indice < p.v.length ? p.v[c.indice].trim() : '';
      final b = c.indice < s.v.length ? s.v[c.indice].trim() : '';
      if (a != b) campos.add(CambioCampo(c.nombre.replaceAll(RegExp(r'\s+'), ' ').trim(), a, b));
    }
    if (campos.isNotEmpty) {
      out.add(CambioPcp(
        id: s.id!, fila: s.fila, ot: despues.val(s, 'OT'), codigo: despues.val(s, 'CODIGO'),
        recibidoEn: ahora, detectadoServidor: s.modificado, campos: campos,
      ));
    }
  }
  return out;
}

/// Registro local (archivo de la app): últimos 300 cambios, como máximo 60 días.
class RegistroCambiosPcp {
  RegistroCambiosPcp({Future<Directory> Function()? directorio}) : _dir = directorio ?? getApplicationSupportDirectory;
  final Future<Directory> Function() _dir;
  static const maximo = 300;
  static const dias = 60;
  final List<CambioPcp> _lista = [];

  List<CambioPcp> de(String? id) => id == null ? const [] : _lista.where((c) => c.id == id).toList();
  int get total => _lista.length;

  Future<File> _archivo() async => File('${(await _dir()).path}/cambios_pcp_v1.json');

  Future<void> cargar() async {
    try {
      final f = await _archivo();
      if (!await f.exists()) return;
      final l = jsonDecode(await f.readAsString()) as List;
      _lista
        ..clear()
        ..addAll(l.map((e) => CambioPcp.fromJson(Map<String, dynamic>.from(e as Map))));
    } catch (_) {/* registro opcional: si está dañado se empieza de nuevo */}
  }

  Future<void> agregar(List<CambioPcp> nuevos, {DateTime? ahora}) async {
    if (nuevos.isEmpty) return;
    final limite = (ahora ?? DateTime.now()).subtract(const Duration(days: dias));
    _lista
      ..insertAll(0, nuevos)
      ..removeWhere((c) => c.recibidoEn.isBefore(limite));
    if (_lista.length > maximo) _lista.removeRange(maximo, _lista.length);
    try {
      final f = await _archivo();
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(_lista.map((e) => e.toJson()).toList()), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }
}


/// Diferencias entre la versión con la que se abrió el formulario y la versión actual de la MISMA
/// solicitud. [calidad] = false → solo columnas de PCP; true → solo las 8 columnas de Calidad.
/// Las columnas se emparejan por NOMBRE de encabezado (si PCP movió una columna, se sigue comparando bien).
List<CambioCampo> cambiosEnFila(SheetData dAntes, Solicitud antes, SheetData dAhora, Solicitud ahora, {bool calidad = false}) {
  final out = <CambioCampo>[];
  for (final c in dAhora.columnas) {
    if (camposCalidad.contains(c.campo) != calidad) continue;
    final ia = dAntes.columnas.indexWhere((x) => x.nombre == c.nombre);
    final a = ia < 0 ? '(columna nueva)' : (dAntes.columnas[ia].indice < antes.v.length ? antes.v[dAntes.columnas[ia].indice].trim() : '');
    final b = c.indice < ahora.v.length ? ahora.v[c.indice].trim() : '';
    if (a != b) out.add(CambioCampo(c.nombre.replaceAll(RegExp(r'\s+'), ' ').trim(), a, b));
  }
  if (!calidad) {
    // Una columna de PCP que desapareció también es un cambio.
    for (final c in dAntes.columnas) {
      if (camposCalidad.contains(c.campo)) continue;
      if (!dAhora.columnas.any((x) => x.nombre == c.nombre)) {
        out.add(CambioCampo(c.nombre.replaceAll(RegExp(r'\s+'), ' ').trim(), c.indice < antes.v.length ? antes.v[c.indice].trim() : '', '(columna eliminada)'));
      }
    }
  }
  return out;
}


/// v1.6 · Etapa 2: valores de PCP que el inspector verificó (encabezado → texto mostrado) y su orden.
/// El backend los compara, texto exacto, dentro del bloqueo y justo antes de escribir.
/// Mismo criterio de nombres que el backend: espacios unificados; duplicados con « #2», « #3»…
(Map<String, String>, List<String>) mapaPcp(SheetData d, Solicitud s) {
  final m = <String, String>{}, orden = <String>[];
  for (final c in d.columnas) {
    if (camposCalidad.contains(c.campo)) continue;
    final n = c.nombre.replaceAll(RegExp(r'\s+'), ' ').trim();
    var clave = n, k = 2;
    while (m.containsKey(clave)) {
      clave = '$n #${k++}';
    }
    m[clave] = c.indice < s.v.length ? s.v[c.indice].trim() : '';
    orden.add(clave);
  }
  return (m, orden);
}
