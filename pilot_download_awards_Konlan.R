# =============================================================================
# Pilot data pipeline: OpenAlex API -> flat table -> Parquet -> DuckDB SQL
# Author: Matthew Konlan | First run: 24 December 2026
#
# Downloads every OpenAlex award whose main topic is in the health sciences
# and whose funder is in a low- or middle-income country (World Bank groups),
# using cursor paging, stores it as Parquet and summarises it with DuckDB.
# The same pipeline scales to all 15.5 million awards and approximately 29 million
# funder-linked works (2010-2026) with the elevated API key or the snapshot.
#
# Run from the repository root. Outputs: data/ (Parquet, not tracked) and results/ (CSV and Excel summaries).
# =============================================================================

library(httr2)
library(jsonlite)
library(dplyr)
library(purrr)
library(DBI)
library(duckdb)

out_dir <- "data"   # relative to the repository root
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
parquet_file <- file.path(out_dir, "health_awards_lmic_funders.parquet")

mailto  <- Sys.getenv("OPENALEX_MAILTO")
api_key <- Sys.getenv("OPENALEX_API_KEY")
`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

oa_request <- function(endpoint, ...) {
  req <- request(paste0("https://api.openalex.org/", endpoint)) |>
    req_url_query(..., mailto = if (nzchar(mailto)) mailto) |>
    req_retry(max_tries = 5) |>
    req_throttle(rate = 8)          # stay under the per-second request limit
  # Send the key as a header so it never appears in URLs, error messages or logs
  if (nzchar(api_key)) req <- req_auth_bearer_token(req, api_key)
  req
}

# Low- and middle-income countries (World Bank), ISO codes accepted by OpenAlex
wb <- fromJSON("https://api.worldbank.org/v2/country?format=json&per_page=400")[[2]]
lmic <- tibble(iso2 = wb$iso2Code, income = wb$incomeLevel$id, region = wb$region$id) |>
  filter(region != "NA", income %in% c("UMC", "LMC", "LIC"),
         grepl("^[A-Z]{2}$", iso2), !iso2 %in% c("XK"))

health <- "primary_topic.domain.id:4"
fields <- c("id", "display_name", "funder", "funder_award_id", "amount", "currency",
            "start_year", "end_year", "funding_type", "provenance", "primary_topic",
            "institution_awarded", "lead_investigator", "funded_outputs_count")

# One award (nested JSON) -> one flat row
flatten_award <- function(x) {
  inst <- x$institution_awarded
  tibble(
    award_id          = x$id,
    title             = x$display_name %||% NA_character_,
    funder_id         = x$funder$id %||% NA_character_,
    funder_name       = x$funder$display_name %||% NA_character_,
    funder_award_id   = x$funder_award_id %||% NA_character_,
    amount            = as.numeric(x$amount %||% NA),
    currency          = x$currency %||% NA_character_,
    start_year        = as.integer(x$start_year %||% NA),
    end_year          = as.integer(x$end_year %||% NA),
    funding_type      = x$funding_type %||% NA_character_,
    provenance        = x$provenance %||% NA_character_,
    topic             = x$primary_topic$display_name %||% NA_character_,
    field             = x$primary_topic$field$display_name %||% NA_character_,
    recipient_country = if (length(inst)) inst[[1]]$country_code %||% NA_character_ else NA_character_,
    pi_country        = x$lead_investigator$affiliation$country %||% NA_character_,
    n_outputs         = as.integer(x$funded_outputs_count %||% NA)
  )
}

# All awards matching a filter, 200 per page. With a (free) API key the cursor
# pages through any number of results; without one, OpenAlex allows page-based
# paging through the first 10,000 results only.
fetch_awards <- function(filter, n_expected) {
  use_cursor <- nzchar(api_key)
  if (!use_cursor && n_expected > 10000) {
    stop("Over 10,000 results: set OPENALEX_API_KEY (free key at https://openalex.org/settings/api-key)")
  }
  rows <- list()
  cursor <- "*"
  page <- 1
  repeat {
    req <- if (use_cursor) {
      oa_request("awards", filter = filter, `per-page` = 200, cursor = cursor, select = paste(fields, collapse = ","))
    } else {
      oa_request("awards", filter = filter, `per-page` = 200, page = page, select = paste(fields, collapse = ","))
    }
    res <- req |> req_perform() |> resp_body_json(simplifyVector = FALSE)
    if (length(res$results) == 0) break
    rows <- c(rows, map(res$results, flatten_award))
    if (use_cursor) {
      cursor <- res$meta$next_cursor
      if (is.null(cursor)) break
    } else {
      page <- page + 1
    }
  }
  bind_rows(rows)
}

count_awards <- function(filter) {
  oa_request("awards", filter = filter, `per-page` = 1) |>
    req_perform() |>
    resp_body_json() |>
    pluck("meta", "count")
}

# Countries with at least one health award, then download them all
lmic$n_api <- map_dbl(lmic$iso2, \(cc) count_awards(paste0(health, ",funder.country_code:", cc)))
to_fetch <- filter(lmic, n_api > 0)
skipped  <- to_fetch[0, ]
if (!nzchar(api_key)) {
  skipped  <- filter(to_fetch, n_api > 10000)
  to_fetch <- filter(to_fetch, n_api <= 10000)
  if (nrow(skipped) > 0) {
    message("Skipped without an API key (over 10,000 awards): ",
            paste0(skipped$iso2, " (", skipped$n_api, ")", collapse = ", "))
  }
}
t0 <- Sys.time()
awards <- map2_dfr(to_fetch$iso2, to_fetch$income, \(cc, inc) {
  fetch_awards(paste0(health, ",funder.country_code:", cc), n_expected = to_fetch$n_api[to_fetch$iso2 == cc]) |>
    mutate(funder_country = cc, income = inc)
})
download_minutes <- round(as.numeric(difftime(Sys.time(), t0, units = "mins")), 1)

# Store as Parquet and query with DuckDB
con <- dbConnect(duckdb())
duckdb_register(con, "awards_df", awards)
dbExecute(con, sprintf("COPY awards_df TO '%s' (FORMAT PARQUET, COMPRESSION ZSTD)", parquet_file))

summary_by_country <- dbGetQuery(con, sprintf("
  SELECT funder_country, income,
         COUNT(*)                                   AS awards,
         ROUND(100 * AVG((amount IS NOT NULL)::INT), 1)            AS pct_with_amount,
         ROUND(100 * AVG((recipient_country IS NOT NULL)::INT), 1) AS pct_with_recipient,
         ROUND(100 * AVG((n_outputs > 0)::INT), 1)                 AS pct_linked_to_outputs,
         COUNT(DISTINCT funder_id)                  AS funders
  FROM read_parquet('%s')
  GROUP BY funder_country, income
  ORDER BY awards DESC", parquet_file))

top_funders <- dbGetQuery(con, sprintf("
  SELECT funder_name, funder_country, COUNT(*) AS awards
  FROM read_parquet('%s')
  GROUP BY funder_name, funder_country
  ORDER BY awards DESC
  LIMIT 10", parquet_file))
# Where each country's award records come from (e.g.Ghana: US federal sub-awards)
provenance_by_country <- dbGetQuery(con, sprintf("
  SELECT funder_country, provenance, COUNT(*) AS awards
  FROM read_parquet('%s')
  GROUP BY funder_country, provenance
  ORDER BY funder_country, awards DESC", parquet_file))
overall <- dbGetQuery(con, sprintf("
  SELECT COUNT(*)                                                  AS awards,
         COUNT(DISTINCT funder_country)                            AS countries,
         COUNT(DISTINCT funder_id)                                 AS funders,
         ROUND(100 * AVG((amount IS NOT NULL)::INT), 1)            AS pct_with_amount,
         ROUND(100 * AVG((recipient_country IS NOT NULL)::INT), 1) AS pct_with_recipient,
         ROUND(100 * AVG((n_outputs > 0)::INT), 1)                 AS pct_linked_to_outputs
  FROM read_parquet('%s')", parquet_file))
overall$pct_top2_funders <- round(100 * sum(head(top_funders$awards, 2)) / overall$awards, 1)
dbDisconnect(con, shutdown = TRUE)

# Save summary tables to results/ (tracked in git, unlike data/) as CSV and Excel
results_dir <- "results"
dir.create(results_dir, showWarnings = FALSE)
run_info <- tibble(
  run_date            = as.character(Sys.Date()),
  api_key_used        = nzchar(api_key),
  countries_with_data = nrow(to_fetch),
  countries_skipped   = nrow(skipped),
  records             = nrow(awards),
  download_minutes    = download_minutes,
  parquet_mb          = round(file.size(parquet_file) / 1e6, 1)
)
results <- list(
  run_info    = run_info,
  overall     = overall,
  by_country  = summary_by_country,
  top_funders = top_funders,
  provenance  = provenance_by_country
)
# write_excel_csv adds a byte-order mark so accented funder names display correctly in Excel
iwalk(results, \(tab, name) readr::write_excel_csv(tab, file.path(results_dir, paste0("awards_", name, ".csv"))))
writexl::write_xlsx(results, file.path(results_dir, "awards_summaries.xlsx"))

# Checks and results
stopifnot(nrow(awards) == sum(to_fetch$n_api), !anyDuplicated(awards$award_id))
c(records = nrow(awards), countries = nrow(to_fetch), minutes = download_minutes,
  parquet_mb = round(file.size(parquet_file) / 1e6, 1),
  skipped_countries = nrow(skipped), skipped_awards = sum(skipped$n_api))
summary_by_country
top_funders
provenance_by_country
overall
list.files(results_dir)
