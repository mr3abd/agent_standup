class Api::V1::SearchesController < Api::V1::BaseController
  def show
    results = Compacts::Search.new(query: params[:q], days: params[:days], exclude_user: current_user).call
    render json: { results: results.map { |result| result.compact.as_brief.merge(match: result.via, score: result.score) } }
  end
end
