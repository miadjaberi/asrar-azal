#!/usr/bin/env bash
set -Eeuo pipefail

DB_URL="${1:-}"
if [[ -z "$DB_URL" ]]; then
  echo "ERROR: pass the disposable local Supabase DB_URL as the first argument." >&2
  exit 2
fi

MIGRATION_DIR="supabase/migrations"
if [[ ! -d "$MIGRATION_DIR" ]]; then
  echo "ERROR: migration directory not found: $MIGRATION_DIR" >&2
  exit 2
fi

mapfile -t migrations < <(find "$MIGRATION_DIR" -maxdepth 1 -type f -name '*.sql' -print | LC_ALL=C sort)
if (( ${#migrations[@]} == 0 )); then
  echo "ERROR: no SQL migrations found." >&2
  exit 2
fi

echo "Found ${#migrations[@]} migration files."
declare -A seen_versions=()
duplicate_found=0
for file in "${migrations[@]}"; do
  base="$(basename "$file")"
  version="${base%%_*}"
  if [[ -n "${seen_versions[$version]:-}" ]]; then
    echo "WARNING: duplicate migration version $version:"
    echo "  - ${seen_versions[$version]}"
    echo "  - $file"
    duplicate_found=1
  else
    seen_versions[$version]="$file"
  fi
done
if (( duplicate_found )); then
  echo "WARNING: duplicate version prefixes are reported; SQL files will still be tested in deterministic filename order."
fi

for file in "${migrations[@]}"; do
  echo
  echo "==> Applying $file"
  psql "$DB_URL" --no-psqlrc --set ON_ERROR_STOP=1 --file "$file"
done

echo
echo "==> Verifying required Asrar schema"
psql "$DB_URL" --no-psqlrc --set ON_ERROR_STOP=1 <<'SQL'
DO $$
DECLARE
  required_tables text[] := ARRAY[
    'site_content',
    'profiles',
    'asrar_coin_wallets',
    'asrar_coin_ledger',
    'asrar_coin_packages',
    'asrar_coin_purchase_requests',
    'asrar_modal_costs',
    'asrar_telegram_otp',
    'asrar_support_threads',
    'asrar_support_messages',
    'asrar_notifications',
    'asrar_products',
    'asrar_orders'
  ];
  item text;
BEGIN
  FOREACH item IN ARRAY required_tables LOOP
    IF to_regclass('public.' || item) IS NULL THEN
      RAISE EXCEPTION 'Required table public.% is missing after migrations', item;
    END IF;
  END LOOP;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'asrar-assets') THEN
    RAISE EXCEPTION 'Storage bucket asrar-assets is missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'asrar-receipts') THEN
    RAISE EXCEPTION 'Storage bucket asrar-receipts is missing';
  END IF;
END $$;
SQL

echo
echo "PASS: all migration SQL files executed and required schema checks passed."
