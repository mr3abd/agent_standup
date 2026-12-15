# Only work in registered repositories is ever accepted, so personal projects stay private.
class Repository < ApplicationRecord
  has_many :compacts, dependent: :nullify

  before_validation { self.remote_url = self.class.normalize_remote(remote_url) }
  before_validation { self.name = remote_url.to_s.split("/").last(2).join("/") if name.blank? }

  validates :name, presence: true
  validates :remote_url, presence: true, uniqueness: true

  scope :ordered, -> { order(Arel.sql("lower(name)")) }

  # "git@github.com:Acme/App.git" and "https://github.com/acme/app" both become "github.com/acme/app".
  def self.normalize_remote(url)
    value = url.to_s.strip.downcase
    return "" if value.empty?
    value = value.sub(%r{\A[a-z+]+://}, "").sub(/\A[^@\/]+@/, "")
    value = value.sub(/\A([^\/:]+):(\d+\/)?/, '\1/')
    value.sub(%r{/+\z}, "").sub(/\.git\z/, "")
  end

  def self.find_by_remote(url)
    normalized = normalize_remote(url)
    normalized.present? ? find_by(remote_url: normalized) : nil
  end
end
