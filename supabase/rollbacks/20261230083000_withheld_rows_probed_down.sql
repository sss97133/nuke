-- Undo of 20261230083000_withheld_rows_probed.sql: the watch stops reading these rows as a visitor. They stay withheld.
DELETE FROM public.private_row_probes WHERE owner_lane = 'contact-withheld' AND subject_kind = 'user' AND reader = '';
