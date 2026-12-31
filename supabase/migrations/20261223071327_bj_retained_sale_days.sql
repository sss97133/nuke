-- The headline combines the selected lot's printed result and day on the block.
-- The HTML, item, event window and printed run label were checked independently
-- against each digest. Three already-correct sales and every unresolved serial
-- pairing stay out. An earlier show date, a scrape and a posted sale are distinct.
-- Correction only, through the two cited writers. No event, URL, bid, identity,
-- sale status or fee basis moves. Prior values stay in the correction journals.
-- A later revision must cite new evidence and the expected value through the
-- same writers. Replaying this migration cannot reinstate a withdrawn claim.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='26s';
SET LOCAL TIME ZONE 'UTC';

CREATE TEMP TABLE reviewed_bj_run_days ON COMMIT DROP AS
WITH reviewed(vehicle,observation,episode,auction,snapshot,digest,serial_sha,url,lot,amount,previous,was,ran,episode_day,opened,closed,profile_state) AS (VALUES
  ('f7580916-6d25-42fb-b3bf-51051a2e8d7b'::uuid,'0252c6cb-dfa8-479d-bad1-1aff44e97cea'::uuid,'b92b0769-c12c-4455-bb55-2c67b7923ff8'::uuid,
   '8a4ae5b9-50cb-47aa-b895-9c9af4debe4b'::uuid,'e1d26418-c839-400a-85cc-5757c8108058'::uuid,
   'cc754a9f1e545d6c0d3b0241973912c74a951f14ae73655083fb3a2c90e8a282','035d305f79508728ffd6cb726db88c72ea8c369d546933949e56068f65561ac5',
   'https://barrett-jackson.com/palm-beach-2025/docket/vehicle/1950-chevrolet-3100-custom-pickup-288538',
   '715',291500,291500,'2024-01-20'::date,'2025-04-26'::date,'2025-04-24'::date,'2025-04-24'::date,'2025-04-26'::date,'active'),
  ('bdaa21a7-e248-4cb2-9f65-11cbef6b2239'::uuid,'568cc23f-ecab-46b4-9fa3-c234db8bb3e8'::uuid,'78cd63fa-f17f-40ce-94f4-2d36ec39efea'::uuid,
   '2ae29cba-4c69-4dcf-a8c2-8ea1430f7f34'::uuid,'8bfe2a5b-aef9-4299-9a21-24452a36129d'::uuid,
   '58c27bb4530aa7f131118515755710f548582b1d9a2deadceb497a0b700d463c','10782bb53bc5f3363a22ee9951a4aab0d76744143447b45de224fab059f0c750',
   'https://barrett-jackson.com/scottsdale-fall-2024/docket/vehicle/1961-chevrolet-k10-custom-pickup-279740',
   '977',22000,22000,'2024-10-10'::date,'2024-10-13'::date,'2024-10-10'::date,'2024-10-10'::date,'2024-10-13'::date,'active'),
  ('29fbd5e8-d6db-4824-8d9a-91049e7c2e8e'::uuid,'58d2fa67-f572-4efc-941d-5f758246ca48'::uuid,'c092df75-e2ea-4927-9dd6-4ec02b7345a6'::uuid,
   '0c1dbdfe-0f74-4e0f-b7d9-d8e3d7c689ad'::uuid,'82e500c3-6f35-455a-85dd-a082c6b73cd7'::uuid,
   'beb5326f1d42a1e8be6623c7e9ea5138a900f5a67c084e41c3d4438f40ce1a26','de94b55c88cf271cb8ff5aaf908770ea4e071defd49b7078a449c16db72a5dd5',
   'https://barrett-jackson.com/scottsdale-fall-2024/docket/vehicle/1971-dodge-d-100-custom-pickup-279076',
   '931',14300,14300,'2024-10-10'::date,'2024-10-13'::date,'2024-10-10'::date,'2024-10-10'::date,'2024-10-13'::date,'active'),
  ('4c20a5e1-8086-44a7-bba4-1ae5e7e3755f'::uuid,'6e3daf75-4323-49a9-bf1c-eff461431ae0'::uuid,'d8d4e571-3181-46c8-a422-7b7517439eff'::uuid,
   '88b524dd-3719-4a7d-8661-c8967aea9ab2'::uuid,'b4e275a1-c0cb-4567-9bee-f668c54d7839'::uuid,
   '7575307336617675bbec8ae04d35cd85e64c401a099431929ca8d7eb34d7168a','7559b9542310af7ad488c0ef570c1fa07692d5f3a1a4fbf66900956392f437ec',
   'https://barrett-jackson.com/palm-beach-2024/docket/vehicle/1967-ford-f-100-custom-pickup-277753',
   '778',88000,88000,'2024-04-15'::date,'2024-04-20'::date,'2024-04-18'::date,'2024-04-18'::date,'2024-04-20'::date,'pending'),
  ('74ff161f-c7eb-49fb-81e1-82a93819cd41'::uuid,'761f32d7-1b63-4740-aa7c-8baaf1d2bdb6'::uuid,'ef86d574-85c9-43b1-9b4e-5c92e589b23d'::uuid,
   '58cd5810-6680-4859-a2b2-5ec0250b9658'::uuid,'be9c1655-4faf-429a-8f41-8d74f174ff98'::uuid,
   '17ba06ab4b29a0393433326170309101b6e7066ee95ba2b601ee87f158addda2','16b79580d0f1ac13d49e7938f0f38f07791cb37651e813bb14eaa525ec09bd32',
   'https://barrett-jackson.com/scottsdale-2024/docket/vehicle/1969-chevrolet-c10-super-cheyenne-custom-pickup-273394',
   '818.1',165000,165000,'2024-01-20'::date,'2024-01-25'::date,'2024-01-20'::date,'2024-01-20'::date,'2024-01-28'::date,'active'),
  ('788f2e61-5292-4baf-8e69-6b214e526d94'::uuid,'7b142ebc-3aa5-4336-bc85-8e5c05505e7c'::uuid,'775a8312-9363-476a-b996-77c8fd20e018'::uuid,
   'a0470061-6579-48b8-8210-40ac5637068f'::uuid,'5a742184-d74d-436e-89af-545071a2ea14'::uuid,
   '47fb5828981f6b35db2910649b80ca95cdc1f92b507938d10bdd07ca4dfeb2d5','9ce96781a0f97bf097fa7956bd391c8b9c8ce526be67f2dfab74344cd2370102',
   'https://barrett-jackson.com/scottsdale-2024/docket/vehicle/1946-ford-cab-over-custom-truck-274782',
   '1596.1',49500,49500,'2024-01-15'::date,'2024-01-28'::date,'2024-01-20'::date,'2024-01-20'::date,'2024-01-28'::date,'pending'),
  ('9e5971f1-976c-49ea-acbc-f01baa5e8fad'::uuid,'7d8285b9-b84e-463d-920e-841672070301'::uuid,'2192c316-f00d-4afe-afdd-f00a9b038c81'::uuid,
   '5f589592-7566-4707-912c-a8cdb6776717'::uuid,'b0de580f-9ad4-4722-8de8-45c5f060206d'::uuid,
   '07872584064292f1bccd462cb196867b86bef85e4aee85a024623a8bceff288a','766843b506eb5606f15a046d124fe80e4a2c1ceb3db599e182e4bdff0c4dc22f',
   'https://barrett-jackson.com/scottsdale-2024/docket/vehicle/1968-chevrolet-c10-custom-pickup-271116',
   '1318',165000,165000,'2024-01-15'::date,'2024-01-27'::date,'2024-01-20'::date,'2024-01-20'::date,'2024-01-28'::date,'pending'),
  ('8bc12394-e2d0-4493-8e5b-ec3785920d40'::uuid,'822a572a-4ed4-479d-85fe-7a63197b5b71'::uuid,'915f9e8e-e999-4471-a1b7-536b41cd6dc2'::uuid,
   '202b78d1-3d0c-42e1-838c-78a5a1e9e221'::uuid,'5d5cd483-119d-4718-9032-0843744ee283'::uuid,
   'c2522aa662c2d93f050e95ed6c57abb6de006613145c35524f165cbdc16339e3','ddf6c465f1dbf46ba03b0802556d6d33b9904eb62fb14624455650c886df3c65',
   'https://barrett-jackson.com/palm-beach-2024/docket/vehicle/1965-chevrolet-c10-custom-pickup-276725',
   '329',24200,24200,'2024-04-15'::date,'2024-04-19'::date,'2024-04-18'::date,'2024-04-18'::date,'2024-04-20'::date,'pending'),
  ('d8c2b6bb-3a0a-4b4d-9822-18596d8fda3d'::uuid,'96badbd0-f725-4049-a6e1-b8622cf696fe'::uuid,'95875f19-edf3-4975-980a-ebe1d7826f23'::uuid,
   '470b2ba8-e848-4c99-b506-d8a28e56682e'::uuid,'a8ec84c2-96be-4124-9097-18fef4db90e3'::uuid,
   '541c996086c83b6a311112ea31fcf228ae4abcfa6fb724e751a217b076e1cdc4','d28d0472589bb763415d8bb9f6dd88cdb5c2b94e5d8a4439b60f1d7c55f7baf8',
   'https://barrett-jackson.com/scottsdale-2024/docket/vehicle/1950-chevrolet-3100-custom-pickup-275190',
   '1435.1',330000,330000,'2024-01-15'::date,'2024-01-27'::date,'2024-01-20'::date,'2024-01-20'::date,'2024-01-28'::date,'pending'),
  ('4ff978ed-7df1-4bd5-85f7-bd163c8a46d9'::uuid,'9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'01e1dd53-04d1-47fa-b67e-2a5d640df776'::uuid,
   '655f2f35-05d8-4815-ad3f-c8a8c5185f32'::uuid,'4110f5e6-d6a3-4b48-a5c6-dd0b8effe0f7'::uuid,
   '9ec954964d22af1d8a331587be017b8bf1ae9adf09a630e220528c4000de84e2','c88385b6438d666db5e981c5b9c3abd4fe3add74f1e183171d088ce762c49173',
   'https://barrett-jackson.com/palm-beach-2024/docket/vehicle/1951-chevrolet-3100-custom-pickup-277553',
   '761',190300,190300,'2024-04-15'::date,'2024-04-20'::date,'2024-04-18'::date,'2024-04-18'::date,'2024-04-20'::date,'pending'),
  ('65ac0068-e3b9-4d57-a7ee-eae5729ce85d'::uuid,'9b92e89a-49d8-4c6c-b55d-4c84ffdcba35'::uuid,'24693932-b56a-4e8b-842c-b00ee479195b'::uuid,
   '5e87b8bd-36bd-47b3-8470-ac89164ec194'::uuid,'ad34f3a9-e559-4a13-9677-188b7a957ce0'::uuid,
   'ab6c0a86ba93a53619184728632a166719b52a932d4156dad669ba08318b1ebe','dc6861145c4e362282e0023d387b9bc58b688d43144eaf3c296649470b857ac7',
   'https://barrett-jackson.com/northeast-2018/docket/vehicle/1959-chevrolet-apache-custom-pickup-220131',
   '696.1',110000,110000,'2018-01-01'::date,'2018-06-23'::date,'2018-06-23'::date,'2018-06-21'::date,'2018-06-23'::date,'active'),
  ('9ddc5d14-652e-48bf-b62a-13df0fe25202'::uuid,'af57bcc7-a607-4875-8d80-f238dc59a4e9'::uuid,'5fbe1fac-9091-4244-b4f6-dd82c5ff9a0c'::uuid,
   '4932a871-944d-42ca-971a-0d3463d24738'::uuid,'995247d1-3a89-4085-a89b-d2c55c8b7702'::uuid,
   '9309f0106bc9bc8fe53d4e68a4b2a81256b3ee4541f9811a7df1a721a26c262f','98573f19bdbc75bdd28497371f89e06456360b20e03605d1adc249bc67a432bd',
   'https://barrett-jackson.com/scottsdale-2024/docket/vehicle/1982-jeep-cj8-scrambler-pickup-273879',
   '682.1',27500,27500,'2024-01-20'::date,'2024-01-25'::date,'2024-01-20'::date,'2024-01-20'::date,'2024-01-28'::date,'active'),
  ('21684cea-c0f7-4604-ab49-ffedea5cd16a'::uuid,'c60327c7-6b5a-4dfe-a6a2-cea9060b39dd'::uuid,'147bfad4-91b7-4885-8fad-27328ed73764'::uuid,
   '6352bb29-18a6-4952-8830-547f5a43845c'::uuid,'b2bcf6dd-24a3-4f8f-b39e-8dba73ff3d7e'::uuid,
   '125f941207fd429c4b1691a386b1144c3489626300d4baf4783559e10c6ae4e4','571f6cadd1c48cb898d3b88a930bbd43692b085b733f966dad8a0c25fd6b6e03',
   'https://barrett-jackson.com/palm-beach-2024/docket/vehicle/1955-chevrolet-3100-custom-pickup-276593',
   '798',56100,56100,'2024-04-15'::date,'2024-04-20'::date,'2024-04-18'::date,'2024-04-18'::date,'2024-04-20'::date,'pending'),
  ('894805ed-ca5c-4989-89f4-3d42b88b2c3a'::uuid,'d1273ad2-b832-4f3e-bb09-9e6040fa8a9f'::uuid,'53abf1b9-0814-4fa3-ab9b-498c107b2174'::uuid,
   'ed90ac8a-3b8f-492b-b9ad-ee629dacaec6'::uuid,'70cde9a8-87aa-4ce0-bb3e-3405a5059090'::uuid,
   'c460e6f631a83bc4b28a9be6f5627f33bb5631b0057e810eb498b009ef4de977','e1b4a4803c4dc23d312d9b2fa207e76b0a8fd6749871e0055a3e8173d3571b43',
   'https://barrett-jackson.com/scottsdale-2006/docket/vehicle/1994-dodge-ram-pickup-16274',
   '1583',43200,43200,'2006-01-17'::date,'2006-01-22'::date,'2006-01-17'::date,'2006-01-17'::date,'2006-01-22'::date,'active'),
  ('6dffafb8-ba10-4a52-920d-463ef41f1d3f'::uuid,'e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'32d1e477-10d7-47cc-8c36-7576b01e9c3b'::uuid,
   'daca13fe-d430-4b09-9054-3fbfc0d81837'::uuid,'4a501de6-256e-4b3c-8770-92fc033dcf0f'::uuid,
   '8fc6c8560e259ee8d94c3b3d9d7f9a43417ca120378f21ea28c759d04e46da40','34ff391a09d94b001c84c427978041178e59aee767d48e437c02b99b5b95f4f2',
   'https://barrett-jackson.com/scottsdale-fall-2024/docket/vehicle/1956-ford-f-100-custom-pickup-278917',
   '676.1',99000,27000,'2024-10-10'::date,'2024-10-12'::date,'2024-10-10'::date,'2024-10-10'::date,'2024-10-13'::date,'active'),
  ('f4c94f25-12c2-4b1a-bd27-5f60d2888ae1'::uuid,'e3a0f098-a203-4215-a540-80a50211e967'::uuid,'6c227cd7-e8c5-4f1e-8ade-efb6bde0af15'::uuid,
   '2264976f-55a1-428e-be5b-a0b0f564849d'::uuid,'4b1a5c66-8bd0-46a3-93b1-847a4adb55d6'::uuid,
   '1173fbe33fbdbae8ecac61657520f4984e756e22ddabb0524771d71e030982bb','337cb1a7d1f5521e183dff92c369ebeb3a66e10a21c1a25e759b68d4f5f628f6',
   'https://barrett-jackson.com/scottsdale-fall-2024/docket/vehicle/1970-chevrolet-c10-custom-pickup-278686',
   '349',46200,46200,'2024-10-15'::date,'2024-10-11'::date,'2024-10-10'::date,'2024-10-10'::date,'2024-10-13'::date,'pending'),
  ('83007594-6d63-4104-b43b-dc56c37bd35b'::uuid,'fad0e104-cf33-457f-8882-c113b84a3410'::uuid,'bbf98dc9-b596-4978-8764-dc8cf9cfe8c2'::uuid,
   'adc4933f-7453-4963-9518-54b55f3c74e8'::uuid,'f7dad340-efaf-4523-b1c6-a5b7083dcf39'::uuid,
   '847b67c6554c8ffe06c1c927a226e5666d8bd583e799299e2fb9ce1ee488be85','a228b2c2684dc873f47e7ebc4c36704487e54b497e46a02dd82c4029fec0c28b',
   'https://barrett-jackson.com/palm-beach-2024/docket/vehicle/1967-chevrolet-c10-custom-pickup-277853',
   '817',38500,38500,'2024-04-18'::date,'2024-04-20'::date,'2024-04-18'::date,'2024-04-18'::date,'2024-04-20'::date,'active'),
  ('8d940aff-70df-4e3f-a4af-ce00a83643cb'::uuid,'fb1f7b18-011a-48ee-9a65-c87b5d35f77c'::uuid,'32cfccd4-f2df-49a3-b45b-008b52761b3c'::uuid,
   '0cee8c9c-8231-4695-ad5d-f65d20c390e7'::uuid,'ce1c7db2-802e-4929-be13-7816570449e3'::uuid,
   'ccc424b4e7048a71231779c8196e38259c7d1ecdeeda537d30cc31d1d42a2fe8','682537a68965d477bb78a2c695444ee85f8e0679d3586b1862baeb558dd2000e',
   'https://barrett-jackson.com/scottsdale-fall-2024/docket/vehicle/1968-chevrolet-c10-custom-pickup-279135',
   '818',110000,110000,'2024-10-10'::date,'2024-10-12'::date,'2024-10-10'::date,'2024-10-10'::date,'2024-10-13'::date,'active')
)
SELECT p.*, s.fetched_at, v.sale_status, v.high_bid, v.winning_bid, v.sold_price, v.listing_url, v.discovery_url,
       v.canonical_outcome, v.auction_outcome, v.reserve_status, v.vin, v.year, v.make, v.model
FROM reviewed p
JOIN public.vehicles v ON v.id=p.vehicle
JOIN public.vehicle_observations o ON o.id=p.observation AND o.vehicle_id=v.id
JOIN public.listing_page_snapshots s ON s.id=p.snapshot
JOIN public.vehicle_events e ON e.id=p.episode AND e.vehicle_id=v.id
JOIN public.auction_events a ON a.id=p.auction AND a.vehicle_id=v.id
WHERE v.is_public AND v.status=p.profile_state AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
  AND v.listing_kind='vehicle' AND v.owner_id IS NULL AND v.user_id IS NULL AND v.uploaded_by IS NULL
  AND encode(sha256(convert_to(v.vin,'UTF8')),'hex')=p.serial_sha
  AND v.canonical_platform='barrett-jackson' AND v.canonical_outcome='sold' AND v.auction_outcome='sold'
  AND v.sale_status=CASE p.profile_state WHEN 'pending' THEN 'available' ELSE 'sold' END
  AND v.sale_price=p.previous AND v.sale_date=p.was AND v.canonical_sold_price=p.previous
  AND v.sold_price IS NOT DISTINCT FROM CASE WHEN p.profile_state='pending' THEN p.previous END
  AND v.bat_sold_price IS NULL AND v.bat_sale_date IS NULL AND v.source='barrett-jackson'
  AND v.sale_price_fx_provider IS NULL AND v.sale_price_fx_date IS NULL
  AND v.sale_price_fx_rate IS NULL AND v.sale_price_fx_source IS NULL
  AND v.sale_price_usd IS NULL AND v.sale_price_currency IS NULL AND v.is_for_sale IS FALSE
  AND v.auction_end_date IS NULL AND v.auction_status IS NULL AND v.asking_price IS NULL
  AND (v.reserve_status IS NULL OR v.reserve_status='no_reserve')
  AND (v.winning_bid IS NULL OR v.winning_bid=CASE p.lot WHEN '715' THEN 159500 ELSE p.amount END)
  AND (v.high_bid IS NULL OR v.high_bid=CASE p.lot WHEN '715' THEN 159500 ELSE p.amount END)
  AND NOT public.vehicle_sale_price_untrusted(v.id,p.amount)
  AND NOT EXISTS (SELECT FROM public.field_evidence f WHERE f.vehicle_id=v.id
    AND f.status IS DISTINCT FROM 'rejected' AND f.status IS DISTINCT FROM 'superseded'
    AND (f.field_name='sale_date' OR (f.field_name='sale_price' AND f.proposed_value IS DISTINCT FROM p.amount::text
      AND NOT (p.lot='715' AND f.id='c222524b-1815-4ba3-8272-aa52565c3a22' AND f.proposed_value IS NOT DISTINCT FROM '159500')
      AND NOT (p.lot='676.1' AND f.id='ff50b4cf-69aa-4696-a240-ccbcf448be62' AND f.proposed_value IS NOT DISTINCT FROM '27000'))))
  AND o.kind='listing' AND o.source_id='755185e3-3d21-4373-b806-ddcbf0d5e39c'
  AND o.extraction_method='retained_native_fields_v1' AND NOT o.is_superseded
  AND public.retained_native_listing_source(o)
  AND NOT EXISTS (SELECT FROM public.vehicle_observations alt
    WHERE alt.vehicle_id=v.id AND NOT alt.is_superseded AND (
      (nullif(trim(alt.structured_data->>'vin'),'') IS NOT NULL AND upper(trim(alt.structured_data->>'vin'))<>v.vin) OR
      (alt.kind='sale_result' AND alt.extraction_method='backfill-sale-results'
       AND alt.structured_data->>'sale_price' IS DISTINCT FROM p.amount::text
       AND (p.lot='715' AND alt.id='5f64f39f-353f-4abf-9d7a-24c601a5f6f4'
         AND alt.structured_data->>'sale_price'='159500' AND public.canonical_listing_url(alt.source_url)=public.canonical_listing_url(o.source_url)) IS NOT TRUE
       AND NOT (p.lot='676.1' AND alt.id='482518ba-17c0-4701-adea-1e91bea78c46')) OR
      (alt.kind='sale_result' AND alt.extraction_method IS DISTINCT FROM 'backfill-sale-results'
       AND alt.structured_data->>'sale_price' IS NOT NULL AND
       (public.canonical_listing_url(alt.source_url) IS DISTINCT FROM p.url
         OR alt.structured_data->>'sale_price'<>p.amount::text))))
  AND s.platform='barrett-jackson' AND s.success AND s.http_status=200 AND s.html_sha256=p.digest
  AND public.canonical_listing_url(s.listing_url)=p.url AND p.ran BETWEEN p.opened AND p.closed
  AND s.fetched_at > (p.ran::timestamp AT TIME ZONE 'UTC')
  AND e.source_platform='barrettjackson' AND e.event_type='auction'
  AND e.duplicate_of_event_id IS NULL AND e.event_status='sold' AND e.sale_outcome='sold'
  AND e.final_price=p.amount AND e.currency_code='USD' AND public.canonical_listing_url(e.source_url)=p.url
  AND e.sold_at=(p.episode_day::timestamp AT TIME ZONE 'UTC')
  AND (e.lot_number=p.lot OR (p.lot='818.1' AND e.lot_number IS NULL))
  AND e.price_kind IS NULL AND e.identity_check IS NULL AND e.price_basis_conflict IS NOT TRUE
  AND coalesce(cardinality(e.source_suspect),0)=0 AND e.price_verification IS NULL
  AND (e.sale_truth_role IS NULL OR (p.lot='696.1' AND e.sale_truth_role='hammer_unverified'
       AND p.ran=p.episode_day AND p.amount=p.previous))
  AND a.source='barrett-jackson' AND a.outcome='sold' AND a.duplicate_of IS NULL
  AND a.winning_bid=p.amount AND a.lot_number=p.lot AND public.canonical_listing_url(a.source_url)=p.url
  AND NOT EXISTS (SELECT FROM public.vehicle_listing_identity_conflicts c WHERE c.vehicle_id=v.id
    AND c.retired_at IS NULL AND public.canonical_listing_url(c.url)=p.url)
  -- A second nonduplicate event can only be Grizzly's earlier sale or
  -- the already disqualified Conceptcarz ask against the Ram.
  AND NOT EXISTS (SELECT FROM public.vehicle_events q WHERE q.vehicle_id=v.id
    AND q.id<>e.id AND q.duplicate_of_event_id IS NULL
    AND ((p.lot='715' AND q.id='9f0c2964-f8ba-4bc2-99e8-cd35c22c3f76'
          AND q.source_platform='barrettjackson' AND q.event_status='sold' AND q.final_price=159500
          AND q.sold_at='2024-01-20 00:00+00' AND public.canonical_listing_url(q.source_url)=public.canonical_listing_url(o.source_url))
      OR (p.lot='1583' AND q.id='bd2b8315-b53d-4c88-b338-93081cebb162' AND q.source_platform='conceptcarz'
          AND q.sale_truth_role='ask' AND 'vehicle_id'=ANY(q.source_suspect))) IS NOT TRUE)
  AND NOT EXISTS (SELECT FROM public.auction_events q WHERE q.vehicle_id=v.id AND q.duplicate_of IS NULL
    AND (q.source='barrett-jackson' AND q.outcome='sold' AND
      ((public.canonical_listing_url(q.source_url)=p.url AND q.lot_number=p.lot AND q.winning_bid=p.amount)
       OR (p.lot='715' AND q.winning_bid=159500 AND q.lot_number='1324.1'
          AND public.canonical_listing_url(q.source_url)=public.canonical_listing_url(o.source_url)))) IS NOT TRUE)
  AND NOT EXISTS (SELECT FROM jsonb_array_elements(v.provenance_metadata->'sale_provenance_corrections') q
    WHERE (q->>'field' IN ('sale_price','sale_date') AND (q->>'field'='sale_price'
      OR q->'corrected'='null'::jsonb OR coalesce(q#>>'{source,type}','') NOT IN ('listing_url','barrett_jackson_episode_sold_at')))
        OR q#>>'{source,basis}'='retained_bj_lot_run_day_v1')
  -- The second appearance is already the vehicle's sold amount and
  -- linked result. Keep the 2024 listing and both bids as recorded.
  AND ((p.lot<>'715' AND o.source_identifier='retained-native-fields:'||p.snapshot||':publisher-style-v2'
        AND o.source_url=s.listing_url AND o.structured_data->>'source_capture_sha256'=p.digest)
    OR (p.lot='715' AND p.amount=291500 AND v.winning_bid=159500 AND v.high_bid=159500
        AND public.canonical_listing_url(o.source_url)='https://barrett-jackson.com/scottsdale-2024/docket/vehicle/1950-chevrolet-3100-custom-pickup-271988'
        AND s.metadata->>'vehicle_id'='b3875ac6-7fff-4a54-bd88-c5ebeaed0844'
        AND EXISTS(SELECT FROM public.vehicle_events prior WHERE prior.id='9f0c2964-f8ba-4bc2-99e8-cd35c22c3f76'
          AND prior.vehicle_id=v.id AND prior.duplicate_of_event_id IS NULL)))
  -- One price is also wrong. The displayed URL has a live identity
  -- conflict. Its own captured Thunderbird page has a different serial.
  -- Require the original F-100 result and both price records to survive.
  AND (p.previous=p.amount OR
    (p.lot='676.1' AND p.previous=27000 AND p.amount=99000 AND v.winning_bid=p.amount AND v.high_bid=p.amount
     AND public.canonical_listing_url(v.discovery_url)=p.url
     AND v.listing_url='https://barrett-jackson.com/palm-beach-2008/docket/vehicle/1956-ford-thunderbird-convertible-63904'
     AND EXISTS (SELECT FROM public.vehicle_listing_identity_conflicts c
       JOIN public.listing_page_snapshots t ON t.id='6372777b-1580-4641-a0e1-f56a7b4f9ac1'
        AND t.html_sha256='09359bceee80ecd251da850921d59b9a78bac23681f9353d6be212ffa8ebb10e'
        AND t.success AND t.http_status=200 AND t.platform='barrett-jackson'
        AND public.canonical_listing_url(t.listing_url)=v.listing_url
       WHERE c.vehicle_id=v.id AND c.url_field='listing_url' AND c.url=v.listing_url AND c.retired_at IS NULL
         AND c.conflict_kind='page_vin_on_other_vehicle' AND c.record_vin=v.vin
         AND encode(sha256(convert_to(c.page_vin,'UTF8')),'hex')='4ea35df9335b3ea2ae93cbe820b0ebbd0f9fc82d60a4a88bcc4a297fa3cbeca3')
     AND EXISTS (SELECT FROM public.vehicle_observations result
       WHERE result.id='919ef63e-e643-4962-9491-c02803a1ae32' AND result.vehicle_id=v.id
         AND result.kind='sale_result' AND result.extraction_method='html_parse' AND NOT result.is_superseded
         AND result.content_hash='883fe90bc3f2605b0c96c3252decb3d8e154a2e5e603b5b569d78a0723416a80'
         AND public.canonical_listing_url(result.source_url)=p.url
         AND result.structured_data @> '{"sale_price":99000,"sale_status":"sold","auction_outcome":"sold"}')
     AND EXISTS (SELECT FROM public.vehicle_observations legacy
       WHERE legacy.id='482518ba-17c0-4701-adea-1e91bea78c46' AND legacy.vehicle_id=v.id
         AND legacy.kind='sale_result' AND legacy.extraction_method='backfill-sale-results' AND NOT legacy.is_superseded
         AND legacy.source_url=v.listing_url AND legacy.structured_data->>'sale_price'='27000')
     AND EXISTS (SELECT FROM public.field_evidence exact
       WHERE exact.id='d4498869-0274-4b0d-a30d-99b284b6317c' AND exact.vehicle_id=v.id
         AND exact.field_name='sale_price' AND exact.proposed_value='99000' AND exact.source_type='barrett-jackson'
         AND exact.status='pending' AND public.canonical_listing_url(exact.supporting_signals#>>'{0,url}')=p.url)
     AND EXISTS (SELECT FROM public.field_evidence stale
       WHERE stale.id='ff50b4cf-69aa-4696-a240-ccbcf448be62' AND stale.vehicle_id=v.id
         AND stale.field_name='sale_price' AND stale.proposed_value='27000' AND stale.source_type='barrett-jackson_listing'
         AND stale.status='accepted' AND stale.assigned_by IS NULL AND stale.document_id IS NULL
         AND stale.supporting_signals='[]' AND stale.contradicting_signals='[]')
     AND NOT EXISTS (SELECT FROM public.field_evidence rival
       WHERE rival.vehicle_id=v.id AND rival.field_name='sale_price'
         AND rival.status NOT IN ('rejected','superseded') AND rival.id NOT IN
           ('ff50b4cf-69aa-4696-a240-ccbcf448be62','d4498869-0274-4b0d-a30d-99b284b6317c'))))
ORDER BY v.id
FOR UPDATE OF v, o, e, a, s;

DO $apply$
DECLARE
  item record;
  receipt jsonb;
  cite jsonb;
  specs jsonb;
  reason text := 'Align the headline with the exact Barrett-Jackson sold lot and its printed local run day';
  verdict jsonb;
  n integer := 0;
BEGIN
  FOR item IN SELECT * FROM reviewed_bj_run_days ORDER BY vehicle LOOP
    cite := jsonb_build_object(
      'type','listing_page_snapshot','ref',item.url,'basis','retained_bj_lot_run_day_v1',
      'snapshot_id',item.snapshot,'html_sha256',item.digest,'captured_at',item.fetched_at,
      'event_id',item.episode,'auction_id',item.auction,'lot_number',item.lot,
      'identity_observation',item.observation,'run_day',item.ran,'precision','day',
      'reported_amount',item.amount,'currency','USD','amount_basis','house_published',
      'field','vehicle.attributes.run_datetime','checked_against','run_date, event dates and sold flag');
    specs := jsonb_build_object('sale_date',jsonb_build_object('value',item.ran,'expected',item.was));

    IF item.amount<>item.previous THEN
      cite := cite || jsonb_build_object('other_listing',item.listing_url,
        'other_snapshot_id','6372777b-1580-4641-a0e1-f56a7b4f9ac1',
        'sale_result_id','919ef63e-e643-4962-9491-c02803a1ae32',
        'finding','The old parent amount had only a backfill against a different vehicle. The F-100 lot and result both report 99000.');
      PERFORM FROM public.field_evidence f
        WHERE f.id='ff50b4cf-69aa-4696-a240-ccbcf448be62' AND f.vehicle_id=item.vehicle
          AND f.field_name='sale_price' AND f.status='accepted' AND f.proposed_value=item.previous::text
          AND f.source_type='barrett-jackson_listing' AND f.document_id IS NULL AND f.assigned_by IS NULL
          AND f.supporting_signals='[]' AND f.contradicting_signals='[]' FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Stale F-100 attribution'; END IF;
      receipt := public.correct_field_evidence(ARRAY['ff50b4cf-69aa-4696-a240-ccbcf448be62'::uuid],'superseded',cite,'agent');
      IF (receipt @> '{"ok":true,"changed":1,"already":0,"status":"superseded"}') IS NOT TRUE THEN
        RAISE EXCEPTION 'F-100 evidence correction refused';
      END IF;
      IF NOT EXISTS (SELECT FROM public.field_evidence f
         WHERE f.id='ff50b4cf-69aa-4696-a240-ccbcf448be62' AND f.vehicle_id=item.vehicle
           AND f.status='superseded' AND f.proposed_value='27000'
           AND f.contradicting_signals#>'{-1,source}'=cite
           AND f.contradicting_signals#>>'{-1,correction,from_status}'='accepted') THEN
        RAISE EXCEPTION 'Missing F-100 attribution receipt';
      END IF;
      specs := specs || jsonb_build_object('sale_price',jsonb_build_object('value',item.amount,'expected',item.previous));
    END IF;

    receipt := public.correct_vehicle_sale_provenance_batch(jsonb_build_array(
      jsonb_build_object('vehicle_id',item.vehicle,'source',cite,'corrections',specs)),'agent',reason);
    IF (receipt @> jsonb_build_object('ok',true,'vehicles_corrected',1,
         'fields_corrected',CASE WHEN item.amount<>item.previous THEN 2 ELSE 1 END,
         'stale','[]'::jsonb,'missing','[]'::jsonb,'superseded','[]'::jsonb)) IS NOT TRUE THEN
      RAISE EXCEPTION 'Sale correction refused for %', item.url;
    END IF;

    SELECT public.vehicle_sold_event_source(item.vehicle,item.amount) INTO verdict;
    IF public.canonical_listing_url(verdict->>'url') IS DISTINCT FROM item.url OR NOT EXISTS (
      SELECT FROM public.vehicles v
      WHERE v.id=item.vehicle AND v.sale_price=item.amount AND v.sale_date=item.ran
        AND v.canonical_sold_price=item.amount AND v.canonical_outcome='sold' AND v.canonical_platform='barrett-jackson'
        AND v.sale_price_currency IS NULL AND v.sale_price_usd IS NULL
        AND (v.sale_status,v.auction_outcome,v.sold_price,v.high_bid,v.winning_bid,v.reserve_status,
             v.listing_url,v.discovery_url,v.vin,v.year,v.make,v.model,v.status) IS NOT DISTINCT FROM
            (item.sale_status,item.auction_outcome,item.sold_price,item.high_bid,item.winning_bid,item.reserve_status,
             item.listing_url,item.discovery_url,item.vin,item.year,item.make,item.model,item.profile_state)
        AND NOT EXISTS (SELECT FROM jsonb_each(specs) z
          WHERE NOT EXISTS (SELECT FROM jsonb_array_elements(v.provenance_metadata->'sale_provenance_corrections') q
            WHERE q->>'field'=z.key AND q->'source'=cite AND q->>'original'=z.value->>'expected'
              AND q->>'corrected'=z.value->>'value'))
    ) THEN RAISE EXCEPTION 'Incomplete or mismatched Barrett-Jackson sale for %',item.url; END IF;
    n:=n+1;
  END LOOP;
  RAISE NOTICE 'Cited Barrett-Jackson sale days corrected: % of 18 reviewed', n;
END $apply$;
COMMIT;
