-- civic: public-procurement records (awards, open notices, budget lines) landed per source record as published.
--
-- Grain and keys
--   civic.source        one row per publisher feed (decp, boamp, ted, marches_securises, place, derived_csv)
--   civic.document      one row per fetched payload (url + sha1); the witness every landed row points at
--   civic.legal_entity  one row per French legal entity, keyed by SIREN (9 digits, from a 14-digit SIRET or a
--                       9-digit SIREN as published); organization_id is a nullable link to public.organizations
--   civic.contract      one row per (source, source_id, lot_no): a notice lot or an awarded contract/lot as that
--                       source published it. No cross-source merging at write time.
--   civic.holder        contract x holder, in published order; entity_id when a SIREN was published, else the
--                       raw name string ("Groupement : SCE SAS et C2R" stays one row)
--   civic.amount        contract x kind x period x modification x tender; kinds are never summed together
--   civic.budget_line   one row per printed budget line (AP total, CP scheduled, spent, voted, estimate)
-- Judgments (cross-source fold, category labels, equal split among co-holders, open/closed) are views:
--   civic.v_contract_amount, civic.v_award, civic.v_entity_wins, civic.v_open_notices.
-- Writers (service_role only, SECURITY DEFINER, idempotent upserts):
--   public.civic_land_document(p jsonb), public.civic_land_record(p jsonb), public.civic_land_budget_line(p jsonb).
-- Existing tables: only a foreign key from civic.legal_entity.organization_id to public.organizations(id) (brief SHARE ROW
-- EXCLUSIVE lock there; no rows change). Schema civic is not exposed through PostgREST. The file runs as one transaction.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

BEGIN;

CREATE SCHEMA IF NOT EXISTS civic;
COMMENT ON SCHEMA civic IS
  'Public-procurement and public-budget records (French DECP, BOAMP, TED, buyer profiles, PLACE, deliberation and budget PDFs) landed per source record as published. Not exposed through PostgREST; written only by public.civic_land_* (service_role).';
REVOKE ALL ON SCHEMA civic FROM PUBLIC;
REVOKE ALL ON SCHEMA civic FROM anon, authenticated;
GRANT USAGE ON SCHEMA civic TO service_role;

-- ---------------------------------------------------------------------------------------------------------
-- civic.source
-- public.observation_sources was considered and not used: its category enum (source_category) has no
-- procurement/government-publication value, and its columns (makes_covered, supported_observations of
-- observation_kind, species/species_set) are shaped for vehicle-market venues whose readers rank sources.
CREATE TABLE civic.source (
  code       text PRIMARY KEY CHECK (code ~ '^[a-z][a-z0-9_]*$'),
  name       text NOT NULL,
  publisher  text NOT NULL,
  home_url   text CHECK (home_url IS NULL OR home_url ~ '^https?://'),
  licence    text,
  note       text
);
COMMENT ON TABLE civic.source IS 'Publisher feeds that civic rows are landed from. One row per feed; rows are reference data seeded by migration.';
COMMENT ON COLUMN civic.source.code IS 'Stable feed code used as civic.contract.source_code / civic.budget_line.source_code.';
COMMENT ON COLUMN civic.source.name IS 'Human name of the feed.';
COMMENT ON COLUMN civic.source.publisher IS 'Who publishes the feed.';
COMMENT ON COLUMN civic.source.home_url IS 'Landing page of the feed.';
COMMENT ON COLUMN civic.source.licence IS 'Reuse licence of the feed as stated by its publisher, when known.';
COMMENT ON COLUMN civic.source.note IS 'What the feed covers and how it is read.';

INSERT INTO civic.source (code, name, publisher, home_url, licence, note) VALUES
  ('decp', 'Données essentielles de la commande publique, consolidated tabular export', 'data.gouv.fr (DECP consolidation)',
   'https://www.data.gouv.fr/datasets/608c055b35eb4e6ee20eb325', 'Licence Ouverte 2.0',
   'One row per uid x modification x titulaire; a contract appears under several uids across sub-feeds (sourceDataset). Montant is HT; for an accord-cadre it is the maximum.'),
  ('boamp', 'Bulletin officiel des annonces des marchés publics', 'DILA', 'https://www.boamp.fr', 'Licence Ouverte 2.0',
   'Notices (avis de marché, attribution, rectificatif) in three schemas: legacy BOAMP XML-as-JSON, FNSimple/MAPA, eForms.'),
  ('ted', 'Tenders Electronic Daily', 'Publications Office of the European Union', 'https://ted.europa.eu', 'Commission Decision 2011/833/EU (free reuse)',
   'EU-threshold notices; most mirror BOAMP JOUE notices.'),
  ('marches_securises', 'Marchés Sécurisés buyer profile', 'marches-securises.fr', 'https://www.marches-securises.fr', NULL,
   'Buyer profile of the Collectivité de Saint-Barthélemy since 2025: listing (reference, procedure, closing time) and the AAPC / DCE files.'),
  ('place', 'PLACE, plateforme des achats de l''État', 'Direction des achats de l''État', 'https://www.marches-publics.gouv.fr', NULL,
   'State buyers'' consultations and their DCE (règlement de la consultation).'),
  ('derived_csv', 'Agent transcription of published PDFs', 'Nuke agent transcription (cites the PDF in civic.document)', NULL, NULL,
   'Rows that exist in no structured raw payload: deliberation awards and authorisations, budget annex lines (BP, CA/CFU, AP/CP annexes). Read from PDFs or OCR by an agent; trust accordingly.')
ON CONFLICT (code) DO NOTHING;

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE civic.document (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_code  text NOT NULL REFERENCES civic.source(code),
  url          text NOT NULL CHECK (url ~ '^https?://'),
  sha1         text CHECK (sha1 IS NULL OR sha1 ~ '^[0-9a-f]{40}$'),
  byte_size    bigint CHECK (byte_size IS NULL OR byte_size >= 0),
  fetched_at   timestamptz,
  media_type   text,
  title        text,
  landed_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT document_url_sha1_key UNIQUE NULLS NOT DISTINCT (url, sha1)
);
COMMENT ON TABLE civic.document IS 'A fetched payload that civic rows cite as witness: its origin URL, the sha1 of the bytes held when landed, and when it was fetched. A refetch with different bytes is a new row. sha1 is null when the document is cited by URL but its bytes were not hashed (derived_csv citations).';
COMMENT ON COLUMN civic.document.id IS 'Surrogate key cited by civic.contract/amount/budget_line.document_id.';
COMMENT ON COLUMN civic.document.source_code IS 'Feed the document belongs to.';
COMMENT ON COLUMN civic.document.url IS 'Where the payload was fetched from (dataset resource, API query, notice page or PDF).';
COMMENT ON COLUMN civic.document.sha1 IS 'SHA-1 (hex) of the payload bytes as held by the loader; null when only the URL is cited.';
COMMENT ON COLUMN civic.document.byte_size IS 'Size of the hashed payload in bytes.';
COMMENT ON COLUMN civic.document.fetched_at IS 'When the payload was fetched (file mtime when the fetch time was not recorded).';
COMMENT ON COLUMN civic.document.media_type IS 'Payload format (application/json, application/pdf, text/html, application/vnd.apache.parquet...).';
COMMENT ON COLUMN civic.document.title IS 'Short description of the payload.';
COMMENT ON COLUMN civic.document.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE civic.legal_entity (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  siren              text NOT NULL UNIQUE CHECK (siren ~ '^[0-9]{9}$'),
  name               text NOT NULL,
  organization_id    uuid REFERENCES public.organizations(id) ON DELETE SET NULL,
  first_document_id  uuid REFERENCES civic.document(id),
  landed_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX legal_entity_organization_id_idx ON civic.legal_entity (organization_id) WHERE organization_id IS NOT NULL;
COMMENT ON TABLE civic.legal_entity IS 'A French legal entity (buyer or holder) keyed by SIREN. Created only from a published identifier: a 14-digit SIRET (SIREN = first 9 digits) or a 9-digit SIREN. A name with no identifier never creates an entity; it stays a raw string on civic.holder / civic.contract.';
COMMENT ON COLUMN civic.legal_entity.id IS 'Surrogate key.';
COMMENT ON COLUMN civic.legal_entity.siren IS 'SIREN, 9 digits.';
COMMENT ON COLUMN civic.legal_entity.name IS 'Name as published on the first record that carried this SIREN (not normalised; later spellings stay on the holder rows).';
COMMENT ON COLUMN civic.legal_entity.organization_id IS 'Link to public.organizations when the entity is matched to a Nuke organization; null until a separate linking step sets it.';
COMMENT ON COLUMN civic.legal_entity.first_document_id IS 'Document of the first record that carried this SIREN.';
COMMENT ON COLUMN civic.legal_entity.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE civic.contract (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_code      text NOT NULL REFERENCES civic.source(code),
  source_id        text NOT NULL CHECK (source_id <> ''),
  lot_no           text NOT NULL DEFAULT '',
  stage            text NOT NULL CHECK (stage IN ('notice', 'awarded', 'not_awarded')),
  notice_type      text,
  feed             text,
  source_ref       text,
  buyer_entity_id  uuid REFERENCES civic.legal_entity(id),
  buyer_name       text,
  buyer_id_raw     text,
  buyer_ref        text,
  buyer_ref_from   text CHECK (buyer_ref_from IN ('published', 'source_ref', 'object_text')),
  object           text,
  lot_title        text,
  cpv              text,
  nature           text,
  contract_form    text,
  procedure        text,
  published_on     date,
  notified_on      date,
  deadline_at      timestamptz,
  duration_months  numeric(6,1) CHECK (duration_months IS NULL OR duration_months >= 0),
  renewals         smallint CHECK (renewals IS NULL OR renewals >= 0),
  place            text,
  url              text,
  document_id      uuid NOT NULL REFERENCES civic.document(id),
  landed_at        timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT contract_source_record_key UNIQUE (source_code, source_id, lot_no),
  CONSTRAINT contract_ref_provenance CHECK ((buyer_ref IS NULL) = (buyer_ref_from IS NULL))
);
CREATE INDEX contract_buyer_ref_idx ON civic.contract (buyer_entity_id, buyer_ref, lot_no) WHERE buyer_ref IS NOT NULL;
CREATE INDEX contract_stage_deadline_idx ON civic.contract (stage, deadline_at);
CREATE INDEX contract_document_id_idx ON civic.contract (document_id);
COMMENT ON TABLE civic.contract IS 'One row per source record and lot, as that source published it: a notice lot (stage notice), an awarded contract or lot (awarded) or a lot closed without award (not_awarded). Key (source_code, source_id, lot_no). Several rows can describe one real contract (DECP sub-feeds, BOAMP, TED, deliberations); civic.v_award folds them by a stated rule.';
COMMENT ON COLUMN civic.contract.id IS 'Surrogate key.';
COMMENT ON COLUMN civic.contract.source_code IS 'Feed the record was published in.';
COMMENT ON COLUMN civic.contract.source_id IS 'The record''s key in its feed: DECP uid, BOAMP idweb, TED publication number, platform consultation reference, PLACE consultation id, or the deliberation number for derived_csv.';
COMMENT ON COLUMN civic.contract.lot_no IS 'Lot identifier as published ('''' when the record has no lot). DECP uids are already per lot: their lot, parsed from source_ref, is kept here for the fold.';
COMMENT ON COLUMN civic.contract.stage IS 'notice = call for tenders / prior information / rectification; awarded = attribution or contract data; not_awarded = lot declared infructueux or sans suite.';
COMMENT ON COLUMN civic.contract.notice_type IS 'The source''s own notice type as published (BOAMP nature, eForms notice subtype, TED notice type, DECP for contract data).';
COMMENT ON COLUMN civic.contract.feed IS 'Sub-feed inside the source as published (DECP sourceDataset, BOAMP famille).';
COMMENT ON COLUMN civic.contract.source_ref IS 'The record''s own identifier field as published when it differs from source_id (DECP id, eForms contract-folder reference).';
COMMENT ON COLUMN civic.contract.buyer_entity_id IS 'Buyer legal entity when the record published the buyer''s SIRET/SIREN.';
COMMENT ON COLUMN civic.contract.buyer_name IS 'Buyer name as published.';
COMMENT ON COLUMN civic.contract.buyer_id_raw IS 'Buyer identifier as published (usually SIRET).';
COMMENT ON COLUMN civic.contract.buyer_ref IS 'Buyer''s internal consultation reference (e.g. 26MF24), upper-cased without spaces. Used as the fold key of civic.v_award.';
COMMENT ON COLUMN civic.contract.buyer_ref_from IS 'Where buyer_ref came from: published = a field of its own in the record; source_ref = parsed from the DECP id (year + ref + lot); object_text = matched in the object text.';
COMMENT ON COLUMN civic.contract.object IS 'Object of the consultation or contract as published.';
COMMENT ON COLUMN civic.contract.lot_title IS 'Lot title as published.';
COMMENT ON COLUMN civic.contract.cpv IS 'Main CPV code, 8 digits when the published value had them (check digit dropped); otherwise as published.';
COMMENT ON COLUMN civic.contract.nature IS 'Type of purchase as published (Travaux / Services / Fournitures and variants).';
COMMENT ON COLUMN civic.contract.contract_form IS 'Contract form as published (Marché, Accord-cadre, Marché subséquent...).';
COMMENT ON COLUMN civic.contract.procedure IS 'Procedure as published.';
COMMENT ON COLUMN civic.contract.published_on IS 'Publication date of the notice or of the contract data.';
COMMENT ON COLUMN civic.contract.notified_on IS 'Notification (award) date of the contract as published; for DECP the date on the first modification row of the uid.';
COMMENT ON COLUMN civic.contract.deadline_at IS 'Offer deadline, with the buyer''s time zone applied (America/St_Barthelemy, America/Guadeloupe...).';
COMMENT ON COLUMN civic.contract.duration_months IS 'Duration in months as published (for a renewable framework: the initial period; see renewals).';
COMMENT ON COLUMN civic.contract.renewals IS 'Number of renewal periods as published.';
COMMENT ON COLUMN civic.contract.place IS 'Place of performance code or text as published (INSEE commune 97133, department 977...).';
COMMENT ON COLUMN civic.contract.url IS 'Per-record public page (BOAMP notice, TED notice, colibre.fr DECP page, platform consultation page).';
COMMENT ON COLUMN civic.contract.document_id IS 'Witness: the payload the record was read from.';
COMMENT ON COLUMN civic.contract.landed_at IS 'When the row was first written.';
COMMENT ON COLUMN civic.contract.updated_at IS 'When the row was last re-landed by the writer.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE civic.holder (
  contract_id  uuid NOT NULL REFERENCES civic.contract(id),
  ordinal      smallint NOT NULL CHECK (ordinal >= 1),
  entity_id    uuid REFERENCES civic.legal_entity(id),
  name_raw     text,
  id_raw       text,
  id_scheme    text,
  tender_ref   text NOT NULL DEFAULT '',
  landed_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (contract_id, ordinal),
  CONSTRAINT holder_has_identity CHECK (entity_id IS NOT NULL OR coalesce(name_raw, '') <> '' OR coalesce(id_raw, '') <> '')
);
CREATE INDEX holder_entity_id_idx ON civic.holder (entity_id) WHERE entity_id IS NOT NULL;
COMMENT ON TABLE civic.holder IS 'Holders (titulaires) of a contract row, in published order. entity_id is set only when the record published a SIRET/SIREN; otherwise the raw name string is the holder (a groupement written as one string stays one row).';
COMMENT ON COLUMN civic.holder.contract_id IS 'The contract row.';
COMMENT ON COLUMN civic.holder.ordinal IS '1-based position among the record''s holders, in published order.';
COMMENT ON COLUMN civic.holder.entity_id IS 'Legal entity derived from the published identifier, when there is one.';
COMMENT ON COLUMN civic.holder.name_raw IS 'Holder name exactly as published.';
COMMENT ON COLUMN civic.holder.id_raw IS 'Holder identifier as published (SIRET, SIREN, VAT number, foreign id).';
COMMENT ON COLUMN civic.holder.id_scheme IS 'Identifier type as published (SIRET, TVA, HORS_UE...).';
COMMENT ON COLUMN civic.holder.tender_ref IS 'Tender or decision the holder won inside a lot with several winners (eForms LotTender id, legacy DECISION position); '''' when the lot has one tender.';
COMMENT ON COLUMN civic.holder.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE civic.amount (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  contract_id   uuid NOT NULL REFERENCES civic.contract(id),
  kind          text NOT NULL CHECK (kind IN ('award', 'ceiling', 'estimate', 'amendment_total', 'grant', 'payment')),
  amount_eur    numeric(16,2) NOT NULL CHECK (amount_eur >= 0),
  basis         text NOT NULL DEFAULT 'unknown' CHECK (basis IN ('HT', 'TTC', 'unknown')),
  period_scope  text NOT NULL DEFAULT 'term' CHECK (period_scope IN ('term', 'period')),
  period_no     smallint NOT NULL DEFAULT 0 CHECK (period_no >= 0),
  seq           smallint NOT NULL DEFAULT 0 CHECK (seq >= 0),
  tender_ref    text NOT NULL DEFAULT '',
  as_of         date,
  document_id   uuid NOT NULL REFERENCES civic.document(id),
  landed_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT amount_key UNIQUE (contract_id, kind, period_scope, period_no, seq, tender_ref),
  CONSTRAINT amount_term_has_no_period CHECK (period_scope = 'period' OR period_no = 0),
  CONSTRAINT amount_seq_only_on_amendments CHECK (kind = 'amendment_total' OR seq = 0)
);
CREATE INDEX amount_document_id_idx ON civic.amount (document_id);
COMMENT ON TABLE civic.amount IS 'A euro amount a source published for a contract row. Kinds are never summed together: award = notified amount; ceiling = framework / bons-de-commande maximum; estimate = buyer''s estimate in a notice; amendment_total = contract total after modification seq (DECP); grant; payment. Budget lines live in civic.budget_line.';
COMMENT ON COLUMN civic.amount.id IS 'Surrogate key.';
COMMENT ON COLUMN civic.amount.contract_id IS 'The contract row.';
COMMENT ON COLUMN civic.amount.kind IS 'award | ceiling | estimate | amendment_total | grant | payment. Taken from published fields only (DECP nature accord-cadre => ceiling; eForms FrameworkMaximumAmount => ceiling; legacy MONTANT_MAXI => ceiling; notice values => estimate).';
COMMENT ON COLUMN civic.amount.amount_eur IS 'Amount in euros as published.';
COMMENT ON COLUMN civic.amount.basis IS 'HT (before VAT), TTC (VAT included) or unknown when the source does not say.';
COMMENT ON COLUMN civic.amount.period_scope IS 'term = the amount covers the whole contract term; period = it covers one period (period_no).';
COMMENT ON COLUMN civic.amount.period_no IS 'For period_scope = period: 0 = initial period, n = renewal n. Always 0 for term.';
COMMENT ON COLUMN civic.amount.seq IS 'For amendment_total: the DECP modification number the total is after. 0 for every other kind.';
COMMENT ON COLUMN civic.amount.tender_ref IS 'Tender inside a lot with several winners (matches civic.holder.tender_ref); '''' otherwise.';
COMMENT ON COLUMN civic.amount.as_of IS 'Date the amount was published or took effect, when the source gives one.';
COMMENT ON COLUMN civic.amount.document_id IS 'Witness: the payload the amount was read from.';
COMMENT ON COLUMN civic.amount.landed_at IS 'When the row was written.';

-- ---------------------------------------------------------------------------------------------------------
CREATE TABLE civic.budget_line (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_code      text NOT NULL REFERENCES civic.source(code),
  source_id        text NOT NULL CHECK (source_id <> ''),
  line_key         text NOT NULL CHECK (line_key <> ''),
  sub_kind         text NOT NULL CHECK (sub_kind IN ('ap_total', 'cp_scheduled', 'spent', 'voted', 'estimate')),
  period_label     text NOT NULL DEFAULT '',
  occurrence       smallint NOT NULL DEFAULT 1 CHECK (occurrence >= 1),
  period_year      smallint CHECK (period_year IS NULL OR period_year BETWEEN 1990 AND 2100),
  buyer_entity_id  uuid REFERENCES civic.legal_entity(id),
  buyer_name       text,
  amount_eur       numeric(16,2) NOT NULL,
  basis            text NOT NULL DEFAULT 'unknown' CHECK (basis IN ('HT', 'TTC', 'unknown')),
  status_note      text,
  note             text,
  url              text,
  document_id      uuid NOT NULL REFERENCES civic.document(id),
  landed_at        timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT budget_line_key UNIQUE (source_code, source_id, line_key, sub_kind, period_label, occurrence)
);
CREATE INDEX budget_line_document_id_idx ON civic.budget_line (document_id);
COMMENT ON TABLE civic.budget_line IS 'A line printed in a public budget document (BP, CA/CFU/compte unique, AP/CP annex, deliberation). Amounts are the buyer''s credits, not contract values, and sub-kinds are never summed together; an AP total appears once per annex vintage and sub-operations repeat inside it, so the table must not be summed whole.';
COMMENT ON COLUMN civic.budget_line.id IS 'Surrogate key.';
COMMENT ON COLUMN civic.budget_line.source_code IS 'Feed; derived_csv for lines transcribed from PDFs.';
COMMENT ON COLUMN civic.budget_line.source_id IS 'The budget document as cited (e.g. "2026-047 CT annexe AE-AP", "BP 2026 annexe 3 (2026-019 CT) A2.1", a deliberation number).';
COMMENT ON COLUMN civic.budget_line.line_key IS 'The line as printed: AP/AE number and label, or operation number and label.';
COMMENT ON COLUMN civic.budget_line.sub_kind IS 'ap_total = programme authorisation (AP/AE) total; cp_scheduled = payment credit scheduled for a year; spent = realised (mandated) spend; voted = credit voted in a BP for a year; estimate = an operation cost estimate stated in a deliberation.';
COMMENT ON COLUMN civic.budget_line.period_label IS 'Year or span as printed ("2027", "2020-2028"); '''' when not printed.';
COMMENT ON COLUMN civic.budget_line.occurrence IS 'Repeat number of the same (document, line, sub_kind, period) within the document (e.g. an AP total printed again as an earlier vintage).';
COMMENT ON COLUMN civic.budget_line.period_year IS 'Single fiscal year of the amount when period_label is one year.';
COMMENT ON COLUMN civic.budget_line.buyer_entity_id IS 'The public body whose budget this is.';
COMMENT ON COLUMN civic.budget_line.buyer_name IS 'Name of the public body as cited.';
COMMENT ON COLUMN civic.budget_line.amount_eur IS 'Amount in euros as printed.';
COMMENT ON COLUMN civic.budget_line.basis IS 'HT, TTC or unknown.';
COMMENT ON COLUMN civic.budget_line.status_note IS 'Status of the line in its document as transcribed (current, superseded vintage, planned, realised...).';
COMMENT ON COLUMN civic.budget_line.note IS 'Transcriber''s note.';
COMMENT ON COLUMN civic.budget_line.url IS 'URL of the budget PDF.';
COMMENT ON COLUMN civic.budget_line.document_id IS 'Witness: the cited document.';
COMMENT ON COLUMN civic.budget_line.landed_at IS 'When the row was first written.';
COMMENT ON COLUMN civic.budget_line.updated_at IS 'When the row was last re-landed by the writer.';

-- RLS on, no policies: nothing but the definer writers and service_role reads reach these tables.
ALTER TABLE civic.source       ENABLE ROW LEVEL SECURITY;
ALTER TABLE civic.document     ENABLE ROW LEVEL SECURITY;
ALTER TABLE civic.legal_entity ENABLE ROW LEVEL SECURITY;
ALTER TABLE civic.contract     ENABLE ROW LEVEL SECURITY;
ALTER TABLE civic.holder       ENABLE ROW LEVEL SECURITY;
ALTER TABLE civic.amount       ENABLE ROW LEVEL SECURITY;
ALTER TABLE civic.budget_line  ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------------------------------------
-- Helpers

CREATE FUNCTION civic.siren_of(p_id text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN d ~ '^[0-9]{14}$' THEN left(d, 9)
    WHEN d ~ '^[0-9]{9}$'  THEN d
  END
  FROM (SELECT regexp_replace(coalesce(p_id, ''), '[\s.]', '', 'g') AS d) s
$$;
COMMENT ON FUNCTION civic.siren_of(text) IS 'SIREN from a published identifier: the first 9 digits of a 14-digit SIRET, or a 9-digit SIREN; spaces and dots ignored. Null for anything else (VAT numbers, foreign ids, malformed values).';

CREATE FUNCTION civic.lot_norm(p_lot text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN coalesce(p_lot, '') = '' THEN ''
    WHEN p_lot ~ '[0-9]' THEN coalesce(nullif(ltrim(substring(p_lot FROM '[0-9]+'), '0'), ''), '0')
    ELSE upper(p_lot)
  END
$$;
COMMENT ON FUNCTION civic.lot_norm(text) IS 'Lot identifier normalised for folding: the first run of digits without leading zeros (LOT-0001, 01, "3" => 1, 1, 3); upper-cased text when there are no digits; '''' for no lot.';

CREATE FUNCTION civic.entity_upsert(p_id text, p_name text, p_document_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_siren text := civic.siren_of(p_id);
  v_id uuid;
BEGIN
  IF v_siren IS NULL THEN
    RETURN NULL;
  END IF;
  INSERT INTO civic.legal_entity (siren, name, first_document_id)
  VALUES (v_siren, coalesce(nullif(btrim(p_name), ''), v_siren), p_document_id)
  ON CONFLICT (siren) DO NOTHING
  RETURNING id INTO v_id;
  IF v_id IS NULL THEN
    SELECT id INTO v_id FROM civic.legal_entity WHERE siren = v_siren;
  END IF;
  RETURN v_id;
END
$$;
COMMENT ON FUNCTION civic.entity_upsert(text, text, uuid) IS 'Returns the civic.legal_entity id for a published identifier, creating the entity on first sight (name and document of first sight kept). Null when the identifier yields no SIREN.';
REVOKE ALL ON FUNCTION civic.entity_upsert(text, text, uuid) FROM PUBLIC;

-- ---------------------------------------------------------------------------------------------------------
-- Writers

CREATE FUNCTION public.civic_land_document(p jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_id uuid;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'object' THEN
    RAISE EXCEPTION 'civic_land_document: expects a JSON object' USING ERRCODE = '22023';
  END IF;
  INSERT INTO civic.document (source_code, url, sha1, byte_size, fetched_at, media_type, title)
  VALUES (p->>'source', p->>'url', lower(nullif(p->>'sha1', '')), (p->>'byte_size')::bigint,
          (p->>'fetched_at')::timestamptz, p->>'media_type', p->>'title')
  ON CONFLICT ON CONSTRAINT document_url_sha1_key DO UPDATE
    SET title = coalesce(EXCLUDED.title, civic.document.title)
  RETURNING id INTO v_id;
  RETURN v_id;
END
$$;
COMMENT ON FUNCTION public.civic_land_document(jsonb) IS 'Sanctioned writer for civic.document. p = {source, url, sha1?, byte_size?, fetched_at?, media_type?, title?}. Idempotent on (url, sha1); returns the document id. service_role only.';

CREATE FUNCTION public.civic_land_record(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  r jsonb;
  h jsonb;
  a jsonb;
  v_doc uuid;
  v_buyer uuid;
  v_contract uuid;
  v_inserted boolean;
  v_ord int;
  n_new int := 0;
  n_upd int := 0;
  n_hold int := 0;
  n_amt int := 0;
  n_ent_before bigint;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) NOT IN ('object', 'array') THEN
    RAISE EXCEPTION 'civic_land_record: expects a record object or an array of them' USING ERRCODE = '22023';
  END IF;
  SELECT count(*) INTO n_ent_before FROM civic.legal_entity;

  FOR r IN SELECT * FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p) = 'array' THEN p ELSE jsonb_build_array(p) END)
  LOOP
    v_doc := (r->>'document_id')::uuid;
    IF v_doc IS NULL THEN
      RAISE EXCEPTION 'civic_land_record: document_id is required (source %, source_id %)', r->>'source', r->>'source_id' USING ERRCODE = '23502';
    END IF;
    v_buyer := civic.entity_upsert(r->'buyer'->>'id_raw', r->'buyer'->>'name', v_doc);

    INSERT INTO civic.contract AS c (
      source_code, source_id, lot_no, stage, notice_type, feed, source_ref,
      buyer_entity_id, buyer_name, buyer_id_raw, buyer_ref, buyer_ref_from,
      object, lot_title, cpv, nature, contract_form, procedure,
      published_on, notified_on, deadline_at, duration_months, renewals, place, url, document_id)
    VALUES (
      r->>'source', r->>'source_id', coalesce(r->>'lot_no', ''), r->>'stage', r->>'notice_type', r->>'feed', r->>'source_ref',
      v_buyer, r->'buyer'->>'name', r->'buyer'->>'id_raw',
      upper(regexp_replace(nullif(r->>'buyer_ref', ''), '\s', '', 'g')),
      CASE WHEN nullif(r->>'buyer_ref', '') IS NOT NULL THEN r->>'buyer_ref_from' END,
      r->>'object', r->>'lot_title', r->>'cpv', r->>'nature', r->>'contract_form', r->>'procedure',
      (r->>'published_on')::date, (r->>'notified_on')::date, (r->>'deadline_at')::timestamptz,
      (r->>'duration_months')::numeric, (r->>'renewals')::smallint, r->>'place', r->>'url', v_doc)
    ON CONFLICT ON CONSTRAINT contract_source_record_key DO UPDATE SET
      stage = EXCLUDED.stage, notice_type = EXCLUDED.notice_type, feed = EXCLUDED.feed, source_ref = EXCLUDED.source_ref,
      buyer_entity_id = EXCLUDED.buyer_entity_id, buyer_name = EXCLUDED.buyer_name, buyer_id_raw = EXCLUDED.buyer_id_raw,
      buyer_ref = EXCLUDED.buyer_ref, buyer_ref_from = EXCLUDED.buyer_ref_from,
      object = EXCLUDED.object, lot_title = EXCLUDED.lot_title, cpv = EXCLUDED.cpv, nature = EXCLUDED.nature,
      contract_form = EXCLUDED.contract_form, procedure = EXCLUDED.procedure,
      published_on = EXCLUDED.published_on, notified_on = EXCLUDED.notified_on, deadline_at = EXCLUDED.deadline_at,
      duration_months = EXCLUDED.duration_months, renewals = EXCLUDED.renewals, place = EXCLUDED.place,
      url = EXCLUDED.url, document_id = EXCLUDED.document_id, updated_at = now()
    RETURNING c.id, (c.xmax = 0) INTO v_contract, v_inserted;
    IF v_inserted THEN n_new := n_new + 1; ELSE n_upd := n_upd + 1; END IF;

    v_ord := 0;
    FOR h IN SELECT * FROM jsonb_array_elements(coalesce(r->'holders', '[]'::jsonb))
    LOOP
      v_ord := v_ord + 1;
      INSERT INTO civic.holder (contract_id, ordinal, entity_id, name_raw, id_raw, id_scheme, tender_ref)
      VALUES (v_contract, v_ord, civic.entity_upsert(h->>'id_raw', h->>'name', v_doc),
              nullif(btrim(h->>'name'), ''), nullif(btrim(h->>'id_raw'), ''), nullif(h->>'id_scheme', ''),
              coalesce(h->>'tender_ref', ''))
      ON CONFLICT (contract_id, ordinal) DO UPDATE SET
        entity_id = EXCLUDED.entity_id, name_raw = EXCLUDED.name_raw, id_raw = EXCLUDED.id_raw,
        id_scheme = EXCLUDED.id_scheme, tender_ref = EXCLUDED.tender_ref;
      n_hold := n_hold + 1;
    END LOOP;

    FOR a IN SELECT * FROM jsonb_array_elements(coalesce(r->'amounts', '[]'::jsonb))
    LOOP
      INSERT INTO civic.amount (contract_id, kind, amount_eur, basis, period_scope, period_no, seq, tender_ref, as_of, document_id)
      VALUES (v_contract, a->>'kind', (a->>'amount_eur')::numeric, coalesce(a->>'basis', 'unknown'),
              coalesce(a->>'period_scope', 'term'), coalesce((a->>'period_no')::smallint, 0), coalesce((a->>'seq')::smallint, 0),
              coalesce(a->>'tender_ref', ''), (a->>'as_of')::date, coalesce((a->>'document_id')::uuid, v_doc))
      ON CONFLICT ON CONSTRAINT amount_key DO UPDATE SET
        amount_eur = EXCLUDED.amount_eur, basis = EXCLUDED.basis, as_of = EXCLUDED.as_of, document_id = EXCLUDED.document_id;
      n_amt := n_amt + 1;
    END LOOP;
  END LOOP;

  RETURN jsonb_build_object('contracts_inserted', n_new, 'contracts_updated', n_upd, 'holders', n_hold, 'amounts', n_amt,
                            'entities_new', (SELECT count(*) FROM civic.legal_entity) - n_ent_before);
END
$$;
COMMENT ON FUNCTION public.civic_land_record(jsonb) IS 'Sanctioned writer for civic.contract, civic.holder, civic.amount and civic.legal_entity. p = one record or an array: {source, source_id, lot_no, stage, notice_type, feed, source_ref, buyer:{name,id_raw}, buyer_ref, buyer_ref_from, object, lot_title, cpv, nature, contract_form, procedure, published_on, notified_on, deadline_at, duration_months, renewals, place, url, document_id, holders:[{name,id_raw,id_scheme,tender_ref}], amounts:[{kind,amount_eur,basis,period_scope,period_no,seq,tender_ref,as_of}]}. Idempotent: upserts on (source, source_id, lot_no), holder ordinal and the amount key. Returns counts. service_role only.';

CREATE FUNCTION public.civic_land_budget_line(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  r jsonb;
  v_doc uuid;
  v_inserted boolean;
  n_new int := 0;
  n_upd int := 0;
BEGIN
  IF p IS NULL OR jsonb_typeof(p) NOT IN ('object', 'array') THEN
    RAISE EXCEPTION 'civic_land_budget_line: expects a line object or an array of them' USING ERRCODE = '22023';
  END IF;
  FOR r IN SELECT * FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p) = 'array' THEN p ELSE jsonb_build_array(p) END)
  LOOP
    v_doc := (r->>'document_id')::uuid;
    IF v_doc IS NULL THEN
      RAISE EXCEPTION 'civic_land_budget_line: document_id is required (%, %)', r->>'source_id', r->>'line_key' USING ERRCODE = '23502';
    END IF;
    INSERT INTO civic.budget_line AS b (
      source_code, source_id, line_key, sub_kind, period_label, occurrence, period_year,
      buyer_entity_id, buyer_name, amount_eur, basis, status_note, note, url, document_id)
    VALUES (
      r->>'source', r->>'source_id', r->>'line_key', r->>'sub_kind', coalesce(r->>'period_label', ''),
      coalesce((r->>'occurrence')::smallint, 1), (r->>'period_year')::smallint,
      civic.entity_upsert(r->'buyer'->>'id_raw', r->'buyer'->>'name', v_doc), r->'buyer'->>'name',
      (r->>'amount_eur')::numeric, coalesce(r->>'basis', 'unknown'), r->>'status_note', r->>'note', r->>'url', v_doc)
    ON CONFLICT ON CONSTRAINT budget_line_key DO UPDATE SET
      period_year = EXCLUDED.period_year, buyer_entity_id = EXCLUDED.buyer_entity_id, buyer_name = EXCLUDED.buyer_name,
      amount_eur = EXCLUDED.amount_eur, basis = EXCLUDED.basis, status_note = EXCLUDED.status_note, note = EXCLUDED.note,
      url = EXCLUDED.url, document_id = EXCLUDED.document_id, updated_at = now()
    RETURNING (b.xmax = 0) INTO v_inserted;
    IF v_inserted THEN n_new := n_new + 1; ELSE n_upd := n_upd + 1; END IF;
  END LOOP;
  RETURN jsonb_build_object('lines_inserted', n_new, 'lines_updated', n_upd);
END
$$;
COMMENT ON FUNCTION public.civic_land_budget_line(jsonb) IS 'Sanctioned writer for civic.budget_line. p = one line or an array: {source, source_id, line_key, sub_kind, period_label, occurrence, period_year, buyer:{name,id_raw}, amount_eur, basis, status_note, note, url, document_id}. Idempotent on (source, source_id, line_key, sub_kind, period_label, occurrence). service_role only.';

REVOKE ALL ON FUNCTION public.civic_land_document(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.civic_land_document(jsonb) FROM anon, authenticated;
REVOKE ALL ON FUNCTION public.civic_land_record(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.civic_land_record(jsonb) FROM anon, authenticated;
REVOKE ALL ON FUNCTION public.civic_land_budget_line(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.civic_land_budget_line(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.civic_land_document(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.civic_land_record(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.civic_land_budget_line(jsonb) TO service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Views (judgments, each rule stated in its COMMENT)

CREATE VIEW civic.v_contract_amount WITH (security_invoker = true) AS
WITH base AS (
  SELECT contract_id, kind, max(amount_eur) AS amount_eur, count(*) AS n_tenders,
         bool_or(basis = 'HT') AS any_ht, bool_or(basis = 'TTC') AS any_ttc
  FROM civic.amount
  WHERE kind IN ('award', 'ceiling', 'estimate') AND period_scope = 'term' AND seq = 0
  GROUP BY contract_id, kind
), cur AS (
  SELECT DISTINCT ON (contract_id) contract_id, seq, amount_eur
  FROM civic.amount
  WHERE kind = 'amendment_total' AND period_scope = 'term'
  ORDER BY contract_id, seq DESC, amount_eur DESC
)
SELECT b.contract_id,
       b.kind AS base_kind,
       b.amount_eur AS amount_initial_eur,
       coalesce(cur.amount_eur, b.amount_eur) AS amount_current_eur,
       coalesce(cur.seq, 0) AS n_modifications,
       b.n_tenders,
       CASE WHEN b.any_ht AND NOT b.any_ttc THEN 'HT' WHEN b.any_ttc AND NOT b.any_ht THEN 'TTC' ELSE 'unknown' END AS basis
FROM base b
LEFT JOIN cur ON cur.contract_id = b.contract_id;
COMMENT ON VIEW civic.v_contract_amount IS 'Per contract row and base kind (award, ceiling, estimate; whole-term amounts only): amount_initial_eur = the published amount (the largest when a lot lists several tenders, since each tender carries the lot value); amount_current_eur = the amendment_total with the highest modification number, else the initial amount. Per-period amounts (renewable frameworks) are not folded here; read civic.amount.';

CREATE VIEW civic.v_award WITH (security_invoker = true) AS
WITH aw AS (
  SELECT c.id, c.source_code, c.source_id, c.lot_no, c.feed, c.buyer_entity_id, le.siren AS buyer_siren,
         c.buyer_name, c.buyer_ref, c.buyer_ref_from, civic.lot_norm(c.lot_no) AS lot, c.object, c.cpv, c.nature,
         c.contract_form, c.notified_on, c.published_on, c.url,
         a.base_kind, a.amount_initial_eur, a.amount_current_eur, a.n_modifications,
         (SELECT h.entity_id FROM civic.holder h WHERE h.contract_id = c.id ORDER BY h.ordinal LIMIT 1) AS first_holder_entity_id,
         (SELECT count(*) FROM civic.holder h WHERE h.contract_id = c.id) AS n_holders,
         CASE c.source_code WHEN 'decp' THEN 1 WHEN 'boamp' THEN 2 WHEN 'ted' THEN 3 WHEN 'derived_csv' THEN 4 ELSE 5 END AS source_rank,
         CASE c.feed WHEN 'pes_marche_2024' THEN 1 WHEN 'decp_colmo' THEN 2 WHEN 'pes_marche_legacy' THEN 3 ELSE 4 END AS feed_rank
  FROM civic.contract c
  LEFT JOIN civic.legal_entity le ON le.id = c.buyer_entity_id
  LEFT JOIN LATERAL (
    SELECT * FROM civic.v_contract_amount x WHERE x.contract_id = c.id
    ORDER BY CASE x.base_kind WHEN 'award' THEN 1 WHEN 'ceiling' THEN 2 ELSE 3 END LIMIT 1
  ) a ON true
  WHERE c.stage = 'awarded'
), refgroup AS (
  SELECT buyer_siren, buyer_ref, count(DISTINCT lot) FILTER (WHERE lot <> '') AS n_lots
  FROM aw
  WHERE buyer_ref IS NOT NULL AND buyer_siren IS NOT NULL
  GROUP BY buyer_siren, buyer_ref
), keyed AS (
  SELECT aw.*,
         CASE WHEN aw.buyer_ref IS NOT NULL AND aw.buyer_siren IS NOT NULL
              THEN 'ref:' || aw.buyer_siren || ':' || aw.buyer_ref || ':' || CASE WHEN g.n_lots <= 1 THEN '' ELSE aw.lot END
         END AS ref_key
  FROM aw
  LEFT JOIN refgroup g ON g.buyer_siren = aw.buyer_siren AND g.buyer_ref = aw.buyer_ref
), decp_fold AS (
  -- stage 1: DECP records. A ref-keyed record keeps its ref key; a record without buyer_ref joins a ref-keyed DECP record.
  SELECT k.id,
         coalesce(
           k.ref_key,
           (SELECT min(o.ref_key) FROM keyed o
             WHERE o.source_code = 'decp' AND o.ref_key IS NOT NULL AND o.id <> k.id
               AND o.buyer_siren = k.buyer_siren
               AND k.amount_current_eur >= 1000
                 AND least(abs(o.amount_current_eur - k.amount_current_eur), abs(o.amount_initial_eur - k.amount_initial_eur),
                           abs(o.amount_initial_eur - k.amount_current_eur), abs(o.amount_current_eur - k.amount_initial_eur)) <= 1
                 AND (o.first_holder_entity_id = k.first_holder_entity_id
                      OR ((o.first_holder_entity_id IS NULL OR k.first_holder_entity_id IS NULL)
                          AND k.amount_current_eur <> round(k.amount_current_eur, -3)))
                 AND (o.notified_on IS NULL OR k.notified_on IS NULL OR abs(o.notified_on - k.notified_on) <= 365)),
           'rec:' || k.source_code || ':' || k.source_id || ':' || k.lot_no) AS fold_key
  FROM keyed k
  WHERE k.source_code = 'decp'
), anchors AS (
  SELECT k.*, d.fold_key AS anchor_key
  FROM keyed k
  JOIN decp_fold d ON d.id = k.id
  WHERE k.buyer_siren IS NOT NULL
), folded AS (
  -- stage 2: other sources. A ref key that some DECP record carries wins; otherwise the record joins a DECP fold by amount.
  SELECT k.*,
         CASE
           WHEN k.source_code = 'decp' THEN (SELECT d.fold_key FROM decp_fold d WHERE d.id = k.id)
           WHEN k.ref_key IS NOT NULL AND EXISTS (SELECT 1 FROM decp_fold d WHERE d.fold_key = k.ref_key) THEN k.ref_key
           ELSE coalesce(
             (SELECT min(o.anchor_key) FROM anchors o
               WHERE (o.buyer_siren = k.buyer_siren OR k.buyer_siren IS NULL)
                 AND k.amount_current_eur >= 1000
                 AND least(abs(o.amount_current_eur - k.amount_current_eur), abs(o.amount_initial_eur - k.amount_initial_eur),
                           abs(o.amount_initial_eur - k.amount_current_eur), abs(o.amount_current_eur - k.amount_initial_eur)) <= 1
                 AND (o.first_holder_entity_id = k.first_holder_entity_id
                      OR ((o.first_holder_entity_id IS NULL OR k.first_holder_entity_id IS NULL)
                          AND k.amount_current_eur <> round(k.amount_current_eur, -3)))
                 AND (o.notified_on IS NULL OR k.notified_on IS NULL OR abs(o.notified_on - k.notified_on) <= 365)),
             k.ref_key,
             'rec:' || k.source_code || ':' || k.source_id || ':' || k.lot_no)
         END AS fold_key
  FROM keyed k
), ranked AS (
  SELECT f.*,
         row_number() OVER (PARTITION BY f.fold_key
                            ORDER BY (f.amount_current_eur IS NULL), f.source_rank, f.feed_rank, f.n_modifications DESC NULLS LAST,
                                     f.notified_on DESC NULLS LAST, f.id) AS rn,
         count(*) OVER (PARTITION BY f.fold_key) AS n_records,
         array_agg(f.source_code || ':' || f.source_id || CASE WHEN f.lot_no <> '' THEN '#' || f.lot_no ELSE '' END)
           OVER (PARTITION BY f.fold_key) AS member_records,
         min(f.notified_on) OVER (PARTITION BY f.fold_key) AS first_notified_on
  FROM folded f
), reps AS (
  SELECT r.*, count(*) OVER (PARTITION BY r.buyer_siren, r.buyer_ref, r.amount_current_eur) AS n_same_amount_in_ref
  FROM ranked r
  WHERE r.rn = 1
)
SELECT fold_key,
       id AS contract_id,
       source_code, source_id, lot_no, feed,
       n_records, member_records,
       buyer_entity_id, buyer_siren, buyer_name, buyer_ref, buyer_ref_from, lot,
       object, cpv, nature, contract_form,
       CASE WHEN (cpv LIKE '71%' AND cpv NOT LIKE '717%')
                 OR coalesce(object, '') ~* '(ma[iî]trise d.?(oe|œ|¿œ)uvre|contr[oô]le technique|coordination sps|\mSPS\M|\mOPC\M)' THEN 'engineering'
            WHEN cpv LIKE '45%' OR nature ~* '(travaux|works)' THEN 'works'
            ELSE 'other' END AS category,
       coalesce(first_notified_on, notified_on, published_on) AS notified_on,
       base_kind AS amount_kind,
       amount_initial_eur, amount_current_eur, n_modifications,
       (base_kind = 'award'
        AND coalesce(contract_form, '') !~* 'subs[eé]quent'
        AND ((coalesce(contract_form, '') ~* 'accord' OR coalesce(object, '') ~* '(accord[- ]cadre|bons? de commande)')
             OR (buyer_ref IS NOT NULL AND n_same_amount_in_ref > 1 AND amount_current_eur >= 100000)
             OR (amount_current_eur >= 500000 AND amount_current_eur % 100000 = 0
                 AND coalesce(object, '') ~* '(entretien|divers|ponctuel|marquage|maintenance)'))) AS ceiling_suspect,
       n_holders,
       url
FROM reps;
COMMENT ON VIEW civic.v_award IS 'Awarded contracts folded across sources. Fold rule: (1) records of one buyer SIREN with the same buyer_ref and normalised lot are one contract; when a buyer_ref has at most one distinct lot across all records its lot is ignored (a single-lot consultation published as LOT-0001 in one source and without lot in another). A ref key is kept as the fold when it holds a DECP record, or when nothing below matches. (2) Otherwise a record (non-DECP, or a DECP record without buyer_ref) joins a DECP record of the same buyer (or of any buyer when the record published no buyer identifier, as older BOAMP notices did not) whose initial or current amount is within 1 EUR of its own (amount >= 1000), notified within 365 days when both dates are known, and whose first holder has the same SIREN, or one side has no holder SIREN and the amount is not a round thousand; a DECP record without buyer_ref only joins a ref-keyed DECP record; the smallest matching DECP key wins. This catches the buyer''s two reference schemes (2021/DST/SO/44 in BOAMP, 22MF12 in DECP). (3) Any other record stands alone. Representative record: one with an amount first, then source decp > boamp > ted > derived_csv > other, then DECP feed pes_marche_2024 > decp_colmo > pes_marche_legacy > other, then most modifications, then latest notification. amount_kind is the representative''s base kind (award / ceiling / estimate) as published; amounts of different kinds are never added. category (label, judgment): engineering = CPV 71 except 717, or an object naming maîtrise d''oeuvre / contrôle technique / SPS / OPC; works = CPV 45 or a works nature; other. ceiling_suspect (judgment, never applied to amount_kind): an award, not a marché subséquent, whose amount may be a framework maximum: its form or object names an accord-cadre or bons de commande; or the same amount (>= 100k) sits on several lots of one buyer_ref; or it is a round 100k multiple of at least 500k for entretien / divers / ponctuel / marquage / maintenance work. notified_on = earliest notification among members.';

CREATE VIEW civic.v_entity_wins WITH (security_invoker = true) AS
WITH holders AS (
  SELECT v.fold_key, v.amount_kind, v.amount_current_eur, v.ceiling_suspect, h.ordinal, h.entity_id, h.name_raw, h.id_raw,
         count(*) OVER (PARTITION BY v.fold_key) AS n_holders
  FROM civic.v_award v
  JOIN civic.holder h ON h.contract_id = v.contract_id
)
SELECT coalesce('siren:' || le.siren, 'name:' || lower(btrim(h.name_raw)), 'id:' || h.id_raw) AS holder_key,
       le.id AS entity_id,
       le.siren,
       coalesce(le.name, min(h.name_raw)) AS name,
       le.organization_id,
       count(DISTINCT h.fold_key) FILTER (WHERE h.amount_kind = 'award') AS n_awards,
       sum(h.amount_current_eur) FILTER (WHERE h.amount_kind = 'award') AS award_eur_full,
       round(sum(h.amount_current_eur / h.n_holders) FILTER (WHERE h.amount_kind = 'award'), 2) AS award_eur_equal_split,
       round(sum(h.amount_current_eur / h.n_holders) FILTER (WHERE h.amount_kind = 'award' AND NOT h.ceiling_suspect), 2) AS award_eur_equal_split_firm,
       count(DISTINCT h.fold_key) FILTER (WHERE h.amount_kind = 'ceiling') AS n_ceilings,
       sum(h.amount_current_eur) FILTER (WHERE h.amount_kind = 'ceiling') AS ceiling_eur_full,
       round(sum(h.amount_current_eur / h.n_holders) FILTER (WHERE h.amount_kind = 'ceiling'), 2) AS ceiling_eur_equal_split,
       count(DISTINCT h.fold_key) FILTER (WHERE h.amount_current_eur IS NULL) AS n_without_amount
FROM holders h
LEFT JOIN civic.legal_entity le ON le.id = h.entity_id
GROUP BY 1, 2, 3, le.name, 5;
COMMENT ON VIEW civic.v_entity_wins IS 'Wins per holder over civic.v_award (one row per folded contract), using the holders of the representative record. Holder identity: SIREN when published, else the lower-cased raw name string (a groupement string is one holder). award_eur_full credits every co-holder with the whole current amount; award_eur_equal_split divides it equally among the record''s holders, because shares between co-holders are not published; award_eur_equal_split_firm leaves out awards flagged ceiling_suspect in civic.v_award. Ceilings (framework maxima) are reported apart and never added to awards.';

CREATE VIEW civic.v_open_notices WITH (security_invoker = true) AS
SELECT c.id AS contract_id, c.source_code, c.source_id, c.lot_no, c.lot_title, c.buyer_entity_id, le.siren AS buyer_siren,
       c.buyer_name, c.buyer_ref, c.object, c.cpv, c.nature, c.contract_form, c.procedure,
       c.published_on, c.deadline_at, c.duration_months, c.renewals, c.url,
       (SELECT jsonb_agg(jsonb_build_object('kind', a.kind, 'amount_eur', a.amount_eur, 'basis', a.basis,
                                            'period_scope', a.period_scope, 'period_no', a.period_no)
                         ORDER BY a.kind, a.period_scope, a.period_no)
          FROM civic.amount a WHERE a.contract_id = c.id) AS amounts
FROM civic.contract c
LEFT JOIN civic.legal_entity le ON le.id = c.buyer_entity_id
WHERE c.stage = 'notice' AND c.deadline_at > now();
COMMENT ON VIEW civic.v_open_notices IS 'Notice lots whose offer deadline is still ahead (deadline_at > now()), with every published amount (estimates and ceilings, per term or per period) as a list; amounts of different kinds or periods are not added.';

-- View column comments: a column named as in civic.contract / civic.amount / civic.legal_entity carries that comment;
-- the derived columns are described here.
DO $$
DECLARE
  r record;
  v_text text;
  derived constant jsonb := jsonb_build_object(
    'v_contract_amount.contract_id', 'The contract row.',
    'v_contract_amount.base_kind', 'award, ceiling or estimate: the kind of the whole-term base amount.',
    'v_contract_amount.amount_initial_eur', 'Base amount as published (largest across tenders of one lot).',
    'v_contract_amount.amount_current_eur', 'amendment_total with the highest modification number, else the base amount.',
    'v_contract_amount.n_modifications', 'Highest modification number with a published total (0 when none).',
    'v_contract_amount.n_tenders', 'Number of tender rows behind the base amount.',
    'v_contract_amount.basis', 'HT or TTC when every row agrees, else unknown.',
    'v_award.fold_key', 'Identity of the folded contract: ref:<buyer SIREN>:<buyer_ref>:<lot> or rec:<source>:<source_id>:<lot_no> (see the view comment for the rule).',
    'v_award.contract_id', 'The representative contract row.',
    'v_award.n_records', 'Number of source records folded into this contract.',
    'v_award.member_records', 'The folded records as source:source_id#lot_no.',
    'v_award.buyer_siren', 'Buyer SIREN of the representative record.',
    'v_award.lot', 'Normalised lot (civic.lot_norm).',
    'v_award.category', 'Label (judgment): engineering, works or other; rule in the view comment.',
    'v_award.notified_on', 'Earliest notification date among the folded records (else the representative''s publication date).',
    'v_award.amount_kind', 'Base kind of the representative amount: award, ceiling or estimate. Never add rows of different kinds.',
    'v_award.amount_initial_eur', 'Representative record''s published base amount.',
    'v_award.amount_current_eur', 'Representative record''s amount after its last published modification.',
    'v_award.n_modifications', 'Representative record''s highest published modification number.',
    'v_award.ceiling_suspect', 'Judgment flag: this award may be a framework maximum (rule in the view comment). amount_kind is not changed.',
    'v_award.n_holders', 'Number of holder rows on the representative record.',
    'v_entity_wins.holder_key', 'siren:<SIREN> when a SIREN was published, else name:<lower-cased raw name> or id:<raw id>.',
    'v_entity_wins.entity_id', 'civic.legal_entity id when the holder has a SIREN.',
    'v_entity_wins.name', 'Entity name (first seen) or the raw name string.',
    'v_entity_wins.n_awards', 'Folded contracts with amount_kind award the holder appears on.',
    'v_entity_wins.award_eur_full', 'Sum of current award amounts, each co-holder credited with the whole amount.',
    'v_entity_wins.award_eur_equal_split', 'Sum of current award amounts divided equally among each contract''s holders.',
    'v_entity_wins.award_eur_equal_split_firm', 'award_eur_equal_split without awards flagged ceiling_suspect.',
    'v_entity_wins.n_ceilings', 'Folded contracts with amount_kind ceiling the holder appears on.',
    'v_entity_wins.ceiling_eur_full', 'Sum of framework maxima, each co-holder credited with the whole amount (capacity, not money won).',
    'v_entity_wins.ceiling_eur_equal_split', 'Sum of framework maxima divided equally among co-holders.',
    'v_entity_wins.n_without_amount', 'Folded contracts the holder appears on that carry no amount.',
    'v_open_notices.contract_id', 'The notice lot row.',
    'v_open_notices.buyer_siren', 'Buyer SIREN when the notice published the buyer''s identifier.',
    'v_open_notices.amounts', 'Every amount published for the lot: [{kind, amount_eur, basis, period_scope, period_no}]; not added together.');
BEGIN
  FOR r IN
    SELECT c.relname AS view_name, a.attname AS col
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
    WHERE n.nspname = 'civic' AND c.relkind = 'v'
  LOOP
    v_text := derived ->> (r.view_name || '.' || r.col);
    IF v_text IS NULL THEN
      SELECT col_description(t.oid, a.attnum) INTO v_text
      FROM pg_class t JOIN pg_namespace tn ON tn.oid = t.relnamespace
      JOIN pg_attribute a ON a.attrelid = t.oid AND a.attname = r.col
      WHERE tn.nspname = 'civic' AND t.relname IN ('contract', 'amount', 'legal_entity')
        AND col_description(t.oid, a.attnum) IS NOT NULL
      ORDER BY array_position(ARRAY['contract', 'amount', 'legal_entity'], t.relname::text)
      LIMIT 1;
    END IF;
    IF v_text IS NULL THEN
      RAISE EXCEPTION 'civic view column %.% has no comment', r.view_name, r.col;
    END IF;
    EXECUTE format('COMMENT ON COLUMN civic.%I.%I IS %L', r.view_name, r.col, v_text);
  END LOOP;
END
$$;

GRANT SELECT ON ALL TABLES IN SCHEMA civic TO service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;
