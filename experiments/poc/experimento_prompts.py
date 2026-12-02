"""Prompts de texto para o CLIP: curto vs enriquecido com cores do clube (e estouro dos 77 tokens).
Uso: python3 experimento_prompts.py  -> imprime tabela e grava docs/experimentos/prompts-clip.json"""
import json, os, glob, random, collections
import numpy as np, torch
from PIL import Image
from transformers import CLIPModel, CLIPProcessor

random.seed(0); torch.manual_seed(0)
ID = "openai/clip-vit-base-patch32"
model = CLIPModel.from_pretrained(ID).eval(); proc = CLIPProcessor.from_pretrained(ID)
nomes = json.load(open("clubes.json"))
PAL = {"white":(245,245,245),"black":(20,20,20),"red":(200,30,40),"blue":(30,60,170),"light blue":(110,180,230),
       "navy":(15,25,80),"green":(30,130,60),"yellow":(240,210,40),"orange":(240,130,30),"grey":(130,130,130),
       "purple":(100,40,130),"maroon":(110,20,40),"pink":(240,150,180),"brown":(110,70,40)}
pal = np.array(list(PAL.values()), float); pn = list(PAL)

def cores(path):
    a = np.asarray(Image.open(path).convert("RGB").resize((64,64)), float).reshape(-1,3)
    b = np.asarray(Image.open(path).convert("RGB").resize((64,64)), float)
    bg = np.median(np.concatenate([b[0],b[-1],b[:,0],b[:,-1]]), axis=0)
    m = np.linalg.norm(a-bg,axis=1) > 40
    if m.mean() < .1: m[:] = True
    d = np.linalg.norm(a[m][:,None]-pal[None],axis=2).argmin(1)
    return collections.Counter(pn[i] for i in d)

clubes = []
for t in os.listdir("camisas_recortadas"):
    fs = sorted(glob.glob(f"camisas_recortadas/{t}/**/*.jpg", recursive=True))
    if len(fs) >= 30 and t in nomes: clubes.append((t, fs))
random.shuffle(clubes); clubes = clubes[:150]
ref, test = {}, {}
for t, fs in clubes:
    random.shuffle(fs); ref[t] = fs[:8]; test[t] = fs[8:16]

def emb_img(paths):
    out = []
    for i in range(0, len(paths), 32):
        ims = [Image.open(p).convert("RGB") for p in paths[i:i+32]]
        with torch.no_grad(): e = model.get_image_features(**proc(images=ims, return_tensors="pt")); e = getattr(e, 'pooler_output', e)
        out.append(torch.nn.functional.normalize(e, dim=-1))
    return torch.cat(out)

def emb_txt(txts):
    out = []
    for i in range(0, len(txts), 64):
        x = proc.tokenizer(txts[i:i+64], padding=True, truncation=True, max_length=77, return_tensors="pt")
        with torch.no_grad(): e = model.get_text_features(**x); e = getattr(e, 'pooler_output', e)
        out.append(torch.nn.functional.normalize(e, dim=-1))
    return torch.cat(out)

T = [t for t, _ in clubes]
tp = [p for t in T for p in test[t]]; ty = np.array([i for i, t in enumerate(T) for _ in test[t]])
X = emb_img(tp)
rp = [p for t in T for p in ref[t]]; ry = np.array([i for i, t in enumerate(T) for _ in ref[t]])
R = emb_img(rp)

top = {}
for t in T:
    c = sum((cores(p) for p in ref[t]), collections.Counter()); tot = sum(c.values())
    top[t] = [k for k, v in c.most_common(3) if v/tot > .12][:3] or ["white"]
top2 = {t: ([c for c in top[t] if c not in ("grey","pink","brown")][:2] or ["white"]) for t in T}
def lista(cs): return " and ".join(cs)

def acc(txts, ens=None):
    W = emb_txt(txts)
    if ens is not None: W = torch.nn.functional.normalize(W + emb_txt(ens), dim=-1)
    return float(((X @ W.T).argmax(1).numpy() == ty).mean())

N = [nomes[t] for t in T]
res = {"clubes": len(T), "fotos_teste": len(tp), "acaso": round(1/len(T), 4)}
res["A curto: a photo of a {nome} football shirt"] = acc([f"a photo of a {n} football shirt" for n in N])
res["A2 so o nome"] = acc(N)
res["B cores: a photo of a {cores} {nome} football shirt"] = acc([f"a photo of a {lista(top[t])} {n} football shirt" for t, n in zip(T, N)])
res["B2 cores 2 primeiras"] = acc([f"a photo of a {lista(top[t][:2])} {n} football shirt" for t, n in zip(T, N)])
res["B3 cores sem cinza/rosa/marrom, 2 primeiras"] = acc([f"a photo of a {lista(top2[t])} {n} football shirt" for t, n in zip(T, N)])
res["C ensemble A+B"] = acc([f"a photo of a {n} football shirt" for n in N], [f"a photo of a {lista(top[t])} {n} football shirt" for t, n in zip(T, N)])
# frase longa com enchimento: mostra o corte aos 77 tokens (clube no fim some)
fill = "a high quality studio photo of a vintage retro replica soccer jersey with sponsor logo and manufacturer badge, flat lay on white background, "
res["D longa, nome no fim (corta)"] = acc([fill + f"{n} football shirt" for n in N])
res["D2 longa, nome no inicio"] = acc([f"{n} football shirt, " + fill for n in N])
fill2 = fill * 3
res["E ~90 tokens de enchimento, nome no fim (corta de verdade)"] = acc([fill2 + f"{n} football shirt" for n in N])
res["E2 ~90 tokens de enchimento, nome no inicio"] = acc([f"{n} football shirt, " + fill2 for n in N])
# contexto: imagem->imagem (kNN com 8 refs por clube)
S = X @ R.T
res["ref: kNN imagem (8 refs/clube)"] = float((torch.tensor(ry)[S.argmax(1)].numpy() == ty).mean())
ntok = lambda s: len(proc.tokenizer(s)["input_ids"])
res["tokens"] = {"A": ntok(f"a photo of a {N[0]} football shirt"), "D": ntok(fill + "x"), "E": ntok(fill2 + "x")}
res["exemplo_cores"] = {nomes[t]: top[t] for t in T[:8]}
json.dump(res, open("docs/experimentos/prompts-clip.json", "w"), indent=1, ensure_ascii=False)
for k, v in res.items(): print(k, "->", v if not isinstance(v, float) else f"{100*v:.1f}%")
