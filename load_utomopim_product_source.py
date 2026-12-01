import json
import pyodbc

SERVER = "COLODWH0105"
DATABASE = "SPOD_STG"

print("Connecting to SQL Server...")

conn = pyodbc.connect(
    f"DRIVER={{ODBC Driver 17 for SQL Server}};"
    f"SERVER={SERVER};"
    f"DATABASE={DATABASE};"
    f"Trusted_Connection=yes;"
)

cursor = conn.cursor()

print("Reading SRC_PIM_JSON...")

cursor.execute("""
    SELECT JSON_DATA
    FROM dbo.SRC_PIM_JSON
    WHERE ID = (SELECT MAX(ID) FROM dbo.SRC_PIM_JSON)
""")

row = cursor.fetchone()

if not row:
    raise Exception("No JSON found in SRC_PIM_JSON")

data = json.loads(row[0])

items = data.get("items", [])

print(f"Products found in JSON: {len(items)}")

# Optional: clear previous product-source load
cursor.execute("TRUNCATE TABLE dbo.SRC_PIM_PRODUCT_JSON")

insert_sql = """
INSERT INTO dbo.SRC_PIM_PRODUCT_JSON
(
    PIM_ID,
    JSON_DATA
)
VALUES (?, ?)
"""

for item in items:
    pim_id = item.get("id")
    product_json = json.dumps(item, ensure_ascii=False)

    cursor.execute(
        insert_sql,
        pim_id,
        product_json
    )

conn.commit()

print(f"Inserted {len(items)} products into SRC_PIM_PRODUCT_JSON")

cursor.execute("""
    SELECT COUNT(*)
    FROM dbo.SRC_PIM_PRODUCT_JSON
""")

count = cursor.fetchone()[0]

print(f"Rows in SRC_PIM_PRODUCT_JSON: {count}")

cursor.close()
conn.close()

print("Done.")