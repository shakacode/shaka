# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/release_prepare_inputs'

# prepare releases a tagged candidate after main moves on, but only with a passing comparison
# against the previous release or an explicit skip. Each case builds a gem in a child process.
class ReleasePrepareCandidateTest < Minitest::Test
  include ReleasePreflightHelpers
  include ReleasePrepareInputs

  CANDIDATE = 'v0.2.0.rc.1'

  def setup
    super
    release_version_tagged_as_candidate
    advance_main
  end

  def test_approves_the_candidate_commit_with_its_comparison_after_main_moved
    approval = prepare('--skip-behavior-gate', '--candidate-result', write_result)
    assert_equal [@head, '0.2.0', CANDIDATE], approval.values_at('commit', 'version', 'candidate')
    comparison = approval.fetch('candidate_comparison')
    assert_equal %w[passed v0.1.0], comparison.values_at('status', 'baseline')
    assert_equal Digest::SHA256.file(comparison.fetch('path')).hexdigest, comparison.fetch('sha256')
  end

  def test_skipping_the_comparison_still_requires_main
    assert_refused_prepare('commit differs from remote main', '--skip-behavior-gate')
  end

  def test_refuses_without_exactly_one_comparison_choice
    @no_comparison_choice = true
    choice = '--candidate-result or --skip-candidate-comparison'
    assert_refused_prepare(choice, '--skip-behavior-gate')
    assert_refused_prepare(choice, '--skip-behavior-gate', '--skip-candidate-comparison',
                           '--candidate-result', write_result)
  end

  def test_refuses_a_failed_unproven_or_mismatched_comparison
    { 'a check that did not pass' => { 'checks' => [check('regression', result: 'fail')] },
      'no regression check' => { 'checks' => [check('change')] },
      'https link' => { 'checks' => [check('regression', evidence: 'see the notes')] },
      'must be the previous release' => { 'baseline' => 'v0.0.9' },
      'another commit' => { 'commit' => '0' * 40 },
      'needs an https link' => { 'checks' => [check('regression', evidence: 'https://...')] },
      'baseline must be the previous release, v0.1.0' => { 'baseline' => 'v0.2.0' } }.each do |message, change|
      assert_refused_prepare(message, '--skip-behavior-gate', '--candidate-result', write_result(**change))
    end
  end

  def test_refuses_a_candidate_tag_for_another_version
    tag('v0.3.0.rc.1', @head)
    assert_refused_prepare('does not match version 0.2.0', '--skip-behavior-gate', '--candidate-result',
                           write_result('candidate' => 'v0.3.0.rc.1'))
  end

  def test_refuses_a_candidate_tag_that_names_another_commit
    tag(CANDIDATE, 'main', force: true)
    assert_refused_prepare('names', '--skip-behavior-gate', '--candidate-result', write_result)
  end

  private

  # The fixture commit as a final version, tagged as its first candidate.
  def release_version_tagged_as_candidate
    File.write(File.join(@root, 'skills/shaka/lib/shaka/version.rb'), "module Shaka\n  VERSION = '0.2.0'\nend\n")
    File.write(File.join(@root, 'CHANGELOG.md'),
               "# Changelog\n\n## [0.2.0]\n\nA tested release.\n\n[0.2.0]: https://example.com/release\n")
    commit('Version 0.2.0')
    @head = execute('git', 'rev-parse', 'HEAD').strip
    execute('git', 'push', '-q', 'origin', 'HEAD:refs/heads/main')
    tag('v0.0.9', 'HEAD~1')
    tag('v0.1.0', 'HEAD~1')
    tag(CANDIDATE, @head)
    write_validation
  end

  def advance_main
    commit('After the candidate', '--allow-empty')
    execute('git', 'push', '-q', 'origin', 'HEAD:refs/heads/main')
    execute('git', 'checkout', '-q', @head)
  end

  def tag(name, target, force: false)
    execute('git', '-c', 'user.name=T', '-c', 'user.email=t@example.com', 'tag', *('-f' if force), '-a', name,
            target, '-m', 'Candidate')
    execute('git', 'push', '-q', *('-f' if force), 'origin', "refs/tags/#{name}")
  end

  def commit(message, *)
    execute('git', 'add', '.')
    execute('git', '-c', 'user.name=Release Test', '-c', 'user.email=test@example.com', 'commit', *, '-qm', message)
  end

  def check(kind, result: 'pass', evidence: 'https://example.com/evidence')
    { 'kind' => kind, 'name' => "#{kind} check", 'result' => result, 'evidence' => evidence }
  end

  def write_result(**change)
    result = { 'candidate' => CANDIDATE, 'commit' => @head, 'baseline' => 'v0.1.0',
               'checks' => [check('regression'), check('change')] }.merge(change)
    path = File.join(@directory, "comparison-#{@results = @results.to_i + 1}.json")
    File.write(path, JSON.generate(result))
    path
  end
end
