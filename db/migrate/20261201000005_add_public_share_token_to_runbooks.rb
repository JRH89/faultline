class AddPublicShareTokenToRunbooks < ActiveRecord::Migration[8.1]
  def change
    add_column :runbooks, :public_share_token, :string
    add_index :runbooks, :public_share_token, unique: true
  end
end
