"""Leave-one-out por vizinhança em amostra estratificada (até POR_CLUBE fotos/clube), B/32 vs B/16.
Uso: POR_CLUBE=8 python3 experimento_loo_modelos.py  (vetores em /tmp/loo_*.npy)"""
import json, os, glob, random, time
import numpy as np, torch
from PIL import Image
from transformers import AutoModel, AutoProcessor
POR = int(os.environ.get("POR_CLUBE", 8)); rnd = random.Random(42)
nomes = json.load(open("clubes.json")); P, Y = [], []
for t in sorted(os.listdir("camisas_recortadas")):
    fs = sorted(glob.glob(f"camisas_recortadas/{t}/**/*.jpg", recursive=True))
    if len(fs) >= 2 and t in nomes: rnd.shuffle(fs); P += fs[:POR]; Y += [t] * len(fs[:POR])
Y = np.array(Y); cl = {t: i for i, t in enumerate(sorted(set(Y)))}; y = np.array([cl[t] for t in Y])
print(len(P), "fotos,", len(cl), "clubes", flush=True)
torch.set_num_threads(os.cpu_count())
res = {"fotos": len(P), "clubes": len(cl)}
for mid in ["openai/clip-vit-base-patch32", "openai/clip-vit-base-patch16"]:
    arq = f"/tmp/loo_{mid.split('/')[1]}.npy"
    if os.path.exists(arq): E = torch.tensor(np.load(arq))
    else:
        m = AutoModel.from_pretrained(mid).eval(); pr = AutoProcessor.from_pretrained(mid); o = []; t0 = time.time()
        for i in range(0, len(P), 32):
            with torch.no_grad():
                e = m.get_image_features(**pr(images=[Image.open(p).convert("RGB") for p in P[i:i+32]], return_tensors="pt"))
            o.append(torch.nn.functional.normalize(getattr(e, "pooler_output", e), dim=-1))
            if i % 640 == 0: print(mid, i, f"{time.time()-t0:.0f}s", flush=True)
        E = torch.cat(o); np.save(arq, E.numpy())
    S = E @ E.T; S.fill_diagonal_(-9); sc, ix = S.topk(10, dim=1); ix = ix.numpy(); sc = sc.numpy()
    top1 = (y[ix[:, 0]] == y).mean(); votos = []; top5 = []
    for r in range(len(y)):
        v = {}
        for s, j in zip(sc[r], ix[r]): v[y[j]] = v.get(y[j], 0) + s
        rank = sorted(v, key=v.get, reverse=True); votos.append(rank[0] == y[r]); top5.append(y[r] in rank[:5])
    res[mid] = {"knn1": float(top1), "votos10_top1": float(np.mean(votos)), "votos10_top5": float(np.mean(top5))}
    print(mid, res[mid], flush=True)
json.dump(res, open("docs/experimentos/loo-modelos.json", "w"), indent=1)
