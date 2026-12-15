# Used by the client before it has a token: ask for a code, then collect the token once approved.
class Api::V1::PairingsController < ActionController::API
  rate_limit to: 10, within: 1.minute, only: :create, with: -> { render json: { error: "slow_down", message: "Too many requests" }, status: :too_many_requests }
  rate_limit to: 120, within: 1.minute, only: :claim, with: -> { render json: { error: "slow_down", message: "Too many requests" }, status: :too_many_requests }

  def create
    pairing = Pairing.start!(machine: params[:machine])
    render json: { code: pairing.code, secret: pairing.plain_secret, approve_url: pairing_url(pairing.code), expires_in: Pairing::LIFETIME.to_i }, status: :created
  end

  def claim
    pairing = Pairing.find_live(params[:code])
    return render(json: { error: "expired", message: "This code has expired. Start again." }, status: :gone) unless pairing
    return render(json: { status: "pending" }, status: :accepted) unless pairing.approved?

    token = pairing.claim!(params[:secret].to_s)
    token ? render(json: { status: "approved", token: token }) : render(json: { error: "forbidden", message: "Wrong secret" }, status: :forbidden)
  end
end
