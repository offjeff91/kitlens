# Proof-of-concept scripts (earlier experiment, kept as a record)

Nothing here is used by the app in `web/`. These are the steps that led to it, unchanged apart from where they live:

| Script | What it tried |
|---|---|
| `classificar.py` | Plain ImageNet ViT classifier on a jersey photo (the starting point: it has no idea about clubs) |
| `camisa_zeroshot.rb` | CLIP zero-shot: one sentence per club |
| `camisa_fewshot.rb` | CLIP image embeddings + a few labelled examples per club |
| `camisa_finetuned.rb` | Inference with a CLIP fine-tuned on a handful of clubs (the training script and weights are not in this repository) |
| `experimento_modelos.py`, `experimento_loo_modelos.py`, `experimento_proj_modelos.py` | Backbone comparisons (B/32, B/16, ...) with and without a linear projection |
| `experimento_prompts.py` | Prompt wording for zero-shot |

They expect to be run from a directory that holds `clubes.json`, `camisas/` and `camisas_recortadas/` (see
`data/README.md`); the Python ones write their result JSON to `docs/experimentos/` under that directory, which you
have to create. They were not re-run for this extraction.
