class Admin::RepositoriesController < Admin::BaseController
  def index
    @repositories = Repository.ordered
    @repository = Repository.new
  end

  def create
    @repository = Repository.new(params.require(:repository).permit(:remote_url, :name))
    if @repository.save
      redirect_to admin_repositories_path, notice: "#{@repository.name} registered. Agents working in it will now sync."
    else
      @repositories = Repository.ordered
      render :index, status: :unprocessable_entity
    end
  end

  def destroy
    repository = Repository.find(params[:id])
    repository.destroy
    redirect_to admin_repositories_path, notice: "#{repository.name} removed. New work in it is no longer accepted.", status: :see_other
  end
end
