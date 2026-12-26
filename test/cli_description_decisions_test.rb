# frozen_string_literal: true

require_relative 'cli_description_decisions_run'

class CliDescriptionDecisionsTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Decisions stay with the label.'

  def test_description_applies_awaiting_answer_when_decisions_are_present
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        output, error, status = run_description(dir, root:)

        assert_predicate status, :success?, error
        assert_includes File.read(File.join(dir, 'published.md')), '## Decisions to make'
        assert_equal 'awaiting-answer', File.read(File.join(dir, 'labeled')).strip
        assert_equal ['awaiting-answer'], JSON.parse(output).dig('attention', 'labels')
      end
    end
  end

  def test_description_refuses_decisions_on_a_closed_pull_request_before_writing
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, env: { 'PR_STATE' => 'CLOSED' })

        refute_predicate status, :success?
        assert_includes error, 'not open'
        refute_path_exists File.join(dir, 'published.md')
        refute_path_exists File.join(dir, 'labeled')
      end
    end
  end

  def test_description_refuses_decisions_while_awaiting_merge_approval
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        env = { 'PR_LABEL' => 'awaiting-merge-approval' }
        _output, error, status = run_description(dir, root:, env:)

        refute_predicate status, :success?
        assert_includes error, 'awaiting-merge-approval'
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  def test_description_does_not_label_when_a_decision_is_blank
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: ['  '])

        refute_predicate status, :success?
        assert_includes error, 'decision'
        refute_path_exists File.join(dir, 'published.md')
        refute_path_exists File.join(dir, 'labeled')
      end
    end
  end

  def test_description_refuses_to_drop_decisions_that_are_already_published
    body = "<!-- shaka:decisions -->\n## Decisions to make\n\n- Which base?\n"
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: false, env: { 'EXISTING_BODY' => body })

        refute_predicate status, :success?
        assert_includes error, 'empty list'
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  def test_description_without_decisions_does_not_touch_labels
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: false)

        assert_predicate status, :success?, error
        log = File.read(File.join(dir, 'gh-log'))
        refute_includes log, 'labels'
        refute_path_exists File.join(dir, 'labeled')
      end
    end
  end

  def test_an_empty_decisions_list_removes_the_section_and_the_label
    prior = "<!-- shaka:begin -->\n<!-- shaka:decisions -->\n<!-- shaka:end -->\n"
    env = { 'EXISTING_BODY' => prior, 'PR_LABEL' => 'awaiting-answer' }
    with_repository do |root|
      commit(root)
      Dir.mktmpdir { |dir| assert_decisions_cleared(dir, root, env) }
    end
  end

  private

  def fake_gh = DESCRIPTION_GH
end

class CliDescriptionQaDecisionsTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  SUMMARY = 'Published decisions retain the QA hold when policy is unavailable.'

  def test_description_keeps_qa_status_when_git_is_unavailable_to_publication
    with_repository do |root|
      commit(root)
      Dir.mktmpdir { |dir| assert_qa_without_vetted_git(root, dir) }
    end
  end

  def test_an_unavailable_ref_leaves_the_qa_status_in_place_when_saving_the_body
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        env = { 'PR_LABEL' => 'awaiting-qa', 'PR_QA_RECORDED' => '1' }
        _output, error, status = run_description(dir, root:, decisions: [], env:, ref: 'missing-ref')

        assert_predicate status, :success?, error
        assert_path_exists File.join(dir, 'published.md')
        refute_path_exists File.join(dir, 'released')
      end
    end
  end

  private

  def assert_qa_without_vetted_git(root, dir)
    write_executable(root, 'git-fixture', "File.write(File.join(ENV.fetch('HOME'), 'unvetted-git-used'), '')\nexit 1")
    File.write(File.join(dir, 'git'), "#!#{File.join(root, 'git-fixture')}\n", perm: 0o755)
    env = { 'PR_LABEL' => 'awaiting-qa', 'PR_QA_RECORDED' => '1' }
    _output, error, status = run_description(dir, root:, env:)

    assert_predicate status, :success?, error
    assert_equal 'awaiting-answer', File.read(File.join(dir, 'labeled'))
    assert_path_exists File.join(dir, 'published.md')
    refute_path_exists File.join(dir, 'unvetted-git-used')
    refute_path_exists File.join(dir, 'released')
  end

  def fake_gh = DESCRIPTION_GH
end

class CliDescriptionDecisionsUnderMergeTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Decisions stay with the label.'

  def test_description_refuses_decisions_while_this_heads_checkpoint_recommends_merge
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, env: { 'PR_COMMENTS' => merge_checkpoint })

        refute_predicate status, :success?
        assert_includes error, 'Merge after maintainer decision'
        refute_path_exists File.join(dir, 'published.md')
        refute_path_exists File.join(dir, 'labeled')
      end
    end
  end

  private

  def merge_checkpoint
    body = "<!-- shaka:reply:post-implementation-ccccccc-abc12345 -->\nReport\n\n" \
           "<!-- shaka:post-implementation-disposition Merge -->\n" \
           "<!-- shaka:post-implementation #{'c' * 40} ready -->"
    JSON.generate([{ 'id' => 1, 'created_at' => '2026-10-29T18:33:08Z', 'user' => { 'login' => 'agent' },
                     'body' => body }])
  end

  def fake_gh = DESCRIPTION_GH
end

class CliDescriptionMergedDecisionsTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Decisions stay with the label.'

  def test_a_merge_answers_the_waiting_decision_and_clears_its_banner
    env = { 'EXISTING_BODY' => waiting_body, 'PR_LABEL' => 'awaiting-answer', 'PR_MERGED' => 'true' }
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        assert_decisions_cleared(dir, root, env)
        refute_includes File.read(File.join(dir, 'published.md')), Shaka::MergeWarningRegion::OPEN
      end
    end
  end

  def test_an_unmerged_pull_request_still_needs_the_waiting_decision
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: [], env: { 'EXISTING_BODY' => waiting_body })

        refute_predicate status, :success?
        assert_includes error, 'waits for a maintainer decision'
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  private

  def waiting_body
    region = Shaka::MergeWarningRegion
    head = 'c' * 40
    "#{region::OPEN}\n#{region::AWAITING_MARKER}\n> **#{region::AWAITING.first}**\n>\n> Reason.\n>\n" \
      '> [Final review report](https://github.com/owner/repo/pull/1#issuecomment-1) · ' \
      "Head [`#{head[0, 7]}`](https://github.com/owner/repo/commit/#{head}). Passing checks.\n" \
      "#{region::CLOSE}\n\n<!-- shaka:begin -->\n<!-- shaka:decisions -->\n<!-- shaka:end -->\n"
  end

  def fake_gh = DESCRIPTION_GH
end

# Where GitHub refuses GraphQL and its renderer, as in Claude Code cloud sessions, decisions still label the PR.
class CliDescriptionDecisionsCloudTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Decisions stay with the label.'
  CLOUD = { 'CLOUD' => '1' }.freeze

  def test_decisions_label_the_pull_request_read_over_rest
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, env: CLOUD)

        assert_predicate status, :success?, error
        assert_equal 'awaiting-answer', File.read(File.join(dir, 'labeled')).strip
      end
    end
  end

  def test_a_closed_pull_request_still_refuses_decisions_before_writing
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, env: CLOUD.merge('PR_STATE' => 'CLOSED'))

        assert_includes error, 'not open'
        refute_predicate status, :success?
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  private

  def fake_gh = DESCRIPTION_GH
end
