import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'prefs.dart';
import 'sync.dart';

/// Hora local de Perú (UTC-5, sin horario de verano).
DateTime ahoraPeru() => DateTime.now().toUtc().subtract(const Duration(hours: 5));

String two(int n) => n.toString().padLeft(2, '0');
String ymd(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
String dmy(DateTime d) => '${two(d.day)}/${two(d.month)}/${d.year}';

class AppState extends ChangeNotifier {
  final AppConfig config = AppConfig();
  late final ApiClient api = ApiClient(config);

  /// Motor de sincronización: 60 s solo con la app visible, espera progresiva sin Internet,
  /// consultas incrementales y nunca dos consultas simultáneas.
  late final SyncEngine sync = SyncEngine(
    consultar: api.getCambios,
    alAplicar: _alAplicar,
    cancelar: api.cancelarSincronizacion,
    alCambiar: notifyListeners,
  );

  /// Preferencias personales de este teléfono (v1.4.0).
  final Preferencias prefs = Preferencias();

  SheetData? data;
  bool desdeCache = false;
  ThemeMode themeMode = ThemeMode.system;
  String? ultimoInspector;
  bool pushDisponible = false;
  bool pushActivo = true;

  /// Compatibilidad con las pantallas existentes.
  bool get loading => sync.sincronizando;
  String? get error => sync.errorCritico;          // solo problemas que requieren intervención
  DateTime? get ultimaSync => sync.ultimaOk;
  EstadoConexion get estadoConexion => sync.estado;

  Future<void> init() async {
    await config.load();
    await prefs.cargar();
    final p = await SharedPreferences.getInstance();
    themeMode = ThemeMode.values[p.getInt('theme') ?? 0];
    ultimoInspector = p.getString('ultimo_inspector');
    pushActivo = p.getBool('push_activo') ?? true;
    final cache = p.getString('cache_data');
    if (cache != null) {
      try {
        final raw = Map<String, dynamic>.from(jsonDecode(cache) as Map);
        data = SheetData.fromJson(raw);
        sync.raw = raw;                // la primera consulta ya puede ser incremental
        desdeCache = true;
      } catch (_) {/* caché corrupta: se ignora */}
    }
    notifyListeners();
    sync.iniciar();
  }

  /// Sincroniza ahora (botón, deslizar, notificación, tras una liberación). Sin consultas duplicadas.
  Future<void> refresh({bool silent = false}) => sync.sincronizar();

  /// Primer plano (true) / segundo plano (false): en segundo plano no se consulta el backend.
  void setVisible(bool v) => sync.setVisible(v);

  void _alAplicar(Map<String, dynamic> raw, bool filasCambiaron) {
    desdeCache = false;
    if (filasCambiaron || data == null) {
      data = SheetData.fromJson(raw);
      unawaited(_guardarCache(raw));
    } else {
      data!.liberacionesHoy = ((raw['resumen'] as Map?)?['liberacionesHoy'] as num?)?.toInt() ?? data!.liberacionesHoy;
    }
  }

  Future<void> _guardarCache(Map<String, dynamic> raw) async {
    try {
      final txt = await compute(jsonEncode, raw);
      if (txt.length < 4 * 1024 * 1024) await (await SharedPreferences.getInstance()).setString('cache_data', txt);
    } catch (_) {/* la caché es opcional */}
  }

  Future<void> setTheme(ThemeMode m) async {
    themeMode = m;
    (await SharedPreferences.getInstance()).setInt('theme', m.index);
    notifyListeners();
  }

  Future<void> setUltimoInspector(String n) async {
    ultimoInspector = n;
    (await SharedPreferences.getInstance()).setString('ultimo_inspector', n);
  }

  /// Guarda preferencias y redibuja (tema, tamaño de texto, densidad…).
  Future<void> guardarPrefs() async {
    await prefs.guardar();
    notifyListeners();
  }

  Future<void> setPushActivo(bool v) async {
    pushActivo = v;
    (await SharedPreferences.getInstance()).setBool('push_activo', v);
    notifyListeners();
  }

  @override
  void dispose() {
    sync.detener();
    super.dispose();
  }
}

/// Filtro de la lista de solicitudes.
class Filtro {
  EstadoQC? estado;
  Categoria? categoria;
  bool soloNuevas;
  String texto;
  Map<String, String> campos;
  String orden;
  /// IDs de un aviso agrupado (lista exacta de solicitudes nuevas de ese aviso).
  Set<String>? ids;
  /// OT en seguimiento (v1.4.0).
  Set<String>? ots;

  Filtro({
    this.ids,
    this.ots,
    this.estado,
    this.categoria,
    this.soloNuevas = false,
    this.texto = '',
    Map<String, String>? campos,
    this.orden = 'fila_desc',
  }) : campos = campos ?? {};

  int get activos =>
      (estado != null ? 1 : 0) +
      (categoria != null ? 1 : 0) +
      (soloNuevas ? 1 : 0) +
      (ids != null && ids!.isNotEmpty ? 1 : 0) +
      (ots != null ? 1 : 0) +
      campos.values.where((v) => v.trim().isNotEmpty).length;

  List<Solicitud> aplicar(SheetData d) {
    final t = normalizar(texto);
    final cf = campos.entries
        .where((e) => e.value.trim().isNotEmpty)
        .map((e) => MapEntry(e.key, normalizar(e.value)))
        .toList();
    final out = d.filas.where((s) {
      if (estado != null && s.estado != estado) return false;
      if (categoria != null && s.categoria != categoria) return false;
      if (soloNuevas && !s.nuevo) return false;
      if (ids != null && ids!.isNotEmpty && !ids!.contains(s.id)) return false;
      if (ots != null && !ots!.contains(d.val(s, 'OT'))) return false;
      if (t.isNotEmpty && !t.split(' ').every(s.textoBusqueda.contains)) return false;
      for (final e in cf) {
        if (!normalizar(d.val(s, e.key)).contains(e.value)) return false;
      }
      return true;
    }).toList();
    int byFila(Solicitud a, Solicitud b) => a.fila.compareTo(b.fila);
    int byText(String c, Solicitud a, Solicitud b) =>
        normalizar(d.val(a, c)).compareTo(normalizar(d.val(b, c)));
    switch (orden) {
      case 'fila_asc':
        out.sort(byFila);
      case 'fecha_desc':
        out.sort((a, b) {
          final r = _fechaKey(d.val(b, 'FECHA')).compareTo(_fechaKey(d.val(a, 'FECHA')));
          return r != 0 ? r : byFila(b, a);
        });
      case 'ot':
        out.sort((a, b) => byText('OT', a, b));
      case 'codigo':
        out.sort((a, b) => byText('CODIGO', a, b));
      case 'cliente':
        out.sort((a, b) => byText('CLIENTE', a, b));
      case 'estado':
        out.sort((a, b) => a.estado.index.compareTo(b.estado.index));
      default:
        out.sort((a, b) => byFila(b, a));
    }
    return out;
  }

  /// "20/11/2026" o "20/11" → 20261120 para ordenar por fecha.
  static int _fechaKey(String s) {
    final m = RegExp(r'^(\d{1,2})[/-](\d{1,2})(?:[/-](\d{2,4}))?').firstMatch(s.trim());
    if (m == null) return 0;
    var y = int.tryParse(m.group(3) ?? '') ?? ahoraPeru().year;
    if (y < 100) y += 2000;
    return y * 10000 + int.parse(m.group(2)!) * 100 + int.parse(m.group(1)!);
  }
}

const ordenes = {
  'fila_desc': 'Más recientes primero',
  'fila_asc': 'Más antiguas primero',
  'fecha_desc': 'Fecha (reciente → antigua)',
  'ot': 'OT',
  'codigo': 'Código',
  'cliente': 'Cliente',
  'estado': 'Estado',
};

/// Campos filtrables (clave lógica → etiqueta).
const camposFiltro = {
  'OT': 'OT',
  'ITEM': 'Ítem',
  'CODIGO': 'Código',
  'DESCRIPCION': 'Descripción',
  'CLIENTE': 'Cliente',
  'ALEACION': 'Aleación',
  'PROCESO': 'Proceso',
  'UBICACION': 'Ubicación',
  'ESTADO': 'Estado',
  'FECHA': 'Fecha',
  'LIB_POR': 'Liberado por',
};
