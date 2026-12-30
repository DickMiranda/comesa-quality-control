"""
Pruebas reales del visor de la página de evidencias (Pagina.html) en Chrome, con Playwright.

No se conecta a producción: google.script.run se sustituye por un simulador que entrega 3 fotografías
generadas aquí (2400×1800, 1800×2400 y 2000×1500), así se comprueban zoom, desplazamiento y navegación.

Uso:  python3 backend/test/visor_evidencias_test.py  [--chrome /ruta/a/chrome]
"""
import base64, io, json, math, os, sys
from PIL import Image, ImageDraw
from playwright.sync_api import sync_playwright

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAGINA = os.path.join(RAIZ, 'evidencias', 'Pagina.html')
TOKEN = 'a' * 64
TAMANOS = [(2400, 1800), (1800, 2400), (2000, 1500)]

fallos = 0
def ok(cond, msg):
    global fallos
    print(('✔ ' if cond else '✘ ') + msg)
    if not cond:
        fallos += 1

def png(w, h, color):
    im = Image.new('RGB', (w, h), color)
    d = ImageDraw.Draw(im)
    for x in range(0, w, 100):
        d.line([(x, 0), (x, h)], fill=(255, 255, 255), width=2)
    for y in range(0, h, 100):
        d.line([(0, y), (w, y)], fill=(255, 255, 255), width=2)
    b = io.BytesIO(); im.save(b, 'JPEG', quality=80)
    return base64.b64encode(b.getvalue()).decode()

def construir_html(estados=None, eliminadas_en_telegram=(), tipos=None, observacion='Prueba'):
    s = open(PAGINA, encoding='utf8').read()
    s = s.replace('<?!= JSON.stringify(t) ?>', json.dumps(TOKEN)).replace('<?!= JSON.stringify(f) ?>', '0')
    assert '<?' not in s, 'quedan scriptlets sin sustituir'
    colores = [(180, 40, 40), (40, 120, 180), (60, 150, 60)]
    fotos = {('f%d' % i): {'grande': png(w, h, colores[i]), 'mini': png(w // 10, h // 10, colores[i])} for i, (w, h) in enumerate(TAMANOS)}
    registro = {'ok': True, 'encontrado': True,
                'registro': {'codigo': '1113-102', 'ot': '0569-2026', 'proceso': 'Acabados', 'ubicacion': 'Acabados Fundición',
                             'observacion': observacion, 'estado': 'Observado', 'fecha': '2026-11-26T13:48:36', 'inspector': 'QA',
                             'subidoPor': 'QA', 'descripcion': '', 'enExcel': True},
                'fotos': [{'id': 'f%d' % i, 'tipo': (tipos or ['OBSERVACION'] * 3)[i], 'orden': i + 1, 'fecha': '2026-11-26T13:48:36',
                           'estado': (estados or ['DISPONIBLE'] * 3)[i]} for i in range(3)]}
    simulador = """<script>
  window.__FOTOS = %s; window.__REG = %s; window.__ELIM = %s; window.__PEDIDAS = [];
  window.google = { script: { get run() {
    var ok = null, ko = null, r = {
      withSuccessHandler: function (f) { ok = f; return r; }, withFailureHandler: function (f) { ko = f; return r; },
      obtenerRegistro: function (t) { setTimeout(function () { ok(t === %s ? window.__REG : { ok: false, code: 'ENLACE_NO_VALIDO' }); }, 20); },
      obtenerFoto: function (t, id, tam) { window.__PEDIDAS.push(id + ':' + tam); setTimeout(function () {
        if (window.__ELIM.indexOf(id) >= 0) return ok({ ok: false, code: 'FOTO_ELIMINADA', message: 'Esta fotografía fue eliminada del grupo de Telegram.' });
        var f = window.__FOTOS[id]; ok(f ? { ok: true, mime: 'image/jpeg', b64: f[tam] } : { ok: false }); }, 30); }
    }; return r; } } };
</script>""" % (json.dumps(fotos), json.dumps(registro), json.dumps(list(eliminadas_en_telegram)), json.dumps(TOKEN))
    return s.replace('<script>', simulador + '\n<script>', 1)

# --- utilidades dentro de la página ---
JS_ESTADO = """(sel) => { const i = document.querySelector(sel); const r = i.getBoundingClientRect();
  return { l: r.left, t: r.top, w: r.width, h: r.height, nw: i.naturalWidth, nh: i.naturalHeight, ow: i.offsetWidth, oh: i.offsetHeight,
           tr: i.style.transform, src: i.src.length }; }"""
JS_CONT = """(sel) => { const c = document.querySelector(sel); const r = c.getBoundingClientRect(); return { l: r.left, t: r.top, w: c.clientWidth, h: c.clientHeight }; }"""

def esperar_grande(page, sel='#marco img'):
    page.wait_for_function("""(sel) => { const i = document.querySelector(sel); return i && i.complete && i.naturalWidth > 1000 && !i.style.filter; }""", arg=sel, timeout=10000)

def escala(e):   # offsetWidth es entero: se redondea a 3 decimales para evitar falsos fallos
    return round(e['w'] / e['ow'], 2) if abs(e['w'] / e['ow'] - 1) < 0.003 else e['w'] / e['ow']

def punto_local(e, x, y):   # fracción de la imagen que queda bajo (x, y)
    return ((x - e['l']) / e['w'], (y - e['t']) / e['h'])

def main():
    chrome = None
    if '--chrome' in sys.argv:
        chrome = sys.argv[sys.argv.index('--chrome') + 1]
    html = construir_html()
    with sync_playwright() as p:
        nav = p.chromium.launch(executable_path=chrome) if chrome else p.chromium.launch()
        ctx = nav.new_context(viewport={'width': 1366, 'height': 860})
        page = ctx.new_page()
        errores = []
        page.on('pageerror', lambda e: errores.append(str(e)))
        page.set_content(html)
        esperar_grande(page)
        e0 = page.evaluate(JS_ESTADO, '#marco img')
        c = page.evaluate(JS_CONT, '#visor')
        ok(e0['tr'] == '' and abs(escala(e0) - 1) < 1e-6, 'Inicio: foto 1 sin zoom (100 %)')
        ok(page.text_content('#contador') == '1 de 3' and page.text_content('#nivelV') == '100%', 'Contador «1 de 3» y nivel «100%» visibles')

        # 1-4 · Rueda: arriba acerca, abajo aleja, centrado en el cursor
        cx, cy = e0['l'] + e0['w'] * 0.25, e0['t'] + e0['h'] * 0.30
        antes = punto_local(e0, cx, cy)
        page.mouse.move(cx, cy)
        page.mouse.wheel(0, -300)
        page.wait_for_timeout(120)
        e1 = page.evaluate(JS_ESTADO, '#marco img')
        despues = punto_local(e1, cx, cy)
        ok(escala(e1) > 1.3, 'Rueda hacia arriba → aumenta el zoom (%.0f %%)' % (escala(e1) * 100))
        ok(abs(antes[0] - despues[0]) < 0.003 and abs(antes[1] - despues[1]) < 0.003,
           'El zoom se centra en el cursor: el mismo punto de la foto sigue bajo el puntero (Δ=%.4f, %.4f)' % (despues[0] - antes[0], despues[1] - antes[1]))
        ok(abs(e1['w'] / e1['h'] - e0['nw'] / e0['nh']) < 0.002, 'Proporciones intactas al ampliar (ancho/alto = %.4f; original %.4f)' % (e1['w'] / e1['h'], e0['nw'] / e0['nh']))
        ok(e1['nw'] == 2400 and e1['nh'] == 1800 and e1['src'] == e0['src'], 'Sin pérdida de calidad: se usa la misma imagen original (2400×1800), sin recomprimir')
        ok(page.text_content('#nivelV') == '%d%%' % round(escala(e1) * 100), 'El indicador muestra el nivel de zoom actual (%s)' % page.text_content('#nivelV'))
        page.mouse.wheel(0, 120)
        page.wait_for_timeout(120)
        e2 = page.evaluate(JS_ESTADO, '#marco img')
        ok(1 <= escala(e2) < escala(e1), 'Rueda hacia abajo → reduce el zoom (%.0f %%)' % (escala(e2) * 100))
        for _ in range(10):
            page.mouse.wheel(0, 400)
        page.wait_for_timeout(120)
        e3 = page.evaluate(JS_ESTADO, '#marco img')
        ok(abs(escala(e3) - 1) < 1e-6 and e3['tr'] == '', 'Alejar de más → se detiene en 100 % y la foto vuelve a quedar centrada')
        for _ in range(40):
            page.mouse.wheel(0, -400)
        page.wait_for_timeout(120)
        e4 = page.evaluate(JS_ESTADO, '#marco img')
        ok(escala(e4) <= 10.0001 and escala(e4) >= 4, 'Zoom máximo acotado (%.1f×, entre 4× y 10×)' % escala(e4))
        ok(page.evaluate('window.scrollY') == 0, 'La rueda sobre la foto no desplaza la página')

        # 5 · Arrastre con la foto ampliada (dentro de los límites del visor)
        page.click('#ctlV button.texto')
        page.wait_for_timeout(250)
        page.mouse.move(c['l'] + c['w'] / 2, c['t'] + c['h'] / 2)
        page.mouse.wheel(0, -600)
        page.wait_for_timeout(120)
        a = page.evaluate(JS_ESTADO, '#marco img')
        x0, y0 = c['l'] + c['w'] / 2, c['t'] + c['h'] / 2
        page.mouse.move(x0, y0); page.mouse.down(); page.mouse.move(x0 + 120, y0 + 60, steps=8); page.mouse.up()
        b = page.evaluate(JS_ESTADO, '#marco img')
        ok(abs((b['l'] - a['l']) - 120) < 2 and abs((b['t'] - a['t']) - 60) < 2, 'Arrastrar con la foto ampliada la desplaza (Δx=%.0f, Δy=%.0f)' % (b['l'] - a['l'], b['t'] - a['t']))
        page.mouse.move(x0, y0); page.mouse.down(); page.mouse.move(x0 + 5000, y0 + 5000, steps=10); page.mouse.up()
        d = page.evaluate(JS_ESTADO, '#marco img')
        ok(d['l'] <= c['l'] + 1 and d['t'] <= c['t'] + 1 and d['l'] + d['w'] >= c['l'] + c['w'] - 1,
           'El arrastre está acotado: la foto ampliada nunca deja un hueco en el borde del visor')
        ok(not page.is_visible('#ampliada'), 'Arrastrar no abre la vista ampliada (no se confunde con un clic)')

        # 8 · Restablecer
        page.click('#ctlV button.texto')
        page.wait_for_timeout(250)
        r = page.evaluate(JS_ESTADO, '#marco img')
        ok(r['tr'] == '' and abs(r['l'] - e0['l']) < 1 and abs(r['t'] - e0['t']) < 1 and page.text_content('#nivelV') == '100%',
           'Botón «⟲ Restablecer» → 100 % y la foto vuelve a su posición centrada')
        page.mouse.move(x0, y0); page.mouse.down(); page.mouse.move(x0 + 100, y0, steps=5); page.mouse.up()
        r2 = page.evaluate(JS_ESTADO, '#marco img')
        ok(abs(r2['l'] - r['l']) < 0.5 and r2['tr'] == '', 'Sin zoom, arrastrar no mueve la foto')

        # 7 · Doble clic alterna normal ↔ ampliado, centrado en el punto
        px, py = e0['l'] + e0['w'] * 0.7, e0['t'] + e0['h'] * 0.6
        antes = punto_local(r, px, py)
        page.mouse.dblclick(px, py)
        page.wait_for_timeout(350)
        z = page.evaluate(JS_ESTADO, '#marco img')
        despues = punto_local(z, px, py)
        ok(abs(escala(z) - 2.5) < 0.01 and abs(antes[0] - despues[0]) < 0.003 and abs(antes[1] - despues[1]) < 0.003,
           'Doble clic → zoom 250 % centrado en el punto pulsado')
        page.wait_for_timeout(400)
        ok(not page.is_visible('#ampliada'), 'El doble clic no abre la vista ampliada')
        page.mouse.dblclick(px, py)
        page.wait_for_timeout(350)
        z2 = page.evaluate(JS_ESTADO, '#marco img')
        ok(abs(escala(z2) - 1) < 1e-6 and z2['tr'] == '', 'Segundo doble clic → vuelve al zoom normal')

        # Botones + / −
        page.click('#ctlV button[title="Acercar"]'); page.wait_for_timeout(250)
        ok(page.text_content('#nivelV') == '125%', 'Botón «+» → 125 %')
        page.click('#ctlV button[title="Alejar"]'); page.wait_for_timeout(250)
        ok(page.text_content('#nivelV') == '100%', 'Botón «−» → 100 %')

        # 6 · Navegación entre fotografías (flechas, miniaturas, teclado) y reinicio del zoom
        page.mouse.move(x0, y0); page.mouse.wheel(0, -500); page.wait_for_timeout(100)
        page.click('#sig')
        esperar_grande(page)
        n2 = page.evaluate(JS_ESTADO, '#marco img')
        ok(page.text_content('#contador') == '2 de 3' and n2['nw'] == 1800 and n2['nh'] == 2400, 'Flecha › → foto 2 (1800×2400)')
        ok(n2['tr'] == '' and page.text_content('#nivelV') == '100%', 'Al cambiar de foto el zoom se restablece')
        ok(abs(n2['w'] / n2['h'] - 0.75) < 0.002, 'Foto vertical sin deformar (3:4)')
        page.mouse.move(n2['l'] + n2['w'] * 0.4, n2['t'] + n2['h'] * 0.8); page.mouse.wheel(0, -300); page.wait_for_timeout(100)
        ok(escala(page.evaluate(JS_ESTADO, '#marco img')) > 1.3, 'La rueda también amplía la foto 2')
        page.keyboard.press('ArrowRight'); esperar_grande(page)
        ok(page.text_content('#contador') == '3 de 3' and page.is_disabled('#sig') and page.evaluate(JS_ESTADO, '#marco img')['tr'] == '',
           'Tecla → → foto 3; «›» deshabilitada en la última; zoom restablecido')
        page.click('#mini0'); esperar_grande(page)
        ok(page.text_content('#contador') == '1 de 3' and page.is_disabled('#ant'), 'Miniatura 1 → foto 1; «‹» deshabilitada en la primera')
        page.click('#sig'); esperar_grande(page); page.click('#ant'); esperar_grande(page)
        ok(page.text_content('#contador') == '1 de 3', 'Flecha ‹ → vuelve a la foto anterior')

        # Vista ampliada (pantalla completa): clic abre, rueda, arrastre, flechas, Esc
        e = page.evaluate(JS_ESTADO, '#marco img')
        page.mouse.click(e['l'] + e['w'] / 2, e['t'] + e['h'] / 2)
        page.wait_for_selector('#ampliada.abierta', timeout=3000)
        page.wait_for_timeout(200)
        A = page.evaluate(JS_ESTADO, '#imgAmpliada')
        ok(A['tr'] == '' and page.text_content('#nivelA') == '100%', 'Clic simple en la foto → abre la vista ampliada (como antes), a 100 %')
        ax, ay = A['l'] + A['w'] * 0.8, A['t'] + A['h'] * 0.2
        antes = punto_local(A, ax, ay)
        page.mouse.move(ax, ay); page.mouse.wheel(0, -400); page.wait_for_timeout(120)
        A2 = page.evaluate(JS_ESTADO, '#imgAmpliada')
        despues = punto_local(A2, ax, ay)
        ok(escala(A2) > 1.4 and abs(antes[0] - despues[0]) < 0.003 and abs(antes[1] - despues[1]) < 0.003, 'Vista ampliada: rueda centrada en el cursor')
        page.keyboard.press('0'); page.wait_for_timeout(250)
        bx, by = A['l'] + A['w'] / 2, A['t'] + A['h'] / 2
        page.mouse.move(bx, by); page.mouse.wheel(0, -400); page.wait_for_timeout(120)
        A2 = page.evaluate(JS_ESTADO, '#imgAmpliada')
        page.mouse.move(bx, by); page.mouse.down(); page.mouse.move(bx - 80, by + 40, steps=6); page.mouse.up()
        A3 = page.evaluate(JS_ESTADO, '#imgAmpliada')
        ok(abs((A3['l'] - A2['l']) + 80) < 2 and abs((A3['t'] - A2['t']) - 40) < 2, 'Vista ampliada: arrastre')
        page.click('#sigA'); page.wait_for_timeout(300)
        ok(page.text_content('#contador') == '2 de 3' and page.evaluate(JS_ESTADO, '#imgAmpliada')['tr'] == '' and page.is_visible('#ampliada'),
           'Vista ampliada: flecha › cambia de foto y restablece el zoom')
        page.keyboard.press('ArrowLeft'); page.wait_for_timeout(300)
        ok(page.text_content('#contador') == '1 de 3', 'Vista ampliada: tecla ← → foto anterior')
        page.keyboard.press('+'); page.wait_for_timeout(250)
        ok(page.text_content('#nivelA') == '125%', 'Tecla «+» acerca')
        page.keyboard.press('0'); page.wait_for_timeout(250)
        ok(page.text_content('#nivelA') == '100%', 'Tecla «0» restablece')
        page.keyboard.press('Escape'); page.wait_for_timeout(150)
        ok(not page.is_visible('#ampliada'), 'Esc cierra la vista ampliada')
        ok(not errores, 'Sin errores de JavaScript en la página' + (': ' + '; '.join(errores) if errores else ''))
        ctx.close()

        # 10 · Táctil: pellizcar para ampliar (dos dedos) y arrastrar con un dedo
        ctx = nav.new_context(viewport={'width': 412, 'height': 860}, has_touch=True, is_mobile=True, device_scale_factor=2)
        page = ctx.new_page(); errores = []
        page.on('pageerror', lambda e: errores.append(str(e)))
        page.set_content(html)
        esperar_grande(page)
        page.locator('#visor').scroll_into_view_if_needed()
        page.wait_for_timeout(200)
        t0 = page.evaluate(JS_ESTADO, '#marco img')
        cdp = ctx.new_cdp_session(page)
        mx, my = t0['l'] + t0['w'] / 2, t0['t'] + t0['h'] / 2
        antes = punto_local(t0, mx, my)
        def toque(tipo, pts):
            cdp.send('Input.dispatchTouchEvent', {'type': tipo, 'touchPoints': [{'x': x, 'y': y, 'id': i} for i, (x, y) in enumerate(pts)]})
        toque('touchStart', [(mx - 30, my), (mx + 30, my)])
        for k in range(1, 11):
            toque('touchMove', [(mx - 30 - 9 * k, my), (mx + 30 + 9 * k, my)])
            page.wait_for_timeout(16)
        toque('touchEnd', [])
        page.wait_for_timeout(200)
        t1 = page.evaluate(JS_ESTADO, '#marco img')
        despues = punto_local(t1, mx, my)
        ok(escala(t1) > 2.2, 'Pellizco (separar dos dedos) → amplía la foto (%.0f %%)' % (escala(t1) * 100))
        ok(abs(antes[0] - despues[0]) < 0.01 and abs(antes[1] - despues[1]) < 0.01, 'El pellizco se centra entre los dos dedos')
        ok(abs(t1['w'] / t1['h'] - 4 / 3) < 0.003, 'Pellizco sin deformar la foto')
        toque('touchStart', [(mx, my)])
        for k in range(1, 9):
            toque('touchMove', [(mx + 10 * k, my + 5 * k)]); page.wait_for_timeout(16)
        toque('touchEnd', [])
        page.wait_for_timeout(150)
        t2 = page.evaluate(JS_ESTADO, '#marco img')
        ok(abs((t2['l'] - t1['l']) - 80) < 3 and abs((t2['t'] - t1['t']) - 40) < 3, 'Un dedo con la foto ampliada → la desplaza')
        mx2, my2 = t2['l'] + t2['w'] / 2, t2['t'] + t2['h'] / 2
        toque('touchStart', [(mx - 120, my), (mx + 120, my)])
        for k in range(1, 11):
            toque('touchMove', [(mx - 120 + 11 * k, my), (mx + 120 - 11 * k, my)]); page.wait_for_timeout(16)
        toque('touchEnd', [])
        page.wait_for_timeout(200)
        t3 = page.evaluate(JS_ESTADO, '#marco img')
        ok(escala(t3) < escala(t2), 'Pellizco (juntar dos dedos) → reduce el zoom (%.0f %%)' % (escala(t3) * 100))
        ok(not errores, 'Sin errores de JavaScript en modo táctil')
        ctx.close()

        # v1.8.4 · P8: fotografías eliminadas en Telegram
        ctx = nav.new_context(viewport={'width': 1366, 'height': 860})
        page = ctx.new_page(); errores = []
        page.on('pageerror', lambda e: errores.append(str(e)))
        page.set_content(construir_html(estados=['ELIMINADA', 'DISPONIBLE', 'DISPONIBLE'], eliminadas_en_telegram=['f2']))
        page.wait_for_selector('#marco .aviso-foto', timeout=5000)
        page.wait_for_timeout(600)
        ok('eliminada del grupo de Telegram' in page.text_content('#marco') and page.query_selector('#marco img') is None,
           'P8 · Foto ya marcada ELIMINADA → aviso «Evidencia no disponible», sin imagen')
        ok('no-disp' in page.get_attribute('#mini0', 'class') and page.evaluate("getComputedStyle(document.getElementById('mini0')).backgroundImage.indexOf('data:') < 0"),
           'P8 · Su miniatura no muestra la imagen antigua (rótulo «No disponible»)')
        ok(not any(x.startswith('f0:') for x in page.evaluate('window.__PEDIDAS')), 'P8 · La foto eliminada no se vuelve a pedir')
        ok('1 de 3 fotografía(s) ya no están disponibles' in page.text_content('body'), 'P8 · Aviso general en la página')
        page.click('#sig'); esperar_grande(page)
        ok(page.text_content('#contador') == '2 de 3' and page.evaluate("document.querySelector('#marco img').naturalWidth") == 1800,
           'P8 · Las demás fotos del registro se siguen viendo')
        page.click('#sig')
        page.wait_for_selector('#marco .aviso-foto', timeout=5000)
        page.wait_for_timeout(200)
        ok('eliminada del grupo de Telegram' in page.text_content('#marco') and 'no-disp' in page.get_attribute('#mini2', 'class'),
           'P8 · Foto borrada que el backend detecta al consultarla → aviso y miniatura «No disponible»')
        page.click('#ant'); esperar_grande(page)
        ok(page.text_content('#contador') == '2 de 3', 'P8 · La navegación sigue funcionando')
        ok(not errores, 'P8 · Sin errores de JavaScript')

        # v1.9.3 · Título y bloque de texto según lo que son las fotos
        L, O = 'LIBERACION', 'OBSERVACION'
        for tipos, nota, titulo, bloque in [([L] * 3, '', 'EVIDENCIA DE LIBERACIÓN', None), ([L] * 3, 'Conforme', 'EVIDENCIA DE LIBERACIÓN', 'COMENTARIO'),
                                            ([O] * 3, 'Poros', 'EVIDENCIA DE OBSERVACIÓN', 'OBSERVACIÓN'), ([O, L, L], 'Poros', 'EVIDENCIA DE LIBERACIÓN Y OBSERVACIÓN', 'OBSERVACIÓN')]:
            pg = ctx.new_page(); pg.set_content(construir_html(tipos=tipos, observacion=nota)); esperar_grande(pg)
            b = pg.query_selector('.obs b')
            ok(pg.text_content('#titulo') == 'COMESA – ' + titulo and (b.text_content() if b else None) == bloque and
               pg.text_content('#tipo') == ('LIBERACIÓN' if tipos[0] == L else 'OBSERVACIÓN'), 'v1.9.3 · Fotos %s → «%s», bloque %s' % ('+'.join(sorted(set(tipos))), titulo, bloque))
            if tipos == [L] * 3 and nota: pg.screenshot(path='/tmp/evid_lib.png')
            pg.close()
        ctx.close(); nav.close()

    print('\nRESULTADO: ' + ('todas las comprobaciones OK' if not fallos else '%d fallo(s)' % fallos))
    sys.exit(1 if fallos else 0)

if __name__ == '__main__':
    main()
