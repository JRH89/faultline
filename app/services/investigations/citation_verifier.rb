module Investigations
  class CitationVerifier
    CLAIM_SECTIONS = {
      "timeline" => "timeline",
      "root_cause_hypotheses" => "hypothesis",
      "runbook_steps" => "runbook_step",
      "verification_checks" => "verification_check"
    }.freeze

    def initialize(investigation_run)
      @run = investigation_run
      @incident = investigation_run.incident
      @tool_calls = investigation_run.tool_calls.where(status: "ok").to_a
    end

    def call(draft_payload)
      @run.citations.delete_all

      total = 0
      verified = 0
      unverified = 0

      CLAIM_SECTIONS.each do |payload_key, claim_type|
        items = Array(draft_payload[payload_key] || draft_payload[payload_key.to_sym])
        items.each_with_index do |item, idx|
          citations = Array(item["citations"] || item[:citations])
          citations.each do |raw|
            total += 1
            citation = verify_one(raw, claim_type: claim_type, claim_index: idx)
            if citation.verified?
              verified += 1
            else
              unverified += 1
            end
          end
        end
      end

      summary = {
        "total" => total,
        "verified" => verified,
        "unverified" => unverified
      }
      @run.update!(verification_summary: summary)
      summary
    end

    private

    def verify_one(raw, claim_type:, claim_index:)
      source_type = (raw["source_type"] || raw[:source_type]).to_s.strip
      locator = (raw["locator"] || raw[:locator]).to_s.strip
      quote = (raw["quote"] || raw[:quote] || raw["quoted_text"] || raw[:quoted_text]).to_s.strip

      locator = source_type if locator.blank?
      quote = "(empty quote)" if quote.blank?

      unless Citation::SOURCE_TYPES.include?(source_type)
        # Never coerce an unknown source type into one we can verify: a hallucinated
        # source must stay visibly unverified for the reviewer.
        note = "Unsupported citation source_type: #{source_type.presence || '(blank)'}"
        source_type = "incident_log"
        return create_citation(claim_type, claim_index, source_type, locator, quote,
                               { status: "unverified", tool_call: nil, note: note })
      end

      result = case source_type
      when "repo_file"
        verify_repo_file(locator, quote)
      when "git_commit"
        verify_git_commit(locator, quote)
      when "incident_log"
        verify_incident_log(quote)
      when "runbook"
        verify_runbook(locator, quote)
      else
        { status: "unverified", tool_call: nil, note: "Unsupported citation source_type: #{source_type}" }
      end

      create_citation(claim_type, claim_index, source_type, locator, quote, result)
    end

    def create_citation(claim_type, claim_index, source_type, locator, quote, result)
      @run.citations.create!(
        tool_call: result[:tool_call],
        claim_type: claim_type,
        claim_index: claim_index,
        source_type: source_type,
        locator: locator,
        quoted_text: quote,
        verification_status: result[:status],
        verification_note: result[:note]
      )
    end

    def verify_repo_file(locator, quote)
      path, range_start, range_end = parse_file_locator(locator)
      normalized_quote = normalize_ws(quote)

      read_calls = @tool_calls.select { |tc| tc.tool_name == "read_file" && tc.result_payload.to_h["path"].to_s == path }
      search_calls = @tool_calls.select { |tc| tc.tool_name == "search_repo" }

      read_calls.each do |tc|
        payload = tc.result_payload.to_h
        read_start = payload["start_line"].to_i
        read_end = payload["end_line"].to_i

        if range_start && (range_start < read_start || (range_end && range_end > read_end))
          next
        end

        # With a cited range, the quote must fall inside those lines, not merely
        # somewhere in a read that happens to cover them.
        content = if range_start
          lines_in_range(payload["content"].to_s, read_start, range_start, range_end)
        else
          strip_line_numbers(payload["content"].to_s)
        end

        if normalize_ws(content).include?(normalized_quote)
          return { status: "verified", tool_call: tc, note: "Verified against read_file output for #{path}" }
        end
      end

      search_calls.each do |tc|
        matches = Array(tc.result_payload.to_h["matches"]).select { |m| m["path"].to_s == path }
        next if matches.empty?

        if range_start
          matches = matches.select do |m|
            line_num = m["line"].to_i
            line_num >= range_start && (range_end.nil? || line_num <= range_end)
          end
        end

        combined = matches.map { |m| m["text"].to_s }.join("\n")
        if normalize_ws(combined).include?(normalized_quote)
          return { status: "verified", tool_call: tc, note: "Verified against search_repo output for #{path}" }
        end
      end

      if read_calls.any? && range_start
        {
          status: "unverified",
          tool_call: read_calls.first,
          note: "Quoted text or line range #{range_start}-#{range_end || range_start} not found in recorded read_file output for #{path}"
        }
      elsif read_calls.any?
        {
          status: "unverified",
          tool_call: read_calls.first,
          note: "Quoted text not found in recorded read_file output for #{path}"
        }
      else
        {
          status: "unverified",
          tool_call: nil,
          note: "No recorded read_file or search_repo output matched #{path}"
        }
      end
    end

    def verify_git_commit(locator, quote)
      sha_prefix = locator.strip.downcase
      if sha_prefix.length < 7
        return { status: "unverified", tool_call: nil, note: "Commit SHA prefix '#{locator}' must be at least 7 characters" }
      end

      normalized_quote = normalize_ws(quote)
      commit_calls = @tool_calls.select { |tc| tc.tool_name == "recent_commits" }

      commit_calls.each do |tc|
        commits = Array(tc.result_payload.to_h["commits"])
        matched = commits.find { |c| c["sha"].to_s.downcase.start_with?(sha_prefix) }
        next unless matched

        haystack = [ matched["subject"], matched["diff_excerpt"], matched["author"], matched["date"] ].compact.join("\n")
        if normalize_ws(haystack).include?(normalized_quote)
          return { status: "verified", tool_call: tc, note: "Verified against recent_commits output for #{matched['short_sha']}" }
        else
          return {
            status: "unverified",
            tool_call: tc,
            note: "Commit #{sha_prefix} was found, but quoted text did not match commit message or diff excerpt"
          }
        end
      end

      { status: "unverified", tool_call: nil, note: "Commit #{sha_prefix} not found in any recorded recent_commits output" }
    end

    def verify_incident_log(quote)
      normalized_quote = normalize_ws(quote)

      if normalize_ws(@incident.raw_input.to_s).include?(normalized_quote)
        # Prefer linking to a matching slice_logs tool call if present
        matching_tc = @tool_calls.find do |tc|
          next false unless tc.tool_name == "slice_logs"

          slices_text = Array(tc.result_payload.to_h["slices"]).map { |s| strip_line_numbers(s["excerpt"].to_s) }.join("\n")
          normalize_ws(slices_text).include?(normalized_quote)
        end
        return { status: "verified", tool_call: matching_tc, note: "Verified verbatim against incident raw input" }
      end

      @tool_calls.select { |tc| tc.tool_name == "slice_logs" }.each do |tc|
        slices_text = Array(tc.result_payload.to_h["slices"]).map { |s| strip_line_numbers(s["excerpt"].to_s) }.join("\n")
        if normalize_ws(slices_text).include?(normalized_quote)
          return { status: "verified", tool_call: tc, note: "Verified against slice_logs output" }
        end
      end

      { status: "unverified", tool_call: nil, note: "Quoted text not found in incident raw_input or slice_logs outputs" }
    end

    def verify_runbook(locator, quote)
      normalized_quote = normalize_ws(quote)
      needle = locator.strip.downcase

      @tool_calls.select { |tc| tc.tool_name == "search_runbooks" }.each do |tc|
        runbooks = Array(tc.result_payload.to_h["runbooks"])
        matched = runbooks.find do |rb|
          rb["slug"].to_s.downcase == needle || rb["title"].to_s.downcase == needle
        end
        next unless matched

        haystack = [ matched["title"], matched["slug"], matched["summary"], matched["markdown_excerpt"] ].compact.join("\n")
        if normalize_ws(haystack).include?(normalized_quote)
          return { status: "verified", tool_call: tc, note: "Verified against search_runbooks output for #{matched['slug']}" }
        else
          return {
            status: "unverified",
            tool_call: tc,
            note: "Runbook '#{locator}' was found, but quoted text did not appear in search_runbooks output"
          }
        end
      end

      { status: "unverified", tool_call: nil, note: "Runbook '#{locator}' not found in any recorded search_runbooks output" }
    end

    def parse_file_locator(locator)
      if locator =~ /\A(.+):(\d+)(?:-(\d+))?\z/
        path = Regexp.last_match(1).strip
        start_line = Regexp.last_match(2).to_i
        end_line = Regexp.last_match(3)&.to_i || start_line
        [ path, start_line, end_line ]
      else
        [ locator.strip, nil, nil ]
      end
    end

    # Returns the text of lines range_start..range_end from a read_file payload.
    # Lines carry "  N | " prefixes; unnumbered lines are counted from read_start.
    def lines_in_range(text, read_start, range_start, range_end)
      expected = read_start.positive? ? read_start : 1
      text.lines.filter_map do |line|
        if (m = line.match(/\A\s*(\d+)\s*\|\s?(.*)\z/m))
          number = m[1].to_i
          body = m[2]
        else
          number = expected
          body = line
        end
        expected = number + 1
        body if number >= range_start && number <= range_end
      end.join
    end

    def strip_line_numbers(text)
      text.lines.map { |line| line.sub(/\A\s*\d+\s*\|\s?/, "") }.join
    end

    def normalize_ws(str)
      str.to_s.gsub(/\s+/, " ").strip
    end
  end
end
