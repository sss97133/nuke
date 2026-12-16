-- Classify an advertised need for transmission work separately from
-- completed work in all three project views. No card writes or grants.
-- Revert via supabase/rollbacks/20261216030400_classified_transmission_evidence_down.sql
-- Test via python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  target constant regprocedure :=
    'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres'
    AND proconfig=ARRAY['search_path=public, pg_temp','plan_cache_mode=force_custom_plan'];
  IF md5(src)='e527aa1b5e4d0030cfcf23de542b6054' THEN RETURN; END IF;
  IF md5(src)<>'79f1e651fe913fd2fc4b34f076515c09' THEN
    RAISE EXCEPTION 'Unexpected classifieds reader before transmission evidence change';
  END IF;
  replacement := replace(src,$previous$        txt ~ '\m(bad (transmission|trans)\M|transmission ((is )?(shot|slips|stuck)|is bad|bad([.,!]|$))'
              '|needs (a )?(new )?(transmission|trans)([.,!;]|$)|transmission appears (to be )?stuck)'
          AND txt !~ '\m(no|not|never|without) (a )?(bad|transmission|trans)\M|\m(transmission|trans) (was |has been )?(fixed'
                     '|replaced|rebuilt)\M'
          AND txt !~ '\m(think|probably|suspect|might|maybe|if it)\M.{0,30}\m(trans|transmission)\M' AS gearbox,$previous$,$next$        -- A request to rebuild the transmission is a repair, even though
        -- the words 'transmission rebuilt' appear together in the request.
        (txt ~ '\m(bad (transmission|trans)\M|transmission ((is )?(shot|slips|stuck)|is bad|bad([.,!]|$))'
               '|needs (a )?(new )?(transmission|trans)([.,!;]|$)|transmission appears (to be )?stuck)'
          OR txt ~ '(^|[.!;,]) *((it |(the |this )?(car|truck) )?needs ((the )?(transmission|trans) (to be )?rebuilt'
                  '|(a )?(rebuilt (transmission|trans)|(transmission|trans) rebuild))'
                  '|(the )?(transmission|trans) needs ((a )?rebuild|(to be )?rebuilt)) *([.,!;]|$)')
          AND txt !~ '\m(no|not|never|without) (a )?(bad|transmission|trans)\M|\m(transmission|trans) (was |has been )?'
                     '(fixed|replaced)\M|\m(transmission|trans) (was |has been )rebuilt\M'
                     '|(^|[.!;,]) *(the )?(transmission|trans) rebuilt\M|\m(replaced|fixed) (the )?(transmission|trans)\M'
          AND txt !~ '\m(think|probably|suspect|might|maybe|if it|no longer)\M.{0,30}\m(trans|transmission)\M' AS gearbox,$next$);
  replacement := replace(replacement,$previous$        txt ~ '\m(rebuilt ([0-9] speed )?transmission|transmission (was )?rebuilt)\M'
          AND txt !~ '\m(no|not|needs) (a )?rebuilt\M|\mrebuilt transmission *[?]' AS rebuilt,$previous$,$next$        -- Give credit only for an affirmative statement about completed
        -- work. No questions, estimates, repair lists or loose spares.
        txt ~ '(^|[.!;,]) *(((it has |has )(a )?)?rebuilt ([0-9] speed )?transmission'
              '|(the )?transmission (was |has been )?rebuilt|(i|we) had (the )?transmission rebuilt)'
              '( (in )?(19|20)[0-9]{2})? *([.,!;]|$)'
          AND txt !~ '\m(needs?|needed|requires?|without|if|maybe|possibly|probably|think|never|not|no|spare|extra'
                     '|includes?|estimate|looking for|wanted|plan to|will|would|should|could|wants?|must)\M'
                     '[^.!?;]{0,55}\mrebuilt\M|\mrebuilt\M[^.!;]{0,55}[?]'
          -- A prior rebuild cannot be treated as a usable unit while the
          -- same ad calls for more transmission work.
          AND txt !~ '\m(needs?|requires?)\M[^.!?;]{0,40}\m(trans|transmission)\M'
                     '|\m(trans|transmission) (now )?(needs?|requires?|is (out|bad|shot)|slips)\M'
                     '|\m(only moves in reverse|not installed|needs installation)\M' AS rebuilt,$next$);
  IF md5(replacement)<>'e527aa1b5e4d0030cfcf23de542b6054' THEN
    RAISE EXCEPTION 'Unexpected transmission evidence replacement';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
