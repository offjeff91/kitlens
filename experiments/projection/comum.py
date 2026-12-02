"""Divisão dos dados e avaliação kNN (mesma regra do app)."""
import numpy as np, torch
from ambiente import DADOS

SEED = 42
K = 10
TEMP = 0.03
DUP = 0.97
LIMIAR_APP = 0.88

def carregar(caminho=None):
    d = np.load(caminho or DADOS)
    return d["X"], d["times"], d["epocas"], d["arquivos"]

def dividir(times, n_nao_vistos=100, frac_val=0.2, seed=SEED):
    """Retorna dict com índices: treino, val (clubes vistos), nao_vistos."""
    rng = np.random.default_rng(seed)
    clubes, cont = np.unique(times, return_counts=True)
    elegiveis = clubes[cont >= 10]
    nao_vistos = set(rng.choice(elegiveis, n_nao_vistos, replace=False))
    idx_nv = np.where(np.isin(times, list(nao_vistos)))[0]
    treino, val = [], []
    for c in clubes:
        if c in nao_vistos: continue
        idx = np.where(times == c)[0]
        rng.shuffle(idx)
        n_val = int(round(len(idx) * frac_val)) if len(idx) >= 5 else 0
        val.extend(idx[:n_val]); treino.extend(idx[n_val:])
    return dict(treino=np.array(sorted(treino)), val=np.array(sorted(val)), nao_vistos=idx_nv)

def avaliar(Zq, yq, Zr, yr, mesma_base=False, k=K, temp=TEMP, dup=DUP, bloco=2048):
    """kNN cosseno com voto ponderado exp((sim-melhor)/temp).
    mesma_base=True: leave-one-out (consulta está na base; exclui a si mesma).
    Vizinhos com cos >= dup são ignorados (quase-duplicatas).
    Retorna top1, top3, fração com melhor sim < 0.88, e vetor de melhores sims."""
    Zq = torch.as_tensor(Zq, dtype=torch.float32); Zr = torch.as_tensor(Zr, dtype=torch.float32)
    Zq = torch.nn.functional.normalize(Zq, dim=1); Zr = torch.nn.functional.normalize(Zr, dim=1)
    clubes = np.unique(yr); cmap = {c: i for i, c in enumerate(clubes)}
    yr_i = torch.as_tensor([cmap[c] for c in yr])
    top1 = top3 = 0; melhores = []; acerto1 = np.zeros(len(Zq), bool); acerto3 = np.zeros(len(Zq), bool)
    n = len(Zq)
    for i0 in range(0, n, bloco):
        S = Zq[i0:i0+bloco] @ Zr.T
        if mesma_base:
            ar = torch.arange(i0, min(i0+bloco, n))
            S[torch.arange(len(ar)), ar] = -2
        S[S >= dup] = -2
        sims, idx = S.topk(k, dim=1)
        melhor = sims[:, :1]
        w = torch.exp((sims - melhor) / temp) * (sims > -1)  # vizinho descartado (-2: a própria foto, quase-duplicata) não vota, nem quando faltam vizinhos válidos
        lab = yr_i[idx]
        votos = torch.zeros(len(sims), len(clubes)).scatter_add_(1, lab, w)
        rank = votos.argsort(dim=1, descending=True)[:, :3].numpy()
        for j in range(len(rank)):
            y = yq[i0 + j]
            cand = [clubes[r] for r in rank[j] if votos[j, r] > 0]
            if cand and cand[0] == y: top1 += 1; acerto1[i0+j] = True
            if y in cand: top3 += 1; acerto3[i0+j] = True
        melhores.append(melhor.squeeze(1).numpy())
    melhores = np.concatenate(melhores)
    # macro: média por clube (cada clube pesa igual, como na amostra de 6 fotos/clube do app)
    m1 = np.mean([acerto1[yq == c].mean() for c in np.unique(yq)])
    m3 = np.mean([acerto3[yq == c].mean() for c in np.unique(yq)])
    # top1 "do app": acerto E melhor sim >= limiar (abaixo do limiar o app diz "não reconheci")
    t1_lim = (acerto1 & (melhores >= LIMIAR_APP)).mean()
    return dict(top1=top1/n, top3=top3/n, macro1=m1, macro3=m3, top1_lim=t1_lim, abaixo=(melhores < LIMIAR_APP).mean(), melhores=melhores)

def avaliar_particoes(Z, times, div):
    """Clubes vistos: consultas = val, base = treino. Não vistos: leave-one-out dentro deles."""
    tr, va, nv = div["treino"], div["val"], div["nao_vistos"]
    r_v = avaliar(Z[va], times[va], Z[tr], times[tr])
    r_nv = avaliar(Z[nv], times[nv], Z[nv], times[nv], mesma_base=True)
    return r_v, r_nv

def fmt(r):
    return (f"top1={100*r['top1']:.1f}% top3={100*r['top3']:.1f}% | macro top1={100*r['macro1']:.1f}% "
            f"top3={100*r['macro3']:.1f}% | top1&sim>=0.88={100*r['top1_lim']:.1f}% | <0.88={100*r['abaixo']:.1f}%")
