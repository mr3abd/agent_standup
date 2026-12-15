class Admin::UsersController < Admin::BaseController
  before_action :set_user, only: %i[edit update destroy]

  def index
    @users = User.ordered.includes(:squad, :agents)
    @user = User.new(role: "member")
    @squads = Squad.ordered
  end

  def create
    @user = User.new(user_params.merge(password: SecureRandom.base58(32)))
    if @user.save
      redirect_to admin_users_path, notice: "#{@user.name} added. Send them the invite link shown next to their name."
    else
      @users = User.ordered.includes(:squad, :agents)
      @squads = Squad.ordered
      render :index, status: :unprocessable_entity
    end
  end

  def edit
    @squads = Squad.ordered
  end

  def update
    attributes = user_params
    if @user == current_user && attributes[:role].present? && attributes[:role] != "admin"
      return redirect_to edit_admin_user_path(@user), alert: "You cannot remove your own admin role."
    end

    if @user.update(attributes)
      redirect_to admin_users_path, notice: "#{@user.name} updated."
    else
      @squads = Squad.ordered
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    if @user == current_user
      redirect_to admin_users_path, alert: "You cannot delete yourself."
    else
      @user.destroy
      redirect_to admin_users_path, notice: "#{@user.name} deleted.", status: :see_other
    end
  end

  private
    def set_user = @user = User.find(params[:id])
    def user_params = params.require(:user).permit(:name, :email_address, :role, :squad_id, :git_identities)
end
