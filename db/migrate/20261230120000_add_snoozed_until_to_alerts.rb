# Lets a person put an alert away for a few days. It comes back by itself when the time passes.
class AddSnoozedUntilToAlerts < ActiveRecord::Migration[8.1]
  def change
    add_column :alerts, :snoozed_until, :datetime
  end
end
