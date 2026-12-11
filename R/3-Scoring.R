# 国家结果表：baseline / latest、CSA、TA
# 函数：R/3-Scoring_funcs.R
#
# 输入：data/2_processed/scoring_global.rds（R/2-Calculate-CSA_TA.R）
#       data/1_raw/afsdb-scoring.rds（R/1-ETL_scoring.R，用其中的 dim_area 和 cfg_stage_tbl）
# 输出：output/scoring-<iso3c>.csv（选定国家）或 output/scoring-all.csv（全部国家）
#       每个国家 × 指标清单中每个指标一行
#
# CSA 选择：有 target 用 target；否则 sub_region -> intermediate_region -> income_group，
#           取第一个 coverage >= coverage_level 的参考组；都没有达到就留空。
# CSA 打分：同一国家所有 CSA 的 d 按 p20 / p40 / p60 / p80 分为 5 ~ 1 分
#           （Strongest / Strong / Average / Weak / Weakest Performance）。
#           只有文本值（如 "<2.5"）的国家不计算 d，CSA 留空。
# TA：ta_score = 按方向调整后的 CAGR（> 0 = 改善），ta_classification = 第 2 步的分类。
# baseline_value / latest_value：文本，保留 2 位小数；没有数值时为原始文本（如 "<2.5"）。

library(tidyverse)
source("R/3-Scoring_funcs.R")


# ---- 配置 ---------------------------------------------------------------------
# 要输出的国家（m49_code，文本，保留前导 0）；NULL = 全部国家
m49_codes <- "152"   # Chile

file_loc <- list(
  scoring = "data/2_processed/scoring_global.rds",
  extract = "data/1_raw/afsdb-scoring.rds"
)

# CSA 参考组的 coverage 要求；默认与第 2 步的 min_coverage 相同
coverage_level <- NULL
csa_levels     <- c("sub_region", "intermediate_region", "income_group")


# ---- 数据 ---------------------------------------------------------------------
scoring_global <- read_rds(file_loc$scoring)
file_dat       <- read_rds(file_loc$extract)

coverage_level <- coverage_level %||% scoring_global$config$csa$min_coverage


# ---- 国家结果表 -----------------------------------------------------------------
df_country <- build_country_scoring(
  scoring_global = scoring_global,
  dim_area       = file_dat$dim_area,
  cfg_stage_tbl  = file_dat$cfg_stage_tbl,
  m49_codes      = m49_codes,
  coverage_level = coverage_level,
  csa_levels     = csa_levels
)

df_country
count(df_country, csa_benchmark_type, csa_classification)
count(df_country, ta_classification)


# ---- 保存 ---------------------------------------------------------------------
out_file <- if (is.null(m49_codes)) {
  "output/scoring-all.csv"
} else {
  sprintf("output/scoring-%s.csv", paste(unique(df_country$iso3c), collapse = "_"))
}

dir.create(dirname(out_file), recursive = TRUE, showWarnings = FALSE)
write_excel_csv(df_country, out_file, na = "")
message("Saved: ", out_file)
