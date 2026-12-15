# A file path, a class/endpoint/table name, or a topic tag attached to a compact.
# Indexed so the nightly stand-up can find shared ones with a plain join.
class CompactSignal < ApplicationRecord
  belongs_to :compact

  def self.normalize(kind, value)
    text = value.to_s.strip
    return if text.empty? || text.length > 255
    case kind
    when "file" then text.sub(%r{\A\./}, "")
    when "topic" then text.downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "").presence
    else text
    end
  end
end
