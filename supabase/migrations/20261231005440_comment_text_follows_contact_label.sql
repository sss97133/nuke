-- One label decides what a visitor reads of a phone number or an email address in an auction comment.
--
-- WHY. Skylar, 2026-12-30: "its as simple as labeling that with rls or sql to display of hide that data". 20261230223700 files these values by type in
--   contact_points, one row a value in a comment, and the type carries the label (observation_properties.visibility). The words of the comment itself never
--   followed it: every reader hands them out as typed.
-- MEASURED, production, 2026-12-30 23:43 UTC. 1,140 stored values in comments: 1,038 comments with a phone number, 102 with an address. Both types are labelled
--   masked, none shown. 5,406,000 of about 25.6 million comments have been read for them, newest first, back to 2026-10-15. The job contact-points-fill goes on.
-- WHAT CHANGES
--   viewer_text.comment_text(comment id)  the words of one comment for the person asking. For each stored value of that comment whose type is not labelled shown, the
--       value is replaced by the mark other readers use. Only stored values: a comment with none, or whose types are all shown, comes back as typed, byte for byte.
--       In full, as in vehicle_contact_points, for the service role and a viewer tied to the car.
--   auction_comments_public               the table's columns with those words in comment_text, for clients that read the table. Same rows for the same caller.
--       Without raw_html, key_claims and extracted_claims, which no client reads and which can repeat the words.
--   Six readers in the database take the words from the function: listed at READERS below.
-- WHAT DOES NOT CHANGE. No label, no row, no right on auction_comments: a client that reads the table still gets the words as typed. The table's comment_text closes to
--   visitors in a later file, once web and iPhone read the view. The list of what has to move first is in the pull request.
-- LIMITS. A comment not read yet has no stored value and is not masked; a new one is read as it lands. Another value nobody stored is never guessed here.
-- Beside 20261231002500_contact_label_reaches_page_text (the same label in the text of an ad): that file patches another line of popup_vehicle_intel(uuid), so either
--   can go first. It lists comments as not reached; this file reaches them.
-- Contract: supabase/sql/test_comment_text_follows_contact_label.sql
-- Undo: supabase/sql/revert_20261231005440_comment_text_follows_contact_label.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION viewer_text.stored_contact_pattern(p_property_key text, p_value text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  -- One stored value, in any of its writings: the same characters of an address, or the same digits of a number, with what people put between them. A number of
  -- another length or an address with more around it is another value. The +1 of a North American number may be left out, as contact_points_in adds it.
  SELECT CASE
    WHEN p_property_key = 'contact_email' THEN '(?i)(?<![a-z0-9._%+-])' || regexp_replace(p_value, '([^A-Za-z0-9@])', '\\\1', 'g') || '(?!\.?[a-z0-9-])'
    WHEN p_value LIKE '+1%' AND length(p_value) = 12 THEN
      '(?<![0-9])(?:\+?1[-. (*\u2011\u2013]{0,4})?\(?' || array_to_string(string_to_array(substr(p_value, 3), NULL), '[-. ()*\u2011\u2013]{0,4}') || '(?![0-9])'
    ELSE '(?<![0-9])\+?' || array_to_string(string_to_array(substr(p_value, 2), NULL), '(?:[-. ()*\u2011\u2013]|\(0\)){0,6}') || '(?![0-9])'
  END
$f$;
COMMENT ON FUNCTION viewer_text.stored_contact_pattern(text, text) IS
  'The writings of one value in contact_points, as a pattern. It finds that value and no other.';

CREATE OR REPLACE FUNCTION viewer_text.comment_text(p_comment_id uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  c_mark constant text := '[contact through Nuke]';
  v_text text;
  v_next text;
  v_vehicle uuid;
  v_asked boolean := false;
  r record;
BEGIN
  SELECT c.comment_text, c.vehicle_id INTO v_text, v_vehicle FROM public.auction_comments c WHERE c.id = p_comment_id;
  -- Addresses first: one can have a number in it.
  FOR r IN SELECT k.value, k.as_written, p.property_key
             FROM public.contact_points k JOIN public.observation_properties p ON p.id = k.property_id
            WHERE k.comment_id = p_comment_id AND p.visibility IS DISTINCT FROM 'shown'
            ORDER BY p.property_key, length(k.as_written) DESC, k.value LOOP
    IF NOT v_asked THEN
      v_asked := true;
      IF public.vehicle_viewer_tied(v_vehicle) THEN RETURN v_text; END IF;
    END IF;
    v_next := regexp_replace(v_text, viewer_text.stored_contact_pattern(r.property_key, r.value), c_mark, 'g');
    -- A writing the pattern does not know still goes, as it was stored.
    v_text := CASE WHEN v_next = v_text THEN replace(v_text, r.as_written, c_mark) ELSE v_next END;
  END LOOP;
  RETURN v_text;
END $f$;
COMMENT ON FUNCTION viewer_text.comment_text(uuid) IS
  'The words of one auction comment for the person asking. Each value stored for it in contact_points stands as a mark unless its type is labelled shown (observation_properties.visibility). In full for the service role and a viewer tied to the car. It does not ask whether the caller may see the comment: the reader does, by selecting from auction_comments as the caller.';
REVOKE ALL ON FUNCTION viewer_text.stored_contact_pattern(text, text), viewer_text.comment_text(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION viewer_text.comment_text(uuid) TO anon, authenticated, service_role;

CREATE OR REPLACE VIEW public.auction_comments_public WITH (security_invoker = true) AS
SELECT c.id, c.auction_event_id, c.vehicle_id, c.comment_type, c.posted_at, c.sequence_number, c.hours_until_close, c.author_username, c.author_type, c.author_total_likes,
       c.is_seller, viewer_text.comment_text(c.id) AS comment_text, c.word_count, c.has_question, c.has_media, c.media_urls, c.mentions, c.comment_likes, c.reply_count,
       c.is_flagged, c.bid_amount, c.is_leading_bid, c.bid_increment, c.sentiment, c.sentiment_score, c.toxicity_score, c.expertise_indicators, c.authenticity_score,
       c.expertise_score, c.influence_score, c.analyzed_at, c.created_at, c.platform, c.source_url, c.content_hash, c.author_bat_user_id, c.author_external_identity_id,
       c.external_identity_id, c.question_categories, c.question_primary_l1, c.question_primary_l2, c.question_classified_at, c.question_classify_method, c.bat_author_id,
       c.bat_comment_id, c.bat_author_likes, c.likers_count, c.merged_from_vehicle_id, c.community_stance_score, c.stance_scored_at, c.stance_model, c.condition_polarity,
       c.rubric_version, c.source_comment_id
  FROM public.auction_comments c;
COMMENT ON VIEW public.auction_comments_public IS
  'auction_comments for clients: the rows the caller may read, with a phone number or address in comment_text shown or masked by the label on its type. Read this, not the table.';
REVOKE ALL ON public.auction_comments_public FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.auction_comments_public TO anon, authenticated, service_role;

-- READERS. Each line stands exactly once in its live body, or the file stops. Any other line of the body may have changed since.
CREATE OR REPLACE FUNCTION pg_temp.comment_text_readers() RETURNS TABLE (reader text, was text, becomes text)
LANGUAGE sql AS $f$
  VALUES
  ('public.popup_vehicle_intel(uuid)', $a$'excerpt', left(c.comment_text, 1200)$a$, $b$'excerpt', left(viewer_text.comment_text(c.id), 1200)$b$),
  ('public.popup_vehicle_intel(uuid,uuid,jsonb)', $a$THEN left(f.comment_text,600) END$a$, $b$THEN left(viewer_text.comment_text(f.id),600) END$b$),
  ('public.get_make_model_sentiment_points(text,text,integer,text)', $a$'text', c.comment_text,$a$, $b$'text', viewer_text.comment_text(c.id),$b$),
  ('public.vehicle_sale_read(uuid)', $a$replace(ac.comment_text, '&amp;', '&') AS txt$a$, $b$replace(viewer_text.comment_text(ac.id), '&amp;', '&') AS txt$b$),
  ('public.vehicle_comments_unified', $a$ac.comment_text,$a$, $b$viewer_text.comment_text(ac.id) AS comment_text,$b$),
  ('public.v_user_daily_activity', $a$"left"(ac.comment_text, 200)$a$, $b$"left"(viewer_text.comment_text(ac.id), 200)$b$)
$f$;

DO $patch$
DECLARE r record; v_def text; v_view boolean;
BEGIN
  FOR r IN SELECT * FROM pg_temp.comment_text_readers() LOOP
    v_view := strpos(r.reader, '(') = 0;
    v_def := CASE WHEN v_view THEN pg_get_viewdef(to_regclass(r.reader)) ELSE pg_get_functiondef(to_regprocedure(r.reader)) END;
    CONTINUE WHEN strpos(v_def, r.becomes) > 0;  -- applied before
    IF (length(v_def) - length(replace(v_def, r.was, ''))) / length(r.was) IS DISTINCT FROM 1 THEN
      RAISE EXCEPTION '%: the line to change does not stand there exactly once; read it again', r.reader USING ERRCODE = '55000';
    END IF;
    v_def := replace(v_def, r.was, r.becomes);
    IF v_view THEN
      EXECUTE format('CREATE OR REPLACE VIEW %s WITH (security_invoker = true) AS %s', r.reader, v_def);
    ELSE
      EXECUTE v_def;
    END IF;
  END LOOP;
END $patch$;

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
SELECT 'auction_comments_public', NULL, 'viewer_text.comment_text', 'auction_comments for clients, comment_text by the label on phone numbers and addresses.', true, 'a view: write auction_comments through its importers'
 WHERE NOT EXISTS (SELECT 1 FROM public.pipeline_registry r WHERE r.table_name = 'auction_comments_public' AND r.column_name IS NULL);

RESET lock_timeout;
RESET statement_timeout;
