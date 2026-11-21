import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import '../theme.dart';
import 'liberar.dart';
import '../etiquetas_tiempo.dart';

/// Campos que administra Control de Calidad (se resaltan en verde).
const camposQc = {'CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'};

class DetalleScreen extends StatelessWidget {
  final String? id;
  final int fila;
  const DetalleScreen({super.key, required this.id, required this.fila});

  Solicitud? _buscar(SheetData d) {
    for (final s in d.filas) {
      if (id != null ? s.id == id : s.fila == fila) return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final d = appState.data;
        final s = d == null ? null : _buscar(d);
        if (d == null || s == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Detalle')),
            body: const Center(child: Text('La solicitud ya no está en el Excel. Actualice la lista.')),
          );
        }
        final bloqueo = !d.escrituraHabilitada
            ? 'Escritura bloqueada: columnas no reconocidas (${d.faltantesEscritura.join(', ')}).'
            : (s.id == null || !s.lista)
                ? 'Solicitud incompleta (falta OT, código o cantidad). Espere a que PCP la complete.'
                : null;
        return Scaffold(
          appBar: AppBar(title: Text('OT ${d.val(s, 'OT')}'), actions: [_Seguimiento(ot: d.val(s, 'OT'))]),
          body: ListView(padding: const EdgeInsets.only(bottom: 110), children: [
            Container(
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: azulComesa, borderRadius: BorderRadius.circular(16)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(iconoCategoria(s.categoria), color: Colors.white),
                  const SizedBox(width: 8),
                  Text(nombreCategoria(s.categoria), style: const TextStyle(color: Colors.white70)),
                  const Spacer(),
                  EstadoChip(s.estado, d.val(s, 'ESTADO')),
                ]),
                const SizedBox(height: 10),
                Text(d.val(s, 'CODIGO'), style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(d.val(s, 'DESCRIPCION'), style: const TextStyle(color: Colors.white, fontSize: 15)),
                const SizedBox(height: 12),
                Row(children: [
                  _big('Solicitada', d.val(s, 'CANT')),
                  _big('Liberada', d.val(s, 'CANT_LIB')),
                  _big('Observada', d.val(s, 'CANT_OBS')),
                ]),
              ]),
            ),
            // v1.6: resumen de tiempos al inicio; la trazabilidad completa va al final.
            _ResumenTiempos(d: d, s: s),
            if (bloqueo != null)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: rojo.withOpacity(.12), borderRadius: BorderRadius.circular(10)),
                child: Row(children: [const Icon(Icons.block, color: rojo), const SizedBox(width: 8), Expanded(child: Text(bloqueo))]),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('TODOS LOS CAMPOS DEL EXCEL · FILA ${s.fila}',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 1, color: Theme.of(context).colorScheme.primary)),
            ),
            Card(
              child: Column(children: [
                for (final c in d.columnas)
                  if (c.indice < s.v.length)
                    Container(
                      color: camposQc.contains(c.campo) ? verdeComesa.withOpacity(.08) : null,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(
                          width: 140,
                          child: Row(children: [
                            if (camposQc.contains(c.campo)) const Icon(Icons.verified_user, size: 14, color: verdeComesa),
                            if (camposQc.contains(c.campo)) const SizedBox(width: 4),
                            Flexible(child: Text(c.nombre, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                          ]),
                        ),
                        Expanded(child: SelectableText(s.v[c.indice].isEmpty ? '—' : s.v[c.indice])),
                      ]),
                    ),
              ]),
            ),
            _Tiempos(d: d, s: s),
            _Modificaciones(d: d, s: s),
          ]),
          floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
          floatingActionButton: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.fact_check, size: 26),
                label: const Text('REGISTRAR LIBERACIÓN'),
                onPressed: bloqueo != null
                    ? null
                    : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiberarScreen(d: d, s: s))),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _big(String label, String v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          Text(v.isEmpty ? '0' : v, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
        ]),
      );
}

/// Trazabilidad para Control de Calidad: hora escrita por PCP en el Excel (columnas A y B)
/// frente a la referencia de detección de COMESA QC. La hora real de creación NO es verificable.
class _Tiempos extends StatelessWidget {
  final SheetData d;
  final Solicitud s;
  const _Tiempos({required this.d, required this.s});

  String _fmtDetectado(String iso) => fmtMarcaLima(iso);

  @override
  Widget build(BuildContext context) {
    final fecha = d.val(s, 'FECHA'), hora = d.val(s, 'HORA_SOL');
    final excel = [fecha, hora].where((x) => x.isNotEmpty).join(' ');
    final retraso = s.lineaBase ? null : retrasoDeteccion(fecha, hora, s.detectado);
    final muted = Theme.of(context).textTheme.bodySmall;
    Widget fila(IconData i, String t, String v, {Color? c, String? nota}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 20, color: c ?? Theme.of(context).colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: muted),
                Text(v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                if (nota != null) Text(nota, style: muted),
              ]),
            ),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('TRAZABILIDAD DE TIEMPOS',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 1, color: Theme.of(context).colorScheme.primary)),
          fila(Icons.edit_calendar, 'A · Hora DECLARADA por Operaciones (columnas A y B)', excel.isEmpty ? 'Sin fecha/hora' : excel,
              nota: 'Dato escrito manualmente por PCP.'),
          fila(Icons.gpp_maybe, 'B · $kEtiquetaHoraReal', kNoVerificable,
              c: Colors.blueGrey, nota: kHoraRealMotivo),
          fila(Icons.radar, 'C · $kEtiquetaDeteccion por COMESA QC (Lima) · $kAclaracionReferencia', valorDeteccion(s),
              c: verdeComesa,
              nota: s.lineaBase ? 'Ya existía al iniciar producción (línea base): no es la hora de creación.' : 'Guardada en la base auxiliar; no cambia al volver a consultar.'),
          fila(Icons.edit_note, 'D · Modificación posterior detectada por COMESA QC', s.modificado.isEmpty ? 'Sin modificaciones detectadas' : _fmtDetectado(s.modificado),
              c: s.modificado.isEmpty ? verdeComesa : ambar,
              nota: s.modificado.isEmpty ? null : 'Evidencia: el backend vio cambiar el contenido de la fila. La marca de detección original se conserva.'),
          if (!s.lineaBase)
            fila(Icons.timer_outlined, 'Diferencia declarada → referencia de detección', textoRetraso(retraso),
                c: (retraso ?? 0) > 30 ? ambar : verdeComesa,
                nota: (retraso ?? 0) > 30 ? 'Estado: DIFERENCIA DETECTADA (declarada vs. referencia de detección). $kHoraRealNoVerificable.' : null),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: Colors.blueGrey.withOpacity(.12), borderRadius: BorderRadius.circular(8)),
            child: const Text('$kHoraRealNoVerificable · las marcas de tiempo no se pueden modificar desde la aplicación.',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
    );
  }
}

/// OT en seguimiento (preferencia local de este teléfono).
class _Seguimiento extends StatefulWidget {
  final String ot;
  const _Seguimiento({required this.ot});
  @override
  State<_Seguimiento> createState() => _SeguimientoState();
}

class _SeguimientoState extends State<_Seguimiento> {
  @override
  Widget build(BuildContext context) {
    final on = appState.prefs.otSeguimiento.contains(widget.ot);
    return IconButton(
      tooltip: on ? 'Quitar OT del seguimiento' : 'Seguir esta OT',
      icon: Icon(on ? Icons.star : Icons.star_border, color: on ? ambar : Colors.white),
      onPressed: widget.ot.isEmpty
          ? null
          : () async {
              on ? appState.prefs.otSeguimiento.remove(widget.ot) : appState.prefs.otSeguimiento.add(widget.ot);
              await appState.prefs.guardar();
              if (mounted) setState(() {});
            },
    );
  }
}


/// v1.6 · ¿PCP modificó esta solicitud? (servidor o cambios vistos por este teléfono)
bool fueModificadaPorPcp(Solicitud s) => s.modificado.trim().isNotEmpty || appState.cambiosPcp.de(s.id).isNotEmpty;

/// Aviso para el inspector cuando una solicitud PENDIENTE fue modificada por PCP.
class AvisoModificacionPcp extends StatelessWidget {
  final Solicitud s;
  final EdgeInsets margen;
  const AvisoModificacionPcp({super.key, required this.s, this.margen = const EdgeInsets.fromLTRB(12, 0, 12, 8)});

  @override
  Widget build(BuildContext context) {
    if (!fueModificadaPorPcp(s)) return const SizedBox.shrink();
    final pendiente = s.estado == EstadoQC.pendiente;
    final cuando = s.modificado.trim().isEmpty ? null : fmtMarcaLima(s.modificado);
    return Container(
      key: const ValueKey('aviso_modificacion_pcp'),
      margin: margen,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: ambar.withOpacity(.16), borderRadius: BorderRadius.circular(10), border: Border.all(color: ambar)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.edit_note, color: ambar),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'PCP MODIFICÓ ESTA SOLICITUD'
            '${cuando == null ? '' : ' · cambio detectado por COMESA QC: $cuando'}.'
            '${pendiente ? ' Los datos mostrados ya están actualizados: revíselos antes de liberar.' : ''}'
            ' $kModificacionRealNoVerificable.',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ]),
    );
  }
}

/// Resumen al inicio del detalle: hora declarada, referencia de detección y diferencia.
class _ResumenTiempos extends StatelessWidget {
  final SheetData d;
  final Solicitud s;
  const _ResumenTiempos({required this.d, required this.s});

  @override
  Widget build(BuildContext context) {
    final fecha = d.val(s, 'FECHA'), hora = d.val(s, 'HORA_SOL');
    final retraso = s.lineaBase ? null : retrasoDeteccion(fecha, hora, s.detectado);
    final muted = Theme.of(context).textTheme.bodySmall;
    Widget linea(IconData i, String t, {Color? c}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 16, color: c ?? Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(t, style: const TextStyle(fontSize: 13))),
          ]),
        );
    return Column(children: [
      AvisoModificacionPcp(s: s),
      Card(
        key: const ValueKey('resumen_tiempos'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('RESUMEN DE TIEMPOS', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 1, color: Theme.of(context).colorScheme.primary)),
            const SizedBox(height: 4),
            linea(Icons.edit_calendar, textoDeclarada(fecha, hora)),
            linea(Icons.radar, textoDeteccion(s), c: verdeComesa),
            if (!s.lineaBase)
              linea(Icons.timer_outlined, 'Diferencia declarada → referencia de detección: ${textoRetraso(retraso)}',
                  c: (retraso ?? 0) > 30 ? ambar : verdeComesa),
            linea(Icons.gpp_maybe, kHoraRealNoVerificable, c: Colors.blueGrey),
            Text('La trazabilidad completa está al final de esta pantalla.', style: muted),
          ]),
        ),
      ),
    ]);
  }
}

/// Modificaciones detectadas: servidor (hora de detección) + valores anteriores y actuales vistos
/// por este teléfono. La hora real de modificación en el Excel no es verificable.
class _Modificaciones extends StatelessWidget {
  final SheetData d;
  final Solicitud s;
  const _Modificaciones({required this.d, required this.s});

  @override
  Widget build(BuildContext context) {
    final locales = appState.cambiosPcp.de(s.id);
    final muted = Theme.of(context).textTheme.bodySmall;
    String fh(DateTime t) =>
        '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}/${t.year} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return Card(
      key: const ValueKey('modificaciones_pcp'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('MODIFICACIONES DETECTADAS',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 1, color: Theme.of(context).colorScheme.primary)),
          const SizedBox(height: 6),
          Text(kModificacionRealNoVerificable, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
          const SizedBox(height: 4),
          Text(
            s.modificado.trim().isEmpty
                ? 'Cambio detectado por COMESA QC (servidor): sin modificaciones de los datos clave.'
                : 'Último cambio detectado por COMESA QC (servidor): ${fmtMarcaLima(s.modificado)}',
            style: const TextStyle(fontSize: 13),
          ),
          Text('Datos clave vigilados por el servidor: fecha, solicitante, OT, ítem, código, descripción y cantidad.', style: muted),
          const Divider(),
          Text('VALORES ANTERIORES Y ACTUALES OBSERVADOS POR ESTE TELÉFONO',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5, color: Theme.of(context).colorScheme.primary)),
          Container(
            key: const ValueKey('aviso_alcance_cambios'),
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: Colors.blueGrey.withOpacity(.12), borderRadius: BorderRadius.circular(8)),
            child: const Text(
              'Solo muestra lo que este teléfono pudo observar entre dos sincronizaciones. '
              'NO es el historial completo de modificaciones del Excel: pudo haber otros cambios que este teléfono no vio '
              '(por ejemplo, mientras estaba apagado o sin conexión, o cambios que se revirtieron entre dos sincronizaciones). '
              'Otros teléfonos pueden mostrar registros distintos.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          if (locales.isEmpty)
            Text('Este teléfono no observó cambios de PCP en esta solicitud.', style: muted)
          else
            for (final c in locales) ...[
              Text('Observado por este teléfono al sincronizar el ${fh(c.recibidoEn)} (hora de sincronización, no de modificación)',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              Table(
                columnWidths: const {0: FlexColumnWidth(1.1), 1: FlexColumnWidth(1), 2: FlexColumnWidth(1)},
                children: [
                  const TableRow(children: [
                    Text('Campo', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    Text('Valor anterior', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    Text('Valor actual', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                  ]),
                  for (final x in c.campos)
                    TableRow(children: [
                      Text(x.nombre, style: const TextStyle(fontSize: 12)),
                      Text(x.antes.isEmpty ? '—' : x.antes, style: const TextStyle(fontSize: 12, decoration: TextDecoration.lineThrough)),
                      Text(x.despues.isEmpty ? '—' : x.despues, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ]),
                ],
              ),
              const SizedBox(height: 8),
            ],
        ]),
      ),
    );
  }
}
