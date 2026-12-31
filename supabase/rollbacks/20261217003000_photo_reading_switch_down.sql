-- Reverts 20261217003000: the claims and the watch go back, then the switch is removed. Everyone's photo reading is on again.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';
do $patch$
declare p record; d text;
begin
  for p in select * from (values
    ('public.claim_image_stage_work(text,integer,integer,uuid)', 1,
     $a$      and (p_user_id is null or v.user_id = p_user_id)
      and v.is_duplicate is not true$a$,
     $b$      and (p_user_id is null or v.user_id = p_user_id)
      and not exists (select 1 from public.photo_reading_switches sw where sw.user_id = v.user_id and not sw.is_on)  -- the person's switch
      and v.is_duplicate is not true$b$),
    ('public.claim_photo_pipeline_batch(integer,integer)', 1,
     $a$v.user_id is not null and v.is_duplicate = false$a$,
     $b$v.user_id is not null and not exists (select 1 from public.photo_reading_switches sw where sw.user_id = v.user_id and not sw.is_on) and v.is_duplicate = false$b$),
    ('public.assay_photo_reading_flow(boolean)', 1, $a$IF v_waiting > 0 AND NOT v_live_6h THEN$a$, $b$IF v_waiting > 0 AND public.photo_reading_expected() AND NOT v_live_6h THEN$b$),
    ('public.assay_photo_reading_flow(boolean)', 1, $a$IF v_stage_on AND v_rs.in_scope AND v_rs_due > 0$a$, $b$IF v_stage_on AND public.photo_reading_expected() AND v_rs.in_scope AND v_rs_due > 0$b$),
    ('public.assay_photo_reading_flow(boolean)', 1, $a$IF v_stage_on AND v_stage_due > 0$a$, $b$IF v_stage_on AND public.photo_reading_expected() AND v_stage_due > 0$b$)
  ) t(fn, times, old, new) loop
    d := pg_get_functiondef(p.fn::regprocedure);
    if (length(d) - length(replace(d, p.new, ''))) / length(p.new) <> p.times then
      raise exception '%: expected fragment not found', p.fn; end if;
    execute replace(d, p.new, p.old);
  end loop;
end $patch$;
drop function public.set_photo_reading(boolean, text);
drop function public.my_photo_reading(text);
drop function public.photo_reading_expected();
drop function public.photo_reading_on(uuid);
drop table public.photo_reading_switches;
commit;
