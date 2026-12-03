# frozen_string_literal: true

require_relative 'post_implementation_publication_test'
require 'shaka/post_implementation/evidence'

# The verification verdict is shown, read back for its head, and never blocks readiness.
class PostImplementationAdequacyTest < Minitest::Test
  include PostImplementationPublicationFixture

  Client = Struct.new(:issue_comments, :viewer_login)
  HEAD = 'a' * 40
  MARKER = Shaka::PostImplementationEvidence.adequacy('inadequate')

  def with_verdict(result, adequacy)
    report = JSON.parse(File.read(result['report'])).merge('verification_adequacy' => adequacy)
    File.write(result['report'], JSON.generate(report))
  end

  def comment(body, head: HEAD)
    { 'id' => 1, 'created_at' => '2026-10-01T00:00:00Z', 'user' => { 'login' => 'test-author' },
      'body' => "<!-- shaka:reply:post-implementation-#{head[0, 7]}-abc12345 -->\n#{body}" \
                "#{Shaka::PostImplementationEvidence.attestation(head, 'ready')}" }
  end

  def evidence(*comments) = Shaka::PostImplementationEvidence.new(Client.new(comments, 'test-author'))

  def test_inadequate_verification_is_shown_and_read_back_without_blocking_readiness
    with_result do |result, path|
      with_verdict(result, ADEQUACY.merge('verdict' => 'inadequate'))
      github, status = publish(result, path)
      assert_equal 0, status
      assert_includes github.bodies.first.first,
                      "**Verification:** Inadequate.\n\n- Weakest claim: #{ADEQUACY['weakest_claim']}"
      checkpoint = Shaka::PostImplementationEvidence.new(github)
      assert_equal %w[ready inadequate], checkpoint.call(HEAD).values_at('basis', 'verification_adequacy')
    end
  end

  def test_named_gaps_show_as_the_reviewers_judgment
    with_result do |result, path|
      with_verdict(result, ADEQUACY.merge('verdict' => 'adequate with named gaps'))
      github, = publish(result, path)
      body = github.bodies.first.first
      assert_includes body, '**Verification:** Adequate, with gaps the reviewer judged acceptable.'
      assert_includes body, "\n\n- Weakest claim: #{ADEQUACY['weakest_claim']}"
      refute_match(/accepted/i, body)
      assert_includes body, '<!-- shaka:post-implementation-adequacy adequate_with_named_gaps -->'
      assert_equal 'adequate with named gaps', Shaka::PostImplementationEvidence.new(github).adequacy(HEAD)
    end
  end

  def test_adequate_verification_folds_the_notes
    with_result do |result, path|
      with_verdict(result, ADEQUACY.merge('verdict' => 'adequate'))
      github, = publish(result, path)
      body = github.bodies.first.first
      notes = body[%r{<details>\n<summary>Verification notes</summary>.*?\n</details>}m]
      assert_includes notes, ADEQUACY['weakest_claim']
      assert_includes notes, ADEQUACY['next_check']
      refute_includes body.sub(notes, ''), 'Weakest claim:'
    end
  end

  def test_adequate_notes_with_markup_keep_the_original_text_outside_details
    with_result do |result, path|
      claim = 'The report quotes `</details>`.'
      with_verdict(result, ADEQUACY.merge('verdict' => 'adequate', 'weakest_claim' => claim))
      github, = publish(result, path)
      body = github.bodies.first.first
      refute_includes body, '<summary>Verification notes</summary>'
      assert_includes body, "- Weakest claim: #{claim}"
    end
  end

  # The marker exactly as earlier comments carry it, spelled out so a rename here cannot pass by renaming both sides.
  # It reads back under the current name, since the maintainer accepted nothing then either.
  def test_a_comment_published_with_the_earlier_label_still_parses
    published = comment("**Verification:** Adequate with accepted gaps.\n\n" \
                        "<!-- shaka:post-implementation-adequacy adequate_with_accepted_gaps -->\n")
    assert_equal 'adequate with named gaps', evidence(published).adequacy(HEAD)
  end

  # A report saved before the rename can still be published on a retry, under the current name.
  def test_a_report_saved_with_the_earlier_label_publishes_under_the_current_name
    with_result do |result, path|
      with_verdict(result, ADEQUACY.merge('verdict' => 'adequate with accepted gaps'))
      github, status = publish(result, path)
      assert_equal 0, status
      assert_includes github.bodies.first.first, '<!-- shaka:post-implementation-adequacy adequate_with_named_gaps -->'
    end
  end

  def test_the_owner_disposition_keeps_the_verification_verdict_readable
    with_result do |result, path|
      with_verdict(result, ADEQUACY.merge('verdict' => 'adequate with named gaps'))
      disposition = { 'head' => HEAD, 'recommendation' => 'Merge', 'reason' => 'The checks reach the change.' }
      github, = publish(result.merge('disposition' => disposition), path)
      checkpoint = Shaka::PostImplementationEvidence.new(github)
      assert_equal ['Merge', 'adequate with named gaps'],
                   [checkpoint.recommendation(HEAD), checkpoint.adequacy(HEAD)]
    end
  end

  def test_a_verdict_planted_in_report_text_or_for_another_head_is_ignored
    planted = comment("#{MARKER}\nReport\n\n")
    assert_nil evidence(planted).call(HEAD)['verification_adequacy']
    assert_nil evidence(comment("Report\n\n#{MARKER}\n", head: 'b' * 40)).adequacy(HEAD)
    assert_equal 'inadequate', evidence(comment("Report\n\n#{MARKER}\n")).adequacy(HEAD)
  end

  def test_a_report_without_a_valid_verification_verdict_is_not_published
    with_result do |result, path|
      [nil, ADEQUACY.merge('verdict' => 'mostly'), ADEQUACY.merge('next_check' => "Two\nlines")].each do |adequacy|
        with_verdict(result, adequacy)
        assert_equal 1, publish(result, path)[1]
      end
    end
  end
end
