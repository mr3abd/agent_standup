# Something the stand-up thinks two people (or two squads) should talk about before their PRs meet.
class Alert < ApplicationRecord
  KINDS = {
    "duplicate" => "Duplicate work",
    "conflict" => "Conflicting changes",
    "dependency" => "Dependency",
    "reusable" => "Reusable work"
  }.freeze
  SEVERITIES = %w[high medium low].freeze
  SCOPES = { "same_squad" => "Same squad", "cross_squad" => "Across squads" }.freeze
  STATUSES = %w[open acknowledged resolved dismissed].freeze
  ACTIVE_STATUSES = %w[open acknowledged].freeze

  belongs_to :standup, optional: true
  belongs_to :owner, class_name: "User", optional: true
  has_many :alert_compacts, dependent: :delete_all
  has_many :compacts, through: :alert_compacts

  validates :title, :fingerprint, presence: true
  validates :kind, inclusion: { in: KINDS.keys }
  validates :severity, inclusion: { in: SEVERITIES }
  validates :scope, inclusion: { in: SCOPES.keys }
  validates :status, inclusion: { in: STATUSES }

  scope :active, -> { where(status: ACTIVE_STATUSES) }
  scope :by_priority, -> {
    order(Arel.sql("CASE alerts.severity WHEN 'high' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END"), last_seen_at: :desc, id: :desc)
  }
  scope :for_squad, ->(squad_id) { where(id: AlertCompact.joins(:compact).where(compacts: { squad_id: squad_id }).select(:alert_id)) }
  scope :for_user, ->(user_id) { where(id: AlertCompact.joins(:compact).where(compacts: { user_id: user_id }).select(:alert_id)) }

  # Filters shared by the alerts page and, later, by notification rules.
  def self.filtered(params)
    scope = all
    scope = scope.where(kind: params[:kind]) if params[:kind].present?
    scope = scope.where(severity: params[:severity]) if params[:severity].present?
    scope = scope.where(scope: params[:scope]) if params[:scope].present?
    scope = scope.for_squad(params[:squad_id]) if params[:squad_id].present?
    case params[:status]
    when "all" then scope
    when *STATUSES then scope.where(status: params[:status])
    else scope.active
    end
  end

  # Identifies the pair of work streams, so the same overlap is not raised again every night.
  def self.fingerprint_for(stream_a, stream_b)
    OpenSSL::Digest::SHA256.hexdigest([ stream_a, stream_b ].sort.join("|"))
  end

  def active? = ACTIVE_STATUSES.include?(status)
  def kind_label = KINDS.fetch(kind, kind)
  def scope_label = SCOPES.fetch(scope, scope)
  def people = compacts.map(&:user).uniq
  def squads = compacts.filter_map(&:squad).uniq

  def as_brief
    {
      id: id, kind: kind, severity: severity, scope: scope, status: status, title: title,
      explanation: explanation, recommendation: recommendation,
      people: people.map(&:name), squads: squads.map(&:name)
    }.compact_blank
  end
end
