# =============================================================================
# Step 1. ETL for scoring: extract every sub-indicator of the L1 scoring list
# for ALL countries, plus each country's baseline / latest value
# =============================================================================
#
# What it does
#   1. Reads the indicator list (input/afs_indicator_list_for_L1_scoring.xlsx).
#      In that file the column "afs_source_code" holds the afs_uid.
#   2. Opens the database WITHOUT loading it and keeps only the rows of those
#      sub-indicators, for every country of the country table, where `value`
#      is not empty.
#   3. For EVERY sub-indicator (directionality -1, 0 and 1), extracts each
#      country's baseline_year / baseline_value and latest_year / latest_value.
#      For directionality 0 this is all we need (no scoring).
#   4. Saves data/1_raw/afsdb-scoring.rds, a list:
#        stg_df, dim_area, cfg_stage_tbl   the extract and reference tables
#        indicator_list                    the indicator list (afs_uid, directionality, target, ...)
#        timeline                          year windows, also used by step 2
#        latest_baseline                   one row per sub-indicator x country
#        log                               status of each sub-indicator: ok / no data /
#                                          skipped (several rows per country and year,
#                                          a warning is given) / error
#
# Functions: R/1-ETL_scoring_funcs.R
# Packages: tidyverse, arrow, readxl
# =============================================================================

library(arrow)
library(tidyverse)
source("R/1-ETL_scoring_funcs.R")


# ---- Settings: change these -------------------------------------------------

indicator_list_file <- "input/afs_indicator_list_for_L1_scoring.xlsx"

file_loc <- list(
  stg_db        = "data/0_downloaded/exp_stg_long_tbl_merged.parquet",
  dim_area      = "data/0_downloaded/dim_ref_scope_country_tbl.csv",
  cfg_stage_tbl = "data/0_downloaded/cfg_stage_tbl.csv"
)

out_file <- "data/1_raw/afsdb-scoring.rds"

timeline <- list(
  # Baseline 2015; if missing, the latest year in 2012-2015
  baseline          = list(start = 2012, end = 2015),
  # Capped at the current year: drops projections (e.g. emissions 2030-2050)
  # and wrong years
  latest            = list(start = 2021, end = as.integer(format(Sys.Date(), "%Y"))),
  # Used for the benchmarks and CSA with a numerical target
  latest_historical = list(start = 2021, end = 2024)
)


# ---- Read the reference tables ----------------------------------------------

missing_files <- c(unlist(file_loc), indicator_list_file)
missing_files <- missing_files[!file.exists(missing_files)]
if (length(missing_files) > 0) {
  stop("File(s) not found: ", paste(missing_files, collapse = ", "),
       "\nRun Step 0 (download) first, and open the .Rproj of this folder.")
}

# All columns as text, so that M49 codes keep their leading zeros
dim_area      <- read_csv(file_loc$dim_area,      col_types = cols(.default = col_character()))
cfg_stage_tbl <- read_csv(file_loc$cfg_stage_tbl, col_types = cols(.default = col_character()))

indicator_list <- read_indicator_list(indicator_list_file)
uid_keep       <- indicator_list$afs_uid

unknown <- setdiff(uid_keep, cfg_stage_tbl$afs_uid)
if (length(unknown) > 0) {
  stop("afs_uid not found in the indicator framework: ", paste(unknown, collapse = ", "))
}


# ---- Query the database, then collect ---------------------------------------

stg_df <- open_dataset(file_loc$stg_db) |>
  filter(afs_uid %in% uid_keep,
         afs_m49_code %in% dim_area$m49_code,
         !is.na(value)) |>
  # DIMS and TIME_PERIOD are kept: they explain several rows per area and year
  select(-any_of(c("GEO", "SERIES", "ATTRS"))) |>
  collect()


# ---- Baseline / latest for every sub-indicator ------------------------------

lb <- run_latest_baseline(stg_df, indicator_list, timeline)

# skipped: several rows per country and year (filter by DIMS / TIME_PERIOD first)
count(lb$log, directionality, status)
filter(lb$log, status %in% c("skipped", "error"))


# ---- Save the extract -------------------------------------------------------

dir.create(dirname(out_file), recursive = TRUE, showWarnings = FALSE)
write_rds(
  list(
    stg_df          = stg_df,
    dim_area        = dim_area,
    cfg_stage_tbl   = cfg_stage_tbl,
    indicator_list  = indicator_list,
    timeline        = timeline,
    latest_baseline = lb$latest_baseline,
    log             = lb$log
  ),
  out_file, compress = "gz"
)

message(sprintf("Extracted %s rows for %d sub-indicator(s). Saved: %s",
                format(nrow(stg_df), big.mark = ","), length(uid_keep), out_file))
