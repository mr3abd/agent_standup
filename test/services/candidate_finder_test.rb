require "test_helper"

class CandidateFinderTest < ActiveSupport::TestCase
  setup do
    Setting.current.update!(same_squad_days: 10, cross_squad_days: 15)
    @ahmed = create_person("Ahmed", squad: "Students")
    @omar = create_person("Omar", squad: "Teachers")
    @sara = create_person("Sara", squad: "Students")
  end

  def candidates = Alerts::CandidateFinder.new(date: TODAY).call

  test "people who built the same thing are a candidate" do
    create_compact(@ahmed, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    create_compact(@omar, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload])

    assert_equal 1, candidates.size
    candidate = candidates.first
    assert_equal "cross_squad", candidate.scope
    assert_equal %w[BulkUpload::Importer], candidate.shared_artifacts
    assert_equal %w[bulk-upload], candidate.shared_topics
    assert_equal %w[Ahmed Omar], candidate.compacts.map { |compact| compact.user.name }.sort
  end

  test "same squad is compared over the shorter window, other squads over the longer one" do
    create_compact(@ahmed, artifacts: %w[Permission::Upsert], topics: %w[permissions])
    create_compact(@sara, date: TODAY - 12, artifacts: %w[Permission::Upsert], topics: %w[permissions])
    assert_empty candidates, "a 12-day-old entry in the same squad is outside the 10-day window"

    create_compact(@omar, date: TODAY - 12, artifacts: %w[Permission::Upsert], topics: %w[permissions])
    assert_equal [ "cross_squad" ], candidates.map(&:scope), "a 12-day-old entry in another squad is inside the 15-day window"

    create_compact(@sara, date: TODAY - 9, artifacts: %w[Permission::Upsert], topics: %w[permissions])
    assert_equal %w[cross_squad same_squad], candidates.map(&:scope).sort
  end

  test "nothing older than the cross-squad window is compared" do
    create_compact(@ahmed, artifacts: %w[Permission::Upsert])
    create_compact(@omar, date: TODAY - 16, artifacts: %w[Permission::Upsert])
    assert_empty candidates
  end

  test "a person never overlaps with themselves" do
    create_compact(@ahmed, branch: "a", artifacts: %w[Thing], topics: %w[x y])
    create_compact(@ahmed, branch: "b", artifacts: %w[Thing], topics: %w[x y])
    assert_empty candidates
  end

  test "lockfiles and schema files do not count, and paths only match inside one repository" do
    create_compact(@ahmed, files: %w[db/schema.rb Gemfile.lock config/routes.rb app/models/user.rb])
    create_compact(@omar, files: %w[db/schema.rb Gemfile.lock config/routes.rb])
    assert_empty candidates

    other = create_repository("github.com/acme/other")
    create_compact(@sara, repository: other, files: %w[app/models/user.rb lib/a.rb lib/b.rb])
    create_compact(@omar, branch: "x", repository: other, files: %w[lib/a.rb lib/b.rb])
    assert_equal [ %w[lib/a.rb lib/b.rb] ], candidates.map(&:shared_files)
  end

  test "several entries on the same two branches become one candidate" do
    2.times { |day| create_compact(@ahmed, date: TODAY - day, artifacts: %w[Importer], topics: %w[import]) }
    2.times { |day| create_compact(@omar, date: TODAY - day, artifacts: %w[Importer], topics: %w[import]) }

    assert_equal 1, candidates.size
    assert_equal 4, candidates.first.compacts.size
  end

  test "similar wording alone is enough when there are no embeddings" do
    create_compact(@ahmed, product: "Bulk upload of students from a spreadsheet with a preview step", tech: "Spreadsheet parser and import job for students")
    create_compact(@omar, product: "Bulk upload of teachers from a spreadsheet with a preview step", tech: "Spreadsheet parser and import job for teachers")
    create_compact(@sara, product: "Invoices can be downloaded as PDF", tech: "PDF renderer and download endpoint")

    assert_equal 1, candidates.size
    assert_operator candidates.first.similarity, :>=, Alerts::CandidateFinder::SIMILARITY_THRESHOLD
  end

  test "embeddings find work that is worded differently" do
    a = create_compact(@ahmed, product: "Mass import of pupils", tech: "Importer")
    b = create_compact(@omar, product: "Bulk upload for teachers", tech: "Uploader")
    c = create_compact(@sara, product: "Invoice PDFs", tech: "Renderer")
    a.update_columns(embedding: [ 1, 0, 0 ], embedding_model: "fake")
    b.update_columns(embedding: [ 0.95, 0.1, 0 ], embedding_model: "fake")
    c.update_columns(embedding: [ 0, 0, 1 ], embedding_model: "fake")

    assert_equal [ %w[Ahmed Omar] ], candidates.map { |candidate| candidate.compacts.map { |compact| compact.user.name }.sort }
  end
end
