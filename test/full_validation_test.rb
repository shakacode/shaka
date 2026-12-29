# frozen_string_literal: true

require_relative 'evidence_fixture'
require_relative 'cli_attention_review_test'
require_relative 'post_implementation_disposition_test'
require 'shaka/publication_settings'

class FullValidationClient < PostImplementationPublicationFixture::GitHub
  attr_accessor :files, :tip, :policy, :base_sha

  def required_checks = [HostedValidationTest::CHECK]
  def configured_required_checks = []

  def repository = 'shakacode/shaka'
  def branch_tip(*) = tip

  def api(path, **)
    return { 'default_branch' => 'main' } if path == "repos/#{repository}"

    return tree(path) if path.include?('/git/trees/')
    return { 'encoding' => 'base64', 'content' => [YAML.dump('merge' => policy)].pack('m0') } if
      path.include?('/git/blobs/')

    super.merge('changed_files' => files.size, 'head' => { 'sha' => @head, 'repo' => { 'full_name' => repository } },
                'base' => { 'sha' => base_sha || ('b' * 40), 'ref' => 'main' })
  end

  def tree(path)
    entries = { tip => ['.agents', '040000', '1'], '1' * 40 => %w[shaka 040000 2],
                '2' * 40 => ['config.yml', '100644', '3'] }
    name, mode, sha = entries.fetch(path.split('/').last)
    { 'truncated' => false, 'tree' => [{ 'path' => name, 'mode' => mode, 'sha' => sha * 40 }] }
  end

  def api_list(path)
    path.include?('/files') ? files.map { { 'filename' => it } } : super
  end

  def compare(*) = { 'status' => 'ahead', 'files' => files.map { { 'filename' => it } } }
end

module FullValidationFixture
  include EvidenceFixture

  def merge_policy = super.merge('require_full_validation' => true)

  def create_commands(root)
    super
    create_command(root, 'validate_local')
  end
end

class FullValidationTest < Minitest::Test
  include FullValidationFixture

  def test_repairs_can_publish_with_bound_local_results_until_full_validation
    with_checkout do |root, ref|
      head = ref
      2.times do
        assert_local_only(root, ref, head)
        head = edit(root, 'code.rb')
      end
      assert_full_then_stale(root, ref, head)
    end
  end

  def test_documentation_carry_forward_needs_full_validation_and_a_prose_only_delta
    with_checkout do |root, ref|
      validation = run_check(root, ref, command: 'validate')
      head = edit(root, 'README.md')
      with_results(validation:, review: nil) do |paths|
        github = client(head)
        gate = gate_for(root, ref, github, **paths, docs_since: ref)
        assert_docs_only(gate, github, head)
      end
    end
  end

  private

  def assert_docs_only(gate, github, head)
    gate.verify!(head)
    github.files = ['code.rb']
    assert_raises(Shaka::Error) { gate.verify!(head) }
  end

  def client(head) = FullValidationClient.new(head).tap { it.files = ['README.md'] }

  def gate_for(root, ref, github, **options)
    Shaka::Evidence::FinalValidation.new(github, options.merge(root:), ref:)
  end

  def assert_local_only(root, ref, head)
    validation = run_check(root, ref, command: 'validate_local')
    with_results(validation:, review: review_check(root, head)) do |paths|
      result = verify(root, head, ref:, **paths)
      assert_equal 'local_only', result['status']
      assert_equal ['full_validation'], result['missing']
      args = { root:, ref:, repository: 'shakacode/shaka', pull: { 'head' => { 'sha' => head } } }
      assert_equal 'local_only', Shaka::PublicationSettings.verify(**args, options: paths.merge(root:))['status']
    end
  end

  def assert_full_then_stale(root, ref, head)
    with_results(validation: run_check(root, ref, command: 'validate'), review: review_check(root, head)) do |paths|
      assert_equal 'ready', verify(root, head, ref:, **paths)['status']
      newer = edit(root, 'code.rb')
      assert_equal 'not_ready', verify(root, newer, ref:, **paths)['status']
      assert_raises(Shaka::Error) { gate_for(root, ref, client(newer), **paths).verify!(newer) }
    end
  end

  def edit(root, name)
    File.write(File.join(root, name), git(root, 'rev-parse', 'HEAD'))
    git(root, 'add', name)
    commit(root)
    git(root, 'rev-parse', 'HEAD')
  end
end

module FullCheckpointFixture
  include FullValidationFixture
  include PostImplementationDispositionFixture

  def with_checkpoint(ref)
    with_result do |result, path|
      result['head'] = ref
      result['settings_ref'] = ref
      report = JSON.parse(File.read(result['report'])).merge('head' => ref)
      File.write(result['report'], JSON.generate(report))
      yield result, path
    end
  end
end

class FullValidationCheckpointTest < Minitest::Test
  include FullCheckpointFixture

  def test_checkpoint_requires_bound_full_evidence
    with_checkout do |root, ref|
      github = checkpoint_client(ref)
      with_checkpoint(ref) do |result, path|
        assert_equal 1, checkpoint(root, result, path, github, 'validate_local')
        assert_empty github.bodies
        assert_equal 0, checkpoint(root, result, path, github, 'validate')
        assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call(ref)['basis']
      end
    end
  end

  def test_report_and_tracking_branch_cannot_select_an_older_policy
    with_checkout do |root, ref|
      with_checkpoint(ref) do |result, path|
        github = checkpoint_client(ref)
        github.policy = merge_policy
        result['settings_ref'] = non_strict_commit(root)
        git(root, 'update-ref', 'refs/remotes/origin/main', result['settings_ref'])
        assert_equal 1, publish(result, path, github:, flags: ['--root', root])[1]
        assert_empty github.bodies
      end
    end
  end

  def test_live_default_branch_preserves_ready_publication_without_ref_for_non_strict_teams
    github = checkpoint_client('a' * 40)
    github.policy = { 'preference' => 'ask' }
    with_checkpoint('a' * 40) do |result, path|
      flags = ['--root', Dir.tmpdir]
      assert_equal 0, publish(result, path, github:, flags:)[1]
      github.policy = merge_policy
      assert_equal 1, publish(result, path, github:, flags:)[1]
    end
  end

  def test_a_local_replacement_cannot_hide_the_team_requirement
    with_checkout do |root, ref|
      github = checkpoint_client(ref)
      git(root, 'replace', ref, non_strict_commit(root))
      with_checkpoint(ref) do |result, path|
        assert_equal 1, publish(result, path, github:, flags: ['--root', root, '--ref', ref])[1]
        assert_empty github.bodies
      end
    end
  end

  def test_unrelated_unreadable_prompt_does_not_block_a_non_strict_team
    review = review_policy.merge('custom_instructions_file' => '.agents/shaka/missing.md')
    with_checkout('merge' => { 'preference' => 'ask' }, 'review' => review) do |root, ref|
      with_checkpoint(ref) do |result, path|
        flags = ['--root', root, '--ref', ref]
        assert_equal 0, publish(result, path, github: checkpoint_client(ref), flags:)[1]
      end
    end
  end

  def test_checkpoint_does_not_run_git_from_the_candidate
    with_checkout do |root, ref|
      github = checkpoint_client(ref)
      with_checkpoint(ref) do |result, path|
        validation = run_check(root, ref, command: 'validate')
        with_results(validation:, review: nil) do |paths|
          protected_publish(root, result, path, github, paths[:validation])
        end
      end
    end
  end

  private

  def protected_publish(root, result, path, github, validation)
    original = ENV.fetch('PATH')
    File.write(File.join(root, 'git'), "#!/bin/sh\ntouch '#{root}/ran'\nexit 1\n", perm: 0o755)
    ENV['PATH'] = [root, original].join(File::PATH_SEPARATOR)
    flags = ['--root', root, '--ref', result['head'], '--validation-result', validation]
    assert_equal 0, publish(result, path, github:, flags:)[1]
    refute_path_exists File.join(root, 'ran')
  ensure
    ENV['PATH'] = original
  end

  def checkpoint_client(ref)
    github = FullValidationClient.new(ref).tap { it.files = ['app.rb'] }
    github.tip = ref
    github
  end

  def non_strict_commit(root)
    config_path = File.join(root, '.agents/shaka/config.yml')
    File.write(config_path, YAML.dump(config.merge('merge' => { 'preference' => 'ask' })))
    git(root, 'add', '.')
    commit(root)
    git(root, 'rev-parse', 'HEAD')
  end

  def checkpoint(root, result, path, github, command)
    with_results(validation: run_check(root, result['head'], command:), review: nil) do |paths|
      flags = ['--root', root, '--ref', result['head'], '--validation-result', paths[:validation]]
      publish(result, path, github:, flags:)[1]
    end
  end
end

class PinnedValidationPolicyTest < Minitest::Test
  include FullCheckpointFixture

  def test_missing_local_object_uses_the_supplied_revision_without_a_branch_lookup
    with_checkout do |root, ref|
      github = remote_client(ref)
      with_checkpoint(ref) do |result, path|
        flags = ['--root', root, '--ref', github.tip]
        assert_equal 0, publish(result, path, github:, flags:)[1]
        github.policy = merge_policy
        assert_equal 1, publish(result, path, github:, flags:)[1]
      end
    end
  end

  def test_contents_denied_caller_can_retry_with_a_verified_local_ref
    with_checkout('merge' => { 'preference' => 'ask' }) do |root, ref|
      github = FullValidationClient.new(ref).tap { it.files = ['app.rb'] }
      def github.branch_tip(*) = raise Shaka::Error, 'Contents denied'
      with_checkpoint(ref) do |result, path|
        assert_equal 1, publish(result, path, github:, flags: ['--root', root])[1]
        assert_empty github.bodies
        assert_equal 0, publish(result, path, github:, flags: ['--root', root, '--ref', ref])[1]
      end
    end
  end

  def test_preview_selects_checks_but_cannot_drop_the_full_requirement
    with_checkout do |root, ref|
      github = preview_client(ref)
      select_checks(root, ref)
      gate = Shaka::Evidence::FinalValidation.new(github, { root:, equivalent_check: 'ci' }, ref:)
      gate.verify!(ref)
      def github.checks = []
      assert_raises(Shaka::Error) { gate.verify!(ref) }
    end
  end

  def remote_client(ref)
    github = FullValidationClient.new(ref).tap { it.files = ['app.rb'] }
    github.tip = 'f' * 40
    github.policy = { 'preference' => 'ask' }
    def github.branch_tip(*) = raise 'unexpected branch lookup'
    github
  end

  def preview_client(ref)
    github = FullValidationClient.new(ref).tap { it.files = ['app.rb'] }
    def github.required_checks = []
    def github.checks = [HostedValidationTest::CHECK]
    github
  end

  def select_checks(root, ref)
    settings = config.merge('merge' => { 'preference' => 'ask', 'required_checks' => ['ci'] })
    File.write(File.join(root, '.agents/shaka/config.yml'), YAML.dump(settings))
    git(root, 'add', '.')
    commit(root)
    Shaka::Configuration::SettingsPreview.new(root:).start(git(root, 'rev-parse', 'HEAD'), default_ref: ref)
  end
end

class MixedValidationTest < Minitest::Test
  include FullCheckpointFixture

  def test_full_and_local_results_work_in_either_order
    with_checkout do |root, ref|
      local = run_check(root, ref, command: 'validate_local')
      full = run_check(root, ref, command: 'validate')
      with_results(validation: local, review: full) do |paths|
        paths.values.permutation.each { |order| assert_ready(root, ref, order) }
      end
    end
  end

  def assert_ready(root, ref, order)
    github = FullValidationClient.new(ref).tap { it.files = ['app.rb'] }
    with_checkpoint(ref) do |result, path|
      flags = ['--root', root, '--ref', ref, *order.flat_map { |file| ['--validation-result', file] }]
      assert_equal 0, publish(result, path, github:, flags:)[1]
    end
  end
end

class HostedValidationTest < Minitest::Test
  include EvidenceFixture

  def merge_policy = super.merge('require_full_validation' => true)

  CHECK = { 'name' => 'ci', 'state' => 'SUCCESS', 'bucket' => 'pass' }.freeze

  def test_only_a_successful_required_check_on_the_same_head_can_replace_validate
    with_checkout do |root, ref|
      github = FullValidationClient.new(ref).tap { it.files = ['code.rb'] }
      gate = Shaka::Evidence::FinalValidation.new(github, { root:, equivalent_check: 'ci' }, ref:)
      assert_raises(Shaka::Error) { gate.verify!(ref, []) }
      %w[SKIPPED NEUTRAL].each do |state|
        assert_raises(Shaka::Error) { gate.verify!(ref, [CHECK.merge('state' => state, 'bucket' => 'skipping')]) }
      end
      assert_raises(Shaka::Error) { gate.verify!('b' * 40, [CHECK]) }
      gate.verify!(ref, [CHECK])
    end
  end

  def test_hosted_evidence_cannot_cross_a_base_change
    with_checkout do |root, ref|
      github = FullValidationClient.new(ref).tap { it.files = ['app.rb'] }
      def github.required_checks
        self.base_sha = 'd' * 40
        super
      end
      gate = Shaka::Evidence::FinalValidation.new(github, { root:, equivalent_check: 'ci' }, ref:)
      error = assert_raises(Shaka::Error) { gate.verify!(ref) }
      assert_includes error.message, 'base changed'
    end
  end

  def test_checkpoint_reads_the_live_required_checks
    with_checkout do |root, ref|
      github = FullValidationClient.new(ref).tap { it.files = ['app.rb'] }
      def github.required_checks = [HostedValidationTest::CHECK]
      def github.configured_required_checks = []

      options = { root:, equivalent_check: 'ci', criteria_ref: ref }
      Shaka::Evidence::FinalValidation.new(github, options, ref:).verify!(ref)
      options[:equivalent_check] = 'lint'
      assert_raises(Shaka::Error) { Shaka::Evidence::FinalValidation.new(github, options, ref:).verify!(ref) }
    end
  end

  def implicit_client(ref)
    github = FullValidationClient.new(ref).tap { it.files = ['app.rb'] }
    github.tip = ref
    github.policy = merge_policy.merge('required_checks' => ['ci'])
    github
  end

  def test_handoff_without_ref_includes_settings_required_jobs
    with_checkout('merge' => merge_policy.merge('required_checks' => ['ci'])) do |root, ref|
      github = implicit_client(ref)
      def github.required_checks = []
      def github.configured_required_checks = []
      def github.checks = [HostedValidationTest::CHECK]
      gate = Shaka::Evidence::FinalValidation.new(github, { root:, equivalent_check: 'ci' }, ref: nil)
      gate.verify!(ref, [])
      def github.checks = []
      assert_raises(Shaka::Error) { gate.verify!(ref, []) }
    end
  end

  def test_hosted_check_cannot_cover_workflow_or_script_changes
    with_checkout do |root, ref|
      github = FullValidationClient.new(ref).tap { it.files = ['code.rb'] }
      gate = Shaka::Evidence::FinalValidation.new(github, { root:, equivalent_check: 'ci' }, ref:)
      %w[.github/workflows/test.yml .agents/shaka/bin/validate].each do |name|
        github.files = [name]
        assert_raises(Shaka::Error) { gate.verify!(ref, [CHECK]) }
      end
    end
  end
end

class StrictEvidenceTest < Minitest::Test
  include EvidenceFixture

  def test_failed_or_narrowed_full_run_cannot_authorize_readiness
    with_checkout('merge' => merge_policy.merge('require_full_validation' => true)) do |root, ref|
      failed = run_check(root, ref, command: 'validate').merge('exit_code' => 1)
      narrowed = run_check(root, ref, command: 'validate', arguments: ['--', 'one'])
      [failed, narrowed].each do |validation|
        with_results(validation:, review: review_check(root, ref)) do |paths|
          assert_equal 'not_ready', verify(root, ref, **paths)['status']
        end
      end
    end
  end

  def test_setting_requires_a_boolean
    config = merge_policy.merge('require_full_validation' => 'false')
    assert_raises(Shaka::Error) { Shaka::RepositoryConfig::MergeSchema.new(config).validate }
  end
end

class FullValidationMergeTest < Minitest::Test
  include CliMergeFixture

  def test_merge_accepts_a_verified_required_run_and_rejects_an_optional_name
    with_merge_repository(merge_policy.merge('require_full_validation' => true)) do |root, ref, mutation|
      supply_changed_files(root)
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, '--equivalent-check', 'optional')
      refute_predicate status, :success?, error
      refute_path_exists mutation
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, '--equivalent-check', 'checks')
      assert_predicate status, :success?, error
      assert_path_exists mutation
    end
  end

  def supply_changed_files(root)
    script = FAKE_GH.sub("if ARGV[0, 2] == ['api', 'graphql']", <<~RUBY)
      if ARGV[1].to_s.start_with?('repos/owner/repo/pulls/1/files?')
        puts JSON.generate([{ 'filename' => 'code.rb' }])
      elsif ARGV[1] == 'repos/owner/repo/pulls/1'
        puts JSON.generate('changed_files' => 1, 'head' => { 'sha' => head }, 'base' => { 'sha' => 'b' * 40 })
      elsif ARGV[0, 2] == ['api', 'graphql']
    RUBY
    File.write(File.join(root, 'fake-bin/gh'), script)
  end

  def test_confirmation_and_checkpoint_opt_out_do_not_waive_full_validation
    with_merge_repository(merge_policy.merge('require_full_validation' => true)) do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED)
      refute_predicate status, :success?
      assert_includes error, 'Full validation'
      refute_path_exists mutation
    end
  end
end

class FullValidationHandoffTest < Minitest::Test
  include CliAttentionFixture

  def test_checkpoint_opt_out_does_not_offer_merge_approval_without_full_evidence
    with_policy('none', merge: merge_policy.merge('require_full_validation' => true)) do |root, ref|
      _, error, status = label(root, ref)
      refute_predicate status, :success?
      assert_includes error, 'Full validation'
      refute_path_exists @label_file
    end
  end
end
