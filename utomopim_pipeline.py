import json
import sys
import traceback
from datetime import datetime, timezone

import requests
import pyodbc


# ============================================================
# CONFIGURATION
# ============================================================

API_URL = (
    "https://api.utomopim.com/channel/api/products/"
    "6a292bfb23c85/feed.json?x-client=uei"
)

SQL_SERVER = "COLODWH0105"
SQL_DATABASE = "SPOD_STG"
SQL_DRIVER = "ODBC Driver 17 for SQL Server"

CONNECTION_STRING = (
    f"DRIVER={{{SQL_DRIVER}}};"
    f"SERVER={SQL_SERVER};"
    f"DATABASE={SQL_DATABASE};"
    "Trusted_Connection=yes;"
    "TrustServerCertificate=yes;"
)

REQUEST_TIMEOUT_SECONDS = 120
DEBUG = True


# ============================================================
# HELPERS
# ============================================================

def log(message):
    print(
        f"[{datetime.now().strftime('%Y-%m-%d %H:%M:%S')}] "
        f"{message}"
    )


def unix_to_datetime(value):
    if value in (None, "", 0, "0"):
        return None

    try:
        return datetime.fromtimestamp(
            float(value),
            tz=timezone.utc
        ).replace(tzinfo=None)
    except Exception:
        return None


def json_scalar(value):
    if value is None:
        return None

    if isinstance(value, (dict, list)):
        return json.dumps(value, ensure_ascii=False)

    if isinstance(value, bool):
        return int(value)

    return str(value)


def get_nested_code_label(product, field_name):
    value = product.get(field_name)

    if not isinstance(value, dict):
        return None, None

    return value.get("code"), value.get("label")


def sql_connection():
    return pyodbc.connect(
        CONNECTION_STRING,
        autocommit=False
    )


# ============================================================
# API
# ============================================================

def fetch_api():
    log("Calling U-TOMO API...")

    response = requests.get(
        API_URL,
        timeout=REQUEST_TIMEOUT_SECONDS
    )

    log(f"HTTP status: {response.status_code}")

    response.raise_for_status()

    data = response.json()

    if not isinstance(data, dict):
        raise RuntimeError(
            "U-TOMO API response is not a JSON object."
        )

    if data.get("status") is not True:
        raise RuntimeError(
            f"U-TOMO API returned status={data.get('status')}"
        )

    items = data.get("items")

    if not isinstance(items, list):
        raise RuntimeError(
            "U-TOMO API response does not contain an items array."
        )

    expected_total = data.get("total")

    log(f"API total: {expected_total}")
    log(f"Products received: {len(items)}")

    if (
        expected_total is not None
        and int(expected_total) != len(items)
    ):
        raise RuntimeError(
            "API total mismatch. "
            f"Expected={expected_total}, "
            f"received={len(items)}"
        )

    # Make sure every product has a PIM ID.
    api_ids = []

    for product in items:
        pim_id = product.get("id")

        if pim_id is None:
            raise RuntimeError(
                "A product was returned without an id/PIM_ID."
            )

        api_ids.append(int(pim_id))

    if len(api_ids) != len(set(api_ids)):
        raise RuntimeError(
            "Duplicate PIM_ID detected inside the current U-TOMO API response."
        )

    return data, items, set(api_ids)


# ============================================================
# SOURCE COMPARISON
# ============================================================

def get_existing_source_ids(cursor):
    cursor.execute(
        """
        SELECT PIM_ID
        FROM dbo.SRC_PIM_PRODUCT_JSON
        WHERE PIM_ID IS NOT NULL
        """
    )

    return {
        int(row[0])
        for row in cursor.fetchall()
    }


def calculate_product_changes(existing_ids, api_ids):
    new_ids = api_ids - existing_ids
    historical_ids = existing_ids - api_ids
    existing_current_ids = api_ids & existing_ids

    return (
        len(new_ids),
        len(existing_current_ids),
        len(historical_ids),
    )


# ============================================================
# 1. RAW API SNAPSHOT
# ============================================================

def insert_raw_api_snapshot(cursor, full_response):
    raw_json = json.dumps(
        full_response,
        ensure_ascii=False
    )

    cursor.execute(
        """
        INSERT INTO dbo.SRC_PIM_JSON
        (
            JSON_DATA
        )
        OUTPUT INSERTED.ID
        VALUES
        (
            ?
        )
        """,
        raw_json
    )

    row = cursor.fetchone()

    if row is None:
        raise RuntimeError(
            "SRC_PIM_JSON was inserted but ID could not be retrieved."
        )

    raw_id = row[0]

    log(
        f"SRC_PIM_JSON inserted. ID={raw_id}"
    )

    return raw_id


# ============================================================
# 2. PRODUCT-LEVEL SOURCE
# ============================================================

def upsert_product_source(cursor, items):
    inserted = 0
    updated = 0

    for product in items:
        pim_id = product.get("id")

        if pim_id is None:
            raise RuntimeError(
                "A product is missing its id/PIM_ID."
            )

        product_json = json.dumps(
            product,
            ensure_ascii=False
        )

        cursor.execute(
            """
            UPDATE dbo.SRC_PIM_PRODUCT_JSON
            SET
                JSON_DATA = ?,
                LOAD_DATE = GETDATE()
            WHERE PIM_ID = ?
            """,
            product_json,
            pim_id
        )

        if cursor.rowcount == 0:
            cursor.execute(
                """
                INSERT INTO dbo.SRC_PIM_PRODUCT_JSON
                (
                    PIM_ID,
                    JSON_DATA
                )
                VALUES
                (
                    ?,
                    ?
                )
                """,
                pim_id,
                product_json
            )

            inserted += 1
        else:
            updated += 1

    log(
        "SRC_PIM_PRODUCT_JSON: "
        f"inserted={inserted}, updated={updated}"
    )

    return inserted, updated


# ============================================================
# 3. STAGING
# ============================================================

def get_staging_columns(cursor):
    cursor.execute(
        """
        SELECT name
        FROM sys.columns
        WHERE object_id =
            OBJECT_ID('dbo.STG_PIM_PRODUCT_JSON')
        ORDER BY column_id
        """
    )

    return {
        row[0]
        for row in cursor.fetchall()
    }


def build_staging_row(product, staging_columns):
    row = {}

    explicit = {
        "PIM_ID": product.get("id"),
        "PRODUCT_NAME": product.get("name"),
        "IS_PARENT": product.get("is_parent"),
        "IS_CHILD": product.get("is_child"),
        "ARCHIVED": product.get("archived"),
        "PRODUCT_STATUS": product.get("status"),
        "MODEL_NAME": product.get("model_name"),
        "VERSION_NUMBER": product.get("version_number"),
        "LEAFLET": product.get("leaflet"),
        "ENVIRONMENTAL": product.get("environmental"),
        "CREATED_DATE": unix_to_datetime(
            product.get("created")
        ),
        "UPDATED_DATE": unix_to_datetime(
            product.get("updated")
        ),
    }

    for key, value in explicit.items():
        if key in staging_columns:
            row[key] = value

    parent = product.get("parent")

    if isinstance(parent, dict):
        if "PARENT_ID" in staging_columns:
            row["PARENT_ID"] = parent.get("id")

        if "PARENT_NAME" in staging_columns:
            row["PARENT_NAME"] = parent.get("name")

    nested_mappings = {
        "product_brand": (
            "PRODUCT_BRAND_CODE",
            "PRODUCT_BRAND_LABEL"
        ),
        "factory": (
            "FACTORY_CODE",
            "FACTORY_LABEL"
        ),
        "product_line": (
            "PRODUCT_LINE_CODE",
            "PRODUCT_LINE_LABEL"
        ),
        "design_style": (
            "DESIGN_STYLE_CODE",
            "DESIGN_STYLE_LABEL"
        ),
        "oracle_sales_channel_categ_set": (
            "ORACLE_SALES_CHANNEL_CATEG_SET_CODE",
            "ORACLE_SALES_CHANNEL_CATEG_SET_LABEL"
        ),
        "oracle_demand_category_1": (
            "ORACLE_DEMAND_CATEGORY_1_CODE",
            "ORACLE_DEMAND_CATEGORY_1_LABEL"
        ),
        "oracle_item_category_set_2": (
            "ORACLE_ITEM_CATEGORY_SET_2_CODE",
            "ORACLE_ITEM_CATEGORY_SET_2_LABEL"
        ),
        "oracle_item_category_set_3": (
            "ORACLE_ITEM_CATEGORY_SET_3_CODE",
            "ORACLE_ITEM_CATEGORY_SET_3_LABEL"
        ),
    }

    for json_name, (code_col, label_col) in nested_mappings.items():
        code, label = get_nested_code_label(
            product,
            json_name
        )

        if code_col in staging_columns:
            row[code_col] = code

        if label_col in staging_columns:
            row[label_col] = label

    # associations are deliberately excluded.
    excluded = {
        "id",
        "name",
        "is_parent",
        "is_child",
        "archived",
        "parent",
        "created",
        "updated",
        "status",
        "model_name",
        "version_number",
        "leaflet",
        "environmental",
        "product_brand",
        "factory",
        "product_line",
        "design_style",
        "oracle_sales_channel_categ_set",
        "oracle_demand_category_1",
        "oracle_item_category_set_2",
        "oracle_item_category_set_3",
        "associations",
    }

    for json_name, value in product.items():
        if json_name in excluded:
            continue

        if json_name in staging_columns:
            row[json_name] = json_scalar(value)

    return row


def upsert_staging(cursor, items, staging_columns):
    inserted = 0
    updated = 0

    for product in items:
        row = build_staging_row(
            product,
            staging_columns
        )

        pim_id = row.get("PIM_ID")

        if pim_id is None:
            raise RuntimeError(
                "Cannot stage product without PIM_ID."
            )

        row.pop("ID", None)
        row.pop("LOAD_DATE", None)

        columns = list(row.keys())
        update_columns = [
            c for c in columns
            if c != "PIM_ID"
        ]

        if update_columns:
            set_clause = ", ".join(
                f"[{c}] = ?"
                for c in update_columns
            )

            cursor.execute(
                f"""
                UPDATE dbo.STG_PIM_PRODUCT_JSON
                SET
                    {set_clause},
                    LOAD_DATE = GETDATE()
                WHERE PIM_ID = ?
                """,
                [row[c] for c in update_columns]
                + [pim_id]
            )
        else:
            cursor.execute(
                """
                UPDATE dbo.STG_PIM_PRODUCT_JSON
                SET LOAD_DATE = GETDATE()
                WHERE PIM_ID = ?
                """,
                pim_id
            )

        if cursor.rowcount == 0:
            cursor.execute(
                f"""
                INSERT INTO dbo.STG_PIM_PRODUCT_JSON
                (
                    {", ".join(
                        f"[{c}]"
                        for c in columns
                    )}
                )
                VALUES
                (
                    {", ".join(
                        "?"
                        for _ in columns
                    )}
                )
                """,
                [row[c] for c in columns]
            )

            inserted += 1
        else:
            updated += 1

    log(
        "STG_PIM_PRODUCT_JSON: "
        f"inserted={inserted}, updated={updated}"
    )

    return inserted, updated


# ============================================================
# 4. FINAL PRODUCT
# ============================================================

def upsert_final_product(cursor, items):
    inserted = 0
    updated = 0

    for product in items:
        pim_id = product.get("id")

        parent = product.get("parent")

        parent_id = (
            parent.get("id")
            if isinstance(parent, dict)
            else None
        )

        parent_name = (
            parent.get("name")
            if isinstance(parent, dict)
            else None
        )

        update_values = (
            product.get("name"),
            product.get("is_parent"),
            product.get("is_child"),
            product.get("archived"),
            parent_id,
            parent_name,
            unix_to_datetime(
                product.get("created")
            ),
            unix_to_datetime(
                product.get("updated")
            ),
            product.get("status"),
            product.get("model_name"),
            product.get("version_number"),
            product.get("leaflet"),
            product.get("environmental"),
            pim_id,
        )

        cursor.execute(
            """
            UPDATE dbo.PIM_PRODUCT
            SET
                PRODUCT_NAME = ?,
                IS_PARENT = ?,
                IS_CHILD = ?,
                ARCHIVED = ?,
                PARENT_ID = ?,
                PARENT_NAME = ?,
                CREATED_DATE = ?,
                UPDATED_DATE = ?,
                PRODUCT_STATUS = ?,
                MODEL_NAME = ?,
                VERSION_NUMBER = ?,
                LEAFLET = ?,
                ENVIRONMENTAL = ?,
                LOAD_DATE = GETDATE()
            WHERE PIM_ID = ?
            """,
            update_values
        )

        if cursor.rowcount == 0:
            cursor.execute(
                """
                INSERT INTO dbo.PIM_PRODUCT
                (
                    PIM_ID,
                    PRODUCT_NAME,
                    IS_PARENT,
                    IS_CHILD,
                    ARCHIVED,
                    PARENT_ID,
                    PARENT_NAME,
                    CREATED_DATE,
                    UPDATED_DATE,
                    PRODUCT_STATUS,
                    MODEL_NAME,
                    VERSION_NUMBER,
                    LEAFLET,
                    ENVIRONMENTAL
                )
                VALUES
                (
                    ?, ?, ?, ?, ?, ?, ?, ?,
                    ?, ?, ?, ?, ?, ?
                )
                """,
                (
                    pim_id,
                    product.get("name"),
                    product.get("is_parent"),
                    product.get("is_child"),
                    product.get("archived"),
                    parent_id,
                    parent_name,
                    unix_to_datetime(
                        product.get("created")
                    ),
                    unix_to_datetime(
                        product.get("updated")
                    ),
                    product.get("status"),
                    product.get("model_name"),
                    product.get("version_number"),
                    product.get("leaflet"),
                    product.get("environmental"),
                )
            )

            inserted += 1
        else:
            updated += 1

    log(
        "PIM_PRODUCT: "
        f"inserted={inserted}, updated={updated}"
    )

    return inserted, updated


# ============================================================
# VALIDATION
# ============================================================

def validate(cursor, expected_api_count):
    checks = {}

    cursor.execute(
        "SELECT COUNT(*) FROM dbo.SRC_PIM_PRODUCT_JSON"
    )
    checks["SRC_PIM_PRODUCT_JSON"] = cursor.fetchone()[0]

    cursor.execute(
        "SELECT COUNT(*) FROM dbo.STG_PIM_PRODUCT_JSON"
    )
    checks["STG_PIM_PRODUCT_JSON"] = cursor.fetchone()[0]

    cursor.execute(
        "SELECT COUNT(*) FROM dbo.PIM_PRODUCT"
    )
    checks["PIM_PRODUCT"] = cursor.fetchone()[0]

    cursor.execute(
        """
        SELECT COUNT(*)
        FROM
        (
            SELECT PIM_ID
            FROM dbo.SRC_PIM_PRODUCT_JSON
            GROUP BY PIM_ID
            HAVING COUNT(*) > 1
        ) x
        """
    )
    checks["SOURCE_DUPLICATE_PIM_ID"] = (
        cursor.fetchone()[0]
    )

    cursor.execute(
        """
        SELECT COUNT(*)
        FROM
        (
            SELECT PIM_ID
            FROM dbo.STG_PIM_PRODUCT_JSON
            GROUP BY PIM_ID
            HAVING COUNT(*) > 1
        ) x
        """
    )
    checks["STAGING_DUPLICATE_PIM_ID"] = (
        cursor.fetchone()[0]
    )

    log("Validation:")

    for key, value in checks.items():
        log(f"  {key}: {value}")

    if checks["SRC_PIM_PRODUCT_JSON"] < expected_api_count:
        raise RuntimeError(
            "Source product count is lower than API count."
        )

    if checks["STG_PIM_PRODUCT_JSON"] < expected_api_count:
        raise RuntimeError(
            "Staging product count is lower than API count."
        )

    if checks["PIM_PRODUCT"] < expected_api_count:
        raise RuntimeError(
            "Final product count is lower than API count."
        )

    if checks["SOURCE_DUPLICATE_PIM_ID"] != 0:
        raise RuntimeError(
            "Duplicate PIM_ID detected in source product table."
        )

    if checks["STAGING_DUPLICATE_PIM_ID"] != 0:
        raise RuntimeError(
            "Duplicate PIM_ID detected in staging table."
        )


# ============================================================
# AUDIT LOG
# ============================================================

def create_audit_run(audit_conn, started):
    cursor = audit_conn.cursor()
    cursor.execute(
        """
        INSERT INTO dbo.PIM_LOAD_LOG
        (
            START_TIME,
            STATUS
        )
        OUTPUT INSERTED.RUN_ID
        VALUES
        (
            ?,
            'RUNNING'
        )
        """,
        started
    )

    row = cursor.fetchone()
    audit_conn.commit()

    if row is None:
        raise RuntimeError("Could not create PIM_LOAD_LOG audit row.")

    return int(row[0])


def update_audit_run(
    audit_conn,
    run_id,
    end_time,
    api_product_count=None,
    new_product_count=None,
    updated_product_count=None,
    historical_product_count=None,
    source_inserted=None,
    staging_inserted=None,
    final_inserted=None,
    status=None,
    error_message=None,
):
    cursor = audit_conn.cursor()

    cursor.execute(
        """
        UPDATE dbo.PIM_LOAD_LOG
        SET
            END_TIME = ?,
            API_PRODUCT_COUNT = ?,
            NEW_PRODUCT_COUNT = ?,
            UPDATED_PRODUCT_COUNT = ?,
            HISTORICAL_PRODUCT_COUNT = ?,
            SOURCE_INSERTED = ?,
            STAGING_INSERTED = ?,
            FINAL_INSERTED = ?,
            STATUS = ?,
            ERROR_MESSAGE = ?
        WHERE RUN_ID = ?
        """,
        end_time,
        api_product_count,
        new_product_count,
        updated_product_count,
        historical_product_count,
        source_inserted,
        staging_inserted,
        final_inserted,
        status,
        error_message[:4000] if error_message else None,
        run_id,
    )

    audit_conn.commit()


# ============================================================
# MAIN
# ============================================================

def main():
    started = datetime.now()
    conn = None
    audit_conn = None
    run_id = None

    # Counters used both for console output and audit logging.
    api_product_count = None
    new_count = None
    current_count = None
    historical_count = None
    source_inserted = 0
    staging_inserted = 0
    final_inserted = 0
    source_updated = 0
    staging_updated = 0
    final_updated = 0

    log("=" * 70)
    log("U-TOMO PIM SQL SERVER INGESTION STARTED")
    log("=" * 70)

    try:
        # ----------------------------------------------------
        # Create the audit row using a SEPARATE connection.
        # This means the audit record survives a data rollback.
        # ----------------------------------------------------
        audit_conn = sql_connection()
        run_id = create_audit_run(audit_conn, started)
        log(f"Audit RUN_ID: {run_id}")

        full_response, items, api_ids = fetch_api()
        api_product_count = len(api_ids)

        conn = sql_connection()
        cursor = conn.cursor()

        log("Connected to SQL Server.")
        log(f"Target database: {SQL_DATABASE}")

        # ----------------------------------------------------
        # Determine new/current/historical products
        # before modifying source data.
        # ----------------------------------------------------
        existing_source_ids = get_existing_source_ids(cursor)

        new_count, current_count, historical_count = (
            calculate_product_changes(
                existing_source_ids,
                api_ids
            )
        )

        log(f"API products                 : {api_product_count}")
        log(f"Existing current products   : {current_count}")
        log(f"New products                 : {new_count}")
        log(
            "Historical products retained : "
            f"{historical_count}"
        )

        # ----------------------------------------------------
        # RAW SNAPSHOT
        # ----------------------------------------------------
        insert_raw_api_snapshot(
            cursor,
            full_response
        )

        # ----------------------------------------------------
        # PRODUCT SOURCE
        # ----------------------------------------------------
        source_inserted, source_updated = (
            upsert_product_source(
                cursor,
                items
            )
        )

        # ----------------------------------------------------
        # STAGING
        # ----------------------------------------------------
        staging_columns = get_staging_columns(
            cursor
        )

        log(
            f"Staging columns available: "
            f"{len(staging_columns)}"
        )

        staging_inserted, staging_updated = (
            upsert_staging(
                cursor,
                items,
                staging_columns
            )
        )

        # ----------------------------------------------------
        # FINAL
        # ----------------------------------------------------
        final_inserted, final_updated = (
            upsert_final_product(
                cursor,
                items
            )
        )

        # ----------------------------------------------------
        # VALIDATION
        # ----------------------------------------------------
        validate(
            cursor,
            api_product_count
        )

        conn.commit()

        elapsed = datetime.now() - started

        # ----------------------------------------------------
        # AUDIT SUCCESS
        # UPDATED_PRODUCT_COUNT is the number of API products
        # that already existed before this run.
        # ----------------------------------------------------
        update_audit_run(
            audit_conn=audit_conn,
            run_id=run_id,
            end_time=datetime.now(),
            api_product_count=api_product_count,
            new_product_count=new_count,
            updated_product_count=current_count,
            historical_product_count=historical_count,
            source_inserted=source_inserted,
            staging_inserted=staging_inserted,
            final_inserted=final_inserted,
            status="SUCCESS",
            error_message=None,
        )

        log("=" * 70)
        log("LOAD SUMMARY")
        log(f"API PRODUCTS                 : {api_product_count}")
        log(
            "NEW PRODUCTS                 : "
            f"{new_count}"
        )
        log(
            "UPDATED SOURCE PRODUCTS      : "
            f"{source_updated}"
        )
        log(
            "UPDATED STAGING PRODUCTS     : "
            f"{staging_updated}"
        )
        log(
            "UPDATED FINAL PRODUCTS       : "
            f"{final_updated}"
        )
        log(
            "HISTORICAL PRODUCTS RETAINED : "
            f"{historical_count}"
        )
        log(
            "SOURCE INSERTED              : "
            f"{source_inserted}"
        )
        log(
            "STAGING INSERTED             : "
            f"{staging_inserted}"
        )
        log(
            "FINAL INSERTED               : "
            f"{final_inserted}"
        )
        log("AUDIT STATUS                 : SUCCESS")
        log("=" * 70)
        log("SUCCESS - TRANSACTION COMMITTED")
        log(
            f"Products processed: {api_product_count}"
        )
        log(f"Elapsed time: {elapsed}")
        log("=" * 70)

    except Exception as exc:
        error_message = str(exc)

        log("=" * 70)
        log("ERROR - TRANSACTION WILL BE ROLLED BACK")
        log(error_message)

        if DEBUG:
            traceback.print_exc()

        if conn is not None:
            try:
                conn.rollback()
                log("SQL transaction rolled back.")
            except Exception as rollback_error:
                log(
                    "Rollback error: "
                    f"{rollback_error}"
                )

        # ----------------------------------------------------
        # Write FAILED audit status using the separate audit
        # connection so this record is NOT rolled back.
        # ----------------------------------------------------
        if audit_conn is not None and run_id is not None:
            try:
                update_audit_run(
                    audit_conn=audit_conn,
                    run_id=run_id,
                    end_time=datetime.now(),
                    api_product_count=api_product_count,
                    new_product_count=new_count,
                    updated_product_count=current_count,
                    historical_product_count=historical_count,
                    source_inserted=source_inserted,
                    staging_inserted=staging_inserted,
                    final_inserted=final_inserted,
                    status="FAILED",
                    error_message=error_message,
                )
                log(f"Audit RUN_ID {run_id} marked FAILED.")
            except Exception as audit_error:
                log(
                    "Could not update FAILED audit record: "
                    f"{audit_error}"
                )

        sys.exit(1)

    finally:
        if conn is not None:
            try:
                conn.close()
                log("SQL connection closed.")
            except Exception:
                pass

        if audit_conn is not None:
            try:
                audit_conn.close()
                log("Audit SQL connection closed.")
            except Exception:
                pass


if __name__ == "__main__":
    main()
