"""Create a versioned, compressed snapshot of a Snowflake database's tables."""

from __future__ import annotations

import base64
import gzip
import hashlib
import io
import json
import os
import re
import sys
import tempfile
from datetime import date, datetime, time, timezone
from decimal import Decimal
from pathlib import Path
from urllib.parse import quote


MAX_COMPRESSED_TABLE_BYTES = 90 * 1024 * 1024


def quote_identifier(value: str) -> str:
    """Quote a Snowflake identifier, including embedded quote characters."""
    if not isinstance(value, str) or not value:
        raise ValueError("Snowflake identifiers must be non-empty strings")
    return '"' + value.replace('"', '""') + '"'


def safe_filename(value: str) -> str:
    encoded = quote(value, safe="-_.") or "_"
    return "%2E" * len(encoded) if encoded in {".", ".."} else encoded


def json_value(value):
    """Convert connector values to deterministic, loss-aware JSON values."""
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    if isinstance(value, Decimal):
        return {"$snowflake_type": "NUMBER", "value": str(value)}
    if isinstance(value, datetime):
        return {"$snowflake_type": "TIMESTAMP", "value": value.isoformat()}
    if isinstance(value, date):
        return {"$snowflake_type": "DATE", "value": value.isoformat()}
    if isinstance(value, time):
        return {"$snowflake_type": "TIME", "value": value.isoformat()}
    if isinstance(value, bytes):
        return {
            "$snowflake_type": "BINARY",
            "encoding": "base64",
            "value": base64.b64encode(value).decode("ascii"),
        }
    if isinstance(value, dict):
        return {str(key): json_value(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [json_value(item) for item in value]
    if hasattr(value, "item"):
        return json_value(value.item())
    raise TypeError(f"Unsupported Snowflake value type: {type(value).__name__}")


def write_table_data(cursor, output_path: Path, fetch_size: int = 1000) -> dict:
    """Stream the active SELECT result to deterministic NDJSON gzip."""
    columns = [description[0] for description in (cursor.description or [])]
    if not columns:
        raise ValueError("Table query returned no columns")

    output_path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary_name = tempfile.mkstemp(
        prefix=f".{output_path.name}.", suffix=".tmp", dir=output_path.parent
    )
    os.close(fd)
    temporary_path = Path(temporary_name)
    row_count = 0
    try:
        with temporary_path.open("wb") as raw_file:
            with gzip.GzipFile(
                filename="", mode="wb", fileobj=raw_file, mtime=0
            ) as compressed:
                with io.TextIOWrapper(compressed, encoding="utf-8", newline="\n") as text:
                    while True:
                        rows = cursor.fetchmany(fetch_size)
                        if not rows:
                            break
                        for row in rows:
                            record = {
                                name: json_value(value)
                                for name, value in zip(columns, row, strict=True)
                            }
                            text.write(
                                json.dumps(record, ensure_ascii=False, sort_keys=True)
                                + "\n"
                            )
                            row_count += 1
        compressed_size = temporary_path.stat().st_size
        if compressed_size > MAX_COMPRESSED_TABLE_BYTES:
            raise ValueError(
                f"Compressed table exceeds {MAX_COMPRESSED_TABLE_BYTES // (1024 * 1024)} MiB; "
                "GitHub repository backup limit reached"
            )
        digest = hashlib.sha256(temporary_path.read_bytes()).hexdigest()
        os.replace(temporary_path, output_path)
    except Exception:
        temporary_path.unlink(missing_ok=True)
        raise

    return {
        "columns": columns,
        "row_count": row_count,
        "sha256_gzip": digest,
        "compressed_bytes": compressed_size,
    }


def _fetch_all(cursor, statement: str, params=None):
    cursor.execute(statement, params) if params is not None else cursor.execute(statement)
    return cursor.fetchall()


def create_snapshot(connection, database: str, backup_root: Path, snapshot_id: str) -> Path:
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", snapshot_id):
        raise ValueError("snapshot_id may contain only letters, digits, dot, underscore, and dash")

    db_sql = quote_identifier(database)
    destination = Path(backup_root) / safe_filename(database) / snapshot_id
    if destination.exists():
        raise FileExistsError(f"Snapshot path already exists: {destination}")
    destination.mkdir(parents=True, exist_ok=False)
    cursor = connection.cursor()
    try:
        table_rows = _fetch_all(
            cursor,
            f"SELECT TABLE_SCHEMA, TABLE_NAME FROM {db_sql}.INFORMATION_SCHEMA.TABLES "
            "WHERE TABLE_TYPE = 'BASE TABLE' AND TABLE_SCHEMA <> 'INFORMATION_SCHEMA' "
            "ORDER BY TABLE_SCHEMA, TABLE_NAME",
        )
        view_rows = _fetch_all(
            cursor,
            f"SELECT TABLE_SCHEMA, TABLE_NAME FROM {db_sql}.INFORMATION_SCHEMA.VIEWS "
            "WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA' ORDER BY TABLE_SCHEMA, TABLE_NAME",
        )
        if not table_rows:
            raise RuntimeError(
                f"No base tables were visible in {database}; refusing to publish an empty backup"
            )

        tables = []
        for schema, table in table_rows:
            qualified_name = ".".join(
                quote_identifier(part) for part in (database, schema, table)
            )
            ddl_rows = _fetch_all(
                cursor, "SELECT GET_DDL('TABLE', %s)", (qualified_name,)
            )
            if not ddl_rows or not ddl_rows[0][0]:
                raise RuntimeError(f"Could not read DDL for {database}.{schema}.{table}")
            cursor.execute(f"SELECT * FROM {qualified_name}")
            relative_file = Path(safe_filename(schema)) / (safe_filename(table) + ".ndjson.gz")
            data_info = write_table_data(cursor, destination / relative_file)
            tables.append(
                {
                    "schema": schema,
                    "name": table,
                    "ddl": ddl_rows[0][0] if ddl_rows else None,
                    "data_file": relative_file.as_posix(),
                    **data_info,
                }
            )

        views = []
        for schema, view in view_rows:
            qualified_name = ".".join(
                quote_identifier(part) for part in (database, schema, view)
            )
            ddl_rows = _fetch_all(
                cursor, "SELECT GET_DDL('VIEW', %s)", (qualified_name,)
            )
            if not ddl_rows or not ddl_rows[0][0]:
                raise RuntimeError(f"Could not read DDL for view {database}.{schema}.{view}")
            views.append(
                {"schema": schema, "name": view, "ddl": ddl_rows[0][0] if ddl_rows else None}
            )

        manifest = {
            "format_version": 1,
            "database": database,
            "snapshot_id": snapshot_id,
            "created_at_utc": datetime.now(timezone.utc).isoformat(),
            "scope": "base table DDL and rows; view DDL",
            "tables": tables,
            "views": views,
            "omitted_object_types": [
                "stages", "file formats", "sequences", "tasks", "streams", "procedures", "functions", "policies"
            ],
        }
        manifest_path = destination / "manifest.json"
        manifest_path.write_text(
            json.dumps(manifest, indent=2, ensure_ascii=False, sort_keys=True) + "\n",
            encoding="utf-8",
        )
    finally:
        cursor.close()
        connection.close()
    return destination


def connect_from_environment():
    required = ("SNOWFLAKE_ACCOUNT", "SNOWFLAKE_USER", "SNOWFLAKE_PRIVATE_KEY")
    missing = [name for name in required if not os.environ.get(name)]
    if missing:
        raise RuntimeError("Missing required environment variables: " + ", ".join(missing))
    try:
        import snowflake.connector
    except ImportError as exc:
        raise RuntimeError(
            "Install requirements-backup.txt to use the Snowflake export command"
        ) from exc

    private_key = os.environ["SNOWFLAKE_PRIVATE_KEY"].replace("\\n", "\n").encode()
    params = {
        "account": os.environ["SNOWFLAKE_ACCOUNT"],
        "user": os.environ["SNOWFLAKE_USER"],
        "authenticator": "SNOWFLAKE_JWT",
        "private_key": private_key,
        "warehouse": os.environ.get("SNOWFLAKE_WAREHOUSE", "WH_C1_G3"),
        "database": os.environ.get("SNOWFLAKE_DATABASE", "DB_C1_G3"),
        "login_timeout": 60,
        "query_timeout": 1800,
    }
    if os.environ.get("SNOWFLAKE_PRIVATE_KEY_PASSWORD"):
        params["private_key_password"] = os.environ["SNOWFLAKE_PRIVATE_KEY_PASSWORD"]
    if os.environ.get("SNOWFLAKE_ROLE"):
        params["role"] = os.environ["SNOWFLAKE_ROLE"]
    return snowflake.connector.connect(**params)


def main() -> int:
    database = os.environ.get("SNOWFLAKE_DATABASE", "DB_C1_G3")
    backup_root = Path(os.environ.get("SNOWFLAKE_BACKUP_ROOT", "backups"))
    snapshot_id = os.environ.get(
        "SNAPSHOT_ID", datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    )
    try:
        snapshot_path = create_snapshot(
            connect_from_environment(), database, backup_root, snapshot_id
        )
    except Exception as exc:
        print(f"Snowflake backup failed: {exc}", file=sys.stderr)
        return 1
    print(f"Snowflake snapshot created: {snapshot_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
