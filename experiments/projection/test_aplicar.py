"""Testes de aplicar.py (só numpy, sem torch nem arquivos de dados): arrays sintéticos."""
import os, tempfile, unittest, numpy as np
from aplicar import projetar, carregar_projecao

def _x(n=5, d=8, seed=0):
    return np.random.default_rng(seed).normal(size=(n, d)).astype(np.float32)

def _normalizar(x):
    return x / np.linalg.norm(x, axis=-1, keepdims=True)

class TestProjetar(unittest.TestCase):
    def test_linear_com_W_zero_so_normaliza(self):
        x = _x(); d = x.shape[1]
        p = {"tipo": np.array("linear"), "W": np.zeros((d, d), dtype=np.float32)}
        z = projetar(x, p)
        # z = normalize(x + 0) = normalize(x), e normalize(normalize(x)) = normalize(x)
        np.testing.assert_allclose(z, _normalizar(x), atol=1e-6)

    def test_vetor_ja_normalizado_fica_igual(self):
        x = _normalizar(_x()); d = x.shape[1]
        p = {"tipo": np.array("linear"), "W": np.zeros((d, d), dtype=np.float32)}
        np.testing.assert_allclose(projetar(x, p), x, atol=1e-6)

    def test_saida_normalizada_forma_e_dtype(self):
        x = _x(n=7, d=8); d = 8
        W = np.random.default_rng(1).normal(scale=0.1, size=(d, d)).astype(np.float32)
        z = projetar(x, {"tipo": np.array("linear"), "W": W})
        self.assertEqual(z.shape, x.shape)
        self.assertEqual(z.dtype, np.float32)
        np.testing.assert_allclose(np.linalg.norm(z, axis=-1), 1.0, atol=1e-5)

    def test_aceita_um_vetor_so(self):
        d = 8
        z = projetar(_x(n=1, d=d)[0], {"tipo": np.array("linear"), "W": np.zeros((d, d), np.float32)})
        self.assertEqual(z.shape, (d,))
        self.assertAlmostEqual(float(np.linalg.norm(z)), 1.0, places=5)

    def test_mlp_zerado_equivale_a_identidade(self):
        x = _x(); d = x.shape[1]; h = 4
        p = {"tipo": np.array("mlp"), "W1": np.zeros((d, h), np.float32), "b1": np.zeros(h, np.float32),
             "W2": np.zeros((h, d), np.float32), "b2": np.zeros(d, np.float32)}
        np.testing.assert_allclose(projetar(x, p), _normalizar(x), atol=1e-6)

    def test_mlp_saida_normalizada(self):
        x = _x(); d = x.shape[1]; h = 4; r = np.random.default_rng(2)
        p = {"tipo": np.array("mlp"), "W1": r.normal(size=(d, h)).astype(np.float32), "b1": np.ones(h, np.float32),
             "W2": r.normal(size=(h, d)).astype(np.float32), "b2": np.zeros(d, np.float32)}
        z = projetar(x, p)
        self.assertEqual(z.shape, x.shape)
        np.testing.assert_allclose(np.linalg.norm(z, axis=-1), 1.0, atol=1e-5)

class TestCarregar(unittest.TestCase):
    def test_f32_le_matriz_quadrada(self):
        W = np.arange(16, dtype="<f4").reshape(4, 4)
        with tempfile.TemporaryDirectory() as t:
            c = os.path.join(t, "w.f32"); W.tofile(c)
            p = carregar_projecao(c)
        self.assertEqual(str(p["tipo"]), "linear")
        np.testing.assert_array_equal(p["W"], W)

    def test_npz_ida_e_volta(self):
        W = np.eye(3, dtype=np.float32)
        with tempfile.TemporaryDirectory() as t:
            c = os.path.join(t, "m.npz"); np.savez(c, tipo=np.array("linear"), W=W)
            p = carregar_projecao(c)
        self.assertEqual(str(p["tipo"]), "linear")
        np.testing.assert_array_equal(p["W"], W)

if __name__ == "__main__":
    unittest.main()
