--------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------
-- SalesForce data load
-- Edgar van der Honing
--------------------------------------------------------------------------------------------

-- 2022-11-23 -- Magrawal - changing the source to oracl
-- 2023-02-05 --magrawal -- emea oracle projectlive		
-- 2023 -10-06 -- magrawal - - added oracle CCN
-- 2026-10-12 -- SMohanty - discount lookup over all countries of the customer (see section 1)
-- 2026-10-16 -- SMohanty - items: one row per CCN + Item + HPL when Oracle sends duplicates (see section 3)

--------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------

ALTER PROCEDURE [dbo].[sp_SF_OracleStg] AS

BEGIN

--------------------------------------------------------------------------------------------
-- 1. Customers
--------------------------------------------------------------------------------------------
IF OBJECT_ID('dbo.STG_SF_Customer', 'U') IS NOT NULL
	DROP TABLE [SPOD_STG].dbo.STG_SF_Customer;

SELECT DISTINCT

	l.USER_ALPHA3                                                  AS SF_id
	,l.NAME                                                        AS CustomerName
	,l.CUSTOMER                                                    AS Customer
	--,l.CUS_LOC                                                     AS Cus_Loc
	--,ou.GLOVIA_COMPANY_NUM                                          AS CCN

	,l.CCN                                                         AS CCN

	,l.COUNTRY                                                     AS Country
	,l.ACCOUNT_TYPE                                                 AS AccountType
	,COALESCE(disc.Disc_P, 0)                                      AS Discount
	,L.Currency                            AS Currency

INTO	SPOD_STG..STG_SF_Customer

FROM --	select * from	
( select *
		,ROW_NUMBER() OVER (PARTITION BY l.USER_ALPHA3,CUSTOMER,ccn ORDER BY Country  ) AS rn
		FROM  DWH_STG..[SRC_EBS_XXUEI_ORACLE_SF_CUSTOMER_DWH] l -- SPOD_STG..STG_SF_Customer g
		) l

		OUTER APPLY (
        SELECT TOP 1
        Disc_P FROM spod_saf..F_CUSTOMER_DISCOUNT fcd
        WHERE 1=1 --fcd.CCN = s.CCN
      --  AND fcd.Customer =l.GLOVIA_CUSTOMER   /* Need to map to oracle cusomter when discount table has oracle customer */
         AND fcd.Customer =l.CUSTOMER
		-- 2026-10-12 SMohanty: a customer with locations in several countries got 0 when
		-- the country picked above (first alphabetically, e.g. CI) had no discount row.
		-- Now: any country where this customer has locations, the same country first.
		AND fcd.Country IN (SELECT x.COUNTRY FROM DWH_STG..[SRC_EBS_XXUEI_ORACLE_SF_CUSTOMER_DWH] x
		                    WHERE x.CUSTOMER = l.CUSTOMER AND x.USER_ALPHA3 = l.USER_ALPHA3)
        AND COALESCE(fcd.Enddate, '21000101') >= CONVERT(date, GETDATE())
        ORDER BY CASE WHEN fcd.Country = l.COUNTRY THEN 0 ELSE 1 END, fcd.StartDate DESC
        ) disc
		--	LEFT JOIN DWH_STG..SRC_EBS_XXUEI_ORACLE_GLOVIA_COM_DWH ou ON
		--	ou.ORACLE_COMPANY_NUM =l.ccn

	WHERE 1=1 and rn =1
	 AND l.USER_ALPHA3 <> ''
	 AND LEN(l.USER_ALPHA3 ) <=18
--	 AND  l.USER_ALPHA3 = '001D000000yUaRSIA0'
 --	AND l.DELETED <> 'Y'
	--No duplicate SF_ID's
	/*AND l.USER_ALPHA3 NOT IN (
		SELECT			l.USER_ALPHA3 ,l.Customer,l.Country 
		FROM			DWH_STG..[SRC_EBS_XXUEI_ORACLE_SF_CUSTOMER_DWH] l
		GROUP BY			l.USER_ALPHA3 ,l.Customer,l.Country 
		HAVING COUNT(*) > 1
		) 
*/
ORDER BY
	l.CUSTOMER;

--UPDATE STG_SF_Customer SET CustomerName = 'EURONICS DECENTRAL' WHERE Customer = '10152' AND Cus_Loc = 'DD001';

--CREATE UNIQUE INDEX idx_SF_Customer ON SPOD_STG..STG_SF_Customer(CCN, Customer,  Country);
--CREATE UNIQUE INDEX idx_SF_Customer ON STG_SF_Customer(Sf_Id)
--------------------------------------------------------------------------------------------
-- 2. SBR Locations
--------------------------------------------------------------------------------------------
IF OBJECT_ID('dbo.STG_SF_CustomerSbr', 'U') IS NOT NULL
	DROP TABLE SPOD_STG.dbo.STG_SF_CustomerSbr;

SELECT DISTINCT
	l.CUSTOMER                                                       AS Customer
	,l.Cus_Loc                                                   AS Cus_Loc
	,l.COUNTRY                                                       AS Country
	,l.NAME                                                          AS Name

INTO	SPOD_STG..STG_SF_CustomerSbr
							 
	--select *
FROM
	DWH_STG..SRC_EBS_XXUEI_ORACLE_SF_SBR_CUST_DWH l
	--LEFT JOIN DWH_STG..SRC_EBS_XXUEI_ORACLE_GLOVIA_COM_DWH ou ON
		--	ou.OU_NAME =l.ccn
WHERE 1=1
	--(ou.GLOVIA_COMPANY_NUM BETWEEN 120 AND 126 OR ou.GLOVIA_COMPANY_NUM = 310)

CREATE UNIQUE INDEX idx_SF_CustomerSbr ON STG_SF_CustomerSbr(Customer, Cus_Loc)
--------------------------------------------------------------------------------------------
-- 3. Items -- changed the Glovia sourse to ORacle view
--------------------------------------------------------------------------------------------
IF OBJECT_ID('SPOD_STG.dbo.STG_SF_Item', 'U') IS NOT NULL
	DROP TABLE SPOD_STG.dbo.STG_SF_Item;

	-- select * from stg_sf_item where ccn =120 and item ='R112140A08-00001' -- duplicate key found 
	-- select * from stg_sf_item where item ='SV9015-010-1441' --SV9420-321-1441
	-- select * from DWH_STG..[SRC_EBS_XXUEI_ORACLE_SF_ITEM_DWH] where item ='SV9015-010-1441'
SELECT 
	ROW_NUMBER() OVER (ORDER BY i.CCN, i.ITEM)				         AS Id
	,CONVERT(nvarchar(100), i.CCN + '_' + i.ITEM)		             AS ItemKey
	,i.CCN											                 AS CCN
	,i.ITEM                                                          AS Item
	,isnull(i.Model ,'Model')                                                         AS Model
	,i.Brand					                                     AS Brand
	,i.Category												         AS Category
	,i.description                                                   AS Description
	,i.COMMODITY                                                     AS Commodity
	,i.HPL                                                           AS Hpl
	,i.Abc										                     AS Abc
	,pr.Project                                                      AS Project
	,pr.SubProject                                                   AS SubProject
	/*, (isnull(i.CostPrice,0)  + isnull(i.FreightIn,0) + isnull(i.Duty,0) + isnull(i.LocalPacking,0))           AS CostPrice */ -- magrawal Removed it as 
	, (isnull(i.CostPrice,0))           AS CostPrice										 
	,i.otherCosts													 AS OtherCosts
	,i.CURRENCY                                                      AS Currency

	,p.SrpEuro
	,p.SrpGbp
	,p.SrpInternationalUsd
	,p.SrpLatam
    ,p.SrpUS

	,cogs.TransferPrice
	,cogs.StdCogs
	,cogs.CgMarginAmount
	,cogs.CgMarginRate

	,i.Chipnumber
	,i.WIP
	,i.ConsignedParts
	,i.FreightIn
	,i.Duty
	,i.LocalPacking LocalPackaging

INTO	STG_SF_Item

FROM
	( select  ou.GLOVIA_COMPANY_NUM gccn,g.*
			-- 2026-10-16 SMohanty: Oracle can send the same CCN + Item + HPL twice (e.g. only the
			-- description punctuation differs); keep one row so idx_SF_Item does not fail the job.
			,ROW_NUMBER() OVER (PARTITION BY g.CCN, g.ITEM, g.HPL ORDER BY g.DESCRIPTION DESC) AS rn_dup
		from
		DWH_STG..[SRC_EBS_XXUEI_ORACLE_SF_ITEM_DWH] g
		LEFT JOIN DWH_STG..SRC_EBS_XXUEI_ORACLE_GLOVIA_COM_DWH ou ON
			ou.ORACLE_COMPANY_NUM =g.ccn
			where len(isnull(g.model,0))  <= 15
		  	--and item ='SV9440-224-2161'
	) i


	LEFT JOIN (SELECT DISTINCT Item, TransferPrice, StdCogs, CgMarginAmount, CgMarginRate FROM SPOD_STG..STG_SF_SbrCogs) cogs ON
		cogs.item = i.ITEM

	--2020-12-16 EvdH Max because of change #1446 multiple projects/subprojects per item possible
	LEFT JOIN (SELECT Itm_Number, MAX(Project) AS PRoject, MAX(Subproject) AS Subproject FROM SPOD_SAF..F_SBR_Projects_Structure GROUP BY Itm_Number) pr ON
		PR.Itm_Number = i.ITEM

	OUTER APPLY (
		SELECT TOP 1
			pim.Model
			,NULLIF(pim.SrpEuro,0)                AS SrpEuro
			,NULLIF(pim.SrpGbp,0)                 AS SrpGbp
			,NULLIF(pim.SrpInternationalUsd,0)    AS SrpInternationalUsd
			,NULLIF(pim.SrpLatam,0)               AS SrpLatam
            ,NULLIF(pim.SrpUS,0)                 AS SrpUS
			,CCN
		FROM
			SPOD_STG..[STG_PIM_Product] pim

		WHERE
			pim.Model = i.Model
			--AND pim.Model = pim.Item
			--AND pim.Model = 'SV9440'
			AND i.gccn = '120'
			AND (
				SrpEuro > 0
				OR SrpGbp > 0
				OR SrpInternationalUsd > 0
				OR SrpLatam > 0
                OR SrpUS > 0
				)
		ORDER BY
			cast(Pim.IntroductionDate as date) DESC
		) p

WHERE
	(i.gCCN BETWEEN 120 AND 126 OR i.gCcn = 310)
	AND i.rn_dup = 1

ORDER BY
	i.CCN
	,i.ITEM

-- CCN 121 t/m 129 in € --> als CCN 120
-- remove the update script to keep different cost price for different company as same as oracle

		-- select * from  DWH_STG..SRC_EBS_XXUEI_ORACLE_GLOVIA_COM_DWH ou
CREATE UNIQUE INDEX idx_SF_Item ON STG_SF_Item(CCN, Item, HPL)
--------------------------------------------------------------------------------------------
-- 4. Price per customer/item
--------------------------------------------------------------------------------------------
IF OBJECT_ID('dbo.STG_SF_CustomerPrice', 'U') IS NOT NULL
	DROP TABLE SPOD_STG.dbo.STG_SF_CustomerPrice;

SELECT DISTINCT
	--CCN
	--CONVERT(nvarchar(100), customer + '_' + country + '_' + item + '_' + ICUS_PRC_CURRENCY) AS CustomerpriceKey
	--SF_id
	CUSTOMER_NUMBER                                                         AS Customer
	,ITEM                                                            AS Item
	,MODELEMEA                                                        AS Model

	--EvdH 2019-06-07 Telekabel --> Glovia buy loc CZ, Salesforce AT
	--,COUNTRY                                                         AS Country
	,  Country                                                     AS Country
	,Currency                                               AS Currency
	,Price                                                             AS Price
	,BucketPrice                                                             AS BucketPrice
	,DesiredPrice											AS DesiredPrice
	,BudgetPrice									AS BudgetPrice

INTO
SPOD_STG..STG_SF_CustomerPrice

FROM (
	SELECT
		loc.*
		,ROW_NUMBER() OVER (PARTITION BY loc.Customer_number, loc.Item, loc.Country,Currency ORDER BY pricelist  ) AS rn
	
	 FROM
		DWH_STG..[SRC_EBS_XXUEI_SF_CUST_PRICE_DWH] loc

	WHERE 1=1
		--prc.CCN = 120
		--and Customer_number ='114963'
		AND loc.CUSTOMER_NUMBER IN (SELECT Customer FROM STG_SF_Customer)
	) x

WHERE 1 =1 
	and rn = 1



CREATE UNIQUE INDEX idx_SF_CustomerPrice ON STG_SF_CustomerPrice(Customer, Country, Item, Currency)
--------------------------------------------------------------------------------------------
-- 5. B-Rates
--------------------------------------------------------------------------------------------
IF OBJECT_ID('dbo.STG_SF_Brate', 'U') IS NOT NULL
	DROP TABLE SPOD_STG.dbo.STG_SF_Brate;

SELECT
	--ROW_NUMBER() OVER (ORDER BY r.CCN)                               AS Id
	--,CONVERT(nvarchar(100), r.CCN + '_' + CONVERT(nvarchar(10), r.CURR_EFF_BEG_DATE, 112) + '_' + r.CURRENCY) AS BrateKey
	r.CCN                                                           AS CCN
	,CONVERT(date, r.RateDate)                              AS RateDate
	,r.BaseCurrency                                                      AS BaseCurrency
	,r.ToCurrency                                                      AS ToCurrency
	,r.ConvRate                                                     AS ConvRate

INTO
	SPOD_STG..STG_SF_Brate

FROM

--	select * from 
DWH_STG..SRC_EBS_XXUEI_ORACLE_SF_EXRATE_DWH r
--where CCN =120 and RATEDATE='2017-02-28'
WHERE
	1=1
	--AND r.ToCurrency = 'USD'
	--AND RATEDATE <>'2017-02-28'   ( duplicate value available )
ORDER BY
	r.CCN

CREATE UNIQUE INDEX idx_SF_Brate ON SPOD_STG..STG_SF_Brate(CCN, RateDate, BaseCurrency)

--------------------------------------------------------------------------------------------
-- 6. Discount exceptions -- EvdH 2019-05-22
--------------------------------------------------------------------------------------------
IF OBJECT_ID('dbo.STG_SF_Discount', 'U') IS NOT NULL
	DROP TABLE dbo.STG_SF_Discount;

SELECT DISTINCT

	CustomerName + ' ' + Country + ' ' + (COALESCE(NULLIF(Brand, 'ALL') + ' ', '')) + (COALESCE(NULLIF(Category, 'ALL') + ' ', '')) + CONVERT(nvarchar(10), discount*100) + '%' AS DiscountKey
	,Country
	,Customer
	,UPPER(Category)    AS Category
	,UPPER(Brand)       AS Brand
	,Discount*100       AS Discount

INTO
	STG_SF_Discount

FROM
	SPOD_SAF..F_DISCOUNT_EXCEPTIONS

WHERE
	Year = YEAR(GETDATE())
	--Just to be sure
	AND Discount BETWEEN 0 AND 1

ORDER BY
	1

--ALTER TABLE STG_SF_Customer ALTER COLUMN SF_id nvarchar(100) NOT NULL;
--ALTER TABLE STG_SF_Brate ALTER COLUMN BrateKey nvarchar(100) NOT NULL;
--ALTER TABLE STG_SF_Item ALTER COLUMN ItemKey nvarchar(100) NOT NULL;
--ALTER TABLE STG_SF_Customerprice ALTER COLUMN CustomerpriceKey nvarchar(100) NOT NULL;

--ALTER TABLE STG_SF_Customer ADD PRIMARY KEY (SF_id);
--ALTER TABLE STG_SF_Brate ADD PRIMARY KEY (BrateKey);
--ALTER TABLE STG_SF_Item ADD PRIMARY KEY (ItemKey);
--ALTER TABLE STG_SF_Customerprice ADD PRIMARY KEY (CustomerpriceKey);

--SELECT * FROM STG_SF_Customer

--SELECT * FROM STG_SF_Brate
--SELECT * FROM STG_SF_Item
--SELECT * FROM STG_SF_CustomerPrice where customer = 10001

END




