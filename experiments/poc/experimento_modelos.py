"""Compara backbones no mesmo protocolo: texto zero-shot (prompt curto) e kNN imagem↔imagem.
Uso: python3 experimento_modelos.py [modelo ...]"""
import json, os, glob, random, sys, time
import numpy as np, torch
from PIL import Image
from transformers import AutoModel, AutoProcessor
MODELOS = sys.argv[1:] or ["openai/clip-vit-base-patch32", "openai/clip-vit-base-patch16", "google/siglip2-base-patch16-224"]
nomes = json.load(open("clubes.json"))
rnd = random.Random(0); clubes = []
for t in sorted(os.listdir("camisas_recortadas")):
    fs = sorted(glob.glob(f"camisas_recortadas/{t}/**/*.jpg", recursive=True))
    if len(fs) >= 30 and t in nomes: clubes.append((t, fs))
rnd.shuffle(clubes); clubes = clubes[:150]
T, ref, test = [], {}, {}
for t, fs in clubes: rnd.shuffle(fs); T.append(t); ref[t] = fs[:8]; test[t] = fs[8:16]
tp = [p for t in T for p in test[t]]; ty = np.array([i for i, t in enumerate(T) for _ in test[t]])
rp = [p for t in T for p in ref[t]]; ry = np.array([i for i, t in enumerate(T) for _ in ref[t]])
N = [nomes[t] for t in T]; res = {}
nz = lambda e: torch.nn.functional.normalize(getattr(e, "pooler_output", e), dim=-1)
for mid in MODELOS:
    t0 = time.time(); m = AutoModel.from_pretrained(mid).eval(); pr = AutoProcessor.from_pretrained(mid)
    def img(ps):
        o = []
        for i in range(0, len(ps), 32):
            with torch.no_grad(): o.append(nz(m.get_image_features(**pr(images=[Image.open(p).convert("RGB") for p in ps[i:i+32]], return_tensors="pt"))))
        return torch.cat(o)
    def txt(ts):
        o = []
        for i in range(0, len(ts), 64):
            x = pr(text=ts[i:i+64], padding="max_length", max_length=64 if "siglip" in mid else 77, truncation=True, return_tensors="pt")
            x = {k: v for k, v in x.items() if k in ("input_ids", "attention_mask")}
            if "siglip" in mid: x.pop("attention_mask", None)
            with torch.no_grad(): o.append(nz(m.get_text_features(**x)))
        return torch.cat(o)
    X, R = img(tp), img(rp)
    r = {}
    for nome, f in {"curto": "a photo of a {} football shirt", "so_nome": "{}"}.items():
        W = txt([(f.format(n)).lower() if "siglip" in mid else f.format(n) for n in N]); r["texto_" + nome] = float(((X @ W.T).argmax(1).numpy() == ty).mean())
    S = X @ R.T; r["knn1"] = float((ry[S.argmax(1).numpy()] == ty).mean())
    votos = []
    for s in S:
        v = np.zeros(len(T)); 
        for sc, j in zip(*[a.numpy() for a in s.topk(10)]): v[ry[j]] += sc
        votos.append(v.argmax())
    r["knn10_votos"] = float((np.array(votos) == ty).mean()); r["segundos"] = round(time.time() - t0)
    res[mid] = r; print(mid, {k: (f"{100*v:.1f}%" if k != "segundos" else v) for k, v in r.items()}, flush=True)
json.dump({"clubes": len(T), "fotos_teste": len(tp), "resultados": res}, open("docs/experimentos/modelos.json", "w"), indent=1)
