class Citation < ApplicationRecord
  CLAIM_TYPES = %w[timeline hypothesis runbook_step verification_check].freeze
  SOURCE_TYPES = %w[repo_file git_commit incident_log runbook].freeze
  VERIFICATION_STATUSES = %w[verified unverified].freeze

  belongs_to :investigation_run
  belongs_to :tool_call, optional: true

  validates :claim_type, inclusion: { in: CLAIM_TYPES }
  validates :source_type, inclusion: { in: SOURCE_TYPES }
  validates :verification_status, inclusion: { in: VERIFICATION_STATUSES }
  validates :locator, :quoted_text, presence: true

  scope :verified, -> { where(verification_status: "verified") }
  scope :unverified, -> { where(verification_status: "unverified") }

  def verified?
    verification_status == "verified"
  end
end
