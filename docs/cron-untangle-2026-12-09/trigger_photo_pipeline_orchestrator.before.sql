CREATE OR REPLACE FUNCTION public.trigger_photo_pipeline_orchestrator()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  IF NEW.ai_processing_status = 'pending' AND NEW.image_url IS NOT NULL THEN
    -- First read at landing (20261120183500). A photo whose user has a stage reader is queued for that reader here, in
    -- the transaction that lands the photo, and is not also posted to the provider path: one reader per photo, and no
    -- wait on an outgoing call that on 2026-11-20 started 31 to 102 s late for 34 of 59 photos. Still posted: a photo
    -- the orchestrator settles without any model (the phone scored it 0 and labelled it), and every photo the queue
    -- did not take (switch off, no reader named for this user, queue full, not eligible).
    IF NOT (NEW.vehicle_score IS NOT NULL AND NEW.vehicle_score = 0 AND coalesce(array_length(NEW.apple_ml_labels, 1), 0) > 0)
       AND public.enqueue_first_read(NEW.id) > 0 THEN
      RETURN NEW;
    END IF;
    PERFORM net.http_post(
      url := get_service_url() || '/functions/v1/photo-pipeline-orchestrator',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || get_service_role_key_for_cron()
      ),
      body := jsonb_build_object(
        'image_id', NEW.id,
        'image_url', NEW.image_url,
        'vehicle_id', NEW.vehicle_id,
        'user_id', NEW.user_id
      )
    );
  END IF;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  -- Non-blocking by design: the drain cron picks up anything this misses.
  RAISE WARNING 'photo-pipeline trigger failed (pg_net?): %', SQLERRM;
  RETURN NEW;
END;
$function$
