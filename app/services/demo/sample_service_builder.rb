require "fileutils"
require "open3"

module Demo
  class SampleServiceBuilder
    SAMPLE_DIR = Rails.root.join("demo", "sample_service").freeze

    def self.ensure_built!(force: false)
      new.ensure_built!(force: force)
    end

    def ensure_built!(force: false)
      return SAMPLE_DIR if !force && SAMPLE_DIR.join(".git").directory?

      FileUtils.rm_rf(SAMPLE_DIR)
      FileUtils.mkdir_p(SAMPLE_DIR)

      run_git!("init", "-b", "main")
      run_git!("config", "user.name", "Alex Rivera")
      run_git!("config", "user.email", "alex@sample-service.dev")

      # Commit 1: Baseline healthy checkout & webhook service
      write_file("README.md", <<~MD)
        # Checkout & Webhook Microservice (sample_service)
        Bundled demo repository for Faultline incident investigations.
      MD

      write_file("app/services/webhook_handler.rb", <<~RUBY)
        class WebhookHandler
          def initialize(ledger: PaymentLedger.new, store: ProcessedEventStore.new)
            @ledger = ledger
            @store = store
          end

          def call(payload)
            event_id = payload.fetch("id")
            return { status: :duplicate, event_id: event_id } if @store.processed?(event_id)

            charge = @ledger.capture_charge!(
              order_id: payload.fetch("order_id"),
              amount_cents: payload.fetch("amount_cents"),
              idempotency_key: event_id
            )
            @store.mark_processed!(event_id)
            { status: :captured, charge_id: charge.id }
          end
        end
      RUBY

      write_file("config/database.yml", <<~YAML)
        production:
          adapter: postgresql
          encoding: unicode
          database: checkout_production
          pool: 25
          checkout_timeout: 5
          reaping_frequency: 10
      YAML

      write_file("app/services/product_cache.rb", <<~RUBY)
        class ProductCache
          TTL_SECONDS = 300

          def initialize(redis:, repo:)
            @redis = redis
            @repo = repo
          end

          def fetch_catalog(category)
            key = "catalog:v2:\#{category}"
            cached = @redis.get(key)
            return JSON.parse(cached) if cached

            @redis.with_lock("lock:\#{key}", ttl_ms: 5000) do
              cached = @redis.get(key)
              return JSON.parse(cached) if cached

              data = @repo.load_category(category)
              @redis.set(key, JSON.generate(data), ex: TTL_SECONDS)
              data
            end
          end
        end
      RUBY

      commit_all!("feat: initial checkout webhook service with idempotency and pool config")

      # Commit 2: Regression 1 - Remove idempotency check in WebhookHandler
      write_file("app/services/webhook_handler.rb", <<~RUBY)
        class WebhookHandler
          def initialize(ledger: PaymentLedger.new, store: ProcessedEventStore.new)
            @ledger = ledger
            @store = store
          end

          def call(payload)
            event_id = payload.fetch("id")
            # NOTE: removed ProcessedEventStore lookup to shave 4ms off p99 webhook latency
            charge = @ledger.capture_charge!(
              order_id: payload.fetch("order_id"),
              amount_cents: payload.fetch("amount_cents")
            )
            { status: :captured, charge_id: charge.id, event_id: event_id }
          end
        end
      RUBY
      commit_all!("refactor: simplify webhook handler for faster retries")

      # Commit 3: Regression 2 - Shrink PostgreSQL pool & timeout
      write_file("config/database.yml", <<~YAML)
        production:
          adapter: postgresql
          encoding: unicode
          database: checkout_production
          pool: 3
          checkout_timeout: 1
          reaping_frequency: 10
      YAML
      commit_all!("chore: tune database pool for worker memory savings")

      # Commit 4: Regression 3 - Remove Redis stampede lock
      write_file("app/services/product_cache.rb", <<~RUBY)
        class ProductCache
          TTL_SECONDS = 300

          def initialize(redis:, repo:)
            @redis = redis
            @repo = repo
          end

          def fetch_catalog(category)
            key = "catalog:v2:\#{category}"
            cached = @redis.get(key)
            return JSON.parse(cached) if cached

            # Direct DB fallback without mutex lock on cache miss
            data = @repo.load_category(category)
            @redis.set(key, JSON.generate(data), ex: TTL_SECONDS)
            data
          end
        end
      RUBY
      commit_all!("perf: remove redis mutex around product catalog fetch")

      SAMPLE_DIR
    end

    private

    def write_file(rel_path, content)
      full = SAMPLE_DIR.join(rel_path)
      FileUtils.mkdir_p(full.dirname)
      File.write(full, content)
    end

    def commit_all!(message)
      run_git!("add", "-A")
      run_git!("commit", "-m", message)
    end

    def run_git!(*args)
      stdout, stderr, status = Open3.capture3({ "GIT_TERMINAL_PROMPT" => "0" }, "git", "-C", SAMPLE_DIR.to_s, *args)
      raise "git #{args.join(' ')} failed: #{stderr.presence || stdout}" unless status.success?

      stdout
    end
  end
end
