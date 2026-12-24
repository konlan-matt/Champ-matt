# Champ-matt
Reproducible code and documentation for analysing the global health research funding landscape.

# OpenAlex health research funding: pilot analyses

Pilot code for a proposal to the OpenAlex call for a [global landscape analysis of health research funding](https://blog.openalex.org/call-for-proposals-health-research-funding-landscape/) (December 2026). It shows two things:

1. **What open funding data already reveal, and where they are thin**, using counts from the live OpenAlex API (`pilot_openalex_code_konlan.R`).
2. **A data pipeline that scales**: it downloads award records page by page, flattens them, stores them as Parquet and queries them with DuckDB (`pilot_download_awards_konlan.R`).

## Key findings (live API, 24 December 2026)

"Health" means an award or work whose main topic is in the OpenAlex Health Sciences domain. Income groups are the World Bank's current classification of the funder's (or author's) country.

| Finding | Value |
|---|---|
| Awards in OpenAlex | 15,499,636 |
| Health awards | 1,392,982 |
| ... from funders in high-income countries | 91.4% (79.4% with an amount) |
| ... from US funders | 50.6% |
| ... from funders in upper-middle-income countries | 5.3% (51.5% with an amount) |
| ... from funders in lower-middle-income countries | 1,647 awards, 0.1% (14.9% with an amount) |
| ... from funders in low-income countries | 0 |
| Health awards linked to at least one output | 31.3% |
| Health awards from funders outside high-income countries | 75,455: China and Brazil 88.6%, Ghana 0, South Africa 12 |
| Funder-linked works, 2010-2026 | 28,981,381 (health: 5,490,374) |
| 2024 health articles with an author in a low- or lower-middle-income country | 156,014 |
| ... acknowledging any funder | 16.2% (all 2024 health articles: 28.3%) |
| ... naming a funder from a low- or lower-middle-income country | 12,441 (8.0%) |
| ... naming a funder from a high-income country | 14,046 (9.0%) |

Two lessons for a funding landscape:

- **Award records alone hide funders in lower-income countries; publications reveal them.** Money, award counts and funded outputs therefore need to be measured side by side.
- **Funding metadata need checking.** For example, all 12 health awards credited to South African funders are US federal sub-awards (provenance `usaspending_subaward`). An uncritical analysis would count them as South African funding.

## Pipeline run (full download, 24 December 2026)

| Measure | Value |
|---|---|
| Health awards from funders in low- and middle-income countries | 75,455 from 16 countries |
| Run time and storage | About 15 minutes; 3.8 MB Parquet file (latest run: `results/awards_run_info.csv`) |
| API use | 518 requests ($0.05 of a free key's $1 daily budget) |
| Awards with an amount | 50.7% |
| Awards with a recipient institution | 85.6% |
| Awards linked to at least one output | 45.3% |
| Two largest funders | National Natural Science Foundation of China (26,708) and São Paulo Research Foundation, FAPESP (22,593): 65.3% of records |

Outside high-income countries, award records come from a handful of large national and state funders.

## Repository contents

| File | What it does |
|---|---|
| `pilot_openalex_code_konlan.R` | Count queries that reproduce every figure above. No API key needed; about 35 requests and about a minute to run. |
| `pilot_download_awards_konlan.R` | Downloads all health awards from funders in low- and middle-income countries, flattens the nested records, writes `data/health_awards_lmic_funders.parquet` and summarises it with DuckDB SQL. |
| `data/` | Created by `pilot_download_awards.R`: the full award records as Parquet (not tracked by git). |
| `results/` | Summary tables from the latest download run, saved by `pilot_download_awards.R` as CSV files and one Excel workbook (`awards_summaries.xlsx`): run information, overall coverage, coverage by country, top funders and record provenance. Tracked by git, so the results can be seen without running the code. |

## Requirements

- R 4.2 or later (developed with R 4.4.2).
- Packages:

  ```r
  install.packages(c("jsonlite", "dplyr", "purrr", "httr2", "DBI", "duckdb"))
  ```

- Internet access to `api.openalex.org` and `api.worldbank.org`.

## OpenAlex API key

`pilot_openalex_queries.R` works without a key.

`pilot_download_awards.R` needs a free key to page beyond the first 10,000 results of a query. Without one, it skips the countries with more than 10,000 health awards (Brazil and China) and downloads the rest. With a key, the full run downloads all 75,455 awards from 16 countries in about 15 minutes, using 518 requests (about 5% of a free key's daily budget).

To set up a key:

1. Get a free key at <https://openalex.org/settings/api-key>.
2. Add it to your user `.Renviron` file, for example with `usethis::edit_r_environ()`:

   ```
   OPENALEX_API_KEY=your-key
   OPENALEX_MAILTO=your@email   # optional: identifies your requests
   ```

3. Restart R.

Never commit `.Renviron` or your key.

## How to run

From the repository root:

```r
source("pilot_openalex_code_konlan.R")   # prints the figures in the table above
source("pilot_download_awards_konlan.R")    # downloads, stores and summarises award records
```

`pilot_download_awards.R` prints:

- the number of records, download time and Parquet file size;
- a summary by funder country: the share of awards with an amount, a recipient institution and a linked output;
- the top funders;
- where each country's records come from (`provenance`).

It also saves these tables, plus run information and overall coverage, to `results/` as CSV files and as one Excel workbook.

## Methods notes

- **Health filter:** `primary_topic.domain.id:4` (Health Sciences). The full project will replace this with a broader, validated mapping of OpenAlex topics to the UKCRC Health Research Classification System and the Global Burden of Disease causes.
- **Funder country:** the funder's home country (`funder.country_code`), not where the money was spent.
- **Income groups:** current classification from the World Bank API. Codes that OpenAlex does not accept (Channel Islands, Kosovo) are dropped.
- **Counting:** each award has one funder, so award counts can be summed across batches of countries. For works, all country codes go in one OR-filter, so a work with authors in several countries is counted once.
- **Polite use:** requests are throttled to 8 per second and retried on failure.

## Caveats

- **Changing data:** OpenAlex updates daily, so re-running gives slightly different numbers.
- **Uneven award metadata:** records from national grant databases (for example NIH RePORTER) carry amounts, dates and investigators. Records derived from Crossref often carry only a funder and a grant number.
- **Unconverted amounts:** amounts are in each funder's own currency and are not converted here.
- **Pilot only:** these are descriptive counts, not the landscape analysis itself.

## Use of AI

The scripts were developed by the author,with the help of an AI. All figures were checked against the live OpenAlex API.

## Data sources and licences

- **OpenAlex** (<https://openalex.org>): data released under CC0.
- **World Bank country classifications** (<https://data.worldbank.org>): CC BY 4.0.
- **Code:** MIT licence (see `LICENSE (yet to be done)`).

## Citation

Konlan M. OpenAlex health research funding: pilot analyses [software]. GitHub; 2026.

## Contact

Matthew Konlan, PhD candidate, School of Population and Global Health, The University of Western Australia. mattthew.konlan@research.uwa.edu.au

