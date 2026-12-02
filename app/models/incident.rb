class Incident < ApplicationRecord
  SEVERITIES = %w[sev1 sev2 sev3 sev4].freeze
  STATUSES = %w[open investigating draft_ready resolved].freeze

  belongs_to :workspace
  belongs_to :repository_source, optional: true
  belongs_to :created_by, class_name: "User", optional: true
  has_many :investigation_runs, dependent: :destroy
  has_many :incident_comments, -> { order(created_at: :asc) }, dependent: :destroy
  has_many :runbooks, foreign_key: :source_incident_id, dependent: :nullify

  validates :title, presence: true
  validates :severity, inclusion: { in: SEVERITIES }
  validates :status, inclusion: { in: STATUSES }
  validates :raw_input, presence: true

  after_save :refresh_search_vector!

  scope :resolved, -> { where(status: "resolved") }
  scope :active, -> { where.not(status: "resolved") }
  scope :recent, -> { order(created_at: :desc) }

  scope :search_full_text, ->(query) {
    return all if query.blank?

    sanitized = query.to_s.strip
    where("incidents.search_vector @@ plainto_tsquery('english', ?)", sanitized)
      .order(Arel.sql(sanitize_sql_array([ "ts_rank(incidents.search_vector, plainto_tsquery('english', ?)) DESC", sanitized ])))
  }

  def latest_run
    investigation_runs.order(created_at: :desc, id: :desc).first
  end

  def resolved?
    status == "resolved"
  end

  def refresh_search_vector!
    text = [ title, severity, raw_input ].compact.join(" ")
    self.class.where(id: id).update_all(
      [ "search_vector = to_tsvector('english', ?)", text ]
    )
  end
end
