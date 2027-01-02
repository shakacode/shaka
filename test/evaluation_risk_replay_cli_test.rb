# frozen_string_literal: true

require 'digest'
require_relative '../eval/lib/shaka/evaluation/budget'
require_relative 'support/review_prompt_file_fixture'

# Real CLI, projected Git fixtures, staged checkpoint helpers and native usage reader. Only Claude is simulated.
module RiskReplayCLI
  include ReviewPromptFileFixture

  ROOT = File.expand_path('..', __dir__)
  MODEL = 'claude-sonnet-5'

  def setup
    @home = Dir.mktmpdir
    @source, @state, @budget, @bin = %w[source state budget bin].map { |name| Dir.mktmpdir(name, @home) }
    @base = trusted_commit(@source, {}, true)
    File.write(File.join(@source, 'example'), 'change')
    commit!(@source, 'example')
    @head = git!(@source, 'rev-parse', 'HEAD').strip
    install
    simulate_claude
  end

  def teardown = FileUtils.remove_entry(@home)

  private

  def install
    package = Dir.mktmpdir('package', @home)
    FileUtils.cp_r(File.join(ROOT, 'skills'), package)
    git!(package, 'init')
    commit!(package, 'installed helper')
    @helper = File.join(package, 'skills/shaka/scripts/shaka')
    File.symlink(File.join(package, 'skills'), File.join(@source, 'skills'))
    install_replay
  end

  def install_replay
    dir = File.join(@source, 'eval')
    FileUtils.mkdir_p(dir)
    %w[bin lib].each { |name| FileUtils.cp_r(File.join(ROOT, 'eval', name), dir) }
    @rubric = File.join(@home, 'new.md')
    File.write(@rubric, 'Simulated candidate rubric')
    write_cases(File.join(dir, 'risk-replay'))
  end

  def write_cases(dir)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, 'example.json'), JSON.generate(CHECKPOINT_CONTENT))
    rows = %w[a b].map do |id|
      JSON.generate(id:, base: @base, head: @head, packet: 'example.json', published: 'low', reference: nil)
    end
    File.write(File.join(dir, 'v1.jsonl'), rows.join("\n"))
    File.write(File.join(dir, 'v2.jsonl'), rows.first)
  end

  def simulate_claude
    File.symlink(RbConfig.ruby, File.join(@bin, 'ruby'))
    File.symlink(TEST_GIT, File.join(@bin, 'git'))
    write_executable(@bin, 'claude', script)
  end

  def script
    <<~RUBY
      #!/usr/bin/env ruby
      require 'json'
      abort 'Unexpected provider environment' if ENV['ANTHROPIC_BASE_URL'] || ENV['OPENAI_BASE_URL']
      version = Dir.pwd.start_with?(File.realpath(ENV.fetch('TEST_STATE')) + '/') ? 'test CLI' : 'outside state'
      sleep 8 if ENV['SLOW_PROBE'] && ARGV.first == '--version' && File.size?(#{trace.dump}).to_i > "medium\n".size
      return puts(version) if ARGV.first == '--version'
      return puts(JSON.generate(loggedIn: true, authMethod: 'claude.ai', apiProvider: 'firstParty')) if ARGV.first == 'auth'
      File.write($0, File.read($0).sub('test CLI', 'updated CLI')) if ENV['UPDATE_CLI']
      rating = STDIN.read.include?('Simulated candidate rubric') ? 'low' : 'medium'
      File.open(#{trace.dump}, 'a') { |file| file.puts rating }
      report = #{report.inspect}
      report[:risk] = { rating: rating, reasons: ['example'] } unless ENV['FAIL_ARM'] == rating
      puts JSON.generate(type: 'result', result: JSON.generate(report), model: '#{MODEL}', session_id: 'simulated',
                         usage: ENV['NO_USAGE'] ? {} : #{usage.inspect})
    RUBY
  end

  def report
    { head: @head, conclusion: 'Proceed', reasons: ['ok'], concerns: [], alternative: 'leave',
      verification_adequacy: ADEQUACY }
  end

  def usage
    { input_tokens: 1000, output_tokens: 300, cache_read_input_tokens: 0, cache_creation_input_tokens: 0,
      speed: 'standard', cache_creation: { ephemeral_5m_input_tokens: 0, ephemeral_1h_input_tokens: 0 } }
  end

  # Inject one failure into the disposable runner, leaving the real checkout untouched.
  def inject(body, target = 'RiskReplay')
    path = File.join(@source, 'eval/lib/shaka/evaluation/risk_replay.rb')
    File.write(path, "Shaka::Evaluation::#{target}.prepend(Module.new do\n#{body}\nend)\n", mode: 'a')
  end

  def trace = File.join(@home, 'trace')

  def cli(command, *, **env)
    # Both the staged checkpoint and the pricing helper must use the replay interpreter.
    environment = { 'PATH' => "#{@bin}:/usr/bin:/bin", 'HOME' => @home, 'SHAKA_RUBY' => '/missing/ruby' }
    Open3.capture3(environment.merge(env), RbConfig.ruby, File.join(@source, 'eval/bin', command), *, chdir: @source)
  end

  def replay(*, state: @state, comparison: ['--candidate-rubric', @rubric], **env)
    cli('review-replay', '--checkpoint-risk', '--helper', @helper, '--reviewer', 'anthropic/claude',
        '--criteria', @base, '--baseline-model', MODEL, '--candidate-model', MODEL, '--effort', 'medium',
        '--state', state, '--budget', @budget, '--pr', '1', '--cap', '15', *comparison, *,
        'TEST_STATE' => state, 'ANTHROPIC_BASE_URL' => 'dummy', 'OPENAI_BASE_URL' => 'dummy', **env)
  end

  def score(*states)
    output, error, status = cli('risk-replay-score', *states.flat_map { |dir| ['--state', dir] })
    assert_predicate status, :success?, error
    JSON.parse(output)
  end

  def events = File.readlines(File.join(@budget, 'budget.jsonl')).map { |line| JSON.parse(line) }

  def refused((_, error, status), reason)
    refute_predicate status, :success?
    assert_match reason, error
  end

  def succeeded(result)
    output, error, status = result
    assert_predicate status, :success?, "#{output} #{error} #{Dir.glob('*.replay', base: @state)}"
  end
end

class EvaluationRiskReplayCLITest < Minitest::Test
  include RiskReplayCLI

  def test_resume_retries_only_a_failed_rating_and_keeps_all_settlements
    args = %w[--case a --repeat 2]
    refute_predicate replay(*args, 'FAIL_ARM' => 'low').last, :success?
    assert_equal 'UNKNOWN', score(@state).dig('moves', 'a', 'rating')
    check_backup(args)
    succeeded replay(*args, '--resume')
    assert_equal %w[medium low low low medium], File.readlines(trace, chomp: true)
    assert_recovered(score(@state))
    assert_settled
  end

  def test_resume_refuses_an_understated_settlement_with_the_correct_digest
    refused(replay('--case', 'a', 'FAIL_ARM' => 'low'), /Review incomplete/)
    understate_settlement
    refused(replay('--case', 'a', '--resume'), /settlement/)
    assert_equal 4, events.size
    assert_equal %w[medium low], File.readlines(trace, chomp: true)
  end

  def test_unknown_usage_blocks_even_a_resume_with_another_budget
    refused(replay('NO_USAGE' => '1'), /usage is unknown/)
    refused(replay('--resume'), /unaccounted_trial/)
    refused(replay('--resume', '--budget', Dir.mktmpdir('other', @home)), /original comparison/)
    assert_equal(['start'], events.map { |event| event['event'] })
    assert_equal ['medium'], File.readlines(trace, chomp: true)
  end

  def test_changed_inputs_and_missing_records_cannot_trigger_another_call
    refused(replay('FAIL_ARM' => 'medium'), /Review incomplete/)
    refused(replay, /new state/)
    refused(replay('--resume', '--repeat', '2'), /original comparison/)
    check_settlement_mismatch
    File.unlink(Dir.glob(File.join(@state, '*.replay')).fetch(0))
    refused(replay('--resume'), /Missing/)
    assert_equal 2, events.size
  end

  def test_separate_cases_score_together
    other = Dir.mktmpdir('batch', @home)
    succeeded replay('--case', 'a')
    succeeded replay('--case', 'b', state: other)
    assert_equal %w[medium low low medium], File.readlines(trace, chomp: true)
    assert_equal %w[a b], score(@state, other).fetch('moves').keys.sort
    refused(cli('risk-replay-score', '--state', other, '--state', other), /Duplicate/)
    assert_incompatible
  end

  private

  def check_backup(args)
    backup = File.join(@home, 'backup')
    FileUtils.cp_r(@state, backup, preserve: true)
    succeeded replay(*args, '--resume')
    refused(replay(*args, '--resume', state: backup), /reservation/)
  end

  def understate_settlement
    rows = events
    rows.last['dollars'] = '0.0'
    File.open(File.join(@budget, 'budget.jsonl'), 'w') { |f| rows.each { |row| f.puts JSON.generate(row) } }
  end

  def check_settlement_mismatch
    ledger = File.join(@budget, 'budget.jsonl')
    File.write(ledger, File.read(ledger).sub(/sha256:\h{64}/, "sha256:#{'0' * 64}"))
    refused(replay('--resume'), /settlement/)
  end

  def assert_incompatible
    path = File.join(@bin, 'claude')
    File.write(path, File.read(path).sub('test CLI', 'updated CLI'))
    other = Dir.mktmpdir('changed', @home)
    succeeded replay('--case', 'b', state: other)
    refused(cli('risk-replay-score', '--state', @state, '--state', other), /Incompatible/)
    refused(replay('--case', 'a', '--resume'), /original comparison/)
  end

  def assert_recovered(report)
    assert report.fetch('complete')
    assert_equal ['b'], report.fetch('omitted_cases')
    assert_equal 'down', report.dig('moves', 'a', 'rating')
    assert_equal [3, 1, 0], report['candidate'].values_at('runs', 'failed', 'unattempted')
    assert_equal 2, report.dig('candidate', 'cases', 'a', 'attempted')
    assert_in_delta report.dig('baseline', 'dollars') * 1.5, report.dig('candidate', 'dollars')
  end

  def assert_settled
    assert_equal(%w[start settle] * 5, events.map { |event| event['event'] })
    events.each_slice(2) do |start, settlement|
      assert_equal start['id'], settlement['id']
      check_record(File.join(@state, "#{start['id']}.replay"), settlement)
    end
  end

  def check_record(file, settlement)
    assert_equal "sha256:#{Digest::SHA256.file(file).hexdigest}", settlement['digest']
    record = JSON.parse(File.read(file))
    assert_equal record.dig('usage', 'cache_neutral_dollars'), settlement['dollars'].to_f
    assert_operator settlement['dollars'].to_f, :>, 0
    assert_equal rubrics, record.dig('comparison', 'tools', 'rubrics')
  end

  def rubrics
    original = File.expand_path('../config/post-implementation-risk.md', File.dirname(@helper))
    { 'baseline' => Digest::SHA256.file(original).hexdigest, 'candidate' => Digest::SHA256.file(@rubric).hexdigest }
  end
end

class EvaluationRiskReplayInterruptionTest < Minitest::Test
  include RiskReplayCLI

  def test_interruption_before_the_ledger_start_never_repeats_the_call
    inject(<<~RUBY, 'BudgetLedger')
      def append(file, calls, event)
        exit! 2 if ENV['INTERRUPT'] && event['event'] == 'start' && calls.any?
        super
      end
    RUBY
    refute_predicate replay('--case', 'a', 'INTERRUPT' => '1').last, :success?
    assert_before_start
  end

  def test_changed_rate_card_blocks_resume_and_joint_scoring
    succeeded replay('--case', 'a')
    change_card
    refused(replay('--case', 'a', '--resume'), /original comparison/)
    other = Dir.mktmpdir('batch', @home)
    succeeded replay('--case', 'b', state: other)
    refused(cli('risk-replay-score', '--state', @state, '--state', other), /Incompatible/)
  end

  def test_dirty_helper_stops_before_a_reservation
    File.write(File.join(File.dirname(@helper), 'untracked'), 'test')
    refused(replay('--case', 'a'), /clean helper/)
    refute_path_exists trace
  end

  def test_busy_state_and_exhausted_budget_cannot_start_another_call
    args = %w[--case a --cap 0.000001]
    refused(replay(*args), /cap_exceeded/)
    File.open(@state) do |lock|
      lock.flock(File::LOCK_EX)
      refused(replay(*args, '--resume'), /busy/)
    end
    refused(replay(*args, '--resume'), /scope_cap/)
    assert_equal ['medium'], File.readlines(trace, chomp: true)
    assert_equal 2, events.size
  end

  def test_interrupt_before_inventory_update_then_reconcile_and_resume
    inject("def save(*) = exit!(2) if ENV['INTERRUPT']", 'RiskReplayState')
    check_recovery
  end

  def test_interrupt_after_a_record_is_synced_then_reconcile_and_resume
    inject("def finish(*) = exit!(2) if ENV['INTERRUPT']")
    check_recovery
  end

  private

  def assert_before_start
    check_unstarted_score(score(@state))
    assert_equal 2, events.size
    check_intent(JSON.parse(File.read(File.join(@state, 'comparison.jsonl'))).last)
  end

  def check_unstarted_score(partial)
    assert_equal 1, partial.dig('baseline', 'cases', 'a', 'rated')
    assert_equal [0, 0, 1, 'UNKNOWN'], partial.fetch('candidate').values_at('runs', 'failed', 'unresolved', 'dollars')
    assert_equal [0, 0, 1], partial.dig('candidate', 'cases', 'a').values_at('attempted', 'unattempted', 'unresolved')
    assert_equal 'UNKNOWN', partial.dig('moves', 'a', 'rating')
    refute partial.fetch('complete')
  end

  def check_intent(intended)
    succeeded replay('--case', 'a', '--resume')
    assert_equal %w[medium low], File.readlines(trace, chomp: true)
    assert_equal intended, events.fetch(2).fetch('id')
    assert_equal 4, events.size
    assert score(@state).fetch('complete')
  end

  def change_card
    skills = File.join(@source, 'skills')
    File.unlink(skills)
    FileUtils.cp_r(File.join(ROOT, 'skills'), skills)
    File.write(File.join(skills, 'shaka/config/model-rates.yml'), "\n# changed\n", mode: 'a')
  end

  def check_recovery
    refute_predicate replay('--case', 'a', 'INTERRUPT' => 'yes').last, :success?
    refused(replay('--case', 'a', '--resume'), /unaccounted_trial/)
    reconcile
    hide_result
    succeeded replay('--case', 'a', '--resume')
    assert_equal %w[medium low], File.readlines(trace, chomp: true)
    assert score(@state).fetch('complete')
  end

  def hide_result
    file = File.join(@state, "#{events.first.fetch('id')}.replay")
    File.rename(file, "#{file}.backup")
    refused(replay('--case', 'a', '--resume'), /Missing/)
    assert_equal 2, events.size
    assert_equal ['medium'], File.readlines(trace, chomp: true)
    File.rename("#{file}.backup", file)
  end

  def reconcile
    id = events.fetch(0).fetch('id')
    path = File.join(@state, "#{id}.replay")
    dollars = JSON.parse(File.read(path)).dig('usage', 'cache_neutral_dollars')
    limits = { 'monthly' => 200, 'nightly' => 5, 'pr' => 15 }
    budget = Shaka::Evaluation::Budget.new(directory: @budget, kind: 'pr', scope: '1', cap: 15, limits:)
    budget.settle(id:, dollars:, digest: "sha256:#{Digest::SHA256.file(path).hexdigest}")
  end
end

class EvaluationRiskReplayBudgetTest < Minitest::Test
  include RiskReplayCLI

  def test_rejected_arguments_can_be_corrected_without_changing_state_directories
    refused(replay('--case', 'a', '--cap', '16'), /exceeds configured maximum/)
    refused(replay('--case', 'a', comparison: ['--candidate-criteria', @head]), /same repository settings/)
    refute_path_exists File.join(@state, 'comparison.jsonl')
    refute_path_exists File.join(@budget, 'budget.jsonl')
    refute_path_exists trace
    succeeded replay('--case', 'a')
    succeeded replay('--case', 'a', '--resume', '--cap', '15.00')
    assert_equal 4, events.size
  end

  def test_joint_scoring_requires_the_same_budget_even_offline
    succeeded replay('--case', 'a')
    other = Dir.mktmpdir('batch', @home)
    succeeded replay('--case', 'b', '--cap', '15.00', state: other)
    mismatches = [%w[--pr 2], %w[--cap 10], ['--budget', Dir.mktmpdir('ledger', @home)]].map do |args|
      separate_batch(args)
    end
    FileUtils.remove_entry(@budget)
    assert score(@state, other).fetch('complete')
    mismatches.each { |dir| refused(cli('risk-replay-score', '--state', @state, '--state', dir), /budget/) }
  end

  private

  def separate_batch(args)
    dir = Dir.mktmpdir('batch', @home)
    succeeded replay('--case', 'b', *args, state: dir)
    dir
  end
end

class EvaluationRiskReplayRouteTest < Minitest::Test
  include RiskReplayCLI

  def test_route_change_stops_after_settlement
    switch_route
    refused(replay('--case', 'a', '--repeat', '2'), /routed models/)
    check_stopped
  end

  def test_resume_checks_routes_after_interruption_at_settlement
    switch_route
    inject("def finish(...); super; exit!(2) if File.readlines(#{trace.dump}).size == 2; end")
    refute_predicate replay('--case', 'a', '--repeat', '2').last, :success?
    check_stopped
  end

  private

  def switch_route
    path = File.join(@bin, 'claude')
    File.write(path, File.read(path).sub("'#{MODEL}'", "(rating == 'medium' ? '#{MODEL}' : 'claude-opus-5')"))
  end

  def check_stopped
    refused(replay('--case', 'a', '--repeat', '2', '--resume'), /routed models/)
    refused(cli('risk-replay-score', '--state', @state), /routed models/)
    assert_equal %w[medium low], File.readlines(trace, chomp: true)
    assert_equal(%w[start settle] * 2, events.map { |event| event['event'] })
  end
end

class EvaluationRiskReplayLocaleTest < Minitest::Test
  include RiskReplayCLI

  def test_resume_and_score_read_utf8_policy_in_the_c_locale
    succeeded replay('--case', 'a')
    succeeded replay('--case', 'a', '--resume', 'LC_ALL' => 'C')
    result = cli('risk-replay-score', '--state', @state, 'LC_ALL' => 'C')
    succeeded result
    assert JSON.parse(result.first).fetch('complete')
    assert_equal 4, events.size
    assert_equal %w[medium low], File.readlines(trace, chomp: true)
  end

  private

  def seam(review)
    super.merge('high_risk_areas' => { 'database' => ['café/**'] })
  end
end

class EvaluationRiskReplayPreflightTest < Minitest::Test
  include RiskReplayCLI

  def test_utf8_packet_in_the_c_locale
    FileUtils.cp(File.join(ROOT, 'eval/risk-replay/packets/k02.json'), File.join(case_folder, 'example.json'))
    check_utf8_preview
    succeeded replay('--case', 'a', 'LC_ALL' => 'C')
    assert_equal(%w[start settle] * 2, events.map { |event| event['event'] })
    assert score(@state).fetch('complete')
  end

  def test_tag_in_place_of_a_commit_stops_the_batch_before_spend
    git!(@source, '-c', 'user.name=Replay', '-c', 'user.email=replay@example.invalid', 'tag', '-a', 'base', @base,
         '-m', 'example')
    tag = git!(@source, 'rev-parse', 'refs/tags/base').strip
    check_invalid_case({ 'base' => tag }, /commits.*b/)
    check_invalid_case({ 'head' => tag }, /commits.*b/)
    check_corrected_batch
  end

  def test_invalid_later_packet_stops_the_batch_before_spend
    File.write(File.join(@source, 'eval/risk-replay/bad.json'), '{}')
    check_invalid_case({ 'packet' => 'bad.json' }, /packet.*b/)
    check_corrected_batch
  end

  private

  def check_utf8_preview
    result = replay('--case', 'a', '--preview', 'LC_ALL' => 'C')
    succeeded result
    assert_includes result.first, 'fixture ready'
    refute_path_exists trace
    refute_path_exists File.join(@budget, 'budget.jsonl')
  end

  def case_folder = File.join(@source, 'eval/risk-replay')

  def check_invalid_case(change, reason)
    dir = case_folder
    rows = File.readlines(File.join(dir, 'v1.jsonl'))
    rows[1] = JSON.generate(JSON.parse(rows.last).merge(change))
    File.write(File.join(dir, 'v2.jsonl'), rows.join)
    check_preflight(replay('--bank', 'v2'), reason)
  end

  def check_preflight(result, reason)
    refute_path_exists trace
    refute_path_exists File.join(@budget, 'budget.jsonl')
    refused(result, reason)
  end

  def check_corrected_batch
    dir = case_folder
    FileUtils.cp(File.join(dir, 'v1.jsonl'), File.join(dir, 'v2.jsonl'))
    succeeded replay('--bank', 'v2')
    assert_equal(%w[start settle] * 4, events.map { |event| event['event'] })
    assert score(@state).fetch('complete')
  end
end

class EvaluationRiskReplayBankTest < Minitest::Test
  include RiskReplayCLI

  def test_joint_scoring_rejects_different_routes_for_one_configured_model
    succeeded replay('--case', 'a')
    path = File.join(@bin, 'claude')
    File.write(path, File.read(path).sub(MODEL, 'claude-opus-5'))
    other = Dir.mktmpdir('batch', @home)
    succeeded replay('--case', 'b', state: other)
    assert_equal ['claude-opus-5'], score(other).dig('routed_models', MODEL)
    refused(cli('risk-replay-score', '--state', @state, '--state', other), /routed models/)
  end

  def test_unavailable_later_commit_stops_the_selected_batch_before_spending
    missing_second_commit
    refused(replay('--bank', 'v2'), /commits.*b/)
    refute_path_exists trace
    refute_path_exists File.join(@budget, 'budget.jsonl')
    succeeded replay('--bank', 'v2', '--case', 'a')
  end

  def test_an_alternate_bank_rejects_a_changed_packet_before_another_attempt
    refused(replay('--bank', 'v2', 'FAIL_ARM' => 'medium'), /Review incomplete/)
    refused(cli('risk-replay-score', '--state', @state), /case file/)
    args = ['risk-replay-score', '--state', @state, '--bank', 'v2']
    succeeded cli(*args)
    File.write(File.join(@source, 'eval/risk-replay/example.json'), "\n", mode: 'a')
    refused(cli(*args), /packet/)
    refused(replay('--bank', 'v2', '--resume'), /original comparison/)
    assert_equal 2, events.size
  end

  def test_paths_outside_the_bank_are_refused
    dir = File.join(@source, 'eval/risk-replay')
    file = File.join(dir, 'v2.jsonl')
    row = JSON.parse(File.read(file))
    File.write(file, JSON.generate(row.merge('id' => '../bad')))
    refused(replay('--bank', 'v2', '--preview'), /case ID/)
    File.symlink(@rubric, File.join(dir, 'bad.json'))
    File.write(file, JSON.generate(row.merge('packet' => 'bad.json')))
    refused(replay('--bank', 'v2', '--preview'), /outside/)
  end

  def test_invalid_reference_blocks_the_bank_before_spend
    file = File.join(@source, 'eval/risk-replay/v2.jsonl')
    row = JSON.parse(File.read(file))
    File.write(file, JSON.generate(row.merge('reference' => 'meduim')))
    refused(replay('--bank', 'v2'), /reference.*a/)
    refute_path_exists trace
    refute_path_exists File.join(@budget, 'budget.jsonl')
    check_corrected(file, row)
  end

  private

  def missing_second_commit
    dir = File.join(@source, 'eval/risk-replay')
    rows = File.readlines(File.join(dir, 'v1.jsonl'))
    rows[1] = JSON.generate(JSON.parse(rows.last).merge('head' => 'f' * 40))
    File.write(File.join(dir, 'v2.jsonl'), rows.join)
  end

  def check_corrected(file, row)
    File.write(file, JSON.generate(row.merge('reference' => 'medium')))
    succeeded replay('--bank', 'v2')
    succeeded cli('risk-replay-score', '--state', @state, '--bank', 'v2')
  end
end

class EvaluationRiskReplaySafetyTest < Minitest::Test
  include RiskReplayCLI

  def test_tool_replacement_after_settlement_stops_before_the_next_reservation
    change_cli_after_settlement
    refused(replay('--case', 'a'), /CLI version/)
    assert_equal ['medium'], File.readlines(trace, chomp: true)
    assert_equal(%w[start settle], events.map { |event| event['event'] })
    assert_equal 1, score(@state).dig('baseline', 'cases', 'a', 'rated')
  end

  def test_version_change_during_a_call_settles_but_excludes_the_rating
    refused(replay('--case', 'a', 'UPDATE_CLI' => '1'), /Review incomplete/)
    assert_equal 2, events.size
    assert_equal 1, score(@state).dig('baseline', 'unresolved')
    assert_empty Dir.glob('*.json', base: @state), 'The old scorer would count this rating'
  end

  def test_timeout_after_capture_preserves_settlement
    refused(replay('--case', 'a', 'SLOW_PROBE' => '1'), /Review incomplete/)
    assert_equal %w[medium low], File.readlines(trace, chomp: true)
    assert_equal 4, events.size
    check_last_digest
    check_timeout_score(score(@state))
    refused(replay('--case', 'a', '--resume'), /CLI version/)
  end

  def test_a_filtered_cli_cannot_supply_the_version
    skip 'Root can list a search-only directory' if Process.uid.zero?

    with_filtered_cli
  end

  def test_interruption_immediately_after_the_second_reservation
    interrupt_reservation
    refute_predicate replay('--case', 'a').last, :success?
    assert_equal ['medium'], File.readlines(trace, chomp: true)
    assert_partial(score(@state))
    refused(replay('--case', 'a', '--resume'), /Missing/)
    assert_equal 3, events.size
  end

  def test_an_interruption_before_save_preserves_read_only_coverage
    inject <<~RUBY
      def write_record(...)
        exit! 2 if Dir.glob('*.replay', base: @directory).any?
        super
      end
    RUBY
    refute_predicate replay('--case', 'a').last, :success?
    refused(replay('--case', 'a', '--resume'), /Missing/)
    assert_partial(score(@state))
  end

  private

  def check_timeout_score(partial)
    assert_equal 1, partial.dig('baseline', 'cases', 'a', 'rated')
    assert_equal 1, partial.dig('candidate', 'unresolved')
    assert_kind_of Numeric, partial.dig('candidate', 'dollars')
    refute partial.fetch('complete')
  end

  def check_last_digest
    path = File.join(@state, "#{events.last.fetch('id')}.replay")
    assert_equal "sha256:#{Digest::SHA256.file(path).hexdigest}", events.last.fetch('digest')
  end

  def interrupt_reservation
    inject(<<~RUBY, 'Budget')
      def reserve(...)
        id = super
        exit! 2 if @started
        @started = true
        id
      end
    RUBY
  end

  def change_cli_after_settlement
    inject <<~RUBY
      def finish(...)
        super
        path = #{File.join(@bin, 'claude').dump}
        File.write(path, File.read(path).sub('test CLI', 'updated CLI'))
      end
    RUBY
  end

  def with_filtered_cli
    first = Dir.mktmpdir('first', @home)
    write_executable(first, 'claude',
                     "#!/bin/sh\nif [ \"$1\" = --version ]; then echo wrong; else exec claude2 \"$@\"; fi\n")
    File.symlink(File.join(@bin, 'claude'), File.join(@bin, 'claude2'))
    File.chmod(0o100, first)
    succeeded replay('--case', 'a', 'PATH' => "#{first}:#{@bin}:/usr/bin:/bin")
    record = JSON.parse(File.read(Dir.glob(File.join(@state, '*.replay')).first))
    assert_equal 'test CLI', record.dig('comparison', 'tools', 'cli')
  ensure
    File.chmod(0o700, first)
  end

  def assert_partial(report)
    refute report.fetch('complete')
    assert_equal 1, report.dig('baseline', 'cases', 'a', 'rated')
    assert_equal [1, 'UNKNOWN'], report.fetch('candidate').values_at('unresolved', 'dollars')
    assert_equal 'UNKNOWN', report.dig('moves', 'a', 'rating')
    assert_equal 3, events.size
  end
end
