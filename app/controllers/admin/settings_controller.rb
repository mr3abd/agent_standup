class Admin::SettingsController < Admin::BaseController
  def show
    @reviewed_date = StandupTickJob.reviewed_date(setting)
  end

  def update
    attributes = SettingParams.general(params).merge(SettingParams.llm(params)).merge(SettingParams.sso(params))
    @reviewed_date = StandupTickJob.reviewed_date(setting)
    unless setting.update(attributes)
      return render :show, status: :unprocessable_entity
    end

    if params[:test].present?
      @test_results = ConnectionTest.new(setting).results + sso_test
      flash.now[:notice] = "Settings saved."
      render :show
    else
      redirect_to admin_settings_path, notice: "Settings saved."
    end
  end

  def sso_test
    return [] unless setting.sso_ready?

    Sso::Provider.new(setting, redirect_uri: sso_callback_url).check!
    [ ConnectionTest::Result.new("Single sign-on", true, "#{setting.sso_issuer} answered. Sign in with it in a private window to confirm the client ID and secret.") ]
  rescue Sso::Error => error
    [ ConnectionTest::Result.new("Single sign-on", false, error.message) ]
  end
  private :sso_test

  def run_standup
    date = StandupTickJob.reviewed_date(setting)
    RunStandupJob.perform_later(date.iso8601)
    redirect_to standups_path, notice: "Stand-up for #{date.to_fs(:long)} started. Refresh in a moment to see it."
  end

  def reembed
    Compact.update_all(embedding: nil, embedding_model: nil)
    Compact.since(setting.today - 90).ids.each { |id| EmbedCompactJob.perform_later(id) }
    redirect_to admin_settings_path, notice: "Re-embedding the last 90 days of entries in the background."
  end
end
