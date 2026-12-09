-- Whole-listing observation layer (20261209280000).
--
-- WHY. Owner direction 2026-12-09: a listing is read whole and mispricing is spotted from patterns seen over
-- thousands of listings; "you have to identify patterns. That's the whole point of full analysis and data
-- normalization. Then computing patterns with SQL." Those listings vanish, so the layer (1) freezes each listing as
-- an append-only snapshot, (2) links later outcomes back, (3) lands every reading as a typed, normalized
-- observation against a controlled vocabulary with an evidence pointer, and (4) mines, in SQL, how each observation
-- and pair of observations shifts the price residual (sale vs v3 estimate) and the time to removal.
--
-- ROWS.
--   listing_observation_types  vocabulary: type_key, family, closed allowed_values, unit. Grows by rule row.
--   listing_observation_rules  fixed text regexes (versioned) mapping a sentence to (type_key, value_text).
--   listing_snapshots          append-only frozen listing (text, ask, photo url list, seller, clocks, content hash).
--                              Written by trigger on marketplace_listings whenever its content changes.
--   listing_outcomes           snapshot/listing -> later sold / delisted / price cut / relisted, citing the origin row.
--   listing_reads              versioned holistic verdicts (price, interval, confidence, reasons) with v3 alongside.
--   listing_observations       typed observation rows; subject = auction lot, marketplace listing or snapshot;
--                              evidence = text span (field, offset, excerpt) | photo ordinal in a snapshot | field.
--   listing_embeddings         pgvector, for similar-listing lookup (secondary).
--   listing_patterns           mined effects per segment: n, mean residual shift, shrunk effect, se, pairs, speed.
-- WRITERS. listing_obs_backfill_next(int) (cron listing-obs-backfill, archive lots then FB listings, keyset cursor);
--   trg_listing_snapshot_capture (marketplace_listings); listing_patterns_compute(text) (cron listing-patterns, daily).
-- No photo key column anywhere (photo evidence is an ordinal into a snapshot's photo_urls). No paid API.
-- REVERT: supabase/rollbacks/20261209280000_listing_observation_layer_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '170s';

DO $retry$
DECLARE i int;
BEGIN
  FOR i IN 1..12 LOOP
    BEGIN
      LOCK TABLE public.marketplace_listings IN SHARE ROW EXCLUSIVE MODE;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(4);
    END;
  END LOOP;
  RAISE EXCEPTION 'listing_observation_layer: marketplace_listings lock busy after 12 tries';
END
$retry$;

CREATE TABLE IF NOT EXISTS public.listing_observation_types (
  type_key text PRIMARY KEY,
  family text NOT NULL CHECK (family IN ('condition','originality','modification','restoration','mechanical','documentation',
                                         'spec','seller','listing_quality','photo_coverage','market','data')),
  value_type text NOT NULL DEFAULT 'enum' CHECK (value_type IN ('enum','numeric','bool')),
  allowed_values text[] NOT NULL,
  unit text,
  condition_descriptor_id uuid REFERENCES public.condition_taxonomy(descriptor_id),
  description text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  deprecated_at timestamptz
);

CREATE TABLE IF NOT EXISTS public.listing_observation_rules (
  rule_id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  type_key text NOT NULL REFERENCES public.listing_observation_types(type_key),
  value_text text NOT NULL,
  field text NOT NULL DEFAULT 'any' CHECK (field IN ('any','title','body')),
  pattern text NOT NULL,
  neg_pattern text,
  confidence real NOT NULL CHECK (confidence > 0 AND confidence <= 1),
  version text NOT NULL,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (type_key, value_text, version)
);

CREATE TABLE IF NOT EXISTS public.listing_snapshots (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  platform text NOT NULL,
  source_url text NOT NULL,
  marketplace_listing_id uuid REFERENCES public.marketplace_listings(id) ON DELETE SET NULL,
  vehicle_id uuid /* -> vehicles.id (FK deferred: vehicles is write-hot; adding it needs SHARE ROW EXCLUSIVE) */,
  page_snapshot_id uuid,              -- listing_page_snapshots.id when the raw page was fetched
  captured_at timestamptz NOT NULL DEFAULT now(),
  title text,
  description text,
  ask numeric,
  currency text NOT NULL DEFAULT 'USD',
  mileage int,
  location text,
  seller_name text,
  seller_profile_url text,
  photo_urls text[] NOT NULL DEFAULT '{}',
  n_photos int GENERATED ALWAYS AS (cardinality(photo_urls)) STORED,
  status text,
  first_seen_at timestamptz,
  last_seen_at timestamptz,
  removed_at timestamptz,
  attrs jsonb NOT NULL DEFAULT '{}'::jsonb,
  content_hash text NOT NULL,
  writer text NOT NULL,
  UNIQUE (platform, source_url, content_hash)
);
CREATE INDEX IF NOT EXISTS idx_listing_snapshots_ml ON public.listing_snapshots (marketplace_listing_id, captured_at DESC);
CREATE INDEX IF NOT EXISTS idx_listing_snapshots_vehicle ON public.listing_snapshots (vehicle_id) WHERE vehicle_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.listing_snapshots_append_only() RETURNS trigger LANGUAGE plpgsql AS $fn$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.content_hash = OLD.content_hash AND NEW.source_url = OLD.source_url
     AND NEW.title IS NOT DISTINCT FROM OLD.title AND NEW.description IS NOT DISTINCT FROM OLD.description
     AND NEW.ask IS NOT DISTINCT FROM OLD.ask AND NEW.photo_urls = OLD.photo_urls THEN
    RETURN NEW;  -- key re-pointing (vehicle_id / marketplace_listing_id after a merge) is allowed; content is frozen
  END IF;
  RAISE EXCEPTION 'listing_snapshots is append-only (% refused)', TG_OP;
END $fn$;
DROP TRIGGER IF EXISTS trg_listing_snapshots_append_only ON public.listing_snapshots;
CREATE TRIGGER trg_listing_snapshots_append_only BEFORE UPDATE OR DELETE ON public.listing_snapshots
  FOR EACH ROW EXECUTE FUNCTION public.listing_snapshots_append_only();

CREATE TABLE IF NOT EXISTS public.listing_outcomes (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  snapshot_id bigint REFERENCES public.listing_snapshots(id),
  marketplace_listing_id uuid REFERENCES public.marketplace_listings(id) ON DELETE SET NULL,
  auction_event_id uuid,
  vehicle_id uuid /* -> vehicles.id (FK deferred: vehicles is write-hot; adding it needs SHARE ROW EXCLUSIVE) */,
  outcome_kind text NOT NULL CHECK (outcome_kind IN ('sold','no_sale','delisted','price_cut','price_raise','relisted')),
  outcome_at timestamptz NOT NULL,
  price numeric,
  prev_price numeric,
  days_from_first_seen numeric,
  origin_table text NOT NULL,
  origin_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (origin_table, origin_id, outcome_kind, outcome_at)
);
CREATE INDEX IF NOT EXISTS idx_listing_snapshots_vehicle_pending ON public.listing_snapshots (captured_at) WHERE vehicle_id IS NULL;
CREATE INDEX IF NOT EXISTS idx_listing_outcomes_ml ON public.listing_outcomes (marketplace_listing_id);

CREATE TABLE IF NOT EXISTS public.listing_reads (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  snapshot_id bigint REFERENCES public.listing_snapshots(id),
  marketplace_listing_id uuid REFERENCES public.marketplace_listings(id) ON DELETE SET NULL,
  auction_event_id uuid,
  vehicle_id uuid /* -> vehicles.id (FK deferred: vehicles is write-hot; adding it needs SHARE ROW EXCLUSIVE) */,
  source_url text NOT NULL,
  reader text NOT NULL,                 -- who read (agent id / model), versioned with read_version
  read_version text NOT NULL,
  ask numeric,
  verdict text NOT NULL CHECK (verdict IN ('underpriced','fair','overpriced','cannot_tell')),
  price_est numeric,
  price_lo numeric,
  price_hi numeric,
  confidence real CHECK (confidence BETWEEN 0 AND 1),
  reasons jsonb NOT NULL DEFAULT '[]'::jsonb,   -- [{type_key, value_text, evidence}] mirrors listing_observations rows
  v3_value numeric, v3_low numeric, v3_high numeric, v3_confidence real,
  read_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.listing_observations (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  auction_event_id uuid,
  marketplace_listing_id uuid REFERENCES public.marketplace_listings(id) ON DELETE CASCADE,
  snapshot_id bigint REFERENCES public.listing_snapshots(id),
  vehicle_id uuid /* -> vehicles.id (FK deferred: vehicles is write-hot; adding it needs SHARE ROW EXCLUSIVE) */,
  read_id bigint REFERENCES public.listing_reads(id),
  type_key text NOT NULL REFERENCES public.listing_observation_types(type_key),
  value_text text NOT NULL,
  value_num numeric,
  evidence_kind text NOT NULL CHECK (evidence_kind IN ('text_span','photo','field','derived','holistic')),
  source_field text,                    -- title | body | <column name>
  span_start int,
  excerpt text,
  photo_ordinal int,                    -- index into listing_snapshots.photo_urls (1-based)
  confidence real NOT NULL CHECK (confidence > 0 AND confidence <= 1),
  extractor text NOT NULL,              -- txt-v1 | derived-v1 | read:<reader>
  rule_id int REFERENCES public.listing_observation_rules(rule_id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (auction_event_id IS NOT NULL OR marketplace_listing_id IS NOT NULL OR snapshot_id IS NOT NULL)
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_listing_obs_lot ON public.listing_observations (auction_event_id, type_key, value_text, extractor)
  WHERE auction_event_id IS NOT NULL AND read_id IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_listing_obs_ml ON public.listing_observations (marketplace_listing_id, type_key, value_text, extractor)
  WHERE marketplace_listing_id IS NOT NULL AND auction_event_id IS NULL AND read_id IS NULL;
CREATE INDEX IF NOT EXISTS idx_listing_obs_type ON public.listing_observations (type_key, value_text);
CREATE INDEX IF NOT EXISTS idx_listing_obs_read ON public.listing_observations (read_id) WHERE read_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.listing_embeddings (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  auction_event_id uuid,
  snapshot_id bigint REFERENCES public.listing_snapshots(id),
  vehicle_id uuid /* -> vehicles.id (FK deferred: vehicles is write-hot; adding it needs SHARE ROW EXCLUSIVE) */,
  model text NOT NULL,
  modality text NOT NULL CHECK (modality IN ('image_mean','text','joint')),
  embedding vector(512) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (auction_event_id, model, modality)
);

CREATE TABLE IF NOT EXISTS public.listing_patterns (
  run_id text NOT NULL,
  metric text NOT NULL,                 -- resid_v3 | resid_base | fb_days_to_removal
  segment text NOT NULL,                -- all | platform:<p> | family:<f>
  pattern text NOT NULL,                -- type_key=value  or  a=x & b=y
  arity int NOT NULL,
  n int NOT NULL,
  mean_shift double precision,          -- mean(metric | pattern) - mean(metric | segment)
  shrunk_shift double precision,        -- n/(n+k) * mean_shift
  pct_effect double precision,          -- exp(shrunk_shift)-1 for log residuals
  se double precision,
  t_stat double precision,
  interaction double precision,         -- pairs: mean_shift - (shift_a + shift_b)
  computed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, metric, segment, pattern)
);

CREATE TABLE IF NOT EXISTS public.listing_obs_cursors (
  source text PRIMARY KEY,
  last_key text NOT NULL DEFAULT '',
  done boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.listing_obs_cursors (source) VALUES ('v3bt'), ('sales'), ('fb') ON CONFLICT DO NOTHING;

INSERT INTO public.listing_observation_types (type_key, family, value_type, allowed_values, unit, description) VALUES
  ('cond.rust', 'condition', 'enum', '{present,claimed_free}'::text[], NULL, 'Rust mentioned as present, or claimed absent (a claim, not proof)'),
  ('cond.body_damage', 'condition', 'enum', '{present}'::text[], NULL, 'Dents, dings, accident or hail damage mentioned'),
  ('cond.cracks', 'condition', 'enum', '{present}'::text[], NULL, 'Cracked parts mentioned (glass, dash, panels)'),
  ('cond.paint', 'condition', 'enum', '{original,resprayed,worn_patina}'::text[], NULL, 'Paint state as described'),
  ('cond.running', 'condition', 'enum', '{runs_drives,non_running}'::text[], NULL, 'Running state as described'),
  ('cond.project', 'condition', 'enum', '{project,parts_car}'::text[], NULL, 'Listing self-describes as project or parts vehicle'),
  ('cond.interior', 'condition', 'enum', '{redone,needs_work}'::text[], NULL, 'Interior state as described'),
  ('cond.frame', 'condition', 'enum', '{rot}'::text[], NULL, 'Frame / floor rot or rust-through mentioned'),
  ('orig.numbers_matching', 'originality', 'enum', '{true}'::text[], NULL, 'Numbers-matching claim'),
  ('orig.survivor', 'originality', 'enum', '{unrestored}'::text[], NULL, 'Unrestored / survivor / all-original claim'),
  ('orig.owners', 'originality', 'enum', '{one_owner,two_owner}'::text[], NULL, 'Ownership count claim'),
  ('orig.miles', 'originality', 'enum', '{original_claimed}'::text[], NULL, 'Original/actual miles claim'),
  ('data.mileage', 'data', 'enum', '{tmu,known,unknown}'::text[], 'mi', 'Mileage availability; value_num holds miles when known'),
  ('data.vin', 'data', 'enum', '{present,absent}'::text[], NULL, 'VIN present on the listing/vehicle'),
  ('mod.restomod', 'modification', 'enum', '{true}'::text[], NULL, 'Restomod / pro-touring'),
  ('mod.engine_swap', 'modification', 'enum', '{true}'::text[], NULL, 'Engine swap'),
  ('mod.suspension', 'modification', 'enum', '{lifted,lowered}'::text[], NULL, 'Suspension height modified'),
  ('mod.aftermarket', 'modification', 'enum', '{present}'::text[], NULL, 'Generic aftermarket / modified / custom language'),
  ('rest.level', 'restoration', 'enum', '{frame_off,restored,concours}'::text[], NULL, 'Restoration level claimed'),
  ('mech.engine', 'mechanical', 'enum', '{rebuilt}'::text[], NULL, 'Engine rebuilt / new / crate'),
  ('mech.transmission', 'mechanical', 'enum', '{rebuilt}'::text[], NULL, 'Transmission rebuilt / new'),
  ('mech.service', 'mechanical', 'enum', '{recent}'::text[], NULL, 'Recent service or new wear parts'),
  ('doc.records', 'documentation', 'enum', '{present}'::text[], NULL, 'Service records / receipts / documentation'),
  ('doc.factory_paper', 'documentation', 'enum', '{present}'::text[], NULL, 'Factory paper (window sticker, build sheet, Marti, PHS-like)'),
  ('doc.title', 'documentation', 'enum', '{clean,branded,no_title}'::text[], NULL, 'Title status claim'),
  ('spec.drivetrain', 'spec', 'enum', '{4wd}'::text[], NULL, '4WD/AWD'),
  ('spec.transmission', 'spec', 'enum', '{manual,automatic}'::text[], NULL, 'Transmission type'),
  ('spec.engine', 'spec', 'enum', '{big_block,diesel}'::text[], NULL, 'Notable engine'),
  ('spec.ac', 'spec', 'enum', '{factory_ac}'::text[], NULL, 'Factory / working A/C'),
  ('seller.type', 'seller', 'enum', '{dealer,private,auction_house}'::text[], NULL, 'Seller type (dealer language or channel)'),
  ('seller.motivation', 'seller', 'enum', '{motivated}'::text[], NULL, 'Seller motivation cues'),
  ('seller.terms', 'seller', 'enum', '{firm,obo,trades}'::text[], NULL, 'Price terms'),
  ('seller.tone', 'seller', 'enum', '{no_lowballers}'::text[], NULL, 'Defensive pricing tone'),
  ('listing.reason_stated', 'listing_quality', 'enum', '{true}'::text[], NULL, 'Reason for selling stated'),
  ('listing.desc_len', 'listing_quality', 'enum', '{none,short,medium,long}'::text[], 'chars', 'Description length bucket; value_num = chars'),
  ('listing.all_caps', 'listing_quality', 'enum', '{true}'::text[], NULL, 'Description mostly upper case'),
  ('photo.count', 'photo_coverage', 'enum', '{p0,p1_9,p10_39,p40_99,p100_plus}'::text[], 'photos', 'Photo count bucket; value_num = count'),
  ('photo.zone_hidden', 'photo_coverage', 'enum', '{frame,underside,interior,engine,rear,cab_corners,rockers}'::text[], NULL, 'A zone the photos do not show (holistic read)'),
  ('photo.zone_shown', 'photo_coverage', 'enum', '{frame,underside,interior,engine,rear,cab_corners,rockers}'::text[], NULL, 'A zone the photos show (holistic read)'),
  ('market.days_on_market', 'market', 'enum', '{d0_7,d8_30,d31_90,d90_plus}'::text[], 'days', 'Days since first seen; value_num = days'),
  ('market.price_change', 'market', 'enum', '{cut,raise,none}'::text[], 'pct', 'Price history; value_num = pct change from first ask'),
  ('market.relisted', 'market', 'enum', '{true}'::text[], NULL, 'Reappeared after disappearing'),
  ('market.channel', 'market', 'enum', '{auction,dealer,private}'::text[], NULL, 'Sale channel')
ON CONFLICT (type_key) DO UPDATE SET family = EXCLUDED.family, allowed_values = EXCLUDED.allowed_values, unit = EXCLUDED.unit, description = EXCLUDED.description;

INSERT INTO public.listing_observation_rules (type_key, value_text, field, pattern, neg_pattern, confidence, version) VALUES
  ('cond.rust', 'present', 'any', '\mrust(y|ed|ing)?\M', '\m(no|zero|without|minimal|free of)\s+(visible\s+|surface\s+)?rust|\mrust[- ]free\M', 0.6, 'txt-v1'),
  ('cond.rust', 'claimed_free', 'any', '\mrust[- ]free\M|\m(no|zero)\s+rust\M|\mfree of rust', NULL, 0.6, 'txt-v1'),
  ('cond.body_damage', 'present', 'any', '\m(dents?|dented|dings?|hail damage|body damage|accident damage|fender bender)\M', '\mno (dents|dings)', 0.6, 'txt-v1'),
  ('cond.cracks', 'present', 'any', '\m(cracked|cracks?)\M', NULL, 0.5, 'txt-v1'),
  ('cond.paint', 'original', 'any', '\moriginal paint\M', NULL, 0.7, 'txt-v1'),
  ('cond.paint', 'resprayed', 'any', '\m(repaint(ed)?|respray(ed)?|refinished)\M', NULL, 0.6, 'txt-v1'),
  ('cond.paint', 'worn_patina', 'any', '\m(needs paint|faded paint|patina|clear ?coat (peel|fail))', NULL, 0.6, 'txt-v1'),
  ('cond.running', 'runs_drives', 'any', '\mruns (and|&) drives\M|\m(runs|drives) (great|well|strong|excellent)\M|\mdaily driv', NULL, 0.6, 'txt-v1'),
  ('cond.running', 'non_running', 'any', '\m(not running|non[- ]?runn?(ing|er)|does ?n.?t run|does not run|won.?t start|no start|seized|blown (engine|motor|head gasket))\M', NULL, 0.7, 'txt-v1'),
  ('cond.project', 'project', 'any', '\m(project( car| truck)?|needs (work|tlc|restoration|everything)|barn find|for restoration)\M', '\mproject (completed|finished)', 0.7, 'txt-v1'),
  ('cond.project', 'parts_car', 'any', '\m(parts (car|truck|only)|for parts)\M', NULL, 0.8, 'txt-v1'),
  ('cond.interior', 'redone', 'any', '\m(new|redone|reupholstered|recovered|refreshed|restored) (interior|upholstery|seats|seat covers|headliner|carpet)\M', NULL, 0.6, 'txt-v1'),
  ('cond.interior', 'needs_work', 'any', '\m(interior needs|seats? (are |is )?(torn|ripped|cracked)|torn seat|cracked dash)', NULL, 0.6, 'txt-v1'),
  ('cond.frame', 'rot', 'any', '\mframe (rot|rust|damage)|\mrotted\M|\mrust(ed)? through\M|\mfloor ?(pans?|boards?) (need|rusted|rotted|have)', NULL, 0.7, 'txt-v1'),
  ('orig.numbers_matching', 'true', 'any', '\mnumbers[- ]matching\M|\mmatching[- ]numbers\M', NULL, 0.7, 'txt-v1'),
  ('orig.survivor', 'unrestored', 'any', '\m(unrestored|survivor|all[- ]original|original condition)\M', NULL, 0.6, 'txt-v1'),
  ('orig.owners', 'one_owner', 'any', '\m(one|1|single)[- ]owner\M', NULL, 0.7, 'txt-v1'),
  ('orig.owners', 'two_owner', 'any', '\m(two|2)[- ]owner\M', NULL, 0.6, 'txt-v1'),
  ('orig.miles', 'original_claimed', 'any', '\m(original|actual|documented|verified) mil(es|eage)\M', NULL, 0.6, 'txt-v1'),
  ('data.mileage', 'tmu', 'any', '\m(tmu|true mileage unknown|mileage unknown|exempt mileage)\M', NULL, 0.8, 'txt-v1'),
  ('mod.restomod', 'true', 'any', '\m(resto[- ]?mod|pro[- ]?touring)\M', NULL, 0.8, 'txt-v1'),
  ('mod.engine_swap', 'true', 'any', '\m(ls[0-9]?[- ]swap(ped)?|engine swap|swapped|coyote swap|cummins swap)\M', NULL, 0.7, 'txt-v1'),
  ('mod.suspension', 'lifted', 'any', '\m(lifted|lift kit|leveling kit)\M', NULL, 0.7, 'txt-v1'),
  ('mod.suspension', 'lowered', 'any', '\m(lowered|bagged|air ride|slammed)\M', NULL, 0.7, 'txt-v1'),
  ('mod.aftermarket', 'present', 'any', '\m(aftermarket|upgraded|modified|custom)\M', NULL, 0.5, 'txt-v1'),
  ('rest.level', 'frame_off', 'any', '\m(frame[- ]off|rotisserie|body[- ]off)\M', NULL, 0.8, 'txt-v1'),
  ('rest.level', 'restored', 'any', '\m(restored|fully restored|professionally restored|restoration (was )?(completed|done))\M', '\m(for|needs?|awaiting) restoration', 0.6, 'txt-v1'),
  ('rest.level', 'concours', 'any', '\m(concours|award[- ]winning|best in show|ncrs|aaca)\M', NULL, 0.7, 'txt-v1'),
  ('mech.engine', 'rebuilt', 'any', '\m(rebuilt|fresh|new|remanufactured|crate) (engine|motor|long ?block|short ?block)\M|\m(engine|motor) (was |has been )?rebuilt', NULL, 0.7, 'txt-v1'),
  ('mech.transmission', 'rebuilt', 'any', '\m(rebuilt|new|fresh) (transmission|trans|tranny|gearbox)\M', NULL, 0.7, 'txt-v1'),
  ('mech.service', 'recent', 'any', '\mrecent(ly)? (service|serviced|tune|maintenance)|\mnew (brakes|tires|battery|fuel pump|water pump|radiator|clutch)\M', NULL, 0.6, 'txt-v1'),
  ('doc.records', 'present', 'any', '\m(service records|maintenance records|records (from|since|dating)|documentation|documented history|receipts)\M', NULL, 0.6, 'txt-v1'),
  ('doc.factory_paper', 'present', 'any', '\m(window sticker|build sheet|protect-o-plate|marti report|certificate of authenticity|kardex|heritage certificate|tank sticker|spid)\M', NULL, 0.8, 'txt-v1'),
  ('doc.title', 'clean', 'any', '\mclean (title|carfax|autocheck)\M', NULL, 0.7, 'txt-v1'),
  ('doc.title', 'branded', 'any', '\m(salvage|rebuilt|reconstructed|branded|flood) title\M', NULL, 0.8, 'txt-v1'),
  ('doc.title', 'no_title', 'any', '\m(no title|bill of sale only|lost title|title (is )?missing)\M', NULL, 0.8, 'txt-v1'),
  ('spec.drivetrain', '4wd', 'any', '\m(4x4|4wd|four[- ]wheel[- ]drive|awd|k[12]0|k[15]500)\M', NULL, 0.7, 'txt-v1'),
  ('spec.transmission', 'manual', 'any', '\m([3-6][- ]speed manual|manual (transmission|gearbox)|stick shift|[4-6][- ]?spd|three[- ]on[- ]the[- ]tree|muncie|getrag|tremec|nv4500|sm465)\M', NULL, 0.7, 'txt-v1'),
  ('spec.transmission', 'automatic', 'any', '\m(automatic|auto trans|th350|th400|turbo[- ]?(350|400)|4l60|4l80|700r4|powerglide)\M', NULL, 0.6, 'txt-v1'),
  ('spec.engine', 'big_block', 'any', '\m(big[- ]block|454|427|396|440|460|429|502)\M', NULL, 0.5, 'txt-v1'),
  ('spec.engine', 'diesel', 'any', '\m(diesel|cummins|duramax|powerstroke|power stroke|tdi)\M', NULL, 0.7, 'txt-v1'),
  ('spec.ac', 'factory_ac', 'any', '\m(factory a/?c|factory air|ice[- ]cold a/?c|working a/?c)', NULL, 0.6, 'txt-v1'),
  ('seller.type', 'dealer', 'any', '\m(financing (available|options)|we finance|our (inventory|showroom|dealership)|call (us|today)|stock ?#|warranty available|trade[- ]ins? welcome)', NULL, 0.6, 'txt-v1'),
  ('seller.motivation', 'motivated', 'any', '\m(must sell|needs? (gone|to go|to sell)|moving|motivated|priced to sell|quick sale|divorce)\M', NULL, 0.6, 'txt-v1'),
  ('seller.terms', 'firm', 'any', '\m(price is firm|firm on price|no negotiation|firm)\M', NULL, 0.5, 'txt-v1'),
  ('seller.terms', 'obo', 'any', '\m(obo|or best offer|negotiable|make (an |me an )?offer)\M', NULL, 0.6, 'txt-v1'),
  ('seller.terms', 'trades', 'any', '\m(open to trades|will trade|trades? considered|trade for)\M', NULL, 0.6, 'txt-v1'),
  ('seller.tone', 'no_lowballers', 'any', '\m(no low ?ball|lowballers|no tire kickers|serious (inquiries|buyers) only|don.?t waste)', NULL, 0.7, 'txt-v1'),
  ('listing.reason_stated', 'true', 'any', '\m(reason for selling|selling because|no longer (need|use)|downsizing|lost interest)', NULL, 0.6, 'txt-v1')
ON CONFLICT (type_key, value_text, version) DO UPDATE SET pattern = EXCLUDED.pattern, neg_pattern = EXCLUDED.neg_pattern, confidence = EXCLUDED.confidence;

-- ---------------------------------------------------------------------------------------------------------------
-- Text -> typed observations (fixed, versioned rule rows; a mention lands as a claim with its sentence as witness)
CREATE OR REPLACE FUNCTION public.listing_text_observe(p_title text, p_body text)
RETURNS TABLE (type_key text, value_text text, source_field text, span_start int, excerpt text, confidence real, rule_id int)
LANGUAGE sql STABLE SET search_path = public AS $fn$
  SELECT DISTINCT ON (r.type_key, r.value_text)
         r.type_key, r.value_text, f.field,
         regexp_instr(f.txt, r.pattern, 1, 1, 0, 'i'),
         left(regexp_replace(substr(f.txt, greatest(regexp_instr(f.txt, r.pattern, 1, 1, 0, 'i') - 60, 1), 180), '\s+', ' ', 'g'), 180),
         r.confidence, r.rule_id
  FROM public.listing_observation_rules r
  CROSS JOIN LATERAL (VALUES (1, 'title', coalesce(p_title, '')), (2, 'body', coalesce(p_body, ''))) f(ord, field, txt)
  WHERE r.active AND (r.field = 'any' OR r.field = f.field)
    AND f.txt ~* r.pattern
    AND (r.neg_pattern IS NULL OR (coalesce(p_title, '') || ' ' || coalesce(p_body, '')) !~* r.neg_pattern)
  ORDER BY r.type_key, r.value_text, f.ord
$fn$;

CREATE OR REPLACE FUNCTION public.listing_bucket(p_type text, p_n numeric) RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
  SELECT CASE p_type
    WHEN 'listing.desc_len' THEN CASE WHEN p_n IS NULL OR p_n < 1 THEN 'none' WHEN p_n < 300 THEN 'short' WHEN p_n < 1500 THEN 'medium' ELSE 'long' END
    WHEN 'photo.count' THEN CASE WHEN p_n IS NULL OR p_n < 1 THEN 'p0' WHEN p_n < 10 THEN 'p1_9' WHEN p_n < 40 THEN 'p10_39' WHEN p_n < 100 THEN 'p40_99' ELSE 'p100_plus' END
    WHEN 'market.days_on_market' THEN CASE WHEN p_n < 8 THEN 'd0_7' WHEN p_n < 31 THEN 'd8_30' WHEN p_n < 91 THEN 'd31_90' ELSE 'd90_plus' END
  END
$fn$;

-- ---------------------------------------------------------------------------------------------------------------
-- Archive lots (sold/no-sale auction events): text + derived observations, keyset by auction_event_id.
CREATE OR REPLACE FUNCTION public.listing_obs_backfill_lots(p_source text, p_limit int DEFAULT 800)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_cur uuid; v_max uuid; v_n int := 0; v_bt text;
BEGIN
  SELECT coalesce(nullif(last_key, ''), '00000000-0000-0000-0000-000000000000')::uuid INTO v_cur
  FROM public.listing_obs_cursors WHERE source = p_source FOR UPDATE;
  SELECT run_id INTO v_bt FROM public.pricing_v3_backtest ORDER BY scored_at DESC NULLS LAST LIMIT 1;

  CREATE TEMP TABLE _lob (auction_event_id uuid PRIMARY KEY, vehicle_id uuid, platform text, mileage int, n_photos int) ON COMMIT DROP;
  IF p_source = 'v3bt' THEN
    INSERT INTO _lob SELECT DISTINCT ON (b.auction_event_id) b.auction_event_id, b.vehicle_id, b.platform,
           s.mileage, nullif(b.evidence->>'n_photos', '')::int
    FROM public.pricing_v3_backtest b LEFT JOIN public.pricing_v2_sales s ON s.auction_event_id = b.auction_event_id
    WHERE b.run_id = v_bt AND b.auction_event_id > v_cur
    ORDER BY b.auction_event_id LIMIT p_limit;
  ELSE
    INSERT INTO _lob SELECT DISTINCT ON (s.auction_event_id) s.auction_event_id, s.vehicle_id, s.platform, s.mileage, NULL::int
    FROM public.pricing_v2_sales s WHERE s.auction_event_id > v_cur AND s.vehicle_id IS NOT NULL
    ORDER BY s.auction_event_id LIMIT p_limit;
  END IF;
  SELECT auction_event_id INTO v_max FROM _lob ORDER BY auction_event_id DESC LIMIT 1;
  IF v_max IS NULL THEN
    UPDATE public.listing_obs_cursors SET done = true, updated_at = now() WHERE source = p_source;
    RETURN 0;
  END IF;

  INSERT INTO public.listing_observations (auction_event_id, vehicle_id, type_key, value_text, evidence_kind, source_field,
         span_start, excerpt, confidence, extractor, rule_id)
  SELECT l.auction_event_id, l.vehicle_id, t.type_key, t.value_text, 'text_span', t.source_field, t.span_start, t.excerpt,
         t.confidence, 'txt-v1', t.rule_id
  FROM _lob l JOIN public.vehicles v ON v.id = l.vehicle_id
  CROSS JOIN LATERAL public.listing_text_observe(
      coalesce(v.listing_title, v.bat_listing_title, v.title, '') || ' ' || coalesce(v.model, ''),
      coalesce(v.highlights, '') || ' ' || coalesce(v.modifications, '') || ' ' || coalesce(v.known_flaws, '') || ' ' || left(coalesce(v.description, ''), 6000)) t
  ON CONFLICT (auction_event_id, type_key, value_text, extractor) WHERE auction_event_id IS NOT NULL AND read_id IS NULL DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;

  INSERT INTO public.listing_observations (auction_event_id, vehicle_id, type_key, value_text, value_num, evidence_kind, source_field, confidence, extractor)
  SELECT l.auction_event_id, l.vehicle_id, d.type_key, d.value_text, d.value_num, 'field', d.source_field, d.conf, 'derived-v1'
  FROM _lob l JOIN public.vehicles v ON v.id = l.vehicle_id
  CROSS JOIN LATERAL (VALUES
      ('listing.desc_len', public.listing_bucket('listing.desc_len', length(coalesce(v.description, ''))), length(coalesce(v.description, ''))::numeric, 'vehicles.description', 1.0::real),
      ('data.mileage', CASE WHEN l.mileage IS NULL THEN 'unknown' ELSE 'known' END, l.mileage::numeric, 'pricing_v2_sales.mileage', 1.0::real),
      ('data.vin', CASE WHEN length(coalesce(v.vin, '')) >= 11 THEN 'present' ELSE 'absent' END, NULL::numeric, 'vehicles.vin', 1.0::real),
      ('market.channel', 'auction', NULL::numeric, 'pricing_v2_sales.platform', 1.0::real),
      ('photo.count', CASE WHEN l.n_photos IS NULL THEN NULL ELSE public.listing_bucket('photo.count', l.n_photos) END, l.n_photos::numeric, 'vehicle_images(count)', 1.0::real)
  ) d(type_key, value_text, value_num, source_field, conf)
  WHERE d.value_text IS NOT NULL
  ON CONFLICT (auction_event_id, type_key, value_text, extractor) WHERE auction_event_id IS NOT NULL AND read_id IS NULL DO NOTHING;

  UPDATE public.listing_obs_cursors SET last_key = v_max::text, updated_at = now() WHERE source = p_source;
  RETURN (SELECT count(*) FROM _lob)::int;
END $fn$;

-- ---------------------------------------------------------------------------------------------------------------
-- Snapshot of one marketplace listing row (content-hash dedupe; append-only).
CREATE OR REPLACE FUNCTION public.listing_snapshot_capture_row(m public.marketplace_listings, p_writer text)
RETURNS bigint LANGUAGE plpgsql SET search_path = public AS $fn$
DECLARE v_id bigint; v_hash text;
BEGIN
  IF m.url IS NULL THEN RETURN NULL; END IF;
  v_hash := md5(concat_ws('|', m.title, m.description, coalesce(m.current_price, m.price)::text,
                          array_to_string(coalesce(m.all_images, ARRAY[m.image_url]), ','), lower(m.status), m.mileage::text, m.removed_at::text));
  INSERT INTO public.listing_snapshots (platform, source_url, marketplace_listing_id, vehicle_id, title, description, ask, mileage,
         location, seller_name, seller_profile_url, photo_urls, status, first_seen_at, last_seen_at, removed_at, attrs, content_hash, writer)
  VALUES (coalesce(m.platform, 'facebook_marketplace'), m.url, m.id, m.vehicle_id, m.title, m.description,
          coalesce(m.current_price, m.price), m.mileage, m.location, m.seller_name, m.seller_profile_url,
          coalesce(m.all_images, CASE WHEN m.image_url IS NULL THEN '{}'::text[] ELSE ARRAY[m.image_url] END),
          m.status, coalesce(m.first_seen_at, m.created_at), m.last_seen_at, m.removed_at,
          jsonb_strip_nulls(jsonb_build_object('year', coalesce(m.parsed_year, m.extracted_year), 'make', m.parsed_make, 'model', m.parsed_model,
            'transmission', m.transmission, 'exterior_color', m.exterior_color, 'listed_days_ago', m.listed_days_ago,
            'facebook_id', m.facebook_id, 'removal_reason', m.removal_reason)),
          v_hash, p_writer)
  ON CONFLICT (platform, source_url, content_hash) DO NOTHING
  RETURNING id INTO v_id;
  RETURN v_id;
END $fn$;

CREATE OR REPLACE FUNCTION public.listing_outcome_from_ml(o public.marketplace_listings, n public.marketplace_listings)
RETURNS int LANGUAGE plpgsql SET search_path = public AS $fn$
DECLARE v_new numeric := coalesce(n.current_price, n.price); v_old numeric := coalesce(o.current_price, o.price);
        v_first timestamptz := coalesce(n.first_seen_at, n.created_at); v_c int := 0;
BEGIN
  INSERT INTO public.listing_outcomes (marketplace_listing_id, vehicle_id, outcome_kind, outcome_at, price, prev_price, days_from_first_seen, origin_table, origin_id)
  SELECT n.id, n.vehicle_id, k.kind, k.at, v_new, v_old, extract(epoch FROM (k.at - v_first)) / 86400.0, 'marketplace_listings', n.id::text
  FROM (VALUES
    ('delisted', n.removed_at, n.removed_at IS NOT NULL AND (o.id IS NULL OR o.removed_at IS NULL)),
    ('relisted', now(), o.id IS NOT NULL AND o.removed_at IS NOT NULL AND n.removed_at IS NULL),
    ('sold', coalesce(n.removed_at, n.last_seen_at, now()), lower(coalesce(n.status, '')) = 'sold' AND lower(coalesce(o.status, '')) <> 'sold'),
    ('price_cut', now(), o.id IS NOT NULL AND v_new < v_old),
    ('price_raise', now(), o.id IS NOT NULL AND v_new > v_old)
  ) k(kind, at, fire)
  WHERE k.fire AND k.at IS NOT NULL
  ON CONFLICT (origin_table, origin_id, outcome_kind, outcome_at) DO NOTHING;
  GET DIAGNOSTICS v_c = ROW_COUNT;
  RETURN v_c;
END $fn$;

CREATE OR REPLACE FUNCTION public.trg_listing_snapshot_capture() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $fn$
BEGIN
  BEGIN
    PERFORM public.listing_snapshot_capture_row(NEW, 'trg_listing_snapshot_capture');
    IF TG_OP = 'UPDATE' THEN PERFORM public.listing_outcome_from_ml(OLD, NEW); END IF;
  EXCEPTION WHEN OTHERS THEN
    -- never block ingestion; the failure is visible in the log and the snapshot gauge goes flat
    RAISE WARNING 'listing snapshot capture failed for %: %', NEW.id, SQLERRM;
  END;
  RETURN NULL;
END $fn$;
DROP TRIGGER IF EXISTS trg_listing_snapshot_capture_ins ON public.marketplace_listings;
CREATE TRIGGER trg_listing_snapshot_capture_ins AFTER INSERT ON public.marketplace_listings
  FOR EACH ROW EXECUTE FUNCTION public.trg_listing_snapshot_capture();
DROP TRIGGER IF EXISTS trg_listing_snapshot_capture_upd ON public.marketplace_listings;
CREATE TRIGGER trg_listing_snapshot_capture_upd AFTER UPDATE OF title, description, price, current_price, all_images, status, removed_at, mileage
  ON public.marketplace_listings FOR EACH ROW
  WHEN (OLD.title IS DISTINCT FROM NEW.title OR OLD.description IS DISTINCT FROM NEW.description OR OLD.price IS DISTINCT FROM NEW.price
        OR OLD.current_price IS DISTINCT FROM NEW.current_price OR OLD.all_images IS DISTINCT FROM NEW.all_images
        OR OLD.status IS DISTINCT FROM NEW.status OR OLD.removed_at IS DISTINCT FROM NEW.removed_at OR OLD.mileage IS DISTINCT FROM NEW.mileage)
  EXECUTE FUNCTION public.trg_listing_snapshot_capture();

-- FB / marketplace backfill: seed a snapshot, outcomes and observations for existing listings (keyset by id).
CREATE OR REPLACE FUNCTION public.listing_obs_backfill_fb(p_limit int DEFAULT 1000)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_cur uuid; v_max uuid; v_cnt int;
BEGIN
  SELECT coalesce(nullif(last_key, ''), '00000000-0000-0000-0000-000000000000')::uuid INTO v_cur
  FROM public.listing_obs_cursors WHERE source = 'fb' FOR UPDATE;
  CREATE TEMP TABLE _lfb ON COMMIT DROP AS SELECT * FROM public.marketplace_listings WHERE id > v_cur ORDER BY id LIMIT p_limit;
  SELECT (SELECT id FROM _lfb ORDER BY id DESC LIMIT 1), count(*) INTO v_max, v_cnt FROM _lfb;
  IF v_max IS NULL THEN
    UPDATE public.listing_obs_cursors SET done = true, updated_at = now() WHERE source = 'fb';
    RETURN 0;
  END IF;

  PERFORM public.listing_snapshot_capture_row(m, 'listing_obs_backfill_fb') FROM public.marketplace_listings m WHERE m.id IN (SELECT id FROM _lfb);
  PERFORM public.listing_outcome_from_ml(NULL::public.marketplace_listings, m) FROM public.marketplace_listings m WHERE m.id IN (SELECT id FROM _lfb);

  INSERT INTO public.listing_observations (marketplace_listing_id, vehicle_id, type_key, value_text, evidence_kind, source_field,
         span_start, excerpt, confidence, extractor, rule_id)
  SELECT m.id, m.vehicle_id, t.type_key, t.value_text, 'text_span', t.source_field, t.span_start, t.excerpt, t.confidence, 'txt-v1', t.rule_id
  FROM _lfb m CROSS JOIN LATERAL public.listing_text_observe(m.title, left(coalesce(m.description, ''), 6000)) t
  ON CONFLICT (marketplace_listing_id, type_key, value_text, extractor)
    WHERE marketplace_listing_id IS NOT NULL AND auction_event_id IS NULL AND read_id IS NULL DO NOTHING;

  INSERT INTO public.listing_observations (marketplace_listing_id, vehicle_id, type_key, value_text, value_num, evidence_kind, source_field, confidence, extractor)
  SELECT m.id, m.vehicle_id, d.type_key, d.value_text, d.value_num, 'field', d.source_field, 1.0, 'derived-v1'
  FROM _lfb m CROSS JOIN LATERAL (VALUES
      ('listing.desc_len', public.listing_bucket('listing.desc_len', length(coalesce(m.description, ''))), length(coalesce(m.description, ''))::numeric, 'marketplace_listings.description'),
      ('photo.count', public.listing_bucket('photo.count', cardinality(m.all_images)), cardinality(m.all_images)::numeric, 'marketplace_listings.all_images'),
      ('data.mileage', CASE WHEN m.mileage IS NULL OR m.mileage IN (0, 999999, 123456) THEN 'unknown' ELSE 'known' END, m.mileage::numeric, 'marketplace_listings.mileage'),
      ('market.days_on_market', public.listing_bucket('market.days_on_market',
           extract(epoch FROM (coalesce(m.removed_at, m.last_seen_at) - coalesce(m.first_seen_at, m.created_at))) / 86400.0),
         round((extract(epoch FROM (coalesce(m.removed_at, m.last_seen_at) - coalesce(m.first_seen_at, m.created_at))) / 86400.0)::numeric, 1), 'marketplace_listings.first_seen_at/removed_at'),
      ('market.channel', 'private', NULL::numeric, 'marketplace_listings.platform')
  ) d(type_key, value_text, value_num, source_field)
  WHERE d.value_text IS NOT NULL
  ON CONFLICT (marketplace_listing_id, type_key, value_text, extractor)
    WHERE marketplace_listing_id IS NOT NULL AND auction_event_id IS NULL AND read_id IS NULL DO NOTHING;

  UPDATE public.listing_obs_cursors SET last_key = v_max::text, updated_at = now() WHERE source = 'fb';
  RETURN v_cnt;
END $fn$;

CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(p_limit int DEFAULT 800)
RETURNS text LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_src text; v_n int;
BEGIN
  SELECT source INTO v_src FROM public.listing_obs_cursors WHERE NOT done
  ORDER BY CASE source WHEN 'v3bt' THEN 1 WHEN 'fb' THEN 2 ELSE 3 END LIMIT 1;
  IF v_src IS NULL THEN RETURN 'all done'; END IF;
  IF v_src = 'fb' THEN v_n := public.listing_obs_backfill_fb(p_limit);
  ELSE v_n := public.listing_obs_backfill_lots(v_src, p_limit); END IF;
  RETURN v_src || ':' || v_n;
END $fn$;

-- ---------------------------------------------------------------------------------------------------------------
-- Pattern mining: how each observation (and pair) shifts the log price residual vs v3, and FB time to removal.
CREATE OR REPLACE FUNCTION public.listing_patterns_compute(p_bt_run text DEFAULT NULL, p_k double precision DEFAULT 30, p_min_n int DEFAULT 30)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_bt text := p_bt_run; v_label text; v_n int;
BEGIN
  IF v_bt IS NULL THEN SELECT run_id INTO v_bt FROM public.pricing_v3_backtest ORDER BY scored_at DESC NULLS LAST LIMIT 1; END IF;
  v_label := 'pat-' || v_bt;
  DELETE FROM public.listing_patterns WHERE run_id = v_label;

  CREATE TEMP TABLE _r ON COMMIT DROP AS
  SELECT DISTINCT ON (auction_event_id) auction_event_id, platform, (actual_lp - pred_lp) AS r3, (actual_lp - lp_base) AS rb
  FROM public.pricing_v3_backtest WHERE run_id = v_bt AND pred_lp IS NOT NULL AND actual_lp IS NOT NULL
  ORDER BY auction_event_id, scored_at DESC;
  CREATE TEMP TABLE _o ON COMMIT DROP AS
  SELECT DISTINCT o.auction_event_id, o.type_key || '=' || o.value_text AS pat
  FROM public.listing_observations o JOIN _r USING (auction_event_id) WHERE o.read_id IS NULL;
  CREATE TEMP TABLE _m ON COMMIT DROP AS
  SELECT m.metric, s.segment, r.auction_event_id, CASE m.metric WHEN 'resid_v3' THEN r.r3 ELSE r.rb END AS y
  FROM _r r CROSS JOIN (VALUES ('resid_v3'), ('resid_base')) m(metric)
  CROSS JOIN LATERAL (VALUES ('all'), ('platform:' || coalesce(r.platform, '?'))) s(segment);

  INSERT INTO public.listing_patterns (run_id, metric, segment, pattern, arity, n, mean_shift, shrunk_shift, pct_effect, se, t_stat)
  SELECT v_label, x.metric, x.segment, x.pat, 1, x.n, x.d, x.n / (x.n + p_k) * x.d, exp(x.n / (x.n + p_k) * x.d) - 1,
         x.sd / sqrt(x.n), CASE WHEN x.sd > 0 THEN x.d / (x.sd / sqrt(x.n)) END
  FROM (SELECT m.metric, m.segment, o.pat, count(*)::int n, avg(m.y) - b.mu d, stddev_samp(m.y) sd
        FROM _m m JOIN _o o USING (auction_event_id)
        JOIN (SELECT metric, segment, avg(y) mu FROM _m GROUP BY 1, 2) b USING (metric, segment)
        GROUP BY m.metric, m.segment, o.pat, b.mu HAVING count(*) >= p_min_n) x;

  INSERT INTO public.listing_patterns (run_id, metric, segment, pattern, arity, n, mean_shift, shrunk_shift, pct_effect, se, t_stat, interaction)
  SELECT v_label, 'resid_v3', 'all', x.pa || ' & ' || x.pb, 2, x.n, x.d, x.n / (x.n + p_k) * x.d, exp(x.n / (x.n + p_k) * x.d) - 1,
         x.sd / sqrt(x.n), CASE WHEN x.sd > 0 THEN x.d / (x.sd / sqrt(x.n)) END,
         x.d - (sa.mean_shift + sb.mean_shift)
  FROM (SELECT a.pat pa, b.pat pb, count(*)::int n, avg(m.y) - (SELECT avg(y) FROM _m WHERE metric = 'resid_v3' AND segment = 'all') d, stddev_samp(m.y) sd
        FROM _o a JOIN _o b ON b.auction_event_id = a.auction_event_id AND a.pat < b.pat
        JOIN _m m ON m.auction_event_id = a.auction_event_id AND m.metric = 'resid_v3' AND m.segment = 'all'
        GROUP BY 1, 2 HAVING count(*) >= greatest(p_min_n, 40)) x
  JOIN public.listing_patterns sa ON sa.run_id = v_label AND sa.metric = 'resid_v3' AND sa.segment = 'all' AND sa.pattern = x.pa
  JOIN public.listing_patterns sb ON sb.run_id = v_label AND sb.metric = 'resid_v3' AND sb.segment = 'all' AND sb.pattern = x.pb;

  -- FB speed: days from first seen to delist, per observation (log days shift)
  INSERT INTO public.listing_patterns (run_id, metric, segment, pattern, arity, n, mean_shift, shrunk_shift, pct_effect, se, t_stat)
  WITH d AS (SELECT DISTINCT ON (marketplace_listing_id) marketplace_listing_id, ln(greatest(days_from_first_seen, 0.5)) y
             FROM public.listing_outcomes WHERE outcome_kind = 'delisted' AND marketplace_listing_id IS NOT NULL AND days_from_first_seen IS NOT NULL
             ORDER BY marketplace_listing_id, outcome_at),
       b AS (SELECT avg(y) mu FROM d)
  SELECT v_label, 'fb_log_days_to_delist', 'all', x.pat, 1, x.n, x.d, x.n / (x.n + p_k) * x.d, exp(x.n / (x.n + p_k) * x.d) - 1,
         x.sd / sqrt(x.n), CASE WHEN x.sd > 0 THEN x.d / (x.sd / sqrt(x.n)) END
  FROM (SELECT o.type_key || '=' || o.value_text pat, count(DISTINCT d.marketplace_listing_id)::int n, avg(d.y) - (SELECT mu FROM b) d, stddev_samp(d.y) sd
        FROM d JOIN public.listing_observations o ON o.marketplace_listing_id = d.marketplace_listing_id AND o.read_id IS NULL
        WHERE o.type_key <> 'market.days_on_market'
        GROUP BY 1 HAVING count(DISTINCT d.marketplace_listing_id) >= p_min_n) x;

  SELECT count(*) INTO v_n FROM public.listing_patterns WHERE run_id = v_label;
  RETURN v_n;
END $fn$;

CREATE OR REPLACE VIEW public.v_listing_patterns_ranked WITH (security_invoker = true) AS
SELECT run_id, metric, segment, pattern, arity, n, round(shrunk_shift::numeric, 4) AS shrunk_shift,
       round((100 * pct_effect)::numeric, 1) AS pct_effect, round(se::numeric, 4) AS se, round(t_stat::numeric, 2) AS t_stat,
       round(interaction::numeric, 4) AS interaction, computed_at
FROM public.listing_patterns
WHERE abs(coalesce(t_stat, 0)) >= 2
ORDER BY metric, segment, abs(shrunk_shift) DESC;

-- gauges: rows per 24 h and newest, per table
CREATE OR REPLACE VIEW public.v_listing_layer_gauges WITH (security_invoker = true) AS
SELECT 'listing_snapshots' AS surface, count(*) AS rows_total, count(*) FILTER (WHERE captured_at > now() - interval '24 hours') AS rows_24h, max(captured_at) AS newest FROM public.listing_snapshots
UNION ALL SELECT 'listing_outcomes', count(*), count(*) FILTER (WHERE created_at > now() - interval '24 hours'), max(created_at) FROM public.listing_outcomes
UNION ALL SELECT 'listing_observations', count(*), count(*) FILTER (WHERE created_at > now() - interval '24 hours'), max(created_at) FROM public.listing_observations
UNION ALL SELECT 'listing_reads', count(*), count(*) FILTER (WHERE read_at > now() - interval '24 hours'), max(read_at) FROM public.listing_reads
UNION ALL SELECT 'listing_patterns', count(*), count(*) FILTER (WHERE computed_at > now() - interval '24 hours'), max(computed_at) FROM public.listing_patterns;

ALTER TABLE public.listing_observation_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listing_observation_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listing_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listing_outcomes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listing_reads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listing_observations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listing_embeddings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listing_patterns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.listing_obs_cursors ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.listing_observation_types, public.listing_observation_rules, public.listing_snapshots, public.listing_outcomes,
  public.listing_reads, public.listing_observations, public.listing_embeddings, public.listing_patterns, public.listing_obs_cursors,
  public.v_listing_patterns_ranked, public.v_listing_layer_gauges FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.listing_text_observe(text, text), public.listing_obs_backfill_lots(text, int), public.listing_obs_backfill_fb(int),
  public.listing_obs_backfill_next(int), public.listing_patterns_compute(text, double precision, int),
  public.listing_snapshot_capture_row(public.marketplace_listings, text),
  public.listing_outcome_from_ml(public.marketplace_listings, public.marketplace_listings) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listing_obs_backfill_next(int), public.listing_patterns_compute(text, double precision, int) TO service_role;


DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname IN ('listing-obs-backfill', 'listing-patterns');
    PERFORM cron.schedule('listing-obs-backfill', '3-59/5 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '170s'; SET lock_timeout = '5s'; SELECT public.listing_obs_backfill_next(800) WHERE NOT public.auction_close_yield('listing-obs-backfill');$cmd$);
    PERFORM cron.schedule('listing-patterns', '47 */6 * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '170s'; SELECT public.listing_patterns_compute();$cmd$);
  END IF;
END
$cron$;

commit;
