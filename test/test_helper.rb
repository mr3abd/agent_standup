ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "test_helpers/session_test_helper"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    TODAY = Date.new(2026, 3, 10)

    def complete_setup!(**attributes)
      Setting.current.update!({ setup_completed_at: Time.current }.merge(attributes))
    end

    def create_person(name, squad: nil, role: "member")
      squad = Squad.find_or_create_by!(name: squad) if squad.is_a?(String)
      User.create!(name: name, email_address: "#{name.parameterize}@example.com", password: "password123", role: role, squad: squad, invitation_accepted_at: Time.current)
    end

    def create_repository(remote = "github.com/acme/app")
      Repository.find_or_create_by!(remote_url: remote)
    end

    def create_compact(user, date: TODAY, branch: "feature/#{user.name.parameterize}", repository: create_repository, files: [], artifacts: [], topics: [],
                       product: "Work by #{user.name}", tech: "Details of #{branch}")
      compact = Compact.create!(user: user, repository: repository, work_date: date, session_id: SecureRandom.hex(6), branch: branch,
                                product_summary: product, tech_summary: tech)
      compact.replace_signals(files: files, artifacts: artifacts, topics: topics)
      compact
    end

    # Stands in for Llm::Client: no network, scripted answers.
    class FakeLlm
      attr_reader :questions

      def initialize(answer: nil, error: nil, embeddings: false)
        @answer, @error, @embeddings, @questions = answer, error, embeddings, []
      end

      def chat_configured? = !@answer.nil? || !@error.nil?
      def embeddings_configured? = @embeddings
      def embedding_model = "fake-embedding"

      def chat_json(system:, user:)
        @questions << user
        raise Llm::Error, @error if @error
        @answer
      end
    end
  end
end
