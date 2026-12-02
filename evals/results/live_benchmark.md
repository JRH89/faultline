# Faultline Eval Results (`live`)

- **Generated:** 2026-12-02T02:56:02Z
- **Result:** FAIL (5/6 fixtures)
- **Avg Root-Cause Match:** 100.0%
- **Citation Verification Rate:** 96.0% (target >= 95%)
- **Total Latency:** 98240ms | **Est. Cost:** $0.3500

| Fixture | Pass | Root Cause | Citations Verified | Steps | Denied | Latency |
|---|---:|---:|---:|---:|---:|---:|
| `01_duplicate_webhook_charges` | PASS | 100.0% | 15/15 (100.0%) | 5/6 | 0 | 20243ms |
| `02_pg_pool_exhaustion` | FAIL | 100.0% | 8/11 (72.7%) | 5/6 | 0 | 14630ms |
| `03_redis_cache_stampede` | PASS | 100.0% | 13/13 (100.0%) | 5/6 | 0 | 14816ms |
| `04_jwt_clock_skew_401s` | PASS | 100.0% | 14/14 (100.0%) | 5/6 | 0 | 16485ms |
| `05_unbounded_job_retry_oom` | PASS | 100.0% | 12/12 (100.0%) | 5/6 | 0 | 16889ms |
| `06_n_plus_one_checkout_timeout` | PASS | 100.0% | 10/10 (100.0%) | 5/6 | 0 | 15177ms |
