# frozen_string_literal: true

require_relative 'support/kept_results_fixture'

# PR #998: after full validation, a wording-only rewrite of the description was refused as stale
# when the install had moved, and the PR finally went out showing validation as UNKNOWN.
class PublicationKeptResultsTest < Minitest::Test
  include EvidenceFixture
  include KeptResultsFixture

  def test_a_republish_without_results_keeps_the_line_published_for_this_commit
    with_checkout do |root, ref|
      settings = prepare(root, ref, {}, body: body(ref))

      kept = "#{current_line(ref)} #{Shaka::VerificationLine::KEPT}"
      assert_equal kept, Shaka::VerificationLine.line(settings.verdict)
      assert_equal kept, Shaka::VerificationLine.render(settings.verdict, URL)
    end
  end

  def test_results_a_relevant_change_superseded_keep_the_published_line
    with_checkout do |root, ref|
      with_results(run_check(root, ref, command: 'validate'), review_check(root, ref)) do |options|
        changed_relevant_code do
          settings = prepare(root, ref, options, body: body(ref))
          assert_includes Shaka::VerificationLine.line(settings.verdict), current_line(ref)
        end
      end
    end
  end

  def test_the_kept_line_survives_another_republish_unchanged
    with_checkout do |root, ref|
      first = Shaka::VerificationLine.render(prepare(root, ref, {}, body: body(ref)).verdict, URL)
      second = prepare(root, ref, {}, body: body(ref, *first.split("\n\n")))
      assert_equal first, Shaka::VerificationLine.render(second.verdict, URL)
    end
  end

  # The current wording must still read back as this commit's verified line.
  def test_a_line_in_the_current_wording_is_kept_on_republish
    with_checkout do |root, ref|
      checks = { 'validation' => [{ 'original' => { 'command' => 'validate', 'exit_code' => 0 } }],
                 'review' => [{ 'original' => { 'reviewer' => 'openai/codex', 'status' => 'completed' } }] }
      line = Shaka::VerificationLine.line({ 'head' => ref, 'checks' => checks }, URL)
      # The current wording names the recorded reviewer by its CLI.
      assert_equal current_line(ref).sub('openai/codex', 'codex'), line

      settings = prepare(root, ref, {}, body: body(ref, line))
      assert_equal "#{line} #{Shaka::VerificationLine::KEPT}", Shaka::VerificationLine.line(settings.verdict)
    end
  end

  def test_setup_gaps_stay_with_the_kept_line
    with_checkout do |root, ref|
      gaps = '**Setup gaps:** 1 of 2 configured reviewers completed.'
      settings = prepare(root, ref, {}, body: body(ref, published_line(ref), gaps))
      assert_includes Shaka::VerificationLine.render(settings.verdict, URL), gaps
    end
  end

  def test_current_results_replace_the_published_line
    with_checkout do |root, ref|
      with_results(run_check(root, ref, command: 'validate'), review_check(root, ref)) do |options|
        settings = prepare(root, ref, options, body: body(ref))
        assert_equal 'ready', settings.verdict.fetch('status')
      end
    end
  end

  def test_nothing_is_kept_without_a_verified_line_for_this_commit
    with_checkout do |root, ref|
      [body('0' * 40), body(ref, Shaka::VerificationLine::UNKNOWN), published_line(ref), nil].each do |text|
        assert_nil prepare(root, ref, {}, body: text).verdict
      end
    end
  end

  def test_a_rendering_preview_keeps_nothing_because_its_renderer_may_predate_kept_lines
    with_checkout do |root, ref|
      assert_nil prepare(root, ref, { rendering_preview_root: root }, body: body(ref)).verdict
    end
  end

  # A fork's author can edit its description, so the text there proves nothing.
  def test_a_fork_description_is_not_read_as_evidence
    with_checkout do |root, ref|
      assert_nil prepare(root, ref, {}, body: body(ref), head_repository: 'someone/shaka').verdict
    end
  end

  def test_the_settings_block_says_the_results_were_kept_rather_than_rechecked
    with_checkout do |root, ref|
      detail = prepare(root, ref, {}, body: body(ref)).detail.fetch('body')
      assert_includes detail, 'not rechecked'
      refute_includes detail, 'match this PR’s current commit'
    end
  end
end
