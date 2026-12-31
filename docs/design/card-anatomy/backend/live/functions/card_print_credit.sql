-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_print_credit(p_design_key text, p_frame_key text, p_vehicle_id uuid, p_copy_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(design_key text, frame_key text, issuer_mark text, rights_holder text, publication_year integer, design_source_url text, rights_url text, copy_id uuid, edition_code text, edition_name text, first_edition boolean, run_code text, serial_no integer, run_size integer, issued_on date, issue_source_url text, set_code text, edition_source_url text, run_source_url text, artwork_sha256 text, artwork_url text)
 LANGUAGE sql
 STABLE
BEGIN ATOMIC
 SELECT d.design_key,
     d.frame_key,
     d.issuer_mark,
     d.rights_holder,
     d.publication_year,
     d.design_source_url,
     d.rights_url,
     c.id,
     c.edition_code,
     c.edition_name,
     c.first_edition,
     c.run_code,
     c.serial_no,
     c.run_size,
     c.issued_on,
     c.issue_source_url,
     c.set_code,
     c.edition_source_url,
     c.run_source_url,
     c.artwork_sha256,
     c.artwork_url
    FROM (card_design_imprints d
      LEFT JOIN LATERAL ( SELECT i.id,
             e.edition_code,
             e.edition_name,
             e.first_edition,
             r.run_code,
             i.serial_no,
             r.run_size,
             i.issued_on,
             i.issue_source_url,
             e.set_code,
             e.edition_source_url,
             r.run_source_url,
             r.artwork_sha256,
             r.artwork_url
            FROM (((private.card_print_copies i
              JOIN private.card_print_runs r ON ((r.id = i.run_id)))
              JOIN private.card_print_editions e ON ((e.id = r.edition_id)))
              JOIN vehicles v ON ((v.id = r.vehicle_id)))
           WHERE ((i.id = card_print_credit.p_copy_id) AND (r.vehicle_id = card_print_credit.p_vehicle_id) AND ((e.design_key = d.design_key) AND (e.frame_key = d.frame_key)) AND (i.withdrawn_at IS NULL) AND (r.withdrawn_at IS NULL) AND (e.withdrawn_at IS NULL) AND (GREATEST(i.issued_on, r.printed_on, e.released_on) <= CURRENT_DATE) AND (v.is_public IS TRUE) AND (v.deleted_at IS NULL) AND (v.merged_into_vehicle_id IS NULL) AND (v.listing_kind IS DISTINCT FROM 'non_vehicle_item'::text))) c ON (true))
   WHERE ((d.design_key = card_print_credit.p_design_key) AND (d.frame_key = card_print_credit.p_frame_key));
END
