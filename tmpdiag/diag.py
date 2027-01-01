import os
from google.cloud import bigquery
c=bigquery.Client(project=os.environ["GCP_PROJECT_ID"])
for ds in ("ecobici_dev_marts_marts","ecobici_dev_raw"):
    try: d=c.get_dataset(ds); print("DIAG dataset",ds,d.default_table_expiration_ms,d.default_partition_expiration_ms)
    except Exception as e: print("DIAG",ds,e); continue
    for t in c.list_tables(ds):
        t=c.get_table(t.reference)
        print("DIAG",t.table_id,t.table_type,"created",t.created,"modified",t.modified,"expires",t.expires,"part",bool(t.time_partitioning),t.time_partitioning and t.time_partitioning.expiration_ms,t.num_rows)
for r in c.list_rows("ecobici_dev_marts_marts.mart_forecast_accuracy"): print("DIAG ACC",dict(r))
