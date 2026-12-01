USE [SPOD_STG]
GO

CREATE OR ALTER PROCEDURE [dbo].[sp_STG_PIM_Product]
AS
BEGIN

    SET NOCOUNT ON;

    ----------------------------------------------------------------------
    -- Recreate compatibility table
    ----------------------------------------------------------------------

    IF OBJECT_ID('dbo.STG_PIM_Product', 'U') IS NOT NULL
        DROP TABLE dbo.STG_PIM_Product;


    ----------------------------------------------------------------------
    -- Latest version of each PIM product
    ----------------------------------------------------------------------

    ;WITH PIM AS
    (
        SELECT
            S.*,

            ROW_NUMBER() OVER
            (
                PARTITION BY S.VERSION_NUMBER
                ORDER BY
                    S.UPDATED_DATE DESC,
                    S.PIM_ID DESC
            ) AS rn

        FROM dbo.STG_PIM_PRODUCT_JSON S

        WHERE
            NULLIF(
                LTRIM(RTRIM(S.VERSION_NUMBER)),
                ''
            ) IS NOT NULL
    )


    SELECT

        ------------------------------------------------------------------
        -- EXISTING PIM / LEGACY FIELDS
        ------------------------------------------------------------------

        CONVERT(
            nvarchar(50),
            NULLIF(
                LTRIM(RTRIM(VERSION_NUMBER)),
                ''
            )
        ) AS Item,

        CONVERT(
            nvarchar(50),
            NULLIF(
                LTRIM(RTRIM(MODEL_NAME)),
                ''
            )
        ) AS Model,

        CAST(NULL AS nvarchar(50))
            AS IntroductionDate,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(PRODUCT_STATUS)),
                ''
            )
        ) AS Status,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(PRODUCT_BRAND_LABEL)),
                ''
            )
        ) AS ProductBrand,

        CAST(NULL AS nvarchar(100))
            AS ProductType,

        CAST(NULL AS nvarchar(100))
            AS ProductCategory,

        CAST(NULL AS nvarchar(100))
            AS ProductFamily,

        CAST(NULL AS nvarchar(200))
            AS CustomerName,

        CAST(NULL AS nvarchar(200))
            AS GloviaCompanies,

        CAST(NULL AS nvarchar(500))
            AS GloviaDescription,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(FACTORY_LABEL)),
                ''
            )
        ) AS Factory,


        ------------------------------------------------------------------
        -- SRP
        ------------------------------------------------------------------

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(price_srp_euro)),
                ''
            )
        ) AS SrpEuro,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(price_srp_gbp)),
                ''
            )
        ) AS SrpGbp,

        /*
        International USD and LATAM are not currently available
        as confirmed fields in the new U-TOMO staging feed.

        Therefore use the historical PIM table as fallback.
        */

        TRY_CONVERT(
            float,
            SRP_OLD.SrpInternationalUsd
        ) AS SrpInternationalUsd,

        TRY_CONVERT(
            float,
            SRP_OLD.SrpLatam
        ) AS SrpLatam,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(srp_united_states)),
                ''
            )
        ) AS SrpUS,


        ------------------------------------------------------------------
        -- BASIC PRODUCT MEASUREMENTS
        ------------------------------------------------------------------

        CAST(NULL AS float)
            AS MOQ,

        CAST(NULL AS float)
            AS ProductLength,

        CAST(NULL AS float)
            AS ProductWidth,

        CAST(NULL AS float)
            AS ProductHeight,


        ------------------------------------------------------------------
        -- PRODUCT WEIGHT
        ------------------------------------------------------------------

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(
                    product_weight_net_excl_manual_batteries
                )),
                ''
            )
        ) AS ProductWeightNetWEEE,


        ------------------------------------------------------------------
        -- PRODUCT WEIGHT IN POUNDS
        ------------------------------------------------------------------

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(
                    product_weight_net_excl_manual_batteries
                )),
                ''
            )
        ) * 2.2046226218
            AS ProductWeightNetWEEEPounds,


        ------------------------------------------------------------------
        -- PACKAGING
        ------------------------------------------------------------------

        CAST(NULL AS nvarchar(100))
            AS PackagingEAN,

        CAST(NULL AS float)
            AS PackedProductsWeightGross,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(
                    primary_packaging_components_total_weight_paper
                )),
                ''
            )
        ) AS PackagingWeightPaperOnly,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(
                    primary_packaging_components_total_weight_plastic
                )),
                ''
            )
        ) AS PackagingWeightPlasticOnly,

        CAST(NULL AS float)
            AS PackagingWeightOther,

        CAST(NULL AS float)
            AS WeightFinal,


        ------------------------------------------------------------------
        -- INNER CARTON
        ------------------------------------------------------------------

        CAST(NULL AS float)
            AS InnerWeightNett,

        CAST(NULL AS float)
            AS InnerWeightGross,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(innercartonproduct)),
                ''
            )
        ) AS InnerWeightCarton,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(innercartonproduct)),
                ''
            )
        ) AS InnerWeightCartonPerProduct,


        ------------------------------------------------------------------
        -- PRODUCT LINE
        ------------------------------------------------------------------

        CONVERT(
            nvarchar(150),
            NULLIF(
                LTRIM(RTRIM(PRODUCT_LINE_LABEL)),
                ''
            )
        ) AS ProductLine,


        ------------------------------------------------------------------
        -- ORACLE CLASSIFICATIONS
        ------------------------------------------------------------------

        CONVERT(
            nvarchar(150),
            NULLIF(
                LTRIM(RTRIM(
                    ORACLE_SALES_CHANNEL_CATEG_SET_LABEL
                )),
                ''
            )
        ) AS OracleSalesChannel,

        CONVERT(
            nvarchar(150),
            NULLIF(
                LTRIM(RTRIM(
                    ORACLE_DEMAND_CATEGORY_1_LABEL
                )),
                ''
            )
        ) AS OracleDemandCategory,

        CONVERT(
            nvarchar(150),
            NULLIF(
                LTRIM(RTRIM(
                    ORACLE_ITEM_CATEGORY_SET_2_LABEL
                )),
                ''
            )
        ) AS OracleItemCategorySegment2,

        CONVERT(
            nvarchar(150),
            NULLIF(
                LTRIM(RTRIM(
                    ORACLE_ITEM_CATEGORY_SET_3_LABEL
                )),
                ''
            )
        ) AS OracleItemCategorySegment3,


        ------------------------------------------------------------------
        -- PRODUCT CHARACTERISTICS
        ------------------------------------------------------------------

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(antenna_amplified)),
                ''
            )
        ) AS Amplified,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(automatic_gain_control_agc)),
                ''
            )
        ) AS AutomaticGainControlAGC,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(DESIGN_STYLE_LABEL)),
                ''
            )
        ) AS DesignStyle,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(signal_level_indicator)),
                ''
            )
        ) AS SignalLevelIndicator,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(activities)),
                ''
            )
        ) AS Activities,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(ofa_app_shortcut_keys)),
                ''
            )
        ) AS AppShortcutKeys,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(number_of_devices)),
                ''
            )
        ) AS NumberOfDevices,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(max_mounting_h_mm)),
                ''
            )
        ) AS MaxMountingHeightMM,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(max_mounting_w_mm)),
                ''
            )
        ) AS MaxMountingWidthMM,


        ------------------------------------------------------------------
        -- FIELDS NOT CURRENTLY AVAILABLE IN U-TOMO JSON STAGING
        ------------------------------------------------------------------

        CAST(NULL AS nvarchar(100))
            AS WM_Function,

        CAST(NULL AS nvarchar(100))
            AS SignalArea,


        ------------------------------------------------------------------
        -- BATTERY
        ------------------------------------------------------------------

        TRY_CONVERT(
            bit,
            CASE
                WHEN LOWER(
                    LTRIM(RTRIM(battery_included))
                ) IN ('1', 'true', 'yes', 'y')
                    THEN '1'

                WHEN LOWER(
                    LTRIM(RTRIM(battery_included))
                ) IN ('0', 'false', 'no', 'n')
                    THEN '0'

                ELSE NULL
            END
        ) AS BatteryIncluded,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(battery_qty)),
                ''
            )
        ) AS BatteryQty,

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(
                    batteries_included_total_weight
                )),
                ''
            )
        ) AS BatteryWeightKG,


        ------------------------------------------------------------------
        -- MANUAL / SUP / EEE
        ------------------------------------------------------------------

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(
                    manuals_included_total_weight
                )),
                ''
            )
        ) AS WeightManualOnlyKG,

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(
                    sup_free_packaging
                )),
                ''
            )
        ) AS SUP_free_packaging,


        ------------------------------------------------------------------
        -- EEE
        --
        -- EEE is separate from:
        --   EEE Category (EU)
        --   EEE Category (UK)
        --
        -- Current U-TOMO staging only contains `eee`.
        ------------------------------------------------------------------

        CONVERT(
            nvarchar(100),
            NULLIF(
                LTRIM(RTRIM(eee)),
                ''
            )
        ) AS WEEE,

        CAST(NULL AS nvarchar(150))
            AS EEE_Category_EU,

        CAST(NULL AS nvarchar(150))
            AS EEE_Category_UK,


        ------------------------------------------------------------------
        -- MASTER CARTON
        ------------------------------------------------------------------

        TRY_CONVERT(
            float,
            NULLIF(
                LTRIM(RTRIM(
                    mastercartonproduct
                )),
                ''
            )
        ) AS MasterWeightCartonPerProduct


    INTO dbo.STG_PIM_Product

    FROM PIM


    ----------------------------------------------------------------------
    -- HISTORICAL SRP FALLBACK
    ----------------------------------------------------------------------

    OUTER APPLY
    (
        SELECT TOP 1
            OLD.SrpInternationalUsd,
            OLD.SrpLatam

        FROM dbo.STG_PIM_Product_20230512 OLD

        WHERE
            LTRIM(RTRIM(OLD.Model))
                = LTRIM(RTRIM(PIM.MODEL_NAME))

            AND
            (
                OLD.SrpInternationalUsd IS NOT NULL
                OR OLD.SrpLatam IS NOT NULL
            )

        ORDER BY
            CASE
                WHEN OLD.SrpInternationalUsd IS NOT NULL
                    THEN 1
                ELSE 2
            END,

            CASE
                WHEN OLD.SrpLatam IS NOT NULL
                    THEN 1
                ELSE 2
            END,

            OLD.Item
    ) SRP_OLD

    WHERE rn = 1;

END
GO