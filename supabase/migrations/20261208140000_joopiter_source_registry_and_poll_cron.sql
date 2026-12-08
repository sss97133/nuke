-- Register Joopiter (auction) and CURATED (dealer, its automotive partner and the consignor of the Icons sales) in
-- observation_sources, and poll extract-joopiter every 30 minutes.
--
-- Why a migration: extract-joopiter writes field evidence (writeObservation) only when observation_sources has its slug, and
-- the poll is a cron job; both are database state. The function itself shipped in its own PR (no schema).
-- Reads per run: /auctions (current + upcoming sales), each of those sale pages, and the lots of sales that hold cars:
-- ~17 page reads 1.2 s apart (~35 s), 48 runs a day. A sale that is not a car sale is re-read each run on purpose: a future
-- car sale (icons-upcoming, Feb 2027) is a page that gets lots later, and is picked up on the first run after it does.
-- Stop rule: select cron.alter_job(job_id := (select jobid from cron.job where jobname = 'extract-joopiter-poll'), active := false)
-- Revert: delete from observation_sources where slug in ('joopiter','curated') and no observation references them; unschedule the job.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.observation_sources (slug, display_name, category, base_url, base_trust_score, supported_observations, notes)
VALUES ('joopiter', 'JOOPITER', 'auction', 'https://www.joopiter.com', 0.80, ARRAY['listing', 'sale_result']::public.observation_kind[],
  'Pharrell Williams'' auction house. Car lots are the ones with productType Vehicle (Icons, Michael Jordan Ferrari, Reventon). Read from the public Next.js page data; bids are Basta ledger amounts.')
ON CONFLICT (slug) DO NOTHING;

INSERT INTO public.observation_sources (slug, display_name, category, base_url, base_trust_score, business_id, supported_observations, notes)
SELECT 'curated', 'CURATED', 'dealer', 'https://www.wearecurated.com', 0.70, o.id, ARRAY['listing']::public.observation_kind[],
  'Miami dealer of 1970s-2000s European supercars; JOOPITER''s official automotive partner and consignor of its car sales. Its own inventory pages carry no price.'
FROM public.organizations o WHERE o.id = 'a2bca111-5d6f-4046-b9f7-f342577316e8'
ON CONFLICT (slug) DO NOTHING;

DO $job$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'extract-joopiter-poll') THEN
    PERFORM cron.schedule('extract-joopiter-poll', '7,37 * * * *', $c$
      SELECT net.http_post(
        url := get_service_url() || '/functions/v1/extract-joopiter',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'Authorization', 'Bearer ' || get_service_role_key_for_cron()
        ),
        body := '{}'::jsonb,
        timeout_milliseconds := 150000
      );
    $c$);
  END IF;
END $job$;

COMMIT;
