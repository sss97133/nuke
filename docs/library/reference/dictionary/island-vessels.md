# Island vessels

Yachts heard by radio around St Barth, for the island guide. Schema `island` is private; the app reads
`public.v_island_vessel`. Rows are written only by the `public.island_land_*` functions (service role), and each cites
an `island.document`.

| Term | Grain | Meaning |
|---|---|---|
| `island.vessel` | one hull | Keyed by IMO number, or by MMSI when no IMO is broadcast. A name is never a key. |
| `island.vessel_position` | one fix | Kept near St Barth, plus the first fix after a departure. |
| `island.vessel_day` | hull × island day | `here` (at least one fix near St Barth) or `elsewhere` (heard, not here). No row means not heard, which is not "away". Holds no place. |
| `island.vessel_season` | hull × season range × source | What a publication reports. `at_least` is the number of seasons in the range it vouches for. Attached only when the IMO, the printed length, or a unique name heard here that week identifies the hull; else `held` with a reason. |
| `island.v_vessel_season` | one hull | Fold of cited seasons and `here` days. `seasons_at_least` is a floor. |
| Season | — | Named by its first year. A `here` day from November to April counts as that winter; May to October counts for none. |
| `year_marks` | one hull | 365 characters ending on `year_ends`: `h` here, `e` elsewhere, `.` not heard. |
| `island.vessel_profile` | one hull | Published facts, photos and charter offer. `pin_url` is the cut-out drawn on the map. |
| `island.vessel_model` | one hull | Her current 3D model, ours, made by measuring published photos: a USDZ in metres, a three-quarter picture for the pin and a picture from straight above (bow at the top) that covers `plan_length_m` × `plan_beam_m`. Held when `hull_length_m` (or `plan_length_m` when that is null) does not fit the published length, or the broadcast one when none is published. The plan picture counts a bowsprit or a lowered platform; the hull length does not. The view shows only `good` or `fair` ones measured on two photos or more. |
| `heading` | one fix | Degrees from true north the bow pointed. Null means not broadcast. |
| `charter_status` | one hull | Whether she is offered for charter by a published listing. It says nothing about who is aboard; no source does. |
