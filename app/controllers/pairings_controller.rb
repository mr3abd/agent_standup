# The page a person opens to approve a coding agent that asked to be connected.
class PairingsController < ApplicationController
  before_action :set_pairing, only: %i[show update]

  def new
    code = Pairing.normalize(params[:code])
    redirect_to pairing_path(code) if code
    flash.now[:alert] = "That is not a valid code." if params[:code].present? && !code
  end

  def show
    @name = "#{current_user.name} · Claude Code#{" · #{@pairing.machine}" if @pairing.machine.present?}"
  end

  def update
    return redirect_to(agents_path, notice: "That agent is already connected.") if @pairing.approved?

    agent = @pairing.approve!(user: current_user, name: params[:name].presence || "#{current_user.name} · Claude Code")
    redirect_to agent_path(agent), notice: "Connected. Go back to your terminal: the agent finishes setting itself up."
  rescue ActiveRecord::RecordInvalid => error
    redirect_to pairing_path(@pairing.code), alert: error.record.errors.full_messages.to_sentence
  end

  private
    def set_pairing
      @pairing = Pairing.find_live(params[:code])
      redirect_to new_pairing_path, alert: "That code is unknown or has expired. Run the connect command again." unless @pairing
    end
end
