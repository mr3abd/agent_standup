# Activity: every stand-up entry, searchable.
class CompactsController < ApplicationController
  def index
    @filters = params.permit(:q, :squad_id, :user_id, :repository_id).to_h
    @squads, @users, @repositories = Squad.ordered, User.ordered, Repository.ordered

    if @filters[:q].present?
      squad = Squad.find_by(id: @filters[:squad_id])
      @results = Compacts::Search.new(query: @filters[:q], days: 90, squad: squad, limit: 25).call
      @compacts = @results.map(&:compact)
    else
      scope = Compact.includes(:user, :squad, :repository, :signals).recent_first
      scope = scope.where(squad_id: @filters[:squad_id]) if @filters[:squad_id].present?
      scope = scope.where(user_id: @filters[:user_id]) if @filters[:user_id].present?
      scope = scope.where(repository_id: @filters[:repository_id]) if @filters[:repository_id].present?
      @compacts = scope.limit(100)
    end
  end

  def show
    @compact = Compact.includes(:signals, :alerts).find(params[:id])
  end
end
