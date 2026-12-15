# Cheap first pass of the stand-up: finds pairs of work streams (different people) that might overlap,
# using shared files, shared classes/endpoints/tables, shared topics and embedding similarity.
# The judge then decides which candidates are real.
module Alerts
  class CandidateFinder
    Candidate = Struct.new(:side_a, :side_b, :score, :shared_files, :shared_artifacts, :shared_topics, :similarity, keyword_init: true) do
      def compacts = side_a + side_b
      def scope = same_squad? ? "same_squad" : "cross_squad"
      def fingerprint = Alert.fingerprint_for(side_a.first.stream_key, side_b.first.stream_key)

      def same_squad?
        a, b = side_a.first.squad_id, side_b.first.squad_id
        a.present? && a == b
      end
    end

    # Entries from the reviewed day and the days around it are "fresh": they are what gets compared against the window.
    FRESH_DAYS = 1
    SIMILARITY_THRESHOLD = 0.55
    TRIGRAM_THRESHOLD = 0.25
    # Trigram similarity is unreliable on one-line summaries, where a few shared words dominate.
    TRIGRAM_MIN_LENGTH = 80
    MIN_SCORE = 4.0
    MAX_CANDIDATES = 40
    NEIGHBORS = 8
    # Files nearly every branch touches; sharing them says nothing about the work.
    NOISY_FILES = %w[db/schema.rb db/structure.sql Gemfile Gemfile.lock package.json package-lock.json yarn.lock pnpm-lock.yaml
      go.mod go.sum Cargo.lock composer.lock poetry.lock config/routes.rb README.md CHANGELOG.md].to_set.freeze

    def initialize(date:, setting: Setting.current)
      @date = date
      @setting = setting
    end

    def call
      return [] if fresh.empty?

      pairs = Hash.new { |hash, key| hash[key] = { files: Set.new, artifacts: Set.new, topics: Set.new, similarity: 0.0 } }
      collect_shared_signals(pairs)
      collect_similarity(pairs)

      group_by_stream(pairs).select { |candidate| candidate.score >= MIN_SCORE }
        .sort_by { |candidate| -candidate.score }.first(MAX_CANDIDATES)
    end

    private
      def fresh
        @fresh ||= Compact.where(work_date: (@date - FRESH_DAYS)..(@date + FRESH_DAYS)).pluck(:id)
      end

      def window_start = @date - [ @setting.same_squad_days, @setting.cross_squad_days ].max

      def pool = Compact.where(work_date: window_start..(@date + FRESH_DAYS))

      def compacts
        @compacts ||= pool.includes(:user, :squad, :repository, :signals).index_by(&:id)
      end

      # Same squad is compared over a shorter window than different squads.
      def comparable?(a, b)
        return false if a.nil? || b.nil? || a.user_id == b.user_id

        same_squad = a.squad_id.present? && a.squad_id == b.squad_id
        days = same_squad ? @setting.same_squad_days : @setting.cross_squad_days
        [ a.work_date, b.work_date ].min >= @date - days
      end

      def key(a, b) = [ a.id, b.id ].minmax

      def collect_shared_signals(pairs)
        rows = CompactSignal.connection.select_rows(CompactSignal.sanitize_sql([ <<~SQL, fresh, window_start ]))
          SELECT mine.compact_id, theirs.compact_id, mine.kind, mine.value
          FROM compact_signals mine
          JOIN compact_signals theirs ON theirs.kind = mine.kind AND theirs.value = mine.value AND theirs.compact_id <> mine.compact_id
          JOIN compacts other ON other.id = theirs.compact_id
          WHERE mine.compact_id IN (?) AND other.work_date >= ?
        SQL
        rows.each do |a_id, b_id, kind, value|
          a, b = compacts[a_id], compacts[b_id]
          next unless comparable?(a, b)
          # A path only means the same file inside the same repository.
          next if kind == "file" && (a.repository_id.nil? || a.repository_id != b.repository_id || NOISY_FILES.include?(value))

          pairs[key(a, b)][:"#{kind}s"] << value
        end
      end

      def collect_similarity(pairs)
        compacts.values_at(*fresh).compact.each do |a|
          neighbors = a.embedding.present? ? embedding_neighbors(a) : trigram_neighbors(a)
          neighbors.each do |b_id, similarity|
            b = compacts[b_id]
            next unless comparable?(a, b)
            entry = pairs[key(a, b)]
            entry[:similarity] = [ entry[:similarity], similarity ].max
          end
        end
      end

      def embedding_neighbors(a)
        pool.where(embedding_model: a.embedding_model).where.not(user_id: a.user_id)
          .nearest_neighbors(:embedding, a.embedding, distance: "cosine").first(NEIGHBORS)
          .map { |b| [ b.id, 1 - b.neighbor_distance ] }
          .select { |_, similarity| similarity >= SIMILARITY_THRESHOLD }
      end

      # Without embeddings, fall back to trigram similarity of the summaries, rescaled to sit near the embedding range.
      def trigram_neighbors(a)
        text = "(compacts.product_summary || ' ' || compacts.tech_summary)"
        return [] if a.summary_text.length < TRIGRAM_MIN_LENGTH

        quoted = Compact.connection.quote(a.summary_text)
        pool.where.not(user_id: a.user_id).where("length(#{text}) >= #{TRIGRAM_MIN_LENGTH}")
          .where("similarity(#{text}, #{quoted}) >= #{TRIGRAM_THRESHOLD}")
          .order(Arel.sql("similarity(#{text}, #{quoted}) DESC")).limit(NEIGHBORS)
          .pluck(:id, Arel.sql("similarity(#{text}, #{quoted})"))
          .map { |id, similarity| [ id, [ similarity + 0.3, 0.95 ].min ] }
      end

      def score(entry)
        [ entry[:files].size * 3.0, 9.0 ].min +
          [ entry[:artifacts].size * 4.0, 12.0 ].min +
          [ entry[:topics].size * 2.0, 6.0 ].min +
          (entry[:similarity] >= SIMILARITY_THRESHOLD ? entry[:similarity] * 10.0 : 0.0)
      end

      # Many entries of the same two streams become one candidate.
      def group_by_stream(pairs)
        grouped = pairs.group_by do |(a_id, b_id), _|
          [ compacts[a_id].stream_key, compacts[b_id].stream_key ].sort
        end
        grouped.map do |(stream_a, _stream_b), members|
          merged = { files: Set.new, artifacts: Set.new, topics: Set.new, similarity: 0.0 }
          sides = { a: Set.new, b: Set.new }
          members.each do |(a_id, b_id), entry|
            %i[files artifacts topics].each { |name| merged[name].merge(entry[name]) }
            merged[:similarity] = [ merged[:similarity], entry[:similarity] ].max
            [ a_id, b_id ].each { |id| sides[compacts[id].stream_key == stream_a ? :a : :b] << id }
          end
          Candidate.new(
            side_a: latest(sides[:a]), side_b: latest(sides[:b]), score: score(merged).round(2),
            shared_files: merged[:files].to_a.sort, shared_artifacts: merged[:artifacts].to_a.sort,
            shared_topics: merged[:topics].to_a.sort, similarity: merged[:similarity].round(3)
          )
        end
      end

      def latest(ids) = compacts.values_at(*ids).sort_by(&:work_date).last(4)
  end
end
