class ToolCall < ApplicationRecord
  STATUSES = %w[ok error denied].freeze

  belongs_to :investigation_run
  has_many :citations, dependent: :nullify

  validates :step_number, numericality: { only_integer: true, greater_than: 0 }
  validates :mcp_server_name, :tool_name, presence: true
  validates :status, inclusion: { in: STATUSES }

  def ok?
    status == "ok"
  end

  def denied?
    status == "denied"
  end

  def error?
    status == "error"
  end
end
