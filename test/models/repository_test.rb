require "test_helper"

class RepositoryTest < ActiveSupport::TestCase
  test "ssh, https and credentialed remotes are the same repository" do
    expected = "github.com/acme/app"
    [ "git@github.com:Acme/App.git", "https://github.com/acme/app", "https://user:secret@github.com/acme/app.git/", "ssh://git@github.com/acme/app" ].each do |remote|
      assert_equal expected, Repository.normalize_remote(remote), remote
    end
    assert_equal "git.example.com/team/app", Repository.normalize_remote("ssh://git@git.example.com:2222/team/app.git")
  end

  test "finds a registered repository by any form of its remote" do
    repository = Repository.create!(remote_url: "git@github.com:acme/app.git")
    assert_equal "acme/app", repository.name
    assert_equal repository, Repository.find_by_remote("https://github.com/Acme/App")
    assert_nil Repository.find_by_remote("https://github.com/acme/other")
    assert_nil Repository.find_by_remote("")
  end
end
