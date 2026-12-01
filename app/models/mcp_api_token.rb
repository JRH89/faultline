require "digest"
require "securerandom"

class McpApiToken < ApplicationRecord
  VALID_SCOPES = %w[mcp:read incidents:write].freeze

  belongs_to :workspace

  attr_reader :raw_token

  validates :name, presence: true
  validates :token_prefix, presence: true
  validates :token_digest, presence: true, uniqueness: true
  validate :scopes_are_valid

  before_validation :generate_token, on: :create

  scope :active, -> { where(revoked_at: nil) }

  def self.authenticate(bearer_token, required_scope: nil)
    return nil if bearer_token.blank?

    digest = Digest::SHA256.hexdigest(bearer_token.to_s.strip)
    token = active.find_by(token_digest: digest)
    return nil unless token
    return nil if required_scope.present? && !token.has_scope?(required_scope)

    token
  end

  def has_scope?(scope)
    Array(scopes).include?(scope.to_s)
  end

  def active?
    revoked_at.nil?
  end

  def revoke!
    update!(revoked_at: Time.current)
  end

  def touch_last_used!
    update_column(:last_used_at, Time.current)
  end

  private

  def generate_token
    return if token_digest.present?

    secret = SecureRandom.hex(24)
    @raw_token = "flt_live_#{secret}"
    self.token_prefix = @raw_token[0, 14]
    self.token_digest = Digest::SHA256.hexdigest(@raw_token)
  end

  def scopes_are_valid
    list = Array(scopes).map(&:to_s).reject(&:blank?)
    if list.empty?
      errors.add(:scopes, "must include at least one scope")
    elsif (list - VALID_SCOPES).any?
      errors.add(:scopes, "contains invalid scopes")
    end
    self.scopes = list.uniq
  end
end
