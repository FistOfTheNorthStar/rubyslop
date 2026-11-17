class CreateExpenses < ActiveRecord::Migration[8.1]
  def change
    create_table :expenses do |t|
      t.references :member, null: false, foreign_key: true
      t.integer :amount_cents, null: false
      t.string :currency, null: false, default: "EUR"
      t.string :description, null: false
      t.string :status, null: false, default: "pending"
      t.string :receipt_url
      t.timestamps
    end
    add_index :expenses, :status
  end
end
