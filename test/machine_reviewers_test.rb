# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'
require_relative 'repository_fixture'
require 'shaka/configuration/machine_reviewers'

# Builds a home directory holding ~/.agents/shaka/local-reviewers.yml.
module MachineReviewersFixture
  def with_home(reviewers, version: 1)
    Dir.mktmpdir('shaka-home') do |home|
      text = reviewers.is_a?(String) ? reviewers : YAML.dump('version' => version, 'reviewers' => reviewers)
      write_list(home, text) if reviewers
      yield home
    end
  end

  def write_list(home, text)
    path = File.join(home, '.agents/shaka/local-reviewers.yml')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # Code that reads the list through Dir.home sees this home directory.
  def with_env_home(home)
    original = Dir.home
    ENV['HOME'] = home
    yield
  ensure
    ENV['HOME'] = original
  end

  def claude(settings = {}) = { 'cli' => 'claude' }.merge(settings)
  def codex(settings = {}) = { 'cli' => 'codex' }.merge(settings)
  def grok = { 'cli' => 'grok', 'model' => 'grok-4.7' }
  def deepseek = { 'cli' => 'openrouter', 'model' => 'deepseek/deepseek-v4.1-flash' }
end

class MachineReviewersTest < Minitest::Test
  include MachineReviewersFixture

  Machine = Shaka::Configuration::MachineReviewers

  def test_an_absent_file_lists_nothing
    with_home(nil) { |home| assert_nil Machine.load(home:) }
    assert_nil Machine.load(home: nil)
  end

  def test_matches_entries_on_cli_and_model
    with_home([claude('model' => 'claude-opus-5-5'), codex]) do |home|
      machine = Machine.load(home:)

      assert_includes machine.identities, 'claude/claude-opus-5-5'
      assert machine.covers?('cli' => 'claude')
      assert machine.covers?('cli' => 'claude', 'model' => 'claude-opus-5-5')
      refute machine.covers?('cli' => 'claude', 'model' => 'other-model')
      refute machine.covers?('cli' => 'grok')
    end
  end

  # The repository's value wins; the machine fills only what it leaves unset, and only for
  # the model the repository names.
  def test_fills_only_values_the_repository_entry_leaves_unset
    with_home([claude('model' => 'claude-opus-5-5', 'effort' => 'high')]) do |home|
      machine = Machine.load(home:)

      assert_equal({ 'model' => 'claude-opus-5-5', 'effort' => 'high' }, machine.fill(claude))
      assert_equal({ 'effort' => 'high' }, machine.fill(claude('model' => 'claude-opus-5-5')))
      assert_empty machine.fill(claude('model' => 'claude-fable-5-1'))
      assert_empty machine.fill(nil)
      assert_empty machine.fill('cli' => 'codex')
    end
  end

  def test_model_specific_effort_takes_precedence_over_the_cli_default
    with_home([claude('effort' => 'high'), claude('model' => 'claude-opus-5-5', 'effort' => 'medium')]) do |home|
      machine = Machine.load(home:)

      assert_equal({ 'effort' => 'medium' }, machine.fill(claude('model' => 'claude-opus-5-5')))
      assert_equal({ 'effort' => 'high' }, machine.fill(claude('model' => 'claude-fable-5-1')))
    end
  end

  def test_case_distinct_machine_models_keep_their_own_fills
    entries = [codex('model' => 'Route', 'effort' => 'high'), codex('model' => 'route', 'effort' => 'high')]
    with_home(entries) do |home|
      machine = Machine.load(home:)

      assert_equal %w[codex/Route#high codex/route#high], machine.identities
      assert_equal({ 'effort' => 'high' }, machine.fill(codex('model' => 'route')))
      assert_empty machine.fill(codex('model' => 'ROUTE'))
    end
  end

  def test_refuses_a_malformed_file_and_names_it
    {
      [claude, claude] => 'more than once',
      [claude('effort' => 3)] => 'effort must be a level name',
      [claude('prompt' => 'x')] => 'unknown key prompt',
      [{ 'provider' => 'openai', 'model_family' => 'codex' }] => 'version 1 keys',
      "reviewers: [\n" => 'not valid YAML'
    }.each { |reviewers, message| assert_malformed(reviewers, message) }
  end

  def test_refuses_another_version
    assert_malformed([claude], 'version', version: 2)
  end

  private

  def assert_malformed(reviewers, message, version: 1)
    with_home(reviewers, version:) do |home|
      error = assert_raises(Shaka::Error) { Machine.load(home:) }
      assert_includes error.message, message
      assert_includes error.message, '.agents/shaka/local-reviewers.yml'
    end
  end
end

class MachineReviewersDoctorTest < Minitest::Test
  include MachineReviewersFixture
  include DoctorHelper
  include RepositoryConfigTestHelpers

  # Without coverage, the file narrows notices to the reviewers this machine expects.
  def test_without_coverage_only_listed_reviewers_warn
    review = review_policy('local_review_agents' => [claude, codex, deepseek])
    with_repository('review' => review) do |root|
      with_home([claude, codex]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })

        assert_includes report, '[HEALTHY] Reviewer CLIs'
        assert_includes report, 'Machine reviewers: claude, codex expected on this machine'
      end
    end
  end

  def test_a_model_only_machine_entry_still_marks_the_reviewer_expected
    preset = codex('model' => 'gpt-6-astra')
    with_repository('review' => review_policy('local_review_agents' => [claude, preset])) do |root|
      with_home([claude, preset]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'codex' })
        assert_includes report, 'This repository configures codex/gpt-6-astra reviews, but local setup is incomplete.'
        assert_includes report, 'fills nothing here. It still marks the reviewer as expected for setup notices.'
      end
    end
  end

  # With coverage, listing an uncovered reviewer brings its warning back.
  def test_listing_an_uncovered_reviewer_restores_its_warning
    review = review_policy('provider_coverage' => %w[anthropic openai], 'local_review_agents' => [claude, codex, grok])
    with_repository('review' => review) do |root|
      with_home([grok]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'grok' })

        assert_includes report, '[DEGRADED] Reviewer CLIs'
        assert_includes report, 'This repository configures grok/grok-4.7 reviews, but local setup is incomplete.'
        assert_includes report, 'grok/grok-4.7 in the machine reviewer list fills nothing'
      end
    end
  end

  # The file cannot quiet a covered provider.
  def test_a_covered_reviewer_warns_even_when_unlisted
    review = review_policy('provider_coverage' => %w[anthropic openai], 'local_review_agents' => [claude, codex])
    with_repository('review' => review) do |root|
      with_home([claude]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'codex' })

        assert_includes report, 'This repository configures codex reviews, but local setup is incomplete.'
      end
    end
  end

  # One file serves every repository, so an entry another repository uses stays informational.
  def test_an_unmatched_entry_is_informational
    review = review_policy('local_review_agents' => [claude, codex])
    with_repository('review' => review) do |root|
      with_home([claude, codex, grok]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })

        assert_includes report, '[HEALTHY] Reviewer CLIs'
        assert_includes report, 'grok/grok-4.7 in the machine reviewer list is not configured by this repository'
      end
    end
  end

  def test_a_malformed_file_degrades_and_names_the_path
    review = review_policy('local_review_agents' => [claude, codex])
    with_repository('review' => review) do |root|
      with_home([claude, claude('cli' => ' CLAUDE ', 'effort' => 'high')]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })

        assert_includes report, '[DEGRADED] Reviewer CLIs'
        assert_includes report, "#{home}/.agents/shaka/local-reviewers.yml"
      end
    end
  end

  def test_machine_fills_can_collapse_two_installed_presets_into_one
    preset = codex('effort' => 'low')
    review = review_policy('local_review_count' => 2, 'local_review_agents' => [codex, preset])
    with_repository('review' => review) do |root|
      with_home([preset]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name == 'codex' })
        assert_includes report, '1 reviewer preset available; 2 reviewers requested'
      end
    end
  end

  def test_doctor_recognizes_a_qualified_machine_fill_for_a_bare_repository_entry
    preset = codex('model' => 'gpt-6-astra', 'effort' => 'high')
    with_repository('review' => review_policy('local_review_agents' => [codex])) do |root|
      with_home([preset]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })
        assert_includes report, 'Machine reviewers: codex/gpt-6-astra#high expected on this machine'
        refute_includes report, 'not configured by this repository'
      end
    end
  end
end

require_relative 'review_agent_settings_test'

module MachineReviewRunFixture
  include MachineReviewersFixture
  include ReviewAgentSettingsFixture

  private

  def selection_with_home(root, ref, bin, home, *options)
    environment = { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'HOME' => home }
    arguments = ['reviewer', '--root', root, '--ref', ref]
    arguments.push('--implementer', 'claude') unless options.include?('--implementer')
    output, error, status = Open3.capture3(environment, *SHAKA_COMMAND, *arguments, *options)
    assert_predicate status, :success?, "#{output}\n#{error}"
    JSON.parse(output)
  end

  def run_with_home(checkout, home, *options)
    root, base, head, bin = checkout
    Open3.capture3({ 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'REVIEW_TRACE' => File.join(root, 'trace.json'),
                     'HOME' => home },
                   *SHAKA_COMMAND, 'review', 'run', '--root', root, '--base', base, '--head', head,
                   '--reviewer', 'codex', '--criteria-ref', base, *options)
  end

  def fail_codex(checkout, home, *)
    write_executable(checkout.last, 'codex', "#!/bin/sh\necho quota-exhausted >&2\nexit 42\n")
    output, _error, status = run_with_home(checkout, home, *)
    refute_predicate status, :success?
    failed = JSON.parse(output)
    assert_equal 'cli_failure', failed.fetch('failure_stage')
    failed
  end
end

class MachineReviewersRunTest < Minitest::Test
  include MachineReviewRunFixture

  def test_conflicting_machine_defaults_are_refused_before_launch
    with_repository({ 'local_review_agents' => [codex] }) do |*checkout|
      with_home([codex, codex('cli' => ' CODEX ', 'effort' => 'high')]) do |home|
        output, _error, status = run_with_home(checkout, home)
        result = JSON.parse(output)

        refute_predicate status, :success?
        assert_includes result.fetch('reason'), 'more than once'
        refute_path_exists File.join(checkout.first, 'trace.json')
      end
    end
  end

  def test_selection_reports_a_shortfall_when_machine_fills_collapse_two_presets
    requested = codex('model' => 'gpt-6-sol', 'effort' => 'medium')
    review = { 'local_review_agents' => [codex, requested], 'local_review_count' => 2 }
    with_repository(review) do |root, base, _head, bin|
      selected = with_home([requested]) { |home| selection_with_home(root, base, bin, home) }

      assert_equal ['codex'], selected.fetch('reviewers')
      assert_equal 1, selected.fetch('review_count_shortfall')
    end
  end

  def test_selection_skips_an_effectively_identical_alias_after_a_reviewer_is_unavailable
    preset = codex('model' => 'gpt-6-sol', 'effort' => 'medium')
    with_repository({ 'local_review_agents' => [codex, preset] }) do |root, base, _head, bin|
      with_home([preset]) do |home|
        assert_equal 'codex', selection_with_home(root, base, bin, home).fetch('reviewer')
        result = selection_with_home(root, base, bin, home, '--unavailable', 'codex')
        assert_equal 'same_model', result.fetch('outcome')
        assert_equal ['claude'], result.fetch('reviewers')
      end
    end
  end

  def test_machine_model_and_effort_fill_what_the_repository_leaves_unset
    with_repository(codex_agent('effort' => 'medium')) do |*checkout|
      with_home([codex('model' => 'gpt-6-astra', 'effort' => 'high')]) do |home|
        args = machine_arguments(checkout, home)

        assert_equal 'gpt-6-astra', args.fetch(args.index('-m') + 1)
        assert_includes args, 'model_reasoning_effort="medium"'
      end
    end
  end

  def test_a_task_choice_wins_over_the_machine
    with_repository(codex_agent({})) do |*checkout|
      with_home([codex('model' => 'gpt-6-astra')]) do |home|
        args = machine_arguments(checkout, home, '--model', 'gpt-6-sol')

        assert_equal 'gpt-6-sol', args.fetch(args.index('-m') + 1)
      end
    end
  end

  # Break caught: a reviewer the repository does not list took the machine's model.
  def test_an_unlisted_reviewer_gets_no_machine_values
    with_repository do |*checkout|
      with_home([codex('model' => 'gpt-6-astra')]) do |home|
        refute_includes machine_arguments(checkout, home), '-m'
      end
    end
  end

  def test_a_malformed_machine_file_refuses_to_start
    with_repository(codex_agent({})) do |*checkout|
      with_home([codex, codex]) do |home|
        output, _error, status = run_with_home(checkout, home)

        refute_predicate status, :success?
        assert_includes JSON.parse(output).fetch('reason'), 'local-reviewers.yml'
      end
    end
  end

  private

  def machine_arguments(checkout, home, *options)
    output, error, status = run_with_home(checkout, home, *options)
    assert_predicate status, :success?, "#{output}\n#{error}"
    File.unlink(JSON.parse(output).fetch('report'))
    JSON.parse(File.read(File.join(checkout.first, 'trace.json'))).fetch('args')
  end
end

class MachineReviewerResolvedModelTest < Minitest::Test
  include MachineReviewRunFixture

  def test_an_explicit_model_gets_its_own_machine_effort
    entries = [codex('model' => 'gpt-6-sol', 'effort' => 'high'), codex('model' => 'gpt-6-astra', 'effort' => 'low')]
    with_repository({ 'local_review_agents' => [codex] }) do |*checkout|
      with_home(entries) { |home| assert_model_override(checkout, home) }
    end
  end

  def test_settings_bound_legacy_recovery_does_not_resolve_a_machine_preset
    with_repository({ 'local_review_agents' => [codex] }) do |root, base, head, _bin|
      with_home([codex]) { |home| assert_bound_legacy_report(root, base, head, home) }
    end
  end

  private

  def assert_model_override(checkout, home)
    path = File.join(home, 'ledger.json')
    base = checkout[1]
    output, error, status = run_with_home(checkout, home, '--model', 'gpt-6-astra', '--ledger', path,
                                          '--settings-ref', base, '--repository', 'owner/repo')
    assert_predicate status, :success?, error
    result = JSON.parse(output)
    assert_equal 'codex/gpt-6-astra#low', result['reviewer']
    assert_equal 'low', result.dig('task_overrides', 'machine_effort')
    assert_equal result['reviewer'], JSON.parse(File.read(path)).dig('rounds', 0, 'reviewer')
  end

  def assert_bound_legacy_report(root, base, head, home)
    report = File.join(home, 'legacy.md')
    File.write(report, "REVIEWED #{head} BY claude/route# EFFORT UNKNOWN FINDINGS 0\n")
    output, error, status = Open3.capture3({ 'HOME' => home }, *SHAKA_COMMAND, 'review', 'check', '--root', root,
                                           '--settings-ref', base, '--repository', 'owner/repo', '--head', head,
                                           '--reviewer', 'claude/route#', '--report', report, '--legacy-report')
    assert_predicate status, :success?, "#{error}\n#{output}"
    result = JSON.parse(output)
    assert_equal 'reported', result['status']
    assert_equal 'claude', result['reviewer_provider']
    assert result['legacy_report']
  end
end

class MachineReviewerPublicationTest < Minitest::Test
  include MachineReviewRunFixture

  def test_public_review_evidence_hides_the_machine_model_but_keeps_the_provider
    with_repository({ 'local_review_agents' => [codex] }) do |*checkout|
      with_home([codex('model' => 'synthetic-internal-route', 'effort' => 'medium')]) do |home|
        result, bundle = review_with_ledger(checkout, home)
        assert_private_model_stays_local(result, bundle)
        assert_public_review(bundle, result)
      end
    end
  end

  def test_an_explicit_machine_model_stays_private
    model = 'synthetic-internal-route'
    with_repository({ 'local_review_agents' => [codex] }) do |*checkout|
      with_home([codex('model' => model, 'effort' => 'medium')]) do |home|
        result, bundle = review_with_ledger(checkout, home, '--model', model)
        assert_private_model_stays_local(result, bundle)
        assert_public_review(bundle, result)
      end
    end
  end

  def test_an_explicit_shared_model_is_public_even_when_the_machine_lists_it
    model = 'gpt-6-sol'
    with_repository({ 'local_review_agents' => [codex('model' => model)] }) do |*checkout|
      with_home([codex('model' => model, 'effort' => 'medium')]) do |home|
        result, bundle = review_with_ledger(checkout, home, '--model', model)
        refute result.key?('machine_model')
        assert_includes Shaka::LocalReviewLoopComment.new(bundle).render, "BY codex/#{model}#medium"
      end
    end
  end

  def test_usage_redacts_the_machine_alias_and_keeps_cost_and_routing
    redactor = Shaka::LocalReviewPublicModel.new('synthetic-internal-route')
    cells = { 'model' => 'synthetic-internal-route', 'label' => 'synthetic-internal-route review',
              'routed' => 'gpt-6-sol', 'usd' => '$0.12' }
    record = redactor.usage('columns' => [cells], 'note' => 'Used synthetic-internal-route.')

    assert_equal %w[REDACTED gpt-6-sol $0.12], record.fetch('columns').first.values_at('model', 'routed', 'usd')
    assert_equal 'REDACTED review', record.fetch('columns').first.fetch('label')
    assert_equal 'Used REDACTED.', record.fetch('note')
  end

  def test_public_content_without_a_ledger_keeps_the_hint_and_redacts_the_machine_model
    reviewer = codex('hint' => 'Use for tests of synthetic-internal-route.')
    with_repository({ 'local_review_agents' => [reviewer] }) do |*checkout|
      with_home([codex('model' => 'synthetic-internal-route')]) do |home|
        output, error, status = run_with_home(checkout, home)
        assert_predicate status, :success?, "#{output}\n#{error}"
        assert_public_hint(JSON.parse(output))
      end
    end
  end

  private

  def assert_public_hint(result)
    round = result.slice('head', 'reviewer', 'report', 'machine_model', 'hint')
    bundle = { 'rounds' => [round] }
    assert_public_review(bundle, result)
    assert_includes Shaka::LocalReviewLoopComment.new(bundle).render, 'Use for tests of REDACTED.'
  end

  def review_with_ledger(checkout, home, *options)
    ledger = File.join(home, 'review-ledger.json')
    output, error, status = run_with_home(checkout, home, '--ledger', ledger, '--settings-ref', checkout[1],
                                          '--repository', 'owner/repo', *options)
    assert_predicate status, :success?, "#{output}\n#{error}"
    [JSON.parse(output), JSON.parse(File.read(ledger))]
  end

  def assert_private_model_stays_local(result, bundle)
    identity = 'codex/synthetic-internal-route#medium'
    assert_equal identity, result.fetch('reviewer')
    assert_equal identity, bundle.fetch('rounds').first.fetch('reviewer')
    assert_includes File.read(result.fetch('report')), "BY #{identity}"
  end

  def assert_public_review(bundle, result)
    rendered = Shaka::LocalReviewLoopComment.new(bundle).render
    refute_includes rendered, 'synthetic-internal-route'
    assert_match(/FINDINGS 0 PROVIDER openai\z/, rendered.strip)
    assert Shaka::LocalReviewEvidence.attestation(rendered)
    verdict = { 'head' => result.fetch('head'), 'checks' => { 'review' => [{ 'original' => result }] } }
    refute_includes Shaka::VerificationLine.render(verdict), 'synthetic-internal-route'
  end
end

class MachineReviewerFallbackTest < Minitest::Test
  include MachineReviewRunFixture

  def test_retry_keeps_the_bare_implementer_after_a_machine_model_fails
    with_repository({ 'local_review_agents' => [codex] }) do |*checkout|
      with_home([codex('model' => 'gpt-6-sol', 'effort' => 'medium')]) do |home|
        root, base, _head, bin = checkout
        failed = fail_codex(checkout, home)
        result = selection_with_home(root, base, bin, home, '--implementer', 'codex', '--implementer', 'cursor/auto',
                                     '--unavailable-preset', failed.fetch('configured_reviewer'),
                                     '--unavailable-invocation', failed.fetch('reviewer'))
        assert_equal ['codex'], result.fetch('reviewers')
      end
    end
  end

  def test_fallback_skips_the_effective_invocation_after_an_effort_override
    presets = [codex('effort' => 'low'), codex('effort' => 'high')]
    with_repository({ 'local_review_agents' => presets }) do |*checkout|
      with_home([codex('model' => 'gpt-6-sol')]) do |home|
        result = fallback_after_effort_failure(checkout, home)
        assert_equal 'same_model', result.fetch('outcome')
        assert_equal ['claude'], result.fetch('reviewers')
      end
    end
  end

  def test_retry_keeps_the_preset_effort_available_after_an_override_fails
    with_repository({ 'local_review_agents' => [codex('effort' => 'low')] }) do |root, base, head, bin|
      with_home([codex('model' => 'gpt-6-sol')]) do |home|
        failed = fail_codex([root, base, head, bin], home, '--reviewer', 'codex#low', '--effort', 'high')
        result = selection_with_home(root, base, bin, home,
                                     '--implementer', 'codex#low', '--implementer', 'cursor/auto',
                                     '--unavailable-preset', failed.fetch('configured_reviewer'),
                                     '--unavailable-invocation', failed.fetch('reviewer'))
        assert_equal ['codex#low'], result.fetch('reviewers')
      end
    end
  end

  def test_fallback_keeps_a_distinct_case_sensitive_model_after_a_machine_fill
    preset = codex('model' => 'gpt-6-sol', 'effort' => 'high')
    with_repository({ 'local_review_agents' => [codex, preset] }) do |root, base, _head, bin|
      with_home([preset.merge('model' => 'GPT-6-sol')]) do |home|
        result = selection_with_home(root, base, bin, home, '--unavailable-preset', 'codex',
                                     '--unavailable-invocation', 'codex/GPT-6-sol#high')
        assert_equal ['codex/gpt-6-sol#high'], result.fetch('reviewers')
      end
    end
  end

  def test_case_distinct_invocations_share_one_ledger_and_publish_distinct_rounds
    preset = codex('model' => 'gpt-6-sol', 'effort' => 'high')
    review = { 'local_review_agents' => [codex, preset], 'local_review_count' => 2 }
    with_repository(review) do |*checkout|
      with_home([preset.merge('model' => 'GPT-6-sol')]) do |home|
        assert_distinct_reviews(run_distinct_presets(checkout, home), review)
      end
    end
  end

  private

  def assert_distinct_reviews(rounds, review)
    identities = rounds.map { |round| round.fetch('reviewer') }
    assert_equal %w[codex/GPT-6-sol#high codex/gpt-6-sol#high], identities
    assert_equal(%w[0 1], rounds.map { |round| round.fetch('tokens') })
    assert_nil Shaka::ReviewCoverage.shortfall(review, identities)
  end

  def run_distinct_presets(checkout, home)
    root, base, _head, bin = checkout
    ledger = File.join(home, 'review-ledger.json')
    selected = selection_with_home(root, base, bin, home).fetch('reviewers')
    selected.each { |reviewer| run_preset(checkout, home, reviewer, ledger) }
    content = JSON.parse(File.read(ledger))
    assert_match(/FINDINGS 0 PROVIDER openai\z/, Shaka::LocalReviewLoopComment.new(content).render.strip)
    record_distinct_presets(home, ledger, content.fetch('rounds'))
  end

  def run_preset(checkout, home, reviewer, ledger)
    output, error, status = run_with_home(checkout, home, '--reviewer', reviewer, '--ledger', ledger)
    assert_predicate status, :success?, "#{output}\n#{error}"
    File.unlink(File.join(checkout.first, 'trace.json'))
  end

  def record_distinct_presets(home, ledger, rounds)
    usage = rounds.each_with_index.to_h { |round, index| [round.fetch('reviewer'), { 'tokens' => index.to_s }] }
    packet = File.join(home, 'triage.json')
    File.write(packet, JSON.generate('findings' => [], 'usage' => usage))
    _output, error, status = Open3.capture3(*SHAKA_COMMAND, 'review', 'record', '--ledger', ledger,
                                            '--content-file', packet)
    assert_predicate status, :success?, error
    JSON.parse(File.read(ledger)).fetch('rounds')
  end

  def fallback_after_effort_failure(checkout, home)
    root, base, _head, bin = checkout
    failed = fail_codex(checkout, home, '--reviewer', 'codex#low', '--effort', 'high')
    assert_equal 'codex/gpt-6-sol#high', failed.fetch('reviewer')
    selection_with_home(root, base, bin, home, '--unavailable-preset', failed.fetch('configured_reviewer'),
                        '--unavailable-invocation', failed.fetch('reviewer'))
  end
end

class MachineReviewerRetiredPresetTest < Minitest::Test
  include MachineReviewRunFixture

  def test_a_retired_preset_does_not_block_its_replacement_unless_the_launch_matches
    with_repository({ 'local_review_agents' => [codex] }) do |root, base, _head, bin|
      failed = 'codex/gpt-6-sol'
      { 'gpt-6-astra' => 'codex', 'gpt-6-sol' => 'claude' }.each do |model, expected|
        with_home([codex('model' => model)]) do |home|
          selected = replacement(root, base, bin, home, failed)
          assert_equal [expected], selected.fetch('reviewers')
        end
      end
    end
  end

  def test_a_failed_override_does_not_exclude_the_sibling_using_the_default_model
    preset = codex('model' => 'gpt-6-sol')
    with_repository({ 'local_review_agents' => [codex, preset] }) do |*checkout|
      with_home([preset]) do |home|
        assert_equal ['codex/gpt-6-sol'], retry_overridden_preset(checkout, home, 'gpt-6-astra')
        assert_equal ['claude'], retry_overridden_preset(checkout, home, 'gpt-6-sol')
      end
    end
  end

  private

  def replacement(root, base, bin, home, failed)
    selection_with_home(root, base, bin, home, '--unavailable-preset', failed, '--unavailable-invocation', failed)
  end

  def retry_overridden_preset(checkout, home, model)
    root, base, _head, bin = checkout
    failed = fail_codex(checkout, home, '--model', model)
    selection_with_home(root, base, bin, home, '--unavailable-preset', failed.fetch('configured_reviewer'),
                        '--unavailable-invocation', failed.fetch('reviewer')).fetch('reviewers')
  end
end

require_relative 'evidence_fixture'

class MachineReviewersEvidenceTest < Minitest::Test
  include MachineReviewersFixture
  include EvidenceFixture

  # Evidence replays the recorded machine values, so another machine's file never supersedes it.
  def test_review_evidence_records_machine_values_and_binds_without_the_file
    with_checkout do |root, ref|
      list = [codex('model' => 'gpt-6-astra', 'effort' => 'high')]
      result = with_home(list) { |home| review_with_home(root, ref, home) }

      assert_equal({ 'reviewer' => 'codex', 'machine_model' => 'gpt-6-astra', 'machine_effort' => 'high' },
                   result.fetch('task_overrides'))
      assert_equal %w[REDACTED high],
                   result.fetch('public_settings').values_at('overrides.machine_model', 'overrides.machine_effort')
      bound = with_home(nil) { |home| with_env_home(home) { bind(root, ref, ref, result) } }
      assert_equal 'bound', bound.fetch('status')
    end
  end

  # An effort configured for a different model does not apply to a task model override.
  def test_review_evidence_skips_machine_values_for_another_model
    with_checkout do |root, ref|
      result = with_home([codex('model' => 'gpt-6-astra', 'effort' => 'high')]) do |home|
        review_with_home(root, ref, home, model: 'gpt-6-sol')
      end

      assert_equal({ 'reviewer' => 'codex', 'model' => 'gpt-6-sol' },
                   result.fetch('task_overrides'))
    end
  end

  # Break caught: the runner strips a padded identity and applies the machine model; evidence did not.
  def test_review_evidence_reads_a_padded_reviewer_like_the_run
    with_checkout do |root, ref|
      result = with_home([codex('model' => 'gpt-6-astra')]) do |home|
        review_with_home(root, ref, home, reviewer: ' codex ')
      end

      assert_equal 'gpt-6-astra', result.fetch('task_overrides').fetch('machine_model')
    end
  end

  def test_review_evidence_preserves_case_distinct_model_arguments
    with_checkout do |root, ref|
      models = %w[Model-A model-a].map do |model|
        with_home(nil) { |home| review_with_home(root, ref, home, reviewer: "codex/#{model}") }
      end

      assert_equal(%w[codex/Model-A codex/model-a], models.map { |run| run.dig('task_overrides', 'reviewer') })
      refute_equal models.first.fetch('settings'), models.last.fetch('settings')
    end
  end

  # Evidence records only what the run applies: an unlisted reviewer gets no machine values.
  def test_review_evidence_records_nothing_for_an_unlisted_reviewer
    with_checkout do |root, ref|
      result = with_home([grok]) { |home| review_with_home(root, ref, home, reviewer: 'grok') }

      assert_equal({ 'reviewer' => 'grok' }, result.fetch('task_overrides'))
    end
  end

  private

  def review_with_home(root, ref, home, reviewer: 'codex', model: nil)
    with_env_home(home) do
      options = { root:, settings_ref: ref, repository: 'shakacode/shaka', reviewer:, model: }
      Shaka::Evidence::Review.start(options, action: 'run')
                             .finish('status' => 'completed', 'head' => ref, 'reviewer' => reviewer)
    end
  end
end

require_relative 'doctor_probe_test'

class MachineReviewersProbeTest < Minitest::Test
  include MachineReviewersFixture
  include DoctorHelper
  include RepositoryConfigTestHelpers
  include DoctorProbeFixture

  # Break caught: the startup probe checks the CLI default while reviews run the machine's model.
  def test_the_probe_uses_the_model_this_machine_fills_in
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      with_home([codex('model' => 'gpt-6-astra')]) { |home| with_env_home(home) { probe(root, path, agent: codex) } }

      assert_includes JSON.parse(File.read(trace)).fetch('args'), 'gpt-6-astra'
    end
  end
end

class MachineReviewersTestIsolationTest < Minitest::Test
  PROBE = <<~RUBY
    require_relative 'test/test_helper'
    require 'shaka/configuration/machine_reviewers'
    puts "developer_home=\#{Shaka::Configuration::MachineReviewers.load(home: Dir.home).inspect}"
    fixture = Shaka::Configuration::MachineReviewers.load(home: ENV.fetch('FIXTURE_HOME'))
    puts "fixture_home=\#{fixture&.identities&.join(',')}"
    %w[user.name gc.auto maintenance.auto].each do |key|
      value, = Open3.capture2e(TEST_GIT, 'config', '--get', key)
      puts "\#{key}=\#{value.strip}"
    end
  RUBY

  def test_test_helper_ignores_developer_local_reviewers_without_changing_home
    Dir.mktmpdir('shaka-dev-home') do |dev_home|
      Dir.mktmpdir('shaka-fixture-home') do |fixture_home|
        write_developer_and_fixture_homes(dev_home, fixture_home)
        output, status = run_isolation_probe(dev_home, fixture_home)

        assert_predicate status, :success?, output
        ['developer_home=nil', 'fixture_home=codex', 'user.name=Nested Git',
         'gc.auto=0', 'maintenance.auto=false'].each { |line| assert_includes output, line }
      end
    end
  end

  private

  def write_developer_and_fixture_homes(dev_home, fixture_home)
    write_file(dev_home, '.agents/shaka/local-reviewers.yml',
               "version: 1\nreviewers:\n  - provider: xai\n    model_family: grok\n")
    write_file(dev_home, '.gitconfig-local', "[user]\n\tname = Nested Git\n")
    write_file(dev_home, '.gitconfig', "[include]\n\tpath = ~/.gitconfig-local\n[gc]\n\tauto = 50\n")
    write_file(fixture_home, '.agents/shaka/local-reviewers.yml', "version: 1\nreviewers:\n  - cli: codex\n")
  end

  def write_file(root, relative, content)
    path = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def run_isolation_probe(dev_home, fixture_home)
    env = { 'HOME' => dev_home, 'FIXTURE_HOME' => fixture_home, 'GIT_CONFIG_GLOBAL' => nil,
            'XDG_CONFIG_HOME' => nil }
    env['USERPROFILE'] = dev_home if WINDOWS
    Open3.capture2e(env, RbConfig.ruby, '-e', PROBE, chdir: File.expand_path('..', __dir__))
  end
end
