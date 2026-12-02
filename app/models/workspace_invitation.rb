class WorkspaceInvitation < ApplicationRecord
  belongs_to :workspace
  belongs_to :invited_by, class_name: "User"

  has_secure_token :token

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  validates :email_address, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: WorkspaceMembership::ROLES }

  before_validation :assign_expiry, on: :create

  scope :pending, -> { where(accepted_at: nil).where("expires_at > ?", Time.current) }

  def pending?
    accepted_at.nil? && expires_at.future?
  end

  def expired?
    expires_at <= Time.current
  end

  def accept!(user)
    raise "Invitation is no longer valid" unless pending?

    ActiveRecord::Base.transaction do
      WorkspaceMembership.find_or_create_by!(workspace: workspace, user: user) do |m|
        m.role = role
      end
      update!(accepted_at: Time.current)
      AuditEvent.record!(
        workspace: workspace,
        actor: user,
        action: "workspace.member_joined",
        resource: self,
        metadata: { email_address: user.email_address, role: role }
      )
    end
  end

  private

  def assign_expiry
    self.expires_at ||= 7.days.from_now
  end
end
