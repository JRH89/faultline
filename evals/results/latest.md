# Faultline Eval Results (`replay`)

- **Generated:** 2026-12-02T02:26:31Z
- **Result:** PASS (6/6 fixtures)
- **Avg Root-Cause Match:** 100.0%
- **Citation Verification Rate:** 100.0% (target >= 95%)
- **Total Latency:** 777ms | **Est. Cost:** $0.1200

| Fixture | Pass | Root Cause | Citations Verified | Steps | Denied | Latency |
|---|---:|---:|---:|---:|---:|---:|
| `01_duplicate_webhook_charges` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 202ms |
| `02_pg_pool_exhaustion` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 100ms |
| `03_redis_cache_stampede` | PASS | 100.0% | 6/6 (100.0%) | 3/6 | 0 | 119ms |
| `04_jwt_clock_skew_401s` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 115ms |
| `05_unbounded_job_retry_oom` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 129ms |
| `06_n_plus_one_checkout_timeout` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 112ms |
