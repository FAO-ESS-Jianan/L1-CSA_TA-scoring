# L1 scoring: parameters and methods (CSA and TA)

This document lists every setting and every calculation rule of the L1 scoring workflow. Use it to check the workflow step by step.

Each rule names the script and function where it is coded, so you can check it against the code.

---

## Contents

1. [Overview](#1-overview)
2. [Inputs](#2-inputs)
3. [Parameters](#3-parameters)
4. [Step 1: extract the data (`1-ETL_scoring.R`)](#4-step-1-extract-the-data)
5. [Step 2: benchmarks, TA and CSA (`2-Calculate-CSA_TA.R`)](#5-step-2-benchmarks-ta-and-csa)
6. [Step 3: country table and CSA scores (`3-Scoring.R`)](#6-step-3-country-table-and-csa-scores)
7. [Output files](#7-output-files)
8. [Status log](#8-status-log)
9. [Points to confirm](#9-points-to-confirm)

---

## 1. Overview

```
input/afs_indicator_list_for_L1_scoring.xlsx      data/0_downloaded/ (database + reference tables)
                 │                                          │
                 └──────────────────┬───────────────────────┘
                                    ▼
Step 1  R/1-ETL_scoring.R          extract all listed sub-indicators, all countries
                                    baseline / latest value of every sub-indicator
                                    → data/1_raw/afsdb-scoring.rds
                                    ▼
Step 2  R/2-Calculate-CSA_TA.R     for directionality 1 / -1 only:
                                    group benchmarks, TA, CSA (benchmark and target)
                                    → data/2_processed/scoring_global.rds
                                    ▼
Step 3  R/3-Scoring.R              one table per country: pick one CSA per sub-indicator,
                                    score it 1–5 within the country, add TA
                                    → output/scoring-<iso3c>.csv
```

What each sub-indicator gets depends on its `directionality` in the indicator list:

| `directionality` | Meaning | What is produced |
|---|---|---|
| `1` | Higher is better | Baseline / latest, TA, CSA |
| `-1` | Lower is better | Baseline / latest, TA, CSA |
| `0` | No direction | Baseline / latest only (not scored) |

**Direction rule used everywhere.** For calculations inside a group (benchmark, worst value, CSA), each value is multiplied by `directionality`. After this, a higher value is always better. Results are multiplied back by `directionality` before they are shown, so all displayed values are in original units.

---

## 2. Inputs

### 2.1 Indicator list

File: `input/afs_indicator_list_for_L1_scoring.xlsx`, sheet `main` (570 rows).

| Column in the file | Used as | Notes |
|---|---|---|
| `afs_source_code` | `afs_uid` | **The column holds the `afs_uid`, not the source code.** It is renamed when it is read. |
| `directionality` | `directionality` | Must be `-1`, `0` or `1` (no empty cells). Otherwise the workflow stops. |
| `Target` | `target` | The numerical target. If it is empty, there is no CSA with a target. |
| `Target_type` | `target_type` | Kept for information only. |
| Other columns | kept, not used | `Suggested_directionality` and `Directionality_check` are **not** used. Only `directionality` counts. |

`afs_uid` must be unique in the list, or the workflow stops.

Current content of the list:

| `directionality` | With a numerical target | Without | Total |
|---|---|---|---|
| `1` | 21 | 151 | 172 |
| `-1` | 24 | 36 | 60 |
| `0` | 18 (not used) | 320 | 338 |

### 2.2 Database and reference tables

These come from Step 0 (`R/0-Download_DB.R`) and are saved in `data/0_downloaded/`.

| File | Used for |
|---|---|
| `exp_stg_long_tbl_merged.parquet` | The indicator values |
| `dim_ref_scope_country_tbl.csv` (`dim_area`) | The list of countries (248 areas), their M49 groups and World Bank income group, the ISO3 code and the country name |
| `cfg_stage_tbl.csv` | The names of outcome, theme, subtheme, indicator and sub-indicator, and the display order (`afs_id`) |

---

## 3. Parameters

All parameters in one place. Change them only in the script named in the table.

| Parameter | Value | Set in | What it does |
|---|---|---|---|
| `timeline$baseline` | 2012–2015 | Step 1 | Window for the baseline value |
| `timeline$latest` | 2021 to the current year (2026) | Step 1 | Window for the latest value. The upper limit drops projections, such as emissions for 2030–2050, and wrong years such as 2114. |
| `timeline$latest_historical` | 2021–2024 | Step 1 | Window for the benchmark, the coverage and the CSA with a target |
| `winsor_probs` | 0.05, 0.95 | Step 2 | Winsorizing limits: the 5th and 95th percentiles within a group |
| `top_share` | 0.2 | Step 2 | Share of the best countries in a group that makes the benchmark |
| `digits` | 4 | Step 2 | Rounding of CAGR, d, coverage and IHS values |
| `ta$eps` | 1e-6 | Step 2 | Small number added in the CAGR formula, so that a value of 0 can be used (**to be confirmed**) |
| `ta$breaks` | −0.01, −0.005, 0.005, 0.01 | Step 2 | TA class limits (on the direction-adjusted CAGR) |
| `csa$min_coverage` | 0.5 | Step 2 | Minimum coverage of a group to be used in the CSA |
| `csa$target_tol` | 1e-6 | Step 2 | Small number in the denominator of the CSA with a target, to avoid dividing by 0 |
| `m49_codes` | `"152"` (Chile) | Step 3 | Countries in the output table. `NULL` = all countries |
| `coverage_level` | `NULL` = `csa$min_coverage` (0.5) | Step 3 | Coverage needed to choose a group for the CSA |
| `csa_levels` | `sub_region`, `intermediate_region`, `income_group` | Step 3 | Groups tried in this order when there is no target |
| Score cut-offs | p20, p40, p60, p80 | Step 3 (`score_by_quantile()`) | Cut-offs for the 1–5 CSA score within a country |
| Value display | 2 decimals | Step 3 (`digits`) | Format of `baseline_value` and `latest_value` in the output |

Quantiles are always computed with R's default method (`quantile(type = 7)`).

---

## 4. Step 1: extract the data

Script: `R/1-ETL_scoring.R`. Functions: `R/1-ETL_scoring_funcs.R`.

### 4.1 Rows taken from the database

A row is kept if all of these are true:

- its `afs_uid` is in the indicator list;
- its `afs_m49_code` is a country or area of `dim_area` (248 areas). **Regional and World aggregates published by the sources are left out**: all group values are computed from country values;
- its `value` is not empty.

### 4.2 Two kinds of values

For each sub-indicator (`prep_indicator_data()`):

| Kind | Rule | Used for |
|---|---|---|
| **All values** | `value` is not empty. This includes text such as `<2.5`, `Yes`, `NaN`. | Coverage, and the latest record (TA and display) |
| **Numeric values** | `afs_value` is a number | Baseline, benchmark, worst value, CSA |

### 4.3 Several rows for one country and year

If a sub-indicator has more than one **numeric** row for the same country and year, it gives a warning and is skipped. These rows differ in `DIMS` (for example sex or age) or in `TIME_PERIOD` (for example months). The reason is written in the log (status `skipped`).

Skipped now: `N0019` (monthly food price inflation, 3,428 cases) and `1` (13 cases). To use them, first filter the database to one series per country and year.

### 4.4 Baseline and latest value

These are extracted for **every** sub-indicator (all directionalities), one row per country (`extract_latest_baseline()`).

| Item | Rule |
|---|---|
| `baseline_year`, `baseline_value` | The **numeric** value of the latest year in 2012–2015. Example: 2015 if it exists; otherwise 2014, and so on. |
| `latest_year`, `latest_value` | The latest record in 2021–2026, **text values included**. If a year has both a number and a text, the number is used. If the latest record is text only, `latest_value` is empty and the text is kept (`latest_value_text`). |
| `unit` | The unit of the latest record (or of the baseline if there is no latest record) |

TA uses the same baseline and latest records (see 5.3).

---

## 5. Step 2: benchmarks, TA and CSA

Script: `R/2-Calculate-CSA_TA.R`. Functions: `R/2-Calculate-CSA_TA_funcs.R`.

Only sub-indicators with `directionality` `1` or `-1` are calculated. Each one is calculated on its own (`calc_indicator()`).

### 5.1 Which value is used where

| Name in the code | Window | Kind | Used for |
|---|---|---|---|
| Baseline | 2012–2015 | numeric, latest year | TA |
| Latest record | 2021–2026 | all values, latest year | TA |
| Latest value | 2021–2026 | numeric, latest year | Worst value of a group; country value `x` of the CSA with a benchmark |
| Latest historical value | 2021–2024 | numeric, latest year | Benchmark of a group; country value `x` and worst value `xw` of the CSA with a target |
| Has data | 2021–2024 | all values, any year | Coverage of a group |

### 5.2 Reference groups and benchmarks

**Groups** (`build_area_groups()`), taken from `dim_area`:

| `group_type` | Column in `dim_area` | Note |
|---|---|---|
| `world` | `m49_global_code` | All 248 areas |
| `region` | `m49_region_code` | |
| `sub_region` | `m49_sub_region_code` | |
| `intermediate_region` | `m49_intermediate_region_code` | Only 105 of the 248 areas have one |
| `income_group` | `wb_income_group` | 33 areas have none |

An area with an empty code is not a member of a group at that level. All five levels are calculated. Step 3 uses only `sub_region`, `intermediate_region` and `income_group`.

**For each sub-indicator and group** (`calc_benchmark()`, one row per group, table `benchmark`):

| Column | Rule |
|---|---|
| `n_members` | Number of areas in the group (from `dim_area`, whether they have data or not) |
| `n_obs` | Members with any value (text included) in 2021–2024 |
| `coverage` | `n_obs / n_members` |
| `n_num` | Members with a numeric value in 2021–2024 |
| `n_top` | `ceiling(0.2 × n_num)`: the number of best countries |
| `benchmark` | See below |
| `worst_value` | See below |

**Benchmark** (`winsor_top_mean()`). Uses the latest historical values (2021–2024) of the members, multiplied by `directionality`:

1. Compute p5 and p95 of the values in the group.
2. Winsorize: values below p5 become p5, values above p95 become p95.
3. Sort from best to worst and take the best `n_top` values (the best 20%, at least 1).
4. Benchmark = the mean of these values.

**Worst value** (`winsor_worst()`). The p5 of the latest values (2021–2026), multiplied by `directionality`. This is the worst value after winsorizing.

Both are shown in original units (`benchmark`, `worst_value`) and kept in the direction-adjusted form (`benchmark_dir`, `worst_value_dir`) for the CSA.

### 5.3 Trend Assessment (TA)

Function: `calc_ta()`. One row per country.

**Formula.** With `x_t0` the baseline (year `t0`) and `x_t` the latest record (year `t`), in **original** values:

```
CAGR          = ((x_t + eps) / (x_t0 + eps)) ^ (1 / (t − t0)) − 1        eps = 1e-6
adjusted CAGR = directionality × CAGR
```

The CAGR is rounded to 4 decimals before the class is set.

**Classes** (on the adjusted CAGR, so that a positive value always means better):

| Adjusted CAGR | `ta_category` |
|---|---|
| < −1% | Significant deterioration |
| −1% to < −0.5% | Deterioration |
| −0.5% to ≤ 0.5% | No change |
| > 0.5% to ≤ 1% | Improvement |
| > 1% | Significant improvement |

**Special cases** (checked in this order):

| Case | `ta_category` | `ta_note` |
|---|---|---|
| The latest record is text only (`afs_value` empty, `value` not empty) | Target Met | |
| No baseline value | Not assessed | Missing baseline value |
| No latest record | Not assessed | Missing latest value |
| The baseline and latest units differ | Not assessed | Unit differs |
| The ratio `(x_t + eps) / (x_t0 + eps)` is ≤ 0 or not finite (for example, a negative value) | Not assessed | Ratio not positive |

The numerical target is **not** used in the TA.

### 5.4 CSA with a benchmark (no numerical target)

Function: `calc_csa()`. One row per country and per group it belongs to (table `csa_benchmark`). It is calculated for all sub-indicators with directionality 1 / −1, even those with a target. Step 3 chooses which result to use.

With values multiplied by `directionality` (higher = better):

- `x` = the country's latest value (2021–2026, numeric);
- `b` = the group benchmark (5.2);
- `w` = the group worst value (5.2).

All three are transformed with the inverse hyperbolic sine (IHS): `asinh(v) = ln(v + sqrt(v² + 1))`. Then:

```
d = (asinh(b) − asinh(x)) / (asinh(b) − asinh(w))
```

- `d ≤ 0`: the country reaches or passes the benchmark.
- A higher `d` means a weaker position. `d > 1` means worse than the group's worst value.
- `d` is rounded to 4 decimals.
- If `b = w` (the denominator is 0), `d` is empty (`csa_note` = "Benchmark equals worst value"). If the group has no benchmark, `csa_note` = "No benchmark for group".
- `meets_coverage` = `coverage ≥ 0.5`.

Because `asinh` is an odd function, multiplying by −1 first gives the same `d` as the "lower is better" formula of the method slides. Check: Kazakhstan, water stress, gives `d = 0.707` (tested at the end of the script).

A country with a text-only latest value (for example `<2.5`) has no numeric `x`, so it has **no CSA**.

### 5.5 CSA with a numerical target

Function: `calc_csa_target()`. One row per country (table `csa_target`). Only for sub-indicators with directionality 1 / −1 **and** a numerical `Target`.

With values multiplied by `directionality` (higher = better):

- `x` = the country's latest historical value (2021–2024, numeric);
- `x*` = the target;
- `xw` = the worst value among **all** countries (the minimum, no winsorizing).

```
d = (x* − x) / (x* − xw + tol)        tol = 1e-6
```

- Original units: **no** IHS and **no** winsorizing.
- `d ≤ 0`: the target is reached. A higher `d` means further from the target.
- `d` is rounded to 4 decimals.
- Check: higher is better, x = 80, target = 100, xw = 20, gives `d = 0.25` (tested at the end of the script).

---

## 6. Step 3: country table and CSA scores

Script: `R/3-Scoring.R`. Functions: `R/3-Scoring_funcs.R`.

The table has one row per country (`m49_codes`) and per sub-indicator of the indicator list (all 570, also those without data). It is sorted by `afs_id` (the framework order).

### 6.1 Choosing one CSA per sub-indicator and country

Function: `select_csa()`.

1. **The sub-indicator has a numerical target** (and directionality 1 / −1): use the CSA with a target (5.5). `csa_benchmark_type` = `target`. If the country has no value for it, the CSA stays empty: there is **no** fallback to a group.
2. **No target**: try the groups in this order and take the **first** whose `coverage ≥ coverage_level` (0.5):
   1. `sub_region`
   2. `intermediate_region` (skipped if the country has none)
   3. `income_group`
3. **No group reaches the coverage**: the CSA is empty.

Only coverage decides the group. If the chosen group has an empty `d` (5.4), the CSA stays empty and the next group is **not** tried.

### 6.2 CSA score and class

Functions: `score_by_quantile()`, `score_csa()`.

Within **one country**, take all its chosen `d` values (target and benchmark together, empty values left out). Compute p20, p40, p60 and p80 of them. Then:

| `d` | `csa_score` | `csa_classification` |
|---|---|---|
| ≤ p20 | 5 | Strongest Performance |
| ≤ p40 | 4 | Strong Performance |
| ≤ p60 | 3 | Average Performance |
| ≤ p80 | 2 | Weak Performance |
| > p80 | 1 | Weakest Performance |

A lower `d` is better, so the smallest 20% of `d` get 5. The scores are relative to the country's own sub-indicators, not to other countries.

### 6.3 Output columns

| Column | Content |
|---|---|
| `m49_code`, `iso3c`, `country_name` | From `dim_area` (`country_name` = `list_name_en`) |
| `afs_uid` | Sub-indicator |
| `outcome`, `theme`, `subtheme`, `indicator`, `subindicator` | Names from `cfg_stage_tbl` |
| `directionality`, `unit` | From the indicator list; unit of the latest record |
| `baseline_year`, `baseline_value` | 4.4. `baseline_value` is text with 2 decimals. |
| `latest_year`, `latest_value` | 4.4. `latest_value` is text with 2 decimals; if there is no number, the original text (for example `<2.5`) |
| `csa_target` | The numerical target (directionality 1 / −1 only) |
| `csa_benchmark_type` | `target`, `sub_region`, `intermediate_region`, `income_group`, or empty |
| `csa_benchmark_group` | Name of the group used (empty for `target`) |
| `csa_benchmark_value` | The group benchmark `b`, in original units (empty for `target`: see `csa_target`) |
| `csa_distance` | `d` |
| `csa_score`, `csa_classification` | 6.2 |
| `ta_score` | The adjusted CAGR (positive = better) |
| `ta_classification` | `ta_category` (5.3) |

For sub-indicators with directionality 0, only the baseline and latest columns are filled.

---

## 7. Output files

| File | Made by | Content |
|---|---|---|
| `data/1_raw/afsdb-scoring.rds` | Step 1 | List: `stg_df` (extract), `dim_area`, `cfg_stage_tbl`, `indicator_list`, `timeline`, `latest_baseline` (all sub-indicators × countries), `log` |
| `data/2_processed/scoring_global.rds` | Step 2 | List: `indicator_list`, `latest_baseline`, `benchmark`, `ta`, `csa_benchmark`, `csa_target`, `log`, `timeline`, `config`, `created_at`, `source_file` |
| `output/scoring-<iso3c>.csv` | Step 3 | The country table (6.3). `output/scoring-all.csv` when `m49_codes` is `NULL`. |

Every table in the `.rds` files starts with `afs_uid` and `directionality`.

---

## 8. Status log

Each of Steps 1 and 2 saves a `log` with one row per sub-indicator. The script prints the rows with status `skipped` or `error`.

| `status` | Meaning |
|---|---|
| `ok` | Calculated |
| `no data` | No row with a value in the database for this sub-indicator |
| `skipped` | Several numeric rows for one country and year (4.3). A warning is also given. |
| `not calculated` | Step 2 only: directionality 0 |
| `error` | Any other error. The message is in `message`. |

Result of the last run (11 Dec 2026):

| | `ok` | `no data` | `skipped` | `not calculated` |
|---|---|---|---|---|
| Step 1 (all 570) | 462 | 106 | 2 (`N0019`, `1`) | |
| Step 2 (all 570) | 208 | 23 | 1 (`1`) | 338 |

---

## 9. Points to confirm

These are choices or open questions in the current method. Please check them with the team.

1. **TA "Target Met" for any text value.** Any text-only latest record counts as Target Met. In the data these are mostly not "target met" values: `<100` (232 cases), `Yes` (128), `NaN` (124), long legal texts (112 + 48), `No` (66), `None` (34), and only then `<2.5` (64), `<0.5` (26) and `<0.1` (15). A rule is needed for each kind (for example `NaN` = no data).
2. **Different windows for `x`.** The CSA with a benchmark uses the latest value up to 2026, while the CSA with a target uses 2021–2024. In the same group calculation, the benchmark uses 2021–2024 but the worst value uses up to 2026.
3. **Coverage denominator.** `n_members` counts every area of `dim_area` in the group, including territories that never have data (such as Antarctica in `world`). This lowers coverage.
4. **No fallback** when a target exists but the country has no value, or when the chosen group has an empty `d`. Both cases leave the CSA empty.
5. **`ta$eps` = 1e-6** is still to be confirmed.
6. **`Suggested_directionality`** in the indicator list is not used. Apply the suggestions to `directionality` if you agree with them.
7. **Skipped sub-indicators** `N0019` and `1` need a filter to one series per country and year.
8. **CSA scores are relative within a country**: 5 always goes to the country's best 20% of sub-indicators, even if all are weak compared with other countries.
