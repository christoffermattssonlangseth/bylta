# Bylta: Bayesian decision support for dressing preschool children around 0 °C

LaTeX source of the paper describing Bylta's statistical model.

- `main.tex`: the paper (figures are pgfplots, drawn from `data/`)
- `refs.bib`: references, exported from the Lunta library (collection "Bylta paper"); all 22 checked against Crossref
- `data/`: simulation output, produced by the real engine

Reproduce:

```sh
cd ../ByltaKit && swift run -c debug ByltaSim ../paper/data   # ~6 min; ONLY=e3 runs one experiment
cd ../paper && tectonic -X compile main.tex                     # → main.pdf
```

For arXiv, upload `main.tex`, `refs.bib`, the generated `main.bbl` and `data/` (pgfplots reads the CSVs at compile time).
