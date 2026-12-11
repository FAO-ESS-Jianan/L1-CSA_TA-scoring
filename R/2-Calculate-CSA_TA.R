# 多指标 benchmark / TA / CSA 计算
# 函数：R/1-ETL_scoring_funcs.R（取数）、R/2-Calculate-CSA_TA_funcs.R（计算）
#
# 只计算 directionality = 1 / -1 的指标；directionality = 0 的 baseline / latest
# 已在 R/1-ETL_scoring.R 中提取。
#
# 输入：data/1_raw/afsdb-scoring.rds（由 R/1-ETL_scoring.R 生成）
# 输出：data/2_processed/scoring_global.rds，一个 list：
#   indicator_list   指标清单（afs_uid, directionality, target, ...）
#   latest_baseline  每指标 × 每国的 baseline / latest（来自第 1 步，所有指标）
#   benchmark        每指标 × 每参考组：coverage / benchmark / worst value
#   ta               Trend Assessment：每指标 × 每国一行
#   csa_benchmark    CSA without a numerical target：每指标 × 每国 × 每参考组一行
#   csa_target       CSA with a numerical target：每指标 × 每国一行
#   log              每个指标的运行状态及各表行数：ok / not calculated（directionality = 0）/
#                    no data / skipped（同一国家同一年有多行，会告警）/ error
#   timeline, config 本次运行的参数

library(tidyverse)
source("R/1-ETL_scoring_funcs.R")
source("R/2-Calculate-CSA_TA_funcs.R")


# ---- 配置 ---------------------------------------------------------------------
file_loc <- "data/1_raw/afsdb-scoring.rds"
out_file <- "data/2_processed/scoring_global.rds"

config <- list(
  winsor_probs = c(0.05, 0.95),
  top_share    = 0.2,
  digits       = 4,
  ta = list(
    # CAGR 公式中的 eps，防止值为 0 时无法计算（待确认取值）
    eps    = 1e-6,
    # 分类阈值（调整方向后的年均增长率）
    breaks = c(sig_det = -0.01, det = -0.005, imp = 0.005, sig_imp = 0.01)
  ),
  csa = list(
    min_coverage = 0.5,
    target_tol   = 1e-6
  )
)


# ---- 数据准备 -----------------------------------------------------------------
file_dat       <- read_rds(file_loc)
indicator_list <- file_dat$indicator_list
timeline       <- file_dat$timeline   # 年份窗口在第 1 步设定
area_groups    <- build_area_groups(file_dat$dim_area)

count(indicator_list, directionality, has_target = !is.na(target))


# ---- 计算：每个指标 ------------------------------------------------------------
calc <- run_calculation(
  stg_df         = file_dat$stg_df,
  indicator_list = indicator_list,
  area_groups    = area_groups,
  timeline       = timeline,
  config         = config
)

# 运行状态：skipped = 同一国家同一年有多行（已告警），需要先按 DIMS / TIME_PERIOD 过滤
count(calc$log, directionality, status)
filter(calc$log, status %in% c("skipped", "error"))

count(calc$ta, ta_category)


# ---- 保存 ---------------------------------------------------------------------
scoring_global <- c(
  list(indicator_list  = indicator_list,
       latest_baseline = file_dat$latest_baseline),
  calc,
  list(timeline = timeline, config = config,
       created_at = Sys.time(), source_file = file_loc)
)

dir.create(dirname(out_file), recursive = TRUE, showWarnings = FALSE)
write_rds(scoring_global, out_file, compress = "gz")
message("Saved: ", out_file)


# ---- 方法示例核对 ---------------------------------------------------------------
# CSA 无目标（Kazakhstan, water stress, lower is better）：先乘 -1，应得 d = 0.707
stopifnot(round(calc_distance(asinh(-34.63), asinh(-1.61), asinh(-119.04)), 3) == 0.707)

# CSA 有目标（hypothetical, higher is better）：应得 d = 0.25
stopifnot(round(calc_distance_target(80, 100, 20, tol = config$csa$target_tol), 4) == 0.25)
