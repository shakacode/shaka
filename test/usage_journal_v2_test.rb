# frozen_string_literal: true

require_relative 'usage_journal_test'

class UsageJournalCompactTest < Minitest::Test
  include UsageJournalFixture

  def test_four_hundred_varied_responses_pack_into_one_minimized_comment
    github = UsageJournalTest::GitHub.new
    journal = reader(github)
    published = journal.publish(varied_responses(400), event: 'handoff')

    assert_packed(github, published)
    assert_equal 400, journal.collect.fetch('records').first.fetch('responses').size
  end

  def test_empty_complete_placeholders_are_skipped_without_posting
    github = UsageJournalTest::GitHub.new
    empty = record('r1').merge('responses' => [], 'complete' => true)

    assert_empty reader(github).publish([empty], event: 'handoff')
    assert_empty github.writes
    reader(github).publish([empty, record('r1')], event: 'handoff')
    assert_equal [1, ['r1']], [github.writes.size, collected_responses(github)]
  end

  def test_incomplete_unreadable_records_are_still_published
    github = UsageJournalTest::GitHub.new
    unreadable = record('r1').merge('responses' => [], 'complete' => false)

    published = reader(github).publish([unreadable], event: 'commit')
    assert_equal 1, published.size
    assert_equal([false], reader(github).collect['records'].map { |entry| entry['complete'] })
  end

  def test_empty_record_list_still_fails
    assert_raises(Shaka::Error) { reader(UsageJournalTest::GitHub.new).publish([], event: 'commit') }
  end

  def test_distinct_from_and_to_timestamps_survive_round_trip
    github = UsageJournalTest::GitHub.new
    spanned = record('r1').merge('from' => '2026-11-27T01:00:00Z', 'to' => '2026-11-27T01:05:00Z')
    reader(github).publish([spanned], event: 'commit')
    collected = reader(github).collect['records'].first

    assert_equal %w[2026-11-27T01:00:00.000000Z 2026-11-27T01:05:00.000000Z], collected.values_at('from', 'to')
  end

  def test_whole_selection_over_inflate_limit_splits_into_valid_chunks
    github = UsageJournalTest::GitHub.new
    big_note = 'n' * 50_000
    records = Array.new(90) { |index| record("b#{index}").merge('note' => big_note) }

    published = reader(github).publish(records, event: 'handoff')
    assert_operator published.size, :>=, 2
    assert_equal 90, collected_responses(github).size
  end

  private

  def assert_packed(github, published)
    assert_equal [1, ['IC_1']], [github.writes.size, github.minimized]
    assert_equal([true], published.map { |entry| entry['minimized'] })
    assert_operator github.writes.first[1][:body].length, :<, 20_000
  end

  def collected_responses(github) = reader(github).collect['records'].flat_map { |entry| entry['responses'] }

  def varied_responses(count) = Array.new(count) { |index| varied_record(index) }

  def varied_record(index)
    entry = record(format('%012x', index * 99_991))
    stamp = varied_stamp(index)
    column = entry['columns'][0].merge('usd' => format('$%.6f', 0.15 + (index * 0.0001)),
                                       'cached_input' => (50_000 + (index * 1700)).to_s)
    entry.merge('from' => stamp, 'to' => stamp, 'columns' => [column])
  end

  def varied_stamp(index)
    format('2026-11-27T01:%<min>02d:%<sec>02d.%<ms>03dZ', min: index / 60, sec: index % 60, ms: (index * 137) % 1000)
  end
end

class UsageJournalMinimizeTest < Minitest::Test
  include UsageJournalFixture

  def test_minimization_error_leaves_published_snapshot_intact
    github = UsageJournalTest::GitHub.new
    github.minimize_error = 'GraphQL unavailable.'

    published = reader(github).publish([record('r1')], event: 'handoff').first
    assert_unminimized(published, 'GraphQL unavailable.')
    assert_equal [1, ['r1']], [github.writes.size, reader(github).collect['records'][0]['responses']]
  end

  def test_missing_node_id_reports_unminimized_without_failing_publish
    github = UsageJournalTest::GitHub.new
    def github.api(path, method: 'GET', fields: {})
      super.tap { |result| result.delete('node_id') if method == 'POST' }
    end

    assert_unminimized(reader(github).publish([record('r1')], event: 'handoff').first, 'node_id')
  end

  def test_unconfirmed_minimization_reports_unavailable
    github = UsageJournalTest::GitHub.new
    def github.graphql(*) = { 'minimizeComment' => { 'minimizedComment' => { 'isMinimized' => false } } }

    assert_unminimized(reader(github).publish([record('r1')], event: 'handoff').first, 'confirm minimization')
  end

  private

  def assert_unminimized(entry, fragment)
    refute entry['minimized']
    assert_includes entry['minimize_error'], fragment
  end
end

class UsageJournalCompatibilityTest < Minitest::Test
  include UsageJournalFixture

  def test_v1_comments_remain_readable_and_interoperate_with_v2
    github, seed = github_with_v1([record('r1').merge('covers_task' => true), record('r2')])
    journal = reader(github)

    assert_empty journal.publish(seed, event: 'handoff')
    journal.publish([record('r3')], event: 'handoff')
    assert_equal [2, %w[r1 r2 r3], true],
                 [github.comments.size, collected_responses(github), journal.covers?('a' * 40)]
  end

  def test_conflict_between_stored_v1_and_v2_comments_raises_with_response_id
    github, = github_with_v1([record('r1')])
    v2_body = reader(github).send(:body, [conflicting_record('r1')], 'handoff')
    github.comments << { 'id' => 2, 'html_url' => 'https://example.test/v2',
                         'user' => { 'login' => 'writer' }, 'body' => v2_body }

    error = assert_raises(Shaka::Error) { reader(github).collect }
    assert_includes error.message, 'r1'
  end

  def test_malformed_v1_comment_is_still_named
    github = UsageJournalTest::GitHub.new
    github.comments << { 'id' => 9, 'html_url' => 'https://example.test/v1-bad', 'user' => { 'login' => 'writer' },
                         'body' => "#{Shaka::UsageJournal::V1_MARK}\nnot a v1 record" }

    error = assert_raises(Shaka::Error) { reader(github).collect }
    assert_includes error.message, 'https://example.test/v1-bad'
  end

  private

  def github_with_v1(records)
    github = UsageJournalTest::GitHub.new
    github.comments << v1_comment(records)
    [github, records]
  end

  def conflicting_record(response)
    entry = record(response)
    entry.merge('columns' => [entry['columns'][0].merge('input' => '999')])
  end

  def collected_responses(github) = reader(github).collect['records'].flat_map { |entry| entry['responses'] }

  def v1_comment(records)
    detail = Shaka::UsageDetails.new('note' => '', 'records' => records).detail
    body = "#{Shaka::UsageJournal::V1_MARK}\nid\n\nUsage snapshot: handoff.\n\n" \
           "<details>\n<summary>#{detail['summary']}</summary>\n\n#{detail['body']}\n\n</details>"
    whole = Shaka::UsageJournalWholeTask.line(records)
    body = "#{body}\n\n#{whole}" if whole
    { 'id' => 1, 'html_url' => 'https://example.test/v1', 'user' => { 'login' => 'writer' }, 'body' => body }
  end
end

class UsageJournalPayloadSafetyTest < Minitest::Test
  include UsageJournalFixture

  def test_decompression_bomb_is_rejected
    bomb = [Zlib::Deflate.deflate('a' * (Shaka::UsageJournalPayload::MAX_INFLATED + 1024))].pack('m0')
    body = "#{Shaka::UsageJournal::MARK}\nid\n\n#{Shaka::UsageJournalPayload::PREFIX}#{bomb} -->"

    error = assert_raises(Shaka::Error) { Shaka::UsageJournalCodec.decode(body) }
    assert_includes error.message, 'exceeds size limit'
  end

  def test_invalid_base64_padding_bits_raise_shaka_error_naming_the_comment
    github = UsageJournalTest::GitHub.new
    body = "#{Shaka::UsageJournal::MARK}\nid\n\n#{Shaka::UsageJournalPayload::PREFIX}Zh== -->"
    github.comments << { 'id' => 11, 'html_url' => 'https://example.test/c11',
                         'user' => { 'login' => 'writer' }, 'body' => body }

    error = assert_raises(Shaka::Error) { reader(github).collect }
    assert_includes error.message, 'https://example.test/c11'
  end

  def test_trailing_compressed_bytes_and_duplicate_markers_are_rejected
    valid = Shaka::UsageJournalCodec.encode([record('r1')])
    raw = valid[Shaka::UsageJournalPayload::LINE, 1].unpack1('m0')
    trailing = "#{Shaka::UsageJournalPayload::PREFIX}#{["#{raw}junk"].pack('m0')} -->"

    assert_raises(Shaka::Error) { Shaka::UsageJournalCodec.decode(trailing) }
    assert_raises(Shaka::Error) { Shaka::UsageJournalCodec.decode("#{valid}\n#{valid}") }
  end

  def test_corrupt_base64_and_invalid_schema_variants_are_rejected
    bad_bodies = [
      "#{Shaka::UsageJournalPayload::PREFIX}!!! -->",
      "#{Shaka::UsageJournalPayload::PREFIX}Zh== -->",
      Shaka::UsageJournalPayload.pack('v' => 3, 'records' => []),
      Shaka::UsageJournalPayload.pack('v' => 2, 'records' => []),
      Shaka::UsageJournalPayload.pack('v' => 2, 'records' => [record('r1').merge('covers_task' => false)]),
      Shaka::UsageJournalPayload.pack('v' => 2, 'records' => [record('r1').merge('extra' => 1)])
    ]
    bad_bodies.each { |body| assert_raises(Shaka::Error) { Shaka::UsageJournalCodec.decode(body) } }
  end
end
