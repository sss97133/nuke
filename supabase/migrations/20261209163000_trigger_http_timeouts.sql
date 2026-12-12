-- Trigger-fired edge-function calls had no timeout_milliseconds, so pg_net used its 5 s default. DNS resolution of the
-- project host from the database currently takes ~4.6 s inside the pg_net worker, so 453 of these calls in 6 h (11% of
-- all pg_net calls) timed out before connecting: photo-pipeline uploads, import-queue URLs, URL-inbox drops and VIN
-- decodes never reached their functions. Each now carries timeout_milliseconds := 30000. Bodies are otherwise unchanged.
-- Revert: re-create from docs/cron-untangle-2026-12-09/trigger_*.before.sql.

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
      ),
      timeout_milliseconds := 30000
    );
  END IF;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  -- Non-blocking by design: the drain cron picks up anything this misses.
  RAISE WARNING 'photo-pipeline trigger failed (pg_net?): %', SQLERRM;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trigger_process_import_queue_url()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_service_role_key TEXT;
  v_supabase_url TEXT := 'https://qkgaybvrernstplzjaam.supabase.co';
BEGIN
  IF NEW.status != 'pending' OR NEW.locked_by IS NOT NULL THEN
    RETURN NEW;
  END IF;

  -- Skip KSL URLs — they require residential IP, handled by local script
  IF NEW.listing_url ILIKE '%ksl.com%' THEN
    RETURN NEW;
  END IF;

  SELECT decrypted_secret INTO v_service_role_key
  FROM vault.decrypted_secrets
  WHERE name = 'supabase_service_role_key'
  LIMIT 1;

  IF v_service_role_key IS NULL THEN
    RETURN NEW;
  END IF;

  PERFORM net.http_post(
    url := v_supabase_url || '/functions/v1/continuous-queue-processor',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_service_role_key
    ),
    body := jsonb_build_object(
      'batch_size', 1,
      'single_url', NEW.listing_url
    ),
      timeout_milliseconds := 30000
    );

  RETURN NEW;

EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'import_queue trigger failed for %: %', NEW.id, SQLERRM;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trigger_process_url_inbox()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_service_role_key TEXT;
  v_supabase_url TEXT := 'https://qkgaybvrernstplzjaam.supabase.co';
BEGIN
  IF NEW.status != 'pending' THEN
    RETURN NEW;
  END IF;

  NEW.status := 'processing';

  SELECT decrypted_secret INTO v_service_role_key
  FROM vault.decrypted_secrets
  WHERE name = 'supabase_service_role_key'
  LIMIT 1;

  IF v_service_role_key IS NULL THEN
    RAISE WARNING 'url_inbox trigger: service_role_key not found in vault';
    RETURN NEW;
  END IF;

  PERFORM net.http_post(
    url := v_supabase_url || '/functions/v1/process-url-drop',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_service_role_key
    ),
    body := jsonb_build_object(
      'url', NEW.url,
      'opinion', NEW.note,
      '_inbox_id', NEW.id,
      '_source', NEW.source
    ),
      timeout_milliseconds := 30000
    );

  RAISE NOTICE 'Queued URL processing for inbox item % (URL: %)', NEW.id, NEW.url;
  RETURN NEW;

EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'url_inbox trigger failed for %: %', NEW.id, SQLERRM;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trigger_vin_decode()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_supabase_url TEXT;
  v_service_role_key TEXT;
  v_config_error TEXT;
BEGIN
  -- Only trigger if VIN was just set (null -> value) or changed
  IF (OLD.vin IS NULL AND NEW.vin IS NOT NULL) OR 
     (OLD.vin IS DISTINCT FROM NEW.vin AND NEW.vin IS NOT NULL) THEN
    
    -- Get configuration settings with comprehensive error handling
    BEGIN
      -- Retrieve settings with explicit exception handling
      BEGIN
        v_supabase_url := current_setting('app.settings.supabase_url', true);
      EXCEPTION
        WHEN OTHERS THEN
          v_config_error := 'Failed to retrieve app.settings.supabase_url: ' || SQLERRM;
          RAISE WARNING 'VIN decode skipped for vehicle % (VIN: %): %. Run: ALTER DATABASE postgres SET app.settings.supabase_url = ''https://YOUR_PROJECT_REF.supabase.co'';', NEW.id, NEW.vin, v_config_error;
          RETURN NEW;
      END;
      
      BEGIN
        v_service_role_key := current_setting('app.settings.service_role_key', true);
      EXCEPTION
        WHEN OTHERS THEN
          v_config_error := 'Failed to retrieve app.settings.service_role_key: ' || SQLERRM;
          RAISE WARNING 'VIN decode skipped for vehicle % (VIN: %): %. Run: ALTER DATABASE postgres SET app.settings.service_role_key = ''YOUR_SERVICE_ROLE_KEY'';', NEW.id, NEW.vin, v_config_error;
          RETURN NEW;
      END;
      
      -- Validate settings exist and are not empty
      IF v_supabase_url IS NULL OR v_supabase_url = '' THEN
        RAISE WARNING 'VIN decode skipped for vehicle % (VIN: %): app.settings.supabase_url is NULL or empty. Run: ALTER DATABASE postgres SET app.settings.supabase_url = ''https://YOUR_PROJECT_REF.supabase.co'';', NEW.id, NEW.vin;
        RETURN NEW;
      END IF;
      
      IF v_service_role_key IS NULL OR v_service_role_key = '' THEN
        RAISE WARNING 'VIN decode skipped for vehicle % (VIN: %): app.settings.service_role_key is NULL or empty. Run: ALTER DATABASE postgres SET app.settings.service_role_key = ''YOUR_SERVICE_ROLE_KEY'';', NEW.id, NEW.vin;
        RETURN NEW;
      END IF;
      
      -- Validate URL format (basic check)
      IF NOT (v_supabase_url LIKE 'https://%' OR v_supabase_url LIKE 'http://%') THEN
        RAISE WARNING 'VIN decode skipped for vehicle % (VIN: %): app.settings.supabase_url has invalid format: %. Expected format: https://YOUR_PROJECT_REF.supabase.co', NEW.id, NEW.vin, v_supabase_url;
        RETURN NEW;
      END IF;
      
      -- Queue async decode job via pg_net (non-blocking HTTP call)
      -- This calls an Edge Function to perform NHTSA decode
      BEGIN
        PERFORM net.http_post(
          url := v_supabase_url || '/functions/v1/decode-vin-and-update',
          headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'Authorization', 'Bearer ' || v_service_role_key
          ),
          body := jsonb_build_object(
            'vehicle_id', NEW.id,
            'vin', NEW.vin
          ),
      timeout_milliseconds := 30000
    );
        
        RAISE NOTICE 'Queued VIN decode for vehicle % (VIN: %)', NEW.id, NEW.vin;
      EXCEPTION
        WHEN OTHERS THEN
          -- Log detailed error but don't block the vehicle update
          RAISE WARNING 'Failed to queue VIN decode HTTP call for vehicle % (VIN: %): % (URL: %, Key configured: %)', 
            NEW.id, NEW.vin, SQLERRM, v_supabase_url, (v_service_role_key IS NOT NULL AND length(v_service_role_key) > 0);
      END;
      
    EXCEPTION WHEN OTHERS THEN
      -- Catch-all for any unexpected errors in the configuration retrieval
      RAISE WARNING 'Unexpected error in VIN decode trigger for vehicle % (VIN: %): %', NEW.id, NEW.vin, SQLERRM;
    END;
  END IF;
  
  RETURN NEW;
END;
$function$;
