require "fileutils"
require "open3"

module Repositories
  class SyncService
    def initialize(repository_source)
      @source = repository_source
    end

    def call
      checkout_dir = @source.checkout_path
      FileUtils.mkdir_p(checkout_dir.dirname)

      if @source.bundled_sample?
        sync_bundled_sample!(checkout_dir)
      else
        sync_remote_git!(checkout_dir)
      end

      @source.update!(
        sync_status: "ready",
        last_synced_at: Time.current,
        sync_error: nil
      )
      true
    rescue StandardError => e
      @source.update!(
        sync_status: "failed",
        sync_error: sanitize_error(e.message)
      )
      false
    end

    private

    def sync_bundled_sample!(checkout_dir)
      sample_path = Rails.root.join("demo", "sample_service")
      raise "Bundled sample repository not found at #{sample_path}" unless sample_path.directory?

      # Ensure bundled sample is a valid git repo
      unless sample_path.join(".git").directory?
        Demo::SampleServiceBuilder.ensure_built!
      end

      if checkout_dir.join(".git").directory?
        run_git!([ "git", "-C", checkout_dir.to_s, "fetch", "--depth", "50", "origin" ])
        run_git!([ "git", "-C", checkout_dir.to_s, "reset", "--hard", "FETCH_HEAD" ])
      else
        FileUtils.rm_rf(checkout_dir)
        run_git!([ "git", "clone", "--depth", "50", "--", sample_path.to_s, checkout_dir.to_s ])
      end
    end

    def sync_remote_git!(checkout_dir)
      url = authenticated_url(@source.repo_url, @source.access_token)
      branch = @source.default_branch.presence || "main"

      if checkout_dir.join(".git").directory?
        run_git!([ "git", "-C", checkout_dir.to_s, "remote", "set-url", "origin", "--", url ])
        run_git!([ "git", "-C", checkout_dir.to_s, "fetch", "--depth", "50", "origin", branch ])
        run_git!([ "git", "-C", checkout_dir.to_s, "reset", "--hard", "FETCH_HEAD" ])
      else
        FileUtils.rm_rf(checkout_dir)
        run_git!([ "git", "clone", "--depth", "50", "--branch", branch, "--", url, checkout_dir.to_s ])
      end
    end

    def authenticated_url(repo_url, token)
      return repo_url if token.blank?

      uri = URI.parse(repo_url)
      return repo_url unless uri.is_a?(URI::HTTPS) || uri.is_a?(URI::HTTP)

      uri.user = "x-access-token"
      uri.password = token
      uri.to_s
    end

    def run_git!(cmd)
      env = { "GIT_TERMINAL_PROMPT" => "0" }
      stdout, stderr, status = Open3.capture3(env, *cmd)
      unless status.success?
        raise "Git sync failed: #{stderr.presence || stdout}"
      end
      stdout
    end

    def sanitize_error(msg)
      return msg if @source.access_token.blank?

      msg.to_s.gsub(@source.access_token, "[REDACTED]")
    end
  end
end
