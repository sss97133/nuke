-- Body style artifacts: pickup cabs recorded as Convertible, Suzuki GSX / Honda CT70 motorcycles recorded as Coupe.
--
-- Measured live 2026-12-16 (vehicles, deleted_at IS NULL):
--   CONVERTIBLE + TRUCK 732, of which 551 are Bring a Trailer pickups whose model names a cab configuration
--   ("F-250 Crew Cab 4x4", "F-100 Custom Cab", "Ram 2500HD Club Cab", "Type 2 Double Cab Transporter"), recorded
--   body_style 'Convertible', body_style_quote NULL. The two lot pages checked (1966 Ford F-100 Custom Cab, lot 21,900;
--   2004 Ford F-350 Lariat Crew Cab, lot 105,973) mention "convertible" only in site navigation and other lots' links, the
--   same 10 hits on both pages. A crew/club/quad/single/double/extended/custom cab is a closed pickup cab, not a cabriolet.
--   COUPE + MOTORCYCLE 256: Suzuki GSX / GSX-R 194, Honda CT70 40, recorded body_style 'Coupe' with no quote. A motorcycle
--   has no coupe body.
-- Genuine open trucks keep their body: Chevrolet SSR, Ford Model A / Model T Roadster Pickup and any model naming a
-- roadster, convertible, cabriolet, soft top, phaeton etc. (genuine_pattern). "Cab" alone stays as written, because
-- "911 Carrera Cab" and "Continental V12 Cab" mean cabriolet.
--
-- body_style_nameplate_artifacts was applied live (2026-11-13..17, 23 rows) and never committed; this codifies it as it
-- stands (CREATE ... IF NOT EXISTS, CREATE OR REPLACE with the live definition), then:
--   * registers it as an enforced world-fact reference table on source_url (rule 3: NOT NULL, non-blank, cited_on,
--     source_kind), and requires source_url to be an http(s) URL and reason to be non-blank;
--   * refuses a row whose pattern is not a valid regular expression: recorded_body_style_effective() runs on every
--     vehicles insert/update (set_vehicle_canonical_taxonomy), so one bad pattern would fail every vehicle write;
--   * adds the three cited artifact rows (run_id body_style_pickup_cab_motorcycle_artifacts_v1_20261216);
--   * queues the vehicles they cover in vehicle_taxonomy_recompute_queue, where drain_vehicle_taxonomy_queue recomputes
--     them with a receipt in vehicle_taxonomy_revisions. vehicles.body_style (the recorded value) is not changed.
-- Dry run (read-only projection, 2026-12-16): cab rule 576 vehicles (545 stay TRUCK, 323 get body PICKUP), GSX 196 and
-- CT70 40 lose the Coupe body and stay MOTORCYCLE.
-- Rollback: supabase/rollbacks/20261216120000_body_style_pickup_cab_motorcycle_artifacts_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

CREATE TABLE IF NOT EXISTS public.body_style_nameplate_artifacts (
  id bigserial PRIMARY KEY,
  body_style_pattern text NOT NULL,
  make_pattern text NOT NULL,
  model_pattern text NOT NULL,
  genuine_pattern text,
  reason text NOT NULL,
  source_url text NOT NULL,
  run_id text NOT NULL DEFAULT 'recorded_body_style_nameplate_artifacts_v1_20261113',
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);
ALTER TABLE public.body_style_nameplate_artifacts ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.body_style_nameplate_artifacts IS
  'A recorded vehicles.body_style that matches body_style_pattern on a make/model matching make_pattern/model_pattern (and not genuine_pattern) is an artifact of the nameplate or the page, not an observation; recorded_body_style_effective() treats it as NULL for the canonical taxonomy. Cited by source_url. Retire a row with retired_at, never delete.';

CREATE OR REPLACE FUNCTION public.recorded_body_style_effective(p_make text, p_model text, p_body_style text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE WHEN p_body_style IS NULL THEN NULL
    WHEN EXISTS (SELECT 1 FROM public.body_style_nameplate_artifacts a
                  WHERE a.retired_at IS NULL AND p_body_style ~* a.body_style_pattern
                    AND coalesce(p_make,'') ~* a.make_pattern AND coalesce(p_model,'') ~* a.model_pattern
                    AND (a.genuine_pattern IS NULL OR NOT coalesce(p_model,'') ~* a.genuine_pattern))
    THEN NULL ELSE p_body_style END
$function$;

-- Every pattern must compile before it is stored.
CREATE OR REPLACE FUNCTION public.body_style_nameplate_artifacts_validate() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
DECLARE v_col text; v_pat text;
BEGIN
  FOREACH v_col IN ARRAY ARRAY['body_style_pattern', 'make_pattern', 'model_pattern', 'genuine_pattern'] LOOP
    v_pat := to_jsonb(NEW) ->> v_col;
    CONTINUE WHEN v_pat IS NULL;
    BEGIN
      PERFORM '' ~* v_pat;
    EXCEPTION WHEN invalid_regular_expression THEN
      RAISE EXCEPTION 'body_style_nameplate_artifacts.% is not a valid regular expression: %', v_col, SQLERRM
        USING ERRCODE = 'invalid_regular_expression';
    END;
  END LOOP;
  RETURN NEW;
END $f$;
DROP TRIGGER IF EXISTS body_style_nameplate_artifacts_validate ON public.body_style_nameplate_artifacts;
CREATE TRIGGER body_style_nameplate_artifacts_validate
  BEFORE INSERT OR UPDATE OF body_style_pattern, make_pattern, model_pattern, genuine_pattern
  ON public.body_style_nameplate_artifacts FOR EACH ROW EXECUTE FUNCTION public.body_style_nameplate_artifacts_validate();

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.body_style_nameplate_artifacts'::regclass
                  AND conname = 'body_style_nameplate_artifacts_source_url_http') THEN
    ALTER TABLE public.body_style_nameplate_artifacts
      ADD CONSTRAINT body_style_nameplate_artifacts_source_url_http CHECK (source_url ~ '^https?://') NOT VALID;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.body_style_nameplate_artifacts'::regclass
                  AND conname = 'body_style_nameplate_artifacts_reason_given') THEN
    ALTER TABLE public.body_style_nameplate_artifacts
      ADD CONSTRAINT body_style_nameplate_artifacts_reason_given CHECK (length(btrim(reason)) > 0) NOT VALID;
  END IF;
END $$;
ALTER TABLE public.body_style_nameplate_artifacts VALIDATE CONSTRAINT body_style_nameplate_artifacts_source_url_http;
ALTER TABLE public.body_style_nameplate_artifacts VALIDATE CONSTRAINT body_style_nameplate_artifacts_reason_given;

SELECT public.register_reference_table('body_style_nameplate_artifacts', 'enforced', 'world_fact', 'source_url', NULL);
-- As 20261215204500 did for every world-fact table: only Wikipedia URLs are classified (secondary); nothing else is guessed.
UPDATE public.body_style_nameplate_artifacts SET source_kind = 'secondary'
 WHERE source_kind IS NULL AND source_url ~* '^https?://[a-z]+\.wikipedia\.org/';

INSERT INTO public.body_style_nameplate_artifacts
  (body_style_pattern, make_pattern, model_pattern, genuine_pattern, reason, source_url, run_id, cited_on, source_kind)
SELECT v.* FROM (VALUES
  ('^convertible$', '.*',
   '\y(crew|custom|club|quad|single|double|extended|super|regular|standard|access|king|mega|xtra|tri|tilt|chassis)[- ]?cab\y|\ycab[- ]?(plus|chassis|beside engine)\y',
   '\y(roadster|convertible|cabriolet|cabrio|soft ?top|drop ?top|phaeton|speedster|targa|volante)\y',
   'A pickup cab configuration (crew, club, quad, king, single, double, extended, custom cab; cab plus; chassis cab) is a closed truck cab, not a cabriolet. Bring a Trailer lot pages for such trucks carry "convertible" only in site navigation and other lots'' links (checked 2026-12-16: 1966 Ford F-100 Custom Cab lot 21,900; 2004 Ford F-350 Lariat Crew Cab lot 105,973). Models naming an open body keep it (genuine_pattern).',
   'https://en.wikipedia.org/wiki/Pickup_truck', 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216', DATE '2026-12-16', 'secondary'),
  ('^coupe$', '^suzuki$', '^gsx', NULL,
   'Suzuki GSX and GSX-R are motorcycles (sport bikes); a motorcycle has no coupe body. The recorded Coupe has no quote and no source.',
   'https://en.wikipedia.org/wiki/Suzuki_GSX-R_series', 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216', DATE '2026-12-16', 'secondary'),
  ('^coupe$', '^honda$', '^ct ?70\y', NULL,
   'The Honda CT70 is the North American name of the ST70 minibike (Honda ST series); a motorcycle has no coupe body. The recorded Coupe has no quote and no source.',
   'https://en.wikipedia.org/wiki/Honda_ST_series_(minibike)', 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216', DATE '2026-12-16', 'secondary')
) v(body_style_pattern, make_pattern, model_pattern, genuine_pattern, reason, source_url, run_id, cited_on, source_kind)
WHERE NOT EXISTS (SELECT 1 FROM public.body_style_nameplate_artifacts a
                   WHERE a.run_id = v.run_id AND a.model_pattern = v.model_pattern AND a.make_pattern = v.make_pattern);

-- Recompute the covered vehicles through the governed taxonomy drain (receipts in vehicle_taxonomy_revisions).
DO $$ DECLARE v_n integer; BEGIN
  IF to_regclass('public.vehicle_taxonomy_recompute_queue') IS NULL OR to_regclass('public.vehicles') IS NULL THEN RETURN; END IF;
  INSERT INTO public.vehicle_taxonomy_recompute_queue (vehicle_id, generation)
  SELECT v.id, s.generation
    FROM public.vehicles v CROSS JOIN public.vehicle_taxonomy_replay_state s
   WHERE s.id AND v.deleted_at IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND v.body_style ~* '^(convertible|coupe)$'
     AND EXISTS (SELECT 1 FROM public.body_style_nameplate_artifacts a
                  WHERE a.run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216' AND a.retired_at IS NULL
                    AND v.body_style ~* a.body_style_pattern AND coalesce(v.make, '') ~* a.make_pattern
                    AND coalesce(v.model, '') ~* a.model_pattern
                    AND (a.genuine_pattern IS NULL OR NOT coalesce(v.model, '') ~* a.genuine_pattern))
  ON CONFLICT (vehicle_id) DO UPDATE SET next_due_at = now(), consecutive_failures = 0, last_error = NULL;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RAISE NOTICE 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216: % vehicles queued for taxonomy recompute', v_n;
END $$;

COMMIT;
