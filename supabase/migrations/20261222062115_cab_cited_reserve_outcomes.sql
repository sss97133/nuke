-- Each reviewed page has the same amount in the main ended bar and the
-- auction house's explicit reserve-miss panel. Its discussion omitted the
-- closing notice. All raw page hashes were independently verified before
-- review. The event, observation, page, vehicle and auction stay linked.
-- No seller, bid, price, buyer, result time or historical testimony changes.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1s';

-- Lock only the still-open correction set. Drift or another lot disqualifies
-- the row, including a newer capture, a different owner or an existing sale.
CREATE TEMP TABLE cab_reserve_candidates ON COMMIT DROP AS
WITH reviewed(lot,vehicle,auction,event_id,observation,snapshot,sha,closed,bid,bids) AS (VALUES
  ('30MYRL2p','252f582e-a74f-4734-9dd7-8cc479c632f1'::uuid,'8196683a-1420-431e-ab18-5b1b5bd25f80'::uuid,'43bd5836-e806-4ce9-adfb-ce6bd87f7b21'::uuid,
   '84e5fe34-c946-4af5-a1bf-96a7c03cdf3a'::uuid,'e8e0439e-9b4f-4bff-83b7-a148b531c6b4'::uuid,'a37e78827ba2442733320d92a9364fd9baf4a53703635f0cf9f72443dc410618',
   '2026-12-07 20:01:00+00'::timestamptz,11000,40),
  ('30PGdq4G','d49f9ef6-f6d0-414c-9f0c-278c1be46d14','715ed257-00ad-46fa-ae92-c7d2c19ba4c8','39db27bd-75f8-4766-9184-d1b6ebd9f2d8',
   '76cc848f-afec-42cc-b4cf-9167f7144905','931f79ed-50db-4ded-b5f1-947ca42fea6b','d3504f7872f49fc0f757042fd2aed899fda8fb837f306c072307f837fd1c5460',
   '2026-12-18 20:53:00+00',85000,36),
  ('356meNpR','5194490b-3998-4b4b-a3fb-7a86ad0c8198','408543e7-8758-4566-8a2a-531d674d0dd0','cf20530f-a0c7-4ca0-9f5d-8c4ca64c0df5',
   'd873f1b6-6ac0-4415-8ceb-1146db7a4364','30b7a3fa-0cb0-49ac-99c6-9e3519c6695c','3965d32b39b71357effb472fcae2976db565db0ac0e45ebfb388c7cdea177ea8',
   '2026-12-08 20:26:00+00',101500,3),
  ('36Ll2AYB','85b1a5a7-ed6c-4d67-93b7-968819d60113','763b1778-d252-4e3c-81ca-fe341af50540','ac9def68-a574-4bef-b143-fd951bbdfaf7',
   'f7291341-3828-4e11-a5ee-5136908ba6f1','b15c7936-194d-4701-b701-997588aba6d9','3ba767e4fd21be39cb5fbf409138ca633eab81bbb9ecc0a876098a5142b541dc',
   '2026-12-08 19:11:00+00',10000,67),
  ('3B5qbYEV','46ee54bf-d040-49fb-8f5e-e8f46a04a0ff','bbe49861-7685-404c-adf1-c3d1cc01c480','7c9ac0f2-0748-4078-83a1-337c2d01027f',
   'be286978-cf95-493a-8747-3a3a39591655','00aa793c-201a-43ee-a229-8e88742f77dc','4bae88037424f4e620f6299fcbf6f97127e9f310cf77b1be19732960eac0ce17',
   '2026-12-07 19:02:00+00',17750,35),
  ('3gnQpRN8','d12d73a3-12a2-4599-9a97-9de2ac9cf5fc','1cd6c24d-5e71-4e39-886e-7405880a26e5','a4d98410-30f2-48b4-9c5d-b78ae4efe9a4',
   '4bc6ee8e-5b23-49ac-8513-caea29b3fb29','341eb50e-3980-4786-bca1-9c27b7765c50','7b26cbe5bec66f1ffa64c37359d52ac09b74be9332aad40a9346ed0bd2de4979',
   '2026-12-09 20:13:00+00',29250,27),
  ('3go0apmo','92bcbaf8-5982-47d2-bed7-e11d913e914d','327bee7d-0513-4919-8bad-906316a2410e','61cbdd5d-ed46-447d-8b0e-a238d6a4421d',
   '2a5d4128-5c85-49ca-941d-7a33ba8fc514','8f63af9c-5171-46b6-8295-2d5cad1d942a','50c861f8254160a8071fbc0af410a30c5cd1c0c1ca295eae02b269f98a2fefa1',
   '2026-12-07 19:05:00+00',30250,37),
  ('3LaeGY40','708c8ed2-a001-42d3-b5f4-a57f0f1314c0','359f152b-bf6e-4c47-867a-dc8c663e8592','412a0d6d-506a-4803-a5bf-cd25bf9617e3',
   '289ed667-1ac7-4a56-b96a-26b76d480eff','67c39f99-cc4b-4b94-8963-167b2a5f4851','d73f9d4efe4b42afcc476b088fa59e401958271053341d7233c9007d3170abe7',
   '2026-12-14 18:32:00+00',241000,46),
  ('3LaLkQEW','02e2e822-a9b1-4f62-93cd-060329fcc45b','b7d8caad-0255-4b0a-a61a-2c60a8c97beb','28eb2a31-4d54-4178-90ba-6ec4936f75f3',
   '44719daa-6df0-432a-99e5-94149a5a79c0','3d642e64-db72-4581-a101-88972030df10','5e4d418ee1c36c89f7669a8943ce4b74b19d487ae37dcf6ad7ac76ebd58dd965',
   '2026-12-10 19:45:00+00',70000,37),
  ('3OANG1ay','ef036f36-2e52-4419-b0e9-1b8cfcb17629','c9ca61b2-af52-4833-a977-c4cfb79cec3f','ae7e1954-cfc4-4faa-b07d-0e879165e3dd',
   '93177af9-74ed-4d5b-a941-87abf1523c0a','bcb9c194-ab9d-49f0-8631-6a5073dca2ea','290746624cc644cdd275da5e4fa678f97dd3d7d94661f136230db50dce1b26cf',
   '2026-12-08 18:56:00+00',11000,49),
  ('3oeXql4w','75527cca-ea1a-4b63-8c3c-25fd1cdfe12e','50fb1539-5417-4952-b6aa-18266efd979c','ffdbe71c-2e39-4917-89dd-431e787ce093',
   'dc451a93-1e24-4d80-b969-c2dbec49739b','8327b523-ea29-4dd2-bff8-9cb4e4c64d71','cb1e09780138113041c2516e4522f2f9bbe614263700f33f948856eaf8a8bb22',
   '2026-12-10 20:03:00+00',8400,14),
  ('3oPXElQm','0959874c-555c-44b1-b6e2-5bfb807563aa','abf42822-a974-4bef-a30a-feea972fb08a','c3d017af-6f50-4de9-b284-600667713e04',
   'e0df1ca0-cf46-4381-a90a-86bfd58bcb0b','40d47150-c415-4cb8-9304-77b7dfec1c3c','8903c46e5b2fcb3e52e80547a1d454f0f391a1cc7d9943de63078ed7a8287d1e',
   '2026-12-14 19:27:00+00',9900,28),
  ('3oQX1lJV','2a6ffad9-52d6-4fcd-855e-aec8015ddab7','1f005635-9b64-4385-bbff-92bef43b45a2','d0e80d56-f80a-488e-89d0-a3f48c6387f9',
   '7212f2a1-f224-4185-8ace-5c0cb9ff9575','7e324917-ec88-42bb-a433-cc9fe0fbeabf','1ee8f355878a35101425b494f90da29d234d921caf18acbc1e6c6730f1ed7547',
   '2026-12-10 20:21:00+00',92000,17),
  ('3OZvnBlm','2d4a2b1b-a737-4a69-8fe9-8e63137f3688','db016c7a-3a84-41d2-bdff-aad690bec015','411af3e5-5aef-444e-990c-c8fe9f9a249b',
   '08006543-1662-4b27-af9a-be339f78bb40','54e6e695-ae81-44a7-97ac-ce2fd70eeb57','bf63cb4874ce00a5f1861685db8d32bfb56edbc29a766b8c0673324493273203',
   '2026-12-14 19:34:00+00',19995,18),
  ('3yAz7AeR','90fa0a69-3645-4c67-8ff4-62cc48afd007','13097317-686d-45d1-b8f4-a7973aa779d6','0aa4f900-9174-408a-bba7-82d1f6d7e80d',
   'f092174b-d2a3-40b4-a756-9aae39f3a407','a9b89e26-739a-4dcd-bc7a-98df1ad44d97','a3e7d1ae5290f3c35af600baadc959bffe4d7ec7541ce79c61326fb3a5962dfd',
   '2026-12-18 19:44:00+00',14200,44),
  ('3ylz50md','2dfaae15-2c4e-46fc-be05-d6a2ea38b1ce','47da8eaa-38da-42ff-b831-ef167651f895','e6f0b29d-0a33-4482-a362-0026510d12f1',
   'c73bb10f-615c-432b-b866-92d99bdc80eb','f6dccc4a-4211-478e-ba38-8bd338c72a70','c03dc60eae4b85c490fb0a330c417ee235d163c37252f15c9f2f508549951476',
   '2026-12-07 19:24:00+00',9600,31),
  ('3zxWxPRd','e86c117e-b856-49de-a23b-82dde0bf8877','e28e3eeb-ffa6-44f9-ac13-dd758810faf2','30587637-d5e6-4f24-a65c-6f5bd23cf6fe',
   'cf8cb576-bd01-4168-a39d-fd7621ca6280','a8f57563-9120-49b1-8d5d-eba8c27fcde8','e93a06883df87c7aa42456f09e6af9fb3376c64cdd76ffa0298f65d281656b16',
   '2026-12-18 19:54:00+00',27777,30),
  ('3zZAwX2j','ddba9df2-f3df-49e4-841d-ed4f6bcbb63a','9b57fb31-ccc3-41cb-b79b-0032a405df48','6f2b9546-dd7e-4d2f-8fea-0519e9a5fb4c',
   '6e32c82b-7cb6-414b-96e1-61a926a2ddff','31c572db-f000-4e75-ab6a-55d54a38f0ba','da52de67594d6f2c9f234b1c7b5b0e061343f84576dd1b3651ef728dcbd9c494',
   '2026-12-09 19:38:00+00',8901,21),
  ('92xawn2x','7f445fe4-e621-4f9d-a78a-c829cf902192','2a0b2e4c-647a-4637-8b66-e522e29b6bf4','0f6e04c1-ae9c-4e03-8f2d-9faa7335fd15',
   '818d2640-d5ad-48ed-b284-bf31165980a0','6ba9edf9-0818-4a8e-b5e8-f0c387d8eee3','09863493d873e76915ab23b79d009c9113780009fc2a4233deeb5e65510fa902',
   '2026-12-10 19:45:00+00',8600,13),
  ('9AqVnR2w','e4724d93-f39c-43ae-9c87-8b393e522fa2','94b3a262-888e-47f8-93be-33c1698c76cd','36b8e27a-cb9a-47e1-ad3c-6bec3342bde8',
   'c48f717e-5d16-47b7-8306-7679b7032351','518e9049-7844-4bfe-a215-bec86b7b5570','333c468fde46fe042151d1d84df8f42989bd2058d1041a5988e2a73afc7f3777',
   '2026-12-10 18:33:00+00',41000,21),
  ('9AyloJwz','21794ce8-ff87-4253-b0b1-8f05cce89252','0d526a8e-681d-45e7-a3a3-eaee0870bf15','eb2dc202-e2e0-4ae2-83fe-4622571d55f1',
   '1e0f3fbd-7851-40a0-bf1a-07a3a5ed5b88','7d487cdf-4dfa-4bcb-b469-0c76d477cba0','8afafac903bb85f3c50cd36fb796437643ed70190f71aae9ec961d49610f4de6',
   '2026-12-18 19:14:00+00',8000,15),
  ('9lboAkOm','f5989261-7c38-4ac6-9114-4ba3a1607ae8','ff95119e-2a26-4739-862d-2a5463d3d3f3','a24096d3-c013-49a6-a28a-3ff7dfbe0e87',
   'dedab5d7-351c-4268-ba17-f24d54f809d2','8fc9c32c-683e-49ed-ad14-cbddfd3250c3','e5d5fddb6c4ec0ea71ff039811ca4d633589cfa28f27c75469d870e567f5a645',
   '2026-12-09 19:32:00+00',14666,38),
  ('9lvXQmxO','e59fc95a-829b-47cf-83ee-8c16dcec1786','a9ec62b8-e304-4e7d-b035-e5f71aa49c9d','b6e6160e-29ba-4578-8806-de8d781756d9',
   '829627a4-722b-4ba6-9b65-cea354e8a20d','0c64da80-c096-4b1c-9f88-13da1e946726','b22b93f65cd0e4c2d2219d7433d187992ff20e0ec2ce68c75cbba72e7b4f9941',
   '2026-12-10 19:25:00+00',42250,37),
  ('9nLjgMkp','266302b0-64b9-4be6-8b4d-58b50bd3e9d7','3c00b95f-edcd-4a8d-8fa4-7f6d18877824','bbfbf145-c59d-432d-903a-c15db8d1efe4',
   '6e792e02-9c92-4b59-be22-e586ca03b15b','b46908a0-474f-4155-8926-72bdb17f2411','d305e4d7b6b54008f3a7f29dae14e69c0149fe034a36f72eea0e8c3ca6c33076',
   '2026-12-18 20:47:00+00',90500,24),
  ('9Wlx4Dld','4d56571f-5470-4dbc-b3cd-ca0df7a35739','16f333c0-b0db-474f-b7b6-3dc4f946039f','10e25080-d1b2-4852-9410-259535571ad0',
   '446044a3-2cb0-4a06-aaa1-9e67cacca34c','7bd7c9d7-f32e-4981-bc23-796d962a0819','10ce6e9fd7679e857b547bf02a199c2314fc452ee2b20de82909ccc1cb4e82a7',
   '2026-12-10 19:58:00+00',15500,56),
  ('9XRnQmzN','6dcd1ce1-3fad-4981-a033-94b1f922da1b','0c71673f-e355-4ef3-9708-f436b758b385','c0bd9ac0-f132-47dd-841b-b523011c4f45',
   '5b88be15-0d80-45ea-8aff-94c7244dac6b','42fca308-1030-4d6b-9823-89b3a99d98e3','0ae4a0d1f3f08ec61f6f573b4f172e1c7810488ba793e33d653aa3cb4b35cf4a',
   '2026-12-09 19:10:00+00',7200,8),
  ('K1MzRxZM','649dad39-cfa7-4e71-aa9c-75ee32408762','735abfaf-23b3-4111-9142-f4266dfd5179','af7a6118-deba-4d97-977f-9e403d7cd75e',
   'fe4ab435-73fc-44a1-a05d-f563d83fb9a5','36d5d332-a1ba-42ce-9003-818df5d76592','0fe37b9cbda67b6efd9010928ea030b66d5d12f6b3eba2959fa8e095223e2320',
   '2026-12-10 20:24:00+00',105000,8),
  ('KD6eJWgE','5bd1d384-a3fc-4a5e-bc61-347c9eb3336a','221c4077-7737-48d2-8b56-45c91ea0613e','de5a80bd-0307-44de-9768-19553741f62c',
   'aaf04816-62ec-4fcb-9b45-569d9027bc45','20f59c92-f5f1-4a02-9479-d69f0f92c581','fa794f4a15d6278678d7a94b973cc08583bf8ff610a0288af07c9612a52038f0',
   '2026-12-10 20:01:00+00',11100,35),
  ('KDOzbypa','3ece9249-2487-4170-9c50-a075e2ba6c0c','b9c012fb-3e82-49e8-ae6e-f3a8fc714359','e11c730e-e27e-4469-a34a-b008aa2d3809',
   '08474f08-0c3b-4e7f-9f31-de8c19aed8ae','875a2876-85d7-4ace-9f44-0739bdc05e80','701ac73e10089af6334b5a3a3abc3313ed3f982ced244f1cbcded3006aeb5f5f',
   '2026-12-07 19:37:00+00',33000,21),
  ('KDzGyLv9','5c97b7e5-e3ff-4d99-9e5e-3d96be1a0d75','d4292b69-9d5e-4957-aebd-03fdfa716eec','3b0221a3-e6a1-4bf7-a02a-78094a9184f2',
   'adb7f18a-385c-40de-b957-1515ecd3fecc','ff82b79e-37d5-4c43-a376-fb7006831952','1ac9fcb0b9605af5a27ff40b3fff70f4df3718e6838d1f3ebfaf1b247c0cf0da',
   '2026-12-10 18:57:00+00',14200,23),
  ('Km2VgZk6','864af226-fe94-43e3-939d-614e3bd071c1','adf79517-1c1e-4159-bbb1-2f90774ff4ed','1cad2dfb-da39-4c6b-8504-e61b2bb22d6a',
   '93e232f0-1902-4230-b64e-7196ba694d22','8d6ae978-45c8-48d2-a7de-62c31fd652c5','6c293ace8c9457d83a62088b99e2b0e664aa1952ec4c6f1e4bae492a05f3eb9c',
   '2026-12-14 18:48:00+00',39750,52),
  ('KmAVkZjY','d0d9033b-d36f-4fb3-a08c-f8745038ea58','d97cf8ca-6c1c-4349-aaef-48365e4dcf59','47424103-f984-4cad-a7f5-6d99f06982e5',
   '0851450b-4b58-4f51-847f-4495130a25a2','212bba26-ba71-4ed0-9426-286e8c0dd3e4','7f46da6ea3f230a4839a84e78ff2a74d9a3e6d405dd39d83e43d9272d4833862',
   '2026-12-08 20:12:00+00',18900,47),
  ('KmmjpAz0','ddf5edc0-4e00-431a-92dd-243ed9a6a871','1787e9c7-23f5-4a19-92f2-26c03958c37b','090e36a1-76ee-4713-bcc3-9d7f4abf121b',
   'ce8b1c5a-b55f-4170-8b59-082470079d62','dbd6001b-8712-42bb-8f63-8a86a3094489','050a7b735fccc22dd127807f2031033272e12414f32779ecfdfece3dcea9ba18',
   '2026-12-10 20:15:00+00',61777,11),
  ('KPJ1yxBN','789f5a7f-b7f5-4b60-b389-3850961cd634','5e4ea9ee-67bd-4e39-bfa4-83b229b04334','77861c17-0a9f-4657-a58f-8f67c66b582b',
   'cb57674f-7a2a-4f40-b7b2-61cfc1959c66','6870367c-e195-4595-8916-f5eaf55d5722','60c140a3923dee68a459dc508f3e152a9b4649713e407e97c7b9265906b6d6b3',
   '2026-12-09 20:02:00+00',21000,57),
  ('KPy1pEvV','a652e048-1c85-405b-a872-4ec572b93e9b','cbe514a8-0035-441c-9fa3-c72800e2e264','4093c523-3a03-4459-baeb-92eea4892115',
   'c66e1718-45b1-4748-b01d-ea7a3f71ef79','841be9bf-116a-4b01-af41-72a0b8185695','ee8ac8ed82c20e99e6b4d1fd4e3607b23db6bb81a847e813a3ffa78c2c081add',
   '2026-11-11 20:23:00+00',15100,45),
  ('KV1exZGk','379fc018-27a9-4f06-821c-a6ab8a2b6fe2','53aa5e81-5411-4212-a1aa-c6dc1c4bbbf6','d5be1ac0-e8b7-4ff6-99c4-4a39c7355b13',
   'cdca5920-9825-4165-b4e8-dbb8ddd2490b','bf63bfc4-7ca6-4a47-a122-a5dda7acaabc','7a1f0bc0311ebfa16b2b9041473bccd0cd4bb7682fc04e49c9fb48567912cdad',
   '2026-12-18 18:34:00+00',89000,37),
  ('KV74Nwxx','19290c65-416f-4ad6-9f78-59fcc1892b14','908e00c4-e5dc-447e-934e-4102bd635d57','8f469b40-c935-4fb3-b035-8be21835a207',
   '64b17d5d-6544-463d-a05e-6f2b1c6a4c25','ee143d15-35db-4952-b76f-8761927514e5','dfa861c6c67f267d474ab901ac84db04e49765202f5d81af9764d820da3668fd',
   '2026-12-18 19:57:00+00',13050,38),
  ('KV7eQZkL','4ee41dab-cba8-4b3f-8398-dd7c19fe55d9','97847f27-2e47-44d9-a14d-99767a93303f','5812f627-c3f0-4347-9042-40592998faff',
   '2c9f4c37-3183-450c-957c-524a58c12bc4','77fc7a94-4a08-4140-aa49-c469605bf27a','0db5bb9ece25d6d860b756f515ba0744235623d9c2e6c9587c481568a14c6013',
   '2026-12-10 20:22:00+00',32805,48),
  ('KVQ42wEl','396281b2-425d-4d40-bc50-4df2c1134e2e','8e97adf2-1f10-4627-a5d4-125c0965c412','32da431b-7992-47a3-b6fe-3572f0f0d775',
   '56586556-cfdf-4ca9-930b-b5a238f04ebc','5ad929fa-6107-4d09-b727-9a72149742c1','140cc79894e5d6306866d8f4613f3a7da9bbb9807de13b7de7e6b9054726b2ee',
   '2026-12-07 20:16:00+00',7250,20),
  ('KVXlllw0','4b0a797d-c341-418a-bb06-dd0a50aa2748','aefa868e-35eb-4e0e-a2e9-434dfb7e7234','f5d1c09e-7107-428a-89ab-94325cb7e3e7',
   'df2644c8-779e-4afb-bfaa-d0e01b90f183','6fdecc75-672e-4488-a173-70f5520ed16e','7c4d10912dfb14911f2c5fc4771fbad5c4543493a2f9bd05fc13799e4b49c0ef',
   '2026-12-10 19:15:00+00',18555,5),
  ('KZBzoYmZ','17891f69-4a17-48a3-8121-c4e5567d5c7c','98186e9c-099b-499a-8fab-3da1e7b1e229','ee90452b-dabc-49ea-bd74-4e0ac79ad864',
   'ec5da29a-27f6-432b-ae81-5fb48bc4c650','716e9803-2b83-4833-a2ec-c67afc288ada','c52b5d2942a24268ce8140583fbfb7fff948697c18d7e2a4e90d7c46f12841dd',
   '2026-12-09 18:46:00+00',10400,29),
  ('KZNR2Ojo','3d5a193c-e474-42ae-b8e2-bcdbc144ea94','12be1877-d787-4715-a7f5-b6462277b704','be37b2c8-5e78-4363-83bb-7d966fd78b09',
   'e21672d1-cbe9-4f4b-a200-d02aaa54e1fc','77a71497-68b5-478c-84b2-43752248a558','e9833a33a2e85ed067a48201e7e99ac70817e8dbad9d2bcff98d8a307e9961ad',
   '2026-12-07 19:29:00+00',26750,42),
  ('r4zNo7Mn','28162a58-6a46-4a63-bc6a-91ba086426c8','f5954bef-6183-4080-8c27-1c272aea56b9','c6cca5da-528d-4728-bdac-0ec95b23fa0b',
   '5e5e3b1e-0e1c-48b5-a79a-7e68c6be61ba','6157ba74-e7b3-4cee-a4a0-39a3cb2b0710','b94652bec1e523f81572e542a23cffa73cf0eb04907a41e4b32cfc0779853a42',
   '2026-12-07 19:12:00+00',22000,24),
  ('rEl7leAO','c7ac4de8-4204-4add-b675-26467cd01bc4','e86fc240-b596-4d57-afcc-e5063fe5fa7e','3b16fbba-d600-4297-9420-cf9c6c7d7428',
   '9f66adcb-80db-4a92-abec-bb7dd2c86b3d','8f9056e8-8c41-4d9c-a9f5-135436290aef','be831f61cf6669ca0fe0281794458337f4905b5d05d78a10c69d8dbfaf0a0029',
   '2026-12-07 20:27:00+00',36500,37),
  ('rJZWDQwX','b273735d-11a9-4cb1-9e77-a13c147482e3','6570ee0a-be99-4b72-99f3-acc403e14fc4','97a1cf9a-5deb-486d-9e1d-0641091154c3',
   'c04d8162-56a4-478d-81c0-ba3bdd43d47b','52fcc2ba-6a38-4e52-a4f7-bd59c767a667','d49fe838f667c5998cc10f485ab79492201aad6d6ce334651b6c0f7be9b07cff',
   '2026-12-09 18:54:00+00',16669,23),
  ('rk6DgqkQ','bc19aead-38f1-4b5d-8b82-3ea77eec05cb','8546473b-3537-476c-9788-002aee7bb654','75ebb38f-a00d-4427-96af-54e5973e1447',
   '7d4631c6-67f3-40e3-8a0c-66ee601b8ed2','9010adfd-f0b4-4528-ba63-c898249c8538','c00bcc99a46476b1129621412edc279c67356d220ea5fa73fa6ccb7f185d04ff',
   '2026-12-14 20:10:00+00',81000,14),
  ('rkxDqqZN','cebfea14-f2d9-47dc-92d4-3a0faa1e4db5','737fe9c5-152f-4708-b882-2f37dd1eeb17','4e59e560-faa4-4feb-a3dd-401c4c79d39d',
   'a9ff56f8-6f33-4c16-b83b-c371b33aff2e','08e00fa0-2e33-40c7-a996-e951dd6845e3','8d40223553400d6694930853729e87becb33e38f69d148540fa8679898b5e726',
   '2026-12-10 19:11:00+00',18759,38),
  ('rMWOQywR','51b86f90-1e45-409d-ac22-e72124ee6529','5598b412-04be-47a3-b087-0a9fb5ad5023','aaaa3223-56a0-45c4-93fb-8b410e99fff5',
   'e47de86d-6b56-4da4-b5f8-5299c6a0a18d','a87013a8-2fdb-460c-adda-27db590794c2','b19e4c275620451eadaa8fb60ffeef29bb64fe72994dd48d043e36136fe75bea',
   '2026-12-07 19:16:00+00',12001,40),
  ('rNJnLV77','e898dcd9-4b5f-4c85-8acd-72ecfdb9cb81','b60b8767-a5b0-4b7f-9edf-a70d0c6c18fd','4647ebfd-d94d-425a-8395-adaf21d770a6',
   '2ceab914-50e7-410f-b08e-6662df869c88','f86c5b06-59e3-4fd9-b273-4f79eec688da','e6e2ae33c5799735ad4db7f6e4d4060aa9c000aa901173cd95eebd127c2e37ed',
   '2026-12-10 18:47:00+00',20939,17),
  ('rw0pnz55','8b3d2bad-de1f-40e6-b5a0-28e42d4ae9cc','456292de-cb42-4db6-bbd4-e459251b7734','f9807645-e7e3-462f-8d46-10c700d297a1',
   'bae6f8e4-2d94-49f4-b654-185960834689','ed141869-1bfc-4a0f-b396-b2895d6c7d36','26e3d884ac1a140326ad6b1c7c6c102c97f9a760934d24862cb5865709c38a23',
   '2026-12-08 19:21:00+00',13350,34),
  ('rxMnb61O','1bdc6bd7-2dc9-4912-a10f-e44e18cfe0fa','cbed9fdc-270d-4457-849c-33bda1af6c06','2548986c-47ce-4908-bc77-882f32acd21e',
   'c89f2bed-1510-483d-9d7c-9965685832d9','026e7c6c-1d9b-414a-844f-625b5a81942c','ac8cf0e281f3cd6db23ee2e0a020fb177fd109bf096c0b6cf98752342e2b9ce3',
   '2026-12-18 19:02:00+00',40000,17),
  ('rxMv8oe8','322cc070-6cbc-43c4-934c-eb938cf8171e','f8b74bf2-cee0-467b-9983-c941511df2da','5ac8bd9f-aaf7-4e05-86a9-2a80ad5ef51f',
   '7f3f2b90-4e41-4263-abef-ce1598df49c1','9ed5701b-a1f3-47db-95ee-a465022410aa','b3d9618c6b573e103e629f16ec41d78645b37f40e9761ed1356709e15067b56b',
   '2026-12-09 20:26:00+00',119500,17)
)
SELECT r.*, a.source_url AS url, a.updated_at AS last_update,p.fetched_at,o.observed_at,
       a.raw_data->>'reserve_status' AS prior_reserve
  FROM reviewed r
  JOIN public.auction_events a ON a.id=r.auction AND a.vehicle_id=r.vehicle
  JOIN public.vehicles v ON v.id=r.vehicle
  JOIN public.vehicle_events e ON e.id=r.event_id AND e.vehicle_id=v.id
  JOIN public.vehicle_observations o ON o.id=r.observation AND o.vehicle_id=v.id
  JOIN public.observation_sources s ON s.id=o.source_id AND s.slug='cars-and-bids'
  JOIN public.listing_page_snapshots p ON p.id=r.snapshot
 WHERE a.source='cars_and_bids' AND a.source_listing_id=r.lot
   AND a.source_url LIKE 'https://carsandbids.com/auctions/'||r.lot||'/%'
   AND a.outcome='pending' AND a.auction_end_date=r.closed AND a.total_bids=r.bids
   AND a.high_bid=r.bid AND r.bid>0 AND r.bids>0 AND NOT a.reserve_disclosed
   AND a.winning_bid IS NULL AND a.winning_bidder IS NULL AND a.price_basis IS NULL
   AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL
   AND a.raw_data->>'reserve_status'='unknown' AND a.raw_data->>'bids_claimed'=r.bids::text
   AND NOT a.raw_data ?| ARRAY['live_stream','post_auction_sale','retained_close_20261222']
   AND v.listing_url=a.source_url AND lower(rtrim(v.discovery_url,'/'))=lower(a.source_url)
   AND v.status='active' AND v.is_public AND v.listing_kind='vehicle'
   AND v.merged_into_vehicle_id IS NULL AND v.deleted_at IS NULL
   AND v.sale_status='available' AND v.auction_status='ended' AND v.auction_outcome IS NULL
   AND v.reserve_status IS NULL AND v.high_bid=r.bid AND v.bid_count=r.bids
   AND v.auction_end_date::timestamptz=r.closed AND v.sale_date IS NULL
   AND v.sold_price IS NULL AND v.sale_price IS NULL AND v.winning_bid IS NULL
   AND NOT EXISTS (SELECT FROM jsonb_array_elements(v.provenance_metadata->'sale_provenance_corrections') q
                    WHERE q->>'field' IN ('sale_status','reserve_status','auction_outcome','sale_price','high_bid'))
   AND e.source_url=a.source_url AND e.source_platform=a.source AND e.source_listing_id=r.lot
   AND e.ended_at=r.closed AND e.event_status='ended' AND e.current_price=r.bid
   AND e.final_price IS NULL AND e.duplicate_of_event_id IS NULL AND e.merged_from_vehicle_id IS NULL
   AND o.source_url=a.source_url AND o.source_identifier=r.lot AND o.kind='listing'
   AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
   AND o.structured_data->>'auction_status'='ended'
   AND o.structured_data->>'high_bid'=r.bid::text AND o.structured_data->>'bid_count'=r.bids::text
   AND (o.structured_data->>'auction_end_date')::timestamptz=r.closed
   AND o.structured_data->>'sale_price' IS NULL AND o.structured_data->>'auction_outcome' IS NULL
   AND o.structured_data->>'reserve_status' IS NULL
   AND (o.extraction_metadata#>>'{raw,source_captured_at}')::timestamptz=o.observed_at
   AND p.platform='carsandbids' AND p.success AND p.http_status=200 AND p.fetch_method='firecrawl'
   AND p.listing_url IN (a.source_url,a.source_url||'/') AND p.fetched_at>r.closed
   AND o.observed_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
   AND a.scraped_at BETWEEN p.fetched_at AND p.fetched_at+interval '30 seconds'
   AND p.html_sha256=r.sha AND p.html IS NOT NULL
   AND strpos(p.html,'Bid to <span class="bid-value">$'||to_char(r.bid,'FM999,999,999')||'</span>')>0
   AND strpos(p.html,'<h4>Reserve not met, bid to</h4></div><span class="bid-value"><span class="dollar">$</span>'||
                    to_char(r.bid,'FM999,999,999')||'</span>')>0
   AND NOT EXISTS (SELECT FROM public.listing_page_snapshots alt
                    WHERE alt.listing_url IN (a.source_url,a.source_url||'/') AND alt.success
                      AND alt.id<>p.id AND alt.fetched_at>=p.fetched_at)
   AND NOT EXISTS (SELECT FROM public.auction_events alt WHERE alt.vehicle_id=v.id AND alt.id<>a.id)
   AND NOT EXISTS (SELECT FROM public.auction_events alt WHERE alt.source=a.source
                    AND alt.source_url IN (a.source_url,a.source_url||'/') AND alt.id<>a.id)
   AND NOT EXISTS (SELECT FROM public.vehicle_events alt WHERE alt.vehicle_id=v.id AND alt.id<>e.id)
   AND NOT EXISTS (SELECT FROM public.vehicle_events alt WHERE alt.source_platform='cars_and_bids'
                    AND alt.source_listing_id=r.lot AND alt.id<>e.id)
   AND NOT EXISTS (SELECT FROM public.vehicle_observations other WHERE other.source_identifier=r.lot
                    AND other.kind='listing' AND other.source_id=o.source_id AND NOT other.is_superseded AND other.id<>o.id)
 ORDER BY v.id
 FOR UPDATE OF a,v FOR SHARE OF e,o,s,p;

DO $apply$
DECLARE
  expected integer := (SELECT count(*) FROM cab_reserve_candidates);
  changed integer;
  report jsonb;
  proposals jsonb;
BEGIN
  IF expected=0 THEN RETURN; END IF;
  IF expected>52 OR expected<>(SELECT count(DISTINCT vehicle) FROM cab_reserve_candidates) THEN
    RAISE EXCEPTION 'Unexpected or ambiguous retained reserve batch';
  END IF;

  -- auction_events is the mutable per-lot result. Preserve the old status and
  -- timestamp beside the exact supporting page. The source stream is unchanged.
  UPDATE public.auction_events a
     SET outcome='reserve_not_met',updated_at=now(),
         raw_data=a.raw_data || jsonb_build_object(
           'reserve_status','reserve_not_met',
           'retained_close_20261222',jsonb_build_object(
             'previous_outcome',a.outcome,'previous_reserve_status',c.prior_reserve,
             'previous_updated_at',a.updated_at,'reviewed_at',now(),
             'snapshot_id',c.snapshot,'sha256',c.sha,'captured_at',c.fetched_at,
             'listing_observation_id',c.observation,'vehicle_event_id',c.event_id,
             'bid',c.bid,'bids',c.bids,'closed_at',c.closed))
    FROM cab_reserve_candidates c
   WHERE a.id=c.auction AND a.vehicle_id=c.vehicle AND a.source_listing_id=c.lot
     AND a.outcome='pending' AND a.updated_at IS NOT DISTINCT FROM c.last_update;
  GET DIAGNOSTICS changed = ROW_COUNT;
  IF changed<>expected THEN RAISE EXCEPTION 'Auction changed during correction'; END IF;

  SELECT jsonb_agg(jsonb_build_object(
           'vehicle_id',vehicle,
           'source',jsonb_build_object(
              'type','listing_page_snapshot','ref',url,'snapshot_id',snapshot,
              'sha256',sha,'captured_at',fetched_at,'auction_event_id',auction,
              'vehicle_event_id',event_id,'listing_observation_id',observation,
              'listing_observed_at',observed_at,'lot',lot,'closed_at',closed,
              'high_bid',bid,'bid_count',bids,'run_id','cab_reserve_20261222'),
           'corrections',jsonb_build_object(
              'sale_status',jsonb_build_object('expected','available','value','not_sold'),
              'auction_outcome',jsonb_build_object('expected',NULL,'value','reserve_not_met'),
              'reserve_status',jsonb_build_object('expected',NULL,'value','reserve_not_met')))
           ORDER BY vehicle)
    INTO proposals FROM cab_reserve_candidates;
  report := public.correct_vehicle_sale_provenance_batch(proposals,'agent',
    'Cars & Bids closed stats report reserve not met at the same amount as the final high bid.');
  IF (report @> jsonb_build_object('ok',true,'vehicles_corrected',expected,'fields_corrected',expected*3,
       'stale','[]'::jsonb,'missing','[]'::jsonb,'superseded','[]'::jsonb)) IS NOT TRUE THEN
    RAISE EXCEPTION 'Incomplete cited vehicle correction';
  END IF;

  SELECT count(*) INTO changed
    FROM cab_reserve_candidates c
    JOIN public.auction_events a ON a.id=c.auction AND a.vehicle_id=c.vehicle
    JOIN public.vehicles v ON v.id=c.vehicle
   WHERE a.outcome='reserve_not_met' AND a.high_bid=c.bid AND a.winning_bid IS NULL
     AND a.total_bids=c.bids AND a.auction_end_date=c.closed AND a.price_basis IS NULL
     AND a.raw_data#>>'{retained_close_20261222,sha256}'=c.sha
     AND v.sale_status='not_sold' AND v.auction_outcome='reserve_not_met'
     AND v.reserve_status='reserve_not_met' AND v.high_bid=c.bid AND v.bid_count=c.bids
     AND v.sale_date IS NULL AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.winning_bid IS NULL
     AND (SELECT count(DISTINCT q->>'field')
            FROM jsonb_array_elements(v.provenance_metadata->'sale_provenance_corrections') q
           WHERE q#>>'{source,sha256}'=c.sha AND q#>>'{source,snapshot_id}'=c.snapshot::text
             AND q->>'field' IN ('sale_status','auction_outcome','reserve_status'))=3;
  IF changed<>expected THEN RAISE EXCEPTION 'Incomplete reserve evidence or incorrect sale state'; END IF;
END
$apply$;
COMMIT;
