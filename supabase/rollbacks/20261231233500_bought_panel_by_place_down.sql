-- Undo of 20261231233500_bought_panel_by_place: the two functions get back the texts they had before it, and the table goes. The rule for
-- rocker panels goes with it; questions already asked keep their answers, and an answer that counts keeps counting.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.receipt_part_next_frames(p_vehicle_id uuid, p_max_images integer DEFAULT 8, p_max_rounds integer DEFAULT 3,
  p_least_words integer DEFAULT 2, p_least_share numeric DEFAULT 0.6, p_window_days integer DEFAULT 90)
 RETURNS TABLE(item_id uuid, link_id uuid, state text, round integer, image_ids uuid[], chosen_because jsonb, photos_untried integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH part AS MATERIALIZED (
    -- the page's own list of bought parts
    SELECT (l ->> 'item_id')::uuid AS item_id, l ->> 'status' = 'seen' AS seen
      FROM jsonb_array_elements(public.vehicle_part_installation_evidence(p_vehicle_id) -> 'lines') l
  ), bought AS MATERIALIZED (
    SELECT DISTINCT ON (w.item_id) w.item_id, w.link_id, w.description, w.anchor_date, part.seen
      FROM public.receipt_work_lines(p_vehicle_id, p_window_days, 0) w JOIN part ON part.item_id = w.item_id
     WHERE w.anchor_date IS NOT NULL
     ORDER BY w.item_id, w.link_confidence DESC NULLS LAST, w.link_id
  ), line AS MATERIALIZED (
    -- less those a photo already shows on the car
    SELECT item_id, link_id, description, anchor_date FROM bought WHERE NOT seen
  ), question AS MATERIALIZED (
    -- everything asked about these same words; a withdrawn answer still says which photos were tried
    -- unbacked: a yes to a question whose photos no reading had picked. It is a claim to check, so it neither ends the asking nor uses up its photos
    SELECT j.id, line.item_id, j.status, j.answer, j.params -> 'candidate_image_ids' AS frames,
           (j.answer ->> 'visible' = 'yes' AND NOT j.params ? 'chosen_because') IS TRUE AS unbacked
      FROM public.evidence_judgment_requests j JOIN line ON line.item_id = j.receipt_item_id
     WHERE j.vehicle_id = p_vehicle_id AND j.question_kind = 'receipt_part_visible'
       AND j.params ->> 'description' IS NOT DISTINCT FROM line.description
  ), asked AS MATERIALIZED (
    SELECT q.item_id, count(*) FILTER (WHERE q.answer IS NOT NULL)::int AS answers,
           bool_or(q.status IN ('pending', 'claimed')) AS waiting,
           bool_or(q.status = 'answered' AND q.unbacked) AS claimed
      FROM question q GROUP BY q.item_id
  ), tried AS MATERIALIZED (
    SELECT DISTINCT q.item_id, i.id AS image_id, date_trunc('second', i.taken_at) AS shot
      FROM question q
      CROSS JOIN LATERAL jsonb_array_elements_text(CASE WHEN jsonb_typeof(q.frames) = 'array' THEN q.frames ELSE '[]'::jsonb END) f(image_id)
      JOIN public.vehicle_images i
        ON i.id = CASE WHEN f.image_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN f.image_id::uuid END
     WHERE q.answer IS NOT NULL AND NOT q.unbacked
  ), component AS MATERIALIZED (
    -- one row per thing a standing reading saw in a photo of this vehicle
    SELECT o.id AS observation_id, c.ord, o.structured_data ->> 'image_id' AS image_id, c.j ->> 'label' AS label
      FROM public.vehicle_observations o
      CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(o.structured_data -> 'components_seen') = 'array'
                                                   THEN o.structured_data -> 'components_seen' ELSE '[]'::jsonb END) WITH ORDINALITY c(j, ord)
     WHERE o.vehicle_id = p_vehicle_id AND o.is_superseded IS NOT TRUE AND o.structured_data ? 'components_seen'
       AND o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       AND jsonb_typeof(c.j -> 'label') = 'string' AND EXISTS (SELECT 1 FROM line)
  ), component_word AS MATERIALIZED (
    SELECT c.observation_id, c.ord, c.image_id, w.lexeme
      FROM component c CROSS JOIN LATERAL unnest(tsvector_to_array(to_tsvector('english', c.label))) w(lexeme)
  ), photos AS (
    SELECT count(DISTINCT image_id)::numeric AS n FROM component
  ), mentions AS MATERIALIZED (
    SELECT lexeme, count(DISTINCT image_id)::numeric AS n FROM component_word GROUP BY lexeme
  ), line_word AS MATERIALIZED (
    -- the part's own words, without list price, notes in brackets, sizes and part numbers
    SELECT bought.item_id, bought.anchor_date, bought.seen, w.lexeme, ln((photos.n + 1) / (coalesce(mentions.n, 0) + 1)) AS weight
      FROM bought CROSS JOIN photos
      CROSS JOIN LATERAL unnest(tsvector_to_array(to_tsvector('english',
        regexp_replace(public.receipt_line_strip_list_price(bought.description), '[(;].*$', '')))) w(lexeme)
      LEFT JOIN mentions ON mentions.lexeme = w.lexeme
     WHERE w.lexeme !~ '[0-9/.-]' AND length(w.lexeme) > 2
  ), line_total AS MATERIALIZED (
    SELECT item_id, anchor_date, count(*)::int AS words, sum(weight) AS weight, array_agg(lexeme ORDER BY lexeme) AS lexemes
      FROM line_word GROUP BY item_id, anchor_date
  ), named AS MATERIALIZED (
    SELECT lw.item_id, lw.anchor_date, cw.observation_id, cw.ord, cw.image_id::uuid AS image_id, sum(lw.weight) / nullif(max(t.weight), 0) AS share,
           array_agg(lw.lexeme) AS matched
      FROM line_word lw JOIN component_word cw ON cw.lexeme = lw.lexeme JOIN line_total t ON t.item_id = lw.item_id
     WHERE NOT lw.seen
     GROUP BY lw.item_id, lw.anchor_date, cw.observation_id, cw.ord, cw.image_id
    HAVING count(*) >= p_least_words AND sum(lw.weight) >= p_least_share * max(t.weight)
  ), photo AS MATERIALIZED (
    SELECT i.id, date_trunc('second', i.taken_at) AS shot, (i.taken_at AT TIME ZONE 'UTC')::date AS day
      FROM public.vehicle_images i
     WHERE i.vehicle_id = p_vehicle_id AND i.id IN (SELECT n.image_id FROM named n)
       AND public.receipt_work_frame_eligible(i) AND public.vehicle_image_gallery_eligible(i)
  ), found AS MATERIALIZED (
    -- a yes holds while the photo it cites may be shown and its reading still names the part; when either falls the part is open again
    SELECT DISTINCT q.item_id
      FROM question q JOIN named n ON n.item_id = q.item_id AND n.image_id::text = q.answer ->> 'image_id' JOIN photo ON photo.id = n.image_id
     WHERE q.status = 'answered' AND q.answer ->> 'installed' = 'yes' AND NOT q.unbacked
  ), fit AS MATERIALIZED (
    -- a photo taken before the purchase cannot show the part; one from long after, or one another purchase fits, does not say it is this one
    SELECT n.item_id, n.image_id, n.observation_id, n.ord, n.share, photo.shot, photo.day, photo.day > n.anchor_date + p_window_days AS later,
           EXISTS (SELECT 1 FROM line_total other JOIN line_total own ON own.item_id = n.item_id
                    WHERE other.item_id <> n.item_id AND other.anchor_date <= photo.day AND other.lexemes @> n.matched
                      AND (other.anchor_date, other.lexemes) IS DISTINCT FROM (own.anchor_date, own.lexemes)) AS shared
      FROM named n JOIN photo ON photo.id = n.image_id
     WHERE photo.day >= n.anchor_date
       AND NOT EXISTS (SELECT 1 FROM tried t WHERE t.item_id = n.item_id AND (t.image_id = n.image_id OR t.shot = photo.shot))
  ), unsure AS (
    SELECT item_id, bool_or(shared AND NOT later) AS shared, bool_or(later) AS later FROM fit GROUP BY item_id
  ), best AS MATERIALIZED (
    -- per part and shot, the one thing seen that names it best
    SELECT DISTINCT ON (item_id, shot) item_id, image_id, observation_id, ord, share, day
      FROM fit WHERE NOT later AND NOT shared
     ORDER BY item_id, shot, share DESC, image_id, observation_id, ord
  ), spread AS (
    SELECT b.*, row_number() OVER (PARTITION BY b.item_id, b.day ORDER BY b.share DESC, b.image_id) AS nth_of_day FROM best b
  ), ranked AS MATERIALIZED (
    -- the reading that names it most fully first, then one photo of each day before a second of any
    SELECT s.*, row_number() OVER (PARTITION BY s.item_id ORDER BY s.share DESC, s.nth_of_day, s.day, s.image_id) AS place
      FROM spread s
  ), picked AS (
    SELECT r.item_id, count(*)::int AS untried,
           array_agg(r.image_id ORDER BY r.place) FILTER (WHERE r.place <= p_max_images) AS image_ids,
           jsonb_agg(jsonb_build_object('image_id', r.image_id, 'observation_id', r.observation_id, 'seen', c.label,
                                        'share', round(r.share, 2), 'day', r.day) ORDER BY r.place) FILTER (WHERE r.place <= p_max_images) AS chosen_because
      FROM ranked r JOIN component c ON c.observation_id = r.observation_id AND c.ord = r.ord
     GROUP BY r.item_id
  ), judged AS (
    SELECT line.item_id, line.link_id, coalesce(asked.answers, 0) AS answers, coalesce(picked.untried, 0) AS untried, picked.image_ids, picked.chosen_because,
           CASE WHEN found.item_id IS NOT NULL THEN 'answered_yes'
                WHEN asked.waiting THEN 'waiting'
                WHEN coalesce(asked.answers, 0) >= p_max_rounds THEN 'rounds_used'
                WHEN coalesce(picked.untried, 0) > 0 THEN 'ask'
                WHEN asked.claimed THEN 'yes_unbacked'
                WHEN unsure.shared THEN 'one_of_several'
                WHEN unsure.later THEN 'seen_later'
                WHEN coalesce(line_total.words, 0) < p_least_words THEN 'name_too_short'
                ELSE 'no_photo_names_it' END AS state
      FROM line LEFT JOIN asked USING (item_id) LEFT JOIN found USING (item_id) LEFT JOIN picked USING (item_id) LEFT JOIN unsure USING (item_id)
           LEFT JOIN line_total ON line_total.item_id = line.item_id
  )
  SELECT j.item_id, j.link_id, j.state, j.answers + 1,
         CASE WHEN j.state = 'ask' THEN j.image_ids ELSE '{}'::uuid[] END,
         CASE WHEN j.state = 'ask' THEN j.chosen_because ELSE '[]'::jsonb END, j.untried
    FROM judged j
$function$;
COMMENT ON FUNCTION public.receipt_part_next_frames(uuid, integer, integer, integer, numeric, integer) IS
  'One row per bought part of a vehicle that no photo has shown on it yet (vehicle_part_installation_evidence), with what to do next (state) and, for state ask, the photos not tried for these words whose own stored reading (vehicle_observations components_seen) names the part, each with the reading that named it (chosen_because). Read by scripts/receipt-work/reconcile-receipt-work.mjs --next-photos. Writes nothing.';

CREATE OR REPLACE FUNCTION public.part_installation_rules() RETURNS TABLE(
  ord int, rule text, line_re text, key_re text, label_re text, label_not_re text, basis text)
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $function$
  -- Ordered: the first rule whose line_re matches a receipt line's words (lower case) owns that line, so specific rules sit
  -- before general ones. A reading shows the part when its part_key matches key_re, or its own words (a component label or
  -- the reading's statement) match label_re and not label_not_re. Keys are used only where the key names one part; coarse
  -- keys (engine.bay, undercarriage, engine.cooling, trim.molding) are never used. A part with no row here is never matched.
  SELECT * FROM (VALUES
    (10, 'radiator_hose', '\yradiator hose\y', NULL, '(radiator|cooling) hose', NULL, 'names a radiator or cooling hose'),
    (20, 'radiator_cap', '\yradiator cap\y', NULL, 'radiator (pressure )?cap|filler neck and pressure cap', NULL, 'names a radiator cap'),
    (30, 'radiator_overflow', 'rad overflw|radiator overflow', NULL, 'coolant recovery reservoir|overflow (jar|bottle|reservoir)', NULL, 'names a coolant recovery reservoir'),
    (40, 'fan_shroud', '\yfan shroud', NULL, 'fan.?shroud|cooling fan and surrounding shroud', NULL, 'names a fan shroud'),
    (50, 'fan_clutch', '\yfan clutch', NULL, 'fan.?clutch', NULL, 'names a fan clutch'),
    (60, 'radiator_support', '\yrad(iator)? (core )?support(?! mounts)', NULL, 'radiator.?support', NULL, 'names the radiator support'),
    (65, 'water_outlet_neck', '\ywater neck', NULL, 'water outlet neck|water.?neck', NULL, 'names the water outlet neck'),
    (70, 'radiator', '\yradiator\y(?! petcock)', '^engine\.cooling\.radiator', '\yradiator\y', 'hose|cap|support|shroud|filler|enclosure', 'names the radiator'),
    (80, 'starter', '\ystarter\y', NULL, '\ystarter( motor)?\y(?!-)', 'terminal|solenoid', 'names the starter motor'),
    (90, 'battery', '^battery\y', NULL, '\ybattery\y', 'hold-down|cable|rod|tray', 'names the battery'),
    (100, 'spark_plug', '\yspark plug', NULL, '\yspark plug(?! wire)', NULL, 'names a spark plug'),
    (110, 'plug_wire_separators', 'plug wire separators', NULL, '\yseparators\y', NULL, 'names plug-wire separators'),
    (120, 'oil_filter_adapter', 'oil filter adapter', NULL, 'oil.?filter adapter', NULL, 'names the oil filter adapter'),
    (130, 'oil_filter', '\yoil filter\y', NULL, '\yoil filter\y', 'adapter', 'names an oil filter'),
    (140, 'oil_pressure_sender', 'oil pressure sending', NULL, 'oil.?pressure (sender|sending)', NULL, 'names an oil pressure sender'),
    (150, 'temp_sender', 'temp sending unit', NULL, 'temperature sender', NULL, 'names a temperature sender'),
    (160, 'v_belt', '\yv-belt', NULL, '\yv-belts?\y|accessory belts?|pulley and belt', 'seat|lap', 'names a drive belt'),
    (170, 'vacuum_hose', '\yvac(uum)? (tubing|tube)', NULL, 'vacuum (hose|line|tube)', NULL, 'names a vacuum hose or tube'),
    (175, 'air_cleaner_vent_tube', 'air clnr vent t', NULL, '\yvent tube\y', NULL, 'names an air cleaner vent tube'),
    (180, 'fuel_pump', 'mech pump|fuel pump', NULL, 'mechanical fuel pump', NULL, 'names a mechanical fuel pump'),
    (190, 'fuel_hose', '\yfuel hose', NULL, 'fuel hose', NULL, 'names a fuel hose'),
    (200, 'engine_mount', '\yengine mount', '^engine\.mount', 'motor mount|engine mount', NULL, 'names an engine mount'),
    (205, 'transmission_mount', '\ytrans mount', NULL, 'transmission (crossmember and )?mount\y|\ytrans mount\y', NULL, 'names the transmission mount'),
    (210, 'exhaust_hanger', 'exhaust hanger', NULL, 'exhaust.*hanger|muffler hanger', NULL, 'names an exhaust hanger'),
    (220, 'brake_rotor', '\ybrake rotor', '^undercarriage\.brake\.rotor', 'brake.?rotor|rotor friction surface', NULL, 'names a brake rotor'),
    (230, 'brake_caliper', 'non-brkt cal|\ycalipers?\y', NULL, '\ycaliper\y', NULL, 'names a brake caliper'),
    (240, 'brake_hose', '\ybrake hose', NULL, 'brake hose', 'hard line', 'names a brake hose'),
    (250, 'brake_booster_master', 'bstr/mc|master cyl', '^engine\.brake\.master', 'brake booster|master cylinder', NULL, 'names the brake booster or master cylinder'),
    (260, 'power_steering_hose', 'pwr stg hose|power steering hose', NULL, 'power.?steering (hose|line)', NULL, 'names a power steering hose'),
    (270, 'power_steering_pulley', 'power steering pump pulley', NULL, 'power.?steering.*pulley|steering pump pulley', NULL, 'names the power steering pulley'),
    (280, 'shock_rear', '\yshocks-r', NULL, 'rear shock', NULL, 'names a rear shock absorber'),
    (290, 'shock_front', '\yshocks-f', NULL, 'front.*shock|shock absorber inside coil spring', NULL, 'names a front shock absorber (or one inside a coil spring)'),
    (300, 'pedal_pad', 'pedal pad', NULL, 'pedal pads?', 'parking', 'names a pedal pad'),
    (310, 'shift_boot_retainer', 'boot rtnr|boot retainer', NULL, 'shift.?boot retainer|boot retainer', NULL, 'names the shift boot retainer'),
    (320, 'shift_boot', 'sh?ft boot', NULL, 'shift boot|lever and boot|upper boot', 'clutch|fork|dust', 'names a shift boot'),
    (330, 'console_lid_arm', 'console lid arm', NULL, 'lid support arm|console lid support|lid arm', NULL, 'names the console lid arm'),
    (340, 'console_lid', '\yconsole lid', NULL, 'console lid|padded lid', 'latch|support arm', 'names the console lid'),
    (350, 'console', 'console-man', '^interior\.(center\.)?console', '\yconsole\y', '\y(lid|latch|support arm|glove|bracket)\y', 'names the center console'),
    (355, 'console_storage_liner', 'inner console glove|innr console glove', NULL, 'console storage liner|console glove', NULL, 'names the console storage liner'),
    (360, 'glove_box_door', 'glv box door|glove box door', NULL, 'glove.?box door', NULL, 'names the glove box door'),
    (370, 'glove_box_inner', 'innr glove box|inner glove box', NULL, 'glove compartment|glove.?box liner', NULL, 'names the glove box interior'),
    (380, 'sill_plate', 'sill plt|sill plate', NULL, 'sill plate', NULL, 'names a door sill plate'),
    (390, 'window_crank', 'wndow crnk|window crank', NULL, 'window crank|manual crank', NULL, 'names a window crank'),
    (400, 'door_lock_knob', 'door lock knob', NULL, 'door.?lock knob', NULL, 'names a door lock knob'),
    (410, 'inner_door_handle', 'innr hndl|inner (door )?handle', NULL, 'inner handle|inner door handle|interior (door )?(release|handle)|release handle', NULL, 'names an inner door handle or release'),
    (420, 'outer_door_handle', '(outer|outr) (door|dr) handle(?! ro)', '^door\.handle', '(exterior|outer) (door )?handle', 'inner', 'names an exterior door handle'),
    (430, 'door_hinge', '\ydr hng|door hinge', '^door\.hinge', 'door hinge', NULL, 'names a door hinge'),
    (435, 'lower_door_panel', 'lwr door pnl|lower door panel', NULL, 'lower door panel', 'red|outer|shell', 'names the lower door panel'),
    (440, 'trunk_weatherstrip', 'trunk weatherstrip', NULL, 'trunk.*weatherstrip|weatherstrip.*trunk', NULL, 'names the trunk weatherstrip'),
    (450, 'door_weatherstrip', 'dr frme wstrp|door frame weatherstrip', NULL, 'door.*weatherstrip|weatherstrip.*door', NULL, 'names door weatherstrip'),
    (460, 'roof_rail_weatherstrip', 'roof rl wstrp|roof rail weatherstrip', NULL, 'roof.rail weatherstrip|roof opening weatherstrip', NULL, 'names roof rail weatherstrip'),
    (470, 'interior_mirror', 'rr view mirro|rear ?view mirror', NULL, 'interior rear-?view mirror', NULL, 'names the interior rearview mirror'),
    (475, 'remote_mirror_bezel', 'remote mirror bezel', NULL, 'remote.*mirror.*bezel|mirror control.*bezel', NULL, 'names the remote mirror control bezel'),
    (480, 'sun_visor', 'snvsr|sun ?visor', NULL, 'sun visor', NULL, 'names a sun visor'),
    (490, 'headliner', 'headliner', '^interior\.headliner', 'headliner', NULL, 'names the headliner'),
    (500, 'sail_panel', 'sail panel', NULL, 'sail (panel|trim)', NULL, 'names a sail panel'),
    (510, 'carpet_guard', 'carpet guard', NULL, 'carpet guard', NULL, 'names the firewall carpet guard'),
    (520, 'carpet', '\ycpt\y|\ycarpet\y', '^interior\.carpet', 'loop.?(pile )?carpet|black carpet|\ycarpet\y', 'guard', 'names the loop carpet'),
    (530, 'seat_upholstery', 'f/s uph|seat uph|\yuph\y', NULL, '^(?=.*(bucket.?seat|front.?seat))(?=.*(upholster|pleat|cushion|back ?rest|seat ?back))', 'belt|side cover|rear|through|behind|aperture|mount|folded|tilted|molded|panel|second|obscured', 'names the covering of a front seat'),
    (540, 'seat_side_covers', 'seat side covers', NULL, 'bucket.?seat side cover', NULL, 'names bucket seat side covers'),
    (550, 'rear_seat_shelf', 'rear seat shelf|rr spkr shlf', NULL, 'rear (parcel|package) shelf|parcel shelf|package-shelf', 'bracket', 'names the rear parcel shelf'),
    (560, 'horn_button', 'horn cap|hrn btn|horn button', NULL, 'horn button|horn cap', NULL, 'names the horn button'),
    (570, 'gauge_fuel', 'fuel gauge', NULL, 'fuel gauge', NULL, 'names the fuel gauge'),
    (580, 'gauge_volt', 'volt gauge', NULL, 'voltmeter|volt gauge', NULL, 'names the voltmeter'),
    (590, 'gauge_oil_water', 'oil/water gauge', NULL, 'oil-pressure and water-temperature|oil.?pressure.*water.?temp', NULL, 'names the oil and water gauge'),
    (600, 'tach_clock', 'tach/clock', NULL, 'tachometer', NULL, 'names the tachometer'),
    (610, 'dash_emblem', 'instrument pnl emb', NULL, 'emblem on instrument fascia|instrument fascia.*emblem', NULL, 'names the instrument panel emblem'),
    (620, 'radio_bezel', 'radio bezel', NULL, '\yradio\y.*bezel|bezel.*\yradio\y', NULL, 'names the radio bezel'),
    (625, 'dash_filler_plate', 'dash filler plate', NULL, 'filler plate', NULL, 'names the dash filler plate'),
    (630, 'radio_knobs', 'am/fm knobs', NULL, 'radio.*knob|radio knob', NULL, 'names the radio knobs'),
    (640, 'heater_control', 'htr ctrl lens|heater control', NULL, 'heater control|heater slider|heater and defrost control', NULL, 'names the heater control panel'),
    (650, 'light_switch_knob', 'light switch kn', NULL, 'headlamp switch knob|light switch', NULL, 'names the light switch knob'),
    (660, 'grab_handle_bezels', 'grb hndl bezels|grab handle bezels', NULL, 'grab handle bezel', NULL, 'names the grab handle bezels'),
    (670, 'grab_handle', 'dash grab handle|dsh grb hndl', NULL, 'grab handle', 'bezel', 'names the dash grab handle'),
    (680, 'tail_lamp_bezel', 'tail lamp bezel', '^light\.tail', 'tail.?lamp.*bezel|rear lamp (lens )?and (bright )?bezel|lamp lens and (bright )?bezel', NULL, 'names a tail lamp bezel'),
    (690, 'tail_lamp_lens', 'tail lamp lens', NULL, '\y(tail|rear)[ -]?lamps?\y.*\ylens(es)?\y', 'marker|assembly|housing|indicator', 'names a tail lamp lens'),
    (700, 'tail_lamp_housing', 'tail lamp housing', NULL, '\y(tail|rear)[ -]?lamp\y.*\yhousing\y|\yhousing\y.*\y(tail|rear)[ -]?lamp\y', 'marker', 'names a tail lamp housing'),
    (710, 'side_marker_front', 'frt sde mrkr|front side marker', NULL, 'front.*marker|amber side marker', 'rear', 'names a front side marker lamp'),
    (720, 'side_marker_rear', 'rr side mrkr|rear side marker', NULL, 'rear.*marker|red side marker', 'front', 'names a rear side marker lamp'),
    (730, 'sealed_beam', 'sealed beam', '^light\.head', 'headlamp|headlight', NULL, 'names a headlamp'),
    (740, 'rear_bumper', 'rear bumper', '^trim\.bumper\.rear', 'rear bumper', 'jack', 'names the rear bumper'),
    (750, 'front_spoiler', 'frt spoiler|front spoiler', '^trim\.spoiler\.front', 'front (lower |chin )?spoiler|lower (front )?spoiler|chin spoiler', 'wheel-opening|rear', 'names the front spoiler'),
    (760, 'rear_spoiler_side', 'rear side spoiler', NULL, 'rear spoiler.*end piece|rear spoiler end', NULL, 'names the rear spoiler end pieces'),
    (770, 'hood_decal_sd455', 's\.?d\.? ?455 hood|sd455 hood', NULL, '\yhood\y.*sd.?455|sd.?455.*\yhood\y', 'shaker', 'names SD-455 lettering on the hood'),
    (780, 'hood_decal', 'hood decal', '^badge\.decal\.hood', 'hood.*(bird|graphic|decal)|bird (hood )?(graphic|decal)', 'floor|\ymats?\y|carpet', 'names the hood decal or bird graphic'),
    (790, 'fender_decal', 'fender dcl|fender decal', '^badge\.decal\.fender', 'fender (decal|lettering|graphic)|trans am fender', NULL, 'names a fender decal'),
    (800, 'spoiler_decal', 'splr dcl|spoiler decal', '^badge\.decal\.spoiler', 'spoiler.*(decal|lettering|graphic)', NULL, 'names a spoiler decal'),
    (810, 'tail_panel_letters', 'tail pnl letters', NULL, 'tail.?panel (letters|lettering)|rear panel lettering', NULL, 'names the tail panel letters'),
    (820, 'jacking_decal', 'jacking instruction', NULL, 'jack.*instruction decal|jack usage', NULL, 'names the jacking instruction decal'),
    (830, 'windshield_molding', 'wndshld mldgs|windshield mou?ldings?', NULL, 'windshield.*(molding|trim)', NULL, 'names windshield molding'),
    (840, 'rear_glass_molding', 'bck gls mldgs|back glass mou?ldings?', NULL, '(rear|back) (window|glass).*(molding|trim)|rear.window.*molding', NULL, 'names rear window molding'),
    (850, 'door_glass', '\ydr glass|door glass', NULL, 'door glass', 'seat|through|belt|mou?ld', 'names door glass'),
    (860, 'wiper_blade', 'wiper blade', NULL, '\ywipers?\y', 'motor|washer', 'names windshield wipers'),
    (870, 'shaker_hood', 'shaker hood', NULL, 'shaker (hood )?scoop|shaker-style|hood with shaker|scoop projecting through hood', NULL, 'names the shaker scoop in the hood'),
    (880, 'tail_panel', '\ytail panel', NULL, 'tail.?panel', 'letter', 'names the tail panel'),
    (890, 'clutch_inspection_cover', 'clutch inspection cover', NULL, 'clutch inspection cover|inspection cover', NULL, 'names the clutch inspection cover'),
    (900, 'speedo_cable', 'speedo cable', NULL, 'speedometer.?cable', NULL, 'names the speedometer cable'),
    (910, 'dome_lens', 'dome lens', NULL, 'dome lamp|dome-light|dome light', NULL, 'names the dome lamp'),
    (920, 'ground_straps', 'grnd strps|ground straps', NULL, 'ground strap', NULL, 'names a ground strap'),
    (930, 'steering_column_cover', 'strng col cvr|steering column cover', NULL, 'column cover|steering column (cover|shroud)', NULL, 'names the steering column cover')
  ) AS t(ord, rule, line_re, key_re, label_re, label_not_re, basis)
$function$;
COMMENT ON FUNCTION public.part_installation_rules() IS
  'The ordered rule table behind vehicle_part_installation_evidence: receipt-line words (line_re, lower case) to the photo readings that name that same part (key_re on part_key; label_re / label_not_re on the reading''s own words). First matching line rule owns the line. A part with no rule is "not photographed", never guessed.';

DELETE FROM public.reference_table_registry WHERE table_name = 'part_installation_rules';
DROP TABLE public.part_installation_rules;
COMMIT;
