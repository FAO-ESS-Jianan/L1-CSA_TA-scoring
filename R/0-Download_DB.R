# =============================================================================
# Step 1. Download the AFS Data Platform files
# =============================================================================
#
# What it does
#   Downloads the four files of the AFS Data Platform into data/0_downloaded/:
#     - exp_stg_long_tbl_merged.parquet   the database (indicator values)
#     - dim_ref_scope_country_tbl.csv     the country table (FAO NOCS / UN M49)
#     - dim_ref_scope_region_tbl.parquet  the region table
#     - cfg_stage_tbl.csv                 the indicator framework
#
# When to run it
#   Once, and again whenever you want the latest data (new report, or the
#   platform has been updated). Existing files are overwritten.
#
# Notes
#   - The links are public: no login is needed.
#   - A download is first written to a ".part" file and only moved into place
#     when it is complete, so an interrupted run never leaves a broken file.
#   - Network errors are retried automatically (3 tries).
#
# Packages: tidyverse (purrr), httr2, cli
# =============================================================================

library(tidyverse)


# ---- Settings ---------------------------------------------------------------

# Folder for the raw downloads (relative to the project folder)
download_dir <- "data/0_downloaded/"

# Download links. They always point to the latest version of the data.
urls <- list(
  stg_db        = "https://storage.googleapis.com/fao-cca-export/exports/exp_stg_long_tbl_merged.parquet",
  dim_area      = "https://storage.googleapis.com/fao-cca-export/exports/dim_ref_scope_country_tbl.csv",
  dim_region    = "https://storage.googleapis.com/fao-cca-export/exports/dim_ref_scope_region_tbl.parquet",
  cfg_stage_tbl = "https://storage.googleapis.com/fao-cca-export/exports/cfg_stage_tbl.csv"
)


# ---- Helper: download one file with a progress bar --------------------------

#' Download a file with a progress bar (percent, size, speed, ETA)
#'
#' @param url       File URL.
#' @param destfile  Full file path, or a directory (existing or ending in "/").
#'                  For a directory, the file name is taken from the URL.
#' @param overwrite Overwrite the file if it already exists. Default FALSE.
#' @return The saved file path on success, NULL on failure.
download_file <- function(url, destfile, overwrite = FALSE) {
  for (pkg in c("httr2", "cli")) {
    if (!requireNamespace(pkg, quietly = TRUE)) {
      stop(sprintf("Please install %s: install.packages('%s')", pkg, pkg))
    }
  }

  # If destfile is a directory, use the file name from the URL
  is_dir <- dir.exists(destfile) || grepl("[/\\\\]$", destfile)
  if (is_dir) {
    destfile <- file.path(destfile, basename(sub("\\?.*$", "", url)))
  }
  destfile <- normalizePath(destfile, winslash = "/", mustWork = FALSE)

  # Skip if the file exists and overwrite is off
  if (file.exists(destfile) && !overwrite) {
    message("File exists, skipping: ", destfile)
    return(destfile)
  }

  dir.create(dirname(destfile), recursive = TRUE, showWarnings = FALSE)

  # Download to a temp file first, so an interrupted run leaves no broken file
  tmpfile <- paste0(destfile, ".part")
  on.exit(if (file.exists(tmpfile)) unlink(tmpfile), add = TRUE)

  # The progress bar must live in this function's environment, not in the
  # callback's, otherwise it is closed after the first callback
  pb_id  <- NULL
  dl_env <- environment()

  # curl calls this with down = c(total_bytes, downloaded_bytes)
  progress_cb <- function(down, up) {
    total <- down[[1]]
    now   <- down[[2]]
    # The total size is only known after the response headers arrive
    if (is.null(pb_id) && is.finite(total) && total > 0) {
      pb_id <<- cli::cli_progress_bar(
        name   = "Downloading",
        type   = "download",
        auto_terminate = FALSE,  # curl keeps calling back after 100%
        format = paste0(
          "{cli::pb_name} {cli::pb_bar} {cli::pb_percent} | ",
          "{cli::pb_current_bytes}/{cli::pb_total_bytes} | ",
          "{cli::pb_rate_bytes} | ETA: {cli::pb_eta}"
        ),
        total  = total,
        clear  = FALSE,
        .envir = dl_env
      )
    }
    # A display glitch must never abort the download
    if (!is.null(pb_id)) {
      try(cli::cli_progress_update(set = now, id = pb_id), silent = TRUE)
    }
    TRUE  # keep downloading
  }

  tryCatch({
    httr2::request(url) |>
      httr2::req_user_agent("R download_file") |>
      httr2::req_timeout(3600) |>                        # allow long downloads
      httr2::req_retry(max_tries = 3, backoff = ~ 2) |>  # retry on network errors
      httr2::req_options(noprogress = FALSE,
                         progressfunction = progress_cb) |>
      httr2::req_perform(path = tmpfile)                 # stream to disk

    if (!is.null(pb_id)) try(cli::cli_progress_done(id = pb_id), silent = TRUE)

    if (!file.exists(tmpfile) || file.size(tmpfile) == 0) {
      stop("Downloaded file is empty")
    }

    # Move the temp file into place (fall back to copy across drives)
    if (file.exists(destfile)) file.remove(destfile)
    if (!file.rename(tmpfile, destfile)) {
      file.copy(tmpfile, destfile, overwrite = TRUE)
    }

    message(sprintf("Saved: %s (%s)", destfile,
                    format(structure(file.size(destfile), class = "object_size"),
                           units = "auto", standard = "SI")))
    destfile
  }, error = function(e) {
    if (!is.null(pb_id)) {
      try(cli::cli_progress_done(id = pb_id, result = "failed"), silent = TRUE)
    }
    message("Download failed: ", conditionMessage(e))
    NULL
  })
}


# ---- Run: download all four files -------------------------------------------

# Make sure the folder exists, so download_file() treats it as a folder
dir.create(download_dir, recursive = TRUE, showWarnings = FALSE)

# A named list of saved paths (NULL for a failed download)
paths <- map(urls, \(u) download_file(u, download_dir, overwrite = TRUE))

# Stop with a clear message if anything failed, so Step 2 does not run on
# missing or old files by mistake
failed <- names(paths)[map_lgl(paths, is.null)]
if (length(failed) > 0) {
  stop("These downloads failed: ", paste(failed, collapse = ", "),
       ". Check your connection and run Step 1 again.")
}

message("Step 1 done. All files are in ", download_dir)
