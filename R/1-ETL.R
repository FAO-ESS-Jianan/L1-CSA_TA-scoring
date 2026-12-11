# =============================================================================
# Step 2. Extract (ETL): take only what you need and save it as .rds
# =============================================================================
#
# What it does
#   1. Finds your country and its M49 groups (intermediate region, sub-region,
#      region, World) in the country table.
#   2. Opens the database WITHOUT loading it, filters the rows of your
#      country and its groups, and only then collect()s them into memory.
#   3. Saves one compressed .rds file in data/1_raw/ with four tables:
#      stg_df (the filtered database), dim_area, dim_region, cfg_stage_tbl
#      (the last three are saved as they are, not filtered).
#
# When to run it
#   Once for each country (or report), and again after Step 1 has downloaded
#   new data. Your analysis then starts from the .rds file.
#
# Why not load everything?
#   The parquet file is about 22 MB, but the full table is about 2 GB in
#   memory. Filter first, collect() last.
#
# Packages: tidyverse, arrow
# =============================================================================

library(arrow)
library(tidyverse)


# ---- 1. Settings: change these ----------------------------------------------

# M49 code(s) of your country or countries. They are TEXT: write "152", not 152.
# Look them up in data/0_downloaded/dim_ref_scope_country_tbl.csv (m49_code).
# Several countries are allowed, e.g. c("152", "032").
country_m49 <- c("152")   # Chile

# Sub-indicators to keep (afs_uid, from cfg_stage_tbl.csv).
# NULL keeps all of them, e.g. c("N0013", "128", "827") keeps only those.
uid_keep <- NULL

# Regional rows that have NO M49 code, identified by the source's own code
# (column area_ref). World Bank data, for example, uses "WLD" for the World
# and "LCN" for Latin America & Caribbean. Use character(0) to keep none.
# To see the codes of a source: distinct(area_ref, area_name) on the database.
area_ref_extra <- c("WLD", "LCN")

# Heavy JSON columns to leave out. DIMS is kept by default because it tells
# apart several rows of the same area and year (sex, age, ...).
json_cols_drop <- c("GEO", "TIME_PERIOD", "SERIES", "ATTRS")

# Where the downloaded files are (Step 1)
file_loc <- list(
  stg_db        = "data/0_downloaded/exp_stg_long_tbl_merged.parquet",
  dim_area      = "data/0_downloaded/dim_ref_scope_country_tbl.csv",
  dim_region    = "data/0_downloaded/dim_ref_scope_region_tbl.parquet",
  cfg_stage_tbl = "data/0_downloaded/cfg_stage_tbl.csv"
)

# Where the extract is saved: data/1_raw/afsdb-<iso3c>.rds (e.g. afsdb-CHL.rds)
out_dir <- "data/1_raw"


# ---- 2. Read the reference tables -------------------------------------------

missing_files <- unlist(file_loc)[!file.exists(unlist(file_loc))]
if (length(missing_files) > 0) {
  stop("File(s) not found: ", paste(missing_files, collapse = ", "),
       "\nRun Step 1 (download) first, and open the project from afsdp_template.Rproj.")
}

# Every column of the CSV files is read as text, so that codes keep their
# leading zeros ("004" stays "004")
dim_area      <- read_csv(file_loc$dim_area,      col_types = cols(.default = col_character()))
cfg_stage_tbl <- read_csv(file_loc$cfg_stage_tbl, col_types = cols(.default = col_character()))
dim_region    <- read_parquet(file_loc$dim_region)


# ---- 3. Find the country and its M49 groups ---------------------------------

country <- dim_area |> filter(m49_code %in% country_m49)
if (nrow(country) != length(unique(country_m49))) {
  stop("Not found in the country table: ",
       paste(setdiff(country_m49, country$m49_code), collapse = ", "),
       ". Check m49_code in ", file_loc$dim_area, " (codes are text, e.g. \"004\").")
}

# The countries, their intermediate regions, sub-regions, regions and the World.
# The intermediate region is empty for many countries; empty codes are dropped.
area_codes <- c(country$m49_code,
                country$m49_intermediate_region_code,
                country$m49_sub_region_code,
                country$m49_region_code,
                country$m49_global_code) |>
  unique()
area_codes <- area_codes[!is.na(area_codes)]

print(area_codes)


# ---- 4. Query the database, then collect ------------------------------------

# open_dataset() only opens the file: nothing is loaded yet
stg_db <- open_dataset(file_loc$stg_db)

# Describe the rows you want. Still nothing is loaded.
query <- stg_db |>
  filter(afs_m49_code %in% area_codes | area_ref %in% area_ref_extra)

if (!is.null(uid_keep)) {
  query <- query |> filter(afs_uid %in% uid_keep)
}

# Only now are the rows read into memory
stg_df <- query |>
  select(-any_of(json_cols_drop)) |>
  collect()

message(sprintf("Extracted %s rows (%s in memory).",
                format(nrow(stg_df), big.mark = ","),
                format(object.size(stg_df), units = "MB")))


# ---- 5. Save the extract as .rds --------------------------------------------

output <- list(
  stg_df        = stg_df,         # the rows extracted from the database
  dim_area      = dim_area,       # country table (as downloaded)
  dim_region    = dim_region,     # region table (as downloaded)
  cfg_stage_tbl = cfg_stage_tbl   # indicator framework (as downloaded)
)

# File name: afsdb-<iso3c>.rds, e.g. afsdb-CHL.rds (two countries: afsdb-ARG_CHL.rds)
out_file <- file.path(out_dir, sprintf("afsdb-%s.rds", paste(country$iso3c, collapse = "_")))

dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
write_rds(output, out_file, compress = "gz")   # gz makes the file much smaller

message(sprintf("Step 2 done. Saved: %s (%s)", out_file,
                format(structure(file.size(out_file), class = "object_size"),
                       units = "auto", standard = "SI")))
