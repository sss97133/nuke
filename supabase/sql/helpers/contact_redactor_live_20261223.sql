-- Fixture for disposable PG17 contracts: the contact redactors, their rule rows, text_for_viewer and vehicle_viewer_tied as
-- production has them on 2026-12-23 (pg_get_functiondef and the rows, read-only; md5(prosrc) text_redact_contact
-- 14002c2647b6afeb399a83693e5ff5a5, jsonb_redact_contact 208ca7c53ac3a4acdb4c8980f6a118ad, text_for_viewer
-- 2215b67d725ad46afe5ed1104df32ba9, vehicle_viewer_tied 6639ad6b6cf4b69c5cbb02b54172ecc2).
-- Include helpers/vehicle_observations_rls_fixture.sql first.
CREATE TABLE public.contact_redaction_rules (
rule_key text not null,
action text not null,
key_regex text,
pattern text,
replacement text,
skip_url_leaves boolean not null default false,
skip_key_regex text,
never_skip_key_regex text,
ordinal integer not null,
enabled boolean not null default true,
prefilter_proven_pattern_md5 text,
reason text not null,
measured_at date not null,
created_at timestamp with time zone not null default now(),
CHECK ((action = ANY (ARRAY['drop_key'::text, 'redact'::text]))),
CHECK ((length(btrim(reason)) > 0)),
CHECK (((never_skip_key_regex IS NULL) OR ((''::text ~ never_skip_key_regex) IS NOT NULL))),
UNIQUE (ordinal),
CHECK (((pattern IS NULL) OR ((NOT (''::text ~ pattern)) AND (pattern !~ '\\[AZ]'::text)))),
PRIMARY KEY (rule_key),
CHECK (((prefilter_proven_pattern_md5 IS NULL) OR (prefilter_proven_pattern_md5 ~ '^[0-9a-f]{32}$'::text))),
CHECK ((length(reason) >= 12)),
CHECK (((replacement IS NULL) OR ((length(replacement) >= 1) AND (length(replacement) <= 80)))),
CHECK ((rule_key ~ '^[a-z][a-z0-9_]{1,40}$'::text)),
CHECK ((((action = 'drop_key'::text) AND (key_regex IS NOT NULL) AND (NOT (''::text ~* key_regex)) AND (pattern IS NULL) AND (replacement IS NULL) AND (NOT skip_url_leaves) AND (skip_key_regex IS NULL) AND (never_skip_key_regex IS NULL)) OR ((action = 'redact'::text) AND (key_regex IS NULL) AND (pattern IS NOT NULL) AND (replacement IS NOT NULL)))),
CHECK (((skip_key_regex IS NULL) OR (never_skip_key_regex IS NOT NULL))),
CHECK (((skip_key_regex IS NULL) OR ((''::text ~ skip_key_regex) IS NOT NULL))));
INSERT INTO public.contact_redaction_rules (action, reason, enabled, ordinal, pattern, rule_key, key_regex, created_at, measured_at, replacement, skip_key_regex, skip_url_leaves, never_skip_key_regex, prefilter_proven_pattern_md5) VALUES
('drop_key', 'Key census 2026-11-25, 32 of 4,096 id slices (8,962 public cars): party_type (BaT seller line) holds a string on 231 cars, 212 of them a phone or email; seller_phone named by the lead (1 car in a 128-slice leaf sample). No other key named phone, mobile, cell, tel, contact, whatsapp, fax or mail in the sample. A key holding null is kept.', true, 5, NULL, 'contact_keys', '^(seller_phone|party_type)$', '2026-12-02T11:10:17.663794+00:00', '2026-11-25', NULL, NULL, false, NULL, 'eefcfa7741076fb10c7165e79eb58c02'),
('redact', 'text_redact_contact email pattern, verbatim; every leaf, URLs included, as the serialized-text regex covered', true, 10, '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', 'email', NULL, '2026-12-02T11:10:17.663794+00:00', '2026-11-25', '[contact through Nuke]', NULL, false, NULL, '982732c399bc95bf14e5782f2f6d34af'),
('redact', 'text_redact_contact phone pattern, verbatim. Key skips from the 128-slice leaf census (1/32 of public cars), phone-shaped values under chassis_number 22, craigslist_post_id 20, chassis 17, repost_of 2, engine_number 1, auction_observation_id 1, source_snapshot_id 1, snapshot_id 1; 246 URL leaves. Number leaves (walked as text), 4 of 512 id ranges 2026-11-25: every phone-shaped one (169) is a 10-digit epoch under timestamp_end, so timestamp keys are skipped. Never skipped: a key naming a contact.', true, 20, '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', 'phone', NULL, '2026-12-02T11:10:17.663794+00:00', '2026-11-25', '[contact through Nuke]', '(^|_)(id|number|chassis)$|^repost_of$|(^|_)timestamp(_|$)', true, 'phone|mobile|cell|tel|contact|whatsapp|fax', '03cfa44540d5d9b13fc12fedf15860bb');
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS created_by_user_id uuid;
CREATE OR REPLACE FUNCTION public.contact_redaction_rule_proof_md5(p_action text, p_key_regex text, p_pattern text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT pg_catalog.md5(p_action || ':' || coalesce(p_pattern, p_key_regex, ''))
$function$;
CREATE OR REPLACE FUNCTION public.text_redact_contact(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT regexp_replace(regexp_replace(p_text,
    '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', '[contact through Nuke]', 'g'),
    '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g')
$function$;
CREATE OR REPLACE FUNCTION public.text_redact_by_rules(p_text text, p_rules jsonb, p_key text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
DECLARE r jsonb; t text := p_text; v_segs text[]; v_urls text[]; v_out text; i int;
BEGIN
  IF t IS NULL OR pg_catalog.jsonb_typeof(p_rules) IS DISTINCT FROM 'array' THEN RETURN t; END IF;
  FOR r IN SELECT x FROM pg_catalog.jsonb_array_elements(p_rules) x WHERE x ->> 'action' = 'redact' LOOP
    CONTINUE WHEN r ->> 'skip_key_regex' IS NOT NULL AND p_key IS NOT NULL AND p_key ~ (r ->> 'skip_key_regex')
              AND NOT (p_key ~* (r ->> 'never_skip_key_regex'));
    IF coalesce((r ->> 'skip_url_leaves')::boolean, false) AND t ~* 'https?://' THEN
      CONTINUE WHEN t ~* '^\s*https?://\S+\s*$';           -- the leaf is one URL
      -- Redact between the URLs, never inside one.
      v_segs := pg_catalog.regexp_split_to_array(t, 'https?://\S+', 'i');
      v_urls := ARRAY(SELECT m.u[1] FROM pg_catalog.regexp_matches(t, '(https?://\S+)', 'gi') WITH ORDINALITY m(u, o) ORDER BY m.o);
      v_out := pg_catalog.regexp_replace(v_segs[1], r ->> 'pattern', r ->> 'replacement', 'g');
      FOR i IN 1 .. coalesce(pg_catalog.array_length(v_urls, 1), 0) LOOP
        v_out := v_out || v_urls[i] || pg_catalog.regexp_replace(v_segs[i + 1], r ->> 'pattern', r ->> 'replacement', 'g');
      END LOOP;
      t := v_out;
    ELSE
      t := pg_catalog.regexp_replace(t, r ->> 'pattern', r ->> 'replacement', 'g');
    END IF;
  END LOOP;
  RETURN t;
END
$function$;
CREATE OR REPLACE FUNCTION public.jsonb_redact_contact_leaves(p_j jsonb, p_rules jsonb, p_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT CASE pg_catalog.jsonb_typeof(p_j)
    WHEN 'object' THEN (SELECT coalesce(pg_catalog.jsonb_object_agg(e.key, public.jsonb_redact_contact_leaves(e.value, p_rules, e.key)), '{}'::jsonb)
                        FROM pg_catalog.jsonb_each(p_j) e
                        WHERE pg_catalog.jsonb_typeof(e.value) = 'null'
                           OR NOT EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(p_rules) d
                                          WHERE d ->> 'action' = 'drop_key' AND e.key ~* (d ->> 'key_regex')))
    WHEN 'array' THEN (SELECT coalesce(pg_catalog.jsonb_agg(public.jsonb_redact_contact_leaves(e.value, p_rules, p_key) ORDER BY e.ord), '[]'::jsonb)
                       FROM pg_catalog.jsonb_array_elements(p_j) WITH ORDINALITY e(value, ord))
    WHEN 'string' THEN pg_catalog.to_jsonb(public.text_redact_by_rules(p_j #>> '{}', p_rules, p_key))
    -- A number is walked as its text; it stays a number unless a rule changes that text.
    WHEN 'number' THEN (SELECT CASE WHEN t.r IS DISTINCT FROM p_j #>> '{}' THEN pg_catalog.to_jsonb(t.r) ELSE p_j END
                        FROM (SELECT public.text_redact_by_rules(p_j #>> '{}', p_rules, p_key) AS r) t)
    ELSE p_j END
$function$;
CREATE OR REPLACE FUNCTION public.jsonb_redact_contact(p_j jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
DECLARE
  v_rules jsonb;
  v_safe boolean;
  v_all text;
  v_text text;
  v_keys text;
  r jsonb;
BEGIN
  IF pg_catalog.jsonb_typeof(p_j) NOT IN ('object', 'array') THEN RETURN p_j; END IF;
  SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('action', c.action, 'key_regex', c.key_regex,
           'pattern', c.pattern, 'replacement', c.replacement, 'skip_url_leaves', c.skip_url_leaves,
           'skip_key_regex', c.skip_key_regex, 'never_skip_key_regex', c.never_skip_key_regex) ORDER BY c.ordinal),
         pg_catalog.bool_and(coalesce(c.prefilter_proven_pattern_md5
                               = public.contact_redaction_rule_proof_md5(c.action, c.key_regex, c.pattern), false))
    INTO v_rules, v_safe FROM public.contact_redaction_rules c WHERE c.enabled;
  IF v_rules IS NULL THEN RETURN 'null'::jsonb; END IF;  -- no enabled rule: withhold, never pass raw
  -- A rule whose proof key does not match its definition as it stands (never proven, or edited since) is applied leaf
  -- by leaf: walk.
  IF NOT v_safe THEN
    RETURN public.jsonb_redact_contact_leaves(p_j, v_rules);
  END IF;
  -- Fast path: each rule is tried once over everything it could change, joined by newlines (keys holding a value for a
  -- drop rule, since a key holding null has nothing to withhold and is kept;
  -- string leaves for a redact rule, with URLs cut out for a rule that leaves them alone). A value no rule can change
  -- is returned as it came. Key skips are left to the walk, so this only ever walks more.
  SELECT pg_catalog.string_agg(l #>> '{}', E'\n'),
         pg_catalog.string_agg(pg_catalog.regexp_replace(l #>> '{}', 'https?://\S+', E'\n', 'gi'), E'\n')
           FILTER (WHERE (l #>> '{}') !~* '^\s*https?://\S+\s*$')
    INTO v_all, v_text
  FROM pg_catalog.jsonb_path_query(p_j, 'strict $.**') l WHERE pg_catalog.jsonb_typeof(l) IN ('string', 'number');
  FOR r IN SELECT x FROM pg_catalog.jsonb_array_elements(v_rules) x LOOP
    IF r ->> 'action' = 'drop_key' THEN
      IF v_keys IS NULL THEN
        SELECT coalesce(pg_catalog.string_agg(k #>> '{}', E'\n'), '') INTO v_keys
        FROM pg_catalog.jsonb_path_query(p_j, 'strict $.** ? (@.type() == "object").keyvalue() ? (@.value.type() != "null").key') k;
      END IF;
      IF pg_catalog.regexp_like(v_keys, r ->> 'key_regex', 'wi') THEN
        RETURN public.jsonb_redact_contact_leaves(p_j, v_rules);
      END IF;
    -- 'w': ^ and $ also match at each newline, so a match inside one piece is also a match in the joined text.
    ELSIF pg_catalog.regexp_like(CASE WHEN coalesce((r ->> 'skip_url_leaves')::boolean, false) THEN v_text ELSE v_all END,
                                 r ->> 'pattern', 'w') THEN
      RETURN public.jsonb_redact_contact_leaves(p_j, v_rules);
    END IF;
  END LOOP;
  RETURN p_j;
END
$function$;
CREATE OR REPLACE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  -- vehicle_viewer_tie_plpgsql_v1: the reviewed SQL body, unchanged.
  RETURN (
  SELECT CASE
           WHEN (SELECT auth.role()) = 'service_role' THEN true
           WHEN (SELECT auth.uid()) IS NULL THEN false
           ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                            FROM public.vehicles v WHERE v.id = p_vehicle_id), false)
                OR coalesce(public.vehicle_user_has_access(p_vehicle_id, (SELECT auth.uid())), false)
         END
);
END
$function$;
CREATE OR REPLACE FUNCTION public.text_for_viewer(o vehicle_observations)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT CASE
    WHEN o.content_text IS NULL THEN NULL
    WHEN o.submitted_by_user_id = (SELECT auth.uid()) OR public.vehicle_viewer_tied(o.vehicle_id) THEN o.content_text
    ELSE public.text_redact_contact(o.content_text)
  END
$function$;
GRANT SELECT ON public.contact_redaction_rules TO anon, authenticated, service_role;
