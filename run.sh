#!/bin/sh
set -e
set -o pipefail

send_heartbeat() {
  if [ -n "$SFN_TASK_TOKEN" ]; then
    aws stepfunctions send-task-heartbeat --task-token "$SFN_TASK_TOKEN"
  fi
}

# Print the SQL file, decompressed if necessary
read_sql() {
  if [ "$mime_type" = "application/gzip" ]; then
    zcat "$destination"
  else
    cat "$destination"
  fi
}

# Run psql, stopping at the first error
run_psql() {
  psql -X -v ON_ERROR_STOP=1 -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" "$@"
}

send_heartbeat

# Variable defaults
: "${DB_PORT:=5432}"

# Decide whether to rename the schema
rename_schema=""
if [ -n "$SOURCE_SCHEMA" ] && [ -n "$TARGET_SCHEMA" ] && [ "$SOURCE_SCHEMA" != "$TARGET_SCHEMA" ]; then
  if [ "$SOURCE_SCHEMA" = "public" ] || [ "$TARGET_SCHEMA" = "public" ]; then
    echo "The public schema cannot be renamed or replaced" >&2
    exit 1
  fi
  rename_schema=1
fi

# Download the file
destination=$(mktemp -p /data)
echo "About to download $SQL_FILE_URL to $destination"
curl -fsS -o "$destination" "$SQL_FILE_URL"

send_heartbeat

# Test the file
mime_type=$(file -b --mime-type "$destination")
echo "Detected MIME type of $destination: $mime_type"
if [ "$mime_type" = "application/gzip" ]; then
  gzip -t "$destination"
fi

# Reject archives that only pg_restore can read
header=$(mktemp -p /data)
# Closing the pipe early makes read_sql fail, which is expected.
read_sql | head -c 512 > "$header" || true
if [ "$(head -c 5 "$header" | tr -d '\0')" = "PGDMP" ] || [ "$(file -b --mime-type "$header")" = "application/x-tar" ]; then
  echo "Only plain text SQL is supported, not pg_dump archives. Use pg_dump with --format=plain." >&2
  exit 1
fi

# Run the file
echo "About to import $destination to pgsql://$DB_HOST:$DB_PORT/$DB_NAME"
# pg_dump 17 sets transaction_timeout to its default value in the first lines
# of the file. Older servers reject the setting, so leave it out.
# shellcheck disable=SC2086 # PSQL_OPTS can contain several options
read_sql | sed '1,50{/^SET transaction_timeout = 0;$/d;}' | run_psql $PSQL_OPTS
echo "Import from $destination completed"

# Replace the target schema with the one just loaded
if [ -n "$rename_schema" ]; then
  echo "About to replace schema $TARGET_SCHEMA with $SOURCE_SCHEMA"
  run_psql -v source="$SOURCE_SCHEMA" -v target="$TARGET_SCHEMA" <<'SQL'
BEGIN;
DROP SCHEMA IF EXISTS :"target" CASCADE;
ALTER SCHEMA :"source" RENAME TO :"target";
COMMIT;
SQL
  echo "Schema $TARGET_SCHEMA replaced"
fi

json_output=$(jq -cn --arg host "$DB_HOST" --arg status complete '{"host":$host,"status":$status}')

# Invoke webhook
if [ -n "$COMPLETED_WEBHOOK" ]; then
  echo "About to make a POST request to $COMPLETED_WEBHOOK"
  curl -L -v -H "Content-Type: application/json" --data "$json_output" -X POST "$COMPLETED_WEBHOOK"
fi

# Send activity success
if [ -n "$SFN_TASK_TOKEN" ]; then
  aws stepfunctions send-task-success --task-token "$SFN_TASK_TOKEN" --task-output "$json_output"
fi
