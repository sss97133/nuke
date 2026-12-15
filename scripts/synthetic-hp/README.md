# Synthetic horsepower — engine-identity v2 analysis scripts

Skylar's term: a *synthetic* value is inferred, carries provenance class `synthetic`, and is only used once its
measured accuracy passes a gate. These scripts reproduce the v2 measurement for the `engine_identity` spec
(listing text as weak labels for photos; image, OCR and VIN evidence fused over a make/model/year prior).
They run on a CPU box. Nothing here writes a vehicle value: a prediction reaches `vehicle_synthetic_specs`
only for a model whose accuracy row is `justified`, and v2 has written 0 predictions.

Design doc for the next lever: [pre1981_vin_engine_design.md](pre1981_vin_engine_design.md) (pre-1981 VIN engine codes).

## Where results land (accuracy ledger, migration `20261209165500_synthetic_specs_v1.sql`)

| Table | Holds |
|---|---|
| `synthetic_spec_models` | one row per `model_version` (embedder, classifier, label source, params, notes) |
| `synthetic_spec_accuracy` | measured accuracy per model version: `metrics`, `baseline` (the prior), `conf_threshold`, `justified`, `gate_rule`, `label_provenance` |
| `vehicle_synthetic_specs` | predictions; stays empty until an accuracy row is `justified` |

v2 model versions (2026-12-15): `synth-engine-v2-ocr-ebay`, `-ocr-badge`, `-ocr-combined`, `synth-engine-l14-v2`,
`synth-engine-v2-vin-decode`. Only the VIN-decode fusion passes the 90% gate (confidence >= 0.70: 94.1% on 85 of 206
holdout vehicles vs 71.8% for the prior on the same vehicles); it covers 1981+ VINs, so the pre-1981 gap is the design doc.
The scripts print the numbers; a measurement enters the ledger only through \`record_synthetic_accuracy()\` (below).

## Recording a measurement

\`justified\` is not a value you write: the ledger computes it (\`synthetic_accuracy_gate()\`, rule \`v1\` in \`synthetic_spec_gate_rules\`):
accuracy at the threshold >= 0.90, on >= 30 vehicles, and >= 0.05 above the baseline on the same vehicles. Direct inserts, updates and
deletes are refused for every role; \`service_role\` and the owner call the function:

\`\`\`sql
SELECT id, justified FROM public.record_synthetic_accuracy(
  p_model_version   => 'synth-engine-v2-vin-decode',   -- must exist in synthetic_spec_models for this spec
  p_spec            => 'engine_identity',
  p_n_vehicles      => 206,                            -- holdout size
  p_metrics         => '{"top1_all": {...}, "at_threshold": {"thr": 0.7, "n": 85, "acc": 0.941}}',
  p_baseline        => '{"at_threshold": {"thr": 0.7, "n": 85, "acc": 0.718}}',   -- the prior on the SAME 85 vehicles
  p_conf_threshold  => 0.7,
  p_label_provenance=> 'listing_text_stated',          -- required: what the holdout truth is
  p_notes           => 'why this run');
\`\`\`

\`metrics\` and \`baseline\` may carry any other keys (threshold tables, top-1 by tier); the gate reads only \`at_threshold\` (\`thr\`, \`n\`, \`acc\`),
and \`thr\` must equal \`p_conf_threshold\`. Missing or mismatched numbers record the row as not justified; they never raise. The newest row
per (model, spec) decides whether \`vehicle_synthetic_specs\` accepts a write, so a later failing measurement revokes an earlier pass and a
later passing one reinstates it. Contract: \`supabase/sql/test_synthetic_accuracy_gate.sql\`.

## Environment

* `SUPABASE_SECRET_KEY` — read from the environment by `rest.py` (never put a key in a file). Project `qkgaybvrernstplzjaam`.
* Python 3.11+: `numpy scikit-learn requests pillow torch open_clip_torch rapidocr-onnxruntime`. Use a virtualenv; do not commit it.
* Run from a scratch working directory: scripts read and write their data files (`*.json`, `*.jsonl`, `*.npy`) in the current
  directory. Those files are not committed.

## Reproduce v2

```bash
S=<repo>/scripts/synthetic-hp; mkdir -p work && cd work
python $S/collect_images.py            # engine_bay_images.json: vehicle_images in zone mech_engine_bay (id-range slices)
python $S/collect_vehicles.py          # engine_bay_vehicles.json: the vehicles those images belong to
python $S/label.py                     # labels.json: engine/hp parsed from listing text (card_listing_specs / card_listing_horsepower)
python $S/pull_badges.py               # ocr_set_badge.json: detail_badge images for labelled vehicles
python $S/select_ocr_set.py engine_bay_images.json ocr_set_engine_bay.json   # 12,050 engine-bay images, 1,423 vehicles
python $S/select_ocr_set.py ocr_set_badge.json ocr_set_badge6.json 6         # badge zone, <= 6 per vehicle
# image embeddings (sel_labelled.json = ids of images of labelled vehicles; <=100 images per vehicle)
python $S/embed_sel.py ViT-B-32 laion2b_s34b_b79k
python $S/embed_sel.py ViT-L-14 laion2b_s32b_b82k
# OCR, four workers per image set (worker W of N)
for w in 0 1 2 3; do python $S/ocr_run.py $w 4 ocr_set_engine_bay.json & done; wait   # writes ocr_ocr_set_engine_bay_<w>.jsonl
for w in 0 1 2 3; do python $S/ocr_run.py $w 4 ocr_set_badge6.json & done; wait
python $S/ocr_eval.py 'ocr_ocr_set_*'  # token precision by tier (1 explicit unit, 2 famous bare number, 3 bare x.y)
# score: holdout = md5(vehicle_id) % 4 == 0
python $S/score_v2.py ViT-L-14_laion2b_s32b_b82k 'ocr_ocr_set_engine_bay_*.jsonl' 'ocr_ocr_set_badge6_*.jsonl'
python $S/vin_fusion.py ViT-L-14_laion2b_s32b_b82k   # needs holdout_vin.json and vin_decode_hits.json (vin_decoded_data rows for the holdout VINs)
```

`score_v2.py` prints top-1 accuracy for image, prior, image*prior, OCR*prior and all-evidence on the holdout, the OCR coverage,
and a threshold table comparing each fused confidence with the prior on the same vehicles. `ocr_tokens.py` holds the cited
cubic-inch to litre dictionary and the tiers; `common.py` normalises an engine string to a class such as `5.7L V8`.

## Files

| Script | Role |
|---|---|
| `rest.py` | PostgREST/RPC helper; key from env |
| `collect_images.py`, `collect_vehicles.py`, `pull_badges.py`, `slice_zones.py` | slice the image and vehicle population (zone-labelled images, a 1/64 id-space slice) |
| `select_ocr_set.py` | the OCR image set: labelled vehicles, no duplicates, people or expiring URLs |
| `label.py` | weak labels from listing text through the existing card_listing_* RPCs |
| `common.py`, `ocr_tokens.py` | engine-class normaliser; OCR token extractor and displacement dictionary |
| `embed_sel.py` | open_clip embeddings and zero-shot zone scores (keeps engine-bay and detail frames) |
| `ocr_run.py`, `ocr_eval.py` | CPU OCR of an image set; token precision by tier |
| `score_v2.py`, `vin_fusion.py` | holdout scoring; VIN-decode fusion |

Gate: nothing feeds a card zone until the ledger shows an accuracy that passes the gate on a holdout, with the prior as the baseline.
