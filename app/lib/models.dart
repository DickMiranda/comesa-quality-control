// Modelos del visor inteligente: todo se construye a partir de los encabezados
// que entrega el backend; no hay posiciones de columna fijas en la app.
import 'procesos.dart';

enum EstadoQC { pendiente, liberado, observado, otro }

/// Sector por catálogo EXACTO de la columna PROCESO (ver procesos.dart).
/// v1.7: [excluida] = Terceros y Almacén (fuera del filtro predeterminado de Calidad).
enum Categoria { fundicion, metalmecanica, sinClasificar, excluida }

/// Normaliza texto: mayúsculas, sin tildes, solo letras/números y espacios.
String normalizar(String? s) {
  const map = {
    'Á': 'A', 'É': 'E', 'Í': 'I', 'Ó': 'O', 'Ú': 'U', 'Ü': 'U', 'Ñ': 'N',
    'á': 'A', 'é': 'E', 'í': 'I', 'ó': 'O', 'ú': 'U', 'ü': 'U', 'ñ': 'N',
  };
  final b = StringBuffer();
  for (final ch in (s ?? '').split('')) {
    b.write(map[ch] ?? ch);
  }
  return b
      .toString()
      .toUpperCase()
      .replaceAll(RegExp(r'[^A-Z0-9]+'), ' ')
      .trim();
}

/// Convierte texto numérico en número; null si no es numérico. v1.7: formatos regionales.
///  · «1,922.00» / «1.922,50»: el ÚLTIMO separador es el decimal y el otro es de miles.
///  · Solo coma: «1,922» o «12,345,678» (grupos de 3) = miles; «1,5» / «0,25» = decimal.
///  · Solo punto: siempre decimal («1.922» = 1,922 unidades de peso, como lo muestra el Excel).
double? parseNum(String? s) {
  var t = (s ?? '').trim().replaceAll(RegExp(r'[\s\u00A0]'), '');
  if (t.isEmpty) return null;
  final coma = t.lastIndexOf(','), punto = t.lastIndexOf('.');
  if (coma >= 0 && punto >= 0) {
    t = coma > punto ? t.replaceAll('.', '').replaceAll(',', '.') : t.replaceAll(',', '');
  } else if (coma >= 0) {
    t = RegExp(r'^-?\d{1,3}(,\d{3})+$').hasMatch(t) ? t.replaceAll(',', '') : t.replaceAll(',', '.');
  }
  if (!RegExp(r'^-?\d+(\.\d+)?$').hasMatch(t)) return null;
  return double.tryParse(t);
}

String fmtNum(double n) =>
    n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(2);

class ColumnInfo {
  final int indice;
  final String nombre;
  final String? campo;
  ColumnInfo(this.indice, this.nombre, this.campo);
  factory ColumnInfo.fromJson(Map<String, dynamic> j) => ColumnInfo(
      (j['indice'] as num).toInt(), '${j['nombre']}', j['campo'] as String?);
}

class SheetConfig {
  final List<String> inspectores;
  final String estadoLiberado;
  final String estadoObservado;
  final List<String> estadosPendientes;
  final List<String> palabrasFundicion;
  final List<String> palabrasMetalmecanica;
  /// v1.5.0 · Horario de avisos ordinarios (lo define el administrador en CONFIG; solo lectura en la app).
  final HorarioNotif horario;

  SheetConfig({
    required this.inspectores,
    required this.estadoLiberado,
    required this.estadoObservado,
    required this.estadosPendientes,
    required this.palabrasFundicion,
    required this.palabrasMetalmecanica,
    this.horario = const HorarioNotif(),
  });

  static List<String> _list(dynamic v) =>
      (v as List? ?? const []).map((e) => '$e').toList();

  factory SheetConfig.fromJson(Map<String, dynamic> j) => SheetConfig(
        inspectores: _list(j['inspectores']),
        estadoLiberado: '${j['estadoLiberado'] ?? 'Liberado'}',
        estadoObservado: '${j['estadoObservado'] ?? 'Observado'}',
        estadosPendientes: _list(j['estadosPendientes']),
        palabrasFundicion: _list(j['palabrasFundicion']),
        palabrasMetalmecanica: _list(j['palabrasMetalmecanica']),
        horario: HorarioNotif.fromJson(j['horarioNotificaciones']),
      );
}

class HorarioNotif {
  final String inicio, fin, zona, advertencia;
  final bool informado;   // false si el backend es anterior a v1.5.0
  const HorarioNotif({this.inicio = '07:00', this.fin = '18:00', this.zona = 'America/Lima', this.advertencia = '', this.informado = false});
  factory HorarioNotif.fromJson(dynamic j) {
    if (j is! Map) return const HorarioNotif();
    return HorarioNotif(
      inicio: '${j['inicio'] ?? '07:00'}',
      fin: '${j['fin'] ?? '18:00'}',
      zona: '${j['zona'] ?? 'America/Lima'}',
      advertencia: '${j['advertencia'] ?? ''}',
      informado: true,
    );
  }
  static int _min(String s) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s);
    return m == null ? -1 : int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
  }

  /// ¿Se envían avisos ordinarios en este momento? [lima] = hora local de Lima.
  bool enHorario(DateTime lima) {
    final m = lima.hour * 60 + lima.minute;
    return m >= _min(inicio) && m < _min(fin);
  }

  /// Próximo inicio del horario (hora de Lima).
  DateTime proximoInicio(DateTime lima) {
    final i = _min(inicio);
    final hoy = DateTime(lima.year, lima.month, lima.day, i ~/ 60, i % 60);
    return lima.hour * 60 + lima.minute < i ? hoy : hoy.add(const Duration(days: 1));
  }
}

class Solicitud {
  final String? id;
  final int fila;
  final String huella;
  final bool lista;
  final bool nuevo;
  final List<String> v;
  /// Fecha-hora (Lima, 'yyyy-MM-dd HH:mm:ss') en que el sistema detectó la solicitud por primera vez.
  final String detectado;
  /// true si la solicitud ya existía cuando se estableció la línea base de producción.
  final bool lineaBase;
  /// Última modificación del contenido detectada por el backend (Lima). Vacío si no hubo.
  final String modificado;
  late final EstadoQC estado;
  late final Categoria categoria;
  /// v1.7: clave del área (ver procesos.dart · areas).
  late final String area;
  /// v1.5.1: se calcula la primera vez que se busca (no al cargar las 2 764 filas).
  late final String textoBusqueda = normalizar(v.join(' '));

  Solicitud({
    required this.id,
    required this.fila,
    required this.huella,
    required this.lista,
    required this.nuevo,
    required this.v,
    this.detectado = '',
    this.lineaBase = false,
    this.modificado = '',
  });
}

/// Minutos entre la fecha/hora escrita por PCP (columnas A y B) y la detección del sistema.
/// null si la hora del Excel no se puede interpretar. Ambas horas son de Lima.
int? retrasoDeteccion(String fechaExcel, String horaExcel, String detectado) {
  final f = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})(?:[/\-.](\d{2,4}))?').firstMatch(fechaExcel.trim());
  final h = RegExp(r'^(\d{1,2})[:.](\d{2})').firstMatch(horaExcel.trim());
  final d = RegExp(r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})').firstMatch(detectado.trim());
  if (f == null || h == null || d == null) return null;
  final det = DateTime.utc(int.parse(d.group(1)!), int.parse(d.group(2)!), int.parse(d.group(3)!),
      int.parse(d.group(4)!), int.parse(d.group(5)!));
  var anio = f.group(3) != null ? int.parse(f.group(3)!) : det.year;
  if (anio < 100) anio += 2000;
  var ex = DateTime.utc(anio, int.parse(f.group(2)!), int.parse(f.group(1)!), int.parse(h.group(1)!), int.parse(h.group(2)!));
  if (f.group(3) == null && ex.difference(det).inDays > 30) {
    ex = DateTime.utc(anio - 1, ex.month, ex.day, ex.hour, ex.minute);
  }
  return det.difference(ex).inMinutes;
}

String textoRetraso(int? min) {
  if (min == null) return 'No calculable (hora del Excel no registrada)';
  if (min < 0) return 'La hora del Excel es posterior a la detección (${-min} min)';
  if (min < 60) return '$min min';
  return '${min ~/ 60} h ${min % 60} min';
}

class SheetData {
  final String version;
  final String modo;
  final String serverTime;
  final String hojaNombre;
  final List<ColumnInfo> columnas;
  final Map<String, int> campos;
  final List<String> advertencias;
  final bool escrituraHabilitada;
  final List<String> faltantesEscritura;
  final SheetConfig config;
  int liberacionesHoy;
  final String? datosVersion;
  final List<Solicitud> filas;

  SheetData._({
    required this.version,
    required this.modo,
    required this.serverTime,
    required this.hojaNombre,
    required this.columnas,
    required this.campos,
    required this.advertencias,
    required this.escrituraHabilitada,
    required this.faltantesEscritura,
    required this.config,
    required this.liberacionesHoy,
    required this.filas,
    this.datosVersion,
  });

  factory SheetData.fromJson(Map<String, dynamic> j) {
    final campos = <String, int>{};
    (j['campos'] as Map? ?? {}).forEach((k, v) => campos['$k'] = (v as num).toInt());
    final cols = (j['columnas'] as List? ?? [])
        .map((e) => ColumnInfo.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final cfg = SheetConfig.fromJson(
        Map<String, dynamic>.from(j['config'] as Map? ?? const {}));
    final hoja = Map<String, dynamic>.from(j['hoja'] as Map? ?? const {});
    final data = SheetData._(
      version: '${j['backend'] ?? j['version'] ?? ''}',
      modo: '${j['modo'] ?? ''}',
      serverTime: '${j['serverTime'] ?? ''}',
      hojaNombre: '${hoja['nombre'] ?? ''}',
      columnas: cols,
      campos: campos,
      advertencias: SheetConfig._list(j['advertencias']),
      escrituraHabilitada: j['escrituraHabilitada'] == true,
      faltantesEscritura: SheetConfig._list(j['faltantesEscritura']),
      config: cfg,
      liberacionesHoy:
          ((j['resumen'] as Map?)?['liberacionesHoy'] as num?)?.toInt() ?? 0,
      datosVersion: j['datosVersion'] as String?,
      filas: (j['filas'] as List? ?? []).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return Solicitud(
          id: m['id'] as String?,
          fila: (m['fila'] as num).toInt(),
          huella: '${m['huella'] ?? ''}',
          lista: m['lista'] == true,
          nuevo: m['nuevo'] == true,
          v: (m['v'] as List).map((x) => '${x ?? ''}').toList(),
          detectado: '${m['d'] ?? ''}',
          lineaBase: m['b'] == true,
          modificado: '${m['m'] ?? ''}',
        );
      }).toList(),
    );
    for (final s in data.filas) {
      s.estado = data._estadoDe(s);
      final a = areaDeProceso(data.val(s, 'PROCESO'));
      s.categoria = a.sector;
      s.area = a.clave;
    }
    return data;
  }

  /// Valor de un campo lógico (OT, CODIGO, ...). Vacío si la columna no existe.
  String val(Solicitud s, String campo) {
    final i = campos[campo];
    if (i == null || i >= s.v.length) return '';
    return s.v[i].trim();
  }

  // v1.5.1: estados de la configuración normalizados una sola vez (antes, una vez por fila).
  late final Set<String> _pendientesNorm = config.estadosPendientes.map(normalizar).toSet();
  late final String _observadoNorm = normalizar(config.estadoObservado);
  late final String _liberadoNorm = normalizar(config.estadoLiberado);

  EstadoQC _estadoDe(Solicitud s) {
    final e = normalizar(val(s, 'ESTADO'));
    if (_pendientesNorm.contains(e)) {
      return EstadoQC.pendiente;
    }
    if (e == _observadoNorm) return EstadoQC.observado;
    if (e == _liberadoNorm) return EstadoQC.liberado;
    return EstadoQC.otro;
  }

  int contar(EstadoQC e) => filas.where((s) => s.estado == e).length;
  int get nuevas => filas.where((s) => s.nuevo).length;
}

class HistItem {
  final Map<String, String> m;
  HistItem(this.m);
  String operator [](String k) => m[k] ?? '';
  factory HistItem.fromJson(Map<String, dynamic> j) =>
      HistItem(j.map((k, v) => MapEntry(k, '${v ?? ''}')));
}

/// Resultado de un registro de liberación.
class LiberacionResult {
  final bool ok;
  final String code;
  final String message;
  final List<String> escritos;
  final List<String> omitidos;
  final String estado;
  /// v1.6: true si el backend escribió la liberación aunque devuelva una alerta
  /// (MODIFICADA_DURANTE_ESCRITURA o ALERTA_INTEGRIDAD).
  final bool escrita;
  /// v1.6 · ID único de la operación en el backend (bitácora HISTORIAL).
  final String idOperacion;
  /// v1.6 · Escritura interrumpida: celdas de Calidad que quedaron escritas y las que no.
  final List<String> celdasEscritas;
  final List<String> celdasNoEscritas;
  /// v1.6 · Operaciones interrumpidas sin resolver de esta solicitud (OPERACION_INTERRUMPIDA_PENDIENTE).
  final List<OperacionPendiente> pendientes;
  /// v1.9.0 · Fila actualizada tal como la entrega la sincronización (se aplica sin esperar otra consulta).
  final Map<String, dynamic>? filaApp;
  /// v1.9.0 · El servidor ya tenía registrada esta operación (mismo ID): no se escribió otra vez.
  final bool duplicado;
  LiberacionResult(this.ok, this.code, this.message, this.escritos, this.omitidos, this.estado,
      {this.escrita = false,
      this.idOperacion = '',
      this.celdasEscritas = const [],
      this.celdasNoEscritas = const [],
      this.pendientes = const [],
      this.filaApp,
      this.duplicado = false});

  factory LiberacionResult.fromJson(Map<String, dynamic> j) {
    List<String> l(dynamic v) => (v as List? ?? []).map((e) => '$e').toList();
    return LiberacionResult(j['ok'] == true, '${j['code'] ?? ''}', '${j['message'] ?? ''}', l(j['escritos']), l(j['omitidos']),
        '${j['estado'] ?? ''}',
        escrita: j['ok'] == true || j['escrita'] == true || j['code'] == 'ALERTA_INTEGRIDAD',
        idOperacion: '${j['idOperacion'] ?? ''}',
        celdasEscritas: l(j['celdasEscritas']),
        celdasNoEscritas: l(j['celdasNoEscritas']),
        pendientes: (j['operacionesPendientes'] as List? ?? const [])
            .map((e) => OperacionPendiente.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        filaApp: j['filaApp'] is Map ? Map<String, dynamic>.from(j['filaApp'] as Map) : null,
        duplicado: j['duplicado'] == true);
  }
}

/// v1.6 · Liberación anterior que quedó interrumpida (Google Sheets falló durante la escritura).
class OperacionPendiente {
  final String idOperacion;
  final String resultado;
  final String registradoEn;
  final String inspector;
  final String detalle;
  const OperacionPendiente(this.idOperacion, this.resultado, this.registradoEn, this.inspector, this.detalle);
  factory OperacionPendiente.fromJson(Map<String, dynamic> j) => OperacionPendiente('${j['idOperacion'] ?? ''}',
      '${j['resultado'] ?? ''}', '${j['registradoEn'] ?? ''}', '${j['inspector'] ?? ''}', '${j['detalle'] ?? ''}');
  String get idCorto => idOperacion.length > 8 ? idOperacion.substring(0, 8) : idOperacion;
}

/// Nombre legible de un campo de Calidad para los avisos al inspector.
String nombreCampoCalidad(String c) => switch (c) {
      'CANT_LIB' => 'Cantidad liberada',
      'CANT_OBS' => 'Cantidad observada',
      'PESO_LIB' => 'Peso liberado',
      'ESTADO' => 'Estado',
      'FECHA_LIB' => 'Fecha liberado',
      'HORA_LIB' => 'Hora liberada',
      'LIB_POR' => 'Liberado por',
      'OBS' => 'Observación',
      _ => c,
    };


/// Instante (UTC) de una fecha dd/mm[/aaaa] y hora H:MM de Lima. Sin año → [anioRef].
/// Devuelve (instante, horaValida). null si la fecha no se puede interpretar.
(DateTime, bool)? instanteDeclarado(String fecha, String hora, int anioRef) {
  // v1.5.0: fecha estricta (mismo criterio que el backend): vacía o inválida → null, nunca se estima.
  final f = fechaTexto(fecha, anioRef);
  if (f == null) return null;
  final h = RegExp(r'^(\d{1,2})[:.](\d{2})').firstMatch(hora.trim());
  var hh = 0, mm = 0;
  var ok = false;
  if (h != null && int.parse(h.group(1)!) < 24 && int.parse(h.group(2)!) < 60) {
    hh = int.parse(h.group(1)!);
    mm = int.parse(h.group(2)!);
    ok = true;
  }
  return (DateTime.utc(f.year, f.month, f.day, hh + 5, mm), ok);
}

/// Instante (UTC) de un texto Lima 'yyyy-MM-dd HH:mm[:ss]'.
DateTime? instanteLima(String s) {
  final d = RegExp(r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})').firstMatch(s.trim());
  if (d == null) return null;
  return DateTime.utc(int.parse(d.group(1)!), int.parse(d.group(2)!), int.parse(d.group(3)!),
      int.parse(d.group(4)!) + 5, int.parse(d.group(5)!));
}

/// "3 d 4 h", "5 h 20 min", "12 min".
String textoDuracion(Duration d) {
  if (d.isNegative) return 'hora declarada futura';
  final m = d.inMinutes;
  if (m < 60) return '$m min';
  if (m < 24 * 60) return '${m ~/ 60} h ${m % 60} min';
  return '${m ~/ 1440} d ${(m % 1440) ~/ 60} h';
}

/// Antigüedad oficial de una solicitud: desde fecha/hora DECLARADAS (col. A y B); si no se
/// pueden interpretar, desde la detección del sistema. Devuelve (duración, origen) o null.
(Duration, String)? antiguedad(SheetData d, Solicitud s, DateTime ahoraUtc) {
  final anio = int.tryParse(d.hojaNombre) ?? ahoraUtc.year;
  final dec = instanteDeclarado(d.val(s, 'FECHA'), d.val(s, 'HORA_SOL'), anio);
  if (dec != null) return (ahoraUtc.difference(dec.$1), dec.$2 ? 'desde la hora declarada' : 'desde la fecha declarada (sin hora)');
  final det = instanteLima(s.detectado);
  // v1.5.1: se dice expresamente que es una referencia, no la hora de creación.
  if (det != null) return (ahoraUtc.difference(det), 'desde la referencia de detección (no es la hora real de creación)');
  return null;
}


/// v1.5.0 · Fecha DECLARADA (col. A) como fecha de calendario; null si está vacía o no se entiende
/// («Fecha no disponible»: nunca se inventa).
DateTime? fechaDeclarada(SheetData d, Solicitud s) => fechaTexto(d.val(s, 'FECHA'), int.tryParse(d.hojaNombre) ?? DateTime.now().year);

/// dd/mm[/aa|aaaa] estricto (mismo criterio que el backend). null si no es una fecha válida.
DateTime? fechaTexto(String txt, int anioRef) {
  final m = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})(?:[/\-.](\d{2,4}))?$').firstMatch(txt.trim());
  if (m == null) return null;
  var a = m.group(3) != null ? int.parse(m.group(3)!) : anioRef;
  if (a < 100) a += 2000;
  final mes = int.parse(m.group(2)!), dia = int.parse(m.group(1)!);
  final f = DateTime(a, mes, dia);
  if (f.month != mes || f.day != dia) return null;
  return f;
}
