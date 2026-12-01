UEI U-TOMO PIM Integration

Complete Technical Implementation & Handover Documentation

U-TOMO PIM REST API → Python → SQL Server → PIM Product Master → Power BI

Status: Completed

## 1. Executive Summary

This document captures the completed U-TOMO PIM implementation. The solution retrieves product data from the U-TOMO REST API, preserves the original API response for audit/recovery, stores one JSON document per product, transforms selected JSON attributes into relational staging columns, updates the product-master layer, and exposes the product data to the existing Power BI reporting SQL.

The design deliberately separates raw source data from transformed relational data, providing traceability, recovery, and the ability to rebuild transformations without repeatedly depending on the external API.

## 2. Final Architecture

U-TOMO PIM REST API
        |
        v
F:\PRD\PIM\utomopim_pipeline.py
        |
        +-------------------------------+
        |                               |
        v                               v
dbo.SRC_PIM_JSON              dbo.SRC_PIM_PRODUCT_JSON
Complete API response          One JSON document / product
        |                               |
        +---------------+---------------+
                        |
                        v
              dbo.STG_PIM_PRODUCT_JSON
              JSON -> relational columns
                        |
                        v
                 dbo.PIM_PRODUCT
                 Product Master
                        |
                        v
                   Power BI
                    PIM Report

## 3. Environment

## 4. Database Layers

## 5. Python Integration

Calls the U-TOMO REST API and validates the response.

Stores the complete API response in SRC_PIM_JSON.

Splits the items array into one product JSON document per row.

Maps scalar fields into relational staging.

Handles selected nested objects using their readable labels.

Converts Unix epoch created/updated timestamps to SQL date/time values.

Updates existing products and retains historical products where applicable.

## 6. JSON Transformation

Top-level scalar fields are mapped directly where appropriate. Selected nested objects are flattened into code/label columns. Arrays such as categories, category_ids, associations and contents are retained in raw JSON rather than being forced into a single-value SQL column.

## 7. SignalArea and WM_Function

signal_area:
{"code":"medium_0_15km","label":"Medium (0-15km / 0-9mi)"}

wm_function:
{"code":"flat","label":"Flat"}

The pipeline extracts the label from the nested object. The final stored procedure maps these staging values into STG_PIM_Product.

WM_Function = CONVERT(nvarchar(100), NULLIF(LTRIM(RTRIM(wm_function)), ''))
SignalArea  = CONVERT(nvarchar(100), NULLIF(LTRIM(RTRIM(signal_area)), ''))

## 8. Validation

## 9. Power BI Integration

The Power BI SQL continues to use the existing order/backlog data and joins to the PIM product master using the item/model key.

LEFT JOIN SPOD_STG.dbo.STG_PIM_Product PIM WITH (NOLOCK)
    ON LTRIM(RTRIM(PIM.ITEM))
     = LTRIM(RTRIM(ITEMS.SEGMENT1))

## 10. Retail Price Logic

CASE
    WHEN HL.COUNTRY = 'GB' THEN PIM.SrpGbp
    WHEN HL.COUNTRY = 'US' THEN PIM.SrpUS
    WHEN HL.COUNTRY IN ('AU','NZ','ZA','UA','AO') THEN PIM.SrpInternationalUsd
    ELSE PIM.SrpEuro
END AS Retail_price

## 11. Final Calculation Formulas

### 11.1 PackagingCartonKg SQL

(
    ISNULL(PIM.PackagingWeightPaperOnly, 0)
    + ISNULL(PIM.[Packaging Weight Plastic Only], 0)
    + ISNULL(PIM.PackagingWeightOther, 0)
) AS PackagingCartonKg

### 11.2 PackagingCartonKgTotal SQL

(
    ISNULL(PIM.PackagingWeightPaperOnly, 0)
    + ISNULL(PIM.[Packaging Weight Plastic Only], 0)
    + ISNULL(PIM.PackagingWeightOther, 0)
) * ISNULL(ORDERED_QTY, 0) AS PackagingCartonKgTotal

## 12. Boolean Display Logic

For the requested report fields, source value 1 is displayed as Yes. Other values are preserved.

CASE
    WHEN TRY_CONVERT(INT, PIM.<field>) = 1 THEN 'Yes'
    ELSE CAST(PIM.<field> AS varchar(20))
END AS [<field>]

Fields: EEE, SUP_free_packaging, Amplified, AutomaticGainControlAGC, SignalLevelIndicator, Activities, BatteryIncluded.

## 13. Final Power BI Field Arrangement

1. OU

2. COUNTRY

3. SO

4. CUSTOMER NUMBER

5. CUSTOMER NAME

6. RecordType

7. DistributorYN

8. INVOICE_DATE

9. ITEM

10. Itm Description

11. Product Type

12. QTY

13. Product Weight Net WEEE

14. ProductWeightNetWEEETotal

15. EEE

16. EEE Category (EU)

17. SUP_FREE

18. SUP_free_packaging

19. EEE Category (UK)

20. BatteryIncluded

21. BatteryQty

22. BatteryWeightKG

23. PackagingWeightPaperOnly

24. Packaging Weight Plastic Only

25. PackagingWeightOther

26. PackagingPlasticKgTotal

27. InnerWeightCartonPerProduct

28. MasterWeightCartonPerProduct

29. Model

30. PaperOnlyTotal

31. Gross Sales

32. Delivery Terms

33. Tariff Code

34. LineNumber

35. Detailed Backlog

36. Factory

37. Itm Hpl

38. Pim

39. PIM Status

40. ProductBrand

41. ProductCategory

42. ProductFamily

43. Retail_price

44. SRP EUR

45. SRP GBP

46. SRP USD

47. TotalInnerPerProduct

48. Activities

49. Amplified

50. AppShortcutKeys

51. AutomaticGainControlAGC

52. DesignStyle

53. PackagingCartonKg

54. PackagingCartonKgTotal

55. WeightManualOnlyKG

56. PIM Product Type

57. Product Line

58. Product Weight Net WEEE Pounds

59. SignalLevelIndicator

60. SRP LATAM

61. SRP US

62. TotalMasterperproduct

63. SignalArea

64. WM_Function

65. MaxMountingHeightMM

66. MaxMountingWidthMM

67. NumberOfDevices

68. Oracle Demand Category

69. Oracle Item Category Segment 2

70. Oracle Item Category Segment 3

71. Oracle Sales Channel

## 14. Naming Convention

Calculated fields use descriptive names. A Total suffix identifies the order-level calculation where the per-product value is multiplied by ORDERED_QTY.

## 15. GitHub Repository

UEI-U-TOMO-PIM-Integration/
├── README.md
├── docs/
│   └── UEI_U-TOMO_PIM_Complete_Technical_Documentation.md
├── python/
│   └── utomopim_pipeline.py
├── sql/
│   ├── 01_create_SRC_PIM_JSON.sql
│   ├── 02_create_SRC_PIM_PRODUCT_JSON.sql
│   ├── 03_alter_STG_PIM_PRODUCT_JSON.sql
│   ├── 04_populate_STG_PIM_PRODUCT_JSON.sql
│   ├── 05_sp_STG_PIM_Product.sql
│   ├── 06_validation_queries.sql
│   └── 07_powerbi_pim_report.sql
├── config/
│   └── README.md
└── deployment/
    └── deployment_steps.md

## 16. GitHub Setup Steps

1. Create a private repository named UEI-U-TOMO-PIM-Integration on GitHub.

2. Clone it: cd F:\PRD && git clone https://github.com/satyaamohanty/UEI-U-TOMO-PIM-Integration.git

3. Create folders: mkdir python, mkdir sql, mkdir docs, mkdir config, mkdir deployment.

4. Copy F:\PRD\PIM\utomopim_pipeline.py into python\.

5. Save the final DDL, stored procedure, validation SQL and final Power BI SQL under sql\.

6. Save the technical documentation under docs\.

7. Review every file before commit.

8. Run git status.

9. Commit with: git add .  then  git commit -m "Initial U-TOMO PIM integration implementation"

10. Push with: git push -u origin main.

## 17. Recommended .gitignore

__pycache__/
*.pyc
.env
*.env
*.log
*.bak
*.tmp
secrets/
credentials/
.vscode/
.idea/

Do not commit production API credentials, database passwords, OAuth secrets, customer/order data, or the full production JSON feed.

## 18. Deployment Order

Create/verify SRC_PIM_JSON.

Create/verify SRC_PIM_PRODUCT_JSON.

Alter STG_PIM_PRODUCT_JSON for required U-TOMO fields.

Deploy staging transformation SQL.

Deploy dbo.sp_STG_PIM_Product.

Run the Python pipeline in the controlled execution environment.

Validate record counts and duplicate PIM_ID values.

Validate SignalArea and WM_Function.

Validate PIM_PRODUCT.

Run/validate the Power BI SQL.

Refresh Power BI and verify calculations and field order.

## 19. Validation Queries

SELECT COUNT(*) FROM dbo.SRC_PIM_PRODUCT_JSON;
SELECT COUNT(*) FROM dbo.STG_PIM_PRODUCT_JSON;
SELECT COUNT(DISTINCT PIM_ID) FROM dbo.STG_PIM_PRODUCT_JSON;

SELECT TOP 20 ITEM, SignalArea, WM_Function
FROM dbo.STG_PIM_Product
WHERE SignalArea IS NOT NULL OR WM_Function IS NOT NULL;

## 20. Troubleshooting

## 21. Current Handover Status

Completed: U-TOMO API ingestion, raw API storage, one-product JSON storage, JSON-to-relational staging, selected nested-object flattening, SignalArea, WM_Function, final stored-procedure mapping, product-master update, Power BI integration, formulas, boolean display logic and requested field arrangement.

Latest successful validation: 4,028 current API products, 4 historical products retained, 4,032 records in the product-level raw/staging/product validation layers, and zero source/staging duplicate PIM_ID values.

## 22. Final Checklist

☐ API connectivity

☐ Raw JSON retention

☐ Product-level JSON

☐ Relational staging

☐ Nested object mappings

☐ SignalArea

☐ WM_Function

☐ Final product-master mapping

☐ Power BI join

☐ Retail price logic

☐ Packaging/carton formulas

☐ 1 → Yes normalization

☐ Final report field order

☐ Production validation

☐ GitHub structure

☐ Secret protection

End of Technical Handover Document
