# =============================================================================
# AFS Data Platform: L1 scoring workflow (CSA and TA)
# =============================================================================
#
# Open afsdp-benchmark_scoring.Rproj first, so that the working directory is
# the project folder and all paths below work.
#
# Each step is a separate script in R/. Ctrl + click (Cmd + click on Mac) on a
# file name to open it. The settings are at the top of each script.
# The full method and all parameters: doc/scoring_method.md
#
# Run the steps one by one (Ctrl + Enter). Each step reads the file saved by
# the step before, so you can start from any step once the earlier files exist.
# =============================================================================

library(tidyverse)


# ---- Step 0. Download -------------------------------------------------------
# Downloads the database and the reference tables into data/0_downloaded/.
# Run once, then only when you want the latest data (files are overwritten).

sys.source("R/0-Download_DB.R", envir = new.env())


# ---- Step 1. Extract (ETL) --------------------------------------------------
# Every afs_uid of input/afs_indicator_list_for_L1_scoring.xlsx, all countries,
# plus baseline / latest values of every sub-indicator
# -> data/1_raw/afsdb-scoring.rds

sys.source("R/1-ETL_scoring.R", envir = new.env())


# ---- Step 2. Calculate CSA and TA -------------------------------------------
# directionality 1 / -1 -> benchmark, TA, csa_benchmark, csa_target
# -> data/2_processed/scoring_global.rds

sys.source("R/2-Calculate-CSA_TA.R", envir = new.env())


# ---- Step 3. Country scoring table ------------------------------------------
# Choose the country (m49_codes) at the top of the script.
# -> output/scoring-<iso3c>.csv

sys.source("R/3-Scoring.R", envir = new.env())


# ---- Your own steps ---------------------------------------------------------
# Add your own scripts here, for example:
# sys.source("R/4-My_report_tables.R", envir = new.env())
