class CreateIncidentComments < ActiveRecord::Migration[8.1]
  def change
    create_table :incident_comments do |t|
      t.references :incident, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.text :body, null: false
      t.timestamps
    end
    add_index :incident_comments, [ :incident_id, :created_at ]
  end
end
