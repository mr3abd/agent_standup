# Lets an agent entry join the line of work of its pull request even when the two were recorded
# under different branch names.
class AddStreamBranchToCompacts < ActiveRecord::Migration[8.1]
  def change
    add_column :compacts, :stream_branch, :string
  end
end
