-- Fixture for disposable PG17 contracts: vehicle_comments_unified and v_user_daily_activity exactly as production defines
-- them on 2026-12-23 (pg_get_viewdef read-only; md5 b900986ae85ec0fab313c9bc39a1196e and 3941db4bb60914eef225b3a8bca0d0b7),
-- over tables carrying only the columns they read, with the live types.
-- Include helpers/vehicle_observations_rls_fixture.sql first.
CREATE TABLE public.auction_comments (id uuid, auction_event_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), comment_type text, posted_at timestamp with time zone, author_username text, is_seller boolean, comment_text text, media_urls text[], bid_amount numeric, created_at timestamp with time zone, platform text, source_url text, external_identity_id uuid);
CREATE TABLE public.user_comments (id uuid, vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, target_type text, comment_text text, media_urls text[], created_at timestamp with time zone);
CREATE TABLE public.vehicle_images (id uuid, vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, image_type text, category text, created_at timestamp with time zone, taken_at timestamp with time zone, source_url text, image_category text, is_duplicate boolean, is_superseded boolean);
CREATE TABLE public.vehicle_events (id uuid, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, source_url text, event_type text, started_at timestamp with time zone, ended_at timestamp with time zone, sold_at timestamp with time zone, starting_price numeric, current_price numeric, final_price numeric, created_at timestamp with time zone);
CREATE TABLE public.receipts (id uuid, user_id uuid, vendor_name text, transaction_date date, total_amount numeric(10,2), subtotal numeric(10,2), created_at timestamp with time zone, scope_type text, scope_id text, vehicle_id uuid REFERENCES public.vehicles(id), purchase_date date, receipt_date date, total numeric, is_superseded boolean);
CREATE TABLE public.payment_events (id uuid, user_id uuid, direction text, amount_usd numeric(14,2), paid_at timestamp with time zone, method text, counterparty_name text, scope_type text, scope_id uuid, description text, source_url text, created_at timestamp with time zone, is_superseded boolean);
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS make text, ADD COLUMN IF NOT EXISTS model text, ADD COLUMN IF NOT EXISTS year integer;
CREATE VIEW public.vehicle_comments_unified WITH (security_invoker = true) AS
 SELECT (ac.id)::text AS comment_id,
    ac.vehicle_id,
    ac.comment_text,
    ac.posted_at AS observed_at,
    ac.author_username,
    ac.comment_type,
    ac.bid_amount,
    ac.is_seller,
    ac.platform,
    ac.source_url AS comment_url,
    ac.external_identity_id,
    ac.media_urls,
    ac.auction_event_id,
    'auction'::text AS source_category,
    COALESCE(ac.platform, 'bat'::text) AS source_slug,
    NULL::uuid AS user_id,
    false AS is_editable
   FROM auction_comments ac
UNION ALL
 SELECT (uc.id)::text AS comment_id,
    uc.vehicle_id,
    uc.comment_text,
    uc.created_at AS observed_at,
    NULL::text AS author_username,
    uc.target_type AS comment_type,
    NULL::numeric AS bid_amount,
    false AS is_seller,
    NULL::text AS platform,
    NULL::text AS comment_url,
    NULL::uuid AS external_identity_id,
    uc.media_urls,
    NULL::uuid AS auction_event_id,
    'user'::text AS source_category,
    'nuke'::text AS source_slug,
    uc.user_id,
    true AS is_editable
   FROM user_comments uc
UNION ALL
 SELECT (vo.id)::text AS comment_id,
    vo.vehicle_id,
    vo.content_text AS comment_text,
    vo.observed_at,
    (vo.structured_data ->> 'author_username'::text) AS author_username,
    (vo.structured_data ->> 'comment_type'::text) AS comment_type,
    ((vo.structured_data ->> 'bid_amount'::text))::numeric AS bid_amount,
    COALESCE(((vo.structured_data ->> 'is_seller'::text))::boolean, false) AS is_seller,
    (vo.structured_data ->> 'platform'::text) AS platform,
    vo.source_url AS comment_url,
    NULL::uuid AS external_identity_id,
    NULL::text[] AS media_urls,
    NULL::uuid AS auction_event_id,
    'observation'::text AS source_category,
    COALESCE(os.slug, 'unknown'::text) AS source_slug,
    NULL::uuid AS user_id,
    false AS is_editable
   FROM (vehicle_observations vo
     LEFT JOIN observation_sources os ON ((os.id = vo.source_id)))
  WHERE ((vo.kind = ANY (ARRAY['comment'::observation_kind, 'bid'::observation_kind])) AND (NOT (EXISTS ( SELECT 1
           FROM auction_comments ac
          WHERE (ac.vehicle_id = vo.vehicle_id)
         LIMIT 1))));
GRANT SELECT ON public.vehicle_comments_unified TO anon, authenticated;
CREATE VIEW public.v_user_daily_activity WITH (security_invoker = true) AS
 SELECT vi.user_id,
    vi.vehicle_id,
    (COALESCE(vi.taken_at, vi.created_at))::date AS event_day,
    COALESCE(vi.taken_at, vi.created_at) AS event_at,
    'photo'::text AS event_kind,
    COALESCE(vi.image_category, vi.category, vi.image_type, 'photo'::text) AS event_subtype,
    NULL::numeric AS dollar_amount,
    ((((('added photo to '::text || COALESCE((v.year)::text, '?'::text)) || ' '::text) || COALESCE(v.make, '?'::text)) || ' '::text) || COALESCE(v.model, '?'::text)) AS summary_text,
    vi.id AS source_id,
    'vehicle_images'::text AS source_table
   FROM (vehicle_images vi
     LEFT JOIN vehicles v ON ((v.id = vi.vehicle_id)))
  WHERE ((vi.user_id IS NOT NULL) AND (vi.vehicle_id IS NOT NULL) AND (COALESCE(vi.taken_at, vi.created_at) IS NOT NULL) AND (COALESCE(vi.is_duplicate, false) = false) AND (COALESCE(vi.is_superseded, false) = false))
UNION ALL
 SELECT vo.submitted_by_user_id AS user_id,
    vo.vehicle_id,
    (vo.observed_at)::date AS event_day,
    vo.observed_at AS event_at,
    'observation'::text AS event_kind,
    (vo.kind)::text AS event_subtype,
    COALESCE(((vo.structured_data ->> 'amount_usd'::text))::numeric, ((vo.structured_data ->> 'purchase_price'::text))::numeric, ((vo.structured_data ->> 'sale_price'::text))::numeric, ((vo.structured_data ->> 'value_usd'::text))::numeric) AS dollar_amount,
    COALESCE(NULLIF("left"(vo.content_text, 200), ''::text), ((vo.kind)::text || ' observation'::text)) AS summary_text,
    vo.id AS source_id,
    'vehicle_observations'::text AS source_table
   FROM vehicle_observations vo
  WHERE ((vo.submitted_by_user_id IS NOT NULL) AND (vo.observed_at IS NOT NULL) AND (COALESCE(vo.is_superseded, false) = false))
UNION ALL
 SELECT v.user_id,
    ve.vehicle_id,
    (COALESCE(ve.sold_at, ve.ended_at, ve.started_at))::date AS event_day,
    COALESCE(ve.sold_at, ve.ended_at, ve.started_at) AS event_at,
    'event'::text AS event_kind,
    COALESCE(ve.event_type, 'listing'::text) AS event_subtype,
    COALESCE(ve.final_price, ve.current_price, ve.starting_price) AS dollar_amount,
    (((COALESCE(ve.event_type, 'listing'::text) || ' on '::text) || COALESCE(ve.source_platform, 'unknown'::text)) ||
        CASE
            WHEN (ve.final_price IS NOT NULL) THEN (' - $'::text || (ve.final_price)::text)
            ELSE ''::text
        END) AS summary_text,
    ve.id AS source_id,
    'vehicle_events'::text AS source_table
   FROM (vehicles v
     JOIN vehicle_events ve ON ((ve.vehicle_id = v.id)))
  WHERE ((v.user_id IS NOT NULL) AND (COALESCE(ve.sold_at, ve.ended_at, ve.started_at) IS NOT NULL))
UNION ALL
 SELECT v.user_id,
    ac.vehicle_id,
    (ac.posted_at)::date AS event_day,
    ac.posted_at AS event_at,
    'comment'::text AS event_kind,
    COALESCE(ac.platform, 'auction'::text) AS event_subtype,
    ac.bid_amount AS dollar_amount,
    COALESCE(NULLIF("left"(ac.comment_text, 200), ''::text), 'comment'::text) AS summary_text,
    ac.id AS source_id,
    'auction_comments'::text AS source_table
   FROM (vehicles v
     JOIN auction_comments ac ON ((ac.vehicle_id = v.id)))
  WHERE ((v.user_id IS NOT NULL) AND (ac.posted_at IS NOT NULL))
UNION ALL
 SELECT r.user_id,
    r.vehicle_id,
    COALESCE(r.purchase_date, r.transaction_date, r.receipt_date, (r.created_at)::date) AS event_day,
    COALESCE((r.purchase_date)::timestamp with time zone, (r.transaction_date)::timestamp with time zone, (r.receipt_date)::timestamp with time zone, r.created_at) AS event_at,
    'receipt'::text AS event_kind,
    COALESCE(r.scope_type, 'vehicle'::text) AS event_subtype,
    COALESCE(r.total, r.total_amount, r.subtotal) AS dollar_amount,
    (COALESCE(r.vendor_name, 'vendor'::text) ||
        CASE
            WHEN (COALESCE(r.total, r.total_amount) IS NOT NULL) THEN (' - $'::text || (COALESCE(r.total, r.total_amount))::text)
            ELSE ''::text
        END) AS summary_text,
    r.id AS source_id,
    'receipts'::text AS source_table
   FROM receipts r
  WHERE ((r.user_id IS NOT NULL) AND (COALESCE(r.is_superseded, false) = false))
UNION ALL
 SELECT pe.user_id,
    pe.scope_id AS vehicle_id,
    (pe.paid_at)::date AS event_day,
    pe.paid_at AS event_at,
        CASE
            WHEN (pe.direction = 'in'::text) THEN 'payment'::text
            ELSE 'payment_out'::text
        END AS event_kind,
    COALESCE(pe.method, pe.scope_type) AS event_subtype,
    pe.amount_usd AS dollar_amount,
    ((((
        CASE
            WHEN (pe.direction = 'in'::text) THEN 'received $'::text
            ELSE 'paid $'::text
        END || (pe.amount_usd)::text) || COALESCE((' from '::text || NULLIF(pe.counterparty_name, ''::text)), ''::text)) || COALESCE(((' ('::text || pe.method) || ')'::text), ''::text)) || COALESCE((' — '::text || NULLIF("left"(pe.description, 160), ''::text)), ''::text)) AS summary_text,
    pe.id AS source_id,
    'payment_events'::text AS source_table
   FROM payment_events pe
  WHERE ((pe.user_id IS NOT NULL) AND (pe.paid_at IS NOT NULL) AND (COALESCE(pe.is_superseded, false) = false));
GRANT SELECT ON public.v_user_daily_activity TO anon, authenticated;
GRANT SELECT ON public.auction_comments, public.user_comments, public.vehicle_images, public.vehicle_events, public.receipts, public.payment_events TO anon, authenticated;
