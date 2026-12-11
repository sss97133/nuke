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
    )
  );

  RETURN NEW;

EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'import_queue trigger failed for %: %', NEW.id, SQLERRM;
  RETURN NEW;
END;
$function$
