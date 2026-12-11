/*******************************************************************************
* SCOPE Benchmarks — Regional/Income (Winsorized + Raw QA)
* Date: 2025-10-23
* Author: Alynn (AI translate and order code)
*
* Key fixes vs. prior version:
* - Denominators TOTAL per group/income computed on unique ISO (independent of code)
* - N_data per code×(group_id/income) counts unique ISO before collapsing
* - share = N_data / total
* - Metadata ALWAYS merged from `dict_code` (built from original input)
* - Quintiles built with `egen ... = xtile(...), nq(5)` → balanced Q1/Q5 sizes
* - Winsorized and RAW stats use unique ISO per code to avoid double counting
*******************************************************************************/

*===============================================================================
* 0) USER SETTINGS — paths, dates, parameters
*===============================================================================
clear all
set more off

* Directories
global base_dir "E:\Scoring_2026_04"
global bd_benchmark "E:\Scoring_2026_04\benchmark"

* Input data
local input_data  "$bd_benchmark\EXP_all_m49_income_final3_4_2026.dta"

* Output
local date       "2026_05_19"   // output date tag
local xlsx_out    "$bd_benchmark\benchmarks_`date'.xlsx"

* Windows
local win_min 2021
local win_max 2024
local base1 2015
local base2 2014
local base3 2013
local base4 2012

* Add manual changes
use "`input_data'", clear
* Ensure iso3 exists
capture confirm variable iso3
if _rc {
    capture confirm variable isoalpha3code
    if !_rc rename isoalpha3code iso3
}
drop if missing(iso3)
*replace Incomegroup = "Low income" if iso3 == "ETH"
*replace suitable = "N" if Indicator_name == "Average hourly earnings of employees ,bothsex [CUR_LCU]"
*replace suitable = "N" if Indicator_name == "Average hourly earnings of employees ,female [CUR_LCU]"
*replace suitable = "N" if Indicator_name == "Average hourly earnings of employees, male [CUR_LCU]"
replace Yeartothetarget = . if Indicator_name == "2.a.1 Agriculture orientation index for government expenditures"
replace target_val = "" if inlist(code,122,121,119,118,92)
replace Yeartothetarget = . if inlist(code,122,121,119,118,92)

replace target_val = "1" if code == 820
replace target_val = "5" if code == 118
replace target_val = "90" if code == 149
replace target_val = "90" if code == 150
replace target_val = "90" if code == 151
replace target_val = "1" if code == 670
replace target_val = "" if code == 675 // change in template if this is changed
replace target_val = "" if code == 676 // change in template if this is changed
replace target_val = "30" if code == 679
replace target_val = "30" if code == 680
replace target_val = "90" if code == 683
replace target_val = "1" if code == 798 // change in template if this is changed
replace target_val = "95" if code == 812
replace target_val = "95" if code == 813
replace target_val = "95" if code == 814
replace target_val = "" if code == 820
replace target_val = "" if code == 824
replace target_val = "" if code == 836


tempfile input_data2
save `input_data2', replace


*===============================================================================
* 1) MASTER (income flags) + U_GROUPS (memberships) from the SAME input
*    -> creates tempfiles `master' and `u_groups'
*===============================================================================
use "`input_data2'", clear

* Ensure iso3 exists
capture confirm variable iso3
if _rc {
    capture confirm variable isoalpha3code
    if !_rc rename isoalpha3code iso3
}
drop if missing(iso3)

* Keep columns needed for income and groups
keep iso3 Incomegroup area_clean regioncode subregioncode intermediateregioncode
     /// smallislanddevelopingstatessids
bys iso3: keep if _n==1

* ---- MASTER: income flags
gen str60 income = Incomegroup
replace income = itrim(trim(lower(income)))
gen byte inc_hi  = income=="high income"
gen byte inc_umi = income=="upper middle income"
gen byte inc_lmi = income=="lower middle income"
gen byte inc_li  = income=="low income"
tempfile master
save `master', replace

* ---- GROUPS: M49 + SIDS binaries
gen byte g19  = regioncode==19
gen byte g2   = regioncode==2
gen byte g142 = regioncode==142
gen byte g150 = regioncode==150
gen byte g9   = regioncode==9

gen byte g15  = subregioncode==15
gen byte g21  = subregioncode==21
gen byte g202 = subregioncode==202
gen byte g419 = subregioncode==419
gen byte g35  = subregioncode==35
gen byte g145  = subregioncode==145
gen byte g34  = subregioncode==34
gen byte g61  = subregioncode==61

gen byte g29  = intermediateregioncode==29
gen byte g13  = intermediateregioncode==13
gen byte g5   = intermediateregioncode==5
gen byte g14  = intermediateregioncode==14
gen byte g17  = intermediateregioncode==17
gen byte g18  = intermediateregioncode==18
gen byte g11  = intermediateregioncode==11

***gen byte g999 = smallislanddevelopingstatessids==1  // SIDS

keep iso3 g*
reshape long g, i(iso3) j(group_id)
keep if g==1
drop g

capture label drop grp_lbl
label define grp_lbl ///
    19 "Americas"  2 "Africa" 142 "Asia" 150 "Europe" 9 "Oceania" ///
    15 "Northern Africa" 21 "Northern America" 202 "Sub-Saharan Africa" ///
    419 "Latin America & Caribbean" 35 "South-eastern Asia" 29 "Caribbean" ///
    13 "Central America" 5 "South America" 14 "Eastern Africa" ///
    17 "Middle Africa" 18 "Southern Africa" 11 "Western Africa" 145 "Western Asia" 34 "Southern Asia" 61 "Polynesia"  999 "SIDS"
label values group_id grp_lbl

tempfile u_groups
save `u_groups', replace

* Pointers
local groups_map `u_groups'
local master_map `master'

*===============================================================================
* 1.B) DICTIONARY per code — normalized (includes unit)
*===============================================================================
use "`input_data2'", clear
keep code afsoutcome afstheme afssubtheme Indicator_name directionality suitable unit Yeartothetarget target_val
drop if missing(code)

* normalize code: ensure string, trimmed, uppercase
capture confirm string variable code
if _rc tostring code, replace force
replace code = upper(strtrim(code))

duplicates drop

capture noisily ///
collapse (firstnm) afsoutcome afstheme afssubtheme Indicator_name ///
                  directionality suitable unit Yeartothetarget target_val, by(code)
if _rc {
    sort code afsoutcome afstheme afssubtheme Indicator_name directionality suitable unit Yeartothetarget target_val
    by code: keep if _n==1
}
tempfile dict_code
save `dict_code', replace


*===============================================================================
* 2) PANEL — keep only needed years; ensure 'included'
*===============================================================================
use "`input_data2'", clear

capture confirm variable iso3
if _rc {
    capture confirm variable isoalpha3code
    if !_rc rename isoalpha3code iso3
}
capture confirm variable code
capture confirm variable year
capture confirm variable value

keep if inrange(year, `base4', `base1') | inrange(year, `win_min', `win_max')

capture confirm variable included
if _rc gen byte included = 1

tempfile panel
save `panel', replace


*===============================================================================
* 3) LATEST WINDOW (2021–2024): latestwindowvalue/year per iso3×code
*===============================================================================
use `panel', clear
keep if inrange(year, `win_min', `win_max')
drop if missing(value)
bys iso3 code (year): keep if _n==_N
rename value latestwindowvalue
rename year  latestwindowyear
gen byte included_win = 1
tempfile latest
save `latest', replace


*===============================================================================
* 4) BASE (no rolling): 2015 → 2014 → 2013 → 2012
*===============================================================================
use `panel', clear
keep if inlist(year, `base1', `base2', `base3', `base4')
drop if missing(value)
gen byte _prio = .
replace _prio = 1 if year==`base1'
replace _prio = 2 if missing(_prio) & year==`base2'
replace _prio = 3 if missing(_prio) & year==`base3'
replace _prio = 4 if missing(_prio) & year==`base4'
bysort iso3 code year (value): keep if _n==1
bysort iso3 code (_prio): keep if _n==1
rename year  base_year
rename value base_value
keep iso3 code base_year base_value
sort iso3 code
tempfile base
save `base', replace


*===============================================================================
* 5) LATESTBASE — exact 16 columns, normalized code, no empty metadata
*===============================================================================

* 5.0 Normalize `code` in the inputs we will use (panel-derived latest/base)
foreach f in panel latest base {
    use ``f'', clear
    capture confirm string variable code
    if _rc tostring code, replace force
    replace code = upper(strtrim(code))
	sort iso3 code
    tempfile __tmp_`f'
    save `__tmp_`f'', replace
}

* 5.1 Build the iso3×code set from latest ∪ base (one row per iso3×code)
use `__tmp_latest', clear
sort iso3 code
merge iso3 code using `__tmp_base'
keep iso3 code latestwindowyear latestwindowvalue base_year base_value

* hard filters (avoid ghost rows)
drop if missing(iso3)
drop if missing(code)
bys iso3 code: egen __any = max(!missing(latestwindowvalue) | !missing(base_value))
keep if __any
drop __any
bys iso3 code: keep if _n==1

* safety: backup code to detect corruption after joins
gen strL code_bak = code

* 5.2 Add group memberships (row per iso×code×group_id)
joinby iso3 using `u_groups'   // adds group_id only
assert code == code_bak        // ensure code did not change

* 5.3 Add income flags/category
merge m:1 iso3 using `master', nogenerate
gen str20 income_cat = ""
replace income_cat = "HighIncome"   if inc_hi==1
replace income_cat = "UpperMiddle"  if inc_umi==1
replace income_cat = "LowerMiddle"  if inc_lmi==1
replace income_cat = "LowIncome"    if inc_li==1
drop inc_hi inc_umi inc_lmi inc_li income

* 5.4 Attach canonical metadata (dict_code already normalized in step 1.B)
merge m:1 code using `dict_code', gen(_mmeta)

* 5.5 Sanitize: drop rows that cannot carry metadata or provide info
drop if missing(code)                               // e.g., CSS/TWN ghosts
drop if missing(base_value) & missing(latestwindowvalue)

* (optional) enforce full metadata for a pristine sheet — uncomment if desired
* drop if missing(Indicator_name) | missing(afsoutcome) | missing(unit)

* 5.6 Keep EXACT 16 columns and order; assert non-missing code; save
keep iso3 code group_id income_cat base_year base_value latestwindowyear latestwindowvalue ///
     afsoutcome afstheme afssubtheme Indicator_name directionality suitable unit ///
     Yeartothetarget target_val area_clean
order iso3 code group_id income_cat base_year base_value latestwindowyear latestwindowvalue ///
      afsoutcome afstheme afssubtheme Indicator_name directionality suitable unit ///
      Yeartothetarget target_val area_clean

count if missing(code)
assert r(N)==0

tempfile latestbase
save `latestbase', replace



*===============================================================================
* 6) COVERAGE — denominators and shares
*===============================================================================

*** 6.A GROUP denominator — unique ISO per group_id
use `u_groups', clear
bysort group_id iso3: keep if _n==1
gen byte one = 1
collapse (sum) total = one, by(group_id)
tempfile den_groups
save `den_groups', replace

*** 6.B GROUP coverage — N_data per code×group_id + share
use `latestbase', clear
keep iso3 code group_id latestwindowvalue
drop if missing(group_id)
bys code group_id iso3: keep if _n==1    // ensure unique ISO within code×group
gen byte has_data = !missing(latestwindowvalue)
collapse (sum) N_data = has_data, by(code group_id)
merge m:1 group_id using `den_groups', keep(match) nogenerate
gen share = N_data/total
tempfile coverage_groups
save `coverage_groups', replace

*** 6.C INCOME denominator — unique ISO per income_cat
use `latestbase', clear
keep iso3 income_cat
keep if income_cat!=""
bys income_cat iso3: keep if _n==1
gen byte one = 1
collapse (sum) total = one, by(income_cat)
tempfile den_income
save `den_income', replace

*** 6.D INCOME coverage — N_data per code×income_cat + share
use `latestbase', clear
keep iso3 code income_cat latestwindowvalue
keep if income_cat!=""
bys code income_cat iso3: keep if _n==1  // ensure unique ISO within code×income
gen byte has_data = !missing(latestwindowvalue)
collapse (sum) N_data = has_data, by(code income_cat)
merge m:1 income_cat using `den_income', keep(match) nogenerate
gen share = N_data/total
tempfile coverage_income
save `coverage_income', replace


*===============================================================================
* 7) WINSORIZATION + QUINTILES (Q1/Q5) — groups and income (balanced)
*===============================================================================

*** 7.A GROUPS — Winsor + balanced quintiles (by-position) + imputation ISO lists
use `latestbase', clear
keep iso3 code group_id latestwindowvalue
drop if missing(group_id) | missing(latestwindowvalue)

* 1) Unique ISO within code×group
bysort code group_id iso3: keep if _n==1

* 2) Winsor within code×group (bounds on original latestwindowvalue)

* Sort by group_id, code, and latestwindowvalue
gsort group_id code latestwindowvalue

* Compute rank and total N within each group_id × code
bysort group_id code: gen long rank = _n
bysort group_id code: gen long N = _N

* Compute fractional positions for interpolation
gen double pos5  = 1 + (N-1)*0.05
gen double pos95 = 1 + (N-1)*0.95

* Compute floor and fractional parts
gen long j5   = floor(pos5)
gen double g5 = pos5 - j5

gen long j95   = floor(pos95)
gen double g95 = pos95 - j95

* Interpolate 5th and 95th percentiles
bysort group_id code (latestwindowvalue): gen double p5_w  = latestwindowvalue[j5] + g5 * (latestwindowvalue[min(j5+1,N)] - latestwindowvalue[j5])
bysort group_id code (latestwindowvalue): gen double p95_w = latestwindowvalue[j95] + g95 * (latestwindowvalue[min(j95+1,N)] - latestwindowvalue[j95])

* flags of values truncated by winsor bounds (on original values)
gen byte imputed_low  = (latestwindowvalue < p5_w)  if !missing(latestwindowvalue)
gen byte imputed_high = (latestwindowvalue > p95_w) if !missing(latestwindowvalue)

* apply winsorization to working value
gen double lw_w = latestwindowvalue
replace lw_w = p5_w  if lw_w < p5_w
replace lw_w = p95_w if lw_w > p95_w

* 3) Balanced quintiles by ranked position within code×group
bysort code group_id (lw_w): gen long __pos = _n
bysort code group_id:       gen long __N   = _N
gen byte quint_w = ceil(5*__pos/__N)

* 4) Q1/Q5 sizes, ISO lists, and means
gen byte q1 = (quint_w==1)
gen byte q5 = (quint_w==5)
bys code group_id: egen q1_n = total(q1)
bys code group_id: egen q5_n = total(q5)

gen strL q1_iso = cond(q1, iso3, "")
gen strL q5_iso = cond(q5, iso3, "")
bys code group_id: replace q1_iso = cond(_n==1, q1_iso, q1_iso[_n-1] + " " + q1_iso)
bys code group_id: replace q5_iso = cond(_n==1, q5_iso, q5_iso[_n-1] + " " + q5_iso)

bys code group_id: egen bottom_mean_w = mean(cond(q1, lw_w, .))
bys code group_id: egen top_mean_w    = mean(cond(q5, lw_w, .))
bys code group_id: egen mean_w        = mean(lw_w)
bys code group_id: egen N_data_w      = count(lw_w)

* 5) Imputation ISO lists (QA)
gen strL imputed_low_iso  = cond(imputed_low,  iso3, "")
gen strL imputed_high_iso = cond(imputed_high, iso3, "")
bys code group_id: replace imputed_low_iso  = cond(_n==1, imputed_low_iso,  imputed_low_iso[_n-1]  + " " + imputed_low_iso)
bys code group_id: replace imputed_high_iso = cond(_n==1, imputed_high_iso, imputed_high_iso[_n-1] + " " + imputed_high_iso)

* 6) Keep one row per code×group and save
bys code group_id: keep if _n==_N
keep code group_id p5_w p95_w N_data_w mean_w bottom_mean_w top_mean_w q1_n q5_n q1_iso q5_iso imputed_low_iso imputed_high_iso
tempfile groups_quintiles
save `groups_quintiles', replace



*** 7.B INCOME — Winsor + balanced quintiles (by-position) + imputation ISO lists
use `latestbase', clear
keep iso3 code income_cat latestwindowvalue
drop if missing(income_cat) | missing(latestwindowvalue)

* 1) Unique ISO within code×income
bysort code income_cat iso3: keep if _n==1

* 2) Winsor within code×income (bounds on original latestwindowvalue)
* Sort by income_cat, code, and latestwindowvalue
gsort income_cat code latestwindowvalue

* Compute rank and total N within each income_cat × code
bysort income_cat code: gen long rank = _n
bysort income_cat code: gen long N = _N

* Compute fractional positions for interpolation
gen double pos5  = 1 + (N-1)*0.05
gen double pos95 = 1 + (N-1)*0.95

* Compute floor and fractional parts
gen long j5   = floor(pos5)
gen double g5 = pos5 - j5

gen long j95   = floor(pos95)
gen double g95 = pos95 - j95

* Interpolate 5th and 95th percentiles
bysort income_cat code (latestwindowvalue): gen double p5_w  = latestwindowvalue[j5] + g5 * (latestwindowvalue[min(j5+1,N)] - latestwindowvalue[j5])
bysort income_cat code (latestwindowvalue): gen double p95_w = latestwindowvalue[j95] + g95 * (latestwindowvalue[min(j95+1,N)] - latestwindowvalue[j95])

* flags of values truncated by winsor bounds (on original values)
gen byte imputed_low  = (latestwindowvalue < p5_w)  if !missing(latestwindowvalue)
gen byte imputed_high = (latestwindowvalue > p95_w) if !missing(latestwindowvalue)

* apply winsorization to working value
gen double lw_w = latestwindowvalue
replace lw_w = p5_w  if lw_w < p5_w
replace lw_w = p95_w if lw_w > p95_w

* 3) Balanced quintiles by ranked position within code×income
bysort code income_cat (lw_w): gen long __pos = _n
bysort code income_cat:       gen long __N   = _N
gen byte quint_w = ceil(5*__pos/__N)

* 4) Q1/Q5 sizes, ISO lists, and means
gen byte q1 = (quint_w==1)
gen byte q5 = (quint_w==5)
bys code income_cat: egen q1_n = total(q1)
bys code income_cat: egen q5_n = total(q5)

gen strL q1_iso = cond(q1, iso3, "")
gen strL q5_iso = cond(q5, iso3, "")
bys code income_cat: replace q1_iso = cond(_n==1, q1_iso, q1_iso[_n-1] + " " + q1_iso)
bys code income_cat: replace q5_iso = cond(_n==1, q5_iso, q5_iso[_n-1] + " " + q5_iso)

bys code income_cat: egen bottom_mean_w = mean(cond(q1, lw_w, .))
bys code income_cat: egen top_mean_w    = mean(cond(q5, lw_w, .))
bys code income_cat: egen mean_w        = mean(lw_w)
bys code income_cat: egen N_data_w      = count(lw_w)

* 5) Imputation ISO lists (QA)
gen strL imputed_low_iso  = cond(imputed_low,  iso3, "")
gen strL imputed_high_iso = cond(imputed_high, iso3, "")
bys code income_cat: replace imputed_low_iso  = cond(_n==1, imputed_low_iso,  imputed_low_iso[_n-1]  + " " + imputed_low_iso)
bys code income_cat: replace imputed_high_iso = cond(_n==1, imputed_high_iso, imputed_high_iso[_n-1] + " " + imputed_high_iso)

* 6) Keep one row per code×income and save
bys code income_cat: keep if _n==_N
keep code income_cat p5_w p95_w N_data_w mean_w bottom_mean_w top_mean_w q1_n q5_n q1_iso q5_iso imputed_low_iso imputed_high_iso
tempfile income_quintiles
save `income_quintiles', replace





*===============================================================================
* 7.c) WORLD — WINSOR (unique ISO per code) + dict_code metadata
*===============================================================================
use `latestbase', clear
keep code iso3 latestwindowvalue
drop if missing(latestwindowvalue)
bysort code iso3: keep if _n==1

gsort code latestwindowvalue

* Compute N and rank within code
bysort code: gen long rank = _n
bysort code: gen long N = _N

* Compute fractional positions
gen double pos5  = 1 + (N-1)*0.05
gen double pos95 = 1 + (N-1)*0.95

* Compute floor and fraction for interpolation
gen long j5   = floor(pos5)
gen double g5 = pos5 - j5

gen long j95   = floor(pos95)
gen double g95 = pos95 - j95

* Interpolate p5 and p95
bysort code (latestwindowvalue): gen double p5_w  = latestwindowvalue[j5] + g5 * (latestwindowvalue[min(j5+1,N)] - latestwindowvalue[j5])
bysort code (latestwindowvalue): gen double p95_w = latestwindowvalue[j95] + g95 * (latestwindowvalue[min(j95+1,N)] - latestwindowvalue[j95])

gen double val_w = latestwindowvalue
replace val_w = p5_w  if val_w < p5_w
replace val_w = p95_w if val_w > p95_w

collapse (count) N_data_w=val_w (mean) mean_w=val_w (sd) sd_w=val_w ///
         (p5) p5_w=val_w (p95) p95_w=val_w (min) min_w=val_w (max) max_w=val_w, by(code)

merge m:1 code using `dict_code', keep(master match) nogenerate
order code N_data_w mean_w sd_w p5_w p95_w min_w max_w ///
      afsoutcome afstheme afssubtheme Indicator_name suitable ///
      directionality target_val Yeartothetarget
tempfile world_winsor_stats
save `world_winsor_stats', replace


*===============================================================================
* 7.d) GROUP — WINSOR per code×group_id (unique ISO) + dict_code
*===============================================================================
use `latestbase', clear
keep code group_id iso3 latestwindowvalue
drop if missing(group_id) | missing(latestwindowvalue)
bysort code group_id iso3: keep if _n==1

* Sort by group_id, code, and latestwindowvalue
gsort group_id code latestwindowvalue

* Compute rank and total N within each group_id × code
bysort group_id code: gen long rank = _n
bysort group_id code: gen long N = _N

* Compute fractional positions for interpolation
gen double pos5  = 1 + (N-1)*0.05
gen double pos95 = 1 + (N-1)*0.95

* Compute floor and fractional parts
gen long j5   = floor(pos5)
gen double g5 = pos5 - j5

gen long j95   = floor(pos95)
gen double g95 = pos95 - j95

* Interpolate 5th and 95th percentiles
bysort group_id code (latestwindowvalue): gen double p5_w  = latestwindowvalue[j5] + g5 * (latestwindowvalue[min(j5+1,N)] - latestwindowvalue[j5])
bysort group_id code (latestwindowvalue): gen double p95_w = latestwindowvalue[j95] + g95 * (latestwindowvalue[min(j95+1,N)] - latestwindowvalue[j95])

gen double val_w = latestwindowvalue
replace val_w = p5_w  if val_w < p5_w
replace val_w = p95_w if val_w > p95_w

collapse (count) N_data_w=val_w (mean) mean_w=val_w (sd) sd_w=val_w ///
         (p5) p5_w=val_w (p95) p95_w=val_w (min) min_w=val_w (max) max_w=val_w, by(code group_id)

merge m:1 code using `dict_code', keep(master match) nogenerate
order code group_id N_data_w mean_w sd_w p5_w p95_w min_w max_w ///
      afsoutcome afstheme afssubtheme Indicator_name suitable ///
      directionality target_val Yeartothetarget
tempfile stats_win_by_group
save `stats_win_by_group', replace


*===============================================================================
* 7.e) INCOME — WINSOR per code×income_cat (unique ISO) + dict_code
*===============================================================================
use `latestbase', clear
keep code income_cat iso3 latestwindowvalue
drop if missing(income_cat) | missing(latestwindowvalue)
bysort code income_cat iso3: keep if _n==1

gsort income_cat code latestwindowvalue

* Compute rank and total N within each income_cat × code
bysort income_cat code: gen long rank = _n
bysort income_cat code: gen long N = _N

* Compute fractional positions for interpolation
gen double pos5  = 1 + (N-1)*0.05
gen double pos95 = 1 + (N-1)*0.95

* Compute floor and fractional parts
gen long j5   = floor(pos5)
gen double g5 = pos5 - j5

gen long j95   = floor(pos95)
gen double g95 = pos95 - j95

* Interpolate 5th and 95th percentiles
bysort income_cat code (latestwindowvalue): gen double p5_w  = latestwindowvalue[j5] + g5 * (latestwindowvalue[min(j5+1,N)] - latestwindowvalue[j5])
bysort income_cat code (latestwindowvalue): gen double p95_w = latestwindowvalue[j95] + g95 * (latestwindowvalue[min(j95+1,N)] - latestwindowvalue[j95])

gen double val_w = latestwindowvalue
replace val_w = p5_w  if val_w < p5_w
replace val_w = p95_w if val_w > p95_w

collapse (count) N_data_w=val_w (mean) mean_w=val_w (sd) sd_w=val_w ///
         (p5) p5_w=val_w (p95) p95_w=val_w (min) min_w=val_w (max) max_w=val_w, by(code income_cat)

merge m:1 code using `dict_code', keep(master match) nogenerate
order code income_cat N_data_w mean_w sd_w p5_w p95_w min_w max_w ///
      afsoutcome afstheme afssubtheme Indicator_name suitable ///
      directionality target_val Yeartothetarget
tempfile stats_win_by_income
save `stats_win_by_income', replace


*===============================================================================
* 8) RAW QA (no winsor) — groups, income and world (unique ISO)
*===============================================================================

*** 8.A GROUPS — RAW
use `latestbase', clear
keep iso3 code group_id latestwindowvalue
drop if missing(group_id)
bys code group_id iso3: keep if _n==1
gen byte has_data = !missing(latestwindowvalue)
bys code group_id: egen N_data_nw = total(has_data)
bys code group_id: egen mean_nw   = mean(latestwindowvalue)
bys code group_id: egen sd_nw     = sd(latestwindowvalue)
* Sort by group_id, code, and latestwindowvalue
gsort group_id code latestwindowvalue

* Compute rank and total N within each group_id × code
bysort group_id code: gen long rank = _n
bysort group_id code: gen long N = _N

* Compute fractional positions for interpolation
gen double pos5  = 1 + (N-1)*0.05
gen double pos95 = 1 + (N-1)*0.95

* Compute floor and fractional parts
gen long j5   = floor(pos5)
gen double g5 = pos5 - j5

gen long j95   = floor(pos95)
gen double g95 = pos95 - j95

* Interpolate 5th and 95th percentiles
bysort group_id code (latestwindowvalue): gen double p5_nw  = latestwindowvalue[j5] + g5 * (latestwindowvalue[min(j5+1,N)] - latestwindowvalue[j5])
bysort group_id code (latestwindowvalue): gen double p95_nw = latestwindowvalue[j95] + g95 * (latestwindowvalue[min(j95+1,N)] - latestwindowvalue[j95])

bys code group_id: egen min_nw    = min(latestwindowvalue)
bys code group_id: egen max_nw    = max(latestwindowvalue)
bys code group_id: keep if _n==_N
keep code group_id N_data_nw mean_nw sd_nw p5_nw p95_nw min_nw max_nw
tempfile raw_groups
save `raw_groups', replace

*** 8.B INCOME — RAW
use `latestbase', clear
keep iso3 code income_cat latestwindowvalue
drop if missing(income_cat)
bys code income_cat iso3: keep if _n==1
gen byte has_data = !missing(latestwindowvalue)
bys code income_cat: egen N_data_nw = total(has_data)
bys code income_cat: egen mean_nw   = mean(latestwindowvalue)
bys code income_cat: egen sd_nw     = sd(latestwindowvalue)
gsort income_cat code latestwindowvalue

* Compute rank and total N within each income_cat × code
bysort income_cat code: gen long rank = _n
bysort income_cat code: gen long N = _N

* Compute fractional positions for interpolation
gen double pos5  = 1 + (N-1)*0.05
gen double pos95 = 1 + (N-1)*0.95

* Compute floor and fractional parts
gen long j5   = floor(pos5)
gen double g5 = pos5 - j5

gen long j95   = floor(pos95)
gen double g95 = pos95 - j95

* Interpolate 5th and 95th percentiles
bysort income_cat code (latestwindowvalue): gen double p5_nw  = latestwindowvalue[j5] + g5 * (latestwindowvalue[min(j5+1,N)] - latestwindowvalue[j5])
bysort income_cat code (latestwindowvalue): gen double p95_nw = latestwindowvalue[j95] + g95 * (latestwindowvalue[min(j95+1,N)] - latestwindowvalue[j95])

bys code income_cat: egen min_nw    = min(latestwindowvalue)
bys code income_cat: egen max_nw    = max(latestwindowvalue)
bys code income_cat: keep if _n==_N
keep code income_cat N_data_nw mean_nw sd_nw p5_nw p95_nw min_nw max_nw
tempfile raw_income
save `raw_income', replace

*** 8.C WORLD — RAW (unique ISO)
use `latestbase', clear
keep code iso3 latestwindowvalue
drop if missing(latestwindowvalue)
bysort code iso3: keep if _n==1
collapse (count) N_data_nw=latestwindowvalue (mean) mean_nw=latestwindowvalue (sd) sd_nw=latestwindowvalue ///
         (p5) p5_nw=latestwindowvalue (p95) p95_nw=latestwindowvalue (min) min_nw=latestwindowvalue (max) max_nw=latestwindowvalue, by(code)
merge m:1 code using `dict_code', keep(master match) nogenerate
order code N_data_nw mean_nw sd_nw p5_nw p95_nw min_nw max_nw ///
      afsoutcome afstheme afssubtheme Indicator_name suitable ///
      directionality target_val Yeartothetarget
tempfile world_raw_stats
save `world_raw_stats', replace


*===============================================================================
* 9) EXPORTS — coverage, winsor, raw, and country_latest_base
*===============================================================================

*** 9.A GROUPS (coverage + winsor + raw) + metadata
use `coverage_groups', clear
merge 1:1 code group_id using `groups_quintiles', nogenerate
merge 1:1 code group_id using `raw_groups',      nogenerate
merge m:1 code using `dict_code', nogenerate

* Safety: ensure imputation columns exist even if quintiles block didn't produce them
capture confirm variable imputed_low_iso
if _rc gen strL imputed_low_iso = ""
capture confirm variable imputed_high_iso
if _rc gen strL imputed_high_iso = ""

keep code afsoutcome afstheme afssubtheme Indicator_name suitable directionality ///
     target_val Yeartothetarget group_id N_data total share ///
     p5_w p95_w mean_w bottom_mean_w top_mean_w q1_n q5_n q1_iso q5_iso ///
     mean_nw sd_nw p5_nw p95_nw min_nw max_nw imputed_low_iso imputed_high_iso
order code afsoutcome afstheme afssubtheme Indicator_name suitable directionality ///
     target_val Yeartothetarget group_id N_data total share ///
     p5_w p95_w mean_w bottom_mean_w top_mean_w q1_n q5_n q1_iso q5_iso ///
     mean_nw sd_nw p5_nw p95_nw min_nw max_nw imputed_low_iso imputed_high_iso

tempfile bench_groups
save `bench_groups', replace
export excel using "`xlsx_out'", sheet("bench_groups") firstrow(variables) sheetreplace

*** 9.B INCOME (coverage + winsor + raw) + metadata
use `coverage_income', clear
merge 1:1 code income_cat using `income_quintiles', nogenerate
merge 1:1 code income_cat using `raw_income',      nogenerate
merge m:1 code using `dict_code', nogenerate

* Safety: ensure imputation columns exist even if quintiles block didn't produce them
capture confirm variable imputed_low_iso
if _rc gen strL imputed_low_iso = ""
capture confirm variable imputed_high_iso
if _rc gen strL imputed_high_iso = ""

order code income_cat N_data total share ///
      p5_w p95_w mean_w bottom_mean_w top_mean_w q1_n q5_n q1_iso q5_iso ///
      mean_nw sd_nw p5_nw p95_nw min_nw max_nw imputed_low_iso imputed_high_iso

tempfile bench_income
save `bench_income', replace
export excel using "`xlsx_out'", sheet("bench_income") firstrow(variables) sheetreplace

*** 9.C COUNTRY_LATEST_BASE — exact 16 columns
use `latestbase', clear
*replace suitable = "Y" if Indicator_name == "Prevalence of obesity in the adult population (18 years and older) [%]"
export excel using "`xlsx_out'", sheet("country_latest_base") firstrow(variables) sheetreplace

*** 9.E WORLD (winsor)
use `world_winsor_stats', clear
export excel using "`xlsx_out'", sheet("world_winsor_stats") firstrow(variables) sheetreplace

*** 9.F GROUP (winsor)
use `stats_win_by_group', clear
export excel using "`xlsx_out'", sheet("world_winsor_by_group") firstrow(variables) sheetreplace

*** 9.G INCOME (winsor)
use `stats_win_by_income', clear
export excel using "`xlsx_out'", sheet("world_winsor_by_income") firstrow(variables) sheetreplace

*** 9.H WORLD (raw)
use `world_raw_stats', clear
export excel using "`xlsx_out'", sheet("world_raw_stats") firstrow(variables) sheetreplace

*** 10.I MERGED (for scoring)
use `stats_win_by_group', clear
decode group_id, gen(group_id2)
drop group_id
ren group_id2 group_id
sort code group_id
gen merge_code = code + group_id
sort merge_code
tempfile for_merge1
save `for_merge1', replace

use `bench_groups', clear
decode group_id, gen(group_id2)
drop group_id
ren group_id2 group_id
sort code group_id
gen merge_code = code + group_id
sort merge_code
merge 1:1 merge_code using `for_merge1'
tempfile bench_groups_f
save `bench_groups_f', replace

use `stats_win_by_income', clear
ren income_cat group_id
sort code group_id
gen merge_code = code + group_id
sort merge_code
tempfile for_merge2
save `for_merge2', replace

use `bench_income', clear
ren income_cat group_id
sort code group_id
gen merge_code = code + group_id
sort merge_code
merge 1:1 merge_code using `for_merge2'
tempfile bench_income_f
save `bench_income_f', replace

use `world_winsor_stats', clear
gen group_id = "World"
sort code group_id
gen merge_code = code + group_id
tempfile for_merge3
save `for_merge3', replace

use `world_raw_stats', clear
gen group_id = "World"
sort code group_id
gen merge_code = code + group_id
merge 1:1 merge_code using `for_merge3'
tempfile bench_world_f
save `bench_world_f', replace

use `bench_groups_f', clear
append using `bench_income_f'
sort code group_id
tempfile append1
save `append1', replace

use `append1', clear
sort code group_id
append using `bench_world_f'
sort code 
*replace suitable = "Y" if Indicator_name == "Prevalence of obesity in the adult population (18 years and older) [%]"

export excel using "`xlsx_out'", sheet("scoring_file") firstrow(variables) sheetreplace

di as txt ">>> DONE. Output: `xlsx_out'"
