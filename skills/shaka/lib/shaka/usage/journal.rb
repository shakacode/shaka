# frozen_string_literal: true

require_relative '../github'
require_relative '../publication/usage_details'
require_relative '../public_comments/bounded_list'
require_relative 'journal_codec'
require_relative 'journal_records'
require_relative 'journal_summary'
require_relative 'publisher_attribution'

module Shaka
  # Reads the publishing host's last observed settings, separate from the contributor's settings.
  module UsageJournalWriter
    module_function

    def identity
      observed = PublisherAttribution.prepare({})['identity']
      return native_identity unless observed

      PublicationText.identity(observed.merge('provider' => native_provider))
    rescue StandardError
      PublicationText.identity({})
    end

    def native_provider
      native_settings.first
    rescue StandardError
      nil
    end

    def native_identity
      provider, model, routed, effort = native_settings
      PublicationText.identity('agent' => Usage::READERS.fetch(Usage.detected_host)::HOST, 'provider' => provider,
                               'model' => routed == 'UNKNOWN' ? model : routed || model, 'effort' => effort)
    end

    def native_settings
      require_relative 'usage'
      reader = Usage::READERS.fetch(Usage.detected_host)
      options = reader == AntigravityUsage ? { subagents: false } : {}
      files = reader == ClaudeUsage ? reader.discover.take(1) : reader.discover
      reader.new(files, [], all_turns: false, **options).responses.values.last.to_h.fetch('configuration', [])
    end
  end

  # Collapses published usage-journal comments so they stay readable by REST without cluttering the PR.
  module UsageJournalMinimize
    MUTATION = <<~GRAPHQL
      mutation($id: ID!) {
        minimizeComment(input: {subjectId: $id, classifier: RESOLVED}) {
          minimizedComment { isMinimized minimizedReason }
        }
      }
    GRAPHQL

    module_function

    def call(github, comment)
      node_id = comment['node_id']
      return unavailable('Comment response has no node_id.') unless node_id.is_a?(String) && !node_id.empty?

      minimized = github.graphql(MUTATION, id: node_id).dig('minimizeComment', 'minimizedComment')
      return { 'minimized' => true } if minimized.is_a?(Hash) && minimized['isMinimized'] == true

      unavailable('GitHub did not confirm minimization.')
    rescue Error => e
      unavailable(e.message)
    end

    def unavailable(reason) = { 'minimized' => false, 'minimize_error' => reason }
  end

  # Splits large usage snapshots into comment-sized groups using binary search.
  module UsageJournalChunks
    module_function

    def split(records, max_body, measure, &)
      remaining = records
      grouped = []
      until remaining.empty?
        size = fitting_prefix(remaining, max_body, measure, &)
        grouped << remaining.first(size)
        remaining = remaining.drop(size)
      end
      grouped
    end

    def fitting_prefix(records, max_body, measure)
      yield records.first
      low = 1
      high = records.size
      while low < high
        mid = (low + high + 1) / 2
        measure.call(records.first(mid)) <= max_body ? low = mid : high = mid - 1
      end
      low
    end
  end

  # Check conflicts across all responses, but save ordinary handoff evidence independently
  # of the Council label. Collection still folds both snapshots into one charge.
  module UsageJournalSnapshots
    module_function

    # Older readers must skip Council-only records when checking ordinary handoff coverage.
    COUNCIL_MARK = '<!-- shaka:usage-journal:council:v2 -->'

    def council?(row) = UsageColumnCheck.council?(row['columns'].first)

    def summary(records, council_checked: false)
      # The table groups Council rows after checking each response against earlier PR estimates.
      council, ordinary = records.partition { |row| council?(row) }
      usage = { 'note' => 'Durable PR snapshots; each native response is counted once. Native usage remains PARTIAL.',
                'records' => UsageJournalSummary.compact(ordinary) + council }
      # A first publication can stop after saving charges but before describing missing delegates.
      usage['council_partial'] = true if council.any? && !council_checked
      usage
    end

    def marker(records) = council?(records.first) ? COUNCIL_MARK : UsageJournal::MARK

    def snapshot?(body)
      body.start_with?("#{UsageJournal::MARK}\n", "#{UsageJournal::V1_MARK}\n", "#{COUNCIL_MARK}\n")
    end

    def unpublished(stored, incoming)
      previous = stored.group_by { |row| council?(row) }
      groups = incoming.group_by { |row| council?(row) }
      UsageJournalRecords.combine(stored + incoming) if (previous.keys | groups.keys).size > 1
      groups.flat_map { |kind, rows| changes(previous.fetch(kind, []), rows) }
    end

    # An empty complete read found no responses and cannot satisfy handoff; keep incomplete unreadable gaps.
    def empty_placeholder?(record) = record['responses'].empty? && record['complete'] == true

    def changes(stored, incoming)
      previous = UsageJournalRecords.combine(stored)
      UsageJournalRecords.combine(previous + incoming).reject { |record| previous.include?(record) }
    end
  end

  # Appends immutable snapshots. Concurrent publishers never replace a shared PR body.
  class UsageJournal
    V1_MARK = '<!-- shaka:usage-journal:v1 -->'
    MARK = '<!-- shaka:usage-journal:v2 -->'
    EVENTS = %w[commit comment testing review handoff checkpoint finish].freeze
    MAX_BODY = 60_000

    def initialize(github, identity: nil)
      @github = github
      @writers = {}
      @supplied_identity = identity
    end

    def publish(records, event:)
      raise Error, "Usage event must be one of #{EVENTS.join(', ')}." unless EVENTS.include?(event)

      fresh = unpublished(records)
      return [] if fresh.empty?

      # Preflight every chunk. Retries append only records absent from confirmed earlier writes.
      bodies = chunks(fresh).map { |chunk| body(chunk, event) }
      bodies.each { |text| @github.verify_rendering(text) }
      bodies.map { |text| append(text) }
    end

    def append(text)
      created = @github.api(comment_path, method: 'POST', fields: { body: text })
      raise Error, 'Stored usage snapshot differs; inspect the PR before retrying.' unless created['body'] == text
      raise Error, 'This account lacks write access, so collection will ignore its usage comments.' unless
        writer?(created)

      created.slice('id', 'html_url').merge(UsageJournalMinimize.call(@github, created))
    end

    def response_records = UsageJournalRecords.combine(stored_records)

    def collect = UsageJournalSnapshots.summary(response_records)

    # Whether a trusted snapshot measured a response for this commit, so handoff can tell if the head's usage is
    # on the PR. Earlier v1 placeholders and incomplete unreadable records prove no usage was saved. Combining first
    # raises on the conflicts `collect` refuses, so a journal no successor can read never passes.
    def covers?(commit)
      snapshots = stored_records
      UsageJournalRecords.combine(snapshots)
      # A later Council label cannot revoke the original contributor's handoff.
      snapshots.any? do |record|
        next if UsageJournalSnapshots.council?(record)

        record['responses'].any? && record['commits'].any? { |named| named.casecmp?(commit) }
      end
    end

    private

    def unpublished(records)
      combined = UsageJournalRecords.combine(records)
      raise Error, 'Usage journal requires nonempty records.' if combined.empty?

      publishable = combined.reject { |record| UsageJournalSnapshots.empty_placeholder?(record) }
      return [] if publishable.empty?

      normalized = publishable.map { |record| UsageJournalCodec.canonical(record) }
      UsageJournalSnapshots.unpublished(stored_records, normalized)
    end

    def stored_records
      comments.flat_map do |comment|
        # GitHub's web editor stores CRLF line endings.
        body = comment['body'].to_s.gsub("\r\n", "\n")
        next [] unless UsageJournalSnapshots.snapshot?(body) && writer?(comment)

        parsed(comment, body)
      end
    end

    # One unreadable comment stops every read, so name it: its owner has to repair or delete it.
    def parsed(comment, body)
      body.start_with?("#{V1_MARK}\n") ? UsageJournalRecords.parse(body) : UsageJournalCodec.decode(body)
    rescue Error => e
      raise Error, "#{e.message} Comment: #{comment['html_url'] || comment['id']}."
    end

    def comment_path = "repos/#{@github.repository}/issues/#{@github.number}/comments"

    def comments = PublicComments::BoundedList.new(@github, max_pages: 100, label: 'Usage journal').call(comment_path)

    # Comment authors need current write access. A marker from an outside commenter is not evidence.
    def writer?(comment)
      login = comment.dig('user', 'login')
      return false unless login.is_a?(String) && login.match?(/\A[A-Za-z0-9][A-Za-z0-9_-]{0,38}(?:\[bot\])?\z/)

      @writers.fetch(login) { @writers[login] = write_permission?(login) }
    end

    # An account GitHub cannot resolve holds no verified access; any other failure stops the read,
    # because dropping a real writer's comments would undercount silently.
    def write_permission?(login)
      result = @github.api("repos/#{@github.repository}/collaborators/#{login}/permission")
      result.dig('user', 'login').to_s.casecmp?(login) && %w[admin maintain write].include?(result['permission'])
    rescue Error => e
      raise unless e.http_status == 404

      false
    end

    def chunks(records)
      raise Error, 'Usage journal requires nonempty records.' unless records.is_a?(Array) && !records.empty?
      return [records] if fits?(records)

      measure = ->(slice) { measured_length(slice) }
      UsageJournalChunks.split(records, MAX_BODY, measure) { |one| body([one], 'checkpoint') }
    end

    def fits?(records) = measured_length(records) <= MAX_BODY

    # Oversized uncompressed payloads cannot pack into one comment; report them above MAX_BODY so chunking splits them.
    def measured_length(records)
      body_length(records)
    rescue UsageJournalPayload::OversizedError
      MAX_BODY + 1
    end

    def body_length(records) = text(records, 'checkpoint').length

    # Read only when writing: a receiving host collects without the earlier machine's transcripts.
    def identity = @identity ||= @supplied_identity || UsageJournalWriter.identity

    def text(records, event)
      "#{UsageJournalSnapshots.marker(records)}\n#{identity}\n\nUsage snapshot: #{event}.\n\n#{snapshot(records)}"
    end

    def body(records, event)
      text = text(records, event)
      raise Error, 'Usage record exceeds the comment limit; narrow the selected source.' if text.length > MAX_BODY

      text
    end

    def snapshot(records) = [render(records), UsageJournalCodec.encode(records)].join("\n\n")

    def render(records)
      detail = UsageDetails.new('note' => '', 'records' => records).detail(include_records: false)
      "<details>\n<summary>#{detail['summary']}</summary>\n\n#{detail['body']}\n\n</details>"
    end
  end
end
