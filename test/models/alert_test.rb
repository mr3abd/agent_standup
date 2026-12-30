require "test_helper"

class AlertTest < ActiveSupport::TestCase
  def create_alert(**attributes)
    Alert.create!({ kind: "duplicate", scope: "same_squad", title: "Two people, one importer", fingerprint: SecureRandom.hex(8) }.merge(attributes))
  end

  test "a snoozed alert needs no attention until the time passes, then comes back by itself" do
    alert = create_alert
    alert.snooze!(3)

    assert alert.snoozed?
    assert_includes Alert.snoozed, alert
    assert_not_includes Alert.needing_attention, alert
    assert_includes Alert.active, alert, "snoozing does not change the status"

    travel 3.days + 1.minute do
      assert_not alert.reload.snoozed?
      assert_includes Alert.needing_attention, alert
      assert_not_includes Alert.snoozed, alert
    end
  end

  test "unsnoozing brings the alert back at once" do
    alert = create_alert(status: "acknowledged")
    alert.snooze!(7)
    alert.unsnooze!

    assert_not alert.snoozed?
    assert_includes Alert.needing_attention, alert
  end

  test "a resolved or dismissed alert cannot be snoozed" do
    %w[resolved dismissed].each do |status|
      alert = create_alert(status: status)
      assert_raises(ActiveRecord::RecordInvalid) { alert.snooze!(1) }
      assert_nil alert.reload.snoozed_until
    end
  end

  test "the status filter lists snoozed alerts on their own" do
    awake, asleep = create_alert, create_alert
    asleep.snooze!(1)

    assert_equal [ awake ], Alert.filtered({}).to_a
    assert_equal [ asleep ], Alert.filtered({ status: "snoozed" }).to_a
    assert_equal [ awake, asleep ].sort_by(&:id), Alert.filtered({ status: "all" }).sort_by(&:id)
  end

  test "a snoozed alert is left out of the digest, the notification and the briefing" do
    complete_setup!
    ahmed, omar = create_person("Ahmed", squad: "Students"), create_person("Omar", squad: "Teachers")
    create_compact(ahmed, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    create_compact(omar, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    standup = Standups::Runner.new(date: TODAY, client: FakeLlm.new, notify: false).call
    alert = Alert.sole

    assert_includes Standups::Digest.new(standup).to_markdown, alert.title
    assert_equal [ alert ], StandupNotifier.new(standup).alerts
    assert_equal [ alert ], Briefing.new(user: ahmed).alerts

    alert.snooze!(1)

    assert_not_includes Standups::Digest.new(standup).to_markdown, alert.title
    assert_empty StandupNotifier.new(standup).alerts
    assert_empty Briefing.new(user: ahmed).alerts
  end
end
