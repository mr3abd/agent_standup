# One agent session on one day, compacted on the dev's machine into a short stand-up entry.
# Raw transcripts never reach the server: only these summaries and the names of what was touched.
class Compact < ApplicationRecord
  KINDS = %w[worked planned].freeze
  STATUSES = %w[in_progress done].freeze
  SIGNAL_KINDS = %w[file artifact topic].freeze
  MAX_SIGNALS_PER_KIND = 200

  belongs_to :user
  belongs_to :agent, optional: true
  belongs_to :squad, optional: true
  belongs_to :repository, optional: true
  has_many :signals, class_name: "CompactSignal", dependent: :delete_all
  has_many :alert_compacts, dependent: :delete_all
  has_many :alerts, through: :alert_compacts

  has_neighbors :embedding

  validates :work_date, :session_id, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validate :has_a_summary

  before_validation { self.squad_id ||= user&.squad_id }
  after_commit :enqueue_embedding, if: -> { saved_change_to_product_summary? || saved_change_to_tech_summary? }, on: %i[create update]

  scope :recent_first, -> { order(work_date: :desc, updated_at: :desc) }
  scope :since, ->(date) { where(work_date: date..) }
  scope :on, ->(date) { where(work_date: date) }

  # Where an entry came from. Pull requests and announced plans carry it in their session id.
  SOURCES = { "pull_request" => "Pull requests", "agent" => "Coding agents", "plan" => "Announced plans" }.freeze

  scope :from_source, ->(source) {
    case source.to_s
    when "pull_request" then where("session_id LIKE 'pr:%'")
    when "plan" then where("session_id LIKE 'plan:%'")
    when "agent" then where("session_id NOT LIKE 'pr:%' AND session_id NOT LIKE 'plan:%'")
    else all
    end
  }

  def source
    return "pull_request" if session_id.to_s.start_with?("pr:")
    session_id.to_s.start_with?("plan:") ? "plan" : "agent"
  end

  def pull_request? = source == "pull_request"
  def pull_request_number = pull_request? ? session_id.split(":").last : nil

  # The stream of work an entry belongs to: the same person on the same branch of the same repository.
  # An agent entry linked to a pull request takes the pull request's branch (see Compacts::LinkPullRequest).
  def stream_key = [ user_id, repository_id, stream_branch.presence || branch.presence || session_id ].join(":")

  # The same pull request, however its address was written down.
  def self.normalize_pr_url(url)
    url.to_s.strip.downcase.sub(%r{\Ahttps?://}, "").sub(/[?#].*\z/, "").sub(%r{/+\z}, "").presence
  end

  # For display: entries of one line of work that has a pull request become one item, with the
  # pull request on top. Everything else stays one item per entry, in the order given.
  Group = Struct.new(:headline, :others)

  def self.grouped(compacts)
    by_stream = compacts.group_by(&:stream_key)
    seen = Set.new
    compacts.filter_map do |compact|
      next unless seen.add?(compact.id)
      headline = by_stream[compact.stream_key].find(&:pull_request?)
      next Group.new(compact, []) unless headline
      others = by_stream[compact.stream_key] - [ headline ]
      seen.merge(others.map(&:id)) << headline.id
      Group.new(headline, others)
    end
  end

  def summary_text = [ product_summary, tech_summary ].compact_blank.join("\n")

  def text_for_embedding
    [ summary_text, values_for("topic").join(", "), values_for("artifact").join(", ") ].compact_blank.join("\n")
  end

  def values_for(kind) = signals.select { |signal| signal.kind == kind }.map(&:value)
  def files = values_for("file")
  def artifacts = values_for("artifact")
  def topics = values_for("topic")

  # Replaces the files, artifacts and topics of this entry.
  def replace_signals(files: [], artifacts: [], topics: [])
    rows = { "file" => files, "artifact" => artifacts, "topic" => topics }.flat_map do |kind, values|
      Array(values).filter_map { |value| CompactSignal.normalize(kind, value) }.uniq.first(MAX_SIGNALS_PER_KIND)
        .map { |value| { compact_id: id, kind: kind, value: value } }
    end
    transaction do
      signals.delete_all
      CompactSignal.insert_all(rows) if rows.any?
    end
    signals.reset
  end

  def as_brief
    {
      id: id, who: user.name, squad: squad&.name, repository: repository&.name, branch: branch,
      date: work_date.iso8601, kind: kind, status: status,
      product_summary: product_summary, tech_summary: tech_summary,
      artifacts: artifacts, files: files.first(30), topics: topics, pr_url: pr_url
    }.compact_blank
  end

  private
    def has_a_summary
      errors.add(:base, "needs a product or tech summary") if product_summary.blank? && tech_summary.blank?
    end

    def enqueue_embedding = EmbedCompactJob.perform_later(id)
end
