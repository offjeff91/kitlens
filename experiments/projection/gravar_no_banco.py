"""Grava em referencias.vetor_p a projeção do vetor original de cada foto que ainda não tem. Retomável e idempotente.
Depois de retreinar a projeção: regrave o .f32 em web/config e rode com --tudo para refazer todas as linhas.
  .venv/bin/python gravar_no_banco.py [--tudo]                       # B/32: melhor.npz no banco kitlens
  PG_URL=.../kitlens_b16 VERSAO=16 BANCO_ESPERADO=kitlens_b16 PROJECAO=../../web/config/projecao_linear_b16.f32 \\
    .venv/bin/python gravar_no_banco.py                                # B/16
PROJECAO aceita .npz (saída do treinar.py) ou .f32 (o arquivo que o app lê); ver ambiente.py para as outras variáveis.
"""
import os, sys, time, numpy as np
from psycopg2.extras import execute_values
from aplicar import carregar_projecao, projetar
from ambiente import conectar, VERSAO

tudo = "--tudo" in sys.argv
p = carregar_projecao(os.environ.get("PROJECAO", "melhor.npz"))
con = conectar(escrita=True)
con.autocommit = False
cur = con.cursor()
cur.execute("SELECT arquivo, vetor::text FROM referencias WHERE versao = %s" + ("" if tudo else " AND vetor_p IS NULL") + " ORDER BY arquivo", (VERSAO,))
linhas = cur.fetchall()
print(f"{len(linhas)} fotos para projetar ({os.environ.get('PROJECAO', 'melhor.npz')})", flush=True)
t0 = time.time()
for i in range(0, len(linhas), 2000):
    lote = linhas[i:i + 2000]
    X = np.stack([np.fromstring(v.strip("[]"), sep=",", dtype=np.float32) for _, v in lote])
    Z = projetar(X, p)
    execute_values(cur, "UPDATE referencias r SET vetor_p = v.z::vector FROM (VALUES %s) AS v(a, z) WHERE r.arquivo = v.a",
                   [(a, "[" + ",".join(f"{x:.7g}" for x in z) + "]") for (a, _), z in zip(lote, Z)])
    con.commit()
    print(f"  {min(i + 2000, len(linhas))}/{len(linhas)} ({time.time() - t0:.0f}s)", flush=True)
con.close()
print("pronto")
