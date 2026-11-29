# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'

class CliMergeRequiredLabelsTest < Minitest::Test
  include CliRequiredLabelsFixture

  PUSH = '2026-11-28T12:01:00Z'
  CURRENT = '2026-11-28T12:02:00Z'

  def test_missing_required_label_refuses_a_confirmed_ask_merge
    assert_qa_blocked(qa_env(labels: 'merge-approved'))
  end

  def test_a_previous_approval_does_not_cover_a_new_push
    assert_qa_blocked(qa_env(event('qa-writer', at: '2026-11-28T12:00:00Z')))
  end

  def test_equal_timestamps_do_not_establish_which_happened_first
    assert_qa_blocked(qa_env(event('qa-writer', at: PUSH)))
  end

  def test_a_triage_reapplication_does_not_reuse_the_writers_approval
    assert_qa_blocked(qa_env(event('qa-writer'), event('qa-writer', action: 'unlabeled'), event('qa-triage')))
  end

  def test_latest_removal_blocks_even_if_the_snapshot_still_carries_the_label
    assert_qa_blocked(qa_env(event('qa-writer'), event('qa-writer', action: 'unlabeled')))
  end

  def test_an_activity_read_for_a_different_head_cannot_prove_approval
    assert_qa_blocked(qa_env(event('qa-writer'), head: 'b' * 40))
  end

  def test_unbounded_label_history_cannot_prove_approval
    env = qa_env.merge('QA_PAGED_EVENT' => JSON.generate(event('qa-writer')))
    assert_qa_blocked(env, message: /PR event list exceeds 10 pages/)
  end

  def test_current_writer_approval_lets_an_ask_merge_proceed
    with_gate do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(event('qa-writer')))

      assert_predicate status, :success?, error
      assert_path_exists mutation
    end
  end

  def test_ask_handoff_labels_the_qa_wait_and_then_the_merge_wait
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      assert_attention(root, ref, written, 'awaiting-qa', qa_env(labels: ''))
      env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-qa')
      assert_attention(root, ref, written, 'awaiting-merge-approval', env)
      assert_equal 'awaiting-qa', File.read("#{written}-deleted")
    end
  end

  def test_qa_handoff_works_without_choosing_ask
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      output, error, status = attention(root, ref, 'qa', qa_env(labels: '').merge('ATTENTION_LABEL' => written))

      assert_predicate status, :success?, error
      assert_equal ['qa-approved'], JSON.parse(output)['requiredLabelsPending']
      assert_includes File.read(written), 'awaiting-qa'
    end
  end

  def test_an_unavailable_approval_proof_replaces_the_merge_ready_label_with_qa
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-merge-approval', head: 'b' * 40)
      result = assert_attention(root, ref, written, 'awaiting-qa', env)
      assert_includes result.fetch('requiredLabelsUnavailable'), 'did not return branch activity'
      assert_equal 'awaiting-merge-approval', File.read("#{written}-deleted")
    end
  end

  def test_a_hold_added_during_qa_verification_stops_submission
    with_gate do |root, ref, mutation|
      env = qa_env(event('qa-writer')).merge('QA_LATE_HOLD' => File.join(root, 'new-hold'))
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_match(/hold label "hold"/, error)
      refute_path_exists mutation
    end
  end

  private

  def assert_attention(root, ref, written, label, env)
    output, error, status = attention(root, ref, 'merge', env.merge('ATTENTION_LABEL' => written))

    assert_predicate status, :success?, error
    assert_includes File.read(written), label
    JSON.parse(output).tap { |result| assert_equal [label], result.fetch('labels') }
  end

  def attention(root, ref, state, env)
    run_command('attention', 'owner/repo', '1', '--state', state, '--root', root, '--ref', ref, '--head', HEAD,
                root:, env:)
  end

  def with_gate
    with_merge_repository(merge_policy.merge('required_labels' => ['qa-approved'])) do |root, ref, mutation|
      qa_github(root)
      yield root, ref, mutation
    end
  end

  def assert_qa_blocked(env, message: /qa-approved/i)
    with_gate do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_match(message, error)
      refute_path_exists mutation
    end
  end

  def qa_env(*events, labels: 'QA-Approved', head: HEAD)
    activity = { 'ref' => 'refs/heads/qa/feature', 'after' => head, 'timestamp' => PUSH }
    { 'PR_LABELS' => labels, 'QA_EVENTS' => JSON.generate(events), 'QA_ACTIVITY' => JSON.generate([activity]) }
  end

  def event(actor, at: CURRENT, action: 'labeled')
    { 'event' => action, 'actor' => { 'login' => actor }, 'label' => { 'name' => 'qa-approved' }, 'created_at' => at }
  end
end
