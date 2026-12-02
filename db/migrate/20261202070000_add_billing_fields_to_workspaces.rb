class AddBillingFieldsToWorkspaces < ActiveRecord::Migration[8.1]
  def change
    add_column :workspaces, :plan, :string, default: "free", null: false
    add_column :workspaces, :stripe_customer_id, :string
    add_column :workspaces, :stripe_subscription_id, :string
    add_index :workspaces, :stripe_customer_id
    add_index :workspaces, :stripe_subscription_id
  end
end
