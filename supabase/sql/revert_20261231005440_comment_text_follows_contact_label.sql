-- Undo 20261231005440: the readers' lines as they were, then the view and the two functions. Move clients back to auction_comments first.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DO $patch$
DECLARE r record; v_def text; v_view boolean;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.popup_vehicle_intel(uuid)', $a$'excerpt', left(c.comment_text, 1200)$a$, $b$'excerpt', left(viewer_text.comment_text(c.id), 1200)$b$),
    ('public.popup_vehicle_intel(uuid,uuid,jsonb)', $a$THEN left(f.comment_text,600) END$a$, $b$THEN left(viewer_text.comment_text(f.id),600) END$b$),
    ('public.get_make_model_sentiment_points(text,text,integer,text)', $a$'text', c.comment_text,$a$, $b$'text', viewer_text.comment_text(c.id),$b$),
    ('public.vehicle_sale_read(uuid)', $a$replace(ac.comment_text, '&amp;', '&') AS txt$a$, $b$replace(viewer_text.comment_text(ac.id), '&amp;', '&') AS txt$b$),
    ('public.vehicle_comments_unified', $a$ac.comment_text,$a$, $b$viewer_text.comment_text(ac.id) AS comment_text,$b$),
    ('public.v_user_daily_activity', $a$"left"(ac.comment_text, 200)$a$, $b$"left"(viewer_text.comment_text(ac.id), 200)$b$)) v (reader, was, becomes)
  LOOP
    v_view := strpos(r.reader, '(') = 0;
    v_def := CASE WHEN v_view THEN pg_get_viewdef(to_regclass(r.reader)) ELSE pg_get_functiondef(to_regprocedure(r.reader)) END;
    CONTINUE WHEN strpos(v_def, r.becomes) = 0;
    v_def := replace(v_def, r.becomes, r.was);
    IF v_view THEN
      EXECUTE format('CREATE OR REPLACE VIEW %s WITH (security_invoker = true) AS %s', r.reader, v_def);
    ELSE
      EXECUTE v_def;
    END IF;
  END LOOP;
END $patch$;
DELETE FROM public.pipeline_registry WHERE table_name = 'auction_comments_public';
DROP VIEW IF EXISTS public.auction_comments_public;
DROP FUNCTION IF EXISTS viewer_text.comment_text(uuid);
DROP FUNCTION IF EXISTS viewer_text.stored_contact_pattern(text, text);
RESET lock_timeout;
RESET statement_timeout;
