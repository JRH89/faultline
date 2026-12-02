class Runbook < ApplicationRecord
  STATUSES = %w[draft approved archived].freeze
  STALE_AFTER = 90.days

  belongs_to :workspace
  belongs_to :source_incident, class_name: "Incident", optional: true
  belongs_to :current_revision, class_name: "RunbookRevision", optional: true
  belongs_to :approved_by, class_name: "User", optional: true
  has_many :revisions, -> { order(version_number: :desc) }, class_name: "RunbookRevision", dependent: :destroy

  validates :title, presence: true
  validates :slug, presence: true, uniqueness: { scope: :workspace_id }
  validates :status, inclusion: { in: STATUSES }

  before_validation :assign_slug, on: :create
  before_validation :normalize_tags
  before_destroy :clear_current_revision, prepend: true
  after_save :refresh_search_vector!

  scope :approved, -> { where(status: "approved") }
  scope :drafts, -> { where(status: "draft") }
  scope :recent, -> { order(updated_at: :desc) }

  scope :with_tag, ->(tag) {
    return all if tag.blank?

    where("runbooks.tags @> ?", [ tag.to_s.strip.downcase ].to_json)
  }

  scope :search_full_text, ->(query) {
    return all if query.blank?

    sanitized = query.to_s.strip
    where("runbooks.search_vector @@ plainto_tsquery('english', ?)", sanitized)
      .order(Arel.sql(sanitize_sql_array([ "ts_rank(runbooks.search_vector, plainto_tsquery('english', ?)) DESC", sanitized ])))
  }

  def approved?
    status == "approved"
  end

  def stale?
    approved? && approved_at.present? && approved_at < STALE_AFTER.ago
  end

  def publicly_shared?
    approved? && public_share_token.present?
  end

  def enable_public_share!
    update!(public_share_token: SecureRandom.urlsafe_base64(20))
  end

  def disable_public_share!
    update!(public_share_token: nil)
  end

  def to_param
    slug
  end

  def to_markdown
    current_revision&.markdown_body.presence || "# #{title}\n"
  end

  def refresh_search_vector!
    rev = current_revision || revisions.first
    text = [
      title,
      Array(tags).join(" "),
      rev&.summary,
      rev&.markdown_body
    ].compact.join(" ")

    self.class.where(id: id).update_all(
      [ "search_vector = to_tsvector('english', ?)", text ]
    )
  end

  private

  def assign_slug
    return if slug.present? || title.blank?

    base = title.parameterize
    candidate = base
    counter = 1
    while workspace && workspace.runbooks.where.not(id: id).exists?(slug: candidate)
      counter += 1
      candidate = "#{base}-#{counter}"
    end
    self.slug = candidate
  end

  def normalize_tags
    self.tags = Array(tags).flat_map { |t| t.to_s.split(",") }.map { |t| t.strip.downcase }.reject(&:blank?).uniq
  end

  def clear_current_revision
    update_column(:current_revision_id, nil) if current_revision_id.present?
  end
end
