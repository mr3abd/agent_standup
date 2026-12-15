# Takes one session out of the stand-up: marks it private so later pushes are refused, and removes
# everything already derived from it. Alerts and digests quote the entries, so they go too.
module Compacts
  class Withdraw
    Result = Data.define(:entries, :alerts)

    def initialize(user:, session_id:)
      @user = user
      @session_id = session_id.to_s.strip
    end

    def call
      raise Ingest::Rejected.new(:invalid, "session_id is required") if @session_id.blank?

      Compact.transaction do
        @user.private_sessions.find_or_create_by!(session_id: @session_id)

        compacts = @user.compacts.where(session_id: @session_id).to_a
        alerts = Alert.where(id: AlertCompact.where(compact_id: compacts.map(&:id)).select(:alert_id)).to_a
        standups = Standup.where(date: compacts.map(&:work_date)).or(Standup.where(id: alerts.filter_map(&:standup_id))).to_a

        alerts.each(&:destroy!)
        compacts.each(&:destroy!)
        standups.each { |standup| standup.update!(digest: Standups::Digest.new(standup).to_markdown) if standup.completed? }

        Result.new(entries: compacts.size, alerts: alerts.size)
      end
    end
  end
end
