class Workspace < ApplicationRecord
  PLANS = %w[free pro enterprise].freeze
  PLAN_LIMITS = {
    "free" => { repos: 2, monthly_runs: 25, members: 3, mcp_servers: 1 },
    "pro" => { repos: 15, monthly_runs: 250, members: 20, mcp_servers: 10 },
    "enterprise" => { repos: Float::INFINITY, monthly_runs: Float::INFINITY, members: Float::INFINITY, mcp_servers: Float::INFINITY }
  }.freeze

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
  validates :plan, inclusion: { in: PLANS }
  validates :retention_days, numericality: { only_integer: true, greater_than_or_equal_to: 7, less_than_or_equal_to: 3650 }
  validates :monthly_budget_cents, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true

  def plan_limits
    PLAN_LIMITS.fetch(plan, PLAN_LIMITS["free"])
  end

  def enforce_plans?
    ENV["FAULTLINE_ENFORCE_PLANS"] == "true" && !demo?
  end

  def repo_limit_reached?
    enforce_plans? && repository_sources.count >= plan_limits[:repos]
  end

  def monthly_run_limit_reached?
    enforce_plans? && current_month_runs_count >= plan_limits[:monthly_runs]
  end

  def current_month_runs_count
    InvestigationRun
      .joins(:incident)
      .where(incidents: { workspace_id: id })
      .where("investigation_runs.created_at >= ?", Time.current.beginning_of_month)
      .count
  end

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
