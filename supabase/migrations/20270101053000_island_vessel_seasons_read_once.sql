-- public.v_island_vessel: read each yacht's seasons once, not once per yacht.
--
-- The planner expects one yacht and gets 188, so it ran all of island.v_vessel_season again for each. As a materialized step it runs
-- once. Measured on production 2027-01-01 00:55Z, the app's own read: 584 ms before, 206 ms after, the same 209 rows. The rest of the
-- view is as it stood. It keeps reading island.* as its owner (no security_invoker), and its grants and comment stay.
-- Undo: supabase/rollbacks/20270101053000_island_vessel_seasons_read_once_down.sql. Contract: supabase/sql/test_island_reviewed_yacht_types.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE VIEW public.v_island_vessel AS
 WITH f AS (
         SELECT p_1.vessel_id,
            p_1.seen,
            p_1.near_island,
            (p_1.near_island IS DISTINCT FROM lag(p_1.near_island) OVER w OR (p_1.seen - lag(p_1.seen) OVER w) > '72:00:00'::interval)::integer AS starts
           FROM island.vessel_position p_1
          WINDOW w AS (PARTITION BY p_1.vessel_id ORDER BY p_1.seen)
        ), g AS (
         SELECT f.vessel_id,
            f.seen,
            f.near_island,
            f.starts,
            sum(f.starts) OVER (PARTITION BY f.vessel_id ORDER BY f.seen) AS run
           FROM f
        ), r AS (
         SELECT g.vessel_id,
            g.run,
            min(g.seen) AS first_heard,
            max(g.seen) AS last_heard,
            g.run = max(max(g.run)) OVER (PARTITION BY g.vessel_id) AS is_last,
            g.near_island
           FROM g
          GROUP BY g.vessel_id, g.run, g.near_island
        ), s AS (
         SELECT DISTINCT ON (r.vessel_id) r.vessel_id,
            r.first_heard,
            r.last_heard,
            r.is_last
           FROM r
          WHERE r.near_island
          ORDER BY r.vessel_id, r.run DESC
        ), seasons AS MATERIALIZED (
         SELECT x.* FROM island.v_vessel_season x
        )
 SELECT v.id AS vessel_id,
    v.name,
    COALESCE(pr.rig,
        CASE v.ais_type
            WHEN 36 THEN 'sail'::text
            ELSE 'motor'::text
        END) AS rig,
    v.length_m,
    v.beam_m,
    v.flag,
        CASE
            WHEN sh.shown THEN p.lat
            ELSE NULL::numeric
        END::numeric(8,5) AS lat,
        CASE
            WHEN sh.shown THEN p.lon
            ELSE NULL::numeric
        END::numeric(8,5) AS lon,
    s.first_heard,
    s.last_heard,
        CASE
            WHEN NOT s.is_last THEN 'left'::text
            WHEN s.last_heard > (now() - '48:00:00'::interval) THEN 'heard_here'::text
            ELSE 'not_heard_lately'::text
        END AS presence,
    o.value AS reported_owner,
    o.wording AS owner_wording,
    o.source_name AS owner_source,
    o.source_url AS owner_source_url,
    o.source_date AS owner_source_date,
    t.value AS support_vessel_to,
    src.credit AS position_credit,
    pr.builder,
    pr.built,
    pr.refit,
    pr.former_names,
    pr.exterior_designer,
    pr.interior_designer,
    pr.source_length_m AS profile_length_m,
    pr.gross_tons,
    pr.guests,
    pr.cabins,
    pr.crew,
    pr.top_speed_kn,
    pr.range_nm,
    pr.charter_status,
    pr.rate_low,
    pr.rate_high,
    pr.rate_currency,
    pr.rate_season,
    pr.toys,
    pr.tenders,
    pr.photos,
    pr.photo_credit,
    pr.source_name AS profile_source,
    pr.source_url AS profile_source_url,
    pr.read_date AS profile_read_date,
    ch.value AS charter_company,
    ch.source_url AS charter_source_url,
    st.stories,
    pv.last_heard AS previous_visit,
    pr.pin_url,
    yr.marks AS year_marks,
    yr.ends AS year_ends,
    se.seasons_at_least,
    se.seasons,
    se.sources AS season_sources,
        CASE
            WHEN sh.shown THEN p.heading
            ELSE NULL::numeric
        END::numeric(4,1) AS heading,
    md.model_url,
    md.model_bytes,
    md.pin_url AS model_pin_url,
    md.plan_url AS model_plan_url,
    md.plan_length_m AS model_plan_length_m,
    md.plan_beam_m AS model_plan_beam_m,
        CASE
            WHEN s.is_last AND sh.shown AND src.credit IS NOT NULL THEN p.position_at
            ELSE NULL::timestamp with time zone
        END AS fix_at,
        CASE
            WHEN s.is_last AND sh.shown AND src.credit IS NOT NULL AND p.heading IS NOT NULL AND (p.to_bow + p.to_stern)::numeric = v.length_m AND (p.to_port + p.to_starboard)::numeric = v.beam_m THEN ARRAY[p.to_bow, p.to_stern, p.to_port, p.to_starboard]
            ELSE NULL::smallint[]
        END AS ais_reference_m
   FROM s
     JOIN island.vessel v ON v.id = s.vessel_id
     JOIN island.vessel_position p ON p.vessel_id = s.vessel_id AND p.seen = s.last_heard
     LEFT JOIN island.vessel_source src ON src.code = p.source
     CROSS JOIN LATERAL ( SELECT src.share_ends_on IS NULL OR (now() AT TIME ZONE 'America/St_Barthelemy'::text)::date < src.share_ends_on AS shown) sh
     LEFT JOIN LATERAL ( SELECT c.id,
            c.vessel_id,
            c.kind,
            c.value,
            c.wording,
            c.source_class,
            c.source_name,
            c.source_url,
            c.source_date,
            c.source_length_m,
            c.status,
            c.status_reason,
            c.document_id,
            c.landed_at,
            c.source_imo
           FROM island.vessel_claim c
          WHERE c.vessel_id = v.id AND c.kind = 'reported_owner'::text AND c.status = 'attached'::text AND (c.source_class = ANY (ARRAY['press'::text, 'broker'::text]))
          ORDER BY c.source_date DESC, c.landed_at DESC
         LIMIT 1) o ON true
     LEFT JOIN LATERAL ( SELECT c.value
           FROM island.vessel_claim c
          WHERE c.vessel_id = v.id AND c.kind = 'support_vessel_to'::text AND c.status = 'attached'::text AND (c.source_class = ANY (ARRAY['press'::text, 'broker'::text]))
          ORDER BY c.source_date DESC, c.landed_at DESC
         LIMIT 1) t ON true
     LEFT JOIN LATERAL ( SELECT q.id,
            q.vessel_id,
            q.source_name,
            q.source_url,
            q.read_date,
            q.source_length_m,
            q.source_beam_m,
            q.source_imo,
            q.rig,
            q.builder,
            q.built,
            q.refit,
            q.former_names,
            q.exterior_designer,
            q.interior_designer,
            q.gross_tons,
            q.guests,
            q.cabins,
            q.crew,
            q.top_speed_kn,
            q.range_nm,
            q.charter_status,
            q.rate_low,
            q.rate_high,
            q.rate_currency,
            q.rate_season,
            q.toys,
            q.tenders,
            q.photos,
            q.photo_credit,
            q.status,
            q.status_reason,
            q.document_id,
            q.landed_at,
            q.pin_url
           FROM island.vessel_profile q
          WHERE q.vessel_id = v.id AND q.status = 'attached'::text
          ORDER BY q.read_date DESC, q.landed_at DESC
         LIMIT 1) pr ON true
     LEFT JOIN LATERAL ( SELECT c.value,
            c.source_url
           FROM island.vessel_claim c
          WHERE c.vessel_id = v.id AND c.kind = 'charter_company'::text AND c.status = 'attached'::text AND (c.source_class = ANY (ARRAY['press'::text, 'broker'::text]))
          ORDER BY c.source_date DESC, c.landed_at DESC
         LIMIT 1) ch ON true
     LEFT JOIN LATERAL ( SELECT jsonb_agg(jsonb_build_object('text', c.value, 'source', c.source_name, 'url', c.source_url) ORDER BY c.source_date DESC, c.id) AS stories
           FROM island.vessel_claim c
          WHERE c.vessel_id = v.id AND c.kind = 'story'::text AND c.status = 'attached'::text AND (c.source_class = ANY (ARRAY['press'::text, 'broker'::text]))) st ON true
     LEFT JOIN LATERAL ( SELECT max(e.last_heard) AS last_heard
           FROM r e
          WHERE e.vessel_id = v.id AND e.near_island AND e.last_heard < s.first_heard AND (EXISTS ( SELECT 1
                   FROM r away
                  WHERE away.vessel_id = v.id AND NOT away.near_island AND away.first_heard > e.last_heard AND away.last_heard < s.first_heard))) pv ON true
     LEFT JOIN island.vessel_model md ON md.vessel_id = v.id AND md.status = 'attached'::text AND (md.grade = ANY (ARRAY['good'::text, 'fair'::text])) AND md.photos_used >= 2
     LEFT JOIN seasons se ON se.vessel_id = v.id
     CROSS JOIN LATERAL ( SELECT t_1.today AS ends,
            string_agg(
                CASE d.state
                    WHEN 'here'::text THEN 'h'::text
                    WHEN 'elsewhere'::text THEN 'e'::text
                    ELSE '.'::text
                END, ''::text ORDER BY n.n DESC) AS marks
           FROM ( SELECT (now() AT TIME ZONE 'America/St_Barthelemy'::text)::date AS today) t_1
             CROSS JOIN generate_series(0, 364) n(n)
             LEFT JOIN island.vessel_day d ON d.vessel_id = v.id AND d.day = (t_1.today - n.n)
          GROUP BY t_1.today) yr
  WHERE ((v.ais_type = ANY (ARRAY[36, 37])) OR (EXISTS ( SELECT 1
           FROM island.vessel_profile y
             JOIN island.document doc ON doc.id = y.document_id
          WHERE y.vessel_id = v.id AND y.source_imo = v.imo AND y.status = 'attached'::text AND y.source_length_m >= 24::numeric AND y.source_length_m <= 200::numeric AND (y.rig = ANY (ARRAY['sail'::text, 'motor'::text])) AND doc.path = 'scripts/island/reviewed_yacht_types.json'::text))) AND v.length_m >= 24::numeric AND v.length_m <= 200::numeric AND (p.mmsi < 980000000 OR p.mmsi > 989999999) AND s.last_heard > (now() - '120 days'::interval);
