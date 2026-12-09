# frozen_string_literal: true

require_relative 'evidence_fixture'

class EvidenceReviewTest < Minitest::Test
  include EvidenceFixture

  LEGACY_IDENTITIES = [['acme/my model', 'acme/my model'], ['opencode/claude', 'opencode/claude'],
                       [' OpenAI / Codex ', 'openai/codex']].freeze

  def test_review_check_records_committed_content_and_settings
    with_checkout('review' => review_policy('local_review_count' => 2)) do |root, ref|
      result = review_check(root, ref)
      assert_equal({ 'local_review_count' => 2, 'provider_coverage' => [] }, result.fetch('review_policy'))
      assert_equal git(root, 'rev-parse', "#{ref}^{tree}"), result.fetch('tested_tree')
      assert_equal 'observed_at_review_check', result.fetch('settings_basis')
      refute result.fetch('review_provisional')
      assert_equal 'bound', bind(root, ref, ref, result).fetch('status')
    end
  end

  def test_settings_bound_check_recovers_a_legacy_report_with_a_machine_list
    with_checkout do |root, ref|
      Dir.mktmpdir('legacy-evidence-home') do |home|
        assert_legacy_report_binding(root, ref, home)
      end
    end
  end

  def test_settings_bound_check_recovers_an_effort_override_without_choosing_a_preset
    presets = %w[low medium].map { |effort| { 'cli' => 'codex', 'model' => 'Route', 'effort' => effort } }
    with_checkout('review' => review_policy('local_review_agents' => presets)) do |root, ref|
      Dir.mktmpdir('shaka-recovered-review') { |directory| assert_recovered_effort(root, ref, directory) }
    end
  end

  def test_dirty_review_check_stays_provisional_even_if_worktree_tree_matches_head
    with_checkout do |root, ref|
      File.write(File.join(root, 'staged-only'), 'different')
      git(root, 'add', 'staged-only')
      File.delete(File.join(root, 'staged-only'))
      result = review_check(root, ref)
      assert_equal result.fetch('tested_tree'), result.fetch('candidate_tree_before')
      assert result.fetch('review_provisional')
      assert_includes bind(root, ref, ref, result).fetch('reasons'), 'review did not inspect committed candidate'
    end
  end

  def test_review_run_records_execution_time_settings_and_committed_tree
    with_checkout('review' => review_policy('local_review_count' => 2)) do |root, ref|
      assert_nil Shaka::Evidence::Review.start({ root:, criteria_ref: ref }, action: 'run')
      options = { root:, settings_ref: ref, repository: 'shakacode/shaka', reviewer: 'codex' }
      capture = Shaka::Evidence::Review.start(options, action: 'run')
      assert_equal({ 'local_review_count' => 2, 'provider_coverage' => [] }, options.fetch(:review_policy))
      result = capture.finish('status' => 'completed', 'head' => ref, 'reviewer' => 'codex')
      assert_equal 'observed_during_review', result.fetch('settings_basis')
      refute result.fetch('review_provisional')
      assert_equal 'bound', bind(root, ref, ref, result).fetch('status')
    end
  end

  private

  def assert_recovered_effort(root, ref, directory)
    write_machine_list(directory)
    report = File.join(directory, 'retained.md')
    reviewer = 'codex/Route#high'
    File.write(report, "REVIEWED #{ref} BY #{reviewer} EFFORT high FINDINGS 0 PROVIDER openai\n")
    output, error, status = Open3.capture3({ 'HOME' => directory }, *SHAKA_COMMAND, 'review',
                                           *review_arguments(root, ref, report, reviewer:))
    assert_predicate status, :success?, "#{output}\n#{error}"
    result = JSON.parse(output)
    assert_equal 'host_report', result.fetch('evidence')
    assert_equal 'bound', bind(root, ref, ref, result).fetch('status')
  end

  def assert_legacy_report_binding(root, ref, home)
    write_machine_list(home)
    LEGACY_IDENTITIES.each do |flag, identity|
      result = check_legacy_report(root, ref, home, flag, identity)
      assert_equal 'reported', result.fetch('status')
      assert_equal identity, result.fetch('reviewer')
      refute result.fetch('cli_invocation_verified')
      assert_equal 'bound', bind(root, ref, ref, result).fetch('status')
    end
  end

  def write_machine_list(home)
    machine = File.join(home, '.agents/shaka')
    FileUtils.mkdir_p(machine)
    File.write(File.join(machine, 'local-reviewers.yml'), "version: 1\nreviewers:\n  - cli: codex\n")
  end

  def check_legacy_report(root, ref, home, flag, identity)
    Tempfile.create(['shaka-legacy-evidence-', '.md']) do |report|
      report.write("REVIEWED #{ref} BY #{identity} EFFORT medium FINDINGS 0\n")
      report.flush
      output, error, status = Open3.capture3({ 'HOME' => home }, *SHAKA_COMMAND,
                                             'review', *review_arguments(root, ref, report.path, reviewer: flag),
                                             '--legacy-report')
      assert_predicate status, :success?, error
      JSON.parse(output)
    end
  end
end
