# frozen_string_literal: true

require_relative 'post_implementation_publication_test'

class PostImplementationMergeWarningTest < Minitest::Test
  include PostImplementationPublicationFixture

  def domain_block(result)
    report = JSON.parse(File.read(result['report']))
    report.merge!('conclusion' => 'Do not merge', 'summary' => 'Domain acceptance is pending.',
                  'concerns' => ['Fallback continuity needs a maintainer decision.'])
    File.write(result['report'], JSON.generate(report))
  end

  def assert_warning(github)
    assert github.snapshot['isDraft']
    assert_includes github.description_body, 'Domain acceptance is pending.'
    assert_includes github.description_body, 'https://github.com/example/test/pull/1#issuecomment-1'
    assert_operator github.description_body.index('Do not merge'), :<,
                    github.description_body.index('Feature summary')
  end

  def test_owner_revision_keeps_the_pr_blocked_even_when_verification_proceeds
    with_result do |result, path|
      result['disposition'] = { 'head' => result['head'], 'recommendation' => 'Revise before merge',
                                'reason' => 'Domain acceptance is pending.', 'next_action' => 'Resolve acceptance.' }
      github, status = publish(result, path)

      assert_equal 0, status
      assert_warning(github)
    end
  end

  def await_maintainer(result)
    domain_block(result)
    report = JSON.parse(File.read(result['report'])).merge('conclusion' => 'Simplify/reframe')
    File.write(result['report'], JSON.generate(report))
    result['disposition'] = { 'head' => result['head'],
                              'recommendation' => Shaka::PostImplementationReport::AWAITING_DECISION,
                              'reason' => 'Domain acceptance is pending.', 'next_action' => 'Ask Justin.' }
  end

  def test_owner_waiting_on_the_maintainer_is_not_told_never_to_merge
    with_result do |result, path|
      await_maintainer(result)
      github, status = publish(result, path)
      banner = github.description_body

      assert_equal 0, status
      assert github.snapshot['isDraft']
      assert_includes banner, Shaka::MergeWarningRegion::AWAITING.first
      refute_includes banner, 'Ask Justin.'
      refute_includes banner, 'Do not merge'
    end
  end

  def accept_and_merge(result)
    concern = 'Fallback continuity needs a maintainer decision.'
    report = JSON.parse(File.read(result['report'])).merge('conclusion' => 'Proceed')
    File.write(result['report'], JSON.generate(report))
    result['disposition'] = { 'head' => result['head'], 'recommendation' => 'Merge', 'reason' => 'Accepted.',
                              'accepted_concerns' => [{ 'concern' => concern, 'decision' => 'Justin accepted it.' }] }
  end

  def test_merge_after_the_decision_clears_the_waiting_warning_for_the_same_head
    with_result do |result, path|
      await_maintainer(result)
      github, = publish(result, path)
      accept_and_merge(result)

      assert_equal 0, publish(result, path, github:)[1]
      refute_includes github.description_body, 'Not ready to merge'
      refute github.snapshot['isDraft']
    end
  end

  def recommend(result, recommendation)
    result['disposition'] = { 'head' => result['head'], 'recommendation' => recommendation,
                              'reason' => 'The fix meets the request.', 'next_action' => 'Ask Justin.' }
  end

  # Only a Merge recommendation leaves the PR ready for review.
  def assert_republished(result, path, github, recommendation)
    recommend(result, recommendation)
    assert_equal 0, publish(result, path, github:)[1]
    assert_equal recommendation, Shaka::PostImplementationEvidence.new(github).recommendation(result['head'])
    assert_equal recommendation != 'Merge', github.snapshot['isDraft']
  end

  def test_a_question_after_a_merge_checkpoint_moves_the_same_result_to_waiting_and_back
    with_result do |result, path|
      recommend(result, 'Merge')
      github, = publish(result, path)

      assert_republished(result, path, github, Shaka::PostImplementationReport::AWAITING_DECISION)
      assert_includes github.description_body, 'Not ready to merge'

      assert_republished(result, path, github, 'Merge')
      refute_includes github.description_body, 'Not ready to merge'
    end
  end

  def test_merge_waits_for_open_decisions_unless_it_answers_a_waiting_warning
    with_result do |result, path|
      github = PostImplementationPublicationFixture::GitHub.new(result['head'])
      github.api('pull', method: 'PATCH', fields: { body: "<!-- shaka:begin -->\n<!-- shaka:decisions -->\n" \
                                                          "- Which base?\n<!-- shaka:end -->\n" })
      recommend(result, 'Merge')
      assert_equal 1, publish(result, path, github:)[1]
      assert_empty github.bodies

      assert_republished(result, path, github, Shaka::PostImplementationReport::AWAITING_DECISION)
      assert_republished(result, path, github, 'Merge')
    end
  end

  def test_blocked_report_makes_the_pr_draft_and_puts_the_reason_before_the_feature_summary
    with_result do |result, path|
      domain_block(result)
      github, status = publish(result, path)

      assert_equal 0, status
      assert_warning(github)
    end
  end
end

class PostImplementationMergeWarningLifecycleTest < Minitest::Test
  include PostImplementationPublicationFixture

  def block(result)
    result.merge!('status' => 'not_completed', 'reason' => 'Review execution failed.')
  end

  def refuse_description_updates(github)
    github.define_singleton_method(:api) do |path, **options|
      raise Shaka::Error, 'Ready publication attempted a description write.' if options[:method] == 'PATCH'

      super(path, **options)
    end
  end

  def test_retry_preserves_human_text_and_does_not_duplicate_the_warning
    with_result do |result, path|
      block(result)
      github, = publish(result, path)
      publish(result, path, github:)

      assert_equal 1, github.description_body.scan(Shaka::PostImplementationMergeWarning::OPEN).size
      assert github.description_body.end_with?('Human notes')
      assert_includes github.description_body, "<!-- shaka:begin -->\nFeature summary\n<!-- shaka:end -->"
    end
  end

  def test_ready_checkpoint_for_the_blocked_head_keeps_the_warning
    with_result do |result, path|
      github, = publish(block(result.dup), path)
      body = github.description_body
      refuse_description_updates(github)
      assert_equal 0, publish(result, path, github:)[1]

      assert_equal body, github.description_body
      assert github.snapshot['isDraft']
    end
  end

  def test_opt_out_does_not_remove_an_existing_substantive_warning
    with_result do |result, path|
      github, = publish(block(result.dup), path)
      body = github.description_body
      outcome = publish(result.merge('status' => 'opted_out', 'reason' => 'Owner opted out'), path, github:)

      assert_equal 0, outcome[1]
      assert_equal body, github.description_body
      assert github.snapshot['isDraft']
    end
  end

  def test_draft_failure_reports_partial_publication_without_claiming_success
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.define_singleton_method(:graphql) { |*, **| raise Shaka::Error, 'Draft conversion denied' }
      outcome = publish(block(result), path, github:)

      assert_equal 1, outcome[1]
      assert_equal({ 'state' => 'failed', 'reason' => 'Draft conversion denied', 'head' => 'a' * 40 },
                   JSON.parse(outcome[2]).fetch('merge_safeguard'))
      assert_includes github.description_body, 'Do not merge'
    end
  end

  def test_ambiguous_warning_markers_leave_the_pr_draft_and_preserve_its_body
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      body = "Human note\n#{Shaka::PostImplementationMergeWarning::OPEN}\nBroken warning"
      github.instance_variable_set(:@description_body, body)
      outcome = publish(block(result), path, github:)

      assert_equal 1, outcome[1]
      assert github.snapshot['isDraft']
      assert_equal body, github.description_body
    end
  end

  def test_description_edit_during_preparation_is_preserved_and_reported
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.define_singleton_method(:verify_rendering) do |_body|
        @description_body = 'Concurrent human edit'
      end
      outcome = publish(block(result), path, github:)

      assert_equal 1, outcome[1]
      assert_equal 'Concurrent human edit', github.description_body
      assert_includes outcome[2], 'changed while this update was prepared'
    end
  end

  def test_old_execution_cannot_clear_a_newer_blocker
    with_result do |result, path|
      github, = publish(block(result.dup), path)
      body = github.description_body
      github.define_singleton_method(:issue_comments) do
        [@published, @published.merge('id' => 2, 'body' => @published['body'].sub('abc12345', 'def56789'))]
      end
      outcome = publish(result, path, github:)

      assert_equal 'superseded', JSON.parse(outcome[2]).dig('merge_safeguard', 'state')
      assert_equal body, github.description_body
    end
  end
end

class PostImplementationMergeWarningClearanceTest < Minitest::Test
  include PostImplementationPublicationFixture

  CLOSE = Shaka::PostImplementationMergeWarning::CLOSE
  NEW_HEAD = 'c' * 40

  def block(result) = result.merge('status' => 'not_completed', 'reason' => 'Review execution failed.')

  def advance(github, result, head)
    github.instance_variable_set(:@head, head)
    github.walkthrough = head
    report = JSON.parse(File.read(result['report'])).merge('head' => head)
    File.write(result['report'], JSON.generate(report))
    result.merge('head' => head)
  end

  # The exit status and the merge safeguard a publication reported.
  def safeguard(outcome) = [outcome[1], JSON.parse(outcome[2]).fetch('merge_safeguard')]

  def test_ready_checkpoint_for_a_new_head_clears_the_warning_and_marks_the_pr_ready
    with_result do |result, path|
      github, = publish(block(result.dup), path)
      outcome = publish(advance(github, result, 'c' * 40), path, github:)

      assert_equal [0, { 'state' => 'cleared', 'head' => 'c' * 40, 'draft' => false, 'marked_ready' => true }],
                   safeguard(outcome)
      refute github.snapshot['isDraft']
      assert_equal "<!-- shaka:begin -->\nFeature summary\n<!-- shaka:end -->\n\nHuman notes", github.description_body
    end
  end

  # A draft someone opened, or one an agent opened, carries no warning, and a Merge checkpoint still readies it.
  def test_ready_checkpoint_marks_a_draft_without_a_warning_ready
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.draft = true

      assert_equal [0, { 'state' => 'unchanged', 'head' => 'a' * 40, 'draft' => false, 'marked_ready' => true }],
                   safeguard(publish(result, path, github:))
      refute github.snapshot['isDraft']
    end
  end

  def test_ready_checkpoint_leaves_a_ready_pr_alone
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.define_singleton_method(:graphql) { |*, **| raise 'A ready PR needs no mutation.' }

      assert_equal [0, { 'state' => 'unchanged', 'head' => 'a' * 40, 'draft' => false }],
                   safeguard(publish(result, path, github:))
    end
  end

  def test_a_failed_ready_mark_is_a_failed_safeguard_after_the_warning_clears
    with_result do |result, path|
      github, = publish(block(result.dup), path)
      github.define_singleton_method(:graphql) { |*, **| raise Shaka::Error, 'Ready mark denied' }
      outcome = publish(advance(github, result, NEW_HEAD), path, github:)

      assert_equal [1, { 'state' => 'failed', 'reason' => 'Ready mark denied', 'head' => NEW_HEAD }], safeguard(outcome)
      assert github.snapshot['isDraft']
      refute_includes github.description_body, Shaka::PostImplementationMergeWarning::OPEN
    end
  end

  def test_an_unconfirmed_ready_mark_is_a_failed_safeguard
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.draft = true
      github.define_singleton_method(:graphql) do |*, **|
        { 'markPullRequestReadyForReview' => { 'pullRequest' => snapshot.slice('id', 'isDraft', 'headRefOid') } }
      end
      outcome = publish(result, path, github:)

      assert_equal 1, outcome[1]
      assert_includes JSON.parse(outcome[2]).dig('merge_safeguard', 'reason'), 'not confirmed'
    end
  end

  def test_ready_checkpoint_for_a_new_head_reports_a_malformed_warning
    with_result do |result, path|
      github, = publish(block(result.dup), path)
      body = "#{github.description_body}\n#{CLOSE}"
      github.instance_variable_set(:@description_body, body)
      outcome = publish(advance(github, result, 'c' * 40), path, github:)

      assert_equal [1, 'failed'], [outcome[1], JSON.parse(outcome[2]).dig('merge_safeguard', 'state')]
      assert_equal body, github.description_body
    end
  end

  def test_a_summary_quoting_another_head_line_cannot_clear_a_same_head_warning
    with_result do |result, path|
      quoted = "· Head [`ddddddd`](https://github.com/example/test/commit/#{'d' * 40}). Passing"
      github, = publish(result.merge('status' => 'not_completed', 'reason' => quoted), path)
      body = github.description_body
      assert_includes body, quoted

      assert_equal 'unchanged', JSON.parse(publish(result, path, github:)[2]).dig('merge_safeguard', 'state')
      assert_equal body, github.description_body
    end
  end

  def test_ready_checkpoint_keeps_a_warning_without_a_recorded_head
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      hold = "Manual hold for [this](https://github.com/example/test/commit/#{'d' * 40})"
      body = "#{Shaka::PostImplementationMergeWarning::OPEN}\n#{hold}\n#{CLOSE}\n\n#{github.description_body}"
      github.instance_variable_set(:@description_body, body)

      github.draft = true

      assert_equal 0, publish(result, path, github:)[1]
      assert_equal body, github.description_body
      assert github.snapshot['isDraft']
    end
  end
end

class PostImplementationMergeWarningPreservationTest < Minitest::Test
  include PostImplementationPublicationFixture

  def failed(result) = result.merge('status' => 'not_completed', 'reason' => 'Provider failed')

  def test_feature_description_refresh_preserves_the_warning_before_the_new_summary
    ["<!-- shaka:begin -->\nFeature summary\n<!-- shaka:end -->", 'Original summary'].each do |original|
      assert_refresh_preserves_warning(original)
    end
  end

  def assert_refresh_preserves_warning(original)
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.instance_variable_set(:@description_body, "#{original}\n\nHuman notes")
      publish(failed(result), path, github:)
      refreshed = github.send(:merge, github.description_body, "Updated feature summary\n")
      assert_includes refreshed, 'Do not merge'
      assert_operator refreshed.index('Do not merge'), :<, refreshed.index('Updated feature summary')
      assert refreshed.end_with?('Human notes')
    end
  end

  def test_head_moving_during_draft_conversion_prevents_description_write
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.define_singleton_method(:graphql) do |*, **|
        @head = 'b' * 40
        super(Shaka::PostImplementationDraftState::DRAFT)
      end
      outcome = publish(failed(result), path, github:)
      assert_equal 1, outcome[1]
      refute_includes github.description_body, Shaka::PostImplementationMergeWarning::OPEN
    end
  end

  def test_description_failure_retains_the_draft_and_published_report
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.define_singleton_method(:api) do |*args, **options|
        raise Shaka::Error, 'Description denied' if options[:method] == 'PATCH'

        super(*args, **options)
      end
      outcome = publish(failed(result), path, github:)
      assert_equal 1, outcome[1]
      assert github.snapshot['isDraft']
    end
  end
end

class PostImplementationMergeWarningListingTest < Minitest::Test
  include PostImplementationPublicationFixture

  def test_an_unordered_listing_cannot_clear_a_newer_blocker
    with_result do |result, path|
      github, = publish(result.merge('status' => 'not_completed', 'reason' => 'Provider failed'), path)
      body = github.description_body
      github.define_singleton_method(:issue_comments) do
        [@published.merge('id' => 2, 'created_at' => '2026-09-30T00:00:01Z'), @published]
      end
      outcome = publish(result, path, github:)

      assert_equal 'superseded', JSON.parse(outcome[2]).dig('merge_safeguard', 'state')
      assert_equal body, github.description_body
    end
  end

  def test_an_unordered_listing_still_applies_the_latest_blocker
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.define_singleton_method(:issue_comments) do
        [@published, @published.merge('id' => 3, 'created_at' => '2026-09-29T00:00:00Z')]
      end
      outcome = publish(result.merge('status' => 'not_completed', 'reason' => 'Provider failed'), path, github:)

      assert_equal 'blocked', JSON.parse(outcome[2]).dig('merge_safeguard', 'state')
      assert_includes github.description_body, 'Do not merge'
    end
  end

  def test_a_stale_comment_listing_is_a_failed_safeguard_instead_of_a_superseded_success
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.define_singleton_method(:issue_comments) { [] }
      outcome = publish(result.merge('status' => 'not_completed', 'reason' => 'Provider failed'), path, github:)
      assert_equal 1, outcome[1]
      assert_equal 'failed', JSON.parse(outcome[2]).dig('merge_safeguard', 'state')
      assert_includes outcome[2], 'absent from the comment listing'
    end
  end
end

class PostImplementationMergeWarningIdentityTest < Minitest::Test
  include PostImplementationPublicationFixture

  def test_missing_published_identifier_returns_a_structured_failure
    with_result do |result, path|
      github = GitHub.new('a' * 40)
      github.define_singleton_method(:reply) { |**arguments| super(**arguments).except('id') }
      outcome = publish(result, path, github:)
      assert_equal 1, outcome[1]
      assert_equal 'failed', JSON.parse(outcome[2]).dig('merge_safeguard', 'state')
      assert_includes outcome[2], 'identifier'
    end
  end
end

class PostImplementationOverruleTransitionTest < Minitest::Test
  include PostImplementationPublicationFixture

  CONCERN = 'Extra lifecycle adds upkeep.'

  def write_simplify(result)
    report = JSON.parse(File.read(result['report'])).merge('conclusion' => 'Simplify/reframe', 'concerns' => [CONCERN])
    File.write(result['report'], JSON.generate(report))
  end

  def waiting_disposition(head)
    { 'head' => head, 'recommendation' => Shaka::PostImplementationReport::AWAITING_DECISION,
      'reason' => 'Maintainer decision needed.', 'next_action' => 'Ask Justin.' }
  end

  def overruled_disposition(head)
    { 'head' => head, 'recommendation' => 'Merge', 'reason' => 'Overruled.',
      'overruled_verdict' => 'Justin overruled Simplify/reframe on 2026-12-05.',
      'accepted_concerns' => [{ 'concern' => CONCERN, 'decision' => 'Justin accepted it.' }] }
  end

  def assert_ready_overrule(github, head)
    refute_includes github.description_body, 'Not ready to merge'
    refute github.snapshot['isDraft']
    assert_includes github.bodies.last.first, '**Reviewer verdict:** Simplify/reframe.'
    assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call(head)['basis']
  end

  def publish_overrule_after(recommendation)
    with_result do |result, path|
      write_simplify(result)
      result['disposition'] = waiting_disposition(result['head']).merge('recommendation' => recommendation)
      github, = publish(result, path)
      result['disposition'] = overruled_disposition(result['head'])
      assert_equal 0, publish(result, path, github:)[1]
      yield github, result['head']
    end
  end

  def test_overruled_simplify_clears_same_head_waiting_banner_and_marks_ready
    publish_overrule_after(Shaka::PostImplementationReport::AWAITING_DECISION) do |github, head|
      assert_ready_overrule(github, head)
    end
  end

  def test_overruled_simplify_keeps_ordinary_same_head_warning_and_draft
    publish_overrule_after('Revise before merge') do |github, head|
      assert_includes github.description_body, 'Do not merge yet'
      assert github.snapshot['isDraft']
      assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call(head)['basis']
    end
  end
end
