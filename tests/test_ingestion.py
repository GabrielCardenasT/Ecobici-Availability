"""Enrichment and data contract, tested on rows captured from the real feed."""

import json
from pathlib import Path

import pandas as pd
import pytest

import ingest_to_bq
from ingestion.gbfs_client import _enrich_snapshot
from ingestion.schema import BIGQUERY_SCHEMA
from ingestion.validation import (
    SnapshotRejectedError,
    enforce_contract,
    validate_snapshot,
)

FEED_TIMESTAMP = 1779144379


def _status(station_id, bikes, docks):
    return {
        "station_id": station_id, "num_bikes_available": bikes, "num_bikes_disabled": 1,
        "num_docks_available": docks, "num_docks_disabled": 0, "is_installed": 1,
        "is_renting": 1, "is_returning": 1, "last_reported": 1779144006,
    }


def _info(station_id, name, lat, lon, capacity):
    return {
        "station_id": station_id, "name": name, "short_name": name[3:6],
        "lat": lat, "lon": lon, "capacity": capacity,
    }


STATUS = [
    _status("1", 4, 34),    # healthy
    _status("15", 20, 2),   # nearly full
    _status("16", 0, 26),   # empty
    _status("99", 0, 0),    # under maintenance: no operational slots
]
INFO = [
    _info("1", "CE-710 Molino del Rey", 19.416795, -99.192508, 39),
    _info("15", "CE-094 Lic. Verdad-Moneda", 19.433766, -99.130918, 23),
    _info("16", "CE-405 División Del Norte", 19.370566, -99.156622, 27),
    _info("99", "CE-999 Maintenance", 19.400000, -99.160000, 20),
]


@pytest.fixture
def snapshot():
    return _enrich_snapshot(pd.DataFrame(STATUS), pd.DataFrame(INFO), FEED_TIMESTAMP)


def test_derived_metrics(snapshot):
    s = snapshot.set_index("station_id")
    assert s.loc["15", "availability_pct"] == round(20 / 22, 4)
    assert s.loc["15", "is_critically_low_docks"]
    assert not s.loc["15", "is_critically_low_bikes"]
    assert s.loc["16", "availability_pct"] == 0
    assert s.loc["16", "is_critically_low_bikes"]


def test_station_without_slots_is_null_and_still_valid(snapshot):
    row = snapshot.set_index("station_id").loc["99"]
    assert pd.isna(row["availability_pct"])
    assert not row["is_critically_low_bikes"]
    _, errors = validate_snapshot(snapshot)
    assert errors == []


def test_columns_match_the_bigquery_schema(snapshot):
    assert list(snapshot.columns) == [c["name"] for c in BIGQUERY_SCHEMA]


def test_terraform_table_matches_the_python_schema():
    path = Path(__file__).parents[1] / "infrastructure/modules/bigquery/station_snapshots.json"
    assert json.loads(path.read_text()) == BIGQUERY_SCHEMA


def test_bad_row_is_rejected_and_dtypes_survive(snapshot):
    snapshot.loc[0, "lat"] = 190.0
    valid, errors = validate_snapshot(snapshot)
    assert [e["station_id"] for e in errors] == ["1"]
    assert "lat" in errors[0]["error"]
    assert len(valid) == 3
    assert valid.dtypes.equals(snapshot.dtypes)


def test_station_missing_from_information_feed_is_rejected():
    df = _enrich_snapshot(pd.DataFrame(STATUS), pd.DataFrame(INFO[1:]), FEED_TIMESTAMP)
    _, errors = validate_snapshot(df)
    assert [e["station_id"] for e in errors] == ["1"]


def test_broken_feed_stops_the_run(snapshot):
    snapshot["num_bikes_available"] = -1
    with pytest.raises(SnapshotRejectedError, match="4 of 4"):
        enforce_contract(snapshot)


def test_empty_feed_stops_the_run(snapshot):
    with pytest.raises(SnapshotRejectedError):
        enforce_contract(snapshot.iloc[0:0])


def test_nothing_is_written_when_the_contract_fails(snapshot, monkeypatch):
    for var in ("GCP_PROJECT_ID", "BQ_DATASET_ID", "BQ_TABLE_ID"):
        monkeypatch.setenv(var, "x")
    snapshot["num_bikes_available"] = -1
    written = []
    monkeypatch.setattr(ingest_to_bq, "get_enriched_snapshot", lambda: (snapshot, None))
    monkeypatch.setattr(ingest_to_bq, "write_to_bigquery", lambda *a: written.append(a))
    with pytest.raises(SnapshotRejectedError):
        ingest_to_bq.main()
    assert written == []
