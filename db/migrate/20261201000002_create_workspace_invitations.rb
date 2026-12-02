class CreateWorkspaceInvitations < ActiveRecord::Migration[8.1]
  def change
    create_table :workspace_invitations do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :invited_by, null: false, foreign_key: { to_table: :users }
      t.string :email_address, null: false
      t.string :role, null: false, default: "member"
      t.string :token, null: false
      t.datetime :expires_at, null: false
      t.datetime :accepted_at
      t.timestamps
    end

    add_index :workspace_invitations, :token, unique: true
    add_index :workspace_invitations, [ :workspace_id, :email_address ]
  end
end
