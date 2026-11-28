# Identity emblem sources and vector derivatives

`vehicle_identity_marks` remains the shared make/model/series/trim catalogue.
`vehicle_identity_mark_assets` adds immutable source files and derived artwork
to that owner. It is not a new vehicle-photo library or a replacement catalogue.
Every public vehicle can call `vehicle_identity_artwork(vehicle_id)`; absent
verified artwork returns an empty `marks` array. Private/deleted records are not
returned by this public reader. The catalogue can also be reused by authorized
private consumers through the existing identity-mark resolver.

Originals live byte-for-byte in content-addressed filenames under `nuke_frontend/public/stacks/makes/emblems/`.
The database records their stable public asset paths, SHA-256 hashes, dimensions,
source context and known source URL/capture clock. Unknown publishers, dates and
year applicability remain unknown. Local desktop paths are not database URLs.
These references were supplied for the catalogue; they do not prove installation
on a photographed vehicle. The existing `body_emblems_badges` table remains the
owner of per-piece physical observations.

Each vector cites its original source row and its transformation parameters.
The supplied SVGs contain actual paths, without embedded raster images, external
dependencies or substitute-font lettering. They preserve source colors on both
themes. Tracing is an interpretation of a photograph, not a factory drawing.
The paired K5 source uses its upper example; the separate GM Restoration Parts
label is outside the black bowtie crop. Complete originals remain retained.

To reproduce a derivative on macOS with the already installed Potrace 1.16:

```sh
node scripts/artwork/trace-emblem.mjs original.jpg output.svg options.json
node --test scripts/artwork/emblem-assets.test.mjs
bash scripts/ci/run-db-contracts.sh test_vehicle_identity_mark_assets.sql
```

The options (`crop`, negative-space `clear` seeds and label) and resulting method
parameters are in `manifest.json`. Compare the result to the original at intended
display sizes on light and dark backgrounds. The tracing script changes neither
the source bytes nor model/year testimony. It has no network, paid inference or
database write path.

Registration is explicit through `record_vehicle_identity_mark_asset(jsonb)`;
only the service role can execute it, and it has no direct table write grant.
The migration registers this initial reference set through that writer. Later
corrections append a new row with `supersedes_id`; existing records are immutable.
An exact repeated id is idempotent, while different evidence under that id fails.

The derivative-format extension admits `raster` cutouts and `font` revisions
through the same writer. Both cite an original `source` revision. Images retain
finite pixel dimensions; fonts have null pixel dimensions and declare the digest
of a same-stem provenance sidecar, traced/derived/designed glyph counts with at
least one source-derived glyph, and explicit supported
text in `method_parameters`. These are derived reference lettering, not certified
OEM typefaces. SQL checks the declared relationship, not the file bytes; intake
must verify the files and their digests. Registering the format does not select
it for any vehicle or role.
Run `bash scripts/ci/run-db-contracts.sh test_identity_artwork_derivative_formats.sql`
for the format, replay, unchanged-access, withdrawal and drift-refusal contracts.

Before registering new raster/font rows, verify the retained files with:

```sh
node scripts/artwork/verify-identity-artwork.mjs candidate-revisions.json receipt.json
node --test scripts/artwork/verify-identity-artwork.test.mjs
```

The input is an array of candidate revision records, including every original
parent and every image revision cited by a font glyph. Verification checks actual
SHA-256 bytes, image headers/dimensions, font headers, sidecar bytes and family,
glyph-origin counts, exact supported-text coverage, and unique keyed glyph-source
revisions. Unencoded ligatures retain provenance without inventing character
coverage. Paths cannot escape the retained public directory. The receipt records
those checks; it is not a database write, fitment decision, file publication or
registration permission. Complete SQL admission still belongs to the existing
service-only writer. Publish immutable, content-addressed copies before admission;
the retained working filenames are not a revision archive.

The existing `vehicle_identity_marks` catalogue has a source-keyed reference
class: canonical make, original artwork source, era/family/label, explicit
`public_reference`, reference state and supersession. Its service-only
`record_vehicle_identity_mark_reference` writer preserves immutable references.
These records have `vetted=false` and no speculative SVG/style/color defaults;
the legacy vetted resolver excludes them. A separate SELECT policy exposes only
the explicitly public complete class, leaving legacy unvetted rows hidden.

`vehicle_identity_artwork_bindings` assigns a shared derivative to an exact
vehicle. The derivative's `identity_mark_id` supplies its source-linked role and
scope; the binding cannot supply or override make/model/year/label applicability.
Its service-only registrar refuses mismatched roles, originals, vehicles and
retired sources. Multiple eligible current assignments return `conflict` and no
winner. Catalogue, derivative, original and assignment supersession/withdrawal
all remove affected choices. The reader preserves legacy marks and adds a
qualified `presentation` contract. Canonical model ambiguity remains unresolved.

Once a vehicle has binding history, `presentation.managed` stays true even when
all its selections are missing or withdrawn. Consumers must not reopen local
catalogue selection for that subject. The web profile uses these selected
revisions and retains readable names and exploration actions on failure. Visible
profiles refresh on foreground and at a bounded one-minute interval; responses
from an older request cannot restore an older selection.

This first binding contract admits only year/make/model image derivatives.
Multi-input font provenance, observed vehicle decals, engine/component identity,
cohort-wide applicability and native consumers remain separate open work. A
catalogue reference is never a factory identity or installed-part assertion.

Artwork usability and applicability are separate. The legacy mark path requires
its existing vetted match. The reference-presentation path requires its own
source-keyed catalogue role/scope and explicit exact-vehicle assignment. Both
require usable images and current original sources. A reference label never
establishes a factory trim, engine or installed badge. Fleet coverage is unmeasured;
unmigrated profiles still use the compatibility catalogue and remain open work.
