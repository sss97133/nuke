-- Undo of 20261230234300_retire_vehicle_evidence_watch.sql. Only once ag.nuke.vehicle-evidence runs on the Mac again.
SELECT public.job_governor_resume('watch-vehicle-evidence', 'revert of 20261230234300', 'ag.nuke.vehicle-evidence runs again, so its watch is needed.');
