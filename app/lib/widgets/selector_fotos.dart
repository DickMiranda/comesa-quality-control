// v1.8 · Captura de evidencias en el formulario de registro: cámara o galería, vista previa,
// eliminación antes de guardar y compresión a JPG (~700 KB, 1600 px) conservando el detalle de la pieza.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';

import '../evidencias.dart';
import '../theme.dart';

/// Comprime a JPG: lado mayor [kLadoMayorFoto] px y calidad decreciente (88 → 60) hasta ~[kObjetivoBytesFoto].
Future<Uint8List?> comprimirEvidencia(String ruta) async {
  var q = kEscalaCalidad.first;
  while (true) {
    final out = await FlutterImageCompress.compressWithFile(
      ruta,
      minWidth: kLadoMayorFoto,
      minHeight: kLadoMayorFoto,
      quality: q,
      format: CompressFormat.jpeg,
      keepExif: false,
      autoCorrectionAngle: true,
    );
    if (out == null) return null;
    final sig = siguienteCalidad(out.length, q);
    if (sig == null) return out;
    q = sig;
  }
}

class SelectorFotos extends StatefulWidget {
  final String titulo;
  final Color color;
  final List<Uint8List> fotos;
  final int maximo; // cupo disponible para ESTE grupo (el total del registro es 5)
  final VoidCallback onCambio;
  const SelectorFotos({super.key, required this.titulo, required this.color, required this.fotos, required this.maximo, required this.onCambio});
  @override
  State<SelectorFotos> createState() => _SelectorFotosState();
}

class _SelectorFotosState extends State<SelectorFotos> {
  bool _procesando = false;
  final _picker = ImagePicker();

  Future<void> _agregar(ImageSource fuente) async {
    final cupo = widget.maximo - widget.fotos.length;
    if (cupo <= 0) return;
    setState(() => _procesando = true);
    try {
      final List<XFile> elegidas;
      if (fuente == ImageSource.camera || cupo == 1) {
        final x = await _picker.pickImage(source: fuente);
        elegidas = x == null ? const [] : [x];
      } else {
        elegidas = await _picker.pickMultiImage(limit: cupo); // limit ≥ 2 (exigido por image_picker)
      }
      var omitidas = 0;
      for (final x in elegidas.take(cupo)) {
        final b = await comprimirEvidencia(x.path);
        if (b == null || !esJpeg(b)) {
          omitidas++;
          continue;
        }
        widget.fotos.add(b);
      }
      if (elegidas.length > cupo) omitidas += elegidas.length - cupo;
      widget.onCambio();
      if (omitidas > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('$omitidas foto(s) no se agregaron (máximo $kMaxFotosRegistro por registro o formato no válido).')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo obtener la fotografía: $e')));
      }
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  void _ver(int i) => showDialog<void>(
        context: context,
        builder: (ctx) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(children: [
            Center(child: InteractiveViewer(maxScale: 6, child: Image.memory(widget.fotos[i]))),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
            ),
            Positioned(
              bottom: 16,
              left: 0,
              right: 0,
              child: Center(
                child: Text('${widget.titulo} · ${i + 1} de ${widget.fotos.length} · ${(widget.fotos[i].length / 1024).round()} KB',
                    style: const TextStyle(color: Colors.white70)),
              ),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lleno = widget.fotos.length >= widget.maximo;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: widget.color.withOpacity(.55)),
        color: widget.color.withOpacity(.06),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.photo_camera, color: widget.color, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(widget.titulo, style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurface))),
          Text('${widget.fotos.length} / ${widget.maximo}', style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
        ]),
        if (widget.fotos.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 92,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: widget.fotos.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) => Stack(children: [
                GestureDetector(
                  onTap: () => _ver(i),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(widget.fotos[i], width: 92, height: 92, fit: BoxFit.cover, cacheWidth: 240),
                  ),
                ),
                Positioned(
                  left: 4,
                  bottom: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(4)),
                    child: Text('${i + 1}', style: TextStyle(color: sobre(widget.color), fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: InkWell(
                    onTap: () {
                      widget.fotos.removeAt(i);
                      widget.onCambio();
                      setState(() {});
                    },
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                      child: const Icon(Icons.close, size: 16, color: Colors.white),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ],
        const SizedBox(height: 8),
        if (_procesando)
          const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: LinearProgressIndicator())
        else
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Cámara'),
                onPressed: lleno ? null : () => _agregar(ImageSource.camera),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Galería'),
                onPressed: lleno ? null : () => _agregar(ImageSource.gallery),
              ),
            ),
          ]),
      ]),
    );
  }
}
