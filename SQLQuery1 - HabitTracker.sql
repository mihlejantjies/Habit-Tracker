Create Database HabitTracker;

-- ---------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------
CREATE TABLE Habits (
    HabitID      INT IDENTITY(1,1) PRIMARY KEY,
    Name         NVARCHAR(80) NOT NULL CONSTRAINT UQ_Habits_Name UNIQUE,
    Category     NVARCHAR(30) NOT NULL,              -- Fitness, Health, Mind ...
    Unit         NVARCHAR(20) NULL,                  -- minutes, km, litres ...
    WeeklyTarget TINYINT      NOT NULL CONSTRAINT DF_Habits_Target DEFAULT 5,   -- active DAYS per week
    IsActive     BIT          NOT NULL CONSTRAINT DF_Habits_Active DEFAULT 1,
    CONSTRAINT CK_Habits_Target CHECK (WeeklyTarget BETWEEN 1 AND 7)
);

CREATE TABLE CheckIns (
    CheckInID   INT IDENTITY(1,1) PRIMARY KEY,
    HabitID     INT NOT NULL CONSTRAINT FK_CheckIns_Habits REFERENCES Habits(HabitID),
    CheckInDate DATE NOT NULL,
    Amount      DECIMAL(8,2) NULL,                   -- minutes, km, litres, reps... (NULL = just ticked)
    Notes       NVARCHAR(200) NULL,
    CONSTRAINT CK_CheckIns_Amount CHECK (Amount IS NULL OR Amount >= 0)
);

-- Almost every query filters by habit and date
CREATE INDEX IX_CheckIns_Habit_Date ON CheckIns (HabitID, CheckInDate);
GO

-- ---------------------------------------------------------------------
-- 2. Sample data (about 10 weeks, relative to today)
-- ---------------------------------------------------------------------
INSERT INTO Habits (Name, Category, Unit, WeeklyTarget) VALUES
 (N'Gym session',  N'Fitness', N'minutes', 3),   -- 1
 (N'Run',          N'Fitness', N'km',      2),   -- 2
 (N'Read',         N'Mind',    N'minutes', 5),   -- 3
 (N'Meditate',     N'Mind',    N'minutes', 5),   -- 4
 (N'Drink water',  N'Health',  N'litres',  7);   -- 5

-- A little calendar table of the last 70 days. wd: 0=Mon ... 6=Sun.
-- wk is a running week number, so "this week - 3" is simply wk - 3.
DECLARE @Today DATE = CAST(GETDATE() AS DATE);

CREATE TABLE #Days (n INT PRIMARY KEY, d DATE, wd INT, wk INT, cw INT);

;WITH Nums AS (
    SELECT 0 AS n
    UNION ALL
    SELECT n + 1 FROM Nums WHERE n < 69
)
INSERT INTO #Days (n, d, wd, wk, cw)
SELECT  n,
        DATEADD(DAY, -n, @Today),
        DATEDIFF(DAY, '19000101', DATEADD(DAY, -n, @Today)) % 7,
        DATEDIFF(DAY, '19000101', DATEADD(DAY, -n, @Today)) / 7,
        DATEDIFF(DAY, '19000101', @Today) / 7
FROM Nums;

-- Gym: Mon/Wed/Fri. Skipped completely 3 weeks ago, and only 2 sessions 5 weeks ago.
INSERT INTO CheckIns (HabitID, CheckInDate, Amount, Notes)
SELECT 1, d, 45 + (n % 4) * 10,
       CASE wd WHEN 0 THEN N'Push day' WHEN 2 THEN N'Pull day' ELSE N'Leg day' END
FROM   #Days
WHERE  wd IN (0, 2, 4)
  AND  wk <> cw - 3
  AND  NOT (wk = cw - 5 AND wd = 4);

-- Run: every 3rd day for the last 60 days
INSERT INTO CheckIns (HabitID, CheckInDate, Amount)
SELECT 2, d, 3.0 + (n % 5) * 0.5
FROM   #Days
WHERE  n % 3 = 0 AND n <= 60;

-- Read: every day except two slips -> current streak = 20 days
INSERT INTO CheckIns (HabitID, CheckInDate, Amount)
SELECT 3, d, 20 + (n % 3) * 10
FROM   #Days
WHERE  n NOT IN (20, 45);

-- Meditate: skips every 5th day, INCLUDING today -> streak still counts (ends yesterday)
INSERT INTO CheckIns (HabitID, CheckInDate, Amount, Notes)
SELECT 4, d, 10, CASE WHEN n % 7 = 1 THEN N'Guided session' END
FROM   #Days
WHERE  n <= 40 AND n % 5 <> 0;

-- Drink water: every day except one slip 33 days ago -> current streak = 33 days
INSERT INTO CheckIns (HabitID, CheckInDate, Amount)
SELECT 5, d, 2.0 + (n % 3) * 0.25
FROM   #Days
WHERE  n <> 33;

-- A second gym session on the same day, to show why we use DISTINCT dates for streaks
INSERT INTO CheckIns (HabitID, CheckInDate, Amount, Notes)
SELECT 1, d, 20, N'Evening stretching'
FROM   #Days WHERE wd = 0 AND n BETWEEN 7 AND 13;

DROP TABLE #Days;
GO

-- ---------------------------------------------------------------------
-- 3. Views
-- ---------------------------------------------------------------------

-- Weekly totals per habit. Only weeks WITH check-ins appear (see query W2 for zero weeks).
CREATE VIEW vw_WeeklyTotals
AS
SELECT  c.HabitID,
        h.Name,
        h.WeeklyTarget,
        DATEADD(DAY, -(DATEDIFF(DAY, '19000101', c.CheckInDate) % 7), c.CheckInDate) AS WeekStart,
        COUNT(*)                         AS CheckIns,
        COUNT(DISTINCT c.CheckInDate)    AS ActiveDays,
        SUM(c.Amount)                    AS TotalAmount
FROM    CheckIns c
JOIN    Habits   h ON h.HabitID = c.HabitID
GROUP BY c.HabitID, h.Name, h.WeeklyTarget,
         DATEADD(DAY, -(DATEDIFF(DAY, '19000101', c.CheckInDate) % 7), c.CheckInDate);
GO

-- Daily streaks = runs of consecutive dates (the "gaps and islands" trick).
-- Number the dates 1,2,3...; subtracting that number from the date gives the SAME
-- value for every date in an unbroken run. Group by that value = one row per streak.
CREATE VIEW vw_DailyStreaks
AS
WITH Dates AS (
    SELECT DISTINCT HabitID, CheckInDate FROM CheckIns       -- DISTINCT: two check-ins in a day = one day
),
Numbered AS (
    SELECT HabitID, CheckInDate,
           DATEADD(DAY, -ROW_NUMBER() OVER (PARTITION BY HabitID ORDER BY CheckInDate), CheckInDate) AS Grp
    FROM   Dates
)
SELECT  HabitID,
        MIN(CheckInDate) AS StreakStart,
        MAX(CheckInDate) AS StreakEnd,
        COUNT(*)         AS StreakDays
FROM    Numbered
GROUP BY HabitID, Grp;
GO

-- Weekly streaks = consecutive WEEKS in which the habit's weekly target was met.
CREATE VIEW vw_WeeklyTargetStreaks
AS
WITH Hit AS (
    SELECT HabitID,
           WeekStart,
           DATEDIFF(DAY, '19000101', WeekStart) / 7 AS WeekNo
    FROM   vw_WeeklyTotals
    WHERE  ActiveDays >= WeeklyTarget
),
Numbered AS (
    SELECT HabitID, WeekStart, WeekNo,
           WeekNo - ROW_NUMBER() OVER (PARTITION BY HabitID ORDER BY WeekNo) AS Grp
    FROM   Hit
)
SELECT  HabitID,
        MIN(WeekStart) AS StreakStart,
        MAX(WeekStart) AS StreakEndWeek,
        COUNT(*)       AS StreakWeeks
FROM    Numbered
GROUP BY HabitID, Grp;
GO

/* =====================================================================
   4. CORE QUESTIONS
   ===================================================================== */

-- W1. Weekly totals for every habit, newest week first
SELECT  Name,
        WeekStart,
        CheckIns,
        ActiveDays,
        WeeklyTarget,
        TotalAmount,
        CASE WHEN ActiveDays >= WeeklyTarget THEN 'Hit' ELSE 'Missed' END AS Result
FROM    vw_WeeklyTotals
ORDER BY WeekStart DESC, Name;

-- W2. Last 8 weeks for ONE habit, including weeks with ZERO check-ins.
--     Trick: start from a list of weeks, then LEFT JOIN the data onto it.
DECLARE @HabitID INT = (SELECT HabitID FROM Habits WHERE Name = N'Gym session');
DECLARE @ThisWeek DATE = DATEADD(DAY, -(DATEDIFF(DAY, '19000101', CAST(GETDATE() AS DATE)) % 7),
                                 CAST(GETDATE() AS DATE));

;WITH Weeks AS (
    SELECT @ThisWeek AS WeekStart, 1 AS i
    UNION ALL
    SELECT DATEADD(WEEK, -1, WeekStart), i + 1 FROM Weeks WHERE i < 8
)
SELECT  w.WeekStart,
        ISNULL(t.ActiveDays, 0)  AS ActiveDays,
        ISNULL(t.TotalAmount, 0) AS Minutes
FROM    Weeks w
LEFT JOIN vw_WeeklyTotals t ON t.WeekStart = w.WeekStart AND t.HabitID = @HabitID
ORDER BY w.WeekStart DESC;

-- S1. CURRENT daily streak per habit.
--     A streak is still "alive" if it ended today OR yesterday
--     (you haven't had the chance to check in today yet).
DECLARE @Today DATE = CAST(GETDATE() AS DATE);

SELECT  h.Name,
        ISNULL(s.StreakDays, 0) AS CurrentStreakDays,
        s.StreakStart
FROM    Habits h
LEFT JOIN vw_DailyStreaks s
       ON s.HabitID = h.HabitID
      AND s.StreakEnd >= DATEADD(DAY, -1, @Today)
ORDER BY CurrentStreakDays DESC;

-- S2. LONGEST daily streak ever per habit, and when it happened
SELECT  h.Name,
        s.StreakDays AS LongestStreak,
        s.StreakStart,
        s.StreakEnd
FROM    Habits h
CROSS APPLY (SELECT TOP (1) *
             FROM   vw_DailyStreaks x
             WHERE  x.HabitID = h.HabitID
             ORDER BY x.StreakDays DESC, x.StreakEnd DESC) s
ORDER BY LongestStreak DESC;

-- S3. Weekly-target streaks: how many weeks in a row did I hit the target?
--     (Best for habits like the gym where "every single day" isn't the goal.)
SELECT  h.Name,
        h.WeeklyTarget,
        s.StreakWeeks,
        s.StreakStart,
        s.StreakEndWeek
FROM    vw_WeeklyTargetStreaks s
JOIN    Habits h ON h.HabitID = s.HabitID
ORDER BY h.Name, s.StreakStart DESC;
GO

/* =====================================================================
   5. MORE USEFUL QUERIES
   ===================================================================== */

-- This week so far vs target (week = Monday to today)
SELECT  h.Name,
        h.WeeklyTarget,
        COUNT(DISTINCT c.CheckInDate) AS DaysSoFar,
        CASE WHEN COUNT(DISTINCT c.CheckInDate) >= h.WeeklyTarget THEN 'Target hit'
             ELSE CAST(h.WeeklyTarget - COUNT(DISTINCT c.CheckInDate) AS VARCHAR(2)) + ' to go' END AS Status
FROM    Habits h
LEFT JOIN CheckIns c
       ON c.HabitID = h.HabitID
      AND c.CheckInDate >= DATEADD(DAY, -(DATEDIFF(DAY, '19000101', CAST(GETDATE() AS DATE)) % 7),
                                   CAST(GETDATE() AS DATE))       -- filter in the JOIN, not WHERE
GROUP BY h.HabitID, h.Name, h.WeeklyTarget
ORDER BY h.Name;

-- Which weekday do I train most? (DATENAME depends on language, so we use our own 0=Mon number)
SELECT  CASE DATEDIFF(DAY, '19000101', CheckInDate) % 7
             WHEN 0 THEN 'Mon' WHEN 1 THEN 'Tue' WHEN 2 THEN 'Wed' WHEN 3 THEN 'Thu'
             WHEN 4 THEN 'Fri' WHEN 5 THEN 'Sat' ELSE 'Sun' END AS Weekday,
        COUNT(*) AS Sessions
FROM    CheckIns
WHERE   HabitID = (SELECT HabitID FROM Habits WHERE Name = N'Gym session')
GROUP BY DATEDIFF(DAY, '19000101', CheckInDate) % 7
ORDER BY DATEDIFF(DAY, '19000101', CheckInDate) % 7 /* order by the number, not the name */ ;

-- Month-by-month active days per habit
SELECT  h.Name,
        FORMAT(c.CheckInDate, 'yyyy-MM') AS [Month],
        COUNT(DISTINCT c.CheckInDate)    AS ActiveDays
FROM    CheckIns c
JOIN    Habits   h ON h.HabitID = c.HabitID
GROUP BY h.Name, FORMAT(c.CheckInDate, 'yyyy-MM')
ORDER BY h.Name, [Month];

-- 4-week moving average of active days (window function over weekly totals)
SELECT  Name,
        WeekStart,
        ActiveDays,
        AVG(CAST(ActiveDays AS DECIMAL(4,2)))
            OVER (PARTITION BY HabitID ORDER BY WeekStart ROWS BETWEEN 3 PRECEDING AND CURRENT ROW) AS Avg4Weeks
FROM    vw_WeeklyTotals
WHERE   Name = N'Gym session'
ORDER BY WeekStart;

-- Habits with no check-in for 3+ days (nudge list)
SELECT  h.Name,
        MAX(c.CheckInDate) AS LastCheckIn,
        DATEDIFF(DAY, MAX(c.CheckInDate), CAST(GETDATE() AS DATE)) AS DaysSince
FROM    Habits h
LEFT JOIN CheckIns c ON c.HabitID = h.HabitID
WHERE   h.IsActive = 1
GROUP BY h.HabitID, h.Name
HAVING  MAX(c.CheckInDate) IS NULL
     OR DATEDIFF(DAY, MAX(c.CheckInDate), CAST(GETDATE() AS DATE)) >= 3;
GO

/* =====================================================================
   6. STORED PROCEDURE: log a check-in
   ===================================================================== */
CREATE OR ALTER PROCEDURE usp_LogCheckIn
    @HabitName NVARCHAR(80),
    @Amount    DECIMAL(8,2) = NULL,
    @Notes     NVARCHAR(200) = NULL,
    @Date      DATE = NULL              -- default: today (lets you back-fill a missed day)
AS
BEGIN
    SET NOCOUNT ON;
    SET @Date = ISNULL(@Date, CAST(GETDATE() AS DATE));

    DECLARE @HabitID INT = (SELECT HabitID FROM Habits WHERE Name = @HabitName AND IsActive = 1);

    IF @HabitID IS NULL
        THROW 50001, 'Habit not found (or inactive).', 1;

    IF @Date > CAST(GETDATE() AS DATE)
        THROW 50002, 'You cannot check in for a future date.', 1;

    INSERT INTO CheckIns (HabitID, CheckInDate, Amount, Notes)
    VALUES (@HabitID, @Date, @Amount, @Notes);

    -- Tell the user their streak straight away
    SELECT  @HabitName AS Habit,
            s.StreakDays AS CurrentStreakDays
    FROM    vw_DailyStreaks s
    WHERE   s.HabitID = @HabitID
      AND   s.StreakEnd = (SELECT MAX(CheckInDate) FROM CheckIns WHERE HabitID = @HabitID)
      AND   s.StreakEnd >= DATEADD(DAY, -1, CAST(GETDATE() AS DATE));
END
GO

-- Try it:
-- EXEC usp_LogCheckIn @HabitName = N'Meditate', @Amount = 10;                 -- today: streak jumps
-- EXEC usp_LogCheckIn @HabitName = N'Run', @Amount = 5.2, @Notes = N'Park loop';
-- EXEC usp_LogCheckIn @HabitName = N'Yoga';                                    -- fails: no such habit
-- EXEC usp_LogCheckIn @HabitName = N'Read', @Date = '2099-01-01';              -- fails: future date

/* =====================================================================
   7. PRACTICE CHALLENGES 
   ---------------------------------------------------------------------
   C1. Total gym minutes per month.
   C2. Which habit has the highest hit-rate (weeks target met / weeks tracked)?
   C3. List every GAP: for each habit, the date ranges with no check-ins
       lasting 2+ days (hint: LAG() or LEAD() over distinct dates).
   C4. Longest streak across ALL habits combined (any habit counts as a day).
   C5. Add a "best week ever" column: for each habit, the week with the most total amount.
   C6. Rewrite the current-streak query as a stored procedure that takes a habit name.
   ===================================================================== */



-- C1
SELECT FORMAT(CheckInDate, 'yyyy-MM') AS [Month], SUM(Amount) AS Minutes
FROM CheckIns
WHERE HabitID = (SELECT HabitID FROM Habits WHERE Name = N'Gym session')
GROUP BY FORMAT(CheckInDate, 'yyyy-MM')
ORDER BY [Month];

-- C2
SELECT Name,
       SUM(CASE WHEN ActiveDays >= WeeklyTarget THEN 1 ELSE 0 END) AS WeeksHit,
       COUNT(*) AS WeeksTracked,
       CAST(100.0 * SUM(CASE WHEN ActiveDays >= WeeklyTarget THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS HitRatePct
FROM vw_WeeklyTotals
GROUP BY HabitID, Name
ORDER BY HitRatePct DESC;

-- C3
WITH D AS (
    SELECT DISTINCT HabitID, CheckInDate FROM CheckIns
),
L AS (
    SELECT HabitID, CheckInDate,
           LAG(CheckInDate) OVER (PARTITION BY HabitID ORDER BY CheckInDate) AS PrevDate
    FROM D
)
SELECT h.Name,
       DATEADD(DAY, 1, PrevDate) AS GapStart,
       DATEADD(DAY, -1, CheckInDate) AS GapEnd,
       DATEDIFF(DAY, PrevDate, CheckInDate) - 1 AS DaysMissed
FROM L
JOIN Habits h ON h.HabitID = L.HabitID
WHERE DATEDIFF(DAY, PrevDate, CheckInDate) - 1 >= 2
ORDER BY h.Name, GapStart;

-- C4
WITH D AS (SELECT DISTINCT CheckInDate FROM CheckIns),
N AS (
    SELECT CheckInDate,
           DATEADD(DAY, -ROW_NUMBER() OVER (ORDER BY CheckInDate), CheckInDate) AS Grp
    FROM D
)
SELECT TOP (1) MIN(CheckInDate) AS StreakStart, MAX(CheckInDate) AS StreakEnd, COUNT(*) AS Days
FROM N GROUP BY Grp ORDER BY Days DESC;

-- C5
SELECT Name, WeekStart, TotalAmount
FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY HabitID ORDER BY TotalAmount DESC) AS rn
      FROM vw_WeeklyTotals) x
WHERE rn = 1;

-- C6
CREATE OR ALTER PROCEDURE usp_CurrentStreak @HabitName NVARCHAR(80)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT h.Name, ISNULL(s.StreakDays, 0) AS CurrentStreakDays
    FROM Habits h
    LEFT JOIN vw_DailyStreaks s
           ON s.HabitID = h.HabitID
          AND s.StreakEnd >= DATEADD(DAY, -1, CAST(GETDATE() AS DATE))
    WHERE h.Name = @HabitName;
END

