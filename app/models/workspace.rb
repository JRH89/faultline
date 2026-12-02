class Workspace < ApplicationRecord
  belongs_to :owner, class_name: "User"
  has_many :workspace_memberships, dependent: :destroy
  has_many :workspace_invitations, dependent: :destroy
  has_many :users, through: :workspace_memberships
  has_many :repository_sources, dependent: :destroy
  has_many :mcp_server_configs, dependent: :destroy
  has_many :mcp_api_tokens, dependent: :destroy
  has_many :incidents, dependent: :destroy
  has_many :runbooks, dependent: :destroy
  has_many :audit_events, dependent: :destroy
  has_many :notification_webhooks, dependent: :destroy

  validates :name, presence: true
  validates :slug, presence: true, uniqueness: true
  validates :retention_days, numericality: { only_integer: true, greater_than_or_equal_to: 7, less_than_or_equal_to: 3650 }
  validates :monthly_budget_cents, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true

  def current_month_spend_cents
    InvestigationRun
      .joins(:incident)
      .where(incidents: { workspace_id: id })
      .where("investigation_runs.created_at >= ?", Time.current.beginning_of_month)
      .sum(:estimated_cost_cents)
  end

  def budget_exceeded?
    monthly_budget_cents.present? && current_month_spend_cents >= monthly_budget_cents
  end

  before_validation :assign_slug, on: :create

  scope :demo_workspaces, -> { where(demo: true) }

  def self.demo_workspace
    find_by(demo: true)
  end

  private

  def assign_slug
    return if slug.present? || name.blank?

    base = name.parameterize
    candidate = base
    counter = 1
    while Workspace.exists?(slug: candidate)
      counter += 1
      candidate = "#{base}-#{counter}"
    end
    self.slug = candidate
  end
end
