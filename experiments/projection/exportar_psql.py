"""Exporta as referências para .npz pelo `psql` (sem psycopg2). PG_URL, VERSAO e DADOS no ambiente.
  PG_URL=.../kitlens_b16 VERSAO=16 DADOS=dados_b16_novo.npz .venv/bin/python exportar_psql.py"""
import numpy as np, subprocess, time as t, io
from ambiente import VERSAO, DADOS, PG_URL

t0 = t.time()
sql = f"COPY (SELECT arquivo, time, coalesce(epoca,''), vetor::text FROM referencias WHERE versao = {VERSAO} AND time IS NOT NULL ORDER BY arquivo) TO STDOUT"
saida = subprocess.run(["psql", PG_URL, "-Atc", sql], capture_output=True, text=True, check=True, env={"LC_ALL": "C", "PATH": "/usr/bin:/bin"}).stdout
arquivos, times, epocas, vets = [], [], [], []
for linha in saida.splitlines():
    arq, tm, ep, v = linha.split("\t")
    arquivos.append(arq); times.append(tm); epocas.append(ep)
    vets.append(np.array(v.strip("[]").split(","), dtype=np.float32))
X = np.stack(vets).astype(np.float32)
X /= np.linalg.norm(X, axis=1, keepdims=True)
np.savez(DADOS, X=X, times=np.array(times), epocas=np.array(epocas), arquivos=np.array(arquivos))
print(f"{PG_URL.rsplit('/', 1)[-1]} versao={VERSAO} -> {DADOS}: {X.shape} vetores, {len(set(times))} clubes, {t.time()-t0:.1f}s")
