"""Aplica a projeção salva em melhor.npz usando só numpy (sem torch).
z = normalize(x + x @ W)            (tipo linear)
z = normalize(x + relu(x@W1+b1)@W2 + b2)   (tipo mlp)
"""
import numpy as np

def carregar_projecao(caminho="melhor.npz"):
    if str(caminho).endswith(".f32"):  # formato do app (web/config/projecao_linear*.f32): W 512x512 float32 little-endian, linha a linha
        W = np.fromfile(caminho, dtype="<f4"); n = int(round(len(W) ** 0.5))
        return {"tipo": np.array("linear"), "W": W.reshape(n, n)}
    d = np.load(caminho); return {k: d[k] for k in d.files}

def projetar(x, p):
    x = np.asarray(x, dtype=np.float32)
    x = x / np.linalg.norm(x, axis=-1, keepdims=True)
    if str(p["tipo"]) == "linear": z = x + x @ p["W"]
    else: z = x + np.maximum(x @ p["W1"] + p["b1"], 0) @ p["W2"] + p["b2"]
    return z / np.linalg.norm(z, axis=-1, keepdims=True)

if __name__ == "__main__":
    import torch, sys
    from comum import carregar
    X = carregar()[0][:1000]
    p = carregar_projecao(sys.argv[1] if len(sys.argv) > 1 else "melhor.npz")
    Z = projetar(X, p)
    ck = torch.load(sys.argv[1].replace(".npz", ".pt") if len(sys.argv) > 1 else "melhor.pt", weights_only=False)
    import torch.nn.functional as F
    W = ck["state_dict"]["W.weight"]
    Zt = F.normalize(torch.tensor(X) + torch.tensor(X) @ W.T, dim=1).numpy()
    print("diferença máx numpy vs torch:", np.abs(Z - Zt).max())
