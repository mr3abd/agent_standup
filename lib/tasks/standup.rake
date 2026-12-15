namespace :standup do
  desc "Run the stand-up now. DATE=2026-01-31 picks a day; default is the day the next scheduled run would review."
  task run: :environment do
    date = ENV["DATE"] ? Date.iso8601(ENV["DATE"]) : StandupTickJob.reviewed_date(Setting.current)
    standup = Standups::Runner.new(date: date).call
    puts standup.digest
    puts "\nStats: #{standup.stats.to_json}"
  end

  desc "Set a new password for EMAIL=someone@example.com and print it. For installations without email."
  task reset_password: :environment do
    user = User.find_by(email_address: ENV.fetch("EMAIL").strip.downcase) or abort "No person with that email."
    password = SecureRandom.base58(16)
    user.update!(password: password)
    user.sessions.destroy_all
    puts "New password for #{user.email_address}: #{password}"
  end
end
