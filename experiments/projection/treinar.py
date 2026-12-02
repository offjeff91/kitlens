"""Aprendizado métrico (SupCon) de uma projeção residual sobre vetores CLIP congelados.
Dados: DADOS no ambiente (padrão dados.npz; ver ambiente.py). --divisao-de outro.npz reaproveita a divisão (treino / validação /
100 clubes não vistos) calculada sobre aquele export, casando as fotos pelo arquivo: com dados_b16.npz e --divisao-de dados.npz o B/16
treina e é avaliado exatamente nas mesmas fotos que a projeção B/32. --lista-treino grava as fotos de treino (.txt.gz, uma por linha),
que o benchmark exclui das consultas.
  DADOS=dados_b16.npz python treinar.py --lam 1.0 --divisao-de dados.npz --saida linear_b16_lam1.0 --lista-treino treino_b16.txt.gz
"""
import numpy as np, torch, torch.nn as nn, torch.nn.functional as F, time, json, sys, argparse
from comum import *

ap = argparse.ArgumentParser()
ap.add_argument("--modelo", choices=["linear", "mlp"], default="linear")
ap.add_argument("--lam", type=float, default=0.0, help="peso da penalidade ||z-x||^2")
ap.add_argument("--epocas", type=int, default=20)
ap.add_argument("--P", type=int, default=256); ap.add_argument("--K", type=int, default=8)
ap.add_argument("--temp", type=float, default=0.05)
ap.add_argument("--lr", type=float, default=1e-3)
ap.add_argument("--paciencia", type=int, default=5)
ap.add_argument("--saida", default=None)
ap.add_argument("--loss", choices=["supcon", "nsoftmax"], default="supcon")
ap.add_argument("--divisao-de", default=None, help="reaproveita a divisão calculada sobre outro .npz (casando por arquivo)")
ap.add_argument("--divisao-manifesto", default=None, help="manifesto .jsonl.gz, uma linha JSON por foto com "arquivo" e "split": treino, validacao e teste_clube (clubes não vistos)")
ap.add_argument("--lista-treino", default=None, help="grava os arquivos de treino (.txt.gz)")
a = ap.parse_args()
torch.manual_seed(SEED); np.random.seed(SEED); torch.set_num_threads(int(__import__("os").environ.get("NT","16")))

class Linear(nn.Module):
    def __init__(s, d):
        super().__init__(); s.W = nn.Linear(d, d, bias=False); nn.init.zeros_(s.W.weight)
    def forward(s, x): return F.normalize(x + s.W(x), dim=1)
    def matrizes(s): return dict(tipo="linear", W=s.W.weight.detach().numpy().T)  # z = norm(x + x @ W)

class MLP(nn.Module):
    def __init__(s, d, h=1024):
        super().__init__(); s.W1 = nn.Linear(d, h); s.W2 = nn.Linear(h, d); nn.init.zeros_(s.W2.weight); nn.init.zeros_(s.W2.bias)
    def forward(s, x): return F.normalize(x + s.W2(F.relu(s.W1(x))), dim=1)
    def matrizes(s): return dict(tipo="mlp", W1=s.W1.weight.detach().numpy().T, b1=s.W1.bias.detach().numpy(),
                                 W2=s.W2.weight.detach().numpy().T, b2=s.W2.bias.detach().numpy())  # z = norm(x + relu(x@W1+b1)@W2+b2)

def supcon(z, y, temp):
    S = z @ z.T / temp
    n = len(z)
    mask_eu = torch.eye(n, dtype=torch.bool)
    S = S.masked_fill(mask_eu, -1e9)
    logp = S - torch.logsumexp(S, dim=1, keepdim=True)
    pos = (y[:, None] == y[None, :]) & ~mask_eu
    return -(logp * pos).sum(1).div(pos.sum(1).clamp(min=1)).mean()

X, times, _, arquivos = carregar()
if a.divisao_de:
    _, t_ref, _, a_ref = carregar(a.divisao_de)
    d_ref = dividir(t_ref)
    pos = {s: i for i, s in enumerate(arquivos)}
    presentes = np.array([s in pos for s in a_ref])
    X, times, arquivos = X[[pos[s] for s in a_ref[presentes]]], t_ref[presentes], a_ref[presentes]
    novo = -np.ones(len(a_ref), dtype=int); novo[presentes] = np.arange(presentes.sum())
    div = {k: novo[v][novo[v] >= 0] for k, v in d_ref.items()}
    print(f"divisão de {a.divisao_de}: {presentes.sum()}/{len(a_ref)} fotos presentes nos dados")
elif a.divisao_manifesto:
    import gzip, json
    por_split = {}
    with gzip.open(a.divisao_manifesto, "rt") as f:
        for l in f:
            d = json.loads(l)
            if "arquivo" in d: por_split[d["arquivo"]] = d["split"]
    pos = {s: i for i, s in enumerate(arquivos)}
    div = {k: np.array(sorted(pos[s] for s, v in por_split.items() if v == sp and s in pos)) for k, sp in (("treino", "treino"), ("val", "validacao"), ("nao_vistos", "teste_clube"))}
    print(f"divisão do manifesto {a.divisao_manifesto}: " + ", ".join(f"{k}={len(v)}" for k, v in div.items()))
else:
    div = dividir(times)
print(f"treino {len(div['treino'])} fotos / {len(np.unique(times[div['treino']]))} clubes | validação (clubes vistos) {len(div['val'])} | "
      f"não vistos {len(div['nao_vistos'])} fotos / {len(np.unique(times[div['nao_vistos']]))} clubes")
if a.lista_treino:
    import gzip
    with gzip.open(a.lista_treino, "wt") as f: f.write("\n".join(sorted(arquivos[div["treino"]])))
tr = div["treino"]
Xt = torch.tensor(X); yt_str = times[tr]
clubes_tr = np.unique(yt_str); cmap = {c: i for i, c in enumerate(clubes_tr)}
y_tr = np.array([cmap[c] for c in yt_str])
por_clube = [tr[y_tr == i] for i in range(len(clubes_tr))]
passos_por_epoca = max(1, len(tr) // (a.P * a.K))
rng = np.random.default_rng(SEED)

def lote():
    cs = rng.choice(len(clubes_tr), a.P, replace=False)
    idx = np.concatenate([rng.choice(por_clube[c], a.K, replace=len(por_clube[c]) < a.K) for c in cs])
    y = np.repeat(cs, a.K)
    return Xt[idx], torch.tensor(y)

D = X.shape[1]
modelo = Linear(D) if a.modelo == "linear" else MLP(D)
# cabeça normalized softmax (ArcFace sem margem): protótipos por clube do treino, escala 1/temp
protos = nn.Parameter(F.normalize(torch.randn(len(clubes_tr), D), dim=1))
params = list(modelo.parameters()) + ([protos] if a.loss == "nsoftmax" else [])
opt = torch.optim.Adam(params, lr=a.lr, weight_decay=0)
sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, T_max=a.epocas * passos_por_epoca)

def projetar(M):
    modelo.eval()
    with torch.no_grad(): return torch.cat([modelo(Xt[i:i+8192]) for i in range(0, len(Xt), 8192)]).numpy()

r_v0, r_nv0 = avaliar_particoes(X, times, div)
print(f"[{a.modelo} lam={a.lam}] passos/época={passos_por_epoca} lote={a.P}x{a.K}")
print(f"  ep 0 original    vistos {fmt(r_v0)}\n                   nao vistos {fmt(r_nv0)}")
hist = []; melhor_val = -1; melhor_estado = None; melhor_ep = 0; sem_melhora = 0
t0 = time.time()
for ep in range(1, a.epocas + 1):
    modelo.train(); perdas = []
    for _ in range(passos_por_epoca):
        x, y = lote()
        z = modelo(x)
        loss = supcon(z, y, a.temp) if a.loss == "supcon" else F.cross_entropy(z @ F.normalize(protos, dim=1).T / a.temp, y)
        if a.lam > 0: loss = loss + a.lam * ((z - x) ** 2).sum(1).mean()
        opt.zero_grad(); loss.backward(); opt.step(); sched.step(); perdas.append(loss.item())
    Z = projetar(modelo)
    r_v, r_nv = avaliar_particoes(Z, times, div)
    hist.append(dict(ep=ep, loss=float(np.mean(perdas)), val_top1=r_v["top1"], val_top3=r_v["top3"], nv_top1=r_nv["top1"], nv_top3=r_nv["top3"],
                     val_macro1=r_v["macro1"], nv_macro1=r_nv["macro1"], val_abaixo=r_v["abaixo"], nv_abaixo=r_nv["abaixo"],
                     nv_mediana=float(np.median(r_nv["melhores"])), t=time.time() - t0))
    print(f"  ep {ep:2d} loss={np.mean(perdas):.3f} vistos top1={100*r_v['top1']:.1f} top3={100*r_v['top3']:.1f} | "
          f"NAO VISTOS top1={100*r_nv['top1']:.1f} top3={100*r_nv['top3']:.1f} macro1={100*r_nv['macro1']:.1f} | "
          f"<0.88 {100*r_v['abaixo']:.0f}/{100*r_nv['abaixo']:.0f}% med={np.median(r_nv['melhores']):.3f} ({time.time()-t0:.0f}s)", flush=True)
    if r_v["top1"] > melhor_val:
        melhor_val = r_v["top1"]; melhor_ep = ep; sem_melhora = 0
        melhor_estado = {k: v.clone() for k, v in modelo.state_dict().items()}
    else:
        sem_melhora += 1
        if sem_melhora >= a.paciencia: print("  early stopping"); break
tempo = time.time() - t0
modelo.load_state_dict(melhor_estado)
Z = projetar(modelo); r_v, r_nv = avaliar_particoes(Z, times, div)
res = dict(modelo=a.modelo, lam=a.lam, melhor_ep=melhor_ep, tempo_s=tempo, epocas_rodadas=len(hist),
           vistos={k: float(v) for k, v in r_v.items() if k != "melhores"}, nao_vistos={k: float(v) for k, v in r_nv.items() if k != "melhores"},
           nv_mediana=float(np.median(r_nv["melhores"])), nv_p10=float(np.percentile(r_nv["melhores"], 10)),
           v_mediana=float(np.median(r_v["melhores"])), dados=__import__("ambiente").DADOS,
           divisao=dict(treino=len(div["treino"]), clubes_treino=int(len(np.unique(times[div["treino"]]))), val=len(div["val"]),
                        nao_vistos=len(div["nao_vistos"]), clubes_nao_vistos=int(len(np.unique(times[div["nao_vistos"]])))),
           orig_vistos={k: float(v) for k, v in r_v0.items() if k != "melhores"}, orig_nao_vistos={k: float(v) for k, v in r_nv0.items() if k != "melhores"},
           orig_nv_mediana=float(np.median(r_nv0["melhores"])), hist=hist, args=vars(a))
print(f"MELHOR ep {melhor_ep} ({tempo:.0f}s): vistos {fmt(r_v)}\n                  nao vistos {fmt(r_nv)}")
nome = a.saida or f"{a.modelo}_lam{a.lam}" + ("" if a.loss == "supcon" else "_nsoftmax")
torch.save(dict(tipo=a.modelo, state_dict=melhor_estado, args=vars(a)), f"{nome}.pt")
np.savez(f"{nome}.npz", **modelo.matrizes())
json.dump(res, open(f"{nome}.json", "w"), indent=1)
