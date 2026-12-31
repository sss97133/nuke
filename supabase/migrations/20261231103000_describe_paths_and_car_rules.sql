-- Descriptions only, for the 24 columns that arrived blank on 2026-12-30: the ways into an account (20261231042707) and
-- the read rules narrowed to a car (20261230135500). Read from those two files and the live rows on 2026-12-31.
-- No data, type, constraint, grant or policy changes.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

COMMENT ON COLUMN public.account_paths.path IS 'Short key of one way to fill an account, such as car, photos or auction_name. my_account_paths() works out a state for it by this name.';
COMMENT ON COLUMN public.account_paths.name IS 'What a page calls this way.';
COMMENT ON COLUMN public.account_paths.asks IS 'The question put to the person while nothing has arrived by this way.';
COMMENT ON COLUMN public.account_paths.asks_again IS 'The question once a connection has ended (state stopped). Blank: asks is used again.';
COMMENT ON COLUMN public.account_paths.gives IS 'What the person gets by taking this way. {houses} is replaced with the auction houses whose names are stored.';
COMMENT ON COLUMN public.account_paths.counts IS 'The unit of the number shown for this way, such as cars or photos. Blank: no number is shown, which is not a count of zero.';
COMMENT ON COLUMN public.account_paths.needs IS 'Another way that has to come first: photos need a car. Blank: it stands alone.';
COMMENT ON COLUMN public.account_paths.is_open IS 'True when a person can take this way today. False says the product cannot do it yet, not that the person declined; see closed_because.';
COMMENT ON COLUMN public.account_paths.closed_because IS 'Why nobody can take this way yet, as read on the date it names. Required while is_open is false.';
COMMENT ON COLUMN public.account_paths.sort IS 'Order in which the ways are listed, lowest first.';

COMMENT ON COLUMN public.account_path_passes.user_id IS 'The signed-in account that answered. pass_account_path() writes only the caller''s own row.';
COMMENT ON COLUMN public.account_path_passes.path IS 'The way in the answer is about.';
COMMENT ON COLUMN public.account_path_passes.is_passed IS 'True: the person said "not me", so the question stops. False: they took that back. It is an answer to a question, never evidence of having no car, shop or photos; what arrives by that way still counts.';
COMMENT ON COLUMN public.account_path_passes.changed_at IS 'When the latest answer was given; an earlier answer is overwritten. If a connection ended after this moment, the question is put again.';

COMMENT ON COLUMN public.car_rows_open_on_purpose.table_name IS 'Table in public whose read rule stays as written, though its rows name a car.';
COMMENT ON COLUMN public.car_rows_open_on_purpose.policy_name IS 'The exact policy that is excused. Any other rule on the same table is still narrowed.';
COMMENT ON COLUMN public.car_rows_open_on_purpose.reason IS 'Why its rows may be read without a look at the car, as judged when the row was added. Nothing rechecks it.';
COMMENT ON COLUMN public.car_rows_open_on_purpose.added_at IS 'When the exception was recorded.';

COMMENT ON COLUMN public.car_rows_narrowed.id IS 'One narrowing, numbered in the order they were recorded.';
COMMENT ON COLUMN public.car_rows_narrowed.table_name IS 'Table in public whose read rule was changed.';
COMMENT ON COLUMN public.car_rows_narrowed.policy_name IS 'The policy that was changed. One policy can have several rows.';
COMMENT ON COLUMN public.car_rows_narrowed.was IS 'The rule before, as Postgres prints it. The undo of 20261230135500 reads it.';
COMMENT ON COLUMN public.car_rows_narrowed.became IS 'The rule right after the change. A later migration may have altered the policy again: read pg_policies for the rule in force.';
COMMENT ON COLUMN public.car_rows_narrowed.narrowed_at IS 'When the rule was changed.';
COMMIT;
