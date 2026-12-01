class McpServerConfig < ApplicationRecord
  belongs_to :workspace

  encrypts :auth_token

  validates :name, presence: true
  validates :endpoint_url, presence: true, format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]) }
  validates :auth_header_name, presence: true

  scope :enabled, -> { where(enabled: true) }

  def allowed_tool_names
    Array(allowed_tools).map(&:to_s).map(&:strip).reject(&:blank?).uniq
  end

  def allows_tool?(tool_name)
    allowed_tool_names.include?(tool_name.to_s)
  end
end
