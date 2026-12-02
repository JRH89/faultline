class AddProductGovernanceAndWebhooks < ActiveRecord::Migration[8.1]
  def change
    add_column :workspaces, :monthly_budget_cents, :integer
    add_column :workspaces, :retention_days, :integer, null: false, default: 90

    add_column :repository_sources, :webhook_secret, :text

    create_table :notification_webhooks do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :name, null: false
      t.string :webhook_type, null: false, default: "slack"
      t.string :endpoint_url, null: false
      t.text :signing_secret
      t.jsonb :events, null: false, default: [ "investigation.completed", "runbook.approved" ]
      t.boolean :enabled, null: false, default: true
      t.datetime :last_delivered_at
      t.text :last_error
      t.timestamps
    end
  end
end
