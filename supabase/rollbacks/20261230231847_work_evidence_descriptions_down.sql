-- Restore only text installed by 20261230231847_work_evidence_descriptions.sql.
-- Compare the exact UTF-8 digest to preserve subsequent edits.
BEGIN;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;

DO $descriptions$
DECLARE
  item record;
  relation_name text;
  locked_name text;
  target oid;
  existing text;
  actual_type text;
BEGIN
  FOR item IN
    SELECT * FROM (VALUES
      ('public', 'equipment', NULL, NULL, 'a6340f34d5b80cac785224817d6650e91f394477860a1c6516fa424b93baa969', 'Shop equipment ledger. current_value_computed depreciates from purchase_cost × (1 - hours_used_observed / est_useful_life_hours). hours_used_observed is accumulated from equipment_usage_evidence rows (photo-derived). See encyclopedia chapter 05 "How it depreciates assets".'),
      ('public', 'equipment', 'id', 'uuid', 'b80d684cbc0a2c984546300476e99df17a5c2b5f64046550e671a0a8e5e517b3', NULL),
      ('public', 'equipment', 'name', 'text', '4914018b70c4c6b251c415409e67dad9bb05f84d70f34eaa9116a39e25d0860e', NULL),
      ('public', 'equipment', 'category', 'text', '40451d725323a19590c282f94d4240fed00dadc66d95c1965a1b2b80e48180cb', NULL),
      ('public', 'equipment', 'manufacturer', 'text', 'c02c448974a0e45b02ea793421dd6bb2f09be1b5316c39a766fe4c261d0e273d', NULL),
      ('public', 'equipment', 'model', 'text', '64b0b99e07e3bbf57901e9147db151ec0139c1f2564e235f87ba3d7dbd3bcbef', NULL),
      ('public', 'equipment', 'serial_number', 'text', 'ee139f0e94a49f6d2dc2dfd0562fee7cc953ce3b9f4796e5f7d09d24ed672bc0', NULL),
      ('public', 'equipment', 'purchase_date', 'date', '71ac291a3933b43cec8f50541c0c9afcfa2a6ddd54dc118f4b730c98174aafc9', NULL),
      ('public', 'equipment', 'purchase_cost', 'numeric(10,2)', '18253e940e9cbd7d5d7ea42cfe6e3d0931c42b0521472bcbcc824096decebd70', NULL),
      ('public', 'equipment', 'est_useful_life_hours', 'numeric(10,1)', 'c6d4f8a701e6a276cffc6d1fa2f60eb5c1234e6e8c05bfadb14b3b3b2a5c4f75', NULL),
      ('public', 'equipment', 'est_useful_life_years', 'numeric(5,1)', '77ec0bd889bcd15b7e50bea1ae4daeb316894e3f0a8cae42efc9cb6c50c8e548', NULL),
      ('public', 'equipment', 'hours_used_observed', 'numeric(10,1)', '5b022ab26e8112d903c0d66eb0b87a23bdf1212cf42d716483a14b20e0869644', NULL),
      ('public', 'equipment', 'hours_used_last_computed_at', 'timestamp with time zone', 'cd77738e4944468e90af2751b6e7858c7dfd4cddbb6d58dbe944e1e28661fae9', NULL),
      ('public', 'equipment', 'current_value_computed', 'numeric(10,2)', '9abd4099a7fc9232d1ba71bfc2d6daf63223e74a0ce1ebd66b69a359cb1fc777', NULL),
      ('public', 'equipment', 'status', 'text', '7ba64f497a40f273325caf9a8c5959c0a303e90038eed6784e4307748aebe5e1', NULL),
      ('public', 'equipment', 'notes', 'text', 'c823878a798c6c63d9fa010dfb4d5ee7ff56e1bba84283296cb414caab9b1b34', NULL),
      ('public', 'equipment', 'source', 'text', '9c31d4e8a99cfb4761a387c771f9c1963ff1eda44916c0bb869d10afe9e8812d', NULL),
      ('public', 'equipment', 'created_at', 'timestamp with time zone', '6591fbf77c4b7548c592adfdb2b239620443c92ccad7f68e2d95cf119fcba672', NULL),
      ('public', 'equipment', 'updated_at', 'timestamp with time zone', 'df98262bd5dd854a65473fe2531cd0553fc5aeee5ef89b7f915a73a67834eeb6', NULL),
      ('public', 'equipment', 'declared_by_user_id', 'uuid', '2a361dabceaaa6b1d46a19a96b3a285ff14e7bee19753602d7e068a5581fba99', NULL),
      ('public', 'equipment', 'evidence', 'jsonb', 'ea6c5774ad7972c6398ac373ac2b2c4eea6e32c5a0dded90219723e7a1d5ffb2', NULL),
      ('public', 'equipment_usage_evidence', NULL, NULL, '9ec6b19be5cc54b7a39eb8aeb23dd0da12a8e0e6f35d864af9ca929bdb57a48d', 'Per-photo equipment-visible atoms. The cascade target for "tool X is visible in photo Y → +1 use-evidence". Aggregated to update equipment.hours_used_observed.'),
      ('public', 'equipment_usage_evidence', 'id', 'uuid', 'b0a352cd2b2e1cb464c69c4dbc33204fb53770df6efe5551315c75130caed9fb', NULL),
      ('public', 'equipment_usage_evidence', 'equipment_id', 'uuid', 'b8fc5ad429757cfab7a565e80b6e534072e96287e1705af8d2c51bd35b972857', NULL),
      ('public', 'equipment_usage_evidence', 'derived_from_image_id', 'uuid', 'fac79d0154b6c55392c866bcc11cf8e7a5f6c7a114195d4db0652a06798d41a2', NULL),
      ('public', 'equipment_usage_evidence', 'vehicle_id', 'uuid', '70c01f6abb1d92c114d8dc1b72ae9f567707f0f0b45e8619b1dba5c17eaf8316', NULL),
      ('public', 'equipment_usage_evidence', 'technician_id', 'uuid', '5b76a7b43d85cfca1ac41c1276fb8f1830609dc2854a466856cdc58a0edb24ff', NULL),
      ('public', 'equipment_usage_evidence', 'observed_at', 'timestamp with time zone', '1846e2846238832d03bee2671eb7f9dd0383d0a9f48a83d7361dfccd5c230e46', NULL),
      ('public', 'equipment_usage_evidence', 'use_context', 'text', '10f594750e41df0a524111f3a1827a3955d459337ecc049041355870f29d4130', NULL),
      ('public', 'equipment_usage_evidence', 'estimated_use_minutes', 'integer', 'b8372fa15ba1c5929cd7ff1422fcd7c801a91fe5d69b30ee1a0a8573371b6cd6', NULL),
      ('public', 'equipment_usage_evidence', 'visible_state', 'text', '77ee6fc9e8962c961dcf6a676ce6e816720be4cec048b18722cd864959df31c9', NULL),
      ('public', 'equipment_usage_evidence', 'notes', 'text', '15d66f72782548ec4ef0aefb4dd6f8484fbc0dce99f3d0406747b3c977e98e5c', NULL),
      ('public', 'equipment_usage_evidence', 'source_method', 'text', 'ab67c5eaabc68412f77d4602d6a1359b7d5397f848037b77c67a1e6ce9ca7d11', NULL),
      ('public', 'equipment_usage_evidence', 'confidence', 'numeric(3,2)', '387c24541152e0130e0beda44ab163442d7b6c42df47092fdbef07a801430fa1', NULL),
      ('public', 'equipment_usage_evidence', 'created_at', 'timestamp with time zone', '2cc908b06c333ef61de1fbd8538620278240a22be8f5f4aa28a1c297137a44f6', NULL),
      ('public', 'receipt_relation_rules', NULL, NULL, '9c6a0edddc171d6bf6fd777110607e0a028ce97571117895acece3aad611be30', NULL),
      ('public', 'receipt_relation_rules', 'rule_key', 'text', 'ac187b5066fcc997192721fd4499cb7957864602b7798e728684287d819ba364', NULL),
      ('public', 'receipt_relation_rules', 'relation', 'text', '9a15b921c7a134bf0249ea06a87344c83bb3d4e1300c78f6918e13f27f0d130a', NULL),
      ('public', 'receipt_relation_rules', 'establishes', 'boolean', '8e496591155c1364c0524e87d8945a002c7b2d4e65d177e780fe98cf914bc61e', NULL),
      ('public', 'receipt_relation_rules', 'params', 'jsonb', '167ba795d84472789d392a4878ebbc1dc00fe22c223ea08b8dc4a3c849441455', NULL),
      ('public', 'receipt_relation_rules', 'description', 'text', '7d17bf626cb9c01d5213de0e16d2104ae1943d4cb391a6a94f93ceb3efd0518c', NULL),
      ('public', 'receipt_relations', NULL, NULL, '9b1dce63985f3519c99676ec616ae5cdf34c1df0ccb9cff01422583a211d8061', 'receipt_relations_v1: receipt -> receipt edges by rule row (receipt_relation_rules). Written only by receipt_relations_fold; retired, never deleted.'),
      ('public', 'receipt_relations', 'id', 'bigint', 'f00d71b6a5984385e97654e87f85fe0fcee0feedefe7e4cfe074551bfa8be9a2', NULL),
      ('public', 'receipt_relations', 'receipt_id', 'uuid', 'e5d32714f7c7cfd8d582234542f3ab5d0a3aa3f1c8ee45f63cbe7300de36e0d8', NULL),
      ('public', 'receipt_relations', 'related_receipt_id', 'uuid', 'baad8a30f1a49dcca6c87fcc4538cc441efd2ac0ddbcddd5aa2d626d9ca10f14', NULL),
      ('public', 'receipt_relations', 'rule_key', 'text', '241a46b14dc5d126c3cf2bc6cce12f1afcbddadb8a60ff2ccc8a5186518c2f48', NULL),
      ('public', 'receipt_relations', 'basis_ref', 'jsonb', '40fc88a41fa1db1098419ccb76c8e9a6e587aceba78c3f7bd1f191ccc8555885', NULL),
      ('public', 'receipt_relations', 'run_id', 'text', 'fa73e40ca12b2cb96a6a50639ca657403918498e83fd802e472d69d8937338e5', NULL),
      ('public', 'receipt_relations', 'created_at', 'timestamp with time zone', '8b54e695a655bc465fe3fe1fc9210695bba80dfafb710e8509090a881d1869a5', NULL),
      ('public', 'receipt_relations', 'retired_at', 'timestamp with time zone', '4f09463d10c9890149fa8db420cbb9775d13f0a488b536d69d56b504e22dcb4b', NULL),
      ('public', 'receipt_source_custody_rules', NULL, NULL, '86ff30c46159cfcbc3ba234cd8ff1267fc1b4889dab6eefd58131ff9bfc749c1', NULL),
      ('public', 'receipt_source_custody_rules', 'custody_state', 'text', '8c9d8ae284aedb1bb6a7f1251da834cb674e7a0de19b0b9e28f1a9f304f85197', NULL),
      ('public', 'receipt_source_custody_rules', 'rank', 'integer', 'c5569afb615832aad492a33115b982d673705ae6d7ed425d3b54abaec62cbe65', NULL),
      ('public', 'receipt_source_custody_rules', 'source_pattern', 'text', '524e2ff23cfdae1e6425a2dbe8aef712684b99c4922e0f12a68a11d4dcb8db2d', NULL),
      ('public', 'receipt_source_custody_rules', 'unattended_readable', 'boolean', '6fecec931a2e24a46dc483454c7704289787bf409ff07bb8c9a86e7ac4d23eda', NULL),
      ('public', 'receipt_source_custody_rules', 'description', 'text', 'd61d7f7a5cb50b1f810c8b4e764ca347ae1e7b2000b7f7612740f3aaf0f4e286', NULL),
      ('public', 'receipt_vendor_specialties', NULL, NULL, 'e66182dae90605148d207c545a1e4828fb9512b267a217ee0919980309d9ce1f', NULL),
      ('public', 'receipt_vendor_specialties', 'id', 'bigint', '0612e44552570fbf2c5ed9d56c6f54e8baac41a7e50375e633c84a6ec9473bc1', NULL),
      ('public', 'receipt_vendor_specialties', 'vendor_slug', 'text', '701161e022e74df4227d1f0128f9c30fd7388ce2d68d94127d06825a3650fe99', NULL),
      ('public', 'receipt_vendor_specialties', 'vendor_pattern', 'text', '10f9297c805ca0e77a5ee025606193151f485ecfad9adce5a12983d74f73bbc9', NULL),
      ('public', 'receipt_vendor_specialties', 'make', 'text', 'f2ef6f0539b4432af4fc597db6b1cb2e520c1d4871fedc5f374818b7811ff63d', NULL),
      ('public', 'receipt_vendor_specialties', 'model_pattern', 'text', '4babe22adfe331f4c4b7ae2c78790dfe57b6697a73b0b43555d459a121a2e70d', NULL),
      ('public', 'receipt_vendor_specialties', 'year_min', 'integer', '2bde1dd392dc5764dccf05c43f4abe5d00019f832211766ab38395b4dca9835d', NULL),
      ('public', 'receipt_vendor_specialties', 'year_max', 'integer', '4998c00fbdf76a834d9f77c8c59fb926195d01c1608fde14fffa27ac0a6de976', NULL),
      ('public', 'receipt_vendor_specialties', 'vehicle_class', 'text', 'ef3446a4cf79d3d3a4bb723d41bfff07aa6e469f6e01669e4b757d12355babd1', NULL),
      ('public', 'receipt_vendor_specialties', 'citation_url', 'text', '9ee1d4f8d85fde29dfc38edd8e180383552a13d388d66800386cea425cf2494d', NULL),
      ('public', 'receipt_vendor_specialties', 'citation_quote', 'text', 'ec1c6cf23a004cc709fcf05c015acdab910630aa51d7bbc61471111327bef901', NULL),
      ('public', 'receipt_vendor_specialties', 'fetched_at', 'date', '31005e14b24b1e748c606427467688af2dba48e9af110aba8c96e51d53a2add4', NULL),
      ('public', 'technician_work_evidence', NULL, NULL, 'fc9fcd6a4240f4e9620ac2729bb0ce4eb4528c4169fda7f8bd6abfce9a4d54ee', 'Per-photo technician work evidence: one row per photo or observation that shows a technician doing an operation, with specialty, duration and tools visible (grain: technician x source photo). Writer: SQL cascade_technician_evidence (20260523080100_technicians_table). Event time = observed_at; rows 2026-05-29 .. 2026-07-11.'),
      ('public', 'technician_work_evidence', 'id', 'uuid', '4d6fde81aad500473c1a3d239fba7bae3ef754caea5a5a3b54932024de2df6aa', NULL),
      ('public', 'technician_work_evidence', 'technician_id', 'uuid', 'eed7ccd85d9bc932ccb872d5b064c17f186c46b4e78969606a3e982342ef14a2', NULL),
      ('public', 'technician_work_evidence', 'derived_from_image_id', 'uuid', '96ca10db098ffa9166939ec0fde8954bf5ecf0b282f86100c8788fc49e0fc76d', NULL),
      ('public', 'technician_work_evidence', 'derived_from_observation_id', 'uuid', 'f2b9b62d5d03eae808538d439b3421829b9517cc06c6f34d3a861afe79ebe6fd', NULL),
      ('public', 'technician_work_evidence', 'vehicle_id', 'uuid', '305f2b5080256df797071983481c4f056be931b74fad0f2cf8ec29bde156c1bf', NULL),
      ('public', 'technician_work_evidence', 'observed_at', 'timestamp with time zone', '45e82896104faebb10162e505131a4125b3c2f1ea47e8dfc35e2e51771a112fe', NULL),
      ('public', 'technician_work_evidence', 'specialty', 'text', 'd426e64812e31acd11c458b6024664715361a210cfa20c4d8621325d48271806', NULL),
      ('public', 'technician_work_evidence', 'operation', 'text', '5dc6a9cd32b530e04dd2a6165782afbe88a58543dcfedc21065b0a759bfd8877', NULL),
      ('public', 'technician_work_evidence', 'duration_minutes', 'integer', 'cca41ac8d618a3169ca546fde4fdfeb03933fadc4272f6f56d3833ceb3c1cfb2', NULL),
      ('public', 'technician_work_evidence', 'tier_signal', 'text', 'fea1fe25753817c99adb7dd49c1fc88007495e335ffae686d0119575d5b65394', NULL),
      ('public', 'technician_work_evidence', 'tools_visible', 'jsonb', '823a5a6fcca20073868b77db1c7d99337c180dce525cff1dd30cc254042ba1cf', NULL),
      ('public', 'technician_work_evidence', 'ppe_visible', 'jsonb', 'e7941cedd8252544702bb7c7ccfbefa02907884094832690644c36db746b315e', NULL),
      ('public', 'technician_work_evidence', 'notes', 'text', 'bf092cf02df2b2c9cc9c994b08fc690575b9fa6282495bfaf3f8c92e425d39ce', NULL),
      ('public', 'technician_work_evidence', 'source_method', 'text', 'c3bf1c44b47b17f4779060a18c4624833716b0c596eeac253ea913713b9e3a31', NULL),
      ('public', 'technician_work_evidence', 'source_model', 'text', 'ea6bbdbdc988ecf29faf63794a0d98748f2972daefaaec11073f0c4edad44e13', NULL),
      ('public', 'technician_work_evidence', 'confidence', 'numeric(3,2)', '5f3debbc2542737eb4af5f6d83eea2badc262415f607869d4bc346dbbe4c946a', NULL),
      ('public', 'technician_work_evidence', 'created_at', 'timestamp with time zone', '59ffa1d55093e46df31191c82ac98205328ea0a82b0938078522cb62810a5147', NULL),
      ('public', 'technicians', NULL, NULL, '7ef55932c326654ab78bc9b9e85d34023e5d2aced03dbc95c0c02a3e60c5ed9a', 'Technician entity: one row per technician with certifications, specializations, shop and claimed and inferred hourly rate (grain: one technician); 3 tables key to it. Created by 20260523080100_technicians_table; read by api-v1-business-data. Contact columns are private.'),
      ('public', 'technicians', 'id', 'uuid', 'a24e85458199987b7fad107ebcaf5e12072c070aac97530885549d3d1d04cba6', NULL),
      ('public', 'technicians', 'name', 'character varying(255)', 'be8c84ed4691ab0debfa45b19d09b116936e793bcef38d471edaf7830703737e', NULL),
      ('public', 'technicians', 'license_number', 'character varying(255)', 'aab94f60c18b56286a72fa89015f7b2075f6ba0eb87d438c669a2ec44b969df9', NULL),
      ('public', 'technicians', 'certification_level', 'character varying(255)', 'ee69076e42a7b9524872089355fe75829570b39d5c135762ef63a6e69ed2ee36', NULL),
      ('public', 'technicians', 'specializations', 'character varying(255)[]', 'e8844550edb4eae53dc3585ef7edc320ad61e4c962a71a347f1f374a013797aa', NULL),
      ('public', 'technicians', 'shop_id', 'uuid', '4ce222adc4dbdb81d6229a525663b0e9010b52942244705f1742a67e03dce750', NULL),
      ('public', 'technicians', 'hourly_rate_cents', 'integer', '7dea457c5de70b890ba0bbdab1c20a99c2927172f0d0ca041d27495f8703e04c', NULL),
      ('public', 'technicians', 'experience_years', 'integer', '11034d023df1c7b010aada2151e47a13fc61aba248028de36f6504cd97f2ad7a', NULL),
      ('public', 'technicians', 'contact_info', 'jsonb', 'faf7d4e38243410ac9d66bd241172f5694eba636b2a28d13848405c57f0be100', NULL),
      ('public', 'technicians', 'active', 'boolean', 'b9c638194f63ca6c7be562ea4d1af19c187c6191bf2109e08bd14ddae7c31d70', NULL),
      ('public', 'technicians', 'inserted_at', 'timestamp(0) without time zone', '71312fcadd1040c83bfcb4942a5db098bd69987b8d969ee5c4a73c0f77cbbfd3', NULL),
      ('public', 'technicians', 'updated_at', 'timestamp(0) without time zone', 'fb98a87ed40631455931e9a39072f7d1af70fe730e335596d8febc919903506b', NULL),
      ('public', 'technicians', 'contact_id', 'uuid', 'd552fde6255475681f06c2131abe6fb83597fafe1c77564bfb86d41a0942bb8c', NULL),
      ('public', 'technicians', 'user_id', 'uuid', '5dcd84d40f13e13df72cf9c90971a5bd91f4550967781098aa9a1cd1d89382cb', NULL),
      ('public', 'technicians', 'display_name', 'text', '7b0ac00e3f644589b6ecec1e840ada1118305ef17e502239c32eaafd1e7cb9f3', NULL),
      ('public', 'technicians', 'tier_inferred', 'text', '57b16223bbd43dbc23244f3d8906a69e30719d102af3f9bb0b160dece4792d87', NULL),
      ('public', 'technicians', 'tier_multiplier', 'numeric(4,2)', 'b49dc1015b72688e16862325612904ade6d05104db4f85b9ebe4c69537f34a98', NULL),
      ('public', 'technicians', 'tier_evidence_count', 'integer', '4c97a449b7bff062ace43a2b12776ef43a5cf1a3c31adc9ea814300b7c0fa8ab', NULL),
      ('public', 'technicians', 'tier_last_computed_at', 'timestamp with time zone', '03b36f407633566bc3796a150710d4efceac63b27d91fd89b92ae0c9fb11a1bb', NULL),
      ('public', 'technicians', 'claimed_hourly_rate', 'numeric(8,2)', '224439094beb6fc1ccddd557dc2820811446aee0b2ccf61a0f77bbbfe449921e', NULL),
      ('public', 'technicians', 'inferred_hourly_rate', 'numeric(8,2)', '99daa2e4ef6be5ff9fbe8d9b0b15833ae1c9781ebb90fa7b5a963e0bee7acfcb', NULL),
      ('public', 'technicians', 'inferred_rate_confidence', 'text', 'f190723d983afc77243d256cfbfe27a8b8209274fb7f8696670ce93336e33ff8', NULL),
      ('public', 'technicians', 'specialties_jsonb', 'jsonb', '7fd024c16f4b13035965ad1f9bd547355df9e841b60722ae02def292c67c8b8c', NULL),
      ('public', 'technicians', 'pace_metrics', 'jsonb', '791bd7b2e40efd3784a28fce4b781faa28d1f7968446de6acdd2ef45aebcf689', NULL),
      ('public', 'technicians', 'geography_history', 'jsonb', 'ec0f3173043bb40ce0036bcd6c3f53a3481389c1d82988c856cd88ab38df7520', NULL),
      ('public', 'technicians', 'vehicle_makes_touched', 'jsonb', '3b6ce8ef072e240f593249569f27d7f0bedbe20bda4815d6ff9bd8158409d04f', NULL),
      ('public', 'technicians', 'tool_usage_summary', 'jsonb', 'dbaa6f91a8ad7586d93322421864ecaf88dfd79d29c289d13ab3b921012f53e9', NULL),
      ('public', 'technicians', 'ppe_compliance', 'jsonb', 'c03f9a2abdc8d8ff7cf9aba7519698344dbc03df8de882d6f527d5d50ca63392', NULL),
      ('public', 'technicians', 'vehicles_touched_count', 'integer', '519196e8d6c4398e8514a73e082ec99edc241515de33b9b434f0ac6586b8bda7', NULL),
      ('public', 'technicians', 'clients_served_count', 'integer', 'aafb6d9a194bf5b255039d7d3938b3236ae983054f7daa1172746aea7ae1e4e4', NULL),
      ('public', 'technicians', 'certifications_jsonb', 'jsonb', '04f0b089e25c12c71cb8325e6b47272b3940835cc550b4deabbfc79ac6bf6a46', NULL),
      ('public', 'technicians', 'source', 'text', 'a2004c1e1f0f67df65c645ff4d02647e0d4cd2148c693853deae0d2aee75b920', NULL),
      ('public', 'technicians', 'rate_delta', 'numeric', 'd527676bcb08678137e15cf0ab2eddedbb618131dab71b9adae3bb4e53ded10b', NULL),
      ('public', 'work_order_invoices', 'id', 'uuid', 'baa8ec75b4b4373576356b2acc6fe65089d08bafd4d204868d4729f74a94b4c4', NULL),
      ('public', 'work_order_invoices', 'work_order_id', 'uuid', 'cd943272e86486ef491020e4e88f6f7ea02d3f873776f98a39cfd57c6ca26613', NULL),
      ('public', 'work_order_invoices', 'version', 'integer', 'd6ea3e9bb116f31fc65e78f25012a25035316083a7d8849d0b5b8c0115e91e00', NULL),
      ('public', 'work_order_invoices', 'issuer_user_id', 'uuid', '85ce1304bcd5d080b4aad4552f0277a4fa53054bf7e421d6634b41dc75cd82d8', NULL),
      ('public', 'work_order_invoices', 'issuer_role', 'text', 'b243637f9206c2c94d31a845805f2f1a2a25dec44def699ea7db0acd4bb849ed', NULL),
      ('public', 'work_order_invoices', 'issuer_organization_id', 'uuid', '0a55a9f9c66594a5dec2eaaaa5b8894396d35b90ae163d72fdf3949e21ff6866', NULL),
      ('public', 'work_order_invoices', 'quote_id', 'uuid', '72da46c12b81a523f57ac69c6442caecc92547378d96db20a7a8b02f7ac0e9f2', NULL),
      ('public', 'work_order_invoices', 'quote_hash', 'text', '91e5da734499970201eeabe8f232287f29492f0d8fbf9273dae9c281225b8011', NULL),
      ('public', 'work_order_invoices', 'currency', 'text', '5dc08e8d1958dd966fba7ebbe3d7a8835035fb053fd597805b13585340deb100', NULL),
      ('public', 'work_order_invoices', 'lines', 'jsonb', 'a87d7714003d536cf34cc2268df13898813c9006df65f86b5fc2885d41fad890', NULL),
      ('public', 'work_order_invoices', 'total', 'numeric', 'dad1752be47d5ad2afebeb0b21ad3dec545d156ae70779c3f369ec44489140bb', NULL),
      ('public', 'work_order_invoices', 'changes_from_quote', 'jsonb', '8dfe1a7d14e7a1e82e809dbfcbf44452a946a77120ee6fba89d1727193883398', NULL),
      ('public', 'work_order_invoices', 'due_at', 'timestamp with time zone', '7f5bf8fc86c67a83fada0bbe3dccdd3c6fb0c1d3d9f9ffb9512a8ab95dc13ebb', NULL),
      ('public', 'work_order_invoices', 'invoice_hash', 'text', '850a7a707c3c816e40b3362c082ef6c9d76a6422fa3aa27e8b9fa2fadba24e3b', NULL),
      ('public', 'work_order_invoices', 'issued_at', 'timestamp with time zone', '758845a1db78a056870ccbb5bd7658f8e88397ae6fb18d4ade9945663c57715f', NULL),
      ('public', 'work_order_invoices', 'recorded_at', 'timestamp with time zone', '5d181f43214ff79238422701c3fa9f4c29b1187f06b7155dc478ebc1ebf4f783', NULL),
      ('public', 'work_order_payment_witnesses', 'id', 'uuid', '10fcb86547fb36422acb429eee04b2f4494d73482c93fe55b9060e0886e4405d', NULL),
      ('public', 'work_order_payment_witnesses', 'work_order_id', 'uuid', '87fba2ee7992b86c7f39de723b549ecc5623faaddb352c4fdc2321018c6f16b1', NULL),
      ('public', 'work_order_payment_witnesses', 'invoice_id', 'uuid', 'fd4f2d2bf3ec5744f0020619e85b3105c26c42e8cfb4040863481f83ed113854', NULL),
      ('public', 'work_order_payment_witnesses', 'invoice_hash', 'text', 'e13612f7dac1c79a57fc824676a81738850fa95f54eb53be02192113107dcc8a', NULL),
      ('public', 'work_order_payment_witnesses', 'witness_user_id', 'uuid', '2adf36926b717bddd297b28428214a28e50aa0efd606b450f46c7931de4e6ed6', NULL),
      ('public', 'work_order_payment_witnesses', 'witness_side', 'text', '9dd36595c6757f1682ff88a603c89e1567698596a81ca3a86e15cf629392bf10', NULL),
      ('public', 'work_order_payment_witnesses', 'witness_role', 'text', '098efad0158b719f086e32bddaef837efb05c7d24a2c7f6046cd627d7b5219c1', NULL),
      ('public', 'work_order_payment_witnesses', 'amount', 'numeric', '8222590b935e2b7c2fa80342e2dbafc1ed970db2c893e68b5b8da569d3676ce0', NULL),
      ('public', 'work_order_payment_witnesses', 'currency', 'text', '9825f89c6925a74fc1d1946ec5d73d1535b7a6161d92731240badff7fc6be4d3', NULL),
      ('public', 'work_order_payment_witnesses', 'method', 'text', 'e35e7828bb6f00470d9e57b261fb8a117022e9e9ea07bf8095b98ac4131dcdf7', NULL),
      ('public', 'work_order_payment_witnesses', 'paid_at', 'timestamp with time zone', '1c32539acb0d6afefd446d07ff411bbad0e105877dc99f8d284f27032b043aae', NULL),
      ('public', 'work_order_payment_witnesses', 'reference', 'text', '3f1829135ce668cc7718f6a1ca31caccd4bc888574cd8397f583f6e7b2dacd49', NULL),
      ('public', 'work_order_payment_witnesses', 'witnessed_at', 'timestamp with time zone', '6dff9e5b08dcfc5559853dd467350d3f80fc8993a22ba24e79420b0b0daf366a', NULL),
      ('public', 'work_order_payment_witnesses', 'recorded_at', 'timestamp with time zone', 'b96727ee5fb665804ffd106d8f116a3aac64b804147be2e837971ac8c28c5ed0', NULL)
    ) AS edits(ns, rel, field, expected_type, prior, replacement)
    ORDER BY ns, rel, field NULLS FIRST
  LOOP
    relation_name := format('%I.%I', item.ns, item.rel);
    IF locked_name IS DISTINCT FROM relation_name THEN
      EXECUTE format('LOCK TABLE ONLY %s IN SHARE UPDATE EXCLUSIVE MODE', relation_name);
      target := relation_name::regclass;
      locked_name := relation_name;
    END IF;
    IF item.field IS NULL THEN
      existing := obj_description(target, 'pg_class');
    ELSE
      SELECT col_description(target, attnum), format_type(atttypid, atttypmod)
        INTO STRICT existing, actual_type
        FROM pg_attribute
       WHERE attrelid = target AND attname = item.field AND attnum > 0 AND NOT attisdropped;
      IF actual_type IS DISTINCT FROM item.expected_type THEN
        RAISE EXCEPTION 'Review changed type of %.%', relation_name, item.field;
      END IF;
    END IF;
    IF encode(sha256(convert_to(existing, 'UTF8')), 'hex') IS DISTINCT FROM item.prior THEN
      CONTINUE;
    END IF;
    IF item.field IS NULL THEN
      EXECUTE format('COMMENT ON TABLE %s IS %L', relation_name, item.replacement);
    ELSE
      EXECUTE format('COMMENT ON COLUMN %s.%I IS %L', relation_name, item.field, item.replacement);
    END IF;
  END LOOP;
END;
$descriptions$;

COMMIT;
