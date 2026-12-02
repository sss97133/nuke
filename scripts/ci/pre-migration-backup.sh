#!/usr/bin/env bash
# Take a pre-migration backup: schema plus data for tables the pending
# migrations touch. Writes an encrypted archive to the output directory.
# Never prints connection URLs, passwords, or the encryption passphrase.
#
# Usage: pre-migration-backup.sh <migrations-list-file> <outdir>
# Env:   SUPABASE_DB_URL (required), BACKUP_PASSPHRASE (required to include
#        table data; schema-only is uploaded unencrypted if it is missing).
#        DATA_TABLE_MAX_BYTES (optional, default 1073741824 = 1 GiB).
set -euo pipefail
set +x
export PS4=''

MIG_LIST="${1:?migrations list file}"
OUTDIR="${2:?output directory}"
URL="${SUPABASE_DB_URL:?SUPABASE_DB_URL is required}"
MAX_BYTES="${DATA_TABLE_MAX_BYTES:-1073741824}"

umask 077
mkdir -p "$OUTDIR"
WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

log() { printf '%s\n' "$*"; }

if [ ! -s "$MIG_LIST" ]; then
  log "no migrations planned — skipping backup"
  exit 0
fi

command -v psql >/dev/null && command -v pg_dump >/dev/null || {
  sudo apt-get update -qq
  sudo apt-get install -y -qq postgresql-client
}

mapfile -t MIGS < <(sort -u "$MIG_LIST" | sed '/^$/d')
log "migrations (${#MIGS[@]}):"
printf '  %s\n' "${MIGS[@]}"

# Collect schema-qualified table names the migration files mention.
python3 - "$WORKDIR/tables.txt" "${MIGS[@]}" << 'PY'
import re, sys
from pathlib import Path
out = Path(sys.argv[1])
files = sys.argv[2:]
ident = r'(?:\"[^\"]+\"|[a-zA-Z_][a-zA-Z0-9_]*)'
qual = rf'((?:{ident}\s*\.\s*)?{ident})'
patterns = [
    re.compile(rf'\b(?:CREATE|ALTER|DROP)\s+TABLE\s+(?:IF\s+(?:NOT\s+)?EXISTS\s+)?(?:ONLY\s+)?{qual}', re.I),
    re.compile(rf'\bINSERT\s+INTO\s+{qual}', re.I),
    re.compile(rf'\bUPDATE\s+{qual}', re.I),
    re.compile(rf'\bDELETE\s+FROM\s+{qual}', re.I),
    re.compile(rf'\bTRUNCATE\s+(?:TABLE\s+)?{qual}', re.I),
    re.compile(rf'\bREFERENCES\s+{qual}', re.I),
    re.compile(rf'\b(?:CREATE|DROP)\s+(?:UNIQUE\s+)?INDEX\s+(?:IF\s+(?:NOT\s+)?EXISTS\s+)?{ident}\s+ON\s+{qual}', re.I),
    re.compile(rf'\bON\s+{qual}\s+(?:IS\s+|USING\s+|FOR\s+EACH|RENAME|OWNER|ATTACH|DETACH)', re.I),
]
skip = {'select', 'set', 'where', 'from', 'into', 'values', 'table', 'index',
        'only', 'if', 'not', 'exists', 'concurrently', 'public', 'and', 'or',
        'on', 'as', 'to', 'is', 'the', 'new', 'old'}

def clean(raw: str) -> str | None:
    parts = [p.strip().strip('"') for p in raw.split('.')]
    parts = [p for p in parts if p]
    if not parts:
        return None
    if len(parts) == 1:
        name = parts[0]
        if name.lower() in skip:
            return None
        return f'public.{name}'
    return '.'.join(parts)

found = set()
for f in files:
    path = Path(f)
    if not path.is_file():
        continue
    sql = path.read_text(errors='replace')
    sql = re.sub(r'/\*.*?\*/', ' ', sql, flags=re.S)
    sql = re.sub(r'--[^\n]*', ' ', sql)
    for pat in patterns:
        for m in pat.finditer(sql):
            c = clean(m.group(1))
            if c:
                found.add(c)

out.write_text('\n'.join(sorted(found)) + ('\n' if found else ''))
PY

TABLES=()
if [ -s "$WORKDIR/tables.txt" ]; then
  mapfile -t TABLES < "$WORKDIR/tables.txt"
fi
log "mentioned tables (${#TABLES[@]}):"
if [ "${#TABLES[@]}" -gt 0 ]; then
  printf '  %s\n' "${TABLES[@]}"
else
  log "  (none parsed; schema-only backup)"
fi

MANIFEST="$WORKDIR/manifest.txt"
{
  echo "created_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "git_sha=${GITHUB_SHA:-unknown}"
  echo "run_id=${GITHUB_RUN_ID:-}"
  echo "note=Supabase project backups (daily and point-in-time recovery, when enabled on the plan) remain the whole-database restore path. This dump is an explicit pre-migration copy taken immediately before apply."
  echo "migrations:"
  printf '  %s\n' "${MIGS[@]}"
} > "$MANIFEST"

log "dumping public schema (schema-only)"
# Do not let libpq or the shell print the URL.
PGCONNECT_TIMEOUT=15 pg_dump "$URL" \
  --schema-only --no-owner --no-acl --schema=public \
  --file="$WORKDIR/schema-public.sql"

DUMPED=()
SKIPPED=()
if [ "${#TABLES[@]}" -gt 0 ]; then
  # Resolve existing tables and sizes. Values go as arguments, not via the URL.
  SIZES="$WORKDIR/sizes.tsv"
  {
    printf "SELECT n.nspname || '.' || c.relname, pg_total_relation_size(c.oid)\n"
    printf "FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace\n"
    printf "WHERE c.relkind IN ('r','m','p') AND (n.nspname || '.' || c.relname) IN ("
    first=1
    for t in "${TABLES[@]}"; do
      [ "$first" = 1 ] || printf ", "
      first=0
      printf "'%s'" "${t//\'/\'\'}"
    done
    printf ");\n"
  } > "$WORKDIR/sizes.sql"
  PGCONNECT_TIMEOUT=15 psql "$URL" -X -qAt -F $'\t' -f "$WORKDIR/sizes.sql" > "$SIZES"
  rm -f "$WORKDIR/sizes.sql"

  while IFS=$'\t' read -r rel size; do
    [ -n "$rel" ] || continue
    if [ "$size" -gt "$MAX_BYTES" ]; then
      SKIPPED+=("$rel bytes=$size reason=over_data_cap")
      continue
    fi
    safe=${rel//./_}
    log "dumping data: $rel ($size bytes)"
    PGCONNECT_TIMEOUT=15 pg_dump "$URL" \
      --data-only --no-owner --no-acl --table="$rel" \
      --file="$WORKDIR/data-${safe}.sql"
    DUMPED+=("$rel bytes=$size")
  done < "$SIZES"

  # Mentioned but not present (view, typo, not yet created).
  while read -r rel; do
    [ -n "$rel" ] || continue
    if ! grep -Fqx "$rel" <(cut -f1 "$SIZES" 2>/dev/null || true); then
      SKIPPED+=("$rel reason=not_a_base_table_or_missing")
    fi
  done < "$WORKDIR/tables.txt"
fi

{
  echo "dumped_data:"
  if [ "${#DUMPED[@]}" -eq 0 ]; then echo "  (none)"; else printf '  %s\n' "${DUMPED[@]}"; fi
  echo "skipped_data:"
  if [ "${#SKIPPED[@]}" -eq 0 ]; then echo "  (none)"; else printf '  %s\n' "${SKIPPED[@]}"; fi
  echo "data_table_max_bytes=$MAX_BYTES"
} >> "$MANIFEST"

# Plain manifest always ships so a restorer can see what was taken.
cp "$MANIFEST" "$OUTDIR/manifest.txt"
# Schema is structure only; safe to keep beside the encrypted archive.
cp "$WORKDIR/schema-public.sql" "$OUTDIR/schema-public.sql"

ARCHIVE="$WORKDIR/pre-migration-backup.tar.gz"
tar -C "$WORKDIR" -czf "$ARCHIVE" manifest.txt schema-public.sql \
  $(cd "$WORKDIR" && ls data-*.sql 2>/dev/null || true)

if [ -n "${BACKUP_PASSPHRASE:-}" ]; then
  log "encrypting archive (AES256)"
  # Passphrase on fd 0, not argv. GPG_TTY and pinentry disabled for batch.
  GPG_TTY="" gpg --batch --yes --pinentry-mode loopback \
    --symmetric --cipher-algo AES256 \
    --passphrase-fd 0 \
    --output "$OUTDIR/pre-migration-backup.tar.gz.gpg" \
    "$ARCHIVE" <<<"$BACKUP_PASSPHRASE"
  echo "encrypted=yes" >> "$OUTDIR/manifest.txt"
  echo "archive=pre-migration-backup.tar.gz.gpg" >> "$OUTDIR/manifest.txt"
  log "encrypted archive ready"
else
  # Public repository: do not upload unencrypted row data.
  rm -f "$WORKDIR"/data-*.sql
  tar -C "$WORKDIR" -czf "$OUTDIR/pre-migration-backup-schema-only.tar.gz" \
    manifest.txt schema-public.sql
  echo "encrypted=no" >> "$OUTDIR/manifest.txt"
  echo "archive=pre-migration-backup-schema-only.tar.gz" >> "$OUTDIR/manifest.txt"
  echo "data_omitted=repo_is_public_and_BACKUP_PASSPHRASE_missing" >> "$OUTDIR/manifest.txt"
  log "WARNING: no BACKUP_PASSPHRASE; uploaded schema-only (no table data)"
fi

log "backup written to $OUTDIR"
