require "test_helper"

class LlmClientTest < ActiveSupport::TestCase
  # Captures what would be sent to the provider instead of calling it.
  class Recorder
    attr_reader :params

    def chat(params)
      @params = params
      Struct.new(:chat_completion).new('Sure: {"overlap": false}')
    end
  end

  def client_for(**attributes)
    Setting.current.update!(attributes)
    Llm::Client.new(Setting.current)
  end

  test "DeepSeek uses the OpenAI-compatible client against the DeepSeek address" do
    client = client_for(llm_provider: "deepseek", llm_api_key: "sk-deepseek")
    llm = client.send(:chat_llm)

    assert_instance_of Langchain::LLM::OpenAI, llm
    assert_equal "https://api.deepseek.com/", llm.client.uri_base
    assert_equal "sk-deepseek", llm.client.access_token
    assert_equal "deepseek-chat", Setting.current.resolved_llm_model
    assert client.chat_configured?
    assert_not client.embeddings_configured?, "DeepSeek has no embedding model"
  end

  test "DeepSeek gets an OpenAI-style request with the chosen model" do
    client = client_for(llm_provider: "deepseek", llm_api_key: "sk-deepseek", llm_model: "deepseek-reasoner")
    recorder = Recorder.new
    client.instance_variable_set(:@chat_llm, recorder)

    assert_equal({ "overlap" => false }, client.chat_json(system: "Judge.", user: "Entries"))
    assert_equal "deepseek-reasoner", recorder.params[:model]
    assert_equal %w[system user], recorder.params[:messages].map { |message| message[:role] }
  end

  test "a DeepSeek key is required" do
    assert_not client_for(llm_provider: "deepseek", llm_api_key: nil).chat_configured?
  end
end
