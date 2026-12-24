// v1.9.2 · Ajustes → Versión web: la página para iPhone y PC. Mismo servidor y mismo Excel que esta app.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constantes.dart';
import '../theme.dart';

class VersionWebScreen extends StatelessWidget {
  const VersionWebScreen({super.key});

  void _aviso(BuildContext context, String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _abrir(BuildContext context) async {
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(kVersionWebUrl), mode: LaunchMode.externalApplication);
    } catch (_) {/* sin navegador */}
    if (!ok && context.mounted) _aviso(context, 'No hay un navegador para abrir el enlace.');
  }

  @override
  Widget build(BuildContext context) {
    final suave = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: const Text('Versión web')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 28), children: [
        const Text('COMESA QC en iPhone o PC', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('Es la misma aplicación en una página web: pendientes, liberaciones y fotografías, con el mismo Excel de PCP.'),
        const SizedBox(height: 18),
        Center(
          child: Semantics(
            label: 'Código QR de la versión web',
            image: true,
            child: Container(
              width: 212,
              height: 212,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE3E8EF))),
              child: const CustomPaint(painter: _PintorQr()),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text('Apunte con la cámara del iPhone para abrirla', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: suave)),
        const SizedBox(height: 10),
        const SelectableText(kVersionWebUrl, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        FilledButton.icon(icon: const Icon(Icons.open_in_new), label: const Text('ABRIR VERSIÓN WEB'), onPressed: () => _abrir(context)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.copy, size: 19),
              label: const Text('Copiar'),
              onPressed: () async {
                await Clipboard.setData(const ClipboardData(text: kVersionWebUrl));
                if (context.mounted) _aviso(context, 'Enlace copiado.');
              },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.share, size: 19),
              label: const Text('Compartir'),
              onPressed: () => Share.share('COMESA QC, versión web: $kVersionWebUrl'),
            ),
          ),
        ]),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: ambar.withOpacity(.12), border: Border.all(color: ambar), borderRadius: BorderRadius.circular(10)),
          child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.key, color: ambar),
            SizedBox(width: 10),
            Expanded(
              child: Text('Este enlace no lleva ninguna clave: la primera vez la página pide el acceso. Quien ya entra puede dárselo a un '
                  'compañero desde la propia web, en Ajustes → «Compartir enlace de acceso».'),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// QR de [kVersionWebUrl], ya calculado (no requiere paquetes ni conexión). La prueba v192 comprueba que corresponde a la dirección.
const kQrVersionWeb = [
  '111111100010110001111001001111111',
  '100000100000011111001010001000001',
  '101110101111110011111000001011101',
  '101110101110001010001111101011101',
  '101110101001010101100000101011101',
  '100000101110111110101100001000001',
  '111111101010101010101010101111111',
  '000000001000001100000111000000000',
  '101111100010111101000011101111100',
  '100000011010000010011111001101101',
  '101111101110000110100100000010110',
  '110100011111101100011111111011110',
  '111001110001100000110101100111011',
  '011000001110001110001111101001111',
  '001000100011011000010000111001110',
  '000111011001111010111101111101100',
  '111100110111100001010010110111001',
  '001000010111011011110001001101101',
  '111100111001001101001010011110110',
  '010010011110100011100001110111111',
  '011001100001010010001110110011011',
  '110111001010011101100101011000101',
  '101110101000010110101100010001010',
  '101111010000011100100110000011100',
  '100011100000010101000010111110011',
  '000000001111011000011100100010101',
  '111111100001101100100101101010110',
  '100000101010010000001111100011111',
  '101110101011110100100100111111000',
  '101110101011011110001011110010101',
  '101110101000110000010010001101100',
  '100000100000001010011100010010100',
  '111111101010100001010011111100010',
];

class _PintorQr extends CustomPainter {
  const _PintorQr();
  @override
  void paint(Canvas canvas, Size size) {
    final n = kQrVersionWeb.length, m = size.width / n, p = Paint()..color = Colors.black..isAntiAlias = false;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (kQrVersionWeb[y][x] == '1') canvas.drawRect(Rect.fromLTWH(x * m, y * m, m, m), p);
      }
    }
  }

  @override
  bool shouldRepaint(_PintorQr oldDelegate) => false;
}
