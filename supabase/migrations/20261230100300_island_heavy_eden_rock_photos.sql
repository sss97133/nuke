-- Four Eden Rock photos the app shows today weigh 606 to 722 kB at the width it asks for; the limit is 600 kB (measured 2026-12-30, all
-- 2,009 Eden Rock photos shown or about to be). Their villas have others to take the place. The next fold passes them over.
INSERT INTO island.photo_address (address_md5, left_out_at, basis)
SELECT x.m, now(), 'its copies weigh more than a phone should load (600 kB large, 120 kB small), 2026-12-30' FROM (VALUES
  ('4108632907aaed090436915098dec27c'), ('523f8e9cae9981deecf8aa1fd2d74b3b'), ('524d880a290b554565d080c33951a388'), ('fb7ed02c6af43acd0b69be36f898c0ac')
  ) x(m)
ON CONFLICT (address_md5) DO NOTHING;
