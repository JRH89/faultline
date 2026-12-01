require "open3"
require "pathname"

module Mcp
  module Tools
    class RepoTools
      MAX_SEARCH_MATCHES = 30
      MAX_READ_LINES = 200
      MAX_COMMITS = 20
      MAX_FILE_BYTES = 512_000

      class SecurityError < StandardError; end

      def initialize(repo_root)
        @repo_root = repo_root.present? ? Pathname.new(repo_root).realpath : nil
      rescue Errno::ENOENT
        @repo_root = nil
      end

      def search_repo(query:, glob: nil)
        ensure_repo_available!
        raise ArgumentError, "query is required" if query.to_s.strip.empty?

        pattern = query.to_s
        regex = begin
          Regexp.new(pattern, Regexp::IGNORECASE)
        rescue RegexpError
          Regexp.new(Regexp.escape(pattern), Regexp::IGNORECASE)
        end

        matches = []
        Dir.glob("**/*", File::FNM_DOTMATCH, base: @repo_root.to_s).sort.each do |rel_path|
          break if matches.length >= MAX_SEARCH_MATCHES
          next if rel_path == "." || rel_path == ".."
          next if rel_path.start_with?(".git/") || rel_path == ".git"
          next if glob.present? && !File.fnmatch?(glob.to_s, rel_path, File::FNM_PATHNAME | File::FNM_EXTGLOB)

          full_path = safe_resolve(rel_path)
          next unless full_path && full_path.file?
          next if full_path.size > MAX_FILE_BYTES
          next if binary_file?(full_path)

          File.readlines(full_path, chomp: true, encoding: "UTF-8", invalid: :replace, undef: :replace).each_with_index do |line, idx|
            if line.match?(regex)
              matches << {
                path: rel_path,
                line: idx + 1,
                text: line.truncate(300)
              }
              break if matches.length >= MAX_SEARCH_MATCHES
            end
          end
        end

        {
          query: pattern,
          glob: glob,
          match_count: matches.length,
          truncated: matches.length >= MAX_SEARCH_MATCHES,
          matches: matches
        }
      end

      def read_file(path:, start_line: 1, end_line: nil)
        ensure_repo_available!
        raise ArgumentError, "path is required" if path.to_s.strip.empty?

        full_path = safe_resolve!(path.to_s)
        raise ArgumentError, "Path is not a regular file: #{path}" unless full_path.file?
        raise ArgumentError, "File is binary and cannot be read as text: #{path}" if binary_file?(full_path)

        lines = File.readlines(full_path, chomp: true, encoding: "UTF-8", invalid: :replace, undef: :replace)
        total_lines = lines.length

        s_line = [ start_line.to_i, 1 ].max
        requested_end = end_line.present? ? end_line.to_i : (s_line + MAX_READ_LINES - 1)
        e_line = [ requested_end, s_line + MAX_READ_LINES - 1, [ total_lines, 1 ].max ].min

        slice = total_lines.zero? ? [] : lines[(s_line - 1)..(e_line - 1)] || []
        numbered = slice.each_with_index.map do |line, idx|
          format("%4d | %s", s_line + idx, line)
        end.join("\n")

        relative = full_path.relative_path_from(@repo_root).to_s
        {
          path: relative,
          start_line: s_line,
          end_line: [ e_line, total_lines ].min,
          total_lines: total_lines,
          content: numbered
        }
      end

      def recent_commits(limit: 10, path: nil)
        ensure_repo_available!

        capped_limit = [ [ limit.to_i, 1 ].max, MAX_COMMITS ].min
        rel_path = nil
        if path.present?
          resolved = safe_resolve!(path.to_s)
          rel_path = resolved.relative_path_from(@repo_root).to_s
        end

        format_str = "---COMMIT---%n%H%n%aI%n%an%n%s%n---FILES---"
        cmd = [
          "git", "-C", @repo_root.to_s,
          "log", "-n", capped_limit.to_s,
          "--stat", "--patch", "-U2",
          "--format=#{format_str}"
        ]
        cmd += [ "--", rel_path ] if rel_path.present?

        stdout, stderr, status = Open3.capture3({ "GIT_TERMINAL_PROMPT" => "0" }, *cmd)
        raise "git log failed: #{stderr}" unless status.success?

        commits = parse_git_log(stdout)
        {
          count: commits.length,
          path: rel_path,
          commits: commits
        }
      end

      private

      def ensure_repo_available!
        raise "Repository checkout is not available for this incident" unless @repo_root&.directory?
      end

      def safe_resolve(rel_path)
        safe_resolve!(rel_path)
      rescue SecurityError, Errno::ENOENT
        nil
      end

      def safe_resolve!(rel_path)
        raise SecurityError, "Path traversal denied: #{rel_path}" if rel_path.start_with?("/") || rel_path.include?("\0")

        candidate = @repo_root.join(rel_path)
        raise Errno::ENOENT, "File not found: #{rel_path}" unless candidate.exist?

        real = candidate.realpath
        root_str = @repo_root.to_s
        real_str = real.to_s

        unless real_str == root_str || real_str.start_with?("#{root_str}/")
          raise SecurityError, "Path escapes repository root: #{rel_path}"
        end

        if real_str == "#{root_str}/.git" || real_str.start_with?("#{root_str}/.git/")
          raise SecurityError, "Access to .git metadata is denied"
        end

        real
      end

      def binary_file?(pathname)
        chunk = File.binread(pathname, 4096) || ""
        chunk.include?("\x00")
      end

      def parse_git_log(output)
        output.split("---COMMIT---\n").reject(&:blank?).map do |block|
          header, rest = block.split("---FILES---\n", 2)
          sha, date, author, subject = header.to_s.lines.map(&:chomp)
          diff_excerpt = rest.to_s.strip.truncate(2200)
          {
            sha: sha,
            short_sha: sha.to_s[0, 8],
            date: date,
            author: author,
            subject: subject,
            diff_excerpt: diff_excerpt
          }
        end
      end
    end
  end
end
