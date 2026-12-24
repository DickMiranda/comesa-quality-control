"""Une la página en un solo .html de demostración (datos inventados, sin conexión). Uso: armar_demo.py salida.html"""
import pathlib, sys
d = pathlib.Path(__file__).parent; t = lambda n: (d / n).read_text(encoding='utf-8')
pathlib.Path(sys.argv[1]).write_text('<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"><title>COMESA QC · demostración</title><style>'
  + t('app.css') + '</style></head><body><div id="app"></div><script>' + t('demo.js') + '</script><script>' + t('app.js') + '</script></body></html>', encoding='utf-8')
