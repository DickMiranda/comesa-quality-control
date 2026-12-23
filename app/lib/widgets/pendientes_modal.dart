// v1.4.0 · Resumen automático de solicitudes pendientes al abrir la app.
// Solo LEE los datos ya sincronizados: abrir o cerrar la ventana no modifica ninguna solicitud.
import 'dart:async';

import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import '../screens/detalle.dart';
import '../sync.dart';
import '../theme.dart';
import 'estado_sync.dart';
import '../etiquetas_tiempo.dart';
import '../procesos.dart';
import 'filtro_areas.dart';

enum ModoResumen { cargando, sinDatos, sinPendientesConfirmado, sinPendientesNoConfirmado, conPendientes }

/// Decide qué mostrar. Regla: una falla de conexión NUNCA se interpreta como «cero pendientes».
ModoResumen modoResumen({required SheetData? data, required bool confirmadoConServidor, required bool sincronizando}) {
  if (data == null) return sincronizando ? ModoResumen.cargando : ModoResumen.sinDatos;
  final n = data.contar(EstadoQC.pendiente);
  if (n > 0) return ModoResumen.conPendientes;
  return confirmadoConServidor ? ModoResumen.sinPendientesConfirmado : ModoResumen.sinPendientesNoConfirmado;
}

/// Pendientes ordenadas de la más antigua a la más reciente (antigüedad desde lo declarado).
/// v1.7: [areas] limita a las áreas elegidas (null = todas).
List<(Solicitud, (Duration, String)?)> pendientesOrdenadas(SheetData d, DateTime ahoraUtc, {Set<String>? areas}) {
  final l = d.filas
      .where((s) => s.estado == EstadoQC.pendiente && (areas == null || areas.contains(s.area)))
      .map((s) => (s, antiguedad(d, s, ahoraUtc)))
      .toList();
  l.sort((a, b) => (b.$2?.$1 ?? Duration.zero).compareTo(a.$2?.$1 ?? Duration.zero));
  return l;
}

Color colorAntiguedad(Duration? d) {
  if (d == null) return Colors.blueGrey;
  if (d.inHours < 24) return verdeComesa;
  if (d.inHours < 72) return ambar;
  return rojo;
}

/// ¿Ya se puede abrir el resumen? v1.7: en cuanto hay datos guardados en el teléfono se abre
/// (rotulado «sin confirmar» y con indicador de actualización); sin datos, se espera al servidor.
bool listoParaResumen({required bool cargandoCache, required bool hayDatos, required bool respondio}) =>
    !cargandoCache && (hayDatos || respondio);

/// Espera (sin bloquear la interfaz) lo necesario para abrir el resumen. Máximo 60 s.
Future<void> esperarParaResumen({Duration maximo = const Duration(seconds: 60)}) async {
  bool listo() => listoParaResumen(
      cargandoCache: appState.cargandoCache,
      hayDatos: appState.data != null,
      respondio: appState.sync.ultimaOk != null || appState.sync.estado != EstadoConexion.inicial);

  if (listo()) return;
  final c = Completer<void>();
  void escuchar() {
    if (listo() && !c.isCompleted) c.complete();
  }

  appState.addListener(escuchar);
  try {
    await c.future.timeout(maximo, onTimeout: () {});
  } finally {
    appState.removeListener(escuchar);
  }
}

/// Muestra el resumen. Si no hay pendientes confirmadas por el servidor: aviso discreto (sin ventana).
Future<void> mostrarResumenPendientes(BuildContext context, {required VoidCallback onVerPendientes}) async {
  // v1.5.1: ya no hay espera fija de 8 s. La pantalla Inicio está disponible desde el primer
  // momento; aquí solo se decide CUÁNDO abrir el resumen, sin bloquear nada:
  //  · con pendientes en los datos guardados → se abre enseguida, rotulado «sin confirmar»,
  //    y se actualiza solo cuando responde el servidor;
  //  · sin datos o con cero pendientes guardadas → se espera la primera respuesta del servidor
  //    (o el primer fallo), porque un «cero» sin confirmar no se anuncia como «todo al día».
  await esperarParaResumen();
  if (!context.mounted) return;
  final modo = modoResumen(data: appState.data, confirmadoConServidor: appState.sync.ultimaOk != null, sincronizando: appState.loading);
  appState.medidor.marcarResumen();
  if (modo == ModoResumen.sinPendientesConfirmado) {
    messengerKey.currentState?.showSnackBar(const SnackBar(
      content: Row(children: [
        Icon(Icons.check_circle, color: Colors.white),
        SizedBox(width: 10),
        Expanded(child: Text('No tienes solicitudes pendientes de liberación')),
      ]),
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 3),
    ));
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => ResumenPendientesDialog(onVerPendientes: onVerPendientes),
  );
}

class ResumenPendientesDialog extends StatelessWidget {
  final VoidCallback onVerPendientes;
  const ResumenPendientesDialog({super.key, required this.onVerPendientes});

  @override
  Widget build(BuildContext context) {
    final alto = MediaQuery.of(context).size.height;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 28),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 680, maxHeight: alto * .86),
        child: ListenableBuilder(
          listenable: appState,
          builder: (context, _) {
            final d = appState.data;
            final modo = modoResumen(data: d, confirmadoConServidor: appState.sync.ultimaOk != null, sincronizando: appState.loading);
            final sel = appState.areasPendientes;
            final todas = d == null ? const <(Solicitud, (Duration, String)?)>[] : pendientesOrdenadas(d, DateTime.now().toUtc());
            final lista = todas.where((x) => sel.contains(x.$1.area)).toList();
            return Column(mainAxisSize: MainAxisSize.min, children: [
              _Cabecera(total: modo == ModoResumen.conPendientes ? lista.length : null),
              // v1.9.1: con datos del servidor en pantalla no hay nada que esperar: la confirmación va por detrás.
              if (appState.loading && appState.sync.preliminarEn == null) const LinearProgressIndicator(minHeight: 2),
              _EstadoDatos(modo: modo),
              if (modo == ModoResumen.conPendientes)
                FiltroAreasBar(
                  seleccion: sel,
                  conteo: contarPorArea(todas.map((x) => x.$1)),
                  alCambiar: appState.setAreasPendientes,
                ),
              Flexible(
                child: switch (modo) {
                  ModoResumen.cargando => const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
                  ModoResumen.sinDatos => const _Mensaje(Icons.cloud_off, 'Sin datos disponibles',
                      'No se pudo consultar el servidor y este teléfono aún no tiene datos guardados. No es posible saber cuántas solicitudes hay pendientes.'),
                  ModoResumen.sinPendientesNoConfirmado => const _Mensaje(Icons.cloud_off, 'Sin confirmar',
                      'Según los últimos datos guardados no había pendientes, pero aún no se pudo confirmar con el servidor.'),
                  ModoResumen.sinPendientesConfirmado =>
                    const _Mensaje(Icons.check_circle, 'Todo al día', 'No tienes solicitudes pendientes de liberación.'),
                  ModoResumen.conPendientes when lista.isEmpty => const _Mensaje(Icons.filter_alt_off, 'Sin pendientes en las áreas elegidas',
                      'Hay pendientes en otras áreas: cámbielas con el filtro de arriba.'),
                  ModoResumen.conPendientes => Scrollbar(
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                        itemCount: lista.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (_, i) => _Tarjeta(d: d!, s: lista[i].$1, edad: lista[i].$2),
                      ),
                    ),
                },
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), padding: const EdgeInsets.symmetric(horizontal: 8)),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const FittedBox(fit: BoxFit.scaleDown, child: Text('CERRAR', maxLines: 1, softWrap: false)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), padding: const EdgeInsets.symmetric(horizontal: 10)),
                      icon: const Icon(Icons.pending_actions),
                      label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Ver pendientes', maxLines: 1, softWrap: false)),
                      onPressed: () {
                        Navigator.of(context).pop();
                        onVerPendientes();
                      },
                    ),
                  ),
                ]),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _Cabecera extends StatelessWidget {
  final int? total;
  const _Cabecera({required this.total});
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(18, 14, 6, 14),
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [azulComesa, azulMedio])),
        child: Row(children: [
          const Icon(Icons.pending_actions, color: Colors.white, size: 30),
          const SizedBox(width: 12),
          const Expanded(
            child: TituloAjustado('Pendientes de liberación',
                estilo: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
          ),
          if (total != null) const SizedBox(width: 8),
          if (total != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: ambar, borderRadius: BorderRadius.circular(20)),
              child: Text('$total', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
            ),
          IconButton(
            tooltip: 'Cerrar',
            icon: const Icon(Icons.close, color: Colors.white),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]),
      );
}

/// Origen de los datos: en línea, o últimos datos válidos con su hora (nunca se oculta una falla).
class _EstadoDatos extends StatelessWidget {
  final ModoResumen modo;
  const _EstadoDatos({required this.modo});
  @override
  Widget build(BuildContext context) {
    final s = appState.sync;
    final enLinea = s.estado == EstadoConexion.enLinea;
    final (icono, color, texto) = descripcionEstado(appState);
    // v1.5.1: se distingue «sincronizando» de «sin conexión» y se muestra la fecha y hora de los
    // datos guardados. Nunca se presenta como actualizado algo que el servidor no confirmó.
    final String txt;
    if (s.sincronizando && s.preliminarEn != null) {
      txt = texto;
    } else if (enLinea) {
      txt = 'Datos del servidor de producción · ${texto.replaceFirst('En línea · ', '')}';
    } else if (s.ultimaOk != null) {
      txt = 'Sin conexión · última sincronización ${horaCorta(s.ultimaOk!)}';
    } else if (appState.data != null) {
      final fh = fechaHoraDatos(appState.datosConfirmadosEn);
      txt = s.estado == EstadoConexion.error
          ? 'Problema con el servidor · datos guardados, última sincronización $fh (sin confirmar)'
          : (s.sincronizando || s.estado == EstadoConexion.inicial
              ? 'Datos guardados · última sincronización $fh · sin confirmar · sincronizando…'
              : 'Sin conexión · datos guardados, última sincronización $fh (sin confirmar)');
    } else {
      txt = texto;
    }
    return Container(
      width: double.infinity,
      color: color.withOpacity(.12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(children: [
        Icon(icono, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(txt, style: const TextStyle(fontSize: 12.5))),
      ]),
    );
  }
}

class _Mensaje extends StatelessWidget {
  final IconData icono;
  final String titulo, texto;
  const _Mensaje(this.icono, this.titulo, this.texto);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icono, size: 52, color: Colors.blueGrey),
          const SizedBox(height: 10),
          Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 6),
          Text(texto, textAlign: TextAlign.center),
        ]),
      );
}

class _Tarjeta extends StatelessWidget {
  final SheetData d;
  final Solicitud s;
  final (Duration, String)? edad;
  const _Tarjeta({required this.d, required this.s, required this.edad});

  @override
  Widget build(BuildContext context) {
    final c = colorAntiguedad(edad?.$1);
    String v(String k) => d.val(s, k);
    final linea = TextStyle(fontSize: 12, color: Theme.of(context).textTheme.bodySmall?.color);
    return Material(
      color: Theme.of(context).cardTheme.color,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.withOpacity(.5))),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetalleScreen(id: s.id, fila: s.fila))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: TextoOtCod(ot: v('OT'), cod: v('CODIGO'))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: c.withOpacity(.15), borderRadius: BorderRadius.circular(20)),
                child: Text(edad == null ? 'sin fecha' : textoDuracion(edad!.$1),
                    style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 12)),
              ),
            ]),
            if (v('DESCRIPCION').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(v('DESCRIPCION'), maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            const SizedBox(height: 3),
            Text(areaPorClave(s.area).nombre, style: linea.copyWith(fontWeight: FontWeight.w600)),
            Text(textoHoraExcel(v('FECHA'), v('HORA_SOL')), style: linea),
            Text(textoHoraDetectado(s), style: linea),
            if (!s.lista) Text('Solicitud incompleta en el Excel (faltan datos de PCP).', style: linea.copyWith(color: ambar)),
          ]),
        ),
      ),
    );
  }
}

