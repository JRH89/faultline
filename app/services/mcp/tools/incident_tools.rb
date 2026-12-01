module Mcp
  module Tools
    class IncidentTools
      MAX_MATCHES = 30
      MAX_CONTEXT_LINES = 10

      def initialize(incident)
        @incident = incident
      end

      def slice_logs(pattern:, context_lines: 2)
        raise ArgumentError, "pattern is required" if pattern.to_s.strip.empty?

        ctx = [ [ context_lines.to_i, 0 ].max, MAX_CONTEXT_LINES ].min
        regex = begin
          Regexp.new(pattern.to_s, Regexp::IGNORECASE)
        rescue RegexpError
          Regexp.new(Regexp.escape(pattern.to_s), Regexp::IGNORECASE)
        end

        lines = @incident.raw_input.to_s.lines.map(&:chomp)
        slices = []

        lines.each_with_index do |line, idx|
          break if slices.length >= MAX_MATCHES
          next unless line.match?(regex)

          start_idx = [ idx - ctx, 0 ].max
          end_idx = [ idx + ctx, lines.length - 1 ].min
          excerpt = (start_idx..end_idx).map do |i|
            format("%4d | %s", i + 1, lines[i])
          end.join("\n")

          slices << {
            match_line: idx + 1,
            start_line: start_idx + 1,
            end_line: end_idx + 1,
            excerpt: excerpt
          }
        end

        {
          pattern: pattern.to_s,
          match_count: slices.length,
          slices: slices
        }
      end

      def search_runbooks(query:)
        runbooks = @incident.workspace.runbooks.approved.includes(:current_revision)
        runbooks = runbooks.search_full_text(query) if query.present?
        results = runbooks.limit(10).map do |rb|
          {
            slug: rb.slug,
            title: rb.title,
            tags: rb.tags,
            summary: rb.current_revision&.summary.to_s.truncate(500),
            markdown_excerpt: rb.current_revision&.markdown_body.to_s.truncate(1200)
          }
        end

        {
          query: query.to_s,
          count: results.length,
          runbooks: results
        }
      end
    end
  end
end
