// v1.9.3 · Elegir (o agregar) el inspector de este teléfono. Se pide al instalar y tras cada actualización.
import 'package:flutter/material.dart';

import '../api.dart';
import '../main.dart';
import '../theme.dart';

/// Devuelve true si se eligió un inspector. Con [obligatorio] no se cierra tocando fuera ni con «atrás»;
/// solo si aún no hay lista (sin conexión en una instalación nueva) permite continuar y se vuelve a pedir al abrir.
Future<bool> elegirInspector(BuildContext context, {bool obligatorio = false}) async =>
    await showDialog<bool>(context: context, barrierDismissible: !obligatorio, builder: (_) => ElegirInspectorDialog(obligatorio: obligatorio)) ?? false;

/// Nombre y apellido con letras; mismo criterio que el servidor.
String? validarNombreInspector(String s) {
  final n = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (n.length < 3 || n.length > 60 || !RegExp(r"^[A-Za-zÀ-ÖØ-öø-ÿ][A-Za-zÀ-ÖØ-öø-ÿ .'’-]*$").hasMatch(n)) return 'Escriba nombre y apellido, solo con letras.';
  return null;
}

class ElegirInspectorDialog extends StatefulWidget {
  final bool obligatorio;

  /// Sustituible en pruebas.
  final Future<(String, List<String>)> Function(String nombre)? agregar;
  const ElegirInspectorDialog({super.key, this.obligatorio = false, this.agregar});

  @override
  State<ElegirInspectorDialog> createState() => _ElegirInspectorDialogState();
}

class _ElegirInspectorDialogState extends State<ElegirInspectorDialog> {
  final _nombre = TextEditingController();
  bool _agregando = false, _enviando = false;
  String? _error;

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  Future<void> _elegir(String n) async {
    appState.prefs.inspectorActivo = n;
    await appState.prefs.guardar();
    appState.refrescarVista();
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _agregar() async {
    final e = validarNombreInspector(_nombre.text);
    if (e != null) {
      setState(() => _error = e);
      return;
    }
    setState(() {
      _enviando = true;
      _error = null;
    });
    try {
      final (nombre, lista) = await (widget.agregar ?? appState.api.agregarInspector)(_nombre.text.replaceAll(RegExp(r'\s+'), ' ').trim());
      // Disponible ya en este teléfono; los demás lo reciben en su próxima sincronización.
      final actual = appState.data?.config.inspectores;
      if (actual != null) {
        for (final n in lista) {
          if (!actual.contains(n)) actual.add(n);
        }
      }
      await _elegir(nombre);
    } catch (e) {
      if (mounted) {
        setState(() {
          _enviando = false;
          _error = e is ApiException ? e.message : 'Sin conexión: no se pudo agregar. Intente otra vez.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.obligatorio,
      child: AnimatedBuilder(
        animation: appState,
        builder: (context, _) {
          final lista = appState.data?.config.inspectores ?? const <String>[], actual = appState.prefs.inspectorActivo;
          return AlertDialog(
            icon: const Icon(Icons.badge, color: verdeComesa, size: 40),
            title: Text(_agregando ? 'Agregar inspector' : '¿Quién usa este teléfono?'),
            contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            content: SizedBox(
              width: 420,
              child: _agregando
                  ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Quedará en la lista de todos los teléfonos y en el Excel como «Liberado por».'),
                      const SizedBox(height: 14),
                      TextField(
                        key: const ValueKey('nombre_inspector'),
                        controller: _nombre,
                        autofocus: true,
                        enabled: !_enviando,
                        maxLength: 60,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _agregar(),
                        decoration: InputDecoration(labelText: 'Nombre y apellido', errorText: _error, errorMaxLines: 3),
                      ),
                    ])
                  : lista.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 18),
                          child: Row(children: [
                            SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 3)),
                            SizedBox(width: 14),
                            Expanded(child: Text('Descargando la lista de inspectores…')),
                          ]),
                        )
                      : ListView(shrinkWrap: true, children: [
                          for (final n in lista)
                            ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                              leading: Icon(n == actual ? Icons.radio_button_checked : Icons.person_outline, color: n == actual ? verdeComesa : null),
                              title: Text(n, style: TextStyle(fontWeight: n == actual ? FontWeight.w800 : FontWeight.w500)),
                              onTap: () => _elegir(n),
                            ),
                          const Divider(height: 8),
                          ListTile(
                            key: const ValueKey('agregar_inspector'),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                            leading: const Icon(Icons.person_add, color: verdeComesa),
                            title: const Text('Agregar nuevo inspector', style: TextStyle(fontWeight: FontWeight.w700)),
                            onTap: () => setState(() {
                              _agregando = true;
                              _error = null;
                            }),
                          ),
                        ]),
            ),
            actions: _agregando
                ? [
                    TextButton(onPressed: _enviando ? null : () => setState(() => _agregando = false), child: const Text('ATRÁS')),
                    TextButton(
                      key: const ValueKey('guardar_inspector'),
                      onPressed: _enviando ? null : _agregar,
                      child: Text(_enviando ? 'AGREGANDO…' : 'AGREGAR'),
                    ),
                  ]
                : [
                    if (!widget.obligatorio || lista.isEmpty)
                      TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(widget.obligatorio ? 'CONTINUAR SIN ELEGIR' : 'CANCELAR')),
                  ],
          );
        },
      ),
    );
  }
}
