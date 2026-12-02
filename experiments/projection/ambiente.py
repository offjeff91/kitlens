"""Banco, versão dos vetores e arquivo de dados, lidos do ambiente. Os padrões são os de sempre (CLIP B/32 no banco `kitlens`).
  PG_URL          postgres://postgres:kitlens@127.0.0.1:5434/kitlens   (migração B/16: .../kitlens_b16)
  VERSAO          0 = CLIP B/32 | 16 = CLIP B/16 (coluna referencias.versao)
  DADOS           .npz exportado por exportar_psql.py (padrão dados.npz; B/16: dados_b16.npz)
  BANCO_ESPERADO  se definido, quem escreve no banco aborta quando current_database() for outro (trava contra escrever em produção)
"""
import os

PG_URL = os.environ.get("PG_URL", "postgres://postgres:kitlens@127.0.0.1:5434/kitlens")
VERSAO = int(os.environ.get("VERSAO", "0"))
DADOS = os.environ.get("DADOS", "dados.npz")


def conectar(escrita=False):
    import psycopg2
    con = psycopg2.connect(PG_URL)
    cur = con.cursor()
    cur.execute("SELECT current_database()")
    banco = cur.fetchone()[0]
    con.rollback()  # fecha a transação da conferência (quem chama ainda pode mudar autocommit)
    esperado = os.environ.get("BANCO_ESPERADO")
    if escrita:
        print(f"banco de escrita: {banco} (versao {VERSAO})", flush=True)
        if esperado and banco != esperado:
            con.close()
            raise SystemExit(f"abortado: current_database() = {banco}, esperado {esperado}")
    return con
