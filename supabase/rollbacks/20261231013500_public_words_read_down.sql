-- Undo of 20261231013500_public_words_read.sql. Deploy the API functions' previous _shared/vehicleReader.ts first: it masks with jsonb_redact_contact.
SET lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.public_words_read(jsonb);
NOTIFY pgrst, 'reload schema';
RESET lock_timeout;
