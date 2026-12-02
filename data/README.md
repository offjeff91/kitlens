# data/

Everything the app learns from lives here and **none of it is distributed with the repository**: the reference
photos behind the published numbers belong to third parties. You bring your own.

```
data/
  clubes.json                         { "botafogo": "Botafogo", ... }   folder -> display name
  clubes_catalogo.json                { "botafogo": "Q80958", ... }     folder -> Wikidata id (optional)
  camisas/<club>/*.jpg                labelled reference photos of a club
  camisas/<club>/<era>/*.jpg          photos of one era: 1986/ or 1987-1994/
  camisas_recortadas/...              same tree, background removed (tools/recortar.py --pasta)
  conhecimento/<club>/patrocinios.md  sponsor table for the fast sheet (optional)
```

Set `KITLENS_DATA=/somewhere/else` to keep it outside the checkout.

Sponsor table format (one row per year; `—` = no sponsor, `?` = unknown, `/` = supplier changed mid-year):

```
| Ano | Patrocinador na camisa | Fornecedor |
|---|---|---|
| 2001 | Example Bank, Example Air | Brand A / Brand B |
| 2002 | — | Brand B |
```

Only use photos you have the right to use.
