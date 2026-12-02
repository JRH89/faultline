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

  validates :name, presence: true
  validates :slug, presence: true, uniqueness: true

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
