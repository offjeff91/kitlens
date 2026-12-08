# kitlens

Identify a football shirt from a photo: which club, roughly which season, which sponsor and kit maker.

![kitlens: the home screen, a shirt recognised as Botafogo at 90.2% similarity, and a second shirt answered "not recognised" at 82.3%](media/demo.gif)

*Real output on the author's own two photos, each held out of the 88 other reference photos while it was
identified. The second answer is the system declining to guess: the shirt is also Botafogo, but no reference was
similar enough.*

kitlens is the identification core extracted from a private project (a collector's catalogue and shop). It is
**code with measured evidence**, not a product: there is no hosted demo, and the reference photos the numbers
below were measured on are **not distributed** (they belong to third parties). You bring your own labelled
photos; nothing has to be trained for a new club to be recognised.

```
photo ──> background removal ──> CLIP image embedding ──> nearest neighbours in PostgreSQL + pgvector ──> vote: club, then era
          (U²-Net, optional)     (frozen, ONNX, 512-d)     (HNSW, optional learned linear projection)
                                        │
                                        └─> sheet: OCR text matched against the club's sponsor table (fast)
                                                   and, only if something is missing, a local vision-language model (Ollama)
```

It **identifies, it does not authenticate**: when the closest labelled photo is not similar enough, the answer is
"not recognised" rather than the least unlikely club.

## Evidence

All numbers come from the private project's benchmark log and were measured there, on its reference base, on the
dates given. They are **not reproducible from this repository alone**, because the photos are not included. "Club"
means a club or a national team. Leave-one-out means the query photo is removed from the references before searching.

### Club, on the app's own benchmark

Protocol: leave-one-out against the whole reference base, up to 6 photos per club (seed 42), K = 10 neighbours,
queries restricted to photos that did **not** train the projection. Same 6,658 queries for every column.
Measured 2026-11-01 on 131,186 reference photos of 1,418 clubs.

| | CLIP B/32 + projection | CLIP B/16, raw | **CLIP B/16 + linear projection** |
|---|---|---|---|
| Club top-1 | 62.1% | 66.2% | **70.9%** |
| Club top-3 | 71.1% | 74.2% | **77.6%** |
| Era, given the right club (n = 5,847) | 36.1% | 37.0% | 38.0% |
| Clubs the projection saw in training (n = 4,359), top-1 | 68.1% | 71.9% | 77.2% |
| Clubs it never saw (n = 2,299), top-1 | 50.6% | 55.3% | 58.9% |

The number depends heavily on how many photos a club has (B/16 + projection, top-1): 1–3 photos 17.5% (n = 457),
4–7 45.8% (n = 441), 8–15 58.3% (n = 487), 16 or more 78.7% (n = 5,273). The sample takes the same number of
photos from every club, so small clubs weigh as much as big ones.

The similarity of the closest neighbour is a usable confidence signal: at or above 0.905 the top-1 is right 96.1%
of the time (n = 2,234); below 0.755, 12.3%. That is what the "not recognised" threshold is built on.

The configuration that shipped (same day, after 8,361 photos from sources that do not allow this use were removed
from the index, leaving 122,825 references; projection retrained without them; vote temperature 0.015): **top-1
70.8%, top-3 76.8%, era 37.8%** over 6,361 queries. At the 0.86 threshold it answers for 57.8% of the photos and
is right in 91.5% of those.

### Era: the known weak point

Given the right club, the exact season is right about half the time. On a different protocol (validation queries
against the training split of a fixed manifest, n = 5,242, measured 2026-11-02): **48.5% exact, 71.1% within one
year** with the projection in use; 48.1% and 70.4% with raw CLIP B/16. No linear projection improved it, including
one trained with other seasons of the same club as hard negatives. Label noise is part of it (the same season is
"2005" in one source and "2005-2006" in another). The two era figures (38% and 48%) come from different protocols
and should not be compared with each other.

### What was tried and not adopted

| Experiment (date) | Sample and protocol | Result | Decision |
|---|---|---|---|
| SigLIP 2 B/16 vs CLIP B/16, no projection (2026-11-02) | 7,994 photos, 250 clubs with 30+ photos, leave-one-out | club top-1 76.7% vs 74.7%; era 23.8% vs 22.0% | promising on the sample |
| SigLIP 2 B/16 + projection, full re-embedding (2026-11-02) | unseen clubs: 12,024 photos, 107 clubs; era: 5,242 queries; owner's own collection: 264 shirts, 24 clubs, never used for training or as references | unseen-club top-1 93.8% vs 92.6%; era 52.3% vs 48.5%; **owner's photos 61.0% vs 73.1%** | not promoted |
| Full fine-tuning of CLIP B/16 with per-field captions, FLYP + WiSE-FT α = 0.5 (2026-11-04) | unseen clubs n = 11,992; era n = 5,229; owner's photos n = 264; 24.9 h on CPU | unseen 93.7% vs 92.6%; era 52.6% vs 48.5%; **owner's photos 58.3% vs 73.1%** | not promoted |
| Tip-Adapter, kNN mixed with zero-shot text (2026-11-04) | seen n = 5,472; unseen n = 12,024 | at best +0.2 and +0.3 points | discarded |
| Doubling the projection's training set, 60k to 105k photos (2026-11-02) | manifest split | 87.1% vs 87.3% on seen clubs: no gain | linear projection has saturated |

The rule was: promote a model only if it gains on unseen clubs **and** on era **without losing** on the owner's
own photos, which are informal phone pictures rather than shop product shots. Both candidates that improved era
lost more than 12 points there.

Caveats recorded in the same log, which apply to the rows above:

- The "unseen clubs" column is a different, easier protocol than the app benchmark (leave-one-out among clubs
  held out of training, many photos per club); 92.6% and 70.9% are not the same question.
- A later audit (2026-11-05) found that the projection in use had seen 73 of the 107 "unseen" clubs when it was
  trained, before that split existed. A projection trained only on the split's training set scored 91.9% unseen /
  49.2% era / 70.8% on the owner's photos, close to the leaked baseline and still ahead of every candidate on the
  owner's photos, so no decision changed.
- A paired re-measurement on identical queries put the fine-tuned model's era gain at +3.3 points (52.6% vs
  49.3%), smaller than the table suggests; its loss on the owner's photos held (58.3% vs 73.5%).
- The owner's-photos set is small (264 shirts, 24 clubs) and dominated by one club.

### Speed, and one implementation finding

- Neighbour search in PostgreSQL (HNSW): 1.6–1.7 ms over 60,692 references (2026-10-31).
- Name search in the club catalogue: 10.9–11.3 ms over 4,034 clubs (same date).
- The ONNX runtime path used by the app resizes without antialiasing, while the reference vectors were computed in
  PyTorch: on 2,000 queries that cost 1.9 points of top-1 (68.5% vs 70.4%) and dropped coverage at the 0.86
  threshold from 57% to 39%. Preparing the image the way `transformers` does brings the cosine between the two to
  0.9999. That is what `CLIP_PREPARO=transformers` does in `Classificador.imagem_para_clip`.

## From fine-tuning to frozen embeddings

The project started as a proof of concept that **fine-tuned CLIP** on a handful of clubs
(`experiments/poc/`). That did not scale: with one sentence per club, cost grows with the
number of clubs, the model has to be retrained for each new one, and faced with an unknown club it picks the least
unlikely of the ones it knows. Fine-tuning on few clubs also damaged what CLIP knew about shirts in general.

What shipped instead: CLIP stays **frozen** and is used only as an embedder; the club comes from a
nearest-neighbour vote among labelled photos. On the proof-of-concept data (92 photos, 4 clubs, leave-one-out)
the neighbour vote reached 84.8% top-1 and 98.9% top-3, against 39.1% for CLIP with one sentence per club. Adding
a club is adding photos. The only thing trained later is a 512×512 linear projection on top of the frozen vectors
(`experiments/projection/`), worth +4.7 points of top-1 on B/16 in the table above. The later, larger fine-tuning
attempt is the "not promoted" row.

## What is in the repository

| Path | What |
|---|---|
| `web/` | Small Rails 8 app (no ActiveRecord, plain SQL): the "Identify" screen (upload, club, sheet, save as reference), "How it works", `POST /api/v1/identificar` |
| `web/app/services/classificador.rb` | CLIP as embedder through the `informers` gem (ONNX) |
| `web/app/services/vizinhos.rb`, `projecao.rb`, `banco.rb` | Neighbour search and vote in pgvector, the optional linear projection, schema |
| `web/app/services/filtro_camisa.rb`, `catalogo.rb` | "Is this a football shirt at all?" zero-shot filter; world club catalogue for suggestions and name search |
| `web/app/services/ficha_rapida.rb`, `ocr.rb`, `ficha_vlm.rb`, `cache_semantico.rb` | The sheet: OCR matched to the sponsor table, the local VLM fallback, and a semantic cache of analysed photos |
| `web/script/avaliar_vizinhos*.rb` | Leave-one-out evaluation on your own photos |
| `tools/recortar.py`, `tools/ocr_rapid.py` | Background removal (rembg / U²-Net) and OCR (RapidOCR) as small local HTTP servers |
| `experiments/projection/` | Training and evaluation of the linear projection (PyTorch), with the evaluation rule under test |
| `experiments/poc/` | The earlier proof-of-concept scripts, kept as a record |

Not included, on purpose: reference photos, the club list and catalogue data, sponsor tables, trained projection
weights and training lists, and any collector or scraper for third-party sites.

The code was extracted from a Portuguese-language project and keeps its identifiers, routes, JSON keys and
comments; everything a person reads on screen is in English. Short glossary:
`camisa` shirt · `time` / `clube` club · `época` era or season · `vizinhos` neighbours · `ficha` sheet ·
`patrocinador` sponsor · `fabricante` / `fornecedor` kit maker · `recorte` crop · `limiar` threshold ·
`referências` labelled reference photos · `não reconhecido` not recognised.

## Running it

Requirements: Ruby 3.3, libvips, PostgreSQL 16 with **pgvector 0.8 or newer** (the filtered search uses
`hnsw.iterative_scan`), Python 3.12 for the two helpers, and optionally Ollama for the VLM sheet.

```bash
# PostgreSQL with pgvector (the app's default URL)
docker run -d --name kitlens-pg -e POSTGRES_PASSWORD=kitlens -e POSTGRES_DB=kitlens \
  -p 127.0.0.1:5434:5432 pgvector/pgvector:pg16

# Python helpers: background removal and OCR (the app starts them itself if .venv exists)
python3.12 -m venv .venv && .venv/bin/pip install "rembg[cpu]" pillow rapidocr_onnxruntime

# The app
cd web && bundle install && bin/rails server        # http://localhost:3000
```

The CLIP model (about 600 MB) is downloaded by `informers` on first use. Without the Python helpers the photo is
used whole and the fast sheet is skipped; without Ollama (`ollama pull qwen2.5vl:7b`) the sheet is only what OCR,
the sponsor table and CLIP can fill in.

Configuration is by environment variables: `PG_URL`, `KITLENS_DATA`, `KITLENS_PYTHON`, `CLIP_MODELO`,
`CLIP_VERSAO`, `CLIP_PREPARO`, `PROJECAO_ARQUIVO`, `LIMIAR_PROJETADO`, `VIZINHOS_TEMPERATURA`, `OLLAMA_URL`,
`VLM_MODELO`, `API_TOKEN`. The defaults are CLIP ViT-B/32 without projection;
`web/config/modelo_b16.env.example` has the B/16 settings the numbers above were measured with.

The app is meant to run on your own machine. Its screens have no authentication; the API accepts local requests,
or any request carrying `X-Api-Token` when `API_TOKEN` is set. Do not expose it to the internet as it is.

### Building your own reference base

1. Put labelled photos under `data/camisas/<club>/[<era>/]` and list the clubs in `data/clubes.json`
   (layout in [`data/README.md`](data/README.md)). Use photos you have the right to use.
2. Optionally remove backgrounds: `.venv/bin/python tools/recortar.py --pasta data/camisas data/camisas_recortadas`.
3. Start the app: on boot it indexes what is new (`Vizinhos.sincronizar!`). Photos saved from the "Identify" screen
   become references immediately.
4. Optional club catalogue for suggestions and name search: load any list of clubs with
   `Catalogo.importar!([{ qid:, nome:, pais:, aliases:, relevancia: }])` and then `Catalogo.vetorizar!`. The
   original was built from Wikidata (CC0): football clubs with their labels, country, aliases and number of
   sitelinks as relevance.
5. Measure before trusting it: `cd web && bin/rails runner script/avaliar_vizinhos.rb` (leave-one-out, also
   calibrates the threshold), or `AMOSTRA=6 bin/rails runner script/avaliar_vizinhos_amostra.rb` on a large base.
6. Optional projection: export the vectors, train, write the weights and fill the projected column
   (`experiments/projection/`: `exportar_psql.py`, `treinar.py`, `salvar_projecao.py`, `gravar_no_banco.py`).

## Tests

```bash
cd web && bin/rails test                                          # Ruby suite
cd experiments/projection && python -m unittest test_comum -v    # evaluation rule (needs numpy and torch)
cd experiments/projection && python -m unittest test_aplicar -v  # applying the saved projection (numpy only, no torch)
```

The Ruby suite never touches the network, Ollama, CLIP or your data: disk goes to a temporary directory and the
heavy models are replaced by doubles. Only PostgreSQL is real: it uses the database `kitlens_teste` on the same
server (`PG_URL_TESTE` to change it; the name must end in `_teste`), created on demand and emptied before each test.

Status when this repository was extracted (2026-12-02):

- Ruby: 95 of 95 tests pass (395 assertions) on Ruby 3.3.4, PostgreSQL 17.8 and pgvector **0.8.1**, in Linux arm64
  containers. pgvector older than 0.8 fails the tests that search, because `hnsw.iterative_scan` does not exist there.
- Python: 6 of 6 tests pass.
- The app was started in development with an empty database and no photos: `/`, `/aprender` and `/up` answer 200, and
  `POST /api/v1/identificar` without a photo answers 400.
- Smoke test with real photos on macOS arm64 (Ruby 3.3.12, pgvector 0.8.1, the default CLIP B/32 without projection,
  background removal on). Photos of 4 clubs from the private project's early collection, which includes shop product
  shots and is not distributed: 72 as references, 18 held out as queries.
  This is a small, easy sample (few clubs, similar photos, the 10 Botafogo queries already cropped) and is **not
  comparable** with the numbers above.
  - Club top-1: 18 of 18. Above the 0.88 threshold: 11 of 18, all of them right.
  - Club removed from the references (Santos, Flamengo and Atlético Mineiro, one at a time): 7 of 8 queries answered
    "not recognised"; one Santos photo was wrongly recognised as Botafogo (similarity 0.909).
  - Era was unreliable: a shirt filed under 2024 got 1997 and 1996.
  - Sheet, 3 photos: OCR read the sponsor of the Botafogo shirt and the local VLM (about 20 s) filled in the kit maker.
    On a Flamengo shirt with no sponsor, the VLM answered "Betano" with high confidence, and the semantic cache then
    reused that wrong sheet for a similar photo. Check the sheet before saving it.
- The `pgvector/pgvector:pg16` image from the instructions above, as pulled on 2026-12-02 (PostgreSQL 16.16, pgvector
  0.8.7), with the app's default URL on macOS arm64 and Ruby 3.3.12: 95 of 95 Ruby tests pass, and the four HTTP
  checks above give the same answers. With only 7 references and no background removal, 2 of 2 real photos had the
  right club first but stayed below the 0.88 threshold (0.844 and 0.878), so the answer was "not recognised".
- Not exercised in this repository: CLIP B/16 with a trained projection, the configuration behind the published
  numbers.

## How this was built

Built with AI-assisted development, at the owner's direction: the owner set the goals, the product rules and the
evaluation protocol and made the promotion decisions; the code was written with an AI coding assistant.

## License

MIT, see [LICENSE](LICENSE). The licence covers the code in this repository only. Models are downloaded from their
own publishers under their own licences.
