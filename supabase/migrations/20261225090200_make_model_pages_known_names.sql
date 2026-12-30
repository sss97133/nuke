-- A visitor's words no longer become a public make-and-model page, and a visitor can't change one.
--
-- Read on production 2026-12-25: register_make_model_subject() runs for anyone and stores what it is given. Any text
-- opened a page (make_model_profiles is readable signed out), and a second call replaced that page's label and basis.
-- The service key was no protection: search hands a visitor's words on with it, and four of the 518 year pages are half
-- a word typed into the search box ("s", "su", "sup", "sp").
--
-- After: a year page opens only for a make and model in the catalogue, or one that a public car of that year carries,
-- and takes that name. Without the service key an existing page is returned untouched, no other kind of page can be
-- opened, and a label or basis is ignored. Anything unknown answers null, which the site, the app and search already
-- take as "no page". No page goes blank: all 60 cars on the for-sale board pass the rule (2 have a page today), and an
-- existing page always answers. Arguments, return value and grants are unchanged: the site and the app call this
-- signed out before they read a page.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse if the function is neither the version this one was written from nor this one.
DO $$
DECLARE
  v_now text;
BEGIN
  SELECT md5(prosrc) INTO v_now FROM pg_proc
   WHERE oid = to_regprocedure('public.register_make_model_subject(text,text,integer,text,integer,integer,text,text)');
  IF v_now IS NULL OR v_now NOT IN ('a1b23918a228cab3884b895c899c95ea', 'fa1dc42b8524d698cd8c65808f5829b1') THEN
    RAISE EXCEPTION 'register_make_model_subject changed since 2026-12-25 (md5 %): rebuild this migration on its live body', v_now;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.register_make_model_subject(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_grain text DEFAULT 'year'::text, p_year_start integer DEFAULT NULL::integer, p_year_end integer DEFAULT NULL::integer, p_label text DEFAULT NULL::text, p_basis text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_id uuid;
  v_cm public.canonical_models%rowtype;
  v_model text;
  v_ys integer;
  v_ye integer;
  v_swap integer;
  v_max_year integer := extract(year from now())::int + 1;
  v_service boolean := coalesce(auth.role(), 'service_role') = 'service_role';
begin
  if p_make is null or length(trim(p_make)) < 1 or p_model is null or length(trim(p_model)) < 1 then
    return null;
  end if;
  if p_grain not in ('year','generation','model') then return null; end if;
  if p_grain = 'year' and (p_year is null or p_year < 1885 or p_year > v_max_year) then return null; end if;

  select * into v_cm from public.canonical_models cm
   where lower(cm.make) = lower(p_make)
     and (lower(cm.canonical_model) = lower(p_model)
          or lower(p_model) = any (select lower(a) from unnest(cm.aliases) a))
   limit 1;

  if p_grain <> 'year' then
    v_ys := coalesce(p_year_start, v_cm.year_start, 1885);
    v_ye := coalesce(p_year_end, v_cm.year_end, v_max_year);
    if v_ys > v_ye then
      v_swap := v_ys; v_ys := v_ye; v_ye := v_swap;
    end if;
    if v_ye > v_max_year then v_ye := v_max_year; end if;
    if v_ys < 1885 then v_ys := 1885; end if;
  end if;

  select m.subject_id, m.canonical_model into v_id, v_model
    from public.make_model_profiles m
   where lower(m.canonical_make) = lower(coalesce(v_cm.make, p_make))
     and lower(m.canonical_model) = lower(coalesce(v_cm.canonical_model, p_model))
     and m.grain = p_grain
     and m.year is not distinct from case when p_grain = 'year' then p_year end
     and m.year_start is not distinct from v_ys
     and m.year_end is not distinct from v_ye
   order by (m.canonical_model = p_model) desc, m.subject_id
   limit 1;

  -- Without the service key a page that exists is returned as it is, and only a year page can be opened.
  if not v_service and (v_id is not null or p_grain <> 'year') then
    return v_id;
  end if;

  -- For every caller, because search passes a visitor's words on with the service key: a year page opens only for a
  -- model in the catalogue or one a public car of that year carries, and takes that name, not the typed one.
  if v_id is null and v_cm.id is null and p_grain = 'year' then
    select mode() within group (order by v.model) into v_model
      from public.vehicles v
     where lower(v.make) = lower(p_make) and lower(v.model) = lower(p_model) and v.year = p_year
       and v.is_public and v.deleted_at is null and v.listing_kind is distinct from 'non_vehicle_item';
    if v_model is null then return null; end if;
  end if;

  insert into public.make_model_profiles
    (canonical_make, canonical_model, grain, year, year_start, year_end, canonical_model_id, cohort_label, basis)
  values (
    upper(coalesce(v_cm.make, p_make)),
    coalesce(v_model, v_cm.canonical_model, p_model),
    p_grain,
    case when p_grain = 'year' then p_year end,
    case when p_grain <> 'year' then v_ys end,
    case when p_grain <> 'year' then v_ye end,
    v_cm.id,
    case when v_service then p_label end,
    case when v_service then p_basis end
  )
  on conflict (canonical_make, canonical_model, year, grain, year_start, year_end) do update
    set updated_at = now(),
        canonical_model_id = coalesce(excluded.canonical_model_id, public.make_model_profiles.canonical_model_id),
        cohort_label = coalesce(excluded.cohort_label, public.make_model_profiles.cohort_label),
        basis = coalesce(excluded.basis, public.make_model_profiles.basis)
  returning subject_id into v_id;
  return v_id;
end;
$function$;

COMMENT ON FUNCTION public.register_make_model_subject(text, text, integer, text, integer, integer, text, text) IS
'Lazy upsert of a make_model cohort subject (year | model | generation grain). Canonicalizes via canonical_models. A year page opens only for a model in canonical_models or one a public car of that year carries, under that name; anything else returns null. Callers without the service key get an existing page back untouched, can open year pages only, and cannot set a label or basis. Non-year grains always get a non-NULL [year_start, year_end] window (explicit bounds > canonical model range > all-years fallback) so cohort_members can resolve. A model may hold several generation cohorts: the key includes the window. Optional label and basis record why the boundaries are where they are.';

COMMIT;
