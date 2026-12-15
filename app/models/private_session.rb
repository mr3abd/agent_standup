# A coding-agent session its owner asked to keep out of the stand-up.
class PrivateSession < ApplicationRecord
  belongs_to :user

  validates :session_id, presence: true, length: { maximum: 255 }, uniqueness: { scope: :user_id }
end
