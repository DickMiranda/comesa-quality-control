#!/usr/bin/env python3
"""Pruebas locales de generar_informe_release.py (no se ejecutan en CI; no usan red, secretos ni APK real).

Uso:  python3 -I .github/scripts/test_generar_informe_release.py
"""
import json, os, subprocess, sys, tempfile, unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "generar_informe_release.py")
CERT = "068903ced2ef55f7100b34d786a21a4f2d62116af87beab8988a52d8ac9ba129"
FIRMA = """Verifies
Verified using v1 scheme (JAR signing): true
Verified using v2 scheme (APK Signature Scheme v2): true
Verified using v3 scheme (APK Signature Scheme v3): true
Number of signers: 1
Signer #1 certificate DN: CN=COMESA, OU=Calidad, O=COMESA, C=PE
Signer #1 certificate SHA-256 digest: %s
"""
PREVIAS = [
    {"tag_name": "v1.8.4", "draft": False, "published_at": "2026-11-30T10:00:00Z",
     "assets": [{"name": "COMESA-QC-v1.8.4-build33.apk"}]},
]


class Informe(unittest.TestCase):
    def preparar(self, firma=FIRMA % CERT, pruebas="00:41 +205: All tests passed!\n", previas=PREVIAS):
        d = tempfile.mkdtemp()
        def w(n, t):
            with open(os.path.join(d, n), "w", encoding="utf-8") as f:
                f.write(t)
        with open(os.path.join(d, "app.apk"), "wb") as f:
            f.write(os.urandom(4096))
        w("firma.log", firma); w("contenido.log", "OK manifest\nOK sin claves\n")
        w("pruebas.log", pruebas); w("previas.json", json.dumps(previas))
        os.mkdir(os.path.join(d, "out"))
        return d

    def ejecutar(self, d, tag="v1.9.0", build=38, cert=CERT):
        j = lambda n: os.path.join(d, n)
        return subprocess.run([sys.executable, "-I", SCRIPT, "--apk", j("app.apk"), "--tag", tag,
            "--version", "1.9.0", "--build", str(build), "--commit", "abc1234", "--run-url", "https://x/y",
            "--flutter", "3.24.5", "--cert-esperado", cert, "--apksigner-log", j("firma.log"),
            "--verify-log", j("contenido.log"), "--test-log", j("pruebas.log"),
            "--releases-json", j("previas.json"), "--fecha", "2026-12-23 15:00 UTC", "--salida", j("out")],
            capture_output=True, text=True)

    def test_caso_correcto_genera_tres_archivos(self):
        d = self.preparar(); r = self.ejecutar(d)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(sorted(os.listdir(os.path.join(d, "out"))),
                         ["HISTORIAL-VERSIONES.md", "INFORME-FIRMA-v1.9.0.md", "NOTAS-v1.9.0.md"])
        with open(os.path.join(d, "out", "HISTORIAL-VERSIONES.md"), encoding="utf-8") as f:
            hist = f.read()
        self.assertIn("v1.8.4", hist); self.assertIn("v1.9.0", hist)
        self.assertLess(hist.index("v1.9.0"), hist.index("v1.8.4"))  # orden por versionCode descendente

    def test_primera_release_sin_historial(self):
        d = self.preparar(previas=[]); self.assertEqual(self.ejecutar(d).returncode, 0)

    def test_huella_distinta_aborta(self):
        self.assertEqual(self.ejecutar(self.preparar(), cert="a" * 64).returncode, 1)

    def test_huella_vacia_aborta(self):
        self.assertEqual(self.ejecutar(self.preparar(), cert="").returncode, 1)

    def test_apk_con_dos_certificados_aborta(self):
        d = self.preparar(firma=FIRMA % CERT + "Signer #2 certificate SHA-256 digest: " + "b" * 64 + "\n")
        self.assertEqual(self.ejecutar(d).returncode, 1)

    def test_versioncode_no_mayor_aborta(self):
        d = self.preparar()
        self.assertEqual(self.ejecutar(d, build=33).returncode, 1)
        self.assertEqual(self.ejecutar(d, build=32).returncode, 1)

    def test_etiqueta_repetida_aborta(self):
        self.assertEqual(self.ejecutar(self.preparar(), tag="v1.8.4").returncode, 1)

    def test_firma_depuracion_aborta(self):
        d = self.preparar(firma=(FIRMA % CERT).replace("CN=COMESA, OU=Calidad, O=COMESA, C=PE", "CN=Android Debug, O=Android, C=US"))
        self.assertEqual(self.ejecutar(d).returncode, 1)

    def test_sin_firma_v2_o_superior_aborta(self):
        f = (FIRMA % CERT).replace("v2 scheme (APK Signature Scheme v2): true", "v2 scheme (APK Signature Scheme v2): false") \
                          .replace("v3 scheme (APK Signature Scheme v3): true", "v3 scheme (APK Signature Scheme v3): false")
        self.assertEqual(self.ejecutar(self.preparar(firma=f)).returncode, 1)

    def test_pruebas_fallidas_abortan(self):
        d = self.preparar(pruebas="00:41 +204 -1: Some tests failed.\n")
        self.assertEqual(self.ejecutar(d).returncode, 1)

    def test_informes_sin_secretos(self):
        d = self.preparar(); self.ejecutar(d)
        for n in os.listdir(os.path.join(d, "out")):
            with open(os.path.join(d, "out", n), encoding="utf-8") as f:
                t = f.read().lower()
            for palabra in ("password", "keystore_base64", "app_key", "private key"):
                self.assertNotIn(palabra, t, n)


if __name__ == "__main__":
    unittest.main(verbosity=2)
