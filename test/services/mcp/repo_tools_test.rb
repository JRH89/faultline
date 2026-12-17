require "test_helper"
require "tmpdir"
require "open3"

module Mcp
  class RepoToolsTest < ActiveSupport::TestCase
    setup do
      @tmpdir = Pathname.new(Dir.mktmpdir("faultline_repo_tools_test"))
      Open3.capture3("git", "-C", @tmpdir.to_s, "init", "-b", "main")
      Open3.capture3("git", "-C", @tmpdir.to_s, "config", "user.name", "Test")
      Open3.capture3("git", "-C", @tmpdir.to_s, "config", "user.email", "test@example.com")

      FileUtils.mkdir_p(@tmpdir.join("app"))
      File.write(@tmpdir.join("app/long_file.rb"), (1..250).map { |i| "line_#{i} = #{i}" }.join("\n") + "\n")
      File.binwrite(@tmpdir.join("app/image.bin"), "\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")

      Open3.capture3("git", "-C", @tmpdir.to_s, "add", "-A")
      Open3.capture3("git", "-C", @tmpdir.to_s, "commit", "-m", "initial commit")

      @tools = Mcp::Tools::RepoTools.new(@tmpdir)
    end

    teardown do
      FileUtils.rm_rf(@tmpdir) if @tmpdir&.exist?
    end

    test "blocks path traversal outside repo root" do
      assert_raises(Mcp::Tools::RepoTools::SecurityError) do
        @tools.read_file(path: "../../etc/passwd")
      end

      assert_raises(Mcp::Tools::RepoTools::SecurityError) do
        @tools.read_file(path: "/etc/passwd")
      end
    end

    test "blocks access to .git metadata" do
      assert_raises(Mcp::Tools::RepoTools::SecurityError) do
        @tools.read_file(path: ".git/HEAD")
      end
    end

    test "rejects reading binary files and skips binaries during search" do
      assert_raises(ArgumentError) do
        @tools.read_file(path: "app/image.bin")
      end

      res = @tools.search_repo(query: "IHDR")
      assert_equal 0, res[:match_count]
    end

    test "clamps read_file output to 200 lines max" do
      res = @tools.read_file(path: "app/long_file.rb", start_line: 1, end_line: 500)
      assert_equal 1, res[:start_line]
      assert_equal 200, res[:end_line]
      assert_equal 250, res[:total_lines]
      assert_includes res[:content], "   1 | line_1 = 1"
      assert_includes res[:content], " 200 | line_200 = 200"
      refute_includes res[:content], "line_201"
    end

    test "recent_commits executes safely and rejects path traversal" do
      res = @tools.recent_commits(limit: 5, path: "app/long_file.rb")
      assert_equal 1, res[:count]
      assert_equal "initial commit", res[:commits].first[:subject]

      assert_raises(Mcp::Tools::RepoTools::SecurityError) do
        @tools.recent_commits(limit: 5, path: "../../etc/passwd")
      end
    end

    test "ssrf guard blocks localhost and private metadata IPs" do
      assert_raises(Mcp::SsrfGuard::BlockedAddressError) do
        Mcp::SsrfGuard.validate_url!("http://127.0.0.1:8080/mcp")
      end

      assert_raises(Mcp::SsrfGuard::BlockedAddressError) do
        Mcp::SsrfGuard.validate_url!("http://169.254.169.254/latest/meta-data/")
      end
    end

    test "ssrf guard blocks IPv4-mapped IPv6 and pins the validated address" do
      assert Mcp::SsrfGuard.blocked?("::ffff:127.0.0.1")
      assert Mcp::SsrfGuard.blocked?("::ffff:169.254.169.254")
      assert_not Mcp::SsrfGuard.blocked?("93.184.215.14")

      with_resolved_addresses([ "93.184.215.14" ]) do
        uri, http = Mcp::SsrfGuard.http_for("https://mcp.example.com/mcp", timeout: 5)
        assert_equal "mcp.example.com", uri.host
        assert_equal "93.184.215.14", http.ipaddr
      end

      with_resolved_addresses([ "::ffff:10.0.0.5" ]) do
        assert_raises(Mcp::SsrfGuard::BlockedAddressError) do
          Mcp::SsrfGuard.http_for("https://rebind.example.com/mcp", timeout: 5)
        end
      end
    end

    private

    def with_resolved_addresses(addresses)
      original = Resolv.method(:getaddresses)
      Resolv.define_singleton_method(:getaddresses) { |_host| addresses }
      yield
    ensure
      Resolv.define_singleton_method(:getaddresses, original)
    end
  end
end
