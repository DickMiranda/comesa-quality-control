// v1.6 · Verificación OBLIGATORIA antes de registrar una liberación (etapa 1, en la app).
//
// 1. Al pulsar «Guardar» se consultan datos FRESCOS del servidor (una consulta que empieza
//    después de pulsar; si no hay conexión, NO se registra).
// 2. Se compara la versión con la que se abrió el formulario con la actual:
//    · cualquier columna de PCP distinta   → bloqueo (MODIFICADA), se muestran antes/después;
//    · cualquier columna de Calidad distinta → bloqueo (CONFLICTO: otro inspector registró);
//    · la solicitud ya no está              → bloqueo (NO ENCONTRADA).
// 3. Si la confirmación tarda, se vuelve a verificar justo antes de enviar.
// 4. Si aun así el servidor rechaza (SOLICITUD_MODIFICADA, SOLICITUD_NO_ENCONTRADA, CONFLICTO,
//    IDENTIFICACION_AMBIGUA), se cierra el formulario y se vuelve al detalle actualizado.
//
// La app NO puede cerrar sola la ventana entre su última consulta y la escritura: eso lo hace el
// backend dentro de su bloqueo (etapa 2, pendiente de autorización).
import 'cambios_pcp.dart';
import 'models.dart';

enum TipoVerificacion { listo, sinConexion, modificada, noEncontrada, conflicto }

class ResultadoVerificacion {
  final TipoVerificacion tipo;
  final List<CambioCampo> cambiosPcp;
  final List<CambioCampo> cambiosCalidad;
  const ResultadoVerificacion(this.tipo, {this.cambiosPcp = const [], this.cambiosCalidad = const []});
  bool get permite => tipo == TipoVerificacion.listo;
}

/// Compara la versión abierta con la actual (puro, sin red).
ResultadoVerificacion evaluarVersion(SheetData dAbierta, Solicitud sAbierta, SheetData? dActual) {
  if (dActual == null || sAbierta.id == null) return const ResultadoVerificacion(TipoVerificacion.sinConexion);
  Solicitud? actual;
  for (final x in dActual.filas) {
    if (x.id == sAbierta.id) {
      actual = x;
      break;
    }
  }
  if (actual == null) return const ResultadoVerificacion(TipoVerificacion.noEncontrada);
  final pcp = cambiosEnFila(dAbierta, sAbierta, dActual, actual);
  final cal = cambiosEnFila(dAbierta, sAbierta, dActual, actual, calidad: true);
  // Huella del backend (7 datos clave): si cambió y por algún motivo no se vio en las columnas, igual bloquea.
  final huellaDistinta = sAbierta.huella.isNotEmpty && actual.huella.isNotEmpty && sAbierta.huella != actual.huella;
  if (pcp.isNotEmpty || huellaDistinta) {
    return ResultadoVerificacion(TipoVerificacion.modificada,
        cambiosPcp: pcp.isNotEmpty ? pcp : const [CambioCampo('Datos clave (huella del servidor)', 'versión anterior', 'versión nueva')],
        cambiosCalidad: cal);
  }
  if (cal.isNotEmpty) return ResultadoVerificacion(TipoVerificacion.conflicto, cambiosCalidad: cal);
  return const ResultadoVerificacion(TipoVerificacion.listo);
}

/// Consulta datos frescos y evalúa. [obtenerDatosFrescos] debe devolver true SOLO si una consulta
/// iniciada después de llamarla terminó correctamente.
Future<ResultadoVerificacion> verificarAntesDeLiberar({
  required SheetData dAbierta,
  required Solicitud sAbierta,
  required Future<bool> Function() obtenerDatosFrescos,
  required SheetData? Function() datosActuales,
}) async {
  bool fresco;
  try {
    fresco = await obtenerDatosFrescos();
  } catch (_) {
    fresco = false;
  }
  if (!fresco) return const ResultadoVerificacion(TipoVerificacion.sinConexion);
  return evaluarVersion(dAbierta, sAbierta, datosActuales());
}

/// Rechazos del servidor que obligan a cerrar el formulario y revisar los datos nuevos.
const codigosCerrarFormulario = {'SOLICITUD_MODIFICADA', 'SOLICITUD_NO_ENCONTRADA', 'CONFLICTO', 'IDENTIFICACION_AMBIGUA'};

enum DesenlaceLiberacion {
  bloqueadaSinConexion,
  bloqueadaModificada,
  bloqueadaNoEncontrada,
  bloqueadaConflicto,
  cancelada,
  registrada,
  /// La liberación SE ESCRIBIÓ, pero el backend detectó cambios de PCP durante la escritura.
  registradaConAlerta,
  rechazadaCerrarFormulario,
  rechazadaOtra,
  errorEnvio,
  /// v1.6 · Google Sheets falló a mitad de la escritura: quedaron algunas celdas escritas.
  interrumpida,
  /// v1.6 · Google Sheets falló antes de escribir: no se escribió nada.
  fallidaSinEscritura,
  /// v1.6 · La solicitud tiene una operación interrumpida sin resolver y el inspector no la completó.
  pendienteRecuperacion,
  /// v1.6 · El inspector completó explícitamente la operación interrumpida.
  recuperada,
}

class ResultadoFlujo {
  final DesenlaceLiberacion desenlace;
  final ResultadoVerificacion? verificacion;
  final LiberacionResult? respuesta;
  final Object? error;
  final int envios;
  const ResultadoFlujo(this.desenlace, {this.verificacion, this.respuesta, this.error, this.envios = 0});
  bool get cerrarFormulario => switch (desenlace) {
        DesenlaceLiberacion.bloqueadaModificada ||
        DesenlaceLiberacion.bloqueadaNoEncontrada ||
        DesenlaceLiberacion.bloqueadaConflicto ||
        DesenlaceLiberacion.rechazadaCerrarFormulario ||
        DesenlaceLiberacion.registradaConAlerta ||
        DesenlaceLiberacion.interrumpida ||
        DesenlaceLiberacion.recuperada =>
          true,
        _ => false,
      };
}

DesenlaceLiberacion _bloqueo(TipoVerificacion t) => switch (t) {
      TipoVerificacion.sinConexion => DesenlaceLiberacion.bloqueadaSinConexion,
      TipoVerificacion.modificada => DesenlaceLiberacion.bloqueadaModificada,
      TipoVerificacion.noEncontrada => DesenlaceLiberacion.bloqueadaNoEncontrada,
      TipoVerificacion.conflicto => DesenlaceLiberacion.bloqueadaConflicto,
      TipoVerificacion.listo => throw StateError('no es bloqueo'),
    };

/// Orquestación completa (sin interfaz: se prueba con dobles). Solo llama a [enviar] si la
/// verificación con datos frescos fue correcta, y como máximo UNA vez. Una liberación NUNCA se
/// repite automáticamente: si el servidor informa una operación interrumpida pendiente, solo se
/// envía de nuevo si el inspector la completa EXPLÍCITAMENTE ([confirmarRecuperacion]).
Future<ResultadoFlujo> flujoLiberacion({
  required Future<ResultadoVerificacion> Function() verificar,
  required Future<bool> Function() confirmar,
  required Future<LiberacionResult> Function() enviar,
  Future<bool> Function(LiberacionResult pendiente)? confirmarRecuperacion,
  Future<LiberacionResult> Function(String idOperacion)? enviarRecuperacion,
  DateTime Function()? reloj,
  Duration reverificarSi = const Duration(seconds: 20),
}) async {
  final ahora = reloj ?? DateTime.now;
  final v1 = await verificar();
  if (!v1.permite) return ResultadoFlujo(_bloqueo(v1.tipo), verificacion: v1);
  final t1 = ahora();
  if (!await confirmar()) return ResultadoFlujo(DesenlaceLiberacion.cancelada, verificacion: v1);
  var v = v1;
  if (ahora().difference(t1) > reverificarSi) {
    v = await verificar(); // la confirmación tardó: se vuelve a comprobar justo antes de enviar
    if (!v.permite) return ResultadoFlujo(_bloqueo(v.tipo), verificacion: v);
  }
  var envios = 0;
  try {
    envios = 1;
    final r = await enviar();
    if (r.code == 'OPERACION_INTERRUMPIDA_PENDIENTE') {
      if (r.pendientes.isEmpty || confirmarRecuperacion == null || enviarRecuperacion == null || !await confirmarRecuperacion(r)) {
        return ResultadoFlujo(DesenlaceLiberacion.pendienteRecuperacion, verificacion: v, respuesta: r, envios: 1);
      }
      envios = 2;
      final r2 = await enviarRecuperacion(r.pendientes.first.idOperacion);
      if (r2.ok) return ResultadoFlujo(DesenlaceLiberacion.recuperada, verificacion: v, respuesta: r2, envios: 2);
      return ResultadoFlujo(_desenlaceRespuesta(r2), verificacion: v, respuesta: r2, envios: 2);
    }
    return ResultadoFlujo(_desenlaceRespuesta(r), verificacion: v, respuesta: r, envios: 1);
  } catch (e) {
    return ResultadoFlujo(DesenlaceLiberacion.errorEnvio, verificacion: v, error: e, envios: envios);
  }
}

DesenlaceLiberacion _desenlaceRespuesta(LiberacionResult r) {
  if (r.ok) return DesenlaceLiberacion.registrada;
  if (r.code == 'ESCRITURA_PARCIAL') return DesenlaceLiberacion.interrumpida;
  if (r.code == 'ESCRITURA_FALLIDA') return DesenlaceLiberacion.fallidaSinEscritura;
  if (r.code == 'OPERACION_INTERRUMPIDA_PENDIENTE') return DesenlaceLiberacion.pendienteRecuperacion;
  if (r.escrita) return DesenlaceLiberacion.registradaConAlerta;
  return codigosCerrarFormulario.contains(r.code) ? DesenlaceLiberacion.rechazadaCerrarFormulario : DesenlaceLiberacion.rechazadaOtra;
}
