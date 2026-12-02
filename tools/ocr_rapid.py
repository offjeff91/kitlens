# OCR com RapidOCR (PaddleOCR em ONNX). Dois usos:
#   .venv/bin/python tools/ocr_rapid.py foto1.jpg foto2.jpg ...   -> uma linha JSON por foto
#   .venv/bin/python tools/ocr_rapid.py --servir 7862             -> servidor HTTP local (o app usa este)
# Formato: {"arquivo", "segundos", "textos": [{"texto", "confianca", "caixa": [x, y, w, h]}]}
# No servidor: POST /ler com os bytes da imagem -> o mesmo JSON (sem "arquivo"); GET / -> ok.
import io
import json
import sys
import time

import numpy as np
from PIL import Image
from rapidocr_onnxruntime import RapidOCR

motor = RapidOCR()


def ler(entrada):
    inicio = time.time()
    resultado, _ = motor(entrada)
    textos = []
    for caixa, texto, conf in resultado or []:
        xs = [p[0] for p in caixa]
        ys = [p[1] for p in caixa]
        textos.append({"texto": texto, "confianca": float(conf), "caixa": [min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys)]})
    return {"segundos": round(time.time() - inicio, 3), "textos": textos}


def servir(porta):
    from http.server import BaseHTTPRequestHandler, HTTPServer

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def do_GET(self):
            self.send_response(200); self.end_headers(); self.wfile.write(b"ok")

        def do_POST(self):
            bytes_ = self.rfile.read(int(self.headers.get("Content-Length", 0)))
            try:
                img = np.array(Image.open(io.BytesIO(bytes_)).convert("RGB"))[:, :, ::-1]  # RapidOCR espera BGR
                corpo = json.dumps(ler(img), ensure_ascii=False).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers(); self.wfile.write(corpo)
            except Exception as e:  # noqa: BLE001
                self.send_response(500); self.end_headers(); self.wfile.write(str(e).encode())

    ler(np.zeros((64, 64, 3), dtype=np.uint8))  # aquece
    print(f"ocr pronto na porta {porta}", flush=True)
    HTTPServer(("127.0.0.1", porta), H).serve_forever()


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--servir"]:
        servir(int(a[1]) if len(a) > 1 else 7862)
    else:
        for caminho in a:
            print(json.dumps({"arquivo": caminho, **ler(caminho)}, ensure_ascii=False))
