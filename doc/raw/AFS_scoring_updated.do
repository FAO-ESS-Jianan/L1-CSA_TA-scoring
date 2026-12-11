/*==============================================================================
  AGRIFOOD SYSTEMS (AFS) PERFORMANCE ASSESSMENT - COUNTRY SCORING
  ------------------------------------------------------------------------------
  Method : "Assessing agrifood systems performance: guidance for country
           applications" (FAO ESS, AFS scoring v8)
           - Current Status Assessment (CSA): normalized distance to a numerical
             target or, when no target exists, to a peer benchmark; indicators
             are then ranked into within-country quintiles.
           - Trend Assessment (TA): direction-adjusted compound annual growth
             rate (CAGR) between the baseline and the latest observation,
             classified with fixed thresholds.

  INPUT FILES (both in the folder set in ${base_dir})
  1) Directionality file  (directionality_file.xlsx, sheet "Sheet1")
     SINGLE SOURCE for everything normative:
       - code, AFS outcome / theme / subtheme, indicator names
       - suitable_c      : 1 = indicator scored
       - d_<ISO3>        : REQUIRED direction for the country (e.g. d_GHA):
                           1 = higher is better, -1 = lower is better,
                           0 = neutral (not scored), empty = depends on the
                           value (band or dir_threshold). The run stops if
                           the column of the country is missing.
       - dir_threshold   : direction depends on the value, no target (AOI):
                           value <= threshold -> 1, value > threshold -> -1;
                           the peer benchmark is used
       - target_type     : empty (no target, peer benchmark) | value |
                           double_baseline | reduce_baseline | band | score
       - target_val      : target value (target_type = value)
       - target_op       : <= / >= (equal meets the target), < / > (strict)
       - target_year     : year to reach the target (reported only)
       - band_low/high   : target band (target_type = band): below -> 1,
                           above -> -1, within -> target met
     See the README sheet of that file for details.

  2) Benchmark file (benchmarks_YYYY_MM_DD.xlsx)
     Used ONLY for observed data:
       - sheet "scoring_file"        : peer benchmarks and distribution
                                       statistics by group (region / income
                                       group) and for the World
       - sheet "country_latest_base" : baseline and latest country values
     Any target or directionality column found in this file is DISCARDED.

  FOLDERS (created under ${base_dir} if they do not exist)
     files      : log file of each run
     temp       : intermediate datasets (norms, World extremes)
     statistics : benchmarks retained for the country and prepared inputs
     results    : final scoring results

  OUTPUTS
     ${statistics}/Benchmark_AFS_Assessment_<ISO3>.dta   : benchmarks of the reference group
     ${statistics}/Scoring_<ISO3>_indicators_<outtag>.xlsx (sheet "inputs")
                                                          : all inputs used for each indicator (audit)
     ${statistics}/Scoring_<ISO3>_indicators_<outtag>.dta : prepared dataset used for scoring
     ${results}/scoringresult_<ISO3>_<outtag>.xlsx (sheet "final_<group>")
                                                          : CSA and TA scores and classes
     ${results}/scoringresult_<ISO3>_<outtag>.dta
     ${local_files}/scoring_<ISO3>_<outtag>.log

  HOW TO RUN
     1. Edit SECTION 0 only (folder, file names, country, reference group).
     2. Make sure the directionality file has a column d_<ISO3> for the
        country (copy "directionality" and adjust country-specific
        indicators, e.g. agricultural employment share, remittances).
     3. Run the whole do-file (Ctrl+D). Configuration is stored in globals,
        so individual sections can also be re-run on their own after
        SECTION 0 has been run once.
==============================================================================*/


*==============================================================================*
* SECTION 0. CONFIGURATION  (THE ONLY PART TO EDIT)                            *
*==============================================================================*
clear all
set more off
capture log close

* --- Working folder: must contain the directionality file and a Data subfolder
global base_dir "C:/Users/Utente/OneDrive - Food and Agriculture Organization/FA0-consultancy-Data-specialist/AFS Scoring"

* --- Input files
global benchmark_file      "${base_dir}/Data/benchmarks_2026_09_15.xlsx"
global directionality_file "${base_dir}/directionality_file.xlsx"

* --- Country and run tags
global iso3   "GHA"            // ISO3 code of the country assessed
global cname  "Ghana"          // country name (labels only)
global outtag "2026_10_23"     // tag added to output file names (e.g. run date)

* --- Peer reference group used for benchmarks (indicators without target)
global bench_ref "Sub-Saharan Africa"

/*  Regions : 
	Africa
	Americas
	Asia
	Caribbean
	Central America
	Eastern Africa
	Europe
	Latin America & Caribbean
	Middle Africa
	Northern Africa
	Northern America
	Oceania
	SIDS
	South America
	South-eastern Asia
	Southern Africa
	Sub-Saharan Africa
	Western Africa
	Western Asia
	Southern Asia
	Polynesia
	

    Income  : 
	HighIncome 
    LowIncome
	LowerMiddle
	UpperMiddle          
*/

* --- Scoring parameters (defaults = methodology paper)
global min_coverage 0.5        // min. share of group members with data for a benchmark
global eps          1e-6       // small constant to avoid division by zero (CSA)
global eps_ta       1e-12      // small constant to avoid division by zero (TA)
global th_hi        0.010      // TA: |CAGR| > 1.0%  = significant change
global th_mid       0.005      // TA: |CAGR| > 0.5%  = change; otherwise no change
global ta_target_met_overrides 1  // 1 = indicators that met their target get
                                  //     TA_class 9 ("target met") and no TA
                                  //     score; 0 = keep the TA class and only
                                  //     flag target_met = 1


*==============================================================================*
* SECTION 1. FOLDERS AND LOG                (no need to edit from here on)     *
*==============================================================================*
* Defines the working subfolders (files, temp, statistics, results) under ${base_dir}, creating them if they do not exist,
* and opens a text log file (in files) named after the country and run tag; the display line prints the run settings at the top of the log.
global local_files "${base_dir}/files"
global local_temp  "${base_dir}/temp"
global statistics  "${base_dir}/statistics"
global results     "${base_dir}/results"

foreach d in "${local_files}" "${local_temp}" "${statistics}" "${results}" {
    capture mkdir "`d'"
}

log using "${local_files}/scoring_${iso3}_${outtag}.log", replace text
display as text "AFS scoring - ${cname} (${iso3}) - reference group: ${bench_ref}"


*==============================================================================*
* SECTION 2. DIRECTIONALITY, TARGETS AND BANDS  (directionality file)          *
*------------------------------------------------------------------------------*
* One row per indicator code. Produces ${local_temp}/norms_${iso3}.dta         *
*==============================================================================*
import excel "${directionality_file}", sheet("Sheet1") firstrow clear

* --- Country-specific direction column d_<ISO3> (e.g. d_GHA) is REQUIRED.
*     If it is missing the run stops: add it to the directionality file
*     (copy the "directionality" column and adjust it for the country).
capture confirm variable d_${iso3}
if _rc != 0 {
    display as error "Column d_${iso3} is missing in the directionality file: add it and re-run."
    exit 111
}
drop directionality
rename d_${iso3} directionality

keep code afsoutcome afstheme afssubtheme final_indicator_list Indicator_name ///
     suitable_c directionality dir_threshold target_type target_val target_op target_year ///
     band_low band_high

* --- Harmonize types (code is the merge key and is kept as a string)
tostring code, replace
replace code = strtrim(code)
destring suitable_c directionality dir_threshold target_val target_year band_low band_high, ///
         replace force
replace target_type = lower(strtrim(target_type))
replace target_op   = strtrim(target_op)

* --- Consistency checks on the normative inputs (the run stops if one fails)
assert inlist(directionality, -1, 0, 1, .)
assert inlist(target_type, "", "value", "double_baseline", "reduce_baseline", "band", "score")
assert inlist(target_op, "", "<", "<=", ">", ">=")
* targets: a value and an operator consistent with the direction
assert !missing(target_val)  if target_type == "value"
assert target_op != ""       if inlist(target_type, "value", "double_baseline", "reduce_baseline")
* reduce_baseline: target_val is the reduction share (0.4 = 40% reduction)
assert target_val > 0 & target_val < 1 if target_type == "reduce_baseline"
assert directionality == -1  if inlist(target_op, "<", "<=")
assert directionality ==  1  if inlist(target_op, ">", ">=")
* bands: at least one bound
assert !missing(band_low) | !missing(band_high)  if target_type == "band"
assert band_low <= band_high if !missing(band_low, band_high)
* empty direction is only allowed when the direction depends on the value
assert !missing(directionality) | target_type == "band" | !missing(dir_threshold) if suitable_c == 1
isid code

rename Indicator_name indicator_name
label variable directionality "Normative direction (1 higher better, -1 lower better)"
label variable target_type    "Target type (directionality file)"
label variable dir_threshold  "Direction 1 if value <= threshold, -1 above"
label variable target_val     "Numerical target (directionality file)"
label variable target_op      "Target operator: < <= > >="
label variable target_year    "Year to target (directionality file)"
label variable band_low       "Lower bound of target band"
label variable band_high      "Upper bound of target band"

sort code
save "${local_temp}/norms_${iso3}.dta", replace


*==============================================================================*
* SECTION 3. PEER BENCHMARKS  (benchmark file, sheet "scoring_file")           *
*------------------------------------------------------------------------------*
* Keeps the selected reference group and the World. World extremes are the    *
* "worst" values used to normalize target-based distances.                    *
* Produces ${statistics}/Benchmark_AFS_Assessment_${iso3}.dta                 *
* (one row per indicator code).                                                *
*==============================================================================*

* --- 3a. World extremes (non-winsorized min/max) --------------------------------
import excel "${benchmark_file}", sheet("scoring_file") firstrow clear
tostring code, replace
replace code = strtrim(code)
keep if group_id == "World"
keep code min_nw max_nw
collapse (first) min_nw max_nw, by(code)
rename (min_nw max_nw) (min_world max_world)
label variable min_world "World minimum (worst when higher is better)"
label variable max_world "World maximum (worst when lower is better)"
save "${local_temp}/world_${iso3}.dta", replace

* --- 3b. Reference-group statistics ---------------------------------------------
import excel "${benchmark_file}", sheet("scoring_file") firstrow clear
tostring code, replace
replace code = strtrim(code)
keep if group_id == "${bench_ref}"
count
if r(N) == 0 {
    display as error "Reference group '${bench_ref}' not found in sheet scoring_file"
    exit 198
}
* Only observed statistics are kept: targets / directions in this file are ignored.
*   top_mean_w / bottom_mean_w : mean of the top / bottom 20% of the group
*                                (benchmark when higher / lower is better)
*   p5_w, p95_w                : winsorization bounds of the group
*   min_w, max_w               : min / max of the winsorized group distribution
*   share                      : share of group members with data (coverage)
keep code top_mean_w bottom_mean_w imputed_high_iso imputed_low_iso ///
     share N_data p5_w p95_w min_w max_w mean_w
collapse (first) top_mean_w bottom_mean_w imputed_high_iso imputed_low_iso ///
         share N_data p5_w p95_w min_w max_w mean_w, by(code)
rename (share p5_w p95_w min_w max_w) (share_ref p5_ref p95_ref min_w_ref max_w_ref)

merge 1:1 code using "${local_temp}/world_${iso3}.dta", nogen keep(master match using)
sort code
save "${statistics}/Benchmark_AFS_Assessment_${iso3}.dta", replace


*==============================================================================*
* SECTION 4. COUNTRY DATA  (benchmark file, sheet "country_latest_base")      *
*------------------------------------------------------------------------------*
* Keeps only the country's observed values, then attaches norms (Section 2)    *
* and benchmarks (Section 3).                                                  *
*==============================================================================*
import excel "${benchmark_file}", sheet("country_latest_base") firstrow clear
tostring code, replace
replace code = strtrim(code)
keep if iso3 == "${iso3}"
count
if r(N) == 0 {
    display as error "No data for ${iso3} in sheet country_latest_base"
    exit 198
}

* Observed values only (targets / directions of this sheet are ignored)
keep iso3 area_clean code unit base_year base_value latestwindowyear latestwindowvalue
rename (base_year base_value latestwindowyear latestwindowvalue) ///
       (baseline_year baseline_val last_year last_val)
* Values reported as thresholds (e.g. PoU "<2.5", FIES "<0.5") are kept at the
* threshold value; without this step destring would turn them into missing.
* The sign is stored in <var>_cens ("<" or ">") so that a value reported as
* "<2.5" still meets a strict target "< 2.5" (its true value is below 2.5).
foreach v in baseline_val last_val {
    gen str1 `v'_cens = ""
    capture confirm string variable `v'
    if _rc == 0 {
        replace `v'_cens = "<" if strpos(`v', "<") > 0
        replace `v'_cens = ">" if strpos(`v', ">") > 0
        replace `v' = strtrim(subinstr(subinstr(`v', "<", "", .), ">", "", .))
    }
}
destring baseline_year baseline_val last_year last_val, replace force

* One row per indicator (if duplicates remain, keep the most recent observation)
duplicates drop
bysort code (last_year): keep if _n == _N

* --- Attach norms: only indicators listed in the directionality file are kept
merge 1:1 code using "${local_temp}/norms_${iso3}.dta", keep(match) nogen

* --- Attach benchmarks and World extremes
merge 1:1 code using "${statistics}/Benchmark_AFS_Assessment_${iso3}.dta", keep(master match) nogen

* --- Retain indicators suitable for scoring with a clear normative direction
*     (band and dir_threshold indicators get their direction in Section 5)
keep if suitable_c == 1
drop if (missing(directionality) | directionality == 0) & target_type != "band" & missing(dir_threshold)
gen suitable = "Y"


*==============================================================================*
* SECTION 5. TARGETS AND TARGET BANDS                                          *
*------------------------------------------------------------------------------*
* target_val1 = target actually used in the CSA                                *
*   value           : target_val, read with target_op:                        *
*                       <=  / >= : a value equal to the target meets it       *
*                       <   / >  : strict, a value equal to the target does   *
*                                  NOT meet it (e.g. PoU < 2.5, severe FI     *
*                                  < 0.5), unless reported as "<x" / ">x"     *
*   double_baseline : 2 x baseline value (SDG 2.3.1)                           *
*   reduce_baseline : baseline value x (1 - target_val), e.g. 0.4 = 40% cut   *
*                     (stunting), 0.5 = halve (anaemia)                        *
*   score           : no target; the value is already a score and is used     *
*                     directly in the CSA ranking (Section 6)                  *
*   band            : target met when the latest value is within the band:   *
*       below band_low  -> direction  1, target = band_low                     *
*       above band_high -> direction -1, target = band_high                    *
*       within the band -> target met (score <= 0)                             *
*     An empty bound means the band is open on that side (IFPA: <= 0.5).       *
* dir_threshold (no target, e.g. AOI): the direction depends on the value,    *
*     latest value <= threshold -> 1, above -> -1; the peer benchmark is used. *
*==============================================================================*
gen double target_val1 = .
replace target_val1 = target_val         if target_type == "value"
replace target_val1 = 2   * baseline_val if target_type == "double_baseline"
replace target_val1 = (1 - target_val) * baseline_val if target_type == "reduce_baseline"

* --- Band indicators: position of the latest value relative to the band
gen byte band_status = .   // 0 within band, 1 below band, 2 above band
replace band_status = 1 if target_type == "band" & !missing(last_val, band_low)  & last_val < band_low
replace band_status = 2 if target_type == "band" & !missing(last_val, band_high) & last_val > band_high
replace band_status = 0 if target_type == "band" & !missing(last_val) & missing(band_status)
label define band_lab 0 "Within band" 1 "Below band" 2 "Above band", replace
label values band_status band_lab
decode band_status, gen(band_status_lbl)    // text version for the Excel outputs

* below the band: increase needed, target = lower bound
replace directionality =  1        if band_status == 1
replace target_val1    = band_low  if band_status == 1
* above the band: decrease needed, target = upper bound
replace directionality = -1        if band_status == 2
replace target_val1    = band_high if band_status == 2
* within the band: target met; use a bound that gives a score <= 0
replace directionality =  1        if band_status == 0 & !missing(band_low)
replace target_val1    = band_low  if band_status == 0 & !missing(band_low)
replace directionality = -1        if band_status == 0 &  missing(band_low)
replace target_val1    = band_high if band_status == 0 &  missing(band_low)

* --- Direction depending on the value, no target (dir_threshold, e.g. AOI)
replace directionality =  1 if !missing(dir_threshold, last_val) & last_val <= dir_threshold
replace directionality = -1 if !missing(dir_threshold, last_val) & last_val >  dir_threshold

* Indicators whose direction depends on the value cannot be scored without a latest value
drop if (target_type == "band" | !missing(dir_threshold)) & missing(last_val)

* --- Trend check: if the baseline lies on the other side of the band / threshold
*     than the latest value, the trend direction is not interpretable (TA not assessed)
gen byte side_changed = 0 if target_type == "band" | !missing(dir_threshold)
replace side_changed = 1 if band_status == 2 & !missing(baseline_val, band_low)  & baseline_val < band_low
replace side_changed = 1 if band_status == 1 & !missing(baseline_val, band_high) & baseline_val > band_high
replace side_changed = 1 if !missing(dir_threshold, baseline_val, last_val) & ///
                            ((baseline_val <= dir_threshold) != (last_val <= dir_threshold))

* --- Target attainment, applying the target operator (strict or not)
gen byte target_met = .
replace target_met = (last_val <= target_val1) if target_op == "<=" & !missing(last_val, target_val1)
replace target_met = (last_val >= target_val1) if target_op == ">=" & !missing(last_val, target_val1)
replace target_met = (last_val <  target_val1) | (last_val == target_val1 & last_val_cens == "<") ///
                                               if target_op == "<"  & !missing(last_val, target_val1)
replace target_met = (last_val >  target_val1) | (last_val == target_val1 & last_val_cens == ">") ///
                                               if target_op == ">"  & !missing(last_val, target_val1)
replace target_met = (band_status == 0)        if target_type == "band"
label variable target_met "Target met (1) / not met (0), operator applied"

* --- Peer benchmark and imputed best performers, by final direction
gen double benchmark_ref = top_mean_w    if directionality ==  1
replace    benchmark_ref = bottom_mean_w if directionality == -1
gen imputed_iso = imputed_high_iso if directionality ==  1
replace imputed_iso = imputed_low_iso  if directionality == -1

label variable target_val1   "Target used in CSA"
label variable benchmark_ref "Peer benchmark (${bench_ref})"
label variable side_changed  "Baseline and latest value on opposite sides of band / threshold"

* --- Audit sheet: every input used, before any scoring
sort code
export excel iso3 area_clean code afsoutcome afstheme afssubtheme final_indicator_list ///
       indicator_name unit directionality dir_threshold target_type target_val target_year ///
       target_op band_low band_high band_status band_status_lbl side_changed target_val1 target_met ///
       baseline_year baseline_val last_year last_val ///
       benchmark_ref share_ref N_data p5_ref p95_ref min_w_ref max_w_ref min_world max_world ///
       using "${statistics}/Scoring_${iso3}_indicators_${outtag}.xlsx", ///
       firstrow(variables) sheet("inputs") sheetreplace nolabel

save "${statistics}/Scoring_${iso3}_indicators_${outtag}.dta", replace


*==============================================================================*
* SECTION 6. CURRENT STATUS ASSESSMENT (CSA)                                   *
*------------------------------------------------------------------------------*
* CSA_type (qs): 1 = distance to target; 2 = distance to peer benchmark        *
*                (no target and group coverage >= ${min_coverage});            *
*                3 = score used directly (target_type = score);                *
*                0 = not assessed.                                             *
* Score: larger positive values = larger gap; <= 0 = target/benchmark met.     *
*==============================================================================*
use "${statistics}/Scoring_${iso3}_indicators_${outtag}.dta", clear
drop if missing(last_val)

gen byte qs = 0
replace qs = 1 if !missing(target_val1)
replace qs = 2 if  missing(target_val1) & share_ref >= ${min_coverage} & !missing(share_ref)
replace qs = 3 if target_type == "score"
* Baseline-based targets without a baseline value: not assessed (no fallback to
* the benchmark, so that an indicator with a target is never scored on a benchmark)
replace qs = 0 if inlist(target_type, "double_baseline", "reduce_baseline") & missing(target_val1)

* --- 6a. Distance to target (FAO SDG progress method) ---------------------------
*   higher is better: (target - x) / (target - world min)
*   lower is better : (x - target) / (world max - target)
gen double norm_dist_target = .
replace norm_dist_target = (target_val1 - last_val) / (target_val1 - min_world + ${eps}) ///
    if qs == 1 & directionality ==  1
replace norm_dist_target = (last_val - target_val1) / (max_world - target_val1 + ${eps}) ///
    if qs == 1 & directionality == -1

* --- 6b. Distance to peer benchmark ---------------------------------------------
* (i) winsorize the country value at the group p5 / p95
gen double x_wins = last_val
replace x_wins = p5_ref  if last_val < p5_ref  & !missing(p5_ref)
replace x_wins = p95_ref if last_val > p95_ref & !missing(p95_ref)

* (ii) inverse hyperbolic sine transform (reduces skewness, defined at 0 and < 0)
gen double x_ihs     = asinh(x_wins)
gen double min_ihs   = asinh(min_w_ref)
gen double max_ihs   = asinh(max_w_ref)
gen double bench_ihs = asinh(benchmark_ref)

* (iii) min-max normalization to [0,1], oriented so that 1 = best
gen double x_norm     = (x_ihs     - min_ihs) / (max_ihs - min_ihs + ${eps})
gen double bench_norm = (bench_ihs - min_ihs) / (max_ihs - min_ihs + ${eps})
replace x_norm     = 1 - x_norm     if directionality == -1
replace bench_norm = 1 - bench_norm if directionality == -1

* (iv) normalized distance to the benchmark
gen double norm_dist_bench = (bench_norm - x_norm) / (bench_norm + ${eps}) if qs == 2

* --- 6c. CSA score: target distance when a target exists, otherwise benchmark --
*     Score indicators (qs = 3): no distance is computed; the value enters the
*     ranking directly, with its sign set so that a larger number = weaker
*     performance (as for distances): -value if higher is better, +value if
*     lower is better.
gen double norm_dist = cond(qs == 1, norm_dist_target, norm_dist_bench)
replace norm_dist = -directionality * last_val if qs == 3
replace qs = 0 if missing(norm_dist)          // inputs missing: not assessed
replace norm_dist = . if qs == 0

* --- 6d. Within-country quintile classes (5 = relatively strongest) ------------
gen byte class_norm_dist = .
quietly count if qs > 0
if r(N) >= 5 {
    _pctile norm_dist if qs > 0, p(20 40 60 80)
    local q20 = r(r1)
    local q40 = r(r2)
    local q60 = r(r3)
    local q80 = r(r4)
    replace class_norm_dist = 5 if qs > 0 & norm_dist <= `q20'
    replace class_norm_dist = 4 if qs > 0 & norm_dist >  `q20' & norm_dist <= `q40'
    replace class_norm_dist = 3 if qs > 0 & norm_dist >  `q40' & norm_dist <= `q60'
    replace class_norm_dist = 2 if qs > 0 & norm_dist >  `q60' & norm_dist <= `q80'
    replace class_norm_dist = 1 if qs > 0 & norm_dist >  `q80' & !missing(norm_dist)
}
else display as error "Fewer than 5 assessed indicators: CSA classes not computed"

label define csa_lab 1 "Relatively weakest" 2 "Relatively weak" 3 "Middle" ///
                     4 "Relatively strong" 5 "Relatively strongest", replace
label values class_norm_dist csa_lab

* target_met was set in Section 5 with the target operator: a strict target
* ("<", ">") reached exactly gives CSA score = 0 but target_met = 0.
replace target_met = . if qs != 1


*==============================================================================*
* SECTION 7. TREND ASSESSMENT (TA)                                             *
*------------------------------------------------------------------------------*
* CAGR = (latest / baseline)^(1 / years) - 1, multiplied by the direction so   *
* that positive = improvement. When a value is <= 0 the annual change of the   *
* inverse hyperbolic sine is used instead.                                     *
* Classes: 5 significant improvement (> 1%), 4 improvement (0.5-1%),           *
*          3 no change (-0.5 to 0.5%), 2 deterioration (-1 to -0.5%),          *
*          1 significant deterioration (< -1%), 9 target met.                  *
*==============================================================================*
gen years_elapsed = last_year - baseline_year

gen double CAGR = (((last_val + ${eps_ta}) / (baseline_val + ${eps_ta}))^(1 / years_elapsed)) - 1 ///
    if !missing(baseline_val, last_val) & years_elapsed > 0
gen double asinh_trend = (asinh(last_val) - asinh(baseline_val)) / years_elapsed ///
    if !missing(baseline_val, last_val) & years_elapsed > 0
replace CAGR = asinh_trend if !missing(asinh_trend) & (baseline_val <= 0 | last_val <= 0)

* Direction adjustment (band indicators use the direction resolved in Section 5)
replace CAGR = directionality * CAGR

* Band / threshold indicators whose value changed side: trend not interpretable
replace CAGR = . if side_changed == 1

gen byte class_CAGR = .
replace class_CAGR = 5 if CAGR >   ${th_hi}                        & !missing(CAGR)
replace class_CAGR = 4 if CAGR >   ${th_mid} & CAGR <=  ${th_hi}
replace class_CAGR = 3 if CAGR >= -${th_mid} & CAGR <=  ${th_mid}
replace class_CAGR = 2 if CAGR >= -${th_hi}  & CAGR <  -${th_mid}
replace class_CAGR = 1 if CAGR <  -${th_hi}

* Target met (including latest value within a target band)
if ${ta_target_met_overrides} == 1 {
    replace class_CAGR = 9 if target_met == 1
    replace CAGR       = . if target_met == 1
}

label define ta_lab 1 "Significant deterioration" 2 "Deterioration" 3 "No change" ///
                    4 "Improvement" 5 "Significant improvement" 9 "Target met", replace
label values class_CAGR ta_lab


*==============================================================================*
* SECTION 8. EXPORT                                                            *
*==============================================================================*
* Benchmark information is not relevant for target-based indicators
replace benchmark_ref = . if inlist(qs, 1, 3)
replace share_ref     = . if inlist(qs, 1, 3)
capture replace imputed_iso = "" if inlist(qs, 1, 3)   // string variable
capture replace imputed_iso = .  if inlist(qs, 1, 3)   // numeric if all empty

rename (norm_dist class_norm_dist qs CAGR class_CAGR) ///
       (CSA_score CSA_class CSA_type TA_score TA_class)
label define csatype_lab 0 "Not assessed" 1 "Target" 2 "Benchmark" 3 "Score", replace
label values CSA_type csatype_lab

* Excel output: classes are exported as numbers (nolabel option below); the
* label text is added in a separate *_lbl column. Labels stay attached in the .dta.
decode CSA_type,  gen(CSA_type_lbl)
decode CSA_class, gen(CSA_class_lbl)
decode TA_class,  gen(TA_class_lbl)

gen code_num = real(code)
sort afsoutcome afstheme afssubtheme code_num
drop code_num

local outvars iso3 area_clean afsoutcome afstheme afssubtheme final_indicator_list ///
      indicator_name code unit suitable directionality dir_threshold target_type target_op band_low band_high ///
      band_status band_status_lbl side_changed baseline_year baseline_val last_year last_val ///
      target_val1 target_year benchmark_ref share_ref imputed_iso ///
      CSA_score CSA_class CSA_class_lbl CSA_type CSA_type_lbl target_met ///
      TA_score TA_class TA_class_lbl
order `outvars'

export excel `outvars' using "${results}/scoringresult_${iso3}_${outtag}.xlsx", ///
       firstrow(variables) sheet("final_${bench_ref}") sheetreplace nolabel
save "${results}/scoringresult_${iso3}_${outtag}.dta", replace

* --- Short summary in the log
tab CSA_type
tab CSA_class, missing
tab TA_class,  missing

log close
exit
