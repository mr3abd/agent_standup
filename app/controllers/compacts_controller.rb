# Activity: every stand-up entry, searchable.
class CompactsController < ApplicationController
  def index
    @filters = params.permit(:q, :squad_id, :user_id, :repository_id, :source).to_h
    @squads, @users, @repositories = Squad.ordered, User.ordered, Repository.ordered

    if @filters[:q].present?
      squad = Squad.find_by(id: @filters[:squad_id])
      @results = Compacts::Search.new(query: @filters[:q], days: 90, squad: squad, limit: 25).call
      @compacts = @results.map(&:compact)
      @compacts = @compacts.select { |compact| compact.source == @filters[:source] } if @filters[:source].present?
    else
      scope = Compact.includes(:user, :squad, :repository, :signals).recent_first
      scope = scope.where(squad_id: @filters[:squad_id]) if @filters[:squad_id].present?
      scope = scope.where(user_id: @filters[:user_id]) if @filters[:user_id].present?
      scope = scope.where(repository_id: @filters[:repository_id]) if @filters[:repository_id].present?
      @compacts = scope.from_source(@filters[:source]).limit(100)
    end
    @groups = Compact.grouped(@compacts.to_a)
  end

  def show
    @compact = Compact.includes(:signals, :alerts).find(params[:id])
    @removable = removable?(@compact)
    @session_entries = @compact.user.compacts.where(session_id: @compact.session_id).count
  end

  # Removes the whole session this entry came from and marks it private, so the next sync from
  # the developer's machine does not bring it back.
  def destroy
    compact = Compact.find(params[:id])
    return redirect_to(compact_path(compact), alert: "Only #{compact.user.name} or an admin can remove this entry.") unless removable?(compact)

    result = Compacts::Withdraw.new(user: compact.user, session_id: compact.session_id).call
    notice = "Removed #{helpers.pluralize(result.entries, "entry")} from that session"
    notice += " and #{helpers.pluralize(result.alerts, "alert")} raised from it" if result.alerts.positive?
    redirect_to compacts_path, notice: "#{notice}. The session is now private and will not be synced again."
  end

  private
    def removable?(compact) = compact.user_id == current_user.id || current_user.admin?
end
