class IncidentComment < ApplicationRecord
  belongs_to :incident
  belongs_to :user

  validates :body, presence: true, length: { maximum: 5000 }
end
