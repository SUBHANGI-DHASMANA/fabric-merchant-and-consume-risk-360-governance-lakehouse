CREATE TABLE dbo.merchant_risk_360 AS SELECT * FROM lh_merchant_risk.dbo.gold_merchant_risk_360
-- 1. DYNAMIC DATA MASKING (DDM) for PII fields
ALTER TABLE dbo.merchant_risk_360
ALTER COLUMN owner_ssn ADD MASKED WITH (FUNCTION = 'partial(0, "XXX-XX-", 4)');

ALTER TABLE dbo.merchant_risk_360
ALTER COLUMN owner_email ADD MASKED WITH (FUNCTION = 'email()');

ALTER TABLE dbo.merchant_risk_360
ALTER COLUMN owner_phone ADD MASKED WITH (FUNCTION = 'partial(3, "-XXX-", 4)');
GO

-- 2. COLUMN-LEVEL SECURITY (CLS) - Create role & restrict financial columns
CREATE ROLE Role_General_Analyst;
GO

GRANT SELECT ON dbo.merchant_risk_360 TO Role_General_Analyst;
GO

DENY SELECT ON dbo.merchant_risk_360 (annual_revenue_est, merchant_ein, credit_risk_band)
TO Role_General_Analyst;
GO

-- 3. ROW-LEVEL SECURITY (RLS) - Restrict analysts to their assigned state
CREATE SCHEMA Security;
GO

CREATE TABLE Security.AnalystTerritoryMap (
    UserEmail VARCHAR(256),
    AssignedState VARCHAR(10)
);
GO

INSERT INTO Security.AnalystTerritoryMap (UserEmail, AssignedState)
VALUES ('fabric-tut@subhangidhasmanaoutlook.onmicrosoft.com', 'PA');
GO

CREATE FUNCTION Security.fn_StatePredicate(@State AS VARCHAR(10))
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN SELECT 1 AS fn_result
FROM Security.AnalystTerritoryMap
WHERE UserEmail = USER_NAME() AND AssignedState = @State;
GO

CREATE SECURITY POLICY Security.MerchantStateFilter
ADD FILTER PREDICATE Security.fn_StatePredicate(state)
ON dbo.merchant_risk_360
WITH (STATE = ON);
GO
