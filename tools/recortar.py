"""Recorta a camisa da foto: tira o fundo (rembg / U²-Net) e corta na caixa que sobra, sobre fundo branco.

Por que: o CLIP embute a foto inteira (pessoa, parede, luz). Com só a camisa, o vetor descreve a camisa.

Usos:
  .venv/bin/python tools/recortar.py foto.jpg saida.jpg          # uma foto
  .venv/bin/python tools/recortar.py --pasta camisas camisas_recortadas   # a coleção inteira, mesma árvore e nomes
  .venv/bin/python tools/recortar.py --servir 7861 [HILOS]        # servidor HTTP: POST /recortar (bytes) -> JPEG recortado
                                                                    #   GET /saude -> ok. O app Rails usa este modo.
                                                                    #   Até HILOS recortes ao mesmo tempo (padrão 4; env RECORTE_HILOS).
O modelo (u2net, ~170 MB) é baixado na primeira execução para ~/.u2net/.
"""
import glob
import io
import os
import sys
import threading
import time

from PIL import Image, ImageOps

MODELO = "u2net"
MARGEM = 0.04      # 4% de folga em volta da caixa da camisa
ALPHA_MIN = 40     # pixels com alpha abaixo disso contam como fundo
AREA_MIN = 0.05    # se a máscara cobrir menos de 5% da foto, desconfia e devolve a foto inteira
EXTS = ("jpg", "jpeg", "png", "webp")

_sessao = None
_trava = threading.Lock()


def sessao(hilos=1):
    """Sessão do modelo, criada uma vez e compartilhada (InferenceSession.run é seguro entre threads).
    Cada recorte usa nucleos/hilos threads internas do onnxruntime, para recortes simultâneos não brigarem pelos mesmos núcleos."""
    global _sessao
    with _trava:
        if _sessao is None:
            import onnxruntime as ort
            from rembg import new_session
            opts = ort.SessionOptions()
            opts.intra_op_num_threads = max(1, (os.cpu_count() or 1) // max(1, hilos))
            _sessao = new_session(MODELO, sess_opts=opts)
        return _sessao


def recortar(img):
    """PIL RGB -> (PIL RGB recortado sobre branco, info dict)"""
    from rembg import remove
    img = ImageOps.exif_transpose(img).convert("RGB")
    t0 = time.time()
    rgba = remove(img, session=sessao())
    alpha = rgba.getchannel("A").point(lambda a: 255 if a >= ALPHA_MIN else 0)
    caixa = alpha.getbbox()
    info = {"segundos": round(time.time() - t0, 2), "modelo": MODELO, "recortou": False}
    if not caixa:
        return img, info
    w, h = img.size
    x0, y0, x1, y1 = caixa
    area = (x1 - x0) * (y1 - y0) / (w * h)
    if area < AREA_MIN:
        info["motivo"] = f"máscara pequena demais ({area:.0%})"
        return img, info
    mx, my = int((x1 - x0) * MARGEM), int((y1 - y0) * MARGEM)
    x0, y0, x1, y1 = max(0, x0 - mx), max(0, y0 - my), min(w, x1 + mx), min(h, y1 + my)
    fundo = Image.new("RGB", rgba.size, (255, 255, 255))
    fundo.paste(rgba, mask=rgba.getchannel("A"))
    saida = fundo.crop((x0, y0, x1, y1))
    info.update(recortou=True, caixa=[x0, y0, x1, y1], area=round(area, 3))
    return saida, info


def salvar(img, caminho):
    os.makedirs(os.path.dirname(caminho) or ".", exist_ok=True)
    ext = caminho.rsplit(".", 1)[-1].lower()
    img.save(caminho, quality=92) if ext in ("jpg", "jpeg") else img.save(caminho)


def pasta(origem, destino):
    arquivos = sorted(f for ext in EXTS for f in glob.glob(f"{origem}/**/*.{ext}", recursive=True))
    for i, f in enumerate(arquivos, 1):
        alvo = os.path.join(destino, os.path.relpath(f, origem))
        if os.path.exists(alvo):
            continue
        img, info = recortar(Image.open(f))
        salvar(img, alvo)
        print(f"[{i}/{len(arquivos)}] {f} -> {'recortada' if info['recortou'] else 'INTEIRA'} {info['segundos']}s", flush=True)


def servir(porta, hilos=4):
    import json
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    vagas = threading.BoundedSemaphore(hilos)  # recortes ao mesmo tempo; o resto espera na fila (a conexão fica aberta)

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def do_GET(self):
            self.send_response(200); self.end_headers(); self.wfile.write(b"ok")

        def do_POST(self):
            bytes_ = self.rfile.read(int(self.headers.get("Content-Length", 0)))
            try:
                with vagas:
                    img, info = recortar(Image.open(io.BytesIO(bytes_)))
                buf = io.BytesIO(); img.save(buf, "JPEG", quality=92)
                self.send_response(200)
                self.send_header("Content-Type", "image/jpeg")
                self.send_header("X-Recorte", json.dumps(info))
                self.end_headers(); self.wfile.write(buf.getvalue())
            except Exception as e:  # noqa: BLE001
                self.send_response(500); self.end_headers(); self.wfile.write(str(e).encode())

    sessao(hilos)  # carrega o modelo antes de aceitar pedidos
    print(f"recorte pronto na porta {porta} ({hilos} simultâneos)", flush=True)
    srv = ThreadingHTTPServer(("127.0.0.1", porta), H)
    srv.daemon_threads = True
    srv.request_queue_size = 64
    srv.serve_forever()


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--pasta"]:
        pasta(a[1], a[2])
    elif a[:1] == ["--servir"]:
        servir(int(a[1]) if len(a) > 1 else 7861, int(a[2]) if len(a) > 2 else int(os.environ.get("RECORTE_HILOS", 4)))
    else:
        img, info = recortar(Image.open(a[0]))
        salvar(img, a[1]); print(info)
