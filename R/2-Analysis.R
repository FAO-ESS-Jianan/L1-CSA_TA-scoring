# =============================================================================
# Step 3. Analyse: load the extract and draw a chart
# =============================================================================
#
# Loads the .rds file made by Step 2 and plots one sub-indicator over time,
# for the country, its regions and the World. The chart is saved in output/.
# This is a starting point: copy it and change the settings.
#
# Packages: tidyverse
# =============================================================================

library(tidyverse)


# ---- Settings: change these -------------------------------------------------

iso3c <- "CHL"   # the country of the extract (file data/1_raw/afsdb-<iso3c>.rds)
uid   <- "827"   # sub-indicator (afs_uid), here 2.a.1 Agriculture value added share of GDP


# ---- Load the extract -------------------------------------------------------

dat    <- read_rds(sprintf("data/1_raw/afsdb-%s.rds", iso3c))
stg_df <- dat$stg_df


# ---- Chart ------------------------------------------------------------------

chart_df <- stg_df |>
  filter(afs_uid == uid,
         !is.na(afs_m49_code),     # M49 areas: the country, its regions, the World
         !is.na(afs_value))        # rows that have a value

p <- ggplot(chart_df, aes(afs_year, afs_value, colour = afs_area_name)) +
  geom_line() +
  geom_point() +
  labs(title  = first(chart_df$afs_subindicator_name),
       x      = NULL,
       y      = first(chart_df$afs_unit),
       colour = NULL)

dir.create("output", showWarnings = FALSE)
ggsave(sprintf("output/chart_%s_%s.png", uid, iso3c), p,
       width = 8, height = 5, dpi = 150, bg = "white")
