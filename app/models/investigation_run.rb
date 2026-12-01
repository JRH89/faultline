class InvestigationRun < ApplicationRecord
  STATUSES = %w[queued running verifying completed failed cancelled].freeze
  MODES = %w[live replay].freeze

  belongs_to :incident
  has_many :tool_calls, -> { order(step_number: :asc, id: :asc) }, dependent: :destroy
  has_many :citations, dependent: :destroy
  has_many :runbook_revisions, dependent: :nullify

  delegate :workspace, to: :incident

  validates :status, inclusion: { in: STATUSES }
  validates :mode, inclusion: { in: MODES }
  validates :max_steps, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 25 }

  def in_progress?
    status.in?(%w[queued running verifying])
  end

  def completed?
    status == "completed"
  end

  def cancelled?
    status == "cancelled"
  end

  def failed?
    status == "failed"
  end

  def live?
    mode == "live"
  end

  def replay?
    mode == "replay"
  end

  def total_tokens
    prompt_tokens.to_i + completion_tokens.to_i
  end

  def verification_rate
    total = verification_summary.to_h["total"].to_i
    return nil if total.zero?

    verified = verification_summary.to_h["verified"].to_i
    ((verified.to_f / total) * 100).round(1)
  end

  def estimated_cost_dollars
    format("$%.4f", estimated_cost_cents.to_f / 100.0)
  end

  def stream_name
    "investigation_run_#{id}"
  end
end
