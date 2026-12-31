"""Tell the database how a run of bat-archive-append.sh ended, so bat_archive_append_watch() can raise an alarm.

  dotenvx run -q -- python3 scripts/market/report-append-run.py <exit code> <seconds> < the run's last lines

Posts {ok, message, last_good_at} to record_reader_heartbeat under 'bat-archive-append'. The message is the run's FAILED and
SHORT DAY lines, or its last line. last_good_at is now for a good run; for a failed one it is carried over from the row
before. When that row cannot be read nothing is posted: the watch then reports the job as silent instead of losing the date.
Exit 0 when it landed, 1 when it did not. Prints one line, never a secret.
"""
import datetime as dt
import json
import os
import sys
import urllib.request

JOB, LONGEST = "bat-archive-append", 1500


def message(lines):
    told = [line.strip() for line in lines if line.strip()]
    marked = [line for line in told if "FAILED" in line or line.startswith(("SHORT DAY", "NOT CHECKED"))]
    text = "; ".join(marked or told[-1:]) or "the run printed nothing"
    return text if len(text) <= LONGEST else text[:LONGEST] + " ..."


def main(argv):
    code, seconds = int(argv[0]), int(argv[1])
    url = os.environ.get("VITE_SUPABASE_URL")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not url or not key:
        print("run not reported: VITE_SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required (dotenvx run --)")
        return 1

    def call(path, body=None):
        request = urllib.request.Request(f"{url}/rest/v1/{path}", data=None if body is None else json.dumps(body).encode(),
                                         headers={"apikey": key, "Authorization": f"Bearer {key}", "Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=20) as answer:
            return json.loads(answer.read())

    try:
        good = dt.datetime.now(dt.timezone.utc).isoformat()
        if code:
            before = call(f"job_assay_readings?select=reading&jobname=eq.{JOB}")
            good = ((before[0]["reading"] if before else None) or {}).get("last_good_at")
        reading = {"ok": code == 0, "message": message(sys.stdin.readlines()), "exit": code, "last_good_at": good}
        call("rpc/record_reader_heartbeat", {"p_jobname": JOB, "p_reading": reading, "p_elapsed_ms": seconds * 1000})
    except (OSError, ValueError) as error:   # URLError and timeouts are OSErrors, a body that is not JSON is a ValueError
        print(f"run not reported: {type(error).__name__} {getattr(error, 'code', '')}".rstrip())
        return 1
    print(f"run reported: {'good' if code == 0 else 'failed'}, last good run {good or 'none on record'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
