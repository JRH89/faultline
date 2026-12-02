class NotificationWebhook < ApplicationRecord
  WEBHOOK_TYPES = %w[slack discord generic].freeze
  VALID_EVENTS = %w[incident.created investigation.completed runbook.approved].freeze

  belongs_to :workspace

  encrypts :signing_secret

  validates :name, presence: true
  validates :webhook_type, inclusion: { in: WEBHOOK_TYPES }
  validates :endpoint_url, presence: true, format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]) }
  validate :events_are_valid

  scope :enabled, -> { where(enabled: true) }

  def subscribed_to?(event_name)
    Array(events).include?(event_name.to_s)
  end

  private

  def events_are_valid
    list = Array(events).map(&:to_s).map(&:strip).reject(&:blank?).uniq
    if list.empty?
      errors.add(:events, "must include at least one event")
    elsif (list - VALID_EVENTS).any?
      errors.add(:events, "contains invalid event names")
    end
    self.events = list
  end
end
