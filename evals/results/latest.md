# Faultline Eval Results (`replay`)

- **Generated:** 2026-12-02T01:46:20Z
- **Result:** PASS (6/6 fixtures)
- **Avg Root-Cause Match:** 100.0%
- **Citation Verification Rate:** 100.0% (target >= 95%)
- **Total Latency:** 796ms | **Est. Cost:** $0.1200

| Fixture | Pass | Root Cause | Citations Verified | Steps | Denied | Latency |
|---|---:|---:|---:|---:|---:|---:|
| `01_duplicate_webhook_charges` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 167ms |
| `02_pg_pool_exhaustion` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 122ms |
| `03_redis_cache_stampede` | PASS | 100.0% | 6/6 (100.0%) | 3/6 | 0 | 122ms |
| `04_jwt_clock_skew_401s` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 139ms |
| `05_unbounded_job_retry_oom` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 130ms |
| `06_n_plus_one_checkout_timeout` | PASS | 100.0% | 5/5 (100.0%) | 3/6 | 0 | 116ms |
