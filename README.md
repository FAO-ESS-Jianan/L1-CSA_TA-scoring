# AFS Data Platform — L1 benchmark scoring

This project scores the sub-indicators of the L1 indicator list for every country. It uses data from the AFS Data Platform (AFS DP). For each country and sub-indicator it gives:

- the **baseline** and **latest** values;
- the **Current Status Assessment (CSA)**: the distance to a numerical target or to a regional or income-group benchmark, scored 1–5 within the country;
- the **Trend Assessment (TA)**: the yearly growth rate since the baseline, and its class.

How to run it: [L1 scoring workflow](#sec-scoring-workflow) below.
Every parameter and calculation rule: **[doc/scoring_method.md](doc/scoring_method.md)**.

The rest of this README is the general **Data Specialist Guide** to the AFS DP data. It covers:

1. **How to set up** your computer and the project (Section 2).
2. **How to get data** in three steps: download, extract, analyse (Sections 1, 3 and 4).
3. **How to read the data**: what each table and column means, and what to watch out for (Section 5).

---

<a id="sec-scoring-workflow"></a>

## L1 scoring workflow

Open `afsdp-benchmark_scoring.Rproj`, then open `main.R` and run its steps one by one. Each step saves a file that the next step reads.

| Step | Script | What it does | Output |
|---|---|---|---|
| 0. Download | `R/0-Download_DB.R` | Downloads the database and reference tables | `data/0_downloaded/` |
| 1. Extract | `R/1-ETL_scoring.R` | Reads the indicator list. Extracts every listed sub-indicator for all countries. Takes the baseline and latest value of every sub-indicator. | `data/1_raw/afsdb-scoring.rds` |
| 2. Calculate | `R/2-Calculate-CSA_TA.R` | For sub-indicators with directionality 1 or −1: group benchmarks, TA, CSA with a benchmark, CSA with a target | `data/2_processed/scoring_global.rds` |
| 3. Score | `R/3-Scoring.R` | One table per country: chooses one CSA per sub-indicator, scores it 1–5, adds the TA | `output/scoring-<iso3c>.csv` |

Each script has its functions in a file with the same name plus `_funcs` (for example `R/2-Calculate-CSA_TA_funcs.R`).

### The indicator list

`input/afs_indicator_list_for_L1_scoring.xlsx`, sheet `main`. The workflow uses three columns:

| Column | Meaning |
|---|---|
| `afs_source_code` | The sub-indicator. **It holds the `afs_uid`**, not the source code. |
| `directionality` | `1` higher is better, `-1` lower is better, `0` not scored (baseline and latest value only) |
| `Target` | Numerical target. If it is filled (and directionality is not 0), the CSA uses the target instead of a benchmark. |

To add, drop or change a sub-indicator, edit this file and run Steps 1 to 3 again.

### Settings you may change

| Setting | Script | Default |
|---|---|---|
| Year windows (`timeline`) | `R/1-ETL_scoring.R` | Baseline 2012–2015; latest 2021 to the current year; benchmark 2021–2024 |
| Calculation parameters (`config`) | `R/2-Calculate-CSA_TA.R` | Winsorizing p5/p95, best 20%, minimum coverage 0.5, TA class limits ±0.5% and ±1% |
| Countries (`m49_codes`) | `R/3-Scoring.R` | `"152"` (Chile); `NULL` for all countries |
| Group order for the CSA (`csa_levels`) | `R/3-Scoring.R` | sub-region, then intermediate region, then income group |

The full list, with what each setting does, is in [doc/scoring_method.md](doc/scoring_method.md#3-parameters).

### Check the log

Steps 1 and 2 save a `log` with the status of every sub-indicator (`ok`, `no data`, `skipped`, `not calculated`, `error`), and print the problems. A sub-indicator is **skipped**, with a warning, when it has several numeric rows for one country and year (for example monthly data). Filter it to one series before scoring it.

---

## Contents

- [L1 scoring workflow](#sec-scoring-workflow)
- [Rules to remember](#rules-to-remember)
- [0. Overview](#sec-0-overview)
- [1. Quick start](#sec-1-quick-start)
- [2. Environment setup](#sec-2-environment-setup)
- [3. Workflow: download, extract, analyse](#sec-3-workflow-download-extract-analyse)
- [4. Recipes](#sec-4-recipes)
- [5. Data reference](#sec-5-data-reference)
- [6. Updating the data](#sec-6-updating-and-versions)
- [7. Troubleshooting and FAQ](#sec-7-troubleshooting-and-faq)
- [Appendix: glossary](#appendix-glossary)

---

## Rules to remember

If you read nothing else, read these.

1. **Work inside the project.** Always open `afsdp-benchmark_scoring.Rproj` first. All file paths in the code are relative to the project folder.
2. **Never load the whole database.** Filter first, then `collect()`. The full table is about 2 GB in memory.
3. **Use the three keys.** A sub-indicator is `afs_uid`. A country or region is `afs_m49_code`. A year is `afs_year`.
4. **M49 codes are text.** Write `"152"`, not `152`.
5. **Use `afs_value` for numbers**, and check `value` when `afs_value` is empty. The original may be text such as `<2.5`.
6. **Regional rows are in the data, but not all have an M49 code.** The table holds countries, regions and the World. You can use them for comparison, but filter them out if you only want countries. Some sources (for example the World Bank) use their own region codes: those rows have an empty `afs_m49_code`, and the code is in `area_ref` (see [Recipe 2](#recipe-2-a-country-its-regions-and-the-world)).
7. **Take country names and classifications from `dim_area`, and region names from `dim_region`.** `dim_area` is built on FAO NOCS and is the only source you should use for country names and classifications. Do not use `area_name` from the source.
8. **Save what you extract.** Save your extract to an `.rds` file, so you do not have to repeat the extraction.
9. **Check that you have one row per area and year before you take "the latest" or plot.** Some sub-indicators have several rows for the same area and year (dimensions in `DIMS`, or months in `TIME_PERIOD`). R does not warn you: `slice_max()` simply keeps one of the rows, and a line chart mixes the series. See [Recipe 5](#recipe-5-text-values-and-extra-dimensions).
10. **Know what a year is.** `afs_year` is the **last** year of a period (2010–2011 becomes 2011), so for multi-year averages say so in the chart axis or in a footnote. The data start in 2010.

---

<a id="sec-0-overview"></a>

## 0. Overview

### What is in the AFS Data Platform

The platform holds one large table of indicator values. Each row is one value for one country (or region), one sub-indicator and one year. The table is already joined with the indicator framework and with country information, so you do not need to join them yourself to get started.

Four files come with the data:

| What | File | Purpose |
|---|---|---|
| Indicator values | `exp_stg_long_tbl_merged.parquet` | Values by country or region, sub-indicator and year |
| Country reference | `dim_ref_scope_country_tbl.csv` | Standard country names and classifications (FAO NOCS and UN M49) |
| Region reference | `dim_ref_scope_region_tbl.parquet` | Region types and which areas belong to each region |
| Indicator framework | `cfg_stage_tbl.csv` | The structure of the indicators: outcome, theme, subtheme, indicator, sub-indicator |

### How the data flows

```
AFS Data Platform (cloud)                    Your computer
─────────────────────────                    ─────────────────────────────────
exp_stg_long_tbl_merged.parquet ─┐
dim_ref_scope_country_tbl.csv   ─┤  Step 1   data/0_downloaded/   (raw downloads)
dim_ref_scope_region_tbl.parquet ┤  Download (R/0-Download_DB.R)
cfg_stage_tbl.csv               ─┘
                                        │
                                        ▼   Step 2  Extract only what you need (R/1-ETL.R)
                                    data/1_raw/*.rds       (your working extract)
                                        │
                                        ▼   Step 3  Analyse (R/2-Analysis.R)
                                    output/                (charts, tables, reports)
```

### Why three steps

The database is **highly compressed**: the parquet file is only about 22 MB, but the same data held in memory (or saved as an uncompressed `.rds`) is about **2 GB**. For this reason you do not load everything. You download once, extract only the country, region and sub-indicators you need, save that small extract, and work from it.

### Who this guide is for

You work on country-level reports. You mainly need:

- the data for **one country**,
- the data for the **region(s)** that country belongs to, and
- the **World** value,

so that you can compare the country with its region and the world in charts and tables. The recipes in Section 4 follow this use case.

### What the data covers

- **Years:** the table starts in **2010**. Earlier years are not available.
- **Areas:** 248 countries and areas, 30 M49 regions (the World, regions, sub-regions and intermediate regions), and some regional rows with the source's own codes (see [Section 5.5](#sec-55-geography)).
- **Sub-indicators:** only the operational ones (status `REVIEW`, at the moment 560). See [Section 5.8](#sec-58-the-indicator-framework-cfg_stage_tbl).

### Names: file, object and table

The same table has a different name on disk and in the code. This is how this guide, and the scripts in `R/`, call them:

| File on disk | Name in the code | Notes |
|---|---|---|
| `exp_stg_long_tbl_merged.parquet` | `stg_db` | The database, **opened but not loaded** (`open_dataset()`) |
| | `stg_df` | The rows of the database **loaded into memory** (after `filter()` and `collect()`) |
| `dim_ref_scope_country_tbl.csv` | `dim_area` | The country table |
| `dim_ref_scope_region_tbl.parquet` | `dim_region` | The region table |
| `cfg_stage_tbl.csv` | `cfg_stage_tbl` | The indicator framework |

---

<a id="sec-1-quick-start"></a>

## 1. Quick start

> This section and Section 3 describe the general **one-country** workflow of the data template (`R/1-ETL.R`, `R/2-Analysis.R`). It is for exploring the data of one country. In this project `main.R` runs the [L1 scoring workflow](#sec-scoring-workflow) instead, so run these scripts yourself.

**First, set up** (first time only): get the project, open `afsdp-benchmark_scoring.Rproj` in RStudio and install the packages. See [Section 2](#sec-2-environment-setup). Then run these three steps:

- **Step 1. Download** (`R/0-Download_DB.R`). Creates `data/0_downloaded/` with four files.
- **Step 2. Extract** (`R/1-ETL.R`). Change `country_m49` at the top of the script (and `uid_keep` if you only want some sub-indicators), then run it. This creates `data/1_raw/afsdb-<iso3c>.rds`, for example `afsdb-CHL.rds`. **Check the regional rows** that were extracted (see below).
- **Step 3. Analyse** (`R/2-Analysis.R`). Change `iso3c` at the top (the same country as in Step 2) and run it. It loads the `.rds` file and draws an example chart in `output/`. Use it as the starting point for your own analysis.

**When you change country, change two settings:** `country_m49` in `R/1-ETL.R` and `iso3c` in `R/2-Analysis.R`. Also check `area_ref_extra` in `R/1-ETL.R`: its default `LCN` (World Bank Latin America & Caribbean) is right for Chile, but not for a country in another region. To see which regional rows without an M49 code you got, run after Step 2:

```r
dat <- read_rds("data/1_raw/afsdb-CHL.rds")
dat$stg_df |> filter(is.na(afs_m49_code)) |> distinct(area_ref, area_name)
```

If the World Bank region of your country is not in this list, see [Recipe 2](#recipe-2-a-country-its-regions-and-the-world).

Each step is one line:

```r
sys.source("R/0-Download_DB.R", envir = new.env())   # Step 1. Download
sys.source("R/1-ETL.R",         envir = new.env())   # Step 2. Extract
sys.source("R/2-Analysis.R",    envir = new.env())   # Step 3. Analyse
```

Run them one by one (`Ctrl` + `Enter`). You do not need to run Steps 1 and 2 every time: once you have an `.rds` extract, start from Step 3.

---

<a id="sec-2-environment-setup"></a>

## 2. Environment setup

<a id="sec-21-requirements"></a>

### 2.1 Requirements

| Item | Requirement |
|---|---|
| R | 4.6.0 or later |
| RStudio | Recommended (the project file is an RStudio Project) |
| Memory (RAM) | **8 GB is enough** if you filter before you collect, as the scripts do (see Section 3). 16 GB is a safety margin, for example if you load more than you meant to. You cannot load the full table (about 2 GB) comfortably on a small computer. |
| Disk space | Less than 1 GB: the downloads are about 23 MB and a one-country extract is under 1 MB. Allow more if you keep many `.rds` files. |
| Internet | Needed to download the data. The download links are public, so you do not need a password or an account. |

The template was tested with R 4.6.0, tidyverse 2.0.0, arrow 25.0.1, httr2 1.3.0, cli 3.6.6 and jsonlite 2.0.0. Older versions of the packages may work, but have not been tested.

<a id="sec-22-r-and-packages"></a>

### 2.2 R and packages

You need these packages:

| Package | Used for |
|---|---|
| `tidyverse` (2.0.0 or later) | Data handling (dplyr, readr, purrr, ggplot2 and others) |
| `arrow` | Reading the parquet database without loading it all into memory |
| `httr2` | Downloading the files |
| `cli` | The download progress bar |
| `jsonlite` | Reading the JSON columns (only needed for Recipe 5) |
| `readxl` | Reading the indicator list (L1 scoring workflow) |

Install them once:

```r
install.packages(c("tidyverse", "arrow", "httr2", "cli", "jsonlite", "readxl"))
```

### 2.3 Use one project, not separate scripts

Keep everything for this work inside **one RStudio Project**. This avoids two common problems:

- **Broken paths.** The code uses relative paths such as `data/0_downloaded/...`. When you open the project from `afsdp-benchmark_scoring.Rproj`, RStudio sets the working directory to the project folder, so the paths work on any computer.
- **Mixed-up files and versions.** One project keeps the code, the data and the results together. This matters most in long-term work, when you come back after months.

To start:

1. Download the template zip file and unzip it.
2. Open the folder and double-click **`afsdp-benchmark_scoring.Rproj`**. RStudio opens the project for you.
3. Open `main.R`. It holds the recommended workflow.

> **Tip.** You can jump to a file referred to in the code with `Ctrl` + click (`Cmd` + click on Mac) on its name. You can then edit it.

If you ever see "cannot open file" errors, check that the working directory is the project folder: run `getwd()` in the console.

### 2.4 Project folders

```
afsdp-benchmark_scoring/
├── afsdp-benchmark_scoring.Rproj   ← open this
├── main.R                          ← runs the L1 scoring workflow (Steps 0–3)
├── README.md                       ← this guide
├── doc/
│   └── scoring_method.md           ← all parameters and calculation rules of CSA and TA
├── input/
│   └── afs_indicator_list_for_L1_scoring.xlsx   ← the indicator list (directionality, target)
├── R/
│   ├── 0-Download_DB.R             ← Step 0: download the four files
│   ├── 1-ETL_scoring.R (+ _funcs)  ← Step 1: extract all listed sub-indicators; baseline / latest
│   ├── 2-Calculate-CSA_TA.R (+ _funcs) ← Step 2: benchmarks, TA, CSA
│   ├── 3-Scoring.R (+ _funcs)      ← Step 3: country table with CSA scores and TA
│   ├── 1-ETL.R                     ← template: extract one country and save it as .rds
│   ├── 2-Analysis.R                ← template: example chart from the .rds
│   └── 1-ETL-dummy_benchmark.R     ← old test extract (2 sub-indicators); not used
├── data/                           ← created by the scripts
│   ├── 0_downloaded/               ← raw downloads
│   ├── 1_raw/                      ← .rds extracts (afsdb-scoring.rds, afsdb-<iso3c>.rds)
│   └── 2_processed/                ← scoring_global.rds
└── output/                         ← country tables (scoring-<iso3c>.csv) and charts
```

The numbers in the file and folder names show the order of the work: `0_downloaded` (as received), then `1_raw` (your extract), then `2_processed` (calculated results). Add your own scripts in `R/` in the same style (for example `R/4-My_report_tables.R`) and call them from `main.R`.

Each script has a **Settings** block at the top. That is the only part you normally need to change.

### 2.5 Git (optional)

If you use git, **keep the `data` and `output` folders out of it**, because the files are large and are not code. The `.gitignore` of the template already does this:

```
data/
output/
```

---

<a id="sec-3-workflow-download-extract-analyse"></a>

## 3. Workflow: download, extract, analyse

This is the general one-country workflow of the data template. It is not part of `main.R` in this project (see the [L1 scoring workflow](#sec-scoring-workflow)). The download script is the same: Step 1 here is Step 0 in `main.R`.

| Step | Script | What it does | How often | Output |
|---|---|---|---|---|
| 1. Download | `R/0-Download_DB.R` | Downloads the four files from the platform | Once, then only when you want the latest data | `data/0_downloaded/` |
| 2. Extract | `R/1-ETL.R` | Takes only the data you need and saves it as `.rds` | Once for each country or report | `data/1_raw/*.rds` |
| 3. Analyse | `R/2-Analysis.R` | Loads the `.rds` and does your analysis | Whenever you work | `output/` (the example chart) |

### Step 1. Download the database

`R/0-Download_DB.R` fetches four files from the AFS Data Platform and saves them in `data/0_downloaded/`. If a download fails, the script stops with a message that lists the failed downloads, so that Step 2 does not run on missing or old files.

| File | Format | What it is |
|---|---|---|
| `exp_stg_long_tbl_merged.parquet` | parquet | The database: all operational indicator values (about 22 MB) |
| `dim_ref_scope_country_tbl.csv` | CSV | The country table, built on FAO NOCS. **The only source you should use for country names and categories.** |
| `dim_ref_scope_region_tbl.parquet` | parquet | The region table: region types and which areas belong to them |
| `cfg_stage_tbl.csv` | CSV | The indicator framework (the structure of the indicators) |

Things to know:

- **No login is needed.** The links are public.
- **Running Step 1 again updates your files to the latest version.** The code overwrites existing files (`overwrite = TRUE`). Run it when you start a new report or when you know the platform has been updated (see [Section 6](#sec-6-updating-and-versions)).
- **An interrupted download leaves no broken file.** The code first saves to a temporary `.part` file and only moves it into place when the download is complete. It retries automatically on network errors.
- A progress bar shows the size, the speed and the time remaining.

<a id="sec-step-2-extract-your-data-and-save-it-as-rds"></a>

### Step 2. Extract your data and save it as `.rds`

#### How reading the database works

The database file is read with `arrow::open_dataset()`. This does **not** load the data into memory. It only opens the file, a bit like opening a SQLite database. You then describe what you want with `filter()` and `select()`, and nothing is read until you call **`collect()`**.

```r
library(arrow)
library(tidyverse)

stg_db <- open_dataset("data/0_downloaded/exp_stg_long_tbl_merged.parquet")  # nothing loaded yet

df <- stg_db |>
  filter(afs_m49_code == "152") |>   # describe what you want
  collect()                           # only now are the rows read into memory
```

Three habits keep this fast and light:

1. **Filter first**, then `collect()`. Always call `collect()` last.
2. **Select only the columns you need** before `collect()`. The five JSON columns (`GEO`, `TIME_PERIOD`, `SERIES`, `DIMS`, `ATTRS`) are heavy. Leave them out unless you need them.
3. **Never `collect()` the whole table.** It is about 2 GB in memory and can freeze or crash R.

#### How to find the rows you need

Every value in the table is located by three keys:

| To find | Use | Example |
|---|---|---|
| a sub-indicator | `afs_uid` | `"N0013"` (GDP, PPP, World Bank WDI) or `"827"` (Agriculture value added share of GDP) |
| a country or region | `afs_m49_code` | `"152"` (Chile) |
| a year | `afs_year` | `2020` (a whole number) |

You can find the `afs_uid` of a sub-indicator in `cfg_stage_tbl.csv`. Some IDs look like numbers (`"827"`), but they are text too: always write them in quotes.

> **Why M49 and not names or ISO codes?** We matched the areas in every source to UN M49 codes as far as possible, and `afs_m49_code` is the key we recommend for filtering and joining. Sources differ in how they code regions, so for some regional rows there is no M49 code. For those, use the original `area_ref` (see [Section 5.5](#sec-55-geography)).

The full recipe for a country with its region and the World is in [Recipe 2](#recipe-2-a-country-its-regions-and-the-world).

#### What `R/1-ETL.R` does

The settings at the top of the script:

| Setting | Default | What it means |
|---|---|---|
| `country_m49` | `c("152")` | The M49 code(s) of your country or countries (text). Several are allowed, e.g. `c("152", "032")`. |
| `uid_keep` | `NULL` | `NULL` keeps all sub-indicators; or give a list, e.g. `c("N0013", "827")` |
| `area_ref_extra` | `c("WLD", "LCN")` | Regional rows that have **no** M49 code, by the source's own code in `area_ref` (here World Bank World and Latin America & Caribbean). **`LCN` is right for Chile only.** For another country change it to the World Bank region of that country, or use `character(0)` for none. If you forget, the World Bank regional rows in your extract are for the wrong region, and R does not warn you. (The example chart of Step 3 does not use these rows, but your own analysis of World Bank sub-indicators will.) The script prints only the M49 codes it used, so check the extracted rows as shown in [Section 1](#sec-1-quick-start). See [Recipe 2](#recipe-2-a-country-its-regions-and-the-world). |
| `json_cols_drop` | `GEO`, `TIME_PERIOD`, `SERIES`, `ATTRS` | Heavy JSON columns to leave out. `DIMS` is kept, because it tells apart several rows for the same area and year. **For monthly sub-indicators (for example `N0019`, Food price inflation) remove `"TIME_PERIOD"` from this list and run Step 2 again.** Otherwise you cannot tell the months apart (see [Recipe 5](#recipe-5-text-values-and-extra-dimensions)). |
| `file_loc` | `data/0_downloaded/...` | Where the downloaded files are (Step 1). You do not normally change it. |

Then the script:

1. reads the three reference tables (the CSV files with every column as text, see [Section 5.6](#sec-56-the-country-table-dim_area));
2. looks up the country's groups in the country table: intermediate region (if any), sub-region, region and World;
3. filters the database for these areas (plus `area_ref_extra`) and only then calls `collect()`. This is the only table that is filtered;
4. saves the filtered database and the three reference tables in one compressed `.rds` file.

For Chile with all sub-indicators this takes a few seconds and gives about 52,000 rows (11 MB in memory, under 1 MB on disk).

#### What the `.rds` file contains

The extract is one `.rds` file that holds a **list**. The data and the reference tables travel together, so the file is self-contained.

| Element | What it is |
|---|---|
| `stg_df` | The rows you extracted from the database (filtered) |
| `dim_area` | The country table (names, M49 groups, classifications), as downloaded |
| `dim_region` | The region table, as downloaded |
| `cfg_stage_tbl` | The indicator framework, as downloaded |

Notes:

- **The file is compressed** (`compress = "gz"`). `write_rds()` does not compress by default, and an uncompressed file is many times larger.
- **The file name is `afsdb-<iso3c>.rds`**, for example `afsdb-CHL.rds`. With several countries the codes are joined, for example `afsdb-ARG_CHL.rds`. Running Step 2 again for the same countries replaces the file. Only `stg_df` is filtered; the other three tables are saved as downloaded.
- **The data version is in `stg_df`.** The columns `afs_source_updated_at` and `afs_source_ingested_at` tell you when the data was updated and loaded (see [5.10](#sec-510-data-freshness)). The latest `afs_source_ingested_at` is the best date to put in a report footnote:

  ```r
  as.Date(max(dat$stg_df$afs_source_ingested_at, na.rm = TRUE))
  ```
- You only need to extract **once**. Next time, start from the `.rds` file.

### Step 3. Analyse

`R/2-Analysis.R` is a short worked example. It loads the `.rds` of your country and draws **a chart** (`output/chart_<afs_uid>_<iso3c>.png`): one sub-indicator over time, the country against its regions and the World. The default is `827`, Agriculture value added share of GDP.

The chart keeps the rows that have a value and an M49 code (`afs_m49_code`): the country, its regions and the World. Rows with the source's own region codes, such as World Bank `WLD`, are not in the chart.

Change `iso3c` and `uid` at the top to use another country or sub-indicator. `iso3c` must match the name of the `.rds` file: if you extracted several countries in Step 2, write the joined codes, for example `iso3c <- "ARG_CHL"`. To load an extract yourself:

```r
dat <- read_rds("data/1_raw/afsdb-CHL.rds")

stg_df        <- dat$stg_df
dim_area      <- dat$dim_area
dim_region    <- dat$dim_region
cfg_stage_tbl <- dat$cfg_stage_tbl
```

From here, the recipes in Section 4 show common tasks.

---

<a id="sec-4-recipes"></a>

## 4. Recipes

These recipes follow the typical report workflow. Each one is short and can be adapted. The code is a starting point. Adjust the codes and names to your case. All recipes were tested on the data of November 2026.

The recipes assume you have run:

```r
library(arrow)
library(tidyverse)

stg_db     <- open_dataset("data/0_downloaded/exp_stg_long_tbl_merged.parquet")
dim_area   <- read_csv("data/0_downloaded/dim_ref_scope_country_tbl.csv",
                       col_types = cols(.default = col_character())) |>
  mutate(across(c(m49_ldc, m49_lldc, m49_sids), as.logical))
dim_region <- read_parquet("data/0_downloaded/dim_ref_scope_region_tbl.parquet")
cfg_stage_tbl <- read_csv("data/0_downloaded/cfg_stage_tbl.csv",
                          col_types = cols(.default = col_character()))
```

> `cols(.default = col_character())` reads every column as text. This is deliberate: it keeps codes exactly as they are (`"004"` stays `"004"`). The true/false columns are then converted with `as.logical()` (see [Section 5.6](#sec-56-the-country-table-dim_area)). Do **not** write `col_types = "c"`: that only sets the first column to text and lets readr guess the others.
>
> If you start from an `.rds` extract instead, take the tables from it: `dim_area <- dat$dim_area`, `cfg_stage_tbl <- dat$cfg_stage_tbl`, and use `dat$stg_df` in place of `stg_db` (it is already in memory, so `collect()` is not needed).

### Recipe 1: All indicators for one country

Use this when you need everything the platform has for a country.

```r
df <- stg_db |>
  filter(afs_m49_code == "152") |>                  # Chile
  select(-GEO, -TIME_PERIOD, -SERIES, -ATTRS) |>    # leave out heavy JSON columns
  collect()
```

To see what you have got:

```r
glimpse(df)
```

### Recipe 2: A country, its regions and the World

This is the most common task in a country report: the country plus its region(s) and the World, for comparison.

The country table tells you which M49 groups a country belongs to. Use these codes to select the regional rows. (`R/1-ETL.R` does the same.)

```r
# 1. Look up the country's groups in the country table
geo <- dim_area |>
  filter(m49_code == "152") |>
  select(country             = m49_code,
         intermediate_region = m49_intermediate_region_code,
         sub_region          = m49_sub_region_code,
         region              = m49_region_code,
         world               = m49_global_code) |>
  pivot_longer(everything(), names_to = "level", values_to = "afs_m49_code") |>
  filter(!is.na(afs_m49_code))     # the intermediate region is empty for many countries

geo
# level               afs_m49_code
# country             152
# intermediate_region 005   (South America)
# sub_region          419   (Latin America and the Caribbean)
# region              019   (Americas)
# world               001   (World)

# 2. Select the data for these areas (example: one sub-indicator)
df <- stg_db |>
  filter(afs_uid == "827",                # Agriculture value added share of GDP
         afs_m49_code %in% geo$afs_m49_code) |>
  select(afs_m49_code, afs_uid, afs_year, afs_value, value, afs_unit, DIMS) |>
  collect() |>
  left_join(geo, by = "afs_m49_code")     # adds a "level" column for easy grouping
```

`DIMS` is selected on purpose: Recipes 4 and 5 use it. The data frame `df` made here is the one that Recipes 4 and 6 continue with.

Things to know:

- **Not every source provides regional values with an M49 code.** FAOSTAT and UN SDG data mostly do. Other sources, such as the World Bank, use their own codes: their regional rows have an **empty** `afs_m49_code`, and the code is in `area_ref` (`WLD` for the World, `LCN` for Latin America & Caribbean, and so on). The M49 rows for regions still exist for these sub-indicators, but they are empty (see [the skeleton](#the-table-is-a-complete-skeleton)). In that case select by `area_ref`:

  ```r
  df_wb <- stg_db |>
    filter(afs_uid == "N0013",                              # GDP, PPP (World Bank)
           afs_m49_code == "152" | area_ref %in% c("LCN", "WLD")) |>
    select(afs_m49_code, area_ref, area_name, afs_year, afs_value) |>
    collect()
  ```

  To see which codes exist in a source, run `stg_db |> filter(afs_uid == "N0013") |> distinct(area_ref, area_name) |> collect()`. The World Bank alone has about 50 regional and income-group codes.
- **Choose the right World Bank region for your country.** The country table has no World Bank region, only the income group (`wb_income_group`). Find the region of your country in the World Bank country list, and pick its code from the `distinct(area_ref, area_name)` list above (for Chile: `LCN`). Put it in `area_ref_extra` in `R/1-ETL.R`. The default `LCN` is wrong for a country in another region.
- **The same region name can mean different groups of countries in different sources.** The World Bank's "Latin America & Caribbean" is not exactly the UN M49 group. When you compare a country with a region in a report, say in a footnote which source and definition the region comes from.

### Recipe 3: Find sub-indicators and pull them by `afs_uid`

Use the framework table to find the sub-indicators for a topic, then take the data by `afs_uid`.

```r
# 1. Search the framework (here: by a word in the theme name)
found <- cfg_stage_tbl |>
  filter(str_detect(afs_theme_name, regex("water", ignore_case = TRUE)),
         status %in% c("ACTIVE", "REVIEW"),  # DRAFT and INACTIVE have no data in the database
         !is.na(afs_subindicator_name)) |>   # skip rows that are only structure
  distinct(afs_id, afs_uid, afs_indicator_name, afs_subindicator_name) |>
  arrange(afs_id)             # afs_id is for ordering only

# 2. Pull the data for them
df <- stg_db |>
  filter(afs_uid %in% found$afs_uid,
         afs_m49_code == "152") |>
  select(-GEO, -TIME_PERIOD, -SERIES, -ATTRS) |>
  collect()
```

Use `afs_uid` as the key. Do **not** use `afs_id` as a key: it is built from the codes at each level of the framework and may change over time.

The framework also has rows that only describe the structure (for example a subtheme with no sub-indicator yet, such as `afs_uid` `"E005"` or `"N"`). They have an empty `afs_subindicator_name` and no data, which is why the filter above leaves them out. Sub-indicators with status `DRAFT` or `INACTIVE` are in the framework, but not in the database (see [5.8](#sec-58-the-indicator-framework-cfg_stage_tbl)). You can also search `afs_indicator_name` or `afs_subindicator_name` in the same way.

### Recipe 4: The latest value and the time series

The table contains a row for every country, sub-indicator and year, including those without data. A report usually needs "the latest available value" and sometimes the series over time.

This recipe continues from `df` of [Recipe 2](#recipe-2-a-country-its-regions-and-the-world) (or any data frame with the same columns).

> **Check first that there is one row per area and year.** If a sub-indicator has several (dimensions in `DIMS`, or months), `slice_max(..., with_ties = FALSE)` keeps just one of them, **without any message**, and the "latest value" can be the wrong series. Run this check, and if it returns rows, filter to one series first ([Recipe 5](#recipe-5-text-values-and-extra-dimensions)):
>
> ```r
> df |> filter(!is.na(afs_value)) |> count(afs_uid, afs_m49_code, afs_year) |> filter(n > 1)
> ```

```r
# Keep only rows that have a value (afs_year is already a whole number)
has_value <- df |>
  filter(!is.na(afs_value))

# The latest available value for each sub-indicator and area.
# DIMS is in the grouping, so that each series (sex, age, ...) keeps its own latest value.
latest <- has_value |>
  group_by(afs_uid, afs_m49_code, DIMS) |>
  slice_max(afs_year, n = 1, with_ties = FALSE) |>
  ungroup()

# The time series since 2010
series <- has_value |>
  filter(afs_year >= 2010)
```

### Recipe 5: Text values and extra dimensions

**Values such as `<2.5`.** Some sources report values as text. In that case `afs_value` is empty, but the original text is kept in `value`. There are three situations:

| `afs_value` | `value` | Meaning |
|---|---|---|
| a number | the same number as text | a normal value |
| empty | text (for example `<2.5`) | a value that is not a plain number; **you decide how to treat it** |
| empty | empty | no data |

```r
non_numeric <- df |>
  filter(is.na(afs_value), !is.na(value), value != "") |>
  distinct(afs_uid, value)
```

For Chile this finds, for example, `<2.5` (Prevalence of undernourishment, `128`), `Yes` / `No` answers, and `NaN`. Treat `NaN` as no data.

**Several rows for the same area and year.** Some sub-indicators have more than one row for the same country and year. There are two reasons:

1. **Dimensions** (sex, age group, food group, income quintile and so on), stored in the `DIMS` column as JSON. For example, `397` (Energy apparent intake) has 11 rows per year for Chile: national, urban and rural, five income quintiles, and three areas of the country.
2. **Periods shorter than a year**, such as months. These are in `TIME_PERIOD`, and `DIMS` is empty (`{}`). For example, `N0019` (Food price inflation) has one row per month. Because `afs_year` uses the year only, all twelve months share the same `afs_year`.

Look at what the dimensions look like for your sub-indicator, then turn them into columns:

```r
# Collect DIMS together with the other columns you need
df <- stg_db |>
  filter(afs_uid == "397", afs_m49_code == "152") |>
  select(afs_m49_code, afs_uid, afs_year, afs_value, value, DIMS) |>
  collect()

df |> distinct(DIMS)           # have a look first

# Turn DIMS into columns (the parsing is only done on the distinct values).
# Empty rows of the skeleton have DIMS = NA, and rows without dimensions "{}";
# both are skipped.
dims_lookup <- df |>
  filter(!is.na(DIMS), DIMS != "{}") |>
  distinct(DIMS) |>
  mutate(parsed = map(DIMS, jsonlite::fromJSON)) |>
  unnest_wider(parsed)

df <- left_join(df, dims_lookup, by = "DIMS")

# Then keep the series you want, e.g. the national value
df |> filter(geographic_level == "National")
```

`TIME_PERIOD` can be read in the same way (`map(TIME_PERIOD, jsonlite::fromJSON)`), but remember to keep it in the extract: `R/1-ETL.R` leaves it out by default. Remove `"TIME_PERIOD"` from `json_cols_drop` and run Step 2 again (see [Step 2](#sec-step-2-extract-your-data-and-save-it-as-rds)).

Always filter to the one series you want (for example one sex, one age group or one month) before you plot or summarise, or you will mix several series into one.

### Recipe 6: A first chart

A simple chart of a country against its region and the World. This continues from `df` of [Recipe 2](#recipe-2-a-country-its-regions-and-the-world), with one series per area and year (see the check in Recipe 4). A short version for the `.rds` extract is in `R/2-Analysis.R`.

```r
df |>
  filter(!is.na(afs_value)) |>
  ggplot(aes(afs_year, afs_value, colour = level)) +
  geom_line() +
  geom_point() +
  labs(x = NULL, y = "Value", colour = NULL,
       title = "Country compared with its region and the World")
```

Use the names from `dim_area` (`short_name_en`) for country labels and `region_name` from `dim_region` for regions, not `area_name` from the source.

### Checklist before the report

After the analysis and before you write the numbers into a report, check:

| Check | What to do |
|---|---|
| **Source** | Which source does each sub-indicator come from? See `afs_source_code` (for example `faostat_qcl`, `wb_wdi`, `unstats_sdg`) and quote it. |
| **One series** | One row per area and year? Run the check in [Recipe 4](#recipe-4-the-latest-value-and-the-time-series). Name the series you chose (sex, age group, month, ...). |
| **Regions** | Which definition of the region did you use? The World Bank's "Latin America & Caribbean" (`LCN`) is not the same group of countries as M49 `419`. Say it in a footnote. Check that `area_ref_extra` in `R/1-ETL.R` is right for your country. |
| **Units** | Is `afs_unit` the same for all areas and sources you compare? The same unit can be written differently (`%` and `PERCENT`, `T` and `t`). |
| **Values that are not numbers** | Did you look at `value` where `afs_value` is empty (`<2.5`, `Yes` / `No`, `NaN`)? Decide and say how you treated them ([Recipe 5](#recipe-5-text-values-and-extra-dimensions)). |
| **Flags** | What does `afs_flag` say about the values you use (for example estimated or provisional)? The codes are defined by each source. |
| **Years** | `afs_year` is the last year of a period. Is the latest year the same for the country and the regions you compare? Say it if not. |
| **Data date** | Put the date of the data in the footnote: the latest `afs_source_ingested_at` ([Step 2](#sec-step-2-extract-your-data-and-save-it-as-rds)). |

---

<a id="sec-5-data-reference"></a>

## 5. Data reference

### 5.1 The golden rule

| To identify | Use this column | Notes |
|---|---|---|
| a sub-indicator | `afs_uid` | Unique ID. Use it as the key in all your work. |
| a country or region | `afs_m49_code` | UN M49 code, stored as text |
| a year | `afs_year` | The cleaned year (a whole number) |

A data point is located by `afs_m49_code` + `afs_uid` + `afs_year`. For some sub-indicators these three are not enough, because there are several rows per year (by dimension in `DIMS`, or by month in `TIME_PERIOD`; see [Recipe 5](#recipe-5-text-values-and-extra-dimensions)).

Columns that start with `afs_` were added by the platform to standardise the data. All other columns are the original fields from the source.

<a id="sec-52-the-database-table"></a>

### 5.2 The database table

The database table (`exp_stg_long_tbl_merged.parquet`) is a single long table. It is already joined with the indicator framework and the country information. Its columns fall into six groups. The three keys are in group 1 and appear again in the group they belong to (`afs_m49_code` in Geography, `afs_year` in Time):

| Group | Columns | Notes |
|---|---|---|
| 1. References | `afs_m49_code`, `afs_uid`, `afs_year` | The three keys |
| 2. Geography | `afs_m49_code`, `afs_area_name`, `afs_iso3c`, `area_ref`, `area_name`, `GEO` | See [5.5](#sec-55-geography) |
| 3. Time | `afs_year`, `TIME_PERIOD` | See [5.4](#sec-54-time) |
| 4. Data | `afs_value`, `value`, `afs_unit`, `afs_flag`, `SERIES`, `DIMS`, `ATTRS` | See [5.3](#sec-53-values-units-and-flags) |
| 5. Log | `afs_source_code`, `afs_source_updated_at`, `afs_source_ingested_at` | Which source the data comes from (for example `faostat_qcl`, `wb_wdi`, `unstats_sdg`) and when it was updated and loaded. See [5.10](#sec-510-data-freshness). |
| 6. Indicator framework | `afs_id`, `afs_outcome_code` … `afs_subindicator_name` | The same as in the framework table, joined by `afs_uid` |

The column types: `afs_year` is a whole number (integer), `afs_value` is a number (double), `afs_source_ingested_at` is a date-time, and all other columns are text.

#### The table is a complete skeleton

The table contains **every combination** of area, sub-indicator and year from 2010 to the current year, for the 248 countries and areas of the country table **and** the 30 M49 regions (World, regions, sub-regions and intermediate regions). A row with no value means the data is **not available**. This lets you tell the difference between:

- **missing data**: the row exists, the value is empty; and
- **not in the table**: there is no such row at all.

So you will see many empty rows (more than half of the table). This is normal. It shows that the indicator exists but has no data for that area and year. In an empty row only the keys, the area name and the framework columns are filled; `value`, `afs_source_code` and the JSON columns are empty (`NA`). To work only with real values, filter with `!is.na(afs_value)` (see Recipe 4).

Rows from a source that are **outside** the skeleton are kept as well: regional rows without an M49 code (such as World Bank `WLD`), and a few years after the current year (two FAOSTAT sources, `faostat_gt` and `faostat_wcad`, have years from 2030 onwards). Filter on `afs_year` if you do not want them.

<a id="sec-53-values-units-and-flags"></a>

### 5.3 Values, units and flags

| Column | What it is |
|---|---|
| `value` | The **original** value, as text, exactly as in the source |
| `afs_value` | The value converted to a number. It is `NA` when the original cannot be converted (for example `<2.5` or `>95`). |
| `afs_unit` | The unit of the value, taken from the source. It is written as the source writes it, so the same unit can look different between sources (for example `%` and `PERCENT`, `T` and `t`). |
| `afs_flag` | The quality or status flag of the value, taken from the source. Flag codes are defined by each source (for example FAOSTAT `A` official, `E` estimated). A few sources give a JSON text instead, such as `{"import":"A","export":"A"}`. |

Use `afs_value` for calculations. If it is empty, check `value` before you decide that the data is missing (see Recipe 5).

<a id="sec-54-time"></a>

### 5.4 Time

| Column | What it is |
|---|---|
| `afs_year` | The cleaned year, as a whole number. For a period, the **latest** year is used (for example 2010–2011 becomes 2011). For data by month, all months of a year share the same `afs_year`. |
| `TIME_PERIOD` | The original time information (JSON), for example `{"months":"August","months_code":"7008","year":"2010",...}` |

<a id="sec-55-geography"></a>

### 5.5 Geography

| Column | What it is |
|---|---|
| `afs_m49_code` | The geographical key. **Use this to filter and join.** |
| `afs_area_name` | The standard name (based on FAO NOCS) |
| `afs_iso3c` | The standard ISO3 code |
| `area_ref`, `area_name` | The **original** area code and name from the source. They were used to match to M49 or ISO3. If `afs_m49_code` or `afs_iso3c` is empty, look here for the original information. |
| `GEO` | More geographical detail from the source (JSON) |

**Regional aggregates are in the table.** The table holds countries, but also regions and the World, as published by the sources. You can use them for comparison. If you only want countries, filter with the country table:

```r
countries <- dim_area$m49_code

df_countries <- df |>
  filter(afs_m49_code %in% countries)
```

**Sources define regions differently.** In FAOSTAT data the regional codes mostly follow M49. Other sources (for example the World Bank) use their own codes (such as `LCN` or `WLD`), and their regional rows have no M49 code (`afs_m49_code` is empty). The platform keeps the original code and name in `area_ref` and `area_name` for these cases. **Always filter by M49 code first; if the area you need has none, use the original code** (see Recipe 2).

<a id="sec-56-the-country-table-dim_area"></a>

### 5.6 The country table (`dim_area`)

`dim_ref_scope_country_tbl.csv` is the reference table for countries. It is built on FAO NOCS and UN M49.

- **Scope:** areas that have both an ISO3 code and a UN M49 code, **248 areas** in total. In practice FAO Member States take priority.
- **Use it for:** standard names, M49 groupings and classifications. It is the only source you should use for country names and categories.

Its columns:

| Group | Columns | Notes |
|---|---|---|
| Identification | `id`, `list_name`, `membership_date`, `category` | `id` is the record number in FAO NOCS (not needed for analysis). `list_name` is the name used in alphabetical lists (the same as `list_name_en`). `membership_date` is the date the country joined FAO (empty for non-members). `category` is the FAO status: `FAO MEMBER NATION` (193), `FAO ASSOCIATE MEMBER` (2), `NON FAO MEMBER` (3) or `TERRITORY` (50). Use `category == "FAO MEMBER NATION"` to keep only Member Nations. |
| Codes | `iso2c`, `iso3c`, `m49_code`, `m49_num` | `m49_code` is the key (text); `m49_num` is the same code as a number |
| M49 hierarchy | `m49_intermediate_region_*`, `m49_sub_region_*`, `m49_region_*`, `m49_global_*` | Each level has a `_code` (text), a `_num` (number) and a `_name`. These tell you which groups the country belongs to. The intermediate region is empty for many countries. |
| UN classifications | `m49_ldc`, `m49_lldc`, `m49_sids` | Least Developed Countries, Landlocked Developing Countries, Small Island Developing States (true / false) |
| Income group | `wb_income_group` | World Bank income group |
| Names | `short_name_en`, `list_name_en`, `full_name_en`, `adjective_inhabitant_en` | Name versions defined by NOCS. Use **`short_name_en`** in charts, tables and running text (e.g. "Chile"). Use `full_name_en` only where the formal name is needed (e.g. "the Republic of Chile"). `list_name_en` is for sorted lists, and `adjective_inhabitant_en` gives "Chilean". |
| Other information | `capital_city_en`, `currency_name_en`, `currency_symbol_en`, `currency_iso3c`, `notes_en` | |
| Codes in other systems | `faostat`, `undp`, `gaulcode` | Codes of the same area in FAOSTAT, UNDP and GAUL. These help you to match other data. |

**Read the codes as text.** If you let R guess the column types, codes may lose their leading zeros or turn into numbers. Read every column as text, then convert the true/false columns (`m49_ldc`, `m49_lldc`, `m49_sids`) before you use them:

```r
dim_area <- read_csv("data/0_downloaded/dim_ref_scope_country_tbl.csv",
                     col_types = cols(.default = col_character())) |>
  mutate(across(c(m49_ldc, m49_lldc, m49_sids), as.logical))
```

In an `.rds` extract made by `R/1-ETL.R`, `dim_area` is saved as read here: every column is text. Convert the columns you need, for example `as.numeric(m49_num)` or `as.logical(m49_sids)`.

### 5.7 The region table (`dim_region`)

`dim_ref_scope_region_tbl.parquet` describes the different region types and their hierarchy: what sits above and below each region.

It has 30 rows, one for each M49 region:

| `region_type` | Rows | Examples |
|---|---|---|
| `world` | 1 | `001` World |
| `region` | 5 | `002` Africa, `019` Americas, `142` Asia, `150` Europe, `009` Oceania |
| `sub_region` | 17 | `419` Latin America and the Caribbean, `202` Sub-Saharan Africa |
| `intermediate_region` | 7 | `005` South America, `029` Caribbean, `011` Western Africa |

| Column | What it is |
|---|---|
| `region_type` | The level of the region: `world`, `region`, `sub_region` or `intermediate_region` |
| `region_code`, `region_num`, `region_name` | The code (text), the number and the name of the region |
| `countries_m49_code` | The M49 codes of the countries in the region |
| `intermediate_regions_m49_code` | The M49 codes of the intermediate regions linked to the region |
| `sub_regions_m49_code` | The M49 codes of the sub-regions linked to the region |
| `regions_m49_code` | The M49 codes of the regions linked to the region |

The four `*_m49_code` columns link each region to **every level**, both up and down. For a level below the region they hold its **members**; for a level above, its **parent**; and for its own level, the region itself. For example, for `419` Latin America and the Caribbean (a sub-region):

| Column | Codes | Meaning |
|---|---|---|
| `countries_m49_code` | 52 countries | members |
| `intermediate_regions_m49_code` | `005`, `013`, `029` | members (South America, Central America, Caribbean) |
| `sub_regions_m49_code` | `419` | itself |
| `regions_m49_code` | `019` | parent (Americas) |

The last four columns hold **lists** (one cell holds several codes). To see all the countries in a region, unnest the list:

```r
dim_region |> count(region_type)               # which region types exist

dim_region |>
  filter(region_code == "419") |>              # example: Latin America and the Caribbean
  select(region_name, countries_m49_code) |>
  unnest(countries_m49_code)
```

<a id="sec-58-the-indicator-framework-cfg_stage_tbl"></a>

### 5.8 The indicator framework (`cfg_stage_tbl`)

The framework is hierarchical:

```
Outcome → Theme → Subtheme → Indicator → Sub-indicator
```

- `afs_uid` is the unique ID of each sub-indicator. **Use it as the key.**
- `afs_id` is a joint code built from the codes at each level. The numbers inside it set the display order. **Use it for sorting only.** It may change over time.
- Each level has a code and a name (`afs_outcome_code`, `afs_outcome_name`, and so on down to `afs_subindicator_code`, `afs_subindicator_name`).

Its columns:

| Column | What it is |
|---|---|
| `afs_id` | The joint code of the levels, e.g. `OT00TH02ST00IND002SUB001`. For sorting only. |
| `afs_uid` | The unique ID of the sub-indicator. **The key.** |
| `status` | The status of the sub-indicator: `REVIEW`, `DRAFT` or `INACTIVE` (and `ACTIVE` in future) |
| `afs_outcome_*`, `afs_theme_*`, `afs_subtheme_*`, `afs_indicator_*`, `afs_subindicator_*` | Code and name of each level |
| `afs_source_code` | The source of the data (the same codes as in the database) |
| `filter_string`, `pre_process` | How the data is selected from the source. Technical; not needed for analysis. |
| `note` | Notes (empty for now) |

**Not every row of the framework has data.** The database only holds the operational sub-indicators: at the moment, the 560 with status `REVIEW`. Sub-indicators with status `DRAFT` or `INACTIVE` are in the framework but not in the database. Some rows only describe the structure (for example a subtheme with no sub-indicator yet); they have an empty `afs_subindicator_name`, and placeholder IDs such as `"N"` can appear on several rows. To list the sub-indicators that have data:

```r
cfg_stage_tbl |> filter(status %in% c("ACTIVE", "REVIEW"), !is.na(afs_subindicator_name))
```

### 5.9 The JSON columns

Sources differ in structure. To keep a common table, the original information is stored in five JSON columns. A column with no content holds an empty JSON object (`{}`), not `NA`, so the structure is always the same.

| Column | Contains | Example |
|---|---|---|
| `GEO` | The original geographical information | |
| `TIME_PERIOD` | The original time information | |
| `SERIES` | Fields used to locate the data in the original dataset (not the data itself) | FAOSTAT QCL: `item_code`, `item_name`, `element_code`, `element_name` |
| `DIMS` | The dimensions of the data | sex, age, food group |
| `ATTRS` | Attributes and notes from the source | unit, source, note |

These columns are large, so leave them out when you extract unless you need them. To read them, see Recipe 5.

<a id="sec-510-data-freshness"></a>

### 5.10 Data freshness

Two columns tell you when the data was loaded: `afs_source_updated_at` (when the source last updated, as text in the form month/day/year, e.g. `9/17/2026`) and `afs_source_ingested_at` (when it was loaded into the platform, a date-time). Both are empty in the empty rows of the skeleton, so use `na.rm = TRUE`:

```r
# When was the platform last loaded?
stg_db |>
  summarise(latest_ingested = max(afs_source_ingested_at, na.rm = TRUE)) |>
  collect()

# When did each source last update?
stg_db |>
  filter(!is.na(afs_source_code)) |>
  distinct(afs_source_code, afs_source_updated_at) |>
  collect() |>
  mutate(afs_source_updated_at = mdy(afs_source_updated_at))
```

---

<a id="sec-6-updating-and-versions"></a>

## 6. Updating the data

**You always get the latest version.** The download links point to the current version of the data, and there is no download of earlier versions. When you run Step 1, you replace the files in `data/0_downloaded/` with the latest ones.

**When to update**

- when you start a new report, or
- when you know the platform has been updated.

After you update, run Step 2 again to make a new `.rds` extract.

**Keep your reports reproducible.** The data changes when the platform is updated, so a report you build today may not give the same numbers after an update. The version of the data is in `stg_df` itself (`afs_source_updated_at`, `afs_source_ingested_at`). Note the date in the report (for example the latest `afs_source_ingested_at`). Running Step 2 again for the same country **replaces** `afsdb-<iso3c>.rds`. If you need the numbers of an earlier report later, copy or rename the `.rds` file (for example `afsdb-CHL_2026-11.rds`) before you run Step 2 again.

---

<a id="sec-7-troubleshooting-and-faq"></a>

## 7. Troubleshooting and FAQ

**R says it cannot find a file (`data/0_downloaded/...`).**
The working directory is not the project folder. Close R, open `afsdp-benchmark_scoring.Rproj`, and check with `getwd()`. Also check that Step 1 has been run and that the folder is `0_downloaded`.

**My filter returns zero rows.**
`afs_m49_code` is text. Compare with quotes: `"152"`, not `152`. Check the codes that exist with `distinct(afs_m49_code)`. If you filter on a source's own region code, use `area_ref`.

**R is slow, freezes or runs out of memory.**
You probably loaded too much. Filter before `collect()`, select only the columns you need, and leave out the JSON columns. Close other programs. See [Section 3, Step 2](#sec-step-2-extract-your-data-and-save-it-as-rds).

**The download fails or stops.**
Check your internet connection. Some company networks block or slow large downloads; try again from another network, or ask your IT team. The code retries automatically, and a failed download leaves no partial file. Run Step 1 again.

**`afs_value` is empty, but I think there is a value.**
Look at `value`. It may be text such as `<2.5`. See Recipe 5.

**I get many rows with no value.**
This is normal. The table has a row for every country, sub-indicator and year. Filter with `!is.na(afs_value)` to keep rows with data (see [Section 5.2](#sec-52-the-database-table)).

**I get several rows for the same country, indicator and year.**
The sub-indicator has dimensions (for example sex or age, in `DIMS`) or monthly data (in `TIME_PERIOD`). See Recipe 5, and filter to the series you want.

**Step 2 stops with "Not found in the country table".**
The message lists the code(s) of `country_m49` that are not in the country table. Check them in the country table (`m49_code`). Codes have three digits with leading zeros, as text: `"004"` for Afghanistan, not `"4"` or `4`.

**Step 3 says the file was not found.**
Run Step 2 first, and check that `iso3c` in `R/2-Analysis.R` matches the file name made by Step 2 (`data/1_raw/afsdb-<iso3c>.rds`; for several countries the codes joined with `_`).

**The chart of Step 3 shows only the country, without regions.**
The source of that sub-indicator has no M49 regional values (World Bank data, for example), and the chart only keeps rows with an M49 code. Choose another sub-indicator, or change the filter in `R/2-Analysis.R` to use the source's own regional codes (`area_ref`, Recipe 2).

**The regional values are missing for my country's region.**
The source may not provide regional values, or it may use its own region code. Look at `area_ref` and `area_name` (Recipe 2).

**`m49_sids` (or another true/false column) does not work in a filter.**
All columns of `dim_area` are text. Convert the column with `as.logical()` (Section 5.6).

**Which name should I use for a country?**
Use `short_name_en` from `dim_area` (Section 5.6). Do not use `area_name` from the source, because it differs between sources.

**An `.rds` file is very large.**
Save with `compress = "gz"` (as `R/1-ETL.R` does), and extract only the columns and rows you need. A one-country extract should be under 1 MB.

**A package gives an error or a version warning.**
Update the package (`install.packages("name")`), and check that R meets the minimum version in [Section 2.1](#sec-21-requirements).

---

## Appendix: glossary

| Term | Meaning |
|---|---|
| AFS DP | AFS Data Platform |
| `afs_uid` | The unique ID of a sub-indicator |
| `afs_id` | A joint code of the framework levels. Used for ordering only. |
| `area_ref` | The original area code from the source (for example `WLD`, `LCN`). Use it when `afs_m49_code` is empty. |
| `DIMS` | JSON column with the dimensions of a value (sex, age group, ...). Several rows for the same area and year are told apart by it. |
| `afs_flag` | The quality or status flag of a value, with the codes of the source (for example FAOSTAT `A` official, `E` estimated) |
| `dim_area`, `dim_region` | The country table (names and classifications) and the region table. See "Names: file, object and table" in Section 0. |
| `stg_db`, `stg_df` | The database opened but not loaded (`stg_db`) and the rows loaded into memory (`stg_df`) |
| Sub-indicator | The lowest level of the indicator framework. The level at which data is stored. |
| M49 | The UN statistical classification of countries and regions (UN M49) |
| NOCS | FAO's Names of Countries and Territories, the standard for names and country groups used here |
| SIDS | Small Island Developing States |
| LDC | Least Developed Countries |
| LLDC | Landlocked Developing Countries |
| Parquet | A compressed file format for large tables. It can be read in part, without loading the whole file. |
| RDS | R's file format for saving objects. Used for your extracts. |
| Skeleton | The complete grid of country × sub-indicator × year in the database. A row without a value means the data is not available. |
| Regional aggregate | A row for a region or the World (not a country) |
| `collect()` | The `arrow` / `dplyr` step that reads the described rows into memory |
