class CreateMembers < ActiveRecord::Migration[8.1]
  def change
    create_table :members do |t|
      t.references :team, null: false, foreign_key: true
      t.string :email, null: false
      t.string :role, null: false, default: "member"
      t.string :api_token, null: false
      t.timestamps
    end
    add_index :members, :email, unique: true
    add_index :members, :api_token, unique: true
  end
end
