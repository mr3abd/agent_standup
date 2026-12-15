class StandupsController < ApplicationController
  def index
    @standups = Standup.recent_first.limit(60)
  end

  def show
    @standup = Standup.find_by!(date: params[:date])
    @alerts = @standup.alerts.by_priority.includes(compacts: %i[user squad])
    @by_squad = @standup.compacts.includes(:user, :squad, :repository).order(:id)
      .group_by { |compact| compact.squad&.name || "No squad" }.sort.to_h
    @missing = User.where(id: @standup.stats["missing_user_ids"]).ordered
  end
end
