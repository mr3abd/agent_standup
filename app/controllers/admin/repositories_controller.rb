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

  def update
    repository = Repository.find(params[:id])
    if repository.update(params.require(:repository).permit(:source))
      redirect_to admin_repositories_path, notice: "#{repository.name} now takes entries from: #{Repository::SOURCES[repository.source].downcase}.", status: :see_other
    else
      redirect_to admin_repositories_path, alert: repository.errors.full_messages.to_sentence, status: :see_other
    end
  end

  # Shows the new token once, with the steps to set up repo mode.
  def token
    @repository = Repository.find(params[:id])
    @token = @repository.issue_token!
  end

  def revoke_token
    repository = Repository.find(params[:id])
    repository.revoke_token!
    redirect_to admin_repositories_path, notice: "The token for #{repository.name} no longer works.", status: :see_other
  end

  def destroy
    repository = Repository.find(params[:id])
    repository.destroy
    redirect_to admin_repositories_path, notice: "#{repository.name} removed. New work in it is no longer accepted.", status: :see_other
  end
end
