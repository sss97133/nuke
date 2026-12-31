-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_mg_tb_ford_crestline -f supabase/sql/test_mg_tb_ford_crestline_rows.sql
-- Proves 20261231007200_mg_tb_ford_crestline_rows.sql on production's own MG and Ford rows, normalizer and guards (read 2026-12-31): each advert text
-- that changes gets its name and series, the cars beside them keep theirs, a retired name cannot return to a Galaxie row, a second run
-- changes nothing, the revert restores every row.
\set ON_ERROR_STOP on
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.canonical_models') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
CREATE TABLE public.canonical_models (id uuid default gen_random_uuid(), make text, canonical_model text, canonical_series text, year_start integer, year_end integer, body_styles text[], aliases text[], generation text, notes text, created_at timestamp with time zone, platform text, generation_from integer, generation_to integer, generation_wording text, generation_wording_to integer, generation_source text, name_from integer, name_source text, yields_to text, PRIMARY KEY (id), CHECK ((name_from IS NULL) = (name_source IS NULL)));
CREATE TABLE public.canonical_generic_words (word text PRIMARY KEY, basis text);
CREATE TABLE public.canonical_model_alias_retirements (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  model_id uuid NOT NULL REFERENCES public.canonical_models(id) ON DELETE CASCADE, alias text NOT NULL,
  word text NOT NULL CHECK (word = lower(btrim(word))), basis text NOT NULL CHECK (length(btrim(basis)) >= 12),
  retired_at timestamptz NOT NULL DEFAULT now(), retired_by text NOT NULL CHECK (retired_by ~ '^(agent|job):'),
  restored_at timestamptz, restored_by text CHECK (restored_by ~ '^(agent|job):'), restore_basis text,
  CHECK ((restored_at IS NULL) = (restored_by IS NULL) AND (restored_at IS NULL) = (restore_basis IS NULL)));
CREATE UNIQUE INDEX ON public.canonical_model_alias_retirements (model_id, lower(btrim(alias))) WHERE restored_at IS NULL;
INSERT INTO public.canonical_models (id, make, canonical_model, canonical_series, year_start, year_end, generation, generation_from, generation_to, generation_wording, generation_wording_to, name_from, name_source, yields_to, aliases) VALUES
  ('762c46b3-f9aa-49ad-ac88-234f519376a4', 'Ford', '1500 Foldaway', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"1500 foldaway"}'),
  ('dd38ba70-b05c-4428-bfff-9ffebb335fe9', 'Ford', '''34', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"''34"}'),
  ('00000000-0000-4000-f000-000000000747', 'Ford', '8N Tractor', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"8n","9n","2n","naa","golden jubilee","860 tractor","600 tractor","800 tractor","2000 tractor","3000 tractor","4000 tractor","5000 tractor","fordson","8n tractor"}'),
  ('470d81e1-ce61-4665-941a-2480c29e31f9', 'Ford', 'A8513', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"a8513"}'),
  ('7bbc89f4-3ba1-4e19-983f-311a8c490c5b', 'Ford', 'A9513', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"a9513"}'),
  ('247fbab6-9109-41ba-b9f2-522c8b08e88f', 'Ford', 'A9522', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"a9522"}'),
  ('283b08de-ac61-42dd-8394-f16da5db3071', 'Ford', 'Aerostar', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"aerostar"}'),
  ('f335de09-81f3-4ea6-b748-732619a95572', 'Ford', 'Affordable Aluminum', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"affordable aluminum"}'),
  ('d2387920-62a2-48f1-8d19-6da58e390f30', 'Ford', 'Affordable Trailers', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"affordable trailers"}'),
  ('87770106-9f0b-4028-9740-e38fb4f18534', 'Ford', 'Aspire', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"aspire"}'),
  ('2e3d81e3-e63e-498a-b0be-a4613e88bc38', 'Ford', 'AT8513', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"at8513"}'),
  ('a2ad07c1-c012-4e6e-a4c7-e33b63fdc82e', 'Ford', 'AT9513', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"at9513"}'),
  ('f8d86a13-8fcb-40eb-9df9-02062b6553b7', 'Ford', 'AT9522', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"at9522"}'),
  ('c7eeec38-5484-4817-ba62-0cd4c4c0460a', 'Ford', 'B600', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b600"}'),
  ('cd95adce-397a-48d1-8265-4c4f5d9ea8f4', 'Ford', 'B6000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b6000"}'),
  ('8af16dfa-be9f-4abe-9e17-07048e55460a', 'Ford', 'B700', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b700"}'),
  ('4d8835d1-f74c-4f8e-9d92-60e5e10d21e8', 'Ford', 'B7000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b7000"}'),
  ('25330b03-5b6c-4007-8ab6-c96fd04bfacb', 'Ford', 'B-750', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b-750"}'),
  ('d6fa0b6f-bff2-4346-a1d2-8c232452472e', 'Ford', 'B800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b800"}'),
  ('4c32e2ed-be68-46dc-9fb4-6ae208d5e5dd', 'Ford', 'Bradford #1', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"bradford #1"}'),
  ('69a48efe-0871-412c-8e17-c3015294e6fa', 'Ford', 'Bradford Built', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"bradford built"}'),
  ('c9b563cf-e1c9-4cbf-8bf2-4a14df4d4c01', 'Ford', 'Bronco', 'Bronco', 1966, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"bronco","bronco xlt","bronco custom suv","bronco custom","bronco eddie bauer","bronco 4x4","bronco xlt 4x4","bronco ranger xlt","bronco 5.0"}'),
  ('506da14c-eb08-456a-b9bf-d892d183fae8', 'Ford', 'Bronco II', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"bronco ii"}'),
  ('b4309327-0c33-415c-8e2d-28a5f034bfce', 'Ford', 'Bronco Sport', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"bronco sport"}'),
  ('e413cdfe-a82d-41d3-8288-606b2c2e08a1', 'Ford', 'C600', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"c600"}'),
  ('506fb0dc-0039-4e95-a1e2-59775b7dcdf6', 'Ford', 'C700', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"c700"}'),
  ('19bb88b1-fb69-445d-9e93-98f3c5935b57', 'Ford', 'C7000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"c7000"}'),
  ('7c09fc63-de37-492b-ad6a-e2b6bdca7e9b', 'Ford', 'C800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"c800"}'),
  ('e12755f3-3a1a-4a66-b121-cc1d951438fd', 'Ford', 'C8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"c8000"}'),
  ('201ad232-bf47-460a-9f27-53d9a80448d0', 'Ford', 'CF6000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cf6000"}'),
  ('b91a1888-f56d-4fcc-990d-02682d4d8caf', 'Ford', 'CF7000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cf7000"}'),
  ('b26e82cb-e76c-4aba-b44c-c982419f521a', 'Ford', 'CF8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cf8000"}'),
  ('6e339b1a-bceb-4b1a-b0fe-69b15bc3bef7', 'Ford', 'CFT8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cft8000"}'),
  ('2cf3c440-af02-4942-b8bc-4aea0b45155d', 'Ford', 'CL9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cl9000"}'),
  ('c557223a-89a3-4843-a18a-33dddf64357d', 'Ford', 'Classic Sedan', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"classic sedan"}'),
  ('ab6a8192-3d9e-46d7-b349-e2b4426c818e', 'Ford', 'CLT9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"clt9000"}'),
  ('e2c28a3f-a49a-4c96-a22c-8eb39cdd5c9e', 'Ford', 'C-Max', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"c-max"}'),
  ('8565977d-4065-486b-8dd4-e77f65b64c19', 'Ford', 'Commercial Chassis', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"commercial chassis"}'),
  ('a3e5edd2-a932-412e-a53c-e0a3d616b586', 'Ford', 'Contour', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"contour"}'),
  ('979ba871-c93a-41e7-b1d8-f547503b3bfd', 'Ford', 'Cordova Sedan', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cordova sedan"}'),
  ('c5839870-f6ee-4cd6-9587-9ad2fa3fd734', 'Ford', 'Coupe', NULL, 1908, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"3 window","3-window","3 window coupe","3-window coupe","3 window custom coupe","3-window custom coupe","5 window","5-window","5 window coupe","5-window coupe","5 window custom coupe","5-window custom coupe","coupe"}'),
  ('c0bf7310-13af-4f4d-a756-42983d3c158c', 'Ford', 'Courier', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"courier"}'),
  ('753fd79e-73b0-40db-b723-ca4f47045d17', 'Ford', 'CRANFORD RADIATOR INC.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cranford radiator inc."}'),
  ('014a58c4-cb8f-4778-9108-50a16a72ab2d', 'Ford', 'Crown Victoria', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"crown victoria"}'),
  ('59618e19-66bb-47d8-9212-92eabd0cd537', 'Ford', 'CT800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ct800"}'),
  ('3b6d4794-d6d7-4507-b769-90f18bb3103e', 'Ford', 'CT8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ct8000"}'),
  ('2fb1b341-4d56-4064-b24b-171b86ecca89', 'Ford', 'Custom', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"300","anglia","coe","crestliner","custom","custom 300","custom 500","customline","dearborn deuce","gpw","model 40","parklane","pinto","ranch","standard","xl"}'),
  ('6e7b3250-2fc9-4a76-9ab5-e2161d1729dd', 'Ford', 'Deluxe', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"1 2 ton","business","Cabriolet","convertible sedan","deluxe","deluxe convertible","deluxe coupe","deluxe sedan","deluxe tudor","flatbed truck","hot rod","jeep","Model 18","Model 48","model 68","model 76","sedan delivery","super deluxe","tow truck"}'),
  ('14d6214f-1903-48cb-8e77-67ebdc435775', 'Ford', 'E-100', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"e-100"}'),
  ('b06cf80c-d08e-4b44-a190-174d373cf130', 'Ford', 'E-150', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"e-150","e150","e 150","econoline 150","ecoline 150"}'),
  ('608fe28b-05f5-49a4-baef-3f5dcc755136', 'Ford', 'E-250', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"e-250","e250","e 250","econoline 250","ecoline 250"}'),
  ('0599e6d3-e5f1-44af-ae3b-71cbcbd1f1f1', 'Ford', 'E-350', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"e-350","e350","e 350","econoline 350","ecoline 350"}'),
  ('cda1c4b5-abfb-406e-8a4f-7a4b71d0df49', 'Ford', 'E-450', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"e-450","e 450","e450"}'),
  ('6259d703-d4b4-40f2-a5f6-22f44f9d3500', 'Ford', 'E-550', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"e-550"}'),
  ('26e8afc1-e40a-467b-984b-9a2532c99759', 'Ford', 'Eagle Ford Tanks & Trailers LLC', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"eagle ford tanks & trailers llc"}'),
  ('00000000-0000-4000-f000-000000000027', 'Ford', 'Econoline', NULL, 1961, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"econoline","e100","e150","e250","e350","club wagon"}'),
  ('efc72227-1b52-42b5-87d5-5d921b9c504b', 'Ford', 'Ecosport', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ecosport"}'),
  ('78cf2a9e-2c7f-4c3e-8bb8-b768912cf870', 'Ford', 'Edge', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"edge"}'),
  ('d9af0ba8-47f5-4d90-8438-6e4a5bfab105', 'Ford', 'Escape', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"escape"}'),
  ('64cf2da8-418f-4157-89d5-180543c75c6f', 'Ford', 'Escort', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"capri rs 2600","capri rs2600","cosworth 95i","escort","lotus cortina","sierra rs500","sierra rs cosworth"}'),
  ('fed9cdfe-96fb-4d4e-8bb3-e28818755c13', 'Ford', 'Excursion', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"excursion"}'),
  ('34f6135b-4f0f-4bbf-b7c3-fb4e6140bfd1', 'Ford', 'Expedition', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"expedition"}'),
  ('c3fef658-0231-4e8c-8e9d-1525926f5848', 'Ford', 'Expedition EL', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"expedition el"}'),
  ('d8b46fa8-e4f2-43ec-89a5-5ce78a69c762', 'Ford', 'Expedition MAX', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"expedition max"}'),
  ('57fd771c-a5d1-47b7-8424-21fa4655ec64', 'Ford', 'Explorer', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"explorer"}'),
  ('98c36bd0-a757-4950-a656-9017de0a8d7d', 'Ford', 'Explorer Sport', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"explorer sport"}'),
  ('86d24537-f3e3-44d6-bc2d-c1843a92afc5', 'Ford', 'Explorer Sport Trac', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"explorer sport trac"}'),
  ('27ec0503-79d2-4fa7-b8f5-083fba3e5549', 'Ford', 'F-1', 'F-Series', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f1","f-1","f 1","f1 pickup","f-1 pickup","f-1 panel"}'),
  ('0e4039f0-f22c-4d48-8e23-534ba1a120cb', 'Ford', 'F-100', 'F-Series', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f100","f-100","f 100","f100 pickup","f-100 pickup","f 100 pickup","f-100 custom pickup","f 100 custom pickup","f100 custom","f-100 custom","f100 stepside","f-100 ranger","f100 ranger","custom f 100","custom f-100","custom f100","f 100 4×4","f-100 4×4","f100 4×4","f 100 4wd","f-100 4wd","f100 4wd","f 100 4x4","f-100 4x4","f100 4x4","f 100 big","f-100 big","f100 big","f 100 camper","f-100 camper","f100 camper","f 100 crew","f-100 crew","f100 crew","f 100 custom","f 100 · custom","f-100 · custom","f100 · custom","f 100 dually","f-100 dually","f100 dually","f 100 explorer","f-100 explorer","f100 explorer","f 100 flareside","f-100 flareside","f100 flareside","f 100 flatbed","f-100 flatbed","f100 flatbed","f 100 f-series super duty","f-100 f-series super duty","f100 f-series super duty","f 100 f super duty","f-100 f super duty","f100 f super duty","f 100 fx2","f-100 fx2","f100 fx2","f 100 · fx2","f-100 · fx2","f100 · fx2","f 100 fx4","f-100 fx4","f100 fx4","f 100 · fx4","f-100 · fx4","f100 · fx4","f 100 harley","f-100 harley","f100 harley","f 100 hd","f-100 hd","f100 hd","f 100 highboy","f-100 highboy","f100 highboy","f 100 king","f-100 king","f100 king","f 100 · king","f-100 · king","f100 · king","f 100 lariat","f-100 lariat","f100 lariat","f 100 · lariat","f-100 · lariat","f100 · lariat","f 100 lariat super duty","f-100 lariat super duty","f100 lariat super duty","f 100 limited","f-100 limited","f100 limited","f 100 platinum","f-100 platinum","f100 platinum","f 100 · platinum","f-100 · platinum","f100 · platinum","f 100 ranger","f 100 regular","f-100 regular","f100 regular","f 100 sd","f-100 sd","f100 sd","f 100 shelby","f-100 shelby","f100 shelby","f 100 shelby super snake","f-100 shelby super snake","f100 shelby super snake","f 100 short bed","f-100 short bed","f100 short bed","f 100 sport custom","f-100 sport custom","f100 sport custom","f 100 standard","f-100 standard","f100 standard","f 100 stepside","f-100 stepside","f 100 stx","f-100 stx","f100 stx","f 100 styleside","f-100 styleside","f100 styleside","f 100 super","f-100 super","f100 super","f 100 super cab","f 100 supercab","f-100 super cab","f-100 supercab","f100 super cab","f100 supercab","f 100 supercrew","f-100 supercrew","f100 supercrew","f 100 super duty","f 100 superduty","f-100 super duty","f-100 superduty","f100 super duty","f100 superduty","f 100 super snake","f-100 super snake","f100 super snake","f 100 svt","f-100 svt","f100 svt","f 100 xl","f-100 xl","f100 xl","f 100 · xl","f-100 · xl","f100 · xl","f 100 xl explorer","f-100 xl explorer","f100 xl explorer","f 100 xl super duty","f-100 xl super duty","f100 xl super duty","f 100 xlt","f-100 xlt","f100 xlt","f 100 · xlt","f-100 · xlt","f100 · xlt","f 100 xlt super duty","f-100 xlt super duty","f100 xlt super duty","highboy f 100","highboy f-100","highboy f100","pickup f 100","pickup f-100","pickup f100","ranger f 100","ranger f-100","ranger f100","shelby f 100","shelby f-100","shelby f100","super duty f 100","super duty f-100","super duty f100"}'),
  ('a35a7db1-d3ba-4517-8d72-e0bd2fefe3fe', 'Ford', 'F-100', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f100","f-100","f 100","f100 pickup"}'),
  ('8e5762d2-f4b6-475c-a97f-12185f4688e9', 'Ford', 'F-150', 'F-Series', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f 150","f-150","f150","f150 king ranch","f-150 lariat","f150 lariat","f-150 lightning","f150 lightning","f-150 pickup","f150 pickup","f-150 raptor","f150 raptor","f-150 xlt","f150 xlt","hennessey venom 775","raptor","raptor r","svt lightning","custom f 150","custom f-150","custom f150","f 150 4×4","f-150 4×4","f150 4×4","f 150 4wd","f-150 4wd","f150 4wd","f 150 4x4","f-150 4x4","f150 4x4","f 150 big","f-150 big","f150 big","f 150 camper","f-150 camper","f150 camper","f 150 crew","f-150 crew","f150 crew","f 150 custom","f-150 custom","f150 custom","f 150 · custom","f-150 · custom","f150 · custom","f 150 dually","f-150 dually","f150 dually","f 150 explorer","f-150 explorer","f150 explorer","f 150 flareside","f-150 flareside","f150 flareside","f 150 flatbed","f-150 flatbed","f150 flatbed","f 150 f-series super duty","f-150 f-series super duty","f150 f-series super duty","f 150 f super duty","f-150 f super duty","f150 f super duty","f 150 fx2","f-150 fx2","f150 fx2","f 150 · fx2","f-150 · fx2","f150 · fx2","f 150 fx4","f-150 fx4","f150 fx4","f 150 · fx4","f-150 · fx4","f150 · fx4","f 150 harley","f-150 harley","f150 harley","f 150 hd","f-150 hd","f150 hd","f 150 highboy","f-150 highboy","f150 highboy","f 150 king","f-150 king","f150 king","f 150 · king","f-150 · king","f150 · king","f 150 lariat","f 150 · lariat","f-150 · lariat","f150 · lariat","f 150 lariat super duty","f-150 lariat super duty","f150 lariat super duty","f 150 limited","f-150 limited","f150 limited","f 150 pickup","f 150 platinum","f-150 platinum","f150 platinum","f 150 · platinum","f-150 · platinum","f150 · platinum","f 150 ranger","f-150 ranger","f150 ranger","f 150 regular","f-150 regular","f150 regular","f 150 sd","f-150 sd","f150 sd","f 150 shelby","f-150 shelby","f150 shelby","f 150 shelby super snake","f-150 shelby super snake","f150 shelby super snake","f 150 short bed","f-150 short bed","f150 short bed","f 150 sport custom","f-150 sport custom","f150 sport custom","f 150 standard","f-150 standard","f150 standard","f 150 stepside","f-150 stepside","f150 stepside","f 150 stx","f-150 stx","f150 stx","f 150 styleside","f-150 styleside","f150 styleside","f 150 super","f-150 super","f150 super","f 150 super cab","f 150 supercab","f-150 super cab","f-150 supercab","f150 super cab","f150 supercab","f 150 supercrew","f-150 supercrew","f150 supercrew","f 150 super duty","f 150 superduty","f-150 super duty","f-150 superduty","f150 super duty","f150 superduty","f 150 super snake","f-150 super snake","f150 super snake","f 150 svt","f-150 svt","f150 svt","f 150 xl","f-150 xl","f150 xl","f 150 · xl","f-150 · xl","f150 · xl","f 150 xl explorer","f-150 xl explorer","f150 xl explorer","f 150 xl super duty","f-150 xl super duty","f150 xl super duty","f 150 xlt","f 150 · xlt","f-150 · xlt","f150 · xlt","f 150 xlt super duty","f-150 xlt super duty","f150 xlt super duty","highboy f 150","highboy f-150","highboy f150","pickup f 150","pickup f-150","pickup f150","ranger f 150","ranger f-150","ranger f150","shelby f 150","shelby f-150","shelby f150","super duty f 150","super duty f-150","super duty f150"}'),
  ('d21850ce-09c0-4144-853f-5e3b528bd0cc', 'Ford', 'F-150', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f 150","f-150","f150","f150 raptor","hennessey venom 775","raptor","raptor r","svt lightning","f150 lariate"}'),
  ('c0fc3c1d-a479-4106-87cb-dacf4ffa8428', 'Ford', 'F-150 Heritage', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-150 heritage"}'),
  ('09ff5ba6-550e-40e3-beeb-d6df30e39de4', 'Ford', 'F-250', NULL, 1953, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f250","f-250","f 250","f250 super duty","super duty","f-250 super duty"}'),
  ('8f6744af-0c03-4e40-bd85-3cf39a7590a5', 'Ford', 'F-250', 'F-Series', 1953, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f250","f-250","f 250","f250 pickup","f-250 pickup","f250 super duty","f-250 super duty","f250 xlt","f250 lariat","super duty","custom f 250","custom f-250","custom f250","f 250 4×4","f-250 4×4","f250 4×4","f 250 4wd","f-250 4wd","f250 4wd","f 250 4x4","f-250 4x4","f250 4x4","f 250 big","f-250 big","f250 big","f 250 camper","f-250 camper","f250 camper","f 250 crew","f-250 crew","f250 crew","f 250 custom","f-250 custom","f250 custom","f 250 · custom","f-250 · custom","f250 · custom","f 250 dually","f-250 dually","f250 dually","f 250 explorer","f-250 explorer","f250 explorer","f 250 flareside","f-250 flareside","f250 flareside","f 250 flatbed","f-250 flatbed","f250 flatbed","f 250 f-series super duty","f-250 f-series super duty","f250 f-series super duty","f 250 f super duty","f-250 f super duty","f250 f super duty","f 250 fx2","f-250 fx2","f250 fx2","f 250 · fx2","f-250 · fx2","f250 · fx2","f 250 fx4","f-250 fx4","f250 fx4","f 250 · fx4","f-250 · fx4","f250 · fx4","f 250 harley","f-250 harley","f250 harley","f 250 hd","f-250 hd","f250 hd","f 250 highboy","f-250 highboy","f250 highboy","f 250 king","f-250 king","f250 king","f 250 · king","f-250 · king","f250 · king","f 250 lariat","f-250 lariat","f 250 · lariat","f-250 · lariat","f250 · lariat","f 250 lariat super duty","f-250 lariat super duty","f250 lariat super duty","f 250 limited","f-250 limited","f250 limited","f 250 pickup","f 250 platinum","f-250 platinum","f250 platinum","f 250 · platinum","f-250 · platinum","f250 · platinum","f 250 ranger","f-250 ranger","f250 ranger","f 250 regular","f-250 regular","f250 regular","f 250 sd","f-250 sd","f250 sd","f 250 shelby","f-250 shelby","f250 shelby","f 250 shelby super snake","f-250 shelby super snake","f250 shelby super snake","f 250 short bed","f-250 short bed","f250 short bed","f 250 sport custom","f-250 sport custom","f250 sport custom","f 250 standard","f-250 standard","f250 standard","f 250 stepside","f-250 stepside","f250 stepside","f 250 stx","f-250 stx","f250 stx","f 250 styleside","f-250 styleside","f250 styleside","f 250 super","f-250 super","f250 super","f 250 super cab","f 250 supercab","f-250 super cab","f-250 supercab","f250 super cab","f250 supercab","f 250 supercrew","f-250 supercrew","f250 supercrew","f 250 super duty","f 250 superduty","f-250 superduty","f250 superduty","f 250 super snake","f-250 super snake","f250 super snake","f 250 svt","f-250 svt","f250 svt","f 250 xl","f-250 xl","f250 xl","f 250 · xl","f-250 · xl","f250 · xl","f 250 xl explorer","f-250 xl explorer","f250 xl explorer","f 250 xl super duty","f-250 xl super duty","f250 xl super duty","f 250 xlt","f-250 xlt","f 250 · xlt","f-250 · xlt","f250 · xlt","f 250 xlt super duty","f-250 xlt super duty","f250 xlt super duty","highboy f 250","highboy f-250","highboy f250","pickup f 250","pickup f-250","pickup f250","ranger f 250","ranger f-250","ranger f250","shelby f 250","shelby f-250","shelby f250","super duty f 250","super duty f-250","super duty f250"}'),
  ('4452b040-8161-4c4b-a98e-7311ee07584c', 'Ford', 'F-350', NULL, 1948, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f350","f-350","f 350","f350 super duty","f-350 super duty","custom f 350","custom f-350","custom f350","f 350 4×4","f-350 4×4","f350 4×4","f 350 4wd","f-350 4wd","f350 4wd","f 350 4x4","f-350 4x4","f350 4x4","f 350 big","f-350 big","f350 big","f 350 camper","f-350 camper","f350 camper","f 350 crew","f-350 crew","f350 crew","f 350 custom","f-350 custom","f350 custom","f 350 · custom","f-350 · custom","f350 · custom","f 350 dually","f-350 dually","f350 dually","f 350 explorer","f-350 explorer","f350 explorer","f 350 flareside","f-350 flareside","f350 flareside","f 350 flatbed","f-350 flatbed","f350 flatbed","f 350 f-series super duty","f-350 f-series super duty","f350 f-series super duty","f 350 f super duty","f-350 f super duty","f350 f super duty","f 350 fx2","f-350 fx2","f350 fx2","f 350 · fx2","f-350 · fx2","f350 · fx2","f 350 fx4","f-350 fx4","f350 fx4","f 350 · fx4","f-350 · fx4","f350 · fx4","f 350 harley","f-350 harley","f350 harley","f 350 hd","f-350 hd","f350 hd","f 350 highboy","f-350 highboy","f350 highboy","f 350 king","f-350 king","f350 king","f 350 · king","f-350 · king","f350 · king","f 350 lariat","f-350 lariat","f350 lariat","f 350 · lariat","f-350 · lariat","f350 · lariat","f 350 lariat super duty","f-350 lariat super duty","f350 lariat super duty","f 350 limited","f-350 limited","f350 limited","f 350 pickup","f-350 pickup","f350 pickup","f 350 platinum","f-350 platinum","f350 platinum","f 350 · platinum","f-350 · platinum","f350 · platinum","f 350 ranger","f-350 ranger","f350 ranger","f 350 regular","f-350 regular","f350 regular","f 350 sd","f-350 sd","f350 sd","f 350 shelby","f-350 shelby","f350 shelby","f 350 shelby super snake","f-350 shelby super snake","f350 shelby super snake","f 350 short bed","f-350 short bed","f350 short bed","f 350 sport custom","f-350 sport custom","f350 sport custom","f 350 standard","f-350 standard","f350 standard","f 350 stepside","f-350 stepside","f350 stepside","f 350 stx","f-350 stx","f350 stx","f 350 styleside","f-350 styleside","f350 styleside","f 350 super","f-350 super","f350 super","f 350 super cab","f 350 supercab","f-350 super cab","f-350 supercab","f350 super cab","f350 supercab","f 350 supercrew","f-350 supercrew","f350 supercrew","f 350 super duty","f 350 superduty","f-350 superduty","f350 superduty","f 350 super snake","f-350 super snake","f350 super snake","f 350 svt","f-350 svt","f350 svt","f 350 xl","f-350 xl","f350 xl","f 350 · xl","f-350 · xl","f350 · xl","f 350 xl explorer","f-350 xl explorer","f350 xl explorer","f 350 xl super duty","f-350 xl super duty","f350 xl super duty","f 350 xlt","f-350 xlt","f350 xlt","f 350 · xlt","f-350 · xlt","f350 · xlt","f 350 xlt super duty","f-350 xlt super duty","f350 xlt super duty","highboy f 350","highboy f-350","highboy f350","pickup f 350","pickup f-350","pickup f350","ranger f 350","ranger f-350","ranger f350","shelby f 350","shelby f-350","shelby f350","super duty f 350","super duty f-350","super duty f350"}'),
  ('90660fae-0483-4f84-840f-62daefc9c7cd', 'Ford', 'F-350', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-350","f-350 super duty"}'),
  ('9a9384bd-4ffb-436b-bbc9-6ffd6903690a', 'Ford', 'F-450', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f 450","f-450","f450","f-450 super duty","custom f 450","custom f-450","custom f450","f 450 4×4","f-450 4×4","f450 4×4","f 450 4wd","f-450 4wd","f450 4wd","f 450 4x4","f-450 4x4","f450 4x4","f 450 big","f-450 big","f450 big","f 450 camper","f-450 camper","f450 camper","f 450 crew","f-450 crew","f450 crew","f 450 custom","f-450 custom","f450 custom","f 450 · custom","f-450 · custom","f450 · custom","f 450 dually","f-450 dually","f450 dually","f 450 explorer","f-450 explorer","f450 explorer","f 450 flareside","f-450 flareside","f450 flareside","f 450 flatbed","f-450 flatbed","f450 flatbed","f 450 f-series super duty","f-450 f-series super duty","f450 f-series super duty","f 450 f super duty","f-450 f super duty","f450 f super duty","f 450 fx2","f-450 fx2","f450 fx2","f 450 · fx2","f-450 · fx2","f450 · fx2","f 450 fx4","f-450 fx4","f450 fx4","f 450 · fx4","f-450 · fx4","f450 · fx4","f 450 harley","f-450 harley","f450 harley","f 450 hd","f-450 hd","f450 hd","f 450 highboy","f-450 highboy","f450 highboy","f 450 king","f-450 king","f450 king","f 450 · king","f-450 · king","f450 · king","f 450 lariat","f-450 lariat","f450 lariat","f 450 · lariat","f-450 · lariat","f450 · lariat","f 450 lariat super duty","f-450 lariat super duty","f450 lariat super duty","f 450 limited","f-450 limited","f450 limited","f 450 pickup","f-450 pickup","f450 pickup","f 450 platinum","f-450 platinum","f450 platinum","f 450 · platinum","f-450 · platinum","f450 · platinum","f 450 ranger","f-450 ranger","f450 ranger","f 450 regular","f-450 regular","f450 regular","f 450 sd","f-450 sd","f450 sd","f 450 shelby","f-450 shelby","f450 shelby","f 450 shelby super snake","f-450 shelby super snake","f450 shelby super snake","f 450 short bed","f-450 short bed","f450 short bed","f 450 sport custom","f-450 sport custom","f450 sport custom","f 450 standard","f-450 standard","f450 standard","f 450 stepside","f-450 stepside","f450 stepside","f 450 stx","f-450 stx","f450 stx","f 450 styleside","f-450 styleside","f450 styleside","f 450 super","f-450 super","f450 super","f 450 super cab","f 450 supercab","f-450 super cab","f-450 supercab","f450 super cab","f450 supercab","f 450 supercrew","f-450 supercrew","f450 supercrew","f 450 super duty","f 450 superduty","f-450 superduty","f450 super duty","f450 superduty","f 450 super snake","f-450 super snake","f450 super snake","f 450 svt","f-450 svt","f450 svt","f 450 xl","f-450 xl","f450 xl","f 450 · xl","f-450 · xl","f450 · xl","f 450 xl explorer","f-450 xl explorer","f450 xl explorer","f 450 xl super duty","f-450 xl super duty","f450 xl super duty","f 450 xlt","f-450 xlt","f450 xlt","f 450 · xlt","f-450 · xlt","f450 · xlt","f 450 xlt super duty","f-450 xlt super duty","f450 xlt super duty","highboy f 450","highboy f-450","highboy f450","pickup f 450","pickup f-450","pickup f450","ranger f 450","ranger f-450","ranger f450","shelby f 450","shelby f-450","shelby f450","super duty f 450","super duty f-450","super duty f450"}'),
  ('a544428b-acfc-4de2-afb3-5dbb81e6f8a6', 'Ford', 'F-550', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cab over","f-550","f550","minnie winnie","motor coach","custom f 550","custom f-550","custom f550","f 550","f 550 4×4","f-550 4×4","f550 4×4","f 550 4wd","f-550 4wd","f550 4wd","f 550 4x4","f-550 4x4","f550 4x4","f 550 big","f-550 big","f550 big","f 550 camper","f-550 camper","f550 camper","f 550 crew","f-550 crew","f550 crew","f 550 custom","f-550 custom","f550 custom","f 550 · custom","f-550 · custom","f550 · custom","f 550 dually","f-550 dually","f550 dually","f 550 explorer","f-550 explorer","f550 explorer","f 550 flareside","f-550 flareside","f550 flareside","f 550 flatbed","f-550 flatbed","f550 flatbed","f 550 f-series super duty","f-550 f-series super duty","f550 f-series super duty","f 550 f super duty","f-550 f super duty","f550 f super duty","f 550 fx2","f-550 fx2","f550 fx2","f 550 · fx2","f-550 · fx2","f550 · fx2","f 550 fx4","f-550 fx4","f550 fx4","f 550 · fx4","f-550 · fx4","f550 · fx4","f 550 harley","f-550 harley","f550 harley","f 550 hd","f-550 hd","f550 hd","f 550 highboy","f-550 highboy","f550 highboy","f 550 king","f-550 king","f550 king","f 550 · king","f-550 · king","f550 · king","f 550 lariat","f-550 lariat","f550 lariat","f 550 · lariat","f-550 · lariat","f550 · lariat","f 550 lariat super duty","f-550 lariat super duty","f550 lariat super duty","f 550 limited","f-550 limited","f550 limited","f 550 pickup","f-550 pickup","f550 pickup","f 550 platinum","f-550 platinum","f550 platinum","f 550 · platinum","f-550 · platinum","f550 · platinum","f 550 ranger","f-550 ranger","f550 ranger","f 550 regular","f-550 regular","f550 regular","f 550 sd","f-550 sd","f550 sd","f 550 shelby","f-550 shelby","f550 shelby","f 550 shelby super snake","f-550 shelby super snake","f550 shelby super snake","f 550 short bed","f-550 short bed","f550 short bed","f 550 sport custom","f-550 sport custom","f550 sport custom","f 550 standard","f-550 standard","f550 standard","f 550 stepside","f-550 stepside","f550 stepside","f 550 stx","f-550 stx","f550 stx","f 550 styleside","f-550 styleside","f550 styleside","f 550 super","f-550 super","f550 super","f 550 super cab","f 550 supercab","f-550 super cab","f-550 supercab","f550 super cab","f550 supercab","f 550 supercrew","f-550 supercrew","f550 supercrew","f 550 super duty","f 550 superduty","f-550 super duty","f-550 superduty","f550 super duty","f550 superduty","f 550 super snake","f-550 super snake","f550 super snake","f 550 svt","f-550 svt","f550 svt","f 550 xl","f-550 xl","f550 xl","f 550 · xl","f-550 · xl","f550 · xl","f 550 xl explorer","f-550 xl explorer","f550 xl explorer","f 550 xl super duty","f-550 xl super duty","f550 xl super duty","f 550 xlt","f-550 xlt","f550 xlt","f 550 · xlt","f-550 · xlt","f550 · xlt","f 550 xlt super duty","f-550 xlt super duty","f550 xlt super duty","highboy f 550","highboy f-550","highboy f550","pickup f 550","pickup f-550","pickup f550","ranger f 550","ranger f-550","ranger f550","shelby f 550","shelby f-550","shelby f550","super duty f 550","super duty f-550","super duty f550"}'),
  ('f6ba59d0-6017-42fe-9caa-9fdca97b7380', 'Ford', 'F-590', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-590"}'),
  ('f5051511-0d96-4f41-8de7-9b313941dfba', 'Ford', 'F-600', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-600","f 600","f600","f 600 crew","f-600 crew","f600 crew","f 600 custom","f-600 custom","f600 custom","f 600 flatbed","f-600 flatbed","f600 flatbed","f 600 f super duty","f-600 f super duty","f600 f super duty","f 600 king","f-600 king","f600 king","f 600 pickup","f-600 pickup","f600 pickup","f 600 sd","f-600 sd","f600 sd","f 600 super","f-600 super","f600 super","f 600 super duty","f 600 superduty","f-600 super duty","f-600 superduty","f600 super duty","f600 superduty","f 600 xl","f-600 xl","f600 xl","f 600 xlt","f-600 xlt","f600 xlt","super duty f 600","super duty f-600","super duty f600"}'),
  ('e0a5b882-f9d5-46e9-ad3e-11af7d22721d', 'Ford', 'F6000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f6000"}'),
  ('25e0f133-784b-49ee-bdff-cbe8b7b7f7a0', 'Ford', 'F-650', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-650","f 650","f650","f 650 crew","f-650 crew","f650 crew","f 650 custom","f-650 custom","f650 custom","f 650 flatbed","f-650 flatbed","f650 flatbed","f 650 f super duty","f-650 f super duty","f650 f super duty","f 650 king","f-650 king","f650 king","f 650 pickup","f-650 pickup","f650 pickup","f 650 sd","f-650 sd","f650 sd","f 650 super","f-650 super","f650 super","f 650 super duty","f 650 superduty","f-650 super duty","f-650 superduty","f650 super duty","f650 superduty","f 650 xl","f-650 xl","f650 xl","f 650 xlt","f-650 xlt","f650 xlt","super duty f 650","super duty f-650","super duty f650"}'),
  ('aba3fa36-920d-474a-81fc-d0bd945726ca', 'Ford', 'F-700', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-700","f 700","f700","f 700 crew","f-700 crew","f700 crew","f 700 custom","f-700 custom","f700 custom","f 700 flatbed","f-700 flatbed","f700 flatbed","f 700 f super duty","f-700 f super duty","f700 f super duty","f 700 king","f-700 king","f700 king","f 700 pickup","f-700 pickup","f700 pickup","f 700 sd","f-700 sd","f700 sd","f 700 super","f-700 super","f700 super","f 700 super duty","f 700 superduty","f-700 super duty","f-700 superduty","f700 super duty","f700 superduty","f 700 xl","f-700 xl","f700 xl","f 700 xlt","f-700 xlt","f700 xlt","super duty f 700","super duty f-700","super duty f700"}'),
  ('e76f3324-724a-4800-a858-23c889439d92', 'Ford', 'F7000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f7000"}'),
  ('bd4e9817-fdf0-4559-8abd-a22735987d6f', 'Ford', 'F-750', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-750","f 750","f750","f 750 crew","f-750 crew","f750 crew","f 750 custom","f-750 custom","f750 custom","f 750 flatbed","f-750 flatbed","f750 flatbed","f 750 f super duty","f-750 f super duty","f750 f super duty","f 750 king","f-750 king","f750 king","f 750 pickup","f-750 pickup","f750 pickup","f 750 sd","f-750 sd","f750 sd","f 750 super","f-750 super","f750 super","f 750 super duty","f 750 superduty","f-750 super duty","f-750 superduty","f750 super duty","f750 superduty","f 750 xl","f-750 xl","f750 xl","f 750 xlt","f-750 xlt","f750 xlt","super duty f 750","super duty f-750","super duty f750"}'),
  ('422eae4a-9722-4691-ae73-adfcf1d5da93', 'Ford', 'F-800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-800","f 800","f800","f 800 crew","f-800 crew","f800 crew","f 800 custom","f-800 custom","f800 custom","f 800 flatbed","f-800 flatbed","f800 flatbed","f 800 f super duty","f-800 f super duty","f800 f super duty","f 800 king","f-800 king","f800 king","f 800 pickup","f-800 pickup","f800 pickup","f 800 sd","f-800 sd","f800 sd","f 800 super","f-800 super","f800 super","f 800 super duty","f 800 superduty","f-800 super duty","f-800 superduty","f800 super duty","f800 superduty","f 800 xl","f-800 xl","f800 xl","f 800 xlt","f-800 xlt","f800 xlt","super duty f 800","super duty f-800","super duty f800"}'),
  ('5e3813ae-7d9b-46fa-8559-3ebc81cc9154', 'Ford', 'F8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f8000"}'),
  ('cd288fb0-4f8d-49ce-a37d-bbeb848e01c5', 'Ford', 'Fairlane', 'Mid-Size', 1950, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"fairlane","fairlane 500","fairlane convertible","fairlane gt","fairlane gta","fairlane cobra","fairlane 500 convertible","torino gt","torino cobra","gran torino","gran torino sport","thunderbolt","fairlane thunderbolt","fairlane 500 thunderbolt"}'),
  ('f473f1e1-5bd5-4abf-9d72-eb9e0330a97f', 'Ford', 'Fairlane', 'Fairlane', 1950, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"fairlane","fairlane 500","fairlane gt","thunderbolt","fairlane thunderbolt","fairlane 500 thunderbolt"}'),
  ('446e38ac-7c8a-4e4f-94c6-2ae38e18c4df', 'Ford', 'Fairmont', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"fairmont"}'),
  ('608f4570-6d87-487a-b30a-c2f99ce668bb', 'Ford', 'Falcon', 'Falcon', 1955, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"falcon","falcon futura","falcon sprint"}'),
  ('64fff7d8-f928-4153-94e0-6e189c765c92', 'Ford', 'Festiva', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"festiva"}'),
  ('7c57c538-c594-48a6-a9be-853f8b60b595', 'Ford', 'Fiesta', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"fiesta"}'),
  ('8116349c-9fa3-41c9-938d-98e0a6b9e9c9', 'Ford', 'Five Hundred', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"five hundred"}'),
  ('9c4a171b-163a-49e3-ae4d-155da72c63d3', 'Ford', 'Flex', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"flex"}'),
  ('999c52c7-4947-4b60-8043-d96fc0e25d4a', 'Ford', 'Focus', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"focus"}'),
  ('b1b5193e-c68b-4c69-82d2-ac1e8add652d', 'Ford', 'Fords Trailer Sales', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"fords trailer sales"}'),
  ('af91c83d-2bc2-4de2-a6e1-273811ece103', 'Ford', 'Freestar', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"freestar"}'),
  ('22758787-5a5a-4482-bc0b-c289908b8101', 'Ford', 'Freestyle', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"freestyle"}'),
  ('99eaa3c1-cf8b-4c20-a83e-56f774f59012', 'Ford', 'F-Super Duty', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"f-super duty"}'),
  ('79106219-b12d-490f-8972-23ce40095ebb', 'Ford', 'FT800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ft800"}'),
  ('e826bde8-e03a-4b6f-97b2-83e09d803066', 'Ford', 'FT8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ft8000"}'),
  ('90d6e726-9dba-4d80-9837-d332a692dfe9', 'Ford', 'FT900', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ft900"}'),
  ('51049d88-f8d9-4e7d-bd75-f695505e09ef', 'Ford', 'Fusion', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"fusion"}'),
  ('41cd6bf5-6b20-4131-a722-42780dcd3849', 'Ford', 'Galaxie', 'Full-Size', 1949, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"country sedan","country squire","crestline","galaxie","galaxie 500","galaxie 500 convertible","galaxie 500 xl","galaxie 500xl","galaxie 500 xl convertible","galaxie convertible","galaxie xl","galaxie xl convertible","mainline","ranch wagon","skyliner","starliner","sunliner"}'),
  ('942b234d-8082-4927-a233-cb97ec78952f', 'Ford', 'Galaxie', 'Galaxie', 1949, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"country sedan","country squire","crestline","galaxie","galaxie 500","galaxie 500xl","mainline","ranch wagon","skyliner","starliner","sunliner"}'),
  ('29c521fc-49ab-401c-af5c-88895ba51a43', 'Ford', 'Granada', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"granada"}'),
  ('5ad398cb-060a-430e-b52a-7e3f9e8f58fc', 'Ford', 'GT', 'GT', 1964, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ford gt","gt","gt supercar","gtx1","rs 200","rs200","rs 200 evolution","rs200 evolution"}'),
  ('00000000-0000-4000-d000-000000001966', 'Ford', 'GT40', NULL, 1964, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"gt40","gt 40","gt-40","gt40 mk i","gt40 mki","gt40 mk 1","gt40 mk ii","gt40 mkii","gt40 mk 2","gt40 mk iii","gt40 mk iv","gt40 prototype"}'),
  ('cb8e9af7-27e1-4fd7-b470-6eecaae9c3cf', 'Ford', 'GT MKII', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"gt mkii"}'),
  ('df452adc-e87a-49e0-8bc4-c52a9831ae50', 'Ford', 'L800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l800"}'),
  ('7974c628-8010-4eec-85e8-4698bd332279', 'Ford', 'L8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l8000"}'),
  ('4298fe96-7450-43c3-bfce-06f366fdee0d', 'Ford', 'L8501', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l8501"}'),
  ('8dc950d1-777b-42db-942c-f5974341b7ee', 'Ford', 'L8511', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l8511"}'),
  ('390464c6-8262-4194-abd0-8fb5c0bfc965', 'Ford', 'L8513', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l8513"}'),
  ('cabcd082-f941-43cc-850b-3782e26b16c1', 'Ford', 'L9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l9000"}'),
  ('ad0eb08f-eefb-4c70-81c4-c759d61bd68c', 'Ford', 'L9501', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l9501"}'),
  ('8548acc5-0d1c-485b-82b4-22ad4b7ca28b', 'Ford', 'L9511', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l9511"}'),
  ('a5dae28e-547b-4762-b978-5e17b0ecff25', 'Ford', 'L9513', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l9513"}'),
  ('a9160ef1-a028-487e-ae89-3d52104c2b63', 'Ford', 'L9522', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"l9522"}'),
  ('310b703b-9f5f-4da7-9367-9c5b3f4a8bc0', 'Ford', 'LA8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"la8000"}'),
  ('35df1b78-e5a0-4fe7-83f9-2821d9686345', 'Ford', 'LA9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"la9000"}'),
  ('721d2ec8-2454-4c3d-9f80-a42c0eb5d367', 'Ford', 'Laser', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"laser"}'),
  ('c4ecd418-56b5-4fd8-b51d-1b2df7ded5a0', 'Ford', 'LL9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ll9000"}'),
  ('63b98f6c-e656-4a26-abb2-0e6761a2416e', 'Ford', 'LLA9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lla9000"}'),
  ('84345b75-3b19-4377-b8b4-8e3d6c63c4e9', 'Ford', 'LLS9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lls9000"}'),
  ('d462f10e-82fd-44ec-b0df-30aa38ba1ba2', 'Ford', 'LN600', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ln600"}'),
  ('7df39838-f372-4d8d-85f4-9d5490741b94', 'Ford', 'LN700', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ln700"}'),
  ('a101092e-10d6-413b-879d-797ca8e14896', 'Ford', 'LN7000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ln7000"}'),
  ('f333c96b-8904-4d9e-8306-1f9c0896d7f6', 'Ford', 'LN800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ln800"}'),
  ('23c0efd9-cb24-4f12-81c6-e75f1c67fd97', 'Ford', 'LN8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ln8000"}'),
  ('2aff7029-6b69-4729-8a6e-9a17097ed773', 'Ford', 'LN9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ln9000"}'),
  ('f342b25d-69ab-4042-9890-57e654750598', 'Ford', 'LNT800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lnt800"}'),
  ('1551ab0a-1d22-4464-9685-d63c7378a3a9', 'Ford', 'LNT8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lnt8000"}'),
  ('f1ef2839-5a0c-49bc-b533-0a6edbcfdaa9', 'Ford', 'LNT9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lnt9000"}'),
  ('0d1efbff-eca9-488a-9988-21733dbfb917', 'Ford', 'Low Cab Forward', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"low cab forward"}'),
  ('db7c87da-aa0e-4149-928c-1b05090817f0', 'Ford', 'LS8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ls8000"}'),
  ('8f34b91e-45d7-4a4f-a6cd-4d2e37b9a025', 'Ford', 'LS9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ls9000"}'),
  ('30ddffc8-1ba0-4f2a-9a06-0b0b3e750221', 'Ford', 'LT800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt800"}'),
  ('47795e64-8d20-4768-922f-61925d4ff2ef', 'Ford', 'LT8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt8000"}'),
  ('d79dcb32-8d1a-42c0-a4bb-4817c8cf674b', 'Ford', 'LT8501', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt8501"}'),
  ('21a1507c-74c5-4813-9921-fbaf8c3c16cd', 'Ford', 'LT8511', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt8511"}'),
  ('d2eb6152-f319-4e14-b860-329a32a3d77f', 'Ford', 'LT8513', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt8513"}'),
  ('3b6bca72-62f5-48e7-a54d-468517eb098c', 'Ford', 'LT9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt9000"}'),
  ('88ba95aa-6f6b-457e-87b6-1d92c11590f8', 'Ford', 'LT9501', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt9501"}'),
  ('e20d8892-b253-4a36-9deb-3652b4ffa246', 'Ford', 'LT9511', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt9511"}'),
  ('8a3cadde-929f-40a7-831e-a1eed234576c', 'Ford', 'LT9513', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt9513"}'),
  ('4d74a5af-07e2-4c6b-9043-2e8a2b3796b2', 'Ford', 'LT9522', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lt9522"}'),
  ('e1731f27-d822-46f3-9e43-14c2ee4ee677', 'Ford', 'LTA9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lta9000"}'),
  ('d3ae5707-9502-40ae-8f84-bdd21442c60d', 'Ford', 'LTD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ltd"}'),
  ('425fbbf5-9805-43fd-b57b-88073b02831e', 'Ford', 'LTL9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ltl9000"}'),
  ('f93a05f8-e77a-44c2-b1d0-ede0750c7382', 'Ford', 'LTLA9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ltla9000"}'),
  ('907333a7-61e3-4b77-8987-4ba50c10820b', 'Ford', 'LTLS9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ltls9000"}'),
  ('43df1648-5488-4356-93d1-a3ed28919089', 'Ford', 'LTS8000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lts8000"}'),
  ('19a669ea-db9f-4e15-bdf7-90a173177ea1', 'Ford', 'LTS9000', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lts9000"}'),
  ('b5b05dae-c46e-4905-8b66-c3d30aa1c5cb', 'Ford', 'Lyford Overland', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"lyford overland"}'),
  ('0fb0fa14-985e-4988-8908-1e109f2eceb5', 'Ford', 'Malibu Sedan', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"malibu sedan"}'),
  ('229a9b80-7a39-417a-a891-69a27bae46ac', 'Ford', 'Maverick', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"maverick"}'),
  ('b0734afd-6e2f-4ea0-9144-e9f9cd86ba42', 'Ford', 'Medford Steel', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"medford steel"}'),
  ('717daaea-6b11-4e4c-92a5-31170510cc97', 'Ford', 'Milford Pipe & Supply', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"milford pipe & supply"}'),
  ('641b7c32-41dc-45e1-950a-96b154b52df3', 'Ford', 'Milford Welding & Manufacturing Inc.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"milford welding & manufacturing inc."}'),
  ('88a2f0e7-171b-4805-ae32-93808821f04a', 'Ford', 'Model A', 'Model A', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b100","deuce","fordor","model 67","model a","model aa","model a coupe","model a fordor","model a pickup","model a roadster","model a sedan","model a tudor","phaeton","slantback","vicky"}'),
  ('dde1c56b-09e7-434b-8c56-9064d570e9b0', 'Ford', 'Model A', 'Model A', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b100","deuce","fordor","model 67","model a","model aa","model a cabriolet","model a coupe","model a phaeton","model a pickup","model a roadster","model a sedan","model a tudor","phaeton","slantback","vicky"}'),
  ('dce29435-20b0-4557-8bd1-9d014293882d', 'Ford', 'Model T', 'Model T', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"gpa","model b","model c","model k","model n","model r","Model S","Model S Runabout","model t","model t coupe","model t roadster","model t sedan","model t speedster","model tt","model t touring","t bucket","t-bucket","track t"}'),
  ('fb4c51cd-2447-4979-9757-739c8bc91133', 'Ford', 'Model T', 'Model T', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"gpa","model b","model c","model k","model n","model r","Model S","Model S Runabout","model t","model t coupe","model t roadster","model tt","t bucket","t-bucket","track t"}'),
  ('e325b7fc-74e7-4ea6-8ff6-58572448b304', 'Ford', 'Motorhome Chassis', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"motorhome chassis"}'),
  ('8a8271f8-d299-4b55-837a-35ca919f8937', 'Ford', 'Mustang', 'Mustang', 1964, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"boss 302","boss 429","gt350","mach 1","mustang","mustang boss 302","mustang boss 302 fastback","mustang boss 429","mustang boss 429 fastback","mustang bullitt","mustang california special","mustang cobra","mustang convertible","mustang coupe","mustang custom fastback","mustang ecoboost","mustang fastback","mustang grande","mustang gt","mustang gt350","mustang gt convertible","mustang gt coupe","mustang gt fastback","mustang ii","mustang lx","mustang lx 5.0","mustang mach 1","mustang mach 1 fastback","mustang shelby gt500","mustang shelby super snake","mustang svo","mustang svt cobra","shelby","shelby gt350","shelby gt350h","shelby gt350r","shelby gt500","shelby gt500kr","shelby super snake","super snake"}'),
  ('3aedb076-1099-48f8-8b66-4163b2abf31b', 'Ford', 'Mustang GTD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"mustang gtd"}'),
  ('63d14316-be9a-4b1d-83f9-5b7bcb8c3342', 'Ford', 'Mustang Mach-E', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"mustang mach-e"}'),
  ('0c055ea8-cdef-4527-b94f-5d6336aa1e82', 'Ford', 'P600', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"p600"}'),
  ('2a96488b-1f4e-498e-9f06-cc7e0858fa5c', 'Ford', 'P700', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"p700"}'),
  ('a1638a28-fc20-4164-9ea7-3fa7f2d6a92c', 'Ford', 'P800', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"p800"}'),
  ('b9229824-468a-4ec9-a667-2bc33063a5c2', 'Ford', 'Pickup', NULL, 1903, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"pickup"}'),
  ('00000000-0000-4000-f000-000000000748', 'Ford', 'Prefect', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"prefect","popular","consul","zephyr","zodiac","corsair","taunus","v8 pilot","capri mkiii","elite","f3","f 3"}'),
  ('d6984627-2b4a-4b93-a71d-53c6d2e64a00', 'Ford', 'Probe', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"probe"}'),
  ('806f3e3c-02b8-4e5f-a104-69886d01060f', 'Ford', 'Ranchero', 'Ranchero', 1957, 1979, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ranchero","ranchero gt","ranchero 500","ranchero squire"}'),
  ('6a05ca98-c226-4806-ae5e-860a2579b6c1', 'Ford', 'Ranger', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"ranger"}'),
  ('18f0b912-8250-4981-b292-25d849af315f', 'Ford', 'Recreational Vehicle', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"recreational vehicle"}'),
  ('c524f303-6928-415f-abe9-8ffce948e82d', 'Ford', 'Roadster', NULL, 1903, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"roadster","custom roadster","hi-boy","highboy","hi boy","hi-boy roadster","roadster hi-boy"}'),
  ('00000000-0000-4000-f000-000000000030', 'Ford', 'Sportsman', NULL, 1946, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"sportsman","super deluxe sportsman","sportsman convertible"}'),
  ('031e4c82-6644-44bd-ae81-57dd8554622b', 'Ford', 'Stafford''s Trailers', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"stafford''s trailers"}'),
  ('ca1ce62d-3ad6-4970-aeec-c3a209c76c9f', 'Ford', 'Swinford Mfg', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"swinford mfg"}'),
  ('c8186c91-b4f7-4ba9-9ee8-ebe2dcec62fa', 'Ford', 'Taurus', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"taurus"}'),
  ('40a919bf-f41f-40de-bc31-dec16e1395d7', 'Ford', 'Taurus X', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"taurus x"}'),
  ('3433fffe-bbf4-4e11-b5a1-db392f2824a3', 'Ford', 'Tempo', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"tempo"}'),
  ('0417c0a2-3b24-4307-a878-aa2716657a57', 'Ford', 'Thunderbird', 'Thunderbird', 1954, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"thunderbird","t-bird","tbird"}'),
  ('762c3587-c580-44a0-8a12-6e8f314ac10a', 'Ford', 'Thunderbird', 'Thunderbird', 1954, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"thunderbird","thunderbird convertible","thunderbird coupe","t-bird","tbird","t bird","thunderbird hardtop","thunderbird roadster","thunderbird landau"}'),
  ('2fc9345e-4fc3-4cb7-922c-98b22d1cbee6', 'Ford', 'Torino', 'Torino', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cobra","cobra hardtop","gran torino","talladega","torino","torino cobra","torino gt"}'),
  ('2a19ed4d-313d-4c2c-91cc-65abddc6fcbe', 'Ford', 'Transit', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"transit"}'),
  ('e6825de5-b0f2-45ce-9cc3-e4853bdb6d2d', 'Ford', 'Transit Connect', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"transit connect"}'),
  ('234a9e5c-b7ea-46c8-90d4-762dd38ac0d3', 'Ford', 'Travel Park', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"travel park"}'),
  ('00000000-0000-4000-f000-000000000028', 'Ford', 'Tudor', NULL, 1923, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"tudor","tudor sedan","deluxe tudor","custom tudor"}'),
  ('4cf8ebf5-98be-4136-a94b-86a3e882972c', 'Ford', 'Victoria', NULL, 1930, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"victoria","fairlane victoria"}'),
  ('10aa621d-4951-45a0-bc6a-eeba2a1e9265', 'Ford', 'Waterford Tank and Fabrication, LTD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"waterford tank and fabrication, ltd"}'),
  ('722a0a53-8471-4ed9-85fe-5dc73817cb41', 'Ford', 'Windstar', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"windstar"}'),
  ('00000000-0000-4000-f000-000000000029', 'Ford', 'Woody', NULL, 1929, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"woody","woody wagon","woodie","woodie wagon"}'),
  ('b730dab9-5ede-445c-b9d5-32ff429bc95b', 'Ford', 'ZX2', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"zx2"}'),
  ('c24c582e-338a-452b-b2ef-ad805bd3d5e8', 'MG', 'CHEMGUARD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"chemguard"}'),
  ('3d3aa527-d8c8-4b31-8a41-175e1d0529a8', 'MG', 'CMG Custom Trailers, Inc.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"cmg custom trailers, inc."}'),
  ('402e4089-4d31-4f70-95c3-a2496ba589cc', 'MG', 'Jim Glo Trailers, LLC Trading as Jimglo Trailers (Jim Glo Trailers)', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"jim glo trailers, llc trading as jimglo trailers (jim glo trailers)"}'),
  ('00000000-0000-4000-f000-000000000286', 'MG', 'Magnette', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"arnolt","f type magna","l1","l type magna","magna","magnette","magnette k3","magnette za","magnette zb","m type","q type","sa","sa tourer","va tourer","wa","ya","yb","yt"}'),
  ('84515c60-ca0a-46b4-87b4-890d0ccc5bed', 'MG', 'MGA', 'MGA', 1925, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"1500 roadster","1600 roadster","a","a convertible","a coupe","a roadster","mga","mga 1500","mga 1600","mga 1600 roadster","mga coupe","mga roadster","mga twin cam roadster","twin-cam roadster"}'),
  ('9d56c0b0-c11a-45d4-aaed-f3f103f47f6f', 'MG', 'MGB', 'MGB', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"b","b convertible","b gt","b roadster","gt","gt coupé","gt v8","mgb","mgb convertible","mgb coupe","mgb gt","mgb le","mgb limited edition","mgb roadster","mgb roadster 5-speed","mg rv8","rv8","xpower","1500","1600","mgf","1600cc","bgt","c","devin","maestro","metro","mk i","racecar","racer","sebring"}'),
  ('00000000-0000-4000-f000-000000000180', 'MG', 'MGC', NULL, 1967, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"c gt","mgc","mgc gt","mgc roadster"}'),
  ('d417b004-af30-412a-af0d-9c2e6152bd0e', 'MG', 'MGK', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"mgk"}'),
  ('2b2b6488-49c8-445f-9979-5daac9095922', 'MG', 'MGM Trailers', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"mgm trailers"}'),
  ('9a095923-d81e-4b2f-abb2-c66514608e6e', 'MG', 'MGS Incorparated', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"mgs incorparated"}'),
  ('6e542a95-dae5-4a60-93f2-95313ec25bfd', 'MG', 'Miami', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"miami"}'),
  ('53f80904-d828-42b8-a36c-960e75d0caad', 'MG', 'Midget', 'Midget', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"midget","midget convertible","midget roadster","midget 1500","midget mk iii","midget mk ii"}'),
  ('aeb8f291-0017-4151-add0-bab7e131dc0a', 'MG', 'TC', 'T-Series', 1925, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"j2","pb","tc","tc roadster"}'),
  ('d725c07b-0be0-4f00-bdb6-c8fe05bc2b77', 'MG', 'TD', 'T-Series', 1935, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"td","td/c mark ii","td convertible","td mark ii","td mk ii","td roadster","T-Type","mgtd"}'),
  ('fef7074b-46f5-40d6-8a31-54d1161efdc0', 'MG', 'TF', 'T-Series', 1935, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"tf","tf 1500","tf roadster","tf 1250"}'),
  ('d4ec459a-b9ab-4feb-962b-133635ca01e8', 'MG', 'TMG Trailer', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"tmg trailer"}');
INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by, restored_at, restored_by, restore_basis) VALUES
  ('00000000-0000-4000-f000-000000000027', 'e-100', 'e-100', 'names another Ford model: canonical_models 14d6214f-1903-48cb-8e77-67ebdc435775 (E-100), not Econoline', 'agent:lane-listings', NULL, NULL, NULL),
  ('00000000-0000-4000-f000-000000000027', 'e-150', 'e-150', 'names another Ford model: canonical_models b06cf80c-d08e-4b44-a190-174d373cf130 (E-150), not Econoline', 'agent:lane-listings', NULL, NULL, NULL),
  ('00000000-0000-4000-f000-000000000027', 'e-250', 'e-250', 'names another Ford model: canonical_models 608fe28b-05f5-49a4-baef-3f5dcc755136 (E-250), not Econoline', 'agent:lane-listings', NULL, NULL, NULL),
  ('00000000-0000-4000-f000-000000000027', 'e-350', 'e-350', 'names another Ford model: canonical_models 0599e6d3-e5f1-44af-ae3b-71cbcbd1f1f1 (E-350), not Econoline', 'agent:lane-listings', NULL, NULL, NULL),
  ('41cd6bf5-6b20-4131-a722-42780dcd3849', 'victoria', 'victoria', 'names another Ford model: canonical_models 4cf8ebf5-98be-4136-a94b-86a3e882972c (Victoria), not Galaxie', 'agent:lane-listings', NULL, NULL, NULL),
  ('4cf8ebf5-98be-4136-a94b-86a3e882972c', 'crown victoria', 'crown victoria', 'names another Ford model: canonical_models 014a58c4-cb8f-4778-9108-50a16a72ab2d (Crown Victoria), not Victoria', 'agent:lane-listings', NULL, NULL, NULL),
  ('942b234d-8082-4927-a233-cb97ec78952f', 'victoria', 'victoria', 'names another Ford model: canonical_models 4cf8ebf5-98be-4136-a94b-86a3e882972c (Victoria), not Galaxie', 'agent:lane-listings', NULL, NULL, NULL),
  ('aeb8f291-0017-4151-add0-bab7e131dc0a', 'midget', 'midget', 'names another MG model: canonical_models 53f80904-d828-42b8-a36c-960e75d0caad (Midget), not TC', 'agent:lane-listings', NULL, NULL, NULL),
  ('c9b563cf-e1c9-4cbf-8bf2-4a14df4d4c01', 'bronco ii', 'bronco ii', 'names another Ford model: canonical_models 506da14c-eb08-456a-b9bf-d892d183fae8 (Bronco II), not Bronco', 'agent:lane-listings', NULL, NULL, NULL),
  ('c9b563cf-e1c9-4cbf-8bf2-4a14df4d4c01', 'bronco sport', 'bronco sport', 'names another Ford model: canonical_models b4309327-0c33-415c-8e2d-28a5f034bfce (Bronco Sport), not Bronco', 'agent:lane-listings', NULL, NULL, NULL),
  ('cd288fb0-4f8d-49ce-a37d-bbeb848e01c5', 'torino', 'torino', 'names another Ford model: canonical_models 2fc9345e-4fc3-4cb7-922c-98b22d1cbee6 (Torino), not Fairlane', 'agent:lane-listings', NULL, NULL, NULL),
  ('dce29435-20b0-4557-8bd1-9d014293882d', '8n tractor', '8n tractor', 'names another Ford model: canonical_models 00000000-0000-4000-f000-000000000747 (8N Tractor), not Model T', 'agent:lane-listings', NULL, NULL, NULL),
  ('fb4c51cd-2447-4979-9757-739c8bc91133', '8n tractor', '8n tractor', 'names another Ford model: canonical_models 00000000-0000-4000-f000-000000000747 (8N Tractor), not Model T', 'agent:lane-listings', NULL, NULL, NULL),
  ('a544428b-acfc-4de2-afb3-5dbb81e6f8a6', 'f 750', 'f 750', 'its own truck, not an F-550', 'agent:ford-truck-aliases', NULL, NULL, NULL),
  ('a544428b-acfc-4de2-afb3-5dbb81e6f8a6', 'f650', 'f650', 'its own truck, not an F-550', 'agent:ford-truck-aliases', NULL, NULL, NULL),
  ('6e7b3250-2fc9-4a76-9ab5-e2161d1729dd', 'e450', 'e450', 'its own van, not a Deluxe', 'agent:ford-truck-aliases', NULL, NULL, NULL),
  ('6e7b3250-2fc9-4a76-9ab5-e2161d1729dd', 'f600', 'f600', 'its own truck, not a Deluxe', 'agent:ford-truck-aliases', NULL, NULL, NULL),
  ('6e7b3250-2fc9-4a76-9ab5-e2161d1729dd', 'f', 'f', 'one letter, found inside most model text', 'agent:ford-truck-aliases', NULL, NULL, NULL),
  ('aeb8f291-0017-4151-add0-bab7e131dc0a', 'pa', 'pa', 'the P-type Midget, its own car', 'agent:alias-whole-word', NULL, NULL, NULL),
  ('aeb8f291-0017-4151-add0-bab7e131dc0a', 'ta', 'ta', 'the T-type before the TC, its own car', 'agent:alias-whole-word', NULL, NULL, NULL),
  ('aeb8f291-0017-4151-add0-bab7e131dc0a', 'tb', 'tb', 'the T-type before the TC, its own car', 'agent:alias-whole-word', NULL, NULL, NULL);
INSERT INTO public.canonical_generic_words VALUES
  ('car', 'false pair in the statement subject resolver (ta-labor 2026-11-25): ''my BMW car'' resolved to BMW 3 Series'),
  ('project', 'false pair (ta-labor 2026-11-25): ''my BMW project'' resolved through an alias on 14 models'),
  ('motor', 'false pair (ta-labor 2026-11-25): a generic noun aliased on 6 motorcycle and truck models'),
  ('engine', 'false pair (ta-labor 2026-11-25): a generic noun aliased on 3 models'),
  ('touring', 'false pair (ta-labor 2026-11-25): a body style word aliased on 14 models of different makes'),
  ('junior', 'false pair (ta-labor 2026-11-25): aliased on 7 models; a Porsche Junior is a tractor, not a 356'),
  ('bat', 'false pair (ta-labor 2026-11-25): the auction site abbreviation aliased on one model'),
  ('speed', 'false pair (ta-labor 2026-11-25): aliased on a Land Rover model not named Speed');
CREATE OR REPLACE FUNCTION public.normalize_vehicle_model(p_make text, p_raw_model text, p_year integer DEFAULT NULL::integer)
 RETURNS TABLE(canonical_model text, canonical_series text, generation text, confidence integer)
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  cleaned_model TEXT;
  bare_model TEXT;
  v_canonical_model TEXT;
  v_canonical_series TEXT;
  v_generation TEXT;
  v_confidence INT := 0;
  v_exact_make boolean := p_make IS NOT NULL
    AND position('%' IN p_make) = 0
    AND position('_' IN p_make) = 0
    AND position('\' IN p_make) = 0;
  -- Preserve the separately held GM truck lookup decisions and unqualified make requests.
  v_repaired_rules boolean := p_make IS NOT NULL
    AND lower(p_make) NOT IN ('chevrolet','gmc')
    AND position('%' IN p_make)=0 AND position('_' IN p_make)=0;
BEGIN
  IF p_raw_model IS NULL OR btrim(p_raw_model) = '' THEN
    RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
    RETURN;
  END IF;

  -- Clean the input: lowercase, trim, remove common junk
  cleaned_model := LOWER(TRIM(p_raw_model));
  -- Remove location suffixes like "in Roseville, California"
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+in\s+[a-z]+.*$', '', 'i');
  -- Remove common noise words
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+(truck|vehicle|car|for sale)$', '', 'i');
  -- Normalize spaces
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+', ' ', 'g');
  bare_model := REGEXP_REPLACE(cleaned_model, '[^a-z0-9]', '', 'g');

  -- No LIMIT 1 below leaves a tie to the order rows are stored in. Equal matches go to the row whose own name is written
  -- in the text ("e350" is E-350, not Econoline; "custom" is a trim word, so it never counts as a name), then to the
  -- name whose alias is longest, then written first. Of several rows with one name: one whose generation has known years, one
  -- that claims no generation, one with a series. A generation with known years is given only to a car of those years; where
  -- an older one was still sold (through generation_wording_to), only if the text fits generation_wording.
  -- Try exact alias match first (sargable lower(make) when p_make has no LIKE wildcards)
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE lower(cm.make) = lower(p_make)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
    ORDER BY (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             cm.year_start IS NULL, length(cm.canonical_model) DESC, coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
    ORDER BY (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             cm.year_start IS NULL, length(cm.canonical_model) DESC, coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- Partial aliases are literal; adjacent digits cannot turn130 into1300 or911 into9110.
  -- Rank what actually matched, rather than an unrelated display-name length.
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length,
        (array_agg(position(alias IN cleaned_model) ORDER BY length(alias) DESC, position(alias IN cleaned_model)))[1] AS alias_at
      FROM unnest(cm.aliases) alias
      -- An alias is a word: "ti" is not in Competition, nor "cr" in CRF. One that holds the model's own name of 3 or more characters may run on (Continental GTC).
      WHERE alias <> '' AND position(alias IN cleaned_model) > 0
        AND ((length(cm.canonical_model) > 2 AND position(lower(cm.canonical_model) IN alias) > 0) OR cleaned_model ~ (CASE WHEN left(alias,1) ~ '[a-z]' THEN '(?<![a-z])' ELSE '' END
             || regexp_replace(alias, '([^a-z0-9 ])', '\\\1', 'g') || CASE WHEN right(alias,1) ~ '[a-z]' THEN '(?![a-z])' ELSE '' END))
        AND (NOT v_repaired_rules OR ((left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]')))
    ) matched
    WHERE lower(cm.make) = lower(p_make)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
    ORDER BY CASE WHEN v_repaired_rules THEN matched.alias_length ELSE length(cm.canonical_model) END DESC,
             length(cm.canonical_model) DESC,
             (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             max(matched.alias_length) OVER (PARTITION BY cm.canonical_model) DESC,
             min(matched.alias_at) OVER (PARTITION BY cm.canonical_model), coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length,
        (array_agg(position(alias IN cleaned_model) ORDER BY length(alias) DESC, position(alias IN cleaned_model)))[1] AS alias_at
      FROM unnest(cm.aliases) alias
      -- An alias is a word: "ti" is not in Competition, nor "cr" in CRF. One that holds the model's own name of 3 or more characters may run on (Continental GTC).
      WHERE alias <> '' AND position(alias IN cleaned_model) > 0
        AND ((length(cm.canonical_model) > 2 AND position(lower(cm.canonical_model) IN alias) > 0) OR cleaned_model ~ (CASE WHEN left(alias,1) ~ '[a-z]' THEN '(?<![a-z])' ELSE '' END
             || regexp_replace(alias, '([^a-z0-9 ])', '\\\1', 'g') || CASE WHEN right(alias,1) ~ '[a-z]' THEN '(?![a-z])' ELSE '' END))
        AND (NOT v_repaired_rules OR ((left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]')))
    ) matched
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
    ORDER BY CASE WHEN v_repaired_rules THEN matched.alias_length ELSE length(cm.canonical_model) END DESC,
             length(cm.canonical_model) DESC,
             (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             max(matched.alias_length) OVER (PARTITION BY cm.canonical_model) DESC,
             min(matched.alias_at) OVER (PARTITION BY cm.canonical_model), coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- Chevrolet and GMC rows with no year_start are skipped above. No year_start means the years are unknown, not that the
  -- car is outside them, so those rows are read here, once no row with a stated start fits. Their years cannot be checked,
  -- so they answer only to an alias that carries their own name, as whole words, and from name_from when that is known.
  -- A name that is only a number or a code ("3500", "C4") says too little without one. "Pickup" is also a body, so it comes last. Two different names that match equally well give no name.
  IF p_year IS NOT NULL AND lower(p_make) IN ('chevrolet','gmc') THEN
    WITH hit AS (
      SELECT cm.canonical_model AS m, cm.canonical_series AS s, cm.id, matched.whole,
        CASE WHEN p_year BETWEEN cm.generation_from AND cm.generation_to THEN cm.generation END AS g,
        rank() OVER (ORDER BY matched.whole DESC, cm.canonical_model ~* '^pickup$', length(cm.canonical_model) DESC, matched.alias_length DESC) AS place
      FROM canonical_models cm
      CROSS JOIN LATERAL (
        SELECT max(length(alias)) AS alias_length, bool_or(alias = cleaned_model) AS whole FROM unnest(cm.aliases) alias
        WHERE alias <> '' AND position(alias IN cleaned_model) > 0
          AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN regexp_replace(alias, '[^a-z0-9]', '', 'g')) > 0
          AND cleaned_model ~ ('(?<![a-z0-9])' || regexp_replace(alias, '([^a-z0-9 ])', '\\\1', 'g') || '(?![a-z0-9])')
      ) matched
      WHERE lower(cm.make) = lower(p_make) AND cm.year_start IS NULL AND matched.alias_length IS NOT NULL
        AND (cm.year_end IS NULL OR cm.year_end >= p_year) AND CASE WHEN cm.name_from IS NULL THEN cm.canonical_model !~* '^[a-z]?[0-9][0-9a-z/]*$' ELSE cm.name_from <= p_year END
    )
    SELECT min(m), (array_agg(s ORDER BY s IS NULL, id))[1], (array_agg(g ORDER BY g IS NULL, id))[1], CASE WHEN bool_or(whole) THEN 100 ELSE 75 END
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM hit WHERE place = 1 HAVING count(DISTINCT m) = 1;
    IF v_canonical_model IS NOT NULL THEN
      RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
      RETURN;
    END IF;
  END IF;

  -- No match found
  RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
END;
$function$;
CREATE OR REPLACE FUNCTION public.canonical_models_alias_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE a text;
BEGIN
  IF NEW.aliases IS NULL THEN RETURN NEW; END IF;
  FOREACH a IN ARRAY NEW.aliases LOOP
    IF lower(btrim(a)) <> lower(btrim(coalesce(NEW.canonical_model, ''))) AND EXISTS (
         SELECT 1 FROM public.canonical_generic_words g WHERE g.word = lower(btrim(a))) THEN
      RAISE EXCEPTION 'canonical_models: alias % is a generic word (canonical_generic_words), not a name of model %', a, NEW.id;
    END IF;
    IF TG_OP = 'UPDATE' AND EXISTS (
         SELECT 1 FROM public.canonical_model_alias_retirements r
          WHERE r.model_id = NEW.id AND lower(btrim(r.alias)) = lower(btrim(a)) AND r.restored_at IS NULL) THEN
      RAISE EXCEPTION 'canonical_models: alias % of model % is retired (canonical_model_alias_retirements); restore it with canonical_model_alias_restore', a, NEW.id;
    END IF;
  END LOOP;
  RETURN NEW;
END
$function$
;
CREATE OR REPLACE FUNCTION public.canonical_models_name_collision_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE hit text;
BEGIN
  SELECT x INTO hit FROM unnest(coalesce(NEW.aliases, '{}'::text[])) x
   WHERE lower(btrim(x)) <> lower(btrim(NEW.canonical_model))
     AND EXISTS (SELECT 1 FROM public.canonical_models b
                  WHERE b.id <> NEW.id AND lower(btrim(b.make)) = lower(btrim(NEW.make))
                    AND lower(btrim(b.canonical_model)) = lower(btrim(x)))
     AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                      WHERE r.model_id = NEW.id AND r.restored_at IS NOT NULL AND r.word = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: alias % of % % names another % model row; that model is matched by its own row',
      hit, NEW.make, NEW.canonical_model, NEW.make;
  END IF;
  SELECT a.canonical_model INTO hit FROM public.canonical_models a, unnest(a.aliases) x
   WHERE a.id <> NEW.id AND lower(btrim(a.make)) = lower(btrim(NEW.make))
     AND lower(btrim(x)) = lower(btrim(NEW.canonical_model))
     AND lower(btrim(a.canonical_model)) <> lower(btrim(NEW.canonical_model))
     AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                      WHERE r.model_id = a.id AND r.restored_at IS NOT NULL AND r.word = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: % % is an alias of % %; retire it there first (canonical_model_alias_retirements)',
      NEW.make, NEW.canonical_model, NEW.make, hit;
  END IF;
  RETURN NEW;
END
$function$
;
CREATE TRIGGER canonical_models_alias_guard BEFORE INSERT OR UPDATE OF aliases, canonical_model ON public.canonical_models FOR EACH ROW EXECUTE FUNCTION canonical_models_alias_guard();
CREATE TRIGGER canonical_models_name_collision_guard BEFORE INSERT OR UPDATE OF aliases, canonical_model, make ON public.canonical_models FOR EACH ROW EXECUTE FUNCTION canonical_models_name_collision_guard();
CREATE TEMP VIEW rows_now AS SELECT id, make, canonical_model, canonical_series, year_start, year_end, generation, yields_to, name_from, name_source, notes,
  ARRAY(SELECT x FROM unnest(aliases) x ORDER BY x) AS aliases FROM public.canonical_models;
CREATE TEMP TABLE before_rows AS SELECT * FROM rows_now;
-- Every distinct advert text that changes, with its name before and its name and series after ("-" is no name).
CREATE TEMP TABLE cases(mk text, t text, y int, was text, want text, series text);
INSERT INTO cases VALUES
  ('Ford', 'Crestline', 1950, 'Galaxie', '-', NULL),
  ('Ford', 'Crestline', 1951, 'Galaxie', '-', NULL),
  ('Ford', 'Crestline 2 Door Sedan', 1951, 'Galaxie', '-', NULL),
  ('Ford', 'Crestline Victoria', 1951, 'Galaxie', 'Victoria', NULL),
  ('Ford', 'Crestline', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Convertible', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Convertible Conversion', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Country Squire', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Custom 2 Door Coupe', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Sunliner Convertible', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'crestline victoria', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Victoria', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Victoria Coupe', 1952, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'convertible Sunliner classic', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'CRESTLINE', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline 2-door Sedan', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline 3', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Skyliner', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Sunliner', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Sunliner 13', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Sunliner 3-Speed', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Sunliner Indy 500 Pace Car Edition', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Victoria', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Victoria 2 Door Hardtop', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline VICTORIA 2DR', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Sunliner', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'SUNLINER', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Sunliner Convertible', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Sunliner Pace Car', 1953, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'CRESLINE SKYLINER', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'CRESTLINE', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Custom 2 Door Coupe', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Custom Coupe', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'CRESTLINE CVTBLE', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Fordor Sedan', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'CRESTLINE GLASS TOP RESTOMOD', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'CRESTLINE SKYLINE', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'crestline skyliner', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Skyliner', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Skyliner 2 Door Hardtop', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Skyliner Coupe', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Skyliner Custom Hardtop', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Skyliner Glass', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'CRESTLINE SKYLINER VICTORIA', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Sunliner', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'CRESTLINE SUNLINER', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Sunliner Convertible', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Sunliner Convertible 3-Speed', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Victoria', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Crestline Victoria Coupe', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'crestline victoria with kom-pak sportsman trailer', 1954, 'Sportsman', 'Crestline', 'Full-Size'),
  ('Ford', 'Skyliner', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'SKYLINER', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Skyliner 2 Door Hardtop', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Sunliner', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'SUNLINER', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Sunliner and Crestline', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Sunliner Convertible', 1954, 'Galaxie', 'Crestline', 'Full-Size'),
  ('Ford', 'Fairlane Skyliner Needs Your Help!', 1955, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner', 1955, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'FAIRLANE SUNLINER', 1955, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner 3-Speed', 1955, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'fairlane sunliner convertible', 1955, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner Convertible', 1955, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'fairline sunliner', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SKYLINER', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'sunliner', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SUNLINER', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'sunliner convertible', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner Convertible', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SUNLINER CVTBLE', 1955, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner', 1956, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'fairlane sunliner convertible', 1956, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner Convertible', 1956, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner Custom Convertible', 1956, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'fairline sunliner', 1956, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner', 1956, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SUNLINER', 1956, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner 2 Door Convertible', 1956, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner Convertible', 1956, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner Custom 2 Door Convertible', 1956, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Skyliner', 1957, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Skyliner Retractable', 1957, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Skyliner Retractable 390', 1957, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner', 1957, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'fairlane sunliner convertible', 1957, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner Convertible', 1957, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'skyliner', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SKYLINER', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner Conversion: A Unique Edsel Retractable', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SKYLINER CVTBLE', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner Retractable', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner Retractable Hardtop', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SUNLINER', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SUNLINER CUSTOM CVTBLE', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner: Survived The Fire', 1957, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Crestline', 1958, 'Galaxie', '-', NULL),
  ('Ford', 'Fairlane Skyliner', 1958, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'FAIRLANE SKYLINER', 1958, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner Junior', 1958, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner', 1958, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SKYLINER', 1958, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner Retractable Hardtop', 1958, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner', 1958, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'fairlane skyliner', 1959, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'FAIRLANE SKYLINER', 1959, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'fairlane skyliner hardtop convertible', 1959, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Skyliner Retractable Hardtop', 1959, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Fairlane Sunliner', 1959, 'Fairlane', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner', 1959, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SKYLINER', 1959, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner Convertible', 1959, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner retractable', 1959, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner Retractable', 1959, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Skyliner Retractable Hardtop', 1959, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'Sunliner', 1959, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'sunliner retractable hardtop convertible', 1959, 'Galaxie', 'Fairlane', 'Full-Size'),
  ('Ford', 'SKYLINER', 1962, 'Galaxie', '-', NULL),
  ('Ford', 'Crestline-Style Furniture Set', NULL, 'Galaxie', 'Crestline', 'Full-Size'),
  ('MG', 'tb roadster', 1939, '-', 'TB', 'T-Series'),
  ('MG', 'TB Tickford', 1939, '-', 'TB', 'T-Series'),
  ('MG', 'TB Tickford Drophead Coupe', 1939, '-', 'TB', 'T-Series');
CREATE TEMP TABLE others AS SELECT mk, t, y, (public.normalize_vehicle_model(mk, t, y)).canonical_model AS was FROM (VALUES
  ('MG','TC',1948), ('MG','TD Roadster',1952), ('MG','TF 1500',1955), ('MG','MGB Roadster',1967), ('MG','TB',1950), ('MG','Midget TB',1967),
  ('Ford','Galaxie 500 Sunliner',1962), ('Ford','Galaxie Sunliner',1959), ('Ford','Fairlane 500 Galaxie Skyliner',1959), ('Ford','Skyliner Galaxie',1959),
  ('Ford','Sunliner',1960), ('Ford','Sunliner Convertible',1962), ('Ford','Fairlane 500 Skyliner',1957), ('Ford','Crown Victoria Skyliner',1955),
  ('Ford','Crestliner',1950), ('Ford','Starliner',1960), ('Ford','Ranch Wagon',1962), ('Ford','Country Squire',1955), ('Ford','Fairlane',1957),
  ('Ford','Victoria',1951), ('Ford','Customline',1953)) v(mk, t, y);
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT c.*, coalesce(f.canonical_model, '-') got FROM cases c LEFT JOIN LATERAL public.normalize_vehicle_model(c.mk, c.t, c.y) f ON true LOOP
    IF r.got <> r.was THEN RAISE EXCEPTION 'before: % % gives %, not %', r.t, r.y, r.got, r.was; END IF; END LOOP;
END $$;
\ir ../migrations/20261231007200_mg_tb_ford_crestline_rows.sql
CREATE TEMP TABLE after_rows AS SELECT * FROM rows_now;
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT c.*, coalesce(f.canonical_model, '-') got, f.canonical_series got_series FROM cases c LEFT JOIN LATERAL public.normalize_vehicle_model(c.mk, c.t, c.y) f ON true LOOP
    IF (r.got, r.got_series) IS DISTINCT FROM (r.want, r.series) THEN RAISE EXCEPTION 'after: % % gives % (%)', r.t, r.y, r.got, r.got_series; END IF; END LOOP;
  FOR r IN SELECT o.*, f.canonical_model now FROM others o LEFT JOIN LATERAL public.normalize_vehicle_model(o.mk, o.t, o.y) f ON true LOOP
    IF r.now IS DISTINCT FROM r.was THEN RAISE EXCEPTION 'another name changed: % % was %, now %', r.t, r.y, r.was, r.now; END IF; END LOOP;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements WHERE retired_by = 'agent:mg-tb-ford-crestline-rows') <> 6 THEN RAISE EXCEPTION 'expected 6 retirements'; END IF;
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || '{skyliner}' WHERE id = '942b234d-8082-4927-a233-cb97ec78952f';
    RAISE EXCEPTION 'a retired alias came back' USING ERRCODE = 'ZZ001';
  EXCEPTION WHEN raise_exception THEN NULL; END;
END $$;
\ir ../migrations/20261231007200_mg_tb_ford_crestline_rows.sql
DO $$ BEGIN
  IF EXISTS (SELECT * FROM rows_now EXCEPT SELECT * FROM after_rows) THEN RAISE EXCEPTION 'a second run changed a row'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements WHERE retired_by = 'agent:mg-tb-ford-crestline-rows') <> 6 THEN RAISE EXCEPTION 'a second run retired again'; END IF;
END $$;
\ir revert_20261231007200_mg_tb_ford_crestline_rows.sql
DO $$ BEGIN
  IF EXISTS (SELECT * FROM rows_now EXCEPT SELECT * FROM before_rows) OR EXISTS (SELECT * FROM before_rows EXCEPT SELECT * FROM rows_now) THEN RAISE EXCEPTION 'the revert did not restore the rows'; END IF;
END $$;
\ir ../migrations/20261231007200_mg_tb_ford_crestline_rows.sql
DO $$ BEGIN
  IF EXISTS (SELECT * FROM rows_now EXCEPT SELECT * FROM after_rows) THEN RAISE EXCEPTION 'applying after the revert differs'; END IF;
END $$;
\echo CONTRACT PASSED
