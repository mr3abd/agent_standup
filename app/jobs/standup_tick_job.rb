# Runs every few minutes and starts the stand-up once the configured time has passed.
# The stand-up time is an admin setting, so it cannot be a fixed cron line.
class StandupTickJob < ApplicationJob
  queue_as :default

  def perform(now: Time.current)
    setting = Setting.current
    return unless setting.setup_complete?

    today = setting.today
    return if now < setting.standup_due_at(today)

    date = self.class.reviewed_date(setting, today)
    return if Standup.exists?(date: date)
    return unless Compact.where(work_date: (date - 1)..(date + 1)).exists?

    Standups::Runner.new(date: date, setting: setting).call
  rescue ActiveRecord::RecordNotUnique
    # Another process started the same stand-up.
  end

  # A stand-up shortly after midnight reviews the day that just ended; one in the afternoon or evening reviews today.
  def self.reviewed_date(setting, today = setting.today)
    setting.standup_time.to_i < 12 ? today - 1 : today
  end
end
