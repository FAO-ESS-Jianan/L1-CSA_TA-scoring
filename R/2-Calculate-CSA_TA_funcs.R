# 2-Calculate-CSA_TA.R 使用的函数
# 取数函数（prep_indicator_data、extract_by_year、select_latest 等）在 R/1-ETL_scoring_funcs.R
#
# 约定：
#   - afs_value      原始数值（TA 的 CAGR 用它，CAGR 不能用负数计算）
#   - afs_value_dir  = directionality * afs_value，永远"越大越好"
#                    组内计算（benchmark、worst、CSA）全部用 *_dir；输出时再乘一次 directionality 还原
#   - 函数不读取全局变量，所需参数全部显式传入

library(tidyverse)

group_keys <- c("group_type", "group_code", "group_name")


# ==== 通用工具 ===================================================================

#' directionality 只能是 1 或 -1：乘以 0 会把所有值变成 0
check_directionality <- function(dir) {
  if (!dir %in% c(-1, 1)) stop("directionality 只能是 1 或 -1，当前为 ", dir)
  invisible(dir)
}

#' 取前 top_share 的个数：ceiling(top_share * n)
#' 减一个极小值，避免浮点误差导致多进一位（例如 0.2 * 10 = 2.0000000004）
calc_n_top <- function(n, top_share) {
  if_else(n > 0, ceiling(top_share * n - 1e-9), 0)
}

#' 是否有数值目标
has_numeric_target <- function(target) {
  !is.null(target) && !is.na(target)
}


# ==== 参考组 =====================================================================

# 分组层级：group_type -> dim_area 中的代码列 / 名称列
area_group_levels <- tribble(
  ~group_type,           ~code_col,                      ~name_col,
  "world",               "m49_global_code",              "m49_global_name",
  "region",              "m49_region_code",              "m49_region_name",
  "intermediate_region", "m49_intermediate_region_code", "m49_intermediate_region_name",
  "sub_region",          "m49_sub_region_code",          "m49_sub_region_name",
  "income_group",        "wb_income_group",              "wb_income_group"
)

#' 分组成员表（长表）：每个组 × 每个国家一行
build_area_groups <- function(dim_area, levels = area_group_levels) {
  pmap(levels, \(group_type, code_col, name_col) {
    tibble(
      group_type = group_type,
      group_code = dim_area[[code_col]],
      group_name = dim_area[[name_col]],
      m49_code   = dim_area$m49_code
    )
  }) |>
    list_rbind() |>
    filter(!is.na(group_code))
}

#' 年份区间内有数据的国家（value 不为空即算，文本值也算）
countries_with_data <- function(df_all, window) {
  df_all |>
    filter(in_window(afs_year, window)) |>
    distinct(m49_code = afs_m49_code) |>
    mutate(has_data = TRUE)
}

#' 把国家值挂到所有组成员上；没有数据的成员 afs_value 为 NA（用于 coverage）
attach_groups <- function(df_country, area_groups) {
  area_groups |>
    left_join(df_country, by = c("m49_code" = "afs_m49_code"))
}


# ==== 组内计算 ===================================================================

#' 组内 benchmark：先在 p5 / p95 缩尾，再取最好的 top_share 求平均
#'
#' x 需已是"越大越好"，所以最好的 20% = 最大的 20%；取数个数至少 1 个。
winsor_top_mean <- function(x, probs, top_share) {
  x <- x[!is.na(x)]
  if (length(x) == 0) return(NA_real_)

  limits <- quantile(x, probs, names = FALSE, type = 7)
  x_w    <- pmin(pmax(x, limits[1]), limits[2])

  n_top <- calc_n_top(length(x_w), top_share)
  mean(sort(x_w, decreasing = TRUE)[seq_len(n_top)])
}

#' 组内缩尾后的最差值：x 已是"越大越好"，缩尾后的最小值就是 p5 本身
winsor_worst <- function(x, probs) {
  x <- x[!is.na(x)]
  if (length(x) == 0) return(NA_real_)
  quantile(x, probs[1], names = FALSE, type = 7)
}

#' 参考组 benchmark 表：每个参考组一行，含 coverage、benchmark、worst value
#'
#' - worst：用 latest value（df_latest），组内缩尾后的最差值（p5）
#' - coverage：分母 = 组内全部成员；分子 = 历史窗口内 value 不为空的成员（has_data）
#' - benchmark：用 latest historical record（df_hist），只用有数值的成员（n_num）
#' 输出 *_dir（"越大越好"，CSA 用）和还原成原始数值的 benchmark / worst_value
calc_benchmark <- function(df_latest, df_hist, has_data, area_groups,
                               dir, probs, top_share, digits = 4) {
  df_worst <- df_latest |>
    attach_groups(area_groups) |>
    summarise(
      worst_value_dir = winsor_worst(afs_value_dir, probs),
      .by = all_of(group_keys)
    )

  df_benchmark <- df_hist |>
    attach_groups(area_groups) |>
    left_join(has_data, by = "m49_code") |>
    summarise(
      n_members     = n(),
      n_obs         = sum(has_data, na.rm = TRUE),
      coverage      = round(n_obs / n_members, digits),
      n_num         = sum(!is.na(afs_value)),
      n_top         = calc_n_top(n_num, top_share),
      benchmark_dir = winsor_top_mean(afs_value_dir, probs, top_share),
      .by = all_of(group_keys)
    )

  df_benchmark |>
    left_join(df_worst, by = group_keys) |>
    mutate(
      benchmark   = dir * benchmark_dir,
      worst_value = dir * worst_value_dir
    )
}


# ==== Trend Assessment (TA) ======================================================
# 1. CAGR_a = ((x_t + eps) / (x_t0 + eps))^(1 / (t - t0)) - 1   （原始数值）
# 2. 调整方向：adjusted CAGR = directionality * CAGR_a
# 3. 分类：
#      < -1%              Significant deterioration
#      -1%  到 < -0.5%    Deterioration
#      -0.5% 到 <= 0.5%   No change
#      >0.5% 到 <= 1%     Improvement
#      > 1%               Significant improvement
#    最新记录只有文本值（afs_value 为 NA、value 有值，如 "<2.5"）：Target Met
#    （数值 target 只用于 CSA，TA 不用）
#    基线或最新值缺失、单位不一致、比值 <= 0（无法开方）时：Not assessed

#' 根据调整后的 CAGR 分类
classify_ta <- function(cagr_adj, breaks) {
  # 先四舍五入，避免 0.005 这类边界值因浮点误差落错类别
  x <- round(cagr_adj, 10)
  case_when(
    is.na(x)                 ~ NA_character_,
    x <  breaks[["sig_det"]] ~ "Significant deterioration",
    x <  breaks[["det"]]     ~ "Deterioration",
    x <= breaks[["imp"]]     ~ "No change",
    x <= breaks[["sig_imp"]] ~ "Improvement",
    TRUE                     ~ "Significant improvement"
  )
}

#' 计算 TA：每个国家一行
#'
#' @param df_baseline 基线记录（每国一行，数值）：extract_by_year() 的结果
#' @param df_latest   最新记录（文本值也算）：select_latest() 的结果
calc_ta <- function(df_baseline, df_latest, dir, eps, breaks, digits = 4) {
  full_join(
    df_baseline |>
      select(m49_code = afs_m49_code, area_name_t0 = afs_area_name,
             t0 = afs_year, x_t0 = afs_value, unit_t0 = afs_unit),
    df_latest |>
      select(m49_code = afs_m49_code, area_name_t = afs_area_name,
             t = afs_year, x_t = afs_value, value_t = value, unit_t = afs_unit),
    by = "m49_code"
  ) |>
    mutate(
      area_name  = coalesce(area_name_t, area_name_t0),
      target_met = is.na(x_t) & !is.na(value_t),
      ratio      = (x_t + eps) / (x_t0 + eps),
      ta_note = case_when(
        target_met                                             ~ NA_character_,
        is.na(x_t0)                                            ~ "Missing baseline value",
        is.na(x_t)                                             ~ "Missing latest value",
        !is.na(unit_t0) & !is.na(unit_t) & unit_t0 != unit_t   ~ "Unit differs",
        !is.finite(ratio) | ratio <= 0                         ~ "Ratio not positive",
        TRUE                                                   ~ NA_character_
      ),
      assessed = !target_met & is.na(ta_note),
      # 分类用四舍五入后的值，和显示一致
      cagr     = round(if_else(assessed, ratio^(1 / (t - t0)) - 1, NA_real_), digits),
      cagr_adj = dir * cagr,
      ta_category = case_when(
        target_met ~ "Target Met",
        !assessed  ~ "Not assessed",
        TRUE       ~ classify_ta(cagr_adj, breaks)
      )
    ) |>
    select(m49_code, area_name,
           t0, x_t0, t, x_t, value_t, unit = unit_t,
           cagr, cagr_adj, target_met, ta_category, ta_note) |>
    arrange(m49_code)
}


# ==== CSA without a numerical target =============================================
# 每个国家 × 每个参考组一行；先全部计算，之后再按 coverage / target 选择
#   全部用"越大越好"的值（*_dir）：
#   x = 国家最新值，b = 组 benchmark，w = 组缩尾后最差值（p5）
#   IHS 变换：asinh(v) = ln(v + sqrt(v^2 + 1))，作用于 x、b、w
#   d = (b - x) / (b - w)
#   asinh 是奇函数，先乘 directionality 再变换，分子分母同时变号，
#   结果与幻灯片"越小越好"的公式完全相同。
#   d <= 0：达到或超过 benchmark；d 越大越弱；d > 1：比缩尾后的最差值还差
# 分档（p20/40/60/80）要在同一国家所有指标的 d 上做，这里只算到 d。

#' 距离 d = (b - x) / (b - w)；b == w 时分母为 0，返回 NA
calc_distance <- function(x, b, w) {
  d <- (b - x) / (b - w)
  if_else(is.finite(d), d, NA_real_)
}

#' 计算 CSA（无数值目标）
#'
#' d 用未四舍五入的 IHS 值计算；x、b、w 输出原始数值，*_ihs 是"越大越好"值的 IHS
calc_csa <- function(df_latest, area_groups, benchmark,
                     min_coverage, digits = 4) {
  df_latest |>
    select(m49_code = afs_m49_code, area_name = afs_area_name,
           x_year = afs_year, x = afs_value, x_dir = afs_value_dir, unit = afs_unit) |>
    inner_join(area_groups, by = "m49_code") |>
    left_join(
      benchmark |>
        select(all_of(group_keys),
               b = benchmark, w = worst_value,
               b_dir = benchmark_dir, w_dir = worst_value_dir,
               n_members, n_obs, coverage, n_num, n_top),
      by = group_keys
    ) |>
    mutate(
      meets_coverage = coverage >= min_coverage,
      x_ihs = asinh(x_dir),
      b_ihs = asinh(b_dir),
      w_ihs = asinh(w_dir),
      d     = round(calc_distance(x_ihs, b_ihs, w_ihs), digits),
      csa_note = case_when(
        is.na(b) | is.na(w) ~ "No benchmark for group",
        b == w              ~ "Benchmark equals worst value",
        TRUE                ~ NA_character_
      ),
      across(c(x_ihs, b_ihs, w_ihs), \(v) round(v, digits))
    ) |>
    select(m49_code, area_name,
           all_of(group_keys), x_year, x, unit, b, w,
           x_ihs, b_ihs, w_ihs, d, csa_note,
           n_members, n_obs, coverage, meets_coverage, n_num, n_top) |>
    arrange(m49_code, group_type)
}


# ==== CSA with a numerical target ================================================
# 每个国家一行；全部用"越大越好"的值（target 也乘 directionality）：
#   x  = 国家最新值，x* = 数值目标
#   xw = 全球最差观测值：所有国家 x_dir 的最小值（不缩尾）
#   d  = (x* - x) / (x* - xw + tol)；原始单位，不缩尾、不做 IHS
#   d <= 0：达到或超过目标；d 越大越弱

#' 距离 d = (target - x) / (target - xw + tol)
calc_distance_target <- function(x, target, xw, tol) {
  (target - x) / (target - xw + tol)
}

#' 计算 CSA（有数值目标）；x、target、xw 输出原始数值
calc_csa_target <- function(df_hist, target, dir, tol, digits = 4) {
  target_dir <- dir * target
  # 没有任何数值时 min() 会给出 Inf 和警告，这里直接设为 NA
  xw_dir <- if (any(!is.na(df_hist$afs_value_dir))) {
    min(df_hist$afs_value_dir, na.rm = TRUE)
  } else {
    NA_real_
  }

  df_hist |>
    transmute(
      m49_code  = afs_m49_code,
      area_name = afs_area_name,
      x_year    = afs_year,
      x         = afs_value,
      unit      = afs_unit,
      target    = target,
      xw        = dir * xw_dir,
      d         = round(calc_distance_target(afs_value_dir, target_dir, xw_dir, tol), digits)
    ) |>
    arrange(m49_code)
}


# ==== 单个指标：benchmark / TA / CSA ===============================================

#' 计算一个指标（directionality 为 1 或 -1）
#'
#' @return list(benchmark, ta, csa_benchmark, csa_target)；没有数值目标时没有 csa_target。
#'         每张表最前面都有 afs_uid、directionality 两列
calc_indicator <- function(stg_df, uid, dir, target, area_groups, timeline, config) {
  check_directionality(dir)
  dat <- prep_indicator_data(stg_df, uid, dir)

  df_baseline      <- extract_by_year(dat$num, timeline$baseline)
  df_latest_value  <- extract_by_year(dat$num, timeline$latest)
  df_latest_hist   <- extract_by_year(dat$num, timeline$latest_historical)
  df_hist_has_data <- countries_with_data(dat$all, timeline$latest_historical)

  benchmark <- calc_benchmark(
    df_latest   = df_latest_value,
    df_hist     = df_latest_hist,
    has_data    = df_hist_has_data,
    area_groups = area_groups,
    dir         = dir,
    probs       = config$winsor_probs,
    top_share   = config$top_share,
    digits      = config$digits
  )

  ta <- calc_ta(
    df_baseline = df_baseline,
    df_latest   = select_latest(dat$all, timeline$latest),
    dir         = dir,
    eps         = config$ta$eps,
    breaks      = config$ta$breaks,
    digits      = config$digits
  )

  csa_benchmark <- calc_csa(
    df_latest    = df_latest_value,
    area_groups  = area_groups,
    benchmark    = benchmark,
    min_coverage = config$csa$min_coverage,
    digits       = config$digits
  )

  csa_target <- if (has_numeric_target(target)) {
    calc_csa_target(
      df_hist = df_latest_hist,
      target  = target,
      dir     = dir,
      tol     = config$csa$target_tol,
      digits  = config$digits
    )
  }

  list(
    benchmark     = benchmark,
    ta            = ta,
    csa_benchmark = csa_benchmark,
    csa_target    = csa_target
  ) |>
    compact() |>
    map(\(df) add_indicator_cols(df, uid, dir))
}


# ==== 多个指标 =====================================================================

calc_components <- c("benchmark", "ta", "csa_benchmark", "csa_target")

#' 对指标清单中 directionality 为 1 / -1 的每个 afs_uid 运行 calc_indicator()，
#' 再按结果类型合并成长表。directionality = 0 的指标不计算（status = "not calculated"）。
#'
#' 同一国家同一年有多行的指标：告警并跳过（status = "skipped"）；其他错误 status = "error"。
#' 都记录到 log，不中断循环。
#'
#' @param indicator_list 至少包含 afs_uid、directionality、target 三列
#' @return list(benchmark, ta, csa_benchmark, csa_target, log)
run_calculation <- function(stg_df, indicator_list, area_groups, timeline, config) {
  stg_by_uid <- split(stg_df, stg_df$afs_uid)

  res <- pmap(
    list(indicator_list$afs_uid, indicator_list$directionality, indicator_list$target),
    \(uid, dir, target) {
      if (dir == 0) {
        return(list(out = NULL, status = "not calculated", message = "directionality = 0"))
      }
      stg_uid <- stg_by_uid[[uid]]
      if (is.null(stg_uid)) {
        return(list(out = NULL, status = "no data", message = NA_character_))
      }
      try_indicator(uid, \() {
        calc_indicator(stg_uid, uid, dir, target, area_groups, timeline, config)
      })
    },
    .progress = "CSA / TA"
  )

  combined <- map(set_names(calc_components), \(nm) {
    map(res, \(r) r$out[[nm]]) |> list_rbind()
  })

  log <- indicator_list |>
    select(afs_uid, directionality, target) |>
    mutate(
      status  = map_chr(res, "status"),
      message = map_chr(res, "message"),
      n_countries_ta         = map_int(res, \(r) nrow(r$out$ta) %||% 0L),
      n_rows_csa_benchmark   = map_int(res, \(r) nrow(r$out$csa_benchmark) %||% 0L),
      n_countries_csa_target = map_int(res, \(r) nrow(r$out$csa_target) %||% 0L)
    )

  c(combined, list(log = log))
}
