class RepositorySource < ApplicationRecord
  SOURCE_TYPES = %w[bundled_sample github_public github_private].freeze
  SYNC_STATUSES = %w[pending ready failed].freeze

  belongs_to :workspace
  has_many :incidents, dependent: :nullify

  encrypts :access_token
  encrypts :webhook_secret

  validates :name, presence: true
  validates :source_type, inclusion: { in: SOURCE_TYPES }
  validates :sync_status, inclusion: { in: SYNC_STATUSES }
  validates :repo_url, presence: true, unless: :bundled_sample?

  after_destroy :cleanup_checkout_directory

  def bundled_sample?
    source_type == "bundled_sample"
  end

  def ready?
    sync_status == "ready"
  end

  def checkout_path
    Rails.root.join("storage", "repos", workspace_id.to_i.to_s, id.to_i.to_s)
  end

  def sync!
    Repositories::SyncService.new(self).call
  end

  private

  def cleanup_checkout_directory
    FileUtils.rm_rf(checkout_path) if checkout_path.exist?
  end
end
