"""O ganho do B/16 sobrevive à projeção linear (SupCon residual, como em experiments/projection)?
Usa os vetores de experimento_loo_modelos.py (/tmp/loo_*.npy). Treina em 80% dos clubes, avalia leave-one-out nos 20% não vistos."""
import json, os, glob, random
import numpy as np, torch
POR = 8; rnd = random.Random(42)
nomes = json.load(open("clubes.json")); Y = []
for t in sorted(os.listdir("camisas_recortadas")):
    fs = sorted(glob.glob(f"camisas_recortadas/{t}/**/*.jpg", recursive=True))
    if len(fs) >= 2 and t in nomes: rnd.shuffle(fs); Y += [t] * len(fs[:POR])
cl = {t: i for i, t in enumerate(sorted(set(Y)))}; y = np.array([cl[t] for t in Y])
clubes = sorted(cl.values()); random.Random(1).shuffle(clubes); n_un = len(clubes) // 5
unseen = set(clubes[:n_un]); mu = np.array([c in unseen for c in y])

def knn(E, idx):
    E = E[idx]; yy = y[idx]; S = E @ E.T; S.fill_diagonal_(-9); sc, ix = S.topk(10, dim=1); ix = ix.numpy(); sc = sc.numpy(); ok = 0
    for r in range(len(yy)):
        v = {}
        for s, j in zip(sc[r], ix[r]): v[yy[j]] = v.get(yy[j], 0) + np.exp((s - sc[r][0]) / 0.03)
        ok += max(v, key=v.get) == yy[r]
    return ok / len(yy)

def treinar(E, itr, lam=1.0, ep=300, temp=0.05):
    torch.manual_seed(0); W = torch.zeros(512, 512, requires_grad=True); opt = torch.optim.Adam([W], 1e-3)
    X = E[itr]; yy = torch.tensor(y[itr]); f = lambda x: torch.nn.functional.normalize(x + x @ W, dim=-1)
    for e in range(ep):
        b = torch.randperm(len(X))[:2048]; z = f(X[b]); lab = yy[b]
        sim = z @ z.T / temp; eye = torch.eye(len(b), dtype=torch.bool); sim = sim.masked_fill(eye, -1e9)
        pos = (lab[:, None] == lab[None]) & ~eye; lp = sim - torch.logsumexp(sim, 1, keepdim=True)
        loss = -(lp * pos).sum(1).div(pos.sum(1).clamp(min=1)).mean() + lam * ((z - X[b]) ** 2).sum(1).mean()
        opt.zero_grad(); loss.backward(); opt.step()
    with torch.no_grad(): return f(E)

tr = np.where(~mu)[0]; un = np.where(mu)[0]; res = {"clubes_nao_vistos": n_un, "fotos_nao_vistas": int(mu.sum())}
for nome in ["clip-vit-base-patch32", "clip-vit-base-patch16"]:
    E = torch.tensor(np.load(f"/tmp/loo_{nome}.npy")); P = treinar(E, tr)
    res[nome] = {"original_nao_vistos": knn(E, un), "projetado_nao_vistos": knn(P, un)}; print(nome, res[nome], flush=True)
json.dump(res, open("docs/experimentos/proj-modelos.json", "w"), indent=1)
