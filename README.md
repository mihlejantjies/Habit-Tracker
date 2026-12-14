# Habit-Tracker

A self-contained **SQL Server (T-SQL)** database script for tracking personal habits, daily/multi-check-in logs, weekly targets, daily streaks, weekly target streaks, and check-in workflows. It includes relative-date sample seed data covering roughly 10 weeks, analytical views, reporting queries, a check-in stored procedure, and practice challenges.

---

## Features

- **Relational Schema (`Habits`, `CheckIns`)** with primary/foreign keys, unique habit names, weekly target bounds (`1` to `7` active days per week), and non-negative amount validation.
- **Composite Index (`IX_CheckIns_Habit_Date`)** on `(HabitID, CheckInDate)` for habit-and-date filtering.
- **Relative Seed Data (~70 Days)** generated dynamically from `CAST(GETDATE() AS DATE)` using a calendar CTE (`#Days`), modeling varied habit patterns:
  - *Gym session*: Mon/Wed/Fri pattern with a missed week, a partial week, and a same-day second check-in (`Evening stretching`) to demonstrate `DISTINCT` date counting.
  - *Run*: Every 3rd day over the last 60 days.
  - *Read*: Daily except two slips, yielding a 20-day current streak.
  - *Meditate*: Skips every 5th day (including today) to show streaks ending yesterday still count as active.
  - *Drink water*: Daily except one slip 33 days ago, yielding a 33-day current streak.
- **Streak & Weekly Views (`vw_WeeklyTotals`, `vw_DailyStreaks`, `vw_WeeklyTargetStreaks`)** using Monday-aligned week starts (`'19000101'` modulo/integer division) and gaps-and-islands grouping (`ROW_NUMBER()`).
- **Reporting & Analytics Queries** for weekly hit/miss results, zero-check-in week padding (`LEFT JOIN` onto a generated weeks CTE), current/longest daily streaks, weekly target streaks, current-week progress, weekday distribution, monthly active days, 4-week moving averages, and nudge lists for habits idle 3+ days.
- **Check-In Stored Procedure (`usp_LogCheckIn`)** supporting optional amounts, notes, and back-dated check-ins while blocking inactive/unknown habits and future dates, then returning the updated current streak.
- **Practice Challenges (`C1`–`C6`)** with reference queries and a `usp_CurrentStreak` procedure.

---

## Prerequisites

- **Microsoft SQL Server** (or **Azure SQL Database** / **SQL Server Express** / **LocalDB**) supporting `CREATE OR ALTER PROCEDURE`, `THROW`, `CROSS APPLY`, window functions (`ROW_NUMBER`, `LAG`, `AVG ... OVER`), `FORMAT`, and `NVARCHAR`.
- A SQL client such as **SQL Server Management Studio (SSMS)**, **Azure Data Studio**, or **sqlcmd**.

---

## Quick Start

1. Connect to your SQL Server instance in your SQL client.
2. Run `CREATE DATABASE HabitTracker;` and switch context to `HabitTracker` (`USE HabitTracker;`) if your client/batch does not switch automatically.
3. Execute Sections 1 through 6 in order to create the schema, load sample data, create views and queries, and deploy `usp_LogCheckIn`.
4. Run Section 7 queries and `usp_CurrentStreak` as needed for practice.

> **Note:** Sample dates are generated relative to `GETDATE()`, so streak lengths, current-week counts, and "today" / "yesterday" cutoffs shift with the system date. Re-running the sample `INSERT` statements without clearing existing rows will append duplicate test data.

---

## Database Schema

### `Habits`

| Column | Type | Constraints / Notes |
| :--- | :--- | :--- |
| `HabitID` | `INT` | `IDENTITY(1,1)`, `PRIMARY KEY` |
| `Name` | `NVARCHAR(80)` | `NOT NULL`, `UNIQUE` (`UQ_Habits_Name`) |
| `Category` | `NVARCHAR(30)` | `NOT NULL` (e.g., `Fitness`, `Mind`, `Health`) |
| `Unit` | `NVARCHAR(20)` | `NULL` (e.g., `minutes`, `km`, `litres`) |
| `WeeklyTarget` | `TINYINT` | `NOT NULL`, default `5` active days/week, `CHECK (WeeklyTarget BETWEEN 1 AND 7)` |
| `IsActive` | `BIT` | `NOT NULL`, default `1` |

### `CheckIns`

| Column | Type | Constraints / Notes |
| :--- | :--- | :--- |
| `CheckInID` | `INT` | `IDENTITY(1,1)`, `PRIMARY KEY` |
| `HabitID` | `INT` | `NOT NULL`, foreign key to `Habits(HabitID)` |
| `CheckInDate` | `DATE` | `NOT NULL` |
| `Amount` | `DECIMAL(8,2)` | `NULL` (`NULL` = simple check-in/tick without a numeric quantity), `CHECK (Amount IS NULL OR Amount >= 0)` |
| `Notes` | `NVARCHAR(200)` | `NULL` |

### Indexes

- `IX_CheckIns_Habit_Date` on `(HabitID, CheckInDate)`

---

## Views & Stored Procedures

### `vw_WeeklyTotals`
Aggregates check-ins per habit and Monday-anchored `WeekStart` for weeks that have at least one check-in, returning `CheckIns` (raw row count), `ActiveDays` (`COUNT(DISTINCT CheckInDate)`), and `TotalAmount` (`SUM(Amount)`).

### `vw_DailyStreaks`
Uses `DISTINCT` `(HabitID, CheckInDate)` pairs and `ROW_NUMBER()` gaps-and-islands grouping to return unbroken daily check-in runs (`StreakStart`, `StreakEnd`, `StreakDays`).

### `vw_WeeklyTargetStreaks`
Filters `vw_WeeklyTotals` to weeks where `ActiveDays >= WeeklyTarget` and groups consecutive week numbers (`WeekNo`) to return `StreakWeeks`, `StreakStart`, and `StreakEndWeek`.

### `usp_LogCheckIn`
```sql
EXEC usp_LogCheckIn
    @HabitName = N'Meditate',
    @Amount    = 10,              -- optional DECIMAL(8,2)
    @Notes     = N'Evening calm', -- optional NVARCHAR(200)
    @Date      = NULL;            -- optional DATE; defaults to today (allows back-filling)
