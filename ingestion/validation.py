"""
validation.py
-------------
Row-level data contract, enforced before anything is written to BigQuery.

Policy:
  - A few bad stations must not cost us the whole snapshot: rows that break
    the StationSnapshot contract are rejected and logged, the rest are kept.
  - Many bad rows mean the feed itself changed. Above MAX_INVALID_RATIO the
    run fails, so a broken feed never reaches the dashboard silently.
"""

import pandas as pd
from pydantic import ValidationError

from ingestion.schema import StationSnapshot

MAX_INVALID_RATIO = 0.05


class SnapshotRejectedError(RuntimeError):
    """The snapshot is empty or too many rows break the data contract."""


def validate_snapshot(df: pd.DataFrame) -> tuple[pd.DataFrame, list[dict]]:
    """
    Returns (valid_df, errors).

    valid_df is a slice of the input, so column dtypes are preserved. That
    matters: BigQuery load jobs infer the column types from them.
    errors has one {"station_id", "error"} dict per rejected row.
    """
    errors: list[dict] = []
    keep: list[bool] = []

    for record in df.to_dict(orient="records"):
        try:
            StationSnapshot(**record)
            keep.append(True)
        except ValidationError as exc:
            keep.append(False)
            reasons = "; ".join(
                f"{'.'.join(map(str, e['loc']))}: {e['msg']}" for e in exc.errors()
            )
            errors.append({"station_id": record.get("station_id"), "error": reasons})

    return df[pd.Series(keep, index=df.index, dtype=bool)], errors


def enforce_contract(
    df: pd.DataFrame, max_invalid_ratio: float = MAX_INVALID_RATIO
) -> tuple[pd.DataFrame, list[dict]]:
    """validate_snapshot plus the fail-fast rule described in the module docstring."""
    if df.empty:
        raise SnapshotRejectedError("The feed returned 0 stations.")

    valid_df, errors = validate_snapshot(df)
    ratio = len(errors) / len(df)
    if ratio > max_invalid_ratio:
        raise SnapshotRejectedError(
            f"{len(errors)} of {len(df)} rows ({ratio:.1%}) break the data contract "
            f"(limit {max_invalid_ratio:.0%}). First error: {errors[0]}"
        )
    return valid_df, errors
