require "test_helper"

class RunnerTest < ActiveSupport::TestCase
  setup do
    complete_setup!
    @ahmed = create_person("Ahmed", squad: "Students")
    @omar = create_person("Omar", squad: "Teachers")
    @ahmed.agents.create!(name: "a")
    create_person("Quiet", squad: "Students").agents.create!(name: "q")
    create_compact(@ahmed, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    create_compact(@omar, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
  end

  def run_standup(client = FakeLlm.new) = Standups::Runner.new(date: TODAY, client: client, notify: false).call

  test "without an LLM, rules raise the alert" do
    standup = run_standup

    assert standup.completed?
    alert = Alert.sole
    assert_equal "duplicate", alert.kind
    assert_equal "cross_squad", alert.scope
    assert_equal "heuristic", alert.judged_by
    assert_equal %w[Ahmed Omar], alert.people.map(&:name).sort
    assert_equal 1, standup.stat(:alerts_new)
    assert_includes standup.digest, "Ahmed and Omar"
  end

  test "the LLM decides the kind, severity and wording" do
    llm = FakeLlm.new(answer: { "overlap" => true, "kind" => "reusable", "severity" => "high", "title" => "Omar can reuse Ahmed's importer",
                                "explanation" => "Both build an importer.", "recommendation" => "Omar should call Ahmed." })
    run_standup(llm)

    alert = Alert.sole
    assert_equal [ "reusable", "high", "llm", "Omar can reuse Ahmed's importer" ], [ alert.kind, alert.severity, alert.judged_by, alert.title ]
    assert_includes llm.questions.sole, "BulkUpload::Importer"
  end

  test "the LLM can say it is not an overlap" do
    standup = run_standup(FakeLlm.new(answer: { "overlap" => false }))

    assert_empty Alert.all
    assert_equal 1, standup.stat(:not_overlaps)
  end

  test "falls back to rules when the LLM fails" do
    run_standup(FakeLlm.new(error: "rate limited"))
    assert_equal "heuristic", Alert.sole.judged_by
  end

  test "running again updates the same alert instead of adding another" do
    run_standup
    create_compact(@omar, date: TODAY + 1, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    standup = Standups::Runner.new(date: TODAY + 1, client: FakeLlm.new, notify: false).call

    assert_equal 1, Alert.count
    assert_equal 3, Alert.sole.compacts.count
    assert_equal [ 0, 1 ], [ standup.stat(:alerts_new), standup.stat(:alerts_updated) ]
  end

  test "a dismissed alert is not raised again" do
    run_standup
    Alert.sole.update!(status: "dismissed", note: "Agreed to share the importer")
    standup = run_standup

    assert_equal "dismissed", Alert.sole.status
    assert_equal 1, standup.stat(:suppressed)
  end

  test "records who has an agent but did not sync" do
    standup = run_standup
    assert_equal [ "Quiet" ], User.where(id: standup.stats["missing_user_ids"]).pluck(:name)
    assert_includes standup.digest, "No sync from: Quiet"
  end

  test "the scheduled job runs once the configured time has passed, for the day that just ended" do
    Setting.current.update!(standup_time: "00:30", timezone: "UTC")
    zone = ActiveSupport::TimeZone["UTC"]

    travel_to zone.local(2026, 3, 11, 0, 10) do
      StandupTickJob.perform_now
      assert_empty Standup.all
    end
    travel_to zone.local(2026, 3, 11, 0, 40) do
      2.times { StandupTickJob.perform_now }
      assert_equal [ TODAY ], Standup.pluck(:date)
    end
  end

  test "the webhook payload carries the fields needed for filtering" do
    standup = run_standup
    payload = StandupNotifier.new(standup).payload

    assert_equal "standup.completed", payload[:event]
    assert_equal [ %w[kind severity scope squads people].sort ], payload[:alerts].map { |alert| (alert.keys.map(&:to_s) & %w[kind severity scope squads people]).sort }
    assert_includes payload[:text], "Duplicate work"
  end
end
