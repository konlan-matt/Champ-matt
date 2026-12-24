# =============================================================================
# Pilot queries for the OpenAlex call: global landscape of health research funding
# Author: Matthew Konlan (PhD candidate, The University of Western Australia)
# First run: 24 December 2026 (live OpenAlex API; results change as data update)
# =============================================================================

library(jsonlite)
library(dplyr)

mailto <- Sys.getenv("OPENALEX_MAILTO")

oa_count <- function(entity, filter = "") {
  url <- paste0("https://api.openalex.org/", entity, "?per_page=1",
                if (nzchar(mailto)) paste0("&mailto=", mailto) else "",
                if (nzchar(filter)) paste0("&filter=", utils::URLencode(filter, reserved = TRUE)) else "")
  fromJSON(url)$meta$count
}

# World Bank income groups, keeping ISO 3166 alpha-2 codes that OpenAlex accepts
wb <- fromJSON("https://api.worldbank.org/v2/country?format=json&per_page=400")[[2]]
wb <- tibble(iso2 = wb$iso2Code, income = wb$incomeLevel$id, region = wb$region$id) |>
  filter(region != "NA", income %in% c("HIC", "UMC", "LMC", "LIC"),
         grepl("^[A-Z]{2}$", iso2), !iso2 %in% c("JG", "XK"))

health <- "primary_topic.domain.id:4"

# 1. Health awards by the income group of the funder's country, and share with an amount
count_by_group <- function(codes, extra = "") {
  chunks <- split(codes, ceiling(seq_along(codes) / 40))
  sum(vapply(chunks, \(ch) oa_count("awards", paste0(health, extra, ",funder.country_code:",
                                                     paste(ch, collapse = "|"))), numeric(1)))
}
total_health_awards <- oa_count("awards", health)
awards_by_income <- wb |>
  summarise(codes = list(iso2), countries = n(), .by = income) |>
  mutate(health_awards        = vapply(codes, count_by_group, numeric(1)),
         with_amount          = vapply(codes, \(cc) count_by_group(cc, ",amount:>0"), numeric(1)),
         pct_of_health_awards = round(100 * health_awards / total_health_awards, 1),
         pct_with_amount      = round(100 * with_amount / health_awards, 1)) |>
  select(-codes) |>
  arrange(match(income, c("HIC", "UMC", "LMC", "LIC")))
us_share <- round(100 * oa_count("awards", paste0(health, ",funder.country_code:US")) /
                    total_health_awards, 1)

# 2. Health articles published in 2024 with at least one author in a low- or
#    lower-middle-income country: funder acknowledgements and funder country
lmic <- paste(wb$iso2[wb$income %in% c("LIC", "LMC")], collapse = "|")
hic  <- paste(wb$iso2[wb$income == "HIC"], collapse = "|")
base <- paste0(health, ",publication_year:2024,type:article,authorships.institutions.country_code:", lmic)
works_lmic <- c(
  articles    = oa_count("works", base),
  any_funder  = oa_count("works", paste0(base, ",funders.id:!null")),
  lmic_funder = oa_count("works", paste0(base, ",funders.country_code:", lmic)),
  hic_funder  = oa_count("works", paste0(base, ",funders.country_code:", hic))
)
all_2024 <- paste0(health, ",publication_year:2024,type:article")
works_all <- c(articles   = oa_count("works", all_2024),
               any_funder = oa_count("works", paste0(all_2024, ",funders.id:!null")))

# 3. Scale of the data, links between awards and outputs, and concentration of
#    award records outside high-income countries
scale <- c(
  all_awards               = oa_count("awards"),
  funded_works_2010_2026   = oa_count("works", "publication_year:2010-2026,funders.id:!null"),
  health_works_2010_2026   = oa_count("works", paste0(health, ",publication_year:2010-2026,funders.id:!null")),
  health_awards_linked_pct = round(100 * oa_count("awards", paste0(health, ",funded_outputs_count:>0")) /
                                     total_health_awards, 1)
)
non_hic_awards <- sum(awards_by_income$health_awards[awards_by_income$income != "HIC"])
by_country <- sapply(c(CN = "CN", BR = "BR", GH = "GH", ZA = "ZA"),
                     \(cc) oa_count("awards", paste0(health, ",funder.country_code:", cc)))
cn_br_share_of_non_hic <- round(100 * sum(by_country[c("CN", "BR")]) / non_hic_awards, 1)

# Results
total_health_awards
us_share
awards_by_income
works_lmic
round(100 * works_lmic[-1] / works_lmic[["articles"]], 1)
round(100 * works_all[["any_funder"]] / works_all[["articles"]], 1)
scale
non_hic_awards
by_country
cn_br_share_of_non_hic
