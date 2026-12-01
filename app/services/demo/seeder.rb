module Demo
  class Seeder
    def self.seed!
      Demo::SampleServiceBuilder.ensure_built!

      demo_user = User.find_or_create_by!(email_address: "demo@faultline.dev") do |u|
        u.name = "Faultline Demo SRE"
        u.password = "faultline_demo_password_2026"
        u.password_confirmation = "faultline_demo_password_2026"
      end

      workspace = Workspace.find_or_create_by!(slug: "faultline-demo") do |w|
        w.name = "Faultline Demo Workspace"
        w.demo = true
        w.owner = demo_user
      end
      workspace.update!(demo: true) unless workspace.demo?

      WorkspaceMembership.find_or_create_by!(workspace: workspace, user: demo_user) do |m|
        m.role = "owner"
      end

      repo = workspace.repository_sources.find_or_create_by!(name: "sample_service") do |r|
        r.source_type = "bundled_sample"
        r.default_branch = "main"
      end
      repo.sync!

      # Pre-seeded approved runbook so Incident #3 demonstrates search_runbooks reuse
      unless workspace.runbooks.exists?(slug: "redis-cache-stampede-mitigation")
        rb = workspace.runbooks.create!(
          title: "Redis Cache Stampede Mitigation (Product Catalog)",
          slug: "redis-cache-stampede-mitigation",
          status: "approved",
          tags: %w[redis cache stampede sev2],
          approved_by: demo_user,
          approved_at: 3.days.ago
        )
        rev = rb.revisions.create!(
          version_number: 1,
          summary: "Mitigate thundering-herd 503s when hot Redis catalog keys expire simultaneously by restoring distributed mutex locking (with_lock) and staggered TTL jitter.",
          root_cause_hypotheses: [
            {
              "hypothesis" => "Concurrent cache misses on hot catalog:v2:* keys bypass single-flight locking and saturate the primary database.",
              "confidence" => "high",
              "reasoning" => "Without redis.with_lock, every concurrent request on TTL expiry executes repo.load_category simultaneously."
            }
          ],
          timeline: [
            { "timestamp" => "T+00m", "event" => "Hot catalog:v2:featured key expires under peak traffic." },
            { "timestamp" => "T+01m", "event" => "Database CPU spikes to 100% and API returns 503 Service Unavailable." }
          ],
          steps: [
            {
              "title" => "Enable emergency stale-while-revalidate or warm hot keys",
              "instruction" => "Warm catalog:v2:featured and add 10-20% random TTL jitter so keys do not expire in lockstep."
            },
            {
              "title" => "Restore Redis distributed mutex lock in ProductCache#fetch_catalog",
              "instruction" => "Wrap @repo.load_category inside @redis.with_lock(\"lock:\#{key}\", ttl_ms: 5000) with a double-checked cache read."
            }
          ],
          verification_checks: [
            {
              "check" => "Monitor DB query rate for load_category during key expiry",
              "expected_outcome" => "At most 1 DB fetch per category key per TTL window; 503 rate drops to 0%."
            }
          ],
          created_by: demo_user,
          approved_by: demo_user,
          approved_at: 3.days.ago
        )
        rb.update!(current_revision: rev)
        rb.refresh_search_vector!
      end

      seed_incidents!(workspace, repo, demo_user)
      workspace
    end

    def self.seed_incidents!(workspace, repo, demo_user)
      definitions = [
        {
          replay_fixture: "duplicate_webhook_charges",
          title: "Duplicate webhook charges under retry storm",
          severity: "sev1",
          raw_input: <<~LOG
            2026-12-01T10:14:02Z WARN  [WebhookController] Upstream Stripe timeout, retry #1 for evt_994812 (order_id=ord_7712, amount_cents=4900)
            2026-12-01T10:14:04Z INFO  [PaymentLedger] Captured charge ch_1001 for order_id=ord_7712 amount_cents=4900
            2026-12-01T10:14:05Z WARN  [WebhookController] Retry #2 received for evt_994812 (order_id=ord_7712, amount_cents=4900)
            2026-12-01T10:14:06Z ERROR [BillingReconciler] DUPLICATE_CHARGE detected for order_id=ord_7712: charges=[ch_1001, ch_1002] from same event evt_994812
            2026-12-01T10:14:09Z ALERT [PagerDuty] SEV1: 18 customers billed twice during webhook retry storm since deploy #418
          LOG
        },
        {
          replay_fixture: "pg_pool_exhaustion",
          title: "PostgreSQL connection pool exhaustion after deploy",
          severity: "sev1",
          raw_input: <<~LOG
            2026-12-01T11:02:11Z INFO  [Deploy] Rolled out checkout-service release #419 to 4 web pods (12 Puma threads each)
            2026-12-01T11:03:45Z ERROR [ActiveRecord::ConnectionTimeoutError] could not obtain a connection from the pool within 1.000 seconds (waited 1.002s); all pooled connections were in use (size=3)
            2026-12-01T11:03:46Z ERROR [ActiveRecord::ConnectionTimeoutError] could not obtain a connection from the pool within 1.000 seconds (waited 1.004s); all pooled connections were in use (size=3)
            2026-12-01T11:04:00Z ALERT [PagerDuty] SEV1: /checkout 500 error rate at 42% due to ConnectionTimeoutError (pool size=3)
          LOG
        },
        {
          replay_fixture: "redis_cache_stampede",
          title: "Redis cache stampede causing 503s on catalog",
          severity: "sev2",
          raw_input: <<~LOG
            2026-12-01T11:45:00Z INFO  [Redis] Key expired: catalog:v2:featured (TTL=300s)
            2026-12-01T11:45:01Z WARN  [ProductCache] 148 concurrent cache misses on catalog:v2:featured — hitting primary DB directly
            2026-12-01T11:45:03Z ERROR [CatalogController] 503 Service Unavailable: PG::QueryCanceled statement timeout in ProductRepo#load_category
            2026-12-01T11:45:05Z ALERT [Datadog] SEV2: Redis cache stampede on catalog:v2:* causing 503s after deploy #420
          LOG
        }
      ]

      definitions.each do |defn|
        inc = workspace.incidents.find_by("metadata->>'replay_fixture' = ?", defn[:replay_fixture])
        next if inc

        workspace.incidents.create!(
          title: defn[:title],
          severity: defn[:severity],
          status: "open",
          raw_input: defn[:raw_input],
          repository_source: repo,
          created_by: demo_user,
          metadata: { "seeded" => true, "replay_fixture" => defn[:replay_fixture] }
        )
      end
    end
  end
end
