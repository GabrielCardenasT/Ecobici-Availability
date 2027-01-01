# ECOBICI Real-Time Rebalancing & Availability Pipeline

[![Ingestion](https://github.com/GabrielCardenasT/Ecobici-Availability/actions/workflows/ingest.yml/badge.svg)](https://github.com/GabrielCardenasT/Ecobici-Availability/actions/workflows/ingest.yml)
[![CI](https://github.com/GabrielCardenasT/Ecobici-Availability/actions/workflows/ci.yml/badge.svg)](https://github.com/GabrielCardenasT/Ecobici-Availability/actions/workflows/ci.yml)
![Python](https://img.shields.io/badge/Python-3.12-blue)
![BigQuery](https://img.shields.io/badge/BigQuery-Sandbox-orange)
![dbt](https://img.shields.io/badge/dbt-1.12-red)

Tracks the 677 stations of Mexico City's public bikeshare every 15 minutes and
shows which ones need bikes, which ones need docks, whether that is normal for
the hour, and which ones will run out in the next hour. It runs on free tiers
only.

**[Open the live dashboard →](https://datastudio.google.com/reporting/55f90a71-20f4-45bb-8e8f-5312a3e9ecbd)**

The dashboard is in Spanish because the people who run and ride ECOBICI are in
Mexico City. Each chart title is the question it answers.

![Dashboard in Spanish: KPIs with 24h change, station map, status by zone, availability against its 28-day baseline, and the stations to visit first with the number of bikes to bring or remove](docs/dashboard.png)

## In numbers

As of 28 December 2026, after three months in production:

| | |
|---|---|
| Pipeline runs | 8,900+, of which 22 failed (99.7% success) |
| Station readings ingested | about 6 million |
| Time from API call to tested dashboard tables | about 90 seconds |
| Infrastructure cost | $0 |

## The problem

Bikes move with commuters, so zones empty and fill at different hours. A map
of the current state is not enough to act on: 16% availability is a normal
evening in Reforma / Polanco and a serious problem in Juárez / Buenavista.
This project answers four questions:

1. Which stations should a rebalancing crew visit first?
2. Is this zone worse than usual for this hour and type of day?
3. Which stations have bikes now and will not in an hour?
4. Can I trust the data I am looking at?

## What the data shows

![Typical availability by hour for each zone](docs/hourly-patterns.png)

Averages of the 28 days up to 29 December 2026, weekdays and weekends together:

- **Reforma / Polanco fills in the morning and runs dry in the evening:** 25%
  at 05:00, 44% at noon, 16% at 19:00.
- **Juárez / Buenavista does the opposite:** 70% at 05:00, 36% at 13:00, 68%
  at midnight. Doctores / Narvarte and Anáhuac / Azcapotzalco follow it.
- **The south barely moves.** Del Valle, Portales and Coyoacán stay between
  22% and 32% all day. Their shortage is constant, not a rush-hour effect.

The first two are a timing problem: move bikes before the rush. The third looks
like a supply problem, which rebalancing alone will not fix.

## Forecast: which stations will run out in the next hour

Every 15 minutes, each station with bikes gets a probability of reaching zero
within 60 minutes. Tested on 3–30 December 2026, four weeks the model had not
seen (1.29 million readings):

| | Warnings that came true | Run-outs detected |
|---|---|---|
| Current pace: minutes left if the last 15 minutes continue | 40% | 18% |
| **Forecast, warning at 40% probability or more** | **53%** | **45%** |

Live results are lower so far. On 31 December, its first full day, 38% of 993
warnings came true and 22% of run-outs were detected. In the week up to that
day the test gave 45% and 26%, against 31% and 17% for the pace rule. The
dashboard shows the live score next to the forecast.

### What holidays taught the model

On a holiday nobody commutes, but the first version compared 25 December with
working Fridays. I replayed five days off (16 November, 24, 25 and 31 December,
and 1 January until 15:00), training each time only with the days before:

| | Holidays as working days | Holidays as weekends |
|---|---|---|
| Run-outs expected (10,021 happened) | 12,021 | **9,991** |
| Warnings that came true | 41% | **51%** |
| Run-outs detected | **31%** | 24% |

A run-out counts once per forecast: a station that is about to empty appears in up
to four of them, one every 15 minutes.

It gives fewer warnings and they are right more often. The ranking of stations
improved on all five days, and normal days stayed the same (53% in both).

Official holidays are written as rules from Mexico's labor law, so no list needs
updating. 24 and 31 December are not official, but behaved like a day off. The
other working days of the Christmas holidays did not: treating them as weekends
made all six worse, so they stay as working days.

![Dashboard page "Próxima hora": expected run-outs, live accuracy, station map by risk, expected run-outs per zone, and the stations to visit before they run out](docs/next-hour.png)

It is a logistic regression with 14 features: bikes left, recent movement, what
usually happens at that station and hour, and how busy the system is today
compared with a normal day.

- **Why the pace rule fails:** three bikes leaving in 15 minutes often says
  little about the next 45. The hour and the station say more.
- **Why not a bigger model:** gradient boosting reached 53% and 48% on the same
  test. That did not justify a Python model server. A logistic regression is 15
  numbers, so dbt computes the forecast in plain SQL.
- **Why "how busy is today" matters:** without it, the model kept expecting
  normal working days during the holidays and overstated the risk.
- **Training and scoring share the same SQL** (`macros/empty_forecast.sql`), so
  a feature cannot mean two different things.
- **A worse model cannot go live.** It retrains daily, and is published only if
  it beats a simple rule and its probabilities match reality on the last seven
  days. If not, the previous one stays.
- **It is graded on what it said at the time.** Each forecast is saved, and
  `mart_forecast_accuracy` compares it with what happened.

More than half of the live warnings do not come true. Use the forecast to rank
visits, not as a certainty.

## Architecture

```mermaid
flowchart LR
    A[ECOBICI GBFS API<br/>677 stations] --> B[Python<br/>fetch + enrich]
    B --> C{Pydantic<br/>data contract}
    C -- valid --> D[(BigQuery raw<br/>partitioned by day)]
    C -- over 5% invalid --> X[Run fails<br/>nothing is written]
    D --> E[dbt: 17 models, 67 tests<br/>staging → intermediate → marts]
    E --> F[Looker Studio]
    E -- history --> T[scikit-learn<br/>trains once a day]
    T -- coefficients --> E
    G[GitHub Actions<br/>every 15 min] -.-> B
    G -.-> E
    G2[GitHub Actions<br/>once a day] -.-> T
```

| Layer | Technology |
|---|---|
| Ingestion | Python 3.12, Requests, Pydantic |
| Orchestration | GitHub Actions, triggered every 15 min by cron-job.org with an hourly fallback |
| Warehouse | BigQuery Sandbox |
| Transformation | dbt Core 1.12 |
| Forecast | scikit-learn for daily training, SQL for scoring |
| CI | ruff, pytest, dbt parse and Terraform checks on every pull request |
| Infrastructure as code | Terraform, tested in CI against a mocked provider, never deployed (Sandbox has no billing) |
| Dashboard | Looker Studio |

## Design decisions

- **Load jobs instead of streaming.** Sandbox blocks streaming inserts and DML.
  Load jobs are free, so GitHub Actions replaces the Cloud Run + Scheduler
  design that remains in `functions/` and `infrastructure/`.
- **A data contract at the door.** Every row is validated before loading. A
  few bad stations are rejected and logged. Above 5% the feed itself is
  probably broken, so the run fails and writes nothing.
- **`dbt build`, not `run` then `test`.** Tests run right after each model. If
  one fails, the models that depend on it keep their last good version.
- **A baseline instead of an average.** `mart_hourly_baseline` learns what is
  typical per zone, weekday or weekend, and hour from 28 days of history.
- **Alerts say what to do.** Each one comes with an action, such as "Llevar 28
  bicis" (bring 28 bikes): the number that leaves the station half full.
- **One definition of "about to run out".** The "Por vaciarse" alert used the
  current pace. It now uses the forecast, so both dashboard pages agree.
- **Daily work runs daily.** The hourly baseline only changes once a day, but
  it was rebuilt every 15 minutes and scanned about 230 GB a month. It now runs
  in the training job.
- **Training data is a view.** Sandbox has 10 GB of storage, and those rows are
  read once a day.
- **Depletion velocity.** `LAG()` per station gives bikes per minute. Gaps
  longer than 30 minutes return NULL, so an outage does not look like a drain.

## Bugs found in production

Most of what I learned came from numbers that looked wrong on the dashboard.
Where a dbt test could catch the bug again, there is one.

| Symptom | Root cause | Fix |
|---|---|---|
| Empty stations had dispatch priority **0** | `COALESCE(velocity, …)` treats `0.0` as a value, not as missing | Empty station = 1.0; only *draining* raises urgency |
| "Pipeline failures" every night | The audit counted renting stations; ECOBICI closes 00:30–05:00 | Audit reads the raw feed and labels those hours `system_closed` |
| Availability overstated (24% vs **20%**) | Zones averaged equally, over 2 days of history | Capacity-weighted availability on the latest snapshot |
| One empty station raised 2–3 alerts | Drain rules fired at 0 bikes | Those alerts require at least 1 bike |
| Half of the stations in "Other zone" | Five zones did not cover the system's expansion | Ten zones cover all 677 stations; a test warns if coverage drops |
| A dashboard page stopped working | Its view was created by hand and Sandbox deletes objects after 60 days | The view is now a dbt model, recreated on every run |
| The forecast was set to stop on 1 March (caught before it happened) | Overwriting a table keeps its creation date, so Sandbox still deletes it on day 60 | Training recreates the coefficients table every day |

## dbt models

| Model | Purpose |
|---|---|
| `stg_station_snapshots` | Clean, filtered raw snapshots |
| `int_station_velocity` | Bikes per minute gained or lost by each station |
| `int_neighborhood_clusters` | Station → CDMX zone |
| `mart_rebalancing_alerts` | Active alerts ranked by dispatch priority, each with a suggested action |
| `mart_latest_snapshot` | Current state of every station |
| `mart_system_kpis` | System KPIs per snapshot, with 24h change and baseline |
| `mart_zone_kpis` | The same KPIs per zone |
| `mart_cluster_health` | Zone health score and flow direction |
| `mart_hourly_baseline` | Typical availability per zone, hour and type of day (holidays count as weekends) |
| `vw_zone_availability_by_hour` | Hourly pattern of each zone |
| `mart_pipeline_audit` | Hourly ingestion health |
| `mart_empty_forecast` | Probability of running out in the next hour, per station |
| `mart_forecast_accuracy` | Daily score of the live forecast, shown on the dashboard |
| `ml_readings` | Past readings and what happened in the next hour |
| `ml_station_hour_history`, `ml_bikes_hour_history` | Past run-out rates used by the forecast |
| `ml_training_examples` | Features and outcomes, with the last days held out |

## Known limitations

- Sandbox keeps 60 days of data, so year-over-year comparisons are not possible.
- Zones are bounding boxes, not official neighborhood limits. Stations near a
  border can fall on the neighboring side.
- The baseline above includes the December holidays, so a regular month may look
  different.
- The feed reports bikes, not trips. A station with equal arrivals and
  departures looks idle.
- The forecast has only seen November and December, and five days off. The rule
  for 24 and 31 December rests on one year.

**Next:** measure whether live accuracy recovers on normal working days in
January.

## Run it locally

```bash
git clone https://github.com/GabrielCardenasT/Ecobici-Availability.git
cd Ecobici-Availability
python -m venv .venv            # Windows: py -3.12 -m venv .venv
source .venv/bin/activate       # Windows: .venv\Scripts\Activate.ps1
pip install -r requirements-dev.txt

python -m ingestion.extract --no-save   # live snapshot, no credentials needed
pytest                                  # unit tests

# With access to the BigQuery project: train without publishing
python -m forecasting.train --evaluate-only
```

The four-week test above uses `--vars '{forecast_history_days: 56,
forecast_holdout_days: 28}'` when building `ml_readings` and
`ml_training_examples`.

## Project structure

```
ingest_to_bq.py    Production entrypoint: fetch → validate → load
ingestion/         API client, schema and data contract
forecasting/       Daily training and the log of live forecasts
dbt/               Models, tests and macros
tests/             Python unit tests
.github/workflows/ Ingestion (every 15 min), training (daily) and CI
functions/         Cloud Run version of the ingestion (not deployed)
infrastructure/    Terraform for that version (tested, not deployed)
```

## Data source

[ECOBICI GBFS feed](https://gbfs.mex.lyftbikes.com/gbfs/gbfs.json), the public
open data API of Mexico City's bikeshare system.
