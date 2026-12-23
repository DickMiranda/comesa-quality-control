import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'arranque.dart';
import 'cache_local.dart';
import 'cambios_pcp.dart';
import 'compat_backend.dart';
import 'models.dart';
import 'prefs.dart';
import 'procesos.dart';
import 'sync.dart';

/// Hora local de Perú (UTC-5, sin horario de verano).
DateTime ahoraPeru() => DateTime.now().toUtc().subtract(const Duration(hours: 5));

String two(int n) => n.toString().padLeft(2, '0');
String ymd(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
String dmy(DateTime d) => '${two(d.day)}/${two(d.month)}/${d.year}';

class AppState extends ChangeNotifier {
  AppState({CacheLocal? cache, RegistroCambiosPcp? cambios})
      : cacheLocal = cache ?? CacheLocal(),
        cambiosPcp = cambios ?? RegistroCambiosPcp();

  /// v1.6: modificaciones de PCP vistas por este teléfono (valores anteriores y actuales).
  final RegistroCambiosPcp cambiosPcp;

  final AppConfig config = AppConfig();
  late final ApiClient api = ApiClient(config);

  /// v1.5.1: caché de datos en un archivo propio (antes, dentro de SharedPreferences).
  final CacheLocal cacheLocal;

  /// v1.5.1: medición del arranque en este celular (se ve en Diagnóstico).
  final MedidorArranque medidor = MedidorArranque();

  /// v1.5.1: avisa SOLO los cambios de apariencia (tema, tamaño de texto, densidad, animaciones).
  /// La aplicación completa ya no se redibuja con cada sincronización.
  final ValueNotifier<int> apariencia = ValueNotifier(0);

  /// Motor de sincronización: 60 s solo con la app visible, espera progresiva sin Internet,
  /// consultas incrementales y nunca dos consultas simultáneas.
  late final SyncEngine sync = SyncEngine(
    consultar: (b) => api.getCambios(b, hashes: _hashesSiConviene(b)),
    consultarFresco: (b) => api.getCambios(b, fresco: true, hashes: _hashesSiConviene(b)),
    consultarRapido: (b) => api.getCambios(b, rapido: true, hashes: _hashesSiConviene(b)),
    alAplicar: _alAplicar,
    cancelar: api.cancelarSincronizacion,
    alCambiar: notifyListeners,
    listo: () => _cacheLista.future,
    alTerminar: (ok, {completo = false, critico = false}) {
      unawaited(medidor.marcarSincronizacion(ok: ok, completo: completo, critico: critico));
      if (ok) alSyncOk?.call();
    },
  );

  /// v1.9.0 · Se llama tras cada sincronización correcta (p. ej. para enviar liberaciones que esperaban red).
  void Function()? alSyncOk;

  /// v1.9.0 · Huellas de las filas que el teléfono ya tiene, SOLO cuando es probable que el servidor haya perdido su
  /// instantánea (primera consulta de la sesión o más de 5 h sin confirmar). Así se evita descargar las ~3 300 filas.
  Map<String, String>? _hashesSiConviene(String? base) {
    if (base == null || base.isEmpty) return null;
    final u = sync.ultimaOk;
    if (u != null && DateTime.now().difference(u) < const Duration(hours: 5)) return null;
    final filas = sync.raw?['filas'];
    if (filas is! List || filas.isEmpty) return null;
    final m = <String, String>{};
    for (final f in filas) {
      if (f is! Map) return null;
      final h = f['h'];
      if (h == null) return null; // caché de un backend anterior: sin huellas completas → respuesta completa
      m['${f['k'] ?? f['id'] ?? 'f${f['fila']}'}'] = '$h';
    }
    return m;
  }

  /// v1.9.0 · Filas confirmadas por el servidor tras una liberación (clave → fila y hora de confirmación).
  /// Una consulta que EMPEZÓ antes de la confirmación puede traer la versión anterior de esa fila: se sobrepone
  /// la fila confirmada. Una consulta que empezó después ya trae la verdad y la entrada se descarta.
  final Map<String, (Map<String, dynamic>, DateTime)> _confirmadas = {};
  Future<void> _serie = Future.value();

  Future<T> _enSerie<T>(Future<T> Function() f) {
    final c = Completer<T>();
    _serie = _serie.then((_) async {
      try {
        c.complete(await f());
      } catch (e, st) {
        c.completeError(e, st);
      }
    });
    return c.future;
  }

  static String claveFila(Map f) => '${f['k'] ?? f['id'] ?? 'f${f['fila']}'}';

  /// v1.9.0 · Aplica de inmediato la fila que devolvió el servidor al confirmar una liberación.
  Future<void> aplicarFilaConfirmada(Map<String, dynamic> fila, DateTime confirmada) => _enSerie(() async {
        final raw = sync.raw;
        if (raw == null) return;
        final k = claveFila(fila);
        _confirmadas[k] = (fila, confirmada);
        final filas = List<dynamic>.of(raw['filas'] as List? ?? const []);
        final i = filas.indexWhere((x) => x is Map && claveFila(x) == k);
        if (i < 0) return;
        filas[i] = fila;
        final nuevo = Map<String, dynamic>.from(raw)..['filas'] = filas;
        sync.raw = nuevo;
        await _aplicarInterno(nuevo, true);
        notifyListeners();
      });

  /// Preferencias personales de este teléfono (v1.4.0).
  final Preferencias prefs = Preferencias();

  SheetData? data;
  bool desdeCache = false;
  ThemeMode themeMode = ThemeMode.system;
  String? ultimoInspector;
  bool pushDisponible = false;
  bool pushActivo = true;

  /// v1.5.1: true mientras se lee la caché local (después de mostrar la primera pantalla).
  bool cargandoCache = true;
  final Completer<void> _cacheLista = Completer<void>();
  Future<void> get cacheLista => _cacheLista.future;
  bool _cargaIniciada = false;

  /// v1.5.1: última vez que el servidor confirmó los datos guardados (de una sesión anterior).
  DateTime? datosConfirmadosEn;
  DateTime? _confirmacionGuardada;

  /// Compatibilidad con las pantallas existentes.
  bool get loading => sync.sincronizando;
  String? get error => sync.errorCritico;          // solo problemas que requieren intervención
  DateTime? get ultimaSync => sync.ultimaOk;
  EstadoConexion get estadoConexion => sync.estado;

  /// v1.5.1: hay datos en pantalla pero el servidor aún no los confirmó en esta sesión.
  bool get datosSinConfirmar => data != null && sync.ultimaOk == null;

  /// v1.5.1: hora de los datos mostrados (confirmación de esta sesión o la última guardada).
  DateTime? get horaDatos => sync.ultimaOk ?? datosConfirmadosEn;

  /// Paso 1 (ANTES de la primera pantalla): solo preferencias pequeñas.
  /// La caché de datos ya no se lee aquí (ver [cargarDatosLocales]).
  Future<void> init() async {
    await config.load();
    await prefs.cargar();
    final p = await SharedPreferences.getInstance();
    themeMode = ThemeMode.values[p.getInt('theme') ?? 0];
    ultimoInspector = p.getString('ultimo_inspector');
    pushActivo = p.getBool('push_activo') ?? true;
    datosConfirmadosEn = DateTime.tryParse(p.getString(claveConfirmado) ?? '')?.toLocal();
  }

  /// Paso 2 (DESPUÉS de la primera pantalla): migra la caché antigua si hace falta, la lee y
  /// procesa en un isolate, y recién entonces inicia la sincronización (incremental si hay caché).
  Future<void> cargarDatosLocales() async {
    if (_cargaIniciada) return; // idempotente: primera pantalla o respaldo de 3 s, lo que ocurra antes
    _cargaIniciada = true;
    try {
      final p = await SharedPreferences.getInstance();
      await cacheLocal.migrarSiHaceFalta(p);
      await cambiosPcp.cargar();
      final c = await cacheLocal.leer();
      if (c != null && data == null) {
        data = c.data;
        sync.raw = c.raw;              // la primera consulta ya puede ser incremental
        desdeCache = true;
      }
    } catch (_) {
      /* sin caché: se descargan los datos completos */
    } finally {
      cargandoCache = false;
      medidor.marcarCache(hayDatos: data != null);
      if (!_cacheLista.isCompleted) _cacheLista.complete();
      notifyListeners();
      sync.iniciar();
    }
  }

  /// Sincroniza ahora (botón, deslizar, notificación, tras una liberación). Sin consultas duplicadas.
  Future<void> refresh({bool silent = false}) => sync.sincronizar();

  /// v1.6: true SOLO si una consulta que empezó después de llamar terminó bien (datos frescos).
  /// Si había una consulta en curso iniciada antes, se espera y se hace otra.
  Future<bool> obtenerDatosFrescos({Duration limite = const Duration(seconds: 50)}) async {
    final t0 = sync.reloj();
    bool fresco() => sync.estado == EstadoConexion.enLinea && sync.inicioUltimaOk != null && !sync.inicioUltimaOk!.isBefore(t0);
    try {
      // v1.8.4 · Lectura REAL del Excel (sin la respuesta compartida de 45 s): antes, si otro teléfono había consultado
      // hace poco, la verificación podía ver la versión anterior de una solicitud recién corregida por PCP.
      await sync.sincronizar(fresco: true).timeout(limite);
      if (!fresco()) await sync.sincronizar(fresco: true).timeout(limite);
    } catch (_) {
      return false;
    }
    return fresco();
  }

  /// Primer plano (true) / segundo plano (false): en segundo plano no se consulta el backend.
  void setVisible(bool v) {
    if (v && !sync.visible) medidor.marcarReanudacion();
    sync.setVisible(v);
  }

  Future<void> _alAplicar(Map<String, dynamic> raw, bool filasCambiaron) => _enSerie(() async {
        if (_confirmadas.isNotEmpty) {
          final inicio = sync.inicioEnCurso;
          _confirmadas.removeWhere((_, v) => inicio != null && !inicio.isBefore(v.$2)); // ya reconciliadas
          final filas = raw['filas'];
          if (_confirmadas.isNotEmpty && filas is List) {
            for (var i = 0; i < filas.length; i++) {
              final f = filas[i];
              if (f is! Map) continue;
              final c = _confirmadas[claveFila(f)];
              if (c != null && f['h'] != c.$1['h']) {
                filas[i] = c.$1;
                filasCambiaron = true;
              }
            }
          }
        }
        await _aplicarInterno(raw, filasCambiaron);
      });

  Future<void> _aplicarInterno(Map<String, dynamic> raw, bool filasCambiaron) async {
    // v1.9.1 · La versión del backend se guarda siempre (la tarea de Android decide con ella si puede reintentar sola).
    unawaited(guardarVersionBackend('${raw['backend'] ?? raw['version'] ?? ''}'));
    if (filasCambiaron || data == null) {
      // v1.5.1: las 2 764 solicitudes se construyen fuera del hilo de la interfaz.
      final nueva = await construirDatos(raw);
      // v1.6: valores anteriores y actuales de columnas de PCP que cambiaron (solo lectura).
      final previo = data;
      if (previo != null) {
        try {
          unawaited(cambiosPcp.agregar(detectarCambiosPcp(previo, nueva, DateTime.now())));
        } catch (_) {/* nunca impide aplicar los datos */}
      }
      data = nueva;
      unawaited(cacheLocal.guardar(raw));
      if (!sync.aplicandoPreliminar) _guardarConfirmacion(forzar: true);
    } else {
      data!.liberacionesHoy = ((raw['resumen'] as Map?)?['liberacionesHoy'] as num?)?.toInt() ?? data!.liberacionesHoy;
      if (!sync.aplicandoPreliminar) _guardarConfirmacion();
    }
    desdeCache = false;
  }

  /// Guarda la hora de confirmación como máximo cada 5 min (o siempre que cambian los datos).
  /// Criterio conservador: la hora guardada nunca es más reciente que la confirmación real.
  void _guardarConfirmacion({bool forzar = false}) {
    final ahora = DateTime.now();
    final prev = _confirmacionGuardada;
    if (!forzar && prev != null && ahora.difference(prev).inMinutes < 5) return;
    _confirmacionGuardada = ahora;
    unawaited(SharedPreferences.getInstance()
        .then((p) => p.setString(claveConfirmado, ahora.toUtc().toIso8601String()))
        .catchError((_) => false));
  }

  /// v1.9.0 · Redibuja las listas (p. ej. cuando cambia el estado de una liberación en envío).
  void refrescarVista() => notifyListeners();

  Future<void> setTheme(ThemeMode m) async {
    themeMode = m;
    (await SharedPreferences.getInstance()).setInt('theme', m.index);
    apariencia.value++;
    notifyListeners();
  }

  Future<void> setUltimoInspector(String n) async {
    ultimoInspector = n;
    (await SharedPreferences.getInstance()).setString('ultimo_inspector', n);
  }

  /// Guarda preferencias y redibuja (tema, tamaño de texto, densidad…).
  Future<void> guardarPrefs() async {
    await prefs.guardar();
    apariencia.value++;
    notifyListeners();
  }

  /// v1.7: áreas elegidas en Pendientes / Liberaciones (se recuerdan en el teléfono).
  Set<String> get areasPendientes => prefs.areasPendientes ?? Set.of(areasElegibles);
  Set<String> get areasLiberaciones => prefs.areasLiberaciones ?? Set.of(areasElegibles);
  Future<void> setAreasPendientes(Set<String> s) async {
    prefs.areasPendientes = s;
    notifyListeners();
    try {
      await prefs.guardar();
    } catch (_) {}
  }

  Future<void> setAreasLiberaciones(Set<String> s) async {
    prefs.areasLiberaciones = s;
    notifyListeners();
    try {
      await prefs.guardar();
    } catch (_) {}
  }

  /// v1.6: proceso elegido en Inicio / Pendientes (se recuerda en el teléfono).
  SeleccionProceso get proceso => seleccionDesdeTexto(prefs.procesoSeleccionado);
  Future<void> setProceso(SeleccionProceso s) async {
    if (prefs.procesoSeleccionado == s.name) return;
    prefs.procesoSeleccionado = s.name;
    notifyListeners();
    try {
      (await SharedPreferences.getInstance()).setString('pref_proceso', s.name);
    } catch (_) {}
  }

  Future<void> setPushActivo(bool v) async {
    pushActivo = v;
    (await SharedPreferences.getInstance()).setBool('push_activo', v);
    notifyListeners();
  }

  @override
  void dispose() {
    sync.detener();
    apariencia.dispose();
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
  /// v1.7: áreas visibles (null = sin filtro de área).
  Set<String>? areas;

  Filtro({
    this.ids,
    this.ots,
    this.areas,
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
      if (areas != null && !areas!.contains(s.area)) return false;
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
