"""Testes da régua de avaliação (comum.py): divisão por clube reproduzível e disjunta; kNN acerta o óbvio e ignora o que deve.
Rodar: cd experiments/projection && ../../.venv/bin/python -m unittest test_comum -v   (DADOS não é necessário)"""
import unittest, numpy as np
from comum import dividir, avaliar

def mundo(clubes=12, por=14, d=16, seed=0):
    rng = np.random.default_rng(seed)
    centros = rng.normal(size=(clubes, d)); centros /= np.linalg.norm(centros, axis=1, keepdims=True)
    X = np.concatenate([centros[c] + 0.05 * rng.normal(size=(por, d)) for c in range(clubes)])
    X /= np.linalg.norm(X, axis=1, keepdims=True)
    times = np.repeat([f"c{c:02d}" for c in range(clubes)], por)
    return X.astype(np.float32), times

class Divisao(unittest.TestCase):
    def test_reproduzivel(self):
        _, t = mundo()
        a, b = dividir(t, n_nao_vistos=3), dividir(t, n_nao_vistos=3)
        for k in a: self.assertTrue((a[k] == b[k]).all())

    def test_clubes_nao_vistos_ficam_fora_do_treino_e_da_validacao(self):
        _, t = mundo()
        d = dividir(t, n_nao_vistos=3)
        nv = set(t[d["nao_vistos"]])
        self.assertEqual(len(nv), 3)
        self.assertFalse(nv & set(t[d["treino"]]))
        self.assertFalse(nv & set(t[d["val"]]))

    def test_nenhuma_foto_em_dois_conjuntos(self):
        _, t = mundo()
        d = dividir(t, n_nao_vistos=3)
        todos = np.concatenate([d["treino"], d["val"], d["nao_vistos"]])
        self.assertEqual(len(todos), len(set(todos)))
        self.assertEqual(len(todos), len(t))

class Knn(unittest.TestCase):
    def test_clubes_bem_separados_acertam_quase_tudo(self):
        X, t = mundo()
        r = avaliar(X, t, X, t, mesma_base=True)
        self.assertGreater(r["top1"], 0.95)
        self.assertGreaterEqual(r["top3"], r["top1"])

    def test_a_propria_foto_nao_conta_como_vizinha(self):
        X, t = mundo(clubes=2, por=1)           # cada clube com uma foto só: sem a si mesma não há vizinho do próprio clube
        r = avaliar(X, t, X, t, mesma_base=True, k=1)
        self.assertEqual(r["top1"], 0.0)

    def test_quase_duplicata_e_ignorada(self):
        X, t = mundo(clubes=3, por=2)
        r = avaliar(X[:1], t[:1], X[:1].copy(), t[:1], dup=0.97, k=1)   # base = a própria foto: sim 1,0 >= dup, ignorada
        self.assertEqual(r["top1"], 0.0)

if __name__ == "__main__":
    unittest.main()
