# Called from CI when a pull request is opened or updated. Authenticated with the repository token.
class Api::V1::PullRequestsController < ActionController::API
  def create
    repository = Repository.authenticate(request.authorization.to_s[/\ABearer (.+)\z/, 1])
    return render(json: { error: "unauthorized", message: "Missing, unknown or revoked repository token" }, status: :unauthorized) unless repository

    attributes = params.permit(:provider, :number, :url, :title, :description, :source_branch, :target_branch, :state,
                               :author_email, :author_login, :diff, files: [], commits: [])
    result = PullRequests::Ingest.new(repository: repository, params: attributes).call
    return render(json: { removed: result.removed, alerts: [] }) unless result.compact

    render json: {
      entry_url: compact_url(result.compact), summarized_by: result.summarized_by,
      alerts: result.alerts.map { |alert| alert.as_brief.merge(url: alert_url(alert)) }
    }, status: :created
  rescue Compacts::Ingest::Rejected => error
    render json: { error: error.code, message: error.message }, status: :unprocessable_entity
  end
end
