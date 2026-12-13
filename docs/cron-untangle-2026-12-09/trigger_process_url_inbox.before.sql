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
    )
  );

  RAISE NOTICE 'Queued URL processing for inbox item % (URL: %)', NEW.id, NEW.url;
  RETURN NEW;

EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'url_inbox trigger failed for %: %', NEW.id, SQLERRM;
  RETURN NEW;
END;
$function$
