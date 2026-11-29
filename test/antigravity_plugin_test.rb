# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative 'test_helper'
require_relative 'official_install_support'
require 'shaka/doctor'
require 'shaka/doctor/brief'
require 'shaka/doctor/companion_skills'
require 'shaka/doctor/installation_identity'
require 'shaka/evidence/public_settings'
require 'shaka/install/antigravity_plugin'
require 'shaka/install/antigravity_plugin_verification'
require 'shaka/install/status'
require 'shaka/publication/settings'
require 'shaka/startup_notice'
require 'shaka/update_check'
require 'shaka/version'

module AntigravityPluginTestSupport
  REPO_ROOT = File.expand_path('..', __dir__)

  private

  def with_temp_home
    Dir.mktmpdir do |dir|
      home = File.join(dir, 'home')
      FileUtils.mkdir_p(home, mode: 0o755)
      yield home, dir
    end
  end

  def create_minimal_plugin(home)
    plugin = File.join(home, '.gemini/config/plugins/shaka')
    FileUtils.mkdir_p([File.join(plugin, 'skills/shaka/scripts'), File.join(plugin, 'skills/shaka/lib/shaka')])
    populate_minimal_plugin(plugin)
    plugin
  end

  def populate_minimal_plugin(plugin)
    { 'plugin.json' => File.read(File.join(REPO_ROOT, 'plugin.json')),
      'hooks.json' => File.read(File.join(REPO_ROOT, 'hooks.json')),
      'skills/shaka/SKILL.md' => "# Shaka\n", 'skills/shaka/scripts/shaka' => "#!/bin/sh\n",
      'skills/shaka/scripts/shaka.rb' => "# frozen_string_literal: true\n" }.each do |rel, body|
      File.write(File.join(plugin, rel), body)
    end
    File.chmod(0o755, File.join(plugin, 'skills/shaka/scripts/shaka'))
  end

  def copy_real_plugin(home)
    plugin = File.join(home, '.gemini/config/plugins/shaka')
    FileUtils.mkdir_p(plugin, mode: 0o755)
    %w[plugin.json hooks.json].each { |file| FileUtils.cp(File.join(REPO_ROOT, file), File.join(plugin, file)) }
    %w[bin skills].each { |dir| FileUtils.cp_r(File.join(REPO_ROOT, dir), File.join(plugin, dir)) }
    plugin
  end

  def plugin_env(home)
    { 'HOME' => home, 'SHAKA_RUBY' => RbConfig.ruby, 'SHAKA_NOTICES' => 'off', 'LANG' => 'en_US.UTF-8' }
  end

  def run_plugin_helper(home, plugin, *)
    Open3.capture2e(plugin_env(home), File.join(plugin, 'skills/shaka/scripts/shaka'), *)
  end
end

class AntigravityPluginManifestTest < Minitest::Test
  include AntigravityPluginTestSupport

  def test_root_manifest_and_hooks_match_contract
    manifest = JSON.parse(File.read(File.join(REPO_ROOT, 'plugin.json')))
    hooks = JSON.parse(File.read(File.join(REPO_ROOT, 'hooks.json')))
    assert_equal({ 'name' => 'shaka', 'version' => Shaka::VERSION }, manifest.slice('name', 'version'))
    refute_empty manifest['description'].to_s.strip
    expected = { 'type' => 'command', 'command' => Shaka::Install::AntigravityPlugin::HOOK_COMMAND }
    assert_equal [expected], hooks.dig('shaka-update-check', 'SessionStart')
  end

  def test_healthy_plugin_identity_and_public_settings
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      identity = Shaka::Doctor::InstallationIdentity.read(root: plugin, home:)
      assert_equal 'antigravity_plugin', identity.dig('source', 'kind')
      assert_equal Shaka::VERSION, identity['version']
      safe_source = Shaka::Evidence::PublicSettings.safe('installation.source', 'antigravity_plugin')
      assert_equal 'antigravity_plugin', safe_source
      assert_equal 'Antigravity plugin', Shaka::PublicationSettings::INSTALLATIONS['antigravity_plugin']
    end
  end

  def test_update_check_points_plugin_users_to_agy_plugin_update
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      source = Shaka::Doctor::InstallationIdentity.read(root: plugin, home:).fetch('source')
      update = Shaka::UpdateCheck.new(source:, branch: 'main', helper: '/h').result
      assert_equal %w[custom antigravity_plugin], update.values_at('status', 'reason')
      assert_includes update['guidance'], 'agy plugin update shaka'
    end
  end

  def test_plugin_session_start_returns_noop_even_with_copied_git_record
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      FileUtils.mkdir_p(File.join(plugin, '.git'))
      File.write(File.join(plugin, '.git/shaka-install.json'), '{"directory":"/other"}')
      out = StringIO.new
      assert_equal 0, Shaka::StartupNotice.session_start(output: out, home:, root: plugin, format: :antigravity)
      assert_equal "{}\n", out.string
      assert_nil Shaka::StartupNotice.new(home:, root: plugin, command: 'doctor').line
    end
  end

  def test_real_plugin_smoke_verify_and_update_refusal
    with_temp_home do |home|
      plugin = copy_real_plugin(home)
      seed_copied_git_records(plugin)
      out, status = run_plugin_helper(home, plugin, 'install', '--verify')
      assert_predicate status, :success?, out
      assert_includes out, 'Verified Antigravity plugin:'
      update_out, update_status = run_plugin_helper(home, plugin, 'install', '--update')
      refute_predicate update_status, :success?
      assert_includes update_out, 'agy plugin update shaka'
    end
  end

  def test_verify_catches_missing_transitive_ruby_dependency
    with_temp_home do |home|
      plugin = copy_real_plugin(home)
      File.unlink(File.join(plugin, 'skills/shaka/lib/shaka/publication/failed_tests.rb'))
      error = assert_raises(ArgumentError) do
        Shaka::Install::AntigravityPluginVerification.verify!(plugin, home:, run_smoke: true)
      end
      assert_includes error.message, 'failed to start'
    end
  end

  private

  def seed_copied_git_records(plugin)
    FileUtils.mkdir_p(File.join(plugin, '.git'))
    File.write(File.join(plugin, '.git/shaka-install.json'), '{"directory":"/old"}')
    File.write(File.join(plugin, '.git/shaka-ruby'), "/nonexistent/ruby\n")
  end
end

class AntigravityPluginSafetyTest < Minitest::Test
  include AntigravityPluginTestSupport

  def test_rejects_symlinked_plugin_root
    with_temp_home do |home, dir|
      real_dir = File.join(dir, 'outside')
      FileUtils.mkdir_p([real_dir, File.join(home, '.gemini/config/plugins')])
      target = File.join(home, '.gemini/config/plugins/shaka')
      File.symlink(real_dir, target)
      err = assert_raises(ArgumentError) { Shaka::Install::AntigravityPluginVerification.verify!(target, home:) }
      assert_includes err.message, 'non-symlinked directory'
    end
  end

  def test_rejects_writable_descendant_directory_and_reports_b10
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      File.chmod(0o775, File.join(plugin, 'skills/shaka/scripts'))
      err = assert_raises(Shaka::Install::DirectorySafety::Unsafe) { verify_plugin(plugin, home) }
      assert_includes err.step, 'chmod go-w'
      report = Shaka::Install::Status.new(source: plugin, home:).call
      assert_equal 'B10', report['state']
      assert_includes report['next_command'], 'chmod go-w'
    end
  end

  def test_rejects_malformed_manifest_version
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      File.write(File.join(plugin, 'plugin.json'), JSON.generate('name' => 'shaka', 'version' => 'bad version!'))
      assert_raises(ArgumentError) { verify_plugin(plugin, home) }
      assert_raises(Shaka::Error) { Shaka::Doctor::InstallationIdentity.read(root: plugin, home:) }
    end
  end

  def test_rejects_malformed_hooks_without_type_error
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      File.write(File.join(plugin, 'hooks.json'), JSON.generate('shaka-update-check' => true))
      err = assert_raises(ArgumentError) { verify_plugin(plugin, home) }
      assert_includes err.message, 'hooks.json must define'
    end
  end

  def test_malformed_config_degrades_status_companion_skills_and_coexistence
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      File.write(File.join(home, '.gemini/config/config.json'), '{"plugins":{"shaka":true}}')
      report = Shaka::Install::Status.new(source: plugin, home:).call
      assert_equal %w[B12 attention], report.values_at('state', 'severity')
      assert_includes Shaka::Install::StatusText.render(report), 'enablement unknown'
      assert_equal 'degraded', Shaka::Doctor::CompanionSkills.new(home:).call[:status]
      assert_includes Shaka::Install::AntigravityPlugin.coexistence_note(home:), 'could not be read'
    end
  end

  private

  def verify_plugin(plugin, home) = Shaka::Install::AntigravityPluginVerification.verify!(plugin, home:)
end

class AntigravityPluginCoexistenceTest < Minitest::Test
  include AntigravityPluginTestSupport
  include OfficialInstallSupport

  def test_refuses_bin_install_directory_under_antigravity_plugins_dir
    target = File.join(@home, '.gemini/config/plugins/custom-checkout')
    out, status = run_checkout_install('--directory', target, '--agent', 'antigravity')
    refute_predicate status, :success?
    assert_includes out, 'Antigravity keeps plugins'
  end

  def test_enabled_plugin_with_antigravity_checkout_flags_duplicate_and_prints_note
    plugin = create_minimal_plugin(@home)
    out, status = install_default_checkout('antigravity')
    assert_predicate status, :success?, out
    assert_includes out, 'Antigravity loads Shaka twice'
    assert_equal 'B12', Shaka::Install::Status.new(source: plugin, home: @home).call['state']
    check = Shaka::Doctor::CompanionSkills.new(home: @home).call
    assert_equal 'degraded', check[:status]
    assert_includes check[:summary], 'Antigravity loads'
  end

  def test_disabled_plugin_coexists_cleanly_with_antigravity_checkout
    plugin = create_minimal_plugin(@home)
    write_plugin_config(enabled: false)
    out, status = install_default_checkout('antigravity')
    assert_predicate status, :success?, out
    assert_includes out, '(disabled)'
    assert_equal 'ok', Shaka::Install::Status.new(source: plugin, home: @home).call['severity']
    assert_equal 'healthy', Shaka::Doctor::CompanionSkills.new(home: @home).call[:status]
  end

  def test_enabled_plugin_coexists_cleanly_with_claude_only_checkout
    plugin = create_minimal_plugin(@home)
    out, status = install_default_checkout('claude')
    assert_predicate status, :success?, out
    report = Shaka::Install::Status.new(source: plugin, home: @home).call
    assert_equal 'ok', report['severity']
    assert_includes report['variants'], 'A10'
    assert_equal 'healthy', Shaka::Doctor::CompanionSkills.new(home: @home).call[:status]
  end

  def test_damaged_plugin_beside_healthy_checkout_surfaces_b12
    plugin = create_minimal_plugin(@home)
    File.unlink(File.join(plugin, 'plugin.json'))
    out, status = install_default_checkout('claude')
    assert_predicate status, :success?, out
    report = Shaka::Install::Status.new(source: File.join(@home, '.local/share/shaka/source'), home: @home).call
    assert_equal 'B12', report['state']
    assert_includes report['detail'], 'plugin.json'
  end

  private

  def run_checkout_install(*)
    Open3.capture2e(plugin_env(@home), RbConfig.ruby, File.join(@root, 'bin/install'), *)
  end

  def install_default_checkout(agent)
    run_checkout_install('--directory', File.join(@home, '.local/share/shaka/source'),
                         '--repository', @remote, '--agent', agent)
  end

  def write_plugin_config(enabled:)
    File.write(File.join(@home, '.gemini/config/config.json'),
               JSON.generate('plugins' => { 'shaka' => { 'enabled' => enabled } }))
  end
end
