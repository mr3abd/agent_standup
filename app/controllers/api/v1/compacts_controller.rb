class Api::V1::CompactsController < Api::V1::BaseController
  def create
    attributes = params.permit(
      :session_id, :work_date, :repository_remote, :branch, :kind, :status, :product_summary, :tech_summary, :pr_url,
      files: [], artifacts: [], topics: []
    )
    compact = Compacts::Ingest.new(agent: current_agent, params: attributes).call
    render json: { id: compact.id, work_date: compact.work_date, url: compact_url(compact) }, status: :created
  rescue Compacts::Ingest::Rejected => error
    render json: { error: error.code, message: error.message }, status: :unprocessable_entity
  end
end
