// v1.8 · EVIDENCIAS FOTOGRÁFICAS: cola persistente de envío (el registro se guarda primero; las fotos
// viajan después, en segundo plano, con reintentos y sin duplicados).
//
//  · Cada lote = fotos de UNA operación (idOperacion devuelto por el backend al registrar) y UN tipo
//    (LIBERACION u OBSERVACION). El backend decide el grupo de Telegram por el tipo: nunca se mezclan.
//  · Idempotencia: el backend no reenvía si esa operación y ese tipo ya tienen fotos (responde «duplicado»).
//  · Errores de red o de servicio → se reintenta con espera creciente (1, 2, 4… hasta 30 min).
//  · Errores definitivos (la operación no corresponde, foto inválida…) → quedan en ERROR, visibles en la
//    galería, para reintentar o descartar a mano. Nunca se borran fotos sin confirmarse el envío.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const kMaxFotosRegistro = 5;
const kObjetivoBytesFoto = 1024 * 1024; // ~1 MB por fotografía

/// Calidades JPEG que se prueban, de mayor a menor, hasta quedar cerca de 1 MB. Se detiene en 60 para
/// no perder el detalle de superficies, rebabas o defectos (prioridad de Control de Calidad).
const kEscalaCalidad = [90, 84, 78, 72, 66, 60];

/// Siguiente calidad a probar, o null si [tamBytes] ya está dentro del objetivo (con 15 % de margen)
/// o si ya se llegó a la calidad mínima.
int? siguienteCalidad(int tamBytes, int calidad) {
  if (tamBytes <= kObjetivoBytesFoto * 1.15) return null;
  final i = kEscalaCalidad.indexOf(calidad);
  if (i < 0 || i == kEscalaCalidad.length - 1) return null;
  return kEscalaCalidad[i + 1];
}

/// ¿Los bytes son un JPEG? (FF D8 FF)
bool esJpeg(List<int> b) => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

const tipoLiberacion = 'LIBERACION', tipoObservacion = 'OBSERVACION';

class LoteEvidencia {
  final String idOperacion, idRegistro, tipo, codigo, ot;
  /// v1.8.2 · Inspector activo del teléfono que adjuntó las fotos (se informa en Telegram y en la página).
  final String subidoPor;
  final List<String> rutas;
  final DateTime creado;
  String estado; // PENDIENTE | ENVIADO | ERROR
  int intentos;
  String ultimoError;
  DateTime? proximoIntento, enviado;

  LoteEvidencia({
    required this.idOperacion,
    required this.idRegistro,
    required this.tipo,
    required this.codigo,
    required this.ot,
    required this.rutas,
    this.subidoPor = '',
    DateTime? creado,
    this.estado = 'PENDIENTE',
    this.intentos = 0,
    this.ultimoError = '',
    this.proximoIntento,
    this.enviado,
  }) : creado = creado ?? DateTime.now();

  String get id => '$idOperacion|$tipo';
  bool get pendiente => estado == 'PENDIENTE';

  Map<String, dynamic> toJson() => {
        'idOperacion': idOperacion, 'idRegistro': idRegistro, 'tipo': tipo, 'codigo': codigo, 'ot': ot, 'rutas': rutas, 'subidoPor': subidoPor,
        'creado': creado.toIso8601String(), 'estado': estado, 'intentos': intentos, 'ultimoError': ultimoError,
        'proximoIntento': proximoIntento?.toIso8601String(), 'enviado': enviado?.toIso8601String(),
      };

  factory LoteEvidencia.fromJson(Map<String, dynamic> j) => LoteEvidencia(
        idOperacion: '${j['idOperacion']}', idRegistro: '${j['idRegistro']}', tipo: '${j['tipo']}',
        codigo: '${j['codigo'] ?? ''}', ot: '${j['ot'] ?? ''}',
        rutas: (j['rutas'] as List? ?? const []).map((e) => '$e').toList(),
        subidoPor: '${j['subidoPor'] ?? ''}',
        creado: DateTime.tryParse('${j['creado']}'), estado: '${j['estado'] ?? 'PENDIENTE'}',
        intentos: (j['intentos'] as num?)?.toInt() ?? 0, ultimoError: '${j['ultimoError'] ?? ''}',
        proximoIntento: DateTime.tryParse('${j['proximoIntento']}'), enviado: DateTime.tryParse('${j['enviado']}'),
      );
}

/// Envía un lote: devuelve el JSON del backend (ok, code, message…) o lanza excepción si no hubo respuesta.
typedef SubidorEvidencias = Future<Map<String, dynamic>> Function(LoteEvidencia lote, List<String> fotosBase64);

class ColaEvidencias extends ChangeNotifier {
  final SubidorEvidencias subir;
  final Future<List<int>> Function(String ruta) leer;
  final Future<void> Function(String ruta) borrar;
  final Future<void> Function(String json) guardarEstado;
  final Future<String?> Function() cargarEstado;
  final DateTime Function() ahora;

  ColaEvidencias({
    required this.subir,
    required this.leer,
    required this.borrar,
    required this.guardarEstado,
    required this.cargarEstado,
    DateTime Function()? reloj,
  }) : ahora = reloj ?? DateTime.now;

  /// Cola real: estado en SharedPreferences, fotos en la carpeta privada de la app.
  factory ColaEvidencias.dispositivo(SubidorEvidencias subir) => ColaEvidencias(
        subir: subir,
        leer: (r) => File(r).readAsBytes(),
        borrar: (r) async {
          try {
            await File(r).delete();
          } catch (_) {/* ya no existe */}
        },
        guardarEstado: (j) async => (await SharedPreferences.getInstance()).setString(_clave, j),
        cargarEstado: () async => (await SharedPreferences.getInstance()).getString(_clave),
      );

  static const _clave = 'cola_evidencias_v1';

  /// Códigos del backend que no se resuelven reintentando (requieren revisión).
  static const codigosDefinitivos = {
    'TIPO_INVALIDO', 'ID_OPERACION_INVALIDO', 'FOTOS_INVALIDAS', 'FOTO_INVALIDA', 'FOTO_MUY_GRANDE', 'FOTO_NO_JPG',
    'OPERACION_NO_ENCONTRADA', 'OPERACION_NO_CONFIRMADA', 'REGISTRO_NO_CORRESPONDE', 'TIPO_NO_CORRESPONDE', 'CLAVE_INVALIDA',
  };

  List<LoteEvidencia> lotes = [];
  bool _cargada = false, _procesando = false;
  bool get procesando => _procesando;
  int get pendientes => lotes.where((l) => l.pendiente).length;
  int get conError => lotes.where((l) => l.estado == 'ERROR').length;
  int get fotosPendientes => lotes.where((l) => l.pendiente).fold(0, (a, l) => a + l.rutas.length);

  Future<void> cargar() async {
    if (_cargada) return;
    _cargada = true;
    try {
      final t = await cargarEstado();
      if (t != null && t.isNotEmpty) {
        lotes = (jsonDecode(t) as List).map((e) => LoteEvidencia.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      }
    } catch (_) {
      lotes = [];
    }
    // Los enviados se muestran 7 días; luego salen de la lista (las fotos ya están en Telegram).
    final limite = ahora().subtract(const Duration(days: 7));
    lotes.removeWhere((l) => l.estado == 'ENVIADO' && (l.enviado ?? l.creado).isBefore(limite));
    notifyListeners();
  }

  Future<void> _persistir() async {
    await guardarEstado(jsonEncode(lotes.map((l) => l.toJson()).toList()));
    notifyListeners();
  }

  /// Agrega un lote (si ya existe uno con la misma operación y tipo, no se duplica).
  Future<void> encolar(LoteEvidencia l) async {
    await cargar();
    if (l.rutas.isEmpty || lotes.any((x) => x.id == l.id)) return;
    lotes.add(l);
    await _persistir();
  }

  Duration esperaTrasIntento(int intentos) {
    final m = 1 << (intentos - 1).clamp(0, 5).toInt(); // 1, 2, 4, 8, 16, 32 → tope 30
    return Duration(minutes: m > 30 ? 30 : m);
  }

  /// Envía, en orden, los lotes pendientes cuyo próximo intento ya llegó. [forzar] ignora la espera.
  Future<int> procesar({bool forzar = false}) async {
    await cargar();
    if (_procesando) return 0;
    _procesando = true;
    notifyListeners();
    var enviados = 0;
    try {
      for (final l in List.of(lotes)) {
        if (!l.pendiente) continue;
        if (!forzar && l.proximoIntento != null && l.proximoIntento!.isAfter(ahora())) continue;
        Map<String, dynamic>? r;
        String error = '';
        try {
          final fotos = <String>[];
          for (final ruta in l.rutas) {
            fotos.add(base64Encode(await leer(ruta)));
          }
          r = await subir(l, fotos);
        } catch (e) {
          error = '$e';
        }
        l.intentos++;
        if (r != null && r['ok'] == true) {
          l.estado = 'ENVIADO';
          l.enviado = ahora();
          l.ultimoError = r['duplicado'] == true ? 'Ya estaba enviado (sin duplicar)' : '';
          for (final ruta in l.rutas) {
            await borrar(ruta);
          }
          enviados++;
        } else {
          final code = '${r?['code'] ?? ''}';
          l.ultimoError = r != null ? '${r['message'] ?? code}' : error;
          if (codigosDefinitivos.contains(code)) {
            l.estado = 'ERROR';
          } else {
            l.proximoIntento = ahora().add(esperaTrasIntento(l.intentos));
          }
        }
        await _persistir();
      }
    } finally {
      _procesando = false;
      notifyListeners();
    }
    return enviados;
  }

  /// Vuelve a intentar un lote (también uno en ERROR), sin esperar.
  Future<void> reintentar(String id) async {
    for (final l in lotes) {
      if (l.id == id && l.estado != 'ENVIADO') {
        l.estado = 'PENDIENTE';
        l.proximoIntento = null;
      }
    }
    await _persistir();
    await procesar(forzar: true);
  }

  /// Descarta un lote no enviado (borra sus fotos del teléfono). Solo a pedido del usuario.
  Future<void> descartar(String id) async {
    final l = lotes.where((x) => x.id == id).toList();
    for (final x in l) {
      for (final r in x.rutas) {
        await borrar(r);
      }
    }
    lotes.removeWhere((x) => x.id == id);
    await _persistir();
  }
}
