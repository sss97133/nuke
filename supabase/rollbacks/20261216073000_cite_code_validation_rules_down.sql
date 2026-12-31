-- Rollback of 20261216073000_cite_code_validation_rules.sql: the cited rows return to uncited, provenance_kind 'unknown'.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

UPDATE public.code_validation_rules SET citation = NULL, provenance_kind = 'unknown'
 WHERE id IN ('d324eaea-68a2-484f-a253-144e8b8bd524', '67379c2b-cb2d-4b25-a542-a207a55fceae', '8a7e1f9f-d886-4856-94f8-f0a5b459f6f0', 'a743a038-bdd2-4bc0-a22c-33b81d89c852', '8f437fa0-9a88-419d-9d4f-60e219436eba', '59c447e1-b78e-4a9d-b529-c16031cf674b', 'aae35b53-9ae0-4ef1-956a-39379c1bc545', 'c0a06c4a-fed7-45b5-8c59-2ade87fa9b3d', '6001df58-7602-4564-b319-336e3d0aa80b', 'a1a608e1-f165-4862-998c-6a1916f8fc13', '2537838a-2953-4355-855d-d9eb2f1b4459', 'b4c8beb3-3398-4e92-9f3d-3fd30632a379', '625a1170-39e0-4268-8a6c-247799bdacac', 'c452ab57-c3b6-49de-89fc-cd167b95e3a5', '7820bbbb-a5dc-4a1a-b139-fc6747673ea6', '2f57ce71-827c-4db7-a7d3-5bbf5dffee9c', '2e34caf2-6c2b-49ba-a5ac-2eeb1bdfe753', '495d98d8-cc63-4295-8c6b-f16e4a467d82', 'f55f2f41-a0ca-4605-af18-77bf12b3a93c', '39226423-2758-4d46-bafa-dae6561f7142', '1e63dd75-3038-4b5b-9ad8-4c2d2be1327b', '61d92638-6116-4c3f-8c6d-16a5662f1726', '6cad29b4-1320-4ee5-bc53-e0254b416a8e', 'cdca7f35-0fe1-47be-a902-c99e8c5cce14', 'dd63e3e4-0331-4c35-9080-31619909e84d', 'baf95bdc-4a03-4006-bc40-325dc9785267', '23421ab3-f00d-45af-bfdf-9d2e8ca3bae6', '5ed6e67d-5103-4c43-bdd5-0f2ee227cb4e', '6685eb48-5018-491b-86c4-bdd1337e0e58', '33122458-815f-449f-a8c3-97788610736b', '1e00a509-bd6d-469f-ba3a-27dd128ef3ca', '2f69e343-b9fe-4808-ada2-bea9a7d81f62')
   AND provenance_kind = 'source_document';

COMMIT;
