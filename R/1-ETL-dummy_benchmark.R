# =============================================================================
# Step 2 (benchmark). ETL: extract the example sub-indicators for ALL countries
# =============================================================================
#
# What it does
#   1. Opens the database WITHOUT loading it and keeps only the rows of the
#      chosen sub-indicators, for every country/area of the country table.
#      Regional and World aggregates published by the sources are left out:
#      benchmarks are computed from country values only.
#   2. Saves data/1_raw/afsdb-dummy_benchmark.rds with three tables:
#      stg_df (the filtered database), dim_area, cfg_stage_tbl.
#
# Unlike R/1-ETL.R (one country and its regions), a benchmark needs every
# member of a reference group, so no country filter is applied here.
#
# When to run it
#   After Step 1 has downloaded new data, or when uid_keep changes.
#
# Packages: tidyverse, arrow
# =============================================================================

library(arrow)
library(tidyverse)


# ---- Settings: change these -------------------------------------------------

# Sub-indicators to extract (afs_uid, from cfg_stage_tbl.csv). They are TEXT.
#   "2"   Value of agricultural production (Int. $) per area of agricultural land
#   "659" Prevalence of unaffordability (PUA)
uid_keep <- c("2", "659")

file_loc <- list(
  stg_db        = "data/0_downloaded/exp_stg_long_tbl_merged.parquet",
  dim_area      = "data/0_downloaded/dim_ref_scope_country_tbl.csv",
  cfg_stage_tbl = "data/0_downloaded/cfg_stage_tbl.csv"
)

out_file <- "data/1_raw/afsdb-dummy_benchmark.rds"


# ---- Read the reference tables ----------------------------------------------

missing_files <- unlist(file_loc)[!file.exists(unlist(file_loc))]
if (length(missing_files) > 0) {
  stop("File(s) not found: ", paste(missing_files, collapse = ", "),
       "\nRun Step 1 (download) first, and open the .Rproj of this folder.")
}

# All columns as text, so that M49 codes keep their leading zeros
dim_area      <- read_csv(file_loc$dim_area,      col_types = cols(.default = col_character()))
cfg_stage_tbl <- read_csv(file_loc$cfg_stage_tbl, col_types = cols(.default = col_character()))

unknown <- setdiff(uid_keep, cfg_stage_tbl$afs_uid)
if (length(unknown) > 0) {
  stop("afs_uid not found in the indicator framework: ", paste(unknown, collapse = ", "))
}


# ---- Query the database, then collect ---------------------------------------

country_codes <- dim_area$m49_code

stg_df <- open_dataset(file_loc$stg_db) |>
  filter(afs_uid %in% uid_keep,
         afs_m49_code %in% country_codes) |>
  # DIMS and TIME_PERIOD are kept: they explain several rows per area and year
  select(-any_of(c("GEO", "SERIES", "ATTRS"))) |>
  collect()

no_data <- setdiff(uid_keep, unique(stg_df$afs_uid[!is.na(stg_df$afs_value)]))
if (length(no_data) > 0) {
  warning("No numeric data for afs_uid: ", paste(no_data, collapse = ", "))
}


# ---- Save the extract -------------------------------------------------------

dir.create(dirname(out_file), recursive = TRUE, showWarnings = FALSE)
write_rds(list(stg_df = stg_df, dim_area = dim_area, cfg_stage_tbl = cfg_stage_tbl),
          out_file, compress = "gz")

message(sprintf("Extracted %s rows for %d sub-indicator(s). Saved: %s",
                format(nrow(stg_df), big.mark = ","), length(uid_keep), out_file))
