USE AdventureWorks2025;
GO

-- ============================================================================
-- 1. Existing AdventureWorks Functions
-- ============================================================================

-- 1 & 2. Scalar functions without parameters
SELECT 
    dbo.ufnGetAccountingStartDate() AS AccountingStartDate,
    dbo.ufnGetAccountingEndDate() AS AccountingEndDate;

-- 3. Scalar function with parameter (@ProductID)
SELECT dbo.ufnGetStock(1) AS AvailableStock;

-- 4. Table-valued function with parameter (@PersonID)
SELECT * FROM dbo.ufnGetContactInformation(1);
GO

-- ============================================================================
-- 2. Task 1A: Table-Valued Function (Employees by Job Title)
-- ============================================================================

CREATE OR ALTER FUNCTION dbo.fn_GetEmployeesByJobTitle
(
    @JobTitle NVARCHAR(50)
)
RETURNS TABLE
AS
RETURN
(
    SELECT 
        e.JobTitle,
        p.FirstName,
        p.LastName,
        e.VacationHours
    FROM HumanResources.Employee AS e
    INNER JOIN Person.Person AS p
        ON e.BusinessEntityID = p.BusinessEntityID
    WHERE e.JobTitle = @JobTitle
);
GO

-- Test 1: Design Engineer
SELECT * FROM dbo.fn_GetEmployeesByJobTitle(N'Design Engineer');

-- Test 2: Production Technician - WC60
SELECT * FROM dbo.fn_GetEmployeesByJobTitle(N'Production Technician - WC60');
GO

-- ============================================================================
-- 2. Task 1B: Scalar-Valued Function (Average Historical Rate)
-- ============================================================================

CREATE OR ALTER FUNCTION dbo.fn_GetAvgHistoricalRate
(
    @BusinessEntityID INT
)
RETURNS MONEY
AS
BEGIN
    DECLARE @AvgRate MONEY;

    SELECT @AvgRate = AVG(Rate)
    FROM HumanResources.EmployeePayHistory
    WHERE BusinessEntityID = @BusinessEntityID;

    RETURN @AvgRate;
END;
GO

-- Testing Task 1B
SELECT 
    dbo.fn_GetAvgHistoricalRate(4) AS AvgRate_Emp4,
    dbo.fn_GetAvgHistoricalRate(16) AS AvgRate_Emp16,
    dbo.fn_GetAvgHistoricalRate(999999) AS AvgRate_NonExistent;
GO

-- ============================================================================
-- 3. Task 2: Lithuanian Mobile Phone Formatting Function
-- ============================================================================

CREATE OR ALTER FUNCTION dbo.fn_FormatPhoneNumber
(
    @input NVARCHAR(100)
)
RETURNS NVARCHAR(20)
AS
BEGIN
    IF @input IS NULL OR LTRIM(RTRIM(@input)) = N''
        RETURN N'Not mobile';

    -- Standardize semicolons to commas and append a trailing comma for parsing
    DECLARE @work NVARCHAR(105) = REPLACE(@input, N';', N',') + N',';
    DECLARE @pos INT;
    DECLARE @token NVARCHAR(100);
    DECLARE @normalized NVARCHAR(20);

    WHILE CHARINDEX(N',', @work) > 0
    BEGIN
        SET @pos = CHARINDEX(N',', @work);
        SET @token = LTRIM(RTRIM(SUBSTRING(@work, 1, @pos - 1)));
        SET @work = SUBSTRING(@work, @pos + 1, 105);

        SET @normalized = CASE
            -- +3706XXXXXXX (12 characters)
            WHEN LEN(@token) = 12 AND @token LIKE N'+3706[0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                THEN @token
            -- 3706XXXXXXX (11 characters)
            WHEN LEN(@token) = 11 AND @token LIKE N'3706[0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                THEN N'+' + @token
            -- 86XXXXXXX (9 characters)
            WHEN LEN(@token) = 9 AND @token LIKE N'86[0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                THEN N'+3706' + SUBSTRING(@token, 3, 7)
            -- 06XXXXXXX (9 characters)
            WHEN LEN(@token) = 9 AND @token LIKE N'06[0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                THEN N'+3706' + SUBSTRING(@token, 3, 7)
            ELSE NULL
        END;

        -- Return immediately upon finding the first valid mobile number
        IF @normalized IS NOT NULL
            RETURN @normalized;
    END

    RETURN N'Not mobile';
END;
GO

-- Testing Task 2
SELECT 
    TestInput,
    dbo.fn_FormatPhoneNumber(TestInput) AS FormattedResult
FROM (VALUES
    (N'37068743745'),                          -- Expected: +37068743745
    (N'+37060017589'),                         -- Expected: +37060017589
    (N'+457525760787'),                        -- Expected: Not mobile (foreign)
    (N'37055213677'),                          -- Expected: Not mobile (landline)
    (N'+3704156547,065247711'),                -- Expected: +37065247711 (2nd item valid)
    (N'865812345'),                            -- Expected: +37065812345
    (N'5514'),                                 -- Expected: Not mobile (too short)
    (N'37055213677; 861122334; 069988776'),    -- Expected: +37061122334 (first valid in order)
    (N'12345, +447911123456; 37052111111')     -- Expected: Not mobile (all invalid)
) AS Tests(TestInput);
GO

-- ============================================================================
-- 4. Task 3: Historical Currency Exchange Rates
-- ============================================================================

-- Create and Populate the CurrencyRates Table
DROP TABLE IF EXISTS dbo.CurrencyRates;
GO

CREATE TABLE dbo.CurrencyRates
(
    ID INT PRIMARY KEY,
    Currency NVARCHAR(10) NOT NULL,
    RateDate DATE NOT NULL,
    Rate DECIMAL(10, 4) NOT NULL
);
GO

INSERT INTO dbo.CurrencyRates (ID, Currency, RateDate, Rate) VALUES
(1, N'USD', '2025-12-28', 1.0850),
(2, N'USD', '2026-01-05', 1.0910),
(3, N'USD', '2026-01-05', 1.0925), -- Same date as ID 2; ID 3 should win
(4, N'USD', '2026-01-12', 1.1000), -- Future rate relative to both test dates
(5, N'EUR', '2025-12-30', 1.0000), -- Carried forward to 2026-01-01
(6, N'EUR', '2026-01-06', 1.0200), -- Carried forward to 2026-01-08
(7, N'GBP', '2026-01-04', 0.8550), -- Excluded on 2026-01-01; carried forward to 2026-01-08
(8, N'JPY', '2026-01-01', 157.2000);
GO

SELECT * FROM dbo.CurrencyRates;
GO

-- Version A: Inline Table-Valued Function with a CTE (WITH)
CREATE OR ALTER FUNCTION dbo.fn_GetHistoricalCurrencyRates
(
    @TargetDate DATE
)
RETURNS TABLE
AS
RETURN
(
    WITH RankedRates AS
    (
        SELECT 
            Currency,
            RateDate,
            Rate,
            ROW_NUMBER() OVER (
                PARTITION BY Currency 
                ORDER BY RateDate DESC, ID DESC
            ) AS rn
        FROM dbo.CurrencyRates
        WHERE RateDate <= @TargetDate
    )
    SELECT 
        Currency,
        RateDate,
        Rate
    FROM RankedRates
    WHERE rn = 1
);
GO

-- Version B: Inline Table-Valued Function without a CTE (Derived Table)
CREATE OR ALTER FUNCTION dbo.fn_GetHistoricalCurrencyRates_NoCTE
(
    @TargetDate DATE
)
RETURNS TABLE
AS
RETURN
(
    SELECT 
        Currency,
        RateDate,
        Rate
    FROM
    (
        SELECT 
            Currency,
            RateDate,
            Rate,
            ROW_NUMBER() OVER (
                PARTITION BY Currency 
                ORDER BY RateDate DESC, ID DESC
            ) AS rn
        FROM dbo.CurrencyRates
        WHERE RateDate <= @TargetDate
    ) AS RankedRates
    WHERE rn = 1
);
GO

-- Test Results of Both Versions
-- Version A (With CTE)
SELECT * FROM dbo.fn_GetHistoricalCurrencyRates('2026-01-08');
SELECT * FROM dbo.fn_GetHistoricalCurrencyRates('2026-01-01');

-- Version B (Without CTE / Derived Table)
SELECT * FROM dbo.fn_GetHistoricalCurrencyRates_NoCTE('2026-01-08');
SELECT * FROM dbo.fn_GetHistoricalCurrencyRates_NoCTE('2026-01-01');
GO