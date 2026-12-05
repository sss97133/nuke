-- A cited number can describe exports, sales or a package's production. Keep
-- the original source intact and qualify each reviewed revision independently.
CREATE TABLE public.card_production_rarity_scale (
  tier text PRIMARY KEY REFERENCES public.card_foil_parallels(tier),
  production_range int8range NOT NULL CHECK (NOT isempty(production_range) AND lower(production_range)>=1 AND NOT lower_inf(production_range)),
  mark_key text NOT NULL UNIQUE,
  mark_description text NOT NULL,
  EXCLUDE USING gist (production_range WITH &&)
);
INSERT INTO public.card_production_rarity_scale(tier,production_range,mark_key,mark_description) VALUES
  ('one_off','[1,2)','gold_rosette_one','Single 1 in a gold rosette'),
  ('grail','[2,100)','three_gold_stars','Three gold stars'),
  ('ultra','[100,1000)','two_silver_stars','Two silver stars'),
  ('rare','[1000,10000)','star','One star'),
  ('uncommon','[10000,100000)','diamond','One diamond'),
  ('common','[100000,)','dot','One dot');
ALTER TABLE public.card_production_rarity_scale ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.card_production_rarity_scale FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.card_production_rarity_scale TO anon,authenticated,service_role;
CREATE POLICY read_production_scale ON public.card_production_rarity_scale FOR SELECT USING (true);
COMMENT ON TABLE public.card_production_rarity_scale IS
  'Production-specific marks and exclusive count intervals. Unknown counts have no mark. Foil finishes and market dress are independent.';

CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE private.card_production_scope_reviews (
  production_row_id uuid NOT NULL REFERENCES public.vehicle_production_data(id),
  source_revision text NOT NULL CHECK (source_revision ~ '^[0-9a-f]{64}$'),
  make_id uuid NOT NULL REFERENCES public.canonical_makes(id),
  model_key text NOT NULL, model_year integer NOT NULL,
  measure text NOT NULL CHECK (measure IN ('production','exports','production_or_exports','sales','edition_units','cumulative_milestone','sales_or_imports')),
  period_kind text NOT NULL CHECK (period_kind IN ('model_year','calendar_year','cumulative_to_year')),
  geography text NOT NULL,
  geographic_gate text NOT NULL CHECK (geographic_gate IN ('as_reported','assembly_us','assembly_mx','us_scope_unresolved','market_unverified')),
  scope_kind text NOT NULL,
  disposition text NOT NULL CHECK (disposition IN ('eligible','reference')),
  variant_labels text[] NOT NULL DEFAULT '{}',
  required_body text,
  uncertainty text NOT NULL,
  reviewed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(production_row_id,source_revision),
  CHECK (disposition <> 'eligible' OR (measure='production' AND period_kind='model_year' AND scope_kind IN ('model','variant','body'))),
  CHECK (disposition <> 'eligible' OR scope_kind <> 'variant' OR cardinality(variant_labels)>0)
);
CREATE INDEX card_production_scope_family ON private.card_production_scope_reviews(make_id,model_year,model_key);
ALTER TABLE private.card_production_scope_reviews ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.card_production_scope_reviews FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON private.card_production_scope_reviews TO anon,authenticated,service_role;
CREATE POLICY scope_reader ON private.card_production_scope_reviews FOR SELECT TO anon,authenticated,service_role USING(true);
COMMENT ON TABLE private.card_production_scope_reviews IS
  'Reviewed meaning of a cited vehicle_production_data revision. A new or changed source must earn its own admission. The selection never parses source prose to determine applicability.';

CREATE FUNCTION private.card_production_revision(p public.vehicle_production_data)
RETURNS text LANGUAGE sql IMMUTABLE SECURITY INVOKER
RETURN encode(sha256(convert_to(jsonb_build_array(p.id,p.make,p.model,p.year,p.total_produced,p.rarity_reason,p.source_url,
                                                 p.trim_level,p.body_style,p.engine_option)::text,'UTF8')),'hex');
REVOKE ALL ON FUNCTION private.card_production_revision(public.vehicle_production_data) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.card_production_revision(public.vehicle_production_data) TO anon,authenticated,service_role;

-- The 321 retained cited, nonquarantined rows (259 distinct make/model/year
-- triples), reviewed 2026-12-05. A digest binds the year, count, configuration,
-- original scope wording and URL. Keep unqualified source rows as references.
WITH review(id,rev,make_key,model_key,yr,measure,period,geo,geo_gate,scope,disposition,variants,body,uncertainty) AS (
 VALUES
-- Buick Grand National
  ('0c8e0f5b-9c0b-4a9a-87d6-f75976576b5e'::uuid, '5c2ae92cfbfddf8435f9ec4d0b9b9cc3a59d65100c86156a9df5745b6c62f371', 'buick', 'grand national', 1982, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('55b3dbb0-c6d3-43ff-b986-dc8857f2263c'::uuid, '55a56c5a60632af7d2029ce1f3f7328f18103615e2dba38f8b8b3c284c45326c', 'buick', 'grand national', 1984, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('c75257d6-1bad-47a0-a0fb-23f86cb35bf7'::uuid, 'df65e203f820f52138b08fc014fc0a841a24d21e103602e6272e4c872e451f24', 'buick', 'grand national', 1985, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('3ce88cda-ca53-4b3d-84dc-1243c8cadc29'::uuid, '237aa8999c30f6bb5a510a89b4b35397a51f94a0bd9e50ac7691847d0e40a008', 'buick', 'grand national', 1986, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('42f81b55-2bba-4ade-9976-f86e2c1ab7ef'::uuid, '9d129e1817f81a98bdfa5ab0e0da1295afb630e2d51d536efbd493dd78a8025d', 'buick', 'grand national', 1987, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['gnx']::text[], NULL, 'reported'),
  ('08a0dcf7-c6a9-4947-868c-a6c3729236a1'::uuid, 'fade51bae5ba6c0937b3b839dff4b3cd6d6e9c515e4132ac91f5507873c6eb48', 'buick', 'grand national', 1987, 'production', 'model_year', 'United States', 'assembly_us', 'excludes_variant', 'reference', ARRAY['excludes GNX']::text[], NULL, 'reported'),
-- Cadillac Eldorado
  ('0a031a43-a397-4ae7-8999-4218da74fcec'::uuid, '463c148ec9dde0753d23e004c4108886090b4490f484587718ac1afcbee9bcc0', 'cadillac', 'eldorado', 1953, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('7a5426df-45f8-4f4d-981f-d2174b0be177'::uuid, 'd053b2bdf0c40dcbfda2a54121a138a9f41fc07224ee4375719da5584fda0a1c', 'cadillac', 'eldorado', 1954, 'production', 'model_year', 'not_stated', 'as_reported', 'body', 'eligible', ARRAY[]::text[], 'CONVERTIBLE', 'reported'),
  ('f9a72a00-c21b-459d-9d91-206f5eaab491'::uuid, '717c11e881f7b4cc000062503fc4d1fafe49eb224041df0ab993fa239fbbaf44', 'cadillac', 'eldorado', 1957, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['brougham','series 70']::text[], NULL, 'reported'),
  ('d59c541e-0e07-411c-8026-91290bf623a4'::uuid, '361d19ff0af4978d99ce3bb64f31c1ee46932e0e48696e03abeb8e9840f4de49', 'cadillac', 'eldorado', 1957, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['biarritz']::text[], 'CONVERTIBLE', 'reported'),
  ('0d3e0c82-5d80-4544-866d-7fd101dac5bc'::uuid, 'ced329e6b0e3b8c8487372316feaaee2b47e6237d4d788cee36d7f2fe50f5857', 'cadillac', 'eldorado', 1957, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['seville']::text[], 'COUPE', 'reported'),
  ('df7531db-34fc-4339-9c74-b607fd08c747'::uuid, 'f9dcebc231fc659c1df1bb3ea4a1b1620b91ad25c9dc23a93743540960eff679', 'cadillac', 'eldorado', 1958, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['brougham','series 70']::text[], NULL, 'reported'),
  ('d30e1f3c-3143-48ea-b7cf-287080b5eb58'::uuid, 'cd370c8bf9b78ce1700947106b767089367721e9971677a5e33df693a4c42d72', 'cadillac', 'eldorado', 1958, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['biarritz']::text[], 'CONVERTIBLE', 'reported'),
  ('d8ac80e1-d185-4d53-82c7-d0948cdc081c'::uuid, 'be5ffa2fc6bb5df0d3a13046b6f51d733ab54333d9723e15d5f5cf0e6a74f780', 'cadillac', 'eldorado', 1958, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['seville']::text[], 'COUPE', 'reported'),
  ('11c1aa60-f501-4c81-a08c-2fe85256c63f'::uuid, '3ebe06d2f824139bbd4adca13442343f696e3e476b92a5cd0ee43363a42e5bfb', 'cadillac', 'eldorado', 1959, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['seville']::text[], 'COUPE', 'reported'),
  ('230f4e4c-c3e4-4b4d-9546-31c86e2f4772'::uuid, '6fb4b26b9d819a4e1f05a399f2a18d4b184398728e57825ddcaa6710a0ce179a', 'cadillac', 'eldorado', 1959, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['biarritz']::text[], 'CONVERTIBLE', 'reported'),
  ('9480a299-6894-4323-87f9-85c1bfb8ee1d'::uuid, '35f7927f1603b50a01e4f2205bec6878bae3ff805ad1c7b664b85d1ba2232e73', 'cadillac', 'eldorado', 1960, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['seville']::text[], 'COUPE', 'reported'),
  ('e39e9f71-00ff-459d-832a-0470093a03d7'::uuid, '1749d1d25b51ea3418b1c12fa9bc5aaf65f5807367d046c311574ad175e23e08', 'cadillac', 'eldorado', 1960, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['biarritz']::text[], 'CONVERTIBLE', 'reported'),
  ('ed797198-f8cf-4922-b061-7a4d4187d3a9'::uuid, 'd62491dcc7cb0fbe23c28fb497b8926bd217f77c178d1b2c84c7bf494bedb37b', 'cadillac', 'eldorado', 1961, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('3e4d9769-828e-42c9-8fe4-f255d740dba4'::uuid, 'd0c9182dcd3190eff9cbe9cd069d4f8a72eeedd382d363ec91cd8c69df557f4b', 'cadillac', 'eldorado', 1963, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('396391ec-90f7-454b-86ca-ae9753ae5990'::uuid, 'f053564280f4e18c5b016b412e9eadcab3d816aa109c49a3b92318a28fe2d420', 'cadillac', 'eldorado', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'body', 'eligible', ARRAY[]::text[], 'HARDTOP', 'reported'),
  ('28194d79-9219-462f-a340-f71b99e52097'::uuid, '7f3fa7bf1502d43d44abb672e54c5235047ca756e81a6fd6c9ef37864ea7ec82', 'cadillac', 'eldorado', 1976, 'production', 'model_year', 'not_stated', 'as_reported', 'body', 'eligible', ARRAY[]::text[], 'CONVERTIBLE', 'reported'),
-- Chevrolet Bel Air
  ('c5e855da-a84d-4d2e-bd63-a7e3fcb0d5d7'::uuid, '95f97ab4a1b7e224aa19871cf63a8cc8c17de7b450adec83e0e7950ec212a670', 'chevrolet', 'bel air', 1955, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'variant', 'eligible', ARRAY['nomad']::text[], 'WAGON', 'reported'),
  ('f3d4f59d-c1f2-4206-88e0-f73b540f43ff'::uuid, '6d7f1ffc832af49fdb46c3058a95092db3025237201729fd1ec72e7be34d61b3', 'chevrolet', 'bel air', 1955, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'body', 'eligible', ARRAY[]::text[], 'CONVERTIBLE', 'reported'),
  ('37d31c88-1c84-4a9f-9b6b-ec1caac39b41'::uuid, 'e715bdd58fe246a23330e61282155b3b1a93e6be027e4fd4f698820a7fb81cc4', 'chevrolet', 'bel air', 1956, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'variant', 'eligible', ARRAY['nomad']::text[], 'WAGON', 'reported'),
  ('dcefabe5-0285-4302-aec6-c0e1dcc2fd5b'::uuid, '30c4a60d682df96f502e31859f5d31586c2d4bb6c872ea441d176516ca4a5982', 'chevrolet', 'bel air', 1956, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('40049e61-95dc-48ba-9fc5-34f41478d903'::uuid, '1b63367c216b58932e3752eb93b9a2506c2dbd9c0fae5677c698b099c9550cf2', 'chevrolet', 'bel air', 1957, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'variant', 'eligible', ARRAY['nomad']::text[], 'WAGON', 'reported'),
  ('198059ec-3211-4896-91dc-f1ca14830ff0'::uuid, 'd69e582a2f1a7d07594c4338a4d841bf3c2b04100a74d0dcedfd2ae3ee9cb0a5', 'chevrolet', 'bel air', 1957, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'body', 'eligible', ARRAY[]::text[], 'CONVERTIBLE', 'reported'),
  ('5dd27db8-c8fb-4964-88ee-ffd75697e1e2'::uuid, '91ebfe075ec52edcb4a2e67eaccf7a5e947bc73ab1d31436af69ce7a4dc36b0e', 'chevrolet', 'bel air', 1957, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'body_configuration', 'reference', ARRAY[]::text[], '2-door hardtop Sport Coupe', 'reported'),
  ('0bce0ef9-4195-462a-ac7a-bae0d4c7c0c0'::uuid, '5af02f111f0517506049e550f33282d4fde43042c710bf2a5c5b9165f843556f', 'chevrolet', 'bel air', 1959, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Chevrolet C10
  ('d02ca64f-cf53-4bf6-a30c-dc871bf1976e'::uuid, '6945c5d7b2171b4e1b98b8e5e976fe715182052863611713017e5a17831104a4', 'chevrolet', 'c10', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'drivetrain', 'reference', ARRAY['half-ton 4x2']::text[], NULL, 'reported'),
  ('dad272e9-9859-46d8-9ebc-7636c41b3cbb'::uuid, '5b172e18caa6e2d703175532df78460093f85cfa941dbfbf2d040e877331dd80', 'chevrolet', 'c10', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'drivetrain', 'reference', ARRAY['half-ton 4x2']::text[], NULL, 'reported'),
  ('e7ca5b00-01e3-4942-ae12-65f319324559'::uuid, 'c486e3a5143f691931a665822b5857f8dafdd458c2e8e69b23f9cd0ebc7e01e4', 'chevrolet', 'c10', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'drivetrain', 'reference', ARRAY['half-ton 4x2']::text[], NULL, 'reported'),
  ('50dbaeec-5574-427a-b3bb-2430a6f7062a'::uuid, '0ac30adf8685710b49b8a512a1fc011db583c2514117b92b5cf11e906da7bbd4', 'chevrolet', 'c10', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'drivetrain', 'reference', ARRAY['half-ton 4x2']::text[], NULL, 'source_transcription'),
  ('06d56f72-7573-493c-b949-3f804ca9abba'::uuid, 'd504e9499f2dd2449ad59424d2d59dbd62175eaec47048e4f921e5a80eff3eff', 'chevrolet', 'c10', 1971, 'production', 'model_year', 'not_stated', 'as_reported', 'drivetrain', 'reference', ARRAY['half-ton 4x2']::text[], NULL, 'reported'),
  ('6f86668d-b4fc-4ef0-8507-9f2a52f93f68'::uuid, '69c9ac6ab5989bdbc5a29c37ef531d133f09097ad05242cb7288d92e1689b106', 'chevrolet', 'c10', 1972, 'production', 'model_year', 'not_stated', 'as_reported', 'drivetrain', 'reference', ARRAY['half-ton 4x2']::text[], NULL, 'reported'),
-- Chevrolet Camaro
  ('2c803833-c8ae-4f05-aeb7-4baa78bc1fc2'::uuid, 'c34ca87e69bf8d3af618febe06b86a25ade9463dca8e1d9250af2a2969bf9a60', 'chevrolet', 'camaro', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('da0b08ef-8fbb-41b2-ad21-55b8c6ac4694'::uuid, '2fb22211b1df254556a85295d200f9780037e20f84fc7cbac9ed06e7352cd5ac', 'chevrolet', 'camaro', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('1eaced60-1242-4354-82bd-4b604ef7270c'::uuid, '8bf5dec5037450a266715b9539532631e5a6e94af8792b70e1ddb67e09ea66c5', 'chevrolet', 'camaro', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('2236decf-b9fb-4492-bf34-c8fb7f63c109'::uuid, '65dbb81b18e74a15c93742ddb18a6d1cb47e430787fa8d1b4ed0cd527f289ff2', 'chevrolet', 'camaro', 1970, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('14a2d653-fc6a-4b3f-b11c-82de0d33f657'::uuid, 'cb3d1c587190a91ecb747d41c07216494a331b7fb462e51f1876e632c0d476d8', 'chevrolet', 'camaro', 1971, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('749110ef-3e5c-4fa2-b110-f970094d0365'::uuid, 'e525e78eed40ec51756eca646f15ac5f7aedc4486897e633a0f6ffbcfb8efef9', 'chevrolet', 'camaro', 1972, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
  ('0b19bf85-9e91-4c51-9e11-62e53414154b'::uuid, 'ef1732ef93e0399462225c661a3ee0fb6acbb84c9c9ae0a88853f37176308b83', 'chevrolet', 'camaro', 1973, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('36d33106-664d-4149-b4cd-22403b917ed4'::uuid, 'aec9c8524f8ccf219ad5b4186c6597803b28f1ef2a197bc6e69abfd8cb77b79b', 'chevrolet', 'camaro', 1974, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['z28','z/28']::text[], NULL, 'reported'),
  ('0a111fed-08d0-4ab6-92e9-2145c20b6bfb'::uuid, '984d7ff04a6dc15f1dc060e9150b877c2d86e3277060a94ea69cdeb2b3d11942', 'chevrolet', 'camaro', 1974, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9ce4eb26-e443-4521-ae71-2454df045eab'::uuid, '445acad1a2c41a0382d5d087b33e7a49ca32a017cad7c26d7aa804d953c23736', 'chevrolet', 'camaro', 1975, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9a4d670a-4520-4b95-b5a3-372b3f083144'::uuid, 'c8544dd03ea8d64f22221659fe8815fb9c24dc410b7d7bb3d838a62b0416f562', 'chevrolet', 'camaro', 1976, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('b9c864f0-eaf8-4d0a-ab7f-da3df3708d3c'::uuid, 'ad8aa99b3cb248aad5353153c418b156f0b6aa887f89e941d132a4d938bd53c6', 'chevrolet', 'camaro', 1977, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('4d9c57d7-6017-42f5-ab6c-4eecca5aa372'::uuid, '658147d1882349799dd9b6899e67e0bc0b89a9397389fe1cef7e4a53f733d7d4', 'chevrolet', 'camaro', 1978, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['z28','z/28']::text[], NULL, 'reported'),
  ('4c7ab9d2-f917-44e5-9d7c-486686befefb'::uuid, '2de46233850b9f3729621c40ab81c0dcdae3ad1dedcc7fd9f4e9cf7abe48e550', 'chevrolet', 'camaro', 1978, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('aa1bce3b-e92a-4137-b066-f258ff39c94e'::uuid, 'ea0edb86b807e99481d13b20026aa8c27c45845997eeb6cb0f6951a64cd335ca', 'chevrolet', 'camaro', 1979, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
  ('47d31eeb-7157-4451-8e0a-453c56c08b4d'::uuid, '4dc9bc32688c7131144a1cf0e72a7546907e10da7cc787ef4f45d558016a43dd', 'chevrolet', 'camaro', 1980, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('53681861-fa69-4a47-879a-113f96f90ea8'::uuid, '739e333d2fb506653c62623b3b233c65159f40e83a09d02121cae93b0d9eddf1', 'chevrolet', 'camaro', 1981, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
-- Chevrolet Chevelle
  ('073c4b70-744a-48f7-9ea3-a55161d1289c'::uuid, '686a1cbf3f55fd100cc81148890450060a30f59e189207fafe04ef62ee14010b', 'chevrolet', 'chevelle', 1964, 'production', 'model_year', 'domestic and export', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('eae8cd02-7866-44af-a7f4-acd9ce848304'::uuid, 'd89a61091a9622b7f1ab755dae50882949fc14abdad38b10eb1d3b1c33a72ebd', 'chevrolet', 'chevelle', 1965, 'production', 'model_year', 'domestic and export', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('b7d84355-59f6-4b82-bac2-011976147918'::uuid, '98f97aabbcef861ab38827cbf3147aed0b337f023499cfb87054750679132ab9', 'chevrolet', 'chevelle', 1966, 'production', 'model_year', 'domestic and export', 'as_reported', 'variant', 'eligible', ARRAY['ss396','ss 396']::text[], NULL, 'reported'),
  ('70c05777-0086-4e29-b413-134cf7c82a6a'::uuid, '3e51bbbd82e221289e66610fe5442786ca516bf9f847f709c3ad080e092da686', 'chevrolet', 'chevelle', 1966, 'production', 'model_year', 'domestic and export', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('e2fdc6d6-577a-4d5a-b64a-8966312ea213'::uuid, '61f954086ab529d5bda34610d5c897d0409fd713e1c14de3cb18f834a19f1816', 'chevrolet', 'chevelle', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'reference', ARRAY['ss396','ss 396']::text[], NULL, 'source_disagreement'),
  ('977f61d1-cb02-44ed-b994-fa8c300dce02'::uuid, 'bbf0fc498f956ed77a87c77568de6da56fd023ca478fe5f351addb95807b307f', 'chevrolet', 'chevelle', 1967, 'production', 'model_year', 'domestic and export', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('8f240c24-7b8b-491c-95eb-4bf2f03e94d0'::uuid, '7076b5a680d4ba5f0422b63ee77ee63763b852318cceff9183aada65addc84f5', 'chevrolet', 'chevelle', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['SS396 including El Camino']::text[], NULL, 'reported'),
  ('24655b11-4bc6-4ea9-98f3-8b7bb535b3c4'::uuid, '1a62af39b9a7171fff6ae031917702e31e8587b3d9225b83f0ec6530747da851', 'chevrolet', 'chevelle', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('effe914a-deff-400d-890c-725b1720e063'::uuid, '41d6ded76d6b50ec9323002d13fae21cf0973f052afcf9a8278365712a478dff', 'chevrolet', 'chevelle', 1969, 'production', 'model_year', 'domestic and export', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('42232977-6c8b-44cd-bbe5-1c7ab3a2a645'::uuid, 'e365fae19fe49ec3d4237751e2c2180521b8dd9bfbadee905e1fe6796fb3e9ef', 'chevrolet', 'chevelle', 1969, 'production', 'model_year', 'domestic and export', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('194f048d-ea5c-448b-be24-f4c1eb82c41d'::uuid, 'c6691d944a7aaa62d13086f419a752cd6b7c278bedf0fe07bbe530cbd0663f8d', 'chevrolet', 'chevelle', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'option', 'reference', ARRAY['option or engine evidence required']::text[], NULL, 'reported'),
  ('324ed722-103e-4a2c-b3c9-b98031dd992c'::uuid, '2393e48ab6095b6c356bd99389bfd08a8ab8ceb196efd4449bc5784b1895d973', 'chevrolet', 'chevelle', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'option', 'reference', ARRAY['option or engine evidence required']::text[], NULL, 'reported'),
  ('b7c4952c-b842-47ea-957f-01677ee3bb8b'::uuid, 'd17b05f65367311020dda792228ec2609e6a10696ddd430d12c298af44e03df2', 'chevrolet', 'chevelle', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'option', 'reference', ARRAY['option or engine evidence required']::text[], NULL, 'reported'),
  ('b0f7e38c-a5fe-419b-95cb-d53fd7be5b4c'::uuid, '6a00e01a4da82ab683a0387efce070674469c6b27626df696ac588ade2a13ed9', 'chevrolet', 'chevelle', 1970, 'production', 'model_year', 'domestic and export', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('de64a4f6-fb38-4262-8f7f-44b44a62e636'::uuid, 'bc96aee7339c2c9606fdf8c13836fc9bd7cf7af97bbd1d744587cd157f6136ee', 'chevrolet', 'chevelle', 1971, 'production', 'model_year', 'not_stated', 'as_reported', 'option', 'reference', ARRAY['option or engine evidence required']::text[], NULL, 'reported'),
  ('120173c9-f112-4b1d-b265-738c629d05df'::uuid, 'f376ea2516a49fd424ddc91a09d9c63ce6599cc65904a7dc292483a3998c2c1d', 'chevrolet', 'chevelle', 1971, 'production', 'model_year', 'domestic and export', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('b2929aa8-3baf-40ff-b9ca-318876ad21fe'::uuid, 'fbc52a8a74be0a6f9f0f4314c807213f1bf2989864e0807f1cb59169c5011aba', 'chevrolet', 'chevelle', 1972, 'production', 'model_year', 'not_stated', 'as_reported', 'option', 'reference', ARRAY['option or engine evidence required']::text[], NULL, 'reported'),
-- Chevrolet Chevelle SS
  ('901fe692-ad09-4750-ab6d-851274c40342'::uuid, 'e26f79dacd8aa6589973487de317610f3d2b7caead777a634b6e29252a3f5624', 'chevrolet', 'chevelle', 1965, 'production', 'model_year', 'not_stated', 'as_reported', 'option', 'reference', ARRAY['RPO Z16']::text[], NULL, 'disputed_unit'),
  ('606e8d85-3219-49a8-9ce0-94ab08c7c9cd'::uuid, 'fe8ce5c215abbb006b7b3392c5b054fbdd928495d25267edcc39cd52ac8b63c6', 'chevrolet', 'chevelle', 1966, 'production', 'model_year', 'domestic and export', 'as_reported', 'variant', 'eligible', ARRAY['ss396','ss 396']::text[], NULL, 'reported'),
  ('e12d4d0f-c6a3-40d1-846a-a0fe3e4faa99'::uuid, '0d02ab916233eab2bae831ae86b15e756e2aea84aa2f64542c6cded753070b92', 'chevrolet', 'chevelle', 1967, 'production', 'model_year', 'domestic and export', 'as_reported', 'variant', 'reference', ARRAY['ss396','ss 396']::text[], NULL, 'source_disagreement'),
  ('9d80851e-c793-482f-ad51-151038cafce6'::uuid, '3210b7eeddcc5bbd208d4cffb5ef789b6516ffb925e7d91196dd0a4f2e9c29f0', 'chevrolet', 'chevelle', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['SS option across multiple lines']::text[], NULL, 'reported'),
  ('4eb772c6-2be5-4be7-a1b0-4517a1eff321'::uuid, 'd7e70fd58f9419003237d3757503f45abe3670972d7cc253b4f01b8dbb6301c8', 'chevrolet', 'chevelle', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['SS option across multiple lines']::text[], NULL, 'reported'),
  ('9236eab8-6a1d-42ed-8630-a68be953a370'::uuid, '2fd583c7713875b96bfa18a3b0b67d70b6d900aef9c70fe1fb47cbf3654aff02', 'chevrolet', 'chevelle', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['SS option across multiple lines']::text[], NULL, 'reported'),
  ('a5420059-dbb5-4cf0-9eb0-a31d47e4849e'::uuid, '0885efff86a1a64cdc6a87f6d8dac28f74457a32e17d9db1964dd899c7173fd9', 'chevrolet', 'chevelle', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['SS option across multiple lines']::text[], NULL, 'reported'),
  ('19ce4133-29db-4a8f-a82e-faa946b6502b'::uuid, 'c3247e5d0ccd7560b52d832267d771445cca6a96a1cd67acb0fded358a8646a4', 'chevrolet', 'chevelle', 1971, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['SS option across multiple lines']::text[], NULL, 'reported'),
  ('83d050f7-a05f-48c5-93d1-cc56eb5f5189'::uuid, '476a7b72a06f7d0f91b536266e145ccc0b81f594af6944a862f049a177a29836', 'chevrolet', 'chevelle', 1972, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['SS option across multiple lines']::text[], NULL, 'reported'),
-- Chevrolet Corvette
  ('63b60485-19d2-43db-8c3c-48953d1e6fb4'::uuid, 'f5af7b4d02786763913bd4dd14d4c6726b7e9344ec2c5d53425a2b954626418e', 'chevrolet', 'corvette', 1953, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('ad826de2-8683-43ab-bb3e-63427fc99680'::uuid, '056a90dbe62ba0ed628f00fc1dd5d500a0f4f713480ded8ffccfa85d4dfd270d', 'chevrolet', 'corvette', 1954, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('b8752701-4a99-436f-a9b4-b47fe0d2180b'::uuid, '982b7bc0a1acf7e77d256eb0ee74485673ab226f7f2ff24e95fa0a557de14d1b', 'chevrolet', 'corvette', 1955, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('7362d87d-8c84-42fb-bfe2-dd916a97e2f3'::uuid, 'ab7a3f0c1481843ccc86e91b57952400a474e27d3148e08d8942d8c989585ace', 'chevrolet', 'corvette', 1957, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('6479994a-86d4-47d9-8541-2469c8034e5e'::uuid, '18e8a640ceca8a4629e644ad180e9beb3e3cd40910674337f225504e6a024951', 'chevrolet', 'corvette', 1963, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9778a011-bfe1-4b30-af17-80c9b3c722f3'::uuid, '723c39541aa0564ae6f89d14b21999ebb6720555e616477e6538b6bfbaa908fb', 'chevrolet', 'corvette', 1963, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('8cf9ac35-6684-4aef-bea7-2a4a59bf7730'::uuid, '75912e9120e44e61a0f5f5d44a74a1eb6dc85fc243fdd31496765b0d5741df56', 'chevrolet', 'corvette', 1965, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('7cf4236d-d4c3-42db-b916-1930a5bfc6ac'::uuid, '6690f571a093bdbd97a464d00d050c0a7b052d151a09e49d35fca08516d5eaeb', 'chevrolet', 'corvette', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('a8ac7e49-0852-4028-a5ba-6f8fffaaee4e'::uuid, 'a64b92c856c2464aa3952fbc4c508446c2ffa4a6a1e3cfea43c8da17e426b53b', 'chevrolet', 'corvette', 1967, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('2a3e3bd2-6aeb-46cb-a575-302e08e2c45b'::uuid, 'f405222e664fcca0dcdcdd8d834408a702676be428292794cd41d549299ae467', 'chevrolet', 'corvette', 1968, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('b49622c4-2873-4134-a1a8-6d2cdffc6afe'::uuid, '42948d5f7d669bbb8d99b21c012491eee935fe3003317e613bdefb46eb1ee73d', 'chevrolet', 'corvette', 1969, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('f9fa7321-211d-4f23-808f-2be0b1c4dcf3'::uuid, '3ac9f95a99ec7e3cff3495d5371ca56d0cca8f4ab4c8b3260657766a6b450797', 'chevrolet', 'corvette', 1970, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('51e905f5-59f8-49b2-bfae-37cf733016d7'::uuid, '1b39a692d9543bfdf8932e30ca6c465cf4715fceb2e0557e11ad7aea1dd199f2', 'chevrolet', 'corvette', 1978, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('8a793c68-1f0b-428b-8b6c-2790cbfaa2b0'::uuid, 'bd17d3c7dc7f6b99b24e37b7532a81c2db601a4a4f8d60a92c6349401b9ff4b6', 'chevrolet', 'corvette', 1982, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Chevrolet El Camino
  ('c33c45dd-e69d-40c4-8340-0d708ffb816e'::uuid, 'b6a8a85de98563c982b7f8d2cbf57da0514dee693447665af12924b1f52395f7', 'chevrolet', 'el camino', 1959, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('50a94277-59b0-4f75-a681-d7c0405585e0'::uuid, '005343770276d3b0775ba001eee9449961f43e28765ec934404e2d0f2024d22b', 'chevrolet', 'el camino', 1960, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9102dc54-f2a6-40e4-92cf-15f2bc3fbe1d'::uuid, '1c9311c7f3e399c9c8d544adb596615bc62988bdafe4a7fda68e1da124ad5caa', 'chevrolet', 'el camino', 1964, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9a5462bb-d580-4190-9266-211840811d63'::uuid, '430eeff1dea026d06407834e9bd924e10f7628f3b329e5081589aecb8628339a', 'chevrolet', 'el camino', 1965, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('0aef5385-2ff1-40af-84a7-30c4b4ef4d12'::uuid, 'e32ae1685c49e0d98c6cc8f13d8af63552c546b1fedf38487e3786abc12e459d', 'chevrolet', 'el camino', 1966, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('0276354f-d3b9-4c41-be14-fe44110be47c'::uuid, '9989abe5b34b1feeef779ebd79d4e8891f5c7a555e4bdc1d9cbc797e22d871c2', 'chevrolet', 'el camino', 1967, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('61259b8f-af5b-4557-bf32-5491d85089b6'::uuid, 'c8ec3e3c4dcfe732291e594353a153aed0eb6011a1148dac901899e96bd79575', 'chevrolet', 'el camino', 1968, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('4a971d20-4203-4436-a4a7-b6d207eb0e2c'::uuid, '3fad42c8b0c74d261eb5e8f863f85178d6d758a44eb018aaeb80e9c29b26e173', 'chevrolet', 'el camino', 1969, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('aba1eaf1-4d0b-45d2-af5e-9ad6ce6d04c0'::uuid, '3ec8308f32cd44c33b7dbe440f88b1ac9a1883f7e9fd91b8128d964cb165f9b9', 'chevrolet', 'el camino', 1970, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('1b848fef-ef75-454c-a49a-6e080ae99a7a'::uuid, '905034d5ee9d61f76a293875e92c148f2cf92a1195d91aeccf3e6655af7c69ce', 'chevrolet', 'el camino', 1971, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('955934fa-9510-4296-9020-d510bb8d3d6d'::uuid, 'f435d57ccf6825d5414f796d91fe9e376ff424a7c4f4163ea504c3c683c96a3d', 'chevrolet', 'el camino', 1972, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('524e8edf-589d-4d65-961d-e2b32eac5411'::uuid, '5734de6ce4e6447a635a03a708e1f3dc9c9d162306b4c02b2dd7674b78ed17f9', 'chevrolet', 'el camino', 1973, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('52f49788-981d-49f6-b232-e53414f2cd97'::uuid, '198f664860ce080fcf1189d6ef456f6c14ceff59f859f9bb9704e6eccdb07b8e', 'chevrolet', 'el camino', 1977, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('930975b3-01d4-4cd3-87ee-e528a81c1a56'::uuid, 'a56cf7416ae57fd583341986db3506da11511df0ccac6e0ed7ca0e83a65cd711', 'chevrolet', 'el camino', 1978, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('90b35d50-011d-4051-b152-4b7c056b58dc'::uuid, 'b12bad0f71d7eb343bc04122934efb6f29ba8c6d9d3b6281ca0d3fbf92e78b9b', 'chevrolet', 'el camino', 1987, 'production', 'model_year', 'Mexico', 'assembly_mx', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Chevrolet Impala
  ('0b0c606f-7461-4f21-80f0-b7e4cbc73854'::uuid, '66ee15c8dfcb9675507660f1f7718b4b040ee9c923da537ec8c0aee552dea1da', 'chevrolet', 'impala', 1958, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('7f3980b4-32e7-41e8-b4aa-1a5988b55b95'::uuid, '91dced661d73202738ca198d27796e4ec7cad8c8ccc726040f3126f9456546c7', 'chevrolet', 'impala', 1961, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('0c272b1c-61b8-4492-83fe-ce650b48ec64'::uuid, 'ce3c381b2e7d198a968aa83a4eca5e82df2fb6c73d4477e97878a8fedb1bb00f', 'chevrolet', 'impala', 1962, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('c7209933-5d8a-45ca-b5b1-7c9ed4711bc5'::uuid, 'bee77dbfc47fa31d5f0b75e0d6eb7533afbb81df79f9f984d41cb11fc3a6a955', 'chevrolet', 'impala', 1963, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('20483ef6-516a-4916-b308-2e767d94dc21'::uuid, '35b3734d645ad60393734a8a89f35930b2aeaa206c6dcc86a0ec602a26a09632', 'chevrolet', 'impala', 1964, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('d05d6dc7-c76d-493e-adf0-65f8009b9a5a'::uuid, '0a4a0f494175e7bae89ef85403c2ff2afa917160d7bf659ab23cb46c4460bac6', 'chevrolet', 'impala', 1964, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('63d38b8e-bc3f-46b7-8c29-1359c24d0e32'::uuid, '5bc9ee4a727009228718537290dd07b129f6eaabd64793b104e05fb15b0d5c95', 'chevrolet', 'impala', 1965, 'production', 'model_year', 'not_stated', 'as_reported', 'body_configuration', 'reference', ARRAY['SS coupe and convertible']::text[], NULL, 'reported'),
  ('3a56a93d-d118-4059-a778-fc8b0f2ae58b'::uuid, '3dc2501dd8b5aa09d96446e0b47e4c86e039561810a459d3da9f3d40d6dc2887', 'chevrolet', 'impala', 1966, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('9abb6a39-76b2-40b9-bdf8-ef08dbabf8b6'::uuid, '6aed855dcd9ff2079f71e00f4fa7a34d076b54c25d32603dabb3773e60183c4d', 'chevrolet', 'impala', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss427','ss 427','z24']::text[], NULL, 'reported'),
  ('d9d3cd19-ac3a-484d-94a1-b9c7368741c3'::uuid, '3c59600ec42d0995ed8beed53b3aff9436df5481642cce9aa62500464c131cb4', 'chevrolet', 'impala', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('17ead30c-4d67-4d0d-9990-85bdab1810da'::uuid, 'e412dad0904b1046fc4bd4cfc059b49f3f58c0a10b187e4f243e703972624108', 'chevrolet', 'impala', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss427','ss 427','z24']::text[], NULL, 'reported'),
  ('4b328cc4-2daf-4595-83f5-39febba4dbcf'::uuid, '69a3eaec0777767332f6bcab9dbdb8be48937b6c8365cab9fb4d411206a0bc0b', 'chevrolet', 'impala', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'reference', ARRAY['ss427','ss 427','z24']::text[], NULL, 'approximate'),
  ('d5cc02f4-3301-4374-b077-5d5afcf1c8e5'::uuid, '8e9b1069b54ff2c9e84da70d88e5e22eeb6d53eb4411bf5bdd1faed21c417052', 'chevrolet', 'impala', 1969, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'mixed_models', 'reference', ARRAY['includes Kingswood']::text[], NULL, 'reported'),
  ('0570a67c-1fcd-4ae1-b331-ac47d00035d7'::uuid, '1e6466a1cf542215c80c70e22940d9898a697ba41857d03a483a76b1417f822d', 'chevrolet', 'impala', 1970, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Chevrolet K5 Blazer
  ('9f1758c8-3111-40c8-88d3-de0a5f5e54f3'::uuid, '8ed857cdfd258a4b25e87783538c9aac35e69a3084deb4fb9d0d89f7e0820ae6', 'chevrolet', 'k5 blazer', 1969, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('18c355cb-871e-4a89-a20f-e732e76b80c3'::uuid, '495cb95d05987b86f60592c52be938fddd08088a87e6cb3025a967558c088e8c', 'chevrolet', 'k5 blazer', 1970, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
  ('8d83be0b-64d7-4797-a3a6-ba611951c04a'::uuid, '195d452118cb4551bd8d18bdb6b0d374205b0571de6a91e1e0db40b18073ecf7', 'chevrolet', 'k5 blazer', 1971, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
  ('b782b483-e54a-4e29-b002-8ad3e23fd776'::uuid, 'b15c30f0ff2fdaaec3ec128153cfbfb29d06de086a9900b28e4cf034533dc6d2', 'chevrolet', 'k5 blazer', 1972, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
  ('00012a80-a557-465e-b390-529745ac5819'::uuid, '7d2c150d2fed6d69ee7fc0ec34b6fea5d0a222b4789d25ab08838e0d412a316a', 'chevrolet', 'k5 blazer', 1973, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
  ('ed466b31-758a-4471-a5c8-1b78f90de59b'::uuid, 'dd28e53d2ef44eb38f33c4eec589f5ee1b5aff31287e29d25d2816b52709a79c', 'chevrolet', 'k5 blazer', 1976, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
  ('40bf7eba-85d5-4c92-a2ff-815c67b2b4e0'::uuid, '7b8d87273704ec3d6ec0b19e004139c4f6dce2d6d13d4655eebd8d77df6c43d5', 'chevrolet', 'k5 blazer', 1977, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
  ('2c30317d-c0f2-4da5-a1f0-d72fb14ba553'::uuid, '4efec32a9c603cbd477bf3091a545cf5c866a0db41ad220e14592e5d553d5924', 'chevrolet', 'k5 blazer', 1978, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
  ('e11d7a58-fe17-4817-af65-28c3f5fa6736'::uuid, '9a6bb7400b34b0cbb8fd52629f2d35c88990c95f4d05cd8b687cc5b5e2335997', 'chevrolet', 'k5 blazer', 1979, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
  ('36fc7c1e-b08d-47cc-b29f-3196e917435f'::uuid, '1a71fa7ce5adcd2b5122e2e69059787add3f788ef40ec88233267b7fa6800ca8', 'chevrolet', 'k5 blazer', 1991, 'production', 'model_year', 'United States', 'assembly_us', 'mixed_variants', 'reference', ARRAY['full-size Blazer all body styles']::text[], NULL, 'reported'),
-- Chevrolet Nova
  ('2cf7e8dd-4b4f-4520-9475-450cf303b351'::uuid, 'ce827ae6956dd65b2a1615749cfe12e347f92cc51ef203d30d1243dce355acf8', 'chevrolet', 'nova', 1962, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('a09aad32-2dcb-46d6-9ec4-54a386e56e9d'::uuid, 'c944e7089437b603a28abba50a4aa3c2e6fd42cf72aae5dfa3522eaf60fda091', 'chevrolet', 'nova', 1963, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('d4ef9ccf-1ac4-4738-8205-9a4aa281e818'::uuid, '0c13ffa074c4848cfeb5db1334566c762985374ea9e238841d58a8081ae81ecf', 'chevrolet', 'nova', 1963, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('4f969a80-65dc-4d6b-8282-b5772698c7bb'::uuid, '07c10c065ed1f8801c6528a0c1662a66fe3309f337a074f2adc09d38cc849577', 'chevrolet', 'nova', 1964, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('64336647-aee6-4a34-bf8c-7079220332a6'::uuid, '32e4d152574e24e1fdb4b8aff89caa2303e712368ff617567b177a36aaef2c25', 'chevrolet', 'nova', 1964, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('fa1d11d0-cadb-4958-a343-43afb9289208'::uuid, 'e8104c035f83a583512d53d99e1667314b15e0ea6d28f617f919fc863bd5e4b4', 'chevrolet', 'nova', 1966, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('abef5126-de21-4719-a140-35edf9090772'::uuid, '201005738d686d9cba55646ff118f07d37bee5d669ba21849fa53933c1726e2d', 'chevrolet', 'nova', 1966, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('2d7449e1-d4a3-4f8a-ae07-3f0fb8648dfb'::uuid, '880fc389adcf9215cfcbf8125fc24998eae69f3a1a0be2a5f871ac3e258d5633', 'chevrolet', 'nova', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('ea96d71a-464d-4b97-aca0-ba7600254824'::uuid, 'd5b6ff3b263dc69ac44d53a7ba642ef3c8be27819432a93bd50f230e287dffac', 'chevrolet', 'nova', 1968, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('f47e3f25-27b2-4fcd-ac17-dbb9e5df024e'::uuid, 'aaf828341524125c9221d8bb951356177b8c60bbe8ad51d47fb1dd843b8f541a', 'chevrolet', 'nova', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('0fb23272-b098-4190-b162-715fa0d227e7'::uuid, '465ddb8d1217755a7231b67a1e8e64c109f5198797fac6c10cba60602ce0f5fa', 'chevrolet', 'nova', 1969, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('ed6e0b48-12b0-494d-9c02-42d1afe9ed73'::uuid, 'ace8b6695ce2eac3f63eb0cd4d9a3a97872728b38fe8901579d82b09a195b09a', 'chevrolet', 'nova', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'option', 'reference', ARRAY['SS 350 or SS 396']::text[], NULL, 'reported'),
  ('a5e940d8-d3c1-44cd-a0da-da6ecf4dc290'::uuid, '185cffc74b3e2d3b09f09aef423c40245460663c16bfe168650713c7e8d711bd', 'chevrolet', 'nova', 1970, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
  ('339d84e8-9a00-484c-a453-09fd791a0abb'::uuid, '96ff009ee406f138deeb3d1cc84a1f86fd1a3a8f4a413790013371add6a4b7d4', 'chevrolet', 'nova', 1972, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], 'COUPE', 'reported'),
  ('221671be-a141-4132-99b1-330aad777e49'::uuid, '2e7b1c8278fc2c5a3b064d16a62db4611123c2f1ca0631557eaf1ded43fb5f24', 'chevrolet', 'nova', 1972, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('a8135682-1e61-48b9-8207-d461a8336baa'::uuid, '8cc5d7c945e283b36b681436df40b8a78d59451f157684dcf3ee2dd19a736840', 'chevrolet', 'nova', 1973, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('e624eaa9-d19b-4e48-9de2-d1a45c8b1f61'::uuid, '0f4621c7eaf1323b9221290519bda178674ac5024878445625c72fb7e61ae1ae', 'chevrolet', 'nova', 1973, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('7f690183-9a3d-4fbb-9778-6fa1985687cc'::uuid, '319245b7a663e41a275683eaae1fd350b579cd08156e19cbe737d2d9cbde96aa', 'chevrolet', 'nova', 1974, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['ss','super sport']::text[], NULL, 'reported'),
  ('a49d6222-c00b-40f7-86d8-252bd6d2aa07'::uuid, 'f7daa862bcd60e9341b93a2ffd1d57dadc9dc66e45706172ec6df4b023396b97', 'chevrolet', 'nova', 1974, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9140e568-a16e-4708-a4ca-d0362b40b281'::uuid, 'de0951a1894e7a8eddd984646324123a326a966188e80f574e85cbfaaa7fcf09', 'chevrolet', 'nova', 1977, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('5510f4ab-f92b-4ad2-962e-b89d0208d7a0'::uuid, '2eee1fe41132e78043e1728143c4a0f72b4996f0cc918f4ae24afddf8f14ed0f', 'chevrolet', 'nova', 1979, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Datsun 240Z
  ('a6851040-7734-4a6d-b83e-0d51c4ecd09b'::uuid, 'ea4407c5859735aa35676c79079af2366bf403a574cb82a2c25f8ecc4a3ee777', 'datsun', '240z', 1969, 'exports', 'calendar_year', 'worldwide exports from Japan', 'as_reported', 'exports', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('0984c9ac-cfba-44b0-ad24-e731b082cb89'::uuid, 'e34ef204e9cdff5d5be0b8704e7215a325196578fe9a8d68aa707ac333895fcf', 'datsun', '240z', 1970, 'exports', 'calendar_year', 'worldwide exports from Japan', 'as_reported', 'exports', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('24bf7fe6-f0f2-4083-aab4-64a820db5d0b'::uuid, '3e52fa65d87da6adf60ed07aa08dd1f57aef8267c11d7eef6799677255d2871f', 'datsun', '240z', 1971, 'exports', 'calendar_year', 'worldwide exports from Japan', 'as_reported', 'exports', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('91bae527-9623-4ee1-8983-5899a3fd3b93'::uuid, '729b37c294f0f9477d798370cb61a1c0888c63635551d1d8e81e20973cd4b7a3', 'datsun', '240z', 1972, 'production_or_exports', 'calendar_year', 'exports from Japan', 'as_reported', 'exports', 'reference', ARRAY[]::text[], NULL, 'mixed_definition'),
  ('d1733d54-fe20-4e19-8aa4-34d6023174c1'::uuid, '613d8f9a826e2215ebbe0ebe099c7dd55a6a5883b145fd2a31594583016bb2e5', 'datsun', '240z', 1973, 'exports', 'calendar_year', 'worldwide exports from Japan', 'as_reported', 'exports', 'reference', ARRAY[]::text[], NULL, 'reported'),
-- Dodge Challenger
  ('b754b63f-cb7a-4f8b-88e6-a25c3a1f3e62'::uuid, 'abd05e130bbc1741b54046712b311b80e1e185956b8d1461fba8612c79764ea2', 'dodge', 'challenger', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('0f86ff8f-bd72-417d-a976-f29c23b387b5'::uuid, 'dd2f95a3bb36a0a99c83405350d354d7e7299b9c7b02c21f32f0949b534d5b13', 'dodge', 'challenger', 1971, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['r/t','rt']::text[], NULL, 'reported'),
  ('349b254f-f1ef-4b8d-9ebd-8c0cd8e70af6'::uuid, '272ee15808b389599ccccfe8fb413576770ecfed31ff911a5af120ebbf8ea9ca', 'dodge', 'challenger', 1971, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('96f38af4-caff-4d92-b360-07b91b401087'::uuid, '78f328707bac0652aa8a1e089cc0455441f370fc527064c83e02aa744efd3381', 'dodge', 'challenger', 1972, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['rallye']::text[], NULL, 'reported'),
  ('9dad219b-c020-40c1-89ed-45d7db31f21a'::uuid, 'af85902a130a9b2f4eee8cb96d8eb9b2141d0c00744e06cdc8e0e8d2c8420a72', 'dodge', 'challenger', 1972, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('b845ec83-3433-4e4d-8331-c69dcf0d4d98'::uuid, '8f2cfe8c4648d0b3f408f3e963480ad8536be425e6ee23b25bc0aaa1eaa9a6be', 'dodge', 'challenger', 1973, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('a1d458b4-d2de-46f1-8789-2c563bf26b98'::uuid, 'd002742ee53a22fab67996d716cd4e0e5915f6b363bf0a8383c15b92cd5b3a00', 'dodge', 'challenger', 1974, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Dodge Charger
  ('123d90ae-e714-4be6-9682-1a0fdc93aa46'::uuid, '82bc43c2005e01fba54e5b226cf1104b5a244448247528375d2cf87c5479aa9f', 'dodge', 'charger', 1966, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('fa089eb2-841f-447d-94ff-c714af33158f'::uuid, '211932ce6fcfa7f9779d39626d7e1f90a3b1ce9e73e57ffbbec3a2157bcbdb0a', 'dodge', 'charger', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('0e3331da-c2d2-4c33-8ebc-34ee223ff5b8'::uuid, 'e0ebb1f293d3796a167700c3429f9fb299d25791465cc13086f83c5fa4256b18', 'dodge', 'charger', 1968, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('a07660ef-bb4f-4dd7-95f3-63b7ddaab046'::uuid, 'a9d95a2e26e7a93e0dda75356a836fd56d14c58caa5645110fa5bea730c1a3ec', 'dodge', 'charger', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('1849bafa-4297-417d-a7ff-70325929390e'::uuid, '897b7ec82acde9f63d7ab06678c5a58232a5f0d14274b17904f18e5c861d7f8e', 'dodge', 'charger', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('018b8e60-638e-4c36-8349-1ce3399a99be'::uuid, '417d4285b1fb7559eb303e06c011b9c13fc73501a6e8e31e7bf1f09430909762', 'dodge', 'charger', 1973, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'reference', ARRAY[]::text[], NULL, 'approximate'),
-- Ford Bronco
  ('d4666145-d59c-444e-8101-6a911159ad2f'::uuid, '3d6b78184d859c7f5dd8552be832742a33bfc9ea63788ffbdfcb096045b997c7', 'ford', 'bronco', 1966, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('fe73d9dd-f2a6-482b-ba08-55b374fcc72f'::uuid, '0c006f0fd4800662e5d9b7bd21a64dc5e868860a56ae0690d7fcc1d641bc5758', 'ford', 'bronco', 1967, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('711d6694-ff33-48d0-92ed-0c6e4fbc930b'::uuid, 'f80320fe33cc7799a2b4445993d6e232b9fbef7ffad34bd838021d8f095412ce', 'ford', 'bronco', 1968, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('fafc56f0-b346-4a85-ad7d-a092c6fe610b'::uuid, '8b692e28cebedcdb743ca5e5a4da0edf6f899d27d14ea09d6126072c1b7be85d', 'ford', 'bronco', 1969, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('1b8465a7-67b7-433f-85f5-37db1241e25c'::uuid, 'a6d9fa5dc4541d735f10b296639b7646114bf6afecb95bcbfa2eb95bacef3f03', 'ford', 'bronco', 1970, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9abf7004-d0a7-4773-ab76-d4af93c4649c'::uuid, '6c29473c9cf80e918185422b0f23f3e586550d5ba3784707efad6a16d7480190', 'ford', 'bronco', 1971, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9d7d4921-c03b-4734-84a5-c38c122227d0'::uuid, 'c276db78b6afdf54d1c0a967fec03ee33a9c9ed6d05cbd14bba9aa9b98371a34', 'ford', 'bronco', 1972, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('dc0e9058-392d-4f86-b78e-376b303b59e3'::uuid, '6f889af95934a6121d0c8d815bea4cf655ead48cf80f8e67da3cb86ef5eee637', 'ford', 'bronco', 1973, 'production', 'model_year', 'United States', 'assembly_us', 'body', 'eligible', ARRAY[]::text[], 'WAGON', 'reported'),
  ('57433e86-fea9-47b1-b283-b595ddc68ebf'::uuid, 'd6fa64faa78a2fe759017cbdb4368596235ba4a3fd441d84aede0982a61fb3a3', 'ford', 'bronco', 1974, 'production', 'model_year', 'United States', 'assembly_us', 'body', 'eligible', ARRAY[]::text[], 'WAGON', 'reported'),
  ('b06e3cf6-3691-43b8-ae41-c70ac0cd526b'::uuid, 'f08a80bd1f9d40943596a8aea2db0dd2f5339d1092caeb457c5e3afb980a0e11', 'ford', 'bronco', 1975, 'production', 'model_year', 'United States', 'assembly_us', 'body', 'eligible', ARRAY[]::text[], 'WAGON', 'reported'),
  ('377dbb9d-2939-42c7-bd7d-b0181b68cdb0'::uuid, '651ec7fd44f710fa2842b1c0c45227aa7a639a2efa512c060e6d145eb8490e7d', 'ford', 'bronco', 1976, 'production', 'model_year', 'United States', 'assembly_us', 'body', 'eligible', ARRAY[]::text[], 'WAGON', 'reported'),
  ('25bf2f9d-cc74-436c-90fd-4c5abe9af3dd'::uuid, '1454dfc792f58cd264339bea4215d281d1f85c8da04a70601d71d0fdb6934094', 'ford', 'bronco', 1977, 'production', 'model_year', 'United States', 'assembly_us', 'body', 'eligible', ARRAY[]::text[], 'WAGON', 'reported'),
  ('689100f8-b5b4-46ae-88d1-7de8871873f8'::uuid, '0345a869c6913314803d8b08315e90ec3a0e8c37781d619fda3a8fcd4ebdc115', 'ford', 'bronco', 1978, 'production', 'model_year', 'United States', 'assembly_us', 'series', 'reference', ARRAY['U100 full-size']::text[], NULL, 'reported'),
  ('6f9fcef4-49b3-4ca4-8405-1b270209ca5b'::uuid, '54779035a378ce25274a630bac0eee77a9529f7b0ea40de7fb426c357786e978', 'ford', 'bronco', 1979, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9d6d7918-2775-4e86-9985-9832dac36050'::uuid, '259e6c5677a9ee7e0e6fc9eece1f93f4ef2843c755a1f6ecc8224ced54be0ef8', 'ford', 'bronco', 1980, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('dd631a0e-448e-49d1-a3e4-581adca15e54'::uuid, '6bd868ca34dd18d601aaeee0ee1112a00f85841d6bc2c905181acc735e536397', 'ford', 'bronco', 1986, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('6543d8c0-5c0f-493a-959b-4c5cf9fa9bbe'::uuid, '4b256326cb567949c50f5985e9c164f3ae4d0b3cd79489a1d7bf93e2b3ff0da2', 'ford', 'bronco', 1989, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('61cface9-1459-4a10-8e56-97da6469c21e'::uuid, '08352bde5c46bedaa62343c2d4c96ddda16fe43bd96284b2a57ef98a3b3f1b27', 'ford', 'bronco', 1995, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('d6abcb08-ca17-45d2-9410-6c080b6acc74'::uuid, '5affd1d8098bee017aae3c7db6d534378d8d095a18d958f98cb757ed01b2dab0', 'ford', 'bronco', 1996, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Ford Mustang
  ('b78a8a0e-c98b-4f2a-be08-c85f3f3b26d8'::uuid, 'f00cd1008f853bc5e19ca7b3870b8137108d2db0ad14d5d380fce1efe0de8135', 'ford', 'mustang', 1965, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('724b4805-0ab8-4775-b7da-9b7b7d798c73'::uuid, 'acfa1f08596f3b2e64af850c3a0f7a2e374c99a333c9e0c454a723a1ef4eb4e0', 'ford', 'mustang', 1965, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('3b19bef7-9e60-4b3e-9df2-7d117e12071b'::uuid, 'c8dd16523a4e19b5847fe9108d32b067d85c67d4f98f516ab89f6eaad1d8e886', 'ford', 'mustang', 1966, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('96da3486-38f0-492f-9039-4dcf65d0862c'::uuid, 'a670e3df9f33c88ecfb99b03dcb28c79b4d6187a86296680ce399bb5f7cb9ab2', 'ford', 'mustang', 1966, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('802ce2d5-8b44-4865-a4f8-23cc9bcac9c0'::uuid, '6cda36422e0afc3659adb199168e709ef7d7ad03405db3dbaa64e37c8569b717', 'ford', 'mustang', 1967, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('17fb9646-fbaa-45de-8383-9a2ff5a1d4d0'::uuid, '2304a3ad8d73ef57b13f3f559898958832fc1a3f556c6683e39e19a7143b4481', 'ford', 'mustang', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('630f446c-7b5c-44e8-adc5-b42949976b0f'::uuid, '8fc278305ab410048c2e9bad01c4bc4d7aa95be8c3bb070a6bfa8fd4652eccbb', 'ford', 'mustang', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('91f02eab-3c08-408a-a478-ed2fa4d86901'::uuid, '5512d1f1f60d66d39d0e4210a611a7999b426463e3d925eb15f6640576e3e393', 'ford', 'mustang', 1968, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('8f4e6e04-7c2a-4dd1-bfd4-7ce253951fc3'::uuid, '9724f41bf0e89c337c21735f80f9aea364ad1dde0f63616f57c9496a180e5679', 'ford', 'mustang', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['boss 429']::text[], NULL, 'reported'),
  ('dd4ac613-3d48-4572-8e87-b2c4b5000d4c'::uuid, 'b749f177fb68c55e302463256f584eb6fd2f8a3d68c773ba69461551e3e5a870', 'ford', 'mustang', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['mach 1']::text[], NULL, 'reported'),
  ('c404c883-4dfd-42e8-a259-e3ffe75f55c7'::uuid, 'e2f5eff7e6597b34f54f1cd4792e19764c4faca1f8820e63c81ebdcbd0ae0ef9', 'ford', 'mustang', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('321d8d4f-57a3-4a54-a36c-9620ff8cf537'::uuid, 'cd9cb6bac3444aa9e79aefb6856dbc95b9d4f8d896f4b5870e86bf740b4e50f5', 'ford', 'mustang', 1969, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('66b6ef47-bdae-4145-87e2-8085417c2cb0'::uuid, '83840a77b7c31114adcb464602750dd86418d50c03b5597306f047ec3d698881', 'ford', 'mustang', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['boss 429']::text[], NULL, 'reported'),
  ('3f13b480-768f-4bb9-b931-227b8021b792'::uuid, '82e207c7b635376b14fc6d8c90cf3ea6a0907514f07388a1357f15c3e3016357', 'ford', 'mustang', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['boss 302']::text[], NULL, 'reported'),
  ('d1a8e47f-2f10-43b5-8f5e-0e90635a79c0'::uuid, '43662e105821c0d3ba740b41cb2f3022c0890e8f7e1dc877840aae167d763671', 'ford', 'mustang', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['mach 1']::text[], NULL, 'reported'),
  ('7fb0d951-bf75-4447-ac28-2c43e70c99d8'::uuid, 'ce8b0a6cc83fa05f7a90b0e9a22ea0ff1be982b523bfd5b996b1ab07e0dee51b', 'ford', 'mustang', 1970, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('f7b6c712-2038-4cb5-a205-570a1b119674'::uuid, 'bc206bad81a913df39e9c62d5c6f5b656bcc5b4598a4d163633b4e36ab8c4429', 'ford', 'mustang', 1971, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['mach 1']::text[], NULL, 'reported'),
  ('aa5fd8e4-a4b2-4088-9318-997ab85a05b0'::uuid, 'a85f4bfeaaafc0d988bd190149e22b4ffca0f213246b201cf0c5361cc1508af8', 'ford', 'mustang', 1971, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('5b050ca0-5fc8-480e-bc13-869015783fda'::uuid, '571465dd59986fa9870b300ee036064cd6e4bc8a9c306b46c7b7312383086791', 'ford', 'mustang', 1972, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['mach 1']::text[], NULL, 'reported'),
  ('1fbe81b4-d595-4b75-a05a-2c3980a33b4d'::uuid, 'a32317f4927cede876ed62e8ef82b160d3088eb6dd0b1709d14b0949d6a6a78e', 'ford', 'mustang', 1972, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('5d6363b7-b84c-4256-a6c7-bb89181e382d'::uuid, 'cf31b812cea530c54d7c5a4a3e0bb07b1d661fefb7e6a5771e080bc1167d35f8', 'ford', 'mustang', 1973, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['mach 1']::text[], NULL, 'reported'),
  ('710d6a19-0dae-422e-9467-cba584d3fc30'::uuid, 'e206ee49c368185db668ee57c3b1bb02f2497530cb40cf1333066877fcc78cce', 'ford', 'mustang', 1973, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('9a01bd81-de78-4caa-88be-36da2519b7b7'::uuid, 'f95c176e9e116f051791a984e873f23977cd268ee9cfd2819b9e569b61a899e5', 'ford', 'mustang', 1993, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['svt cobra r','cobra r']::text[], NULL, 'reported'),
  ('3cf3a927-b19e-44d8-9239-bca99527a414'::uuid, 'f6c29901f5cb90005784a3625eb96a0c7ef3707d8c99b2392bcbed35ab023a87', 'ford', 'mustang', 1993, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['svt cobra','svt cobra street','cobra street','svt cobra street hatchback']::text[], 'HATCHBACK', 'reported'),
-- Ford Thunderbird
  ('5494ad87-12f1-4b7e-9b1d-698fc8cb7f55'::uuid, '8b5918e23a218ee5c19f58446cb5eda30c7a7f65799a81b15a1057d469eaed7d', 'ford', 'thunderbird', 1955, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('11d59e90-cdc3-4aef-86dd-576669832db3'::uuid, 'b8695fcdd8923f17bba877959d0e4155dc1369ff51a71b52d072e8abf80149b2', 'ford', 'thunderbird', 1956, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('c165dfec-3c82-4759-bc09-4a0bd8b0dac9'::uuid, '234cdabdbd5be1bd6a6971f766f28985b1335900057ba577e1cd5ac4eb38f0de', 'ford', 'thunderbird', 1957, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('8a1ebff1-4131-4890-b49b-75acb1f8938b'::uuid, '7be65c3dd40b45c58e0f14dad292062d385d6ab0978cde60525e943257d97bfb', 'ford', 'thunderbird', 1958, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('b3778566-5795-4193-aa38-955776451a5c'::uuid, '7dff103448b42fd2e66a2d98139e90cf0878bf24d6bba1d2c454fc2037dd62b8', 'ford', 'thunderbird', 1959, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('5f47d401-d071-4366-ac32-115db2c4ff5c'::uuid, '2af8a90f7b594b5debb52e5ca53464053487ded015b01769341bafc0ded4f77f', 'ford', 'thunderbird', 1960, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('df822286-c004-43f7-b4b5-ec68846dd4e3'::uuid, '4afeb1aecab085b646efe94b18c2af6a70bf9cd2e2e1fc38e47231e601bb95cf', 'ford', 'thunderbird', 1961, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('079ad5a8-3a9d-4f5b-a8a5-82a256e959ec'::uuid, '7be8bc69a6d8a8503d62a0a15f3ce0b0828951dd7da4d0ceec4e4f1019c962be', 'ford', 'thunderbird', 1962, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('ebf1c8e3-450e-4346-a4c3-3bd3d6eb22ab'::uuid, '1cffaa51677d1501fd60fc1248ba500d7a8e2d01fb3cf9fcb9618da8bb316e83', 'ford', 'thunderbird', 1963, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('782802ef-7326-4b7b-87dc-bef12413d470'::uuid, '0ca6db6c9a1c83cbd5a584b8fcd74692489532657ba0a1fd06beb4ef00da5bf6', 'ford', 'thunderbird', 1964, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('39584d80-e89c-4adb-ad50-3fdb5f4a3c85'::uuid, 'd967e579db839aa016b0d9b2dfcc3f2c7879b33e159dc841331a01c620ad9fb5', 'ford', 'thunderbird', 1965, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('7b6b6307-196a-4cbd-bfba-f2b9f8fd7df1'::uuid, '6684e3e5f3a60ebd393e5bb42284b2e3bac79720c01d8da7184eb142db297145', 'ford', 'thunderbird', 1966, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Oldsmobile 442
  ('e8fa331c-8f3a-482e-8dd8-0406447fa7b9'::uuid, '3b63409c8d9c2ecaac934cffd8c262c21d1982e44f803c8f7229fcb431bfbb4c', 'oldsmobile', '442', 1964, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('a0ae36dd-f0d7-4078-8ff6-fd8ccba1d75f'::uuid, '2d8332cac6af51539b8f511fb2c465f1dea43d6adb682d333e0fb673e6bc34cd', 'oldsmobile', '442', 1965, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('4686f622-7c7f-448f-bfe9-2c5ed34ddcb2'::uuid, '8204ec9d827c4a7741def2b6bf19cec9f42872b762b099ad2b53897f05eb7a7b', 'oldsmobile', '442', 1966, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'factory_option', 'reference', ARRAY['factory W-30; excludes dealer installation']::text[], NULL, 'reported'),
  ('b30bc025-de43-42f0-aff3-66385b130589'::uuid, '9305d8c7634784f61ae4291dee7f419901e643b07ba89ee0dc145943b64c96cb', 'oldsmobile', '442', 1966, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('f690e440-84a3-4613-bd7a-3a02e36cf813'::uuid, 'e6c8bea5bb88c57127eddc0397c2290285a945e6530b5e31e7e1dd4aa48b07cf', 'oldsmobile', '442', 1967, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
  ('eca85d8c-b3f0-496e-b081-22f8fed1652f'::uuid, '06831a2934c76cd40f8fa4044771fdd76922ef93e09486a4a9b5a008810a15f5', 'oldsmobile', '442', 1968, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'variant', 'eligible', ARRAY['w-30','w30']::text[], NULL, 'reported'),
  ('176f8e8c-9485-4754-b305-09be8cb63336'::uuid, '69e2a535d2353ca2edbf40a0f8fd802e8a6138140130fe3e9f66b7b4282277c5', 'oldsmobile', '442', 1968, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('3eb8d446-e376-44fa-8148-d60089a7c274'::uuid, '9b2d2cbf5d0187ccf7cda7ef98da72d00ca122996405d7f8f924111613b845a8', 'oldsmobile', '442', 1969, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'variant', 'reference', ARRAY['w-30','w30']::text[], NULL, 'verification_required'),
  ('3032f8d2-4737-401d-b437-7935671773bf'::uuid, '1d805f5da39c8ad555f71febffed0910aa0e9080098f72f0c23e072500d3eb92', 'oldsmobile', '442', 1969, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('d6d4a1fd-2408-42d5-8bef-26c7bf3aae46'::uuid, 'be24b6de56022bf7e738df677173ea99b3741267e2e8b38baef8eccdad822c7a', 'oldsmobile', '442', 1970, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'variant', 'eligible', ARRAY['w-30','w30']::text[], NULL, 'reported'),
  ('19118cc1-f89c-460c-a97c-777e8461fffd'::uuid, 'b6a02ae706d9cae713a2b0b947705abc01c1e81f63147b0b93ed3d4fb9bbe068', 'oldsmobile', '442', 1970, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('412620d9-cc6b-4a66-bce7-439f05ec74c4'::uuid, '1c9de87a790d6274ab3d5fc7de49a6699997421e025d62d7143c147e8240051d', 'oldsmobile', '442', 1971, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'variant', 'eligible', ARRAY['w-30','w30']::text[], NULL, 'reported'),
  ('d8f06957-6a2c-402d-a7b5-ad25290fa05b'::uuid, '54f6990bc8fe8e018a3fe5b2c0aa282d58eef36c5a730f6fbaa181d3d85118ca', 'oldsmobile', '442', 1971, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('79ef0203-aefd-4fb7-b01b-3dca814e2221'::uuid, '0d63a283d886601ccc0fafee89c89047a3f09e6c1a870ec0db6d96946adc9b08', 'oldsmobile', '442', 1972, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'variant', 'eligible', ARRAY['w-30','w30']::text[], NULL, 'reported'),
  ('719f66fb-e91c-4671-b19c-b29867c0d0a4'::uuid, '5ce57871e7f3fd0a931ea8b784b8552bf903e0474d49faa560be7c9548a46166', 'oldsmobile', '442', 1972, 'production', 'model_year', 'United States', 'us_scope_unresolved', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Plymouth Barracuda
  ('402a3703-ded5-447e-9b0b-a80dc2ce1a5c'::uuid, '157872a062c8aaf0658e485243a4ae86efc708ccd7dad66b7ff9240b60669121', 'plymouth', 'barracuda', 1964, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
  ('dc8479f2-794f-4958-90da-3a28be9474b8'::uuid, '2e20ec0315af54a6198e74bf6e776dab58697afcccb35aa05cd6e9795e29bb66', 'plymouth', 'barracuda', 1965, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'reference', ARRAY[]::text[], NULL, 'component_totals_conflict'),
  ('9481a6dc-a0fa-4e4a-81e3-c91ea5be1ea3'::uuid, '97ad43008f0fecc1c8e2e95cf6b54fd77f8a9778ea8f880421a3b1997b207ee6', 'plymouth', 'barracuda', 1966, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('70084515-40e6-4374-a5c1-772930ca2821'::uuid, 'eb4648fd4710eb2137cf038d52ee1c16b0af0a91af22623df4c1dfef3f9c299f', 'plymouth', 'barracuda', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('6dfc31d0-7061-4b13-89e7-007539da5a9d'::uuid, '6dcba76e4efc4c4c36a08c61ae536529ed4fea99fd61e0b18ce38d529206cdc1', 'plymouth', 'barracuda', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('1bf4a4ab-fc7d-469c-9ae5-a4904bf2fc66'::uuid, '87a6f86241387a8425bf81060a8bb3824002c6456e62664905cabfb41bd61651', 'plymouth', 'barracuda', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('8581a700-03c0-4fd1-a0a1-6eb05551078d'::uuid, 'd5270dde537b541d180104ae9fa161d4ea58cd1f5b99ec2dfae021ebdbb610fd', 'plymouth', 'barracuda', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
  ('2ab0309c-e899-4987-95a4-96b02c295b7a'::uuid, 'd31a8ea81ae4f512242e3ff9f5d2d2fe87e3f347ff993e7b49c50e5fd6d97806', 'plymouth', 'barracuda', 1971, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
  ('ec1cae9b-9fea-4375-b80a-f6c3b589e999'::uuid, 'ffe338e6ca669065d52587c1193139826a2f0cf1d1de10fa101915e46b9e71a8', 'plymouth', 'barracuda', 1972, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'reference', ARRAY[]::text[], NULL, 'source_disagreement'),
  ('d2be194e-8fdd-411a-8d32-70e2187f753b'::uuid, 'fbca9da06eafab55840ca2c2a29a997d3edc287581693ab007bebb358082b815', 'plymouth', 'barracuda', 1973, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('bc694609-2c04-40a3-ac32-837eab90c8b1'::uuid, 'c5a016850fa81dcbdfc1f6d470fad50ef22369f096209333b3c81f07871eb6ca', 'plymouth', 'barracuda', 1974, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Pontiac Firebird
  ('8e010080-62fe-4b33-a4fc-1e0f115229c7'::uuid, '6e039f1ca561ea610137ae1e32ddba2522a9c78fe7ce5c9d73755fe0d063f308', 'pontiac', 'firebird', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('7226eb5c-454a-4ecf-9070-61e69004be3c'::uuid, '9d0a7e132d13ab7a102ba03e79e51263b64d242fe33cb23cabc946c92aaf0f76', 'pontiac', 'firebird', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('fba7c70b-f788-4211-af50-966e0129e8b3'::uuid, 'd772a31220b68eb1f35a715d6c26c016729c25e3645e2f90873dad27e12d51b2', 'pontiac', 'firebird', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['trans am']::text[], NULL, 'reported'),
  ('fe9b9fdc-aad2-48aa-8772-048d3609dc9c'::uuid, '5f4c7380e6f8488ce84ab3cf53779a98422368c8f9e8a4725b83ed15f13ec8a6', 'pontiac', 'firebird', 1969, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'reference', ARRAY[]::text[], NULL, 'component_totals_conflict'),
  ('e27e2a20-4bdd-4002-a498-8e62d7af2b4b'::uuid, '8511b3762180b17301a2b971801fd701741fba6a6d8a2da8f4bed7bfda668ade', 'pontiac', 'firebird', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['trans am']::text[], NULL, 'reported'),
  ('4a707dd4-72b8-4918-be6f-fbfdcb18ae67'::uuid, '2c8e835efe88ac7c641fa333effe6c5e5b60ef6ecc19ae6f20f37bc41c21f87b', 'pontiac', 'firebird', 1970, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('d1dbed28-8b3f-42d2-9466-5e98d380f6de'::uuid, '921ded1b5b053577f3f7f59e973783a748fc754b11dbbcda2eb70e6e0867b799', 'pontiac', 'firebird', 1973, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('e716007b-dfaa-4b1f-85e4-b409eed7297d'::uuid, '9d0cae31ff102ac588bce466f0a7f9891ceaf7a521e49184fc01842d717034bc', 'pontiac', 'firebird', 1974, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('575a9272-5eb2-481f-99a0-00aef0c92a2f'::uuid, '1e41ab03ccf5b9d6a09004a572ec01aecf38e0a849b8d623f6f6ee8fbe663b3f', 'pontiac', 'firebird', 1977, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('a9e350da-ab98-4748-8c97-e6d18b1c5e6b'::uuid, '6cfc71e3442965f19a8d99f3abab9a78563ba50f13890074003e57c82c0a1a8e', 'pontiac', 'firebird', 1978, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('27d4507d-6813-4bb5-8614-d6e863cf3152'::uuid, '65a26b93084625950fe08987c7c914870233e30339a1cb78219ee27fb858f5d1', 'pontiac', 'firebird', 1979, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['trans am']::text[], NULL, 'reported'),
  ('c84e6390-721e-401c-948b-9fc4cf92ab50'::uuid, 'ee01a01f438857dc76ca081dee82c73eb3c31a8f13fa4b2ce07158f3e3fc1a9a', 'pontiac', 'firebird', 1979, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('911304bb-ba04-49d4-bab1-3d49900ff593'::uuid, '87fe6dbb3e3bae7e720778ad44e94d97b430e32b23192167aadbc00bb542a8ae', 'pontiac', 'firebird', 1981, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Pontiac GTO
  ('acf66c30-8bb6-4255-ae6a-45039e65618c'::uuid, 'f94de3a690aa62a23dfca64d0ddcd4480c898269164e28f7037f3f1e05b68b25', 'pontiac', 'gto', 1964, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('4216f45f-da3c-4267-920a-f73602957959'::uuid, '0c7949e78004ff6fdbec0c8f409535a3f1134dc42d06b9b5f134a38b2bd8a45d', 'pontiac', 'gto', 1965, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('6eb4aa2d-9500-45f2-a340-3e3074dcfc2d'::uuid, '854f77b5f7b65bbd59d366a6f3704cb2efbdb02aa8ff1d2c78a03c5aa1d143c5', 'pontiac', 'gto', 1966, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('e8817a9b-2f24-4e9a-bb09-f000e549acee'::uuid, '92ce5d020dd55760b9d52185b46885939ba4360edb93537d558537d509fce475', 'pontiac', 'gto', 1967, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('046d04ac-aabe-4fdd-8850-cc09750e94bd'::uuid, 'a0690bb61ea3746554de7c282eab9854061470f46ac81a2b92b232e993178548', 'pontiac', 'gto', 1968, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('0445ed08-076a-4077-b354-df0de152d517'::uuid, '17576f4ed20734de4d261e43a6084c7c9bffdc1857e3c374cdf58ad7cf65ff6b', 'pontiac', 'gto', 1969, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('f9a5b1d0-2bc7-49c2-8f80-d70f4465574c'::uuid, '5046fdc3a90eb4f0f2a7e9f98411c8844b6796206715384b7556644d546452ad', 'pontiac', 'gto', 1970, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('c63a17e3-b90a-48e8-9ded-89fcb0c78af3'::uuid, '24f130c53d12f7cd848efdb85255568069f5ecafe4403c1d037c70a9e3afd3a2', 'pontiac', 'gto', 1971, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('6effe750-2a9e-4601-8e62-64777b17693c'::uuid, '8b82abfb7e5d656b0fa3252001490be32db9c37388984cf3af4cf19aa83985c3', 'pontiac', 'gto', 1972, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('a833a54b-8111-4f78-bced-a1dbbcc3c036'::uuid, 'b0e25e435acce3adfc94eb7fd6a90b56d6bdc49cd17e321af78dedf9c8f80e39', 'pontiac', 'gto', 1973, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('bea3569b-8a2e-4404-8aa9-d18a6c66181b'::uuid, 'efdc290a78751f870010c535a61b2b5f23de3d9a69feaa78745c1dc4c81f2622', 'pontiac', 'gto', 1974, 'sales', 'model_year', 'not_stated', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('bf0001f8-ab82-4ae1-9205-b654993ae8e4'::uuid, 'b3271fb2345ae05b98bdb612771dfd4e7ed543384cafb1b1252f1be36ca0aa5a', 'pontiac', 'gto', 2004, 'production', 'model_year', 'United States market', 'market_unverified', 'market_specific', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('2f49f356-8215-4c64-8378-b7877931b4b9'::uuid, '549619c9a94447bc7e52a30ef88d23ed98eb6e3b30cf374bcb166613803a6627', 'pontiac', 'gto', 2005, 'production', 'model_year', 'United States market', 'market_unverified', 'market_specific', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('80883290-775e-4bbe-b538-317c505c7f65'::uuid, '1090426e4def46ad24c6eed055a3b1e467496c67f576bb770f1576e62ab57fc1', 'pontiac', 'gto', 2006, 'production', 'model_year', 'United States market', 'market_unverified', 'market_specific', 'reference', ARRAY[]::text[], NULL, 'reported'),
-- Pontiac Trans Am
  ('c2889b56-61e8-49d7-a212-b6d46f666815'::uuid, '6331fc87d1fcb5d2f6127517b2b15a4c8dbe5a1ee57dc2fb42ff216bbea7f69c', 'pontiac', 'trans am', 1969, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('45bedc73-234b-40c6-9211-89b2b2c5574d'::uuid, '283802e92155d2488f939d5d64e85824075a05d6f4e6a86579a1f41c49056972', 'pontiac', 'trans am', 1970, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('bb62831c-0893-4d79-b62c-5905842d3789'::uuid, 'd5314c12e41370363f010914c167e23354d4aaef405040f0398d772af56b232c', 'pontiac', 'trans am', 1971, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('3be23fcb-d864-47f3-958c-99e2ed07e538'::uuid, '3f5579d9a4ae887a12cbbe12843fd3ab6a8b7b8558bac9b7b58273aeaa615d28', 'pontiac', 'trans am', 1972, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('2a241f83-dcab-4112-a158-9a9ee90d4d26'::uuid, '11d95d8ff15acf5369e60782df8cd8f73e26586e37e01c9337021ad785b96261', 'pontiac', 'trans am', 1973, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('065dda2d-cceb-468d-b5a0-937ccfa946e6'::uuid, '9993dee4bdf5fb37af31af3b48306394ea1fa3722ec69f91207493ded5d5cc07', 'pontiac', 'trans am', 1974, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('91202d56-ecb0-46db-8c16-940e03ce2ae3'::uuid, '6f66d82d71a0b906ff34d67caeabae56063b1c99ed0c1009ef86a6c01981ca2d', 'pontiac', 'trans am', 1975, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('837b177e-002b-47c4-b5d6-3e9e91a694a9'::uuid, 'c6e974f0ecd0026e1a0eb16445169556df6a1637dab7f4efdfdae9f55a94fd67', 'pontiac', 'trans am', 1976, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('95e4d07d-d24d-409d-9ad8-2ce267b2df0f'::uuid, '61557e9ccd60f2d749c6768bf772d2c1c6e987bed3fa66a169198941883b16bc', 'pontiac', 'trans am', 1977, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('4240112a-7e6e-4f7d-911f-ff6a3dd796db'::uuid, '6260af4bbae5090d3c9ff3e31c77f7a9abfc6c1bac4ee71283f883b11f8df98d', 'pontiac', 'trans am', 1978, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('830cacd6-b275-4d45-8c5d-a52dbe6ccb9f'::uuid, 'ab6f700aefeb9c59a0f7a29199229992c6e4815fde036b1f625052b03422d46b', 'pontiac', 'trans am', 1979, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('a1eb3879-dc20-48d1-bb68-38949844550f'::uuid, 'eafbbf56f32c44ec8685ccae1ff37458930830c9d7b6517c6a282d89c8fbcbee', 'pontiac', 'trans am', 1980, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('5e8d9684-912c-4f9f-86d5-c12ad8cb30d2'::uuid, '29827554f50dfea473da60bf1e57653e1d88c96f9a0d1024ce48157dda1da6b3', 'pontiac', 'trans am', 1981, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('580b87c5-69ca-414a-99a4-548d3739d532'::uuid, '1b72065a1b3f4d9469af840a9e4933fa873a61fc1898d66c783725fde2d18b16', 'pontiac', 'trans am', 1989, 'production', 'model_year', 'not_stated', 'as_reported', 'variant', 'eligible', ARRAY['turbo trans am','tta','20th anniversary turbo trans am']::text[], NULL, 'reported'),
  ('df3b9ff6-170b-47a8-bcb5-1f5e3d8f384b'::uuid, '8ac069353acad7d5991b5597d0e1977426aa11e8cdbebf287492654eb908c0e1', 'pontiac', 'trans am', 1993, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('1536c53a-80e6-459d-87bf-72eb3eab77c7'::uuid, 'f41327c256199c5d49e9f8e0ded603f4fb4c9007270a6082476f7363158497a3', 'pontiac', 'trans am', 1994, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('2968ee07-ee41-4a9e-aed3-386cd409dd27'::uuid, '031a97fbe815860173401ff1d8049ca76131046d2c66f988d64a5d222bb2921c', 'pontiac', 'trans am', 1995, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('bf3b60f4-6e29-4d84-9b6b-90355966ffcd'::uuid, '5b70303af6e7e7a5cfeb96ee2f24999c2e64b701653a4e6119a2d664912961db', 'pontiac', 'trans am', 2002, 'production', 'model_year', 'United States', 'assembly_us', 'model', 'eligible', ARRAY[]::text[], NULL, 'breakdown_disagreement'),
-- Porsche 911
  ('cd3b8e48-ad92-4ca1-823f-a3e998d9f4f8'::uuid, 'ad08c8fddca970b73caeaa9ebee7a25deb7aadd2400f30a9914eda88d0b481de', 'porsche', '911', 1987, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
-- Shelby GT350
  ('5dfe4294-e58d-4024-a0f9-f118becb20b0'::uuid, '4f04a4d7adffc5ca0539ed7e814d2cc1cded7f70c06d71aee2003e295ece34e5', 'shelby', 'gt350', 1965, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('e1d5f39f-7d20-47d2-8fca-a2d9ca28ba09'::uuid, '008c1db8a90fa945f0b73c3743507ef67e68a4334eacca980e195a8952060963', 'shelby', 'gt350', 1966, 'production', 'model_year', 'not_stated', 'as_reported', 'model', 'eligible', ARRAY[]::text[], NULL, 'reported'),
  ('ce799872-a634-4873-98e0-9a8f1f989bda'::uuid, 'e6550a5da72cdc4dda1178ecd8c62df24acf0c87bcc29c059a2ad59200d3614d', 'shelby', 'gt350', 1967, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['GT350 and GT500']::text[], NULL, 'reported'),
  ('b4e1e8d3-3402-4b98-b50d-83fd5dbe5ce6'::uuid, '7211074b06b0cf1e6dc87cf7814d5395ff70f505feb9dc58ce357c2f66f21086', 'shelby', 'gt350', 1968, 'production', 'model_year', 'not_stated', 'as_reported', 'mixed_models', 'reference', ARRAY['GT350 and GT500']::text[], NULL, 'source_disagreement'),
-- Toyota Land Cruiser
  ('b64666c3-6be8-4aac-81a3-c2d394a07a7e'::uuid, '3f4ae289de017e1c272c262975470da491cc2929a7d4e984e50934362f69e8a8', 'toyota', 'land cruiser', 1965, 'cumulative_milestone', 'cumulative_to_year', 'worldwide', 'as_reported', 'milestone', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('cd859021-3219-4159-8e7e-589dbaf025ea'::uuid, '2e3ee32254e7c43f036bac819ed0c6e1fcab601d79a1bf103df831c964abccdb', 'toyota', 'land cruiser', 1968, 'cumulative_milestone', 'cumulative_to_year', 'worldwide', 'as_reported', 'milestone', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('f00e728d-5cfb-488e-ab0d-84f1f5eb5a60'::uuid, '4478b5d0676f9b97de63166a6a5cb16d95f660cabc1d8472a80fb4ef418f8886', 'toyota', 'land cruiser', 1972, 'cumulative_milestone', 'cumulative_to_year', 'worldwide', 'as_reported', 'milestone', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('42d37d65-0c86-4ff1-9e5f-e5e0397eb91e'::uuid, 'd97b3e530d2ed5eb230e6fd34757cc577a15053a2ab067345c43c9774740d557', 'toyota', 'land cruiser', 1973, 'sales', 'model_year', 'United States market', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('4ab315ef-e6be-4562-9165-03a1dcdf167d'::uuid, 'c04c75fc8826467c3e393a4cdbfea8e867d1eea7e2e92b776438b5a95640b2ee', 'toyota', 'land cruiser', 1973, 'cumulative_milestone', 'cumulative_to_year', 'worldwide', 'as_reported', 'milestone', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('52b69efe-7984-42d5-9a73-330db77ae0b2'::uuid, '9e6d522ad3a85aa79a39f7c354f2d33d481d5c780ec5a308bbc9cfc4d2030c80', 'toyota', 'land cruiser', 1977, 'sales', 'model_year', 'United States market', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('7c671893-c2e6-4b11-a64f-0cdf6e982e1b'::uuid, 'de8a9d95fe1b930e5ccf6424b77add5a63876a466a2dcbb53a5b688d92ff2a3b', 'toyota', 'land cruiser', 1987, 'sales', 'model_year', 'United States market', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('eefd7b49-e31f-42d6-8831-be9e5c5d152a'::uuid, '1d45535ba6c7f16d406536005fd6e3dacc7eed0ab52b1189f33a01ef6552760d', 'toyota', 'land cruiser', 1990, 'sales', 'model_year', 'United States market', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('94d0a3a6-15f3-4388-a804-5595aa6ef1b7'::uuid, '8295a651c6fd5a48058024436345892288a8f57d66f7c53a70279ba0572141ec', 'toyota', 'land cruiser', 1995, 'sales', 'model_year', 'United States market', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('64edbae4-7ed2-404c-b08d-727647979564'::uuid, 'd2b4b122599465acc0b4f723c9fb06281c3b0769b6b152f63a00c98e681f9513', 'toyota', 'land cruiser', 1997, 'edition_units', 'model_year', 'United States market', 'as_reported', 'market_specific', 'reference', ARRAY['40th anniversary']::text[], NULL, 'reported'),
-- Volkswagen Beetle
  ('f3674c03-69ba-49be-9eb8-0004f4c355cb'::uuid, 'e333afc0e348a7237404ddda8ded9bddd4c390006017036077fac36e5078feac', 'volkswagen', 'beetle', 1945, 'production', 'calendar_year', 'worldwide', 'as_reported', 'calendar_production', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('35ce772d-0412-441c-9874-3d9c87a3de8e'::uuid, 'e5e9cb0cac9df822a1ab483f66ca4e601fb437129788ae38998765ba2aaf28e1', 'volkswagen', 'beetle', 1955, 'production', 'calendar_year', 'worldwide', 'as_reported', 'calendar_production', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('cdb7bdbf-2a69-48c8-bf0b-3d15a3b874c5'::uuid, '000c06f158635060566d97f74e0a3aa9a4641e71f46021fe603b958e6d513fb2', 'volkswagen', 'beetle', 1965, 'production', 'calendar_year', 'worldwide', 'as_reported', 'calendar_production', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('d7c5cc2e-08aa-43f8-b7d8-c068e26667f5'::uuid, 'aba102366c5ea55d6d3fef8b68297ae3b7a4dcbf62e3118f61e4686d6b8138ea', 'volkswagen', 'beetle', 1968, 'sales_or_imports', 'calendar_year', 'United States market', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('6628cfa0-e89e-4df6-9116-2c029dd8015c'::uuid, 'fd1aee7cafa6cf97e0adc03fd966d0cad9959f8e591e3caa2fb63762c4689e98', 'volkswagen', 'beetle', 1969, 'production', 'calendar_year', 'worldwide', 'as_reported', 'calendar_production', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('649201b3-f4b9-4670-b80b-88e5042d1f5f'::uuid, '8330f55794e4829c49644c79cfc93d5dc95cbc0255e6eb0683e6a4076b70c74f', 'volkswagen', 'beetle', 1970, 'sales_or_imports', 'calendar_year', 'United States market', 'as_reported', 'sales', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('fb94da7a-695b-48b1-8e76-61dda9f916a2'::uuid, '95ecdffb20c505415f12f0c7727047f8cbd282a9db6984d9fcec63c60073ee27', 'volkswagen', 'beetle', 1971, 'production', 'calendar_year', 'worldwide', 'as_reported', 'calendar_production', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('1eda207f-c3b3-4a75-b2e0-0fb0514a2c43'::uuid, 'ac6c67f8bfc38e71ea03697d431d232525964227352ea13313363c3b78b6d8f6', 'volkswagen', 'beetle', 1972, 'production', 'calendar_year', 'worldwide', 'as_reported', 'calendar_production', 'reference', ARRAY[]::text[], NULL, 'reported'),
  ('55fe3e2c-ebc0-470d-9b1f-bb96325ee742'::uuid, '307047a1ee0481c7abb4cac4a31f406d2fc44cba17da0d44c5d3c41a090b7b7b', 'volkswagen', 'beetle', 2003, 'edition_units', 'model_year', 'Mexico', 'as_reported', 'marketing_edition', 'reference', ARRAY['última edición']::text[], NULL, 'reported')
)
INSERT INTO private.card_production_scope_reviews
 (production_row_id,source_revision,make_id,model_key,model_year,measure,period_kind,geography,geographic_gate,
  scope_kind,disposition,variant_labels,required_body,uncertainty)
SELECT r.id,r.rev,m.id,r.model_key,r.yr,r.measure,r.period,r.geo,r.geo_gate,r.scope,r.disposition,r.variants,r.body,r.uncertainty
FROM review r JOIN public.vehicle_production_data p ON p.id=r.id
JOIN public.canonical_makes m ON lower(m.canonical_name)=r.make_key AND m.is_active
WHERE private.card_production_revision(p)=r.rev;

-- The shared popup reader returns every reviewed candidate for this family.
-- Only 'selected' carries a tier. More specific evidence outranks the family
-- total; conflicting equally specific counts yield no selected row.
CREATE FUNCTION public.vehicle_card_production_evidence(p_vehicle_ids uuid[])
RETURNS TABLE(vehicle_id uuid,production_row_id uuid,source_revision text,reported_count integer,
              scope_status text,scope_kind text,period_kind text,geography text,uncertainty text,scope_label text,
              source_url text,tier text)
LANGUAGE sql STABLE SECURITY INVOKER
BEGIN ATOMIC
  WITH cars AS MATERIALIZED (
    SELECT v.id, v.year, lower(btrim(v.make)) AS raw_make, v.canonical_make_id,
           lower(btrim(v.model)) AS raw_model, nullif(lower(btrim(v.normalized_model)),'') AS normalized_model,
           nullif(lower(btrim(v.trim)),'') AS trim_key, nullif(lower(btrim(v.series)),'') AS series_key,
           upper(nullif(btrim(v.canonical_body_style),'')) AS body_key,
           CASE WHEN d.provider='nhtsa' AND btrim(d.raw_response->>'ErrorCode')='0'
             AND upper(d.raw_response->>'VIN')=d.vin AND d.vin ~ '^[A-HJ-NPR-Z0-9]{17}$'
             AND d.decoded_at <= statement_timestamp()
             AND upper(btrim(d.raw_response->>'PlantCountry'))=upper(btrim(d.plant_country))
             AND d.year=v.year AND lower(btrim(d.make))=lower(btrim(v.make))
             THEN upper(btrim(d.plant_country)) END AS assembly_country
    FROM (SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id) ids
    JOIN public.vehicles v ON v.id=ids.id
    LEFT JOIN public.vin_decoded_data d ON d.vin=upper(v.vin)
    WHERE v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), candidates AS (
    SELECT v.id, p.id AS source_id, p.total_produced, p.source_url, p.rarity_reason,
           r.source_revision, r.measure, r.period_kind, r.geography, r.geographic_gate,
           r.scope_kind, r.disposition, r.uncertainty, r.required_body, r.variant_labels,
           r.model_key, v.raw_model, v.normalized_model, v.body_key, v.assembly_country,
           array_remove(ARRAY[v.trim_key,v.series_key,
             CASE WHEN starts_with(v.raw_model,r.model_key||' ')
                  THEN substr(v.raw_model,length(r.model_key)+2) END],NULL) AS identity_parts
    FROM cars v JOIN public.canonical_makes m ON m.is_active AND lower(m.canonical_name)=v.raw_make
      AND (v.canonical_make_id IS NULL OR v.canonical_make_id=m.id)
    JOIN private.card_production_scope_reviews r ON r.make_id=m.id AND r.model_year=v.year
      AND (v.raw_model=r.model_key OR v.normalized_model=r.model_key OR starts_with(v.raw_model,r.model_key||' '))
    JOIN public.vehicle_production_data p ON p.id=r.production_row_id AND private.card_production_revision(p)=r.source_revision
      AND p.total_produced>0 AND NOT coalesce(p.quarantined,false) AND nullif(btrim(p.source_url),'') IS NOT NULL
  ), evidence AS (
    SELECT c.*,
      CASE
        WHEN c.disposition='reference' THEN 'reference_only'
        WHEN c.normalized_model IS NOT NULL AND c.normalized_model<>c.model_key THEN 'family_unconfirmed'
        WHEN c.raw_model<>c.model_key AND NOT starts_with(c.raw_model,c.model_key||' ') THEN 'family_unconfirmed'
        WHEN c.raw_model<>c.model_key AND c.normalized_model IS NULL
          AND NOT (c.scope_kind='variant' AND c.raw_model=ANY(ARRAY(
                     SELECT c.model_key||' '||a FROM unnest(c.variant_labels) a))) THEN 'family_unconfirmed'
        WHEN c.scope_kind='variant' AND (cardinality(c.identity_parts)=0 OR NOT (c.identity_parts <@ c.variant_labels)) THEN 'variant_unconfirmed'
        WHEN c.required_body IS NOT NULL AND c.required_body IS DISTINCT FROM c.body_key THEN 'body_unconfirmed'
        WHEN c.geographic_gate='us_scope_unresolved' OR c.geographic_gate='market_unverified' THEN 'region_unconfirmed'
        WHEN c.geographic_gate='assembly_us' AND coalesce(c.assembly_country,'') NOT IN ('UNITED STATES','UNITED STATES (USA)','USA','US') THEN 'region_unconfirmed'
        WHEN c.geographic_gate='assembly_mx' AND coalesce(c.assembly_country,'') <> 'MEXICO' THEN 'region_unconfirmed'
        ELSE 'eligible'
      END AS admission,
      (CASE c.scope_kind WHEN 'variant' THEN 30 WHEN 'body' THEN 20 ELSE 10 END
          + CASE WHEN c.required_body IS NOT NULL THEN 1 ELSE 0 END) AS specificity
    FROM candidates c
  ), ranked AS (
    SELECT e.*,max(specificity) FILTER (WHERE admission='eligible') OVER (PARTITION BY id) AS best_rank FROM evidence e
  ), decisions AS (
    SELECT id,count(DISTINCT total_produced) AS count_versions,
           (array_agg(source_id ORDER BY (geographic_gate='as_reported') DESC,source_id))[1] AS selected_id
    FROM ranked WHERE admission='eligible' AND specificity=best_rank GROUP BY id
  ), result AS (
    SELECT r.*,CASE WHEN r.admission<>'eligible' THEN r.admission
                    WHEN r.specificity<r.best_rank THEN 'broader_reference'
                    WHEN d.count_versions>1 THEN 'conflicting_sources'
                    WHEN r.source_id=d.selected_id THEN 'selected' ELSE 'corroborating_source' END AS decision
    FROM ranked r LEFT JOIN decisions d USING(id)
  ), receipts AS (
    SELECT id,source_id,source_revision,total_produced,
      CASE WHEN decision='selected' AND mark.tier IS NULL THEN 'unrated_range' ELSE decision END AS decision,
      scope_kind,period_kind,geography,uncertainty,rarity_reason,source_url,specificity,
      mark.tier
    FROM result LEFT JOIN public.card_production_rarity_scale mark
      ON decision='selected' AND mark.production_range @> total_produced::bigint
    UNION ALL
    -- Newly added sources and later edits can be inspected without borrowing
    -- the admission earned by a different source revision.
    SELECT v.id,p.id,revision.sha,p.total_produced,'unreviewed','unreviewed','unknown','not_assessed','unreviewed',
           p.rarity_reason,p.source_url,0,NULL
    FROM cars v JOIN public.vehicle_production_data p ON p.year=v.year AND lower(btrim(p.make))=v.raw_make
      AND lower(btrim(p.model)) IN (v.raw_model,v.normalized_model)
    CROSS JOIN LATERAL (SELECT private.card_production_revision(p) AS sha) revision
    WHERE p.total_produced>0 AND NOT coalesce(p.quarantined,false) AND nullif(btrim(p.source_url),'') IS NOT NULL
      AND NOT EXISTS (SELECT FROM private.card_production_scope_reviews r
                      WHERE r.production_row_id=p.id AND r.source_revision=revision.sha)
  )
  SELECT id,source_id,source_revision,total_produced,decision,scope_kind,period_kind,geography,uncertainty,rarity_reason,source_url,tier
  FROM receipts ORDER BY id,(decision='selected') DESC,specificity DESC,source_id;
END;
REVOKE ALL ON FUNCTION public.vehicle_card_production_evidence(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_card_production_evidence(uuid[]) TO anon,authenticated,service_role;
COMMENT ON FUNCTION public.vehicle_card_production_evidence(uuid[]) IS
  'Cited production candidates and exact source qualifiers for public cards; selected alone earns a rarity tier. Geography, measurements, conflicts and unknowns remain explicit.';

CREATE OR REPLACE FUNCTION public.vehicle_card_scarcity(p_vehicle_ids uuid[])
RETURNS TABLE(vehicle_id uuid,produced integer,tier text,basis text,production_row_id uuid,source_url text)
LANGUAGE sql STABLE SECURITY INVOKER
BEGIN ATOMIC
  SELECT e.vehicle_id,e.reported_count,e.tier,CASE WHEN e.scope_kind='variant' THEN 'trim' WHEN e.scope_kind='body' THEN 'body' ELSE 'model_year' END,
         e.production_row_id,e.source_url FROM public.vehicle_card_production_evidence(p_vehicle_ids) e WHERE e.scope_status='selected';
END;
COMMENT ON FUNCTION public.vehicle_card_scarcity(uuid[]) IS
  'A model-year or supported variant production count from an exact reviewed source revision. Unmatched, disputed and nonproduction measures never determine card scarcity.';
