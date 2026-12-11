# 1-ETL_scoring.R 使用的函数（2-Calculate-CSA_TA.R 也会用到其中的取数函数）
#
# 约定：
#   - afs_value      原始数值
#   - afs_value_dir  = directionality * afs_value，永远"越大越好"（directionality = 0 时为 NA）
#   - window         年份区间 list(start = , end = )；end 为 NULL 表示不设上限
#   - 函数不读取全局变量，所需参数全部显式传入

library(tidyverse)
library(readxl)


# ==== 通用工具 ===================================================================

#' 年份是否落在区间内（含两端）
in_window <- function(year, window) {
  end <- window$end %||% Inf
  year >= window$start & year <= end
}

#' 在结果表最前面加上指标标识列
add_indicator_cols <- function(df, uid, dir) {
  df |>
    mutate(afs_uid = uid, directionality = dir, .before = 1)
}


# ==== 指标清单 ===================================================================

#' 读取指标清单（sheet "main"）
#'
#' 清单中的 afs_source_code 列实际是 afs_uid，这里改名为 afs_uid；
#' Target / Target_type 改名为 target / target_type。
read_indicator_list <- function(path, sheet = "main") {
  indicator_list <- read_excel(path, sheet = sheet) |>
    rename(afs_uid = afs_source_code, target = Target, target_type = Target_type) |>
    mutate(afs_uid = str_trim(as.character(afs_uid))) |>
    relocate(afs_uid, directionality, target, target_type)

  stopifnot(
    "指标清单中 afs_uid 有重复"                  = !anyDuplicated(indicator_list$afs_uid),
    "directionality 只能是 -1、0、1（不能为空）" = all(indicator_list$directionality %in% c(-1, 0, 1))
  )
  indicator_list
}


# ==== 单个指标的数据 ==============================================================

#' 提取单个指标的数据
#'
#' @return list(all = value 不为空的行（含 "<2.5" 这类文本值，用于 coverage / 最新记录）,
#'              num = 有数值的行（用于 worst value、benchmark 和基线）)
prep_indicator_data <- function(stg_df, uid, dir) {
  if (!dir %in% c(-1, 0, 1)) stop("directionality 只能是 -1、0 或 1，当前为 ", dir)

  df_all <- stg_df |>
    filter(
      afs_uid == uid,
      !is.na(value), str_trim(value) != ""
    ) |>
    transmute(
      afs_m49_code, afs_uid, afs_year, afs_area_name, afs_unit, afs_flag,
      afs_value,
      afs_value_dir = if (dir == 0) NA_real_ else dir * afs_value,
      value
    )

  df_num <- filter(df_all, !is.na(afs_value))

  # 同一国家同一年有多行（DIMS / TIME_PERIOD 不同）时，"最新一条"不确定
  # 用单独的 condition 类 duplicate_rows，循环中据此告警并跳过（见 try_indicator()）
  dup <- count(df_num, afs_m49_code, afs_year) |> filter(n > 1)
  if (nrow(dup) > 0) {
    stop(errorCondition(
      paste0("同一国家同一年有多行数据（", nrow(dup), " 例），已跳过；请先按 DIMS / TIME_PERIOD 过滤。"),
      class = "duplicate_rows"
    ))
  }

  list(all = df_all, num = df_num)
}

#' 运行一个指标的计算 fun()，返回 list(out, status, message)
#'
#' - 成功：status = "ok"
#' - 同一国家同一年有多行：发出 warning，status = "skipped"
#' - 其他错误：status = "error"
#' 都不会中断多指标循环
try_indicator <- function(uid, fun) {
  tryCatch(
    list(out = fun(), status = "ok", message = NA_character_),
    duplicate_rows = \(e) {
      warning("afs_uid ", uid, "：", conditionMessage(e), call. = FALSE)
      list(out = NULL, status = "skipped", message = conditionMessage(e))
    },
    error = \(e) list(out = NULL, status = "error", message = conditionMessage(e))
  )
}

#' 每个国家在年份区间内最新一年的数值记录（每国一行）
extract_by_year <- function(df, window) {
  df |>
    filter(in_window(afs_year, window)) |>
    slice_max(afs_year, n = 1, with_ties = FALSE, by = afs_m49_code)
}

#' 每个国家在年份区间内的最新记录，文本值也算（用 df_all）
#' 同一年既有数值又有文本时，优先用数值那条
select_latest <- function(df_all, window) {
  df_all |>
    filter(in_window(afs_year, window)) |>
    arrange(afs_m49_code, desc(afs_year), is.na(afs_value)) |>
    slice_head(n = 1, by = afs_m49_code)
}


# ==== baseline / latest ==========================================================
# 每个指标（不论 directionality）每个国家一行，取数逻辑与 TA 相同：
#   baseline：基线窗口内最新一年的数值
#   latest  ：最新窗口内最新一年的记录，文本值也算（latest_value 为 NA，文本在 latest_value_text）

#' 一个指标：每个国家一行
extract_latest_baseline <- function(dat, timeline) {
  full_join(
    extract_by_year(dat$num, timeline$baseline) |>
      select(m49_code = afs_m49_code, area_name_t0 = afs_area_name,
             baseline_year = afs_year, baseline_value = afs_value, unit_t0 = afs_unit),
    select_latest(dat$all, timeline$latest) |>
      select(m49_code = afs_m49_code, area_name_t = afs_area_name,
             latest_year = afs_year, latest_value = afs_value,
             latest_value_text = value, unit_t = afs_unit),
    by = "m49_code"
  ) |>
    mutate(
      area_name = coalesce(area_name_t, area_name_t0),
      unit      = coalesce(unit_t, unit_t0)
    ) |>
    select(m49_code, area_name,
           baseline_year, baseline_value, latest_year, latest_value,
           latest_value_text, unit) |>
    arrange(m49_code)
}

#' 指标清单中的每个指标：合并成长表，并返回每个指标的状态
#'
#' 同一国家同一年有多行的指标：告警并跳过（status = "skipped"）；其他错误 status = "error"。
#' 都记录到 log，不中断循环。
#' @return list(latest_baseline, log)
run_latest_baseline <- function(stg_df, indicator_list, timeline) {
  stg_by_uid <- split(stg_df, stg_df$afs_uid)

  res <- map2(indicator_list$afs_uid, indicator_list$directionality, \(uid, dir) {
    stg_uid <- stg_by_uid[[uid]]
    if (is.null(stg_uid)) {
      return(list(out = NULL, status = "no data", message = NA_character_))
    }
    try_indicator(uid, \() {
      prep_indicator_data(stg_uid, uid, dir) |>
        extract_latest_baseline(timeline) |>
        add_indicator_cols(uid, dir)
    })
  }, .progress = "Latest / baseline")

  list(
    latest_baseline = map(res, "out") |> list_rbind(),
    log = indicator_list |>
      select(afs_uid, directionality) |>
      mutate(
        status      = map_chr(res, "status"),
        message     = map_chr(res, "message"),
        n_countries = map_int(res, \(r) nrow(r$out) %||% 0L)
      )
  )
}
