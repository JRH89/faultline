require "digest"
require "json"

class AuditEvent < ApplicationRecord
  GENESIS_HASH = ("0" * 64).freeze

  belongs_to :workspace

  validates :actor_type, :action, :previous_hash, :entry_hash, presence: true

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  def self.record!(workspace:, actor: nil, actor_type: nil, actor_id: nil, action:, resource: nil, metadata: {})
    resolved_actor_type = actor_type || (actor ? actor.class.name : "System")
    resolved_actor_id = actor_id || (actor&.respond_to?(:id) ? actor.id.to_s : nil)

    # Sanitize sensitive keys from metadata before persisting
    safe_metadata = sanitize_metadata(metadata)
    timestamp = Time.current.utc.round(6)

    workspace.with_lock do
      last_event = workspace.audit_events.order(id: :desc).first
      prev_hash = last_event ? last_event.entry_hash : GENESIS_HASH

      canonical = canonical_payload(
        workspace_id: workspace.id,
        actor_type: resolved_actor_type,
        actor_id: resolved_actor_id,
        action: action.to_s,
        resource_type: resource&.class&.name,
        resource_id: resource&.id&.to_s,
        metadata: safe_metadata,
        created_at: timestamp.iso8601(6)
      )

      entry_hash = Digest::SHA256.hexdigest("#{prev_hash}#{canonical}")

      workspace.audit_events.create!(
        actor_type: resolved_actor_type,
        actor_id: resolved_actor_id,
        action: action.to_s,
        resource_type: resource&.class&.name,
        resource_id: resource&.id&.to_s,
        metadata: safe_metadata,
        previous_hash: prev_hash,
        entry_hash: entry_hash,
        created_at: timestamp
      )
    end
  end

  def self.verify_chain(workspace)
    events = workspace.audit_events.order(id: :asc).to_a
    expected_prev = GENESIS_HASH

    events.each do |event|
      return false unless event.previous_hash == expected_prev

      canonical = canonical_payload(
        workspace_id: event.workspace_id,
        actor_type: event.actor_type,
        actor_id: event.actor_id,
        action: event.action,
        resource_type: event.resource_type,
        resource_id: event.resource_id,
        metadata: event.metadata,
        created_at: event.created_at.utc.iso8601(6)
      )
      expected_hash = Digest::SHA256.hexdigest("#{expected_prev}#{canonical}")
      return false unless event.entry_hash == expected_hash

      expected_prev = event.entry_hash
    end

    true
  end

  def self.canonical_payload(hash)
    JSON.generate(deep_sort_keys(hash))
  end

  def self.deep_sort_keys(obj)
    case obj
    when Hash
      obj.transform_keys(&:to_s).sort.to_h.transform_values { |v| deep_sort_keys(v) }
    when Array
      obj.map { |v| deep_sort_keys(v) }
    else
      obj
    end
  end

  def self.sanitize_metadata(metadata)
    return {} unless metadata.is_a?(Hash)

    metadata.each_with_object({}) do |(k, v), acc|
      key = k.to_s
      if key.match?(/token|secret|password|authorization|api_key/i)
        acc[key] = "[REDACTED]"
      elsif v.is_a?(Hash)
        acc[key] = sanitize_metadata(v)
      else
        acc[key] = v
      end
    end
  end
end
