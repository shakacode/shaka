# frozen_string_literal: true

require_relative 'post_implementation_publication_test'

module PostImplementationDispositionFixture
  include PostImplementationPublicationFixture

  def disposition(recommendation)
    { 'head' => 'a' * 40, 'recommendation' => recommendation,
      'reason' => 'The implementation works, but the completed approach costs too much.',
      'next_action' => 'Propose the smaller alternative to the maintainer.' }
  end

  def assert_owner_decision(github, result)
    body = github.bodies.first.first
    assert_includes body, '**Reviewer verdict:** Proceed'
    assert_includes body, "## Recommendation: #{result['disposition']['recommendation']}"
    assert_includes body, result['disposition']['reason']
    assert_includes body, "**Next:** #{result['disposition']['next_action']}"
    assert_equal 1, body.scan('Required checks, reviews, and merge authority still apply.').size
  end

  def accepted(*concerns)
    concerns.map { |concern| { 'concern' => concern, 'decision' => 'Justin accepted this in chat on 2026-10-11.' } }
  end

  def verification(result, conclusion, concerns)
    report = JSON.parse(File.read(result['report'])).merge('conclusion' => conclusion, 'concerns' => concerns)
    File.write(result['report'], JSON.generate(report))
  end
end

class PostImplementationDispositionTest < Minitest::Test
  include PostImplementationDispositionFixture

  def test_owner_can_reconsider_or_reject_a_successfully_verified_implementation
    ['Reconsider approach', 'Do not merge', 'Revise before merge'].each do |recommendation|
      with_result do |result, path|
        result['disposition'] = disposition(recommendation)
        github, status = publish(result, path)
        assert_equal 0, status
        assert_owner_decision(github, result)
        assert_raises(Shaka::Error) { Shaka::PostImplementationEvidence.new(github).call('a' * 40) }
        assert_equal recommendation, Shaka::PostImplementationEvidence.new(github).recommendation('a' * 40)
      end
    end
  end

  def test_merge_disposition_keeps_the_product_checkpoint_separate_from_authority
    with_result do |result, path|
      result['disposition'] = disposition('Merge').merge('reason' => 'The verified fix meets the original request.',
                                                         'next_action' => 'Finish required checks and Ask handoff.')
      github, status = publish(result, path)
      assert_equal 0, status
      assert_owner_decision(github, result)
      assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call('a' * 40)['basis']
      assert_equal 'Merge', Shaka::PostImplementationEvidence.new(github).recommendation('a' * 40)
    end
  end

  def test_ready_checkpoint_lists_pr_numbers_in_the_squash_message
    with_result do |result, path|
      result['disposition'] = disposition('Merge')
      define_singleton_method(:message_file) do |content_path|
        super(content_path).tap { |message| File.write(message, JSON.generate(title: 'T', body: 'Ends #1242.')) }
      end
      _github, status, output = publish(result, path)

      assert_equal 0, status
      assert_equal ['#1242'], JSON.parse(output).dig('squash_message_references', 'references')
    end
  end

  def test_ready_checkpoint_collapses_the_squash_message
    with_result do |result, path|
      result['disposition'] = disposition('Merge')
      github, = publish(result, path)
      body = github.bodies.first.first
      visible = body.split('<details>', 2).first

      refute_includes visible, '```'
      assert_includes body, "<details>\n<summary>Squash commit message</summary>\n\n" \
                            "#{Shaka::SquashComment::SQUASH_MARK}\n"
      assert_match(%r{<summary>Squash commit message</summary>.*```\n\n</details>}m, body)
    end
  end
end

class PostImplementationDispositionValidationTest < Minitest::Test
  include PostImplementationDispositionFixture

  def test_owner_cannot_use_merge_to_override_a_blocked_verification
    [['Proceed', ['Acceptance is unresolved.']], ['Simplify/reframe', []],
     ['Do not merge', []]].each do |conclusion, concerns|
      with_result do |result, path|
        verification(result, conclusion, concerns)
        result['disposition'] = disposition('Merge')
        github, status = publish(result, path)
        assert_equal 1, status
        assert_empty github.bodies
      end
    end
  end

  def test_disposition_for_an_older_head_cannot_be_published
    with_result do |result, path|
      result['disposition'] = disposition('Merge').merge('head' => 'b' * 40)
      github, status = publish(result, path)
      assert_equal 1, status
      assert_empty github.bodies
    end
  end

  def test_invalid_dispositions_cannot_publish_a_ready_attestation
    [nil, [], disposition('Ship'), disposition('Merge').except('reason'),
     disposition('Revise before merge').except('next_action'),
     disposition('Merge').merge('next_action' => ' ')].each do |invalid|
      with_result do |result, path|
        result['disposition'] = invalid
        github, status = publish(result, path)
        assert_equal 1, status
        assert_empty github.bodies
      end
    end
  end

  def test_merge_without_a_next_action_publishes_no_next_line
    with_result do |result, path|
      result['disposition'] = disposition('Merge').merge('next_action' => nil)
      github, status = publish(result, path)
      body = github.bodies.first.first
      visible = body.split('<details>', 2).first

      assert_equal 0, status
      refute_includes body, '**Next:**'
      assert_includes visible, "## Recommendation: Merge\n\n#{result['disposition']['reason']}\n\n**Reviewer verdict:**"
    end
  end

  def test_reviewer_summary_moves_into_details_beside_the_owner_reason
    with_result do |result, path|
      result['disposition'] = disposition('Merge')
      github, = publish(result, path)
      visible, details = github.bodies.first.first.split('<details>', 2)
      summary = 'Useful change'

      assert_includes visible, "**Reviewer verdict:** Proceed, no unresolved concerns.\n"
      refute_includes visible, summary
      assert_includes details, "Reviewer summary: #{summary}"
    end
  end

  def test_failed_or_opted_out_verification_cannot_have_a_completed_disposition
    %w[not_completed opted_out].each do |state|
      with_result do |result, path|
        result.merge!('status' => state, 'reason' => 'No product verification completed.',
                      'disposition' => disposition('Merge'))
        github, status = publish(result, path)
        assert_equal 1, status
        assert_empty github.bodies
      end
    end
  end
end

class PostImplementationAcceptedConcernTest < Minitest::Test
  include PostImplementationDispositionFixture

  def merge_with(result, conclusion, concerns, acceptance)
    verification(result, conclusion, concerns)
    result['disposition'] = disposition('Merge').merge('accepted_concerns' => acceptance)
  end

  def test_merge_is_ready_when_the_maintainer_accepted_every_listed_concern
    with_result do |result, path|
      merge_with(result, 'Proceed', ['Frequency is unknown.'], accepted('Frequency is unknown.'))
      github, status = publish(result, path)
      body = github.bodies.first.first

      assert_equal 0, status
      assert_includes body, '**Reviewer verdict:** Proceed, no unresolved concerns.'
      assert_includes body, '- Frequency is unknown. — Decision: Justin accepted this in chat on 2026-10-11.'
      assert_includes body, 'not who made it'
      assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call('a' * 40)['basis']
    end
  end

  def assert_refused(conclusion, concerns, acceptance)
    with_result do |result, path|
      merge_with(result, conclusion, concerns, acceptance)
      github, status = publish(result, path)
      assert_equal 1, status, acceptance.inspect
      assert_empty github.bodies
    end
  end

  def test_merge_stays_refused_while_any_concern_lacks_a_decision
    first, last = concerns = ['Frequency is unknown.', 'The flag has no test.']
    [accepted(first), [], [{ 'concern' => first, 'decision' => ' ' }, *accepted(last)],
     accepted(*concerns, 'A concern the report never listed.'), accepted(first, *concerns),
     'all', [first]].each { |acceptance| assert_refused('Proceed', concerns, acceptance) }
  end

  def test_a_decision_cannot_hide_or_imitate_the_published_comment
    concern = 'Frequency is unknown.'
    ["Fine.\n\n**Unresolved concerns:**", 'Fine. <!--', 'Fine. ```'].each do |decision|
      assert_refused('Proceed', [concern], [{ 'concern' => concern, 'decision' => decision }])
    end
  end

  def test_acceptance_cannot_override_a_blocking_conclusion
    ['Simplify/reframe', 'Do not merge'].each do |conclusion|
      assert_refused(conclusion, ['Too costly.'], accepted('Too costly.'))
    end
  end

  AWAITING = Shaka::PostImplementationReport::AWAITING_DECISION

  def awaiting_with(result, conclusion, concerns, acceptance = [])
    merge_with(result, conclusion, concerns, acceptance)
    result['disposition']['recommendation'] = AWAITING
  end

  def test_owner_can_recommend_merge_after_the_maintainer_settles_the_verdict
    [['Simplify/reframe', ['Too costly.']], ['Simplify/reframe', []], ['Proceed', ['Frequency is unknown.']]]
      .each { |conclusion, concerns| assert_awaiting(conclusion, concerns) }
  end

  def test_owner_can_wait_on_a_question_the_reviewer_did_not_raise
    assert_awaiting('Proceed', [])
    assert_awaiting('Proceed', ['Frequency is unknown.'], accepted('Frequency is unknown.'))
  end

  def assert_awaiting(conclusion, concerns, acceptance = [])
    with_result do |result, path|
      awaiting_with(result, conclusion, concerns, acceptance)
      github, status = publish(result, path)
      evidence = Shaka::PostImplementationEvidence.new(github)

      assert_equal 0, status, conclusion
      assert_includes github.bodies.first.first, "## Recommendation: #{AWAITING}"
      assert_raises(Shaka::Error) { evidence.call('a' * 40) }
      assert_equal AWAITING, evidence.recommendation('a' * 40)
    end
  end

  def test_merge_after_maintainer_decision_cannot_override_do_not_merge
    with_result do |result, path|
      awaiting_with(result, 'Do not merge', ['Frequency is unknown.'])
      github, status = publish(result, path)
      assert_equal 1, status
      assert_empty github.bodies
    end
  end

  def test_other_recommendations_stay_blocked_and_show_the_remaining_concern
    with_result do |result, path|
      merge_with(result, 'Proceed', ['Frequency is unknown.', 'The flag has no test.'],
                 accepted('Frequency is unknown.'))
      result['disposition']['recommendation'] = 'Revise before merge'
      github, = publish(result, path)
      body = github.bodies.first.first

      assert_includes body, "**Unresolved concerns:**\n\n- The flag has no test."
      assert_includes body, '- Frequency is unknown. — Decision:'
      assert_raises(Shaka::Error) { Shaka::PostImplementationEvidence.new(github).call('a' * 40) }
    end
  end
end

class PostImplementationOverruledVerdictTest < Minitest::Test
  include PostImplementationDispositionFixture

  OVERRULE = 'Justin overruled Simplify/reframe in chat on 2026-12-05.'

  def publish_overrule(conclusion, concerns, acceptance, decision, recommendation: 'Merge')
    with_result do |result, path|
      verification(result, conclusion, concerns)
      result['disposition'] = disposition(recommendation).merge('accepted_concerns' => acceptance,
                                                                'overruled_verdict' => decision)
      publish(result, path)
    end
  end

  def test_merge_is_ready_when_the_maintainer_overruled_simplify_and_accepted_concerns
    github, status = publish_overrule('Simplify/reframe', ['Too costly.'], accepted('Too costly.'), OVERRULE)
    body = github.bodies.first.first

    assert_equal 0, status
    assert_includes body, '**Reviewer verdict:** Simplify/reframe.'
    assert_includes body, "**Verdict recorded as overruled by the maintainer:** #{OVERRULE}"
    assert_includes body, 'not who made it'
    assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call('a' * 40)['basis']
  end

  def test_overruled_verdict_requires_every_listed_concern_to_be_accepted_for_any_disposition
    ['Merge', 'Revise before merge', Shaka::PostImplementationReport::AWAITING_DECISION].each do |recommendation|
      github, status = publish_overrule('Simplify/reframe', ['Too costly.'], [], OVERRULE, recommendation:)
      assert_equal 1, status, recommendation
      assert_empty github.bodies
    end
  end

  def test_overruled_verdict_is_refused_outside_simplify_or_when_malformed
    [['Do not merge', OVERRULE], ['Proceed', OVERRULE], ['Proceed', nil], ['Simplify/reframe', nil],
     ['Simplify/reframe', '   '], ['Simplify/reframe', "Fine.\n**Reviewer verdict:** Proceed."],
     ['Simplify/reframe', 'Fine. <!--'], ['Simplify/reframe', 'Fine. `code`']].each do |conclusion, decision|
      github, status = publish_overrule(conclusion, [], [], decision)
      assert_equal 1, status, [conclusion, decision].inspect
      assert_empty github.bodies
    end
  end
end
