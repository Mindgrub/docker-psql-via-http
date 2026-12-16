# docker-psql-via-http

[![Docker Pulls](https://img.shields.io/docker/pulls/mindgrub/psql-via-http?logo=docker&logoColor=white)](https://hub.docker.com/r/mindgrub/psql-via-http) [![Release Status](https://github.com/Mindgrub/docker-psql-via-http/actions/workflows/release.yml/badge.svg)](https://github.com/Mindgrub/docker-psql-via-http/actions/workflows/release.yml)

An Alpine-based Docker image for downloading a SQL file and executing it with the `psql` client.

There are tags for Alpine 3.21, 3.20, 3.19, and 3.18. This image is available on both the `linux/amd64` and `linux/arm64` platforms.

```bash
# The "latest" tag will always point to the most recent version of Alpine.
docker pull mindgrub/psql-via-http:latest
docker pull mindgrub/psql-via-http:1-alpine-3.21

# Pull other versions or architectures.
docker pull --platform linux/arm64 mindgrub/psql-via-http:1-alpine-3.18
```

## Environment Variables

- `SQL_FILE_URL` – Required. The URL of the `.sql` or `.sql.gz` file to ingest.
- `DB_HOST` – Required. The hostname to which `psql` will connect.
- `DB_PORT` – Optional. The TCP port to which `psql` will connect (Default: "5432").
- `DB_NAME` – Required. The name of the database, which must already exist.
- `DB_USER` – Required. The username to use to connect. This should be the owner of the schema being loaded.
- `PGPASSWORD` – Required. The password to use to connect.
- `SOURCE_SCHEMA` – Optional. The name of the schema in the SQL file. See [Renaming a Schema](#renaming-a-schema).
- `TARGET_SCHEMA` – Optional. The name that the loaded schema should have.
- `PSQL_OPTS` – Optional. Additional command line options to provide to `psql`, separated by spaces. Use `--single-transaction` to roll back everything if any statement fails.
- `COMPLETED_WEBHOOK` – Optional. A URL to receive a POST request containing JSON content once ingestion completes.
- `SFN_TASK_TOKEN` – Optional. A Step Functions [Task Token](https://docs.aws.amazon.com/step-functions/latest/apireference/API_GetActivityTask.html#StepFunctions-GetActivityTask-response-taskToken). If present, this token will be used to call [`SendTaskHeartbeat`](https://docs.aws.amazon.com/step-functions/latest/apireference/API_SendTaskHeartbeat.html) and [`SendTaskSuccess`](https://docs.aws.amazon.com/step-functions/latest/apireference/API_SendTaskSuccess.html). The task output is a JSON object with two properties: `host` and `status`.

The webhook and the task token are only used after a successful load. If a load fails, the container exits with a non-zero status.

## Supported Files

The file must be plain text SQL, optionally compressed with gzip. Archives from `pg_dump` in the custom or tar format are rejected, because only `pg_restore` can read them.

These `pg_dump` options produce files that work well, and are the ones used by [pgdump-to-s3](https://github.com/Mindgrub/docker-pgdump-to-s3):

```bash
pg_dump --format=plain --no-owner --no-acl --clean --if-exists
```

The file runs as given, with one exception: `SET transaction_timeout = 0;` is removed from the first 50 lines. `pg_dump` 17 writes this default value, which older servers reject.

## Loading over Existing Data

The load stops at the first error, and statements that already ran stay in effect.

| SQL file | Existing tables |
| --- | --- |
| Made with `--clean --if-exists` | Dropped and recreated |
| Made without those options | The load stops at the first object that already exists |
| Data only | Rows are added, or the load stops on a duplicate key |

Other common reasons for a load to stop:

- The user doesn't own an existing table, schema, or extension that the file replaces.
- An object missing from the file depends on one being dropped.
- The file names a role that doesn't exist in the target.

Connections that are using a table block it from being dropped. Stop the application before loading.

## Renaming a Schema

Set both `SOURCE_SCHEMA` and `TARGET_SCHEMA` to load a file made from a schema with a different name. If they are equal, or either is missing, nothing is renamed.

The file loads under its original schema name. A single transaction then drops the target schema and renames the loaded one. If anything fails, the target schema is unchanged.

- **Everything in the target schema is replaced**, including tables that aren't in the file.
- A schema in the target database that is already named `SOURCE_SCHEMA` is replaced if the file drops it.
- Schema names written inside functions aren't updated.
- Neither schema can be `public`.

## Permissions

Recreated objects belong to `DB_USER`. A file made with `--clean` also recreates the schema, which removes privileges and default privileges granted to other users. Grant them again after loading.
