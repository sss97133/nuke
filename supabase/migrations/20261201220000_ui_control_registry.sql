BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- UI control registry: every button, sheet, alert, swipe, refresh and page control in the iOS app (apps/nuke-capture-ios) becomes a
-- row, the app's design rules become rows, and "is the app consistent" becomes a query instead of a review pass.
--   controls   what the scanner (scripts/ui-registry/scan.mjs) read from the Swift source, one row per call site, keyed so a line move
--              is the same control (control_key = file | kind | role | label-or-symbol | style | nth), with first_seen / last_seen /
--              removed_at so history survives refactors.
--   rules      one row per design rule: the role it governs, its canonical style, the allowed styles / labels / symbols, named file
--              exceptions with a reason, severity and the rationale. Seeded from scripts/ui-registry/rules.json (a test keeps both equal).
--   violations the open and resolved findings: which control broke which rule at which commit, and when it was fixed.
-- It is a new schema that nothing else reads or writes: not exposed to PostgREST (supabase/config.toml exposes only public and
-- graphql_public), no anon or authenticated access, no policy on any table (RLS on, default deny), service role only. It touches no
-- existing table, function or grant. Rollback: supabase/rollbacks/20261201220000_ui_control_registry_rollback.sql drops the schema.

CREATE SCHEMA ui_registry;
REVOKE ALL ON SCHEMA ui_registry FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA ui_registry TO service_role;
COMMENT ON SCHEMA ui_registry IS 'iOS UI control registry: scanned controls, design rules, rule violations. Service role only; see supabase/migrations/20261201220000_ui_control_registry.sql.';

CREATE TABLE ui_registry.controls (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  control_key text NOT NULL UNIQUE,
  screen text NOT NULL,
  role text NOT NULL CHECK (role ~ '^[a-z][a-z_]*$'),
  kind text NOT NULL,
  component text NOT NULL,
  style text NOT NULL,
  label text,
  symbol text,
  placement text,
  context text[] NOT NULL DEFAULT '{}',
  file text NOT NULL,
  line integer NOT NULL CHECK (line > 0),
  end_line integer NOT NULL,
  meta jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(meta) = 'object'),
  commit_sha text NOT NULL,
  first_seen timestamptz NOT NULL DEFAULT now(),
  last_seen timestamptz NOT NULL DEFAULT now(),
  removed_at timestamptz,
  CHECK (end_line >= line)
);
COMMENT ON TABLE ui_registry.controls IS 'One row per SwiftUI interaction call site, written by scripts/ui-registry/scan.mjs --sql. Heuristic classification: role and style are the scanner''s reading of the source, with the evidence (label, symbol, placement, context, meta) kept on the row.';
COMMENT ON COLUMN ui_registry.controls.role IS 'What the control does for the user: close, cancel, share, filter, primary, secondary, retry, refresh, open_vehicle, back, sign_in, page_indicator, or a neutral role (action, navigate, present, confirm, menu, gesture, swipe, search, form, link).';
COMMENT ON COLUMN ui_registry.controls.style IS 'How it looks or presents, one token per role (for close: done_trailing, done_leading, xmark_glass, xmark_custom, xmark_circle_fill, close_text, cancel_done_swap; for open_vehicle: push, push_embedded, sheet, fullScreenCover, embedded_root; for buttons the buttonStyle name).';
COMMENT ON COLUMN ui_registry.controls.control_key IS 'Stable identity across line moves: file | kind | role | label-or-symbol | style | nth occurrence of that tuple in the file.';
COMMENT ON COLUMN ui_registry.controls.removed_at IS 'Set by retire_unseen when a scan of the file no longer finds the control; cleared if it comes back.';
CREATE INDEX controls_role_style_idx ON ui_registry.controls (role, style) WHERE removed_at IS NULL;
CREATE INDEX controls_file_idx ON ui_registry.controls (file);

CREATE TABLE ui_registry.rules (
  id text PRIMARY KEY CHECK (id ~ '^[a-z0-9][a-z0-9-]*$'),
  role text NOT NULL CHECK (role ~ '^[a-z][a-z_]*$'),
  canonical_style text NOT NULL,
  allowed_styles text[] NOT NULL DEFAULT '{}',
  allowed_labels text[],
  allowed_symbols text[],
  predicate_sql text,
  exceptions jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(exceptions) = 'array'),
  severity text NOT NULL DEFAULT 'warn' CHECK (severity IN ('error', 'warn', 'info')),
  rationale text NOT NULL CHECK (char_length(rationale) > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);
COMMENT ON TABLE ui_registry.rules IS 'One design rule per row. A control of this role violates it when its style is not in allowed_styles (an empty list allows none), or its literal label is not in allowed_labels, or its symbol is not in allowed_symbols, or predicate_sql is true for it, unless an exception names its file.';
COMMENT ON COLUMN ui_registry.rules.predicate_sql IS 'Optional boolean SQL over ui_registry.controls aliased c; TRUE means c violates the rule. Evaluated only by violating_controls(), which only service_role can run; never accept a predicate from a user.';
COMMENT ON COLUMN ui_registry.rules.exceptions IS 'Array of {file, reason}: a control in that file (matched by path suffix) is exempt. The reason is required by convention and is shown in review.';
COMMENT ON COLUMN ui_registry.rules.canonical_style IS 'The one style new code should use. allowed_styles may hold more than this when two styles have distinct jobs (see rationale).';

CREATE TABLE ui_registry.violations (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  control_id bigint NOT NULL REFERENCES ui_registry.controls(id),
  rule_id text NOT NULL REFERENCES ui_registry.rules(id),
  commit_sha text NOT NULL,
  reason text NOT NULL,
  detected_at timestamptz NOT NULL DEFAULT now(),
  resolved_at timestamptz,
  resolved_commit_sha text
);
COMMENT ON TABLE ui_registry.violations IS 'History of rule violations. sync_violations() opens a row when a control starts violating a rule and resolves it when it stops (fixed, removed, or exempted).';
CREATE UNIQUE INDEX violations_open_uidx ON ui_registry.violations (control_id, rule_id) WHERE resolved_at IS NULL;
CREATE INDEX violations_rule_idx ON ui_registry.violations (rule_id, resolved_at);

-- The violation check: every live control against every live rule. Structured rules first, then predicate rules.
CREATE FUNCTION ui_registry.violating_controls()
RETURNS TABLE (control_id bigint, rule_id text, severity text, reason text)
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, ui_registry AS $fn$
DECLARE r record;
BEGIN
  RETURN QUERY
  SELECT c.id, ru.id, ru.severity,
         concat_ws('; ',
           CASE WHEN NOT (c.style = ANY (ru.allowed_styles))
                THEN format('style %L is not one of [%s] (canonical %L)', c.style, array_to_string(ru.allowed_styles, ', '), ru.canonical_style) END,
           CASE WHEN ru.allowed_labels IS NOT NULL AND c.label IS NOT NULL AND NOT (c.label = ANY (ru.allowed_labels))
                THEN format('label %L is not one of [%s]', c.label, array_to_string(ru.allowed_labels, ', ')) END,
           CASE WHEN ru.allowed_symbols IS NOT NULL AND c.symbol IS NOT NULL AND NOT (c.symbol = ANY (ru.allowed_symbols))
                THEN format('symbol %L is not one of [%s]', c.symbol, array_to_string(ru.allowed_symbols, ', ')) END)
  FROM ui_registry.controls c
  JOIN ui_registry.rules ru ON ru.role = c.role AND ru.retired_at IS NULL
  WHERE c.removed_at IS NULL
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(ru.exceptions) e
                    WHERE c.file = e->>'file' OR right(c.file, length(e->>'file') + 1) = '/' || (e->>'file'))
    AND (NOT (c.style = ANY (ru.allowed_styles))
         OR (ru.allowed_labels IS NOT NULL AND c.label IS NOT NULL AND NOT (c.label = ANY (ru.allowed_labels)))
         OR (ru.allowed_symbols IS NOT NULL AND c.symbol IS NOT NULL AND NOT (c.symbol = ANY (ru.allowed_symbols))));

  FOR r IN SELECT * FROM ui_registry.rules WHERE predicate_sql IS NOT NULL AND retired_at IS NULL LOOP
    RETURN QUERY EXECUTE format(
      'SELECT c.id, %L::text, %L::text, %L::text FROM ui_registry.controls c WHERE c.removed_at IS NULL AND c.role = %L AND (%s)',
      r.id, r.severity, 'predicate: ' || r.predicate_sql, r.role, r.predicate_sql);
  END LOOP;
END
$fn$;
COMMENT ON FUNCTION ui_registry.violating_controls() IS 'Live controls that break a live rule. Reads only the ui_registry tables.';

CREATE VIEW ui_registry.v_open_violations WITH (security_invoker = true) AS
SELECT v.severity, v.rule_id, c.role, c.style, c.screen, c.file, c.line, c.kind, c.label, c.symbol, c.placement, v.reason, c.commit_sha, c.id AS control_id
FROM ui_registry.violating_controls() v
JOIN ui_registry.controls c ON c.id = v.control_id
ORDER BY CASE v.severity WHEN 'error' THEN 0 WHEN 'warn' THEN 1 ELSE 2 END, v.rule_id, c.file, c.line;
COMMENT ON VIEW ui_registry.v_open_violations IS 'What breaks the rules right now, worst first: select * from ui_registry.v_open_violations.';

CREATE VIEW ui_registry.v_style_census WITH (security_invoker = true) AS
SELECT role, style, count(*) AS controls, count(DISTINCT file) AS files
FROM ui_registry.controls WHERE removed_at IS NULL GROUP BY role, style;
COMMENT ON VIEW ui_registry.v_style_census IS 'Controls per role and style, live only.';

CREATE VIEW ui_registry.v_multi_style_roles WITH (security_invoker = true) AS
SELECT s.role, count(*) AS styles, sum(s.controls) AS controls,
       jsonb_object_agg(s.style, s.controls ORDER BY s.controls DESC) AS style_counts,
       ru.canonical_style, (ru.id IS NOT NULL) AS has_rule
FROM ui_registry.v_style_census s
LEFT JOIN ui_registry.rules ru ON ru.role = s.role AND ru.retired_at IS NULL
GROUP BY s.role, ru.canonical_style, ru.id
HAVING count(*) > 1
ORDER BY styles DESC, controls DESC;
COMMENT ON VIEW ui_registry.v_multi_style_roles IS 'Roles that exist in more than one style: the "same control, several looks" list. Neutral roles (action, navigate, present) legitimately vary; a role with a rule should converge on its canonical style.';

-- Writers: the scan loader calls these with the service role.
CREATE FUNCTION ui_registry.sync_violations(p_commit text)
RETURNS TABLE (opened integer, resolved integer)
LANGUAGE plpgsql SET search_path = pg_catalog, ui_registry AS $fn$
DECLARE n_open integer; n_res integer;
BEGIN
  WITH ins AS (
    INSERT INTO ui_registry.violations (control_id, rule_id, commit_sha, reason)
    SELECT n.control_id, n.rule_id, p_commit, n.reason FROM ui_registry.violating_controls() n
    ON CONFLICT (control_id, rule_id) WHERE resolved_at IS NULL DO NOTHING
    RETURNING 1)
  SELECT count(*) INTO n_open FROM ins;
  WITH res AS (
    UPDATE ui_registry.violations v SET resolved_at = now(), resolved_commit_sha = p_commit
    WHERE v.resolved_at IS NULL AND NOT EXISTS (SELECT 1 FROM ui_registry.violating_controls() n WHERE n.control_id = v.control_id AND n.rule_id = v.rule_id)
    RETURNING 1)
  SELECT count(*) INTO n_res FROM res;
  RETURN QUERY SELECT n_open, n_res;
END
$fn$;
COMMENT ON FUNCTION ui_registry.sync_violations(text) IS 'Open violations that started, resolve those that stopped, stamped with the scanned commit. Call after loading controls.';

CREATE FUNCTION ui_registry.retire_unseen(p_files text[] DEFAULT NULL)
RETURNS integer LANGUAGE sql SET search_path = pg_catalog, ui_registry AS $fn$
  WITH r AS (
    UPDATE ui_registry.controls SET removed_at = now()
    WHERE removed_at IS NULL AND last_seen < now() AND (p_files IS NULL OR file = ANY (p_files))
    RETURNING 1)
  SELECT count(*)::integer FROM r
$fn$;
COMMENT ON FUNCTION ui_registry.retire_unseen(text[]) IS 'Within the loading transaction: mark controls the scan did not re-write (last_seen before this transaction began) as removed. NULL = every file (full scan).';

-- Access: service role only. RLS is on with no policy, so no other role reads or writes a row.
ALTER TABLE ui_registry.controls ENABLE ROW LEVEL SECURITY;
ALTER TABLE ui_registry.rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE ui_registry.violations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ui_registry FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ui_registry FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON ui_registry.controls, ui_registry.rules, ui_registry.violations TO service_role;   -- never DELETE
GRANT SELECT ON ui_registry.v_open_violations, ui_registry.v_style_census, ui_registry.v_multi_style_roles TO service_role;
GRANT EXECUTE ON FUNCTION ui_registry.violating_controls(), ui_registry.sync_violations(text), ui_registry.retire_unseen(text[]) TO service_role;
-- identity columns need their sequences to insert
GRANT USAGE ON ALL SEQUENCES IN SCHEMA ui_registry TO service_role;

-- SEED BEGIN (generated by: node scripts/ui-registry/scan.mjs --rules-sql)
INSERT INTO ui_registry.rules (id, role, canonical_style, allowed_styles, allowed_labels, allowed_symbols, exceptions, severity, rationale) VALUES
  ('close-style', 'close', 'done_trailing', ARRAY['done_trailing', 'xmark_glass']::text[], NULL, NULL, '[]'::jsonb, 'error', 'A sheet is dismissed one way: the system Done in the trailing toolbar slot (done_trailing). Full-screen photo and media viewers have no navigation bar, so they use the system xmark in a trailing glass control (xmark_glass). Canonical is done_trailing because it is the native, localized control that Liquid Glass styles for free, and 30 of the 34 plain Done buttons in main already use it. Not allowed: Done on the leading side, a Cancel/Done label swap on one button, ''Close'' text, xmark.circle.fill, and hand-drawn xmark circles.'),
  ('open-vehicle-push', 'open_vehicle', 'push', ARRAY['push']::text[], NULL, NULL, '[{"file":"VehicleDetailView.swift","reason":"the sheet shell itself (embedInNavigationStack: true owns its own stack) and the vehicle-to-vehicle destination registered inside that sheet"},{"file":"NukeCaptureApp.swift","reason":"debug/deep-link root that presents the vehicle as the app root, not from another screen"}]'::jsonb, 'error', 'A vehicle opens one way from every screen: a push with embedInNavigationStack: false, so the system back chevron and edge swipe always work and the user keeps their place. Sheets with a leading Done (ProfileTab Live now card, garage row, photo viewer) and pushes that leave embedInNavigationStack at its default (a second NavigationStack and a Done inside a pushed page) are the violations.'),
  ('filter-style', 'filter', 'filter_sheet', ARRAY['filter_sheet', 'segmented']::text[], NULL, ARRAY['line.3.horizontal.decrease.circle', 'line.3.horizontal.decrease']::text[], '[]'::jsonb, 'warn', 'Two filter controls, each with one job. A segmented Picker switches between a few exclusive views of the same data (lens, list/map/chart). Anything with more than one facet is one icon-only toolbar button, line.3.horizontal.decrease.circle, that opens one filter sheet (filter_sheet). Menus, text+icon buttons, glass chips and per-facet menu pickers are the variants to retire. The symbol is Apple''s own filter glyph; slider.horizontal.3 reads as ''adjust'', not ''filter''.'),
  ('primary-button-style', 'primary', 'NukePrimaryButtonStyle', ARRAY['NukePrimaryButtonStyle']::text[], NULL, NULL, '[]'::jsonb, 'error', 'One main button. DesignSystem.swift declares NukePrimaryButtonStyle ''the one main button style'', and it is the only name that lets Liquid Glass land in one place: change its body to .glassProminent once and every main button follows. borderedProminent (13 main buttons, plus 10 retry buttons) and one-off custom fills are the variants to move over.'),
  ('retry-label-style', 'retry', 'NukePrimaryButtonStyle', ARRAY['NukePrimaryButtonStyle']::text[], ARRAY['Try again']::text[], NULL, '[]'::jsonb, 'warn', 'A failed read shows NukeLoadFailed (one sentence and a ''Try again'' button in the main style, DesignSystem.swift). The label is ''Try again'' because the shared component already says it, so adopting the component fixes label and style together. ''Retry'' is the majority wording in the code today, but it is typed by hand in dozens of places instead of living in one.'),
  ('share-native', 'share', 'ShareLink', ARRAY['ShareLink']::text[], NULL, ARRAY['square.and.arrow.up']::text[], '[]'::jsonb, 'warn', 'Sharing is the system ShareLink with square.and.arrow.up. A UIActivityViewController wrapper or a hand-built Button is a second way to say the same thing; when the payload has to be built asynchronously (a rendered card), ShareLink still takes a Transferable preview.'),
  ('refresh-pull', 'refresh', 'pull', ARRAY['pull']::text[], NULL, NULL, '[]'::jsonb, 'info', 'Refreshing a list is the system pull (.refreshable). A visible Refresh button duplicates it and puts a second control on screen. Absence (a scrolling remote list with no .refreshable) is not a row the scanner can see; that check needs per-screen data and is not built yet.'),
  ('sign-in-entry', 'sign_in', 'NukePrimaryButtonStyle', ARRAY['NukePrimaryButtonStyle', 'icon_person']::text[], ARRAY['Sign in']::text[], ARRAY['person.circle', 'person.circle.fill']::text[], '[]'::jsonb, 'warn', 'Signed out, the way in is a main-style button reading ''Sign in'' (sentence case, like every other Nuke button). Signed in, the account door is the person.circle toolbar icon. ''Sign In'' in title case, plain-text variants and bordered variants are the ones to align.'),
  ('page-indicator-system', 'page_indicator', 'system_dots', ARRAY['system_dots']::text[], NULL, NULL, '[]'::jsonb, 'info', 'A paged TabView shows the system page dots. indexDisplayMode: .never hides them; that is only right where the screen draws a stronger indicator of its own, so each hidden case needs a reason (add an exception row naming it) instead of a silent absence.'),
  ('back-system', 'back', 'system', ARRAY[]::text[], NULL, NULL, '[{"file":"LedgerMap.swift","reason":"the map''s own back chevron steps up one market level (make, family, model, year), which is not a navigation-stack pop; the system chevron cannot do that"}]'::jsonb, 'error', 'Back is the system chevron and edge swipe of a NavigationStack; the app draws none. A custom chevron button or navigationBarBackButtonHidden is a violation unless the screen steps through state that is not a stack push, which is the one named exception (Ledger map levels).')
ON CONFLICT (id) DO NOTHING;
-- SEED END

COMMIT;
