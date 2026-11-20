import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// Hora local de Perú (UTC-5, sin horario de verano).
DateTime ahoraPeru() => DateTime.now().toUtc().subtract(const Duration(hours: 5));

String two(int n) => n.toString().padLeft(2, '0');
String ymd(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
String dmy(DateTime d) => '${two(d.day)}/${two(d.month)}/${d.year}';

class AppState extends ChangeNotifier {
  final AppConfig config = AppConfig();
  late final ApiClient api = ApiClient(config);

  SheetData? data;
  bool loading = false;
  String? error;
  DateTime? ultimaSync;
  bool desdeCache = false;
  ThemeMode themeMode = ThemeMode.system;
  String? ultimoInspector;
  bool pushDisponible = false;
  bool pushActivo = true;

  Timer? _timer;

  Future<void> init() async {
    await config.load();
    final p = await SharedPreferences.getInstance();
    themeMode = ThemeMode.values[p.getInt('theme') ?? 0];
    ultimoInspector = p.getString('ultimo_inspector');
    pushActivo = p.getBool('push_activo') ?? true;
    final cache = p.getString('cache_data');
    if (cache != null) {
      try {
        data = SheetData.fromJson(Map<String, dynamic>.from(jsonDecode(cache) as Map));
        desdeCache = true;
      } catch (_) {/* caché corrupta: se ignora */}
    }
    notifyListeners();
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(seconds: 90), (_) => refresh(silent: true));
  }

  Future<void>? _enCurso;

  /// Sincroniza con el backend. Si ya hay una sincronización en curso, espera esa misma.
  Future<void> refresh({bool silent = false}) => _enCurso ??= _refresh(silent).whenComplete(() => _enCurso = null);

  Future<void> _refresh(bool silent) async {
    loading = true;
    if (!silent) error = null;
    notifyListeners();
    try {
      final (d, raw) = await api.getData();
      data = d;
      desdeCache = false;
      error = null;
      ultimaSync = DateTime.now();
      final p = await SharedPreferences.getInstance();
      if (raw.length < 4 * 1024 * 1024) await p.setString('cache_data', raw);
    } catch (e) {
      error = e is ApiException ? e.message : 'Sin conexión con el servidor ($e)';
    } finally {
      loading = false;
      notifyListeners();
    }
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

  Future<void> setPushActivo(bool v) async {
    pushActivo = v;
    (await SharedPreferences.getInstance()).setBool('push_activo', v);
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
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

  Filtro({
    this.ids,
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
