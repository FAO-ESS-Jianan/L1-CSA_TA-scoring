# 3-Scoring.R 使用的函数
#
# CSA 选择规则（每个指标 × 每个国家只取一个 d）：
#   1. 指标有数值 target：用 csa_target 的 d（不再回退到参考组）
#   2. 没有 target：按 csa_levels 的顺序（sub_region -> intermediate_region -> income_group），
#      取第一个 coverage >= coverage_level 的参考组的 d
#   3. 都没有达到 coverage：留空
#
# CSA 打分：在同一个国家所有选中的 d 上求 p20 / p40 / p60 / p80（d 越小越好）
#   d <= p20 -> 5 Strongest Performance
#   d <= p40 -> 4 Strong Performance
#   d <= p60 -> 3 Average Performance
#   d <= p80 -> 2 Weak Performance
#   d >  p80 -> 1 Weakest Performance

library(tidyverse)

csa_classes <- c(
  "5" = "Strongest Performance",
  "4" = "Strong Performance",
  "3" = "Average Performance",
  "2" = "Weak Performance",
  "1" = "Weakest Performance"
)


# ==== CSA：选择参考 ================================================================

#' 每个指标 × 每个国家选一个 CSA 结果
#'
#' @param indicator_list 含 afs_uid、directionality、target
#' @param csa_levels     没有 target 时依次尝试的参考组（group_type）
#' @return afs_uid, m49_code, csa_benchmark_type, csa_benchmark_group,
#'         csa_benchmark_value, csa_distance
select_csa <- function(csa_benchmark, csa_target, indicator_list,
                       coverage_level, csa_levels) {
  uid_target <- indicator_list |>
    filter(directionality != 0, !is.na(target)) |>
    pull(afs_uid)

  by_target <- csa_target |>
    filter(afs_uid %in% uid_target) |>
    transmute(
      afs_uid, m49_code,
      csa_benchmark_type  = "target",
      csa_benchmark_group = NA_character_,
      csa_benchmark_value = NA_real_,   # 目标值在 csa_target 列
      csa_distance        = d
    )

  by_group <- csa_benchmark |>
    filter(
      !afs_uid %in% uid_target,
      group_type %in% csa_levels,
      coverage >= coverage_level
    ) |>
    mutate(level_rank = match(group_type, csa_levels)) |>
    slice_min(level_rank, n = 1, with_ties = FALSE, by = c(afs_uid, m49_code)) |>
    transmute(
      afs_uid, m49_code,
      csa_benchmark_type  = group_type,
      csa_benchmark_group = group_name,
      csa_benchmark_value = b,
      csa_distance        = d
    )

  bind_rows(by_target, by_group)
}


# ==== CSA：打分 ====================================================================

#' 一组 d（同一个国家）按 p20 / p40 / p60 / p80 打 5 ~ 1 分；d 为 NA 时为 NA
score_by_quantile <- function(d, probs = c(0.2, 0.4, 0.6, 0.8)) {
  if (all(is.na(d))) return(rep(NA_integer_, length(d)))
  q <- quantile(d, probs, na.rm = TRUE, names = FALSE, type = 7)
  case_when(
    is.na(d)  ~ NA_integer_,
    d <= q[1] ~ 5L,
    d <= q[2] ~ 4L,
    d <= q[3] ~ 3L,
    d <= q[4] ~ 2L,
    TRUE      ~ 1L
  )
}

#' 在每个国家内部打分并分类
score_csa <- function(df_csa, probs = c(0.2, 0.4, 0.6, 0.8)) {
  df_csa |>
    mutate(csa_score = score_by_quantile(csa_distance, probs), .by = m49_code) |>
    mutate(csa_classification = unname(csa_classes[as.character(csa_score)]))
}


# ==== 国家结果表 ===================================================================

#' 数值显示为固定小数位的文本；数值为空时用原始文本 text（如 "<2.5"）
format_value <- function(x, text, digits = 2) {
  if_else(!is.na(x), sprintf(paste0("%.", digits, "f"), x), text)
}

#' 每个国家 × 指标清单中每个指标一行
#'
#' @param m49_codes 要输出的国家（m49_code）；NULL 为全部国家
#' @param digits    baseline_value / latest_value 显示的小数位数
build_country_scoring <- function(scoring_global, dim_area, cfg_stage_tbl, m49_codes = NULL,
                                  coverage_level, csa_levels, digits = 2) {
  countries <- dim_area |>
    transmute(m49_code, iso3c, country_name = list_name_en)
  if (!is.null(m49_codes)) {
    unknown <- setdiff(m49_codes, countries$m49_code)
    if (length(unknown) > 0) stop("m49_code 不在国家表中：", paste(unknown, collapse = ", "))
    countries <- filter(countries, m49_code %in% m49_codes)
  }

  indicators <- scoring_global$indicator_list |>
    select(afs_uid, directionality, target) |>
    left_join(
      cfg_stage_tbl |>
        select(afs_uid, afs_id,
               outcome = afs_outcome_name, theme = afs_theme_name,
               subtheme = afs_subtheme_name, indicator = afs_indicator_name,
               subindicator = afs_subindicator_name),
      by = "afs_uid"
    )

  csa <- select_csa(
    csa_benchmark  = filter(scoring_global$csa_benchmark, m49_code %in% countries$m49_code),
    csa_target     = filter(scoring_global$csa_target,    m49_code %in% countries$m49_code),
    indicator_list = scoring_global$indicator_list,
    coverage_level = coverage_level,
    csa_levels     = csa_levels
  ) |>
    score_csa()

  # ta_score：按方向调整后的 CAGR（> 0 = 改善），与 ta_classification 一致
  ta <- scoring_global$ta |>
    select(afs_uid, m49_code, ta_score = cagr_adj, ta_classification = ta_category)

  # baseline 只用数值记录（与 TA 一致）；latest 只有文本时显示原始文本
  lb <- scoring_global$latest_baseline |>
    transmute(
      afs_uid, m49_code, unit,
      baseline_year,
      baseline_value = format_value(baseline_value, NA_character_, digits),
      latest_year,
      latest_value   = format_value(latest_value, latest_value_text, digits)
    )

  cross_join(countries, indicators) |>
    left_join(lb,  by = c("afs_uid", "m49_code")) |>
    left_join(csa, by = c("afs_uid", "m49_code")) |>
    left_join(ta,  by = c("afs_uid", "m49_code")) |>
    mutate(csa_target = if_else(directionality != 0, target, NA_real_)) |>
    arrange(m49_code, afs_id) |>
    select(
      m49_code, iso3c, country_name, afs_uid,
      outcome, theme, subtheme, indicator, subindicator, directionality, unit,
      baseline_year, baseline_value, latest_year, latest_value,
      csa_target, csa_benchmark_type, csa_benchmark_group, csa_benchmark_value,
      csa_distance, csa_score, csa_classification,
      ta_score, ta_classification
    )
}
