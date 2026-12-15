# "Run stand-up now" from the settings page.
class RunStandupJob < ApplicationJob
  queue_as :default

  def perform(date)
    Standups::Runner.new(date: Date.iso8601(date.to_s)).call
  end
end
