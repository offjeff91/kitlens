"""Write a trained linear projection in the format the Rails app reads.

  python salvar_projecao.py linear_b16_lam1.0.npz ../../web/config/projecao_linear_b16.f32

The .f32 file is W (512x512, float32 little-endian, row by row); the app computes z = normalize(x + x @ W).
Point the app at it with PROJECAO_ARQUIVO=config/projecao_linear_b16.f32, then fill referencias.vetor_p with
gravar_no_banco.py. Trained weights are not distributed with this repository.
"""
import sys

import numpy as np

from aplicar import carregar_projecao, projetar

origem, destino = sys.argv[1], sys.argv[2]
p = carregar_projecao(origem)
assert str(p["tipo"]) == "linear" and p["W"].shape == (512, 512), "only the 512x512 linear projection is read by the app"
np.ascontiguousarray(p["W"], dtype="<f4").tofile(destino)

# Round trip: the file just written must project exactly like the .npz
x = np.random.default_rng(42).standard_normal((20, 512)).astype(np.float32)
print("max |f32 - npz| =", float(np.abs(projetar(x, carregar_projecao(destino)) - projetar(x, p)).max()), "->", destino)
