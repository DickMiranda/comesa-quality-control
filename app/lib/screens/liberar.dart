import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../api.dart' show ApiClient;
import '../cambios_pcp.dart';
import '../cola_liberaciones.dart';
import '../evidencias.dart';
import '../evidencias_segundo_plano.dart';
import '../widgets/selector_fotos.dart';
import '../verificacion_liberacion.dart';
import 'detalle.dart' show AvisoModificacionPcp;
import '../widgets/recuadro_cantidad.dart';
import '../widgets/recuadro_tiempos.dart';

import '../main.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';

/// Formulario de liberación. Las cantidades son TOTALES de la solicitud:
/// se precargan con lo ya registrado y el inspector las ajusta (liberación parcial,
/// re-inspección de piezas observadas, etc.).
class LiberarScreen extends StatefulWidget {
  final SheetData d;
  final Solicitud s;
  const LiberarScreen({super.key, required this.d, required this.s});
  @override
  State<LiberarScreen> createState() => _LiberarScreenState();
}

class _LiberarScreenState extends State<LiberarScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _lib, _obs, _nota;
  late DateTime _fecha;
  late TimeOfDay _hora;
  String? _inspector;
  bool _guardando = false;
  // v1.8 · Evidencias (JPG ya comprimidos). Se envían DESPUÉS de registrar, en segundo plano.
  final List<Uint8List> _fotosLib = [], _fotosObs = [];

  SheetData get d => widget.d;
  Solicitud get s => widget.s;
  double? get _solicitada => parseNum(d.val(s, 'CANT'));

  @override
  void initState() {
    super.initState();
    _lib = TextEditingController(text: d.val(s, 'CANT_LIB'));
    _obs = TextEditingController(text: d.val(s, 'CANT_OBS'));
    _nota = TextEditingController(text: d.val(s, 'OBS'));
    final p = ahoraPeru();
    _fecha = DateTime(p.year, p.month, p.day);
    _hora = TimeOfDay(hour: p.hour, minute: p.minute);
    final ult = appState.prefs.inspectorActivo ?? appState.ultimoInspector;   // v1.4.0: inspector activo del teléfono
    if (ult != null && d.config.inspectores.contains(ult)) _inspector = ult;
    // v1.9.0 · Si la liberación anterior de esta solicitud fue rechazada, sus fotos se recuperan en el formulario.
    // v1.9.1 · También las de una operación INTERRUMPIDA: sus fotos se conservan hasta completarla, y el formulario
    // parte de lo que el inspector registró (cantidades y NOTA), de modo que al completarla la nota OBS se escriba.
    final interr = colaLiberaciones.interrumpidaPara(s.id);
    _previa = interr ?? colaLiberaciones.rechazadaPara(s.id);
    if (interr != null) {
      _lib.text = fmtNum(interr.cantLiberada);
      _obs.text = fmtNum(interr.cantObservada);
      final nota = '${interr.cuerpo['observacion'] ?? ''}'.trim();
      if (nota.isNotEmpty) _nota.text = nota;
    }
    if (_previa != null) unawaited(_cargarFotosPrevias(_previa!));
  }

  OperacionLiberacion? _previa;

  Future<void> _cargarFotosPrevias(OperacionLiberacion p) async {
    Future<List<Uint8List>> leer(List<String> rutas) async {
      final out = <Uint8List>[];
      for (final r in rutas) {
        try {
          out.add(await File(r).readAsBytes());
        } catch (_) {}
      }
      return out;
    }

    final l = await leer(p.fotosLib), o = await leer(p.fotosObs);
    if (!mounted) return;
    setState(() {
      if (_fotosLib.isEmpty) _fotosLib.addAll(l);
      if (_fotosObs.isEmpty) _fotosObs.addAll(o);
    });
  }

  /// v1.9.0 · GUARDAR ASÍNCRONO: la operación se guarda en el teléfono con un ID propio y se envía en segundo plano.
  /// El formulario se cierra al instante; la pieza sale de Pendientes como «enviándose» y queda LIBERADA solo cuando
  /// el servidor confirma (la verificación de PCP, la concurrencia y la integridad las hace el backend dentro de su
  /// bloqueo, igual que antes). Sin red, la operación espera y se reintenta sola sin duplicar (mismo ID).
  Future<void> _guardarAsincrono(double lib, double obs) async {
    setState(() => _guardando = true);
    final t0 = DateTime.now();
    try {
      final id = uuidV4();
      final cuerpo = ApiClient.cuerpoLiberar(
        s: s,
        d: d,
        cantLiberada: lib,
        cantObservada: obs,
        fecha: ymd(_fecha),
        hora: '${two(_hora.hour)}:${two(_hora.minute)}',
        inspector: _inspector!,
        observacion: _nota.text.trim(),
      );
      // Fotos: se copian a la carpeta privada de la app con el ID de la operación (viajan tras la confirmación).
      final rutasLib = <String>[], rutasObs = <String>[];
      if (_fotosLib.isNotEmpty || _fotosObs.isNotEmpty) {
        final base = Directory('${(await getApplicationDocumentsDirectory()).path}/evidencias');
        await base.create(recursive: true);
        Future<List<String>> copiar(String tipo, List<Uint8List> fotos) => Future.wait([
              for (var i = 0; i < fotos.length; i++)
                File('${base.path}/${id}_${tipo}_${i + 1}.jpg').writeAsBytes(fotos[i], flush: true).then((f) => f.path),
            ]);
        rutasLib.addAll(await copiar(tipoLiberacion, _fotosLib));
        rutasObs.addAll(await copiar(tipoObservacion, _fotosObs));
      }
      final op = OperacionLiberacion(
        idOperacion: id,
        idRegistro: s.id!,
        huella: s.huella,
        fila: s.fila,
        cuerpo: cuerpo,
        codigo: d.val(s, 'CODIGO'),
        ot: d.val(s, 'OT'),
        descripcion: d.val(s, 'DESCRIPCION'),
        fotosLib: rutasLib,
        fotosObs: rutasObs,
        enlaceExcel: appState.prefs.enlaceExcelLiberar,
        subidoPor: appState.prefs.inspectorActivo ?? _inspector ?? '',
        creado: t0,
      );
      if (!await colaLiberaciones.encolar(op)) {
        if (mounted) {
          await _alerta('Ya hay una liberación enviándose',
              'Esta solicitud tiene una liberación en envío. Espere la confirmación del servidor antes de registrar otra.', false);
        }
        return;
      }
      unawaited(appState.setUltimoInspector(_inspector!));
      // Respaldo de Android (WorkManager) por si la app se cierra; con la app abierta envía la propia app (sin competir).
      unawaited(PlanificadorEvidencias.programar('lib-$id', retraso: const Duration(seconds: 90)));
      unawaited(colaLiberaciones.procesar(forzar: true));
      appState.refrescarVista();
      if (!mounted) return;
      final nf = rutasLib.length + rutasObs.length;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Row(children: [
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)),
          const SizedBox(width: 12),
          Expanded(
              child: Text('Liberación enviada · COD ${op.codigo} · confirmando con el servidor…${nf > 0 ? ' ($nf foto/s)' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
      ));
      // Vuelve a la lista desde la que se abrió (Pendientes o Liberaciones) para seguir trabajando.
      navKey.currentState?.popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) await _alerta('No se pudo guardar la liberación en el teléfono', '$e\n\nNo se envió nada.', false);
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  void dispose() {
    _lib.dispose();
    _obs.dispose();
    _nota.dispose();
    super.dispose();
  }

  double _n(TextEditingController c) => parseNum(c.text) ?? 0;
  DateTime _t0 = DateTime.now();

  String? _validarCant(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return null;
    final n = parseNum(t);
    if (n == null || n < 0) return 'Número inválido';
    return null;
  }

  String? _validarSuma() {
    final sol = _solicitada;
    final total = _n(_lib) + _n(_obs);
    if (total <= 0) return 'Ingrese una cantidad liberada u observada.';
    if (sol == null) return 'La cantidad solicitada no es numérica. Revise con PCP.';
    if (total > sol + 1e-9) return 'Liberada + observada (${fmtNum(total)}) supera lo solicitado (${fmtNum(sol)}).';
    return null;
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    final err = _validarSuma();
    if (err != null) {
      _alerta('Revise las cantidades', err, false);
      return;
    }
    final lib = _n(_lib), obs = _n(_obs);
    // v1.8 · Las fotos de cada tipo solo se aceptan si ese tipo tiene cantidad (nunca se mezclan los grupos).
    if (_fotosLib.isNotEmpty && lib <= 0) {
      _alerta('Revise las fotografías', 'Hay fotos de LIBERACIÓN, pero la cantidad liberada es 0. Elimínelas o indique la cantidad.', false);
      return;
    }
    if (_fotosObs.isNotEmpty && obs <= 0) {
      _alerta('Revise las fotografías', 'Hay fotos de OBSERVACIÓN, pero la cantidad observada es 0. Elimínelas o indique la cantidad.', false);
      return;
    }
    // v1.9.0 · Flujo normal: asíncrono. El flujo directo (con verificación previa y diálogos) se usa SOLO para completar
    // una operación interrumpida, que exige la decisión explícita del inspector viendo qué quedó escrito.
    final interrumpida = colaLiberaciones.interrumpidaPara(s.id);
    if (interrumpida == null) return _guardarAsincrono(lib, obs);
    setState(() => _guardando = true);
    _t0 = DateTime.now(); // v1.8.4 · medición real: desde el toque en GUARDAR
    try {
      // v1.6 · Verificación obligatoria con datos frescos ANTES de la confirmación (y de nuevo antes
      // de enviar si la confirmación tardó). Las reglas y validaciones del backend no cambian.
      Future<LiberacionResult> enviarCon(String? recupera) => appState.api.liberar(
            s: s,
            d: d,
            cantLiberada: lib,
            cantObservada: obs,
            fecha: ymd(_fecha),
            hora: '${two(_hora.hour)}:${two(_hora.minute)}',
            inspector: _inspector!,
            observacion: _nota.text.trim(),
            recuperaOperacion: recupera,
          );
      final r = await flujoLiberacion(
        verificar: () => verificarAntesDeLiberar(
          dAbierta: d,
          sAbierta: s,
          obtenerDatosFrescos: () => appState.obtenerDatosFrescos(),
          datosActuales: () => appState.data,
        ),
        // v1.8.2 · Un solo toque: GUARDAR registra directamente. Las validaciones del formulario, la verificación con
        // datos frescos del servidor y los controles del backend (duplicados, concurrencia, integridad) se mantienen.
        confirmar: () async => mounted,
        enviar: () async {
          await appState.setUltimoInspector(_inspector!);
          return enviarCon(null);
        },
        // v1.6 · Solo si el inspector decide completar la operación interrumpida, viendo qué quedó escrito.
        confirmarRecuperacion: (p) async {
          if (!mounted) return false;
          final ok = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => DialogoOperacionPendiente(
              respuesta: p,
              liberada: fmtNum(lib),
              observada: fmtNum(obs),
            ),
          );
          return ok == true;
        },
        enviarRecuperacion: (id) => enviarCon(id),
      );
      // v1.8.2 · Las fotos pasan a la cola EN CUANTO el backend confirma el registro, antes de recargar la lista
      // (la recarga completa tardaba varios segundos y retrasaba el inicio del envío).
      var nFotos = 0;
      final esc = r.respuesta;
      if (esc != null &&
          (r.desenlace == DesenlaceLiberacion.registrada ||
              r.desenlace == DesenlaceLiberacion.registradaConAlerta ||
              r.desenlace == DesenlaceLiberacion.recuperada)) {
        nFotos = await _encolarFotos(esc.idOperacion);
      }
      if (r.envios > 0) unawaited(appState.sync.sincronizar(nueva: true));
      if (r.desenlace == DesenlaceLiberacion.recuperada || r.desenlace == DesenlaceLiberacion.registrada) {
        unawaited(colaLiberaciones.descartar(interrumpida.idOperacion, borrarFotos: false, trasRecuperar: true));
      }
      if (!mounted) return;
      await _mostrarDesenlace(r, nFotos);
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  /// Muestra el resultado y, si los datos cambiaron, cierra el formulario y vuelve al detalle actualizado.
  Future<void> _mostrarDesenlace(ResultadoFlujo r, int nFotos) async {
    switch (r.desenlace) {
      case DesenlaceLiberacion.cancelada:
        return;
      case DesenlaceLiberacion.registrada:
        final x = r.respuesta!;
        // v1.8 · Confirmación BREVE (sin ventana): el registro ya está verificado y escrito en el Excel.
        if (!mounted) return;
        if (nFotos > 0) {
          avisoFotografiasEnviandose(nFotos, x.estado);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            backgroundColor: verdeComesa,
            duration: const Duration(seconds: 4),
            content: Row(children: [
              const Icon(Icons.check_circle, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Registrada: ${x.estado}${x.omitidos.isEmpty ? '' : ' (${x.omitidos.length} nota/s)'}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ),
            ]),
          ));
        }
        Navigator.of(context).pop();
      case DesenlaceLiberacion.registradaConAlerta:
        final x = r.respuesta!;
        await _alerta('Registrada con alerta: revise con PCP',
            '${x.message}\n\n(Código: ${x.code})\n\nLa liberación quedó escrita en el Excel. PCP modificó datos de esta solicitud '
                'en el mismo momento; el sistema lo registró y envió una alerta, sin revertir nada.',
            false);
        if (nFotos > 0) avisoFotografiasEnviandose(nFotos, x.estado);
        if (mounted) Navigator.of(context).pop();
      case DesenlaceLiberacion.bloqueadaSinConexion:
        await _alerta('Sin conexión: no se registró',
            'Para registrar una liberación, la app debe confirmar con el servidor que la solicitud no cambió desde que abrió '
                'este formulario. No se pudo conectar, así que no se envió nada al Excel.\n\n'
                'Cuando tenga señal, vuelva a pulsar «Guardar liberación». Lo que escribió en el formulario se conserva.',
            false);
      case DesenlaceLiberacion.bloqueadaModificada:
      case DesenlaceLiberacion.bloqueadaConflicto:
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => DialogoDatosCambiados(resultado: r.verificacion!, onVolver: () => Navigator.pop(ctx)),
        );
        if (mounted) Navigator.of(context).pop();
      case DesenlaceLiberacion.bloqueadaNoEncontrada:
        await _alerta('La solicitud ya no está en el Excel',
            'PCP eliminó o cambió esta solicitud de forma que ya no se puede identificar. No se registró nada.\n\n'
                'Vuelva a la lista y revise con PCP.',
            false);
        if (mounted) Navigator.of(context).pop();
      case DesenlaceLiberacion.rechazadaCerrarFormulario:
        final x = r.respuesta!;
        await _alerta('No se registró: los datos cambiaron',
            '${x.message}\n\n(Código: ${x.code})\n\nEl servidor detectó el cambio al momento de escribir y no modificó el Excel. '
                'Se abrirá el detalle con los datos actualizados para que los revise.',
            false);
        // v1.8.4 · Lectura REAL del Excel (sin la respuesta compartida): el detalle muestra la versión vigente y el
        // siguiente intento usa la cantidad y los datos corregidos por PCP.
        unawaited(appState.sync.sincronizar(fresco: true));
        if (mounted) Navigator.of(context).pop();
      case DesenlaceLiberacion.rechazadaOtra:
        final x = r.respuesta!;
        await _alerta('No se registró', '${x.message}\n\n(Código: ${x.code})', false);
      case DesenlaceLiberacion.interrumpida:
        final x = r.respuesta!;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => DialogoEscrituraInterrumpida(respuesta: x),
        );
        if (mounted) Navigator.of(context).pop();
      case DesenlaceLiberacion.fallidaSinEscritura:
        final x = r.respuesta!;
        await _alerta('No se registró: Google Sheets falló',
            '${x.message}\n\nNo quedó ninguna celda escrita. Revise los datos y vuelva a pulsar «Guardar liberación».', false);
      case DesenlaceLiberacion.pendienteRecuperacion:
        final x = r.respuesta!;
        await _alerta('Liberación interrumpida sin resolver',
            '${x.message}\n\nNo se escribió nada. Cuando revise la solicitud, vuelva a pulsar «Guardar liberación» y elija '
                '«Completar la operación» indicando los TOTALES correctos.',
            false);
      case DesenlaceLiberacion.recuperada:
        final x = r.respuesta!;
        await _alerta('Operación completada',
            '${x.message}\n\nLa liberación interrumpida quedó completada y enlazada a esta operación '
                '(${x.idOperacion.length > 8 ? x.idOperacion.substring(0, 8) : x.idOperacion}).',
            true);
        if (nFotos > 0) avisoFotografiasEnviandose(nFotos, x.estado);
        if (mounted) Navigator.of(context).pop();
      case DesenlaceLiberacion.errorEnvio:
        await _alerta('Error de conexión', '${r.error}\n\nNo se confirmó la escritura. Actualice y verifique antes de reintentar.', false);
    }
  }

  /// v1.8 · Guarda las fotos en la carpeta privada de la app y las pone en la cola de envío, enlazadas al ID de
  /// la operación que el backend acaba de registrar. Devuelve cuántas fotos quedaron en cola.
  Future<int> _encolarFotos(String idOperacion) async {
    if (idOperacion.isEmpty || s.id == null || (_fotosLib.isEmpty && _fotosObs.isEmpty)) return 0;
    var n = 0;
    final tConfirmado = DateTime.now();
    final msGuardado = tConfirmado.difference(_t0).inMilliseconds; // GUARDAR → registro confirmado por el backend
    try {
      final base = Directory('${(await getApplicationDocumentsDirectory()).path}/evidencias');
      await base.create(recursive: true);
      for (final (tipo, fotos) in [(tipoLiberacion, _fotosLib), (tipoObservacion, _fotosObs)]) {
        if (fotos.isEmpty) continue;
        // Las fotos ya vienen comprimidas desde el selector: solo se copian (en paralelo) a la carpeta privada.
        final rutas = await Future.wait([
          for (var i = 0; i < fotos.length; i++)
            File('${base.path}/${idOperacion}_${tipo}_${i + 1}.jpg').writeAsBytes(fotos[i], flush: true).then((f) => f.path),
        ]);
        final lote = LoteEvidencia(
            idOperacion: idOperacion, idRegistro: s.id!, tipo: tipo, codigo: d.val(s, 'CODIGO'), ot: d.val(s, 'OT'), rutas: rutas,
            // Quién adjunta: el inspector activo del teléfono (Ajustes); si no hay, el que registra en el formulario.
            subidoPor: appState.prefs.inspectorActivo ?? _inspector ?? '',
            // v1.8.4 · Interruptor de Ajustes (solo aplica a LIBERACIÓN; las observaciones llevan siempre su enlace).
            enlaceExcel: tipo == tipoLiberacion && appState.prefs.enlaceExcelLiberar,
            creado: _t0,
            msGuardado: msGuardado,
            msEncolado: DateTime.now().difference(tConfirmado).inMilliseconds); // confirmado → fotos en la cola
        await colaEvidencias.encolar(lote);
        // v1.8.2: tarea de Android que sigue aunque se minimice o cierre la app (sin otra confirmación).
        unawaited(PlanificadorEvidencias.programar(lote.id));
        n += rutas.length;
      }
      unawaited(colaEvidencias.procesar(forzar: true));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('El registro se guardó, pero las fotos no se pudieron preparar: $e')));
      }
    }
    return n;
  }

  Future<void> _alerta(String t, String m, bool ok) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: Icon(ok ? Icons.check_circle : Icons.error, color: ok ? verdeComesa : rojo, size: 48),
          title: Text(t),
          content: Text(m),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ACEPTAR'))],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final sol = _solicitada;
    final pendiente = sol == null ? null : sol - _n(_lib) - _n(_obs);
    final libN = _n(_lib), obsN = _n(_obs);
    final totalFotos = _fotosLib.length + _fotosObs.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Registrar liberación'),
        bottom: _guardando ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3)) : null,
      ),
      body: AbsorbPointer(
        absorbing: _guardando,
        child: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 16), children: [
            // v1.8.4 · Cabecera compacta: OT, código, descripción (1 línea) y recuadro con la cantidad solicitada.
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${d.val(s, 'OT')}  ${d.val(s, 'CODIGO')}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  Text(d.val(s, 'DESCRIPCION'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                ]),
              ),
              RecuadroCantidad(cantidad: d.val(s, 'CANT'), color: azulComesa),
            ]),
            // v1.6: avisos (solo visuales; la lógica de liberación no cambia).
            AvisoModificacionPcp(s: s, margen: const EdgeInsets.only(top: 6)),
            CambiosDuranteRegistro(d: d, s: s),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: TextFormField(
                  controller: _lib,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: '1. Liberada', prefixIcon: Icon(Icons.verified, color: verdeComesa)),
                  validator: _validarCant,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  controller: _obs,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: '2. Observada', prefixIcon: Icon(Icons.report_problem, color: rojo)),
                  validator: _validarCant,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ]),
            if (pendiente != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  pendiente < 0 ? 'Excede lo solicitado en ${fmtNum(-pendiente)}' : 'Pendiente por inspeccionar: ${fmtNum(pendiente)}',
                  style: TextStyle(color: pendiente < 0 ? rojo : null, fontWeight: FontWeight.w600, fontSize: 12.5),
                ),
              ),
            // v1.9.2 · Lo más frecuente en un toque. Solo llena el campo: no guarda nada.
            if (pendiente != null && pendiente > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('todo_conforme'),
                  icon: const Icon(Icons.done_all),
                  label: Text(obsN > 0 ? 'Resto conforme: ${fmtNum(libN + pendiente)}' : 'Todo conforme: ${fmtNum(libN + pendiente)}'),
                  onPressed: () => setState(() => _lib.text = fmtNum(libN + pendiente)),
                ),
              ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: _Selector(
                  icon: Icons.event,
                  label: '3. Fecha',
                  value: dmy(_fecha),
                  onTap: () async {
                    final x = await showDatePicker(
                        context: context, initialDate: _fecha, firstDate: DateTime(2024), lastDate: DateTime(2030));
                    if (x != null) setState(() => _fecha = x);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Selector(
                  icon: Icons.schedule,
                  label: '4. Hora',
                  value: '${two(_hora.hour)}:${two(_hora.minute)}',
                  onTap: () async {
                    final x = await showTimePicker(
                      context: context,
                      initialTime: _hora,
                      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: w!),
                    );
                    if (x != null) setState(() => _hora = x);
                  },
                ),
              ),
            ]),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _inspector,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '5. Liberado por', prefixIcon: Icon(Icons.badge)),
              items: d.config.inspectores.map((n) => DropdownMenuItem(value: n, child: Text(n))).toList(),
              onChanged: (v) => setState(() => _inspector = v),
              validator: (v) => v == null ? 'Seleccione el inspector' : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _nota,
              maxLines: 2,
              maxLength: 500,
              decoration: const InputDecoration(labelText: '6. Observaciones', prefixIcon: Icon(Icons.comment), alignLabelWithHint: true),
            ),
            // v1.8 · 7. Evidencias fotográficas (opcional, máximo 5 por registro). Cada grupo va a su propio
            // grupo de Telegram: liberación → Calidad Comesa 2026; observación → Evidencias de observaciones.
            if (libN > 0 || obsN > 0) ...[
              const SizedBox(height: 4),
              Text('7. Fotografías (opcional · máx. $kMaxFotosRegistro por registro)', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (libN > 0)
                SelectorFotos(
                  titulo: 'Fotos de LIBERACIÓN',
                  color: verdeComesa,
                  fotos: _fotosLib,
                  maximo: kMaxFotosRegistro - _fotosObs.length,
                  onCambio: () => setState(() {}),
                ),
              if (obsN > 0)
                SelectorFotos(
                  titulo: 'Fotos de OBSERVACIÓN',
                  color: rojo,
                  fotos: _fotosObs,
                  maximo: kMaxFotosRegistro - _fotosLib.length,
                  onCambio: () => setState(() {}),
                ),
              if (totalFotos > 0)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Se envían en segundo plano después de guardar.', style: TextStyle(fontSize: 11.5)),
                ),
            ],
            const SizedBox(height: 10),
            FilledButton.icon(
              icon: _guardando
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.save),
              label: Text(_guardando ? 'GUARDANDO…' : 'GUARDAR LIBERACIÓN'),
              onPressed: _guardando ? null : _guardar,
            ),
            // v1.8.4 · Tiempos al final del formulario, compactos (detalles ocultos).
            RecuadroTiempos(d: d, s: s),
          ]),
        ),
      ),
    );
  }
}

class _Selector extends StatelessWidget {
  final IconData icon;
  final String label, value;
  final VoidCallback onTap;
  const _Selector({required this.icon, required this.label, required this.value, required this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: InputDecorator(
          decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
          child: Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        ),
      );
}


/// v1.6 · Si PCP cambia la solicitud MIENTRAS el inspector llena el formulario, se muestra qué
/// cambió (valor con el que abrió → valor actual). El bloqueo real está en [flujoLiberacion].
class CambiosDuranteRegistro extends StatelessWidget {
  final SheetData d;
  final Solicitud s;
  const CambiosDuranteRegistro({super.key, required this.d, required this.s});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final dAhora = appState.data;
        if (dAhora == null || identical(dAhora, d) || s.id == null) return const SizedBox.shrink();
        Solicitud? actual;
        for (final x in dAhora.filas) {
          if (x.id == s.id) {
            actual = x;
            break;
          }
        }
        if (actual == null) {
          return _banner('La solicitud ya no aparece en el Excel. No registre la liberación hasta revisar con PCP.');
        }
        final cambios = cambiosEnFila(d, s, dAhora, actual);
        if (cambios.isEmpty) return const SizedBox.shrink();
        return _banner('PCP CAMBIÓ ESTA SOLICITUD MIENTRAS REGISTRABA. Vuelva al detalle para ver los datos actualizados:\n'
            '${cambios.map((c) => '· ${c.nombre}: «${c.antes.isEmpty ? '—' : c.antes}» → «${c.despues.isEmpty ? '—' : c.despues}»').join('\n')}');
      },
    );
  }

  Widget _banner(String t) => Container(
        key: const ValueKey('cambios_durante_registro'),
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: rojo.withOpacity(.12), borderRadius: BorderRadius.circular(10), border: Border.all(color: rojo)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.warning_amber, color: rojo),
          const SizedBox(width: 8),
          Expanded(child: Text(t, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
        ]),
      );
}


/// v1.6 · Bloqueo: la solicitud cambió desde que se abrió el formulario. Muestra valores anteriores
/// y actuales; la única acción es volver al detalle con los datos nuevos.
class DialogoDatosCambiados extends StatelessWidget {
  final ResultadoVerificacion resultado;
  final VoidCallback onVolver;
  const DialogoDatosCambiados({super.key, required this.resultado, required this.onVolver});

  @override
  Widget build(BuildContext context) {
    final conflicto = resultado.tipo == TipoVerificacion.conflicto;
    Widget tabla(String titulo, List<CambioCampo> l) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 10),
          Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
          const SizedBox(height: 4),
          Table(
            columnWidths: const {0: FlexColumnWidth(1.1), 1: FlexColumnWidth(1), 2: FlexColumnWidth(1)},
            border: TableBorder(horizontalInside: BorderSide(color: Theme.of(context).dividerColor.withOpacity(.4))),
            children: [
              const TableRow(children: [
                Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('Campo', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('Al abrir el formulario', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('Ahora en el Excel', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
              ]),
              for (final c in l)
                TableRow(children: [
                  Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(c.nombre, style: const TextStyle(fontSize: 12))),
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(c.antes.isEmpty ? '—' : c.antes, style: const TextStyle(fontSize: 12, decoration: TextDecoration.lineThrough))),
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(c.despues.isEmpty ? '—' : c.despues, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: rojo))),
                ]),
            ],
          ),
        ]);
    return AlertDialog(
      key: const ValueKey('dialogo_datos_cambiados'),
      icon: const Icon(Icons.block, color: rojo, size: 44),
      title: Text(conflicto ? 'OTRO REGISTRO SE ADELANTÓ: NO SE REGISTRÓ' : 'PCP CAMBIÓ LA SOLICITUD: NO SE REGISTRÓ',
          textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      content: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(
            conflicto
                ? 'Desde que abrió el formulario, se registró otra liberación u observación en esta solicitud. '
                    'Para no sobrescribirla, no se envió nada al Excel.'
                : 'Desde que abrió el formulario, PCP modificó datos de esta solicitud. Para no liberar con información '
                    'desactualizada, no se envió nada al Excel.',
            style: const TextStyle(fontSize: 13),
          ),
          if (resultado.cambiosPcp.isNotEmpty) tabla('REVISE ESTOS DATOS DE PCP', resultado.cambiosPcp),
          if (resultado.cambiosCalidad.isNotEmpty) tabla('REGISTROS DE CALIDAD QUE CAMBIARON', resultado.cambiosCalidad),
          const SizedBox(height: 10),
          const Text('Vuelva al detalle, revise los datos nuevos y abra otra vez el formulario si corresponde liberar.',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
      ),
      actions: [
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.arrow_back),
          label: const Text('VOLVER AL DETALLE CON LOS DATOS NUEVOS'),
          onPressed: onVolver,
        ),
      ],
    );
  }
}


/// v1.6 · Aviso claro al inspector cuando Google Sheets falla a mitad de la escritura.
class DialogoEscrituraInterrumpida extends StatelessWidget {
  final LiberacionResult respuesta;
  const DialogoEscrituraInterrumpida({super.key, required this.respuesta});

  @override
  Widget build(BuildContext context) {
    final x = respuesta;
    final id = x.idOperacion.length > 8 ? x.idOperacion.substring(0, 8) : x.idOperacion;
    Widget lista(String titulo, List<String> c, Color color, IconData icono) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (c.isEmpty) const Text('— ninguna —'),
            for (final f in c)
              Row(children: [Icon(icono, size: 18, color: color), const SizedBox(width: 6), Flexible(child: Text(nombreCampoCalidad(f)))]),
          ]),
        );
    return AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded, color: rojo, size: 48),
      title: const Text('Liberación INTERRUMPIDA'),
      content: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          const Text('Google Sheets falló mientras se escribía en el Excel. La liberación quedó INCOMPLETA.'),
          const SizedBox(height: 8),
          Text('Operación: $id', style: const TextStyle(fontWeight: FontWeight.bold)),
          lista('Celdas que SÍ se escribieron', x.celdasEscritas, verdeComesa, Icons.check),
          lista('Celdas que NO se escribieron', x.celdasNoEscritas, rojo, Icons.close),
          const SizedBox(height: 12),
          const Text('No se reintentó ni se revirtió nada. Los datos de PCP no se tocaron.\n\n'
              'No vuelva a registrar desde este formulario. Revise la solicitud en el detalle; al registrar de nuevo, '
              'la app le pedirá completar esta operación indicando los TOTALES correctos (no se suman).'),
        ]),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('ENTENDIDO'))],
    );
  }
}

/// v1.6 · Completar EXPLÍCITAMENTE una operación interrumpida (nunca automático).
class DialogoOperacionPendiente extends StatelessWidget {
  final LiberacionResult respuesta;
  final String liberada;
  final String observada;
  const DialogoOperacionPendiente({super.key, required this.respuesta, required this.liberada, required this.observada});

  @override
  Widget build(BuildContext context) {
    final p = respuesta.pendientes.first;
    return AlertDialog(
      icon: const Icon(Icons.history_toggle_off, color: rojo, size: 48),
      title: const Text('Operación interrumpida pendiente'),
      content: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('Una liberación anterior de esta solicitud quedó incompleta (operación ${p.idCorto}, '
              '${p.registradoEn.replaceFirst('T', ' ')}, ${p.inspector}).'),
          const SizedBox(height: 8),
          Text(p.detalle, style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 12),
          Text('Si completa la operación, se escribirán estos TOTALES (reemplazan, no se suman):\n'
              'Liberada: $liberada   Observada: $observada'),
          const SizedBox(height: 8),
          const Text('Compruebe en el detalle que estos totales son los correctos antes de continuar.'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCELAR')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('COMPLETAR LA OPERACIÓN')),
      ],
    );
  }
}

/// v1.8.4 · Aviso breve tras guardar con fotos: el registro ya está en el Excel y las fotos siguen en segundo plano
/// (WorkManager), aunque se cambie de pantalla, se minimice o se cierre la app. «IR A PENDIENTES» vuelve de inmediato.
void avisoFotografiasEnviandose(int nFotos, String estado) {
  final m = messengerKey.currentState;
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(
    key: const Key('aviso-fotos-enviandose'),
    backgroundColor: verdeComesa,
    behavior: SnackBarBehavior.floating,
    duration: const Duration(seconds: 6),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('LIBERACIÓN REGISTRADA — FOTOGRAFÍAS ENVIÁNDOSE',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: .3)),
      const SizedBox(height: 2),
      Text('Estado: $estado. $nFotos foto(s) subiendo en segundo plano; puede seguir liberando.',
          style: const TextStyle(color: Colors.white, fontSize: 12.5)),
    ]),
    action: SnackBarAction(label: 'IR A PENDIENTES', textColor: Colors.white, onPressed: irAPendientes),
  ));
}
