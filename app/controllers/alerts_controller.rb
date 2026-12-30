class AlertsController < ApplicationController
  before_action :set_alert, only: %i[show update snooze unsnooze]

  def index
    @filters = params.permit(:kind, :severity, :scope, :squad_id, :status).to_h
    @alerts = Alert.filtered(@filters).by_priority.includes(compacts: %i[user squad]).limit(200)
    @squads = Squad.ordered
    @open_count = Alert.needing_attention.count
    @last_standup = Standup.recent_first.first
  end

  def show
    @compacts = @alert.compacts.includes(:user, :squad, :repository, :signals).order(:work_date)
    @sides = @compacts.group_by(&:user)
    @shared = %w[file artifact topic].index_with do |kind|
      @sides.values.map { |compacts| compacts.flat_map { |compact| compact.values_for(kind) }.uniq }.reduce(:&) || []
    end
  end

  def update
    attributes = params.require(:alert).permit(:status, :note, :owner_id)
    if @alert.update(attributes)
      redirect_to @alert, notice: "Alert updated."
    else
      redirect_to @alert, alert: @alert.errors.full_messages.to_sentence
    end
  end

  def snooze
    days = params[:days].to_i
    return redirect_to(@alert, alert: "Choose 1 day, 3 days or 1 week.") unless Alert::SNOOZE_DAYS.key?(days)

    @alert.snooze!(days)
    redirect_to @alert, notice: "Snoozed until #{helpers.snooze_date(@alert)}."
  rescue ActiveRecord::RecordInvalid
    redirect_to @alert, alert: @alert.errors.full_messages.to_sentence
  end

  def unsnooze
    @alert.unsnooze!
    redirect_to @alert, notice: "Alert is active again."
  end

  private
    def set_alert = @alert = Alert.find(params[:id])
end
