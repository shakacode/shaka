# frozen_string_literal: true

require_relative 'local_review_commit_publish_test'

# History lines stay whole while the main comment fits GitHub's limit; past it they give up space
# oldest recorded first, and the comment still closes with its attestation.
class LocalReviewHistoryFitTest < Minitest::Test
  include LocalReviewCommentFixture

  LIMIT = Shaka::LocalReviewLoopComment::LIMIT
  SHORTENED = 'changed: note (values in the private ledger)'

  def test_a_comment_with_room_shows_every_value_and_assessment_field_whole
    first = 'a' * 7_000
    second = 'b' * 7_000
    rationale = 'r' * 7_000
    content = { 'rounds' => [noted(HEAD, [first, second])], 'assessments' => [assessment(rationale)] }

    body = publish(content)

    assert_includes body, "note: `#{first}` → `#{second}`"
    assert_includes body, "rationale: `#{rationale}`"
    refute_includes body, 'private ledger'
  end

  def test_a_comment_one_character_over_shortens_only_the_oldest_change
    notes = %w[a b c].map { |letter| letter * 4_000 }
    content = overflow({ 'rounds' => [noted(HEAD, notes)] }, by: 1)

    body = publish(content)

    assert_includes body, "note: `#{notes[1]}` → `#{notes[2]}`"
    refute_includes body, "`#{notes[0]}`"
    assert_equal 1, body.scan(SHORTENED).size
  end

  def test_changes_past_the_room_shortened_lines_free_are_counted
    content = overflow({ 'rounds' => [disposition_changes(20)] }, by: 1_000)

    body = publish(content)

    assert_match(/^- \d+ earlier triage changes stay in the private ledger; this comment has no room for them\.$/,
                 body)
    assert_includes body, 'disposition: `documented` → `dismissed`'
  end

  def test_the_most_recently_recorded_change_stays_whole_across_reviewed_commits
    older = %w[c d].map { |letter| letter * 7_000 }
    newer = %w[e f].map { |letter| letter * 7_000 }
    # The earlier commit's batch was re-recorded after the later commit's.
    rounds = [noted(EARLIER, newer, start: 10), noted(HEAD, older, start: 0)]
    content = overflow({ 'rounds' => rounds }, by: 1)

    body = publish(content)

    assert_includes body, "note: `#{newer[0]}` → `#{newer[1]}`"
    refute_includes body, "`#{older[0]}`"
  end

  def test_a_comment_that_cannot_fit_without_history_still_refuses
    content = overflow({ 'rounds' => [noted(HEAD, %w[a b])] }, by: 5_000)

    error = assert_raises(Shaka::Error) { publish(content) }
    assert_includes error.message, '65536'
  end

  private

  def stamp(second) = format('2026-12-05T07:%<minute>02d:%<second>02dZ', minute: second / 60, second: second % 60)

  # One finding whose note took each value in turn, recorded a second apart.
  def noted(head, notes, start: 0)
    records = notes.each_with_index.map do |note, index|
      [NIT.merge('note' => note, 'recorded_at' => stamp(start + index))]
    end
    round(head, findings: records.last, earlier_findings: records[0...-1])
  end

  def disposition_changes(count)
    records = Array.new(count + 1) do |index|
      disposition = index.even? ? 'documented' : 'dismissed'
      [NIT.merge('disposition' => disposition, 'note' => 'Same', 'recorded_at' => stamp(index))]
    end
    round(HEAD, findings: records.last, earlier_findings: records[0...-1])
  end

  def assessment(rationale)
    { 'id' => 'A1', 'finding' => 'F1', 'remedy' => 'harmful', 'attention' => 'action_required',
      'by' => { 'name' => 'example-maintainer', 'role' => 'maintainer' }, 'rationale' => rationale,
      'recorded_at' => stamp(0) }
  end

  # Pads the newest report until the main comment, with every history line whole and every older
  # report already moved, exceeds the limit by `by` characters.
  def overflow(content, by:)
    last = content.fetch('rounds').last
    last['report'] = report(last.fetch('head'), body: 'x')
    padding = LIMIT - whole_size(content) + by + 1
    last['report'] = report(last.fetch('head'), body: 'x' * padding)
    assert_equal LIMIT + by, whole_size(content)
    content
  end

  def whole_size(content)
    comment = Shaka::LocalReviewLoopComment.new(content, repository: 'o/r', published: ->(_) { true },
                                                         subject: ->(_) { 'Subject' })
    comment.send(:main_part, content.fetch('rounds').map { |round| round['head'] }.uniq.size - 1).size
  end

  def publish(content)
    github = LocalReviewCommitPublishTest::Timeline.new
    Shaka::LocalReviewPublisher.new(content, github, 'o/r').publish
    key, body = github.replies.first
    assert_operator "<!-- shaka:reply:#{key} -->\n#{body}".length, :<=, LIMIT
    assert_equal "REVIEWED #{HEAD} BY openai/codex EFFORT UNKNOWN FINDINGS 1", body.lines.last.strip
    body
  end
end
