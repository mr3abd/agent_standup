class Admin::SquadsController < Admin::BaseController
  before_action :set_squad, only: %i[edit update destroy]

  def index
    @squads = Squad.ordered.includes(:users)
    @squad = Squad.new
  end

  def create
    @squad = Squad.new(squad_params)
    if @squad.save
      redirect_to admin_squads_path, notice: "Squad #{@squad.name} created."
    else
      @squads = Squad.ordered.includes(:users)
      render :index, status: :unprocessable_entity
    end
  end

  def edit
    @members = @squad.users.ordered
    @others = User.where.not(squad_id: @squad.id).or(User.where(squad_id: nil)).ordered
  end

  def update
    if params[:add_user_id].present?
      User.find(params[:add_user_id]).update!(squad: @squad)
      redirect_to edit_admin_squad_path(@squad), notice: "Member added."
    elsif params[:remove_user_id].present?
      @squad.users.find(params[:remove_user_id]).update!(squad: nil)
      redirect_to edit_admin_squad_path(@squad), notice: "Member removed."
    elsif @squad.update(squad_params)
      redirect_to admin_squads_path, notice: "Squad renamed."
    else
      edit
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @squad.destroy
    redirect_to admin_squads_path, notice: "Squad #{@squad.name} deleted. Its members now have no squad.", status: :see_other
  end

  private
    def set_squad = @squad = Squad.find(params[:id])
    def squad_params = params.require(:squad).permit(:name)
end
