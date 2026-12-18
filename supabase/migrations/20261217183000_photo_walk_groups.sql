-- photo_walk_groups: split one person's run of photos into per-vehicle walk groups from context already stored.
-- No model call, no write, no filing. A group is a proposal of "these frames show one vehicle", never an assignment.
--
-- Inputs (all stored): device clock (taken_at), device place (latitude/longitude), the neighbouring frames, and the
-- first look in vehicle_images.ai_scan_metadata->'classification' (classifyImage(image_url): the URL alone, so it is
-- blind to any filing). Nothing else is read: not vehicle_id, not byok_deep_analysis (read with the filed car known).
--
-- Order of the rule:
--   1. Shoots: the capture_sets_build split (gap > 480 s or a jump > 100 m between consecutive fixes).
--   2. Inside a shoot, each position between two frames gets a clock gap and a place shift (mean of up to 3 fixes among
--      the 12 frames on each side). A position with both a pause (>= p_pause_s) and a move (>= p_move_m) is cut: pause_and_move.
--   3. Seen identity: an exterior frame (image_type vehicle_exterior, angle exterior* or absent) with a body colour
--      family or a make. Interior, detail, engine bay, undercarriage, document and unread frames carry none.
--      When two seen frames disagree (colour families disjoint, or makes differ), a change lies between them. It is
--      accepted when the cut position also has a pause or a move, or the next seen frame repeats the new identity;
--      otherwise the lone frame stays ambiguous. The cut goes at the strongest clock/place position between the two
--      seen frames; when no position clearly wins, the frames between them stay ambiguous.
--   4. Members: seen (own identity), inherited (no identity of its own, takes the group's), unseen (the group has no
--      seen frame at all: grouped by clock and place only), or listed under ambiguous.
-- Evidence classes in the output: device_clock, device_place, raw_single_photo_read (weak). An inherited frame never
-- anchors a boundary or adds to a group's identity.
--
-- Private: SECURITY INVOKER (row policies apply), the account must be auth.uid(), EXECUTE for authenticated only.
-- Bounded: window <= 24 h, <= 1500 frames, 10 s.
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

CREATE OR REPLACE FUNCTION public.photo_walk_groups(
  p_account uuid,
  p_from timestamptz,
  p_to timestamptz,
  p_pause_s integer DEFAULT 20,
  p_move_m numeric DEFAULT 15,
  p_use_identity boolean DEFAULT true)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
SET statement_timeout TO '10s'
AS $fn$
DECLARE
  c_shoot_gap_s CONSTANT numeric := 480;      -- capture_sets_build p_gap_s default
  c_shoot_jump_m CONSTANT numeric := 100;     -- capture_sets_build p_radius_m default
  c_max_frames CONSTANT integer := 1500;
  v_pause numeric := least(greatest(coalesce(p_pause_s, 20), 5), 600);
  v_move numeric := least(greatest(coalesce(p_move_m, 15), 3), 100);
  v_n integer;
  ids uuid[]; ts timestamptz[]; la float8[]; lo float8[]; fam text[]; mk text[]; ang text[]; seen boolean[];
  shoot integer[]; gap numeric[]; shift numeric[]; strength numeric[]; shift_rows jsonb[];
  cut text[];            -- cut[k]: reason a new group starts at frame k (null = same group as k-1)
  cut_ev jsonb[];        -- evidence for cut[k]
  amb text[];            -- amb[k]: reason frame k is ambiguous
  i integer; j integer; k integer; a integer; b integer; s integer;
  cur_fam text[]; cur_mk text[]; best integer; second numeric; confirmed boolean; decided boolean;
  lat_l float8; lon_l float8; lat_r float8; lon_r float8; nl integer; nr integer; rows_l jsonb; rows_r jsonb;
  g integer; groups jsonb := '[]'::jsonb; members jsonb; ambig jsonb := '[]'::jsonb; g_fam text[]; g_mk text[];
  g_seen integer; g_start integer; g_shoot integer; v_basis text;
BEGIN
  IF p_account IS NULL OR p_account IS DISTINCT FROM (SELECT auth.uid()) THEN
    RAISE EXCEPTION 'photo_walk_groups: an account may read only its own photos' USING ERRCODE = '42501';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to <= p_from OR p_to - p_from > interval '24 hours' THEN
    RETURN jsonb_build_object('status', 'refused', 'reason', 'window must satisfy 0 < p_to - p_from <= 24 hours');
  END IF;

  WITH f AS MATERIALIZED (
    SELECT vi.id, vi.taken_at,
           CASE WHEN vi.latitude IS NOT NULL AND vi.longitude IS NOT NULL AND (vi.latitude <> 0 OR vi.longitude <> 0)
                THEN vi.latitude::float8 END AS lat,
           CASE WHEN vi.latitude IS NOT NULL AND vi.longitude IS NOT NULL AND (vi.latitude <> 0 OR vi.longitude <> 0)
                THEN vi.longitude::float8 END AS lon,
           vi.ai_scan_metadata -> 'classification' AS c
    FROM public.vehicle_images vi
    WHERE vi.user_id = p_account AND p_account = (SELECT auth.uid())
      AND vi.taken_at >= p_from AND vi.taken_at < p_to
      AND vi.is_duplicate IS NOT TRUE AND vi.is_superseded IS NOT TRUE AND vi.superseded_by IS NULL
      AND vi.is_sensitive IS NOT TRUE AND coalesce(vi.vision_gate_status::text, '') <> 'rejected_personal'
    ORDER BY vi.taken_at, vi.id
    LIMIT c_max_frames + 1
  ), r AS (
    SELECT f.id, f.taken_at, f.lat, f.lon,
           f.c ->> 'image_type' = 'vehicle_exterior'
             AND coalesce(f.c -> 'v2' -> 'angle' ->> 'value', 'exterior') LIKE 'exterior%'
             AND coalesce((f.c ->> 'classifier_ok')::boolean, true) AS ext,
           coalesce(f.c -> 'v2' -> 'angle' ->> 'value', f.c ->> 'image_type', '') AS ang,
           (SELECT array_agg(DISTINCT m.fam ORDER BY m.fam)
              FROM regexp_split_to_table(lower(f.c -> 'vehicle_hints' ->> 'color'), '\s*(\mand\M|&|/|,|\+|;|\mwith\M)\s*') tok
              CROSS JOIN LATERAL (SELECT CASE
                WHEN tok ~ '\m(white|cream|ivory|frost|pearl)' THEN 'white'
                WHEN tok ~ '\m(red|maroon|burgundy|crimson|wine|cherry)' THEN 'red'
                WHEN tok ~ '\m(orange|copper)' THEN 'orange'
                WHEN tok ~ '\m(yellow)' THEN 'yellow'
                WHEN tok ~ '\m(gold|tan|beige|bronze|brown|champagne|khaki|sand|doeskin|camel)' THEN 'brown'
                WHEN tok ~ '\m(green|olive|teal|lime)' THEN 'green'
                WHEN tok ~ '\m(blue|navy|aqua|turquoise)' THEN 'blue'
                WHEN tok ~ '\m(black)' THEN 'black'
                WHEN tok ~ '\m(gray|grey|silver|charcoal|primer|gunmetal)' THEN 'gray'
                WHEN tok ~ '\m(pink)' THEN 'pink'
                WHEN tok ~ '\m(purple|violet|plum)' THEN 'purple' END AS fam) m
             WHERE m.fam IS NOT NULL) AS fams,
           (SELECT CASE
              WHEN x ~ '^(CHEVY|CHEVROLET|GMC|GM)$' THEN 'CHEVROLET/GMC'   -- shared C/K bodies: a read cannot tell them apart
              WHEN x ~ '^(INTERNATIONAL|IH|INTERNATIONAL HARVESTER)$' THEN 'INTERNATIONAL'
              WHEN x ~ '^(UNKNOWN|N/A|NONE|)$' THEN NULL
              ELSE split_part(x, ' ', 1) END
            FROM (SELECT upper(btrim(f.c -> 'vehicle_hints' ->> 'make')) AS x) mm) AS make
    FROM f
  )
  SELECT count(*), array_agg(r.id ORDER BY r.taken_at, r.id), array_agg(r.taken_at ORDER BY r.taken_at, r.id),
         array_agg(r.lat ORDER BY r.taken_at, r.id), array_agg(r.lon ORDER BY r.taken_at, r.id),
         array_agg(CASE WHEN r.ext THEN array_to_string(r.fams, ',') ELSE '' END ORDER BY r.taken_at, r.id),
         array_agg(CASE WHEN r.ext THEN coalesce(r.make, '') ELSE '' END ORDER BY r.taken_at, r.id),
         array_agg(r.ang ORDER BY r.taken_at, r.id),
         array_agg(r.ext AND (r.fams IS NOT NULL OR r.make IS NOT NULL) ORDER BY r.taken_at, r.id)
    INTO v_n, ids, ts, la, lo, fam, mk, ang, seen
  FROM r;

  IF v_n > c_max_frames THEN
    RETURN jsonb_build_object('status', 'refused', 'reason', format('more than %s frames in the window; narrow it', c_max_frames));
  END IF;
  IF v_n = 0 THEN
    RETURN jsonb_build_object('status', 'ok', 'frames', 0, 'groups', '[]'::jsonb, 'ambiguous', '[]'::jsonb);
  END IF;
  IF NOT p_use_identity THEN
    seen := array_fill(false, ARRAY[v_n]);
  END IF;

  shoot := array_fill(0, ARRAY[v_n]); gap := array_fill(NULL::numeric, ARRAY[v_n]);
  shift := array_fill(NULL::numeric, ARRAY[v_n]); strength := array_fill(0::numeric, ARRAY[v_n]);
  shift_rows := array_fill(NULL::jsonb, ARRAY[v_n]); cut := array_fill(NULL::text, ARRAY[v_n]);
  cut_ev := array_fill(NULL::jsonb, ARRAY[v_n]); amb := array_fill(NULL::text, ARRAY[v_n]);

  -- 1. shoots (index k: the boundary between frame k-1 and frame k)
  s := 1; shoot[1] := 1; cut[1] := 'window_start';
  FOR k IN 2..v_n LOOP
    gap[k] := extract(epoch FROM ts[k] - ts[k - 1]);
    IF gap[k] > c_shoot_gap_s OR (la[k] IS NOT NULL AND la[k - 1] IS NOT NULL AND
         6371000 * 2 * asin(sqrt(least(1, power(sin(radians(la[k] - la[k - 1]) / 2), 2) +
           cos(radians(la[k])) * cos(radians(la[k - 1])) * power(sin(radians(lo[k] - lo[k - 1]) / 2), 2)))) > c_shoot_jump_m) THEN
      s := s + 1; cut[k] := 'shoot';
      cut_ev[k] := jsonb_build_object('class', 'device_clock', 'gap_s', round(gap[k], 1), 'rows', jsonb_build_array(ids[k - 1], ids[k]),
                                      'rule', 'capture_sets_build shoot split: gap > 480 s or jump > 100 m');
    END IF;
    shoot[k] := s;
  END LOOP;

  -- 2. clock and place at each position inside a shoot
  FOR k IN 2..v_n LOOP
    CONTINUE WHEN shoot[k] <> shoot[k - 1];
    lat_l := 0; lon_l := 0; nl := 0; rows_l := '[]'::jsonb; i := k - 1;
    WHILE i >= 1 AND i >= k - 12 AND shoot[i] = shoot[k] AND nl < 3 LOOP
      IF la[i] IS NOT NULL THEN lat_l := lat_l + la[i]; lon_l := lon_l + lo[i]; nl := nl + 1; rows_l := rows_l || to_jsonb(ids[i]); END IF;
      i := i - 1;
    END LOOP;
    lat_r := 0; lon_r := 0; nr := 0; rows_r := '[]'::jsonb; i := k;
    WHILE i <= v_n AND i <= k + 11 AND shoot[i] = shoot[k] AND nr < 3 LOOP
      IF la[i] IS NOT NULL THEN lat_r := lat_r + la[i]; lon_r := lon_r + lo[i]; nr := nr + 1; rows_r := rows_r || to_jsonb(ids[i]); END IF;
      i := i + 1;
    END LOOP;
    IF nl > 0 AND nr > 0 THEN
      lat_l := lat_l / nl; lon_l := lon_l / nl; lat_r := lat_r / nr; lon_r := lon_r / nr;
      shift[k] := 6371000 * 2 * asin(sqrt(least(1, power(sin(radians(lat_r - lat_l) / 2), 2) +
                    cos(radians(lat_r)) * cos(radians(lat_l)) * power(sin(radians(lon_r - lon_l) / 2), 2))));
      shift_rows[k] := jsonb_build_object('before', rows_l, 'after', rows_r);
    END IF;
    strength[k] := least(gap[k] / v_pause, 3) + least(coalesce(shift[k], 0) / v_move, 3);
    IF gap[k] >= v_pause AND shift[k] >= v_move THEN
      cut[k] := 'pause_and_move';
      cut_ev[k] := jsonb_build_array(
        jsonb_build_object('class', 'device_clock', 'gap_s', round(gap[k], 1), 'rows', jsonb_build_array(ids[k - 1], ids[k])),
        jsonb_build_object('class', 'device_place', 'shift_m', round(shift[k], 1), 'rows', shift_rows[k]));
    END IF;
  END LOOP;

  -- 3. seen identity: walk the seen frames of each group in order
  a := NULL; cur_fam := NULL; cur_mk := NULL;
  FOR j IN 1..v_n LOOP
    IF cut[j] IS NOT NULL THEN a := NULL; cur_fam := NULL; cur_mk := NULL; END IF;
    CONTINUE WHEN NOT seen[j];
    IF a IS NULL THEN
      a := j; cur_fam := string_to_array(nullif(fam[j], ''), ','); cur_mk := string_to_array(nullif(mk[j], ''), ',');
      CONTINUE;
    END IF;
    IF (cur_fam IS NULL OR fam[j] = '' OR cur_fam && string_to_array(fam[j], ','))
       AND (cur_mk IS NULL OR mk[j] = '' OR cur_mk && ARRAY[mk[j]]) THEN
      a := j;
      cur_fam := (SELECT array_agg(DISTINCT x ORDER BY x) FROM unnest(cur_fam || string_to_array(nullif(fam[j], ''), ',')) x);
      cur_mk := (SELECT array_agg(DISTINCT x ORDER BY x) FROM unnest(cur_mk || string_to_array(nullif(mk[j], ''), ',')) x);
      CONTINUE;
    END IF;
    -- conflict between seen frame a and seen frame j: the change lies at one position in a+1..j
    best := a + 1; second := 0;
    FOR k IN a + 2..j LOOP
      IF strength[k] > strength[best] THEN second := strength[best]; best := k;
      ELSIF strength[k] > second THEN second := strength[k]; END IF;
    END LOOP;
    confirmed := strength[best] >= 1;
    IF NOT confirmed THEN
      i := j + 1;
      WHILE i <= v_n AND cut[i] IS NULL AND NOT seen[i] LOOP i := i + 1; END LOOP;
      IF i <= v_n AND cut[i] IS NULL AND seen[i]
         AND (fam[i] = '' OR fam[j] = '' OR string_to_array(fam[i], ',') && string_to_array(fam[j], ','))
         AND (mk[i] = '' OR mk[j] = '' OR mk[i] = mk[j])
         AND NOT ((cur_fam IS NULL OR fam[i] = '' OR cur_fam && string_to_array(fam[i], ','))
                  AND (cur_mk IS NULL OR mk[i] = '' OR cur_mk && ARRAY[mk[i]])) THEN
        confirmed := true;
      END IF;
    END IF;
    IF NOT confirmed THEN
      amb[j] := 'lone_conflicting_read';
      CONTINUE;
    END IF;
    decided := (j = a + 1) OR (strength[best] >= 1 AND strength[best] >= 1.5 * second);
    cut[best] := 'identity_change';
    cut_ev[best] := jsonb_build_array(
      jsonb_build_object('class', 'raw_single_photo_read', 'weak', true,
        'before', jsonb_build_object('id', ids[a], 'colours', to_jsonb(cur_fam), 'makes', to_jsonb(cur_mk)),
        'after', jsonb_build_object('id', ids[j], 'colours', to_jsonb(string_to_array(nullif(fam[j], ''), ',')),
                                   'makes', to_jsonb(string_to_array(nullif(mk[j], ''), ',')))),
      jsonb_build_object('class', 'device_clock', 'gap_s', round(gap[best], 1), 'rows', jsonb_build_array(ids[best - 1], ids[best])),
      jsonb_build_object('class', 'device_place', 'shift_m', round(shift[best], 1), 'rows', shift_rows[best]),
      jsonb_build_object('placed', CASE WHEN j = a + 1 THEN 'adjacent seen frames'
                                        WHEN decided THEN 'strongest clock/place position between the two seen frames'
                                        ELSE 'no position clearly strongest; frames between stay ambiguous' END));
    IF NOT decided THEN
      FOR i IN a + 1..j - 1 LOOP amb[i] := coalesce(amb[i], 'between_two_identities'); END LOOP;
    END IF;
    a := j; cur_fam := string_to_array(nullif(fam[j], ''), ','); cur_mk := string_to_array(nullif(mk[j], ''), ',');
  END LOOP;

  -- 4. groups and members
  g := 0; g_start := 1;
  FOR j IN 1..v_n + 1 LOOP
    IF j = v_n + 1 OR cut[j] IS NOT NULL THEN
      IF j > 1 THEN
        g_fam := NULL; g_mk := NULL; g_seen := 0; members := '[]'::jsonb;
        FOR i IN g_start..j - 1 LOOP
          IF amb[i] IS NULL AND seen[i] THEN
            g_seen := g_seen + 1;
            g_fam := g_fam || string_to_array(nullif(fam[i], ''), ',');
            g_mk := g_mk || string_to_array(nullif(mk[i], ''), ',');
          END IF;
        END LOOP;
        FOR i IN g_start..j - 1 LOOP
          IF amb[i] IS NOT NULL THEN
            ambig := ambig || jsonb_build_object('id', ids[i], 'taken_at', ts[i], 'reason', amb[i],
              'between_groups', CASE WHEN amb[i] = 'lone_conflicting_read' THEN jsonb_build_array(g + 1)
                                     ELSE jsonb_build_array(g + 1, g + 2) END,
              'seen', CASE WHEN seen[i] THEN jsonb_build_object('colours', to_jsonb(string_to_array(nullif(fam[i], ''), ',')),
                                                                 'make', nullif(mk[i], ''), 'angle', ang[i]) END);
            CONTINUE;
          END IF;
          v_basis := CASE WHEN seen[i] THEN 'seen' WHEN g_seen > 0 THEN 'inherited' ELSE 'unseen' END;
          members := members || jsonb_strip_nulls(jsonb_build_object('id', ids[i], 'taken_at', ts[i], 'basis', v_basis,
            'seen', CASE WHEN seen[i] THEN jsonb_strip_nulls(jsonb_build_object(
                      'colours', to_jsonb(string_to_array(nullif(fam[i], ''), ',')), 'make', nullif(mk[i], ''), 'angle', ang[i])) END));
        END LOOP;
        g := g + 1;
        groups := groups || jsonb_build_object(
          'group', g, 'shoot', shoot[g_start], 't0', ts[g_start], 't1', ts[j - 1], 'frames', j - g_start,
          'identity', jsonb_build_object(
             'colours', (SELECT coalesce(jsonb_agg(DISTINCT x), '[]'::jsonb) FROM unnest(g_fam) x),
             'makes', (SELECT coalesce(jsonb_agg(DISTINCT x), '[]'::jsonb) FROM unnest(g_mk) x),
             'seen_frames', g_seen, 'class', 'raw_single_photo_read', 'weak', true),
          'boundary_before', jsonb_build_object('kind', cut[g_start], 'evidence', cut_ev[g_start]),
          'members', members);
      END IF;
      g_start := j;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'status', 'ok', 'frames', v_n, 'from', p_from, 'to', p_to,
    'params', jsonb_build_object('pause_s', v_pause, 'move_m', v_move, 'use_identity', coalesce(p_use_identity, true),
                                 'shoot_gap_s', c_shoot_gap_s, 'shoot_jump_m', c_shoot_jump_m),
    'evidence_classes', jsonb_build_object(
      'device_clock', 'taken_at from the camera',
      'device_place', 'latitude/longitude from the camera; indoor fixes drift several metres',
      'raw_single_photo_read', 'the stored first look of one frame (colour, make, angle); weak, never proof on its own'),
    'groups', groups, 'ambiguous', ambig,
    'note', 'A group is not a vehicle filing. Inherited members add nothing to a group''s identity.');
END
$fn$;

COMMENT ON FUNCTION public.photo_walk_groups(uuid, timestamptz, timestamptz, integer, numeric, boolean) IS
  'Splits the caller''s own photos in a window (<= 24 h, <= 1500 frames) into per-vehicle walk groups from stored context: '
  'device clock, device place, neighbouring frames and the car-blind first look (classification). Read-only, no model call, '
  'no filing. Each boundary cites its rows and evidence class; frames without identity inherit and are marked; unresolved '
  'frames stay ambiguous. Account must equal auth.uid().';

REVOKE ALL ON FUNCTION public.photo_walk_groups(uuid, timestamptz, timestamptz, integer, numeric, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.photo_walk_groups(uuid, timestamptz, timestamptz, integer, numeric, boolean) TO authenticated;
