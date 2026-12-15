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

  # The stream of work an entry belongs to: the same person on the same branch of the same repository.
  def stream_key = [ user_id, repository_id, branch.presence || session_id ].join(":")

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
