class RunbookRevision < ApplicationRecord
  belongs_to :runbook
  belongs_to :investigation_run, optional: true
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :approved_by, class_name: "User", optional: true

  validates :version_number, numericality: { only_integer: true, greater_than: 0 }, uniqueness: { scope: :runbook_id }

  before_save :populate_markdown_body
  after_commit :sync_runbook_search_vector

  def render_markdown
    lines = []
    lines << "# #{runbook.title}"
    lines << ""
    lines << "> **Status:** #{runbook.status.titleize} | **Revision:** v#{version_number}"
    lines << "> **Tags:** #{Array(runbook.tags).join(', ')}" if Array(runbook.tags).any?
    lines << "> **Approved:** #{approved_at.utc.iso8601}" if approved_at.present?
    lines << ""
    if summary.present?
      lines << "## Summary"
      lines << ""
      lines << summary.strip
      lines << ""
    end

    if Array(root_cause_hypotheses).any?
      lines << "## Root Cause"
      lines << ""
      Array(root_cause_hypotheses).each do |h|
        conf = h["confidence"] || h[:confidence]
        hyp = h["hypothesis"] || h[:hypothesis]
        reasoning = h["reasoning"] || h[:reasoning]
        lines << "- **#{hyp}**#{conf.present? ? " (`#{conf}` confidence)" : ""}"
        lines << "  - #{reasoning}" if reasoning.present?
      end
      lines << ""
    end

    if Array(timeline).any?
      lines << "## Timeline"
      lines << ""
      Array(timeline).each do |entry|
        ts = entry["timestamp"] || entry[:timestamp]
        ev = entry["event"] || entry[:event]
        lines << "- **#{ts}:** #{ev}"
      end
      lines << ""
    end

    if Array(steps).any?
      lines << "## Mitigation & Recovery Steps"
      lines << ""
      Array(steps).each_with_index do |step, idx|
        stitle = step["title"] || step[:title]
        instr = step["instruction"] || step[:instruction]
        lines << "#{idx + 1}. **#{stitle}**"
        lines << "   #{instr}" if instr.present?
      end
      lines << ""
    end

    if Array(verification_checks).any?
      lines << "## Verification Checks"
      lines << ""
      Array(verification_checks).each do |chk|
        check = chk["check"] || chk[:check]
        expected = chk["expected_outcome"] || chk[:expected_outcome]
        lines << "- [ ] **#{check}** — Expected: #{expected}"
      end
      lines << ""
    end

    lines.join("\n")
  end

  private

  def populate_markdown_body
    self.markdown_body = render_markdown if markdown_body.blank?
  end

  def sync_runbook_search_vector
    runbook&.refresh_search_vector!
  end
end
